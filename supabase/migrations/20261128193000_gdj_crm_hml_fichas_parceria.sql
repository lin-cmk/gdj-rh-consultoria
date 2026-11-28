-- HML-only adaptation of 20261126162000_fichas_parceria.sql and
-- 20261126174500_processar_fichas_parceria.sql for plain PostgreSQL 15.
-- This intentionally fails outside the dedicated GDJ HML database/user.
BEGIN;

DO $preflight$
DECLARE
  v_role pg_catalog.pg_roles%ROWTYPE;
BEGIN
  IF pg_catalog.current_database() <> 'gdj_crm_hml' THEN
    RAISE EXCEPTION 'F01/F02 HML preflight: expected gdj_crm_hml, got %', pg_catalog.current_database();
  END IF;
  IF current_user <> 'gdj_w02_app' THEN
    RAISE EXCEPTION 'F01/F02 HML preflight: expected gdj_w02_app, got %', current_user;
  END IF;

  SELECT * INTO STRICT v_role FROM pg_catalog.pg_roles WHERE rolname = current_user;
  IF v_role.rolsuper OR v_role.rolcreatedb OR v_role.rolcreaterole OR v_role.rolbypassrls THEN
    RAISE EXCEPTION 'F01/F02 HML preflight: application role has elevated attributes';
  END IF;
  IF NOT pg_catalog.has_database_privilege(current_user, pg_catalog.current_database(), 'CREATE') THEN
    RAISE EXCEPTION 'F01/F02 HML preflight: gdj_w02_app lacks CREATE on gdj_crm_hml';
  END IF;
  IF NOT pg_catalog.has_schema_privilege(current_user, 'public', 'CREATE') THEN
    RAISE EXCEPTION 'F01/F02 HML preflight: gdj_w02_app lacks CREATE on public';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.gdj_w02_schema_version WHERE version = 'w02-san01-contract-v1'
  ) THEN
    RAISE EXCEPTION 'F01/F02 HML preflight: W02/SAN01 v1 is missing; refusing changes';
  END IF;
  IF pg_catalog.to_regnamespace('gdj_intake') IS NOT NULL THEN
    RAISE EXCEPTION 'F01/F02 HML preflight: gdj_intake already exists; inspect before applying';
  END IF;
END
$preflight$;

CREATE SCHEMA gdj_intake AUTHORIZATION gdj_w02_app;
REVOKE ALL ON SCHEMA gdj_intake FROM PUBLIC;

CREATE TABLE gdj_intake.schema_version (
  version text PRIMARY KEY,
  applied_at timestamptz NOT NULL DEFAULT pg_catalog.now()
);

CREATE TABLE gdj_intake.fichas (
  id uuid PRIMARY KEY,
  cnpj text NOT NULL,
  empresa jsonb NOT NULL,
  perfis jsonb NOT NULL CHECK (
    pg_catalog.jsonb_typeof(perfis) = 'array'
    AND pg_catalog.jsonb_array_length(perfis) BETWEEN 1 AND 20
  ),
  texto_email text NOT NULL,
  recebida_em timestamptz NOT NULL DEFAULT pg_catalog.now(),
  status_parceria text NOT NULL DEFAULT 'Ficha recebida',
  planilha_enviada_em timestamptz,
  email_enviado_em timestamptz
);

CREATE TABLE gdj_intake.entregas (
  ficha_id uuid NOT NULL REFERENCES gdj_intake.fichas(id),
  etapa text NOT NULL CHECK (etapa IN ('planilha', 'email')),
  estado text NOT NULL DEFAULT 'pendente'
    CHECK (estado IN ('pendente', 'reservada', 'concluida', 'falha', 'incerta')),
  reserva uuid,
  prazo timestamptz,
  tentar_apos timestamptz NOT NULL DEFAULT pg_catalog.now(),
  tentativas integer NOT NULL DEFAULT 0,
  referencia text,
  PRIMARY KEY (ficha_id, etapa),
  CHECK ((estado = 'reservada') = (reserva IS NOT NULL AND prazo IS NOT NULL))
);

