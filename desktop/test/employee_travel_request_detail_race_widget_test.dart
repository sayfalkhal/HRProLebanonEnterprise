import 'dart:async';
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

// Source-only regression for stale async refresh responses. NOT RUN.

class _TravelDetailRaceSession extends SessionController {
  @override
  String? build() => 'travel-detail-race-session';
}

const _companyId = '93000000-0000-4000-a000-000000000301';
const _employeeId = '91000000-0000-4000-a000-000000000301';
const _requestId = '94000000-0000-4000-a000-000000000301';
const _staleClaimId = '92000000-0000-4000-a000-000000000301';
const _detailPath =
    '/v1/companies/$_companyId/travel/requests/$_requestId';
const _linksPath = '$_detailPath/expense-claims';

const _company = Company(_companyId, 'TRAVEL-RACE', {
  'ar': 'شركة السفر',
  'en': 'Travel company',
  'fr': 'Société de voyage',
});
const _employee = EmployeeRecord(
  id: _employeeId,
  employeeNo: 'TRAVEL-RACE-01',
  status: 'active',
  hireDate: '2026-01-01',
  version: 1,
);

http.Response _json(Object value, int status) => http.Response.bytes(
  utf8.encode(jsonEncode(value)),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

Map<String, dynamic> _request() => {
  'id': _requestId,
  'employee_id': _employeeId,
  'destination': 'Synthetic destination',
  'business_purpose': 'Synthetic purpose',
  'departure_on': '2032-06-01',
  'return_on': '2032-06-02',
  'branch_id': null,
  'project_id': null,
  'cost_center_id': null,
  'estimated_amount': null,
  'estimated_currency': null,
  'status': 'approved',
  'version': 3,
  'current_revision': 1,
  'created_at': '2032-01-01T00:00:00Z',
  'updated_at': '2032-01-01T00:00:00Z',
};

Widget _app(MockClient client) => ProviderScope(
  overrides: [
    sessionProvider.overrideWith(_TravelDetailRaceSession.new),
    hostProvider.overrideWithValue(
      HostClient(
        Uri.parse('https://travel-detail-race-test.invalid'),
        client,
        allowLoopbackHttp: false,
      ),
    ),
  ],
  child: MaterialApp(
    locale: const Locale('en'),
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    home: EmployeeTravelRequestDetailPage(
      company: _company,
      employee: _employee,
      requestId: _requestId,
    ),
  ),
);

void main() {
  testWidgets(
    'older successful link read cannot replace a newer denied refresh',
    (tester) async {
      final oldLinks = Completer<http.Response>();
      var detailReads = 0;
      var linkReads = 0;
      final client = MockClient((request) async {
        if (request.method == 'GET' && request.url.path == _detailPath) {
          detailReads++;
          return _json({
            'request': _request(),
            'revisions': [],
            'capabilities': {
              'can_read': true,
              'can_manage': false,
              'can_review': false,
            },
          }, 200);
        }
        if (request.method == 'GET' && request.url.path == _linksPath) {
          linkReads++;
          if (linkReads == 1) return oldLinks.future;
          return _json({'error': 'forbidden'}, 403);
        }
        fail('Unexpected request: ${request.method} ${request.url.path}');
      });
      addTearDown(client.close);

      await tester.pumpWidget(_app(client));
      await tester.pump();
      await tester.pump();
      expect(detailReads, 1);
      expect(linkReads, 1);

      await tester.tap(
        find.byKey(const ValueKey('travel-request-detail-refresh')),
      );
      await tester.pump();
      await tester.pump();
      await tester.pumpAndSettle();
      expect(detailReads, 2);
      expect(linkReads, 2);
      expect(
        find.text('You cannot read linked claim metadata for this request.'),
        findsOneWidget,
      );

      oldLinks.complete(_json({
        'links': [
          {
            'id': 'synthetic-stale-link',
            'claim_id': _staleClaimId,
            'claim_status': 'approved',
            'claim_version': 2,
            'claim_revision': 3,
            'linked_at': '2032-02-03T12:00:00Z',
            'linked_by': 'synthetic-reviewer',
            'approved_travel_revision': 1,
            'review_required': false,
          },
        ],
        'capabilities': {'can_link': false},
      }, 200));
      await tester.pump();
      await tester.pumpAndSettle();

      expect(
        find.text('You cannot read linked claim metadata for this request.'),
        findsOneWidget,
      );
      expect(find.textContaining(_staleClaimId), findsNothing);
      expect(linkReads, 2);
      expect(tester.takeException(), isNull);
    },
  );
}
