import 'dart:io';

import 'package:test/test.dart';

String _compact(String source) => source
    .toLowerCase()
    .replaceAll(RegExp(r'\s+'), '');

void main() {
  final migration = File('../db/migrations/160_leave_consumption_ledger.sql')
      .readAsStringSync();
  final data = File('lib/src/data/leave_consumption_ledger.dart')
      .readAsStringSync();
  final leaves = File('lib/src/data/employee_leaves.dart').readAsStringSync();
  final sql = _compact(migration);
  final source = _compact(data);

  group('F28 leave consumption ledger source contract (NOT RUN)', () {
    test('consumption rows are tenant and request scoped with exact units', () {
      expect(sql, contains('create table hr.employee_leave_consumption_ledger'));
      expect(sql, contains('foreign key(company_id,employee_id,leave_id)'));
      expect(sql, contains('references hr.employee_leave(company_id,employee_id,id)'));
      expect(sql, contains("event_typein('consumption','reversal')"));
      expect(sql, contains('amount=trunc(amount,6)'));
      expect(sql, contains("unitin('days','hours')"));
      expect(sql, contains('effective_ondate'));
    });

    test('a request can be consumed once and reversed at most once', () {
      expect(sql, contains('employee_leave_consumption_one_per_request_idx'));
      expect(sql, contains("whereevent_type='consumption'"));
      expect(sql, contains('employee_leave_consumption_one_reversal_idx'));
      expect(sql, contains("whereevent_type='reversal'"));
      expect(sql, contains('reverses_id'));
      expect(sql, contains('new.amountisdistinctfrom-source_amount'));
      expect(sql, contains('new.unitisdistinctfromsource_unit'));
      expect(sql, contains('source_employee_idisdistinctfromnew.employee_id'));
      expect(sql, contains('source_leave_idisdistinctfromnew.leave_id'));
    });

    test('consumption requires approval; only an explicit cancellation can reverse it', () {
      expect(sql, contains("request_statusisdistinctfrom'approved'"));
      expect(sql, contains("request_statusisdistinctfrom'cancelled'"));
      expect(sql, contains('employee_leave_consumption_ledger_guard'));
    });

    test('closed payroll periods reject both new consumption and reversal entries', () {
      expect(sql, contains('hr.payroll_period'));
      expect(sql, contains('hr.payroll_run'));
      expect(sql, contains("r.statusin('locked','paid','accounting_exported')"));
      expect(sql, contains('p.starts_on<=request_ends_on'));
      expect(sql, contains('p.ends_on>=request_starts_on'));
      expect(sql, contains('new.effective_onbetweenp.starts_onandp.ends_on'));
      expect(sql, contains('employee_leave_consumption_ledger_guard'));
    });

    test('database permissions preserve tenant scope and immutable history', () {
      expect(sql, contains('enable row level security'));
      expect(sql, contains('employee_leave_consumption_read'));
      expect(sql, contains('employee_leave_consumption_append'));
      expect(sql, contains('hr.employee_has_access'));
      expect(sql, contains('hr.attendance_employee_has_access'));
      expect(sql, contains('employee_leave_consumption_ledger_immutable'));
      expect(sql, contains('beforeupdateordelete'));
      expect(sql, contains('revokeupdate,deleteonhr.employee_leave_consumption_ledger'));
    });

    test('data API scopes actor and sensitive employee access before writes', () {
      expect(source, contains('recordconsumption('));
      expect(source, contains('reverseconsumption('));
      expect(source, contains('scopeemployee:employee'));
      expect(source, contains("'employee.manage','employee.read_sensitive'"));
      expect(source, contains('hr.lock_authorized_employee'));
      expect(source, contains('company_id=cast(@companyasuuid)'));
      expect(source, contains('employee_id=cast(@employeeasuuid)'));
      expect(source, contains('id=cast(@leaveasuuid)'));
      expect(source, contains("request.single[3]!='approved'"));
      expect(source, contains("request.single[0]!='cancelled'"));
      expect(source, contains('cancelledleaveversion'));
    });

    test('approval receipts are idempotent and cancellation owns the reversal receipt', () {
      final cancellation = leaves.substring(
        leaves.indexOf('Future<Map<String, dynamic>> cancel({'),
        leaves.indexOf('Future<void> _linkApprovalDebit('),
      );
      final reversal = data.substring(
        data.indexOf('Future<Map<String, dynamic>> reverseConsumption({'),
        data.indexOf('Future<List<Map<String, dynamic>>> history('),
      );
      expect(data, contains('IdempotentOperations'));
      expect(source, contains('operations.apply('));
      expect(source, contains("'employee.leave.consumption'"));
      expect(source, contains('reverses_id'));
      expect(source, contains('event_type'));
      expect(source, contains("'consumption'"));
      expect(source, contains("'reversal'"));
      expect(source, contains('operation_id'));
      expect(source, contains('effective_on'));
      expect(source, contains("'cancelled'"));
      expect(source, contains("'approved'"));
      expect(source, contains('consumption.isempty'));
      expect(source, contains('reversal_effective_on.compareto(consumedon)<0'));
      expect(source, contains('session?withtransaction'));
      expect(cancellation, contains("'employee.leave.cancel'"));
      expect(cancellation, contains('operations.apply('));
      expect(cancellation, contains('operation: operation'));
      expect(cancellation, contains('withinTransaction: tx'));
      expect(cancellation, contains('reverseApprovedLeaveWithinTransaction('));
      expect(reversal, contains('required Session withinTransaction'));
      expect(reversal, contains('final tx = withinTransaction'));
      expect(reversal, isNot(contains('operations.apply(')));
      expect(reversal, isNot(contains("'employee.leave.consumption.reverse'")));
    });

    test('amounts stay decimal strings at the bounded ledger precision', () {
      expect(source, contains('_amountpattern'));
      expect(source, contains('_validateamount(amount,positive:true)'));
      expect(source, contains('0-8'));
      expect(source, contains('1,6'));
      expect(source, isNot(contains('double')));
    });

    test('history read is limited to one employee under sensitive scope', () {
      final start = data.indexOf('Future<List<Map<String, dynamic>>> history(');
      final end = data.indexOf('Future<void> _requireOpenPayrollPeriod(', start);
      expect(start, isNonNegative);
      expect(end, greaterThan(start));
      final history = _compact(data.substring(start, end));
      expect(history, contains('hr.lock_authorized_employee'));
      expect(history, contains("array['employee.read_sensitive']::text[]"));
      expect(history, contains('where l.company_id=cast(@companyasuuid)'));
      expect(history, contains('andl.employee_id=cast(@employeeasuuid)'));
      expect(history, contains('andl.leave_id=cast(@leaveasuuid)'));
      expect(history, contains('limit200'));
    });

    test('closed-period validation rejects locked, paid, or exported payroll dates', () {
      final start = data.indexOf('Future<void> _requireOpenPayrollPeriod(');
      final end = data.indexOf('Future<void> _actor(', start);
      expect(start, isNonNegative);
      expect(end, greaterThan(start));
      final check = _compact(data.substring(start, end));
      expect(check, contains('hr.payroll_period'));
      expect(check, contains('hr.payroll_run'));
      expect(check, contains("r.statusin('locked','paid','accounting_exported')"));
      expect(check, contains('cast(@effective_onasdate)betweenp.starts_onandp.ends_on'));
    });

    test('leave and payroll close paths serialize on the same company lock', () {
      const sharedLock =
          'pg_advisory_xact_lock(160048,hashtext(new.company_id::text))';
      final lockStart =
          migration.indexOf('CREATE FUNCTION hr.lock_leave_consumption_payroll_scope()');
      final lockEnd = migration.indexOf(
        'REVOKE ALL ON FUNCTION hr.lock_leave_consumption_payroll_scope()',
        lockStart,
      );
      expect(lockStart, isNonNegative);
      expect(lockEnd, greaterThan(lockStart));
      final payrollLock = _compact(migration.substring(lockStart, lockEnd));
      expect(payrollLock, contains(sharedLock));
      expect(sql, contains(sharedLock));

      // A transition first locks the run row, then takes the shared company
      // lock, matching the lock order of direct payroll-run status changes.
      expect(
        payrollLock.indexOf('forupdate'),
        lessThan(payrollLock.indexOf(sharedLock)),
      );
      expect(
        payrollLock,
        contains('beforeinsertonhr.payroll_period'),
      );
      expect(
        payrollLock,
        contains('beforeupdateofstarts_on,ends_ononhr.payroll_period'),
      );
      expect(
        payrollLock,
        contains('beforeinsertonhr.payroll_run_transition'),
      );
      expect(
        payrollLock,
        contains('beforeupdateofstatusonhr.payroll_run'),
      );

      final guardStart = migration.indexOf(
        'CREATE FUNCTION hr.guard_employee_leave_consumption_ledger()',
      );
      final guardEnd = migration.indexOf(
        'REVOKE ALL ON FUNCTION hr.guard_employee_leave_consumption_ledger()',
        guardStart,
      );
      expect(guardStart, isNonNegative);
      expect(guardEnd, greaterThan(guardStart));
      final ledgerGuard = _compact(migration.substring(guardStart, guardEnd));
      final ledgerLock = ledgerGuard.indexOf(sharedLock);
      final firstClosedPeriodCheck = ledgerGuard.indexOf('fromhr.payroll_periodp');
      expect(ledgerLock, isNonNegative);
      expect(firstClosedPeriodCheck, greaterThan(ledgerLock));
    });

    test('a closed payroll period cannot have its dates moved', () {
      final lockStart =
          migration.indexOf('CREATE FUNCTION hr.lock_leave_consumption_payroll_scope()');
      final lockEnd = migration.indexOf(
        'REVOKE ALL ON FUNCTION hr.lock_leave_consumption_payroll_scope()',
        lockStart,
      );
      final payrollLock = _compact(migration.substring(lockStart, lockEnd));
      expect(
        payrollLock,
        contains("tg_table_name='payroll_period'andtg_op='update'"),
      );
      expect(
        payrollLock,
        contains("r.statusin('locked','paid','accounting_exported')"),
      );
      expect(
        payrollLock,
        contains("raiseexception'closedpayrollperioddatesareimmutable'"),
      );
    });

    test('the ledger remains isolated from the reserved balance engine', () {
      expect(source, isNot(contains('EmployeeLeaveBalanceEngine')));
      expect(source, isNot(contains('employee_leave_balance_ledger')));
      expect(source, isNot(contains('employee_leave_balance_lot_allocation')));
    });
  });
}
