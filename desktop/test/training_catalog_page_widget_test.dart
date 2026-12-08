import 'dart:convert';
import 'dart:io';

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

Future<void> _submitProvider(
  WidgetTester tester, {
  required String name,
}) async {
  await tester.tap(find.byKey(const ValueKey('training-add-provider')));
  await tester.pumpAndSettle();
  await tester.enterText(find.byKey(const ValueKey('training-provider-name-ar')), 'مزود $name');
  await tester.enterText(find.byKey(const ValueKey('training-provider-name-en')), 'Provider $name');
  await tester.enterText(find.byKey(const ValueKey('training-provider-name-fr')), 'Prestataire $name');
  await tester.tap(find.byKey(const ValueKey('training-provider-status')));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Active').last);
  await tester.tap(find.byKey(const ValueKey('training-provider-save')));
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

  testWidgets('enroll-only capability does not grant provider or course list access', (tester) async {
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _providersPath) {
        return _json({
          'providers': [
            {
              'id': 'provider-enroll',
              'name_ar': 'مزوّد التسجيل',
              'name_en': 'Enrollment provider',
              'name_fr': 'Prestataire inscription',
              'status': 'active',
              'version': 1,
              'created_at': '2026-12-05T00:00:00Z',
              'updated_at': '2026-12-05T00:00:00Z',
            },
          ],
          'capabilities': _capabilities(enroll: true),
        }, 200);
      }
      if (request.method == 'GET' && request.url.path == _coursesPath) {
        return _json({
          'courses': [
            {
              'id': 'course-enroll',
              'provider_id': 'provider-enroll',
              'code': null,
              'name_ar': 'دورة التسجيل',
              'name_en': 'Enrollment course',
              'name_fr': 'Cours inscription',
              'description_ar': null,
              'description_en': null,
              'description_fr': null,
              'status': 'active',
              'version': 1,
              'created_at': '2026-12-05T00:00:00Z',
              'updated_at': '2026-12-05T00:00:00Z',
            },
          ],
          'capabilities': _capabilities(enroll: true),
        }, 200);
      }
      return _json({'error': 'not_found'}, 404);
    });

    await _mount(tester, client);
    expect(find.text('You cannot read the provider list.'), findsOneWidget);
    expect(find.text('Enrollment provider'), findsNothing);
    expect(find.byKey(const ValueKey('training-add-provider')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('training-courses-tab')));
    await tester.pumpAndSettle();
    expect(find.text('You cannot read the course list.'), findsOneWidget);
    expect(find.text('Enrollment course'), findsNothing);
    expect(find.byKey(const ValueKey('training-add-course')), findsNothing);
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

  testWidgets('course list preserves linked-provider fact when provider details are unavailable', (tester) async {
    for (final (locale, courseName, label) in [
      (const Locale('ar'), 'دورة مرتبطة', 'مزوّد مرتبط'),
      (const Locale('en'), 'Linked course', 'Linked provider'),
      (const Locale('fr'), 'Cours associé', 'Prestataire associé'),
    ]) {
      final client = MockClient((request) async {
        if (request.method == 'GET' && request.url.path == _providersPath) {
          return _json({'error': 'forbidden'}, 403);
        }
        if (request.method == 'GET' && request.url.path == _coursesPath) {
          return _json({
            'courses': [
              {
                'id': 'course-with-linked-provider',
                'provider_id': 'provider-not-readable',
                'code': null,
                'name_ar': 'دورة مرتبطة',
                'name_en': 'Linked course',
                'name_fr': 'Cours associé',
                'description_ar': null,
                'description_en': null,
                'description_fr': null,
                'status': 'active',
                'version': 1,
                'created_at': '2026-12-05T00:00:00Z',
                'updated_at': '2026-12-05T00:00:00Z',
              },
            ],
            'capabilities': _capabilities(read: true),
          }, 200);
        }
        return _json({'error': 'not_found'}, 404);
      });

      await _mount(tester, client, locale: locale);
      await tester.tap(find.byKey(const ValueKey('training-courses-tab')));
      await tester.pumpAndSettle();
      expect(find.textContaining(courseName), findsOneWidget);
      expect(find.textContaining(label), findsOneWidget);
      expect(find.textContaining('provider-not-readable'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('provider form labels are localized in Arabic, English, and French', (tester) async {
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _providersPath) {
        return _json({'providers': [], 'capabilities': _capabilities(manage: true)}, 200);
      }
      if (request.method == 'GET' && request.url.path == _coursesPath) {
        return _json({'courses': [], 'capabilities': _capabilities(manage: true)}, 200);
      }
      return _json({'error': 'not_found'}, 404);
    });

    for (final locale in const [Locale('ar'), Locale('en'), Locale('fr')]) {
      await tester.pumpWidget(_app(client, locale: locale));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('training-add-provider')));
      await tester.pumpAndSettle();
      final labels = switch (locale.languageCode) {
        'ar' => ['الاسم بالعربية', 'الاسم بالإنجليزية', 'الاسم بالفرنسية'],
        'fr' => ['Nom en arabe', 'Nom en anglais', 'Nom en français'],
        _ => ['Arabic name', 'English name', 'French name'],
      };
      for (final label in labels) {
        expect(find.text(label), findsOneWidget);
      }
      await tester.tap(find.text(locale.languageCode == 'ar' ? 'إلغاء' : locale.languageCode == 'fr' ? 'Annuler' : 'Cancel'));
      await tester.pumpAndSettle();
    }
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

  testWidgets('unchanged retry reuses its operation ID and changed payload rotates it', (tester) async {
    final operationIds = <String?>[];
    var posts = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _providersPath) {
        return _json({'providers': [], 'capabilities': _capabilities(manage: true)}, 200);
      }
      if (request.method == 'GET' && request.url.path == _coursesPath) {
        return _json({'courses': [], 'capabilities': _capabilities(manage: true)}, 200);
      }
      if (request.method == 'POST' && request.url.path == _providersPath) {
        posts++;
        operationIds.add(request.headers['x-operation-id']);
        if (posts == 1) throw const SocketException('synthetic response lost');
        return _json({'provider': {'id': 'provider-created'}}, 201);
      }
      return _json({'error': 'not_found'}, 404);
    });

    await _mount(tester, client);
    await _submitProvider(tester, name: 'Retry');
    expect(find.text('The training catalog could not be loaded or saved.'), findsOneWidget);
    await _submitProvider(tester, name: 'Retry');
    await _submitProvider(tester, name: 'Changed');

    expect(posts, 3);
    expect(operationIds, hasLength(3));
    expect(operationIds.first, isNotEmpty);
    expect(operationIds[1], operationIds.first);
    expect(operationIds[2], isNot(operationIds[1]));
  });

  testWidgets('course form requires status and type and sends nullable fields explicitly', (tester) async {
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
    expect(find.text('نوع التدريب مطلوب.'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('training-course-status')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('مسودة').last);
    await tester.tap(find.byKey(const ValueKey('training-course-save')));
    await tester.pumpAndSettle();
    expect(post, isNull);
    expect(find.text('نوع التدريب مطلوب.'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('training-course-type')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('داخلي').last);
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
      'training_type': 'internal',
      'status': 'draft',
    });
    expect(post!.headers['x-operation-id'], isNotEmpty);
    expect(post!.headers.containsKey('if-match'), isFalse);
  });

  testWidgets('course type selector offers only localized approved values', (tester) async {
    for (final (locale, label, options, cancel) in [
      (const Locale('ar'), 'نوع التدريب المطلوب', ['داخلي', 'خارجي', 'أخرى'], 'إلغاء'),
      (const Locale('en'), 'Required training type', ['Internal', 'External', 'Other'], 'Cancel'),
      (const Locale('fr'), 'Type de formation obligatoire', ['Interne', 'Externe', 'Autre'], 'Annuler'),
    ]) {
      final client = MockClient((request) async {
        if (request.method == 'GET' && request.url.path == _providersPath) {
          return _json({'providers': [], 'capabilities': _capabilities(manage: true)}, 200);
        }
        if (request.method == 'GET' && request.url.path == _coursesPath) {
          return _json({'courses': [], 'capabilities': _capabilities(manage: true)}, 200);
        }
        return _json({'error': 'not_found'}, 404);
      });

      await _mount(tester, client, locale: locale);
      await tester.tap(find.byKey(const ValueKey('training-courses-tab')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('training-add-course')));
      await tester.pumpAndSettle();
      expect(find.text(label), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('training-course-type')));
      await tester.pumpAndSettle();
      for (final option in options) {
        expect(find.text(option), findsOneWidget);
      }
      await tester.tap(find.text(cancel));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('set-type-once dialog is localized and limited to the approved type enum', (tester) async {
    for (final (locale, title, options) in [
      (const Locale('ar'), 'تحديد نوع التدريب لمرة واحدة', ['داخلي', 'خارجي', 'أخرى']),
      (const Locale('en'), 'Set training type once', ['Internal', 'External', 'Other']),
      (const Locale('fr'), 'Définir le type de formation une seule fois', ['Interne', 'Externe', 'Autre']),
    ]) {
      final client = MockClient((request) async {
        if (request.method == 'GET' && request.url.path == _providersPath) {
          return _json({'providers': [], 'capabilities': _capabilities(manage: true)}, 200);
        }
        if (request.method == 'GET' && request.url.path == _coursesPath) {
          return _json({
            'courses': [
              {
                'id': 'legacy-course',
                'provider_id': null,
                'code': null,
                'name_ar': 'دورة قديمة',
                'name_en': 'Legacy course',
                'name_fr': 'Ancien cours',
                'description_ar': null,
                'description_en': null,
                'description_fr': null,
                'training_type': null,
                'can_set_type': true,
                'status': 'active',
                'version': 3,
                'created_at': '2026-12-01T00:00:00Z',
                'updated_at': '2026-12-01T00:00:00Z',
              },
            ],
            'capabilities': _capabilities(manage: true),
          }, 200);
        }
        return _json({'error': 'not_found'}, 404);
      });

      await _mount(tester, client, locale: locale);
      await tester.tap(find.byKey(const ValueKey('training-courses-tab')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('training-course-set-type-legacy-course')));
      await tester.pumpAndSettle();
      expect(find.text(title), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('training-course-set-type-value')));
      await tester.pumpAndSettle();
      for (final option in options) {
        expect(find.text(option), findsOneWidget);
      }
      final cancel = switch (locale.languageCode) {
        'ar' => 'إلغاء',
        'fr' => 'Annuler',
        _ => 'Cancel',
      };
      await tester.tap(find.text(cancel));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('set-type-once uses only server eligible null-type course with version and operation ID', (tester) async {
    final requests = <http.Request>[];
    final client = MockClient((request) async {
      requests.add(request);
      if (request.method == 'GET' && request.url.path == _providersPath) {
        return _json({'providers': [], 'capabilities': _capabilities(manage: true)}, 200);
      }
      if (request.method == 'GET' && request.url.path == _coursesPath) {
        return _json({
          'courses': [
            {
              'id': 'course-old-unconfigured',
              'provider_id': null,
              'code': null,
              'name_ar': 'دورة قديمة',
              'name_en': 'Legacy unconfigured course',
              'name_fr': 'Ancien cours non configuré',
              'description_ar': null,
              'description_en': null,
              'description_fr': null,
              'training_type': null,
              'can_set_type': true,
              'status': 'active',
              'version': 4,
              'created_at': '2026-12-01T00:00:00Z',
              'updated_at': '2026-12-01T00:00:00Z',
            },
            {
              'id': 'course-has-history',
              'provider_id': null,
              'code': null,
              'name_ar': 'دورة مرتبطة',
              'name_en': 'Course with history',
              'name_fr': 'Cours avec historique',
              'description_ar': null,
              'description_en': null,
              'description_fr': null,
              'training_type': null,
              'can_set_type': false,
              'status': 'active',
              'version': 7,
              'created_at': '2026-12-01T00:00:00Z',
              'updated_at': '2026-12-01T00:00:00Z',
            },
            {
              'id': 'course-configured',
              'provider_id': null,
              'code': null,
              'name_ar': 'دورة خارجية',
              'name_en': 'External course',
              'name_fr': 'Cours externe',
              'description_ar': null,
              'description_en': null,
              'description_fr': null,
              'training_type': 'external',
              'can_set_type': false,
              'status': 'active',
              'version': 8,
              'created_at': '2026-12-01T00:00:00Z',
              'updated_at': '2026-12-01T00:00:00Z',
            },
          ],
          'capabilities': _capabilities(manage: true),
        }, 200);
      }
      if (request.method == 'PATCH' &&
          request.url.path == '$_coursesPath/course-old-unconfigured/type') {
        return _json({
          'course': {
            'id': 'course-old-unconfigured',
            'provider_id': null,
            'code': null,
            'name_ar': 'دورة قديمة',
            'name_en': 'Legacy unconfigured course',
            'name_fr': 'Ancien cours non configuré',
            'description_ar': null,
            'description_en': null,
            'description_fr': null,
            'training_type': 'other',
            'can_set_type': false,
            'status': 'active',
            'version': 5,
            'created_at': '2026-12-01T00:00:00Z',
            'updated_at': '2026-12-05T00:00:00Z',
          },
        }, 200);
      }
      return _json({'error': 'not_found'}, 404);
    });

    await _mount(tester, client);
    await tester.tap(find.byKey(const ValueKey('training-courses-tab')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('training-course-set-type-course-old-unconfigured')), findsOneWidget);
    expect(find.byKey(const ValueKey('training-course-set-type-course-has-history')), findsNothing);
    expect(find.byKey(const ValueKey('training-course-set-type-course-configured')), findsNothing);
    expect(find.text('Not configured'), findsNWidgets(2));
    expect(find.text('External'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('training-course-set-type-course-old-unconfigured')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('training-course-set-type-value')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Other').last);
    await tester.tap(find.byKey(const ValueKey('training-course-set-type-save')));
    await tester.pumpAndSettle();

    final patch = requests.singleWhere((request) => request.method == 'PATCH');
    expect(patch.url.path, '$_coursesPath/course-old-unconfigured/type');
    expect(patch.headers['if-match'], '4');
    expect(patch.headers['x-operation-id'], isNotEmpty);
    expect(jsonDecode(patch.body), {'training_type': 'other'});
  });
}
