-- F42 per-claim limits. This is additive to the already-integrated claim
-- workflow in migration 120. Every new review cycle captures its limit
-- decision; prior cycles remain unchanged and may have a NULL snapshot.

CREATE TABLE hr.expense_claim_limit_policy (
  company_id uuid NOT NULL,
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  branch_id uuid,
  category_id uuid NOT NULL,
  currency text NOT NULL CHECK (currency ~ '^[A-Z]{3}$'),
  job_title_id uuid,
  effective_from date NOT NULL,
  effective_to date,
  limit_kind text NOT NULL CHECK (limit_kind IN ('maximum','unlimited')),
  maximum_amount numeric,
  active boolean NOT NULL,
  version integer NOT NULL CHECK (version>0),
  operation_id uuid NOT NULL,
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  updated_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,id),
  FOREIGN KEY(company_id,branch_id) REFERENCES hr.branch(company_id,id),
  FOREIGN KEY(company_id,category_id) REFERENCES hr.expense_claim_category(company_id,id),
  FOREIGN KEY(company_id,job_title_id) REFERENCES hr.job_title(company_id,id),
  CHECK (effective_to IS NULL OR effective_to>=effective_from),
  CHECK ((limit_kind='maximum' AND maximum_amount IS NOT NULL AND maximum_amount>=0)
      AND maximum_amount::text NOT IN ('NaN','Infinity','-Infinity'))
      OR (limit_kind='unlimited' AND maximum_amount IS NULL))
);

-- Keep one authored policy per rule start while allowing disjoint effective
-- windows for one target. The guard below serializes and rejects overlaps.
CREATE UNIQUE INDEX expense_claim_limit_company_general_start_idx
  ON hr.expense_claim_limit_policy(company_id,category_id,currency,effective_from)
  WHERE branch_id IS NULL AND job_title_id IS NULL;
CREATE UNIQUE INDEX expense_claim_limit_company_title_start_idx
  ON hr.expense_claim_limit_policy(company_id,category_id,currency,job_title_id,effective_from)
  WHERE branch_id IS NULL AND job_title_id IS NOT NULL;
CREATE UNIQUE INDEX expense_claim_limit_branch_general_start_idx
  ON hr.expense_claim_limit_policy(company_id,branch_id,category_id,currency,effective_from)
  WHERE branch_id IS NOT NULL AND job_title_id IS NULL;
CREATE UNIQUE INDEX expense_claim_limit_branch_title_start_idx
  ON hr.expense_claim_limit_policy(company_id,branch_id,category_id,currency,job_title_id,effective_from)
  WHERE branch_id IS NOT NULL AND job_title_id IS NOT NULL;
CREATE INDEX expense_claim_limit_effective_lookup_idx
  ON hr.expense_claim_limit_policy(company_id,branch_id,category_id,currency,active,effective_from);

ALTER TABLE hr.expense_claim_config_event
  DROP CONSTRAINT expense_claim_config_event_resource_type_check;
ALTER TABLE hr.expense_claim_config_event
  ADD CONSTRAINT expense_claim_config_event_resource_type_check
  CHECK (resource_type IN ('category','currency','review_policy','limit_policy'));

