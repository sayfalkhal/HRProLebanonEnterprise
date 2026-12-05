import 'dart:io';

import 'package:test/test.dart';

String _section(String source, String start, String end) {
  final startAt = source.indexOf(start);
  expect(startAt, isNonNegative, reason: 'missing source start: $start');
  final endAt = source.indexOf(end, startAt + start.length);
  expect(endAt, greaterThan(startAt), reason: 'missing source end: $end');
  return source.substring(startAt, endAt);
}

void main() {
  final request = File('lib/src/infrastructure/expense_claim_request.dart')
      .readAsStringSync();
  final handle = _section(
    request,
    'Future<bool> handle(HttpRequest request) async {',
    'Future<bool> _handleMine(',
  );
  final mine = _section(
    request,
    'Future<bool> _handleMine(',
    'Future<bool> _handleConfiguration(',
  );

  group('F42 self-service dispatch boundary source invariants (NOT RUN)', () {
    test('missing or invalid session actor returns 401 before self dispatch', () {
      final token = handle.indexOf('final token = bearerToken(request)');
      final actor = handle.indexOf(
        'final actor = token == null ? null : await store.sessionUser(token);',
      );
      final unauthorized = handle.indexOf(
        "jsonReply(request.response, 401, {'error': 'unauthorized'});",
      );
      final selfDispatch = handle.indexOf('if (mineRouteMatch != null)');

      expect(token, isNonNegative);
      expect(actor, greaterThan(token));
      expect(handle, contains('if (actor == null)'));
      expect(unauthorized, greaterThan(actor));
      expect(
        handle.indexOf('return true;', unauthorized),
        lessThan(selfDispatch),
      );
      expect(selfDispatch, isNonNegative);
      expect(handle, isNot(contains('claims.identitySubject(')));
    });

    test('self-route query selectors are rejected before identity resolution', () {
      final queryGate = mine.indexOf(
        'if (request.uri.queryParameters.isNotEmpty)',
      );
      final identityResolution = mine.indexOf(
        'claims.identitySubject(actor: actor, company: company)',
      );

      expect(queryGate, isNonNegative);
      expect(
        mine,
        contains("FormatException('Unexpected self-service expense claim query')"),
      );
      expect(identityResolution, greaterThan(queryGate));
      expect(mine, contains('final employee = await claims.identitySubject('));
    });
  });
}
