import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/application/providers.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/l10n/generated/app_localizations.dart';
import 'package:hrpro_desktop/presentation/travel_review_queue_page.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

// Source-only widget cases. NOT RUN under the current execution gate.

class _TravelReviewSession extends SessionController {
  @override
  String? build() => 'travel-review-test-session';
}

const _reviewCompanyId = '97000000-0000-4000-a000-000000000011';
const _reviewRequestId = '97000000-0000-4000-a000-000000000012';
const _reviewBranchId = '97000000-0000-4000-a000-000000000013';
const _reviewQueuePath =
    '/v1/companies/$_reviewCompanyId/travel/review-queue';
const _reviewDecisionPath =
    '/v1/companies/$_reviewCompanyId/travel/requests/$_reviewRequestId/decision';

const _reviewCompany = Company(_reviewCompanyId, 'TRAVEL-TEST', {
  'ar': 'شركة السفر',
  'en': 'Travel company',
  'fr': 'Société de voyage',
});

Map<String, dynamic> _reviewRequest({
  String? branchId,
  int version = 4,
  int currentStep = 2,
}) => {
  'id': _reviewRequestId,
  'employee_id': '97000000-0000-4000-a000-000000000014',
  'branch_id': branchId,
  'destination': 'Tripoli',
  'business_purpose': 'Supplier meeting',
  'departure_on': '2032-06-10',
  'return_on': '2032-06-12',
  'estimated_amount': '125.2500',
  'estimated_currency': 'EUR',
  'version': version,
  'current_step': currentStep,
};

