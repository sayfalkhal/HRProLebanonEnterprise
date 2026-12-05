-- F43 actual-expense links to F42 claims.  This migration depends on
-- travel_authorization (118) and expense_claim_workflow (120).
-- The link stores identifiers and version snapshots only; it never copies
-- claim amounts, currencies, purpose, receipts, or payment state.

CREATE TABLE hr.travel_expense_claim_link (
  company_id uuid NOT NULL,
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  employee_id uuid NOT NULL,
  travel_request_id uuid NOT NULL,
  claim_id uuid NOT NULL,
  branch_id uuid,
  baseline_travel_revision integer NOT NULL CHECK (baseline_travel_revision>0),
  linked_travel_version integer NOT NULL CHECK (linked_travel_version>0),
  linked_claim_version integer NOT NULL CHECK (linked_claim_version>0),
  linked_claim_revision integer NOT NULL CHECK (linked_claim_revision>0),
  linked_by uuid NOT NULL REFERENCES hr.app_user(id),
  operation_id uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,id),
  UNIQUE(company_id,claim_id),
  UNIQUE(company_id,employee_id,travel_request_id,claim_id,id),
  FOREIGN KEY(company_id,employee_id,travel_request_id)
    REFERENCES hr.travel_request(company_id,employee_id,id),
  FOREIGN KEY(company_id,employee_id,claim_id)
    REFERENCES hr.expense_claim(company_id,employee_id,id),
  FOREIGN KEY(company_id,branch_id)
    REFERENCES hr.branch(company_id,id),
  FOREIGN KEY(company_id,employee_id,travel_request_id,baseline_travel_revision)
    REFERENCES hr.travel_request_revision(company_id,employee_id,request_id,revision),
  FOREIGN KEY(company_id,employee_id,claim_id,linked_claim_revision)
    REFERENCES hr.expense_claim_revision(company_id,employee_id,claim_id,revision)
);
CREATE INDEX travel_expense_claim_link_trip_idx
  ON hr.travel_expense_claim_link(company_id,travel_request_id,created_at,id);

CREATE TABLE hr.travel_expense_claim_link_event (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  company_id uuid NOT NULL,
  employee_id uuid NOT NULL,
  travel_request_id uuid NOT NULL,
  claim_id uuid NOT NULL,
  link_id uuid NOT NULL,
  event text NOT NULL CHECK (event IN (
    'linked','claim_submitted','claim_resubmitted','claim_corrected',
    'claim_approved','claim_rejected','claim_withdrawn',
    'travel_amendment_approved','travel_amendment_review_required',
    'travel_cancelled_review_required'
  )),
  review_required boolean NOT NULL DEFAULT false,
  actor_id uuid NOT NULL REFERENCES hr.app_user(id),
  operation_id uuid NOT NULL,
  travel_version integer NOT NULL CHECK (travel_version>0),
  travel_revision integer NOT NULL CHECK (travel_revision>0),
  claim_version integer NOT NULL CHECK (claim_version>0),
  claim_revision integer NOT NULL CHECK (claim_revision>0),
  occurred_at timestamptz NOT NULL DEFAULT now(),
  FOREIGN KEY(company_id,employee_id,travel_request_id,claim_id,link_id)
    REFERENCES hr.travel_expense_claim_link(company_id,employee_id,travel_request_id,claim_id,id),
  FOREIGN KEY(company_id,employee_id,travel_request_id,travel_revision)
    REFERENCES hr.travel_request_revision(company_id,employee_id,request_id,revision),
  FOREIGN KEY(company_id,employee_id,claim_id,claim_revision)
    REFERENCES hr.expense_claim_revision(company_id,employee_id,claim_id,revision)
);
CREATE INDEX travel_expense_claim_link_event_idx
  ON hr.travel_expense_claim_link_event(company_id,link_id,id);

