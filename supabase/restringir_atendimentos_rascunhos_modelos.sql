-- Depende de public.is_approved_user() (exigir_conta_aprovada.sql).
BEGIN;
-- 1. Atendimentos: Administrador e advogados veem tudo; os demais, só o que eles mesmos criaram
DROP POLICY IF EXISTS "Atendimentos só para advogados" ON public.appointments;
CREATE POLICY "Atendimentos só para advogados" ON public.appointments
  AS RESTRICTIVE FOR ALL TO authenticated
  USING (user_id = auth.uid() OR (SELECT get_user_role()) IN ('Administrador', 'Advogado', 'Advogado com Controladoria'))
  WITH CHECK (user_id = auth.uid() OR (SELECT get_user_role()) IN ('Administrador', 'Advogado', 'Advogado com Controladoria'));

-- 2. Rascunhos do blog: visitante só lê artigo publicado
DROP POLICY IF EXISTS "Visitante só lê publicados" ON public.blog_posts;
CREATE POLICY "Visitante só lê publicados" ON public.blog_posts
  AS RESTRICTIVE FOR SELECT TO anon USING (published IS TRUE);
DROP POLICY IF EXISTS "Conta pendente só lê publicados" ON public.blog_posts;
CREATE POLICY "Conta pendente só lê publicados" ON public.blog_posts
  AS RESTRICTIVE FOR SELECT TO authenticated USING (published IS TRUE OR (SELECT public.is_approved_user()));

-- 3. Modelos de documentos: lista e arquivos só para contas aprovadas
REVOKE ALL ON public.document_templates FROM anon;
DROP POLICY IF EXISTS "Public Access" ON storage.objects;
DROP POLICY IF EXISTS "Contas aprovadas leem modelos" ON storage.objects;
CREATE POLICY "Contas aprovadas leem modelos" ON storage.objects
  FOR SELECT TO authenticated
  USING (bucket_id = 'document_templates' AND (SELECT public.is_approved_user()));
COMMIT;

-- 4. SÓ DEPOIS de publicar o CRM com links temporários (DocumentManagement.tsx):
-- UPDATE storage.buckets SET public = false WHERE id = 'document_templates';
