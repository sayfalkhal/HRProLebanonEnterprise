CREATE FUNCTION hr.text_array_has_duplicates(p_values text[])
RETURNS boolean LANGUAGE sql IMMUTABLE SET search_path=pg_catalog AS $$
  SELECT COALESCE(cardinality(p_values),0) > count(DISTINCT value)
  FROM unnest(p_values) AS values_table(value)
$$;
REVOKE ALL ON FUNCTION hr.text_array_has_duplicates(text[]) FROM PUBLIC;

CREATE TABLE hr.role_delegation (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES hr.company(id),
  branch_id uuid NOT NULL,
  delegator_id uuid NOT NULL,
  delegate_id uuid NOT NULL,
  permissions text[] NOT NULL,
  starts_at timestamptz NOT NULL,
  ends_at timestamptz NOT NULL,
  revoked_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  FOREIGN KEY (company_id,branch_id) REFERENCES hr.branch(company_id,id),
  FOREIGN KEY (company_id,delegator_id) REFERENCES hr.membership(company_id,user_id),
  FOREIGN KEY (company_id,delegate_id) REFERENCES hr.membership(company_id,user_id),
  CHECK (delegator_id<>delegate_id),
  CHECK (starts_at<ends_at),
  CHECK (cardinality(permissions)>0),
  CHECK (NOT ('company.manage'=ANY(permissions))),
  CHECK (array_position(permissions,NULL) IS NULL),
  CHECK (NOT hr.text_array_has_duplicates(permissions))
);

CREATE INDEX role_delegation_active_actor_idx
  ON hr.role_delegation(company_id,branch_id,delegate_id,ends_at)
  WHERE revoked_at IS NULL;
CREATE INDEX role_delegation_owner_idx
  ON hr.role_delegation(company_id,delegator_id,created_at DESC);

CREATE TABLE hr.role_approval_policy (
  company_id uuid NOT NULL REFERENCES hr.company(id),
  branch_id uuid,
  permission text NOT NULL CHECK (permission ~ '^[a-z][a-z_.]{2,79}$'),
  approval_levels smallint NOT NULL CHECK (approval_levels BETWEEN 2 AND 8),
  version integer NOT NULL DEFAULT 1 CHECK (version>0),
  updated_by uuid NOT NULL REFERENCES hr.app_user(id),
  updated_at timestamptz NOT NULL DEFAULT now(),
  FOREIGN KEY (company_id,branch_id) REFERENCES hr.branch(company_id,id)
);
CREATE UNIQUE INDEX role_approval_policy_company_permission_uq
  ON hr.role_approval_policy(company_id,permission) WHERE branch_id IS NULL;
CREATE UNIQUE INDEX role_approval_policy_branch_permission_uq
  ON hr.role_approval_policy(company_id,branch_id,permission) WHERE branch_id IS NOT NULL;

CREATE TABLE hr.role_change_request (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES hr.company(id),
  branch_id uuid,
  member_id uuid NOT NULL,
  requested_by uuid NOT NULL,
  requested_roles text[] NOT NULL,
  expected_version integer NOT NULL CHECK (expected_version>0),
  approval_levels smallint NOT NULL CHECK (approval_levels BETWEEN 2 AND 8),
  current_level smallint NOT NULL DEFAULT 1 CHECK (current_level BETWEEN 1 AND 8),
  status text NOT NULL DEFAULT 'pending_approval'
    CHECK (status IN ('pending_approval','approved','rejected')),
  created_at timestamptz NOT NULL DEFAULT now(),
  completed_at timestamptz,
  operation_id uuid NOT NULL,
  version integer NOT NULL DEFAULT 1 CHECK (version>0),
  FOREIGN KEY (company_id,branch_id) REFERENCES hr.branch(company_id,id),
  FOREIGN KEY (company_id,member_id) REFERENCES hr.membership(company_id,user_id),
  FOREIGN KEY (company_id,requested_by) REFERENCES hr.membership(company_id,user_id),
  UNIQUE (company_id,operation_id),
  CHECK (current_level<=approval_levels),
  CHECK (cardinality(requested_roles)<=64),
  CHECK ((status='pending_approval' AND completed_at IS NULL)
    OR (status IN ('approved','rejected') AND completed_at IS NOT NULL))
);
CREATE INDEX role_change_request_queue_idx
  ON hr.role_change_request(company_id,branch_id,status,created_at)
  WHERE status='pending_approval';

