-- Keep the creator UUID as historical audit data even after account deletion.
ALTER TABLE hr.company_leave_pay_policy
  DROP CONSTRAINT company_leave_pay_policy_created_by_fkey;
