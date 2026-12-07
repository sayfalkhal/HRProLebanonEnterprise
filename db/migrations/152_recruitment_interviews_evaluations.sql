-- F11 interview scheduling and confidential evaluator records.
-- Ordered after F10/151 and before F12; contains no candidate profile data.
CREATE OR REPLACE FUNCTION hr.recruitment_scope_access(
  p_company uuid,p_branch uuid,p_permission text
) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
  SELECT EXISTS (
      SELECT 1 FROM hr.app_user u JOIN hr.membership m
        ON m.user_id=u.id AND m.company_id=p_company
      JOIN hr.company c ON c.id=p_company AND c.archived_at IS NULL
      WHERE u.id=hr.actor_id() AND u.disabled_at IS NULL
    )
    AND (p_permission IN (
      'recruitment.request.read','recruitment.request.manage',
      'recruitment.approve.hr','recruitment.approve.senior',
      'recruitment_request.budget_exception.approve',
      'recruitment.approval_policy.manage',
      'recruitment.candidate_invitation.read',
      'recruitment.candidate_invitation.manage',
      'recruitment.offer.manage','recruitment.offer.approve',
      'recruitment.offer.respond',
      'recruitment.interview.read','recruitment.interview.assign',
      'recruitment.interview.evaluate','recruitment.interview.notes.read'
    ) OR p_permission ~ '^recruitment[.]approve[.]inserted[.][a-z][a-z0-9_]{1,39}$')
    AND CASE
      WHEN p_permission='recruitment.approval_policy.manage'
        THEN p_branch IS NULL AND hr.can_access(p_company,p_permission)
      WHEN p_branch IS NULL THEN
        hr.can_access(p_company,p_permission)
        OR (p_permission='recruitment.request.read'
          AND (hr.can_access(p_company,'recruitment.request.manage')
            OR hr.recruitment_any_approver_access(p_company,NULL)))
      ELSE
        hr.can_access_branch(p_company,p_branch,p_permission)
        OR (p_permission='recruitment.request.read'
          AND (hr.can_access_branch(p_company,p_branch,'recruitment.request.manage')
            OR hr.recruitment_any_approver_access(p_company,p_branch)))
    END
$$;
REVOKE ALL ON FUNCTION hr.recruitment_scope_access(uuid,uuid,text) FROM PUBLIC;

CREATE TABLE hr.recruitment_interview (
  interview_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL,
  request_id uuid NOT NULL,
  invitation_id uuid NOT NULL,
  starts_at timestamptz NOT NULL,
  ends_at timestamptz NOT NULL,
  status text NOT NULL DEFAULT 'scheduled' CHECK(status='scheduled'),
  version integer NOT NULL DEFAULT 1 CHECK(version>0),
  last_change_kind text NOT NULL,
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  last_changed_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_operation uuid NOT NULL,
  last_operation uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(company_id,interview_id),
  FOREIGN KEY(company_id,request_id)
    REFERENCES hr.recruitment_request(company_id,id),
  FOREIGN KEY(company_id,invitation_id)
    REFERENCES hr.recruitment_candidate_invitation(company_id,invitation_id),
  CHECK(ends_at>starts_at)
);
CREATE INDEX recruitment_interview_request_schedule_idx
  ON hr.recruitment_interview(company_id,request_id,starts_at,interview_id);

CREATE TABLE hr.recruitment_interview_evaluator (
  company_id uuid NOT NULL,
  interview_id uuid NOT NULL,
  evaluator_id uuid NOT NULL REFERENCES hr.app_user(id),
  event_version integer NOT NULL CHECK(event_version>0),
  assigned_by uuid NOT NULL REFERENCES hr.app_user(id),
  operation_id uuid NOT NULL,
  assigned_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,interview_id,evaluator_id),
  FOREIGN KEY(company_id,interview_id)
    REFERENCES hr.recruitment_interview(company_id,interview_id)
);

CREATE TABLE hr.recruitment_interview_event (
  event_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL,
  interview_id uuid NOT NULL,
  version integer NOT NULL CHECK(version>0),
  event_type text NOT NULL CHECK(event_type IN(
    'scheduled','schedule_updated','evaluator_assigned'
  )),
  actor_id uuid NOT NULL REFERENCES hr.app_user(id),
  operation_id uuid NOT NULL,
  occurred_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(company_id,interview_id,version),
  FOREIGN KEY(company_id,interview_id)
    REFERENCES hr.recruitment_interview(company_id,interview_id)
);

