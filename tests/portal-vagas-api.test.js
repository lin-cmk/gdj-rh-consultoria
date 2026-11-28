import test from 'node:test'
import assert from 'node:assert/strict'
import { createPortalVagasHandler } from '../api/portal/vagas.js'
import { createCommercialApprovalHandler } from '../api/portal/aprovacao-comercial.js'
import { createStaffFichaHandler } from '../api/portal/submeter-ficha.js'

const config = {
  GDJ_PORTAL_SUPABASE_URL: 'https://portal-hml.example.test',
  GDJ_PORTAL_SUPABASE_ANON_KEY: 'public-anon-fixture',
}
const user = { id: 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa' }
const requestId = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb'
const vacancy = {
  crm_vacancy_id: 'crm-vaga-fixture-001', title: 'Vaga fixture', source_system: 'gdj_crm',
  salary_value: null, salary_currency: null, negotiated_percentage: null,
  closing_deadline: null, payment_conditions: null, replacement_warranty_state: null,
  replacement_warranty_months: null, closure_status: null, commercial_approval_state: null,
  confirmed_total: null, candidate_email: 'must-not-escape@example.test',
}
const staffFicha = {
  submissionId: '11111111-1111-4111-8111-111111111111', proposalConsent: 'on',
  campo_1: 'Empresa Fixture', campo_3: '00000000000000', campo_7: 'contato@example.test',
  campo_8: '+5500000000000', campo_9: 'Pessoa Fixture', campo_10: 'Diretora Fixture',
  campo_11: 'representante@example.test', campo_31: 'Rogério Fixture', campo_32: '2026-11-28',
  jobs: [
    { campo_22: 'Vaga Fixture A', campo_23: '1', campo_27: 'Requisitos fictícios A' },
    { campo_22: 'Vaga Fixture B', campo_23: '2', campo_27: 'Requisitos fictícios B' },
  ],
}

function resMock() {
  return {
    headers: {},
    statusCode: null,
    body: null,
    setHeader(name, value) { this.headers[name] = value; return this },
    status(code) { this.statusCode = code; return this },
    json(body) { this.body = body; return this },
  }
}

function setup({ authError = null, rpcError = null, rpcData = [vacancy] } = {}) {
  const calls = []
  let clientOptions
  const clientFactory = (url, key, options) => {
    clientOptions = { url, key, options }
    return {
      auth: { getUser: async token => { calls.push({ authToken: token }); return { data: { user }, error: authError } } },
      rpc: async (name, args) => { calls.push({ name, args }); return { data: rpcData, error: rpcError } },
    }
  }
  return { calls, getClientOptions: () => clientOptions, handler: createPortalVagasHandler({ clientFactory, env: config }) }
}

test('requires a bearer session before contacting the database', async () => {
  const app = setup()
  const res = resMock()
  await app.handler({ method: 'GET', headers: {}, query: { contextKind: 'consultoria' } }, res)
  assert.equal(res.statusCode, 401)
  assert.equal(app.calls.length, 0)
})

test('forwards the authenticated token and lists only RPC-whitelisted fields', async () => {
  const app = setup()
  const res = resMock()
  await app.handler({ method: 'GET', headers: { authorization: 'Bearer jwt-fixture' }, query: { contextKind: 'consultoria' } }, res)
  assert.equal(res.statusCode, 200)
  assert.equal(app.calls[0].authToken, 'jwt-fixture')
  assert.deepEqual(app.getClientOptions().options.global.headers, { Authorization: 'Bearer jwt-fixture' })
  assert.deepEqual(app.calls[1], { name: 'gdj_portal_listar_vagas', args: { p_context_kind: 'consultoria' } })
  assert.equal(res.body.data[0].candidate_email, undefined)
  assert.equal(res.body.data[0].salary_value, null)
})

test('details use the CRM vacancy id only as a locator', async () => {
  const app = setup({ rpcData: [] })
  const res = resMock()
  await app.handler({ method: 'GET', headers: { authorization: 'Bearer jwt-fixture' }, query: { contextKind: 'empresa_cliente', id: 'crm-vaga-fixture-001' } }, res)
  assert.equal(res.statusCode, 200)
  assert.deepEqual(app.calls[1], { name: 'gdj_portal_detalhar_vaga', args: { p_context_kind: 'empresa_cliente', p_crm_vacancy_id: 'crm-vaga-fixture-001' } })
  assert.deepEqual(res.body.data, [])
})

test('creates only an idempotent, whitelisted vacancy request', async () => {
  const app = setup({ rpcData: requestId })
  const res = resMock()
  await app.handler({
    method: 'POST', headers: { authorization: 'Bearer jwt-fixture' },
    body: {
      contextKind: 'consultoria', idempotencyKey: '99999999-9999-4999-8999-999999999999',
      title: 'Vaga fixture', description: 'Descrição fictícia', quantity: 2,
    },
  }, res)
  assert.equal(res.statusCode, 201)
  assert.deepEqual(app.calls[1], {
    name: 'gdj_portal_criar_solicitacao_vaga',
    args: {
      p_context_kind: 'consultoria', p_idempotency_key: '99999999-9999-4999-8999-999999999999',
      p_title: 'Vaga fixture', p_description: 'Descrição fictícia', p_location: null,
      p_quantity: 2, p_work_arrangement: null, p_requirements: null,
    },
  })
  assert.deepEqual(res.body, { ok: true, data: { requestId, state: 'aguardando_crm' } })
})

test('rejects scope ids, vacancy ids, commercial fields, and candidate PII in create payload', async () => {
  for (const extra of [
    { consultoria_id: 'spoof' }, { empresa_id: 'spoof' }, { crm_vacancy_id: 'spoof' },
    { salary_value: 100 }, { negotiated_percentage: 20 }, { replacement_warranty_months: 3 },
    { closure_status: 'fechada' }, { candidate_email: 'x@example.test' },
  ]) {
    const app = setup({ rpcData: requestId })
    const res = resMock()
    await app.handler({
      method: 'POST', headers: { authorization: 'Bearer jwt-fixture' },
      body: { contextKind: 'consultoria', idempotencyKey: '99999999-9999-4999-8999-999999999999', title: 'Vaga', ...extra },
    }, res)
    assert.equal(res.statusCode, 400)
    assert.equal(app.calls.length, 1, 'invalid fields must not reach the RPC')
  }
})

test('rejects caller-selected scope in list/detail query', async () => {
  const app = setup()
  const res = resMock()
  await app.handler({ method: 'GET', headers: { authorization: 'Bearer jwt-fixture' }, query: { contextKind: 'consultoria', empresa_id: 'other' } }, res)
  assert.equal(res.statusCode, 400)
  assert.equal(app.calls.length, 1)
})

test('maps denied membership, revoked session, and idempotency conflict', async () => {
  const forbidden = setup({ rpcError: { code: '42501' } })
  const resForbidden = resMock()
  await forbidden.handler({ method: 'GET', headers: { authorization: 'Bearer jwt-fixture' }, query: { contextKind: 'consultoria' } }, resForbidden)
  assert.equal(resForbidden.statusCode, 403)
  assert.equal(resForbidden.body.error.code, 'access_denied')

  const conflict = setup({ rpcError: { code: '23505' } })
  const resConflict = resMock()
  await conflict.handler({ method: 'POST', headers: { authorization: 'Bearer jwt-fixture' }, body: { contextKind: 'consultoria', idempotencyKey: '99999999-9999-4999-8999-999999999999', title: 'Vaga' } }, resConflict)
  assert.equal(resConflict.statusCode, 409)
  assert.equal(resConflict.body.error.code, 'idempotency_conflict')
})

test('rejects PATCH and PUT and invalid Auth tokens', async () => {
  for (const method of ['PATCH', 'PUT']) {
    const app = setup()
    const res = resMock()
    await app.handler({ method, headers: { authorization: 'Bearer jwt-fixture' } }, res)
    assert.equal(res.statusCode, 405)
    assert.equal(app.calls.length, 0)
  }
  const invalid = setup({ authError: new Error('invalid token') })
  const resInvalid = resMock()
  await invalid.handler({ method: 'GET', headers: { authorization: 'Bearer jwt-fixture' }, query: { contextKind: 'consultoria' } }, resInvalid)
  assert.equal(resInvalid.statusCode, 401)
  assert.equal(invalid.calls.length, 1)
})

test('commercial approval is session-bound and accepts only the stored submission id', async () => {
  const calls = []
  const handler = createCommercialApprovalHandler({
    env: config,
    clientFactory: (url, key, options) => ({
      auth: { getUser: async token => { calls.push({ token, bearer: options.global.headers.Authorization }); return { data: { user }, error: null } } },
      rpc: async (name, args) => { calls.push({ name, args }); return { data: true, error: null } },
    }),
  })
  const res = resMock()
  await handler({ method: 'POST', headers: { authorization: 'Bearer staff-jwt' }, body: { submissionId: '11111111-1111-4111-8111-111111111111' } }, res)
  assert.equal(res.statusCode, 200)
  assert.deepEqual(calls[1], { name: 'gdj_portal_registrar_aprovacao_comercial', args: { p_submission_id: '11111111-1111-4111-8111-111111111111' } })
  assert.deepEqual(res.body.data, { submissionId: '11111111-1111-4111-8111-111111111111', decision: 'aprovada' })
})

test('commercial approval rejects filler-only callers and unknown fields', async () => {
  const calls = []
  const handler = createCommercialApprovalHandler({
    env: config,
    clientFactory: () => ({
      auth: { getUser: async () => ({ data: { user }, error: null }) },
      rpc: async () => { calls.push('rpc'); return { data: null, error: { code: '42501' } } },
    }),
  })
  const res = resMock()
  await handler({ method: 'POST', headers: { authorization: 'Bearer partner-jwt' }, body: { submissionId: '11111111-1111-4111-8111-111111111111' } }, res)
  assert.equal(res.statusCode, 403)
  assert.equal(calls.length, 1)

  const invalid = resMock()
  await handler({ method: 'POST', headers: { authorization: 'Bearer staff-jwt' }, body: { submissionId: '11111111-1111-4111-8111-111111111111', approved: true } }, invalid)
  assert.equal(invalid.statusCode, 400)
  assert.equal(calls.length, 1)
})

test('staff ficha endpoint persists and audits in one RPC, preserving the submission ID and two profiles', async () => {
  const calls = []
  const handler = createStaffFichaHandler({
    env: config,
    clientFactory: (url, key, options) => ({
      auth: { getUser: async token => { assert.equal(key, config.GDJ_PORTAL_SUPABASE_ANON_KEY); assert.equal(options.global.headers.Authorization, `Bearer ${token}`); return { data: { user }, error: null } } },
      rpc: async (name, args) => { calls.push({ name, args }); return { data: args.p_id, error: null } },
    }),
  })
  const res = resMock()
  await handler({ method: 'POST', headers: { authorization: 'Bearer staff-jwt' }, body: staffFicha }, res)
  assert.equal(res.statusCode, 200)
  assert.equal(res.body.submissionId, staffFicha.submissionId)
  assert.equal(res.body.commercialApproval, 'aprovada')
  assert.equal(calls[0].name, 'gdj_portal_submeter_ficha_com_aprovacao')
  assert.equal(calls[0].args.p_id, staffFicha.submissionId)
  assert.equal(calls[0].args.p_perfis.length, 2)
  assert.equal(calls[0].args.p_perfis[0].campo_22, 'Vaga Fixture A')
  assert.equal(calls[0].args.p_perfis[1].campo_22, 'Vaga Fixture B')
})

test('staff ficha endpoint requires Auth, stable submission ID and database staff allowlist', async () => {
  const calls = []
  const handler = createStaffFichaHandler({
    env: config,
    clientFactory: () => ({
      auth: { getUser: async () => ({ data: { user }, error: null }) },
      rpc: async () => { calls.push('rpc'); return { data: null, error: { code: '42501' } } },
    }),
  })
  const missingToken = resMock()
  await handler({ method: 'POST', headers: {}, body: staffFicha }, missingToken)
  assert.equal(missingToken.statusCode, 401)

  const missingId = resMock()
  const { submissionId, ...withoutId } = staffFicha
  await handler({ method: 'POST', headers: { authorization: 'Bearer staff-jwt' }, body: withoutId }, missingId)
  assert.equal(missingId.statusCode, 400)
  assert.equal(missingId.body.error.code, 'submission_id_required')

  const denied = resMock()
  await handler({ method: 'POST', headers: { authorization: 'Bearer partner-jwt' }, body: staffFicha }, denied)
  assert.equal(denied.statusCode, 403)
  assert.equal(denied.body.error.code, 'staff_submission_required')
  assert.equal(calls.length, 1)
})
