import assert from 'node:assert/strict'
import fs from 'node:fs/promises'
import os from 'node:os'
import path from 'node:path'
import { randomUUID } from 'node:crypto'
import pg from 'pg'
import { createPartnerHandler, stableProfileId } from '../../api/parcerias.js'

const { Client } = pg
const secretFile = path.join(os.homedir(), '.config/gdj-hml/gdj_w02_app.env')
const env = Object.fromEntries((await fs.readFile(secretFile, 'utf8'))
  .split(/\r?\n/)
  .filter(line => line && !line.trimStart().startsWith('#') && line.includes('='))
  .map(line => {
    const separator = line.indexOf('=')
    return [line.slice(0, separator).trim(), line.slice(separator + 1).trim()]
  }))

const target = {
  host: env.PGHOST,
  port: Number(env.PGPORT),
  database: env.PGDATABASE,
  user: env.PGUSER,
  password: env.PGPASSWORD,
  ssl: false,
  connectionTimeoutMillis: 6000,
  application_name: 'gdj-f01-f02-api-hml-fixture',
}
assert.equal(target.host, '192.168.0.50', 'unexpected HML host')
assert.equal(target.port, 5432, 'unexpected HML port')
assert.equal(target.database, 'gdj_crm_hml', 'unexpected database')
assert.equal(target.user, 'gdj_w02_app', 'unexpected application user')
assert.ok(target.password, 'HML password is missing')
assert.ok(process.argv.includes('--apply'), 'explicit --apply flag required')

const client = new Client(target)

async function scalar(sql, values = []) {
  const result = await client.query(sql, values)
  return result.rows[0]
}

async function gdjObjects() {
  const result = await client.query(`
    SELECT 'relation' AS kind, c.relname AS name, c.relkind::text AS detail
    FROM pg_catalog.pg_class c
    JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public' AND c.relname LIKE 'gdj_w02_%'
    UNION ALL
    SELECT 'function', p.proname, pg_catalog.pg_get_function_identity_arguments(p.oid)
    FROM pg_catalog.pg_proc p
    JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public' AND p.proname LIKE 'gdj_w02_%'
    ORDER BY 1, 2, 3
  `)
  return result.rows
}

async function assertIntakePermissions() {
  const result = await client.query(`
    SELECT p.proname AS function_name,
           pg_catalog.has_function_privilege('gdj_w02_app', p.oid, 'EXECUTE') AS app_can_execute,
           NOT EXISTS (
             SELECT 1 FROM pg_catalog.aclexplode(
               COALESCE(p.proacl, pg_catalog.acldefault('f', p.proowner))
             ) acl WHERE acl.grantee = 0 AND acl.privilege_type = 'EXECUTE'
           ) AS public_cannot_execute
    FROM pg_catalog.pg_proc p
    JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public' AND p.proname IN (
      'gdj_registrar_ficha','gdj_reservar_entrega',
      'gdj_confirmar_entrega','gdj_reconciliar_entrega'
    )
    ORDER BY p.proname
  `)
  assert.equal(result.rowCount, 4, 'all four F01 RPCs must exist')
  for (const row of result.rows) {
    assert.equal(row.app_can_execute, true, `${row.function_name} must be available to the server app`)
    assert.equal(row.public_cannot_execute, true, `${row.function_name} must not be callable by PUBLIC`)
  }
}

function requestBody(submissionId) {
  return {
    submissionId,
    proposalConsent: 'on',
    campo_1: 'Empresa Fixture F01 HML',
    campo_3: '00000000000191',
    campo_7: 'contato@example.test',
    campo_8: '+5500000000000',
    campo_9: 'Representante Fixture',
    campo_10: 'Diretora Fixture',
    campo_11: 'representante@example.test',
    campo_31: 'Operador Fixture',
    campo_32: '2026-11-29',
    jobs: [
      { campo_22: 'Cargo Fixture A', campo_23: '2', campo_27: 'Requisito Fixture A', modelo_trabalho: 'Híbrido' },
      { campo_22: 'Cargo Fixture B', campo_23: '1', campo_27: 'Requisito Fixture B', modelo_trabalho: 'Remoto' },
    ],
  }
}

function invoke(handler, body) {
  const response = { statusCode: 200, payload: null }
  const res = {
    setHeader() {},
    status(statusCode) { response.statusCode = statusCode; return this },
    json(payload) { response.payload = payload; return this },
  }
  return Promise.resolve(handler({ method: 'POST', body }, res)).then(() => response)
}

const delay = ms => new Promise(resolve => setTimeout(resolve, ms))

