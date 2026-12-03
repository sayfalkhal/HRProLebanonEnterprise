CREATE TABLE hr.benefit_provider (
  company_id uuid NOT NULL REFERENCES hr.company(id),
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  code text NOT NULL CHECK (code ~ '^[A-Z0-9_-]{2,32}$'),
  name_ar text NOT NULL CHECK (length(btrim(name_ar)) BETWEEN 1 AND 160),
  name_en text NOT NULL CHECK (length(btrim(name_en)) BETWEEN 1 AND 160),
  name_fr text NOT NULL CHECK (length(btrim(name_fr)) BETWEEN 1 AND 160),
  status text NOT NULL DEFAULT 'active' CHECK (status IN ('active','archived')),
  version integer NOT NULL DEFAULT 1 CHECK (version>0),
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,id),
  UNIQUE(company_id,code)
);

CREATE TABLE hr.benefit_coverage_category (
  company_id uuid NOT NULL REFERENCES hr.company(id),
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  code text NOT NULL CHECK (code ~ '^[A-Z0-9_-]{2,32}$'),
  name_ar text NOT NULL CHECK (length(btrim(name_ar)) BETWEEN 1 AND 160),
  name_en text NOT NULL CHECK (length(btrim(name_en)) BETWEEN 1 AND 160),
  name_fr text NOT NULL CHECK (length(btrim(name_fr)) BETWEEN 1 AND 160),
  status text NOT NULL DEFAULT 'active' CHECK (status IN ('active','archived')),
  version integer NOT NULL DEFAULT 1 CHECK (version>0),
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,id),
  UNIQUE(company_id,code)
);

CREATE TABLE hr.benefit_plan (
  company_id uuid NOT NULL REFERENCES hr.company(id),
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  code text NOT NULL CHECK (code ~ '^[A-Z0-9_-]{2,32}$'),
  status text NOT NULL DEFAULT 'active' CHECK (status IN ('active','archived')),
  version integer NOT NULL DEFAULT 1 CHECK (version>0),
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,id),
  UNIQUE(company_id,code)
);

CREATE TABLE hr.benefit_plan_version (
  company_id uuid NOT NULL,
  plan_id uuid NOT NULL,
  version integer NOT NULL CHECK (version>0),
  provider_id uuid NOT NULL,
  coverage_category_id uuid NOT NULL,
  provider_name_ar text NOT NULL CHECK (length(btrim(provider_name_ar)) BETWEEN 1 AND 160),
  provider_name_en text NOT NULL CHECK (length(btrim(provider_name_en)) BETWEEN 1 AND 160),
  provider_name_fr text NOT NULL CHECK (length(btrim(provider_name_fr)) BETWEEN 1 AND 160),
  coverage_category_name_ar text NOT NULL CHECK (length(btrim(coverage_category_name_ar)) BETWEEN 1 AND 160),
  coverage_category_name_en text NOT NULL CHECK (length(btrim(coverage_category_name_en)) BETWEEN 1 AND 160),
  coverage_category_name_fr text NOT NULL CHECK (length(btrim(coverage_category_name_fr)) BETWEEN 1 AND 160),
  name_ar text NOT NULL CHECK (length(btrim(name_ar)) BETWEEN 1 AND 160),
  name_en text NOT NULL CHECK (length(btrim(name_en)) BETWEEN 1 AND 160),
  name_fr text NOT NULL CHECK (length(btrim(name_fr)) BETWEEN 1 AND 160),
  effective_from date NOT NULL,
  effective_to date,
  dependents_required boolean NOT NULL DEFAULT false,
  employee_contribution_minor bigint CHECK (employee_contribution_minor>=0),
  employer_contribution_minor bigint CHECK (employer_contribution_minor>=0),
  currency text CHECK (currency ~ '^[A-Z]{3}$'),
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,plan_id,version),
  FOREIGN KEY(company_id,plan_id) REFERENCES hr.benefit_plan(company_id,id),
  FOREIGN KEY(company_id,provider_id) REFERENCES hr.benefit_provider(company_id,id),
  FOREIGN KEY(company_id,coverage_category_id)
    REFERENCES hr.benefit_coverage_category(company_id,id),
  CHECK (effective_to IS NULL OR effective_to>=effective_from),
  CHECK ((employee_contribution_minor IS NULL AND employer_contribution_minor IS NULL
      AND currency IS NULL)
    OR ((employee_contribution_minor IS NOT NULL OR employer_contribution_minor IS NOT NULL)
      AND currency IS NOT NULL))
);

