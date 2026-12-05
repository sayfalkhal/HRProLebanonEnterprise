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

const _cycleId = 'c840b1a5-cb71-4f04-9e13-b065899fb147';
const _employeeId = 'af55dfcb-a5e2-4d77-8e93-98a754ca3c89';
const _reviewerId = 'e7eb7ec3-9882-4ec2-9c85-b3446ced70b2';

PerformanceCycleRecord _cycle({String status = 'draft', int version = 3}) =>
    PerformanceCycleRecord(
      id: _cycleId,
      branchId: null,
      title: 'Annual review 2026',
      periodStart: '2026-01-01',
      periodEnd: '2026-12-31',
      status: status,
      version: version,
    );

PerformanceCycleDetail _detail({
  String status = 'draft',
  int version = 3,
  List<PerformanceCycleSubject> subjects = const [],
  List<PerformanceCycleEvent> events = const [],
}) => PerformanceCycleDetail(
  cycle: _cycle(status: status, version: version),
  subjects: subjects,
  events: events,
);

class _FakeCycleClient implements PerformanceCycleClient {
  _FakeCycleClient({
    this.canManage = true,
    this.cycles = const [],
    this.detailResult,
    this.transitionFailure,
  });

  final bool canManage;
  final List<PerformanceCycleRecord> cycles;
  final PerformanceCycleDetail? detailResult;
  final Object? transitionFailure;
  final branchRequests = <String?>[];
  String? createdBranchId;
  String? createdTitle;
  String? createdStart;
  String? createdEnd;
  String? createOperationId;
  String? assignedEmployeeId;
  List<String>? assignedReviewers;
  int? assignmentVersion;
  String? assignmentOperationId;
  final transitionActions = <String>[];
  final transitionVersions = <int>[];
  final transitionOperations = <String>[];

  @override
  Future<PerformanceCycleListResult> list(
    String token,
    String companyId, {
    String? branchId,
  }) async {
    branchRequests.add(branchId);
    return PerformanceCycleListResult(
      cycles: cycles,
      canRead: true,
      canManage: canManage,
    );
  }

  @override
  Future<PerformanceCycleDetail> detail(
    String token,
    String companyId,
    String cycleId,
  ) async => detailResult ?? (throw UnimplementedError());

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
  }) async {
    assignedEmployeeId = employeeId;
    assignedReviewers = reviewerUserIds;
    assignmentVersion = version;
    assignmentOperationId = operationId;
  }

  @override
  Future<void> transition(
    String token,
    String companyId,
    String cycleId, {
    required String action,
    required int version,
    required String operationId,
  }) async {
    transitionActions.add(action);
    transitionVersions.add(version);
    transitionOperations.add(operationId);
    if (transitionFailure != null) throw transitionFailure!;
  }
}

Widget _app(Widget home, {Locale locale = const Locale('en')}) => ProviderScope(
  overrides: [sessionProvider.overrideWith(_CycleSession.new)],
  child: MaterialApp(
    locale: locale,
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    home: home,
  ),
);

