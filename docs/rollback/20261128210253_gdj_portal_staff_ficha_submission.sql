-- Rollback only for 20261128210253_gdj_portal_staff_ficha_submission.sql.
-- Does not remove ficha data or commercial audit events already committed.
begin;
drop function if exists public.gdj_portal_submeter_ficha_com_aprovacao(uuid,jsonb,jsonb,text);
drop function if exists gdj_portal.submit_ficha_with_commercial_approval(uuid,jsonb,jsonb,text);
commit;
