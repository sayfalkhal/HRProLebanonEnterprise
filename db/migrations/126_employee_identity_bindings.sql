-- F49: administrator-managed, company-scoped app-user to employee identity.
CREATE TABLE hr.employee_identity_binding (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES hr.company(id),
  employee_id uuid NOT NULL,
  user_id uuid NOT NULL,
  status text NOT NULL DEFAULT 'active'
    CHECK (status IN ('active','revoked')),
  version integer NOT NULL DEFAULT 1 CHECK (version > 0),
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  revoked_by uuid REFERENCES hr.app_user(id),
  revoked_at timestamptz,
  revocation_reason text CHECK (revocation_reason IN
    ('revoked','employee_ended','user_disabled')),
  UNIQUE(company_id,id),
  FOREIGN KEY(company_id,employee_id)
    REFERENCES hr.employee(company_id,id),
  FOREIGN KEY(company_id,user_id)
    REFERENCES hr.membership(company_id,user_id),
  CHECK ((status='active' AND revoked_by IS NULL AND revoked_at IS NULL
        AND revocation_reason IS NULL)
      OR (status='revoked' AND revoked_by IS NOT NULL AND revoked_at IS NOT NULL
        AND revocation_reason IS NOT NULL))
);
CREATE UNIQUE INDEX employee_identity_binding_active_employee
  ON hr.employee_identity_binding(company_id,employee_id) WHERE status='active';
CREATE UNIQUE INDEX employee_identity_binding_active_user
  ON hr.employee_identity_binding(company_id,user_id) WHERE status='active';
CREATE INDEX employee_identity_binding_user_company
  ON hr.employee_identity_binding(user_id,company_id,status);
REVOKE ALL ON hr.employee_identity_binding FROM PUBLIC;

CREATE TABLE hr.employee_identity_binding_event (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  company_id uuid NOT NULL,
  binding_id uuid NOT NULL,
  actor_id uuid NOT NULL REFERENCES hr.app_user(id),
  action text NOT NULL CHECK (action IN ('created','revoked','employee_ended','user_disabled')),
  version integer NOT NULL CHECK (version > 0),
  occurred_at timestamptz NOT NULL DEFAULT now(),
  FOREIGN KEY(company_id,binding_id)
    REFERENCES hr.employee_identity_binding(company_id,id),
  UNIQUE(company_id,binding_id,version)
);
CREATE INDEX employee_identity_binding_event_timeline
  ON hr.employee_identity_binding_event(company_id,binding_id,version);
REVOKE ALL ON hr.employee_identity_binding_event FROM PUBLIC;

ALTER TABLE hr.employee_identity_binding ENABLE ROW LEVEL SECURITY;
CREATE POLICY employee_identity_binding_read ON hr.employee_identity_binding
  FOR SELECT USING (hr.can_access(company_id,'company.manage'));
CREATE POLICY employee_identity_binding_create ON hr.employee_identity_binding
  FOR INSERT WITH CHECK (
    hr.can_access(company_id,'company.manage') AND created_by=hr.actor_id()
    AND status='active' AND version=1);
CREATE POLICY employee_identity_binding_revoke ON hr.employee_identity_binding
  FOR UPDATE USING (hr.can_access(company_id,'company.manage'))
  WITH CHECK (hr.can_access(company_id,'company.manage')
    AND revoked_by=hr.actor_id());

ALTER TABLE hr.employee_identity_binding_event ENABLE ROW LEVEL SECURITY;
CREATE POLICY employee_identity_binding_event_read
  ON hr.employee_identity_binding_event FOR SELECT
  USING (hr.can_access(company_id,'company.manage'));
CREATE POLICY employee_identity_binding_event_add
  ON hr.employee_identity_binding_event FOR INSERT
  WITH CHECK (hr.can_access(company_id,'company.manage')
    AND actor_id=hr.actor_id());

CREATE FUNCTION hr.guard_employee_identity_binding()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
DECLARE employee_status text; employee_archived timestamptz;
        account_disabled timestamptz;
