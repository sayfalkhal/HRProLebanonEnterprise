import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/application/providers.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/l10n/generated/app_localizations.dart';
import 'package:hrpro_desktop/presentation/my_expense_claims_page.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

final class _MyExpenseSession extends SessionController {
  @override
  String? build() => 'my-expense-session';
}

http.Response _json(Object body, [int status = 200]) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

const _company = Company('company-a', 'A', {
  'ar': 'شركة أ',
  'en': 'Company A',
  'fr': 'Société A',
});

Map<String, Object?> _claimRow(String id, String status, int version) => {
  'id': id,
  'status': status,
  'version': version,
  'current_revision': 1,
  'created_at': '2026-12-01T00:00:00Z',
  'updated_at': '2026-12-01T00:00:00Z',
};

Map<String, Object?> _collection(
  List<Map<String, Object?>> claims, {
  bool canCreate = false,
  int? employeeVersion,
}) => {
  'claims': claims,
  'capabilities': {'can_create_draft': canCreate},
  if (employeeVersion != null) 'employee_version': employeeVersion,
};

Map<String, Object?> _detail({
  required String id,
  required String status,
  required int version,
  bool canSubmit = false,
  bool canResubmit = false,
  bool canCorrect = false,
  String? categoryId = 'category-a',
  int? historyVersion,
  List<Map<String, Object?>> reviewCycles = const [],
  List<Map<String, Object?>>? revisions,
}) => {
  'claim': {
    'id': id,
    'status': status,
    'version': version,
    'current_revision': 1,
    'created_at': '2026-12-01T00:00:00Z',
    'updated_at': '2026-12-01T00:00:00Z',
  },
  'revisions': revisions ?? [
    {
      'revision': 1,
      'incurred_on': '2026-12-01',
      'amount': '12.50',
      'currency': 'USD',
      'category_id': categoryId,
      'project_reference': null,
      'cost_center_id': null,
      'purpose': 'Travel expense',
      'created_at': '2026-12-01T00:00:00Z',
    },
  ],
  'history': [
    {
      'version': historyVersion ?? version,
      'event': 'draft_created',
      'created_at': '2026-12-01T00:00:00Z',
    },
  ],
  'review_cycles': reviewCycles,
  'capabilities': {
    'can_submit': canSubmit,
    'can_resubmit': canResubmit,
    'can_correct': canCorrect,
  },
};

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

Widget _app(http.Client client, Locale locale) => ProviderScope(
  overrides: [
    sessionProvider.overrideWith(_MyExpenseSession.new),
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
    home: const MyExpenseClaimsPage(company: _company),
  ),
);

String _between(String source, String start, String end) {
  final startAt = source.indexOf(start);
  expect(startAt, isNonNegative, reason: 'missing source section: $start');
  final endAt = source.indexOf(end, startAt + start.length);
  expect(endAt, greaterThan(startAt), reason: 'missing source boundary: $end');
  return source.substring(startAt, endAt);
}

