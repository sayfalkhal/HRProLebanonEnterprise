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

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='hrpro_org_move_writer') THEN
    CREATE ROLE hrpro_org_move_writer NOLOGIN BYPASSRLS NOCREATEDB NOCREATEROLE NOINHERIT;
  END IF;
END
$$;

ALTER ROLE hrpro_org_move_writer NOLOGIN BYPASSRLS NOCREATEDB NOCREATEROLE NOINHERIT;
GRANT USAGE ON SCHEMA hr TO hrpro_org_move_writer;
GRANT SELECT (id,company_id,branch_id,parent_id,kind,code,name_ar,name_en,name_fr,version,archived_at)
  ON hr.organization_unit TO hrpro_org_move_writer;
GRANT UPDATE (branch_id,parent_id,version)
  ON hr.organization_unit TO hrpro_org_move_writer;
GRANT SELECT (id,company_id,archived_at) ON hr.branch TO hrpro_org_move_writer;
GRANT EXECUTE ON FUNCTION hr.actor_id(),hr.can_access(uuid,text),
  hr.organization_subtree_has_current_assignments(uuid,uuid[])
  TO hrpro_org_move_writer;
GRANT CREATE ON SCHEMA hr TO hrpro_org_move_writer;

CREATE FUNCTION hr.move_organization_subtree(
  p_company_id uuid,
  p_root_id uuid,
  p_source_branch_id uuid,
  p_destination_branch_id uuid,
  p_parent_id uuid,
  p_unit_ids uuid[],
  p_versions integer[]
) RETURNS TABLE(
  id text,company_id text,branch_id text,parent_id text,kind text,
  code text,name_ar text,name_en text,name_fr text,version integer,
  archived boolean,depth integer,parent_code text,branch_code text
)
LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE
  row_count integer;
  tree_count integer;
  branch_ids uuid[];
  subtree_ids uuid[];
  root_kind text;
  parent_kind text;
  has_cycle boolean;
  too_deep boolean;
