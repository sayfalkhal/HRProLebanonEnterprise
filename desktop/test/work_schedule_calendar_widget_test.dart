import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/application/providers.dart';
import 'package:hrpro_desktop/data/branch_record.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/l10n/generated/app_localizations.dart';
import 'package:hrpro_desktop/presentation/work_schedule_calendar.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _RosterSession extends SessionController {
  @override
  String? build() => 'roster-widget-session';
}

void main() {
  testWidgets('opens weekly and monthly planned shifts with branch paging', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(960, 740));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    const branch = BranchRecord(
      id: 'synthetic-branch',
      code: 'TEST',
      names: {'en': 'Test branch'},
      version: 1,
      archived: false,
    );
    final queries = <Map<String, String>>[];
    final client = MockClient((request) async {
      expect(request.method, 'GET');
      expect(request.url.path, '/v1/companies/company/work-schedules/calendar');
      expect(request.headers['authorization'], 'Bearer roster-widget-session');
      final query = request.url.queryParameters;
      queries.add(query);
      final first = DateTime.parse('${query['from']}T00:00:00Z');
      final last = DateTime.parse('${query['to']}T00:00:00Z');
      final days = [
        for (
          var day = first;
          !day.isAfter(last);
          day = day.add(const Duration(days: 1))
        )
          day.toIso8601String().substring(0, 10),
      ];
      return http.Response(
        jsonEncode({
          'calendar': {
            'from': query['from'],
            'to': query['to'],
            'page': int.parse(query['page']!),
            'has_more': query['page'] == '1' && query['branch'] == null,
            'days': [
              for (final date in days)
                {
                  'date': date,
                  if (date == '2028-01-15')
                    'holiday_names': {'en': 'Synthetic holiday'},
                },
            ],
            'employees': [
              {
                'employee_id': 'employee',
                'employee_no': 'EMP1',
                'names': {
                  'en': query['branch'] == null
                      ? 'Synthetic employee'
                      : 'Branch employee',
                },
                'days': [
                  for (final date in days)
                    if (date == '2028-01-15')
                      {
                        'status': 'holiday_workday',
                        'override_kind': 'work',
                        'start_time': '10:00',
                        'end_time': '14:00',
                        'conflicts_with': ['2028-01-14'],
                      }
                    else
                      {'status': 'rest'},
                ],
              },
            ],
          },
        }),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    });
    addTearDown(client.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_RosterSession.new),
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
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(1.25)),
            child: child!,
          ),
          home: Scaffold(
            body: WorkScheduleCalendarDialog(
              company: const Company('company', 'TEST', {'en': 'Test company'}),
              branches: const [branch],
              initialDate: DateTime.utc(2028, 1, 11),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(queries.last, {
      'from': '2028-01-10',
      'to': '2028-01-16',
      'page': '1',
    });
    expect(find.text('Synthetic employee'), findsOneWidget);
    expect(find.text('10:00–14:00'), findsOneWidget);
    expect(find.byIcon(Icons.warning_amber_rounded), findsOneWidget);
    expect(find.text('Synthetic holiday'), findsOneWidget);

    await tester.tap(find.text('Month'));
    await tester.pumpAndSettle();
    expect(queries.last, {
      'from': '2028-01-01',
      'to': '2028-01-31',
      'page': '1',
    });
    await tester.tap(find.byTooltip('Next employee page'));
    await tester.pumpAndSettle();
    expect(queries.last['page'], '2');

    await tester.tap(find.byKey(const ValueKey('work-calendar-branch')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Test branch').last);
    await tester.pumpAndSettle();
    expect(queries.last, {
      'from': '2028-01-01',
      'to': '2028-01-31',
      'page': '1',
      'branch': 'synthetic-branch',
    });
    expect(find.text('Branch employee'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
