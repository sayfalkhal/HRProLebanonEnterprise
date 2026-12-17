-- New policy versions must state whether leave consumes balance. Existing
-- rows are intentionally not rewritten: NOT VALID preserves their historical
-- readability while enforcing this shape for every new or changed row.
--
-- Forward dependency: before T052 migration 163 is merged or any migration is
-- executed, reserved migration 179 must update the canonical validator to
-- allow the explicit top-level consumes_balance key while retaining support
-- for legacy rows. This check does not replace or relax that validator.
ALTER TABLE hr.company_leave_balance_policy
  ADD CONSTRAINT company_leave_balance_policy_consumption_explicit
  CHECK (
    (CASE
      WHEN jsonb_typeof(configuration) = 'object' THEN
        CASE
          WHEN configuration ?& ARRAY['schema_version','rules','consumes_balance']
            AND configuration - ARRAY['schema_version','rules','consumes_balance'] = '{}'::jsonb
          THEN CASE
            WHEN jsonb_typeof(configuration->'schema_version') = 'number'
              AND jsonb_typeof(configuration->'rules') = 'array'
              AND jsonb_typeof(configuration->'consumes_balance') = 'boolean'
            THEN configuration->>'schema_version' = '1'
              AND CASE configuration->>'consumes_balance'
                WHEN 'true' THEN jsonb_array_length(configuration->'rules') > 0
                WHEN 'false' THEN jsonb_array_length(configuration->'rules') = 0
                ELSE false
              END
            ELSE false
          END
          ELSE false
        END
      ELSE false
    END) IS TRUE
  ) NOT VALID;
