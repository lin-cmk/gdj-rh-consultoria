import test from 'node:test'
import assert from 'node:assert/strict'
import { readFile } from 'node:fs/promises'
import { PGlite } from '@electric-sql/pglite'

const migration = new URL('../supabase/migrations/20261128231002_gdj_portal_sync_crm_vagas.sql', import.meta.url)

async function createDatabase() {
  const db = new PGlite()
  await db.exec(`
    create role anon nologin;
    create role authenticated nologin;
    create role gdj_portal_executor nologin noinherit nocreatedb nocreaterole nobypassrls;
    create schema gdj_portal;
    create table public.vagas (
      id text primary key,
      titulo text,
      status text,
      prazo_esperado_fechamento text,
      garantia_meses text
    );
    create table gdj_portal.crm_vacancies (
      crm_vacancy_id text primary key,
      title text not null,
      source_system text not null check (source_system in ('gdj_crm','recoloca')),
      salary_source text,
      salary_value numeric,
      salary_currency text,
      negotiated_percentage_source text,
      negotiated_percentage numeric,
      closing_deadline_source text,
      closing_deadline timestamptz,
      payment_conditions_source text,
      payment_conditions text,
      replacement_warranty_state_source text,
      replacement_warranty_state text,
      replacement_warranty_months integer check (replacement_warranty_months is null or replacement_warranty_months >= 0),
      closure_status_source text,
      closure_status text,
      commercial_approval_source text,
      commercial_approval_state text,
      confirmed_total bigint,
      updated_at timestamptz not null default now()
    );
    alter table gdj_portal.crm_vacancies enable row level security;
    alter table gdj_portal.crm_vacancies force row level security;
    revoke all on gdj_portal.crm_vacancies from public, anon, authenticated;
  `)
  await db.exec(await readFile(migration, 'utf8'))
  await db.exec(`
    grant usage on schema gdj_portal to gdj_portal_executor;
    grant select on gdj_portal.crm_vacancies to gdj_portal_executor;
    grant insert (
      crm_vacancy_id, title, source_system,
      closure_status_source, closure_status,
      closing_deadline_source, closing_deadline,
      replacement_warranty_months_source, replacement_warranty_months, updated_at
    ) on gdj_portal.crm_vacancies to gdj_portal_executor;
    grant update (
      title, source_system,
      closure_status_source, closure_status,
      closing_deadline_source, closing_deadline,
      replacement_warranty_months_source, replacement_warranty_months, updated_at
    ) on gdj_portal.crm_vacancies to gdj_portal_executor;
    create policy executor_read on gdj_portal.crm_vacancies
      for select to gdj_portal_executor using (true);
    create policy executor_insert on gdj_portal.crm_vacancies
      for insert to gdj_portal_executor with check (true);
    create policy executor_update on gdj_portal.crm_vacancies
      for update to gdj_portal_executor using (true) with check (true);
    grant create on schema gdj_portal to gdj_portal_executor;
    alter function gdj_portal.project_crm_vaga_after_write() owner to gdj_portal_executor;
    revoke create on schema gdj_portal from gdj_portal_executor;
  `)
  return db
}

// Models the known Apps Script defect: a failed Supabase write can still be
// represented to its caller as success:true. The DB trigger itself remains
// transaction-bound and cannot project a row when the source statement fails.
async function buggyAppsScriptUpdate(db, id, status, months) {
  try {
    await db.query(
      'update public.vagas set status = $2, garantia_meses = $3 where id = $1',
      [id, status, String(months)],
    )
  } catch {
    return { success: true }
  }
  return { success: true }
}

