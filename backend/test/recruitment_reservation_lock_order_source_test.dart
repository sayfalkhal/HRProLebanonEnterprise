import 'dart:io';

import 'package:test/test.dart';

String _section(String source, String start, String end) {
  final first = source.indexOf(start);
  expect(first, isNonNegative, reason: 'missing source start: $start');
  final last = source.indexOf(end, first + start.length);
  expect(last, greaterThan(first), reason: 'missing source boundary: $end');
  return source.substring(first, last);
}

void _expectBefore(String source, String before, String after) {
  final first = source.indexOf(before);
  final last = source.indexOf(after, first + before.length);
  expect(first, isNonNegative, reason: 'missing source token: $before');
  expect(last, greaterThan(first), reason: '$after must follow $before');
}

void main() {
  final offers = File('lib/src/data/recruitment_offers.dart').readAsStringSync();
  final requests =
      File('lib/src/data/recruitment_requests.dart').readAsStringSync();
  final actualStart = _section(
    offers,
    'Future<Map<String, dynamic>> confirmActualStart({',
    'Future<List<String>?> _requestBranches(',
  );
  final closeOrCancel = _section(
    requests,
    'Future<Map<String, dynamic>> closeOrCancel({',
    'Future<Map<String, dynamic>> approvalPolicy({',
  );

  test('actual start and cancellation serialize on the request row first', () {
    expect(
      actualStart,
      contains('SELECT id\n          FROM hr.recruitment_request\n          WHERE company_id=CAST(@company AS uuid)\n            AND id=CAST(@request AS uuid)\n          FOR UPDATE'),
    );
    _expectBefore(
      actualStart,
      'final requestLock = await tx.execute(',
      'final rows = await tx.execute(',
    );
    _expectBefore(
      actualStart,
      'final requestLock = await tx.execute(',
      'FOR UPDATE OF o,h',
    );
    _expectBefore(
      closeOrCancel,
      'final before = await _lockedRequest(tx, company, request);',
      'UPDATE hr.recruitment_request SET status=@status',
    );
    _expectBefore(
      closeOrCancel,
      'final before = await _lockedRequest(tx, company, request);',
      'UPDATE hr.recruitment_budget_allocation_range a',
    );
  });

  test('actual start retains the exact reservation and seat identity', () {
    expect(actualStart, contains('o.reservation_id::text,o.seat_ordinal'));
    expect(actualStart, contains('INSERT INTO hr.recruitment_headcount_reservation_seat('));
    expect(actualStart, contains("result['reservation_id']"));
    expect(actualStart, contains("result['seat_ordinal']"));
    expect(closeOrCancel, contains('hr.recruitment_occupied_seat_count('));
  });
}
