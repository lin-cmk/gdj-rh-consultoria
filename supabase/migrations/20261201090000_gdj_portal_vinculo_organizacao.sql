-- HML · Vínculo canônico parceiro → organização (rodada 3 da jornada do parceiro).
-- Decisões (Claude, 30/11): organization_id é a única chave de escopo do portal; o
-- parceiro vira uma organização context_kind='consultoria' casada pelo CNPJ da ficha
-- (nunca pelo nome) no aceite do convite; organization_memberships é a fonte de
-- autorização e memberships fica como trilha do convite.
-- Requer: 20261128124951, 20261128200914, 20261128231002 e 20261130200000.
-- SOMENTE HML qyvdrusxxaxfjasmddfe. Nunca aplicar em produção sem aprovação própria.

begin;

do $$
begin
  if to_regclass('gdj_portal.partners') is null
     or to_regclass('gdj_portal.memberships') is null
     or to_regclass('gdj_portal.invitations') is null
     or to_regclass('gdj_portal.organizations') is null
     or to_regclass('gdj_portal.organization_memberships') is null
     or to_regclass('gdj_portal.organization_vacancies') is null
     or to_regclass('gdj_portal.crm_vacancies') is null
     or to_regclass('gdj_portal.partner_vacancy_requests') is null
     or to_regclass('gdj_intake.fichas') is null
     or to_regclass('public.vagas') is null then
    raise exception 'pré-condição ausente: aplique as migrations do portal HML (inclusive 20261130200000)'
      using errcode = '55000';
  end if;
end;
$$;

-- 1. CNPJ: só dígitos, 14 posições e dígitos verificadores válidos; senão null.
create or replace function gdj_portal.private_cnpj_valido(p_cnpj text)
returns text
language plpgsql
immutable
set search_path = ''
as $$
declare
  d text := regexp_replace(coalesce(p_cnpj, ''), '[^0-9]', '', 'g');
  p1 integer[] := array[5,4,3,2,9,8,7,6,5,4,3,2];
  p2 integer[] := array[6,5,4,3,2,9,8,7,6,5,4,3,2];
  s integer; dv integer; i integer;
begin
  if length(d) <> 14 or d ~ '^(.)\1{13}$' then return null; end if;
  s := 0; for i in 1..12 loop s := s + substr(d, i, 1)::integer * p1[i]; end loop;
  dv := case when s % 11 < 2 then 0 else 11 - s % 11 end;
  if dv <> substr(d, 13, 1)::integer then return null; end if;
  s := 0; for i in 1..13 loop s := s + substr(d, i, 1)::integer * p2[i]; end loop;
  dv := case when s % 11 < 2 then 0 else 11 - s % 11 end;
  if dv <> substr(d, 14, 1)::integer then return null; end if;
  return d;
end;
$$;

-- 2. Organização da consultoria a partir da ficha (upsert por CNPJ). Uso interno.
create or replace function gdj_portal.private_org_da_ficha(p_submission_id uuid)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare v_cnpj text; v_nome text; v_org uuid;
begin
  select gdj_portal.private_cnpj_valido(f.cnpj),
         coalesce(nullif(btrim(f.empresa->>'campo_2'), ''), nullif(btrim(f.empresa->>'campo_1'), ''), 'Consultoria')
    into v_cnpj, v_nome
  from gdj_intake.fichas f where f.id = p_submission_id;
  if v_cnpj is null then
    raise exception 'ficha sem CNPJ válido: a equipe precisa corrigir antes do acesso' using errcode = '23514';
  end if;
  insert into gdj_portal.organizations (context_kind, crm_organization_ref, display_label)
  values ('consultoria', v_cnpj, v_nome)
  on conflict (context_kind, crm_organization_ref) do nothing;
  select o.organization_id into v_org from gdj_portal.organizations o
  where o.context_kind = 'consultoria' and o.crm_organization_ref = v_cnpj;
  return v_org;
end;
$$;

-- 3. Colunas novas.
alter table gdj_portal.partners
  add column if not exists organization_id uuid references gdj_portal.organizations(organization_id) on delete restrict,
  add column if not exists proposal_ref text check (proposal_ref is null or length(proposal_ref) <= 500);
create unique index if not exists partners_organization_id_key
  on gdj_portal.partners (organization_id) where organization_id is not null;

alter table gdj_portal.partner_vacancy_requests
  add column if not exists organization_id uuid references gdj_portal.organizations(organization_id) on delete restrict,
  add column if not exists perfil_sha256 text check (perfil_sha256 is null or perfil_sha256 ~ '^[0-9a-f]{64}$');