CREATE FUNCTION hr.travel_expense_claim_links_for_employee(
  p_company uuid,p_travel_request uuid
) RETURNS TABLE(
  link_id uuid,claim_id uuid,claim_status text,claim_version integer,
  claim_revision integer,linked_at timestamptz,linked_by uuid,
  approved_travel_revision integer,review_required boolean
) LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
  SELECT l.id,l.claim_id,c.status,c.version,c.current_revision,l.created_at,
    l.linked_by,l.baseline_travel_revision,EXISTS (
      SELECT 1 FROM hr.travel_expense_claim_link_event e
      WHERE e.company_id=l.company_id AND e.link_id=l.id AND e.review_required)
  FROM hr.travel_expense_claim_link l
  JOIN hr.travel_request t ON t.company_id=l.company_id
    AND t.employee_id=l.employee_id AND t.id=l.travel_request_id
  JOIN hr.expense_claim c ON c.company_id=l.company_id
    AND c.employee_id=l.employee_id AND c.id=l.claim_id
  WHERE l.company_id=p_company AND l.travel_request_id=p_travel_request
    AND (hr.travel_scope_access(l.company_id,l.branch_id,'travel.read')
      OR hr.travel_scope_access(l.company_id,l.branch_id,'travel.manage')
      OR hr.travel_scope_access(l.company_id,l.branch_id,'travel.review'))
    AND hr.expense_claim_employee_access(l.company_id,l.employee_id,'expense.claim.read')
    AND hr.employee_has_access(l.company_id,l.employee_id,'employee.read_sensitive')
$$;
REVOKE ALL ON FUNCTION hr.travel_expense_claim_links_for_employee(uuid,uuid) FROM PUBLIC;

-- These narrow SECURITY DEFINER lookups allow a proxy submitter to validate a
-- claim that employee-scoped RLS intentionally does not expose as a list row.
-- They disclose only current state identifiers to an actor with both exact
-- travel-manage and employee-scoped claim-submit/sensitive access.
CREATE FUNCTION hr.travel_expense_claim_link_context(
  p_company uuid,p_travel_request uuid,p_claim uuid
) RETURNS TABLE(
  employee_id uuid,branch_id uuid,employee_branch_id uuid,
  travel_status text,travel_version integer,travel_revision integer,
  travel_revision_kind text,claim_status text,claim_version integer,
  claim_revision integer,claim_branch_id uuid
) LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
  SELECT t.employee_id,t.branch_id,e.branch_id,t.status,t.version,
    t.current_revision,t.current_revision_kind,c.status,c.version,
    c.current_revision,c.branch_id_at_submission
  FROM hr.travel_request t
  JOIN hr.expense_claim c ON c.company_id=t.company_id
    AND c.employee_id=t.employee_id
  JOIN hr.employee e ON e.company_id=t.company_id AND e.id=t.employee_id
  WHERE t.company_id=p_company AND t.id=p_travel_request AND c.id=p_claim
    AND e.archived_at IS NULL
    AND t.branch_id IS NOT DISTINCT FROM c.branch_id_at_submission
    AND e.branch_id IS NOT DISTINCT FROM t.branch_id
    AND hr.travel_scope_access(t.company_id,t.branch_id,'travel.manage')
    AND hr.expense_claim_employee_access(t.company_id,t.employee_id,'expense.claim.submit')
    AND hr.employee_has_access(t.company_id,t.employee_id,'employee.read_sensitive')
    AND (t.branch_id IS NULL OR hr.attendance_branch_is_active(t.company_id,t.branch_id))
$$;
REVOKE ALL ON FUNCTION hr.travel_expense_claim_link_context(uuid,uuid,uuid) FROM PUBLIC;

CREATE FUNCTION hr.lock_travel_expense_claim_link_context(
  p_company uuid,p_travel_request uuid,p_claim uuid
) RETURNS TABLE(
  employee_id uuid,branch_id uuid,employee_branch_id uuid,
  travel_status text,travel_version integer,travel_revision integer,
  travel_revision_kind text,claim_status text,claim_version integer,
  claim_revision integer,claim_branch_id uuid
) LANGUAGE plpgsql VOLATILE SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
DECLARE
  v_employee uuid;
  v_claim_status text;
  v_claim_version integer;
  v_claim_revision integer;
  v_claim_branch uuid;
  v_travel_branch uuid;
  v_travel_status text;
  v_travel_version integer;
  v_travel_revision integer;
  v_travel_kind text;
  v_employee_branch uuid;