ALTER TABLE hr.expense_claim_review_cycle
  ADD COLUMN limit_policy_id uuid,
  ADD COLUMN limit_policy_version integer,
  ADD COLUMN limit_kind text,
  ADD COLUMN limit_amount numeric,
  ADD COLUMN limit_match_kind text,
  ADD COLUMN limit_job_title_id uuid,
  ADD COLUMN limit_effective_on date,
  ADD CONSTRAINT expense_claim_cycle_limit_policy_fk
    FOREIGN KEY(company_id,limit_policy_id)
    REFERENCES hr.expense_claim_limit_policy(company_id,id),
  ADD CONSTRAINT expense_claim_cycle_limit_title_fk
    FOREIGN KEY(company_id,limit_job_title_id)
    REFERENCES hr.job_title(company_id,id),
  ADD CONSTRAINT expense_claim_cycle_limit_snapshot_check CHECK (
    (limit_policy_id IS NULL AND limit_policy_version IS NULL AND limit_kind IS NULL
      AND limit_amount IS NULL AND limit_match_kind IS NULL
      AND limit_job_title_id IS NULL AND limit_effective_on IS NULL)
    OR
    (limit_policy_id IS NOT NULL AND limit_policy_version>0
      AND limit_kind IN ('maximum','unlimited')
      AND limit_match_kind IN ('general','job_title')
      AND limit_effective_on IS NOT NULL
      AND ((limit_kind='maximum' AND limit_amount IS NOT NULL AND limit_amount>=0)
        OR (limit_kind='unlimited' AND limit_amount IS NULL))
      AND ((limit_match_kind='general' AND limit_job_title_id IS NULL)
        OR (limit_match_kind='job_title' AND limit_job_title_id IS NOT NULL)))
  );

CREATE OR REPLACE FUNCTION hr.guard_expense_claim_config_event()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE current_version integer;
BEGIN
  IF NEW.actor_id IS DISTINCT FROM hr.actor_id()
      OR NEW.operation_id IS DISTINCT FROM NULLIF(current_setting('hr.operation_id',true),'')::uuid THEN
    RAISE EXCEPTION 'expense config event actor/operation mismatch' USING ERRCODE='P0409';
  END IF;
  IF NEW.resource_type='category' THEN
    SELECT version INTO current_version FROM hr.expense_claim_category
      WHERE company_id=NEW.company_id AND id=NEW.resource_id;
  ELSIF NEW.resource_type='currency' THEN
    SELECT version INTO current_version FROM hr.expense_claim_currency
      WHERE company_id=NEW.company_id AND id=NEW.resource_id;
  ELSIF NEW.resource_type='review_policy' THEN
    SELECT version INTO current_version FROM hr.expense_claim_review_policy
      WHERE company_id=NEW.company_id AND id=NEW.resource_id;
  ELSE
    SELECT version INTO current_version FROM hr.expense_claim_limit_policy
      WHERE company_id=NEW.company_id AND id=NEW.resource_id;
  END IF;
  IF current_version IS DISTINCT FROM NEW.version THEN
    RAISE EXCEPTION 'expense config event version mismatch' USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;

CREATE OR REPLACE FUNCTION hr.ensure_expense_claim_config_event()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE resource text; resource_identifier uuid; resource_version integer;
BEGIN
  resource:=CASE TG_TABLE_NAME
    WHEN 'expense_claim_category' THEN 'category'
    WHEN 'expense_claim_currency' THEN 'currency'
    WHEN 'expense_claim_review_policy' THEN 'review_policy'
    ELSE 'limit_policy' END;
  resource_identifier:=NEW.id;
  resource_version:=NEW.version;
  IF NOT EXISTS (SELECT 1 FROM hr.expense_claim_config_event e
      WHERE e.company_id=NEW.company_id AND e.resource_type=resource
        AND e.resource_id=resource_identifier AND e.version=resource_version) THEN
    RAISE EXCEPTION 'expense configuration update requires config event' USING ERRCODE='P0409';
  END IF;
  RETURN NULL;
END
$$;
CREATE CONSTRAINT TRIGGER expense_claim_limit_event_presence
  AFTER INSERT OR UPDATE ON hr.expense_claim_limit_policy DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW EXECUTE FUNCTION hr.ensure_expense_claim_config_event();

CREATE FUNCTION hr.guard_expense_claim_limit_policy()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE
  category_branch uuid;
  currency_branch uuid;
  title_archived timestamptz;
  current_actor uuid;
  scope_lock bigint;
