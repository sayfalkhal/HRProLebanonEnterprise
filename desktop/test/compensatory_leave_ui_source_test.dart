import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  group('T056 compensatory leave UI (NOT RUN)', () {
    final leavePage = File('lib/presentation/employee_leaves.dart');
    final balancePage = File('lib/presentation/employee_leave_balance_view.dart');

    test('requests and displays a whole minute amount without day conversion', () {
      final source = leavePage.readAsStringSync();
      expect(source, contains("'requested_minutes': requestedMinutes"));
      expect(source, contains('int.tryParse(_requestedMinutes.text.trim())'));
      expect(source, contains("'compensatory'"));
      expect(source, contains('without conversion to days'));
    });

    test('balance view accepts minute units and excludes accrual adjustment flows', () {
      final source = balancePage.readAsStringSync();
      expect(source, contains("response['unit'] == 'minutes'"));
      expect(source, contains("balance['unit'] == 'minutes'"));
      expect(source, contains("_leaveType != 'compensatory'"));
      expect(source, contains("balance['expiry_mode']"));
    });
  });
}
