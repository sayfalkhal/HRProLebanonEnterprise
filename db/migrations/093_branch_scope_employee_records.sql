ALTER TABLE hr.operation_receipt ADD COLUMN scope_permissions text[];

CREATE FUNCTION hr.valid_permission_scope(p_permissions text[])
RETURNS boolean LANGUAGE sql IMMUTABLE SET search_path=pg_catalog,hr AS $$
  SELECT p_permissions IS NOT NULL AND cardinality(p_permissions) BETWEEN 1 AND 8
    AND p_permissions=ARRAY(
      SELECT DISTINCT scoped.permission
      FROM unnest(p_permissions) AS scoped(permission)
      ORDER BY scoped.permission
    )
$$;
REVOKE ALL ON FUNCTION hr.valid_permission_scope(text[]) FROM PUBLIC;

ALTER TABLE hr.operation_receipt
  ADD CONSTRAINT operation_receipt_scope_permissions_valid
    CHECK (scope_permissions IS NULL OR (hr.valid_permission_scope(scope_permissions)
      AND permission=ANY(scope_permissions)));

CREATE FUNCTION hr.employee_has_access(
  p_company_id uuid,p_employee_id uuid,p_permission text
) RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE
  employee_branch uuid;
BEGIN
  IF p_company_id IS NULL OR p_employee_id IS NULL OR p_permission IS NULL
    OR NOT EXISTS (SELECT 1 FROM hr.app_user u
      WHERE u.id=hr.actor_id() AND u.disabled_at IS NULL) THEN
    RETURN false;
  END IF;
  SELECT e.branch_id INTO employee_branch FROM hr.employee e
    WHERE e.company_id=p_company_id AND e.id=p_employee_id;
  IF NOT FOUND THEN RETURN false; END IF;
  IF employee_branch IS NULL THEN
    RETURN hr.can_access(p_company_id,p_permission);
  END IF;
  RETURN hr.can_access_branch(p_company_id,employee_branch,p_permission);
END
$$;
REVOKE ALL ON FUNCTION hr.employee_has_access(uuid,uuid,text) FROM PUBLIC;

CREATE FUNCTION hr.lock_authorized_employee(
  p_company_id uuid,p_employee_id uuid,p_permissions text[]
) RETURNS TABLE(branch_id uuid)
LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE
  employee_branch uuid;
  required_permission text;
BEGIN
  IF p_company_id IS NULL OR p_employee_id IS NULL OR p_permissions IS NULL
    OR cardinality(p_permissions) NOT BETWEEN 1 AND 8
    OR p_permissions<>ARRAY(
      SELECT DISTINCT scoped.permission FROM unnest(p_permissions) AS scoped(permission)
      ORDER BY scoped.permission
    )
    OR NOT EXISTS (SELECT 1 FROM hr.app_user u
      WHERE u.id=hr.actor_id() AND u.disabled_at IS NULL) THEN
    RETURN;
  END IF;
  SELECT e.branch_id INTO employee_branch FROM hr.employee e
    WHERE e.company_id=p_company_id AND e.id=p_employee_id
    FOR UPDATE;
  IF NOT FOUND THEN RETURN; END IF;
  FOREACH required_permission IN ARRAY p_permissions LOOP
    IF employee_branch IS NULL THEN
      IF NOT hr.can_access(p_company_id,required_permission) THEN RETURN; END IF;
    ELSIF NOT hr.can_access_branch(p_company_id,employee_branch,required_permission) THEN
      RETURN;
    END IF;
  END LOOP;
  branch_id := employee_branch;
  RETURN NEXT;
END
$$;
REVOKE ALL ON FUNCTION hr.lock_authorized_employee(uuid,uuid,text[]) FROM PUBLIC;

