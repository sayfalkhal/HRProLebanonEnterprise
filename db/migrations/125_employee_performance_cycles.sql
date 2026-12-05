CREATE FUNCTION hr.employee_performance_cycle_scope_access(
  p_company uuid,p_branch uuid,p_permission text
) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
  SELECT CASE
    WHEN p_permission NOT IN ('employee.manage','employee.read_sensitive') THEN false
    WHEN p_branch IS NULL THEN hr.can_access(p_company,p_permission)
    ELSE hr.can_access_branch(p_company,p_branch,p_permission)
  END
$$;
REVOKE ALL ON FUNCTION hr.employee_performance_cycle_scope_access(uuid,uuid,text)
  FROM PUBLIC;

CREATE FUNCTION hr.employee_performance_cycle_user_access(
  p_user uuid,p_company uuid,p_branch uuid,p_permission text
) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
  SELECT p_permission IN ('employee.manage','employee.read_sensitive')
    AND EXISTS (
      SELECT 1 FROM hr.app_user u JOIN hr.membership m
        ON m.user_id=u.id AND m.company_id=p_company
      WHERE u.id=p_user AND u.disabled_at IS NULL
        AND (
          EXISTS (SELECT 1 FROM hr.permission_grant g
            WHERE g.company_id=p_company AND g.user_id=p_user
              AND g.permission=p_permission)
          OR EXISTS (SELECT 1 FROM hr.user_company_role r
            JOIN hr.role_permission rp USING(company_id,role_code)
            WHERE r.company_id=p_company AND r.user_id=p_user
              AND rp.permission=p_permission)
          OR (p_branch IS NOT NULL AND EXISTS (
            SELECT 1 FROM hr.user_branch_role r
              JOIN hr.role_permission rp USING(company_id,role_code)
            WHERE r.company_id=p_company AND r.branch_id=p_branch
              AND r.user_id=p_user AND rp.permission=p_permission))
        )
    )
$$;
REVOKE ALL ON FUNCTION hr.employee_performance_cycle_user_access(uuid,uuid,uuid,text)
  FROM PUBLIC;

CREATE TABLE hr.employee_performance_cycle (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL,
  branch_id uuid,
  title_ciphertext bytea NOT NULL CHECK (
    octet_length(title_ciphertext) BETWEEN 32 AND 8192),
  period_start date NOT NULL,
  period_end date NOT NULL,
  status text NOT NULL CHECK (status IN ('draft','open','closed')),
  version integer NOT NULL CHECK (version > 0),
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  updated_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CHECK (period_end>=period_start),
  UNIQUE(company_id,id),
  FOREIGN KEY(company_id,branch_id) REFERENCES hr.branch(company_id,id)
);
CREATE INDEX employee_performance_cycle_scope_idx
  ON hr.employee_performance_cycle(company_id,branch_id,status,period_start,period_end);
ALTER TABLE hr.employee_performance_cycle ENABLE ROW LEVEL SECURITY;
CREATE POLICY employee_performance_cycle_read ON hr.employee_performance_cycle
  FOR SELECT USING (hr.employee_performance_cycle_scope_access(
    company_id,branch_id,'employee.read_sensitive'));
CREATE POLICY employee_performance_cycle_create ON hr.employee_performance_cycle
  FOR INSERT WITH CHECK (
    hr.employee_performance_cycle_scope_access(company_id,branch_id,'employee.manage')
    AND hr.employee_performance_cycle_scope_access(company_id,branch_id,'employee.read_sensitive')
    AND created_by=hr.actor_id() AND updated_by=hr.actor_id()
    AND status='draft' AND version=1);
CREATE POLICY employee_performance_cycle_edit ON hr.employee_performance_cycle
  FOR UPDATE USING (
    hr.employee_performance_cycle_scope_access(company_id,branch_id,'employee.manage')
    AND hr.employee_performance_cycle_scope_access(company_id,branch_id,'employee.read_sensitive'))
  WITH CHECK (
    hr.employee_performance_cycle_scope_access(company_id,branch_id,'employee.manage')
    AND hr.employee_performance_cycle_scope_access(company_id,branch_id,'employee.read_sensitive')
    AND updated_by=hr.actor_id());

