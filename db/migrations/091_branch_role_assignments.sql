CREATE TABLE hr.user_branch_role (
  company_id uuid NOT NULL,
  branch_id uuid NOT NULL,
  user_id uuid NOT NULL,
  role_code text NOT NULL,
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (company_id, branch_id, user_id, role_code),
  FOREIGN KEY (company_id, branch_id) REFERENCES hr.branch(company_id, id),
  FOREIGN KEY (company_id, user_id) REFERENCES hr.membership(company_id, user_id),
  FOREIGN KEY (company_id, role_code) REFERENCES hr.company_role(company_id, role_code)
);

CREATE INDEX user_branch_role_actor_idx
  ON hr.user_branch_role(user_id, company_id, branch_id);

CREATE TABLE hr.user_branch_role_version (
  company_id uuid NOT NULL,
  branch_id uuid NOT NULL,
  user_id uuid NOT NULL,
  version integer NOT NULL CHECK (version > 0),
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (company_id, branch_id, user_id),
  FOREIGN KEY (company_id, branch_id) REFERENCES hr.branch(company_id, id),
  FOREIGN KEY (company_id, user_id) REFERENCES hr.membership(company_id, user_id)
);

ALTER TABLE hr.user_branch_role ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.user_branch_role_version ENABLE ROW LEVEL SECURITY;

CREATE FUNCTION hr.can_access_branch(
  p_company_id uuid,
  p_branch_id uuid,
  p_permission text
) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
  SELECT p_branch_id IS NOT NULL
    AND EXISTS (SELECT 1 FROM hr.branch b
      WHERE b.id=p_branch_id AND b.company_id=p_company_id)
    AND EXISTS (SELECT 1 FROM hr.app_user u
      WHERE u.id=hr.actor_id() AND u.disabled_at IS NULL)
    AND (
      hr.can_access(p_company_id,p_permission)
      OR EXISTS (
        SELECT 1
        FROM hr.branch b
        JOIN hr.membership m ON m.company_id=b.company_id
        JOIN hr.user_branch_role ubr
          ON ubr.company_id=b.company_id AND ubr.branch_id=b.id AND ubr.user_id=m.user_id
        JOIN hr.role_permission rp
          ON rp.company_id=ubr.company_id AND rp.role_code=ubr.role_code
        WHERE b.id=p_branch_id AND b.company_id=p_company_id
          AND b.archived_at IS NULL AND m.user_id=hr.actor_id()
          AND rp.permission=p_permission
      )
    )
$$;
REVOKE ALL ON FUNCTION hr.can_access_branch(uuid,uuid,text) FROM PUBLIC;

CREATE POLICY branch_role_read ON hr.user_branch_role FOR SELECT USING (
  hr.can_access(company_id,'company.manage')
  AND hr.can_access_branch(company_id,branch_id,'company.manage')
);
CREATE POLICY branch_role_insert ON hr.user_branch_role FOR INSERT WITH CHECK (
  hr.can_access(company_id,'company.manage')
  AND hr.can_access_branch(company_id,branch_id,'company.manage')
  AND created_by=hr.actor_id()
  AND EXISTS (
    SELECT 1 FROM hr.branch b
    JOIN hr.membership m ON m.company_id=b.company_id
    JOIN hr.app_user u ON u.id=m.user_id
    WHERE b.company_id=user_branch_role.company_id
      AND b.id=user_branch_role.branch_id AND b.archived_at IS NULL
      AND m.user_id=user_branch_role.user_id AND u.disabled_at IS NULL
  )
);
CREATE POLICY branch_role_delete ON hr.user_branch_role FOR DELETE USING (
  hr.can_access(company_id,'company.manage')
  AND hr.can_access_branch(company_id,branch_id,'company.manage')
  AND EXISTS (
    SELECT 1 FROM hr.branch b
    JOIN hr.membership m ON m.company_id=b.company_id
    WHERE b.company_id=user_branch_role.company_id
      AND b.id=user_branch_role.branch_id AND b.archived_at IS NULL
      AND m.user_id=user_branch_role.user_id
  )
);
CREATE POLICY branch_role_version_read ON hr.user_branch_role_version FOR SELECT USING (
  hr.can_access(company_id,'company.manage')
  AND hr.can_access_branch(company_id,branch_id,'company.manage')
);
CREATE POLICY branch_role_version_insert ON hr.user_branch_role_version FOR INSERT WITH CHECK (
  hr.can_access(company_id,'company.manage')
  AND hr.can_access_branch(company_id,branch_id,'company.manage')
  AND EXISTS (
    SELECT 1 FROM hr.branch b
    JOIN hr.membership m ON m.company_id=b.company_id
    WHERE b.company_id=user_branch_role_version.company_id
      AND b.id=user_branch_role_version.branch_id AND b.archived_at IS NULL
      AND m.user_id=user_branch_role_version.user_id
  )
);
CREATE POLICY branch_role_version_update ON hr.user_branch_role_version FOR UPDATE
  USING (hr.can_access(company_id,'company.manage')
    AND hr.can_access_branch(company_id,branch_id,'company.manage') AND EXISTS (
    SELECT 1 FROM hr.branch b
    JOIN hr.membership m ON m.company_id=b.company_id
    WHERE b.company_id=user_branch_role_version.company_id
      AND b.id=user_branch_role_version.branch_id AND b.archived_at IS NULL
      AND m.user_id=user_branch_role_version.user_id
  ))
  WITH CHECK (hr.can_access(company_id,'company.manage')
    AND hr.can_access_branch(company_id,branch_id,'company.manage') AND EXISTS (
    SELECT 1 FROM hr.branch b
    JOIN hr.membership m ON m.company_id=b.company_id
    WHERE b.company_id=user_branch_role_version.company_id
      AND b.id=user_branch_role_version.branch_id AND b.archived_at IS NULL
      AND m.user_id=user_branch_role_version.user_id
  ));

