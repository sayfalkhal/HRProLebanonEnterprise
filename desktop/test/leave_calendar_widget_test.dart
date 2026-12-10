import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/application/providers.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/l10n/generated/app_localizations.dart';
import 'package:hrpro_desktop/presentation/leave_calendar.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _LeaveCalendarSession extends SessionController {
  @override
  String? build() => 'leave-calendar-test-session';
}

void main() {
  const company = Company('company-id', 'LB01', {
    'ar': 'شركة اختبار',
    'en': 'Test company',
    'fr': 'Société test',
  });

  testWidgets('filters a month calendar by day and leave status', (
    tester,
  ) async {
    final queries = <Map<String, String>>[];
    final client = MockClient((request) async {
      expect(
        request.headers['authorization'],
        'Bearer leave-calendar-test-session',
      );
      expect(request.url.path, '/v1/companies/company-id/leaves/calendar');
      final query = request.url.queryParameters;
      queries.add(query);
      expect(query['from'], '2026-12-01');
      expect(query['to'], '2026-12-31');
      final selectedDay = query['day'];
      final status = query['status'];
      final showPending = selectedDay == '2026-12-10' && status != 'approved';
      final showApproved = selectedDay == '2026-12-11' && status != 'pending';
      return http.Response(
        jsonEncode({
          'days': [
            for (var day = 1; day <= 31; day++)
              {
                'date': '2026-12-${day.toString().padLeft(2, '0')}',
                'pending': day == 10 ? 1 : 0,
                'approved': day == 11 ? 1 : 0,
              },
          ],
          'events': [
            if (showPending)
              {
                'id': 'pending-leave-id',
                'employee_id': 'employee-id',
                'employee_no': 'EMP-CAL-01',
                'leave_type': 'sick',
                'starts_on': '2026-12-10',
                'ends_on': '2026-12-10',
                'status': 'pending',
                'version': 1,
              },
            if (showPending)
              {
                'id': 'second-pending-leave-id',
                'employee_id': 'employee-id',
                'employee_no': 'EMP-CAL-01',
                'leave_type': 'personal',
                'starts_on': '2026-12-10',
                'ends_on': '2026-12-10',
                'status': 'pending',
                'version': 1,
              },
            if (showApproved)
              {
                'id': 'approved-leave-id',
                'employee_id': 'employee-id',
                'employee_no': 'EMP-CAL-01',
                'leave_type': 'annual',
                'starts_on': '2026-12-11',
                'ends_on': '2026-12-11',
                'status': 'approved',
                'version': 2,
              },
          ],
          'holidays': [
            if (selectedDay == '2026-12-10')
              {
                'id': 'public-holiday-reference',
                'holiday_on': '2026-12-10',
                'name_ar': 'عطلة مرجعية',
                'name_en': 'Holiday reference',
                'name_fr': 'Référence de jour férié',
                'holiday_scope': 'public_reference',
                'public_source_scope': 'prime_minister_memo',
                'public_date_status': 'tentative',
                'applicability_status': 'review_required',
              },
          ],
          'page': 1,
          'page_size': 50,
          'total': (showPending ? 2 : 0) + (showApproved ? 1 : 0),
          'total_pages': 1,
        }),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    addTearDown(client.close);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_LeaveCalendarSession.new),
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
          home: LeaveCalendarPage(
            company: company,
            initialMonth: DateTime(2026, 12, 10),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull, reason: 'initial calendar layout');
    expect(find.text('December 2026'), findsOneWidget);
    expect(find.text('EMP-CAL-01 · Sick'), findsOneWidget);
    expect(find.text('EMP-CAL-01 · Personal'), findsOneWidget);
    expect(
      find.textContaining('Date overlap; review requests'),
      findsNWidgets(2),
    );
    expect(
      find.textContaining('Hourly and half-day conflicts cannot be resolved'),
      findsOneWidget,
    );
    expect(find.text('Holiday reference'), findsOneWidget);
    expect(
      find.text('Reference awaiting company review · Tentative'),
      findsOneWidget,
    );
    await tester.tap(
      find.byKey(const ValueKey('leave-calendar-day-2026-12-11')),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: 'selected day layout');
    expect(find.text('EMP-CAL-01 · Annual'), findsOneWidget);
    expect(find.text('Approved'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('leave-calendar-status')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: 'status menu layout');
    await tester.tap(find.text('Approved').last);
    await tester.pumpAndSettle();
    expect(queries.last['day'], '2026-12-11');
    expect(queries.last['status'], 'approved');
    expect(find.text('EMP-CAL-01 · Annual'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
