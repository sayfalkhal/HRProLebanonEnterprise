[CmdletBinding()]
param(
  [string]$PostgresBin = 'C:\Program Files\PostgreSQL\17\bin',
  [ValidateRange(1024,65535)][int]$Port = 55472
)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
$root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$local = Join-Path $root '.development\postgres'
$dbDir = Join-Path $local 'cluster'
$passwordFile = Join-Path $local 'owner-password'
$fieldKeyFile = Join-Path $local 'field-key'
New-Item -ItemType Directory -Force -Path $local | Out-Null
if (!(Test-Path -LiteralPath $passwordFile)) {
  [IO.File]::WriteAllText($passwordFile, [Convert]::ToHexString([Security.Cryptography.RandomNumberGenerator]::GetBytes(32)))
}
if (!(Test-Path -LiteralPath $fieldKeyFile)) {
  [IO.File]::WriteAllText($fieldKeyFile, [Convert]::ToBase64String([Security.Cryptography.RandomNumberGenerator]::GetBytes(32)))
}
if ([Convert]::FromBase64String([IO.File]::ReadAllText($fieldKeyFile).Trim()).Length -ne 32) {
  throw 'Invalid development field-encryption key.'
}
$versionFile = Join-Path $dbDir 'PG_VERSION'
if (!(Test-Path -LiteralPath $versionFile)) {
  & (Join-Path $PostgresBin 'initdb.exe') -D $dbDir -U hr_dev_owner -A scram-sha-256 --pwfile $passwordFile --encoding=UTF8 --locale=C
}
$PSNativeCommandUseErrorActionPreference = $false
& (Join-Path $PostgresBin 'pg_ctl.exe') status -D $dbDir 2>$null | Out-Null
$running = $LASTEXITCODE -eq 0
$PSNativeCommandUseErrorActionPreference = $true
if (!$running) {
  & (Join-Path $PostgresBin 'pg_ctl.exe') start -D $dbDir -w -t 20 -l (Join-Path $local 'postgres.log') -o "-h 127.0.0.1 -p $Port"
}
$env:PGPASSWORD = [IO.File]::ReadAllText($passwordFile)
$baseArgs = @('-X','-w','-h','127.0.0.1','-p',"$Port",'-U','hr_dev_owner','-v','ON_ERROR_STOP=1')
$psql = Join-Path $PostgresBin 'psql.exe'
try {
  $dbExists = & $psql @baseArgs -d postgres -tA -c "SELECT 1 FROM pg_database WHERE datname = 'hrpro_development'"
  if ($dbExists -ne '1') { & $psql @baseArgs -d postgres -c 'CREATE DATABASE hrpro_development' }
  & $psql @baseArgs -d hrpro_development -q -c 'CREATE TABLE IF NOT EXISTS public.hr_schema_migration (version text PRIMARY KEY, sha256 text NOT NULL, applied_at timestamptz NOT NULL DEFAULT now()); REVOKE ALL ON public.hr_schema_migration FROM PUBLIC;'
  $files = Get-ChildItem -LiteralPath (Join-Path $root 'db\migrations') -Filter '*.sql' -File | Sort-Object Name
  foreach ($file in $files) {
    if ($file.Name -cnotmatch '^\d{3}_[a-z_]+\.sql$') { throw "Invalid migration name: $($file.Name)" }
    $hash = (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash
    $recorded = & $psql @baseArgs -d hrpro_development -tA -c "SELECT sha256 FROM public.hr_schema_migration WHERE version = '$($file.Name)'"
    if ($recorded -and $recorded -ne $hash) { throw "Changed applied migration: $($file.Name)" }
    if (!$recorded) {
      & $psql @baseArgs -d hrpro_development --single-transaction -f $file.FullName -c "INSERT INTO public.hr_schema_migration(version,sha256) VALUES ('$($file.Name)','$hash')"
    }
  }
  $apiPasswordFile = Join-Path $local 'api-password'
  if (!(Test-Path -LiteralPath $apiPasswordFile)) {
    [IO.File]::WriteAllText($apiPasswordFile, [Convert]::ToHexString([Security.Cryptography.RandomNumberGenerator]::GetBytes(32)))
  }
  $apiPassword = [IO.File]::ReadAllText($apiPasswordFile)
  if ($apiPassword -cnotmatch '^[A-F0-9]{64}$') { throw 'Invalid development credential file format' }
  $roleExists = & $psql @baseArgs -d hrpro_development -tA -c "SELECT 1 FROM pg_roles WHERE rolname='hr_dev_api'"
  if ($roleExists -ne '1') {
    "CREATE ROLE hr_dev_api LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOINHERIT NOBYPASSRLS PASSWORD '$apiPassword';" |
      & $psql @baseArgs -d hrpro_development -q
  }
  & $psql @baseArgs -d hrpro_development -q -c 'GRANT SELECT, INSERT, UPDATE ON hr.fleet_vehicle, hr.fleet_assignment TO hr_dev_api; GRANT SELECT, INSERT ON hr.fleet_service_record, hr.fleet_expense_record, hr.fleet_event TO hr_dev_api; GRANT USAGE, SELECT ON SEQUENCE hr.fleet_event_id_seq TO hr_dev_api; GRANT EXECUTE ON FUNCTION hr.fleet_scope_access(uuid,uuid,text), hr.fleet_has_read_scope(uuid), hr.fleet_vehicle_scope(uuid,uuid), hr.fleet_vehicle_history(uuid,uuid), hr.fleet_vehicle_report(uuid,uuid,date,date), hr.fleet_currency_summary(uuid,uuid,date,date) TO hr_dev_api; REVOKE UPDATE, DELETE ON hr.fleet_event, hr.fleet_service_record, hr.fleet_expense_record FROM hr_dev_api;'
  & $psql @baseArgs -d hrpro_development -q -c 'GRANT SELECT, INSERT, UPDATE ON hr.training_provider, hr.training_instructor, hr.training_course, hr.training_session, hr.training_registration, hr.training_result TO hr_dev_api; GRANT SELECT, INSERT ON hr.training_session_instructor, hr.training_event TO hr_dev_api; GRANT USAGE, SELECT ON SEQUENCE hr.training_event_id_seq TO hr_dev_api; GRANT EXECUTE ON FUNCTION hr.training_registration_capacity_count(uuid,uuid), hr.training_can_access_any_branch(uuid,text) TO hr_dev_api; REVOKE DELETE ON hr.training_provider, hr.training_instructor, hr.training_course, hr.training_session, hr.training_registration, hr.training_result, hr.training_session_instructor FROM hr_dev_api; REVOKE UPDATE, DELETE ON hr.training_session_instructor, hr.training_event FROM hr_dev_api;'
  & $psql @baseArgs -d hrpro_development -q -c 'GRANT SELECT, INSERT, UPDATE ON hr.travel_approval_policy, hr.travel_request TO hr_dev_api; GRANT SELECT, INSERT ON hr.travel_policy_event, hr.travel_request_revision, hr.travel_approval_step, hr.travel_approval_decision, hr.travel_event TO hr_dev_api; GRANT USAGE, SELECT ON SEQUENCE hr.travel_policy_event_id_seq, hr.travel_event_id_seq TO hr_dev_api; GRANT EXECUTE ON FUNCTION hr.travel_scope_access(uuid,uuid,text), hr.travel_manage_branches(uuid), hr.travel_eligible_reviewers(uuid,uuid), hr.travel_user_has_permission(uuid,uuid,uuid,text) TO hr_dev_api; REVOKE DELETE ON hr.travel_approval_policy, hr.travel_request, hr.travel_policy_event, hr.travel_request_revision, hr.travel_approval_step, hr.travel_approval_decision, hr.travel_event FROM hr_dev_api; REVOKE UPDATE, DELETE ON hr.travel_policy_event, hr.travel_request_revision, hr.travel_approval_step, hr.travel_approval_decision, hr.travel_event FROM hr_dev_api;'
  & $psql @baseArgs -d hrpro_development -q -c 'REVOKE CONNECT ON DATABASE postgres FROM PUBLIC; REVOKE CONNECT ON DATABASE template1 FROM PUBLIC; REVOKE CONNECT ON DATABASE hrpro_development FROM PUBLIC; GRANT CONNECT ON DATABASE hrpro_development TO hr_dev_api; GRANT USAGE ON SCHEMA hr TO hr_dev_api; GRANT SELECT ON hr.company, hr.membership, hr.permission_grant, hr.app_user, hr.user_company_role, hr.company_role, hr.role_permission TO hr_dev_api; GRANT EXECUTE ON FUNCTION hr.can_access(uuid,text), hr.can_access_branch(uuid,uuid,text), hr.lock_authorized_employee(uuid,uuid,text[]), hr.l07_lock_authz_scope(uuid,uuid[],text), hr.l07_preflight_employee_batch(uuid,uuid,bytea,text,uuid[],uuid[],uuid[]) TO hr_dev_api; GRANT EXECUTE ON FUNCTION hr.write_company(text,uuid,integer,uuid,jsonb) TO hr_dev_api; GRANT SELECT, INSERT, UPDATE(revoked_at) ON hr.session TO hr_dev_api; GRANT INSERT ON hr.audit_event TO hr_dev_api; GRANT SELECT, INSERT, UPDATE(response) ON hr.operation_receipt TO hr_dev_api; GRANT SELECT, INSERT, UPDATE(code,name_ar,name_en,name_fr,version,archived_at) ON hr.branch TO hr_dev_api; GRANT SELECT ON hr.company_creator TO hr_dev_api; GRANT SELECT, INSERT, UPDATE(code,branch_id,parent_id,kind,name_ar,name_en,name_fr,version,archived_at) ON hr.organization_unit TO hr_dev_api; GRANT SELECT, INSERT, UPDATE(employee_no,status,hire_date,branch_id,organization_unit_id,version,archived_at,updated_at) ON hr.employee TO hr_dev_api; GRANT SELECT, INSERT, UPDATE(payload_ciphertext,updated_at) ON hr.employee_private TO hr_dev_api; GRANT SELECT, INSERT ON hr.employee_history TO hr_dev_api; GRANT SELECT, INSERT, DELETE ON hr.employee_private_index TO hr_dev_api;'
  & $psql @baseArgs -d hrpro_development -q -c 'GRANT SELECT, INSERT ON hr.employee_service_history_event TO hr_dev_api; REVOKE UPDATE, DELETE ON hr.employee_service_history_event FROM hr_dev_api;'
  & $psql @baseArgs -d hrpro_development -q -c 'GRANT SELECT, INSERT ON hr.employee_leave_balance_ledger, hr.employee_leave_balance_opening_request, hr.employee_leave_balance_opening_review TO hr_dev_api; GRANT EXECUTE ON FUNCTION hr.leave_balance_policies_for_employee(uuid,uuid,text) TO hr_dev_api; REVOKE UPDATE, DELETE ON hr.employee_leave_balance_ledger, hr.employee_leave_balance_opening_request, hr.employee_leave_balance_opening_review FROM hr_dev_api;'
  & $psql @baseArgs -d hrpro_development -q -c 'GRANT SELECT, INSERT ON hr.expense_claim, hr.expense_claim_revision, hr.expense_claim_event TO hr_dev_api; GRANT UPDATE(status,version,current_revision,updated_at) ON hr.expense_claim TO hr_dev_api; GRANT USAGE, SELECT ON SEQUENCE hr.expense_claim_event_id_seq TO hr_dev_api; GRANT EXECUTE ON FUNCTION hr.expense_claim_employee_access(uuid,uuid,text), hr.expense_claim_employee_snapshot(uuid,uuid,text) TO hr_dev_api; REVOKE UPDATE, DELETE ON hr.expense_claim, hr.expense_claim_revision, hr.expense_claim_event FROM hr_dev_api; GRANT UPDATE(status,version,current_revision,updated_at) ON hr.expense_claim TO hr_dev_api;'
  & $psql @baseArgs -d hrpro_development -q -c 'GRANT SELECT, INSERT ON hr.expense_claim_category, hr.expense_claim_currency, hr.expense_claim_review_policy, hr.expense_claim_config_event, hr.expense_claim_review_cycle, hr.expense_claim_review_step, hr.expense_claim_review_decision TO hr_dev_api; GRANT UPDATE(status,version,current_revision,current_cycle,updated_at) ON hr.expense_claim TO hr_dev_api; GRANT UPDATE(code,label_ar,label_en,label_fr,active,version,updated_by,updated_at) ON hr.expense_claim_category TO hr_dev_api; GRANT UPDATE(active,version,updated_by,updated_at) ON hr.expense_claim_currency TO hr_dev_api; GRANT UPDATE(reviewer_user_ids,active,version,updated_by,updated_at) ON hr.expense_claim_review_policy TO hr_dev_api; GRANT UPDATE(status) ON hr.expense_claim_review_cycle TO hr_dev_api; GRANT USAGE, SELECT ON SEQUENCE hr.expense_claim_config_event_id_seq TO hr_dev_api; GRANT EXECUTE ON FUNCTION hr.expense_claim_user_has_permission(uuid,uuid,uuid,text), hr.expense_claim_config_access(uuid,uuid), hr.expense_claim_actor_on_cycle(uuid,uuid,integer), hr.expense_claim_workflow_employee_access(uuid,uuid,text), hr.open_expense_claim_review_cycle(uuid,uuid,uuid,integer,integer,uuid) TO hr_dev_api; REVOKE UPDATE, DELETE ON hr.expense_claim_config_event, hr.expense_claim_review_step, hr.expense_claim_review_decision FROM hr_dev_api;'
  & $psql @baseArgs -d hrpro_development -q -c 'GRANT SELECT ON hr.employee_leave_balance_lot TO hr_dev_api; GRANT SELECT, INSERT ON hr.employee_leave_balance_lot_allocation TO hr_dev_api; REVOKE UPDATE, DELETE ON hr.employee_leave_balance_lot, hr.employee_leave_balance_lot_allocation FROM hr_dev_api;'
  & $psql @baseArgs -d hrpro_development -q -c 'GRANT SELECT, INSERT ON hr.employee_contract_eligibility_event TO hr_dev_api; GRANT USAGE, SELECT ON SEQUENCE hr.employee_contract_eligibility_event_id_seq TO hr_dev_api; REVOKE UPDATE, DELETE ON hr.employee_contract_eligibility_event FROM hr_dev_api;'
  & $psql @baseArgs -d hrpro_development -q -c 'GRANT SELECT, INSERT, UPDATE ON hr.employee_goal TO hr_dev_api; GRANT SELECT, INSERT ON hr.employee_goal_revision, hr.employee_goal_revision_participant, hr.employee_goal_actual, hr.employee_goal_review, hr.employee_goal_event TO hr_dev_api; GRANT USAGE, SELECT ON SEQUENCE hr.employee_goal_event_id_seq TO hr_dev_api; REVOKE DELETE ON hr.employee_goal FROM hr_dev_api; REVOKE UPDATE, DELETE ON hr.employee_goal_revision, hr.employee_goal_revision_participant, hr.employee_goal_actual, hr.employee_goal_review, hr.employee_goal_event FROM hr_dev_api; GRANT EXECUTE ON FUNCTION hr.employee_goal_has_access(uuid,uuid,text), hr.employee_goal_team_branch(uuid,uuid,text), hr.employee_goal_branch_scope(uuid,uuid,text), hr.employee_goal_employee_scope(uuid,uuid,text) TO hr_dev_api;'
  & $psql @baseArgs -d hrpro_development -q -c 'GRANT SELECT, INSERT ON hr.employee_compensation TO hr_dev_api;'
  & $psql @baseArgs -d hrpro_development -q -c 'GRANT SELECT, INSERT ON hr.employee_promotion TO hr_dev_api;'
  & $psql @baseArgs -d hrpro_development -q -c 'GRANT SELECT, INSERT ON hr.employee_work_schedule_change TO hr_dev_api;'
  & $psql @baseArgs -d hrpro_development -q -c 'GRANT SELECT, INSERT ON hr.attendance_punch TO hr_dev_api;'
  & $psql @baseArgs -d hrpro_development -q -c 'GRANT SELECT, INSERT ON hr.attendance_correction TO hr_dev_api;'
  & $psql @baseArgs -d hrpro_development -q -c 'GRANT SELECT, INSERT ON hr.attendance_correction_decision TO hr_dev_api;'
  & $psql @baseArgs -d hrpro_development -q -c 'GRANT SELECT, INSERT ON hr.attendance_period, hr.attendance_period_event TO hr_dev_api;'
  & $psql @baseArgs -d hrpro_development -q -c 'GRANT SELECT, INSERT ON hr.attendance_holiday_applicability_rule, hr.attendance_period_holiday_snapshot, hr.attendance_period_holiday_snapshot_set TO hr_dev_api;'
  & $psql @baseArgs -d hrpro_development -q -c 'GRANT EXECUTE ON FUNCTION hr.attendance_holiday_branch_rule_may_apply(uuid,uuid,uuid,date), hr.attendance_employment_type_is_active(uuid,uuid), hr.attendance_has_hidden_type_holiday_rule(uuid,uuid[],date,date) TO hr_dev_api;'
  & $psql @baseArgs -d hrpro_development -q -c 'GRANT SELECT, INSERT ON hr.attendance_punch_assignment TO hr_dev_api;'
  & $psql @baseArgs -d hrpro_development -q -c 'GRANT SELECT, INSERT ON hr.attendance_overtime_request, hr.attendance_overtime_decision TO hr_dev_api;'
  & $psql @baseArgs -d hrpro_development -q -c 'GRANT SELECT, INSERT, UPDATE(archived_at) ON hr.attendance_company_holiday TO hr_dev_api;'
  & $psql @baseArgs -d hrpro_development -q -c 'GRANT SELECT, INSERT ON hr.attendance_holiday_applicability_review TO hr_dev_api;'
  & $psql @baseArgs -d hrpro_development -q -c 'GRANT SELECT, INSERT, UPDATE(last_sync_at,archived_at,automatic_sync,sync_interval_minutes,settings_ciphertext,host,port,connection_timeout_ms,communication_settings_updated_at) ON hr.attendance_device TO hr_dev_api;'
  & $psql @baseArgs -d hrpro_development -q -c 'GRANT SELECT, INSERT ON hr.attendance_employee_mapping, hr.attendance_device_log, hr.attendance_device_employee_mapping TO hr_dev_api;'
  & $psql @baseArgs -d hrpro_development -q -c 'GRANT SELECT, INSERT, UPDATE(status,version,payload_ciphertext) ON hr.employee_contract TO hr_dev_api;'
  & $psql @baseArgs -d hrpro_development -q -c 'GRANT SELECT, INSERT ON hr.employee_contract_history TO hr_dev_api;'
  & $psql @baseArgs -d hrpro_development -q -c 'GRANT SELECT, INSERT ON hr.employee_contract_revision TO hr_dev_api;'
  & $psql @baseArgs -d hrpro_development -q -c 'GRANT SELECT, INSERT ON hr.employee_contract_approval_event TO hr_dev_api;'
  & $psql @baseArgs -d hrpro_development -q -c 'GRANT SELECT, INSERT, UPDATE(notice_days,updated_by,updated_at) ON hr.contract_expiry_settings TO hr_dev_api;'
  & $psql @baseArgs -d hrpro_development -q -c 'GRANT EXECUTE ON FUNCTION hr.contract_expiry_alert_page(uuid,bytea,integer,jsonb) TO hr_dev_api;'
  & $psql @baseArgs -d hrpro_development -q -c 'GRANT SELECT, INSERT, UPDATE(version,updated_by,payload_ciphertext,updated_at,archived_at) ON hr.employee_contract_template TO hr_dev_api;'
  & $psql @baseArgs -d hrpro_development -q -c 'GRANT SELECT, INSERT, UPDATE(archived_at,version) ON hr.employee_document TO hr_dev_api;'
  & $psql @baseArgs -d hrpro_development -q -c 'GRANT SELECT, INSERT ON hr.employee_document_history TO hr_dev_api;'
  & $psql @baseArgs -d hrpro_development -q -c 'GRANT SELECT, INSERT, UPDATE(status,version) ON hr.employee_leave TO hr_dev_api;'
  & $psql @baseArgs -d hrpro_development -q -c 'GRANT SELECT, INSERT ON hr.employee_leave_history TO hr_dev_api;'
  & $psql @baseArgs -d hrpro_development -q -c 'GRANT SELECT, INSERT ON hr.company_leave_pay_policy TO hr_dev_api;'
  & $psql @baseArgs -d hrpro_development -q -c 'GRANT SELECT, INSERT ON hr.payroll_period TO hr_dev_api;'
  & $psql @baseArgs -d hrpro_development -q -c 'GRANT SELECT, INSERT, UPDATE(status) ON hr.payroll_run TO hr_dev_api;'
  & $psql @baseArgs -d hrpro_development -q -c 'GRANT SELECT, INSERT ON hr.payroll_run_line, hr.payroll_run_issue, hr.payroll_run_transition TO hr_dev_api;'
  & $psql @baseArgs -d hrpro_development -q -c 'GRANT SELECT, INSERT ON hr.company_nssf_deduction_policy TO hr_dev_api;'
  & $psql @baseArgs -d hrpro_development -q -c 'GRANT SELECT, INSERT ON hr.company_payroll_income_tax_policy, hr.company_payroll_tax_fx_rate, hr.payroll_run_income_tax_snapshot TO hr_dev_api;'
  & $psql @baseArgs -d hrpro_development -q -c 'DO $$ BEGIN IF to_regclass(''hr.payroll_run_input_snapshot'') IS NOT NULL THEN EXECUTE ''GRANT SELECT, INSERT ON hr.payroll_run_input_snapshot TO hr_dev_api''; EXECUTE ''REVOKE UPDATE, DELETE ON hr.payroll_run_input_snapshot FROM hr_dev_api''; END IF; END $$;'
  & $psql @baseArgs -d hrpro_development -q -c 'DO $$ BEGIN IF to_regclass(''hr.employee_leave_consumption_ledger'') IS NOT NULL THEN EXECUTE ''GRANT SELECT, INSERT ON hr.employee_leave_consumption_ledger TO hr_dev_api''; EXECUTE ''REVOKE UPDATE, DELETE ON hr.employee_leave_consumption_ledger FROM hr_dev_api''; END IF; IF to_regclass(''hr.employee_leave_balance_debit_link'') IS NOT NULL THEN EXECUTE ''GRANT SELECT, INSERT ON hr.employee_leave_balance_debit_link TO hr_dev_api''; EXECUTE ''REVOKE UPDATE, DELETE ON hr.employee_leave_balance_debit_link FROM hr_dev_api''; END IF; IF to_regclass(''hr.employee_leave_balance_lot_allocation_reversal'') IS NOT NULL THEN EXECUTE ''GRANT SELECT, INSERT ON hr.employee_leave_balance_lot_allocation_reversal TO hr_dev_api''; EXECUTE ''REVOKE UPDATE, DELETE ON hr.employee_leave_balance_lot_allocation_reversal FROM hr_dev_api''; END IF; IF to_regclass(''hr.employee_leave_balance_lot_allocation_net'') IS NOT NULL THEN EXECUTE ''GRANT SELECT ON hr.employee_leave_balance_lot_allocation_net TO hr_dev_api''; END IF; IF to_regprocedure(''hr.leave_approval_is_non_consuming(uuid,uuid,uuid,integer)'') IS NOT NULL THEN EXECUTE ''GRANT EXECUTE ON FUNCTION hr.leave_approval_is_non_consuming(uuid,uuid,uuid,integer) TO hr_dev_api''; END IF; END $$;'
  & $psql @baseArgs -d hrpro_development -q -c 'GRANT SELECT, INSERT ON hr.payroll_run_attendance TO hr_dev_api;'
  & $psql @baseArgs -d hrpro_development -q -c 'GRANT SELECT, INSERT ON hr.payroll_run_correction TO hr_dev_api;'
  & $psql @baseArgs -d hrpro_development -q -c 'GRANT UPDATE(status,decided_by,decision_operation,decided_at,corrective_run_id) ON hr.payroll_run_correction TO hr_dev_api;'
  & $psql @baseArgs -d hrpro_development -q -c 'GRANT SELECT, INSERT ON hr.payroll_run_payment TO hr_dev_api;'
  & $psql @baseArgs -d hrpro_development -q -c 'GRANT SELECT, INSERT ON hr.payroll_accounting_export TO hr_dev_api;'
  & $psql @baseArgs -d hrpro_development -q -c 'GRANT SELECT, INSERT, UPDATE(status,version,payload_ciphertext) ON hr.employee_loan TO hr_dev_api;'
  & $psql @baseArgs -d hrpro_development -q -c 'GRANT SELECT, INSERT ON hr.employee_loan_history TO hr_dev_api;'
  & $psql @baseArgs -d hrpro_development -q -c 'GRANT SELECT, INSERT, UPDATE(status,version,payload_ciphertext) ON hr.employee_asset TO hr_dev_api;'
  & $psql @baseArgs -d hrpro_development -q -c 'GRANT SELECT, INSERT ON hr.employee_asset_history TO hr_dev_api;'
  & $psql @baseArgs -d hrpro_development -q -c 'GRANT SELECT, INSERT ON hr.employee_performance_review TO hr_dev_api;'
  & $psql @baseArgs -d hrpro_development -q -c 'GRANT SELECT, INSERT ON hr.employee_performance_history TO hr_dev_api;'
  & $psql @baseArgs -d hrpro_development -q -c 'GRANT SELECT, INSERT, UPDATE(status,version,payload_ciphertext) ON hr.employee_training_record TO hr_dev_api;'
  & $psql @baseArgs -d hrpro_development -q -c 'GRANT SELECT, INSERT ON hr.employee_training_history TO hr_dev_api;'
  & $psql @baseArgs -d hrpro_development -q -c 'GRANT SELECT, INSERT, UPDATE(status,version,payload_ciphertext) ON hr.employee_disciplinary_record TO hr_dev_api;'
  & $psql @baseArgs -d hrpro_development -q -c 'GRANT SELECT, INSERT ON hr.employee_disciplinary_history TO hr_dev_api;'
  & $psql @baseArgs -d hrpro_development -q -c 'GRANT SELECT, INSERT, UPDATE(version,payload_ciphertext,updated_at) ON hr.employee_profile_photo TO hr_dev_api;'
  & $psql @baseArgs -d hrpro_development -q -c 'GRANT SELECT ON hr.employment_type TO hr_dev_api;'
  & $psql @baseArgs -d hrpro_development -q -c 'GRANT INSERT(company_id,code,classification,name_ar,name_en,name_fr) ON hr.employment_type TO hr_dev_api;'
  & $psql @baseArgs -d hrpro_development -q -c 'GRANT UPDATE(code,classification,name_ar,name_en,name_fr,version,archived_at) ON hr.employment_type TO hr_dev_api;'
  & $psql @baseArgs -d hrpro_development -q -c 'GRANT SELECT, INSERT ON hr.employee_employment_type_assignment TO hr_dev_api;'
  & $psql @baseArgs -d hrpro_development -q -c 'GRANT EXECUTE ON FUNCTION hr.employee_has_access(uuid,uuid,text), hr.valid_branch_scope(uuid[]), hr.valid_permission_scope(text[]), hr.attendance_branch_is_active(uuid,uuid), hr.attendance_branch_read_access(uuid,uuid), hr.attendance_branch_access(uuid,uuid,text), hr.attendance_branch_write_access(uuid,uuid,text), hr.attendance_employee_has_access(uuid,uuid,text), hr.attendance_employee_write_access(uuid,uuid,text), hr.attendance_period_is_open(uuid,uuid[],timestamptz) TO hr_dev_api;'
  & $psql @baseArgs -d hrpro_development -q -c 'GRANT SELECT, INSERT ON hr.travel_expense_claim_link TO hr_dev_api; GRANT SELECT ON hr.travel_expense_claim_link_event TO hr_dev_api; GRANT USAGE, SELECT ON SEQUENCE hr.travel_expense_claim_link_event_id_seq TO hr_dev_api; GRANT EXECUTE ON FUNCTION hr.travel_expense_claim_links_for_employee(uuid,uuid), hr.travel_expense_claim_link_context(uuid,uuid,uuid), hr.lock_travel_expense_claim_link_context(uuid,uuid,uuid) TO hr_dev_api; REVOKE UPDATE, DELETE ON hr.travel_expense_claim_link, hr.travel_expense_claim_link_event FROM hr_dev_api;'
  & $psql @baseArgs -d hrpro_development -q -c 'GRANT SELECT, INSERT ON hr.employee_eos_policy_source_version TO hr_dev_api; REVOKE UPDATE, DELETE ON hr.employee_eos_policy_source_version FROM hr_dev_api;'
  & $psql @baseArgs -d hrpro_development -q -c 'GRANT SELECT, INSERT ON hr.expense_claim_limit_policy TO hr_dev_api; GRANT EXECUTE ON FUNCTION hr.update_expense_claim_limit_policy(uuid,uuid,uuid,integer,date,date,text,numeric,boolean) TO hr_dev_api; REVOKE UPDATE, DELETE ON hr.expense_claim_limit_policy FROM hr_dev_api;'
  & $psql @baseArgs -d hrpro_development -q -c 'GRANT SELECT, INSERT ON hr.employee_performance_cycle, hr.employee_performance_cycle_subject, hr.employee_performance_cycle_event TO hr_dev_api; REVOKE UPDATE, DELETE ON hr.employee_performance_cycle, hr.employee_performance_cycle_subject, hr.employee_performance_cycle_event FROM hr_dev_api; GRANT UPDATE(status,version,updated_at,updated_by) ON hr.employee_performance_cycle TO hr_dev_api; GRANT USAGE, SELECT ON SEQUENCE hr.employee_performance_cycle_event_id_seq TO hr_dev_api; GRANT EXECUTE ON FUNCTION hr.employee_performance_cycle_scope_access(uuid,uuid,text) TO hr_dev_api;'
  & $psql @baseArgs -d hrpro_development -q -c 'GRANT SELECT, INSERT ON hr.employee_identity_binding TO hr_dev_api; REVOKE UPDATE, DELETE ON hr.employee_identity_binding FROM hr_dev_api; GRANT SELECT ON hr.employee_identity_binding_event TO hr_dev_api; REVOKE INSERT, UPDATE, DELETE ON hr.employee_identity_binding_event FROM hr_dev_api; GRANT EXECUTE ON FUNCTION hr.employee_identity_subject(uuid), hr.revoke_employee_identity_binding_admin(uuid,uuid,integer,uuid) TO hr_dev_api;'
  & $psql @baseArgs -d hrpro_development -q -c 'GRANT SELECT, INSERT ON hr.employee_shift_request TO hr_dev_api; GRANT UPDATE(status,version,peer_decision,peer_reason,peer_responded_by,peer_responded_at,withdrawn_by,withdrawn_at,updated_at,approval_step) ON hr.employee_shift_request TO hr_dev_api; REVOKE DELETE ON hr.employee_shift_request FROM hr_dev_api; GRANT SELECT ON hr.employee_shift_request_event TO hr_dev_api; REVOKE INSERT,UPDATE,DELETE ON hr.employee_shift_request_event FROM hr_dev_api; GRANT SELECT,INSERT ON hr.employee_shift_approval_policy TO hr_dev_api; REVOKE UPDATE ON hr.employee_shift_approval_policy FROM hr_dev_api; GRANT UPDATE(active,version,updated_by,updated_at) ON hr.employee_shift_approval_policy TO hr_dev_api; GRANT SELECT,INSERT,DELETE ON hr.employee_shift_approval_policy_stage TO hr_dev_api; REVOKE UPDATE ON hr.employee_shift_approval_policy_stage FROM hr_dev_api; GRANT SELECT ON hr.employee_shift_approval_decision TO hr_dev_api; REVOKE UPDATE ON hr.employee_shift_approval_decision FROM hr_dev_api; GRANT UPDATE(decision,reason,actor_id,operation_id,decided_at) ON hr.employee_shift_approval_decision TO hr_dev_api; GRANT SELECT,INSERT ON hr.employee_shift_approval_policy_event TO hr_dev_api; REVOKE UPDATE,DELETE ON hr.employee_shift_approval_policy_event FROM hr_dev_api; GRANT USAGE,SELECT ON SEQUENCE hr.employee_shift_approval_policy_event_id_seq TO hr_dev_api; REVOKE ALL ON hr.employee_shift_request_apply_context, hr.employee_shift_request_apply_item FROM hr_dev_api; GRANT EXECUTE ON FUNCTION hr.employee_shift_user_has_scope_permission(uuid,uuid,uuid,text), hr.employee_shift_actor_on_request(uuid,uuid), hr.employee_shift_actor_on_policy(uuid,uuid), hr.employee_shift_request_apply_valid(uuid,uuid), hr.begin_employee_shift_request_apply(uuid,uuid), hr.employee_shift_request_apply_allowed(uuid,uuid), hr.complete_employee_shift_request_apply(uuid,uuid)
, hr.end_employee_shift_request_apply(uuid,uuid) TO hr_dev_api;'
  & $psql @baseArgs -d hrpro_development -q -f (Join-Path $root 'db\seed\synthetic_companies.sql')
  & $psql @baseArgs -d hrpro_development -q -c 'GRANT SELECT, INSERT ON hr.employee_onboarding_template TO hr_dev_api; REVOKE UPDATE ON hr.employee_onboarding_template FROM hr_dev_api; GRANT UPDATE(name,status,version,updated_by,updated_at,archived_at) ON hr.employee_onboarding_template TO hr_dev_api; GRANT SELECT, INSERT ON hr.employee_onboarding_template_step, hr.employee_onboarding, hr.employee_onboarding_task TO hr_dev_api; REVOKE UPDATE ON hr.employee_onboarding, hr.employee_onboarding_task FROM hr_dev_api; GRANT UPDATE(status,version,updated_at) ON hr.employee_onboarding, hr.employee_onboarding_task TO hr_dev_api; GRANT SELECT ON hr.employee_onboarding_event TO hr_dev_api; REVOKE INSERT, UPDATE, DELETE ON hr.employee_onboarding_event FROM hr_dev_api; REVOKE UPDATE, DELETE ON hr.employee_onboarding_template_step FROM hr_dev_api; REVOKE DELETE ON hr.employee_onboarding_template, hr.employee_onboarding, hr.employee_onboarding_task FROM hr_dev_api;'
  & $psql @baseArgs -d hrpro_development -q -c 'GRANT SELECT, UPDATE(status) ON hr.recruitment_request TO hr_dev_api; GRANT SELECT ON hr.recruitment_candidate_invitation TO hr_dev_api; GRANT SELECT, INSERT ON hr.recruitment_offer TO hr_dev_api; REVOKE UPDATE, DELETE ON hr.recruitment_offer FROM hr_dev_api; GRANT UPDATE(salary_amount,salary_currency,pay_period,expected_start_date,expires_at,status,approved_by,approved_at,version,last_change_kind,last_changed_by,last_operation,updated_at) ON hr.recruitment_offer TO hr_dev_api; GRANT SELECT, INSERT ON hr.recruitment_offer_event TO hr_dev_api; REVOKE UPDATE, DELETE ON hr.recruitment_offer_event FROM hr_dev_api; GRANT EXECUTE ON FUNCTION hr.recruitment_request_has_access(uuid,uuid,text), hr.recruitment_request_branch_scope(uuid,uuid,text), hr.recruitment_candidate_invitation_access(uuid,uuid,text), hr.recruitment_offer_access(uuid,uuid,text), hr.recruitment_offer_lifecycle_enabled() TO hr_dev_api;'
  & $psql @baseArgs -d hrpro_development -c 'SELECT current_database(), inet_server_addr(), inet_server_port(), count(*) FROM public.hr_schema_migration;'
} finally {
  Remove-Item Env:PGPASSWORD -ErrorAction SilentlyContinue
}