ALTER POLICY receipt_read ON hr.operation_receipt USING (
  user_id=hr.actor_id() AND EXISTS (SELECT 1 FROM hr.app_user u
    WHERE u.id=hr.actor_id() AND u.disabled_at IS NULL)
  AND (
    (scope_branch_ids IS NULL AND scope_permissions IS NULL
      AND hr.can_access(company_id,permission))
    OR (scope_branch_ids IS NULL AND scope_permissions IS NOT NULL
      AND NOT EXISTS (SELECT 1 FROM unnest(scope_permissions) s(permission)
        WHERE NOT hr.can_access(company_id,s.permission)))
    OR (scope_branch_ids IS NOT NULL AND NOT EXISTS (
      SELECT 1 FROM unnest(scope_branch_ids) b(branch_id)
      CROSS JOIN LATERAL unnest(COALESCE(scope_permissions,ARRAY[permission])) s(permission)
      WHERE NOT hr.can_access_branch(company_id,b.branch_id,s.permission)))
  )
);
ALTER POLICY receipt_insert ON hr.operation_receipt WITH CHECK (
  user_id=hr.actor_id() AND response IS NULL
  AND EXISTS (SELECT 1 FROM hr.app_user u
    WHERE u.id=hr.actor_id() AND u.disabled_at IS NULL)
  AND (
    (scope_branch_ids IS NULL AND scope_permissions IS NULL
      AND hr.can_access(company_id,permission))
    OR (scope_branch_ids IS NULL AND scope_permissions IS NOT NULL
      AND NOT EXISTS (SELECT 1 FROM unnest(scope_permissions) s(permission)
        WHERE NOT hr.can_access(company_id,s.permission)))
    OR (scope_branch_ids IS NOT NULL AND NOT EXISTS (
      SELECT 1 FROM unnest(scope_branch_ids) b(branch_id)
      CROSS JOIN LATERAL unnest(COALESCE(scope_permissions,ARRAY[permission])) s(permission)
      WHERE NOT hr.can_access_branch(company_id,b.branch_id,s.permission)))
  )
);
ALTER POLICY receipt_finish ON hr.operation_receipt
  USING (user_id=hr.actor_id() AND response IS NULL
    AND EXISTS (SELECT 1 FROM hr.app_user u
      WHERE u.id=hr.actor_id() AND u.disabled_at IS NULL)
    AND (
      (scope_branch_ids IS NULL AND scope_permissions IS NULL
        AND hr.can_access(company_id,permission))
      OR (scope_branch_ids IS NULL AND scope_permissions IS NOT NULL
        AND NOT EXISTS (SELECT 1 FROM unnest(scope_permissions) s(permission)
          WHERE NOT hr.can_access(company_id,s.permission)))
      OR (scope_branch_ids IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM unnest(scope_branch_ids) b(branch_id)
        CROSS JOIN LATERAL unnest(COALESCE(scope_permissions,ARRAY[permission])) s(permission)
        WHERE NOT hr.can_access_branch(company_id,b.branch_id,s.permission)))
    ))
  WITH CHECK (user_id=hr.actor_id() AND response IS NOT NULL
    AND EXISTS (SELECT 1 FROM hr.app_user u
      WHERE u.id=hr.actor_id() AND u.disabled_at IS NULL)
    AND (
      (scope_branch_ids IS NULL AND scope_permissions IS NULL
        AND hr.can_access(company_id,permission))
      OR (scope_branch_ids IS NULL AND scope_permissions IS NOT NULL
        AND NOT EXISTS (SELECT 1 FROM unnest(scope_permissions) s(permission)
          WHERE NOT hr.can_access(company_id,s.permission)))
      OR (scope_branch_ids IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM unnest(scope_branch_ids) b(branch_id)
        CROSS JOIN LATERAL unnest(COALESCE(scope_permissions,ARRAY[permission])) s(permission)
        WHERE NOT hr.can_access_branch(company_id,b.branch_id,s.permission)))
    ));

ALTER POLICY employee_compensation_read ON hr.employee_compensation USING (
  hr.employee_has_access(company_id,employee_id,'employee.read_sensitive'));
