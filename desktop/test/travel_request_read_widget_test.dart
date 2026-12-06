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
  _TravelClient({TravelRequestRecord request = _request, this.decision = 'approved'})
    : _request = request;

  final TravelRequestRecord _request;
  final String decision;
  String? requestedEmployeeId;
  String? openedRequestId;
  List<TravelRequestRevision> revisions = const [];
  List<TravelRequestApprovalStep>? approvalSteps;
  bool denyDetail = false;

  @override
  Future<List<TravelRequestSubject>> availableSubjects() async => const [
    TravelRequestSubject(id: 'employee-a', employeeNo: 'EMP-001'),
  ];

  @override
  Future<TravelRequestListResult> requestsForEmployee(String employeeId) async {
    requestedEmployeeId = employeeId;
    return TravelRequestListResult(
      requests: [_request],
      capabilities: const TravelRequestCapabilities(canManage: true),
    );
  }

  @override
  Future<TravelRequestDetail> detail(String requestId) async {
    openedRequestId = requestId;
    if (denyDetail) throw const HostError(ApiFailure.forbidden);
    return TravelRequestDetail(
      request: _request,
      approvalSteps: approvalSteps ?? [
        TravelRequestApprovalStep(
          revision: 1,
          stepNumber: 1,
          decision: decision,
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

TravelRequestRecord _requestWithStatus(String status) => TravelRequestRecord(
  id: _request.id,
  employeeId: _request.employeeId,
  branchId: _request.branchId,
  destination: _request.destination,
  businessPurpose: _request.businessPurpose,
  departureOn: _request.departureOn,
  returnOn: _request.returnOn,
  projectId: _request.projectId,
  costCenterId: _request.costCenterId,
  estimatedAmount: _request.estimatedAmount,
  estimatedCurrency: _request.estimatedCurrency,
  status: status,
  version: _request.version,
  currentRevision: _request.currentRevision,
  createdAt: _request.createdAt,
  updatedAt: _request.updatedAt,
);

void main() {
  testWidgets('unknown approval decision uses a localized generic label', (
    tester,
  ) async {
    const rawDecision = 'future_decision_from_server';
    const company = Company('company-a', 'A', {'en': 'Company A'});
    const labels = {
      'en': 'Other decision',
      'ar': 'قرار آخر',
      'fr': 'Autre décision',
    };

    for (final entry in labels.entries) {
      final client = _TravelClient(decision: rawDecision);
      await tester.pumpWidget(
        _app(
          TravelRequestReadPage(company: company, client: client),
          locale: entry.key,
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('f43-travel-subject')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('EMP-001').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('f43-travel-request-request-a')));
      await tester.pumpAndSettle();

      expect(find.textContaining(entry.value), findsOneWidget);
      expect(find.textContaining(rawDecision), findsNothing);
      expect(tester.takeException(), isNull);
    }
  });

  for (final locale in [
    ('en', 'Revision', 'Step', 'Approved', 'Pending'),
    ('ar', 'الإصدار', 'الخطوة', 'موافقة', 'بانتظار القرار'),
    ('fr', 'Révision', 'Étape', 'Approuvé', 'En attente'),
  ]) {
    testWidgets(
      'approval steps show their source revision in ${locale.$1}',
      (tester) async {
        const company = Company('company-a', 'A', {'en': 'Company A'});
        final client = _TravelClient()
          ..approvalSteps = const [
            TravelRequestApprovalStep(
              revision: 1,
              stepNumber: 1,
              decision: 'approved',
              reason: null,
              decidedAt: '2026-07-02T10:00:00Z',
            ),
            TravelRequestApprovalStep(
              revision: 2,
              stepNumber: 1,
              decision: null,
              reason: null,
              decidedAt: null,
            ),
          ];

        await tester.pumpWidget(
          _app(
            TravelRequestReadPage(company: company, client: client),
            locale: locale.$1,
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('f43-travel-subject')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('EMP-001').last);
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('f43-travel-request-request-a')),
        );
        await tester.pumpAndSettle();

        expect(
          find.text('${locale.$2} 1 · ${locale.$3} 1 · ${locale.$4}'),
          findsOneWidget,
        );
        expect(
          find.text('${locale.$2} 2 · ${locale.$3} 1 · ${locale.$5}'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('unknown request status uses a localized generic label in list and detail', (
    tester,
  ) async {
    const rawStatus = 'future_status_from_server';
    const company = Company('company-a', 'A', {'en': 'Company A'});
    const labels = {
      'en': 'Other status',
      'ar': 'حالة أخرى',
      'fr': 'Autre état',
    };

    for (final entry in labels.entries) {
      final client = _TravelClient(request: _requestWithStatus(rawStatus));
      await tester.pumpWidget(
        _app(
          TravelRequestReadPage(company: company, client: client),
          locale: entry.key,
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('f43-travel-subject')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('EMP-001').last);
      await tester.pumpAndSettle();

      expect(find.textContaining(entry.value), findsOneWidget);
      expect(find.textContaining(rawStatus), findsNothing);
      await tester.tap(find.byKey(const ValueKey('f43-travel-request-request-a')));
      await tester.pumpAndSettle();
      expect(find.textContaining(entry.value), findsWidgets);
      expect(find.textContaining(rawStatus), findsNothing);
      expect(tester.takeException(), isNull);
    }
  });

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
          branchId: 'branch-before-transfer',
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
          branchId: 'branch-after-transfer',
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
    expect(find.textContaining('Recorded branch ID: branch-before-transfer'), findsOneWidget);
    expect(find.textContaining('Recorded branch ID: branch-after-transfer'), findsOneWidget);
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

  for (final locale in [
    ('en', 'Recorded branch ID'),
    ('ar', 'معرّف الفرع المسجل'),
    ('fr', 'ID de succursale enregistré'),
  ]) {
    testWidgets(
      'request revision history keeps distinct recorded branch IDs in ${locale.$1}',
      (tester) async {
        final client = _TravelClient()
          ..revisions = const [
            TravelRequestRevision(
              revision: 1,
              revisionKind: 'submission',
              branchId: 'branch-before-transfer',
              destination: 'Tripoli',
              businessPurpose: 'Initial client visit',
              departureOn: '2026-08-01',
              returnOn: '2026-08-03',
              estimatedAmount: '125.50',
              estimatedCurrency: 'USD',
              createdAt: '2026-07-01T10:00:00Z',
            ),
            TravelRequestRevision(
              revision: 2,
              revisionKind: 'amendment',
              branchId: 'branch-after-transfer',
              destination: 'Tripoli',
              businessPurpose: 'Amended after branch transfer',
              departureOn: '2026-08-01',
              returnOn: '2026-08-04',
              estimatedAmount: '140.75',
              estimatedCurrency: 'USD',
              createdAt: '2026-07-02T10:00:00Z',
            ),
          ];
        const company = Company('company-a', 'A', {'en': 'Company A'});
        await tester.binding.setSurfaceSize(const Size(1100, 1400));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pumpWidget(
          _app(
            TravelRequestReadPage(company: company, client: client),
            locale: locale.$1,
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('f43-travel-subject')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('EMP-001').last);
        await tester.pumpAndSettle();

        expect(find.textContaining('branch-before-transfer'), findsNothing);
        expect(find.textContaining('branch-after-transfer'), findsNothing);

        await tester.tap(find.byKey(const ValueKey('f43-travel-request-request-a')));
        await tester.pumpAndSettle();

        expect(
          find.textContaining('${locale.$2}: branch-before-transfer'),
          findsOneWidget,
        );
        expect(
          find.textContaining('${locale.$2}: branch-after-transfer'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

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
