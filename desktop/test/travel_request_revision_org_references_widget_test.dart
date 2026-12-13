import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/data/travel_request_read_model.dart';
import 'package:hrpro_desktop/presentation/travel_request_read_page.dart';

const _request = TravelRequestRecord(
  id: 'request-org-history',
  employeeId: 'employee-org-history',
  branchId: null,
  destination: 'Beirut',
  businessPurpose: 'Customer meeting',
  departureOn: '2032-06-01',
  returnOn: '2032-06-02',
  projectId: null,
  costCenterId: null,
  estimatedAmount: '125.50',
  estimatedCurrency: 'USD',
  status: 'approved',
  version: 5,
  currentRevision: 3,
  createdAt: '2032-01-01T00:00:00Z',
  updatedAt: '2032-01-04T00:00:00Z',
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
      projectId: 'project-revision-one',
      costCenterId: 'cost-center-revision-one',
      destination: 'Beirut',
      businessPurpose: 'Initial trip',
      departureOn: '2032-06-01',
      returnOn: '2032-06-02',
      estimatedAmount: '100.00',
      estimatedCurrency: 'USD',
      createdAt: '2032-01-01T00:00:00Z',
    ),
    TravelRequestRevision(
      revision: 2,
      revisionKind: 'amendment',
      projectId: 'project-revision-two',
      costCenterId: 'cost-center-revision-two',
      destination: 'Beirut',
      businessPurpose: 'Amended trip',
      departureOn: '2032-06-01',
      returnOn: '2032-06-03',
      estimatedAmount: '125.50',
      estimatedCurrency: 'USD',
      createdAt: '2032-01-02T00:00:00Z',
    ),
    TravelRequestRevision(
      revision: 3,
      revisionKind: 'amendment',
      destination: 'Beirut',
      businessPurpose: 'Trip without organization references',
      departureOn: '2032-06-01',
      returnOn: '2032-06-03',
      estimatedAmount: '125.50',
      estimatedCurrency: 'USD',
      createdAt: '2032-01-03T00:00:00Z',
    ),
  ],
);

class _RevisionReferencesClient implements TravelRequestClient {
  const _RevisionReferencesClient();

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
    client: _RevisionReferencesClient(),
  ),
);

void main() {
  for (final locale in [
    ('en', 'Recorded project ID', 'Recorded cost center ID'),
    ('ar', 'معرّف المشروع المسجل', 'معرّف مركز التكلفة المسجل'),
    ('fr', 'ID de projet enregistré', 'ID de centre de coûts enregistré'),
  ]) {
    testWidgets(
      'organization references stay with their revision and omit nulls in ${locale.$1}',
      (tester) async {
        await tester.pumpWidget(_app(locale.$1));
        await tester.pumpAndSettle();

        for (final revision in [1, 2]) {
          final suffix = revision == 1 ? 'one' : 'two';
          final otherSuffix = revision == 1 ? 'two' : 'one';
          final card = find.byKey(
            ValueKey('f43-travel-estimate-revision-$revision'),
          );
          expect(
            find.descendant(
              of: card,
              matching: find.text(
                '${locale.$2}: project-revision-$suffix',
              ),
            ),
            findsOneWidget,
          );
          expect(
            find.descendant(
              of: card,
              matching: find.text(
                '${locale.$2}: project-revision-$otherSuffix',
              ),
            ),
            findsNothing,
          );
          expect(
            find.descendant(
              of: card,
              matching: find.text(
                '${locale.$3}: cost-center-revision-$suffix',
              ),
            ),
            findsOneWidget,
          );
          expect(
            find.descendant(
              of: card,
              matching: find.text(
                '${locale.$3}: cost-center-revision-$otherSuffix',
              ),
            ),
            findsNothing,
          );
        }

        final noReferences = find.byKey(
          const ValueKey('f43-travel-estimate-revision-3'),
        );
        expect(
          find.descendant(of: noReferences, matching: find.text(locale.$2)),
          findsNothing,
        );
        expect(
          find.descendant(of: noReferences, matching: find.text(locale.$3)),
          findsNothing,
        );
        expect(find.text('project-revision-one'), findsOneWidget);
        expect(find.text('project-revision-two'), findsOneWidget);
        expect(find.text('cost-center-revision-one'), findsOneWidget);
        expect(find.text('cost-center-revision-two'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
