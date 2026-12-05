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

// Source-only widget regressions. NOT RUN under the current execution gate.

class _TrainingCatalogSession extends SessionController {
  @override
  String? build() => 'training-catalog-test-session';
}

const _companyId = '97000000-0000-4000-a000-000000000001';
const _providersPath = '/v1/companies/$_companyId/training/providers';
const _coursesPath = '/v1/companies/$_companyId/training/courses';

http.Response _json(Object value, int status) => http.Response.bytes(
  utf8.encode(jsonEncode(value)),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

const _company = Company(
  _companyId,
  'TRAINING-TEST',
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

Widget _app(MockClient client, {Locale locale = const Locale('en')}) =>
    ProviderScope(
      overrides: [
        sessionProvider.overrideWith(_TrainingCatalogSession.new),
        hostProvider.overrideWithValue(
          HostClient(
            Uri.parse('https://training-catalog-test.invalid'),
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

Future<void> _mount(WidgetTester tester, MockClient client, {Locale locale = const Locale('en')}) async {
  addTearDown(client.close);
  await tester.pumpWidget(_app(client, locale: locale));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('manage-only training capability shows catalog and provider edit controls', (tester) async {
    final requests = <http.Request>[];
    final client = MockClient((request) async {
      requests.add(request);
      if (request.method == 'GET' && request.url.path == _providersPath) {
        return _json({
          'providers': [
            {
              'id': 'provider-id',
              'name_ar': 'مزوّد',
              'name_en': 'Provider',
              'name_fr': 'Prestataire',
              'status': 'active',
              'version': 2,
              'created_at': '2026-12-05T00:00:00Z',
              'updated_at': '2026-12-05T00:00:00Z',
            },
          ],
          'capabilities': _capabilities(manage: true),
        }, 200);
      }
      if (request.method == 'GET' && request.url.path == _coursesPath) {
        return _json({'courses': [], 'capabilities': _capabilities(manage: true)}, 200);
      }
      return _json({'error': 'not_found'}, 404);
    });

    await _mount(tester, client);
    expect(find.text('Provider'), findsOneWidget);
    expect(find.byKey(const ValueKey('training-provider-edit-provider-id')), findsOneWidget);
    expect(find.byKey(const ValueKey('training-add-provider')), findsOneWidget);
    expect(requests.map((request) => request.url.path), containsAll([_providersPath, _coursesPath]));
  });

  testWidgets('read-only catalog hides mutations and localizes provider statuses', (tester) async {
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _providersPath) {
        return _json({
          'providers': [
            {
              'id': 'provider-id',
              'name_ar': 'مزوّد',
              'name_en': 'Provider',
              'name_fr': 'Prestataire',
              'status': 'archived',
              'version': 1,
              'created_at': '2026-12-05T00:00:00Z',
              'updated_at': '2026-12-05T00:00:00Z',
            },
          ],
          'capabilities': _capabilities(read: true),
        }, 200);
      }
      if (request.method == 'GET' && request.url.path == _coursesPath) {
        return _json({'courses': [], 'capabilities': _capabilities(read: true)}, 200);
      }
      return _json({'error': 'not_found'}, 404);
    });

    await _mount(tester, client, locale: const Locale('fr'));
    expect(find.text('Prestataire'), findsOneWidget);
    expect(find.text('Archivé'), findsOneWidget);
    expect(find.byKey(const ValueKey('training-add-provider')), findsNothing);
    expect(find.byKey(const ValueKey('training-provider-edit-provider-id')), findsNothing);
  });

  testWidgets('provider create sends exact localized fields and operation header', (tester) async {
    http.Request? post;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _providersPath) {
        return _json({'providers': [], 'capabilities': _capabilities(manage: true)}, 200);
      }
      if (request.method == 'GET' && request.url.path == _coursesPath) {
        return _json({'courses': [], 'capabilities': _capabilities(manage: true)}, 200);
      }
      if (request.method == 'POST' && request.url.path == _providersPath) {
        post = request;
        return _json({'provider': {'id': 'provider-new'}}, 201);
      }
      return _json({'error': 'not_found'}, 404);
    });

    await _mount(tester, client);
    await tester.tap(find.byKey(const ValueKey('training-add-provider')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('training-provider-name-ar')), 'مركز التدريب');
    await tester.enterText(find.byKey(const ValueKey('training-provider-name-en')), 'Training center');
    await tester.enterText(find.byKey(const ValueKey('training-provider-name-fr')), 'Centre de formation');
    await tester.tap(find.byKey(const ValueKey('training-provider-status')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Active').last);
    await tester.tap(find.byKey(const ValueKey('training-provider-save')));
    await tester.pumpAndSettle();

    expect(post, isNotNull);
    expect(jsonDecode(post!.body), {
      'name_ar': 'مركز التدريب',
      'name_en': 'Training center',
      'name_fr': 'Centre de formation',
      'status': 'active',
    });
    expect(post!.headers['x-operation-id'], isNotEmpty);
    expect(post!.headers.containsKey('if-match'), isFalse);
  });

  testWidgets('provider edit pins the returned version with If-Match', (tester) async {
    http.Request? patch;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _providersPath) {
        return _json({
          'providers': [
            {
              'id': 'provider-id',
              'name_ar': 'مزوّد',
              'name_en': 'Provider',
              'name_fr': 'Prestataire',
              'status': 'active',
              'version': 7,
              'created_at': '2026-12-05T00:00:00Z',
              'updated_at': '2026-12-05T00:00:00Z',
            },
          ],
          'capabilities': _capabilities(manage: true),
        }, 200);
      }
      if (request.method == 'GET' && request.url.path == _coursesPath) {
        return _json({'courses': [], 'capabilities': _capabilities(manage: true)}, 200);
      }
      if (request.method == 'PATCH' && request.url.path == '$_providersPath/provider-id') {
        patch = request;
        return _json({'provider': {'id': 'provider-id'}}, 200);
      }
      return _json({'error': 'not_found'}, 404);
    });

    await _mount(tester, client);
    await tester.tap(find.byKey(const ValueKey('training-provider-edit-provider-id')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('training-provider-status')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Archived').last);
    await tester.tap(find.byKey(const ValueKey('training-provider-save')));
    await tester.pumpAndSettle();

    expect(patch, isNotNull);
    expect(patch!.headers['if-match'], '7');
    expect(patch!.headers['x-operation-id'], isNotEmpty);
    expect(jsonDecode(patch!.body), {
      'name_ar': 'مزوّد',
      'name_en': 'Provider',
      'name_fr': 'Prestataire',
      'status': 'archived',
    });
  });

  testWidgets('course form has no status default and sends nullable fields explicitly', (tester) async {
    http.Request? post;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _providersPath) {
        return _json({'providers': [], 'capabilities': _capabilities(manage: true)}, 200);
      }
      if (request.method == 'GET' && request.url.path == _coursesPath) {
        return _json({'courses': [], 'capabilities': _capabilities(manage: true)}, 200);
      }
      if (request.method == 'POST' && request.url.path == _coursesPath) {
        post = request;
        return _json({'course': {'id': 'course-new'}}, 201);
      }
      return _json({'error': 'not_found'}, 404);
    });

    await _mount(tester, client, locale: const Locale('ar'));
    await tester.tap(find.byKey(const ValueKey('training-courses-tab')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('training-add-course')));
    await tester.pumpAndSettle();
    expect(find.text('الحالة المطلوبة'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('training-course-name-ar')), 'الدورة');
    await tester.enterText(find.byKey(const ValueKey('training-course-name-en')), 'Course');
    await tester.enterText(find.byKey(const ValueKey('training-course-name-fr')), 'Cours');
    await tester.tap(find.byKey(const ValueKey('training-course-save')));
    await tester.pumpAndSettle();
    expect(post, isNull);
    expect(find.text('هذا الحقل مطلوب.'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('training-course-status')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('مسودة').last);
    await tester.tap(find.byKey(const ValueKey('training-course-save')));
    await tester.pumpAndSettle();

    expect(post, isNotNull);
    expect(jsonDecode(post!.body), {
      'provider_id': null,
      'code': null,
      'name_ar': 'الدورة',
      'name_en': 'Course',
      'name_fr': 'Cours',
      'description_ar': null,
      'description_en': null,
      'description_fr': null,
      'status': 'draft',
    });
    expect(post!.headers['x-operation-id'], isNotEmpty);
    expect(post!.headers.containsKey('if-match'), isFalse);
  });
}
