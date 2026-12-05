import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/providers.dart';
import '../data/host_client.dart';
import 'attendance_page.dart';
import 'payroll_periods_page.dart';

String _reportCenterText(BuildContext context, String ar, String en, String fr) =>
    switch (Localizations.localeOf(context).languageCode) {
      'ar' => ar,
      'fr' => fr,
      _ => en,
    };

final _reportCenterBranchAttendanceProvider = FutureProvider.autoDispose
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

final _reportCenterCatalogProvider = FutureProvider.autoDispose
    .family<ReportsCatalogResult, String>((ref, companyId) async {
      final token = ref.watch(sessionProvider);
      if (token == null) throw const HostError(ApiFailure.unauthorized);
      return ref.watch(hostProvider).reportsCatalog(token, companyId);
    });

/// A catalog for already implemented, permission-scoped report surfaces.
/// Each destination keeps ownership of its existing filters and server checks.
class ReportCenterPage extends ConsumerWidget {
  const ReportCenterPage({super.key, required this.company});

  final Company company;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final branchAttendance = ref.watch(
      _reportCenterBranchAttendanceProvider(company.id),
    );
    final catalog = ref.watch(_reportCenterCatalogProvider(company.id));
    final canReadCompanyAttendance = catalog.maybeWhen(
      data: (reports) => reports.canReadAttendance,
      orElse: () => false,
    );
    final canReadCompanyPayroll = catalog.maybeWhen(
      data: (reports) => reports.canReadPayroll,
      orElse: () => false,
    );
    final canReadBranchAttendance = branchAttendance.maybeWhen(
      data: (allowed) => allowed,
      orElse: () => false,
    );
    // Company capabilities come from the report catalog endpoint. Branch-only
    // attendance remains available through the branch-scoped capability list.
    final showAttendance = canReadCompanyAttendance || canReadBranchAttendance;
    final showPayroll = canReadCompanyPayroll;
    final waitingForScope = catalog.isLoading || branchAttendance.isLoading;
    final scopeLoadFailed = catalog.hasError &&
        !catalog.hasValue &&
        branchAttendance.hasError &&
        !branchAttendance.hasValue;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          _reportCenterText(context, 'مركز التقارير', 'Report center', 'Centre de rapports'),
        ),
        actions: [
          IconButton(
            key: const ValueKey('report-center-refresh'),
            tooltip: _reportCenterText(context, 'تحديث', 'Refresh', 'Actualiser'),
            onPressed: () {
              ref.invalidate(_reportCenterCatalogProvider(company.id));
              ref.invalidate(_reportCenterBranchAttendanceProvider(company.id));
            },
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: waitingForScope
          ? const Center(child: CircularProgressIndicator())
          : scopeLoadFailed
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  _reportCenterText(
                    context,
                    'تعذر تحميل صلاحيات التقارير. حدّث الصفحة لإعادة المحاولة.',
                    'Could not load report access. Refresh to retry.',
                    'Impossible de charger les accès aux rapports. Actualisez pour réessayer.',
                  ),
                  textAlign: TextAlign.center,
                ),
              ),
            )
          : !showAttendance && !showPayroll
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  _reportCenterText(
                    context,
                    'لا توجد تقارير متاحة ضمن صلاحيات حسابك.',
                    'No reports are available for your access.',
                    'Aucun rapport n’est disponible selon vos accès.',
                  ),
                  textAlign: TextAlign.center,
                ),
              ),
            )
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text(
                  _reportCenterText(
                    context,
                    'التقارير المتاحة',
                    'Available reports',
                    'Rapports disponibles',
                  ),
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 8),
                if (showAttendance)
                  Card(
                    child: ListTile(
                      key: const ValueKey('report-center-attendance'),
                      leading: const Icon(Icons.punch_clock_outlined),
                      title: Text(
                        _reportCenterText(
                          context,
                          'تقرير الحضور والانصراف',
                          'Attendance report',
                          'Rapport de présence',
                        ),
                      ),
                      subtitle: Text(
                        _reportCenterText(
                          context,
                          'استخدم الفلاتر والنطاق المعتمدين في تقرير الحضور.',
                          'Uses the existing attendance date, branch, and row-scope controls.',
                          'Utilise les filtres de dates, succursale et portée existants.',
                        ),
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => AttendancePage(company: company),
                        ),
                      ),
                    ),
                  ),
                if (showPayroll)
                  Card(
                    child: ListTile(
                      key: const ValueKey('report-center-payroll'),
                      leading: const Icon(Icons.payments_outlined),
                      title: Text(
                        _reportCenterText(
                          context,
                          'تقارير الرواتب والسجل المحاسبي',
                          'Payroll reports and accounting register',
                          'Rapports de paie et registre comptable',
                        ),
                      ),
                      subtitle: Text(
                        _reportCenterText(
                          context,
                          'يعرض السجلات والتصديرات المتاحة من تشغيلات الرواتب المعتمدة.',
                          'Opens existing payroll runs and their approved-run registers and exports.',
                          'Ouvre les traitements existants et leurs registres et exports autorisés.',
                        ),
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => PayrollPeriodsPage(company: company),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
    );
  }
}