ALTER POLICY employee_compensation_append ON hr.employee_compensation WITH CHECK (
  hr.employee_has_access(company_id,employee_id,'employee.manage')
  AND hr.employee_has_access(company_id,employee_id,'employee.read_sensitive')
  AND created_by=hr.actor_id());
ALTER POLICY employee_promotion_read ON hr.employee_promotion USING (
  hr.employee_has_access(company_id,employee_id,'employee.read_sensitive'));
ALTER POLICY employee_promotion_append ON hr.employee_promotion WITH CHECK (
  hr.employee_has_access(company_id,employee_id,'employee.manage')
  AND hr.employee_has_access(company_id,employee_id,'employee.read_sensitive')
  AND created_by=hr.actor_id());

ALTER POLICY employee_contract_read ON hr.employee_contract USING (
  hr.employee_has_access(company_id,employee_id,'employee.read_sensitive'));
ALTER POLICY employee_contract_append ON hr.employee_contract WITH CHECK (
  hr.employee_has_access(company_id,employee_id,'employee.manage')
  AND hr.employee_has_access(company_id,employee_id,'employee.read_sensitive')
  AND created_by=hr.actor_id());
ALTER POLICY employee_contract_status_edit ON hr.employee_contract
  USING (hr.employee_has_access(company_id,employee_id,'employee.manage')
    AND hr.employee_has_access(company_id,employee_id,'employee.read_sensitive'))
  WITH CHECK (hr.employee_has_access(company_id,employee_id,'employee.manage')
    AND hr.employee_has_access(company_id,employee_id,'employee.read_sensitive'));
ALTER POLICY employee_contract_history_read ON hr.employee_contract_history USING (
  hr.employee_has_access(company_id,employee_id,'employee.read_sensitive'));
ALTER POLICY employee_contract_history_append ON hr.employee_contract_history WITH CHECK (
  hr.employee_has_access(company_id,employee_id,'employee.manage')
  AND hr.employee_has_access(company_id,employee_id,'employee.read_sensitive')
  AND user_id=hr.actor_id());

ALTER POLICY employee_contract_revision_read ON hr.employee_contract_revision USING (
  hr.employee_has_access(company_id,employee_id,'employee.read_sensitive'));
ALTER POLICY employee_contract_revision_append ON hr.employee_contract_revision WITH CHECK (
  hr.employee_has_access(company_id,employee_id,'employee.manage')
  AND hr.employee_has_access(company_id,employee_id,'employee.read_sensitive')
  AND created_by=hr.actor_id());
ALTER POLICY employee_contract_approval_read ON hr.employee_contract_approval_event USING (
  hr.employee_has_access(company_id,employee_id,'employee.read_sensitive'));
ALTER POLICY employee_contract_approval_append ON hr.employee_contract_approval_event WITH CHECK (
  actor_id=hr.actor_id()
  AND hr.employee_has_access(company_id,employee_id,'employee.read_sensitive')
  AND ((event_type IN ('submitted','withdrawn')
        AND hr.employee_has_access(company_id,employee_id,'employee.manage'))
    OR (event_type IN ('approved','rejected')
        AND hr.employee_has_access(company_id,employee_id,'employee.contract.approve')))
);
ALTER POLICY employee_contract_approval_version ON hr.employee FOR UPDATE
  USING (hr.employee_has_access(company_id,id,'employee.contract.approve')
    AND hr.employee_has_access(company_id,id,'employee.read_sensitive'))
  WITH CHECK (hr.employee_has_access(company_id,id,'employee.contract.approve')
    AND hr.employee_has_access(company_id,id,'employee.read_sensitive'));

ALTER POLICY employee_document_read ON hr.employee_document USING (
  hr.employee_has_access(company_id,employee_id,'employee.read_sensitive'));
