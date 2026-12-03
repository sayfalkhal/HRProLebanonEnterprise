CREATE OR REPLACE FUNCTION hr.check_organization_unit()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,hr AS $$
DECLARE
  parent hr.organization_unit;
  has_cycle boolean := false;
BEGIN
  IF NEW.archived_at IS NOT NULL AND
    (TG_OP='INSERT' OR OLD.archived_at IS NULL) AND EXISTS(
      SELECT 1 FROM hr.organization_unit child WHERE child.company_id=NEW.company_id
        AND child.parent_id=NEW.id AND child.archived_at IS NULL) THEN
    RAISE EXCEPTION 'active children must be archived first' USING ERRCODE='P0409';
  END IF;
  IF NEW.archived_at IS NOT NULL THEN
    RETURN NEW;
  END IF;
  IF (NEW.kind='department' AND NEW.parent_id IS NOT NULL) OR
    (NEW.kind IN ('section','team') AND NEW.parent_id IS NULL) THEN
    RAISE EXCEPTION 'invalid organization level' USING ERRCODE='23514';
  END IF;
  IF NEW.parent_id IS NOT NULL THEN
    IF NEW.parent_id=NEW.id THEN
      RAISE EXCEPTION 'cyclic organization hierarchy' USING ERRCODE='23514';
    END IF;
    SELECT * INTO parent FROM hr.organization_unit
      WHERE company_id=NEW.company_id AND id=NEW.parent_id FOR UPDATE;
    IF NOT FOUND OR parent.archived_at IS NOT NULL THEN
      RAISE EXCEPTION 'invalid organization parent' USING ERRCODE='P0409';
    END IF;
    IF (NEW.kind='section' AND parent.kind<>'department') OR
      (NEW.kind='team' AND parent.kind NOT IN ('department','section')) OR
      (NEW.kind='cost_center' AND parent.kind NOT IN ('department','section','team')) THEN
      RAISE EXCEPTION 'invalid parent level' USING ERRCODE='23514';
    END IF;
    IF TG_OP='UPDATE' AND NEW.parent_id IS DISTINCT FROM OLD.parent_id THEN
      WITH RECURSIVE descendants(id,path,cycle) AS (
        SELECT id,ARRAY[id]::uuid[],false FROM hr.organization_unit
          WHERE company_id=NEW.company_id AND id=NEW.id
        UNION ALL
        SELECT child.id,descendants.path||child.id,child.id=ANY(descendants.path)
        FROM hr.organization_unit child JOIN descendants
          ON child.company_id=NEW.company_id AND child.parent_id=descendants.id
        WHERE NOT descendants.cycle
      )
      SELECT COALESCE(bool_or(id=NEW.parent_id OR cycle),false)
        INTO has_cycle FROM descendants;
      IF has_cycle THEN
        RAISE EXCEPTION 'cyclic organization hierarchy' USING ERRCODE='23514';
      END IF;
    END IF;
  END IF;
  IF EXISTS(
    SELECT 1 FROM hr.organization_unit child WHERE child.company_id=NEW.company_id
      AND child.parent_id=NEW.id AND child.archived_at IS NULL AND (
        (child.kind='section' AND NEW.kind<>'department') OR
        (child.kind='team' AND NEW.kind NOT IN ('department','section')) OR
        (child.kind='cost_center' AND NEW.kind NOT IN ('department','section','team'))
      )
  ) THEN
    RAISE EXCEPTION 'existing children conflict with this change' USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='hrpro_org_move_reader') THEN
    CREATE ROLE hrpro_org_move_reader NOLOGIN BYPASSRLS NOCREATEDB NOCREATEROLE NOINHERIT;
  END IF;
END
$$;

ALTER ROLE hrpro_org_move_reader NOLOGIN BYPASSRLS NOCREATEDB NOCREATEROLE NOINHERIT;
GRANT USAGE ON SCHEMA hr TO hrpro_org_move_reader;
GRANT SELECT (company_id,organization_unit_id) ON hr.employee TO hrpro_org_move_reader;
GRANT CREATE ON SCHEMA hr TO hrpro_org_move_reader;

CREATE FUNCTION hr.organization_subtree_has_current_assignments(
  p_company_id uuid,p_unit_ids uuid[]
) RETURNS boolean
LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE
  assigned boolean;
BEGIN
  SELECT EXISTS(
    SELECT 1 FROM hr.employee e
    WHERE e.company_id=p_company_id AND e.organization_unit_id=ANY(p_unit_ids)
  ) INTO assigned;
  RETURN assigned;
END
$$;
ALTER FUNCTION hr.organization_subtree_has_current_assignments(uuid,uuid[])
  OWNER TO hrpro_org_move_reader;
REVOKE CREATE ON SCHEMA hr FROM hrpro_org_move_reader;
REVOKE ALL ON FUNCTION hr.organization_subtree_has_current_assignments(uuid,uuid[])
  FROM PUBLIC;
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='hrpro_api') THEN
    EXECUTE 'GRANT EXECUTE ON FUNCTION hr.organization_subtree_has_current_assignments(uuid,uuid[]) TO hrpro_api';
  END IF;
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='hr_dev_api') THEN
    EXECUTE 'GRANT EXECUTE ON FUNCTION hr.organization_subtree_has_current_assignments(uuid,uuid[]) TO hr_dev_api';
  END IF;
END
$$;

