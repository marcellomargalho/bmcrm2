-- Fecha para contas pendentes as demais áreas internas do CRM.
-- Depende de public.is_approved_user() (exigir_conta_aprovada.sql). Visitantes do site não são afetados.
BEGIN;
DO $$
DECLARE t text; c text;
BEGIN
  -- Bloqueio total para contas pendentes
  FOREACH t IN ARRAY ARRAY['notifications','system_settings','document_templates','intimacoes_lidas','hearings','hearing_logs'] LOOP
    EXECUTE format('DROP POLICY IF EXISTS "Exige conta aprovada" ON public.%I', t);
    EXECUTE format('CREATE POLICY "Exige conta aprovada" ON public.%I AS RESTRICTIVE FOR ALL TO authenticated USING ((SELECT public.is_approved_user())) WITH CHECK ((SELECT public.is_approved_user()))', t);
  END LOOP;
  -- Contatos do blog e métricas: qualquer pessoa registra, só conta aprovada lê
  FOREACH t IN ARRAY ARRAY['blog_leads','page_views'] LOOP
    EXECUTE format('DROP POLICY IF EXISTS "Exige conta aprovada" ON public.%I', t);
    EXECUTE format('CREATE POLICY "Exige conta aprovada" ON public.%I AS RESTRICTIVE FOR SELECT TO authenticated USING ((SELECT public.is_approved_user()))', t);
  END LOOP;
  -- Blog: leitura continua pública, só conta aprovada altera
  FOREACH c IN ARRAY ARRAY['INSERT','UPDATE','DELETE'] LOOP
    EXECUTE format('DROP POLICY IF EXISTS %I ON public.blog_posts', 'Exige conta aprovada ' || c);
    EXECUTE format('CREATE POLICY %I ON public.blog_posts AS RESTRICTIVE FOR %s TO authenticated %s', 'Exige conta aprovada ' || c, c,
      CASE c WHEN 'INSERT' THEN 'WITH CHECK ((SELECT public.is_approved_user()))' ELSE 'USING ((SELECT public.is_approved_user()))' END);
    -- Arquivos (documentos de processos, modelos e imagens do blog)
    EXECUTE format('DROP POLICY IF EXISTS %I ON storage.objects', 'Exige conta aprovada ' || c);
    EXECUTE format('CREATE POLICY %I ON storage.objects AS RESTRICTIVE FOR %s TO authenticated %s', 'Exige conta aprovada ' || c, c,
      CASE c WHEN 'INSERT' THEN 'WITH CHECK ((SELECT public.is_approved_user()))' ELSE 'USING ((SELECT public.is_approved_user()))' END);
  END LOOP;
END $$;
COMMIT;