CREATE TABLE hr.employee_performance_cycle_subject (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL,
  cycle_id uuid NOT NULL,
  scope_branch_id uuid,
  employee_id uuid NOT NULL,
  branch_id_at_assignment uuid,
  reviewer_user_ids uuid[] NOT NULL CHECK (
    cardinality(reviewer_user_ids) BETWEEN 1 AND 100
    AND array_position(reviewer_user_ids,NULL::uuid) IS NULL),
  assignment_version integer NOT NULL CHECK (assignment_version>0),
  assigned_by uuid NOT NULL REFERENCES hr.app_user(id),
  assigned_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(company_id,id),
  UNIQUE(company_id,cycle_id,employee_id),
  UNIQUE(company_id,cycle_id,assignment_version),
  FOREIGN KEY(company_id,cycle_id)
    REFERENCES hr.employee_performance_cycle(company_id,id),
  FOREIGN KEY(company_id,scope_branch_id)
    REFERENCES hr.branch(company_id,id),
  FOREIGN KEY(company_id,employee_id)
    REFERENCES hr.employee(company_id,id),
  FOREIGN KEY(company_id,branch_id_at_assignment)
    REFERENCES hr.branch(company_id,id)
);
CREATE INDEX employee_performance_cycle_subject_employee_idx
  ON hr.employee_performance_cycle_subject(company_id,employee_id,cycle_id);
ALTER TABLE hr.employee_performance_cycle_subject ENABLE ROW LEVEL SECURITY;
CREATE POLICY employee_performance_cycle_subject_read
  ON hr.employee_performance_cycle_subject FOR SELECT USING (
    hr.employee_performance_cycle_scope_access(
      company_id,scope_branch_id,'employee.manage')
    AND hr.employee_performance_cycle_scope_access(
      company_id,scope_branch_id,'employee.read_sensitive'));
CREATE POLICY employee_performance_cycle_subject_add
  ON hr.employee_performance_cycle_subject FOR INSERT WITH CHECK (
    hr.employee_performance_cycle_scope_access(
      company_id,scope_branch_id,'employee.manage')
    AND hr.employee_performance_cycle_scope_access(
      company_id,scope_branch_id,'employee.read_sensitive')
    AND assigned_by=hr.actor_id());

CREATE TABLE hr.employee_performance_cycle_event (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  company_id uuid NOT NULL,
  cycle_id uuid NOT NULL,
  scope_branch_id uuid,
  version integer NOT NULL CHECK (version>0),
  action text NOT NULL CHECK (action IN
    ('created','subject_assigned','opened','closed')),
  subject_id uuid,
  actor_id uuid NOT NULL REFERENCES hr.app_user(id),
  operation_id uuid NOT NULL,
  recorded_at timestamptz NOT NULL DEFAULT now(),
  details jsonb NOT NULL DEFAULT '{}'::jsonb CHECK (jsonb_typeof(details)='object'),
  UNIQUE(company_id,cycle_id,version),
  FOREIGN KEY(company_id,cycle_id)
    REFERENCES hr.employee_performance_cycle(company_id,id),
  FOREIGN KEY(company_id,scope_branch_id)
    REFERENCES hr.branch(company_id,id),
  FOREIGN KEY(company_id,subject_id)
    REFERENCES hr.employee_performance_cycle_subject(company_id,id)
);
CREATE INDEX employee_performance_cycle_event_idx
  ON hr.employee_performance_cycle_event(company_id,cycle_id,version);
ALTER TABLE hr.employee_performance_cycle_event ENABLE ROW LEVEL SECURITY;
CREATE POLICY employee_performance_cycle_event_read
  ON hr.employee_performance_cycle_event FOR SELECT USING (
    hr.employee_performance_cycle_scope_access(
      company_id,scope_branch_id,'employee.manage')
    AND hr.employee_performance_cycle_scope_access(
      company_id,scope_branch_id,'employee.read_sensitive'));
CREATE POLICY employee_performance_cycle_event_add
  ON hr.employee_performance_cycle_event FOR INSERT WITH CHECK (
    hr.employee_performance_cycle_scope_access(
      company_id,scope_branch_id,'employee.manage')
    AND hr.employee_performance_cycle_scope_access(
      company_id,scope_branch_id,'employee.read_sensitive')
    AND actor_id=hr.actor_id());

