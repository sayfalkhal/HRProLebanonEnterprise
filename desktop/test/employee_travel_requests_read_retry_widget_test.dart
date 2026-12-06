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

// Source-only request-list recovery coverage. NOT RUN under the owner gate.

final class _TravelListRetrySession extends SessionController {
  @override
  String? build() => 'travel-list-retry-session';
}

const _companyId = '99000000-0000-4000-a000-000000000001';
const _employeeId = '99000000-0000-4000-a000-000000000002';
const _company = Company(_companyId, 'TRAVEL', {
  'ar': 'شركة السفر',
  'en': 'Travel company',
  'fr': 'Société de voyage',
});
const _employee = EmployeeRecord(
  id: _employeeId,
  employeeNo: 'EMP-990',
  status: 'active',
  hireDate: '2025-01-01',
  version: 3,
);
const _requestsPath = '/v1/companies/$_companyId/travel/requests';

http.Response _json(Object value, [int status = 200]) => http.Response.bytes(
  utf8.encode(jsonEncode(value)),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

Map<String, Object?> _request() => {
  'id': '99000000-0000-4000-a000-000000000003',
  'employee_id': _employeeId,
  'destination': 'Tripoli',
  'business_purpose': 'Supplier meeting',
  'departure_on': '2032-06-10',
  'return_on': '2032-06-12',
  'branch_id': null,
  'project_id': null,
  'cost_center_id': null,
  'estimated_amount': null,
  'estimated_currency': null,
  'status': 'draft',
  'version': 1,
  'current_revision': 1,
  'created_at': '2032-01-01T00:00:00Z',
  'updated_at': '2032-01-01T00:00:00Z',
};

Future<void> _expectTravelListRetry(
  WidgetTester tester, {
  required String locale,
  required String error,
  required String retry,
  required String status,
}) async {
  var reads = 0;
  final client = MockClient((request) async {
    expect(request.method, 'GET');
    expect(request.url.path, _requestsPath);
    expect(request.url.queryParameters, {'employee_id': _employeeId});
    reads++;
    if (reads == 1) return _json({'error': 'synthetic_unavailable'}, 503);
    return _json({
      'requests': [_request()],
      'capabilities': {
        'can_read': true,
        'can_manage': false,
        'can_review': false,
      },
    });
  });
  addTearDown(client.close);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sessionProvider.overrideWith(_TravelListRetrySession.new),
        hostProvider.overrideWithValue(
          HostClient(
            Uri.parse('https://travel-list-retry.test'),
            client,
            allowLoopbackHttp: false,
          ),
        ),
      ],
      child: MaterialApp(
        locale: Locale(locale),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: const EmployeeTravelRequestsPage(
          company: _company,
          employee: _employee,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();

  expect(reads, 1);
  expect(find.text(error), findsOneWidget);
  expect(find.text(retry), findsOneWidget);
  expect(find.text('Tripoli'), findsNothing);
  await tester.tap(find.byKey(const ValueKey('travel-requests-retry')));
  await tester.pumpAndSettle();

  expect(reads, 2);
  expect(find.text(error), findsNothing);
  expect(find.text('Tripoli'), findsOneWidget);
  expect(find.text(status), findsOneWidget);
  expect(find.text('synthetic_unavailable'), findsNothing);
  expect(tester.takeException(), isNull);
}

void main() {
  testWidgets('travel request list recovers after failure in Arabic', (tester) async {
    await _expectTravelListRetry(
      tester,
      locale: 'ar',
      error: 'تعذّر تحميل طلبات السفر أو حفظ التغيير.',
      retry: 'إعادة المحاولة',
      status: 'مسودة',
    );
  });

  testWidgets('travel request list recovers after failure in English', (tester) async {
    await _expectTravelListRetry(
      tester,
      locale: 'en',
      error: 'Travel requests could not be loaded or saved.',
      retry: 'Retry',
      status: 'Draft',
    );
  });

  testWidgets('travel request list recovers after failure in French', (tester) async {
    await _expectTravelListRetry(
      tester,
      locale: 'fr',
      error: 'Impossible de charger les demandes ou d’enregistrer la modification.',
      retry: 'Réessayer',
      status: 'Brouillon',
    );
  });
}
