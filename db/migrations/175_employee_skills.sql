-- Company-scoped skill catalogue, explicit company-authored levels, current
-- employee assignments, and immutable assignment history.
-- No shared level taxonomy, score, or default level is defined here.

CREATE TABLE hr.employee_skill (
  skill_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES hr.company(id),
  skill_key text NOT NULL CHECK (
    skill_key=btrim(skill_key) AND skill_key=lower(skill_key)
    AND skill_key ~ '^[a-z0-9][a-z0-9._-]{0,63}$'),
  name_ar text NOT NULL CHECK (length(btrim(name_ar)) BETWEEN 1 AND 160),
  name_en text NOT NULL CHECK (length(btrim(name_en)) BETWEEN 1 AND 160),
  name_fr text NOT NULL CHECK (length(btrim(name_fr)) BETWEEN 1 AND 160),
  version integer NOT NULL DEFAULT 1 CHECK (version>0),
  archived_at timestamptz,
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_by uuid NOT NULL REFERENCES hr.app_user(id),
  updated_at timestamptz NOT NULL DEFAULT now(),
  last_operation uuid NOT NULL,
  UNIQUE(company_id,skill_id),
  UNIQUE(company_id,skill_key)
);
CREATE INDEX employee_skill_company_active_idx
  ON hr.employee_skill(company_id,skill_key) WHERE archived_at IS NULL;

CREATE TABLE hr.employee_skill_level (
  level_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL,
  skill_id uuid NOT NULL,
  level_key text NOT NULL CHECK (
    level_key=btrim(level_key) AND level_key=lower(level_key)
    AND level_key ~ '^[a-z0-9][a-z0-9._-]{0,63}$'),
  label text NOT NULL CHECK (length(btrim(label)) BETWEEN 1 AND 160),
  version integer NOT NULL DEFAULT 1 CHECK (version>0),
  archived_at timestamptz,
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_by uuid NOT NULL REFERENCES hr.app_user(id),
  updated_at timestamptz NOT NULL DEFAULT now(),
  last_operation uuid NOT NULL,
  UNIQUE(company_id,level_id),
  UNIQUE(company_id,skill_id,level_id),
  UNIQUE(company_id,skill_id,level_key),
  FOREIGN KEY(company_id,skill_id)
    REFERENCES hr.employee_skill(company_id,skill_id)
);
CREATE INDEX employee_skill_level_catalog_idx
  ON hr.employee_skill_level(company_id,skill_id,level_key)
  WHERE archived_at IS NULL;

CREATE TABLE hr.employee_skill_catalog_event (
  event_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL,
  entity_kind text NOT NULL CHECK (entity_kind IN ('skill','level')),
  subject_id uuid NOT NULL,
  skill_id uuid NOT NULL,
  level_id uuid,
  version integer NOT NULL CHECK (version>0),
  event_type text NOT NULL CHECK (event_type IN (
    'skill_created','skill_updated','skill_archived',
    'level_created','level_updated','level_archived')),
  skill_key text NOT NULL,
  skill_name_ar text NOT NULL,
  skill_name_en text NOT NULL,
  skill_name_fr text NOT NULL,
  level_key text,
  level_label text,
  actor_id uuid NOT NULL REFERENCES hr.app_user(id),
  operation_id uuid NOT NULL,
  occurred_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(company_id,entity_kind,subject_id,version),
  UNIQUE(company_id,entity_kind,subject_id,operation_id),
  FOREIGN KEY(company_id,skill_id)
    REFERENCES hr.employee_skill(company_id,skill_id),
  FOREIGN KEY(company_id,skill_id,level_id)
    REFERENCES hr.employee_skill_level(company_id,skill_id,level_id),
  CHECK ((entity_kind='skill' AND subject_id=skill_id AND level_id IS NULL
      AND level_key IS NULL AND level_label IS NULL
      AND event_type LIKE 'skill_%')
    OR (entity_kind='level' AND subject_id=level_id AND level_id IS NOT NULL
      AND level_key IS NOT NULL AND level_label IS NOT NULL
      AND event_type LIKE 'level_%'))
);
CREATE INDEX employee_skill_catalog_event_history_idx
  ON hr.employee_skill_catalog_event(company_id,skill_id,entity_kind,version);