CREATE FUNCTION hr.guard_employee_performance_cycle()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE subject_count bigint;
BEGIN
  IF TG_OP='INSERT' THEN
    IF NEW.version<>1 OR NEW.status<>'draft'
        OR NEW.created_by IS DISTINCT FROM hr.actor_id()
        OR NEW.updated_by IS DISTINCT FROM hr.actor_id()
        OR NOT hr.employee_performance_cycle_scope_access(
          NEW.company_id,NEW.branch_id,'employee.manage')
        OR NOT hr.employee_performance_cycle_scope_access(
          NEW.company_id,NEW.branch_id,'employee.read_sensitive') THEN
      RAISE EXCEPTION 'performance cycle create scope denied' USING ERRCODE='42501';
    END IF;
    IF NEW.branch_id IS NOT NULL
        AND NOT hr.attendance_branch_is_active(NEW.company_id,NEW.branch_id) THEN
      RAISE EXCEPTION 'performance cycle branch unavailable' USING ERRCODE='P0409';
    END IF;
    RETURN NEW;
  END IF;

  IF NEW.id IS DISTINCT FROM OLD.id
      OR NEW.company_id IS DISTINCT FROM OLD.company_id
      OR NEW.branch_id IS DISTINCT FROM OLD.branch_id
      OR NEW.title_ciphertext IS DISTINCT FROM OLD.title_ciphertext
      OR NEW.period_start IS DISTINCT FROM OLD.period_start
      OR NEW.period_end IS DISTINCT FROM OLD.period_end
      OR NEW.created_by IS DISTINCT FROM OLD.created_by
      OR NEW.updated_by IS DISTINCT FROM hr.actor_id()
      OR NEW.created_at IS DISTINCT FROM OLD.created_at
      OR NEW.version<>OLD.version+1
      OR NOT hr.employee_performance_cycle_scope_access(
        OLD.company_id,OLD.branch_id,'employee.manage')
      OR NOT hr.employee_performance_cycle_scope_access(
        OLD.company_id,OLD.branch_id,'employee.read_sensitive') THEN
    RAISE EXCEPTION 'performance cycle update conflict' USING ERRCODE='P0409';
  END IF;

  IF NOT ((OLD.status='draft' AND NEW.status='draft')
      OR (OLD.status='draft' AND NEW.status='open')
      OR (OLD.status='open' AND NEW.status='closed')) THEN
    RAISE EXCEPTION 'performance cycle transition conflict' USING ERRCODE='P0409';
  END IF;
  IF OLD.status='draft' AND NEW.status='open' THEN
    SELECT count(*) INTO subject_count
      FROM hr.employee_performance_cycle_subject s
      WHERE s.company_id=NEW.company_id AND s.cycle_id=NEW.id;
    IF subject_count=0 THEN
      RAISE EXCEPTION 'performance cycle has no subjects' USING ERRCODE='P0409';
    END IF;
  END IF;
  NEW.updated_at:=now();
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_employee_performance_cycle() FROM PUBLIC;
CREATE TRIGGER employee_performance_cycle_guard
  BEFORE INSERT OR UPDATE ON hr.employee_performance_cycle
  FOR EACH ROW EXECUTE FUNCTION hr.guard_employee_performance_cycle();

CREATE FUNCTION hr.require_employee_performance_cycle_version_event()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM hr.employee_performance_cycle_event e
      WHERE e.company_id=NEW.company_id AND e.cycle_id=NEW.id
        AND e.version=NEW.version) THEN
    RAISE EXCEPTION 'performance cycle version event missing' USING ERRCODE='P0409';
  END IF;
  RETURN NULL;
END
$$;
REVOKE ALL ON FUNCTION hr.require_employee_performance_cycle_version_event() FROM PUBLIC;
CREATE CONSTRAINT TRIGGER employee_performance_cycle_version_event_required
  AFTER INSERT OR UPDATE ON hr.employee_performance_cycle
  DEFERRABLE INITIALLY DEFERRED FOR EACH ROW
  EXECUTE FUNCTION hr.require_employee_performance_cycle_version_event();

CREATE FUNCTION hr.guard_employee_performance_cycle_subject()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE
  cycle_row hr.employee_performance_cycle%ROWTYPE;
  employee_branch uuid;
  reviewer uuid;
