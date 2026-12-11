-- F19 remains unavailable until an explicit approved confidentiality contract
-- exists for the employee's exact company and branch. This migration grants no
-- interview permissions and creates no retention or visibility defaults.
CREATE TABLE hr.employee_exit_interview_confidentiality_contract (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES hr.company(id),
  branch_id uuid,
  contract_reference text NOT NULL CHECK (
    length(trim(contract_reference)) BETWEEN 1 AND 256
  ),
  contract_version text NOT NULL CHECK (
    length(trim(contract_version)) BETWEEN 1 AND 128
  ),
  read_permission text NOT NULL CHECK (
    read_permission='employee.exit_interview.read'
  ),
  write_permission text NOT NULL CHECK (
    write_permission='employee.exit_interview.write'
  ),
  approve_permission text NOT NULL CHECK (
    approve_permission='employee.exit_interview.approve'
  ),
  approved_by uuid NOT NULL REFERENCES hr.app_user(id),
  approved_at timestamptz NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  FOREIGN KEY(company_id,branch_id) REFERENCES hr.branch(company_id,id)
);
CREATE UNIQUE INDEX employee_exit_interview_contract_company_idx
  ON hr.employee_exit_interview_confidentiality_contract(company_id)
  WHERE branch_id IS NULL;
CREATE UNIQUE INDEX employee_exit_interview_contract_branch_idx
  ON hr.employee_exit_interview_confidentiality_contract(company_id,branch_id)
  WHERE branch_id IS NOT NULL;
ALTER TABLE hr.employee_exit_interview_confidentiality_contract ENABLE ROW LEVEL SECURITY;
CREATE POLICY employee_exit_interview_contract_read
  ON hr.employee_exit_interview_confidentiality_contract FOR SELECT USING (
    approved_at IS NOT NULL AND approved_by IS NOT NULL
  );
-- Contract rows are provisioned by an owner-controlled path outside the
-- employee API. No application role receives write or direct read access.
REVOKE ALL ON hr.employee_exit_interview_confidentiality_contract FROM PUBLIC;

CREATE FUNCTION hr.audit_employee_exit_interview_contract_approval()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
BEGIN
  IF NEW.approved_by IS DISTINCT FROM hr.actor_id()
    OR NOT EXISTS (SELECT 1 FROM hr.app_user u
      WHERE u.id=hr.actor_id() AND u.disabled_at IS NULL) THEN
    RAISE EXCEPTION 'exit interview contract approver mismatch' USING ERRCODE='42501';
  END IF;
  INSERT INTO hr.audit_event(company_id,user_id,action,resource_id,details)
    VALUES(NEW.company_id,NEW.approved_by,
      'employee.exit_interview.confidentiality_contract_approved',NEW.id,
      jsonb_build_object('contract_id',NEW.id,'branch_id',NEW.branch_id));
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.audit_employee_exit_interview_contract_approval() FROM PUBLIC;
CREATE TRIGGER employee_exit_interview_contract_audit
  AFTER INSERT ON hr.employee_exit_interview_confidentiality_contract
  FOR EACH ROW EXECUTE FUNCTION hr.audit_employee_exit_interview_contract_approval();

CREATE FUNCTION hr.employee_exit_interview_contract_is_approved(
  p_company_id uuid,p_branch_id uuid
) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
  SELECT p_company_id IS NOT NULL AND EXISTS (
    SELECT 1 FROM hr.employee_exit_interview_confidentiality_contract c
    WHERE c.company_id=p_company_id
      AND c.branch_id IS NOT DISTINCT FROM p_branch_id
      AND c.approved_by IS NOT NULL AND c.approved_at IS NOT NULL
      AND length(trim(c.contract_reference))>0
      AND length(trim(c.contract_version))>0
      AND c.read_permission='employee.exit_interview.read'
      AND c.write_permission='employee.exit_interview.write'
      AND c.approve_permission='employee.exit_interview.approve'
  )
$$;
REVOKE ALL ON FUNCTION hr.employee_exit_interview_contract_is_approved(uuid,uuid) FROM PUBLIC;

CREATE FUNCTION hr.employee_exit_interview_employee_branch_matches(
  p_company_id uuid,p_employee_id uuid,p_branch_id uuid
) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
  SELECT EXISTS (SELECT 1 FROM hr.employee e
    WHERE e.company_id=p_company_id AND e.id=p_employee_id
      AND e.branch_id IS NOT DISTINCT FROM p_branch_id)
