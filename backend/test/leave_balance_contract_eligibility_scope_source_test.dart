import 'dart:io';

import 'package:test/test.dart';

void main() {
  final engine = File('lib/src/data/employee_leave_balance_engine.dart')
      .readAsStringSync();
  final leaveRequest = File('lib/src/infrastructure/employee_leave_request.dart')
      .readAsStringSync();

  group('F28 contract eligibility source contract (NOT RUN)', () {
    test('new policy API writes require an explicit balance decision', () {
      final start = leaveRequest.indexOf("if (request.method == 'POST') {");
      final end = leaveRequest.indexOf("jsonReply(request.response, 201", start);
      expect(start, isNonNegative);
      expect(end, greaterThan(start));
      final create = leaveRequest.substring(start, end);
      expect(create, contains('LeaveBalanceRule.consumesBalance(configuration) == null'));
      expect(create, contains('LeaveBalanceRule.parse(configuration)'));
    });

    test('resolves only this employee contract history as of the accrual date', () {
      final start = engine.indexOf('Future<Map<String, bool?>> _contractEligibilityAsOf(');
      final end = engine.indexOf('Future<_HistoryContext> _readHistory(', start);
      expect(start, isNonNegative);
      expect(end, greaterThan(start));
      final resolver = engine.substring(start, end);

      expect(resolver, contains('WHERE c.company_id=CAST(@company AS uuid)'));
      expect(resolver, contains('AND c.employee_id=CAST(@employee AS uuid)'));
      expect(resolver, contains('AND c.id=ANY(CAST(@contracts AS uuid[]))'));
      expect(resolver, contains('e.company_id=c.company_id AND e.employee_id=c.employee_id'));
      expect(resolver, contains('e.contract_id=c.id AND e.effective_on<=CAST(@date AS date)'));
      expect(resolver, contains('ORDER BY e.effective_on DESC,e.event_version DESC'));
      expect(resolver, contains("'eligible' => true"));
      expect(resolver, contains("'ineligible' => false"));
      expect(resolver, contains('_ => null'));
      expect(resolver, isNot(contains('occurred_at')));
    });

    test('a missing contract key is a known non-match while present null is unknown', () {
      final start = engine.indexOf('Future<_ResolvedRule?> _resolveRule(');
      final end = engine.indexOf('Future<Map<String, bool?>> _contractEligibilityAsOf(', start);
      expect(start, isNonNegative);
      expect(end, greaterThan(start));
      final resolver = engine.substring(start, end);

      expect(resolver, contains("'contract' => contractEligibility.containsKey(rule.selectorId)"));
      expect(resolver, contains("'contract' => contractEligibility.containsKey(rule.selectorId)\n            ? contractEligibility[rule.selectorId]\n            : false"));
      expect(resolver, contains('contractEligibility[rule.selectorId]'));
      expect(resolver, contains(': false,'));
    });

    test('an unresolved higher-priority eligibility does not fall back silently', () {
      final start = engine.indexOf('Future<_ResolvedRule?> _resolveRule(');
      final end = engine.indexOf('Future<Map<String, bool?>> _contractEligibilityAsOf(', start);
      expect(start, isNonNegative);
      expect(end, greaterThan(start));
      final resolver = engine.substring(start, end);

      expect(resolver, contains('highestUnknownPriority'));
      expect(resolver, contains('highestUnknownPriority >= matching.first.priority'));
      expect(resolver, contains('throw const LeaveBalanceUnresolved()'));
    });
  });
}
