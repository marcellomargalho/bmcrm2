-- Exclusão de contas: exige Administrador aprovado (antes, chamada sem login passava na checagem)
-- e impede apagar conta com registros vinculados (clientes seriam apagados em cascata).
BEGIN;
CREATE OR REPLACE FUNCTION public.delete_user_by_admin(user_id_to_delete uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, auth
AS $$
DECLARE v text;
BEGIN
  IF NOT public.is_approved_user() OR public.get_user_role() IS DISTINCT FROM 'Administrador' THEN
    RAISE EXCEPTION 'Apenas administradores aprovados podem excluir usuários.';
  END IF;
  IF user_id_to_delete = auth.uid() THEN
    RAISE EXCEPTION 'Você não pode excluir a própria conta.';
  END IF;
  SELECT string_agg(n || ' ' || nome, ', ') INTO v FROM (
    SELECT 'tarefa(s)' nome, count(*) n FROM public.tasks WHERE user_id = user_id_to_delete
    UNION ALL SELECT 'cliente(s)', count(*) FROM public.clients WHERE user_id = user_id_to_delete
    UNION ALL SELECT 'processo(s)', count(*) FROM public.processes WHERE user_id = user_id_to_delete
    UNION ALL SELECT 'audiência(s)', count(*) FROM public.hearings WHERE user_id = user_id_to_delete
    UNION ALL SELECT 'compromisso(s)', count(*) FROM public.appointments WHERE user_id = user_id_to_delete
    UNION ALL SELECT 'modelo(s)', count(*) FROM public.document_templates WHERE user_id = user_id_to_delete
  ) x WHERE n > 0;
  IF v IS NOT NULL THEN
    RAISE EXCEPTION 'Esta conta tem registros vinculados: %. Transfira-os antes de excluir ou apenas retire a aprovação da conta.', v;
  END IF;
  DELETE FROM auth.users WHERE id = user_id_to_delete;
END;
$$;
REVOKE ALL ON FUNCTION public.delete_user_by_admin(uuid) FROM public, anon;
GRANT EXECUTE ON FUNCTION public.delete_user_by_admin(uuid) TO authenticated;
COMMIT;
