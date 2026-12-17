import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/application/providers.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/l10n/generated/app_localizations.dart';
import 'package:hrpro_desktop/presentation/employee_assets.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _AssetSession extends SessionController {
  @override
  String? build() => 'asset-test-session';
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

  testWidgets('assigns an asset and refreshes the employee list', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    Map<String, dynamic>? sent;
    var assigned = false;
    var listLoads = 0;
    final asset = {
      'id': 'asset-id',
      'asset_type': 'equipment',
      'assigned_on': '2026-11-30',
      'expected_return_on': '2033-06-01',
      'status': 'assigned',
      'version': 1,
      'details': {
        'name': 'Synthetic laptop',
        'asset_tag': 'SYNTH-ASSET-01',
        'serial_number': '',
        'model': '',
        'note': 'Synthetic assignment note',
      },
    };
    final client = MockClient((request) async {
      expect(request.headers['authorization'], 'Bearer asset-test-session');
      if (request.method == 'GET') {
        listLoads++;
        expect(
          request.url.path,
          '/v1/companies/company-id/employees/employee-id/assets',
        );
        return http.Response(
          jsonEncode({
            'assets': assigned ? [asset] : [],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      expect(request.method, 'POST');
      expect(
        request.url.path,
        '/v1/companies/company-id/employees/employee-id/assets',
      );
      expect(request.headers['if-match'], '8');
      sent = jsonDecode(request.body) as Map<String, dynamic>;
      assigned = true;
      return http.Response(
        jsonEncode({'asset': asset}),
        201,
        headers: {'content-type': 'application/json'},
      );
    });
    addTearDown(client.close);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_AssetSession.new),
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
                    builder: (_) => const EmployeeAssetsDialog(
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
    await tester.tap(find.text('Assign asset'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextFormField).at(0),
      'Synthetic laptop',
    );
    await tester.enterText(find.byType(TextFormField).at(1), 'SYNTH-ASSET-01');
    await tester.enterText(find.byType(TextFormField).at(5), '2033-06-01');
    await tester.enterText(
      find.byType(TextFormField).at(6),
      'Synthetic assignment note',
    );
    await tester.ensureVisible(find.text('Confirm assignment'));
    await tester.tap(find.text('Confirm assignment'));
    await tester.pumpAndSettle();

    expect(sent?['asset_type'], 'equipment');
    expect(sent?['assigned_on'], matches(RegExp(r'^\d{4}-\d{2}-\d{2}$')));
    expect(sent?['expected_return_on'], '2033-06-01');
    expect(sent?['details']['name'], 'Synthetic laptop');
    expect(sent?['details']['asset_tag'], 'SYNTH-ASSET-01');
    expect(sent?['details']['note'], 'Synthetic assignment note');
    expect(listLoads, 2, reason: 'The asset list should refresh after saving.');
    expect(find.textContaining('Synthetic laptop'), findsOneWidget);
    expect(find.textContaining('SYNTH-ASSET-01'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('disables assignment while the handover request is pending', (
    tester,
  ) async {
    final response = Completer<http.Response>();
    var assignmentRequests = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET') {
        return http.Response(
          jsonEncode({'assets': []}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      assignmentRequests++;
      return response.future;
    });
    addTearDown(client.close);

    await pumpAssetsDialog(tester, client);
    await tester.tap(find.text('Assign asset'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).at(0), 'Synthetic dock');
    await tester.ensureVisible(find.text('Confirm assignment'));
    await tester.tap(find.text('Confirm assignment'));
    await tester.pump();

    expect(assignmentRequests, 1);
    final submit = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Confirm assignment'),
    );
    expect(submit.onPressed, isNull);

    await tester.tap(find.text('Confirm assignment'));
    await tester.pump();
    expect(assignmentRequests, 1);

    response.complete(
      http.Response(
        jsonEncode({'asset': assignedAsset()}),
        201,
        headers: {'content-type': 'application/json'},
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  Map<String, dynamic> assignedAsset({
    String status = 'assigned',
    int version = 4,
  }) => {
    'id': 'synthetic-asset-id',
    'asset_type': 'equipment',
    'assigned_on': '2026-11-30',
    'expected_return_on': '2026-12-15',
    'status': status,
    'version': version,
    'details': {
      'name': 'Synthetic monitor',
      'asset_tag': 'SYNTH-MON-02',
      'serial_number': '',
      'model': '',
      'note': 'Synthetic custody fixture',
    },
  };

  Future<void> pumpAssetsDialog(
    WidgetTester tester,
    http.Client client, {
    bool canManage = true,
    Locale locale = const Locale('en'),
  }) async {
    tester.view.physicalSize = const Size(1400, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_AssetSession.new),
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
                    builder: (_) => EmployeeAssetsDialog(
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

  void statusTransitionCase(
    String status,
    String actionLabel,
    String statusLabel,
  ) {
    testWidgets('records $status and refreshes asset and history', (
      tester,
    ) async {
      var current = assignedAsset();
      var listLoads = 0;
      var historyLoads = 0;
      Map<String, dynamic>? sent;
      final client = MockClient((request) async {
        if (request.url.path.endsWith('/assets') && request.method == 'GET') {
          listLoads++;
          expect(
            request.url.path,
            '/v1/companies/company-id/employees/employee-id/' + 'assets',
          );
          return http.Response(
            jsonEncode({'assets': [current]}),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path.endsWith('/assets/synthetic-asset-id/status') &&
            request.method == 'PATCH') {
          expect(
            request.url.path,
            '/v1/companies/company-id/employees/employee-id/' +
                'assets/synthetic-asset-id/status',
          );
          expect(request.headers['if-match'], '4');
          expect(request.headers['x-operation-id'], isNotEmpty);
          sent = jsonDecode(request.body) as Map<String, dynamic>;
          current = assignedAsset(status: status, version: 5);
          return http.Response(
            jsonEncode({'asset': current}),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path.endsWith('/assets/synthetic-asset-id/history') &&
            request.method == 'GET') {
          historyLoads++;
          expect(
            request.url.path,
            '/v1/companies/company-id/employees/employee-id/' +
                'assets/synthetic-asset-id/history',
          );
          return http.Response(
            jsonEncode({
              'history': [
                {
                  'action': status,
                  'occurred_at': '2026-12-02T10:15:00Z',
                },
              ],
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        throw StateError(
          'Unexpected synthetic request: ${request.method} ${request.url.path}',
        );
      });
      addTearDown(client.close);

      await pumpAssetsDialog(tester, client);
      await tester.tap(find.text(actionLabel));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirm'));
      await tester.pumpAndSettle();

      expect(sent, {'status': status, 'note': ''});
      expect(
        listLoads,
        2,
        reason: 'The list refreshes after the status update.',
      );
      expect(find.text(statusLabel), findsOneWidget);
      expect(find.text('Return'), findsNothing);
      expect(find.widgetWithText(OutlinedButton, 'Lost'), findsNothing);
      expect(find.widgetWithText(OutlinedButton, 'Damaged'), findsNothing);
      expect(find.text('History'), findsOneWidget);

      await tester.tap(find.text('History'));
      await tester.pumpAndSettle();
      expect(find.text('Asset history'), findsOneWidget);
      expect(find.text(statusLabel), findsWidgets);
      expect(find.text('2026-12-02T10:15:00Z'), findsOneWidget);
      expect(historyLoads, 1);
      expect(tester.takeException(), isNull);
    });
  }

  statusTransitionCase('returned', 'Return', 'Returned');
  statusTransitionCase('lost', 'Lost', 'Lost');
  statusTransitionCase('damaged', 'Damaged', 'Damaged');

  testWidgets('read-only view keeps history but hides mutation controls', (
    tester,
  ) async {
    final asset = assignedAsset();
    final client = MockClient((request) async {
      expect(request.method, 'GET');
      return http.Response(
        jsonEncode({'assets': [asset]}),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    addTearDown(client.close);

    await pumpAssetsDialog(tester, client, canManage: false);

    final assignButton = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Assign asset'),
    );
    expect(assignButton.onPressed, isNull);
    expect(find.text('History'), findsOneWidget);
    expect(find.text('Return'), findsNothing);
    expect(find.text('Lost'), findsNothing);
    expect(find.text('Damaged'), findsNothing);
  });

  testWidgets('Arabic custody controls use localized RTL labels', (
    tester,
  ) async {
    final client = MockClient((request) async {
      return http.Response(
        jsonEncode({'assets': [assignedAsset()]}),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    addTearDown(client.close);

    await pumpAssetsDialog(
      tester,
      client,
      locale: const Locale('ar'),
    );

    expect(find.text('إرجاع'), findsOneWidget);
    expect(find.text('مفقود'), findsOneWidget);
    expect(find.text('تالف'), findsOneWidget);
    expect(
      Directionality.of(tester.element(find.text('إرجاع'))),
      TextDirection.rtl,
    );
  });
}
