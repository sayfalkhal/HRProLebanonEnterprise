import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/application/providers.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/l10n/generated/app_localizations.dart';
import 'package:hrpro_desktop/presentation/employee_profile_dialog.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _ExpenseClaimsSession extends SessionController {
  @override
  String? build() => 'expense-claims-widget-session';
}

http.Response _json(Object value, int status) => http.Response.bytes(
  utf8.encode(jsonEncode(value)),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

const _company = Company('company-id', 'LB01', {
  'ar': 'شركة الاختبار',
  'en': 'Test company',
  'fr': 'Société test',
});
const _employeeId = '91000000-0000-4000-a000-000000000001';
const _claimId = '92000000-0000-4000-a000-000000000001';
const _collectionPath =
    '/v1/companies/company-id/employees/$_employeeId/expense-claims';
const _detailPath = '$_collectionPath/$_claimId';

EmployeeRecord _employee({
  String id = _employeeId,
  bool canManage = false,
  bool canReadSensitive = true,
  String? branchId,
}) => EmployeeRecord(
  id: id,
  employeeNo: 'F42-001',
  status: 'active',
  hireDate: '2025-01-01',
  version: 7,
  personal: const {
    'name_ar': 'موظف مطالبات اصطناعي',
    'name_en': 'Synthetic claims employee',
    'name_fr': 'Employé synthétique',
  },
  canManage: canManage,
  canReadSensitive: canReadSensitive,
  branchId: branchId,
);

Map<String, dynamic> _capabilities({
  required bool canRead,
  required bool canCreateDraft,
  required bool canReviseDraft,
  required bool canWithdrawDraft,
  bool canSubmit = false,
  bool canReview = false,
}) => {
  'can_read': canRead,
  'can_create_draft': canCreateDraft,
  'can_revise_draft': canReviseDraft,
  'can_withdraw_draft': canWithdrawDraft,
  'can_submit': canSubmit,
  'can_review': canReview,
};

Map<String, dynamic> _claimMetadata({
  String id = _claimId,
  String status = 'draft',
  int version = 1,
  int revision = 1,
  String? branchIdAtSubmission,
  bool includeBranchSnapshot = true,
}) => {
  'id': id,
  'status': status,
  'version': version,
  'current_revision': revision,
  if (includeBranchSnapshot) 'branch_id_at_submission': branchIdAtSubmission,
  'submitted_by': 'expense-claims-actor',
  'created_at': '2026-12-04T12:00:00Z',
  'updated_at': '2026-12-04T12:00:00Z',
};

Map<String, dynamic> _claimDetail({
  String claimId = _claimId,
  String purpose = 'Synthetic original purpose',
  String status = 'draft',
  int version = 1,
  int currentRevision = 1,
  String? categoryId,
  Map<String, dynamic>? capabilities,
  List<Map<String, dynamic>>? revisions,
  List<Map<String, dynamic>>? history,
  List<Map<String, dynamic>>? reviewCycles,
  String? branchIdAtSubmission,
  bool includeBranchSnapshot = true,
}) => {
  'claim': _claimMetadata(
    id: claimId,
    status: status,
    version: version,
    revision: currentRevision,
    branchIdAtSubmission: branchIdAtSubmission,
    includeBranchSnapshot: includeBranchSnapshot,
  ),
  'revisions': revisions ??
      [
        {
          'revision': 1,
          'incurred_on': '2026-12-01',
          'amount': '14.25',
          'currency': 'QWE',
          'category_id': categoryId,
          'project_reference': null,
          'cost_center_id': null,
          'purpose': purpose,
          'created_by': 'expense-claims-actor',
          'created_at': '2026-12-04T12:00:00Z',
        },
      ],
  'history': history ??
      [
        {
          'version': 1,
          'event': 'draft_created',
          'actor_id': 'expense-claims-actor',
          'created_at': '2026-12-04T12:00:00Z',
        },
      ],
  'review_cycles': reviewCycles ?? const [],
  'capabilities': capabilities ?? {
    'can_read': true,
    'can_submit': false,
    'can_review': false,
    'can_resubmit': false,
    'can_correct': false,
  },
};

Map<String, dynamic> _collection({
  required bool canRead,
  required bool canCreateDraft,
  required bool canReviseDraft,
  required bool canWithdrawDraft,
  bool canSubmit = false,
  bool canReview = false,
  List<Map<String, dynamic>> claims = const [],
}) => {
  'claims': claims,
  'capabilities': _capabilities(
    canRead: canRead,
    canCreateDraft: canCreateDraft,
    canReviseDraft: canReviseDraft,
    canWithdrawDraft: canWithdrawDraft,
    canSubmit: canSubmit,
    canReview: canReview,
  ),
};

Widget _app(
  HostClient host, {
  EmployeeRecord? employee,
  Locale locale = const Locale('en'),
  bool canReadSensitive = true,
  List<OrganizationUnit> organizationUnits = const [],
}) => ProviderScope(
  overrides: [
    sessionProvider.overrideWith(_ExpenseClaimsSession.new),
    hostProvider.overrideWithValue(host),
  ],
  child: MaterialApp(
    locale: locale,
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    home: Scaffold(
      body: Center(
        child: EmployeeProfileDialog(
          company: _company,
          employee: employee ?? _employee(),
          canReadSensitive: canReadSensitive,
          organizationUnits: organizationUnits,
        ),
      ),
    ),
  ),
);

Future<void> _openClaims(
  WidgetTester tester,
  MockClient client, {
  EmployeeRecord? employee,
  Locale locale = const Locale('en'),
  bool canReadSensitive = true,
  List<http.Request>? choiceReads,
  List<String> activeCategoryIds = const [
    '93000000-0000-4000-a000-000000000010',
  ],
  List<OrganizationUnit> organizationUnits = const [],
  Future<http.Response> Function()? categoryResponse,
}) async {
  final scopedClient = MockClient((request) async {
    if (request.method == 'GET' &&
        (request.url.path ==
                '/v1/companies/company-id/expense-claim-categories' ||
            request.url.path ==
                '/v1/companies/company-id/expense-claim-currencies')) {
      choiceReads?.add(request);
      if (request.url.path.endsWith('/expense-claim-categories')) {
        if (categoryResponse != null) return categoryResponse();
        return _json({
          'categories': [
            for (final id in activeCategoryIds)
              {
                'id': id,
                'code': 'TRAVEL',
                'label_ar': 'سفر',
                'label_en': 'Travel',
                'label_fr': 'Voyage',
              },
          ],
          'capabilities': {'can_read_choices': true, 'can_configure': false},
        }, 200);
      }
      return _json({
        'currencies': ['QWE'],
        'capabilities': {'can_read_choices': true, 'can_configure': false},
      }, 200);
    }
    return client.send(request);
  });
  addTearDown(scopedClient.close);
  addTearDown(client.close);
  await tester.binding.setSurfaceSize(const Size(1500, 1000));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    _app(
      HostClient(
        Uri.parse('https://server200:8788'),
        scopedClient,
        allowLoopbackHttp: false,
      ),
      employee: employee,
      locale: locale,
      canReadSensitive: canReadSensitive,
      organizationUnits: organizationUnits,
    ),
  );
  await tester.pumpAndSettle();
  final tabLabel = switch (locale.languageCode) {
    'ar' => 'مطالبات المصاريف',
    'fr' => 'Notes de frais',
    _ => 'Expense Claims',
  };
  final tab = find.text(tabLabel).last;
  await tester.ensureVisible(tab);
  await tester.tap(tab);
  await tester.pumpAndSettle();
}

