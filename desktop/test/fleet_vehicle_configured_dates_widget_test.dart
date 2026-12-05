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

class _FleetDatesSession extends SessionController {
  @override
  String? build() => 'fleet-dates-test-session';
}

const _companyId = '93000000-0000-4000-a000-000000000201';
const _branchId = '97000000-0000-4000-a000-000000000201';
const _vehicleId = '94000000-0000-4000-a000-000000000201';
const _vehiclesPath = '/v1/companies/$_companyId/fleet/vehicles';
const _vehiclePath = '$_vehiclesPath/$_vehicleId';
const _capabilitiesPath = '/v1/companies/$_companyId/fleet/capabilities';

http.Response _json(Object value, int status) => http.Response.bytes(
  utf8.encode(jsonEncode(value)),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

const _company = Company(
  _companyId,
  'FLEET-DATES',
  {'ar': 'شركة الأسطول', 'en': 'Fleet company', 'fr': 'Société flotte'},
);

Map<String, dynamic> _vehicle({
  String? vehicleType = 'sedan',
  int? year = 2024,
  String? vin = 'SYN-VIN-201',
  String? acquiredOn = '2026-10-02',
  String? licenseExpiry = '2027-10-02',
  String? insuranceExpiry = '2027-11-15',
}) => {
  'id': _vehicleId,
  'company_id': _companyId,
  'branch_id': _branchId,
  'vehicle_type': vehicleType,
  'make': 'Synthetic make',
  'model': 'Synthetic model',
  'year': year,
  'vin': vin,
  'plate': 'SYN-201',
  'status': 'active',
  'odometer_km': 250,
  'acquired_on': acquiredOn,
  'license_expires_on': licenseExpiry,
  'insurance_expires_on': insuranceExpiry,
  'version': 3,
  'created_at': '2026-10-02T00:00:00Z',
  'updated_at': '2026-12-05T00:00:00Z',
};

Widget _app(MockClient client, {Locale locale = const Locale('en')}) =>
    ProviderScope(
      overrides: [
        sessionProvider.overrideWith(_FleetDatesSession.new),
        hostProvider.overrideWithValue(
          HostClient(
            Uri.parse('https://fleet-dates-test.invalid'),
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

Future<void> _openVehicleFacts(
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
  await tester.tap(find.text(
    switch (locale.languageCode) {
      'ar' => 'بيانات المركبة',
      'fr' => 'Fiche véhicule',
      _ => 'Vehicle facts',
    },
  ));
  await tester.pumpAndSettle();
}

MockClient _client({
  String? vehicleType = 'sedan',
  int? year = 2024,
  String? vin = 'SYN-VIN-201',
  String? acquiredOn = '2026-10-02',
  String? licenseExpiry = '2027-10-02',
  String? insuranceExpiry = '2027-11-15',
}) => MockClient((request) async {
  if (request.method == 'GET' && request.url.path == _vehiclesPath) {
    return _json({'vehicles': [_vehicle(
      vehicleType: vehicleType,
      year: year,
      vin: vin,
      acquiredOn: acquiredOn,
      licenseExpiry: licenseExpiry,
      insuranceExpiry: insuranceExpiry,
    )]}, 200);
  }
  if (request.method == 'GET' && request.url.path == _vehiclePath) {
    return _json({'vehicle': _vehicle(
      vehicleType: vehicleType,
      year: year,
      vin: vin,
      acquiredOn: acquiredOn,
      licenseExpiry: licenseExpiry,
      insuranceExpiry: insuranceExpiry,
    )}, 200);
  }
  if (request.method == 'GET' && request.url.path == _capabilitiesPath) {
    expect(request.url.queryParameters, {'branch_id': _branchId});
    return _json({'capabilities': {'can_manage': false}}, 200);
  }
  if (request.method == 'GET' && request.url.path == '$_vehiclePath/assignments') {
    return _json({'assignments': []}, 200);
  }
  if (request.method == 'GET' && request.url.path == '$_vehiclePath/service-records') {
    return _json({'service_records': []}, 200);
  }
  if (request.method == 'GET' && request.url.path == '$_vehiclePath/expense-records') {
    return _json({'expense_records': []}, 200);
  }
  if (request.method == 'GET' && request.url.path == '$_vehiclePath/history') {
    return _json({'history': []}, 200);
  }
  return _json({'error': 'not_found'}, 404);
});

void main() {
  testWidgets('vehicle facts are presented in AR/EN/FR', (tester) async {
    for (final (locale, vehicleTypeLabel, year, vin, acquired, license, insurance) in [
      (const Locale('ar'), 'نوع المركبة', 'سنة الطراز', 'رقم الهيكل (VIN)', 'تاريخ الاقتناء', 'انتهاء الترخيص المسجل', 'انتهاء التأمين المسجل'),
      (const Locale('en'), 'Vehicle type', 'Model year', 'VIN', 'Acquired on', 'Recorded license expiry', 'Recorded insurance expiry'),
      (const Locale('fr'), 'Type de véhicule', 'Année modèle', 'VIN', 'Acquis le', 'Expiration du permis enregistrée', 'Expiration de l’assurance enregistrée'),
    ]) {
      final client = _client();
      await _openVehicleFacts(tester, client, locale: locale);

      expect(find.byKey(const ValueKey('fleet-vehicle-type-fact')), findsOneWidget);
      expect(find.text(vehicleTypeLabel), findsOneWidget);
      expect(find.text('sedan'), findsOneWidget);
      expect(find.text(year), findsOneWidget);
      expect(find.text(vin), findsOneWidget);
      expect(find.text('2024'), findsOneWidget);
      expect(find.text('SYN-VIN-201'), findsOneWidget);
      expect(find.text(acquired), findsOneWidget);
      expect(find.text(license), findsOneWidget);
      expect(find.text(insurance), findsOneWidget);
      expect(find.text('2026-10-02'), findsOneWidget);
      expect(find.text('2027-10-02'), findsOneWidget);
      expect(find.text('2027-11-15'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('vehicle fact tab omits absent optional dates', (tester) async {
    final client = _client(
      vehicleType: null,
      year: null,
      vin: null,
      acquiredOn: null,
      licenseExpiry: null,
      insuranceExpiry: null,
    );
    await _openVehicleFacts(tester, client);

    expect(find.text('No vehicle facts are recorded.'), findsOneWidget);
    expect(find.byKey(const ValueKey('fleet-vehicle-year')), findsNothing);
    expect(find.byKey(const ValueKey('fleet-vehicle-type-fact')), findsNothing);
    expect(find.byKey(const ValueKey('fleet-vehicle-vin')), findsNothing);
    expect(find.byKey(const ValueKey('fleet-vehicle-acquired-on')), findsNothing);
    expect(find.byKey(const ValueKey('fleet-vehicle-license-expiry')), findsNothing);
    expect(find.byKey(const ValueKey('fleet-vehicle-insurance-expiry')), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
