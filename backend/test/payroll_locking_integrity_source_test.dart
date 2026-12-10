import 'dart:io';

import 'package:test/test.dart';

void main() {
  final data = File('lib/src/data/payroll_runs.dart').readAsStringSync();
  final request = File('lib/src/infrastructure/payroll_request.dart')
      .readAsStringSync();
  final attendanceMigration = File('../db/migrations/056_payroll_attendance_import.sql')
      .readAsStringSync();
  final incomeTaxMigration = File('../db/migrations/075_payroll_income_tax.sql')
      .readAsStringSync();
  final incomeTaxRecalculationMigration =
      File('../db/migrations/081_payroll_employee_recalculation.sql')
          .readAsStringSync();
  final inputSnapshotMigration =
      File('../db/migrations/164_payroll_input_snapshots.sql').readAsStringSync();

  String section(String source, String startMarker, String endMarker) {
    final start = source.indexOf(startMarker);
    final end = source.indexOf(endMarker, start < 0 ? 0 : start);
    expect(start, isNonNegative, reason: 'missing $startMarker');
    expect(end, greaterThan(start), reason: 'missing $endMarker');
    return source.substring(start, end);
  }

  final importAttendance = section(
    data,
    'Future<Map<String, dynamic>> importAttendance(',
    'Future<Map<String, dynamic>> importCommissions(',
  );
  final calculate = section(
    data,
    'Future<Map<String, dynamic>> calculateDraftRun(',
    'Future<Map<String, dynamic>> transitionRun(',
  );
  final importCommissions = section(
    data,
    'Future<Map<String, dynamic>> importCommissions(',
    'Future<Map<String, dynamic>> importBonuses(',
  );
  final createPeriod = section(
    data,
    'Future<Map<String, dynamic>> createPeriod(',
    'Future<List<Map<String, dynamic>>> runs(',
  );
  final createDraftRun = section(
    data,
    'Future<Map<String, dynamic>> createDraftRun(',
    'Future<Map<String, dynamic>> createValidationRetry(',
  );
  final createValidationRetry = section(
    data,
    'Future<Map<String, dynamic>> createValidationRetry(',
    'Future<Map<String, dynamic>> importAttendance(',
  );
  final decideCorrection = section(
    data,
    'Future<Map<String, dynamic>> decideCorrection(',
    'Future<Map<String, dynamic>> recordPayment(',
  );
  final transition = section(
    data,
    'Future<Map<String, dynamic>> transitionRun(',
    'Future<int> _insertTransition(',
  );
  final details = section(
    data,
    'Future<Map<String, dynamic>> runDetails(',
    'Future<void> _insertLine(',
  );
  final approvedLeavePayroll = section(
    data,
    '_addApprovedLeavePayroll({',
    '_addScheduledDebtDeductions({',
  );
  final compensationPayroll = section(
    data,
    '_addCompensationPayroll({',
    '_addEarlyDepartureDeduction({',
  );
  final payrollDates = section(
    data,
    'void validatePayrollPeriodDates({',
    'final class PayrollRuns',
  );
  final absenceDeduction = section(
    data,
    '_addAbsenceDeduction({',
    '_addIncomeTaxDeduction({',
  );

  group('F34 payroll locking source contract (NOT RUN)', () {
    test('attendance inputs are persisted as company and run scoped snapshots', () {
      expect(importAttendance, contains('operations.apply('));
      expect(importAttendance, contains("permission: 'employee.manage'"));
      expect(importAttendance, contains('FOR UPDATE OF r'));
      expect(importAttendance, contains("runRows.single[0] != 'draft'"));
      expect(importAttendance, contains('r.company_id=CAST(@company AS uuid)'));
      expect(importAttendance, contains('r.period_id=CAST(@period AS uuid)'));
      expect(importAttendance, contains('r.id=CAST(@run AS uuid)'));
      expect(
        importAttendance,
        contains('employee_no_snapshot,totals,\n              imported_by,operation_id'),
      );
      expect(importAttendance, contains("'payroll.run.attendance_import'"));
    });

    test('stored attendance and tax snapshots have explicit database guards', () {
      expect(attendanceMigration, contains('employee_no_snapshot text NOT NULL'));
      expect(attendanceMigration, contains('totals jsonb NOT NULL'));
      expect(attendanceMigration, contains('PRIMARY KEY(company_id,run_id,employee_id)'));
      expect(attendanceMigration, contains('FOR UPDATE OF r'));
      expect(attendanceMigration, contains("run_status IS DISTINCT FROM 'draft'"));
      expect(attendanceMigration, contains('payroll attendance import is already fixed'));
      expect(attendanceMigration, contains('CREATE POLICY payroll_run_attendance_insert'));
      expect(attendanceMigration, isNot(contains('CREATE POLICY payroll_run_attendance_update')));
      expect(attendanceMigration, isNot(contains('CREATE POLICY payroll_run_attendance_delete')));
      expect(incomeTaxMigration, contains('fx_rate_snapshot jsonb NOT NULL'));
      expect(incomeTaxMigration, contains('employee_declaration_snapshot jsonb NOT NULL'));
      expect(incomeTaxMigration, contains('REVOKE UPDATE, DELETE ON hr.payroll_run_income_tax_snapshot'));
      expect(
        incomeTaxRecalculationMigration,
        contains("r.status IN ('calculation','validation')"),
      );
      expect(
        data,
        contains('INSERT INTO hr.payroll_run_income_tax_snapshot('),
      );
      expect(
        data,
        contains('INSERT INTO hr.payroll_run_attendance(company_id,run_id,'),
      );
    });

    test('input snapshot schema is immutable, scoped, and does not backfill history', () {
      for (final column in [
        'company_id uuid NOT NULL',
        'run_id uuid NOT NULL',
        'employee_id uuid NOT NULL',
        'snapshot_version smallint NOT NULL',
        'inputs jsonb NOT NULL',
        'source_hash text NOT NULL',
        'created_by uuid NOT NULL',
        'captured_at timestamptz NOT NULL',
      ]) {
        expect(inputSnapshotMigration, contains(column));
      }
      expect(
        inputSnapshotMigration,
        contains('PRIMARY KEY (company_id, run_id, employee_id)'),
      );
      expect(inputSnapshotMigration, contains('ENABLE ROW LEVEL SECURITY'));
      expect(inputSnapshotMigration, contains("'employee.read_sensitive'"));
      expect(inputSnapshotMigration, contains("'employee.manage'"));
      expect(inputSnapshotMigration, contains("run_status IS DISTINCT FROM 'attendance_import'"));
      expect(inputSnapshotMigration, contains('payroll_run_input_snapshot_immutable'));
      expect(inputSnapshotMigration, contains('BEFORE UPDATE OR DELETE'));
      expect(inputSnapshotMigration, contains('REVOKE UPDATE, DELETE'));
      expect(inputSnapshotMigration, isNot(contains('INSERT INTO hr.payroll_run_input_snapshot')));
      expect(inputSnapshotMigration, isNot(contains('UPDATE hr.payroll_run_input_snapshot')));
    });

    test('calculation replays canonical contract, compensation, schedule, and leave inputs', () {
      expect(calculate, contains('capturePayrollInputSnapshot('));
      expect(calculate, contains('loadPayrollInputSnapshots('));
      expect(calculate, contains("inputSnapshots[employee]!['inputs']"));
      expect(calculate, contains("frozenInputs['contract']"));
      expect(calculate, contains("frozenInputs['compensation']"));
      expect(calculate, contains("frozenInputs['schedule_by_day']"));
      expect(calculate, contains("frozenInputs['holidays_by_day']"));
      expect(calculate, contains("frozenInputs['approved_leaves']"));
      expect(approvedLeavePayroll, contains("row['pay_policies']"));
      expect(data, contains("'version': 1"));
      expect(data, contains("'source_hash': sourceHash"));
      expect(data, contains('_canonicalPayrollJson(inputs)'));
      expect(data, contains('if (rows.isEmpty || rows.single[0] != 1)'));
      expect(data, contains('if (hash != rows.single[2])'));
    });

    test('component imports cannot change the run after attendance import', () {
      expect(importCommissions, contains('operations.apply('));
      expect(importCommissions, contains("permission: 'employee.manage'"));
      expect(importCommissions, contains('FOR UPDATE'));
      expect(importCommissions, contains('company_id=CAST(@company AS uuid)'));
      expect(importCommissions, contains('period_id=CAST(@period AS uuid)'));
      expect(importCommissions, contains('id=CAST(@run AS uuid)'));
      expect(importCommissions, contains("runRows.single[0] != 'attendance_import'"));
      expect(importCommissions, contains('operation: operation'));
    });

    test('calculation and recalculation are status gated, scoped, and idempotent', () {
      expect(calculate, contains('operations.apply('));
      expect(calculate, contains("'payroll.run.calculate'"));
      expect(calculate, contains("'payroll.run.recalculate_employees'"));
      expect(calculate, contains('FOR UPDATE OF r'));
      expect(calculate, contains('r.company_id=CAST(@company AS uuid)'));
      expect(calculate, contains('r.period_id=CAST(@period AS uuid)'));
      expect(calculate, contains('r.id=CAST(@run AS uuid)'));
      expect(calculate, contains("previousStatus == 'attendance_import'"));
      expect(calculate, contains("{'calculation', 'validation'}"));
      expect(calculate, contains('if (!allowedStatus)'));
      expect(calculate, contains('hr.delete_payroll_employee_calculation('));
      expect(calculate, contains('selectedEmployees'));
    });

    test('review, approval, and lock follow a serialized forward-only path', () {
      expect(transition, contains('operations.apply('));
      expect(transition, contains("permission: 'employee.manage'"));
      expect(transition, contains('FOR UPDATE'));
      expect(transition, contains('company_id=CAST(@company AS uuid)'));
      expect(transition, contains('period_id=CAST(@period AS uuid)'));
      expect(transition, contains('id=CAST(@run AS uuid)'));
      expect(transition, contains("'review' => const {'calculation'}"));
      expect(transition, contains("'approval' => const {'review'}"));
      expect(transition, contains("'locked' => const {'approval'}"));
      expect(transition, contains('if (!validSourceStatuses.contains(fromStatus))'));
      expect(transition, contains('throw const OperationConflict()'));
      expect(transition, contains('final otherOpenRuns = await tx.execute('));
      expect(transition, contains('other_run.id<>CAST(@run AS uuid)'));
      expect(
        transition,
        contains("other_run.status IN\n                  ('draft','attendance_import','calculation','validation',\n                   'review','approval')"),
      );
      expect(transition, contains('correction.corrective_run_id=other_run.id'));
      expect(transition, contains('correction.run_id=other_run.corrects_run_id'));
      expect(transition, contains("correction.status='approved'"));
      expect(transition, contains('if (otherOpenRuns.single[0] == true)'));
      expect(transition, contains('await _insertTransition('));
    });

    test('payroll cycles validate 28-to-27 dates and serialize overlap checks', () {
      expect(payrollDates, contains('DateTime.tryParse'));
      expect(payrollDates, contains('date.year < 1'));
      expect(payrollDates, contains("date.toIso8601String().startsWith('${value}T')"));
      expect(payrollDates, contains("'monthly' =>"));
      expect(payrollDates, contains('DateTime.utc(start.year, start.month + 1, 0)'));
      expect(payrollDates, contains("'28_to_27' =>"));
      expect(payrollDates, contains('DateTime.utc(start.year, start.month + 1, 27)'));
      expect(payrollDates, contains("'custom' || 'weekly' || 'biweekly' || 'semimonthly'"));
      expect(payrollDates, contains('if (end.isBefore(start))'));
      expect(payrollDates, contains('_ => false'));
      expect(payrollDates, contains("throw const FormatException('Invalid payroll cycle')"));

      final lock = createPeriod.indexOf('pg_advisory_xact_lock(');
      final overlap = createPeriod.indexOf('AND starts_on <= CAST(@ends AS date)');
      expect(lock, isNonNegative);
      expect(overlap, greaterThan(lock));
      expect(createPeriod, contains("'payroll.period:' || CAST(@company AS uuid)::text"));
      expect(createPeriod, contains('AND ends_on >= CAST(@starts AS date)'));
      expect(createPeriod, contains('company_id=CAST(@company AS uuid)'));
      expect(createPeriod, contains('IsolationLevel.readCommitted'));

      // Run-level writes share one company/period transaction lock key.
      const periodLockKey = "hashtextextended(@company || ':' || @period,0)";
      expect(createDraftRun, contains(periodLockKey));
      expect(createValidationRetry, contains(periodLockKey));
      expect(transition, contains(periodLockKey));
      expect(decideCorrection, contains(periodLockKey));

      // Draft creation serializes before checking terminal runs or the period.
      final draftLock = createDraftRun.indexOf('pg_advisory_xact_lock(');
      final draftStatusCheck = createDraftRun.indexOf('FROM hr.payroll_run');
      final draftInsert = createDraftRun.indexOf('INSERT INTO hr.payroll_run(');
      expect(draftLock, isNonNegative);
      expect(draftStatusCheck, greaterThan(draftLock));
      expect(draftInsert, greaterThan(draftStatusCheck));
    });

    test('fresh runs are blocked when the payroll period has reached a terminal run', () {
      expect(createDraftRun, contains('SELECT EXISTS('));
      expect(createDraftRun, contains('FROM hr.payroll_run'));
      expect(createDraftRun, contains('company_id=CAST(@company AS uuid)'));
      expect(createDraftRun, contains('period_id=CAST(@period AS uuid)'));
      expect(createDraftRun, contains('status IN ('));
      for (final status in ['locked', 'paid', 'accounting_exported']) {
        expect(createDraftRun, contains("'$status'"));
      }
      expect(createDraftRun, contains('if (finalizedRuns.single[0] == true)'));
      expect(createDraftRun, contains('throw const OperationConflict()'));
      expect(createDraftRun, contains('INSERT INTO hr.payroll_run('));
    });

    test('paid leave earnings and the monthly absence correction stay integrated', () {
      expect(approvedLeavePayroll, contains("status='approved'"));
      expect(approvedLeavePayroll, contains('company_id=CAST(@company AS uuid)'));
      expect(approvedLeavePayroll, contains('employee_id=CAST(@employee AS uuid)'));
      expect(approvedLeavePayroll, contains('company_leave_pay_policy'));
      expect(approvedLeavePayroll, contains('calculateApprovedLeaveEarning('));
      expect(approvedLeavePayroll, contains("'leave'"));
      expect(approvedLeavePayroll, contains('leaveId'));
      expect(approvedLeavePayroll, contains('payBasis == \'monthly\''));
      expect(approvedLeavePayroll, contains('offsetByCurrency'));

      final proration = compensationPayroll.indexOf('final amount = applyPartialProration');
      final absence = compensationPayroll.indexOf('final absenceResult = await _addAbsenceDeduction(');
      final offset = compensationPayroll.indexOf('leaveResult.offsetByCurrency.entries');
      expect(proration, isNonNegative);
      expect(absence, greaterThan(proration));
      expect(offset, greaterThan(absence));
      expect(compensationPayroll, contains('attendancePeriodId: attendancePeriodId'));
      expect(absenceDeduction, contains('calculateAbsenceDeduction('));
      expect(absenceDeduction, contains('attendancePeriodId: attendancePeriodId'));
      expect(absenceDeduction, contains('absence_deduction_policy_required'));
    });

    test('request dispatch limits transition vocabulary and uses caller operation key', () {
      expect(request, contains("!{'review', 'approval', 'locked'}.contains(targetStatus)"));
      expect(request, contains('targetStatus: targetStatus'));
      expect(request, contains('operation: operationId(request)'));
      expect(request, contains("action == 'calculate'"));
      expect(request, contains("action == 'recalculate'"));
    });

    test('run details return stored snapshots under the authenticated company scope', () {
      expect(details, contains("await _requireSensitive(tx, company)"));
      expect(details, contains('r.company_id=CAST(@company AS uuid)'));
      expect(details, contains('r.period_id=CAST(@period AS uuid)'));
      expect(details, contains('r.id=CAST(@run AS uuid)'));
      expect(details, contains('payroll_run_attendance'));
      expect(details, contains('payroll_run_line'));
      expect(details, contains('payroll_run_transition'));
      expect(details, contains('payroll_run_income_tax_snapshot'));
      expect(details, contains('payroll_run_input_snapshot'));
      expect(details, contains("'input_snapshots': ["));
      expect(details, contains("'snapshot_version': row[1]"));
      expect(details, isNot(contains("'inputs':")));
      expect(
        details,
        contains('WHERE company_id=CAST(@company AS uuid) AND run_id=CAST(@run AS uuid)'),
      );
      expect(
        details,
        contains('WHERE a.company_id=CAST(@company AS uuid) AND a.run_id=CAST(@run AS uuid)'),
      );
      expect(
        details,
        contains('WHERE s.company_id=CAST(@company AS uuid) AND s.run_id=CAST(@run AS uuid)'),
      );
    });
  });
}
