// Rotas da tela "Parceiros" da equipe. Toda permissão fica nas RPCs
// (private_is_management_staff → 42501); aqui só se valida forma.
//   GET ?busca=&estado=        → lista (gdj_portal_equipe_listar_parceiros)
//   GET ?id=<partner>          → detalhe com ficha, acessos, vagas, pedidos e histórico
//   GET ?id=<partner>&historico=1 → só o histórico
//   POST { partnerId, acao: 'inativar'|'reativar', motivo }
//   POST { partnerId, acao: 'definir_proposta', ref }   (ref vazio limpa)
import { authedClient, callRpc, fail, isPlainObject, queryValue, send, uuid } from '../../_lib/portal.js'

const ALLOW = 'GET, POST'
const estados = new Set(['todos', 'ativo', 'inativo', 'pendente', 'sem_organizacao'])
const listFields = [
  'partner_id', 'submission_id', 'organization_id', 'nome', 'cnpj', 'partner_state', 'application_state',
  'contract_state', 'approval_state', 'invitation_state', 'acesso', 'proposal_ref', 'profile_count',
]
const historyFields = ['event_key', 'transicao', 'estado', 'actor_user_id', 'ocorrido_em', 'detalhes']
const pick = fields => row => (isPlainObject(row) ? Object.fromEntries(fields.map(f => [f, row[f] ?? null])) : null)

function parseGet(req) {
  const q = req.query || {}
  const keys = Object.keys(q)
  const id = queryValue(req, 'id')
  if (id !== undefined) {
    if (!uuid.test(id) || keys.some(k => !['id', 'historico'].includes(k))) return null
    const historico = queryValue(req, 'historico')
    if (historico !== undefined && historico !== '1') return null
    return historico === '1'
      ? { rpc: 'gdj_portal_equipe_historico', args: { p_partner_id: id.toLowerCase() }, shape: 'history' }
      : { rpc: 'gdj_portal_equipe_detalhar_parceiro', args: { p_partner_id: id.toLowerCase() }, shape: 'detail' }
  }
  if (keys.some(k => !['busca', 'estado'].includes(k))) return null
  const busca = queryValue(req, 'busca')
  const estado = queryValue(req, 'estado')
  if (busca !== undefined && (typeof busca !== 'string' || busca.length > 200)) return null
  if (estado !== undefined && !estados.has(estado)) return null
  return {
    rpc: 'gdj_portal_equipe_listar_parceiros',
    args: { p_busca: busca?.trim() || null, p_estado: estado || null },
    shape: 'list',
  }
}

function parsePost(body) {
  if (!isPlainObject(body) || !uuid.test(body.partnerId || '')) return null
  const partner = body.partnerId.toLowerCase()
  if (body.acao === 'inativar' || body.acao === 'reativar') {
    if (Object.keys(body).some(k => !['partnerId', 'acao', 'motivo'].includes(k))) return null
    if (typeof body.motivo !== 'string' || !body.motivo.trim() || body.motivo.length > 1000) return null
    return {
      rpc: body.acao === 'inativar' ? 'gdj_portal_equipe_inativar_parceiro' : 'gdj_portal_equipe_reativar_parceiro',
      args: { p_partner_id: partner, p_motivo: body.motivo.trim() },
      state: body.acao === 'inativar' ? 'revogado' : 'ativo',
    }
  }
  if (body.acao === 'definir_proposta') {
    if (Object.keys(body).some(k => !['partnerId', 'acao', 'ref'].includes(k))) return null
    if (body.ref !== null && (typeof body.ref !== 'string' || body.ref.length > 500)) return null
    return { rpc: 'gdj_portal_equipe_definir_proposta', args: { p_partner_id: partner, p_ref: body.ref?.trim() || null } }
  }
  return null
}

export function createEquipeParceirosHandler({ clientFactory, env = process.env } = {}) {
  return async function equipeParceirosHandler(req, res) {
    if (!['GET', 'POST'].includes(req.method)) return fail(res, 405, 'method_not_allowed', undefined, ALLOW)
    const plan = req.method === 'GET' ? parseGet(req) : parsePost(req.body)
    if (!plan) return fail(res, 400, req.method === 'GET' ? 'invalid_query' : 'invalid_payload')

    const session = await authedClient(req, res, { clientFactory, env })
    if (!session) return
    const r = await callRpc(res, session.client, plan.rpc, plan.args)
    if (r.failed) return

    if (req.method === 'POST') {
      if (typeof r.data !== 'string' || !uuid.test(r.data)) return fail(res, 502, 'invalid_database_response')
      const data = { partnerId: plan.args.p_partner_id }
      if (plan.state) data.state = plan.state
      else data.proposalRef = plan.args.p_ref
      return send(res, 200, { ok: true, data })
    }
    if (plan.shape === 'detail') {
      if (!isPlainObject(r.data)) return fail(res, 502, 'invalid_database_response')
      return send(res, 200, { ok: true, data: r.data })
    }
    const rows = Array.isArray(r.data) ? r.data : []
    return send(res, 200, { ok: true, data: rows.map(pick(plan.shape === 'history' ? historyFields : listFields)).filter(Boolean) })
  }
}

export default createEquipeParceirosHandler()
