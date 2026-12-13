CREATE TABLE hr.employee (
  id uuid PRIMARY KEY,
  company_id uuid NOT NULL REFERENCES hr.company(id),
  employee_no text NOT NULL CHECK (employee_no ~ '^[A-Z0-9_-]{2,32}$'),
  status text NOT NULL DEFAULT 'active' CHECK (status IN ('active','suspended','terminated')),
  hire_date date NOT NULL,
  branch_id uuid,
  organization_unit_id uuid,
  version integer NOT NULL DEFAULT 1 CHECK (version > 0),
  archived_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(company_id, employee_no),
  UNIQUE(company_id, id),
  FOREIGN KEY(company_id, branch_id) REFERENCES hr.branch(company_id, id),
  FOREIGN KEY(company_id, organization_unit_id) REFERENCES hr.organization_unit(company_id, id)
);
CREATE INDEX employee_company_status_idx ON hr.employee(company_id, status, employee_no)
  WHERE archived_at IS NULL;
ALTER TABLE hr.employee ENABLE ROW LEVEL SECURITY;
CREATE POLICY employee_read ON hr.employee FOR SELECT USING (
  hr.can_access(company_id,'employee.read')
    OR hr.can_access(company_id,'employee.manage'));
CREATE POLICY employee_create ON hr.employee FOR INSERT WITH CHECK (
  hr.can_access(company_id,'employee.manage') AND version=1 AND archived_at IS NULL);
CREATE POLICY employee_edit ON hr.employee FOR UPDATE USING (
  hr.can_access(company_id,'employee.manage') AND archived_at IS NULL)
  WITH CHECK (hr.can_access(company_id,'employee.manage'));

CREATE TABLE hr.employee_private (
  company_id uuid NOT NULL,
  employee_id uuid NOT NULL,
  payload_ciphertext bytea NOT NULL CHECK (octet_length(payload_ciphertext) BETWEEN 30 AND 65536),
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id, employee_id),
  FOREIGN KEY(company_id, employee_id) REFERENCES hr.employee(company_id, id)
);
ALTER TABLE hr.employee_private ENABLE ROW LEVEL SECURITY;
CREATE POLICY employee_private_read ON hr.employee_private FOR SELECT USING (
  hr.can_access(company_id,'employee.read_sensitive'));
CREATE POLICY employee_private_create ON hr.employee_private FOR INSERT WITH CHECK (
  hr.can_access(company_id,'employee.manage') AND hr.can_access(company_id,'employee.read_sensitive'));
CREATE POLICY employee_private_edit ON hr.employee_private FOR UPDATE USING (
  hr.can_access(company_id,'employee.manage') AND hr.can_access(company_id,'employee.read_sensitive'))
  WITH CHECK (hr.can_access(company_id,'employee.manage') AND hr.can_access(company_id,'employee.read_sensitive'));

CREATE TABLE hr.employee_history (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  company_id uuid NOT NULL,
  employee_id uuid NOT NULL,
  user_id uuid NOT NULL REFERENCES hr.app_user(id),
  action text NOT NULL CHECK (action IN ('created','updated','suspended','reactivated','rehired','terminated','archived')),
  version integer NOT NULL CHECK (version > 0),
  changed_fields text[] NOT NULL DEFAULT '{}',
  occurred_at timestamptz NOT NULL DEFAULT now(),
  FOREIGN KEY(company_id, employee_id) REFERENCES hr.employee(company_id, id)
);
CREATE INDEX employee_history_timeline_idx ON hr.employee_history(company_id, employee_id, occurred_at DESC);
ALTER TABLE hr.employee_history ENABLE ROW LEVEL SECURITY;
CREATE POLICY employee_history_read ON hr.employee_history FOR SELECT USING (
  hr.can_access(company_id,'employee.read') OR hr.can_access(company_id,'employee.manage'));
CREATE POLICY employee_history_append ON hr.employee_history FOR INSERT WITH CHECK (
  hr.can_access(company_id,'employee.manage') AND user_id=hr.actor_id());

CREATE FUNCTION hr.guard_employee_placement()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE
  unit_branch uuid;
  branch_archived timestamptz;
  unit_archived timestamptz;
BEGIN
  IF NEW.branch_id IS NOT NULL THEN
    SELECT archived_at INTO branch_archived FROM hr.branch
      WHERE id=NEW.branch_id AND company_id=NEW.company_id FOR SHARE;
    IF NOT FOUND OR branch_archived IS NOT NULL THEN
      RAISE EXCEPTION 'branch unavailable' USING ERRCODE='P0409';
    END IF;
  END IF;
  IF NEW.organization_unit_id IS NOT NULL THEN
    SELECT branch_id,archived_at INTO unit_branch,unit_archived FROM hr.organization_unit
      WHERE id=NEW.organization_unit_id AND company_id=NEW.company_id FOR SHARE;
    IF NOT FOUND OR unit_archived IS NOT NULL OR
      (unit_branch IS NOT NULL AND unit_branch IS DISTINCT FROM NEW.branch_id) THEN
      RAISE EXCEPTION 'organization unit unavailable' USING ERRCODE='P0409';
    END IF;
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_employee_placement() FROM PUBLIC;
CREATE TRIGGER employee_placement_guard BEFORE INSERT OR UPDATE OF branch_id,organization_unit_id
  ON hr.employee FOR EACH ROW EXECUTE FUNCTION hr.guard_employee_placement();

CREATE OR REPLACE FUNCTION hr.seed_administrator_permissions()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,hr AS $$
BEGIN
  IF NEW.role_code='administrator' THEN
    INSERT INTO hr.role_permission(company_id,role_code,permission) VALUES
      (NEW.company_id,NEW.role_code,'organization.read'),
      (NEW.company_id,NEW.role_code,'organization.manage'),
      (NEW.company_id,NEW.role_code,'employee.read'),
      (NEW.company_id,NEW.role_code,'employee.manage'),
      (NEW.company_id,NEW.role_code,'employee.read_sensitive')
    ON CONFLICT DO NOTHING;
  END IF;
  RETURN NEW;
END
$$;
INSERT INTO hr.role_permission(company_id,role_code,permission)
  SELECT r.company_id,r.role_code,p.permission FROM hr.company_role r
  CROSS JOIN (VALUES('employee.read'),('employee.manage'),('employee.read_sensitive')) AS p(permission)
  WHERE r.role_code='administrator'
  ON CONFLICT DO NOTHING;
