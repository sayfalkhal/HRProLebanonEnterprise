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

final class _ServiceAttachmentSession extends SessionController {
  @override
  String? build() => 'fleet-empty-attachment-session';
}

http.Response _json(Object body, [int status = 200]) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

const _companyId = '93000000-0000-4000-a000-000000000071';
const _branchId = '97000000-0000-4000-a000-000000000071';
const _vehicleId = '94000000-0000-4000-a000-000000000071';
const _serviceRecordId = '98000000-0000-4000-a000-000000000071';
const _vehiclesPath = '/v1/companies/$_companyId/fleet/vehicles';
const _vehiclePath = '$_vehiclesPath/$_vehicleId';
const _assignmentsPath = '$_vehiclePath/assignments';
const _serviceRecordsPath = '$_vehiclePath/service-records';
const _expenseRecordsPath = '$_vehiclePath/expense-records';
const _historyPath = '$_vehiclePath/history';
const _capabilitiesPath = '/v1/companies/$_companyId/fleet/capabilities';

const _company = Company('$_companyId', 'FLEET-EMPTY', {
  'ar': 'شركة الأسطول',
  'en': 'Fleet company',
  'fr': 'Société flotte',
});

Map<String, Object?> _vehicle() => {
  'id': _vehicleId,
  'company_id': _companyId,
  'branch_id': _branchId,
  'vehicle_type': 'sedan',
  'make': 'Synthetic make',
  'model': 'Synthetic model',
  'year': null,
  'vin': null,
  'plate': 'EMPTY-ATTACHMENTS',
  'status': 'active',
  'odometer_km': 20,
  'acquired_on': null,
  'license_expires_on': null,
  'insurance_expires_on': null,
  'version': 1,
  'created_at': '2026-12-01T00:00:00Z',
  'updated_at': '2026-12-01T00:00:00Z',
};

Map<String, Object?> _serviceRecord() => {
  'id': _serviceRecordId,
  'vehicle_id': _vehicleId,
  'service_type': 'maintenance',
  'status': 'completed',
  'scheduled_on': '2026-12-01',
  'completed_on': '2026-12-01',
  'due_on': null,
  'vendor': null,
  'reference': null,
  'odometer_km': 20,
  'cost': null,
  'currency': null,
  'note': null,
  'attachment_refs': <String>[],
  'corrects_record_id': null,
  'version': 1,
  'created_at': '2026-12-01T00:00:00Z',
};

Widget _app(http.Client client, Locale locale) => ProviderScope(
  overrides: [
    sessionProvider.overrideWith(_ServiceAttachmentSession.new),
    hostProvider.overrideWithValue(
      HostClient(
        Uri.parse('https://fleet-empty-attachment.invalid'),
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

void main() {
  testWidgets('empty service attachments do not render a count in AR EN FR', (
    tester,
  ) async {
    const cases = [
      (locale: Locale('ar'), serviceTab: 'الخدمة'),
      (locale: Locale('en'), serviceTab: 'Service'),
      (locale: Locale('fr'), serviceTab: 'Entretien'),
    ];
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _vehiclesPath) {
        return _json({'vehicles': [_vehicle()]});
      }
      if (request.method == 'GET' && request.url.path == _vehiclePath) {
        return _json({'vehicle': _vehicle()});
      }
      if (request.method == 'GET' && request.url.path == _capabilitiesPath) {
        return _json({'capabilities': {'can_manage': false}});
      }
      if (request.method == 'GET' && request.url.path == _assignmentsPath) {
        return _json({'assignments': []});
      }
      if (request.method == 'GET' && request.url.path == _serviceRecordsPath) {
        return _json({'service_records': [_serviceRecord()]});
      }
      if (request.method == 'GET' && request.url.path == _expenseRecordsPath) {
        return _json({'expense_records': []});
      }
      if (request.method == 'GET' && request.url.path == _historyPath) {
        return _json({'history': []});
      }
      return _json({'error': 'not_found'}, 404);
    });
    addTearDown(client.close);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.binding.setSurfaceSize(const Size(1280, 900));

    for (final testCase in cases) {
      await tester.pumpWidget(_app(client, testCase.locale));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('fleet-vehicle-$_vehicleId')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(testCase.serviceTab));
      await tester.pumpAndSettle();

      final serviceRow = find.byKey(
        const ValueKey('fleet-service-record-$_serviceRecordId'),
      );
      expect(serviceRow, findsOneWidget);
      expect(
        find.descendant(
          of: serviceRow,
          matching: find.textContaining('Attachments'),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: serviceRow,
          matching: find.textContaining('Pièces jointes'),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: serviceRow,
          matching: find.textContaining('المرفقات'),
        ),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    }
  });
}
