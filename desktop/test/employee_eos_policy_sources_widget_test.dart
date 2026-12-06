import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/application/providers.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/l10n/generated/app_localizations.dart';
import 'package:hrpro_desktop/presentation/employee_eos_policy_sources_page.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

final class _EosSourcesSession extends SessionController {
  @override
  String? build() => 'eos-source-session';
}

http.Response _json(Object body, [int status = 200]) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

const _companyCanRead = Company('company-a', 'A', {
  'ar': 'شركة أ',
  'en': 'Company A',
  'fr': 'Société A',
}, canReadSensitive: true);

const _companyCanWrite = Company('company-a', 'A', {
  'ar': 'شركة أ',
  'en': 'Company A',
  'fr': 'Société A',
}, canReadSensitive: true, canManageEmployees: true);

const _companyManageOnly = Company('company-a', 'A', {
  'ar': 'شركة أ',
  'en': 'Company A',
  'fr': 'Société A',
}, canManageEmployees: true);

Widget _app(http.Client client, Widget home, {String locale = 'en'}) =>
    ProviderScope(
      overrides: [
        sessionProvider.overrideWith(_EosSourcesSession.new),
        hostProvider.overrideWithValue(
          HostClient(
            Uri.parse('https://server200:8788'),
            client,
            allowLoopbackHttp: false,
          ),
        ),
      ],
      child: MaterialApp(
        locale: Locale(locale),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: home,
      ),
    );

Map<String, Object?> _sourceRow({String verificationStatus = 'unverified'}) => {
  'id': '8fddc44d-8f8b-4b0f-a96b-c833890fcdcb',
  'source_version': 1,
  'source_title': 'Official gazette citation',
  'jurisdiction_reference': 'Jurisdiction citation 1',
  'source_reference': 'Public reference 1',
  'source_published_on': '2020-02-03',
  'effective_from': '2020-02-03',
  'effective_to': null,
  'content_sha256': List.filled(64, 'a').join(),
  'verification_status': verificationStatus,
  'created_by': 'e6414cb5-01ec-4c0a-9364-3b6fe5ef9292',
  'created_at': '2026-12-05T10:00:00Z',
};

