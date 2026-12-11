-- Add the F13 scope binding directly to each F10 reference. New references
-- cannot be inserted without a request, opaque purpose key, and operation
-- scope. Existing rows remain NULL and are deliberately unusable: the NOT
-- VALID check still applies to inserts/updates, including one-use consumption.
-- Future T090 code must derive operation_id and purpose_key from trusted server
-- context. This migration defines no legal purpose vocabulary, retention,
-- token issuance, resolver/API, or grants. Consent notice version remains
-- reachable through the reference's existing consent_id.

ALTER TABLE hr.recruitment_candidate_identity_reference
  ADD COLUMN request_id uuid,
  ADD COLUMN purpose_key text,
  ADD COLUMN operation_id uuid;

ALTER TABLE hr.recruitment_candidate_identity_reference
  ADD CONSTRAINT recruitment_candidate_identity_reference_scope_required
    CHECK (request_id IS NOT NULL
      AND purpose_key IS NOT NULL
      AND purpose_key<>''
      AND purpose_key=btrim(purpose_key)
      AND operation_id IS NOT NULL) NOT VALID,
  ADD CONSTRAINT recruitment_candidate_identity_reference_request_fk
    FOREIGN KEY(company_id,request_id)
    REFERENCES hr.recruitment_request(company_id,id) NOT VALID,
  ADD CONSTRAINT recruitment_candidate_identity_reference_company_operation_key
    UNIQUE(company_id,operation_id);

CREATE INDEX recruitment_candidate_identity_reference_request_idx
  ON hr.recruitment_candidate_identity_reference(company_id,request_id);

CREATE FUNCTION hr.guard_recruitment_candidate_identity_reference_scope()
RETURNS trigger LANGUAGE plpgsql
SET search_path=pg_catalog AS $$
BEGIN
  IF NEW.request_id IS DISTINCT FROM OLD.request_id
      OR NEW.purpose_key IS DISTINCT FROM OLD.purpose_key
      OR NEW.operation_id IS DISTINCT FROM OLD.operation_id THEN
    RAISE EXCEPTION 'candidate reference scope binding is immutable';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_recruitment_candidate_identity_reference_scope()
  FROM PUBLIC,hr_app;
CREATE TRIGGER recruitment_candidate_identity_reference_scope_guard
  BEFORE UPDATE ON hr.recruitment_candidate_identity_reference
  FOR EACH ROW EXECUTE FUNCTION
    hr.guard_recruitment_candidate_identity_reference_scope();

-- Keep migration 165's ENABLE/FORCE RLS, restrictive deny-all policy, and
-- revoked application privileges in place. No activation grants are added.
