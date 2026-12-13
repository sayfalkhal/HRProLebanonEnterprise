import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/application/providers.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/data/training_registration_client.dart';
import 'package:hrpro_desktop/l10n/generated/app_localizations.dart';
import 'package:hrpro_desktop/presentation/training_results_page.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

// Source-only widget cases. NOT RUN under the current execution gate.

class _TrainingResultSession extends SessionController {
  @override
  String? build() => 'training-result-test-session';
}

const _companyId = '97200000-0000-4000-a000-000000000001';
const _sessionId = '97200000-0000-4000-a000-000000000002';
const _registrationId = '97200000-0000-4000-a000-000000000003';
const _resultId = '97200000-0000-4000-a000-000000000004';
const _employeeId = '97200000-0000-4000-a000-000000000005';
const _registrationsPath =
    '/v1/companies/$_companyId/training/sessions/$_sessionId/registrations';
const _resultsPath =
    '/v1/companies/$_companyId/training/sessions/$_sessionId/results';

http.Response _json(Object value, int status) => http.Response.bytes(
  utf8.encode(jsonEncode(value)),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

const _company = Company(
  _companyId,
  'RESULT-TEST',
  {'ar': 'شركة تدريب', 'en': 'Training company', 'fr': 'Société formation'},
);

TrainingRegistrationRecord _registration({String status = 'registered'}) =>
    TrainingRegistrationRecord(
      id: _registrationId,
      sessionId: _sessionId,
      employeeId: _employeeId,
      branchIdAtRegistration: null,
      status: TrainingRegistrationStatus.values.byName(status),
      version: 2,
      createdAt: '2026-12-05T08:00:00Z',
      updatedAt: '2026-12-05T08:30:00Z',
    );

Map<String, dynamic> _capabilities({
  bool attendance = false,
  bool review = false,
}) => {
  'can_record_attendance': attendance,
  'can_review': review,
};

Map<String, dynamic> _resultRow({
  String attendance = 'present',
  String reviewStatus = 'pending',
  int version = 7,
}) => {
  'id': _resultId,
  'session_id': _sessionId,
  'employee_id': _employeeId,
  'registration_id': _registrationId,
  'attendance_status': attendance,
  'completion_status': 'completed',
  'result': {'note': 'Synthetic plaintext outcome'},
  'certificate_document_id': null,
  'certificate_expires_on': null,
  'follow_up': {'note': 'Synthetic plaintext follow-up'},
  'follow_up_due_on': '2027-01-15',
  'follow_up_status': 'open',
  'review_status': reviewStatus,
  'version': version,
  'created_by': '97200000-0000-4000-a000-000000000006',
  'last_changed_by': '97200000-0000-4000-a000-000000000007',
  'reviewed_by': reviewStatus == 'pending'
      ? null
      : '97200000-0000-4000-a000-000000000008',
  'reviewed_at': reviewStatus == 'pending' ? null : '2026-12-05T09:00:00Z',
  'created_at': '2026-12-05T08:00:00Z',
  'updated_at': '2026-12-05T08:30:00Z',
  'employee_name': 'Must not be shown',
};

Widget _app(
  MockClient client, {
  Locale locale = const Locale('en'),
  String registrationStatus = 'registered',
}) => ProviderScope(
  overrides: [
    sessionProvider.overrideWith(_TrainingResultSession.new),
    hostProvider.overrideWithValue(
      HostClient(
        Uri.parse('https://training-results-test.invalid'),
        client,
        allowLoopbackHttp: false,
      ),
    ),
  ],
  child: MaterialApp(
    locale: locale,
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    home: TrainingResultsPage(
      company: _company,
      registration: _registration(status: registrationStatus),
    ),
  ),
);

Future<void> _mount(
  WidgetTester tester,
  MockClient client, {
  Locale locale = const Locale('en'),
  String registrationStatus = 'registered',
}) async {
  addTearDown(client.close);
  await tester.pumpWidget(_app(
    client,
    locale: locale,
    registrationStatus: registrationStatus,
  ));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('attendance-only actor sees decrypted scoped result and separate attendance/follow-up controls', (tester) async {
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _resultsPath) {
        return _json({
          'results': [_resultRow()],
          'capabilities': _capabilities(attendance: true),
        }, 200);
      }
      return _json({'error': 'unexpected_route'}, 404);
    });

    await _mount(tester, client, locale: const Locale('fr'));
    expect(find.text('Résultat de formation'), findsOneWidget);
    expect(find.textContaining('Synthetic plaintext outcome'), findsOneWidget);
    expect(find.textContaining('Synthetic plaintext follow-up'), findsOneWidget);
    expect(find.text('Must not be shown'), findsNothing);
    expect(find.textContaining('97200000-0000-4000-a000-000000000006'), findsNothing);
    expect(find.textContaining('97200000-0000-4000-a000-000000000007'), findsNothing);
    expect(find.text('Revu le (UTC)'), findsNothing);
    expect(find.byKey(const ValueKey('training-result-edit-attendance')), findsOneWidget);
    expect(find.byKey(const ValueKey('training-result-edit-follow-up')), findsOneWidget);
    expect(find.byKey(const ValueKey('training-result-review')), findsNothing);
    expect(find.textContaining('created_by'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('registration status is localized beside the recorded attendance', (tester) async {
    for (final (locale, status, label) in [
      (const Locale('en'), 'cancelled', 'Cancelled'),
      (const Locale('ar'), 'waitlisted', 'على قائمة الانتظار'),
      (const Locale('fr'), 'confirmed', 'Participation confirmée'),
    ]) {
      final client = MockClient((request) async {
        if (request.method == 'GET' && request.url.path == _resultsPath) {
          return _json({
            'results': [_resultRow()],
            'capabilities': _capabilities(),
          }, 200);
        }
        return _json({'error': 'unexpected_route'}, 404);
      });
      await _mount(tester, client, locale: locale, registrationStatus: status);

      expect(find.text(label), findsOneWidget);
      expect(find.text('Cancelled'), status == 'cancelled' ? findsOneWidget : findsNothing);
      expect(find.text('Waitlisted'), status == 'waitlisted' ? findsOneWidget : findsNothing);
      expect(find.text('Participation confirmée'), status == 'confirmed' ? findsOneWidget : findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('ineligible roster status stays visible without an outcome action', (tester) async {
    var writes = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _resultsPath) {
        return _json({
          'results': <Object>[],
          'capabilities': _capabilities(attendance: true),
        }, 200);
      }
      writes++;
      return _json({'error': 'unexpected_route'}, 404);
    });

    await _mount(
      tester,
      client,
      locale: const Locale('fr'),
      registrationStatus: 'cancelled',
    );

    expect(find.text('Statut d’inscription : Inscription annulée'), findsOneWidget);
    expect(find.text('An outcome requires a registered or confirmed enrollment.'), findsNothing);
    expect(find.text('Un résultat exige une inscription ou une confirmation.'), findsOneWidget);
    expect(find.byKey(const ValueKey('training-result-create')), findsNothing);
    expect(writes, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('review timestamp is shown as returned UTC text in AR/EN/FR', (tester) async {
    for (final (locale, label) in [
      (const Locale('en'), 'Reviewed at (UTC)'),
      (const Locale('ar'), 'تمت المراجعة (UTC)'),
      (const Locale('fr'), 'Revu le (UTC)'),
    ]) {
      final client = MockClient((request) async {
        if (request.method == 'GET' && request.url.path == _resultsPath) {
          return _json({
            'results': [_resultRow(reviewStatus: 'approved')],
            'capabilities': _capabilities(),
          }, 200);
        }
        return _json({'error': 'unexpected_route'}, 404);
      });
      await _mount(tester, client, locale: locale);

      expect(find.text(label), findsOneWidget);
      expect(find.text('2026-12-05T09:00:00Z'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('attendance patch changes only attendance and certificate fields with current version and operation id', (tester) async {
    http.Request? patch;
    var reads = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _resultsPath) {
        reads++;
        return _json({
          'results': [_resultRow(attendance: reads > 1 ? 'absent' : 'present', version: reads > 1 ? 8 : 7)],
          'capabilities': _capabilities(attendance: true),
        }, 200);
      }
      if (request.method == 'PATCH' && request.url.path ==
          '/v1/companies/$_companyId/training/results/$_resultId/attendance') {
        patch = request;
        return _json({}, 200);
      }
      return _json({'error': 'unexpected_route'}, 404);
    });

    await _mount(tester, client);
    await tester.tap(find.byKey(const ValueKey('training-result-edit-attendance')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('training-result-edit-attendance-save')));
    await tester.pumpAndSettle();
    expect(patch, isNull);
    expect(find.text('Change at least one field before saving.'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('training-result-edit-attendance-status')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Absent').last);
    await tester.tap(find.byKey(const ValueKey('training-result-edit-attendance-save')));
    await tester.pumpAndSettle();

    expect(patch, isNotNull);
    expect(jsonDecode(patch!.body), {
      'attendance_status': 'absent',
      'completion_status': 'completed',
      'result': {'note': 'Synthetic plaintext outcome'},
      'certificate_document_id': null,
      'certificate_expires_on': null,
    });
    expect(patch!.headers['if-match'], '7');
    expect(patch!.headers['x-operation-id'], isNotEmpty);
    expect(reads, 2);
    expect(find.byKey(const ValueKey('training-result-review')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('follow-up patch is isolated from attendance fields and honors open due date', (tester) async {
    http.Request? patch;
    var reads = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _resultsPath) {
        reads++;
        return _json({
          'results': [_resultRow(version: reads > 1 ? 8 : 7)],
          'capabilities': _capabilities(attendance: true),
        }, 200);
      }
      if (request.method == 'PATCH' && request.url.path ==
          '/v1/companies/$_companyId/training/results/$_resultId/follow-up') {
        patch = request;
        return _json({}, 200);
      }
      return _json({'error': 'unexpected_route'}, 404);
    });

    await _mount(tester, client, locale: const Locale('ar'));
    await tester.tap(find.byKey(const ValueKey('training-result-edit-follow-up')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('training-result-edit-follow-up-text')),
      '{"note":"متابعة جديدة"}',
    );
    await tester.enterText(
      find.byKey(const ValueKey('training-result-edit-follow-up-due')),
      '2027-02-01',
    );
    await tester.tap(find.byKey(const ValueKey('training-result-edit-follow-up-save')));
    await tester.pumpAndSettle();

    expect(patch, isNotNull);
    expect(jsonDecode(patch!.body), {
      'follow_up': {'note': 'متابعة جديدة'},
      'follow_up_due_on': '2027-02-01',
      'follow_up_status': 'open',
    });
    expect(patch!.headers['if-match'], '7');
    expect(patch!.headers['x-operation-id'], isNotEmpty);
    expect(reads, 2);
    expect(find.byKey(const ValueKey('training-result-review')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('not_recorded is initial-only and cannot be sent by an outcome update', (tester) async {
    http.Request? patch;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _resultsPath) {
        return _json({
          'results': [_resultRow(attendance: 'not_recorded')],
          'capabilities': _capabilities(attendance: true),
        }, 200);
      }
      if (request.method == 'PATCH') {
        patch = request;
        return _json({}, 200);
      }
      return _json({'error': 'unexpected_route'}, 404);
    });

    await _mount(tester, client);
    await tester.tap(find.byKey(const ValueKey('training-result-edit-attendance')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('training-result-edit-attendance-save')));
    await tester.pumpAndSettle();
    expect(patch, isNull);
    expect(find.text('This field is required.'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('training-result-edit-attendance-status')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Present').last);
    await tester.tap(find.byKey(const ValueKey('training-result-edit-attendance-save')));
    await tester.pumpAndSettle();

    expect(patch, isNotNull);
    expect(jsonDecode(patch!.body)['attendance_status'], 'present');
    expect(tester.takeException(), isNull);
  });

  testWidgets('create requires explicit statuses and sends plaintext with exact full nullable body', (tester) async {
    http.Request? post;
    var reads = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _resultsPath) {
        reads++;
        return _json({
          'results': reads > 1 ? [_resultRow()] : [],
          'capabilities': _capabilities(attendance: true),
        }, 200);
      }
      if (request.method == 'POST' && request.url.path ==
          '/v1/companies/$_companyId/training/registrations/$_registrationId/result') {
        post = request;
        return _json({}, 201);
      }
      return _json({'error': 'unexpected_route'}, 404);
    });

    await _mount(tester, client, locale: const Locale('ar'));
    await tester.tap(find.byKey(const ValueKey('training-result-create')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('training-result-create-save')));
    await tester.pumpAndSettle();
    expect(post, isNull);
    expect(find.text('هذا الحقل مطلوب.'), findsNWidgets(3));

    await tester.tap(find.byKey(const ValueKey('training-result-create-attendance')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('حاضر').last);
    await tester.tap(find.byKey(const ValueKey('training-result-create-completion')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('مكتمل').last);
    await tester.tap(find.byKey(const ValueKey('training-result-create-follow-up-status')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('غير مطلوب').last);
    await tester.enterText(find.byKey(const ValueKey('training-result-create-result')), '{broken');
    await tester.tap(find.byKey(const ValueKey('training-result-create-save')));
    await tester.pumpAndSettle();
    expect(post, isNull);
    expect(find.text('أدخل كائن JSON صالحاً أو اتركه فارغاً لإرسال null.'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('training-result-create-result')), '{"note":"نتيجة واضحة"}');
    await tester.enterText(find.byKey(const ValueKey('training-result-create-follow-up')), '{"note":"مراجعة لاحقة"}');
    await tester.tap(find.byKey(const ValueKey('training-result-create-save')));
    await tester.pumpAndSettle();

    expect(post, isNotNull);
    expect(jsonDecode(post!.body), {
      'attendance_status': 'present',
      'completion_status': 'completed',
      'result': {'note': 'نتيجة واضحة'},
      'certificate_document_id': null,
      'certificate_expires_on': null,
      'follow_up': {'note': 'مراجعة لاحقة'},
      'follow_up_due_on': null,
      'follow_up_status': 'not_required',
    });
    expect(post!.headers['x-operation-id'], isNotEmpty);
    expect(post!.headers.containsKey('if-match'), isFalse);
    expect(reads, 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets('review-only actor gets independent approve/reject control and exact versioned review body', (tester) async {
    http.Request? patch;
    var reads = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _resultsPath) {
        reads++;
        return _json({
          'results': [_resultRow(reviewStatus: reads > 1 ? 'rejected' : 'pending', version: reads > 1 ? 8 : 7)],
          'capabilities': _capabilities(review: true),
        }, 200);
      }
      if (request.method == 'PATCH' && request.url.path ==
          '/v1/companies/$_companyId/training/results/$_resultId/review') {
        patch = request;
        return _json({}, 200);
      }
      return _json({'error': 'unexpected_route'}, 404);
    });

    await _mount(tester, client, locale: const Locale('en'));
    expect(find.byKey(const ValueKey('training-result-edit-attendance')), findsNothing);
    expect(find.byKey(const ValueKey('training-result-edit-follow-up')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('training-result-review')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('training-result-review-save')));
    await tester.pumpAndSettle();
    expect(patch, isNull);
    expect(find.text('Choose a decision.'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('training-result-review-status')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rejected').last);
    await tester.tap(find.byKey(const ValueKey('training-result-review-save')));
    await tester.pumpAndSettle();

    expect(patch, isNotNull);
    expect(jsonDecode(patch!.body), {'status': 'rejected'});
    expect(patch!.headers['if-match'], '7');
    expect(patch!.headers['x-operation-id'], isNotEmpty);
    expect(reads, 2);
    expect(find.byKey(const ValueKey('training-result-review')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('sensitive-scope 403 reveals no employee details', (tester) async {
    final client = MockClient((request) async => _json({'error': 'forbidden'}, 403));
    await _mount(tester, client, locale: const Locale('fr'));
    expect(find.textContaining(_employeeId), findsNothing);
    expect(find.byKey(const ValueKey('training-result-create')), findsNothing);
    expect(find.text('Vous ne pouvez pas lire ce résultat ni effectuer cette action.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('invite is ineligible for result creation even with attendance capability', (tester) async {
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _resultsPath) {
        return _json({'results': [], 'capabilities': _capabilities(attendance: true)}, 200);
      }
      return _json({'error': 'unexpected_route'}, 404);
    });
    await _mount(tester, client, locale: const Locale('fr'), registrationStatus: 'invited');
    expect(find.text('Un résultat exige une inscription ou une confirmation.'), findsOneWidget);
    expect(find.byKey(const ValueKey('training-result-create')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('unchanged result edit retry after transport failure reuses the operation ID', (tester) async {
    final patches = <http.Request>[];
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _resultsPath) {
        return _json({
          'results': [_resultRow()],
          'capabilities': _capabilities(attendance: true),
        }, 200);
      }
      if (request.method == 'PATCH' && request.url.path ==
          '/v1/companies/$_companyId/training/results/$_resultId/follow-up') {
        patches.add(request);
        if (patches.length == 1) throw http.ClientException('synthetic network loss');
        return _json({}, 200);
      }
      return _json({'error': 'unexpected_route'}, 404);
    });

    await _mount(tester, client);
    Future<void> saveSameFollowUp() async {
      await tester.tap(find.byKey(const ValueKey('training-result-edit-follow-up')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('training-result-edit-follow-up-text')),
        '{"note":"Synthetic plaintext follow-up"}',
      );
      await tester.enterText(
        find.byKey(const ValueKey('training-result-edit-follow-up-due')),
        '2027-01-15',
      );
      await tester.tap(find.byKey(const ValueKey('training-result-edit-follow-up-save')));
      await tester.pumpAndSettle();
    }
    await saveSameFollowUp();
    expect(patches, hasLength(1));
    expect(find.text('The result could not be loaded or saved.'), findsOneWidget);
    await saveSameFollowUp();
    expect(patches, hasLength(2));
    expect(patches.last.headers['if-match'], '7');
    expect(patches.last.headers['x-operation-id'], patches.first.headers['x-operation-id']);
    expect(jsonDecode(patches.last.body), jsonDecode(patches.first.body));
    expect(tester.takeException(), isNull);
  });

  testWidgets('stale result edit reloads version and retries with a fresh operation ID', (tester) async {
    final patches = <http.Request>[];
    var reads = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _resultsPath) {
        reads++;
        return _json({
          'results': [_resultRow(version: reads == 1 ? 7 : 8)],
          'capabilities': _capabilities(attendance: true),
        }, 200);
      }
      if (request.method == 'PATCH' && request.url.path ==
          '/v1/companies/$_companyId/training/results/$_resultId/follow-up') {
        patches.add(request);
        if (patches.length == 1) return _json({'error': 'training_conflict'}, 409);
        return _json({}, 200);
      }
      return _json({'error': 'unexpected_route'}, 404);
    });

    await _mount(tester, client);
    Future<void> saveCurrentFollowUp() async {
      await tester.tap(find.byKey(const ValueKey('training-result-edit-follow-up')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('training-result-edit-follow-up-save')));
      await tester.pumpAndSettle();
    }
    await saveCurrentFollowUp();
    expect(patches, hasLength(1));
    expect(patches.first.headers['if-match'], '7');
    expect(find.text('The result changed or was reviewed. Refresh before retrying.'), findsOneWidget);
    expect(find.textContaining('Version 8'), findsOneWidget);
    await saveCurrentFollowUp();
    expect(patches, hasLength(2));
    expect(patches.last.headers['if-match'], '8');
    expect(patches.last.headers['x-operation-id'], isNot(patches.first.headers['x-operation-id']));
    expect(jsonDecode(patches.last.body), jsonDecode(patches.first.body));
    expect(tester.takeException(), isNull);
  });

  testWidgets('unchanged result creation retry after transport failure reuses operation ID', (tester) async {
    final posts = <http.Request>[];
    var reads = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _resultsPath) {
        reads++;
        return _json({
          'results': <Map<String, dynamic>>[],
          'capabilities': _capabilities(attendance: true),
        }, 200);
      }
      if (request.method == 'POST' && request.url.path ==
          '/v1/companies/$_companyId/training/registrations/$_registrationId/result') {
        posts.add(request);
        if (posts.length == 1) throw http.ClientException('synthetic network loss');
        return _json({}, 201);
      }
      return _json({'error': 'unexpected_route'}, 404);
    });

    await _mount(tester, client);
    Future<void> createSameResult() async {
      await tester.tap(find.byKey(const ValueKey('training-result-create')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('training-result-create-attendance')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Present').last);
      await tester.tap(find.byKey(const ValueKey('training-result-create-completion')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Completed').last);
      await tester.tap(find.byKey(const ValueKey('training-result-create-follow-up-status')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Not required').last);
      await tester.tap(find.byKey(const ValueKey('training-result-create-save')));
      await tester.pumpAndSettle();
    }
    await createSameResult();
    expect(posts, hasLength(1));
    expect(find.text('The result could not be loaded or saved.'), findsOneWidget);
    await createSameResult();
    expect(posts, hasLength(2));
    expect(posts.last.headers['x-operation-id'], posts.first.headers['x-operation-id']);
    expect(posts.last.headers.containsKey('if-match'), isFalse);
    expect(jsonDecode(posts.last.body), jsonDecode(posts.first.body));
    expect(reads, 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets('unchanged independent review retry after transport failure reuses operation ID', (tester) async {
    final patches = <http.Request>[];
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _resultsPath) {
        return _json({
          'results': [_resultRow()],
          'capabilities': _capabilities(review: true),
        }, 200);
      }
      if (request.method == 'PATCH' && request.url.path ==
          '/v1/companies/$_companyId/training/results/$_resultId/review') {
        patches.add(request);
        if (patches.length == 1) throw http.ClientException('synthetic network loss');
        return _json({}, 200);
      }
      return _json({'error': 'unexpected_route'}, 404);
    });

    await _mount(tester, client);
    Future<void> rejectSameResult() async {
      await tester.tap(find.byKey(const ValueKey('training-result-review')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('training-result-review-status')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Rejected').last);
      await tester.tap(find.byKey(const ValueKey('training-result-review-save')));
      await tester.pumpAndSettle();
    }
    await rejectSameResult();
    expect(patches, hasLength(1));
    expect(find.text('The result could not be loaded or saved.'), findsOneWidget);
    await rejectSameResult();
    expect(patches, hasLength(2));
    expect(patches.last.headers['if-match'], '7');
    expect(patches.last.headers['x-operation-id'], patches.first.headers['x-operation-id']);
    expect(jsonDecode(patches.last.body), {'status': 'rejected'});
    expect(tester.takeException(), isNull);
  });
}
