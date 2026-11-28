-- HML review script only. Requires both portal migrations. Do not run in production.
-- Use an administrative HML session; record the destination and current_user first.
begin;

do $$ begin
  if not exists (select 1 from pg_roles where rolname = 'gdj_portal_executor') then
    create role gdj_portal_executor nologin noinherit;
  end if;
end $$;
alter role gdj_portal_executor nologin noinherit nocreatedb nocreaterole nobypassrls;

grant usage on schema gdj_portal, public to gdj_portal_executor;
grant create on schema gdj_portal, public to gdj_portal_executor;
grant usage on schema auth to gdj_portal_executor;
grant execute on function auth.uid() to gdj_portal_executor;

-- This non-login executor receives only the data access required by the RPCs.
grant select on gdj_portal.organizations, gdj_portal.organization_memberships,
  gdj_portal.crm_vacancies, gdj_portal.organization_vacancies,
  gdj_portal.applications, gdj_portal.commercial_submission_approvers,
  gdj_portal.commercial_submission_events, gdj_portal.vacancy_create_requests
  to gdj_portal_executor;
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
grant insert on gdj_portal.commercial_submission_events,
  gdj_portal.vacancy_create_requests to gdj_portal_executor;

drop policy if exists gdj_executor_organizations_select on gdj_portal.organizations;
create policy gdj_executor_organizations_select on gdj_portal.organizations
  for select to gdj_portal_executor using (true);
drop policy if exists gdj_executor_memberships_select on gdj_portal.organization_memberships;
create policy gdj_executor_memberships_select on gdj_portal.organization_memberships
  for select to gdj_portal_executor using (true);
drop policy if exists gdj_executor_vacancies_select on gdj_portal.crm_vacancies;
create policy gdj_executor_vacancies_select on gdj_portal.crm_vacancies
  for select to gdj_portal_executor using (true);
drop policy if exists gdj_executor_vacancies_insert on gdj_portal.crm_vacancies;
create policy gdj_executor_vacancies_insert on gdj_portal.crm_vacancies
  for insert to gdj_portal_executor with check (true);
drop policy if exists gdj_executor_vacancies_update on gdj_portal.crm_vacancies;
create policy gdj_executor_vacancies_update on gdj_portal.crm_vacancies
  for update to gdj_portal_executor using (true) with check (true);
drop policy if exists gdj_executor_scopes_select on gdj_portal.organization_vacancies;
create policy gdj_executor_scopes_select on gdj_portal.organization_vacancies
  for select to gdj_portal_executor using (true);
drop policy if exists gdj_executor_applications_select on gdj_portal.applications;
create policy gdj_executor_applications_select on gdj_portal.applications
  for select to gdj_portal_executor using (true);
drop policy if exists gdj_executor_commercial_approvers_select on gdj_portal.commercial_submission_approvers;
create policy gdj_executor_commercial_approvers_select on gdj_portal.commercial_submission_approvers
  for select to gdj_portal_executor using (true);
drop policy if exists gdj_executor_commercial_events_select on gdj_portal.commercial_submission_events;
create policy gdj_executor_commercial_events_select on gdj_portal.commercial_submission_events
  for select to gdj_portal_executor using (true);
drop policy if exists gdj_executor_commercial_events_insert on gdj_portal.commercial_submission_events;
create policy gdj_executor_commercial_events_insert on gdj_portal.commercial_submission_events
  for insert to gdj_portal_executor with check (true);
drop policy if exists gdj_executor_vacancy_requests_select on gdj_portal.vacancy_create_requests;
create policy gdj_executor_vacancy_requests_select on gdj_portal.vacancy_create_requests
  for select to gdj_portal_executor using (true);
drop policy if exists gdj_executor_vacancy_requests_insert on gdj_portal.vacancy_create_requests;
create policy gdj_executor_vacancy_requests_insert on gdj_portal.vacancy_create_requests
  for insert to gdj_portal_executor with check (true);

-- Temporary CREATE is needed only to transfer function ownership; remove it after.
alter function gdj_portal.private_current_organization(text) owner to gdj_portal_executor;
alter function gdj_portal.private_create_vacancy_request(text,uuid,text,text,text,integer,text,text) owner to gdj_portal_executor;
alter function gdj_portal.record_commercial_ficha_submission(uuid) owner to gdj_portal_executor;
alter function public.gdj_portal_listar_vagas(text) owner to gdj_portal_executor;
alter function public.gdj_portal_detalhar_vaga(text,text) owner to gdj_portal_executor;
alter function public.gdj_portal_criar_solicitacao_vaga(text,uuid,text,text,text,integer,text,text) owner to gdj_portal_executor;
alter function public.gdj_portal_registrar_aprovacao_comercial(uuid) owner to gdj_portal_executor;
alter function gdj_portal.project_crm_vaga_after_write() owner to gdj_portal_executor;

grant execute on function gdj_portal.private_current_organization(text),
  gdj_portal.private_create_vacancy_request(text,uuid,text,text,text,integer,text,text),
  gdj_portal.record_commercial_ficha_submission(uuid),
  gdj_portal.submit_ficha_with_commercial_approval(uuid,jsonb,jsonb,text)
  to gdj_portal_executor;
grant execute on function public.gdj_registrar_ficha(uuid,jsonb,jsonb,text) to gdj_portal_executor;
alter function gdj_portal.submit_ficha_with_commercial_approval(uuid,jsonb,jsonb,text) owner to gdj_portal_executor;
alter function public.gdj_portal_submeter_ficha_com_aprovacao(uuid,jsonb,jsonb,text) owner to gdj_portal_executor;
revoke create on schema gdj_portal, public from gdj_portal_executor;

commit;