ALTER POLICY employee_document_append ON hr.employee_document WITH CHECK (
  hr.employee_has_access(company_id,employee_id,'employee.manage')
  AND hr.employee_has_access(company_id,employee_id,'employee.read_sensitive')
  AND created_by=hr.actor_id());
ALTER POLICY employee_document_archive ON hr.employee_document
  USING (hr.employee_has_access(company_id,employee_id,'employee.manage')
    AND hr.employee_has_access(company_id,employee_id,'employee.read_sensitive'))
  WITH CHECK (hr.employee_has_access(company_id,employee_id,'employee.manage')
    AND hr.employee_has_access(company_id,employee_id,'employee.read_sensitive'));
ALTER POLICY employee_document_history_read ON hr.employee_document_history USING (
  hr.employee_has_access(company_id,employee_id,'employee.read_sensitive'));
ALTER POLICY employee_document_history_append ON hr.employee_document_history WITH CHECK (
  hr.employee_has_access(company_id,employee_id,'employee.read_sensitive')
  AND user_id=hr.actor_id());

ALTER POLICY employee_leave_read ON hr.employee_leave USING (
  hr.employee_has_access(company_id,employee_id,'employee.read_sensitive'));
ALTER POLICY employee_leave_create ON hr.employee_leave WITH CHECK (
  hr.employee_has_access(company_id,employee_id,'employee.manage')
  AND hr.employee_has_access(company_id,employee_id,'employee.read_sensitive')
  AND created_by=hr.actor_id());
ALTER POLICY employee_leave_decide ON hr.employee_leave
  USING (hr.employee_has_access(company_id,employee_id,'employee.manage')
    AND hr.employee_has_access(company_id,employee_id,'employee.read_sensitive'))
  WITH CHECK (hr.employee_has_access(company_id,employee_id,'employee.manage')
    AND hr.employee_has_access(company_id,employee_id,'employee.read_sensitive'));
ALTER POLICY employee_leave_history_read ON hr.employee_leave_history USING (
  hr.employee_has_access(company_id,employee_id,'employee.read_sensitive'));
ALTER POLICY employee_leave_history_append ON hr.employee_leave_history WITH CHECK (
  hr.employee_has_access(company_id,employee_id,'employee.manage')
  AND hr.employee_has_access(company_id,employee_id,'employee.read_sensitive')
  AND user_id=hr.actor_id());

ALTER POLICY employee_loan_read ON hr.employee_loan USING (
  hr.employee_has_access(company_id,employee_id,'employee.read_sensitive'));
ALTER POLICY employee_loan_create ON hr.employee_loan WITH CHECK (
  hr.employee_has_access(company_id,employee_id,'employee.manage')
  AND hr.employee_has_access(company_id,employee_id,'employee.read_sensitive')
  AND created_by=hr.actor_id());
ALTER POLICY employee_loan_update ON hr.employee_loan
  USING (hr.employee_has_access(company_id,employee_id,'employee.manage')
    AND hr.employee_has_access(company_id,employee_id,'employee.read_sensitive'))
  WITH CHECK (hr.employee_has_access(company_id,employee_id,'employee.manage')
    AND hr.employee_has_access(company_id,employee_id,'employee.read_sensitive'));
ALTER POLICY employee_loan_history_read ON hr.employee_loan_history USING (
  hr.employee_has_access(company_id,employee_id,'employee.read_sensitive'));
ALTER POLICY employee_loan_history_append ON hr.employee_loan_history WITH CHECK (
  hr.employee_has_access(company_id,employee_id,'employee.manage')
  AND hr.employee_has_access(company_id,employee_id,'employee.read_sensitive')
  AND user_id=hr.actor_id());

ALTER POLICY employee_asset_read ON hr.employee_asset USING (
  hr.employee_has_access(company_id,employee_id,'employee.read_sensitive'));
ALTER POLICY employee_asset_create ON hr.employee_asset WITH CHECK (
  hr.employee_has_access(company_id,employee_id,'employee.manage')
  AND hr.employee_has_access(company_id,employee_id,'employee.read_sensitive')
  AND created_by=hr.actor_id());
