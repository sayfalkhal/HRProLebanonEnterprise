-- Corrected additive successor to the unpublished, byte-preserved 163 draft.
-- Preserve legacy two-key policies as readable canonical history; new policy
-- writes with consumes_balance use the explicit three-key v1 shape. Migration
-- 171 independently requires the explicit decision for every new/changed row.
-- The superseded draft is archived outside db/migrations because its SQL helper
-- called nonexistent jsonb_object_length and could not be safely installed.
CREATE OR REPLACE FUNCTION hr.leave_balance_policy_has_exact_keys(
  p_value jsonb,
  p_keys text[]
)
RETURNS boolean
LANGUAGE plpgsql
IMMUTABLE
PARALLEL SAFE
AS $function$
DECLARE
  v_count integer;
BEGIN
  IF jsonb_typeof(p_value) IS DISTINCT FROM 'object'
    OR p_keys IS NULL OR cardinality(p_keys) IS NULL THEN
    RETURN false;
  END IF;
  SELECT count(*) INTO v_count FROM jsonb_object_keys(p_value);
  IF v_count <> cardinality(p_keys) THEN RETURN false; END IF;
  RETURN p_value - p_keys = '{}'::jsonb;
EXCEPTION WHEN others THEN
  RETURN false;
END
$function$;

CREATE OR REPLACE FUNCTION hr.leave_balance_policy_is_canonical(
  p_configuration jsonb,
  p_effective_from date
)
RETURNS boolean
LANGUAGE plpgsql
IMMUTABLE
PARALLEL SAFE
AS $function$
DECLARE
  v_rule jsonb;
  v_part jsonb;
  v_rule_id text;
  v_ids text[] := ARRAY[]::text[];
  v_states text[];
  v_priority text;
  v_number text;
  v_mode text;
  v_cadence text;
  v_basis jsonb;
  v_rounding jsonb;
  v_carryover jsonb;
  v_expiry jsonb;
  v_cap jsonb;
  v_negative jsonb;
  v_has_consumption_decision boolean;