BEGIN
  -- All claim writes and link writes lock claim before trip.
  SELECT c.employee_id,c.status,c.version,c.current_revision,c.branch_id_at_submission
    INTO v_employee,v_claim_status,v_claim_version,v_claim_revision,v_claim_branch
  FROM hr.expense_claim c
  WHERE c.company_id=p_company AND c.id=p_claim
  FOR UPDATE;
  IF NOT FOUND THEN RETURN; END IF;
  -- Travel authorization locks employee before request; use the same order
  -- after the claim lock so concurrent transfers cannot deadlock link writes.
  SELECT e.branch_id INTO v_employee_branch FROM hr.employee e
  WHERE e.company_id=p_company AND e.id=v_employee AND e.archived_at IS NULL
  FOR SHARE;
  IF NOT FOUND THEN RETURN; END IF;
  SELECT t.branch_id,t.status,t.version,t.current_revision,t.current_revision_kind
    INTO v_travel_branch,v_travel_status,v_travel_version,v_travel_revision,v_travel_kind
  FROM hr.travel_request t
  WHERE t.company_id=p_company AND t.employee_id=v_employee AND t.id=p_travel_request
  FOR UPDATE;
  IF NOT FOUND OR v_travel_branch IS DISTINCT FROM v_claim_branch
      OR v_employee_branch IS DISTINCT FROM v_travel_branch
      OR NOT hr.travel_scope_access(p_company,v_travel_branch,'travel.manage')
      OR NOT hr.expense_claim_employee_access(p_company,v_employee,'expense.claim.submit')
      OR NOT hr.employee_has_access(p_company,v_employee,'employee.read_sensitive')
      OR (v_travel_branch IS NOT NULL AND NOT hr.attendance_branch_is_active(p_company,v_travel_branch)) THEN
    RETURN;
  END IF;
  RETURN QUERY SELECT v_employee,v_travel_branch,v_employee_branch,v_travel_status,
    v_travel_version,v_travel_revision,v_travel_kind,v_claim_status,
    v_claim_version,v_claim_revision,v_claim_branch;
END
$$;
REVOKE ALL ON FUNCTION hr.lock_travel_expense_claim_link_context(uuid,uuid,uuid) FROM PUBLIC;

CREATE FUNCTION hr.guard_travel_expense_claim_link()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
DECLARE
  current_operation uuid;
  claim_status text;
  claim_version integer;
  claim_revision integer;
  claim_branch uuid;
  travel_status text;
  travel_version integer;
  travel_revision integer;
  travel_kind text;
  travel_branch uuid;
  employee_branch uuid;
