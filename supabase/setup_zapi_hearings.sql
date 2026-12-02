-- =====================================================================
-- INTEGRAÇÃO Z-API (WHATSAPP) PARA NOTIFICAÇÃO DE AUDIÊNCIAS
-- Execute este script no SQL Editor do seu Dashboard do Supabase.
-- =====================================================================

-- 1. Campo opcional de telefones WhatsApp específicos por audiência (separados por vírgula)
ALTER TABLE public.hearings
  ADD COLUMN IF NOT EXISTS notification_phones text;

-- 2. Campos globais de WhatsApp na tabela de configurações de notificação
ALTER TABLE public.email_notification_settings
  ADD COLUMN IF NOT EXISTS whatsapp_enabled boolean DEFAULT false,
  ADD COLUMN IF NOT EXISTS whatsapp_phones text[] DEFAULT '{}'::text[];

-- 3. Canal do disparo nos logs ('email' | 'whatsapp')
ALTER TABLE public.hearing_logs
  ADD COLUMN IF NOT EXISTS channel text NOT NULL DEFAULT 'email';

-- 4. Substituir constraint antiga (hearing_id, notification_type) por índice único
--    por canal apenas para os alertas automáticos (1_day_before e 15_minutes_before),
--    permitindo disparos pontuais/manuais múltiplos ('manual_whatsapp') sem conflito.
ALTER TABLE public.hearing_logs
  DROP CONSTRAINT IF EXISTS hearing_logs_unique_notification;

DROP INDEX IF EXISTS public.hearing_logs_unique_auto_notification;

CREATE UNIQUE INDEX hearing_logs_unique_auto_notification
  ON public.hearing_logs (hearing_id, notification_type, channel)
  WHERE notification_type IN ('1_day_before', '15_minutes_before');
