-- F11 stays unavailable until a separate owner-approved legal activation.
-- This migration adds no consent/config path and grants no interview access.
-- Restrictive false policies prevent existing permission-based policies from
-- exposing rows; FORCE also applies RLS to the table owner.
ALTER TABLE hr.recruitment_interview FORCE ROW LEVEL SECURITY;
CREATE POLICY recruitment_interview_legal_gate
  ON hr.recruitment_interview AS RESTRICTIVE
  FOR ALL USING (false) WITH CHECK (false);
REVOKE ALL PRIVILEGES ON TABLE hr.recruitment_interview FROM hr_app;

ALTER TABLE hr.recruitment_interview_evaluator FORCE ROW LEVEL SECURITY;
CREATE POLICY recruitment_interview_evaluator_legal_gate
  ON hr.recruitment_interview_evaluator AS RESTRICTIVE
  FOR ALL USING (false) WITH CHECK (false);
REVOKE ALL PRIVILEGES ON TABLE hr.recruitment_interview_evaluator FROM hr_app;

ALTER TABLE hr.recruitment_interview_event FORCE ROW LEVEL SECURITY;
CREATE POLICY recruitment_interview_event_legal_gate
  ON hr.recruitment_interview_event AS RESTRICTIVE
  FOR ALL USING (false) WITH CHECK (false);
REVOKE ALL PRIVILEGES ON TABLE hr.recruitment_interview_event FROM hr_app;

ALTER TABLE hr.recruitment_interview_evaluation FORCE ROW LEVEL SECURITY;
CREATE POLICY recruitment_interview_evaluation_legal_gate
  ON hr.recruitment_interview_evaluation AS RESTRICTIVE
  FOR ALL USING (false) WITH CHECK (false);
REVOKE ALL PRIVILEGES ON TABLE hr.recruitment_interview_evaluation FROM hr_app;

ALTER TABLE hr.recruitment_interview_evaluation_event FORCE ROW LEVEL SECURITY;
CREATE POLICY recruitment_interview_evaluation_event_legal_gate
  ON hr.recruitment_interview_evaluation_event AS RESTRICTIVE
  FOR ALL USING (false) WITH CHECK (false);
REVOKE ALL PRIVILEGES ON TABLE hr.recruitment_interview_evaluation_event FROM hr_app;
