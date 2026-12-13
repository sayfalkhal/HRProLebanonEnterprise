CREATE TABLE hr.employee_performance_review (
  id uuid PRIMARY KEY,
  company_id uuid NOT NULL,
  employee_id uuid NOT NULL,
  review_period text NOT NULL CHECK
    (review_period IN ('monthly','quarterly','annual','other')),
  period_start date NOT NULL,
  period_end date NOT NULL,
  overall_rating smallint NOT NULL CHECK (overall_rating BETWEEN 1 AND 5),
  payload_ciphertext bytea NOT NULL CHECK
    (octet_length(payload_ciphertext) BETWEEN 30 AND 32768),
  created_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  CHECK (period_end >= period_start),
  UNIQUE(company_id,employee_id,id),
  FOREIGN KEY(company_id,employee_id) REFERENCES hr.employee(company_id,id)
);
CREATE INDEX employee_performance_review_employee_idx
  ON hr.employee_performance_review(company_id,employee_id,period_end DESC,created_at DESC);
CREATE INDEX employee_performance_review_rating_idx
  ON hr.employee_performance_review(company_id,overall_rating,period_end DESC);
ALTER TABLE hr.employee_performance_review ENABLE ROW LEVEL SECURITY;
CREATE POLICY employee_performance_review_read ON hr.employee_performance_review FOR SELECT USING (
  hr.can_access(company_id,'employee.read_sensitive'));
CREATE POLICY employee_performance_review_create ON hr.employee_performance_review FOR INSERT WITH CHECK (
  hr.can_access(company_id,'employee.manage')
  AND hr.can_access(company_id,'employee.read_sensitive')
  AND created_by=hr.actor_id());

CREATE TABLE hr.employee_performance_history (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  company_id uuid NOT NULL,
  employee_id uuid NOT NULL,
  review_id uuid NOT NULL,
  user_id uuid NOT NULL REFERENCES hr.app_user(id),
  action text NOT NULL CHECK (action IN ('recorded')),
  version integer NOT NULL CHECK (version > 0),
  payload_ciphertext bytea NOT NULL CHECK
    (octet_length(payload_ciphertext) BETWEEN 30 AND 4096),
  occurred_at timestamptz NOT NULL DEFAULT now(),
  FOREIGN KEY(company_id,employee_id) REFERENCES hr.employee(company_id,id),
  FOREIGN KEY(company_id,employee_id,review_id)
    REFERENCES hr.employee_performance_review(company_id,employee_id,id)
);
CREATE INDEX employee_performance_history_timeline_idx
  ON hr.employee_performance_history(company_id,review_id,occurred_at DESC);
ALTER TABLE hr.employee_performance_history ENABLE ROW LEVEL SECURITY;
CREATE POLICY employee_performance_history_read ON hr.employee_performance_history FOR SELECT USING (
  hr.can_access(company_id,'employee.read_sensitive'));
CREATE POLICY employee_performance_history_append ON hr.employee_performance_history FOR INSERT WITH CHECK (
  hr.can_access(company_id,'employee.manage')
  AND hr.can_access(company_id,'employee.read_sensitive')
  AND user_id=hr.actor_id());
