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

final class _TrainingLimitSession extends SessionController {
  @override
  String? build() => 'training-limit-validation-session';
}

const _companyId = '97000000-0000-4000-a000-000000000001';
const _providersPath = '/v1/companies/$_companyId/training/providers';
const _coursesPath = '/v1/companies/$_companyId/training/courses';
const _company = Company(
  _companyId,
  'TRAINING-LIMITS',
  {'ar': 'شركة تدريب', 'en': 'Training company', 'fr': 'Société formation'},
);

http.Response _json(Object body, [int status = 200]) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

Map<String, Object?> _capabilities() => {'can_manage': true};

Widget _app(http.Client client, Locale locale) => ProviderScope(
  overrides: [
    sessionProvider.overrideWith(_TrainingLimitSession.new),
    hostProvider.overrideWithValue(
      HostClient(
        Uri.parse('https://training-limit-validation.invalid'),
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

String _activeLabel(Locale locale) => switch (locale.languageCode) {
  'ar' => 'نشط',
  'fr' => 'Actif',
  _ => 'Active',
};

String _internalLabel(Locale locale) => switch (locale.languageCode) {
  'ar' => 'داخلي',
  'fr' => 'Interne',
  _ => 'Internal',
};

String _limitMessage(Locale locale, int limit) => switch (locale.languageCode) {
  'ar' => 'الحد الأقصى $limit حرفاً.',
  'fr' => 'Utilisez au plus $limit caractères.',
  _ => 'Use at most $limit characters.',
};

Future<void> _selectOption(
  WidgetTester tester,
  ValueKey<String> key,
  String label,
) async {
  final field = find.byKey(key);
  await tester.ensureVisible(field);
  await tester.tap(field);
  await tester.pumpAndSettle();
  await tester.tap(find.text(label).last);
  await tester.pumpAndSettle();
}

Future<void> _enter(
  WidgetTester tester,
  String key,
  String value,
) async {
  final field = find.byKey(ValueKey(key));
  await tester.ensureVisible(field);
  await tester.enterText(field, value);
}

Future<void> _openProvider(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('training-add-provider')));
  await tester.pumpAndSettle();
}

Future<void> _openCourse(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('training-courses-tab')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('training-add-course')));
  await tester.pumpAndSettle();
}

Future<void> _setProviderFields(
  WidgetTester tester,
  String ar,
  String en,
  String fr,
  Locale locale,
) async {
  await _enter(tester, 'training-provider-name-ar', ar);
  await _enter(tester, 'training-provider-name-en', en);
  await _enter(tester, 'training-provider-name-fr', fr);
  await _selectOption(
    tester,
    const ValueKey('training-provider-status'),
    _activeLabel(locale),
  );
}

Future<void> _setCourseFields(
  WidgetTester tester,
  String code,
  String name,
  String description,
  Locale locale,
) async {
  await _enter(tester, 'training-course-code', code);
  await _enter(tester, 'training-course-name-ar', name);
  await _enter(tester, 'training-course-name-en', name);
  await _enter(tester, 'training-course-name-fr', name);
  await _enter(tester, 'training-course-description-ar', description);
  await _enter(tester, 'training-course-description-en', description);
  await _enter(tester, 'training-course-description-fr', description);
  await _selectOption(
    tester,
    const ValueKey('training-course-type'),
    _internalLabel(locale),
  );
  await _selectOption(
    tester,
    const ValueKey('training-course-status'),
    _activeLabel(locale),
  );
}

Future<void> _saveForm(WidgetTester tester, String key) async {
  final save = find.byKey(ValueKey(key));
  await tester.ensureVisible(save);
  await tester.tap(save);
  await tester.pumpAndSettle();
}