ALTER TABLE hr.recruitment_interview_evaluator
  ADD CONSTRAINT recruitment_interview_evaluator_event_fk
  FOREIGN KEY(company_id,interview_id,event_version)
  REFERENCES hr.recruitment_interview_event(company_id,interview_id,version)
  DEFERRABLE INITIALLY DEFERRED;

CREATE TABLE hr.recruitment_interview_evaluation (
  evaluation_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL,
  interview_id uuid NOT NULL,
  evaluator_id uuid NOT NULL REFERENCES hr.app_user(id),
  score integer NOT NULL CHECK(score BETWEEN 0 AND 100),
  confidential_notes text NOT NULL DEFAULT '',
  status text NOT NULL DEFAULT 'draft' CHECK(status IN('draft','submitted')),
  submitted_at timestamptz,
  version integer NOT NULL DEFAULT 1 CHECK(version>0),
  last_change_kind text NOT NULL,
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  last_changed_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_operation uuid NOT NULL,
  last_operation uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(company_id,evaluation_id),
  UNIQUE(company_id,interview_id,evaluator_id),
  FOREIGN KEY(company_id,interview_id,evaluator_id)
    REFERENCES hr.recruitment_interview_evaluator(
      company_id,interview_id,evaluator_id),
  CHECK((status='submitted')=(submitted_at IS NOT NULL))
);
CREATE TABLE hr.recruitment_interview_evaluation_event (
  event_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL,
  evaluation_id uuid NOT NULL,
  version integer NOT NULL CHECK(version>0),
  event_type text NOT NULL CHECK(event_type IN(
    'evaluation_created','draft_updated','submitted'
  )),
  actor_id uuid NOT NULL REFERENCES hr.app_user(id),
  operation_id uuid NOT NULL,
  occurred_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(company_id,evaluation_id,version),
  FOREIGN KEY(company_id,evaluation_id)
    REFERENCES hr.recruitment_interview_evaluation(company_id,evaluation_id)
);

CREATE FUNCTION hr.recruitment_interview_access(
  p_company uuid,p_interview uuid,p_permission text
) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
  SELECT COALESCE((
    SELECT hr.recruitment_request_has_access(
      i.company_id,i.request_id,p_permission)
    FROM hr.recruitment_interview i
    WHERE i.company_id=p_company AND i.interview_id=p_interview
  ),false)
$$;
REVOKE ALL ON FUNCTION hr.recruitment_interview_access(uuid,uuid,text) FROM PUBLIC;

CREATE FUNCTION hr.recruitment_interview_has_permissions(
  p_company uuid,p_interview uuid,p_permission_one text,p_permission_two text
) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER
SET search_path=pg_catalog,hr AS $
  SELECT COALESCE((
    SELECT hr.recruitment_request_has_access(i.company_id,i.request_id,p_permission_one)
      AND hr.recruitment_request_has_access(i.company_id,i.request_id,p_permission_two)
    FROM hr.recruitment_interview i
    WHERE i.company_id=p_company AND i.interview_id=p_interview
  ),false)
$;
REVOKE ALL ON FUNCTION hr.recruitment_interview_has_permissions(uuid,uuid,text,text) FROM PUBLIC;

CREATE FUNCTION hr.recruitment_interview_is_evaluator(
  p_company uuid,p_interview uuid,p_evaluator uuid
) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
  SELECT EXISTS(
    SELECT 1 FROM hr.recruitment_interview_evaluator e
    WHERE e.company_id=p_company AND e.interview_id=p_interview
      AND e.evaluator_id=p_evaluator
  )
$$;
REVOKE ALL ON FUNCTION hr.recruitment_interview_is_evaluator(uuid,uuid,uuid) FROM PUBLIC;

CREATE FUNCTION hr.guard_recruitment_interview()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $guard_recruitment_interview$
DECLARE
  actor uuid;
  operation uuid;
  invitation_status text;
