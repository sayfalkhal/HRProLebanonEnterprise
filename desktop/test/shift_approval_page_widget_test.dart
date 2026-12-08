import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/application/providers.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/data/shift_approval_client.dart';
import 'package:hrpro_desktop/l10n/generated/app_localizations.dart';
import 'package:hrpro_desktop/presentation/shift_approval_page.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

final class _ShiftApprovalSession extends SessionController {
  @override
  String? build() => 'shift-approval-session';
}

const _company = Company(
  'company-a',
  'Company A',
  {'ar': 'شركة أ', 'en': 'Company A', 'fr': 'Société A'},
);
const _requestId = 'shift-request-a';

http.Response _json(Object value, [int status = 200]) => http.Response.bytes(
  utf8.encode(jsonEncode(value)),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

Widget _app(HostClient host, {Locale locale = const Locale('en')}) => ProviderScope(
  overrides: [
    sessionProvider.overrideWith(_ShiftApprovalSession.new),
    hostProvider.overrideWithValue(host),
  ],
  child: MaterialApp(
    locale: locale,
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    home: const ShiftApprovalPage(company: _company),
  ),
);

void main() {
  testWidgets('configures an exact-scope ordered schedule policy', (tester) async {
    final requests = <http.Request>[];
    var saved = false;
    final client = MockClient((request) async {
      requests.add(request);
      if (request.url.path.endsWith('/branches')) return _json({'branches': [], 'can_manage': true});
      if (request.url.path.endsWith('/eligible-reviewers')) {
        return _json({'reviewers': [
          {'user_id': 'reviewer-a', 'display_name': 'Reviewer A'},
          {'user_id': 'reviewer-b', 'display_name': 'Reviewer B'},
        ]});
      }
      if (request.method == 'POST' && request.url.path.endsWith('/shift-approval-policies')) {
        saved = true;
        return _json({'policy': {
          'id': 'policy-a', 'branch_id': null, 'version': 1, 'active': true,
          'stages': [{'step': 1, 'reviewer_user_id': 'reviewer-a'}],
        }}, 201);
      }
      return _json({'policies': saved ? [
        {
          'id': 'policy-a', 'branch_id': null, 'version': 1, 'active': true,
          'stages': [{'step': 1, 'reviewer_user_id': 'reviewer-a'}],
        },
      ] : []});
    });
    final host = HostClient(Uri.parse('https://api.example'), client, allowLoopbackHttp: false);
    addTearDown(client.close);
    await tester.pumpWidget(_app(host));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('shift-approval-reviewer-choice')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reviewer A').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('shift-approval-add-reviewer')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('shift-approval-reviewer-choice')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reviewer B').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('shift-approval-add-reviewer')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('shift-approval-stage-up-2')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('shift-approval-policy-save')));
    await tester.pumpAndSettle();

    final create = requests.singleWhere((request) => request.method == 'POST');
    expect(create.url.path, '/v1/companies/company-a/shift-approval-policies');
    expect(create.headers['x-operation-id'], isNotEmpty);
    expect(jsonDecode(create.body), {
      'branch_id': null,
      'stages': [
        {'reviewer_user_id': 'reviewer-b'},
        {'reviewer_user_id': 'reviewer-a'},
      ],
    });
    expect(find.text('Policy policy-a · version 1'), findsOneWidget);
  });

  testWidgets('requires reason before rejecting an assigned review step', (tester) async {
    final requests = <http.Request>[];
    final client = MockClient((request) async {
      requests.add(request);
      if (request.url.path.endsWith('/branches')) return _json({'branches': [], 'can_manage': true});
      if (request.url.path.endsWith('/shift-approval-policies/eligible-reviewers')) return _json({'reviewers': []});
      if (request.url.path.endsWith('/shift-approval-policies')) return _json({'policies': []});
      if (request.url.path.endsWith('/review-queue')) {
        return _json({'requests': [
          {
            'id': _requestId,
            'kind': 'self_change',
            'effective_on': '2026-12-15',
            'status': 'review',
            'version': 3,
            'requester_employee_no': 'E-10',
            'branch_ids': ['branch-a'],
            'approval_step': 1,
            'approval_steps': 2,
            'policy_versions': [{'branch_id': 'branch-a', 'version': 5}],
            'change': {'override_kind': 'rest', 'reason': 'Requested adjustment'},
          },
        ]});
      }
      return _json({'request': {'id': _requestId, 'status': 'rejected', 'version': 4}});
    });
    final host = HostClient(Uri.parse('https://api.example'), client, allowLoopbackHttp: false);
    addTearDown(client.close);
    await tester.pumpWidget(_app(host));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Review queue'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('shift-review-reject-$_requestId')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('shift-review-rejection-submit')));
    await tester.pumpAndSettle();

    expect(find.text('A rejection reason is required.'), findsOneWidget);
    expect(requests.where((request) => request.url.path.endsWith('/approval-decision')), isEmpty);
    await tester.enterText(
      find.byKey(const ValueKey('shift-review-rejection-reason')),
      'Insufficient coverage',
    );
    await tester.tap(find.byKey(const ValueKey('shift-review-rejection-submit')));
    await tester.pumpAndSettle();

    final decision = requests.singleWhere((request) => request.url.path.endsWith('/approval-decision'));
    expect(decision.headers['if-match'], '3');
    expect(decision.headers['x-operation-id'], isNotEmpty);
    expect(jsonDecode(decision.body), {
      'decision': 'rejected',
      'reason': 'Insufficient coverage',
    });
  });

  testWidgets('review queue shows exact company and branch policy snapshots in AR/EN/FR', (tester) async {
    for (final (locale, queueTab, companyScope, branchScope, policyLabel, orderPhrase, branchStepLabel, maskedIdentity) in [
      (const Locale('ar'), 'طلبات المراجعة', 'نطاق الشركة', 'نطاق الفرع', 'نطاقات السياسات بترتيب الفروع', 'ترتيب الفروع ثم ترتيب الخطوات داخل كل فرع', 'الخطوة ضمن سلسلة الفرع', 'مخفي حسب صلاحيات النطاق'),
      (const Locale('en'), 'Review queue', 'Company scope', 'Branch scope', 'Policy scopes in branch order', 'branch order, then step order within each branch', 'Branch-chain step', 'Hidden by scope permissions'),
      (const Locale('fr'), 'File de révision', 'Périmètre société', 'Périmètre succursale', 'Périmètres des politiques dans l’ordre des succursales', 'l’ordre des succursales puis celui des étapes', 'Étape de la chaîne de la succursale', 'Masqué selon les autorisations du périmètre'),
    ]) {
      final client = MockClient((request) async {
        if (request.url.path.endsWith('/branches')) {
          return _json({'branches': [], 'can_manage': true});
        }
        if (request.url.path.endsWith('/eligible-reviewers')) {
          return _json({'reviewers': []});
        }
        if (request.url.path.endsWith('/shift-approval-policies')) {
          return _json({'policies': []});
        }
        if (request.url.path.endsWith('/review-queue')) {
          return _json({'requests': [
            {
              'id': _requestId,
              'kind': 'swap',
              'effective_on': '2026-12-15',
              'status': 'review',
              'version': 3,
              'requester_employee_no': null,
              'peer_employee_no': null,
              'branch_ids': [null, 'branch-a'],
              'approval_step': 1,
              'approval_steps': 2,
              'policy_versions': [
                {'branch_id': null, 'version': 2},
                {'branch_id': 'branch-a', 'version': 5},
              ],
              'change': null,
            },
            {
              'id': 'company-shift-request',
              'kind': 'self_change',
              'effective_on': '2026-12-16',
              'status': 'review',
              'version': 2,
              'requester_employee_no': 'E-12',
              'peer_employee_no': null,
              'branch_ids': [null],
              'approval_step': 1,
              'approval_steps': 1,
              'policy_versions': [
                {'branch_id': null, 'version': 6},
              ],
              'change': {'override_kind': 'rest', 'reason': 'Synthetic reason'},
            },
          ]});
        }
        return _json({'error': 'unexpected_route'}, 404);
      });
      final host = HostClient(Uri.parse('https://api.example'), client, allowLoopbackHttp: false);
      addTearDown(client.close);
      await tester.pumpWidget(_app(host, locale: locale));
      await tester.pumpAndSettle();
      await tester.tap(find.text(queueTab));
      await tester.pumpAndSettle();

      expect(find.textContaining(policyLabel), findsNWidgets(2));
      expect(find.textContaining('1. $companyScope · v2 → 2. $branchScope branch-a · v5'), findsOneWidget);
      expect(find.textContaining('$companyScope · v6'), findsOneWidget);
      expect(find.textContaining('$branchScope branch-a · v5'), findsOneWidget);
      expect(find.textContaining('branch_ids'), findsNothing);
      expect(find.textContaining(orderPhrase), findsOneWidget);
      expect(find.textContaining('$branchStepLabel 1 / 2'), findsOneWidget);
      expect(find.textContaining('$branchStepLabel 1 / 1'), findsOneWidget);
      expect(find.textContaining(maskedIdentity), findsNWidgets(2));
      expect(find.textContaining('E-12'), findsOneWidget);
      expect(find.textContaining('null'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('does not fall back from exact branch to company policy', (tester) async {
    final requests = <http.Request>[];
    final client = MockClient((request) async {
      requests.add(request);
      if (request.url.path.endsWith('/branches')) {
        return _json({'branches': [
          {
            'id': 'branch-a', 'code': 'A', 'version': 1, 'archived': false,
            'name_ar': 'الفرع أ', 'name_en': 'Branch A', 'name_fr': 'Succursale A',
          },
        ], 'can_manage': true});
      }
      if (request.url.path.endsWith('/eligible-reviewers')) return _json({'reviewers': []});
      if (request.url.path.endsWith('/shift-approval-policies')) {
        return _json({'policies': [
          {
            'id': 'company-policy', 'branch_id': null, 'version': 2, 'active': true,
            'stages': [{'step': 1, 'reviewer_user_id': 'reviewer-company'}],
          },
        ]});
      }
      if (request.url.path.endsWith('/review-queue')) return _json({'requests': []});
      return _json({'reviewers': []});
    });
    final host = HostClient(Uri.parse('https://api.example'), client, allowLoopbackHttp: false);
    addTearDown(client.close);
    await tester.pumpWidget(_app(host));
    await tester.pumpAndSettle();
    expect(find.text('Policy company-policy · version 2'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('shift-approval-policy-scope')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Branch A').last);
    await tester.pumpAndSettle();

    expect(find.text('No policy exists for this scope.'), findsOneWidget);
    expect(find.text('Policy company-policy · version 2'), findsNothing);
    expect(
      requests.where((request) => request.url.path.endsWith('/eligible-reviewers'))
          .map((request) => request.url.queryParameters['branch_id']),
      containsAll(['company', 'branch-a']),
    );
  });
}
