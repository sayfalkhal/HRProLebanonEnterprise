import 'dart:io';

import 'package:test/test.dart';

String sourceSection(String source, String start, String end) {
  final startAt = source.indexOf(start);
  if (startAt < 0) throw StateError('Source section not found: $start');
  final endAt = source.indexOf(end, startAt + start.length);
  if (endAt < 0) throw StateError('End of source section not found: $end');
  return source.substring(startAt, endAt);
}

void main() {
  final engine = File('lib/src/data/employee_leave_balance_engine.dart')
      .readAsStringSync();
  final request = File('lib/src/infrastructure/employee_leave_balance_request.dart')
      .readAsStringSync();
  final migration = File('../db/migrations/113_employee_leave_balance_lots.sql')
      .readAsStringSync();
  final integration = File('test/api_integration_test.dart').readAsStringSync();

  group('F28 accrual-lot allocation source regressions (NOT RUN)', () {
    test('leave-balance request routes require exact beginning and end', () {
      for (final route in ['_base', '_child', '_review']) {
        final match = RegExp(
          'static final $route = RegExp\\(\\s*\'([^\']+)\'',
          dotAll: true,
        ).firstMatch(request);
        expect(match, isNotNull, reason: '$route route declaration exists');
        final pattern = match!.group(1)!;
        expect(pattern, startsWith('^'), reason: '$route rejects path prefixes');
        expect(pattern, endsWith(r'$'), reason: '$route rejects path suffixes');
        final exactPath = switch (route) {
          '_base' => '/v1/companies/11111111-1111-4111-8111-111111111111'
              '/employees/22222222-2222-4222-8222-222222222222/leave-balances',
          '_child' => '/v1/companies/11111111-1111-4111-8111-111111111111'
              '/employees/22222222-2222-4222-8222-222222222222'
              '/leave-balances/accruals',
          _ => '/v1/companies/11111111-1111-4111-8111-111111111111'
              '/employees/22222222-2222-4222-8222-222222222222'
              '/leave-balances/opening-imports/33333333-3333-4333-8333-333333333333/review',
        };
        final routePattern = RegExp(pattern, caseSensitive: false);
        expect(routePattern.hasMatch(exactPath), isTrue, reason: '$route keeps its exact path');
        expect(routePattern.hasMatch('/unexpected$exactPath'), isFalse);
        expect(routePattern.hasMatch('$exactPath/unexpected'), isFalse);
      }
      expect(request, contains('_base.firstMatch(request.uri.path)'));
      expect(request, contains('_child.firstMatch(request.uri.path)'));
      expect(request, contains('_review.firstMatch(request.uri.path)'));
    });

    test('expiry allocates only its own accrual lot remainder', () {
      final expiry = sourceSection(
        engine,
        'Future<void> _expireLotsAt(',
        'Future<void> _applyCarryoverReset(',
      );
      expect(expiry, contains("s.event_type='accrual'"));
      expect(expiry, contains('l.expires_on=CAST(@date AS date)'));
      expect(expiry, contains('r.effective_on<=CAST(@date AS date)'));
      expect(expiry, contains('HAVING l.original_amount>COALESCE('));
      expect(expiry, contains('amount: await _negativeNumeric(tx, remaining)'));
      expect(expiry, contains('allocationTargetLotId: lot[0] as String'));
      expect(expiry, contains('reductionLedgerId: id'));
      expect(expiry, contains('lotId: lot[0] as String'));
      expect(expiry, contains('amount: remaining'));
      expect(expiry, contains("'allocations': [{'lot_id': lot[0], 'amount': remaining}]"));

      expect(migration, contains("IF NEW.event_type='expiry' THEN"));
      expect(migration, contains('l.id=NEW.allocation_target_lot_id'));
      expect(migration, contains('target_expires_on IS DISTINCT FROM NEW.effective_on'));
      expect(migration, contains('source_policy_id IS DISTINCT FROM NEW.policy_id'));
      expect(migration, contains('source_policy_version IS DISTINCT FROM NEW.policy_version'));
      expect(migration, contains('source_rule_id IS DISTINCT FROM NEW.rule_id'));
      expect(migration, contains('source_period_start IS DISTINCT FROM NEW.period_start'));
      expect(migration, contains('source_period_end IS DISTINCT FROM NEW.period_end'));
      expect(integration, contains('F28 accrual lots keep expiry local and reset/cap allocate oldest first'));
      expect(integration, contains('januaryExpiryLot'));
      expect(integration, contains('februaryExpiryLot'));
      expect(integration, contains('reduction.allocation_target_lot_id::text'));
    });

    test('reset and cap allocate oldest eligible lots in stable order', () {
      final eligible = sourceSection(
        engine,
        'Future<List<Map<String, String>>> _eligibleLots(',
        'Future<bool> _hasNonAccrualCarryoverSource(',
      );
      final oldest = sourceSection(
        engine,
        'Future<List<Map<String, String>>> _oldestAllocations(',
        'Future<String> _sumAllocationAmounts(',
      );
      final reset = sourceSection(
        engine,
        'Future<void> _applyCarryoverReset(',
        'Future<Map<String, dynamic>?> _applyBalanceCap(',
      );
      final cap = sourceSection(
        engine,
        'Future<Map<String, dynamic>?> _applyBalanceCap(',
        'Future<Map<String, dynamic>?> _appendAutomaticReduction(',
      );
      expect(eligible, contains('l.effective_on<=CAST(@date AS date)'));
      expect(eligible, contains('l.expires_on>CAST(@date AS date)'));
      expect(eligible, contains('ORDER BY l.effective_on,l.id'));
      expect(oldest, contains('for (final lot in lots)'));
      expect(oldest, contains('LEAST(CAST(@remaining AS numeric),CAST(@available AS numeric))'));
      expect(oldest, contains('if (await _compareNumeric(tx, remaining, \'0\') > 0)'));
      expect(reset, contains('accrualOnly: true'));
      expect(reset, contains("eventType: 'carryover_expiry'"));
      expect(reset, contains('lots: accruedLots'));
      expect(cap, contains('_eligibleLots(tx, company, employee, leaveType, effectiveOn)'));
      expect(cap, contains("eventType: 'cap'"));
      expect(cap, contains('lots: lots'));

      final automatic = sourceSection(
        engine,
        'Future<void> _appendAutomaticReduction(',
        'Future<List<Map<String, String>>> _eligibleLots(',
      );
      expect(automatic, contains('final allocations = await _oldestAllocations(tx, lots, reduction)'));
      expect(automatic, contains('for (final allocation in allocations)'));
      final capCase = sourceSection(
        integration,
        'final capAllocations = await owner.execute(',
        'final capResponseEntry =',
      );
      expect(capCase, contains('ORDER BY lot.effective_on,lot.id'));
      expect(capCase, contains('expect(capAllocations.single.toList(), ['));
      expect(capCase, contains("'cap',"));
      expect(capCase, contains("'2051-01-31',"));
      expect(capCase, contains('capLots.first[0]'));
      final resetCase = sourceSection(
        integration,
        'final resetAllocations = await owner.execute(',
        'final resetResponseEntry =',
      );
      expect(resetCase, contains('ORDER BY lot.effective_on,lot.source_ledger_id'));
      expect(resetCase, contains('expect(resetAllocations.first.toList(), ['));
      expect(resetCase, contains("'2051-01-01',"));
      expect(resetCase, contains("resetAllocations.last[4], '2051-12-31'"));
    });

    test('expiring negative adjustments require exact explicit target allocations', () {
      final adjustmentRoute = sourceSection(
        request,
        "if (childKind == 'adjustments') {",
        "if (!_keys(body, {\n          'leave_type',\n          'amount',\n          'unit',\n          'effective_on',\n          'source',\n          'reason',\n        }))",
      );
      final adjust = sourceSection(
        engine,
        'Future<Map<String, dynamic>> adjust({',
        'Future<List<_PolicyVersion>> _policies(',
      );
      expect(adjustmentRoute, contains("const optional = {'allocations'}"));
      expect(adjustmentRoute, contains("_allocations(body['allocations'])"));
      expect(request, contains('static List<Map<String, String>> _allocations(Object? value)'));
      expect(adjust, contains("selected.rule.expiryMode == 'after_days'"));
      expect(adjust, contains('if (requiresAllocations && (allocations == null || allocations.isEmpty))'));
      expect(adjust, contains('if (allocations != null && !requiresAllocations)'));
      expect(adjust, contains('_sumAllocationAmounts(tx, allocations!)'));
      expect(adjust, contains('_absoluteNumeric(tx, amount)'));
      expect(adjust, contains('if (await _compareNumeric(tx, allocatedTotal, absoluteAmount) != 0)'));
      expect(adjust, contains('allocationPolicyId: amount.startsWith(\'-\') ? policy.id : null'));
      expect(adjust, contains('allocationPolicyVersion: amount.startsWith(\'-\') ? policy.version : null'));
      expect(adjust, contains('reductionLedgerId: id'));
      expect(adjust, contains('lotId: allocation[\'lot_id\']!'));
      expect(migration, contains('reduction_required'));
      expect(migration, contains('NEW.allocation_required'));
      expect(migration, contains('total_allocated<>-NEW.amount'));
      expect(migration, contains('IF allocated+NEW.amount>lot_amount THEN'));
      expect(migration, contains('leave balance lot is over-allocated'));
      final adjustmentCases = sourceSection(
        integration,
        'final beforeMissingAllocation = await expirySideEffects();',
        'final concurrentAllocations = await Future.wait([',
      );
      expect(adjustmentCases, contains('final missingAllocation = await call('));
      expect(adjustmentCases, contains('expect(missingAllocation.status, 409)'));
      expect(adjustmentCases, contains('expect(await expirySideEffects(), beforeMissingAllocation)'));
      expect(adjustmentCases, contains('await expectNoReceipt(8)'));
      expect(adjustmentCases, contains('final adjustmentWithAllocation = {'));
      expect(adjustmentCases, contains("'amount': '-1.00'"));
      expect(adjustmentCases, contains("'allocations': ["));
      expect(adjustmentCases, contains('expect(initialAllocation.single[1], \'1.000000\')'));
      expect(adjustmentCases, contains('overAllocation'));
    });

    test('opening and positive-adjustment lots fail closed at reset while owner decision is pending', () {
      final makeLot = sourceSection(
        migration,
        'CREATE FUNCTION hr.create_employee_leave_balance_lot()',
        'CREATE FUNCTION hr.guard_employee_leave_balance_lot_allocation()',
      );
      final carryoverSource = sourceSection(
        engine,
        'Future<bool> _hasNonAccrualCarryoverSource(',
        'Future<String> _sumLotAmounts(',
      );
      final reset = sourceSection(
        engine,
        'Future<void> _applyCarryoverReset(',
        'Future<Map<String, dynamic>?> _applyBalanceCap(',
      );
      expect(makeLot, contains('NEW.amount>0'));
      expect(makeLot, contains("'opening_balance','accrual','adjustment'"));
      expect(carryoverSource, contains("source.event_type<>'accrual'"));
      expect(carryoverSource, contains('l.effective_on<=CAST(@as_of AS date)'));
      expect(carryoverSource, contains('(l.expires_on IS NULL OR l.expires_on>CAST(@as_of AS date))'));
      expect(carryoverSource, contains('l.original_amount>COALESCE('));
      final unresolved = reset.indexOf('throw const LeaveBalanceUnresolved()');
      final eligibleAccruals = reset.indexOf('final accruedLots = await _eligibleLots(');
      final appendReduction = reset.indexOf('_appendAutomaticReduction(');
      expect(reset.indexOf('_hasNonAccrualCarryoverSource('), isNonNegative);
      expect(unresolved, greaterThan(reset.indexOf('_hasNonAccrualCarryoverSource(')));
      expect(eligibleAccruals, greaterThan(unresolved));
      expect(appendReduction, greaterThan(eligibleAccruals));
      expect(engine, contains('operations.apply('));
      expect(request, contains('on LeaveBalanceUnresolved'));
      expect(request, contains("{'error': 'leave_balance_unresolved'}"));
      expect(integration, contains('personalPositiveAdjustment'));
      expect(integration, contains('mixedSourceReset.status, 409'));
      expect(integration, contains("'error': 'leave_balance_unresolved'"));
      expect(integration, contains('beforeMixedSourceReset'));
      expect(integration, contains('afterMixedSourceReset'));
      expect(integration, contains('operation(28)'));

      // #342 comment 7440439669 leaves opening and positive-adjustment reset
      // eligibility awaiting owner choice. Do not encode either as carryable.
      expect(engine, contains('Until the owner chooses whether opening imports and positive adjustments'));
    });
  });
}
