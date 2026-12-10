import 'dart:io';

import 'package:test/test.dart';

String section(String source, String start, String end) {
  final startAt = source.indexOf(start);
  if (startAt < 0) throw StateError('Missing source start: $start');
  final endAt = source.indexOf(end, startAt + start.length);
  if (endAt < 0) throw StateError('Missing source end: $end');
  return source.substring(startAt, endAt);
}

void main() {
  final loans = File('lib/src/data/employee_loans.dart').readAsStringSync();
  final request = File('lib/src/infrastructure/employee_loan_request.dart')
      .readAsStringSync();

  group('T073 employee loan integrity source contracts (NOT RUN)', () {
    test('loan creation rejects invalid types, currencies and schedules', () {
      final request = section(
        loans,
        'Future<Map<String, dynamic>> request({',
        'Future<Map<String, dynamic>> decide({',
      );
      expect(request, contains("!{'advance', 'loan'}.contains(type)"));
      expect(request, contains("!{'LBP', 'USD'}.contains(currency)"));
      expect(request, contains('principalMinor <= BigInt.zero'));
      expect(request, contains('installmentCount < 1'));
      expect(request, contains('installmentCount > 120'));
      expect(request, contains('BigInt.from(installmentCount) > principalMinor'));
      expect(request, contains('_isDate(firstDueOn)'));
    });

    test('payments are idempotent, versioned, locked, capped, and balanced', () {
      final payment = section(
        loans,
        'Future<Map<String, dynamic>> recordPayment({',
        'Future<List<Map<String, dynamic>>> history({',
      );
      expect(payment, contains('operations.apply('));
      expect(payment, contains("'employee.loan.payment'"));
      expect(payment, contains('AND id=CAST(@loan AS uuid) AND version=@version FOR UPDATE'));
      expect(payment, contains("rows.single[2] != 'approved'"));
      expect(payment, contains('if (amountMinor > balance)'));
      expect(payment, contains('_validateLedger(current)'));
      expect(payment, contains("current['payments'] = [...(current['payments'] as List), payment]"));

      final validator = section(
        loans,
        'void _validateLedger(',
        'bool _isDate(',
      );
      expect(validator, contains('remaining > amount'));
      expect(validator, contains('scheduledMinor != principal'));
      expect(validator, contains('remainingMinor != balance'));
      expect(validator, contains('paidMinor != principal - balance'));
    });

    test('currency, sensitive access, and encrypted history stay scoped', () {
      expect(loans, contains("scopePermissions: ['employee.manage', 'employee.read_sensitive']"));
      expect(loans, contains('_requireSensitive(tx, company, employee)'));
      final history = section(loans, 'Future<void> _history(', 'Future<void> _audit(');
      expect(history, contains('await cipher.encrypt('));
      expect(history, contains('details,'));
      expect(loans, contains("'currency': currency"));
      expect(loans, contains('currency: row[2] as String'));
    });

    test('request routes normalize actions and map invalid input to 400', () {
      expect(request, contains("final loan = match.group(3)?.toLowerCase();"));
      expect(request, contains("final action = match.group(4)?.toLowerCase();"));
      expect(request, contains("} on FormatException {"));
      expect(request, contains("jsonReply(request.response, 400, {'error': 'invalid_loan'});"));
    });
  });
}
