import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/application/providers.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/l10n/generated/app_localizations.dart';
import 'package:hrpro_desktop/presentation/employee_leaves.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _LeaveSession extends SessionController {
  @override
  String? build() => 'leave-test-session';
}

void main() {
  const company = Company('company-id', 'LB01', {
    'ar': 'شركة اختبار',
    'en': 'Test company',
    'fr': 'Société test',
  });

  testWidgets('manager approves a pending leave after confirmation', (
    tester,
  ) async {
    var approved = false;
    final client = MockClient((request) async {
      if (request.method == 'GET' &&
          request.url.path == '/v1/companies/company-id/employees') {
        return http.Response(
          jsonEncode({
            'employees': [
              {
                'id': 'employee-id',
                'employee_no': 'EMP-TEST',
                'status': 'active',
                'hire_date': '2024-01-01',
                'version': 5,
                'personal': null,
              },
            ],
            'can_manage': true,
            'can_read_sensitive': true,
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'GET') {
        return http.Response(
          jsonEncode({
            'leaves': [
              {
                'id': 'leave-id',
                'leave_type': 'annual',
                'starts_on': '2032-04-01',
                'ends_on': '2032-04-03',
                'status': approved ? 'approved' : 'pending',
                'version': approved ? 2 : 1,
                'details': {'note': 'Synthetic note'},
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      expect(request.method, 'PATCH');
      expect(
        request.url.path,
        '/v1/companies/company-id/employees/employee-id/leaves/leave-id/status',
      );
      expect(request.headers['if-match'], '1');
      expect(jsonDecode(request.body), {'status': 'approved'});
      approved = true;
      return http.Response('{}', 200);
    });
    addTearDown(client.close);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_LeaveSession.new),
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
          home: const EmployeeLeavesPage(company: company),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Pending'), findsOneWidget);
    await tester.tap(find.text('Approve'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Approve').last);
    await tester.pumpAndSettle();

    expect(approved, isTrue);
    expect(find.text('Approved'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('leave requests and decisions follow the selected employee', (
    tester,
  ) async {
    final leaveReads = <String>[];
    final client = MockClient((request) async {
      if (request.method == 'GET' &&
          request.url.path == '/v1/companies/company-id/employees') {
        return http.Response(
          jsonEncode({
            'employees': [
              {
                'id': 'branch-a-employee',
                'employee_no': 'EMP-A',
                'status': 'active',
                'hire_date': '2024-01-01',
                'version': 2,
                'branch_id': 'branch-a',
                'personal': null,
                'can_manage': false,
                'can_read_sensitive': false,
              },
              {
                'id': 'branch-b-employee',
                'employee_no': 'EMP-B',
                'status': 'active',
                'hire_date': '2024-01-02',
                'version': 3,
                'branch_id': 'branch-b',
                'personal': {'first_name': 'Visible', 'last_name': 'Person'},
                'can_manage': true,
                'can_read_sensitive': true,
              },
            ],
            'branches': [
              {
                'id': 'branch-a',
                'can_manage_employees': false,
                'can_read_sensitive': false,
              },
              {
                'id': 'branch-b',
                'can_manage_employees': true,
                'can_read_sensitive': true,
              },
            ],
            'can_manage': false,
            'can_read_sensitive': false,
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'GET' && request.url.path.endsWith('/leaves')) {
        final employeeId = request.url.path.split('/')[5];
        leaveReads.add(employeeId);
        return http.Response(
          jsonEncode({
            'leaves': [
              {
                'id': 'leave-$employeeId',
                'leave_type': 'annual',
                'starts_on': '2032-04-01',
                'ends_on': '2032-04-03',
                'status': 'pending',
                'version': 1,
                'details': {'note': 'Synthetic note'},
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.Response('{}', 200);
    });
    addTearDown(client.close);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_LeaveSession.new),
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
          home: const EmployeeLeavesPage(company: company),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(leaveReads, isEmpty);
    expect(find.text('Sensitive-data permission is required to view leave requests.'), findsOneWidget);
    expect(find.text('Approve'), findsNothing);
    expect(
      tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'New request'),
      ).onPressed,
      isNull,
    );

    await tester.tap(find.byType(DropdownButtonFormField<EmployeeRecord>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('EMP-B').last);
    await tester.pumpAndSettle();
    expect(leaveReads, ['branch-b-employee']);
    expect(find.text('Pending'), findsOneWidget);
    expect(find.text('Approve'), findsOneWidget);
    expect(
      tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'New request'),
      ).onPressed,
      isNotNull,
    );

    await tester.tap(find.byType(DropdownButtonFormField<EmployeeRecord>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('EMP-A').last);
    await tester.pumpAndSettle();
    expect(leaveReads, ['branch-b-employee']);
    expect(find.text('Sensitive-data permission is required to view leave requests.'), findsOneWidget);
    expect(find.text('Approve'), findsNothing);
    expect(
      tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'New request'),
      ).onPressed,
      isNull,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('leave request is full-day only and submits date-only fields', (
    tester,
  ) async {
    Map<String, dynamic>? submitted;
    final employee = EmployeeRecord(
      id: 'employee-id',
      employeeNo: 'EMP-TEST',
      status: 'active',
      hireDate: '2024-01-01',
      version: 1,
      canManage: true,
      canReadSensitive: true,
    );
    final client = MockClient((request) async {
      expect(request.method, 'POST');
      expect(request.url.path, '/v1/companies/company-id/employees/employee-id/leaves');
      submitted = jsonDecode(request.body) as Map<String, dynamic>;
      return http.Response(
        jsonEncode({'leave': {'id': 'new-leave'}}),
        201,
        headers: {'content-type': 'application/json'},
      );
    });
    addTearDown(client.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_LeaveSession.new),
          hostProvider.overrideWithValue(HostClient(
            Uri.parse('https://server200:8788'), client,
            allowLoopbackHttp: false,
          )),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Scaffold(
            body: Builder(builder: (context) => TextButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => EmployeeLeaveDialog(company: company, employee: employee),
              ),
              child: const Text('Open'),
            )),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.text('Leave is requested in full calendar days. Hourly and half-day requests are unavailable.'), findsOneWidget);
    expect(find.textContaining('Duration:'), findsNothing);

    // Select the same valid boundary date for both dates (an inclusive one-day request).
    Future<void> enterDate(String buttonLabel, String date) async {
      await tester.tap(find.textContaining(buttonLabel));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.edit_outlined));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, date);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
    }

    await enterDate('Start date', '1950-01-01');
    await enterDate('End date', '1950-01-01');
    expect(find.textContaining('Duration: 1 full calendar day'), findsOneWidget);
    await tester.tap(find.text('Save request'));
    await tester.pumpAndSettle();
    expect(submitted, {
      'leave_type': 'annual',
      'starts_on': '1950-01-01',
      'ends_on': '1950-01-01',
      'details': {'note': ''},
    });
    expect(tester.takeException(), isNull);
  });

  testWidgets('leave request rejects reversed dates and documents date limits', (
    tester,
  ) async {
    final employee = EmployeeRecord(
      id: 'employee-id',
      employeeNo: 'EMP-TEST',
      status: 'active',
      hireDate: '2024-01-01',
      version: 1,
      canManage: true,
      canReadSensitive: true,
    );
    var posted = false;
    final client = MockClient((request) async {
      posted = true;
      return http.Response('{}', 200);
    });
    addTearDown(client.close);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        sessionProvider.overrideWith(_LeaveSession.new),
        hostProvider.overrideWithValue(HostClient(
          Uri.parse('https://server200:8788'), client,
          allowLoopbackHttp: false,
        )),
      ],
      child: MaterialApp(
        locale: const Locale('en'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: Scaffold(body: Builder(builder: (context) => TextButton(
          onPressed: () => showDialog<void>(
            context: context,
            builder: (_) => EmployeeLeaveDialog(company: company, employee: employee),
          ),
          child: const Text('Open'),
        ))),
      ),
    ));
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    Future<void> enterDate(String buttonLabel, String date) async {
      await tester.tap(find.textContaining(buttonLabel));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.edit_outlined));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, date);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
    }
    await enterDate('Start date', '2100-12-31');
    await enterDate('End date', '1950-01-01');
    await tester.tap(find.text('Save request'));
    await tester.pumpAndSettle();
    expect(find.text('The end date must not be before the start date.'), findsOneWidget);
    expect(posted, isFalse);
    expect(tester.takeException(), isNull);
  });
}
