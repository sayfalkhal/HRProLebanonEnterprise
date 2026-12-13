import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/application/providers.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/l10n/generated/app_localizations.dart';
import 'package:hrpro_desktop/presentation/training_registrations_page.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

// Source-only widget cases. NOT RUN under the current execution gate.

class _TrainingRegistrationSession extends SessionController {
  @override
  String? build() => 'training-registration-test-session';
}

const _companyId = '97100000-0000-4000-a000-000000000001';
const _sessionId = '97100000-0000-4000-a000-000000000002';
const _registrationId = '97100000-0000-4000-a000-000000000003';
const _employeeId = '97100000-0000-4000-a000-000000000004';
const _branchId = '97100000-0000-4000-a000-000000000005';
const _registrationsPath =
    '/v1/companies/$_companyId/training/sessions/$_sessionId/registrations';

http.Response _json(Object value, int status) => http.Response.bytes(
  utf8.encode(jsonEncode(value)),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

const _company = Company(
  _companyId,
  'REGISTRATION-TEST',
  {'ar': 'شركة تدريب', 'en': 'Training company', 'fr': 'Société formation'},
);

Map<String, dynamic> _capabilities({
  bool enroll = false,
  bool attendance = false,
  bool review = false,
}) => {
  'can_enroll': enroll,
  'can_record_attendance': attendance,
  'can_review': review,
};

Map<String, dynamic> _registration({
  required String status,
  int version = 4,
}) => {
  'id': _registrationId,
  'session_id': _sessionId,
  'employee_id': _employeeId,
  'branch_id_at_registration': _branchId,
  'status': status,
  'version': version,
  'created_at': '2026-12-05T08:00:00Z',
  'updated_at': '2026-12-05T08:30:00Z',
  // The client must ignore any accidental extra profile properties.
  'employee_name': 'Synthetic Employee Name',
};

Widget _app(
  MockClient client, {
  Locale locale = const Locale('en'),
  String sessionStatus = 'scheduled',
}) =>
    ProviderScope(
      overrides: [
        sessionProvider.overrideWith(_TrainingRegistrationSession.new),
        hostProvider.overrideWithValue(
          HostClient(
            Uri.parse('https://training-registrations-test.invalid'),
            client,
            allowLoopbackHttp: false,
          ),
        ),
      ],
      child: MaterialApp(
        locale: locale,
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: TrainingRegistrationsPage(
          company: _company,
          sessionId: _sessionId,
          sessionStatus: sessionStatus,
        ),
      ),
    );

Future<void> _mount(
  WidgetTester tester,
  MockClient client, {
  Locale locale = const Locale('en'),
  String sessionStatus = 'scheduled',
}) async {
  addTearDown(client.close);
  await tester.pumpWidget(
    _app(client, locale: locale, sessionStatus: sessionStatus),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('localized roster shows only contract fields and hides writes without can_enroll', (tester) async {
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _registrationsPath) {
        return _json({
          'registrations': [_registration(status: 'invited')],
          'capabilities': _capabilities(attendance: true),
        }, 200);
      }
      return _json({'error': 'unexpected_route'}, 404);
    });

    await _mount(tester, client, locale: const Locale('fr'));
    expect(find.text('Inscriptions à la session'), findsOneWidget);
    expect(find.textContaining(_employeeId), findsOneWidget);
    expect(find.text('Synthetic Employee Name'), findsNothing);
    expect(find.byKey(const ValueKey('training-registration-add')), findsNothing);
    expect(find.byKey(const ValueKey('training-registration-status-$_registrationId')), findsNothing);
    expect(find.textContaining(_branchId), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('server 403 hides roster and write controls for missing employee scope', (tester) async {
    final client = MockClient((request) async => _json({'error': 'forbidden'}, 403));
    await _mount(tester, client, locale: const Locale('ar'));

    expect(find.text('لا تملك صلاحية الوصول إلى سجل التسجيلات.'), findsOneWidget);
    expect(find.byKey(const ValueKey('training-registration-retry')), findsOneWidget);
    expect(find.byKey(const ValueKey('training-registration-add')), findsNothing);
    expect(find.textContaining(_employeeId), findsNothing);
  });

  testWidgets('enroll writer must choose explicit initial status and sends exact create contract', (tester) async {
    http.Request? post;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _registrationsPath) {
        return _json({'registrations': [], 'capabilities': _capabilities(enroll: true)}, 200);
      }
      if (request.method == 'POST' && request.url.path == _registrationsPath) {
        post = request;
        return _json({}, 201);
      }
      return _json({'error': 'unexpected_route'}, 404);
    });

    await _mount(tester, client, locale: const Locale('ar'));
    await tester.tap(find.byKey(const ValueKey('training-registration-add')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('training-registration-employee-id')),
      _employeeId,
    );
    await tester.tap(find.byKey(const ValueKey('training-registration-save')));
    await tester.pumpAndSettle();
    expect(post, isNull);
    expect(find.text('هذا الحقل مطلوب.'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('training-registration-create-status')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('مسجل').last);
    await tester.tap(find.byKey(const ValueKey('training-registration-save')));
    await tester.pumpAndSettle();

    expect(post, isNotNull);
    expect(jsonDecode(post!.body), {
      'employee_id': _employeeId,
      'status': 'registered',
    });
    expect(post!.headers['x-operation-id'], isNotEmpty);
    expect(post!.headers.containsKey('if-match'), isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('status update uses allowed transition, current version, operation id, and hides terminal actions', (tester) async {
    http.Request? patch;
    var reads = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _registrationsPath) {
        reads++;
        return _json({
          'registrations': [_registration(status: reads > 1 ? 'confirmed' : 'invited')],
          'capabilities': _capabilities(enroll: true),
        }, 200);
      }
      if (request.method == 'PATCH' && request.url.path ==
          '/v1/companies/$_companyId/training/registrations/$_registrationId') {
        patch = request;
        return _json({}, 200);
      }
      return _json({'error': 'unexpected_route'}, 404);
    });

    await _mount(tester, client);
    await tester.tap(find.byKey(const ValueKey('training-registration-status-$_registrationId')));
    await tester.pumpAndSettle();
    expect(find.text('Confirmed'), findsOneWidget);
    expect(find.text('Cancelled'), findsOneWidget);
    expect(find.text('Waitlisted'), findsOneWidget);
    await tester.tap(find.text('Confirmed'));
    await tester.pumpAndSettle();

    expect(patch, isNotNull);
    expect(jsonDecode(patch!.body), {'status': 'confirmed'});
    expect(patch!.headers['if-match'], '4');
    expect(patch!.headers['x-operation-id'], isNotEmpty);
    expect(reads, 2);
    await tester.tap(find.byKey(const ValueKey('training-registration-status-$_registrationId')));
    await tester.pumpAndSettle();
    expect(find.text('Cancelled'), findsOneWidget);
    expect(find.text('Registered'), findsNothing);
    expect(find.text('Waitlisted'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('attendance/review capability opens the result page from a roster row', (tester) async {
    var sawResultsGet = false;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _registrationsPath) {
        return _json({
          'registrations': [_registration(status: 'registered')],
          'capabilities': _capabilities(attendance: true),
        }, 200);
      }
      if (request.method == 'GET' && request.url.path ==
          '/v1/companies/$_companyId/training/sessions/$_sessionId/results') {
        sawResultsGet = true;
        return _json({
          'results': [],
          'capabilities': {
            'can_record_attendance': true,
            'can_review': false,
          },
        }, 200);
      }
      return _json({'error': 'unexpected_route'}, 404);
    });

    await _mount(tester, client);
    await tester.tap(find.byKey(const ValueKey('training-registration-result-$_registrationId')));
    await tester.pumpAndSettle();

    expect(sawResultsGet, isTrue);
    expect(find.text('Training result'), findsOneWidget);
    expect(find.byKey(const ValueKey('training-result-create')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('unchanged registration status retry after transport failure reuses operation ID', (tester) async {
    final patches = <http.Request>[];
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _registrationsPath) {
        return _json({
          'registrations': [_registration(status: 'invited')],
          'capabilities': _capabilities(enroll: true),
        }, 200);
      }
      if (request.method == 'PATCH' && request.url.path ==
          '/v1/companies/$_companyId/training/registrations/$_registrationId') {
        patches.add(request);
        if (patches.length == 1) throw http.ClientException('synthetic network loss');
        return _json({}, 200);
      }
      return _json({'error': 'unexpected_route'}, 404);
    });

    await _mount(tester, client);
    Future<void> setRegistered() async {
      await tester.tap(find.byKey(const ValueKey('training-registration-status-$_registrationId')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Registered').last);
      await tester.pumpAndSettle();
    }
    await setRegistered();
    expect(patches, hasLength(1));
    expect(find.text('Registrations could not be loaded or saved.'), findsOneWidget);
    await setRegistered();
    expect(patches, hasLength(2));
    expect(patches.last.headers['if-match'], '4');
    expect(patches.last.headers['x-operation-id'], patches.first.headers['x-operation-id']);
    expect(jsonDecode(patches.last.body), jsonDecode(patches.first.body));
    expect(tester.takeException(), isNull);
  });

  testWidgets('409 transition locks the stale roster and localizes return guidance', (tester) async {
    for (final (locale, registered, conflictText) in [
      (
        const Locale('ar'),
        'مسجل',
        'تغيّرت حالة الجلسة أو التسجيل أو السعة. ارجع إلى قائمة الجلسات وافتح التسجيلات مجدداً قبل المحاولة.',
      ),
      (
        const Locale('en'),
        'Registered',
        'The session state, registration, or capacity changed. Return to the session list and reopen registrations before retrying.',
      ),
      (
        const Locale('fr'),
        'Inscrit',
        'L’état de la session, l’inscription ou la capacité a changé. Revenez à la liste des sessions et rouvrez les inscriptions avant de réessayer.',
      ),
    ]) {
      final patches = <http.Request>[];
      var reads = 0;
      final client = MockClient((request) async {
        if (request.method == 'GET' && request.url.path == _registrationsPath) {
          reads++;
          return _json({
            'registrations': [
              _registration(status: 'invited', version: reads == 1 ? 4 : 5),
            ],
            'capabilities': _capabilities(enroll: true),
          }, 200);
        }
        if (request.method == 'PATCH' && request.url.path ==
            '/v1/companies/$_companyId/training/registrations/$_registrationId') {
          patches.add(request);
          return _json({'error': 'training_conflict'}, 409);
        }
        return _json({'error': 'unexpected_route'}, 404);
      });

      await _mount(tester, client, locale: locale);
      await tester.tap(find.byKey(
        const ValueKey('training-registration-status-$_registrationId'),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.text(registered).last);
      await tester.pumpAndSettle();

      expect(reads, 2);
      expect(patches, hasLength(1));
      expect(patches.single.headers['if-match'], '4');
      expect(patches.single.headers['x-operation-id'], isNotEmpty);
      expect(find.text(conflictText), findsOneWidget);
      expect(
        find.byKey(const ValueKey('training-registration-return-to-sessions')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('training-registration-add')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('training-registration-status-$_registrationId')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('unchanged registration creation retry after transport failure reuses operation ID', (tester) async {
    final posts = <http.Request>[];
    var reads = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _registrationsPath) {
        reads++;
        return _json({
          'registrations': [],
          'capabilities': _capabilities(enroll: true),
        }, 200);
      }
      if (request.method == 'POST' && request.url.path == _registrationsPath) {
        posts.add(request);
        if (posts.length == 1) throw http.ClientException('synthetic network loss');
        return _json({}, 201);
      }
      return _json({'error': 'unexpected_route'}, 404);
    });

    await _mount(tester, client);
    Future<void> createSameRegistration() async {
      await tester.tap(find.byKey(const ValueKey('training-registration-add')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('training-registration-employee-id')),
        _employeeId,
      );
      await tester.tap(find.byKey(const ValueKey('training-registration-create-status')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Registered').last);
      await tester.tap(find.byKey(const ValueKey('training-registration-save')));
      await tester.pumpAndSettle();
    }
    await createSameRegistration();
    expect(posts, hasLength(1));
    expect(find.text('Registrations could not be loaded or saved.'), findsOneWidget);
    await createSameRegistration();
    expect(posts, hasLength(2));
    expect(posts.last.headers['x-operation-id'], posts.first.headers['x-operation-id']);
    expect(posts.last.headers.containsKey('if-match'), isFalse);
    expect(jsonDecode(posts.last.body), {
      'employee_id': _employeeId,
      'status': 'registered',
    });
    expect(reads, 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets('draft session allows only invited create', (tester) async {
    http.Request? post;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _registrationsPath) {
        return _json({'registrations': [], 'capabilities': _capabilities(enroll: true)}, 200);
      }
      if (request.method == 'POST' && request.url.path == _registrationsPath) {
        post = request;
        return _json({}, 201);
      }
      return _json({'error': 'unexpected_route'}, 404);
    });

    await _mount(tester, client, sessionStatus: 'draft');
    expect(find.textContaining('Draft session: invitations only'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('training-registration-add')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('training-registration-employee-id')),
      _employeeId,
    );
    await tester.tap(find.byKey(const ValueKey('training-registration-create-status')));
    await tester.pumpAndSettle();
    expect(find.text('Invited'), findsOneWidget);
    expect(find.text('Registered'), findsNothing);
    await tester.tap(find.text('Invited').last);
    await tester.tap(find.byKey(const ValueKey('training-registration-save')));
    await tester.pumpAndSettle();

    expect(post, isNotNull);
    expect(jsonDecode(post!.body), {'employee_id': _employeeId, 'status': 'invited'});
    expect(tester.takeException(), isNull);
  });

  testWidgets('scheduled session offers invited and registered create statuses', (tester) async {
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _registrationsPath) {
        return _json({'registrations': [], 'capabilities': _capabilities(enroll: true)}, 200);
      }
      return _json({'error': 'unexpected_route'}, 404);
    });

    await _mount(tester, client, sessionStatus: 'scheduled');
    await tester.tap(find.byKey(const ValueKey('training-registration-add')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('training-registration-create-status')));
    await tester.pumpAndSettle();
    expect(find.text('Invited'), findsOneWidget);
    expect(find.text('Registered'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('closed session blocks create and live transitions but keeps cancellation cleanup', (tester) async {
    http.Request? patch;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _registrationsPath) {
        return _json({
          'registrations': [_registration(status: 'invited')],
          'capabilities': _capabilities(enroll: true),
        }, 200);
      }
      if (request.method == 'PATCH' && request.url.path ==
          '/v1/companies/$_companyId/training/registrations/$_registrationId') {
        patch = request;
        return _json({}, 200);
      }
      return _json({'error': 'unexpected_route'}, 404);
    });

    await _mount(tester, client, sessionStatus: 'completed');
    expect(find.byKey(const ValueKey('training-registration-add')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('training-registration-status-$_registrationId')));
    await tester.pumpAndSettle();
    expect(find.text('Cancelled'), findsOneWidget);
    expect(find.text('Registered'), findsNothing);
    expect(find.text('Confirmed'), findsNothing);
    await tester.tap(find.text('Cancelled'));
    await tester.pumpAndSettle();
    expect(patch, isNotNull);
    expect(jsonDecode(patch!.body), {'status': 'cancelled'});
    expect(patch!.headers['if-match'], '4');
    expect(tester.takeException(), isNull);
  });

  testWidgets('cancelled session rejects new registrations', (tester) async {
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _registrationsPath) {
        return _json({'registrations': [], 'capabilities': _capabilities(enroll: true)}, 200);
      }
      return _json({'error': 'unexpected_route'}, 404);
    });

    await _mount(tester, client, sessionStatus: 'cancelled');
    expect(find.byKey(const ValueKey('training-registration-add')), findsNothing);
    expect(find.textContaining('Session closed: new registrations'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('unknown session fails closed for create and allows only cancellation cleanup', (tester) async {
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _registrationsPath) {
        return _json({
          'registrations': [_registration(status: 'registered')],
          'capabilities': _capabilities(enroll: true),
        }, 200);
      }
      return _json({'error': 'unexpected_route'}, 404);
    });

    await _mount(tester, client, sessionStatus: 'unknown');
    expect(find.byKey(const ValueKey('training-registration-add')), findsNothing);
    expect(find.textContaining('Session state is unavailable'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('training-registration-status-$_registrationId')));
    await tester.pumpAndSettle();
    expect(find.text('Cancelled'), findsOneWidget);
    expect(find.text('Confirmed'), findsNothing);
    expect(find.text('Waitlisted'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('409 marks session context stale and directs user back to sessions', (tester) async {
    var reads = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _registrationsPath) {
        reads++;
        return _json({
          'registrations': [_registration(status: 'invited')],
          'capabilities': _capabilities(enroll: true),
        }, 200);
      }
      if (request.method == 'PATCH' && request.url.path ==
          '/v1/companies/$_companyId/training/registrations/$_registrationId') {
        return _json({'error': 'training_conflict'}, 409);
      }
      return _json({'error': 'unexpected_route'}, 404);
    });

    await _mount(tester, client, sessionStatus: 'scheduled');
    await tester.tap(find.byKey(const ValueKey('training-registration-status-$_registrationId')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Registered'));
    await tester.pumpAndSettle();

    expect(reads, 2);
    expect(find.textContaining('The session state, registration, or capacity changed'), findsOneWidget);
    expect(find.byKey(const ValueKey('training-registration-return-to-sessions')), findsOneWidget);
    expect(find.byKey(const ValueKey('training-registration-add')), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
