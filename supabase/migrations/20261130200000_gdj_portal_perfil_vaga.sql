-- P04+ · Perfil da vaga no painel do parceiro (HML).
-- O parceiro preenche o mesmo "Perfil da vaga" da ficha de parceria. O pedido fica
-- "aguardando_crm" até a equipe GDJ (aprovador) criar a vaga no CRM (public.vagas)
-- ou recusar. Escopo do parceiro vem sempre da sessão (auth.uid()), nunca do cliente.
-- Requer 20261128124951_portal_partner_access_hml.sql.

begin;

create table gdj_portal.partner_vacancy_requests (
  request_id uuid primary key default gen_random_uuid(),
  partner_id uuid not null references gdj_portal.partners(partner_id) on delete restrict,
  requested_by uuid not null references auth.users(id) on delete restrict,
  idempotency_key uuid not null,
  cargo text not null check (length(btrim(cargo)) between 1 and 160),
  quantidade integer not null check (quantidade between 1 and 1000),
  local_trabalho text check (length(local_trabalho) <= 300),
  modelo_trabalho text check (modelo_trabalho in ('Presencial', 'Híbrido', 'Remoto')),
  salario_beneficios text check (length(salario_beneficios) <= 1000),
  jornada text check (length(jornada) <= 300),
  requisitos_obrigatorios text not null check (length(btrim(requisitos_obrigatorios)) between 1 and 3000),
  requisitos_desejaveis text check (length(requisitos_desejaveis) <= 3000),
  etapas_prazo text check (length(etapas_prazo) <= 1000),
  responsavel_operacional text check (length(responsavel_operacional) <= 200),
  observacoes text check (length(observacoes) <= 2000),
  state text not null default 'aguardando_crm'
    check (state in ('aguardando_crm', 'criada_no_crm', 'recusada')),
  crm_vaga_id uuid,
  decided_by uuid references auth.users(id) on delete restrict,
  decided_at timestamptz,
  decision_note text check (length(decision_note) <= 1000),
  created_at timestamptz not null default now(),
  unique (partner_id, requested_by, idempotency_key),
  check ((state = 'criada_no_crm') = (crm_vaga_id is not null)),
  check ((state = 'aguardando_crm') = (decided_at is null))
);

alter table gdj_portal.partner_vacancy_requests enable row level security;
alter table gdj_portal.partner_vacancy_requests force row level security;
revoke all on gdj_portal.partner_vacancy_requests from public, anon, authenticated;

create function gdj_portal.private_current_partner()
returns uuid
language plpgsql
stable
security definer
set search_path = ''
as $$
declare v_count integer; v_partner uuid;
begin
  if (select auth.uid()) is null then
    raise exception 'authentication required' using errcode = '42501';
  end if;
  select count(*)::integer, min(m.partner_id::text)::uuid into v_count, v_partner
  from gdj_portal.memberships m
  join gdj_portal.partners p on p.partner_id = m.partner_id and p.state = 'ativo'
  where m.auth_user_id = (select auth.uid()) and m.state = 'ativo';
  if v_count <> 1 then
    raise exception 'exactly one active partner membership required' using errcode = '42501';
  end if;
  return v_partner;
end;
$$;

create function gdj_portal.private_is_team()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from gdj_portal.approvers a
    where a.user_id = (select auth.uid()) and a.enabled and a.role = 'gisele_approver'
  );
$$;

-- Parceiro: envia o perfil. p_perfil usa as chaves da ficha (texto livre, validado aqui).
create function public.gdj_portal_solicitar_vaga(p_idempotency_key uuid, p_perfil jsonb)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_partner uuid := gdj_portal.private_current_partner();
  v_id uuid;
  v_qtd integer;
  v_modelo text := nullif(btrim(p_perfil->>'modelo_trabalho'), '');