BEGIN
  IF p_effective_from IS NULL
    OR jsonb_typeof(p_configuration) IS DISTINCT FROM 'object' THEN
    RETURN false;
  END IF;

  v_has_consumption_decision := p_configuration ? 'consumes_balance';
  IF v_has_consumption_decision THEN
    IF NOT hr.leave_balance_policy_has_exact_keys(
      p_configuration, ARRAY['schema_version','consumes_balance','rules']
    ) OR jsonb_typeof(p_configuration->'consumes_balance')
      IS DISTINCT FROM 'boolean' THEN
      RETURN false;
    END IF;
  ELSIF NOT hr.leave_balance_policy_has_exact_keys(
    p_configuration, ARRAY['schema_version','rules']
  ) THEN
    RETURN false;
  END IF;

  IF jsonb_typeof(p_configuration->'schema_version') IS DISTINCT FROM 'number'
    OR p_configuration->>'schema_version' IS DISTINCT FROM '1'
    OR jsonb_typeof(p_configuration->'rules') IS DISTINCT FROM 'array' THEN
    RETURN false;
  END IF;
  IF jsonb_array_length(p_configuration->'rules') > 256 THEN
    RETURN false;
  END IF;
  IF v_has_consumption_decision AND (
    (p_configuration->>'consumes_balance' = 'true'
      AND jsonb_array_length(p_configuration->'rules') = 0)
    OR (p_configuration->>'consumes_balance' = 'false'
      AND jsonb_array_length(p_configuration->'rules') <> 0)
  ) THEN
    RETURN false;
  END IF;

  FOR v_rule IN SELECT value FROM jsonb_array_elements(p_configuration->'rules') LOOP
    IF NOT hr.leave_balance_policy_has_exact_keys(v_rule, ARRAY[
      'rule_id','priority','selector','amount_per_period','unit',
      'eligible_service_states','cadence','basis','proration','rounding',
      'carryover','expiry','balance_cap','negative_balance'
    ]) THEN
      RETURN false;
    END IF;

    v_rule_id := v_rule->>'rule_id';
    IF v_rule_id IS NULL
      OR v_rule_id !~ '^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$'
      OR v_rule_id = ANY(v_ids) THEN
      RETURN false;
    END IF;
    v_ids := array_append(v_ids, v_rule_id);

    v_priority := v_rule->>'priority';
    IF jsonb_typeof(v_rule->'priority') IS DISTINCT FROM 'number'
      OR COALESCE(v_priority, '') !~ '^(0|[1-9][0-9]*)$'
      OR v_priority::numeric > 1000000 THEN
      RETURN false;
    END IF;

    v_part := v_rule->'selector';
    v_mode := v_part->>'kind';
    IF jsonb_typeof(v_part) IS DISTINCT FROM 'object' OR v_mode IS NULL THEN
      RETURN false;
    ELSIF v_mode = 'company' THEN
      IF NOT hr.leave_balance_policy_has_exact_keys(v_part, ARRAY['kind']) THEN
        RETURN false;
      END IF;
    ELSIF v_mode = ANY(ARRAY['employee','grade','employment_type','employee_group','contract']) THEN
      IF NOT hr.leave_balance_policy_has_exact_keys(v_part, ARRAY['kind','id'])
        OR COALESCE(v_part->>'id','') !~ '^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$' THEN
        RETURN false;
      END IF;
    ELSE
      RETURN false;
    END IF;

    IF jsonb_typeof(v_rule->'amount_per_period') IS DISTINCT FROM 'string'
      OR COALESCE(v_rule->>'amount_per_period','') !~ '^(0|[1-9][0-9]{0,17})(\.[0-9]{1,6})?$'
      OR v_rule->>'unit' IS NULL
      OR v_rule->>'unit' NOT IN ('days','hours') THEN
      RETURN false;
    END IF;

    v_part := v_rule->'eligible_service_states';
    IF jsonb_typeof(v_part) IS DISTINCT FROM 'array'
      OR jsonb_array_length(v_part) NOT BETWEEN 1 AND 2 THEN
      RETURN false;
    END IF;
    v_states := ARRAY[]::text[];
    FOR v_part IN SELECT value FROM jsonb_array_elements(v_rule->'eligible_service_states') LOOP
      IF jsonb_typeof(v_part) IS DISTINCT FROM 'string'
        OR v_part#>>'{}' NOT IN ('in_service','terminated')
        OR v_part#>>'{}' = ANY(v_states) THEN
        RETURN false;
      END IF;
      v_states := array_append(v_states, v_part#>>'{}');
    END LOOP;

    v_part := v_rule->'cadence';
    v_cadence := v_part->>'kind';
    IF jsonb_typeof(v_part) IS DISTINCT FROM 'object' OR v_cadence IS NULL THEN
      RETURN false;
    ELSIF v_cadence IN ('monthly','annual') THEN
      IF NOT hr.leave_balance_policy_has_exact_keys(v_part, ARRAY['kind']) THEN
        RETURN false;
      END IF;
      IF v_cadence = 'monthly' AND EXTRACT(DAY FROM p_effective_from) <> 1 THEN
        RETURN false;
      ELSIF v_cadence = 'annual'
        AND (EXTRACT(MONTH FROM p_effective_from) <> 1 OR EXTRACT(DAY FROM p_effective_from) <> 1) THEN
        RETURN false;
      END IF;
    ELSIF v_cadence = 'custom_days' THEN
      v_number := v_part->>'days';
      IF NOT hr.leave_balance_policy_has_exact_keys(v_part, ARRAY['kind','days'])
        OR jsonb_typeof(v_part->'days') IS DISTINCT FROM 'number'
        OR COALESCE(v_number, '') !~ '^[1-9][0-9]*$'
        OR v_number::numeric > 3660 THEN
        RETURN false;
      END IF;
    ELSE
      RETURN false;
    END IF;

    v_basis := v_rule->'basis';
    IF jsonb_typeof(v_basis) = 'string' THEN
      IF v_basis#>>'{}' IS DISTINCT FROM 'calendar_day' THEN
        RETURN false;
      END IF;
    ELSIF jsonb_typeof(v_basis) = 'object' THEN
      IF NOT hr.leave_balance_policy_has_exact_keys(v_basis, ARRAY['kind','holiday_treatment'])
        OR v_basis->>'kind' IS DISTINCT FROM 'scheduled_work_day'
        OR v_basis->>'holiday_treatment' IS NULL
        OR v_basis->>'holiday_treatment' NOT IN ('count','exclude_company_holidays') THEN
        RETURN false;
      END IF;
    ELSE
      RETURN false;
    END IF;

    IF v_rule->>'proration' IS NULL
      OR v_rule->>'proration' NOT IN ('none','eligible_days') THEN
      RETURN false;
    END IF;

    v_rounding := v_rule->'rounding';
    v_mode := v_rounding->>'mode';
    v_number := v_rounding->>'scale';
    IF NOT hr.leave_balance_policy_has_exact_keys(v_rounding, ARRAY['mode','scale'])
      OR v_mode IS NULL
      OR v_mode NOT IN ('down','half_up','half_even','up')
      OR jsonb_typeof(v_rounding->'scale') IS DISTINCT FROM 'number'
      OR COALESCE(v_number, '') !~ '^(0|[1-9][0-9]*)$'
      OR v_number::numeric > 6 THEN
      RETURN false;
    END IF;

    v_carryover := v_rule->'carryover';
    v_mode := v_carryover->>'mode';
    IF jsonb_typeof(v_carryover) IS DISTINCT FROM 'object' OR v_mode IS NULL THEN
      RETURN false;
    ELSIF v_mode = 'all' THEN
      -- In particular, never accept malformed extra fields with mode=all.
      IF NOT hr.leave_balance_policy_has_exact_keys(v_carryover, ARRAY['mode']) THEN
        RETURN false;
      END IF;
    ELSIF v_mode = 'none' THEN
      IF NOT hr.leave_balance_policy_has_exact_keys(v_carryover, ARRAY['mode','reset_anchor'])
        OR v_carryover->>'reset_anchor' IS NULL
        OR v_carryover->>'reset_anchor' NOT IN ('calendar_year','calendar_month','policy_year','custom_period') THEN
        RETURN false;
      END IF;
    ELSIF v_mode = 'capped' THEN
      IF NOT hr.leave_balance_policy_has_exact_keys(v_carryover, ARRAY['mode','maximum_units','reset_anchor'])
        OR jsonb_typeof(v_carryover->'maximum_units') IS DISTINCT FROM 'string'
        OR COALESCE(v_carryover->>'maximum_units','') !~ '^(0|[1-9][0-9]{0,17})(\.[0-9]{1,6})?$'
        OR v_carryover->>'reset_anchor' IS NULL
        OR v_carryover->>'reset_anchor' NOT IN ('calendar_year','calendar_month','policy_year','custom_period') THEN
        RETURN false;
      END IF;
    ELSE
      RETURN false;
    END IF;

    v_expiry := v_rule->'expiry';
    v_mode := v_expiry->>'mode';
    IF jsonb_typeof(v_expiry) IS DISTINCT FROM 'object' OR v_mode IS NULL THEN
      RETURN false;
    ELSIF v_mode = 'none' THEN
      IF NOT hr.leave_balance_policy_has_exact_keys(v_expiry, ARRAY['mode']) THEN
        RETURN false;
      END IF;
    ELSIF v_mode = 'after_days' THEN
      v_number := v_expiry->>'days';
      IF NOT hr.leave_balance_policy_has_exact_keys(v_expiry, ARRAY['mode','days'])
        OR jsonb_typeof(v_expiry->'days') IS DISTINCT FROM 'number'
        OR COALESCE(v_number, '') !~ '^[1-9][0-9]*$'
        OR v_number::numeric > 36500 THEN
        RETURN false;
      END IF;
    ELSE
      RETURN false;
    END IF;

    v_cap := v_rule->'balance_cap';
    v_mode := v_cap->>'mode';
    IF jsonb_typeof(v_cap) IS DISTINCT FROM 'object' OR v_mode IS NULL THEN
      RETURN false;
    ELSIF v_mode = 'unlimited' THEN
      IF NOT hr.leave_balance_policy_has_exact_keys(v_cap, ARRAY['mode']) THEN
        RETURN false;
      END IF;
    ELSIF v_mode = 'maximum_balance' THEN
      IF NOT hr.leave_balance_policy_has_exact_keys(v_cap, ARRAY['mode','maximum_units'])
        OR jsonb_typeof(v_cap->'maximum_units') IS DISTINCT FROM 'string'
        OR COALESCE(v_cap->>'maximum_units','') !~ '^(0|[1-9][0-9]{0,17})(\.[0-9]{1,6})?$' THEN
        RETURN false;
      END IF;
    ELSE
      RETURN false;
    END IF;

    v_negative := v_rule->'negative_balance';
    v_mode := v_negative->>'mode';
    IF jsonb_typeof(v_negative) IS DISTINCT FROM 'object' OR v_mode IS NULL THEN
      RETURN false;
    ELSIF v_mode = 'forbidden' THEN
      IF NOT hr.leave_balance_policy_has_exact_keys(v_negative, ARRAY['mode']) THEN
        RETURN false;
      END IF;
    ELSIF v_mode = 'capped' THEN
      IF NOT hr.leave_balance_policy_has_exact_keys(v_negative, ARRAY['mode','maximum_debt'])
        OR jsonb_typeof(v_negative->'maximum_debt') IS DISTINCT FROM 'string'
        OR COALESCE(v_negative->>'maximum_debt','') !~ '^-?(0|[1-9][0-9]{0,17})(\.[0-9]{1,6})?$'
        OR left(v_negative->>'maximum_debt',1) = '-'
          AND regexp_replace(v_negative->>'maximum_debt','[.]','','g') ~ '^0+$' THEN
        RETURN false;
      END IF;
    ELSE
      RETURN false;
    END IF;
  END LOOP;

  RETURN true;
EXCEPTION WHEN others THEN
  RETURN false;
END
$function$;

ALTER TABLE hr.company_leave_balance_policy
  ADD CONSTRAINT company_leave_balance_policy_configuration_canonical
  CHECK (hr.leave_balance_policy_is_canonical(configuration, effective_from))
  NOT VALID;

COMMENT ON CONSTRAINT company_leave_balance_policy_configuration_canonical
  ON hr.company_leave_balance_policy IS
  'Enforces canonical version 1 leave balance policy JSON on new or changed rows; pre-existing rows are not retroactively rewritten.';
