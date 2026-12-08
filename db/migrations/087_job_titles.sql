CREATE TABLE hr.job_title (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES hr.company(id),
  code text NOT NULL CHECK (code ~ '^[A-Z0-9_-]{2,20}$'),
  name_ar text NOT NULL CHECK (length(trim(name_ar)) BETWEEN 1 AND 160),
  name_en text NOT NULL CHECK (length(trim(name_en)) BETWEEN 1 AND 160),
  name_fr text NOT NULL CHECK (length(trim(name_fr)) BETWEEN 1 AND 160),
  version integer NOT NULL DEFAULT 1 CHECK (version > 0),
  archived_at timestamptz,
  UNIQUE(company_id,id),
  UNIQUE(company_id,code)
);
ALTER TABLE hr.job_title ENABLE ROW LEVEL SECURITY;
CREATE POLICY job_title_read ON hr.job_title FOR SELECT USING (
  hr.can_access(company_id,'employee.read') OR
  hr.can_access(company_id,'employee.manage'));
CREATE POLICY job_title_create ON hr.job_title FOR INSERT WITH CHECK (
  hr.can_access(company_id,'employee.manage') AND version=1 AND archived_at IS NULL);
CREATE POLICY job_title_edit ON hr.job_title FOR UPDATE USING (
  hr.can_access(company_id,'employee.manage') AND archived_at IS NULL)
  WITH CHECK (hr.can_access(company_id,'employee.manage'));

CREATE TABLE hr.employee_job_title_assignment (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL,
  employee_id uuid NOT NULL,
  job_title_id uuid NOT NULL,
  title_code text NOT NULL CHECK (title_code ~ '^[A-Z0-9_-]{2,20}$'),
  name_ar text NOT NULL CHECK (length(trim(name_ar)) BETWEEN 1 AND 160),
  name_en text NOT NULL CHECK (length(trim(name_en)) BETWEEN 1 AND 160),
  name_fr text NOT NULL CHECK (length(trim(name_fr)) BETWEEN 1 AND 160),
  effective_from date NOT NULL,
  employee_version integer NOT NULL CHECK (employee_version > 0),
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(company_id,id),
  UNIQUE(company_id,employee_id,effective_from),
  FOREIGN KEY(company_id,employee_id) REFERENCES hr.employee(company_id,id),
  FOREIGN KEY(company_id,job_title_id) REFERENCES hr.job_title(company_id,id)
);
CREATE INDEX employee_job_title_timeline_idx
  ON hr.employee_job_title_assignment(company_id,employee_id,effective_from DESC,created_at DESC);
ALTER TABLE hr.employee_job_title_assignment ENABLE ROW LEVEL SECURITY;
CREATE POLICY employee_job_title_assignment_read ON hr.employee_job_title_assignment
  FOR SELECT USING (
    hr.can_access(company_id,'employee.read') OR
    hr.can_access(company_id,'employee.manage'));
CREATE POLICY employee_job_title_assignment_append ON hr.employee_job_title_assignment
  FOR INSERT WITH CHECK (
    hr.can_access(company_id,'employee.manage') AND created_by=hr.actor_id());

CREATE FUNCTION hr.guard_employee_job_title_assignment()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE
  title_archived timestamptz;
  employee_archived timestamptz;
BEGIN
  IF TG_OP='INSERT' THEN
    SELECT archived_at INTO title_archived FROM hr.job_title
      WHERE company_id=NEW.company_id AND id=NEW.job_title_id FOR SHARE;
    IF NOT FOUND OR title_archived IS NOT NULL THEN
      RAISE EXCEPTION 'job title is unavailable' USING ERRCODE='P0409';
    END IF;
    SELECT archived_at INTO employee_archived FROM hr.employee
      WHERE company_id=NEW.company_id AND id=NEW.employee_id FOR SHARE;
    IF NOT FOUND OR employee_archived IS NOT NULL THEN
      RAISE EXCEPTION 'employee is unavailable' USING ERRCODE='P0409';
    END IF;
    RETURN NEW;
  END IF;
  RAISE EXCEPTION 'job title assignments are immutable' USING ERRCODE='P0409';
END
$$;
REVOKE ALL ON FUNCTION hr.guard_employee_job_title_assignment() FROM PUBLIC;
CREATE TRIGGER employee_job_title_assignment_guard
  BEFORE INSERT OR UPDATE OR DELETE ON hr.employee_job_title_assignment
  FOR EACH ROW EXECUTE FUNCTION hr.guard_employee_job_title_assignment();

