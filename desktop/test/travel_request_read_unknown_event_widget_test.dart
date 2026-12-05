import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/data/travel_request_read_model.dart';
import 'package:hrpro_desktop/presentation/travel_request_read_page.dart';

const _unknownEvent = 'future_travel_history_event';

const _request = TravelRequestRecord(
  id: 'request-unknown-event',
  employeeId: 'employee-unknown-event',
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

class _TravelUnknownEventClient implements TravelRequestClient {
  const _TravelUnknownEventClient();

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
        events: [
          TravelRequestEvent(
            version: 1,
            event: 'request_created',
            occurredAt: '2032-01-01T00:00:00Z',
          ),
          TravelRequestEvent(
            version: 2,
            event: _unknownEvent,
            occurredAt: '2032-01-02T00:00:00Z',
          ),
        ],
        capabilities: TravelRequestCapabilities(canRead: true),
      );
}

Widget _app(Locale locale) => MaterialApp(
  locale: locale,
  home: const TravelRequestDetailPage(
    requestId: _request.id,
    client: _TravelUnknownEventClient(),
  ),
);

void main() {
  const labels = {
    'en': {'unknown': 'Other event', 'known': 'Request created'},
    'ar': {'unknown': 'حدث آخر', 'known': 'تم إنشاء الطلب'},
    'fr': {'unknown': 'Autre événement', 'known': 'Demande créée'},
  };

  testWidgets(
    'unknown travel history event uses a localized fallback and known event remains localized',
    (tester) async {
      for (final locale in ['en', 'ar', 'fr']) {
        await tester.pumpWidget(_app(Locale(locale)));
        await tester.pumpAndSettle();

        expect(find.text(labels[locale]!['unknown']!), findsOneWidget);
        expect(find.text(labels[locale]!['known']!), findsOneWidget);
        expect(find.text(_unknownEvent), findsNothing);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      }
    },
  );
}