REVOKE ALL ON ALL TABLES IN SCHEMA gdj_intake FROM PUBLIC;
REVOKE ALL ON ALL SEQUENCES IN SCHEMA gdj_intake FROM PUBLIC;

CREATE FUNCTION gdj_intake.enfileirar_ficha() RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $function$
BEGIN
  INSERT INTO gdj_intake.entregas (ficha_id, etapa)
  VALUES (NEW.id, 'planilha'), (NEW.id, 'email');
  RETURN NEW;
END;
$function$;
REVOKE ALL ON FUNCTION gdj_intake.enfileirar_ficha() FROM PUBLIC;

CREATE TRIGGER enfileirar_ficha
AFTER INSERT ON gdj_intake.fichas
FOR EACH ROW EXECUTE FUNCTION gdj_intake.enfileirar_ficha();

CREATE FUNCTION public.gdj_registrar_ficha(
  p_id uuid, p_empresa jsonb, p_perfis jsonb, p_texto_email text
) RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_id uuid;
BEGIN
  INSERT INTO gdj_intake.fichas AS ficha (id, cnpj, empresa, perfis, texto_email)
  VALUES (
    p_id,
    pg_catalog.regexp_replace(p_empresa ->> 'campo_3', '[^0-9]', '', 'g'),
    p_empresa,
    p_perfis,
    p_texto_email
  )
  ON CONFLICT (id) DO UPDATE SET id = EXCLUDED.id
  WHERE ficha.empresa = EXCLUDED.empresa
    AND ficha.perfis = EXCLUDED.perfis
    AND ficha.texto_email = EXCLUDED.texto_email
  RETURNING id INTO v_id;
  IF v_id IS NULL THEN
    RAISE SQLSTATE 'PT409' USING MESSAGE = 'Protocolo já associado a outro conteúdo';
  END IF;
  RETURN v_id;
END;
$function$;

