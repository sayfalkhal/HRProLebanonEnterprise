-- F47 company fleet foundation. This migration is intentionally ordered after 115.
INSERT INTO hr.role_permission(company_id,role_code,permission)
SELECT r.company_id,r.role_code,p.permission
FROM hr.company_role r
CROSS JOIN (VALUES ('fleet.read'),('fleet.manage'),('fleet.review'),('fleet.export')) AS p(permission)
WHERE r.role_code='administrator'
ON CONFLICT DO NOTHING;

CREATE OR REPLACE FUNCTION hr.seed_administrator_permissions()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,hr AS $$
BEGIN
  IF NEW.role_code='administrator' THEN
    INSERT INTO hr.role_permission(company_id,role_code,permission) VALUES
      (NEW.company_id,NEW.role_code,'organization.read'),
      (NEW.company_id,NEW.role_code,'organization.manage'),
      (NEW.company_id,NEW.role_code,'employee.read'),
      (NEW.company_id,NEW.role_code,'employee.manage'),
      (NEW.company_id,NEW.role_code,'employee.read_sensitive'),
      (NEW.company_id,NEW.role_code,'fleet.read'),
      (NEW.company_id,NEW.role_code,'fleet.manage'),
      (NEW.company_id,NEW.role_code,'fleet.review'),
      (NEW.company_id,NEW.role_code,'fleet.export')
    ON CONFLICT DO NOTHING;
  END IF;
  RETURN NEW;
END
$$;

CREATE TABLE hr.fleet_vehicle (
  id uuid PRIMARY KEY,
  company_id uuid NOT NULL REFERENCES hr.company(id),
  branch_id uuid,
  branch_scope_id uuid GENERATED ALWAYS AS (COALESCE(branch_id,'00000000-0000-0000-0000-000000000000'::uuid)) STORED,
  vehicle_type text NOT NULL CHECK (vehicle_type ~ '^[a-z][a-z0-9_-]{0,39}$'),
  make text NOT NULL CHECK (length(trim(make)) BETWEEN 1 AND 100),
  model text NOT NULL CHECK (length(trim(model)) BETWEEN 1 AND 100),
  year integer CHECK (year BETWEEN 1886 AND 2200),
  vin text CHECK (vin IS NULL OR (vin=trim(vin) AND length(trim(vin)) BETWEEN 1 AND 80)),
  plate text CHECK (plate IS NULL OR (plate=trim(plate) AND length(trim(plate)) BETWEEN 1 AND 40)),
  status text NOT NULL CHECK (status IN ('active','inactive','disposed','maintenance')),
  odometer_km bigint NOT NULL CHECK (odometer_km >= 0),
  acquired_on date,
  license_expires_on date,
  insurance_expires_on date,
  version integer NOT NULL DEFAULT 1 CHECK (version > 0),
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  last_changed_by uuid NOT NULL REFERENCES hr.app_user(id) DEFAULT hr.actor_id(),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(company_id,id),
  UNIQUE(company_id,id,branch_scope_id),
  CHECK (version<>1 OR last_changed_by=created_by),
  CHECK (branch_id IS NULL OR branch_id<>'00000000-0000-0000-0000-000000000000'::uuid),
  FOREIGN KEY(company_id,branch_id) REFERENCES hr.branch(company_id,id)
);
CREATE UNIQUE INDEX fleet_vehicle_vin_unique ON hr.fleet_vehicle(company_id,upper(regexp_replace(vin,'[[:space:]]','','g')))
  WHERE vin IS NOT NULL;
CREATE UNIQUE INDEX fleet_vehicle_plate_unique ON hr.fleet_vehicle(company_id,upper(regexp_replace(plate,'[[:space:]]','','g')))
  WHERE plate IS NOT NULL;
CREATE INDEX fleet_vehicle_scope_status_idx ON hr.fleet_vehicle(company_id,branch_id,status);

CREATE FUNCTION hr.fleet_vehicle_update_guard()
RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF TG_OP='DELETE' OR NEW.version<>OLD.version+1 OR NEW.id<>OLD.id
    OR NEW.company_id<>OLD.company_id OR NEW.branch_id IS DISTINCT FROM OLD.branch_id
    OR NEW.odometer_km<OLD.odometer_km
    OR NEW.created_by<>OLD.created_by OR NEW.last_changed_by IS DISTINCT FROM hr.actor_id()
    OR NEW.created_at<>OLD.created_at THEN
    RAISE EXCEPTION 'invalid fleet vehicle mutation' USING ERRCODE='55000';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.fleet_vehicle_update_guard() FROM PUBLIC;