-- 4. Auditoria administrativa (inativar, reativar, proposta).
create table if not exists gdj_portal.partner_admin_events (
  event_id uuid primary key default gen_random_uuid(),
  partner_id uuid not null references gdj_portal.partners(partner_id) on delete restrict,
  actor_user_id uuid not null references auth.users(id) on delete restrict,
  event_type text not null check (event_type in ('inativado', 'reativado', 'proposta_definida')),
  previous_state text,
  new_state text,
  reason text check (reason is null or length(reason) <= 1000),
  metadata jsonb not null default '{}'::jsonb,
  occurred_at timestamptz not null default now()
);
alter table gdj_portal.partner_admin_events enable row level security;
alter table gdj_portal.partner_admin_events force row level security;
revoke all on gdj_portal.partner_admin_events from public, anon, authenticated;

-- 5. Trilha imutável de entrega de convite (gravada pelo fluxo de servidor).
create table if not exists gdj_portal.invitation_delivery_events (
  event_id uuid primary key default gen_random_uuid(),
  invitation_id uuid not null references gdj_portal.invitations(invitation_id) on delete restrict,
  event text not null check (event in ('preparado', 'aceito_pelo_provedor', 'entregue', 'devolvido', 'incerto', 'reconciliado')),
  actor_user_id uuid references auth.users(id) on delete restrict,
  provider_receipt jsonb,
  occurred_at timestamptz not null default now()
);
alter table gdj_portal.invitation_delivery_events enable row level security;
alter table gdj_portal.invitation_delivery_events force row level security;
revoke all on gdj_portal.invitation_delivery_events from public, anon, authenticated;
create or replace function gdj_portal.private_bloquear_alteracao()
returns trigger language plpgsql set search_path = '' as $$
begin
  raise exception 'tabela somente de inclusão' using errcode = '42501';
end;
$$;
drop trigger if exists invitation_delivery_events_append_only on gdj_portal.invitation_delivery_events;
create trigger invitation_delivery_events_append_only
before update or delete on gdj_portal.invitation_delivery_events
for each row execute function gdj_portal.private_bloquear_alteracao();

-- 6. Perfil canônico e hash (mesmas regras do gdj_portal_solicitar_vaga atual).
create or replace function gdj_portal.private_perfil_canonico(p jsonb)
returns jsonb
language plpgsql
immutable
set search_path = ''
as $$
begin
  if p is null or jsonb_typeof(p) <> 'object' then
    raise exception 'perfil da vaga inválido' using errcode = '22023';
  end if;
  if exists (select 1 from jsonb_object_keys(p) k where k not in (
      'cargo','quantidade','local_trabalho','modelo_trabalho','salario_beneficios','jornada',
      'requisitos_obrigatorios','requisitos_desejaveis','etapas_prazo','responsavel_operacional','observacoes')) then
    raise exception 'campo não permitido no perfil' using errcode = '22023';
  end if;
  if nullif(btrim(p->>'cargo'), '') is null then
    raise exception 'Informe o cargo.' using errcode = '22023';
  end if;
  if nullif(btrim(p->>'requisitos_obrigatorios'), '') is null then
    raise exception 'Informe os requisitos obrigatórios.' using errcode = '22023';
  end if;
  if coalesce(p->>'quantidade', '') !~ '^[0-9]{1,4}$' then
    raise exception 'Quantidade de vagas inválida.' using errcode = '22023';
  end if;
  return jsonb_build_object(
    'cargo', btrim(p->>'cargo'),
    'quantidade', (p->>'quantidade')::integer,
    'local_trabalho', nullif(btrim(p->>'local_trabalho'), ''),
    'modelo_trabalho', nullif(btrim(p->>'modelo_trabalho'), ''),
    'salario_beneficios', nullif(btrim(p->>'salario_beneficios'), ''),
    'jornada', nullif(btrim(p->>'jornada'), ''),
    'requisitos_obrigatorios', btrim(p->>'requisitos_obrigatorios'),
    'requisitos_desejaveis', nullif(btrim(p->>'requisitos_desejaveis'), ''),
    'etapas_prazo', nullif(btrim(p->>'etapas_prazo'), ''),
    'responsavel_operacional', nullif(btrim(p->>'responsavel_operacional'), ''),
    'observacoes', nullif(btrim(p->>'observacoes'), ''));
end;
$$;

create or replace function gdj_portal.private_perfil_hash(p_canonico jsonb)
returns text language sql immutable set search_path = '' as $$
  select encode(pg_catalog.sha256(convert_to(p_canonico::text, 'UTF8')), 'hex');
$$;

