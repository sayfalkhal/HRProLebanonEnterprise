import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/application/providers.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/l10n/generated/app_localizations.dart';
import 'package:hrpro_desktop/presentation/fleet_management.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

// Source-only widget cases. NOT RUN under the current execution gate.

class _FleetAssignmentFactsSession extends SessionController {
  @override
  String? build() => 'fleet-assignment-facts-test-session';
}

const _companyId = '93000000-0000-4000-a000-000000000101';
const _branchId = '97000000-0000-4000-a000-000000000101';
const _vehicleId = '94000000-0000-4000-a000-000000000101';
const _assignmentId = '96000000-0000-4000-a000-000000000101';
const _vehiclesPath = '/v1/companies/$_companyId/fleet/vehicles';
const _vehiclePath = '$_vehiclesPath/$_vehicleId';
const _assignmentsPath = '$_vehiclePath/assignments';
const _serviceRecordsPath = '$_vehiclePath/service-records';
const _expenseRecordsPath = '$_vehiclePath/expense-records';
const _historyPath = '$_vehiclePath/history';
const _capabilitiesPath = '/v1/companies/$_companyId/fleet/capabilities';

http.Response _json(Object value, int status) => http.Response.bytes(
  utf8.encode(jsonEncode(value)),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

const _company = Company(
  _companyId,
  'FLEET-HISTORY',
  {'ar': 'شركة الأسطول', 'en': 'Fleet company', 'fr': 'Société flotte'},
);

Map<String, dynamic> _vehicle() => {
  'id': _vehicleId,
  'company_id': _companyId,
  'branch_id': _branchId,
  'vehicle_type': 'sedan',
  'make': 'Synthetic make',
  'model': 'Synthetic model',
  'year': null,
  'vin': null,
  'plate': 'SYN-101',
  'status': 'active',
  'odometer_km': 170,
  'acquired_on': null,
  'license_expires_on': null,
  'insurance_expires_on': null,
  'version': 4,
  'created_at': '2026-12-01T00:00:00Z',
  'updated_at': '2026-12-05T00:00:00Z',
};

Map<String, dynamic> _assignment({
  String status = 'returned',
  int? odometerEnd = 170,
  String? condition = 'needs_service',
}) => {
  'id': _assignmentId,
  'vehicle_id': _vehicleId,
  'employee_id': 'PRIVATE_EMPLOYEE_ID',
  'employee_label': null,
  'assigned_on': '2026-12-01',
  'expected_return_on': '2026-12-05',
  'returned_on': status == 'returned' ? '2026-12-05' : null,
  'odometer_start_km': 120,
  'odometer_end_km': odometerEnd,
  'condition_on_return': condition,
  'note': 'PRIVATE_ASSIGNMENT_NOTE',
  'status': status,
  'version': 2,
  'created_at': '2026-12-01T00:00:00Z',
};

Widget _app(MockClient client, {Locale locale = const Locale('en')}) =>
    ProviderScope(
      overrides: [
        sessionProvider.overrideWith(_FleetAssignmentFactsSession.new),
        hostProvider.overrideWithValue(
          HostClient(
            Uri.parse('https://fleet-history-test.invalid'),
            client,
            allowLoopbackHttp: false,
          ),
        ),
      ],
      child: MaterialApp(
        locale: locale,
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: const FleetManagementPage(company: _company),
      ),
    );

Future<void> _openAssignmentHistory(
  WidgetTester tester,
  MockClient client, {
  Locale locale = const Locale('en'),
}) async {
  addTearDown(client.close);
  await tester.binding.setSurfaceSize(const Size(1280, 900));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(_app(client, locale: locale));
  await tester.pumpAndSettle();
  final vehicleCard = find.byKey(const ValueKey('fleet-vehicle-$_vehicleId'));
  await tester.ensureVisible(vehicleCard);
  await tester.tap(vehicleCard);
  await tester.pumpAndSettle();
}

MockClient _client({
  String status = 'returned',
  int? odometerEnd = 170,
  String? condition = 'needs_service',
  List<Map<String, dynamic>> serviceRecords = const [],
  List<Map<String, dynamic>> expenseRecords = const [],
}) => MockClient((request) async {
  if (request.method == 'GET' && request.url.path == _vehiclesPath) {
    return _json({'vehicles': [_vehicle()]}, 200);
  }
  if (request.method == 'GET' && request.url.path == _vehiclePath) {
    return _json({'vehicle': _vehicle()}, 200);
  }
  if (request.method == 'GET' && request.url.path == _capabilitiesPath) {
    expect(request.url.queryParameters, {'branch_id': _branchId});
    return _json({'capabilities': {'can_manage': false}}, 200);
  }
  if (request.method == 'GET' && request.url.path == _assignmentsPath) {
    return _json({
      'assignments': [_assignment(
        status: status,
        odometerEnd: odometerEnd,
        condition: condition,
      )],
    }, 200);
  }
  if (request.method == 'GET' && request.url.path == _serviceRecordsPath) {
    return _json({'service_records': serviceRecords}, 200);
  }
  if (request.method == 'GET' && request.url.path == _expenseRecordsPath) {
    return _json({'expense_records': expenseRecords}, 200);
  }
  if (request.method == 'GET' && request.url.path == _historyPath) {
    return _json({'history': []}, 200);
  }
  return _json({'error': 'not_found'}, 404);
});

Map<String, dynamic> _serviceRecord({
  String? completedOn = '2026-12-04',
  String? dueOn = '2027-01-04',
  String? reference = 'SVC-REF-7',
}) => {
  'id': '95000000-0000-4000-a000-000000000101',
  'vehicle_id': _vehicleId,
  'service_type': 'maintenance',
  'status': 'completed',
  'scheduled_on': '2026-12-03',
  'completed_on': completedOn,
  'due_on': dueOn,
  'vendor': null,
  'reference': reference,
  'odometer_km': 165,
  'cost': '120.50',
  'currency': 'USD',
  'note': null,
  'attachment_refs': <String>[],
  'corrects_record_id': null,
  'version': 1,
  'created_at': '2026-12-03T00:00:00Z',
};

Map<String, dynamic> _expenseRecord({
  String? reference = 'EXP-REF-8',
  int? odometer = 168,
}) => {
  'id': '95000000-0000-4000-a000-000000000102',
  'vehicle_id': _vehicleId,
  'expense_type': 'fuel',
  'occurred_on': '2026-12-04',
  'vendor': null,
  'reference': reference,
  'odometer_km': odometer,
  'amount': '45.75',
  'currency': 'USD',
  'note': null,
  'attachment_refs': <String>[],
  'corrects_record_id': null,
  'version': 1,
  'created_at': '2026-12-04T00:00:00Z',
};

void main() {
  testWidgets('returned assignment history shows odometers and condition without driver ID or note', (tester) async {
    final client = _client();
    await _openAssignmentHistory(tester, client);

    expect(find.text('Employee assignment'), findsOneWidget);
    expect(find.textContaining('Status: Returned'), findsOneWidget);
    expect(find.textContaining('Start odometer: 120 km'), findsOneWidget);
    expect(find.textContaining('Return odometer: 170 km'), findsOneWidget);
    expect(find.textContaining('Condition on return: Needs service'), findsOneWidget);
    expect(find.textContaining('PRIVATE_EMPLOYEE_ID'), findsNothing);
    expect(find.textContaining('PRIVATE_ASSIGNMENT_NOTE'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('active assignment shows start odometer and no absent return facts', (tester) async {
    final client = _client(status: 'active', odometerEnd: null, condition: null);
    await _openAssignmentHistory(tester, client);

    expect(find.textContaining('Status: Active'), findsOneWidget);
    expect(find.textContaining('Start odometer: 120 km'), findsOneWidget);
    expect(find.textContaining('Return odometer:'), findsNothing);
    expect(find.textContaining('Condition on return:'), findsNothing);
    expect(find.textContaining('PRIVATE_EMPLOYEE_ID'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('assignment facts are localized in Arabic and French', (tester) async {
    for (final (locale, status, start, end, condition) in [
      (const Locale('ar'), 'الحالة: مُعادة', 'عداد التسليم: 120 km', 'عداد الإرجاع: 170 km', 'الحالة عند الإرجاع: تحتاج صيانة'),
      (const Locale('fr'), 'Statut: Retourné', 'Compteur au départ: 120 km', 'Compteur au retour: 170 km', 'État au retour: À entretenir'),
    ]) {
      final client = _client();
      await _openAssignmentHistory(tester, client, locale: locale);
      expect(find.textContaining(status), findsOneWidget);
      expect(find.textContaining(start), findsOneWidget);
      expect(find.textContaining(end), findsOneWidget);
      expect(find.textContaining(condition), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('service history shows completed, due, and reference fields', (tester) async {
    final client = _client(serviceRecords: [_serviceRecord()]);
    await _openAssignmentHistory(tester, client);
    await tester.tap(find.text('Service'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Completed: 2026-12-04'), findsOneWidget);
    expect(find.textContaining('Due: 2027-01-04'), findsOneWidget);
    expect(find.textContaining('Reference: SVC-REF-7'), findsOneWidget);
    expect(find.textContaining('120.50 USD'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('expense history shows reference and optional odometer', (tester) async {
    final client = _client(expenseRecords: [_expenseRecord()]);
    await _openAssignmentHistory(tester, client);
    await tester.tap(find.text('Expenses'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Reference: EXP-REF-8'), findsOneWidget);
    expect(find.textContaining('Odometer: 168 km'), findsOneWidget);
    expect(find.textContaining('45.75 USD'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('service and expense facts omit null optional values', (tester) async {
    final client = _client(
      serviceRecords: [_serviceRecord(completedOn: null, dueOn: null, reference: null)],
      expenseRecords: [_expenseRecord(reference: null, odometer: null)],
    );
    await _openAssignmentHistory(tester, client);
    await tester.tap(find.text('Service'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Completed:'), findsNothing);
    expect(find.textContaining('Due:'), findsNothing);
    expect(find.textContaining('Reference:'), findsNothing);

    await tester.tap(find.text('Expenses'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Reference:'), findsNothing);
    expect(find.textContaining('Odometer:'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('service and expense facts localize optional labels in Arabic and French', (tester) async {
    for (final (locale, service, due, reference, odometer) in [
      (const Locale('ar'), 'اكتمل في: 2026-12-04', 'موعد الاستحقاق: 2027-01-04', 'المرجع: SVC-REF-7', 'العداد: 168 km'),
      (const Locale('fr'), 'Terminé le: 2026-12-04', 'Échéance: 2027-01-04', 'Référence: SVC-REF-7', 'Compteur: 168 km'),
    ]) {
      final client = _client(
        serviceRecords: [_serviceRecord()],
        expenseRecords: [_expenseRecord()],
      );
      await _openAssignmentHistory(tester, client, locale: locale);
      await tester.tap(find.text(locale.languageCode == 'ar' ? 'الخدمة' : 'Entretien'));
      await tester.pumpAndSettle();
      expect(find.textContaining(service), findsOneWidget);
      expect(find.textContaining(due), findsOneWidget);
      expect(find.textContaining(reference), findsOneWidget);

      await tester.tap(find.text(locale.languageCode == 'ar' ? 'المصروفات' : 'Dépenses'));
      await tester.pumpAndSettle();
      expect(find.textContaining(odometer), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });
}