CREATE TABLE hr.employee_skill_assignment (
  assignment_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL,
  employee_id uuid NOT NULL,
  skill_id uuid NOT NULL,
  level_id uuid,
  active boolean NOT NULL DEFAULT true,
  version integer NOT NULL DEFAULT 1 CHECK (version>0),
  updated_by uuid NOT NULL REFERENCES hr.app_user(id),
  last_operation uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(company_id,assignment_id),
  UNIQUE(company_id,employee_id,skill_id),
  FOREIGN KEY(company_id,employee_id)
    REFERENCES hr.employee(company_id,id),
  FOREIGN KEY(company_id,skill_id)
    REFERENCES hr.employee_skill(company_id,skill_id),
  FOREIGN KEY(company_id,skill_id,level_id)
    REFERENCES hr.employee_skill_level(company_id,skill_id,level_id),
  CHECK ((active AND level_id IS NOT NULL) OR (NOT active AND level_id IS NULL))
);
CREATE INDEX employee_skill_assignment_level_idx
  ON hr.employee_skill_assignment(company_id,skill_id,level_id,employee_id)
  WHERE active;

CREATE TABLE hr.employee_skill_event (
  event_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL,
  assignment_id uuid NOT NULL,
  employee_id uuid NOT NULL,
  skill_id uuid NOT NULL,
  version integer NOT NULL CHECK (version>0),
  event_type text NOT NULL CHECK (
    event_type IN ('assigned','level_changed','removed','reassigned')),
  skill_key text NOT NULL,
  skill_name_ar text NOT NULL,
  skill_name_en text NOT NULL,
  skill_name_fr text NOT NULL,
  old_level_id uuid,
  old_level_key text,
  old_level_label text,
  new_level_id uuid,
  new_level_key text,
  new_level_label text,
  actor_id uuid NOT NULL REFERENCES hr.app_user(id),
  operation_id uuid NOT NULL,
  occurred_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(company_id,assignment_id,version),
  UNIQUE(company_id,assignment_id,operation_id),
  FOREIGN KEY(company_id,assignment_id)
    REFERENCES hr.employee_skill_assignment(company_id,assignment_id),
  FOREIGN KEY(company_id,employee_id)
    REFERENCES hr.employee(company_id,id),
  FOREIGN KEY(company_id,skill_id)
    REFERENCES hr.employee_skill(company_id,skill_id),
  CHECK ((old_level_id IS NULL AND old_level_key IS NULL AND old_level_label IS NULL)
      OR (old_level_id IS NOT NULL AND old_level_key IS NOT NULL
        AND old_level_label IS NOT NULL)),
  CHECK ((new_level_id IS NULL AND new_level_key IS NULL AND new_level_label IS NULL)
      OR (new_level_id IS NOT NULL AND new_level_key IS NOT NULL
        AND new_level_label IS NOT NULL))
);
CREATE INDEX employee_skill_event_history_idx
  ON hr.employee_skill_event(
    company_id,employee_id,skill_id,occurred_at DESC,event_id DESC);

CREATE FUNCTION hr.forbid_employee_skill_truncate()
RETURNS trigger LANGUAGE plpgsql
SET search_path=pg_catalog AS $$
BEGIN
  RAISE EXCEPTION 'skill catalogue and assignments cannot be truncated'
    USING ERRCODE='42501';
END
$$;
REVOKE ALL ON FUNCTION hr.forbid_employee_skill_truncate() FROM PUBLIC,hr_app;
CREATE TRIGGER employee_skill_no_truncate
  BEFORE TRUNCATE ON hr.employee_skill
  FOR EACH STATEMENT EXECUTE FUNCTION hr.forbid_employee_skill_truncate();
