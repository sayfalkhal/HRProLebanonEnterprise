import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/application/providers.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/l10n/generated/app_localizations.dart';
import 'package:hrpro_desktop/presentation/company_dashboard.dart';
import 'package:hrpro_desktop/presentation/employee_identity_bindings_page.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

// Source-only widget cases. NOT RUN under the current execution gate.

class _IdentityBindingsSession extends SessionController {
  @override
  String? build() => 'synthetic-identity-session';
}

const _companyId = '98200000-0000-4000-a000-000000000001';
const _employeeId = '98200000-0000-4000-a000-000000000002';
const _userId = '98200000-0000-4000-a000-000000000003';
const _bindingId = '98200000-0000-4000-a000-000000000004';
const _password = 'SyntheticCurrentPassword!51';
const _listPath = '/v1/companies/$_companyId/identity-bindings';

http.Response _json(Object value, [int status = 200]) => http.Response.bytes(
  utf8.encode(jsonEncode(value)),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

const _company = Company(
  _companyId,
  'IDENTITY-TEST',
  {'ar': 'شركة اختبار', 'en': 'Identity test company', 'fr': 'Société test identité'},
);

Map<String, dynamic> _bindingRow({String status = 'active', int version = 1}) => {
  'id': _bindingId,
  'employee_id': _employeeId,
  'user_id': _userId,
  'status': status,
  'version': version,
  'created_at': '2026-12-05T16:00:00Z',
  'revoked_at': status == 'revoked' ? '2026-12-05T17:00:00Z' : null,
};

Widget _app(MockClient client, {Locale locale = const Locale('en')}) => ProviderScope(
  overrides: [
    sessionProvider.overrideWith(_IdentityBindingsSession.new),
    hostProvider.overrideWithValue(
      HostClient(
        Uri.parse('https://identity-bindings-test.invalid'),
        client,
        allowLoopbackHttp: false,
      ),
    ),
  ],
  child: MaterialApp(
    locale: locale,
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    home: EmployeeIdentityBindingsPage(company: _company),
  ),
);

Widget _dashboardApp(MockClient client, Company company) => ProviderScope(
  overrides: [
    sessionProvider.overrideWith(_IdentityBindingsSession.new),
    hostProvider.overrideWithValue(
      HostClient(
        Uri.parse('https://identity-bindings-test.invalid'),
        client,
        allowLoopbackHttp: false,
      ),
    ),
    dashboardProvider(company.id).overrideWith(
      (ref) async => const CompanyDashboard(
        employees: {'active': 1},
        branches: 0,
        organizationUnits: null,
        canReadEmployees: true,
        canReadBranches: false,
        canReadOrganization: false,
      ),
    ),
  ],
  child: MaterialApp(
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    home: CompanyDashboardPage(company: company),
  ),
);

Future<void> _mount(WidgetTester tester, MockClient client, {Locale locale = const Locale('en')}) async {
  addTearDown(client.close);
  await tester.pumpWidget(_app(client, locale: locale));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('identity bindings dashboard entry is company.manage gated', (tester) async {
    for (final canManage in [false, true]) {
      final client = MockClient((request) async => _json({'error': 'forbidden'}, 403));
      addTearDown(client.close);
      final company = Company(
        _companyId,
        'IDENTITY-TEST',
        const {'ar': 'شركة اختبار', 'en': 'Identity test company', 'fr': 'Société test identité'},
        canManage: canManage,
      );
      await tester.pumpWidget(_dashboardApp(client, company));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('dashboard-employee-identity-bindings')),
        canManage ? findsOneWidget : findsNothing,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('authorized binding list shows mapping identifiers but no credential material in AR/EN/FR', (tester) async {
    for (final (locale, title, employeeLabel, accountLabel, status) in [
      (const Locale('ar'), 'ربط حسابات الموظفين', 'معرف الموظف', 'معرف الحساب', 'نشط'),
      (const Locale('en'), 'Employee identity bindings', 'Employee ID', 'Account ID', 'Active'),
      (const Locale('fr'), 'Liens d’identité des employés', 'ID employé', 'ID du compte', 'Actif'),
    ]) {
      final client = MockClient((request) async {
        expect(request.method, 'GET');
        expect(request.url.path, _listPath);
        return _json({'bindings': [_bindingRow()]});
      });
      await _mount(tester, client, locale: locale);

      expect(find.text(title), findsOneWidget);
      expect(find.textContaining('$employeeLabel: $_employeeId'), findsOneWidget);
      expect(find.textContaining('$accountLabel: $_userId'), findsOneWidget);
      expect(find.textContaining(status), findsOneWidget);
      expect(find.text(_bindingId), findsNothing);
      expect(find.text(_password), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('binding form obscures and clears password and sends exact request', (tester) async {
    http.Request? put;
    var listReads = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _listPath) {
        listReads++;
        return _json({'bindings': listReads > 1 ? [_bindingRow()] : []});
      }
      if (request.method == 'PUT') {
        put = request;
        return _json({
          'id': _bindingId,
          'employee_id': _employeeId,
          'user_id': _userId,
          'status': 'active',
          'version': 1,
        }, 201);
      }
      return _json({'error': 'unexpected_route'}, 404);
    });
    await _mount(tester, client, locale: const Locale('fr'));

    await tester.tap(find.byKey(const ValueKey('employee-identity-binding-create')));
    await tester.pumpAndSettle();
    final passwordField = tester.widget<TextFormField>(
      find.byKey(const ValueKey('employee-identity-binding-password')),
    );
    expect(passwordField.obscureText, isTrue);
    await tester.enterText(find.byKey(const ValueKey('employee-identity-binding-employee-id')), _employeeId);
    await tester.enterText(find.byKey(const ValueKey('employee-identity-binding-user-id')), _userId);
    await tester.enterText(find.byKey(const ValueKey('employee-identity-binding-password')), _password);
    await tester.tap(find.byKey(const ValueKey('employee-identity-binding-submit')));
    await tester.pumpAndSettle();

    expect(put, isNotNull);
    expect(put!.url.path, '/v1/companies/$_companyId/employees/$_employeeId/identity-binding');
    expect(put!.headers['if-match'], '1');
    expect(put!.headers['x-operation-id'], isNotEmpty);
    expect(jsonDecode(put!.body), {'user_id': _userId, 'password': _password});
    expect(listReads, 2);
    expect(find.text('$_password'), findsNothing);
    expect(find.text(_password), findsNothing);
    expect(find.textContaining('ID employé'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('ambiguous bind retry reuses the operation ID and refreshes the list', (tester) async {
    final operationIds = <String?>[];
    var listReads = 0;
    var putCount = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _listPath) {
        listReads++;
        return _json({'bindings': listReads > 1 ? [_bindingRow()] : []});
      }
      if (request.method == 'PUT') {
        putCount++;
        operationIds.add(request.headers['x-operation-id']);
        if (putCount == 1) {
          throw const SocketException('synthetic ambiguous response loss');
        }
        return _json({
          'id': _bindingId,
          'employee_id': _employeeId,
          'user_id': _userId,
          'status': 'active',
          'version': 1,
        }, 200);
      }
      return _json({'error': 'unexpected_route'}, 404);
    });
    await _mount(tester, client);

    Future<void> submitSameBinding(String password) async {
      await tester.tap(find.byKey(const ValueKey('employee-identity-binding-create')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('employee-identity-binding-employee-id')),
        _employeeId,
      );
      await tester.enterText(
        find.byKey(const ValueKey('employee-identity-binding-user-id')),
        _userId,
      );
      await tester.enterText(
        find.byKey(const ValueKey('employee-identity-binding-password')),
        password,
      );
      await tester.tap(find.byKey(const ValueKey('employee-identity-binding-submit')));
      await tester.pumpAndSettle();
    }

    await submitSameBinding(_password);
    expect(putCount, 1);
    expect(operationIds.single, isNotEmpty);
    expect(find.text('Could not load or save identity bindings.'), findsOneWidget);
    expect(find.text(_password), findsNothing);
    expect(listReads, 1);

    const retryPassword = 'SyntheticCurrentPassword!52';
    await submitSameBinding(retryPassword);
    expect(putCount, 2);
    expect(operationIds.last, operationIds.first);
    expect(listReads, 2);
    expect(find.byKey(ValueKey('employee-identity-binding-$_bindingId')), findsOneWidget);
    expect(find.text('Could not load or save identity bindings.'), findsNothing);
    expect(find.text(_password), findsNothing);
    expect(find.text(retryPassword), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('revoke is obscured, version-bound, and refreshes revoked state', (tester) async {
    http.Request? revoke;
    var listReads = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _listPath) {
        listReads++;
        return _json({'bindings': [
          _bindingRow(status: listReads > 1 ? 'revoked' : 'active', version: listReads > 1 ? 2 : 1),
        ]});
      }
      if (request.method == 'POST') {
        revoke = request;
        return _json({'id': _bindingId, 'status': 'revoked', 'version': 2});
      }
      return _json({'error': 'unexpected_route'}, 404);
    });
    await _mount(tester, client);

    await tester.tap(find.byKey(ValueKey('employee-identity-binding-revoke-$_bindingId')));
    await tester.pumpAndSettle();
    final passwordField = tester.widget<TextFormField>(
      find.byKey(const ValueKey('employee-identity-binding-revoke-password')),
    );
    expect(passwordField.obscureText, isTrue);
    await tester.enterText(find.byKey(const ValueKey('employee-identity-binding-revoke-password')), _password);
    await tester.tap(find.byKey(const ValueKey('employee-identity-binding-revoke-submit')));
    await tester.pumpAndSettle();

    expect(revoke, isNotNull);
    expect(revoke!.url.path, '/v1/companies/$_companyId/identity-bindings/$_bindingId/revoke');
    expect(revoke!.headers['if-match'], '1');
    expect(revoke!.headers['x-operation-id'], isNotEmpty);
    expect(jsonDecode(revoke!.body), {'password': _password});
    expect(listReads, 2);
    expect(find.textContaining('Revoked'), findsOneWidget);
    expect(find.byKey(ValueKey('employee-identity-binding-revoke-$_bindingId')), findsNothing);
    expect(find.text(_password), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('reauthentication and forbidden errors do not echo server or credential material', (tester) async {
    final client = MockClient((request) async {
      if (request.method == 'GET') return _json({'bindings': []});
      return _json({
        'error': 'reauthentication_required',
        'message': 'PRIVATE_SERVER_ERROR_DO_NOT_RENDER',
      }, 401);
    });
    await _mount(tester, client);
    await tester.tap(find.byKey(const ValueKey('employee-identity-binding-create')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('employee-identity-binding-employee-id')), _employeeId);
    await tester.enterText(find.byKey(const ValueKey('employee-identity-binding-user-id')), _userId);
    await tester.enterText(find.byKey(const ValueKey('employee-identity-binding-password')), _password);
    await tester.tap(find.byKey(const ValueKey('employee-identity-binding-submit')));
    await tester.pumpAndSettle();

    expect(find.text('Re-authentication failed. Check the password for your signed-in account.'), findsOneWidget);
    expect(find.text(_password), findsNothing);
    expect(find.text('PRIVATE_SERVER_ERROR_DO_NOT_RENDER'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('forbidden list hides bindings and displays a generic localized error', (tester) async {
    final client = MockClient((request) async => _json({
      'error': 'forbidden',
      'debug': 'PRIVATE_EMPLOYEE_OR_ACCOUNT_DETAIL',
    }, 403));
    await _mount(tester, client, locale: const Locale('ar'));

    expect(find.text('تتطلب إدارة ربط الهوية صلاحية إدارة الشركة.'), findsOneWidget);
    expect(find.text(_employeeId), findsNothing);
    expect(find.text(_userId), findsNothing);
    expect(find.text('PRIVATE_EMPLOYEE_OR_ACCOUNT_DETAIL'), findsNothing);
    expect(find.byKey(const ValueKey('employee-identity-binding-create')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('list error can be retried into an authorized localized result', (tester) async {
    var reads = 0;
    final client = MockClient((request) async {
      expect(request.method, 'GET');
      expect(request.url.path, _listPath);
      reads++;
      if (reads == 1) {
        return _json({'error': 'temporarily_unavailable'}, 503);
      }
      return _json({'bindings': [_bindingRow()]});
    });
    await _mount(tester, client, locale: const Locale('fr'));

    expect(find.text('Impossible de charger ou d’enregistrer les liens d’identité.'), findsOneWidget);
    expect(find.text(_employeeId), findsNothing);
    await tester.tap(find.byKey(const ValueKey('employee-identity-binding-refresh')));
    await tester.pumpAndSettle();

    expect(reads, 2);
    expect(find.textContaining('ID employé: $_employeeId'), findsOneWidget);
    expect(find.text('Impossible de charger ou d’enregistrer les liens d’identité.'), findsNothing);
    expect(find.text(_password), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
