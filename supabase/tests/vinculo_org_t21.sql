begin;
insert into auth.users(email,email_confirmed_at) values ('partner-z@example.test',now());
insert into gdj_intake.fichas(id,cnpj,empresa,perfis,texto_email) values ('eeeeeeee-0000-4000-8000-000000000005','11111111111111','{"campo_1":"Z","campo_7":"partner-z@example.test"}','[{"cargo":"Z"}]','t');
select gdj_portal.record_verified_signature('eeeeeeee-0000-4000-8000-000000000005','p','ez','vz','k/z',repeat('a',64),now());
select set_config('request.jwt.claim.sub',(select id::text from auth.users where email='gisele-team@example.test'),true);
set local role authenticated; select public.gdj_portal_aprovar_inscricao('eeeeeeee-0000-4000-8000-000000000005','aprovada','s'); reset role;
do $$ declare i uuid; ok boolean:=false; begin
 i:=gdj_portal.create_invitation('eeeeeeee-0000-4000-8000-000000000005'); perform gdj_portal.mark_invitation_delivery(i,'enviado','r');
 perform set_config('request.jwt.claim.sub',(select id::text from auth.users where email='partner-z@example.test'),true);
 begin perform gdj_portal.accept_invitation(i); exception when sqlstate '23514' then ok:=true; end;
 raise notice 'T21 aceite com CNPJ inválido = 23514 e nada gravado: %', ok and not exists(select 1 from gdj_portal.memberships m join gdj_portal.invitations v using(invitation_id) where v.invitation_id=i);
end $$;
rollback;
