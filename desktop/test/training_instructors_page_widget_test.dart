import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/application/providers.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/l10n/generated/app_localizations.dart';
import 'package:hrpro_desktop/presentation/training_catalog_page.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

// Source-only widget cases. NOT RUN under the current execution gate.

class _TrainingInstructorSession extends SessionController {
  @override
  String? build() => 'training-instructor-test-session';
}

const _companyId = '97200000-0000-4000-a000-000000000001';
const _instructorId = '97200000-0000-4000-a000-000000000002';
const _providerId = '97200000-0000-4000-a000-000000000003';
const _providersPath = '/v1/companies/$_companyId/training/providers';
const _coursesPath = '/v1/companies/$_companyId/training/courses';
const _instructorsPath = '/v1/companies/$_companyId/training/instructors';

http.Response _json(Object value, int status) => http.Response.bytes(
  utf8.encode(jsonEncode(value)),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

const _company = Company(
  _companyId,
  'INSTRUCTOR-TEST',
  {'ar': 'شركة تدريب', 'en': 'Training company', 'fr': 'Société formation'},
);

Map<String, dynamic> _capabilities({
  bool read = false,
  bool manage = false,
  bool review = false,
  bool export = false,
}) => {
  'can_read': read,
  'can_manage': manage,
  'can_enroll': false,
  'can_record_attendance': false,
  'can_review': review,
  'can_export': export,
};

Map<String, dynamic> _provider() => {
  'id': _providerId,
  'name_ar': 'مزوّد',
  'name_en': 'Provider',
  'name_fr': 'Prestataire',
  'status': 'active',
  'version': 2,
  'created_at': '2026-12-05T00:00:00Z',
  'updated_at': '2026-12-05T00:00:00Z',
};

Map<String, dynamic> _instructor({
  String id = _instructorId,
  int version = 4,
  String status = 'active',
}) => {
  'id': id,
  'provider_id': _providerId,
  'name_ar': 'مدرب',
  'name_en': 'Instructor',
  'name_fr': 'Formateur',
  'status': status,
  'version': version,
  'created_at': '2026-12-05T00:00:00Z',
  'updated_at': '2026-12-05T00:00:00Z',
  'qualification': 'Must not be shown',
  'credential_number': 'must-not-be-shown',
};

Widget _app(MockClient client, {Locale locale = const Locale('en')}) =>
    ProviderScope(
      overrides: [
        sessionProvider.overrideWith(_TrainingInstructorSession.new),
        hostProvider.overrideWithValue(
          HostClient(
            Uri.parse('https://training-instructors-test.invalid'),
            client,
            allowLoopbackHttp: false,
          ),
        ),
      ],
      child: MaterialApp(
        locale: locale,
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: const TrainingCatalogPage(company: _company),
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
  await tester.tap(find.byKey(const ValueKey('training-instructors-tab')));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('read-only localized instructor list hides mutations and extra profile fields', (tester) async {
    final requests = <http.Request>[];
    final client = MockClient((request) async {
      requests.add(request);
      if (request.method == 'GET' && request.url.path == _providersPath) {
        return _json({
          'providers': [_provider()],
          'capabilities': _capabilities(read: true),
        }, 200);
      }
      if (request.method == 'GET' && request.url.path == _coursesPath) {
        return _json({'courses': [], 'capabilities': _capabilities(read: true)}, 200);
      }
      if (request.method == 'GET' && request.url.path == _instructorsPath) {
        return _json({
          'instructors': [_instructor()],
          'capabilities': _capabilities(read: true),
        }, 200);
      }
      return _json({'error': 'unexpected_route'}, 404);
    });

    await _mount(tester, client, locale: const Locale('fr'));
    expect(find.text('Formateurs'), findsOneWidget);
    expect(find.text('Formateur'), findsOneWidget);
    expect(find.text('Actif'), findsOneWidget);
    expect(find.text('Prestataire'), findsWidgets);
    expect(find.text('Must not be shown'), findsNothing);
    expect(find.text('must-not-be-shown'), findsNothing);
    expect(find.byKey(const ValueKey('training-instructor-add')), findsNothing);
    expect(find.byKey(const ValueKey('training-instructor-edit-$_instructorId')), findsNothing);
    expect(requests.any((request) => request.url.path == _instructorsPath), isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('unknown instructor status uses a localized fallback', (tester) async {
    for (final (locale, label) in [
      (const Locale('ar'), 'حالة غير متاحة'),
      (const Locale('en'), 'Status unavailable'),
      (const Locale('fr'), 'Statut indisponible'),
    ]) {
      final client = MockClient((request) async {
        if (request.method == 'GET' && request.url.path == _providersPath) {
          return _json({'providers': [], 'capabilities': _capabilities(read: true)}, 200);
        }
        if (request.method == 'GET' && request.url.path == _coursesPath) {
          return _json({'courses': [], 'capabilities': _capabilities(read: true)}, 200);
        }
        if (request.method == 'GET' && request.url.path == _instructorsPath) {
          return _json({
            'instructors': [_instructor(status: 'future_state')],
            'capabilities': _capabilities(read: true),
          }, 200);
        }
        return _json({'error': 'unexpected_route'}, 404);
      });

      await _mount(tester, client, locale: locale);
      expect(find.textContaining(label), findsOneWidget);
      expect(find.textContaining('future_state'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('known active and archived instructor statuses keep localized labels', (tester) async {
    for (final (locale, activeLabel, archivedLabel) in [
      (const Locale('ar'), 'نشط', 'مؤرشف'),
      (const Locale('en'), 'Active', 'Archived'),
      (const Locale('fr'), 'Actif', 'Archivé'),
    ]) {
      final client = MockClient((request) async {
        if (request.method == 'GET' && request.url.path == _providersPath) {
          return _json({'providers': [], 'capabilities': _capabilities(read: true)}, 200);
        }
        if (request.method == 'GET' && request.url.path == _coursesPath) {
          return _json({'courses': [], 'capabilities': _capabilities(read: true)}, 200);
        }
        if (request.method == 'GET' && request.url.path == _instructorsPath) {
          return _json({
            'instructors': [
              _instructor(status: 'active'),
              _instructor(
                id: '97200000-0000-4000-a000-000000000004',
                status: 'archived',
              ),
            ],
            'capabilities': _capabilities(read: true),
          }, 200);
        }
        return _json({'error': 'unexpected_route'}, 404);
      });
      addTearDown(client.close);

      await _mount(tester, client, locale: locale);
      expect(find.textContaining(activeLabel), findsOneWidget);
      expect(find.textContaining(archivedLabel), findsOneWidget);
      expect(find.textContaining('active'), findsNothing);
      expect(find.textContaining('archived'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('review-only catalog access can read instructors but cannot edit them', (tester) async {
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _providersPath) {
        return _json({'providers': [], 'capabilities': _capabilities(review: true)}, 200);
      }
      if (request.method == 'GET' && request.url.path == _coursesPath) {
        return _json({'courses': [], 'capabilities': _capabilities(review: true)}, 200);
      }
      if (request.method == 'GET' && request.url.path == _instructorsPath) {
        return _json({
          'instructors': [_instructor()],
          'capabilities': _capabilities(review: true),
        }, 200);
      }
      return _json({'error': 'unexpected_route'}, 404);
    });
    await _mount(tester, client);
    expect(find.byKey(const ValueKey('training-instructor-$_instructorId')), findsOneWidget);
    expect(find.byKey(const ValueKey('training-instructor-add')), findsNothing);
    expect(find.byKey(const ValueKey('training-instructor-edit-$_instructorId')), findsNothing);
  });

  testWidgets('manage capability creates with nullable provider and exact required payload', (tester) async {
    http.Request? post;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _providersPath) {
        return _json({'providers': [_provider()], 'capabilities': _capabilities(manage: true)}, 200);
      }
      if (request.method == 'GET' && request.url.path == _coursesPath) {
        return _json({'courses': [], 'capabilities': _capabilities(manage: true)}, 200);
      }
      if (request.method == 'GET' && request.url.path == _instructorsPath) {
        return _json({'instructors': [], 'capabilities': _capabilities(manage: true)}, 200);
      }
      if (request.method == 'POST' && request.url.path == _instructorsPath) {
        post = request;
        return _json({'instructor': _instructor()}, 201);
      }
      return _json({'error': 'unexpected_route'}, 404);
    });

    await _mount(tester, client, locale: const Locale('ar'));
    await tester.tap(find.byKey(const ValueKey('training-instructor-add')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('training-instructor-name-ar')), 'مدرب');
    await tester.enterText(find.byKey(const ValueKey('training-instructor-name-en')), 'Instructor');
    await tester.enterText(find.byKey(const ValueKey('training-instructor-name-fr')), 'Formateur');
    await tester.tap(find.byKey(const ValueKey('training-instructor-save')));
    await tester.pumpAndSettle();
    expect(post, isNull);
    expect(find.text('الحالة المطلوبة'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('training-instructor-provider')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('بلا مزوّد').last);
    await tester.tap(find.byKey(const ValueKey('training-instructor-status')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('نشط').last);
    await tester.tap(find.byKey(const ValueKey('training-instructor-save')));
    await tester.pumpAndSettle();

    expect(post, isNotNull);
    expect(jsonDecode(post!.body), {
      'provider_id': null,
      'name_ar': 'مدرب',
      'name_en': 'Instructor',
      'name_fr': 'Formateur',
      'status': 'active',
    });
    expect(post!.headers['x-operation-id'], isNotEmpty);
    expect(post!.headers.containsKey('if-match'), isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('provider filter adds only provider_id to list query', (tester) async {
    final queries = <Map<String, String>>[];
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _providersPath) {
        return _json({'providers': [_provider()], 'capabilities': _capabilities(read: true)}, 200);
      }
      if (request.method == 'GET' && request.url.path == _coursesPath) {
        return _json({'courses': [], 'capabilities': _capabilities(read: true)}, 200);
      }
      if (request.method == 'GET' && request.url.path == _instructorsPath) {
        queries.add(request.url.queryParameters);
        return _json({'instructors': [], 'capabilities': _capabilities(read: true)}, 200);
      }
      return _json({'error': 'unexpected_route'}, 404);
    });

    await _mount(tester, client);
    await tester.tap(find.byKey(const ValueKey('training-instructor-provider-filter')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Provider').last);
    await tester.pumpAndSettle();
    expect(queries.first, isEmpty);
    expect(queries.last, {'provider_id': _providerId});
  });

  testWidgets('update uses server version, idempotency header, and exact patch fields', (tester) async {
    http.Request? patch;
    var reads = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _providersPath) {
        return _json({'providers': [_provider()], 'capabilities': _capabilities(manage: true)}, 200);
      }
      if (request.method == 'GET' && request.url.path == _coursesPath) {
        return _json({'courses': [], 'capabilities': _capabilities(manage: true)}, 200);
      }
      if (request.method == 'GET' && request.url.path == _instructorsPath) {
        reads++;
        return _json({'instructors': [_instructor()], 'capabilities': _capabilities(manage: true)}, 200);
      }
      if (request.method == 'PATCH' && request.url.path == '$_instructorsPath/$_instructorId') {
        patch = request;
        return _json({'instructor': _instructor(version: 5)}, 200);
      }
      return _json({'error': 'unexpected_route'}, 404);
    });

    await _mount(tester, client, locale: const Locale('fr'));
    await tester.tap(find.byKey(const ValueKey('training-instructor-edit-$_instructorId')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('training-instructor-save')));
    await tester.pumpAndSettle();

    expect(patch, isNotNull);
    expect(patch!.headers['if-match'], '4');
    expect(patch!.headers['x-operation-id'], isNotEmpty);
    expect(jsonDecode(patch!.body), {
      'provider_id': _providerId,
      'name_ar': 'مدرب',
      'name_en': 'Instructor',
      'name_fr': 'Formateur',
      'status': 'active',
    });
    expect(reads, 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets('branch reader keeps instructor names when provider GET is forbidden', (tester) async {
    final requests = <http.Request>[];
    final client = MockClient((request) async {
      requests.add(request);
      if (request.method == 'GET' && request.url.path == _providersPath) {
        return _json({'error': 'forbidden'}, 403);
      }
      if (request.method == 'GET' && request.url.path == _coursesPath) {
        return _json({'error': 'forbidden'}, 403);
      }
      if (request.method == 'GET' && request.url.path == _instructorsPath) {
        return _json({
          'instructors': [_instructor()],
          'capabilities': _capabilities(read: true),
        }, 200);
      }
      return _json({'error': 'unexpected_route'}, 404);
    });

    await _mount(tester, client, locale: const Locale('en'));
    expect(find.text('Instructor'), findsOneWidget);
    expect(find.text('Provider choices are unavailable; the instructor list remains available.'), findsOneWidget);
    expect(find.byKey(const ValueKey('training-instructor-add')), findsNothing);
    expect(find.byKey(const ValueKey('training-instructor-edit-$_instructorId')), findsNothing);
    final filteredReadsBefore = requests.where((request) =>
      request.url.path == _instructorsPath && request.url.queryParameters.isNotEmpty).length;
    await tester.tap(find.byKey(const ValueKey('training-instructor-provider-filter')));
    await tester.pumpAndSettle();
    final filteredReadsAfter = requests.where((request) =>
      request.url.path == _instructorsPath && request.url.queryParameters.isNotEmpty).length;
    expect(filteredReadsAfter, filteredReadsBefore);
    expect(tester.takeException(), isNull);
  });

  testWidgets('instructor initial loading, load error, retry and empty state are explicit', (tester) async {
    final firstInstructorRead = Completer<http.Response>();
    var instructorReads = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _providersPath) {
        return _json({'providers': [], 'capabilities': _capabilities(read: true)}, 200);
      }
      if (request.method == 'GET' && request.url.path == _coursesPath) {
        return _json({'courses': [], 'capabilities': _capabilities(read: true)}, 200);
      }
      if (request.method == 'GET' && request.url.path == _instructorsPath) {
        instructorReads++;
        if (instructorReads == 1) return firstInstructorRead.future;
        return _json({'instructors': [], 'capabilities': _capabilities(read: true)}, 200);
      }
      return _json({'error': 'unexpected_route'}, 404);
    });
    addTearDown(client.close);
    await tester.pumpWidget(_app(client));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('training-instructors-tab')));
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    firstInstructorRead.complete(_json({'error': 'unavailable'}, 503));
    await tester.pumpAndSettle();
    expect(find.text('The instructor catalog could not be loaded or saved.'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
    expect(find.text('No instructors are in this scope.'), findsNothing);

    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(instructorReads, 2);
    expect(find.text('No instructors are in this scope.'), findsOneWidget);
    expect(find.text('The instructor catalog could not be loaded or saved.'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('unchanged instructor create retry after transport failure reuses operation ID', (tester) async {
    final postRequests = <http.Request>[];
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _providersPath) {
        return _json({'providers': [], 'capabilities': _capabilities(manage: true)}, 200);
      }
      if (request.method == 'GET' && request.url.path == _coursesPath) {
        return _json({'courses': [], 'capabilities': _capabilities(manage: true)}, 200);
      }
      if (request.method == 'GET' && request.url.path == _instructorsPath) {
        return _json({'instructors': [], 'capabilities': _capabilities(manage: true)}, 200);
      }
      if (request.method == 'POST' && request.url.path == _instructorsPath) {
        postRequests.add(request);
        if (postRequests.length == 1) throw http.ClientException('synthetic network loss');
        return _json({'instructor': _instructor()}, 201);
      }
      return _json({'error': 'unexpected_route'}, 404);
    });

    await _mount(tester, client);
    Future<void> submitUnchangedDraft() async {
      await tester.tap(find.byKey(const ValueKey('training-instructor-add')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('training-instructor-name-ar')), 'مدرب');
      await tester.enterText(find.byKey(const ValueKey('training-instructor-name-en')), 'Instructor');
      await tester.enterText(find.byKey(const ValueKey('training-instructor-name-fr')), 'Formateur');
      await tester.tap(find.byKey(const ValueKey('training-instructor-status')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Active').last);
      await tester.tap(find.byKey(const ValueKey('training-instructor-save')));
      await tester.pumpAndSettle();
    }
    await submitUnchangedDraft();
    expect(postRequests, hasLength(1));
    expect(find.text('The instructor catalog could not be loaded or saved.'), findsOneWidget);
    await submitUnchangedDraft();
    expect(postRequests, hasLength(2));
    expect(postRequests[0].headers['x-operation-id'], isNotEmpty);
    expect(postRequests[1].headers['x-operation-id'], postRequests[0].headers['x-operation-id']);
    expect(jsonDecode(postRequests[1].body), jsonDecode(postRequests[0].body));
    expect(tester.takeException(), isNull);
  });

  testWidgets('stale instructor update refreshes version and rotates operation ID', (tester) async {
    final patchRequests = <http.Request>[];
    var reads = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _providersPath) {
        return _json({'providers': [_provider()], 'capabilities': _capabilities(manage: true)}, 200);
      }
      if (request.method == 'GET' && request.url.path == _coursesPath) {
        return _json({'courses': [], 'capabilities': _capabilities(manage: true)}, 200);
      }
      if (request.method == 'GET' && request.url.path == _instructorsPath) {
        reads++;
        return _json({'instructors': [_instructor(version: reads == 1 ? 4 : 5)], 'capabilities': _capabilities(manage: true)}, 200);
      }
      if (request.method == 'PATCH' && request.url.path == '$_instructorsPath/$_instructorId') {
        patchRequests.add(request);
        if (patchRequests.length == 1) return _json({'error': 'training_conflict'}, 409);
        return _json({'instructor': _instructor(version: 6)}, 200);
      }
      return _json({'error': 'unexpected_route'}, 404);
    });

    await _mount(tester, client);
    Future<void> saveUnchangedInstructor() async {
      await tester.tap(find.byKey(const ValueKey('training-instructor-edit-$_instructorId')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('training-instructor-save')));
      await tester.pumpAndSettle();
    }
    await saveUnchangedInstructor();
    expect(patchRequests, hasLength(1));
    expect(patchRequests.first.headers['if-match'], '4');
    expect(find.text('The instructor changed. Refresh the list before retrying.'), findsOneWidget);
    expect(find.textContaining('Version 5'), findsOneWidget);
    await saveUnchangedInstructor();
    expect(patchRequests, hasLength(2));
    expect(patchRequests.last.headers['if-match'], '5');
    expect(patchRequests.last.headers['x-operation-id'], isNot(patchRequests.first.headers['x-operation-id']));
    expect(jsonDecode(patchRequests.last.body), jsonDecode(patchRequests.first.body));
    expect(tester.takeException(), isNull);
  });
}
