import 'dart:io';

import 'package:test/test.dart';

String _compact(String source) => source
    .toLowerCase()
    .replaceAll(RegExp(r'\s+'), '');

String _section(String source, String start, String end) {
  final startAt = source.indexOf(start);
  if (startAt < 0) throw StateError('Missing source start: $start');
  final endAt = source.indexOf(end, startAt + start.length);
  if (endAt < 0) throw StateError('Missing source end: $end');
  return source.substring(startAt, endAt);
}

void main() {
  final helper = File('lib/src/application/leave_lot_allocation.dart')
      .readAsStringSync();
  final engine = File('lib/src/data/employee_leave_balance_engine.dart')
      .readAsStringSync();
  final precise = _compact(helper);

  // OWNER-CONFIRMED / RUNTIME UNVERIFIED
  group('T049 leave lot allocation integrity source contract (NOT RUN)', () {
    test('allocation arithmetic preserves six decimal places without doubles', () {
      expect(helper, contains('BigInt _parseUnits(String value, String field)'));
      expect(helper, contains('static const int _scale = 1000000'));
      expect(helper, contains(r"RegExp(r'^[0-9]+(?:\.[0-9]{1,6})?$')"));
      expect(precise, isNot(contains('double')));
      expect(precise, isNot(contains('num')));
      expect(precise, contains('biginteger'));
      expect(precise, contains("replacefirst(regexp(r'0+$'),'')"));
    });

    test('helper exposes immutable allocation input and output contracts', () {
      expect(helper, contains('final class LeaveLotBalance'));
      expect(helper, contains('final class LeaveLotAllocationEntry'));
      expect(helper, contains('final class LeaveLotAllocation'));
      expect(helper, contains('required Iterable<LeaveLotBalance> lots'));
      expect(helper, contains('required String amount'));
      expect(helper, contains('required String asOf'));
      expect(helper, contains('bool accrualOnly = false'));
      expect(helper, contains('final String lotId'));
      expect(helper, contains('final String available'));
      expect(helper, contains('final String unit'));
      expect(helper, contains('final String effectiveOn'));
      expect(helper, contains('final String? expiresOn'));
      expect(helper, contains('final String sourceEventType'));
      expect(precise, contains('list.unmodifiable'));
      expect(precise, contains('lotid'));
      expect(precise, contains('amount'));
    });

    test('eligible lots use inclusive start and exclusive expiry, then FIFO tie order', () {
      expect(precise, contains('effectiveon.compareto(asofdate)<=0'));
      expect(precise, contains('expireson==null||expireson.compareto(asofdate)>0'));
      expect(precise, contains('sort('));
      expect(precise, contains('effectiveon.compareto'));
      expect(precise, contains('lotid.compareto'));
      expect(precise, contains('sourceeventtype'));
      expect(precise, contains('accrualonly'));
    });

    test('allocation distributes exact amounts in stable oldest first order', () {
      expect(precise, contains('for(final lotinvalidatedlots)'));
      expect(precise, contains('remaining<lot.available?remaining:lot.available'));
      expect(precise, contains('remaining-=take'));
      expect(precise, contains('lotid:lot.lotid'));
      expect(precise, contains('amount:'));
      expect(precise, contains('if(remaining>bigint.zero)'));
      expect(precise, contains("requested amount exceeds eligible lot balance"));
      expect(precise, contains('list<leavelotallocationentry>.unmodifiable(result)'));
    });

    test('invalid input, duplicate lot ids, and unit mismatch fail closed', () {
      expect(precise, contains('requested==bigint.zero'));
      expect(precise, contains('seenids.add(lot.lotid)'));
      expect(precise, contains('lot ids must be non-empty and unique'));
      expect(precise, contains('unit!=lot.unit'));
      expect(precise, contains('lot units are inconsistent'));
      expect(precise, contains('lot source event type is invalid'));
      expect(precise, contains('!_amountpattern.hasmatch(value)'));
      expect(precise, contains('must be a plain decimal with at most 6 places'));
    });

    test('T047 engine keeps its existing SQL numeric FIFO contract', () {
      final eligible = _section(
        engine,
        'Future<List<Map<String, String>>> _eligibleLots(',
        'Future<List<Map<String, Object?>>> _allocationDetails(',
      );
      final oldest = _section(
        engine,
        'Future<List<Map<String, String>>> _oldestAllocations(',
        'Future<String> _sumAllocationAmounts(',
      );
      expect(eligible, contains('l.effective_on<=CAST(@date AS date)'));
      expect(eligible, contains('(l.expires_on IS NULL OR l.expires_on>CAST(@date AS date))'));
      expect(eligible, contains('r.effective_on<=CAST(@date AS date)'));
      expect(eligible, contains('ORDER BY l.effective_on,l.id'));
      expect(oldest, contains('LEAST(CAST(@remaining AS numeric),CAST(@available AS numeric))'));
      expect(oldest, contains('if (await _compareNumeric(tx, remaining, \'0\') > 0)'));
      expect(oldest, contains('throw const OperationConflict()'));
      expect(engine, contains('ORDER BY l.effective_on,l.id'));
      expect(engine, isNot(contains('LeaveLotAllocation.allocate')));
    });
  });
}
