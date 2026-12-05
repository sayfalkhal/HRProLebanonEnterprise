import 'dart:io';

import 'package:test/test.dart';

void main() {
  final source = File('../lib/data/host_client.dart').readAsStringSync();
  final transitionFunctionMatch = RegExp(
    r"bool _isExpenseClaimTransitionRequest\(String method, String path\) =>([\s\S]*?);",
  ).firstMatch(source);
  final transitionFunction = transitionFunctionMatch?.group(1);
  final routePatternMatch = transitionFunction == null
      ? null
      : RegExp(
    r"RegExp\(\s*r'([^']+)'\s*,?\s*\)\.hasMatch\(path\)",
  ).firstMatch(transitionFunction);

  group('F42 expense limit exact transition route source invariants (NOT RUN)', () {
    test('source pins exact company and employee route prefix', () {
      expect(transitionFunction, isNotNull);
      expect(transitionFunction, contains("method == 'POST' &&"));
      expect(routePatternMatch, isNotNull);
      expect(
        routePatternMatch!.group(1),
        r'^/v1/companies/[^/]+/employees/[^/]+/expense-claims/[^/]+/(?:submit|resubmit)$',
      );
    });

    test('only exact submit and resubmit paths match the anchored route', () {
      expect(routePatternMatch, isNotNull);
      final route = RegExp(routePatternMatch!.group(1)!);

      expect(
        route.hasMatch(
          '/v1/companies/company-a/employees/employee-a/expense-claims/claim-a/submit',
        ),
        isTrue,
      );
      expect(
        route.hasMatch(
          '/v1/companies/company-a/employees/employee-a/expense-claims/claim-a/resubmit',
        ),
        isTrue,
      );
      expect(
        route.hasMatch('/v1/other/expense-claims/claim-a/submit'),
        isFalse,
      );
      expect(
        route.hasMatch(
          '/v1/companies/company-a/roles/expense-claims/claim-a/submit',
        ),
        isFalse,
      );
      expect(
        route.hasMatch(
          '/v1/companies/company-a/employees/employee-a/expense-claims/claim-a/cancel',
        ),
        isFalse,
      );
    });
  });
}
