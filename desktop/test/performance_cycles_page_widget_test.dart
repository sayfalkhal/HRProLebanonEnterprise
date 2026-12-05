import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/application/providers.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/data/performance_cycle_client.dart';
import 'package:hrpro_desktop/l10n/generated/app_localizations.dart';
import 'package:hrpro_desktop/presentation/performance_cycles_page.dart';

final class _CycleSession extends SessionController {
  @override
  String? build() => 'cycle-session';
}

const _company = Company(
  'company-a',
  'A',
  {'ar': 'شركة أ', 'en': 'Company A', 'fr': 'Société A'},
);

class _FakeCycleClient implements PerformanceCycleClient {
  _FakeCycleClient({this.canManage = true});

  final bool canManage;
  final branchRequests = <String?>[];
  String? createdBranchId;
  String? createdTitle;
  String? createdStart;
  String? createdEnd;
  String? createOperationId;

  @override
  Future<PerformanceCycleListResult> list(
    String token,
    String companyId, {
    String? branchId,
  }) async {
    branchRequests.add(branchId);
    return PerformanceCycleListResult(
      cycles: const [],
      canRead: true,
      canManage: canManage,
    );
  }

  @override
  Future<PerformanceCycleDetail> detail(
    String token,
    String companyId,
    String cycleId,
  ) async => throw UnimplementedError();

  @override
  Future<void> create(
    String token,
    String companyId, {
    required String title,
    required String periodStart,
    required String periodEnd,
    String? branchId,
    required String operationId,
  }) async {
    createdBranchId = branchId;
    createdTitle = title;
    createdStart = periodStart;
    createdEnd = periodEnd;
    createOperationId = operationId;
  }

  @override
  Future<void> assignSubject(
    String token,
    String companyId,
    String cycleId, {
    required String employeeId,
    required List<String> reviewerUserIds,
    required int version,
    required String operationId,
  }) async => throw UnimplementedError();

  @override
  Future<void> transition(
    String token,
    String companyId,
    String cycleId, {
    required String action,
    required int version,
    required String operationId,
  }) async => throw UnimplementedError();
}

Widget _app(Widget home) => ProviderScope(
  overrides: [sessionProvider.overrideWith(_CycleSession.new)],
  child: MaterialApp(
    locale: const Locale('en'),
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    home: home,
  ),
);

void main() {
  testWidgets('creates a company-scope cycle with the exact date fields', (
    tester,
  ) async {
    final client = _FakeCycleClient();
    await tester.pumpWidget(
      _app(PerformanceCyclesPage(company: _company, client: client)),
    );
    await tester.pumpAndSettle();

    expect(client.branchRequests, [null]);
    await tester.tap(find.text('New cycle'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('performance-cycle-title')),
      'Annual review 2026',
    );
    await tester.enterText(
      find.byKey(const ValueKey('performance-cycle-start')),
      '2026-01-01',
    );
    await tester.enterText(
      find.byKey(const ValueKey('performance-cycle-end')),
      '2026-12-31',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Create'));
    await tester.pumpAndSettle();

    expect(client.createdBranchId, isNull);
    expect(client.createdTitle, 'Annual review 2026');
    expect(client.createdStart, '2026-01-01');
    expect(client.createdEnd, '2026-12-31');
    expect(client.createOperationId, matches(RegExp(r'^[0-9a-f-]{36}$')));
    expect(client.branchRequests, [null, null]);
  });

  testWidgets('read-only capability cannot create a cycle', (tester) async {
    final client = _FakeCycleClient(canManage: false);
    await tester.pumpWidget(
      _app(PerformanceCyclesPage(company: _company, client: client)),
    );
    await tester.pumpAndSettle();

    expect(find.text('New cycle'), findsNothing);
    expect(find.text('No cycles in this scope.'), findsOneWidget);
  });

  testWidgets('editing scope invalidates prior manage capability', (tester) async {
    final client = _FakeCycleClient();
    await tester.pumpWidget(
      _app(PerformanceCyclesPage(company: _company, client: client)),
    );
    await tester.pumpAndSettle();
    expect(find.text('New cycle'), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey('performance-cycle-branch-scope')),
      'af55dfcb-a5e2-4d77-8e93-98a754ca3c89',
    );
    await tester.pumpAndSettle();

    expect(find.text('New cycle'), findsNothing);
    expect(client.branchRequests, [null]);
    expect(client.createdTitle, isNull);
  });
}
