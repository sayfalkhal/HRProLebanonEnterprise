-- F25 requester/peer-consent and ordered schedule approval workflow.
CREATE TABLE hr.employee_shift_request (
  company_id uuid NOT NULL REFERENCES hr.company(id),
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  requester_employee_id uuid NOT NULL,
  requester_employee_no text NOT NULL,
  requester_branch_id uuid,
  requester_employee_version integer NOT NULL CHECK (requester_employee_version>0),
  peer_employee_id uuid,
  peer_employee_no text,
  peer_branch_id uuid,
  peer_employee_version integer,
  kind text NOT NULL CHECK (kind IN ('self_change','swap')),
  effective_on date NOT NULL,
  proposed_change_ciphertext bytea,
  proposed_reason text CHECK (proposed_reason IS NULL OR
    length(btrim(proposed_reason)) BETWEEN 1 AND 500),
  status text NOT NULL CHECK (status IN
    ('pending','peer_accepted','review','approved','rejected','withdrawn')),
  version integer NOT NULL CHECK (version>0),
  peer_decision text CHECK (peer_decision IN ('accepted','rejected')),
  peer_reason text CHECK (peer_reason IS NULL OR
    (length(btrim(peer_reason)) BETWEEN 1 AND 500)),
  peer_responded_by uuid REFERENCES hr.app_user(id),
  peer_responded_at timestamptz,
  withdrawn_by uuid REFERENCES hr.app_user(id),
  withdrawn_at timestamptz,
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,id),
  FOREIGN KEY(company_id,requester_employee_id)
    REFERENCES hr.employee(company_id,id),
  FOREIGN KEY(company_id,peer_employee_id)
    REFERENCES hr.employee(company_id,id),
  FOREIGN KEY(company_id,requester_branch_id)
    REFERENCES hr.branch(company_id,id),
  FOREIGN KEY(company_id,peer_branch_id)
    REFERENCES hr.branch(company_id,id),
  CHECK ((kind='self_change' AND peer_employee_id IS NULL
      AND peer_employee_no IS NULL AND peer_branch_id IS NULL
      AND peer_employee_version IS NULL AND proposed_change_ciphertext IS NOT NULL
      AND proposed_reason IS NOT NULL
      AND octet_length(proposed_change_ciphertext) BETWEEN 30 AND 8192)
    OR (kind='swap' AND peer_employee_id IS NOT NULL
      AND peer_employee_id<>requester_employee_id AND peer_employee_no IS NOT NULL
      AND peer_employee_version IS NOT NULL AND proposed_change_ciphertext IS NULL
      AND proposed_reason IS NULL)),
  CHECK ((peer_decision IS NULL AND peer_reason IS NULL
      AND peer_responded_by IS NULL AND peer_responded_at IS NULL)
    OR (kind='swap' AND peer_decision='accepted' AND peer_reason IS NULL
      AND peer_responded_by IS NOT NULL AND peer_responded_at IS NOT NULL
      AND status IN ('peer_accepted','review','approved','rejected'))
    OR (kind='swap' AND peer_decision='rejected' AND peer_reason IS NOT NULL
      AND peer_responded_by IS NOT NULL AND peer_responded_at IS NOT NULL
      AND status='rejected')),
  CHECK ((withdrawn_by IS NULL AND withdrawn_at IS NULL)
    OR (withdrawn_by IS NOT NULL AND withdrawn_at IS NOT NULL AND status='withdrawn')),
  CHECK ((kind='self_change' AND peer_decision IS NULL)
    OR kind='swap')
);
CREATE INDEX employee_shift_request_requester_idx
  ON hr.employee_shift_request(company_id,requester_employee_id,created_at DESC,id);
CREATE INDEX employee_shift_request_peer_idx
  ON hr.employee_shift_request(company_id,peer_employee_id,status,created_at DESC,id)
  WHERE kind='swap';
CREATE UNIQUE INDEX employee_shift_request_active_self_unique
  ON hr.employee_shift_request(company_id,requester_employee_id,effective_on)
  WHERE kind='self_change' AND status IN ('pending','peer_accepted','review');
CREATE UNIQUE INDEX employee_shift_request_active_swap_unique
  ON hr.employee_shift_request(company_id,
    LEAST(requester_employee_id,peer_employee_id),
    GREATEST(requester_employee_id,peer_employee_id),effective_on)
  WHERE kind='swap' AND status IN ('pending','peer_accepted','review');

ALTER TABLE hr.employee_shift_request
  ADD COLUMN policy_snapshot jsonb NOT NULL DEFAULT '[]'::jsonb
    CHECK (jsonb_typeof(policy_snapshot)='array'),
  ADD COLUMN approval_policy_complete boolean NOT NULL DEFAULT false,
  ADD COLUMN approval_step integer NOT NULL DEFAULT 0 CHECK (approval_step>=0);

