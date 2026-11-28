const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i

function respond(res, status, payload, allow = 'POST') {
  res.setHeader('Cache-Control', 'no-store')
  res.setHeader('Content-Type', 'application/json; charset=utf-8')
  if (status === 405) res.setHeader('Allow', allow)
  return res.status(status).json(payload)
}

function bearer(req) {
  const value = req.headers?.authorization || req.headers?.Authorization || ''
  return /^Bearer\s+([^\s]+)$/i.exec(String(value).trim())?.[1] || null
}

export function createCommercialApprovalHandler({ clientFactory, env = process.env } = {}) {
  return async function commercialApprovalHandler(req, res) {
    if (req.method !== 'POST') return respond(res, 405, { ok: false, error: { code: 'method_not_allowed' } })
    const token = bearer(req)
    if (!token) return respond(res, 401, { ok: false, error: { code: 'unauthenticated' } })
    const body = req.body
    if (!body || typeof body !== 'object' || Array.isArray(body)
      || Object.keys(body).some(key => key !== 'submissionId')
      || !uuid.test(body.submissionId || '')) {
      return respond(res, 400, { ok: false, error: { code: 'invalid_payload' } })
    }
    const url = env.GDJ_PORTAL_SUPABASE_URL
    const key = env.GDJ_PORTAL_SUPABASE_ANON_KEY
    if (!url || !key) return respond(res, 503, { ok: false, error: { code: 'portal_not_configured' } })
    let client
    try {
      const makeClient = clientFactory || (await import('@supabase/supabase-js')).createClient
      client = makeClient(url, key, {
        auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false },
        global: { headers: { Authorization: `Bearer ${token}` } },
      })
    } catch {
      return respond(res, 503, { ok: false, error: { code: 'portal_not_configured' } })
    }
    let authData, authError
    try {
      ({ data: authData, error: authError } = await client.auth.getUser(token))
    } catch {
      return respond(res, 502, { ok: false, error: { code: 'auth_unavailable' } })
    }
    if (authError || !authData?.user?.id) return respond(res, 401, { ok: false, error: { code: 'invalid_session' } })
    let data, error
    try {
      ({ data, error } = await client.rpc('gdj_portal_registrar_aprovacao_comercial', {
        p_submission_id: body.submissionId.toLowerCase(),
      }))
    } catch {
      return respond(res, 502, { ok: false, error: { code: 'database_unavailable' } })
    }
    if (error) {
      if (error.code === '42501') return respond(res, 403, { ok: false, error: { code: 'staff_approval_required' } })
      if (error.code === 'P0002') return respond(res, 404, { ok: false, error: { code: 'submission_not_found' } })
      return respond(res, 502, { ok: false, error: { code: 'database_unavailable' } })
    }
    if (data !== true) return respond(res, 502, { ok: false, error: { code: 'invalid_database_response' } })
    return respond(res, 200, { ok: true, data: { submissionId: body.submissionId.toLowerCase(), decision: 'aprovada' } })
  }
}

export default createCommercialApprovalHandler()
