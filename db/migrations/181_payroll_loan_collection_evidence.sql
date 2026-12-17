-- T076: stable payroll installment identity and independently approved
-- collection evidence. This migration is additive; existing aggregate loan
-- deduction lines remain without an installment identity and cannot settle.

CREATE TABLE hr.employee_loan_installment (
  company_id uuid NOT NULL,
  employee_id uuid NOT NULL,
  loan_id uuid NOT NULL,
  id uuid NOT NULL,
  installment_no integer NOT NULL CHECK (installment_no > 0),
  due_on date,
  amount_minor bigint NOT NULL CHECK (amount_minor > 0),
  currency text NOT NULL CHECK (currency ~ '^[A-Z]{3}$'),
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  operation_id uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,id),
  UNIQUE(company_id,employee_id,loan_id,installment_no),
  UNIQUE(company_id,employee_id,loan_id,id),
  FOREIGN KEY(company_id,employee_id,loan_id)
    REFERENCES hr.employee_loan(company_id,employee_id,id),
  FOREIGN KEY(company_id,employee_id)
    REFERENCES hr.employee(company_id,id)
);

ALTER TABLE hr.employee_loan_installment ENABLE ROW LEVEL SECURITY;
CREATE POLICY employee_loan_installment_read
  ON hr.employee_loan_installment FOR SELECT
  USING (
    hr.can_access(company_id,'employee.read_sensitive')
    AND hr.can_access(company_id,'employee.manage')
  );
CREATE POLICY employee_loan_installment_insert
  ON hr.employee_loan_installment FOR INSERT
  WITH CHECK (
    created_by=hr.actor_id()
    AND operation_id=nullif(current_setting('hr.operation_id',true),'')::uuid
    AND hr.can_access(company_id,'employee.manage')
    AND hr.can_access(company_id,'employee.read_sensitive')
  );

CREATE FUNCTION hr.validate_employee_loan_installment()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
  loan_status text;
BEGIN
  IF NEW.created_by IS DISTINCT FROM hr.actor_id()
     OR NEW.operation_id IS DISTINCT FROM
       nullif(current_setting('hr.operation_id',true),'')::uuid THEN
    RAISE EXCEPTION 'installment identity requires the authenticated operation'
      USING ERRCODE='P0409';
  END IF;
  SELECT status INTO loan_status
  FROM hr.employee_loan
  WHERE company_id=NEW.company_id AND employee_id=NEW.employee_id
    AND id=NEW.loan_id
  FOR UPDATE;
  IF NOT FOUND OR loan_status IS DISTINCT FROM 'approved' THEN
    RAISE EXCEPTION 'installment identity requires an approved loan'
      USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;
CREATE TRIGGER employee_loan_installment_validate
  BEFORE INSERT ON hr.employee_loan_installment
  FOR EACH ROW EXECUTE FUNCTION hr.validate_employee_loan_installment();

CREATE FUNCTION hr.reject_employee_loan_installment_mutation()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
  RAISE EXCEPTION 'loan installment identities and scheduled amounts are immutable'
    USING ERRCODE='P0409';
END
$$;
CREATE TRIGGER employee_loan_installment_immutable
  BEFORE UPDATE OR DELETE ON hr.employee_loan_installment
  FOR EACH ROW EXECUTE FUNCTION hr.reject_employee_loan_installment_mutation();

ALTER TABLE hr.payroll_run_line
  ADD COLUMN loan_installment_id uuid,
  ADD COLUMN branch_id uuid,
  ADD CONSTRAINT payroll_run_line_loan_installment_kind_check
    CHECK (loan_installment_id IS NULL OR source_kind IN ('loan','advance')),
  ADD CONSTRAINT payroll_run_line_loan_installment_fk
    FOREIGN KEY(company_id,employee_id,source_id,loan_installment_id)
    REFERENCES hr.employee_loan_installment(company_id,employee_id,loan_id,id),
  ADD CONSTRAINT payroll_run_line_branch_fk
    FOREIGN KEY(company_id,branch_id) REFERENCES hr.branch(company_id,id);

