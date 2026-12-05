-- F46 training catalog and session foundation.
-- Depends on the existing employee_training_record/history and employee/branch scope.
-- Integrate after the ordered F42/F28/F47 migrations 114-116; never edit applied SQL.

CREATE TABLE hr.training_provider (
  company_id uuid NOT NULL REFERENCES hr.company(id),
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  name_ar text NOT NULL CHECK (length(btrim(name_ar)) BETWEEN 1 AND 160),
  name_en text NOT NULL CHECK (length(btrim(name_en)) BETWEEN 1 AND 160),
  name_fr text NOT NULL CHECK (length(btrim(name_fr)) BETWEEN 1 AND 160),
  status text NOT NULL CHECK (status IN ('active','archived')),
  version integer NOT NULL DEFAULT 1 CHECK (version>0),
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  last_changed_by uuid NOT NULL REFERENCES hr.app_user(id) DEFAULT hr.actor_id(),
  last_change_kind text NOT NULL DEFAULT 'created' CHECK (last_change_kind IN ('created','changed')),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,id)
);

CREATE TABLE hr.training_instructor (
  company_id uuid NOT NULL,
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  provider_id uuid,
  name_ar text NOT NULL CHECK (length(btrim(name_ar)) BETWEEN 1 AND 160),
  name_en text NOT NULL CHECK (length(btrim(name_en)) BETWEEN 1 AND 160),
  name_fr text NOT NULL CHECK (length(btrim(name_fr)) BETWEEN 1 AND 160),
  status text NOT NULL CHECK (status IN ('active','archived')),
  version integer NOT NULL DEFAULT 1 CHECK (version>0),
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  last_changed_by uuid NOT NULL REFERENCES hr.app_user(id) DEFAULT hr.actor_id(),
  last_change_kind text NOT NULL DEFAULT 'created' CHECK (last_change_kind IN ('created','changed')),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,id),
  FOREIGN KEY(company_id,provider_id)
    REFERENCES hr.training_provider(company_id,id)
);

CREATE TABLE hr.training_course (
  company_id uuid NOT NULL,
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  provider_id uuid,
  code text CHECK (code IS NULL OR code ~ '^[A-Z0-9_-]{2,32}$'),
  name_ar text NOT NULL CHECK (length(btrim(name_ar)) BETWEEN 1 AND 200),
  name_en text NOT NULL CHECK (length(btrim(name_en)) BETWEEN 1 AND 200),
  name_fr text NOT NULL CHECK (length(btrim(name_fr)) BETWEEN 1 AND 200),
  description_ar text CHECK (description_ar IS NULL OR length(description_ar)<=4000),
  description_en text CHECK (description_en IS NULL OR length(description_en)<=4000),
  description_fr text CHECK (description_fr IS NULL OR length(description_fr)<=4000),
  status text NOT NULL CHECK (status IN ('draft','active','archived')),
  version integer NOT NULL DEFAULT 1 CHECK (version>0),
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  last_changed_by uuid NOT NULL REFERENCES hr.app_user(id) DEFAULT hr.actor_id(),
  last_change_kind text NOT NULL DEFAULT 'created' CHECK (last_change_kind IN ('created','changed')),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,id),
  FOREIGN KEY(company_id,provider_id)
    REFERENCES hr.training_provider(company_id,id),
  UNIQUE(company_id,code)
);

CREATE TABLE hr.training_session (
  company_id uuid NOT NULL,
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  course_id uuid NOT NULL,
  branch_id uuid,
  delivery_mode text NOT NULL CHECK (delivery_mode IN ('in_person','remote','hybrid')),
  location text CHECK (location IS NULL OR length(btrim(location))<=500),
  starts_at timestamptz NOT NULL,
  ends_at timestamptz NOT NULL,
  capacity integer CHECK (capacity IS NULL OR capacity BETWEEN 1 AND 100000),
  status text NOT NULL CHECK (status IN ('draft','scheduled','cancelled','completed')),
  version integer NOT NULL DEFAULT 1 CHECK (version>0),
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  last_changed_by uuid NOT NULL REFERENCES hr.app_user(id) DEFAULT hr.actor_id(),
  last_change_kind text NOT NULL DEFAULT 'created' CHECK (last_change_kind IN ('created','changed')),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,id),
  UNIQUE(company_id,branch_id,id),
  FOREIGN KEY(company_id,course_id)
    REFERENCES hr.training_course(company_id,id),
  FOREIGN KEY(company_id,branch_id)
    REFERENCES hr.branch(company_id,id),
  CHECK (ends_at>starts_at)
);
CREATE INDEX training_session_schedule_idx
  ON hr.training_session(company_id,branch_id,starts_at,id);

CREATE TABLE hr.training_session_instructor (
  company_id uuid NOT NULL,
  session_id uuid NOT NULL,
  instructor_id uuid NOT NULL,
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,session_id,instructor_id),
  FOREIGN KEY(company_id,session_id)
    REFERENCES hr.training_session(company_id,id),
  FOREIGN KEY(company_id,instructor_id)
    REFERENCES hr.training_instructor(company_id,id)
);

CREATE TABLE hr.training_registration (
  company_id uuid NOT NULL,
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  session_id uuid NOT NULL,
  employee_id uuid NOT NULL,
  branch_id_at_registration uuid,
  status text NOT NULL CHECK (status IN
    ('invited','registered','confirmed','cancelled','waitlisted')),
  version integer NOT NULL DEFAULT 1 CHECK (version>0),
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  last_changed_by uuid NOT NULL REFERENCES hr.app_user(id) DEFAULT hr.actor_id(),
  last_change_kind text NOT NULL DEFAULT 'created' CHECK (last_change_kind IN ('invited','created','changed')),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,id),
  UNIQUE(company_id,session_id,employee_id),
  UNIQUE(company_id,session_id,employee_id,id),
  FOREIGN KEY(company_id,session_id)
    REFERENCES hr.training_session(company_id,id),
  FOREIGN KEY(company_id,employee_id)
    REFERENCES hr.employee(company_id,id),
  FOREIGN KEY(company_id,branch_id_at_registration)
    REFERENCES hr.branch(company_id,id)
);
CREATE INDEX training_registration_employee_idx
  ON hr.training_registration(company_id,employee_id,created_at DESC);
