-- HML-only proposal: scoped CRM vacancy projection and create requests.
-- Requires 20261128124951_portal_partner_access_hml.sql.
-- Do not apply until an isolated GDJ Supabase Auth project is confirmed.

begin;

create table gdj_portal.organizations (
  organization_id uuid primary key default gen_random_uuid(),
  context_kind text not null check (context_kind in ('consultoria', 'empresa_cliente')),
  crm_organization_ref text,
  display_label text not null,
  active boolean not null default true,
  unique (context_kind, crm_organization_ref)
);

create table gdj_portal.organization_memberships (
  organization_id uuid not null references gdj_portal.organizations(organization_id) on delete restrict,
  auth_user_id uuid not null references auth.users(id) on delete restrict,
  role text not null check (role in ('administrador', 'equipe', 'consultoria', 'empresa_cliente')),
  state text not null default 'ativo' check (state in ('ativo', 'revogado')),
  created_at timestamptz not null default now(),
  revoked_at timestamptz,
  primary key (organization_id, auth_user_id),
  check ((state = 'revogado') = (revoked_at is not null))
);

-- CRM-owned fields are nullable until the CRM source and field mapping are confirmed.
create table gdj_portal.crm_vacancies (
  crm_vacancy_id text primary key check (length(btrim(crm_vacancy_id)) between 1 and 200),
  crm_company_ref text,
  title text not null,
  source_system text not null check (source_system in ('gdj_crm', 'recoloca')),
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
  replacement_warranty_months integer,
  closure_status_source text,
  closure_status text,
  commercial_approval_source text,
  commercial_approval_state text,
  confirmed_total bigint,
  updated_at timestamptz not null default now(),
  check (salary_value is null or salary_value >= 0),
  check (negotiated_percentage is null or negotiated_percentage between 0 and 100),
  check (replacement_warranty_months is null or replacement_warranty_months >= 0),
  check (confirmed_total is null or confirmed_total >= 0)
);

create table gdj_portal.organization_vacancies (
  organization_id uuid not null references gdj_portal.organizations(organization_id) on delete restrict,
  crm_vacancy_id text not null references gdj_portal.crm_vacancies(crm_vacancy_id) on delete restrict,
  authorized_at timestamptz not null default now(),
  primary key (organization_id, crm_vacancy_id)
);

-- A public/service-role ficha submission has no authenticated actor. This table
-- records commercial approval only when an authorized staff session invokes it.
create table gdj_portal.commercial_submission_approvers (
  auth_user_id uuid primary key references auth.users(id) on delete restrict,
  staff_role text not null check (staff_role in ('rogerio', 'gisele')),
  enabled boolean not null default true
);

create table gdj_portal.commercial_submission_events (
  submission_id uuid primary key references gdj_portal.applications(submission_id) on delete restrict,
  actor_user_id uuid not null references gdj_portal.commercial_submission_approvers(auth_user_id) on delete restrict,
  approved_at timestamptz not null default now(),
  decision text not null default 'aprovada' check (decision = 'aprovada')
);

-- A portal submission is a request to the CRM workflow, not a CRM vacancy write.
-- Commercial and closure fields deliberately do not exist in this table/API.
create table gdj_portal.vacancy_create_requests (
  request_id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references gdj_portal.organizations(organization_id) on delete restrict,
  requested_by uuid not null references auth.users(id) on delete restrict,
  context_kind text not null check (context_kind in ('consultoria', 'empresa_cliente')),
  title text not null check (length(btrim(title)) between 1 and 160),
  description text,
  location text,
  quantity integer not null default 1 check (quantity between 1 and 1000),
  work_arrangement text,
  requirements text,
  idempotency_key uuid not null,
  state text not null default 'aguardando_crm'
    check (state in ('aguardando_crm', 'aceita', 'recusada', 'criada_no_crm')),
  created_at timestamptz not null default now(),
  unique (organization_id, requested_by, idempotency_key),
  check (description is null or length(description) <= 5000),
  check (location is null or length(location) <= 300),
  check (work_arrangement is null or length(work_arrangement) <= 120),
  check (requirements is null or length(requirements) <= 5000)
);

