CREATE FUNCTION hr.valid_branch_scope(p_branch_ids uuid[])
RETURNS boolean LANGUAGE sql IMMUTABLE SET search_path=pg_catalog,hr AS $$
  SELECT p_branch_ids IS NOT NULL AND cardinality(p_branch_ids)>0
    AND p_branch_ids=ARRAY(
      SELECT DISTINCT scoped.branch_id
      FROM unnest(p_branch_ids) AS scoped(branch_id)
      ORDER BY scoped.branch_id
    )
$$;
REVOKE ALL ON FUNCTION hr.valid_branch_scope(uuid[]) FROM PUBLIC;

ALTER TABLE hr.operation_receipt
  ADD COLUMN scope_branch_ids uuid[],
  ADD CONSTRAINT operation_receipt_scope_branches_valid
    CHECK (scope_branch_ids IS NULL OR hr.valid_branch_scope(scope_branch_ids));

ALTER POLICY receipt_read ON hr.operation_receipt USING (
  user_id=hr.actor_id() AND (
    (scope_branch_ids IS NULL AND EXISTS (SELECT 1 FROM hr.app_user u
      WHERE u.id=hr.actor_id() AND u.disabled_at IS NULL)
      AND hr.can_access(company_id,permission))
    OR (scope_branch_ids IS NOT NULL AND NOT EXISTS (
      SELECT 1 FROM unnest(scope_branch_ids) AS scoped(branch_id)
      WHERE NOT hr.can_access_branch(company_id,scoped.branch_id,permission)))
  )
);
ALTER POLICY receipt_insert ON hr.operation_receipt WITH CHECK (
  user_id=hr.actor_id() AND response IS NULL AND (
    (scope_branch_ids IS NULL AND EXISTS (SELECT 1 FROM hr.app_user u
      WHERE u.id=hr.actor_id() AND u.disabled_at IS NULL)
      AND hr.can_access(company_id,permission))
    OR (scope_branch_ids IS NOT NULL AND NOT EXISTS (
      SELECT 1 FROM unnest(scope_branch_ids) AS scoped(branch_id)
      WHERE NOT hr.can_access_branch(company_id,scoped.branch_id,permission)))
  )
);
ALTER POLICY receipt_finish ON hr.operation_receipt
  USING (user_id=hr.actor_id() AND response IS NULL AND (
    (scope_branch_ids IS NULL AND EXISTS (SELECT 1 FROM hr.app_user u
      WHERE u.id=hr.actor_id() AND u.disabled_at IS NULL)
      AND hr.can_access(company_id,permission))
    OR (scope_branch_ids IS NOT NULL AND NOT EXISTS (
      SELECT 1 FROM unnest(scope_branch_ids) AS scoped(branch_id)
      WHERE NOT hr.can_access_branch(company_id,scoped.branch_id,permission)))
  ))
  WITH CHECK (user_id=hr.actor_id() AND response IS NOT NULL AND (
    (scope_branch_ids IS NULL AND EXISTS (SELECT 1 FROM hr.app_user u
      WHERE u.id=hr.actor_id() AND u.disabled_at IS NULL)
      AND hr.can_access(company_id,permission))
    OR (scope_branch_ids IS NOT NULL AND NOT EXISTS (
      SELECT 1 FROM unnest(scope_branch_ids) AS scoped(branch_id)
      WHERE NOT hr.can_access_branch(company_id,scoped.branch_id,permission)))
  ));

ALTER POLICY branch_read ON hr.branch USING (
  hr.can_access_branch(company_id,id,'branch.read')
  OR hr.can_access_branch(company_id,id,'branch.manage')
);
ALTER POLICY branch_create ON hr.branch WITH CHECK (
  hr.can_access(company_id,'branch.manage') AND version=1 AND archived_at IS NULL
  AND EXISTS (SELECT 1 FROM hr.app_user u
    WHERE u.id=hr.actor_id() AND u.disabled_at IS NULL)
);
ALTER POLICY branch_edit ON hr.branch
  USING (hr.can_access(company_id,'branch.manage') AND archived_at IS NULL
    AND EXISTS (SELECT 1 FROM hr.app_user u
      WHERE u.id=hr.actor_id() AND u.disabled_at IS NULL))
  WITH CHECK (hr.can_access(company_id,'branch.manage')
    AND EXISTS (SELECT 1 FROM hr.app_user u
      WHERE u.id=hr.actor_id() AND u.disabled_at IS NULL));