CREATE UNIQUE INDEX payroll_run_line_installment_unique
  ON hr.payroll_run_line(company_id,run_id,employee_id,loan_installment_id)
  WHERE loan_installment_id IS NOT NULL;

ALTER TABLE hr.payroll_run_payment
  ADD CONSTRAINT payroll_run_payment_collection_link_unique
    UNIQUE(company_id,run_id,id);

CREATE TABLE hr.payroll_loan_collection_evidence (
  company_id uuid NOT NULL,
  id uuid NOT NULL,
  branch_id uuid,
  employee_id uuid NOT NULL,
  loan_id uuid NOT NULL,
  installment_id uuid NOT NULL,
  run_id uuid NOT NULL,
  line_no integer NOT NULL,
  payment_id uuid NOT NULL,
  currency text NOT NULL CHECK (currency ~ '^[A-Z]{3}$'),
  amount_minor bigint NOT NULL CHECK (amount_minor > 0),
  evidence_reference_sha256 bytea NOT NULL
    CHECK (octet_length(evidence_reference_sha256)=32),
  recorded_by uuid NOT NULL REFERENCES hr.app_user(id),
  operation_id uuid NOT NULL,
  recorded_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,id),
  UNIQUE(company_id,operation_id),
  UNIQUE(company_id,run_id,employee_id,line_no,id),
  FOREIGN KEY(company_id,employee_id,loan_id,installment_id)
    REFERENCES hr.employee_loan_installment(company_id,employee_id,loan_id,id),
  FOREIGN KEY(company_id,employee_id) REFERENCES hr.employee(company_id,id),
  FOREIGN KEY(company_id,branch_id) REFERENCES hr.branch(company_id,id),
  FOREIGN KEY(company_id,run_id,employee_id,line_no)
    REFERENCES hr.payroll_run_line(company_id,run_id,employee_id,line_no),
  FOREIGN KEY(company_id,run_id,payment_id)
    REFERENCES hr.payroll_run_payment(company_id,run_id,id)
);

CREATE INDEX payroll_loan_collection_evidence_installment_idx
  ON hr.payroll_loan_collection_evidence(company_id,loan_id,installment_id,recorded_at);
CREATE INDEX payroll_loan_collection_evidence_line_idx
  ON hr.payroll_loan_collection_evidence(company_id,run_id,employee_id,line_no);

ALTER TABLE hr.payroll_loan_collection_evidence ENABLE ROW LEVEL SECURITY;
CREATE POLICY payroll_loan_collection_evidence_read
  ON hr.payroll_loan_collection_evidence FOR SELECT
  USING (
    (
      (branch_id IS NULL AND hr.can_access(company_id,'employee.manage')
        AND hr.can_access(company_id,'employee.read_sensitive'))
      OR (branch_id IS NOT NULL
        AND hr.can_access_branch(company_id,branch_id,'employee.read_sensitive'))
    )
  );
CREATE POLICY payroll_loan_collection_evidence_insert
  ON hr.payroll_loan_collection_evidence FOR INSERT
  WITH CHECK (
    recorded_by=hr.actor_id()
    AND operation_id=nullif(current_setting('hr.operation_id',true),'')::uuid
    AND (
      (branch_id IS NULL AND hr.can_access(company_id,'employee.manage')
        AND hr.can_access(company_id,'employee.read_sensitive'))
      OR (branch_id IS NOT NULL
        AND hr.can_access_branch(company_id,branch_id,'employee.manage')
        AND hr.can_access_branch(company_id,branch_id,'employee.read_sensitive'))
    )
  );

CREATE FUNCTION hr.validate_payroll_loan_collection_evidence()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
  line_kind text;
  line_source_kind text;
  line_source uuid;
  line_currency text;
  line_amount bigint;
  line_branch uuid;
  run_status text;
  payment_currency text;
  installment_currency text;
  installment_amount bigint;