BEGIN
  current_actor:=hr.actor_id();
  IF current_actor IS NULL OR NEW.updated_by IS DISTINCT FROM current_actor
      OR NEW.operation_id IS DISTINCT FROM NULLIF(current_setting('hr.operation_id',true),'')::uuid THEN
    RAISE EXCEPTION 'expense limit policy actor, version, or identity mismatch' USING ERRCODE='P0409';
  END IF;
  IF TG_OP='INSERT' THEN
    IF NEW.created_by IS DISTINCT FROM current_actor OR NEW.version<>1 THEN
      RAISE EXCEPTION 'expense limit policy create provenance mismatch' USING ERRCODE='P0409';
    END IF;
    NEW.created_at:=transaction_timestamp();
    NEW.updated_at:=transaction_timestamp();
  ELSIF NEW.version IS DISTINCT FROM OLD.version+1
      OR NEW.company_id IS DISTINCT FROM OLD.company_id
      OR NEW.id IS DISTINCT FROM OLD.id
      OR NEW.branch_id IS DISTINCT FROM OLD.branch_id
      OR NEW.category_id IS DISTINCT FROM OLD.category_id
      OR NEW.currency IS DISTINCT FROM OLD.currency
      OR NEW.job_title_id IS DISTINCT FROM OLD.job_title_id
      OR NEW.created_by IS DISTINCT FROM OLD.created_by
      OR NEW.created_at IS DISTINCT FROM OLD.created_at THEN
    RAISE EXCEPTION 'expense limit policy identity/version mismatch' USING ERRCODE='P0409';
  ELSE
    NEW.updated_at:=transaction_timestamp();
  END IF;
  IF NOT hr.expense_claim_config_access(NEW.company_id,NEW.branch_id) THEN
    RAISE EXCEPTION 'expense limit policy scope denied' USING ERRCODE='42501';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended(concat_ws('|',NEW.company_id::text,
    COALESCE(NEW.branch_id::text,'<company>'),NEW.category_id::text,NEW.currency),124));

  SELECT branch_id INTO category_branch FROM hr.expense_claim_category
    WHERE company_id=NEW.company_id AND id=NEW.category_id FOR SHARE;
  IF NOT FOUND OR category_branch IS DISTINCT FROM NEW.branch_id THEN
    RAISE EXCEPTION 'expense limit category scope mismatch' USING ERRCODE='P0409';
  END IF;
  SELECT branch_id INTO currency_branch FROM hr.expense_claim_currency
    WHERE company_id=NEW.company_id AND currency=NEW.currency
      AND branch_id IS NOT DISTINCT FROM NEW.branch_id FOR SHARE;
  IF NOT FOUND OR currency_branch IS DISTINCT FROM NEW.branch_id THEN
    RAISE EXCEPTION 'expense limit currency scope mismatch' USING ERRCODE='P0409';
  END IF;
  IF NEW.job_title_id IS NOT NULL THEN
    SELECT archived_at INTO title_archived FROM hr.job_title
      WHERE company_id=NEW.company_id AND id=NEW.job_title_id FOR SHARE;
    IF NOT FOUND OR title_archived IS NOT NULL THEN
      RAISE EXCEPTION 'expense limit job title unavailable' USING ERRCODE='P0409';
    END IF;
  END IF;

  IF NEW.active AND EXISTS (
    SELECT 1 FROM hr.expense_claim_limit_policy p
    WHERE p.company_id=NEW.company_id AND p.id IS DISTINCT FROM NEW.id
      AND p.branch_id IS NOT DISTINCT FROM NEW.branch_id
      AND p.category_id=NEW.category_id AND p.currency=NEW.currency
      AND p.job_title_id IS NOT DISTINCT FROM NEW.job_title_id AND p.active
      AND daterange(p.effective_from,p.effective_to,'[]')
        && daterange(NEW.effective_from,NEW.effective_to,'[]')
  ) THEN
    RAISE EXCEPTION 'overlapping expense limit policy windows' USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_expense_claim_limit_policy() FROM PUBLIC;
