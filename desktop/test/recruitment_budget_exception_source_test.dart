import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('budget exception amount validation blocks create before client request', () {
    final source = File('lib/presentation/recruitment_requests_page.dart')
        .readAsStringSync();
    final fieldStart = source.indexOf(
      "key: const ValueKey('recruitment-request-budget')",
    );
    final fieldEnd = source.indexOf('const SizedBox(width: 10)', fieldStart);
    final field = source.substring(fieldStart, fieldEnd);

    expect(fieldStart, greaterThanOrEqualTo(0));
    expect(fieldEnd, greaterThan(fieldStart));
    expect(field, contains('if (amount.isEmpty)'));
    expect(field, contains('_budgetExceptionRequested'));
    expect(
      field,
      contains('Enter the request amount when asking for a budget exception.'),
    );
    expect(
      field,
      contains('Saisissez le montant demandé pour solliciter une exception de budget.'),
    );
    expect(field, contains(': null;'));

    final saveStart = source.indexOf('Future<void> _save() async');
    final saveEnd = source.indexOf('@override', saveStart);
    final save = source.substring(saveStart, saveEnd);
    expect(save, contains('if (!_form.currentState!.validate()) return;'));
    expect(
      save.indexOf('if (!_form.currentState!.validate()) return;'),
      lessThan(save.indexOf('RecruitmentRequestClient(ref.read(hostProvider)).create(')),
    );
  });
}