CREATE TRIGGER employee_skill_level_no_truncate
  BEFORE TRUNCATE ON hr.employee_skill_level
  FOR EACH STATEMENT EXECUTE FUNCTION hr.forbid_employee_skill_truncate();
CREATE TRIGGER employee_skill_assignment_no_truncate
  BEFORE TRUNCATE ON hr.employee_skill_assignment
  FOR EACH STATEMENT EXECUTE FUNCTION hr.forbid_employee_skill_truncate();
REVOKE TRUNCATE ON hr.employee_skill,hr.employee_skill_level,
  hr.employee_skill_assignment FROM PUBLIC,hr_app;
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='hr_dev_api') THEN
    EXECUTE 'REVOKE TRUNCATE ON hr.employee_skill,hr.employee_skill_level,hr.employee_skill_assignment FROM hr_dev_api';
  END IF;
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='hrpro_api') THEN
    EXECUTE 'REVOKE TRUNCATE ON hr.employee_skill,hr.employee_skill_level,hr.employee_skill_assignment FROM hrpro_api';
  END IF;
END
$$;

ALTER TABLE hr.employee_skill ENABLE ROW LEVEL SECURITY;
CREATE POLICY employee_skill_read ON hr.employee_skill FOR SELECT USING (
  hr.can_access(company_id,'employee.read')
  OR hr.can_access(company_id,'employee.manage'));
CREATE POLICY employee_skill_create ON hr.employee_skill FOR INSERT WITH CHECK (
  hr.can_access(company_id,'employee.manage')
  AND created_by=hr.actor_id() AND updated_by=hr.actor_id()
  AND version=1 AND archived_at IS NULL);
CREATE POLICY employee_skill_edit ON hr.employee_skill FOR UPDATE
  USING (hr.can_access(company_id,'employee.manage'))
  WITH CHECK (hr.can_access(company_id,'employee.manage')
    AND updated_by=hr.actor_id());

ALTER TABLE hr.employee_skill_level ENABLE ROW LEVEL SECURITY;
CREATE POLICY employee_skill_level_read ON hr.employee_skill_level FOR SELECT USING (
  hr.can_access(company_id,'employee.read')
  OR hr.can_access(company_id,'employee.manage'));
CREATE POLICY employee_skill_level_create ON hr.employee_skill_level FOR INSERT WITH CHECK (
  hr.can_access(company_id,'employee.manage')
  AND created_by=hr.actor_id() AND updated_by=hr.actor_id()
  AND version=1 AND archived_at IS NULL);
CREATE POLICY employee_skill_level_edit ON hr.employee_skill_level FOR UPDATE
  USING (hr.can_access(company_id,'employee.manage'))
  WITH CHECK (hr.can_access(company_id,'employee.manage')
    AND updated_by=hr.actor_id());

ALTER TABLE hr.employee_skill_catalog_event ENABLE ROW LEVEL SECURITY;
CREATE POLICY employee_skill_catalog_event_read ON hr.employee_skill_catalog_event
  FOR SELECT USING (
    hr.can_access(company_id,'employee.read')
    OR hr.can_access(company_id,'employee.manage'));
REVOKE INSERT,UPDATE,DELETE,TRUNCATE
  ON hr.employee_skill_catalog_event FROM PUBLIC,hr_app;
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='hr_dev_api') THEN
    EXECUTE 'REVOKE INSERT,UPDATE,DELETE,TRUNCATE ON hr.employee_skill_catalog_event FROM hr_dev_api';
  END IF;
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='hrpro_api') THEN
    EXECUTE 'REVOKE INSERT,UPDATE,DELETE,TRUNCATE ON hr.employee_skill_catalog_event FROM hrpro_api';
  END IF;
END
$$;

ALTER TABLE hr.employee_skill_assignment ENABLE ROW LEVEL SECURITY;
CREATE POLICY employee_skill_assignment_read ON hr.employee_skill_assignment
  FOR SELECT USING (
    hr.can_access(company_id,'employee.read')
    OR hr.can_access(company_id,'employee.manage')
    OR hr.employee_has_access(company_id,employee_id,'employee.read')
    OR hr.employee_has_access(company_id,employee_id,'employee.manage'));
