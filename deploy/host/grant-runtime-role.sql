GRANT CONNECT ON DATABASE hrpro TO hrpro_api;
GRANT USAGE ON SCHEMA hr TO hrpro_api;
GRANT SELECT ON hr.company, hr.membership, hr.permission_grant, hr.app_user,
  hr.user_company_role, hr.company_role, hr.role_permission TO hrpro_api;
GRANT EXECUTE ON FUNCTION hr.can_access(uuid,text) TO hrpro_api;
GRANT EXECUTE ON FUNCTION hr.l07_lock_authz_scope(uuid,uuid[],text),
  hr.l07_preflight_employee_batch(uuid,uuid,bytea,text,uuid[],uuid[],uuid[]) TO hrpro_api;
GRANT EXECUTE ON FUNCTION hr.delete_payroll_employee_calculation(uuid,uuid,uuid[]) TO hrpro_api;
GRANT EXECUTE ON FUNCTION hr.write_company(text,uuid,integer,uuid,jsonb) TO hrpro_api;
GRANT EXECUTE ON FUNCTION hr.contract_expiry_alert_page(uuid,bytea,integer,jsonb) TO hrpro_api;
GRANT SELECT, INSERT, UPDATE(revoked_at) ON hr.session TO hrpro_api;
GRANT INSERT ON hr.audit_event TO hrpro_api;
GRANT SELECT, INSERT, UPDATE(response) ON hr.operation_receipt TO hrpro_api;
GRANT SELECT, INSERT, UPDATE(code,name_ar,name_en,name_fr,version,archived_at)
  ON hr.branch TO hrpro_api;
GRANT SELECT ON hr.company_creator TO hrpro_api;
GRANT SELECT, INSERT, UPDATE(code,branch_id,parent_id,kind,name_ar,name_en,name_fr,version,archived_at)
  ON hr.organization_unit TO hrpro_api;
GRANT SELECT, INSERT, UPDATE(employee_no,status,hire_date,branch_id,organization_unit_id,version,archived_at,updated_at)
  ON hr.employee TO hrpro_api;
GRANT SELECT, INSERT, UPDATE(payload_ciphertext,updated_at)
  ON hr.employee_private TO hrpro_api;
GRANT SELECT, INSERT ON hr.employee_history TO hrpro_api;
GRANT SELECT, INSERT ON hr.employee_service_history_event TO hrpro_api;
REVOKE UPDATE, DELETE ON hr.employee_service_history_event FROM hrpro_api;
GRANT SELECT, INSERT ON hr.employee_leave_balance_ledger,
  hr.employee_leave_balance_opening_request,
  hr.employee_leave_balance_opening_review TO hrpro_api;
GRANT EXECUTE ON FUNCTION hr.leave_balance_policies_for_employee(
  uuid,uuid,text) TO hrpro_api;
REVOKE UPDATE, DELETE ON hr.employee_leave_balance_ledger,
  hr.employee_leave_balance_opening_request,
  hr.employee_leave_balance_opening_review FROM hrpro_api;
GRANT SELECT,INSERT ON hr.expense_claim,hr.expense_claim_revision,
  hr.expense_claim_event TO hrpro_api;
GRANT UPDATE(status,version,current_revision,updated_at) ON hr.expense_claim
  TO hrpro_api;
GRANT SELECT,INSERT ON hr.expense_claim_category,hr.expense_claim_currency,
  hr.expense_claim_review_policy,hr.expense_claim_config_event,
  hr.expense_claim_review_cycle,hr.expense_claim_review_step,
  hr.expense_claim_review_decision TO hrpro_api;
GRANT UPDATE(status,version,current_revision,current_cycle,updated_at)
  ON hr.expense_claim TO hrpro_api;
GRANT UPDATE(code,label_ar,label_en,label_fr,active,version,updated_by,updated_at)
  ON hr.expense_claim_category TO hrpro_api;
GRANT UPDATE(active,version,updated_by,updated_at)
  ON hr.expense_claim_currency TO hrpro_api;
GRANT UPDATE(reviewer_user_ids,active,version,updated_by,updated_at)
  ON hr.expense_claim_review_policy TO hrpro_api;
GRANT UPDATE(status) ON hr.expense_claim_review_cycle TO hrpro_api;
GRANT USAGE,SELECT ON SEQUENCE hr.expense_claim_config_event_id_seq TO hrpro_api;
GRANT EXECUTE ON FUNCTION hr.expense_claim_user_has_permission(uuid,uuid,uuid,text),
  hr.expense_claim_config_access(uuid,uuid) TO hrpro_api;
GRANT EXECUTE ON FUNCTION hr.expense_claim_actor_on_cycle(uuid,uuid,integer)
  TO hrpro_api;
GRANT EXECUTE ON FUNCTION hr.expense_claim_workflow_employee_access(uuid,uuid,text)
  TO hrpro_api;