CREATE INDEX training_registration_capacity_idx
  ON hr.training_registration(company_id,session_id,status);

CREATE FUNCTION hr.guard_training_catalog_version()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,hr AS $$
BEGIN
  IF TG_OP='INSERT' THEN
    IF NEW.created_by<>hr.actor_id() OR NEW.version<>1 THEN
      RAISE EXCEPTION 'training catalog create actor/version mismatch'
        USING ERRCODE='42501';
    END IF;
    NEW.last_changed_by:=hr.actor_id();
    NEW.last_change_kind:='created';
    RETURN NEW;
  END IF;
  IF NEW.version<>OLD.version+1 OR NEW.created_by IS DISTINCT FROM OLD.created_by
    OR NEW.created_at IS DISTINCT FROM OLD.created_at
    OR NEW.company_id IS DISTINCT FROM OLD.company_id
    OR NEW.id IS DISTINCT FROM OLD.id THEN
    RAISE EXCEPTION 'training catalog identity or version mismatch'
      USING ERRCODE='P0409';
  END IF;
  NEW.last_changed_by:=hr.actor_id();
  NEW.last_change_kind:='changed';
  NEW.updated_at:=now();
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_training_catalog_version() FROM PUBLIC;
CREATE TRIGGER training_provider_version_guard BEFORE INSERT OR UPDATE
  ON hr.training_provider FOR EACH ROW
  EXECUTE FUNCTION hr.guard_training_catalog_version();
CREATE TRIGGER training_instructor_version_guard BEFORE INSERT OR UPDATE
  ON hr.training_instructor FOR EACH ROW
  EXECUTE FUNCTION hr.guard_training_catalog_version();
CREATE TRIGGER training_course_version_guard BEFORE INSERT OR UPDATE
  ON hr.training_course FOR EACH ROW
  EXECUTE FUNCTION hr.guard_training_catalog_version();
CREATE TRIGGER training_session_version_guard BEFORE INSERT OR UPDATE
  ON hr.training_session FOR EACH ROW
  EXECUTE FUNCTION hr.guard_training_catalog_version();

CREATE FUNCTION hr.guard_training_registration_transition()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,hr AS $$
DECLARE
  valid_transition boolean;
BEGIN
  IF TG_OP='INSERT' THEN
    IF NEW.created_by<>hr.actor_id() OR NEW.version<>1
      OR NEW.status NOT IN ('invited','registered') THEN
      RAISE EXCEPTION 'training registration create actor/version mismatch'
        USING ERRCODE='42501';
    END IF;
    NEW.last_changed_by:=hr.actor_id();
    NEW.last_change_kind:=CASE WHEN NEW.status='invited' THEN 'invited' ELSE 'created' END;
    RETURN NEW;
  END IF;
  valid_transition := CASE OLD.status
    WHEN 'invited' THEN NEW.status IN ('registered','confirmed','cancelled','waitlisted')
    WHEN 'registered' THEN NEW.status IN ('confirmed','cancelled','waitlisted')
    WHEN 'confirmed' THEN NEW.status='cancelled'
    WHEN 'waitlisted' THEN NEW.status IN ('registered','confirmed','cancelled')
    ELSE false END;
  IF NOT valid_transition OR NEW.version<>OLD.version+1
    OR NEW.company_id IS DISTINCT FROM OLD.company_id
    OR NEW.id IS DISTINCT FROM OLD.id
    OR NEW.session_id IS DISTINCT FROM OLD.session_id
    OR NEW.employee_id IS DISTINCT FROM OLD.employee_id
    OR NEW.branch_id_at_registration IS DISTINCT FROM OLD.branch_id_at_registration
    OR NEW.created_by IS DISTINCT FROM OLD.created_by
    OR NEW.created_at IS DISTINCT FROM OLD.created_at THEN
    RAISE EXCEPTION 'invalid training registration transition'
      USING ERRCODE='P0409';
  END IF;
  NEW.last_changed_by:=hr.actor_id();
  NEW.last_change_kind:='changed';
  NEW.updated_at:=now();
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_training_registration_transition() FROM PUBLIC;
CREATE TRIGGER training_registration_transition_guard
  BEFORE INSERT OR UPDATE ON hr.training_registration FOR EACH ROW
  EXECUTE FUNCTION hr.guard_training_registration_transition();

-- Return only the active seat count needed for a capacity change or enrollment.
-- The helper validates the caller's company/branch manage or enrollment scope
-- before reading registrations; it reveals no employee identifiers or rows.
CREATE FUNCTION hr.training_registration_capacity_count(
  p_company uuid,p_session uuid)
RETURNS bigint
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE
  session_branch uuid;
  seat_count bigint;
BEGIN
  SELECT branch_id INTO session_branch FROM hr.training_session
    WHERE company_id=p_company AND id=p_session;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'training session outside manager scope'
      USING ERRCODE='42501';
  END IF;
  IF session_branch IS NULL THEN
    IF NOT (hr.can_access(p_company,'training.manage')
      OR hr.can_access(p_company,'training.enroll')) THEN
      RAISE EXCEPTION 'training session outside authorized scope' USING ERRCODE='42501';
    END IF;
  ELSIF NOT (hr.can_access_branch(p_company,session_branch,'training.manage')
    OR hr.can_access_branch(p_company,session_branch,'training.enroll')) THEN
    RAISE EXCEPTION 'training session outside authorized scope' USING ERRCODE='42501';
  END IF;
  SELECT count(*) INTO seat_count FROM hr.training_registration
    WHERE company_id=p_company AND session_id=p_session
      AND status IN ('registered','confirmed');
  RETURN seat_count;
END
$$;
REVOKE ALL ON FUNCTION hr.training_registration_capacity_count(uuid,uuid) FROM PUBLIC;

-- Report only whether an actor has a given training permission in any branch
-- of the requested company. This supports an unfiltered, RLS-limited session
-- list without revealing branch identifiers to an actor lacking branch.read.
CREATE FUNCTION hr.training_can_access_any_branch(
  p_company uuid,p_permission text)
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
  SELECT CASE WHEN p_permission NOT IN
    ('training.read','training.manage','training.enroll','training.attendance',
     'training.review','training.export') THEN false
  ELSE EXISTS (SELECT 1 FROM hr.branch b
    WHERE b.company_id=p_company
      AND hr.can_access_branch(p_company,b.id,p_permission)) END
