import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/data/travel_request_read_model.dart';
import 'package:hrpro_desktop/presentation/travel_request_read_page.dart';

class _ControlledSubjectClient implements TravelRequestClient {
  final pendingSubjectLoads = <Completer<List<TravelRequestSubject>>>[];

  @override
  Future<List<TravelRequestSubject>> availableSubjects() {
    final pending = Completer<List<TravelRequestSubject>>();
    pendingSubjectLoads.add(pending);
    return pending.future;
  }

  @override
  Future<TravelRequestListResult> requestsForEmployee(String employeeId) async =>
      const TravelRequestListResult(
        requests: [],
        capabilities: TravelRequestCapabilities(),
      );

  @override
  Future<TravelRequestDetail> detail(String requestId) async =>
      throw UnsupportedError('No detail request is expected in this test.');
}

void main() {
  testWidgets(
    'latest authorized-subject refresh wins when responses complete out of order (NOT RUN)',
    (tester) async {
      final client = _ControlledSubjectClient();
      const company = Company('company-a', 'A', {'en': 'Company A'});
      await tester.pumpWidget(
        MaterialApp(
          home: TravelRequestReadPage(company: company, client: client),
        ),
      );
      await tester.pump();
      expect(client.pendingSubjectLoads, hasLength(1));

      await tester.tap(find.byTooltip('Refresh'));
      await tester.pump();
      expect(client.pendingSubjectLoads, hasLength(2));

      client.pendingSubjectLoads[1].complete(const [
        TravelRequestSubject(id: 'employee-new', employeeNo: 'EMP-NEW'),
      ]);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('f43-travel-subject')));
      await tester.pumpAndSettle();
      expect(find.text('EMP-NEW'), findsOneWidget);
      expect(find.text('EMP-OLD'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      client.pendingSubjectLoads[0].complete(const [
        TravelRequestSubject(id: 'employee-old', employeeNo: 'EMP-OLD'),
      ]);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('f43-travel-subject')));
      await tester.pumpAndSettle();
      expect(find.text('EMP-NEW'), findsOneWidget);
      expect(find.text('EMP-OLD'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
