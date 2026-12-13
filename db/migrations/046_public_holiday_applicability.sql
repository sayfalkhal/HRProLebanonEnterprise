ALTER TABLE hr.attendance_company_holiday
  ADD COLUMN public_source_scope text NOT NULL DEFAULT 'not_applicable'
    CHECK (public_source_scope IN (
      'not_applicable','decree_15215','prime_minister_memo',
      'bdl_banking_calendar','other_official_source')),
  ADD COLUMN public_date_status text NOT NULL DEFAULT 'not_applicable'
    CHECK (public_date_status IN (
      'not_applicable','confirmed','tentative','unverified'));

UPDATE hr.attendance_company_holiday
SET public_source_scope='other_official_source',public_date_status='unverified'
WHERE holiday_scope='public_reference';

ALTER TABLE hr.attendance_company_holiday
  ADD CONSTRAINT attendance_company_holiday_public_source_check CHECK (
    (holiday_scope='company'
      AND public_source_scope='not_applicable'
      AND public_date_status='not_applicable')
    OR
    (holiday_scope='public_reference'
      AND public_source_scope <> 'not_applicable'
      AND public_date_status IN ('confirmed','tentative','unverified'))
  );

CREATE TABLE hr.attendance_holiday_applicability_review (
  id uuid NOT NULL,
  company_id uuid NOT NULL,
  holiday_id uuid NOT NULL,
  applicability text NOT NULL
    CHECK (applicability IN ('applicable','not_applicable')),
  work_required boolean NOT NULL DEFAULT false,
  reason_ciphertext bytea NOT NULL,
  reviewed_by uuid NOT NULL REFERENCES hr.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(company_id,id),
  FOREIGN KEY(company_id,holiday_id)
    REFERENCES hr.attendance_company_holiday(company_id,id),
  CHECK (applicability='applicable' OR work_required=false)
);

CREATE INDEX attendance_holiday_applicability_latest_idx
  ON hr.attendance_holiday_applicability_review(
    company_id,holiday_id,created_at DESC,id DESC);

ALTER TABLE hr.attendance_holiday_applicability_review ENABLE ROW LEVEL SECURITY;
CREATE POLICY attendance_holiday_applicability_review_read
  ON hr.attendance_holiday_applicability_review FOR SELECT
  USING (hr.can_access(company_id,'employee.read_sensitive'));
CREATE POLICY attendance_holiday_applicability_review_insert
  ON hr.attendance_holiday_applicability_review FOR INSERT
  WITH CHECK (reviewed_by=hr.actor_id()
    AND hr.can_access(company_id,'employee.manage')
    AND hr.can_access(company_id,'employee.read_sensitive')
    AND EXISTS (
      SELECT 1 FROM hr.attendance_company_holiday h
      WHERE h.company_id=attendance_holiday_applicability_review.company_id
        AND h.id=attendance_holiday_applicability_review.holiday_id
        AND h.holiday_scope='public_reference'
        AND h.archived_at IS NULL));