CREATE POLICY employee_skill_assignment_create ON hr.employee_skill_assignment
  FOR INSERT WITH CHECK (
    hr.employee_has_access(company_id,employee_id,'employee.manage')
    AND updated_by=hr.actor_id() AND active AND version=1);
CREATE POLICY employee_skill_assignment_edit ON hr.employee_skill_assignment
  FOR UPDATE USING (
    hr.employee_has_access(company_id,employee_id,'employee.manage'))
  WITH CHECK (
    hr.employee_has_access(company_id,employee_id,'employee.manage')
    AND updated_by=hr.actor_id());

ALTER TABLE hr.employee_skill_event ENABLE ROW LEVEL SECURITY;
CREATE POLICY employee_skill_event_read ON hr.employee_skill_event
  FOR SELECT USING (
    hr.can_access(company_id,'employee.read')
    OR hr.can_access(company_id,'employee.manage')
    OR hr.employee_has_access(company_id,employee_id,'employee.read')
    OR hr.employee_has_access(company_id,employee_id,'employee.manage'));
REVOKE INSERT,UPDATE,DELETE,TRUNCATE
  ON hr.employee_skill_event FROM PUBLIC,hr_app;
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='hr_dev_api') THEN
    EXECUTE 'REVOKE INSERT,UPDATE,DELETE,TRUNCATE ON hr.employee_skill_event FROM hr_dev_api';
  END IF;
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='hrpro_api') THEN
    EXECUTE 'REVOKE INSERT,UPDATE,DELETE,TRUNCATE ON hr.employee_skill_event FROM hrpro_api';
  END IF;
END
$$;

CREATE FUNCTION hr.guard_employee_skill_catalog()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
DECLARE actor uuid; operation uuid;
BEGIN
  IF TG_OP='DELETE' THEN
    RAISE EXCEPTION 'skill catalogue history is retained'
      USING ERRCODE='42501';
  END IF;
  actor:=hr.actor_id();
  operation:=NULLIF(current_setting('hr.operation_id',true),'')::uuid;
  IF actor IS NULL OR operation IS NULL OR NEW.updated_by IS DISTINCT FROM actor
      OR NEW.last_operation IS DISTINCT FROM operation THEN
    RAISE EXCEPTION 'skill catalogue mutation requires actor and operation'
      USING ERRCODE='42501';
  END IF;
  IF TG_OP='INSERT' THEN
    IF NEW.created_by IS DISTINCT FROM actor OR NEW.version<>1
        OR NEW.archived_at IS NOT NULL THEN
      RAISE EXCEPTION 'invalid skill creation'
        USING ERRCODE='23514';
    END IF;
  ELSE
    IF NEW.skill_id IS DISTINCT FROM OLD.skill_id
        OR NEW.company_id IS DISTINCT FROM OLD.company_id
        OR NEW.created_by IS DISTINCT FROM OLD.created_by
        OR NEW.created_at IS DISTINCT FROM OLD.created_at
        OR NEW.version<>OLD.version+1
        OR (OLD.archived_at IS NOT NULL AND NEW.archived_at IS NULL)
        OR (NEW.skill_key IS NOT DISTINCT FROM OLD.skill_key
          AND NEW.name_ar IS NOT DISTINCT FROM OLD.name_ar
          AND NEW.name_en IS NOT DISTINCT FROM OLD.name_en
          AND NEW.name_fr IS NOT DISTINCT FROM OLD.name_fr
          AND NEW.archived_at IS NOT DISTINCT FROM OLD.archived_at) THEN
      RAISE EXCEPTION 'skill identity is immutable and version must advance'
        USING ERRCODE='23514';
    END IF;
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_employee_skill_catalog() FROM PUBLIC;
CREATE TRIGGER employee_skill_catalog_guard
  BEFORE INSERT OR UPDATE OR DELETE ON hr.employee_skill
  FOR EACH ROW EXECUTE FUNCTION hr.guard_employee_skill_catalog();

