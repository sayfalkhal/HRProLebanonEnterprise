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
}
