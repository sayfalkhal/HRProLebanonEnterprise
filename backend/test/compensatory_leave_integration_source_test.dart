import 'dart:io';

import 'package:test/test.dart';

void main() {
  final attendance = File('lib/src/data/attendance.dart').readAsStringSync();
  final leaves = File('lib/src/data/employee_leaves.dart').readAsStringSync();
  final engine = File('lib/src/data/employee_leave_balance_engine.dart')
      .readAsStringSync();
  final migration = File(
    '../db/migrations/180_compensatory_leave_minute_ledger.sql',
  ).readAsStringSync();
  final route = File('lib/src/infrastructure/attendance_request.dart')
      .readAsStringSync();

  group('T056 compensatory leave source guards (NOT RUN)', () {
    test('approved overtime grants exact minutes once and cash cannot grant', () {
      expect(attendance, contains('settlement_method'));
      expect(attendance, contains("'credit',@minutes"));
      expect(
        attendance,
        contains(r"'compensatory-leave:v1:$company:$id'"),
      );
      expect(migration, contains('UNIQUE(company_id,decision_id)'));
      expect(migration, contains('idempotency key payload conflict'));
      expect(migration, contains("IS DISTINCT FROM 'compensatory_leave'"));
      expect(migration, contains('v_approved_minutes IS DISTINCT FROM NEW.minutes_delta'));
    });

    test('separate minute request supports partial and full consumption exactly', () {
      expect(leaves, contains("'requested_minutes': requestedMinutes"));
      expect(leaves, contains('requestedMinutes: requestedMinutes'));
      expect(engine, contains('allocatedMinutes != requestedMinutes'));
      expect(engine, contains("'unit': 'minutes'"));
      expect(engine, isNot(contains('minutes ~/ 60')));
      expect(engine, isNot(contains('minutes / 60')));
    });

    test('credits cannot go negative and each leave is linked to explicit credit legs', () {
      expect(migration, contains('compensatory leave balance cannot become negative'));
      expect(migration, contains('employee_compensatory_leave_consumption_leg_idx'));
      expect(engine, contains("event_type='credit'"));
      expect(engine, contains('FOR UPDATE'));
      expect(engine, contains('credit_entry_id'));
    });

    test('leave cancellation appends usage reversals while used overtime credits block cancellation', () {
      expect(leaves, contains('reverseCompensatoryConsumptionWithinTransaction'));
      expect(engine, contains("'consumption_reversal'"));
      expect(route, contains("segments[2] == 'cancel'"));
      expect(attendance, contains('cancelOvertimeDecision'));
      expect(migration, contains('CREATE TABLE hr.attendance_overtime_decision_cancellation'));
      expect(migration, contains('a consumed compensatory credit cannot be cancelled'));
    });

    test('expiry is read only from an explicit company policy', () {
      expect(migration, contains("expiry_mode IN ('none','after_days')"));
      expect(migration, contains('explicit compensatory leave expiry policy is required'));
      expect(attendance, contains('policy_version'));
      expect(attendance, contains('expiry_mode'));
      expect(leaves, contains('setCompensatoryLeavePolicy'));
    });

    test('concurrent writes and retries serialize and roll back as one operation', () {
      expect(attendance, contains('operations.apply('));
      expect(attendance, contains('lockAttendanceCompany(tx, company)'));
      expect(engine, contains('pg_advisory_xact_lock'));
      expect(engine, contains('FOR UPDATE'));
      expect(migration, contains('UNIQUE(company_id,idempotency_key)'));
      expect(leaves, contains('consumeCompensatoryWithinTransaction'));
    });

    test('database and service scope remain company, branch and employee isolated', () {
      expect(migration, contains('FOREIGN KEY(company_id,employee_id)'));
      expect(migration, contains('hr.employee_has_access(NEW.company_id,NEW.employee_id'));
      expect(migration, contains('hr.attendance_employee_has_access('));
      expect(attendance, contains('requireActiveBranches: true'));
      expect(engine, contains('attendance_period_is_open'));
      expect(leaves, contains('_requireSensitive(tx, company, employee)'));
    });
  });
}