CREATE INDEX benefit_plan_version_effective_idx
  ON hr.benefit_plan_version(company_id,plan_id,effective_from DESC,version DESC);

CREATE TABLE hr.employee_benefit_enrollment (
  company_id uuid NOT NULL,
  employee_id uuid NOT NULL,
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  status text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending','active','ended')),
  version integer NOT NULL DEFAULT 1 CHECK (version>0),
  ended_on date,
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,employee_id,id),
  FOREIGN KEY(company_id,employee_id) REFERENCES hr.employee(company_id,id),
  CHECK ((status='ended' AND ended_on IS NOT NULL) OR
    (status<>'ended' AND ended_on IS NULL))
);

CREATE INDEX employee_benefit_enrollment_status_idx
  ON hr.employee_benefit_enrollment(company_id,employee_id,status,created_at DESC);

CREATE TABLE hr.employee_benefit_enrollment_revision (
  company_id uuid NOT NULL,
  employee_id uuid NOT NULL,
  enrollment_id uuid NOT NULL,
  revision_no integer NOT NULL CHECK (revision_no>0),
  plan_id uuid NOT NULL,
  plan_version integer NOT NULL,
  effective_from date NOT NULL,
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,employee_id,enrollment_id,revision_no),
  FOREIGN KEY(company_id,employee_id,enrollment_id)
    REFERENCES hr.employee_benefit_enrollment(company_id,employee_id,id),
  FOREIGN KEY(company_id,plan_id,plan_version)
    REFERENCES hr.benefit_plan_version(company_id,plan_id,version)
);

CREATE INDEX employee_benefit_revision_effective_idx
  ON hr.employee_benefit_enrollment_revision(
    company_id,employee_id,enrollment_id,effective_from DESC,revision_no DESC);

CREATE TABLE hr.employee_benefit_enrollment_dependents (
  company_id uuid NOT NULL,
  employee_id uuid NOT NULL,
  enrollment_id uuid NOT NULL,
  revision_no integer NOT NULL,
  payload_ciphertext bytea NOT NULL
    CHECK (octet_length(payload_ciphertext) BETWEEN 30 AND 65536),
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,employee_id,enrollment_id,revision_no),
  FOREIGN KEY(company_id,employee_id,enrollment_id,revision_no)
    REFERENCES hr.employee_benefit_enrollment_revision(
      company_id,employee_id,enrollment_id,revision_no)
);

CREATE TABLE hr.employee_benefit_enrollment_document (
  company_id uuid NOT NULL,
  employee_id uuid NOT NULL,
  enrollment_id uuid NOT NULL,
  revision_no integer NOT NULL,
  document_id uuid NOT NULL,
  linked_by uuid NOT NULL REFERENCES hr.app_user(id),
  linked_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,employee_id,enrollment_id,revision_no,document_id),
  FOREIGN KEY(company_id,employee_id,enrollment_id,revision_no)
    REFERENCES hr.employee_benefit_enrollment_revision(
      company_id,employee_id,enrollment_id,revision_no),
  FOREIGN KEY(company_id,employee_id,document_id)
    REFERENCES hr.employee_document(company_id,employee_id,id)
);

CREATE INDEX employee_benefit_document_idx
  ON hr.employee_benefit_enrollment_document(company_id,employee_id,document_id);

CREATE TABLE hr.employee_benefit_enrollment_history (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  company_id uuid NOT NULL,
  employee_id uuid NOT NULL,
  enrollment_id uuid NOT NULL,
  user_id uuid NOT NULL REFERENCES hr.app_user(id),
  action text NOT NULL CHECK (action IN ('requested','activated','ended','revised')),
  version integer NOT NULL CHECK (version>0),
  effective_on date NOT NULL,
  payload_ciphertext bytea NOT NULL
    CHECK (octet_length(payload_ciphertext) BETWEEN 30 AND 8192),
  occurred_at timestamptz NOT NULL DEFAULT now(),
  FOREIGN KEY(company_id,employee_id,enrollment_id)
    REFERENCES hr.employee_benefit_enrollment(company_id,employee_id,id)
);

