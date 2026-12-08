import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/application/providers.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/l10n/generated/app_localizations.dart';
import 'package:hrpro_desktop/presentation/employee_leave_balance_adjustment_workflow.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _AdjustmentSession extends SessionController {
  @override
  String? build() => 'leave-adjustment-widget-session';
}

const _company = Company('company-id', 'LB01', {
  'ar': 'شركة الاختبار',
  'en': 'Test company',
  'fr': 'Société test',
});
const _employee = EmployeeRecord(
  id: 'employee-id',
  employeeNo: 'ADJUST-01',
  status: 'active',
  hireDate: '2025-01-01',
  version: 4,
  canManage: true,
  canReadSensitive: true,
);
const _balancePath =
    '/v1/companies/company-id/employees/employee-id/leave-balances';
const _candidatePath = '$_balancePath/allocation-candidates';
const _adjustmentPath = '$_balancePath/adjustments';
const _lotId = '94000000-0000-4000-a000-000000000001';

http.Response _json(Object value, int status) => http.Response.bytes(
  utf8.encode(jsonEncode(value)),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

Map<String, dynamic> _balance({
  required String effectiveOn,
  int ledgerVersion = 14,
}) => {
  'leave_type': 'annual',
  'as_of': effectiveOn,
  'balance': '7.125',
  'unit': 'days',
  'ledger_version': ledgerVersion,
  'policy_version': 2,
  'policy_effective_from': '2026-01-01',
};

Map<String, dynamic> _candidateResponse({
  int ledgerVersion = 12,
  String available = '2.000',
  bool includeCandidate = true,
  List<Map<String, dynamic>>? candidates,
}) => {
  'ledger_version': ledgerVersion,
  'candidates': candidates ?? [
    if (includeCandidate)
      {
        'lot_id': _lotId,
        'available': available,
        'unit': 'days',
        'effective_on': '2026-01-01',
        'expires_on': '2027-01-01',
      },
  ],
};

Map<String, dynamic> _adjustmentReceipt({
  required String effectiveOn,
  int ledgerVersion = 13,
}) => {
  'entry': {
    'id': 'adjustment-entry-id',
    'event_type': 'adjustment',
    'effective_on': effectiveOn,
    'amount': '-1.25',
    'unit': 'days',
    'ledger_version': ledgerVersion,
  },
  'balance': '6.00',
  'ledger_version': ledgerVersion,
};

Future<void> _mountAdjustment(
  WidgetTester tester,
  http.Client client, {
  Locale locale = const Locale('en'),
  EmployeeRecord employee = _employee,
}) async {
  addTearDown(client.close);
  await tester.binding.setSurfaceSize(const Size(1100, 1200));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sessionProvider.overrideWith(_AdjustmentSession.new),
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
          body: SingleChildScrollView(
            child: EmployeeLeaveBalanceAdjustmentWorkflow(
              company: _company,
              employee: employee,
              leaveType: 'annual',
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<String> _fillAdjustmentForm(
  WidgetTester tester, {
  String amount = '-1.25',
}) async {
  await tester.enterText(
    find.byKey(const ValueKey('employee-leave-adjustment-amount')),
    amount,
  );
  await tester.tap(find.byKey(const ValueKey('employee-leave-adjustment-unit')));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Days').last);
  await tester.pumpAndSettle();

  await tester.tap(
    find.byKey(const ValueKey('employee-leave-adjustment-effective-on')),
  );
  await tester.pumpAndSettle();
  final today = DateTime.now();
  await tester.tap(find.text('${today.day}').last);
  await tester.pumpAndSettle();
  await tester.tap(find.text('OK'));
  await tester.pumpAndSettle();

  await tester.enterText(
    find.byKey(const ValueKey('employee-leave-adjustment-source-kind')),
    'manager_adjustment',
  );
  await tester.enterText(
    find.byKey(const ValueKey('employee-leave-adjustment-source-reference')),
    'synthetic-source-001',
  );
  await tester.enterText(
    find.byKey(const ValueKey('employee-leave-adjustment-reason')),
    'Synthetic correction reason',
  );
  return '${today.year.toString().padLeft(4, '0')}-'
      '${today.month.toString().padLeft(2, '0')}-'
      '${today.day.toString().padLeft(2, '0')}';
}

void main() {
  testWidgets('after-days negative adjustment posts explicit scoped lots', (
    tester,
  ) async {
    final requests = <http.Request>[];
    late String effectiveOn;
    final client = MockClient((request) async {
      requests.add(request);
      if (request.method == 'GET' && request.url.path == _candidatePath) {
        return _json(_candidateResponse(), 200);
      }
      if (request.method == 'POST' && request.url.path == _adjustmentPath) {
        return _json(_adjustmentReceipt(effectiveOn: effectiveOn), 200);
      }
      fail('Unexpected request ${request.method} ${request.url}');
    });

    await _mountAdjustment(tester, client);
    effectiveOn = await _fillAdjustmentForm(tester);
    await tester.tap(
      find.byKey(const ValueKey('employee-leave-adjustment-submit')),
    );
    await tester.pumpAndSettle();

    final candidateRequest = requests.single;
    expect(candidateRequest.method, 'GET');
    expect(candidateRequest.url.path, _candidatePath);
    expect(candidateRequest.url.queryParameters, {
      'leave_type': 'annual',
      'effective_on': effectiveOn,
    });
    expect(find.byKey(ValueKey('employee-leave-adjustment-allocation-$_lotId')),
        findsOneWidget);
    expect(find.text('2.000 days'), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey('employee-leave-adjustment-fill-oldest')),
    );
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(
        find.byKey(ValueKey('employee-leave-adjustment-allocation-$_lotId')),
      ).controller!.text,
      '1.25',
    );
    await tester.tap(
      find.byKey(const ValueKey('employee-leave-adjustment-submit')),
    );
    await tester.pumpAndSettle();

    final post = requests.last;
    expect(post.method, 'POST');
    expect(post.url.path, _adjustmentPath);
    expect(post.headers['if-match'], '12');
    expect(post.headers['x-operation-id'], matches(RegExp(r'^[a-f0-9-]{36}$')));
    expect(jsonDecode(post.body), {
      'leave_type': 'annual',
      'amount': '-1.25',
      'unit': 'days',
      'effective_on': effectiveOn,
      'source': {
        'kind': 'manager_adjustment',
        'reference': 'synthetic-source-001',
      },
      'reason': 'Synthetic correction reason',
      'allocations': [
        {'lot_id': _lotId, 'amount': '1.25'},
      ],
    });
    expect(find.text('Adjustment recorded'), findsOneWidget);
    expect(find.text('6.00'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('oldest-first helper allocates across FIFO candidates and receipt keeps them visible', (
    tester,
  ) async {
    final requests = <http.Request>[];
    late String effectiveOn;
    const oldestLot = '94000000-0000-4000-a000-000000000002';
    const newerLot = '94000000-0000-4000-a000-000000000003';
    final client = MockClient((request) async {
      requests.add(request);
      if (request.method == 'GET' && request.url.path == _candidatePath) {
        return _json(_candidateResponse(candidates: [
          {
            'lot_id': oldestLot,
            'available': '2.000',
            'unit': 'days',
            'effective_on': '2025-01-01',
            'expires_on': '2027-01-01',
          },
          {
            'lot_id': newerLot,
            'available': '2.000',
            'unit': 'days',
            'effective_on': '2026-01-01',
            'expires_on': '2028-01-01',
          },
        ]), 200);
      }
      if (request.method == 'POST' && request.url.path == _adjustmentPath) {
        return _json(_adjustmentReceipt(effectiveOn: effectiveOn), 201);
      }
      fail('Unexpected request ${request.method} ${request.url}');
    });

    await _mountAdjustment(tester, client);
    effectiveOn = await _fillAdjustmentForm(tester, amount: '-3');
    await tester.tap(find.byKey(const ValueKey('employee-leave-adjustment-submit')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('employee-leave-adjustment-fill-oldest')));
    await tester.pumpAndSettle();

    expect(
      tester.widget<TextField>(find.byKey(ValueKey('employee-leave-adjustment-allocation-$oldestLot'))).controller!.text,
      '2',
    );
    expect(
      tester.widget<TextField>(find.byKey(ValueKey('employee-leave-adjustment-allocation-$newerLot'))).controller!.text,
      '1',
    );
    await tester.tap(find.byKey(const ValueKey('employee-leave-adjustment-submit')));
    await tester.pumpAndSettle();

    final post = requests.singleWhere((request) => request.method == 'POST');
    expect((jsonDecode(post.body) as Map<String, dynamic>)['allocations'], [
      {'lot_id': oldestLot, 'amount': '2'},
      {'lot_id': newerLot, 'amount': '1'},
    ]);
    expect(find.text('$oldestLot · 2 days'), findsOneWidget);
    expect(find.text('$newerLot · 1 days'), findsOneWidget);
  });

  testWidgets('stale candidate response is discarded after effective date changes', (
    tester,
  ) async {
    final candidateStarted = Completer<void>();
    final heldCandidates = Completer<http.Response>();
    var candidateReads = 0;
    var adjustmentPosts = 0;
    late String originalDate;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _candidatePath) {
        candidateReads++;
        expect(request.url.queryParameters['effective_on'], originalDate);
        candidateStarted.complete();
        return heldCandidates.future;
      }
      if (request.method == 'POST' && request.url.path == _adjustmentPath) {
        adjustmentPosts++;
      }
      fail('A stale candidate response must not reach the adjustment endpoint');
    });

    await _mountAdjustment(tester, client);
    originalDate = await _fillAdjustmentForm(tester);
    await tester.tap(
      find.byKey(const ValueKey('employee-leave-adjustment-submit')),
    );
    await tester.pump();
    await candidateStarted.future;
    await tester.pumpAndSettle();

    final initialDate = DateTime.parse(originalDate);
    final changedDay = initialDate.day < 28
        ? initialDate.day + 1
        : initialDate.day - 1;
    final changedDate = DateTime(
      initialDate.year,
      initialDate.month,
      changedDay,
    );
    final expectedDate =
        '${changedDate.year.toString().padLeft(4, '0')}-'
        '${changedDate.month.toString().padLeft(2, '0')}-'
        '${changedDate.day.toString().padLeft(2, '0')}';
    await tester.tap(
      find.byKey(const ValueKey('employee-leave-adjustment-effective-on')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('$changedDay').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();

    expect(find.textContaining(expectedDate), findsOneWidget);
    heldCandidates.complete(_json(_candidateResponse(), 200));
    await tester.pumpAndSettle();

    expect(candidateReads, 1);
    expect(adjustmentPosts, 0);
    expect(
      find.byKey(ValueKey('employee-leave-adjustment-allocation-$_lotId')),
      findsNothing,
    );
    expect(find.text('Recorded lot allocations'), findsOneWidget);
    expect(find.text('$_lotId · 1.25 days'), findsOneWidget);
    expect(find.textContaining(expectedDate), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('expiry-none candidate conflict uses FIFO without allocations', (
    tester,
  ) async {
    final requests = <http.Request>[];
    late String effectiveOn;
    final client = MockClient((request) async {
      requests.add(request);
      if (request.method == 'GET' && request.url.path == _candidatePath) {
        expect(request.url.queryParameters.keys.toSet(), {
          'leave_type',
          'effective_on',
        });
        expect(request.url.queryParameters['leave_type'], 'annual');
        expect(request.url.queryParameters['effective_on'], effectiveOn);
        return _json({'error': 'employee_conflict'}, 409);
      }
      if (request.method == 'GET' && request.url.path == _balancePath) {
        expect(request.url.queryParameters, {
          'leave_type': 'annual',
          'as_of': effectiveOn,
        });
        return _json(_balance(effectiveOn: effectiveOn), 200);
      }
      if (request.method == 'POST' && request.url.path == _adjustmentPath) {
        return _json(_adjustmentReceipt(effectiveOn: effectiveOn), 200);
      }
      fail('Unexpected request ${request.method} ${request.url}');
    });

    await _mountAdjustment(tester, client);
    effectiveOn = await _fillAdjustmentForm(tester);
    await tester.tap(
      find.byKey(const ValueKey('employee-leave-adjustment-submit')),
    );
    await tester.pumpAndSettle();

    final candidateRequest = requests.first;
    expect(candidateRequest.method, 'GET');
    final post = requests.last;
    expect(post.method, 'POST');
    expect(post.headers['if-match'], '14');
    expect(post.headers['x-operation-id'], matches(RegExp(r'^[a-f0-9-]{36}$')));
    final body = jsonDecode(post.body) as Map<String, dynamic>;
    expect(body.keys.toSet(), {
      'leave_type',
      'amount',
      'unit',
      'effective_on',
      'source',
      'reason',
    });
    expect(body['allocations'], isNull);
    expect(
      find.text(
        'The selected rule does not require lot choices; the server will revalidate and allocate FIFO.',
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('empty candidates block the adjustment', (
    tester,
  ) async {
    final requests = <http.Request>[];
    late String effectiveOn;
    final client = MockClient((request) async {
      requests.add(request);
      if (request.method == 'GET' && request.url.path == _candidatePath) {
        expect(request.url.queryParameters, {
          'leave_type': 'annual',
          'effective_on': effectiveOn,
        });
        return _json(_candidateResponse(includeCandidate: false), 200);
      }
      fail('No adjustment or balance request is permitted without an eligible lot');
    });

    await _mountAdjustment(tester, client);
    effectiveOn = await _fillAdjustmentForm(tester);
    await tester.tap(
      find.byKey(const ValueKey('employee-leave-adjustment-submit')),
    );
    await tester.pumpAndSettle();

    expect(requests, hasLength(1));
    expect(find.text('No eligible unexpired positive lots are available for this date.'), findsOneWidget);
    expect(
      tester.widget<FilledButton>(
        find.byKey(const ValueKey('employee-leave-adjustment-submit')),
      ).onPressed,
      isNull,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('manage without sensitive read does not expose the workflow', (
    tester,
  ) async {
    final requests = <http.Request>[];
    final client = MockClient((request) async {
      requests.add(request);
      fail('A caller without both capabilities must not issue API requests');
    });

    await _mountAdjustment(
      tester,
      client,
      employee: const EmployeeRecord(
        id: 'employee-id',
        employeeNo: 'ADJUST-01',
        status: 'active',
        hireDate: '2025-01-01',
        version: 4,
        canManage: true,
        canReadSensitive: false,
      ),
    );

    expect(
      find.byKey(const ValueKey('employee-leave-adjustment-permission-required')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('employee-leave-adjustment-submit')), findsNothing);
    expect(requests, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('scoped candidate 403 blocks mutation and preserves inputs', (
    tester,
  ) async {
    final requests = <http.Request>[];
    late String effectiveOn;
    final client = MockClient((request) async {
      requests.add(request);
      if (request.method == 'GET' && request.url.path == _candidatePath) {
        expect(request.url.queryParameters, {
          'leave_type': 'annual',
          'effective_on': effectiveOn,
        });
        return _json({'error': 'forbidden'}, 403);
      }
      fail('A denied exact-scope candidate read must block all mutations');
    });

    await _mountAdjustment(tester, client);
    effectiveOn = await _fillAdjustmentForm(tester);
    await tester.tap(
      find.byKey(const ValueKey('employee-leave-adjustment-submit')),
    );
    await tester.pumpAndSettle();

    expect(requests, hasLength(1));
    expect(requests.single.url.path, _candidatePath);
    expect(find.textContaining('require employee manage and sensitive-read permission'), findsOneWidget);
    expect(
      tester.widget<TextField>(
        find.byKey(const ValueKey('employee-leave-adjustment-amount')),
      ).controller!.text,
      '-1.25',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('ambiguous expiry-none retry reuses the exact operation', (
    tester,
  ) async {
    final requests = <http.Request>[];
    late String effectiveOn;
    var postCount = 0;
    final client = MockClient((request) async {
      requests.add(request);
      if (request.method == 'GET' && request.url.path == _candidatePath) {
        return _json({'error': 'employee_conflict'}, 409);
      }
      if (request.method == 'GET' && request.url.path == _balancePath) {
        expect(request.url.queryParameters, {
          'leave_type': 'annual',
          'as_of': effectiveOn,
        });
        return _json(_balance(effectiveOn: effectiveOn), 200);
      }
      if (request.method == 'POST' && request.url.path == _adjustmentPath) {
        postCount += 1;
        if (postCount == 1) throw const SocketException('response lost');
        return _json(_adjustmentReceipt(effectiveOn: effectiveOn), 200);
      }
      fail('Unexpected request ${request.method} ${request.url}');
    });

    await _mountAdjustment(tester, client);
    effectiveOn = await _fillAdjustmentForm(tester);
    final submit = find.byKey(const ValueKey('employee-leave-adjustment-submit'));
    await tester.tap(submit);
    await tester.pumpAndSettle();

    expect(postCount, 1);
    expect(find.textContaining('Retry without changing inputs'), findsOneWidget);
    final firstPost = requests.last;
    final firstBody = firstPost.body;
    final firstOperationId = firstPost.headers['x-operation-id'];
    expect(firstPost.headers['if-match'], '14');

    await tester.tap(submit);
    await tester.pumpAndSettle();

    final posts = requests
        .where((request) => request.method == 'POST')
        .toList(growable: false);
    expect(posts, hasLength(2));
    expect(posts.last.body, firstBody);
    expect(posts.last.headers['if-match'], '14');
    expect(posts.last.headers['x-operation-id'], firstOperationId);
    expect(find.text('Adjustment recorded'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('stale ledger reloads candidates and requires a fresh operation', (
    tester,
  ) async {
    final requests = <http.Request>[];
    late String effectiveOn;
    var candidateReads = 0;
    var adjustmentPosts = 0;
    final client = MockClient((request) async {
      requests.add(request);
      if (request.method == 'GET' && request.url.path == _candidatePath) {
        candidateReads += 1;
        expect(request.url.queryParameters, {
          'leave_type': 'annual',
          'effective_on': effectiveOn,
        });
        return _json(
          _candidateResponse(ledgerVersion: candidateReads == 1 ? 12 : 18),
          200,
        );
      }
      if (request.method == 'POST' && request.url.path == _adjustmentPath) {
        adjustmentPosts += 1;
        if (adjustmentPosts == 1) {
          return _json({'error': 'employee_conflict'}, 409);
        }
        return _json(_adjustmentReceipt(effectiveOn: effectiveOn), 200);
      }
      fail('Unexpected request ${request.method} ${request.url}');
    });

    await _mountAdjustment(tester, client);
    effectiveOn = await _fillAdjustmentForm(tester);
    final submit = find.byKey(const ValueKey('employee-leave-adjustment-submit'));
    await tester.tap(submit);
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('employee-leave-adjustment-fill-oldest')),
    );
    await tester.pumpAndSettle();
    await tester.tap(submit);
    await tester.pumpAndSettle();

    expect(adjustmentPosts, 1);
    expect(
      tester.widget<TextField>(
        find.byKey(const ValueKey('employee-leave-adjustment-amount')),
      ).controller!.text,
      '-1.25',
    );
    expect(find.byKey(ValueKey('employee-leave-adjustment-allocation-$_lotId')),
        findsNothing);

    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(candidateReads, 2);
    await tester.tap(
      find.byKey(const ValueKey('employee-leave-adjustment-fill-oldest')),
    );
    await tester.pumpAndSettle();
    await tester.tap(submit);
    await tester.pumpAndSettle();

    final posts = requests
        .where((request) => request.method == 'POST')
        .toList(growable: false);
    expect(posts, hasLength(2));
    expect(posts.first.headers['if-match'], '12');
    expect(posts.last.headers['if-match'], '18');
    expect(
      posts.first.headers['x-operation-id'],
      isNot(posts.last.headers['x-operation-id']),
    );
    expect(find.text('Adjustment recorded'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