GRANT EXECUTE ON FUNCTION hr.open_expense_claim_review_cycle(uuid,uuid,uuid,integer,integer,uuid)
  TO hrpro_api;
GRANT SELECT,INSERT ON hr.expense_claim_limit_policy TO hrpro_api;
GRANT EXECUTE ON FUNCTION hr.update_expense_claim_limit_policy(
  uuid,uuid,uuid,integer,date,date,text,numeric,boolean) TO hrpro_api;
REVOKE UPDATE,DELETE ON hr.expense_claim_limit_policy FROM hrpro_api;
REVOKE UPDATE,DELETE ON hr.expense_claim_config_event,
  hr.expense_claim_review_step,hr.expense_claim_review_decision FROM hrpro_api;
GRANT USAGE,SELECT ON SEQUENCE hr.expense_claim_event_id_seq TO hrpro_api;
GRANT EXECUTE ON FUNCTION hr.expense_claim_employee_access(uuid,uuid,text)
  TO hrpro_api;
GRANT EXECUTE ON FUNCTION hr.expense_claim_employee_snapshot(uuid,uuid,text)
  TO hrpro_api;
REVOKE UPDATE,DELETE ON hr.expense_claim,hr.expense_claim_revision,
  hr.expense_claim_event FROM hrpro_api;
GRANT UPDATE(status,version,current_revision,updated_at) ON hr.expense_claim
  TO hrpro_api;
GRANT SELECT ON hr.employee_leave_balance_lot TO hrpro_api;
GRANT SELECT, INSERT ON hr.employee_leave_balance_lot_allocation TO hrpro_api;
REVOKE UPDATE, DELETE ON hr.employee_leave_balance_lot,
  hr.employee_leave_balance_lot_allocation FROM hrpro_api;
GRANT SELECT, INSERT ON hr.employee_contract_eligibility_event TO hrpro_api;
GRANT USAGE, SELECT ON SEQUENCE hr.employee_contract_eligibility_event_id_seq TO hrpro_api;
REVOKE UPDATE, DELETE ON hr.employee_contract_eligibility_event FROM hrpro_api;
GRANT SELECT, INSERT ON hr.employee_compensation TO hrpro_api;
GRANT SELECT, INSERT ON hr.employee_promotion TO hrpro_api;
GRANT SELECT, INSERT ON hr.employee_work_schedule_change TO hrpro_api;
-- F44 employee goals (migration119): only current goal state is mutable;
-- revisions, participants, actuals, reviews, and events are append-only.
GRANT SELECT, INSERT, UPDATE ON hr.employee_goal TO hrpro_api;
GRANT SELECT, INSERT ON hr.employee_goal_revision,
  hr.employee_goal_revision_participant, hr.employee_goal_actual,
  hr.employee_goal_review, hr.employee_goal_event TO hrpro_api;
GRANT USAGE, SELECT ON SEQUENCE hr.employee_goal_event_id_seq TO hrpro_api;
REVOKE DELETE ON hr.employee_goal FROM hrpro_api;
REVOKE UPDATE, DELETE ON hr.employee_goal_revision,
  hr.employee_goal_revision_participant, hr.employee_goal_actual,
  hr.employee_goal_review, hr.employee_goal_event FROM hrpro_api;
GRANT EXECUTE ON FUNCTION hr.employee_goal_has_access(uuid,uuid,text),
  hr.employee_goal_team_branch(uuid,uuid,text),
  hr.employee_goal_branch_scope(uuid,uuid,text),
  hr.employee_goal_employee_scope(uuid,uuid,text) TO hrpro_api;
GRANT SELECT, INSERT ON hr.attendance_punch TO hrpro_api;
GRANT SELECT, INSERT ON hr.attendance_correction TO hrpro_api;
GRANT SELECT, INSERT ON hr.attendance_correction_decision TO hrpro_api;
GRANT SELECT, INSERT ON hr.attendance_period, hr.attendance_period_event TO hrpro_api;
GRANT SELECT, INSERT ON hr.attendance_holiday_applicability_rule,
  hr.attendance_period_holiday_snapshot,
  hr.attendance_period_holiday_snapshot_set,
  hr.attendance_period_holiday_snapshot_rule_source TO hrpro_api;
REVOKE UPDATE,DELETE ON hr.attendance_period_holiday_snapshot_rule_source
  FROM hrpro_api;
GRANT EXECUTE ON FUNCTION hr.attendance_holiday_branch_rule_may_apply(
  uuid,uuid,uuid,date) TO hrpro_api;
GRANT EXECUTE ON FUNCTION hr.attendance_employment_type_is_active(
  uuid,uuid) TO hrpro_api;
GRANT EXECUTE ON FUNCTION hr.attendance_has_hidden_type_holiday_rule(
  uuid,uuid[],date,date) TO hrpro_api;