CREATE INDEX employee_benefit_history_timeline_idx
  ON hr.employee_benefit_enrollment_history(company_id,employee_id,enrollment_id,id DESC);

CREATE FUNCTION hr.benefit_employee_has_access(
  p_company uuid,p_employee uuid,p_permission text
) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
  SELECT hr.employee_has_access(p_company,p_employee,p_permission)
    AND hr.employee_has_access(p_company,p_employee,'employee.read_sensitive')
    AND (hr.employee_has_access(p_company,p_employee,'employee.read')
      OR hr.employee_has_access(p_company,p_employee,'employee.manage'))
$$;
REVOKE ALL ON FUNCTION hr.benefit_employee_has_access(uuid,uuid,text) FROM PUBLIC;

CREATE FUNCTION hr.benefit_catalog_access(p_company uuid)
RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE branch_id uuid;
BEGIN
  branch_id := nullif(current_setting('hr.benefit_branch_id',true),'')::uuid;
  IF branch_id IS NOT NULL
     AND NOT hr.attendance_branch_is_active(p_company,branch_id) THEN
    RETURN false;
  END IF;
  IF hr.can_access(p_company,'benefit.catalog.manage')
     OR hr.can_access(p_company,'benefit.enroll')
     OR hr.can_access(p_company,'benefit.review')
     OR hr.can_access(p_company,'benefit.export') THEN
    RETURN true;
  END IF;
  IF branch_id IS NULL THEN RETURN false; END IF;
  RETURN hr.can_access_branch(p_company,branch_id,'benefit.enroll')
    OR hr.can_access_branch(p_company,branch_id,'benefit.review')
    OR hr.can_access_branch(p_company,branch_id,'benefit.export');
END
$$;
REVOKE ALL ON FUNCTION hr.benefit_catalog_access(uuid) FROM PUBLIC;

ALTER TABLE hr.benefit_provider ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.benefit_coverage_category ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.benefit_plan ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.benefit_plan_version ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.employee_benefit_enrollment ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.employee_benefit_enrollment_revision ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.employee_benefit_enrollment_dependents ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.employee_benefit_enrollment_document ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.employee_benefit_enrollment_history ENABLE ROW LEVEL SECURITY;

CREATE POLICY benefit_provider_read ON hr.benefit_provider FOR SELECT
  USING (hr.benefit_catalog_access(company_id));
CREATE POLICY benefit_provider_insert ON hr.benefit_provider FOR INSERT
  WITH CHECK (hr.can_access(company_id,'benefit.catalog.manage')
    AND created_by=hr.actor_id());
CREATE POLICY benefit_provider_update ON hr.benefit_provider FOR UPDATE
  USING (hr.can_access(company_id,'benefit.catalog.manage'))
  WITH CHECK (hr.can_access(company_id,'benefit.catalog.manage'));

CREATE POLICY benefit_category_read ON hr.benefit_coverage_category FOR SELECT
  USING (hr.benefit_catalog_access(company_id));
CREATE POLICY benefit_category_insert ON hr.benefit_coverage_category FOR INSERT
  WITH CHECK (hr.can_access(company_id,'benefit.catalog.manage')
    AND created_by=hr.actor_id());
CREATE POLICY benefit_category_update ON hr.benefit_coverage_category FOR UPDATE
  USING (hr.can_access(company_id,'benefit.catalog.manage'))
  WITH CHECK (hr.can_access(company_id,'benefit.catalog.manage'));

CREATE POLICY benefit_plan_read ON hr.benefit_plan FOR SELECT
  USING (hr.benefit_catalog_access(company_id));
CREATE POLICY benefit_plan_insert ON hr.benefit_plan FOR INSERT
  WITH CHECK (hr.can_access(company_id,'benefit.catalog.manage')
    AND created_by=hr.actor_id());
