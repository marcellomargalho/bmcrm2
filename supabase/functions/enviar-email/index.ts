import { serve } from "https://deno.land/std@0.168.0/http/server.ts"

// Publicada com verify_jwt desligado: quem chama é o gatilho do banco.
// Por isso só aceita o id de um atendimento recente que ainda não gerou e-mail.
const RESEND_API_KEY = Deno.env.get("RESEND_API_KEY")
const URL_BANCO = Deno.env.get("SUPABASE_URL")
const CHAVE = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? ""
const TO_EMAIL = 'marcellomargalho@gmail.com'

const resposta = (corpo: unknown, status: number) =>
  new Response(JSON.stringify(corpo), { status, headers: { "Content-Type": "application/json" } })

const esc = (v: unknown) =>
  String(v ?? '').replace(/[&<>"']/g, (c) => `&#${c.charCodeAt(0)};`)

const atualizar = (filtro: string, valor: string | null) =>
  fetch(`${URL_BANCO}/rest/v1/appointments?${filtro}`, {
    method: "PATCH",
    headers: { apikey: CHAVE, Authorization: `Bearer ${CHAVE}`, "Content-Type": "application/json", Prefer: "return=representation" },
    body: JSON.stringify({ email_enviado_em: valor }),
  })

serve(async (req) => {
  try {
    const id = (await req.json())?.record?.id
    if (typeof id !== "string" || !/^[0-9a-f-]{36}$/i.test(id)) return resposta({ error: "Pedido inválido" }, 400)

    // Reserva o envio de forma atômica: cada atendimento gera no máximo um e-mail
    const desde = new Date(Date.now() - 15 * 60 * 1000).toISOString()
    const reserva = await atualizar(`id=eq.${id}&email_enviado_em=is.null&created_at=gte.${desde}`, new Date().toISOString())
    if (!reserva.ok) {
      console.error("Falha ao consultar atendimento:", reserva.status)
      return resposta({ error: "Falha ao consultar" }, 500)
    }
    const [record] = await reserva.json()
    if (!record) return resposta({ error: "Pedido não encontrado ou já avisado" }, 404)

    const data = record.preferred_date ? String(record.preferred_date).split("-").reverse().join("/") : "N/A"
    const res = await fetch("https://api.resend.com/emails", {
      method: "POST",
      headers: { "Content-Type": "application/json", Authorization: `Bearer ${RESEND_API_KEY}` },
      body: JSON.stringify({
        from: `CRM BMJURIS <onboarding@resend.dev>`,
        to: TO_EMAIL,
        subject: `🚨 Novo Atendimento: ${String(record.visitor_name ?? "").replace(/[\r\n]+/g, " ").slice(0, 120)}`,
        html: `
          <div style="font-family: sans-serif; max-width: 600px; color: #333;">
            <div style="background-color: #0f1a1e; padding: 20px; text-align: center;">
              <h2 style="color: #e9c176; margin: 0;">Novo Atendimento Recebido!</h2>
            </div>
            <div style="padding: 20px; border: 1px solid #ddd;">
              <p><strong>Nome:</strong> ${esc(record.visitor_name)}</p>
              <p><strong>WhatsApp:</strong> ${esc(record.visitor_phone)}</p>
              <p><strong>E-mail:</strong> ${esc(record.visitor_email || "Não informado")}</p>
              <p><strong>Área de Interesse:</strong> ${esc(record.area_interesse || "Não informado")}</p>
              <p><strong>Data/Hora Preferida:</strong> ${esc(data)} às ${esc(record.preferred_time || "N/A")}</p>
              <div style="background-color: #f7f7f7; padding: 15px; border-radius: 8px;">
                <p style="margin-top: 0; font-weight: bold;">Contexto / Descrição:</p>
                <p style="white-space: pre-wrap; margin-bottom: 0;">${esc(record.description || "Nenhuma descrição fornecida pelo lead.")}</p>
              </div>
              <p><i>Faça login no <a href="https://crm.bmjuris.com.br" style="color: #e9c176;">seu painel CRM</a> para realizar a triagem.</i></p>
            </div>
          </div>
        `,
      }),
    })

    const dados = await res.json()
    if (!res.ok) {
      console.error("Resend recusou o envio:", res.status)
      await atualizar(`id=eq.${id}`, null)
      return resposta({ error: "Falha no envio" }, 502)
    }
    return resposta({ id: dados.id }, 200)
  } catch (error) {
    console.error("Erro:", (error as Error).message)
    return resposta({ error: "Erro interno" }, 500)
  }
})