GRANT SELECT, INSERT ON hr.attendance_punch_assignment TO hrpro_api;
GRANT SELECT, INSERT ON hr.attendance_overtime_request, hr.attendance_overtime_decision TO hrpro_api;
GRANT SELECT, INSERT, UPDATE(archived_at) ON hr.attendance_company_holiday TO hrpro_api;
GRANT SELECT, INSERT ON hr.attendance_holiday_applicability_review TO hrpro_api;
GRANT SELECT, INSERT ON hr.attendance_night_window TO hrpro_api;
GRANT SELECT, INSERT, UPDATE(last_sync_at,archived_at,automatic_sync,sync_interval_minutes,settings_ciphertext)
  ON hr.attendance_device TO hrpro_api;
GRANT UPDATE(host,port,connection_timeout_ms,communication_settings_updated_at)
  ON hr.attendance_device TO hrpro_api;
GRANT SELECT, INSERT ON hr.attendance_employee_mapping, hr.attendance_device_log, hr.attendance_device_employee_mapping TO hrpro_api;
GRANT SELECT, INSERT, UPDATE(status,version,payload_ciphertext) ON hr.employee_contract TO hrpro_api;
GRANT SELECT, INSERT ON hr.employee_contract_history TO hrpro_api;
GRANT SELECT, INSERT ON hr.employee_contract_revision TO hrpro_api;
GRANT SELECT, INSERT ON hr.employee_contract_approval_event TO hrpro_api;
GRANT SELECT, INSERT, UPDATE(notice_days,updated_by,updated_at)
  ON hr.contract_expiry_settings TO hrpro_api;
GRANT SELECT, INSERT, UPDATE(version,updated_by,payload_ciphertext,updated_at,archived_at)
  ON hr.employee_contract_template TO hrpro_api;
GRANT SELECT, INSERT, UPDATE(archived_at,version) ON hr.employee_document TO hrpro_api;
GRANT SELECT, INSERT ON hr.employee_document_history TO hrpro_api;
GRANT SELECT, INSERT, UPDATE(status,version) ON hr.employee_leave TO hrpro_api;
GRANT SELECT, INSERT ON hr.employee_leave_history TO hrpro_api;
GRANT SELECT, INSERT ON hr.company_leave_pay_policy TO hrpro_api;
GRANT SELECT, INSERT ON hr.payroll_period TO hrpro_api;
GRANT SELECT, INSERT, UPDATE(status) ON hr.payroll_run TO hrpro_api;
GRANT SELECT, INSERT ON hr.payroll_run_line, hr.payroll_run_issue TO hrpro_api;
GRANT SELECT, INSERT ON hr.payroll_run_transition TO hrpro_api;
GRANT SELECT, INSERT ON hr.payroll_run_attendance TO hrpro_api;
GRANT SELECT, INSERT ON hr.payroll_run_commission TO hrpro_api;
GRANT SELECT, INSERT ON hr.payroll_run_bonus TO hrpro_api;
GRANT SELECT, INSERT ON hr.payroll_run_incentive TO hrpro_api;
GRANT SELECT, INSERT ON hr.payroll_run_custom_earning TO hrpro_api;
GRANT SELECT, INSERT ON hr.payroll_run_approved_legal_deduction TO hrpro_api;
GRANT SELECT, INSERT ON hr.payroll_run_custom_deduction TO hrpro_api;
GRANT SELECT, INSERT ON hr.company_absence_deduction_policy TO hrpro_api;
GRANT SELECT, INSERT ON hr.company_lateness_deduction_policy TO hrpro_api;
GRANT SELECT, INSERT ON hr.company_early_departure_deduction_policy TO hrpro_api;
GRANT SELECT, INSERT ON hr.company_night_shift_allowance_policy TO hrpro_api;
GRANT SELECT, INSERT ON hr.company_nssf_deduction_policy TO hrpro_api;
GRANT SELECT, INSERT ON hr.company_payroll_income_tax_policy,
  hr.company_payroll_tax_fx_rate TO hrpro_api;
GRANT SELECT, INSERT ON hr.payroll_run_income_tax_snapshot TO hrpro_api;
-- T064 input snapshots are optional on databases predating migration 164.
DO $$
BEGIN
  IF to_regclass('hr.payroll_run_input_snapshot') IS NOT NULL THEN
    EXECUTE 'GRANT SELECT, INSERT ON hr.payroll_run_input_snapshot TO hrpro_api';
    EXECUTE 'REVOKE UPDATE, DELETE ON hr.payroll_run_input_snapshot FROM hrpro_api';
  END IF;
