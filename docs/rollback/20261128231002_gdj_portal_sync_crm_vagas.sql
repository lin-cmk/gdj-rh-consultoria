-- Rollback for the HML-only CRM vacancy projection trigger.
-- Does not modify the Apps Script project or source data in public.vagas.
begin;
drop trigger if exists gdj_portal_project_crm_vaga_after_write on public.vagas;
drop function if exists gdj_portal.project_crm_vaga_after_write();
alter table gdj_portal.crm_vacancies
  drop column if exists replacement_warranty_months_source;
commit;
