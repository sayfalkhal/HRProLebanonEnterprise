-- F13 referral access policy scaffold. Keep the T088 false activation gates
-- and privilege revocations in place until privacy and integration approval.
-- All request scope is derived from the stored recruitment request branch.

CREATE OR REPLACE FUNCTION hr.recruitment_scope_access(
  p_company uuid,p_branch uuid,p_permission text
) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path=pg_catalog,hr AS $$
  SELECT EXISTS (
      SELECT 1 FROM hr.app_user u JOIN hr.membership m
        ON m.user_id=u.id AND m.company_id=p_company
      JOIN hr.company c ON c.id=p_company AND c.archived_at IS NULL
      WHERE u.id=hr.actor_id() AND u.disabled_at IS NULL
    )
    AND (p_permission IN (
      'recruitment.request.read','recruitment.request.manage',
      'recruitment.approve.hr','recruitment.approve.senior',
      'recruitment_request.budget_exception.approve',
      'recruitment.approval_policy.manage',
      'recruitment.candidate_invitation.read',
      'recruitment.candidate_invitation.manage',
      'recruitment.offer.manage','recruitment.offer.approve',
      'recruitment.offer.respond',
      'recruitment.interview.read','recruitment.interview.assign',
      'recruitment.interview.evaluate','recruitment.interview.notes.read',
      'recruitment.referral.create','recruitment.referral.review',
      'recruitment.referral.decide','recruitment.referral.withdraw'
    ) OR p_permission ~ '^recruitment[.]approve[.]inserted[.][a-z][a-z0-9_]{1,39}$')
    AND CASE
      WHEN p_permission='recruitment.approval_policy.manage'
        THEN p_branch IS NULL AND hr.can_access(p_company,p_permission)
      WHEN p_branch IS NULL THEN
        hr.can_access(p_company,p_permission)
        OR (p_permission='recruitment.request.read'
          AND (hr.can_access(p_company,'recruitment.request.manage')
            OR hr.recruitment_any_approver_access(p_company,NULL)))
      ELSE
        hr.can_access_branch(p_company,p_branch,p_permission)
        OR (p_permission='recruitment.request.read'
          AND (hr.can_access_branch(p_company,p_branch,'recruitment.request.manage')
            OR hr.recruitment_any_approver_access(p_company,p_branch)))
    END
$$;
REVOKE ALL ON FUNCTION hr.recruitment_scope_access(uuid,uuid,text) FROM PUBLIC;

-- No SELECT policy is defined: referral rows contain opaque F10 identity and
-- consent identifiers. Later API work must return only approved fields.
CREATE POLICY recruitment_referral_insert_scoped
  ON hr.recruitment_referral FOR INSERT
  WITH CHECK (
    status='submitted' AND version=1
    AND hr.recruitment_request_has_access(
      company_id,request_id,'recruitment.referral.create')
  );

CREATE POLICY recruitment_referral_review_scoped
  ON hr.recruitment_referral FOR UPDATE
  USING (
    status='submitted' AND created_by<>hr.actor_id()
    AND hr.recruitment_request_has_access(
      company_id,request_id,'recruitment.referral.review')
  )
  WITH CHECK (
    status='under_review' AND created_by<>hr.actor_id()
    AND hr.recruitment_request_has_access(
      company_id,request_id,'recruitment.referral.review')
  );

CREATE POLICY recruitment_referral_decide_scoped
  ON hr.recruitment_referral FOR UPDATE
  USING (
    status='under_review' AND created_by<>hr.actor_id()
    AND hr.recruitment_request_has_access(
      company_id,request_id,'recruitment.referral.decide')
  )
  WITH CHECK (
    status IN ('accepted','rejected') AND created_by<>hr.actor_id()
    AND hr.recruitment_request_has_access(
      company_id,request_id,'recruitment.referral.decide')
  );

CREATE POLICY recruitment_referral_withdraw_scoped
  ON hr.recruitment_referral FOR UPDATE
  USING (
    status='submitted' AND created_by=hr.actor_id()
    AND hr.recruitment_request_has_access(
      company_id,request_id,'recruitment.referral.withdraw')
  )
  WITH CHECK (
    status='withdrawn' AND created_by=hr.actor_id()
    AND hr.recruitment_request_has_access(
      company_id,request_id,'recruitment.referral.withdraw')
  );

-- T088 restrictive activation gates continue to deny every operation. No
-- application table grants or default role permissions are introduced here.
REVOKE ALL PRIVILEGES ON TABLE hr.recruitment_referral FROM PUBLIC,hr_app;
REVOKE ALL PRIVILEGES ON TABLE hr.recruitment_referral_event FROM PUBLIC,hr_app;
