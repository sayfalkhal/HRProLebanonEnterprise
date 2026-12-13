CREATE TABLE hr.employee_eos_policy_source_version (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES hr.company(id),
  source_version integer NOT NULL CHECK (source_version > 0),
  source_title text NOT NULL CHECK (
    length(trim(source_title)) BETWEEN 1 AND 300),
  jurisdiction_reference text NOT NULL CHECK (
    length(trim(jurisdiction_reference)) BETWEEN 1 AND 240),
  source_reference text NOT NULL CHECK (
    length(trim(source_reference)) BETWEEN 1 AND 1024
    AND source_reference !~ '[[:cntrl:]]'),
  source_published_on date,
  effective_from date NOT NULL,
  effective_to date,
  content_sha256 text CHECK (
    content_sha256 IS NULL OR content_sha256 ~ '^[a-fA-F0-9]{64}$'),
  verification_status text NOT NULL DEFAULT 'unverified'
    CHECK (verification_status='unverified'),
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  operation_id uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(company_id,id),
  UNIQUE(company_id,source_version),
  CHECK (effective_to IS NULL OR effective_to>=effective_from)
);

CREATE INDEX employee_eos_policy_source_version_idx
  ON hr.employee_eos_policy_source_version(company_id,source_version DESC);

ALTER TABLE hr.employee_eos_policy_source_version ENABLE ROW LEVEL SECURITY;
CREATE POLICY employee_eos_policy_source_read
  ON hr.employee_eos_policy_source_version FOR SELECT
  USING (hr.can_access(company_id,'employee.read_sensitive'));
CREATE POLICY employee_eos_policy_source_append
  ON hr.employee_eos_policy_source_version FOR INSERT
  WITH CHECK (created_by=hr.actor_id()
    AND hr.can_access(company_id,'employee.manage')
    AND hr.can_access(company_id,'employee.read_sensitive'));

CREATE FUNCTION hr.guard_employee_eos_policy_source_version()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
DECLARE
  expected_version integer;
BEGIN
  IF NEW.created_by IS DISTINCT FROM hr.actor_id()
    OR NEW.operation_id IS DISTINCT FROM
      NULLIF(current_setting('hr.operation_id',true),'')::uuid
    OR NEW.verification_status IS DISTINCT FROM 'unverified'
    OR NOT hr.can_access(NEW.company_id,'employee.manage')
    OR NOT hr.can_access(NEW.company_id,'employee.read_sensitive') THEN
    RAISE EXCEPTION 'EOS policy source access denied' USING ERRCODE='42501';
  END IF;
  PERFORM pg_advisory_xact_lock(
    pg_catalog.hashtextextended(NEW.company_id::text,0));
  PERFORM 1 FROM hr.company c
  WHERE c.id=NEW.company_id AND c.archived_at IS NULL;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'EOS policy source company unavailable' USING ERRCODE='P0409';
  END IF;
  SELECT COALESCE(MAX(source_version),0)+1 INTO expected_version
  FROM hr.employee_eos_policy_source_version
  WHERE company_id=NEW.company_id;
  IF NEW.source_version IS DISTINCT FROM expected_version THEN
    RAISE EXCEPTION 'EOS policy source version conflict' USING ERRCODE='P0409';
  END IF;
  NEW.created_at=transaction_timestamp();
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_employee_eos_policy_source_version() FROM PUBLIC;
CREATE TRIGGER employee_eos_policy_source_version_guard
  BEFORE INSERT ON hr.employee_eos_policy_source_version
  FOR EACH ROW EXECUTE FUNCTION hr.guard_employee_eos_policy_source_version();

CREATE FUNCTION hr.prevent_employee_eos_policy_source_version_mutation()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
BEGIN
  RAISE EXCEPTION 'EOS policy source versions are append only'
    USING ERRCODE='42501';
END
$$;
REVOKE ALL ON FUNCTION hr.prevent_employee_eos_policy_source_version_mutation()
  FROM PUBLIC;
CREATE TRIGGER employee_eos_policy_source_version_immutable
  BEFORE UPDATE OR DELETE ON hr.employee_eos_policy_source_version
  FOR EACH ROW EXECUTE FUNCTION hr.prevent_employee_eos_policy_source_version_mutation();

REVOKE UPDATE,DELETE ON hr.employee_eos_policy_source_version FROM PUBLIC;
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='hrpro_api') THEN
    EXECUTE 'GRANT SELECT,INSERT ON hr.employee_eos_policy_source_version TO hrpro_api';
    EXECUTE 'REVOKE UPDATE,DELETE ON hr.employee_eos_policy_source_version FROM hrpro_api';
  END IF;
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='hr_dev_api') THEN
    EXECUTE 'GRANT SELECT,INSERT ON hr.employee_eos_policy_source_version TO hr_dev_api';
    EXECUTE 'REVOKE UPDATE,DELETE ON hr.employee_eos_policy_source_version FROM hr_dev_api';
  END IF;
END
$$;