CREATE TABLE hr.employee_shift_approval_policy (
  company_id uuid NOT NULL REFERENCES hr.company(id),
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  branch_id uuid,
  version integer NOT NULL CHECK (version>0),
  active boolean NOT NULL DEFAULT true,
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  updated_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,id),
  FOREIGN KEY(company_id,branch_id) REFERENCES hr.branch(company_id,id)
);
CREATE UNIQUE INDEX employee_shift_policy_company_unique
  ON hr.employee_shift_approval_policy(company_id) WHERE branch_id IS NULL;
CREATE UNIQUE INDEX employee_shift_policy_branch_unique
  ON hr.employee_shift_approval_policy(company_id,branch_id) WHERE branch_id IS NOT NULL;

CREATE TABLE hr.employee_shift_approval_policy_stage (
  company_id uuid NOT NULL,
  policy_id uuid NOT NULL,
  step integer NOT NULL CHECK (step BETWEEN 1 AND 32),
  reviewer_user_id uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,policy_id,step),
  UNIQUE(company_id,policy_id,reviewer_user_id),
  FOREIGN KEY(company_id,policy_id)
    REFERENCES hr.employee_shift_approval_policy(company_id,id) ON DELETE CASCADE,
  FOREIGN KEY(company_id,reviewer_user_id)
    REFERENCES hr.membership(company_id,user_id)
);

CREATE TABLE hr.employee_shift_approval_decision (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  company_id uuid NOT NULL,
  request_id uuid NOT NULL,
  branch_order integer NOT NULL CHECK (branch_order BETWEEN 1 AND 2),
  branch_id uuid,
  policy_id uuid NOT NULL,
  policy_version integer NOT NULL CHECK (policy_version>0),
  step integer NOT NULL CHECK (step BETWEEN 1 AND 32),
  reviewer_user_id uuid NOT NULL REFERENCES hr.app_user(id),
  actor_id uuid REFERENCES hr.app_user(id),
  operation_id uuid,
  decision text CHECK (decision IN ('approved','rejected')),
  reason text CHECK (reason IS NULL OR length(btrim(reason)) BETWEEN 1 AND 500),
  decided_at timestamptz,
  FOREIGN KEY(company_id,request_id)
    REFERENCES hr.employee_shift_request(company_id,id),
  FOREIGN KEY(company_id,policy_id)
    REFERENCES hr.employee_shift_approval_policy(company_id,id),
  FOREIGN KEY(company_id,branch_id)
    REFERENCES hr.branch(company_id,id),
  UNIQUE(company_id,request_id,branch_order,step),
  CHECK ((decision IS NULL AND actor_id IS NULL AND operation_id IS NULL
      AND decided_at IS NULL AND reason IS NULL)
    OR (decision IS NOT NULL AND actor_id IS NOT NULL
      AND operation_id IS NOT NULL AND decided_at IS NOT NULL
      AND (decision<>'rejected' OR reason IS NOT NULL)))
);
CREATE INDEX employee_shift_approval_queue_idx
  ON hr.employee_shift_approval_decision(company_id,reviewer_user_id,request_id)
  WHERE decision IS NULL;

CREATE FUNCTION hr.snapshot_employee_shift_approval_policy()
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
    WHERE p.company_id=NEW.company_id AND p.branch_id IS NOT DISTINCT FROM v_branch;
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
REVOKE ALL ON FUNCTION hr.snapshot_employee_shift_approval_policy() FROM PUBLIC;
CREATE TRIGGER employee_shift_request_policy_snapshot
  BEFORE INSERT ON hr.employee_shift_request
  FOR EACH ROW EXECUTE FUNCTION hr.snapshot_employee_shift_approval_policy();

CREATE FUNCTION hr.create_employee_shift_approval_steps()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE branch_snapshot jsonb; reviewer jsonb; v_order integer:=0;
BEGIN
  FOR branch_snapshot IN SELECT value FROM jsonb_array_elements(NEW.policy_snapshot)
  LOOP
    v_order:=v_order+1;
    IF branch_snapshot->>'policy_id' IS NULL THEN CONTINUE; END IF;
    FOR reviewer IN SELECT value FROM jsonb_array_elements(branch_snapshot->'steps')
    LOOP
      INSERT INTO hr.employee_shift_approval_decision(company_id,request_id,
        branch_order,branch_id,policy_id,policy_version,step,reviewer_user_id)
      VALUES(NEW.company_id,NEW.id,v_order,
        nullif(branch_snapshot->>'branch_id','')::uuid,
        (branch_snapshot->>'policy_id')::uuid,
        (branch_snapshot->>'policy_version')::integer,
        (reviewer->>'step')::integer,
        (reviewer->>'reviewer_user_id')::uuid);
    END LOOP;
  END LOOP;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.create_employee_shift_approval_steps() FROM PUBLIC;
