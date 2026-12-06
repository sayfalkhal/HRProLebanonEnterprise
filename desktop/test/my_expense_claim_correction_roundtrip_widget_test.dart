import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/application/providers.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/l10n/generated/app_localizations.dart';
import 'package:hrpro_desktop/presentation/my_expense_claims_page.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

final class _CorrectionSession extends SessionController {
  @override
  String? build() => 'expense-correction-widget-session';
}

http.Response _json(Object body, [int status = 200]) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

const _companyId = 'company-a';
const _claimId = 'claim-a';
const _collectionPath =
    '/v1/companies/$_companyId/my-expense-claims';
const _detailPath = '$_collectionPath/$_claimId';
const _correctionPath = '$_detailPath/corrections';
const _submitPath = '$_detailPath/submit';
const _choicesPath =
    '/v1/companies/$_companyId/my-expense-claim-choices';
const _company = Company('company-a', 'A', {
  'ar': 'شركة أ',
  'en': 'Company A',
  'fr': 'Société A',
});

Widget _app(http.Client client, Locale locale) => ProviderScope(
  overrides: [
    sessionProvider.overrideWith(_CorrectionSession.new),
    hostProvider.overrideWithValue(
      HostClient(
        Uri.parse('https://expense-correction.invalid'),
        client,
        allowLoopbackHttp: false,
      ),
    ),
  ],
  child: MaterialApp(
    locale: locale,
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    home: const MyExpenseClaimsPage(company: _company),
  ),
);

Map<String, Object?> _choices() => {
  'categories': [
    {
      'id': 'category-a',
      'code': 'MEALS',
      'label_ar': 'وجبات',
      'label_en': 'Meals',
      'label_fr': 'Repas',
    },
  ],
  'currencies': ['USD'],
  'capabilities': {'can_read_choices': true},
};