try {
  await client.connect()
  const identity = await scalar(`
    SELECT current_database() AS database_name,
           current_user AS database_user,
           inet_server_addr()::text AS server_addr,
           inet_server_port() AS server_port,
           version() AS server_version,
           r.rolsuper, r.rolcreatedb, r.rolcreaterole, r.rolbypassrls,
           EXISTS (SELECT 1 FROM public.gdj_w02_schema_version
                   WHERE version = 'w02-san01-contract-v1') AS w02_v1
    FROM pg_catalog.pg_roles r WHERE r.rolname = current_user
  `)
  assert.equal(identity.database_name, 'gdj_crm_hml')
  assert.equal(identity.database_user, 'gdj_w02_app')
  assert.equal(identity.rolsuper, false)
  assert.equal(identity.rolcreatedb, false)
  assert.equal(identity.rolcreaterole, false)
  assert.equal(identity.rolbypassrls, false)
  assert.equal(identity.w02_v1, true)
  assert.equal(identity.server_addr, '10.0.3.5')
  assert.equal(identity.server_port, 5432)

  const objectsBefore = await gdjObjects()
  const migration = await fs.readFile(new URL('../../supabase/migrations/20261128193000_gdj_crm_hml_fichas_parceria.sql', import.meta.url), 'utf8')
  await client.query(migration)
  await assertIntakePermissions()

  const submissionId = randomUUID()
  const handler = createPartnerHandler(async ({ submissionId: id, empresa, perfis, textoEmail }) => {
    try {
      const result = await client.query(
        'SELECT public.gdj_registrar_ficha($1::uuid,$2::jsonb,$3::jsonb,$4::text) AS receipt',
        [id, JSON.stringify(empresa), JSON.stringify(perfis), textoEmail],
      )
      return result.rows[0].receipt
    } catch (error) {
      if (error.code === 'PT409') throw Object.assign(error, { status: 409 })
      throw error
    }
  })
  const body = requestBody(submissionId)
  const first = await invoke(handler, body)
  assert.equal(first.statusCode, 200)
  assert.deepEqual(first.payload, { ok: true, submissionId })

  const replay = await invoke(handler, body)
  assert.deepEqual(replay, first)

  const stored = await scalar(`
    SELECT count(*)::int AS ficha_count,
           (SELECT pg_catalog.jsonb_array_length(perfis)::int
            FROM gdj_intake.fichas WHERE id = $1::uuid) AS profile_count
    FROM gdj_intake.fichas WHERE id = $1::uuid
  `, [submissionId])
  assert.equal(stored.ficha_count, 1)
  assert.equal(stored.profile_count, 2)
  const profileIds = [stableProfileId(submissionId, 1), stableProfileId(submissionId, 2)]
  const savedProfiles = await client.query(`
    SELECT profile->>'profile_id' AS profile_id
    FROM gdj_intake.fichas f
    CROSS JOIN LATERAL pg_catalog.jsonb_array_elements(f.perfis) AS profile
    WHERE f.id = $1::uuid
    ORDER BY (profile->>'position')::integer
  `, [submissionId])
  assert.deepEqual(savedProfiles.rows.map(row => row.profile_id), profileIds)
  const initial = await client.query(
    'SELECT etapa, estado FROM gdj_intake.entregas WHERE ficha_id=$1::uuid ORDER BY etapa',
    [submissionId],
  )
  assert.deepEqual(initial.rows, [
    { etapa: 'email', estado: 'pendente' },
    { etapa: 'planilha', estado: 'pendente' },
  ])

  const otherProtocol = await scalar(
    'SELECT public.gdj_reservar_entrega($1::uuid,$2::text) AS reservation',
    [randomUUID(), 'planilha'],
  )
  assert.equal(otherProtocol.reservation, null, 'reservation must be scoped to exact submissionId')

  const reserve = async stage => scalar(
    'SELECT public.gdj_reservar_entrega($1::uuid,$2::text) AS reservation',
    [submissionId, stage],
  )
  const confirm = async (stage, lease, result, reference = null) => scalar(
    'SELECT public.gdj_confirmar_entrega($1::uuid,$2::text,$3::uuid,$4::text,$5::text) AS confirmed',
    [submissionId, stage, lease, result, reference],
  )
  const planilha1 = (await reserve('planilha')).reservation
  assert.equal(planilha1.protocolo, submissionId)
  assert.equal(planilha1.etapa, 'planilha')
  assert.equal(await confirm('planilha', planilha1.reserva, 'falha', 'fixture:known-failure'), true)
  await delay(5 * 60 * 1000 + 100)
  const planilha2 = (await reserve('planilha')).reservation
  assert.equal(planilha2.protocolo, submissionId)
  assert.equal(planilha2.tentativa, 2)
  assert.notEqual(planilha2.reserva, planilha1.reserva)
  assert.equal(await confirm('planilha', planilha2.reserva, 'concluida', 'sheets:fixture:row-1'), true)

  const email = (await reserve('email')).reservation
  assert.equal(email.protocolo, submissionId)
  assert.equal(await confirm('email', email.reserva, 'incerta', 'brevo:fixture-unknown'), true)
  assert.equal(await scalar(`
    SELECT public.gdj_reconciliar_entrega($1::uuid,$2::text,$3::boolean,$4::text) AS reconciled
  `, [submissionId, 'email', true, 'brevo:fixture-message-id']).then(x => x.reconciled), true)
  assert.equal((await reserve('email')).reservation, null, 'concluded email must not be sent again')

  const final = await client.query(
    'SELECT etapa, estado, tentativas, referencia FROM gdj_intake.entregas WHERE ficha_id=$1::uuid ORDER BY etapa',
    [submissionId],
  )
  assert.deepEqual(final.rows, [
    { etapa: 'email', estado: 'concluida', tentativas: 1, referencia: 'brevo:fixture-message-id' },
    { etapa: 'planilha', estado: 'concluida', tentativas: 2, referencia: 'sheets:fixture:row-1' },
  ])
  assert.deepEqual(await gdjObjects(), objectsBefore, 'W02 objects must be unchanged')
  console.log(JSON.stringify({
    destination: { database: identity.database_name, user: identity.database_user, server: identity.server_addr, port: identity.server_port, version: identity.server_version },
    migration: 'gdj-f01-f02-pg-hml-v1',
    api_receipt: first.payload,
    profile_ids: profileIds,
    initial_delivery_states: initial.rows,
    final_delivery_states: final.rows,
    counts: { fichas: stored.ficha_count, perfis: stored.profile_count, entregas: final.rowCount },
    reservation: 'public.gdj_reservar_entrega(submissionId, etapa) — scoped to exact protocol',
    w02_objects_preserved: objectsBefore.length,
    note: 'fictional HML fixture; no production data or general queue processed',
  }))
} finally {
  await client.end().catch(() => {})
}