CREATE FUNCTION hr.protect_organization_unit_current_employee_links()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
BEGIN
  IF NEW.branch_id IS DISTINCT FROM OLD.branch_id AND EXISTS(
    SELECT 1 FROM hr.employee e
    WHERE e.company_id=OLD.company_id AND e.organization_unit_id=OLD.id
  ) THEN
    RAISE EXCEPTION 'organization subtree has current employee assignments'
      USING ERRCODE='P0412';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.protect_organization_unit_current_employee_links() FROM PUBLIC;

CREATE TRIGGER organization_unit_current_employee_links
BEFORE UPDATE OF branch_id ON hr.organization_unit
FOR EACH ROW EXECUTE FUNCTION hr.protect_organization_unit_current_employee_links();

CREATE FUNCTION hr.validate_organization_unit_final_tree()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE
  current_unit hr.organization_unit;
  current_parent hr.organization_unit;
  child record;
  branch_archived timestamptz;
  branch_changed boolean;
  parent_changed boolean;
  has_cycle boolean := false;
BEGIN
  SELECT * INTO current_unit FROM hr.organization_unit
    WHERE company_id=NEW.company_id AND id=NEW.id;
  IF NOT FOUND THEN
    RETURN NULL;
  END IF;
  IF TG_OP='INSERT' THEN
    branch_changed := true;
    parent_changed := true;
  ELSE
    branch_changed := NEW.branch_id IS DISTINCT FROM OLD.branch_id;
    parent_changed := NEW.parent_id IS DISTINCT FROM OLD.parent_id;
  END IF;

  IF current_unit.branch_id IS NOT NULL AND
    (current_unit.archived_at IS NULL OR branch_changed) THEN
    SELECT b.archived_at INTO branch_archived FROM hr.branch b
      WHERE b.company_id=current_unit.company_id AND b.id=current_unit.branch_id;
    IF NOT FOUND OR branch_archived IS NOT NULL THEN
      RAISE EXCEPTION 'organization branch is unavailable' USING ERRCODE='P0409';
    END IF;
  END IF;

  IF current_unit.archived_at IS NOT NULL AND NOT branch_changed THEN
    RETURN NULL;
  END IF;
  IF (current_unit.kind='department' AND current_unit.parent_id IS NOT NULL) OR
    (current_unit.kind IN ('section','team') AND current_unit.parent_id IS NULL) THEN
    RAISE EXCEPTION 'invalid organization level' USING ERRCODE='23514';
  END IF;
  IF current_unit.parent_id IS NOT NULL THEN
    SELECT * INTO current_parent FROM hr.organization_unit p
      WHERE p.company_id=current_unit.company_id AND p.id=current_unit.parent_id;
    IF NOT FOUND OR
      (current_unit.archived_at IS NULL AND current_parent.archived_at IS NOT NULL) OR
      current_parent.branch_id IS DISTINCT FROM current_unit.branch_id THEN
      RAISE EXCEPTION 'invalid organization parent' USING ERRCODE='P0409';
    END IF;
    IF (current_unit.kind='section' AND current_parent.kind<>'department') OR
      (current_unit.kind='team' AND current_parent.kind NOT IN ('department','section')) OR
      (current_unit.kind='cost_center' AND
        current_parent.kind NOT IN ('department','section','team')) THEN
      RAISE EXCEPTION 'invalid parent level' USING ERRCODE='23514';
    END IF;
  END IF;

  FOR child IN
    SELECT c.kind,c.branch_id,c.archived_at
    FROM hr.organization_unit c
    WHERE c.company_id=current_unit.company_id AND c.parent_id=current_unit.id
      AND (branch_changed OR c.archived_at IS NULL)
  LOOP
    IF child.branch_id IS DISTINCT FROM current_unit.branch_id OR
      (child.archived_at IS NULL AND current_unit.archived_at IS NOT NULL) THEN
      RAISE EXCEPTION 'organization child branch is inconsistent' USING ERRCODE='P0409';
    END IF;
    IF (child.kind='section' AND current_unit.kind<>'department') OR
      (child.kind='team' AND current_unit.kind NOT IN ('department','section')) OR
      (child.kind='cost_center' AND
        current_unit.kind NOT IN ('department','section','team')) THEN
      RAISE EXCEPTION 'existing children conflict with this change' USING ERRCODE='P0409';
    END IF;
  END LOOP;

  IF parent_changed THEN
    WITH RECURSIVE ancestors(id,parent_id,path,cycle) AS (
      SELECT current_unit.id,current_unit.parent_id,
        ARRAY[current_unit.id]::uuid[],false
      UNION ALL
      SELECT p.id,p.parent_id,ancestors.path||p.id,p.id=ANY(ancestors.path)
      FROM ancestors JOIN hr.organization_unit p
        ON p.company_id=current_unit.company_id AND p.id=ancestors.parent_id
      WHERE ancestors.parent_id IS NOT NULL AND NOT ancestors.cycle
    )
    SELECT COALESCE(bool_or(cycle),false) INTO has_cycle FROM ancestors;
    IF has_cycle THEN
      RAISE EXCEPTION 'cyclic organization hierarchy' USING ERRCODE='23514';
    END IF;
  END IF;
  RETURN NULL;
END
$$;
REVOKE ALL ON FUNCTION hr.validate_organization_unit_final_tree() FROM PUBLIC;

CREATE CONSTRAINT TRIGGER organization_unit_final_tree_integrity
AFTER INSERT OR UPDATE ON hr.organization_unit
DEFERRABLE INITIALLY DEFERRED
FOR EACH ROW EXECUTE FUNCTION hr.validate_organization_unit_final_tree();
