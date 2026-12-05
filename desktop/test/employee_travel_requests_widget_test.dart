import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/application/providers.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/l10n/generated/app_localizations.dart';
import 'package:hrpro_desktop/presentation/employee_travel_requests_page.dart';
import 'package:hrpro_desktop/presentation/employee_travel_request_detail_page.dart';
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
);

EmployeeRecord _employeeAt(String? branchId) => EmployeeRecord(
  id: 'employee-id',
  employeeNo: 'EMP-TRAVEL',
  status: 'active',
  hireDate: '2024-01-01',
  version: 8,
  branchId: branchId,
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
  EmployeeRecord? employee,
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
          employee: employee ?? _travelEmployee,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _expectUnknownTravelStatusLocalized(
  WidgetTester tester, {
  required Locale locale,
  required String expectedLabel,
}) async {
  const unknownStatus = 'future_server_status_code';
  final client = MockClient((request) async {
    expect(request.method, 'GET');
    expect(request.url.path, '/v1/companies/company-id/travel/requests');
    expect(request.url.queryParameters, {'employee_id': 'employee-id'});
    return http.Response(
      jsonEncode({
        'requests': [_travelRequest(status: unknownStatus)],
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

  await _pumpTravelPage(tester, client, locale: locale);
  expect(find.byKey(const ValueKey('travel-request-request-id')), findsOneWidget);
  expect(find.textContaining(expectedLabel), findsOneWidget);
  expect(find.text(unknownStatus), findsNothing);
  expect(tester.takeException(), isNull);
}

void main() {
  testWidgets('unknown travel status is localized in English', (tester) async {
    await _expectUnknownTravelStatusLocalized(
      tester,
      locale: const Locale('en'),
      expectedLabel: 'Other status',
    );
  });

  testWidgets('unknown travel status is localized in Arabic', (tester) async {
    await _expectUnknownTravelStatusLocalized(
      tester,
      locale: const Locale('ar'),
      expectedLabel: 'حالة أخرى',
    );
  });

  testWidgets('unknown travel status is localized in French', (tester) async {
    await _expectUnknownTravelStatusLocalized(
      tester,
      locale: const Locale('fr'),
      expectedLabel: 'Autre état',
    );
  });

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
    String? cancelPath;
    String? cancelIfMatch;
    String? cancelOperationId;
    var current = <String, dynamic>{};
    final client = MockClient((request) async {
      final path = request.url.path;
      methodsAndPaths.add('${request.method} $path');
      if (request.method == 'GET') {
        if (path.endsWith('/travel/branches')) {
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
          'branch_id': null,
          'project_id': null,
          'cost_center_id': null,
          'estimated_amount': null,
          'estimated_currency': null,
          'status': 'draft',
        });
        current = _travelRequest();
        return http.Response(
          jsonEncode({'request': current}),
          201,
          headers: {'content-type': 'application/json'},
        );
      }
      expect(request.method, 'POST');
      if (path.endsWith('/cancel')) {
        cancelPath = path;
        cancelIfMatch = request.headers['if-match'];
        cancelOperationId = request.headers['x-operation-id'];
        expect(jsonDecode(request.body), <String, Object?>{});
        current = _travelRequest(status: 'cancelled', version: 3);
        return http.Response(
          jsonEncode({'request': current}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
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
    await tester.tap(find.text('Company-wide (null)').last);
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

    await tester.tap(find.byKey(const ValueKey('travel-request-cancel-request-id')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel request').last);
    await tester.pumpAndSettle();

    expect(
      cancelPath,
      '/v1/companies/company-id/travel/requests/request-id/cancel',
    );
    expect(cancelIfMatch, '2');
    expect(cancelOperationId, matches(RegExp(r'^[0-9a-f-]{36}$')));
    expect(find.textContaining('Cancelled'), findsOneWidget);
  });

  testWidgets('approved amendment preserves branch and uses the versioned amendment route', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1500, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    Map<String, dynamic> current = _travelRequest(
      status: 'approved',
      version: 7,
    );
    Map<String, dynamic>? amendmentBody;
    String? amendmentPath;
    final client = MockClient((request) async {
      if (request.method == 'GET') {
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
        return http.Response(
          jsonEncode({
            'requests': [current],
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
      amendmentPath = request.url.path;
      amendmentBody = jsonDecode(request.body) as Map<String, dynamic>;
      expect(request.method, 'POST');
      expect(
        amendmentPath,
        '/v1/companies/company-id/travel/requests/request-id/amendments',
      );
      expect(request.headers['if-match'], '7');
      expect(request.headers['x-operation-id'], matches(RegExp(r'^[0-9a-f-]{36}$')));
      expect(amendmentBody, {
        'kind': 'amendment',
        'destination': 'Trip to Tyre',
        'business_purpose': 'Customer meeting',
        'departure_on': '2032-06-01',
        'return_on': '2032-06-02',
        'branch_id': null,
        'project_id': null,
        'cost_center_id': null,
        'estimated_amount': null,
        'estimated_currency': null,
      });
      current = _travelRequest(status: 'pending_approval', version: 8);
      return http.Response('', 202);
    });
    addTearDown(client.close);

    await _pumpTravelPage(tester, client);
    expect(find.byKey(const ValueKey('travel-request-approved-cancel-request-id')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('travel-request-amend-request-id')));
    await tester.pumpAndSettle();
    expect(find.text('This amendment will enter independent review. Its branch scope cannot change.'), findsOneWidget);
    expect(
      tester.widget<DropdownButtonFormField<String>>(
        find.byKey(const ValueKey('travel-request-branch')),
      ).onChanged,
      isNull,
    );
    (tester.widget<TextFormField>(find.byKey(const ValueKey('travel-request-destination'))).controller!).text = 'Trip to Tyre';
    await tester.tap(find.byKey(const ValueKey('travel-request-save')));
    await tester.pumpAndSettle();

    expect(amendmentPath, endsWith('/amendments'));
    expect(amendmentBody?['branch_id'], isNull);
    expect(find.textContaining('Pending approval'), findsOneWidget);
  });

  testWidgets('approved cancellation is a separate review amendment', (
    tester,
  ) async {
    final paths = <String>[];
    final client = MockClient((request) async {
      paths.add(request.url.path);
      if (request.method == 'GET') {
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
        return http.Response(
          jsonEncode({
            'requests': [_travelRequest(status: 'approved', version: 4)],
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
      expect(request.method, 'POST');
      expect(request.url.path, endsWith('/amendments'));
      expect(request.headers['if-match'], '4');
      expect(request.headers['x-operation-id'], matches(RegExp(r'^[0-9a-f-]{36}$')));
      expect(jsonDecode(request.body), {'kind': 'cancellation'});
      return http.Response('', 202);
    });
    addTearDown(client.close);

    await _pumpTravelPage(tester, client);
    await tester.tap(find.byKey(const ValueKey('travel-request-approved-cancel-request-id')));
    await tester.pumpAndSettle();
    expect(find.textContaining('will not be cancelled immediately'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('travel-request-cancellation-amendment-confirm')));
    await tester.pumpAndSettle();

    expect(paths.where((path) => path.endsWith('/cancel')), isEmpty);
    expect(paths.where((path) => path.endsWith('/amendments')), hasLength(1));
  });

  testWidgets('branch travel manager cannot select company-wide scope', (
    tester,
  ) async {
    final client = MockClient((request) async {
      if (request.method == 'GET' &&
          request.url.path.endsWith('/travel/branches')) {
        return http.Response(
          jsonEncode({
            'branches': [
              {
                'id': 'branch-id',
                'code': 'B1',
                'name_ar': 'فرع',
                'name_en': 'Branch',
                'name_fr': 'Succursale',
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
      if (request.method == 'GET') {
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
      }
      fail('No mutation expected in selector visibility case');
    });
    addTearDown(client.close);

    await _pumpTravelPage(
      tester,
      client,
      employee: _employeeAt('branch-id'),
    );
    await tester.tap(find.byKey(const ValueKey('travel-request-add')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('travel-request-branch')));
    await tester.pumpAndSettle();

    expect(find.text('Company-wide (null)'), findsNothing);
    expect(find.text('Branch'), findsOneWidget);
  });

  testWidgets('detail renders immutable revision provenance and estimates', (
    tester,
  ) async {
    final paths = <String>[];
    final client = MockClient((request) async {
      paths.add(request.url.path);
      if (request.url.path.endsWith('/travel/requests')) {
        return http.Response(
          jsonEncode({
            'requests': [_travelRequest(status: 'approved')],
            'capabilities': {
              'can_read': true,
              'can_manage': false,
              'can_review': false,
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      expect(request.method, 'GET');
      expect(
        request.url.path,
        '/v1/companies/company-id/travel/requests/request-id',
      );
      return http.Response(
        jsonEncode({
          'request': _travelRequest(status: 'approved', version: 3),
          'revisions': [
            {
              'revision': 2,
              'revision_kind': 'amendment',
              'branch_id': 'branch-original',
              'destination': 'Tyre',
              'business_purpose': 'Client meeting',
              'departure_on': '2032-06-03',
              'return_on': '2032-06-04',
              'project_id': 'project-original',
              'cost_center_id': 'cost-center-original',
              'estimated_amount': '125.50',
              'estimated_currency': 'USD',
              'approval_policy_id': 'policy-original',
              'approval_policy_version': 2,
              'submitted_by': 'submitter-original',
              'created_by': 'creator-original',
              'created_at': '2032-02-03T12:00:00Z',
            },
          ],
        }),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    addTearDown(client.close);

    await _pumpTravelPage(tester, client);
    await tester.tap(find.byKey(const ValueKey('travel-request-request-id')));
    await tester.pumpAndSettle();

    expect(find.byType(EmployeeTravelRequestDetailPage), findsOneWidget);
    expect(paths, contains('/v1/companies/company-id/travel/requests/request-id'));
    expect(find.textContaining('Amendment'), findsOneWidget);
    expect(find.text('Branch ID: branch-original'), findsOneWidget);
    expect(find.text('Submitter ID: submitter-original'), findsOneWidget);
    expect(find.text('Recorded by ID: creator-original'), findsOneWidget);
    expect(find.text('125.50 USD'), findsOneWidget);
    expect(find.textContaining('no actual costs, claims, or payments'), findsOneWidget);
  });

  testWidgets('detail renders empty history for a rejected request', (
    tester,
  ) async {
    final client = MockClient((request) async {
      if (request.url.path.endsWith('/travel/requests')) {
        return http.Response(
          jsonEncode({
            'requests': [_travelRequest(status: 'rejected', version: 3)],
            'capabilities': {
              'can_read': true,
              'can_manage': false,
              'can_review': false,
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      expect(request.method, 'GET');
      expect(
        request.url.path,
        '/v1/companies/company-id/travel/requests/request-id',
      );
      return http.Response(
        jsonEncode({
          'request': _travelRequest(status: 'rejected', version: 3),
          'revisions': [],
        }),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    addTearDown(client.close);

    await _pumpTravelPage(tester, client);
    await tester.tap(find.byKey(const ValueKey('travel-request-request-id')));
    await tester.pumpAndSettle();

    expect(find.textContaining('Rejected'), findsOneWidget);
    expect(find.text('No revisions are recorded.'), findsOneWidget);
  });

  testWidgets('retains amendment estimates after decision without rewriting history', (
    tester,
  ) async {
    final client = MockClient((request) async {
      if (request.url.path.endsWith('/travel/requests')) {
        return http.Response(
          jsonEncode({
            'requests': [_travelRequest(status: 'approved', version: 4)],
            'capabilities': {
              'can_read': true,
              'can_manage': false,
              'can_review': false,
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      expect(request.method, 'GET');
      return http.Response(
        jsonEncode({
          'request': _travelRequest(status: 'approved', version: 4),
          'revisions': [
            {
              'revision': 2,
              'revision_kind': 'amendment',
              'branch_id': 'branch-original',
              'destination': 'Tripoli',
              'business_purpose': 'Supplier visit',
              'departure_on': '2032-06-03',
              'return_on': '2032-06-04',
              'project_id': null,
              'cost_center_id': null,
              'estimated_amount': '125.50',
              'estimated_currency': 'USD',
              'approval_policy_id': 'policy-original',
              'approval_policy_version': 2,
              'submitted_by': 'submitter-original',
              'created_by': 'creator-original',
              'created_at': '2032-02-03T12:00:00Z',
            },
          ],
        }),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    addTearDown(client.close);

    await _pumpTravelPage(tester, client);
    await tester.tap(find.byKey(const ValueKey('travel-request-request-id')));
    await tester.pumpAndSettle();

    expect(find.textContaining('Approved'), findsOneWidget);
    expect(find.textContaining('Amendment'), findsOneWidget);
    expect(find.text('125.50 USD'), findsOneWidget);
    expect(find.text('Destination: Tripoli'), findsOneWidget);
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

    await _pumpTravelPage(
      tester,
      client,
      employee: _employeeAt('branch-authorized'),
    );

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

    await _pumpTravelPage(
      tester,
      client,
      employee: _employeeAt('branch-authorized'),
    );
    await tester.tap(find.byKey(const ValueKey('travel-request-add')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('travel-request-branch')));
    await tester.pumpAndSettle();

    expect(find.text('Company-wide (null)'), findsNothing);
    expect(find.text('Employee branch'), findsOneWidget);
    expect(find.text('Other managed branch'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('localizes pending approval and exposes cancellation in Arabic and French', (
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
