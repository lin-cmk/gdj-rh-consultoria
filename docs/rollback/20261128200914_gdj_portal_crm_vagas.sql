-- Rollback for 20261128200914_gdj_portal_crm_vagas.sql.
-- Removes only objects introduced by that migration; retains the portal base.
begin;
drop function if exists public.gdj_portal_registrar_aprovacao_comercial(uuid);
drop function if exists gdj_portal.record_commercial_ficha_submission(uuid);
drop function if exists public.gdj_portal_criar_solicitacao_vaga(text,uuid,text,text,text,integer,text,text);
drop function if exists gdj_portal.private_create_vacancy_request(text,uuid,text,text,text,integer,text,text);
drop function if exists public.gdj_portal_detalhar_vaga(text,text);
drop function if exists public.gdj_portal_listar_vagas(text);
drop function if exists gdj_portal.private_current_organization(text);
drop table if exists gdj_portal.commercial_submission_events;
drop table if exists gdj_portal.commercial_submission_approvers;
drop table if exists gdj_portal.vacancy_create_requests;
drop table if exists gdj_portal.organization_vacancies;
drop table if exists gdj_portal.crm_vacancies;
drop table if exists gdj_portal.organization_memberships;
drop table if exists gdj_portal.organizations;
commit;