do $$
declare t text;
begin
  foreach t in array array['organizations','organization_memberships','crm_vacancies','organization_vacancies','vacancy_create_requests','commercial_submission_approvers','commercial_submission_events'] loop
    execute format('alter table gdj_portal.%I enable row level security', t);
    execute format('alter table gdj_portal.%I force row level security', t);
    execute format('revoke all on gdj_portal.%I from public, anon, authenticated', t);
  end loop;
end;
$$;

-- No direct client table access: all reads and writes go through the narrow RPCs.
revoke all on gdj_portal.organizations, gdj_portal.organization_memberships,
  gdj_portal.crm_vacancies, gdj_portal.organization_vacancies,
  gdj_portal.vacancy_create_requests, gdj_portal.commercial_submission_approvers,
  gdj_portal.commercial_submission_events from public, anon, authenticated;

create function gdj_portal.private_current_organization(p_context_kind text)
returns uuid
language plpgsql
stable
security definer
set search_path = ''
as $$
declare v_count integer; v_org uuid;
begin
  if auth.uid() is null or p_context_kind not in ('consultoria','empresa_cliente') then
    raise exception 'authenticated context required' using errcode = '42501';
  end if;
  select count(*)::integer, min(m.organization_id::text)::uuid into v_count, v_org
  from gdj_portal.organization_memberships m
  join gdj_portal.organizations o using (organization_id)
  where m.auth_user_id = (select auth.uid()) and m.state = 'ativo'
    and o.active and o.context_kind = p_context_kind
    and m.role in ('administrador','equipe',p_context_kind);
  if v_count <> 1 then
    raise exception 'one active organization membership required' using errcode = '42501';
  end if;
  return v_org;
end;
$$;

create function gdj_portal.record_commercial_ficha_submission(p_submission_id uuid)
returns boolean language plpgsql security definer set search_path = '' as $$
declare v_actor uuid := (select auth.uid());
begin
  if v_actor is null or not exists (
    select 1 from gdj_portal.commercial_submission_approvers a
    where a.auth_user_id = v_actor and a.enabled
  ) then
    raise exception 'commercial submission approval not authorized' using errcode = '42501';
  end if;
  if not exists (select 1 from gdj_portal.applications a where a.submission_id = p_submission_id) then
    raise exception 'submitted ficha not found' using errcode = 'P0002';
  end if;
  insert into gdj_portal.commercial_submission_events (submission_id, actor_user_id)
  values (p_submission_id, v_actor) on conflict (submission_id) do nothing;
  if not exists (select 1 from gdj_portal.commercial_submission_events e
    where e.submission_id = p_submission_id and e.actor_user_id = v_actor and e.decision = 'aprovada') then
    raise exception 'commercial approval conflicts with prior actor' using errcode = '23505';
  end if;
  return true;
end;
$$;

create function public.gdj_portal_registrar_aprovacao_comercial(p_submission_id uuid)
returns boolean language sql security definer set search_path = '' as $$
  select gdj_portal.record_commercial_ficha_submission(p_submission_id);
$$;

create function public.gdj_portal_listar_vagas(p_context_kind text)
returns table (
  crm_vacancy_id text, title text, source_system text, salary_value numeric,
  salary_currency text, negotiated_percentage numeric, closing_deadline timestamptz,
  payment_conditions text, replacement_warranty_state text,
  replacement_warranty_months integer, closure_status text,
  commercial_approval_state text, confirmed_total bigint
)
language sql stable security definer set search_path = ''
as $$
  select v.crm_vacancy_id, v.title, v.source_system, v.salary_value, v.salary_currency,
    v.negotiated_percentage, v.closing_deadline, v.payment_conditions,
    v.replacement_warranty_state, v.replacement_warranty_months,
    v.closure_status, v.commercial_approval_state,
    v.confirmed_total
  from gdj_portal.crm_vacancies v
  join gdj_portal.organization_vacancies ov using (crm_vacancy_id)
  where ov.organization_id = gdj_portal.private_current_organization(p_context_kind)
  order by v.title, v.crm_vacancy_id;
$$;

