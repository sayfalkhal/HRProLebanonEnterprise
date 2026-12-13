import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final source = File('lib/presentation/my_expense_claims_page.dart')
      .readAsStringSync();
  final start = source.indexOf("category?.label(locale) ??");
  final end = source.indexOf(
    "_value(_myClaimText(context, 'الغرض'",
    start,
  );
  expect(start, isNonNegative, reason: 'missing saved-category fallback');
  expect(end, greaterThan(start), reason: 'missing following detail field');
  final categoryFallback = source.substring(start, end);

  group('F42 self-service category display source contract (NOT RUN)', () {
    test('null or empty category IDs stay distinct from unavailable saved IDs', () {
      expect(categoryFallback, contains("current['category_id'] is String"));
      expect(categoryFallback, contains("(current['category_id'] as String).isNotEmpty"));
      expect(categoryFallback, contains("'غير متاح'"));
      expect(categoryFallback, contains("'Unavailable'"));
      expect(categoryFallback, contains("'Indisponible'"));
      expect(categoryFallback, contains(": '—'"));
      expect(categoryFallback, isNot(contains(r"${current['category_id']}")));
    });
  });
}
