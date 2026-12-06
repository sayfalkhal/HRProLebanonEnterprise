import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/data/travel_request_read_model.dart';
import 'package:hrpro_desktop/presentation/travel_request_read_page.dart';

const _request = TravelRequestRecord(
  id: 'request-current-revision',
  employeeId: 'employee-current-revision',
  branchId: null,
  destination: 'Beirut',
  businessPurpose: 'Customer meeting',
  departureOn: '2032-06-01',
  returnOn: '2032-06-02',
  projectId: null,
  costCenterId: null,
  estimatedAmount: '125.50',
  estimatedCurrency: 'USD',
  status: 'pending_approval',
  version: 3,
  currentRevision: 2,
  createdAt: '2032-01-01T00:00:00Z',
  updatedAt: '2032-01-03T00:00:00Z',
);

const _detail = TravelRequestDetail(
  request: _request,
  approvalSteps: [],
  events: [],
  capabilities: TravelRequestCapabilities(canRead: true),
  revisions: [
    TravelRequestRevision(
      revision: 1,
      revisionKind: 'submission',
      destination: 'Beirut',
      businessPurpose: 'Initial visit',
      departureOn: '2032-06-01',
      returnOn: '2032-06-02',
      estimatedAmount: '100.00',
      estimatedCurrency: 'USD',
      createdAt: '2032-01-01T00:00:00Z',
    ),
    TravelRequestRevision(
      revision: 2,
      revisionKind: 'amendment',
      destination: 'Beirut',
      businessPurpose: 'Extended visit',
      departureOn: '2032-06-01',
      returnOn: '2032-06-03',
      estimatedAmount: '125.50',
      estimatedCurrency: 'USD',
      createdAt: '2032-01-03T00:00:00Z',
    ),
  ],
);

class _CurrentRevisionClient implements TravelRequestClient {
  const _CurrentRevisionClient();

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
    client: _CurrentRevisionClient(),
  ),
);

void main() {
  for (final locale in [
    (
      'en',
      'Revision 1 · Submission',
      'Revision 2 · Amendment · Current revision',
      'Current revision',
    ),
    (
      'ar',
      'الإصدار 1 · تقديم',
      'الإصدار 2 · تعديل · الإصدار الحالي',
      'الإصدار الحالي',
    ),
    (
      'fr',
      'Révision 1 · Soumission',
      'Révision 2 · Modification · Révision actuelle',
      'Révision actuelle',
    ),
  ]) {
    testWidgets(
      'only the DTO current revision is marked in ${locale.$1}',
      (tester) async {
        await tester.pumpWidget(_app(locale.$1));
        await tester.pumpAndSettle();

        final priorRevision = find.byKey(
          const ValueKey('f43-travel-estimate-revision-1'),
        );
        final currentRevision = find.byKey(
          const ValueKey('f43-travel-estimate-revision-2'),
        );
        expect(
          find.descendant(
            of: priorRevision,
            matching: find.text(locale.$2),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: priorRevision,
            matching: find.text(locale.$4),
          ),
          findsNothing,
        );
        expect(
          find.descendant(
            of: currentRevision,
            matching: find.text(locale.$3),
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }
}
