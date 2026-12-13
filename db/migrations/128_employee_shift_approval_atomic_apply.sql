-- F25 follow-up: branch-local review and narrow transaction-scoped final apply.
-- Migration127 is immutable after the request/policy foundation merge.
CREATE TABLE hr.employee_shift_request_apply_context (
  transaction_id bigint NOT NULL,
  backend_pid integer NOT NULL,
  company_id uuid NOT NULL,
  request_id uuid NOT NULL,
  actor_id uuid NOT NULL,
  operation_id uuid NOT NULL,
  completed_at timestamptz,
  PRIMARY KEY(transaction_id,backend_pid,company_id),
  FOREIGN KEY(company_id,request_id)
    REFERENCES hr.employee_shift_request(company_id,id),
  FOREIGN KEY(actor_id) REFERENCES hr.app_user(id)
);
REVOKE ALL ON hr.employee_shift_request_apply_context FROM PUBLIC;
CREATE TABLE hr.employee_shift_request_apply_item (
  transaction_id bigint NOT NULL,
  backend_pid integer NOT NULL,
  company_id uuid NOT NULL,
  request_id uuid NOT NULL,
  employee_id uuid NOT NULL,
  employee_updated boolean NOT NULL DEFAULT false,
  schedule_inserted boolean NOT NULL DEFAULT false,
  history_inserted boolean NOT NULL DEFAULT false,
  PRIMARY KEY(transaction_id,backend_pid,company_id,employee_id),
  FOREIGN KEY(transaction_id,backend_pid,company_id)
    REFERENCES hr.employee_shift_request_apply_context(
      transaction_id,backend_pid,company_id) ON DELETE CASCADE,
  FOREIGN KEY(company_id,request_id)
    REFERENCES hr.employee_shift_request(company_id,id),
  FOREIGN KEY(company_id,employee_id)
    REFERENCES hr.employee(company_id,id)
);
REVOKE ALL ON hr.employee_shift_request_apply_item FROM PUBLIC;