CREATE FUNCTION hr.role_change_request_guard()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,hr AS $$
BEGIN
  IF ROW(NEW.id,NEW.company_id,NEW.branch_id,NEW.member_id,NEW.requested_by,
      NEW.requested_roles,NEW.expected_version,NEW.approval_levels,NEW.created_at,
      NEW.operation_id)
      IS DISTINCT FROM
     ROW(OLD.id,OLD.company_id,OLD.branch_id,OLD.member_id,OLD.requested_by,
      OLD.requested_roles,OLD.expected_version,OLD.approval_levels,OLD.created_at,
      OLD.operation_id) THEN
    RAISE EXCEPTION 'role change request fields are immutable' USING ERRCODE='42501';
  END IF;
  IF OLD.status<>'pending_approval' OR NEW.status NOT IN
      ('pending_approval','approved','rejected') OR NEW.version<>OLD.version+1 THEN
    RAISE EXCEPTION 'invalid role change request transition' USING ERRCODE='P0409';
  END IF;
  IF NEW.current_level<OLD.current_level OR NEW.current_level>OLD.current_level+1
      OR NEW.current_level>NEW.approval_levels THEN
    RAISE EXCEPTION 'invalid role approval level transition' USING ERRCODE='P0409';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM hr.role_change_approval a
    WHERE a.request_id=OLD.id AND a.level=OLD.current_level
      AND a.decision=CASE WHEN NEW.status='rejected' THEN 'rejected' ELSE 'approved' END
  ) THEN
    RAISE EXCEPTION 'role decision must be recorded before advancing the request'
      USING ERRCODE='42501';
  END IF;
  IF NEW.status='pending_approval' AND NEW.current_level<>OLD.current_level+1 THEN
    RAISE EXCEPTION 'approval must advance to the next level' USING ERRCODE='P0409';
  END IF;
  IF NEW.status='rejected' AND NEW.current_level<>OLD.current_level THEN
    RAISE EXCEPTION 'rejection cannot advance the approval level' USING ERRCODE='P0409';
  END IF;
  IF NEW.status='approved' AND OLD.current_level<>OLD.approval_levels THEN
    RAISE EXCEPTION 'request cannot be approved before the last level' USING ERRCODE='P0409';
  END IF;
  IF NEW.status IN ('approved','rejected') AND NEW.completed_at IS NULL THEN
    RAISE EXCEPTION 'completed role request requires completion time' USING ERRCODE='23514';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.role_change_request_guard() FROM PUBLIC;
CREATE TRIGGER role_change_request_guard
  BEFORE UPDATE ON hr.role_change_request
  FOR EACH ROW EXECUTE FUNCTION hr.role_change_request_guard();

CREATE TABLE hr.role_change_approval (
  request_id uuid NOT NULL REFERENCES hr.role_change_request(id),
  level smallint NOT NULL CHECK (level BETWEEN 1 AND 8),
  approver_id uuid NOT NULL REFERENCES hr.app_user(id),
  decision text NOT NULL CHECK (decision IN ('approved','rejected')),
  decided_at timestamptz NOT NULL DEFAULT now(),
  reason text,
  PRIMARY KEY (request_id,level),
  UNIQUE (request_id,approver_id),
  CHECK (reason IS NULL OR length(reason)<=1000),
  CHECK (decision='approved' OR length(trim(COALESCE(reason,'')))>0)
);
CREATE INDEX role_change_approval_actor_idx
  ON hr.role_change_approval(approver_id,decided_at DESC);

CREATE FUNCTION hr.can_delegate_branch(
  p_company_id uuid,p_branch_id uuid,p_actor_id uuid,p_permission text
) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
  SELECT p_company_id IS NOT NULL AND p_branch_id IS NOT NULL
    AND p_actor_id IS NOT NULL AND p_permission IS NOT NULL
    AND EXISTS (SELECT 1 FROM hr.membership m
      JOIN hr.app_user u ON u.id=m.user_id AND u.disabled_at IS NULL
      JOIN hr.branch b ON b.company_id=m.company_id AND b.id=p_branch_id
        AND b.archived_at IS NULL
      WHERE m.company_id=p_company_id AND m.user_id=p_actor_id)
    AND (
      hr.can_access(p_company_id,p_permission)
      OR EXISTS (
        SELECT 1 FROM hr.user_branch_role ubr
        JOIN hr.role_permission rp ON rp.company_id=ubr.company_id
          AND rp.role_code=ubr.role_code AND rp.permission=p_permission
        WHERE ubr.company_id=p_company_id AND ubr.branch_id=p_branch_id
          AND ubr.user_id=p_actor_id
      )
    )