CREATE FUNCTION hr.guard_employee_skill_level_catalog()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
DECLARE actor uuid; operation uuid;
BEGIN
  IF TG_OP='DELETE' THEN
    RAISE EXCEPTION 'skill level catalogue history is retained'
      USING ERRCODE='42501';
  END IF;
  actor:=hr.actor_id();
  operation:=NULLIF(current_setting('hr.operation_id',true),'')::uuid;
  IF actor IS NULL OR operation IS NULL OR NEW.updated_by IS DISTINCT FROM actor
      OR NEW.last_operation IS DISTINCT FROM operation THEN
    RAISE EXCEPTION 'skill level mutation requires actor and operation'
      USING ERRCODE='42501';
  END IF;
  IF TG_OP='INSERT' THEN
    IF NEW.created_by IS DISTINCT FROM actor OR NEW.version<>1
        OR NEW.archived_at IS NOT NULL
        OR NOT EXISTS (SELECT 1 FROM hr.employee_skill s
          WHERE s.company_id=NEW.company_id AND s.skill_id=NEW.skill_id
            AND s.archived_at IS NULL) THEN
      RAISE EXCEPTION 'invalid skill level creation'
        USING ERRCODE='P0409';
    END IF;
  ELSE
    IF NEW.level_id IS DISTINCT FROM OLD.level_id
        OR NEW.company_id IS DISTINCT FROM OLD.company_id
        OR NEW.skill_id IS DISTINCT FROM OLD.skill_id
        OR NEW.created_by IS DISTINCT FROM OLD.created_by
        OR NEW.created_at IS DISTINCT FROM OLD.created_at
        OR NEW.version<>OLD.version+1
        OR (OLD.archived_at IS NOT NULL AND NEW.archived_at IS NULL)
        OR (NEW.level_key IS NOT DISTINCT FROM OLD.level_key
          AND NEW.label IS NOT DISTINCT FROM OLD.label
          AND NEW.archived_at IS NOT DISTINCT FROM OLD.archived_at) THEN
      RAISE EXCEPTION 'skill level identity is immutable and version must advance'
        USING ERRCODE='23514';
    END IF;
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_employee_skill_level_catalog() FROM PUBLIC;
CREATE TRIGGER employee_skill_level_catalog_guard
  BEFORE INSERT OR UPDATE OR DELETE ON hr.employee_skill_level
  FOR EACH ROW EXECUTE FUNCTION hr.guard_employee_skill_level_catalog();

CREATE FUNCTION hr.write_employee_skill_catalog_event()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
DECLARE event_type text; subject uuid; level uuid; level_key_value text;
        label_value text; skill_key_value text; name_ar_value text;
        name_en_value text; name_fr_value text;
BEGIN
  IF TG_TABLE_NAME='employee_skill' THEN
    subject:=NEW.skill_id;
    IF TG_OP='INSERT' THEN
      event_type:='skill_created';
    ELSIF OLD.archived_at IS NULL AND NEW.archived_at IS NOT NULL THEN
      event_type:='skill_archived';
    ELSE
      event_type:='skill_updated';
    END IF;
    skill_key_value:=NEW.skill_key;
    name_ar_value:=NEW.name_ar;
    name_en_value:=NEW.name_en;
    name_fr_value:=NEW.name_fr;
  ELSE
    subject:=NEW.level_id;
    level:=NEW.level_id;
    IF TG_OP='INSERT' THEN
      event_type:='level_created';
    ELSIF OLD.archived_at IS NULL AND NEW.archived_at IS NOT NULL THEN
      event_type:='level_archived';
    ELSE
      event_type:='level_updated';
    END IF;
    level_key_value:=NEW.level_key;
    label_value:=NEW.label;
    SELECT s.skill_key,s.name_ar,s.name_en,s.name_fr
      INTO skill_key_value,name_ar_value,name_en_value,name_fr_value
      FROM hr.employee_skill s
      WHERE s.company_id=NEW.company_id AND s.skill_id=NEW.skill_id;
  END IF;
  INSERT INTO hr.employee_skill_catalog_event(
    company_id,entity_kind,subject_id,skill_id,level_id,version,event_type,
    skill_key,skill_name_ar,skill_name_en,skill_name_fr,level_key,level_label,
    actor_id,operation_id)
  VALUES(NEW.company_id,
    CASE WHEN TG_TABLE_NAME='employee_skill' THEN 'skill' ELSE 'level' END,
    subject,CASE WHEN TG_TABLE_NAME='employee_skill' THEN NEW.skill_id
      ELSE NEW.skill_id END,level,NEW.version,event_type,skill_key_value,
    name_ar_value,name_en_value,name_fr_value,level_key_value,label_value,
    NEW.updated_by,NEW.last_operation);
  RETURN NULL;