CREATE TRIGGER expense_claim_limit_policy_guard
  BEFORE INSERT OR UPDATE ON hr.expense_claim_limit_policy
  FOR EACH ROW EXECUTE FUNCTION hr.guard_expense_claim_limit_policy();

CREATE FUNCTION hr.update_expense_claim_limit_policy(
  p_company uuid,p_branch uuid,p_id uuid,p_version integer,
  p_effective_from date,p_effective_to date,p_limit_kind text,
  p_maximum_amount numeric,p_active boolean
) RETURNS TABLE(id uuid,branch_id uuid,category_id uuid,currency text,
  job_title_id uuid,effective_from date,effective_to date,limit_kind text,
  maximum_amount numeric,active boolean,version integer)
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE rule_category uuid; rule_currency text;
BEGIN
  IF hr.actor_id() IS NULL OR NOT hr.expense_claim_config_access(p_company,p_branch) THEN
    RAISE EXCEPTION 'expense limit policy scope denied' USING ERRCODE='42501';
  END IF;
  SELECT p.category_id,p.currency INTO rule_category,rule_currency
    FROM hr.expense_claim_limit_policy p
    WHERE p.company_id=p_company AND p.id=p_id
      AND p.branch_id IS NOT DISTINCT FROM p_branch;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'expense limit policy version conflict' USING ERRCODE='P0409';
  END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended(concat_ws('|',p_company::text,
    COALESCE(p_branch::text,'<company>'),rule_category::text,rule_currency),124));
  RETURN QUERY UPDATE hr.expense_claim_limit_policy p
    SET effective_from=p_effective_from,effective_to=p_effective_to,
      limit_kind=p_limit_kind,maximum_amount=p_maximum_amount,active=p_active,
      version=p.version+1,operation_id=NULLIF(current_setting('hr.operation_id',true),'')::uuid,
      updated_by=hr.actor_id(),updated_at=transaction_timestamp()
    WHERE p.company_id=p_company AND p.id=p_id
      AND p.branch_id IS NOT DISTINCT FROM p_branch AND p.version=p_version
    RETURNING p.id,p.branch_id,p.category_id,p.currency,p.job_title_id,
      p.effective_from,p.effective_to,p.limit_kind,p.maximum_amount,p.active,p.version;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'expense limit policy version conflict' USING ERRCODE='P0409';
  END IF;
END
$$;
REVOKE ALL ON FUNCTION hr.update_expense_claim_limit_policy(
  uuid,uuid,uuid,integer,date,date,text,numeric,boolean) FROM PUBLIC;

CREATE FUNCTION hr.resolve_expense_claim_limit()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE
  claim_amount numeric;
  claim_category uuid;
  claim_currency text;
  current_job_title uuid;
  title_archived timestamptz;
  selected_count integer;
  selected_policy hr.expense_claim_limit_policy%ROWTYPE;
  match_kind text;
