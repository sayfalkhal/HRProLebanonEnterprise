DO $$
BEGIN
  IF EXISTS (
    SELECT 1 FROM hr.user_company_role
    WHERE role_code='organization_link_corrector'
  ) OR EXISTS (
    SELECT 1 FROM hr.user_branch_role
    WHERE role_code='organization_link_corrector'
  ) OR EXISTS (
    SELECT 1 FROM hr.role_permission
    WHERE role_code='organization_link_corrector'
      AND permission<>'employee.organization_link.correct'
  ) OR EXISTS (
    SELECT 1 FROM hr.role_permission
    WHERE permission='employee.organization_link.correct'
      AND role_code<>'organization_link_corrector'
  ) OR EXISTS (
    SELECT 1 FROM hr.permission_grant
    WHERE permission='employee.organization_link.correct'
  ) THEN
    RAISE EXCEPTION 'reserved organization-link correction role is already in use';
  END IF;
END
$$;

INSERT INTO hr.company_role(company_id,role_code,title)
SELECT c.id,'organization_link_corrector','Organization link correction'
FROM hr.company c
ON CONFLICT (company_id,role_code) DO UPDATE
SET title=EXCLUDED.title;

INSERT INTO hr.role_permission(company_id,role_code,permission)
SELECT c.id,'organization_link_corrector','employee.organization_link.correct'
FROM hr.company c
ON CONFLICT DO NOTHING;

CREATE FUNCTION hr.seed_organization_link_correction_role()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
BEGIN
  INSERT INTO hr.company_role(company_id,role_code,title)
  VALUES(NEW.id,'organization_link_corrector','Organization link correction')
  ON CONFLICT (company_id,role_code) DO NOTHING;
  INSERT INTO hr.role_permission(company_id,role_code,permission)
  VALUES(NEW.id,'organization_link_corrector','employee.organization_link.correct')
  ON CONFLICT DO NOTHING;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.seed_organization_link_correction_role() FROM PUBLIC;

CREATE TRIGGER company_seed_organization_link_correction_role
AFTER INSERT ON hr.company
FOR EACH ROW EXECUTE FUNCTION hr.seed_organization_link_correction_role();

CREATE FUNCTION hr.reject_branch_organization_link_correction_role()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
BEGIN
  IF NEW.role_code='organization_link_corrector' OR EXISTS(
    SELECT 1 FROM hr.role_permission rp
    WHERE rp.company_id=NEW.company_id AND rp.role_code=NEW.role_code
      AND rp.permission='employee.organization_link.correct'
  ) THEN
    RAISE EXCEPTION 'company-only role cannot be assigned to a branch'
      USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.reject_branch_organization_link_correction_role() FROM PUBLIC;

CREATE TRIGGER branch_role_excludes_organization_link_correction
BEFORE INSERT OR UPDATE OF company_id,role_code ON hr.user_branch_role
FOR EACH ROW EXECUTE FUNCTION hr.reject_branch_organization_link_correction_role();

CREATE FUNCTION hr.guard_organization_link_correction_permission()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
BEGIN
  IF (NEW.permission='employee.organization_link.correct'
      AND NEW.role_code<>'organization_link_corrector')
    OR (NEW.role_code='organization_link_corrector'
      AND NEW.permission<>'employee.organization_link.correct') THEN
    RAISE EXCEPTION 'organization-link correction permission is reserved'
      USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_organization_link_correction_permission() FROM PUBLIC;

CREATE TRIGGER organization_link_correction_permission_guard
BEFORE INSERT OR UPDATE OF company_id,role_code,permission ON hr.role_permission
FOR EACH ROW EXECUTE FUNCTION hr.guard_organization_link_correction_permission();

ALTER TABLE hr.employee_history
  DROP CONSTRAINT employee_history_action_check;
ALTER TABLE hr.employee_history
  ADD CONSTRAINT employee_history_action_check CHECK (action IN (
    'created','updated','transferred','suspended','reactivated','rehired',
    'terminated','archived','compensation_changed','contract_added',
    'contract_status_changed','document_added','document_archived',
    'leave_requested','leave_status_changed','employee_promoted',
    'employee_schedule_changed','contract_amended','contract_appendix_added',
    'contract_renewed','organization_link_corrected'
  ));

