import test from 'node:test'
import assert from 'node:assert/strict'
import { createPortalSolicitacoesHandler } from '../api/portal/solicitacoes.js'
import { createEquipeParceirosHandler } from '../api/portal/equipe/parceiros.js'

const env = { GDJ_PORTAL_SUPABASE_URL: 'https://portal-hml.example.test', GDJ_PORTAL_SUPABASE_ANON_KEY: 'public-anon-fixture' }
const user = { id: 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa' }
const reqId = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb'
const key = '99999999-9999-4999-8999-999999999999'
const partner = 'cccccccc-cccc-4ccc-8ccc-cccccccccccc'
const vaga = 'dddddddd-dddd-4ddd-8ddd-dddddddddddd'
const auth = { authorization: 'Bearer jwt-fixture' }
const perfil = { cargo: 'Auxiliar de logística', quantidade: 3, requisitos_obrigatorios: 'Ensino médio', jornada: '6x1' }

function resMock() {
  return {
    headers: {}, statusCode: null, body: null,
    setHeader(n, v) { this.headers[n] = v; return this },
    status(c) { this.statusCode = c; return this },
    json(b) { this.body = b; return this },
  }
}

function make(factory, { authError = null, rpcError = null, rpcData = null } = {}) {
  const calls = []
  const clientFactory = (url, k, options) => {
    calls.push({ headers: options.global.headers })
    return {
      auth: { getUser: async token => { calls.push({ authToken: token }); return { data: { user }, error: authError } } },
      rpc: async (name, args) => { calls.push({ name, args }); return { data: rpcData, error: rpcError } },
    }
  }
  const rpcCalls = () => calls.filter(c => c.name)
  return { calls, rpcCalls, handler: factory({ clientFactory, env }) }
}
async function run(app, req) { const res = resMock(); await app.handler({ headers: auth, ...req }, res); return res }

// ---------- /api/portal/solicitacoes ----------
const sol = opts => make(createPortalSolicitacoesHandler, opts)

test('solicitacoes: sem token não chega ao banco', async () => {
  const app = sol()
  const res = resMock()
  await app.handler({ method: 'GET', headers: {}, query: {} }, res)
  assert.equal(res.statusCode, 401)
  assert.equal(app.calls.length, 0)
})

test('solicitacoes: GET do parceiro lista só os campos da RPC por organização', async () => {
  const app = sol({ rpcData: [{ request_id: reqId, cargo: 'X', quantidade: 1, state: 'aguardando_crm', created_at: 't', organization_id: 'vaza' }] })
  const res = await run(app, { method: 'GET', query: {} })
  assert.equal(res.statusCode, 200)
  assert.deepEqual(app.rpcCalls(), [{ name: 'gdj_portal_minhas_solicitacoes', args: {} }])
  assert.equal(res.body.data[0].organization_id, undefined)
  assert.equal(app.calls[0].headers.Authorization, 'Bearer jwt-fixture')
})

test('solicitacoes: GET escopo=equipe usa a fila da equipe; escopo desconhecido ou organização na query é recusado', async () => {
  const app = sol({ rpcData: [] })
  assert.equal((await run(app, { method: 'GET', query: { escopo: 'equipe' } })).statusCode, 200)
  assert.equal(app.rpcCalls()[0].name, 'gdj_portal_solicitacoes_equipe')
  for (const query of [{ escopo: 'tudo' }, { organization_id: partner }, { partner_id: partner }]) {
    const bad = sol()
    assert.equal((await run(bad, { method: 'GET', query })).statusCode, 400)
    assert.equal(bad.calls.length, 0)
  }
})

test('solicitacoes: POST manda chave e perfil normalizado para gdj_portal_solicitar_vaga', async () => {
  const app = sol({ rpcData: reqId })
  const res = await run(app, { method: 'POST', body: { idempotencyKey: key.toUpperCase(), perfil: { ...perfil, quantidade: '3' } } })
  assert.equal(res.statusCode, 201)
  assert.deepEqual(app.rpcCalls(), [{ name: 'gdj_portal_solicitar_vaga', args: { p_idempotency_key: key, p_perfil: perfil } }])
  assert.deepEqual(res.body, { ok: true, data: { requestId: reqId, state: 'aguardando_crm' } })
})

test('solicitacoes: POST recusa escopo vindo do cliente, campos fora do perfil e perfil incompleto', async () => {
  const bodies = [
    { idempotencyKey: key, perfil, organization_id: partner },
    { idempotencyKey: key, perfil: { ...perfil, partner_id: partner } },
    { idempotencyKey: key, perfil: { ...perfil, salario_valor: 100 } },
    { idempotencyKey: key, perfil: { quantidade: 1, requisitos_obrigatorios: 'x' } },
    { idempotencyKey: key, perfil: { cargo: 'x', quantidade: 1 } },
    { idempotencyKey: key, perfil: { ...perfil, quantidade: 0 } },
    { idempotencyKey: key, perfil: { ...perfil, quantidade: 1.5 } },
    { idempotencyKey: 'nao-uuid', perfil },
    { perfil },
  ]
  for (const body of bodies) {
    const app = sol({ rpcData: reqId })
    const res = await run(app, { method: 'POST', body })
    assert.equal(res.statusCode, 400, JSON.stringify(body))
    assert.equal(app.calls.length, 0)
  }
})

test('solicitacoes: erros do banco viram 403, 400 com a mensagem da RPC e 409', async () => {
  const cases = [
    [{ code: '42501', message: 'interno' }, 403, 'access_denied'],
    [{ code: '22023', message: 'Informe o cargo.' }, 400, 'invalid_payload'],
    [{ code: '23505', message: 'interno' }, 409, 'idempotency_conflict'],
    [{ code: 'XX000', message: 'segredo do banco' }, 502, 'database_unavailable'],
  ]
  for (const [rpcError, status, code] of cases) {
    const res = await run(sol({ rpcError }), { method: 'POST', body: { idempotencyKey: key, perfil } })
    assert.equal(res.statusCode, status)
    assert.equal(res.body.error.code, code)
    assert.ok(!JSON.stringify(res.body).includes('segredo') && !JSON.stringify(res.body).includes('interno'))
  }
  const res = await run(sol({ rpcError: { code: '22023', message: 'Informe o cargo.' } }), { method: 'POST', body: { idempotencyKey: key, perfil } })
  assert.equal(res.body.error.message, 'Informe o cargo.')
})

test('solicitacoes: PATCH da equipe cria no CRM ou recusa', async () => {
  const criar = sol({ rpcData: vaga })
  const r1 = await run(criar, { method: 'PATCH', body: { requestId: reqId, decisao: 'criar_no_crm', nota: '  ok  ' } })
  assert.equal(r1.statusCode, 200)
  assert.deepEqual(criar.rpcCalls(), [{ name: 'gdj_portal_decidir_solicitacao', args: { p_request_id: reqId, p_decisao: 'criar_no_crm', p_nota: 'ok' } }])
  assert.deepEqual(r1.body.data, { requestId: reqId, state: 'criada_no_crm', vagaId: vaga })

  const recusar = sol({ rpcData: null })
  const r2 = await run(recusar, { method: 'PATCH', body: { requestId: reqId, decisao: 'recusar' } })
  assert.equal(r2.statusCode, 200)
  assert.equal(r2.body.data.state, 'recusada')

  const decidido = await run(sol({ rpcError: { code: '23514' } }), { method: 'PATCH', body: { requestId: reqId, decisao: 'recusar' } })
  assert.equal(decidido.statusCode, 409)
  assert.equal(decidido.body.error.code, 'invalid_transition')
  const sumiu = await run(sol({ rpcError: { code: 'P0002' } }), { method: 'PATCH', body: { requestId: reqId, decisao: 'recusar' } })
  assert.equal(sumiu.statusCode, 404)
  const parceiro = await run(sol({ rpcError: { code: '42501' } }), { method: 'PATCH', body: { requestId: reqId, decisao: 'recusar' } })
  assert.equal(parceiro.statusCode, 403)
})

test('solicitacoes: PATCH valida decisão e campos; PUT/DELETE dão 405', async () => {
  for (const body of [{ requestId: reqId, decisao: 'aprovar' }, { requestId: 'x', decisao: 'recusar' }, { requestId: reqId, decisao: 'recusar', vagaId: vaga }]) {
    const app = sol()
    assert.equal((await run(app, { method: 'PATCH', body })).statusCode, 400)
    assert.equal(app.calls.length, 0)
  }
  for (const method of ['PUT', 'DELETE']) {
    const res = await run(sol(), { method })
    assert.equal(res.statusCode, 405)
    assert.equal(res.headers.Allow, 'GET, POST, PATCH')
  }
})

test('solicitacoes: sessão inválida dá 401 sem chamar RPC', async () => {
  const app = sol({ authError: new Error('expired') })
  const res = await run(app, { method: 'GET', query: {} })
  assert.equal(res.statusCode, 401)
  assert.equal(app.rpcCalls().length, 0)
})

// ---------- /api/portal/equipe/parceiros ----------
const eq = opts => make(createEquipeParceirosHandler, opts)

test('parceiros: lista com busca e estado, só com os campos da RPC', async () => {
  const app = eq({ rpcData: [{ partner_id: partner, nome: 'Consultoria X', partner_state: 'ativo', segredo: 'x' }] })
  const res = await run(app, { method: 'GET', query: { busca: ' consult ', estado: 'ativo' } })
  assert.equal(res.statusCode, 200)
  assert.deepEqual(app.rpcCalls(), [{ name: 'gdj_portal_equipe_listar_parceiros', args: { p_busca: 'consult', p_estado: 'ativo' } }])
  assert.equal(res.body.data[0].segredo, undefined)
  assert.equal(res.body.data[0].nome, 'Consultoria X')
})

test('parceiros: detalhe e histórico por id', async () => {
  const det = eq({ rpcData: { parceiro: { partner_id: partner }, historico: [] } })
  const r1 = await run(det, { method: 'GET', query: { id: partner } })
  assert.equal(r1.statusCode, 200)
  assert.equal(det.rpcCalls()[0].name, 'gdj_portal_equipe_detalhar_parceiro')
  const hist = eq({ rpcData: [{ event_key: 'e1', transicao: 'inativado', estado: 'revogado', extra: 1 }] })
  const r2 = await run(hist, { method: 'GET', query: { id: partner, historico: '1' } })
  assert.equal(hist.rpcCalls()[0].name, 'gdj_portal_equipe_historico')
  assert.equal(r2.body.data[0].extra, undefined)
  const sumiu = await run(eq({ rpcError: { code: 'P0002' } }), { method: 'GET', query: { id: partner } })
  assert.equal(sumiu.statusCode, 404)
})

test('parceiros: query inválida não chega ao banco', async () => {
  for (const query of [{ estado: 'qualquer' }, { id: 'x' }, { id: partner, busca: 'a' }, { id: partner, historico: 'sim' }, { organization_id: partner }]) {
    const app = eq()
    assert.equal((await run(app, { method: 'GET', query })).statusCode, 400, JSON.stringify(query))
    assert.equal(app.calls.length, 0)
  }
})

test('parceiros: inativar, reativar e definir proposta', async () => {
  const ev = 'eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee'
  const ina = eq({ rpcData: ev })
  const r1 = await run(ina, { method: 'POST', body: { partnerId: partner, acao: 'inativar', motivo: ' contrato encerrado ' } })
  assert.equal(r1.statusCode, 200)
  assert.deepEqual(ina.rpcCalls(), [{ name: 'gdj_portal_equipe_inativar_parceiro', args: { p_partner_id: partner, p_motivo: 'contrato encerrado' } }])
  assert.deepEqual(r1.body.data, { partnerId: partner, state: 'revogado' })

  const rea = eq({ rpcData: ev })
  await run(rea, { method: 'POST', body: { partnerId: partner, acao: 'reativar', motivo: 'voltou' } })
  assert.equal(rea.rpcCalls()[0].name, 'gdj_portal_equipe_reativar_parceiro')

  const prop = eq({ rpcData: ev })
  const r3 = await run(prop, { method: 'POST', body: { partnerId: partner, acao: 'definir_proposta', ref: 'Proposta 2026-11 v2' } })
  assert.deepEqual(prop.rpcCalls()[0].args, { p_partner_id: partner, p_ref: 'Proposta 2026-11 v2' })
  assert.equal(r3.body.data.proposalRef, 'Proposta 2026-11 v2')

  const transicao = await run(eq({ rpcError: { code: '23514' } }), { method: 'POST', body: { partnerId: partner, acao: 'reativar', motivo: 'x' } })
  assert.equal(transicao.statusCode, 409)
  const naoEquipe = await run(eq({ rpcError: { code: '42501' } }), { method: 'POST', body: { partnerId: partner, acao: 'inativar', motivo: 'x' } })
  assert.equal(naoEquipe.statusCode, 403)
})

test('parceiros: POST sem motivo, ação desconhecida ou campos extras é recusado', async () => {
  for (const body of [
    { partnerId: partner, acao: 'inativar' },
    { partnerId: partner, acao: 'inativar', motivo: '   ' },
    { partnerId: partner, acao: 'apagar', motivo: 'x' },
    { partnerId: partner, acao: 'inativar', motivo: 'x', state: 'ativo' },
    { partnerId: partner, acao: 'definir_proposta', ref: 'x'.repeat(501) },
    { partnerId: 'x', acao: 'inativar', motivo: 'x' },
  ]) {
    const app = eq()
    assert.equal((await run(app, { method: 'POST', body })).statusCode, 400, JSON.stringify(body))
    assert.equal(app.calls.length, 0)
  }
  assert.equal((await run(eq(), { method: 'DELETE' })).statusCode, 405)
})
