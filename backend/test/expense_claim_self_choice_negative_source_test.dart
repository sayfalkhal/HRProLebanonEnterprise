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
  final workflow = File('lib/src/data/expense_claim_workflow.dart')
      .readAsStringSync();
  final identityLock = File(
    '../db/migrations/134_employee_identity_scope_lock.sql',
  ).readAsStringSync();
  final handler = _between(
    request,
    'Future<bool> handle(HttpRequest request) async {',
    'Future<bool> _handleMine(',
  );
  final choicesDispatch = _between(
    handler,
    'if (mineChoicesRouteMatch != null) {',
    'if (mineRouteMatch != null)',
  );
  final choices = _between(
    workflow,
    'Future<Map<String, dynamic>> selfChoices({',
    'Future<Map<String, dynamic>> currencies(',
  );
  final identityScopeLock = _between(
    identityLock,
    'CREATE FUNCTION hr.lock_employee_identity_scope',
    '\n\$\$;',
  );
  final identityLockConsumer = _between(
    workflow,
    'Future<Map<String, dynamic>> selfChoices({',
    'Future<Map<String, dynamic>> currencies(',
  );
  final identityLockDecoder = _between(
    workflow,
    'Future<Map<String,dynamic>> _lockIdentityScope(',
    'Future<List<String>?> _resolveSelfScope(',
  );
  final choiceCapabilities = _between(
    workflow,
    'Future<Map<String,bool>> _choiceCapabilities(',
    'List<String> _uuidArray(',
  );

  group('F42 self-choice negative-boundary source invariants (NOT RUN)', () {
    test('missing identity binding fails closed before choice reads', () {
      expect(identityScopeLock, contains("b.status='active'"));
      expect(identityLockDecoder, contains('if(rows.isEmpty'));
      expect(identityLockDecoder, contains('throw const OperationDenied()'));
      expect(identityLockConsumer, contains('final scope = await _lockIdentityScope(tx, company)'));
    });

    test('disabled, revoked, or replaced identity bindings fail closed', () {
      expect(identityScopeLock, contains("b.status='active'"));
      expect(identityScopeLock, contains('b.company_id=p_company AND b.user_id=v_actor'));
      expect(identityScopeLock, contains("u.disabled_at IS NOT NULL THEN RETURN"));
      expect(identityScopeLock, contains('b.employee_id=v_employee'));
      expect(identityScopeLock, contains('b.user_id=v_actor AND b.status=\'active\''));
      expect(identityScopeLock, contains('FOR SHARE;'));
      expect(identityLockDecoder, contains('expectedEmployee!=null && rows.single[0]!=expectedEmployee'));
      expect(identityLockDecoder, contains('throw const OperationDenied()'));
    });

    test('inactive and terminated employee bindings fail closed', () {
      expect(identityScopeLock, contains("e.status='active' AND e.archived_at IS NULL"));
      expect(identityScopeLock, contains('FOR UPDATE;'));
      expect(identityScopeLock, contains('IF NOT FOUND THEN RETURN; END IF;'));
    });

    test('same-transaction identity locks precede authorization and choice reads', () {
      expect(identityLockConsumer, contains('pool.runTx((tx) async {'));
      final lockAt = identityLockConsumer.indexOf(
        'final scope = await _lockIdentityScope(tx, company)',
      );
      final authorizationAt = identityLockConsumer.indexOf(
        '_choiceCapabilities(tx, company, branch)',
      );
      final categoryReadAt = identityLockConsumer.indexOf(
        'FROM hr.expense_claim_category',
      );
      final currencyReadAt = identityLockConsumer.indexOf(
        'FROM hr.expense_claim_currency',
      );
      expect(lockAt, isNonNegative);
      expect(authorizationAt, greaterThan(lockAt));
      expect(categoryReadAt, greaterThan(authorizationAt));
      expect(currencyReadAt, greaterThan(categoryReadAt));
      expect(identityScopeLock, contains('FOR UPDATE;'));
      expect(identityScopeLock, contains('FOR SHARE;'));
    });

    test('inactive and other-branch choices stay excluded', () {
      expect(
        identityLockConsumer,
        contains('final branch = scope[\'branch_id\'] as String?'),
      );
      expect(
        identityLockConsumer,
        contains('branch_id IS NOT DISTINCT FROM CAST(@branch AS uuid) AND active'),
      );
      expect(identityLockConsumer, isNot(contains("body['branch_id']")));
      expect(identityLockConsumer, isNot(contains('request.uri.queryParameters')));
    });

    test('route rejects client selectors and non-GET queries before data access', () {
      final route = _between(
        request,
        'static final _mineChoicesRoute',
        'static final _route',
      );
      expect(
        route,
        contains(r"'^/v1/companies/($directoryUuid)/my-expense-claim-choices$'"),
      );
      expect(route, isNot(contains('employee')));
      expect(route, isNot(contains('branch_id')));

      final methodGate = choicesDispatch.indexOf(
        "if (request.method != 'GET') return _methodNotAllowed(request)",
      );
      final queryGate = choicesDispatch.indexOf(
        'request.uri.queryParameters.isNotEmpty',
      );
      final serviceCall = choicesDispatch.indexOf('workflow.selfChoices(');
      expect(methodGate, isNonNegative);
      expect(queryGate, greaterThan(methodGate));
      expect(serviceCall, greaterThan(queryGate));
      expect(
        choicesDispatch,
        contains("FormatException('Unexpected self-service expense choice query')"),
      );
    });

    test('choice permission denial uses both required privileges at exact scope', () {
      expect(choices, contains('_choiceCapabilities(tx, company, branch)'));
      expect(
        choices,
        contains("if (capabilities['can_read_choices'] != true) throw const OperationDenied()"),
      );
      expect(
        choiceCapabilities,
        contains("hr.can_access(CAST(@company AS uuid),'expense.claim.submit')"),
      );
      expect(
        choiceCapabilities,
        contains("hr.can_access(CAST(@company AS uuid),'employee.read_sensitive')"),
      );
      expect(
        choiceCapabilities,
        contains("hr.can_access_branch(CAST(@company AS uuid),CAST(@branch AS uuid),'expense.claim.submit')"),
      );
      expect(
        choiceCapabilities,
        contains("hr.can_access_branch(CAST(@company AS uuid),CAST(@branch AS uuid),'employee.read_sensitive')"),
      );
    });

    test('self-choice response omits employee and branch identifiers', () {
      final response = choices.substring(choices.indexOf('return {'));
      expect(response, contains("'categories':"));
      expect(response, contains("'currencies':"));
      expect(response, contains("'capabilities': {'can_read_choices': true}"));
      expect(response, isNot(contains("'employee_id':")));
      expect(response, isNot(contains("'branch_id':")));
    });

    test('manager configuration route remains routed separately', () {
      expect(
        request,
        contains('expense-claim-categories|expense-claim-currencies'),
      );
      expect(handler, contains('if (mineChoicesRouteMatch != null)'));
      expect(handler, contains('if (configRouteMatch != null)'));
      expect(handler, contains('_handleConfiguration(request, actor, company, configRouteMatch)'));
    });
  });
}
