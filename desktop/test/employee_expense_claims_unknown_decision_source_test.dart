import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final source = File('lib/presentation/employee_expense_claims.dart')
      .readAsStringSync();
  final start = source.indexOf('String _decisionLabel(Object? decision) => switch (decision) {');
  final end = source.indexOf('String _historyLabel(String event)', start);
  final decisionLabel = source.substring(start, end);

  group('F42 review decision localization source contract (NOT RUN)', () {
    test('known decisions and null pending value retain their exact localized labels', () {
      expect(decisionLabel, contains("'approve' => _claimText(context, 'موافقة', 'Approved', 'Approuvée')"));
      expect(decisionLabel, contains("'reject' => _claimText(context, 'رفض', 'Rejected', 'Rejetée')"));
      expect(decisionLabel, contains("null => _claimText(context, 'بانتظار القرار', 'Pending decision', 'Décision en attente')"));
    });

    test('unknown non-null decisions use a generic localized label, never Pending', () {
      final unknownStart = decisionLabel.indexOf('_ => _claimText(');
      expect(unknownStart, isNonNegative);
      final unknown = decisionLabel.substring(unknownStart);
      expect(unknown, contains("'قرار غير معروف'"));
      expect(unknown, contains("'Unknown decision'"));
      expect(unknown, contains("'Décision inconnue'"));
      expect(unknown, isNot(contains('Pending')));
      expect(unknown, isNot(contains('بانتظار القرار')));
      expect(unknown, isNot(contains('Décision en attente')));
      expect(unknown, isNot(contains('=> decision')));
      expect(unknown, isNot(contains('decision.toString')));
    });

    test('review-cycle step rendering goes through the localized decision mapper', () {
      expect(source, contains("_decisionLabel(rawStep['decision'])"));
      expect(source, isNot(contains("Text(rawStep['decision'])")));
    });
  });
}
