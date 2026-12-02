import { serve } from 'https://deno.land/std@0.168.0/http/server.ts'
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2'

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
}

interface SendWhatsAppPayload {
  hearingId: string
  phones?: string[]
  customMessage?: string
}

function normalizePhoneBR(raw: string): string | null {
  const digits = raw.replace(/\D/g, '')
  if (digits.length < 10) return null
  if (digits.startsWith('55') && (digits.length === 12 || digits.length === 13)) {
    return digits
  }
  if (digits.length === 10 || digits.length === 11) {
    return `55${digits}`
  }
  return digits
}

function formatDateBR(dateStr?: string | null): string {
  if (!dateStr) return 'Não informada'
  const parts = dateStr.slice(0, 10).split('-')
  if (parts.length === 3) return `${parts[2]}/${parts[1]}/${parts[0]}`
  return dateStr
}

function safeMeetingLink(link: unknown): string | null {
  if (!link || typeof link !== 'string') return null
  try {
    const url = new URL(link.trim())
    if (url.protocol !== 'https:') return null
    return url.toString()
  } catch {
    return null
  }
}

function buildHearingMessage(hearing: any): string {
  const formattedDate = formatDateBR(hearing.hearing_date)
  const formattedTime = (hearing.hearing_time || '').slice(0, 5)
  const typeLabel =
    hearing.hearing_type === 'Outro'
      ? hearing.custom_hearing_type || 'Outro'
      : hearing.hearing_type
  const link = safeMeetingLink(hearing.link)

  const lines = [
    '*Lembrete de Audiência*',
    '',
    `*Processo:* ${hearing.process_number}`,
    `*Cliente:* ${hearing.client_name}`,
    `*Tipo:* ${typeLabel}`,
    `*Data:* ${formattedDate} às ${formattedTime}`,
  ]

  if (hearing.comarca) lines.push(`*Comarca:* ${hearing.comarca}`)
  if (hearing.subject) lines.push(`*Assunto:* ${hearing.subject}`)
  if (link) lines.push(`*Sala Virtual:* ${link}`)
  if (hearing.observations) lines.push(`*Obs.:* ${hearing.observations}`)

  lines.push('', '_Brenda Margalho Advocacia_')
  return lines.join('\n')
}

