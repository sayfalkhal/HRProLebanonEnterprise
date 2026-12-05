import 'dart:io';

import 'package:test/test.dart';

String _between(String source, String start, String end) {
  final startAt = source.indexOf(start);
  expect(startAt, isNonNegative, reason: 'missing source section: $start');
  final endAt = source.indexOf(end, startAt + start.length);
  expect(endAt, greaterThan(startAt), reason: 'missing source boundary: $end');
  return source.substring(startAt, endAt);
}

void main() {
  final request = File('lib/src/infrastructure/expense_claim_request.dart')
      .readAsStringSync();
  final claims = File('lib/src/data/expense_claims.dart').readAsStringSync();
  final workflow = File('lib/src/data/expense_claim_workflow.dart')
      .readAsStringSync();
  final handler = _between(
    request,
    'Future<bool> handle(HttpRequest request) async {',
    'Future<bool> _handleMine(',
  );
  final mine = _between(
    request,
    'Future<bool> _handleMine(',
    'Future<bool> _handleConfiguration(',
  );

  group('F42 self-service negative-boundary source invariants (NOT RUN)', () {
    test('authentication rejects missing actors before self-service dispatch', () {
      final tokenAt = handler.indexOf('final token = bearerToken(request)');
      final actorAt = handler.indexOf(
        'final actor = token == null ? null : await store.sessionUser(token);',
      );
      final deniedAt = handler.indexOf(
        "jsonReply(request.response, 401, {'error': 'unauthorized'});",
      );
      final mineDispatchAt = handler.indexOf('if (mineRouteMatch != null)');

      expect(tokenAt, isNonNegative);
      expect(actorAt, greaterThan(tokenAt));
      expect(deniedAt, greaterThan(actorAt));
      expect(mineDispatchAt, greaterThan(deniedAt));
      expect(handler, contains('if (actor == null)'));
      expect(handler, contains('return true;'));
    });

    test('client identity and query selectors are rejected or absent', () {
      final route = _between(
        request,
        'static final _mineRoute',
        'static final _route',
      );
      expect(route, isNot(contains('employee')));
      expect(route, isNot(contains('branch_id')));
      expect(
        mine,
        contains('request.uri.queryParameters.isNotEmpty'),
      );
      expect(
        mine,
        contains("FormatException('Unexpected self-service expense claim query')"),
      );
      expect(
        mine.indexOf('request.uri.queryParameters.isNotEmpty'),
        lessThan(mine.indexOf('claims.identitySubject(actor: actor, company: company)')),
      );
      expect(
        mine,
        contains('claims.identitySubject(actor: actor, company: company)'),
      );
    });

    test('unbound, mismatched, and archived subjects fail closed', () {
      final identity = _between(
        claims,
        'Future<String> _identitySubject(Session tx, String company)',
        'Future<void> _requireIdentitySubject(',
      );
      final claimsBinding = _between(
        claims,
        'Future<void> _requireIdentitySubject(',
        'Future<List<String>?> _resolveSelfScope(',
      );
      final claimsScope = _between(
        claims,
        'Future<List<String>?> _resolveSelfScope(',
        'Map<String, dynamic> _claimHeader(',
      );
      final workflowBinding = _between(
        workflow,
        'Future<void> _requireIdentitySubject(',
        'Future<List<String>?> _resolveSelfScope(',
      );
      final workflowScope = _between(
        workflow,
        'Future<List<String>?> _resolveSelfScope(',
        'Future<void> _requireConfig(',
      );

      expect(identity, contains('subject == null'));
      expect(identity, contains('throw const OperationDenied()'));
      expect(claimsBinding, contains('!= employee'));
      expect(claimsBinding, contains('throw const OperationDenied()'));
      expect(workflowBinding, contains('!= employee'));
      expect(workflowBinding, contains('throw const OperationDenied()'));
      for (final scope in [claimsScope, workflowScope]) {
        expect(scope, contains('await _requireIdentitySubject(tx, company, employee)'));
        expect(scope, contains('archived_at IS NULL'));
        expect(scope, contains('if (rows.isEmpty) throw const OperationDenied()'));
      }
    });

    test('self create, transitions, revisions, corrections, and withdrawal keep body and version contracts', () {
      final create = _between(
        mine,
        "if (claim == null && action == null && request.method == 'POST')",
        "if (claim != null && action == null && request.method == 'GET')",
      );
      final submit = _between(
        mine,
        "if (action == 'submit' || action == 'resubmit')",
        "if (action == 'withdraw')",
      );
      final withdraw = _between(
        mine,
        "if (action == 'withdraw')",
        "if (action == 'revisions')",
      );
      final revise = _between(
        mine,
        "if (action == 'revisions')",
        "if (action == 'corrections')",
      );
      final correct = _between(
        mine,
        "if (action == 'corrections')",
        "jsonReply(request.response, 404, {'error': 'not_found'});",
      );

      expect(create, contains('final input = await _revisionInput(request)'));
      expect(create, contains('employeeVersion: expectedVersion(request)'));
      expect(create, contains('operation: operationId(request)'));
      expect(create, contains('selfService: true'));
      expect(submit, contains('await _emptyObject(request)'));
      expect(submit, contains('version: expectedVersion(request)'));
      expect(submit, contains('operation: operationId(request)'));
      expect(submit, contains('selfService: true'));
      expect(withdraw, contains('if (request.contentLength != 0)'));
      expect(withdraw, contains('expectedClaimVersion: expectedVersion(request)'));
      expect(withdraw, contains('operation: operationId(request)'));
      expect(withdraw, contains('selfService: true'));
      for (final action in [revise, correct]) {
        expect(action, contains('final input = await _revisionInput(request)'));
        expect(action, contains('expectedVersion(request)'));
        expect(action, contains('operationId(request)'));
        expect(action, contains('selfService: true'));
      }
    });

    test('manager employee-scoped route and dispatch remain available', () {
      expect(
        request,
        contains(r"'^/v1/companies/($directoryUuid)/employees/($directoryUuid)'"),
      );
      expect(handler, contains('if (routeMatch == null'));
      expect(handler, contains('if (employee == null)'));
      expect(handler, contains('employee: employee'));
      expect(handler, contains('if (mineRouteMatch != null)'));
      expect(handler, contains("if (routeMatch == null && configRouteMatch == null"));
    });
  });
}
