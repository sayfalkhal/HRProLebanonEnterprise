import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/application/providers.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/data/shift_request_client.dart';
import 'package:hrpro_desktop/l10n/generated/app_localizations.dart';
import 'package:hrpro_desktop/presentation/employee_shift_requests_page.dart';

final class _ShiftRequestSession extends SessionController {
  @override
  String? build() => 'shift-request-test-session';
}

const _company = Company(
  'company-a',
  'A',
  {'ar': 'شركة أ', 'en': 'Company A', 'fr': 'Société A'},
);
const _requestId = 'a76e9762-b0eb-4852-b896-54e3a1a968bb';
const _invitationId = 'b36f4766-995a-46f0-a48e-e49f65b3a7b8';
const _peerId = '123e4567-e89b-42d3-a456-426614174000';

MyShiftRequestRecord _request({String status = 'pending'}) => MyShiftRequestRecord(
  id: _requestId,
  kind: 'self_change',
  effectiveOn: '2026-12-15',
  status: status,
  version: 3,
  createdAt: '2026-12-05T10:00:00Z',
  updatedAt: '2026-12-05T10:00:00Z',
  change: const {'override_kind': 'rest', 'reason': 'Personal request'},
);

ShiftSwapInvitationRecord _invitation({String status = 'pending'}) =>
    ShiftSwapInvitationRecord(
      id: _invitationId,
      effectiveOn: '2026-12-15',
      requesterEmployeeNo: 'E-104',
      status: status,
      version: 6,
      createdAt: '2026-12-05T10:00:00Z',
    );

class _FakeShiftRequestClient implements ShiftRequestClient {
  _FakeShiftRequestClient({
    this.requests = const [],
    this.invitations = const [],
  });

  final List<MyShiftRequestRecord> requests;
  final List<ShiftSwapInvitationRecord> invitations;
  final selfChanges = <({String date, Map<String, Object?> change, String operation})>[];
  final swaps = <({String date, String peer, String operation})>[];
  final peerDecisions = <({String id, bool accept, String? reason, int version, String operation})>[];
  final withdrawals = <({String id, int version, String operation})>[];

  @override
  Future<ShiftRequestSnapshot> load(String token, String companyId) async =>
      ShiftRequestSnapshot(requests: requests, invitations: invitations);

  @override
  Future<void> createSelfChange(
    String token,
    String companyId, {
    required String effectiveOn,
    required Map<String, Object?> change,
    required String operationId,
  }) async => selfChanges.add((date: effectiveOn, change: change, operation: operationId));

  @override
  Future<void> createSwap(
    String token,
    String companyId, {
    required String effectiveOn,
    required String peerEmployeeId,
    required String operationId,
  }) async => swaps.add((date: effectiveOn, peer: peerEmployeeId, operation: operationId));

  @override
  Future<void> respondToInvitation(
    String token,
    String companyId,
    ShiftSwapInvitationRecord invitation, {
    required bool accept,
    String? reason,
    required String operationId,
  }) async => peerDecisions.add((
    id: invitation.id,
    accept: accept,
    reason: reason,
    version: invitation.version,
    operation: operationId,
  ));

  @override
  Future<void> withdraw(
    String token,
    String companyId,
    MyShiftRequestRecord request, {
    required String operationId,
  }) async => withdrawals.add((
    id: request.id,
    version: request.version,
    operation: operationId,
  ));
}

Widget _app(Widget home) => ProviderScope(
  overrides: [sessionProvider.overrideWith(_ShiftRequestSession.new)],
  child: MaterialApp(
    locale: const Locale('en'),
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    home: home,
  ),
);