CREATE TRIGGER fleet_vehicle_update_guard BEFORE UPDATE OR DELETE ON hr.fleet_vehicle
FOR EACH ROW EXECUTE FUNCTION hr.fleet_vehicle_update_guard();

CREATE TABLE hr.fleet_assignment (
  id uuid PRIMARY KEY,
  company_id uuid NOT NULL,
  branch_id uuid,
  branch_scope_id uuid GENERATED ALWAYS AS (COALESCE(branch_id,'00000000-0000-0000-0000-000000000000'::uuid)) STORED,
  vehicle_id uuid NOT NULL,
  employee_id uuid NOT NULL,
  assigned_on date NOT NULL,
  expected_return_on date,
  returned_on date,
  odometer_start_km bigint NOT NULL CHECK (odometer_start_km >= 0),
  odometer_end_km bigint CHECK (odometer_end_km IS NULL OR odometer_end_km >= odometer_start_km),
  condition_on_return text CHECK (condition_on_return IS NULL OR condition_on_return IN ('good','damaged','needs_service')),
  note text NOT NULL DEFAULT '' CHECK (length(note) <= 1000),
  status text NOT NULL DEFAULT 'active' CHECK (status IN ('active','returned')),
  version integer NOT NULL DEFAULT 1 CHECK (version > 0),
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  last_changed_by uuid NOT NULL REFERENCES hr.app_user(id) DEFAULT hr.actor_id(),
  created_at timestamptz NOT NULL DEFAULT now(),
  FOREIGN KEY(company_id,vehicle_id,branch_scope_id) REFERENCES hr.fleet_vehicle(company_id,id,branch_scope_id),
  FOREIGN KEY(company_id,employee_id) REFERENCES hr.employee(company_id,id),
  FOREIGN KEY(company_id,branch_id) REFERENCES hr.branch(company_id,id),
  CHECK ((status='active' AND returned_on IS NULL AND odometer_end_km IS NULL AND condition_on_return IS NULL)
      OR (status='returned' AND returned_on IS NOT NULL AND odometer_end_km IS NOT NULL AND condition_on_return IS NOT NULL)),
  CHECK (expected_return_on IS NULL OR expected_return_on>=assigned_on),
  CHECK (returned_on IS NULL OR returned_on>=assigned_on),
  UNIQUE(company_id,id),
  CHECK (version<>1 OR last_changed_by=created_by),
  CHECK (branch_id IS NULL OR branch_id<>'00000000-0000-0000-0000-000000000000'::uuid)
);
CREATE UNIQUE INDEX fleet_assignment_one_open_vehicle ON hr.fleet_assignment(company_id,vehicle_id) WHERE status='active';
CREATE INDEX fleet_assignment_employee_dates_idx ON hr.fleet_assignment(company_id,employee_id,assigned_on,returned_on);

CREATE FUNCTION hr.fleet_assignment_no_overlap()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE lock_key bigint; vehicle_branch uuid; employee_branch uuid;
BEGIN
  FOR lock_key IN
    SELECT hashtextextended(scope_key,0) FROM (VALUES
      ('employee:'||NEW.company_id::text||':'||NEW.employee_id::text),
      ('vehicle:'||NEW.company_id::text||':'||NEW.vehicle_id::text)
    ) scopes(scope_key) ORDER BY 1
  LOOP
    PERFORM pg_advisory_xact_lock(lock_key);
  END LOOP;
  SELECT v.branch_id INTO vehicle_branch FROM hr.fleet_vehicle v
    WHERE v.company_id=NEW.company_id AND v.id=NEW.vehicle_id FOR SHARE;
  SELECT e.branch_id INTO employee_branch FROM hr.employee e
    WHERE e.company_id=NEW.company_id AND e.id=NEW.employee_id FOR SHARE;
  IF vehicle_branch IS NOT NULL AND employee_branch IS DISTINCT FROM vehicle_branch THEN
    RAISE EXCEPTION 'employee and vehicle branch differ' USING ERRCODE='P0409';
  END IF;
  IF EXISTS (
    SELECT 1 FROM hr.fleet_assignment a
    WHERE a.company_id=NEW.company_id AND (a.employee_id=NEW.employee_id OR a.vehicle_id=NEW.vehicle_id)
      AND a.id IS DISTINCT FROM NEW.id
      AND a.assigned_on<=COALESCE(NEW.returned_on,'infinity'::date)
      AND NEW.assigned_on<=COALESCE(a.returned_on,'infinity'::date)
  ) THEN RAISE EXCEPTION 'overlapping fleet assignment' USING ERRCODE='P0409'; END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.fleet_assignment_no_overlap() FROM PUBLIC;
