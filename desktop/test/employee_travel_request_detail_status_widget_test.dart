import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/application/providers.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/l10n/generated/app_localizations.dart';
import 'package:hrpro_desktop/presentation/employee_travel_request_detail_page.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _TravelDetailStatusSession extends SessionController {
  @override
  String? build() => 'travel-detail-status-test-session';
}

const _companyId = '93000000-0000-4000-a000-000000000301';
const _requestId = '94000000-0000-4000-a000-000000000301';
const _unknownStatus = 'future_server_status_code';
const _company = Company(_companyId, 'TRAVEL-STATUS', {
  'ar': 'شركة اختبار السفر',
  'en': 'Travel status test company',
  'fr': 'Société de test voyage',
});

Map<String, dynamic> _request() => {
  'id': _requestId,
  'employee_id': '95000000-0000-4000-a000-000000000301',
  'destination': 'Beirut',
  'business_purpose': 'Customer meeting',
  'departure_on': '2032-06-01',
  'return_on': '2032-06-02',
  'branch_id': null,
  'project_id': null,
  'cost_center_id': null,
  'estimated_amount': null,
  'estimated_currency': null,
  'status': _unknownStatus,
  'version': 1,
  'current_revision': 1,
  'created_at': '2032-01-01T00:00:00Z',
  'updated_at': '2032-01-01T00:00:00Z',
};

http.Response _json(Object value) => http.Response.bytes(
  utf8.encode(jsonEncode(value)),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

Widget _app(MockClient client, Locale locale) => ProviderScope(
  overrides: [
    sessionProvider.overrideWith(_TravelDetailStatusSession.new),
    hostProvider.overrideWithValue(
      HostClient(
        Uri.parse('https://travel-detail-status-test.invalid'),
        client,
        allowLoopbackHttp: false,
      ),
    ),
  ],
  child: MaterialApp(
    locale: locale,
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    home: const EmployeeTravelRequestDetailPage(
      company: _company,
      requestId: _requestId,
    ),
  ),
);

void main() {
  const expected = {
    'en': 'Other status',
    'ar': 'حالة أخرى',
    'fr': 'Autre état',
  };

  testWidgets(
    'unknown detail status uses a localized fallback in Arabic, English, and French',
    (tester) async {
      for (final locale in ['en', 'ar', 'fr']) {
        final client = MockClient((request) async {
          expect(request.method, 'GET');
          expect(
            request.url.path,
            '/v1/companies/$_companyId/travel/requests/$_requestId',
          );
          return _json({'request': _request(), 'revisions': []});
        });
        addTearDown(client.close);

        await tester.pumpWidget(_app(client, Locale(locale)));
        await tester.pumpAndSettle();

        expect(find.textContaining(expected[locale]!), findsOneWidget);
        expect(find.text(_unknownStatus), findsNothing);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      }
    },
  );
}
