CREATE TABLE hr.operation_receipt (
  company_id uuid NOT NULL,
  user_id uuid NOT NULL,
  operation_id uuid NOT NULL,
  permission text NOT NULL CHECK (permission ~ '^[a-z][a-z_.]{2,79}$'),
  request_digest bytea NOT NULL CHECK (octet_length(request_digest) = 32),
  response jsonb CHECK (response IS NULL OR jsonb_typeof(response) = 'object'),
  received_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (company_id, user_id, operation_id),
  FOREIGN KEY (company_id,user_id) REFERENCES hr.membership(company_id,user_id)
);
ALTER TABLE hr.operation_receipt ENABLE ROW LEVEL SECURITY;
CREATE POLICY receipt_read ON hr.operation_receipt FOR SELECT
  USING (user_id=hr.actor_id() AND hr.can_access(company_id,permission));
CREATE POLICY receipt_insert ON hr.operation_receipt FOR INSERT WITH CHECK (
  user_id=hr.actor_id() AND hr.can_access(company_id,permission) AND response IS NULL
);
CREATE POLICY receipt_finish ON hr.operation_receipt FOR UPDATE
  USING (user_id=hr.actor_id() AND hr.can_access(company_id,permission) AND response IS NULL)
  WITH CHECK (user_id=hr.actor_id() AND hr.can_access(company_id,permission) AND response IS NOT NULL);