CREATE TRIGGER fleet_assignment_overlap_guard BEFORE INSERT OR UPDATE OF employee_id,assigned_on,returned_on
  ON hr.fleet_assignment FOR EACH ROW EXECUTE FUNCTION hr.fleet_assignment_no_overlap();

CREATE FUNCTION hr.fleet_assignment_return_guard()
RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF TG_OP='DELETE' OR OLD.status<>'active' OR NEW.status<>'returned'
    OR NEW.version<>OLD.version+1
    OR NEW.last_changed_by IS DISTINCT FROM hr.actor_id()
    OR (to_jsonb(NEW)-ARRAY['status','returned_on','odometer_end_km','condition_on_return','note','version','last_changed_by'])
      IS DISTINCT FROM
       (to_jsonb(OLD)-ARRAY['status','returned_on','odometer_end_km','condition_on_return','note','version','last_changed_by']) THEN
    RAISE EXCEPTION 'fleet assignments may only be returned' USING ERRCODE='55000';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.fleet_assignment_return_guard() FROM PUBLIC;
CREATE TRIGGER fleet_assignment_return_guard BEFORE UPDATE OR DELETE ON hr.fleet_assignment
FOR EACH ROW EXECUTE FUNCTION hr.fleet_assignment_return_guard();

CREATE TABLE hr.fleet_service_record (
  id uuid PRIMARY KEY,
  company_id uuid NOT NULL,
  branch_id uuid,
  branch_scope_id uuid GENERATED ALWAYS AS (COALESCE(branch_id,'00000000-0000-0000-0000-000000000000'::uuid)) STORED,
  vehicle_id uuid NOT NULL,
  service_type text NOT NULL CHECK (service_type IN ('maintenance','repair','inspection')),
  status text NOT NULL CHECK (status IN ('scheduled','completed','cancelled')),
  scheduled_on date NOT NULL,
  completed_on date,
  due_on date,
  vendor text CHECK (vendor IS NULL OR length(vendor) <= 160),
  reference text CHECK (reference IS NULL OR length(reference) <= 160),
  odometer_km bigint NOT NULL CHECK (odometer_km >= 0),
  cost numeric CHECK (cost IS NULL OR cost >= 0),
  currency text CHECK (currency IS NULL OR currency ~ '^[A-Z]{3}$'),
  note text NOT NULL DEFAULT '' CHECK (length(note) <= 2000),
  attachment_refs uuid[] NOT NULL DEFAULT '{}',
  corrects_record_id uuid,
  version integer NOT NULL DEFAULT 1 CHECK (version > 0),
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  FOREIGN KEY(company_id,vehicle_id,branch_scope_id) REFERENCES hr.fleet_vehicle(company_id,id,branch_scope_id),
  FOREIGN KEY(company_id,branch_id) REFERENCES hr.branch(company_id,id),
  FOREIGN KEY(company_id,vehicle_id,corrects_record_id) REFERENCES hr.fleet_service_record(company_id,vehicle_id,id),
  UNIQUE(company_id,id),
  UNIQUE(company_id,vehicle_id,id),
  CHECK (branch_id IS NULL OR branch_id<>'00000000-0000-0000-0000-000000000000'::uuid),
  CHECK (cardinality(attachment_refs) <= 10),
  CHECK ((cost IS NULL)=(currency IS NULL))
);
CREATE INDEX fleet_service_vehicle_date_idx ON hr.fleet_service_record(company_id,vehicle_id,scheduled_on DESC);
-- A correction chain must be linear per original and vehicle. Without this,
-- two correction children make the effective record ambiguous in reports.
CREATE UNIQUE INDEX fleet_service_one_correction_child_idx
  ON hr.fleet_service_record(company_id,vehicle_id,corrects_record_id)
  WHERE corrects_record_id IS NOT NULL;

