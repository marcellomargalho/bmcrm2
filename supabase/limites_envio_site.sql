-- Limites para pedidos enviados por visitantes do site (papel anon).
-- 3 por telefone e 5 por conexão a cada hora; e-mails do site limitados a 20 por hora.
BEGIN;
CREATE SCHEMA IF NOT EXISTS private;
REVOKE ALL ON SCHEMA private FROM public, anon, authenticated;

CREATE TABLE IF NOT EXISTS private.envios_site (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  tipo text NOT NULL CHECK (tipo IN ('telefone', 'conexao', 'email')),
  chave text NOT NULL,
  em timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_envios_site ON private.envios_site (tipo, chave, em);
CREATE TABLE IF NOT EXISTS private.envios_segredo (id boolean PRIMARY KEY DEFAULT true CHECK (id), valor text NOT NULL);
INSERT INTO private.envios_segredo (valor) VALUES (gen_random_uuid()::text || gen_random_uuid()::text) ON CONFLICT DO NOTHING;

ALTER TABLE private.envios_site ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.envios_segredo ENABLE ROW LEVEL SECURITY;

CREATE OR REPLACE FUNCTION private.limitar_envio_site()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
DECLARE
  papel text := NULLIF(current_setting('request.jwt.claims', true), '')::jsonb ->> 'role';
  cab jsonb := NULLIF(current_setting('request.headers', true), '')::jsonb;
  fone text; ip_txt text; ip inet; segredo text; k_fone text; k_ip text;
BEGIN
  IF papel IS DISTINCT FROM 'anon' THEN RETURN NEW; END IF;

  -- Visitante não define campos internos
  NEW.status := 'pendente'; NEW.user_id := NULL; NEW.client_id := NULL; NEW.meet_link := NULL; NEW.created_at := now();

  fone := regexp_replace(coalesce(NEW.visitor_phone, ''), '[^0-9]', '', 'g');
  IF length(fone) > 11 AND left(fone, 2) = '55' THEN fone := substr(fone, 3); END IF;
  IF length(fone) NOT IN (10, 11)
     OR length(btrim(coalesce(NEW.visitor_name, ''))) NOT BETWEEN 2 AND 120
     OR length(coalesce(NEW.visitor_phone, '')) > 20
     OR length(coalesce(NEW.visitor_email, '')) > 160
     OR length(coalesce(NEW.description, '')) > 2000
     OR length(coalesce(NEW.title, '')) > 200
     OR length(coalesce(NEW.area_interesse, '')) > 60
     OR length(coalesce(NEW.preferred_time, '')) > 10
     OR length(coalesce(NEW.location, '')) > 200
     OR length(coalesce(NEW.urgencia_motivo, '')) > 200
     OR length(coalesce(NEW.triagem::text, '')) > 8000 THEN
    RAISE EXCEPTION 'Dados do pedido inválidos.' USING ERRCODE = '22023';
  END IF;

  SELECT valor INTO segredo FROM private.envios_segredo;
  k_fone := encode(sha256(convert_to(segredo || fone, 'UTF8')), 'hex');
  ip_txt := coalesce(cab ->> 'cf-connecting-ip', btrim(split_part(cab ->> 'x-forwarded-for', ',', 1)));
  BEGIN
    ip := ip_txt::inet;
    IF family(ip) = 6 THEN ip := network(set_masklen(ip, 64)); END IF;
    k_ip := encode(sha256(convert_to(segredo || ip::text, 'UTF8')), 'hex');
  EXCEPTION WHEN OTHERS THEN k_ip := NULL;
  END;

  PERFORM pg_advisory_xact_lock(727401);
  IF (SELECT count(*) FROM private.envios_site WHERE tipo = 'telefone' AND chave = k_fone AND em > now() - interval '1 hour') >= 3
     OR (k_ip IS NOT NULL AND (SELECT count(*) FROM private.envios_site WHERE tipo = 'conexao' AND chave = k_ip AND em > now() - interval '1 hour') >= 5) THEN
    RAISE EXCEPTION 'Muitos pedidos em pouco tempo.' USING ERRCODE = 'PT429';
  END IF;
  INSERT INTO private.envios_site (tipo, chave) VALUES ('telefone', k_fone);
  IF k_ip IS NOT NULL THEN INSERT INTO private.envios_site (tipo, chave) VALUES ('conexao', k_ip); END IF;
  RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS trg_limitar_envio_site ON public.appointments;
CREATE TRIGGER trg_limitar_envio_site BEFORE INSERT ON public.appointments
  FOR EACH ROW EXECUTE FUNCTION private.limitar_envio_site();

-- O pedido é sempre gravado; só o e-mail deixa de sair acima do teto
CREATE OR REPLACE FUNCTION public.notify_appointment_email()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
BEGIN
  IF NEW.source = 'site' THEN
    IF (SELECT count(*) FROM private.envios_site WHERE tipo = 'email' AND em > now() - interval '1 hour') >= 20 THEN RETURN NEW; END IF;
    INSERT INTO private.envios_site (tipo, chave) VALUES ('email', 'escritorio');
  END IF;
  PERFORM net.http_post(
    url := 'https://sfapdavtrpleeugbecln.supabase.co/functions/v1/enviar-email',
    body := jsonb_build_object('record', row_to_json(NEW))
  );
  RETURN NEW;
END;
$$;

SELECT cron.schedule('limpar-envios-site', '17 * * * *', $c$DELETE FROM private.envios_site WHERE em < now() - interval '22 hours'$c$);
COMMIT;