Future<void> _expectUnknownClaimLabels(
  WidgetTester tester, {
  required Locale locale,
  required String statusLabel,
  required String eventLabel,
}) async {
  const unknownStatus = 'internal_future_status_code';
  const unknownEvent = 'internal_future_event_code';
  final client = MockClient((request) async {
    if (request.method == 'GET' && request.url.path == _collectionPath) {
      return _json(_collection(
        canRead: true,
        canCreateDraft: false,
        canReviseDraft: false,
        canWithdrawDraft: false,
        claims: [_claimMetadata(status: unknownStatus)],
      ), 200);
    }
    if (request.method == 'GET' && request.url.path == _detailPath) {
      return _json(_claimDetail(
        status: unknownStatus,
        history: [
          {
            'version': 2,
            'event': unknownEvent,
            'actor_id': 'expense-claims-actor',
            'created_at': '2026-12-04T12:30:00Z',
          },
        ],
        capabilities: {
          'can_read': true,
          'can_submit': false,
          'can_review': false,
          'can_resubmit': false,
          'can_correct': false,
        },
      ), 200);
    }
    return _json({'error': 'unexpected request'}, 404);
  });

  await _openClaims(tester, client, locale: locale);
  await tester.tap(find.byKey(ValueKey('expense-claim-row-$_claimId')));
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.text(eventLabel));
  expect(find.text(statusLabel), findsOneWidget);
  expect(find.text(eventLabel), findsOneWidget);
  expect(find.text(unknownStatus), findsNothing);
  expect(find.text(unknownEvent), findsNothing);
  expect(tester.takeException(), isNull);
}

Future<void> _fillRequiredDraft(
  WidgetTester tester, {
  String amount = '14.250',
  String currency = 'QWE',
  String purpose = 'Synthetic expense purpose',
}) async {
  await tester.tap(find.byKey(const ValueKey('expense-claim-incurred-on')));
  await tester.pumpAndSettle();
  final today = DateTime.now();
  await tester.tap(find.text('${today.day}').last);
  await tester.pumpAndSettle();
  await tester.tap(find.text('OK'));
  await tester.pumpAndSettle();
  final amountField = find.byKey(const ValueKey('expense-claim-amount'));
  await tester.ensureVisible(amountField);
  await tester.enterText(
    amountField,
    amount,
  );
  final currencyField = find.byKey(const ValueKey('expense-claim-currency'));
  await tester.ensureVisible(currencyField);
  await tester.tap(currencyField);
  await tester.pumpAndSettle();
  await tester.tap(find.text(currency).last);
  await tester.pumpAndSettle();
  final purposeField = find.byKey(const ValueKey('expense-claim-purpose'));
  await tester.ensureVisible(purposeField);
  await tester.enterText(
    purposeField,
    purpose,
  );
}

