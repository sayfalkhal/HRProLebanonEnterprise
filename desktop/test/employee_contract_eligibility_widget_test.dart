import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/application/providers.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/l10n/generated/app_localizations.dart';
import 'package:hrpro_desktop/presentation/employee_contract_eligibility.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _EligibilitySession extends SessionController {
  @override
  String? build() => 'eligibility-event-widget-session';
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
const _contractId = '92000000-0000-4000-a000-000000000001';
const _eventsPath =
    '/v1/companies/company-id/employees/$_employeeId/contracts/$_contractId/eligibility-events';

EmployeeRecord _employee({
  bool canManage = true,
  bool canReadSensitive = true,
}) => EmployeeRecord(
  id: _employeeId,
  employeeNo: 'ELG-001',
  status: 'active',
  hireDate: '2024-01-01',
  version: 3,
  canManage: canManage,
  canReadSensitive: canReadSensitive,
  personal: const {
    'name_ar': 'موظف اختبار',
    'name_en': 'Test employee',
    'name_fr': 'Employé test',
  },
);

Map<String, dynamic> _event(
  int version,
  String eligibility,
  String effectiveOn,
) => {
  'id': version,
  'event_version': version,
  'effective_on': effectiveOn,
  'eligibility': eligibility,
  'actor_id': '94000000-0000-4000-a000-000000000001',
  'recorded_at': '2026-12-04T12:00:00Z',
};

Map<String, dynamic> _contract({String? endsOn = '2030-12-31'}) => {
  'id': _contractId,
  'starts_on': '2020-01-01',
  'ends_on': endsOn,
  'status': 'terminated',
  'version': 9,
  'details': {'position_title': 'Synthetic contract'},
};

Widget _app(
  HostClient host, {
  required EmployeeRecord employee,
  bool canManage = true,
  Locale locale = const Locale('en'),
  Map<String, dynamic>? contract,
}) => ProviderScope(
  overrides: [
    sessionProvider.overrideWith(_EligibilitySession.new),
    hostProvider.overrideWithValue(host),
  ],
  child: MaterialApp(
    locale: locale,
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    home: Scaffold(
      body: Center(
        child: EmployeeContractEligibilityDialog(
          company: _company,
          employee: employee,
          contract: contract ?? _contract(),
          canManage: canManage,
        ),
      ),
    ),
  ),
);

Future<void> _pump(
  WidgetTester tester,
  MockClient client, {
  required EmployeeRecord employee,
  bool canManage = true,
  Locale locale = const Locale('en'),
  Map<String, dynamic>? contract,
}) async {
  addTearDown(client.close);
  tester.view.physicalSize = const Size(1100, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    _app(
      HostClient(
        Uri.parse('https://server200:8788'),
        client,
        allowLoopbackHttp: false,
      ),
      employee: employee,
      canManage: canManage,
      locale: locale,
      contract: contract,
    ),
  );
  await tester.pumpAndSettle();
}

Future<String> _chooseDate(
  WidgetTester tester, {
  Locale locale = const Locale('en'),
}) async {
  await tester.tap(find.byKey(const ValueKey('contract-eligibility-choose-date')));
  await tester.pumpAndSettle();
  final day = find.byWidgetPredicate(
    (widget) =>
        widget is Text && (widget.data == '15' || widget.data == '١٥'),
  ).last;
  await tester.tap(day);
  await tester.pumpAndSettle();
  await tester.tap(find.text(locale.languageCode == 'ar' ? 'موافق' : 'OK'));
  await tester.pumpAndSettle();
  final date = tester.widget<OutlinedButton>(
    find.byKey(const ValueKey('contract-eligibility-choose-date')),
  );
  // The displayed label is the user-confirmed ISO date; read it from the Text child.
  final label = (date.child as Row).children.whereType<Text>().first.data!;
  return label;
}