$$;
REVOKE ALL ON FUNCTION hr.can_delegate_branch(uuid,uuid,uuid,text) FROM PUBLIC;

CREATE OR REPLACE FUNCTION hr.can_access_branch(
  p_company_id uuid,
  p_branch_id uuid,
  p_permission text
) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
  SELECT p_branch_id IS NOT NULL
    AND EXISTS (SELECT 1 FROM hr.branch b
      WHERE b.id=p_branch_id AND b.company_id=p_company_id)
    AND EXISTS (SELECT 1 FROM hr.app_user u
      WHERE u.id=hr.actor_id() AND u.disabled_at IS NULL)
    AND (
      hr.can_access(p_company_id,p_permission)
      OR EXISTS (
        SELECT 1
        FROM hr.branch b
        JOIN hr.membership m ON m.company_id=b.company_id
        JOIN hr.user_branch_role ubr
          ON ubr.company_id=b.company_id AND ubr.branch_id=b.id AND ubr.user_id=m.user_id
        JOIN hr.role_permission rp
          ON rp.company_id=ubr.company_id AND rp.role_code=ubr.role_code
        WHERE b.id=p_branch_id AND b.company_id=p_company_id
          AND b.archived_at IS NULL AND m.user_id=hr.actor_id()
          AND rp.permission=p_permission
      )
      OR EXISTS (
        SELECT 1 FROM hr.role_delegation d
        JOIN hr.membership m ON m.company_id=d.company_id AND m.user_id=d.delegate_id
        JOIN hr.app_user u ON u.id=m.user_id AND u.disabled_at IS NULL
        JOIN hr.branch b ON b.company_id=d.company_id AND b.id=d.branch_id
          AND b.archived_at IS NULL
        WHERE d.company_id=p_company_id AND d.branch_id=p_branch_id
          AND d.delegate_id=hr.actor_id() AND d.revoked_at IS NULL
          AND d.starts_at<=statement_timestamp()
          AND d.ends_at>statement_timestamp()
          AND p_permission=ANY(d.permissions)
      )
    )
$$;
REVOKE ALL ON FUNCTION hr.can_access_branch(uuid,uuid,text) FROM PUBLIC;

ALTER TABLE hr.role_delegation ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.role_approval_policy ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.role_change_request ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.role_change_approval ENABLE ROW LEVEL SECURITY;

CREATE POLICY role_delegation_read ON hr.role_delegation FOR SELECT USING (
  hr.can_access_branch(company_id,branch_id,'company.manage')
);
CREATE POLICY role_delegation_insert ON hr.role_delegation FOR INSERT WITH CHECK (
  delegator_id=hr.actor_id() AND delegate_id<>hr.actor_id()
  AND hr.can_delegate_branch(company_id,branch_id,hr.actor_id(),'company.manage')
  AND cardinality(permissions)>0
  AND NOT EXISTS (SELECT 1 FROM unnest(permissions) AS requested(permission)
    WHERE NOT hr.can_delegate_branch(
      company_id,branch_id,hr.actor_id(),requested.permission))
);
CREATE POLICY role_delegation_revoke ON hr.role_delegation FOR UPDATE USING (
  delegator_id=hr.actor_id()
  OR hr.can_delegate_branch(company_id,branch_id,hr.actor_id(),'company.manage')
) WITH CHECK (
  delegator_id=hr.actor_id()
  OR hr.can_delegate_branch(company_id,branch_id,hr.actor_id(),'company.manage')
);

CREATE POLICY role_approval_policy_read ON hr.role_approval_policy FOR SELECT USING (
  (branch_id IS NULL AND hr.can_access(company_id,'company.manage'))
  OR (branch_id IS NOT NULL AND
    hr.can_delegate_branch(company_id,branch_id,hr.actor_id(),'company.manage'))
);
CREATE POLICY role_approval_policy_insert ON hr.role_approval_policy FOR INSERT WITH CHECK (
  updated_by=hr.actor_id() AND
  ((branch_id IS NULL AND hr.can_access(company_id,'company.manage'))
    OR (branch_id IS NOT NULL AND
      hr.can_delegate_branch(company_id,branch_id,hr.actor_id(),'company.manage')))
);
CREATE POLICY role_approval_policy_update ON hr.role_approval_policy FOR UPDATE USING (
  (branch_id IS NULL AND hr.can_access(company_id,'company.manage'))
  OR (branch_id IS NOT NULL AND
    hr.can_delegate_branch(company_id,branch_id,hr.actor_id(),'company.manage'))
) WITH CHECK (
  updated_by=hr.actor_id() AND
  ((branch_id IS NULL AND hr.can_access(company_id,'company.manage'))
    OR (branch_id IS NOT NULL AND
      hr.can_delegate_branch(company_id,branch_id,hr.actor_id(),'company.manage')))
);

