import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/application/providers.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/l10n/generated/app_localizations.dart';
import 'package:hrpro_desktop/presentation/employee_performance.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _PerformanceSession extends SessionController {
  @override
  String? build() => 'performance-test-session';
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

  testWidgets('records a review, refreshes it, and opens its history', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    Map<String, dynamic>? sent;
    Map<String, dynamic>? savedReview;
    var listLoads = 0;
    final client = MockClient((request) async {
      expect(
        request.headers['authorization'],
        'Bearer performance-test-session',
      );
      if (request.method == 'GET' && request.url.path.endsWith('/history')) {
        expect(
          request.url.path,
          '/v1/companies/company-id/employees/employee-id/performance/review-id/history',
        );
        return http.Response(
          jsonEncode({
            'history': [
              {
                'action': 'recorded',
                'version': 1,
                'occurred_at': '2032-07-01T10:00:00Z',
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
          '/v1/companies/company-id/employees/employee-id/performance',
        );
        listLoads++;
        return http.Response(
          jsonEncode({
            'reviews': savedReview == null ? [] : [savedReview],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      expect(request.method, 'POST');
      expect(
        request.url.path,
        '/v1/companies/company-id/employees/employee-id/performance',
      );
      expect(request.headers['if-match'], '8');
      sent = jsonDecode(request.body) as Map<String, dynamic>;
      savedReview = {
        'id': 'review-id',
        'review_period': sent!['review_period'],
        'period_start': sent!['period_start'],
        'period_end': sent!['period_end'],
        'overall_rating': sent!['overall_rating'],
        'created_at': '2032-07-01T10:00:00Z',
        'details': sent!['details'],
      };
      return http.Response(
        jsonEncode({'review': savedReview}),
        201,
        headers: {'content-type': 'application/json'},
      );
    });
    addTearDown(client.close);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_PerformanceSession.new),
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
                    builder: (_) => const EmployeePerformanceDialog(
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
    await tester.tap(find.text('Record review'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextFormField).at(2),
      'Synthetic review summary',
    );
    await tester.enterText(
      find.byType(TextFormField).at(3),
      'Synthetic strengths',
    );
    await tester.enterText(
      find.byType(TextFormField).at(5),
      'Synthetic next goal',
    );
    await tester.enterText(
      find.byType(TextFormField).at(6),
      'Synthetic employee comment',
    );
    await tester.ensureVisible(find.text('Save review'));
    await tester.tap(find.text('Save review'));
    await tester.pumpAndSettle();

    expect(sent?['review_period'], 'quarterly');
    expect(sent?['overall_rating'], 3);
    expect(sent?['period_start'], matches(RegExp(r'^\d{4}-\d{2}-\d{2}$')));
    expect(sent?['period_end'], matches(RegExp(r'^\d{4}-\d{2}-\d{2}$')));
    expect(sent?['details']['summary'], 'Synthetic review summary');
    expect(sent?['details']['strengths'], 'Synthetic strengths');
    expect(sent?['details']['next_goals'], 'Synthetic next goal');
    expect(sent?['details']['employee_comments'], 'Synthetic employee comment');
    expect(listLoads, 2);
    expect(find.text('Synthetic review summary'), findsOneWidget);

    await tester.tap(find.byTooltip('History'));
    await tester.pumpAndSettle();
    expect(find.text('Review recorded'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