ALTER POLICY organization_unit_read ON hr.organization_unit USING (
  (branch_id IS NULL AND EXISTS (SELECT 1 FROM hr.app_user actor_user
    WHERE actor_user.id=hr.actor_id() AND actor_user.disabled_at IS NULL)
    AND (
    hr.can_access(company_id,'organization.read')
    OR hr.can_access(company_id,'organization.manage')
  )) OR (branch_id IS NOT NULL AND (
    hr.can_access_branch(company_id,branch_id,'organization.read')
    OR hr.can_access_branch(company_id,branch_id,'organization.manage')
  ))
);
ALTER POLICY organization_unit_create ON hr.organization_unit WITH CHECK (
  hr.can_access(company_id,'organization.manage') AND version=1 AND archived_at IS NULL
  AND EXISTS (SELECT 1 FROM hr.app_user u
    WHERE u.id=hr.actor_id() AND u.disabled_at IS NULL)
);
ALTER POLICY organization_unit_edit ON hr.organization_unit
  USING (hr.can_access(company_id,'organization.manage') AND archived_at IS NULL
    AND EXISTS (SELECT 1 FROM hr.app_user u
      WHERE u.id=hr.actor_id() AND u.disabled_at IS NULL))
  WITH CHECK (hr.can_access(company_id,'organization.manage')
    AND EXISTS (SELECT 1 FROM hr.app_user u
      WHERE u.id=hr.actor_id() AND u.disabled_at IS NULL));

ALTER POLICY employee_read ON hr.employee USING (
  (branch_id IS NULL AND EXISTS (SELECT 1 FROM hr.app_user actor_user
    WHERE actor_user.id=hr.actor_id() AND actor_user.disabled_at IS NULL)
    AND (
    hr.can_access(company_id,'employee.read')
    OR hr.can_access(company_id,'employee.manage')
  )) OR (branch_id IS NOT NULL AND (
    hr.can_access_branch(company_id,branch_id,'employee.read')
    OR hr.can_access_branch(company_id,branch_id,'employee.manage')
  ))
);
ALTER POLICY employee_create ON hr.employee WITH CHECK (
  EXISTS (SELECT 1 FROM hr.app_user actor_user
    WHERE actor_user.id=hr.actor_id() AND actor_user.disabled_at IS NULL)
  AND ((branch_id IS NULL AND hr.can_access(company_id,'employee.manage'))
    OR (branch_id IS NOT NULL
      AND hr.can_access_branch(company_id,branch_id,'employee.manage')))
  AND version=1 AND archived_at IS NULL
);
ALTER POLICY employee_edit ON hr.employee
  USING (((branch_id IS NULL AND hr.can_access(company_id,'employee.manage'))
      OR (branch_id IS NOT NULL
        AND hr.can_access_branch(company_id,branch_id,'employee.manage')))
    AND archived_at IS NULL
    AND EXISTS (SELECT 1 FROM hr.app_user actor_user
      WHERE actor_user.id=hr.actor_id() AND actor_user.disabled_at IS NULL))
  WITH CHECK (EXISTS (SELECT 1 FROM hr.app_user actor_user
      WHERE actor_user.id=hr.actor_id() AND actor_user.disabled_at IS NULL)
    AND ((branch_id IS NULL AND hr.can_access(company_id,'employee.manage'))
    OR (branch_id IS NOT NULL
      AND hr.can_access_branch(company_id,branch_id,'employee.manage'))));

ALTER POLICY employee_private_read ON hr.employee_private USING (
  EXISTS (SELECT 1 FROM hr.employee e
    WHERE e.company_id=employee_private.company_id
      AND e.id=employee_private.employee_id
      AND ((e.branch_id IS NULL AND EXISTS (SELECT 1 FROM hr.app_user actor_user
            WHERE actor_user.id=hr.actor_id() AND actor_user.disabled_at IS NULL)
          AND hr.can_access(e.company_id,'employee.read_sensitive'))
        OR (e.branch_id IS NOT NULL AND
          hr.can_access_branch(e.company_id,e.branch_id,'employee.read_sensitive'))))
);
ALTER POLICY employee_private_create ON hr.employee_private WITH CHECK (
  EXISTS (SELECT 1 FROM hr.employee e
    WHERE e.company_id=employee_private.company_id
      AND e.id=employee_private.employee_id
      AND ((e.branch_id IS NULL AND EXISTS (SELECT 1 FROM hr.app_user actor_user
            WHERE actor_user.id=hr.actor_id() AND actor_user.disabled_at IS NULL)
          AND hr.can_access(e.company_id,'employee.manage')
          AND hr.can_access(e.company_id,'employee.read_sensitive'))
        OR (e.branch_id IS NOT NULL
          AND hr.can_access_branch(e.company_id,e.branch_id,'employee.manage')
          AND hr.can_access_branch(e.company_id,e.branch_id,'employee.read_sensitive'))))
);
ALTER POLICY employee_private_edit ON hr.employee_private
  USING (EXISTS (SELECT 1 FROM hr.employee e
    WHERE e.company_id=employee_private.company_id
      AND e.id=employee_private.employee_id
      AND ((e.branch_id IS NULL AND EXISTS (SELECT 1 FROM hr.app_user actor_user
            WHERE actor_user.id=hr.actor_id() AND actor_user.disabled_at IS NULL)
          AND hr.can_access(e.company_id,'employee.manage')
          AND hr.can_access(e.company_id,'employee.read_sensitive'))
        OR (e.branch_id IS NOT NULL
          AND hr.can_access_branch(e.company_id,e.branch_id,'employee.manage')
          AND hr.can_access_branch(e.company_id,e.branch_id,'employee.read_sensitive')))))
  WITH CHECK (EXISTS (SELECT 1 FROM hr.employee e
    WHERE e.company_id=employee_private.company_id
      AND e.id=employee_private.employee_id
      AND ((e.branch_id IS NULL AND EXISTS (SELECT 1 FROM hr.app_user actor_user
            WHERE actor_user.id=hr.actor_id() AND actor_user.disabled_at IS NULL)
          AND hr.can_access(e.company_id,'employee.manage')
          AND hr.can_access(e.company_id,'employee.read_sensitive'))
        OR (e.branch_id IS NOT NULL
          AND hr.can_access_branch(e.company_id,e.branch_id,'employee.manage')
          AND hr.can_access_branch(e.company_id,e.branch_id,'employee.read_sensitive')))));

