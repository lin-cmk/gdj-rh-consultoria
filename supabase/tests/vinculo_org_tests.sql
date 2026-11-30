begin;
create function pg_temp.como(p_email text) returns void language plpgsql as $$
begin
  execute 'reset role';
  perform set_config('request.jwt.claim.sub', (select id::text from auth.users where email=p_email), true);
  perform set_config('request.jwt.claims', json_build_object('sub',(select id from auth.users where email=p_email),'role','authenticated')::text, true);
  execute 'set local role authenticated';
end $$;
grant execute on function pg_temp.como(text) to authenticated;
do $t$
declare r1 uuid; r2 uuid; v uuid; n int; ok boolean; out text:=''; pa uuid; pn uuid; pid uuid; inv uuid; o1 uuid; o2 uuid; ev uuid; old uuid;
begin
  -- T1 replay idêntico (com espaços e quantidade numérica em texto) devolve o mesmo pedido
  perform pg_temp.como('partner-a@example.test');
  r1 := public.gdj_portal_solicitar_vaga('11111111-1111-4111-8111-111111111111','{"cargo":"Analista","quantidade":"1","requisitos_obrigatorios":"Exp"}');
  r2 := public.gdj_portal_solicitar_vaga('11111111-1111-4111-8111-111111111111','{"cargo":" Analista ","quantidade":"1","requisitos_obrigatorios":"Exp","jornada":""}');
  out := out || E'\nT1 replay idêntico mesmo pedido: ' || (r1=r2);
  -- T2 mesma chave, perfil diferente → 23505
  ok:=false; begin perform public.gdj_portal_solicitar_vaga('11111111-1111-4111-8111-111111111111','{"cargo":"Outro","quantidade":"1","requisitos_obrigatorios":"Exp"}'); exception when sqlstate '23505' then ok:=true; end;
  out := out || E'\nT2 chave reutilizada com outro perfil = 23505: ' || ok;
  -- T3 pedido antigo (antes da migration) continua idempotente pelo hash do backfill
  old := public.gdj_portal_solicitar_vaga('99999999-9999-4999-8999-999999999999','{"cargo":"Pedido antigo A","quantidade":"2","requisitos_obrigatorios":"Req"}');
  select count(*) into n from public.gdj_portal_minhas_solicitacoes();
  out := out || E'\nT3 replay do pedido antigo não duplica (A tem 2 pedidos): ' || (n=2);
  -- T4 campo não permitido → 22023
  ok:=false; begin perform public.gdj_portal_solicitar_vaga(gen_random_uuid(),'{"cargo":"X","quantidade":"1","requisitos_obrigatorios":"Y","organization_id":"x"}'); exception when sqlstate '22023' then ok:=true; end;
  out := out || E'\nT4 campo extra no perfil = 22023: ' || ok;
  -- T5 B não vê pedidos de A
  perform pg_temp.como('partner-b@example.test');
  select count(*) into n from public.gdj_portal_minhas_solicitacoes(); out := out || E'\nT5 B vê 0 pedidos de A: ' || (n=0);
  -- T6 parceiro sem CNPJ válido (X) não tem escopo → 42501
  perform pg_temp.como('partner-x@example.test');
  ok:=false; begin perform public.gdj_portal_solicitar_vaga(gen_random_uuid(),'{"cargo":"X","quantidade":"1","requisitos_obrigatorios":"Y"}'); exception when sqlstate '42501' then ok:=true; end;
  out := out || E'\nT6 parceiro sem CNPJ válido sem acesso = 42501: ' || ok;
  -- T7 equipe cria a vaga: aparece para A (organization_vacancies) e não para B
  perform pg_temp.como('gisele-team@example.test');
  v := public.gdj_portal_decidir_solicitacao(r1,'criar_no_crm','teste');
  perform pg_temp.como('partner-a@example.test');
  select count(*) into n from public.gdj_portal_listar_vagas('consultoria') where crm_vacancy_id=v::text;
  out := out || E'\nT7 vaga criada aparece para A: ' || (n=1);
  perform pg_temp.como('partner-b@example.test');
  select count(*) into n from public.gdj_portal_listar_vagas('consultoria') where crm_vacancy_id=v::text;
  out := out || E'\nT8 vaga de A não aparece para B: ' || (n=0);
  -- T9 sem vínculo
  perform pg_temp.como('unlinked@example.test');
  ok:=false; begin perform * from public.gdj_portal_listar_vagas('consultoria'); exception when sqlstate '42501' then ok:=true; end;
  out := out || E'\nT9 usuário sem vínculo = 42501: ' || ok;
  ok:=false; begin perform * from public.gdj_portal_equipe_listar_parceiros(null,'todos'); exception when sqlstate '42501' then ok:=true; end;
  out := out || E'\nT10 sem vínculo não lista parceiros = 42501: ' || ok;
  perform pg_temp.como('partner-a@example.test');
  ok:=false; begin perform public.gdj_portal_equipe_inativar_parceiro(gen_random_uuid(),'x'); exception when sqlstate '42501' then ok:=true; end;
  out := out || E'\nT11 parceiro A não inativa ninguém = 42501: ' || ok;
  -- T12 aceite novo cria organização e vínculo, replay não duplica
  execute 'reset role';
  select i.invitation_id into inv from gdj_portal.invitations i join gdj_intake.fichas f on f.id=i.submission_id where f.cnpj='11222333000181';
  execute 'reset role'; perform gdj_portal.mark_invitation_delivery(inv,'enviado','r');
  perform pg_temp.como('partner-n@example.test');
  pn := gdj_portal.accept_invitation(inv); pid := gdj_portal.accept_invitation(inv);
  execute 'reset role';
  select count(*) into n from gdj_portal.organization_memberships om join gdj_portal.partners p using(organization_id) where p.partner_id=pn;
  out := out || E'\nT12 aceite cria org+vínculo uma vez e replay devolve o mesmo parceiro: ' || (pn=pid and n=1);
  -- T13 equipe lista e detalha
  perform pg_temp.como('gisele-team@example.test');
  select count(*) into n from public.gdj_portal_equipe_listar_parceiros('Fictícia','todos');
  out := out || E'\nT13 busca por nome acha A e B: ' || (n=2);
  select count(*) into n from public.gdj_portal_equipe_listar_parceiros(null,'sem_organizacao');
  out := out || E'\nT14 filtro sem_organizacao acha X: ' || (n=1);
  execute 'reset role';
  select p.partner_id into pa from gdj_portal.partners p join gdj_intake.fichas f on f.id=p.submission_id where f.cnpj like '00.000%';
  perform pg_temp.como('gisele-team@example.test');
  n := jsonb_array_length(public.gdj_portal_equipe_detalhar_parceiro(pa)->'vagas');
  out := out || E'\nT15 detalhe de A traz a vaga nova: ' || (n=1);
  -- T16 inativar bloqueia A na próxima chamada; reativar devolve
  ev := public.gdj_portal_equipe_inativar_parceiro(pa,'teste');
  perform pg_temp.como('partner-a@example.test');
  ok:=false; begin perform * from public.gdj_portal_listar_vagas('consultoria'); exception when sqlstate '42501' then ok:=true; end;
  out := out || E'\nT16 A inativado perde vagas = 42501: ' || ok;
  ok:=false; begin perform public.gdj_portal_solicitar_vaga(gen_random_uuid(),'{"cargo":"X","quantidade":"1","requisitos_obrigatorios":"Y"}'); exception when sqlstate '42501' then ok:=true; end;
  out := out || E'\nT17 A inativado não pede vaga = 42501: ' || ok;
  perform pg_temp.como('gisele-team@example.test');
  ev := public.gdj_portal_equipe_reativar_parceiro(pa,'teste');
  perform pg_temp.como('partner-a@example.test');
  select count(*) into n from public.gdj_portal_listar_vagas('consultoria');
  out := out || E'\nT18 A reativado volta a ver a vaga: ' || (n=1);
  -- T19 proposta e histórico
  perform pg_temp.como('gisele-team@example.test');
  ev := public.gdj_portal_equipe_definir_proposta(pa,'PROP-2026-001');
  select count(*) into n from public.gdj_portal_equipe_historico(pa) h where h.transicao in ('inativado','reativado','proposta_definida');
  out := out || E'\nT19 histórico tem inativado, reativado e proposta: ' || (n=3);
  -- T20 trilha de convite é só de inclusão
  execute 'reset role';
  insert into gdj_portal.invitation_delivery_events(invitation_id,event) values (inv,'entregue');
  ok:=false; begin update gdj_portal.invitation_delivery_events set event='incerto'; exception when sqlstate '42501' then ok:=true; end;
  out := out || E'\nT20 trilha de convite não aceita alteração: ' || ok;
  -- T21 CNPJ já usado por outro parceiro não é reaproveitado
  raise notice '%', out;
end $t$;
rollback;