void main() {
  for (final locale in [
    (
      Locale('ar'),
      'تعذر تحميل المطالبة أو حفظها.',
      'إعادة المحاولة',
      'لا توجد مطالبات مصاريف.',
    ),
    (
      Locale('en'),
      'Could not load or save the claim.',
      'Retry',
      'No expense claims yet.',
    ),
    (
      Locale('fr'),
      'Impossible de charger ou d’enregistrer la demande.',
      'Réessayer',
      'Aucune note de frais.',
    ),
  ]) {
    testWidgets(
      'initial claim-list failure is distinct from an empty list in ${locale.$1.languageCode}',
      (tester) async {
        var listRequests = 0;
        final client = MockClient((request) async {
          if (request.method == 'GET' &&
              request.url.path.endsWith('/my-expense-claims')) {
            listRequests++;
            if (listRequests == 1) {
              return _json({'error': 'unavailable'}, 503);
            }
            return _json(_collection([]));
          }
          fail('Unexpected request ${request.method} ${request.url}');
        });
        addTearDown(client.close);

        await tester.pumpWidget(_app(client, locale.$1));
        await tester.pumpAndSettle();

        expect(find.text(locale.$2), findsOneWidget);
        expect(find.byKey(const ValueKey('my-expense-claims-retry')), findsOneWidget);
        expect(find.text(locale.$3), findsOneWidget);
        expect(find.text(locale.$4), findsNothing);

        await tester.tap(find.byKey(const ValueKey('my-expense-claims-retry')));
        await tester.pumpAndSettle();

        expect(listRequests, 2);
        expect(find.text(locale.$2), findsNothing);
        expect(find.byKey(const ValueKey('my-expense-claims-retry')), findsNothing);
        expect(find.text(locale.$3), findsNothing);
        expect(find.text(locale.$4), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('removed self claim invalidates a pending detail response', (
    tester,
  ) async {
    final pendingDetail = Completer<http.Response>();
    var listRequests = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET' &&
          request.url.path.endsWith('/my-expense-claims')) {
        listRequests++;
        return _json(_collection(
          listRequests == 1 ? [_claimRow('claim-a', 'draft', 1)] : const [],
        ));
      }
      if (request.method == 'GET' &&
          request.url.path.endsWith('/my-expense-claims/claim-a')) {
        return pendingDetail.future;
      }
      fail('Unexpected self-service request ${request.method} ${request.url}');
    });
    addTearDown(client.close);

    await tester.pumpWidget(_app(client, const Locale('en')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Draft').first);
    await tester.pump();

    await tester.tap(find.byTooltip('Refresh'));
    await tester.pumpAndSettle();
    expect(find.text('Select a claim to view its details.'), findsOneWidget);

    pendingDetail.complete(_json({'error': 'not_found'}, 404));
    await tester.pumpAndSettle();

    expect(find.text('Select a claim to view its details.'), findsOneWidget);
    expect(find.byType(MaterialBanner), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('removed self claim ignores a pending successful detail response', (
    tester,
  ) async {
    final pendingDetail = Completer<http.Response>();
    var listRequests = 0;
    var choiceRequests = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET' &&
          request.url.path.endsWith('/my-expense-claims')) {
        listRequests++;
        return _json(_collection(
          listRequests == 1 ? [_claimRow('claim-a', 'draft', 1)] : const [],
        ));
      }
      if (request.method == 'GET' &&
          request.url.path.endsWith('/my-expense-claims/claim-a')) {
        return pendingDetail.future;
      }
      if (request.method == 'GET' &&
          request.url.path.endsWith('/my-expense-claim-choices')) {
        choiceRequests++;
        return _json(_choices());
      }
      fail('Unexpected self-service request ${request.method} ${request.url}');
    });
    addTearDown(client.close);

    await tester.pumpWidget(_app(client, const Locale('en')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Draft').first);
    await tester.pump();

    await tester.tap(find.byTooltip('Refresh'));
    await tester.pumpAndSettle();
    expect(find.text('Select a claim to view its details.'), findsOneWidget);

    pendingDetail.complete(_json(_detail(
      id: 'claim-a',
      status: 'draft',
      version: 1,
      revisions: [
        {
          'revision': 1,
          'incurred_on': '2026-12-01',
          'amount': '12.50',
          'currency': 'USD',
          'category_id': 'category-a',
          'project_reference': null,
          'cost_center_id': null,
          'purpose': 'Late detail must stay hidden',
          'created_at': '2026-12-01T00:00:00Z',
        },
      ],
    )));
    await tester.pumpAndSettle();

    expect(find.text('Select a claim to view its details.'), findsOneWidget);
    expect(find.text('Late detail must stay hidden'), findsNothing);
    expect(find.byType(MaterialBanner), findsNothing);
    expect(choiceRequests, 0);
    expect(tester.takeException(), isNull);
  });

  for (final locale in [
    (Locale('ar'), 'مسودة', 'إرسال', 'سحب', 'إنشاء المسودة', 'مطالبة جديدة'),
    (Locale('en'), 'Draft', 'Submit', 'Withdraw', 'Draft created', 'New claim'),
    (Locale('fr'), 'Brouillon', 'Soumettre', 'Retirer', 'Brouillon créé', 'Nouvelle demande'),
  ]) {
    testWidgets('self claim status and actions are localized for ${locale.$1.languageCode}', (
      tester,
    ) async {
      final requests = <http.Request>[];
      final statuses = ['draft', 'withdrawn', 'submitted', 'pending', 'approved', 'rejected'];
      final rows = [
        for (var index = 0; index < statuses.length; index++)
          _claimRow('claim-$index', statuses[index], index + 1),
      ];
      final client = MockClient((request) async {
        requests.add(request);
        if (request.method == 'GET' && request.url.path.endsWith('/my-expense-claims')) {
          return _json(_collection(rows));
        }
        if (request.method == 'GET' && request.url.path.endsWith('/my-expense-claims/claim-0')) {
          return _json(_detail(id: 'claim-0', status: 'draft', version: 1, canSubmit: true));
        }
        if (request.method == 'GET' && request.url.path.endsWith('/my-expense-claim-choices')) {
          return _json(_choices());
        }
        fail('Unexpected self-service request ${request.method} ${request.url}');
      });
      addTearDown(client.close);

      await tester.pumpWidget(_app(client, locale.$1));
      await tester.pumpAndSettle();

      final expectedStatuses = switch (locale.$1.languageCode) {
        'ar' => ['مسودة', 'مسحوبة', 'مرسلة', 'قيد المراجعة', 'موافق عليها', 'مرفوضة'],
        'fr' => ['Brouillon', 'Retirée', 'Soumise', 'En attente', 'Approuvée', 'Rejetée'],
        _ => ['Draft', 'Withdrawn', 'Submitted', 'Pending', 'Approved', 'Rejected'],
      };
      for (final expected in expectedStatuses) {
        expect(find.text(expected), findsOneWidget);
      }
      expect(find.byKey(const ValueKey('my-expense-claim-create')), findsNothing);

      await tester.tap(find.text(locale.$2).first);
      await tester.pumpAndSettle();
      expect(find.text(locale.$3), findsOneWidget);
      expect(find.text(locale.$4), findsOneWidget);
      expect(find.text(locale.$5), findsOneWidget);

      for (final request in requests) {
        expect(request.method, 'GET');
        expect(request.url.queryParameters, isEmpty);
        expect(request.url.path, startsWith('/v1/companies/company-a/my-expense-'));
        expect(request.url.path, isNot(contains('/employees/')));
      }
      expect(tester.takeException(), isNull);
    });
  }

  for (final scenario in [
    (canCorrect: true, canResubmit: true, correction: true, resubmit: true),
    (canCorrect: true, canResubmit: false, correction: true, resubmit: false),
    (canCorrect: false, canResubmit: true, correction: false, resubmit: true),
  ]) {
    testWidgets(
      'rejected self claim correction and resubmit actions follow server capabilities $scenario',
      (tester) async {
        final client = MockClient((request) async {
          if (request.method == 'GET' && request.url.path.endsWith('/my-expense-claims')) {
            return _json(_collection([_claimRow('claim-a', 'rejected', 4)]));
          }
          if (request.method == 'GET' && request.url.path.endsWith('/my-expense-claims/claim-a')) {
            return _json(_detail(
              id: 'claim-a',
              status: 'rejected',
              version: 4,
              canCorrect: scenario.canCorrect,
              canResubmit: scenario.canResubmit,
            ));
          }
          if (request.method == 'GET' && request.url.path.endsWith('/my-expense-claim-choices')) {
            return _json(_choices());
          }
          fail('Unexpected self-service request ${request.method} ${request.url}');
        });
        addTearDown(client.close);

        await tester.pumpWidget(_app(client, const Locale('en')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Rejected').first);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('my-expense-claim-action-correct')),
          scenario.correction ? findsOneWidget : findsNothing,
        );
        expect(
          find.byKey(const ValueKey('my-expense-claim-action-resubmit')),
          scenario.resubmit ? findsOneWidget : findsNothing,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final locale in [
    (Locale('ar'), 'دورات المراجعة', 'الدورة 1 · الإصدار 1', 'الخطوة 2 · تم الرفض', 'الدورة 2 · الإصدار 2', 'الخطوة 1 · بانتظار القرار', 'مرسلة', 'السبب:', 'وقت القرار:'),
    (Locale('en'), 'Review cycles', 'Review cycle 1 · Revision 1', 'Step 2 · Rejected', 'Review cycle 2 · Revision 2', 'Step 1 · Awaiting decision', 'Submitted', 'Reason:', 'Decision time:'),
    (Locale('fr'), 'Cycles de révision', 'Cycle de révision 1 · Version 1', 'Étape 2 · Rejetée', 'Cycle de révision 2 · Version 2', 'Étape 1 · En attente de décision', 'Soumise', 'Motif :', 'Date de décision :'),
  ]) {
    testWidgets(
      'self claim displays scoped review-cycle outcomes for ${locale.$1.languageCode}',
      (tester) async {
        const reason = 'Receipt needs clarification';
        const reviewDate = '2026-12-02T11:30:00Z';
        final client = MockClient((request) async {
          if (request.method == 'GET' && request.url.path.endsWith('/my-expense-claims')) {
            return _json(_collection([_claimRow('claim-a', 'submitted', 6)]));
          }
          if (request.method == 'GET' && request.url.path.endsWith('/my-expense-claims/claim-a')) {
            return _json(_detail(
              id: 'claim-a',
              status: 'submitted',
              version: 6,
              reviewCycles: [
                {
                  'cycle': 1,
                  'revision': 1,
                  'status': 'rejected',
                  'steps': [
                    {
                      'step_number': 1,
                      'reviewer_user_id': 'reviewer-secret-id',
                      'decision': 'approve',
                      'reason': null,
                      'actor_id': 'actor-secret-id',
                      'decided_at': reviewDate,
                    },
                    {
                      'step_number': 2,
                      'reviewer_user_id': 'reviewer-secret-id',
                      'decision': 'reject',
                      'reason': reason,
                      'actor_id': 'actor-secret-id',
                      'decided_at': reviewDate,
                    },
                  ],
                },
                {
                  'cycle': 2,
                  'revision': 2,
                  'status': 'pending',
                  'steps': [
                    {
                      'step_number': 1,
                      'reviewer_user_id': 'pending-reviewer-secret-id',
                      'decision': null,
                      'reason': null,
                      'actor_id': null,
                      'decided_at': null,
                    },
                  ],
                },
              ],
            ));
          }
          if (request.method == 'GET' && request.url.path.endsWith('/my-expense-claim-choices')) {
            return _json(_choices());
          }
          fail('Unexpected self-service request ${request.method} ${request.url}');
        });
        addTearDown(client.close);

        await tester.pumpWidget(_app(client, locale.$1));
        await tester.pumpAndSettle();
        await tester.tap(find.text(locale.$7).first);
        await tester.pumpAndSettle();

        expect(find.text(locale.$2), findsOneWidget);
        final cycle = find.byKey(const ValueKey('my-expense-claim-review-cycle-1'));
        await tester.ensureVisible(cycle);
        await tester.tap(cycle);
        await tester.pumpAndSettle();
        expect(find.text(locale.$3), findsOneWidget);
        expect(find.text(locale.$4), findsOneWidget);
        expect(find.textContaining('${locale.$8} $reason'), findsOneWidget);
        expect(find.textContaining('${locale.$9} $reviewDate'), findsOneWidget);
        expect(find.text('reviewer-secret-id'), findsNothing);
        expect(find.text('pending-reviewer-secret-id'), findsNothing);
        expect(find.text('actor-secret-id'), findsNothing);
        final pendingCycle = find.byKey(const ValueKey('my-expense-claim-review-cycle-2'));
        await tester.ensureVisible(pendingCycle);
        await tester.tap(pendingCycle);
        await tester.pumpAndSettle();
        expect(find.text(locale.$5), findsOneWidget);
        expect(find.text(locale.$6), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final locale in [
    (Locale('ar'), 'غير متاح'),
    (Locale('en'), 'Unavailable'),
    (Locale('fr'), 'Indisponible'),
  ]) {
    testWidgets(
      'self claim keeps an unavailable saved category distinct from no category in ${locale.$1.languageCode}',
      (tester) async {
        const categoryId = 'archived-category-id';
        final client = MockClient((request) async {
          if (request.method == 'GET' && request.url.path.endsWith('/my-expense-claims')) {
            return _json(_collection([_claimRow('claim-a', 'approved', 2)]));
          }
          if (request.method == 'GET' && request.url.path.endsWith('/my-expense-claims/claim-a')) {
            return _json(_detail(
              id: 'claim-a',
              status: 'approved',
              version: 2,
              categoryId: categoryId,
            ));
          }
          if (request.method == 'GET' && request.url.path.endsWith('/my-expense-claim-choices')) {
            return _json(_choices());
          }
          fail('Unexpected self-service request ${request.method} ${request.url}');
        });
        addTearDown(client.close);

        await tester.pumpWidget(_app(client, locale.$1));
        await tester.pumpAndSettle();
        await tester.tap(find.text(locale.$1.languageCode == 'ar' ? 'موافق عليها' : locale.$1.languageCode == 'fr' ? 'Approuvée' : 'Approved').first);
        await tester.pumpAndSettle();

        expect(find.text(locale.$2), findsOneWidget);
        expect(find.text(categoryId), findsNothing);
      },
    );
  }

  for (final locale in [
    (Locale('ar'), 'سجل الإصدارات السابقة', 'الإصدار 1', 'موافق عليها', 'وجبات', 'غير متاح', 'مركز تكلفة مسجل'),
    (Locale('en'), 'Previous revisions', 'Revision 1', 'Approved', 'Meals', 'Unavailable', 'Cost center recorded'),
    (Locale('fr'), 'Versions précédentes', 'Version 1', 'Approuvée', 'Repas', 'Indisponible', 'Centre de coûts enregistré'),
  ]) {
    testWidgets(
      'self claim exposes earlier revision values for ${locale.$1.languageCode}',
      (tester) async {
        final client = MockClient((request) async {
          if (request.method == 'GET' && request.url.path.endsWith('/my-expense-claims')) {
            return _json(_collection([_claimRow('claim-a', 'approved', 3)]));
          }
          if (request.method == 'GET' && request.url.path.endsWith('/my-expense-claims/claim-a')) {
            return _json(_detail(
              id: 'claim-a',
              status: 'approved',
              version: 3,
              revisions: [
                {
                  'revision': 1,
                  'incurred_on': '2026-11-01',
                  'amount': '10.00',
                  'currency': 'USD',
                  'category_id': 'category-a',
                  'project_reference': null,
                  'cost_center_id': 'cost-center-secret-id',
                  'purpose': 'Original purpose',
                  'created_at': '2026-11-01T09:00:00Z',
                },
                {
                  'revision': 2,
                  'incurred_on': '2026-12-01',
                  'amount': '12.50',
                  'currency': 'USD',
                  'category_id': 'archived-category-id',
                  'project_reference': null,
                  'cost_center_id': null,
                  'purpose': 'Corrected purpose',
                  'created_at': '2026-12-01T09:00:00Z',
                },
                {
                  'revision': 3,
                  'incurred_on': '2026-12-15',
                  'amount': '15.00',
                  'currency': 'USD',
                  'category_id': null,
                  'project_reference': null,
                  'cost_center_id': 'cost-center-secret-id',
                  'purpose': 'Current purpose',
                  'created_at': '2026-12-15T09:00:00Z',
                },
              ],
            ));
          }
          if (request.method == 'GET' && request.url.path.endsWith('/my-expense-claim-choices')) {
            return _json(_choices());
          }
          fail('Unexpected self-service request ${request.method} ${request.url}');
        });
        addTearDown(client.close);

        await tester.pumpWidget(_app(client, locale.$1));
        await tester.pumpAndSettle();
        await tester.tap(find.text(locale.$4).first);
        await tester.pumpAndSettle();

        expect(find.text(locale.$2), findsOneWidget);
        expect(find.text('Corrected purpose'), findsOneWidget);
        expect(find.text(locale.$7), findsOneWidget);
        final revision = find.byKey(const ValueKey('my-expense-claim-revision-1'));
        await tester.ensureVisible(revision);
        await tester.tap(revision);
        await tester.pumpAndSettle();
        expect(find.text(locale.$3), findsOneWidget);
        expect(find.text('Original purpose'), findsOneWidget);
        expect(find.text('10.00 USD'), findsOneWidget);
        expect(find.text(locale.$5), findsOneWidget);
        expect(find.text(locale.$7), findsNWidgets(2));
        expect(find.text('cost-center-secret-id'), findsNothing);
        final archivedRevision = find.byKey(
          const ValueKey('my-expense-claim-revision-2'),
        );
        await tester.ensureVisible(archivedRevision);
        await tester.tap(archivedRevision);
        await tester.pumpAndSettle();
        expect(find.text(locale.$6), findsOneWidget);
        expect(find.text('archived-category-id'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final locale in [
    (Locale('ar'), 'مسودة', 'تاريخ تسجيل الإصدار', 'نسخة السجل'),
    (Locale('en'), 'Draft', 'Revision recorded', 'Record version'),
    (Locale('fr'), 'Brouillon', 'Version créée', 'Version du dossier'),
  ]) {
    testWidgets(
      'self claim displays current revision creation time in ${locale.$1.languageCode}',
      (tester) async {
        const revisionCreatedAt = '2026-12-01T11:42:00Z';
        final client = MockClient((request) async {
          if (request.method == 'GET' &&
              request.url.path.endsWith('/my-expense-claims')) {
            return _json(_collection([_claimRow('claim-a', 'draft', 8)]));
          }
          if (request.method == 'GET' &&
              request.url.path.endsWith('/my-expense-claims/claim-a')) {
            return _json(_detail(
              id: 'claim-a',
              status: 'draft',
              version: 8,
              historyVersion: 7,
              revisions: [
                {
                  'revision': 1,
                  'incurred_on': '2026-11-30',
                  'amount': '10.00',
                  'currency': 'USD',
                  'category_id': 'category-a',
                  'project_reference': null,
                  'cost_center_id': null,
                  'purpose': 'Current purpose',
                  'created_at': revisionCreatedAt,
                },
              ],
            ));
          }
          if (request.method == 'GET' &&
              request.url.path.endsWith('/my-expense-claim-choices')) {
            return _json(_choices());
          }
          fail('Unexpected self-service request ${request.method} ${request.url}');
        });
        addTearDown(client.close);

        await tester.pumpWidget(_app(client, locale.$1));
        await tester.pumpAndSettle();
        await tester.tap(find.text(locale.$2).first);
        await tester.pumpAndSettle();

        expect(find.text(locale.$3), findsOneWidget);
        expect(find.text(revisionCreatedAt), findsOneWidget);
        expect(find.textContaining('${locale.$4} 7 ·'), findsOneWidget);
        expect(find.textContaining('${locale.$4} 8 ·'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final locale in [
    (Locale('ar'), 'مسودة', 'آخر تحديث'),
    (Locale('en'), 'Draft', 'Updated'),
    (Locale('fr'), 'Brouillon', 'Mise à jour'),
  ]) {
    testWidgets(
      'self claim summary shows its last update date in ${locale.$1.languageCode}',
      (tester) async {
        final claim = _claimRow('claim-a', 'draft', 1)
          ..['updated_at'] = '2026-12-05T10:15:00Z';
        final client = MockClient((request) async {
          if (request.method == 'GET' &&
              request.url.path.endsWith('/my-expense-claims')) {
            return _json(_collection([claim]));
          }
          fail('Unexpected self-service request ${request.method} ${request.url}');
        });
        addTearDown(client.close);

        await tester.pumpWidget(_app(client, locale.$1));
        await tester.pumpAndSettle();

        expect(find.text(locale.$2), findsOneWidget);
        expect(find.textContaining('${locale.$3} 2026-12-05'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('draft submit uses own route, claim version, and operation ID', (
    tester,
  ) async {
    final requests = <http.Request>[];
    var submitted = false;
    final client = MockClient((request) async {
      requests.add(request);
      if (request.method == 'GET' && request.url.path.endsWith('/my-expense-claims')) {
        return _json(_collection([_claimRow('claim-a', submitted ? 'submitted' : 'draft', submitted ? 8 : 7)]));
      }
      if (request.method == 'GET' && request.url.path.endsWith('/my-expense-claims/claim-a')) {
        return _json(_detail(id: 'claim-a', status: submitted ? 'submitted' : 'draft', version: submitted ? 8 : 7, canSubmit: !submitted));
      }
      if (request.method == 'GET' && request.url.path.endsWith('/my-expense-claim-choices')) {
        return _json(_choices());
      }
      if (request.method == 'POST' && request.url.path.endsWith('/my-expense-claims/claim-a/submit')) {
        expect(request.headers['if-match'], '7');
        expect(request.headers['x-operation-id'], matches(RegExp(r'^[0-9a-f-]{36}$')));
        expect(jsonDecode(request.body), isEmpty);
        expect(request.url.queryParameters, isEmpty);
        submitted = true;
        return _json({'claim': {'id': 'claim-a', 'status': 'submitted', 'version': 8, 'revision': 1}});
      }
      fail('Unexpected self-service request ${request.method} ${request.url}');
    });
    addTearDown(client.close);

    await tester.pumpWidget(_app(client, const Locale('en')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Draft').first);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('my-expense-claim-action-submit')));
    await tester.pumpAndSettle();

    final mutation = requests.singleWhere((request) => request.method == 'POST');
    expect(mutation.url.path, '/v1/companies/company-a/my-expense-claims/claim-a/submit');
    expect(mutation.url.path, isNot(contains('/employees/')));
    expect(mutation.headers['if-match'], '7');
    expect(mutation.headers['x-operation-id'], matches(RegExp(r'^[0-9a-f-]{36}$')));
    expect(tester.takeException(), isNull);
  });

  testWidgets('create draft is server gated and uses employee version and operation ID', (
    tester,
  ) async {
    final requests = <http.Request>[];
    var created = false;
    final client = MockClient((request) async {
      requests.add(request);
      if (request.method == 'GET' && request.url.path.endsWith('/my-expense-claims')) {
        return _json(_collection(
          created ? [_claimRow('claim-new', 'draft', 1)] : const [],
          canCreate: true,
          employeeVersion: 23,
        ));
      }
      if (request.method == 'GET' && request.url.path.endsWith('/my-expense-claim-choices')) {
        return _json(_choices());
      }
      if (request.method == 'POST' && request.url.path == '/v1/companies/company-a/my-expense-claims') {
        expect(request.headers['if-match'], '23');
        expect(request.headers['x-operation-id'], matches(RegExp(r'^[0-9a-f-]{36}$')));
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        expect(body.keys.toSet(), {
          'incurred_on', 'amount', 'currency', 'category_id', 'purpose',
          'project_reference', 'cost_center_id',
        });
        expect(body, isNot(contains('employee_id')));
        expect(body, isNot(contains('branch_id')));
        created = true;
        return _json({'claim': {'id': 'claim-new', 'status': 'draft', 'version': 1, 'revision': 1}}, 201);
      }
      if (request.method == 'GET' && request.url.path.endsWith('/my-expense-claims/claim-new')) {
        return _json(_detail(id: 'claim-new', status: 'draft', version: 1));
      }
      fail('Unexpected self-service request ${request.method} ${request.url}');
    });
    addTearDown(client.close);

    await tester.pumpWidget(_app(client, const Locale('en')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('my-expense-claim-create')));
    await tester.pumpAndSettle();

    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), '2026-12-01');
    await tester.enterText(fields.at(1), '12.50');
    await tester.enterText(fields.at(2), 'Travel expense');
    final selectors = find.byType(DropdownButtonFormField<String>);
    await tester.tap(selectors.at(0));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Meals').last);
    await tester.pumpAndSettle();
    await tester.tap(selectors.at(1));
    await tester.pumpAndSettle();
    await tester.tap(find.text('USD').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save').last);
    await tester.pumpAndSettle();

    final creation = requests.singleWhere(
      (request) => request.method == 'POST' && request.url.path.endsWith('/my-expense-claims'),
    );
    expect(creation.url.queryParameters, isEmpty);
    expect(creation.headers['if-match'], '23');
    expect(creation.headers['x-operation-id'], matches(RegExp(r'^[0-9a-f-]{36}$')));
    expect(creation.url.path, isNot(contains('/employees/')));
    expect(tester.takeException(), isNull);
  });

  test('self-service claim client keeps every mutation on own routes with concurrency headers', () {
    final source = File('lib/data/host_client.dart').readAsStringSync();
    final page = File('lib/presentation/my_expense_claims_page.dart').readAsStringSync();
    final create = _between(
      source,
      'Future<Map<String, dynamic>> createMyExpenseClaimDraft(',
      'Future<Map<String, dynamic>> myExpenseClaimDetail(',
    );
    final revise = _between(
      source,
      'Future<Map<String, dynamic>> reviseMyExpenseClaim(',
      'Future<Map<String, dynamic>> correctMyExpenseClaim(',
    );
    final correct = _between(
      source,
      'Future<Map<String, dynamic>> correctMyExpenseClaim(',
      'Future<Map<String, dynamic>> submitMyExpenseClaim(',
    );
    final withdraw = _between(
      source,
      'Future<Map<String, dynamic>> withdrawMyExpenseClaim(',
      'Future<Map<String, dynamic>> _myExpenseClaimMutation(',
    );
    final mutation = _between(
      source,
      'Future<Map<String, dynamic>> _myExpenseClaimMutation(',
      'Future<ExpenseClaimCategoryChoices> expenseClaimDraftCategories(',
    );

    expect(create, contains(r"'/v1/companies/$company/my-expense-claims'"));
    expect(create, contains(r"'if-match': '$employeeVersion'"));
    expect(create, contains("'x-operation-id': operation"));
    expect(revise, contains("'revisions'"));
    expect(correct, contains("'corrections'"));
    expect(withdraw, contains(r"'/v1/companies/$company/my-expense-claims/$claimId/withdraw'"));
    expect(withdraw, contains(r"'if-match': '$claimVersion'"));
    expect(withdraw, contains("'x-operation-id': operation"));
    expect(mutation, contains(r"'/v1/companies/$company/my-expense-claims/$claimId/$action'"));
    expect(mutation, contains(r"'if-match': '$claimVersion'"));
    expect(mutation, contains("'x-operation-id': operation"));
    expect(source, contains("resubmit ? 'resubmit' : 'submit'"));
    expect(page, contains("list.capabilities['can_create_draft'] != true"));
    expect(page, contains('final employeeVersion = list.employeeVersion'));
    expect(page, isNot(contains("'/employees/")));
    expect(page, isNot(contains('branch_id')));
    expect(page, isNot(contains('employee_id')));
  });
}
