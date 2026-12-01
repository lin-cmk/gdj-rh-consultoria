const contexts = new Set(['consultoria', 'empresa_cliente'])
const fields = [
  'crm_vacancy_id', 'title', 'source_system', 'salary_value', 'salary_currency',
  'negotiated_percentage', 'closing_deadline', 'payment_conditions',
  'replacement_warranty_state', 'replacement_warranty_months', 'closure_status',
  'commercial_approval_state', 'confirmed_total',
]

function send(res, status, payload, allow = 'GET') {
  res.setHeader('Cache-Control', 'no-store')
  res.setHeader('Content-Type', 'application/json; charset=utf-8')
  if (status === 405) res.setHeader('Allow', allow)
  return res.status(status).json(payload)
}

function header(req, name) {
  const headers = req.headers || {}
  return headers[name.toLowerCase()] || headers[name] || ''
}

function parseAuth(req) {
  const match = /^Bearer\s+([^\s]+)$/i.exec(String(header(req, 'authorization')).trim())
  return match?.[1] || null
}

function pickVacancy(row) {
  if (!row || typeof row !== 'object' || Array.isArray(row)) return null
  return Object.fromEntries(fields.map(field => [field, row[field] ?? null]))
}

function getQuery(req, key) {
  const value = req.query?.[key]
  return Array.isArray(value) ? value[0] : value
}

function mapDatabaseError(error) {
  if (error?.code === '42501') return { status: 403, code: 'access_denied', message: 'A sessão não tem vínculo ativo para este contexto.' }
  return { status: 502, code: 'database_unavailable', message: 'Não foi possível concluir a operação.' }
}

export function createPortalVagasHandler({ clientFactory, env = process.env } = {}) {
  return async function portalVagasHandler(req, res) {
    res.setHeader('Cache-Control', 'no-store')
    // Pedidos de vaga saíram daqui: o caminho único é /api/portal/solicitacoes.
    if (req.method === 'POST') {
      return send(res, 405, { ok: false, error: { code: 'use_solicitacoes', message: 'Envie pedidos de vaga para /api/portal/solicitacoes.' } })
    }
    if (req.method !== 'GET') {
      return send(res, 405, { ok: false, error: { code: 'method_not_allowed' } })
    }

    const token = parseAuth(req)
    if (!token) return send(res, 401, { ok: false, error: { code: 'unauthenticated' } })

    const url = env.GDJ_PORTAL_SUPABASE_URL
    const key = env.GDJ_PORTAL_SUPABASE_ANON_KEY
    if (!url || !key) return send(res, 503, { ok: false, error: { code: 'portal_not_configured' } })

    let client
    try {
      const makeClient = clientFactory || (await import('@supabase/supabase-js')).createClient
      client = makeClient(url, key, {
        auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false },
        global: { headers: { Authorization: `Bearer ${token}` } },
      })
    } catch {
      return send(res, 503, { ok: false, error: { code: 'portal_not_configured' } })
    }

    let authData, authError
    try {
      ({ data: authData, error: authError } = await client.auth.getUser(token))
    } catch {
      return send(res, 502, { ok: false, error: { code: 'auth_unavailable' } })
    }
    if (authError || !authData?.user?.id) {
      return send(res, 401, { ok: false, error: { code: 'invalid_session' } })
    }

    if (Object.keys(req.query || {}).some(key => !['contextKind', 'id'].includes(key))) {
      return send(res, 400, { ok: false, error: { code: 'invalid_query' } })
    }
    const contextKind = getQuery(req, 'contextKind')
    const vacancyId = getQuery(req, 'id')
    if (!contexts.has(contextKind) || (vacancyId !== undefined
      && (typeof vacancyId !== 'string' || vacancyId.length < 1 || vacancyId.length > 200))) {
      return send(res, 400, { ok: false, error: { code: 'invalid_query' } })
    }
    let data, error
    try {
      ({ data, error } = vacancyId === undefined
        ? await client.rpc('gdj_portal_listar_vagas', { p_context_kind: contextKind })
        : await client.rpc('gdj_portal_detalhar_vaga', { p_context_kind: contextKind, p_crm_vacancy_id: vacancyId }))
    } catch {
      return send(res, 502, { ok: false, error: { code: 'database_unavailable' } })
    }
    if (error) {
      const mapped = mapDatabaseError(error)
      return send(res, mapped.status, { ok: false, error: { code: mapped.code, message: mapped.message } })
    }
    const rows = Array.isArray(data) ? data : []
    return send(res, 200, { ok: true, data: rows.map(pickVacancy).filter(Boolean) })
  }
}

export default createPortalVagasHandler()
