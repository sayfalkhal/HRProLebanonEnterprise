import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/application/providers.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/l10n/generated/app_localizations.dart';
import 'package:hrpro_desktop/presentation/employee_contract_templates.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _TemplateSession extends SessionController {
  @override
  String? build() => 'template-test-session';
}

void main() {
  const company = Company('company-id', 'LB01', {
    'ar': 'شركة اختبار',
    'en': 'Test company',
    'fr': 'Société test',
  });

  testWidgets('manager creates a company contract template', (tester) async {
    Map<String, dynamic>? submitted;
    final client = MockClient((request) async {
      expect(request.headers['authorization'], 'Bearer template-test-session');
      if (request.method == 'GET') {
        expect(request.url.path, '/v1/companies/company-id/contract-templates');
        return http.Response(
          jsonEncode({'templates': []}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      expect(request.method, 'POST');
      expect(request.url.path, '/v1/companies/company-id/contract-templates');
      expect(request.headers['x-operation-id'], isNotEmpty);
      submitted = jsonDecode(request.body) as Map<String, dynamic>;
      return http.Response(
        jsonEncode({
          'template': {'id': 'template-id', 'version': 1},
        }),
        201,
        headers: {'content-type': 'application/json'},
      );
    });
    addTearDown(client.close);
    tester.view.physicalSize = const Size(1000, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_TemplateSession.new),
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
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: FilledButton(
                  onPressed: () => showDialog<bool>(
                    context: context,
                    builder: (_) =>
                        const EmployeeContractTemplatesDialog(company: company),
                  ),
                  child: const Text('Open templates'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open templates'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('New template'));
    await tester.pumpAndSettle();

    Future<void> enter(Key key, String value) async {
      final field = find.byKey(key);
      await tester.ensureVisible(field);
      await tester.enterText(field, value);
    }

    await enter(
      const ValueKey('contract-template-name'),
      'Synthetic office contract',
    );
    await enter(
      const ValueKey('contract-template-position-title'),
      'Synthetic office manager',
    );
    await enter(
      const ValueKey('contract-template-work-location'),
      'Synthetic Beirut office',
    );
    await enter(const ValueKey('contract-template-salary'), '52000000.00');
    await enter(
      const ValueKey('contract-template-terms'),
      'Synthetic company terms',
    );
    await tester.tap(find.text('Save template'));
    await tester.pumpAndSettle();

    expect(submitted?['name'], 'Synthetic office contract');
    expect(submitted?['contract_type'], 'open_ended');
    expect(submitted?['details']['position_title'], 'Synthetic office manager');
    expect(submitted?['details']['salary_amount'], '52000000.00');
    expect(submitted?['details']['terms'], 'Synthetic company terms');
    expect(tester.takeException(), isNull);
  });
}
