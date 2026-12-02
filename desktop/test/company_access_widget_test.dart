import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/application/providers.dart';
import 'package:hrpro_desktop/data/branch_record.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/l10n/generated/app_localizations.dart';
import 'package:hrpro_desktop/presentation/company_access.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _CompanyAccessSession extends SessionController {
  @override
  String? build() => 'company-access-test-session';
}

http.Response _response(Map<String, dynamic> body, int status) =>
    http.Response.bytes(
      utf8.encode(jsonEncode(body)),
      status,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

void main() {
  const company = Company('company-access-company', 'AC01', {
    'ar': 'شركة اختبار',
    'en': 'Access test company',
    'fr': 'Société test accès',
  });

  testWidgets('manager can change roles for an enabled company member', (
    tester,
  ) async {
    Map<String, dynamic>? savedBody;
    Map<String, String>? savedHeaders;
    final client = MockClient((request) async {
      expect(
        request.headers['authorization'],
        'Bearer company-access-test-session',
      );
      if (request.method == 'GET' && request.url.path.endsWith('/roles')) {
        return _response({
          'can_manage': true,
          'roles': [
            {
              'role_code': 'administrator',
              'title': 'Administrator',
              'permissions': ['company.manage'],
            },
            {
              'role_code': 'test_reader',
              'title': 'Reader',
              'permissions': ['company.read'],
            },
          ],
        }, 200);
      }
      if (request.method == 'GET' && request.url.path.endsWith('/members')) {
        return _response({
          'can_manage': true,
          'members': [
            {
              'user_id': 'member-enabled',
              'username': 'enabled.member',
              'disabled': false,
              'roles': ['test_reader'],
              'role_version': 3,
            },
            {
              'user_id': 'member-disabled',
              'username': 'disabled.member',
              'disabled': true,
              'roles': ['test_reader'],
              'role_version': 1,
            },
          ],
        }, 200);
      }
      expect(request.method, 'PUT');
      expect(
        request.url.path,
        '/v1/companies/${company.id}/members/member-enabled/roles',
      );
      savedHeaders = request.headers;
      savedBody = jsonDecode(request.body) as Map<String, dynamic>;
      return _response({
        'user_id': 'member-enabled',
        'roles': ['administrator', 'test_reader'],
        'role_version': 4,
      }, 200);
    });
    addTearDown(client.close);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_CompanyAccessSession.new),
          hostProvider.overrideWithValue(
            HostClient(
              Uri.parse('https://server200:8788'),
              client,
              allowLoopbackHttp: false,
            ),
          ),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: const CompanyAccessPage(company: company),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('company-access-page')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('company-access-edit-roles-member-enabled')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('company-access-edit-roles-member-disabled')),
      findsNothing,
    );

    await tester.tap(
      find.byKey(const ValueKey('company-access-edit-roles-member-enabled')),
    );
    await tester.pumpAndSettle();
    final administratorRole =
        find.byKey(const ValueKey('company-access-role-administrator'));
    expect(tester.widget<CheckboxListTile>(administratorRole).value, isFalse);
    await tester.tap(administratorRole);
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('company-access-save-roles')),
    );
    await tester.pumpAndSettle();

    expect(savedBody, {'roles': ['administrator', 'test_reader']});
    expect(savedHeaders?['if-match'], '3');
    expect(savedHeaders?['x-operation-id'], isNotEmpty);
    expect(find.text('Member roles saved.'), findsOneWidget);
  });

  testWidgets('edit controls stay hidden unless both reads allow management', (
    tester,
  ) async {
    final client = MockClient((request) async {
      if (request.method != 'GET') {
        fail('A read-only company access page must not submit role changes.');
      }
      if (request.url.path.endsWith('/roles')) {
        return _response({
          'can_manage': true,
          'roles': [
            {
              'role_code': 'test_reader',
              'title': 'Reader',
              'permissions': ['company.read'],
            },
          ],
        }, 200);
      }
      return _response({
        'can_manage': false,
        'members': [
          {
            'user_id': 'member-reader',
            'username': 'reader.member',
            'disabled': false,
            'roles': ['test_reader'],
            'role_version': 1,
          },
        ],
      }, 200);
    });
    addTearDown(client.close);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_CompanyAccessSession.new),
          hostProvider.overrideWithValue(
            HostClient(
              Uri.parse('https://server200:8788'),
              client,
              allowLoopbackHttp: false,
            ),
          ),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: const CompanyAccessPage(company: company),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('reader.member'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('company-access-edit-roles-member-reader')),
      findsNothing,
    );
  });
}