CREATE POLICY benefit_plan_update ON hr.benefit_plan FOR UPDATE
  USING (hr.can_access(company_id,'benefit.catalog.manage'))
  WITH CHECK (hr.can_access(company_id,'benefit.catalog.manage'));

CREATE POLICY benefit_plan_version_read ON hr.benefit_plan_version FOR SELECT
  USING (hr.benefit_catalog_access(company_id));
CREATE POLICY benefit_plan_version_insert ON hr.benefit_plan_version FOR INSERT
  WITH CHECK (hr.can_access(company_id,'benefit.catalog.manage')
    AND created_by=hr.actor_id());

CREATE POLICY employee_benefit_read ON hr.employee_benefit_enrollment FOR SELECT
  USING (hr.benefit_employee_has_access(company_id,employee_id,'employee.read_sensitive'));
CREATE POLICY employee_benefit_insert ON hr.employee_benefit_enrollment FOR INSERT
  WITH CHECK (hr.benefit_employee_has_access(company_id,employee_id,'benefit.enroll')
    AND created_by=hr.actor_id());
CREATE POLICY employee_benefit_update ON hr.employee_benefit_enrollment FOR UPDATE
  USING (hr.benefit_employee_has_access(company_id,employee_id,'benefit.review'))
  WITH CHECK (hr.benefit_employee_has_access(company_id,employee_id,'benefit.review'));

CREATE POLICY employee_benefit_revision_read
  ON hr.employee_benefit_enrollment_revision FOR SELECT
  USING (hr.benefit_employee_has_access(company_id,employee_id,'employee.read_sensitive'));
CREATE POLICY employee_benefit_revision_insert
  ON hr.employee_benefit_enrollment_revision FOR INSERT
  WITH CHECK ((hr.benefit_employee_has_access(company_id,employee_id,'benefit.enroll')
      OR hr.benefit_employee_has_access(company_id,employee_id,'benefit.review'))
    AND created_by=hr.actor_id());

CREATE POLICY employee_benefit_dependents_read
  ON hr.employee_benefit_enrollment_dependents FOR SELECT
  USING (hr.benefit_employee_has_access(company_id,employee_id,'benefit.review'));
CREATE POLICY employee_benefit_dependents_insert
  ON hr.employee_benefit_enrollment_dependents FOR INSERT
  WITH CHECK ((hr.benefit_employee_has_access(company_id,employee_id,'benefit.enroll')
      OR hr.benefit_employee_has_access(company_id,employee_id,'benefit.review'))
    AND created_by=hr.actor_id());

CREATE POLICY employee_benefit_document_read
  ON hr.employee_benefit_enrollment_document FOR SELECT
  USING (hr.benefit_employee_has_access(company_id,employee_id,'benefit.review'));
CREATE POLICY employee_benefit_document_insert
  ON hr.employee_benefit_enrollment_document FOR INSERT
  WITH CHECK ((hr.benefit_employee_has_access(company_id,employee_id,'benefit.enroll')
      OR hr.benefit_employee_has_access(company_id,employee_id,'benefit.review'))
    AND linked_by=hr.actor_id());

CREATE POLICY employee_benefit_history_read
  ON hr.employee_benefit_enrollment_history FOR SELECT
  USING (hr.benefit_employee_has_access(company_id,employee_id,'employee.read_sensitive'));
CREATE POLICY employee_benefit_history_append
  ON hr.employee_benefit_enrollment_history FOR INSERT
  WITH CHECK (user_id=hr.actor_id()
    AND CASE action
      WHEN 'requested' THEN
        hr.benefit_employee_has_access(company_id,employee_id,'benefit.enroll')
      WHEN 'revised' THEN
        hr.benefit_employee_has_access(company_id,employee_id,'benefit.review')
      ELSE
        hr.benefit_employee_has_access(company_id,employee_id,'benefit.review')
    END);

