import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/application/providers.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/l10n/generated/app_localizations.dart';
import 'package:hrpro_desktop/presentation/employee_travel_requests_page.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _TravelSession extends SessionController {
  @override
  String? build() => 'travel-test-session';
}

const _travelCompany = Company('company-id', 'LB01', {
  'ar': 'شركة اختبار',
  'en': 'Test company',
  'fr': 'Société test',
});
const _travelEmployee = EmployeeRecord(
  id: 'employee-id',
  employeeNo: 'EMP-TRAVEL',
  status: 'active',
  hireDate: '2024-01-01',
  version: 8,
  branchId: 'branch-authorized',
);

Map<String, dynamic> _travelRequest({
  String id = 'request-id',
  String status = 'draft',
  int version = 1,
  String? branchId,
}) => {
  'id': id,
  'employee_id': 'employee-id',
  'destination': 'Beirut',
  'business_purpose': 'Customer meeting',
  'departure_on': '2032-06-01',
  'return_on': '2032-06-02',
  'branch_id': branchId,
  'project_id': null,
  'cost_center_id': null,
  'estimated_amount': null,
  'estimated_currency': null,
  'status': status,
  'version': version,
  'current_revision': 1,
  'created_at': '2032-01-01T00:00:00Z',
  'updated_at': '2032-01-01T00:00:00Z',
};

