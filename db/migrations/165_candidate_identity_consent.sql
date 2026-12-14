-- F10 candidate identity and consent evidence scaffold.
-- Candidate PII, consent text, purpose, controller, and retention are deliberately
-- absent. No application role can read or write these tables until a separate
-- owner-approved activation defines those terms.

CREATE TABLE hr.recruitment_candidate_identity (
  candidate_identity_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES hr.company(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(company_id,candidate_identity_id)
);

CREATE TABLE hr.recruitment_candidate_consent (
  consent_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL,
  candidate_identity_id uuid NOT NULL,
  consent_version text NOT NULL CHECK (btrim(consent_version)<>''),
  accepted_at timestamptz NOT NULL,
  recorded_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(company_id,consent_id),
  UNIQUE(company_id,candidate_identity_id,consent_id),
  FOREIGN KEY(company_id,candidate_identity_id)
    REFERENCES hr.recruitment_candidate_identity(company_id,candidate_identity_id)
);
CREATE INDEX recruitment_candidate_consent_identity_idx
  ON hr.recruitment_candidate_consent(company_id,candidate_identity_id,accepted_at DESC);

-- F10 may issue an opaque, one-use reference for F13 only after consent evidence
-- exists. Store only its SHA-256 digest. No token issuance or resolution path is
-- enabled by this schema migration.
CREATE TABLE hr.recruitment_candidate_identity_reference (
  reference_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL,
  candidate_identity_id uuid NOT NULL,
  consent_id uuid NOT NULL,
  reference_digest text NOT NULL UNIQUE
    CHECK (reference_digest ~ '^[a-f0-9]{64}$'),
  issued_at timestamptz NOT NULL DEFAULT now(),
  consumed_at timestamptz,
  CHECK (consumed_at IS NULL OR consumed_at>=issued_at),
  UNIQUE(company_id,reference_id),
  FOREIGN KEY(company_id,candidate_identity_id,consent_id)
    REFERENCES hr.recruitment_candidate_consent(
      company_id,candidate_identity_id,consent_id)
);
CREATE INDEX recruitment_candidate_identity_reference_identity_idx
  ON hr.recruitment_candidate_identity_reference(company_id,candidate_identity_id,issued_at DESC);

CREATE FUNCTION hr.guard_recruitment_candidate_identity_immutable()
RETURNS trigger LANGUAGE plpgsql
SET search_path=pg_catalog AS $$
BEGIN
  RAISE EXCEPTION 'candidate identity is immutable';
END
$$;
REVOKE ALL ON FUNCTION hr.guard_recruitment_candidate_identity_immutable() FROM PUBLIC,hr_app;
CREATE TRIGGER recruitment_candidate_identity_immutable
  BEFORE UPDATE OR DELETE ON hr.recruitment_candidate_identity
  FOR EACH ROW EXECUTE FUNCTION hr.guard_recruitment_candidate_identity_immutable();

CREATE FUNCTION hr.guard_recruitment_candidate_consent_append_only()
RETURNS trigger LANGUAGE plpgsql
SET search_path=pg_catalog AS $$
BEGIN
  RAISE EXCEPTION 'candidate consent is append-only';
END
$$;
REVOKE ALL ON FUNCTION hr.guard_recruitment_candidate_consent_append_only() FROM PUBLIC,hr_app;
CREATE TRIGGER recruitment_candidate_consent_append_only
  BEFORE UPDATE OR DELETE ON hr.recruitment_candidate_consent
  FOR EACH ROW EXECUTE FUNCTION hr.guard_recruitment_candidate_consent_append_only();

CREATE FUNCTION hr.guard_recruitment_candidate_identity_reference()
RETURNS trigger LANGUAGE plpgsql
SET search_path=pg_catalog AS $$
BEGIN
  IF TG_OP='DELETE' THEN
    RAISE EXCEPTION 'candidate reference may only be consumed once';
  END IF;
  IF OLD.consumed_at IS NULL
    AND NEW.consumed_at IS NOT NULL
    AND NEW.reference_id=OLD.reference_id
    AND NEW.company_id=OLD.company_id
    AND NEW.candidate_identity_id=OLD.candidate_identity_id
    AND NEW.consent_id=OLD.consent_id
    AND NEW.reference_digest=OLD.reference_digest
    AND NEW.issued_at=OLD.issued_at THEN
    RETURN NEW;
  END IF;
  RAISE EXCEPTION 'candidate reference may only be consumed once';
END
$$;
REVOKE ALL ON FUNCTION hr.guard_recruitment_candidate_identity_reference() FROM PUBLIC,hr_app;
CREATE TRIGGER recruitment_candidate_identity_reference_guard
  BEFORE UPDATE OR DELETE ON hr.recruitment_candidate_identity_reference
  FOR EACH ROW EXECUTE FUNCTION hr.guard_recruitment_candidate_identity_reference();

-- Explicit deny gate: table ownership or broad existing recruitment grants do
-- not make identity/consent data available before a separate legal approval.
ALTER TABLE hr.recruitment_candidate_identity ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.recruitment_candidate_identity FORCE ROW LEVEL SECURITY;
CREATE POLICY recruitment_candidate_identity_legal_gate
  ON hr.recruitment_candidate_identity AS RESTRICTIVE
  FOR ALL USING (false) WITH CHECK (false);
REVOKE ALL PRIVILEGES ON TABLE hr.recruitment_candidate_identity FROM PUBLIC,hr_app;

ALTER TABLE hr.recruitment_candidate_consent ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.recruitment_candidate_consent FORCE ROW LEVEL SECURITY;
CREATE POLICY recruitment_candidate_consent_legal_gate
  ON hr.recruitment_candidate_consent AS RESTRICTIVE
  FOR ALL USING (false) WITH CHECK (false);
REVOKE ALL PRIVILEGES ON TABLE hr.recruitment_candidate_consent FROM PUBLIC,hr_app;

ALTER TABLE hr.recruitment_candidate_identity_reference ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.recruitment_candidate_identity_reference FORCE ROW LEVEL SECURITY;
CREATE POLICY recruitment_candidate_identity_reference_legal_gate
  ON hr.recruitment_candidate_identity_reference AS RESTRICTIVE
  FOR ALL USING (false) WITH CHECK (false);
REVOKE ALL PRIVILEGES ON TABLE hr.recruitment_candidate_identity_reference FROM PUBLIC,hr_app;
