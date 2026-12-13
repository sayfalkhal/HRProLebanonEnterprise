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

class _LeaveBalanceSession extends SessionController {
  @override
  String? build() => 'leave-balance-test-session';
}

const _leaveBalanceCompany = Company('company-id', 'LB01', {
  'ar': 'شركة اختبار',
  'en': 'Test company',
  'fr': 'Société test',
});
const _employeeLeaveBalancePath =
    '/v1/companies/company-id/employees/employee-id/leave-balances';
const _openingQueuePath = '$_employeeLeaveBalancePath/opening-imports';

EmployeeRecord _leaveBalanceEmployee({
  bool canManage = false,
  bool canReadSensitive = false,
}) => EmployeeRecord(
  id: 'employee-id',
  employeeNo: 'EMP-BALANCE',
  status: 'active',
  hireDate: '2024-01-01',
  version: 1,
  canManage: canManage,
  canReadSensitive: canReadSensitive,
);

Future<void> _pumpEmployeeProfile(
  WidgetTester tester,
  http.Client client, {
  required bool canReadSensitive,
  bool canManage = false,
  Locale locale = const Locale('en'),
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sessionProvider.overrideWith(_LeaveBalanceSession.new),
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
          body: EmployeeProfileDialog(
            company: _leaveBalanceCompany,
            employee: _leaveBalanceEmployee(
              canManage: canManage,
              canReadSensitive: canReadSensitive,
            ),
            canReadSensitive: canReadSensitive,
          ),
        ),
      ),
    ),
  );
}

Map<String, dynamic> _balanceResponse(String type, String asOf, int version) => {
  'leave_type': type,
  'as_of': asOf,
  'balance': '7.125',
  'unit': 'days',
  'ledger_version': version,
  'policy_version': 2,
  'policy_effective_from': '2026-01-01',
};

Map<String, dynamic> _accrualResponse({
  required String effectiveOn,
  int ledgerVersion = 8,
}) => {
  'ledger_version': ledgerVersion,
  'entries': [
    {
      'id': 'accrual-entry-id',
      'event_type': 'accrual',
      'effective_on': effectiveOn,
      'amount': '1.25000',
      'unit': 'days',
      'ledger_version': ledgerVersion - 1,
      'period_start': '2026-01-01',
      'period_end': effectiveOn,
      'policy_id': 'policy-id',
      'policy_version': 2,
      'balance': '8.37500',
    },
    {
      'id': 'expiry-entry-id',
      'event_type': 'expiry',
      'effective_on': effectiveOn,
      'amount': '-0.12500',
      'unit': 'days',
      'ledger_version': ledgerVersion,
      'period_start': '2026-01-01',
      'period_end': effectiveOn,
      'policy_id': 'policy-id',
      'policy_version': 2,
      'allocations': [
        {
          'lot_id': 'source-lot-id',
          'amount': '0.12500',
          'effective_on': '2025-01-01',
          'expires_on': '2026-04-01',
        },
      ],
      'balance': '8.25000',
    },
    {
      'id': 'carryover-entry-id',
      'event_type': 'carryover_expiry',
      'effective_on': effectiveOn,
      'amount': '-0.25',
      'unit': 'days',
      'ledger_version': ledgerVersion,
      'period_start': '2026-01-01',
      'period_end': effectiveOn,
      'policy_id': 'policy-id',
      'policy_version': 2,
      'allocations': [
        {
          'lot_id': 'carryover-source-lot-id',
          'amount': '0.25',
          'effective_on': '2024-01-01',
          'expires_on': null,
        },
      ],
      'balance': '8.0',
    },
    {
      'id': 'cap-entry-id',
      'event_type': 'cap',
      'effective_on': effectiveOn,
      'amount': '-0.5',
      'unit': 'days',
      'ledger_version': ledgerVersion,
      'period_start': '2026-01-01',
      'period_end': effectiveOn,
      'policy_id': 'policy-id',
      'policy_version': 2,
      'allocations': [
        {
          'lot_id': 'cap-source-lot-id',
          'amount': '0.5',
          'effective_on': '2026-01-01',
          'expires_on': '2028-01-01',
        },
      ],
      'balance': '7.5',
    },
  ],
};