$$;
REVOKE ALL ON FUNCTION hr.employee_exit_interview_employee_branch_matches(uuid,uuid,uuid) FROM PUBLIC;

CREATE TABLE hr.employee_exit_interview_version (
  company_id uuid NOT NULL REFERENCES hr.company(id),
  interview_id uuid NOT NULL,
  version integer NOT NULL CHECK (version>0),
  branch_id uuid,
  employee_id uuid NOT NULL,
  status text NOT NULL CHECK (status IN ('draft','submitted','approved','rejected')),
  answers_ciphertext bytea NOT NULL CHECK (
    octet_length(answers_ciphertext) BETWEEN 32 AND 32768
  ),
  operation_id uuid NOT NULL,
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,interview_id,version),
  UNIQUE(company_id,created_by,operation_id),
  FOREIGN KEY(company_id,employee_id) REFERENCES hr.employee(company_id,id),
  FOREIGN KEY(company_id,branch_id) REFERENCES hr.branch(company_id,id)
);
CREATE INDEX employee_exit_interview_employee_idx
  ON hr.employee_exit_interview_version(company_id,employee_id,interview_id,version DESC);
ALTER TABLE hr.employee_exit_interview_version ENABLE ROW LEVEL SECURITY;
CREATE POLICY employee_exit_interview_version_read
  ON hr.employee_exit_interview_version FOR SELECT USING (
    hr.employee_exit_interview_contract_is_approved(company_id,branch_id)
    AND hr.employee_exit_interview_employee_branch_matches(
      company_id,employee_id,branch_id)
    AND (hr.employee_has_access(company_id,employee_id,'employee.exit_interview.read')
      OR hr.employee_has_access(company_id,employee_id,'employee.exit_interview.write')
      OR hr.employee_has_access(company_id,employee_id,'employee.exit_interview.approve'))
    AND hr.employee_has_access(company_id,employee_id,'employee.read_sensitive')
  );
CREATE POLICY employee_exit_interview_version_append
  ON hr.employee_exit_interview_version FOR INSERT WITH CHECK (
    created_by=hr.actor_id()
    AND hr.employee_exit_interview_contract_is_approved(company_id,branch_id)
    AND hr.employee_exit_interview_employee_branch_matches(
      company_id,employee_id,branch_id)
    AND hr.employee_has_access(company_id,employee_id,'employee.read_sensitive')
    AND hr.employee_has_access(company_id,employee_id,
      CASE WHEN status IN ('approved','rejected')
        THEN 'employee.exit_interview.approve'
        ELSE 'employee.exit_interview.write' END)
  );

CREATE FUNCTION hr.guard_employee_exit_interview_version()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
DECLARE
  employee_branch uuid;
  previous_version integer;
  previous_status text;
  previous_actor uuid;
  previous_employee uuid;
  previous_branch uuid;