http.Response _json(Object value, int status) => http.Response.bytes(
  utf8.encode(jsonEncode(value)),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

Widget _app(MockClient client, {Locale locale = const Locale('en')}) =>
    ProviderScope(
      overrides: [
        sessionProvider.overrideWith(_TravelReviewSession.new),
        hostProvider.overrideWithValue(
          HostClient(
            Uri.parse('https://travel-review-test.invalid'),
            client,
            allowLoopbackHttp: false,
          ),
        ),
      ],
      child: MaterialApp(
        locale: locale,
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: TravelReviewQueuePage(company: _reviewCompany),
      ),
    );

Future<void> _mount(WidgetTester tester, MockClient client, {Locale locale = const Locale('en')}) async {
  addTearDown(client.close);
  await tester.pumpWidget(_app(client, locale: locale));
  await tester.pumpAndSettle();
}

Future<void> _selectScope(WidgetTester tester, String label) async {
  await tester.tap(find.byKey(const ValueKey('travel-review-queue-scope')));
  await tester.pumpAndSettle();
  await tester.tap(find.text(label).last);
  await tester.pumpAndSettle();
}

Future<void> _expectOverlongRuneReasonBlocked(
  WidgetTester tester, {
  required Locale locale,
  required String scopeLabel,
  required String expectedMessage,
}) async {
  http.Request? decision;
  final client = MockClient((request) async {
    if (request.method == 'GET' && request.url.path == _reviewQueuePath) {
      return _json({
        'requests': [_reviewRequest()],
        'capabilities': {'can_review': true},
      }, 200);
    }
    decision = request;
    return _json({'request': {'id': _reviewRequestId}}, 200);
  });

  await _mount(tester, client, locale: locale);
  await _selectScope(tester, scopeLabel);
  await tester.tap(find.byKey(const ValueKey('travel-review-queue-load')));
  await tester.pumpAndSettle();
  await tester.tap(
    find.byKey(const ValueKey('travel-review-reject-$_reviewRequestId')),
  );
  await tester.pumpAndSettle();
  await tester.enterText(
    find.byKey(const ValueKey('travel-review-reject-reason')),
    List.filled(300, '👨‍👩‍👧‍👦').join(),
  );
  await tester.tap(find.byKey(const ValueKey('travel-review-reject-confirm')));
  await tester.pumpAndSettle();

  expect(List.filled(300, '👨‍👩‍👧‍👦').join().runes.length, greaterThan(2000));
  expect(decision, isNull);
  expect(find.text(expectedMessage), findsOneWidget);
  expect(find.byKey(const ValueKey('travel-review-reject-reason')), findsOneWidget);
  expect(tester.takeException(), isNull);
}

void main() {
  testWidgets('reject reason rune limit is localized in English', (tester) async {
    await _expectOverlongRuneReasonBlocked(
      tester,
      locale: const Locale('en'),
      scopeLabel: 'Company-wide requests only',
      expectedMessage: 'The rejection reason must be at most 2000 Unicode code points.',
    );
  });

  testWidgets('reject reason rune limit is localized in Arabic', (tester) async {
    await _expectOverlongRuneReasonBlocked(
      tester,
      locale: const Locale('ar'),
      scopeLabel: 'طلبات الشركة فقط',
      expectedMessage: 'يجب ألا يتجاوز سبب الرفض 2000 رمز Unicode.',
    );
  });

  testWidgets('reject reason rune limit is localized in French', (tester) async {
    await _expectOverlongRuneReasonBlocked(
      tester,
      locale: const Locale('fr'),
      scopeLabel: 'Demandes entreprise uniquement',
      expectedMessage: 'Le motif de rejet ne peut pas dépasser 2 000 points de code Unicode.',
    );
  });

  testWidgets('company scope is explicit and approve uses request version', (tester) async {
    final queueUris = <Uri>[];
    http.Request? decision;
    var queueReads = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _reviewQueuePath) {
        queueUris.add(request.url);
        queueReads++;
        return _json({
          'requests': queueReads == 1
              ? [_reviewRequest(currentStep: 2)]
              : [],
          'capabilities': {'can_review': true},
        }, 200);
      }
      expect(request.method, 'POST');
      expect(request.url.path, _reviewDecisionPath);
      decision = request;
      return _json({'request': {'id': _reviewRequestId}}, 200);
    });

    await _mount(tester, client);
    expect(queueUris, isEmpty);
    await _selectScope(tester, 'Company-wide requests only');
    await tester.tap(find.byKey(const ValueKey('travel-review-queue-load')));
    await tester.pumpAndSettle();

    expect(queueUris.single.queryParameters, isEmpty);
    expect(find.text('Tripoli'), findsOneWidget);
    expect(
      find.text('Employee ID: 97000000-0000-4000-a000-000000000014'),
      findsOneWidget,
    );
    expect(find.text('Supplier meeting'), findsOneWidget);
    expect(find.textContaining('Current step 2'), findsOneWidget);
    expect(find.textContaining('125.2500 EUR'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('travel-review-approve-$_reviewRequestId')));
    await tester.pumpAndSettle();
    expect(decision, isNotNull);
    expect(decision!.headers['if-match'], '4');
    expect(decision!.headers['x-operation-id'], matches(RegExp(r'^[0-9a-f-]{36}$')));
    expect(jsonDecode(decision!.body), {'decision': 'approved', 'reason': null});
    expect(queueUris, hasLength(2));
    expect(find.text('No pending review steps are assigned to you in this scope.'), findsOneWidget);
  });

  testWidgets('employee identifier is localized in Arabic', (tester) async {
    final client = MockClient((request) async => _json({
      'requests': [_reviewRequest()],
      'capabilities': {'can_review': true},
    }, 200));

    await _mount(tester, client, locale: const Locale('ar'));
    await _selectScope(tester, 'طلبات الشركة فقط');
    await tester.tap(find.byKey(const ValueKey('travel-review-queue-load')));
    await tester.pumpAndSettle();

    expect(
      find.text('معرّف الموظف: 97000000-0000-4000-a000-000000000014'),
      findsOneWidget,
    );
  });

  testWidgets('branch scope requests only the selected branch', (tester) async {
    Uri? queueUri;
    final client = MockClient((request) async {
      expect(request.method, 'GET');
      expect(request.url.path, _reviewQueuePath);
      queueUri = request.url;
      return _json({
        'requests': [
          _reviewRequest(branchId: _reviewBranchId, currentStep: 1),
        ],
        'capabilities': {'can_review': true},
      }, 200);
    });

    await _mount(tester, client, locale: const Locale('fr'));
    await _selectScope(tester, 'Succursale précise');
    await tester.enterText(
      find.byKey(const ValueKey('travel-review-queue-branch-id')),
      'not-a-uuid',
    );
    await tester.tap(find.byKey(const ValueKey('travel-review-queue-load')));
    await tester.pumpAndSettle();
    expect(queueUri, isNull);
    expect(find.text('Saisissez un UUID valide pour la succursale sélectionnée.'), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey('travel-review-queue-branch-id')),
      _reviewBranchId,
    );
    await tester.tap(find.byKey(const ValueKey('travel-review-queue-load')));
    await tester.pumpAndSettle();
    expect(queueUri?.queryParameters, {'branch_id': _reviewBranchId});
    expect(find.text('Tripoli'), findsOneWidget);
    expect(
      find.text('ID du salarié: 97000000-0000-4000-a000-000000000014'),
      findsOneWidget,
    );
    expect(find.text('Approuver'), findsOneWidget);
  });

  testWidgets('uppercase branch UUID normalizes to stored branch scope', (
    tester,
  ) async {
    Uri? queueUri;
    final client = MockClient((request) async {
      expect(request.method, 'GET');
      expect(request.url.path, _reviewQueuePath);
      queueUri = request.url;
      return _json({
        'requests': [
          _reviewRequest(branchId: _reviewBranchId),
        ],
        'capabilities': {'can_review': true},
      }, 200);
    });

    await _mount(tester, client);
    await _selectScope(tester, 'Specific branch');
    await tester.enterText(
      find.byKey(const ValueKey('travel-review-queue-branch-id')),
      _reviewBranchId.toUpperCase(),
    );
    await tester.tap(find.byKey(const ValueKey('travel-review-queue-load')));
    await tester.pumpAndSettle();

    expect(queueUri?.queryParameters, {'branch_id': _reviewBranchId});
    expect(find.text('Tripoli'), findsOneWidget);
    expect(find.byKey(const ValueKey('travel-review-approve-$_reviewRequestId')),
        findsOneWidget);
  });

  testWidgets('reject requires a reason and posts exact rejection decision', (tester) async {
    http.Request? decision;
    final client = MockClient((request) async {
      if (request.method == 'GET') {
        return _json({
          'requests': [_reviewRequest()],
          'capabilities': {'can_review': true},
        }, 200);
      }
      decision = request;
      return _json({'request': {'id': _reviewRequestId}}, 200);
    });

    await _mount(tester, client, locale: const Locale('ar'));
    await _selectScope(tester, 'طلبات الشركة فقط');
    await tester.tap(find.byKey(const ValueKey('travel-review-queue-load')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('travel-review-reject-$_reviewRequestId')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('travel-review-reject-confirm')));
    await tester.pumpAndSettle();
    expect(decision, isNull);
    expect(find.text('سبب الرفض مطلوب.'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('travel-review-reject-reason')),
      'التقدير لا يطابق الغرض المقدم.',
    );
    await tester.tap(find.byKey(const ValueKey('travel-review-reject-confirm')));
    await tester.pumpAndSettle();
    expect(decision!.headers['if-match'], '4');
    expect(jsonDecode(decision!.body), {
      'decision': 'rejected',
      'reason': 'التقدير لا يطابق الغرض المقدم.',
    });
  });

  testWidgets('ambiguous decision retry reuses the same operation ID', (tester) async {
    final operationIds = <String?>[];
    var decisionCount = 0;
    var queueReads = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET') {
        queueReads++;
        return _json({
          'requests': queueReads == 1 ? [_reviewRequest()] : [],
          'capabilities': {'can_review': true},
        }, 200);
      }
      operationIds.add(request.headers['x-operation-id']);
      decisionCount++;
      if (decisionCount == 1) {
        throw http.ClientException('synthetic response lost');
      }
      return _json({'request': {'id': _reviewRequestId}}, 200);
    });

    await _mount(tester, client);
    await _selectScope(tester, 'Company-wide requests only');
    await tester.tap(find.byKey(const ValueKey('travel-review-queue-load')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('travel-review-approve-$_reviewRequestId')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('travel-review-approve-$_reviewRequestId')));
    await tester.pumpAndSettle();

    expect(operationIds, hasLength(2));
    expect(operationIds.first, isNotEmpty);
    expect(operationIds[1], operationIds.first);
    expect(queueReads, 2);
  });

  testWidgets('stale decision refreshes the assigned queue before retry', (tester) async {
    var queueReads = 0;
    final operationIds = <String?>[];
    final client = MockClient((request) async {
      if (request.method == 'GET') {
        queueReads++;
        return _json({
          'requests': [
            _reviewRequest(
              version: queueReads == 1 ? 4 : 5,
              currentStep: queueReads == 1 ? 2 : 3,
            ),
          ],
          'capabilities': {'can_review': true},
        }, 200);
      }
      operationIds.add(request.headers['x-operation-id']);
      return operationIds.length == 1
          ? _json({'error': 'travel_conflict'}, 409)
          : _json({'request': {'id': _reviewRequestId}}, 200);
    });

    await _mount(tester, client);
    await _selectScope(tester, 'Company-wide requests only');
    await tester.tap(find.byKey(const ValueKey('travel-review-queue-load')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('travel-review-approve-$_reviewRequestId')));
    await tester.pumpAndSettle();

    expect(queueReads, 2);
    expect(find.textContaining('Current step 3 · request version 5'), findsOneWidget);
    expect(find.textContaining('queue was refreshed'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('travel-review-approve-$_reviewRequestId')));
    await tester.pumpAndSettle();
    expect(operationIds, hasLength(2));
    expect(operationIds[1], isNot(operationIds.first));
  });

  testWidgets('changing branch clears the prior scoped queue immediately', (tester) async {
    final client = MockClient((request) async => _json({
      'requests': [
        _reviewRequest(branchId: _reviewBranchId),
      ],
      'capabilities': {'can_review': true},
    }, 200));

    await _mount(tester, client);
    await _selectScope(tester, 'Specific branch');
    await tester.enterText(
      find.byKey(const ValueKey('travel-review-queue-branch-id')),
      _reviewBranchId,
    );
    await tester.tap(find.byKey(const ValueKey('travel-review-queue-load')));
    await tester.pumpAndSettle();
    expect(find.text('Supplier meeting'), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey('travel-review-queue-branch-id')),
      '97000000-0000-4000-a000-000000000015',
    );
    await tester.pumpAndSettle();
    expect(find.text('Supplier meeting'), findsNothing);
    expect(find.byKey(const ValueKey('travel-review-approve-$_reviewRequestId')), findsNothing);
  });

  testWidgets('denied scope does not display queue rows or decision controls', (tester) async {
    final client = MockClient((request) async {
      return _json({'error': 'forbidden'}, 403);
    });

    await _mount(tester, client);
    await _selectScope(tester, 'Company-wide requests only');
    await tester.tap(find.byKey(const ValueKey('travel-review-queue-load')));
    await tester.pumpAndSettle();

    expect(find.text('You cannot review requests in this scope.'), findsOneWidget);
    expect(find.text('Supplier meeting'), findsNothing);
    expect(find.byKey(const ValueKey('travel-review-approve-$_reviewRequestId')), findsNothing);
  });

  testWidgets('false can_review envelope suppresses rows and decision controls', (tester) async {
    final client = MockClient((request) async => _json({
      'requests': [_reviewRequest()],
      'capabilities': {'can_review': false},
    }, 200));

    await _mount(tester, client);
    await _selectScope(tester, 'Company-wide requests only');
    await tester.tap(find.byKey(const ValueKey('travel-review-queue-load')));
    await tester.pumpAndSettle();

    expect(find.text('You cannot review requests in this scope.'), findsOneWidget);
    expect(find.text('Supplier meeting'), findsNothing);
    expect(find.byKey(const ValueKey('travel-review-approve-$_reviewRequestId')), findsNothing);
    expect(find.byKey(const ValueKey('travel-review-reject-$_reviewRequestId')), findsNothing);
  });
}
