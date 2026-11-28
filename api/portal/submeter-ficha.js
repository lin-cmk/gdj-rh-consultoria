import { normalizePartnerFicha } from '../parcerias.js'

function respond(res, status, payload) {
  res.setHeader('Cache-Control', 'no-store')
  res.setHeader('Content-Type', 'application/json; charset=utf-8')
  if (status === 405) res.setHeader('Allow', 'POST')
  return res.status(status).json(payload)
}

function bearer(req) {
  const value = req.headers?.authorization || req.headers?.Authorization || ''
  return /^Bearer\s+([^\s]+)$/i.exec(String(value).trim())?.[1] || null
}

export function createStaffFichaHandler({ clientFactory, env = process.env } = {}) {
  return async function staffFichaHandler(req, res) {
    if (req.method !== 'POST') return respond(res, 405, { ok: false, error: { code: 'method_not_allowed' } })
    const token = bearer(req)
    if (!token) return respond(res, 401, { ok: false, error: { code: 'unauthenticated' } })

    // A stable ID is mandatory here so the browser can safely retry after a timeout.
    if (typeof req.body?.submissionId !== 'string') {
      return respond(res, 400, { ok: false, error: { code: 'submission_id_required' } })
    }
    const normalized = normalizePartnerFicha(req.body)
    if (!normalized) return respond(res, 400, { ok: false, error: { code: 'invalid_payload' } })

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
      ({ data, error } = await client.rpc('gdj_portal_submeter_ficha_com_aprovacao', {
        p_id: normalized.submissionId,
        p_empresa: normalized.partner,
        p_perfis: normalized.profiles,
        p_texto_email: normalized.textEmail,
      }))
    } catch {
      return respond(res, 502, { ok: false, error: { code: 'database_unavailable' } })
    }
    if (error) {
      if (error.code === '42501') return respond(res, 403, { ok: false, error: { code: 'staff_submission_required' } })
      if (error.code === 'PT409' || error.code === '23505') return respond(res, 409, { ok: false, error: { code: 'submission_conflict' } })
      if (error.code === '22023') return respond(res, 400, { ok: false, error: { code: 'invalid_payload' } })
      return respond(res, 502, { ok: false, error: { code: 'database_unavailable' } })
    }
    if (data !== normalized.submissionId) return respond(res, 502, { ok: false, error: { code: 'invalid_database_response' } })
    return respond(res, 200, { ok: true, submissionId: data, commercialApproval: 'aprovada' })
  }
}

export default createStaffFichaHandler()