-- 7. Backfill: parceiros ativos ganham organização pelo CNPJ; os sem CNPJ válido ficam de fora
--    (o relatório abaixo lista quem ficou sem vínculo).
do $$
declare r record; v_org uuid; v_skipped integer := 0;
begin
  for r in
    select distinct p.partner_id, p.submission_id
    from gdj_portal.partners p
    join gdj_portal.memberships m on m.partner_id = p.partner_id and m.state = 'ativo'
    where p.organization_id is null
  loop
    if gdj_portal.private_cnpj_valido((select f.cnpj from gdj_intake.fichas f where f.id = r.submission_id)) is null then
      v_skipped := v_skipped + 1;
      raise notice 'parceiro % sem CNPJ válido: não vinculado', r.partner_id;
      continue;
    end if;
    v_org := gdj_portal.private_org_da_ficha(r.submission_id);
    update gdj_portal.partners set organization_id = v_org where partner_id = r.partner_id;
    insert into gdj_portal.organization_memberships (organization_id, auth_user_id, role, state)
    select v_org, m.auth_user_id, 'consultoria', 'ativo'
    from gdj_portal.memberships m where m.partner_id = r.partner_id and m.state = 'ativo'
    on conflict (organization_id, auth_user_id) do update set state = 'ativo', revoked_at = null;
  end loop;
  raise notice 'backfill concluído; % parceiro(s) sem CNPJ válido', v_skipped;
end;
$$;

update gdj_portal.partner_vacancy_requests r
   set organization_id = p.organization_id
  from gdj_portal.partners p
 where p.partner_id = r.partner_id and r.organization_id is null and p.organization_id is not null;

update gdj_portal.partner_vacancy_requests r
   set perfil_sha256 = gdj_portal.private_perfil_hash(gdj_portal.private_perfil_canonico(jsonb_strip_nulls(jsonb_build_object(
     'cargo', r.cargo, 'quantidade', r.quantidade::text, 'local_trabalho', r.local_trabalho,
     'modelo_trabalho', r.modelo_trabalho, 'salario_beneficios', r.salario_beneficios, 'jornada', r.jornada,
     'requisitos_obrigatorios', r.requisitos_obrigatorios, 'requisitos_desejaveis', r.requisitos_desejaveis,
     'etapas_prazo', r.etapas_prazo, 'responsavel_operacional', r.responsavel_operacional,
     'observacoes', r.observacoes))))
 where r.perfil_sha256 is null;

-- Pedidos de parceiros sem organização (sem CNPJ) continuam legíveis pela equipe, mas
-- nenhum pedido NOVO nasce sem organização (a RPC exige escopo da sessão).

-- 8. Aceite do convite: definição atual + vínculo da organização na mesma transação.
create or replace function gdj_portal.accept_invitation(p_invitation_id uuid)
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
  v_partner_org uuid;
  v_org uuid;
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

  -- Replay do mesmo aceite: devolve o mesmo parceiro e garante o vínculo da organização.
  if v_invitation.state = 'aceito' and v_invitation.accepted_by = v_user then
    select m.partner_id into v_partner from gdj_portal.memberships m
    where m.invitation_id = v_invitation.invitation_id and m.auth_user_id = v_user and m.state = 'ativo';
    if v_partner is not null then
      select p.organization_id into v_partner_org from gdj_portal.partners p where p.partner_id = v_partner for update;
      v_org := coalesce(v_partner_org, gdj_portal.private_org_da_ficha(v_invitation.submission_id));
      update gdj_portal.partners set organization_id = v_org where partner_id = v_partner and organization_id is null;
      insert into gdj_portal.organization_memberships (organization_id, auth_user_id, role, state)
      values (v_org, v_user, 'consultoria', 'ativo')
      on conflict (organization_id, auth_user_id) do nothing;
      return v_partner;
    end if;
  end if;

  if v_invitation.state <> 'enviado' then
    raise exception 'invitation not delivered' using errcode = '42501';
  end if;
  select p.partner_id, p.organization_id into v_partner, v_partner_org from gdj_portal.partners p
  where p.submission_id = v_invitation.submission_id and p.state = 'pendente' for update;
  if v_partner is null then raise exception 'approved partner unavailable' using errcode = '23514'; end if;

  v_org := gdj_portal.private_org_da_ficha(v_invitation.submission_id);  -- 23514 sem CNPJ válido
  if v_partner_org is not null and v_partner_org <> v_org then
    raise exception 'parceiro já vinculado a outra organização' using errcode = '23505';
  end if;
  if exists (select 1 from gdj_portal.partners p where p.organization_id = v_org and p.partner_id <> v_partner) then
    raise exception 'CNPJ já vinculado a outro parceiro' using errcode = '23505';
  end if;

  insert into gdj_portal.memberships (partner_id, auth_user_id, invitation_id)
  values (v_partner, v_user, v_invitation.invitation_id)
  on conflict (partner_id, auth_user_id) do nothing;
  update gdj_portal.invitations set state = 'aceito', accepted_by = v_user, accepted_at = now()
  where invitation_id = v_invitation.invitation_id and state = 'enviado';
  if not found then raise exception 'invitation acceptance conflict' using errcode = '23514'; end if;
  update gdj_portal.partners set state = 'ativo', activated_at = now(), organization_id = v_org
  where partner_id = v_partner;
  insert into gdj_portal.organization_memberships (organization_id, auth_user_id, role, state)
  values (v_org, v_user, 'consultoria', 'ativo')
  on conflict (organization_id, auth_user_id) do update set state = 'ativo', revoked_at = null;
  update gdj_portal.applications set state = 'ativa', updated_at = now()
  where submission_id = v_invitation.submission_id;
  return v_partner;