CREATE TABLE hr.fleet_expense_record (
  id uuid PRIMARY KEY,
  company_id uuid NOT NULL,
  branch_id uuid,
  branch_scope_id uuid GENERATED ALWAYS AS (COALESCE(branch_id,'00000000-0000-0000-0000-000000000000'::uuid)) STORED,
  vehicle_id uuid NOT NULL,
  expense_type text NOT NULL CHECK (expense_type IN ('fuel','expense')),
  occurred_on date NOT NULL,
  vendor text CHECK (vendor IS NULL OR length(vendor) <= 160),
  reference text CHECK (reference IS NULL OR length(reference) <= 160),
  odometer_km bigint CHECK (odometer_km IS NULL OR odometer_km >= 0),
  amount numeric NOT NULL CHECK (amount >= 0),
  currency text NOT NULL CHECK (currency ~ '^[A-Z]{3}$'),
  note text NOT NULL DEFAULT '' CHECK (length(note) <= 2000),
  attachment_refs uuid[] NOT NULL DEFAULT '{}',
  corrects_record_id uuid,
  version integer NOT NULL DEFAULT 1 CHECK (version > 0),
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  FOREIGN KEY(company_id,vehicle_id,branch_scope_id) REFERENCES hr.fleet_vehicle(company_id,id,branch_scope_id),
  FOREIGN KEY(company_id,branch_id) REFERENCES hr.branch(company_id,id),
  FOREIGN KEY(company_id,vehicle_id,corrects_record_id) REFERENCES hr.fleet_expense_record(company_id,vehicle_id,id),
  UNIQUE(company_id,id),
  UNIQUE(company_id,vehicle_id,id),
  CHECK (branch_id IS NULL OR branch_id<>'00000000-0000-0000-0000-000000000000'::uuid),
  CHECK (cardinality(attachment_refs) <= 10)
);
CREATE INDEX fleet_expense_vehicle_date_idx ON hr.fleet_expense_record(company_id,vehicle_id,occurred_on DESC);
-- Keep expense corrections linear too, so report exclusion never forks into
-- multiple competing replacements for the same source record.
CREATE UNIQUE INDEX fleet_expense_one_correction_child_idx
  ON hr.fleet_expense_record(company_id,vehicle_id,corrects_record_id)
  WHERE corrects_record_id IS NOT NULL;

CREATE TABLE hr.fleet_event (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  company_id uuid NOT NULL,
  branch_id uuid,
  resource_type text NOT NULL CHECK(resource_type IN ('vehicle','assignment','service_record','expense_record')),
  resource_id uuid NOT NULL,
  action text NOT NULL,
  version integer NOT NULL CHECK(version > 0),
  details jsonb NOT NULL DEFAULT '{}',
  user_id uuid NOT NULL REFERENCES hr.app_user(id),
  occurred_at timestamptz NOT NULL DEFAULT now(),
  FOREIGN KEY(company_id,branch_id) REFERENCES hr.branch(company_id,id),
  UNIQUE(company_id,resource_type,resource_id,version)
);
CREATE INDEX fleet_event_resource_idx ON hr.fleet_event(company_id,resource_type,resource_id,occurred_at);

CREATE FUNCTION hr.fleet_event_fact_guard()
RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
  target_count integer;
  target_branch uuid;
  target_version integer;
  target_action text;
  target_details jsonb;
  target_actor uuid;
