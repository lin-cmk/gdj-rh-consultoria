// Helpers compartilhados pelas rotas do portal. Pastas com "_" não viram função na Vercel.
export const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i

export function send(res, status, payload, allow) {
  res.setHeader('Cache-Control', 'no-store')
  res.setHeader('Content-Type', 'application/json; charset=utf-8')
  if (status === 405 && allow) res.setHeader('Allow', allow)
  return res.status(status).json(payload)
}

export function fail(res, status, code, message, allow) {
  const error = message ? { code, message } : { code }
  return send(res, status, { ok: false, error }, allow)
}

export function bearer(req) {
  const headers = req.headers || {}
  const value = headers.authorization || headers.Authorization || ''
  return /^Bearer\s+([^\s]+)$/i.exec(String(value).trim())?.[1] || null
}

export function isPlainObject(value) {
  return Boolean(value) && typeof value === 'object' && !Array.isArray(value)
}

export function queryValue(req, key) {
  const value = req.query?.[key]
  return Array.isArray(value) ? value[0] : value
}

// Abre o cliente com o JWT da pessoa (RLS e auth.uid() valem) e confirma a sessão.
// Devolve { client } ou já respondeu e devolve null.
export async function authedClient(req, res, { clientFactory, env }) {
  const token = bearer(req)
  if (!token) { fail(res, 401, 'unauthenticated'); return null }
  const url = env.GDJ_PORTAL_SUPABASE_URL
  const key = env.GDJ_PORTAL_SUPABASE_ANON_KEY
  if (!url || !key) { fail(res, 503, 'portal_not_configured'); return null }
  let client
  try {
    const makeClient = clientFactory || (await import('@supabase/supabase-js')).createClient
    client = makeClient(url, key, {
      auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false },
      global: { headers: { Authorization: `Bearer ${token}` } },
    })
  } catch {
    fail(res, 503, 'portal_not_configured'); return null
  }
  let data, error
  try {
    ({ data, error } = await client.auth.getUser(token))
  } catch {
    fail(res, 502, 'auth_unavailable'); return null
  }
  if (error || !data?.user?.id) { fail(res, 401, 'invalid_session'); return null }
  return { client }
}

// Os códigos vêm das RPCs do portal (migration 20261201090000). Só 22023 repassa a
// mensagem do banco, porque ali ela é escrita para a pessoa ("Informe o cargo.").
export function mapDatabaseError(error) {
  switch (error?.code) {
    case '42501': return { status: 403, code: 'access_denied', message: 'A sessão não tem permissão para esta ação.' }
    case '22023': return { status: 400, code: 'invalid_payload', message: typeof error.message === 'string' ? error.message.slice(0, 300) : undefined }
    case '23505': return { status: 409, code: 'idempotency_conflict', message: 'A chave já foi usada com outro conteúdo.' }
    case '23514': return { status: 409, code: 'invalid_transition', message: 'O estado atual não permite esta ação.' }
    case 'P0002': return { status: 404, code: 'not_found' }
    default: return { status: 502, code: 'database_unavailable', message: 'Não foi possível concluir a operação.' }
  }
}

export async function callRpc(res, client, name, args) {
  let data, error
  try {
    ({ data, error } = await client.rpc(name, args))
  } catch {
    fail(res, 502, 'database_unavailable'); return { failed: true }
  }
  if (error) {
    const mapped = mapDatabaseError(error)
    fail(res, mapped.status, mapped.code, mapped.message); return { failed: true }
  }
  return { data }
}