CREATE TRIGGER employee_shift_request_policy_steps
  AFTER INSERT ON hr.employee_shift_request
  FOR EACH ROW EXECUTE FUNCTION hr.create_employee_shift_approval_steps();

CREATE TABLE hr.employee_shift_approval_policy_event (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  company_id uuid NOT NULL,
  policy_id uuid NOT NULL,
  actor_id uuid NOT NULL REFERENCES hr.app_user(id),
  operation_id uuid NOT NULL,
  version integer NOT NULL,
  action text NOT NULL CHECK (action IN ('created','updated')),
  details jsonb NOT NULL CHECK (jsonb_typeof(details)='object'),
  recorded_at timestamptz NOT NULL DEFAULT now(),
  FOREIGN KEY(company_id,policy_id)
    REFERENCES hr.employee_shift_approval_policy(company_id,id),
  UNIQUE(company_id,policy_id,version)
);

CREATE FUNCTION hr.employee_shift_user_has_scope_permission(
  p_company uuid,p_user uuid,p_branch uuid,p_permission text
) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
  SELECT EXISTS (SELECT 1 FROM hr.app_user u
      JOIN hr.membership m ON m.user_id=u.id AND m.company_id=p_company
      WHERE u.id=p_user AND u.disabled_at IS NULL)
    AND EXISTS (SELECT 1 FROM hr.company c
      WHERE c.id=p_company AND c.archived_at IS NULL)
    AND CASE WHEN p_branch IS NULL THEN EXISTS (
      SELECT 1 FROM hr.permission_grant g
      WHERE g.company_id=p_company AND g.user_id=p_user
        AND g.permission=p_permission
      UNION ALL
      SELECT 1 FROM hr.user_company_role r
      JOIN hr.role_permission rp USING(company_id,role_code)
      WHERE r.company_id=p_company AND r.user_id=p_user
        AND rp.permission=p_permission)
    ELSE EXISTS (SELECT 1 FROM hr.branch b
        WHERE b.company_id=p_company AND b.id=p_branch AND b.archived_at IS NULL)
      AND (EXISTS (SELECT 1 FROM hr.permission_grant g
          WHERE g.company_id=p_company AND g.user_id=p_user
            AND g.permission=p_permission)
        OR EXISTS (SELECT 1 FROM hr.user_company_role r
          JOIN hr.role_permission rp USING(company_id,role_code)
          WHERE r.company_id=p_company AND r.user_id=p_user
            AND rp.permission=p_permission)
        OR EXISTS (SELECT 1 FROM hr.user_branch_role r
          JOIN hr.role_permission rp USING(company_id,role_code)
          WHERE r.company_id=p_company AND r.branch_id=p_branch
            AND r.user_id=p_user AND rp.permission=p_permission))
    END
$$;
REVOKE ALL ON FUNCTION hr.employee_shift_user_has_scope_permission(uuid,uuid,uuid,text)
  FROM PUBLIC;

CREATE FUNCTION hr.guard_employee_shift_approval_policy_stage()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE v_branch uuid;
BEGIN
  SELECT branch_id INTO v_branch FROM hr.employee_shift_approval_policy
    WHERE company_id=NEW.company_id AND id=NEW.policy_id AND active;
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
CREATE TRIGGER employee_shift_approval_policy_stage_guard
  BEFORE INSERT OR UPDATE ON hr.employee_shift_approval_policy_stage
  FOR EACH ROW EXECUTE FUNCTION hr.guard_employee_shift_approval_policy_stage();

CREATE TABLE hr.employee_shift_request_event (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  company_id uuid NOT NULL,
  request_id uuid NOT NULL,
  actor_id uuid NOT NULL REFERENCES hr.app_user(id),
  operation_id uuid NOT NULL,
  action text NOT NULL CHECK (action IN
    ('created','peer_accepted','peer_rejected','withdrawn',
      'approval_accepted','approval_rejected','approved')),
  version integer NOT NULL CHECK (version>0),
  recorded_at timestamptz NOT NULL DEFAULT now(),
  details jsonb NOT NULL DEFAULT '{}'::jsonb
    CHECK (jsonb_typeof(details)='object'),
  FOREIGN KEY(company_id,request_id)
    REFERENCES hr.employee_shift_request(company_id,id),
  UNIQUE(company_id,request_id,version)
);
CREATE INDEX employee_shift_request_event_timeline
  ON hr.employee_shift_request_event(company_id,request_id,version);
