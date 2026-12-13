import 'dart:async';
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

Map<String, Object?> _branchDirectory({required bool canManageBranch}) => {
  'branches': canManageBranch
      ? [
          {
            'id': 'branch-new',
            'code': 'NEW',
            'name_ar': 'الجديد',
            'name_en': 'New scope',
            'name_fr': 'Nouveau périmètre',
          },
        ]
      : [],
  'capabilities': {
    'can_manage_company': false,
    'can_manage_branch': canManageBranch,
  },
};

Widget _app(http.Client client) => ProviderScope(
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
    locale: const Locale('en'),
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    home: const TravelApprovalPolicyPage(company: _company),
  ),
);

Future<void> _startOverlappingRetries(
  WidgetTester tester,
  http.Client client,
) async {
  await tester.pumpWidget(_app(client));
  await tester.pumpAndSettle();
  expect(
    find.text('The travel policy could not be loaded or saved.'),
    findsOneWidget,
  );

  final retry = find.byKey(const ValueKey('travel-policy-retry'));
  await tester.tap(retry);
  await tester.tap(retry);
  await tester.pump();

  expect(
    find.text('The travel policy could not be loaded or saved.'),
    findsNothing,
  );
  expect(find.byType(CircularProgressIndicator), findsOneWidget);
}

Future<void> _completeNewestAndCheckStale(
  WidgetTester tester, {
  required List<Completer<http.Response>> retries,
  required http.Response staleResponse,
}) async {
  retries[1].complete(_json(_branchDirectory(canManageBranch: true)));
  await tester.pumpAndSettle();
  expect(
    find.text('The travel policy could not be loaded or saved.'),
    findsNothing,
  );

  retries[0].complete(staleResponse);
  await tester.pumpAndSettle();
  expect(
    find.text('The travel policy could not be loaded or saved.'),
    findsNothing,
  );
  await tester.tap(find.byKey(const ValueKey('travel-policy-scope')));
  await tester.pumpAndSettle();
  expect(find.text('Exact branch'), findsOneWidget);
  expect(find.text('Company'), findsNothing);
  expect(tester.takeException(), isNull);
}

void main() {
  for (final staleKind in ['success', 'error']) {
    testWidgets(
      'newest authorized branch retry wins over stale $staleKind (NOT RUN)',
      (tester) async {
        final retries = <Completer<http.Response>>[];
        var attempts = 0;
        final client = MockClient((request) async {
          expect(request.url.path, '/v1/companies/company-a/travel/branches');
          attempts++;
          if (attempts == 1) return _json({'error': 'temporarily_unavailable'}, 503);
          final pending = Completer<http.Response>();
          retries.add(pending);
          return pending.future;
        });
        addTearDown(client.close);

        await _startOverlappingRetries(tester, client);
        expect(attempts, 3);
        expect(retries, hasLength(2));

        await _completeNewestAndCheckStale(
          tester,
          retries: retries,
          staleResponse: staleKind == 'success'
              ? _json(_branchDirectory(canManageBranch: false))
              : _json({'error': 'stale_failure'}, 503),
        );
      },
    );
  }
}
