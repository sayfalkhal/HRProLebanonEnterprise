import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/application/providers.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/l10n/generated/app_localizations.dart';
import 'package:hrpro_desktop/presentation/employee_profile_dialog.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _SignedIn extends SessionController {
  @override
  String? build() => 'service-history-widget-session';
}

http.Response _json(Object value, int status) => http.Response.bytes(
  utf8.encode(jsonEncode(value)),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

const _company = Company('company-id', 'LB01', {
  'ar': 'شركة الاختبار',
  'en': 'Test company',
  'fr': 'Société test',
});
const _employeeId = '91000000-0000-4000-a000-000000000001';
const _eventPath =
    '/v1/companies/company-id/employees/$_employeeId/service-history';

EmployeeRecord _employee({
  bool canManage = true,
  bool canReadSensitive = true,
}) => EmployeeRecord(
  id: _employeeId,
  employeeNo: 'SVC-001',
  status: 'active',
  hireDate: '2030-05-06',
  version: 1,
  personal: const {
    'name_ar': 'موظف خدمة اصطناعي',
    'name_en': 'Synthetic service employee',
    'name_fr': 'Employé de service synthétique',
  },
  canManage: canManage,
  canReadSensitive: canReadSensitive,
);

Map<String, dynamic> _event(
  int version,
  String type,
  String effectiveOn, {
  String reason = 'Synthetic service reason',
  String reference = 'SYNTH-SERVICE-REF',
}) => {
  'id': '92000000-0000-4000-a000-${version.toString().padLeft(12, '0')}',
  'event_version': version,
  'event_type': type,
  'effective_on': effectiveOn,
  'reason': reason,
  'source': {'kind': 'manual', 'reference': reference},
  'created_at': '2026-12-04T12:00:00Z',
  'created_by': 'service-history-actor',
};

Widget _app(
  HostClient host,
  EmployeeRecord employee, {
  bool canReadSensitive = true,
  Locale locale = const Locale('en'),
}) =>
    ProviderScope(
      overrides: [
        sessionProvider.overrideWith(_SignedIn.new),
        hostProvider.overrideWithValue(host),
      ],
      child: MaterialApp(
        locale: locale,
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: Scaffold(
          body: Center(
            child: EmployeeProfileDialog(
              company: _company,
              employee: employee,
              canReadSensitive: canReadSensitive,
            ),
          ),
        ),
      ),
    );

Future<void> _openServiceHistory(
  WidgetTester tester,
  MockClient client, {
  EmployeeRecord? employee,
  bool canReadSensitive = true,
  Locale locale = const Locale('en'),
}) async {
  addTearDown(client.close);
  await tester.binding.setSurfaceSize(const Size(1500, 1000));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    _app(
      HostClient(
        Uri.parse('https://server200:8788'),
        client,
        allowLoopbackHttp: false,
      ),
      employee ?? _employee(),
      canReadSensitive: canReadSensitive,
      locale: locale,
    ),
  );
  await tester.pumpAndSettle();
  final tabText = switch (locale.languageCode) {
    'ar' => 'سجل الخدمة',
    'fr' => 'Historique de service',
    _ => 'Service History',
  };
  final tab = find.text(tabText).last;
  await tester.ensureVisible(tab);
  await tester.tap(tab);
  await tester.pumpAndSettle();
}

Future<String> _selectDate(WidgetTester tester, DateTime date) async {
  await tester.tap(
    find.byKey(const ValueKey('employee-service-event-effective-date')),
  );
  await tester.pumpAndSettle();
  final day = find.text('${date.day}').last;
  await tester.tap(day);
  await tester.pumpAndSettle();
  await tester.tap(find.text('OK'));
  await tester.pumpAndSettle();
  return date.toIso8601String().substring(0, 10);
}

Future<void> _fillServiceEvent(
  WidgetTester tester, {
  required String reason,
  required String reference,
  DateTime? date,
}) async {
  await tester.enterText(
    find.byKey(const ValueKey('employee-service-event-reason')),
    reason,
  );
  await tester.enterText(
    find.byKey(const ValueKey('employee-service-event-source-kind')),
    'manual',
  );
  await tester.enterText(
    find.byKey(const ValueKey('employee-service-event-source-reference')),
    reference,
  );
  if (date != null) await _selectDate(tester, date);
}