END
$$;
-- T056 compensatory minute balances are append-only. The application may
-- insert policy versions and ledger events, but cannot rewrite their history.
DO $$
BEGIN
  IF to_regclass('hr.company_compensatory_leave_policy') IS NOT NULL THEN
    EXECUTE 'GRANT SELECT, INSERT ON hr.company_compensatory_leave_policy TO hrpro_api';
    EXECUTE 'REVOKE UPDATE, DELETE ON hr.company_compensatory_leave_policy FROM hrpro_api';
  END IF;
  IF to_regclass('hr.employee_compensatory_leave_ledger') IS NOT NULL THEN
    EXECUTE 'GRANT SELECT, INSERT ON hr.employee_compensatory_leave_ledger TO hrpro_api';
    EXECUTE 'REVOKE UPDATE, DELETE ON hr.employee_compensatory_leave_ledger FROM hrpro_api';
  END IF;
  IF to_regclass('hr.attendance_overtime_decision_cancellation') IS NOT NULL THEN
    EXECUTE 'GRANT SELECT, INSERT ON hr.attendance_overtime_decision_cancellation TO hrpro_api';
    EXECUTE 'REVOKE UPDATE, DELETE ON hr.attendance_overtime_decision_cancellation FROM hrpro_api';
  END IF;
  IF to_regclass('hr.employee_compensatory_leave_balance') IS NOT NULL THEN
    EXECUTE 'GRANT SELECT ON hr.employee_compensatory_leave_balance TO hrpro_api';
  END IF;
END
$$;
-- T051 reversal records are optional until migration 161 is applied. Bootstrap
-- roles are created after migrations, so apply the same least-privilege grants
-- here for fresh installations.
DO $$
BEGIN
  IF to_regclass('hr.employee_leave_consumption_ledger') IS NOT NULL THEN
    EXECUTE 'GRANT SELECT, INSERT ON hr.employee_leave_consumption_ledger TO hrpro_api';
    EXECUTE 'REVOKE UPDATE, DELETE ON hr.employee_leave_consumption_ledger FROM hrpro_api';
  END IF;
  IF to_regclass('hr.employee_leave_balance_debit_link') IS NOT NULL THEN
    EXECUTE 'GRANT SELECT, INSERT ON hr.employee_leave_balance_debit_link TO hrpro_api';
    EXECUTE 'REVOKE UPDATE, DELETE ON hr.employee_leave_balance_debit_link FROM hrpro_api';
  END IF;
  IF to_regclass('hr.employee_leave_balance_lot_allocation_reversal') IS NOT NULL THEN
    EXECUTE 'GRANT SELECT, INSERT ON hr.employee_leave_balance_lot_allocation_reversal TO hrpro_api';
    EXECUTE 'REVOKE UPDATE, DELETE ON hr.employee_leave_balance_lot_allocation_reversal FROM hrpro_api';
  END IF;
  IF to_regclass('hr.employee_leave_balance_lot_allocation_net') IS NOT NULL THEN
    EXECUTE 'GRANT SELECT ON hr.employee_leave_balance_lot_allocation_net TO hrpro_api';
  END IF;
  IF to_regprocedure('hr.leave_approval_is_non_consuming(uuid,uuid,uuid,integer)') IS NOT NULL THEN
    EXECUTE 'GRANT EXECUTE ON FUNCTION hr.leave_approval_is_non_consuming(uuid,uuid,uuid,integer) TO hrpro_api';
  END IF;
END
$$;
GRANT SELECT, INSERT ON hr.payroll_run_correction TO hrpro_api;
GRANT UPDATE(status,decided_by,decision_operation,decided_at,corrective_run_id)
  ON hr.payroll_run_correction TO hrpro_api;
GRANT SELECT, INSERT ON hr.payroll_run_payment TO hrpro_api;
GRANT SELECT, INSERT ON hr.payroll_accounting_export TO hrpro_api;
GRANT SELECT, INSERT, UPDATE(status,version,payload_ciphertext) ON hr.employee_loan TO hrpro_api;
GRANT SELECT, INSERT ON hr.employee_loan_history TO hrpro_api;
GRANT SELECT, INSERT, UPDATE(status,version,payload_ciphertext) ON hr.employee_asset TO hrpro_api;
GRANT SELECT, INSERT ON hr.employee_asset_history TO hrpro_api;
GRANT SELECT, INSERT ON hr.employee_performance_review TO hrpro_api;
GRANT SELECT, INSERT ON hr.employee_performance_history TO hrpro_api;
GRANT SELECT, INSERT, UPDATE(status,version,payload_ciphertext)
  ON hr.employee_training_record TO hrpro_api;
GRANT SELECT, INSERT ON hr.employee_training_history TO hrpro_api;
GRANT SELECT, INSERT, UPDATE(status,version,payload_ciphertext)
  ON hr.employee_disciplinary_record TO hrpro_api;
GRANT SELECT, INSERT ON hr.employee_disciplinary_history TO hrpro_api;
GRANT SELECT, INSERT, UPDATE(version,payload_ciphertext,updated_at)
  ON hr.employee_profile_photo TO hrpro_api;