BEGIN
  IF NEW.recorded_by IS DISTINCT FROM hr.actor_id()
     OR NEW.operation_id IS DISTINCT FROM
       nullif(current_setting('hr.operation_id',true),'')::uuid THEN
    RAISE EXCEPTION 'collection evidence requires the authenticated operation'
      USING ERRCODE='P0409';
  END IF;

  SELECT status INTO run_status
  FROM hr.payroll_run
  WHERE company_id=NEW.company_id AND id=NEW.run_id
  FOR UPDATE;
  IF run_status IS DISTINCT FROM 'paid' THEN
    RAISE EXCEPTION 'collection evidence requires a paid payroll run'
      USING ERRCODE='P0409';
  END IF;

  SELECT kind,source_kind,source_id,currency,amount_minor,branch_id
    INTO line_kind,line_source_kind,line_source,line_currency,line_amount,line_branch
  FROM hr.payroll_run_line
  WHERE company_id=NEW.company_id AND run_id=NEW.run_id
    AND employee_id=NEW.employee_id AND line_no=NEW.line_no
  FOR UPDATE;
  IF NOT FOUND OR line_kind IS DISTINCT FROM 'deduction'
     OR line_source_kind NOT IN ('loan','advance')
     OR line_source IS DISTINCT FROM NEW.loan_id
     OR line_currency IS DISTINCT FROM NEW.currency
     OR line_amount IS DISTINCT FROM NEW.amount_minor
     OR line_branch IS DISTINCT FROM NEW.branch_id THEN
    RAISE EXCEPTION 'evidence must exactly match the frozen loan deduction line'
      USING ERRCODE='P0409';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM hr.payroll_run_line l
    WHERE l.company_id=NEW.company_id AND l.run_id=NEW.run_id
      AND l.employee_id=NEW.employee_id AND l.line_no=NEW.line_no
      AND l.loan_installment_id=NEW.installment_id
  ) THEN
    RAISE EXCEPTION 'evidence requires a stable installment-specific payroll line'
      USING ERRCODE='P0409';
  END IF;

  SELECT currency,amount_minor
    INTO installment_currency,installment_amount
  FROM hr.employee_loan_installment
  WHERE company_id=NEW.company_id AND employee_id=NEW.employee_id
    AND loan_id=NEW.loan_id AND id=NEW.installment_id
  FOR UPDATE;
  IF NOT FOUND OR installment_currency IS DISTINCT FROM NEW.currency
     OR installment_amount IS DISTINCT FROM NEW.amount_minor
     THEN
    RAISE EXCEPTION 'evidence must match the full scheduled installment exactly'
      USING ERRCODE='P0409';
  END IF;

  SELECT currency INTO payment_currency
  FROM hr.payroll_run_payment
  WHERE company_id=NEW.company_id AND run_id=NEW.run_id
    AND id=NEW.payment_id;
  IF NOT FOUND OR payment_currency IS DISTINCT FROM NEW.currency THEN
    RAISE EXCEPTION 'supporting payroll payment must match the evidence currency'
      USING ERRCODE='P0409';
  END IF;

  RETURN NEW;
END
$$;
CREATE TRIGGER payroll_loan_collection_evidence_validate
  BEFORE INSERT ON hr.payroll_loan_collection_evidence
  FOR EACH ROW EXECUTE FUNCTION hr.validate_payroll_loan_collection_evidence();

CREATE TABLE hr.payroll_loan_collection_approval (
  company_id uuid NOT NULL,
  evidence_id uuid NOT NULL,
  approver_id uuid NOT NULL REFERENCES hr.app_user(id),
  operation_id uuid NOT NULL,
  approved_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,evidence_id),
  UNIQUE(company_id,operation_id),
  FOREIGN KEY(company_id,evidence_id)
    REFERENCES hr.payroll_loan_collection_evidence(company_id,id)
);

ALTER TABLE hr.payroll_loan_collection_approval ENABLE ROW LEVEL SECURITY;
CREATE POLICY payroll_loan_collection_approval_read
  ON hr.payroll_loan_collection_approval FOR SELECT
  USING (
    EXISTS (
      SELECT 1 FROM hr.payroll_loan_collection_evidence e
      WHERE e.company_id=payroll_loan_collection_approval.company_id
        AND e.id=payroll_loan_collection_approval.evidence_id
        AND (
          (e.branch_id IS NULL AND hr.can_access(e.company_id,'employee.manage')
            AND hr.can_access(e.company_id,'employee.read_sensitive'))
          OR (e.branch_id IS NOT NULL
            AND hr.can_access_branch(e.company_id,e.branch_id,'employee.read_sensitive'))
        )
    )
  );
