import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/application/providers.dart';
import 'package:hrpro_desktop/data/branch_record.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/data/recruitment_candidate_invitation_client.dart';
import 'package:hrpro_desktop/data/recruitment_request_client.dart';
import 'package:hrpro_desktop/presentation/recruitment_candidate_invitations_page.dart';

class _SignedInSession extends SessionController {
  @override
  String? build() => 'synthetic-session-token';
}

http.Response _json(Object body, {int status = 200}) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

Map<String, dynamic> _invitation({
  String id = 'invitation-synthetic-1',
  String status = 'issued',
  int version = 1,
  String? replacement,
}) => {
  'invitation_id': id,
  'request_id': 'request-synthetic-1',
  'reservation_id': 'reservation-synthetic-1',
  'seat_ordinal': 1,
  'status': status,
  'expires_at': '2035-01-08T12:00:00Z',
  'revoked_at': status == 'revoked' ? '2035-01-01T12:00:00Z' : null,
  'consumed_at': null,
  'version': version,
  'created_by': 'actor-synthetic-1',
  'created_at': '2035-01-01T12:00:00Z',
  'updated_at': '2035-01-01T12:00:00Z',
  'replacement_invitation_id': replacement,
};

class _InvitationServer {
  _InvitationServer({
    this.manageCapability,
    this.forbidList = false,
    List<Map<String, dynamic>> initialItems = const [],
  }) : items = initialItems.map((row) => Map<String, dynamic>.from(row)).toList();

  final bool? manageCapability;
  final bool forbidList;
  final List<Map<String, dynamic>> items;
  final List<String> methodsAndPaths = [];
  Map<String, dynamic>? lastIssueBody;
  String? lastIfMatch;
  final List<String?> ifMatches = [];
  bool replayIssue = false;
  int _nextId = 2;

  Future<http.Response> handle(http.Request request) async {
    methodsAndPaths.add('${request.method} ${request.url.path}');
    lastIfMatch = request.headers['if-match'];
    ifMatches.add(lastIfMatch);
    if (request.method == 'GET' && request.url.path.endsWith('/invitations')) {
      if (forbidList) {
        // Simulate an authorization failure whose error body must not be rendered.
        return _json({'error': 'forbidden', 'items': items}, status: 403);
      }
      return _json({
        'items': items,
        if (manageCapability != null)
          'capabilities': {'manage': manageCapability},
      });
    }

    if (request.method != 'POST') return _json({'error': 'method'}, status: 405);
    if (request.url.path.endsWith('/revoke')) {
      final id = request.url.path.split('/').reversed.skip(1).first;
      final item = items.firstWhere((row) => row['invitation_id'] == id);
      item['status'] = 'revoked';
      item['revoked_at'] = '2035-01-02T12:00:00Z';
      item['version'] = (item['version'] as int) + 1;
      return _json(item);
    }
    if (request.url.path.endsWith('/reissue')) {
      final oldId = request.url.path.split('/').reversed.skip(1).first;
      final old = items.firstWhere((row) => row['invitation_id'] == oldId);
      final wasIssued = old['status'] == 'issued';
      final newId = 'invitation-synthetic-${_nextId++}';
      if (wasIssued) old['status'] = 'revoked';
      old['replacement_invitation_id'] = newId;
      old['version'] = (old['version'] as int) + (wasIssued ? 2 : 1);
      final replacement = _invitation(id: newId);
      items.add(replacement);
      return _json({
        ...replacement,
        'token_available': !replayIssue,
        if (!replayIssue) 'token': 'synthetic-one-time-secret',
      }, status: 201);
    }

    lastIssueBody = Map<String, dynamic>.from(
      jsonDecode(request.body) as Map,
    );
    final created = _invitation(id: 'invitation-synthetic-${_nextId++}');
    items.add(created);
    return _json({
      ...created,
      'token_available': !replayIssue,
      if (!replayIssue) 'token': 'synthetic-one-time-secret',
    }, status: replayIssue ? 200 : 201);
  }
}

