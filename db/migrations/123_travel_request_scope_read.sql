-- Keep employee sensitive-read and travel permissions bound to the same
-- stored request scope, even after an employee transfers branches.
DROP POLICY travel_request_read ON hr.travel_request;
CREATE POLICY travel_request_read ON hr.travel_request FOR SELECT USING (
  (CASE WHEN branch_id IS NULL
      THEN hr.can_access(company_id,'employee.read_sensitive')
      ELSE hr.can_access_branch(company_id,branch_id,'employee.read_sensitive')
    END)
  AND (hr.travel_scope_access(company_id,branch_id,'travel.read')
    OR hr.travel_scope_access(company_id,branch_id,'travel.manage')
    OR hr.travel_scope_access(company_id,branch_id,'travel.review'))
);

-- Keep every mutation authorization component on the request's immutable
-- stored scope, rather than composing travel access from branch_id with
-- employee.read_sensitive from the employee's current branch.
DROP POLICY travel_request_create ON hr.travel_request;
CREATE POLICY travel_request_create ON hr.travel_request FOR INSERT WITH CHECK (
  created_by=hr.actor_id() AND submitted_by IS NULL
  AND EXISTS (
    SELECT 1 FROM hr.lock_authorized_employee(
      hr.travel_request.company_id,hr.travel_request.employee_id,
      ARRAY['employee.read_sensitive']::text[]) employee_scope
    WHERE employee_scope.branch_id IS NOT DISTINCT FROM hr.travel_request.branch_id
  )
  AND hr.travel_scope_access(company_id,branch_id,'travel.manage')
);

DROP POLICY travel_request_update ON hr.travel_request;
CREATE POLICY travel_request_update ON hr.travel_request FOR UPDATE
  USING (
    (CASE WHEN branch_id IS NULL
        THEN hr.can_access(company_id,'employee.read_sensitive')
        ELSE hr.can_access_branch(company_id,branch_id,'employee.read_sensitive')
      END)
    AND (hr.travel_scope_access(company_id,branch_id,'travel.manage')
      OR hr.travel_scope_access(company_id,branch_id,'travel.review'))
  )
  WITH CHECK (
    (CASE WHEN branch_id IS NULL
        THEN hr.can_access(company_id,'employee.read_sensitive')
        ELSE hr.can_access_branch(company_id,branch_id,'employee.read_sensitive')
      END)
    AND (hr.travel_scope_access(company_id,branch_id,'travel.manage')
      OR hr.travel_scope_access(company_id,branch_id,'travel.review'))
  );

DROP POLICY travel_revision_append ON hr.travel_request_revision;
CREATE POLICY travel_revision_append ON hr.travel_request_revision FOR INSERT WITH CHECK (
  created_by=hr.actor_id() AND EXISTS (
    SELECT 1 FROM hr.travel_request r WHERE r.company_id=travel_request_revision.company_id
      AND r.id=travel_request_revision.request_id
      AND r.employee_id=travel_request_revision.employee_id
      AND (CASE WHEN r.branch_id IS NULL
          THEN hr.can_access(r.company_id,'employee.read_sensitive')
          ELSE hr.can_access_branch(r.company_id,r.branch_id,'employee.read_sensitive')
        END)
      AND hr.travel_scope_access(r.company_id,r.branch_id,'travel.manage'))
);

DROP POLICY travel_step_append ON hr.travel_approval_step;
CREATE POLICY travel_step_append ON hr.travel_approval_step FOR INSERT WITH CHECK (
  created_by=hr.actor_id() AND EXISTS (
    SELECT 1 FROM hr.travel_request r WHERE r.company_id=travel_approval_step.company_id
      AND r.id=travel_approval_step.request_id
      AND r.employee_id=travel_approval_step.employee_id
      AND (CASE WHEN r.branch_id IS NULL
          THEN hr.can_access(r.company_id,'employee.read_sensitive')
          ELSE hr.can_access_branch(r.company_id,r.branch_id,'employee.read_sensitive')
        END)
      AND hr.travel_scope_access(r.company_id,r.branch_id,'travel.manage'))
);

DROP POLICY travel_decision_append ON hr.travel_approval_decision;
CREATE POLICY travel_decision_append ON hr.travel_approval_decision FOR INSERT WITH CHECK (
  actor_id=hr.actor_id() AND EXISTS (
    SELECT 1 FROM hr.travel_request r WHERE r.company_id=travel_approval_decision.company_id
      AND r.id=travel_approval_decision.request_id
      AND r.employee_id=travel_approval_decision.employee_id
      AND (CASE WHEN r.branch_id IS NULL
          THEN hr.can_access(r.company_id,'employee.read_sensitive')
          ELSE hr.can_access_branch(r.company_id,r.branch_id,'employee.read_sensitive')
        END)
      AND hr.travel_scope_access(r.company_id,r.branch_id,'travel.review'))
);

DROP POLICY travel_event_append ON hr.travel_event;
CREATE POLICY travel_event_append ON hr.travel_event FOR INSERT WITH CHECK (
  actor_id=hr.actor_id() AND EXISTS (
    SELECT 1 FROM hr.travel_request r WHERE r.company_id=travel_event.company_id
      AND r.id=travel_event.request_id
      AND r.employee_id=travel_event.employee_id
      AND (CASE WHEN r.branch_id IS NULL
          THEN hr.can_access(r.company_id,'employee.read_sensitive')
          ELSE hr.can_access_branch(r.company_id,r.branch_id,'employee.read_sensitive')
        END)
      AND (hr.travel_scope_access(r.company_id,r.branch_id,'travel.manage')
        OR hr.travel_scope_access(r.company_id,r.branch_id,'travel.review')))
);
