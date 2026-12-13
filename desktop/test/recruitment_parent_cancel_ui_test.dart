import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/application/providers.dart';
import 'package:hrpro_desktop/data/branch_record.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/data/recruitment_request_client.dart';
import 'package:hrpro_desktop/presentation/recruitment_candidate_invitations_page.dart';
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

const _companyId = '123e4567-e89b-42d3-a456-426614174020';
const _requestId = '123e4567-e89b-42d3-a456-426614174010';
const _reservationId = '123e4567-e89b-42d3-a456-426614174012';
const _invitationId = '123e4567-e89b-42d3-a456-426614174011';

const _company = Company(_companyId, 'SYN', {
  'ar': 'شركة اختبارية',
  'en': 'Synthetic company',
  'fr': 'Société fictive',
});

class _ParentRequestDetail {
  static RecruitmentRequestDetail build(String status) =>
      RecruitmentRequestDetail.fromJson({
        'recruitment_request': {
          'id': _requestId,
          'status': status,
          'version': 4,
          'department_id': '123e4567-e89b-42d3-a456-426614174021',
          'requested_headcount': 1,
          'reason': 'synthetic fixture',
        },
        'approval_steps': <Object>[],
        'events': <Object>[],
        'capabilities': <String, Object>{},
        'headcount_reservation': {
          'reservation_id': _reservationId,
          'approved_headcount': 1,
        },
      });

  static Widget page(http.Client transport, Locale locale, String status) =>
      ProviderScope(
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
          locale: locale,
          supportedLocales: const [Locale('ar'), Locale('en'), Locale('fr')],
          home: RecruitmentCandidateInvitationsPage(
            company: _company,
            requestDetail: build(status),
          ),
        ),
      );
}

Map<String, dynamic> _invitation() => {
  'invitation_id': _invitationId,
  'request_id': _requestId,
  'reservation_id': _reservationId,
  'seat_ordinal': 1,
  'status': 'issued',
  'expires_at': '2032-02-01T23:59:59.000Z',
  'version': 3,
  'created_at': '2032-01-01T12:00:00.000Z',
};

Map<String, dynamic> _offer({
  required String id,
  String status = 'pending_approval',
  Object? canApprove,
}) => {
  'offer_id': id,
  'request_id': _requestId,
  'invitation_id': _invitationId,
  'reservation_id': _reservationId,
  'seat_ordinal': 1,
  'salary_amount': '1250.5000',
  'salary_currency': 'USD',
  'pay_period': 'monthly',
  'expected_start_date': '2032-03-01',
  'expires_at': '2032-02-01T23:59:59.000Z',
  'status': status,
  'version': 4,
  'approved_by': null,
  'approved_at': null,
  'actual_start_date': null,
  'employee_id': null,
  'created_by': '123e4567-e89b-42d3-a456-426614174013',
  if (canApprove != null) 'can_approve': canApprove,
};

Map<String, dynamic> _offerList({
  required List<Map<String, dynamic>> offers,
  required Object? canManage,
  required Object? canApprove,
  required Object? canConfirmActualStart,
}) => {
  'items': offers,
  'capabilities': {
    'can_manage': canManage,
    'can_approve': canApprove,
    'can_confirm_actual_start': canConfirmActualStart,
  },
};

Widget _offerApp(
  http.Client transport,
  Locale locale, {
  String parentStatus = 'approved',
}) => ProviderScope(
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
    locale: locale,
    supportedLocales: const [Locale('ar'), Locale('en'), Locale('fr')],
    home: RecruitmentOffersPage(
      company: _company,
      requestId: _requestId,
      parentRequestStatus: parentStatus,
    ),
  ),
);