ALTER POLICY employee_asset_update ON hr.employee_asset
  USING (hr.employee_has_access(company_id,employee_id,'employee.manage')
    AND hr.employee_has_access(company_id,employee_id,'employee.read_sensitive'))
  WITH CHECK (hr.employee_has_access(company_id,employee_id,'employee.manage')
    AND hr.employee_has_access(company_id,employee_id,'employee.read_sensitive'));
ALTER POLICY employee_asset_history_read ON hr.employee_asset_history USING (
  hr.employee_has_access(company_id,employee_id,'employee.read_sensitive'));
ALTER POLICY employee_asset_history_append ON hr.employee_asset_history WITH CHECK (
  hr.employee_has_access(company_id,employee_id,'employee.manage')
  AND hr.employee_has_access(company_id,employee_id,'employee.read_sensitive')
  AND user_id=hr.actor_id());

ALTER POLICY employee_performance_review_read ON hr.employee_performance_review USING (
  hr.employee_has_access(company_id,employee_id,'employee.read_sensitive'));
ALTER POLICY employee_performance_review_create ON hr.employee_performance_review WITH CHECK (
  hr.employee_has_access(company_id,employee_id,'employee.manage')
  AND hr.employee_has_access(company_id,employee_id,'employee.read_sensitive')
  AND created_by=hr.actor_id());
ALTER POLICY employee_performance_history_read ON hr.employee_performance_history USING (
  hr.employee_has_access(company_id,employee_id,'employee.read_sensitive'));
ALTER POLICY employee_performance_history_append ON hr.employee_performance_history WITH CHECK (
  hr.employee_has_access(company_id,employee_id,'employee.manage')
  AND hr.employee_has_access(company_id,employee_id,'employee.read_sensitive')
  AND user_id=hr.actor_id());

ALTER POLICY employee_training_read ON hr.employee_training_record USING (
  hr.employee_has_access(company_id,employee_id,'employee.read_sensitive'));
ALTER POLICY employee_training_create ON hr.employee_training_record WITH CHECK (
  hr.employee_has_access(company_id,employee_id,'employee.manage')
  AND hr.employee_has_access(company_id,employee_id,'employee.read_sensitive')
  AND created_by=hr.actor_id());
ALTER POLICY employee_training_update ON hr.employee_training_record
  USING (hr.employee_has_access(company_id,employee_id,'employee.manage')
    AND hr.employee_has_access(company_id,employee_id,'employee.read_sensitive'))
  WITH CHECK (hr.employee_has_access(company_id,employee_id,'employee.manage')
    AND hr.employee_has_access(company_id,employee_id,'employee.read_sensitive'));
ALTER POLICY employee_training_history_read ON hr.employee_training_history USING (
  hr.employee_has_access(company_id,employee_id,'employee.read_sensitive'));
ALTER POLICY employee_training_history_append ON hr.employee_training_history WITH CHECK (
  hr.employee_has_access(company_id,employee_id,'employee.manage')
  AND hr.employee_has_access(company_id,employee_id,'employee.read_sensitive')
  AND user_id=hr.actor_id());

ALTER POLICY employee_disciplinary_read ON hr.employee_disciplinary_record USING (
  hr.employee_has_access(company_id,employee_id,'employee.read_sensitive'));
ALTER POLICY employee_disciplinary_create ON hr.employee_disciplinary_record WITH CHECK (
  hr.employee_has_access(company_id,employee_id,'employee.manage')
  AND hr.employee_has_access(company_id,employee_id,'employee.read_sensitive')
  AND created_by=hr.actor_id());