$$;
REVOKE ALL ON FUNCTION hr.training_can_access_any_branch(uuid,text) FROM PUBLIC;

CREATE TABLE hr.training_result (
  company_id uuid NOT NULL,
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  session_id uuid NOT NULL,
  employee_id uuid NOT NULL,
  registration_id uuid NOT NULL,
  attendance_status text NOT NULL CHECK (attendance_status IN
    ('not_recorded','present','absent','excused')),
  completion_status text NOT NULL CHECK (completion_status IN
    ('pending','completed','not_completed')),
  result_ciphertext bytea CHECK (result_ciphertext IS NULL OR
    octet_length(result_ciphertext) BETWEEN 30 AND 8192),
  certificate_document_id uuid,
  certificate_expires_on date,
  follow_up_ciphertext bytea CHECK (follow_up_ciphertext IS NULL OR
    octet_length(follow_up_ciphertext) BETWEEN 30 AND 8192),
  follow_up_due_on date,
  follow_up_status text NOT NULL CHECK (follow_up_status IN
    ('not_required','open','completed','cancelled')),
  review_status text NOT NULL CHECK (review_status IN
    ('pending','approved','rejected')),
  version integer NOT NULL DEFAULT 1 CHECK (version>0),
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  last_changed_by uuid NOT NULL REFERENCES hr.app_user(id) DEFAULT hr.actor_id(),
  last_change_kind text NOT NULL DEFAULT 'created' CHECK (last_change_kind IN ('created','attendance','follow_up','review')),
  reviewed_by uuid REFERENCES hr.app_user(id),
  reviewed_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,id),
  UNIQUE(company_id,session_id,employee_id),
  UNIQUE(company_id,employee_id,id),
  FOREIGN KEY(company_id,session_id,employee_id,registration_id)
    REFERENCES hr.training_registration(company_id,session_id,employee_id,id),
  FOREIGN KEY(company_id,employee_id,certificate_document_id)
    REFERENCES hr.employee_document(company_id,employee_id,id),
  CHECK ((review_status='pending' AND reviewed_by IS NULL AND reviewed_at IS NULL)
    OR (review_status<>'pending' AND reviewed_by IS NOT NULL AND reviewed_at IS NOT NULL)),
  CHECK ((follow_up_status='open' AND follow_up_due_on IS NOT NULL)
    OR follow_up_status<>'open')
);
CREATE INDEX training_result_employee_idx
  ON hr.training_result(company_id,employee_id,updated_at DESC);

CREATE FUNCTION hr.guard_training_result_transition()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,hr AS $$
DECLARE
  session_branch uuid;
  registration_status text;
BEGIN
  IF TG_OP='INSERT' THEN
    SELECT r.status INTO registration_status FROM hr.training_registration r
      WHERE r.company_id=NEW.company_id AND r.id=NEW.registration_id
        AND r.session_id=NEW.session_id AND r.employee_id=NEW.employee_id;
    SELECT s.branch_id INTO session_branch FROM hr.training_session s
      WHERE s.company_id=NEW.company_id AND s.id=NEW.session_id;
    IF NEW.review_status<>'pending' OR NEW.reviewed_by IS NOT NULL
      OR NEW.reviewed_at IS NOT NULL OR NEW.created_by<>hr.actor_id()
      OR registration_status NOT IN ('registered','confirmed')
      OR NOT hr.employee_has_access(NEW.company_id,NEW.employee_id,'employee.read_sensitive')
      OR NOT CASE WHEN session_branch IS NULL
        THEN hr.can_access(NEW.company_id,'training.attendance')
        ELSE hr.can_access_branch(NEW.company_id,session_branch,'training.attendance') END THEN
      RAISE EXCEPTION 'training result requires an in-scope attendance actor'
        USING ERRCODE='42501';
    END IF;
    NEW.last_changed_by:=hr.actor_id();
    NEW.last_change_kind:='created';
    RETURN NEW;
  END IF;
  NEW.last_changed_by:=hr.actor_id();
  NEW.updated_at:=now();
  IF OLD.review_status<>'pending' OR NEW.version<>OLD.version+1 THEN
    RAISE EXCEPTION 'training result is already reviewed or has a stale version'
      USING ERRCODE='P0409';
  END IF;
  IF NEW.review_status<>OLD.review_status THEN
    NEW.last_change_kind:='review';
    NEW.reviewed_at:=clock_timestamp();
    IF NEW.review_status NOT IN ('approved','rejected')
      OR NEW.reviewed_by<>hr.actor_id()
      OR NEW.reviewed_by IS NOT DISTINCT FROM OLD.created_by
      OR NEW.reviewed_by IS NOT DISTINCT FROM OLD.last_changed_by
      OR NEW.reviewed_at IS NULL
      OR to_jsonb(NEW)-ARRAY['review_status','reviewed_by','reviewed_at','version','updated_at',
          'last_changed_by','last_change_kind']
        IS DISTINCT FROM
         to_jsonb(OLD)-ARRAY['review_status','reviewed_by','reviewed_at','version','updated_at',
          'last_changed_by','last_change_kind'] THEN
      RAISE EXCEPTION 'invalid training result review transition'
        USING ERRCODE='42501';
    END IF;
    SELECT s.branch_id INTO session_branch FROM hr.training_session s
      WHERE s.company_id=OLD.company_id AND s.id=OLD.session_id;
    IF NOT hr.employee_has_access(OLD.company_id,OLD.employee_id,'employee.read_sensitive')
      OR NOT CASE WHEN session_branch IS NULL
        THEN hr.can_access(OLD.company_id,'training.review')
        ELSE hr.can_access_branch(OLD.company_id,session_branch,'training.review') END THEN
      RAISE EXCEPTION 'training result reviewer is outside scope' USING ERRCODE='42501';
    END IF;
  ELSE
    SELECT s.branch_id INTO session_branch FROM hr.training_session s
      WHERE s.company_id=OLD.company_id AND s.id=OLD.session_id;
    IF NEW.reviewed_by IS DISTINCT FROM OLD.reviewed_by
      OR NEW.reviewed_at IS DISTINCT FROM OLD.reviewed_at
      OR NOT hr.employee_has_access(OLD.company_id,OLD.employee_id,'employee.read_sensitive')
      OR NOT CASE WHEN session_branch IS NULL
        THEN hr.can_access(OLD.company_id,'training.attendance')
        ELSE hr.can_access_branch(OLD.company_id,session_branch,'training.attendance') END
      OR to_jsonb(NEW)-ARRAY['attendance_status','completion_status','result_ciphertext',
          'certificate_document_id','certificate_expires_on','follow_up_ciphertext',
          'follow_up_due_on','follow_up_status','version','updated_at',
          'last_changed_by','last_change_kind']
        IS DISTINCT FROM
         to_jsonb(OLD)-ARRAY['attendance_status','completion_status','result_ciphertext',
          'certificate_document_id','certificate_expires_on','follow_up_ciphertext',
          'follow_up_due_on','follow_up_status','version','updated_at',
          'last_changed_by','last_change_kind'] THEN
      RAISE EXCEPTION 'invalid training result edit' USING ERRCODE='42501';
    END IF;
    IF ROW(NEW.attendance_status,NEW.completion_status,NEW.result_ciphertext,
        NEW.certificate_document_id,NEW.certificate_expires_on)
      IS DISTINCT FROM ROW(OLD.attendance_status,OLD.completion_status,
        OLD.result_ciphertext,OLD.certificate_document_id,OLD.certificate_expires_on)
      AND ROW(NEW.follow_up_ciphertext,NEW.follow_up_due_on,NEW.follow_up_status)
        IS NOT DISTINCT FROM ROW(OLD.follow_up_ciphertext,OLD.follow_up_due_on,OLD.follow_up_status) THEN
      NEW.last_change_kind:='attendance';
    ELSIF ROW(NEW.follow_up_ciphertext,NEW.follow_up_due_on,NEW.follow_up_status)
      IS DISTINCT FROM ROW(OLD.follow_up_ciphertext,OLD.follow_up_due_on,OLD.follow_up_status)
      AND ROW(NEW.attendance_status,NEW.completion_status,NEW.result_ciphertext,
        NEW.certificate_document_id,NEW.certificate_expires_on)
        IS NOT DISTINCT FROM ROW(OLD.attendance_status,OLD.completion_status,
          OLD.result_ciphertext,OLD.certificate_document_id,OLD.certificate_expires_on) THEN
      NEW.last_change_kind:='follow_up';
    ELSE
      RAISE EXCEPTION 'training result update must change one authorized result area'
        USING ERRCODE='42501';
    END IF;
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_training_result_transition() FROM PUBLIC;
CREATE TRIGGER training_result_transition_guard
  BEFORE INSERT OR UPDATE ON hr.training_result
  FOR EACH ROW EXECUTE FUNCTION hr.guard_training_result_transition();

