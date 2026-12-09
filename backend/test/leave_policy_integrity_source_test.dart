import 'dart:io';

import 'package:test/test.dart';

void main() {
  final configuration = File(
    'lib/src/application/leave_balance_configuration.dart',
  ).readAsStringSync();
  final leaves = File('lib/src/data/employee_leaves.dart').readAsStringSync();
  final calculator = File(
    'lib/src/application/payroll_calculator.dart',
  ).readAsStringSync();

  final policyReadStart = leaves.indexOf(
    'Future<List<Map<String, dynamic>>> leaveBalancePolicies(',
  );
  final policyCreateStart = leaves.indexOf(
    'Future<Map<String, dynamic>> createLeaveBalancePolicy(',
    policyReadStart,
  );
  final selectorValidationStart = leaves.indexOf(
    'Future<void> _validateLeaveBalanceSelectors(',
    policyCreateStart,
  );
  final payPolicyStart = leaves.indexOf(
    'Future<Map<String, dynamic>> setLeavePayPolicy(',
    selectorValidationStart,
  );
  final requestStart = leaves.indexOf(
    'Future<Map<String, dynamic>> request(',
    payPolicyStart,
  );
  final policyRead = leaves.substring(policyReadStart, policyCreateStart);
  final policyCreate = leaves.substring(policyCreateStart, selectorValidationStart);
  final selectorValidation = leaves.substring(selectorValidationStart, payPolicyStart);
  final payPolicy = leaves.substring(payPolicyStart, requestStart);

  group('T046 leave policy integrity source coverage (NOT RUN)', () {
    test('balance policy configuration rejects unknown and malformed selectors', () {
      expect(configuration, contains("value['schema_version'] != 1"));
      expect(configuration, contains("'employee_group'"));
      expect(configuration, contains("selectorKind == 'company'"));
      expect(configuration, contains('throw const LeaveBalanceConfiguration()'));
    });

    test('effective-date validation protects accrual boundaries across versions', () {
      final boundaryStart = configuration.indexOf(
        'static void validateEffectiveBoundary(',
      );
      final boundaryEnd = configuration.indexOf(
        'static bool _keys(',
        boundaryStart,
      );
      expect(boundaryStart, isNonNegative);
      expect(boundaryEnd, greaterThan(boundaryStart));
      final boundary = configuration.substring(boundaryStart, boundaryEnd);
      expect(boundary, contains('priorAnchor'));
      expect(boundary, contains('effectiveFrom'));
      expect(boundary, contains('cadenceKind'));
    });

    test('balance history is company-scoped and ordered by immutable version', () {
      expect(policyRead, contains('await _actor(tx, actor)'));
      expect(policyRead, contains('await _requireSensitive(tx, company)'));
      expect(policyRead, contains('company_id=CAST(@company AS uuid)'));
      expect(policyRead, contains('ORDER BY leave_type,version DESC'));
      expect(policyRead, contains("'version': row[2]"));
      expect(policyCreate, contains('operations.apply('));
      expect(policyCreate, contains('pg_advisory_xact_lock'));
      expect(policyCreate, contains('MAX(effective_from)::text'));
      expect(policyCreate, contains('effectiveFrom.compareTo(latestEffectiveFrom) <= 0'));
      expect(policyCreate, contains('INSERT INTO hr.company_leave_balance_policy'));
      expect(policyCreate, contains('company.leave_balance_policy_created'));
      expect(policyCreate, isNot(contains('UPDATE hr.company_leave_balance_policy')));
      expect(policyCreate, isNot(contains('DELETE FROM hr.company_leave_balance_policy')));
    });

    test('employee-group parsing does not imply backend target validation', () {
      // The v1 configuration parser accepts this selector, but the current
      // backend validator has no employee_group lookup. It must fail closed
      // through the default case until same-company active-group validation
      // is implemented in the backend.
      expect(configuration, contains("'employee_group'"));
      expect(selectorValidation, contains('_ => throw const LeaveBalanceConfiguration()'));
      expect(selectorValidation, isNot(contains("'employee_group' =>")));
      expect(selectorValidation, contains('if (rows.isEmpty) throw const OperationConflict()'));
    });

    test('pay deduction needs an explicit company policy and has no legal default', () {
      final payPolicyClassStart = calculator.indexOf('final class LeavePayPolicy {');
      final payPolicyClassEnd = calculator.indexOf(
        '/// Produces an exact unpaid-leave deduction',
        payPolicyClassStart,
      );
      expect(payPolicyClassStart, isNonNegative);
      expect(payPolicyClassEnd, greaterThan(payPolicyClassStart));
      final payPolicyClass = calculator.substring(payPolicyClassStart, payPolicyClassEnd);
      expect(payPolicyClass, contains('required this.paidBasisPoints'));
      expect(payPolicyClass, contains('required this.unitBasis'));
      expect(payPolicyClass, contains('required this.unitsPerPayrollPeriod'));
      expect(payPolicyClass, isNot(contains('default')));
      expect(payPolicy, contains('await _requireSensitive(tx, company)'));
      expect(payPolicy, contains('INSERT INTO hr.company_leave_pay_policy'));
      expect(payPolicy, contains('effective_from'));
      expect(payPolicy, contains('company.leave_pay_policy_created'));
      expect(payPolicy, isNot(contains('UPDATE hr.company_leave_pay_policy')));
      expect(payPolicy, isNot(contains('DELETE FROM hr.company_leave_pay_policy')));
    });
  });
}