Widget _app(_InvitationServer server) =>
    _appWithTransport(MockClient(server.handle));

Widget _appWithTransport(http.Client client) => ProviderScope(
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
    home: RecruitmentCandidateInvitationsPage(
      company: const Company('company-synthetic-1', 'SYN', {
        'ar': 'شركة اختبارية',
        'en': 'Synthetic company',
        'fr': 'Société fictive',
      }),
      requestDetail: RecruitmentRequestDetail(
        request: const RecruitmentRequestRecord({
          'id': 'request-synthetic-1',
          'status': 'approved',
        }),
        approvalSteps: const [],
        events: const [],
        capabilities: const {},
        headcountReservation: const {
          'reservation_id': 'reservation-synthetic-1',
          'approved_headcount': 1,
          'released_unfilled_headcount': 0,
        },
      ),
    ),
  ),
);

Future<void> _settle(WidgetTester tester) async {
  await tester.pumpAndSettle();
}

void main() {
  group('F10 invitation page (synthetic fixtures only)', () {
    testWidgets('refresh 403 clears the previously loaded invitations and capabilities', (
      tester,
    ) async {
      var listCalls = 0;
      final transport = MockClient((request) async {
        expect(request.method, 'GET');
        expect(
          request.url.path,
          '/v1/companies/company-synthetic-1/recruitment/requests/request-synthetic-1/invitations',
        );
        if (request.url.path.endsWith('/invitations')) {
          listCalls++;
          if (listCalls == 1) {
            return _json({
              'items': [_invitation()],
              'capabilities': {'manage': true},
            });
          }
          return _json({
            'error': 'forbidden',
            'items': [_invitation()],
          }, status: 403);
        }
        return _json({'error': 'not_found'}, status: 404);
      });

      await tester.pumpWidget(_appWithTransport(transport));
      await _settle(tester);

      expect(listCalls, 1);
      expect(
        find.byKey(const ValueKey('candidate-invitation-invitation-synthetic-1')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('candidate-invitation-issue')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('candidate-invitation-revoke-invitation-synthetic-1')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('candidate-invitation-reissue-invitation-synthetic-1')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey('candidate-invitation-refresh')));
      await _settle(tester);

      expect(listCalls, 2);
      expect(
        find.text('This action or data is unavailable for the current request state or your access. Invitation records remain retained; return to the request and refresh before continuing.'),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('candidate-invitation-invitation-synthetic-1')),
        findsNothing,
      );
      expect(find.byKey(const ValueKey('candidate-invitation-issue')), findsNothing);
      expect(
        find.byKey(const ValueKey('candidate-invitation-revoke-invitation-synthetic-1')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('candidate-invitation-reissue-invitation-synthetic-1')),
        findsNothing,
      );
      expect(find.textContaining('invitation-synthetic-1'), findsNothing);
      expect(find.textContaining('Seat 1'), findsNothing);
      expect(find.textContaining('issued'), findsNothing);
    });

    testWidgets('403 list response does not render invitation or error-body data', (
      tester,
    ) async {
      final server = _InvitationServer(
        forbidList: true,
        initialItems: [_invitation()],
      );
      await tester.pumpWidget(_app(server));
      await _settle(tester);

      expect(server.methodsAndPaths, [
        'GET /v1/companies/company-synthetic-1/recruitment/requests/request-synthetic-1/invitations',
      ]);
      expect(
        find.text('This action or data is unavailable for the current request state or your access. Invitation records remain retained; return to the request and refresh before continuing.'),
        findsOneWidget,
      );
      expect(find.textContaining('invitation-synthetic-1'), findsNothing);
      expect(find.textContaining('Seat 1'), findsNothing);
      expect(find.textContaining('issued'), findsNothing);
    });

    testWidgets('ignores unexpected candidate PII fields in invitation responses', (
      tester,
    ) async {
      final server = _InvitationServer(
        manageCapability: false,
        initialItems: [
          {
            ..._invitation(),
            'candidate_name': 'Synthetic Candidate Secret',
            'candidate_email': 'candidate@example.invalid',
            'candidate_phone': '+96100000000',
            'resume_url': 'https://server.example.invalid/private-resume',
          },
        ],
      );
      await tester.pumpWidget(_app(server));
      await _settle(tester);

      expect(find.byKey(const ValueKey('candidate-invitation-invitation-synthetic-1')), findsOneWidget);
      expect(find.textContaining('Synthetic Candidate Secret'), findsNothing);
      expect(find.textContaining('candidate@example.invalid'), findsNothing);
      expect(find.textContaining('+96100000000'), findsNothing);
      expect(find.textContaining('private-resume'), findsNothing);
      expect(find.byType(TextFormField), findsNothing);
      expect(find.byKey(const ValueKey('candidate-profile-submit-disabled')), findsOneWidget);
    });

    for (final capability in <bool?>[null, false]) {
      testWidgets(
        'fails closed for manage capability $capability',
        (tester) async {
          final server = _InvitationServer(
            manageCapability: capability,
            initialItems: [_invitation()],
          );
          await tester.pumpWidget(_app(server));
          await _settle(tester);

          expect(find.byKey(const ValueKey('candidate-invitation-issue')), findsNothing);
          expect(find.byKey(const ValueKey('candidate-invitation-revoke-invitation-synthetic-1')), findsNothing);
          expect(find.byKey(const ValueKey('candidate-invitation-reissue-invitation-synthetic-1')), findsNothing);
        },
      );
    }

    testWidgets('shows issue, revoke and reissue controls when server allows manage', (
      tester,
    ) async {
      final server = _InvitationServer(
        manageCapability: true,
        initialItems: [_invitation()],
      );
      await tester.pumpWidget(_app(server));
      await _settle(tester);

      expect(find.byKey(const ValueKey('candidate-invitation-issue')), findsOneWidget);
      expect(find.byKey(const ValueKey('candidate-invitation-revoke-invitation-synthetic-1')), findsOneWidget);
      expect(find.byKey(const ValueKey('candidate-invitation-reissue-invitation-synthetic-1')), findsOneWidget);
    });

    testWidgets('issue sends only reserved-seat identifiers and shows token once', (
      tester,
    ) async {
      final server = _InvitationServer(manageCapability: true);
      await tester.pumpWidget(_app(server));
      await _settle(tester);

      await tester.tap(find.byKey(const ValueKey('candidate-invitation-issue')));
      await _settle(tester);
      await tester.tap(find.text('1').last);
      await _settle(tester);
      await tester.tap(find.text('Invite'));
      await _settle(tester);

      expect(server.lastIssueBody, {
        'reservation_id': 'reservation-synthetic-1',
        'seat_ordinal': 1,
      });
      expect(find.byKey(const ValueKey('candidate-invitation-one-time-token')), findsOneWidget);
      expect(find.text('synthetic-one-time-secret'), findsOneWidget);
      expect(find.textContaining('candidate@example.invalid'), findsNothing);
      expect(find.textContaining('candidate-synthetic'), findsNothing);

      await tester.tap(find.text('Close'));
      await _settle(tester);
      expect(find.text('synthetic-one-time-secret'), findsNothing);
      expect(
        server.methodsAndPaths
            .where((value) => value.startsWith('POST ') && value.endsWith('/invitations'))
            .length,
        1,
      );
      expect(
        server.methodsAndPaths
            .where((value) => value.startsWith('GET ') && value.endsWith('/invitations'))
            .length,
        2,
      );
    });

    testWidgets('revoke and reissue use versioned routes; replacement token is one-time', (
      tester,
    ) async {
      final server = _InvitationServer(
        manageCapability: true,
        initialItems: [_invitation()],
      );
      await tester.pumpWidget(_app(server));
      await _settle(tester);

      await tester.tap(find.byKey(const ValueKey('candidate-invitation-revoke-invitation-synthetic-1')));
      await _settle(tester);
      await tester.tap(find.text('Confirm'));
      await _settle(tester);
      expect(server.methodsAndPaths, contains(
        'POST /v1/companies/company-synthetic-1/recruitment/requests/request-synthetic-1/invitations/invitation-synthetic-1/revoke',
      ));
      expect(server.ifMatches, contains('1'));

      await tester.tap(find.byKey(const ValueKey('candidate-invitation-reissue-invitation-synthetic-1')));
      await _settle(tester);
      await tester.tap(find.text('Confirm'));
      await _settle(tester);
      expect(find.byKey(const ValueKey('candidate-invitation-one-time-token')), findsOneWidget);
      expect(find.text('synthetic-one-time-secret'), findsOneWidget);

      await tester.tap(find.text('Close'));
      await _settle(tester);
      expect(find.text('synthetic-one-time-secret'), findsNothing);
      expect(server.methodsAndPaths.any((value) => value.endsWith('/invitation-synthetic-1/reissue')), isTrue);
      expect(server.ifMatches, contains('2'));
    });

    test('replay response does not expose a recoverable token', () async {
      final server = _InvitationServer(manageCapability: true)
        ..replayIssue = true;
      final transport = MockClient(server.handle);
      final client = RecruitmentCandidateInvitationClient(
        HostClient(
          Uri.parse('https://server.example.invalid'),
          transport,
          allowLoopbackHttp: false,
        ),
      );
      final result = await client.issue(
        token: 'synthetic-session-token',
        company: 'company-synthetic-1',
        request: 'request-synthetic-1',
        reservationId: 'reservation-synthetic-1',
        seatOrdinal: 1,
      );

      expect(result.oneTimeToken, isNull);
      expect(result.invitation.status, 'issued');
      transport.close();
    });

    testWidgets('profile submission stays disabled and privacy status is visible', (
      tester,
    ) async {
      final server = _InvitationServer(manageCapability: false);
      await tester.pumpWidget(_app(server));
      await _settle(tester);

      expect(find.text('Controller: pending owner approval'), findsOneWidget);
      expect(find.text('Purpose: pending owner approval'), findsOneWidget);
      expect(find.text('Consent text reference and version: not configured'), findsOneWidget);
      expect(find.byKey(const ValueKey('candidate-profile-submit-disabled')), findsOneWidget);
      final button = tester.widget<FilledButton>(
        find.byKey(const ValueKey('candidate-profile-submit-disabled')),
      );
      expect(button.onPressed, isNull);
      expect(find.byType(TextFormField), findsNothing);
      expect(find.byKey(const ValueKey('candidate-invitation-issue')), findsNothing);
      expect(find.textContaining('candidate@example.invalid'), findsNothing);
    });

    test('source keeps one-time secrets transient and excludes persistence/copy/logging', () {
      final client = File('lib/data/recruitment_candidate_invitation_client.dart')
          .readAsStringSync();
      final page = File('lib/presentation/recruitment_candidate_invitations_page.dart')
          .readAsStringSync();

      expect(client, contains("result['token_available'] == true"));
      expect(client, contains('final String? oneTimeToken'));
      expect(client, isNot(contains('Clipboard')));
      expect(client, isNot(contains('SharedPreferences')));
      expect(client, isNot(contains('debugPrint(')));
      expect(client, isNot(contains('print(')));
      expect(page, isNot(contains('Clipboard')));
      expect(page, isNot(contains('SharedPreferences')));
      expect(page, isNot(contains('debugPrint(')));
      expect(page, isNot(contains('print(')));
      expect(page, isNot(contains('candidate_email')));
      expect(page, isNot(contains('candidate_phone')));
      expect(page, isNot(contains('candidate@example')));
      expect(page, contains("capabilities['manage'] == true"));
      expect(page, contains('onPressed: null'));
      expect(page, isNot(contains('Uri.parse')));
    });
  });
}
