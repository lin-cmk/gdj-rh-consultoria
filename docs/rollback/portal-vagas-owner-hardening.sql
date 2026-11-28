-- Rollback only for docs/hml/portal-vagas-owner-hardening.sql.
-- Restores the functions to postgres and removes only the temporary executor role/policies.
begin;
grant create on schema gdj_portal, public to gdj_portal_executor;
reassign owned by gdj_portal_executor to postgres;
revoke execute on function public.gdj_registrar_ficha(uuid,jsonb,jsonb,text) from gdj_portal_executor;
revoke execute on function auth.uid() from gdj_portal_executor;
revoke usage on schema auth from gdj_portal_executor;
drop policy if exists gdj_executor_organizations_select on gdj_portal.organizations;
drop policy if exists gdj_executor_memberships_select on gdj_portal.organization_memberships;
drop policy if exists gdj_executor_vacancies_select on gdj_portal.crm_vacancies;
drop policy if exists gdj_executor_vacancies_insert on gdj_portal.crm_vacancies;
drop policy if exists gdj_executor_vacancies_update on gdj_portal.crm_vacancies;
drop policy if exists gdj_executor_scopes_select on gdj_portal.organization_vacancies;
drop policy if exists gdj_executor_applications_select on gdj_portal.applications;
drop policy if exists gdj_executor_commercial_approvers_select on gdj_portal.commercial_submission_approvers;
drop policy if exists gdj_executor_commercial_events_select on gdj_portal.commercial_submission_events;
drop policy if exists gdj_executor_commercial_events_insert on gdj_portal.commercial_submission_events;
drop policy if exists gdj_executor_vacancy_requests_select on gdj_portal.vacancy_create_requests;
drop policy if exists gdj_executor_vacancy_requests_insert on gdj_portal.vacancy_create_requests;
drop owned by gdj_portal_executor;
drop role gdj_portal_executor;
commit;
