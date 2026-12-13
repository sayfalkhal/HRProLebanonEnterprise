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

class _FleetUnknownStatusSession extends SessionController {
  @override
  String? build() => 'fleet-unknown-status-source-session';
}

const _companyId = '93000000-0000-4000-a000-000000000201';
const _branchId = '97000000-0000-4000-a000-000000000201';
const _unknownVehicleId = '94000000-0000-4000-a000-000000000201';
const _knownVehicleId = '94000000-0000-4000-a000-000000000202';
const _unknownAssignmentId = '96000000-0000-4000-a000-000000000201';
const _knownAssignmentId = '96000000-0000-4000-a000-000000000202';
const _unknownServiceId = '95000000-0000-4000-a000-000000000201';
const _knownServiceId = '95000000-0000-4000-a000-000000000202';
const _unknownExpenseId = '95000000-0000-4000-a000-000000000203';
const _knownExpenseId = '95000000-0000-4000-a000-000000000204';
const _fuelExpenseId = '95000000-0000-4000-a000-000000000205';
const _vehiclesPath = '/v1/companies/$_companyId/fleet/vehicles';
const _unknownVehiclePath = '$_vehiclesPath/$_unknownVehicleId';
const _assignmentsPath = '$_unknownVehiclePath/assignments';
const _serviceRecordsPath = '$_unknownVehiclePath/service-records';
const _expenseRecordsPath = '$_unknownVehiclePath/expense-records';
const _historyPath = '$_unknownVehiclePath/history';
const _capabilitiesPath = '/v1/companies/$_companyId/fleet/capabilities';

const _company = Company(
  _companyId,
  'FLEET-UNKNOWN-STATUS',
  {'ar': 'شركة الأسطول', 'en': 'Fleet test company', 'fr': 'Société flotte'},
);