CREATE POLICY role_change_request_read ON hr.role_change_request FOR SELECT USING (
  requested_by=hr.actor_id()
  OR (branch_id IS NULL AND hr.can_access(company_id,'company.manage'))
  OR (branch_id IS NOT NULL AND
    hr.can_access(company_id,'company.manage') AND
    hr.can_access_branch(company_id,branch_id,'company.manage'))
);
CREATE POLICY role_change_request_insert ON hr.role_change_request FOR INSERT WITH CHECK (
  requested_by=hr.actor_id()
  AND ((branch_id IS NULL AND hr.can_access(company_id,'company.manage'))
    OR (branch_id IS NOT NULL AND
      hr.can_delegate_branch(company_id,branch_id,hr.actor_id(),'company.manage')))
);
CREATE POLICY role_change_request_update ON hr.role_change_request FOR UPDATE USING (
  (branch_id IS NULL AND hr.can_access(company_id,'company.manage'))
  OR (branch_id IS NOT NULL AND
    hr.can_access(company_id,'company.manage') AND
    hr.can_access_branch(company_id,branch_id,'company.manage'))
) WITH CHECK (
  (branch_id IS NULL AND hr.can_access(company_id,'company.manage'))
  OR (branch_id IS NOT NULL AND
    hr.can_access(company_id,'company.manage') AND
    hr.can_access_branch(company_id,branch_id,'company.manage'))
);

CREATE POLICY role_change_approval_read ON hr.role_change_approval FOR SELECT USING (
  EXISTS (SELECT 1 FROM hr.role_change_request r
    WHERE r.id=role_change_approval.request_id
      AND (r.requested_by=hr.actor_id()
        OR (r.branch_id IS NULL AND hr.can_access(r.company_id,'company.manage'))
        OR (r.branch_id IS NOT NULL AND
          hr.can_access(r.company_id,'company.manage') AND
          hr.can_access_branch(r.company_id,r.branch_id,'company.manage'))))
);
CREATE POLICY role_change_approval_insert ON hr.role_change_approval FOR INSERT WITH CHECK (
  role_change_approval.approver_id=hr.actor_id()
  AND EXISTS (SELECT 1 FROM hr.role_change_request r
    WHERE r.id=role_change_approval.request_id
      AND r.status='pending_approval' AND r.requested_by<>role_change_approval.approver_id
      AND role_change_approval.level=r.current_level
      AND (SELECT count(*) FROM hr.role_change_approval prior
        WHERE prior.request_id=r.id
          AND prior.approver_id=role_change_approval.approver_id)=0
      AND ((r.branch_id IS NULL AND hr.can_access(r.company_id,'company.manage'))
        OR (r.branch_id IS NOT NULL AND
          hr.can_access(r.company_id,'company.manage') AND
          hr.can_access_branch(r.company_id,r.branch_id,'company.manage'))))
);

DO $$
DECLARE role_name text;
BEGIN
  FOREACH role_name IN ARRAY ARRAY['hrpro_api','hr_dev_api'] LOOP
    IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname=role_name) THEN
      EXECUTE format('GRANT SELECT,INSERT ON hr.role_delegation TO %I',role_name);
      EXECUTE format('GRANT UPDATE(revoked_at) ON hr.role_delegation TO %I',role_name);
      EXECUTE format('GRANT SELECT,INSERT ON hr.role_approval_policy TO %I',role_name);
      EXECUTE format('GRANT UPDATE(approval_levels,version,updated_by,updated_at) ON hr.role_approval_policy TO %I',role_name);
      EXECUTE format('GRANT SELECT,INSERT ON hr.role_change_request TO %I',role_name);
      EXECUTE format('GRANT UPDATE(current_level,status,completed_at,version) ON hr.role_change_request TO %I',role_name);
      EXECUTE format('GRANT SELECT,INSERT ON hr.role_change_approval TO %I',role_name);
      EXECUTE format('GRANT EXECUTE ON FUNCTION hr.can_delegate_branch(uuid,uuid,uuid,text),hr.can_access_branch(uuid,uuid,text) TO %I',role_name);
      EXECUTE format('GRANT EXECUTE ON FUNCTION hr.text_array_has_duplicates(text[]) TO %I',role_name);
    END IF;
  END LOOP;
END
$$;