BEGIN
  IF TG_OP='INSERT' THEN
    SELECT e.status,e.archived_at INTO employee_status,employee_archived
      FROM hr.employee e WHERE e.company_id=NEW.company_id
        AND e.id=NEW.employee_id FOR SHARE;
    SELECT u.disabled_at INTO account_disabled FROM hr.app_user u
      JOIN hr.membership m ON m.user_id=u.id AND m.company_id=NEW.company_id
      WHERE u.id=NEW.user_id FOR SHARE OF u,m;
    IF NOT FOUND OR employee_status IS DISTINCT FROM 'active'
        OR employee_archived IS NOT NULL OR account_disabled IS NOT NULL
        OR NEW.status<>'active' OR NEW.version<>1
        OR NEW.created_by IS DISTINCT FROM hr.actor_id()
        OR NOT hr.can_access(NEW.company_id,'company.manage') THEN
      RAISE EXCEPTION 'identity binding target unavailable' USING ERRCODE='P0409';
    END IF;
    RETURN NEW;
  END IF;
  IF OLD.company_id IS DISTINCT FROM NEW.company_id
      OR OLD.employee_id IS DISTINCT FROM NEW.employee_id
      OR OLD.user_id IS DISTINCT FROM NEW.user_id
      OR OLD.created_by IS DISTINCT FROM NEW.created_by
      OR OLD.created_at IS DISTINCT FROM NEW.created_at
      OR OLD.status<>'active' OR NEW.status<>'revoked'
      OR NEW.version<>OLD.version+1
      OR NEW.revoked_by IS DISTINCT FROM hr.actor_id()
      OR NOT (hr.can_access(OLD.company_id,'company.manage')
        OR hr.can_access(OLD.company_id,'employee.manage')) THEN
    RAISE EXCEPTION 'identity binding transition invalid' USING ERRCODE='P0409';
  END IF;
  SELECT e.status,e.archived_at,u.disabled_at
    INTO employee_status,employee_archived,account_disabled
    FROM hr.employee e JOIN hr.app_user u ON u.id=NEW.user_id
    WHERE e.company_id=NEW.company_id AND e.id=NEW.employee_id;
  IF NOT FOUND
      OR (NEW.revocation_reason='employee_ended'
        AND employee_status IS DISTINCT FROM 'terminated'
        AND employee_archived IS NULL)
      OR (NEW.revocation_reason='user_disabled' AND account_disabled IS NULL)
      OR (NEW.revocation_reason='revoked'
        AND NOT hr.can_access(NEW.company_id,'company.manage')) THEN
    RAISE EXCEPTION 'identity binding revocation reason invalid' USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_employee_identity_binding() FROM PUBLIC;
CREATE TRIGGER employee_identity_binding_guard
  BEFORE INSERT OR UPDATE ON hr.employee_identity_binding
  FOR EACH ROW EXECUTE FUNCTION hr.guard_employee_identity_binding();

CREATE FUNCTION hr.record_employee_identity_binding_event()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
DECLARE v_actor uuid; v_action text;
BEGIN
  v_actor:=CASE WHEN TG_OP='INSERT' THEN NEW.created_by ELSE NEW.revoked_by END;
  v_action:=CASE WHEN TG_OP='INSERT' THEN 'created'
    ELSE NEW.revocation_reason END;
  INSERT INTO hr.employee_identity_binding_event(company_id,binding_id,actor_id,action,version)
    VALUES(NEW.company_id,NEW.id,v_actor,v_action,NEW.version);
  INSERT INTO hr.audit_event(company_id,user_id,action,resource_id,details)
    VALUES(NEW.company_id,v_actor,'employee.identity_binding.'||v_action,
      NEW.id,jsonb_build_object('employee_id',NEW.employee_id,'user_id',NEW.user_id,
        'version',NEW.version));
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.record_employee_identity_binding_event() FROM PUBLIC;
CREATE TRIGGER employee_identity_binding_audit
  AFTER INSERT OR UPDATE OF status ON hr.employee_identity_binding
  FOR EACH ROW EXECUTE FUNCTION hr.record_employee_identity_binding_event();

CREATE FUNCTION hr.revoke_employee_identity_binding(
  p_company uuid,p_employee uuid,p_action text,p_actor uuid
) RETURNS void LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
DECLARE binding hr.employee_identity_binding%ROWTYPE;
BEGIN
  FOR binding IN SELECT * FROM hr.employee_identity_binding b
    WHERE b.company_id=p_company AND b.employee_id=p_employee AND b.status='active'
    FOR UPDATE
  LOOP
    UPDATE hr.employee_identity_binding SET status='revoked',version=version+1,
      revoked_by=p_actor,revoked_at=clock_timestamp(),revocation_reason=p_action
      WHERE id=binding.id AND company_id=binding.company_id;
  END LOOP;
END
$$;
REVOKE ALL ON FUNCTION hr.revoke_employee_identity_binding(uuid,uuid,text,uuid) FROM PUBLIC;

CREATE FUNCTION hr.revoke_employee_identity_binding_admin(
  p_company uuid,p_binding uuid,p_expected integer,p_actor uuid
) RETURNS TABLE(id uuid,status text,version integer)
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE current_version integer; current_status text;
BEGIN
  IF p_actor IS DISTINCT FROM hr.actor_id()
      OR NOT hr.can_access(p_company,'company.manage') THEN
    RAISE EXCEPTION 'identity binding revoke denied' USING ERRCODE='42501';
  END IF;
  SELECT b.version,b.status INTO current_version,current_status
    FROM hr.employee_identity_binding b
    WHERE b.company_id=p_company AND b.id=p_binding FOR UPDATE;
  IF NOT FOUND OR current_status<>'active' OR current_version<>p_expected THEN
    RAISE EXCEPTION 'identity binding version conflict' USING ERRCODE='P0409';
  END IF;
  RETURN QUERY UPDATE hr.employee_identity_binding b
    SET status='revoked',version=b.version+1,revoked_by=p_actor,
      revoked_at=clock_timestamp(),revocation_reason='revoked'
    WHERE b.company_id=p_company AND b.id=p_binding
    RETURNING b.id,b.status,b.version;
