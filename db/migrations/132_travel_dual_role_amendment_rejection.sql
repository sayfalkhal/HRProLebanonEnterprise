-- A reviewer may also hold travel.manage. The same-revision rollback check
-- must recognize that actor's rejected amendment/cancellation before the
-- manager-vs-reviewer authorization branch, while keeping all other fields
-- immutable and preserving the existing role-specific transition checks.
CREATE OR REPLACE FUNCTION hr.guard_travel_request()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE
  current_decision text;
  expected_review_status text;
  incomplete_steps boolean;
  amendment_restore_ok boolean := false;
BEGIN
  IF NEW.return_on<NEW.departure_on
      OR (NEW.branch_id IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM hr.branch b WHERE b.company_id=NEW.company_id
          AND b.id=NEW.branch_id AND b.archived_at IS NULL
      ))
      OR (NEW.project_id IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM hr.organization_unit u WHERE u.company_id=NEW.company_id
          AND u.id=NEW.project_id AND u.archived_at IS NULL
      ))
      OR (NEW.cost_center_id IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM hr.organization_unit u WHERE u.company_id=NEW.company_id
          AND u.id=NEW.cost_center_id AND u.kind='cost_center' AND u.archived_at IS NULL
      )) THEN
    RAISE EXCEPTION 'travel fields invalid' USING ERRCODE='23514';
  END IF;
  IF TG_OP='INSERT' THEN
    IF NEW.version<>1 OR NEW.current_revision<>1 OR NEW.status<>'draft'
      OR NEW.created_by IS DISTINCT FROM hr.actor_id()
      OR NEW.submitted_by IS NOT NULL
      OR NEW.last_changed_by IS DISTINCT FROM hr.actor_id()
      OR NEW.created_operation IS DISTINCT FROM NULLIF(
        current_setting('hr.operation_id',true),'')::uuid THEN
      RAISE EXCEPTION 'travel request creation actor/version mismatch' USING ERRCODE='P0409';
    END IF;
  ELSE
    IF NEW.company_id IS DISTINCT FROM OLD.company_id
        OR NEW.id IS DISTINCT FROM OLD.id
        OR NEW.employee_id IS DISTINCT FROM OLD.employee_id
        OR NEW.created_by IS DISTINCT FROM OLD.created_by
        OR NEW.created_at IS DISTINCT FROM OLD.created_at
        OR NEW.version<>OLD.version+1
        OR NEW.current_revision NOT BETWEEN OLD.current_revision AND OLD.current_revision+1
        OR NEW.last_changed_by IS DISTINCT FROM hr.actor_id() THEN
      RAISE EXCEPTION 'travel request version/identity mismatch' USING ERRCODE='P0409';
    END IF;
    IF NEW.submitted_by IS DISTINCT FROM OLD.submitted_by
        AND NOT (
          (NEW.current_revision=OLD.current_revision+1
            AND NEW.current_revision_kind IN ('submission','amendment','cancellation')
            AND NEW.submitted_by IS NOT DISTINCT FROM hr.actor_id())
          OR (NEW.current_revision=OLD.current_revision
            AND OLD.status='pending_approval' AND NEW.status='approved'
            AND OLD.current_revision_kind IN ('amendment','cancellation')
            AND EXISTS (SELECT 1 FROM hr.travel_approval_decision d
              WHERE d.company_id=OLD.company_id AND d.request_id=OLD.id
                AND d.employee_id=OLD.employee_id AND d.revision=OLD.current_revision
                AND d.actor_id=hr.actor_id() AND d.decision='rejected'
                AND d.operation_id=NULLIF(current_setting('hr.operation_id',true),'')::uuid)
            AND EXISTS (SELECT 1 FROM hr.travel_request_revision prior
              WHERE prior.company_id=OLD.company_id AND prior.request_id=OLD.id
                AND prior.employee_id=OLD.employee_id
                AND prior.revision=OLD.current_revision-1
                AND prior.submitted_by IS NOT DISTINCT FROM NEW.submitted_by))) THEN
      RAISE EXCEPTION 'travel submitter must be the actor creating an approval revision' USING ERRCODE='P0409';
    END IF;
    SELECT d.decision INTO current_decision FROM hr.travel_approval_decision d
      WHERE d.company_id=OLD.company_id AND d.request_id=OLD.id
        AND d.employee_id=OLD.employee_id AND d.revision=OLD.current_revision
        AND d.actor_id=hr.actor_id()
        AND d.operation_id=NULLIF(current_setting('hr.operation_id',true),'')::uuid;
    IF current_decision='rejected'
        AND OLD.status='pending_approval'
        AND NEW.status='approved'
        AND NEW.current_revision=OLD.current_revision
        AND OLD.current_revision_kind IN ('amendment','cancellation')
        AND NEW.current_revision_kind IS NOT DISTINCT FROM OLD.current_revision_kind
        AND NEW.current_policy_id IS NOT DISTINCT FROM OLD.current_policy_id
        AND NEW.current_policy_version IS NOT DISTINCT FROM OLD.current_policy_version THEN
      SELECT EXISTS (SELECT 1 FROM hr.travel_request_revision prior
        WHERE prior.company_id=OLD.company_id AND prior.request_id=OLD.id
          AND prior.employee_id=OLD.employee_id
          AND prior.revision=OLD.current_revision-1
          AND prior.branch_id IS NOT DISTINCT FROM NEW.branch_id
          AND prior.destination=NEW.destination
          AND prior.business_purpose=NEW.business_purpose
          AND prior.departure_on=NEW.departure_on
          AND prior.return_on=NEW.return_on
          AND prior.project_id IS NOT DISTINCT FROM NEW.project_id
          AND prior.cost_center_id IS NOT DISTINCT FROM NEW.cost_center_id
          AND prior.estimated_amount IS NOT DISTINCT FROM NEW.estimated_amount
          AND prior.estimated_currency IS NOT DISTINCT FROM NEW.estimated_currency
          AND prior.submitted_by IS NOT DISTINCT FROM NEW.submitted_by)
        INTO amendment_restore_ok;
    END IF;
    IF NOT hr.travel_scope_access(NEW.company_id,NEW.branch_id,'travel.manage') THEN
      SELECT EXISTS (SELECT 1 FROM hr.travel_approval_step s
        WHERE s.company_id=OLD.company_id AND s.request_id=OLD.id
          AND s.revision=OLD.current_revision AND NOT EXISTS (
            SELECT 1 FROM hr.travel_approval_decision d
              WHERE d.company_id=s.company_id AND d.request_id=s.request_id
                AND d.revision=s.revision AND d.step_number=s.step_number))
        INTO incomplete_steps;
      expected_review_status := CASE
        WHEN current_decision='rejected' AND OLD.current_revision_kind='submission'
          THEN 'rejected'
        WHEN current_decision='rejected' THEN 'approved'
        WHEN current_decision='approved' AND incomplete_steps THEN 'pending_approval'
        WHEN current_decision='approved' AND OLD.current_revision_kind='cancellation'
          THEN 'cancelled'
        WHEN current_decision='approved' THEN 'approved'
        ELSE NULL END;
      IF NOT hr.travel_scope_access(NEW.company_id,NEW.branch_id,'travel.review')
          OR ((NEW.branch_id IS DISTINCT FROM OLD.branch_id
            OR NEW.destination IS DISTINCT FROM OLD.destination
            OR NEW.business_purpose IS DISTINCT FROM OLD.business_purpose
            OR NEW.departure_on IS DISTINCT FROM OLD.departure_on
            OR NEW.return_on IS DISTINCT FROM OLD.return_on
            OR NEW.project_id IS DISTINCT FROM OLD.project_id
            OR NEW.cost_center_id IS DISTINCT FROM OLD.cost_center_id
            OR NEW.estimated_amount IS DISTINCT FROM OLD.estimated_amount
            OR NEW.estimated_currency IS DISTINCT FROM OLD.estimated_currency)
            AND NOT amendment_restore_ok)
          OR NEW.current_revision IS DISTINCT FROM OLD.current_revision
          OR NEW.current_revision_kind IS DISTINCT FROM OLD.current_revision_kind
          OR NEW.current_policy_id IS DISTINCT FROM OLD.current_policy_id
          OR NEW.current_policy_version IS DISTINCT FROM OLD.current_policy_version
          OR OLD.status<>'pending_approval'
          OR expected_review_status IS NULL
          OR NEW.status IS DISTINCT FROM expected_review_status THEN
        RAISE EXCEPTION 'travel reviewer may only apply own pending decision' USING ERRCODE='42501';
      END IF;
    END IF;
    IF NOT ((OLD.status='draft' AND NEW.status IN ('draft','pending_approval','cancelled'))
      OR (OLD.status='pending_approval' AND NEW.status IN
        ('pending_approval','approved','rejected','cancelled'))
      OR (OLD.status IN ('approved','rejected') AND NEW.status='pending_approval')
      ) THEN
      RAISE EXCEPTION 'travel request status transition invalid' USING ERRCODE='P0409';
    END IF;
    IF NEW.current_revision=OLD.current_revision
        AND (NEW.branch_id IS DISTINCT FROM OLD.branch_id
          OR NEW.destination IS DISTINCT FROM OLD.destination
          OR NEW.business_purpose IS DISTINCT FROM OLD.business_purpose
          OR NEW.departure_on IS DISTINCT FROM OLD.departure_on
          OR NEW.return_on IS DISTINCT FROM OLD.return_on
          OR NEW.project_id IS DISTINCT FROM OLD.project_id
          OR NEW.cost_center_id IS DISTINCT FROM OLD.cost_center_id
          OR NEW.estimated_amount IS DISTINCT FROM OLD.estimated_amount
          OR NEW.estimated_currency IS DISTINCT FROM OLD.estimated_currency)
        AND NOT amendment_restore_ok THEN
      RAISE EXCEPTION 'travel details require a new revision' USING ERRCODE='P0409';
    END IF;
    IF NEW.status='approved' AND OLD.status='pending_approval'
        AND NOT EXISTS (SELECT 1 FROM hr.travel_approval_decision d
          WHERE d.company_id=OLD.company_id AND d.request_id=OLD.id
            AND d.revision=OLD.current_revision AND d.decision='rejected')
        AND EXISTS (SELECT 1 FROM hr.travel_approval_step s
          WHERE s.company_id=OLD.company_id AND s.request_id=OLD.id
            AND s.revision=OLD.current_revision AND NOT EXISTS (
              SELECT 1 FROM hr.travel_approval_decision d
                WHERE d.company_id=s.company_id AND d.request_id=s.request_id
                  AND d.revision=s.revision AND d.step_number=s.step_number
                  AND d.decision='approved')) THEN
      RAISE EXCEPTION 'travel request cannot be approved before all steps' USING ERRCODE='P0409';
    END IF;
    IF NEW.status='rejected' AND NOT EXISTS (
      SELECT 1 FROM hr.travel_approval_decision d WHERE d.company_id=OLD.company_id
        AND d.request_id=OLD.id AND d.revision=OLD.current_revision
        AND d.decision='rejected') THEN
      RAISE EXCEPTION 'travel request rejection requires a decision' USING ERRCODE='P0409';
    END IF;
    IF NEW.status='cancelled' AND OLD.status='pending_approval'
        AND OLD.current_revision_kind='cancellation'
        AND EXISTS (SELECT 1 FROM hr.travel_approval_step s
          WHERE s.company_id=OLD.company_id AND s.request_id=OLD.id
            AND s.revision=OLD.current_revision AND NOT EXISTS (
              SELECT 1 FROM hr.travel_approval_decision d
                WHERE d.company_id=s.company_id AND d.request_id=s.request_id
                  AND d.revision=s.revision AND d.step_number=s.step_number
                  AND d.decision='approved')) THEN
      RAISE EXCEPTION 'travel cancellation requires all approvals' USING ERRCODE='P0409';
    END IF;
    NEW.updated_at:=now();
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_travel_request() FROM PUBLIC;
