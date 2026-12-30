-- =====================================================================
-- CORREÇÃO DE SEGURANÇA (URGENTE): ESCALAÇÃO DE PRIVILÉGIOS EM PROFILES
-- Impede que usuários comuns ou recém-cadastrados aprovem a própria
-- conta (is_approved = true) ou alterem sua função (role = 'Administrador').
--
-- 👉 EXECUTE ESTE SCRIPT NO SQL EDITOR DO SUPABASE DASHBOARD IMEDIATAMENTE.
-- =====================================================================

-- 1. Garantir função SECURITY DEFINER de verificação de administrador aprovado
CREATE OR REPLACE FUNCTION public.is_approved_admin()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.profiles
    WHERE id = auth.uid()
      AND is_approved = true
      AND role IN ('Administrador', 'Advogado com Controladoria')
  );
$$;

REVOKE ALL ON FUNCTION public.is_approved_admin() FROM public;
GRANT EXECUTE ON FUNCTION public.is_approved_admin() TO authenticated;

-- 2. Trigger de proteção em nível de banco (defesa em profundidade)
--    Bloqueia alteração de is_approved, role e email por qualquer usuário
--    que não seja um Administrador aprovado (ou service_role / SQL Editor).
CREATE OR REPLACE FUNCTION public.protect_profile_privileged_fields()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  -- O PostgREST atual envia as claims em JSON (request.jwt.claims); o formato antigo fica como reserva
  jwt_role text := COALESCE(
    NULLIF(current_setting('request.jwt.claims', true), '')::jsonb ->> 'role',
    NULLIF(current_setting('request.jwt.claim.role', true), '')
  );
BEGIN
  -- Cadastro novo (Supabase Auth): a função escolhida vem do próprio usuário, então nasce sem aprovação
  IF TG_OP = 'INSERT' AND session_user = 'supabase_auth_admin' THEN
    NEW.is_approved := false;
    IF NEW.role IS NULL OR NEW.role IN ('Administrador', 'Advogado com Controladoria') THEN
      NEW.role := 'Advogado';
    END IF;
    RETURN NEW;
  END IF;

  -- Chamadas diretas via service_role / SQL Editor (sem JWT de usuário final) passam
  IF jwt_role IS NULL OR jwt_role = 'service_role' THEN
    RETURN NEW;
  END IF;

  -- Administradores aprovados podem gerenciar aprovação, função e e-mail
  IF public.is_approved_admin() THEN
    RETURN NEW;
  END IF;

  IF TG_OP = 'INSERT' THEN
    NEW.is_approved := false;
    IF NEW.role IS NULL OR NEW.role IN ('Administrador', 'Advogado com Controladoria') THEN
      NEW.role := 'Advogado';
    END IF;
    RETURN NEW;
  END IF;

  IF TG_OP = 'UPDATE' THEN
    IF NEW.is_approved IS DISTINCT FROM OLD.is_approved THEN
      RAISE EXCEPTION 'Permissão negada: apenas administradores aprovados podem alterar is_approved.';
    END IF;
    IF NEW.role IS DISTINCT FROM OLD.role THEN
      RAISE EXCEPTION 'Permissão negada: apenas administradores aprovados podem alterar a função (role).';
    END IF;
    IF NEW.email IS DISTINCT FROM OLD.email THEN
      RAISE EXCEPTION 'Permissão negada: apenas administradores aprovados podem alterar o e-mail.';
    END IF;
    RETURN NEW;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_protect_profile_privileged_fields ON public.profiles;
CREATE TRIGGER trg_protect_profile_privileged_fields
  BEFORE INSERT OR UPDATE ON public.profiles
  FOR EACH ROW
  EXECUTE FUNCTION public.protect_profile_privileged_fields();

-- 3. Reforçar políticas RLS de INSERT e UPDATE em public.profiles
DROP POLICY IF EXISTS "Usuários podem inserir seus próprios perfis" ON public.profiles;
DROP POLICY IF EXISTS "Users can insert own profile" ON public.profiles;
CREATE POLICY "Usuários podem inserir seus próprios perfis"
  ON public.profiles
  FOR INSERT
  TO authenticated
  WITH CHECK (
    id = auth.uid()
    AND is_approved = false
    AND (role IS NULL OR role NOT IN ('Administrador', 'Advogado com Controladoria'))
  );

DROP POLICY IF EXISTS "Usuários podem atualizar seus próprios perfis" ON public.profiles;
DROP POLICY IF EXISTS "Users can update own profile" ON public.profiles;
CREATE POLICY "Usuários podem atualizar seus próprios perfis"
  ON public.profiles
  FOR UPDATE
  TO authenticated
  USING (id = auth.uid())
  WITH CHECK (id = auth.uid());

-- 4. Auditoria rápida: listar todos os perfis para conferir se há contas desconhecidas
-- SELECT id, name, email, role, is_approved, created_at
-- FROM public.profiles
-- ORDER BY is_approved DESC, created_at DESC;
