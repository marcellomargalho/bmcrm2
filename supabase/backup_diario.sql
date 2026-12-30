-- Backup diário dos dados do escritório, com restauração do que foi apagado.
-- Guarda 30 dias e a primeira cópia de cada mês por 6 meses. Não protege contra perda do projeto:
-- para isso, baixe o arquivo em Configurações > Backup.
BEGIN;
CREATE SCHEMA IF NOT EXISTS private;
CREATE TABLE IF NOT EXISTS private.backup_lotes (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  criado_em timestamptz NOT NULL DEFAULT now(),
  origem text NOT NULL
);
CREATE TABLE IF NOT EXISTS private.backup_dados (
  lote_id bigint NOT NULL REFERENCES private.backup_lotes(id) ON DELETE CASCADE,
  tabela text NOT NULL, linhas int NOT NULL, dados jsonb NOT NULL,
  PRIMARY KEY (lote_id, tabela)
);
CREATE TABLE IF NOT EXISTS private.backup_downloads (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  usuario uuid NOT NULL, em timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE private.backup_lotes ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.backup_dados ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.backup_downloads ENABLE ROW LEVEL SECURITY;

-- Ordem importa: quem é referenciado vem antes
CREATE OR REPLACE FUNCTION private.tabelas_backup() RETURNS text[] LANGUAGE sql IMMUTABLE SET search_path = ''
AS $$ SELECT ARRAY['profiles','clients','processes','process_clients','process_members','process_movements',
  'process_deadlines','process_documents','process_notes','tasks','task_comments','hearings','appointments',
  'financeiro_contratos','document_templates'] $$;

CREATE OR REPLACE FUNCTION private.fazer_backup(p_origem text) RETURNS bigint
LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
DECLARE v_lote bigint; t text;
BEGIN
  INSERT INTO private.backup_lotes (origem) VALUES (p_origem) RETURNING id INTO v_lote;
  FOREACH t IN ARRAY private.tabelas_backup() LOOP
    EXECUTE format('INSERT INTO private.backup_dados (lote_id, tabela, linhas, dados)
      SELECT $1, %L, count(*), coalesce(jsonb_agg(to_jsonb(x)), ''[]''::jsonb) FROM public.%I x', t, t) USING v_lote;
  END LOOP;
  DELETE FROM private.backup_lotes l
  WHERE l.criado_em < now() - interval '30 days'
    AND (l.criado_em < now() - interval '6 months'
      OR l.id <> (SELECT min(m.id) FROM private.backup_lotes m WHERE date_trunc('month', m.criado_em) = date_trunc('month', l.criado_em)));
  RETURN v_lote;
END;
$$;

-- Devolve só o que foi apagado; nunca sobrescreve o que existe hoje
CREATE OR REPLACE FUNCTION private.restaurar_faltantes(p_lote bigint, p_tabela text) RETURNS int
LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
DECLARE n int;
BEGIN
  IF NOT (p_tabela = ANY (private.tabelas_backup())) THEN RAISE EXCEPTION 'Tabela fora do backup: %', p_tabela; END IF;
  EXECUTE format('INSERT INTO public.%I SELECT r.* FROM private.backup_dados b,
    LATERAL jsonb_populate_recordset(NULL::public.%I, b.dados) r WHERE b.lote_id = $1 AND b.tabela = %L ON CONFLICT DO NOTHING', p_tabela, p_tabela, p_tabela) USING p_lote;
  GET DIAGNOSTICS n = ROW_COUNT;
  RETURN n;
END;
$$;
-- Restaura um cliente apagado, com processos, andamentos, documentos e vínculos de tarefas e audiências
CREATE OR REPLACE FUNCTION private.restaurar_cliente(p_lote bigint, p_cliente uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
DECLARE r jsonb := '{}'; procs uuid[]; t text; n int;
BEGIN
  INSERT INTO public.clients SELECT x.* FROM private.backup_dados b, LATERAL jsonb_populate_recordset(NULL::public.clients, b.dados) x
    WHERE b.lote_id = p_lote AND b.tabela = 'clients' AND x.id = p_cliente ON CONFLICT DO NOTHING;
  GET DIAGNOSTICS n = ROW_COUNT; r := r || jsonb_build_object('clients', n);
  IF NOT EXISTS (SELECT 1 FROM public.clients WHERE id = p_cliente) THEN RAISE EXCEPTION 'Cliente não encontrado nesta cópia.'; END IF;

  SELECT coalesce(array_agg(x.id), '{}') INTO procs FROM private.backup_dados b, LATERAL jsonb_populate_recordset(NULL::public.processes, b.dados) x
    WHERE b.lote_id = p_lote AND b.tabela = 'processes' AND x.client_id = p_cliente;
  INSERT INTO public.processes SELECT x.* FROM private.backup_dados b, LATERAL jsonb_populate_recordset(NULL::public.processes, b.dados) x
    WHERE b.lote_id = p_lote AND b.tabela = 'processes' AND x.id = ANY (procs) ON CONFLICT DO NOTHING;
  GET DIAGNOSTICS n = ROW_COUNT; r := r || jsonb_build_object('processes', n);

  INSERT INTO public.process_clients SELECT x.* FROM private.backup_dados b, LATERAL jsonb_populate_recordset(NULL::public.process_clients, b.dados) x
    WHERE b.lote_id = p_lote AND b.tabela = 'process_clients' AND (x.process_id = ANY (procs) OR x.client_id = p_cliente)
      AND EXISTS (SELECT 1 FROM public.processes p WHERE p.id = x.process_id) AND EXISTS (SELECT 1 FROM public.clients c WHERE c.id = x.client_id)
    ON CONFLICT DO NOTHING;
  GET DIAGNOSTICS n = ROW_COUNT; r := r || jsonb_build_object('process_clients', n);

  FOREACH t IN ARRAY ARRAY['process_members','process_movements','process_deadlines','process_documents','process_notes'] LOOP
    EXECUTE format('INSERT INTO public.%I SELECT x.* FROM private.backup_dados b, LATERAL jsonb_populate_recordset(NULL::public.%I, b.dados) x
      WHERE b.lote_id = $1 AND b.tabela = %L AND x.process_id = ANY ($2) ON CONFLICT DO NOTHING', t, t, t) USING p_lote, procs;
    GET DIAGNOSTICS n = ROW_COUNT; r := r || jsonb_build_object(t, n);
  END LOOP;

  UPDATE public.tasks a SET client_id = coalesce(a.client_id, x.client_id), process_id = coalesce(a.process_id, x.process_id)
    FROM private.backup_dados b, LATERAL jsonb_populate_recordset(NULL::public.tasks, b.dados) x
    WHERE b.lote_id = p_lote AND b.tabela = 'tasks' AND a.id = x.id
      AND (x.client_id = p_cliente AND a.client_id IS NULL OR x.process_id = ANY (procs) AND a.process_id IS NULL)
      AND (x.client_id IS NULL OR EXISTS (SELECT 1 FROM public.clients c WHERE c.id = x.client_id))
      AND (x.process_id IS NULL OR EXISTS (SELECT 1 FROM public.processes p WHERE p.id = x.process_id));
  GET DIAGNOSTICS n = ROW_COUNT; r := r || jsonb_build_object('tarefas_religadas', n);
  UPDATE public.hearings a SET process_id = x.process_id
    FROM private.backup_dados b, LATERAL jsonb_populate_recordset(NULL::public.hearings, b.dados) x
    WHERE b.lote_id = p_lote AND b.tabela = 'hearings' AND a.id = x.id AND a.process_id IS NULL AND x.process_id = ANY (procs);
  GET DIAGNOSTICS n = ROW_COUNT; r := r || jsonb_build_object('audiencias_religadas', n);
  UPDATE public.appointments a SET client_id = p_cliente
    FROM private.backup_dados b, LATERAL jsonb_populate_recordset(NULL::public.appointments, b.dados) x
    WHERE b.lote_id = p_lote AND b.tabela = 'appointments' AND a.id = x.id AND a.client_id IS NULL AND x.client_id = p_cliente;
  GET DIAGNOSTICS n = ROW_COUNT; r := r || jsonb_build_object('atendimentos_religados', n);
  RETURN r;
END;
$$;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA private FROM public, anon, authenticated;

CREATE OR REPLACE FUNCTION public.exportar_backup() RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
DECLARE r jsonb := '{}'; parte jsonb; t text;
BEGIN
  IF NOT public.is_approved_user() OR public.get_user_role() IS DISTINCT FROM 'Administrador' THEN
    RAISE EXCEPTION 'Apenas administradores podem baixar o backup.';
  END IF;
  FOREACH t IN ARRAY private.tabelas_backup() LOOP
    EXECUTE format('SELECT coalesce(jsonb_agg(to_jsonb(x)), ''[]''::jsonb) FROM public.%I x', t) INTO parte;
    r := r || jsonb_build_object(t, parte);
  END LOOP;
  INSERT INTO private.backup_downloads (usuario) VALUES (auth.uid());
  RETURN jsonb_build_object('gerado_em', now(), 'versao', 1, 'tabelas', r);
END;
$$;

CREATE OR REPLACE FUNCTION public.status_backup() RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
BEGIN
  IF NOT public.is_approved_user() OR public.get_user_role() IS DISTINCT FROM 'Administrador' THEN
    RAISE EXCEPTION 'Apenas administradores podem ver o backup.';
  END IF;
  RETURN jsonb_build_object(
    'ultimo_automatico', (SELECT max(criado_em) FROM private.backup_lotes),
    'copias', (SELECT count(*) FROM private.backup_lotes),
    'clientes', (SELECT linhas FROM private.backup_dados WHERE tabela = 'clients' ORDER BY lote_id DESC LIMIT 1),
    'processos', (SELECT linhas FROM private.backup_dados WHERE tabela = 'processes' ORDER BY lote_id DESC LIMIT 1),
    'ultimo_download', (SELECT max(em) FROM private.backup_downloads));
END;
$$;
REVOKE ALL ON FUNCTION public.exportar_backup(), public.status_backup() FROM public, anon;
GRANT EXECUTE ON FUNCTION public.exportar_backup(), public.status_backup() TO authenticated;

SELECT cron.schedule('backup-diario', '40 6 * * *', $c$SELECT private.fazer_backup('automatico')$c$); -- 03:40 em Belém
NOTIFY pgrst, 'reload schema';
COMMIT;