BEGIN
  current_operation:=NULLIF(current_setting('hr.operation_id',true),'')::uuid;
  IF TG_OP<>'INSERT' OR current_operation IS NULL
      OR NEW.operation_id IS DISTINCT FROM current_operation
      OR NEW.linked_by IS DISTINCT FROM hr.actor_id() THEN
    RAISE EXCEPTION 'travel claim link actor or operation mismatch' USING ERRCODE='P0409';
  END IF;
  SELECT c.status,c.version,c.current_revision,c.branch_id_at_submission
    INTO claim_status,claim_version,claim_revision,claim_branch
  FROM hr.expense_claim c
  WHERE c.company_id=NEW.company_id AND c.employee_id=NEW.employee_id
    AND c.id=NEW.claim_id
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'travel claim link conflict' USING ERRCODE='P0409';
  END IF;
  SELECT e.branch_id INTO employee_branch FROM hr.employee e
  WHERE e.company_id=NEW.company_id AND e.id=NEW.employee_id
    AND e.archived_at IS NULL
  FOR SHARE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'travel claim link conflict' USING ERRCODE='P0409';
  END IF;
  SELECT t.status,t.version,t.current_revision,t.current_revision_kind,t.branch_id
    INTO travel_status,travel_version,travel_revision,travel_kind,travel_branch
  FROM hr.travel_request t
  WHERE t.company_id=NEW.company_id AND t.employee_id=NEW.employee_id
    AND t.id=NEW.travel_request_id
  FOR UPDATE;
  IF NOT FOUND OR claim_status<>'draft' OR claim_version<>NEW.linked_claim_version
      OR claim_revision<>NEW.linked_claim_revision
      OR travel_status<>'approved' OR travel_kind NOT IN ('submission','amendment')
      OR travel_version<>NEW.linked_travel_version
      OR travel_revision<>NEW.baseline_travel_revision
      OR travel_branch IS DISTINCT FROM claim_branch
      OR employee_branch IS DISTINCT FROM claim_branch
      OR NEW.branch_id IS DISTINCT FROM travel_branch
      OR NOT EXISTS (SELECT 1 FROM hr.travel_request_revision r
        WHERE r.company_id=NEW.company_id AND r.employee_id=NEW.employee_id
          AND r.request_id=NEW.travel_request_id
          AND r.revision=NEW.baseline_travel_revision
          AND r.revision_kind IN ('submission','amendment')
          AND r.branch_id IS NOT DISTINCT FROM NEW.branch_id)
      OR NOT hr.travel_scope_access(NEW.company_id,NEW.branch_id,'travel.manage')
      OR NOT hr.expense_claim_employee_access(
        NEW.company_id,NEW.employee_id,'expense.claim.submit')
      OR NOT hr.employee_has_access(NEW.company_id,NEW.employee_id,'employee.read_sensitive')
      OR (NEW.branch_id IS NOT NULL AND NOT hr.attendance_branch_is_active(NEW.company_id,NEW.branch_id)) THEN
    RAISE EXCEPTION 'travel claim link conflict' USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_travel_expense_claim_link() FROM PUBLIC;
CREATE TRIGGER travel_expense_claim_link_guard
  BEFORE INSERT ON hr.travel_expense_claim_link
  FOR EACH ROW EXECUTE FUNCTION hr.guard_travel_expense_claim_link();

CREATE FUNCTION hr.guard_travel_expense_claim_link_event()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
DECLARE
  current_operation uuid;
  link_row hr.travel_expense_claim_link%ROWTYPE;