void main() {
  for (final localeCase in [
    (
      locale: const Locale('ar'),
      actions: ['إنشاء الدورة', 'تعيين مشارك', 'فتح الدورة', 'إغلاق الدورة'],
    ),
    (
      locale: const Locale('en'),
      actions: ['Cycle created', 'Participant assigned', 'Cycle opened', 'Cycle closed'],
    ),
    (
      locale: const Locale('fr'),
      actions: ['Cycle créé', 'Participant attribué', 'Cycle ouvert', 'Cycle fermé'],
    ),
  ]) {
    testWidgets('localizes cycle event actions in ${localeCase.locale.languageCode}', (
      tester,
    ) async {
      final client = _FakeCycleClient(
        cycles: [_cycle(status: 'closed')],
        detailResult: _detail(
          status: 'closed',
          events: const [
            PerformanceCycleEvent(version: 1, action: 'created', recordedAt: '2026-01-01T10:00:00Z'),
            PerformanceCycleEvent(version: 2, action: 'subject_assigned', recordedAt: '2026-01-02T10:00:00Z'),
            PerformanceCycleEvent(version: 3, action: 'opened', recordedAt: '2026-01-03T10:00:00Z'),
            PerformanceCycleEvent(version: 4, action: 'closed', recordedAt: '2026-01-04T10:00:00Z'),
          ],
        ),
      );
      await tester.pumpWidget(
        _app(
          PerformanceCyclesPage(company: _company, client: client),
          locale: localeCase.locale,
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('performance-cycle-$_cycleId')));
      await tester.pumpAndSettle();

      for (final action in localeCase.actions) {
        expect(find.text(action), findsOneWidget);
      }
      expect(find.text('created'), findsNothing);
      expect(find.text('subject_assigned'), findsNothing);
      expect(find.text('opened'), findsNothing);
      expect(find.text('closed'), findsNothing);
    });
  }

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

  testWidgets('assigns an employee and ordered reviewer IDs to a draft cycle', (
    tester,
  ) async {
    final client = _FakeCycleClient(
      cycles: [_cycle()],
      detailResult: _detail(),
    );
    await tester.pumpWidget(
      _app(PerformanceCyclesPage(company: _company, client: client)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('performance-cycle-$_cycleId')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Assign employee'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('performance-cycle-employee-id')),
      _employeeId,
    );
    await tester.enterText(
      find.byKey(const ValueKey('performance-cycle-reviewers')),
      '$_reviewerId, 38a2e61f-0c74-4f63-8484-a35bfa4a7c22',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Assign'));
    await tester.pumpAndSettle();

    expect(client.assignedEmployeeId, _employeeId);
    expect(client.assignedReviewers, [
      _reviewerId,
      '38a2e61f-0c74-4f63-8484-a35bfa4a7c22',
    ]);
    expect(client.assignmentVersion, 3);
    expect(client.assignmentOperationId, matches(RegExp(r'^[0-9a-f-]{36}$')));
  });

  testWidgets('opens a draft cycle with assigned participants at current version', (
    tester,
  ) async {
    final client = _FakeCycleClient(
      cycles: [_cycle()],
      detailResult: _detail(
        subjects: const [
          PerformanceCycleSubject(
            employeeId: _employeeId,
            branchIdAtAssignment: null,
            reviewerUserIds: [_reviewerId],
            assignmentVersion: 1,
          ),
        ],
      ),
    );
    await tester.pumpWidget(
      _app(PerformanceCyclesPage(company: _company, client: client)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('performance-cycle-$_cycleId')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open cycle'));
    await tester.pumpAndSettle();

    expect(client.transitionActions, ['open']);
    expect(client.transitionVersions, [3]);
    expect(client.transitionOperations.single, matches(RegExp(r'^[0-9a-f-]{36}$')));
  });

  testWidgets('closes an open cycle at current version', (tester) async {
    final client = _FakeCycleClient(
      cycles: [_cycle(status: 'open')],
      detailResult: _detail(status: 'open'),
    );
    await tester.pumpWidget(
      _app(PerformanceCyclesPage(company: _company, client: client)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('performance-cycle-$_cycleId')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Close cycle'));
    await tester.pumpAndSettle();

    expect(client.transitionActions, ['close']);
    expect(client.transitionVersions, [3]);
    expect(client.transitionOperations.single, matches(RegExp(r'^[0-9a-f-]{36}$')));
  });

  testWidgets('409 and 412 transition conflicts clear stale detail and require refresh', (
    tester,
  ) async {
    for (final (action, status) in [
      ('open', 'draft'),
      ('close', 'open'),
    ]) {
      final client = _FakeCycleClient(
        cycles: [_cycle(status: status)],
        detailResult: _detail(
          status: status,
          subjects: const [
            PerformanceCycleSubject(
              employeeId: _employeeId,
              branchIdAtAssignment: null,
              reviewerUserIds: [_reviewerId],
              assignmentVersion: 1,
            ),
          ],
        ),
        transitionFailure: const HostError(ApiFailure.conflict),
      );
      await tester.pumpWidget(
        _app(PerformanceCyclesPage(company: _company, client: client),
          locale: const Locale('fr')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('performance-cycle-$_cycleId')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(action == 'open' ? 'Open cycle' : 'Close cycle'));
      await tester.pumpAndSettle();

      expect(client.transitionActions, [action]);
      expect(client.transitionVersions, [3]);
      expect(client.transitionOperations, hasLength(1));
      expect(
        find.text('Le cycle a changé. Rechargez-le avant de réessayer.'),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('performance-cycle-$_cycleId')), findsNothing);
      expect(find.text('Assign employee'), findsNothing);
      expect(find.text('New cycle'), findsNothing);
      expect(find.text('Réessayer'), findsOneWidget);

      await tester.tap(find.text('Réessayer'));
      await tester.pumpAndSettle();

      expect(client.branchRequests, [null, null]);
      expect(find.byKey(const ValueKey('performance-cycle-$_cycleId')), findsOneWidget);
      expect(find.text('New cycle'), findsOneWidget);
      expect(client.transitionActions, [action]);
      expect(client.transitionOperations, hasLength(1));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    }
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
