-- TRIAGEM NO ATENDIMENTO: aplicar ANTES de publicar o novo site e a nova tela do CRM.
-- Só acrescenta colunas; não altera nem apaga atendimentos existentes.
ALTER TABLE public.appointments
  ADD COLUMN IF NOT EXISTS triagem jsonb,
  ADD COLUMN IF NOT EXISTS urgencia text NOT NULL DEFAULT 'normal' CHECK (urgencia IN ('alta', 'media', 'normal')),
  ADD COLUMN IF NOT EXISTS urgencia_motivo text,
  ADD COLUMN IF NOT EXISTS consentimento_em timestamptz,
  ADD COLUMN IF NOT EXISTS client_id uuid REFERENCES public.clients(id) ON DELETE SET NULL;

CREATE INDEX IF NOT EXISTS idx_appointments_client_id ON public.appointments (client_id);

-- Só consulta: conferir quem pode ler e gravar atendimentos (o visitante anônimo deve apenas inserir).
SELECT policyname, cmd, roles, qual, with_check FROM pg_policies
WHERE schemaname = 'public' AND tablename = 'appointments';