BEGIN
  IF NEW.created_by IS DISTINCT FROM hr.actor_id() THEN
    RAISE EXCEPTION 'exit interview actor mismatch' USING ERRCODE='42501';
  END IF;
  SELECT e.branch_id INTO employee_branch FROM hr.employee e
    WHERE e.company_id=NEW.company_id AND e.id=NEW.employee_id
    FOR UPDATE;
  IF NOT FOUND OR employee_branch IS DISTINCT FROM NEW.branch_id
    OR NOT hr.employee_exit_interview_contract_is_approved(
      NEW.company_id,NEW.branch_id)
    OR NOT hr.employee_has_access(
      NEW.company_id,NEW.employee_id,'employee.read_sensitive') THEN
    RAISE EXCEPTION 'exit interview scope unavailable' USING ERRCODE='42501';
  END IF;

  SELECT v.version,v.status,v.created_by,v.employee_id,v.branch_id
    INTO previous_version,previous_status,previous_actor,previous_employee,previous_branch
    FROM hr.employee_exit_interview_version v
    WHERE v.company_id=NEW.company_id AND v.interview_id=NEW.interview_id
    ORDER BY v.version DESC LIMIT 1;
  IF NOT FOUND THEN
    IF NEW.version<>1 OR NEW.status<>'draft'
      OR NOT hr.employee_has_access(NEW.company_id,NEW.employee_id,
        'employee.exit_interview.write') THEN
      RAISE EXCEPTION 'exit interview must begin as draft' USING ERRCODE='P0409';
    END IF;
  ELSE
    IF NEW.version<>previous_version+1
      OR NEW.employee_id IS DISTINCT FROM previous_employee
      OR NEW.branch_id IS DISTINCT FROM previous_branch THEN
      RAISE EXCEPTION 'exit interview version conflict' USING ERRCODE='P0409';
    END IF;
    IF previous_status='draft' AND NEW.status IN ('draft','submitted') THEN
      IF NEW.created_by IS DISTINCT FROM previous_actor
        OR NOT hr.employee_has_access(NEW.company_id,NEW.employee_id,
          'employee.exit_interview.write') THEN
        RAISE EXCEPTION 'exit interview author required' USING ERRCODE='42501';
      END IF;
    ELSIF previous_status='submitted' AND NEW.status IN ('approved','rejected') THEN
      IF NEW.created_by IS NOT DISTINCT FROM previous_actor
        OR NOT hr.employee_has_access(NEW.company_id,NEW.employee_id,
          'employee.exit_interview.approve') THEN
        RAISE EXCEPTION 'independent exit interview approval required' USING ERRCODE='42501';
      END IF;
    ELSE
      RAISE EXCEPTION 'exit interview transition conflict' USING ERRCODE='P0409';
    END IF;
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_employee_exit_interview_version() FROM PUBLIC;
CREATE TRIGGER employee_exit_interview_version_guard
  BEFORE INSERT ON hr.employee_exit_interview_version
  FOR EACH ROW EXECUTE FUNCTION hr.guard_employee_exit_interview_version();

CREATE FUNCTION hr.prevent_employee_exit_interview_version_mutation()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
BEGIN
  RAISE EXCEPTION 'exit interview versions are append only' USING ERRCODE='42501';
END
$$;
REVOKE ALL ON FUNCTION hr.prevent_employee_exit_interview_version_mutation() FROM PUBLIC;
CREATE TRIGGER employee_exit_interview_contract_immutable
  BEFORE UPDATE OR DELETE ON hr.employee_exit_interview_confidentiality_contract
  FOR EACH ROW EXECUTE FUNCTION hr.prevent_employee_exit_interview_version_mutation();
CREATE TRIGGER employee_exit_interview_version_immutable
  BEFORE UPDATE OR DELETE ON hr.employee_exit_interview_version
  FOR EACH ROW EXECUTE FUNCTION hr.prevent_employee_exit_interview_version_mutation();

ALTER TABLE hr.employee_exit_interview_version FORCE ROW LEVEL SECURITY;

REVOKE UPDATE,DELETE ON hr.employee_exit_interview_version FROM PUBLIC;
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='hrpro_api') THEN
    EXECUTE 'REVOKE ALL ON hr.employee_exit_interview_confidentiality_contract FROM hrpro_api';
    EXECUTE 'GRANT SELECT,INSERT ON hr.employee_exit_interview_version TO hrpro_api';
    EXECUTE 'REVOKE UPDATE,DELETE ON hr.employee_exit_interview_version FROM hrpro_api';
    EXECUTE 'GRANT EXECUTE ON FUNCTION hr.employee_exit_interview_contract_is_approved(uuid,uuid) TO hrpro_api';
    EXECUTE 'GRANT EXECUTE ON FUNCTION hr.employee_exit_interview_employee_branch_matches(uuid,uuid,uuid) TO hrpro_api';
  END IF;
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='hr_dev_api') THEN
    EXECUTE 'REVOKE ALL ON hr.employee_exit_interview_confidentiality_contract FROM hr_dev_api';
    EXECUTE 'GRANT SELECT,INSERT ON hr.employee_exit_interview_version TO hr_dev_api';
    EXECUTE 'REVOKE UPDATE,DELETE ON hr.employee_exit_interview_version FROM hr_dev_api';
    EXECUTE 'GRANT EXECUTE ON FUNCTION hr.employee_exit_interview_contract_is_approved(uuid,uuid) TO hr_dev_api';
    EXECUTE 'GRANT EXECUTE ON FUNCTION hr.employee_exit_interview_employee_branch_matches(uuid,uuid,uuid) TO hr_dev_api';
  END IF;
END
$$;