create function public.gdj_portal_detalhar_vaga(p_context_kind text, p_crm_vacancy_id text)
returns table (
  crm_vacancy_id text, title text, source_system text, salary_value numeric,
  salary_currency text, negotiated_percentage numeric, closing_deadline timestamptz,
  payment_conditions text, replacement_warranty_state text,
  replacement_warranty_months integer, closure_status text,
  commercial_approval_state text, confirmed_total bigint
)
language sql stable security definer set search_path = ''
as $$
  select q.* from public.gdj_portal_listar_vagas(p_context_kind) q
  where q.crm_vacancy_id = p_crm_vacancy_id;
$$;

create function gdj_portal.private_create_vacancy_request(
  p_context_kind text, p_idempotency_key uuid, p_title text, p_description text, p_location text,
  p_quantity integer, p_work_arrangement text, p_requirements text
)
returns uuid language plpgsql security definer set search_path = '' as $$
declare v_org uuid; v_request uuid := gen_random_uuid(); v_existing gdj_portal.vacancy_create_requests%rowtype;
begin
  v_org := gdj_portal.private_current_organization(p_context_kind);
  if p_idempotency_key is null then raise exception 'idempotency key required' using errcode = '22023'; end if;
  insert into gdj_portal.vacancy_create_requests (
    request_id, organization_id, requested_by, context_kind, title,
    description, location, quantity, work_arrangement, requirements, idempotency_key
  ) values (
    v_request, v_org, (select auth.uid()), btrim(p_context_kind), btrim(p_title),
    nullif(btrim(p_description), ''), nullif(btrim(p_location), ''),
    coalesce(p_quantity, 1), nullif(btrim(p_work_arrangement), ''),
    nullif(btrim(p_requirements), ''), p_idempotency_key
  ) on conflict (organization_id, requested_by, idempotency_key) do nothing;
  select * into v_existing from gdj_portal.vacancy_create_requests r
  where r.organization_id = v_org and r.requested_by = (select auth.uid()) and r.idempotency_key = p_idempotency_key;
  if v_existing.title is distinct from btrim(p_title)
     or v_existing.description is distinct from nullif(btrim(p_description), '')
     or v_existing.location is distinct from nullif(btrim(p_location), '')
     or v_existing.quantity is distinct from coalesce(p_quantity, 1)
     or v_existing.work_arrangement is distinct from nullif(btrim(p_work_arrangement), '')
     or v_existing.requirements is distinct from nullif(btrim(p_requirements), '') then
    raise exception 'idempotency key payload conflict' using errcode = '23505';
  end if;
  return v_existing.request_id;
end;
$$;

create function public.gdj_portal_criar_solicitacao_vaga(
  p_context_kind text, p_idempotency_key uuid, p_title text, p_description text default null,
  p_location text default null, p_quantity integer default 1,
  p_work_arrangement text default null, p_requirements text default null
)
returns uuid language sql security definer set search_path = '' as $$
  select gdj_portal.private_create_vacancy_request(
    p_context_kind, p_idempotency_key, p_title, p_description, p_location, p_quantity, p_work_arrangement, p_requirements
  );
$$;

revoke all on function gdj_portal.private_current_organization(text) from public, anon, authenticated;
revoke all on function gdj_portal.private_create_vacancy_request(text,uuid,text,text,text,integer,text,text) from public, anon, authenticated;
revoke all on function gdj_portal.record_commercial_ficha_submission(uuid) from public, anon, authenticated;
revoke all on function public.gdj_portal_listar_vagas(text),
  public.gdj_portal_detalhar_vaga(text,text),
  public.gdj_portal_criar_solicitacao_vaga(text,uuid,text,text,text,integer,text,text),
  public.gdj_portal_registrar_aprovacao_comercial(uuid)
  from public, anon;
grant execute on function public.gdj_portal_listar_vagas(text),
  public.gdj_portal_detalhar_vaga(text,text),
  public.gdj_portal_criar_solicitacao_vaga(text,uuid,text,text,text,integer,text,text),
  public.gdj_portal_registrar_aprovacao_comercial(uuid)
  to authenticated;

commit;