void main() {
  testWidgets(
    'F10 cancelled parent retains invitation history, blocks mutations, and localizes the notice',
    (tester) async {
      const cases = <MapEntry<Locale, Map<String, String>>>[
        MapEntry(Locale('en'), {
          'notice': 'Invitation records and statuses remain available for review',
          'inviteTooltip': 'Invite reserved seat',
          'revokeTooltip': 'Revoke',
        }),
        MapEntry(Locale('ar'), {
          'notice': 'تبقى سجلات الدعوات وحالاتها محفوظة للعرض',
          'inviteTooltip': 'دعوة مقعد',
          'revokeTooltip': 'إلغاء',
        }),
        MapEntry(Locale('fr'), {
          'notice': 'Les invitations et leurs statuts restent consultables',
          'inviteTooltip': 'Inviter pour un siège réservé',
          'revokeTooltip': 'Révoquer',
        }),
      ];

      for (final testCase in cases) {
        final requests = <http.Request>[];
        final client = MockClient((request) async {
          requests.add(request);
          if (request.method == 'GET' &&
              request.url.path.endsWith('/invitations')) {
            return _json({
              'items': [_invitation()],
              'capabilities': {'manage': true},
            });
          }
          return _json({'error': 'not_found'}, 404);
        });

        await tester.pumpWidget(
          _ParentRequestDetail.page(client, testCase.key, 'cancelled'),
        );
        await tester.pumpAndSettle();

        expect(find.textContaining(testCase.value['notice']!), findsOneWidget);
        expect(
          find.textContaining(
            testCase.key.languageCode == 'ar'
                ? 'المقعد 1 · issued'
                : testCase.key.languageCode == 'fr'
                    ? 'Siège 1 · issued'
                    : 'Seat 1 · issued',
          ),
          findsOneWidget,
        );
        expect(find.byTooltip(testCase.value['inviteTooltip']!), findsNothing);
        expect(find.byTooltip(testCase.value['revokeTooltip']!), findsNothing);
        expect(
          requests.where((request) => request.method != 'GET'),
          isEmpty,
        );

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      }
    },
  );

  testWidgets(
    'F12 denial persistently blocks actions even when refreshed API capabilities remain true',
    (tester) async {
      const cases = <MapEntry<Locale, Map<String, String>>>[
        MapEntry(Locale('en'), {
          'action': 'Management approval',
          'confirm': 'Approve internally',
          'status': 'Pending management approval',
          'notice': 'Offer actions are paused',
          'error': 'This action is unavailable for the current request state or your access',
          'salary': '1250.5000 USD / Monthly',
        }),
        MapEntry(Locale('ar'), {
          'action': 'اعتماد الإدارة',
          'confirm': 'اعتماد داخلي',
          'status': 'بانتظار اعتماد الإدارة',
          'notice': 'الإجراءات متوقفة مؤقتاً',
          'error': 'هذا الإجراء غير متاح وفق حالة الطلب أو صلاحياتك',
          'salary': '1250.5000 USD / شهري',
        }),
        MapEntry(Locale('fr'), {
          'action': 'Approbation de la direction',
          'confirm': 'Approuver en interne',
          'status': 'En attente de l’approbation',
          'notice': 'Les actions sur l’offre sont suspendues',
          'error': 'Cette action n’est pas disponible selon l’état de la demande ou vos droits',
          'salary': '1250.5000 USD / Mensuel',
        }),
      ];

      for (final testCase in cases) {
        var listReads = 0;
        final client = MockClient((request) async {
          if (request.method == 'GET' && request.url.path.endsWith('/offers')) {
            listReads += 1;
            return _json(_offerList(
              offers: [
                _offer(id: '123e4567-e89b-42d3-a456-426614174031',
                    canApprove: true),
              ],
              canManage: false,
              canApprove: true,
              canConfirmActualStart: false,
            ));
          }
          if (request.method == 'POST' &&
              request.url.path.endsWith('/approve')) {
            return _json({'error': 'forbidden'}, 403);
          }
          return _json({'error': 'not_found'}, 404);
        });

        await tester.pumpWidget(_offerApp(client, testCase.key));
        await tester.pumpAndSettle();

        expect(find.text(testCase.value['action']!), findsOneWidget);
        await tester.tap(find.text(testCase.value['action']!));
        await tester.pumpAndSettle();
        expect(find.text(testCase.value['confirm']!), findsOneWidget);
        await tester.tap(find.text(testCase.value['confirm']!));
        await tester.pumpAndSettle();

        expect(listReads, 2);
        expect(find.text(testCase.value['action']!), findsNothing);
        expect(find.text(testCase.value['status']!), findsOneWidget);
        expect(find.text(testCase.value['salary']!), findsOneWidget);
        expect(find.textContaining(testCase.value['notice']!), findsOneWidget);
        expect(find.textContaining(testCase.value['error']!), findsOneWidget);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      }
    },
  );

  testWidgets(
    'F12 transient 409 refresh failure keeps the previously loaded offer but actions stay blocked',
    (tester) async {
      var listReads = 0;
      final client = MockClient((request) async {
        if (request.method == 'GET' && request.url.path.endsWith('/offers')) {
          listReads += 1;
          if (listReads == 1) {
            return _json(_offerList(
              offers: [
                _offer(id: '123e4567-e89b-42d3-a456-426614174032',
                    canApprove: true),
              ],
              canManage: false,
              canApprove: true,
              canConfirmActualStart: false,
            ));
          }
          return _json({'error': 'temporarily_unavailable'}, 503);
        }
        if (request.method == 'POST' &&
            request.url.path.endsWith('/approve')) {
          return _json({'error': 'recruitment_offer_conflict'}, 409);
        }
        return _json({'error': 'not_found'}, 404);
      });

      await tester.pumpWidget(_offerApp(client, const Locale('en')));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Management approval'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Approve internally'));
      await tester.pumpAndSettle();

      expect(listReads, 2);
      expect(find.textContaining('Pending management approval'), findsOneWidget);
      expect(find.text('1250.5000 USD / Monthly'), findsOneWidget);
      expect(find.text('Management approval'), findsNothing);
      expect(find.text('Retry'), findsOneWidget);
    },
  );

  testWidgets(
    'F12 GET 401 and 403 clear loaded rows and all mutation capabilities',
    (tester) async {
      for (final status in [401, 403]) {
        var listReads = 0;
        final client = MockClient((request) async {
          if (request.method == 'GET' && request.url.path.endsWith('/offers')) {
            listReads += 1;
            if (listReads == 1) {
              return _json(_offerList(
                offers: [
                  _offer(
                    id: '123e4567-e89b-42d3-a456-426614174033',
                    status: 'draft',
                  ),
                  _offer(
                    id: '123e4567-e89b-42d3-a456-426614174040',
                    status: 'pending_approval',
                    canApprove: true,
                  ),
                  _offer(
                    id: '123e4567-e89b-42d3-a456-426614174041',
                    status: 'accepted',
                  ),
                ],
                canManage: true,
                canApprove: true,
                canConfirmActualStart: true,
              ));
            }
            return _json({'error': status == 401 ? 'unauthorized' : 'forbidden'}, status);
          }
          return _json({'error': 'not_found'}, 404);
        });

        await tester.pumpWidget(_offerApp(client, const Locale('en')));
        await tester.pumpAndSettle();

        expect(find.byTooltip('New internal offer'), findsOneWidget);
        expect(find.text('Management approval'), findsOneWidget);
        expect(find.text('Confirm actual start'), findsOneWidget);
        expect(find.text('1250.5000 USD / Monthly'), findsWidgets);
        await tester.tap(find.byTooltip('Refresh'));
        await tester.pumpAndSettle();

        expect(listReads, 2);
        expect(find.text('1250.5000 USD / Monthly'), findsNothing);
        expect(find.byTooltip('New internal offer'), findsNothing);
        expect(find.text('Management approval'), findsNothing);
        expect(find.text('Confirm actual start'), findsNothing);
        expect(find.text('Retry'), findsOneWidget);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      }
    },
  );

  testWidgets(
    'F12 capability and per-offer approvals require direct boolean fields',
    (tester) async {
      final client = MockClient((request) async {
        if (request.method == 'GET' && request.url.path.endsWith('/offers')) {
          return _json({
            'items': [
              _offer(
                id: '123e4567-e89b-42d3-a456-426614174034',
                status: 'draft',
              ),
              _offer(
                id: '123e4567-e89b-42d3-a456-426614174035',
                status: 'pending_approval',
                canApprove: {'can_approve': true},
              ),
              _offer(
                id: '123e4567-e89b-42d3-a456-426614174036',
                status: 'accepted',
              ),
            ],
            'capabilities': {
              'can_manage': {'can_manage': true},
              'can_approve': true,
              'can_confirm_actual_start': {'can_confirm_actual_start': true},
            },
          });
        }
        return _json({'error': 'not_found'}, 404);
      });

      await tester.pumpWidget(_offerApp(client, const Locale('en')));
      await tester.pumpAndSettle();

      expect(find.byTooltip('New internal offer'), findsNothing);
      expect(find.text('Submit for internal approval'), findsNothing);
      expect(find.text('Management approval'), findsNothing);
      expect(find.text('Confirm actual start'), findsNothing);
      expect(find.textContaining('Offer actions are unavailable'), findsOneWidget);
    },
  );

  testWidgets(
    'F12 direct booleans map management, per-offer approval, and actual-start actions',
    (tester) async {
      final client = MockClient((request) async {
        if (request.method == 'GET' && request.url.path.endsWith('/offers')) {
          return _json(_offerList(
            offers: [
              _offer(
                id: '123e4567-e89b-42d3-a456-426614174037',
                status: 'draft',
              ),
              _offer(
                id: '123e4567-e89b-42d3-a456-426614174038',
                status: 'pending_approval',
                canApprove: true,
              ),
              _offer(
                id: '123e4567-e89b-42d3-a456-426614174039',
                status: 'accepted',
              ),
            ],
            canManage: true,
            canApprove: false,
            canConfirmActualStart: true,
          ));
        }
        return _json({'error': 'not_found'}, 404);
      });

      await tester.pumpWidget(_offerApp(client, const Locale('en')));
      await tester.pumpAndSettle();

      expect(find.byTooltip('New internal offer'), findsOneWidget);
      expect(find.text('Edit proposed terms'), findsOneWidget);
      expect(find.text('Management approval'), findsOneWidget);
      expect(find.text('Confirm actual start'), findsOneWidget);
    },
  );
  testWidgets(
    'F12 cancelled parent preserves offer rows and blocks follow-on actions',
    (tester) async {
      final client = MockClient((request) async {
        if (request.method == 'GET' && request.url.path.endsWith('/offers')) {
          return _json(_offerList(
            offers: [
              _offer(
                id: '123e4567-e89b-42d3-a456-426614174042',
                status: 'draft',
              ),
              _offer(
                id: '123e4567-e89b-42d3-a456-426614174043',
                status: 'pending_approval',
                canApprove: true,
              ),
              _offer(
                id: '123e4567-e89b-42d3-a456-426614174044',
                status: 'accepted',
              ),
            ],
            canManage: true,
            canApprove: true,
            canConfirmActualStart: true,
          ));
        }
        return _json({'error': 'not_found'}, 404);
      });

      await tester.pumpWidget(
        _offerApp(client, const Locale('en'), parentStatus: 'cancelled'),
      );
      await tester.pumpAndSettle();

      expect(
        find.textContaining(
          'Existing offer records and statuses remain available for review',
        ),
        findsOneWidget,
      );
      expect(find.text('1250.5000 USD / Monthly'), findsWidgets);
      expect(find.byTooltip('New internal offer'), findsNothing);
      expect(find.text('Submit for internal approval'), findsNothing);
      expect(find.text('Management approval'), findsNothing);
      expect(find.text('Confirm actual start'), findsNothing);
    },
  );

}