END
$$;
REVOKE ALL ON FUNCTION hr.revoke_employee_identity_binding_admin(uuid,uuid,integer,uuid)
  FROM PUBLIC;

CREATE FUNCTION hr.employee_identity_binding_lifecycle()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
DECLARE v_action text; v_actor uuid; r record;
BEGIN
  IF TG_TABLE_NAME='employee' THEN
    IF NEW.status='terminated' OR NEW.archived_at IS NOT NULL THEN
      v_action:='employee_ended';
      v_actor:=hr.actor_id();
      IF v_actor IS NULL THEN
        RAISE EXCEPTION 'identity lifecycle requires actor' USING ERRCODE='42501';
      END IF;
      PERFORM hr.revoke_employee_identity_binding(NEW.company_id,NEW.id,v_action,v_actor);
    END IF;
  ELSE
    IF OLD.disabled_at IS NULL AND NEW.disabled_at IS NOT NULL THEN
      v_action:='user_disabled';
      v_actor:=hr.actor_id();
      IF v_actor IS NULL THEN
        RAISE EXCEPTION 'identity lifecycle requires actor' USING ERRCODE='42501';
      END IF;
      UPDATE hr.session SET revoked_at=clock_timestamp()
        WHERE user_id=NEW.id AND revoked_at IS NULL;
      FOR r IN SELECT company_id,employee_id FROM hr.employee_identity_binding
        WHERE user_id=NEW.id AND status='active'
      LOOP
        PERFORM hr.revoke_employee_identity_binding(r.company_id,r.employee_id,v_action,v_actor);
      END LOOP;
    END IF;
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.employee_identity_binding_lifecycle() FROM PUBLIC;
CREATE TRIGGER employee_identity_binding_employee_lifecycle
  AFTER UPDATE OF status,archived_at ON hr.employee
  FOR EACH ROW WHEN ((NEW.status='terminated' OR NEW.archived_at IS NOT NULL)
    AND (OLD.status IS DISTINCT FROM NEW.status OR OLD.archived_at IS DISTINCT FROM NEW.archived_at))
  EXECUTE FUNCTION hr.employee_identity_binding_lifecycle();
CREATE TRIGGER employee_identity_binding_user_lifecycle
  AFTER UPDATE OF disabled_at ON hr.app_user
  FOR EACH ROW WHEN (OLD.disabled_at IS NULL AND NEW.disabled_at IS NOT NULL)
  EXECUTE FUNCTION hr.employee_identity_binding_lifecycle();

CREATE FUNCTION hr.employee_identity_subject(p_company uuid)
RETURNS uuid LANGUAGE sql STABLE SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
  SELECT b.employee_id FROM hr.employee_identity_binding b
  JOIN hr.employee e ON e.company_id=b.company_id AND e.id=b.employee_id
  JOIN hr.app_user u ON u.id=b.user_id
  WHERE b.company_id=p_company AND b.user_id=hr.actor_id()
    AND b.status='active' AND e.status='active' AND e.archived_at IS NULL
    AND u.disabled_at IS NULL
$$;
REVOKE ALL ON FUNCTION hr.employee_identity_subject(uuid) FROM PUBLIC;

DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='hrpro_api') THEN
    EXECUTE 'GRANT SELECT,INSERT ON hr.employee_identity_binding TO hrpro_api';
    EXECUTE 'REVOKE UPDATE,DELETE ON hr.employee_identity_binding FROM hrpro_api';
    EXECUTE 'REVOKE INSERT,UPDATE,DELETE ON hr.employee_identity_binding_event FROM hrpro_api';
    EXECUTE 'GRANT SELECT ON hr.employee_identity_binding_event TO hrpro_api';
    EXECUTE 'GRANT EXECUTE ON FUNCTION hr.employee_identity_subject(uuid) TO hrpro_api';
    EXECUTE 'GRANT EXECUTE ON FUNCTION hr.revoke_employee_identity_binding_admin(uuid,uuid,integer,uuid) TO hrpro_api';
  END IF;
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='hr_dev_api') THEN
    EXECUTE 'GRANT SELECT,INSERT ON hr.employee_identity_binding TO hr_dev_api';
    EXECUTE 'REVOKE UPDATE,DELETE ON hr.employee_identity_binding FROM hr_dev_api';
    EXECUTE 'REVOKE INSERT,UPDATE,DELETE ON hr.employee_identity_binding_event FROM hr_dev_api';
    EXECUTE 'GRANT SELECT ON hr.employee_identity_binding_event TO hr_dev_api';
    EXECUTE 'GRANT EXECUTE ON FUNCTION hr.employee_identity_subject(uuid) TO hr_dev_api';
    EXECUTE 'GRANT EXECUTE ON FUNCTION hr.revoke_employee_identity_binding_admin(uuid,uuid,integer,uuid) TO hr_dev_api';
  END IF;
END $$;