Future<void> _pumpTravelPage(
  WidgetTester tester,
  http.Client client, {
  Locale locale = const Locale('en'),
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sessionProvider.overrideWith(_TravelSession.new),
        hostProvider.overrideWithValue(
          HostClient(
            Uri.parse('https://server200:8788'),
            client,
            allowLoopbackHttp: false,
          ),
        ),
      ],
      child: MaterialApp(
        locale: locale,
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: EmployeeTravelRequestsPage(
          company: _travelCompany,
          employee: _travelEmployee,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('reads only the selected employee and gates draft actions', (
    tester,
  ) async {
    final requestedUris = <Uri>[];
    final client = MockClient((request) async {
      requestedUris.add(request.url);
      expect(request.method, 'GET');
      expect(
        request.url.path,
        '/v1/companies/company-id/travel/requests',
      );
      expect(request.url.queryParameters, {'employee_id': 'employee-id'});
      return http.Response(
        jsonEncode({
          'requests': [_travelRequest()],
          'capabilities': {
            'can_read': true,
            'can_manage': false,
            'can_review': false,
          },
        }),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    addTearDown(client.close);

    await _pumpTravelPage(tester, client);

    expect(requestedUris, hasLength(1));
    expect(find.text('Beirut'), findsOneWidget);
    expect(find.byKey(const ValueKey('travel-request-add')), findsNothing);
    expect(find.byKey(const ValueKey('travel-request-edit-request-id')), findsNothing);
    expect(find.byKey(const ValueKey('travel-request-submit-request-id')), findsNothing);
  });

  testWidgets('creates a draft then submits it with the current version', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1500, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final methodsAndPaths = <String>[];
    Map<String, dynamic>? savedBody;
    var current = <String, dynamic>{};
    final client = MockClient((request) async {
      final path = request.url.path;
      methodsAndPaths.add('${request.method} $path');
      if (request.method == 'GET') {
        if (path.endsWith('/travel/branches')) {
          return http.Response(
            jsonEncode({
              'branches': [
                {
                  'id': 'branch-authorized',
                  'code': 'AUTH',
                  'name_ar': 'فرع مصرح',
                  'name_en': 'Authorized branch',
                  'name_fr': 'Succursale autorisée',
                },
              ],
              'capabilities': {
                'can_manage_company': false,
                'can_manage_branch': true,
              },
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        expect(request.url.queryParameters, {'employee_id': 'employee-id'});
        return http.Response(
          jsonEncode({
            'requests': current.isEmpty ? [] : [current],
            'capabilities': {
              'can_read': true,
              'can_manage': true,
              'can_review': false,
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      expect(request.headers['x-operation-id'], matches(RegExp(r'^[0-9a-f-]{36}$')));
      if (request.method == 'POST' && path.endsWith('/travel/requests')) {
        savedBody = jsonDecode(request.body) as Map<String, dynamic>;
        expect(savedBody, {
          'employee_id': 'employee-id',
          'destination': 'Beirut',
          'business_purpose': 'Customer meeting',
          'departure_on': '2032-06-01',
          'return_on': '2032-06-02',
          'branch_id': 'branch-authorized',
          'project_id': null,
          'cost_center_id': null,
          'estimated_amount': null,
          'estimated_currency': null,
          'status': 'draft',
        });
        current = _travelRequest(branchId: 'branch-authorized');
        return http.Response(
          jsonEncode({'request': current}),
          201,
          headers: {'content-type': 'application/json'},
        );
      }
      expect(request.method, 'POST');
      expect(path, '/v1/companies/company-id/travel/requests/request-id/submit');
      expect(request.headers['if-match'], '1');
      expect(jsonDecode(request.body), <String, Object?>{});
      current = _travelRequest(status: 'pending_approval', version: 2);
      return http.Response(
        jsonEncode({'request': current}),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    addTearDown(client.close);

    await _pumpTravelPage(tester, client);
    await tester.tap(find.byKey(const ValueKey('travel-request-add')));
    await tester.pumpAndSettle();

    for (final (key, value) in [
      ('travel-request-destination', 'Beirut'),
      ('travel-request-purpose', 'Customer meeting'),
      ('travel-request-departure', '2032-06-01'),
      ('travel-request-return', '2032-06-02'),
    ]) {
      (tester.widget<TextFormField>(find.byKey(ValueKey(key))).controller!).text = value;
    }
    await tester.tap(find.byKey(const ValueKey('travel-request-branch')));
    await tester.pumpAndSettle();
    expect(find.text('Company-wide (null)'), findsNothing);
    expect(find.text('Authorized branch'), findsOneWidget);
    await tester.tap(find.text('Authorized branch').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('travel-request-save')));
    await tester.pumpAndSettle();

    expect(savedBody?['status'], 'draft');
    expect(find.byKey(const ValueKey('travel-request-submit-request-id')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('travel-request-submit-request-id')));
    await tester.pumpAndSettle();

    expect(methodsAndPaths, contains('POST /v1/companies/company-id/travel/requests/request-id/submit'));
    expect(find.textContaining('Pending approval'), findsOneWidget);
    expect(find.byKey(const ValueKey('travel-request-cancel-request-id')), findsOneWidget);
  });

  testWidgets('branch manager actions stay within server-authorized targets', (
    tester,
  ) async {
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path.endsWith('/travel/branches')) {
        return http.Response(
          jsonEncode({
            'branches': [
              {
                'id': 'branch-authorized',
                'code': 'AUTH',
                'name_ar': 'فرع مصرح',
                'name_en': 'Authorized branch',
                'name_fr': 'Succursale autorisée',
              },
            ],
            'capabilities': {
              'can_manage_company': false,
              'can_manage_branch': true,
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      expect(request.method, 'GET');
      expect(request.url.queryParameters, {'employee_id': 'employee-id'});
      return http.Response(
        jsonEncode({
          'requests': [
            _travelRequest(
              id: 'authorized-request',
              branchId: 'branch-authorized',
            ),
            _travelRequest(id: 'out-of-scope-request', branchId: 'branch-other'),
          ],
          'capabilities': {
            'can_read': true,
            'can_manage': true,
            'can_review': false,
          },
        }),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    addTearDown(client.close);

    await _pumpTravelPage(tester, client);

    expect(find.byKey(const ValueKey('travel-request-add')), findsOneWidget);
    expect(find.byKey(const ValueKey('travel-request-edit-authorized-request')), findsOneWidget);
    expect(find.byKey(const ValueKey('travel-request-submit-authorized-request')), findsOneWidget);
    expect(find.byKey(const ValueKey('travel-request-edit-out-of-scope-request')), findsNothing);
    expect(find.byKey(const ValueKey('travel-request-submit-out-of-scope-request')), findsNothing);
    expect(find.byKey(const ValueKey('travel-request-cancel-out-of-scope-request')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('company manager create targets stay on employee stored branch', (
    tester,
  ) async {
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path.endsWith('/travel/branches')) {
        return http.Response(
          jsonEncode({
            'branches': [
              {
                'id': 'branch-authorized',
                'code': 'AUTH',
                'name_ar': 'فرع الموظف',
                'name_en': 'Employee branch',
                'name_fr': 'Succursale de l’employé',
              },
              {
                'id': 'branch-other',
                'code': 'OTHER',
                'name_ar': 'فرع آخر',
                'name_en': 'Other managed branch',
                'name_fr': 'Autre succursale gérée',
              },
            ],
            'capabilities': {
              'can_manage_company': true,
              'can_manage_branch': true,
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      expect(request.method, 'GET');
      expect(request.url.queryParameters, {'employee_id': 'employee-id'});
      return http.Response(
        jsonEncode({
          'requests': [],
          'capabilities': {
            'can_read': true,
            'can_manage': true,
            'can_review': false,
          },
        }),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    addTearDown(client.close);

    await _pumpTravelPage(tester, client);
    await tester.tap(find.byKey(const ValueKey('travel-request-add')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('travel-request-branch')));
    await tester.pumpAndSettle();

    expect(find.text('Company-wide (null)'), findsNothing);
    expect(find.text('Employee branch'), findsOneWidget);
    expect(find.text('Other managed branch'), findsNothing);
  });

  testWidgets('localizes pending approval status in Arabic and French', (
    tester,
  ) async {
    final client = MockClient((request) async {
      if (request.url.path.endsWith('/travel/branches')) {
        return http.Response(
          jsonEncode({
            'branches': [],
            'capabilities': {
              'can_manage_company': true,
              'can_manage_branch': false,
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      expect(request.method, 'GET');
      expect(request.url.queryParameters, {'employee_id': 'employee-id'});
      return http.Response(
        jsonEncode({
          'requests': [_travelRequest(status: 'pending_approval', version: 2)],
          'capabilities': {
            'can_read': true,
            'can_manage': true,
            'can_review': false,
          },
        }),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    addTearDown(client.close);

    await _pumpTravelPage(tester, client, locale: const Locale('ar'));
    expect(find.textContaining('بانتظار الموافقة'), findsOneWidget);
    expect(find.byKey(const ValueKey('travel-request-cancel-request-id')), findsOneWidget);

    await _pumpTravelPage(tester, client, locale: const Locale('fr'));
    expect(find.textContaining('En attente d’approbation'), findsOneWidget);
    expect(find.byKey(const ValueKey('travel-request-cancel-request-id')), findsOneWidget);
  });
}
