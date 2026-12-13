CREATE FUNCTION hr.guard_organization_branch()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE
  archived timestamptz;
BEGIN
  IF NEW.branch_id IS NOT NULL THEN
    SELECT b.archived_at INTO archived FROM hr.branch b
    WHERE b.id=NEW.branch_id AND b.company_id=NEW.company_id FOR SHARE;
    IF NOT FOUND OR archived IS NOT NULL THEN
      RAISE EXCEPTION 'branch is unavailable' USING ERRCODE='P0409';
    END IF;
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_organization_branch() FROM PUBLIC;
CREATE TRIGGER organization_unit_branch_active
BEFORE INSERT OR UPDATE OF branch_id ON hr.organization_unit
FOR EACH ROW EXECUTE FUNCTION hr.guard_organization_branch();

CREATE FUNCTION hr.protect_branch_organization()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
BEGIN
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
CREATE TRIGGER branch_organization_integrity
BEFORE UPDATE OF archived_at ON hr.branch
FOR EACH ROW EXECUTE FUNCTION hr.protect_branch_organization();

