import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/application/providers.dart';
import 'package:hrpro_desktop/data/branch_record.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/presentation/recruitment_offers_page.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _SignedInSession extends SessionController {
  @override
  String? build() => 'synthetic-session-token';
}

http.Response _json(Object body, [int status = 200]) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

Map<String, dynamic> _offer({
  required String id,
  required String status,
  int version = 1,
}) => {
  'offer_id': id,
  'request_id': '123e4567-e89b-42d3-a456-426614174010',
  'invitation_id': '123e4567-e89b-42d3-a456-426614174011',
  'reservation_id': '123e4567-e89b-42d3-a456-426614174012',
  'seat_ordinal': 1,
  'salary_amount': '1250.5000',
  'salary_currency': 'USD',
  'pay_period': 'monthly',
  'expected_start_date': '2032-03-01',
  'expires_at': '2032-02-01T23:59:59.000Z',
  'status': status,
  'version': version,
  'approved_by': null,
  'approved_at': null,
  'actual_start_date': null,
  'employee_id': null,
  'created_by': '123e4567-e89b-42d3-a456-426614174013',
};

Map<String, bool> _capabilities({
  bool manage = true,
  bool approve = true,
  bool confirmActualStart = true,
}) => {
  'can_manage': manage,
  'can_approve': approve,
  'can_confirm_actual_start': confirmActualStart,
};

Widget _app(http.Client transport) => ProviderScope(
  overrides: [
    sessionProvider.overrideWith(_SignedInSession.new),
    hostProvider.overrideWith((ref) {
      ref.onDispose(transport.close);
      return HostClient(
        Uri.parse('https://synthetic-host.example'),
        transport,
        allowLoopbackHttp: false,
      );
    }),
  ],
  child: MaterialApp(
    locale: const Locale('en'),
    supportedLocales: const [Locale('ar'), Locale('en'), Locale('fr')],
    home: const RecruitmentOffersPage(
      company: Company('123e4567-e89b-42d3-a456-426614174020', 'SYN', {
        'ar': 'شركة اختبارية',
        'en': 'Synthetic company',
        'fr': 'Société fictive',
      }),
      requestId: '123e4567-e89b-42d3-a456-426614174010',
    ),
  ),
);

