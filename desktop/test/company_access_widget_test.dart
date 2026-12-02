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

  Map<String, dynamic> companyRoles() => {
    'can_manage': true,
    'roles': [
      {
        'role_code': 'test_reader',
        'title': 'Reader',
        'permissions': ['company.read'],
      },
      {
        'role_code': 'test_approver',
        'title': 'Approver',
        'permissions': ['employee.manage'],
      },
    ],
  };

  Map<String, dynamic> companyMembers() => {
    'can_manage': true,
    'members': [
      {
        'user_id': 'member-enabled',
        'username': 'enabled.member',
        'disabled': false,
        'roles': ['test_reader'],
        'role_version': 1,
      },
      {
        'user_id': 'member-disabled',
        'username': 'disabled.member',
        'disabled': true,
        'roles': ['test_reader'],
        'role_version': 1,
      },
    ],
  };

  Map<String, dynamic> branchDirectory() => {
    'can_manage': true,
    'branches': [
      {
        'id': 'branch-a',
        'code': 'A01',
        'name_ar': 'فرع ألف',
        'name_en': 'Branch Alpha',
        'name_fr': 'Succursale Alpha',
        'version': 1,
        'archived': false,
      },
      {
        'id': 'branch-b',
        'code': 'B02',
        'name_ar': 'فرع باء',
        'name_en': 'Branch Beta',
        'name_fr': 'Succursale Beta',
        'version': 1,
        'archived': false,
      },
      {
        'id': 'branch-archived',
        'code': 'X03',
        'name_ar': 'فرع مؤرشف',
        'name_en': 'Archived Branch',
        'name_fr': 'Succursale archivée',
        'version': 1,
        'archived': true,
      },
    ],
  };

  Map<String, dynamic> branchAssignments(
    String branchId, {
    List<String> assignedRoles = const [],
    int version = 1,
  }) => {
    'branch_id': branchId,
    'can_manage': true,
    'assignments': [
      {
        'user_id': 'member-enabled',
        'username': 'enabled.member',
        'disabled': false,
        'roles': assignedRoles,
        'version': version,
      },
      {
        'user_id': 'member-disabled',
        'username': 'disabled.member',
        'disabled': true,
        'roles': ['test_reader'],
        'version': 1,
      },
    ],
    'roles': companyRoles()['roles'],
  };

  Widget accessPage(http.Client client) => ProviderScope(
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
  );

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

  testWidgets('branch role changes use only the selected branch endpoint', (
    tester,
  ) async {
    Map<String, dynamic>? savedBody;
    Map<String, String>? savedHeaders;
    var companyRoleWrites = 0;
    var branchReads = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path.endsWith('/roles')) {
        return _response(companyRoles(), 200);
      }
      if (request.method == 'GET' && request.url.path.endsWith('/members')) {
        return _response(companyMembers(), 200);
      }
      if (request.method == 'GET' && request.url.path.endsWith('/branches')) {
        return _response(branchDirectory(), 200);
      }
      if (request.method == 'GET' &&
          request.url.path.endsWith('/role-assignments')) {
        branchReads++;
        final branchId = request.url.path.split('/')[5];
        return _response(branchAssignments(branchId), 200);
      }
      if (request.method == 'PUT' && request.url.path.endsWith('/roles')) {
        if (request.url.path.contains('/members/member-enabled/roles')) {
          expect(request.url.path, contains('/branches/branch-a/'));
          savedHeaders = request.headers;
          savedBody = jsonDecode(request.body) as Map<String, dynamic>;
          return _response({
            'branch_id': 'branch-a',
            'user_id': 'member-enabled',
            'roles': ['test_approver'],
            'version': 2,
          }, 200);
        }
        companyRoleWrites++;
      }
      fail('Unexpected branch access request: ${request.method} ${request.url}');
    });
    addTearDown(client.close);
    await tester.binding.setSurfaceSize(const Size(1100, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(accessPage(client));
    await tester.pumpAndSettle();

    expect(branchReads, 1);
    expect(find.text('Branch Alpha · A01'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('branch-access-edit-roles-member-enabled')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('branch-access-edit-roles-member-disabled')),
      findsNothing,
    );
    final edit = find.byKey(
      const ValueKey('branch-access-edit-roles-member-enabled'),
    );
    await tester.ensureVisible(edit);
    await tester.tap(edit);
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('branch-access-role-test_approver')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('branch-access-save-roles')),
    );
    await tester.pumpAndSettle();

    expect(savedBody, {'roles': ['test_approver']});
    expect(savedHeaders?['if-match'], '1');
    expect(
      savedHeaders?['x-operation-id'],
      matches(RegExp(r'^[0-9a-f-]{36}$')),
    );
    expect(companyRoleWrites, 0);
    expect(find.text('Branch roles saved.'), findsOneWidget);
    final selector = find.byKey(
      const ValueKey('branch-access-branch-selector'),
    );
    await tester.ensureVisible(selector);
    await tester.tap(selector);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Branch Beta · B02').last);
    await tester.pumpAndSettle();
    expect(branchReads, 2);
    expect(
      find.byKey(const ValueKey('branch-access-edit-roles-member-enabled')),
      findsOneWidget,
    );
    expect(companyRoleWrites, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('branch assignment errors fail closed and can be retried', (
    tester,
  ) async {
    var branchReads = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path.endsWith('/roles')) {
        return _response(companyRoles(), 200);
      }
      if (request.method == 'GET' && request.url.path.endsWith('/members')) {
        return _response(companyMembers(), 200);
      }
      if (request.method == 'GET' && request.url.path.endsWith('/branches')) {
        return _response(branchDirectory(), 200);
      }
      if (request.method == 'GET' &&
          request.url.path.endsWith('/role-assignments')) {
        branchReads++;
        return branchReads == 1
            ? _response({'error': 'forbidden'}, 403)
            : _response(branchAssignments('branch-a'), 200);
      }
      fail('Unexpected branch access request: ${request.method} ${request.url}');
    });
    addTearDown(client.close);
    await tester.pumpWidget(accessPage(client));
    await tester.pumpAndSettle();

    expect(
      find.text('You do not have permission for this action.'),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('branch-access-member-member-enabled')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('branch-access-edit-roles-member-enabled')),
      findsNothing,
    );
    await tester.tap(find.byKey(const ValueKey('branch-access-retry')));
    await tester.pumpAndSettle();
    expect(branchReads, 2);
    expect(
      find.byKey(const ValueKey('branch-access-member-member-enabled')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('branch-access-edit-roles-member-enabled')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('branch role conflict reloads only the selected branch', (
    tester,
  ) async {
    var branchReads = 0;
    var companyRoleWrites = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path.endsWith('/roles')) {
        return _response(companyRoles(), 200);
      }
      if (request.method == 'GET' && request.url.path.endsWith('/members')) {
        return _response(companyMembers(), 200);
      }
      if (request.method == 'GET' && request.url.path.endsWith('/branches')) {
        return _response(branchDirectory(), 200);
      }
      if (request.method == 'GET' &&
          request.url.path.endsWith('/role-assignments')) {
        branchReads++;
        return _response(branchAssignments('branch-a'), 200);
      }
      if (request.method == 'PUT' && request.url.path.endsWith('/roles')) {
        if (request.url.path.contains('/branches/branch-a/')) {
          return _response({'error': 'role_assignment_conflict'}, 409);
        }
        companyRoleWrites++;
      }
      fail('Unexpected branch access request: ${request.method} ${request.url}');
    });
    addTearDown(client.close);
    await tester.binding.setSurfaceSize(const Size(1100, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(accessPage(client));
    await tester.pumpAndSettle();
    final edit = find.byKey(
      const ValueKey('branch-access-edit-roles-member-enabled'),
    );
    await tester.ensureVisible(edit);
    await tester.tap(edit);
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('branch-access-role-test_approver')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('branch-access-save-roles')),
    );
    await tester.pumpAndSettle();

    expect(branchReads, 2);
    expect(companyRoleWrites, 0);
    expect(
      find.text('This member’s roles for this branch changed. Refresh and try again.'),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('branch-access-member-member-enabled')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });
}