REVOKE ALL ON hr.employee_shift_request,hr.employee_shift_request_event FROM PUBLIC;

-- A binding grants only the self-service operation-receipt capability used by
-- F25. No manager permissions are inherited by the employee identity.
CREATE OR REPLACE FUNCTION hr.can_access(p_company_id uuid,p_permission text)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
  SELECT EXISTS (SELECT 1 FROM hr.company c
      WHERE c.id=p_company_id AND c.archived_at IS NULL)
    AND (hr.assigned_permission(p_company_id,p_permission)
      OR (p_permission='employee.self.shift_request'
        AND hr.employee_identity_subject(p_company_id) IS NOT NULL))
$$;
REVOKE ALL ON FUNCTION hr.can_access(uuid,text) FROM PUBLIC;

CREATE FUNCTION hr.employee_shift_request_employee(
  p_company uuid,p_employee uuid
) RETURNS TABLE(employee_no text,branch_id uuid,version integer,status text,
  hire_date date,archived_at timestamptz)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
  SELECT e.employee_no,e.branch_id,e.version,e.status,e.hire_date,e.archived_at
  FROM hr.employee e
  WHERE hr.employee_identity_subject(p_company) IS NOT NULL
    AND e.company_id=p_company AND e.id=p_employee
$$;
REVOKE ALL ON FUNCTION hr.employee_shift_request_employee(uuid,uuid) FROM PUBLIC;

CREATE FUNCTION hr.lock_employee_shift_request_employees(
  p_company uuid,p_employees uuid[]
) RETURNS TABLE(employee_id uuid,employee_no text,branch_id uuid,version integer,
  status text,hire_date date,archived_at timestamptz)
LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
BEGIN
  IF hr.employee_identity_subject(p_company) IS NULL OR p_employees IS NULL
      OR cardinality(p_employees) NOT BETWEEN 1 AND 2
      OR cardinality(p_employees)<>(SELECT count(DISTINCT id)
        FROM unnest(p_employees) AS requested(id)) THEN
    RETURN;
  END IF;
  RETURN QUERY SELECT e.id,e.employee_no,e.branch_id,e.version,e.status,
      e.hire_date,e.archived_at
    FROM hr.employee e
    WHERE e.company_id=p_company AND e.id=ANY(p_employees)
    ORDER BY e.id FOR UPDATE;
END
$$;
REVOKE ALL ON FUNCTION hr.lock_employee_shift_request_employees(uuid,uuid[])
  FROM PUBLIC;

CREATE FUNCTION hr.employee_shift_schedule_history_for_request(
  p_company uuid,p_employee uuid,p_date date
) RETURNS TABLE(effective_on date,payload_ciphertext bytea,override_kind text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
  SELECT chosen.effective_from,chosen.payload_ciphertext,chosen.override_kind
  FROM (
    SELECT DISTINCT ON ((s.override_kind IS NOT NULL))
      s.effective_from,s.payload_ciphertext,s.override_kind
    FROM hr.employee_work_schedule_change s
    JOIN hr.employee e ON e.company_id=s.company_id AND e.id=s.employee_id
    WHERE hr.employee_identity_subject(p_company) IS NOT NULL
      AND e.company_id=p_company AND e.id=p_employee
      AND e.status='active' AND e.archived_at IS NULL
      AND ((s.override_kind IS NULL AND s.effective_from<=p_date)
        OR (s.override_kind IS NOT NULL AND s.effective_from=p_date))
    ORDER BY (s.override_kind IS NOT NULL),s.effective_from DESC,
      s.created_at DESC,s.id DESC
  ) chosen
$$;
REVOKE ALL ON FUNCTION hr.employee_shift_schedule_history_for_request(uuid,uuid,date)
  FROM PUBLIC;

CREATE FUNCTION hr.employee_shift_request_date_open(
  p_company uuid,p_date date,p_overnight boolean
) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
  SELECT hr.employee_identity_subject(p_company) IS NOT NULL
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

ALTER TABLE hr.employee_shift_request ENABLE ROW LEVEL SECURITY;
CREATE POLICY employee_shift_request_read ON hr.employee_shift_request
  FOR SELECT USING (
    requester_employee_id=hr.employee_identity_subject(company_id)
    OR peer_employee_id=hr.employee_identity_subject(company_id));
CREATE POLICY employee_shift_request_create ON hr.employee_shift_request
  FOR INSERT WITH CHECK (
    requester_employee_id=hr.employee_identity_subject(company_id)
    AND created_by=hr.actor_id() AND status='pending' AND version=1);
CREATE POLICY employee_shift_request_peer_edit ON hr.employee_shift_request
  FOR UPDATE USING (
    peer_employee_id=hr.employee_identity_subject(company_id)
    AND kind='swap' AND status='pending')
  WITH CHECK (peer_employee_id=hr.employee_identity_subject(company_id)
    OR requester_employee_id=hr.employee_identity_subject(company_id));
CREATE POLICY employee_shift_request_requester_withdraw
  ON hr.employee_shift_request FOR UPDATE USING (
    requester_employee_id=hr.employee_identity_subject(company_id)
    AND status='pending')
  WITH CHECK (requester_employee_id=hr.employee_identity_subject(company_id));
CREATE POLICY employee_shift_request_approval_transition
  ON hr.employee_shift_request FOR UPDATE
  USING (status IN ('pending','peer_accepted','review') AND (
    (requester_branch_id IS NULL AND hr.can_access(company_id,'employee.manage')
      AND hr.can_access(company_id,'employee.read_sensitive'))
    OR (requester_branch_id IS NOT NULL
      AND hr.can_access_branch(company_id,requester_branch_id,'employee.manage')
      AND hr.can_access_branch(company_id,requester_branch_id,'employee.read_sensitive'))
    OR (peer_branch_id IS NULL AND hr.can_access(company_id,'employee.manage')
      AND hr.can_access(company_id,'employee.read_sensitive'))
    OR (peer_branch_id IS NOT NULL
      AND hr.can_access_branch(company_id,peer_branch_id,'employee.manage')
      AND hr.can_access_branch(company_id,peer_branch_id,'employee.read_sensitive'))))
  WITH CHECK (status IN ('review','approved','rejected') AND EXISTS (
    SELECT 1 FROM hr.employee_shift_approval_decision d
    WHERE d.company_id=employee_shift_request.company_id
      AND d.request_id=employee_shift_request.id
      AND d.actor_id=hr.actor_id() AND d.decision IS NOT NULL));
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
  );

