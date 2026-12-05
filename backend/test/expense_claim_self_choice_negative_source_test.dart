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
  final choiceCapabilities = _between(
    workflow,
    'Future<Map<String,bool>> _choiceCapabilities(',
    'List<String> _uuidArray(',
  );

  group('F42 self-choice negative-boundary source invariants (NOT RUN)', () {
    test('missing and archived identity subjects fail closed', () {
      expect(choices, contains('final employee = subjectRows.single[0] as String?'));
      expect(choices, contains('if (employee == null) throw const OperationDenied()'));
      expect(choices, contains('AND archived_at IS NULL'));
      expect(choices, contains('if (employeeRows.isEmpty) throw const OperationDenied()'));
      expect(choices, contains("'company': company, 'employee': employee"));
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
