import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/application/providers.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/l10n/generated/app_localizations.dart';
import 'package:hrpro_desktop/presentation/travel_review_queue_page.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

// Source-only review-queue retry coverage. NOT RUN under the owner gate.

final class _TravelQueueRetrySession extends SessionController {
  @override
  String? build() => 'travel-queue-retry-session';
}

const _companyId = '98000000-0000-4000-a000-000000000001';
const _requestId = '98000000-0000-4000-a000-000000000002';
const _company = Company(_companyId, 'TRAVEL', {
  'ar': 'شركة السفر',
  'en': 'Travel company',
  'fr': 'Société de voyage',
});
const _queuePath = '/v1/companies/$_companyId/travel/review-queue';

http.Response _json(Object value, [int status = 200]) => http.Response.bytes(
  utf8.encode(jsonEncode(value)),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

Map<String, Object?> _request() => {
  'id': _requestId,
  'employee_id': '98000000-0000-4000-a000-000000000003',
  'branch_id': null,
  'destination': 'Tripoli',
  'business_purpose': 'Supplier meeting',
  'departure_on': '2032-06-10',
  'return_on': '2032-06-12',
  'estimated_amount': '125.25',
  'estimated_currency': 'EUR',
  'version': 4,
  'current_step': 2,
};

Future<void> _expectQueueReadRetry(
  WidgetTester tester, {
  required String locale,
  required String error,
  required String refresh,
}) async {
  var reads = 0;
  final client = MockClient((request) async {
    expect(request.method, 'GET');
    expect(request.url.path, _queuePath);
    expect(request.url.queryParameters, isEmpty);
    reads++;
    if (reads == 1) return _json({'error': 'synthetic_unavailable'}, 503);
    return _json({
      'requests': [_request()],
      'capabilities': {'can_review': true},
    });
  });
  addTearDown(client.close);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sessionProvider.overrideWith(_TravelQueueRetrySession.new),
        hostProvider.overrideWithValue(
          HostClient(
            Uri.parse('https://travel-queue-retry.test'),
            client,
            allowLoopbackHttp: false,
          ),
        ),
      ],
      child: MaterialApp(
        locale: Locale(locale),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: TravelReviewQueuePage(company: _company),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('travel-review-queue-scope')));
  await tester.pumpAndSettle();
  await tester.tap(find.text(locale == 'ar'
      ? 'طلبات الشركة فقط'
      : locale == 'fr'
          ? 'Demandes entreprise uniquement'
          : 'Company-wide requests only').last);
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('travel-review-queue-load')));
  await tester.pumpAndSettle();

  expect(reads, 1);
  expect(find.text(error), findsOneWidget);
  expect(find.byTooltip(refresh), findsOneWidget);
  expect(find.text('Supplier meeting'), findsNothing);
  await tester.tap(find.byKey(const ValueKey('travel-review-queue-refresh')));
  await tester.pumpAndSettle();

  expect(reads, 2);
  expect(find.text(error), findsNothing);
  expect(find.text('Supplier meeting'), findsOneWidget);
  expect(find.byKey(const ValueKey('travel-review-approve-$_requestId')), findsOneWidget);
  expect(find.text('synthetic_unavailable'), findsNothing);
  expect(tester.takeException(), isNull);
}

void main() {
  testWidgets('review queue load recovers after failure in Arabic', (tester) async {
    await _expectQueueReadRetry(
      tester,
      locale: 'ar',
      error: 'تعذّر تحميل قائمة المراجعة أو تسجيل القرار.',
      refresh: 'تحديث',
    );
  });

  testWidgets('review queue load recovers after failure in English', (tester) async {
    await _expectQueueReadRetry(
      tester,
      locale: 'en',
      error: 'The review queue could not be loaded or the decision could not be recorded.',
      refresh: 'Refresh',
    );
  });

  testWidgets('review queue load recovers after failure in French', (tester) async {
    await _expectQueueReadRetry(
      tester,
      locale: 'fr',
      error: 'Impossible de charger la file ou d’enregistrer la décision.',
      refresh: 'Actualiser',
    );
  });
}