void main() {
  testWidgets(
    'row-scoped sensitive reader sees service events but no write action',
    (tester) async {
      var reads = 0;
      final client = MockClient((request) async {
        expect(request.method, 'GET');
        expect(request.url.path, _eventPath);
        expect(
          request.headers['authorization'],
          'Bearer service-history-widget-session',
        );
        reads++;
        return _json({
          'version': 1,
          'events': [_event(1, 'service_started', '2020-01-01')],
        }, 200);
      });

      await _openServiceHistory(
        tester,
        client,
        employee: _employee(canManage: false, canReadSensitive: true),
      );

      expect(reads, 1);
      expect(find.text('Recorded service events'), findsOneWidget);
      expect(find.text('Synthetic service reason'), findsOneWidget);
      expect(find.textContaining('SYNTH-SERVICE-REF'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('employee-service-history-add-event')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'employee manage without sensitive access cannot load or write service history',
    (tester) async {
      var reads = 0;
      final client = MockClient((request) async {
        reads++;
        return _json({'version': 0, 'events': []}, 200);
      });

      await _openServiceHistory(
        tester,
        client,
        employee: _employee(canManage: true, canReadSensitive: false),
        canReadSensitive: false,
      );

      expect(reads, 0);
      expect(
        find.byKey(const ValueKey('employee-service-history-add-event')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'explicit start, termination, rehire and ambiguous committed retry preserve operation identity',
    (tester) async {
      var events = <Map<String, dynamic>>[];
      var lostFirstPost = true;
      String? committedOperationId;
      Map<String, dynamic>? committedResponse;
      final postedBodies = <Map<String, dynamic>>[];
      final postedOperationIds = <String>[];
      final postedVersions = <String>[];
      final client = MockClient((request) async {
        expect(
          request.headers['authorization'],
          'Bearer service-history-widget-session',
        );
        if (request.method == 'GET' && request.url.path == _eventPath) {
          return _json({'version': events.length, 'events': events}, 200);
        }
        expect(request.method, 'POST');
        expect(request.url.path, '$_eventPath/events');
        postedBodies.add(
          Map<String, dynamic>.from(jsonDecode(request.body) as Map),
        );
        postedOperationIds.add(request.headers['x-operation-id']!);
        postedVersions.add(request.headers['if-match']!);
        final body = postedBodies.last;
        if (lostFirstPost) {
          lostFirstPost = false;
          committedOperationId = postedOperationIds.last;
          final event = _event(
            1,
            body['event_type'] as String,
            body['effective_on'] as String,
            reason: body['reason'] as String,
            reference: (body['source'] as Map)['reference'] as String,
          );
          events = [event];
          committedResponse = {'event': event, 'version': 1};
          throw http.ClientException('synthetic ambiguous network loss');
        }
        if (postedOperationIds.last == committedOperationId) {
          return _json(committedResponse!, 201);
        }
        final version = events.length + 1;
        final event = _event(
          version,
          body['event_type'] as String,
          body['effective_on'] as String,
          reason: body['reason'] as String,
          reference: (body['source'] as Map)['reference'] as String,
        );
        events = [...events, event];
        return _json({'event': event, 'version': version}, 201);
      });

      await _openServiceHistory(tester, client);
      expect(
        find.text(
          'No service events have been recorded.',
        ),
        findsOneWidget,
      );
      final add = find.byKey(
        const ValueKey('employee-service-history-add-event'),
      );
      await tester.tap(add);
      await tester.pumpAndSettle();
      const startReason = 'Synthetic start reason';
      const startReference = 'SYNTH-START-REFERENCE';
      await _fillServiceEvent(
        tester,
        reason: startReason,
        reference: startReference,
      );
      await tester.tap(
        find.byKey(const ValueKey('employee-service-event-submit')),
      );
      await tester.pumpAndSettle();
      expect(postedBodies, isEmpty);
      expect(find.text('Check the date, reason, source kind, source reference, and length limits.'), findsOneWidget);

      final startDate = DateUtils.dateOnly(DateTime.now());
      final startDateText = await _selectDate(tester, startDate);
      await tester.tap(
        find.byKey(const ValueKey('employee-service-event-submit')),
      );
      await tester.pumpAndSettle();
      expect(postedBodies, hasLength(1));
      expect(find.text('The event could not be recorded. Retry with the same values.'), findsOneWidget);

      await tester.tap(add);
      await tester.pumpAndSettle();
      await _fillServiceEvent(
        tester,
        reason: startReason,
        reference: startReference,
        date: startDate,
      );
      await tester.tap(
        find.byKey(const ValueKey('employee-service-event-submit')),
      );
      await tester.pumpAndSettle();
      expect(postedBodies, hasLength(2));
      expect(postedBodies[1], postedBodies[0]);
      expect(postedOperationIds[1], postedOperationIds[0]);
      expect(postedVersions, ['0', '0']);
      expect(postedBodies.last['effective_on'], startDateText);
      expect(events, hasLength(1));

      Future<void> recordNext({
        required String type,
        required String reason,
        required String reference,
        required DateTime date,
        required int expectedVersion,
      }) async {
        await tester.tap(find.byKey(
          const ValueKey('employee-service-history-add-event'),
        ));
        await tester.pumpAndSettle();
        await _fillServiceEvent(
          tester,
          reason: reason,
          reference: reference,
          date: date,
        );
        await tester.tap(
          find.byKey(const ValueKey('employee-service-event-submit')),
        );
        await tester.pumpAndSettle();
        expect(postedBodies.last['event_type'], type);
        expect(postedBodies.last['effective_on'], date.toIso8601String().substring(0, 10));
        expect(postedVersions.last, '$expectedVersion');
      }

      final terminationDate = startDate.add(const Duration(days: 1));
      await recordNext(
        type: 'terminated',
        reason: 'Synthetic termination reason',
        reference: 'SYNTH-TERMINATION-REF',
        date: terminationDate,
        expectedVersion: 1,
      );
      final rehireDate = terminationDate.add(const Duration(days: 1));
      await recordNext(
        type: 'rehired',
        reason: 'Synthetic rehire reason',
        reference: 'SYNTH-REHIRE-REF',
        date: rehireDate,
        expectedVersion: 2,
      );
      expect(events.map((event) => event['event_type']), [
        'service_started',
        'terminated',
        'rehired',
      ]);
      expect(events.map((event) => event['event_version']), [1, 2, 3]);
      expect(find.text('The next event date must be after ${rehireDate.toIso8601String().substring(0, 10)}.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'stale-version conflict reloads history and retry uses a fresh operation ID and current version',
    (tester) async {
      var events = <Map<String, dynamic>>[
        _event(1, 'service_started', '2020-01-01'),
      ];
      var conflictNextPost = true;
      final postedBodies = <Map<String, dynamic>>[];
      final postedOperationIds = <String>[];
      final postedVersions = <String>[];
      var reads = 0;
      final client = MockClient((request) async {
        expect(
          request.headers['authorization'],
          'Bearer service-history-widget-session',
        );
        if (request.method == 'GET' && request.url.path == _eventPath) {
          reads++;
          return _json({'version': events.length, 'events': events}, 200);
        }
        expect(request.method, 'POST');
        final body =
            Map<String, dynamic>.from(jsonDecode(request.body) as Map);
        postedBodies.add(body);
        postedOperationIds.add(request.headers['x-operation-id']!);
        postedVersions.add(request.headers['if-match']!);
        if (conflictNextPost) {
          conflictNextPost = false;
          events = [
            ...events,
            _event(2, 'terminated', '2020-01-03',
                reason: 'Concurrent termination', reference: 'SYNTH-CONCURRENT'),
          ];
          return _json({'error': 'employee_conflict'}, 409);
        }
        final version = events.length + 1;
        final event = _event(
          version,
          body['event_type'] as String,
          body['effective_on'] as String,
          reason: body['reason'] as String,
          reference: (body['source'] as Map)['reference'] as String,
        );
        events = [...events, event];
        return _json({'event': event, 'version': version}, 201);
      });

      await _openServiceHistory(tester, client);
      expect(reads, 1);
      await tester.tap(find.byKey(
        const ValueKey('employee-service-history-add-event'),
      ));
      await tester.pumpAndSettle();
      const reason = 'Synthetic follow-up reason';
      const reference = 'SYNTH-FOLLOW-UP-REFERENCE';
      await _fillServiceEvent(
        tester,
        reason: reason,
        reference: reference,
        date: DateTime(2020, 1, 2),
      );
      await tester.tap(
        find.byKey(const ValueKey('employee-service-event-submit')),
      );
      await tester.pumpAndSettle();
      expect(postedBodies.single['event_type'], 'terminated');
      expect(postedVersions.single, '1');
      expect(reads, 2);
      expect(find.text('Record Rehire'), findsOneWidget);
      expect(find.textContaining('Concurrent termination'), findsOneWidget);
      expect(
        find.text('The service history changed. It was reloaded; review it before retrying.'),
        findsOneWidget,
      );

      await tester.tap(find.byKey(
        const ValueKey('employee-service-history-add-event'),
      ));
      await tester.pumpAndSettle();
      await _fillServiceEvent(
        tester,
        reason: reason,
        reference: reference,
        date: DateTime(2020, 1, 4),
      );
      await tester.tap(
        find.byKey(const ValueKey('employee-service-event-submit')),
      );
      await tester.pumpAndSettle();
      expect(postedBodies, hasLength(2));
      expect(postedBodies.last['event_type'], 'rehired');
      expect(postedBodies.last['reason'], reason);
      expect(
        (postedBodies.last['source'] as Map)['reference'],
        reference,
      );
      expect(postedBodies.last['effective_on'], '2020-01-04');
      expect(postedVersions, ['1', '2']);
      expect(postedOperationIds[1], isNot(postedOperationIds[0]));
      expect(events.map((event) => event['event_type']), [
        'service_started',
        'terminated',
        'rehired',
      ]);
      expect(events.map((event) => event['event_version']), [1, 2, 3]);
      expect(tester.takeException(), isNull);
    },
  );

  for (final localeCase in [
    (
      locale: const Locale('ar'),
      unknownLabel: 'حدث خدمة غير معروف',
      terminationLabel: 'إنهاء الخدمة',
      rehireLabel: 'إعادة التوظيف',
    ),
    (
      locale: const Locale('en'),
      unknownLabel: 'Unknown service event',
      terminationLabel: 'Service termination',
      rehireLabel: 'Rehire',
    ),
    (
      locale: const Locale('fr'),
      unknownLabel: 'Événement de service inconnu',
      terminationLabel: 'Fin de service',
      rehireLabel: 'Réembauche',
    ),
  ]) {
    testWidgets(
      'localizes unknown service event type and preserves known labels in ${localeCase.locale.languageCode}',
      (tester) async {
        const rawUnknownType = 'future_service_event_v9';
        final events = [
          _event(1, 'service_started', '2020-01-01'),
          _event(2, 'terminated', '2020-01-02'),
          _event(3, 'rehired', '2020-01-03'),
          _event(4, rawUnknownType, '2020-01-04'),
        ];
        final client = MockClient((request) async {
          expect(request.method, 'GET');
          return _json({'version': events.length, 'events': events}, 200);
        });

        await _openServiceHistory(tester, client, locale: localeCase.locale);

        expect(find.text(localeCase.unknownLabel), findsOneWidget);
        expect(find.text(localeCase.terminationLabel), findsOneWidget);
        expect(find.text(localeCase.rehireLabel), findsOneWidget);
        expect(find.text(rawUnknownType), findsNothing);
        expect(
          find.textContaining('service-history-actor'),
          findsWidgets,
        );
        expect(find.textContaining('SYNTH-SERVICE-REF'), findsWidgets);
        expect(
          find.byKey(const ValueKey('employee-service-history-add-event')),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }
}
