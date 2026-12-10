import 'dart:io';

import 'package:test/test.dart';

import '../lib/src/infrastructure/directory_input.dart' show directoryUuid;

String section(String source, String start, String end) {
  final first = source.indexOf(start);
  if (first < 0) throw StateError('Missing source boundary: $start');
  final last = source.indexOf(end, first + start.length);
  if (last < 0) throw StateError('Missing source boundary: $end');
  return source.substring(first, last);
}

void expectInOrder(String source, List<String> markers) {
  var from = 0;
  for (final marker in markers) {
    final index = source.indexOf(marker, from);
    expect(index, isNonNegative, reason: 'Missing ordered source: $marker');
    from = index + marker.length;
  }
}

void main() {
  final route = File('lib/src/infrastructure/employee_leave_request.dart')
      .readAsStringSync();
  final leaves = File('lib/src/data/employee_leaves.dart').readAsStringSync();
  final engine = File('lib/src/data/employee_leave_balance_engine.dart')
      .readAsStringSync();
  final consumption = File('lib/src/data/leave_consumption_ledger.dart')
      .readAsStringSync();
  final migration = File('../db/migrations/161_leave_reversal_workflow.sql')
      .readAsStringSync();
  final reconciliationMigration =
      File('../db/migrations/162_leave_carryover_reconciliation.sql')
          .readAsStringSync();
  final previousMigration = File('../db/migrations/160_leave_consumption_ledger.sql')
      .readAsStringSync();
  final lotMigration = File('../db/migrations/113_employee_leave_balance_lots.sql')
      .readAsStringSync();
  final allocationReversalGuard = section(
    reconciliationMigration,
    'CREATE OR REPLACE FUNCTION hr.guard_employee_leave_balance_allocation_reversal()',
    '-- The existing deferred checkpoint',
  );
  final triggerGuard = section(
    migration,
    'CREATE FUNCTION hr.guard_employee_leave_lifecycle()',
    'CREATE FUNCTION hr.guard_employee_leave_reversal_history()',
  );
  final cancel = section(
    leaves,
    'Future<Map<String, dynamic>> cancel({',
    'Future<void> _linkApprovalDebit(',
  );
  final reversal = section(
    engine,
    'Future<Map<String, dynamic>?> reverseApprovedLeaveWithinTransaction(',
    'Future<void> _requirePostedCarryoverResets(',
  );

  group('F28 leave reversal source contract', () {
    test('the exact cancel route requires authorization, operation and version', () {
      final match = RegExp(
        r"static final _route = RegExp\(\s*'([^']+)'",
      ).firstMatch(route);
      expect(match, isNotNull);
      final expression = RegExp(
        match!.group(1)!
            .replaceAll(r'$directoryUuid', directoryUuid)
            .replaceAll(r'\$', r'$'),
        caseSensitive: false,
      );
      const path = '/v1/companies/11111111-1111-4111-8111-111111111111'
          '/employees/22222222-2222-4222-8222-222222222222'
          '/leaves/33333333-3333-4333-8333-333333333333/cancel';
      expect(expression.matchAsPrefix(path)?.group(4), 'cancel');
      expect(expression.matchAsPrefix('/unexpected$path'), isNull);
      expect(expression.matchAsPrefix('$path/unexpected'), isNull);
      expect(expression.matchAsPrefix(path.replaceAll('33333333', 'invalid')), isNull);
      expect(route, contains('_route.matchAsPrefix(request.uri.path)'));

      final handler = section(
        route,
        "if (request.method == 'POST' && leave != null && action == 'cancel')",
        "'method_not_allowed'",
      );
      expect(handler, contains('request.uri.hasQuery'));
      expect(handler, contains('body.length != 2'));
      expectInOrder(handler, [
        'operationId(request)',
        'expectedVersion(request)',
        "body['effective_on']",
        "body['reason']",
        'await leaves.cancel(',
      ]);
      expect(route, contains("if (actor == null)"));
      expect(route, contains("jsonReply(request.response, 403"));
      expect(route, contains("jsonReply(request.response, 409"));
    });

    test('only the locked current approved version can cancel in one operation', () {
      expect(cancel, contains('scopeEmployee: employee'));
      expect(cancel, contains("scopePermissions: ['employee.manage', 'employee.read_sensitive']"));
      expect(cancel, contains("cipher.fingerprint(cancellationReason)"));
      expect(cancel, contains('cancellationReason.isEmpty'));
      expect(cancel, contains('cancellationReason.runes.length > 1000'));
      expect(cancel, contains('date.toIso8601String().substring(0, 10) != effectiveOn'));
      expect(cancel, contains('version == 2147483647'));
      expectInOrder(cancel, [
        'operations.apply(',
        'mutate: (tx) async',
        'AND id=CAST(@leave AS uuid) AND version=@version FOR UPDATE',
        "rows.single[3] != 'approved'",
        'await cipher.encrypt(',
        "UPDATE hr.employee_leave SET status='cancelled',version=@next",
        'await _recordStatus(',
        "previous: 'approved'",
        "next: 'cancelled'",
        '.reverseApprovedLeaveWithinTransaction(',
        'tx,',
        "action: 'employee.leave_cancelled'",
      ]);
      final audit = section(cancel, 'await _audit(', 'return {');
      expect(audit, isNot(contains('cancellationReason')));
      expect(audit, isNot(contains('reasonCiphertext')));
      expect(triggerGuard, contains("OLD.status='approved' AND NEW.status='cancelled'"));
      expect(triggerGuard, contains('NEW.version<>OLD.version+1'));
      expect(triggerGuard, contains('OLD.payload_ciphertext'));
      expect(migration, contains('cancellation_reason_ciphertext IS NOT NULL'));
      expect(migration, contains('employee_leave_history_immutable'));
    });

    test('both approval result IDs produce one scoped immutable debit link', () {
      final approval = section(
        leaves,
        'Future<Map<String, dynamic>> decide({',
        'Future<Map<String, dynamic>> cancel({',
      );
      expect(approval, contains("!{'approved', 'rejected'}.contains(status)"));
      expectInOrder(approval, [
        'approvalBalanceConsumption:',
        'balanceAdjustment = await EmployeeLeaveBalanceEngine(',
        'withinTransaction: tx',
        '.recordConsumption(',
        'withinTransaction: tx',
        'await _linkApprovalDebit(',
        "consumption: consumptionRecord['id']",
        "debitLedger: debit['id']",
      ]);
      expect(migration, contains('PRIMARY KEY(company_id,leave_id)'));
      expect(migration, contains('UNIQUE(company_id,consumption_id)'));
      expect(migration, contains('UNIQUE(company_id,debit_ledger_id)'));
      expect(migration, contains('employee_leave_balance_debit_link_immutable'));
      expect(migration, contains("d.amount=-c.amount AND d.unit=c.unit AND d.effective_on=c.effective_on"));
      expect(migration, contains(
        "lower(receipt.response->>'consumption_id')=c.id::text",
      ));
      expect(migration, contains("receipt.response->>'balance_ledger_version'"));
      expect(migration, contains('leave_matches=1 AND consumption_matches=1 AND debit_matches=1'));
    });

    test('unproven legacy data cannot create a historical credit', () {
      expect(migration, contains('h.approval_balance_consumption IS FALSE'));
      expect(migration, contains(r"'{consumption_preview,quantity}' ~ '^0(\.0+)?$'"));
      expect(migration, contains(
        "NOT (receipt.response ?| ARRAY['consumption_id','balance_ledger_version'])",
      ));
      expectInOrder(reversal, [
        'if (consumption == null && linkedDebit == null)',
        'SELECT hr.leave_approval_is_non_consuming(',
        'if (proof.single[0] == true) return null',
        'throw const OperationConflict()',
        'approvalConsumed == false || consumption == null || debit == null',
        '.reverseConsumption(',
      ]);
      expect(migration, contains('leave cancellation has no proven original accounting status'));
    });

    test('closed original and posting periods reject inclusive date boundaries', () {
      expectInOrder(triggerGuard, [
        'pg_advisory_xact_lock(hashtextextended(NEW.company_id::text,0))',
        'ORDER BY e.sequence DESC LIMIT 1',
        'p.starts_on<=OLD.ends_on AND p.ends_on>=OLD.starts_on',
        "latest.event='closed'",
        'pg_advisory_xact_lock(160048,hashtext(NEW.company_id::text))',
        'p.starts_on<=OLD.ends_on AND p.ends_on>=OLD.starts_on',
        "r.status IN ('locked','paid','accounting_exported')",
      ]);
      expect(previousMigration, contains('pg_advisory_xact_lock(160048,hashtext(NEW.company_id::text))'));
      expect(migration, contains('NEW.cancellation_effective_on BETWEEN p.starts_on AND p.ends_on'));
      expect(migration, contains('leave cancellation date falls in a closed payroll period'));
      expect(reversal, contains('effectiveOn.compareTo(debitDate) < 0'));
      expect(reversal, contains('effectiveOn.compareTo(latestEffectiveOn) < 0'));
    });

    test('partial, repeated and wrong-scope reversals fail database guards', () {
      expect(previousMigration, contains('employee_leave_consumption_one_reversal_idx'));
      expect(migration, contains('employee_leave_history_one_cancellation_idx'));
      expect(migration, contains('employee_leave_balance_one_reversal_idx'));
      expect(migration, contains('employee_leave_balance_one_consumption_reversal_idx'));
      expect(migration, contains('PRIMARY KEY(company_id,original_allocation_id)'));
      expect(migration, contains('r.operation_id=NEW.operation_id AND r.created_by=NEW.created_by'));
      expect(migration, contains('h.cancellation_effective_on=NEW.effective_on AND h.user_id=NEW.created_by'));
      expect(migration, contains('hr.attendance_employee_has_access('));
      expect(migration, contains('leave cancellation requires both accounting reversals'));
      expect(migration, contains('leave consumption reversal requires its balance reversal'));
      expect(migration, contains('leave balance reversal must account for each original allocation'));
      expect(migration, contains('DEFERRABLE INITIALLY DEFERRED'));
      expect(consumption, contains('required Session withinTransaction'));
      expect(consumption, contains("'reversal',-CAST(@amount AS numeric)"));
      expectInOrder(reversal, [
        '.reverseConsumption(',
        'withinTransaction: tx',
        "eventType: 'leave_reversal'",
        'reversesLedgerId: debit',
        'consumptionReversalId: consumptionReversal',
        'INSERT INTO hr.employee_leave_balance_lot_allocation_reversal',
      ]);
    });

    test('a reversal preserves original lots without restoring expired amounts', () {
      expect(migration, contains('WHEN l.expires_on<=r.effective_on THEN 0 ELSE a.amount END'));
      expect(engine, contains('expiresOn != null && expiresOn.compareTo(effectiveOn) <= 0'));
      expect(migration, contains('sum(r.amount-r.restored_amount)'));
      expect(migration, contains('NEW.amount IS DISTINCT FROM -debit_amount-expired_share'));
      expect(migration, contains("amount<>0 OR event_type='leave_reversal'"));
      expect(migration, contains('WITH (security_invoker=true)'));
      expect(migration, contains('lot_id,reversal_ledger_id,-restored_amount'));
      expect(migration, contains('WHERE restored_amount>0'));
      expect(migration, contains('previous_reduction.id=previous.ledger_id'));
      expect(migration, contains('cannot allocate an already reversed leave debit'));
      expect(migration, contains('allocated_to_reduction+NEW.amount>-reduction_amount'));
      expect(migration, contains('sum(a.amount) OVER (ORDER BY r.effective_on,r.ledger_version'));
      expect(migration, contains('greatest(allocated_at_reduction,max_allocated_after_reduction)+NEW.amount>lot_amount'));
      expect(engine, contains('hr.employee_leave_balance_lot_allocation_net'));
      final createLot = section(
        lotMigration,
        'CREATE FUNCTION hr.create_employee_leave_balance_lot()',
        'CREATE FUNCTION hr.guard_employee_leave_balance_lot_allocation()',
      );
      expect(createLot, contains("NEW.event_type IN ('opening_balance','accrual','adjustment')"));
      expect(createLot, isNot(contains('leave_reversal')));
      expect(migration, contains('employee_leave_balance_allocation_reversal_immutable'));
      expect(migration, contains('leave reversal crosses an unresolved carryover reset'));
      expect(reconciliationMigration, contains(
        'CREATE OR REPLACE FUNCTION hr.guard_employee_leave_balance_reversal()'));
    });

    test('a bounded reset prevents restoration of pre-reset allocation amounts', () {
      expectInOrder(reversal, [
        'await _lockLedger(tx, company, employee, leaveType)',
        'await _requirePostedCarryoverResets(',
        'final restoration = await _provableLeaveReversalAllocations(',
        'withinTransaction: tx',
        'amount: restoration.balanceCredit',
      ]);
      expect(engine, contains('lot.original_amount::numeric::text'));
      expect(engine, contains('debit.allocation_required'));
      expect(engine, contains('required bool allocationRequired'));
      expect(engine, contains('if (allocationRequired &&'));
      expect(engine, contains('await _compareNumeric(tx, allocated, absoluteDebit) != 0'));
      expect(engine, contains('hr.employee_leave_balance_lot_allocation_net net'));
      // Example boundary: lot 10, pre-reset debit 4, reset reduction 1 to cap
      // 5, then debit 2. A raw net-capacity calculation yields 3, but restoring
      // that amount would undo reset history. A bounded anchor forces zero.
      expect(engine, contains('lot.original_amount-COALESCE(sum(net.amount) FILTER ('));
      expect(engine, contains('WHERE movement.effective_on<=CAST(@effective_on AS date)'));
      expectInOrder(engine, [
        'final boundedResetCrossed = await _requirePostedCarryoverResets(',
        'allowLotRestoration: !boundedResetCrossed',
        'boundedResetCrossed = true',
        'if (await _compareNumeric(tx, total, allowed) <= 0) continue',
        "final restorable = !allowLotRestoration || expired",
        "? '0'",
      ]);
      expect(engine, contains('date.isAtSameMomentAs(_date(debitDate))'));
      expect(engine, contains("if (sourceEvent != 'accrual'"));
      expect(engine, contains('expiresOn != null && expiresOn.compareTo(effectiveOn) <= 0'));
      expect(engine, contains('await _minimumNumeric(tx, allocationAmount, capacity)'));
      expect(engine, contains('unallocatedDebt = await _subtractNumeric('));
      expect(engine, contains('balanceCredit: await _addNumeric(tx, unallocatedDebt, restored)'));
      expect(reconciliationMigration, contains('restored_amount'));
      expect(reconciliationMigration, contains(
        'employee_leave_balance_lot_allocation_reversal_restored_amount_check'));
      expect(reconciliationMigration, contains('restored_amount>=0 AND restored_amount<=amount'));
      expect(reconciliationMigration, contains('restored_amount=trunc(restored_amount,6)'));
      expect(reconciliationMigration, contains('WHEN source.event_type=\'accrual\''));
      expect(reconciliationMigration, contains('l.expires_on IS NOT NULL AND l.expires_on<=r.effective_on'));
      expect(reconciliationMigration, contains('THEN 0'));
      expect(reconciliationMigration, contains('THEN least(a.amount,greatest(l.original_amount-COALESCE(('));
      expect(reconciliationMigration, contains('movement.effective_on<=r.effective_on'));
      expectInOrder(allocationReversalGuard, [
        "WHEN source.event_type='accrual'",
        'l.expires_on<=r.effective_on',
        'THEN 0',
        "WHEN source.event_type='accrual' AND (",
        "reset.event_type='carryover_expiry'",
        'reset.ledger_version>debit.ledger_version',
        'reset.effective_on<=r.effective_on',
        'FROM hr.company_leave_balance_policy p',
        'p.effective_from>debit.effective_on',
        "COALESCE(rule_record.rule->'carryover'->>'mode','')<>'all'",
        'THEN 0',
        'THEN least(a.amount,greatest(l.original_amount-COALESCE((',
      ]);
      expect(allocationReversalGuard, contains(
        "jsonb_typeof(p.configuration->'rules') IS DISTINCT FROM 'array'"));
      expect(allocationReversalGuard, contains('jsonb_array_length'));
      expect(reconciliationMigration, contains('reset.ledger_version>debit.ledger_version'));
      expect(reconciliationMigration, contains('reset.effective_on<=NEW.effective_on'));
      expect(reconciliationMigration, contains('NOT reset.allocation_required'));
      expect(reconciliationMigration, contains('sum(a.amount)'));
      expect(reconciliationMigration, contains(
        'CREATE OR REPLACE FUNCTION hr.guard_employee_leave_balance_allocation_reversal()'));
      expect(reconciliationMigration, contains(
        'The existing deferred checkpoint\'s equation remains unchanged'));
      expect(reconciliationMigration, isNot(contains(
        'CREATE OR REPLACE FUNCTION hr.check_employee_leave_balance_reversal()')));
      expect(migration, contains('employee_leave_balance_one_reversal_idx'));
      expect(migration, contains('employee_leave_balance_one_consumption_reversal_idx'));
      expect(migration, contains('employee_leave_balance_allocation_reversal_immutable'));
      expect(reconciliationMigration, contains('hashtextextended'));
      expect(reconciliationMigration, contains('NEW.company_id::text'));
      expect(reconciliationMigration, contains('NEW.employee_id::text'));
      expect(reconciliationMigration, contains('NEW.leave_type'));
      expect(reconciliationMigration, isNot(contains(
        'UPDATE hr.employee_leave_balance_ledger')));
      expect(reconciliationMigration, isNot(contains(
        'DELETE FROM hr.employee_leave_balance_ledger')));
    });

    test('unposted resets, ambiguous sources and expired lots fail closed', () {
      expect(engine, contains('if (reset.single[0] != true)'));
      expect(engine, contains('throw const OperationConflict()'));
      expect(engine, contains('_hasNonAccrualCarryoverSource('));
      expect(engine, contains('if (await _compareNumeric(tx, total, allowed) <= 0) continue'));
      expect(engine, contains("event_type='carryover_expiry'"));
      expect(reconciliationMigration, contains('expires_on<=r.effective_on'));
      expect(reconciliationMigration, contains('leave_balance_allocation_reversal_immutable'));
    });
  });
}