end;
$$;

-- 9. Revogação técnica (service_role): também revoga o vínculo na organização.
create or replace function gdj_portal.revoke_membership(p_partner_id uuid, p_auth_user_id uuid)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare v_submission_id uuid; v_org uuid;
begin
  update gdj_portal.memberships set state = 'revogado', revoked_at = now()
  where partner_id = p_partner_id and auth_user_id = p_auth_user_id and state = 'ativo';
  if not found then return false; end if;
  select p.organization_id into v_org from gdj_portal.partners p where p.partner_id = p_partner_id;
  update gdj_portal.organization_memberships set state = 'revogado', revoked_at = now()
  where organization_id = v_org and auth_user_id = p_auth_user_id and state = 'ativo';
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

-- 10. Pedidos de vaga: escopo pela organização da sessão + hash do perfil.
create or replace function public.gdj_portal_solicitar_vaga(p_idempotency_key uuid, p_perfil jsonb)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user uuid := auth.uid();
  v_org uuid;
  v_partner uuid;
  v_p jsonb;
  v_hash text;
  v_id uuid;
  v_existing text;
begin
  v_org := gdj_portal.private_current_organization('consultoria');  -- 42501 sem vínculo único ativo
  select p.partner_id into v_partner from gdj_portal.partners p
  where p.organization_id = v_org and p.state = 'ativo';
  if v_partner is null then raise exception 'parceiro ativo não encontrado' using errcode = '42501'; end if;
  if p_idempotency_key is null then raise exception 'perfil da vaga inválido' using errcode = '22023'; end if;
  v_p := gdj_portal.private_perfil_canonico(p_perfil);
  v_hash := gdj_portal.private_perfil_hash(v_p);

  insert into gdj_portal.partner_vacancy_requests (
    partner_id, organization_id, requested_by, idempotency_key, perfil_sha256,
    cargo, quantidade, local_trabalho, modelo_trabalho, salario_beneficios, jornada,
    requisitos_obrigatorios, requisitos_desejaveis, etapas_prazo, responsavel_operacional, observacoes
  ) values (
    v_partner, v_org, v_user, p_idempotency_key, v_hash,
    v_p->>'cargo', (v_p->>'quantidade')::integer, v_p->>'local_trabalho', v_p->>'modelo_trabalho',
    v_p->>'salario_beneficios', v_p->>'jornada', v_p->>'requisitos_obrigatorios',
    v_p->>'requisitos_desejaveis', v_p->>'etapas_prazo', v_p->>'responsavel_operacional', v_p->>'observacoes'
  )
  on conflict (partner_id, requested_by, idempotency_key) do nothing
  returning request_id into v_id;
  if v_id is not null then return v_id; end if;

  select r.request_id, r.perfil_sha256 into v_id, v_existing
  from gdj_portal.partner_vacancy_requests r
  where r.partner_id = v_partner and r.requested_by = v_user and r.idempotency_key = p_idempotency_key;
  if v_existing is distinct from v_hash then
    raise exception 'chave de idempotência reutilizada com outro perfil' using errcode = '23505';
  end if;
  return v_id;
end;
$$;

create or replace function public.gdj_portal_minhas_solicitacoes()
returns table (request_id uuid, cargo text, quantidade integer, state text, created_at timestamptz)
language sql
stable
security definer
set search_path = ''
as $$
  select r.request_id, r.cargo, r.quantidade, r.state, r.created_at
  from gdj_portal.partner_vacancy_requests r
  where r.organization_id = gdj_portal.private_current_organization('consultoria')
  order by r.created_at desc;
$$;

-- 11. Decisão da equipe: cria a vaga no CRM e libera na organização na mesma transação.
create or replace function public.gdj_portal_decidir_solicitacao(p_request_id uuid, p_decisao text, p_nota text default null)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  r gdj_portal.partner_vacancy_requests%rowtype;
  v_vaga uuid;
  v_consultoria text;
  v_desc text;