GRANT SELECT, INSERT, DELETE ON hr.employee_private_index TO hrpro_api;
GRANT SELECT ON hr.job_title TO hrpro_api;
GRANT INSERT(company_id,code,name_ar,name_en,name_fr) ON hr.job_title TO hrpro_api;
GRANT UPDATE(code,name_ar,name_en,name_fr,version,archived_at)
  ON hr.job_title TO hrpro_api;
GRANT SELECT, INSERT ON hr.employee_job_title_assignment TO hrpro_api;
GRANT SELECT ON hr.employee_grade TO hrpro_api;
GRANT INSERT(company_id,code,name_ar,name_en,name_fr)
  ON hr.employee_grade TO hrpro_api;
GRANT UPDATE(code,name_ar,name_en,name_fr,version,archived_at)
  ON hr.employee_grade TO hrpro_api;
GRANT SELECT, INSERT ON hr.employee_grade_assignment TO hrpro_api;
GRANT SELECT ON hr.employment_type TO hrpro_api;
GRANT INSERT(company_id,code,classification,name_ar,name_en,name_fr)
  ON hr.employment_type TO hrpro_api;
GRANT UPDATE(code,classification,name_ar,name_en,name_fr,version,archived_at)
  ON hr.employment_type TO hrpro_api;
GRANT SELECT, INSERT ON hr.employee_employment_type_assignment TO hrpro_api;
GRANT UPDATE(role_version) ON hr.membership TO hrpro_api;
GRANT INSERT, DELETE ON hr.user_company_role TO hrpro_api;
GRANT SELECT, INSERT, DELETE ON hr.user_branch_role TO hrpro_api;
GRANT SELECT, INSERT, UPDATE ON hr.user_branch_role_version TO hrpro_api;
GRANT EXECUTE ON FUNCTION hr.can_access_branch(uuid,uuid,text) TO hrpro_api;
GRANT EXECUTE ON FUNCTION hr.valid_branch_scope(uuid[]) TO hrpro_api;
GRANT EXECUTE ON FUNCTION hr.valid_permission_scope(text[]) TO hrpro_api;
GRANT EXECUTE ON FUNCTION hr.employee_has_access(uuid,uuid,text) TO hrpro_api;
GRANT EXECUTE ON FUNCTION hr.lock_authorized_employee(uuid,uuid,text[]) TO hrpro_api;
GRANT EXECUTE ON FUNCTION hr.attendance_branch_access(uuid,uuid,text) TO hrpro_api;
GRANT EXECUTE ON FUNCTION hr.attendance_branch_write_access(uuid,uuid,text) TO hrpro_api;
GRANT EXECUTE ON FUNCTION hr.attendance_branch_read_access(uuid,uuid) TO hrpro_api;
GRANT EXECUTE ON FUNCTION hr.attendance_branch_is_active(uuid,uuid) TO hrpro_api;
GRANT EXECUTE ON FUNCTION hr.attendance_employee_has_access(uuid,uuid,text) TO hrpro_api;
GRANT EXECUTE ON FUNCTION hr.attendance_employee_write_access(uuid,uuid,text) TO hrpro_api;
GRANT EXECUTE ON FUNCTION hr.attendance_device_has_access(uuid,uuid,text) TO hrpro_api;
GRANT EXECUTE ON FUNCTION hr.attendance_device_write_access(uuid,uuid,text) TO hrpro_api;
GRANT EXECUTE ON FUNCTION hr.attendance_punch_scope(uuid,uuid) TO hrpro_api;
GRANT EXECUTE ON FUNCTION hr.attendance_punch_has_access(uuid,uuid,text) TO hrpro_api;
GRANT EXECUTE ON FUNCTION hr.attendance_punch_write_access(uuid,uuid,text) TO hrpro_api;
GRANT EXECUTE ON FUNCTION hr.attendance_punch_source_access(uuid,uuid,uuid,text) TO hrpro_api;
GRANT EXECUTE ON FUNCTION hr.attendance_punch_assignment_access(uuid,uuid,uuid,text) TO hrpro_api;
GRANT EXECUTE ON FUNCTION hr.attendance_device_employee_access(uuid,uuid,uuid,text) TO hrpro_api;
GRANT EXECUTE ON FUNCTION hr.attendance_device_employee_write_access(uuid,uuid,uuid,text) TO hrpro_api;
GRANT EXECUTE ON FUNCTION hr.attendance_device_mapping_target(uuid,uuid,bytea) TO hrpro_api;
GRANT EXECUTE ON FUNCTION hr.attendance_report_config_access(uuid) TO hrpro_api;
GRANT EXECUTE ON FUNCTION hr.attendance_period_is_open(uuid,uuid[],timestamptz) TO hrpro_api;
-- F47 fleet foundation (migration 116).
GRANT SELECT, INSERT, UPDATE ON hr.fleet_vehicle, hr.fleet_assignment TO hrpro_api;
GRANT SELECT, INSERT ON hr.fleet_service_record, hr.fleet_expense_record, hr.fleet_event TO hrpro_api;
GRANT USAGE, SELECT ON SEQUENCE hr.fleet_event_id_seq TO hrpro_api;
GRANT EXECUTE ON FUNCTION hr.fleet_scope_access(uuid,uuid,text),
  hr.fleet_has_read_scope(uuid),
  hr.fleet_vehicle_scope(uuid,uuid), hr.fleet_vehicle_history(uuid,uuid),
  hr.fleet_vehicle_report(uuid,uuid,date,date),
  hr.fleet_currency_summary(uuid,uuid,date,date) TO hrpro_api;