BEGIN
  actor:=hr.actor_id();
  operation:=NULLIF(current_setting('hr.operation_id',true),'')::uuid;
  IF actor IS NULL OR operation IS NULL THEN
    RAISE EXCEPTION 'interview mutation requires actor and operation'
      USING ERRCODE='42501';
  END IF;
  IF TG_OP='DELETE' THEN
    RAISE EXCEPTION 'interviews are archived, not deleted'
      USING ERRCODE='42501';
  END IF;
  IF TG_OP='INSERT' THEN
    SELECT status INTO invitation_status
    FROM hr.recruitment_candidate_invitation
    WHERE company_id=NEW.company_id
      AND request_id=NEW.request_id
      AND invitation_id=NEW.invitation_id
    FOR KEY SHARE;
    IF invitation_status IS DISTINCT FROM 'consumed'
        OR NEW.status<>'scheduled' OR NEW.version<>1
        OR NEW.last_change_kind<>'scheduled'
        OR NEW.created_by<>actor OR NEW.last_changed_by<>actor
        OR NEW.created_operation<>operation OR NEW.last_operation<>operation THEN
      RAISE EXCEPTION 'interview requires a consumed same-request invitation'
        USING ERRCODE='23514';
    END IF;
    RETURN NEW;
  END IF;
  IF OLD.version=2147483647 THEN
    RAISE EXCEPTION 'interview version exhausted' USING ERRCODE='P0409';
  END IF;
  IF NEW.interview_id IS DISTINCT FROM OLD.interview_id
      OR NEW.company_id IS DISTINCT FROM OLD.company_id
      OR NEW.request_id IS DISTINCT FROM OLD.request_id
      OR NEW.invitation_id IS DISTINCT FROM OLD.invitation_id
      OR NEW.created_by IS DISTINCT FROM OLD.created_by
      OR NEW.created_operation IS DISTINCT FROM OLD.created_operation
      OR NEW.created_at IS DISTINCT FROM OLD.created_at
      OR NEW.status IS DISTINCT FROM OLD.status
      OR NEW.version<>OLD.version+1
      OR NEW.last_changed_by<>actor OR NEW.last_operation<>operation THEN
    RAISE EXCEPTION 'invalid interview identity or version'
      USING ERRCODE='P0409';
  END IF;
  IF OLD.status<>'scheduled' THEN
    RAISE EXCEPTION 'invalid interview update'
      USING ERRCODE='P0409';
  END IF;
  IF NEW.last_change_kind='schedule_updated' THEN
    NULL;
  ELSIF NEW.last_change_kind='evaluator_assigned' THEN
    IF NEW.starts_at IS DISTINCT FROM OLD.starts_at
        OR NEW.ends_at IS DISTINCT FROM OLD.ends_at THEN
      RAISE EXCEPTION 'evaluator assignment cannot change schedule'
        USING ERRCODE='P0409';
    END IF;
  ELSE
    RAISE EXCEPTION 'invalid interview update kind'
      USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$guard_recruitment_interview$;
CREATE TRIGGER recruitment_interview_guard
  BEFORE INSERT OR UPDATE OR DELETE ON hr.recruitment_interview
  FOR EACH ROW EXECUTE FUNCTION hr.guard_recruitment_interview();

CREATE FUNCTION hr.guard_recruitment_interview_evaluator()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $guard_recruitment_interview_evaluator$
DECLARE actor uuid; operation uuid;
BEGIN
  actor:=hr.actor_id();
  operation:=NULLIF(current_setting('hr.operation_id',true),'')::uuid;
  IF actor IS NULL OR operation IS NULL THEN
    RAISE EXCEPTION 'evaluator assignment requires actor and operation'
      USING ERRCODE='42501';
  END IF;
  IF TG_OP<>'INSERT' THEN
    RAISE EXCEPTION 'evaluator assignments are append-only'
      USING ERRCODE='42501';
  END IF;
  IF NEW.assigned_by<>actor OR NEW.operation_id<>operation
      OR NOT EXISTS(
        SELECT 1 FROM hr.membership m JOIN hr.app_user u ON u.id=m.user_id
        WHERE m.company_id=NEW.company_id AND m.user_id=NEW.evaluator_id
          AND u.disabled_at IS NULL
      ) THEN
    RAISE EXCEPTION 'evaluator must be an active company member'
      USING ERRCODE='42501';
  END IF;
  RETURN NEW;
END
$guard_recruitment_interview_evaluator$;
CREATE TRIGGER recruitment_interview_evaluator_guard
  BEFORE INSERT OR UPDATE OR DELETE ON hr.recruitment_interview_evaluator
  FOR EACH ROW EXECUTE FUNCTION hr.guard_recruitment_interview_evaluator();

