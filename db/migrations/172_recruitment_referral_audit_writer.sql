-- Dedicated least-privilege owner for the T088 AFTER audit trigger.
-- This role is not a login, cannot bypass RLS, and is not granted to the
-- application roles. It can append only the event columns supplied by the
-- trusted trigger function.
--
-- The T088 restrictive activation gate on recruitment_referral_event remains
-- USING(false)/WITH CHECK(false), so this policy does not open event writes.
-- A later, separately approved integration migration must replace that gate
-- before referral writes can succeed.

CREATE ROLE hr_recruitment_referral_audit_writer
  NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOINHERIT NOBYPASSRLS;

-- Ownership changes require CREATE on the schema. Keep only USAGE for the
-- trigger function after ownership has been transferred.
GRANT USAGE, CREATE ON SCHEMA hr
  TO hr_recruitment_referral_audit_writer;
GRANT EXECUTE ON FUNCTION hr.actor_id()
  TO hr_recruitment_referral_audit_writer;

GRANT INSERT (
  company_id,
  referral_id,
  version,
  event_type,
  actor_id,
  operation_id
) ON hr.recruitment_referral_event
  TO hr_recruitment_referral_audit_writer;

CREATE POLICY recruitment_referral_event_audit_writer_insert
  ON hr.recruitment_referral_event
  AS PERMISSIVE
  FOR INSERT
  TO hr_recruitment_referral_audit_writer
  WITH CHECK (
    actor_id=hr.actor_id()
    AND operation_id=
      NULLIF(current_setting('hr.operation_id',true),'')::uuid
  );

ALTER FUNCTION hr.audit_recruitment_referral_after_write()
  OWNER TO hr_recruitment_referral_audit_writer;

-- Trigger invocation does not require application EXECUTE rights.
REVOKE ALL ON FUNCTION hr.audit_recruitment_referral_after_write()
  FROM PUBLIC,hr_app;

REVOKE CREATE ON SCHEMA hr
  FROM hr_recruitment_referral_audit_writer;