REVOKE UPDATE, DELETE ON hr.fleet_event, hr.fleet_service_record, hr.fleet_expense_record FROM hrpro_api;
-- F46 training catalog/session foundation (migration 117).
GRANT SELECT, INSERT, UPDATE ON hr.training_provider, hr.training_instructor,
  hr.training_course, hr.training_session, hr.training_registration,
  hr.training_result TO hrpro_api;
GRANT SELECT, INSERT ON hr.training_session_instructor, hr.training_event TO hrpro_api;
GRANT USAGE, SELECT ON SEQUENCE hr.training_event_id_seq TO hrpro_api;
GRANT EXECUTE ON FUNCTION hr.training_registration_capacity_count(uuid,uuid) TO hrpro_api;
GRANT EXECUTE ON FUNCTION hr.training_can_access_any_branch(uuid,text) TO hrpro_api;
REVOKE DELETE ON hr.training_provider, hr.training_instructor, hr.training_course,
  hr.training_session, hr.training_registration, hr.training_result,
  hr.training_session_instructor FROM hrpro_api;
REVOKE UPDATE, DELETE ON hr.training_event, hr.training_session_instructor FROM hrpro_api;
-- F43 travel authorization estimates and approval routing (migration 118).
GRANT SELECT, INSERT, UPDATE ON hr.travel_approval_policy, hr.travel_request
  TO hrpro_api;
GRANT SELECT, INSERT ON hr.travel_policy_event, hr.travel_request_revision,
  hr.travel_approval_step, hr.travel_approval_decision, hr.travel_event
  TO hrpro_api;
GRANT USAGE, SELECT ON SEQUENCE hr.travel_policy_event_id_seq,
  hr.travel_event_id_seq TO hrpro_api;
GRANT EXECUTE ON FUNCTION hr.travel_scope_access(uuid,uuid,text),
  hr.travel_manage_branches(uuid), hr.travel_eligible_reviewers(uuid,uuid),
  hr.travel_user_has_permission(uuid,uuid,uuid,text) TO hrpro_api;
REVOKE DELETE ON hr.travel_approval_policy, hr.travel_request,
  hr.travel_policy_event, hr.travel_request_revision, hr.travel_approval_step,
  hr.travel_approval_decision, hr.travel_event FROM hrpro_api;
REVOKE UPDATE, DELETE ON hr.travel_policy_event, hr.travel_request_revision,
  hr.travel_approval_step, hr.travel_approval_decision, hr.travel_event FROM hrpro_api;
-- F43 actual expense links to F42 claims (migration 122).
GRANT SELECT, INSERT ON hr.travel_expense_claim_link TO hrpro_api;
GRANT SELECT ON hr.travel_expense_claim_link_event TO hrpro_api;
GRANT USAGE, SELECT ON SEQUENCE
  hr.travel_expense_claim_link_event_id_seq TO hrpro_api;
GRANT EXECUTE ON FUNCTION
  hr.travel_expense_claim_links_for_employee(uuid,uuid),
  hr.travel_expense_claim_link_context(uuid,uuid,uuid),
  hr.lock_travel_expense_claim_link_context(uuid,uuid,uuid) TO hrpro_api;
REVOKE UPDATE, DELETE ON hr.travel_expense_claim_link,
  hr.travel_expense_claim_link_event FROM hrpro_api;
-- F38 benefits: catalog writes are company-scoped; enrollment state is
-- versioned, while revisions, dependent payloads, links, and history append.
GRANT SELECT, INSERT ON hr.benefit_provider,
  hr.benefit_coverage_category, hr.benefit_plan TO hrpro_api;
GRANT UPDATE(code,name_ar,name_en,name_fr,status,version,updated_at)
  ON hr.benefit_provider, hr.benefit_coverage_category TO hrpro_api;
GRANT UPDATE(status,version,updated_at) ON hr.benefit_plan TO hrpro_api;
GRANT SELECT, INSERT ON hr.benefit_plan_version TO hrpro_api;
GRANT SELECT, INSERT, UPDATE(status,version,ended_on,updated_at)
  ON hr.employee_benefit_enrollment TO hrpro_api;
