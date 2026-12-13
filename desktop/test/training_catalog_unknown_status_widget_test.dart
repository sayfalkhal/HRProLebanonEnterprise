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

// Source-only widget regression coverage. NOT RUN.

class _TrainingCatalogStatusSession extends SessionController {
  @override
  String? build() => 'training-catalog-status-test-session';
}

const _companyId = '97200000-0000-4000-a000-000000000001';
const _knownProviderId = '97200000-0000-4000-a000-000000000002';
const _unknownProviderId = '97200000-0000-4000-a000-000000000003';
const _knownCourseId = '97200000-0000-4000-a000-000000000004';
const _unknownCourseId = '97200000-0000-4000-a000-000000000005';
const _providersPath = '/v1/companies/$_companyId/training/providers';
const _coursesPath = '/v1/companies/$_companyId/training/courses';

http.Response _json(Object value) => http.Response.bytes(
  utf8.encode(jsonEncode(value)),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

const _company = Company(
  _companyId,
  'TRAINING-STATUS-TEST',
  {'ar': 'شركة تدريب', 'en': 'Training company', 'fr': 'Société formation'},
);

Map<String, dynamic> _provider({required String id, required String status}) => {
  'id': id,
  'name_ar': 'مزود اصطناعي',
  'name_en': 'Synthetic provider',
  'name_fr': 'Prestataire synthétique',
  'status': status,
  'version': 1,
  'created_at': '2026-12-05T00:00:00Z',
  'updated_at': '2026-12-05T00:00:00Z',
};

Map<String, dynamic> _course({required String id, required String status}) => {
  'id': id,
  'provider_id': _knownProviderId,
  'code': null,
  'name_ar': 'دورة اصطناعية',
  'name_en': 'Synthetic course',
  'name_fr': 'Cours synthétique',
  'description_ar': null,
  'description_en': null,
  'description_fr': null,
  'training_type': null,
  'can_set_type': false,
  'status': status,
  'version': 1,
  'created_at': '2026-12-05T00:00:00Z',
  'updated_at': '2026-12-05T00:00:00Z',
};

Widget _app(MockClient client, Locale locale) => ProviderScope(
  overrides: [
    sessionProvider.overrideWith(_TrainingCatalogStatusSession.new),
    hostProvider.overrideWithValue(
      HostClient(
        Uri.parse('https://training-catalog-status-test.invalid'),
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
  testWidgets('unknown provider and course statuses use localized generic labels and preserve known labels',
      (tester) async {
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _providersPath) {
        return _json({
          'providers': [
            _provider(id: _knownProviderId, status: 'active'),
            _provider(id: _unknownProviderId, status: 'provider_future_status_9'),
          ],
          'capabilities': {'can_read': true, 'can_manage': false},
        });
      }
      if (request.method == 'GET' && request.url.path == _coursesPath) {
        return _json({
          'courses': [
            _course(id: _knownCourseId, status: 'archived'),
            _course(id: _unknownCourseId, status: 'course_future_status_8'),
          ],
          'capabilities': {'can_read': true, 'can_manage': false},
        });
      }
      return _json({'error': 'not_found'});
    });
    addTearDown(client.close);

    for (final locale in const [Locale('ar'), Locale('en'), Locale('fr')]) {
      await tester.pumpWidget(_app(client, locale));
      await tester.pumpAndSettle();
      final labels = switch (locale.languageCode) {
        'ar' => ('حالة غير متاحة', 'نشط', 'مؤرشف'),
        'fr' => ('Statut indisponible', 'Actif', 'Archivé'),
        _ => ('Status unavailable', 'Active', 'Archived'),
      };
      expect(find.text(labels.$1), findsOneWidget);
      expect(find.text(labels.$2), findsOneWidget);
      expect(find.textContaining('provider_future_status_9'), findsNothing);

      await tester.tap(find.byKey(const ValueKey('training-courses-tab')));
      await tester.pumpAndSettle();
      expect(find.textContaining(labels.$1), findsOneWidget);
      expect(find.textContaining(labels.$3), findsOneWidget);
      expect(find.textContaining('course_future_status_8'), findsNothing);
      expect(tester.takeException(), isNull);
    }
  });
}
