-- A travel request's branch is immutable for its entire lifecycle. API
-- validation already enforces this for amendments; keep the invariant at the
-- database boundary too. The only allowed branch change is restoring the
-- immediately prior approved revision after a rejected amendment/cancellation.
CREATE FUNCTION hr.guard_travel_request_branch_immutability()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=pg_catalog,hr
AS $$
DECLARE
  is_rejected_revision_restore boolean := false;
BEGIN
  IF NEW.branch_id IS DISTINCT FROM OLD.branch_id THEN
    SELECT EXISTS (
      SELECT 1
      FROM hr.travel_approval_decision d
      JOIN hr.travel_request_revision prior
        ON prior.company_id=d.company_id
        AND prior.request_id=d.request_id
        AND prior.employee_id=d.employee_id
        AND prior.revision=OLD.current_revision-1
      WHERE d.company_id=OLD.company_id
        AND d.request_id=OLD.id
        AND d.employee_id=OLD.employee_id
        AND d.revision=OLD.current_revision
        AND d.decision='rejected'
        AND d.actor_id=hr.actor_id()
        AND d.operation_id=NULLIF(current_setting('hr.operation_id',true),'')::uuid
        AND OLD.status='pending_approval'
        AND OLD.current_revision_kind IN ('amendment','cancellation')
        AND NEW.status='approved'
        AND NEW.current_revision=OLD.current_revision
        AND NEW.current_revision_kind IS NOT DISTINCT FROM OLD.current_revision_kind
        AND NEW.current_policy_id IS NOT DISTINCT FROM OLD.current_policy_id
        AND NEW.current_policy_version IS NOT DISTINCT FROM OLD.current_policy_version
        AND prior.branch_id IS NOT DISTINCT FROM NEW.branch_id
        AND prior.destination=NEW.destination
        AND prior.business_purpose=NEW.business_purpose
        AND prior.departure_on=NEW.departure_on
        AND prior.return_on=NEW.return_on
        AND prior.project_id IS NOT DISTINCT FROM NEW.project_id
        AND prior.cost_center_id IS NOT DISTINCT FROM NEW.cost_center_id
        AND prior.estimated_amount IS NOT DISTINCT FROM NEW.estimated_amount
        AND prior.estimated_currency IS NOT DISTINCT FROM NEW.estimated_currency
        AND prior.submitted_by IS NOT DISTINCT FROM NEW.submitted_by
    ) INTO is_rejected_revision_restore;

    IF NOT is_rejected_revision_restore THEN
      RAISE EXCEPTION 'travel request branch is immutable'
        USING ERRCODE='P0409';
    END IF;
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_travel_request_branch_immutability() FROM PUBLIC;

CREATE TRIGGER travel_request_z_branch_immutable_guard
  BEFORE UPDATE ON hr.travel_request
  FOR EACH ROW
  EXECUTE FUNCTION hr.guard_travel_request_branch_immutability();
