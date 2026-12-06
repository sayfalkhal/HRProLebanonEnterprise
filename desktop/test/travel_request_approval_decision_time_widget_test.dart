import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/data/travel_request_read_model.dart';
import 'package:hrpro_desktop/presentation/travel_request_read_page.dart';

const _request = TravelRequestRecord(
  id: 'request-approval-time',
  employeeId: 'employee-approval-time',
  branchId: null,
  destination: 'Beirut',
  businessPurpose: 'Customer meeting',
  departureOn: '2032-06-01',
  returnOn: '2032-06-02',
  projectId: null,
  costCenterId: null,
  estimatedAmount: null,
  estimatedCurrency: null,
  status: 'rejected',
  version: 3,
  currentRevision: 1,
  createdAt: '2032-01-01T00:00:00Z',
  updatedAt: '2032-01-03T00:00:00Z',
);

const _detail = TravelRequestDetail(
  request: _request,
  approvalSteps: [
    TravelRequestApprovalStep(
      revision: 1,
      stepNumber: 1,
      decision: 'rejected',
      reason: 'Schedule conflicts',
      decidedAt: '2032-01-02T03:04:05Z',
    ),
    TravelRequestApprovalStep(
      revision: 1,
      stepNumber: 2,
      decision: null,
      reason: null,
      decidedAt: null,
    ),
  ],
  events: [],
  capabilities: TravelRequestCapabilities(canRead: true),
);

class _ApprovalTimeClient implements TravelRequestClient {
  const _ApprovalTimeClient();

  @override
  Future<List<TravelRequestSubject>> availableSubjects() async => const [];

  @override
  Future<TravelRequestListResult> requestsForEmployee(String employeeId) async =>
      const TravelRequestListResult(
        requests: [],
        capabilities: TravelRequestCapabilities(),
      );

  @override
  Future<TravelRequestDetail> detail(String requestId) async => _detail;
}

Widget _app(String locale) => MaterialApp(
  locale: Locale(locale),
  home: const TravelRequestDetailPage(
    requestId: _request.id,
    client: _ApprovalTimeClient(),
  ),
);

void main() {
  for (final locale in [
    (
      'en',
      'Revision 1 · Step 1 · Rejected',
      'Revision 1 · Step 2 · Pending',
      'Reason: ',
      'Decision time: ',
    ),
    (
      'ar',
      'الإصدار 1 · الخطوة 1 · رفض',
      'الإصدار 1 · الخطوة 2 · بانتظار القرار',
      'سبب القرار: ',
      'وقت القرار: ',
    ),
    (
      'fr',
      'Révision 1 · Étape 1 · Rejeté',
      'Révision 1 · Étape 2 · En attente',
      'Motif : ',
      'Date de décision : ',
    ),
  ]) {
    testWidgets(
      'approval decision time is labeled only when present in ${locale.$1}',
      (tester) async {
        final reasonLabel = locale.$4;
        final decisionTimeLabel = locale.$5;
        await tester.pumpWidget(_app(locale.$1));
        await tester.pumpAndSettle();

        final rejected = find.ancestor(
          of: find.text(locale.$2),
          matching: find.byType(ListTile),
        );
        expect(rejected, findsOneWidget);
        expect(
          find.descendant(
            of: rejected,
            matching: find.text(
              '${reasonLabel}Schedule conflicts\n${decisionTimeLabel}2032-01-02T03:04:05Z',
            ),
          ),
          findsOneWidget,
        );

        final pending = find.ancestor(
          of: find.text(locale.$3),
          matching: find.byType(ListTile),
        );
        expect(pending, findsOneWidget);
        // Pending steps with null reason and time have neither metadata label.
        expect(
          find.descendant(
            of: pending,
            matching: find.textContaining(decisionTimeLabel),
          ),
          findsNothing,
        );
        expect(
          find.descendant(
            of: pending,
            matching: find.textContaining(reasonLabel),
          ),
          findsNothing,
        );
        expect(
          find.descendant(
            of: pending,
            matching: find.textContaining('2032-01-02T03:04:05Z'),
          ),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }
}
