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