BEGIN
  IF TG_OP<>'INSERT' THEN
    RAISE EXCEPTION 'travel claim link history is append only' USING ERRCODE='42501';
  END IF;
  current_operation:=NULLIF(current_setting('hr.operation_id',true),'')::uuid;
  IF current_operation IS NULL OR NEW.operation_id IS DISTINCT FROM current_operation
      OR NEW.actor_id IS DISTINCT FROM hr.actor_id() THEN
    RAISE EXCEPTION 'travel claim link event actor or operation mismatch' USING ERRCODE='P0409';
  END IF;
  SELECT l.* INTO link_row FROM hr.travel_expense_claim_link l
  WHERE l.company_id=NEW.company_id AND l.employee_id=NEW.employee_id
    AND l.travel_request_id=NEW.travel_request_id AND l.claim_id=NEW.claim_id
    AND l.id=NEW.link_id;
  IF NOT FOUND OR NEW.travel_revision<1 OR NEW.claim_revision<1 THEN
    RAISE EXCEPTION 'travel claim link event conflict' USING ERRCODE='P0409';
  END IF;
  IF NEW.event='linked' THEN
    IF NEW.actor_id IS DISTINCT FROM link_row.linked_by
        OR NEW.operation_id IS DISTINCT FROM link_row.operation_id
        OR NEW.travel_version IS DISTINCT FROM link_row.linked_travel_version
        OR NEW.travel_revision IS DISTINCT FROM link_row.baseline_travel_revision
        OR NEW.claim_version IS DISTINCT FROM link_row.linked_claim_version
        OR NEW.claim_revision IS DISTINCT FROM link_row.linked_claim_revision
        OR NEW.review_required THEN
      RAISE EXCEPTION 'travel claim link event conflict' USING ERRCODE='P0409';
    END IF;
  ELSIF NEW.event IN ('claim_submitted','claim_resubmitted','claim_corrected',
      'claim_approved','claim_rejected','claim_withdrawn') THEN
    IF NOT EXISTS (SELECT 1 FROM hr.expense_claim_event e
      WHERE e.company_id=NEW.company_id AND e.employee_id=NEW.employee_id
        AND e.claim_id=NEW.claim_id AND e.version=NEW.claim_version
        AND e.actor_id=NEW.actor_id AND e.operation_id=NEW.operation_id
        AND e.event=CASE NEW.event
          WHEN 'claim_submitted' THEN 'submitted'
          WHEN 'claim_resubmitted' THEN 'resubmitted'
          WHEN 'claim_corrected' THEN 'corrected'
          WHEN 'claim_approved' THEN 'review_approved'
          WHEN 'claim_rejected' THEN 'rejected'
          WHEN 'claim_withdrawn' THEN 'withdrawn'
        END)
      OR NOT EXISTS (SELECT 1 FROM hr.expense_claim c
        WHERE c.company_id=NEW.company_id AND c.employee_id=NEW.employee_id
          AND c.id=NEW.claim_id AND c.version=NEW.claim_version
          AND c.current_revision=NEW.claim_revision)
      OR NOT EXISTS (SELECT 1 FROM hr.travel_request t
        WHERE t.company_id=NEW.company_id AND t.employee_id=NEW.employee_id
          AND t.id=NEW.travel_request_id AND t.version=NEW.travel_version
          AND t.current_revision=NEW.travel_revision) THEN
      RAISE EXCEPTION 'travel claim link event conflict' USING ERRCODE='P0409';
    END IF;
  ELSIF NEW.event IN ('travel_amendment_approved','travel_amendment_review_required',
      'travel_cancelled_review_required') THEN
    IF NOT EXISTS (SELECT 1 FROM hr.travel_event e
      WHERE e.company_id=NEW.company_id AND e.employee_id=NEW.employee_id
        AND e.request_id=NEW.travel_request_id AND e.version=NEW.travel_version
        AND e.actor_id=NEW.actor_id AND e.operation_id=NEW.operation_id
        AND e.event=CASE NEW.event
          WHEN 'travel_amendment_approved' THEN 'amendment_approved'
          WHEN 'travel_amendment_review_required' THEN 'amendment_approved'
          WHEN 'travel_cancelled_review_required' THEN 'request_cancelled'
        END)
      OR NOT EXISTS (SELECT 1 FROM hr.expense_claim c
        WHERE c.company_id=NEW.company_id AND c.employee_id=NEW.employee_id
          AND c.id=NEW.claim_id AND c.version=NEW.claim_version
          AND c.current_revision=NEW.claim_revision)
      OR NOT EXISTS (SELECT 1 FROM hr.travel_request t
        WHERE t.company_id=NEW.company_id AND t.employee_id=NEW.employee_id
          AND t.id=NEW.travel_request_id AND t.version=NEW.travel_version
          AND t.current_revision=NEW.travel_revision)
      OR (NEW.event IN ('travel_amendment_review_required',
            'travel_cancelled_review_required') AND NOT NEW.review_required)
      OR (NEW.event='travel_amendment_approved' AND NEW.review_required) THEN
      RAISE EXCEPTION 'travel claim link event conflict' USING ERRCODE='P0409';
    END IF;
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_travel_expense_claim_link_event() FROM PUBLIC;
CREATE TRIGGER travel_expense_claim_link_event_guard
  BEFORE INSERT OR UPDATE OR DELETE ON hr.travel_expense_claim_link_event
  FOR EACH ROW EXECUTE FUNCTION hr.guard_travel_expense_claim_link_event();

