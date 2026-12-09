import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/application/providers.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/l10n/generated/app_localizations.dart';
import 'package:hrpro_desktop/presentation/employee_training.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _TrainingSession extends SessionController {
  @override
  String? build() => 'training-link-test-session';
}

const _company = Company('company-id', 'LB01', {
  'ar': 'شركة اختبار',
  'en': 'Test company',
  'fr': 'Société test',
});

const _employee = EmployeeRecord(
  id: 'employee-id',
  employeeNo: 'EMP-LINK',
  status: 'active',
  hireDate: '2024-01-01',
  version: 8,
);

const _linkableResultId = 'approved-session-result-id';
const _linkableResult = {
  'id': _linkableResultId,
  'session_id': 'approved-session-id',
  'starts_at': '2032-08-01T09:00:00Z',
  'ends_at': '2032-08-01T17:00:00Z',
  'course_name': {
    'ar': 'دورة سلامة معتمدة',
    'en': 'Approved safety induction',
    'fr': 'Formation sécurité approuvée',
  },
};

Widget _app(MockClient client) => ProviderScope(
  overrides: [
    sessionProvider.overrideWith(_TrainingSession.new),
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
      body: Builder(
        builder: (context) => FilledButton(
          onPressed: () => showDialog<void>(
            context: context,
            builder: (_) => const EmployeeTrainingDialog(
              company: _company,
              employee: _employee,
              canManage: true,
            ),
          ),
          child: const Text('Open training'),
        ),
      ),
    ),
  ),
);

Future<void> _openAddForm(WidgetTester tester, MockClient client) async {
  await tester.pumpWidget(_app(client));
  await tester.tap(find.text('Open training'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Add training'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('links a selected approved result when recording training', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1500, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    Map<String, dynamic>? posted;
    final client = MockClient((request) async {
      expect(
        request.headers['authorization'],
        'Bearer training-link-test-session',
      );
      if (request.method == 'GET' &&
          request.url.path.endsWith('/training/linkable-results')) {
        expect(
          request.url.path,
          '/v1/companies/company-id/employees/employee-id/training/linkable-results',
        );
        return http.Response(
          jsonEncode({'results': [_linkableResult]}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'GET') {
        expect(
          request.url.path,
          '/v1/companies/company-id/employees/employee-id/training',
        );
        return http.Response(
          jsonEncode({'training': []}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      expect(request.method, 'POST');
      expect(
        request.url.path,
        '/v1/companies/company-id/employees/employee-id/training',
      );
      expect(request.headers['if-match'], '8');
      posted = jsonDecode(request.body) as Map<String, dynamic>;
      return http.Response(
        jsonEncode({
          'training': {
            'id': 'training-linked-id',
            'session_result_id': _linkableResultId,
            'training_type': posted!['training_type'],
            'status': posted!['status'],
            'starts_on': posted!['starts_on'],
            'ends_on': posted!['ends_on'],
            'duration_hours': posted!['duration_hours'],
            'version': 1,
            'details': posted!['details'],
          },
        }),
        201,
        headers: {'content-type': 'application/json'},
      );
    });
    addTearDown(client.close);

    await _openAddForm(tester, client);
    expect(find.text('Link an approved training result (optional)'), findsOneWidget);

    await tester.tap(find.text('Do not link'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownMenuItem<String>).last);
    await tester.pumpAndSettle();
    expect(find.textContaining('Approved safety induction'), findsOneWidget);

    await tester.enterText(find.byType(TextFormField).at(0), 'Safety induction');
    await tester.ensureVisible(find.text('Save training'));
    await tester.tap(find.text('Save training'));
    await tester.pumpAndSettle();

    expect(posted?['session_result_id'], _linkableResultId);
    expect(posted?['details']['course_name'], 'Safety induction');
    expect(tester.takeException(), isNull);
  });

  testWidgets('manual training omits session_result_id when no result is selected', (
    tester,
  ) async {
    Map<String, dynamic>? posted;
    final client = MockClient((request) async {
      if (request.method == 'GET' &&
          request.url.path.endsWith('/training/linkable-results')) {
        return http.Response(
          jsonEncode({'results': [_linkableResult]}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'GET') {
        return http.Response(
          jsonEncode({'training': []}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      expect(request.method, 'POST');
      posted = jsonDecode(request.body) as Map<String, dynamic>;
      return http.Response(
        jsonEncode({'training': {'id': 'manual-training-id'}}),
        201,
        headers: {'content-type': 'application/json'},
      );
    });
    addTearDown(client.close);

    await _openAddForm(tester, client);
    expect(find.text('Link an approved training result (optional)'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField).at(0), 'Manual course');
    await tester.ensureVisible(find.text('Save training'));
    await tester.tap(find.text('Save training'));
    await tester.pumpAndSettle();

    expect(posted, isNotNull);
    expect(posted!.containsKey('session_result_id'), isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('users without management permission cannot open the add form', (
    tester,
  ) async {
    final client = MockClient((request) async {
      expect(request.method, 'GET');
      return http.Response(
        jsonEncode({'training': []}),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    addTearDown(client.close);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_TrainingSession.new),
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
            body: Builder(
              builder: (context) => FilledButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) => const EmployeeTrainingDialog(
                    company: _company,
                    employee: _employee,
                    canManage: false,
                  ),
                ),
                child: const Text('Open training'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open training'));
    await tester.pumpAndSettle();

    final addButton = tester.widget<FilledButton>(find.widgetWithText(
      FilledButton,
      'Add training',
    ));
    expect(addButton.onPressed, isNull);
    expect(find.text('Add training record'), findsNothing);
  });
}
