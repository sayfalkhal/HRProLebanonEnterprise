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

class _LinkedProviderSession extends SessionController {
  @override
  String? build() => 'training-linked-provider-session';
}

const _companyId = '97000000-0000-4000-a000-000000000101';
const _providersPath = '/v1/companies/$_companyId/training/providers';
const _coursesPath = '/v1/companies/$_companyId/training/courses';
const _company = Company(
  _companyId,
  'TRAINING-LINKED-PROVIDER',
  {'ar': 'شركة تدريب', 'en': 'Training company', 'fr': 'Société formation'},
);

http.Response _json(Object value, int status) => http.Response.bytes(
  utf8.encode(jsonEncode(value)),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

Map<String, dynamic> _capabilities() => {
  'can_read': true,
  'can_manage': false,
  'can_enroll': false,
  'can_record_attendance': false,
  'can_review': false,
  'can_export': false,
};

Map<String, dynamic> _course() => {
  'id': 'course-linked-provider',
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
};

Map<String, dynamic> _provider() => {
  'id': 'provider-not-readable',
  'name_ar': 'مزوّد معروف',
  'name_en': 'Known provider',
  'name_fr': 'Prestataire connu',
  'status': 'active',
  'version': 1,
  'created_at': '2026-12-05T00:00:00Z',
  'updated_at': '2026-12-05T00:00:00Z',
};

Widget _app(MockClient client, Locale locale) => ProviderScope(
  overrides: [
    sessionProvider.overrideWith(_LinkedProviderSession.new),
    hostProvider.overrideWithValue(
      HostClient(
        Uri.parse('https://training-linked-provider-test.invalid'),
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

void main() {
  const locales = [
    (Locale('ar'), 'دورة مرتبطة', 'مزوّد مرتبط'),
    (Locale('en'), 'Linked course', 'Linked provider'),
    (Locale('fr'), 'Cours associé', 'Prestataire associé'),
  ];

  testWidgets(
    'linked provider remains represented when provider details are inaccessible (NOT RUN)',
    (tester) async {
      for (final (locale, courseName, linkedLabel) in locales) {
        final client = MockClient((request) async {
          if (request.method == 'GET' && request.url.path == _providersPath) {
            return _json({'error': 'forbidden'}, 403);
          }
          if (request.method == 'GET' && request.url.path == _coursesPath) {
            return _json({
              'courses': [_course()],
              'capabilities': _capabilities(),
            }, 200);
          }
          return _json({'error': 'not_found'}, 404);
        });
        addTearDown(client.close);

        await tester.pumpWidget(_app(client, locale));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('training-courses-tab')));
        await tester.pumpAndSettle();

        expect(find.textContaining(courseName), findsOneWidget);
        expect(find.textContaining(linkedLabel), findsOneWidget);
        expect(find.textContaining('provider-not-readable'), findsNothing);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      }
    },
  );

  testWidgets(
    'readable linked provider name takes precedence over the generic fallback (NOT RUN)',
    (tester) async {
      const locales = [
        (Locale('ar'), 'مزوّد معروف', 'مزوّد مرتبط'),
        (Locale('en'), 'Known provider', 'Linked provider'),
        (Locale('fr'), 'Prestataire connu', 'Prestataire associé'),
      ];

      for (final (locale, providerName, linkedLabel) in locales) {
        final client = MockClient((request) async {
          if (request.method == 'GET' && request.url.path == _providersPath) {
            return _json({
              'providers': [_provider()],
              'capabilities': _capabilities(),
            }, 200);
          }
          if (request.method == 'GET' && request.url.path == _coursesPath) {
            return _json({
              'courses': [_course()],
              'capabilities': _capabilities(),
            }, 200);
          }
          return _json({'error': 'not_found'}, 404);
        });
        addTearDown(client.close);

        await tester.pumpWidget(_app(client, locale));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('training-courses-tab')));
        await tester.pumpAndSettle();

        expect(find.textContaining(providerName), findsOneWidget);
        expect(find.textContaining(linkedLabel), findsNothing);
        expect(find.textContaining('provider-not-readable'), findsNothing);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      }
    },
  );
}