CREATE FUNCTION hr.record_travel_expense_claim_link_created()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
BEGIN
  INSERT INTO hr.travel_expense_claim_link_event(
    company_id,employee_id,travel_request_id,claim_id,link_id,event,actor_id,
    operation_id,travel_version,travel_revision,claim_version,claim_revision)
  VALUES(NEW.company_id,NEW.employee_id,NEW.travel_request_id,NEW.claim_id,
    NEW.id,'linked',NEW.linked_by,NEW.operation_id,NEW.linked_travel_version,
    NEW.baseline_travel_revision,NEW.linked_claim_version,NEW.linked_claim_revision);
  RETURN NULL;
END
$$;
REVOKE ALL ON FUNCTION hr.record_travel_expense_claim_link_created() FROM PUBLIC;
CREATE TRIGGER travel_expense_claim_link_created_event
  AFTER INSERT ON hr.travel_expense_claim_link
  FOR EACH ROW EXECUTE FUNCTION hr.record_travel_expense_claim_link_created();

CREATE FUNCTION hr.record_expense_claim_link_event()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
DECLARE
  link_row hr.travel_expense_claim_link%ROWTYPE;
  claim_status text;
  claim_revision integer;
  travel_status text;
  travel_version integer;
  travel_revision integer;
  employee_branch uuid;
  link_event text;
BEGIN
  IF NEW.event NOT IN ('submitted','resubmitted','corrected','review_approved',
      'rejected','withdrawn') THEN
    RETURN NULL;
  END IF;
  SELECT l.* INTO link_row FROM hr.travel_expense_claim_link l
  WHERE l.company_id=NEW.company_id AND l.employee_id=NEW.employee_id
    AND l.claim_id=NEW.claim_id;
  IF NOT FOUND THEN RETURN NULL; END IF;
  SELECT c.status,c.current_revision INTO claim_status,claim_revision
  FROM hr.expense_claim c WHERE c.company_id=NEW.company_id
    AND c.employee_id=NEW.employee_id AND c.id=NEW.claim_id;
  IF NEW.event IN ('submitted','resubmitted','corrected') THEN
    -- Claim writes hold the claim row. Lock employee before trip to match the
    -- travel authorization lock order and keep transfer from racing revalidation.
    SELECT e.branch_id INTO employee_branch FROM hr.employee e
    WHERE e.company_id=link_row.company_id AND e.id=link_row.employee_id
      AND e.archived_at IS NULL
    FOR SHARE;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'linked employee unavailable' USING ERRCODE='P0409';
    END IF;
  END IF;
  SELECT t.status,t.version,t.current_revision INTO travel_status,travel_version,travel_revision
  FROM hr.travel_request t WHERE t.company_id=link_row.company_id
    AND t.employee_id=link_row.employee_id AND t.id=link_row.travel_request_id
  FOR SHARE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'linked travel request unavailable' USING ERRCODE='P0409';
  END IF;
  IF NEW.event IN ('submitted','resubmitted','corrected') AND (
      (NEW.event='corrected' AND claim_status<>'draft')
      OR (NEW.event IN ('submitted','resubmitted') AND claim_status<>'submitted')
      OR travel_status<>'approved'
      OR NOT hr.travel_scope_access(link_row.company_id,link_row.branch_id,'travel.manage')
      OR NOT hr.expense_claim_employee_access(
        link_row.company_id,link_row.employee_id,'expense.claim.submit')
      OR NOT hr.employee_has_access(link_row.company_id,link_row.employee_id,'employee.read_sensitive')
      OR (link_row.branch_id IS NOT NULL AND NOT hr.attendance_branch_is_active(
        link_row.company_id,link_row.branch_id))
      OR employee_branch IS DISTINCT FROM link_row.branch_id
      OR NOT EXISTS (SELECT 1 FROM hr.travel_request t WHERE t.company_id=link_row.company_id
        AND t.employee_id=link_row.employee_id AND t.id=link_row.travel_request_id
        AND t.branch_id IS NOT DISTINCT FROM link_row.branch_id)
    ) THEN
    RAISE EXCEPTION 'linked travel request is no longer eligible' USING ERRCODE='P0409';
  END IF;
  link_event:=CASE NEW.event
    WHEN 'submitted' THEN 'claim_submitted'
    WHEN 'resubmitted' THEN 'claim_resubmitted'
    WHEN 'corrected' THEN 'claim_corrected'
    WHEN 'review_approved' THEN 'claim_approved'
    WHEN 'rejected' THEN 'claim_rejected'
    WHEN 'withdrawn' THEN 'claim_withdrawn'
  END;
  INSERT INTO hr.travel_expense_claim_link_event(
    company_id,employee_id,travel_request_id,claim_id,link_id,event,actor_id,
    operation_id,travel_version,travel_revision,claim_version,claim_revision)
  VALUES(link_row.company_id,link_row.employee_id,link_row.travel_request_id,
    link_row.claim_id,link_row.id,link_event,NEW.actor_id,NEW.operation_id,
    travel_version,travel_revision,
    (SELECT c.version FROM hr.expense_claim c WHERE c.company_id=NEW.company_id
      AND c.employee_id=NEW.employee_id AND c.id=NEW.claim_id),claim_revision);
  RETURN NULL;
