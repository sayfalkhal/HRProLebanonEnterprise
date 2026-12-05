import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/data/travel_request_read_model.dart';
import 'package:hrpro_desktop/presentation/travel_request_read_page.dart';

const _request = TravelRequestRecord(
  id: 'request-a',
  employeeId: 'employee-a',
  branchId: 'branch-a',
  destination: 'Tripoli',
  businessPurpose: 'Client visit',
  departureOn: '2026-08-01',
  returnOn: '2026-08-03',
  projectId: null,
  costCenterId: null,
  estimatedAmount: '125.50',
  estimatedCurrency: 'USD',
  status: 'pending_approval',
  version: 3,
  currentRevision: 1,
  createdAt: '2026-07-01T10:00:00Z',
  updatedAt: '2026-07-02T10:00:00Z',
);

class _TravelClient implements TravelRequestClient {
  String? requestedEmployeeId;
  String? openedRequestId;

  @override
  Future<List<TravelRequestSubject>> availableSubjects() async => const [
    TravelRequestSubject(id: 'employee-a', employeeNo: 'EMP-001'),
  ];

  @override
  Future<TravelRequestListResult> requestsForEmployee(String employeeId) async {
    requestedEmployeeId = employeeId;
    return const TravelRequestListResult(
      requests: [_request],
      capabilities: TravelRequestCapabilities(canManage: true),
    );
  }

  @override
  Future<TravelRequestDetail> detail(String requestId) async {
    openedRequestId = requestId;
    return const TravelRequestDetail(
      request: _request,
      approvalSteps: [
        TravelRequestApprovalStep(
          revision: 1,
          stepNumber: 1,
          decision: 'approved',
          reason: null,
          decidedAt: '2026-07-03T10:00:00Z',
        ),
      ],
      events: [
        TravelRequestEvent(
          version: 1,
          event: 'request_created',
          occurredAt: '2026-07-01T10:00:00Z',
        ),
      ],
      capabilities: TravelRequestCapabilities(canRead: true),
    );
  }
}

Widget _app(Widget page, {String locale = 'en'}) => MaterialApp(
  locale: Locale(locale),
  home: page,
);

void main() {
  testWidgets('request list shows exact estimate currency without aggregation', (
    tester,
  ) async {
    final client = _TravelClient();
    const company = Company('company-a', 'A', {'en': 'Company A'});
    await tester.pumpWidget(
      _app(TravelRequestReadPage(company: company, client: client)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('f43-travel-subject')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('EMP-001').last);
    await tester.pumpAndSettle();
    expect(client.requestedEmployeeId, 'employee-a');
    expect(find.text('125.50 USD'), findsOneWidget);
    expect(find.text('Estimates by request'), findsOneWidget);
    expect(find.textContaining('total'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('f43-travel-request-request-a')));
    await tester.pumpAndSettle();
    expect(client.openedRequestId, 'request-a');
    expect(find.text('Estimate summary'), findsOneWidget);
    expect(find.textContaining('no conversion or aggregation'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('travel read labels are localized in Arabic and French', (
    tester,
  ) async {
    final client = _TravelClient();
    const company = Company('company-a', 'A', {'en': 'Company A'});
    await tester.pumpWidget(
      _app(TravelRequestReadPage(company: company, client: client), locale: 'ar'),
    );
    await tester.pumpAndSettle();
    expect(find.text('طلبات السفر والتقديرات'), findsOneWidget);
    await tester.pumpWidget(
      _app(TravelRequestReadPage(company: company, client: client), locale: 'fr'),
    );
    await tester.pumpAndSettle();
    expect(find.text('Demandes de voyage et estimations'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