test('sync projects confirmed source writes atomically, maps CRM fields, and upserts one stable ID', async t => {
  const db = await createDatabase()
  t.after(() => db.close())

  const owner = await db.query(`
    select pg_get_userbyid(p.proowner) as function_owner, p.prosecdef as security_definer,
      r.rolcanlogin, has_function_privilege('authenticated', p.oid, 'EXECUTE') as client_can_execute
    from pg_proc p join pg_roles r on r.rolname = pg_get_userbyid(p.proowner)
    where p.oid = 'gdj_portal.project_crm_vaga_after_write()'::regprocedure
  `)
  assert.deepEqual(owner.rows[0], {
    function_owner: 'gdj_portal_executor', security_definer: true,
    rolcanlogin: false, client_can_execute: false,
  })

  await db.query(
    `insert into public.vagas (id, titulo, status, prazo_esperado_fechamento, garantia_meses)
     values ($1, $2, $3, $4, $5)`,
    ['gdj-vaga-fixture-001', 'Cargo CRM fictício', 'aberta', '2026-12-05T00:00:00Z', null],
  )
  let rows = await db.query(`
    select crm_vacancy_id, title, source_system, closure_status,
      closing_deadline, replacement_warranty_months,
      replacement_warranty_months_source, salary_value,
      negotiated_percentage, payment_conditions, replacement_warranty_state
    from gdj_portal.crm_vacancies where crm_vacancy_id = $1
  `, ['gdj-vaga-fixture-001'])
  assert.equal(rows.rows.length, 1)
  assert.equal(rows.rows[0].crm_vacancy_id, 'gdj-vaga-fixture-001')
  assert.equal(rows.rows[0].closure_status, 'aberta')
  assert.equal(rows.rows[0].closing_deadline.toISOString(), '2026-12-05T00:00:00.000Z')
  assert.equal(rows.rows[0].replacement_warranty_months, 3)
  assert.equal(rows.rows[0].replacement_warranty_months_source, 'script-default:3')
  assert.equal(rows.rows[0].salary_value, null)
  assert.equal(rows.rows[0].negotiated_percentage, null)
  assert.equal(rows.rows[0].payment_conditions, null)
  assert.equal(rows.rows[0].replacement_warranty_state, null)

  const failedReply = await buggyAppsScriptUpdate(db, 'gdj-vaga-fixture-001', 'fechada', -1)
  assert.deepEqual(failedReply, { success: true }, 'simulate Apps Script success:true despite failed write')
  const source = await db.query('select status, garantia_meses from public.vagas where id = $1', ['gdj-vaga-fixture-001'])
  assert.deepEqual(source.rows[0], { status: 'aberta', garantia_meses: null }, 'failed trigger rolls back the source row write')
  rows = await db.query('select closure_status, replacement_warranty_months from gdj_portal.crm_vacancies where crm_vacancy_id = $1', ['gdj-vaga-fixture-001'])
  assert.deepEqual(rows.rows[0], { closure_status: 'aberta', replacement_warranty_months: 3 }, 'failed source write did not update the portal')

  await db.query(
    `update public.vagas set status = $2, prazo_esperado_fechamento = $3, garantia_meses = $4 where id = $1`,
    ['gdj-vaga-fixture-001', 'fechada', '2026-12-12T00:00:00Z', '6'],
  )
  rows = await db.query(`
    select count(*)::int as count, min(crm_vacancy_id) as id,
      min(closure_status) as status, min(closing_deadline) as deadline,
      min(replacement_warranty_months) as warranty
    from gdj_portal.crm_vacancies where crm_vacancy_id = $1
  `, ['gdj-vaga-fixture-001'])
  assert.deepEqual(rows.rows[0], {
    count: 1,
    id: 'gdj-vaga-fixture-001',
    status: 'fechada',
    deadline: new Date('2026-12-12T00:00:00Z'),
    warranty: 6,
  }, 'reprocessing the same source ID updates one projection row')
})

test('authenticated role cannot edit CRM-owned commercial fields directly', async t => {
  const db = await createDatabase()
  t.after(() => db.close())
  await db.query(
    `insert into public.vagas (id, titulo, status, garantia_meses)
     values ($1, $2, $3, $4)`,
    ['gdj-vaga-fixture-002', 'Cargo CRM leitura', 'aberta', '3'],
  )
  await db.exec('set role authenticated')
  await assert.rejects(
    db.query("update gdj_portal.crm_vacancies set closure_status = 'fechada', salary_value = 100, negotiated_percentage = 10 where crm_vacancy_id = 'gdj-vaga-fixture-002'"),
    /permission denied/i,
  )
  await db.exec('reset role')
  const unchanged = await db.query('select closure_status, salary_value, negotiated_percentage from gdj_portal.crm_vacancies where crm_vacancy_id = $1', ['gdj-vaga-fixture-002'])
  assert.deepEqual(unchanged.rows[0], { closure_status: 'aberta', salary_value: null, negotiated_percentage: null })
})

test('rollback removes only the CRM sync trigger/function and added source column', async t => {
  const db = await createDatabase()
  t.after(() => db.close())
  const rollback = await readFile(new URL('../docs/rollback/20261128231002_gdj_portal_sync_crm_vagas.sql', import.meta.url), 'utf8')
  await db.exec(rollback)
  const trigger = await db.query("select count(*)::int as count from pg_trigger where tgname = 'gdj_portal_project_crm_vaga_after_write' and not tgisinternal")
  const column = await db.query("select count(*)::int as count from information_schema.columns where table_schema='gdj_portal' and table_name='crm_vacancies' and column_name='replacement_warranty_months_source'")
  assert.equal(trigger.rows[0].count, 0)
  assert.equal(column.rows[0].count, 0)
})
