import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/application/providers.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/l10n/generated/app_localizations.dart';
import 'package:hrpro_desktop/presentation/travel_approval_policy_page.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

final class _TravelPolicySession extends SessionController {
  @override
  String? build() => 'travel-policy-session';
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

Widget _app(http.Client client, Widget home, {String locale = 'en'}) =>
    ProviderScope(
      overrides: [
        sessionProvider.overrideWith(_TravelPolicySession.new),
        hostProvider.overrideWithValue(
          HostClient(
            Uri.parse('https://server200:8788'),
            client,
            allowLoopbackHttp: false,
          ),
        ),
      ],
      child: MaterialApp(
        locale: Locale(locale),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: home,
      ),
    );

Map<String, Object?> _branchDirectory({
  bool company = false,
  bool branch = false,
}) => {
  'branches': [
    {
      'id': 'branch-a',
      'code': 'NORTH',
      'name_ar': 'الشمال',
      'name_en': 'North',
      'name_fr': 'Nord',
    },
  ],
  'capabilities': {
    'can_manage_company': company,
    'can_manage_branch': branch,
  },
};

void main() {
  testWidgets('dashboard entry requires travel manage scope and localizes', (
    tester,
  ) async {
    final requests = <String>[];
    final client = MockClient((request) async {
      requests.add(request.url.path);
      return _json(_branchDirectory());
    });
    addTearDown(client.close);
    await tester.pumpWidget(
      _app(
        client,
        const Scaffold(
          body: TravelApprovalPolicyEntry(
            company: _company,
            metricWidth: 420,
          ),
        ),
        locale: 'fr',
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Politique d’approbation des voyages'), findsNothing);
    expect(requests, ['/v1/companies/company-a/travel/branches']);
    expect(requests, isNot(contains('/members')));
  });

  testWidgets('branch directory retry clears prior error and restores scope selection', (
    tester,
  ) async {
    var attempts = 0;
    final client = MockClient((request) async {
      expect(request.url.path, '/v1/companies/company-a/travel/branches');
      attempts++;
      if (attempts == 1) return _json({'error': 'temporarily_unavailable'}, 503);
      return _json(_branchDirectory(company: true));
    });
    addTearDown(client.close);

    await tester.pumpWidget(
      _app(client, const TravelApprovalPolicyPage(company: _company)),
    );
    await tester.pumpAndSettle();

    expect(
      find.text('The travel policy could not be loaded or saved.'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('travel-policy-retry')));
    await tester.pumpAndSettle();

    expect(attempts, 2);
    expect(
      find.text('The travel policy could not be loaded or saved.'),
      findsNothing,
    );
    expect(find.byKey(const ValueKey('travel-policy-scope')), findsOneWidget);
  });

  testWidgets('branch travel manager can open the localized policy page', (
    tester,
  ) async {
    final client = MockClient((request) async {
      expect(request.url.path, '/v1/companies/company-a/travel/branches');
      return _json(_branchDirectory(branch: true));
    });
    addTearDown(client.close);
    await tester.pumpWidget(
      _app(
        client,
        const Scaffold(
          body: TravelApprovalPolicyEntry(
            company: _company,
            metricWidth: 420,
          ),
        ),
        locale: 'fr',
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Politique d’approbation des voyages'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('dashboard-travel-approval-policy-entry')));
    await tester.pumpAndSettle();
    expect(find.text('Succursale précise'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('exact company scope creates ordered chain with operation ID', (
    tester,
  ) async {
    final requests = <http.Request>[];
    final client = MockClient((request) async {
      requests.add(request);
      if (request.url.path.endsWith('/travel/branches')) {
        return _json(_branchDirectory(company: true, branch: true));
      }
      if (request.url.path.endsWith('/travel/approval-policies')) {
        expect(request.url.queryParameters, isEmpty);
        if (request.method == 'POST') {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          expect(body.keys.toSet(), {'branch_id', 'reviewer_user_ids'});
          expect(body['branch_id'], isNull);
          expect(body['reviewer_user_ids'], ['reviewer-two', 'reviewer-one']);
          expect(request.headers['if-match'], isNull);
          expect(
            request.headers['x-operation-id'],
            matches(RegExp(r'^[0-9a-f-]{36}$')),
          );
          return _json({
            'policy': {
              'id': 'policy-a',
              'branch_id': null,
              'reviewer_user_ids': body['reviewer_user_ids'],
              'version': 1,
              'created_at': '2026-01-01T00:00:00Z',
              'updated_at': '2026-01-01T00:00:00Z',
            },
          }, 201);
        }
        return _json({'policies': [], 'capabilities': {'can_manage': true}});
      }
      if (request.url.path.endsWith('/travel/reviewers')) {
        expect(request.url.queryParameters, isEmpty);
        return _json({
          'reviewers': [
            {'user_id': 'reviewer-one', 'username': 'Reviewer One'},
            {'user_id': 'reviewer-two', 'username': 'Reviewer Two'},
          ],
          'capabilities': {'can_manage': true},
        });
      }
      fail('Unexpected route ${request.url}');
    });
    addTearDown(client.close);
    await tester.pumpWidget(
      _app(client, const TravelApprovalPolicyPage(company: _company)),
    );
    await tester.pumpAndSettle();

    expect(find.text('Choose company scope or one exact branch. Policies never fall back across scopes.'), findsOneWidget);
    final scope = find.byKey(const ValueKey('travel-policy-scope'));
    await tester.tap(scope);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Company').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('travel-policy-reviewer-choice')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reviewer One').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('travel-policy-add-reviewer')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('travel-policy-reviewer-choice')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reviewer Two').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('travel-policy-add-reviewer')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('travel-policy-reviewer-up-reviewer-two')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('travel-policy-save')));
    await tester.pumpAndSettle();

    expect(
      requests.where((request) => request.method == 'POST'),
      hasLength(1),
    );
    expect(requests.any((request) => request.url.path.contains('/travel/requests')), isFalse);
    expect(requests.any((request) => request.url.path.endsWith('/members')), isFalse);
    expect(
      find.text(
        'At least two distinct reviewers are required. Only the next reviewer may decide a request; configuring this chain does not approve travel.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('branch policy and reviewers use only the selected branch ID', (
    tester,
  ) async {
    final queries = <(String, Map<String, String>)>[];
    final client = MockClient((request) async {
      if (request.url.path.endsWith('/travel/branches')) {
        return _json(_branchDirectory(branch: true));
      }
      if (request.url.path.endsWith('/travel/approval-policies')) {
        queries.add(('policy', request.url.queryParameters));
        return _json({'policies': [], 'capabilities': {'can_manage': true}});
      }
      if (request.url.path.endsWith('/travel/reviewers')) {
        queries.add(('reviewers', request.url.queryParameters));
        return _json({'reviewers': [], 'capabilities': {'can_manage': true}});
      }
      fail('Unexpected route ${request.url}');
    });
    addTearDown(client.close);
    await tester.pumpWidget(
      _app(client, const TravelApprovalPolicyPage(company: _company)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('travel-policy-scope')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Exact branch').last);
    await tester.pumpAndSettle();
    expect(queries, isEmpty);
    await tester.tap(find.byKey(const ValueKey('travel-policy-branch')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('North').last);
    await tester.pumpAndSettle();
    expect(queries.map((query) => query.$1).toSet(), {'policy', 'reviewers'});
    for (final query in queries) {
      expect(query.$2, {'branch_id': 'branch-a'});
    }
    expect(find.byKey(const ValueKey('travel-policy-save')), findsOneWidget);
    expect(
      tester.widget<FilledButton>(
        find.byKey(const ValueKey('travel-policy-save')),
      ).onPressed,
      isNull,
    );
  });

  testWidgets('policy edits send current version and exact ordered IDs', (
    tester,
  ) async {
    final requests = <http.Request>[];
    final client = MockClient((request) async {
      requests.add(request);
      if (request.url.path.endsWith('/travel/branches')) {
        return _json(_branchDirectory(company: true));
      }
      if (request.url.path.endsWith('/travel/approval-policies')) {
        return _json({
          'policies': [
            {
              'id': 'policy-a',
              'branch_id': null,
              'reviewer_user_ids': ['reviewer-one', 'reviewer-two'],
              'version': 4,
              'created_at': '2026-01-01T00:00:00Z',
              'updated_at': '2026-01-01T00:00:00Z',
            },
          ],
          'capabilities': {'can_manage': true},
        });
      }
      if (request.url.path.endsWith('/travel/reviewers')) {
        return _json({
          'reviewers': [
            {'user_id': 'reviewer-one', 'username': 'Reviewer One'},
            {'user_id': 'reviewer-two', 'username': 'Reviewer Two'},
          ],
          'capabilities': {'can_manage': true},
        });
      }
      if (request.method == 'PATCH') {
        expect(
          request.url.path,
          '/v1/companies/company-a/travel/approval-policies/policy-a',
        );
        expect(request.headers['if-match'], '4');
        expect(
          request.headers['x-operation-id'],
          matches(RegExp(r'^[0-9a-f-]{36}$')),
        );
        expect(jsonDecode(request.body), {
          'branch_id': null,
          'reviewer_user_ids': ['reviewer-two', 'reviewer-one'],
        });
        return _json({
          'policy': {
            'id': 'policy-a',
            'branch_id': null,
            'reviewer_user_ids': ['reviewer-two', 'reviewer-one'],
            'version': 5,
            'created_at': '2026-01-01T00:00:00Z',
            'updated_at': '2026-01-02T00:00:00Z',
          },
        });
      }
      fail('Unexpected route ${request.url}');
    });
    addTearDown(client.close);
    await tester.pumpWidget(
      _app(client, const TravelApprovalPolicyPage(company: _company)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('travel-policy-scope')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Company').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('travel-policy-reviewer-up-reviewer-two')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('travel-policy-save')));
    await tester.pumpAndSettle();
    expect(requests.where((request) => request.method == 'PATCH'), hasLength(1));
  });

  testWidgets('scope and no-policy labels are available in Arabic', (
    tester,
  ) async {
    final client = MockClient((request) async {
      if (request.url.path.endsWith('/travel/branches')) {
        return _json(_branchDirectory(company: true));
      }
      if (request.url.path.endsWith('/travel/approval-policies')) {
        return _json({'policies': [], 'capabilities': {'can_manage': true}});
      }
      if (request.url.path.endsWith('/travel/reviewers')) {
        return _json({'reviewers': [], 'capabilities': {'can_manage': true}});
      }
      fail('Unexpected route ${request.url}');
    });
    addTearDown(client.close);
    await tester.pumpWidget(
      _app(
        client,
        const TravelApprovalPolicyPage(company: _company),
        locale: 'ar',
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('سياسة موافقات السفر'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('travel-policy-scope')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('الشركة').last);
    await tester.pumpAndSettle();
    expect(find.text('لا توجد سياسة لهذا النطاق الدقيق.'), findsOneWidget);
    expect(find.text('يلزم مراجعان مختلفان على الأقل.'), findsNothing);
    expect(find.byKey(const ValueKey('travel-policy-save')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('policy heading is localized in French', (tester) async {
    final client = MockClient((request) async {
      if (request.url.path.endsWith('/travel/branches')) {
        return _json(_branchDirectory());
      }
      fail('Unexpected route ${request.url}');
    });
    addTearDown(client.close);
    await tester.pumpWidget(
      _app(
        client,
        const TravelApprovalPolicyPage(company: _company),
        locale: 'fr',
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Politique d’approbation des voyages'), findsOneWidget);
    expect(
      find.text('Choisissez l’entreprise ou une succursale précise. Aucune politique ne bascule vers un autre périmètre.'),
      findsOneWidget,
    );
  });
}
