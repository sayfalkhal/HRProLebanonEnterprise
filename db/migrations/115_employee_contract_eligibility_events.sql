-- Explicit effective-dated source for F28 contract eligibility selectors.
-- Depends on migration 113 and reserved migration 114 in the B010 chain.
CREATE TABLE hr.employee_contract_eligibility_event (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  company_id uuid NOT NULL,
  employee_id uuid NOT NULL,
  contract_id uuid NOT NULL,
  event_version integer NOT NULL CHECK (event_version > 0),
  effective_on date NOT NULL,
  eligibility text NOT NULL CHECK (eligibility IN ('eligible','ineligible')),
  operation_id uuid NOT NULL,
  actor_id uuid NOT NULL REFERENCES hr.app_user(id),
  recorded_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(company_id,employee_id,contract_id,event_version),
  UNIQUE(company_id,employee_id,contract_id,effective_on),
  UNIQUE(company_id,actor_id,operation_id),
  FOREIGN KEY(company_id,employee_id,contract_id)
    REFERENCES hr.employee_contract(company_id,employee_id,id),
  FOREIGN KEY(company_id,employee_id)
    REFERENCES hr.employee(company_id,id)
);
CREATE INDEX employee_contract_eligibility_as_of_idx
  ON hr.employee_contract_eligibility_event(
    company_id,employee_id,contract_id,effective_on DESC,event_version DESC);

ALTER TABLE hr.employee_contract_eligibility_event ENABLE ROW LEVEL SECURITY;
CREATE POLICY employee_contract_eligibility_read
  ON hr.employee_contract_eligibility_event FOR SELECT USING (
    hr.employee_has_access(company_id,employee_id,'employee.read_sensitive'));
CREATE POLICY employee_contract_eligibility_append
  ON hr.employee_contract_eligibility_event FOR INSERT WITH CHECK (
    actor_id=hr.actor_id()
    AND hr.employee_has_access(company_id,employee_id,'employee.manage')
    AND hr.employee_has_access(company_id,employee_id,'employee.read_sensitive'));

CREATE FUNCTION hr.guard_employee_contract_eligibility_event()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
DECLARE
  contract_start date;
  contract_end date;
  employee_archived timestamptz;
  current_version integer;
  latest_effective_on date;
BEGIN
  IF NEW.actor_id IS DISTINCT FROM hr.actor_id()
      OR NEW.operation_id IS DISTINCT FROM NULLIF(
        current_setting('hr.operation_id',true),'')::uuid THEN
    RAISE EXCEPTION 'contract eligibility actor or operation mismatch'
      USING ERRCODE='P0409';
  END IF;
  IF NOT hr.employee_has_access(
        NEW.company_id,NEW.employee_id,'employee.manage')
      OR NOT hr.employee_has_access(
        NEW.company_id,NEW.employee_id,'employee.read_sensitive') THEN
    RAISE EXCEPTION 'contract eligibility access denied'
      USING ERRCODE='42501';
  END IF;
  SELECT c.starts_on,c.ends_on,e.archived_at
    INTO contract_start,contract_end,employee_archived
  FROM hr.employee_contract c
  JOIN hr.employee e
    ON e.company_id=c.company_id AND e.id=c.employee_id
  WHERE c.company_id=NEW.company_id AND c.employee_id=NEW.employee_id
    AND c.id=NEW.contract_id
  FOR UPDATE OF c,e;
  IF NOT FOUND OR employee_archived IS NOT NULL THEN
    RAISE EXCEPTION 'contract eligibility target unavailable'
      USING ERRCODE='P0409';
  END IF;
  IF NEW.effective_on<contract_start
      OR (contract_end IS NOT NULL AND NEW.effective_on>contract_end) THEN
    RAISE EXCEPTION 'contract eligibility date outside contract interval'
      USING ERRCODE='23514';
  END IF;
  SELECT COALESCE(max(event_version),0),max(effective_on)
    INTO current_version,latest_effective_on
  FROM hr.employee_contract_eligibility_event
  WHERE company_id=NEW.company_id AND employee_id=NEW.employee_id
    AND contract_id=NEW.contract_id;
  IF NEW.event_version<>current_version+1
      OR (latest_effective_on IS NOT NULL
        AND NEW.effective_on<=latest_effective_on) THEN
    RAISE EXCEPTION 'contract eligibility event sequence conflict'
      USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_employee_contract_eligibility_event() FROM PUBLIC;
CREATE TRIGGER employee_contract_eligibility_event_guard
  BEFORE INSERT ON hr.employee_contract_eligibility_event
  FOR EACH ROW EXECUTE FUNCTION hr.guard_employee_contract_eligibility_event();

CREATE FUNCTION hr.reject_employee_contract_eligibility_mutation()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
BEGIN
  RAISE EXCEPTION 'contract eligibility history is append only'
    USING ERRCODE='42501';
END
$$;
REVOKE ALL ON FUNCTION hr.reject_employee_contract_eligibility_mutation() FROM PUBLIC;
CREATE TRIGGER employee_contract_eligibility_event_immutable
  BEFORE UPDATE OR DELETE ON hr.employee_contract_eligibility_event
  FOR EACH ROW EXECUTE FUNCTION hr.reject_employee_contract_eligibility_mutation();

REVOKE UPDATE,DELETE ON hr.employee_contract_eligibility_event FROM PUBLIC;
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='hrpro_api') THEN
    EXECUTE 'GRANT SELECT,INSERT ON hr.employee_contract_eligibility_event TO hrpro_api';
    EXECUTE 'GRANT USAGE,SELECT ON SEQUENCE hr.employee_contract_eligibility_event_id_seq TO hrpro_api';
    EXECUTE 'REVOKE UPDATE,DELETE ON hr.employee_contract_eligibility_event FROM hrpro_api';
  END IF;
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='hr_dev_api') THEN
    EXECUTE 'GRANT SELECT,INSERT ON hr.employee_contract_eligibility_event TO hr_dev_api';
    EXECUTE 'GRANT USAGE,SELECT ON SEQUENCE hr.employee_contract_eligibility_event_id_seq TO hr_dev_api';
    EXECUTE 'REVOKE UPDATE,DELETE ON hr.employee_contract_eligibility_event FROM hr_dev_api';
  END IF;
END
$$;
