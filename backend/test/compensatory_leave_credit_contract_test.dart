import 'package:test/test.dart';

import '../lib/src/application/compensatory_leave_credit_contract.dart';

const _decision = '11111111-1111-4111-8111-111111111111';
const _company = '22222222-2222-4222-8222-222222222222';
const _employee = '33333333-3333-4333-8333-333333333333';

CompensatoryLeaveCreditIntent _prepare({
  String overtimeDecisionId = _decision,
  String companyId = _company,
  String employeeId = _employee,
  String decision = 'approved',
  String settlementMethod = 'compensatory_leave',
  int? approvedMinutes = 60,
  int? compensatoryLeaveMinutes = 60,
}) {
  return const CompensatoryLeaveCreditContract().prepare(
    overtimeDecisionId: overtimeDecisionId,
    companyId: companyId,
    employeeId: employeeId,
    decision: decision,
    settlementMethod: settlementMethod,
    approvedMinutes: approvedMinutes,
    compensatoryLeaveMinutes: compensatoryLeaveMinutes,
  );
}

void main() {
  group('CompensatoryLeaveCreditContract (NOT RUN)', () {
    test('prepares one pending intent bound to the approved decision', () {
      final intent = _prepare();

      expect(intent.overtimeDecisionId, _decision);
      expect(intent.companyId, _company);
      expect(intent.employeeId, _employee);
      expect(intent.approvedMinutes, 60);
      expect(intent.entitlementMinutes, 60);
      expect(intent.state, 'pending');
      expect(
        intent.idempotencyKey,
        'compensatory-leave:v1:$_company:$_decision:$_employee',
      );
    });

    test('rejects anything except an approved compensatory leave decision', () {
      expect(
        () => _prepare(decision: 'rejected'),
        throwsFormatException,
      );
      expect(
        () => _prepare(decision: 'pending'),
        throwsFormatException,
      );
      expect(
        () => _prepare(settlementMethod: 'cash'),
        throwsFormatException,
      );
      expect(
        () => _prepare(settlementMethod: 'financial'),
        throwsFormatException,
      );
      expect(
        () => _prepare(settlementMethod: 'compensatoryLeave'),
        throwsFormatException,
      );
      expect(
        () => _prepare(settlementMethod: 'unknown'),
        throwsFormatException,
      );
    });

    test('requires positive whole approved minutes and exact entitlement match', () {
      expect(
        () => _prepare(approvedMinutes: null, compensatoryLeaveMinutes: null),
        throwsFormatException,
      );
      expect(
        () => _prepare(approvedMinutes: 0, compensatoryLeaveMinutes: 0),
        throwsFormatException,
      );
      expect(
        () => _prepare(approvedMinutes: -1, compensatoryLeaveMinutes: -1),
        throwsFormatException,
      );
      expect(
        () => _prepare(approvedMinutes: 60, compensatoryLeaveMinutes: 59),
        throwsFormatException,
      );
      expect(
        () => _prepare(approvedMinutes: 60, compensatoryLeaveMinutes: null),
        throwsFormatException,
      );
    });

    test('rejects malformed or missing company, employee, and decision IDs', () {
      expect(
        () => _prepare(overtimeDecisionId: ''),
        throwsFormatException,
      );
      expect(
        () => _prepare(overtimeDecisionId: 'not-a-uuid'),
        throwsFormatException,
      );
      expect(
        () => _prepare(companyId: ''),
        throwsFormatException,
      );
      expect(
        () => _prepare(companyId: 'not-a-uuid'),
        throwsFormatException,
      );
      expect(
        () => _prepare(employeeId: ''),
        throwsFormatException,
      );
      expect(
        () => _prepare(employeeId: 'not-a-uuid'),
        throwsFormatException,
      );
    });

    test('key binds company and decision; payload employee cannot be silently changed', () {
      final firstAttempt = _prepare();
      final retry = _prepare();
      final anotherDecision = _prepare(
        overtimeDecisionId: '44444444-4444-4444-8444-444444444444',
      );
      final anotherEmployee = _prepare(
        employeeId: '55555555-5555-4555-8555-555555555555',
      );
      final anotherCompany = _prepare(
        companyId: '66666666-6666-4666-8666-666666666666',
      );

      expect(retry.idempotencyKey, firstAttempt.idempotencyKey);
      expect(anotherDecision.idempotencyKey, isNot(firstAttempt.idempotencyKey));
      expect(anotherEmployee.employeeId, isNot(firstAttempt.employeeId));
      expect(anotherEmployee.idempotencyKey, firstAttempt.idempotencyKey);
      expect(anotherCompany.idempotencyKey, isNot(firstAttempt.idempotencyKey));
    });
  });
}
