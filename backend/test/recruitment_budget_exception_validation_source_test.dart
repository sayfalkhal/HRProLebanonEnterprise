import 'dart:io';

import 'package:test/test.dart';

String _section(String source, String start, String end) {
  final first = source.indexOf(start);
  expect(first, isNonNegative, reason: 'missing source start: $start');
  final last = source.indexOf(end, first + start.length);
  expect(last, greaterThan(first), reason: 'missing source boundary: $end');
  return source.substring(first, last);
}

void main() {
  final route =
      File('lib/src/infrastructure/recruitment_request.dart').readAsStringSync();
  final createFields = _section(
    route,
    'Map<String, dynamic> _createFields(',
    'Map<String, dynamic> _editFields(',
  );
  final editFields = _section(
    route,
    'Map<String, dynamic> _editFields(',
    'List<Map<String, dynamic>> _budgetAllocationRanges(',
  );

  test('create requires a submitted budget for budget exceptions', () {
    expect(
      createFields,
      contains('if (budgetException && budget == null)'),
    );
    expect(
      createFields,
      contains('Budget exception requires a budget amount.'),
    );
  });

  test('draft edit requires a submitted budget for budget exceptions', () {
    expect(
      editFields,
      contains('if (budgetException && budget == null)'),
    );
    expect(
      editFields,
      contains('Budget exception requires a budget amount.'),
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