-- Keep the existing employee training timeline; a session result adds one
-- linked record only when the attendance/outcome is explicitly reviewed.
ALTER TABLE hr.employee_training_record
  ADD COLUMN session_result_id uuid,
  ADD CONSTRAINT employee_training_session_result_fk
    FOREIGN KEY(company_id,employee_id,session_result_id)
      REFERENCES hr.training_result(company_id,employee_id,id);

CREATE FUNCTION hr.guard_training_legacy_result_link()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,hr AS $$
BEGIN
  IF NEW.session_result_id IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM hr.training_result r
    WHERE r.company_id=NEW.company_id AND r.employee_id=NEW.employee_id
      AND r.id=NEW.session_result_id AND r.review_status='approved') THEN
    RAISE EXCEPTION 'employee training record can link only to an approved result'
      USING ERRCODE='42501';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_training_legacy_result_link() FROM PUBLIC;
CREATE TRIGGER training_legacy_result_link_guard
  BEFORE INSERT OR UPDATE OF session_result_id,company_id,employee_id
  ON hr.employee_training_record FOR EACH ROW
  EXECUTE FUNCTION hr.guard_training_legacy_result_link();
CREATE UNIQUE INDEX employee_training_session_result_unique
  ON hr.employee_training_record(company_id,employee_id,session_result_id)
  WHERE session_result_id IS NOT NULL;

CREATE TABLE hr.training_event (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  company_id uuid NOT NULL,
  provider_id uuid,
  instructor_id uuid,
  course_id uuid,
  session_id uuid,
  registration_id uuid,
  result_id uuid,
  actor_id uuid NOT NULL REFERENCES hr.app_user(id),
  event_type text NOT NULL CHECK (event_type IN
    ('provider_created','provider_changed','instructor_created','instructor_changed',
     'course_created','course_changed',
     'session_created','session_changed','registration_invited',
     'registration_created','registration_changed','result_created',
     'attendance_recorded','result_reviewed',
     'follow_up_changed')),
  resource_version integer NOT NULL CHECK (resource_version>0),
  occurred_at timestamptz NOT NULL DEFAULT now(),
  FOREIGN KEY(company_id,provider_id)
    REFERENCES hr.training_provider(company_id,id),
  FOREIGN KEY(company_id,instructor_id)
    REFERENCES hr.training_instructor(company_id,id),
  FOREIGN KEY(company_id,course_id)
    REFERENCES hr.training_course(company_id,id),
  FOREIGN KEY(company_id,session_id)
    REFERENCES hr.training_session(company_id,id),
  FOREIGN KEY(company_id,registration_id)
    REFERENCES hr.training_registration(company_id,id),
  FOREIGN KEY(company_id,result_id)
    REFERENCES hr.training_result(company_id,id),
  CHECK (num_nonnulls(provider_id,instructor_id,course_id,session_id,
    registration_id,result_id)=1)
);
CREATE INDEX training_event_provider_idx
  ON hr.training_event(company_id,provider_id,occurred_at DESC);
CREATE INDEX training_event_instructor_idx
  ON hr.training_event(company_id,instructor_id,occurred_at DESC);
CREATE INDEX training_event_course_idx
  ON hr.training_event(company_id,course_id,occurred_at DESC);
CREATE INDEX training_event_session_idx
  ON hr.training_event(company_id,session_id,occurred_at DESC);
