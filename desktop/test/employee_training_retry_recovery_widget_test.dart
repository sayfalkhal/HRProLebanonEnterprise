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
  String? build() => 'training-retry-session';
}

const _company = Company('company-id', 'LB01', {
  'ar': 'شركة اختبار',
  'en': 'Test company',
  'fr': 'Société test',
});

const _employee = EmployeeRecord(
  id: 'employee-id',
  employeeNo: 'EMP-RETRY',
  status: 'active',
  hireDate: '2024-01-01',
  version: 8,
);

Map<String, dynamic> _training({String status = 'planned', int version = 4}) => {
  'id': 'training-id',
  'training_type': 'internal',
  'status': status,
  'starts_on': '2032-08-01',
  'ends_on': '2032-08-01',
  'duration_hours': 2,
  'version': version,
  'created_at': '2032-08-01T10:00:00Z',
  'details': {'course_name': 'Synthetic safety course'},
};

Future<void> _openDialog(WidgetTester tester, MockClient client) async {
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
                  canManage: true,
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
}

void main() {
  testWidgets('ambiguous retry reuses operation ID for identical request', (
    tester,
  ) async {
    final operationIds = <String>[];
    var patchCount = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET') {
        return http.Response(
          jsonEncode({'training': [_training()]}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      expect(request.method, 'PATCH');
      expect(request.headers['if-match'], '4');
      operationIds.add(request.headers['x-operation-id']!);
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      expect(body, {'status': 'in_progress', 'note': 'same note'});
      patchCount++;
      if (patchCount == 1) {
        return http.Response('{}', 503);
      }
      return http.Response(
        jsonEncode({'training': _training(status: 'in_progress', version: 5)}),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    addTearDown(client.close);

    await _openDialog(tester, client);
    await tester.tap(find.text('Start training'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'same note');
    await tester.tap(find.text('Start training').last);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Start training'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'same note');
    await tester.tap(find.text('Start training').last);
    await tester.pumpAndSettle();

    expect(patchCount, 2);
    expect(operationIds, hasLength(2));
    expect(operationIds.first, isNotEmpty);
    expect(operationIds.last, operationIds.first);
    expect(find.text('In progress'), findsOneWidget);
  });

  testWidgets('intentional note edit rotates ambiguous operation ID', (
    tester,
  ) async {
    final operationIds = <String>[];
    final notes = <String>[];
    var patchCount = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET') {
        return http.Response(
          jsonEncode({'training': [_training(status: 'in_progress')]}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      expect(request.method, 'PATCH');
      expect(request.headers['if-match'], '4');
      operationIds.add(request.headers['x-operation-id']!);
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      notes.add(body['note'] as String);
      expect(body['status'], 'completed');
      patchCount++;
      if (patchCount == 1) return http.Response('{}', 503);
      return http.Response(
        jsonEncode({'training': _training(status: 'completed', version: 5)}),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    addTearDown(client.close);

    await _openDialog(tester, client);
    await tester.tap(find.text('Mark complete'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'first note');
    await tester.tap(find.text('Mark complete').last);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Mark complete'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'edited note');
    await tester.tap(find.text('Mark complete').last);
    await tester.pumpAndSettle();

    expect(patchCount, 2);
    expect(notes, ['first note', 'edited note']);
    expect(operationIds, hasLength(2));
    expect(operationIds.first, isNot(operationIds.last));
    expect(find.text('Completed'), findsOneWidget);
  });

  testWidgets('409 refreshes stale row and clears retry operation', (
    tester,
  ) async {
    final operationIds = <String>[];
    final ifMatches = <String>[];
    var listLoads = 0;
    var patchCount = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET') {
        listLoads++;
        return http.Response(
          jsonEncode({
            'training': [
              listLoads == 1
                  ? _training()
                  : _training(status: 'in_progress', version: 5),
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      expect(request.method, 'PATCH');
      ifMatches.add(request.headers['if-match']!);
      operationIds.add(request.headers['x-operation-id']!);
      patchCount++;
      if (patchCount == 1) {
        expect(request.headers['if-match'], '4');
        return http.Response(
          jsonEncode({'error': 'version_conflict'}),
          409,
          headers: {'content-type': 'application/json'},
        );
      }
      expect(request.headers['if-match'], '5');
      return http.Response(
        jsonEncode({'training': _training(status: 'completed', version: 6)}),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    addTearDown(client.close);

    await _openDialog(tester, client);
    await tester.tap(find.text('Start training'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'stale note');
    await tester.tap(find.text('Start training').last);
    await tester.pumpAndSettle();

    expect(listLoads, 2);
    expect(find.text('Start training'), findsNothing);
    expect(find.text('Mark complete'), findsOneWidget);
    expect(operationIds, hasLength(1));

    await tester.tap(find.text('Mark complete'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'fresh note');
    await tester.tap(find.text('Mark complete').last);
    await tester.pumpAndSettle();

    expect(operationIds, hasLength(2));
    expect(operationIds.first, isNot(operationIds.last));
    expect(ifMatches, ['4', '5']);
  });
}
