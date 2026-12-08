import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:hrpro_desktop/application/providers.dart';
import 'package:hrpro_desktop/data/branch_record.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/presentation/recruitment_offers_page.dart';

class _SignedInSession extends SessionController {
  @override
  String? build() => 'synthetic-session-token';
}

http.Response _json(Object body, {int status = 200}) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

Map<String, dynamic> _offer({
  String id = 'offer-synthetic-1',
  String status = 'draft',
  bool canApprove = false,
}) => {
  'offer_id': id,
  'invitation_id': 'invitation-synthetic-1',
  'seat_ordinal': 1,
  'status': status,
  'can_approve': canApprove,
  'version': 1,
  'salary_amount': '1000.00',
  'salary_currency': 'USD',
  'pay_period': 'monthly',
  'expected_start_date': '2035-02-01',
  'expires_at': '2035-01-31T23:59:59Z',
  'actual_start_date': null,
  'employee_id': null,
};

Widget _app(http.Client client) => ProviderScope(
  overrides: [
    sessionProvider.overrideWith(_SignedInSession.new),
    hostProvider.overrideWith((ref) {
      ref.onDispose(client.close);
      return HostClient(
        Uri.parse('https://server.example.invalid'),
        client,
        allowLoopbackHttp: false,
      );
    }),
  ],
  child: MaterialApp(
    locale: const Locale('en'),
    supportedLocales: const [Locale('ar'), Locale('en'), Locale('fr')],
    home: const RecruitmentOffersPage(
      company: Company('company-synthetic-1', 'SYN', {
        'ar': 'شركة اختبارية',
        'en': 'Synthetic company',
        'fr': 'Société fictive',
      }),
      requestId: 'request-synthetic-1',
      parentRequestStatus: 'approved',
    ),
  ),
);

void main() {
  group('F12 offer page privacy (synthetic fixtures only)', () {
    testWidgets('refresh 403 clears previously loaded offers and capabilities', (
      tester,
    ) async {
      var listCalls = 0;
      final expectedPath =
          '/v1/companies/company-synthetic-1/recruitment/requests/request-synthetic-1/offers';
      final transport = MockClient((request) async {
        expect(request.method, 'GET');
        expect(request.url.path, expectedPath);
        listCalls++;
        if (listCalls == 1) {
          return _json({
            'items': [_offer()],
            'capabilities': {'can_manage': true},
          });
        }
        return _json({
          'error': 'forbidden',
          'items': [_offer(id: 'offer-from-error-body')],
          'capabilities': {'can_manage': true},
        }, status: 403);
      });

      await tester.pumpWidget(_app(transport));
      await tester.pumpAndSettle();

      expect(listCalls, 1);
      expect(
        find.byKey(const ValueKey('recruitment-offer-offer-synthetic-1')),
        findsOneWidget,
      );
      expect(find.byTooltip('Refresh'), findsOneWidget);
      expect(find.byIcon(Icons.add), findsOneWidget);

      await tester.tap(find.byTooltip('Refresh'));
      await tester.pumpAndSettle();

      expect(listCalls, 2);
      expect(
        find.text(
          'This action is unavailable for the current request state or your access. The offer record remains unchanged; refresh the list before continuing.',
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('recruitment-offer-offer-synthetic-1')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('recruitment-offer-offer-from-error-body')),
        findsNothing,
      );
      expect(find.byIcon(Icons.add), findsNothing);
      expect(find.textContaining('1000.00'), findsNothing);
    });

    testWidgets('only per-offer server capability exposes approval', (
      tester,
    ) async {
      final expectedPath =
          '/v1/companies/company-synthetic-1/recruitment/requests/request-synthetic-1/offers';
      final transport = MockClient((request) async {
        expect(request.method, 'GET');
        expect(request.url.path, expectedPath);
        return _json({
          'items': [
            _offer(
              id: 'offer-created-by-current-actor',
              status: 'pending_approval',
              canApprove: false,
            ),
            _offer(
              id: 'offer-created-by-another-actor',
              status: 'pending_approval',
              canApprove: true,
            ),
          ],
          // This broad capability is insufficient for a per-offer decision.
          'capabilities': {'can_approve': true},
        });
      });

      await tester.pumpWidget(_app(transport));
      await tester.pumpAndSettle();

      final selfCreatedOffer = find.byKey(
        const ValueKey('recruitment-offer-offer-created-by-current-actor'),
      );
      final eligibleOffer = find.byKey(
        const ValueKey('recruitment-offer-offer-created-by-another-actor'),
      );
      expect(selfCreatedOffer, findsOneWidget);
      expect(eligibleOffer, findsOneWidget);
      expect(
        find.descendant(
          of: selfCreatedOffer,
          matching: find.text('Management approval'),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: eligibleOffer,
          matching: find.text('Management approval'),
        ),
        findsOneWidget,
      );
    });
  });
}
