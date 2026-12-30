-- =====================================================================
-- CORREÇÃO DEFINITIVA (SEM RECURSÃO INFINITA): RLS EM PROFILES
-- Erro corrigido: "infinite recursion detected in policy for relation 'profiles'"
-- Causa do erro anterior: a política fazia um sub-SELECT na própria tabela
--                         'profiles', gerando um loop infinito no PostgreSQL.
-- Solução: Usar avaliação direta de colunas (sem sub-select) para leitura
--          e função SECURITY DEFINER para checagem de administrador.
--
-- 👉 EXECUTE ESTE SCRIPT NO SQL EDITOR DO SUPABASE DASHBOARD AGORA.
-- =====================================================================

-- 1. Garantir que a função SECURITY DEFINER de admin existe e não causa recursão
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

-- 2. Habilitar RLS na tabela profiles
ALTER TABLE IF EXISTS public.profiles ENABLE ROW LEVEL SECURITY;

-- 3. Limpar TODAS as políticas antigas de profiles para remover a recursão
DROP POLICY IF EXISTS "Usuários podem ver seus próprios perfis" ON public.profiles;
DROP POLICY IF EXISTS "Perfis próprios visíveis" ON public.profiles;
DROP POLICY IF EXISTS "Users can view own profile" ON public.profiles;
DROP POLICY IF EXISTS "Public profiles are viewable by everyone" ON public.profiles;
DROP POLICY IF EXISTS "Usuários aprovados podem ver perfis" ON public.profiles;
DROP POLICY IF EXISTS "Usuários podem ver perfis aprovados" ON public.profiles;
DROP POLICY IF EXISTS "Approved users can view all approved profiles" ON public.profiles;
DROP POLICY IF EXISTS "Usuários aprovados podem ver outros perfis aprovados" ON public.profiles;
DROP POLICY IF EXISTS "Authenticated users can view approved profiles" ON public.profiles;
DROP POLICY IF EXISTS "Usuários autenticados podem ver perfis" ON public.profiles;
DROP POLICY IF EXISTS "Usuários podem atualizar seus próprios perfis" ON public.profiles;
DROP POLICY IF EXISTS "Users can update own profile" ON public.profiles;
DROP POLICY IF EXISTS "Administradores podem atualizar qualquer perfil" ON public.profiles;
DROP POLICY IF EXISTS "Usuários podem inserir seus próprios perfis" ON public.profiles;
DROP POLICY IF EXISTS "Users can insert own profile" ON public.profiles;

-- 4. POLÍTICA DE LEITURA (SELECT):
--    - Cada usuário pode ler seu próprio perfil (id = auth.uid()) -> Permite login mesmo se ainda pendente
--    - Usuários autenticados podem ver perfis aprovados (is_approved = true) -> Lista de responsáveis em tarefas
--    * ATENÇÃO: NÃO HÁ SUBQUERY AQUI! Avaliação direta de colunas -> IMPOSSÍVEL dar recursão infinita!
CREATE POLICY "Usuários autenticados podem ver perfis"
  ON public.profiles
  FOR SELECT
  TO authenticated
  USING (
    id = auth.uid()
    OR is_approved = true
  );

-- 5. TRIGGER DE PROTEÇÃO: impede que usuários comuns alterem is_approved, role ou email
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

  IF jwt_role IS NULL OR jwt_role = 'service_role' THEN
    RETURN NEW;
  END IF;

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

-- 6. POLÍTICA DE ATUALIZAÇÃO (UPDATE) - Usuário comum:
--    Cada usuário só pode editar o próprio perfil (campos privilegiados protegidos pelo trigger acima)
CREATE POLICY "Usuários podem atualizar seus próprios perfis"
  ON public.profiles
  FOR UPDATE
  TO authenticated
  USING (id = auth.uid())
  WITH CHECK (id = auth.uid());

-- 7. POLÍTICA DE ATUALIZAÇÃO (UPDATE) - Administrador:
--    Usa a função SECURITY DEFINER is_approved_admin() (bypassa RLS, sem recursão)
CREATE POLICY "Administradores podem atualizar qualquer perfil"
  ON public.profiles
  FOR UPDATE
  TO authenticated
  USING (public.is_approved_admin())
  WITH CHECK (public.is_approved_admin());

-- 8. POLÍTICA DE INSERÇÃO (INSERT):
--    Permite criação do próprio perfil apenas como pendente e sem cargo administrativo
CREATE POLICY "Usuários podem inserir seus próprios perfis"
  ON public.profiles
  FOR INSERT
  TO authenticated
  WITH CHECK (
    id = auth.uid()
    AND is_approved = false
    AND (role IS NULL OR role NOT IN ('Administrador', 'Advogado com Controladoria'))
  );