CREATE INDEX training_event_registration_idx
  ON hr.training_event(company_id,registration_id,occurred_at DESC);
CREATE INDEX training_event_result_idx
  ON hr.training_event(company_id,result_id,occurred_at DESC);
CREATE UNIQUE INDEX training_event_provider_version_unique
  ON hr.training_event(company_id,provider_id,resource_version)
  WHERE provider_id IS NOT NULL;
CREATE UNIQUE INDEX training_event_instructor_version_unique
  ON hr.training_event(company_id,instructor_id,resource_version)
  WHERE instructor_id IS NOT NULL;
CREATE UNIQUE INDEX training_event_course_version_unique
  ON hr.training_event(company_id,course_id,resource_version)
  WHERE course_id IS NOT NULL;
CREATE UNIQUE INDEX training_event_session_version_unique
  ON hr.training_event(company_id,session_id,resource_version)
  WHERE session_id IS NOT NULL;
CREATE UNIQUE INDEX training_event_registration_version_unique
  ON hr.training_event(company_id,registration_id,resource_version)
  WHERE registration_id IS NOT NULL;
CREATE UNIQUE INDEX training_event_result_version_unique
  ON hr.training_event(company_id,result_id,resource_version)
  WHERE result_id IS NOT NULL;

CREATE FUNCTION hr.guard_training_event_immutable()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,hr AS $$
BEGIN
  RAISE EXCEPTION 'training events are append-only' USING ERRCODE='23514';
END
$$;
REVOKE ALL ON FUNCTION hr.guard_training_event_immutable() FROM PUBLIC;
CREATE TRIGGER training_event_immutable
  BEFORE UPDATE OR DELETE ON hr.training_event
  FOR EACH ROW EXECUTE FUNCTION hr.guard_training_event_immutable();

ALTER TABLE hr.training_provider ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.training_instructor ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.training_course ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.training_session ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.training_session_instructor ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.training_registration ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.training_result ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.training_event ENABLE ROW LEVEL SECURITY;

CREATE POLICY training_provider_read ON hr.training_provider FOR SELECT
  USING (hr.can_access(company_id,'training.read')
    OR hr.can_access(company_id,'training.manage')
    OR hr.can_access(company_id,'training.review'));
CREATE POLICY training_provider_create ON hr.training_provider FOR INSERT
  WITH CHECK (hr.can_access(company_id,'training.manage')
    AND created_by=hr.actor_id());
CREATE POLICY training_provider_update ON hr.training_provider FOR UPDATE
  USING (hr.can_access(company_id,'training.manage'))
  WITH CHECK (hr.can_access(company_id,'training.manage'));
CREATE POLICY training_instructor_read ON hr.training_instructor FOR SELECT
  USING (hr.can_access(company_id,'training.read')
    OR hr.can_access(company_id,'training.manage')
    OR hr.can_access(company_id,'training.review')
    OR hr.training_can_access_any_branch(company_id,'training.read')
    OR hr.training_can_access_any_branch(company_id,'training.manage')
    OR hr.training_can_access_any_branch(company_id,'training.review'));
CREATE POLICY training_instructor_create ON hr.training_instructor FOR INSERT
  WITH CHECK (hr.can_access(company_id,'training.manage')
    AND created_by=hr.actor_id());
CREATE POLICY training_instructor_update ON hr.training_instructor FOR UPDATE
  USING (hr.can_access(company_id,'training.manage'))
  WITH CHECK (hr.can_access(company_id,'training.manage'));
CREATE POLICY training_course_read ON hr.training_course FOR SELECT
  USING (hr.can_access(company_id,'training.read')
    OR hr.can_access(company_id,'training.manage')
    OR hr.can_access(company_id,'training.review'));
CREATE POLICY training_course_create ON hr.training_course FOR INSERT
  WITH CHECK (hr.can_access(company_id,'training.manage')
    AND created_by=hr.actor_id());
CREATE POLICY training_course_update ON hr.training_course FOR UPDATE
  USING (hr.can_access(company_id,'training.manage'))
  WITH CHECK (hr.can_access(company_id,'training.manage'));

CREATE POLICY training_session_read ON hr.training_session FOR SELECT
  USING (branch_id IS NULL
    AND (hr.can_access(company_id,'training.read')
      OR hr.can_access(company_id,'training.manage')
      OR hr.can_access(company_id,'training.review')
      OR hr.can_access(company_id,'training.enroll')
      OR hr.can_access(company_id,'training.attendance'))
    OR branch_id IS NOT NULL
    AND (hr.can_access_branch(company_id,branch_id,'training.read')
      OR hr.can_access_branch(company_id,branch_id,'training.manage')
      OR hr.can_access_branch(company_id,branch_id,'training.review')
      OR hr.can_access_branch(company_id,branch_id,'training.enroll')
      OR hr.can_access_branch(company_id,branch_id,'training.attendance')));
CREATE POLICY training_session_create ON hr.training_session FOR INSERT
  WITH CHECK (created_by=hr.actor_id() AND (branch_id IS NULL
    AND hr.can_access(company_id,'training.manage')
    OR branch_id IS NOT NULL
    AND hr.can_access_branch(company_id,branch_id,'training.manage')));
CREATE POLICY training_session_update ON hr.training_session FOR UPDATE
  USING (branch_id IS NULL
    AND hr.can_access(company_id,'training.manage')
    OR branch_id IS NOT NULL
    AND hr.can_access_branch(company_id,branch_id,'training.manage'))
  WITH CHECK (branch_id IS NULL
    AND hr.can_access(company_id,'training.manage')
    OR branch_id IS NOT NULL
    AND hr.can_access_branch(company_id,branch_id,'training.manage'));
CREATE POLICY training_session_instructor_read ON hr.training_session_instructor
  FOR SELECT USING (EXISTS (SELECT 1 FROM hr.training_session s
    WHERE s.company_id=training_session_instructor.company_id
      AND s.id=training_session_instructor.session_id));
CREATE POLICY training_session_instructor_write ON hr.training_session_instructor
  FOR INSERT WITH CHECK (created_by=hr.actor_id() AND EXISTS (SELECT 1 FROM hr.training_session s
    WHERE s.company_id=training_session_instructor.company_id
      AND s.id=training_session_instructor.session_id
      AND (s.branch_id IS NULL
        AND hr.can_access(s.company_id,'training.manage')
        OR s.branch_id IS NOT NULL
        AND hr.can_access_branch(s.company_id,s.branch_id,'training.manage'))));

