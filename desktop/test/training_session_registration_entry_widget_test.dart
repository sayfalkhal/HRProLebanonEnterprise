import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/application/providers.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/l10n/generated/app_localizations.dart';
import 'package:hrpro_desktop/presentation/training_sessions_page.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

// Source-only widget cases. NOT RUN under the current execution gate.

class _TrainingRegistrationEntrySession extends SessionController {
  @override
  String? build() => 'training-registration-entry-test-session';
}

const _companyId = '97000000-0000-4000-a000-000000000101';
const _sessionId = '97000000-0000-4000-a000-000000000102';
const _sessionBId = '97000000-0000-4000-a000-000000000106';
const _courseId = '97000000-0000-4000-a000-000000000103';
const _branchId = '97000000-0000-4000-a000-000000000104';
const _branchBId = '97000000-0000-4000-a000-000000000105';
const _sessionsPath = '/v1/companies/$_companyId/training/sessions';
const _branchesPath = '/v1/companies/$_companyId/branches';
const _registrationsPath =
    '/v1/companies/$_companyId/training/sessions/$_sessionId/registrations';

http.Response _json(Object value, int status) => http.Response.bytes(
  utf8.encode(jsonEncode(value)),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

const _company = Company(
  _companyId,
  'TRAINING-ENTRY',
  {'ar': 'شركة تدريب', 'en': 'Training company', 'fr': 'Société formation'},
);

Map<String, dynamic> _sessionRow({
  String id = _sessionId,
  String branchId = _branchId,
}) => {
  'id': id,
  'course_id': _courseId,
  'branch_id': branchId,
  'delivery_mode': 'remote',
  'location': null,
  'starts_at': '2026-12-05T09:00:00Z',
  'ends_at': '2026-12-05T11:00:00Z',
  'capacity': 20,
  'status': 'scheduled',
  'version': 3,
  'created_at': '2026-12-01T00:00:00Z',
  'updated_at': '2026-12-01T00:00:00Z',
};

Map<String, dynamic> _capabilities({
  bool read = false,
  bool manage = false,
  bool enroll = false,
  bool attendance = false,
  bool review = false,
}) => {
  'can_read': read,
  'can_manage': manage,
  'can_manage_company': false,
  'can_enroll': enroll,
  'can_record_attendance': attendance,
  'can_review': review,
  'can_export': false,
};

Widget _app(MockClient client, {Locale locale = const Locale('en')}) =>
    ProviderScope(
      overrides: [
        sessionProvider.overrideWith(_TrainingRegistrationEntrySession.new),
        hostProvider.overrideWithValue(
          HostClient(
            Uri.parse('https://training-entry-test.invalid'),
            client,
            allowLoopbackHttp: false,
          ),
        ),
      ],
      child: MaterialApp(
        locale: locale,
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: const TrainingSessionsPage(company: _company),
      ),
    );

void main() {
  testWidgets('session roster entry preserves company/session and opens exact API route', (tester) async {
    final registrations = <Uri>[];
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _branchesPath) {
        return _json({'branches': [], 'can_manage': false}, 200);
      }
      if (request.method == 'GET' && request.url.path == _sessionsPath) {
        return _json({
          'sessions': [_sessionRow()],
          'capabilities': _capabilities(read: true),
        }, 200);
      }
      if (request.method == 'GET' && request.url.path == _registrationsPath) {
        registrations.add(request.url);
        return _json({'error': 'forbidden'}, 403);
      }
      return _json({'error': 'not_found'}, 404);
    });
    addTearDown(client.close);

    await tester.pumpWidget(_app(client));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('training-session-registrations-$_sessionId')),
    );
    await tester.pumpAndSettle();

    expect(registrations, hasLength(1));
    expect(registrations.single.path, _registrationsPath);
    expect(registrations.single.queryParameters, isEmpty);
    expect(find.text('Session registrations'), findsOneWidget);
    expect(find.text('You do not have access to this registration roster.'), findsOneWidget);
  });

  testWidgets('roster entry stays hidden without a server training capability', (tester) async {
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _branchesPath) {
        return _json({'branches': [], 'can_manage': false}, 200);
      }
      if (request.method == 'GET' && request.url.path == _sessionsPath) {
        return _json({
          'sessions': [_sessionRow()],
          'capabilities': _capabilities(),
        }, 200);
      }
      return _json({'error': 'not_found'}, 404);
    });
    addTearDown(client.close);

    await tester.pumpWidget(_app(client, locale: const Locale('fr')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('training-session-registrations-$_sessionId')), findsNothing);
    expect(find.byKey(const ValueKey('training-session-$_sessionId')), findsNothing);
    expect(find.text('Vous n’avez pas accès à la liste des sessions.'), findsOneWidget);
  });

  testWidgets('roster entry tooltip is localized in Arabic, English, and French', (tester) async {
    for (final (locale, tooltip) in [
      (const Locale('ar'), 'التسجيلات والحضور والنتائج'),
      (const Locale('en'), 'Registrations and outcomes'),
      (const Locale('fr'), 'Inscriptions et résultats'),
    ]) {
      final client = MockClient((request) async {
        if (request.method == 'GET' && request.url.path == _branchesPath) {
          return _json({'branches': [], 'can_manage': false}, 200);
        }
        if (request.method == 'GET' && request.url.path == _sessionsPath) {
          return _json({
            'sessions': [_sessionRow()],
            'capabilities': _capabilities(attendance: true),
          }, 200);
        }
        return _json({'error': 'not_found'}, 404);
      });
      addTearDown(client.close);

      await tester.pumpWidget(_app(client, locale: locale));
      await tester.pumpAndSettle();
      final entry = tester.widget<IconButton>(
        find.byKey(const ValueKey('training-session-registrations-$_sessionId')),
      );
      expect(entry.tooltip, tooltip);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('editing loaded branch scope hides stale rows and roster actions until apply', (tester) async {
    final scopes = <Uri>[];
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _branchesPath) {
        return _json({'branches': [], 'can_manage': false}, 200);
      }
      if (request.method == 'GET' && request.url.path == _sessionsPath) {
        scopes.add(request.url);
        final branch = request.url.queryParameters['branch_id'];
        return _json({
          'sessions': branch == _branchId
              ? [_sessionRow()]
              : branch == _branchBId
                  ? [_sessionRow(id: _sessionBId, branchId: _branchBId)]
                  : [],
          'capabilities': _capabilities(read: true),
        }, 200);
      }
      return _json({'error': 'not_found'}, 404);
    });
    addTearDown(client.close);

    await tester.pumpWidget(_app(client));
    await tester.pumpAndSettle();
    final filter = find.byKey(const ValueKey('training-sessions-branch-filter'));
    await tester.enterText(filter, _branchId);
    await tester.tap(find.byKey(const ValueKey('training-sessions-branch-apply')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('training-session-$_sessionId')), findsOneWidget);
    expect(find.byKey(const ValueKey('training-session-registrations-$_sessionId')), findsOneWidget);

    await tester.enterText(filter, '');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('training-session-$_sessionId')), findsNothing);
    expect(find.byKey(const ValueKey('training-session-registrations-$_sessionId')), findsNothing);
    expect(find.text('The branch scope changed. Apply the filter to load sessions again.'), findsOneWidget);

    await tester.enterText(filter, _branchBId);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('training-session-$_sessionId')), findsNothing);
    expect(find.byKey(const ValueKey('training-session-registrations-$_sessionId')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('training-sessions-branch-apply')));
    await tester.pumpAndSettle();
    expect(scopes.last.queryParameters, {'branch_id': _branchBId});
    expect(
      find.byKey(const ValueKey('training-session-registrations-$_sessionBId')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('training-session-$_sessionBId')),
      findsOneWidget,
    );
  });
}
