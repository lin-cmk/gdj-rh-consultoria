insert into auth.users(email,email_confirmed_at) values
 ('partner-a@example.test',now()),('partner-b@example.test',now()),('partner-x@example.test',now()),
 ('unlinked@example.test',now()),('gisele-team@example.test',now()),('partner-n@example.test',now());
do $s$
declare ua uuid; ub uuid; ux uuid; ug uuid; un uuid;
 fa uuid:='aaaaaaaa-0000-4000-8000-000000000001'; fb uuid:='bbbbbbbb-0000-4000-8000-000000000002';
 fx uuid:='cccccccc-0000-4000-8000-000000000003'; fn uuid:='dddddddd-0000-4000-8000-000000000004';
 ia uuid; ib uuid; ix uuid;
begin
 select id into ua from auth.users where email='partner-a@example.test';
 select id into ub from auth.users where email='partner-b@example.test';
 select id into ux from auth.users where email='partner-x@example.test';
 select id into ug from auth.users where email='gisele-team@example.test';
 insert into gdj_portal.approvers(user_id,role) values (ug,'gisele_approver');
 insert into gdj_intake.fichas(id,cnpj,empresa,perfis,texto_email) values
  (fa,'00.000.000/0001-91','{"campo_1":"Consultoria A Fictícia","campo_7":"partner-a@example.test"}','[{"cargo":"A"}]','t'),
  (fb,'00000000000272','{"campo_1":"Consultoria B Fictícia","campo_7":"partner-b@example.test"}','[{"cargo":"B"}]','t'),
  (fx,'12345678000100','{"campo_1":"Consultoria X CNPJ inválido","campo_7":"partner-x@example.test"}','[{"cargo":"X"}]','t'),
  (fn,'11222333000181','{"campo_1":"Consultoria N nova","campo_7":"partner-n@example.test"}','[{"cargo":"N"}]','t');
 perform gdj_portal.record_verified_signature(fa,'p','ea','va','k/a',repeat('a',64),now());
 perform gdj_portal.record_verified_signature(fb,'p','eb','vb','k/b',repeat('a',64),now());
 perform gdj_portal.record_verified_signature(fx,'p','ex','vx','k/x',repeat('a',64),now());
 perform gdj_portal.record_verified_signature(fn,'p','en','vn','k/n',repeat('a',64),now());
 perform set_config('request.jwt.claim.sub',ug::text,true);
 execute 'set local role authenticated';
 perform public.gdj_portal_aprovar_inscricao(fa,'aprovada','s'); perform public.gdj_portal_aprovar_inscricao(fb,'aprovada','s');
 perform public.gdj_portal_aprovar_inscricao(fx,'aprovada','s'); perform public.gdj_portal_aprovar_inscricao(fn,'aprovada','s');
 execute 'reset role';
 ia:=gdj_portal.create_invitation(fa); ib:=gdj_portal.create_invitation(fb); ix:=gdj_portal.create_invitation(fx);
 perform gdj_portal.create_invitation(fn);
 perform gdj_portal.mark_invitation_delivery(ia,'enviado','r'); perform gdj_portal.mark_invitation_delivery(ib,'enviado','r');
 perform gdj_portal.mark_invitation_delivery(ix,'enviado','r');
 perform set_config('request.jwt.claim.sub',ua::text,true); execute 'set local role authenticated'; perform gdj_portal.accept_invitation(ia);
 perform public.gdj_portal_solicitar_vaga('99999999-9999-4999-8999-999999999999','{"cargo":"Pedido antigo A","quantidade":"2","requisitos_obrigatorios":"Req"}');
 execute 'reset role';
 perform set_config('request.jwt.claim.sub',ub::text,true); execute 'set local role authenticated'; perform gdj_portal.accept_invitation(ib); execute 'reset role';
 perform set_config('request.jwt.claim.sub',ux::text,true); execute 'set local role authenticated'; perform gdj_portal.accept_invitation(ix); execute 'reset role';
end $s$;
select p.state, f.cnpj from gdj_portal.partners p join gdj_intake.fichas f on f.id=p.submission_id order by f.cnpj;