BEGIN
  SELECT r.amount,r.category_id,r.currency INTO claim_amount,claim_category,claim_currency
  FROM hr.expense_claim_revision r
  WHERE r.company_id=NEW.company_id AND r.employee_id=NEW.employee_id
    AND r.claim_id=NEW.claim_id AND r.revision=NEW.revision;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'expense claim revision unavailable' USING ERRCODE='P0409';
  END IF;

  PERFORM 1 FROM hr.employee e WHERE e.company_id=NEW.company_id
    AND e.id=NEW.employee_id AND e.archived_at IS NULL FOR SHARE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'expense claim employee unavailable' USING ERRCODE='42501';
  END IF;
  SELECT assignment.job_title_id INTO current_job_title
  FROM (SELECT a.job_title_id FROM hr.employee_job_title_assignment a
    WHERE a.company_id=NEW.company_id AND a.employee_id=NEW.employee_id
      AND a.effective_from<=CURRENT_DATE
    ORDER BY a.effective_from DESC,a.created_at DESC,a.id DESC LIMIT 1) assignment
  ;
  IF current_job_title IS NOT NULL THEN
    SELECT archived_at INTO title_archived FROM hr.job_title
      WHERE company_id=NEW.company_id AND id=current_job_title FOR SHARE;
    IF NOT FOUND OR title_archived IS NOT NULL THEN current_job_title:=NULL; END IF;
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended(concat_ws('|',NEW.company_id::text,
    COALESCE(NEW.branch_id::text,'<company>'),claim_category::text,claim_currency),124));

  IF current_job_title IS NOT NULL THEN
    SELECT count(*) INTO selected_count FROM hr.expense_claim_limit_policy p
    WHERE p.company_id=NEW.company_id AND p.branch_id IS NOT DISTINCT FROM NEW.branch_id
      AND p.category_id=claim_category AND p.currency=claim_currency
      AND p.job_title_id=current_job_title AND p.active
      AND p.effective_from<=CURRENT_DATE
      AND (p.effective_to IS NULL OR p.effective_to>=CURRENT_DATE);
    IF selected_count>1 THEN
      RAISE EXCEPTION 'ambiguous employee-role expense limit' USING ERRCODE='P0415';
    END IF;
    IF selected_count=1 THEN
      SELECT * INTO selected_policy FROM hr.expense_claim_limit_policy p
      WHERE p.company_id=NEW.company_id AND p.branch_id IS NOT DISTINCT FROM NEW.branch_id
        AND p.category_id=claim_category AND p.currency=claim_currency
        AND p.job_title_id=current_job_title AND p.active
        AND p.effective_from<=CURRENT_DATE
        AND (p.effective_to IS NULL OR p.effective_to>=CURRENT_DATE)
      FOR UPDATE;
      match_kind:='job_title';
    END IF;
  END IF;

  IF selected_count=0 OR current_job_title IS NULL THEN
    SELECT count(*) INTO selected_count FROM hr.expense_claim_limit_policy p
    WHERE p.company_id=NEW.company_id AND p.branch_id IS NOT DISTINCT FROM NEW.branch_id
      AND p.category_id=claim_category AND p.currency=claim_currency
      AND p.job_title_id IS NULL AND p.active
      AND p.effective_from<=CURRENT_DATE
      AND (p.effective_to IS NULL OR p.effective_to>=CURRENT_DATE);
    IF selected_count>1 THEN
      RAISE EXCEPTION 'ambiguous general expense limit' USING ERRCODE='P0415';
    END IF;
    IF selected_count=1 THEN
      SELECT * INTO selected_policy FROM hr.expense_claim_limit_policy p
      WHERE p.company_id=NEW.company_id AND p.branch_id IS NOT DISTINCT FROM NEW.branch_id
        AND p.category_id=claim_category AND p.currency=claim_currency
        AND p.job_title_id IS NULL AND p.active
        AND p.effective_from<=CURRENT_DATE
        AND (p.effective_to IS NULL OR p.effective_to>=CURRENT_DATE)
      FOR UPDATE;
      match_kind:='general';
    END IF;
  END IF;

  IF selected_count=0 THEN
    RAISE EXCEPTION 'expense claim limit configuration required' USING ERRCODE='P0414';
  END IF;
  IF selected_policy.limit_kind='maximum' AND claim_amount>selected_policy.maximum_amount THEN
    RAISE EXCEPTION 'expense claim exceeds configured maximum' USING ERRCODE='P0413';
  END IF;

  NEW.limit_policy_id:=selected_policy.id;
  NEW.limit_policy_version:=selected_policy.version;
  NEW.limit_kind:=selected_policy.limit_kind;
  NEW.limit_amount:=selected_policy.maximum_amount;
  NEW.limit_match_kind:=match_kind;
  NEW.limit_job_title_id:=CASE WHEN match_kind='job_title' THEN current_job_title ELSE NULL END;
  NEW.limit_effective_on:=CURRENT_DATE;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.resolve_expense_claim_limit() FROM PUBLIC;