begin
  if not gdj_portal.private_is_team() then
    raise exception 'staff portal access not authorized' using errcode = '42501';
  end if;
  if p_decisao is null or p_decisao not in ('criar_no_crm', 'recusar') then
    raise exception 'decisão inválida' using errcode = '22023';
  end if;
  select * into r from gdj_portal.partner_vacancy_requests where request_id = p_request_id for update;
  if not found then
    raise exception 'pedido não encontrado' using errcode = 'P0002';
  end if;
  if r.state <> 'aguardando_crm' then
    raise exception 'pedido já decidido' using errcode = '23514';
  end if;

  if p_decisao = 'recusar' then
    update gdj_portal.partner_vacancy_requests
       set state = 'recusada', decided_by = (select auth.uid()), decided_at = now(),
           decision_note = nullif(btrim(p_nota), '')
     where request_id = p_request_id;
    return null;
  end if;

  if r.organization_id is null then
    raise exception 'pedido sem organização: corrija o CNPJ da ficha antes de criar a vaga' using errcode = '23514';
  end if;

  select coalesce(f.empresa->>'campo_2', f.empresa->>'campo_1') into v_consultoria
  from gdj_portal.partners p left join gdj_intake.fichas f on f.id = p.submission_id
  where p.partner_id = r.partner_id;

  v_desc := concat_ws(E'\n',
    'Requisitos obrigatórios: ' || r.requisitos_obrigatorios,
    'Requisitos desejáveis: ' || r.requisitos_desejaveis,
    'Local de trabalho: ' || r.local_trabalho,
    'Modelo de trabalho: ' || r.modelo_trabalho,
    'Salário e benefícios: ' || r.salario_beneficios,
    'Jornada / escala: ' || r.jornada,
    'Etapas e prazo de seleção: ' || r.etapas_prazo,
    'Observações: ' || r.observacoes,
    'Origem: portal do parceiro (pedido ' || left(r.request_id::text, 8) || ')');

  -- public.vagas.id não tem default (o CRM gera o id no cliente).
  insert into public.vagas (id, titulo, empresa, responsavel, qtd_vagas, descricao, status)
  values (gen_random_uuid(), r.cargo, v_consultoria, r.responsavel_operacional, r.quantidade, v_desc, 'aberta')
  returning id into v_vaga;

  -- O gatilho de projeção (20261128231002) já cria a linha em crm_vacancies; o insert
  -- abaixo só garante a linha se o gatilho estiver desligado.
  insert into gdj_portal.crm_vacancies (crm_vacancy_id, title, source_system, closure_status_source, closure_status)
  values (v_vaga::text, r.cargo, 'gdj_crm', 'vagas.status', 'aberta')
  on conflict (crm_vacancy_id) do nothing;
  insert into gdj_portal.organization_vacancies (organization_id, crm_vacancy_id)
  values (r.organization_id, v_vaga::text)
  on conflict do nothing;

  -- Transição: a tela HML atual ainda lê partner_vacancies; sai quando a tela usar /api/portal/vagas.
  insert into gdj_portal.partner_vacancies (partner_id, vacancy_id, title, state)
  values (r.partner_id, v_vaga, r.cargo, 'aberta');

  update gdj_portal.partner_vacancy_requests
     set state = 'criada_no_crm', crm_vaga_id = v_vaga, decided_by = (select auth.uid()),
         decided_at = now(), decision_note = nullif(btrim(p_nota), '')
   where request_id = p_request_id;
  return v_vaga;
end;
$$;

-- 12. Tela "Parceiros" do CRM (equipe).
create or replace function gdj_portal.private_is_management_staff()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select (select auth.uid()) is not null and (
    exists (select 1 from gdj_portal.approvers a
            where a.user_id = (select auth.uid()) and a.enabled and a.role = 'gisele_approver')
    or exists (select 1 from gdj_portal.commercial_submission_approvers c
               where c.auth_user_id = (select auth.uid()) and c.enabled));
$$;