CREATE FUNCTION hr.guard_recruitment_interview_evaluation()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $guard_recruitment_interview_evaluation$
DECLARE actor uuid; operation uuid;
BEGIN
  actor:=hr.actor_id();
  operation:=NULLIF(current_setting('hr.operation_id',true),'')::uuid;
  IF actor IS NULL OR operation IS NULL THEN
    RAISE EXCEPTION 'evaluation mutation requires actor and operation'
      USING ERRCODE='42501';
  END IF;
  IF TG_OP='DELETE' THEN
    RAISE EXCEPTION 'evaluations are archived, not deleted'
      USING ERRCODE='42501';
  END IF;
  IF TG_OP='INSERT' THEN
    IF NEW.evaluator_id<>actor OR NEW.created_by<>actor
        OR NEW.last_changed_by<>actor OR NEW.created_operation<>operation
        OR NEW.last_operation<>operation OR NEW.status<>'draft'
        OR NEW.version<>1 OR NEW.last_change_kind<>'evaluation_created'
        OR NEW.submitted_at IS NOT NULL THEN
      RAISE EXCEPTION 'evaluation draft belongs to its assigned evaluator'
        USING ERRCODE='42501';
    END IF;
    RETURN NEW;
  END IF;
  IF OLD.version=2147483647 THEN
    RAISE EXCEPTION 'evaluation version exhausted' USING ERRCODE='P0409';
  END IF;
  IF NEW.evaluation_id IS DISTINCT FROM OLD.evaluation_id
      OR NEW.company_id IS DISTINCT FROM OLD.company_id
      OR NEW.interview_id IS DISTINCT FROM OLD.interview_id
      OR NEW.evaluator_id IS DISTINCT FROM OLD.evaluator_id
      OR NEW.created_by IS DISTINCT FROM OLD.created_by
      OR NEW.created_operation IS DISTINCT FROM OLD.created_operation
      OR NEW.created_at IS DISTINCT FROM OLD.created_at
      OR NEW.version<>OLD.version+1
      OR NEW.last_changed_by<>actor OR NEW.last_operation<>operation
      OR actor<>OLD.evaluator_id OR OLD.status<>'draft' THEN
    RAISE EXCEPTION 'submitted evaluations are immutable'
      USING ERRCODE='42501';
  END IF;
  IF NEW.status='draft' AND NEW.last_change_kind='draft_updated'
      AND NEW.submitted_at IS NULL THEN
    RETURN NEW;
  ELSIF NEW.status='submitted' AND NEW.last_change_kind='submitted'
      AND NEW.submitted_at IS NOT NULL THEN
    RETURN NEW;
  END IF;
  RAISE EXCEPTION 'invalid evaluation transition'
    USING ERRCODE='P0409';
END
$guard_recruitment_interview_evaluation$;
CREATE TRIGGER recruitment_interview_evaluation_guard
  BEFORE INSERT OR UPDATE OR DELETE ON hr.recruitment_interview_evaluation
  FOR EACH ROW EXECUTE FUNCTION hr.guard_recruitment_interview_evaluation();

CREATE FUNCTION hr.guard_recruitment_interview_event()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $guard_recruitment_interview_event$
BEGIN
  IF TG_OP<>'INSERT' THEN
    RAISE EXCEPTION 'interview events are append-only'
      USING ERRCODE='42501';
  END IF;
  IF NEW.actor_id<>hr.actor_id()
      OR NEW.operation_id IS DISTINCT FROM NULLIF(current_setting('hr.operation_id',true),'')::uuid
      OR NOT EXISTS(
        SELECT 1 FROM hr.recruitment_interview i
        WHERE i.company_id=NEW.company_id AND i.interview_id=NEW.interview_id
          AND i.version=NEW.version AND i.last_changed_by=NEW.actor_id
          AND i.last_operation=NEW.operation_id
          AND i.last_change_kind=NEW.event_type
      ) THEN
    RAISE EXCEPTION 'interview event does not match current version'
      USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$guard_recruitment_interview_event$;
CREATE TRIGGER recruitment_interview_event_guard
  BEFORE INSERT OR UPDATE OR DELETE ON hr.recruitment_interview_event
  FOR EACH ROW EXECUTE FUNCTION hr.guard_recruitment_interview_event();

CREATE FUNCTION hr.guard_recruitment_interview_evaluation_event()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $guard_recruitment_interview_evaluation_event$
BEGIN
  IF TG_OP<>'INSERT' THEN
    RAISE EXCEPTION 'evaluation events are append-only'
      USING ERRCODE='42501';
  END IF;
  IF NEW.actor_id<>hr.actor_id()
      OR NEW.operation_id IS DISTINCT FROM NULLIF(current_setting('hr.operation_id',true),'')::uuid
      OR NOT EXISTS(
        SELECT 1 FROM hr.recruitment_interview_evaluation e
        WHERE e.company_id=NEW.company_id
          AND e.evaluation_id=NEW.evaluation_id AND e.version=NEW.version
          AND e.last_changed_by=NEW.actor_id AND e.last_operation=NEW.operation_id
          AND e.last_change_kind=NEW.event_type
      ) THEN
    RAISE EXCEPTION 'evaluation event does not match current version'
      USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$guard_recruitment_interview_evaluation_event$;
