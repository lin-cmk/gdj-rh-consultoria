const contexts = new Set(['consultoria', 'empresa_cliente'])
const fields = [
  'crm_vacancy_id', 'title', 'source_system', 'salary_value', 'salary_currency',
  'negotiated_percentage', 'closing_deadline', 'payment_conditions',
  'replacement_warranty_state', 'replacement_warranty_months', 'closure_status',
  'commercial_approval_state', 'confirmed_total',
]
const acceptedCreateFields = new Set([
  'contextKind', 'idempotencyKey', 'title', 'description', 'location',
  'quantity', 'workArrangement', 'requirements',
])
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i

function send(res, status, payload, allow = 'GET, POST') {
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

function optionalText(body, key, maxLength) {
  if (body[key] === undefined || body[key] === null) return null
  return typeof body[key] === 'string' && body[key].trim().length <= maxLength
    ? body[key].trim() || null
    : undefined
}

function validateCreate(body) {
  if (!body || typeof body !== 'object' || Array.isArray(body)) return null
  if (Object.keys(body).some(key => !acceptedCreateFields.has(key))) return null
  if (!contexts.has(body.contextKind) || !uuid.test(body.idempotencyKey || '')
    || typeof body.title !== 'string' || !body.title.trim() || body.title.trim().length > 160) return null
  const description = optionalText(body, 'description', 5000)
  const location = optionalText(body, 'location', 300)
  const workArrangement = optionalText(body, 'workArrangement', 120)
  const requirements = optionalText(body, 'requirements', 5000)
  if ([description, location, workArrangement, requirements].some(value => value === undefined)) return null
  const quantity = body.quantity === undefined ? 1 : body.quantity
  if (!Number.isSafeInteger(quantity) || quantity < 1 || quantity > 1000) return null
  return {
    p_context_kind: body.contextKind,
    p_idempotency_key: body.idempotencyKey.toLowerCase(),
    p_title: body.title.trim(),
    p_description: description,
    p_location: location,
    p_quantity: quantity,
    p_work_arrangement: workArrangement,
    p_requirements: requirements,
  }
}

function mapDatabaseError(error) {
  if (error?.code === '42501') return { status: 403, code: 'access_denied', message: 'A sessão não tem vínculo ativo para este contexto.' }
  if (error?.code === '23505') return { status: 409, code: 'idempotency_conflict', message: 'A chave já foi usada com outro conteúdo.' }
  return { status: 502, code: 'database_unavailable', message: 'Não foi possível concluir a operação.' }
}

export function createPortalVagasHandler({ clientFactory, env = process.env } = {}) {
  return async function portalVagasHandler(req, res) {
    res.setHeader('Cache-Control', 'no-store')
    if (!['GET', 'POST'].includes(req.method)) {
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

    if (req.method === 'GET') {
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

    const args = validateCreate(req.body)
    if (!args) return send(res, 400, { ok: false, error: { code: 'invalid_payload' } }, 'GET, POST')
    let data, error
    try {
      ({ data, error } = await client.rpc('gdj_portal_criar_solicitacao_vaga', args))
    } catch {
      return send(res, 502, { ok: false, error: { code: 'database_unavailable' } })
    }
    if (error) {
      const mapped = mapDatabaseError(error)
      return send(res, mapped.status, { ok: false, error: { code: mapped.code, message: mapped.message } })
    }
    if (typeof data !== 'string' || !uuid.test(data)) {
      return send(res, 502, { ok: false, error: { code: 'invalid_database_response' } })
    }
    return send(res, 201, { ok: true, data: { requestId: data, state: 'aguardando_crm' } }, 'GET, POST')
  }
}

export default createPortalVagasHandler()