http.Response _json(Object value, int status) => http.Response.bytes(
  utf8.encode(jsonEncode(value)),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

Map<String, dynamic> _vehicle(String id, String status) => {
  'id': id,
  'company_id': _companyId,
  'branch_id': _branchId,
  'vehicle_type': 'sedan',
  'make': 'Synthetic make',
  'model': 'Synthetic model',
  'year': null,
  'vin': null,
  'plate': id == _unknownVehicleId ? 'UNK-201' : 'KNOWN-202',
  'status': status,
  'odometer_km': 120,
  'acquired_on': null,
  'license_expires_on': null,
  'insurance_expires_on': null,
  'version': 1,
  'created_at': '2026-12-05T00:00:00Z',
  'updated_at': '2026-12-05T00:00:00Z',
};

Map<String, dynamic> _assignment({
  required String id,
  required String status,
  required String condition,
}) => {
  'id': id,
  'vehicle_id': _unknownVehicleId,
  'employee_id': null,
  'employee_label': null,
  'assigned_on': '2026-12-01',
  'expected_return_on': '2026-12-04',
  'returned_on': '2026-12-04',
  'odometer_start_km': 100,
  'odometer_end_km': 120,
  'condition_on_return': condition,
  'note': null,
  'status': status,
  'version': 1,
  'created_at': '2026-12-01T00:00:00Z',
};

Map<String, dynamic> _serviceRecord({
  required String id,
  required String type,
  required String status,
}) => {
  'id': id,
  'vehicle_id': _unknownVehicleId,
  'service_type': type,
  'status': status,
  'scheduled_on': '2026-12-03',
  'completed_on': null,
  'due_on': null,
  'vendor': null,
  'reference': null,
  'odometer_km': 120,
  'cost': null,
  'currency': 'USD',
  'note': null,
  'attachment_refs': <String>[],
  'corrects_record_id': null,
  'version': 1,
  'created_at': '2026-12-03T00:00:00Z',
};

Map<String, dynamic> _expenseRecord({required String id, required String type}) => {
  'id': id,
  'vehicle_id': _unknownVehicleId,
  'expense_type': type,
  'occurred_on': '2026-12-04',
  'vendor': null,
  'reference': null,
  'odometer_km': 120,
  'amount': '45.75',
  'currency': 'USD',
  'note': null,
  'attachment_refs': <String>[],
  'corrects_record_id': null,
  'version': 1,
  'created_at': '2026-12-04T00:00:00Z',
};

Widget _app(MockClient client, Locale locale) => ProviderScope(
  overrides: [
    sessionProvider.overrideWith(_FleetUnknownStatusSession.new),
    hostProvider.overrideWithValue(
      HostClient(
        Uri.parse('https://fleet-unknown-status-test.invalid'),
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

MockClient _client() => MockClient((request) async {
  if (request.method == 'GET' && request.url.path == _vehiclesPath) {
    return _json({
      'vehicles': [
        _vehicle(_unknownVehicleId, 'future_vehicle_state'),
        _vehicle(_knownVehicleId, 'active'),
      ],
    }, 200);
  }
  if (request.method == 'GET' && request.url.path == _capabilitiesPath) {
    return _json({'capabilities': {'can_manage': false}}, 200);
  }
  if (request.method == 'GET' && request.url.path == _unknownVehiclePath) {
    return _json({'vehicle': _vehicle(_unknownVehicleId, 'future_vehicle_state')}, 200);
  }
  if (request.method == 'GET' && request.url.path == _assignmentsPath) {
    return _json({
      'assignments': [
        _assignment(
          id: _unknownAssignmentId,
          status: 'future_assignment_state',
          condition: 'future_return_condition',
        ),
        _assignment(id: _knownAssignmentId, status: 'returned', condition: 'good'),
      ],
    }, 200);
  }
  if (request.method == 'GET' && request.url.path == _serviceRecordsPath) {
    return _json({
      'service_records': [
        _serviceRecord(
          id: _unknownServiceId,
          type: 'future_service_type',
          status: 'future_service_state',
        ),
        _serviceRecord(
          id: _knownServiceId,
          type: 'inspection',
          status: 'scheduled',
        ),
      ],
    }, 200);
  }
  if (request.method == 'GET' && request.url.path == _expenseRecordsPath) {
    return _json({
      'expense_records': [
        _expenseRecord(id: _unknownExpenseId, type: 'future_expense_kind'),
        _expenseRecord(id: _knownExpenseId, type: 'expense'),
        _expenseRecord(id: _fuelExpenseId, type: 'fuel'),
      ],
    }, 200);
  }
  if (request.method == 'GET' && request.url.path == _historyPath) {
    return _json({'history': []}, 200);
  }
  return _json({'error': 'not_found'}, 404);
});

void main() {
  const expected = {
    'en': {
      'vehicle': 'Other status',
      'vehicleKnown': 'Active',
      'serviceType': 'Other service type',
      'serviceTypeKnown': 'Inspection',
      'serviceState': 'Other service status',
      'serviceStateKnown': 'Scheduled',
      'expense': 'Other expense type',
      'expenseKnown': 'Other expense',
      'expenseFuel': 'Fuel',
      'assignment': 'Other assignment status',
      'assignmentKnown': 'Returned',
      'returnCondition': 'Other return condition',
      'returnConditionKnown': 'Good',
      'serviceTab': 'Service',
      'expenseTab': 'Expenses',
    },
    'ar': {
      'vehicle': 'حالة أخرى',
      'vehicleKnown': 'نشطة',
      'serviceType': 'نوع خدمة آخر',
      'serviceTypeKnown': 'فحص',
      'serviceState': 'حالة خدمة أخرى',
      'serviceStateKnown': 'مجدولة',
      'expense': 'نوع مصروف آخر',
      'expenseKnown': 'مصروف آخر',
      'expenseFuel': 'وقود',
      'assignment': 'حالة تعيين أخرى',
      'assignmentKnown': 'مُعادة',
      'returnCondition': 'حالة إرجاع أخرى',
      'returnConditionKnown': 'جيدة',
      'serviceTab': 'الخدمة',
      'expenseTab': 'المصروفات',
    },
    'fr': {
      'vehicle': 'Autre état',
      'vehicleKnown': 'Actif',
      'serviceType': 'Autre type de service',
      'serviceTypeKnown': 'Inspection',
      'serviceState': 'Autre état de service',
      'serviceStateKnown': 'Planifié',
      'expense': 'Autre type de dépense',
      'expenseKnown': 'Autre dépense',
      'expenseFuel': 'Carburant',
      'assignment': 'Autre état d’affectation',
      'assignmentKnown': 'Retourné',
      'returnCondition': 'Autre état de retour',
      'returnConditionKnown': 'Bon',
      'serviceTab': 'Entretien',
      'expenseTab': 'Dépenses',
    },
  };

  testWidgets(
    'unknown fleet statuses and kinds are localized without changing known mappings',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      for (final locale in ['en', 'ar', 'fr']) {
        final labels = expected[locale]!;
        final client = _client();
        addTearDown(client.close);
        await tester.pumpWidget(_app(client, Locale(locale)));
        await tester.pumpAndSettle();

        expect(find.text(labels['vehicle']!), findsOneWidget);
        expect(find.text(labels['vehicleKnown']!), findsOneWidget);
        expect(find.textContaining('future_vehicle_state'), findsNothing);

        await tester.tap(
          find.byKey(const ValueKey('fleet-vehicle-$_unknownVehicleId')),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining(labels['vehicle']!), findsWidgets);
        expect(find.textContaining('future_vehicle_state'), findsNothing);
        expect(find.textContaining(labels['assignment']!), findsOneWidget);
        expect(find.textContaining(labels['assignmentKnown']!), findsOneWidget);
        expect(find.textContaining(labels['returnCondition']!), findsOneWidget);
        expect(find.textContaining(labels['returnConditionKnown']!), findsOneWidget);
        expect(find.textContaining('future_assignment_state'), findsNothing);
        expect(find.textContaining('future_return_condition'), findsNothing);

        await tester.tap(find.text(labels['serviceTab']!));
        await tester.pumpAndSettle();
        expect(find.textContaining(labels['serviceType']!), findsOneWidget);
        expect(find.textContaining(labels['serviceTypeKnown']!), findsOneWidget);
        expect(find.textContaining(labels['serviceState']!), findsOneWidget);
        expect(find.textContaining(labels['serviceStateKnown']!), findsOneWidget);
        expect(find.textContaining('future_service_type'), findsNothing);
        expect(find.textContaining('future_service_state'), findsNothing);

        await tester.tap(find.text(labels['expenseTab']!));
        await tester.pumpAndSettle();
        expect(find.textContaining(labels['expense']!), findsOneWidget);
        expect(
          find.textContaining('${labels['expenseKnown']} ·'),
          findsOneWidget,
        );
        expect(
          find.textContaining('${labels['expenseFuel']} ·'),
          findsOneWidget,
        );
        expect(find.textContaining('future_expense_kind'), findsNothing);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      }
    },
  );
}
