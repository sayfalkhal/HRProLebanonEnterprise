import 'dart:async';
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

class _FleetSession extends SessionController {
  @override
  String? build() => 'fleet-widget-session';
}

http.Response _json(Object value, int status) => http.Response.bytes(
  utf8.encode(jsonEncode(value)),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

const _companyId = '93000000-0000-4000-a000-000000000001';
const _branchId = '97000000-0000-4000-a000-000000000001';
const _vehicleId = '94000000-0000-4000-a000-000000000001';
const _employeeId = '95000000-0000-4000-a000-000000000001';
const _vehiclesPath = '/v1/companies/$_companyId/fleet/vehicles';
const _vehiclePath = '$_vehiclesPath/$_vehicleId';
const _assignmentsPath = '$_vehiclePath/assignments';
const _serviceRecordsPath = '$_vehiclePath/service-records';
const _expenseRecordsPath = '$_vehiclePath/expense-records';
const _historyPath = '$_vehiclePath/history';
const _summaryPath = '/v1/companies/$_companyId/fleet/reports/summary';
const _capabilitiesPath = '/v1/companies/$_companyId/fleet/capabilities';

Company _company({bool canReadSensitive = false}) => Company(
  _companyId,
  'FLEET-TEST',
  const {'ar': 'شركة الأسطول', 'en': 'Fleet test company', 'fr': 'Société flotte'},
  canReadSensitive: canReadSensitive,
);

Map<String, dynamic> _vehicle({int version = 4}) => {
  'id': _vehicleId,
  'company_id': _companyId,
  'branch_id': _branchId,
  'vehicle_type': 'sedan',
  'make': 'Synthetic make',
  'model': 'Synthetic model',
  'year': null,
  'vin': null,
  'plate': 'SYN-001',
  'status': 'active',
  'odometer_km': 12,
  'acquired_on': null,
  'license_expires_on': null,
  'insurance_expires_on': null,
  'version': version,
  'created_at': '2026-12-05T00:00:00Z',
  'updated_at': '2026-12-05T00:00:00Z',
};

Map<String, dynamic> _assignment({String? employeeLabel}) => {
  'id': '96000000-0000-4000-a000-000000000001',
  'vehicle_id': _vehicleId,
  'employee_id': _employeeId,
  'employee_label': employeeLabel,
  'assigned_on': '2026-12-01',
  'expected_return_on': null,
  'returned_on': null,
  'odometer_start_km': 12,
  'odometer_end_km': null,
  'condition_on_return': null,
  'note': null,
  'status': 'active',
  'version': 1,
  'created_at': '2026-12-05T00:00:00Z',
};

Widget _app(MockClient client, {Locale locale = const Locale('en'), bool canReadSensitive = false}) =>
    ProviderScope(
      overrides: [
        sessionProvider.overrideWith(_FleetSession.new),
        hostProvider.overrideWithValue(
          HostClient(
            Uri.parse('https://fleet-test.invalid'),
            client,
            allowLoopbackHttp: false,
          ),
        ),
      ],
      child: MaterialApp(
        locale: locale,
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: FleetManagementPage(
          company: _company(canReadSensitive: canReadSensitive),
        ),
      ),
    );

Future<void> _mount(
  WidgetTester tester,
  MockClient client, {
  Locale locale = const Locale('en'),
  bool canReadSensitive = false,
  bool canManage = true,
  bool malformedCapability = false,
  bool forbiddenCapability = false,
  List<http.Request>? capabilityRequests,
}) async {
  final capabilityClient = MockClient((request) async {
    if (request.url.path == _capabilitiesPath) {
      capabilityRequests?.add(request);
      if (forbiddenCapability) return _json({'error': 'forbidden'}, 403);
      return malformedCapability
          ? _json({'capabilities': {}}, 200)
          : _json({'capabilities': {'can_manage': canManage}}, 200);
    }
    return client.send(request);
  });
  addTearDown(client.close);
  addTearDown(capabilityClient.close);
  await tester.binding.setSurfaceSize(const Size(1280, 900));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    _app(capabilityClient, locale: locale, canReadSensitive: canReadSensitive),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('authorized branch actor sees the server-filtered employee label', (tester) async {
    final requests = <String>[];
    final client = MockClient((request) async {
      requests.add('${request.method} ${request.url.path}');
      if (request.method == 'GET' && request.url.path == _vehiclesPath) {
        return _json({'vehicles': [_vehicle()]}, 200);
      }
      if (request.method == 'GET' && request.url.path == _vehiclePath) {
        return _json({'vehicle': _vehicle()}, 200);
      }
      if (request.method == 'GET' && request.url.path == _assignmentsPath) {
        return _json({'assignments': [_assignment(employeeLabel: 'PRIVATE_DRIVER_SENTINEL')]}, 200);
      }
      if (request.method == 'GET' && request.url.path == _serviceRecordsPath) {
        return _json({'service_records': []}, 200);
      }
      if (request.method == 'GET' && request.url.path == _expenseRecordsPath) {
        return _json({'expense_records': []}, 200);
      }
      if (request.method == 'GET' && request.url.path == _historyPath) {
        return _json({'history': []}, 200);
      }
      return _json({'error': 'not_found'}, 404);
    });

    await _mount(tester, client);
    expect(find.byKey(const ValueKey('fleet-vehicle-$_vehicleId')), findsOneWidget);
    expect(find.text('Synthetic make Synthetic model'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('fleet-vehicle-$_vehicleId')));
    await tester.pumpAndSettle();

    expect(requests, [
      'GET $_vehiclesPath',
      'GET $_vehiclePath',
      'GET $_assignmentsPath',
      'GET $_serviceRecordsPath',
      'GET $_expenseRecordsPath',
      'GET $_historyPath',
    ]);
    // The cached Company capability is false; the current branch-scoped API
    // response is the authority for whether the label is present.
    expect(find.text('PRIVATE_DRIVER_SENTINEL'), findsOneWidget);
    expect(find.text('Employee assignment'), findsNothing);
    expect(find.byKey(const ValueKey('fleet-add-assignment')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a null server-masked employee label stays hidden', (tester) async {
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _vehiclesPath) {
        return _json({'vehicles': [_vehicle()]}, 200);
      }
      if (request.method == 'GET' && request.url.path == _vehiclePath) {
        return _json({'vehicle': _vehicle()}, 200);
      }
      if (request.method == 'GET' && request.url.path == _assignmentsPath) {
        return _json({'assignments': [_assignment(employeeLabel: null)]}, 200);
      }
      if (request.method == 'GET' && request.url.path == _serviceRecordsPath) {
        return _json({'service_records': []}, 200);
      }
      if (request.method == 'GET' && request.url.path == _expenseRecordsPath) {
        return _json({'expense_records': []}, 200);
      }
      if (request.method == 'GET' && request.url.path == _historyPath) {
        return _json({'history': []}, 200);
      }
      return _json({'error': 'not_found'}, 404);
    });

    await _mount(tester, client, canReadSensitive: true);
    await tester.tap(find.byKey(const ValueKey('fleet-vehicle-$_vehicleId')));
    await tester.pumpAndSettle();

    expect(find.text('Employee assignment'), findsOneWidget);
    expect(find.text('PRIVATE_DRIVER_SENTINEL'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('expected assignment return date is localized in the detail facts', (
    tester,
  ) async {
    const cases = [
      (
        locale: Locale('ar'),
        expectedReturnLabel: 'الإرجاع المتوقع: 2026-12-10',
      ),
      (
        locale: Locale('en'),
        expectedReturnLabel: 'Expected return: 2026-12-10',
      ),
      (
        locale: Locale('fr'),
        expectedReturnLabel: 'Retour prévu: 2026-12-10',
      ),
    ];
    final assignment = {
      ..._assignment(employeeLabel: null),
      'expected_return_on': '2026-12-10',
    };
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _vehiclesPath) {
        return _json({'vehicles': [_vehicle()]}, 200);
      }
      if (request.method == 'GET' && request.url.path == _vehiclePath) {
        return _json({'vehicle': _vehicle()}, 200);
      }
      if (request.method == 'GET' && request.url.path == _assignmentsPath) {
        return _json({'assignments': [assignment]}, 200);
      }
      if (request.method == 'GET' && request.url.path == _serviceRecordsPath) {
        return _json({'service_records': []}, 200);
      }
      if (request.method == 'GET' && request.url.path == _expenseRecordsPath) {
        return _json({'expense_records': []}, 200);
      }
      if (request.method == 'GET' && request.url.path == _historyPath) {
        return _json({'history': []}, 200);
      }
      return _json({'error': 'not_found'}, 404);
    });

    for (final testCase in cases) {
      await _mount(tester, client, locale: testCase.locale);
      await tester.tap(find.byKey(const ValueKey('fleet-vehicle-$_vehicleId')));
      await tester.pumpAndSettle();
      expect(find.textContaining(testCase.expectedReturnLabel), findsOneWidget);
      expect(find.textContaining(_employeeId), findsNothing);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('returned assignment note is localized without employee identifiers', (
    tester,
  ) async {
    const cases = [
      (
        locale: Locale('ar'),
        noteLabel: 'ملاحظة: ',
      ),
      (
        locale: Locale('en'),
        noteLabel: 'Note: ',
      ),
      (
        locale: Locale('fr'),
        noteLabel: 'Note: ',
      ),
    ];
    final returnedAssignment = {
      ..._assignment(employeeLabel: null),
      'returned_on': '2026-12-03',
      'odometer_end_km': 22,
      'condition_on_return': 'good',
      'note': 'Synthetic return condition note',
      'status': 'returned',
    };
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _vehiclesPath) {
        return _json({'vehicles': [_vehicle()]}, 200);
      }
      if (request.method == 'GET' && request.url.path == _vehiclePath) {
        return _json({'vehicle': _vehicle()}, 200);
      }
      if (request.method == 'GET' && request.url.path == _assignmentsPath) {
        return _json({'assignments': [returnedAssignment]}, 200);
      }
      if (request.method == 'GET' && request.url.path == _serviceRecordsPath) {
        return _json({'service_records': []}, 200);
      }
      if (request.method == 'GET' && request.url.path == _expenseRecordsPath) {
        return _json({'expense_records': []}, 200);
      }
      if (request.method == 'GET' && request.url.path == _historyPath) {
        return _json({'history': []}, 200);
      }
      return _json({'error': 'not_found'}, 404);
    });

    for (final testCase in cases) {
      await _mount(tester, client, locale: testCase.locale);
      await tester.tap(find.byKey(const ValueKey('fleet-vehicle-$_vehicleId')));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('${testCase.noteLabel}Synthetic return condition note'),
        findsOneWidget,
      );
      expect(find.textContaining(_employeeId), findsNothing);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('vehicle history shows localized server returned events in scope', (tester) async {
    http.Request? historyRequest;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _vehiclesPath) {
        return _json({'vehicles': [_vehicle()]}, 200);
      }
      if (request.method == 'GET' && request.url.path == _vehiclePath) {
        return _json({'vehicle': _vehicle()}, 200);
      }
      if (request.method == 'GET' && request.url.path == _assignmentsPath) {
        return _json({'assignments': []}, 200);
      }
      if (request.method == 'GET' && request.url.path == _serviceRecordsPath) {
        return _json({'service_records': []}, 200);
      }
      if (request.method == 'GET' && request.url.path == _expenseRecordsPath) {
        return _json({'expense_records': []}, 200);
      }
      if (request.method == 'GET' && request.url.path == _historyPath) {
        historyRequest = request;
        return _json({
          'history': [
            {
              'id': 77,
              'resource_type': 'assignment',
              'resource_id': '96000000-0000-4000-a000-000000000001',
              'action': 'assigned',
              'version': 1,
              'details': {'assigned_on': '2026-12-01'},
              'user_id': '98000000-0000-4000-a000-000000000001',
              'occurred_at': '2026-12-05T10:30:00Z',
            },
          ],
        }, 200);
      }
      return _json({'error': 'not_found'}, 404);
    });

    await _mount(tester, client);
    await tester.tap(find.byKey(const ValueKey('fleet-vehicle-$_vehicleId')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('History'));
    await tester.pumpAndSettle();

    expect(historyRequest, isNotNull);
    expect(historyRequest!.url.path, _historyPath);
    expect(historyRequest!.url.queryParameters, isEmpty);
    expect(find.text('Vehicle audit history'), findsOneWidget);
    expect(find.byKey(const ValueKey('fleet-history-77')), findsOneWidget);
    expect(find.text('Vehicle assignment · Assigned'), findsOneWidget);
    expect(find.textContaining('Version 1'), findsOneWidget);
    expect(find.textContaining('2026-12-05T10:30:00Z'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'empty vehicle history is localized in Arabic, English, and French',
    (tester) async {
      const cases = [
        (
          locale: Locale('ar'),
          historyTab: 'السجل',
          title: 'سجل تدقيق المركبة',
          empty: 'لا يوجد سجل تدقيق للمركبة.',
        ),
        (
          locale: Locale('en'),
          historyTab: 'History',
          title: 'Vehicle audit history',
          empty: 'No vehicle history recorded.',
        ),
        (
          locale: Locale('fr'),
          historyTab: 'Historique',
          title: 'Historique d’audit du véhicule',
          empty: 'Aucun historique du véhicule.',
        ),
      ];
      final client = MockClient((request) async {
        if (request.method == 'GET' && request.url.path == _vehiclesPath) {
          return _json({'vehicles': [_vehicle()]}, 200);
        }
        if (request.method == 'GET' && request.url.path == _vehiclePath) {
          return _json({'vehicle': _vehicle()}, 200);
        }
        if (request.method == 'GET' && request.url.path == _assignmentsPath) {
          return _json({'assignments': []}, 200);
        }
        if (request.method == 'GET' && request.url.path == _serviceRecordsPath) {
          return _json({'service_records': []}, 200);
        }
        if (request.method == 'GET' && request.url.path == _expenseRecordsPath) {
          return _json({'expense_records': []}, 200);
        }
        if (request.method == 'GET' && request.url.path == _historyPath) {
          return _json({'history': []}, 200);
        }
        return _json({'error': 'not_found'}, 404);
      });

      for (final testCase in cases) {
        await _mount(tester, client, locale: testCase.locale);
        await tester.tap(
          find.byKey(const ValueKey('fleet-vehicle-$_vehicleId')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text(testCase.historyTab));
        await tester.pumpAndSettle();

        expect(find.text(testCase.title), findsOneWidget);
        expect(find.text(testCase.empty), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets('summary history can retry after a transient read error', (
    tester,
  ) async {
    const cases = [
      (
        locale: Locale('en'),
        error: 'Fleet data could not be loaded or saved. Check the connection and retry.',
        retry: 'Retry',
        title: 'Vehicle · Updated',
        version: 'Version 2',
      ),
      (
        locale: Locale('ar'),
        error: 'تعذّر تحميل بيانات الأسطول أو حفظها. تحقق من الاتصال وحاول مجدداً.',
        retry: 'إعادة المحاولة',
        title: 'مركبة · حُدّث',
        version: 'الإصدار 2',
      ),
      (
        locale: Locale('fr'),
        error: 'Impossible de charger ou d’enregistrer la flotte. Vérifiez la connexion et réessayez.',
        retry: 'Réessayer',
        title: 'Véhicule · Mis à jour',
        version: 'Version 2',
      ),
    ];
    final historyRequests = <http.Request>[];
    Completer<http.Response>? retryResponse;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _vehiclesPath) {
        return _json({'error': 'forbidden'}, 403);
      }
      if (request.method == 'GET' && request.url.path == _summaryPath) {
        return _json({
          'currencies': [],
          'vehicles': [
            {
              'vehicle_id': _vehicleId,
              'status': 'active',
              'odometer_km': 12,
              'alerts': [],
            },
          ],
        }, 200);
      }
      if (request.method == 'GET' && request.url.path == _historyPath) {
        historyRequests.add(request);
        if (historyRequests.length == 1) {
          return _json({'error': 'service_unavailable'}, 503);
        }
        return retryResponse!.future;
      }
      return _json({'error': 'not_found'}, 404);
    });

    for (final testCase in cases) {
      historyRequests.clear();
      retryResponse = Completer<http.Response>();
      await _mount(tester, client, locale: testCase.locale);
      await tester.enterText(
        find.byKey(const ValueKey('fleet-summary-branch')),
        _branchId,
      );
      await tester.tap(find.byKey(const ValueKey('fleet-summary-load')));
      await tester.pumpAndSettle();
      final historyKey = ValueKey('fleet-summary-history-$_vehicleId');
      await tester.ensureVisible(find.byKey(historyKey));
      await tester.tap(find.byKey(historyKey));
      await tester.pumpAndSettle();

      expect(historyRequests, hasLength(1));
      expect(find.text(testCase.error), findsOneWidget);
      final retryButton = find.byKey(
        const ValueKey('fleet-review-history-retry'),
      );
      expect(retryButton, findsOneWidget);
      expect(
        find.descendant(of: retryButton, matching: find.text(testCase.retry)),
        findsOneWidget,
      );
      await tester.tap(retryButton);
      await tester.pump();

      expect(historyRequests, hasLength(2));
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.byKey(const ValueKey('fleet-review-history-retry')), findsNothing);
      retryResponse!.complete(
        _json({
          'history': [
            {
              'id': 92,
              'resource_type': 'vehicle',
              'resource_id': 'PRIVATE_RETRY_RESOURCE_ID',
              'action': 'updated',
              'version': 2,
              'details': {'private': 'PRIVATE_RETRY_DETAILS'},
              'user_id': 'PRIVATE_RETRY_USER_ID',
              'occurred_at': '2026-12-05T12:30:00Z',
            },
          ],
        }, 200),
      );
      await tester.pumpAndSettle();

      expect(historyRequests, hasLength(2));
      expect(find.text(testCase.title), findsOneWidget);
      expect(find.textContaining(testCase.version), findsOneWidget);
      expect(find.textContaining('2026-12-05T12:30:00Z'), findsOneWidget);
      expect(find.byKey(const ValueKey('fleet-review-history-retry')), findsNothing);
      expect(find.text('PRIVATE_RETRY_RESOURCE_ID'), findsNothing);
      expect(find.text('PRIVATE_RETRY_DETAILS'), findsNothing);
      expect(find.text('PRIVATE_RETRY_USER_ID'), findsNothing);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('review-only cross-branch history uses summary IDs directly', (tester) async {
    final requests = <http.Request>[];
    http.Request? summaryRequest;
    http.Request? historyRequest;
    final client = MockClient((request) async {
      requests.add(request);
      if (request.method == 'GET' && request.url.path == _vehiclesPath) {
        return _json({'error': 'forbidden'}, 403);
      }
      if (request.method == 'GET' && request.url.path == _summaryPath) {
        summaryRequest = request;
        return _json({
          'currencies': [],
          'vehicles': [
            {
              'vehicle_id': _vehicleId,
              'status': 'active',
              'odometer_km': 12,
              'alerts': [],
            },
          ],
        }, 200);
      }
      if (request.method == 'GET' && request.url.path == _historyPath) {
        historyRequest = request;
        return _json({
          'history': [
            {
              'id': 91,
              'resource_type': 'vehicle',
              'resource_id': 'PRIVATE_RESOURCE_ID',
              'action': 'updated',
              'version': 2,
              'details': {'private': 'PRIVATE_HISTORY_DETAILS'},
              'user_id': 'PRIVATE_USER_ID',
              'occurred_at': '2026-12-05T11:30:00Z',
            },
          ],
        }, 200);
      }
      return _json({'error': 'unexpected_route'}, 404);
    });

    await _mount(tester, client);
    await tester.enterText(
      find.byKey(const ValueKey('fleet-summary-branch')),
      _branchId,
    );
    await tester.tap(find.byKey(const ValueKey('fleet-summary-load')));
    await tester.pumpAndSettle();
    expect(summaryRequest!.url.queryParameters, {'branch_id': _branchId});
    final historyKey = ValueKey('fleet-summary-history-$_vehicleId');
    await tester.ensureVisible(find.byKey(historyKey));
    await tester.tap(find.byKey(historyKey));
    await tester.pumpAndSettle();

    expect(historyRequest, isNotNull);
    expect(historyRequest!.url.path, _historyPath);
    expect(historyRequest!.url.queryParameters, isEmpty);
    expect(requests.map((request) => request.url.path), [
      _vehiclesPath,
      _summaryPath,
      _historyPath,
    ]);
    expect(find.text('Vehicle · Updated'), findsOneWidget);
    expect(find.textContaining('Version 2'), findsOneWidget);
    expect(find.textContaining('2026-12-05T11:30:00Z'), findsOneWidget);
    expect(find.text('PRIVATE_RESOURCE_ID'), findsNothing);
    expect(find.text('PRIVATE_HISTORY_DETAILS'), findsNothing);
    expect(find.text('PRIVATE_USER_ID'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('same-scope fleet reader opens summary history without detail reads', (tester) async {
    final requests = <http.Request>[];
    http.Request? summaryRequest;
    final client = MockClient((request) async {
      requests.add(request);
      if (request.method == 'GET' && request.url.path == _vehiclesPath) {
        return _json({'vehicles': [_vehicle()]}, 200);
      }
      if (request.method == 'GET' && request.url.path == _summaryPath) {
        summaryRequest = request;
        return _json({
          'currencies': [],
          'vehicles': [
            {
              'vehicle_id': _vehicleId,
              'status': 'active',
              'odometer_km': 12,
              'alerts': [],
            },
          ],
        }, 200);
      }
      if (request.method == 'GET' && request.url.path == _historyPath) {
        return _json({'history': []}, 200);
      }
      return _json({'error': 'unexpected_route'}, 404);
    });

    await _mount(tester, client);
    await tester.enterText(
      find.byKey(const ValueKey('fleet-summary-branch')),
      _branchId,
    );
    await tester.tap(find.byKey(const ValueKey('fleet-summary-load')));
    await tester.pumpAndSettle();
    expect(summaryRequest!.url.queryParameters, {'branch_id': _branchId});
    final historyKey = ValueKey('fleet-summary-history-$_vehicleId');
    await tester.ensureVisible(find.byKey(historyKey));
    await tester.tap(find.byKey(historyKey));
    await tester.pumpAndSettle();

    expect(requests.map((request) => request.url.path), [
      _vehiclesPath,
      _summaryPath,
      _historyPath,
    ]);
    expect(find.text('No vehicle history recorded.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'empty fleet list and summary states are localized in Arabic, English, and French',
    (tester) async {
      const cases = [
        (
          locale: Locale('ar'),
          fleetTitle: 'أسطول المركبات',
          addVehicle: 'إضافة مركبة',
          listEmpty: 'لا توجد مركبات في نطاق صلاحياتك.',
          costsEmpty: 'لا توجد تكاليف في الفترة والنطاق المحددين.',
          summaryVehiclesEmpty: 'لا توجد مركبات في النطاق المحدد.',
        ),
        (
          locale: Locale('en'),
          fleetTitle: 'Fleet',
          addVehicle: 'Add vehicle',
          listEmpty: 'No vehicles are available in your access scope.',
          costsEmpty: 'No costs match this period and scope.',
          summaryVehiclesEmpty: 'No vehicles in this scope.',
        ),
        (
          locale: Locale('fr'),
          fleetTitle: 'Parc automobile',
          addVehicle: 'Ajouter un véhicule',
          listEmpty:
              'Aucun véhicule n’est disponible dans votre périmètre d’accès.',
          costsEmpty: 'Aucun coût pour cette période et ce périmètre.',
          summaryVehiclesEmpty: 'Aucun véhicule dans ce périmètre.',
        ),
      ];
      final client = MockClient((request) async {
        if (request.method == 'GET' && request.url.path == _vehiclesPath) {
          return _json({'vehicles': []}, 200);
        }
        if (request.method == 'GET' && request.url.path == _summaryPath) {
          return _json({'currencies': [], 'vehicles': []}, 200);
        }
        if (request.method == 'GET' && request.url.path == _historyPath) {
          return _json({'history': []}, 200);
        }
        return _json({'error': 'not_found'}, 404);
      });

      for (final testCase in cases) {
        await _mount(tester, client, locale: testCase.locale);
        expect(find.text(testCase.fleetTitle), findsOneWidget);
        expect(find.text(testCase.addVehicle), findsOneWidget);
        expect(find.text(testCase.listEmpty), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('fleet-summary-load')));
        await tester.pumpAndSettle();
        expect(find.text(testCase.costsEmpty), findsOneWidget);
        expect(find.text(testCase.summaryVehiclesEmpty), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets('branch-only fleet list renders only vehicles returned in scope', (tester) async {
    final listRequests = <http.Request>[];
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _vehiclesPath) {
        listRequests.add(request);
        return _json({'vehicles': [_vehicle()]}, 200);
      }
      if (request.method == 'GET' && request.url.path == _summaryPath) {
        return _json({'currencies': [], 'vehicles': []}, 200);
      }
      if (request.method == 'GET' && request.url.path == _historyPath) {
        return _json({'history': []}, 200);
      }
      return _json({'error': 'not_found'}, 404);
    });

    await _mount(tester, client, canManage: false);

    expect(listRequests, hasLength(1));
    // Branch-only authorization is enforced by the API/RLS. An omitted branch
    // filter must display the branch-visible rows returned by that contract.
    expect(listRequests.single.url.queryParameters, isEmpty);
    expect(find.byKey(const ValueKey('fleet-vehicle-$_vehicleId')), findsOneWidget);
    expect(find.text('Synthetic make Synthetic model'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'vehicle status filter sends only the selected supported status in AR EN FR',
    (tester) async {
      const cases = [
        (
          locale: Locale('ar'),
          label: 'حالة المركبة',
          all: 'كل الحالات',
          maintenance: 'صيانة',
          inactive: 'غير نشطة',
          empty: 'لا توجد مركبات بهذه الحالة في نطاق صلاحياتك.',
        ),
        (
          locale: Locale('en'),
          label: 'Vehicle status',
          all: 'All statuses',
          maintenance: 'Maintenance',
          inactive: 'Inactive',
          empty: 'No vehicles with this status are available in your access scope.',
        ),
        (
          locale: Locale('fr'),
          label: 'Statut du véhicule',
          all: 'Tous les statuts',
          maintenance: 'Entretien',
          inactive: 'Inactif',
          empty: 'Aucun véhicule avec ce statut n’est disponible dans votre périmètre d’accès.',
        ),
      ];
      for (final testCase in cases) {
        final listRequests = <http.Request>[];
        final maintenanceVehicle = {
          ..._vehicle(),
          'id': '94000000-0000-4000-a000-000000000002',
          'plate': 'SYN-MAINT',
          'status': 'maintenance',
        };
        final client = MockClient((request) async {
          if (request.method == 'GET' && request.url.path == _vehiclesPath) {
            listRequests.add(request);
            return switch (request.url.queryParameters['status']) {
              'maintenance' => _json({'vehicles': [maintenanceVehicle]}, 200),
              'inactive' => _json({'vehicles': []}, 200),
              _ => _json({'vehicles': [_vehicle(), maintenanceVehicle]}, 200),
            };
          }
          return _json({'error': 'not_found'}, 404);
        });

        await _mount(tester, client, locale: testCase.locale);
        expect(listRequests, hasLength(1));
        expect(listRequests.single.url.queryParameters, isEmpty);
        expect(find.text(testCase.label), findsOneWidget);
        expect(find.text(testCase.all), findsOneWidget);
        expect(find.byKey(const ValueKey('fleet-vehicle-$_vehicleId')), findsOneWidget);
        expect(
          find.byKey(const ValueKey('fleet-vehicle-94000000-0000-4000-a000-000000000002')),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const ValueKey('fleet-vehicle-status-filter')));
        await tester.pumpAndSettle();
        await tester.tap(find.text(testCase.maintenance).last);
        await tester.pumpAndSettle();
        expect(listRequests, hasLength(2));
        expect(listRequests.last.url.queryParameters, {'status': 'maintenance'});
        expect(find.byKey(const ValueKey('fleet-vehicle-$_vehicleId')), findsNothing);
        expect(
          find.byKey(const ValueKey('fleet-vehicle-94000000-0000-4000-a000-000000000002')),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const ValueKey('fleet-vehicle-status-filter')));
        await tester.pumpAndSettle();
        await tester.tap(find.text(testCase.inactive).last);
        await tester.pumpAndSettle();
        expect(listRequests, hasLength(3));
        expect(listRequests.last.url.queryParameters, {'status': 'inactive'});
        expect(find.text(testCase.empty), findsOneWidget);
        expect(find.byKey(const ValueKey('fleet-vehicle-$_vehicleId')), findsNothing);

        await tester.tap(find.byKey(const ValueKey('fleet-vehicle-status-filter')));
        await tester.pumpAndSettle();
        await tester.tap(find.text(testCase.all).last);
        await tester.pumpAndSettle();
        expect(listRequests, hasLength(4));
        expect(listRequests.last.url.queryParameters, isEmpty);
        expect(find.byKey(const ValueKey('fleet-vehicle-$_vehicleId')), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets('branch fleet reader sees reads but no mutation affordances', (tester) async {
    final capabilityRequests = <http.Request>[];
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _vehiclesPath) {
        return _json({'vehicles': [_vehicle()]}, 200);
      }
      if (request.method == 'GET' && request.url.path == _vehiclePath) {
        return _json({'vehicle': _vehicle()}, 200);
      }
      if (request.method == 'GET' && request.url.path == _assignmentsPath) {
        return _json({'assignments': [_assignment()]}, 200);
      }
      if (request.method == 'GET' && request.url.path == _serviceRecordsPath) {
        return _json({'service_records': []}, 200);
      }
      if (request.method == 'GET' && request.url.path == _expenseRecordsPath) {
        return _json({'expense_records': []}, 200);
      }
      if (request.method == 'GET' && request.url.path == _historyPath) {
        return _json({'history': []}, 200);
      }
      return _json({'error': 'unexpected_route'}, 404);
    });

    await _mount(
      tester,
      client,
      canManage: false,
      capabilityRequests: capabilityRequests,
    );

    expect(find.byKey(const ValueKey('fleet-vehicle-$_vehicleId')), findsOneWidget);
    expect(find.byKey(const ValueKey('fleet-add-vehicle')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('fleet-add-vehicle')));
    await tester.pumpAndSettle();
    expect(
      tester.widget<FilledButton>(find.byKey(const ValueKey('fleet-vehicle-save'))).onPressed,
      isNull,
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('fleet-vehicle-$_vehicleId')));
    await tester.pumpAndSettle();
    expect(find.text('Synthetic make Synthetic model'), findsOneWidget);
    expect(find.byKey(const ValueKey('fleet-add-assignment')), findsNothing);
    expect(find.byKey(const ValueKey('fleet-add-service')), findsNothing);
    expect(find.byKey(const ValueKey('fleet-add-expense')), findsNothing);
    expect(find.text('Return'), findsNothing);
    expect(capabilityRequests, hasLength(2));
    expect(capabilityRequests.first.url.queryParameters, isEmpty);
    expect(capabilityRequests.last.url.queryParameters, {'branch_id': _branchId});
    expect(tester.takeException(), isNull);
  });

  testWidgets('malformed capability response keeps all write controls hidden', (tester) async {
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _vehiclesPath) {
        return _json({'vehicles': [_vehicle()]}, 200);
      }
      if (request.method == 'GET' && request.url.path == _vehiclePath) {
        return _json({'vehicle': _vehicle()}, 200);
      }
      if (request.method == 'GET' && request.url.path == _assignmentsPath) {
        return _json({'assignments': [_assignment()]}, 200);
      }
      if (request.method == 'GET' && request.url.path == _serviceRecordsPath) {
        return _json({'service_records': []}, 200);
      }
      if (request.method == 'GET' && request.url.path == _expenseRecordsPath) {
        return _json({'expense_records': []}, 200);
      }
      if (request.method == 'GET' && request.url.path == _historyPath) {
        return _json({'history': []}, 200);
      }
      return _json({'error': 'unexpected_route'}, 404);
    });

    await _mount(tester, client, malformedCapability: true);

    expect(find.byKey(const ValueKey('fleet-add-vehicle')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('fleet-add-vehicle')));
    await tester.pumpAndSettle();
    expect(
      tester.widget<FilledButton>(find.byKey(const ValueKey('fleet-vehicle-save'))).onPressed,
      isNull,
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('fleet-vehicle-$_vehicleId')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('fleet-add-assignment')), findsNothing);
    expect(find.byKey(const ValueKey('fleet-add-service')), findsNothing);
    expect(find.byKey(const ValueKey('fleet-add-expense')), findsNothing);
    expect(find.text('Return'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('capability endpoint denial fails closed for vehicle writes', (tester) async {
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _vehiclesPath) {
        return _json({'vehicles': [_vehicle()]}, 200);
      }
      if (request.method == 'GET' && request.url.path == _vehiclePath) {
        return _json({'vehicle': _vehicle()}, 200);
      }
      if (request.method == 'GET' && request.url.path == _assignmentsPath) {
        return _json({'assignments': [_assignment()]}, 200);
      }
      if (request.method == 'GET' && request.url.path == _serviceRecordsPath) {
        return _json({'service_records': []}, 200);
      }
      if (request.method == 'GET' && request.url.path == _expenseRecordsPath) {
        return _json({'expense_records': []}, 200);
      }
      if (request.method == 'GET' && request.url.path == _historyPath) {
        return _json({'history': []}, 200);
      }
      return _json({'error': 'unexpected_route'}, 404);
    });

    await _mount(tester, client, forbiddenCapability: true);

    expect(find.byKey(const ValueKey('fleet-add-vehicle')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('fleet-add-vehicle')));
    await tester.pumpAndSettle();
    expect(
      tester.widget<FilledButton>(find.byKey(const ValueKey('fleet-vehicle-save'))).onPressed,
      isNull,
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('fleet-vehicle-$_vehicleId')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('fleet-add-assignment')), findsNothing);
    expect(find.byKey(const ValueKey('fleet-add-service')), findsNothing);
    expect(find.byKey(const ValueKey('fleet-add-expense')), findsNothing);
    expect(find.text('Return'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('403 fleet list read shows localized denial and no stale controls', (tester) async {
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _vehiclesPath) {
        return _json({'error': 'forbidden'}, 403);
      }
      return _json({'error': 'unexpected_route'}, 404);
    });

    await _mount(tester, client);

    expect(find.text('You do not have access to fleet records.'), findsOneWidget);
    expect(find.byKey(const ValueKey('fleet-add-vehicle')), findsNothing);
    expect(find.byKey(const ValueKey('fleet-vehicle-$_vehicleId')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('403 vehicle detail read clears prior list data and stops child reads', (tester) async {
    final requests = <String>[];
    final client = MockClient((request) async {
      requests.add('${request.method} ${request.url.path}');
      if (request.method == 'GET' && request.url.path == _vehiclesPath) {
        return _json({'vehicles': [_vehicle()]}, 200);
      }
      if (request.method == 'GET' && request.url.path == _vehiclePath) {
        return _json({'error': 'forbidden'}, 403);
      }
      return _json({'error': 'unexpected_route'}, 404);
    });

    await _mount(tester, client);
    await tester.tap(find.byKey(const ValueKey('fleet-vehicle-$_vehicleId')));
    await tester.pumpAndSettle();

    expect(find.text('You do not have access to fleet records.'), findsOneWidget);
    expect(find.byKey(const ValueKey('fleet-add-assignment')), findsNothing);
    expect(find.byKey(const ValueKey('fleet-add-service')), findsNothing);
    expect(find.byKey(const ValueKey('fleet-add-expense')), findsNothing);
    expect(requests, ['GET $_vehiclesPath', 'GET $_vehiclePath']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('service form exposes service types, not fuel expense types', (tester) async {
    http.Request? serviceRequest;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _vehiclesPath) {
        return _json({'vehicles': [_vehicle()]}, 200);
      }
      if (request.method == 'GET' && request.url.path == _vehiclePath) {
        return _json({'vehicle': _vehicle()}, 200);
      }
      if (request.method == 'GET' && request.url.path == _assignmentsPath) {
        return _json({'assignments': []}, 200);
      }
      if (request.method == 'GET' && request.url.path == _serviceRecordsPath) {
        return _json({'service_records': []}, 200);
      }
      if (request.method == 'GET' && request.url.path == _expenseRecordsPath) {
        return _json({'expense_records': []}, 200);
      }
      if (request.method == 'POST' && request.url.path == _serviceRecordsPath) {
        serviceRequest = request;
        return _json({'service_record': <String, Object?>{}}, 201);
      }
      if (request.method == 'GET' && request.url.path == _historyPath) {
        return _json({'history': []}, 200);
      }
      return _json({'error': 'not_found'}, 404);
    });

    await _mount(tester, client);
    await tester.tap(find.byKey(const ValueKey('fleet-vehicle-$_vehicleId')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Service'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('fleet-add-service')));
    await tester.pumpAndSettle();

    expect(find.text('Fuel'), findsNothing);
    expect(find.text('Record fuel purchases as vehicle expenses.'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('fleet-service-type')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Inspection').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('fleet-service-status')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Completed').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('fleet-service-date')), '2026-12-05');
    await tester.enterText(find.byKey(const ValueKey('fleet-service-odometer')), '100');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(serviceRequest, isNotNull);
    expect(serviceRequest!.headers['if-match'], '4');
    expect(serviceRequest!.headers['x-operation-id'], isNotEmpty);
    final body = jsonDecode(serviceRequest!.body) as Map<String, dynamic>;
    expect(body['service_type'], 'inspection');
    expect(body['status'], 'completed');
    expect(body['scheduled_on'], '2026-12-05');
    expect(body['odometer_km'], 100);
    expect(body.containsKey('expense_type'), isFalse);
    expect(body.containsKey('amount'), isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('fuel is created as an expense with amount and currency', (tester) async {
    http.Request? expenseRequest;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _vehiclesPath) {
        return _json({'vehicles': [_vehicle()]}, 200);
      }
      if (request.method == 'GET' && request.url.path == _vehiclePath) {
        return _json({'vehicle': _vehicle()}, 200);
      }
      if (request.method == 'GET' && request.url.path == _assignmentsPath) {
        return _json({'assignments': []}, 200);
      }
      if (request.method == 'GET' && request.url.path == _serviceRecordsPath) {
        return _json({'service_records': []}, 200);
      }
      if (request.method == 'GET' && request.url.path == _expenseRecordsPath) {
        return _json({'expense_records': []}, 200);
      }
      if (request.method == 'POST' && request.url.path == _expenseRecordsPath) {
        expenseRequest = request;
        return _json({'expense_record': <String, Object?>{}}, 201);
      }
      if (request.method == 'GET' && request.url.path == _historyPath) {
        return _json({'history': []}, 200);
      }
      return _json({'error': 'not_found'}, 404);
    });

    await _mount(tester, client);
    await tester.tap(find.byKey(const ValueKey('fleet-vehicle-$_vehicleId')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Expenses'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('fleet-add-expense')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('fleet-expense-type')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Fuel').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('fleet-expense-date')), '2026-12-05');
    await tester.enterText(find.byKey(const ValueKey('fleet-expense-amount')), '12.50');
    await tester.enterText(find.byKey(const ValueKey('fleet-expense-currency')), 'usd');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(expenseRequest, isNotNull);
    expect(expenseRequest!.headers['if-match'], '4');
    expect(expenseRequest!.headers['x-operation-id'], isNotEmpty);
    final body = jsonDecode(expenseRequest!.body) as Map<String, dynamic>;
    expect(body['expense_type'], 'fuel');
    expect(body['occurred_on'], '2026-12-05');
    expect(body['amount'], '12.50');
    expect(body['currency'], 'USD');
    expect(body.containsKey('service_type'), isFalse);
    expect(body.containsKey('status'), isFalse);
    expect(body.containsKey('cost'), isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('service and expense correction links are localized without IDs', (
    tester,
  ) async {
    const cases = [
      (
        locale: Locale('ar'),
        serviceTab: 'الخدمة',
        expenseTab: 'المصروفات',
        label: 'تصحيح لسجل سابق',
      ),
      (
        locale: Locale('en'),
        serviceTab: 'Service',
        expenseTab: 'Expenses',
        label: 'Correction of a prior record',
      ),
      (
        locale: Locale('fr'),
        serviceTab: 'Entretien',
        expenseTab: 'Dépenses',
        label: 'Correction d’un dossier antérieur',
      ),
    ];
    final serviceRecord = {
      'id': '98000000-0000-4000-a000-000000000001',
      'vehicle_id': _vehicleId,
      'service_type': 'maintenance',
      'status': 'completed',
      'scheduled_on': '2026-12-01',
      'completed_on': '2026-12-01',
      'due_on': null,
      'vendor': null,
      'reference': null,
      'odometer_km': 12,
      'cost': '50.00',
      'currency': 'USD',
      'corrects_record_id': 'PRIVATE_SERVICE_RECORD_ID',
    };
    final expenseRecord = {
      'id': '99000000-0000-4000-a000-000000000001',
      'vehicle_id': _vehicleId,
      'expense_type': 'fuel',
      'occurred_on': '2026-12-01',
      'vendor': null,
      'reference': null,
      'odometer_km': 12,
      'amount': '12.50',
      'currency': 'USD',
      'corrects_record_id': 'PRIVATE_EXPENSE_RECORD_ID',
    };
    final serviceNullLink = {
      ...serviceRecord,
      'id': '98000000-0000-4000-a000-000000000002',
      'corrects_record_id': null,
    };
    final serviceAbsentLink = {
      ...serviceRecord,
      'id': '98000000-0000-4000-a000-000000000003',
    }..remove('corrects_record_id');
    final expenseNullLink = {
      ...expenseRecord,
      'id': '99000000-0000-4000-a000-000000000002',
      'corrects_record_id': null,
    };
    final expenseAbsentLink = {
      ...expenseRecord,
      'id': '99000000-0000-4000-a000-000000000003',
    }..remove('corrects_record_id');
    var includeCorrectionRows = true;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _vehiclesPath) {
        return _json({'vehicles': [_vehicle()]}, 200);
      }
      if (request.method == 'GET' && request.url.path == _vehiclePath) {
        return _json({'vehicle': _vehicle()}, 200);
      }
      if (request.method == 'GET' && request.url.path == _assignmentsPath) {
        return _json({'assignments': []}, 200);
      }
      if (request.method == 'GET' && request.url.path == _serviceRecordsPath) {
        return _json({
          'service_records': includeCorrectionRows
              ? [serviceRecord]
              : [serviceNullLink, serviceAbsentLink],
        }, 200);
      }
      if (request.method == 'GET' && request.url.path == _expenseRecordsPath) {
        return _json({
          'expense_records': includeCorrectionRows
              ? [expenseRecord]
              : [expenseNullLink, expenseAbsentLink],
        }, 200);
      }
      if (request.method == 'GET' && request.url.path == _historyPath) {
        return _json({'history': []}, 200);
      }
      return _json({'error': 'not_found'}, 404);
    });

    for (final testCase in cases) {
      includeCorrectionRows = true;
      await _mount(tester, client, locale: testCase.locale);
      await tester.tap(find.byKey(const ValueKey('fleet-vehicle-$_vehicleId')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(testCase.serviceTab));
      await tester.pumpAndSettle();
      expect(find.textContaining(testCase.label), findsOneWidget);
      expect(find.textContaining('PRIVATE_SERVICE_RECORD_ID'), findsNothing);
      expect(find.textContaining('PRIVATE_EXPENSE_RECORD_ID'), findsNothing);

      await tester.tap(find.text(testCase.expenseTab));
      await tester.pumpAndSettle();
      expect(find.textContaining(testCase.label), findsOneWidget);
      expect(find.textContaining('PRIVATE_SERVICE_RECORD_ID'), findsNothing);
      expect(find.textContaining('PRIVATE_EXPENSE_RECORD_ID'), findsNothing);

      includeCorrectionRows = false;
      await tester.tap(
        find.descendant(
          of: find.byType(Dialog).last,
          matching: find.byIcon(Icons.refresh),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining(testCase.label), findsNothing);
      expect(find.textContaining('PRIVATE_SERVICE_RECORD_ID'), findsNothing);
      expect(find.textContaining('PRIVATE_EXPENSE_RECORD_ID'), findsNothing);
      await tester.tap(find.text(testCase.serviceTab));
      await tester.pumpAndSettle();
      expect(find.textContaining(testCase.label), findsNothing);
      expect(find.textContaining('PRIVATE_SERVICE_RECORD_ID'), findsNothing);
      expect(find.textContaining('PRIVATE_EXPENSE_RECORD_ID'), findsNothing);
      await tester.tap(find.text(testCase.expenseTab));
      await tester.pumpAndSettle();
      expect(find.textContaining(testCase.label), findsNothing);
      expect(find.textContaining('PRIVATE_SERVICE_RECORD_ID'), findsNothing);
      expect(find.textContaining('PRIVATE_EXPENSE_RECORD_ID'), findsNothing);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('prior service and expense rows show they were corrected', (
    tester,
  ) async {
    const cases = [
      (
        locale: Locale('ar'),
        serviceTab: 'الخدمة',
        expenseTab: 'المصروفات',
        correctionLabel: 'تصحيح لسجل سابق',
        correctedLabel: 'تم تصحيحه بسجل آخر',
      ),
      (
        locale: Locale('en'),
        serviceTab: 'Service',
        expenseTab: 'Expenses',
        correctionLabel: 'Correction of a prior record',
        correctedLabel: 'Corrected by another record',
      ),
      (
        locale: Locale('fr'),
        serviceTab: 'Entretien',
        expenseTab: 'Dépenses',
        correctionLabel: 'Correction d’un dossier antérieur',
        correctedLabel: 'Corrigé par un autre dossier',
      ),
    ];
    const serviceParentId = 'PRIVATE_SERVICE_PARENT_ID';
    const serviceCorrectionId = 'PRIVATE_SERVICE_CORRECTION_ID';
    const expenseParentId = 'PRIVATE_EXPENSE_PARENT_ID';
    const expenseCorrectionId = 'PRIVATE_EXPENSE_CORRECTION_ID';
    final serviceParent = {
      'id': serviceParentId,
      'vehicle_id': _vehicleId,
      'service_type': 'maintenance',
      'status': 'completed',
      'scheduled_on': '2026-12-01',
      'completed_on': '2026-12-01',
      'due_on': null,
      'vendor': null,
      'reference': null,
      'odometer_km': 12,
      'cost': '50.00',
      'currency': 'USD',
      'corrects_record_id': null,
    };
    final serviceCorrection = {
      ...serviceParent,
      'id': serviceCorrectionId,
      'corrects_record_id': serviceParentId,
    };
    final expenseParent = {
      'id': expenseParentId,
      'vehicle_id': _vehicleId,
      'expense_type': 'fuel',
      'occurred_on': '2026-12-01',
      'vendor': null,
      'reference': null,
      'odometer_km': 12,
      'amount': '12.50',
      'currency': 'USD',
      'corrects_record_id': null,
    };
    final expenseCorrection = {
      ...expenseParent,
      'id': expenseCorrectionId,
      'corrects_record_id': expenseParentId,
    };
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _vehiclesPath) {
        return _json({'vehicles': [_vehicle()]}, 200);
      }
      if (request.method == 'GET' && request.url.path == _vehiclePath) {
        return _json({'vehicle': _vehicle()}, 200);
      }
      if (request.method == 'GET' && request.url.path == _assignmentsPath) {
        return _json({'assignments': []}, 200);
      }
      if (request.method == 'GET' && request.url.path == _serviceRecordsPath) {
        return _json({'service_records': [serviceParent, serviceCorrection]}, 200);
      }
      if (request.method == 'GET' && request.url.path == _expenseRecordsPath) {
        return _json({'expense_records': [expenseParent, expenseCorrection]}, 200);
      }
      if (request.method == 'GET' && request.url.path == _historyPath) {
        return _json({'history': []}, 200);
      }
      return _json({'error': 'not_found'}, 404);
    });

    for (final testCase in cases) {
      await _mount(tester, client, locale: testCase.locale);
      await tester.tap(find.byKey(const ValueKey('fleet-vehicle-$_vehicleId')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(testCase.serviceTab));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byKey(ValueKey('fleet-service-record-$serviceParentId')),
          matching: find.textContaining(testCase.correctedLabel),
        ),
        findsOneWidget,
      );
      expect(find.textContaining(testCase.correctionLabel), findsOneWidget);
      expect(find.textContaining(serviceParentId), findsNothing);
      expect(find.textContaining(serviceCorrectionId), findsNothing);
      expect(find.textContaining(expenseParentId), findsNothing);
      expect(find.textContaining(expenseCorrectionId), findsNothing);

      await tester.tap(find.text(testCase.expenseTab));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byKey(ValueKey('fleet-expense-record-$expenseParentId')),
          matching: find.textContaining(testCase.correctedLabel),
        ),
        findsOneWidget,
      );
      expect(find.textContaining(testCase.correctionLabel), findsOneWidget);
      expect(find.textContaining(expenseParentId), findsNothing);
      expect(find.textContaining(expenseCorrectionId), findsNothing);
      expect(find.textContaining(serviceParentId), findsNothing);
      expect(find.textContaining(serviceCorrectionId), findsNothing);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('service and expense notes render in vehicle detail locales', (
    tester,
  ) async {
    const cases = [
      (
        locale: Locale('ar'),
        serviceTab: 'الخدمة',
        expenseTab: 'المصروفات',
        noteLabel: 'ملاحظة: ',
      ),
      (
        locale: Locale('en'),
        serviceTab: 'Service',
        expenseTab: 'Expenses',
        noteLabel: 'Note: ',
      ),
      (
        locale: Locale('fr'),
        serviceTab: 'Entretien',
        expenseTab: 'Dépenses',
        noteLabel: 'Note: ',
      ),
    ];
    final serviceRecord = {
      'id': '98000000-0000-4000-a000-000000000011',
      'vehicle_id': _vehicleId,
      'service_type': 'maintenance',
      'status': 'completed',
      'scheduled_on': '2026-12-01',
      'completed_on': null,
      'due_on': null,
      'vendor': null,
      'reference': null,
      'odometer_km': 12,
      'cost': null,
      'currency': null,
      'note': 'Synthetic service note',
      'corrects_record_id': null,
    };
    final expenseRecord = {
      'id': '99000000-0000-4000-a000-000000000011',
      'vehicle_id': _vehicleId,
      'expense_type': 'fuel',
      'occurred_on': '2026-12-01',
      'vendor': null,
      'reference': null,
      'odometer_km': 12,
      'amount': '12.50',
      'currency': 'USD',
      'note': 'Synthetic expense note',
      'corrects_record_id': null,
    };
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _vehiclesPath) {
        return _json({'vehicles': [_vehicle()]}, 200);
      }
      if (request.method == 'GET' && request.url.path == _vehiclePath) {
        return _json({'vehicle': _vehicle()}, 200);
      }
      if (request.method == 'GET' && request.url.path == _assignmentsPath) {
        return _json({'assignments': []}, 200);
      }
      if (request.method == 'GET' && request.url.path == _serviceRecordsPath) {
        return _json({'service_records': [serviceRecord]}, 200);
      }
      if (request.method == 'GET' && request.url.path == _expenseRecordsPath) {
        return _json({'expense_records': [expenseRecord]}, 200);
      }
      if (request.method == 'GET' && request.url.path == _historyPath) {
        return _json({'history': []}, 200);
      }
      return _json({'error': 'not_found'}, 404);
    });

    for (final testCase in cases) {
      await _mount(tester, client, locale: testCase.locale);
      expect(find.textContaining('Synthetic service note'), findsNothing);
      expect(find.textContaining('Synthetic expense note'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('fleet-vehicle-$_vehicleId')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(testCase.serviceTab));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('${testCase.noteLabel}Synthetic service note'),
        findsOneWidget,
      );
      expect(find.textContaining('Synthetic expense note'), findsNothing);

      await tester.tap(find.text(testCase.expenseTab));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('${testCase.noteLabel}Synthetic expense note'),
        findsOneWidget,
      );
      expect(find.textContaining('Synthetic service note'), findsNothing);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('service attachment count is localized without showing opaque IDs', (
    tester,
  ) async {
    const cases = [
      (
        locale: Locale('ar'),
        serviceTab: 'الخدمة',
        attachmentLabel: 'المرفقات (2)',
      ),
      (
        locale: Locale('en'),
        serviceTab: 'Service',
        attachmentLabel: 'Attachments (2)',
      ),
      (
        locale: Locale('fr'),
        serviceTab: 'Entretien',
        attachmentLabel: 'Pièces jointes (2)',
      ),
    ];
    const attachmentIdOne = 'a1000000-0000-4000-a000-000000000001';
    const attachmentIdTwo = 'a1000000-0000-4000-a000-000000000002';
    final serviceRecord = {
      'id': '98000000-0000-4000-a000-000000000012',
      'vehicle_id': _vehicleId,
      'service_type': 'maintenance',
      'status': 'completed',
      'scheduled_on': '2026-12-01',
      'completed_on': null,
      'due_on': null,
      'vendor': null,
      'reference': null,
      'odometer_km': 12,
      'cost': null,
      'currency': null,
      'note': null,
      'attachment_refs': [attachmentIdOne, attachmentIdTwo],
      'corrects_record_id': null,
    };
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _vehiclesPath) {
        return _json({'vehicles': [_vehicle()]}, 200);
      }
      if (request.method == 'GET' && request.url.path == _vehiclePath) {
        return _json({'vehicle': _vehicle()}, 200);
      }
      if (request.method == 'GET' && request.url.path == _assignmentsPath) {
        return _json({'assignments': []}, 200);
      }
      if (request.method == 'GET' && request.url.path == _serviceRecordsPath) {
        return _json({'service_records': [serviceRecord]}, 200);
      }
      if (request.method == 'GET' && request.url.path == _expenseRecordsPath) {
        return _json({'expense_records': []}, 200);
      }
      if (request.method == 'GET' && request.url.path == _historyPath) {
        return _json({'history': []}, 200);
      }
      return _json({'error': 'not_found'}, 404);
    });

    for (final testCase in cases) {
      await _mount(tester, client, locale: testCase.locale);
      await tester.tap(find.byKey(const ValueKey('fleet-vehicle-$_vehicleId')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(testCase.serviceTab));
      await tester.pumpAndSettle();
      final serviceRow = find.byKey(
        const ValueKey('fleet-service-record-98000000-0000-4000-a000-000000000012'),
      );
      expect(
        find.descendant(of: serviceRow, matching: find.textContaining(testCase.attachmentLabel)),
        findsOneWidget,
      );
      expect(find.textContaining(attachmentIdOne), findsNothing);
      expect(find.textContaining(attachmentIdTwo), findsNothing);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('expense attachment count is localized without showing opaque IDs', (
    tester,
  ) async {
    const cases = [
      (
        locale: Locale('ar'),
        expenseTab: 'المصروفات',
        attachmentLabel: 'المرفقات (2)',
      ),
      (
        locale: Locale('en'),
        expenseTab: 'Expenses',
        attachmentLabel: 'Attachments (2)',
      ),
      (
        locale: Locale('fr'),
        expenseTab: 'Dépenses',
        attachmentLabel: 'Pièces jointes (2)',
      ),
    ];
    const attachmentIdOne = 'a2000000-0000-4000-a000-000000000001';
    const attachmentIdTwo = 'a2000000-0000-4000-a000-000000000002';
    final expenseRecord = {
      'id': '99000000-0000-4000-a000-000000000012',
      'vehicle_id': _vehicleId,
      'expense_type': 'fuel',
      'occurred_on': '2026-12-01',
      'vendor': null,
      'reference': null,
      'odometer_km': 12,
      'amount': '12.50',
      'currency': 'USD',
      'note': null,
      'attachment_refs': [attachmentIdOne, attachmentIdTwo],
      'attachment_content': 'PRIVATE_ATTACHMENT_CONTENT_SENTINEL',
      'corrects_record_id': null,
    };
    final emptyAttachmentExpense = {
      ...expenseRecord,
      'id': '99000000-0000-4000-a000-000000000013',
      'attachment_refs': <String>[],
    };
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _vehiclesPath) {
        return _json({'vehicles': [_vehicle()]}, 200);
      }
      if (request.method == 'GET' && request.url.path == _vehiclePath) {
        return _json({'vehicle': _vehicle()}, 200);
      }
      if (request.method == 'GET' && request.url.path == _assignmentsPath) {
        return _json({'assignments': []}, 200);
      }
      if (request.method == 'GET' && request.url.path == _serviceRecordsPath) {
        return _json({'service_records': []}, 200);
      }
      if (request.method == 'GET' && request.url.path == _expenseRecordsPath) {
        return _json({'expense_records': [expenseRecord, emptyAttachmentExpense]}, 200);
      }
      if (request.method == 'GET' && request.url.path == _historyPath) {
        return _json({'history': []}, 200);
      }
      return _json({'error': 'not_found'}, 404);
    });

    for (final testCase in cases) {
      await _mount(tester, client, locale: testCase.locale);
      await tester.tap(find.byKey(const ValueKey('fleet-vehicle-$_vehicleId')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(testCase.expenseTab));
      await tester.pumpAndSettle();
      final expenseRow = find.byKey(
        const ValueKey('fleet-expense-record-99000000-0000-4000-a000-000000000012'),
      );
      expect(
        find.descendant(of: expenseRow, matching: find.textContaining(testCase.attachmentLabel)),
        findsOneWidget,
      );
      final emptyExpenseRow = find.byKey(
        const ValueKey('fleet-expense-record-99000000-0000-4000-a000-000000000013'),
      );
      expect(
        find.descendant(
          of: emptyExpenseRow,
          matching: find.textContaining('Attachments'),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: emptyExpenseRow,
          matching: find.textContaining('Pièces jointes'),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: emptyExpenseRow,
          matching: find.textContaining('المرفقات'),
        ),
        findsNothing,
      );
      expect(find.textContaining(attachmentIdOne), findsNothing);
      expect(find.textContaining(attachmentIdTwo), findsNothing);
      expect(find.textContaining('PRIVATE_ATTACHMENT_CONTENT_SENTINEL'), findsNothing);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('summary uses filters and localizes per-currency totals and alerts', (tester) async {
    final reportRequests = <http.Request>[];
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _vehiclesPath) {
        return _json({'vehicles': [_vehicle()]}, 200);
      }
      if (request.method == 'GET' && request.url.path == _summaryPath) {
        reportRequests.add(request);
        return _json({
          'currencies': [
            {
              'currency': 'LBP',
              'service_cost': '90.00',
              'expense_cost': '15.00',
              'vehicle_count': 1,
            },
            {
              'currency': 'USD',
              'service_cost': '10.00',
              'expense_cost': '2.50',
              'vehicle_count': 1,
            },
          ],
          'vehicles': [
            {
              'vehicle_id': _vehicleId,
              'status': 'active',
              'odometer_km': 12,
              'alerts': ['license_expiry', 'insurance_expiry', 'service_due'],
            },
          ],
        }, 200);
      }
      if (request.method == 'GET' && request.url.path == _historyPath) {
        return _json({'history': []}, 200);
      }
      return _json({'error': 'not_found'}, 404);
    });

    for (final locale in const [
      Locale('en'),
      Locale('ar'),
      Locale('fr'),
    ]) {
      await _mount(tester, client, locale: locale);
      await tester.enterText(
        find.byKey(const ValueKey('fleet-summary-from')),
        '2026-12-01',
      );
      await tester.enterText(
        find.byKey(const ValueKey('fleet-summary-to')),
        '2026-12-31',
      );
      await tester.enterText(
        find.byKey(const ValueKey('fleet-summary-branch')),
        _branchId,
      );
      await tester.tap(find.byKey(const ValueKey('fleet-summary-load')));
      await tester.pumpAndSettle();

      expect(reportRequests.last.url.queryParameters, {
        'from': '2026-12-01',
        'to': '2026-12-31',
        'branch_id': _branchId,
      });
      expect(find.textContaining('90.00 LBP'), findsOneWidget);
      expect(find.textContaining('15.00 LBP'), findsOneWidget);
      expect(find.textContaining('10.00 USD'), findsOneWidget);
      expect(find.textContaining('2.50 USD'), findsOneWidget);
      expect(
        find.text(
          switch (locale.languageCode) {
            'ar' => 'تعرض التكاليف منفصلة لكل عملة، دون تحويل أو جمع بين العملات.',
            'fr' => 'Les coûts restent regroupés par devise, sans conversion ni total entre devises.',
            _ => 'Costs stay grouped by currency, with no conversion or cross-currency total.',
          },
        ),
        findsOneWidget,
      );
      expect(find.textContaining('105.00'), findsNothing);
      if (locale.languageCode == 'en') {
        expect(find.text('Totals by currency'), findsOneWidget);
        expect(find.textContaining('Service: 90.00 LBP'), findsOneWidget);
        expect(find.textContaining('Expenses: 15.00 LBP'), findsOneWidget);
        expect(find.text('License expiry due within 30 days or already due'), findsOneWidget);
        expect(find.text('Insurance expiry due within 30 days or already due'), findsOneWidget);
        expect(find.text('Scheduled service due within 30 days or overdue'), findsOneWidget);
      } else if (locale.languageCode == 'ar') {
        expect(find.text('الإجماليات حسب العملة'), findsOneWidget);
        expect(find.textContaining('الخدمة: 90.00 LBP'), findsOneWidget);
        expect(find.textContaining('المصروفات: 15.00 LBP'), findsOneWidget);
        expect(find.text('انتهاء الترخيص خلال 30 يوماً أو أقل'), findsOneWidget);
        expect(find.text('انتهاء التأمين خلال 30 يوماً أو أقل'), findsOneWidget);
        expect(find.text('موعد الصيانة المجدول خلال 30 يوماً أو أقل'), findsOneWidget);
      } else {
        expect(find.text('Totaux par devise'), findsOneWidget);
        expect(find.textContaining('Entretien: 90.00 LBP'), findsOneWidget);
        expect(find.textContaining('Dépenses: 15.00 LBP'), findsOneWidget);
        expect(find.text('Expiration du permis dans les 30 jours ou dépassée'), findsOneWidget);
        expect(find.text('Expiration de l’assurance dans les 30 jours ou dépassée'), findsOneWidget);
        expect(find.text('Entretien planifié dans les 30 jours ou en retard'), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets(
    'manager can update versioned vehicle and optional expiry fields in AR EN FR',
    (tester) async {
      const oldLicense = '2030-04-30';
      const newLicense = '2032-06-30';
      const oldInsurance = '2031-05-31';
      const cases = [
        (
          locale: Locale('ar'),
          factsTab: 'بيانات المركبة',
          editLabel: 'تعديل المركبة',
          branchLabel: 'نطاق الفرع (ثابت)',
          yearLabel: 'سنة الصنع (اختياري)',
          plateLabel: 'لوحة التسجيل',
          acquiredLabel: 'تاريخ الاقتناء',
          licenseLabel: 'انتهاء الترخيص (اختياري)',
          insuranceLabel: 'انتهاء التأمين (اختياري)',
          licenseFact: 'انتهاء الترخيص المسجل',
        ),
        (
          locale: Locale('en'),
          factsTab: 'Vehicle facts',
          editLabel: 'Edit vehicle',
          branchLabel: 'Branch scope (fixed)',
          yearLabel: 'Year (optional)',
          plateLabel: 'Plate',
          acquiredLabel: 'Acquired on',
          licenseLabel: 'License expiry (optional)',
          insuranceLabel: 'Insurance expiry (optional)',
          licenseFact: 'Recorded license expiry',
        ),
        (
          locale: Locale('fr'),
          factsTab: 'Fiche véhicule',
          editLabel: 'Modifier le véhicule',
          branchLabel: 'Périmètre de succursale (fixe)',
          yearLabel: 'Année (facultatif)',
          plateLabel: 'Immatriculation',
          acquiredLabel: 'Acquis le',
          licenseLabel: 'Expiration du permis (facultatif)',
          insuranceLabel: 'Expiration de l’assurance (facultatif)',
          licenseFact: 'Expiration du permis enregistrée',
        ),
      ];

      for (final testCase in cases) {
        Map<String, dynamic> currentVehicle = _vehicle(version: 6)
          ..['year'] = 2022
          ..['vin'] = 'SYNTHETIC-VIN-001'
          ..['plate'] = 'SYN-EDIT'
          ..['acquired_on'] = '2024-02-29'
          ..['license_expires_on'] = oldLicense
          ..['insurance_expires_on'] = oldInsurance;
        final patches = <http.Request>[];
        final capabilityRequests = <http.Request>[];
        final client = MockClient((request) async {
          if (request.method == 'GET' && request.url.path == _vehiclesPath) {
            return _json({'vehicles': [currentVehicle]}, 200);
          }
          if (request.method == 'GET' && request.url.path == _vehiclePath) {
            return _json({'vehicle': currentVehicle}, 200);
          }
          if (request.method == 'PATCH' && request.url.path == _vehiclePath) {
            patches.add(request);
            if (patches.length == 1) {
              return _json({'error': 'service_unavailable'}, 503);
            }
            final fields = Map<String, dynamic>.from(
              jsonDecode(request.body) as Map,
            );
            currentVehicle = {...currentVehicle, ...fields, 'version': 7};
            return _json({'vehicle': currentVehicle}, 200);
          }
          if (request.method == 'GET' && request.url.path == _assignmentsPath) {
            return _json({'assignments': []}, 200);
          }
          if (request.method == 'GET' && request.url.path == _serviceRecordsPath) {
            return _json({'service_records': []}, 200);
          }
          if (request.method == 'GET' && request.url.path == _expenseRecordsPath) {
            return _json({'expense_records': []}, 200);
          }
          if (request.method == 'GET' && request.url.path == _historyPath) {
            return _json({'history': []}, 200);
          }
          return _json({'error': 'not_found'}, 404);
        });

        await _mount(
          tester,
          client,
          locale: testCase.locale,
          capabilityRequests: capabilityRequests,
        );
        await tester.tap(find.byKey(const ValueKey('fleet-vehicle-$_vehicleId')));
        await tester.pumpAndSettle();
        await tester.tap(find.text(testCase.factsTab));
        await tester.pumpAndSettle();
        final editButton = find.byKey(const ValueKey('fleet-edit-vehicle'));
        expect(editButton, findsOneWidget);
        expect(
          find.descendant(
            of: editButton,
            matching: find.text(testCase.editLabel),
          ),
          findsOneWidget,
        );
        await tester.tap(editButton);
        await tester.pumpAndSettle();

        Finder fieldWithLabel(String label) => find.byWidgetPredicate(
          (widget) =>
              widget is TextFormField && widget.decoration.labelText == label,
        );
        final licenseField = fieldWithLabel(testCase.licenseLabel);
        final insuranceField = fieldWithLabel(testCase.insuranceLabel);
        final branchField = fieldWithLabel(testCase.branchLabel);
        final yearField = fieldWithLabel(testCase.yearLabel);
        final plateField = fieldWithLabel(testCase.plateLabel);
        final acquiredField = fieldWithLabel(testCase.acquiredLabel);
        final vinField = fieldWithLabel('VIN');
        expect(tester.widget<TextFormField>(branchField).readOnly, isTrue);
        expect(
          tester.widget<TextFormField>(branchField).controller!.text,
          _branchId,
        );
        expect(
          tester.widget<TextFormField>(yearField).controller!.text,
          '2022',
        );
        expect(
          tester.widget<TextFormField>(vinField).controller!.text,
          'SYNTHETIC-VIN-001',
        );
        expect(
          tester.widget<TextFormField>(plateField).controller!.text,
          'SYN-EDIT',
        );
        expect(
          tester.widget<TextFormField>(acquiredField).controller!.text,
          '2024-02-29',
        );
        expect(
          tester.widget<TextFormField>(
            find.byKey(const ValueKey('fleet-vehicle-type')),
          ).controller!.text,
          'sedan',
        );
        expect(
          tester.widget<TextFormField>(
            find.byKey(const ValueKey('fleet-vehicle-make')),
          ).controller!.text,
          'Synthetic make',
        );
        expect(
          tester.widget<TextFormField>(
            find.byKey(const ValueKey('fleet-vehicle-model')),
          ).controller!.text,
          'Synthetic model',
        );
        expect(
          tester.widget<TextFormField>(
            find.byKey(const ValueKey('fleet-vehicle-odometer')),
          ).controller!.text,
          '12',
        );
        expect(
          tester.widget<TextFormField>(licenseField).controller!.text,
          oldLicense,
        );
        expect(
          tester.widget<TextFormField>(insuranceField).controller!.text,
          oldInsurance,
        );
        await tester.enterText(licenseField, newLicense);
        await tester.enterText(insuranceField, '');
        await tester.tap(find.byKey(const ValueKey('fleet-vehicle-save')));
        await tester.pumpAndSettle();

        expect(patches, hasLength(1));
        final firstOperationId = patches.single.headers['x-operation-id'];
        expect(patches.single.method, 'PATCH');
        expect(patches.single.url.path, _vehiclePath);
        expect(patches.single.headers['if-match'], '6');
        expect(
          firstOperationId,
          matches(RegExp(r'^[a-f0-9-]{36}$')),
        );

        await tester.tap(find.byKey(const ValueKey('fleet-edit-vehicle')));
        await tester.pumpAndSettle();
        final retryLicenseField = fieldWithLabel(testCase.licenseLabel);
        final retryInsuranceField = fieldWithLabel(testCase.insuranceLabel);
        await tester.enterText(retryLicenseField, newLicense);
        await tester.enterText(retryInsuranceField, '');
        await tester.tap(find.byKey(const ValueKey('fleet-vehicle-save')));
        await tester.pumpAndSettle();

        expect(patches, hasLength(2));
        expect(patches.last.headers['if-match'], '6');
        expect(patches.last.headers['x-operation-id'], firstOperationId);
        final submitted = Map<String, dynamic>.from(
          jsonDecode(patches.last.body) as Map,
        );
        expect(submitted['license_expires_on'], newLicense);
        expect(submitted['insurance_expires_on'], isNull);
        expect(submitted.containsKey('branch_id'), isFalse);
        expect(submitted['vehicle_type'], 'sedan');
        expect(submitted['make'], 'Synthetic make');
        expect(submitted['model'], 'Synthetic model');
        expect(submitted['status'], 'active');
        expect(submitted['odometer_km'], 12);
        expect(submitted['year'], 2022);
        expect(submitted['vin'], 'SYNTHETIC-VIN-001');
        expect(submitted['plate'], 'SYN-EDIT');
        expect(submitted['acquired_on'], '2024-02-29');
        expect(currentVehicle['branch_id'], _branchId);
        expect(capabilityRequests, isNotEmpty);
        expect(
          capabilityRequests.every(
            (request) =>
                request.url.queryParameters['branch_id'] == _branchId,
          ),
          isTrue,
        );

        await tester.tap(find.text(testCase.factsTab));
        await tester.pumpAndSettle();
        final licenseTile = find.byKey(
          const ValueKey('fleet-vehicle-license-expiry'),
        );
        expect(
          find.descendant(
            of: licenseTile,
            matching: find.text(testCase.licenseFact),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(of: licenseTile, matching: find.text(newLicense)),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('fleet-vehicle-insurance-expiry')),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets('vehicle edit affordance is hidden without manage capability', (
    tester,
  ) async {
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _vehiclesPath) {
        return _json({'vehicles': [_vehicle()]}, 200);
      }
      if (request.method == 'GET' && request.url.path == _vehiclePath) {
        return _json({'vehicle': _vehicle()}, 200);
      }
      if (request.method == 'GET' && request.url.path == _assignmentsPath) {
        return _json({'assignments': []}, 200);
      }
      if (request.method == 'GET' && request.url.path == _serviceRecordsPath) {
        return _json({'service_records': []}, 200);
      }
      if (request.method == 'GET' && request.url.path == _expenseRecordsPath) {
        return _json({'expense_records': []}, 200);
      }
      if (request.method == 'GET' && request.url.path == _historyPath) {
        return _json({'history': []}, 200);
      }
      return _json({'error': 'not_found'}, 404);
    });

    await _mount(tester, client, canManage: false);
    await tester.tap(find.byKey(const ValueKey('fleet-vehicle-$_vehicleId')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Vehicle facts'));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('fleet-edit-vehicle')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('summary filters stay aligned with the displayed results', (
    tester,
  ) async {
    final response = Completer<http.Response>();
    http.Request? summaryRequest;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _vehiclesPath) {
        return _json({'vehicles': [_vehicle()]}, 200);
      }
      if (request.method == 'GET' && request.url.path == _summaryPath) {
        summaryRequest = request;
        return response.future;
      }
      return _json({'error': 'not_found'}, 404);
    });

    await _mount(tester, client);
    await tester.enterText(
      find.byKey(const ValueKey('fleet-summary-from')),
      '2026-12-01',
    );
    await tester.enterText(
      find.byKey(const ValueKey('fleet-summary-to')),
      '2026-12-10',
    );
    await tester.tap(find.byKey(const ValueKey('fleet-summary-load')));
    await tester.pump();

    expect(summaryRequest, isNotNull);
    expect(summaryRequest!.url.queryParameters, {
      'from': '2026-12-01',
      'to': '2026-12-10',
    });
    for (final key in const [
      ValueKey('fleet-summary-from'),
      ValueKey('fleet-summary-to'),
      ValueKey('fleet-summary-branch'),
    ]) {
      expect(tester.widget<TextFormField>(find.byKey(key)).enabled, isFalse);
    }

    response.complete(
      _json({
        'currencies': [
          {
            'currency': 'LBP',
            'service_cost': '90.00',
            'expense_cost': '15.00',
            'vehicle_count': 1,
          },
        ],
        'vehicles': [],
      }, 200),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Service: 90.00 LBP'), findsOneWidget);
    for (final key in const [
      ValueKey('fleet-summary-from'),
      ValueKey('fleet-summary-to'),
      ValueKey('fleet-summary-branch'),
    ]) {
      expect(tester.widget<TextFormField>(find.byKey(key)).enabled, isTrue);
    }

    await tester.enterText(
      find.byKey(const ValueKey('fleet-summary-to')),
      '2026-12-31',
    );
    expect(find.textContaining('Service: 90.00 LBP'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('editing summary filters clears a prior summary error', (
    tester,
  ) async {
    var summaryReads = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _vehiclesPath) {
        return _json({'vehicles': [_vehicle()]}, 200);
      }
      if (request.method == 'GET' && request.url.path == _summaryPath) {
        summaryReads++;
        return _json({'error': 'forbidden'}, 403);
      }
      return _json({'error': 'not_found'}, 404);
    });

    await _mount(tester, client);
    await tester.enterText(
      find.byKey(const ValueKey('fleet-summary-from')),
      '2026-12-01',
    );
    await tester.enterText(
      find.byKey(const ValueKey('fleet-summary-to')),
      '2026-12-10',
    );
    await tester.tap(find.byKey(const ValueKey('fleet-summary-load')));
    await tester.pumpAndSettle();

    expect(summaryReads, 1);
    expect(find.text('You do not have access to fleet records.'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('fleet-summary-to')),
      '2026-12-31',
    );
    expect(find.text('You do not have access to fleet records.'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('create vehicle sends explicit fields and no If-Match', (tester) async {
    final posts = <http.Request>[];
    final capabilityRequests = <http.Request>[];
    var listReads = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _vehiclesPath) {
        listReads++;
        return _json({'vehicles': listReads > 1 ? [_vehicle(version: 1)] : []}, 200);
      }
      if (request.method == 'POST' && request.url.path == _vehiclesPath) {
        posts.add(request);
        return _json({'vehicle': _vehicle(version: 1)}, 201);
      }
      if (request.method == 'GET' && request.url.path == _historyPath) {
        return _json({'history': []}, 200);
      }
      return _json({'error': 'not_found'}, 404);
    });

    await _mount(
      tester,
      client,
      locale: const Locale('fr'),
      capabilityRequests: capabilityRequests,
    );
    await tester.tap(find.byKey(const ValueKey('fleet-add-vehicle')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('fleet-vehicle-type')), 'sedan');
    await tester.enterText(find.byKey(const ValueKey('fleet-vehicle-make')), 'Synthetic make');
    await tester.enterText(find.byKey(const ValueKey('fleet-vehicle-model')), 'Synthetic model');
    await tester.enterText(find.byKey(const ValueKey('fleet-vehicle-odometer')), '0');
    await tester.tap(find.byKey(const ValueKey('fleet-vehicle-status')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Actif').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('fleet-vehicle-save')));
    await tester.pumpAndSettle();

    expect(posts, hasLength(1));
    expect(capabilityRequests, isNotEmpty);
    expect(
      capabilityRequests.every((request) => request.url.queryParameters.isEmpty),
      isTrue,
    );
    expect(posts.single.headers['x-operation-id'], matches(RegExp(r'^[a-f0-9-]{36}$')));
    expect(posts.single.headers.containsKey('if-match'), isFalse);
    expect(jsonDecode(posts.single.body), {
      'vehicle_type': 'sedan',
      'make': 'Synthetic make',
      'model': 'Synthetic model',
      'status': 'active',
      'odometer_km': 0,
      'branch_id': null,
      'year': null,
      'vin': null,
      'plate': null,
      'acquired_on': null,
      'license_expires_on': null,
      'insurance_expires_on': null,
    });
    expect(find.byKey(const ValueKey('fleet-vehicle-$_vehicleId')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('branch vehicle create uses only the exact entered scope capability', (tester) async {
    final capabilityRequests = <http.Request>[];
    final posts = <http.Request>[];
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _vehiclesPath) {
        return _json({'vehicles': []}, 200);
      }
      if (request.method == 'POST' && request.url.path == _vehiclesPath) {
        posts.add(request);
        return _json({'vehicle': _vehicle()}, 201);
      }
      return _json({'error': 'unexpected_route'}, 404);
    });

    await _mount(tester, client, capabilityRequests: capabilityRequests);
    await tester.tap(find.byKey(const ValueKey('fleet-add-vehicle')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('fleet-vehicle-branch-id')), _branchId);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('fleet-vehicle-type')), 'sedan');
    await tester.enterText(find.byKey(const ValueKey('fleet-vehicle-make')), 'Synthetic make');
    await tester.enterText(find.byKey(const ValueKey('fleet-vehicle-model')), 'Synthetic model');
    await tester.enterText(find.byKey(const ValueKey('fleet-vehicle-odometer')), '0');
    await tester.tap(find.byKey(const ValueKey('fleet-vehicle-status')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Active').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('fleet-vehicle-save')));
    await tester.pumpAndSettle();

    expect(posts, hasLength(1));
    expect(jsonDecode(posts.single.body)['branch_id'], _branchId);
    expect(capabilityRequests, isNotEmpty);
    expect(
      capabilityRequests.any(
        (request) => request.url.queryParameters['branch_id'] == _branchId,
      ),
      isTrue,
    );
    expect(
      capabilityRequests.every((request) {
        final query = request.url.queryParameters;
        return query.isEmpty || query['branch_id'] == _branchId;
      }),
      isTrue,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'vehicle expiry dates are submitted and shown in detail across locales',
    (tester) async {
      const licenseDate = '2030-04-30';
      const insuranceDate = '2031-05-31';
      const cases = [
        (
          locale: Locale('ar'),
          licenseInput: 'انتهاء الترخيص (اختياري)',
          insuranceInput: 'انتهاء التأمين (اختياري)',
          active: 'نشط',
          factsTab: 'بيانات المركبة',
          licenseFact: 'انتهاء الترخيص المسجل',
          insuranceFact: 'انتهاء التأمين المسجل',
        ),
        (
          locale: Locale('en'),
          licenseInput: 'License expiry (optional)',
          insuranceInput: 'Insurance expiry (optional)',
          active: 'Active',
          factsTab: 'Vehicle facts',
          licenseFact: 'Recorded license expiry',
          insuranceFact: 'Recorded insurance expiry',
        ),
        (
          locale: Locale('fr'),
          licenseInput: 'Expiration du permis (facultatif)',
          insuranceInput: 'Expiration de l’assurance (facultatif)',
          active: 'Actif',
          factsTab: 'Fiche véhicule',
          licenseFact: 'Expiration du permis enregistrée',
          insuranceFact: 'Expiration de l’assurance enregistrée',
        ),
      ];

      for (final testCase in cases) {
        final savedVehicle = _vehicle()
          ..['license_expires_on'] = licenseDate
          ..['insurance_expires_on'] = insuranceDate;
        final posts = <http.Request>[];
        var created = false;
        final client = MockClient((request) async {
          if (request.method == 'GET' && request.url.path == _vehiclesPath) {
            return _json(
              {'vehicles': created ? [savedVehicle] : []},
              200,
            );
          }
          if (request.method == 'POST' && request.url.path == _vehiclesPath) {
            posts.add(request);
            created = true;
            return _json({'vehicle': savedVehicle}, 201);
          }
          if (request.method == 'GET' && request.url.path == _vehiclePath) {
            return _json({'vehicle': savedVehicle}, 200);
          }
          if (request.method == 'GET' && request.url.path == _assignmentsPath) {
            return _json({'assignments': []}, 200);
          }
          if (request.method == 'GET' && request.url.path == _serviceRecordsPath) {
            return _json({'service_records': []}, 200);
          }
          if (request.method == 'GET' && request.url.path == _expenseRecordsPath) {
            return _json({'expense_records': []}, 200);
          }
          if (request.method == 'GET' && request.url.path == _historyPath) {
            return _json({'history': []}, 200);
          }
          return _json({'error': 'not_found'}, 404);
        });

        await _mount(tester, client, locale: testCase.locale);
        await tester.tap(find.byKey(const ValueKey('fleet-add-vehicle')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('fleet-vehicle-type')),
          'sedan',
        );
        await tester.enterText(
          find.byKey(const ValueKey('fleet-vehicle-make')),
          'Synthetic make',
        );
        await tester.enterText(
          find.byKey(const ValueKey('fleet-vehicle-model')),
          'Synthetic model',
        );
        await tester.enterText(
          find.byKey(const ValueKey('fleet-vehicle-odometer')),
          '0',
        );
        Finder fieldWithLabel(String label) => find.byWidgetPredicate(
          (widget) =>
              widget is TextFormField && widget.decoration.labelText == label,
        );

        await tester.enterText(
          fieldWithLabel(testCase.licenseInput),
          licenseDate,
        );
        await tester.enterText(
          fieldWithLabel(testCase.insuranceInput),
          insuranceDate,
        );
        await tester.tap(find.byKey(const ValueKey('fleet-vehicle-status')));
        await tester.pumpAndSettle();
        await tester.tap(find.text(testCase.active).last);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('fleet-vehicle-save')));
        await tester.pumpAndSettle();

        expect(posts, hasLength(1));
        final submitted =
            jsonDecode(posts.single.body) as Map<String, dynamic>;
        expect(submitted['license_expires_on'], licenseDate);
        expect(submitted['insurance_expires_on'], insuranceDate);

        await tester.tap(find.byKey(const ValueKey('fleet-vehicle-$_vehicleId')));
        await tester.pumpAndSettle();
        await tester.tap(find.text(testCase.factsTab));
        await tester.pumpAndSettle();
        final licenseTile = find.byKey(
          const ValueKey('fleet-vehicle-license-expiry'),
        );
        final insuranceTile = find.byKey(
          const ValueKey('fleet-vehicle-insurance-expiry'),
        );
        expect(
          find.descendant(
            of: licenseTile,
            matching: find.text(testCase.licenseFact),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(of: licenseTile, matching: find.text(licenseDate)),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: insuranceTile,
            matching: find.text(testCase.insuranceFact),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: insuranceTile,
            matching: find.text(insuranceDate),
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets('foreign branch capability false blocks create without a POST', (tester) async {
    final capabilityRequests = <http.Request>[];
    var posts = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _vehiclesPath) {
        return _json({'vehicles': []}, 200);
      }
      if (request.method == 'POST' && request.url.path == _vehiclesPath) {
        posts++;
        return _json({'vehicle': _vehicle()}, 201);
      }
      return _json({'error': 'unexpected_route'}, 404);
    });

    await _mount(
      tester,
      client,
      canManage: false,
      capabilityRequests: capabilityRequests,
    );
    await tester.tap(find.byKey(const ValueKey('fleet-add-vehicle')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('fleet-vehicle-branch-id')), _branchId);
    await tester.pumpAndSettle();

    expect(
      tester.widget<FilledButton>(find.byKey(const ValueKey('fleet-vehicle-save'))).onPressed,
      isNull,
    );
    expect(capabilityRequests, isNotEmpty);
    expect(
      capabilityRequests.any(
        (request) => request.url.queryParameters['branch_id'] == _branchId,
      ),
      isTrue,
    );
    expect(
      capabilityRequests.every((request) {
        final query = request.url.queryParameters;
        return query.isEmpty || query['branch_id'] == _branchId;
      }),
      isTrue,
    );
    expect(posts, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('blank required vehicle fields block creation', (tester) async {
    var postCount = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _vehiclesPath) {
        return _json({'vehicles': []}, 200);
      }
      if (request.method == 'POST' && request.url.path == _vehiclesPath) {
        postCount++;
        return _json({'vehicle': _vehicle(version: 1)}, 201);
      }
      if (request.method == 'GET' && request.url.path == _historyPath) {
        return _json({'history': []}, 200);
      }
      return _json({'error': 'not_found'}, 404);
    });

    await _mount(tester, client);
    await tester.tap(find.byKey(const ValueKey('fleet-add-vehicle')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('fleet-vehicle-save')));
    await tester.pumpAndSettle();

    expect(find.text('Choose a status.'), findsOneWidget);
    expect(find.text('Enter a non-negative whole number.'), findsOneWidget);
    expect(postCount, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('403 vehicle creation denial leaves local fleet state unchanged', (
    tester,
  ) async {
    var listReads = 0;
    var postCount = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _vehiclesPath) {
        listReads++;
        return _json({'vehicles': []}, 200);
      }
      if (request.method == 'POST' && request.url.path == _vehiclesPath) {
        postCount++;
        return _json({'error': 'forbidden'}, 403);
      }
      return _json({'error': 'unexpected_route'}, 404);
    });

    await _mount(tester, client);
    await tester.tap(find.byKey(const ValueKey('fleet-add-vehicle')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('fleet-vehicle-type')), 'sedan');
    await tester.enterText(find.byKey(const ValueKey('fleet-vehicle-make')), 'Synthetic make');
    await tester.enterText(find.byKey(const ValueKey('fleet-vehicle-model')), 'Synthetic model');
    await tester.enterText(find.byKey(const ValueKey('fleet-vehicle-odometer')), '0');
    await tester.tap(find.byKey(const ValueKey('fleet-vehicle-status')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Active').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('fleet-vehicle-save')));
    await tester.pumpAndSettle();

    expect(postCount, 1);
    expect(listReads, 1);
    expect(find.byKey(const ValueKey('fleet-vehicle-$_vehicleId')), findsNothing);
    expect(find.text('You do not have access to fleet records.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('403 service append denial leaves the detail record unchanged', (
    tester,
  ) async {
    var vehicleReads = 0;
    var serviceReads = 0;
    var servicePosts = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _vehiclesPath) {
        return _json({'vehicles': [_vehicle()]}, 200);
      }
      if (request.method == 'GET' && request.url.path == _vehiclePath) {
        vehicleReads++;
        return _json({'vehicle': _vehicle()}, 200);
      }
      if (request.method == 'GET' && request.url.path == _assignmentsPath) {
        return _json({'assignments': []}, 200);
      }
      if (request.method == 'GET' && request.url.path == _serviceRecordsPath) {
        serviceReads++;
        return _json({'service_records': []}, 200);
      }
      if (request.method == 'GET' && request.url.path == _expenseRecordsPath) {
        return _json({'expense_records': []}, 200);
      }
      if (request.method == 'GET' && request.url.path == _historyPath) {
        return _json({'history': []}, 200);
      }
      if (request.method == 'POST' && request.url.path == _serviceRecordsPath) {
        servicePosts++;
        return _json({'error': 'forbidden'}, 403);
      }
      return _json({'error': 'unexpected_route'}, 404);
    });

    await _mount(tester, client);
    await tester.tap(find.byKey(const ValueKey('fleet-vehicle-$_vehicleId')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Service'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('fleet-add-service')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('fleet-service-type')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Inspection').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('fleet-service-status')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Completed').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('fleet-service-date')), '2026-12-05');
    await tester.enterText(find.byKey(const ValueKey('fleet-service-odometer')), '100');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(servicePosts, 1);
    expect(serviceReads, 1);
    expect(vehicleReads, 1);
    expect(find.text('No service records.'), findsOneWidget);
    expect(find.text('You do not have access to fleet records.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('blank required service fields block append', (tester) async {
    var postCount = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _vehiclesPath) {
        return _json({'vehicles': [_vehicle()]}, 200);
      }
      if (request.method == 'GET' && request.url.path == _vehiclePath) {
        return _json({'vehicle': _vehicle()}, 200);
      }
      if (request.method == 'GET' && request.url.path == _assignmentsPath) {
        return _json({'assignments': []}, 200);
      }
      if (request.method == 'GET' && request.url.path == _serviceRecordsPath) {
        return _json({'service_records': []}, 200);
      }
      if (request.method == 'GET' && request.url.path == _expenseRecordsPath) {
        return _json({'expense_records': []}, 200);
      }
      if (request.method == 'POST' && request.url.path == _serviceRecordsPath) {
        postCount++;
        return _json({'service_record': <String, Object?>{}}, 201);
      }
      if (request.method == 'GET' && request.url.path == _historyPath) {
        return _json({'history': []}, 200);
      }
      return _json({'error': 'not_found'}, 404);
    });

    await _mount(tester, client);
    await tester.tap(find.byKey(const ValueKey('fleet-vehicle-$_vehicleId')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Service'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('fleet-add-service')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(find.text('Choose a service type.'), findsOneWidget);
    expect(find.text('Choose a status.'), findsOneWidget);
    expect(find.text('Required'), findsOneWidget);
    expect(postCount, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('blank required expense fields block append without currency default', (tester) async {
    var postCount = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _vehiclesPath) {
        return _json({'vehicles': [_vehicle()]}, 200);
      }
      if (request.method == 'GET' && request.url.path == _vehiclePath) {
        return _json({'vehicle': _vehicle()}, 200);
      }
      if (request.method == 'GET' && request.url.path == _assignmentsPath) {
        return _json({'assignments': []}, 200);
      }
      if (request.method == 'GET' && request.url.path == _serviceRecordsPath) {
        return _json({'service_records': []}, 200);
      }
      if (request.method == 'GET' && request.url.path == _expenseRecordsPath) {
        return _json({'expense_records': []}, 200);
      }
      if (request.method == 'POST' && request.url.path == _expenseRecordsPath) {
        postCount++;
        return _json({'expense_record': <String, Object?>{}}, 201);
      }
      if (request.method == 'GET' && request.url.path == _historyPath) {
        return _json({'history': []}, 200);
      }
      return _json({'error': 'not_found'}, 404);
    });

    await _mount(tester, client);
    await tester.tap(find.byKey(const ValueKey('fleet-vehicle-$_vehicleId')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Expenses'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('fleet-add-expense')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(find.text('Choose an expense type.'), findsOneWidget);
    expect(find.text('Use YYYY-MM-DD.'), findsOneWidget);
    expect(find.text('Enter a non-negative decimal amount.'), findsOneWidget);
    expect(find.text('Use a three-letter currency code.'), findsOneWidget);
    expect(postCount, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('assignment uses fetched vehicle version and scoped route', (tester) async {
    http.Request? assignmentRequest;
    var detailReads = 0;
    var assignmentReads = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _vehiclesPath) {
        return _json({'vehicles': [_vehicle()]}, 200);
      }
      if (request.method == 'GET' && request.url.path == _vehiclePath) {
        detailReads++;
        return _json({'vehicle': _vehicle(version: detailReads == 1 ? 4 : 5)}, 200);
      }
      if (request.method == 'GET' && request.url.path == _assignmentsPath) {
        assignmentReads++;
        return _json(
          {'assignments': assignmentReads == 1 ? [] : [_assignment(employeeLabel: 'Authorized driver')]},
          200,
        );
      }
      if (request.method == 'GET' && request.url.path == _serviceRecordsPath) {
        return _json({'service_records': []}, 200);
      }
      if (request.method == 'GET' && request.url.path == _expenseRecordsPath) {
        return _json({'expense_records': []}, 200);
      }
      if (request.method == 'POST' && request.url.path == _assignmentsPath) {
        assignmentRequest = request;
        return _json({'assignment': _assignment(employeeLabel: 'Authorized driver')}, 201);
      }
      if (request.method == 'GET' && request.url.path == _historyPath) {
        return _json({'history': []}, 200);
      }
      return _json({'error': 'not_found'}, 404);
    });

    await _mount(tester, client, canReadSensitive: true);
    await tester.tap(find.byKey(const ValueKey('fleet-vehicle-$_vehicleId')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('fleet-add-assignment')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('fleet-assignment-employee-id')), _employeeId);
    await tester.enterText(find.byKey(const ValueKey('fleet-assignment-date')), '2026-12-01');
    await tester.enterText(find.byKey(const ValueKey('fleet-assignment-odometer')), '12');
    await tester.tap(find.byKey(const ValueKey('fleet-assignment-save')));
    await tester.pumpAndSettle();

    expect(assignmentRequest, isNotNull);
    expect(assignmentRequest!.headers['if-match'], '4');
    expect(assignmentRequest!.headers['x-operation-id'], matches(RegExp(r'^[a-f0-9-]{36}$')));
    expect(jsonDecode(assignmentRequest!.body), {
      'employee_id': _employeeId,
      'assigned_on': '2026-12-01',
      'expected_return_on': null,
      'odometer_start_km': 12,
    });
    expect(find.text('Authorized driver'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('blank required assignment fields block append', (tester) async {
    var postCount = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _vehiclesPath) {
        return _json({'vehicles': [_vehicle()]}, 200);
      }
      if (request.method == 'GET' && request.url.path == _vehiclePath) {
        return _json({'vehicle': _vehicle()}, 200);
      }
      if (request.method == 'GET' && request.url.path == _assignmentsPath) {
        return _json({'assignments': []}, 200);
      }
      if (request.method == 'GET' && request.url.path == _serviceRecordsPath) {
        return _json({'service_records': []}, 200);
      }
      if (request.method == 'GET' && request.url.path == _expenseRecordsPath) {
        return _json({'expense_records': []}, 200);
      }
      if (request.method == 'POST' && request.url.path == _assignmentsPath) {
        postCount++;
        return _json({'assignment': _assignment()}, 201);
      }
      if (request.method == 'GET' && request.url.path == _historyPath) {
        return _json({'history': []}, 200);
      }
      return _json({'error': 'not_found'}, 404);
    });

    await _mount(tester, client);
    await tester.tap(find.byKey(const ValueKey('fleet-vehicle-$_vehicleId')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('fleet-add-assignment')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('fleet-assignment-save')));
    await tester.pumpAndSettle();

    expect(find.text('Required'), findsNWidgets(2));
    expect(find.text('Enter a non-negative whole number.'), findsOneWidget);
    expect(postCount, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('blank required return fields block closure', (tester) async {
    var patchCount = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _vehiclesPath) {
        return _json({'vehicles': [_vehicle()]}, 200);
      }
      if (request.method == 'GET' && request.url.path == _vehiclePath) {
        return _json({'vehicle': _vehicle()}, 200);
      }
      if (request.method == 'GET' && request.url.path == _assignmentsPath) {
        return _json({'assignments': [_assignment()]}, 200);
      }
      if (request.method == 'GET' && request.url.path == _serviceRecordsPath) {
        return _json({'service_records': []}, 200);
      }
      if (request.method == 'GET' && request.url.path == _expenseRecordsPath) {
        return _json({'expense_records': []}, 200);
      }
      if (request.method == 'PATCH' &&
          request.url.path.endsWith('/return')) {
        patchCount++;
        return _json({'assignment': _assignment()}, 200);
      }
      if (request.method == 'GET' && request.url.path == _historyPath) {
        return _json({'history': []}, 200);
      }
      return _json({'error': 'not_found'}, 404);
    });

    await _mount(tester, client);
    await tester.tap(find.byKey(const ValueKey('fleet-vehicle-$_vehicleId')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Return'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Confirm return'));
    await tester.pumpAndSettle();

    expect(find.text('Use YYYY-MM-DD.'), findsOneWidget);
    expect(find.text('Choose a condition.'), findsOneWidget);
    expect(find.text('Enter a non-negative whole number.'), findsOneWidget);
    expect(find.text('Required'), findsOneWidget);
    expect(patchCount, 0);
    expect(tester.takeException(), isNull);
  });
}