create or replace function public.gdj_portal_equipe_listar_parceiros(p_busca text default null, p_estado text default null)
returns table (
  partner_id uuid, submission_id uuid, organization_id uuid, nome text, cnpj text,
  partner_state text, application_state text, contract_state text, approval_state text,
  invitation_state text, acesso text, proposal_ref text, profile_count integer
)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare v_busca text := nullif(btrim(p_busca), '');
begin
  if not gdj_portal.private_is_management_staff() then
    raise exception 'staff access required' using errcode = '42501';
  end if;
  if p_estado is not null and p_estado not in ('todos', 'ativo', 'inativo', 'pendente', 'sem_organizacao') then
    raise exception 'estado inválido' using errcode = '22023';
  end if;
  return query
  with li as (
    select distinct on (i.submission_id) i.submission_id, i.state
    from gdj_portal.invitations i
    order by i.submission_id, i.generation desc, i.created_at desc
  ), acesso as (
    select om.organization_id,
           case when bool_or(om.state = 'ativo') then 'ativo' else 'inativo' end as estado
    from gdj_portal.organization_memberships om group by om.organization_id
  )
  select p.partner_id, p.submission_id, p.organization_id,
         coalesce(nullif(btrim(f.empresa->>'campo_2'), ''), nullif(btrim(f.empresa->>'campo_1'), ''),
                  'Parceiro ' || left(p.partner_id::text, 8)),
         f.cnpj, p.state, a.state, coalesce(c.state, 'pendente'), coalesce(ae.decision, 'pendente'),
         coalesce(li.state, 'nao_emitido'),
         case when p.organization_id is null then 'sem_organizacao' else coalesce(ac.estado, 'inativo') end,
         p.proposal_ref, jsonb_array_length(f.perfis)
  from gdj_portal.partners p
  join gdj_portal.applications a on a.submission_id = p.submission_id
  join gdj_intake.fichas f on f.id = p.submission_id
  left join gdj_portal.contracts c on c.submission_id = p.submission_id
  left join gdj_portal.approval_events ae on ae.submission_id = p.submission_id
  left join li on li.submission_id = p.submission_id
  left join acesso ac on ac.organization_id = p.organization_id
  where (v_busca is null
         or p.submission_id::text ilike '%' || v_busca || '%'
         or f.cnpj ilike '%' || regexp_replace(v_busca, '[^0-9]', '', 'g') || '%' and regexp_replace(v_busca, '[^0-9]', '', 'g') <> ''
         or coalesce(f.empresa->>'campo_2', '') ilike '%' || v_busca || '%'
         or coalesce(f.empresa->>'campo_1', '') ilike '%' || v_busca || '%')
    and (p_estado is null or p_estado = 'todos'
         or (p_estado = 'ativo' and p.state = 'ativo')
         or (p_estado = 'inativo' and p.state = 'revogado')
         or (p_estado = 'pendente' and p.state = 'pendente')
         or (p_estado = 'sem_organizacao' and p.organization_id is null))
  order by 4, p.submission_id;
end;
$$;

create or replace function public.gdj_portal_equipe_historico(p_partner_id uuid)
returns table (event_key text, transicao text, estado text, actor_user_id uuid, ocorrido_em timestamptz, detalhes jsonb)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if not gdj_portal.private_is_management_staff() then
    raise exception 'staff access required' using errcode = '42501';
  end if;
  if not exists (select 1 from gdj_portal.partners p where p.partner_id = p_partner_id) then
    raise exception 'parceiro não encontrado' using errcode = 'P0002';
  end if;
  return query
  select e.event_key, e.transicao, e.estado, e.actor_user_id, e.ocorrido_em, e.detalhes from (
    select 'ficha:' || f.id::text as event_key, 'ficha_recebida'::text as transicao, f.status_parceria as estado,
           null::uuid as actor_user_id, f.recebida_em as ocorrido_em, '{}'::jsonb as detalhes
    from gdj_portal.partners p join gdj_intake.fichas f on f.id = p.submission_id
    where p.partner_id = p_partner_id
    union all
    select 'contrato:' || c.contract_id::text, 'assinatura_verificada', c.state, null::uuid, c.verified_at,
           jsonb_build_object('signed_at', c.signed_at)
    from gdj_portal.partners p join gdj_portal.contracts c on c.submission_id = p.submission_id
    where p.partner_id = p_partner_id
    union all
    select 'aprovacao:' || ae.approval_id::text, 'decisao_inscricao', ae.decision, ae.actor_user_id, ae.decided_at,
           jsonb_build_object('note', ae.note)
    from gdj_portal.partners p join gdj_portal.approval_events ae on ae.submission_id = p.submission_id
    where p.partner_id = p_partner_id
    union all
    select 'convite:' || i.invitation_id::text, 'convite', i.state, i.accepted_by,
           coalesce(i.accepted_at, i.delivered_at, i.created_at),
           jsonb_build_object('geracao', i.generation)
    from gdj_portal.partners p join gdj_portal.invitations i on i.submission_id = p.submission_id
    where p.partner_id = p_partner_id
    union all
    select 'entrega:' || d.event_id::text, 'entrega_convite', d.event, d.actor_user_id, d.occurred_at, '{}'::jsonb
    from gdj_portal.partners p
    join gdj_portal.invitations i on i.submission_id = p.submission_id
    join gdj_portal.invitation_delivery_events d on d.invitation_id = i.invitation_id
    where p.partner_id = p_partner_id
    union all
    select 'admin:' || x.event_id::text, x.event_type, x.new_state, x.actor_user_id, x.occurred_at,
           jsonb_build_object('motivo', x.reason) || x.metadata
    from gdj_portal.partner_admin_events x where x.partner_id = p_partner_id
  ) e
  order by e.ocorrido_em, e.event_key;
end;
$$;