ALTER TABLE hr.employee_shift_approval_policy ENABLE ROW LEVEL SECURITY;
CREATE POLICY employee_shift_approval_policy_read
  ON hr.employee_shift_approval_policy FOR SELECT USING (
    (branch_id IS NULL AND hr.can_access(company_id,'employee.manage')
      AND hr.can_access(company_id,'employee.read_sensitive'))
    OR (branch_id IS NOT NULL
      AND hr.can_access_branch(company_id,branch_id,'employee.manage')
      AND hr.can_access_branch(company_id,branch_id,'employee.read_sensitive')));
CREATE POLICY employee_shift_approval_policy_write
  ON hr.employee_shift_approval_policy FOR ALL USING (
    (branch_id IS NULL AND hr.can_access(company_id,'employee.manage')
      AND hr.can_access(company_id,'employee.read_sensitive'))
    OR (branch_id IS NOT NULL
      AND hr.can_access_branch(company_id,branch_id,'employee.manage')
      AND hr.can_access_branch(company_id,branch_id,'employee.read_sensitive')))
  WITH CHECK (
    updated_by=hr.actor_id() AND
    ((branch_id IS NULL AND hr.can_access(company_id,'employee.manage')
      AND hr.can_access(company_id,'employee.read_sensitive'))
    OR (branch_id IS NOT NULL
      AND hr.can_access_branch(company_id,branch_id,'employee.manage')
      AND hr.can_access_branch(company_id,branch_id,'employee.read_sensitive'))));

ALTER TABLE hr.employee_shift_approval_policy_stage ENABLE ROW LEVEL SECURITY;
CREATE POLICY employee_shift_approval_stage_access
  ON hr.employee_shift_approval_policy_stage FOR ALL USING (EXISTS (
    SELECT 1 FROM hr.employee_shift_approval_policy p
    WHERE p.company_id=employee_shift_approval_policy_stage.company_id
      AND p.id=employee_shift_approval_policy_stage.policy_id
      AND ((p.branch_id IS NULL AND hr.can_access(p.company_id,'employee.manage')
        AND hr.can_access(p.company_id,'employee.read_sensitive'))
        OR (p.branch_id IS NOT NULL
          AND hr.can_access_branch(p.company_id,p.branch_id,'employee.manage')
          AND hr.can_access_branch(p.company_id,p.branch_id,'employee.read_sensitive')))))
  WITH CHECK (EXISTS (
    SELECT 1 FROM hr.employee_shift_approval_policy p
    WHERE p.company_id=employee_shift_approval_policy_stage.company_id
      AND p.id=employee_shift_approval_policy_stage.policy_id
      AND ((p.branch_id IS NULL AND hr.can_access(p.company_id,'employee.manage')
        AND hr.can_access(p.company_id,'employee.read_sensitive'))
        OR (p.branch_id IS NOT NULL
          AND hr.can_access_branch(p.company_id,p.branch_id,'employee.manage')
          AND hr.can_access_branch(p.company_id,p.branch_id,'employee.read_sensitive')))));

