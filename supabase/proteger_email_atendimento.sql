-- A função enviar-email busca o atendimento pelo id e registra o envio aqui (um e-mail por pedido).
-- Aplicar ANTES de publicar a função enviar-email; o gatilho deixa de enviar dados pessoais na chamada.
BEGIN;
ALTER TABLE public.appointments ADD COLUMN IF NOT EXISTS email_enviado_em timestamptz;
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
    body := jsonb_build_object('record', jsonb_build_object('id', NEW.id))
  );
  RETURN NEW;
END;
$$;
NOTIFY pgrst, 'reload schema';
COMMIT;