END
$$;
REVOKE ALL ON FUNCTION hr.write_employee_skill_catalog_event() FROM PUBLIC;
CREATE TRIGGER employee_skill_catalog_event_write
  AFTER INSERT OR UPDATE ON hr.employee_skill
  FOR EACH ROW EXECUTE FUNCTION hr.write_employee_skill_catalog_event();
CREATE TRIGGER employee_skill_level_catalog_event_write
  AFTER INSERT OR UPDATE ON hr.employee_skill_level
  FOR EACH ROW EXECUTE FUNCTION hr.write_employee_skill_catalog_event();

CREATE FUNCTION hr.guard_employee_skill_catalog_event_append_only()
RETURNS trigger LANGUAGE plpgsql
SET search_path=pg_catalog AS $$
BEGIN
  RAISE EXCEPTION 'skill catalogue events are append only'
    USING ERRCODE='42501';
END
$$;
REVOKE ALL ON FUNCTION hr.guard_employee_skill_catalog_event_append_only()
  FROM PUBLIC,hr_app;
CREATE TRIGGER employee_skill_catalog_event_append_only
  BEFORE UPDATE OR DELETE OR TRUNCATE ON hr.employee_skill_catalog_event
  FOR EACH STATEMENT EXECUTE FUNCTION
    hr.guard_employee_skill_catalog_event_append_only();

CREATE FUNCTION hr.require_employee_skill_catalog_event()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
BEGIN
  IF TG_TABLE_NAME='employee_skill' THEN
    IF NOT EXISTS (
      SELECT 1 FROM hr.employee_skill_catalog_event e
      WHERE e.company_id=NEW.company_id AND e.entity_kind='skill'
        AND e.subject_id=NEW.skill_id AND e.version=NEW.version
        AND e.actor_id=NEW.updated_by AND e.operation_id=NEW.last_operation) THEN
      RAISE EXCEPTION 'skill version lacks its catalogue event'
        USING ERRCODE='P0409';
    END IF;
  ELSE
    IF NOT EXISTS (
      SELECT 1 FROM hr.employee_skill_catalog_event e
      WHERE e.company_id=NEW.company_id AND e.entity_kind='level'
        AND e.subject_id=NEW.level_id AND e.version=NEW.version
        AND e.actor_id=NEW.updated_by AND e.operation_id=NEW.last_operation) THEN
      RAISE EXCEPTION 'skill level version lacks its catalogue event'
        USING ERRCODE='P0409';
    END IF;
  END IF;
  RETURN NULL;
END
$$;
REVOKE ALL ON FUNCTION hr.require_employee_skill_catalog_event() FROM PUBLIC;
CREATE CONSTRAINT TRIGGER employee_skill_catalog_event_presence
  AFTER INSERT OR UPDATE ON hr.employee_skill
  DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW EXECUTE FUNCTION hr.require_employee_skill_catalog_event();
