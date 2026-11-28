-- HML-only rollback. Removes only the F01/F02 gdj_intake schema and functions.
BEGIN;

DO $preflight$
DECLARE
  v_objects integer;
  v_functions integer;
BEGIN
  IF pg_catalog.current_database() <> 'gdj_crm_hml' OR current_user <> 'gdj_w02_app' THEN
    RAISE EXCEPTION 'F01/F02 HML rollback: expected gdj_crm_hml/gdj_w02_app';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.gdj_w02_schema_version WHERE version = 'w02-san01-contract-v1'
  ) THEN
    RAISE EXCEPTION 'F01/F02 HML rollback: W02/SAN01 v1 missing; refusing changes';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM gdj_intake.schema_version WHERE version = 'gdj-f01-f02-pg-hml-v1'
  ) THEN
    RAISE EXCEPTION 'F01/F02 HML rollback: expected version is not installed';
  END IF;
  SELECT count(*) INTO v_objects
  FROM pg_catalog.pg_class c
  JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
  WHERE n.nspname = 'gdj_intake' AND c.relkind IN ('r','p','v','m','S','f');
  IF v_objects <> 3 THEN
    RAISE EXCEPTION 'F01/F02 HML rollback: expected exactly 3 gdj_intake relations, found %', v_objects;
  END IF;
  SELECT count(*) INTO v_functions
  FROM pg_catalog.pg_proc p
  JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
  WHERE n.nspname = 'gdj_intake';
  IF v_functions <> 1 OR NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_proc p
    JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'gdj_intake' AND p.proname = 'enfileirar_ficha'
  ) THEN
    RAISE EXCEPTION 'F01/F02 HML rollback: unexpected routines in gdj_intake';
  END IF;
END
$preflight$;

DROP FUNCTION public.gdj_reconciliar_entrega(uuid,text,boolean,text);
DROP FUNCTION public.gdj_confirmar_entrega(uuid,text,uuid,text,text);
DROP FUNCTION public.gdj_reservar_entrega(uuid,text);
DROP FUNCTION public.gdj_registrar_ficha(uuid,jsonb,jsonb,text);
DROP SCHEMA gdj_intake CASCADE;

COMMIT;
