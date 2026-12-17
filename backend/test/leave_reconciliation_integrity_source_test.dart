import 'dart:io';

import 'package:test/test.dart';

String section(String source, String start, String end) {
  final first = source.indexOf(start);
  if (first < 0) throw StateError('Missing source boundary: $start');
  final last = source.indexOf(end, first + start.length);
  if (last < 0) throw StateError('Missing source boundary: $end');
  return source.substring(first, last);
}

void expectInOrder(String source, List<String> markers) {
  var offset = 0;
  for (final marker in markers) {
    final index = source.indexOf(marker, offset);
    expect(index, isNonNegative, reason: 'Missing ordered source marker: $marker');
    offset = index + marker.length;
  }
}

void main() {
  final engine = File('lib/src/data/employee_leave_balance_engine.dart')
      .readAsStringSync();
  final leaves = File('lib/src/data/employee_leaves.dart').readAsStringSync();
  final consumption = File('lib/src/data/leave_consumption_ledger.dart')
      .readAsStringSync();
  final ledgerMigration = File('../db/migrations/160_leave_consumption_ledger.sql')
      .readAsStringSync();
  final reversalMigration = File('../db/migrations/161_leave_reversal_workflow.sql')
      .readAsStringSync();
  final reconciliationMigration =
      File('../db/migrations/178_leave_carryover_reconciliation.sql')
          .readAsStringSync();
  final policyValidationMigration =
      File('../db/migrations/179_leave_balance_policy_validation.sql')
          .readAsStringSync();
  final explicitPolicyMigration =
      File('../db/migrations/171_leave_balance_policy_consumption_compatibility.sql')
          .readAsStringSync();
  final archivedReconciliationMigration =
      File('../docs/consolidation/archive/branch-cleanup-2026-12-17/superseded-migrations/162_leave_carryover_reconciliation.sql')
          .readAsStringSync();
  final archivedPolicyValidationMigration =
      File('../docs/consolidation/archive/branch-cleanup-2026-12-17/superseded-migrations/163_leave_balance_policy_validation.sql')
          .readAsStringSync();
  final balance = section(
    engine,
    'Future<Map<String, dynamic>> balance({',
    'Future<Map<String, dynamic>> allocationCandidates({',
  );
  final pendingReset = section(
    engine,
    'Future<bool> _hasPendingCarryoverReset(',
    'Future<void> _authorizeEmployee(',
  );
  final accrue = section(
    engine,
    'Future<Map<String, dynamic>> accrue({',
    'Future<Map<String, dynamic>> prepareOpening({',
  );
  final carryoverReset = section(
    engine,
    'Future<void> _applyCarryoverReset(',
    'Future<Map<String, dynamic>?> _applyBalanceCap(',
  );
  final reversal = section(
    engine,
    'Future<Map<String, dynamic>?> reverseApprovedLeaveWithinTransaction(',
    'Future<void> _requirePostedCarryoverResets(',
  );

  group('F28 leave reconciliation source contract', () {
    test('T050 interim non-consuming receipts require exact history and no accounting rows', () {
      final nonConsumingProof = section(
        reconciliationMigration,
        'CREATE OR REPLACE FUNCTION hr.leave_approval_is_non_consuming(',
        'REVOKE ALL ON FUNCTION hr.leave_approval_is_non_consuming(uuid,uuid,uuid,integer)',
      );
      expect(nonConsumingProof, contains('LANGUAGE plpgsql STABLE SECURITY DEFINER'));
      expect(nonConsumingProof, contains('SET search_path=pg_catalog,hr'));
      expect(nonConsumingProof, contains("hr.employee_has_access(p_company,p_employee,'employee.manage')"));
      expect(nonConsumingProof, contains("hr.employee_has_access(p_company,p_employee,'employee.read_sensitive')"));
      expect(nonConsumingProof, contains('(h.company_id,h.employee_id,h.leave_id,h.version)='));
      expect(nonConsumingProof, contains('receipt.company_id=h.company_id AND receipt.user_id=h.user_id'));
      expect(nonConsumingProof, contains("receipt.permission='employee.manage'"));
      expect(nonConsumingProof, contains('receipt.received_at=h.occurred_at'));
      expect(nonConsumingProof, contains("lower(receipt.response->>'id')=h.leave_id::text"));
      expect(nonConsumingProof, contains("receipt.response->>'version'=h.version::text"));
      expect(nonConsumingProof, contains("jsonb_typeof(receipt.response->'consumes_balance')='boolean'"));
      expect(nonConsumingProof, contains("receipt.response->>'consumes_balance'='false'"));
      expect(nonConsumingProof, contains("jsonb_typeof("));
      expect(nonConsumingProof, contains("receipt.response#>>'{consumption_preview,consumes_balance}'='false'"));
      expect(nonConsumingProof, contains("NOT (receipt.response ?| ARRAY['consumption_id','balance_ledger_version'])"));
      expect(nonConsumingProof, contains('NOT EXISTS ('));
      expect(nonConsumingProof, contains('FROM hr.employee_leave_balance_debit_link debit'));
      expect(nonConsumingProof, contains('FROM hr.employee_leave_consumption_ledger consumption'));
      expect(nonConsumingProof, contains("receipt.response#>>'{consumption_preview,quantity}' ~ '^0(\\.0+)?$'"));
      expect(reconciliationMigration, contains(
        'REVOKE ALL ON FUNCTION hr.leave_approval_is_non_consuming(uuid,uuid,uuid,integer)',
      ));
    });

    test('T021 group-dated policy and T047 consumption facts remain in the leave path', () {
      expect(engine, contains('FROM hr.employee_group_assignment'));
      expect(engine, contains('memberOfGroup(rule.selectorId!, date)'));
      expect(engine, contains('previewConsumptionWithinTransaction('));
      expect(leaves, contains('previewConsumptionWithinTransaction('));
    });

    test('an unposted expiry or capped reset cannot be reported as a current balance', () {
      expectInOrder(balance, [
        'final pendingExpiry = await _hasPendingExpiry(',
        'final pendingCarryoverReset = await _hasPendingCarryoverReset(',
        'if (pendingExpiry || pendingCarryoverReset)',
        'throw const LeaveBalanceUnresolved()',
        'SELECT COALESCE(MAX(ledger_version),0)',
      ]);
      expect(balance, contains('Do not expose a stale balance'));
      expect(balance, contains('a read never invents or writes a balance change'));
    });

    test('only provable dated accrual lots are compared with the explicit carryover limit', () {
      expect(pendingReset, contains('SELECT min(effective_on)::text'));
      expect(pendingReset, contains('through.difference(from).inDays > _maxDays'));
      expect(pendingReset, contains('throw const LeaveBalanceUnresolved()'));
      expect(pendingReset, contains('for (final date in _resetDates(from, through, policies))'));
      expect(pendingReset, contains('if (rule.carryoverMode == \'all\' ||'));
      expect(pendingReset, contains("event_type='carryover_expiry'"));
      expectInOrder(pendingReset, [
        'if (reset.single[0] == true) continue',
        '_hasNonAccrualCarryoverSource(',
        'accrualOnly: true',
        'final total = await _sumLotAmounts(tx, lots)',
        'final allowed = rule.carryoverMode == \'none\'',
        'if (await _compareNumeric(tx, total, allowed) > 0) return true',
      ]);
      expect(pendingReset, contains('rule.carryoverMaximum!'));
      expect(pendingReset, contains('return false'));
    });

    test('reset boundary is strict and a lot expires on its effective date', () {
      expectInOrder(pendingReset, [
        'final allowed = rule.carryoverMode == \'none\'',
        'if (await _compareNumeric(tx, total, allowed) > 0) return true',
        'return false',
      ]);
      expect(carryoverReset, contains(
        'if (await _compareNumeric(tx, total, allowed) <= 0) return',
      ));

      // An expiry date is exclusive for restoration: on the expiry date the
      // original lot amount is not restored; only a later expiry survives.
      expect(engine, contains(
        'expiresOn != null && expiresOn.compareTo(effectiveOn) <= 0',
      ));
      expect(reversalMigration, contains(
        'WHEN l.expires_on<=r.effective_on THEN 0 ELSE a.amount END',
      ));
      expect(reversalMigration, contains(
        'employee_leave_balance_one_reversal_idx',
      ));
    });

    test('balance reconciliation is read-only and respects already-posted reset events', () {
      expect(balance, contains('_hasPendingCarryoverReset('));
      expect(balance, contains('SELECT COALESCE(sum(amount) FILTER'));
      expect(balance, isNot(contains('operations.apply(')));
      expect(balance, isNot(contains('INSERT INTO hr.employee_leave_balance_ledger')));
      expect(pendingReset, contains("AND effective_on=CAST(@date AS date)"));
      expect(pendingReset, contains('if (reset.single[0] == true) continue'));
      expect(pendingReset, isNot(contains('UPDATE hr.employee_leave_balance_ledger')));
      expect(pendingReset, isNot(contains('DELETE FROM hr.employee_leave_balance_ledger')));
    });

    test('authorized accrual posts a capped reset atomically and does not repost it', () {
      expect(accrue, contains('operations.apply('));
      expectInOrder(accrue, [
        'await _lockLedger(tx, company, employee, leaveType)',
        'if (currentVersion != ledgerVersion) throw const OperationConflict()',
        'await _processAutomaticEvents(',
        'eventType: \'accrual\'',
        "action: 'employee.leave_balance_accrued'",
      ]);
      expect(carryoverReset, contains('if (await _hasNonAccrualCarryoverSource('));
      expect(carryoverReset, contains('accrualOnly: true'));
      expectInOrder(carryoverReset, [
        'final total = await _sumLotAmounts(tx, accruedLots)',
        'final allowed = rule.carryoverMode == \'none\'',
        'if (await _compareNumeric(tx, total, allowed) <= 0) return',
        'final reduction = await _subtractNumeric(tx, total, allowed)',
        "eventType: 'carryover_expiry'",
      ]);
      expect(carryoverReset, isNot(contains('UPDATE hr.employee_leave_balance_ledger')));
      expect(carryoverReset, isNot(contains('DELETE FROM hr.employee_leave_balance_ledger')));
    });

    test('cross-reset reversal requires a posted reset when the cap reduced accrual lots', () {
      expectInOrder(reversal, [
        'await _lockLedger(tx, company, employee, leaveType)',
        'await _requirePostedCarryoverResets(',
        'final restoration = await _provableLeaveReversalAllocations(',
        'amount: restoration.balanceCredit',
      ]);
      expect(engine, contains("AND event_type='carryover_expiry'"));
      expect(engine, contains('a.reduction_ledger_id=CAST(@debit AS uuid)'));
      expect(engine, contains('throw const OperationConflict()'));
      expect(engine, contains('rule.carryoverMode == \'all\' ||'));
      expect(ledgerMigration, contains('employee_leave_consumption_one_reversal_idx'));
      expect(reconciliationMigration, contains(
        'CREATE OR REPLACE FUNCTION hr.guard_employee_leave_balance_reversal()'));
      expect(engine, contains("event_type='carryover_expiry'"));
      expect(reconciliationMigration, contains('reset.ledger_version>debit.ledger_version'));
      expect(reconciliationMigration, contains('reset.effective_on<=NEW.effective_on'));
      expect(reconciliationMigration, contains('NOT reset.allocation_required'));
      expect(reconciliationMigration, contains('sum(a.amount)'));
      expect(reconciliationMigration, isNot(contains(
        'leave reversal crosses an unresolved carryover reset')));
      expect(reconciliationMigration, contains('expected exactly one T051 restored_amount IN (0,amount) check'));
      expect(reconciliationMigration, contains('pg_get_constraintdef(c.oid)'));
      expect(reconciliationMigration, contains('EXECUTE format('));
      expect(reconciliationMigration, isNot(contains(
        'DROP CONSTRAINT employee_leave_balance_lot_allocation_reversal_restored_amount_check,',
      )));
    });

    test('a reset with no reduction is allowed only under the dated accrual cap', () {
      expect(engine, contains('accrualOnly: true'));
      expect(engine, contains('final total = await _sumLotAmounts(tx, lots)'));
      expect(engine, contains('final allowed = rule.carryoverMode == \'none\''));
      expect(engine, contains('if (await _compareNumeric(tx, total, allowed) <= 0)'));
      expect(engine, contains('if (reset.single[0] != true)'));
      expect(engine, contains('_hasNonAccrualCarryoverSource('));
      expect(reversalMigration, contains('employee_leave_balance_one_reversal_idx'));
      expect(reversalMigration, contains('employee_leave_balance_one_consumption_reversal_idx'));
    });

    test('reversal restores exact surviving amounts once and preserves dated history', () {
      expect(reversalMigration, contains('employee_leave_balance_one_reversal_idx'));
      expect(reversalMigration, contains('employee_leave_balance_one_consumption_reversal_idx'));
      expect(reversalMigration, contains('employee_leave_balance_allocation_reversal_immutable'));
      expect(reversalMigration, contains('BEFORE UPDATE OR DELETE ON hr.employee_leave_history'));
      expect(reversalMigration, contains('BEFORE UPDATE OR DELETE ON hr.employee_leave_balance_debit_link'));
      expect(reversalMigration, contains('BEFORE UPDATE OR DELETE ON hr.employee_leave_balance_lot_allocation_reversal'));
      expect(engine, contains('expiresOn != null && expiresOn.compareTo(effectiveOn) <= 0'));
      expect(reversal, contains('reversesLedgerId: debit'));
      expect(reversal, contains('consumptionReversalId: consumptionReversal'));
      expect(consumption, contains('INSERT INTO hr.employee_leave_consumption_ledger'));
      expect(consumption, isNot(contains('UPDATE hr.employee_leave_consumption_ledger')));
      expect(consumption, isNot(contains('DELETE FROM hr.employee_leave_consumption_ledger')));
    });

    test('carryover reconciliation does not infer meaning for ambiguous sources', () {
      expect(pendingReset, contains('_hasNonAccrualCarryoverSource('));
      expect(pendingReset, contains('accrualOnly: true'));
      expect(reversalMigration, contains('leave reversal crosses an unresolved carryover reset'));
      expect(reconciliationMigration, contains('employee_leave_balance_lot_allocation_net'));
      expect(reconciliationMigration, matches(RegExp(
        r"event_type\s*=\s*'accrual'",
      )));
      expect(leaves, contains("action: 'employee.leave_cancelled'"));
      expect(leaves, contains("UPDATE hr.employee_leave SET status='cancelled',version=@next"));
    });

    test('database rejects non-canonical leave policies on direct writes', () {
      expect(policyValidationMigration, contains(
        'CREATE OR REPLACE FUNCTION hr.leave_balance_policy_has_exact_keys',
      ));
      expect(policyValidationMigration, contains(
        'CREATE OR REPLACE FUNCTION hr.leave_balance_policy_is_canonical',
      ));
      expect(policyValidationMigration, contains("'schema_version'"));
      expect(policyValidationMigration, contains("'rules'"));
      expect(policyValidationMigration, contains("'rule_id'"));
      expect(policyValidationMigration, contains('jsonb_typeof'));
      expect(policyValidationMigration, contains('> 256'));
      expect(policyValidationMigration, contains('LANGUAGE plpgsql'));
      expect(policyValidationMigration, contains("jsonb_typeof(p_value) IS DISTINCT FROM 'object'"));
      expect(policyValidationMigration, contains('FROM jsonb_object_keys(p_value)'));
      expect(policyValidationMigration, isNot(contains('jsonb_object_length')));
      expect(policyValidationMigration, contains("p_value - p_keys = '{}'::jsonb"));
      expect(policyValidationMigration, contains('v_rule_id = ANY(v_ids)'));
      expect(policyValidationMigration, contains('v_number::numeric > 1000000'));
      expect(policyValidationMigration, contains('carryover'));
      expect(policyValidationMigration, contains("'all'"));
      expect(policyValidationMigration, contains("'maximum_units'"));
      expect(policyValidationMigration, contains("ARRAY['mode']"));
      expect(policyValidationMigration, contains("'calendar_year','calendar_month','policy_year','custom_period'"));
      expect(policyValidationMigration, contains("v_rule->>'unit' IS NULL"));
      expect(policyValidationMigration, contains("v_rule->>'proration' IS NULL"));
      expect(policyValidationMigration, contains("v_basis->>'holiday_treatment' IS NULL"));
      expect(policyValidationMigration, contains("v_carryover->>'reset_anchor' IS NULL"));
      expect(policyValidationMigration, contains('EXCEPTION WHEN others THEN'));
      expect(policyValidationMigration, contains(
        'company_leave_balance_policy_configuration_canonical',
      ));
      expect(policyValidationMigration, contains('NOT VALID'));
      expect(policyValidationMigration, contains("v_has_consumption_decision := p_configuration ? 'consumes_balance'"));
      expect(policyValidationMigration, contains("ARRAY['schema_version','consumes_balance','rules']"));
      expect(policyValidationMigration, contains("ARRAY['schema_version','rules']"));
      expect(policyValidationMigration, contains("jsonb_typeof(p_configuration->'consumes_balance')"));
      expect(policyValidationMigration, contains("p_configuration->>'consumes_balance' = 'true'"));
      expect(policyValidationMigration, contains("p_configuration->>'consumes_balance' = 'false'"));
      expect(explicitPolicyMigration, contains("configuration ?& ARRAY['schema_version','rules','consumes_balance']"));
      expect(explicitPolicyMigration, contains(') NOT VALID;'));
      expect(archivedReconciliationMigration, contains(
        'DROP CONSTRAINT employee_leave_balance_lot_allocation_reversal_restored_amount_check,',
      ));
      expect(archivedPolicyValidationMigration, contains('jsonb_object_length(p_value)'));
      expect(File('../db/migrations/162_leave_carryover_reconciliation.sql').existsSync(),
          isFalse);
      expect(File('../db/migrations/163_leave_balance_policy_validation.sql').existsSync(),
          isFalse);
      expect(policyValidationMigration, matches(RegExp(
        r'CHECK\s*\(\s*hr\.leave_balance_policy_is_canonical\s*\(\s*configuration\s*,\s*effective_from\s*\)\s*\)',
        caseSensitive: false,
      )));
    });
  });
}

