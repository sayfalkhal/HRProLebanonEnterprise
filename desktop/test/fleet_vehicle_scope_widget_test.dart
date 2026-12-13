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

// Source-only widget cases for displaying server-returned fleet scope. NOT RUN.

class _FleetVehicleScopeSession extends SessionController {
  @override
  String? build() => 'fleet-scope-test-session';
}

const _companyId = '93000000-0000-4000-a000-000000000201';
const _branchId = '97000000-0000-4000-a000-000000000201';
const _vehicleId = '94000000-0000-4000-a000-000000000201';
const _vehiclesPath = '/v1/companies/$_companyId/fleet/vehicles';
const _vehiclePath = '$_vehiclesPath/$_vehicleId';

http.Response _json(Object value) => http.Response.bytes(
  utf8.encode(jsonEncode(value)),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

const _company = Company(
  _companyId,
  'FLEET-SCOPE',
  {'ar': 'شركة الأسطول', 'en': 'Fleet company', 'fr': 'Société flotte'},
);

Map<String, dynamic> _vehicle(Object? branchId) => {
  'id': _vehicleId,
  'company_id': _companyId,
  'branch_id': branchId,
  'vehicle_type': 'sedan',
  'make': 'Synthetic make',
  'model': 'Synthetic model',
  'year': null,
  'vin': null,
  'plate': 'SYN-201',
  'status': 'active',
  'odometer_km': 0,
  'acquired_on': null,
  'license_expires_on': null,
  'insurance_expires_on': null,
  'version': 1,
  'created_at': '2026-12-01T00:00:00Z',
  'updated_at': '2026-12-01T00:00:00Z',
};

Widget _app(MockClient client, {Locale locale = const Locale('en')}) =>
    ProviderScope(
      overrides: [
        sessionProvider.overrideWith(_FleetVehicleScopeSession.new),
        hostProvider.overrideWithValue(
          HostClient(
            Uri.parse('https://fleet-scope-test.invalid'),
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

Future<void> _expectScope(
  WidgetTester tester, {
  required Object? branchId,
  required String expected,
  Locale locale = const Locale('en'),
}) async {
  final vehicle = _vehicle(branchId);
  final client = MockClient((request) async {
    final path = request.url.path;
    if (request.method == 'GET' && path == _vehiclesPath) {
      return _json({'vehicles': [vehicle]});
    }
    if (request.method == 'GET' && path == _vehiclePath) {
      return _json({'vehicle': vehicle});
    }
    if (request.method == 'GET' && path.endsWith('/fleet/capabilities')) {
      return _json({'capabilities': {'can_manage': false}});
    }
    if (request.method == 'GET' && path.endsWith('/assignments')) {
      return _json({'assignments': []});
    }
    if (request.method == 'GET' && path.endsWith('/service-records')) {
      return _json({'service_records': []});
    }
    if (request.method == 'GET' && path.endsWith('/expense-records')) {
      return _json({'expense_records': []});
    }
    if (request.method == 'GET' && path.endsWith('/history')) {
      return _json({'history': []});
    }
    return _json({'error': 'unexpected request'});
  });
  addTearDown(client.close);
  await tester.binding.setSurfaceSize(const Size(1280, 900));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(_app(client, locale: locale));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('fleet-vehicle-$_vehicleId')));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Vehicle facts'));
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('fleet-vehicle-scope')), findsOneWidget);
  expect(find.text(expected), findsOneWidget);
}

void main() {
  testWidgets('branch vehicle displays its exact returned branch scope', (tester) async {
    await _expectScope(
      tester,
      branchId: _branchId,
      expected: 'الفرع · $_branchId',
      locale: const Locale('ar'),
    );
  });

  testWidgets('company vehicle displays explicit company-wide scope', (tester) async {
    await _expectScope(
      tester,
      branchId: null,
      expected: 'À l’échelle de l’entreprise',
      locale: const Locale('fr'),
    );
  });

  testWidgets('malformed non-null scope is not mislabeled company-wide', (tester) async {
    final client = MockClient((request) async {
      final path = request.url.path;
      final vehicle = _vehicle('not-a-branch-uuid');
      if (request.method == 'GET' && path == _vehiclesPath) {
        return _json({'vehicles': [vehicle]});
      }
      if (request.method == 'GET' && path == _vehiclePath) {
        return _json({'vehicle': vehicle});
      }
      if (request.method == 'GET' && path.endsWith('/fleet/capabilities')) {
        return _json({'capabilities': {'can_manage': false}});
      }
      if (request.method == 'GET' && path.endsWith('/assignments')) {
        return _json({'assignments': []});
      }
      if (request.method == 'GET' && path.endsWith('/service-records')) {
        return _json({'service_records': []});
      }
      if (request.method == 'GET' && path.endsWith('/expense-records')) {
        return _json({'expense_records': []});
      }
      if (request.method == 'GET' && path.endsWith('/history')) {
        return _json({'history': []});
      }
      return _json({'error': 'unexpected request'});
    });
    addTearDown(client.close);
    await tester.binding.setSurfaceSize(const Size(1280, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(_app(client));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('fleet-vehicle-$_vehicleId')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Vehicle facts'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('fleet-vehicle-scope')), findsNothing);
    expect(find.text('Company-wide'), findsNothing);
  });
}