CREATE POLICY payroll_loan_collection_approval_insert
  ON hr.payroll_loan_collection_approval FOR INSERT
  WITH CHECK (
    approver_id=hr.actor_id()
    AND operation_id=nullif(current_setting('hr.operation_id',true),'')::uuid
    AND EXISTS (
      SELECT 1 FROM hr.payroll_loan_collection_evidence e
      WHERE e.company_id=payroll_loan_collection_approval.company_id
        AND e.id=payroll_loan_collection_approval.evidence_id
        AND (
          (e.branch_id IS NULL
            AND hr.can_access(e.company_id,'payroll.loan_collection_approve')
            AND hr.can_access(e.company_id,'employee.manage')
            AND hr.can_access(e.company_id,'employee.read_sensitive'))
          OR (e.branch_id IS NOT NULL
            AND hr.can_access_branch(e.company_id,e.branch_id,'payroll.loan_collection_approve')
            AND hr.can_access_branch(e.company_id,e.branch_id,'employee.manage')
            AND hr.can_access_branch(e.company_id,e.branch_id,'employee.read_sensitive'))
        )
    )
  );

CREATE FUNCTION hr.validate_payroll_loan_collection_approval()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
  evidence_recorder uuid;
BEGIN
  IF NEW.approver_id IS DISTINCT FROM hr.actor_id()
     OR NEW.operation_id IS DISTINCT FROM
       nullif(current_setting('hr.operation_id',true),'')::uuid THEN
    RAISE EXCEPTION 'collection approval requires the authenticated operation'
      USING ERRCODE='P0409';
  END IF;
  SELECT recorded_by INTO evidence_recorder
  FROM hr.payroll_loan_collection_evidence
  WHERE company_id=NEW.company_id AND id=NEW.evidence_id
  FOR UPDATE;
  IF NOT FOUND OR evidence_recorder IS NOT DISTINCT FROM NEW.approver_id THEN
    RAISE EXCEPTION 'collection evidence requires an independent approver'
      USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;
CREATE TRIGGER payroll_loan_collection_approval_validate
  BEFORE INSERT ON hr.payroll_loan_collection_approval
  FOR EACH ROW EXECUTE FUNCTION hr.validate_payroll_loan_collection_approval();

-- Current projection permits one active settlement per installment and per
-- frozen deduction line. Historical evidence and approval rows are retained.
CREATE TABLE hr.payroll_loan_collection_settlement (
  company_id uuid NOT NULL,
  loan_id uuid NOT NULL,
  employee_id uuid NOT NULL,
  installment_id uuid NOT NULL,
  evidence_id uuid NOT NULL,
  run_id uuid NOT NULL,
  line_no integer NOT NULL,
  settled_by uuid NOT NULL REFERENCES hr.app_user(id),
  operation_id uuid NOT NULL,
  settled_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,loan_id,installment_id),
  UNIQUE(company_id,run_id,employee_id,line_no),
  UNIQUE(company_id,evidence_id),
  FOREIGN KEY(company_id,employee_id,loan_id,installment_id)
    REFERENCES hr.employee_loan_installment(company_id,employee_id,loan_id,id),
  FOREIGN KEY(company_id,run_id,employee_id,line_no,evidence_id)
    REFERENCES hr.payroll_loan_collection_evidence(company_id,run_id,employee_id,line_no,id),
  FOREIGN KEY(company_id,evidence_id)
    REFERENCES hr.payroll_loan_collection_approval(company_id,evidence_id)
);

