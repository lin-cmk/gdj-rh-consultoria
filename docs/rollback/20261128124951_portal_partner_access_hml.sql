-- Rollback for the isolated portal base only. This removes portal audit,
-- invitation, membership and aggregate HML data; it does not touch gdj_intake.
-- Do not apply to any shared or production database.
begin;
drop function if exists public.gdj_portal_criar_vaga(text);
drop function if exists gdj_portal.private_create_vacancy(text);
drop function if exists public.gdj_portal_aprovar_inscricao(uuid,text,text);
drop function if exists public.gdj_portal_vagas_equipe_autorizadas();
drop function if exists public.gdj_portal_aprovacoes_pendentes();
drop function if exists public.gdj_portal_vagas_autorizadas();
drop schema if exists gdj_portal cascade;
commit;