CREATE POLICY training_registration_read ON hr.training_registration FOR SELECT
  USING (hr.employee_has_access(company_id,employee_id,'employee.read_sensitive')
    AND EXISTS (SELECT 1 FROM hr.training_session s
      WHERE s.company_id=training_registration.company_id
        AND s.id=training_registration.session_id
        AND (s.branch_id IS NULL
          AND (hr.can_access(s.company_id,'training.read')
            OR hr.can_access(s.company_id,'training.manage')
            OR hr.can_access(s.company_id,'training.enroll')
            OR hr.can_access(s.company_id,'training.attendance')
            OR hr.can_access(s.company_id,'training.review'))
          OR s.branch_id IS NOT NULL
          AND (hr.can_access_branch(s.company_id,s.branch_id,'training.read')
            OR hr.can_access_branch(s.company_id,s.branch_id,'training.manage')
            OR hr.can_access_branch(s.company_id,s.branch_id,'training.enroll')
            OR hr.can_access_branch(s.company_id,s.branch_id,'training.attendance')
            OR hr.can_access_branch(s.company_id,s.branch_id,'training.review')))));
CREATE POLICY training_registration_create ON hr.training_registration FOR INSERT
  WITH CHECK (created_by=hr.actor_id()
    AND hr.employee_has_access(company_id,employee_id,'employee.read_sensitive')
    AND EXISTS (SELECT 1 FROM hr.training_session s
      WHERE s.company_id=training_registration.company_id
        AND s.id=training_registration.session_id
        AND (s.branch_id IS NULL
          AND hr.can_access(company_id,'training.enroll')
          OR s.branch_id IS NOT NULL
          AND hr.can_access_branch(company_id,s.branch_id,'training.enroll'))));
CREATE POLICY training_registration_update ON hr.training_registration FOR UPDATE
  USING (hr.employee_has_access(company_id,employee_id,'employee.read_sensitive')
    AND EXISTS (SELECT 1 FROM hr.training_session s
      WHERE s.company_id=training_registration.company_id
        AND s.id=training_registration.session_id
        AND (s.branch_id IS NULL
          AND hr.can_access(s.company_id,'training.enroll')
          OR s.branch_id IS NOT NULL
          AND hr.can_access_branch(s.company_id,s.branch_id,'training.enroll'))))
  WITH CHECK (hr.employee_has_access(company_id,employee_id,'employee.read_sensitive')
    AND EXISTS (SELECT 1 FROM hr.training_session s
      WHERE s.company_id=training_registration.company_id
        AND s.id=training_registration.session_id
        AND (s.branch_id IS NULL
          AND hr.can_access(s.company_id,'training.enroll')
          OR s.branch_id IS NOT NULL
          AND hr.can_access_branch(s.company_id,s.branch_id,'training.enroll'))));

CREATE POLICY training_result_read ON hr.training_result FOR SELECT
  USING (hr.employee_has_access(company_id,employee_id,'employee.read_sensitive')
    AND EXISTS (SELECT 1 FROM hr.training_session s
      WHERE s.company_id=training_result.company_id
        AND s.id=training_result.session_id
        AND (s.branch_id IS NULL
          AND (hr.can_access(s.company_id,'training.attendance')
            OR hr.can_access(s.company_id,'training.review'))
          OR s.branch_id IS NOT NULL
          AND (hr.can_access_branch(s.company_id,s.branch_id,'training.attendance')
            OR hr.can_access_branch(s.company_id,s.branch_id,'training.review')))));
CREATE POLICY training_result_create ON hr.training_result FOR INSERT
  WITH CHECK (hr.employee_has_access(company_id,employee_id,'employee.read_sensitive')
    AND EXISTS (SELECT 1 FROM hr.training_session s
      WHERE s.company_id=training_result.company_id
        AND s.id=training_result.session_id
        AND (s.branch_id IS NULL
          AND hr.can_access(s.company_id,'training.attendance')
          OR s.branch_id IS NOT NULL
          AND hr.can_access_branch(s.company_id,s.branch_id,'training.attendance'))));
CREATE POLICY training_result_update ON hr.training_result FOR UPDATE
  USING (hr.employee_has_access(company_id,employee_id,'employee.read_sensitive')
    AND EXISTS (SELECT 1 FROM hr.training_session s
      WHERE s.company_id=training_result.company_id
        AND s.id=training_result.session_id
        AND (s.branch_id IS NULL
          AND (hr.can_access(s.company_id,'training.attendance')
            OR hr.can_access(s.company_id,'training.review'))
          OR s.branch_id IS NOT NULL
          AND (hr.can_access_branch(s.company_id,s.branch_id,'training.attendance')
            OR hr.can_access_branch(s.company_id,s.branch_id,'training.review')))))
  WITH CHECK (hr.employee_has_access(company_id,employee_id,'employee.read_sensitive')
    AND EXISTS (SELECT 1 FROM hr.training_session s
      WHERE s.company_id=training_result.company_id
        AND s.id=training_result.session_id
        AND (s.branch_id IS NULL
          AND (hr.can_access(s.company_id,'training.attendance')
            OR hr.can_access(s.company_id,'training.review'))
          OR s.branch_id IS NOT NULL
          AND (hr.can_access_branch(s.company_id,s.branch_id,'training.attendance')
            OR hr.can_access_branch(s.company_id,s.branch_id,'training.review')))));
CREATE FUNCTION hr.guard_training_event_fact()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,hr AS $$
DECLARE
  actual_version integer;
  target_status text;
  target_reviewer uuid;
  target_actor uuid;
  target_created_by uuid;
  target_change_kind text;
  result_attendance text;
  result_completion text;
  target_exists boolean := false;