BEGIN
  IF NEW.user_id IS DISTINCT FROM hr.actor_id() OR jsonb_typeof(NEW.details)<>'object' THEN
    RAISE EXCEPTION 'invalid fleet event actor or details' USING ERRCODE='55000';
  END IF;
  NEW.occurred_at:=clock_timestamp();

  SELECT count(*) INTO target_count FROM (
    SELECT 'vehicle'::text AS resource_type FROM hr.fleet_vehicle
      WHERE company_id=NEW.company_id AND id=NEW.resource_id
    UNION ALL
    SELECT 'assignment'::text FROM hr.fleet_assignment
      WHERE company_id=NEW.company_id AND id=NEW.resource_id
    UNION ALL
    SELECT 'service_record'::text FROM hr.fleet_service_record
      WHERE company_id=NEW.company_id AND id=NEW.resource_id
    UNION ALL
    SELECT 'expense_record'::text FROM hr.fleet_expense_record
      WHERE company_id=NEW.company_id AND id=NEW.resource_id
  ) targets;
  IF target_count<>1 THEN
    RAISE EXCEPTION 'fleet event must target exactly one record' USING ERRCODE='23514';
  END IF;

  CASE NEW.resource_type
    WHEN 'vehicle' THEN
      SELECT branch_id,version,
        CASE WHEN version=1 THEN 'created' ELSE 'updated' END,
        CASE WHEN version=1 THEN jsonb_build_object('vehicle_type',vehicle_type)
          ELSE '{}'::jsonb END,
        CASE WHEN version=1 THEN created_by ELSE last_changed_by END
      INTO target_branch,target_version,target_action,target_details,target_actor
      FROM hr.fleet_vehicle WHERE company_id=NEW.company_id AND id=NEW.resource_id;
    WHEN 'assignment' THEN
      SELECT branch_id,version,
        CASE WHEN version=1 AND status='active' THEN 'assigned'
          WHEN version=2 AND status='returned' THEN 'returned' ELSE NULL END,
        CASE WHEN version=1 THEN jsonb_build_object(
          'assigned_on',assigned_on::text,'expected_return_on',expected_return_on::text)
          WHEN version=2 THEN jsonb_build_object(
            'returned_on',returned_on::text,'odometer_end_km',odometer_end_km,
            'condition_on_return',condition_on_return)
          ELSE NULL END,
        CASE WHEN version=1 THEN created_by ELSE last_changed_by END
      INTO target_branch,target_version,target_action,target_details,target_actor
      FROM hr.fleet_assignment WHERE company_id=NEW.company_id AND id=NEW.resource_id;
    WHEN 'service_record' THEN
      SELECT branch_id,version,CASE WHEN version=1 THEN 'created' ELSE NULL END,'{}'::jsonb,created_by
      INTO target_branch,target_version,target_action,target_details,target_actor
      FROM hr.fleet_service_record WHERE company_id=NEW.company_id AND id=NEW.resource_id;
    WHEN 'expense_record' THEN
      SELECT branch_id,version,CASE WHEN version=1 THEN 'created' ELSE NULL END,'{}'::jsonb,created_by
      INTO target_branch,target_version,target_action,target_details,target_actor
      FROM hr.fleet_expense_record WHERE company_id=NEW.company_id AND id=NEW.resource_id;
    ELSE
      RAISE EXCEPTION 'invalid fleet event resource type' USING ERRCODE='23514';
  END CASE;

  IF target_version IS DISTINCT FROM NEW.version
    OR target_branch IS DISTINCT FROM NEW.branch_id
    OR target_action IS DISTINCT FROM NEW.action
    OR target_actor IS DISTINCT FROM NEW.user_id THEN
    RAISE EXCEPTION 'fleet event does not match target fact' USING ERRCODE='23514';
  END IF;
  IF target_details IS DISTINCT FROM NEW.details THEN
    RAISE EXCEPTION 'fleet event details do not match target fact' USING ERRCODE='23514';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.fleet_event_fact_guard() FROM PUBLIC;
CREATE TRIGGER fleet_event_fact_guard BEFORE INSERT ON hr.fleet_event
FOR EACH ROW EXECUTE FUNCTION hr.fleet_event_fact_guard();

CREATE FUNCTION hr.fleet_append_only()
RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  RAISE EXCEPTION 'fleet history is append only' USING ERRCODE='55000';
END
$$;
REVOKE ALL ON FUNCTION hr.fleet_append_only() FROM PUBLIC;
CREATE TRIGGER fleet_service_record_append_only BEFORE UPDATE OR DELETE ON hr.fleet_service_record
FOR EACH ROW EXECUTE FUNCTION hr.fleet_append_only();
CREATE TRIGGER fleet_expense_record_append_only BEFORE UPDATE OR DELETE ON hr.fleet_expense_record
FOR EACH ROW EXECUTE FUNCTION hr.fleet_append_only();
CREATE TRIGGER fleet_event_append_only BEFORE UPDATE OR DELETE ON hr.fleet_event
FOR EACH ROW EXECUTE FUNCTION hr.fleet_append_only();

ALTER TABLE hr.fleet_vehicle ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.fleet_assignment ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.fleet_service_record ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.fleet_expense_record ENABLE ROW LEVEL SECURITY;
ALTER TABLE hr.fleet_event ENABLE ROW LEVEL SECURITY;

CREATE FUNCTION hr.fleet_scope_access(p_company uuid,p_branch uuid,p_permission text)
RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER AS $$
  SELECT CASE WHEN p_branch IS NULL THEN hr.can_access(p_company,p_permission)
    ELSE hr.can_access_branch(p_company,p_branch,p_permission) END
