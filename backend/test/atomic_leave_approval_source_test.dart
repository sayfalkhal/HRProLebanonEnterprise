import 'dart:io';

import 'package:test/test.dart';

import '../lib/src/application/leave_balance_configuration.dart';

String sourceSection(String source, String start, String end) {
  final startAt = source.indexOf(start);
  if (startAt < 0) throw StateError('Missing source start: $start');
  final endAt = source.indexOf(end, startAt + start.length);
  if (endAt < 0) throw StateError('Missing source end: $end');
  return source.substring(startAt, endAt);
}

void expectInOrder(String source, List<String> markers) {
  var previous = -1;
  for (final marker in markers) {
    final next = source.indexOf(marker, previous + 1);
    expect(next, greaterThan(previous), reason: 'Expected source order: $marker');
    previous = next;
  }
}

void main() {
  final leaves = File('lib/src/data/employee_leaves.dart').readAsStringSync();
  final engine = File('lib/src/data/employee_leave_balance_engine.dart')
      .readAsStringSync();
  final ledger = File('lib/src/data/leave_consumption_ledger.dart')
      .readAsStringSync();
  final receipts = File('lib/src/application/idempotent_operations.dart')
      .readAsStringSync();
  final policyConfiguration =
      File('lib/src/application/leave_balance_configuration.dart')
          .readAsStringSync();
  final leaveRequest =
      File('lib/src/infrastructure/employee_leave_request.dart')
          .readAsStringSync();
  final policyPage =
      File('../desktop/lib/presentation/leave_balance_policy_page.dart')
          .readAsStringSync();
  final schema = File('../db/migrations/160_leave_consumption_ledger.sql')
      .readAsStringSync();
  final compatibilityMigration =
      File('../db/migrations/171_leave_balance_policy_consumption_compatibility.sql')
          .readAsStringSync();

  final decision = sourceSection(
    leaves,
    'Future<Map<String, dynamic>> decide({',
    'Future<void> _actor(',
  );
  final preview = sourceSection(
    engine,
    'Future<Map<String, dynamic>> previewConsumptionWithinTransaction(',
    'String _consumptionDecimal(',
  );
  final consumptionPolicyValidation = sourceSection(
    engine,
    'Future<bool> validateConsumptionPolicyWithinTransaction(',
    'Future<Map<String, dynamic>> previewConsumptionWithinTransaction(',
  );
  final adjustment = sourceSection(
    engine,
    'Future<Map<String, dynamic>> adjust({',
    'Future<List<_PolicyVersion>> _policies(',
  );
  final consumption = sourceSection(
    ledger,
    'Future<Map<String, dynamic>> recordConsumption({',
    'Future<Map<String, dynamic>> reverseConsumption({',
  );

  group('T050 atomic leave approval source contract (NOT RUN)', () {
    test('legacy and explicit consumption policy shapes parse as intended', () {
      expect(
        LeaveBalanceRule.parse({'schema_version': 1, 'rules': []}),
        isEmpty,
      );
      expect(
        () => LeaveBalanceRule.parse({
          'schema_version': 1,
          'rules': [],
          'unexpected': true,
        }),
        throwsA(isA<LeaveBalanceConfiguration>()),
      );
      expect(
        LeaveBalanceRule.parse({
          'schema_version': 1,
          'consumes_balance': false,
          'rules': [],
        }),
        isEmpty,
      );
      expect(
        () => LeaveBalanceRule.parse({
          'schema_version': 1,
          'consumes_balance': true,
          'rules': [],
        }),
        throwsA(isA<LeaveBalanceConfiguration>()),
      );
    });

    test('approval is one idempotent transaction with a pending row lock', () {
      expect(decision, contains('return operations.apply('));
      expect(decision, contains('mutate: (tx) async {'));
      expect(decision, contains("permission: 'employee.manage'"));
      expect(
        decision,
        contains("scopePermissions: ['employee.manage', 'employee.read_sensitive']"),
      );
      expect(decision, contains('AND id=CAST(@leave AS uuid) AND version=@version FOR UPDATE'));
      expect(decision, contains("rows.single[3] != 'pending'"));
      expect(decision, contains("if (!{'approved', 'rejected'}.contains(status))"));
      expect(decision, contains("status == 'approved' &&"));
      expect(decision, contains("details.keys.any((key) => key != 'note')"));
      expect(decision, contains('previewConsumptionWithinTransaction('));
      expect(preview, contains('await lockAttendanceCompany(tx, company)'));
      expect(preview, contains('hr.attendance_period_is_open('));
      expect(preview, contains('if (attendanceOpen.single[0] != true)'));
    });

    test('approval and both bookings share one transaction and ordered status', () {
      expectInOrder(decision, [
        "final consumptionPreview = status == 'approved'",
        'for (final rawFact in facts)',
        'UPDATE hr.employee_leave SET status=@status,version=@next',
        'await _recordStatus(',
        "action: 'employee.leave_status_changed'",
        'final balanceOperation = _uuidV4()',
        'final consumptionOperation = _uuidV4()',
        ').adjust(',
        'autoAllocateExpiringLots: true',
        'withinTransaction: tx,',
        ').recordConsumption(',
        'withinTransaction: tx,',
      ]);
      expect(decision, contains('operation: balanceOperation'));
      expect(decision, contains('operation: consumptionOperation'));
      expect(decision, contains("amount: '-\$consumptionQuantity'"));
      expect(decision, contains('leaveVersion: nextVersion'));
      expect(decision, contains('effectiveOn: effectiveOn'));
      expect(decision, contains('approvedLeaveId: leave'));
      expect(decision, contains('expectedPolicyId: selectedPolicyId!'));
      expect(decision, contains('expectedPolicyVersion: selectedPolicyVersion!'));
      expect(decision, contains('expectedRuleId: selectedRuleId!'));
    });

    test('zero quantity skips both writes and mixed effective rules fail closed', () {
      expectInOrder(decision, [
        'for (final rawFact in facts)',
        "fact['policy_id'] != policyId",
        'throw const LeaveBalanceUnresolved();',
        'UPDATE hr.employee_leave SET status=@status,version=@next',
      ]);
      final positiveBooking = sourceSection(
        decision,
        'if (consumptionQuantity != null &&',
        'return {',
      );
      expect(
        positiveBooking,
        contains(r"!RegExp(r'^0(?:\.0+)?$').hasMatch(consumptionQuantity)"),
      );
      expect(positiveBooking, contains(').adjust('));
      expect(positiveBooking, contains(').recordConsumption('));
      expect(positiveBooking, contains('final balanceOperation = _uuidV4()'));
      expect(positiveBooking, contains('final consumptionOperation = _uuidV4()'));
    });

    test('balance adjustment can join the approval transaction', () {
      expect(adjustment, contains('Session? withinTransaction'));
      expect(adjustment, contains('withinTransaction: withinTransaction'));
      expectInOrder(adjustment, [
        'await _lockLedger(tx, company, employee, leaveType)',
        'final version = await _ledgerVersion(',
        'if (version != ledgerVersion) throw const OperationConflict()',
        'final policy = _policyAt(policies, effectiveOn)',
        'if (selected.rule.unit != unit) throw const OperationConflict()',
        'final resulting = await _addNumeric(',
        'final id = await _insertLedger(',
        'await _insertAllocation(',
      ]);
      expect(adjustment, contains("SELECT CAST(@balance AS numeric)>=-CAST(@debt AS numeric)"));
    });

    test('suspended employee debit requires the approved leave guard', () {
      expect(adjustment, contains('String? approvedLeaveId'));
      expect(adjustment, contains('if (approvedLeaveId == null) {'));
      expect(adjustment, contains('} else if (withinTransaction == null ||'));
      expect(adjustment, contains("!amount.startsWith('-')"));
      expect(adjustment, contains('!autoAllocateExpiringLots ||'));
      expect(adjustment, contains('allocations != null ||'));
      expect(adjustment, contains('expectedPolicyId == null'));
      expect(adjustment, contains('expectedPolicyVersion == null'));
      expect(adjustment, contains('expectedRuleId == null'));
      expect(adjustment, contains("employeeStatus.single[0] != 'suspended'"));
      expect(adjustment, contains("AND status='approved'"));
      expect(adjustment, contains('requireActive: approvedLeaveId == null'));
      expect(adjustment, contains('selected.rule.id != expectedRuleId'));
      expect(adjustment, contains("selected.serviceState != 'in_service'"));
      expect(adjustment, contains('mustCoverThrough: approvedLeaveEndsOn'));
    });

    test('expiring lots use opt-in FIFO with full coverage in the same mutation', () {
      expect(adjustment, contains('bool autoAllocateExpiringLots = false'));
      expect(adjustment, contains('if (autoAllocateExpiringLots) true'));
      expect(adjustment, contains('if (autoAllocateExpiringLots && allocations != null)'));
      expectInOrder(adjustment, [
        'if (requiresAllocations && autoAllocateExpiringLots)',
        'final availableLots = await _eligibleLots(',
        'final available = await _sumLotAmounts(',
        'if (await _compareNumeric(tx, available, absoluteAmount) < 0)',
        'ledgerAllocations = await _oldestAllocations(',
        'if (await _compareNumeric(tx, allocatedTotal, absoluteAmount) != 0)',
      ]);
      expect(adjustment, contains('selected.rule.expiryMode == \'after_days\''));
    });

    test('consumption writer verifies approval, date, and payroll lock', () {
      expect(consumption, contains('Session? withinTransaction'));
      expect(consumption, contains('withinTransaction: withinTransaction'));
      expectInOrder(consumption, [
        'request.single[3] != \'approved\'',
        'request.single[4] != leaveVersion',
        'effectiveOn.compareTo(startsOn) < 0',
        'await _requireOpenPayrollPeriod(',
        'INSERT INTO hr.employee_leave_consumption_ledger(',
      ]);
      expect(consumption, contains("error.code == '23505' || error.code == 'P0409'"));
      expect(
        schema,
        contains('CREATE UNIQUE INDEX employee_leave_consumption_one_per_request_idx'),
      );
      expect(schema, contains("WHERE event_type='consumption'"));
      expect(schema, contains('p.starts_on<=request_ends_on AND p.ends_on>=request_starts_on'));
      expect(schema, contains("r.status IN ('locked','paid','accounting_exported')"));
    });

    test('receipt helper uses the supplied transaction without opening another', () {
      expect(receipts, contains('if (withinTransaction != null) {'));
      expect(receipts, contains('return applyToTransaction(withinTransaction);'));
      expect(receipts, contains('ON CONFLICT (company_id,user_id,operation_id) DO NOTHING'));
    });

    test('each leave type requires an explicit balance policy, independent of pay', () {
      expect(policyConfiguration, contains("'consumes_balance'"));
      expect(policyConfiguration, contains("final value = configuration['consumes_balance']"));
      expect(policyConfiguration, contains('if (value is! bool)'));
      expect(policyConfiguration, contains('throw const LeaveBalanceConfiguration()'));
      expect(policyPage, contains("'consumes_balance': _consumesBalance"));
      expect(policyPage, contains("value: true,"));
      expect(policyPage, contains("value: false,"));
      expect(policyPage, contains('Explicitly choose whether this type consumes balance.'));
      expect(policyPage, contains('Pay policy is separate and does not determine deductions.'));
      expect(policyPage, contains('if (_consumesBalance == true)'));
      expect(policyPage, contains('if (_consumesBalance == false)'));
      expect(leaveRequest, contains('LeaveBalanceRule.parse(configuration)'));
    });

    test('non-consuming policies skip debit and consumption but keep atomic approval', () {
      expect(preview, contains("'consumes_balance': false"));
      expect(preview, contains("'consumes_balance': true"));
      expect(preview, contains('consumptionDecisions.length != 1'));
      expect(preview, contains('consumptionDecisions.single == false'));
      expect(decision, contains("consumptionPreview['consumes_balance']"));
      expect(decision, contains('if (!policyFlag)'));
      expectInOrder(decision, [
        'if (!policyFlag)',
        "UPDATE hr.employee_leave SET status=@status,version=@next",
        'await _recordStatus(',
        "action: 'employee.leave_status_changed'",
        'if (consumptionQuantity != null &&',
        ').adjust(',
        ').recordConsumption(',
      ]);
      expect(decision, contains('await _recordStatus('));
      expect(decision, contains("action: 'employee.leave_status_changed'"));
      expect(decision, contains('withinTransaction: tx,'));
      expect(decision, contains('operations.apply('));
    });

    test('T051 history marker records whether an accounting debit exists', () {
      expect(decision, contains('approvalBalanceConsumption: consumesBalance == null'));
      expect(decision, contains('consumesBalance &&'));
      expect(decision, contains('consumptionQuantity != null'));
      expect(decision, contains("consumptionQuantity.contains(RegExp(r'[1-9]'))"));
      expect(decision, contains('await _linkApprovalDebit('));
      expect(decision, contains("if (!policyFlag)"));
    });

    test('unknown policy and missing request policy fail closed before approval', () {
      expect(policyConfiguration, contains('static bool? consumesBalance('));
      expect(policyConfiguration, contains('if (value is! bool)'));
      expect(leaveRequest, contains('LeaveBalanceRule.parse(configuration)'));
      expect(
        leaves,
        contains('validateConsumptionPolicyWithinTransaction('),
      );
      expect(consumptionPolicyValidation, contains('_policies(tx, company, employee, leaveType)'));
      expect(consumptionPolicyValidation, contains('if (policy == null) throw const LeaveBalanceUnresolved()'));
      expect(consumptionPolicyValidation, contains('if (decisions.length != 1) throw const LeaveBalanceUnresolved()'));
      expect(consumptionPolicyValidation, contains('return decisions.single;'));
      expect(consumptionPolicyValidation, isNot(contains('previewConsumptionWithinTransaction(')));
      expect(consumptionPolicyValidation, isNot(contains('readScheduleTimelines(')));
      expect(consumptionPolicyValidation, isNot(contains('hr.attendance_period_is_open(')));
      expectInOrder(leaves, [
        'validateConsumptionPolicyWithinTransaction(',
        'final id = _uuidV4()',
        'INSERT INTO hr.employee_leave',
      ]);
    });

    test('legacy policy reads remain available but never imply consumption', () {
      // Policies written before consumes_balance was introduced remain
      // readable. Their absent flag is UNKNOWN, so approval cannot infer a
      // debit or silently treat the leave as non-consuming.
      expect(policyConfiguration, contains('static bool? consumesBalance('));
      expect(policyConfiguration, contains("final hasExplicitDecision = configuration.containsKey('consumes_balance')"));
      expect(policyConfiguration, contains("? {'schema_version', 'consumes_balance', 'rules'}"));
      expect(policyConfiguration, contains(": {'schema_version', 'rules'};"));
      expect(policyConfiguration, contains('if (!hasExplicitDecision) return null;'));
      expect(policyConfiguration, contains('return null;'));
      expect(leaveRequest, contains('LeaveBalanceRule.parse(configuration)'));
      expect(consumptionPolicyValidation, contains('if (consumesBalance == null) throw const LeaveBalanceUnresolved()'));
      expect(decision, contains('if (policyFlag is! bool) throw const LeaveBalanceUnresolved()'));
    });

    test('new policy writes require an explicit boolean consumption decision', () {
      expect(policyConfiguration, contains('static bool? consumesBalance('));
      expect(leaves, contains('if (LeaveBalanceRule.consumesBalance(configuration) == null)'));
      expect(policyConfiguration, contains('if (value is! bool)'));
      expect(policyConfiguration, contains('throw const LeaveBalanceConfiguration()'));
    });

    test('171 preserves legacy rows and enforces explicit new policy shape', () {
      expect(compatibilityMigration, contains('ADD CONSTRAINT company_leave_balance_policy_consumption_explicit'));
      expect(compatibilityMigration, contains("configuration ?& ARRAY['schema_version','rules','consumes_balance']"));
      expect(compatibilityMigration, contains("configuration - ARRAY['schema_version','rules','consumes_balance'] = '{}'::jsonb"));
      expect(compatibilityMigration, contains('CASE\n      WHEN jsonb_typeof(configuration) = \'object\''));
      expect(compatibilityMigration, contains("WHEN jsonb_typeof(configuration) = 'object' THEN\n        CASE"));
      expect(compatibilityMigration, contains("WHEN jsonb_typeof(configuration->'rules') = 'array'"));
      expect(compatibilityMigration, contains("jsonb_typeof(configuration->'consumes_balance') = 'boolean'"));
      expect(compatibilityMigration, contains("CASE configuration->>'consumes_balance'"));
      expect(compatibilityMigration, contains("WHEN 'true' THEN jsonb_array_length(configuration->'rules') > 0"));
      expect(compatibilityMigration, contains("jsonb_array_length(configuration->'rules') > 0"));
      expect(compatibilityMigration, contains("jsonb_array_length(configuration->'rules') = 0"));
      expect(compatibilityMigration, contains('END) IS TRUE'));
      expect(compatibilityMigration, isNot(contains('jsonb_object_length')));
      expect(compatibilityMigration, contains(') NOT VALID;'));
      expect(compatibilityMigration, contains('reserved migration 179'));
      expect(compatibilityMigration, contains('before T052 migration 163 is merged'));
      expect(compatibilityMigration, contains('does not replace or relax that validator'));
      expect(compatibilityMigration, isNot(contains('GRANT')));
      expect(compatibilityMigration, isNot(contains('FROM PUBLIC')));
    });
  });
}