CREATE FUNCTION hr.guard_employee_benefit_enrollment()
RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,hr AS $$
BEGIN
  IF TG_OP='INSERT' THEN
    IF NEW.status IS DISTINCT FROM 'pending' OR NEW.version IS DISTINCT FROM 1
       OR NEW.ended_on IS NOT NULL OR NEW.created_by IS DISTINCT FROM hr.actor_id() THEN
      RAISE EXCEPTION 'benefit enrollment must start pending'
        USING ERRCODE='P0409';
    END IF;
    RETURN NEW;
  END IF;
  IF NEW.company_id IS DISTINCT FROM OLD.company_id
     OR NEW.employee_id IS DISTINCT FROM OLD.employee_id
     OR NEW.id IS DISTINCT FROM OLD.id
     OR NEW.created_by IS DISTINCT FROM OLD.created_by
     OR NEW.created_at IS DISTINCT FROM OLD.created_at
     OR NEW.version IS DISTINCT FROM OLD.version+1 THEN
    RAISE EXCEPTION 'invalid benefit enrollment update'
      USING ERRCODE='P0409';
  END IF;
  IF OLD.status='pending' AND NEW.status='active' AND NEW.ended_on IS NULL THEN
    IF OLD.created_by=hr.actor_id() THEN
      RAISE EXCEPTION 'benefit requester cannot review own enrollment'
        USING ERRCODE='P0409';
    END IF;
  ELSIF OLD.status='active' AND NEW.status='active'
     AND NEW.ended_on IS NULL AND NEW.updated_at>OLD.updated_at
     AND EXISTS (
       SELECT 1
       FROM hr.employee_benefit_enrollment_revision revision
       WHERE revision.company_id=OLD.company_id
         AND revision.employee_id=OLD.employee_id
         AND revision.enrollment_id=OLD.id
         AND revision.created_by=hr.actor_id()
         AND revision.created_at>OLD.updated_at
         AND revision.revision_no=(
           SELECT max(latest.revision_no)
           FROM hr.employee_benefit_enrollment_revision latest
           WHERE latest.company_id=OLD.company_id
             AND latest.employee_id=OLD.employee_id
             AND latest.enrollment_id=OLD.id
         )
     ) THEN
    NULL;
  ELSIF OLD.status='active' AND NEW.status='ended' AND NEW.ended_on IS NOT NULL THEN
    NULL;
  ELSE
    RAISE EXCEPTION 'invalid benefit enrollment transition'
      USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_employee_benefit_enrollment() FROM PUBLIC;

CREATE TRIGGER employee_benefit_enrollment_guard
BEFORE INSERT OR UPDATE ON hr.employee_benefit_enrollment
FOR EACH ROW EXECUTE FUNCTION hr.guard_employee_benefit_enrollment();

CREATE FUNCTION hr.seed_benefit_roles(p_company uuid)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
BEGIN
  INSERT INTO hr.company_role(company_id,role_code,title) VALUES
    (p_company,'benefit_catalog_admin','Benefits catalog administrator'),
    (p_company,'benefit_enroller','Benefits enroller'),
    (p_company,'benefit_reviewer','Benefits reviewer'),
    (p_company,'benefit_exporter','Benefits exporter')
  ON CONFLICT (company_id,role_code) DO NOTHING;
  INSERT INTO hr.role_permission(company_id,role_code,permission) VALUES
    (p_company,'benefit_catalog_admin','benefit.catalog.manage'),
    (p_company,'benefit_enroller','benefit.enroll'),
    (p_company,'benefit_reviewer','benefit.review'),
    (p_company,'benefit_exporter','benefit.export')
  ON CONFLICT (company_id,role_code,permission) DO NOTHING;
END
$$;
REVOKE ALL ON FUNCTION hr.seed_benefit_roles(uuid) FROM PUBLIC;

CREATE FUNCTION hr.seed_benefit_roles_after_company_insert()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
BEGIN
  PERFORM hr.seed_benefit_roles(NEW.id);
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.seed_benefit_roles_after_company_insert() FROM PUBLIC;
CREATE TRIGGER company_seed_benefit_roles
AFTER INSERT ON hr.company
FOR EACH ROW EXECUTE FUNCTION hr.seed_benefit_roles_after_company_insert();

SELECT hr.seed_benefit_roles(id) FROM hr.company;
