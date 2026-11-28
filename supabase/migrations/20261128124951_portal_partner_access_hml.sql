-- Portal base for GDJ partner access. Local review branch only.
-- Requires P01 migrations that create gdj_intake.fichas.
-- Do not apply until an isolated Supabase Auth/RLS HML project is identified.

begin;

create schema gdj_portal;
revoke all on schema gdj_portal from public, anon, authenticated;
grant usage on schema gdj_portal to authenticated, service_role;

create table gdj_portal.applications (
  submission_id uuid primary key references gdj_intake.fichas(id) on delete restrict,
  state text not null default 'ficha_submetida'
    check (state in ('ficha_submetida', 'contrato_assinado', 'aprovada', 'rejeitada', 'convite_enviado', 'ativa', 'revogada')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

insert into gdj_portal.applications (submission_id)
select id from gdj_intake.fichas
on conflict (submission_id) do nothing;

create function gdj_portal.register_application_from_ficha()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  insert into gdj_portal.applications (submission_id)
  values (new.id)
  on conflict (submission_id) do nothing;
  return new;
end;
$$;

create trigger gdj_portal_register_application
after insert on gdj_intake.fichas
for each row execute function gdj_portal.register_application_from_ficha();

create table gdj_portal.contracts (
  contract_id uuid primary key default gen_random_uuid(),
  submission_id uuid not null unique references gdj_portal.applications(submission_id) on delete restrict,
  provider text not null check (length(btrim(provider)) between 1 and 80),
  envelope_id text not null check (length(btrim(envelope_id)) between 1 and 200),
  provider_event_id text not null check (length(btrim(provider_event_id)) between 1 and 200),
  document_object_key text not null check (length(btrim(document_object_key)) between 1 and 500),
  document_sha256 text not null check (document_sha256 ~ '^[0-9a-f]{64}$'),
  state text not null check (state in ('assinado', 'cancelado')),
  signed_at timestamptz not null,
  verified_at timestamptz not null default now(),
  unique (provider, provider_event_id),
  unique (provider, envelope_id)
);

create table gdj_portal.approvers (
  user_id uuid primary key references auth.users(id) on delete restrict,
  role text not null check (role = 'gisele_approver'),
  enabled boolean not null default true,
  added_at timestamptz not null default now()
);

create table gdj_portal.approval_events (
  approval_id uuid primary key default gen_random_uuid(),
  submission_id uuid not null unique references gdj_portal.applications(submission_id) on delete restrict,
  actor_user_id uuid not null references auth.users(id) on delete restrict,
  decision text not null check (decision in ('aprovada', 'rejeitada')),
  note text,
  decided_at timestamptz not null default now()
);

create table gdj_portal.partners (
  partner_id uuid primary key default gen_random_uuid(),
  submission_id uuid not null unique references gdj_portal.applications(submission_id) on delete restrict,
  state text not null default 'pendente'
    check (state in ('pendente', 'ativo', 'revogado')),
  created_at timestamptz not null default now(),
  activated_at timestamptz,
  revoked_at timestamptz
);

create table gdj_portal.invitations (
  invitation_id uuid primary key default gen_random_uuid(),
  submission_id uuid not null references gdj_portal.applications(submission_id) on delete restrict,
  email_normalized text not null check (email_normalized = lower(btrim(email_normalized))),
  generation integer not null check (generation > 0),
  state text not null default 'pendente'
    check (state in ('pendente', 'enviando', 'enviado', 'incerto', 'falha', 'aceito', 'revogado')),
  provider_invitation_ref text,
  created_at timestamptz not null default now(),
  delivered_at timestamptz,
  accepted_by uuid references auth.users(id) on delete restrict,
  accepted_at timestamptz,
  unique (submission_id, email_normalized, generation),
  check ((state = 'aceito') = (accepted_by is not null and accepted_at is not null))
);

create table gdj_portal.memberships (
  partner_id uuid not null references gdj_portal.partners(partner_id) on delete restrict,
  auth_user_id uuid not null references auth.users(id) on delete restrict,
  invitation_id uuid not null unique references gdj_portal.invitations(invitation_id) on delete restrict,
  state text not null default 'ativo' check (state in ('ativo', 'revogado')),
  created_at timestamptz not null default now(),
  revoked_at timestamptz,
  primary key (partner_id, auth_user_id),
  check ((state = 'revogado') = (revoked_at is not null))
);

-- This table contains only aggregate-safe referral attribution, never candidate PII.
create table gdj_portal.partner_vacancies (
  partner_id uuid not null references gdj_portal.partners(partner_id) on delete restrict,
  vacancy_id uuid not null,
  title text not null,
  state text not null check (state in ('aberta', 'pausada', 'encerrada')),
  authorized_at timestamptz not null default now(),
  primary key (partner_id, vacancy_id)
);

create table gdj_portal.referral_confirmations (
  confirmation_id uuid primary key default gen_random_uuid(),
  partner_id uuid not null,
  vacancy_id uuid not null,
  source_ref text not null,
  confirmed_at timestamptz not null default now(),
  unique (partner_id, vacancy_id, source_ref),
  foreign key (partner_id, vacancy_id)
    references gdj_portal.partner_vacancies(partner_id, vacancy_id) on delete restrict
);

-- All portal tables are private-by-default, including for service_role direct table access.
do $$
declare
  t text;
begin
  foreach t in array array[
    'applications', 'contracts', 'approvers', 'approval_events', 'partners',
    'invitations', 'memberships', 'partner_vacancies', 'referral_confirmations'
  ] loop
    execute format('alter table gdj_portal.%I enable row level security', t);
    execute format('alter table gdj_portal.%I force row level security', t);
  end loop;
end;
$$;

create policy memberships_read_self on gdj_portal.memberships
for select to authenticated
using (auth_user_id = (select auth.uid()) and state = 'ativo');

create policy vacancies_read_active_membership on gdj_portal.partner_vacancies
for select to authenticated
using (exists (
  select 1 from gdj_portal.memberships m
  where m.partner_id = partner_vacancies.partner_id
    and m.auth_user_id = (select auth.uid()) and m.state = 'ativo'
));

create policy confirmations_read_active_membership on gdj_portal.referral_confirmations
for select to authenticated
using (exists (
  select 1 from gdj_portal.memberships m
  where m.partner_id = referral_confirmations.partner_id
    and m.auth_user_id = (select auth.uid()) and m.state = 'ativo'
));

grant all on all tables in schema gdj_portal to service_role;
revoke all on all tables in schema gdj_portal from public, anon;
revoke all on all functions in schema gdj_portal from public, anon, authenticated;

-- The webhook caller must validate the provider signature before invoking this RPC.
create function gdj_portal.record_verified_signature(
  p_submission_id uuid,
  p_provider text,
  p_envelope_id text,
  p_provider_event_id text,
  p_document_object_key text,
  p_document_sha256 text,
  p_signed_at timestamptz
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_contract gdj_portal.contracts%rowtype;
begin
  if p_submission_id is null or p_signed_at is null
     or p_document_sha256 !~ '^[0-9a-f]{64}$'
     or nullif(btrim(p_document_object_key), '') is null then
    raise exception 'signature payload invalid' using errcode = '22023';
  end if;

  insert into gdj_portal.contracts (
    submission_id, provider, envelope_id, provider_event_id,
    document_object_key, document_sha256, state, signed_at
  ) values (
    p_submission_id, btrim(p_provider), btrim(p_envelope_id), btrim(p_provider_event_id),
    btrim(p_document_object_key), p_document_sha256, 'assinado', p_signed_at
  ) on conflict (provider, provider_event_id) do nothing;

  select * into v_contract from gdj_portal.contracts
  where provider = btrim(p_provider) and provider_event_id = btrim(p_provider_event_id);
  if not found or v_contract.submission_id <> p_submission_id
     or v_contract.envelope_id <> btrim(p_envelope_id)
     or v_contract.document_object_key <> btrim(p_document_object_key)
     or v_contract.document_sha256 <> p_document_sha256 then
    raise exception 'signature event conflicts with existing contract' using errcode = '23505';
  end if;

  update gdj_portal.applications
  set state = 'contrato_assinado', updated_at = now()
  where submission_id = p_submission_id and state = 'ficha_submetida';
  return v_contract.contract_id;
end;
$$;

create function gdj_portal.approve_application(
  p_submission_id uuid,
  p_decision text,
  p_note text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_approval uuid;
  v_existing gdj_portal.approval_events%rowtype;
begin
  if v_actor is null or p_decision not in ('aprovada', 'rejeitada') then
    raise exception 'approval not authorized' using errcode = '42501';
  end if;
  if not exists (select 1 from gdj_portal.approvers a
    where a.user_id = v_actor and a.enabled and a.role = 'gisele_approver') then
    raise exception 'approval not authorized' using errcode = '42501';
  end if;
  if not exists (select 1 from gdj_portal.contracts c
    where c.submission_id = p_submission_id and c.state = 'assinado') then
    raise exception 'signed contract required' using errcode = '23514';
  end if;

  select * into v_existing from gdj_portal.approval_events e
  where e.submission_id = p_submission_id;
  if found then
    if v_existing.actor_user_id = v_actor and v_existing.decision = p_decision
       and v_existing.note is not distinct from left(p_note, 1000) then
      return v_existing.approval_id;
    end if;
    raise exception 'application already has a final approval decision' using errcode = '23505';
  end if;

  insert into gdj_portal.approval_events (submission_id, actor_user_id, decision, note)
  values (p_submission_id, v_actor, p_decision, left(p_note, 1000))
  returning approval_id into v_approval;

  update gdj_portal.applications set state = p_decision, updated_at = now()
  where submission_id = p_submission_id and state = 'contrato_assinado';
  if not found then raise exception 'application transition conflict' using errcode = '23514'; end if;

  if p_decision = 'aprovada' then
    insert into gdj_portal.partners (submission_id) values (p_submission_id)
    on conflict (submission_id) do nothing;
  end if;
  return v_approval;
end;
$$;

-- PostgREST-facing approval entry point for Gisele's signed-in session.
create function public.gdj_portal_aprovar_inscricao(
  p_submission_id uuid,
  p_decision text,
  p_note text default null
)
returns uuid
language sql
security invoker
set search_path = ''
as $$
  select gdj_portal.approve_application(p_submission_id, p_decision, p_note);
$$;

-- Logical invite creation is idempotent. Delivery timeouts become 'incerto' and
-- require reconciliation before another provider call.
create function gdj_portal.create_invitation(p_submission_id uuid, p_generation integer default 1)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_ficha gdj_intake.fichas%rowtype;
  v_email text;
  v_invitation uuid;
begin
  if p_generation is null or p_generation < 1 then
    raise exception 'invitation generation invalid' using errcode = '22023';
  end if;
  if not exists (select 1 from gdj_portal.applications a
    join gdj_portal.approval_events e using (submission_id)
    join gdj_portal.contracts c using (submission_id)
    where a.submission_id = p_submission_id and a.state = 'aprovada'
      and e.decision = 'aprovada' and c.state = 'assinado') then
    raise exception 'signed and approved application required' using errcode = '23514';
  end if;
  select * into strict v_ficha from gdj_intake.fichas where id = p_submission_id;
  v_email := case when v_ficha.empresa ->> 'differentSigner' = 'on'
    then v_ficha.empresa ->> 'signerEmail' else v_ficha.empresa ->> 'campo_7' end;
  v_email := lower(btrim(coalesce(v_email, '')));
  if v_email !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$' then
    raise exception 'invitation email missing from submitted ficha' using errcode = '22023';
  end if;

  insert into gdj_portal.invitations (submission_id, email_normalized, generation)
  values (p_submission_id, v_email, p_generation)
  on conflict (submission_id, email_normalized, generation) do nothing;
  select invitation_id into v_invitation from gdj_portal.invitations
  where submission_id = p_submission_id and email_normalized = v_email and generation = p_generation;
  return v_invitation;
end;
$$;

create function gdj_portal.mark_invitation_delivery(
  p_invitation_id uuid, p_state text, p_provider_ref text default null
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_submission_id uuid;
  v_current gdj_portal.invitations%rowtype;
begin
  if p_state not in ('enviado', 'incerto', 'falha') then
    raise exception 'delivery state invalid' using errcode = '22023';
  end if;
  update gdj_portal.invitations
  set state = p_state,
      provider_invitation_ref = left(p_provider_ref, 200),
      delivered_at = case when p_state = 'enviado' then now() else delivered_at end
  where invitation_id = p_invitation_id and state in ('pendente', 'enviando');
  if found then
    if p_state = 'enviado' then
      select submission_id into v_submission_id from gdj_portal.invitations
      where invitation_id = p_invitation_id;
      update gdj_portal.applications set state = 'convite_enviado', updated_at = now()
      where submission_id = v_submission_id and state = 'aprovada';
    end if;
    return true;
  end if;
  select * into v_current from gdj_portal.invitations where invitation_id = p_invitation_id;
  return found and v_current.state = p_state
    and v_current.provider_invitation_ref is not distinct from left(p_provider_ref, 200);
end;
$$;

create function gdj_portal.reconcile_invitation_delivery(
  p_invitation_id uuid, p_result text, p_provider_ref text
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_submission_id uuid;
begin
  if p_result not in ('enviado', 'falha') or nullif(btrim(p_provider_ref), '') is null then
    raise exception 'reconciliation evidence required' using errcode = '22023';
  end if;
  update gdj_portal.invitations
  set state = p_result, provider_invitation_ref = left(p_provider_ref, 200),
      delivered_at = case when p_result = 'enviado' then now() else delivered_at end
  where invitation_id = p_invitation_id and state = 'incerto'
  returning submission_id into v_submission_id;
  if not found then return false; end if;
  if p_result = 'enviado' then
    update gdj_portal.applications set state = 'convite_enviado', updated_at = now()
    where submission_id = v_submission_id and state = 'aprovada';
  end if;
  return true;
end;
$$;

-- Invitation ID is only a locator. Auth identity and partner are derived server-side.
create function gdj_portal.accept_invitation(p_invitation_id uuid)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user uuid := auth.uid();
  v_email text;
  v_confirmed_at timestamptz;
  v_invitation gdj_portal.invitations%rowtype;
  v_partner uuid;
begin
  if v_user is null then raise exception 'authentication required' using errcode = '42501'; end if;
  select lower(btrim(u.email)), u.email_confirmed_at into v_email, v_confirmed_at
  from auth.users u where u.id = v_user;
  if v_email is null or v_confirmed_at is null then
    raise exception 'verified auth email required' using errcode = '42501';
  end if;
  select * into v_invitation from gdj_portal.invitations i
  where i.invitation_id = p_invitation_id for update;
  if not found or v_invitation.email_normalized <> v_email then
    raise exception 'invitation not valid for authenticated identity' using errcode = '42501';
  end if;
  if v_invitation.state = 'aceito' and v_invitation.accepted_by = v_user then
    select m.partner_id into v_partner from gdj_portal.memberships m
    where m.invitation_id = v_invitation.invitation_id and m.auth_user_id = v_user and m.state = 'ativo';
    if v_partner is not null then return v_partner; end if;
  end if;
  if v_invitation.state <> 'enviado' then
    raise exception 'invitation not delivered' using errcode = '42501';
  end if;
  select p.partner_id into v_partner from gdj_portal.partners p
  where p.submission_id = v_invitation.submission_id and p.state = 'pendente';
  if v_partner is null then raise exception 'approved partner unavailable' using errcode = '23514'; end if;

  insert into gdj_portal.memberships (partner_id, auth_user_id, invitation_id)
  values (v_partner, v_user, v_invitation.invitation_id)
  on conflict (partner_id, auth_user_id) do nothing;
  update gdj_portal.invitations set state = 'aceito', accepted_by = v_user, accepted_at = now()
  where invitation_id = v_invitation.invitation_id and state = 'enviado';
  if not found then raise exception 'invitation acceptance conflict' using errcode = '23514'; end if;
  update gdj_portal.partners set state = 'ativo', activated_at = now() where partner_id = v_partner;
  update gdj_portal.applications set state = 'ativa', updated_at = now()
  where submission_id = v_invitation.submission_id;
  return v_partner;
end;
$$;

create function gdj_portal.revoke_membership(p_partner_id uuid, p_auth_user_id uuid)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_submission_id uuid;
begin
  update gdj_portal.memberships set state = 'revogado', revoked_at = now()
  where partner_id = p_partner_id and auth_user_id = p_auth_user_id and state = 'ativo';
  if not found then return false; end if;
  if not exists (select 1 from gdj_portal.memberships m
    where m.partner_id = p_partner_id and m.state = 'ativo') then
    select p.submission_id into v_submission_id from gdj_portal.partners p
    where p.partner_id = p_partner_id;
    update gdj_portal.partners set state = 'revogado', revoked_at = now()
    where partner_id = p_partner_id;
    update gdj_portal.applications a set state = 'revogada', updated_at = now()
    where a.submission_id = v_submission_id;
  end if;
  return true;
end;
$$;

create function gdj_portal.private_authorized_vacancies()
returns table (vacancy_id uuid, title text, state text, confirmed_total bigint)
language sql
stable
security definer
set search_path = ''
as $$
  select pv.vacancy_id, pv.title, pv.state, count(rc.confirmation_id)::bigint
  from gdj_portal.partner_vacancies pv
  join gdj_portal.memberships m
    on m.partner_id = pv.partner_id and m.auth_user_id = (select auth.uid()) and m.state = 'ativo'
  join gdj_portal.partners p
    on p.partner_id = pv.partner_id and p.state = 'ativo'
  left join gdj_portal.referral_confirmations rc
    on rc.partner_id = pv.partner_id and rc.vacancy_id = pv.vacancy_id
  where (select auth.uid()) is not null
  group by pv.partner_id, pv.vacancy_id, pv.title, pv.state
  order by pv.title, pv.vacancy_id;
$$;

create function public.gdj_portal_vagas_autorizadas()
returns table (vacancy_id uuid, title text, state text, confirmed_total bigint)
language sql
stable
security invoker
set search_path = ''
as $$
  select q.vacancy_id, q.title, q.state, q.confirmed_total
  from gdj_portal.private_authorized_vacancies() q;
$$;

-- Partners can create a vacancy only in the scope derived from their current
-- authenticated membership. The client supplies a title, never partner/user IDs.
create function gdj_portal.private_create_vacancy(p_title text)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user uuid := (select auth.uid());
  v_partner uuid;
  v_membership_count integer;
  v_vacancy uuid := gen_random_uuid();
begin
  if v_user is null then
    raise exception 'authentication required' using errcode = '42501';
  end if;
  if nullif(btrim(p_title), '') is null or length(btrim(p_title)) > 160 then
    raise exception 'vacancy title invalid' using errcode = '22023';
  end if;

  select count(*)::integer, min(m.partner_id::text)::uuid
    into v_membership_count, v_partner
  from gdj_portal.memberships m
  join gdj_portal.partners p on p.partner_id = m.partner_id and p.state = 'ativo'
  where m.auth_user_id = v_user and m.state = 'ativo';
  if v_membership_count <> 1 then
    raise exception 'exactly one active partner membership required' using errcode = '42501';
  end if;

  insert into gdj_portal.partner_vacancies (partner_id, vacancy_id, title, state)
  values (v_partner, v_vacancy, btrim(p_title), 'aberta');
  return v_vacancy;
end;
$$;

-- Stable PostgREST contract for the screen. Session and partner scope are
-- resolved again in the private function; no caller-provided scope is trusted.
create function public.gdj_portal_criar_vaga(p_title text)
returns uuid
language sql
security invoker
set search_path = ''
as $$
  select gdj_portal.private_create_vacancy(p_title);
$$;

-- Explicit staff pathway: separate from partner RPC; only aggregate-safe rows.
-- Authorization comes from the server-side approver registry and auth.uid().
create function gdj_portal.private_team_authorized_vacancies()
returns table (partner_id uuid, vacancy_id uuid, title text, state text, confirmed_total bigint)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if not exists (
    select 1 from gdj_portal.approvers a
    where a.user_id = (select auth.uid()) and a.enabled and a.role = 'gisele_approver'
  ) then
    raise exception 'staff portal access not authorized' using errcode = '42501';
  end if;
  return query
  select pv.partner_id, pv.vacancy_id, pv.title, pv.state,
         count(rc.confirmation_id)::bigint
  from gdj_portal.partner_vacancies pv
  join gdj_portal.partners p on p.partner_id = pv.partner_id and p.state = 'ativo'
  left join gdj_portal.referral_confirmations rc
    on rc.partner_id = pv.partner_id and rc.vacancy_id = pv.vacancy_id
  group by pv.partner_id, pv.vacancy_id, pv.title, pv.state
  order by pv.title, pv.vacancy_id;
end;
$$;

create function public.gdj_portal_vagas_equipe_autorizadas()
returns table (partner_id uuid, vacancy_id uuid, title text, state text, confirmed_total bigint)
language sql
stable
security invoker
set search_path = ''
as $$
  select q.partner_id, q.vacancy_id, q.title, q.state, q.confirmed_total
  from gdj_portal.private_team_authorized_vacancies() q;
$$;

-- Gisele's queue exposes only the immutable submission ID needed to approve.
create function gdj_portal.private_pending_approvals()
returns table (submission_id uuid, contract_id uuid, signed_at timestamptz)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if not exists (
    select 1 from gdj_portal.approvers a
    where a.user_id = (select auth.uid()) and a.enabled and a.role = 'gisele_approver'
  ) then
    raise exception 'staff portal access not authorized' using errcode = '42501';
  end if;
  return query
  select c.submission_id, c.contract_id, c.signed_at
  from gdj_portal.contracts c
  join gdj_portal.applications a using (submission_id)
  where c.state = 'assinado' and a.state = 'contrato_assinado'
    and not exists (
      select 1 from gdj_portal.approval_events e where e.submission_id = c.submission_id
    )
  order by c.signed_at, c.submission_id;
end;
$$;

create function public.gdj_portal_aprovacoes_pendentes()
returns table (submission_id uuid, contract_id uuid, signed_at timestamptz)
language sql
stable
security invoker
set search_path = ''
as $$
  select q.submission_id, q.contract_id, q.signed_at
  from gdj_portal.private_pending_approvals() q;
$$;

revoke all on function public.gdj_portal_vagas_autorizadas() from public, anon;
grant execute on function public.gdj_portal_vagas_autorizadas() to authenticated;
revoke all on function public.gdj_portal_criar_vaga(text) from public, anon;
grant execute on function public.gdj_portal_criar_vaga(text) to authenticated;
grant execute on function public.gdj_portal_vagas_equipe_autorizadas() to authenticated;
grant execute on function public.gdj_portal_aprovacoes_pendentes() to authenticated;
grant execute on function public.gdj_portal_aprovar_inscricao(uuid,text,text) to authenticated;
grant execute on function gdj_portal.private_authorized_vacancies() to authenticated;
grant execute on function gdj_portal.private_create_vacancy(text) to authenticated;
grant execute on function gdj_portal.private_team_authorized_vacancies() to authenticated;
grant execute on function gdj_portal.private_pending_approvals() to authenticated;
revoke all on function gdj_portal.private_authorized_vacancies() from public, anon;
revoke all on function gdj_portal.private_create_vacancy(text) from public, anon;
revoke all on function gdj_portal.private_team_authorized_vacancies() from public, anon;
revoke all on function gdj_portal.private_pending_approvals() from public, anon;
revoke all on function public.gdj_portal_vagas_equipe_autorizadas() from public, anon;
revoke all on function public.gdj_portal_aprovacoes_pendentes() from public, anon;
revoke all on function public.gdj_portal_aprovar_inscricao(uuid,text,text) from public, anon;
grant execute on function gdj_portal.record_verified_signature(uuid,text,text,text,text,text,timestamptz) to service_role;
grant execute on function gdj_portal.approve_application(uuid,text,text) to authenticated;
grant execute on function gdj_portal.create_invitation(uuid,integer) to service_role;
grant execute on function gdj_portal.mark_invitation_delivery(uuid,text,text) to service_role;
grant execute on function gdj_portal.reconcile_invitation_delivery(uuid,text,text) to service_role;
grant execute on function gdj_portal.accept_invitation(uuid) to authenticated;
grant execute on function gdj_portal.revoke_membership(uuid,uuid) to service_role;
revoke all on function gdj_portal.register_application_from_ficha() from public, anon, authenticated;
revoke all on function gdj_portal.approve_application(uuid,text,text) from public, anon;
revoke all on function gdj_portal.accept_invitation(uuid) from public, anon;
revoke all on function gdj_portal.record_verified_signature(uuid,text,text,text,text,text,timestamptz) from public, anon, authenticated;
revoke all on function gdj_portal.create_invitation(uuid,integer) from public, anon, authenticated;
revoke all on function gdj_portal.mark_invitation_delivery(uuid,text,text) from public, anon, authenticated;
revoke all on function gdj_portal.reconcile_invitation_delivery(uuid,text,text) from public, anon, authenticated;
revoke all on function gdj_portal.revoke_membership(uuid,uuid) from public, anon, authenticated;
revoke update, delete, truncate on gdj_portal.approval_events from public, anon, authenticated, service_role;

commit;