ALTER TABLE hr.employee_shift_approval_decision ENABLE ROW LEVEL SECURITY;
CREATE POLICY employee_shift_approval_decision_read
  ON hr.employee_shift_approval_decision FOR SELECT USING (
    reviewer_user_id=hr.actor_id() AND ((branch_id IS NULL
      AND hr.can_access(company_id,'employee.manage')
      AND hr.can_access(company_id,'employee.read_sensitive'))
    OR (branch_id IS NOT NULL
      AND hr.can_access_branch(company_id,branch_id,'employee.manage')
      AND hr.can_access_branch(company_id,branch_id,'employee.read_sensitive'))));
CREATE POLICY employee_shift_approval_decision_write
  ON hr.employee_shift_approval_decision FOR UPDATE
  USING (reviewer_user_id=hr.actor_id() AND decision IS NULL AND ((branch_id IS NULL
      AND hr.can_access(company_id,'employee.manage')
      AND hr.can_access(company_id,'employee.read_sensitive'))
    OR (branch_id IS NOT NULL
      AND hr.can_access_branch(company_id,branch_id,'employee.manage')
      AND hr.can_access_branch(company_id,branch_id,'employee.read_sensitive')))
  WITH CHECK (reviewer_user_id=hr.actor_id() AND actor_id=hr.actor_id()
    AND decision IS NOT NULL AND operation_id IS NOT NULL AND decided_at IS NOT NULL
    AND ((branch_id IS NULL
      AND hr.can_access(company_id,'employee.manage')
      AND hr.can_access(company_id,'employee.read_sensitive'))
    OR (branch_id IS NOT NULL
      AND hr.can_access_branch(company_id,branch_id,'employee.manage')
      AND hr.can_access_branch(company_id,branch_id,'employee.read_sensitive'))));

ALTER TABLE hr.employee_shift_approval_policy_event ENABLE ROW LEVEL SECURITY;
CREATE POLICY employee_shift_approval_policy_event_read
  ON hr.employee_shift_approval_policy_event FOR SELECT USING (EXISTS (
    SELECT 1 FROM hr.employee_shift_approval_policy p
    WHERE p.company_id=employee_shift_approval_policy_event.company_id
      AND p.id=employee_shift_approval_policy_event.policy_id
      AND ((p.branch_id IS NULL AND hr.can_access(p.company_id,'employee.manage'))
        OR (p.branch_id IS NOT NULL
          AND hr.can_access_branch(p.company_id,p.branch_id,'employee.manage')))));
CREATE POLICY employee_shift_approval_policy_event_insert
  ON hr.employee_shift_approval_policy_event FOR INSERT WITH CHECK (
    actor_id=hr.actor_id() AND operation_id IS NOT NULL AND EXISTS (
      SELECT 1 FROM hr.employee_shift_approval_policy p
      WHERE p.company_id=employee_shift_approval_policy_event.company_id
        AND p.id=employee_shift_approval_policy_event.policy_id
        AND ((p.branch_id IS NULL AND hr.can_access(p.company_id,'employee.manage')
          AND hr.can_access(p.company_id,'employee.read_sensitive'))
          OR (p.branch_id IS NOT NULL
            AND hr.can_access_branch(p.company_id,p.branch_id,'employee.manage')
            AND hr.can_access_branch(p.company_id,p.branch_id,'employee.read_sensitive')))));

CREATE FUNCTION hr.guard_employee_shift_approval_decision()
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
      OR v_request.requester_employee_id=hr.employee_identity_subject(NEW.company_id)
      OR v_request.peer_employee_id=hr.employee_identity_subject(NEW.company_id)
      OR NOT EXISTS (SELECT 1 FROM hr.employee_shift_approval_policy p
        WHERE p.company_id=NEW.company_id AND p.id=NEW.policy_id
          AND p.version=NEW.policy_version AND p.active
          AND p.branch_id IS NOT DISTINCT FROM NEW.branch_id)
      OR EXISTS (SELECT 1 FROM hr.employee_shift_approval_decision earlier
        WHERE earlier.company_id=NEW.company_id AND earlier.request_id=NEW.request_id
          AND (earlier.branch_order<NEW.branch_order
            OR (earlier.branch_order=NEW.branch_order AND earlier.step<NEW.step))
          AND earlier.decision IS DISTINCT FROM 'approved') THEN
    RAISE EXCEPTION 'shift approval stage unavailable' USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_employee_shift_approval_decision() FROM PUBLIC;
CREATE TRIGGER employee_shift_approval_decision_guard
  BEFORE UPDATE ON hr.employee_shift_approval_decision
  FOR EACH ROW EXECUTE FUNCTION hr.guard_employee_shift_approval_decision();

ALTER TABLE hr.employee_shift_request_event ENABLE ROW LEVEL SECURITY;
CREATE POLICY employee_shift_request_event_read
  ON hr.employee_shift_request_event FOR SELECT USING (EXISTS (
    SELECT 1 FROM hr.employee_shift_request r
    WHERE r.company_id=employee_shift_request_event.company_id
      AND r.id=employee_shift_request_event.request_id
      AND (r.requester_employee_id=hr.employee_identity_subject(r.company_id)
        OR r.peer_employee_id=hr.employee_identity_subject(r.company_id)
        OR (r.requester_branch_id IS NULL
          AND hr.can_access(r.company_id,'employee.manage')
          AND hr.can_access(r.company_id,'employee.read_sensitive'))
        OR (r.requester_branch_id IS NOT NULL
          AND hr.can_access_branch(r.company_id,r.requester_branch_id,'employee.manage')
          AND hr.can_access_branch(r.company_id,r.requester_branch_id,'employee.read_sensitive'))
        OR (r.peer_branch_id IS NOT NULL
          AND hr.can_access_branch(r.company_id,r.peer_branch_id,'employee.manage')
          AND hr.can_access_branch(r.company_id,r.peer_branch_id,'employee.read_sensitive')))));

CREATE FUNCTION hr.guard_employee_shift_request()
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
      AND NEW.requester_employee_id IS DISTINCT FROM
        hr.employee_identity_subject(NEW.company_id)
      AND NEW.peer_employee_id IS DISTINCT FROM
        hr.employee_identity_subject(NEW.company_id)
      AND EXISTS (SELECT 1 FROM hr.employee_shift_approval_decision d
        WHERE d.company_id=NEW.company_id AND d.request_id=NEW.id
          AND d.actor_id=hr.actor_id() AND d.reviewer_user_id=hr.actor_id()
          AND d.decision IS NOT NULL AND d.operation_id=
            nullif(current_setting('hr.operation_id',true),'')::uuid)
      AND (NEW.status<>'approved' OR NOT EXISTS (
        SELECT 1 FROM hr.employee_shift_approval_decision d
        WHERE d.company_id=NEW.company_id AND d.request_id=NEW.id
          AND d.decision IS DISTINCT FROM 'approved'))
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
REVOKE ALL ON FUNCTION hr.guard_employee_shift_request() FROM PUBLIC;
CREATE TRIGGER employee_shift_request_guard
  BEFORE INSERT OR UPDATE ON hr.employee_shift_request
  FOR EACH ROW EXECUTE FUNCTION hr.guard_employee_shift_request();

CREATE FUNCTION hr.record_employee_shift_request_event()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE v_actor uuid; v_action text; v_operation uuid; v_reason text;
BEGIN
  IF TG_OP='INSERT' THEN
    v_actor:=NEW.created_by; v_action:='created';
  ELSIF NEW.status='peer_accepted' THEN
    v_actor:=NEW.peer_responded_by; v_action:='peer_accepted';
  ELSIF NEW.status='rejected' THEN
    IF NEW.peer_decision='rejected' THEN
      v_actor:=NEW.peer_responded_by; v_action:='peer_rejected';
      v_reason:=NEW.peer_reason;
    ELSE
      SELECT d.actor_id,d.reason INTO v_actor,v_reason
        FROM hr.employee_shift_approval_decision d
        WHERE d.company_id=NEW.company_id AND d.request_id=NEW.id
          AND d.decision='rejected' ORDER BY d.id DESC LIMIT 1;
      v_action:='approval_rejected';
    END IF;
  ELSIF NEW.status IN ('review','approved') THEN
    SELECT d.actor_id,d.reason,d.decision INTO v_actor,v_reason,v_action
      FROM hr.employee_shift_approval_decision d
      WHERE d.company_id=NEW.company_id AND d.request_id=NEW.id
        AND d.actor_id=hr.actor_id() ORDER BY d.id DESC LIMIT 1;
    IF NEW.status='approved' THEN v_action:='approved';
    ELSE v_action:='approval_accepted'; END IF;
  ELSE
    v_actor:=NEW.withdrawn_by; v_action:='withdrawn';
  END IF;
  v_operation:=nullif(current_setting('hr.operation_id',true),'')::uuid;
  IF v_operation IS NULL THEN
    RAISE EXCEPTION 'shift request operation required' USING ERRCODE='42501';
  END IF;
  INSERT INTO hr.employee_shift_request_event(
    company_id,request_id,actor_id,operation_id,action,version,details)
  VALUES(NEW.company_id,NEW.id,v_actor,v_operation,v_action,NEW.version,
    jsonb_build_object('kind',NEW.kind,'effective_on',NEW.effective_on,
      'reason',coalesce(v_reason,NEW.proposed_reason,NEW.peer_reason)));
  INSERT INTO hr.audit_event(company_id,user_id,action,resource_id,details)
  VALUES(NEW.company_id,v_actor,'employee.shift_request.'||v_action,NEW.id,
    jsonb_build_object('request_id',NEW.id,'kind',NEW.kind,
      'effective_on',NEW.effective_on,'version',NEW.version,
      'reason',coalesce(v_reason,NEW.proposed_reason,NEW.peer_reason)));
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.record_employee_shift_request_event() FROM PUBLIC;
CREATE TRIGGER employee_shift_request_audit
  AFTER INSERT OR UPDATE OF status ON hr.employee_shift_request
  FOR EACH ROW EXECUTE FUNCTION hr.record_employee_shift_request_event();

DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='hrpro_api') THEN
    EXECUTE 'GRANT SELECT,INSERT ON hr.employee_shift_request TO hrpro_api';
    EXECUTE 'GRANT UPDATE(status,version,peer_decision,peer_reason,peer_responded_by,peer_responded_at,withdrawn_by,withdrawn_at,updated_at) ON hr.employee_shift_request TO hrpro_api';
    EXECUTE 'REVOKE DELETE ON hr.employee_shift_request FROM hrpro_api';
    EXECUTE 'REVOKE INSERT,UPDATE,DELETE ON hr.employee_shift_request_event FROM hrpro_api';
    EXECUTE 'GRANT SELECT ON hr.employee_shift_request_event TO hrpro_api';
    EXECUTE 'GRANT SELECT,INSERT,UPDATE ON hr.employee_shift_approval_policy TO hrpro_api';
    EXECUTE 'GRANT SELECT,INSERT,UPDATE,DELETE ON hr.employee_shift_approval_policy_stage TO hrpro_api';
    EXECUTE 'GRANT SELECT,UPDATE ON hr.employee_shift_approval_decision TO hrpro_api';
    EXECUTE 'GRANT SELECT,INSERT ON hr.employee_shift_approval_policy_event TO hrpro_api';
    EXECUTE 'GRANT UPDATE(approval_step,status,version,updated_at) ON hr.employee_shift_request TO hrpro_api';
    EXECUTE 'GRANT EXECUTE ON FUNCTION hr.employee_shift_request_employee(uuid,uuid),hr.lock_employee_shift_request_employees(uuid,uuid[]),hr.employee_shift_schedule_history_for_request(uuid,uuid,date),hr.employee_shift_request_date_open(uuid,date,boolean),hr.employee_shift_user_has_scope_permission(uuid,uuid,uuid,text) TO hrpro_api';
  END IF;
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='hr_dev_api') THEN
    EXECUTE 'GRANT SELECT,INSERT ON hr.employee_shift_request TO hr_dev_api';
    EXECUTE 'GRANT UPDATE(status,version,peer_decision,peer_reason,peer_responded_by,peer_responded_at,withdrawn_by,withdrawn_at,updated_at) ON hr.employee_shift_request TO hr_dev_api';
    EXECUTE 'REVOKE DELETE ON hr.employee_shift_request FROM hr_dev_api';
    EXECUTE 'REVOKE INSERT,UPDATE,DELETE ON hr.employee_shift_request_event FROM hr_dev_api';
    EXECUTE 'GRANT SELECT ON hr.employee_shift_request_event TO hr_dev_api';
    EXECUTE 'GRANT SELECT,INSERT,UPDATE ON hr.employee_shift_approval_policy TO hr_dev_api';
    EXECUTE 'GRANT SELECT,INSERT,UPDATE,DELETE ON hr.employee_shift_approval_policy_stage TO hr_dev_api';
    EXECUTE 'GRANT SELECT,UPDATE ON hr.employee_shift_approval_decision TO hr_dev_api';
    EXECUTE 'GRANT SELECT,INSERT ON hr.employee_shift_approval_policy_event TO hr_dev_api';
    EXECUTE 'GRANT UPDATE(approval_step,status,version,updated_at) ON hr.employee_shift_request TO hr_dev_api';
    EXECUTE 'GRANT EXECUTE ON FUNCTION hr.employee_shift_request_employee(uuid,uuid),hr.lock_employee_shift_request_employees(uuid,uuid[]),hr.employee_shift_schedule_history_for_request(uuid,uuid,date),hr.employee_shift_request_date_open(uuid,date,boolean),hr.employee_shift_user_has_scope_permission(uuid,uuid,uuid,text) TO hr_dev_api';
  END IF;
END $$;