void main() {
  const cases = [
    (
      locale: Locale('ar'),
      status: 'approved',
      initialStatusLabel: 'موافق عليها',
      correctionLabel: 'إضافة تصحيح',
      correctionTitle: 'تصحيح المطالبة',
      saveLabel: 'حفظ',
      draftLabel: 'مسودة',
      submitLabel: 'إرسال',
      submittedLabel: 'مرسلة',
    ),
    (
      locale: Locale('en'),
      status: 'approved',
      initialStatusLabel: 'Approved',
      correctionLabel: 'Add correction',
      correctionTitle: 'Correct claim',
      saveLabel: 'Save',
      draftLabel: 'Draft',
      submitLabel: 'Submit',
      submittedLabel: 'Submitted',
    ),
    (
      locale: Locale('fr'),
      status: 'approved',
      initialStatusLabel: 'Approuvée',
      correctionLabel: 'Ajouter une correction',
      correctionTitle: 'Corriger la demande',
      saveLabel: 'Enregistrer',
      draftLabel: 'Brouillon',
      submitLabel: 'Soumettre',
      submittedLabel: 'Soumise',
    ),
    (
      locale: Locale('ar'),
      status: 'rejected',
      initialStatusLabel: 'مرفوضة',
      correctionLabel: 'إضافة تصحيح',
      correctionTitle: 'تصحيح المطالبة',
      saveLabel: 'حفظ',
      draftLabel: 'مسودة',
      submitLabel: 'إرسال',
      submittedLabel: 'مرسلة',
    ),
    (
      locale: Locale('en'),
      status: 'rejected',
      initialStatusLabel: 'Rejected',
      correctionLabel: 'Add correction',
      correctionTitle: 'Correct claim',
      saveLabel: 'Save',
      draftLabel: 'Draft',
      submitLabel: 'Submit',
      submittedLabel: 'Submitted',
    ),
    (
      locale: Locale('fr'),
      status: 'rejected',
      initialStatusLabel: 'Rejetée',
      correctionLabel: 'Ajouter une correction',
      correctionTitle: 'Corriger la demande',
      saveLabel: 'Enregistrer',
      draftLabel: 'Brouillon',
      submitLabel: 'Soumettre',
      submittedLabel: 'Soumise',
    ),
  ];

  for (final testCase in cases) {
    testWidgets(
      'self-service ${testCase.status} correction becomes a draft before separate submit in ${testCase.locale.languageCode}',
      (tester) async {
        var status = testCase.status;
        var version = 4;
        var revision = 1;
        final correctionRequests = <http.Request>[];
        final submitRequests = <http.Request>[];
        final client = MockClient((request) async {
          if (request.method == 'GET' && request.url.path == _collectionPath) {
            return _json({
              'claims': [
                {
                  'id': _claimId,
                  'status': status,
                  'version': version,
                  'current_revision': revision,
                  'created_at': '2026-12-01T00:00:00Z',
                  'updated_at': '2026-12-01T00:00:00Z',
                },
              ],
              'capabilities': {'can_create_draft': false},
            });
          }
          if (request.method == 'GET' && request.url.path == _detailPath) {
            return _json({
              'claim': {
                'id': _claimId,
                'status': status,
                'version': version,
                'current_revision': revision,
                'created_at': '2026-12-01T00:00:00Z',
                'updated_at': '2026-12-01T00:00:00Z',
              },
              'revisions': [
                {
                  'revision': revision,
                  'incurred_on': '2026-11-29',
                  'amount': '12.50',
                  'currency': 'USD',
                  'category_id': 'category-a',
                  'project_reference': null,
                  'cost_center_id': null,
                  'purpose': 'Synthetic travel purpose',
                  'created_at': '2026-12-01T00:00:00Z',
                },
              ],
              'history': const [],
              'review_cycles': const [],
              'capabilities': {
                'can_submit': status == 'draft',
                'can_resubmit': status == 'rejected',
                'can_correct': status == 'approved' || status == 'rejected',
              },
            });
          }
          if (request.method == 'GET' && request.url.path == _choicesPath) {
            return _json(_choices());
          }
          if (request.method == 'POST' && request.url.path == _correctionPath) {
            correctionRequests.add(request);
            status = 'draft';
            version++;
            revision++;
            return _json({
              'claim': {
                'id': _claimId,
                'status': status,
                'version': version,
                'revision': revision,
              },
            });
          }
          if (request.method == 'POST' && request.url.path == _submitPath) {
            submitRequests.add(request);
            status = 'submitted';
            version++;
            return _json({
              'claim': {
                'id': _claimId,
                'status': status,
                'version': version,
                'revision': revision,
              },
            });
          }
          fail('Unexpected request: ${request.method} ${request.url}');
        });
        addTearDown(client.close);

        await tester.pumpWidget(_app(client, testCase.locale));
        await tester.pumpAndSettle();
        await tester.tap(find.text(testCase.initialStatusLabel).first);
        await tester.pumpAndSettle();

        final correctAction = find.byKey(
          const ValueKey('my-expense-claim-action-correct'),
        );
        expect(correctAction, findsOneWidget);
        expect(
          find.descendant(
            of: correctAction,
            matching: find.text(testCase.correctionLabel),
          ),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('my-expense-claim-action-resubmit')),
          testCase.status == 'rejected' ? findsOneWidget : findsNothing,
        );
        await tester.tap(correctAction);
        await tester.pumpAndSettle();
        expect(find.text(testCase.correctionTitle), findsOneWidget);
        final saveCorrection = find.text(testCase.saveLabel).last;
        await tester.ensureVisible(saveCorrection);
        await tester.tap(saveCorrection);
        await tester.pumpAndSettle();

        expect(correctionRequests, hasLength(1));
        expect(correctionRequests.single.headers['if-match'], '4');
        expect(
          correctionRequests.single.headers['x-operation-id'],
          matches(RegExp(r'^[a-f0-9-]{36}$')),
        );
        final correctionBody = Map<String, dynamic>.from(
          jsonDecode(correctionRequests.single.body) as Map,
        );
        expect(correctionBody.keys.toSet(), {
          'incurred_on',
          'amount',
          'currency',
          'category_id',
          'purpose',
          'project_reference',
          'cost_center_id',
        });
        expect(submitRequests, isEmpty);
        expect(status, 'draft');
        expect(correctAction, findsNothing);
        expect(
          find.byKey(const ValueKey('my-expense-claim-action-resubmit')),
          findsNothing,
        );

        final submitAction = find.byKey(
          const ValueKey('my-expense-claim-action-submit'),
        );
        expect(submitAction, findsOneWidget);
        expect(
          find.descendant(
            of: submitAction,
            matching: find.text(testCase.submitLabel),
          ),
          findsOneWidget,
        );
        expect(find.text(testCase.draftLabel), findsWidgets);
        await tester.tap(submitAction);
        await tester.pumpAndSettle();

        expect(submitRequests, hasLength(1));
        expect(submitRequests.single.headers['if-match'], '5');
        expect(
          submitRequests.single.headers['x-operation-id'],
          matches(RegExp(r'^[a-f0-9-]{36}$')),
        );
        expect(jsonDecode(submitRequests.single.body), isEmpty);
        expect(status, 'submitted');
        expect(find.text(testCase.submittedLabel), findsWidgets);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
