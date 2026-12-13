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

final class _VehicleStatusSession extends SessionController {
  @override
  String? build() => 'fleet-status-coverage-session';
}

http.Response _json(Object body, [int status = 200]) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

const _companyId = '93000000-0000-4000-a000-000000000081';
const _vehicleId = '94000000-0000-4000-a000-000000000081';
const _vehiclesPath = '/v1/companies/$_companyId/fleet/vehicles';
const _statusFilterKey = ValueKey('fleet-vehicle-status-filter');
const _vehicleKey = ValueKey('fleet-vehicle-$_vehicleId');
const _company = Company('$_companyId', 'FLEET-STATUS', {
  'ar': 'شركة الأسطول',
  'en': 'Fleet company',
  'fr': 'Société flotte',
});

Map<String, Object?> _vehicle(String status) => {
  'id': _vehicleId,
  'company_id': _companyId,
  'branch_id': null,
  'vehicle_type': 'sedan',
  'make': 'Synthetic make',
  'model': 'Synthetic model',
  'year': null,
  'vin': null,
  'plate': 'STATUS-TEST',
  'status': status,
  'odometer_km': 20,
  'acquired_on': null,
  'license_expires_on': null,
  'insurance_expires_on': null,
  'version': 1,
  'created_at': '2026-12-01T00:00:00Z',
  'updated_at': '2026-12-01T00:00:00Z',
};

Widget _app(http.Client client, Locale locale) => ProviderScope(
  overrides: [
    sessionProvider.overrideWith(_VehicleStatusSession.new),
    hostProvider.overrideWithValue(
      HostClient(
        Uri.parse('https://fleet-status-coverage.invalid'),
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
  testWidgets('active and disposed status filters preserve exact enum values', (
    tester,
  ) async {
    const cases = [
      (locale: Locale('ar'), status: 'active', label: 'نشطة'),
      (locale: Locale('en'), status: 'active', label: 'Active'),
      (locale: Locale('fr'), status: 'active', label: 'Actif'),
      (locale: Locale('ar'), status: 'disposed', label: 'مستبعدة'),
      (locale: Locale('en'), status: 'disposed', label: 'Disposed'),
      (locale: Locale('fr'), status: 'disposed', label: 'Retiré'),
    ];
    final requests = <http.Request>[];
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _vehiclesPath) {
        requests.add(request);
        final selectedStatus = request.url.queryParameters['status'];
        return _json({'vehicles': [_vehicle(selectedStatus ?? 'active')]});
      }
      return _json({'error': 'not_found'}, 404);
    });
    addTearDown(client.close);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.binding.setSurfaceSize(const Size(1280, 900));

    for (final testCase in cases) {
      await tester.pumpWidget(_app(client, testCase.locale));
      await tester.pumpAndSettle();
      expect(requests.last.url.queryParameters, isEmpty);

      await tester.tap(find.byKey(_statusFilterKey));
      await tester.pumpAndSettle();
      await tester.tap(find.text(testCase.label).last);
      await tester.pumpAndSettle();

      expect(requests.last.url.queryParameters, {'status': testCase.status});
      expect(find.byKey(_vehicleKey), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(_vehicleKey),
          matching: find.text(testCase.label),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    }
  });
}