function cleanSecret(val?: string | null): string {
  if (!val) return ''
  return val.trim().replace(/^["']+|["']+$/g, '').trim()
}

function extractZapiInstanceId(raw?: string | null): string {
  const cleaned = cleanSecret(raw)
  const omniMatch = cleaned.match(/\/channels\/([^/]+)/i)
  if (omniMatch) return omniMatch[1].trim()
  const legacyMatch = cleaned.match(/\/instances\/([^/]+)/i)
  return legacyMatch ? legacyMatch[1].trim() : cleaned
}

function extractZapiToken(raw?: string | null): string {
  const cleaned = cleanSecret(raw)
  const match = cleaned.match(/\/token\/([^/]+)/i)
  return match ? match[1].trim() : cleaned
}

function maskSecret(val: string): string {
  if (val.length <= 8) return `(${val.length} chars)`
  return `${val.slice(0, 4)}...${val.slice(-4)} (${val.length} chars)`
}

async function sendZapiText({
  instanceId,
  token,
  clientToken,
  phone,
  message,
}: {
  instanceId: string
  token: string
  clientToken?: string
  phone: string
  message: string
}): Promise<{ success: boolean; error?: string; messageId?: string }> {
  try {
    const headers: Record<string, string> = {
      'Content-Type': 'application/json',
      'Authorization': `Bearer ${token}`,
    }
    if (clientToken) {
      headers['Client-Token'] = clientToken
    }

    const url = `https://api.omni.z-api.io/v1/channels/${encodeURIComponent(instanceId)}/messages`
    const res = await fetch(url, {
      method: 'POST',
      headers,
      body: JSON.stringify({
        recipient: { identifier: phone },
        content: {
          type: 'TEXT',
          body: { message },
        },
      }),
    })

    const data = await res.json().catch(() => ({}))
    if (!res.ok || data?.error) {
      const baseErr = data?.message || data?.error || `HTTP ${res.status} ao chamar Z-API Omni.`
      return {
        success: false,
        error: `${baseErr} [Canal: ${maskSecret(instanceId)} | Token: ${maskSecret(token)}]`,
      }
    }

    return {
      success: true,
      messageId: data?.messageId || data?.zapiMessageId || data?.id || undefined,
    }
  } catch (err) {
    return { success: false, error: String(err) }
  }
}

serve(async (req) => {
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: corsHeaders })
  }

  if (req.method !== 'POST') {
    return new Response(JSON.stringify({ error: 'Method Not Allowed' }), {
      status: 405,
      headers: { ...corsHeaders, 'Content-Type': 'application/json' },
    })
  }

  // ─── 1. Validar autenticação do usuário ───────────────────────────────
  const authHeader = req.headers.get('Authorization')
  if (!authHeader) {
    return new Response(JSON.stringify({ error: 'Não autorizado: cabeçalho ausente.' }), {
      status: 401,
      headers: { ...corsHeaders, 'Content-Type': 'application/json' },
    })
  }

  const supabaseUrl = Deno.env.get('SUPABASE_URL') ?? ''
  const serviceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? ''
  const anonKey = Deno.env.get('SUPABASE_ANON_KEY') ?? ''

  const supabase = createClient(supabaseUrl, serviceRoleKey)
  const supabaseClient = createClient(supabaseUrl, anonKey, {
    global: { headers: { Authorization: authHeader } },
  })

  const {
    data: { user },
    error: authError,
  } = await supabaseClient.auth.getUser()

  if (authError || !user) {
    return new Response(JSON.stringify({ error: 'Sessão inválida ou expirada.' }), {
      status: 401,
      headers: { ...corsHeaders, 'Content-Type': 'application/json' },
    })
  }

  // ─── 2. Ler credenciais Z-API dos Secrets ─────────────────────────────
  const instanceId = extractZapiInstanceId(Deno.env.get('ZAPI_INSTANCE_ID'))
  const zapiToken = extractZapiToken(Deno.env.get('ZAPI_TOKEN'))
  const clientToken = cleanSecret(Deno.env.get('ZAPI_CLIENT_TOKEN')) || undefined

  if (!instanceId || !zapiToken) {
    return new Response(
      JSON.stringify({
        error: 'Credenciais Z-API não configuradas (ZAPI_INSTANCE_ID / ZAPI_TOKEN) nos Secrets do Supabase.',
      }),
      {
        status: 500,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' },
      }
    )
  }

  try {
    const body: SendWhatsAppPayload = await req.json()
    if (!body?.hearingId) {
      return new Response(JSON.stringify({ error: 'hearingId é obrigatório.' }), {
        status: 400,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' },
      })
    }

    const { data: hearing, error: hearingError } = await supabase
      .from('hearings')
      .select('*')
      .eq('id', body.hearingId)
      .maybeSingle()

    if (hearingError || !hearing) {
      return new Response(JSON.stringify({ error: hearingError?.message || 'Audiência não encontrada.' }), {
        status: 404,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' },
      })
    }

    // Resolve destinatários: explícitos -> audiência -> globais
    let rawPhones: string[] = Array.isArray(body.phones) ? body.phones : []
    if (rawPhones.length === 0 && hearing.notification_phones) {
      rawPhones = String(hearing.notification_phones)
        .split(',')
        .map((p) => p.trim())
        .filter(Boolean)
    }
    if (rawPhones.length === 0) {
      const { data: settings } = await supabase
        .from('email_notification_settings')
        .select('whatsapp_phones')
        .limit(1)
        .maybeSingle()
      rawPhones = Array.isArray(settings?.whatsapp_phones) ? settings.whatsapp_phones : []
    }

    const normalizedPhones = [...new Set(rawPhones.map(normalizePhoneBR).filter((p): p is string => Boolean(p)))]
    if (normalizedPhones.length === 0) {
      return new Response(
        JSON.stringify({ error: 'Nenhum número de WhatsApp válido informado.' }),
        {
          status: 400,
          headers: { ...corsHeaders, 'Content-Type': 'application/json' },
        }
      )
    }

    const message = (body.customMessage || '').trim() || buildHearingMessage(hearing)
    const results: { phone: string; success: boolean; error?: string; messageId?: string }[] = []

    for (const phone of normalizedPhones) {
      const sendRes = await sendZapiText({
        instanceId,
        token: zapiToken,
        clientToken,
        phone,
        message,
      })

      results.push({ phone, ...sendRes })

      await supabase.from('hearing_logs').insert([
        {
          hearing_id: hearing.id,
          notification_type: 'manual_whatsapp',
          channel: 'whatsapp',
          recipient: phone,
          status: sendRes.success ? 'success' : 'error',
          error_message: sendRes.error || null,
        },
      ])
    }

    const sentCount = results.filter((r) => r.success).length
    return new Response(
      JSON.stringify({
        success: sentCount > 0,
        sentCount,
        total: results.length,
        results,
      }),
      {
        status: sentCount > 0 ? 200 : 502,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' },
      }
    )
  } catch (err) {
    return new Response(JSON.stringify({ error: String(err) }), {
      status: 500,
      headers: { ...corsHeaders, 'Content-Type': 'application/json' },
    })
  }
})
