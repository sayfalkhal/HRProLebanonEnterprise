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

void main() {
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
    expect(find.text('TRAVEL · Travel'), findsOneWidget);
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
}