void main() {
  testWidgets('creates a one-day self change without client subject or branch IDs', (
    tester,
  ) async {
    final client = _FakeShiftRequestClient();
    await tester.pumpWidget(
      _app(EmployeeShiftRequestsPage(company: _company, client: client)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('my-shift-request-self-change')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('shift-request-effective-on')),
      '2026-12-15',
    );
    await tester.enterText(
      find.byKey(const ValueKey('shift-request-schedule-name')),
      'Proposed shift',
    );
    await tester.enterText(
      find.byKey(const ValueKey('shift-request-start-time')),
      '08:00',
    );
    await tester.enterText(
      find.byKey(const ValueKey('shift-request-end-time')),
      '16:00',
    );
    await tester.tap(find.byKey(const ValueKey('shift-request-self-change-save')));
    await tester.pumpAndSettle();
    expect(find.text('A reason is required.'), findsOneWidget);
    expect(client.selfChanges, isEmpty);
    await tester.enterText(
      find.byKey(const ValueKey('shift-request-reason')),
      'Requested adjustment',
    );
    await tester.tap(find.byKey(const ValueKey('shift-request-self-change-save')));
    await tester.pumpAndSettle();

    expect(client.selfChanges.single.date, '2026-12-15');
    expect(client.selfChanges.single.change, {
      'override_kind': 'work',
      'reason': 'Requested adjustment',
      'schedule': {
        'name': 'Proposed shift',
        'type': 'fixed',
        'start_time': '08:00',
        'end_time': '16:00',
        'ends_next_day': false,
        'break_policy': 'unpaid',
        'breaks': const [],
        'grace_minutes': 0,
        'before_shift_grace_minutes': 0,
        'after_shift_grace_minutes': 0,
        'rounding_interval_minutes': 0,
        'rounding_mode': 'nearest',
        'minimum_overtime_minutes': 0,
        'overtime_multipliers': const <String, Object?>{},
      },
    });
    expect(client.selfChanges.single.change, isNot(contains('employee_id')));
    expect(client.selfChanges.single.change, isNot(contains('branch_id')));
    expect(client.selfChanges.single.operation, matches(RegExp(r'^[0-9a-f-]{36}$')));
  });

  testWidgets('creates swap with a nominated peer UUID and no requester field', (
    tester,
  ) async {
    final client = _FakeShiftRequestClient();
    await tester.pumpWidget(
      _app(EmployeeShiftRequestsPage(company: _company, client: client)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('my-shift-request-swap')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('shift-swap-effective-on')),
      '2026-12-15',
    );
    await tester.enterText(
      find.byKey(const ValueKey('shift-swap-peer-employee-id')),
      _peerId,
    );
    await tester.tap(find.byKey(const ValueKey('shift-swap-save')));
    await tester.pumpAndSettle();

    expect(client.swaps.single.date, '2026-12-15');
    expect(client.swaps.single.peer, _peerId);
    expect(client.swaps.single.operation, matches(RegExp(r'^[0-9a-f-]{36}$')));
  });

  testWidgets('withdraws only pending requests and records peer response reasons', (
    tester,
  ) async {
    final client = _FakeShiftRequestClient(
      requests: [_request()],
      invitations: [_invitation()],
    );
    await tester.pumpWidget(
      _app(EmployeeShiftRequestsPage(company: _company, client: client)),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('my-shift-request-withdraw-$_requestId')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('my-shift-request-withdraw-$_requestId')));
    await tester.pumpAndSettle();
    expect(client.withdrawals.single.id, _requestId);
    expect(client.withdrawals.single.version, 3);

    await tester.tap(find.byKey(const ValueKey('shift-swap-invitation-accept-$_invitationId')));
    await tester.pumpAndSettle();
    expect(client.peerDecisions.single.accept, isTrue);
    expect(client.peerDecisions.single.reason, isNull);
    expect(client.peerDecisions.single.version, 6);

    await tester.tap(find.byKey(const ValueKey('shift-swap-invitation-reject-$_invitationId')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('shift-swap-rejection-submit')));
    await tester.pumpAndSettle();
    expect(find.text('A rejection reason is required.'), findsOneWidget);
    expect(client.peerDecisions, hasLength(1));
    await tester.enterText(
      find.byKey(const ValueKey('shift-swap-rejection-reason')),
      'Cannot work that day',
    );
    await tester.tap(find.byKey(const ValueKey('shift-swap-rejection-submit')));
    await tester.pumpAndSettle();
    expect(client.peerDecisions.last.accept, isFalse);
    expect(client.peerDecisions.last.reason, 'Cannot work that day');
    expect(client.peerDecisions.last.version, 6);
  });

  testWidgets('does not show withdraw or peer decisions after pending state', (
    tester,
  ) async {
    final client = _FakeShiftRequestClient(
      requests: [_request(status: 'peer_accepted')],
      invitations: [_invitation(status: 'rejected')],
    );
    await tester.pumpWidget(
      _app(EmployeeShiftRequestsPage(company: _company, client: client)),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('my-shift-request-withdraw-$_requestId')), findsNothing);
    expect(find.byKey(const ValueKey('shift-swap-invitation-accept-$_invitationId')), findsNothing);
    expect(find.byKey(const ValueKey('shift-swap-invitation-reject-$_invitationId')), findsNothing);
  });
}