$$;
REVOKE ALL ON FUNCTION hr.fleet_scope_access(uuid,uuid,text) FROM PUBLIC;

CREATE FUNCTION hr.fleet_has_read_scope(p_company uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
  SELECT hr.can_access(p_company,'fleet.read') OR EXISTS (
    SELECT 1 FROM hr.branch b WHERE b.company_id=p_company AND b.archived_at IS NULL
      AND hr.can_access_branch(p_company,b.id,'fleet.read'))
$$;
REVOKE ALL ON FUNCTION hr.fleet_has_read_scope(uuid) FROM PUBLIC;

CREATE FUNCTION hr.fleet_vehicle_scope(p_company uuid,p_vehicle uuid)
RETURNS TABLE(branch_id uuid,accessible boolean)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
  SELECT v.branch_id,
    true
  FROM hr.fleet_vehicle v WHERE v.company_id=p_company AND v.id=p_vehicle
    AND (hr.fleet_scope_access(v.company_id,v.branch_id,'fleet.read')
      OR hr.fleet_scope_access(v.company_id,v.branch_id,'fleet.review')
      OR hr.fleet_scope_access(v.company_id,v.branch_id,'fleet.manage'))
$$;

CREATE FUNCTION hr.fleet_vehicle_history(p_company uuid,p_vehicle uuid)
RETURNS TABLE(id bigint,resource_type text,resource_id uuid,action text,version integer,
  details jsonb,user_id uuid,occurred_at timestamptz)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE scoped_branch uuid;
BEGIN
  SELECT v.branch_id INTO scoped_branch FROM hr.fleet_vehicle v
    WHERE v.company_id=p_company AND v.id=p_vehicle;
  IF NOT FOUND OR NOT (CASE WHEN scoped_branch IS NULL THEN hr.can_access(p_company,'fleet.read')
      ELSE hr.fleet_scope_access(p_company,scoped_branch,'fleet.read')
        OR hr.can_access(p_company,'fleet.review') END) THEN
    RAISE EXCEPTION 'fleet history scope denied' USING ERRCODE='42501';
  END IF;
  RETURN QUERY SELECT e.id,e.resource_type,e.resource_id,e.action,e.version,e.details,e.user_id,e.occurred_at
    FROM hr.fleet_event e WHERE e.company_id=p_company AND e.branch_id IS NOT DISTINCT FROM scoped_branch
      AND ((e.resource_type='vehicle' AND e.resource_id=p_vehicle) OR e.resource_id IN (
        SELECT a.id FROM hr.fleet_assignment a WHERE a.company_id=p_company AND a.vehicle_id=p_vehicle
        UNION SELECT s.id FROM hr.fleet_service_record s WHERE s.company_id=p_company AND s.vehicle_id=p_vehicle
        UNION SELECT x.id FROM hr.fleet_expense_record x WHERE x.company_id=p_company AND x.vehicle_id=p_vehicle))
    ORDER BY e.occurred_at,e.id;
END
$$;

CREATE FUNCTION hr.fleet_vehicle_report(p_company uuid,p_branch uuid,p_from date,p_to date)
RETURNS TABLE(vehicle_id uuid,status text,odometer_km bigint,alerts text[])
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
BEGIN
  IF NOT (CASE WHEN p_branch IS NULL THEN hr.can_access(p_company,'fleet.read')
      ELSE hr.fleet_scope_access(p_company,p_branch,'fleet.read') OR hr.fleet_scope_access(p_company,p_branch,'fleet.review') END) THEN
    RAISE EXCEPTION 'fleet report scope denied' USING ERRCODE='42501';
  END IF;
  RETURN QUERY SELECT v.id,v.status,v.odometer_km,
    ARRAY_REMOVE(ARRAY[
      CASE WHEN v.license_expires_on IS NOT NULL AND v.license_expires_on<=current_date+30 THEN 'license_expiry' END,
      CASE WHEN v.insurance_expires_on IS NOT NULL AND v.insurance_expires_on<=current_date+30 THEN 'insurance_expiry' END,
      CASE WHEN EXISTS(SELECT 1 FROM hr.fleet_service_record s WHERE s.company_id=v.company_id AND s.vehicle_id=v.id
        AND s.status='scheduled' AND s.due_on<=current_date+30) THEN 'service_due' END],NULL)
    FROM hr.fleet_vehicle v WHERE v.company_id=p_company AND (p_branch IS NULL OR v.branch_id=p_branch)
    ORDER BY v.id LIMIT 500;
END
$$;

CREATE FUNCTION hr.fleet_currency_summary(p_company uuid,p_branch uuid,p_from date,p_to date)
RETURNS TABLE(currency text,service_cost text,expense_cost text,vehicle_count integer)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
BEGIN
  IF NOT (CASE WHEN p_branch IS NULL THEN hr.can_access(p_company,'fleet.read')
      ELSE hr.fleet_scope_access(p_company,p_branch,'fleet.read') OR hr.fleet_scope_access(p_company,p_branch,'fleet.review') END) THEN
    RAISE EXCEPTION 'fleet report scope denied' USING ERRCODE='42501';
  END IF;
  RETURN QUERY SELECT grouped.currency,sum(grouped.service_cost)::text,sum(grouped.expense_cost)::text,count(*)::integer
  FROM (
    SELECT amount_rows.currency,amount_rows.vehicle_id,sum(amount_rows.service_cost) AS service_cost,
      sum(amount_rows.expense_cost) AS expense_cost
    FROM (
      SELECT s.currency,s.vehicle_id,s.cost AS service_cost,0::numeric AS expense_cost
      FROM hr.fleet_service_record s WHERE s.company_id=p_company AND (p_branch IS NULL OR s.branch_id=p_branch)
        AND s.currency IS NOT NULL AND s.status='completed'
        AND NOT EXISTS (SELECT 1 FROM hr.fleet_service_record replacement
          WHERE replacement.company_id=s.company_id AND replacement.vehicle_id=s.vehicle_id
            AND replacement.corrects_record_id=s.id)
        AND (p_from IS NULL OR COALESCE(s.completed_on,s.scheduled_on)>=p_from)
        AND (p_to IS NULL OR COALESCE(s.completed_on,s.scheduled_on)<=p_to)
      UNION ALL
      SELECT x.currency,x.vehicle_id,0::numeric,x.amount FROM hr.fleet_expense_record x
      WHERE x.company_id=p_company AND (p_branch IS NULL OR x.branch_id=p_branch)
        AND NOT EXISTS (SELECT 1 FROM hr.fleet_expense_record replacement
          WHERE replacement.company_id=x.company_id AND replacement.vehicle_id=x.vehicle_id
            AND replacement.corrects_record_id=x.id)
        AND (p_from IS NULL OR x.occurred_on>=p_from) AND (p_to IS NULL OR x.occurred_on<=p_to)
    ) amount_rows GROUP BY amount_rows.currency,amount_rows.vehicle_id
  ) grouped GROUP BY grouped.currency ORDER BY grouped.currency;
END
$$;

REVOKE ALL ON FUNCTION hr.fleet_vehicle_scope(uuid,uuid),hr.fleet_vehicle_history(uuid,uuid),
  hr.fleet_vehicle_report(uuid,uuid,date,date),hr.fleet_currency_summary(uuid,uuid,date,date) FROM PUBLIC;

CREATE POLICY fleet_vehicle_read ON hr.fleet_vehicle FOR SELECT USING
  (hr.fleet_scope_access(company_id,branch_id,'fleet.read') OR hr.fleet_scope_access(company_id,branch_id,'fleet.manage'));
CREATE POLICY fleet_vehicle_create ON hr.fleet_vehicle FOR INSERT WITH CHECK
  (hr.fleet_scope_access(company_id,branch_id,'fleet.manage') AND created_by=hr.actor_id() AND version=1);
CREATE POLICY fleet_vehicle_update ON hr.fleet_vehicle FOR UPDATE
  USING (hr.fleet_scope_access(company_id,branch_id,'fleet.manage'))
  WITH CHECK (hr.fleet_scope_access(company_id,branch_id,'fleet.manage'));

CREATE POLICY fleet_assignment_read ON hr.fleet_assignment FOR SELECT USING
  (hr.fleet_scope_access(company_id,branch_id,'fleet.read') OR hr.fleet_scope_access(company_id,branch_id,'fleet.manage'));
CREATE POLICY fleet_assignment_create ON hr.fleet_assignment FOR INSERT WITH CHECK
  (hr.fleet_scope_access(company_id,branch_id,'fleet.manage') AND created_by=hr.actor_id() AND version=1);
CREATE POLICY fleet_assignment_update ON hr.fleet_assignment FOR UPDATE
  USING (hr.fleet_scope_access(company_id,branch_id,'fleet.manage'))
  WITH CHECK (hr.fleet_scope_access(company_id,branch_id,'fleet.manage'));

CREATE POLICY fleet_service_read ON hr.fleet_service_record FOR SELECT USING
  (hr.fleet_scope_access(company_id,branch_id,'fleet.read') OR hr.fleet_scope_access(company_id,branch_id,'fleet.manage'));
CREATE POLICY fleet_service_create ON hr.fleet_service_record FOR INSERT WITH CHECK
  (hr.fleet_scope_access(company_id,branch_id,'fleet.manage') AND created_by=hr.actor_id() AND version=1);
CREATE POLICY fleet_expense_read ON hr.fleet_expense_record FOR SELECT USING
  (hr.fleet_scope_access(company_id,branch_id,'fleet.read') OR hr.fleet_scope_access(company_id,branch_id,'fleet.manage'));
CREATE POLICY fleet_expense_create ON hr.fleet_expense_record FOR INSERT WITH CHECK
  (hr.fleet_scope_access(company_id,branch_id,'fleet.manage') AND created_by=hr.actor_id() AND version=1);
CREATE POLICY fleet_event_read ON hr.fleet_event FOR SELECT USING
  (hr.fleet_scope_access(company_id,branch_id,'fleet.read'));
CREATE POLICY fleet_event_append ON hr.fleet_event FOR INSERT WITH CHECK
  (hr.fleet_scope_access(company_id,branch_id,'fleet.manage') AND user_id=hr.actor_id());

REVOKE UPDATE,DELETE ON hr.fleet_event,hr.fleet_service_record,hr.fleet_expense_record FROM PUBLIC;
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='hrpro_api') THEN
    EXECUTE 'GRANT SELECT,INSERT,UPDATE ON hr.fleet_vehicle,hr.fleet_assignment TO hrpro_api';
    EXECUTE 'GRANT SELECT,INSERT ON hr.fleet_service_record,hr.fleet_expense_record,hr.fleet_event TO hrpro_api';
    EXECUTE 'GRANT USAGE,SELECT ON SEQUENCE hr.fleet_event_id_seq TO hrpro_api';
    EXECUTE 'GRANT EXECUTE ON FUNCTION hr.fleet_scope_access(uuid,uuid,text) TO hrpro_api';
    EXECUTE 'GRANT EXECUTE ON FUNCTION hr.fleet_has_read_scope(uuid) TO hrpro_api';
    EXECUTE 'GRANT EXECUTE ON FUNCTION hr.fleet_vehicle_scope(uuid,uuid), hr.fleet_vehicle_history(uuid,uuid), hr.fleet_vehicle_report(uuid,uuid,date,date), hr.fleet_currency_summary(uuid,uuid,date,date) TO hrpro_api';
    EXECUTE 'REVOKE UPDATE,DELETE ON hr.fleet_event,hr.fleet_service_record,hr.fleet_expense_record FROM hrpro_api';
  END IF;
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='hr_dev_api') THEN
    EXECUTE 'GRANT SELECT,INSERT,UPDATE ON hr.fleet_vehicle,hr.fleet_assignment TO hr_dev_api';
    EXECUTE 'GRANT SELECT,INSERT ON hr.fleet_service_record,hr.fleet_expense_record,hr.fleet_event TO hr_dev_api';
    EXECUTE 'GRANT USAGE,SELECT ON SEQUENCE hr.fleet_event_id_seq TO hr_dev_api';
    EXECUTE 'GRANT EXECUTE ON FUNCTION hr.fleet_scope_access(uuid,uuid,text) TO hr_dev_api';
    EXECUTE 'GRANT EXECUTE ON FUNCTION hr.fleet_has_read_scope(uuid) TO hr_dev_api';
    EXECUTE 'GRANT EXECUTE ON FUNCTION hr.fleet_vehicle_scope(uuid,uuid), hr.fleet_vehicle_history(uuid,uuid), hr.fleet_vehicle_report(uuid,uuid,date,date), hr.fleet_currency_summary(uuid,uuid,date,date) TO hr_dev_api';
    EXECUTE 'REVOKE UPDATE,DELETE ON hr.fleet_event,hr.fleet_service_record,hr.fleet_expense_record FROM hr_dev_api';
  END IF;
END
$$;
