import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/application/providers.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/l10n/generated/app_localizations.dart';
import 'package:hrpro_desktop/presentation/training_session_instructors.dart';
import 'package:hrpro_desktop/presentation/training_sessions_page.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

// Source-only widget cases. NOT RUN under the current execution gate.

class _SessionInstructorSession extends SessionController {
  @override
  String? build() => 'session-instructor-test-session';
}

const _companyId = '97300000-0000-4000-a000-000000000001';
const _sessionId = '97300000-0000-4000-a000-000000000002';
const _instructorId = '97300000-0000-4000-a000-000000000003';
const _archivedInstructorId = '97300000-0000-4000-a000-000000000004';
const _courseId = '97300000-0000-4000-a000-000000000005';
const _branchId = '97300000-0000-4000-a000-000000000006';
const _rosterPath =
    '/v1/companies/$_companyId/training/sessions/$_sessionId/instructors';
const _catalogPath = '/v1/companies/$_companyId/training/instructors';
const _sessionsPath = '/v1/companies/$_companyId/training/sessions';
const _branchesPath = '/v1/companies/$_companyId/branches';
const _coursesPath = '/v1/companies/$_companyId/training/courses';

http.Response _json(Object value, int status) => http.Response.bytes(
  utf8.encode(jsonEncode(value)),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

Map<String, dynamic> _instructor(String id, String name, String status) => {
  'id': id,
  'provider_id': null,
  'name_ar': 'مدرب',
  'name_en': name,
  'name_fr': 'Formateur',
  'status': status,
  'version': 1,
};

Map<String, dynamic> _capabilities({
  bool read = false,
  bool manage = false,
  bool manageCompany = false,
}) => {
  'can_read': read,
  'can_manage': manage,
  'can_manage_company': manageCompany,
  'can_review': false,
};

Widget _app(
  MockClient client, {
  required bool canManage,
  Locale locale = const Locale('en'),
  ValueChanged<int>? onSessionVersionChanged,
}) => ProviderScope(
  overrides: [
    sessionProvider.overrideWith(_SessionInstructorSession.new),
    hostProvider.overrideWithValue(
      HostClient(
        Uri.parse('https://session-instructor-test.invalid'),
        client,
        allowLoopbackHttp: false,
      ),
    ),
  ],
  child: MaterialApp(
    locale: locale,
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    home: Scaffold(
      body: TrainingSessionInstructorsPanel(
        companyId: _companyId,
        sessionId: _sessionId,
        sessionVersion: 5,
        canManage: canManage,
        onSessionVersionChanged: onSessionVersionChanged,
      ),
    ),
  ),
);

Map<String, dynamic> _session({int version = 7}) => {
  'id': _sessionId,
  'course_id': _courseId,
  'branch_id': _branchId,
  'delivery_mode': 'remote',
  'location': null,
  'starts_at': '2027-03-01T09:00:00Z',
  'ends_at': '2027-03-01T10:00:00Z',
  'capacity': 10,
  'status': 'scheduled',
  'version': version,
  'created_at': '2027-02-01T00:00:00Z',
  'updated_at': '2027-02-01T00:00:00Z',
};

Map<String, dynamic> _branch() => {
  'id': _branchId,
  'code': 'TEST',
  'name_ar': 'فرع الاختبار',
  'name_en': 'Test branch',
  'name_fr': 'Succursale test',
  'version': 1,
  'archived': false,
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
  'created_at': '2027-02-01T00:00:00Z',
  'updated_at': '2027-02-01T00:00:00Z',
};

Widget _sessionsApp(MockClient client) => ProviderScope(
  overrides: [
    sessionProvider.overrideWith(_SessionInstructorSession.new),
    hostProvider.overrideWithValue(
      HostClient(
        Uri.parse('https://session-instructor-test.invalid'),
        client,
        allowLoopbackHttp: false,
      ),
    ),
  ],
  child: MaterialApp(
    locale: const Locale('en'),
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    home: const TrainingSessionsPage(company: Company(
      _companyId,
      'SESSION-INSTRUCTOR-TEST',
      {'ar': 'شركة تدريب', 'en': 'Training company', 'fr': 'Société formation'},
    )),
  ),
);

void main() {
  testWidgets('read-only session role sees assigned instructors and no catalog or write controls', (tester) async {
    var catalogReads = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _rosterPath) {
        return _json({
          'instructors': [_instructor(_instructorId, 'Assigned Instructor', 'active')],
          'capabilities': _capabilities(read: true),
        }, 200);
      }
      if (request.method == 'GET' && request.url.path == _catalogPath) {
        catalogReads++;
        return _json({'instructors': [], 'capabilities': _capabilities(read: true)}, 200);
      }
      return _json({'error': 'unexpected_route'}, 404);
    });
    addTearDown(client.close);

    await tester.pumpWidget(_app(client, canManage: false));
    await tester.pumpAndSettle();
    expect(find.text('Assigned instructors'), findsOneWidget);
    expect(find.text('Assigned Instructor'), findsOneWidget);
    expect(find.text('Assign'), findsNothing);
    expect(find.byType(DropdownButtonFormField<String>), findsNothing);
    expect(catalogReads, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('assigned instructor statuses are localized and have no removal action', (tester) async {
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _rosterPath) {
        return _json({
          'instructors': [_instructor(_instructorId, 'Assigned Instructor', 'active')],
          'capabilities': _capabilities(read: true),
        }, 200);
      }
      return _json({'error': 'unexpected_route'}, 404);
    });
    addTearDown(client.close);

    for (final localeAndLabel in const [
      (Locale('en'), 'Active'),
      (Locale('fr'), 'Actif'),
      (Locale('ar'), 'نشط'),
    ]) {
      await tester.pumpWidget(_app(
        client,
        canManage: false,
        locale: localeAndLabel.$1,
      ));
      await tester.pumpAndSettle();
      expect(find.text('Assigned Instructor'), findsOneWidget);
      expect(find.textContaining(localeAndLabel.$2), findsOneWidget);
      expect(find.text('Remove'), findsNothing);
      expect(find.byIcon(Icons.person_remove_alt_1), findsNothing);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('unknown assigned instructor status uses a localized fallback', (tester) async {
    for (final (locale, label) in [
      (const Locale('ar'), 'حالة غير متاحة'),
      (const Locale('en'), 'Status unavailable'),
      (const Locale('fr'), 'Statut indisponible'),
    ]) {
      final client = MockClient((request) async {
        if (request.method == 'GET' && request.url.path == _rosterPath) {
          return _json({
            'instructors': [
              _instructor(_instructorId, 'Assigned Instructor', 'future_status'),
            ],
            'capabilities': _capabilities(read: true),
          }, 200);
        }
        return _json({'error': 'unexpected_route'}, 404);
      });
      addTearDown(client.close);

      await tester.pumpWidget(_app(client, canManage: false, locale: locale));
      await tester.pumpAndSettle();
      expect(find.textContaining(label), findsOneWidget);
      expect(find.textContaining('future_status'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('ambiguous assignment retry reuses operation ID and updates parent session version', (tester) async {
    final posts = <http.Request>[];
    var rosterReads = 0;
    int? changedSessionVersion;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _rosterPath) {
        rosterReads++;
        return _json({
          'instructors': rosterReads > 1
              ? [_instructor(_instructorId, 'Active Instructor', 'active')]
              : <Map<String, dynamic>>[],
          'capabilities': _capabilities(read: true, manage: true),
        }, 200);
      }
      if (request.method == 'GET' && request.url.path == _catalogPath) {
        return _json({
          'instructors': [
            _instructor(_instructorId, 'Active Instructor', 'active'),
            _instructor(_archivedInstructorId, 'Archived Instructor', 'archived'),
          ],
        }, 200);
      }
      if (request.method == 'POST' && request.url.path == _rosterPath) {
        posts.add(request);
        if (posts.length == 1) throw http.ClientException('synthetic network loss');
        return _json({
          'assignment': {
            'session_id': _sessionId,
            'instructor_id': _instructorId,
            'session_version': 8,
          },
        }, 201);
      }
      return _json({'error': 'unexpected_route'}, 404);
    });
    addTearDown(client.close);

    await tester.pumpWidget(_app(
      client,
      canManage: true,
      onSessionVersionChanged: (version) => changedSessionVersion = version,
    ));
    await tester.pumpAndSettle();
    expect(find.text('Archived Instructor'), findsNothing);
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    expect(find.text('Active Instructor'), findsOneWidget);
    await tester.tap(find.text('Active Instructor').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Assign'));
    await tester.pumpAndSettle();
    expect(posts, hasLength(1));
    expect(find.text('Instructors could not be loaded or the assignment could not be saved.'), findsOneWidget);

    await tester.tap(find.text('Assign'));
    await tester.pumpAndSettle();
    expect(posts, hasLength(2));
    expect(posts.first.headers['x-operation-id'], isNotEmpty);
    expect(posts.last.headers['x-operation-id'], posts.first.headers['x-operation-id']);
    expect(jsonDecode(posts.last.body), {'instructor_id': _instructorId});
    expect(posts.last.headers.containsKey('if-match'), isFalse);
    expect(changedSessionVersion, 8);
    expect(find.text('Assigned Instructor'), findsOneWidget);
    expect(find.text('Assign'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('conflict refresh retries the selected instructor with a fresh operation ID', (tester) async {
    final posts = <http.Request>[];
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _rosterPath) {
        return _json({
          'instructors': [],
          'capabilities': _capabilities(read: true, manage: true),
        }, 200);
      }
      if (request.method == 'GET' && request.url.path == _catalogPath) {
        return _json({
          'instructors': [_instructor(_instructorId, 'Active Instructor', 'active')],
        }, 200);
      }
      if (request.method == 'POST' && request.url.path == _rosterPath) {
        posts.add(request);
        if (posts.length == 1) return _json({'error': 'training_conflict'}, 409);
        return _json({
          'assignment': {
            'session_id': _sessionId,
            'instructor_id': _instructorId,
            'session_version': 9,
          },
        }, 201);
      }
      return _json({'error': 'unexpected_route'}, 404);
    });
    addTearDown(client.close);

    await tester.pumpWidget(_app(client, canManage: true));
    await tester.pumpAndSettle();
    Future<void> chooseAndAssign() async {
      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Active Instructor').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Assign'));
      await tester.pumpAndSettle();
    }
    await chooseAndAssign();
    expect(posts, hasLength(1));
    expect(find.text('Assignments changed. The list was refreshed; review it before retrying.'), findsOneWidget);
    await chooseAndAssign();
    expect(posts, hasLength(2));
    expect(posts.last.headers['x-operation-id'], isNot(posts.first.headers['x-operation-id']));
    expect(jsonDecode(posts.last.body), jsonDecode(posts.first.body));
    expect(posts.last.headers.containsKey('if-match'), isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('aggregate unfiltered manage capability does not expose branch writes', (tester) async {
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _branchesPath) {
        return _json({'branches': [_branch()], 'can_manage': false}, 200);
      }
      if (request.method == 'GET' && request.url.path == _sessionsPath) {
        return _json({
          'sessions': [_session()],
          'capabilities': _capabilities(read: true, manage: true),
        }, 200);
      }
      return _json({'error': 'unexpected_route'}, 404);
    });
    addTearDown(client.close);

    await tester.pumpWidget(_sessionsApp(client));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('training-session-$_sessionId')), findsOneWidget);
    expect(find.byKey(const ValueKey('training-session-instructors-$_sessionId')), findsNothing);
    expect(find.byKey(const ValueKey('training-session-edit-$_sessionId')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('training-sessions-branch-picker')));
    await tester.pumpAndSettle();
    expect(find.text('All available scope · view only'), findsOneWidget);
    expect(find.text('Company-wide scope'), findsNothing);
    expect(find.byKey(const ValueKey('training-session-add')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('branch manager sees assignment panel and refreshed parent version', (tester) async {
    final posts = <http.Request>[];
    http.Request? sessionPatch;
    var rosterReads = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _branchesPath) {
        return _json({'branches': [_branch()], 'can_manage': false}, 200);
      }
      if (request.method == 'GET' && request.url.path == _sessionsPath) {
        return _json({
          'sessions': [_session()],
          'capabilities': _capabilities(read: true, manage: true),
        }, 200);
      }
      if (request.method == 'GET' && request.url.path == _coursesPath) {
        return _json({'courses': [_course()], 'capabilities': _capabilities(manage: true)}, 200);
      }
      if (request.method == 'GET' && request.url.path == _rosterPath) {
        rosterReads++;
        return _json({
          'instructors': rosterReads > 1
              ? [_instructor(_instructorId, 'Active Instructor', 'active')]
              : <Map<String, dynamic>>[],
          'capabilities': {'can_read': true, 'can_manage': true, 'can_review': false},
        }, 200);
      }
      if (request.method == 'GET' && request.url.path == _catalogPath) {
        return _json({'instructors': [_instructor(_instructorId, 'Active Instructor', 'active')]}, 200);
      }
      if (request.method == 'POST' && request.url.path == _rosterPath) {
        posts.add(request);
        return _json({'assignment': {
          'session_id': _sessionId,
          'instructor_id': _instructorId,
          'session_version': 8,
        }}, 201);
      }
      if (request.method == 'PATCH' && request.url.path == '$_sessionsPath/$_sessionId') {
        sessionPatch = request;
        return _json({'session': _session(version: 9)}, 200);
      }
      return _json({'error': 'unexpected_route'}, 404);
    });
    addTearDown(client.close);

    await tester.pumpWidget(_sessionsApp(client));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('training-sessions-branch-picker')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Test branch').last);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('training-session-instructors-$_sessionId')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('training-session-instructors-$_sessionId')));
    await tester.pumpAndSettle();
    expect(find.text('Session instructors'), findsOneWidget);
    expect(find.byKey(const ValueKey('session-instructors-$_sessionId')), findsOneWidget);

    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Active Instructor').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Assign'));
    await tester.pumpAndSettle();
    expect(posts, hasLength(1));
    expect(jsonDecode(posts.single.body), {'instructor_id': _instructorId});
    expect(posts.single.headers['x-operation-id'], isNotEmpty);
    expect(find.text('Active Instructor'), findsOneWidget);
    expect(find.text('Remove'), findsNothing);

    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('training-session-edit-$_sessionId')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('training-session-save')));
    await tester.pumpAndSettle();
    expect(sessionPatch, isNotNull);
    expect(sessionPatch!.headers['if-match'], '8');
    expect(tester.takeException(), isNull);
  });
}