CREATE CONSTRAINT TRIGGER employee_skill_level_catalog_event_presence
  AFTER INSERT OR UPDATE ON hr.employee_skill_level
  DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW EXECUTE FUNCTION hr.require_employee_skill_catalog_event();

CREATE FUNCTION hr.guard_employee_skill_assignment()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
DECLARE actor uuid; operation uuid;
BEGIN
  IF TG_OP='DELETE' THEN
    RAISE EXCEPTION 'skill assignments are retained as history'
      USING ERRCODE='42501';
  END IF;
  actor:=hr.actor_id();
  operation:=NULLIF(current_setting('hr.operation_id',true),'')::uuid;
  IF actor IS NULL OR operation IS NULL OR NEW.updated_by IS DISTINCT FROM actor
      OR NEW.last_operation IS DISTINCT FROM operation THEN
    RAISE EXCEPTION 'skill assignment requires actor and operation'
      USING ERRCODE='42501';
  END IF;
  IF TG_OP='INSERT' THEN
    IF NEW.active IS DISTINCT FROM true OR NEW.level_id IS NULL
        OR NEW.version<>1 THEN
      RAISE EXCEPTION 'new skill assignment must start active at version one'
        USING ERRCODE='23514';
    END IF;
  ELSE
    IF NEW.assignment_id IS DISTINCT FROM OLD.assignment_id
        OR NEW.company_id IS DISTINCT FROM OLD.company_id
        OR NEW.employee_id IS DISTINCT FROM OLD.employee_id
        OR NEW.skill_id IS DISTINCT FROM OLD.skill_id
        OR NEW.created_at IS DISTINCT FROM OLD.created_at
        OR NEW.version<>OLD.version+1
        OR (NEW.active IS NOT DISTINCT FROM OLD.active
          AND NEW.level_id IS NOT DISTINCT FROM OLD.level_id) THEN
      RAISE EXCEPTION 'skill assignment identity is immutable and version must advance'
        USING ERRCODE='23514';
    END IF;
  END IF;
  IF NEW.active THEN
    IF NEW.level_id IS NULL OR NOT EXISTS (
      SELECT 1 FROM hr.employee_skill s
      JOIN hr.employee_skill_level l
        ON l.company_id=s.company_id AND l.skill_id=s.skill_id
      JOIN hr.employee e ON e.company_id=s.company_id
        AND e.id=NEW.employee_id
      WHERE s.company_id=NEW.company_id AND s.skill_id=NEW.skill_id
        AND e.archived_at IS NULL
        AND s.archived_at IS NULL AND l.level_id=NEW.level_id
        AND l.archived_at IS NULL) THEN
      RAISE EXCEPTION 'active skill assignment requires an active skill and level'
        USING ERRCODE='P0409';
    END IF;
  ELSIF NEW.level_id IS NOT NULL THEN
    RAISE EXCEPTION 'removed skill assignment cannot retain a level'
      USING ERRCODE='23514';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_employee_skill_assignment() FROM PUBLIC;
CREATE TRIGGER employee_skill_assignment_guard
  BEFORE INSERT OR UPDATE OR DELETE ON hr.employee_skill_assignment
  FOR EACH ROW EXECUTE FUNCTION hr.guard_employee_skill_assignment();

CREATE FUNCTION hr.write_employee_skill_event()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
DECLARE old_level_key text; old_level_label text;
        new_level_key text; new_level_label text;
        current_skill hr.employee_skill%ROWTYPE; kind text;
        prior_level_id uuid;