Future<void> _openLeaveBalanceTab(
  WidgetTester tester, {
  Locale locale = const Locale('en'),
}) async {
  final tabLabel = switch (locale.languageCode) {
    'ar' => 'رصيد الإجازة',
    'fr' => 'Solde de congé',
    _ => 'Leave Balance',
  };
  final tab = find.text(tabLabel).last;
  await tester.ensureVisible(tab);
  await tester.tap(tab);
  await tester.pumpAndSettle();
}

Future<void> _selectTypeAndCurrentDate(WidgetTester tester, String type) async {
  await tester.tap(
    find.byKey(const ValueKey('employee-leave-balance-type')),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text(type).last);
  await tester.pumpAndSettle();
  await tester.tap(
    find.byKey(const ValueKey('employee-leave-balance-as-of')),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byType(TextButton).last);
  await tester.pumpAndSettle();
}

String _dayText(int day, Locale locale) {
  final value = '$day';
  if (locale.languageCode != 'ar') return value;
  const western = '0123456789';
  const arabicIndic = '٠١٢٣٤٥٦٧٨٩';
  return value.split('').map((digit) {
    final index = western.indexOf(digit);
    return index < 0 ? digit : arabicIndic[index];
  }).join();
}

Future<void> _selectCurrentDateFor(
  WidgetTester tester,
  String key, {
  Locale locale = const Locale('en'),
}) async {
  await tester.tap(find.byKey(ValueKey(key)));
  await tester.pumpAndSettle();
  final today = DateTime.now();
  final dayText = _dayText(today.day, locale);
  final localizedDayFinder = find.text(dayText);
  final dayFinder = localizedDayFinder.evaluate().isNotEmpty
      ? localizedDayFinder
      : find.text('${today.day}');
  await tester.tap(dayFinder.last);
  await tester.pumpAndSettle();
  await tester.tap(find.byType(TextButton).last);
  await tester.pumpAndSettle();
}