void main() {
  for (final locale in const [Locale('ar'), Locale('en'), Locale('fr')]) {
    testWidgets(
      'provider name limit accepts 160 runes and localizes 161-rune feedback (${locale.languageCode}) (NOT RUN)',
      (tester) async {
        final providerPosts = <http.Request>[];
        var providerId = 0;
        final client = MockClient((request) async {
          if (request.method == 'GET' && request.url.path == _providersPath) {
            return _json({'providers': [], 'capabilities': _capabilities()});
          }
          if (request.method == 'GET' && request.url.path == _coursesPath) {
            return _json({'courses': [], 'capabilities': _capabilities()});
          }
          if (request.method == 'POST' && request.url.path == _providersPath) {
            providerPosts.add(request);
            return _json({'provider': {'id': 'provider-${++providerId}'}}, 201);
          }
          fail('Unexpected training catalog request ${request.method} ${request.url}');
        });
        addTearDown(client.close);

        await tester.pumpWidget(_app(client, locale));
        await tester.pumpAndSettle();
        final oneRune = String.fromCharCode(0x1f642);

        await _openProvider(tester);
        await _setProviderFields(
          tester,
          oneRune * 160,
          oneRune * 160,
          oneRune * 160,
          locale,
        );
        await _saveForm(tester, 'training-provider-save');
        expect(providerPosts, hasLength(1));
        final accepted = jsonDecode(providerPosts.single.body) as Map<String, dynamic>;
        expect((accepted['name_ar'] as String).runes.length, 160);
        expect((accepted['name_en'] as String).runes.length, 160);
        expect((accepted['name_fr'] as String).runes.length, 160);

        await _openProvider(tester);
        await _setProviderFields(
          tester,
          oneRune * 161,
          'Provider name',
          'Prestataire',
          locale,
        );
        await _saveForm(tester, 'training-provider-save');
        expect(find.text(_limitMessage(locale, 160)), findsOneWidget);
        expect(providerPosts, hasLength(1));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'course limits accept exact maxima and localize over-limit feedback (${locale.languageCode}) (NOT RUN)',
      (tester) async {
        final coursePosts = <http.Request>[];
        var courseId = 0;
        final client = MockClient((request) async {
          if (request.method == 'GET' && request.url.path == _providersPath) {
            return _json({'providers': [], 'capabilities': _capabilities()});
          }
          if (request.method == 'GET' && request.url.path == _coursesPath) {
            return _json({'courses': [], 'capabilities': _capabilities()});
          }
          if (request.method == 'POST' && request.url.path == _coursesPath) {
            coursePosts.add(request);
            return _json({'course': {'id': 'course-${++courseId}'}}, 201);
          }
          fail('Unexpected training catalog request ${request.method} ${request.url}');
        });
        addTearDown(client.close);

        await tester.pumpWidget(_app(client, locale));
        await tester.pumpAndSettle();
        final oneRune = String.fromCharCode(0x1f642);

        await _openCourse(tester);
        await _setCourseFields(
          tester,
          oneRune * 32,
          oneRune * 200,
          oneRune * 4000,
          locale,
        );
        await _saveForm(tester, 'training-course-save');
        expect(coursePosts, hasLength(1));
        final accepted = jsonDecode(coursePosts.single.body) as Map<String, dynamic>;
        expect((accepted['code'] as String).runes.length, 32);
        for (final key in ['name_ar', 'name_en', 'name_fr']) {
          expect((accepted[key] as String).runes.length, 200);
        }
        for (final key in ['description_ar', 'description_en', 'description_fr']) {
          expect((accepted[key] as String).runes.length, 4000);
        }

        await _openCourse(tester);
        await _setCourseFields(
          tester,
          oneRune * 33,
          oneRune * 201,
          oneRune * 4001,
          locale,
        );
        await _saveForm(tester, 'training-course-save');
        expect(find.text(_limitMessage(locale, 32)), findsOneWidget);
        expect(find.text(_limitMessage(locale, 200)), findsNWidgets(3));
        expect(find.text(_limitMessage(locale, 4000)), findsNWidgets(3));
        expect(coursePosts, hasLength(1));
        expect(tester.takeException(), isNull);
      },
    );
  }
}