ALTER TABLE hr.payroll_loan_collection_settlement ENABLE ROW LEVEL SECURITY;
CREATE POLICY payroll_loan_collection_settlement_read
  ON hr.payroll_loan_collection_settlement FOR SELECT
  USING (
    EXISTS (
      SELECT 1 FROM hr.payroll_loan_collection_evidence e
      WHERE e.company_id=payroll_loan_collection_settlement.company_id
        AND e.id=payroll_loan_collection_settlement.evidence_id
        AND (
          (e.branch_id IS NULL AND hr.can_access(e.company_id,'employee.manage')
            AND hr.can_access(e.company_id,'employee.read_sensitive'))
          OR (e.branch_id IS NOT NULL AND hr.can_access_branch(e.company_id,e.branch_id,'employee.read_sensitive'))
        )
    )
  );
CREATE POLICY payroll_loan_collection_settlement_insert
  ON hr.payroll_loan_collection_settlement FOR INSERT
  WITH CHECK (
    settled_by=hr.actor_id()
    AND operation_id=nullif(current_setting('hr.operation_id',true),'')::uuid
    AND EXISTS (
      SELECT 1 FROM hr.payroll_loan_collection_evidence e
      WHERE e.company_id=payroll_loan_collection_settlement.company_id
        AND e.id=payroll_loan_collection_settlement.evidence_id
        AND (
          (e.branch_id IS NULL AND hr.can_access(e.company_id,'employee.manage')
            AND hr.can_access(e.company_id,'employee.read_sensitive'))
          OR (e.branch_id IS NOT NULL
            AND hr.can_access_branch(e.company_id,e.branch_id,'employee.manage')
            AND hr.can_access_branch(e.company_id,e.branch_id,'employee.read_sensitive'))
        )
    )
  );

CREATE TABLE hr.payroll_loan_collection_reversal (
  company_id uuid NOT NULL,
  id uuid NOT NULL,
  loan_id uuid NOT NULL,
  employee_id uuid NOT NULL,
  installment_id uuid NOT NULL,
  evidence_id uuid NOT NULL,
  reason_sha256 bytea NOT NULL CHECK (octet_length(reason_sha256)=32),
  reversed_by uuid NOT NULL REFERENCES hr.app_user(id),
  operation_id uuid NOT NULL,
  reversed_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,id),
  UNIQUE(company_id,evidence_id),
  UNIQUE(company_id,operation_id),
  FOREIGN KEY(company_id,employee_id,loan_id,installment_id)
    REFERENCES hr.employee_loan_installment(company_id,employee_id,loan_id,id),
  FOREIGN KEY(company_id,evidence_id)
    REFERENCES hr.payroll_loan_collection_evidence(company_id,id)
);

ALTER TABLE hr.payroll_loan_collection_reversal ENABLE ROW LEVEL SECURITY;
CREATE POLICY payroll_loan_collection_reversal_read
  ON hr.payroll_loan_collection_reversal FOR SELECT
  USING (
    EXISTS (
      SELECT 1 FROM hr.payroll_loan_collection_evidence e
      WHERE e.company_id=payroll_loan_collection_reversal.company_id
        AND e.id=payroll_loan_collection_reversal.evidence_id
        AND (
          (e.branch_id IS NULL AND hr.can_access(e.company_id,'employee.manage')
            AND hr.can_access(e.company_id,'employee.read_sensitive'))
          OR (e.branch_id IS NOT NULL AND hr.can_access_branch(e.company_id,e.branch_id,'employee.read_sensitive'))
        )
    )
  );
CREATE POLICY payroll_loan_collection_reversal_insert
  ON hr.payroll_loan_collection_reversal FOR INSERT
  WITH CHECK (
    reversed_by=hr.actor_id()
    AND operation_id=nullif(current_setting('hr.operation_id',true),'')::uuid
    AND EXISTS (
      SELECT 1 FROM hr.payroll_loan_collection_evidence e
      WHERE e.company_id=payroll_loan_collection_reversal.company_id
        AND e.id=payroll_loan_collection_reversal.evidence_id
        AND (
          (e.branch_id IS NULL AND hr.can_access(e.company_id,'employee.manage')
            AND hr.can_access(e.company_id,'employee.read_sensitive'))
          OR (e.branch_id IS NOT NULL
            AND hr.can_access_branch(e.company_id,e.branch_id,'employee.manage')
            AND hr.can_access_branch(e.company_id,e.branch_id,'employee.read_sensitive'))
        )
    )
  );