void main() {
  testWidgets('internal draft transitions through submit and approval without candidate actions', (
    tester,
  ) async {
    final requests = <http.Request>[];
    final offers = <Map<String, dynamic>>[
      _offer(id: '123e4567-e89b-42d3-a456-426614174030', status: 'draft'),
    ];
    final transport = MockClient((request) async {
      requests.add(request);
      if (request.method == 'GET' && request.url.path.endsWith('/offers')) {
        return _json({'items': offers, 'capabilities': _capabilities()});
      }
      if (request.method == 'POST' && request.url.path.endsWith('/submit')) {
        offers[0]['status'] = 'pending_approval';
        offers[0]['version'] = 2;
        return _json({});
      }
      if (request.method == 'POST' && request.url.path.endsWith('/approve')) {
        offers[0]['status'] = 'approved';
        offers[0]['version'] = 3;
        return _json({});
      }
      return _json({'error': 'not_found'}, 404);
    });

    await tester.pumpWidget(_app(transport));
    await tester.pumpAndSettle();

    expect(find.text('Submit for internal approval'), findsOneWidget);
    expect(find.text('Management approval'), findsNothing);
    expect(find.text('Send to candidate'), findsNothing);
    expect(find.text('Accept offer'), findsNothing);
    expect(find.text('Respond to offer'), findsNothing);
    expect(find.text('Sign offer'), findsNothing);

    await tester.tap(find.text('Submit for internal approval'));
    await tester.pumpAndSettle();
    expect(find.textContaining('will not send an offer to the candidate'), findsOneWidget);
    await tester.tap(find.text('Submit internally'));
    await tester.pumpAndSettle();

    expect(offers.single['status'], 'pending_approval');
    expect(find.text('Management approval'), findsOneWidget);
    expect(requests.where((request) => request.url.path.endsWith('/submit')).single.body, isEmpty);

    await tester.tap(find.text('Management approval'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Approve internally'));
    await tester.pumpAndSettle();

    expect(offers.single['status'], 'approved');
    expect(find.textContaining('Sending, candidate acceptance, and legal signature remain disabled'), findsOneWidget);
    expect(find.text('Accept offer'), findsNothing);
    expect(find.text('Respond to offer'), findsNothing);
    expect(find.text('Sign offer'), findsNothing);
    expect(requests.where((request) => request.url.path.endsWith('/approve')).single.body, isEmpty);
    expect(requests.where((request) => request.method == 'POST'), hasLength(2));
  });

  testWidgets('offer form keeps currencies and pay periods explicit and repeats the legal gate', (
    tester,
  ) async {
    final requests = <http.Request>[];
    final transport = MockClient((request) async {
      requests.add(request);
      if (request.method == 'GET' && request.url.path.endsWith('/offers')) {
        return _json({'items': <Object>[], 'capabilities': _capabilities()});
      }
      if (request.method == 'POST' && request.url.path.endsWith('/offers')) {
        return _json({});
      }
      return _json({'error': 'not_found'}, 404);
    });

    await tester.pumpWidget(_app(transport));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('New internal offer'));
    await tester.pumpAndSettle();

    expect(find.textContaining('not a legal offer'), findsOneWidget);
    expect(find.textContaining('signature, delivery, and candidate acceptance remain disabled'), findsOneWidget);
    expect(find.text('Legal terms'), findsNothing);
    expect(find.text('Signature'), findsNothing);
    expect(find.text('Send to candidate'), findsNothing);
    expect(find.text('Accept offer'), findsNothing);
    expect(find.text('Respond to offer'), findsNothing);
    expect(find.text('Sign offer'), findsNothing);

    final dropdowns = find.byType(DropdownButtonFormField<String>);
    expect(dropdowns, findsNWidgets(2));
    await tester.tap(dropdowns.at(0));
    await tester.pumpAndSettle();
    expect(find.text('USD'), findsWidgets);
    expect(find.text('LBP'), findsOneWidget);
    await tester.tap(find.text('LBP').last);
    await tester.pumpAndSettle();

    await tester.tap(find.byType(DropdownButtonFormField<String>).at(1));
    await tester.pumpAndSettle();
    expect(find.text('Monthly'), findsWidgets);
    expect(find.text('Daily'), findsOneWidget);
    expect(find.text('Hourly'), findsOneWidget);
    await tester.tap(find.text('Monthly').last);
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byType(TextFormField).at(0),
      '123e4567-e89b-42d3-a456-426614174011',
    );
    await tester.enterText(find.byType(TextFormField).at(1), '1250.5000');
    await tester.tap(find.text('Save internal offer'));
    await tester.pumpAndSettle();

    final create = requests.singleWhere(
      (request) => request.method == 'POST' && request.url.path.endsWith('/offers'),
    );
    final body = jsonDecode(create.body) as Map<String, dynamic>;
    expect(body['salary_amount'], '1250.5000');
    expect(body['salary_currency'], 'LBP');
    expect(body['pay_period'], 'monthly');
    expect(body['invitation_id'], '123e4567-e89b-42d3-a456-426614174011');
    expect(body.containsKey('legal_terms'), isFalse);
    expect(body.containsKey('signature'), isFalse);
  });

  testWidgets('actual-start control is restricted to accepted offers and confirms server-gated binding', (
    tester,
  ) async {
    final requests = <http.Request>[];
    final offers = <Map<String, dynamic>>[
      _offer(id: '123e4567-e89b-42d3-a456-426614174031', status: 'accepted', version: 4),
      _offer(id: '123e4567-e89b-42d3-a456-426614174032', status: 'approved', version: 2),
    ];
    final transport = MockClient((request) async {
      requests.add(request);
      if (request.method == 'GET' && request.url.path.endsWith('/offers')) {
        return _json({'items': offers, 'capabilities': _capabilities()});
      }
      if (request.method == 'POST' && request.url.path.endsWith('/actual-start')) {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        expect(body['version'], 4);
        expect(body['employee_id'], '123e4567-e89b-42d3-a456-426614174040');
        expect(request.headers['if-match'], '4');
        offers[0]['status'] = 'actual_start_confirmed';
        offers[0]['version'] = 5;
        offers[0]['employee_id'] = body['employee_id'];
        offers[0]['actual_start_date'] = body['actual_start_date'];
        return _json({});
      }
      return _json({'error': 'not_found'}, 404);
    });

    await tester.pumpWidget(_app(transport));
    await tester.pumpAndSettle();

    expect(find.text('Confirm actual start'), findsOneWidget);
    await tester.tap(find.text('Confirm actual start'));
    await tester.pumpAndSettle();
    expect(find.text('Existing employee record ID'), findsOneWidget);
    expect(find.textContaining('same company'), findsOneWidget);
    await tester.enterText(
      find.byType(TextFormField).single,
      '123e4567-e89b-42d3-a456-426614174040',
    );
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.textContaining('The server will verify your HR authorization'), findsOneWidget);
    await tester.tap(find.text('Confirm start'));
    await tester.pumpAndSettle();

    expect(offers[0]['status'], 'actual_start_confirmed');
    final actualStart = requests.singleWhere(
      (request) => request.url.path.endsWith('/actual-start'),
    );
    expect(actualStart.method, 'POST');
    expect(
      actualStart.url.path,
      '/v1/companies/123e4567-e89b-42d3-a456-426614174020/recruitment/requests/123e4567-e89b-42d3-a456-426614174010/offers/123e4567-e89b-42d3-a456-426614174031/actual-start',
    );
    expect(actualStart.headers['x-operation-id'], isNotEmpty);
    final actualBody = jsonDecode(actualStart.body) as Map<String, dynamic>;
    expect(actualBody.keys.toSet(), {'version', 'employee_id', 'actual_start_date'});
    expect(actualBody['actual_start_date'], matches(RegExp(r'^\d{4}-\d{2}-\d{2}$')));
    expect(find.text('Confirm actual start'), findsNothing);
    expect(find.text('Accept offer'), findsNothing);
    expect(find.text('Respond to offer'), findsNothing);
    expect(find.text('Sign offer'), findsNothing);
  });

  testWidgets('editing an approved offer clears approval and requires fresh management approval', (
    tester,
  ) async {
    final requests = <http.Request>[];
    final offers = <Map<String, dynamic>>[
      _offer(
        id: '123e4567-e89b-42d3-a456-426614174070',
        status: 'approved',
        version: 2,
      )..['approved_by'] = '123e4567-e89b-42d3-a456-426614174071'
       ..['approved_at'] = '2031-12-01T12:00:00Z',
    ];
    final transport = MockClient((request) async {
      requests.add(request);
      if (request.method == 'GET' && request.url.path.endsWith('/offers')) {
        return _json({'items': offers, 'capabilities': _capabilities()});
      }
      if (request.method == 'PATCH' &&
          request.url.path.endsWith('/123e4567-e89b-42d3-a456-426614174070')) {
        expect(request.headers['if-match'], '2');
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        expect(body['salary_amount'], '1300.0000');
        expect(body.containsKey('approved_by'), isFalse);
        offers[0]['salary_amount'] = body['salary_amount'];
        offers[0]['status'] = 'pending_approval';
        offers[0]['version'] = 3;
        offers[0]['approved_by'] = null;
        offers[0]['approved_at'] = null;
        return _json({});
      }
      if (request.method == 'POST' && request.url.path.endsWith('/approve')) {
        offers[0]['status'] = 'approved';
        offers[0]['version'] = 4;
        offers[0]['approved_by'] = '123e4567-e89b-42d3-a456-426614174072';
        offers[0]['approved_at'] = '2031-12-02T12:00:00Z';
        return _json({});
      }
      return _json({'error': 'not_found'}, 404);
    });

    await tester.pumpWidget(_app(transport));
    await tester.pumpAndSettle();

    expect(find.text('Edit (resets approval)'), findsOneWidget);
    await tester.tap(find.text('Edit (resets approval)'));
    await tester.pumpAndSettle();
    expect(find.text('Edit proposed terms'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField).single, '1300.0000');
    await tester.tap(find.text('Save internal offer'));
    await tester.pumpAndSettle();

    expect(offers.single['status'], 'pending_approval');
    expect(offers.single['approved_by'], isNull);
    expect(offers.single['approved_at'], isNull);
    expect(find.text('Management approval'), findsOneWidget);
    expect(find.text('Submit for internal approval'), findsNothing);

    await tester.tap(find.text('Management approval'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Approve internally'));
    await tester.pumpAndSettle();

    expect(offers.single['status'], 'approved');
    expect(offers.single['approved_by'], '123e4567-e89b-42d3-a456-426614174072');
    expect(offers.single['version'], 4);
    expect(
      requests.where((request) => request.method == 'PATCH' &&
          request.url.path.endsWith('/123e4567-e89b-42d3-a456-426614174070')),
      hasLength(1),
    );
    expect(
      requests.where((request) => request.method == 'POST' &&
          request.url.path.endsWith('/submit')),
      isEmpty,
    );
    expect(
      requests.where((request) => request.method == 'POST' &&
          request.url.path.endsWith('/approve')),
      hasLength(1),
    );
  });

  testWidgets('server capabilities hide controls by default and keep approval separate from management', (
    tester,
  ) async {
    final offers = <Map<String, dynamic>>[
      _offer(id: '123e4567-e89b-42d3-a456-426614174050', status: 'draft'),
      _offer(id: '123e4567-e89b-42d3-a456-426614174051', status: 'pending_approval'),
      _offer(id: '123e4567-e89b-42d3-a456-426614174052', status: 'approved'),
      _offer(id: '123e4567-e89b-42d3-a456-426614174053', status: 'accepted'),
    ];
    final denied = MockClient((request) async => _json({
      'items': offers,
      'capabilities': _capabilities(
        manage: false,
        approve: false,
        confirmActualStart: false,
      ),
    }));

    await tester.pumpWidget(_app(denied));
    await tester.pumpAndSettle();

    expect(find.byTooltip('New internal offer'), findsNothing);
    expect(find.text('Edit proposed terms'), findsNothing);
    expect(find.text('Submit for internal approval'), findsNothing);
    expect(find.text('Management approval'), findsNothing);
    expect(find.text('Edit (resets approval)'), findsNothing);
    expect(find.text('Confirm actual start'), findsNothing);
    expect(find.text('Accept offer'), findsNothing);
    expect(find.text('Respond to offer'), findsNothing);
    expect(find.text('Sign offer'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();

    final approverOnly = MockClient((request) async => _json({
      'items': [
        _offer(id: '123e4567-e89b-42d3-a456-426614174054', status: 'pending_approval'),
        _offer(id: '123e4567-e89b-42d3-a456-426614174055', status: 'accepted'),
      ],
      'capabilities': _capabilities(
        manage: false,
        approve: true,
        confirmActualStart: false,
      ),
    }));
    await tester.pumpWidget(_app(approverOnly));
    await tester.pumpAndSettle();

    expect(find.text('Management approval'), findsOneWidget);
    expect(find.byTooltip('New internal offer'), findsNothing);
    expect(find.text('Edit proposed terms'), findsNothing);
    expect(find.text('Submit for internal approval'), findsNothing);
    expect(find.text('Confirm actual start'), findsNothing);
  });


  testWidgets('missing server capabilities fail closed', (tester) async {
    final transport = MockClient((request) async => _json({
      'items': [
        _offer(id: '123e4567-e89b-42d3-a456-426614174060', status: 'draft'),
      ],
    }));

    await tester.pumpWidget(_app(transport));
    await tester.pumpAndSettle();

    expect(find.text('New internal offer'), findsNothing);
    expect(find.text('Submit for internal approval'), findsNothing);
    expect(find.text('Management approval'), findsNothing);
    expect(find.text('Confirm actual start'), findsNothing);
    expect(find.text('Respond to offer'), findsNothing);
  });

}