BEGIN
  SELECT * INTO cycle_row FROM hr.employee_performance_cycle c
    WHERE c.company_id=NEW.company_id AND c.id=NEW.cycle_id FOR UPDATE;
  IF NOT FOUND OR cycle_row.status<>'draft'
      OR cycle_row.branch_id IS DISTINCT FROM NEW.scope_branch_id
      OR cycle_row.version<>NEW.assignment_version
      OR NEW.assigned_by IS DISTINCT FROM hr.actor_id()
      OR NOT hr.employee_performance_cycle_scope_access(
        NEW.company_id,NEW.scope_branch_id,'employee.manage')
      OR NOT hr.employee_performance_cycle_scope_access(
        NEW.company_id,NEW.scope_branch_id,'employee.read_sensitive') THEN
    RAISE EXCEPTION 'performance cycle assignment conflict' USING ERRCODE='P0409';
  END IF;
  SELECT e.branch_id INTO employee_branch FROM hr.employee e
    WHERE e.company_id=NEW.company_id AND e.id=NEW.employee_id
      AND e.archived_at IS NULL AND e.status='active' FOR SHARE;
  IF NOT FOUND OR (cycle_row.branch_id IS NOT NULL
      AND employee_branch IS DISTINCT FROM cycle_row.branch_id)
      OR NEW.branch_id_at_assignment IS DISTINCT FROM employee_branch THEN
    RAISE EXCEPTION 'performance cycle subject scope conflict' USING ERRCODE='P0409';
  END IF;
  IF cardinality(NEW.reviewer_user_ids)>100 OR
      (SELECT count(DISTINCT reviewer_id)
        FROM unnest(NEW.reviewer_user_ids) reviewer_id)
        <>cardinality(NEW.reviewer_user_ids) THEN
    RAISE EXCEPTION 'performance cycle reviewer list invalid' USING ERRCODE='23514';
  END IF;
  FOREACH reviewer IN ARRAY NEW.reviewer_user_ids LOOP
    IF reviewer=NEW.assigned_by OR reviewer=cycle_row.created_by
      OR NOT EXISTS (SELECT 1 FROM hr.app_user u JOIN hr.membership m
        ON m.company_id=NEW.company_id AND m.user_id=u.id
      WHERE u.id=reviewer AND u.disabled_at IS NULL)
      OR NOT hr.employee_performance_cycle_user_access(
        reviewer,NEW.company_id,NEW.scope_branch_id,'employee.manage')
      OR NOT hr.employee_performance_cycle_user_access(
        reviewer,NEW.company_id,NEW.scope_branch_id,'employee.read_sensitive') THEN
      RAISE EXCEPTION 'performance cycle reviewer unavailable' USING ERRCODE='23514';
    END IF;
  END LOOP;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_employee_performance_cycle_subject() FROM PUBLIC;
CREATE TRIGGER employee_performance_cycle_subject_guard
  BEFORE INSERT ON hr.employee_performance_cycle_subject
  FOR EACH ROW EXECUTE FUNCTION hr.guard_employee_performance_cycle_subject();

CREATE FUNCTION hr.guard_employee_performance_cycle_event()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE cycle_row hr.employee_performance_cycle%ROWTYPE;
BEGIN
  SELECT * INTO cycle_row FROM hr.employee_performance_cycle c
    WHERE c.company_id=NEW.company_id AND c.id=NEW.cycle_id;
  IF NOT FOUND OR NEW.scope_branch_id IS DISTINCT FROM cycle_row.branch_id
      OR NEW.version IS DISTINCT FROM cycle_row.version
      OR NEW.actor_id IS DISTINCT FROM hr.actor_id()
      OR NEW.operation_id IS DISTINCT FROM
        NULLIF(current_setting('hr.operation_id',true),'')::uuid
      OR NOT hr.employee_performance_cycle_scope_access(
        NEW.company_id,NEW.scope_branch_id,'employee.manage')
      OR NOT hr.employee_performance_cycle_scope_access(
        NEW.company_id,NEW.scope_branch_id,'employee.read_sensitive') THEN
    RAISE EXCEPTION 'performance cycle event conflict' USING ERRCODE='P0409';
  END IF;
  IF (NEW.action='created' AND (NEW.version<>1 OR NEW.subject_id IS NOT NULL
        OR cycle_row.status<>'draft'))
      OR (NEW.action='subject_assigned' AND (NEW.subject_id IS NULL
        OR cycle_row.status<>'draft'))
      OR (NEW.action='opened' AND (NEW.subject_id IS NOT NULL
        OR cycle_row.status<>'open'))
      OR (NEW.action='closed' AND (NEW.subject_id IS NOT NULL
        OR cycle_row.status<>'closed')) THEN
    RAISE EXCEPTION 'performance cycle event state mismatch' USING ERRCODE='P0409';
  END IF;
  IF NEW.action='subject_assigned'
      AND NOT EXISTS (SELECT 1 FROM hr.employee_performance_cycle_subject s
        WHERE s.company_id=NEW.company_id AND s.cycle_id=NEW.cycle_id
          AND s.id=NEW.subject_id AND s.assignment_version=NEW.version) THEN
    RAISE EXCEPTION 'performance cycle event subject mismatch' USING ERRCODE='P0409';
  END IF;
  IF NEW.details<>'{}'::jsonb THEN
    RAISE EXCEPTION 'performance cycle event details invalid' USING ERRCODE='23514';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_employee_performance_cycle_event() FROM PUBLIC;
CREATE TRIGGER employee_performance_cycle_event_guard
  BEFORE INSERT ON hr.employee_performance_cycle_event
  FOR EACH ROW EXECUTE FUNCTION hr.guard_employee_performance_cycle_event();