BEGIN
  SELECT * INTO current_skill FROM hr.employee_skill
    WHERE company_id=NEW.company_id AND skill_id=NEW.skill_id;
  IF TG_OP='INSERT' THEN
    kind:='assigned';
  ELSE
    prior_level_id:=OLD.level_id;
    IF NOT OLD.active AND NEW.active THEN
      kind:='reassigned';
    ELSIF OLD.active AND NOT NEW.active THEN
      kind:='removed';
    ELSE
      kind:='level_changed';
    END IF;
  END IF;
  IF prior_level_id IS NOT NULL THEN
    SELECT level_key,label INTO old_level_key,old_level_label
    FROM hr.employee_skill_level
    WHERE company_id=NEW.company_id AND level_id=prior_level_id;
  END IF;
  IF NEW.level_id IS NOT NULL THEN
    SELECT level_key,label INTO new_level_key,new_level_label
    FROM hr.employee_skill_level
    WHERE company_id=NEW.company_id AND level_id=NEW.level_id;
  END IF;
  INSERT INTO hr.employee_skill_event(
    company_id,assignment_id,employee_id,skill_id,version,event_type,
    skill_key,skill_name_ar,skill_name_en,skill_name_fr,
    old_level_id,old_level_key,old_level_label,
    new_level_id,new_level_key,new_level_label,actor_id,operation_id)
  VALUES(NEW.company_id,NEW.assignment_id,NEW.employee_id,NEW.skill_id,
    NEW.version,kind,current_skill.skill_key,current_skill.name_ar,
    current_skill.name_en,current_skill.name_fr,prior_level_id,old_level_key,
    old_level_label,NEW.level_id,new_level_key,new_level_label,
    NEW.updated_by,NEW.last_operation);
  RETURN NULL;
END
$$;
REVOKE ALL ON FUNCTION hr.write_employee_skill_event() FROM PUBLIC;
CREATE TRIGGER employee_skill_assignment_event
  AFTER INSERT OR UPDATE ON hr.employee_skill_assignment
  FOR EACH ROW EXECUTE FUNCTION hr.write_employee_skill_event();

CREATE FUNCTION hr.guard_employee_skill_event_append_only()
RETURNS trigger LANGUAGE plpgsql
SET search_path=pg_catalog AS $$
BEGIN
  RAISE EXCEPTION 'employee skill events are append only'
    USING ERRCODE='42501';
END
$$;
REVOKE ALL ON FUNCTION hr.guard_employee_skill_event_append_only() FROM PUBLIC;
CREATE TRIGGER employee_skill_event_append_only
  BEFORE UPDATE OR DELETE OR TRUNCATE ON hr.employee_skill_event
  FOR EACH STATEMENT EXECUTE FUNCTION hr.guard_employee_skill_event_append_only();

CREATE FUNCTION hr.guard_employee_skill_event_match()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM hr.employee_skill_assignment a
    WHERE a.company_id=NEW.company_id AND a.assignment_id=NEW.assignment_id
      AND a.employee_id=NEW.employee_id AND a.skill_id=NEW.skill_id
      AND a.version=NEW.version AND a.updated_by=NEW.actor_id
      AND a.last_operation=NEW.operation_id) THEN
    RAISE EXCEPTION 'skill event does not match assignment version'
      USING ERRCODE='23514';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_employee_skill_event_match() FROM PUBLIC;
CREATE TRIGGER employee_skill_event_match
  BEFORE INSERT ON hr.employee_skill_event
  FOR EACH ROW EXECUTE FUNCTION hr.guard_employee_skill_event_match();

-- Assignment writes always create their immutable snapshot event in the same
-- transaction. The deferred guard also rejects any mutation missing its event.
CREATE FUNCTION hr.require_employee_skill_event()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM hr.employee_skill_event e
    WHERE e.company_id=NEW.company_id AND e.assignment_id=NEW.assignment_id
      AND e.version=NEW.version AND e.actor_id=NEW.updated_by
      AND e.operation_id=NEW.last_operation) THEN
    RAISE EXCEPTION 'skill assignment version lacks its history event'
      USING ERRCODE='P0409';
  END IF;
  RETURN NULL;
END
$$;
REVOKE ALL ON FUNCTION hr.require_employee_skill_event() FROM PUBLIC;
CREATE CONSTRAINT TRIGGER employee_skill_event_presence
  AFTER INSERT OR UPDATE ON hr.employee_skill_assignment
  DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW EXECUTE FUNCTION hr.require_employee_skill_event();
