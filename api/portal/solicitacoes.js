// Caminho único dos pedidos de vaga do parceiro (decisão de 30/11: POST /api/portal/vagas sai).
//   GET                       → pedidos da organização da sessão (gdj_portal_minhas_solicitacoes)
//   GET ?escopo=equipe        → fila da equipe (gdj_portal_solicitacoes_equipe)
//   POST  { idempotencyKey, perfil }            → novo pedido (gdj_portal_solicitar_vaga)
//   PATCH { requestId, decisao, nota? }         → decisão da equipe (gdj_portal_decidir_solicitacao)
// Escopo e permissão ficam nas RPCs (organization_id da sessão, private_is_team); aqui só se valida forma.
import { authedClient, callRpc, fail, isPlainObject, queryValue, send, uuid } from '../_lib/portal.js'

const ALLOW = 'GET, POST, PATCH'
const perfilKeys = new Set([
  'cargo', 'quantidade', 'local_trabalho', 'modelo_trabalho', 'salario_beneficios', 'jornada',
  'requisitos_obrigatorios', 'requisitos_desejaveis', 'etapas_prazo', 'responsavel_operacional', 'observacoes',
])
const decisoes = new Set(['criar_no_crm', 'recusar'])
const partnerFields = ['request_id', 'cargo', 'quantidade', 'state', 'created_at']
const teamFields = [
  'request_id', 'consultoria', 'cargo', 'quantidade', 'local_trabalho', 'modelo_trabalho',
  'salario_beneficios', 'jornada', 'requisitos_obrigatorios', 'requisitos_desejaveis', 'etapas_prazo',
  'responsavel_operacional', 'observacoes', 'state', 'created_at',
]

const pick = fields => row => (isPlainObject(row) ? Object.fromEntries(fields.map(f => [f, row[f] ?? null])) : null)

export function validatePerfil(perfil) {
  if (!isPlainObject(perfil)) return null
  const out = {}
  for (const [key, value] of Object.entries(perfil)) {
    if (!perfilKeys.has(key)) return null
    if (key === 'quantidade') {
      const n = typeof value === 'string' && /^[0-9]{1,4}$/.test(value.trim()) ? Number(value.trim()) : value
      if (!Number.isSafeInteger(n) || n < 1 || n > 9999) return null
      out.quantidade = n
      continue
    }
    if (value === null || value === undefined) continue
    if (typeof value !== 'string' || value.length > 5000) return null
    out[key] = value
  }
  if (!out.cargo?.trim() || !out.requisitos_obrigatorios?.trim() || out.quantidade === undefined) return null
  return out
}

export function createPortalSolicitacoesHandler({ clientFactory, env = process.env } = {}) {
  return async function portalSolicitacoesHandler(req, res) {
    if (!['GET', 'POST', 'PATCH'].includes(req.method)) return fail(res, 405, 'method_not_allowed', undefined, ALLOW)

    let args
    if (req.method === 'GET') {
      const keys = Object.keys(req.query || {})
      const escopo = queryValue(req, 'escopo')
      if (keys.some(k => k !== 'escopo') || (escopo !== undefined && escopo !== 'equipe')) {
        return fail(res, 400, 'invalid_query')
      }
    } else if (req.method === 'POST') {
      const body = req.body
      const perfil = isPlainObject(body) && validatePerfil(body.perfil)
      if (!perfil || Object.keys(body).some(k => !['idempotencyKey', 'perfil'].includes(k))
        || !uuid.test(body.idempotencyKey || '')) {
        return fail(res, 400, 'invalid_payload')
      }
      args = { p_idempotency_key: body.idempotencyKey.toLowerCase(), p_perfil: perfil }
    } else {
      const body = req.body
      if (!isPlainObject(body) || Object.keys(body).some(k => !['requestId', 'decisao', 'nota'].includes(k))
        || !uuid.test(body.requestId || '') || !decisoes.has(body.decisao)
        || (body.nota !== undefined && body.nota !== null && (typeof body.nota !== 'string' || body.nota.length > 2000))) {
        return fail(res, 400, 'invalid_payload')
      }
      args = { p_request_id: body.requestId.toLowerCase(), p_decisao: body.decisao, p_nota: body.nota?.trim() || null }
    }

    const session = await authedClient(req, res, { clientFactory, env })
    if (!session) return

    if (req.method === 'GET') {
      const team = queryValue(req, 'escopo') === 'equipe'
      const r = await callRpc(res, session.client, team ? 'gdj_portal_solicitacoes_equipe' : 'gdj_portal_minhas_solicitacoes', {})
      if (r.failed) return
      const rows = Array.isArray(r.data) ? r.data : []
      return send(res, 200, { ok: true, data: rows.map(pick(team ? teamFields : partnerFields)).filter(Boolean) })
    }

    if (req.method === 'POST') {
      const r = await callRpc(res, session.client, 'gdj_portal_solicitar_vaga', args)
      if (r.failed) return
      if (typeof r.data !== 'string' || !uuid.test(r.data)) return fail(res, 502, 'invalid_database_response')
      return send(res, 201, { ok: true, data: { requestId: r.data, state: 'aguardando_crm' } })
    }

    const r = await callRpc(res, session.client, 'gdj_portal_decidir_solicitacao', args)
    if (r.failed) return
    if (args.p_decisao === 'recusar') {
      return send(res, 200, { ok: true, data: { requestId: args.p_request_id, state: 'recusada' } })
    }
    if (typeof r.data !== 'string' || !uuid.test(r.data)) return fail(res, 502, 'invalid_database_response')
    return send(res, 200, { ok: true, data: { requestId: args.p_request_id, state: 'criada_no_crm', vagaId: r.data } })
  }
}

export default createPortalSolicitacoesHandler()
