import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/application/providers.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/l10n/generated/app_localizations.dart';
import 'package:hrpro_desktop/presentation/employee_disciplinary.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _DisciplinarySession extends SessionController {
  @override
  String? build() => 'disciplinary-test-session';
}

void main() {
  const company = Company('company-id', 'LB01', {
    'ar': 'شركة اختبار',
    'en': 'Test company',
    'fr': 'Société test',
  });
  const employee = EmployeeRecord(
    id: 'employee-id',
    employeeNo: 'EMP-TEST',
    status: 'active',
    hireDate: '2024-01-01',
    version: 8,
  );

  Map<String, dynamic> syntheticRecord({
    String status = 'open',
    int version = 1,
  }) => {
    'id': 'record-id',
    'record_type': 'conduct',
    'status': status,
    'recorded_on': '2032-09-01',
    'follow_up_on': null,
    'version': version,
    'details': {
      'summary': 'Synthetic confidential test note',
      'employee_response': 'Synthetic response',
      'management_notes': 'Synthetic management note',
      'action_recorded': 'Synthetic recorded action',
      'case_reference': 'SYNTH-CASE-01',
    },
  };

  Future<void> pumpDisciplinaryDialog(
    WidgetTester tester,
    http.Client client, {
    bool canManage = true,
    Locale locale = const Locale('en'),
  }) async {
    tester.view.physicalSize = const Size(1500, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_DisciplinarySession.new),
          hostProvider.overrideWithValue(
            HostClient(
              Uri.parse('https://server200:8788'),
              client,
              allowLoopbackHttp: false,
            ),
          ),
        ],
        child: MaterialApp(
          locale: locale,
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Scaffold(
            body: Center(
              child: Builder(
                builder: (context) => FilledButton(
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (_) => EmployeeDisciplinaryDialog(
                      company: company,
                      employee: employee,
                      canManage: canManage,
                    ),
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
  }

  Future<void> openAddForm(
    WidgetTester tester,
    http.Client client,
  ) async {
    await pumpDisciplinaryDialog(tester, client);
    await tester.tap(find.text('Add record'));
    await tester.pumpAndSettle();
  }

  testWidgets('records an internal note, closes it, and shows history', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1500, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    Map<String, dynamic>? sent;
    Map<String, dynamic>? record;
    var listLoads = 0;
    var closeCalls = 0;
    final client = MockClient((request) async {
      expect(
        request.headers['authorization'],
        'Bearer disciplinary-test-session',
      );
      if (request.method == 'GET' && request.url.path.endsWith('/history')) {
        expect(
          request.url.path,
          '/v1/companies/company-id/employees/employee-id/disciplinary/record-id/history',
        );
        return http.Response(
          jsonEncode({
            'history': [
              {
                'action': 'recorded',
                'version': 1,
                'occurred_at': '2032-09-01T10:00:00Z',
                'details': {'action': 'recorded'},
              },
              {
                'action': 'closed',
                'version': 2,
                'occurred_at': '2032-09-02T10:00:00Z',
                'details': {'action': 'closed'},
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'GET') {
        expect(
          request.url.path,
          '/v1/companies/company-id/employees/employee-id/disciplinary',
        );
        listLoads++;
        return http.Response(
          jsonEncode({
            'records': record == null ? [] : [record],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'POST') {
        expect(
          request.url.path,
          '/v1/companies/company-id/employees/employee-id/disciplinary',
        );
        expect(request.headers['if-match'], '8');
        sent = jsonDecode(request.body) as Map<String, dynamic>;
        record = {
          'id': 'record-id',
          'record_type': sent!['record_type'],
          'status': 'open',
          'recorded_on': sent!['recorded_on'],
          'follow_up_on': sent!['follow_up_on'],
          'version': 1,
          'created_at': '2032-09-01T10:00:00Z',
          'details': sent!['details'],
        };
        return http.Response(
          jsonEncode({'record': record}),
          201,
          headers: {'content-type': 'application/json'},
        );
      }
      expect(request.method, 'PATCH');
      expect(
        request.url.path,
        '/v1/companies/company-id/employees/employee-id/disciplinary/record-id/status',
      );
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      closeCalls++;
      expect(request.headers['if-match'], '1');
      expect(request.headers['x-operation-id'], isNotEmpty);
      expect(body['status'], 'closed');
      record = {
        ...record!,
        'status': 'closed',
        'version': 2,
        'details': {
          ...record!['details'] as Map<String, dynamic>,
          'closure_note': body['note'],
        },
      };
      return http.Response(
        jsonEncode({'record': record}),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    addTearDown(client.close);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_DisciplinarySession.new),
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
          home: Scaffold(
            body: Center(
              child: Builder(
                builder: (context) => FilledButton(
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (_) => const EmployeeDisciplinaryDialog(
                      company: company,
                      employee: employee,
                      canManage: true,
                    ),
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add record'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('does not create a payroll deduction'),
      findsOneWidget,
    );
    await tester.enterText(
      find.byType(TextFormField).at(2),
      'Synthetic internal note',
    );
    await tester.enterText(
      find.byType(TextFormField).at(3),
      'Synthetic employee response',
    );
    await tester.enterText(
      find.byType(TextFormField).at(4),
      'Synthetic management note',
    );
    await tester.enterText(find.byType(TextFormField).at(6), 'SYNTH-CASE-01');
    await tester.ensureVisible(find.text('Save record'));
    await tester.tap(find.text('Save record'));
    await tester.pumpAndSettle();

    expect(sent?['record_type'], 'other');
    expect(sent?['details']['summary'], 'Synthetic internal note');
    expect(
      sent?['details']['employee_response'],
      'Synthetic employee response',
    );
    expect(sent?['details']['management_notes'], 'Synthetic management note');
    expect(record?['status'], 'open');
    expect(listLoads, 2);

    await tester.tap(find.text('Close record'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextField).last,
      'Synthetic closure note',
    );
    await tester.tap(find.text('Close record').last);
    await tester.pumpAndSettle();
    expect(record?['status'], 'closed');
    expect(find.text('Closed'), findsOneWidget);
    expect(listLoads, 3, reason: 'Closing refreshes the employee record list.');
    expect(closeCalls, 1);

    await tester.tap(find.text('History'));
    await tester.pumpAndSettle();
    expect(find.text('Record added'), findsOneWidget);
    expect(find.text('Record closed'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('read-only mode can view history but cannot add or close', (
    tester,
  ) async {
    var historyLoads = 0;
    final record = syntheticRecord();
    final client = MockClient((request) async {
      if (request.url.path.endsWith('/history')) {
        historyLoads++;
        return http.Response(
          jsonEncode({
            'history': [
              {
                'action': 'recorded',
                'occurred_at': '2032-09-01T10:00:00Z',
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      expect(request.method, 'GET');
      expect(
        request.url.path,
        '/v1/companies/company-id/employees/employee-id/disciplinary',
      );
      return http.Response(
        jsonEncode({'records': [record]}),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    addTearDown(client.close);

    await pumpDisciplinaryDialog(tester, client, canManage: false);

    final addButton = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Add record'),
    );
    expect(addButton.onPressed, isNull);
    expect(find.text('Close record'), findsNothing);
    expect(find.text('History'), findsOneWidget);
    await tester.tap(find.text('History'));
    await tester.pumpAndSettle();
    expect(find.text('Record history'), findsOneWidget);
    expect(find.text('Record added'), findsOneWidget);
    expect(find.text('2032-09-01T10:00:00Z'), findsOneWidget);
    expect(historyLoads, 1);
  });

  void closeFailureCase(int statusCode, String caseName) {
    testWidgets('$caseName leaves the record open without retry', (
      tester,
    ) async {
      var listLoads = 0;
      var closeCalls = 0;
      final record = syntheticRecord();
      final client = MockClient((request) async {
        if (request.method == 'GET') {
          listLoads++;
          return http.Response(
            jsonEncode({'records': [record]}),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        expect(request.method, 'PATCH');
        expect(
          request.url.path,
          '/v1/companies/company-id/employees/employee-id/' +
              'disciplinary/record-id/status',
        );
        closeCalls++;
        expect(request.headers['if-match'], '1');
        expect(request.headers['x-operation-id'], isNotEmpty);
        return http.Response(
          jsonEncode({
            'error': statusCode == 409 ? 'version_conflict' : 'forbidden',
          }),
          statusCode,
          headers: {'content-type': 'application/json'},
        );
      });
      addTearDown(client.close);

      await pumpDisciplinaryDialog(tester, client);
      await tester.tap(find.text('Close record'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Close record').last);
      await tester.pumpAndSettle();

      expect(closeCalls, 1, reason: 'A failed mutation is not retried.');
      expect(
        listLoads,
        1,
        reason: 'A failed mutation does not reload the list.',
      );
      expect(record['status'], 'open');
      expect(find.text('Could not close the record.'), findsOneWidget);
      expect(find.text('Close record'), findsOneWidget);
      expect(
        find.descendant(of: find.byType(Chip), matching: find.text('Open')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  }

  closeFailureCase(409, 'a stale version conflict');
  closeFailureCase(403, 'a permission failure');

  testWidgets('Arabic closed status and history follow RTL direction', (
    tester,
  ) async {
    final record = syntheticRecord(status: 'closed', version: 2);
    final client = MockClient((request) async {
      if (request.url.path.endsWith('/history')) {
        return http.Response(
          jsonEncode({
            'history': [
              {
                'action': 'closed',
                'occurred_at': '2032-09-02T10:00:00Z',
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      expect(request.method, 'GET');
      return http.Response(
        jsonEncode({'records': [record]}),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    addTearDown(client.close);

    await pumpDisciplinaryDialog(
      tester,
      client,
      canManage: false,
      locale: const Locale('ar'),
    );

    expect(find.text('مغلق'), findsOneWidget);
    expect(
      Directionality.of(tester.element(find.text('مغلق'))),
      TextDirection.rtl,
    );
    await tester.tap(find.text('السجل'));
    await tester.pumpAndSettle();
    expect(find.text('سجل الحركات'), findsOneWidget);
    expect(find.text('أُغلق السجل'), findsOneWidget);
    expect(find.text('2032-09-02T10:00:00Z'), findsOneWidget);
  });

  testWidgets('required date and summary block saving until valid', (
    tester,
  ) async {
    var postCalls = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET') {
        return http.Response(
          jsonEncode({'records': []}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      postCalls++;
      return http.Response(
        jsonEncode({'record': syntheticRecord()}),
        201,
        headers: {'content-type': 'application/json'},
      );
    });
    addTearDown(client.close);

    await openAddForm(tester, client);
    await tester.enterText(find.byType(TextFormField).at(0), '');
    await tester.enterText(find.byType(TextFormField).at(2), '');
    await tester.ensureVisible(find.text('Save record'));
    await tester.tap(find.text('Save record'));
    await tester.pumpAndSettle();

    expect(find.text('Use YYYY-MM-DD.'), findsOneWidget);
    expect(find.text('Required.'), findsOneWidget);
    expect(postCalls, 0);
  });

  testWidgets('follow-up earlier than record date blocks POST', (tester) async {
    var postCalls = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET') {
        return http.Response(
          jsonEncode({'records': []}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      postCalls++;
      return http.Response(
        jsonEncode({'record': syntheticRecord()}),
        201,
        headers: {'content-type': 'application/json'},
      );
    });
    addTearDown(client.close);

    await openAddForm(tester, client);
    await tester.enterText(find.byType(TextFormField).at(0), '2032-09-10');
    await tester.enterText(find.byType(TextFormField).at(1), '2032-09-09');
    await tester.enterText(
      find.byType(TextFormField).at(2),
      'Synthetic validation note',
    );
    await tester.ensureVisible(find.text('Save record'));
    await tester.tap(find.text('Save record'));
    await tester.pumpAndSettle();

    expect(
      find.text('The follow-up date is before the record date.'),
      findsOneWidget,
    );
    expect(postCalls, 0);
  });

  testWidgets('form text caps match the current field limits', (tester) async {
    var postCalls = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET') {
        return http.Response(
          jsonEncode({'records': [syntheticRecord()]}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      postCalls++;
      return http.Response(
        jsonEncode({'record': syntheticRecord()}),
        201,
        headers: {'content-type': 'application/json'},
      );
    });
    addTearDown(client.close);

    await openAddForm(tester, client);
    final fields = tester.widgetList<TextFormField>(
      find.byType(TextFormField),
    );
    expect(
      fields.map((field) => field.maxLength).toList(),
      [null, null, 3000, 3000, 3000, 2000, 120],
    );

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Close record'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(find.byType(TextField)).maxLength, 1000);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(postCalls, 0);
  });
}
