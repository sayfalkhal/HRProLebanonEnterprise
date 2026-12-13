ALTER TABLE hr.branch ADD CONSTRAINT branch_company_id_id_key UNIQUE(company_id,id);

CREATE TABLE hr.organization_unit (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES hr.company(id),
  branch_id uuid,
  parent_id uuid,
  kind text NOT NULL CHECK (kind IN ('department','section','team','cost_center')),
  code text NOT NULL CHECK (code ~ '^[A-Z0-9_-]{2,20}$'),
  name_ar text NOT NULL CHECK (length(trim(name_ar)) BETWEEN 1 AND 160),
  name_en text NOT NULL CHECK (length(trim(name_en)) BETWEEN 1 AND 160),
  name_fr text NOT NULL CHECK (length(trim(name_fr)) BETWEEN 1 AND 160),
  version integer NOT NULL DEFAULT 1 CHECK (version > 0),
  archived_at timestamptz,
  FOREIGN KEY(company_id,branch_id) REFERENCES hr.branch(company_id,id),
  FOREIGN KEY(company_id,parent_id) REFERENCES hr.organization_unit(company_id,id),
  UNIQUE(company_id,id),
  UNIQUE(company_id,code)
);
CREATE INDEX organization_unit_parent_idx ON hr.organization_unit(company_id,parent_id,code);
ALTER TABLE hr.organization_unit ENABLE ROW LEVEL SECURITY;
CREATE POLICY organization_unit_read ON hr.organization_unit FOR SELECT USING (
  hr.can_access(company_id,'organization.read') OR hr.can_access(company_id,'organization.manage'));
CREATE POLICY organization_unit_create ON hr.organization_unit FOR INSERT WITH CHECK (
  hr.can_access(company_id,'organization.manage') AND version=1 AND archived_at IS NULL);
CREATE POLICY organization_unit_edit ON hr.organization_unit FOR UPDATE USING (
  hr.can_access(company_id,'organization.manage') AND archived_at IS NULL)
  WITH CHECK(hr.can_access(company_id,'organization.manage'));

CREATE FUNCTION hr.check_organization_unit()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,hr AS $$
DECLARE
  parent hr.organization_unit;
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
    IF NOT FOUND OR parent.archived_at IS NOT NULL OR
      parent.branch_id IS DISTINCT FROM NEW.branch_id THEN
      RAISE EXCEPTION 'invalid organization parent' USING ERRCODE='P0409';
    END IF;
    IF (NEW.kind='section' AND parent.kind<>'department') OR
      (NEW.kind='team' AND parent.kind NOT IN ('department','section')) OR
      (NEW.kind='cost_center' AND parent.kind NOT IN ('department','section','team')) THEN
      RAISE EXCEPTION 'invalid parent level' USING ERRCODE='23514';
    END IF;
    IF TG_OP='UPDATE' AND EXISTS(
      WITH RECURSIVE descendants(id) AS (
        SELECT id FROM hr.organization_unit WHERE company_id=NEW.company_id AND id=NEW.id
        UNION ALL
        SELECT child.id FROM hr.organization_unit child JOIN descendants d ON child.parent_id=d.id
        WHERE child.company_id=NEW.company_id
      ) SELECT 1 FROM descendants WHERE id=NEW.parent_id
    ) THEN
      RAISE EXCEPTION 'cyclic organization hierarchy' USING ERRCODE='23514';
    END IF;
  END IF;
  IF EXISTS(
    SELECT 1 FROM hr.organization_unit child WHERE child.company_id=NEW.company_id
      AND child.parent_id=NEW.id AND child.archived_at IS NULL AND (
        child.branch_id IS DISTINCT FROM NEW.branch_id OR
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
CREATE TRIGGER organization_unit_validate
BEFORE INSERT OR UPDATE ON hr.organization_unit
FOR EACH ROW EXECUTE FUNCTION hr.check_organization_unit();
