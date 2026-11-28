import test from 'node:test'
import assert from 'node:assert/strict'

const fixture = () => ({
  submissionId: '11111111-1111-4111-8111-111111111111',
  application: 'ficha_submetida',
  signature: null,
  approval: null,
  invitation: null,
  partnerId: '33333333-3333-4333-8333-333333333333',
  memberships: new Map(),
  activePartners: new Set(['partner-A', 'partner-B']),
  approvers: new Set(['gisele-fixture']),
  pendingApprovals: ['11111111-1111-4111-8111-111111111111'],
  vacancies: [
    { partner: 'A', id: '22222222-2222-4222-8222-222222222222', title: 'Cargo HML A', state: 'aberta', confirmed: 2 },
    { partner: 'B', id: '44444444-4444-4444-8444-444444444444', title: 'Cargo HML B', state: 'aberta', confirmed: 1 },
  ],
})

function recordSignature(db, event) {
  assert.equal(event.signatureValid, true, 'caller must verify provider signature first')
  if (db.signature) {
    const { contractId, ...storedEvent } = db.signature
    assert.deepEqual(storedEvent, event)
    return db.signature.contractId
  }
  db.signature = { ...event, contractId: '55555555-5555-4555-8555-555555555555' }
  db.application = 'contrato_assinado'
  return db.signature.contractId
}

function approve(db, session, decision = 'aprovada') {
  assert.ok(db.approvers.has(session?.userId), 'approval role must come from the server-side approver registry')
  const entry = { actor: session.userId, decision }
  if (db.approval) {
    assert.deepEqual(db.approval, entry)
    return 'approval-fixture-001'
  }
  assert.equal(db.application, 'contrato_assinado')
  db.approval = entry
  db.application = decision
  return 'approval-fixture-001'
}

function createInvitation(db, email, generation = 1) {
  assert.equal(db.application, 'aprovada')
  const normalized = email.trim().toLowerCase()
  if (db.invitation) {
    assert.equal(db.invitation.key, `${db.submissionId}:${normalized}:${generation}`)
    return db.invitation.id
  }
  db.invitation = {
    id: '66666666-6666-4666-8666-666666666666',
    key: `${db.submissionId}:${normalized}:${generation}`,
    email: normalized,
    state: 'pendente',
  }
  return db.invitation.id
}

function markDelivery(db, state, providerRef = null) {
  assert.ok(['enviado', 'incerto', 'falha'].includes(state))
  if (db.invitation.state === state && db.invitation.providerRef === providerRef) return true
  assert.ok(['pendente', 'enviando'].includes(db.invitation.state), 'uncertain delivery requires reconciliation')
  db.invitation.state = state
  db.invitation.providerRef = providerRef
  return true
}

function reconcileDelivery(db, state, evidence) {
  assert.equal(db.invitation.state, 'incerto')
  assert.ok(['enviado', 'falha'].includes(state))
  assert.ok(evidence)
  db.invitation.state = state
  db.invitation.providerRef = evidence
}

function accept(db, session, invitationId) {
  assert.ok(session?.userId, 'authenticated identity required')
  assert.equal(session.emailVerified, true)
  assert.equal(invitationId, db.invitation.id)
  assert.equal(session.email.toLowerCase(), db.invitation.email)
  if (db.invitation.state === 'aceito') {
    assert.equal(db.invitation.acceptedBy, session.userId)
    return db.partnerId
  }
  assert.equal(db.invitation.state, 'enviado')
  db.invitation.state = 'aceito'
  db.invitation.acceptedBy = session.userId
  db.memberships.set(session.userId, { partnerId: db.partnerId, state: 'ativo' })
  db.application = 'ativa'
  return db.partnerId
}

function queryPortal(db, session, params = {}) {
  assert.deepEqual(Object.keys(params), [], 'portal RPC accepts no client-selected identity/partner')
  if (!session?.userId || db.memberships.get(session.userId)?.state !== 'ativo') return []
  const partner = db.memberships.get(session.userId).partnerId
  return db.vacancies.filter(v => v.partner === (partner === 'partner-A' ? 'A' : 'B'))
    .map(({ id: vacancy_id, title, state, confirmed: confirmed_total }) => ({ vacancy_id, title, state, confirmed_total }))
}

function queryTeamVacancies(db, session, params = {}) {
  assert.deepEqual(Object.keys(params), [], 'staff RPC accepts no client-selected identity or scope')
  assert.ok(db.approvers.has(session?.userId), 'staff role must come from the server-side approver registry')
  return db.vacancies.map(v => ({
    partner_id: `partner-${v.partner}`,
    vacancy_id: v.id,
    title: v.title,
    state: v.state,
    confirmed_total: v.confirmed,
  }))
}

