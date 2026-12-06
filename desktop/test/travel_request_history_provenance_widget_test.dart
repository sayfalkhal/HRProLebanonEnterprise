import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/data/travel_request_read_model.dart';
import 'package:hrpro_desktop/presentation/travel_request_read_page.dart';

const _request = TravelRequestRecord(
  id: 'request-history',
  employeeId: 'employee-history',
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
  version: 2,
  currentRevision: 1,
  createdAt: '2032-01-01T00:00:00Z',
  updatedAt: '2032-01-02T00:00:00Z',
);

const _detail = TravelRequestDetail(
  request: _request,
  approvalSteps: [],
  events: [
    TravelRequestEvent(
      version: 1,
      event: 'request_created',
      occurredAt: '2032-01-01T01:02:03Z',
    ),
    TravelRequestEvent(
      version: 2,
      event: 'amendment_submitted',
      occurredAt: '2032-01-02T04:05:06Z',
    ),
  ],
  capabilities: TravelRequestCapabilities(canRead: true),
);

class _HistoryClient implements TravelRequestClient {
  bool failFirstDetail = false;
  int detailCalls = 0;

  @override
  Future<List<TravelRequestSubject>> availableSubjects() async => const [];

  @override
  Future<TravelRequestListResult> requestsForEmployee(String employeeId) async =>
      const TravelRequestListResult(
        requests: [],
        capabilities: TravelRequestCapabilities(),
      );

  @override
  Future<TravelRequestDetail> detail(String requestId) async {
    detailCalls++;
    if (failFirstDetail && detailCalls == 1) {
      throw const HostError(ApiFailure.forbidden);
    }
    return _detail;
  }
}

Widget _app(_HistoryClient client, String locale) => MaterialApp(
  locale: Locale(locale),
  home: TravelRequestDetailPage(
    requestId: _request.id,
    client: client,
  ),
);

void main() {
  for (final locale in [
    (
      'en',
      'Request created',
      'Amendment submitted',
      'Version 1',
      'Version 2',
      'Recorded at',
    ),
    (
      'ar',
      'تم إنشاء الطلب',
      'تم تقديم تعديل',
      'الإصدار 1',
      'الإصدار 2',
      'وقت التسجيل',
    ),
    (
      'fr',
      'Demande créée',
      'Modification soumise',
      'Version 1',
      'Version 2',
      'Enregistré le',
    ),
  ]) {
    testWidgets(
      'history events keep version and occurrence time paired in ${locale.$1}',
      (tester) async {
        final client = _HistoryClient();
        await tester.pumpWidget(_app(client, locale.$1));
        await tester.pumpAndSettle();

        final created = find.ancestor(
          of: find.text(locale.$2),
          matching: find.byType(ListTile),
        );
        expect(created, findsOneWidget);
        expect(
          find.descendant(of: created, matching: find.text(locale.$4)),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: created,
            matching: find.text(
              '${locale.$6}: 2032-01-01T01:02:03Z',
            ),
          ),
          findsOneWidget,
        );

        final amendment = find.ancestor(
          of: find.text(locale.$3),
          matching: find.byType(ListTile),
        );
        expect(amendment, findsOneWidget);
        expect(
          find.descendant(of: amendment, matching: find.text(locale.$5)),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: amendment,
            matching: find.text(
              '${locale.$6}: 2032-01-02T04:05:06Z',
            ),
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('failed detail load can be retried successfully', (tester) async {
    final client = _HistoryClient()..failFirstDetail = true;
    await tester.pumpWidget(_app(client, 'en'));
    await tester.pumpAndSettle();

    expect(find.text('Could not load authorized request details.'), findsOneWidget);
    expect(find.byKey(const ValueKey('f43-travel-retry')), findsOneWidget);
    expect(find.text('Request created'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('f43-travel-retry')));
    await tester.pumpAndSettle();

    expect(client.detailCalls, 2);
    expect(find.text('Request created'), findsOneWidget);
    expect(find.text('Amendment submitted'), findsOneWidget);
    expect(find.textContaining('Recorded at: 2032-01-01T01:02:03Z'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