BEGIN
  SELECT count(DISTINCT item.id) INTO row_count
  FROM unnest(p_unit_ids) AS item(id);
  IF p_company_id IS NULL OR p_root_id IS NULL OR p_unit_ids IS NULL OR
    p_versions IS NULL OR cardinality(p_unit_ids)<1 OR
    cardinality(p_unit_ids)>10001 OR cardinality(p_unit_ids)<>cardinality(p_versions) OR
    array_position(p_unit_ids,NULL) IS NOT NULL OR
    array_position(p_versions,NULL) IS NOT NULL OR
    row_count<>cardinality(p_unit_ids) OR
    p_root_id<>ALL(p_unit_ids) OR
    p_source_branch_id IS NOT DISTINCT FROM p_destination_branch_id OR
    (p_parent_id IS NOT NULL AND p_parent_id=ANY(p_unit_ids)) THEN
    RAISE EXCEPTION 'invalid organization subtree move' USING ERRCODE='P0409';
  END IF;
  IF hr.actor_id() IS NULL OR
    NOT hr.can_access(p_company_id,'organization.manage') THEN
    RAISE EXCEPTION 'permission denied' USING ERRCODE='42501';
  END IF;

  PERFORM pg_advisory_xact_lock(
    hashtextextended(p_company_id::text||':organization_tree',0));

  SELECT array_agg(scoped.id ORDER BY scoped.id) INTO branch_ids
  FROM (SELECT DISTINCT branch_id AS id
    FROM unnest(ARRAY[p_source_branch_id,p_destination_branch_id]) AS branch(branch_id)
    WHERE branch_id IS NOT NULL) scoped;
  IF branch_ids IS NOT NULL THEN
    PERFORM b.id FROM hr.branch b
    WHERE b.company_id=p_company_id AND b.id=ANY(branch_ids)
    ORDER BY b.id FOR SHARE;
    SELECT count(*) INTO row_count FROM hr.branch b
    WHERE b.company_id=p_company_id AND b.id=ANY(branch_ids)
      AND b.archived_at IS NULL;
    IF row_count<>cardinality(branch_ids) THEN
      RAISE EXCEPTION 'organization branch is unavailable' USING ERRCODE='P0409';
    END IF;
  END IF;

  WITH RECURSIVE tree(id,depth,path,cycle) AS (
    SELECT unit.id,0,ARRAY[unit.id]::uuid[],false
    FROM hr.organization_unit unit
    WHERE unit.company_id=p_company_id AND unit.id=p_root_id
    UNION ALL
    SELECT child.id,tree.depth+1,tree.path||child.id,child.id=ANY(tree.path)
    FROM tree JOIN hr.organization_unit child
      ON child.company_id=p_company_id AND child.parent_id=tree.id
    WHERE NOT tree.cycle AND tree.depth<4
  ), bounded AS (
    SELECT id,depth,cycle FROM tree LIMIT 10002
  )
  SELECT array_agg(id ORDER BY id),count(*),COALESCE(bool_or(cycle),false),
    COALESCE(bool_or(depth>3),false)
  INTO subtree_ids,tree_count,has_cycle,too_deep FROM bounded;
  IF tree_count<>cardinality(p_unit_ids) OR tree_count>10001 OR has_cycle OR
    too_deep OR EXISTS(
      SELECT 1 FROM unnest(p_unit_ids) AS requested(id)
      WHERE NOT (requested.id=ANY(subtree_ids))
    ) THEN
    RAISE EXCEPTION 'organization subtree changed' USING ERRCODE='P0409';
  END IF;

  PERFORM unit.id FROM hr.organization_unit unit
  WHERE unit.company_id=p_company_id AND unit.id=ANY(p_unit_ids)
  ORDER BY unit.id FOR UPDATE;

  WITH RECURSIVE tree(id,depth,path,cycle) AS (
    SELECT unit.id,0,ARRAY[unit.id]::uuid[],false
    FROM hr.organization_unit unit
    WHERE unit.company_id=p_company_id AND unit.id=p_root_id
    UNION ALL
    SELECT child.id,tree.depth+1,tree.path||child.id,child.id=ANY(tree.path)
    FROM tree JOIN hr.organization_unit child
      ON child.company_id=p_company_id AND child.parent_id=tree.id
    WHERE NOT tree.cycle AND tree.depth<4
  ), bounded AS (
    SELECT id,depth,cycle FROM tree LIMIT 10002
  )
  SELECT array_agg(id ORDER BY id),count(*),COALESCE(bool_or(cycle),false),
    COALESCE(bool_or(depth>3),false)
  INTO subtree_ids,tree_count,has_cycle,too_deep FROM bounded;
  IF tree_count<>cardinality(p_unit_ids) OR tree_count>10001 OR has_cycle OR
    too_deep OR EXISTS(
      SELECT 1 FROM unnest(p_unit_ids) AS requested(id)
      WHERE NOT (requested.id=ANY(subtree_ids))
    ) THEN
    RAISE EXCEPTION 'organization subtree changed' USING ERRCODE='P0409';
  END IF;

  SELECT count(*) INTO row_count FROM hr.organization_unit unit
  WHERE unit.company_id=p_company_id AND unit.id=ANY(p_unit_ids);
  IF row_count<>cardinality(p_unit_ids) OR EXISTS(
    SELECT 1 FROM unnest(p_unit_ids,p_versions) AS expected(id,version)
    LEFT JOIN hr.organization_unit unit
      ON unit.company_id=p_company_id AND unit.id=expected.id
    WHERE unit.id IS NULL OR unit.version<>expected.version OR
      unit.branch_id IS DISTINCT FROM p_source_branch_id
  ) THEN
    RAISE EXCEPTION 'organization subtree changed' USING ERRCODE='P0409';
  END IF;
  IF EXISTS(
    SELECT 1 FROM unnest(p_unit_ids,p_versions) AS expected(id,version)
    JOIN hr.organization_unit unit
      ON unit.company_id=p_company_id AND unit.id=expected.id
    WHERE unit.id=p_root_id AND
      (unit.archived_at IS NOT NULL OR unit.version<>expected.version)
  ) THEN
    RAISE EXCEPTION 'organization root changed' USING ERRCODE='P0409';
  END IF;
  IF NOT EXISTS(
    SELECT 1 FROM unnest(p_unit_ids,p_versions) AS expected(id,version)
    JOIN hr.organization_unit unit
      ON unit.company_id=p_company_id AND unit.id=expected.id
    WHERE unit.id=p_root_id
  ) THEN
    RAISE EXCEPTION 'organization root changed' USING ERRCODE='P0409';
  END IF;

  IF p_parent_id IS NOT NULL THEN
    SELECT unit.kind INTO parent_kind FROM hr.organization_unit unit
    WHERE unit.company_id=p_company_id AND unit.id=p_parent_id
      AND unit.branch_id IS NOT DISTINCT FROM p_destination_branch_id
      AND unit.archived_at IS NULL
    FOR UPDATE;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'invalid organization parent' USING ERRCODE='P0409';
    END IF;
  END IF;
  SELECT unit.kind INTO root_kind FROM hr.organization_unit unit
  WHERE unit.company_id=p_company_id AND unit.id=p_root_id;
  IF (p_parent_id IS NULL AND root_kind IN ('section','team')) OR
    (p_parent_id IS NOT NULL AND NOT (
      (root_kind='section' AND parent_kind='department') OR
      (root_kind='team' AND parent_kind IN ('department','section')) OR
      (root_kind='cost_center' AND parent_kind IN ('department','section','team'))
    )) THEN
    RAISE EXCEPTION 'invalid organization parent' USING ERRCODE='P0409';
  END IF;

  IF hr.organization_subtree_has_current_assignments(p_company_id,p_unit_ids) THEN
    RAISE EXCEPTION 'organization subtree has current employee assignments'
      USING ERRCODE='P0412';
  END IF;

  RETURN QUERY
  WITH expected(id,version) AS (
    SELECT * FROM unnest(p_unit_ids,p_versions)
  )
  UPDATE hr.organization_unit unit SET
    branch_id=p_destination_branch_id,
    parent_id=CASE WHEN unit.id=p_root_id THEN p_parent_id ELSE unit.parent_id END,
    version=unit.version+1
  FROM expected
  WHERE unit.company_id=p_company_id AND unit.id=expected.id
    AND unit.version=expected.version AND unit.branch_id IS NOT DISTINCT FROM p_source_branch_id
  RETURNING unit.id::text,unit.company_id::text,unit.branch_id::text,
    unit.parent_id::text,unit.kind,unit.code,unit.name_ar,unit.name_en,
    unit.name_fr,unit.version,unit.archived_at IS NOT NULL AS archived,
    0 AS depth,NULL::text AS parent_code,NULL::text AS branch_code;
  GET DIAGNOSTICS row_count=ROW_COUNT;
  IF row_count<>cardinality(p_unit_ids) THEN
    RAISE EXCEPTION 'organization subtree changed' USING ERRCODE='P0409';
  END IF;
END
$$;
ALTER FUNCTION hr.move_organization_subtree(uuid,uuid,uuid,uuid,uuid,uuid[],integer[])
  OWNER TO hrpro_org_move_writer;
REVOKE CREATE ON SCHEMA hr FROM hrpro_org_move_writer;
REVOKE ALL ON FUNCTION hr.move_organization_subtree(uuid,uuid,uuid,uuid,uuid,uuid[],integer[])
  FROM PUBLIC;
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='hrpro_api') THEN
    EXECUTE 'GRANT EXECUTE ON FUNCTION hr.move_organization_subtree(uuid,uuid,uuid,uuid,uuid,uuid[],integer[]) TO hrpro_api';
  END IF;
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='hr_dev_api') THEN
    EXECUTE 'GRANT EXECUTE ON FUNCTION hr.move_organization_subtree(uuid,uuid,uuid,uuid,uuid,uuid[],integer[]) TO hr_dev_api';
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