CREATE TRIGGER expense_claim_review_cycle_limit_guard
  BEFORE INSERT ON hr.expense_claim_review_cycle
  FOR EACH ROW EXECUTE FUNCTION hr.resolve_expense_claim_limit();

-- Use one lock order for config edits and submissions: scope key first, then
-- the review policy/category/currency rows, then the limit-policy row.
CREATE OR REPLACE FUNCTION hr.open_expense_claim_review_cycle(
  p_company uuid,p_employee uuid,p_claim uuid,p_revision integer,p_cycle integer,p_branch uuid
) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
DECLARE
  claim_row hr.expense_claim%ROWTYPE;
  policy_id uuid;
  policy_version integer;
  reviewer_ids uuid[];
  category_id uuid;
  currency_code text;
  step_no integer;
BEGIN
  IF NOT hr.expense_claim_employee_access(p_company,p_employee,'expense.claim.submit') THEN
    RAISE EXCEPTION 'expense claim submit scope denied' USING ERRCODE='42501';
  END IF;
  SELECT * INTO claim_row FROM hr.expense_claim c
    WHERE c.company_id=p_company AND c.employee_id=p_employee AND c.id=p_claim FOR UPDATE;
  IF NOT FOUND OR claim_row.current_revision<>p_revision
      OR claim_row.current_cycle+1<>p_cycle
      OR claim_row.branch_id_at_submission IS DISTINCT FROM p_branch
      OR claim_row.status NOT IN ('draft','rejected') THEN
    RAISE EXCEPTION 'expense claim review cycle conflict' USING ERRCODE='P0409';
  END IF;
  SELECT r.category_id,r.currency INTO category_id,currency_code
    FROM hr.expense_claim_revision r WHERE r.company_id=p_company
      AND r.employee_id=p_employee AND r.claim_id=p_claim AND r.revision=p_revision;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'expense claim revision unavailable' USING ERRCODE='P0409';
  END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended(concat_ws('|',p_company::text,
    COALESCE(p_branch::text,'<company>'),category_id::text,currency_code),124));

  SELECT p.id,p.version,p.reviewer_user_ids
    INTO policy_id,policy_version,reviewer_ids
    FROM hr.expense_claim_review_policy p
    JOIN hr.expense_claim_revision r ON r.company_id=p.company_id
      AND r.employee_id=p_employee AND r.claim_id=p_claim AND r.revision=p_revision
    JOIN hr.expense_claim_category cat ON cat.company_id=r.company_id
      AND cat.id=r.category_id AND cat.branch_id IS NOT DISTINCT FROM p_branch AND cat.active
    JOIN hr.expense_claim_currency cur ON cur.company_id=r.company_id
      AND cur.currency=r.currency AND cur.branch_id IS NOT DISTINCT FROM p_branch AND cur.active
    WHERE p.company_id=p_company AND p.branch_id IS NOT DISTINCT FROM p_branch AND p.active
    FOR UPDATE OF p,cat,cur;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'expense claim category, currency, or policy unavailable' USING ERRCODE='P0409';
  END IF;
  IF hr.actor_id()=ANY(reviewer_ids) THEN
    RAISE EXCEPTION 'submitter cannot review expense claim' USING ERRCODE='P0409';
  END IF;

  INSERT INTO hr.expense_claim_review_cycle(company_id,employee_id,claim_id,revision,cycle,
      branch_id,policy_id,policy_version,reviewer_user_ids,submitted_by,status,operation_id)
    VALUES(p_company,p_employee,p_claim,p_revision,p_cycle,p_branch,policy_id,policy_version,
      reviewer_ids,hr.actor_id(),'pending',NULLIF(current_setting('hr.operation_id',true),'')::uuid);
  FOR step_no IN 1..cardinality(reviewer_ids) LOOP
    INSERT INTO hr.expense_claim_review_step(company_id,employee_id,claim_id,cycle,
      step_number,reviewer_user_id)
    VALUES(p_company,p_employee,p_claim,p_cycle,step_no,reviewer_ids[step_no]);
  END LOOP;