ALTER POLICY employee_private_index_read ON hr.employee_private_index USING (
  EXISTS (SELECT 1 FROM hr.employee e
    WHERE e.company_id=employee_private_index.company_id
      AND e.id=employee_private_index.employee_id
      AND ((e.branch_id IS NULL AND EXISTS (SELECT 1 FROM hr.app_user actor_user
            WHERE actor_user.id=hr.actor_id() AND actor_user.disabled_at IS NULL)
          AND hr.can_access(e.company_id,'employee.manage'))
        OR (e.branch_id IS NOT NULL
          AND hr.can_access_branch(e.company_id,e.branch_id,'employee.manage'))))
);
ALTER POLICY employee_private_index_create ON hr.employee_private_index WITH CHECK (
  EXISTS (SELECT 1 FROM hr.employee e
    WHERE e.company_id=employee_private_index.company_id
      AND e.id=employee_private_index.employee_id
      AND ((e.branch_id IS NULL AND EXISTS (SELECT 1 FROM hr.app_user actor_user
            WHERE actor_user.id=hr.actor_id() AND actor_user.disabled_at IS NULL)
          AND hr.can_access(e.company_id,'employee.manage')
          AND hr.can_access(e.company_id,'employee.read_sensitive'))
        OR (e.branch_id IS NOT NULL
          AND hr.can_access_branch(e.company_id,e.branch_id,'employee.manage')
          AND hr.can_access_branch(e.company_id,e.branch_id,'employee.read_sensitive'))))
);
ALTER POLICY employee_private_index_remove ON hr.employee_private_index USING (
  EXISTS (SELECT 1 FROM hr.employee e
    WHERE e.company_id=employee_private_index.company_id
      AND e.id=employee_private_index.employee_id
      AND ((e.branch_id IS NULL AND EXISTS (SELECT 1 FROM hr.app_user actor_user
            WHERE actor_user.id=hr.actor_id() AND actor_user.disabled_at IS NULL)
          AND hr.can_access(e.company_id,'employee.manage')
          AND hr.can_access(e.company_id,'employee.read_sensitive'))
        OR (e.branch_id IS NOT NULL
          AND hr.can_access_branch(e.company_id,e.branch_id,'employee.manage')
          AND hr.can_access_branch(e.company_id,e.branch_id,'employee.read_sensitive'))))
);

ALTER POLICY employee_history_read ON hr.employee_history USING (
  EXISTS (SELECT 1 FROM hr.employee e
    WHERE e.company_id=employee_history.company_id AND e.id=employee_history.employee_id
      AND ((e.branch_id IS NULL AND EXISTS (SELECT 1 FROM hr.app_user actor_user
            WHERE actor_user.id=hr.actor_id() AND actor_user.disabled_at IS NULL)
          AND (hr.can_access(e.company_id,'employee.read')
            OR hr.can_access(e.company_id,'employee.manage')))
        OR (e.branch_id IS NOT NULL AND (
        hr.can_access_branch(e.company_id,e.branch_id,'employee.read')
        OR hr.can_access_branch(e.company_id,e.branch_id,'employee.manage')
      ))))
);
ALTER POLICY employee_history_append ON hr.employee_history WITH CHECK (
  user_id=hr.actor_id() AND EXISTS (SELECT 1 FROM hr.employee e
    WHERE e.company_id=employee_history.company_id AND e.id=employee_history.employee_id
      AND ((e.branch_id IS NULL AND EXISTS (SELECT 1 FROM hr.app_user actor_user
            WHERE actor_user.id=hr.actor_id() AND actor_user.disabled_at IS NULL)
          AND hr.can_access(e.company_id,'employee.manage'))
        OR (e.branch_id IS NOT NULL
          AND hr.can_access_branch(e.company_id,e.branch_id,'employee.manage'))))
);
