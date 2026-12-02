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

    await tester.tap(find.text('History'));
    await tester.pumpAndSettle();
    expect(find.text('Record added'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
