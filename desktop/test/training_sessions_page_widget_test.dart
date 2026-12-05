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

class _TrainingSessionsSession extends SessionController {
  @override
  String? build() => 'training-sessions-test-session';
}

const _companyId = '97000000-0000-4000-a000-000000000001';
const _sessionId = '97000000-0000-4000-a000-000000000002';
const _courseId = '97000000-0000-4000-a000-000000000003';
const _branchId = '97000000-0000-4000-a000-000000000004';
const _sessionsPath = '/v1/companies/$_companyId/training/sessions';
const _coursesPath = '/v1/companies/$_companyId/training/courses';

http.Response _json(Object value, int status) => http.Response.bytes(
  utf8.encode(jsonEncode(value)),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

const _company = Company(
  _companyId,
  'SESSION-TEST',
  {'ar': 'شركة تدريب', 'en': 'Training company', 'fr': 'Société formation'},
);

Map<String, dynamic> _capabilities({
  bool read = false,
  bool manage = false,
  bool enroll = false,
  bool recordAttendance = false,
  bool review = false,
  bool export = false,
}) => {
  'can_read': read,
  'can_manage': manage,
  'can_enroll': enroll,
  'can_record_attendance': recordAttendance,
  'can_review': review,
  'can_export': export,
};

Map<String, dynamic> _session({int version = 3}) => {
  'id': _sessionId,
  'course_id': _courseId,
  'branch_id': null,
  'delivery_mode': 'in_person',
  'location': null,
  'starts_at': '2026-12-05T09:00:00Z',
  'ends_at': '2026-12-05T11:00:00Z',
  'capacity': null,
  'status': 'scheduled',
  'version': version,
  'created_at': '2026-12-01T00:00:00Z',
  'updated_at': '2026-12-01T00:00:00Z',
};

Map<String, dynamic> _course() => {
  'id': _courseId,
  'provider_id': null,
  'code': null,
  'name_ar': 'دورة الاختبار',
  'name_en': 'Test course',
  'name_fr': 'Cours test',
  'description_ar': null,
  'description_en': null,
  'description_fr': null,
  'status': 'active',
  'version': 1,
  'created_at': '2026-12-01T00:00:00Z',
  'updated_at': '2026-12-01T00:00:00Z',
};

Widget _app(MockClient client, {Locale locale = const Locale('en')}) =>
    ProviderScope(
      overrides: [
        sessionProvider.overrideWith(_TrainingSessionsSession.new),
        hostProvider.overrideWithValue(
          HostClient(
            Uri.parse('https://training-sessions-test.invalid'),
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

Future<void> _mount(
  WidgetTester tester,
  MockClient client, {
  Locale locale = const Locale('en'),
}) async {
  addTearDown(client.close);
  await tester.pumpWidget(_app(client, locale: locale));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('read-only session access shows schedule but no mutation controls', (tester) async {
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _sessionsPath) {
        return _json({
          'sessions': [_session()],
          'capabilities': _capabilities(read: true),
        }, 200);
      }
      return _json({'error': 'not_found'}, 404);
    });

    await _mount(tester, client, locale: const Locale('fr'));
    expect(find.text('Sessions de formation'), findsOneWidget);
    expect(find.byKey(const ValueKey('training-session-$_sessionId')), findsOneWidget);
    expect(find.text('Planifiée'), findsOneWidget);
    expect(find.byKey(const ValueKey('training-session-add')), findsNothing);
    expect(find.byKey(const ValueKey('training-session-edit-$_sessionId')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('branch filter sends only the explicit branch query', (tester) async {
    final requests = <http.Request>[];
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _sessionsPath) {
        requests.add(request);
        return _json({'sessions': [], 'capabilities': _capabilities(read: true)}, 200);
      }
      return _json({'error': 'not_found'}, 404);
    });

    await _mount(tester, client);
    await tester.enterText(
      find.byKey(const ValueKey('training-sessions-branch-filter')),
      _branchId,
    );
    await tester.tap(find.byKey(const ValueKey('training-sessions-branch-apply')));
    await tester.pumpAndSettle();

    expect(requests, hasLength(2));
    expect(requests.first.url.queryParameters, isEmpty);
    expect(requests.last.url.queryParameters, {'branch_id': _branchId});
  });

  testWidgets('create sends explicit nullable fields and requires status', (tester) async {
    http.Request? post;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _sessionsPath) {
        return _json({'sessions': [], 'capabilities': _capabilities(manage: true)}, 200);
      }
      if (request.method == 'GET' && request.url.path == _coursesPath) {
        return _json({'courses': [_course()], 'capabilities': _capabilities(manage: true)}, 200);
      }
      if (request.method == 'POST' && request.url.path == _sessionsPath) {
        post = request;
        return _json({'session': {'id': _sessionId}}, 201);
      }
      return _json({'error': 'not_found'}, 404);
    });

    await _mount(tester, client, locale: const Locale('ar'));
    await tester.tap(find.byKey(const ValueKey('training-session-add')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('training-session-course')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('دورة الاختبار').last);
    await tester.tap(find.byKey(const ValueKey('training-session-branch-mode')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('على مستوى الشركة (null)').last);
    await tester.tap(find.byKey(const ValueKey('training-session-mode')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('عن بُعد').last);
    await tester.enterText(find.byKey(const ValueKey('training-session-starts-at')), '2026-12-05T09:00:00Z');
    await tester.enterText(find.byKey(const ValueKey('training-session-ends-at')), '2026-12-05T11:00:00Z');
    await tester.tap(find.byKey(const ValueKey('training-session-save')));
    await tester.pumpAndSettle();
    expect(post, isNull);
    expect(find.text('هذا الحقل مطلوب.'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('training-session-status')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('مسودة').last);
    await tester.tap(find.byKey(const ValueKey('training-session-save')));
    await tester.pumpAndSettle();

    expect(post, isNotNull);
    expect(jsonDecode(post!.body), {
      'course_id': _courseId,
      'branch_id': null,
      'delivery_mode': 'remote',
      'location': null,
      'starts_at': '2026-12-05T09:00:00Z',
      'ends_at': '2026-12-05T11:00:00Z',
      'capacity': null,
      'status': 'draft',
    });
    expect(post!.headers['x-operation-id'], isNotEmpty);
    expect(post!.headers.containsKey('if-match'), isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('stale update pins version, then refreshes session list on conflict', (tester) async {
    http.Request? patch;
    var sessionReads = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _sessionsPath) {
        sessionReads++;
        return _json({
          'sessions': [_session(version: sessionReads == 1 ? 3 : 4)],
          'capabilities': _capabilities(manage: true),
        }, 200);
      }
      if (request.method == 'GET' && request.url.path == _coursesPath) {
        return _json({'courses': [_course()], 'capabilities': _capabilities(manage: true)}, 200);
      }
      if (request.method == 'PATCH' && request.url.path == '$_sessionsPath/$_sessionId') {
        patch = request;
        return _json({'error': 'training_conflict'}, 409);
      }
      return _json({'error': 'not_found'}, 404);
    });

    await _mount(tester, client);
    await tester.tap(find.byKey(const ValueKey('training-session-edit-$_sessionId')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('training-session-save')));
    await tester.pumpAndSettle();

    expect(patch, isNotNull);
    expect(patch!.headers['if-match'], '3');
    expect(patch!.headers['x-operation-id'], isNotEmpty);
    expect(jsonDecode(patch!.body), {
      'course_id': _courseId,
      'branch_id': null,
      'delivery_mode': 'in_person',
      'location': null,
      'starts_at': '2026-12-05T09:00:00Z',
      'ends_at': '2026-12-05T11:00:00Z',
      'capacity': null,
      'status': 'scheduled',
    });
    expect(sessionReads, 2);
    expect(find.textContaining('Version 4'), findsOneWidget);
    expect(
      find.text('The session changed. The schedule was refreshed; review it before retrying.'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });
}