CREATE FUNCTION hr.employee_shift_request_apply_items_complete(
  p_company uuid,p_request uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
  SELECT EXISTS (SELECT 1 FROM hr.employee_shift_request r
    JOIN hr.employee_shift_request_apply_context c
      ON c.company_id=r.company_id AND c.request_id=r.id
    WHERE r.company_id=p_company AND r.id=p_request
      AND c.transaction_id=txid_current() AND c.backend_pid=pg_backend_pid()
      AND c.actor_id=hr.actor_id()
      AND c.operation_id=nullif(current_setting('hr.operation_id',true),'')::uuid
      AND (SELECT count(*) FROM hr.employee_shift_request_apply_item i
        WHERE i.transaction_id=c.transaction_id AND i.backend_pid=c.backend_pid
          AND i.company_id=c.company_id AND i.request_id=c.request_id)=
        CASE WHEN r.peer_employee_id IS NULL THEN 1 ELSE 2 END
      AND NOT EXISTS (SELECT 1 FROM hr.employee_shift_request_apply_item i
        WHERE i.transaction_id=c.transaction_id AND i.backend_pid=c.backend_pid
          AND i.company_id=c.company_id AND i.request_id=c.request_id
          AND (NOT i.employee_updated OR NOT i.schedule_inserted
            OR NOT i.history_inserted
            OR (i.employee_id IS DISTINCT FROM r.requester_employee_id
              AND (r.peer_employee_id IS NULL OR
                i.employee_id IS DISTINCT FROM r.peer_employee_id))))
      AND NOT EXISTS (SELECT 1 FROM (VALUES(r.requester_employee_id),
          (r.peer_employee_id)) participant(employee_id)
        WHERE participant.employee_id IS NOT NULL
          AND NOT EXISTS (SELECT 1 FROM hr.employee_shift_request_apply_item i
            WHERE i.transaction_id=c.transaction_id AND i.backend_pid=c.backend_pid
              AND i.company_id=c.company_id AND i.request_id=c.request_id
              AND i.employee_id=participant.employee_id
              AND i.employee_updated AND i.schedule_inserted AND i.history_inserted)))
$$;
REVOKE ALL ON FUNCTION hr.employee_shift_request_apply_items_complete(uuid,uuid)
  FROM PUBLIC;

CREATE FUNCTION hr.employee_shift_request_apply_completed(p_company uuid,p_request uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
  SELECT EXISTS (SELECT 1 FROM hr.employee_shift_request_apply_context c
    WHERE c.transaction_id=txid_current() AND c.backend_pid=pg_backend_pid()
      AND c.company_id=p_company AND c.request_id=p_request
      AND c.actor_id=hr.actor_id()
      AND c.operation_id=nullif(current_setting('hr.operation_id',true),'')::uuid
      AND c.completed_at IS NOT NULL
      AND hr.employee_shift_request_apply_items_complete(p_company,p_request))
$$;
REVOKE ALL ON FUNCTION hr.employee_shift_request_apply_completed(uuid,uuid)
  FROM PUBLIC;

CREATE FUNCTION hr.guard_employee_shift_request_apply_context_consumed()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
BEGIN
  IF EXISTS (SELECT 1 FROM hr.employee_shift_request_apply_context c
      WHERE c.transaction_id=NEW.transaction_id
        AND c.backend_pid=NEW.backend_pid AND c.company_id=NEW.company_id) THEN
    RAISE EXCEPTION 'shift request apply context not consumed'
      USING ERRCODE='P0409';
  END IF;
  RETURN NULL;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_employee_shift_request_apply_context_consumed()
  FROM PUBLIC;
CREATE CONSTRAINT TRIGGER employee_shift_request_apply_context_consumed
  AFTER INSERT OR UPDATE ON hr.employee_shift_request_apply_context
  DEFERRABLE INITIALLY DEFERRED FOR EACH ROW
  EXECUTE FUNCTION hr.guard_employee_shift_request_apply_context_consumed();
CREATE FUNCTION hr.employee_shift_actor_on_request(p_company uuid,p_request uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
  SELECT EXISTS (SELECT 1 FROM hr.app_user u
    WHERE u.id=hr.actor_id() AND u.disabled_at IS NULL)
    AND EXISTS (SELECT 1 FROM hr.employee_shift_approval_decision d
      WHERE d.company_id=p_company AND d.request_id=p_request
        AND d.reviewer_user_id=hr.actor_id()
        AND hr.employee_shift_user_has_scope_permission(
          p_company,hr.actor_id(),d.branch_id,'employee.manage')
        AND hr.employee_shift_user_has_scope_permission(
          p_company,hr.actor_id(),d.branch_id,'employee.read_sensitive'))
$$;
REVOKE ALL ON FUNCTION hr.employee_shift_actor_on_request(uuid,uuid) FROM PUBLIC;

CREATE FUNCTION hr.employee_shift_actor_on_policy(p_company uuid,p_policy uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
  SELECT EXISTS (SELECT 1 FROM hr.app_user u
    WHERE u.id=hr.actor_id() AND u.disabled_at IS NULL)
    AND EXISTS (SELECT 1 FROM hr.employee_shift_approval_decision target
      JOIN hr.employee_shift_approval_decision assigned
        ON assigned.company_id=target.company_id
        AND assigned.request_id=target.request_id
      WHERE target.company_id=p_company AND target.policy_id=p_policy
        AND assigned.reviewer_user_id=hr.actor_id()
        AND hr.employee_shift_user_has_scope_permission(
          p_company,hr.actor_id(),assigned.branch_id,'employee.manage')
        AND hr.employee_shift_user_has_scope_permission(
          p_company,hr.actor_id(),assigned.branch_id,'employee.read_sensitive'))
$$;
REVOKE ALL ON FUNCTION hr.employee_shift_actor_on_policy(uuid,uuid) FROM PUBLIC;

CREATE FUNCTION hr.employee_shift_request_apply_valid(p_company uuid,p_request uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
  SELECT EXISTS (SELECT 1 FROM hr.employee_shift_request r
    WHERE r.company_id=p_company AND r.id=p_request
      AND r.status IN ('pending','peer_accepted','review')
      AND r.approval_policy_complete
      AND (r.kind<>'swap' OR r.peer_decision='accepted')
      AND hr.employee_shift_request_date_open(p_company,r.effective_on,false)
      AND r.requester_employee_id IS DISTINCT FROM hr.employee_identity_subject(p_company)
      AND (r.peer_employee_id IS NULL OR r.peer_employee_id IS DISTINCT FROM
        hr.employee_identity_subject(p_company))
      AND EXISTS (SELECT 1 FROM hr.employee_shift_approval_decision last_step
        WHERE last_step.company_id=p_company AND last_step.request_id=p_request
          AND last_step.actor_id=hr.actor_id()
          AND last_step.operation_id=
            nullif(current_setting('hr.operation_id',true),'')::uuid
          AND last_step.decision='approved')
      AND NOT EXISTS (SELECT 1 FROM hr.employee_shift_approval_decision d
        LEFT JOIN hr.employee_shift_approval_policy p
          ON p.company_id=d.company_id AND p.id=d.policy_id
        WHERE d.company_id=p_company AND d.request_id=p_request
          AND (d.decision IS DISTINCT FROM 'approved' OR p.id IS NULL
            OR NOT p.active OR p.version<>d.policy_version
            OR p.branch_id IS DISTINCT FROM d.branch_id
            OR NOT hr.employee_shift_user_has_scope_permission(
              p_company,d.actor_id,d.branch_id,'employee.manage')
            OR NOT hr.employee_shift_user_has_scope_permission(
              p_company,d.actor_id,d.branch_id,'employee.read_sensitive')))
      AND NOT EXISTS (SELECT 1 FROM hr.employee_shift_approval_decision d
        WHERE d.company_id=p_company AND d.request_id=p_request
          AND d.actor_id=hr.actor_id() AND d.operation_id=
            nullif(current_setting('hr.operation_id',true),'')::uuid
          AND NOT hr.employee_shift_user_has_scope_permission(
            p_company,hr.actor_id(),d.branch_id,'employee.manage'))
      AND EXISTS (SELECT 1 FROM hr.employee e
        WHERE e.company_id=p_company AND e.id=r.requester_employee_id
          AND e.status='active' AND e.archived_at IS NULL
          AND e.branch_id IS NOT DISTINCT FROM r.requester_branch_id)
      AND (r.peer_employee_id IS NULL OR EXISTS (SELECT 1 FROM hr.employee e
        WHERE e.company_id=p_company AND e.id=r.peer_employee_id
          AND e.status='active' AND e.archived_at IS NULL
          AND e.branch_id IS NOT DISTINCT FROM r.peer_branch_id)))
$$;
REVOKE ALL ON FUNCTION hr.employee_shift_request_apply_valid(uuid,uuid) FROM PUBLIC;

CREATE FUNCTION hr.begin_employee_shift_request_apply(p_company uuid,p_request uuid)
RETURNS boolean LANGUAGE plpgsql VOLATILE SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
DECLARE v_request hr.employee_shift_request%ROWTYPE;
BEGIN
  SELECT * INTO v_request FROM hr.employee_shift_request r
    WHERE r.company_id=p_company AND r.id=p_request FOR UPDATE;
  IF NOT FOUND OR v_request.status NOT IN ('pending','peer_accepted','review')
      OR NOT v_request.approval_policy_complete THEN
    RETURN false;
  END IF;
  PERFORM e.id FROM hr.employee e
    WHERE e.company_id=p_company
      AND e.id IN (v_request.requester_employee_id,v_request.peer_employee_id)
    ORDER BY e.id FOR UPDATE;
  IF NOT EXISTS (SELECT 1 FROM hr.employee e
      WHERE e.company_id=p_company AND e.id=v_request.requester_employee_id
        AND e.status='active' AND e.archived_at IS NULL
        AND e.version=v_request.requester_employee_version
        AND e.branch_id IS NOT DISTINCT FROM v_request.requester_branch_id)
      OR (v_request.peer_employee_id IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM hr.employee e WHERE e.company_id=p_company
          AND e.id=v_request.peer_employee_id AND e.status='active'
          AND e.archived_at IS NULL AND e.version=v_request.peer_employee_version
          AND e.branch_id IS NOT DISTINCT FROM v_request.peer_branch_id)) THEN
    RETURN false;
  END IF;
  IF hr.employee_shift_request_apply_valid(p_company,p_request) THEN
    INSERT INTO hr.employee_shift_request_apply_context(
      transaction_id,backend_pid,company_id,request_id,actor_id,operation_id,
      completed_at)
    VALUES(txid_current(),pg_backend_pid(),p_company,p_request,hr.actor_id(),
      nullif(current_setting('hr.operation_id',true),'')::uuid,NULL)
    ON CONFLICT (transaction_id,backend_pid,company_id) DO NOTHING;
    INSERT INTO hr.employee_shift_request_apply_item(
      transaction_id,backend_pid,company_id,request_id,employee_id)
    SELECT txid_current(),pg_backend_pid(),p_company,p_request,participant.employee_id
    FROM (VALUES(v_request.requester_employee_id),(v_request.peer_employee_id))
      participant(employee_id)
    WHERE participant.employee_id IS NOT NULL
    ON CONFLICT (transaction_id,backend_pid,company_id,employee_id) DO NOTHING;
    RETURN true;
  END IF;
  RETURN false;
END
$$;
REVOKE ALL ON FUNCTION hr.begin_employee_shift_request_apply(uuid,uuid) FROM PUBLIC;

CREATE FUNCTION hr.employee_shift_request_apply_allowed(p_company uuid,p_employee uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
  SELECT EXISTS (SELECT 1 FROM hr.employee_shift_request_apply_context c
    JOIN hr.employee_shift_request r
      ON r.company_id=c.company_id AND r.id=c.request_id
    WHERE c.transaction_id=txid_current() AND c.backend_pid=pg_backend_pid()
      AND c.company_id=p_company AND c.actor_id=hr.actor_id()
      AND c.operation_id=nullif(current_setting('hr.operation_id',true),'')::uuid
      AND c.completed_at IS NULL
      AND (r.requester_employee_id=p_employee OR r.peer_employee_id=p_employee)
      AND hr.employee_shift_request_apply_valid(p_company,r.id))
$$;
REVOKE ALL ON FUNCTION hr.employee_shift_request_apply_allowed(uuid,uuid) FROM PUBLIC;

CREATE FUNCTION hr.complete_employee_shift_request_apply(p_company uuid,p_request uuid)
RETURNS boolean LANGUAGE plpgsql VOLATILE SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
BEGIN
  UPDATE hr.employee_shift_request_apply_context c
  SET completed_at=clock_timestamp()
  WHERE c.transaction_id=txid_current() AND c.backend_pid=pg_backend_pid()
    AND c.company_id=p_company AND c.request_id=p_request
    AND c.actor_id=hr.actor_id()
    AND c.operation_id=nullif(current_setting('hr.operation_id',true),'')::uuid
    AND c.completed_at IS NULL
    AND hr.employee_shift_request_apply_valid(p_company,p_request)
    AND hr.employee_shift_request_apply_items_complete(p_company,p_request);
  RETURN FOUND;
END
$$;
REVOKE ALL ON FUNCTION hr.complete_employee_shift_request_apply(uuid,uuid) FROM PUBLIC;

CREATE FUNCTION hr.end_employee_shift_request_apply(p_company uuid,p_request uuid)
RETURNS boolean LANGUAGE plpgsql VOLATILE SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
BEGIN
  DELETE FROM hr.employee_shift_request_apply_context c
  USING hr.employee_shift_request r
  WHERE c.transaction_id=txid_current() AND c.backend_pid=pg_backend_pid()
    AND c.company_id=p_company AND c.request_id=p_request
    AND c.actor_id=hr.actor_id()
    AND c.operation_id=nullif(current_setting('hr.operation_id',true),'')::uuid
    AND c.completed_at IS NOT NULL
    AND r.company_id=c.company_id AND r.id=c.request_id AND r.status='approved';
  RETURN FOUND;
END
$$;
REVOKE ALL ON FUNCTION hr.end_employee_shift_request_apply(uuid,uuid) FROM PUBLIC;
CREATE POLICY employee_shift_request_apply_read
  ON hr.employee FOR SELECT USING (
    hr.employee_shift_request_apply_allowed(company_id,id));
CREATE POLICY employee_shift_request_apply_update
  ON hr.employee FOR UPDATE USING (
    hr.employee_shift_request_apply_allowed(company_id,id))
  WITH CHECK (hr.employee_shift_request_apply_allowed(company_id,id));
CREATE FUNCTION hr.guard_employee_shift_request_apply_employee()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
BEGIN
  IF hr.employee_shift_request_apply_allowed(NEW.company_id,NEW.id) THEN
    IF (to_jsonb(OLD)-ARRAY['version','updated_at']) IS DISTINCT FROM
        (to_jsonb(NEW)-ARRAY['version','updated_at'])
        OR NEW.version<>OLD.version+1 THEN
      RAISE EXCEPTION 'shift request apply employee update invalid'
        USING ERRCODE='P0409';
    END IF;
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_employee_shift_request_apply_employee() FROM PUBLIC;
CREATE TRIGGER employee_shift_request_apply_employee_guard
  BEFORE UPDATE ON hr.employee FOR EACH ROW
  EXECUTE FUNCTION hr.guard_employee_shift_request_apply_employee();

CREATE FUNCTION hr.record_employee_shift_request_apply_employee()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
BEGIN
  IF hr.employee_shift_request_apply_allowed(NEW.company_id,NEW.id) THEN
    UPDATE hr.employee_shift_request_apply_item i
    SET employee_updated=true
    WHERE i.transaction_id=txid_current() AND i.backend_pid=pg_backend_pid()
      AND i.company_id=NEW.company_id AND i.employee_id=NEW.id
      AND NOT i.employee_updated;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'shift request apply employee evidence invalid'
        USING ERRCODE='P0409';
    END IF;
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.record_employee_shift_request_apply_employee() FROM PUBLIC;
CREATE TRIGGER employee_shift_request_apply_employee_record
  AFTER UPDATE ON hr.employee FOR EACH ROW
  EXECUTE FUNCTION hr.record_employee_shift_request_apply_employee();

CREATE FUNCTION hr.guard_employee_shift_request_apply_schedule()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE request_date date;
BEGIN
  IF hr.employee_shift_request_apply_allowed(NEW.company_id,NEW.employee_id) THEN
    SELECT effective_on INTO request_date FROM hr.employee_shift_request r
      JOIN hr.employee_shift_request_apply_context c
        ON c.company_id=r.company_id AND c.request_id=r.id
      WHERE c.transaction_id=txid_current() AND c.backend_pid=pg_backend_pid()
        AND c.actor_id=hr.actor_id() AND c.company_id=NEW.company_id
        AND (r.requester_employee_id=NEW.employee_id
          OR r.peer_employee_id=NEW.employee_id);
    IF NEW.effective_from IS DISTINCT FROM request_date
        OR NEW.override_kind IS NULL OR NEW.override_kind NOT IN ('work','rest')
        OR NEW.created_by IS DISTINCT FROM hr.actor_id() THEN
      RAISE EXCEPTION 'shift request apply schedule change invalid'
        USING ERRCODE='P0409';
    END IF;
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_employee_shift_request_apply_schedule() FROM PUBLIC;
CREATE TRIGGER employee_shift_request_apply_schedule_guard
  BEFORE INSERT ON hr.employee_work_schedule_change FOR EACH ROW
  EXECUTE FUNCTION hr.guard_employee_shift_request_apply_schedule();

CREATE FUNCTION hr.record_employee_shift_request_apply_schedule()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
BEGIN
  IF hr.employee_shift_request_apply_allowed(NEW.company_id,NEW.employee_id) THEN
    UPDATE hr.employee_shift_request_apply_item i
    SET schedule_inserted=true
    WHERE i.transaction_id=txid_current() AND i.backend_pid=pg_backend_pid()
      AND i.company_id=NEW.company_id AND i.employee_id=NEW.employee_id
      AND NOT i.schedule_inserted;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'shift request apply schedule evidence invalid'
        USING ERRCODE='P0409';
    END IF;
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.record_employee_shift_request_apply_schedule() FROM PUBLIC;
CREATE TRIGGER employee_shift_request_apply_schedule_record
  AFTER INSERT ON hr.employee_work_schedule_change FOR EACH ROW
  EXECUTE FUNCTION hr.record_employee_shift_request_apply_schedule();

CREATE FUNCTION hr.record_employee_shift_request_apply_history()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE current_version integer;
BEGIN
  IF hr.employee_shift_request_apply_allowed(NEW.company_id,NEW.employee_id) THEN
    SELECT e.version INTO current_version FROM hr.employee e
      WHERE e.company_id=NEW.company_id AND e.id=NEW.employee_id;
    IF NEW.user_id IS DISTINCT FROM hr.actor_id()
        OR NEW.action IS DISTINCT FROM 'employee_schedule_changed'
        OR NEW.version IS DISTINCT FROM current_version
        OR NEW.changed_fields IS DISTINCT FROM ARRAY['work_schedule'] THEN
      RAISE EXCEPTION 'shift request apply history invalid' USING ERRCODE='P0409';
    END IF;
    UPDATE hr.employee_shift_request_apply_item i
    SET history_inserted=true
    WHERE i.transaction_id=txid_current() AND i.backend_pid=pg_backend_pid()
      AND i.company_id=NEW.company_id AND i.employee_id=NEW.employee_id
      AND NOT i.history_inserted;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'shift request apply history evidence invalid'
        USING ERRCODE='P0409';
    END IF;
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.record_employee_shift_request_apply_history() FROM PUBLIC;
CREATE TRIGGER employee_shift_request_apply_history_record
  AFTER INSERT ON hr.employee_history FOR EACH ROW
  EXECUTE FUNCTION hr.record_employee_shift_request_apply_history();

ALTER POLICY employee_history_append ON hr.employee_history WITH CHECK (
  user_id=hr.actor_id() AND (
    hr.employee_has_access(company_id,employee_id,'employee.manage')
    OR (action='contract_approval_changed'
      AND hr.employee_has_access(company_id,employee_id,'employee.contract.approve')
      AND hr.employee_has_access(company_id,employee_id,'employee.read_sensitive'))
    OR hr.employee_shift_request_apply_allowed(company_id,employee_id)));
ALTER POLICY employee_work_schedule_read ON hr.employee_work_schedule_change USING (
  hr.employee_has_access(company_id,employee_id,'employee.read_sensitive')
  OR hr.employee_shift_request_apply_allowed(company_id,employee_id));
ALTER POLICY employee_work_schedule_append ON hr.employee_work_schedule_change
  WITH CHECK (created_by=hr.actor_id() AND (
    (hr.employee_has_access(company_id,employee_id,'employee.manage')
      AND hr.employee_has_access(company_id,employee_id,'employee.read_sensitive'))
    OR hr.employee_shift_request_apply_allowed(company_id,employee_id)));
ALTER POLICY attendance_period_read ON hr.attendance_period USING (
  hr.can_access(company_id,'employee.read_sensitive')
  OR EXISTS (SELECT 1 FROM hr.employee_shift_request r
    WHERE r.company_id=attendance_period.company_id
      AND hr.employee_shift_request_apply_allowed(r.company_id,r.requester_employee_id)));
ALTER POLICY attendance_period_event_read ON hr.attendance_period_event USING (
  hr.can_access(company_id,'employee.read_sensitive')
  OR EXISTS (SELECT 1 FROM hr.employee_shift_request r
    WHERE r.company_id=attendance_period_event.company_id
      AND hr.employee_shift_request_apply_allowed(r.company_id,r.requester_employee_id)));
CREATE OR REPLACE FUNCTION hr.employee_shift_schedule_history_for_request(
  p_company uuid,p_employee uuid,p_date date
) RETURNS TABLE(effective_on date,payload_ciphertext bytea,override_kind text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
  SELECT chosen.effective_from,chosen.payload_ciphertext,chosen.override_kind
  FROM (
    SELECT DISTINCT ON ((s.override_kind IS NOT NULL))
      s.effective_from,s.payload_ciphertext,s.override_kind
    FROM hr.employee_work_schedule_change s
    JOIN hr.employee e ON e.company_id=s.company_id AND e.id=s.employee_id
    WHERE e.company_id=p_company AND e.id=p_employee
      AND (hr.employee_identity_subject(p_company)=p_employee
        OR (hr.employee_has_access(p_company,p_employee,'employee.manage')
          AND hr.employee_has_access(p_company,p_employee,'employee.read_sensitive'))
        OR hr.employee_shift_request_apply_allowed(p_company,p_employee))
      AND e.status='active' AND e.archived_at IS NULL
      AND ((s.override_kind IS NULL AND s.effective_from<=p_date)
        OR (s.override_kind IS NOT NULL AND s.effective_from=p_date))
    ORDER BY (s.override_kind IS NOT NULL),s.effective_from DESC,
      s.created_at DESC,s.id DESC
  ) chosen
$$;
REVOKE ALL ON FUNCTION hr.employee_shift_schedule_history_for_request(uuid,uuid,date)
  FROM PUBLIC;

CREATE OR REPLACE FUNCTION hr.employee_shift_request_date_open(
  p_company uuid,p_date date,p_overnight boolean
) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
  SELECT (hr.employee_identity_subject(p_company) IS NOT NULL
      OR hr.can_access(p_company,'employee.manage')
      OR EXISTS (SELECT 1 FROM hr.employee_shift_request r
        WHERE r.company_id=p_company
          AND hr.employee_shift_request_apply_allowed(
            r.company_id,r.requester_employee_id))
      OR EXISTS (SELECT 1 FROM hr.employee e
        WHERE e.company_id=p_company
          AND hr.employee_has_access(p_company,e.id,'employee.manage')))
    AND p_date>current_date
    AND NOT EXISTS (
      SELECT 1 FROM hr.attendance_period p
      JOIN LATERAL (
        SELECT e.event FROM hr.attendance_period_event e
        WHERE e.company_id=p.company_id AND e.period_id=p.id
        ORDER BY e.sequence DESC LIMIT 1
      ) latest ON true
      WHERE p.company_id=p_company AND latest.event='closed'
        AND p.starts_on<=p_date+CASE WHEN p_overnight THEN 1 ELSE 0 END
        AND p.ends_on>=p_date
    )
$$;
REVOKE ALL ON FUNCTION hr.employee_shift_request_date_open(uuid,date,boolean)
  FROM PUBLIC;
CREATE OR REPLACE FUNCTION hr.guard_employee_shift_approval_decision()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE v_request hr.employee_shift_request;
BEGIN
  IF TG_OP<>'UPDATE' OR OLD.decision IS NOT NULL
      OR OLD.company_id IS DISTINCT FROM NEW.company_id
      OR OLD.request_id IS DISTINCT FROM NEW.request_id
      OR OLD.branch_order IS DISTINCT FROM NEW.branch_order
      OR OLD.branch_id IS DISTINCT FROM NEW.branch_id
      OR OLD.policy_id IS DISTINCT FROM NEW.policy_id
      OR OLD.policy_version IS DISTINCT FROM NEW.policy_version
      OR OLD.step IS DISTINCT FROM NEW.step
      OR OLD.reviewer_user_id IS DISTINCT FROM NEW.reviewer_user_id
      OR NEW.reviewer_user_id IS DISTINCT FROM hr.actor_id()
      OR NEW.actor_id IS DISTINCT FROM hr.actor_id()
      OR NEW.operation_id IS DISTINCT FROM
        nullif(current_setting('hr.operation_id',true),'')::uuid
      OR NEW.decision NOT IN ('approved','rejected')
      OR NEW.decided_at IS NULL THEN
    RAISE EXCEPTION 'shift approval decision invalid' USING ERRCODE='P0409';
  END IF;
  SELECT * INTO v_request FROM hr.employee_shift_request r
    WHERE r.company_id=NEW.company_id AND r.id=NEW.request_id FOR UPDATE;
  IF NOT FOUND OR v_request.status NOT IN ('pending','peer_accepted','review')
      OR NOT v_request.approval_policy_complete
      OR (v_request.kind='swap' AND v_request.peer_decision IS DISTINCT FROM 'accepted')
      OR v_request.requester_employee_id=hr.employee_identity_subject(NEW.company_id)
      OR v_request.peer_employee_id=hr.employee_identity_subject(NEW.company_id)
      OR NOT EXISTS (SELECT 1 FROM hr.employee_shift_approval_policy p
        WHERE p.company_id=NEW.company_id AND p.id=NEW.policy_id
          AND p.version=NEW.policy_version AND p.active
          AND p.branch_id IS NOT DISTINCT FROM NEW.branch_id)
      OR EXISTS (SELECT 1 FROM hr.employee_shift_approval_decision earlier
        WHERE earlier.company_id=NEW.company_id AND earlier.request_id=NEW.request_id
          AND earlier.branch_order=NEW.branch_order
          AND earlier.step<NEW.step
          AND earlier.decision IS DISTINCT FROM 'approved') THEN
    RAISE EXCEPTION 'shift approval stage unavailable' USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;
CREATE OR REPLACE FUNCTION hr.guard_employee_shift_request()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE requester record; peer record;
BEGIN
  IF TG_OP='INSERT' THEN
    PERFORM pg_advisory_xact_lock(hashtextextended(
      NEW.company_id::text||':shift-request:'||NEW.effective_on::text,0));
    IF EXISTS (SELECT 1 FROM hr.employee_shift_request r
      WHERE r.company_id=NEW.company_id AND r.effective_on=NEW.effective_on
        AND r.status IN ('pending','peer_accepted','review')
        AND (r.requester_employee_id=NEW.requester_employee_id
          OR r.peer_employee_id=NEW.requester_employee_id
          OR r.requester_employee_id=NEW.peer_employee_id
          OR r.peer_employee_id=NEW.peer_employee_id)) THEN
      RAISE EXCEPTION 'duplicate active shift request' USING ERRCODE='P0409';
    END IF;
    SELECT * INTO requester FROM hr.employee_shift_request_employee(
      NEW.company_id,NEW.requester_employee_id);
    IF NOT FOUND OR NEW.requester_employee_id IS DISTINCT FROM
        hr.employee_identity_subject(NEW.company_id)
        OR NEW.created_by IS DISTINCT FROM hr.actor_id()
        OR NEW.status<>'pending' OR NEW.version<>1
        OR requester.status IS DISTINCT FROM 'active'
        OR requester.archived_at IS NOT NULL
        OR requester.branch_id IS DISTINCT FROM NEW.requester_branch_id
        OR requester.version IS DISTINCT FROM NEW.requester_employee_version
        OR requester.hire_date>NEW.effective_on
        OR NOT EXISTS (SELECT 1 FROM hr.employee_shift_schedule_history_for_request(
          NEW.company_id,NEW.requester_employee_id,NEW.effective_on))
        OR NEW.effective_on<=current_date
        OR NOT hr.employee_shift_request_date_open(
          NEW.company_id,NEW.effective_on,false) THEN
      RAISE EXCEPTION 'shift request target unavailable' USING ERRCODE='P0409';
    END IF;
    IF NEW.kind='swap' THEN
      SELECT * INTO peer FROM hr.employee_shift_request_employee(
        NEW.company_id,NEW.peer_employee_id);
      IF NOT FOUND OR NEW.peer_employee_id IS NOT DISTINCT FROM
          NEW.requester_employee_id OR peer.status IS DISTINCT FROM 'active'
          OR peer.archived_at IS NOT NULL
          OR peer.branch_id IS DISTINCT FROM NEW.peer_branch_id
          OR peer.version IS DISTINCT FROM NEW.peer_employee_version
          OR peer.employee_no IS DISTINCT FROM NEW.peer_employee_no
          OR peer.hire_date>NEW.effective_on
          OR NOT EXISTS (SELECT 1 FROM hr.employee_shift_schedule_history_for_request(
            NEW.company_id,NEW.peer_employee_id,NEW.effective_on)) THEN
        RAISE EXCEPTION 'shift swap peer unavailable' USING ERRCODE='P0409';
      END IF;
    END IF;
    IF NOT hr.can_access(NEW.company_id,'employee.self.shift_request') THEN
      RAISE EXCEPTION 'shift request identity denied' USING ERRCODE='42501';
    END IF;
    RETURN NEW;
  END IF;

  IF OLD.company_id IS DISTINCT FROM NEW.company_id
      OR OLD.id IS DISTINCT FROM NEW.id
      OR OLD.requester_employee_id IS DISTINCT FROM NEW.requester_employee_id
      OR OLD.requester_employee_no IS DISTINCT FROM NEW.requester_employee_no
      OR OLD.requester_branch_id IS DISTINCT FROM NEW.requester_branch_id
      OR OLD.requester_employee_version IS DISTINCT FROM NEW.requester_employee_version
      OR OLD.peer_employee_id IS DISTINCT FROM NEW.peer_employee_id
      OR OLD.peer_employee_no IS DISTINCT FROM NEW.peer_employee_no
      OR OLD.peer_branch_id IS DISTINCT FROM NEW.peer_branch_id
      OR OLD.peer_employee_version IS DISTINCT FROM NEW.peer_employee_version
      OR OLD.kind IS DISTINCT FROM NEW.kind
      OR OLD.effective_on IS DISTINCT FROM NEW.effective_on
      OR OLD.proposed_change_ciphertext IS DISTINCT FROM NEW.proposed_change_ciphertext
      OR OLD.proposed_reason IS DISTINCT FROM NEW.proposed_reason
      OR OLD.policy_snapshot IS DISTINCT FROM NEW.policy_snapshot
      OR OLD.approval_policy_complete IS DISTINCT FROM NEW.approval_policy_complete
      OR OLD.created_by IS DISTINCT FROM NEW.created_by
      OR OLD.created_at IS DISTINCT FROM NEW.created_at
      OR NEW.version<>OLD.version+1 THEN
    RAISE EXCEPTION 'shift request transition invalid' USING ERRCODE='P0409';
  END IF;
  IF OLD.status IN ('pending','peer_accepted','review')
      AND NEW.status IN ('review','approved','rejected')
      AND NEW.approval_step=OLD.approval_step+1
      AND NEW.requester_employee_id IS NOT DISTINCT FROM OLD.requester_employee_id
      AND NEW.peer_employee_id IS NOT DISTINCT FROM OLD.peer_employee_id
      AND hr.employee_identity_subject(NEW.company_id) IS DISTINCT FROM
        NEW.requester_employee_id
      AND (NEW.peer_employee_id IS NULL OR
        hr.employee_identity_subject(NEW.company_id) IS DISTINCT FROM
          NEW.peer_employee_id)
      AND EXISTS (SELECT 1 FROM hr.employee_shift_approval_decision d
        WHERE d.company_id=NEW.company_id AND d.request_id=NEW.id
          AND d.actor_id=hr.actor_id() AND d.reviewer_user_id=hr.actor_id()
          AND d.decision IS NOT NULL AND d.operation_id=
            nullif(current_setting('hr.operation_id',true),'')::uuid)
      AND (NEW.status<>'approved' OR NOT EXISTS (
        SELECT 1 FROM hr.employee_shift_approval_decision d
        WHERE d.company_id=NEW.company_id AND d.request_id=NEW.id
          AND d.decision IS DISTINCT FROM 'approved'))
      AND (NEW.status<>'approved' OR
        hr.employee_shift_request_apply_completed(NEW.company_id,NEW.id))
      AND (NEW.status<>'rejected' OR EXISTS (
        SELECT 1 FROM hr.employee_shift_approval_decision d
        WHERE d.company_id=NEW.company_id AND d.request_id=NEW.id
          AND d.decision='rejected'))
      AND (NEW.status<>'review' OR EXISTS (
        SELECT 1 FROM hr.employee_shift_approval_decision d
        WHERE d.company_id=NEW.company_id AND d.request_id=NEW.id
          AND d.decision IS NULL)) THEN
    RETURN NEW;
  END IF;
  IF OLD.status='pending' AND OLD.kind='swap'
      AND NEW.peer_employee_id=hr.employee_identity_subject(NEW.company_id)
      AND NEW.peer_decision IN ('accepted','rejected')
      AND NEW.peer_responded_by=hr.actor_id()
      AND NEW.peer_responded_at IS NOT NULL
      AND hr.can_access(NEW.company_id,'employee.self.shift_request')
      AND ((NEW.peer_decision='accepted' AND NEW.status='peer_accepted'
          AND NEW.peer_reason IS NULL)
        OR (NEW.peer_decision='rejected' AND NEW.status='rejected'
          AND NEW.peer_reason IS NOT NULL)) THEN
    SELECT * INTO requester FROM hr.employee_shift_request_employee(
      NEW.company_id,NEW.requester_employee_id);
    SELECT * INTO peer FROM hr.employee_shift_request_employee(
      NEW.company_id,NEW.peer_employee_id);
    IF NOT FOUND OR requester.status IS DISTINCT FROM 'active'
        OR requester.archived_at IS NOT NULL OR peer.status IS DISTINCT FROM 'active'
        OR peer.archived_at IS NOT NULL
        OR requester.version IS DISTINCT FROM NEW.requester_employee_version
        OR peer.version IS DISTINCT FROM NEW.peer_employee_version
        OR requester.branch_id IS DISTINCT FROM NEW.requester_branch_id
        OR peer.branch_id IS DISTINCT FROM NEW.peer_branch_id
        OR NOT hr.employee_shift_request_date_open(
          NEW.company_id,NEW.effective_on,false) THEN
      RAISE EXCEPTION 'shift swap scope changed' USING ERRCODE='P0409';
    END IF;
    RETURN NEW;
  END IF;
  IF OLD.status='pending'
      AND NEW.status='withdrawn'
      AND NEW.requester_employee_id=hr.employee_identity_subject(NEW.company_id)
      AND NEW.withdrawn_by=hr.actor_id()
      AND NEW.withdrawn_at IS NOT NULL
      AND hr.can_access(NEW.company_id,'employee.self.shift_request')
      AND NEW.peer_decision IS NOT DISTINCT FROM OLD.peer_decision
      AND NEW.peer_reason IS NOT DISTINCT FROM OLD.peer_reason
      AND NEW.peer_responded_by IS NOT DISTINCT FROM OLD.peer_responded_by
      AND NEW.peer_responded_at IS NOT DISTINCT FROM OLD.peer_responded_at THEN
    RETURN NEW;
  END IF;
  RAISE EXCEPTION 'shift request transition invalid' USING ERRCODE='P0409';
END
$$;
CREATE OR REPLACE FUNCTION hr.snapshot_employee_shift_approval_policy()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE v_branch uuid; v_policy uuid; v_version integer; v_active boolean;
  v_steps jsonb; v_snapshot jsonb:='[]'::jsonb; v_complete boolean:=true;
  v_order integer:=0;
BEGIN
  FOR v_branch IN
    SELECT scope.branch_id FROM (
      SELECT NEW.requester_branch_id AS branch_id
      UNION SELECT NEW.peer_branch_id WHERE NEW.peer_employee_id IS NOT NULL
    ) scope ORDER BY scope.branch_id NULLS FIRST
  LOOP
    v_order:=v_order+1;
    SELECT p.id,p.version,p.active INTO v_policy,v_version,v_active
    FROM hr.employee_shift_approval_policy p
    WHERE p.company_id=NEW.company_id AND p.branch_id IS NOT DISTINCT FROM v_branch
    FOR SHARE;
    IF NOT FOUND OR NOT v_active THEN
      v_complete:=false;
      v_snapshot:=v_snapshot||jsonb_build_array(jsonb_build_object(
        'branch_id',v_branch,'policy_id',NULL,'policy_version',NULL,'steps','[]'::jsonb));
      CONTINUE;
    END IF;
    SELECT coalesce(jsonb_agg(jsonb_build_object(
        'step',s.step,'reviewer_user_id',s.reviewer_user_id)
        ORDER BY s.step),'[]'::jsonb) INTO v_steps
    FROM hr.employee_shift_approval_policy_stage s
    WHERE s.company_id=NEW.company_id AND s.policy_id=v_policy;
    IF jsonb_array_length(v_steps)=0 THEN v_complete:=false; END IF;
    v_snapshot:=v_snapshot||jsonb_build_array(jsonb_build_object(
      'branch_id',v_branch,'policy_id',v_policy,'policy_version',v_version,
      'steps',v_steps));
  END LOOP;
  NEW.policy_snapshot:=v_snapshot;
  NEW.approval_policy_complete:=v_complete AND jsonb_array_length(v_snapshot)>0;
  RETURN NEW;
END
$$;

DROP POLICY employee_shift_request_manager_read ON hr.employee_shift_request;
CREATE POLICY employee_shift_request_manager_read ON hr.employee_shift_request
  FOR SELECT USING (
    (requester_branch_id IS NULL AND hr.can_access(company_id,'employee.manage')
      AND hr.can_access(company_id,'employee.read_sensitive'))
    OR (requester_branch_id IS NOT NULL
      AND hr.can_access_branch(company_id,requester_branch_id,'employee.manage')
      AND hr.can_access_branch(company_id,requester_branch_id,'employee.read_sensitive'))
    OR (peer_branch_id IS NULL AND hr.can_access(company_id,'employee.manage')
      AND hr.can_access(company_id,'employee.read_sensitive'))
    OR (peer_branch_id IS NOT NULL
      AND hr.can_access_branch(company_id,peer_branch_id,'employee.manage')
      AND hr.can_access_branch(company_id,peer_branch_id,'employee.read_sensitive'))
    OR hr.employee_shift_actor_on_request(company_id,id));

DROP POLICY employee_shift_approval_policy_read ON hr.employee_shift_approval_policy;
CREATE POLICY employee_shift_approval_policy_read
  ON hr.employee_shift_approval_policy FOR SELECT USING (
    (branch_id IS NULL AND hr.can_access(company_id,'employee.manage')
      AND hr.can_access(company_id,'employee.read_sensitive'))
    OR (branch_id IS NOT NULL
      AND hr.can_access_branch(company_id,branch_id,'employee.manage')
      AND hr.can_access_branch(company_id,branch_id,'employee.read_sensitive'))
    OR hr.employee_shift_actor_on_policy(company_id,id));

DROP POLICY employee_shift_approval_decision_read
  ON hr.employee_shift_approval_decision;
CREATE POLICY employee_shift_approval_decision_read
  ON hr.employee_shift_approval_decision FOR SELECT USING (
    (branch_id IS NULL AND hr.can_access(company_id,'employee.manage')
      AND hr.can_access(company_id,'employee.read_sensitive'))
    OR (branch_id IS NOT NULL
      AND hr.can_access_branch(company_id,branch_id,'employee.manage')
      AND hr.can_access_branch(company_id,branch_id,'employee.read_sensitive'))
    OR hr.employee_shift_actor_on_request(company_id,request_id));

ALTER POLICY employee_history_append ON hr.employee_history WITH CHECK (
  user_id=hr.actor_id() AND (
    hr.employee_has_access(company_id,employee_id,'employee.manage')
    OR (action='contract_approval_changed'
      AND hr.employee_has_access(company_id,employee_id,'employee.contract.approve')
      AND hr.employee_has_access(company_id,employee_id,'employee.read_sensitive'))
    OR hr.employee_shift_request_apply_allowed(company_id,employee_id)));
ALTER POLICY employee_work_schedule_read ON hr.employee_work_schedule_change USING (
  hr.employee_has_access(company_id,employee_id,'employee.read_sensitive')
  OR hr.employee_shift_request_apply_allowed(company_id,employee_id));
ALTER POLICY employee_work_schedule_append ON hr.employee_work_schedule_change
  WITH CHECK (created_by=hr.actor_id() AND (
    (hr.employee_has_access(company_id,employee_id,'employee.manage')
      AND hr.employee_has_access(company_id,employee_id,'employee.read_sensitive'))
    OR hr.employee_shift_request_apply_allowed(company_id,employee_id)));
ALTER POLICY attendance_period_read ON hr.attendance_period USING (
  hr.can_access(company_id,'employee.read_sensitive')
  OR EXISTS (SELECT 1 FROM hr.employee_shift_request r
    WHERE r.company_id=attendance_period.company_id
      AND hr.employee_shift_request_apply_allowed(r.company_id,r.requester_employee_id)));
ALTER POLICY attendance_period_event_read ON hr.attendance_period_event USING (
  hr.can_access(company_id,'employee.read_sensitive')
  OR EXISTS (SELECT 1 FROM hr.employee_shift_request r
    WHERE r.company_id=attendance_period_event.company_id
      AND hr.employee_shift_request_apply_allowed(r.company_id,r.requester_employee_id)));
CREATE OR REPLACE FUNCTION hr.guard_employee_shift_approval_policy_stage()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE v_branch uuid;
BEGIN
  SELECT branch_id INTO v_branch FROM hr.employee_shift_approval_policy
    WHERE company_id=NEW.company_id AND id=NEW.policy_id;
  IF NOT FOUND OR NOT hr.employee_shift_user_has_scope_permission(
      NEW.company_id,NEW.reviewer_user_id,v_branch,'employee.manage')
      OR NOT hr.employee_shift_user_has_scope_permission(
      NEW.company_id,NEW.reviewer_user_id,v_branch,'employee.read_sensitive') THEN
    RAISE EXCEPTION 'shift approval reviewer scope invalid' USING ERRCODE='42501';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_employee_shift_approval_policy_stage() FROM PUBLIC;

DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='hrpro_api') THEN
    EXECUTE 'REVOKE ALL ON hr.employee_shift_request_apply_context FROM hrpro_api';
    EXECUTE 'REVOKE ALL ON hr.employee_shift_request_apply_item FROM hrpro_api';
    EXECUTE 'REVOKE UPDATE ON hr.employee_shift_approval_policy FROM hrpro_api';
    EXECUTE 'GRANT UPDATE(active,version,updated_by,updated_at) ON hr.employee_shift_approval_policy TO hrpro_api';
    EXECUTE 'REVOKE UPDATE ON hr.employee_shift_approval_policy_stage FROM hrpro_api';
    EXECUTE 'REVOKE UPDATE ON hr.employee_shift_approval_decision FROM hrpro_api';
    EXECUTE 'GRANT UPDATE(decision,reason,actor_id,operation_id,decided_at) ON hr.employee_shift_approval_decision TO hrpro_api';
    EXECUTE 'GRANT EXECUTE ON FUNCTION hr.employee_shift_actor_on_request(uuid,uuid),hr.employee_shift_actor_on_policy(uuid,uuid),hr.employee_shift_request_apply_valid(uuid,uuid),hr.begin_employee_shift_request_apply(uuid,uuid),hr.employee_shift_request_apply_allowed(uuid,uuid),hr.complete_employee_shift_request_apply(uuid,uuid),hr.end_employee_shift_request_apply(uuid,uuid) TO hrpro_api';
  END IF;
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='hr_dev_api') THEN
    EXECUTE 'REVOKE ALL ON hr.employee_shift_request_apply_context FROM hr_dev_api';
    EXECUTE 'REVOKE ALL ON hr.employee_shift_request_apply_item FROM hr_dev_api';
    EXECUTE 'REVOKE UPDATE ON hr.employee_shift_approval_policy FROM hr_dev_api';
    EXECUTE 'GRANT UPDATE(active,version,updated_by,updated_at) ON hr.employee_shift_approval_policy TO hr_dev_api';
    EXECUTE 'REVOKE UPDATE ON hr.employee_shift_approval_policy_stage FROM hr_dev_api';
    EXECUTE 'REVOKE UPDATE ON hr.employee_shift_approval_decision FROM hr_dev_api';
    EXECUTE 'GRANT UPDATE(decision,reason,actor_id,operation_id,decided_at) ON hr.employee_shift_approval_decision TO hr_dev_api';
    EXECUTE 'GRANT EXECUTE ON FUNCTION hr.employee_shift_actor_on_request(uuid,uuid),hr.employee_shift_actor_on_policy(uuid,uuid),hr.employee_shift_request_apply_valid(uuid,uuid),hr.begin_employee_shift_request_apply(uuid,uuid),hr.employee_shift_request_apply_allowed(uuid,uuid),hr.complete_employee_shift_request_apply(uuid,uuid),hr.end_employee_shift_request_apply(uuid,uuid) TO hr_dev_api';
  END IF;
END $$;
