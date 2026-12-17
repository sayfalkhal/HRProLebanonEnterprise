import 'dart:io';

import 'package:test/test.dart';

void main() {
  final migration = File(
    '../db/migrations/180_compensatory_leave_minute_ledger.sql',
  ).readAsStringSync();

  group('T056 compensatory minute ledger migration (NOT RUN)', () {
    test('keeps legacy overtime settlement unknown and persists explicit choices', () {
      expect(migration, contains('ADD COLUMN settlement_method text'));
      expect(migration, contains('settlement_method IS NULL OR'));
      expect(migration, contains("IN ('cash','compensatory_leave')"));
      expect(migration, contains('require_overtime_decision_settlement_method'));
      expect(migration, contains('new approved overtime decisions require an explicit settlement method'));
      expect(migration, contains('d.settlement_method'));
      expect(migration, contains("IS DISTINCT FROM 'compensatory_leave'"));
      expect(migration, isNot(contains('UPDATE hr.attendance_overtime_decision')));
    });

    test('uses integer minutes and a separate explicit expiry policy', () {
      expect(migration, contains('minutes_delta integer NOT NULL'));
      expect(migration, contains('company_compensatory_leave_policy'));
      expect(migration, contains("expiry_mode IN ('none','after_days')"));
      expect(migration, contains('expiry_days IS NOT NULL'));
      expect(migration, contains("'compensatory'"));
      expect(migration, contains('NEW.effective_on+v_policy.expiry_days'));
      expect(migration, contains('explicit compensatory leave expiry policy is required'));
    });

    test('binds credit identity, payload and source to company and overtime decision', () {
      expect(migration, contains('UNIQUE(company_id,decision_id)'));
      expect(migration, contains('UNIQUE(company_id,idempotency_key)'));
      expect(migration, contains('attendance_overtime_decision(company_id,id,request_id)'));
      expect(migration, contains('attendance_overtime_request(company_id,id,employee_id)'));
      expect(migration, contains('payload jsonb NOT NULL'));
      expect(migration, contains('payload conflict'));
      expect(
        migration,
        contains("'compensatory-leave:v1:'||NEW.company_id::text||':'||NEW.decision_id::text"),
      );
      expect(migration, contains('v_approved_minutes IS DISTINCT FROM NEW.minutes_delta'));
    });

    test('preserves append-only accounting, explicit allocations and nonnegative credit lots', () {
      expect(migration, contains("'credit','consumption','reversal','consumption_reversal','expiry'"));
      expect(migration, contains("event_type='consumption'"));
      expect(migration, contains('credit_entry_id IS NOT NULL'));
      expect(migration, contains('consumption_leg_idx'));
      expect(migration, contains('compensatory leave balance cannot become negative'));
      expect(migration, contains('a consumed compensatory credit cannot be cancelled'));
      expect(migration, contains('compensatory leave usage reversal exceeds consumed amount'));
      expect(migration, contains('compensatory leave ledger is append-only'));
      expect(migration, contains('compensatory leave policy history is append-only'));
    });

    test('uses tenant, employee and branch guards and separate minute projection', () {
      expect(migration, contains('FOREIGN KEY(company_id,employee_id)'));
      expect(migration, contains('hr.employee_has_access(NEW.company_id,NEW.employee_id'));
      expect(migration, contains('hr.attendance_employee_has_access('));
      expect(migration, contains('CREATE VIEW hr.employee_compensatory_leave_balance'));
      expect(migration, contains("NEW.leave_type='compensatory'"));
      expect(migration, contains("'consumption_reversal'"));
      expect(migration, contains('T052 approval/cancellation accounting remains the default'));
    });

    test('cancels overtime append-only and reverses only unused source balance', () {
      expect(migration, contains('CREATE TABLE hr.attendance_overtime_decision_cancellation'));
      expect(migration, contains('UNIQUE(company_id,decision_id)'));
      expect(migration, contains('UNIQUE(company_id,idempotency_key)'));
      expect(migration, contains('reason_ciphertext bytea NOT NULL'));
      expect(migration, contains('overtime decision cancellation history is append-only'));
      expect(migration, contains('a consumed compensatory credit cannot be cancelled'));
      expect(migration, contains('reverse exactly the remaining credit'));
      expect(migration, contains('consumption_reversal'));
      expect(migration, contains('NEW.minutes_delta<>-v_remaining'));
    });
  });
}
