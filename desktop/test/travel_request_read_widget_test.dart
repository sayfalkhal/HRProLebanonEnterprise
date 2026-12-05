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
  List<TravelRequestRevision> revisions = const [];
  bool denyDetail = false;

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
    if (denyDetail) throw const HostError(ApiFailure.forbidden);
    return TravelRequestDetail(
      request: _request,
      approvalSteps: const [
        TravelRequestApprovalStep(
          revision: 1,
          stepNumber: 1,
          decision: 'approved',
          reason: null,
          decidedAt: '2026-07-03T10:00:00Z',
        ),
      ],
      events: const [
        TravelRequestEvent(
          version: 1,
          event: 'request_created',
          occurredAt: '2026-07-01T10:00:00Z',
        ),
      ],
      capabilities: const TravelRequestCapabilities(canRead: true),
      revisions: revisions,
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

  testWidgets('detail displays ordered estimate revision snapshots verbatim', (
    tester,
  ) async {
    final client = _TravelClient()
      ..revisions = const [
        TravelRequestRevision(
          revision: 1,
          revisionKind: 'draft',
          destination: 'Tripoli',
          businessPurpose: 'Initial client visit',
          departureOn: '2026-08-01',
          returnOn: '2026-08-03',
          estimatedAmount: '000125.5000',
          estimatedCurrency: 'USD',
          createdAt: '2026-07-01T10:00:00Z',
        ),
        TravelRequestRevision(
          revision: 2,
          revisionKind: 'amendment',
          destination: 'Tripoli',
          businessPurpose: 'Extended client visit',
          departureOn: '2026-08-01',
          returnOn: '2026-08-04',
          estimatedAmount: '140.750',
          estimatedCurrency: 'USD',
          createdAt: '2026-07-02T10:00:00Z',
        ),
      ];
    const company = Company('company-a', 'A', {'en': 'Company A'});
    await tester.binding.setSurfaceSize(const Size(1100, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      _app(TravelRequestReadPage(company: company, client: client)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('f43-travel-subject')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('EMP-001').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('f43-travel-request-request-a')));
    await tester.pumpAndSettle();

    expect(find.text('Estimate revision history'), findsOneWidget);
    expect(find.text('000125.5000 USD'), findsOneWidget);
    expect(find.text('140.750 USD'), findsOneWidget);
    expect(find.text('Initial client visit'), findsOneWidget);
    expect(find.text('Extended client visit'), findsOneWidget);
    expect(
      tester.getTopLeft(
        find.byKey(const ValueKey('f43-travel-estimate-revision-1')),
      ).dy,
      lessThan(
        tester.getTopLeft(
          find.byKey(const ValueKey('f43-travel-estimate-revision-2')),
        ).dy,
      ),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('empty revision history has a localized empty state', (
    tester,
  ) async {
    final client = _TravelClient();
    const company = Company('company-a', 'A', {'en': 'Company A'});
    await tester.pumpWidget(
      _app(TravelRequestReadPage(company: company, client: client), locale: 'fr'),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('f43-travel-subject')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('EMP-001').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('f43-travel-request-request-a')));
    await tester.pumpAndSettle();

    expect(find.text('Historique des révisions d’estimation'), findsOneWidget);
    expect(find.text('Aucune révision d’estimation enregistrée.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('other-scope denial shows no request or estimate history', (
    tester,
  ) async {
    final client = _TravelClient()
      ..revisions = const [
        TravelRequestRevision(
          revision: 1,
          revisionKind: 'submission',
          destination: 'Tripoli',
          businessPurpose: 'Private authorized purpose',
          departureOn: '2026-08-01',
          returnOn: '2026-08-03',
          estimatedAmount: '125.50',
          estimatedCurrency: 'USD',
          createdAt: '2026-07-01T10:00:00Z',
        ),
      ];
    const company = Company('company-a', 'A', {'en': 'Company A'});
    await tester.pumpWidget(
      _app(TravelRequestReadPage(company: company, client: client)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('f43-travel-subject')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('EMP-001').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('f43-travel-request-request-a')));
    await tester.pumpAndSettle();
    expect(find.text('Private authorized purpose'), findsOneWidget);

    client.denyDetail = true;
    await tester.tap(find.byTooltip('Refresh'));
    await tester.pumpAndSettle();

    expect(find.text('Could not load authorized request details.'), findsOneWidget);
    expect(find.text('Estimate revision history'), findsNothing);
    expect(find.text('Private authorized purpose'), findsNothing);
    expect(find.text('Tripoli'), findsNothing);
    expect(find.text('125.50 USD'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('estimate revision heading and empty state are localized', (
    tester,
  ) async {
    final client = _TravelClient();
    const company = Company('company-a', 'A', {'en': 'Company A'});
    await tester.pumpWidget(
      _app(TravelRequestReadPage(company: company, client: client), locale: 'ar'),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('f43-travel-subject')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('EMP-001').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('f43-travel-request-request-a')));
    await tester.pumpAndSettle();
    expect(find.text('تاريخ تقديرات الطلب'), findsOneWidget);
    expect(find.text('لا توجد إصدارات تقدير مسجلة.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
