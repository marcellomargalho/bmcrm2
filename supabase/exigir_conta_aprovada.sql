-- Contas pendentes não podem ler nem alterar dados de clientes, processos, tarefas e atendimentos.
-- Rodar depois de fix_profiles_privilege_escalation.sql.
BEGIN;

CREATE OR REPLACE FUNCTION public.is_approved_user()
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public
AS $$ SELECT EXISTS (SELECT 1 FROM public.profiles WHERE id = auth.uid() AND is_approved = true); $$;
REVOKE ALL ON FUNCTION public.is_approved_user() FROM public, anon;
GRANT EXECUTE ON FUNCTION public.is_approved_user() TO authenticated;

-- Administrador só tem poder de administrador se a conta estiver aprovada
ALTER POLICY "profiles_select_admins" ON public.profiles
  USING (get_user_role() = 'Administrador' AND public.is_approved_user());
ALTER POLICY "profiles_update_admins" ON public.profiles
  USING (get_user_role() = 'Administrador' AND public.is_approved_user())
  WITH CHECK (get_user_role() = 'Administrador' AND public.is_approved_user());

-- Política RESTRICTIVE: soma-se às existentes, sem ampliar o acesso de ninguém
DO $$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['clients','appointments','processes','process_clients','process_movements',
    'process_deadlines','process_documents','process_notes','process_members','tasks','task_comments']
  LOOP
    EXECUTE format('DROP POLICY IF EXISTS "Exige conta aprovada" ON public.%I', t);
    EXECUTE format('CREATE POLICY "Exige conta aprovada" ON public.%I AS RESTRICTIVE FOR ALL TO authenticated USING ((SELECT public.is_approved_user())) WITH CHECK ((SELECT public.is_approved_user()))', t);
  END LOOP;
END $$;

COMMIT;