CREATE POLICY payroll_loan_collection_settlement_delete
  ON hr.payroll_loan_collection_settlement FOR DELETE
  USING (
    EXISTS (
      SELECT 1 FROM hr.payroll_loan_collection_reversal r
      WHERE r.company_id=payroll_loan_collection_settlement.company_id
        AND r.evidence_id=payroll_loan_collection_settlement.evidence_id
        AND r.loan_id=payroll_loan_collection_settlement.loan_id
        AND r.employee_id=payroll_loan_collection_settlement.employee_id
        AND r.installment_id=payroll_loan_collection_settlement.installment_id
    )
    AND EXISTS (
      SELECT 1 FROM hr.payroll_loan_collection_evidence e
      WHERE e.company_id=payroll_loan_collection_settlement.company_id
        AND e.id=payroll_loan_collection_settlement.evidence_id
        AND (
          (e.branch_id IS NULL AND hr.can_access(e.company_id,'employee.manage')
            AND hr.can_access(e.company_id,'employee.read_sensitive'))
          OR (e.branch_id IS NOT NULL
            AND hr.can_access_branch(e.company_id,e.branch_id,'employee.manage')
            AND hr.can_access_branch(e.company_id,e.branch_id,'employee.read_sensitive'))
        )
    )
  );

CREATE FUNCTION hr.validate_payroll_loan_collection_reversal()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
  settlement_loan uuid;
  settlement_employee uuid;
  settlement_installment uuid;
BEGIN
  IF NEW.reversed_by IS DISTINCT FROM hr.actor_id()
     OR NEW.operation_id IS DISTINCT FROM
       nullif(current_setting('hr.operation_id',true),'')::uuid THEN
    RAISE EXCEPTION 'collection reversal requires the authenticated operation'
      USING ERRCODE='P0409';
  END IF;
  SELECT loan_id,employee_id,installment_id
    INTO settlement_loan,settlement_employee,settlement_installment
  FROM hr.payroll_loan_collection_settlement
  WHERE company_id=NEW.company_id AND evidence_id=NEW.evidence_id
  FOR UPDATE;
  IF NOT FOUND OR settlement_loan IS DISTINCT FROM NEW.loan_id
     OR settlement_employee IS DISTINCT FROM NEW.employee_id
     OR settlement_installment IS DISTINCT FROM NEW.installment_id THEN
    RAISE EXCEPTION 'reversal must match an active collection settlement'
      USING ERRCODE='P0409';
  END IF;
  RETURN NEW;
END
$$;
CREATE TRIGGER payroll_loan_collection_reversal_validate
  BEFORE INSERT ON hr.payroll_loan_collection_reversal
  FOR EACH ROW EXECUTE FUNCTION hr.validate_payroll_loan_collection_reversal();

CREATE FUNCTION hr.reject_payroll_loan_collection_mutation()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
  RAISE EXCEPTION 'payroll loan collection history is append-only'
    USING ERRCODE='P0409';
END
$$;
CREATE TRIGGER payroll_loan_collection_evidence_immutable
  BEFORE UPDATE OR DELETE ON hr.payroll_loan_collection_evidence
  FOR EACH ROW EXECUTE FUNCTION hr.reject_payroll_loan_collection_mutation();
CREATE TRIGGER payroll_loan_collection_approval_immutable
  BEFORE UPDATE OR DELETE ON hr.payroll_loan_collection_approval
  FOR EACH ROW EXECUTE FUNCTION hr.reject_payroll_loan_collection_mutation();
CREATE TRIGGER payroll_loan_collection_reversal_immutable
  BEFORE UPDATE OR DELETE ON hr.payroll_loan_collection_reversal
  FOR EACH ROW EXECUTE FUNCTION hr.reject_payroll_loan_collection_mutation();

