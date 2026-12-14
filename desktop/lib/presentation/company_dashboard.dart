import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/providers.dart';
import '../data/host_client.dart';
import '../data/travel_request_http_client.dart';
import '../data/f44_goal_reference_source.dart';
import '../data/f44_goal_http_client.dart';
import '../data/performance_cycle_client.dart';
import 'branch_directory.dart';
import 'employee_directory.dart';
import 'employee_groups_page.dart';
import 'employee_onboarding_page.dart';
import 'employee_contracts.dart';
import 'employee_documents.dart';
import 'attendance_page.dart';
import 'leave_management.dart';
import 'leave_calendar.dart';
import 'payroll_periods_page.dart';
import 'organization_directory.dart';
import 'company_access.dart';
import 'employee_eos_policy_sources_page.dart';
import 'travel_approval_policy_page.dart';
import 'fleet_management.dart';
import 'travel_request_read_page.dart';
import 'travel_review_queue_page.dart';
import 'recruitment_requests_page.dart';
import 'recruitment_interviews_page.dart';
import 'report_center_page.dart';
import 'training_catalog_page.dart';
import 'training_sessions_page.dart';
import 'staffing_plan_page.dart';
import '../data/staffing_plan_http_client.dart';
import 'f44_goal_management_page.dart';
import 'performance_cycles_page.dart';
import 'employee_shift_requests_page.dart';
import 'shift_approval_page.dart';
import 'employee_identity_bindings_page.dart';
import 'my_expense_claims_page.dart';

final _branchAttendanceAccessProvider = FutureProvider.autoDispose
    .family<bool, String>((ref, companyId) async {
      final token = ref.watch(sessionProvider);
      if (token == null) throw const HostError(ApiFailure.unauthorized);
      final branches = await ref
          .watch(hostProvider)
          .listBranches(token, companyId);
      return branches.items.any(
        (branch) => !branch.archived && branch.canReadAttendance,
      );
    });

final _organizationDirectoryAccessProvider = FutureProvider.autoDispose
    .family<bool, Company>((ref, company) async {
      if (company.canReadOrganization) return true;
      final token = ref.watch(sessionProvider);
      if (token == null) throw const HostError(ApiFailure.unauthorized);

      // The endpoint rejects callers without company or active-branch
      // organization access, and its unit rows are scoped by that permission.
      // The branch list is filtered separately by branch RLS, so use the unit
      // rows instead of guessing from dashboard aggregates or branch rows.
      final directory = await ref
          .watch(hostProvider)
          .organizationUnits(token, company.id);
      return directory.items.isNotEmpty;
    });

final _travelRequestAccessProvider = FutureProvider.autoDispose
    .family<bool, Company>((ref, company) async {
      final token = ref.watch(sessionProvider);
      if (token == null) throw const HostError(ApiFailure.unauthorized);
      final client = HostTravelRequestClient(
        host: ref.watch(hostProvider),
        token: token,
        companyId: company.id,
      );
      return (await client.availableSubjects()).isNotEmpty;
    });

final _trainingCatalogAccessProvider = FutureProvider.autoDispose
    .family<bool, String>((ref, companyId) async {
      final token = ref.watch(sessionProvider);
      if (token == null) throw const HostError(ApiFailure.unauthorized);
      final host = ref.watch(hostProvider);
      try {
        final result = await host.trainingProviders(token, companyId);
        final capabilities = result.capabilities;
        if (capabilities.canRead ||
            capabilities.canManage ||
            capabilities.canReview) {
          return true;
        }
      } on HostError catch (error) {
        if (error.reason == ApiFailure.unauthorized) rethrow;
      }
      // Instructor rows are readable by branch-scoped training roles even
      // when company-scoped provider metadata is not available to the actor.
      final instructors = await host.trainingInstructors(token, companyId);
      final capabilities = instructors.capabilities;
      return capabilities.canRead ||
          capabilities.canManage ||
          capabilities.canReview;
    });

final _trainingSessionsAccessProvider = FutureProvider.autoDispose
    .family<bool, String>((ref, companyId) async {
      final token = ref.watch(sessionProvider);
      if (token == null) throw const HostError(ApiFailure.unauthorized);
      final result = await ref
          .watch(hostProvider)
          .trainingSessions(token, companyId);
      final capabilities = result.capabilities;
      return capabilities.canRead ||
          capabilities.canManage ||
          capabilities.canEnroll ||
          capabilities.canRecordAttendance ||
          capabilities.canReview;
    });
final _staffingPlanAccessProvider = FutureProvider.autoDispose
    .family<bool, String>((ref, companyId) async {
      final token = ref.watch(sessionProvider);
      if (token == null) return false;
      final client = HostStaffingPlanClient(ref.watch(hostProvider));
      try {
        await client.listPlans(
          token: token,
          companyId: companyId,
          limit: 1,
          offset: 0,
        );
        return true;
      } on HostError catch (error) {
        if (error.reason == ApiFailure.forbidden ||
            error.reason == ApiFailure.unauthorized) {
          return false;
        }
        rethrow;
      }
    });

