CREATE TABLE hr.branch (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES hr.company(id),
  code text NOT NULL CHECK (code ~ '^[A-Z0-9_-]{2,20}$'),
  name_ar text NOT NULL CHECK (length(trim(name_ar)) BETWEEN 1 AND 160),
  name_en text NOT NULL CHECK (length(trim(name_en)) BETWEEN 1 AND 160),
  name_fr text NOT NULL CHECK (length(trim(name_fr)) BETWEEN 1 AND 160),
  version integer NOT NULL DEFAULT 1 CHECK (version > 0),
  archived_at timestamptz,
  UNIQUE(company_id,code)
);
ALTER TABLE hr.branch ENABLE ROW LEVEL SECURITY;
CREATE POLICY branch_read ON hr.branch FOR SELECT
  USING (hr.can_access(company_id,'branch.read') OR hr.can_access(company_id,'branch.manage'));
CREATE POLICY branch_create ON hr.branch FOR INSERT
  WITH CHECK (hr.can_access(company_id,'branch.manage') AND version=1 AND archived_at IS NULL);
CREATE POLICY branch_edit ON hr.branch FOR UPDATE
  USING (hr.can_access(company_id,'branch.manage') AND archived_at IS NULL)
  WITH CHECK (hr.can_access(company_id,'branch.manage'));