void main() {
  testWidgets('source entry is sensitive-read gated and page is localized', (
    tester,
  ) async {
    final paths = <String>[];
    final client = MockClient((request) async {
      paths.add(request.url.path);
      expect(request.method, 'GET');
      return _json({'sources': [_sourceRow()]});
    });
    addTearDown(client.close);

    await tester.pumpWidget(
      _app(
        client,
        const Scaffold(
          body: Column(
            children: [
              EmployeeEosPolicySourcesEntry(
                company: Company('hidden', 'H', {'en': 'Hidden'}),
                width: 420,
              ),
              EmployeeEosPolicySourcesEntry(
                company: _companyCanRead,
                width: 420,
              ),
            ],
          ),
        ),
        locale: 'fr',
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Références des sources de fin de service'), findsOneWidget);
    expect(paths, isEmpty);
    await tester.tap(
      find.byKey(const ValueKey('dashboard-eos-policy-sources-entry')),
    );
    await tester.pumpAndSettle();

    expect(paths, ['/v1/companies/company-a/eos/policy-sources']);
    expect(find.text('Non vérifié'), findsOneWidget);
    expect(find.text('Official gazette citation · v1'), findsOneWidget);
    expect(find.byKey(const ValueKey('eos-policy-source-append')), findsNothing);
    expect(
      find.textContaining('Chaque entrée est non vérifiée'),
      findsOneWidget,
    );
  });

  for (final (locale, label) in [
    ('ar', 'حالة تحقق غير معروفة'),
    ('en', 'Unknown verification status'),
    ('fr', 'Statut de vérification inconnu'),
  ]) {
    testWidgets('unknown server status is localized and hidden for $locale', (
      tester,
    ) async {
      const rawStatus = 'future_unverified_review_code';
      final client = MockClient((request) async {
        expect(request.method, 'GET');
        expect(request.url.path, '/v1/companies/company-a/eos/policy-sources');
        return _json({'sources': [_sourceRow(verificationStatus: rawStatus)]});
      });
      addTearDown(client.close);

      await tester.pumpWidget(
        _app(
          client,
          const EmployeeEosPolicySourcesPage(company: _companyCanRead),
          locale: locale,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text(label), findsOneWidget);
      expect(find.text(rawStatus), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  for (final (locale, statusLabel, receiptLabel) in [
    ('ar', 'حالة تحقق غير معروفة', 'سُجل المرجع بحالة تحقق غير معروفة. لم تُعتمد أي قاعدة.'),
    ('en', 'Unknown verification status', 'Source reference recorded with an unknown verification status. No rule was adopted.'),
    ('fr', 'Statut de vérification inconnu', 'Référence enregistrée avec un statut de vérification inconnu. Aucune règle n’a été adoptée.'),
  ]) {
    testWidgets('unknown append receipt status is localized for $locale', (
      tester,
    ) async {
      const rawStatus = 'future_unverified_review_code';
      final client = MockClient((request) async {
        if (request.method == 'GET') {
          return _json({'sources': [_sourceRow(verificationStatus: rawStatus)]});
        }
        expect(request.method, 'POST');
        return _json({
          'source': {
            'id': _sourceRow()['id'],
            'source_version': 2,
            'verification_status': rawStatus,
            'created_by': _sourceRow()['created_by'],
            'created_at': _sourceRow()['created_at'],
          },
        }, 201);
      });
      addTearDown(client.close);

      await tester.pumpWidget(
        _app(
          client,
          const EmployeeEosPolicySourcesPage(company: _companyCanWrite),
          locale: locale,
        ),
      );
      await tester.pumpAndSettle();

      Future<void> enter(String key, String value) async {
        final field = find.byKey(ValueKey(key));
        await tester.ensureVisible(field);
        await tester.enterText(field, value);
      }

      await enter('eos-source-title', 'Synthetic source title');
      await enter('eos-source-jurisdiction', 'Synthetic jurisdiction');
      await enter('eos-source-reference', 'Synthetic public citation');
      await enter('eos-source-effective-from', '2020-01-01');
      final append = find.byKey(const ValueKey('eos-policy-source-append'));
      await tester.ensureVisible(append);
      await tester.tap(append);
      await tester.pumpAndSettle();

      await tester.ensureVisible(
        find.byKey(ValueKey('eos-policy-source-${_sourceRow()['id']}')),
      );
      expect(find.text(statusLabel), findsOneWidget);
      expect(find.text(receiptLabel), findsOneWidget);
      expect(find.text(rawStatus), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('read-sensitive without manage can view sources but cannot append', (
    tester,
  ) async {
    final client = MockClient((request) async {
      expect(request.method, 'GET');
      expect(request.url.path, '/v1/companies/company-a/eos/policy-sources');
      return _json({'sources': []});
    });
    addTearDown(client.close);

    await tester.pumpWidget(
      _app(
        client,
        const EmployeeEosPolicySourcesPage(company: _companyCanRead),
        locale: 'ar',
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('سجل مراجع ومواعيد النفاذ؛ غير معتمد كقاعدة.'), findsOneWidget);
    expect(find.text('لا توجد مراجع مسجلة.'), findsOneWidget);
    expect(find.byKey(const ValueKey('eos-policy-source-append')), findsNothing);
  });

  testWidgets('manage without sensitive access cannot load or append sources', (
    tester,
  ) async {
    var requests = 0;
    final client = MockClient((request) async {
      requests++;
      return _json({'sources': []});
    });
    addTearDown(client.close);

    await tester.pumpWidget(
      _app(
        client,
        const EmployeeEosPolicySourcesPage(company: _companyManageOnly),
      ),
    );
    await tester.pumpAndSettle();

    expect(requests, 0);
    expect(
      find.text('You cannot read this company’s source register.'),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('eos-policy-source-append')), findsNothing);
  });

  testWidgets('manager appends only exact source metadata and reloads unverified row', (
    tester,
  ) async {
    final requests = <http.Request>[];
    final operationIds = <String>[];
    var getCount = 0;
    var postCount = 0;
    final client = MockClient((request) async {
      requests.add(request);
      if (request.method == 'GET') {
        getCount++;
        return _json({'sources': getCount == 1 ? [] : [_sourceRow()]});
      }
      expect(request.method, 'POST');
      expect(request.url.path, '/v1/companies/company-a/eos/policy-sources');
      expect(request.url.queryParameters, isEmpty);
      operationIds.add(request.headers['x-operation-id']!);
      expect(
        request.headers['x-operation-id'],
        matches(RegExp(r'^[0-9a-f-]{36}$')),
      );
      expect(jsonDecode(request.body), {
        'source_title': 'Official gazette citation',
        'jurisdiction_reference': 'Jurisdiction citation 1',
        'source_reference': 'Public reference 1',
        'source_published_on': '2020-02-03',
        'effective_from': '2020-02-03',
        'effective_to': null,
        'content_sha256': List.filled(64, 'a').join(),
      });
      postCount++;
      if (postCount == 1) throw http.ClientException('synthetic response loss');
      return _json({
        'source': {
          'id': _sourceRow()['id'],
          'source_version': 1,
          'verification_status': 'unverified',
          'created_by': 'e6414cb5-01ec-4c0a-9364-3b6fe5ef9292',
          'created_at': '2026-12-05T10:00:00Z',
        },
      }, 201);
    });
    addTearDown(client.close);

    await tester.pumpWidget(
      _app(
        client,
        const EmployeeEosPolicySourcesPage(company: _companyCanWrite),
      ),
    );
    await tester.pumpAndSettle();

    Future<void> enter(String key, String value) async {
      final field = find.byKey(ValueKey(key));
      await tester.ensureVisible(field);
      await tester.enterText(field, value);
    }

    await enter('eos-source-title', 'Official gazette citation');
    await enter('eos-source-jurisdiction', 'Jurisdiction citation 1');
    await enter('eos-source-reference', 'Public reference 1');
    await enter('eos-source-published-on', '2020-02-03');
    await enter('eos-source-effective-from', '2020-02-03');
    await enter('eos-source-content-hash', List.filled(64, 'a').join());
    final append = find.byKey(const ValueKey('eos-policy-source-append'));
    await tester.ensureVisible(append);
    await tester.tap(append);
    await tester.pumpAndSettle();

    expect(requests.map((request) => request.method), ['GET', 'POST']);
    expect(
      find.text('Could not load the source register or record the reference.'),
      findsOneWidget,
    );
    expect(tester.widget<TextFormField>(find.byKey(const ValueKey('eos-source-title'))).controller!.text,
      'Official gazette citation');
    await tester.ensureVisible(append);
    await tester.tap(append);
    await tester.pumpAndSettle();

    expect(requests.map((request) => request.method), ['GET', 'POST', 'POST', 'GET']);
    expect(operationIds, hasLength(2));
    expect(operationIds[0], operationIds[1]);
    expect(find.text('Unverified'), findsOneWidget);
    expect(find.text('Official gazette citation · v1'), findsOneWidget);
    expect(find.textContaining('No rule was adopted.'), findsOneWidget);
  });
}
