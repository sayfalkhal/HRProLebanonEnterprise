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
  String? build() => 'training-test-session';
}

Widget _trainingDialogApp(
  MockClient client,
  Company company,
  EmployeeRecord employee,
  Locale locale,
) =>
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
        locale: locale,
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: Scaffold(
          body: Center(
            child: Builder(
              builder: (context) => FilledButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) => EmployeeTrainingDialog(
                    company: company,
                    employee: employee,
                    canManage: false,
                  ),
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );

Future<void> _openTrainingDialog(
  WidgetTester tester,
  MockClient client,
  Company company,
  EmployeeRecord employee,
  Locale locale,
) async {
  await tester.pumpWidget(_trainingDialogApp(client, company, employee, locale));
  await tester.tap(find.text('Open'));
  await tester.pumpAndSettle();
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

  testWidgets('records training, advances its status, and opens history', (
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
      expect(request.headers['authorization'], 'Bearer training-test-session');
      if (request.method == 'GET' && request.url.path.endsWith('/history')) {
        expect(
          request.url.path,
          '/v1/companies/company-id/employees/employee-id/training/training-id/history',
        );
        return http.Response(
          jsonEncode({
            'history': [
              {
                'action': 'recorded',
                'version': 1,
                'occurred_at': '2032-08-01T10:00:00Z',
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
          '/v1/companies/company-id/employees/employee-id/training',
        );
        listLoads++;
        return http.Response(
          jsonEncode({
            'training': record == null ? [] : [record],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'POST') {
        expect(
          request.url.path,
          '/v1/companies/company-id/employees/employee-id/training',
        );
        expect(request.headers['if-match'], '8');
        sent = jsonDecode(request.body) as Map<String, dynamic>;
        record = {
          'id': 'training-id',
          'training_type': sent!['training_type'],
          'status': sent!['status'],
          'starts_on': sent!['starts_on'],
          'ends_on': sent!['ends_on'],
          'duration_hours': sent!['duration_hours'],
          'version': 1,
          'created_at': '2032-08-01T10:00:00Z',
          'details': sent!['details'],
        };
        return http.Response(
          jsonEncode({'training': record}),
          201,
          headers: {'content-type': 'application/json'},
        );
      }
      expect(request.method, 'PATCH');
      expect(
        request.url.path,
        '/v1/companies/company-id/employees/employee-id/training/training-id/status',
      );
      final update = jsonDecode(request.body) as Map<String, dynamic>;
      record = {
        ...record!,
        'status': update['status'],
        'version': (record!['version'] as int) + 1,
        'details': {
          ...record!['details'] as Map<String, dynamic>,
          if ((update['note'] as String).isNotEmpty)
            'status_note': update['note'],
        },
      };
      return http.Response(
        jsonEncode({'training': record}),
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
            body: Center(
              child: Builder(
                builder: (context) => FilledButton(
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (_) => const EmployeeTrainingDialog(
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
    await tester.tap(find.text('Add training'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextFormField).at(0),
      'Synthetic safety course',
    );
    await tester.enterText(
      find.byType(TextFormField).at(1),
      'Synthetic provider',
    );
    await tester.enterText(find.byType(TextFormField).at(3), 'SYNTH-CERT-01');
    await tester.enterText(find.byType(TextFormField).at(6), '8');
    await tester.ensureVisible(find.text('Save training'));
    await tester.tap(find.text('Save training'));
    await tester.pumpAndSettle();

    expect(sent?['training_type'], 'internal');
    expect(sent?['status'], 'planned');
    expect(sent?['duration_hours'], 8);
    expect(sent?['details']['course_name'], 'Synthetic safety course');
    expect(sent?['details']['provider'], 'Synthetic provider');
    expect(sent?['details']['certificate_reference'], 'SYNTH-CERT-01');
    expect(record?['status'], 'planned');
    expect(listLoads, 2);
    expect(find.text('Reviewed session outcome'), findsNothing);

    await tester.tap(find.text('Start training'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Synthetic start note');
    await tester.tap(find.text('Start training').last);
    await tester.pumpAndSettle();
    expect(record?['status'], 'in_progress');
    expect(find.text('In progress'), findsOneWidget);

    await tester.tap(find.text('Mark complete'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextField).last,
      'Synthetic completion note',
    );
    await tester.tap(find.text('Mark complete').last);
    await tester.pumpAndSettle();
    expect(record?['status'], 'completed');
    expect(find.text('Completed'), findsOneWidget);

    await tester.tap(find.text('History'));
    await tester.pumpAndSettle();
    expect(find.text('Training recorded'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('linked reviewed session record is marked without exposing its ID', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1500, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    const linkedResultId = 'synthetic-session-result-id';
    const record = {
      'id': 'training-linked-id',
      'session_result_id': linkedResultId,
      'training_type': 'internal',
      'status': 'completed',
      'starts_on': '2032-08-01',
      'ends_on': '2032-08-01',
      'duration_hours': 8,
      'version': 2,
      'created_at': '2032-08-01T10:00:00Z',
      'details': {'course_name': 'Synthetic approved session'},
    };

    for (final (locale, expectedLabel) in [
      (const Locale('en'), 'Reviewed session outcome'),
      (const Locale('ar'), 'نتيجة جلسة مراجعة'),
      (const Locale('fr'), 'Résultat de session validé'),
    ]) {
      final client = MockClient((request) async {
        expect(request.method, 'GET');
        expect(
          request.url.path,
          '/v1/companies/company-id/employees/employee-id/training',
        );
        return http.Response(
          jsonEncode({'training': [record]}),
          200,
          headers: {'content-type': 'application/json'},
        );
      });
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
            locale: locale,
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            home: Scaffold(
              body: Center(
                child: Builder(
                  builder: (context) => FilledButton(
                    onPressed: () => showDialog<void>(
                      context: context,
                      builder: (_) => const EmployeeTrainingDialog(
                        company: company,
                        employee: employee,
                        canManage: false,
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
      expect(find.text(expectedLabel), findsOneWidget);
      expect(find.text(linkedResultId), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      client.close();
    }
  });

  testWidgets('unknown legacy training values do not display a false known label', (
    tester,
  ) async {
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
    const record = {
      'id': 'training-unknown-values',
      'training_type': 'future_type',
      'status': 'future_status',
      'starts_on': '2032-08-01',
      'ends_on': '2032-08-01',
      'duration_hours': 8,
      'version': 1,
      'created_at': '2032-08-01T10:00:00Z',
      'details': {'course_name': 'Synthetic course'},
    };

    for (final (locale, statusLabel, typeLabel) in [
      (const Locale('en'), 'Status unavailable', 'Training type unavailable'),
      (const Locale('ar'), 'حالة غير متاحة', 'نوع التدريب غير متاح'),
      (const Locale('fr'), 'Statut indisponible', 'Type de formation indisponible'),
    ]) {
      final client = MockClient((request) async {
        if (request.method == 'GET' &&
            request.url.path ==
                '/v1/companies/company-id/employees/employee-id/training') {
          return http.Response(
            jsonEncode({'training': [record]}),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response(
          jsonEncode({'error': 'unexpected_route'}),
          404,
          headers: {'content-type': 'application/json'},
        );
      });
      addTearDown(client.close);

      await _openTrainingDialog(tester, client, company, employee, locale);
      expect(find.textContaining(statusLabel), findsOneWidget);
      expect(find.textContaining(typeLabel), findsOneWidget);
      expect(find.textContaining('future_status'), findsNothing);
      expect(find.textContaining('future_type'), findsNothing);
      expect(find.textContaining('Planned'), findsNothing);
      expect(find.textContaining('Other'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('known legacy training statuses and types keep their labels', (
    tester,
  ) async {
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
    const statusesAndTypes = [
      ('planned', 'internal'),
      ('in_progress', 'external'),
      ('completed', 'other'),
      ('cancelled', 'internal'),
    ];
    final records = [
      for (var index = 0; index < statusesAndTypes.length; index++)
        {
          'id': 'training-known-$index',
          'training_type': statusesAndTypes[index].$2,
          'status': statusesAndTypes[index].$1,
          'starts_on': '2032-08-01',
          'ends_on': '2032-08-01',
          'duration_hours': 8,
          'version': 1,
          'created_at': '2032-08-01T10:00:00Z',
          'details': {'course_name': 'Synthetic known course $index'},
        },
    ];

    for (final (locale, statuses, types) in [
      (
        const Locale('en'),
        ['Planned', 'In progress', 'Completed', 'Cancelled'],
        ['Internal', 'External', 'Other'],
      ),
      (
        const Locale('ar'),
        ['مخطط', 'قيد التنفيذ', 'مكتمل', 'ملغى'],
        ['داخلي', 'خارجي', 'أخرى'],
      ),
      (
        const Locale('fr'),
        ['Planifiée', 'En cours', 'Terminée', 'Annulée'],
        ['Interne', 'Externe', 'Autre'],
      ),
    ]) {
      final client = MockClient((request) async {
        if (request.method == 'GET' &&
            request.url.path ==
                '/v1/companies/company-id/employees/employee-id/training') {
          return http.Response(
            jsonEncode({'training': records}),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response(
          jsonEncode({'error': 'unexpected_route'}),
          404,
          headers: {'content-type': 'application/json'},
        );
      });
      addTearDown(client.close);

      await _openTrainingDialog(tester, client, company, employee, locale);
      for (final label in statuses) {
        expect(find.textContaining(label), findsWidgets);
      }
      for (final label in types) {
        expect(find.textContaining(label), findsWidgets);
      }
      for (final raw in const [
        'planned',
        'in_progress',
        'completed',
        'cancelled',
        'internal',
        'external',
        'other',
      ]) {
        expect(find.textContaining(raw), findsNothing);
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });
}
