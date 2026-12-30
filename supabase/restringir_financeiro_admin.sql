-- Contratos financeiros: somente Administrador com conta aprovada.
-- Depende de public.is_approved_user() (exigir_conta_aprovada.sql).
BEGIN;
ALTER TABLE public.financeiro_contratos ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Allow all actions" ON public.financeiro_contratos;
DROP POLICY IF EXISTS "Somente administrador aprovado" ON public.financeiro_contratos;
CREATE POLICY "Somente administrador aprovado" ON public.financeiro_contratos
  FOR ALL TO authenticated
  USING ((SELECT get_user_role() = 'Administrador' AND public.is_approved_user()))
  WITH CHECK ((SELECT get_user_role() = 'Administrador' AND public.is_approved_user()));
REVOKE ALL ON public.financeiro_contratos FROM anon;
COMMIT;