ALTER POLICY employee_disciplinary_update ON hr.employee_disciplinary_record
  USING (hr.employee_has_access(company_id,employee_id,'employee.manage')
    AND hr.employee_has_access(company_id,employee_id,'employee.read_sensitive'))
  WITH CHECK (hr.employee_has_access(company_id,employee_id,'employee.manage')
    AND hr.employee_has_access(company_id,employee_id,'employee.read_sensitive'));
ALTER POLICY employee_disciplinary_history_read ON hr.employee_disciplinary_history USING (
  hr.employee_has_access(company_id,employee_id,'employee.read_sensitive'));
ALTER POLICY employee_disciplinary_history_append ON hr.employee_disciplinary_history WITH CHECK (
  hr.employee_has_access(company_id,employee_id,'employee.manage')
  AND hr.employee_has_access(company_id,employee_id,'employee.read_sensitive')
  AND user_id=hr.actor_id());

ALTER POLICY employee_profile_photo_read ON hr.employee_profile_photo USING (
  hr.employee_has_access(company_id,employee_id,'employee.read_sensitive'));
ALTER POLICY employee_profile_photo_create ON hr.employee_profile_photo WITH CHECK (
  hr.employee_has_access(company_id,employee_id,'employee.manage')
  AND hr.employee_has_access(company_id,employee_id,'employee.read_sensitive')
  AND created_by=hr.actor_id());
ALTER POLICY employee_profile_photo_update ON hr.employee_profile_photo
  USING (hr.employee_has_access(company_id,employee_id,'employee.manage')
    AND hr.employee_has_access(company_id,employee_id,'employee.read_sensitive'))
  WITH CHECK (hr.employee_has_access(company_id,employee_id,'employee.manage')
    AND hr.employee_has_access(company_id,employee_id,'employee.read_sensitive'));

ALTER POLICY employee_job_title_assignment_read ON hr.employee_job_title_assignment USING (
  hr.employee_has_access(company_id,employee_id,'employee.read')
  OR hr.employee_has_access(company_id,employee_id,'employee.manage'));
ALTER POLICY employee_job_title_assignment_append ON hr.employee_job_title_assignment WITH CHECK (
  hr.employee_has_access(company_id,employee_id,'employee.manage')
  AND created_by=hr.actor_id());
ALTER POLICY employee_grade_assignment_read ON hr.employee_grade_assignment USING (
  hr.employee_has_access(company_id,employee_id,'employee.read')
  OR hr.employee_has_access(company_id,employee_id,'employee.manage'));
ALTER POLICY employee_grade_assignment_append ON hr.employee_grade_assignment WITH CHECK (
  hr.employee_has_access(company_id,employee_id,'employee.manage')
  AND created_by=hr.actor_id());
ALTER POLICY employee_employment_type_assignment_read ON hr.employee_employment_type_assignment USING (
  hr.employee_has_access(company_id,employee_id,'employee.read')
  OR hr.employee_has_access(company_id,employee_id,'employee.manage'));
ALTER POLICY employee_employment_type_assignment_append ON hr.employee_employment_type_assignment WITH CHECK (
  hr.employee_has_access(company_id,employee_id,'employee.manage')
  AND created_by=hr.actor_id());

ALTER POLICY employee_history_append ON hr.employee_history WITH CHECK (
  user_id=hr.actor_id() AND (
    hr.employee_has_access(company_id,employee_id,'employee.manage')
    OR (action='contract_approval_changed'
      AND hr.employee_has_access(company_id,employee_id,'employee.contract.approve')
      AND hr.employee_has_access(company_id,employee_id,'employee.read_sensitive'))));

ALTER POLICY employee_work_schedule_read ON hr.employee_work_schedule_change USING (
  hr.employee_has_access(company_id,employee_id,'employee.read_sensitive'));
ALTER POLICY employee_work_schedule_append ON hr.employee_work_schedule_change WITH CHECK (
  hr.employee_has_access(company_id,employee_id,'employee.manage')
  AND hr.employee_has_access(company_id,employee_id,'employee.read_sensitive')
  AND created_by=hr.actor_id());