CREATE FUNCTION hr.validate_payroll_loan_collection_settlement_delete()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM hr.payroll_loan_collection_reversal r
    WHERE r.company_id=OLD.company_id AND r.evidence_id=OLD.evidence_id
      AND r.loan_id=OLD.loan_id AND r.employee_id=OLD.employee_id
      AND r.installment_id=OLD.installment_id
  ) THEN
    RAISE EXCEPTION 'active collection can only be removed with an audited reversal'
      USING ERRCODE='P0409';
  END IF;
  RETURN OLD;
END
$$;
CREATE TRIGGER payroll_loan_collection_settlement_delete_validate
  BEFORE DELETE ON hr.payroll_loan_collection_settlement
  FOR EACH ROW EXECUTE FUNCTION hr.validate_payroll_loan_collection_settlement_delete();
CREATE TRIGGER payroll_loan_collection_settlement_no_update
  BEFORE UPDATE ON hr.payroll_loan_collection_settlement
  FOR EACH ROW EXECUTE FUNCTION hr.reject_payroll_loan_collection_mutation();

REVOKE ALL ON TABLE hr.employee_loan_installment FROM PUBLIC;
REVOKE ALL ON TABLE hr.payroll_loan_collection_evidence FROM PUBLIC;
REVOKE ALL ON TABLE hr.payroll_loan_collection_approval FROM PUBLIC;
REVOKE ALL ON TABLE hr.payroll_loan_collection_settlement FROM PUBLIC;
REVOKE ALL ON TABLE hr.payroll_loan_collection_reversal FROM PUBLIC;
REVOKE ALL ON FUNCTION hr.reject_employee_loan_installment_mutation() FROM PUBLIC;
REVOKE ALL ON FUNCTION hr.validate_employee_loan_installment() FROM PUBLIC;
REVOKE ALL ON FUNCTION hr.validate_payroll_loan_collection_evidence() FROM PUBLIC;
REVOKE ALL ON FUNCTION hr.validate_payroll_loan_collection_approval() FROM PUBLIC;
REVOKE ALL ON FUNCTION hr.validate_payroll_loan_collection_reversal() FROM PUBLIC;
REVOKE ALL ON FUNCTION hr.reject_payroll_loan_collection_mutation() FROM PUBLIC;
REVOKE ALL ON FUNCTION hr.validate_payroll_loan_collection_settlement_delete() FROM PUBLIC;

DO $$
DECLARE
  role_name name;
BEGIN
  FOR role_name IN
    SELECT rolname FROM pg_roles
    WHERE rolname IN ('hrpro_api','hr_dev_api')
  LOOP
    EXECUTE format(
      'REVOKE ALL ON TABLE hr.employee_loan_installment FROM %I',
      role_name
    );
    EXECUTE format(
      'REVOKE ALL ON TABLE hr.payroll_loan_collection_evidence FROM %I',
      role_name
    );
    EXECUTE format(
      'REVOKE ALL ON TABLE hr.payroll_loan_collection_approval FROM %I',
      role_name
    );
    EXECUTE format(
      'REVOKE ALL ON TABLE hr.payroll_loan_collection_settlement FROM %I',
      role_name
    );
    EXECUTE format(
      'REVOKE ALL ON TABLE hr.payroll_loan_collection_reversal FROM %I',
      role_name
    );
    EXECUTE format(
      'GRANT SELECT, INSERT ON TABLE hr.employee_loan_installment TO %I',
      role_name
    );
    EXECUTE format(
      'GRANT SELECT, INSERT ON TABLE hr.payroll_loan_collection_evidence TO %I',
      role_name
    );
    EXECUTE format(
      'GRANT SELECT, INSERT ON TABLE hr.payroll_loan_collection_approval TO %I',
      role_name
    );
    EXECUTE format(
      'GRANT SELECT, INSERT, DELETE ON TABLE hr.payroll_loan_collection_settlement TO %I',
      role_name
    );
    EXECUTE format(
      'GRANT SELECT, INSERT ON TABLE hr.payroll_loan_collection_reversal TO %I',
      role_name
    );
  END LOOP;
END
$$;