function createVacancy(db, session, title, params = {}) {
  assert.deepEqual(Object.keys(params), [], 'vacancy creation accepts no client-selected identity or scope')
  assert.ok(session?.userId, 'authenticated identity required')
  assert.ok(title.trim() && title.trim().length <= 160, 'vacancy title must be valid')
  const membership = db.memberships.get(session.userId)
  assert.equal(membership?.state, 'ativo', 'active membership required')
  assert.ok(db.activePartners.has(membership.partnerId), 'active partner required')
  assert.equal([...db.memberships.values()].filter(value => value.state === 'ativo' && value.partnerId === membership.partnerId).length, 1)
  const id = '77777777-7777-4777-8777-777777777777'
  db.vacancies.push({ partner: membership.partnerId === 'partner-A' ? 'A' : 'B', id, title: title.trim(), state: 'aberta', confirmed: 0 })
  return id
}

function queryPendingApprovals(db, session) {
  assert.ok(db.approvers.has(session?.userId), 'staff role must come from the server-side approver registry')
  return db.application === 'contrato_assinado'
    ? db.pendingApprovals.map(submission_id => ({ submission_id }))
    : []
}

test('signature → audited Gisele approval → idempotent invite → identity-bound acceptance', () => {
  const db = fixture()
  const signature = {
    provider: 'provider-fixture', envelopeId: 'env-fixture-001', eventId: 'evt-fixture-signed-001',
    signatureValid: true,
    documentSha256: 'a'.repeat(64),
    signedAt: '2026-11-28T12:00:00Z',
  }
  assert.equal(recordSignature(db, signature), recordSignature(db, signature))
  assert.equal(db.application, 'contrato_assinado')

  const gisele = { userId: 'gisele-fixture' }
  assert.deepEqual(queryPendingApprovals(db, gisele), [
    { submission_id: db.submissionId },
  ])
  assert.equal(approve(db, gisele), approve(db, gisele))
  assert.deepEqual(db.approval, { actor: 'gisele-fixture', decision: 'aprovada' })
  assert.equal(db.application, 'aprovada')

  const id1 = createInvitation(db, ' Parceiro-A@example.test ')
  const id2 = createInvitation(db, 'parceiro-a@example.test')
  assert.equal(id1, id2)
  assert.equal(db.invitation.email, 'parceiro-a@example.test')
  markDelivery(db, 'incerto', 'timeout-fixture')
  assert.throws(() => markDelivery(db, 'enviado', 'provider-fixture-001'))
  reconcileDelivery(db, 'enviado', 'provider-fixture-001')
  assert.equal(markDelivery(db, 'enviado', 'provider-fixture-001'), true)

  const sessionA = { userId: 'user-A', email: 'parceiro-a@example.test', emailVerified: true }
  assert.equal(accept(db, sessionA, id1), accept(db, sessionA, id1))
  assert.equal(db.application, 'ativa')
  assert.equal(db.memberships.get('user-A').partnerId, db.partnerId)
})

test('unauthorized approval, unverified/mismatched invitation identity, and invalid signature fail closed', () => {
  const db = fixture()
  const badSignature = { signatureValid: false }
  assert.throws(() => recordSignature(db, badSignature))
  assert.throws(() => approve(db, { userId: 'user-A', userMetadata: { role: 'gisele_approver' } }))
  assert.throws(() => createInvitation(db, 'partner-a@example.test'))
  db.application = 'aprovada'
  createInvitation(db, 'partner-a@example.test')
  db.invitation.state = 'enviado'
  assert.throws(() => accept(db, { userId: 'user-B', email: 'partner-b@example.test', emailVerified: true }, db.invitation.id))
  assert.throws(() => accept(db, { userId: 'user-A', email: 'partner-a@example.test', emailVerified: false }, db.invitation.id))
  assert.equal(db.memberships.size, 0)
})

test('partner query returns only own authorized vacancies and aggregate totals; revocation affects open sessions', () => {
  const db = fixture()
  const sessionA = { userId: 'user-A' }
  const sessionB = { userId: 'user-B' }
  const gisele = { userId: 'gisele-fixture' }
  db.memberships.set('user-A', { partnerId: 'partner-A', state: 'ativo' })
  db.memberships.set('user-B', { partnerId: 'partner-B', state: 'ativo' })

  const a = queryPortal(db, sessionA)
  const b = queryPortal(db, sessionB)
  assert.deepEqual(a.map(row => row.title), ['Cargo HML A'])
  assert.equal(a[0].confirmed_total, 2)
  assert.deepEqual(b.map(row => row.title), ['Cargo HML B'])
  assert.deepEqual(queryPortal(db, gisele), [])
  const teamVacancies = queryTeamVacancies(db, gisele)
  assert.deepEqual(teamVacancies.map(row => row.title), ['Cargo HML A', 'Cargo HML B'])
  assert.deepEqual(queryPendingApprovals(db, gisele), [])
  assert.throws(() => queryTeamVacancies(db, sessionA))
  assert.throws(() => queryTeamVacancies(db, sessionA, { role: 'gisele_approver', partner_id: 'partner-B' }))
  assert.deepEqual(queryPortal(db, { userId: 'unlinked' }), [])
  assert.throws(() => queryPortal(db, sessionA, { partner_id: 'partner-B' }))
  assert.equal(JSON.stringify(a).includes('candidate'), false)

  // The same already-open session is rechecked against current membership on every query.
  db.memberships.get('user-A').state = 'revogado'
  assert.deepEqual(queryPortal(db, sessionA), [])
})