void main() {
  testWidgets('switching employee scope clears old claim details', (tester) async {
    const otherEmployeeId = '91000000-0000-4000-a000-000000000002';
    final firstCollectionPath = _collectionPath;
    final secondCollectionPath =
        '/v1/companies/company-id/employees/$otherEmployeeId/expense-claims';
    final pendingOldDetail = Completer<http.Response>();
    final pendingSecondCollection = Completer<http.Response>();
    var firstDetailReads = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == firstCollectionPath) {
        return _json(
          _collection(
            canRead: true,
            canCreateDraft: false,
            canReviseDraft: false,
            canWithdrawDraft: false,
            claims: [_claimMetadata()],
          ),
          200,
        );
      }
      if (request.method == 'GET' && request.url.path == secondCollectionPath) {
        return pendingSecondCollection.future;
      }
      if (request.method == 'GET' && request.url.path == _detailPath) {
        firstDetailReads++;
        if (firstDetailReads == 1) {
          return _json(
            _claimDetail(purpose: 'Employee A private purpose'),
            200,
          );
        }
        return pendingOldDetail.future;
      }
      return _json({'error': 'not_found'}, 404);
    });
    final host = HostClient(
      Uri.parse('https://server200:8788'),
      client,
      allowLoopbackHttp: false,
    );
    await tester.binding.setSurfaceSize(const Size(1500, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(_app(host));
    await tester.pumpAndSettle();
    final claimsTab = find.text('Expense Claims').last;
    await tester.ensureVisible(claimsTab);
    await tester.tap(claimsTab);
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(ValueKey('expense-claim-row-$_claimId')));
    await tester.pumpAndSettle();
    expect(find.text('Employee A private purpose'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('expense-claim-refresh')));
    await tester.pump();
    await tester.pump();
    expect(firstDetailReads, 2);
    expect(find.text('Employee A private purpose'), findsNothing);

    await tester.pumpWidget(
      _app(host, employee: _employee(id: otherEmployeeId)),
    );
    await tester.pump();
    expect(find.text('Employee A private purpose'), findsNothing);
    expect(find.byKey(ValueKey('expense-claim-row-$_claimId')), findsNothing);

    pendingOldDetail.complete(
      _json(_claimDetail(purpose: 'Late Employee A private purpose'), 200),
    );
    pendingSecondCollection.complete(
      _json(
        _collection(
          canRead: true,
          canCreateDraft: false,
          canReviseDraft: false,
          canWithdrawDraft: false,
        ),
        200,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Employee A private purpose'), findsNothing);
    expect(find.text('Late Employee A private purpose'), findsNothing);
    expect(tester.takeException(), isNull);
    client.close();
  });

  testWidgets('unknown claim status and history event are localized in English', (
    tester,
  ) async {
    await _expectUnknownClaimLabels(
      tester,
      locale: const Locale('en'),
      statusLabel: 'Other status',
      eventLabel: 'Other status change',
    );
  });

  testWidgets('unknown claim status and history event are localized in Arabic', (
    tester,
  ) async {
    await _expectUnknownClaimLabels(
      tester,
      locale: const Locale('ar'),
      statusLabel: 'حالة أخرى',
      eventLabel: 'تغيير حالة آخر',
    );
  });

  testWidgets('unknown claim status and history event are localized in French', (
    tester,
  ) async {
    await _expectUnknownClaimLabels(
      tester,
      locale: const Locale('fr'),
      statusLabel: 'Autre état',
      eventLabel: 'Autre changement d’état',
    );
  });

  testWidgets('company-scope choice reads omit branch_id', (tester) async {
    final choiceReads = <http.Request>[];
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _collectionPath) {
        return _json(_collection(
          canRead: false,
          canCreateDraft: true,
          canReviseDraft: false,
          canWithdrawDraft: false,
        ), 200);
      }
      fail('Company-scope choice reads are handled by the source fixture');
    });

    await _openClaims(
      tester,
      client,
      employee: _employee(branchId: null),
      choiceReads: choiceReads,
    );
    await tester.tap(find.byKey(const ValueKey('expense-claim-create-draft')));
    await tester.pumpAndSettle();

    expect(choiceReads, hasLength(2));
    expect(
      choiceReads.map((request) => request.url.path.split('/').last).toSet(),
      {'expense-claim-categories', 'expense-claim-currencies'},
    );
    expect(choiceReads.every((request) => request.url.queryParameters.isEmpty), isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'draft choices use current branch while revisions use frozen claim branch',
    (tester) async {
      const currentBranch = '81000000-0000-4000-a000-000000000002';
      const filedBranch = '81000000-0000-4000-a000-000000000001';
      final choiceReads = <http.Request>[];
      final client = MockClient((request) async {
        if (request.method == 'GET' && request.url.path == _collectionPath) {
          return _json(_collection(
            canRead: true,
            canCreateDraft: true,
            canReviseDraft: true,
            canWithdrawDraft: false,
            claims: [_claimMetadata(branchIdAtSubmission: filedBranch)],
          ), 200);
        }
        if (request.method == 'GET' && request.url.path == _detailPath) {
          return _json(_claimDetail(branchIdAtSubmission: filedBranch), 200);
        }
        return _json({'error': 'not_found'}, 404);
      });

      await _openClaims(
        tester,
        client,
        employee: _employee(branchId: currentBranch),
        choiceReads: choiceReads,
      );
      await tester.tap(find.byKey(const ValueKey('expense-claim-create-draft')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('expense-claim-currency')), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(ValueKey('expense-claim-row-$_claimId')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('expense-claim-revise-draft')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('expense-claim-currency')), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      expect(choiceReads, hasLength(4));
      expect(
        choiceReads.map((request) => request.url.queryParameters['branch_id']),
        [currentBranch, currentBranch, filedBranch, filedBranch],
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('fresh draft persists an explicitly selected active category', (
    tester,
  ) async {
    const categoryId = '93000000-0000-4000-a000-000000000010';
    const branchId = '81000000-0000-4000-a000-000000000002';
    final choiceReads = <http.Request>[];
    Map<String, dynamic>? savedBody;
    var saved = false;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _collectionPath) {
        return _json(_collection(
          canRead: true,
          canCreateDraft: !saved,
          canReviseDraft: false,
          canWithdrawDraft: false,
          claims: saved ? [_claimMetadata()] : const [],
        ), 200);
      }
      if (request.method == 'POST' && request.url.path == _collectionPath) {
        savedBody = Map<String, dynamic>.from(jsonDecode(request.body) as Map);
        saved = true;
        return _json({
          'claim': {
            'id': _claimId,
            'status': 'draft',
            'version': 1,
            'revision': 1,
          },
        }, 201);
      }
      if (request.method == 'GET' && request.url.path == _detailPath) {
        return _json(_claimDetail(
          categoryId: categoryId,
          capabilities: {
            'can_read': true,
            'can_submit': true,
            'can_review': false,
            'can_resubmit': false,
            'can_correct': false,
          },
        ), 200);
      }
      return _json({'error': 'not_found'}, 404);
    });

    await _openClaims(
      tester,
      client,
      employee: _employee(branchId: branchId),
      choiceReads: choiceReads,
    );
    await tester.tap(find.byKey(const ValueKey('expense-claim-create-draft')));
    await tester.pumpAndSettle();
    await _fillRequiredDraft(tester);

    final categoryField = find.byKey(const ValueKey('expense-claim-category'));
    await tester.ensureVisible(categoryField);
    await tester.tap(categoryField);
    await tester.pumpAndSettle();
    expect(find.text('TRAVEL · Travel'), findsOneWidget);
    await tester.tap(find.text('TRAVEL · Travel').last);
    await tester.pumpAndSettle();

    final save = find.byKey(const ValueKey('expense-claim-save-draft'));
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();

    expect(savedBody?['category_id'], categoryId);
    expect(
      choiceReads.map((request) => request.url.queryParameters['branch_id']),
      [branchId, branchId],
    );
    expect(tester.takeException(), isNull);
  });

  for (final snapshotCase in [
    (name: 'missing', includeSnapshot: false, malformed: false),
    (name: 'malformed', includeSnapshot: true, malformed: true),
  ]) {
    testWidgets(
      'claim revision fails closed for ${snapshotCase.name} frozen branch scope',
      (tester) async {
        final choiceReads = <http.Request>[];
        final client = MockClient((request) async {
          if (request.method == 'GET' && request.url.path == _collectionPath) {
            return _json(_collection(
              canRead: true,
              canCreateDraft: false,
              canReviseDraft: true,
              canWithdrawDraft: false,
              claims: [_claimMetadata()],
            ), 200);
          }
          if (request.method == 'GET' && request.url.path == _detailPath) {
            final detail = _claimDetail(
              includeBranchSnapshot: snapshotCase.includeSnapshot,
            );
            if (snapshotCase.malformed) {
              (detail['claim'] as Map<String, dynamic>)['branch_id_at_submission'] = 42;
            }
            return _json(detail, 200);
          }
          return _json({'error': 'not_found'}, 404);
        });

        await _openClaims(tester, client, choiceReads: choiceReads);
        await tester.tap(find.byKey(ValueKey('expense-claim-row-$_claimId')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('expense-claim-revise-draft')));
        await tester.pumpAndSettle();

        expect(choiceReads, isEmpty);
        expect(find.byKey(const ValueKey('expense-claim-currency')), findsNothing);
        expect(
          find.text(
            'Could not resolve the claim’s frozen branch scope; reload its details.',
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('server capabilities gate draft actions despite employee manage', (
    tester,
  ) async {
    var listReads = 0;
    final requests = <String>[];
    final client = MockClient((request) async {
      requests.add('${request.method} ${request.url.path}');
      if (request.method == 'GET' && request.url.path == _collectionPath) {
        listReads++;
        return _json(
          _collection(
            canRead: true,
            canCreateDraft: false,
            canReviseDraft: false,
            canWithdrawDraft: false,
            claims: [
              {
                ..._claimMetadata(),
                'amount': '987654.321',
                'purpose': 'SENTINEL_LIST_PURPOSE_MUST_STAY_HIDDEN',
              },
            ],
          ),
          200,
        );
      }
      if (request.method == 'GET' && request.url.path == _detailPath) {
        return _json(_claimDetail(), 200);
      }
      return _json({'error': 'not_found'}, 404);
    });

    await _openClaims(
      tester,
      client,
      employee: _employee(canManage: true),
      locale: const Locale('ar'),
    );

    expect(listReads, 1);
    await tester.tap(find.byKey(const ValueKey('expense-claim-row-$_claimId')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('employee-expense-claims-view')),
        findsOneWidget);
    expect(find.text('Synthetic original purpose'), findsOneWidget);
    expect(find.text('SENTINEL_LIST_PURPOSE_MUST_STAY_HIDDEN'), findsNothing);
    expect(find.text('987654.321'), findsNothing);
    expect(find.text('تفاصيل المطالبة'), findsOneWidget);
    expect(find.byKey(const ValueKey('expense-claim-create-draft')),
        findsNothing);
    expect(find.byKey(const ValueKey('expense-claim-revise-draft')),
        findsNothing);
    expect(find.byKey(const ValueKey('expense-claim-withdraw-draft')),
        findsNothing);
    expect(requests, ['GET $_collectionPath', 'GET $_detailPath']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('submit remains disabled until a category ID is available', (tester) async {
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _collectionPath) {
        return _json(_collection(
          canRead: true,
          canCreateDraft: false,
          canReviseDraft: false,
          canWithdrawDraft: false,
          canSubmit: true,
          claims: [_claimMetadata()],
        ), 200);
      }
      if (request.method == 'GET' && request.url.path == _detailPath) {
        return _json(_claimDetail(
          capabilities: {
            'can_read': true,
            'can_submit': true,
            'can_review': false,
            'can_resubmit': false,
            'can_correct': false,
          },
        ), 200);
      }
      fail('No mutation should be sent without a selected category');
    });
    await _openClaims(tester, client);
    await tester.tap(find.byKey(ValueKey('expense-claim-row-$_claimId')));
    await tester.pumpAndSettle();
    final submit = tester.widget<TextButton>(find.byKey(const ValueKey('expense-claim-submit')));
    expect(submit.onPressed, isNull);
    expect(find.text('The claim needs an active category in its exact scope before submission.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('submit stays disabled when saved category is no longer active', (
    tester,
  ) async {
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _collectionPath) {
        return _json(_collection(
          canRead: true,
          canCreateDraft: false,
          canReviseDraft: false,
          canWithdrawDraft: false,
          canSubmit: true,
          claims: [_claimMetadata()],
        ), 200);
      }
      if (request.method == 'GET' && request.url.path == _detailPath) {
        return _json(_claimDetail(
          categoryId: '93000000-0000-4000-a000-000000000099',
          capabilities: {
            'can_read': true,
            'can_submit': true,
            'can_review': false,
            'can_resubmit': false,
            'can_correct': false,
          },
        ), 200);
      }
      fail('No mutation should be sent for an unavailable category');
    });

    await _openClaims(tester, client);
    await tester.tap(find.byKey(ValueKey('expense-claim-row-$_claimId')));
    await tester.pumpAndSettle();

    final submit = tester.widget<TextButton>(
      find.byKey(const ValueKey('expense-claim-submit')),
    );
    expect(submit.onPressed, isNull);
    expect(
      find.text(
        'The claim needs an active category in its exact scope before submission.',
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('submit stays disabled when saved currency is no longer active', (
    tester,
  ) async {
    final choiceReads = <http.Request>[];
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _collectionPath) {
        return _json(_collection(
          canRead: true,
          canCreateDraft: false,
          canReviseDraft: false,
          canWithdrawDraft: false,
          canSubmit: true,
          claims: [_claimMetadata()],
        ), 200);
      }
      if (request.method == 'GET' && request.url.path == _detailPath) {
        return _json(_claimDetail(
          branchIdAtSubmission: 'claim-branch',
          revisions: [
            {
              'revision': 1,
              'incurred_on': '2026-12-01',
              'amount': '14.25',
              'currency': 'OLD',
              'category_id': '93000000-0000-4000-a000-000000000010',
              'project_reference': null,
              'cost_center_id': null,
              'purpose': 'Synthetic old currency claim',
              'created_by': 'expense-claims-actor',
              'created_at': '2026-12-04T12:00:00Z',
            },
          ],
          capabilities: {
            'can_read': true,
            'can_submit': true,
            'can_review': false,
            'can_resubmit': false,
            'can_correct': false,
          },
        ), 200);
      }
      fail('No mutation should be sent for a currency missing from the exact-scope allowlist');
    });

    await _openClaims(
      tester,
      client,
      employee: _employee(branchId: 'current-branch'),
      choiceReads: choiceReads,
    );
    await tester.tap(find.byKey(ValueKey('expense-claim-row-$_claimId')));
    await tester.pumpAndSettle();

    final submit = tester.widget<TextButton>(
      find.byKey(const ValueKey('expense-claim-submit')),
    );
    expect(submit.onPressed, isNull);
    expect(
      find.text(
        'The saved currency is no longer active in the exact scope; correct the claim before submission.',
      ),
      findsOneWidget,
    );
    expect(
      choiceReads.map((request) => request.url.queryParameters['branch_id']),
      ['claim-branch', 'claim-branch'],
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('stale currency blocks rejected-claim resubmission', (
    tester,
  ) async {
    final choiceReads = <http.Request>[];
    var resubmitAttempts = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _collectionPath) {
        return _json(_collection(
          canRead: true,
          canCreateDraft: false,
          canReviseDraft: false,
          canWithdrawDraft: false,
          claims: [
            _claimMetadata(
              status: 'rejected',
              branchIdAtSubmission: 'historical-branch',
            ),
          ],
        ), 200);
      }
      if (request.method == 'GET' && request.url.path == _detailPath) {
        return _json(_claimDetail(
          status: 'rejected',
          branchIdAtSubmission: 'historical-branch',
          revisions: [
            {
              'revision': 1,
              'incurred_on': '2026-12-01',
              'amount': '14.25',
              'currency': 'OLD',
              'category_id': '93000000-0000-4000-a000-000000000010',
              'project_reference': null,
              'cost_center_id': null,
              'purpose': 'Synthetic rejected claim',
              'created_by': 'expense-claims-actor',
              'created_at': '2026-12-04T12:00:00Z',
            },
          ],
          capabilities: {
            'can_read': true,
            'can_submit': false,
            'can_review': false,
            'can_resubmit': true,
            'can_correct': false,
          },
        ), 200);
      }
      if (request.method == 'POST' && request.url.path == '$_detailPath/resubmit') {
        resubmitAttempts++;
        return _json({'error': 'unexpected_resubmit'}, 409);
      }
      return _json({'error': 'not_found'}, 404);
    });

    await _openClaims(
      tester,
      client,
      employee: _employee(branchId: 'current-branch'),
      choiceReads: choiceReads,
    );
    await tester.tap(find.byKey(ValueKey('expense-claim-row-$_claimId')));
    await tester.pumpAndSettle();

    final resubmit = tester.widget<TextButton>(
      find.byKey(const ValueKey('expense-claim-resubmit')),
    );
    expect(resubmit.onPressed, isNull);
    expect(
      choiceReads.map((request) => request.url.queryParameters['branch_id']),
      ['historical-branch', 'historical-branch'],
    );
    expect(
      find.text(
        'The saved currency is no longer active in the exact scope; correct the claim before submission.',
      ),
      findsOneWidget,
    );
    expect(resubmitAttempts, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('submit stays disabled while active categories are loading', (
    tester,
  ) async {
    final pendingCategories = Completer<http.Response>();
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _collectionPath) {
        return _json(_collection(
          canRead: true,
          canCreateDraft: false,
          canReviseDraft: false,
          canWithdrawDraft: false,
          canSubmit: true,
          claims: [_claimMetadata()],
        ), 200);
      }
      if (request.method == 'GET' && request.url.path == _detailPath) {
        return _json(_claimDetail(
          categoryId: '93000000-0000-4000-a000-000000000010',
          capabilities: {
            'can_read': true,
            'can_submit': true,
            'can_review': false,
            'can_resubmit': false,
            'can_correct': false,
          },
        ), 200);
      }
      fail('No mutation should be sent while categories are loading');
    });

    await _openClaims(
      tester,
      client,
      categoryResponse: () => pendingCategories.future,
    );
    await tester.tap(find.byKey(ValueKey('expense-claim-row-$_claimId')));
    await tester.pumpAndSettle();

    expect(
      tester.widget<TextButton>(
        find.byKey(const ValueKey('expense-claim-submit')),
      ).onPressed,
      isNull,
    );
    expect(
      find.text('Checking active category and currency in the claim scope before submission.'),
      findsOneWidget,
    );
    pendingCategories.complete(_json({
      'categories': [
        {
          'id': '93000000-0000-4000-a000-000000000010',
          'code': 'TRAVEL',
          'label_ar': 'سفر',
          'label_en': 'Travel',
          'label_fr': 'Voyage',
        },
      ],
      'capabilities': {'can_read_choices': true, 'can_configure': false},
    }, 200));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextButton>(
        find.byKey(const ValueKey('expense-claim-submit')),
      ).onPressed,
      isNotNull,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('submit stays disabled when exact-scope category lookup fails', (
    tester,
  ) async {
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _collectionPath) {
        return _json(_collection(
          canRead: true,
          canCreateDraft: false,
          canReviseDraft: false,
          canWithdrawDraft: false,
          canSubmit: true,
          claims: [_claimMetadata()],
        ), 200);
      }
      if (request.method == 'GET' && request.url.path == _detailPath) {
        return _json(_claimDetail(
          categoryId: '93000000-0000-4000-a000-000000000010',
          capabilities: {
            'can_read': true,
            'can_submit': true,
            'can_review': false,
            'can_resubmit': false,
            'can_correct': false,
          },
        ), 200);
      }
      fail('No mutation should be sent when category lookup fails');
    });

    await _openClaims(
      tester,
      client,
      categoryResponse: () async => _json({'error': 'forbidden'}, 403),
    );
    await tester.tap(find.byKey(ValueKey('expense-claim-row-$_claimId')));
    await tester.pumpAndSettle();

    expect(
      tester.widget<TextButton>(
        find.byKey(const ValueKey('expense-claim-submit')),
      ).onPressed,
      isNull,
    );
    expect(
      find.text(
        'Could not verify active category and currency in the claim scope; refresh the details before submitting.',
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  for (final scenario in [
    (
      code: 'expense_claim_limit_exceeded',
      status: 422,
      ar: 'يتجاوز مبلغ المطالبة الحد المعتمد لهذه الفئة والعملة في هذا النطاق. عدّل المطالبة أو اطلب مراجعة إعداد الحد.',
      en: 'The claim amount exceeds the configured limit for this category, currency, and scope. Revise the claim or ask an administrator to review the limit.',
      fr: 'Le montant de la demande dépasse la limite configurée pour cette catégorie, cette devise et cette portée. Modifiez la demande ou demandez à un administrateur de vérifier la limite.',
    ),
    (
      code: 'expense_claim_limit_setup_required',
      status: 409,
      ar: 'يجب إعداد حد معتمد للمطالبة في هذا النطاق قبل التقديم. تواصل مع مسؤول المصاريف.',
      en: 'An approved expense limit must be configured for this scope before submission. Contact an expense administrator.',
      fr: 'Une limite approuvée doit être configurée pour cette portée avant l’envoi. Contactez un administrateur des notes de frais.',
    ),
    (
      code: 'expense_claim_limit_ambiguous',
      status: 409,
      ar: 'تتعارض إعدادات الحد ولا يمكن تحديد قاعدة واحدة للمطالبة. تواصل مع مسؤول المصاريف.',
      en: 'The limit configuration is ambiguous, so one rule cannot be selected for this claim. Contact an expense administrator.',
      fr: 'La configuration des limites est ambiguë et aucune règle unique ne peut être sélectionnée. Contactez un administrateur des notes de frais.',
    ),
  ]) {
    for (final language in ['ar', 'en', 'fr']) {
      testWidgets(
        'submission ${scenario.code} limit error is localized in $language',
        (tester) async {
          final client = MockClient((request) async {
            if (request.method == 'GET' && request.url.path == _collectionPath) {
              return _json(
                _collection(
                  canRead: true,
                  canCreateDraft: false,
                  canReviseDraft: false,
                  canWithdrawDraft: false,
                  canSubmit: true,
                  claims: [_claimMetadata()],
                ),
                200,
              );
            }
            if (request.method == 'GET' && request.url.path == _detailPath) {
              return _json(
                _claimDetail(
                  categoryId: '93000000-0000-4000-a000-000000000010',
                  capabilities: {
                    'can_read': true,
                    'can_submit': true,
                    'can_review': false,
                    'can_resubmit': false,
                    'can_correct': false,
                  },
                ),
                200,
              );
            }
            if (request.method == 'POST' &&
                request.url.path == '$_detailPath/submit') {
              return _json({'error': scenario.code}, scenario.status);
            }
            return _json({'error': 'not_found'}, 404);
          });

          await _openClaims(tester, client, locale: Locale(language));
          await tester.tap(find.byKey(ValueKey('expense-claim-row-$_claimId')));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('expense-claim-submit')));
          await tester.pumpAndSettle();

          final expected = switch (language) {
            'ar' => scenario.ar,
            'fr' => scenario.fr,
            _ => scenario.en,
          };
          expect(find.text(expected), findsOneWidget);
          expect(find.byKey(const ValueKey('expense-claim-submit')), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets('submit retry after ambiguous response reuses the same versioned operation', (
    tester,
  ) async {
    final calls = <http.Request>[];
    var status = 'draft';
    var submitAttempts = 0;
    final cycles = [
      {
        'cycle': 1,
        'revision': 1,
        'policy_id': 'policy-1',
        'policy_version': 3,
        'submitted_by': 'submitter-user',
        'status': 'pending',
        'steps': [
          {
            'step_number': 1,
            'reviewer_user_id': 'reviewer-user',
            'decision': null,
            'reason': null,
            'actor_id': null,
            'decided_at': null,
          },
        ],
      },
    ];
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _collectionPath) {
        return _json(
          _collection(
            canRead: true,
            canCreateDraft: false,
            canReviseDraft: false,
            canWithdrawDraft: false,
            canSubmit: true,
            claims: [_claimMetadata(status: status, version: 4)],
          ),
          200,
        );
      }
      if (request.method == 'GET' && request.url.path == _detailPath) {
        return _json(
          _claimDetail(
            status: status,
            version: 4,
            categoryId: '93000000-0000-4000-a000-000000000010',
            capabilities: {
              'can_read': true,
              'can_submit': status == 'draft',
              'can_review': false,
              'can_resubmit': false,
              'can_correct': false,
            },
            reviewCycles: status == 'submitted' ? cycles : const [],
          ),
          200,
        );
      }
      calls.add(request);
      expect(request.method, 'POST');
      expect(request.url.path, '$_detailPath/submit');
      status = 'submitted';
      submitAttempts++;
      if (submitAttempts == 1) {
        throw http.ClientException('Synthetic response lost after commit');
      }
      return _json({
        'claim': {'id': _claimId, 'status': status, 'version': 5, 'revision': 1},
      }, 200);
    });

    await _openClaims(tester, client);
    await tester.tap(find.byKey(ValueKey('expense-claim-row-$_claimId')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('expense-claim-submit')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('expense-claim-submit')));
    await tester.pumpAndSettle();
    final firstOperation = calls.single.headers['x-operation-id'];
    expect(find.text('Could not submit the claim. Retry with the same values after confirming scope configuration.'), findsOneWidget);
    expect(find.byKey(const ValueKey('expense-claim-submit')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('expense-claim-submit')));
    await tester.pumpAndSettle();

    expect(calls, hasLength(2));
    expect(firstOperation, matches(RegExp(r'^[a-f0-9-]{36}$')));
    expect(calls[0].headers['if-match'], '4');
    expect(calls[1].headers['if-match'], '4');
    expect(calls[0].headers['x-operation-id'], firstOperation);
    expect(calls[1].headers['x-operation-id'], firstOperation);
    expect(jsonDecode(calls[0].body), isEmpty);
    expect(jsonDecode(calls[1].body), isEmpty);
    expect(find.text('Submitted'), findsOneWidget);
    expect(find.text('Review cycles'), findsOneWidget);
    expect(find.text('Pending decision'), findsOneWidget);
    expect(find.byKey(const ValueKey('expense-claim-submit')), findsNothing);
    expect(find.text('Record payment'), findsNothing);
    expect(find.text('Export claims'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  for (final localeCase in [
    (
      locale: const Locale('ar'),
      unknown: 'قرار غير معروف',
      pending: 'بانتظار القرار',
    ),
    (
      locale: const Locale('en'),
      unknown: 'Unknown decision',
      pending: 'Pending decision',
    ),
    (
      locale: const Locale('fr'),
      unknown: 'Décision inconnue',
      pending: 'Décision en attente',
    ),
  ]) {
    testWidgets(
      'unknown claim review decision is localized without changing pending in ${localeCase.locale.languageCode}',
      (tester) async {
        const rawDecision = 'future_review_decision';
        final client = MockClient((request) async {
          if (request.method == 'GET' && request.url.path == _collectionPath) {
            return _json(_collection(
              canRead: true,
              canCreateDraft: false,
              canReviseDraft: false,
              canWithdrawDraft: false,
              claims: [_claimMetadata(status: 'submitted', version: 4)],
            ), 200);
          }
          if (request.method == 'GET' && request.url.path == _detailPath) {
            return _json(_claimDetail(
              status: 'submitted',
              version: 4,
              capabilities: {
                'can_read': true,
                'can_submit': false,
                'can_review': false,
                'can_resubmit': false,
                'can_correct': false,
              },
              reviewCycles: [
                {
                  'cycle': 1,
                  'revision': 1,
                  'policy_id': 'policy-1',
                  'policy_version': 1,
                  'submitted_by': 'submitter-user',
                  'status': 'pending',
                  'steps': [
                    {
                      'step_number': 1,
                      'reviewer_user_id': 'reviewer-user',
                      'decision': rawDecision,
                      'reason': null,
                      'actor_id': null,
                      'decided_at': null,
                    },
                    {
                      'step_number': 2,
                      'reviewer_user_id': 'other-reviewer-user',
                      'decision': null,
                      'reason': null,
                      'actor_id': null,
                      'decided_at': null,
                    },
                  ],
                },
              ],
            ), 200);
          }
          return _json({'error': 'not_found'}, 404);
        });

        await _openClaims(tester, client, locale: localeCase.locale);
        await tester.tap(find.byKey(ValueKey('expense-claim-row-$_claimId')));
        await tester.pumpAndSettle();

        expect(find.textContaining(localeCase.unknown), findsOneWidget);
        expect(find.textContaining(localeCase.pending), findsOneWidget);
        expect(find.textContaining(rawDecision), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('rejected claim resubmission uses a fresh cycle and exact version', (
    tester,
  ) async {
    var status = 'rejected';
    http.Request? resubmit;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _collectionPath) {
        return _json(_collection(
          canRead: true,
          canCreateDraft: false,
          canReviseDraft: false,
          canWithdrawDraft: false,
          claims: [_claimMetadata(status: status, version: 8)],
        ), 200);
      }
      if (request.method == 'GET' && request.url.path == _detailPath) {
        return _json(_claimDetail(
          status: status,
          version: status == 'rejected' ? 8 : 9,
          capabilities: {
            'can_read': true,
            'can_submit': false,
            'can_review': false,
            'can_resubmit': status == 'rejected',
            'can_correct': false,
          },
        ), 200);
      }
      resubmit = request;
      expect(request.url.path, '$_detailPath/resubmit');
      status = 'submitted';
      return _json({'claim': {'id': _claimId, 'status': status, 'version': 9, 'revision': 1}}, 200);
    });

    await _openClaims(tester, client);
    await tester.tap(find.byKey(ValueKey('expense-claim-row-$_claimId')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('expense-claim-resubmit')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('expense-claim-resubmit')));
    await tester.pumpAndSettle();
    expect(resubmit!.method, 'POST');
    expect(resubmit!.headers['if-match'], '8');
    expect(resubmit!.headers['x-operation-id'], matches(RegExp(r'^[a-f0-9-]{36}$')));
    expect(jsonDecode(resubmit!.body), isEmpty);
    expect(find.byKey(const ValueKey('expense-claim-resubmit')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('approved claim correction posts complete revision as draft', (
    tester,
  ) async {
    var status = 'approved';
    var revision = 1;
    http.Request? correction;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _collectionPath) {
        return _json(_collection(
          canRead: true,
          canCreateDraft: false,
          canReviseDraft: false,
          canWithdrawDraft: false,
          claims: [_claimMetadata(status: status, version: revision + 4, revision: revision)],
        ), 200);
      }
      if (request.method == 'GET' && request.url.path == _detailPath) {
        return _json(_claimDetail(
          status: status,
          version: revision + 4,
          currentRevision: revision,
          capabilities: {
            'can_read': true,
            'can_submit': false,
            'can_review': false,
            'can_resubmit': false,
            'can_correct': status == 'approved',
          },
        ), 200);
      }
      correction = request;
      expect(request.url.path, '$_detailPath/corrections');
      status = 'draft';
      revision = 2;
      return _json({'claim': {'id': _claimId, 'status': status, 'version': 6, 'revision': revision}}, 200);
    });

    await _openClaims(tester, client);
    await tester.tap(find.byKey(ValueKey('expense-claim-row-$_claimId')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('expense-claim-correct')));
    await tester.pumpAndSettle();
    await _fillRequiredDraft(tester, amount: '18.75', purpose: 'Synthetic corrected purpose');
    await tester.ensureVisible(find.byKey(const ValueKey('expense-claim-save-draft')));
    await tester.tap(find.byKey(const ValueKey('expense-claim-save-draft')));
    await tester.pumpAndSettle();

    expect(correction, isNotNull);
    expect(correction!.headers['if-match'], '5');
    expect(correction!.headers['x-operation-id'], matches(RegExp(r'^[a-f0-9-]{36}$')));
    final correctionBody = Map<String, dynamic>.from(jsonDecode(correction!.body) as Map);
    expect(correctionBody.keys.toSet(), {
      'incurred_on',
      'amount',
      'currency',
      'category_id',
      'purpose',
      'project_reference',
      'cost_center_id',
    });
    expect(correctionBody['incurred_on'], matches(RegExp(r'^\d{4}-\d{2}-\d{2}$')));
    expect(correctionBody['amount'], '18.75');
    expect(correctionBody['currency'], 'QWE');
    expect(correctionBody['category_id'], isNull);
    expect(correctionBody['purpose'], 'Synthetic corrected purpose');
    expect(correctionBody['project_reference'], isNull);
    expect(correctionBody['cost_center_id'], isNull);
    expect(find.text('Draft'), findsOneWidget);
    expect(find.text('Synthetic corrected purpose'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('failed same-claim reload clears previously loaded private detail', (
    tester,
  ) async {
    int? detailFailureStatus;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _collectionPath) {
        return _json(
          _collection(
            canRead: true,
            canCreateDraft: false,
            canReviseDraft: false,
            canWithdrawDraft: false,
            claims: [_claimMetadata()],
          ),
          200,
        );
      }
      if (request.method == 'GET' && request.url.path == _detailPath) {
        final failureStatus = detailFailureStatus;
        if (failureStatus != null) {
          return _json(
            {'error': failureStatus == 403 ? 'forbidden' : 'not_found'},
            failureStatus,
          );
        }
        return _json(_claimDetail(), 200);
      }
      return _json({'error': 'not_found'}, 404);
    });

    await _openClaims(tester, client);
    final row = find.byKey(const ValueKey('expense-claim-row-$_claimId'));
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(find.text('Synthetic original purpose'), findsOneWidget);

    detailFailureStatus = 403;
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(find.text('Synthetic original purpose'), findsNothing);
    expect(find.byKey(const ValueKey('expense-claim-detail')), findsNothing);
    expect(
      find.text(
        'You are not authorized to access this employee’s expense claims.',
      ),
      findsOneWidget,
    );

    detailFailureStatus = 404;
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(find.text('Synthetic original purpose'), findsNothing);
    expect(find.byKey(const ValueKey('expense-claim-detail')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('failed collection refresh clears cached claims and capabilities', (
    tester,
  ) async {
    var collectionReads = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _collectionPath) {
        collectionReads++;
        if (collectionReads > 1) {
          return _json({'error': 'forbidden'}, 403);
        }
        return _json(
          _collection(
            canRead: true,
            canCreateDraft: true,
            canReviseDraft: true,
            canWithdrawDraft: true,
            claims: [_claimMetadata()],
          ),
          200,
        );
      }
      if (request.method == 'GET' && request.url.path == _detailPath) {
        return _json(_claimDetail(), 200);
      }
      return _json({'error': 'not_found'}, 404);
    });

    await _openClaims(tester, client);
    final row = find.byKey(const ValueKey('expense-claim-row-$_claimId'));
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(find.text('Synthetic original purpose'), findsOneWidget);
    expect(find.byKey(const ValueKey('expense-claim-create-draft')),
        findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('expense-claim-refresh')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('expense-claim-row-$_claimId')), findsNothing);
    expect(find.text('Synthetic original purpose'), findsNothing);
    expect(find.byKey(const ValueKey('expense-claim-detail')), findsNothing);
    expect(find.byKey(const ValueKey('expense-claim-create-draft')),
        findsNothing);
    expect(collectionReads, 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'submit-only actor creates draft, retries ambiguous response identically, then loads own detail',
    (tester) async {
      final postBodies = <Map<String, dynamic>>[];
      final operationIds = <String>[];
      final unexpectedRequests = <String>[];
      var createCommitted = false;
      var withdrawn = false;
      var detailReads = 0;
      final client = MockClient((request) async {
        if (request.method == 'GET' && request.url.path == _collectionPath) {
          return _json(
            _collection(
              canRead: false,
              canCreateDraft: true,
              canReviseDraft: false,
              canWithdrawDraft: false,
            ),
            200,
          );
        }
        if (request.method == 'GET' && request.url.path == _detailPath) {
          detailReads++;
          return _json(
            _claimDetail(
              status: withdrawn ? 'withdrawn' : 'draft',
            capabilities: {
              'can_read': false,
              'can_submit': true,
              'can_review': false,
              'can_resubmit': false,
              'can_correct': false,
            },
              history: withdrawn
                  ? [
                      {
                        'version': 2,
                        'event': 'withdrawn',
                        'actor_id': 'expense-claims-actor',
                        'created_at': '2026-12-04T12:01:00Z',
                      },
                    ]
                  : null,
            ),
            200,
          );
        }
        if (request.method == 'POST' && request.url.path == _collectionPath) {
          expect(request.headers['if-match'], '7');
          expect(request.headers['content-type'], 'application/json');
          postBodies.add(
            Map<String, dynamic>.from(jsonDecode(request.body) as Map),
          );
          operationIds.add(request.headers['x-operation-id']!);
          if (!createCommitted) {
            createCommitted = true;
            throw http.ClientException('Synthetic response lost after commit');
          }
          return _json({
            'claim': {
              'id': _claimId,
              'status': 'draft',
              'version': 1,
              'revision': 1,
            },
          }, 201);
        }
        if (request.method == 'POST' && request.url.path == '$_detailPath/withdraw') {
          expect(request.body, isEmpty);
          expect(request.headers['if-match'], '1');
          expect(request.headers['x-operation-id'], isNotEmpty);
          withdrawn = true;
          return _json({
            'claim': {
              'id': _claimId,
              'status': 'withdrawn',
              'version': 2,
              'revision': 1,
            },
          }, 200);
        }
        unexpectedRequests.add('${request.method} ${request.url.path}');
        return _json({'error': 'not_found'}, 404);
      });

      await _openClaims(
        tester,
        client,
        employee: _employee(canManage: false, canReadSensitive: true),
      );

      expect(find.text('You cannot read the list; you can create a new draft.'),
          findsOneWidget);
      expect(find.byKey(const ValueKey('expense-claim-create-draft')),
          findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('expense-claim-create-draft')));
      await tester.pumpAndSettle();
      await _fillRequiredDraft(tester);
      await tester.ensureVisible(
        find.byKey(const ValueKey('expense-claim-save-draft')),
      );
      await tester.tap(find.byKey(const ValueKey('expense-claim-save-draft')));
      await tester.pumpAndSettle();

      expect(
        find.text('Could not save the draft. You can retry with the same values.'),
        findsOneWidget,
      );
      expect(
        tester.widget<TextField>(
          find.byKey(const ValueKey('expense-claim-purpose')),
        ).controller!.text,
        'Synthetic expense purpose',
      );
      await tester.tap(find.byKey(const ValueKey('expense-claim-save-draft')));
      await tester.pumpAndSettle();

      expect(postBodies, hasLength(2));
      expect(postBodies[0], postBodies[1]);
      expect(operationIds, hasLength(2));
      expect(operationIds[0], operationIds[1]);
      expect(operationIds.first, matches(RegExp(r'^[a-f0-9-]{36}$')));
      expect(postBodies.last['category_id'], isNull);
      expect(postBodies.last.containsKey('receipt_ids'), isFalse);
      expect(
        postBodies.last.keys.toSet(),
        {
          'incurred_on',
          'amount',
          'currency',
          'category_id',
          'purpose',
          'project_reference',
          'cost_center_id',
        },
      );
      expect(postBodies.last['currency'], 'QWE');
      expect(postBodies.last['purpose'], 'Synthetic expense purpose');
      expect(postBodies.last['incurred_on'], matches(RegExp(r'^\d{4}-\d{2}-\d{2}$')));
      expect(detailReads, 1);
      expect(find.text('Synthetic expense purpose'), findsOneWidget);
      expect(find.byKey(const ValueKey('expense-claim-revise-draft')),
          findsOneWidget);
      expect(find.byKey(const ValueKey('expense-claim-withdraw-draft')),
          findsOneWidget);
      expect(find.text('Submit for review'), findsNothing);
      expect(find.text('Approve'), findsNothing);
      expect(find.text('Record payment'), findsNothing);
      expect(find.text('Export claims'), findsNothing);

      final withdrawButton = find.byKey(
        const ValueKey('expense-claim-withdraw-draft'),
      );
      await tester.ensureVisible(withdrawButton);
      await tester.tap(withdrawButton);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('expense-claim-confirm-withdraw')));
      await tester.pumpAndSettle();
      expect(find.text('Draft withdrawn'), findsOneWidget);
      expect(find.byKey(const ValueKey('expense-claim-withdraw-draft')),
          findsNothing);
      expect(unexpectedRequests, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    '409 revision reloads version but preserves form and rotates operation for retry',
    (tester) async {
      var currentVersion = 1;
      var currentRevision = 1;
      var detailReads = 0;
      var revisionAttempts = 0;
      final bodies = <Map<String, dynamic>>[];
      final versions = <String?>[];
      final operationIds = <String?>[];
      final client = MockClient((request) async {
        if (request.method == 'GET' && request.url.path == _collectionPath) {
          return _json(
            _collection(
              canRead: true,
              canCreateDraft: true,
              canReviseDraft: true,
              canWithdrawDraft: true,
              claims: [
                _claimMetadata(
                  version: currentVersion,
                  revision: currentRevision,
                ),
              ],
            ),
            200,
          );
        }
        if (request.method == 'GET' && request.url.path == _detailPath) {
          detailReads++;
          final version = currentVersion;
          final revision = currentRevision;
          final purpose = revision == 1
              ? 'Synthetic original purpose'
              : revision == 2
              ? 'Synthetic concurrent purpose'
              : 'Synthetic revised purpose';
          return _json(
            _claimDetail(
              version: version,
              currentRevision: revision,
              revisions: [
                {
                  'revision': revision,
                  'incurred_on': '2026-12-01',
                  'amount': '14.25',
                  'currency': 'QWE',
                  'category_id': null,
                  'project_reference': null,
                  'cost_center_id': null,
                  'purpose': purpose,
                  'created_by': 'expense-claims-actor',
                  'created_at': '2026-12-04T12:00:00Z',
                },
              ],
              history: [
                {
                  'version': version,
                  'event': revision == 1 ? 'draft_created' : 'draft_revised',
                  'actor_id': 'expense-claims-actor',
                  'created_at': '2026-12-04T12:00:00Z',
                },
              ],
            ),
            200,
          );
        }
        if (request.method == 'POST' && request.url.path == '$_detailPath/revisions') {
          revisionAttempts++;
          versions.add(request.headers['if-match']);
          operationIds.add(request.headers['x-operation-id']);
          bodies.add(Map<String, dynamic>.from(jsonDecode(request.body) as Map));
          if (revisionAttempts == 1) {
            currentVersion = 2;
            currentRevision = 2;
            return _json({'error': 'expense_claim_conflict'}, 409);
          }
          currentVersion = 3;
          currentRevision = 3;
          return _json({
            'claim': {
              'id': _claimId,
              'status': 'draft',
              'version': currentVersion,
              'revision': currentRevision,
            },
          }, 200);
        }
        return _json({'error': 'not_found'}, 404);
      });

      await _openClaims(tester, client);
      await tester.tap(find.byKey(const ValueKey('expense-claim-row-$_claimId')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('expense-claim-revise-draft')));
      await tester.pumpAndSettle();
      final purposeField = find.byKey(
        const ValueKey('expense-claim-purpose'),
      );
      await tester.ensureVisible(purposeField);
      await tester.enterText(
        purposeField,
        'Synthetic revised purpose',
      );
      await tester.tap(find.byKey(const ValueKey('expense-claim-save-draft')));
      await tester.pumpAndSettle();

      expect(
        tester.widget<TextField>(
          find.byKey(const ValueKey('expense-claim-purpose')),
        ).controller!.text,
        'Synthetic revised purpose',
      );
      expect(
        find.text('The version changed. Your inputs are preserved; reload the record before continuing.'),
        findsOneWidget,
      );
      expect(detailReads, 2);
      expect(versions.first, '1');
      await tester.tap(find.byKey(const ValueKey('expense-claim-save-draft')));
      await tester.pumpAndSettle();

      expect(revisionAttempts, 2);
      expect(versions, ['1', '2']);
      expect(bodies[0], bodies[1]);
      expect(operationIds[0], isNot(operationIds[1]));
      expect(operationIds[0], matches(RegExp(r'^[a-f0-9-]{36}$')));
      expect(operationIds[1], matches(RegExp(r'^[a-f0-9-]{36}$')));
      expect(detailReads, 3);
      expect(find.text('Synthetic revised purpose'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('claim capability denial is localized and sends no mutation', (
    tester,
  ) async {
    final requests = <String>[];
    final client = MockClient((request) async {
      requests.add('${request.method} ${request.url.path}');
      return _json({'error': 'forbidden'}, 403);
    });

    await _openClaims(tester, client, locale: const Locale('fr'));

    expect(
      find.text('Vous n’êtes pas autorisé à consulter les notes de frais.'),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('expense-claim-create-draft')),
        findsNothing);
    expect(requests, ['GET $_collectionPath']);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'inactive saved cost center requires explicit active replacement or unassign in AR EN FR',
    (tester) async {
      const savedInactiveId = '93000000-0000-4000-a000-000000000099';
      const activeCostCenterId = '93000000-0000-4000-a000-000000000098';
      final cases = [
        (
          locale: const Locale('ar'),
          unavailable: 'مركز التكلفة المحفوظ غير متاح',
          choosePrompt: 'اختر مركزاً نشطاً أو اختر غير محدد صراحةً للمتابعة.',
          chooseError: 'اختر مركز تكلفة نشطاً أو اختر غير محدد صراحةً.',
          activeName: 'مركز نشط',
          unassigned: 'غير محدد',
        ),
        (
          locale: const Locale('en'),
          unavailable: 'Saved cost center unavailable',
          choosePrompt: 'Choose an active center or explicitly choose Unassigned to continue.',
          chooseError: 'Choose an active cost center or explicitly choose Unassigned.',
          activeName: 'Active cost center',
          unassigned: 'Unassigned',
        ),
        (
          locale: const Locale('fr'),
          unavailable: 'Centre de coûts enregistré indisponible',
          choosePrompt: 'Choisissez un centre actif ou sélectionnez explicitement Non attribué pour continuer.',
          chooseError: 'Choisissez un centre de coûts actif ou sélectionnez explicitement Non attribué.',
          activeName: 'Centre de coûts actif',
          unassigned: 'Non attribué',
        ),
      ];

      for (final testCase in cases) {
        var currentVersion = 1;
        var currentRevision = 1;
        var currentPurpose = 'Synthetic original purpose';
        String? currentCostCenter = savedInactiveId;
        final revisionBodies = <Map<String, dynamic>>[];
        final client = MockClient((request) async {
          if (request.method == 'GET' && request.url.path == _collectionPath) {
            return _json(
              _collection(
                canRead: true,
                canCreateDraft: false,
                canReviseDraft: true,
                canWithdrawDraft: true,
                claims: [
                  _claimMetadata(
                    version: currentVersion,
                    revision: currentRevision,
                  ),
                ],
              ),
              200,
            );
          }
          if (request.method == 'GET' && request.url.path == _detailPath) {
            return _json(
              _claimDetail(
                version: currentVersion,
                currentRevision: currentRevision,
                capabilities: const {
                  'can_read': true,
                  'can_submit': false,
                  'can_review': false,
                  'can_resubmit': false,
                  'can_correct': false,
                },
                revisions: [
                  {
                    'revision': currentRevision,
                    'incurred_on': '2026-12-01',
                    'amount': '14.25',
                    'currency': 'QWE',
                    'category_id': null,
                    'project_reference': null,
                    'cost_center_id': currentCostCenter,
                    'purpose': currentPurpose,
                    'created_by': 'expense-claims-actor',
                    'created_at': '2026-12-04T12:00:00Z',
                  },
                ],
              ),
              200,
            );
          }
          if (request.method == 'POST' &&
              request.url.path == '$_detailPath/revisions') {
            final body = Map<String, dynamic>.from(
              jsonDecode(request.body) as Map,
            );
            revisionBodies.add(body);
            currentCostCenter = body['cost_center_id'] as String?;
            currentPurpose = body['purpose'] as String;
            currentVersion++;
            currentRevision++;
            return _json({
              'claim': {
                'id': _claimId,
                'status': 'draft',
                'version': currentVersion,
                'revision': currentRevision,
              },
            }, 200);
          }
          return _json({'error': 'not_found'}, 404);
        });
        final activeCostCenter = OrganizationUnit(
          id: activeCostCenterId,
          kind: 'cost_center',
          code: 'CC-ACTIVE',
          names: {
            'ar': 'مركز نشط',
            'en': 'Active cost center',
            'fr': 'Centre de coûts actif',
          },
          version: 1,
          depth: 0,
        );

        await _openClaims(
          tester,
          client,
          locale: testCase.locale,
          organizationUnits: [activeCostCenter],
        );
        await tester.tap(find.byKey(ValueKey('expense-claim-row-$_claimId')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('expense-claim-revise-draft')));
        await tester.pumpAndSettle();

        expect(find.text(testCase.unavailable), findsOneWidget);
        expect(find.text(testCase.choosePrompt), findsOneWidget);
        expect(find.text(savedInactiveId), findsNothing);
        final purposeField = find.byKey(
          const ValueKey('expense-claim-purpose'),
        );
        await tester.ensureVisible(purposeField);
        await tester.enterText(purposeField, 'Synthetic unrelated edit');
        final save = find.byKey(const ValueKey('expense-claim-save-draft'));
        await tester.ensureVisible(save);
        await tester.tap(save);
        await tester.pumpAndSettle();
        expect(find.text(testCase.chooseError), findsOneWidget);
        expect(revisionBodies, isEmpty);

        final costCenter = find.byKey(
          const ValueKey('expense-claim-cost-center'),
        );
        await tester.ensureVisible(costCenter);
        await tester.tap(costCenter);
        await tester.pumpAndSettle();
        await tester.tap(find.text(testCase.activeName).last);
        await tester.pumpAndSettle();
        expect(find.text(testCase.choosePrompt), findsNothing);
        await tester.ensureVisible(save);
        await tester.tap(save);
        await tester.pumpAndSettle();
        expect(revisionBodies, hasLength(1));
        expect(revisionBodies.single['cost_center_id'], activeCostCenterId);

        await tester.tap(find.byKey(const ValueKey('expense-claim-revise-draft')));
        await tester.pumpAndSettle();
        await tester.ensureVisible(costCenter);
        await tester.tap(costCenter);
        await tester.pumpAndSettle();
        await tester.tap(find.text(testCase.unassigned).last);
        await tester.pumpAndSettle();
        final revisedPurposeField = find.byKey(
          const ValueKey('expense-claim-purpose'),
        );
        await tester.ensureVisible(revisedPurposeField);
        await tester.enterText(revisedPurposeField, 'Synthetic explicit unassign');
        await tester.ensureVisible(save);
        await tester.tap(save);
        await tester.pumpAndSettle();
        expect(revisionBodies, hasLength(2));
        expect(revisionBodies.last['cost_center_id'], isNull);
        expect(tester.takeException(), isNull);
      }
    },
  );
}
