import 'dart:io';

import 'package:test/test.dart';

String _section(String source, String start, String end) {
  final startAt = source.indexOf(start);
  expect(startAt, isNonNegative, reason: 'missing source start: $start');
  final endAt = source.indexOf(end, startAt + start.length);
  expect(endAt, greaterThan(startAt), reason: 'missing source end: $end');
  return source.substring(startAt, endAt);
}

Set<String> _quotedValues(String source) => RegExp(r"'([^']+)'")
    .allMatches(source)
    .map((match) => match.group(1)!)
    .toSet();

void main() {
  final request = File('lib/src/infrastructure/fleet_request.dart')
      .readAsStringSync();
  final migration = File('../db/migrations/116_fleet_foundation.sql')
      .readAsStringSync();

  final serviceTypes = _section(
    request,
    'static const _serviceTypes = ',
    'static const _serviceStatuses = ',
  );
  final expenseTypes = _section(
    request,
    'static const _expenseTypes = ',
    'Future<bool> handle(',
  );
  final serviceRoute = _section(
    request,
    "if (request.method=='POST' && isVehicles && vehicleId!=null && vehicleChild=='service-records') {",
    "if (request.method=='GET' && isVehicles && vehicleId!=null && vehicleChild=='expense-records') {",
  );
  final expenseRoute = _section(
    request,
    "if (request.method=='POST' && isVehicles && vehicleId!=null && vehicleChild=='expense-records') {",
    "if (request.method=='GET' && isVehicles && vehicleId!=null && vehicleChild=='history') {",
  );
  final enumParser = _section(
    request,
    'String _enum(Object? value,Set<String> values,String key){',
    'List<String> _uuidList(',
  );
  final serviceTable = _section(
    migration,
    'CREATE TABLE hr.fleet_service_record (',
    'CREATE TABLE hr.fleet_expense_record (',
  );
  final expenseTable = _section(
    migration,
    'CREATE TABLE hr.fleet_expense_record (',
    'CREATE TABLE hr.fleet_event (',
  );

  group('F47 service and expense enum contract source invariants (NOT RUN)', () {
    test('service parser admits exactly maintenance, repair, and inspection', () {
      expect(
        _quotedValues(serviceTypes),
        equals({'maintenance', 'repair', 'inspection'}),
      );
      expect(
        serviceRoute,
        contains("_enum(body['service_type'],_serviceTypes,'service_type')"),
      );
      expect(serviceRoute, isNot(contains("_enum(body['service_type'],_expenseTypes")));
      expect(
        enumParser,
        contains('if(value is! String||!values.contains(value)) throw FormatException'),
      );
    });

    test('expense parser alone admits fuel and retains expense', () {
      expect(_quotedValues(expenseTypes), equals({'fuel', 'expense'}));
      expect(
        expenseRoute,
        contains("_enum(body['expense_type'],_expenseTypes,'expense_type')"),
      );
      expect(expenseRoute, isNot(contains("_enum(body['service_type']")));
    });

    test('migration116 service and expense checks match their separate parsers', () {
      expect(
        serviceTable,
        contains("service_type text NOT NULL CHECK (service_type IN ('maintenance','repair','inspection'))"),
      );
      expect(serviceTable, isNot(contains("service_type IN ('maintenance','repair','inspection','fuel')")));
      expect(
        expenseTable,
        contains("expense_type text NOT NULL CHECK (expense_type IN ('fuel','expense'))"),
      );
    });
  });
}
