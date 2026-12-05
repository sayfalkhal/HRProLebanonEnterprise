import 'dart:io';

import 'package:test/test.dart';

void main() {
  final request = File('lib/src/infrastructure/expense_claim_request.dart')
      .readAsStringSync();
  final workflow = File('lib/src/data/expense_claim_workflow.dart')
      .readAsStringSync();
  final routeStart = request.indexOf('static final _mineChoicesRoute');
  final routeEnd = request.indexOf('static final _route', routeStart);
  final route = request.substring(routeStart, routeEnd);
  final choicesStart = workflow.indexOf('Future<Map<String, dynamic>> selfChoices(');
  final choicesEnd = workflow.indexOf('Future<Map<String, dynamic>> currencies(', choicesStart);
  final choices = workflow.substring(choicesStart, choicesEnd);
  final capabilityStart = workflow.indexOf('Future<Map<String,bool>> _choiceCapabilities(');
  final capabilityEnd = workflow.indexOf('List<String> _uuidArray(', capabilityStart);
  final choiceCapabilities = workflow.substring(capabilityStart, capabilityEnd);

  group('F42 identity-bound expense choices source invariants (NOT RUN)', () {
    test('route is company-only, GET-only, and rejects query selectors', () {
      expect(route, contains(r"'^/v1/companies/($directoryUuid)/my-expense-claim-choices$'"));
      expect(route, isNot(contains('employee')));
      expect(route, isNot(contains('branch_id')));
      expect(request, contains("if (request.method != 'GET') return _methodNotAllowed(request)"));
      expect(request, contains("Unexpected self-service expense choice query"));
    });

    test('binding and branch are resolved in the data transaction', () {
      expect(choices, contains('final scope = await _lockIdentityScope(tx, company)'));
      expect(choices, contains("final employee = scope['employee_id'] as String"));
      expect(choices, contains("final branch = scope['branch_id'] as String?"));
      expect(workflow, contains('FROM hr.lock_employee_identity_scope(CAST(@company AS uuid))'));
      expect(choices, contains("_choiceCapabilities(tx, company, branch)"));
      expect(choices, contains("capabilities['can_read_choices'] != true"));
      expect(choiceCapabilities, contains("'expense.claim.submit'"));
      expect(choiceCapabilities, contains("'employee.read_sensitive'"));
      expect(choiceCapabilities, contains('hr.can_access_branch'));
      expect(choiceCapabilities, contains("hr.can_access(CAST(@company AS uuid),'expense.claim.submit')"));
      expect(choiceCapabilities, contains("hr.can_access(CAST(@company AS uuid),'employee.read_sensitive')"));
    });

    test('only active choices at the derived exact scope are returned', () {
      expect(choices, contains('branch_id IS NOT DISTINCT FROM CAST(@branch AS uuid) AND active'));
      expect(choices, contains("'categories': [for (final row in categoryRows)"));
      expect(choices, contains("'currencies': [for (final row in currencyRows) row[0]]"));
      expect(choices, isNot(contains("'branch_id':")));
      expect(choices, isNot(contains("'employee_id':")));
    });

    test('manager configuration routes remain available', () {
      expect(request, contains('expense-claim-categories|expense-claim-currencies'));
    });
  });
}