CREATE TRIGGER recruitment_interview_evaluation_event_guard
  BEFORE INSERT OR UPDATE OR DELETE ON hr.recruitment_interview_evaluation_event
  FOR EACH ROW EXECUTE FUNCTION hr.guard_recruitment_interview_evaluation_event();

CREATE FUNCTION hr.require_recruitment_interview_audit()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $require_recruitment_interview_audit$
BEGIN
  IF NOT EXISTS(
    SELECT 1 FROM hr.recruitment_interview_event e
    WHERE e.company_id=NEW.company_id AND e.interview_id=NEW.interview_id
      AND e.version=NEW.version AND e.actor_id=NEW.last_changed_by
      AND e.operation_id=NEW.last_operation
      AND e.event_type=NEW.last_change_kind
  ) THEN
    RAISE EXCEPTION 'interview version lacks audit event' USING ERRCODE='P0409';
  END IF;
  RETURN NULL;
END
$require_recruitment_interview_audit$;
CREATE CONSTRAINT TRIGGER recruitment_interview_audit_required
  AFTER INSERT OR UPDATE ON hr.recruitment_interview
  DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW EXECUTE FUNCTION hr.require_recruitment_interview_audit();

CREATE FUNCTION hr.require_recruitment_interview_evaluation_audit()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,hr AS $require_recruitment_interview_evaluation_audit$
BEGIN
  IF NOT EXISTS(
    SELECT 1 FROM hr.recruitment_interview_evaluation_event e
    WHERE e.company_id=NEW.company_id AND e.evaluation_id=NEW.evaluation_id
      AND e.version=NEW.version AND e.actor_id=NEW.last_changed_by
      AND e.operation_id=NEW.last_operation
  ) THEN
    RAISE EXCEPTION 'evaluation version lacks audit event' USING ERRCODE='P0409';
  END IF;
  RETURN NULL;
END
$require_recruitment_interview_evaluation_audit$;
CREATE CONSTRAINT TRIGGER recruitment_interview_evaluation_audit_required
  AFTER INSERT OR UPDATE ON hr.recruitment_interview_evaluation
  DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW EXECUTE FUNCTION hr.require_recruitment_interview_evaluation_audit();

ALTER TABLE hr.recruitment_interview ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.recruitment_interview_evaluator ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.recruitment_interview_event ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.recruitment_interview_evaluation ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.recruitment_interview_evaluation_event ENABLE ROW LEVEL SECURITY;

CREATE POLICY recruitment_interview_read ON hr.recruitment_interview FOR SELECT USING (
  hr.recruitment_request_has_access(company_id,request_id,'recruitment.request.read')
  AND (
    hr.recruitment_interview_access(company_id,interview_id,'recruitment.interview.read')
    OR hr.recruitment_interview_access(company_id,interview_id,'recruitment.interview.assign')
    OR (hr.recruitment_interview_is_evaluator(
        company_id,interview_id,hr.actor_id())
      AND hr.recruitment_interview_access(
        company_id,interview_id,'recruitment.interview.evaluate'))
  )
);
CREATE POLICY recruitment_interview_insert ON hr.recruitment_interview FOR INSERT WITH CHECK (
  created_by=hr.actor_id() AND last_changed_by=hr.actor_id()
  AND hr.recruitment_request_has_access(company_id,request_id,'recruitment.request.manage')
  AND hr.recruitment_request_has_access(company_id,request_id,'recruitment.interview.assign')
);
CREATE POLICY recruitment_interview_update ON hr.recruitment_interview FOR UPDATE
  USING (hr.recruitment_request_has_access(company_id,request_id,'recruitment.request.manage')
    AND hr.recruitment_interview_access(company_id,interview_id,'recruitment.interview.assign'))
  WITH CHECK (last_changed_by=hr.actor_id()
    AND hr.recruitment_request_has_access(company_id,request_id,'recruitment.request.manage')
    AND hr.recruitment_interview_access(company_id,interview_id,'recruitment.interview.assign'));

