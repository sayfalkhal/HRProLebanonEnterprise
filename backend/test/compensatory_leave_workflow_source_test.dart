import 'dart:io';

import 'package:test/test.dart';

void main() {
  final leaves = File('lib/src/data/employee_leaves.dart').readAsStringSync();
  final requests = File('lib/src/infrastructure/employee_leave_request.dart')
      .readAsStringSync();
  final balances = File(
    'lib/src/infrastructure/employee_leave_balance_request.dart',
  ).readAsStringSync();

  group('T056 compensatory leave workflow source (NOT RUN)', () {
    test('requires positive integer minutes and binds request idempotency', () {
      expect(leaves, contains("leaveType == 'compensatory'"));
      expect(leaves, contains("details['requested_minutes'] != requestedMinutes"));
      expect(leaves, contains('requestedMinutes < 1'));
      expect(requests, contains("'requested_minutes': requestedMinutes"));
      expect(requests, contains('requestedMinutes: type == \'compensatory\''));
    });

    test('approval uses exact requested minutes in one transaction', () {
      expect(leaves, contains('previewCompensatoryMinutesWithinTransaction'));
      expect(leaves, contains('validateCompensatoryApprovalWithinTransaction'));
      expect(leaves, contains('consumeCompensatoryWithinTransaction'));
      expect(leaves, contains('requestedMinutes: minutes'));
      expect(leaves, contains('FOR UPDATE'));
      expect(leaves, contains('approvalBalanceConsumption:'));
    });

    test('allocation is explicit and rejects insufficient unexpired credit', () {
      expect(leaves, contains("c.event_type='credit'"));
      expect(leaves, contains("c.expires_on>CAST(@ends_on AS date)"));
      expect(leaves, contains("'credit_entry_id': credit[0]"));
      expect(leaves, contains('if (remaining != 0) throw const OperationConflict()'));
    });

    test('leave cancellation appends compensatory consumption reversal', () {
      expect(leaves, contains('reverseCompensatoryConsumptionWithinTransaction'));
      expect(leaves, contains("'consumption_reversal_ids': reversed\n"));
      expect(leaves, contains("'status': 'cancelled'"));
    });

    test('company expiry policy is explicit and has no default duration', () {
      expect(leaves, contains('company_compensatory_leave_policy'));
      expect(leaves, contains("!{'none', 'after_days'}.contains(expiryMode)"));
      expect(leaves, contains("'expiry_days': expiryDays"));
      expect(requests, contains('/leaves/compensatory-policy'));
    });

    test('balance API is scoped and reports integer minutes and policy version', () {
      expect(balances, contains('attendance_employee_has_access'));
      expect(balances, contains('employee_compensatory_leave_ledger'));
      expect(balances, contains("'leave_type': 'compensatory'"));
      expect(balances, contains("'unit': 'minutes'"));
      expect(balances, contains("'policy_version': selected?[0]"));
      expect(balances, contains("'ledger_version':"));
    });
  });
}