BEGIN
  IF NEW.actor_id<>hr.actor_id() THEN
    RAISE EXCEPTION 'training event actor must be the authenticated actor'
      USING ERRCODE='42501';
  END IF;
  NEW.occurred_at:=clock_timestamp();
  IF NEW.provider_id IS NOT NULL THEN
    IF NEW.event_type NOT IN ('provider_created','provider_changed') THEN
      RAISE EXCEPTION 'training event type does not match provider target'
        USING ERRCODE='23514';
    END IF;
    SELECT version,last_changed_by,created_by,last_change_kind
      INTO actual_version,target_actor,target_created_by,target_change_kind
      FROM hr.training_provider
      WHERE company_id=NEW.company_id AND id=NEW.provider_id;
    IF (NEW.event_type='provider_created' AND (actual_version<>1
        OR target_change_kind<>'created' OR target_created_by<>NEW.actor_id))
      OR (NEW.event_type='provider_changed' AND (actual_version<=1
        OR target_change_kind<>'changed' OR target_actor<>NEW.actor_id)) THEN
      RAISE EXCEPTION 'provider event does not match creation/version transition'
        USING ERRCODE='23514';
    END IF;
  ELSIF NEW.instructor_id IS NOT NULL THEN
    IF NEW.event_type NOT IN ('instructor_created','instructor_changed') THEN
      RAISE EXCEPTION 'training event type does not match instructor target'
        USING ERRCODE='23514';
    END IF;
    SELECT version,last_changed_by,created_by,last_change_kind
      INTO actual_version,target_actor,target_created_by,target_change_kind
      FROM hr.training_instructor
      WHERE company_id=NEW.company_id AND id=NEW.instructor_id;
    IF (NEW.event_type='instructor_created' AND (actual_version<>1
        OR target_change_kind<>'created' OR target_created_by<>NEW.actor_id))
      OR (NEW.event_type='instructor_changed' AND (actual_version<=1
        OR target_change_kind<>'changed' OR target_actor<>NEW.actor_id)) THEN
      RAISE EXCEPTION 'instructor event does not match creation/version transition'
        USING ERRCODE='23514';
    END IF;
  ELSIF NEW.course_id IS NOT NULL THEN
    IF NEW.event_type NOT IN ('course_created','course_changed') THEN
      RAISE EXCEPTION 'training event type does not match course target'
        USING ERRCODE='23514';
    END IF;
    SELECT version,last_changed_by,created_by,last_change_kind
      INTO actual_version,target_actor,target_created_by,target_change_kind
      FROM hr.training_course
      WHERE company_id=NEW.company_id AND id=NEW.course_id;
    IF (NEW.event_type='course_created' AND (actual_version<>1
        OR target_change_kind<>'created' OR target_created_by<>NEW.actor_id))
      OR (NEW.event_type='course_changed' AND (actual_version<=1
        OR target_change_kind<>'changed' OR target_actor<>NEW.actor_id)) THEN
      RAISE EXCEPTION 'course event does not match creation/version transition'
        USING ERRCODE='23514';
    END IF;
  ELSIF NEW.session_id IS NOT NULL THEN
    IF NEW.event_type NOT IN ('session_created','session_changed') THEN
      RAISE EXCEPTION 'training event type does not match session target'
        USING ERRCODE='23514';
    END IF;
    SELECT version,last_changed_by,created_by,last_change_kind
      INTO actual_version,target_actor,target_created_by,target_change_kind
      FROM hr.training_session
      WHERE company_id=NEW.company_id AND id=NEW.session_id;
    IF (NEW.event_type='session_created' AND (actual_version<>1
        OR target_change_kind<>'created' OR target_created_by<>NEW.actor_id))
      OR (NEW.event_type='session_changed' AND (actual_version<=1
        OR target_change_kind<>'changed' OR target_actor<>NEW.actor_id)) THEN
      RAISE EXCEPTION 'session event does not match creation/version transition'
        USING ERRCODE='23514';
    END IF;
  ELSIF NEW.registration_id IS NOT NULL THEN
    IF NEW.event_type NOT IN ('registration_invited','registration_created','registration_changed') THEN
      RAISE EXCEPTION 'training event type does not match registration target'
        USING ERRCODE='23514';
    END IF;
    SELECT version,status,last_changed_by,created_by,last_change_kind
      INTO actual_version,target_status,target_actor,target_created_by,target_change_kind
      FROM hr.training_registration
      WHERE company_id=NEW.company_id AND id=NEW.registration_id;
    IF (NEW.event_type='registration_invited'
        AND (actual_version<>1 OR target_status<>'invited'
          OR target_change_kind<>'invited' OR target_created_by<>NEW.actor_id))
      OR (NEW.event_type='registration_created'
        AND (actual_version<>1 OR target_status<>'registered'
          OR target_change_kind<>'created' OR target_created_by<>NEW.actor_id))
      OR (NEW.event_type='registration_changed' AND (actual_version<=1
        OR target_change_kind<>'changed' OR target_actor<>NEW.actor_id)) THEN
      RAISE EXCEPTION 'registration event does not match state/version transition'
        USING ERRCODE='23514';
    END IF;
  ELSIF NEW.result_id IS NOT NULL THEN
    IF NEW.event_type NOT IN ('result_created','attendance_recorded','result_reviewed',
      'follow_up_changed') THEN
      RAISE EXCEPTION 'training event type does not match result target'
        USING ERRCODE='23514';
    END IF;
    SELECT version,review_status,reviewed_by,attendance_status,completion_status,
      last_changed_by,created_by,last_change_kind
      INTO actual_version,target_status,target_reviewer,result_attendance,result_completion,
        target_actor,target_created_by,target_change_kind
      FROM hr.training_result
      WHERE company_id=NEW.company_id AND id=NEW.result_id;
    IF (NEW.event_type='result_created'
        AND (actual_version<>1 OR target_change_kind<>'created'
          OR target_created_by<>NEW.actor_id))
      OR (NEW.event_type='result_reviewed'
        AND (target_status='pending' OR NEW.actor_id IS DISTINCT FROM target_reviewer
          OR target_change_kind<>'review' OR target_actor<>NEW.actor_id)) THEN
      RAISE EXCEPTION 'review event does not match approved reviewer state'
        USING ERRCODE='23514';
    END IF;
    IF (NEW.event_type='attendance_recorded'
        AND (result_attendance='not_recorded' OR target_status<>'pending'
          OR target_change_kind<>'attendance' OR target_actor<>NEW.actor_id))
      OR (NEW.event_type='follow_up_changed'
        AND (target_change_kind<>'follow_up'
          OR target_actor<>NEW.actor_id)) THEN
      RAISE EXCEPTION 'result event does not match an outcome transition'
        USING ERRCODE='23514';
    END IF;
  END IF;
  target_exists := FOUND;
  IF NOT target_exists OR actual_version IS DISTINCT FROM NEW.resource_version THEN
    RAISE EXCEPTION 'training event resource version does not match target'
      USING ERRCODE='23514';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_training_event_fact() FROM PUBLIC;