CREATE TABLE hr.employee_organization_link_correction_detail (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL,
  employee_id uuid NOT NULL,
  actor_id uuid NOT NULL REFERENCES hr.app_user(id),
  previous_organization_unit_id uuid NOT NULL,
  previous_version integer NOT NULL CHECK (previous_version>0),
  new_version integer NOT NULL CHECK (new_version=previous_version+1),
  reason text NOT NULL CHECK (
    octet_length(convert_to(btrim(reason),'UTF8')) BETWEEN 1 AND 500
  ),
  occurred_at timestamptz NOT NULL DEFAULT now(),
  FOREIGN KEY(company_id,employee_id) REFERENCES hr.employee(company_id,id),
  FOREIGN KEY(company_id,previous_organization_unit_id)
    REFERENCES hr.organization_unit(company_id,id),
  UNIQUE(company_id,employee_id,new_version)
);
ALTER TABLE hr.employee_organization_link_correction_detail ENABLE ROW LEVEL SECURITY;
CREATE POLICY employee_org_link_correction_detail_read
  ON hr.employee_organization_link_correction_detail FOR SELECT USING (
    EXISTS (
      SELECT 1 FROM hr.app_user active_actor
      WHERE active_actor.id=hr.actor_id() AND active_actor.disabled_at IS NULL
    )
    AND EXISTS (
      SELECT 1 FROM hr.membership actor_membership
      WHERE actor_membership.company_id=employee_organization_link_correction_detail.company_id
        AND actor_membership.user_id=hr.actor_id()
    )
    AND hr.can_access(company_id,'employee.organization_link.correct')
    AND hr.can_access(company_id,'employee.manage')
    AND hr.can_access(company_id,'employee.read_sensitive')
    AND hr.can_access(company_id,'organization.manage')
  );
CREATE POLICY employee_org_link_correction_detail_append
  ON hr.employee_organization_link_correction_detail FOR INSERT WITH CHECK (
    actor_id=hr.actor_id()
    AND EXISTS (
      SELECT 1 FROM hr.app_user active_actor
      WHERE active_actor.id=hr.actor_id() AND active_actor.disabled_at IS NULL
    )
    AND EXISTS (
      SELECT 1 FROM hr.membership actor_membership
      WHERE actor_membership.company_id=employee_organization_link_correction_detail.company_id
        AND actor_membership.user_id=hr.actor_id()
    )
    AND hr.can_access(company_id,'employee.organization_link.correct')
    AND hr.can_access(company_id,'employee.manage')
    AND hr.can_access(company_id,'employee.read_sensitive')
    AND hr.can_access(company_id,'organization.manage')
  );
REVOKE UPDATE,DELETE ON hr.employee_organization_link_correction_detail FROM PUBLIC;

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='hrpro_api') THEN
    EXECUTE 'GRANT SELECT,INSERT ON hr.employee_organization_link_correction_detail TO hrpro_api';
    EXECUTE 'REVOKE UPDATE,DELETE ON hr.employee_organization_link_correction_detail FROM hrpro_api';
  END IF;
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='hr_dev_api') THEN
    EXECUTE 'GRANT SELECT,INSERT ON hr.employee_organization_link_correction_detail TO hr_dev_api';
    EXECUTE 'REVOKE UPDATE,DELETE ON hr.employee_organization_link_correction_detail FROM hr_dev_api';
  END IF;
END
$$;

CREATE OR REPLACE FUNCTION hr.guard_employee_placement()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
BEGIN
  IF TG_OP='UPDATE'
    AND OLD.status='terminated' AND OLD.archived_at IS NOT NULL
    AND OLD.organization_unit_id IS NOT NULL AND NEW.organization_unit_id IS NULL
    AND NEW.version=OLD.version+1
    AND NEW.updated_at IS DISTINCT FROM OLD.updated_at
    AND (to_jsonb(NEW)-ARRAY['organization_unit_id','version','updated_at']) IS NOT DISTINCT FROM
        (to_jsonb(OLD)-ARRAY['organization_unit_id','version','updated_at']) THEN
    RETURN NEW;
  END IF;

  IF NEW.branch_id IS NOT NULL THEN
    PERFORM 1 FROM hr.branch b
    WHERE b.id=NEW.branch_id AND b.company_id=NEW.company_id
      AND b.archived_at IS NULL FOR SHARE;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'branch unavailable' USING ERRCODE='P0409';
    END IF;
  END IF;
  IF NEW.organization_unit_id IS NOT NULL THEN
    PERFORM 1 FROM hr.organization_unit unit
    WHERE unit.id=NEW.organization_unit_id AND unit.company_id=NEW.company_id
      AND unit.archived_at IS NULL
      AND (unit.branch_id IS NULL OR unit.branch_id IS NOT DISTINCT FROM NEW.branch_id)
    FOR SHARE;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'organization unit unavailable' USING ERRCODE='P0409';
    END IF;
  END IF;
  RETURN NEW;
END
$$;

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='hrpro_org_link_correction_writer') THEN
    CREATE ROLE hrpro_org_link_correction_writer NOLOGIN BYPASSRLS
      NOCREATEDB NOCREATEROLE NOINHERIT;
  END IF;
END
$$;
ALTER ROLE hrpro_org_link_correction_writer NOLOGIN BYPASSRLS
  NOCREATEDB NOCREATEROLE NOINHERIT;
GRANT USAGE ON SCHEMA hr TO hrpro_org_link_correction_writer;
GRANT SELECT (id,company_id,status,archived_at,branch_id,organization_unit_id,version)
  ON hr.employee TO hrpro_org_link_correction_writer;
GRANT SELECT (id,disabled_at) ON hr.app_user TO hrpro_org_link_correction_writer;
GRANT SELECT (company_id,user_id)
  ON hr.membership TO hrpro_org_link_correction_writer;
GRANT UPDATE (organization_unit_id,version,updated_at)
  ON hr.employee TO hrpro_org_link_correction_writer;
