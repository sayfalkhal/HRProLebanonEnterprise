CREATE TABLE hr.company_role (
  company_id uuid NOT NULL REFERENCES hr.company(id),
  role_code text NOT NULL CHECK (role_code ~ '^[a-z][a-z0-9_]{1,39}$'),
  title text NOT NULL CHECK (length(trim(title)) > 0),
  PRIMARY KEY (company_id, role_code)
);

CREATE TABLE hr.role_permission (
  company_id uuid NOT NULL,
  role_code text NOT NULL,
  permission text NOT NULL CHECK (permission ~ '^[a-z][a-z_.]{2,79}$'),
  PRIMARY KEY (company_id, role_code, permission),
  FOREIGN KEY (company_id, role_code) REFERENCES hr.company_role(company_id, role_code)
);

CREATE TABLE hr.user_company_role (
  company_id uuid NOT NULL,
  user_id uuid NOT NULL,
  role_code text NOT NULL,
  PRIMARY KEY (company_id, user_id, role_code),
  FOREIGN KEY (company_id, user_id) REFERENCES hr.membership(company_id, user_id),
  FOREIGN KEY (company_id, role_code) REFERENCES hr.company_role(company_id, role_code)
);

CREATE INDEX user_company_role_actor_idx ON hr.user_company_role(user_id, company_id);

ALTER TABLE hr.company_role ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.role_permission ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.user_company_role ENABLE ROW LEVEL SECURITY;

CREATE POLICY own_company_roles ON hr.user_company_role
  FOR SELECT USING (user_id = hr.actor_id());

CREATE POLICY assigned_role_permissions ON hr.role_permission
  FOR SELECT USING (EXISTS (
    SELECT 1 FROM hr.user_company_role u
    WHERE u.company_id = role_permission.company_id AND u.role_code = role_permission.role_code
  ));

CREATE POLICY assigned_roles ON hr.company_role
  FOR SELECT USING (EXISTS (
    SELECT 1 FROM hr.user_company_role u
    WHERE u.company_id = company_role.company_id AND u.role_code = company_role.role_code
  ));

CREATE FUNCTION hr.can_access(p_company_id uuid, p_permission text)
RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER AS $$
  SELECT EXISTS (
    SELECT 1 FROM hr.permission_grant g
    WHERE g.company_id = p_company_id AND g.user_id = hr.actor_id() AND g.permission = p_permission
    UNION ALL
    SELECT 1 FROM hr.user_company_role u
    JOIN hr.role_permission p USING (company_id, role_code)
    WHERE u.company_id = p_company_id AND u.user_id = hr.actor_id() AND p.permission = p_permission
  )
$$;

REVOKE ALL ON FUNCTION hr.can_access(uuid,text) FROM PUBLIC;
ALTER POLICY company_read ON hr.company
  USING (archived_at IS NULL AND hr.can_access(id, 'company.read'));