END
$$;
REVOKE ALL ON FUNCTION hr.record_expense_claim_link_event() FROM PUBLIC;
CREATE TRIGGER expense_claim_link_event_checkpoint
  AFTER INSERT ON hr.expense_claim_event
  FOR EACH ROW EXECUTE FUNCTION hr.record_expense_claim_link_event();

CREATE FUNCTION hr.record_travel_claim_link_event()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
DECLARE
  link_row hr.travel_expense_claim_link%ROWTYPE;
  claim_version integer;
  claim_revision integer;
  current_trip_status text;
  current_trip_branch uuid;
  current_employee_branch uuid;
  event_name text;
  review_required boolean;
BEGIN
  IF NEW.event NOT IN ('amendment_approved','request_cancelled') THEN
    RETURN NULL;
  END IF;
  FOR link_row IN SELECT l.* FROM hr.travel_expense_claim_link l
    WHERE l.company_id=NEW.company_id AND l.employee_id=NEW.employee_id
      AND l.travel_request_id=NEW.request_id
  LOOP
    SELECT c.version,c.current_revision INTO claim_version,claim_revision
    FROM hr.expense_claim c WHERE c.company_id=link_row.company_id
      AND c.employee_id=link_row.employee_id AND c.id=link_row.claim_id;
    SELECT t.status,t.branch_id INTO current_trip_status,current_trip_branch
    FROM hr.travel_request t WHERE t.company_id=link_row.company_id
      AND t.employee_id=link_row.employee_id AND t.id=link_row.travel_request_id;
    SELECT e.branch_id INTO current_employee_branch FROM hr.employee e
    WHERE e.company_id=link_row.company_id AND e.id=link_row.employee_id
      AND e.archived_at IS NULL;
    review_required:=NEW.event='request_cancelled'
      OR current_trip_status IS DISTINCT FROM 'approved'
      OR current_trip_branch IS DISTINCT FROM link_row.branch_id
      OR current_employee_branch IS DISTINCT FROM link_row.branch_id;
    event_name:=CASE
      WHEN NEW.event='request_cancelled' THEN 'travel_cancelled_review_required'
      WHEN review_required THEN 'travel_amendment_review_required'
      ELSE 'travel_amendment_approved'
    END;
    INSERT INTO hr.travel_expense_claim_link_event(
      company_id,employee_id,travel_request_id,claim_id,link_id,event,actor_id,
      operation_id,travel_version,travel_revision,claim_version,claim_revision,
      review_required)
    VALUES(link_row.company_id,link_row.employee_id,link_row.travel_request_id,
      link_row.claim_id,link_row.id,event_name,NEW.actor_id,NEW.operation_id,
      NEW.version,(SELECT t.current_revision FROM hr.travel_request t
        WHERE t.company_id=NEW.company_id AND t.employee_id=NEW.employee_id
          AND t.id=NEW.request_id),claim_version,claim_revision,review_required);
  END LOOP;
  RETURN NULL;
END
$$;
REVOKE ALL ON FUNCTION hr.record_travel_claim_link_event() FROM PUBLIC;
CREATE TRIGGER travel_link_event_checkpoint
  AFTER INSERT ON hr.travel_event
  FOR EACH ROW EXECUTE FUNCTION hr.record_travel_claim_link_event();