void main() {
  testWidgets('sensitive read sees history while manage is required to append', (
    tester,
  ) async {
    var gets = 0;
    final client = MockClient((request) async {
      expect(request.method, 'GET');
      expect(request.url.path, _eventsPath);
      gets++;
      return _json({'version': 0, 'events': []}, 200);
    });
    await _pump(
      tester,
      client,
      employee: _employee(canManage: false, canReadSensitive: true),
      canManage: false,
    );
    expect(gets, 1);
    expect(find.text('No eligibility events recorded.'), findsOneWidget);
    expect(find.byKey(const ValueKey('contract-eligibility-save')), findsNothing);
  });

  testWidgets('manage without sensitive read cannot load history or append', (
    tester,
  ) async {
    var requests = 0;
    final client = MockClient((_) async {
      requests++;
      return _json({'version': 0, 'events': []}, 200);
    });
    await _pump(
      tester,
      client,
      employee: _employee(canManage: true, canReadSensitive: false),
    );
    expect(requests, 0);
    expect(find.textContaining('requires sensitive-data access'), findsOneWidget);
    expect(find.byKey(const ValueKey('contract-eligibility-save')), findsNothing);
  });

  testWidgets('picker bounds respect explicit interval and event chronology', (
    tester,
  ) async {
    final client = MockClient((request) async {
      expect(request.method, 'GET');
      return _json({'version': 1, 'events': [_event(1, 'eligible', '2026-12-01')]}, 200);
    });
    await _pump(
      tester,
      client,
      employee: _employee(),
      contract: _contract(endsOn: '2027-03-04'),
    );
    await tester.tap(find.byKey(const ValueKey('contract-eligibility-choose-date')));
    await tester.pumpAndSettle();
    final picker = tester.widget<DatePickerDialog>(find.byType(DatePickerDialog));
    expect(picker.firstDate, DateTime(2026, 12, 2));
    expect(picker.lastDate, DateTime(2027, 3, 4));
  });

  testWidgets('open-ended contract picker uses the supported upper bound', (
    tester,
  ) async {
    final client = MockClient((request) async {
      expect(request.method, 'GET');
      return _json({'version': 0, 'events': []}, 200);
    });
    await _pump(
      tester,
      client,
      employee: _employee(),
      contract: _contract(endsOn: null),
    );
    await tester.tap(find.byKey(const ValueKey('contract-eligibility-choose-date')));
    await tester.pumpAndSettle();
    final picker = tester.widget<DatePickerDialog>(find.byType(DatePickerDialog));
    expect(picker.firstDate, DateTime(2020, 1, 1));
    expect(picker.lastDate, DateTime(9999, 12, 31));
  });

  testWidgets('append uses exact event route body version and operation ID', (
    tester,
  ) async {
    final posts = <http.Request>[];
    var getCount = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET') {
        expect(request.url.path, _eventsPath);
        expect(request.url.queryParameters, isEmpty);
        getCount++;
        final saved = posts.isNotEmpty
            ? jsonDecode(posts.last.body) as Map<String, dynamic>
            : null;
        return _json(
          {
            'version': getCount == 1 ? 0 : 1,
            'events': getCount == 1
                ? []
                : [
                    _event(
                      1,
                      saved!['eligibility'] as String,
                      saved['effective_on'] as String,
                    ),
                  ],
          },
          200,
        );
      }
      posts.add(request);
      expect(request.method, 'POST');
      expect(request.url.path, _eventsPath);
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      return _json(
        {
          'event': _event(
            1,
            body['eligibility'] as String,
            body['effective_on'] as String,
          ),
          'version': 1,
        },
        201,
      );
    });
    await _pump(tester, client, employee: _employee());
    await tester.tap(find.byKey(const ValueKey('contract-eligibility-value')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Eligible').last);
    await tester.pumpAndSettle();
    final date = await _chooseDate(tester);
    await tester.tap(find.byKey(const ValueKey('contract-eligibility-save')));
    await tester.pumpAndSettle();

    expect(posts, hasLength(1));
    expect(posts.single.headers['if-match'], '0');
    expect(posts.single.headers['x-operation-id'], isNotEmpty);
    expect(
      jsonDecode(posts.single.body),
      {'eligibility': 'eligible', 'effective_on': date},
    );
    expect(find.text('Eligible'), findsOneWidget);
    expect(
      find.text('94000000-0000-4000-a000-000000000001'),
      findsOneWidget,
    );
    expect(find.textContaining(date), findsOneWidget);
    expect(getCount, 2);
  });

  testWidgets('ambiguous retry reuses operation ID and exact request', (
    tester,
  ) async {
    final posts = <http.Request>[];
    var getCount = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET') {
        getCount++;
        final saved = posts.length > 1
            ? jsonDecode(posts.last.body) as Map<String, dynamic>
            : null;
        return _json(
          {
            'version': getCount == 1 ? 0 : 1,
            'events': getCount == 1
                ? []
                : [
                    _event(
                      1,
                      saved!['eligibility'] as String,
                      saved['effective_on'] as String,
                    ),
                  ],
          },
          200,
        );
      }
      posts.add(request);
      if (posts.length == 1) throw http.ClientException('synthetic response lost');
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      return _json(
        {
          'event': _event(
            1,
            body['eligibility'] as String,
            body['effective_on'] as String,
          ),
          'version': 1,
        },
        201,
      );
    });
    await _pump(tester, client, employee: _employee());
    await tester.tap(find.byKey(const ValueKey('contract-eligibility-value')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Eligible').last);
    await tester.pumpAndSettle();
    final date = await _chooseDate(tester);
    await tester.tap(find.byKey(const ValueKey('contract-eligibility-save')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('eligibility-error')), findsOneWidget);
    expect(
      find.text('Could not record the eligibility event. Review the history, then retry with the same values.'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('contract-eligibility-save')));
    await tester.pumpAndSettle();

    expect(posts, hasLength(2));
    expect(posts[0].headers['x-operation-id'], posts[1].headers['x-operation-id']);
    expect(posts[0].headers['if-match'], posts[1].headers['if-match']);
    expect(posts[0].body, posts[1].body);
    expect(jsonDecode(posts.first.body), {
      'eligibility': 'eligible',
      'effective_on': date,
    });
    expect(getCount, 2);
  });

  testWidgets('intentional eligibility change gets a fresh operation ID', (
    tester,
  ) async {
    final posts = <http.Request>[];
    var getCount = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET') {
        getCount++;
        final saved = posts.length > 1
            ? jsonDecode(posts.last.body) as Map<String, dynamic>
            : null;
        return _json(
          {
            'version': getCount == 1 ? 0 : 1,
            'events': getCount == 1
                ? []
                : [
                    _event(
                      1,
                      saved!['eligibility'] as String,
                      saved['effective_on'] as String,
                    ),
                  ],
          },
          200,
        );
      }
      posts.add(request);
      if (posts.length == 1) throw http.ClientException('synthetic response lost');
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      return _json(
        {
          'event': _event(
            1,
            body['eligibility'] as String,
            body['effective_on'] as String,
          ),
          'version': 1,
        },
        201,
      );
    });
    await _pump(tester, client, employee: _employee());
    await tester.tap(find.byKey(const ValueKey('contract-eligibility-value')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Eligible').last);
    await tester.pumpAndSettle();
    final date = await _chooseDate(tester);
    await tester.tap(find.byKey(const ValueKey('contract-eligibility-save')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('contract-eligibility-value')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ineligible').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('contract-eligibility-save')));
    await tester.pumpAndSettle();

    expect(posts, hasLength(2));
    expect(posts[0].headers['x-operation-id'], isNot(posts[1].headers['x-operation-id']));
    expect(posts[0].headers['if-match'], '0');
    expect(posts[1].headers['if-match'], '0');
    expect(jsonDecode(posts[0].body), {
      'eligibility': 'eligible',
      'effective_on': date,
    });
    expect(jsonDecode(posts[1].body), {
      'eligibility': 'ineligible',
      'effective_on': date,
    });
  });

  testWidgets('409 reloads the ledger version and retry uses a new operation', (
    tester,
  ) async {
    final posts = <http.Request>[];
    var getCount = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET') {
        getCount++;
        return _json(
          {
            'version': getCount == 1 ? 0 : 1,
            'events': getCount == 1 ? [] : [_event(1, 'ineligible', '2020-01-01')],
          },
          200,
        );
      }
      posts.add(request);
      if (posts.length == 1) return _json({'error': 'employee_conflict'}, 409);
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      return _json(
        {
          'event': _event(
            2,
            body['eligibility'] as String,
            body['effective_on'] as String,
          ),
          'version': 2,
        },
        201,
      );
    });
    await _pump(tester, client, employee: _employee());
    await tester.tap(find.byKey(const ValueKey('contract-eligibility-value')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Eligible').last);
    await tester.pumpAndSettle();
    await _chooseDate(tester);
    await tester.tap(find.byKey(const ValueKey('contract-eligibility-save')));
    await tester.pumpAndSettle();
    expect(find.textContaining('history changed'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('contract-eligibility-save')));
    await tester.pumpAndSettle();

    expect(posts, hasLength(2));
    expect(posts[0].headers['if-match'], '0');
    expect(posts[1].headers['if-match'], '1');
    expect(posts[0].headers['x-operation-id'], isNot(posts[1].headers['x-operation-id']));
    expect(getCount, 3);
  });

  for (final locale in const [Locale('ar'), Locale('en'), Locale('fr')]) {
    testWidgets('403 write denial is localized for ${locale.languageCode}', (
      tester,
    ) async {
      final client = MockClient((request) async {
        if (request.method == 'GET') return _json({'version': 0, 'events': []}, 200);
        return _json({'error': 'forbidden'}, 403);
      });
      await _pump(tester, client, employee: _employee(), locale: locale);
      await tester.tap(find.byKey(const ValueKey('contract-eligibility-value')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.text(switch (locale.languageCode) {
          'ar' => 'مؤهل',
          'fr' => 'Éligible',
          _ => 'Eligible',
        }).last,
      );
      await tester.pumpAndSettle();
      await _chooseDate(tester, locale: locale);
      await tester.tap(find.byKey(const ValueKey('contract-eligibility-save')));
      await tester.pumpAndSettle();
      expect(
        find.text(switch (locale.languageCode) {
          'ar' => 'لا تملك صلاحية إدارة سجل الأهلية مع قراءة البيانات الحساسة لهذا الموظف.',
          'fr' => 'L’enregistrement exige les droits de gestion et l’accès aux données sensibles de cet employé.',
          _ => 'Recording eligibility events requires manage and sensitive-data access for this employee.',
        }),
        findsOneWidget,
      );
    });
  }

  for (final locale in const [Locale('ar'), Locale('en'), Locale('fr')]) {
    testWidgets('eligibility flow localizes for ${locale.languageCode}', (
      tester,
    ) async {
      final client = MockClient((request) async {
        expect(request.method, 'GET');
        return _json({'version': 0, 'events': []}, 200);
      });
      await _pump(tester, client, employee: _employee(), locale: locale);
      expect(
        find.text(switch (locale.languageCode) {
          'ar' => 'سجل أهلية العقد',
          'fr' => 'Historique d’éligibilité du contrat',
          _ => 'Contract eligibility history',
        }),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('contract-eligibility-value')), findsOneWidget);
      expect(find.byKey(const ValueKey('contract-eligibility-save')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