create or replace function public.gdj_portal_equipe_detalhar_parceiro(p_partner_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare v jsonb;
begin
  if not gdj_portal.private_is_management_staff() then
    raise exception 'staff access required' using errcode = '42501';
  end if;
  select jsonb_build_object(
    'parceiro', jsonb_build_object('partner_id', p.partner_id, 'submission_id', p.submission_id,
      'organization_id', p.organization_id, 'state', p.state, 'activated_at', p.activated_at,
      'revoked_at', p.revoked_at, 'proposal_ref', p.proposal_ref, 'application_state', a.state),
    'ficha', jsonb_build_object('cnpj', f.cnpj, 'empresa', f.empresa, 'perfis', f.perfis,
      'recebida_em', f.recebida_em, 'status_parceria', f.status_parceria),
    'acessos', coalesce((select jsonb_agg(jsonb_build_object('auth_user_id', om.auth_user_id,
      'state', om.state, 'created_at', om.created_at, 'revoked_at', om.revoked_at) order by om.created_at)
      from gdj_portal.organization_memberships om where om.organization_id = p.organization_id), '[]'::jsonb),
    'vagas', coalesce((select jsonb_agg(jsonb_build_object('crm_vacancy_id', cv.crm_vacancy_id,
      'title', cv.title, 'closure_status', cv.closure_status, 'confirmed_total', cv.confirmed_total) order by cv.title)
      from gdj_portal.organization_vacancies ov join gdj_portal.crm_vacancies cv using (crm_vacancy_id)
      where ov.organization_id = p.organization_id), '[]'::jsonb),
    'pedidos', coalesce((select jsonb_agg(jsonb_build_object('request_id', r.request_id, 'cargo', r.cargo,
      'quantidade', r.quantidade, 'state', r.state, 'crm_vaga_id', r.crm_vaga_id, 'created_at', r.created_at)
      order by r.created_at desc) from gdj_portal.partner_vacancy_requests r where r.partner_id = p.partner_id), '[]'::jsonb),
    'historico', coalesce((select jsonb_agg(to_jsonb(h) order by h.ocorrido_em)
      from public.gdj_portal_equipe_historico(p.partner_id) h), '[]'::jsonb)
  ) into v
  from gdj_portal.partners p
  join gdj_portal.applications a on a.submission_id = p.submission_id
  join gdj_intake.fichas f on f.id = p.submission_id
  where p.partner_id = p_partner_id;
  if v is null then raise exception 'parceiro não encontrado' using errcode = 'P0002'; end if;
  return v;
end;
$$;

create or replace function public.gdj_portal_equipe_inativar_parceiro(p_partner_id uuid, p_motivo text)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare v_state text; v_org uuid; v_sub uuid; v_event uuid;
begin
  if not gdj_portal.private_is_management_staff() then
    raise exception 'staff access required' using errcode = '42501';
  end if;
  if nullif(btrim(p_motivo), '') is null or length(p_motivo) > 1000 then
    raise exception 'motivo obrigatório' using errcode = '22023';
  end if;
  select p.state, p.organization_id, p.submission_id into v_state, v_org, v_sub
  from gdj_portal.partners p where p.partner_id = p_partner_id for update;
  if not found then raise exception 'parceiro não encontrado' using errcode = 'P0002'; end if;
  if v_state = 'revogado' then
    select x.event_id into v_event from gdj_portal.partner_admin_events x
    where x.partner_id = p_partner_id and x.event_type = 'inativado' order by x.occurred_at desc limit 1;
    return v_event;
  end if;
  if v_state <> 'ativo' then raise exception 'transição inválida' using errcode = '23514'; end if;
  update gdj_portal.memberships set state = 'revogado', revoked_at = now()
  where partner_id = p_partner_id and state = 'ativo';
  update gdj_portal.organization_memberships set state = 'revogado', revoked_at = now()
  where organization_id = v_org and state = 'ativo';
  update gdj_portal.partners set state = 'revogado', revoked_at = now() where partner_id = p_partner_id;
  update gdj_portal.applications set state = 'revogada', updated_at = now() where submission_id = v_sub;
  insert into gdj_portal.partner_admin_events (partner_id, actor_user_id, event_type, previous_state, new_state, reason)
  values (p_partner_id, (select auth.uid()), 'inativado', 'ativo', 'revogado', btrim(p_motivo))
  returning event_id into v_event;
  return v_event;
end;
$$;

create or replace function public.gdj_portal_equipe_reativar_parceiro(p_partner_id uuid, p_motivo text)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare v_state text; v_org uuid; v_sub uuid; v_event uuid; v_count integer;
begin
  if not gdj_portal.private_is_management_staff() then
    raise exception 'staff access required' using errcode = '42501';
  end if;
  if nullif(btrim(p_motivo), '') is null or length(p_motivo) > 1000 then
    raise exception 'motivo obrigatório' using errcode = '22023';
  end if;
  select p.state, p.organization_id, p.submission_id into v_state, v_org, v_sub
  from gdj_portal.partners p where p.partner_id = p_partner_id for update;
  if not found then raise exception 'parceiro não encontrado' using errcode = 'P0002'; end if;
  if v_state = 'ativo' then
    select x.event_id into v_event from gdj_portal.partner_admin_events x
    where x.partner_id = p_partner_id and x.event_type = 'reativado' order by x.occurred_at desc limit 1;
    return v_event;
  end if;
  if v_state <> 'revogado' or v_org is null
     or not exists (select 1 from gdj_portal.approval_events e where e.submission_id = v_sub and e.decision = 'aprovada')
     or not exists (select 1 from gdj_portal.contracts c where c.submission_id = v_sub and c.state = 'assinado') then
    raise exception 'reativação exige organização, aprovação e contrato assinado' using errcode = '23514';
  end if;
  -- Só reativa quem aceitou convite antes (trilha em memberships).
  update gdj_portal.memberships m set state = 'ativo', revoked_at = null
  from gdj_portal.invitations i
  where m.partner_id = p_partner_id and m.state = 'revogado'
    and i.invitation_id = m.invitation_id and i.state = 'aceito' and i.accepted_by = m.auth_user_id;
  get diagnostics v_count = row_count;
  if v_count = 0 then raise exception 'nenhum aceite anterior para reativar' using errcode = '23514'; end if;
  update gdj_portal.organization_memberships om set state = 'ativo', revoked_at = null
  where om.organization_id = v_org and om.state = 'revogado'
    and exists (select 1 from gdj_portal.memberships m
                where m.partner_id = p_partner_id and m.auth_user_id = om.auth_user_id and m.state = 'ativo');
  update gdj_portal.partners set state = 'ativo', revoked_at = null where partner_id = p_partner_id;
  update gdj_portal.applications set state = 'ativa', updated_at = now() where submission_id = v_sub;
  insert into gdj_portal.partner_admin_events (partner_id, actor_user_id, event_type, previous_state, new_state, reason)
  values (p_partner_id, (select auth.uid()), 'reativado', 'revogado', 'ativo', btrim(p_motivo))
  returning event_id into v_event;
  return v_event;
end;
$$;

create or replace function public.gdj_portal_equipe_definir_proposta(p_partner_id uuid, p_ref text)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare v_ref text := nullif(btrim(p_ref), ''); v_old text; v_event uuid;
begin
  if not gdj_portal.private_is_management_staff() then
    raise exception 'staff access required' using errcode = '42501';
  end if;
  if v_ref is not null and length(v_ref) > 500 then
    raise exception 'referência excede 500 caracteres' using errcode = '22023';
  end if;
  select p.proposal_ref into v_old from gdj_portal.partners p where p.partner_id = p_partner_id for update;
  if not found then raise exception 'parceiro não encontrado' using errcode = 'P0002'; end if;
  update gdj_portal.partners set proposal_ref = v_ref where partner_id = p_partner_id;
  insert into gdj_portal.partner_admin_events (partner_id, actor_user_id, event_type, previous_state, new_state, metadata)
  values (p_partner_id, (select auth.uid()), 'proposta_definida', v_old, v_ref, jsonb_build_object('proposal_ref', v_ref))
  returning event_id into v_event;
  return v_event;
end;
$$;

-- 13. Permissões.
revoke all on function gdj_portal.private_cnpj_valido(text), gdj_portal.private_org_da_ficha(uuid),
  gdj_portal.private_perfil_canonico(jsonb), gdj_portal.private_perfil_hash(jsonb),
  gdj_portal.private_is_management_staff(), gdj_portal.private_bloquear_alteracao()
  from public, anon, authenticated;
revoke all on function gdj_portal.revoke_membership(uuid, uuid) from public, anon, authenticated;
grant execute on function gdj_portal.revoke_membership(uuid, uuid) to service_role;
revoke all on function gdj_portal.accept_invitation(uuid) from public, anon;
grant execute on function gdj_portal.accept_invitation(uuid) to authenticated;
revoke all on function public.gdj_portal_solicitar_vaga(uuid, jsonb), public.gdj_portal_minhas_solicitacoes(),
  public.gdj_portal_decidir_solicitacao(uuid, text, text),
  public.gdj_portal_equipe_listar_parceiros(text, text), public.gdj_portal_equipe_historico(uuid),
  public.gdj_portal_equipe_detalhar_parceiro(uuid), public.gdj_portal_equipe_inativar_parceiro(uuid, text),
  public.gdj_portal_equipe_reativar_parceiro(uuid, text), public.gdj_portal_equipe_definir_proposta(uuid, text)
  from public, anon;
grant execute on function public.gdj_portal_solicitar_vaga(uuid, jsonb), public.gdj_portal_minhas_solicitacoes(),
  public.gdj_portal_decidir_solicitacao(uuid, text, text),
  public.gdj_portal_equipe_listar_parceiros(text, text), public.gdj_portal_equipe_historico(uuid),
  public.gdj_portal_equipe_detalhar_parceiro(uuid), public.gdj_portal_equipe_inativar_parceiro(uuid, text),
  public.gdj_portal_equipe_reativar_parceiro(uuid, text), public.gdj_portal_equipe_definir_proposta(uuid, text)
  to authenticated;

commit;
