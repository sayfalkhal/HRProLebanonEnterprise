import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/data/travel_request_read_model.dart';
import 'package:hrpro_desktop/presentation/travel_request_read_page.dart';

const _request = TravelRequestRecord(
  id: 'request-empty-history',
  employeeId: 'employee-empty-history',
  branchId: null,
  destination: 'Beirut',
  businessPurpose: 'Customer meeting',
  departureOn: '2032-06-01',
  returnOn: '2032-06-02',
  projectId: null,
  costCenterId: null,
  estimatedAmount: null,
  estimatedCurrency: null,
  status: 'draft',
  version: 1,
  currentRevision: 1,
  createdAt: '2032-01-01T00:00:00Z',
  updatedAt: '2032-01-01T00:00:00Z',
);

class _EmptyHistoryClient implements TravelRequestClient {
  const _EmptyHistoryClient();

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
      const TravelRequestDetail(
        request: _request,
        approvalSteps: [],
        events: [],
        capabilities: TravelRequestCapabilities(canRead: true),
      );
}

Widget _app(String locale) => MaterialApp(
  locale: Locale(locale),
  home: const TravelRequestDetailPage(
    requestId: _request.id,
    client: _EmptyHistoryClient(),
  ),
);

void main() {
  for (final locale in [
    (
      'en',
      'No approval steps are recorded.',
      'No history is available.',
    ),
    (
      'ar',
      'لا توجد خطوات موافقة مسجلة.',
      'لا يوجد سجل متاح.',
    ),
    (
      'fr',
      'Aucune étape d’approbation enregistrée.',
      'Aucun historique disponible.',
    ),
  ]) {
    testWidgets(
      'empty approval and event history states are localized in ${locale.$1}',
      (tester) async {
        await tester.pumpWidget(_app(locale.$1));
        await tester.pumpAndSettle();

        expect(find.text(locale.$2), findsOneWidget);
        expect(find.text(locale.$3), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