END
$$;
REVOKE ALL ON FUNCTION hr.open_expense_claim_review_cycle(uuid,uuid,uuid,integer,integer,uuid) FROM PUBLIC;

CREATE FUNCTION hr.guard_expense_claim_review_cycle_limit_snapshot()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$
BEGIN
  IF NEW.limit_policy_id IS DISTINCT FROM OLD.limit_policy_id
      OR NEW.limit_policy_version IS DISTINCT FROM OLD.limit_policy_version
      OR NEW.limit_kind IS DISTINCT FROM OLD.limit_kind
      OR NEW.limit_amount IS DISTINCT FROM OLD.limit_amount
      OR NEW.limit_match_kind IS DISTINCT FROM OLD.limit_match_kind
      OR NEW.limit_job_title_id IS DISTINCT FROM OLD.limit_job_title_id
      OR NEW.limit_effective_on IS DISTINCT FROM OLD.limit_effective_on THEN
    RAISE EXCEPTION 'expense claim limit snapshot is immutable' USING ERRCODE='42501';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION hr.guard_expense_claim_review_cycle_limit_snapshot() FROM PUBLIC;
CREATE TRIGGER expense_claim_review_cycle_limit_snapshot_guard
  BEFORE UPDATE ON hr.expense_claim_review_cycle
  FOR EACH ROW EXECUTE FUNCTION hr.guard_expense_claim_review_cycle_limit_snapshot();

ALTER TABLE hr.expense_claim_limit_policy ENABLE ROW LEVEL SECURITY;
CREATE POLICY expense_claim_limit_policy_read ON hr.expense_claim_limit_policy FOR SELECT
  USING (hr.expense_claim_config_access(company_id,branch_id));
CREATE POLICY expense_claim_limit_policy_insert ON hr.expense_claim_limit_policy FOR INSERT
  WITH CHECK (hr.expense_claim_config_access(company_id,branch_id));
CREATE POLICY expense_claim_limit_policy_update ON hr.expense_claim_limit_policy FOR UPDATE
  USING (hr.expense_claim_config_access(company_id,branch_id))
  WITH CHECK (hr.expense_claim_config_access(company_id,branch_id));

REVOKE UPDATE,DELETE ON hr.expense_claim_limit_policy FROM PUBLIC;
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='hrpro_api') THEN
    EXECUTE 'GRANT SELECT,INSERT ON hr.expense_claim_limit_policy TO hrpro_api';
    EXECUTE 'REVOKE UPDATE,DELETE ON hr.expense_claim_limit_policy FROM hrpro_api';
    EXECUTE 'GRANT EXECUTE ON FUNCTION hr.update_expense_claim_limit_policy(uuid,uuid,uuid,integer,date,date,text,numeric,boolean) TO hrpro_api';
    EXECUTE 'REVOKE DELETE ON hr.expense_claim_limit_policy FROM hrpro_api';
  END IF;
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='hr_dev_api') THEN
    EXECUTE 'GRANT SELECT,INSERT ON hr.expense_claim_limit_policy TO hr_dev_api';
    EXECUTE 'REVOKE UPDATE,DELETE ON hr.expense_claim_limit_policy FROM hr_dev_api';
    EXECUTE 'GRANT EXECUTE ON FUNCTION hr.update_expense_claim_limit_policy(uuid,uuid,uuid,integer,date,date,text,numeric,boolean) TO hr_dev_api';
    EXECUTE 'REVOKE DELETE ON hr.expense_claim_limit_policy FROM hr_dev_api';
  END IF;
END
$$;