String _text(BuildContext context, String ar, String en, String fr) =>
    switch (Localizations.localeOf(context).languageCode) {
      'ar' => ar,
      'fr' => fr,
      _ => en,
    };

class CompanyDashboardPage extends ConsumerWidget {
  const CompanyDashboardPage({super.key, required this.company});

  final Company company;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final locale = Localizations.localeOf(context).languageCode;
    final dashboard = ref.watch(dashboardProvider(company.id));
    final branchAttendanceAccess = _branchAttendanceAccessProvider(company.id);
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(company.name(locale), overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            tooltip: _text(context, 'تحديث', 'Refresh', 'Actualiser'),
            onPressed: () {
              ref.invalidate(dashboardProvider(company.id));
              ref.invalidate(branchAttendanceAccess);
              ref.invalidate(_travelRequestAccessProvider(company));
            },
            icon: const Icon(Icons.refresh),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: dashboard.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.cloud_off_outlined, color: colors.error),
                    const SizedBox(height: 12),
                    Text(
                      _text(
                        context,
                        'تعذّر تحميل لوحة الشركة. تحقق من الاتصال والصلاحيات.',
                        'The company dashboard could not load. Check the connection and your access.',
                        'Impossible de charger le tableau de bord. Vérifiez la connexion et vos accès.',
                      ),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 12),
                    FilledButton.icon(
                      onPressed: () {
                        ref.invalidate(dashboardProvider(company.id));
                        ref.invalidate(branchAttendanceAccess);
                      },
                      icon: const Icon(Icons.refresh),
                      label: Text(
                        _text(context, 'إعادة المحاولة', 'Retry', 'Réessayer'),
                      ),
                    ),
                    Consumer(
                      builder: (context, ref, _) {
                        final branchCanReadAttendance = ref
                            .watch(branchAttendanceAccess)
                            .maybeWhen(
                              data: (allowed) => allowed,
                              orElse: () => false,
                            );
                        return branchCanReadAttendance
                            ? Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  _reportCenterQuickAccessCard(context),
                                  _attendanceQuickAccessCard(context),
                                ],
                              )
                            : const SizedBox.shrink();
                      },
                    ),
                    Consumer(
                      builder: (context, ref, _) => LayoutBuilder(
                        builder: (context, constraints) => Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _organizationEntry(
                              context,
                              company,
                              ref.watch(
                                _organizationDirectoryAccessProvider(company),
                              ),
                              metricWidth: constraints.maxWidth,
                            ),
                            if (company.canReadSensitive)
                              EmployeeEosPolicySourcesEntry(
                                company: company,
                                width: constraints.maxWidth,
                              ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        data: (summary) => LayoutBuilder(
          builder: (context, bounds) {
            final horizontal = bounds.maxWidth >= 1000 ? 32.0 : 16.0;
            final innerWidth = bounds.maxWidth - horizontal * 2;
            final metricWidth = innerWidth >= 1240
                ? (innerWidth - 36) / 4
                : innerWidth >= 680
                ? (innerWidth - 12) / 2
                : innerWidth;
            final metrics = _metrics(context, summary);
            return SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(horizontal, 24, horizontal, 32),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1500),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        _text(
                          context,
                          'لوحة التحكم',
                          'Dashboard',
                          'Tableau de bord',
                        ),
                        style: Theme.of(context).textTheme.headlineMedium
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${company.name(locale)} · ${company.code}',
                        textDirection: TextDirection.ltr,
                        style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 24),
                      if (metrics.isEmpty)
                        Card(
                          child: Padding(
                            padding: const EdgeInsets.all(20),
                            child: Text(
                              _text(
                                context,
                                'لا توجد مؤشرات متاحة ضمن صلاحيات حسابك.',
                                'No dashboard metrics are available for your account.',
                                'Aucun indicateur n’est disponible pour votre compte.',
                              ),
                            ),
                          ),
                        )
                      else
                        Wrap(
                          spacing: 12,
                          runSpacing: 12,
                          children: [
                            for (final metric in metrics)
                              SizedBox(
                                width: metricWidth,
                                child: _MetricCard(metric: metric),
                              ),
                          ],
                        ),
                      const SizedBox(height: 28),
                      Text(
                        _text(
                          context,
                          'الوصول السريع',
                          'Quick access',
                          'Accès rapide',
                        ),
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 12,
                        runSpacing: 12,
                        children: [
                          SizedBox(
                            width: metricWidth,
                            child: _reportCenterQuickAccessCard(context),
                          ),
                          if (company.canReadSensitive)
                            EmployeeEosPolicySourcesEntry(
                              company: company,
                              width: metricWidth,
                            ),
                          Consumer(
                            builder: (context, ref, _) => TravelApprovalPolicyEntry(
                              company: company,
                              metricWidth: metricWidth,
                            ),
                          ),
                          Consumer(
                            builder: (context, ref, _) {
                              final branchCanReadAttendance = summary.canReadEmployees
                                  ? false
                                  : ref
                                        .watch(branchAttendanceAccess)
                                        .maybeWhen(
                                          data: (allowed) => allowed,
                                          orElse: () => false,
                                        );
                              if (!summary.canReadEmployees &&
                                  !branchCanReadAttendance) {
                                return const SizedBox.shrink();
                              }
                              return SizedBox(
                                width: metricWidth,
                                child: _attendanceQuickAccessCard(context),
                              );
                            },
                          ),
                          if (company.canManage)
                            SizedBox(
                              width: metricWidth,
                              child: _QuickAccessCard(
                                title: _text(
                                  context,
                                  'فترات الرواتب',
                                  'Payroll periods',
                                  'Périodes de paie',
                                ),
                                detail: _text(
                                  context,
                                  'إنشاء الفترات ومراجعة تشغيلات المسودة.',
                                  'Create periods and review Draft runs.',
                                  'Créer des périodes et consulter les brouillons.',
                                ),
                                icon: Icons.payments_outlined,
                                onTap: () => Navigator.of(context).push(
                                  MaterialPageRoute<void>(
                                    builder: (_) =>
                                        PayrollPeriodsPage(company: company),
                                  ),
                                ),
                              ),
                            ),
                          if (summary.canReadEmployees)
                            SizedBox(
                              width: metricWidth,
                              child: _QuickAccessCard(
                                title: _text(
                                  context,
                                  'تقويم الإجازات',
                                  'Leave calendar',
                                  'Calendrier des congés',
                                ),
                                detail: _text(
                                  context,
                                  'عرض الإجازات المعلّقة والموافق عليها حسب التاريخ.',
                                  'View pending and approved leave by date.',
                                  'Consultez les congés en attente et approuvés par date.',
                                ),
                                icon: Icons.calendar_month_outlined,
                                onTap: () => Navigator.of(context).push(
                                  MaterialPageRoute<void>(
                                    builder: (_) =>
                                        LeaveCalendarPage(company: company),
                                  ),
                                ),
                              ),
                            ),
                          if (company.canManageEmployees &&
                              company.canReadSensitive)
                            SizedBox(
                              width: metricWidth,
                              child: _QuickAccessCard(
                                key: const ValueKey('dashboard-employee-onboarding-entry'),
                                title: _text(
                                  context,
                                  'تهيئة الموظفين الجدد',
                                  'Employee onboarding',
                                  'Intégration des employés',
                                ),
                                detail: _text(
                                  context,
                                  'إدارة القوالب وبدء التهيئة لموظف مسجل ضمن الشركة.',
                                  'Manage templates and start onboarding for an existing company employee.',
                                  'Gérez les modèles et démarrez l’intégration d’un employé déjà enregistré dans l’entreprise.',
                                ),
                                icon: Icons.checklist_outlined,
                                onTap: () => Navigator.of(context).push(
                                  MaterialPageRoute<void>(
                                    builder: (_) => EmployeeOnboardingPage(
                                      company: company,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          if (company.canManageEmployees &&
                              company.canReadSensitive)
                            SizedBox(
                              width: metricWidth,
                              child: _QuickAccessCard(
                                key: const ValueKey('dashboard-employee-groups-entry'),
                                title: _text(
                                  context,
                                  'مجموعات الموظفين',
                                  'Employee groups',
                                  'Groupes de salariés',
                                ),
                                detail: _text(
                                  context,
                                  'إدارة المجموعات وعضويات الموظفين المؤرخة.',
                                  'Manage employee groups and dated memberships.',
                                  'Gérer les groupes et les adhésions datées.',
                                ),
                                icon: Icons.groups_outlined,
                                onTap: () => Navigator.of(context).push(
                                  MaterialPageRoute<void>(
                                    builder: (_) =>
                                        EmployeeGroupsPage(company: company),
                                  ),
                                ),
                              ),
                            ),
                          Consumer(
                            builder: (context, ref, _) => ref
                                .watch(_travelRequestAccessProvider(company))
                                .maybeWhen(
                                  data: (allowed) => allowed
                                      ? SizedBox(
                                          width: metricWidth,
                                          child: _QuickAccessCard(
                                            key: const ValueKey('dashboard-f43-travel-entry'),
                                            title: _text(context, 'طلبات السفر', 'Travel requests', 'Demandes de voyage'),
                                            detail: _text(context, 'عرض الطلبات والتقديرات ضمن صلاحيات السفر.', 'View requests and estimates within travel access.', 'Consulter les demandes et estimations selon les droits de voyage.'),
                                            icon: Icons.flight_takeoff_outlined,
                                            onTap: () {
                                              final token = ref.read(sessionProvider);
                                              if (token == null) return;
                                              final host = ref.read(hostProvider);
                                              Navigator.of(context).push(
                                                MaterialPageRoute<void>(
                                                  builder: (_) => TravelRequestReadPage(
                                                    company: company,
                                                    client: HostTravelRequestClient(
                                                      host: host,
                                                      token: token,
                                                      companyId: company.id,
                                                    ),
                                                  ),
                                                ),
                                              );
                                            },
                                          ),
                                        )
                                      : const SizedBox.shrink(),
                                  orElse: () => const SizedBox.shrink(),
                                ),
                            builder: (context, ref, _) => SizedBox(
                              width: metricWidth,
                              child: _QuickAccessCard(
                                key: const ValueKey('dashboard-f44-goals-entry'),
                                title: _text(context, 'الأهداف ومؤشرات الأداء', 'Goals and KPIs', 'Objectifs et indicateurs'),
                                detail: _text(context, 'إدارة الأهداف والنتائج اليدوية ضمن النطاق المصرح به.', 'Manage goals and manual results within your authorized scope.', 'Gérer les objectifs et résultats manuels dans votre périmètre autorisé.'),
                                icon: Icons.track_changes_outlined,
                                onTap: () {
                                  final token = ref.read(sessionProvider);
                                  if (token == null) return;
                                  final host = ref.read(hostProvider);
                                  final references = F44AuthorizedDirectoryReferences(
                                    host: host,
                                    token: token,
                                    company: company,
                                  );
                                  Navigator.of(context).push(
                                    MaterialPageRoute<void>(
                                      builder: (_) => F44GoalManagementPage(
                                        company: company,
                                        client: HostF44GoalClient(
                                          host: host,
                                          token: token,
                                          companyId: company.id,
                                          references: references,
                                        ),
                                      ),
                                    ),
                                  );
                                },
                              ),
                            ),
                          ),
                          Consumer(
                            builder: (context, ref, _) => SizedBox(
                              width: metricWidth,
                              child: _QuickAccessCard(
                                key: const ValueKey('dashboard-f45-performance-cycles-entry'),
                                title: _text(context, 'دورات تقييم الأداء', 'Performance cycles', 'Cycles d’évaluation'),
                                detail: _text(context, 'إعداد الفترات وتعيين المشاركين ضمن النطاق المصرح به.', 'Set cycle periods and assign participants within your authorized scope.', 'Définissez les périodes et attribuez les participants dans votre périmètre autorisé.'),
                                icon: Icons.rate_review_outlined,
                                onTap: () => Navigator.of(context).push(
                                  MaterialPageRoute<void>(
                                    builder: (_) => PerformanceCyclesPage(
                                      company: company,
                                      client: PerformanceCycleHttpClient(
                                        ref.read(hostProvider),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          Consumer(
                            builder: (context, ref, _) => _staffingPlanEntry(
                              context,
                              ref,
                              company,
                              ref.watch(_staffingPlanAccessProvider(company.id)),
                              metricWidth: metricWidth,
                            ),
                          ),
                          Consumer(
                            builder: (context, ref, _) => _trainingCatalogEntry(
                              context,
                              company,
                              ref.watch(_trainingCatalogAccessProvider(company.id)),
                              metricWidth: metricWidth,
                            ),
                          ),
                          Consumer(
                            builder: (context, ref, _) => _trainingSessionsEntry(
                              context,
                              company,
                              ref.watch(_trainingSessionsAccessProvider(company.id)),
                              metricWidth: metricWidth,
                            ),
                          ),
                          if (summary.canReadEmployees)
                            SizedBox(
                              width: metricWidth,
                              child: _QuickAccessCard(
                                title: _text(
                                  context,
                                  'طلبات الإجازات',
                                  'Leave requests',
                                  'Demandes de congé',
                                ),
                                detail: _text(
                                  context,
                                  'مراجعة طلبات الشركة وتصفيتها واعتمادها.',
                                  'Review, filter, and decide company leave requests.',
                                  'Consultez, filtrez et décidez les demandes de l’entreprise.',
                                ),
                                icon: Icons.event_available_outlined,
                                onTap: () => Navigator.of(context).push(
                                  MaterialPageRoute<void>(
                                    builder: (_) =>
                                        LeaveManagementPage(company: company),
                                  ),
                                ),
                              ),
                            ),
                          if (summary.canReadEmployees)
                            SizedBox(
                              width: metricWidth,
                              child: _QuickAccessCard(
                                title: _text(
                                  context,
                                  'الموظفون',
                                  'Employees',
                                  'Personnel',
                                ),
                                detail: _text(
                                  context,
                                  'عرض ملفات الموظفين وإدارتها حسب الصلاحيات.',
                                  'View and manage employee files within your access.',
                                  'Consulter et gérer les dossiers selon vos accès.',
                                ),
                                icon: Icons.badge_outlined,
                                onTap: () => Navigator.of(context).push(
                                  MaterialPageRoute<void>(
                                    builder: (_) =>
                                        EmployeeDirectoryPage(company: company),
                                  ),
                                ),
                              ),
                            ),
                          if (summary.canReadEmployees)
                            SizedBox(
                              width: metricWidth,
                              child: _QuickAccessCard(
                                title: _text(
                                  context,
                                  'وثائق الموظفين',
                                  'Employee documents',
                                  'Documents du personnel',
                                ),
                                detail: _text(
                                  context,
                                  'رفع وتنزيل مؤمّن للوثائق الحساسة.',
                                  'Secure uploads and downloads for sensitive files.',
                                  'Téléversement et téléchargement sécurisés des dossiers sensibles.',
                                ),
                                icon: Icons.folder_shared_outlined,
                                onTap: () => Navigator.of(context).push(
                                  MaterialPageRoute<void>(
                                    builder: (_) =>
                                        EmployeeDocumentsPage(company: company),
                                  ),
                                ),
                              ),
                            ),
                          if (summary.canReadEmployees)
                            SizedBox(
                              width: metricWidth,
                              child: _QuickAccessCard(
                                title: _text(
                                  context,
                                  'عقود الموظفين',
                                  'Employee contracts',
                                  'Contrats du personnel',
                                ),
                                detail: _text(
                                  context,
                                  'سجلات العقود السرية وتواريخها لكل موظف.',
                                  'Confidential contract records and dates for each employee.',
                                  'Dossiers confidentiels et dates des contrats.',
                                ),
                                icon: Icons.description_outlined,
                                onTap: () => Navigator.of(context).push(
                                  MaterialPageRoute<void>(
                                    builder: (_) =>
                                        EmployeeContractsPage(company: company),
                                  ),
                                ),
                              ),
                            ),
                          if (summary.canReadBranches)
                            SizedBox(
                              width: metricWidth,
                              child: _QuickAccessCard(
                                title: _text(
                                  context,
                                  'الفروع',
                                  'Branches',
                                  'Succursales',
                                ),
                                detail: _text(
                                  context,
                                  'مواقع الشركة وفروعها.',
                                  'Company locations and branches.',
                                  'Sites et succursales de l’entreprise.',
                                ),
                                icon: Icons.store_mall_directory_outlined,
                                onTap: () => Navigator.of(context).push(
                                  MaterialPageRoute<void>(
                                    builder: (_) => BranchDirectory(company),
                                  ),
                                ),
                              ),
                            ),
                          SizedBox(
                            width: metricWidth,
                            child: _QuickAccessCard(
                              title: _text(
                                context,
                                'أسطول المركبات',
                                'Fleet',
                                'Parc automobile',
                              ),
                              detail: _text(
                                context,
                                'سجل المركبات والتعيينات والصيانة.',
                                'Vehicles, assignments, and service history.',
                                'Véhicules, affectations et historique d’entretien.',
                              ),
                              icon: Icons.directions_car_outlined,
                              onTap: () => Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) =>
                                      FleetManagementPage(company: company),
                                ),
                              ),
                            ),
                          ),
                          if (summary.canReadOrganization)
                            SizedBox(
                              width: metricWidth,
                              child: _QuickAccessCard(
                                title: _text(
                                  context,
                                  'الهيكل التنظيمي',
                                  'Organization',
                                  'Organisation',
                                ),
                                detail: _text(
                                  context,
                                  'الأقسام والفرق ومراكز التكلفة.',
                                  'Departments, teams, and cost centers.',
                                  'Services, équipes et centres de coûts.',
                                ),
                                icon: Icons.account_tree_outlined,
                                onTap: () => Navigator.of(context).push(
                                  MaterialPageRoute<void>(
                                    builder: (_) =>
                                        OrganizationDirectory(company: company),
                                  ),
                                ),
                              ),
                            ),
                          if (!summary.canReadOrganization)
                            Consumer(
                              builder: (context, ref, _) => _organizationEntry(
                                context,
                                company,
                                ref.watch(
                                  _organizationDirectoryAccessProvider(company),
                                ),
                                metricWidth: metricWidth,
                              ),
                            ),
                          SizedBox(
                            width: metricWidth,
                            child: _QuickAccessCard(
                              key: const ValueKey('dashboard-f42-my-expense-claims'),
                              title: _text(
                                context,
                                'مطالباتي للمصاريف',
                                'My expense claims',
                                'Mes notes de frais',
                              ),
                              detail: _text(
                                context,
                                'عرض المطالبات الشخصية وتعديل المسودات ومتابعة قراراتها.',
                                'View your claims, revise drafts, and follow their decisions.',
                                'Consultez vos demandes, modifiez les brouillons et suivez les décisions.',
                              ),
                              icon: Icons.receipt_long_outlined,
                              onTap: () => Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) => MyExpenseClaimsPage(company: company),
                                ),
                              ),
                            ),
                          ),
                          SizedBox(
                            width: metricWidth,
                            child: _QuickAccessCard(
                              key: const ValueKey('dashboard-f25-my-shift-requests'),
                              title: _text(
                                context,
                                'طلباتي للمناوبات',
                                'My shift requests',
                                'Mes demandes de service',
                              ),
                              detail: _text(
                                context,
                                'إرسال طلب تغيير ذاتي أو تبديل مناوبة والرد على الدعوات الموجهة إليك.',
                                'Request a self shift change or swap and respond to invitations addressed to you.',
                                'Demandez un changement personnel ou un échange de service et répondez aux invitations qui vous sont adressées.',
                              ),
                              icon: Icons.swap_horiz,
                              onTap: () => Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) => EmployeeShiftRequestsPage(
                                    company: company,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          SizedBox(
                            width: metricWidth,
                            child: _QuickAccessCard(
                              key: const ValueKey('dashboard-f25-shift-approvals'),
                              title: _text(
                                context,
                                'سياسات وموافقات المناوبات',
                                'Shift approval policies and queue',
                                'Politiques et révisions des services',
                              ),
                              detail: _text(
                                context,
                                'إدارة سلاسل المراجعين ومراجعة الخطوة المخصصة لك حسب النطاق.',
                                'Configure ordered reviewers and handle the next request step in your scope.',
                                'Configurez les réviseurs ordonnés et traitez la prochaine étape de votre périmètre.',
                              ),
                              icon: Icons.rule_folder_outlined,
                              onTap: () => Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) => ShiftApprovalPage(
                                    company: company,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          SizedBox(
                            width: metricWidth,
                            child: _QuickAccessCard(
                              title: _text(
                                context,
                                'أدوار الشركة',
                                'Company access',
                                'Accès à l’entreprise',
                              ),
                              detail: _text(
                                context,
                                'عرض عضويات الشركة والأدوار الثابتة.',
                                'View company memberships and fixed roles.',
                                'Consulter les adhésions et les rôles fixes.',
                              ),
                              icon: Icons.admin_panel_settings_outlined,
                              onTap: () => Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) =>
                                      CompanyAccessPage(company: company),
                                ),
                              ),
                            ),
                          ),
                          if (company.canManage)
                            SizedBox(
                              width: metricWidth,
                              child: _QuickAccessCard(
                                key: const ValueKey('dashboard-employee-identity-bindings'),
                                title: _text(
                                  context,
                                  'روابط حسابات الموظفين',
                                  'Employee identity bindings',
                                  'Liens d’identité des employés',
                                ),
                                detail: _text(
                                  context,
                                  'إدارة الربط المدقق بين حساب عضو الشركة وهوية موظف فعّال.',
                                  'Manage audited links between company member accounts and active employee identities.',
                                  'Gérez les liens audités entre les comptes membres de l’entreprise et les identités d’employés actives.',
                                ),
                                icon: Icons.link_outlined,
                                onTap: () => Navigator.of(context).push(
                                  MaterialPageRoute<void>(
                                    builder: (_) => EmployeeIdentityBindingsPage(
                                      company: company,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          RecruitmentRequestAccessGate(
                            company: company,
                            child: SizedBox(
                              width: metricWidth,
                              child: _QuickAccessCard(
                                key: const ValueKey('dashboard-recruitment-requests-entry'),
                                title: _text(context, 'طلبات التوظيف', 'Recruitment requests', 'Demandes de recrutement'),
                                detail: _text(context, 'إنشاء الطلبات ومراجعة سجل الموافقات حسب الصلاحيات.', 'Create requests and review approval history within your access.', 'Créez des demandes et consultez l’historique des approbations selon vos accès.'),
                                icon: Icons.work_outline,
                                onTap: () => Navigator.of(context).push(
                                  MaterialPageRoute<void>(
                                    builder: (_) => RecruitmentRequestsPage(company: company),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          SizedBox(
                            width: metricWidth,
                            child: _QuickAccessCard(
                              key: const ValueKey('dashboard-recruitment-interviews-entry'),
                              title: _text(context, 'المقابلات والتقييم', 'Interviews and evaluations', 'Entretiens et évaluations'),
                              detail: _text(context, 'إدارة المقابلات والتقييم ضمن الصلاحيات المعتمدة.', 'Manage interviews and evaluations within approved access.', 'Gérez les entretiens et évaluations selon les accès approuvés.'),
                              icon: Icons.event_note_outlined,
                              onTap: () => Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) => RecruitmentInterviewsPage(company: company),
                                ),
                              ),
                            ),
                          ),
                          SizedBox(
                            width: metricWidth,
                            child: _QuickAccessCard(
                              key: const ValueKey('dashboard-travel-review-entry'),
                              title: _text(
                                context,
                                'مراجعة طلبات السفر',
                                'Travel review queue',
                                'File de révision des voyages',
                              ),
                              detail: _text(
                                context,
                                'اختر نطاق الشركة أو فرعاً لمراجعة الخطوات المسندة إليك.',
                                'Choose company or branch scope to review steps assigned to you.',
                                'Choisissez le périmètre entreprise ou une succursale pour examiner les étapes qui vous sont attribuées.',
                              ),
                              icon: Icons.flight_outlined,
                              onTap: () => Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) => TravelReviewQueuePage(
                                    company: company,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 20),
                      Text(
                        _text(
                          context,
                          'تعرض المؤشرات بيانات الشركة الفعلية المتاحة لصلاحياتك.',
                          'Metrics use real company data allowed by your permissions.',
                          'Les indicateurs utilisent les données autorisées de l’entreprise.',
                        ),
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _attendanceQuickAccessCard(BuildContext context) => _QuickAccessCard(
    key: const ValueKey('dashboard-attendance-entry'),
    title: _text(
      context,
      'الحضور والانصراف',
      'Attendance',
      'Présences',
    ),
    detail: _text(
      context,
      'مراجعة الحركات واستيراد سجلات الحضور.',
      'Review movements and import attendance logs.',
      'Consulter les mouvements et importer les pointages.',
    ),
    icon: Icons.punch_clock_outlined,
    onTap: () => Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AttendancePage(company: company),
      ),
    ),
  );

  Widget _reportCenterQuickAccessCard(BuildContext context) => _QuickAccessCard(
    key: const ValueKey('dashboard-report-center-entry'),
    title: _text(
      context,
      'مركز التقارير',
      'Report center',
      'Centre de rapports',
    ),
    detail: _text(
      context,
      'افتح التقارير الحالية ضمن نطاق صلاحياتك.',
      'Open existing reports within your authorized scope.',
      'Ouvrez les rapports existants dans votre périmètre autorisé.',
    ),
    icon: Icons.assessment_outlined,
    onTap: () => Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ReportCenterPage(company: company),
      ),
    ),
  );

  List<_Metric> _metrics(BuildContext context, CompanyDashboard summary) {
    final metrics = <_Metric>[];
    final counts = summary.employees;
    if (counts != null) {
      final active = counts['active'] ?? 0;
      final suspended = counts['suspended'] ?? 0;
      final terminated = counts['terminated'] ?? 0;
      metrics.addAll([
        _Metric(
          _text(
            context,
            'إجمالي الموظفين',
            'Total employees',
            'Total du personnel',
          ),
          '${active + suspended + terminated}',
          _text(
            context,
            'ضمن الملفات غير المؤرشفة',
            'Unarchived records',
            'Dossiers non archivés',
          ),
          Icons.groups_2_outlined,
        ),
        _Metric(
          _text(context, 'على رأس العمل', 'Active', 'En poste'),
          '$active',
          _text(
            context,
            'موظفون فعالون',
            'Active employees',
            'Personnel actif',
          ),
          Icons.work_outline,
        ),
        _Metric(
          _text(context, 'موقوفون', 'Suspended', 'Suspendus'),
          '$suspended',
          _text(
            context,
            'حالة الموظف موقوف',
            'Suspended status',
            'Statut suspendu',
          ),
          Icons.pause_circle_outline,
        ),
        _Metric(
          _text(context, 'منتهية خدمتهم', 'Terminated', 'Sortis'),
          '$terminated',
          _text(
            context,
            'ملفات غير مؤرشفة',
            'Unarchived files',
            'Dossiers non archivés',
          ),
          Icons.person_off_outlined,
        ),
        _Metric(
          _text(
            context,
            'موظفون جدد هذا الشهر',
            'Hired this month',
            'Embauchés ce mois',
          ),
          '${counts['hired_this_month'] ?? 0}',
          _text(
            context,
            'بحسب تاريخ التوظيف',
            'By hire date',
            'Selon la date d’embauche',
          ),
          Icons.person_add_alt_1_outlined,
        ),
      ]);
    }
    if (summary.branches case final int branches) {
      metrics.add(
        _Metric(
          _text(context, 'الفروع', 'Branches', 'Succursales'),
          '$branches',
          _text(
            context,
            'الفروع النشطة',
            'Active branches',
            'Succursales actives',
          ),
          Icons.store_outlined,
        ),
      );
    }
    if (summary.organizationUnits case final units?) {
      final total = units.values.fold<int>(0, (sum, value) => sum + value);
      metrics.add(
        _Metric(
          _text(
            context,
            'الوحدات التنظيمية',
            'Organization units',
            'Unités organisationnelles',
          ),
          '$total',
          _text(
            context,
            'أقسام وفرق ومراكز تكلفة',
            'Departments, teams, cost centers',
            'Services, équipes, centres de coûts',
          ),
          Icons.account_tree_outlined,
        ),
      );
    }
    return metrics;
  }
}

Widget _organizationEntry(
  BuildContext context,
  Company company,
  AsyncValue<bool> access, {
  required double metricWidth,
}) => access.maybeWhen(
  data: (allowed) => allowed
      ? SizedBox(
          width: metricWidth,
          child: _QuickAccessCard(
            title: _text(
              context,
              'الهيكل التنظيمي',
              'Organization',
              'Organisation',
            ),
            detail: _text(
              context,
              'الأقسام والفرق ومراكز التكلفة.',
              'Departments, teams, and cost centers.',
              'Services, équipes et centres de coûts.',
            ),
            icon: Icons.account_tree_outlined,
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => OrganizationDirectory(company: company),
              ),
            ),
          ),
        )
      : const SizedBox.shrink(),
  orElse: () => const SizedBox.shrink(),
);

Widget _staffingPlanEntry(
  BuildContext context,
  WidgetRef ref,
  Company company,
  AsyncValue<bool> access, {
  required double metricWidth,
}) => access.maybeWhen(
  data: (allowed) => allowed
      ? SizedBox(
          width: metricWidth,
          child: _QuickAccessCard(
            key: const ValueKey('dashboard-staffing-plan-entry'),
            title: _text(
              context,
              'خطة القوى العاملة',
              'Staffing plan',
              'Plan de recrutement',
            ),
            detail: _text(
              context,
              'تخطيط العدد والمبالغ حسب الفترة والقسم ضمن صلاحياتك.',
              'Plan headcount and budget inputs by period and department within your access.',
              'Planifiez les effectifs et les montants par période et département selon vos accès.',
            ),
            icon: Icons.groups_2_outlined,
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => StaffingPlanPage(
                  company: company,
                  client: HostStaffingPlanClient(ref.read(hostProvider)),
                ),
              ),
            ),
          ),
        )
      : const SizedBox.shrink(),
  orElse: () => const SizedBox.shrink(),
);

Widget _trainingCatalogEntry(
  BuildContext context,
  Company company,
  AsyncValue<bool> access, {
  required double metricWidth,
}) => access.maybeWhen(
  data: (allowed) => allowed
      ? SizedBox(
          width: metricWidth,
          child: _QuickAccessCard(
            key: const ValueKey('dashboard-training-catalog-entry'),
            title: _text(
              context,
              'كتالوج التدريب',
              'Training catalog',
              'Catalogue de formation',
            ),
            detail: _text(
              context,
              'إدارة مزوّدي التدريب والدورات حسب الصلاحيات.',
              'Manage training providers and courses within your access.',
              'Gérez les prestataires et les cours selon vos accès.',
            ),
            icon: Icons.school_outlined,
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => TrainingCatalogPage(company: company),
              ),
            ),
          ),
        )
      : const SizedBox.shrink(),
  orElse: () => const SizedBox.shrink(),
);

Widget _trainingSessionsEntry(
  BuildContext context,
  Company company,
  AsyncValue<bool> access, {
  required double metricWidth,
}) => access.maybeWhen(
  data: (allowed) => allowed
      ? SizedBox(
          width: metricWidth,
          child: _QuickAccessCard(
            key: const ValueKey('dashboard-training-sessions-entry'),
            title: _text(
              context,
              'جدول جلسات التدريب',
              'Training sessions',
              'Sessions de formation',
            ),
            detail: _text(
              context,
              'عرض مواعيد جلسات التدريب وإدارتها حسب الصلاحيات.',
              'View and manage scheduled training sessions within your access.',
              'Consultez et gérez les sessions selon vos accès.',
            ),
            icon: Icons.event_note_outlined,
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => TrainingSessionsPage(company: company),
              ),
            ),
          ),
        )
      : const SizedBox.shrink(),
  orElse: () => const SizedBox.shrink(),
);

class _Metric {
  const _Metric(this.title, this.value, this.detail, this.icon);
  final String title, value, detail;
  final IconData icon;
}

class _MetricCard extends StatelessWidget {
  const _MetricCard({required this.metric});
  final _Metric metric;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(metric.icon, color: Theme.of(context).colorScheme.primary),
          const SizedBox(height: 12),
          Text(metric.title, style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 4),
          Text(
            metric.value,
            style: Theme.of(
              context,
            ).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700),
          ),
          Text(
            metric.detail,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    ),
  );
}

class _QuickAccessCard extends StatelessWidget {
  const _QuickAccessCard({
    super.key,
    required this.title,
    required this.detail,
    required this.icon,
    required this.onTap,
  });

  final String title, detail;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Card(
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Row(
          children: [
            Icon(icon, color: Theme.of(context).colorScheme.primary),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 4),
                  Text(detail, style: Theme.of(context).textTheme.bodySmall),
                ],
              ),
            ),
            const Icon(Icons.chevron_right),
          ],
        ),
      ),
    ),
  );
}
