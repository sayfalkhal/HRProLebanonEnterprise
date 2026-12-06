-- Prevent an employee's active self-service identity from reviewing that
-- employee's travel request, both when approval steps are snapshotted and
-- when a decision is recorded. Keep employee -> binding lock order to
-- serialize with identity creation/revocation/termination.

CREATE FUNCTION hr.travel_reviewer_is_employee_subject(
  p_company uuid,p_employee uuid,p_reviewer uuid
) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
BEGIN
  PERFORM 1 FROM hr.employee e
  WHERE e.company_id=p_company AND e.id=p_employee
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'travel employee unavailable' USING ERRCODE='P0409';
  END IF;

  PERFORM 1 FROM hr.employee_identity_binding b
  WHERE b.company_id=p_company AND b.employee_id=p_employee
    AND b.user_id=p_reviewer AND b.status='active'
  FOR SHARE;
  RETURN FOUND;
END
$$;
REVOKE ALL ON FUNCTION hr.travel_reviewer_is_employee_subject(uuid,uuid,uuid)
  FROM PUBLIC;

CREATE OR REPLACE FUNCTION hr.guard_travel_step()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
DECLARE
  request_row hr.travel_request%ROWTYPE;
  policy_row hr.travel_approval_policy%ROWTYPE;
BEGIN
  IF TG_OP<>'INSERT' THEN
    RAISE EXCEPTION 'travel approval steps are immutable' USING ERRCODE='42501';
  END IF;
  SELECT * INTO request_row FROM hr.travel_request r
    WHERE r.company_id=NEW.company_id AND r.id=NEW.request_id
      AND r.employee_id=NEW.employee_id;
  SELECT * INTO policy_row FROM hr.travel_approval_policy p
    WHERE p.company_id=request_row.company_id AND p.id=request_row.current_policy_id;
  IF NOT FOUND OR NEW.created_by IS DISTINCT FROM hr.actor_id()
      OR request_row.status<>'pending_approval'
      OR request_row.current_revision<>NEW.revision
      OR NEW.step_number>cardinality(policy_row.reviewer_user_ids)
      OR policy_row.reviewer_user_ids[NEW.step_number] IS DISTINCT FROM NEW.reviewer_user_id
      OR request_row.submitted_by IS NULL
      OR NEW.reviewer_user_id=request_row.submitted_by
      OR NOT EXISTS (SELECT 1 FROM hr.app_user u JOIN hr.membership m
        ON m.user_id=u.id AND m.company_id=NEW.company_id
        WHERE u.id=NEW.reviewer_user_id AND u.disabled_at IS NULL)
      OR NOT hr.travel_user_has_permission(NEW.reviewer_user_id,NEW.company_id,
        request_row.branch_id,'travel.review') THEN
    RAISE EXCEPTION 'travel approval step invalid' USING ERRCODE='P0409';
  END IF;

  IF hr.travel_reviewer_is_employee_subject(
      NEW.company_id,NEW.employee_id,NEW.reviewer_user_id) THEN
    RAISE EXCEPTION 'travel reviewer matches employee subject' USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_travel_step() FROM PUBLIC;

CREATE OR REPLACE FUNCTION hr.guard_travel_decision()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
DECLARE
  expected_reviewer uuid;
  request_status text;
  request_revision integer;
  submitter uuid;
BEGIN
  IF TG_OP<>'INSERT' THEN
    RAISE EXCEPTION 'travel approval decisions are append only' USING ERRCODE='42501';
  END IF;
  SELECT s.reviewer_user_id INTO expected_reviewer
    FROM hr.travel_approval_step s
    WHERE s.company_id=NEW.company_id AND s.request_id=NEW.request_id
      AND s.revision=NEW.revision AND s.step_number=NEW.step_number;
  SELECT r.status,r.current_revision,r.submitted_by
    INTO request_status,request_revision,submitter
    FROM hr.travel_request r WHERE r.company_id=NEW.company_id
      AND r.id=NEW.request_id AND r.employee_id=NEW.employee_id;
  IF NOT FOUND OR expected_reviewer IS DISTINCT FROM hr.actor_id()
      OR NEW.actor_id IS DISTINCT FROM hr.actor_id()
      OR NEW.operation_id IS DISTINCT FROM NULLIF(current_setting('hr.operation_id',true),'')::uuid
      OR request_status<>'pending_approval' OR request_revision<>NEW.revision
      OR submitter IS NULL OR submitter=NEW.actor_id
      OR EXISTS (SELECT 1 FROM hr.travel_approval_decision d
        WHERE d.company_id=NEW.company_id AND d.request_id=NEW.request_id
          AND d.revision=NEW.revision AND d.step_number<NEW.step_number
          AND d.decision<>'approved')
      OR EXISTS (SELECT 1 FROM hr.travel_approval_step s
        WHERE s.company_id=NEW.company_id AND s.request_id=NEW.request_id
          AND s.revision=NEW.revision AND s.step_number<NEW.step_number
          AND NOT EXISTS (SELECT 1 FROM hr.travel_approval_decision d
            WHERE d.company_id=s.company_id AND d.request_id=s.request_id
              AND d.revision=s.revision AND d.step_number=s.step_number
              AND d.decision='approved')) THEN
    RAISE EXCEPTION 'travel decision reviewer/order mismatch' USING ERRCODE='P0409';
  END IF;

  IF hr.travel_reviewer_is_employee_subject(
      NEW.company_id,NEW.employee_id,NEW.actor_id) THEN
    RAISE EXCEPTION 'travel reviewer matches employee subject' USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_travel_decision() FROM PUBLIC;
