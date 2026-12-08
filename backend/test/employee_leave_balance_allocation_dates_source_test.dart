import 'dart:io';

import 'package:test/test.dart';

String section(String source, String start, String end) {
  final startAt = source.indexOf(start);
  if (startAt < 0) throw StateError('Missing source start: $start');
  final endAt = source.indexOf(end, startAt + start.length);
  if (endAt < 0) throw StateError('Missing source end: $end');
  return source.substring(startAt, endAt);
}

void main() {
  final engine = File('lib/src/data/employee_leave_balance_engine.dart')
      .readAsStringSync();

  group('F28 immutable allocation date response source coverage (NOT RUN)', () {
    test('expiry response returns immutable source lot dates with each allocation', () {
      final expiry = section(
        engine,
        'Future<void> _expireLotsAt(',
        'Future<void> _applyCarryoverReset(',
      );
      expect(expiry, contains('l.effective_on::text,l.expires_on::text'));
      expect(expiry, contains('l.expires_on=CAST(@date AS date)'));
      expect(expiry, contains('GROUP BY l.id,s.policy_id'));
      expect(expiry, contains('ORDER BY l.effective_on,l.id'));
      expect(expiry, contains("'lot_id': lot[0]"));
      expect(expiry, contains("'amount': remaining"));
      expect(expiry, contains("'effective_on': lot[9]"));
      expect(expiry, contains("'expires_on': lot[10]"));
      expect(expiry, isNot(contains("'expires_on': null")));
    });

    test('carryover reset and cap preserve exact allocation while adding same-lot dates', () {
      final automatic = section(
        engine,
        'Future<Map<String, dynamic>?> _appendAutomaticReduction(',
        'Future<List<Map<String, String>>> _eligibleLots(',
      );
      expect(automatic, contains('final allocations = await _oldestAllocations(tx, lots, reduction)'));
      expect(automatic, contains('final allocationDetails = await _allocationDetails('));
      expect(automatic, contains('company: company'));
      expect(automatic, contains('employee: employee'));
      expect(automatic, contains('leaveType: leaveType'));
      expect(automatic, contains('allocations: allocations'));
      expect(automatic, contains("'allocations': allocationDetails"));
      expect(automatic, contains("'event_type': eventType"));
      expect(automatic, contains("'amount': await _negativeNumeric(tx, reduction)"));
      expect(automatic, contains("'balance': await _balanceAt("));

      final oldest = section(
        engine,
        'Future<List<Map<String, String>>> _oldestAllocations(',
        'Future<String> _sumAllocationAmounts(',
      );
      expect(oldest, contains('for (final lot in lots)'));
      expect(oldest, contains('LEAST(CAST(@remaining AS numeric),CAST(@available AS numeric))'));
      final eligible = section(
        engine,
        'Future<List<Map<String, String>>> _eligibleLots(',
        'Future<bool> _hasNonAccrualCarryoverSource(',
      );
      expect(eligible, contains('ORDER BY l.effective_on,l.id'));

      final reset = section(
        engine,
        'Future<void> _applyCarryoverReset(',
        'Future<Map<String, dynamic>?> _applyBalanceCap(',
      );
      final cap = section(
        engine,
        'Future<Map<String, dynamic>?> _applyBalanceCap(',
        'Future<Map<String, dynamic>?> _appendAutomaticReduction(',
      );
      expect(reset, contains("eventType: 'carryover_expiry'"));
      expect(reset, contains('lots: accruedLots'));
      expect(cap, contains("eventType: 'cap'"));
      expect(cap, contains('lots: lots'));
    });

    test('date lookup is by exact immutable lot identity and scope', () {
      final lookup = section(
        engine,
        'Future<List<Map<String, Object?>>> _allocationDetails(',
        'Future<bool> _hasNonAccrualCarryoverSource(',
      );
      expect(lookup, contains('SELECT effective_on::text,expires_on::text'));
      expect(lookup, contains('FROM hr.employee_leave_balance_lot'));
      expect(lookup, contains('company_id=CAST(@company AS uuid)'));
      expect(lookup, contains('employee_id=CAST(@employee AS uuid)'));
      expect(lookup, contains('leave_type=@leave_type'));
      expect(lookup, contains('id=CAST(@lot AS uuid)'));
      expect(lookup, contains("'lot_id': allocation['lot_id']"));
      expect(lookup, contains("'amount': allocation['amount']"));
      expect(lookup, contains("'effective_on': rows.single[0]"));
      expect(lookup, contains("'expires_on': rows.single[1]"));
      expect(lookup, contains('if (rows.length != 1) throw const LeaveBalanceUnresolved()'));
      expect(lookup, contains('for (final allocation in allocations)'));
      expect(lookup, contains('details.add({'));
    });

    test('permanent lots preserve nullable expiry and existing adjustment output', () {
      final lookup = section(
        engine,
        'Future<List<Map<String, Object?>>> _allocationDetails(',
        'Future<bool> _hasNonAccrualCarryoverSource(',
      );
      expect(lookup, contains('expires_on::text'));
      expect(lookup, isNot(contains('COALESCE(expires_on')));

      final adjust = section(
        engine,
        'Future<Map<String, dynamic>> adjust({',
        'Future<List<_PolicyVersion>> _policies(',
      );
      expect(adjust, contains('for (final allocation in ledgerAllocations)'));
      expect(adjust, contains('await _insertAllocation('));
      expect(adjust, contains("'entry': {"));
      expect(adjust, contains("'event_type': 'adjustment'"));
      expect(adjust, isNot(contains("'allocations':")));
      expect(adjust, contains("'balance': balance"));
      expect(adjust, contains("'ledger_version': version + 1"));
    });

    test('allocation enrichment does not alter endpoints, migrations, or allocation policy', () {
      final accrual = section(
        engine,
        'Future<Map<String, dynamic>> accrue({',
        'Future<Map<String, dynamic>> prepareOpening({',
      );
      expect(accrual, contains('scopeEmployee: employee'));
      expect(accrual, contains("scopePermissions: const ['employee.manage', 'employee.read_sensitive']"));
      expect(accrual, contains("'entries': entries"));
      expect(engine, contains('Future<List<Map<String, String>>> _oldestAllocations('));
      expect(engine, contains('ORDER BY l.effective_on,l.id'));
      expect(engine, isNot(contains('CREATE TABLE hr.employee_leave_balance_lot')));
      expect(engine, isNot(contains("'allocation_dates'")));
    });
  });
}