CREATE FUNCTION hr.audit_employee_performance_cycle_event()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
BEGIN
  INSERT INTO hr.audit_event(company_id,user_id,action,resource_id,details)
  VALUES(NEW.company_id,NEW.actor_id,
    'employee.performance_cycle_'||NEW.action,NEW.cycle_id,
    jsonb_build_object('version',NEW.version,'event_id',NEW.id));
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.audit_employee_performance_cycle_event() FROM PUBLIC;
CREATE TRIGGER employee_performance_cycle_event_audit
  AFTER INSERT ON hr.employee_performance_cycle_event
  FOR EACH ROW EXECUTE FUNCTION hr.audit_employee_performance_cycle_event();

CREATE FUNCTION hr.require_employee_performance_cycle_receipt()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE expected_branches uuid[];
BEGIN
  expected_branches:=CASE WHEN NEW.scope_branch_id IS NULL THEN NULL
    ELSE ARRAY[NEW.scope_branch_id] END;
  IF NOT EXISTS (SELECT 1 FROM hr.operation_receipt r
      WHERE r.company_id=NEW.company_id AND r.user_id=NEW.actor_id
        AND r.operation_id=NEW.operation_id AND r.permission='employee.manage'
        AND r.response IS NOT NULL
        AND r.scope_branch_ids IS NOT DISTINCT FROM expected_branches
        AND r.scope_permissions IS NOT DISTINCT FROM
          ARRAY['employee.manage','employee.read_sensitive']::text[]) THEN
    RAISE EXCEPTION 'performance cycle operation receipt missing' USING ERRCODE='42501';
  END IF;
  RETURN NULL;
END
$$;
REVOKE ALL ON FUNCTION hr.require_employee_performance_cycle_receipt() FROM PUBLIC;
CREATE CONSTRAINT TRIGGER employee_performance_cycle_event_receipt_required
  AFTER INSERT ON hr.employee_performance_cycle_event
  DEFERRABLE INITIALLY DEFERRED FOR EACH ROW
  EXECUTE FUNCTION hr.require_employee_performance_cycle_receipt();

CREATE FUNCTION hr.prevent_employee_performance_cycle_history_mutation()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
BEGIN
  RAISE EXCEPTION 'performance cycle history is append-only' USING ERRCODE='42501';
END
$$;
REVOKE ALL ON FUNCTION hr.prevent_employee_performance_cycle_history_mutation() FROM PUBLIC;
CREATE TRIGGER employee_performance_cycle_subject_immutable
  BEFORE UPDATE OR DELETE ON hr.employee_performance_cycle_subject
  FOR EACH ROW EXECUTE FUNCTION hr.prevent_employee_performance_cycle_history_mutation();
CREATE TRIGGER employee_performance_cycle_event_immutable
  BEFORE UPDATE OR DELETE ON hr.employee_performance_cycle_event
  FOR EACH ROW EXECUTE FUNCTION hr.prevent_employee_performance_cycle_history_mutation();

DO $$
DECLARE role_name text;
BEGIN
  FOREACH role_name IN ARRAY ARRAY['hrpro_api','hr_dev_api'] LOOP
    IF EXISTS(SELECT 1 FROM pg_roles WHERE rolname=role_name) THEN
      EXECUTE format('GRANT SELECT,INSERT ON hr.employee_performance_cycle_subject TO %I',role_name);
      EXECUTE format('GRANT SELECT,INSERT ON hr.employee_performance_cycle_event TO %I',role_name);
      EXECUTE format('GRANT SELECT,INSERT ON hr.employee_performance_cycle TO %I',role_name);
      EXECUTE format('REVOKE UPDATE,DELETE ON hr.employee_performance_cycle FROM %I',role_name);
      EXECUTE format('GRANT UPDATE(status,version,updated_at,updated_by) ON hr.employee_performance_cycle TO %I',role_name);
      EXECUTE format('REVOKE UPDATE,DELETE ON hr.employee_performance_cycle_subject FROM %I',role_name);
      EXECUTE format('REVOKE UPDATE,DELETE ON hr.employee_performance_cycle_event FROM %I',role_name);
      EXECUTE format('REVOKE DELETE ON hr.employee_performance_cycle FROM %I',role_name);
      EXECUTE format('GRANT USAGE,SELECT ON SEQUENCE hr.employee_performance_cycle_event_id_seq TO %I',role_name);
      EXECUTE format('GRANT EXECUTE ON FUNCTION hr.employee_performance_cycle_scope_access(uuid,uuid,text) TO %I',role_name);
    END IF;
  END LOOP;
END
$$;