CREATE FUNCTION hr.reject_travel_expense_claim_link_mutation()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
BEGIN
  RAISE EXCEPTION 'travel claim link history is append only' USING ERRCODE='42501';
END
$$;
REVOKE ALL ON FUNCTION hr.reject_travel_expense_claim_link_mutation() FROM PUBLIC;
CREATE TRIGGER travel_expense_claim_link_immutable
  BEFORE UPDATE OR DELETE ON hr.travel_expense_claim_link
  FOR EACH ROW EXECUTE FUNCTION hr.reject_travel_expense_claim_link_mutation();
CREATE TRIGGER travel_expense_claim_link_event_immutable
  BEFORE UPDATE OR DELETE ON hr.travel_expense_claim_link_event
  FOR EACH ROW EXECUTE FUNCTION hr.reject_travel_expense_claim_link_mutation();

ALTER TABLE hr.travel_expense_claim_link ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.travel_expense_claim_link_event ENABLE ROW LEVEL SECURITY;
CREATE POLICY travel_expense_claim_link_read ON hr.travel_expense_claim_link FOR SELECT
  USING ((hr.travel_scope_access(company_id,branch_id,'travel.read')
      OR hr.travel_scope_access(company_id,branch_id,'travel.manage')
      OR hr.travel_scope_access(company_id,branch_id,'travel.review'))
    AND hr.expense_claim_employee_access(company_id,employee_id,'expense.claim.read')
    AND hr.employee_has_access(company_id,employee_id,'employee.read_sensitive'));
CREATE POLICY travel_expense_claim_link_insert ON hr.travel_expense_claim_link FOR INSERT
  WITH CHECK (linked_by=hr.actor_id()
    AND hr.travel_scope_access(company_id,branch_id,'travel.manage')
    AND hr.expense_claim_employee_access(company_id,employee_id,'expense.claim.submit')
    AND hr.employee_has_access(company_id,employee_id,'employee.read_sensitive'));
CREATE POLICY travel_expense_claim_link_event_read ON hr.travel_expense_claim_link_event FOR SELECT
  USING (EXISTS (SELECT 1 FROM hr.travel_expense_claim_link l
    WHERE l.company_id=travel_expense_claim_link_event.company_id
      AND l.employee_id=travel_expense_claim_link_event.employee_id
      AND l.travel_request_id=travel_expense_claim_link_event.travel_request_id
      AND l.claim_id=travel_expense_claim_link_event.claim_id
      AND l.id=travel_expense_claim_link_event.link_id));
CREATE POLICY travel_expense_claim_link_event_insert ON hr.travel_expense_claim_link_event FOR INSERT
  WITH CHECK (actor_id=hr.actor_id() AND EXISTS (
    SELECT 1 FROM hr.travel_expense_claim_link l
    WHERE l.company_id=travel_expense_claim_link_event.company_id
      AND l.employee_id=travel_expense_claim_link_event.employee_id
      AND l.travel_request_id=travel_expense_claim_link_event.travel_request_id
      AND l.claim_id=travel_expense_claim_link_event.claim_id
      AND l.id=travel_expense_claim_link_event.link_id));

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='hrpro_api') THEN
    EXECUTE 'GRANT SELECT,INSERT ON hr.travel_expense_claim_link TO hrpro_api';
    EXECUTE 'GRANT SELECT ON hr.travel_expense_claim_link_event TO hrpro_api';
    EXECUTE 'GRANT EXECUTE ON FUNCTION hr.travel_expense_claim_links_for_employee(uuid,uuid), hr.travel_expense_claim_link_context(uuid,uuid,uuid), hr.lock_travel_expense_claim_link_context(uuid,uuid,uuid) TO hrpro_api';
    EXECUTE 'REVOKE UPDATE,DELETE ON hr.travel_expense_claim_link,hr.travel_expense_claim_link_event FROM hrpro_api';
  END IF;
END
$$;