GRANT SELECT, INSERT ON hr.employee_benefit_enrollment_revision,
  hr.employee_benefit_enrollment_dependents,
  hr.employee_benefit_enrollment_document,
  hr.employee_benefit_enrollment_history TO hrpro_api;
GRANT USAGE, SELECT ON SEQUENCE
  hr.employee_benefit_enrollment_history_id_seq TO hrpro_api;
GRANT EXECUTE ON FUNCTION hr.benefit_employee_has_access(uuid,uuid,text),
  hr.benefit_catalog_access(uuid) TO hrpro_api;
GRANT EXECUTE ON FUNCTION hr.guard_employee_benefit_enrollment() TO hrpro_api;
-- F41 non-calculating EOS source registry (migration 121).
GRANT SELECT, INSERT ON hr.employee_eos_policy_source_version TO hrpro_api;
REVOKE UPDATE, DELETE ON hr.employee_eos_policy_source_version FROM hrpro_api;
-- F45 employee performance cycles (migration 125).
GRANT SELECT, INSERT ON hr.employee_performance_cycle,
  hr.employee_performance_cycle_subject, hr.employee_performance_cycle_event
  TO hrpro_api;
REVOKE UPDATE,DELETE ON hr.employee_performance_cycle,
  hr.employee_performance_cycle_subject, hr.employee_performance_cycle_event
  FROM hrpro_api;
GRANT UPDATE(status,version,updated_at,updated_by)
  ON hr.employee_performance_cycle TO hrpro_api;
GRANT USAGE,SELECT ON SEQUENCE
  hr.employee_performance_cycle_event_id_seq TO hrpro_api;
GRANT EXECUTE ON FUNCTION hr.employee_performance_cycle_scope_access(uuid,uuid,text)
  TO hrpro_api;
REVOKE UPDATE,DELETE ON hr.employee_performance_cycle_subject,
  hr.employee_performance_cycle_event FROM hrpro_api;
REVOKE DELETE ON hr.employee_performance_cycle FROM hrpro_api;
-- F25 shift requests and branch-scoped schedule approval (migrations 127/128).
GRANT SELECT, INSERT ON hr.employee_shift_request TO hrpro_api;
GRANT UPDATE(status,version,peer_decision,peer_reason,peer_responded_by,
  peer_responded_at,withdrawn_by,withdrawn_at,updated_at,approval_step)
  ON hr.employee_shift_request TO hrpro_api;
REVOKE DELETE ON hr.employee_shift_request FROM hrpro_api;
GRANT SELECT ON hr.employee_shift_request_event TO hrpro_api;
REVOKE INSERT,UPDATE,DELETE ON hr.employee_shift_request_event FROM hrpro_api;
GRANT SELECT,INSERT ON hr.employee_shift_approval_policy TO hrpro_api;
REVOKE UPDATE ON hr.employee_shift_approval_policy FROM hrpro_api;
GRANT UPDATE(active,version,updated_by,updated_at)
  ON hr.employee_shift_approval_policy TO hrpro_api;
GRANT SELECT,INSERT,DELETE ON hr.employee_shift_approval_policy_stage TO hrpro_api;
REVOKE UPDATE ON hr.employee_shift_approval_policy_stage FROM hrpro_api;
GRANT SELECT ON hr.employee_shift_approval_decision TO hrpro_api;
REVOKE UPDATE ON hr.employee_shift_approval_decision FROM hrpro_api;
GRANT UPDATE(decision,reason,actor_id,operation_id,decided_at)
  ON hr.employee_shift_approval_decision TO hrpro_api;
GRANT SELECT,INSERT ON hr.employee_shift_approval_policy_event TO hrpro_api;
REVOKE UPDATE,DELETE ON hr.employee_shift_approval_policy_event FROM hrpro_api;
GRANT USAGE,SELECT ON SEQUENCE hr.employee_shift_approval_policy_event_id_seq TO hrpro_api;
REVOKE ALL ON hr.employee_shift_request_apply_context FROM hrpro_api;
REVOKE ALL ON hr.employee_shift_request_apply_item FROM hrpro_api;
GRANT EXECUTE ON FUNCTION hr.employee_shift_user_has_scope_permission(uuid,uuid,uuid,text),
  hr.employee_shift_actor_on_request(uuid,uuid),
  hr.employee_shift_actor_on_policy(uuid,uuid),
  hr.employee_shift_request_apply_valid(uuid,uuid),
  hr.begin_employee_shift_request_apply(uuid,uuid),
  hr.employee_shift_request_apply_allowed(uuid,uuid),
  hr.complete_employee_shift_request_apply(uuid,uuid),
  hr.end_employee_shift_request_apply(uuid,uuid) TO hrpro_api;

