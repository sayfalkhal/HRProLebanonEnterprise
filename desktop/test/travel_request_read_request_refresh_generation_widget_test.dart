import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/data/travel_request_read_model.dart';
import 'package:hrpro_desktop/presentation/travel_request_read_page.dart';

class _ControlledTravelRequestClient implements TravelRequestClient {
  final pendingRequestLoads = <Completer<TravelRequestListResult>>[];

  @override
  Future<List<TravelRequestSubject>> availableSubjects() async => const [
    TravelRequestSubject(id: 'employee-a', employeeNo: 'EMP-001'),
  ];

  @override
  Future<TravelRequestListResult> requestsForEmployee(String employeeId) {
    final pending = Completer<TravelRequestListResult>();
    pendingRequestLoads.add(pending);
    return pending.future;
  }

  @override
  Future<TravelRequestDetail> detail(String requestId) async =>
      throw UnsupportedError('No detail request is expected in this test.');
}

TravelRequestRecord _request(String id, String destination) =>
    TravelRequestRecord(
      id: id,
      employeeId: 'employee-a',
      branchId: null,
      destination: destination,
      businessPurpose: 'Synthetic purpose',
      departureOn: '2032-06-01',
      returnOn: '2032-06-02',
      projectId: null,
      costCenterId: null,
      estimatedAmount: null,
      estimatedCurrency: null,
      status: 'pending_approval',
      version: 1,
      currentRevision: 1,
      createdAt: '2032-01-01T00:00:00Z',
      updatedAt: '2032-01-01T00:00:00Z',
    );

TravelRequestListResult _result(String id, String destination) =>
    TravelRequestListResult(
      requests: [_request(id, destination)],
      capabilities: const TravelRequestCapabilities(canManage: false),
    );

void main() {
  testWidgets(
    'latest request refresh wins when responses complete out of order (NOT RUN)',
    (tester) async {
      final client = _ControlledTravelRequestClient();
      const company = Company('company-a', 'A', {'en': 'Company A'});
      await tester.pumpWidget(
        MaterialApp(
          home: TravelRequestReadPage(company: company, client: client),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('f43-travel-subject')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('EMP-001').last);
      await tester.pump();
      expect(client.pendingRequestLoads, hasLength(1));

      await tester.tap(find.byTooltip('Refresh'));
      await tester.pump();
      expect(client.pendingRequestLoads, hasLength(2));

      client.pendingRequestLoads[1].complete(
        _result('newer-request', 'Newest refresh result'),
      );
      await tester.pumpAndSettle();
      expect(find.text('Newest refresh result'), findsOneWidget);

      client.pendingRequestLoads[0].complete(
        _result('older-request', 'Older refresh result'),
      );
      await tester.pumpAndSettle();
      expect(find.text('Newest refresh result'), findsOneWidget);
      expect(find.text('Older refresh result'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
