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
  final route = File('lib/src/infrastructure/recruitment_request.dart')
      .readAsStringSync();
  final approveRequest = _section(
    requests,
    'Future<Map<String, dynamic>> decide({',
    'Future<Map<String, dynamic>> closeOrCancel({',
  );
  final capacityCheck = _section(
    requests,
    'Future<void> _checkReservationCapacity(',
    'List<Map<String, dynamic>> _allocationRanges(',
  );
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
  final lockedRequest = _section(
    requests,
    'Future<Map<String, dynamic>?> _lockedRequest(',
    'Future<void> _requireStaffingPlanLine(',
  );
  final cancelReleasePath = _section(
    closeOrCancel,
    "if (action == 'cancel') {",
    "await _event(\n          tx,\n          company: company,\n          request: request,\n          version: version + 1,\n          type: eventType",
  );
  final seatLedgerMigration =
      File('../db/migrations/153_recruitment_offers_actual_start.sql')
          .readAsStringSync();
  final actualStartSeatGuard = _section(
    seatLedgerMigration,
    'CREATE FUNCTION hr.guard_recruitment_headcount_reservation_seat()',
    'REVOKE ALL ON FUNCTION hr.guard_recruitment_headcount_reservation_seat()',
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
    expect(lockedRequest, contains('FROM hr.recruitment_request'));
    expect(lockedRequest, contains('FOR UPDATE'));
    expect(
      lockedRequest,
      contains('WHERE company_id=CAST(@company AS uuid) AND id=CAST(@request AS uuid)'),
    );
    _expectBefore(
      closeOrCancel,
      'final before = await _lockedRequest(tx, company, request);',
      'UPDATE hr.recruitment_budget_allocation_range a',
    );
  });

  test('cancel allocation release and audit order stays inside the cancel branch', () {
    expect(cancelReleasePath, contains('hr.recruitment_occupied_seat_count('));
    _expectBefore(
      cancelReleasePath,
      'UPDATE hr.recruitment_budget_allocation_range a',
      'UPDATE hr.recruitment_headcount_reservation r',
    );
    _expectBefore(
      cancelReleasePath,
      'UPDATE hr.recruitment_headcount_reservation r',
      "type: 'headcount_reservation_released'",
    );
    _expectBefore(
      closeOrCancel,
      "type: 'headcount_reservation_released'",
      'type: eventType',
    );
    expect(actualStartSeatGuard, contains('offer_employee IS DISTINCT FROM NEW.employee_id'));
  });

  test('actual start retains the exact reservation and seat identity', () {
    expect(actualStart, contains('o.reservation_id::text,o.seat_ordinal'));
    expect(actualStart, contains('INSERT INTO hr.recruitment_headcount_reservation_seat('));
    expect(actualStart, contains("result['reservation_id']"));
    expect(actualStart, contains("result['seat_ordinal']"));
    expect(closeOrCancel, contains('hr.recruitment_occupied_seat_count('));
  });

  test('approval serializes request and plan capacity before reservation insert', () {
    _expectBefore(
      approveRequest,
      'final before = await _lockedRequest(tx, company, request);',
      'await _checkReservationCapacity(',
    );
    _expectBefore(
      approveRequest,
      'await _checkReservationCapacity(',
      'UPDATE hr.recruitment_request SET status=@status',
    );
    _expectBefore(
      approveRequest,
      'UPDATE hr.recruitment_request SET status=@status',
      'await _createReservation(',
    );
    expect(
      capacityCheck,
      contains('hr.lock_recruitment_staffing_plan_line('),
    );
    _expectBefore(
      capacityCheck,
      'hr.lock_recruitment_staffing_plan_line(',
      'FROM hr.recruitment_headcount_reservation',
    );
  });

  test('route class ends once and does not retain a duplicate helper tail', () {
    expect(route.trimRight().endsWith('}'), isTrue);
    expect(RegExp(r'^\)\.hasMatch\(value\)', multiLine: true).hasMatch(route), isFalse);
    expect(
      RegExp(r'^  String\? _currency\(', multiLine: true)
          .allMatches(route)
          .length,
      1,
    );
    expect(
      RegExp(r'^  Future<Map<String, dynamic>> _body\(', multiLine: true)
          .allMatches(route)
          .length,
      1,
    );
  });

  test('request route scopes mutations and rejects unrecognized decision values', () {
    final handler = _section(
      route,
      'Future<bool> handle(HttpRequest request) async {',
      'Map<String, dynamic> _createFields(',
    );
    final decisionFields = _section(
      route,
      'Map<String, dynamic> _decisionFields(',
      'Map<String, dynamic> _reasonFields(',
    );
    expect(handler, contains('await store.sessionUser(token)'));
    expect(handler, contains('requests.decide('));
    expect(handler, contains('company: company'));
    expect(handler, contains('expectedVersion(request)'));
    expect(handler, contains('operationId(request)'));
    expect(decisionFields, contains("!{'approve','reject'}.contains(decision)"));
    expect(decisionFields, contains("_onlyKeys(body, keys)"));
  });
}
