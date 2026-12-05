import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/application/providers.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/l10n/generated/app_localizations.dart';
import 'package:hrpro_desktop/presentation/expense_claim_workflow.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

// Source-only regression cases. NOT RUN under the current execution gate.

class _ExpenseWorkflowSession extends SessionController {
  @override
  String? build() => 'expense-workflow-widget-session';
}

const _companyId = '93000000-0000-4000-a000-000000000001';
const _branchId = '93000000-0000-4000-a000-000000000002';
const _employeeId = '93000000-0000-4000-a000-000000000003';
const _claimId = '93000000-0000-4000-a000-000000000004';
const _company = Company(_companyId, 'F42', {
  'ar': 'شركة مصاريف',
  'en': 'Expense company',
  'fr': 'Entreprise de frais',
});
const _categoryPath = '/v1/companies/$_companyId/expense-claim-categories';
const _currencyPath = '/v1/companies/$_companyId/expense-claim-currencies';
const _policyPath = '/v1/companies/$_companyId/expense-claim-review-policies';
const _queuePath = '/v1/companies/$_companyId/expense-claim-review-queue';
const _reviewPath =
    '/v1/companies/$_companyId/employees/$_employeeId/expense-claims/$_claimId/review';

http.Response _json(Object value, int status) => http.Response.bytes(
  utf8.encode(jsonEncode(value)),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

Widget _app(Widget page, MockClient client, {Locale locale = const Locale('en')}) =>
    ProviderScope(
      overrides: [
        sessionProvider.overrideWith(_ExpenseWorkflowSession.new),
        hostProvider.overrideWithValue(
          HostClient(
            Uri.parse('https://expense-workflow-test.invalid'),
            client,
            allowLoopbackHttp: false,
          ),
        ),
      ],
      child: MaterialApp(
        locale: locale,
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: page,
      ),
    );

Future<void> _mount(WidgetTester tester, Widget page, MockClient client,
    {Locale locale = const Locale('en')}) async {
  addTearDown(client.close);
  await tester.pumpWidget(_app(page, client, locale: locale));
  await tester.pumpAndSettle();
}

Future<void> _expectLongRejectionReasonBlocked(
  WidgetTester tester, {
  required Locale locale,
  required String expectedMessage,
  required String reason,
}) async {
  http.Request? mutation;
  final client = MockClient((request) async {
    if (request.method == 'GET' && request.url.path == _queuePath) {
      return _json({
        'claims': [
          {
            'claim_id': _claimId,
            'employee_id': _employeeId,
            'branch_id_at_submission': _branchId,
            'status': 'submitted',
            'incurred_on': '2026-12-02',
            'amount': '17.5000',
            'currency': 'XYZ',
            'category_id': 'category-1',
            'purpose': 'Synthetic rejection purpose',
            'version': 9,
            'revision': 2,
            'cycle': 1,
            'current_step': 1,
            'step_count': 2,
          },
        ],
        'capabilities': {'can_review': true},
      }, 200);
    }
    mutation = request;
    return _json({'claim': {'id': _claimId, 'status': 'rejected', 'version': 10}}, 200);
  });

  await _mount(
    tester,
    ExpenseClaimReviewQueuePage(company: _company),
    client,
    locale: locale,
  );
  await tester.tap(find.byKey(const ValueKey('expense-review-queue-load')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(ValueKey('expense-review-reject-$_claimId')));
  await tester.pumpAndSettle();
  await tester.enterText(
    find.byKey(const ValueKey('expense-review-rejection-reason')),
    reason,
  );
  await tester.tap(find.byKey(const ValueKey('expense-review-confirm-reject')));
  await tester.pumpAndSettle();

  expect(mutation, isNull);
  expect(find.text(expectedMessage), findsOneWidget);
  expect(find.byKey(const ValueKey('expense-review-rejection-reason')), findsOneWidget);
  expect(tester.takeException(), isNull);
}

Future<void> _expectAstralReasonWithinRuneLimitAllowed(
  WidgetTester tester,
) async {
  final reason = List.filled(1001, '😀').join();
  http.Request? mutation;
  final client = MockClient((request) async {
    if (request.method == 'GET' && request.url.path == _queuePath) {
      return _json({
        'claims': [
          {
            'claim_id': _claimId,
            'employee_id': _employeeId,
            'branch_id_at_submission': _branchId,
            'status': 'submitted',
            'incurred_on': '2026-12-02',
            'amount': '17.5000',
            'currency': 'XYZ',
            'category_id': 'category-1',
            'purpose': 'Synthetic rejection purpose',
            'version': 9,
            'revision': 2,
            'cycle': 1,
            'current_step': 1,
            'step_count': 2,
          },
        ],
        'capabilities': {'can_review': true},
      }, 200);
    }
    mutation = request;
    return _json({
      'claim': {'id': _claimId, 'status': 'rejected', 'version': 10},
    }, 200);
  });

  await _mount(
    tester,
    ExpenseClaimReviewQueuePage(company: _company),
    client,
  );
  await tester.tap(find.byKey(const ValueKey('expense-review-queue-load')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(ValueKey('expense-review-reject-$_claimId')));
  await tester.pumpAndSettle();
  await tester.enterText(
    find.byKey(const ValueKey('expense-review-rejection-reason')),
    reason,
  );
  await tester.tap(find.byKey(const ValueKey('expense-review-confirm-reject')));
  await tester.pumpAndSettle();

  expect(reason.runes.length, 1001);
  expect(reason.length, greaterThan(2000));
  expect(mutation, isNotNull);
  expect(mutation!.method, 'POST');
  expect(mutation!.url.path, _reviewPath);
  expect((jsonDecode(mutation!.body) as Map)['reason'], reason);
  expect(tester.takeException(), isNull);
}

void main() {
  testWidgets('overlong rejection reason is blocked in English', (tester) async {
    await _expectLongRejectionReasonBlocked(
      tester,
      locale: const Locale('en'),
      expectedMessage: 'The rejection reason must be at most 2000 Unicode code points.',
      reason: List.filled(2001, 'x').join(),
    );
  });

  testWidgets('overlong rejection reason is blocked in Arabic', (tester) async {
    await _expectLongRejectionReasonBlocked(
      tester,
      locale: const Locale('ar'),
      expectedMessage: 'يجب ألا يتجاوز سبب الرفض 2000 رمز Unicode.',
      reason: List.filled(2001, 'x').join(),
    );
  });

  testWidgets('overlong rejection reason is blocked in French', (tester) async {
    await _expectLongRejectionReasonBlocked(
      tester,
      locale: const Locale('fr'),
      expectedMessage: 'Le motif de rejet ne peut pas dépasser 2 000 points de code Unicode.',
      reason: List.filled(2001, 'x').join(),
    );
  });

  testWidgets('1,001 astral symbols fit the 2,000 Unicode rune limit', (tester) async {
    await _expectAstralReasonWithinRuneLimitAllowed(tester);
  });

  testWidgets('2,001 astral symbols exceed the 2,000 Unicode rune limit', (tester) async {
    await _expectLongRejectionReasonBlocked(
      tester,
      locale: const Locale('en'),
      expectedMessage: 'The rejection reason must be at most 2000 Unicode code points.',
      reason: List.filled(2001, '😀').join(),
    );
  });

  testWidgets('configuration loads exact company scope and creates category with receipt-safe reload', (tester) async {
    final requests = <http.Request>[];
    var categoryReads = 0;
    final client = MockClient((request) async {
      requests.add(request);
      if (request.method == 'GET' && request.url.path == _categoryPath) {
        categoryReads++;
        return _json({
          'categories': categoryReads == 1
              ? []
              : [
                  {
                    'id': 'category-1',
                    'branch_id': null,
                    'code': 'TRAVEL',
                    'label_ar': 'سفر',
                    'label_en': 'Travel',
                    'label_fr': 'Voyage',
                    'active': true,
                    'version': 1,
                  },
                ],
          'capabilities': {'can_configure': true},
        }, 200);
      }
      if (request.method == 'GET' && request.url.path == _currencyPath) {
        return _json({'currencies': [], 'capabilities': {'can_configure': true}}, 200);
      }
      if (request.method == 'GET' && request.url.path == _policyPath) {
        return _json({'policy': null, 'capabilities': {'can_configure': true}}, 200);
      }
      expect(request.method, 'POST');
      expect(request.url.path, _categoryPath);
      return _json({'category': {'id': 'category-1', 'active': true, 'version': 1}}, 201);
    });

    await _mount(tester, ExpenseClaimConfigurationPage(company: _company), client, locale: const Locale('fr'));
    expect(find.text('Voyage'), findsNothing);
    expect(categoryReads, 1);
    expect(requests.where((request) => request.method == 'GET').every((request) => request.url.queryParameters.isEmpty), isTrue);
    await tester.tap(find.byKey(const ValueKey('expense-category-create')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).at(0), 'TRAVEL');
    await tester.enterText(find.byType(TextField).at(1), 'سفر');
    await tester.enterText(find.byType(TextField).at(2), 'Travel');
    await tester.enterText(find.byType(TextField).at(3), 'Voyage');
    await tester.tap(find.byKey(const ValueKey('expense-category-save')));
    await tester.pumpAndSettle();

    final write = requests.singleWhere((request) => request.method == 'POST');
    expect(jsonDecode(write.body), {
      'branch_id': null,
      'code': 'TRAVEL',
      'label_ar': 'سفر',
      'label_en': 'Travel',
      'label_fr': 'Voyage',
      'active': true,
    });
    expect(write.headers['x-operation-id'], matches(RegExp(r'^[a-f0-9-]{36}$')));
    expect(categoryReads, 2);
    expect(find.text('TRAVEL · Voyage'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('configuration branch queries do not fall back and reviewer order is explicit', (tester) async {
    final reads = <Uri>[];
    http.Request? policyWrite;
    var policyReads = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET') {
        reads.add(request.url);
        if (request.url.path == _categoryPath) {
          return _json({'categories': [], 'capabilities': {'can_configure': true}}, 200);
        }
        if (request.url.path == _currencyPath) {
          return _json({'currencies': [], 'capabilities': {'can_configure': true}}, 200);
        }
        policyReads++;
        return _json({'policy': null, 'capabilities': {'can_configure': true}}, 200);
      }
      policyWrite = request;
      return _json({'policy': {'id': 'policy-2', 'branch_id': _branchId, 'active': true, 'version': 1}}, 201);
    });
    await _mount(tester, ExpenseClaimConfigurationPage(company: _company), client, locale: const Locale('ar'));
    await tester.tap(find.byKey(const ValueKey('expense-config-company-scope')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('expense-config-branch-id')), 'not-a-uuid');
    await tester.tap(find.byKey(const ValueKey('expense-config-load')));
    await tester.pumpAndSettle();
    expect(reads.length, 3);
    expect(find.text('Saisissez un UUID valide pour choisir la portée exacte de la succursale.'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('expense-config-branch-id')), _branchId);
    await tester.tap(find.byKey(const ValueKey('expense-config-load')));
    await tester.pumpAndSettle();
    expect(reads.length, 6);
    expect(reads.skip(3).every((uri) => uri.queryParameters['branch_id'] == _branchId), isTrue);
    expect(reads.skip(3).every((uri) => uri.queryParameters.length == 1), isTrue);

    await tester.tap(find.byKey(const ValueKey('expense-review-policy-edit')));
    await tester.pumpAndSettle();
    final reviewerA = '93000000-0000-4000-a000-000000000011';
    final reviewerB = '93000000-0000-4000-a000-000000000012';
    await tester.enterText(find.byType(TextField).last, '$reviewerB\n$reviewerA');
    await tester.tap(find.byKey(const ValueKey('expense-review-policy-save')));
    await tester.pumpAndSettle();
    expect(policyWrite!.method, 'POST');
    expect(policyWrite!.url.path, _policyPath);
    expect(jsonDecode(policyWrite!.body), {
      'branch_id': _branchId,
      'reviewer_user_ids': [reviewerB, reviewerA],
      'active': true,
    });
    expect(policyWrite!.headers['x-operation-id'], matches(RegExp(r'^[a-f0-9-]{36}$')));
    expect(policyReads, 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets('review queue shows assigned current step and sends exact versioned approval', (tester) async {
    final gets = <Uri>[];
    http.Request? decision;
    final client = MockClient((request) async {
      if (request.method == 'GET') {
        gets.add(request.url);
        return _json({
          'claims': [
            {
              'claim_id': _claimId,
              'employee_id': _employeeId,
              'branch_id_at_submission': _branchId,
              'status': 'submitted',
              'incurred_on': '2026-12-02',
              'amount': '17.5000',
              'currency': 'XYZ',
              'category_id': 'category-1',
              'purpose': 'Synthetic travel purpose',
              'version': 7,
              'revision': 2,
              'cycle': 2,
              'current_step': 3,
              'step_count': 4,
            },
          ],
          'capabilities': {'can_review': true},
        }, 200);
      }
      decision = request;
      return _json({'claim': {'id': _claimId, 'status': 'submitted', 'version': 8, 'revision': 2}}, 200);
    });
    await _mount(tester, ExpenseClaimReviewQueuePage(company: _company), client);
    expect(gets, isEmpty);
    await tester.tap(find.byKey(const ValueKey('expense-review-queue-load')));
    await tester.pumpAndSettle();
    expect(gets.single.queryParameters, isEmpty);
    expect(find.text('Current step 3/4 · Cycle 2'), findsOneWidget);
    expect(find.text('Synthetic travel purpose'), findsOneWidget);
    await tester.tap(find.byKey(ValueKey('expense-review-approve-$_claimId')));
    await tester.pumpAndSettle();
    expect(decision!.method, 'POST');
    expect(decision!.url.path, _reviewPath);
    expect(decision!.headers['if-match'], '7');
    expect(decision!.headers['x-operation-id'], matches(RegExp(r'^[a-f0-9-]{36}$')));
    expect(jsonDecode(decision!.body), {'decision': 'approve', 'reason': null});
    expect(tester.takeException(), isNull);
  });

  testWidgets('review rejection requires reason and posts exact decision', (tester) async {
    http.Request? decision;
    final client = MockClient((request) async {
      if (request.method == 'GET') {
        return _json({
          'claims': [
            {
              'claim_id': _claimId,
              'employee_id': _employeeId,
              'branch_id_at_submission': _branchId,
              'status': 'submitted',
              'incurred_on': '2026-12-02',
              'amount': '17.5000',
              'currency': 'XYZ',
              'category_id': 'category-1',
              'purpose': 'Synthetic rejection purpose',
              'version': 9,
              'revision': 2,
              'cycle': 2,
              'current_step': 1,
              'step_count': 2,
            },
          ],
          'capabilities': {'can_review': true},
        }, 200);
      }
      decision = request;
      return _json({'claim': {'id': _claimId, 'status': 'rejected', 'version': 10, 'revision': 2}}, 200);
    });
    await _mount(tester, ExpenseClaimReviewQueuePage(company: _company), client, locale: const Locale('fr'));
    await tester.tap(find.byKey(const ValueKey('expense-review-queue-load')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('expense-review-reject-$_claimId')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('expense-review-confirm-reject')));
    await tester.pumpAndSettle();
    expect(decision, isNull);
    expect(find.text('Le motif du rejet est obligatoire.'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('expense-review-rejection-reason')), 'Le montant ne correspond pas à l’objet.');
    await tester.tap(find.byKey(const ValueKey('expense-review-confirm-reject')));
    await tester.pumpAndSettle();
    expect(decision!.url.path, _reviewPath);
    expect(decision!.headers['if-match'], '9');
    expect(jsonDecode(decision!.body), {
      'decision': 'reject',
      'reason': 'Le montant ne correspond pas à l’objet.',
    });
    expect(tester.takeException(), isNull);
  });

  testWidgets('ambiguous review retry reuses the operation ID', (tester) async {
    final operationIds = <String?>[];
    var postCount = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET') {
        return _json({
          'claims': [
            {
              'claim_id': _claimId,
              'employee_id': _employeeId,
              'branch_id_at_submission': null,
              'status': 'submitted',
              'incurred_on': '2026-12-02',
              'amount': '17.5000',
              'currency': 'XYZ',
              'category_id': 'category-1',
              'purpose': 'Synthetic retry purpose',
              'version': 11,
              'revision': 2,
              'cycle': 3,
              'current_step': 1,
              'step_count': 1,
            },
          ],
          'capabilities': {'can_review': true},
        }, 200);
      }
      postCount++;
      operationIds.add(request.headers['x-operation-id']);
      if (postCount == 1) throw http.ClientException('Synthetic response lost');
      return _json({'claim': {'id': _claimId, 'status': 'approved', 'version': 12, 'revision': 2}}, 200);
    });
    await _mount(tester, ExpenseClaimReviewQueuePage(company: _company), client);
    await tester.tap(find.byKey(const ValueKey('expense-review-queue-load')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('expense-review-approve-$_claimId')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('expense-review-approve-$_claimId')));
    await tester.pumpAndSettle();
    expect(operationIds, hasLength(2));
    expect(operationIds.first, matches(RegExp(r'^[a-f0-9-]{36}$')));
    expect(operationIds[1], operationIds.first);
    expect(tester.takeException(), isNull);
  });

  testWidgets('stale review clears the old operation after refreshing version', (tester) async {
    final versions = <String?>[];
    final operations = <String?>[];
    var version = 13;
    var postCount = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET') {
        return _json({
          'claims': [
            {
              'claim_id': _claimId,
              'employee_id': _employeeId,
              'branch_id_at_submission': null,
              'status': 'submitted',
              'incurred_on': '2026-12-02',
              'amount': '17.5000',
              'currency': 'XYZ',
              'category_id': 'category-1',
              'purpose': 'Synthetic stale review purpose',
              'version': version,
              'revision': 2,
              'cycle': 3,
              'current_step': 1,
              'step_count': 1,
            },
          ],
          'capabilities': {'can_review': true},
        }, 200);
      }
      versions.add(request.headers['if-match']);
      operations.add(request.headers['x-operation-id']);
      postCount++;
      if (postCount == 1) {
        version = 14;
        return _json({'error': 'expense_claim_conflict'}, 409);
      }
      return _json({'claim': {'id': _claimId, 'status': 'approved', 'version': 15, 'revision': 2}}, 200);
    });
    await _mount(tester, ExpenseClaimReviewQueuePage(company: _company), client);
    await tester.tap(find.byKey(const ValueKey('expense-review-queue-load')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('expense-review-approve-$_claimId')));
    await tester.pumpAndSettle();
    expect(find.text('The claim changed after you loaded the queue. The queue was refreshed; review the current step before deciding.'), findsOneWidget);
    await tester.tap(find.byKey(ValueKey('expense-review-approve-$_claimId')));
    await tester.pumpAndSettle();
    expect(versions, ['13', '14']);
    expect(operations[0], isNot(operations[1]));
    expect(tester.takeException(), isNull);
  });

  testWidgets('review queue suppresses server rows when capability is false', (tester) async {
    final client = MockClient((request) async => _json({
      'claims': [
        {'claim_id': _claimId, 'employee_id': _employeeId, 'purpose': 'MUST_NOT_RENDER'},
      ],
      'capabilities': {'can_review': false},
    }, 200));
    await _mount(tester, ExpenseClaimReviewQueuePage(company: _company), client);
    await tester.tap(find.byKey(const ValueKey('expense-review-queue-load')));
    await tester.pumpAndSettle();
    expect(find.text('MUST_NOT_RENDER'), findsNothing);
    expect(find.byKey(ValueKey('expense-review-approve-$_claimId')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('branch queue sends only the explicitly selected branch', (tester) async {
    Uri? queueUri;
    final client = MockClient((request) async {
      queueUri = request.url;
      return _json({
        'claims': [
          {
            'claim_id': _claimId,
            'employee_id': _employeeId,
            'branch_id_at_submission': _branchId,
            'status': 'submitted',
            'incurred_on': '2026-12-02',
            'amount': '6.250',
            'currency': 'XYZ',
            'category_id': 'branch-cat',
            'purpose': 'Exact branch claim',
            'version': 2,
            'revision': 1,
            'cycle': 1,
            'current_step': 1,
            'step_count': 1,
          },
        ],
        'capabilities': {'can_review': true},
      }, 200);
    });
    await _mount(tester, ExpenseClaimReviewQueuePage(company: _company), client);
    await tester.tap(find.byKey(const ValueKey('expense-queue-company-scope')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('expense-queue-branch-id')), _branchId);
    await tester.tap(find.byKey(const ValueKey('expense-review-queue-load')));
    await tester.pumpAndSettle();
    expect(queueUri!.path, _queuePath);
    expect(queueUri!.queryParameters, {'branch_id': _branchId});
    expect(find.text('Exact branch claim'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('late company queue response cannot replace a newer branch queue', (tester) async {
    final olderCompanyResponse = Completer<http.Response>();
    var companyReadStarted = false;
    final client = MockClient((request) async {
      final branch = request.url.queryParameters['branch_id'];
      if (branch == null) {
        companyReadStarted = true;
        return olderCompanyResponse.future;
      }
      return _json({
        'claims': [
          {
            'claim_id': _claimId,
            'employee_id': _employeeId,
            'branch_id_at_submission': branch,
            'status': 'submitted',
            'incurred_on': '2026-12-03',
            'amount': '8.00',
            'currency': 'XYZ',
            'category_id': 'branch-cat',
            'purpose': 'Newest branch queue row',
            'version': 3,
            'revision': 1,
            'cycle': 1,
            'current_step': 2,
            'step_count': 3,
          },
        ],
        'capabilities': {'can_review': true},
      }, 200);
    });
    await _mount(tester, ExpenseClaimReviewQueuePage(company: _company), client);
    await tester.tap(find.byKey(const ValueKey('expense-review-queue-load')));
    await tester.pump();
    expect(companyReadStarted, isTrue);
    await tester.tap(find.byKey(const ValueKey('expense-queue-company-scope')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('expense-queue-branch-id')), _branchId);
    await tester.tap(find.byKey(const ValueKey('expense-review-queue-load')));
    await tester.pumpAndSettle();
    expect(find.text('Newest branch queue row'), findsOneWidget);
    olderCompanyResponse.complete(_json({
      'claims': [
        {
          'claim_id': _claimId,
          'employee_id': _employeeId,
          'branch_id_at_submission': null,
          'status': 'submitted',
          'incurred_on': '2026-12-01',
          'amount': '999.00',
          'currency': 'XYZ',
          'category_id': 'company-cat',
          'purpose': 'Stale company queue row',
          'version': 1,
          'revision': 1,
          'cycle': 1,
          'current_step': 1,
          'step_count': 1,
        },
      ],
      'capabilities': {'can_review': true},
    }, 200));
    await tester.pumpAndSettle();
    expect(find.text('Newest branch queue row'), findsOneWidget);
    expect(find.text('Stale company queue row'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
