-- Authenticated staff ficha submission; persistence and commercial audit event
-- commit or roll back together. Requires the intake and portal v2 migrations.
-- Do not apply before an isolated GDJ Supabase Auth destination is confirmed.
begin;

create function gdj_portal.submit_ficha_with_commercial_approval(
  p_id uuid, p_empresa jsonb, p_perfis jsonb, p_texto_email text
)
returns uuid language plpgsql security definer set search_path = '' as $$
declare v_result uuid;
begin
  if auth.uid() is null or not exists (
    select 1 from gdj_portal.commercial_submission_approvers a
    where a.auth_user_id = (select auth.uid()) and a.enabled
      and a.staff_role in ('rogerio','gisele')
  ) then
    raise exception 'commercial staff session required' using errcode = '42501';
  end if;
  if p_id is null or jsonb_typeof(p_empresa) is distinct from 'object'
     or jsonb_typeof(p_perfis) is distinct from 'array'
     or jsonb_array_length(p_perfis) not between 1 and 20
     or p_texto_email is null or length(p_texto_email) > 30000 then
    raise exception 'ficha payload invalid' using errcode = '22023';
  end if;

  -- Existing P01 RPC validates the immutable submissionId/content and creates
  -- gdj_portal.applications via trigger. The audit event joins this transaction.
  v_result := public.gdj_registrar_ficha(p_id, p_empresa, p_perfis, p_texto_email);
  perform gdj_portal.record_commercial_ficha_submission(v_result);
  return v_result;
end;
$$;

create function public.gdj_portal_submeter_ficha_com_aprovacao(
  p_id uuid, p_empresa jsonb, p_perfis jsonb, p_texto_email text
)
returns uuid language sql security definer set search_path = '' as $$
  select gdj_portal.submit_ficha_with_commercial_approval(p_id, p_empresa, p_perfis, p_texto_email);
$$;

revoke all on function gdj_portal.submit_ficha_with_commercial_approval(uuid,jsonb,jsonb,text) from public, anon, authenticated;
revoke all on function public.gdj_portal_submeter_ficha_com_aprovacao(uuid,jsonb,jsonb,text) from public, anon;
grant execute on function public.gdj_portal_submeter_ficha_com_aprovacao(uuid,jsonb,jsonb,text) to authenticated;

commit;
