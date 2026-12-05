import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/data/travel_request_read_model.dart';
import 'package:hrpro_desktop/presentation/travel_request_read_page.dart';

const _request = TravelRequestRecord(
  id: 'request-known-decision',
  employeeId: 'employee-known-decision',
  branchId: null,
  destination: 'Beirut',
  businessPurpose: 'Customer meeting',
  departureOn: '2032-06-01',
  returnOn: '2032-06-02',
  projectId: null,
  costCenterId: null,
  estimatedAmount: null,
  estimatedCurrency: null,
  status: 'pending_approval',
  version: 3,
  currentRevision: 1,
  createdAt: '2032-01-01T00:00:00Z',
  updatedAt: '2032-01-02T00:00:00Z',
);

class _KnownDecisionClient implements TravelRequestClient {
  const _KnownDecisionClient(this.decision);

  final String decision;

  @override
  Future<List<TravelRequestSubject>> availableSubjects() async => const [];

  @override
  Future<TravelRequestListResult> requestsForEmployee(String employeeId) async =>
      const TravelRequestListResult(
        requests: [],
        capabilities: TravelRequestCapabilities(),
      );

  @override
  Future<TravelRequestDetail> detail(String requestId) async =>
      TravelRequestDetail(
        request: _request,
        approvalSteps: [
          TravelRequestApprovalStep(
            revision: 1,
            stepNumber: 1,
            decision: decision,
            reason: null,
            decidedAt: '2032-01-03T00:00:00Z',
          ),
        ],
        events: const [],
        capabilities: const TravelRequestCapabilities(canRead: true),
      );
}

Widget _app(String locale, String decision) => MaterialApp(
  locale: Locale(locale),
  home: TravelRequestDetailPage(
    requestId: _request.id,
    client: _KnownDecisionClient(decision),
  ),
);

void main() {
  const labels = {
    'approved': {
      'en': 'Approved',
      'ar': 'موافقة',
      'fr': 'Approuvé',
    },
    'rejected': {
      'en': 'Rejected',
      'ar': 'رفض',
      'fr': 'Rejeté',
    },
  };

  testWidgets(
    'known approval decisions keep their localized labels (NOT RUN)',
    (tester) async {
      for (final decision in labels.entries) {
        for (final locale in ['en', 'ar', 'fr']) {
          await tester.pumpWidget(_app(locale, decision.key));
          await tester.pumpAndSettle();
          expect(find.textContaining(decision.value[locale]!), findsOneWidget);
          expect(find.textContaining(decision.key), findsNothing);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
        }
      }
    },
  );
}
