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

Map<String, dynamic> _instructor({int version = 4}) => {
  'id': _instructorId,
  'provider_id': _providerId,
  'name_ar': 'مدرب',
  'name_en': 'Instructor',
  'name_fr': 'Formateur',
  'status': 'active',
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
}