Future<void> _selectDifferentAccrualDate(WidgetTester tester) async {
  await tester.tap(
    find.byKey(const ValueKey('employee-leave-balance-accrue-through')),
  );
  await tester.pumpAndSettle();
  final today = DateTime.now();
  final differentDay = today.day == 1 ? today.day + 1 : today.day - 1;
  await tester.tap(find.text('$differentDay').last);
  await tester.pumpAndSettle();
  await tester.tap(find.byType(TextButton).last);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'balance GET sends explicit type and date, preserves decimal, and clears on unresolved response',
    (tester) async {
      final requests = <Uri>[];
      final client = MockClient((request) async {
        expect(request.method, 'GET');
        expect(request.headers['authorization'], 'Bearer leave-balance-test-session');
        expect(
          request.url.path,
          '/v1/companies/company-id/employees/employee-id/leave-balances',
        );
        requests.add(request.url);
        final type = request.url.queryParameters['leave_type'];
        final asOf = request.url.queryParameters['as_of'];
        expect(asOf, matches(RegExp(r'^\d{4}-\d{2}-\d{2}$')));
        if (type == 'annual') {
          return http.Response(
            jsonEncode({
              'leave_type': 'annual',
              'as_of': asOf,
              'balance': '7.125',
              'unit': 'days',
              'ledger_version': 4,
              'policy_version': 2,
              'policy_effective_from': '2026-01-01',
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        expect(type, 'sick');
        return http.Response(
          jsonEncode({'error': 'leave_balance_unresolved'}),
          409,
          headers: {'content-type': 'application/json'},
        );
      });
      addTearDown(client.close);

      await _pumpEmployeeProfile(
        tester,
        client,
        canReadSensitive: true,
      );
      await _openLeaveBalanceTab(tester);
      await _selectTypeAndCurrentDate(tester, 'Annual');
      await tester.tap(
        find.byKey(const ValueKey('employee-leave-balance-load')),
      );
      await tester.pumpAndSettle();

      expect(requests, hasLength(1));
      expect(requests.single.queryParameters.keys.toSet(), {
        'leave_type',
        'as_of',
      });
      expect(requests.single.queryParameters['leave_type'], 'annual');
      expect(find.byKey(const ValueKey('employee-leave-balance-value')),
          findsOneWidget);
      expect(find.text('7.125'), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey('employee-leave-balance-type')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sick').last);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('employee-leave-balance-result')),
        findsNothing,
      );
      await tester.tap(
        find.byKey(const ValueKey('employee-leave-balance-load')),
      );
      await tester.pumpAndSettle();

      expect(requests, hasLength(2));
      expect(requests.last.queryParameters['leave_type'], 'sick');
      expect(
        find.text(
          'No unique applicable policy was found or eligibility history could not be resolved. No balance is shown.',
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('employee-leave-balance-result')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('employee-leave-balance-value')),
        findsNothing,
      );
    },
  );

  testWidgets('balance tab requires sensitive read access', (tester) async {
    var requests = 0;
    final client = MockClient((request) async {
      requests++;
      return http.Response('{}', 200);
    });
    addTearDown(client.close);

    await _pumpEmployeeProfile(
      tester,
      client,
      canReadSensitive: false,
      canManage: true,
    );
    await _openLeaveBalanceTab(tester);

    expect(
      find.byKey(const ValueKey('employee-leave-balance-load')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('employee-leave-balance-accrue')),
      findsNothing,
    );
    expect(requests, 0);
  });

  testWidgets('accrual action requires manage and sensitive read', (tester) async {
    var requests = 0;
    final client = MockClient((request) async {
      requests++;
      return http.Response('{}', 200);
    });
    addTearDown(client.close);

    await _pumpEmployeeProfile(
      tester,
      client,
      canReadSensitive: true,
      canManage: false,
    );
    await _openLeaveBalanceTab(tester);

    expect(
      find.byKey(const ValueKey('employee-leave-balance-accrue')),
      findsNothing,
    );
    expect(requests, 0);
  });

  testWidgets('accrual stays disabled until a resolved same-type version loads', (
    tester,
  ) async {
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _openingQueuePath) {
        return http.Response(
          jsonEncode({'requests': []}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      expect(request.method, 'GET');
      expect(request.url.path, _employeeLeaveBalancePath);
      return http.Response(
        jsonEncode({'error': 'leave_balance_unresolved'}),
        409,
        headers: {'content-type': 'application/json'},
      );
    });
    addTearDown(client.close);

    await _pumpEmployeeProfile(
      tester,
      client,
      canReadSensitive: true,
      canManage: true,
    );
    await _openLeaveBalanceTab(tester);
    await _selectTypeAndCurrentDate(tester, 'Annual');
    await tester.ensureVisible(
      find.byKey(const ValueKey('employee-leave-balance-load')),
    );
    await tester.tap(find.byKey(const ValueKey('employee-leave-balance-load')));
    await tester.pumpAndSettle();
    await _selectCurrentDateFor(
      tester,
      'employee-leave-balance-accrue-through',
    );

    expect(
      tester.widget<FilledButton>(
        find.byKey(const ValueKey('employee-leave-balance-accrue')),
      ).onPressed,
      isNull,
    );
    expect(
      find.textContaining('choose and load an earlier resolved date'),
      findsOneWidget,
    );
  });

  for (final locale in const [Locale('en'), Locale('ar'), Locale('fr')]) {
    testWidgets(
      'accrual POST renders exact reductions and allocations (${locale.languageCode})',
      (tester) async {
        final posts = <http.Request>[];
        final bodies = <Map<String, dynamic>>[];
        final operationIds = <String>[];
        var balanceReads = 0;
        final client = MockClient((request) async {
          if (request.method == 'GET' && request.url.path == _openingQueuePath) {
            return http.Response(
              jsonEncode({'requests': []}),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          if (request.method == 'GET' &&
              request.url.path == _employeeLeaveBalancePath) {
            balanceReads++;
            return http.Response(
              jsonEncode(
                _balanceResponse(
                  request.url.queryParameters['leave_type']!,
                  request.url.queryParameters['as_of']!,
                  7,
                ),
              ),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          if (request.method == 'POST' &&
              request.url.path == '$_employeeLeaveBalancePath/accruals') {
            posts.add(request);
            bodies.add(Map<String, dynamic>.from(jsonDecode(request.body) as Map));
            operationIds.add(request.headers['x-operation-id']!);
            expect(request.headers['if-match'], '7');
            expect(request.headers['content-type'], 'application/json');
            return http.Response(
              jsonEncode(
                _accrualResponse(
                  effectiveOn: bodies.last['through_date'] as String,
                ),
              ),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          return http.Response(jsonEncode({'error': 'not_found'}), 404);
        });
        addTearDown(client.close);

        await _pumpEmployeeProfile(
          tester,
          client,
          canReadSensitive: true,
          canManage: true,
          locale: locale,
        );
        await _openLeaveBalanceTab(tester, locale: locale);
        final annual = switch (locale.languageCode) {
          'ar' => 'سنوية',
          'fr' => 'Annuelle',
          _ => 'Annual',
        };
        await _selectTypeAndCurrentDate(tester, annual);
        await tester.ensureVisible(
          find.byKey(const ValueKey('employee-leave-balance-load')),
        );
        await tester.tap(find.byKey(const ValueKey('employee-leave-balance-load')));
        await tester.pumpAndSettle();
        await _selectCurrentDateFor(
          tester,
          'employee-leave-balance-accrue-through',
          locale: locale,
        );
        final action = find.byKey(
          const ValueKey('employee-leave-balance-accrue'),
        );
        await tester.ensureVisible(action);
        await tester.tap(action);
        await tester.pumpAndSettle();

        expect(posts, hasLength(1));
        expect(balanceReads, 1);
        expect(posts.single.url.path, '$_employeeLeaveBalancePath/accruals');
        expect(bodies.single.keys.toSet(), {'leave_type', 'through_date'});
        expect(bodies.single['leave_type'], 'annual');
        expect(
          bodies.single['through_date'],
          matches(RegExp(r'^\d{4}-\d{2}-\d{2}$')),
        );
        expect(operationIds.single, matches(RegExp(r'^[a-f0-9-]{36}$')));
        final resultCard = find.byKey(
          const ValueKey('employee-leave-balance-accrual-result'),
        );
        await tester.ensureVisible(resultCard);
        await tester.pumpAndSettle();
        expect(
          resultCard,
          findsOneWidget,
        );
        final days = switch (locale.languageCode) {
          'ar' => 'أيام',
          'fr' => 'jours',
          _ => 'days',
        };
        expect(find.text('1.25000 $days'), findsOneWidget);
        expect(find.text('-0.12500 $days'), findsOneWidget);
        expect(find.text('-0.25 $days'), findsOneWidget);
        expect(find.text('-0.5 $days'), findsOneWidget);
        expect(
          find.text('source-lot-id · 0.12500 $days'),
          findsOneWidget,
        );
        expect(
          find.text('carryover-source-lot-id · 0.25 $days'),
          findsOneWidget,
        );
        expect(find.text('cap-source-lot-id · 0.5 $days'), findsOneWidget);
        final effectiveLabel = switch (locale.languageCode) {
          'ar' => 'تاريخ السريان',
          'fr' => 'Date d’effet',
          _ => 'Effective date',
        };
        final expiryLabel = switch (locale.languageCode) {
          'ar' => 'تاريخ الانتهاء',
          'fr' => 'Date d’expiration',
          _ => 'Expiry date',
        };
        final noExpiry = switch (locale.languageCode) {
          'ar' => 'بلا تاريخ انتهاء',
          'fr' => 'Sans date d’expiration',
          _ => 'No expiry date',
        };
        expect(find.text('$effectiveLabel: 2025-01-01'), findsOneWidget);
        expect(find.text('$expiryLabel: 2026-04-01'), findsOneWidget);
        expect(find.text('$expiryLabel: $noExpiry'), findsOneWidget);
        expect(find.textContaining('8.37500'), findsOneWidget);
        expect(
          find.text(
            switch (locale.languageCode) {
              'ar' => 'انتهاء',
              'fr' => 'Expiration',
              _ => 'Expiry',
            },
          ),
          findsOneWidget,
        );
        expect(
          find.text(
            switch (locale.languageCode) {
              'ar' => 'تخفيض الترحيل',
              'fr' => 'Réduction du report',
              _ => 'Carryover reduction',
            },
          ),
          findsOneWidget,
        );
        expect(
          find.text(
            switch (locale.languageCode) {
              'ar' => 'تخفيض سقف الرصيد',
              'fr' => 'Réduction du plafond de solde',
              _ => 'Balance cap reduction',
            },
          ),
          findsOneWidget,
        );
        expect(
          find.text(
            switch (locale.languageCode) {
              'ar' => 'نتيجة الاستحقاق',
              'fr' => 'Résultat des acquisitions',
              _ => 'Accrual result',
            },
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'empty accrual result still shows request context (${locale.languageCode})',
      (tester) async {
        String? throughDate;
        final client = MockClient((request) async {
          if (request.method == 'GET' && request.url.path == _openingQueuePath) {
            return http.Response(jsonEncode({'requests': []}), 200);
          }
          if (request.method == 'GET' &&
              request.url.path == _employeeLeaveBalancePath) {
            final type = request.url.queryParameters['leave_type']!;
            final asOf = request.url.queryParameters['as_of']!;
            return http.Response(
              jsonEncode(_balanceResponse(type, asOf, 7)),
              200,
            );
          }
          if (request.method == 'POST' &&
              request.url.path == '$_employeeLeaveBalancePath/accruals') {
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            throughDate = body['through_date'] as String;
            expect(body.keys.toSet(), {'leave_type', 'through_date'});
            return http.Response(
              jsonEncode({'ledger_version': 7, 'entries': <Object>[]}),
              200,
            );
          }
          return http.Response(jsonEncode({'error': 'not_found'}), 404);
        });
        addTearDown(client.close);

        await _pumpEmployeeProfile(
          tester,
          client,
          canReadSensitive: true,
          canManage: true,
          locale: locale,
        );
        await _openLeaveBalanceTab(tester, locale: locale);
        final annual = switch (locale.languageCode) {
          'ar' => 'سنوية',
          'fr' => 'Annuelle',
          _ => 'Annual',
        };
        await _selectTypeAndCurrentDate(tester, annual);
        await tester.ensureVisible(
          find.byKey(const ValueKey('employee-leave-balance-load')),
        );
        await tester.tap(find.byKey(const ValueKey('employee-leave-balance-load')));
        await tester.pumpAndSettle();
        await _selectCurrentDateFor(
          tester,
          'employee-leave-balance-accrue-through',
          locale: locale,
        );
        final action = find.byKey(
          const ValueKey('employee-leave-balance-accrue'),
        );
        await tester.ensureVisible(action);
        await tester.tap(action);
        await tester.pumpAndSettle();

        final resultCard = find.byKey(
          const ValueKey('employee-leave-balance-accrual-result'),
        );
        await tester.ensureVisible(resultCard);
        await tester.pumpAndSettle();
        final typeLabel = annual;
        final throughLabel = switch (locale.languageCode) {
          'ar' => 'حتى',
          'fr' => 'jusqu’au',
          _ => 'through',
        };
        final emptyMessage = switch (locale.languageCode) {
          'ar' => 'لم تُضف حركات جديدة ضمن هذا الطلب.',
          'fr' => 'Aucune nouvelle écriture n’a été ajoutée par cette demande.',
          _ => 'No new entries were added by this request.',
        };
        expect(throughDate, isNotNull);
        expect(
          find.text('$typeLabel · $throughLabel $throughDate'),
          findsOneWidget,
        );
        expect(find.text(emptyMessage), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'same-input retry preserves operation ID and changed date gets a new ID',
    (tester) async {
      final bodies = <Map<String, dynamic>>[];
      final operationIds = <String>[];
      final versions = <String?>[];
      var attempts = 0;
      var balanceReads = 0;
      final client = MockClient((request) async {
        if (request.method == 'GET' && request.url.path == _openingQueuePath) {
          return http.Response(jsonEncode({'requests': []}), 200);
        }
        if (request.method == 'GET' &&
            request.url.path == _employeeLeaveBalancePath) {
          balanceReads++;
          final asOf = request.url.queryParameters['as_of']!;
          return http.Response(
            jsonEncode(_balanceResponse('annual', asOf, 4)),
            200,
          );
        }
        if (request.method == 'POST' &&
            request.url.path == '$_employeeLeaveBalancePath/accruals') {
          attempts++;
          bodies.add(Map<String, dynamic>.from(jsonDecode(request.body) as Map));
          operationIds.add(request.headers['x-operation-id']!);
          versions.add(request.headers['if-match']);
          if (attempts == 1) {
            throw http.ClientException('Synthetic response lost after commit');
          }
          return http.Response(
            jsonEncode(
              _accrualResponse(
                effectiveOn: bodies.last['through_date'] as String,
                ledgerVersion: 5 + attempts,
              ),
            ),
            200,
          );
        }
        return http.Response(jsonEncode({'error': 'not_found'}), 404);
      });
      addTearDown(client.close);

      await _pumpEmployeeProfile(
        tester,
        client,
        canReadSensitive: true,
        canManage: true,
      );
      await _openLeaveBalanceTab(tester);
      await _selectTypeAndCurrentDate(tester, 'Annual');
      await tester.ensureVisible(
        find.byKey(const ValueKey('employee-leave-balance-load')),
      );
      await tester.tap(find.byKey(const ValueKey('employee-leave-balance-load')));
      await tester.pumpAndSettle();
      await _selectCurrentDateFor(
        tester,
        'employee-leave-balance-accrue-through',
      );
      await tester.tap(find.byKey(const ValueKey('employee-leave-balance-type')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Annual').last);
      await tester.pumpAndSettle();
      final action = find.byKey(
        const ValueKey('employee-leave-balance-accrue'),
      );
      await tester.ensureVisible(action);
      await tester.tap(action);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('employee-leave-balance-accrual-error')),
        findsOneWidget,
      );

      await _selectCurrentDateFor(
        tester,
        'employee-leave-balance-accrue-through',
      );
      await tester.tap(action);
      await tester.pumpAndSettle();
      expect(operationIds, hasLength(2));
      expect(operationIds[0], operationIds[1]);
      expect(versions, ['4', '4']);
      expect(bodies[0], bodies[1]);
      expect(balanceReads, 1);

      await _selectDifferentAccrualDate(tester);
      await tester.tap(action);
      await tester.pumpAndSettle();
      expect(operationIds, hasLength(3));
      expect(operationIds[2], isNot(operationIds[1]));
      expect(bodies[2]['through_date'], isNot(bodies[1]['through_date']));
      expect(versions.last, '7');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('stale conflict refreshes ledger version and rotates operation ID', (
    tester,
  ) async {
    final versions = <String?>[];
    final operationIds = <String>[];
    final bodies = <Map<String, dynamic>>[];
    var balanceReads = 0;
    var attempts = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _openingQueuePath) {
        return http.Response(jsonEncode({'requests': []}), 200);
      }
      if (request.method == 'GET' &&
          request.url.path == _employeeLeaveBalancePath) {
        balanceReads++;
        final asOf = request.url.queryParameters['as_of']!;
        return http.Response(
          jsonEncode(_balanceResponse('annual', asOf, balanceReads == 1 ? 7 : 8)),
          200,
        );
      }
      if (request.method == 'POST' &&
          request.url.path == '$_employeeLeaveBalancePath/accruals') {
        attempts++;
        versions.add(request.headers['if-match']);
        operationIds.add(request.headers['x-operation-id']!);
        bodies.add(Map<String, dynamic>.from(jsonDecode(request.body) as Map));
        if (attempts == 1) {
          return http.Response(
            jsonEncode({'error': 'employee_conflict'}),
            409,
          );
        }
        return http.Response(
          jsonEncode(
            _accrualResponse(
              effectiveOn: bodies.last['through_date'] as String,
              ledgerVersion: 9,
            ),
          ),
          200,
        );
      }
      return http.Response(jsonEncode({'error': 'not_found'}), 404);
    });
    addTearDown(client.close);

    await _pumpEmployeeProfile(
      tester,
      client,
      canReadSensitive: true,
      canManage: true,
    );
    await _openLeaveBalanceTab(tester);
    await _selectTypeAndCurrentDate(tester, 'Annual');
    await tester.ensureVisible(
      find.byKey(const ValueKey('employee-leave-balance-load')),
    );
    await tester.tap(find.byKey(const ValueKey('employee-leave-balance-load')));
    await tester.pumpAndSettle();
    await _selectCurrentDateFor(
      tester,
      'employee-leave-balance-accrue-through',
    );
    final action = find.byKey(
      const ValueKey('employee-leave-balance-accrue'),
    );
    await tester.ensureVisible(action);
    await tester.tap(action);
    await tester.pumpAndSettle();

    expect(versions, ['7']);
    expect(balanceReads, 2);
    expect(
      find.textContaining('The ledger version was refreshed.'),
      findsOneWidget,
    );
    expect(tester.widget<FilledButton>(action).onPressed, isNotNull);
    await tester.tap(action);
    await tester.pumpAndSettle();

    expect(versions, ['7', '8']);
    expect(operationIds, hasLength(2));
    expect(operationIds[0], isNot(operationIds[1]));
    expect(bodies[0], bodies[1]);
    final resultCard = find.byKey(
      const ValueKey('employee-leave-balance-accrual-result'),
    );
    await tester.ensureVisible(resultCard);
    await tester.pumpAndSettle();
    expect(resultCard, findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
