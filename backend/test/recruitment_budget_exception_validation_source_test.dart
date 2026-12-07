import 'dart:io';

import 'package:test/test.dart';

void main() {
  final route =
      File('lib/src/infrastructure/recruitment_request.dart').readAsStringSync();

  test('budget exception requires a submitted budget in create and draft edit', () {
    expect(
      route.split('if (budgetException && budget == null)').length - 1,
      2,
    );
    expect(
      route,
      contains("Budget exception requires a budget amount."),
    );
  });

  test('ordinary unbudgeted requests remain valid without allocation ranges', () {
    expect(
      route,
      contains('if (total == null) {\n      if (value == null || value is List && value.isEmpty) return const [];'),
    );
    expect(
      route,
      contains('Budget amount and currency must be supplied together.'),
    );
  });
}