CREATE POLICY recruitment_interview_evaluator_read
  ON hr.recruitment_interview_evaluator FOR SELECT USING (
    hr.recruitment_interview_access(company_id,interview_id,'recruitment.interview.read')
    OR (evaluator_id=hr.actor_id()
      AND hr.recruitment_interview_access(company_id,interview_id,'recruitment.interview.evaluate'))
  );
CREATE POLICY recruitment_interview_evaluator_insert
  ON hr.recruitment_interview_evaluator FOR INSERT WITH CHECK (
    assigned_by=hr.actor_id()
    AND hr.recruitment_interview_has_permissions(company_id,interview_id,
      'recruitment.request.manage','recruitment.interview.assign')
  );

CREATE POLICY recruitment_interview_event_read
  ON hr.recruitment_interview_event FOR SELECT USING (
    hr.recruitment_interview_access(company_id,interview_id,'recruitment.interview.read')
  );
CREATE POLICY recruitment_interview_event_insert
  ON hr.recruitment_interview_event FOR INSERT WITH CHECK (
    actor_id=hr.actor_id()
    AND hr.recruitment_interview_access(company_id,interview_id,'recruitment.interview.assign')
  );

CREATE POLICY recruitment_interview_evaluation_read
  ON hr.recruitment_interview_evaluation FOR SELECT USING (
    hr.recruitment_interview_access(company_id,interview_id,'recruitment.interview.notes.read')
    OR (evaluator_id=hr.actor_id()
      AND hr.recruitment_interview_access(company_id,interview_id,'recruitment.interview.evaluate'))
  );
CREATE POLICY recruitment_interview_evaluation_insert
  ON hr.recruitment_interview_evaluation FOR INSERT WITH CHECK (
    evaluator_id=hr.actor_id() AND created_by=hr.actor_id()
    AND hr.recruitment_interview_is_evaluator(company_id,interview_id,hr.actor_id())
    AND hr.recruitment_interview_access(company_id,interview_id,'recruitment.interview.evaluate')
  );
CREATE POLICY recruitment_interview_evaluation_update
  ON hr.recruitment_interview_evaluation FOR UPDATE
  USING (evaluator_id=hr.actor_id()
    AND status='draft'
    AND hr.recruitment_interview_access(company_id,interview_id,'recruitment.interview.evaluate'))
  WITH CHECK (evaluator_id=hr.actor_id() AND last_changed_by=hr.actor_id()
    AND hr.recruitment_interview_is_evaluator(company_id,interview_id,hr.actor_id())
    AND hr.recruitment_interview_access(company_id,interview_id,'recruitment.interview.evaluate'));

CREATE POLICY recruitment_interview_evaluation_event_read
  ON hr.recruitment_interview_evaluation_event FOR SELECT USING (
    hr.recruitment_interview_access(company_id,
      (SELECT e.interview_id FROM hr.recruitment_interview_evaluation e
       WHERE e.company_id=recruitment_interview_evaluation_event.company_id
         AND e.evaluation_id=recruitment_interview_evaluation_event.evaluation_id),
      'recruitment.interview.notes.read')
    OR EXISTS(
      SELECT 1 FROM hr.recruitment_interview_evaluation e
      WHERE e.company_id=recruitment_interview_evaluation_event.company_id
        AND e.evaluation_id=recruitment_interview_evaluation_event.evaluation_id
        AND e.evaluator_id=hr.actor_id()
        AND hr.recruitment_interview_access(e.company_id,e.interview_id,
          'recruitment.interview.evaluate')
    )
  );
CREATE POLICY recruitment_interview_evaluation_event_insert
  ON hr.recruitment_interview_evaluation_event FOR INSERT WITH CHECK (
    actor_id=hr.actor_id()
    AND EXISTS(SELECT 1 FROM hr.recruitment_interview_evaluation e
      WHERE e.company_id=recruitment_interview_evaluation_event.company_id
        AND e.evaluation_id=recruitment_interview_evaluation_event.evaluation_id
        AND e.evaluator_id=hr.actor_id()
        AND hr.recruitment_interview_access(e.company_id,e.interview_id,
          'recruitment.interview.evaluate'))
  );

GRANT SELECT,INSERT,UPDATE ON hr.recruitment_interview TO hr_app;
GRANT SELECT,INSERT ON hr.recruitment_interview_evaluator TO hr_app;
GRANT SELECT,INSERT ON hr.recruitment_interview_event TO hr_app;
GRANT SELECT,INSERT,UPDATE ON hr.recruitment_interview_evaluation TO hr_app;
GRANT SELECT,INSERT ON hr.recruitment_interview_evaluation_event TO hr_app;