CREATE TRIGGER training_event_fact_guard
  BEFORE INSERT ON hr.training_event
  FOR EACH ROW EXECUTE FUNCTION hr.guard_training_event_fact();

CREATE POLICY training_event_read ON hr.training_event FOR SELECT
  USING (
    (provider_id IS NOT NULL AND (hr.can_access(company_id,'training.read')
      OR hr.can_access(company_id,'training.review')))
    OR (instructor_id IS NOT NULL AND (hr.can_access(company_id,'training.read')
      OR hr.can_access(company_id,'training.review')))
    OR (course_id IS NOT NULL AND (hr.can_access(company_id,'training.read')
      OR hr.can_access(company_id,'training.review')))
    OR (session_id IS NOT NULL AND EXISTS (SELECT 1 FROM hr.training_session s
      WHERE s.company_id=training_event.company_id
        AND s.id=training_event.session_id
        AND (s.branch_id IS NULL
          AND (hr.can_access(company_id,'training.read')
            OR hr.can_access(company_id,'training.review'))
          OR s.branch_id IS NOT NULL
          AND (hr.can_access_branch(company_id,s.branch_id,'training.read')
            OR hr.can_access_branch(company_id,s.branch_id,'training.review')))))
    OR (registration_id IS NOT NULL AND EXISTS (
      SELECT 1 FROM hr.training_registration r
      JOIN hr.training_session s ON s.company_id=r.company_id AND s.id=r.session_id
      WHERE r.company_id=training_event.company_id
        AND r.id=training_event.registration_id
        AND hr.employee_has_access(r.company_id,r.employee_id,'employee.read_sensitive')
        AND (s.branch_id IS NULL
          AND (hr.can_access(company_id,'training.read')
            OR hr.can_access(company_id,'training.review'))
          OR s.branch_id IS NOT NULL
          AND (hr.can_access_branch(company_id,s.branch_id,'training.read')
            OR hr.can_access_branch(company_id,s.branch_id,'training.review')))))
    OR (result_id IS NOT NULL AND EXISTS (
      SELECT 1 FROM hr.training_result r
      JOIN hr.training_session s ON s.company_id=r.company_id AND s.id=r.session_id
      WHERE r.company_id=training_event.company_id
        AND r.id=training_event.result_id
        AND hr.employee_has_access(r.company_id,r.employee_id,'employee.read_sensitive')
        AND (s.branch_id IS NULL
          AND (hr.can_access(company_id,'training.read')
            OR hr.can_access(company_id,'training.review'))
          OR s.branch_id IS NOT NULL
          AND (hr.can_access_branch(company_id,s.branch_id,'training.read')
            OR hr.can_access_branch(company_id,s.branch_id,'training.review')))))
  );
CREATE POLICY training_event_append ON hr.training_event FOR INSERT
  WITH CHECK (actor_id=hr.actor_id() AND (
    ((provider_id IS NOT NULL OR instructor_id IS NOT NULL OR course_id IS NOT NULL)
      AND event_type IN ('provider_created','provider_changed',
        'instructor_created','instructor_changed','course_created','course_changed')
      AND hr.can_access(company_id,'training.manage'))
    OR (session_id IS NOT NULL
      AND event_type IN ('session_created','session_changed')
      AND EXISTS (SELECT 1 FROM hr.training_session s
        WHERE s.company_id=training_event.company_id
          AND s.id=training_event.session_id
          AND (s.branch_id IS NULL
            AND hr.can_access(s.company_id,'training.manage')
            OR s.branch_id IS NOT NULL
            AND hr.can_access_branch(s.company_id,s.branch_id,'training.manage'))))
    OR (registration_id IS NOT NULL
      AND event_type IN ('registration_invited','registration_created','registration_changed')
      AND EXISTS (SELECT 1 FROM hr.training_registration r
        JOIN hr.training_session s ON s.company_id=r.company_id AND s.id=r.session_id
        WHERE r.company_id=training_event.company_id
          AND r.id=training_event.registration_id
          AND hr.employee_has_access(r.company_id,r.employee_id,'employee.read_sensitive')
          AND (s.branch_id IS NULL
            AND hr.can_access(s.company_id,'training.enroll')
            OR s.branch_id IS NOT NULL
            AND hr.can_access_branch(s.company_id,s.branch_id,'training.enroll'))))
    OR (result_id IS NOT NULL
      AND event_type IN ('result_created','attendance_recorded','result_reviewed','follow_up_changed')
      AND EXISTS (SELECT 1 FROM hr.training_result r
        JOIN hr.training_session s ON s.company_id=r.company_id AND s.id=r.session_id
        WHERE r.company_id=training_event.company_id
          AND r.id=training_event.result_id
          AND hr.employee_has_access(r.company_id,r.employee_id,'employee.read_sensitive')
          AND ((event_type='result_reviewed'
              AND (s.branch_id IS NULL
                AND hr.can_access(s.company_id,'training.review')
                OR s.branch_id IS NOT NULL
                AND hr.can_access_branch(s.company_id,s.branch_id,'training.review')))
            OR (event_type IN ('result_created','attendance_recorded','follow_up_changed')
              AND (s.branch_id IS NULL
                AND hr.can_access(s.company_id,'training.attendance')
                OR s.branch_id IS NOT NULL
                AND hr.can_access_branch(s.company_id,s.branch_id,'training.attendance')))))))
  ));

INSERT INTO hr.role_permission(company_id,role_code,permission)
SELECT company_id,role_code,permission
FROM hr.company_role
CROSS JOIN (VALUES ('training.read'),('training.manage'),('training.enroll'),
  ('training.attendance'),('training.review'),('training.export')) AS p(permission)
WHERE role_code='administrator'
ON CONFLICT DO NOTHING;