begin
  if p_idempotency_key is null or p_perfil is null or jsonb_typeof(p_perfil) <> 'object' then
    raise exception 'perfil da vaga inválido' using errcode = '22023';
  end if;
  if nullif(btrim(p_perfil->>'cargo'), '') is null then
    raise exception 'Informe o cargo.' using errcode = '22023';
  end if;
  if nullif(btrim(p_perfil->>'requisitos_obrigatorios'), '') is null then
    raise exception 'Informe os requisitos obrigatórios.' using errcode = '22023';
  end if;
  if coalesce(p_perfil->>'quantidade', '') !~ '^[0-9]{1,4}$' then
    raise exception 'Quantidade de vagas inválida.' using errcode = '22023';
  end if;
  v_qtd := (p_perfil->>'quantidade')::integer;

  insert into gdj_portal.partner_vacancy_requests (
    partner_id, requested_by, idempotency_key, cargo, quantidade, local_trabalho, modelo_trabalho,
    salario_beneficios, jornada, requisitos_obrigatorios, requisitos_desejaveis, etapas_prazo,
    responsavel_operacional, observacoes
  ) values (
    v_partner, (select auth.uid()), p_idempotency_key,
    btrim(p_perfil->>'cargo'), v_qtd,
    nullif(btrim(p_perfil->>'local_trabalho'), ''), v_modelo,
    nullif(btrim(p_perfil->>'salario_beneficios'), ''), nullif(btrim(p_perfil->>'jornada'), ''),
    btrim(p_perfil->>'requisitos_obrigatorios'), nullif(btrim(p_perfil->>'requisitos_desejaveis'), ''),
    nullif(btrim(p_perfil->>'etapas_prazo'), ''), nullif(btrim(p_perfil->>'responsavel_operacional'), ''),
    nullif(btrim(p_perfil->>'observacoes'), '')
  )
  on conflict (partner_id, requested_by, idempotency_key) do nothing
  returning request_id into v_id;

  if v_id is null then
    select r.request_id into v_id from gdj_portal.partner_vacancy_requests r
    where r.partner_id = v_partner and r.requested_by = (select auth.uid())
      and r.idempotency_key = p_idempotency_key;
  end if;
  return v_id;
end;
$$;

-- Parceiro: acompanha os próprios pedidos (só os da própria consultoria).
create function public.gdj_portal_minhas_solicitacoes()
returns table (request_id uuid, cargo text, quantidade integer, state text, created_at timestamptz)
language sql
stable
security definer
set search_path = ''
as $$
  select r.request_id, r.cargo, r.quantidade, r.state, r.created_at
  from gdj_portal.partner_vacancy_requests r
  where r.partner_id = gdj_portal.private_current_partner()
  order by r.created_at desc;
$$;

-- Equipe GDJ: pedidos com o perfil completo e o nome da consultoria.
create function public.gdj_portal_solicitacoes_equipe()
returns table (
  request_id uuid, consultoria text, cargo text, quantidade integer, local_trabalho text,
  modelo_trabalho text, salario_beneficios text, jornada text, requisitos_obrigatorios text,
  requisitos_desejaveis text, etapas_prazo text, responsavel_operacional text, observacoes text,
  state text, created_at timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if not gdj_portal.private_is_team() then
    raise exception 'staff portal access not authorized' using errcode = '42501';
  end if;
  return query
  select r.request_id,
         coalesce(f.empresa->>'campo_2', f.empresa->>'campo_1', 'Parceiro ' || left(r.partner_id::text, 8)),
         r.cargo, r.quantidade, r.local_trabalho, r.modelo_trabalho, r.salario_beneficios, r.jornada,
         r.requisitos_obrigatorios, r.requisitos_desejaveis, r.etapas_prazo, r.responsavel_operacional,
         r.observacoes, r.state, r.created_at
  from gdj_portal.partner_vacancy_requests r
  join gdj_portal.partners p on p.partner_id = r.partner_id
  left join gdj_intake.fichas f on f.id = p.submission_id
  order by (r.state = 'aguardando_crm') desc, r.created_at desc;
end;
$$;

-- Equipe GDJ: cria a vaga no CRM a partir do pedido, ou recusa.
-- Ao criar, a vaga passa a aparecer em "Minhas vagas" do parceiro.
create function public.gdj_portal_decidir_solicitacao(p_request_id uuid, p_decisao text, p_nota text default null)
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
  if p_decisao not in ('criar_no_crm', 'recusar') then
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

  insert into gdj_portal.partner_vacancies (partner_id, vacancy_id, title, state)
  values (r.partner_id, v_vaga, r.cargo, 'aberta');

  update gdj_portal.partner_vacancy_requests
     set state = 'criada_no_crm', crm_vaga_id = v_vaga, decided_by = (select auth.uid()),
         decided_at = now(), decision_note = nullif(btrim(p_nota), '')
   where request_id = p_request_id;
  return v_vaga;
end;
$$;

revoke all on function gdj_portal.private_current_partner(), gdj_portal.private_is_team() from public, anon, authenticated;
revoke all on function public.gdj_portal_solicitar_vaga(uuid, jsonb),
  public.gdj_portal_minhas_solicitacoes(),
  public.gdj_portal_solicitacoes_equipe(),
  public.gdj_portal_decidir_solicitacao(uuid, text, text) from public, anon;
grant execute on function public.gdj_portal_solicitar_vaga(uuid, jsonb),
  public.gdj_portal_minhas_solicitacoes(),
  public.gdj_portal_solicitacoes_equipe(),
  public.gdj_portal_decidir_solicitacao(uuid, text, text) to authenticated;

commit;
