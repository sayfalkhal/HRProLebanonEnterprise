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

final class _UnknownVehicleStatusSession extends SessionController {
  @override
  String? build() => 'fleet-unknown-status-session';
}

http.Response _json(Object body) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

const _companyId = '93000000-0000-4000-a000-000000000091';
const _vehicleId = '94000000-0000-4000-a000-000000000091';
const _vehiclesPath = '/v1/companies/$_companyId/fleet/vehicles';
const _unknownStatus = 'future_status_code';
const _vehicleKey = ValueKey('fleet-vehicle-$_vehicleId');
const _company = Company('$_companyId', 'FLEET-UNKNOWN', {
  'ar': 'شركة الأسطول',
  'en': 'Fleet company',
  'fr': 'Société flotte',
});

Map<String, Object?> _vehicle() => {
  'id': _vehicleId,
  'company_id': _companyId,
  'branch_id': null,
  'vehicle_type': 'sedan',
  'make': 'Synthetic make',
  'model': 'Synthetic model',
  'year': null,
  'vin': null,
  'plate': 'UNKNOWN-STATUS',
  'status': _unknownStatus,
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
    sessionProvider.overrideWith(_UnknownVehicleStatusSession.new),
    hostProvider.overrideWithValue(
      HostClient(
        Uri.parse('https://fleet-unknown-status.invalid'),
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
  testWidgets('unsupported vehicle status uses localized fallback without raw code', (
    tester,
  ) async {
    const cases = [
      (locale: Locale('ar'), statusLabel: 'حالة أخرى'),
      (locale: Locale('en'), statusLabel: 'Other status'),
      (locale: Locale('fr'), statusLabel: 'Autre état'),
    ];
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _vehiclesPath) {
        return _json({'vehicles': [_vehicle()]});
      }
      return http.Response('not found', 404);
    });
    addTearDown(client.close);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.binding.setSurfaceSize(const Size(1280, 900));

    for (final testCase in cases) {
      await tester.pumpWidget(_app(client, testCase.locale));
      await tester.pumpAndSettle();
      expect(find.byKey(_vehicleKey), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(_vehicleKey),
          matching: find.text(testCase.statusLabel),
        ),
        findsOneWidget,
      );
      expect(find.textContaining(_unknownStatus), findsNothing);
      expect(tester.takeException(), isNull);
    }
  });
}