test('vacancy creation derives partner from session, and fails for Gisele, unlinked user, or revoked open session', () => {
  const db = fixture()
  const sessionA = { userId: 'user-A' }
  const sessionB = { userId: 'user-B' }
  const gisele = { userId: 'gisele-fixture' }
  const unlinked = { userId: 'unlinked-fixture' }
  db.memberships.set('user-A', { partnerId: 'partner-A', state: 'ativo' })
  db.memberships.set('user-B', { partnerId: 'partner-B', state: 'ativo' })

  const created = createVacancy(db, sessionA, 'Vaga criada pelo Parceiro A')
  assert.equal(created, '77777777-7777-4777-8777-777777777777')
  assert.deepEqual(queryPortal(db, sessionA).map(row => row.title), ['Cargo HML A', 'Vaga criada pelo Parceiro A'])
  assert.deepEqual(queryPortal(db, sessionB).map(row => row.title), ['Cargo HML B'])
  assert.ok(queryTeamVacancies(db, gisele).some(row => row.vacancy_id === created))
  assert.throws(() => createVacancy(db, gisele, 'Escopo de equipe'))
  assert.throws(() => createVacancy(db, unlinked, 'Sem vínculo'))
  assert.throws(() => createVacancy(db, sessionA, 'Tentativa de escolher B', { partner_id: 'partner-B' }))

  db.memberships.get('user-A').state = 'revogado'
  assert.deepEqual(queryPortal(db, sessionA), [])
  assert.throws(() => createVacancy(db, sessionA, 'Sessão aberta após revogação'))
})

test('migration defines RLS-gated parameterless query and does not accept client identity as authorization', async () => {
  const { readFile } = await import('node:fs/promises')
  const sql = await readFile(new URL('../supabase/migrations/20261128124951_portal_partner_access_hml.sql', import.meta.url), 'utf8')
  assert.match(sql, /create policy memberships_read_self[\s\S]*auth_user_id = \(select auth\.uid\(\)\)[\s\S]*state = 'ativo'/i)
  assert.match(sql, /create function public\.gdj_portal_vagas_autorizadas\(\)[\s\S]*security invoker[\s\S]*private_authorized_vacancies/i)
  assert.match(sql, /create function public\.gdj_portal_criar_vaga\(p_title text\)[\s\S]*security invoker[\s\S]*private_create_vacancy\(p_title\)/i)
  assert.match(sql, /create function gdj_portal\.private_create_vacancy\(p_title text\)[\s\S]*security definer[\s\S]*auth\.uid\(\)[\s\S]*exactly one active partner membership required[\s\S]*insert into gdj_portal\.partner_vacancies[\s\S]*'aberta'/i)
  assert.doesNotMatch(sql, /create function public\.gdj_portal_criar_vaga\([^)]*(partner_id|auth_user_id|role)/i)
  assert.match(sql, /grant execute on function public\.gdj_portal_criar_vaga\(text\) to authenticated/i)
  assert.match(sql, /revoke all on function public\.gdj_portal_criar_vaga\(text\) from public, anon/i)
  assert.match(sql, /create function public\.gdj_portal_vagas_equipe_autorizadas\(\)[\s\S]*security invoker[\s\S]*private_team_authorized_vacancies/i)
  assert.match(sql, /create function gdj_portal\.private_team_authorized_vacancies\(\)[\s\S]*security definer[\s\S]*auth\.uid\(\)[\s\S]*gisele_approver/i)
  assert.match(sql, /create function public\.gdj_portal_aprovacoes_pendentes\(\)[\s\S]*private_pending_approvals/i)
  assert.match(sql, /create function public\.gdj_portal_aprovar_inscricao\([\s\S]*security invoker[\s\S]*gdj_portal\.approve_application/i)
  assert.match(sql, /create function gdj_portal\.private_authorized_vacancies\(\)[\s\S]*security definer[\s\S]*auth\.uid\(\)[\s\S]*state = 'ativo'/i)
  assert.doesNotMatch(sql, /grant select on gdj_portal\.referral_confirmations to authenticated/i)
  assert.doesNotMatch(sql, /create function public\.gdj_portal_vagas_autorizadas\([^)]*partner_id/i)
  assert.match(sql, /create function gdj_portal\.accept_invitation\(p_invitation_id uuid\)[\s\S]*v_user uuid := auth\.uid\(\)/i)
  assert.match(sql, /revoke update, delete, truncate on gdj_portal\.approval_events/i)
})
