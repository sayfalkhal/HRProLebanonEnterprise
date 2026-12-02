CREATE OR REPLACE FUNCTION hr.protect_branch_organization()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
BEGIN
  IF OLD.archived_at IS NULL AND NEW.archived_at IS NOT NULL AND EXISTS(
    SELECT 1 FROM hr.employee e
    WHERE e.company_id=OLD.company_id AND e.branch_id=OLD.id
      AND e.status='active' AND e.archived_at IS NULL
  ) THEN
    RAISE EXCEPTION 'active employees reference this branch' USING ERRCODE='P0410';
  END IF;
  IF OLD.archived_at IS NULL AND NEW.archived_at IS NOT NULL AND EXISTS(
    SELECT 1 FROM hr.organization_unit u WHERE u.company_id=OLD.company_id
      AND u.branch_id=OLD.id AND u.archived_at IS NULL
  ) THEN
    RAISE EXCEPTION 'active organization units reference this branch' USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.protect_branch_organization() FROM PUBLIC;

CREATE FUNCTION hr.protect_organization_unit_employees()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
BEGIN
  IF OLD.archived_at IS NULL AND NEW.archived_at IS NOT NULL AND EXISTS(
    SELECT 1 FROM hr.employee e
    WHERE e.company_id=OLD.company_id AND e.organization_unit_id=OLD.id
      AND e.status='active' AND e.archived_at IS NULL
  ) THEN
    RAISE EXCEPTION 'active employees reference this organization unit' USING ERRCODE='P0411';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.protect_organization_unit_employees() FROM PUBLIC;

CREATE TRIGGER organization_unit_active_employee_archive
BEFORE UPDATE OF archived_at ON hr.organization_unit
FOR EACH ROW EXECUTE FUNCTION hr.protect_organization_unit_employees();

CREATE TRIGGER employee_active_placement_guard
BEFORE UPDATE OF status ON hr.employee
FOR EACH ROW
WHEN (NEW.status='active' AND OLD.status IS DISTINCT FROM NEW.status
  AND NEW.archived_at IS NULL)
EXECUTE FUNCTION hr.guard_employee_placement();