GRANT SELECT (id,company_id,branch_id,archived_at)
  ON hr.organization_unit TO hrpro_org_link_correction_writer;
GRANT EXECUTE ON FUNCTION hr.actor_id(),hr.can_access(uuid,text),
  hr.l07_lock_authz_scope(uuid,uuid[],text)
  TO hrpro_org_link_correction_writer;
GRANT SELECT (company_id,user_id,permission)
  ON hr.permission_grant TO hrpro_org_link_correction_writer;
GRANT SELECT (company_id,user_id,role_code)
  ON hr.user_company_role TO hrpro_org_link_correction_writer;
GRANT SELECT (company_id,role_code,permission)
  ON hr.role_permission TO hrpro_org_link_correction_writer;
GRANT CREATE ON SCHEMA hr TO hrpro_org_link_correction_writer;

CREATE FUNCTION hr.correct_archived_employee_organization_link(
  p_company_id uuid,p_employee_id uuid,p_expected_version integer
) RETURNS TABLE(employee_id text,previous_organization_unit_id text,version integer)
LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE
  actor uuid := hr.actor_id();
  employee_row record;
  unit_branch uuid;
  updated_row record;
BEGIN
  IF actor IS NULL OR p_company_id IS NULL OR p_employee_id IS NULL
    OR p_expected_version IS NULL OR p_expected_version<1 THEN
    RAISE EXCEPTION 'organization link correction unavailable' USING ERRCODE='P0409';
  END IF;
  PERFORM hr.l07_lock_authz_scope(p_company_id,ARRAY[actor],'shared');
  IF NOT EXISTS (
      SELECT 1 FROM hr.app_user active_actor
      WHERE active_actor.id=actor AND active_actor.disabled_at IS NULL
    ) OR NOT EXISTS (
      SELECT 1 FROM hr.membership actor_membership
      WHERE actor_membership.company_id=p_company_id
        AND actor_membership.user_id=actor
    ) THEN
    RAISE EXCEPTION 'organization link correction unavailable' USING ERRCODE='P0409';
  END IF;
  IF NOT hr.can_access(p_company_id,'employee.organization_link.correct')
    OR NOT hr.can_access(p_company_id,'employee.manage')
    OR NOT hr.can_access(p_company_id,'employee.read_sensitive')
    OR NOT hr.can_access(p_company_id,'organization.manage') THEN
    RAISE EXCEPTION 'permission denied' USING ERRCODE='42501';
  END IF;

  PERFORM pg_advisory_xact_lock(
    hashtextextended(p_company_id::text||':organization_tree',0));

  SELECT e.id,e.company_id,e.status,e.archived_at,e.branch_id,
    e.organization_unit_id,e.version
  INTO employee_row FROM hr.employee e
  WHERE e.company_id=p_company_id AND e.id=p_employee_id
  FOR UPDATE;
  IF NOT FOUND OR employee_row.status<>'terminated'
    OR employee_row.archived_at IS NULL
    OR employee_row.organization_unit_id IS NULL
    OR employee_row.version<>p_expected_version THEN
    RAISE EXCEPTION 'organization link correction unavailable' USING ERRCODE='P0409';
  END IF;

  SELECT unit.branch_id INTO unit_branch FROM hr.organization_unit unit
  WHERE unit.company_id=p_company_id AND unit.id=employee_row.organization_unit_id
  FOR SHARE;
  IF NOT FOUND OR (unit_branch IS NOT NULL AND
      unit_branch IS DISTINCT FROM employee_row.branch_id) THEN
    RAISE EXCEPTION 'organization link correction unavailable' USING ERRCODE='P0409';
  END IF;

  UPDATE hr.employee e SET organization_unit_id=NULL,
    version=e.version+1,updated_at=clock_timestamp()
  WHERE e.company_id=p_company_id AND e.id=p_employee_id
    AND e.version=p_expected_version AND e.status='terminated'
    AND e.archived_at IS NOT NULL
    AND e.organization_unit_id=employee_row.organization_unit_id
  RETURNING e.id::text,e.organization_unit_id::text,e.version
  INTO updated_row;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'organization link correction unavailable' USING ERRCODE='P0409';
  END IF;
  RETURN QUERY SELECT updated_row.id,
    employee_row.organization_unit_id::text,updated_row.version;
END
$$;
ALTER FUNCTION hr.correct_archived_employee_organization_link(uuid,uuid,integer)
  OWNER TO hrpro_org_link_correction_writer;
REVOKE CREATE ON SCHEMA hr FROM hrpro_org_link_correction_writer;
REVOKE ALL ON FUNCTION hr.correct_archived_employee_organization_link(uuid,uuid,integer)
  FROM PUBLIC;
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='hrpro_api') THEN
    EXECUTE 'GRANT EXECUTE ON FUNCTION hr.correct_archived_employee_organization_link(uuid,uuid,integer) TO hrpro_api';
  END IF;
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='hr_dev_api') THEN
    EXECUTE 'GRANT EXECUTE ON FUNCTION hr.correct_archived_employee_organization_link(uuid,uuid,integer) TO hr_dev_api';
  END IF;
END
$$;
