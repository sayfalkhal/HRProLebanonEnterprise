CREATE TABLE hr.employee_service_history_event (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL,
  employee_id uuid NOT NULL,
  event_version integer NOT NULL CHECK (event_version > 0),
  event_type text NOT NULL CHECK (
    event_type IN ('service_started','terminated','rehired')
  ),
  effective_on date NOT NULL,
  reason_ciphertext bytea NOT NULL CHECK (
    octet_length(reason_ciphertext) BETWEEN 32 AND 16384
  ),
  source_ciphertext bytea NOT NULL CHECK (
    octet_length(source_ciphertext) BETWEEN 32 AND 16384
  ),
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(company_id,employee_id,event_version),
  UNIQUE(company_id,id),
  FOREIGN KEY(company_id,employee_id)
    REFERENCES hr.employee(company_id,id)
);
CREATE INDEX employee_service_history_timeline_idx
  ON hr.employee_service_history_event(company_id,employee_id,event_version);

ALTER TABLE hr.employee_service_history_event ENABLE ROW LEVEL SECURITY;
CREATE POLICY employee_service_history_event_read
  ON hr.employee_service_history_event FOR SELECT USING (
    hr.employee_has_access(company_id,employee_id,'employee.read_sensitive')
    AND (
      hr.employee_has_access(company_id,employee_id,'employee.read')
      OR hr.employee_has_access(company_id,employee_id,'employee.manage')
    )
  );
CREATE POLICY employee_service_history_event_append
  ON hr.employee_service_history_event FOR INSERT WITH CHECK (
    created_by=hr.actor_id()
    AND hr.employee_has_access(company_id,employee_id,'employee.manage')
    AND hr.employee_has_access(company_id,employee_id,'employee.read_sensitive')
  );

CREATE FUNCTION hr.guard_employee_service_history_event()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
DECLARE
  previous_event_type text;
  previous_effective_on date;
  previous_version integer;
BEGIN
  IF NEW.created_by IS DISTINCT FROM hr.actor_id() THEN
    RAISE EXCEPTION 'service history actor mismatch' USING ERRCODE='42501';
  END IF;

  PERFORM 1 FROM hr.employee e
  WHERE e.company_id=NEW.company_id AND e.id=NEW.employee_id
    AND e.archived_at IS NULL
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'service history employee unavailable' USING ERRCODE='P0409';
  END IF;

  SELECT event_type,effective_on,event_version
    INTO previous_event_type,previous_effective_on,previous_version
  FROM hr.employee_service_history_event
  WHERE company_id=NEW.company_id AND employee_id=NEW.employee_id
  ORDER BY event_version DESC
  LIMIT 1;

  IF NOT FOUND THEN
    IF NEW.event_version<>1 OR NEW.event_type<>'service_started' THEN
      RAISE EXCEPTION 'service history must begin with an explicit start'
        USING ERRCODE='P0409';
    END IF;
  ELSE
    IF NEW.event_version<>previous_version+1
      OR NEW.effective_on<=previous_effective_on
      OR (previous_event_type IN ('service_started','rehired')
          AND NEW.event_type<>'terminated')
      OR (previous_event_type='terminated' AND NEW.event_type<>'rehired') THEN
      RAISE EXCEPTION 'service history sequence conflict' USING ERRCODE='P0409';
    END IF;
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_employee_service_history_event() FROM PUBLIC;
CREATE TRIGGER employee_service_history_event_guard
  BEFORE INSERT ON hr.employee_service_history_event
  FOR EACH ROW EXECUTE FUNCTION hr.guard_employee_service_history_event();

CREATE FUNCTION hr.prevent_employee_service_history_event_mutation()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
BEGIN
  RAISE EXCEPTION 'service history events are append only' USING ERRCODE='42501';
END
$$;
REVOKE ALL ON FUNCTION hr.prevent_employee_service_history_event_mutation()
  FROM PUBLIC;
CREATE TRIGGER employee_service_history_event_immutable
  BEFORE UPDATE OR DELETE ON hr.employee_service_history_event
  FOR EACH ROW EXECUTE FUNCTION hr.prevent_employee_service_history_event_mutation();

REVOKE UPDATE,DELETE ON hr.employee_service_history_event FROM PUBLIC;
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='hrpro_api') THEN
    EXECUTE 'GRANT SELECT,INSERT ON hr.employee_service_history_event TO hrpro_api';
    EXECUTE 'REVOKE UPDATE,DELETE ON hr.employee_service_history_event FROM hrpro_api';
  END IF;
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='hr_dev_api') THEN
    EXECUTE 'GRANT SELECT,INSERT ON hr.employee_service_history_event TO hr_dev_api';
    EXECUTE 'REVOKE UPDATE,DELETE ON hr.employee_service_history_event FROM hr_dev_api';
  END IF;
END
$$;
