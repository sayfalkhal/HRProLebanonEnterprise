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

class _TravelLinkSession extends SessionController {
  @override
  String? build() => 'travel-link-widget-session';
}

const _company = Company('company-id', 'LB01', {
  'ar': 'شركة الاختبار',
  'en': 'Test company',
  'fr': 'Société test',
});
const _employee = EmployeeRecord(
  id: 'employee-id',
  employeeNo: 'TRAVEL-01',
  status: 'active',
  hireDate: '2025-01-01',
  version: 3,
);
const _detailPath =
    '/v1/companies/company-id/travel/requests/request-id';
const _linksPath = '$_detailPath/expense-claims';
const _claimsPath =
    '/v1/companies/company-id/employees/employee-id/expense-claims';

http.Response _json(Object value, int status) => http.Response(
  jsonEncode(value),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

Map<String, dynamic> _request({int version = 4}) => {
  'id': 'request-id',
  'employee_id': 'employee-id',
  'destination': 'Beirut',
  'business_purpose': 'Client meeting',
  'departure_on': '2032-06-01',
  'return_on': '2032-06-02',
  'branch_id': null,
  'project_id': null,
  'cost_center_id': null,
  'estimated_amount': null,
  'estimated_currency': null,
  'status': 'approved',
  'version': version,
  'current_revision': 1,
  'created_at': '2032-01-01T00:00:00Z',
  'updated_at': '2032-01-01T00:00:00Z',
};

Map<String, dynamic> _detail({int version = 4}) => {
  'request': _request(version: version),
  'revisions': const [],
  'capabilities': {
    'can_read': true,
    'can_manage': false,
    'can_review': false,
  },
};

Map<String, dynamic> _link({
  String claimId = 'claim-linked',
  bool reviewRequired = true,
  bool includeSyntheticPrivateFields = false,
}) => {
  'id': 'link-id',
  'claim_id': claimId,
  'claim_status': 'draft',
  'claim_version': 3,
  'claim_revision': 1,
  'linked_at': '2032-02-03T12:00:00Z',
  'linked_by': 'actor-id',
  'approved_travel_revision': 1,
  'review_required': reviewRequired,
  if (includeSyntheticPrivateFields) ...{
    'amount': '999.99',
    'currency': 'USD',
    'payment_reference': 'PAYMENT_PRIVATE_SENTINEL',
    'receipt_id': 'RECEIPT_PRIVATE_SENTINEL',
  },
};

Map<String, dynamic> _links({
  bool canLink = false,
  List<Map<String, dynamic>> links = const [],
}) => {
  'links': links,
  'capabilities': {'can_link': canLink},
};

Map<String, dynamic> _claims({int version = 7}) => {
  'claims': [
    {
      'id': 'claim-draft',
      'status': 'draft',
      'version': version,
      'current_revision': 1,
      'branch_id_at_submission': null,
      'submitted_by': 'actor-id',
      'created_at': '2032-02-03T12:00:00Z',
      'updated_at': '2032-02-03T12:00:00Z',
    },
  ],
  'capabilities': {
    'can_read': true,
    'can_create_draft': true,
    'can_revise_draft': true,
    'can_withdraw_draft': true,
  },
};

Future<void> _openDetail(
  WidgetTester tester,
  http.Client client, {
  Locale locale = const Locale('en'),
}) async {
  addTearDown(client.close);
  await tester.binding.setSurfaceSize(const Size(1400, 1100));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sessionProvider.overrideWith(_TravelLinkSession.new),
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
        home: EmployeeTravelRequestDetailPage(
          company: _company,
          employee: _employee,
          requestId: 'request-id',
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  for (final localeCase in [
    (
      locale: const Locale('en'),
      status: 'Draft',
      version: 'Version 3',
      notice:
          'This claim needs manual review because the trip eligibility changed or the trip was cancelled. The link was not reversed automatically.',
    ),
    (
      locale: const Locale('ar'),
      status: 'مسودة',
      version: 'الإصدار 3',
      notice:
          'تتطلب هذه المطالبة مراجعة يدوية بسبب تغيير في أهلية الرحلة أو إلغائها. لم يتم عكس الربط تلقائياً.',
    ),
    (
      locale: const Locale('fr'),
      status: 'Brouillon',
      version: 'Version 3',
      notice:
          'Cette note nécessite une vérification manuelle, car l’admissibilité du voyage a changé ou le voyage a été annulé. Le lien n’a pas été annulé automatiquement.',
    ),
  ]) {
    testWidgets(
      'renders review-required link metadata in ${localeCase.locale.languageCode} without financial fields',
      (tester) async {
        final paths = <String>[];
        final client = MockClient((request) async {
          paths.add(request.url.path);
          if (request.method == 'GET' && request.url.path == _detailPath) {
            return _json(_detail(), 200);
          }
          if (request.method == 'GET' && request.url.path == _linksPath) {
            return _json(
              _links(
                links: [
                  _link(includeSyntheticPrivateFields: true),
                ],
              ),
              200,
            );
          }
          fail('Unexpected request ${request.method} ${request.url.path}');
        });

        await _openDetail(tester, client, locale: localeCase.locale);

        expect(find.textContaining('claim-linked'), findsOneWidget);
        expect(find.textContaining(localeCase.status), findsOneWidget);
        expect(find.textContaining(localeCase.version), findsOneWidget);
        expect(find.text(localeCase.notice), findsOneWidget);
        expect(find.byKey(const ValueKey('travel-expense-claim-picker')), findsNothing);
        expect(find.byKey(const ValueKey('travel-expense-claim-link-submit')), findsNothing);
        expect(find.textContaining('999.99'), findsNothing);
        expect(find.textContaining('USD'), findsNothing);
        expect(find.textContaining('PAYMENT_PRIVATE_SENTINEL'), findsNothing);
        expect(find.textContaining('RECEIPT_PRIVATE_SENTINEL'), findsNothing);
        expect(paths, [_detailPath, _linksPath]);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('server can_link false prevents claim enumeration and linking UI', (
    tester,
  ) async {
    final paths = <String>[];
    final client = MockClient((request) async {
      paths.add(request.url.path);
      if (request.method == 'GET' && request.url.path == _detailPath) {
        return _json(_detail(), 200);
      }
      if (request.method == 'GET' && request.url.path == _linksPath) {
        return _json(_links(canLink: false), 200);
      }
      fail('Unexpected request ${request.method} ${request.url.path}');
    });

    await _openDetail(tester, client);

    expect(paths, [_detailPath, _linksPath]);
    expect(paths, isNot(contains(_claimsPath)));
    expect(find.byKey(const ValueKey('travel-expense-claim-picker')), findsNothing);
    expect(find.byKey(const ValueKey('travel-expense-claim-link-submit')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('denied detail refresh clears stale request and skips claim enumeration', (
    tester,
  ) async {
    var detailReads = 0;
    final paths = <String>[];
    final client = MockClient((request) async {
      paths.add(request.url.path);
      if (request.method == 'GET' && request.url.path == _detailPath) {
        detailReads++;
        return detailReads == 1
            ? _json(_detail(), 200)
            : _json({'error': 'forbidden'}, 403);
      }
      if (request.method == 'GET' && request.url.path == _linksPath) {
        return _json(_links(canLink: true), 200);
      }
      if (request.method == 'GET' && request.url.path == _claimsPath) {
        return _json(_claims(), 200);
      }
      fail('Unexpected request ${request.method} ${request.url.path}');
    });

    await _openDetail(tester, client);
    expect(find.text('Beirut'), findsOneWidget);
    expect(find.byKey(const ValueKey('travel-expense-claim-picker')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('travel-request-detail-refresh')));
    await tester.pumpAndSettle();

    expect(paths, [_detailPath, _linksPath, _claimsPath, _detailPath]);
    expect(find.text('Beirut'), findsNothing);
    expect(find.byKey(const ValueKey('travel-expense-claim-picker')), findsNothing);
    expect(
      find.text('You are not authorized to read this history.'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('stale link conflict requires refresh and uses refreshed versions', (
    tester,
  ) async {
    var detailReads = 0;
    var claimReads = 0;
    var linkReads = 0;
    var postCount = 0;
    final postedVersions = <String?>[];
    final postedClaimVersions = <int>[];
    final operationIds = <String?>[];
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _detailPath) {
        detailReads++;
        return _json(_detail(version: detailReads == 1 ? 4 : 5), 200);
      }
      if (request.method == 'GET' && request.url.path == _linksPath) {
        linkReads++;
        return _json(
          _links(
            canLink: true,
            links: linkReads == 3
                ? [_link(claimId: 'claim-draft', reviewRequired: false)]
                : const [],
          ),
          200,
        );
      }
      if (request.method == 'GET' && request.url.path == _claimsPath) {
        claimReads++;
        return _json(_claims(version: claimReads == 1 ? 7 : 8), 200);
      }
      if (request.method == 'POST' && request.url.path == _linksPath) {
        postCount++;
        postedVersions.add(request.headers['if-match']);
        operationIds.add(request.headers['x-operation-id']);
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        expect(body.keys.toSet(), {'claim_id', 'claim_version'});
        expect(body['claim_id'], 'claim-draft');
        postedClaimVersions.add(body['claim_version'] as int);
        if (postCount == 1) {
          return _json({'error': 'travel_request_conflict'}, 409);
        }
        return _json({
          'link': {
            'id': 'link-id',
            'travel_request_id': 'request-id',
            'claim_id': 'claim-draft',
            'claim_version': 8,
            'travel_version': 5,
          },
        }, 201);
      }
      fail('Unexpected request ${request.method} ${request.url.path}');
    });

    await _openDetail(tester, client);
    await tester.tap(find.byKey(const ValueKey('travel-expense-claim-picker')));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('claim-draft'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('travel-expense-claim-link-submit')));
    await tester.pumpAndSettle();

    expect(postCount, 1);
    expect(postedVersions, ['4']);
    expect(postedClaimVersions, [7]);
    expect(operationIds.single, matches(RegExp(r'^[a-f0-9-]{36}$')));
    expect(
      find.text('The request or claim changed. Refresh before retrying.'),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('travel-request-detail-refresh')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('travel-expense-claim-picker')));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('claim-draft'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('travel-expense-claim-link-submit')));
    await tester.pumpAndSettle();

    expect(postCount, 2);
    expect(postedVersions, ['4', '5']);
    expect(postedClaimVersions, [7, 8]);
    expect(operationIds.last, matches(RegExp(r'^[a-f0-9-]{36}$')));
    expect(operationIds.last, isNot(operationIds.first));
    expect(detailReads, 3);
    expect(linkReads, 3);
    expect(claimReads, 3);
    expect(
      find.byKey(const ValueKey('travel-expense-link-claim-draft')),
      findsOneWidget,
    );
    expect(find.textContaining('claim-draft'), findsOneWidget);
    expect(find.byKey(const ValueKey('travel-expense-claim-link-submit')), findsNothing);
    expect(find.text('No eligible drafts exist in this request scope.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
