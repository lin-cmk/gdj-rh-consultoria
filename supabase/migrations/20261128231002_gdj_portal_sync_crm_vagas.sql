-- HML-only CRM → portal projection. Requires 20261128200914_gdj_portal_crm_vagas.sql
-- and an isolated destination containing the gdj_site source table public.vagas.
-- A source row and its projection are written in one transaction by this trigger.
-- Never apply this migration to production without separate approval.

begin;

do $$
begin
  if to_regclass('public.vagas') is null then
    raise exception 'HML source table public.vagas is required for CRM vacancy sync';
  end if;
  if to_regclass('gdj_portal.crm_vacancies') is null then
    raise exception 'gdj_portal.crm_vacancies is required for CRM vacancy sync';
  end if;
end;
$$;

alter table gdj_portal.crm_vacancies
  add column if not exists replacement_warranty_months_source text;

create or replace function gdj_portal.project_crm_vaga_after_write()
returns trigger
language plpgsql
security definer
set search_path = ''
set timezone = 'UTC'
as $$
declare
  v_source jsonb := to_jsonb(new);
  v_id text := nullif(btrim(v_source ->> 'id'), '');
  v_title text := coalesce(
    nullif(btrim(v_source ->> 'titulo'), ''),
    nullif(btrim(v_source ->> 'title'), '')
  );
  v_status text := nullif(btrim(v_source ->> 'status'), '');
  v_deadline timestamptz;
  v_deadline_raw text := nullif(btrim(v_source ->> 'prazo_esperado_fechamento'), '');
  v_warranty_months integer;
  v_warranty_raw text := nullif(btrim(v_source ->> 'garantia_meses'), '');
  v_warranty_default boolean := v_warranty_raw is null;
begin
  if v_id is null then
    return new;
  end if;

  if v_deadline_raw is not null then
    begin
      v_deadline := v_deadline_raw::timestamptz;
    exception
      when invalid_datetime_format or datetime_field_overflow then
        -- Do not abort an otherwise valid CRM write on a malformed optional
        -- portal projection field; retain NULL until its source is corrected.
        v_deadline := null;
    end;
  end if;

  if v_warranty_raw is null then
    -- Technical Apps Script default supplied by the project owner.
    v_warranty_months := 3;
  else
    begin
      v_warranty_months := v_warranty_raw::integer;
    exception
      when invalid_text_representation or numeric_value_out_of_range then
        v_warranty_months := 3;
        v_warranty_default := true;
    end;
  end if;

  if v_title is null then
    select cv.title into v_title
    from gdj_portal.crm_vacancies cv
    where cv.crm_vacancy_id = v_id;
  end if;

  -- A projection row needs a CRM title. Skip silently if the source has not
  -- supplied one and this ID has not already been seeded for portal access.
  if v_title is null then
    return new;
  end if;

  insert into gdj_portal.crm_vacancies (
    crm_vacancy_id, title, source_system,
    closure_status_source, closure_status,
    closing_deadline_source, closing_deadline,
    replacement_warranty_months_source, replacement_warranty_months,
    updated_at
  ) values (
    v_id, v_title, 'gdj_crm',
    'vagas.status', v_status,
    'vagas.prazo_esperado_fechamento', v_deadline,
    case when v_warranty_default then 'script-default:3' else 'vagas.garantia_meses' end,
    v_warranty_months,
    statement_timestamp()
  )
  on conflict (crm_vacancy_id) do update set
    title = excluded.title,
    source_system = excluded.source_system,
    closure_status_source = excluded.closure_status_source,
    closure_status = excluded.closure_status,
    closing_deadline_source = excluded.closing_deadline_source,
    closing_deadline = excluded.closing_deadline,
    replacement_warranty_months_source = excluded.replacement_warranty_months_source,
    replacement_warranty_months = excluded.replacement_warranty_months,
    updated_at = excluded.updated_at;

  return new;
end;
$$;

revoke all on function gdj_portal.project_crm_vaga_after_write() from public, anon, authenticated;

drop trigger if exists gdj_portal_project_crm_vaga_after_write on public.vagas;
create trigger gdj_portal_project_crm_vaga_after_write
after insert or update on public.vagas
for each row execute function gdj_portal.project_crm_vaga_after_write();

commit;
