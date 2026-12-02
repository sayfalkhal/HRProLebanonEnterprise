import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/application/providers.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/l10n/generated/app_localizations.dart';
import 'package:hrpro_desktop/presentation/employee_directory.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _TransferSession extends SessionController {
  @override
  String? build() => 'employee-transfer-test-session';
}

const _company = Company('transfer-company', 'TR01', {
  'ar': 'شركة النقل',
  'en': 'Transfer test company',
  'fr': 'Société de transfert',
});

const _branchNorth = '10000000-0000-4000-a000-000000000011';
const _branchSouth = '10000000-0000-4000-a000-000000000012';
const _unitNorth = '20000000-0000-4000-a000-000000000011';
const _unitSouth = '20000000-0000-4000-a000-000000000012';
const _unitGlobal = '20000000-0000-4000-a000-000000000013';
const _hiddenUnit = '20000000-0000-4000-a000-000000000099';

http.Response _json(Object value, int status) => http.Response.bytes(
  utf8.encode(jsonEncode(value)),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

Map<String, dynamic> _employee(
  String id, {
  String status = 'active',
  int version = 3,
  String? branchId,
  String? unitId,
  bool canManage = true,
  bool canReadSensitive = true,
}) => {
  'id': id,
  'employee_no': id.toUpperCase(),
  'status': status,
  'hire_date': '2020-01-01',
  'version': version,
  'branch_id': branchId,
  'organization_unit_id': unitId,
  'personal': {'name_en': 'Employee $id'},
  'can_manage': canManage,
  'can_read_sensitive': canReadSensitive,
};

Map<String, dynamic> _branch(
  String id,
  String code,
  String name, {
  bool canManageEmployees = true,
  bool canReadSensitive = true,
  bool canCreateEmployee = true,
  bool archived = false,
}) => {
  'id': id,
  'code': code,
  'name_ar': name,
  'name_en': name,
  'name_fr': name,
  'version': 1,
  'archived': archived,
  'can_manage_employees': canManageEmployees,
  'can_read_sensitive': canReadSensitive,
  'can_create_employee': canCreateEmployee,
};

Map<String, dynamic> _unit(
  String id,
  String code,
  String name, {
  String? branchId,
  String? branchCode,
}) => {
  'id': id,
  'kind': 'department',
  'code': code,
  'name_ar': name,
  'name_en': name,
  'name_fr': name,
  'version': 1,
  'depth': 0,
  'parent_id': null,
  'parent_code': null,
  'branch_id': branchId,
  'branch_code': branchCode,
  'archived': false,
};

Map<String, dynamic> _directory({
  required List<Map<String, dynamic>> employees,
  List<Map<String, dynamic>> branches = const [],
  List<Map<String, dynamic>> units = const [],
  bool canManage = true,
}) => {
  'employees': employees,
  'branches': branches,
  'organization_units': units,
  'can_manage': canManage,
  'can_read_sensitive': canManage,
};

Future<void> _open(WidgetTester tester, MockClient client) async {
  addTearDown(client.close);
  await tester.binding.setSurfaceSize(const Size(1024, 768));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sessionProvider.overrideWith(_TransferSession.new),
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
        home: const EmployeeDirectoryPage(company: _company),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _openTransferMenu(WidgetTester tester, int index) async {
  await tester.tap(find.byType(PopupMenuButton<String>).at(index));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Transfer employee'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('unit-only transfer works when the company has no branches', (
    tester,
  ) async {
    Map<String, dynamic>? payload;
    Map<String, String>? headers;
    final client = MockClient((request) async {
      expect(
        request.headers['authorization'],
        'Bearer employee-transfer-test-session',
      );
      if (request.method == 'GET') {
        return _json(
          _directory(
            employees: [_employee('employee-unit-only')],
            units: [_unit(_unitGlobal, 'SHARED', 'Shared unit')],
          ),
          200,
        );
      }
      expect(request.method, 'PATCH');
      expect(
        request.url.path,
        '/v1/companies/${_company.id}/employees/employee-unit-only/transfer',
      );
      headers = request.headers;
      payload = jsonDecode(request.body) as Map<String, dynamic>;
      return _json({'employee': _employee('employee-unit-only', unitId: _unitGlobal)}, 200);
    });

    await _open(tester, client);
    await _openTransferMenu(tester, 0);
    expect(
      find.byKey(const ValueKey('employee-transfer-branch')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('employee-transfer-unit')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Shared unit · SHARED').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('employee-transfer-save')));
    await tester.pumpAndSettle();

    expect(payload, {
      'source_branch_id': null,
      'branch_id': null,
      'organization_unit_id': _unitGlobal,
    });
    expect(headers?['if-match'], '3');
    expect(headers?['x-operation-id'], matches(RegExp(r'^[0-9a-f-]{36}$')));
  });

  testWidgets('branch changes filter units and clear incompatible placement', (
    tester,
  ) async {
    Map<String, dynamic>? payload;
    final client = MockClient((request) async {
      if (request.method == 'GET') {
        return _json(
          _directory(
            employees: [
              _employee(
                'employee-filtered',
                branchId: _branchNorth,
                unitId: _unitNorth,
              ),
            ],
            branches: [
              _branch(_branchNorth, 'NORTH', 'North branch'),
              _branch(_branchSouth, 'SOUTH', 'South branch'),
            ],
            units: [
              _unit(
                _unitNorth,
                'N-HR',
                'North unit',
                branchId: _branchNorth,
                branchCode: 'NORTH',
              ),
              _unit(
                _unitSouth,
                'S-HR',
                'South unit',
                branchId: _branchSouth,
                branchCode: 'SOUTH',
              ),
              _unit(_unitGlobal, 'SHARED', 'Shared unit'),
            ],
          ),
          200,
        );
      }
      expect(request.method, 'PATCH');
      payload = jsonDecode(request.body) as Map<String, dynamic>;
      return _json({'employee': _employee('employee-filtered', unitId: _unitGlobal)}, 200);
    });

    await _open(tester, client);
    await _openTransferMenu(tester, 0);
    await tester.tap(find.byKey(const ValueKey('employee-transfer-branch')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('South branch · SOUTH').last);
    await tester.pumpAndSettle();

    final unitField = find.byKey(const ValueKey('employee-transfer-unit'));
    expect(
      find.descendant(of: unitField, matching: find.text('No unit')),
      findsOneWidget,
    );
    await tester.tap(unitField);
    await tester.pumpAndSettle();
    expect(find.text('South unit · S-HR'), findsOneWidget);
    expect(find.text('North unit · N-HR'), findsNothing);
    await tester.tap(find.text('South unit · S-HR'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('employee-transfer-branch')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('No branch').last);
    await tester.pumpAndSettle();
    await tester.tap(unitField);
    await tester.pumpAndSettle();
    expect(find.text('Shared unit · SHARED'), findsOneWidget);
    expect(find.text('South unit · S-HR'), findsNothing);
    await tester.tap(find.text('Shared unit · SHARED'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('employee-transfer-save')));
    await tester.pumpAndSettle();

    expect(payload, {
      'source_branch_id': _branchNorth,
      'branch_id': null,
      'organization_unit_id': _unitGlobal,
    });
  });

  testWidgets('branch changes preserve a hidden existing company-wide unit', (
    tester,
  ) async {
    Map<String, dynamic>? payload;
    final client = MockClient((request) async {
      if (request.method == 'GET') {
        return _json(
          _directory(
            employees: [
              _employee(
                'employee-hidden-unit',
                branchId: _branchNorth,
                unitId: _hiddenUnit,
              ),
            ],
            branches: [
              _branch(_branchNorth, 'NORTH', 'North branch'),
              _branch(_branchSouth, 'SOUTH', 'South branch'),
            ],
            units: [
              _unit(
                _unitNorth,
                'N-HR',
                'North unit',
                branchId: _branchNorth,
                branchCode: 'NORTH',
              ),
              _unit(
                _unitSouth,
                'S-HR',
                'South unit',
                branchId: _branchSouth,
                branchCode: 'SOUTH',
              ),
            ],
          ),
          200,
        );
      }
      expect(request.method, 'PATCH');
      payload = jsonDecode(request.body) as Map<String, dynamic>;
      return _json(
        {
          'employee': _employee(
            'employee-hidden-unit',
            branchId: _branchSouth,
            unitId: _hiddenUnit,
            version: 4,
          ),
        },
        200,
      );
    });

    await _open(tester, client);
    await _openTransferMenu(tester, 0);
    await tester.tap(find.byKey(const ValueKey('employee-transfer-branch')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('South branch · SOUTH').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('employee-transfer-save')));
    await tester.pumpAndSettle();

    expect(payload, {
      'source_branch_id': _branchNorth,
      'branch_id': _branchSouth,
      'organization_unit_id': _hiddenUnit,
    });
  });

  testWidgets('terminated and read-only employees cannot be transferred', (
    tester,
  ) async {
    final client = MockClient((request) async {
      expect(request.method, 'GET');
      return _json(
        _directory(
          employees: [
            _employee('employee-active'),
            _employee('employee-terminated', status: 'terminated'),
          ],
          branches: [_branch(_branchNorth, 'NORTH', 'North branch')],
        ),
        200,
      );
    });
    await _open(tester, client);

    await tester.tap(find.byType(PopupMenuButton<String>).at(0));
    await tester.pumpAndSettle();
    expect(find.text('Transfer employee'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.byType(PopupMenuButton<String>).last);
    await tester.pumpAndSettle();
    expect(find.text('Transfer employee'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    final readerClient = MockClient((request) async {
      expect(request.method, 'GET');
      return _json(
        _directory(
          employees: [
            _employee(
              'employee-read-only',
              canManage: false,
              canReadSensitive: false,
            ),
          ],
          branches: [_branch(_branchNorth, 'NORTH', 'North branch')],
          canManage: false,
        ),
        200,
      );
    });
    await _open(tester, readerClient);
    await tester.tap(find.byType(PopupMenuButton<String>).last);
    await tester.pumpAndSettle();
    expect(find.text('Transfer employee'), findsNothing);
  });

  testWidgets('branch-only transfer choices exclude unmanageable targets', (
    tester,
  ) async {
    final client = MockClient((request) async {
      expect(request.method, 'GET');
      return _json(
        _directory(
          employees: [
            _employee(
              'employee-branch-only',
              branchId: _branchNorth,
              canManage: true,
              canReadSensitive: false,
            ),
          ],
          branches: [
            _branch(_branchNorth, 'NORTH', 'North branch'),
            _branch(_branchSouth, 'SOUTH', 'South branch'),
            _branch(
              '10000000-0000-4000-a000-000000000013',
              'WEST',
              'West branch',
              canManageEmployees: false,
              canReadSensitive: false,
              canCreateEmployee: false,
            ),
            _branch(
              '10000000-0000-4000-a000-000000000014',
              'OLD',
              'Archived branch',
              archived: true,
            ),
          ],
          canManage: false,
        ),
        200,
      );
    });
    await _open(tester, client);
    await _openTransferMenu(tester, 0);
    await tester.tap(find.byKey(const ValueKey('employee-transfer-branch')));
    await tester.pumpAndSettle();
    expect(find.text('North branch · NORTH'), findsOneWidget);
    expect(find.text('South branch · SOUTH'), findsOneWidget);
    expect(find.text('West branch · WEST'), findsNothing);
    expect(find.text('Archived branch · OLD'), findsNothing);
    expect(find.text('No branch'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('forbidden transfer refreshes directory and reports denial', (
    tester,
  ) async {
    var directoryReads = 0;
    var transferAttempts = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET') {
        directoryReads++;
        return _json(
          _directory(
            employees: [
              _employee(
                'employee-forbidden-transfer',
                version: 4,
                branchId: _branchNorth,
              ),
            ],
            branches: [
              _branch(_branchNorth, 'NORTH', 'North branch'),
              _branch(_branchSouth, 'SOUTH', 'South branch'),
            ],
          ),
          200,
        );
      }
      expect(request.method, 'PATCH');
      transferAttempts++;
      expect(
        (jsonDecode(request.body) as Map<String, dynamic>)['source_branch_id'],
        _branchNorth,
      );
      return _json({'error': 'forbidden'}, 403);
    });
    await _open(tester, client);
    await _openTransferMenu(tester, 0);
    await tester.tap(find.byKey(const ValueKey('employee-transfer-branch')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('South branch · SOUTH').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('employee-transfer-save')));
    await tester.pumpAndSettle();

    expect(transferAttempts, 1);
    expect(directoryReads, greaterThanOrEqualTo(2));
    expect(find.text('You do not have permission for this action.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('conflict refreshes the employee directory after transfer', (
    tester,
  ) async {
    var directoryReads = 0;
    Map<String, dynamic>? payload;
    Map<String, String>? headers;
    final client = MockClient((request) async {
      if (request.method == 'GET') {
        directoryReads++;
        return _json(
          _directory(
            employees: [
              _employee(
                'employee-conflict',
                version: 7,
                branchId: _branchNorth,
              ),
            ],
            branches: [
              _branch(_branchNorth, 'NORTH', 'North branch'),
              _branch(_branchSouth, 'SOUTH', 'South branch'),
            ],
          ),
          200,
        );
      }
      expect(request.method, 'PATCH');
      payload = jsonDecode(request.body) as Map<String, dynamic>;
      headers = request.headers;
      return _json({'error': 'employee_conflict'}, 409);
    });

    await _open(tester, client);
    await _openTransferMenu(tester, 0);
    await tester.tap(find.byKey(const ValueKey('employee-transfer-branch')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('South branch · SOUTH').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('employee-transfer-save')));
    await tester.pumpAndSettle();

    expect(payload, {
      'source_branch_id': _branchNorth,
      'branch_id': _branchSouth,
      'organization_unit_id': null,
    });
    expect(headers?['if-match'], '7');
    expect(headers?['x-operation-id'], matches(RegExp(r'^[0-9a-f-]{36}$')));
    expect(directoryReads, greaterThanOrEqualTo(2));
    expect(
      find.text('The employee or placement changed before the transfer.'),
      findsOneWidget,
    );
  });
}