CREATE FUNCTION public.gdj_reservar_entrega(p_protocolo uuid, p_etapa text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  e gdj_intake.entregas%ROWTYPE;
  f gdj_intake.fichas%ROWTYPE;
BEGIN
  IF p_protocolo IS NULL OR p_etapa IS NULL OR p_etapa NOT IN ('planilha', 'email') THEN
    RAISE SQLSTATE 'PT400' USING MESSAGE = 'Protocolo ou etapa inválida';
  END IF;

  -- Nunca consulta ou atualiza outra ficha; reserva HML sempre exige protocolo.
  UPDATE gdj_intake.entregas
  SET estado = 'incerta', reserva = NULL, prazo = NULL
  WHERE ficha_id = p_protocolo AND etapa = p_etapa
    AND estado = 'reservada' AND prazo <= pg_catalog.now();

  SELECT * INTO e
  FROM gdj_intake.entregas
  WHERE ficha_id = p_protocolo AND etapa = p_etapa
    AND estado IN ('pendente', 'falha') AND tentar_apos <= pg_catalog.now()
    AND tentativas < 5
  FOR UPDATE SKIP LOCKED;
  IF NOT FOUND THEN RETURN NULL; END IF;

  UPDATE gdj_intake.entregas
  SET estado = 'reservada', reserva = pg_catalog.gen_random_uuid(),
      prazo = pg_catalog.now() + INTERVAL '5 minutes', tentativas = tentativas + 1
  WHERE ficha_id = p_protocolo AND etapa = p_etapa
  RETURNING * INTO e;

  SELECT * INTO STRICT f FROM gdj_intake.fichas WHERE id = p_protocolo;
  RETURN pg_catalog.jsonb_build_object(
    'protocolo', f.id, 'etapa', e.etapa, 'reserva', e.reserva,
    'prazo', e.prazo, 'tentativa', e.tentativas, 'recebida_em', f.recebida_em,
    'empresa', f.empresa, 'perfis', f.perfis, 'texto_email', f.texto_email
  );
END;
$function$;

CREATE FUNCTION public.gdj_confirmar_entrega(
  p_protocolo uuid, p_etapa text, p_reserva uuid, p_resultado text,
  p_referencia text DEFAULT NULL
) RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
BEGIN
  IF p_etapa IS NULL OR p_etapa NOT IN ('planilha', 'email')
     OR p_resultado IS NULL OR p_resultado NOT IN ('concluida', 'falha', 'incerta') THEN
    RAISE SQLSTATE 'PT400' USING MESSAGE = 'Etapa ou resultado inválido';
  END IF;
  UPDATE gdj_intake.entregas
  SET estado = p_resultado, referencia = pg_catalog.left(p_referencia, 250),
      reserva = NULL, prazo = NULL, tentar_apos = pg_catalog.now() + INTERVAL '5 minutes'
  WHERE ficha_id = p_protocolo AND etapa = p_etapa AND estado = 'reservada'
    AND reserva = p_reserva AND prazo > pg_catalog.now();
  IF NOT FOUND THEN RETURN FALSE; END IF;
  IF p_resultado = 'concluida' THEN
    UPDATE gdj_intake.fichas SET
      planilha_enviada_em = CASE WHEN p_etapa = 'planilha' THEN pg_catalog.now() ELSE planilha_enviada_em END,
      email_enviado_em = CASE WHEN p_etapa = 'email' THEN pg_catalog.now() ELSE email_enviado_em END
    WHERE id = p_protocolo;
  END IF;
  RETURN TRUE;
END;
$function$;

CREATE FUNCTION public.gdj_reconciliar_entrega(
  p_protocolo uuid, p_etapa text, p_entregue boolean, p_evidencia text
) RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
BEGIN
  IF p_etapa IS NULL OR p_etapa NOT IN ('planilha', 'email')
     OR p_entregue IS NULL OR NULLIF(pg_catalog.btrim(p_evidencia), '') IS NULL THEN
    RAISE SQLSTATE 'PT400' USING MESSAGE = 'Informe etapa, resultado e evidência';
  END IF;
  UPDATE gdj_intake.entregas
  SET estado = CASE WHEN p_entregue THEN 'concluida' ELSE 'pendente' END,
      referencia = pg_catalog.left(p_evidencia, 250), tentar_apos = pg_catalog.now(),
      tentativas = CASE WHEN p_entregue THEN tentativas ELSE 0 END
  WHERE ficha_id = p_protocolo AND etapa = p_etapa AND estado = 'incerta';
  IF NOT FOUND THEN RETURN FALSE; END IF;
  IF p_entregue THEN
    UPDATE gdj_intake.fichas SET
      planilha_enviada_em = CASE WHEN p_etapa = 'planilha' THEN pg_catalog.now() ELSE planilha_enviada_em END,
      email_enviado_em = CASE WHEN p_etapa = 'email' THEN pg_catalog.now() ELSE email_enviado_em END
    WHERE id = p_protocolo;
  END IF;
  RETURN TRUE;
END;
$function$;

REVOKE ALL ON FUNCTION public.gdj_registrar_ficha(uuid,jsonb,jsonb,text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.gdj_reservar_entrega(uuid,text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.gdj_confirmar_entrega(uuid,text,uuid,text,text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.gdj_reconciliar_entrega(uuid,text,boolean,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.gdj_registrar_ficha(uuid,jsonb,jsonb,text) TO gdj_w02_app;
GRANT EXECUTE ON FUNCTION public.gdj_reservar_entrega(uuid,text) TO gdj_w02_app;
GRANT EXECUTE ON FUNCTION public.gdj_confirmar_entrega(uuid,text,uuid,text,text) TO gdj_w02_app;
GRANT EXECUTE ON FUNCTION public.gdj_reconciliar_entrega(uuid,text,boolean,text) TO gdj_w02_app;

INSERT INTO gdj_intake.schema_version(version)
VALUES ('gdj-f01-f02-pg-hml-v1');

COMMIT;
