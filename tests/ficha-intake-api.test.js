import { afterEach, describe, it } from 'node:test'
import assert from 'node:assert/strict'
import handler, { stableProfileId } from '../api/parcerias.js'

const savedEnv = {
  url: process.env.GDJ_INTAKE_SUPABASE_URL,
  key: process.env.GDJ_INTAKE_SUPABASE_KEY,
}
const savedFetch = globalThis.fetch

afterEach(() => {
  if (savedEnv.url === undefined) delete process.env.GDJ_INTAKE_SUPABASE_URL
  else process.env.GDJ_INTAKE_SUPABASE_URL = savedEnv.url
  if (savedEnv.key === undefined) delete process.env.GDJ_INTAKE_SUPABASE_KEY
  else process.env.GDJ_INTAKE_SUPABASE_KEY = savedEnv.key
  globalThis.fetch = savedFetch
})

const protocol = 'a1111111-1111-4111-8111-111111111111'
const submission = () => ({
  submissionId: protocol,
  proposalConsent: 'on',
  campo_1: 'Empresa Fixture',
  campo_3: '00000000000191',
  campo_7: 'contato@example.test',
  campo_8: '+5500000000000',
  campo_9: 'Representante Fixture',
  campo_10: 'Diretora Fixture',
  campo_11: 'representante@example.test',
  campo_31: 'Operador Fixture',
  campo_32: '2026-11-28',
  jobs: [
    { campo_22: 'Cargo Fixture A', campo_23: '2', campo_27: 'Requisito Fixture A', modelo_trabalho: 'Híbrido' },
    { campo_22: 'Cargo Fixture B', campo_23: '1', campo_27: 'Requisito Fixture B', modelo_trabalho: 'Remoto' },
  ],
})

function invoke(body) {
  const headers = {}
  const result = { statusCode: 200, payload: null }
  const res = {
    setHeader(name, value) { headers[name] = value },
    status(code) { result.statusCode = code; return this },
    json(payload) { result.payload = payload; return this },
  }
  return Promise.resolve(handler({ method: 'POST', body }, res)).then(() => ({ ...result, headers }))
}

function configureFakeRpc() {
  process.env.GDJ_INTAKE_SUPABASE_URL = 'https://supabase-fixture.example.test'
  process.env.GDJ_INTAKE_SUPABASE_KEY = 'fixture-only-key'
}

describe('F01/F02 intake API fixture', () => {
  it('keeps the missing Supabase configuration response as 503', async () => {
    delete process.env.GDJ_INTAKE_SUPABASE_URL
    delete process.env.GDJ_INTAKE_SUPABASE_KEY
    const response = await invoke(submission())
    assert.equal(response.statusCode, 503)
    assert.equal(Object.hasOwn(response.payload, 'submissionId'), false)
  })

  it('returns protocol only after a persisted RPC receipt; two profile IDs replay under that protocol', async () => {
    configureFakeRpc()
    const stored = new Map()
    const rpcCalls = []
    globalThis.fetch = async (url, options) => {
      assert.equal(new URL(url).pathname, '/rest/v1/rpc/gdj_registrar_ficha')
      const payload = JSON.parse(options.body)
      rpcCalls.push(payload)
      const prior = stored.get(payload.p_id)
      if (prior && JSON.stringify(prior) !== JSON.stringify(payload)) {
        return new Response(JSON.stringify({ code: 'PT409' }), { status: 409 })
      }
      stored.set(payload.p_id, payload)
      return new Response(JSON.stringify(payload.p_id), { status: 200 })
    }

    const first = await invoke(submission())
    assert.equal(first.statusCode, 200)
    assert.equal(stored.has(protocol), true, 'fake RPC persists before returning its receipt')
    assert.deepEqual(first.payload, { ok: true, submissionId: protocol })
    const profiles = stored.get(protocol).p_perfis
    assert.equal(profiles.length, 2)
    assert.equal(profiles[0].position, 1)
    assert.equal(profiles[1].position, 2)
    assert.equal(profiles[0].profile_id, stableProfileId(protocol, 1))
    assert.equal(profiles[1].profile_id, stableProfileId(protocol, 2))
    assert.notEqual(profiles[0].profile_id, profiles[1].profile_id)

    const replay = await invoke(submission())
    assert.equal(replay.statusCode, 200)
    assert.deepEqual(replay.payload, first.payload)
    assert.equal(stored.size, 1)
    assert.deepEqual(rpcCalls[0].p_perfis, rpcCalls[1].p_perfis)
    assert.equal(first.headers['Cache-Control'], 'no-store')
  })

  it('does not return a protocol when storage fails or the RPC receipt differs', async () => {
    configureFakeRpc()
    globalThis.fetch = async () => new Response(JSON.stringify({ message: 'fixture failure' }), { status: 503 })
    const failed = await invoke(submission())
    assert.equal(failed.statusCode, 502)
    assert.equal(Object.hasOwn(failed.payload, 'submissionId'), false)

    globalThis.fetch = async () => new Response(JSON.stringify('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb'), { status: 200 })
    const mismatched = await invoke(submission())
    assert.equal(mismatched.statusCode, 502)
    assert.equal(Object.hasOwn(mismatched.payload, 'submissionId'), false)
  })

  it('returns conflict without protocol when a retry changes content under an existing protocol', async () => {
    configureFakeRpc()
    let saved
    globalThis.fetch = async (_url, options) => {
      const payload = JSON.parse(options.body)
      if (saved && JSON.stringify(saved) !== JSON.stringify(payload)) {
        return new Response(JSON.stringify({ code: 'PT409' }), { status: 409 })
      }
      saved = payload
      return new Response(JSON.stringify(payload.p_id), { status: 200 })
    }
    const first = await invoke(submission())
    const changed = submission()
    changed.jobs[1].campo_22 = 'Cargo Fixture C'
    const conflict = await invoke(changed)
    assert.equal(first.statusCode, 200)
    assert.equal(conflict.statusCode, 409)
    assert.equal(Object.hasOwn(conflict.payload, 'submissionId'), false)
  })
})