-- F14 onboarding templates and progress (migrations 173/177).
-- Keep status updates column-scoped; task/event history remains append-only.
GRANT SELECT, INSERT ON hr.employee_onboarding_template TO hrpro_api;
REVOKE UPDATE ON hr.employee_onboarding_template FROM hrpro_api;
GRANT UPDATE(name,status,version,updated_by,updated_at,archived_at)
  ON hr.employee_onboarding_template TO hrpro_api;
GRANT SELECT, INSERT ON hr.employee_onboarding_template_step,
  hr.employee_onboarding, hr.employee_onboarding_task TO hrpro_api;
REVOKE UPDATE ON hr.employee_onboarding, hr.employee_onboarding_task
  FROM hrpro_api;
GRANT UPDATE(status,version,updated_at)
  ON hr.employee_onboarding, hr.employee_onboarding_task TO hrpro_api;
GRANT SELECT ON hr.employee_onboarding_event TO hrpro_api;
REVOKE INSERT, UPDATE, DELETE ON hr.employee_onboarding_event FROM hrpro_api;
REVOKE UPDATE, DELETE ON hr.employee_onboarding_template_step FROM hrpro_api;
REVOKE DELETE ON hr.employee_onboarding_template,
  hr.employee_onboarding, hr.employee_onboarding_task FROM hrpro_api;

-- F12 internal offer workflow (migrations 149/151/153/168).
-- Keep terms mutable only through the versioned workflow columns. The
-- lifecycle gate remains inaccessible; this grants only its read helper.
GRANT SELECT, UPDATE(status) ON hr.recruitment_request TO hrpro_api;
GRANT SELECT ON hr.recruitment_candidate_invitation TO hrpro_api;
GRANT SELECT, INSERT ON hr.recruitment_offer TO hrpro_api;
REVOKE UPDATE, DELETE ON hr.recruitment_offer FROM hrpro_api;
GRANT UPDATE(salary_amount,salary_currency,pay_period,expected_start_date,
  expires_at,status,approved_by,approved_at,version,last_change_kind,
  last_changed_by,last_operation,updated_at)
  ON hr.recruitment_offer TO hrpro_api;
GRANT SELECT, INSERT ON hr.recruitment_offer_event TO hrpro_api;
REVOKE UPDATE, DELETE ON hr.recruitment_offer_event FROM hrpro_api;
GRANT EXECUTE ON FUNCTION
  hr.recruitment_request_has_access(uuid,uuid,text),
  hr.recruitment_request_branch_scope(uuid,uuid,text),
  hr.recruitment_candidate_invitation_access(uuid,uuid,text),
  hr.recruitment_offer_access(uuid,uuid,text),
  hr.recruitment_offer_lifecycle_enabled() TO hrpro_api;

-- T076 payroll loan collection evidence (migration 181). Evidence and
-- approvals are append-only; only the active settlement projection can be
-- removed, and the database requires an audited reversal before deletion.
DO $$
BEGIN
  IF to_regclass('hr.employee_loan_installment') IS NOT NULL THEN
    EXECUTE 'GRANT SELECT, INSERT ON hr.employee_loan_installment TO hrpro_api';
    EXECUTE 'REVOKE UPDATE, DELETE ON hr.employee_loan_installment FROM hrpro_api';
  END IF;
  IF to_regclass('hr.payroll_loan_collection_evidence') IS NOT NULL THEN
    EXECUTE 'GRANT SELECT, INSERT ON hr.payroll_loan_collection_evidence TO hrpro_api';
    EXECUTE 'REVOKE UPDATE, DELETE ON hr.payroll_loan_collection_evidence FROM hrpro_api';
  END IF;
  IF to_regclass('hr.payroll_loan_collection_approval') IS NOT NULL THEN
    EXECUTE 'GRANT SELECT, INSERT ON hr.payroll_loan_collection_approval TO hrpro_api';
    EXECUTE 'REVOKE UPDATE, DELETE ON hr.payroll_loan_collection_approval FROM hrpro_api';
  END IF;
  IF to_regclass('hr.payroll_loan_collection_settlement') IS NOT NULL THEN
    EXECUTE 'GRANT SELECT, INSERT, DELETE ON hr.payroll_loan_collection_settlement TO hrpro_api';
    EXECUTE 'REVOKE UPDATE ON hr.payroll_loan_collection_settlement FROM hrpro_api';
  END IF;
  IF to_regclass('hr.payroll_loan_collection_reversal') IS NOT NULL THEN
    EXECUTE 'GRANT SELECT, INSERT ON hr.payroll_loan_collection_reversal TO hrpro_api';
    EXECUTE 'REVOKE UPDATE, DELETE ON hr.payroll_loan_collection_reversal FROM hrpro_api';
  END IF;
END
$$;

