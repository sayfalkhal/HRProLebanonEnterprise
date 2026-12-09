import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/providers.dart';
import '../data/branch_record.dart';
import '../data/employee_printouts.dart';
import '../data/host_client.dart';
import '../l10n/generated/app_localizations.dart';
import 'branch_directory.dart';
import 'employee_compensation.dart';
import 'employee_loans.dart';
import 'employee_assets.dart';
import 'employee_benefits.dart';
import 'employee_performance.dart';
import 'employee_training.dart';
import 'employee_disciplinary.dart';
import 'employee_profile_photo.dart';
import 'employee_import_dialog.dart';
import 'employee_bulk_edit.dart';
import 'employee_salary_increase.dart';
import 'employee_promotion.dart';
import 'employee_work_schedule.dart';
import 'employee_schedule_swap_dialog.dart';
import 'work_schedule_calendar.dart';
import 'employee_profile_dialog.dart';

String _t(BuildContext context, String ar, String en, String fr) =>
    switch (Localizations.localeOf(context).languageCode) {
      'ar' => ar,
      'fr' => fr,
      _ => en,
    };

String _employmentClassificationLabel(BuildContext context, String value) =>
    switch (value) {
      'full_time' => _t(context, 'دوام كامل', 'Full-time', 'Temps plein'),
      'part_time' => _t(context, 'دوام جزئي', 'Part-time', 'Temps partiel'),
      'fixed_term' =>
        _t(context, 'محدّد المدة', 'Fixed-term', 'À durée déterminée'),
      'temporary' => _t(context, 'مؤقت', 'Temporary', 'Temporaire'),
      'contractor' => _t(context, 'متعاقد', 'Contractor', 'Contractuel'),
      _ => value,
    };

class EmployeeDirectoryPage extends ConsumerStatefulWidget {
  const EmployeeDirectoryPage({required this.company, super.key});
  final Company company;

  @override
  ConsumerState<EmployeeDirectoryPage> createState() =>
      _EmployeeDirectoryPageState();
}

class _EmployeeDirectoryPageState extends ConsumerState<EmployeeDirectoryPage> {
  var _query = '';
  var _busy = false;
  final Set<String> _selectedEmployeeIds = {};
  var _correctionLoading = false;
  var _correctionLoaded = false;
  var _correctionInitialRequested = false;
  List<EmployeeOrganizationLinkCorrectionCandidate> _correctionCandidates = [];
  String? _correctionNextCursor;
  Object? _correctionError;

  Future<void> _loadOrganizationLinkCorrections({String? cursor}) async {
    final token = ref.read(sessionProvider);
    if (token == null) return;
    setState(() {
      _correctionLoading = true;
      _correctionError = null;
      if (cursor == null) {
        _correctionCandidates = [];
        _correctionNextCursor = null;
      }
    });
    try {
      final page = await ref
          .read(hostProvider)
          .employeeOrganizationLinkCorrections(
            token,
            widget.company.id,
            cursor: cursor,
          );
      if (!mounted) return;
      setState(() {
        _correctionCandidates = [..._correctionCandidates, ...page.items];
        _correctionNextCursor = page.nextCursor;
        _correctionLoaded = true;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _correctionError = error);
    } finally {
      if (mounted) setState(() => _correctionLoading = false);
    }
  }

  String _correctionBranchLabel(
    EmployeeDirectoryResult directory,
    String? branchId,
    String locale,
  ) {
    if (branchId == null) {
      return _t(
        context,
        'على مستوى الشركة · بلا فرع',
        'Company-level · no branch',
        'Niveau société · sans succursale',
      );
    }
    final branch = directory.branches
        .where((branch) => branch.id == branchId)
        .firstOrNull;
    return branch == null
        ? branchId
        : '${branch.names[locale] ?? branch.names['en'] ?? branch.code} · ${branch.code}';
  }

  Future<void> _correctOrganizationLink(
    EmployeeOrganizationLinkCorrectionCandidate candidate,
    EmployeeDirectoryResult directory,
  ) async {
    if (_busy || !directory.canCorrectOrganizationLink) return;
    final locale = Localizations.localeOf(context).languageCode;
    final branchName = _correctionBranchLabel(
      directory,
      candidate.branchId,
      locale,
    );
    final reason = await showDialog<String>(
      context: context,
      builder: (_) => _OrganizationLinkCorrectionDialog(
        candidate: candidate,
        branchName: branchName,
        locale: locale,
      ),
    );
    if (reason == null || !mounted) return;
    final token = ref.read(sessionProvider);
    if (token == null) return;
    setState(() => _busy = true);
    try {
      await ref
          .read(hostProvider)
          .correctEmployeeOrganizationLink(
            token,
            widget.company.id,
            candidate,
            newOperationId(),
            reason.trim(),
          );
      if (!mounted) return;
      ref.invalidate(employeesProvider(widget.company.id));
      await _loadOrganizationLinkCorrections();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _t(
              context,
              'تم تصحيح رابط الوحدة التنظيمية وتحديث القائمة.',
              'The organization unit link was corrected and the list refreshed.',
              'Le lien avec l’unité organisationnelle a été corrigé et la liste actualisée.',
            ),
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      final message = error is HostError &&
              error.reason == ApiFailure.forbidden
          ? AppLocalizations.of(context)!.accessDenied
          : error is HostError && error.reason == ApiFailure.conflict
          ? _t(
              context,
              'تغيّرت بيانات الموظف أو لم يعد مؤهلاً. حدّث القائمة وحاول مجدداً.',
              'The employee changed or is no longer eligible. Refresh the list and try again.',
              'Le dossier a changé ou n’est plus admissible. Actualisez la liste puis réessayez.',
            )
          : AppLocalizations.of(context)!.serverUnavailable;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
      await _loadOrganizationLinkCorrections();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _create() async {
    final directory = ref.read(employeesProvider(widget.company.id)).value;
    if (directory == null) return;
    final canCreateWithoutBranch =
        directory.canManage && directory.canReadSensitive;
    final createBranches = directory.branches.where((branch) {
      return !branch.archived &&
          (directory.branchCapabilities[branch.id]?.canCreateEmployee ??
              false);
    }).toList();
    if (!canCreateWithoutBranch && createBranches.isEmpty) return;
    final token = ref.read(sessionProvider);
    if (token == null) return;
    late final JobTitleDirectoryResult titles;
    late final GradeDirectoryResult grades;
    late final EmploymentTypeDirectoryResult employmentTypes;
    try {
      titles = await ref.read(hostProvider).jobTitles(token, widget.company.id);
    } catch (error) {
      if (mounted) _showJobTitleError(error);
      titles = (items: const [], canManage: false);
    }
    try {
      grades = await ref.read(hostProvider).grades(token, widget.company.id);
    } catch (error) {
      if (mounted) _showGradeError(error);
      grades = (items: const [], canManage: false);
    }
    try {
      employmentTypes = await ref
          .read(hostProvider)
          .employmentTypes(token, widget.company.id);
    } catch (error) {
      if (mounted) _showEmploymentTypeError(error);
      employmentTypes = (items: const [], canManage: false);
    }
    if (!mounted) return;
    final fields = await showDialog<Map<String, Object?>>(
      context: context,
      builder: (_) => _EmployeeForm(
        branches: createBranches,
        allowNoBranch: canCreateWithoutBranch,
        organizationUnits: directory.organizationUnits
            .where(
              (unit) =>
                  !unit.archived &&
                  (canCreateWithoutBranch || unit.branchId != null),
            )
            .toList(),
        jobTitles: titles.items,
        canManageJobTitles: titles.canManage,
        grades: grades.items,
        canManageGrades: grades.canManage,
        employmentTypes: employmentTypes.items,
        canManageEmploymentTypes: employmentTypes.canManage,
      ),
    );
    if (fields == null || !mounted) return;
    final titleId = fields.remove('_job_title_id') as String?;
    final titleEffectiveFrom =
        fields.remove('_job_title_effective_from') as String?;
    final gradeId = fields.remove('_grade_id') as String?;
    final gradeEffectiveFrom =
        fields.remove('_grade_effective_from') as String?;
    final employmentTypeId = fields.remove('_employment_type_id') as String?;
    final employmentTypeEffectiveFrom =
        fields.remove('_employment_type_effective_from') as String?;
    setState(() => _busy = true);
    try {
      await ref.read(hostProvider).createEmployee(
            token,
            widget.company.id,
            newOperationId(),
            fields,
            jobTitleId: titleId,
            jobTitleEffectiveFrom: titleEffectiveFrom,
            gradeId: gradeId,
            gradeEffectiveFrom: gradeEffectiveFrom,
            employmentTypeId: employmentTypeId,
            employmentTypeEffectiveFrom: employmentTypeEffectiveFrom,
          );
      ref.invalidate(employeesProvider(widget.company.id));
    } catch (error) {
      if (mounted) {
        final s = AppLocalizations.of(context)!;
        final message =
            error is HostError && error.reason == ApiFailure.conflict
            ? _t(
                context,
                'الرقم الوظيفي أو البريد مستخدم، أو تغيّرت البيانات.',
                'The number or email is already used, or the record changed.',
                'Le matricule ou l’e-mail existe déjà, ou le dossier a changé.',
              )
            : error is HostError && error.reason == ApiFailure.forbidden
            ? s.accessDenied
            : s.serverUnavailable;
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(message)));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _editEmployee(EmployeeRecord employee) async {
    final directory = ref.read(employeesProvider(widget.company.id)).value;
    if (directory == null) return;
    if (!employee.canManage || !employee.canReadSensitive) return;
    final canEditWithoutBranch =
        directory.canManage && directory.canReadSensitive;
    final token = ref.read(sessionProvider);
    if (token == null) return;
    late final JobTitleDirectoryResult titles;
    late final GradeDirectoryResult grades;
    late final EmploymentTypeDirectoryResult employmentTypes;
    var assignments = <JobTitleAssignment>[];
    var gradeAssignments = <GradeAssignment>[];
    var employmentTypeAssignments = <EmploymentTypeAssignment>[];
    try {
      titles = await ref.read(hostProvider).jobTitles(token, widget.company.id);
    } catch (error) {
      if (mounted) _showJobTitleError(error);
      titles = (items: const [], canManage: false);
    }
    try {
      grades = await ref.read(hostProvider).grades(token, widget.company.id);
    } catch (error) {
      if (mounted) _showGradeError(error);
      grades = (items: const [], canManage: false);
    }
    try {
      employmentTypes = await ref
          .read(hostProvider)
          .employmentTypes(token, widget.company.id);
    } catch (error) {
      if (mounted) _showEmploymentTypeError(error);
      employmentTypes = (items: const [], canManage: false);
    }
    try {
      assignments = await ref
          .read(hostProvider)
          .employeeJobTitleAssignments(token, widget.company.id, employee);
    } catch (error) {
      if (mounted) _showJobTitleError(error);
    }
    try {
      gradeAssignments = await ref
          .read(hostProvider)
          .employeeGrades(token, widget.company.id, employee);
    } catch (error) {
      if (mounted) _showGradeError(error);
    }
    try {
      employmentTypeAssignments = await ref
          .read(hostProvider)
          .employeeEmploymentTypes(token, widget.company.id, employee);
    } catch (error) {
      if (mounted) _showEmploymentTypeError(error);
    }
    if (!mounted) return;
    final fields = await showDialog<Map<String, Object?>>(
      context: context,
      builder: (_) => _EmployeeForm(
        employee: employee,
        branches: directory.branches.where((branch) {
          final capabilities = directory.branchCapabilities[branch.id];
          return !branch.archived &&
              capabilities?.canManageEmployees == true &&
              capabilities?.canReadSensitive == true;
        }).toList(),
        allowNoBranch: canEditWithoutBranch,
        organizationUnits: directory.organizationUnits
            .where(
              (unit) =>
                  !unit.archived &&
                  (canEditWithoutBranch ||
                      unit.branchId != null ||
                      unit.id == employee.organizationUnitId),
            )
            .toList(),
        jobTitles: titles.items,
        canManageJobTitles: titles.canManage,
        jobTitleAssignments: assignments,
        grades: grades.items,
        canManageGrades: grades.canManage,
        gradeAssignments: gradeAssignments,
        employmentTypes: employmentTypes.items,
        canManageEmploymentTypes: employmentTypes.canManage,
        employmentTypeAssignments: employmentTypeAssignments,
      ),
    );
    if (fields == null || !mounted) return;
    final titleId = fields.remove('_job_title_id') as String?;
    final titleEffectiveFrom =
        fields.remove('_job_title_effective_from') as String?;
    final gradeId = fields.remove('_grade_id') as String?;
    final gradeEffectiveFrom =
        fields.remove('_grade_effective_from') as String?;
    final employmentTypeId = fields.remove('_employment_type_id') as String?;
    final employmentTypeEffectiveFrom =
        fields.remove('_employment_type_effective_from') as String?;
    setState(() => _busy = true);
    try {
      await ref.read(hostProvider).updateEmployee(
            token,
            widget.company.id,
            employee,
            newOperationId(),
            fields,
            sourceBranchId: employee.branchId,
            jobTitleId: titleId,
            jobTitleEffectiveFrom: titleEffectiveFrom,
            gradeId: gradeId,
            gradeEffectiveFrom: gradeEffectiveFrom,
            employmentTypeId: employmentTypeId,
            employmentTypeEffectiveFrom: employmentTypeEffectiveFrom,
          );
      ref.invalidate(employeesProvider(widget.company.id));
    } catch (error) {
      if (mounted) {
        if (error is HostError &&
            (error.reason == ApiFailure.conflict ||
                error.reason == ApiFailure.forbidden)) {
          ref.invalidate(employeesProvider(widget.company.id));
        }
        final s = AppLocalizations.of(context)!;
        final message =
            error is HostError && error.reason == ApiFailure.conflict
            ? _t(
                context,
                'تغيّرت بيانات الموظف أو الرقم الوظيفي مستخدم.',
                'The employee changed or the number or email is already in use.',
                'Le dossier a changé ou le matricule ou l’e-mail existe déjà.',
              )
            : error is HostError && error.reason == ApiFailure.forbidden
            ? s.accessDenied
            : s.serverUnavailable;
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(message)));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _showJobTitleError(Object error) {
    if (!mounted) return;
    final message = error is HostError && error.reason == ApiFailure.forbidden
        ? AppLocalizations.of(context)!.accessDenied
        : _t(
            context,
            'تعذّر تحميل دليل المسميات الوظيفية.',
            'Could not load the job title catalogue.',
            'Impossible de charger le catalogue des postes.',
          );
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  void _showGradeError(Object error) {
    if (!mounted) return;
    final message = error is HostError && error.reason == ApiFailure.forbidden
        ? AppLocalizations.of(context)!.accessDenied
        : _t(
            context,
            'تعذّر تحميل دليل الدرجات.',
            'Could not load the grade catalogue.',
            'Impossible de charger le catalogue des grades.',
          );
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  void _showEmploymentTypeError(Object error) {
    if (!mounted) return;
    final message = error is HostError && error.reason == ApiFailure.forbidden
        ? AppLocalizations.of(context)!.accessDenied
        : _t(
            context,
            'تعذّر تحميل دليل أنواع التوظيف.',
            'Could not load the employment type catalogue.',
            'Impossible de charger le catalogue des types d’emploi.',
          );
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _changeStatus(EmployeeRecord employee, String status) async {
    if (!employee.canManage) return;
    final token = ref.read(sessionProvider);
    if (token == null || _busy) return;
    String? rehireDate;
    if (employee.status == 'terminated' && status == 'active') {
      final picked = await showDatePicker(
        context: context,
        initialDate: DateTime.now(),
        firstDate: DateTime(1920),
        lastDate: DateTime.now(),
      );
      if (picked == null || !mounted) return;
      rehireDate =
          '${picked.year.toString().padLeft(4, '0')}-${picked.month.toString().padLeft(2, '0')}-${picked.day.toString().padLeft(2, '0')}';
    }
    setState(() => _busy = true);
    try {
      await ref
          .read(hostProvider)
          .setEmployeeStatus(
            token,
            widget.company.id,
            employee,
            newOperationId(),
            status,
            sourceBranchId: employee.branchId,
            rehireDate: rehireDate,
          );
      ref.invalidate(employeesProvider(widget.company.id));
    } catch (error) {
      if (mounted) {
        if (error is HostError &&
            (error.reason == ApiFailure.conflict ||
                error.reason == ApiFailure.forbidden)) {
          ref.invalidate(employeesProvider(widget.company.id));
        }
        final s = AppLocalizations.of(context)!;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              error is HostError && error.reason == ApiFailure.conflict
                  ? s.companyConflict
                  : error is HostError &&
                        error.reason == ApiFailure.forbidden
                  ? s.accessDenied
                  : s.serverUnavailable,
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _transferEmployee(
    EmployeeRecord employee,
    EmployeeDirectoryResult directory,
  ) async {
    if (!employee.canManage) return;
    final placement = await showDialog<Map<String, Object?>>(
      context: context,
      builder: (_) => _EmployeeTransferDialog(
        employee: employee,
        allowNoBranch: directory.canManage,
        branches: directory.branches.where((branch) {
          return !branch.archived &&
              directory.branchCapabilities[branch.id]?.canManageEmployees ==
                  true;
        }).toList(),
        organizationUnits: directory.organizationUnits
            .where(
              (unit) =>
                  !unit.archived &&
                  (directory.canManage ||
                      unit.branchId != null ||
                      unit.id == employee.organizationUnitId),
            )
            .toList(),
      ),
    );
    if (placement == null || !mounted) return;
    final token = ref.read(sessionProvider);
    if (token == null) return;
    setState(() => _busy = true);
    try {
      await ref
          .read(hostProvider)
          .transferEmployee(
            token,
            widget.company.id,
            employee,
            newOperationId(),
            branchId: placement['branch_id'] as String?,
            organizationUnitId: placement['organization_unit_id'] as String?,
          );
      ref.invalidate(employeesProvider(widget.company.id));
    } catch (error) {
      if (mounted &&
          error is HostError &&
          (error.reason == ApiFailure.conflict ||
              error.reason == ApiFailure.forbidden)) {
        ref.invalidate(employeesProvider(widget.company.id));
      }
      if (mounted) {
        final message =
            error is HostError && error.reason == ApiFailure.conflict
            ? _t(
                context,
                'تغيّرت بيانات الموظف أو موقعه قبل تنفيذ النقل.',
                'The employee or placement changed before the transfer.',
                'Le dossier ou l’affectation a changé avant le transfert.',
              )
            : error is HostError && error.reason == ApiFailure.forbidden
            ? AppLocalizations.of(context)!.accessDenied
            : AppLocalizations.of(context)!.serverUnavailable;
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(message)));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _archive(EmployeeRecord employee) async {
    if (!employee.canManage) return;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          _t(
            context,
            'أرشفة الموظف',
            'Archive employee',
            'Archiver le salarié',
          ),
        ),
        content: Text(
          _t(
            context,
            'سيبقى السجل الوظيفي محفوظاً في النظام.',
            'The employee history will remain in the system.',
            'L’historique du salarié restera dans le système.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(AppLocalizations.of(context)!.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(_t(context, 'أرشفة', 'Archive', 'Archiver')),
          ),
        ],
      ),
    );
    if (accepted != true || !mounted) return;
    final token = ref.read(sessionProvider);
    if (token == null) return;
    setState(() => _busy = true);
    try {
      await ref
          .read(hostProvider)
          .archiveEmployee(
            token,
            widget.company.id,
            employee,
            newOperationId(),
          );
      ref.invalidate(employeesProvider(widget.company.id));
    } catch (error) {
      if (mounted) {
        if (error is HostError &&
            (error.reason == ApiFailure.conflict ||
                error.reason == ApiFailure.forbidden)) {
          ref.invalidate(employeesProvider(widget.company.id));
        }
        final s = AppLocalizations.of(context)!;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              error is HostError && error.reason == ApiFailure.conflict
                  ? s.companyConflict
                  : error is HostError &&
                        error.reason == ApiFailure.forbidden
                  ? s.accessDenied
                  : s.serverUnavailable,
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _history(EmployeeRecord employee) async {
    if (!employee.canReadSensitive) return;
    final token = ref.read(sessionProvider);
    if (token == null) return;
    try {
      final rows = await ref
          .read(hostProvider)
          .employeeHistory(token, widget.company.id, employee);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(
            '${_t(context, 'السجل الوظيفي', 'Employee history', 'Historique du salarié')} · ${employee.employeeNo}',
          ),
          content: SizedBox(
            width: 520,
            child: rows.isEmpty
                ? Text(
                    _t(
                      context,
                      'لا توجد حركات مسجلة.',
                      'No history is available.',
                      'Aucun historique disponible.',
                    ),
                  )
                : ListView.builder(
                    shrinkWrap: true,
                    itemCount: rows.length,
                    itemBuilder: (context, index) {
                      final row = rows[index];
                      final fields =
                          (row['changed_fields'] as List? ?? const []).join(
                            ', ',
                          );
                      return ListTile(
                        dense: true,
                        title: Text('${row['action']} · v${row['version']}'),
                        subtitle: Text('$fields\n${row['occurred_at']}'),
                      );
                    },
                  ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(AppLocalizations.of(context)!.cancel),
            ),
          ],
        ),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              error is HostError && error.reason == ApiFailure.forbidden
                  ? AppLocalizations.of(context)!.accessDenied
                  : AppLocalizations.of(context)!.serverUnavailable,
            ),
          ),
        );
      }
    }
  }

  Future<void> _openEmployeeProfile(
    EmployeeRecord employee,
    EmployeeDirectoryResult directory,
  ) async {
    await showDialog<void>(
      context: context,
      builder: (_) => EmployeeProfileDialog(
        company: widget.company,
        employee: employee,
        branches: directory.branches,
        organizationUnits: directory.organizationUnits,
        canReadSensitive: employee.canReadSensitive,
      ),
    );
  }

  Future<void> _compensation(EmployeeRecord employee, bool canManage) async {
    final changed = await showDialog<bool>(
      context: context,
      builder: (_) => EmployeeCompensationDialog(
        company: widget.company,
        employee: employee,
        canManage: canManage,
      ),
    );
    if (mounted && changed == true) {
      ref.invalidate(employeesProvider(widget.company.id));
    }
  }

  Future<void> _promoteEmployee(EmployeeRecord employee, bool canManage) async {
    final changed = await showDialog<bool>(
      context: context,
      builder: (_) => EmployeePromotionDialog(
        company: widget.company,
        employee: employee,
        canManage: canManage,
      ),
    );
    if (mounted && changed == true) {
      ref.invalidate(employeesProvider(widget.company.id));
    }
  }

  Future<void> _changeWorkSchedule(
    EmployeeRecord employee,
    bool canManage, {
    bool oneDay = false,
  }) async {
    final changed = await showDialog<bool>(
      context: context,
      builder: (_) => EmployeeWorkScheduleDialog(
        company: widget.company,
        employee: employee,
        canManage: canManage,
        oneDay: oneDay,
      ),
    );
    if (mounted && changed == true) {
      ref.invalidate(employeesProvider(widget.company.id));
    }
  }

  Future<void> _printEmployee(
    EmployeeRecord employee, {
    required bool card,
    required bool canReadSensitive,
  }) async {
    if (!canReadSensitive) return;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          _t(
            context,
            card ? 'إنشاء بطاقة موظف للطباعة' : 'طباعة ملف الموظف',
            card ? 'Create printable employee card' : 'Print employee file',
            card ? 'Créer une carte salarié' : 'Imprimer le dossier salarié',
          ),
        ),
        content: Text(
          _t(
            context,
            card
                ? 'سيُنشأ ملف PDF يتضمن الاسم والصورة والرقم الوظيفي والمسمّى وتاريخ التوظيف.'
                : 'سيُنشأ ملف PDF يتضمن الملف الشخصي وسجلات الرواتب والعقود والإجازات والسلف والعهد والتقييمات والسجلات التأديبية. يتضمن سجل المستندات بياناتها الوصفية فقط دون محتوى الملفات. لا يتضمن الحساب المصرفي أو رمز الحضور. ملف PDF غير محمي بكلمة مرور؛ احفظه في مجلد آمن.',
            card
                ? 'A PDF will include the employee name, photo, number, title, and hire date.'
                : 'A PDF will include the employee profile and compensation, contracts, leave, loans, assets, performance, and disciplinary records. The document register includes metadata only, not file contents. Bank account details and attendance badge codes are excluded. The PDF is not password-protected; save it in a secure folder.',
            card
                ? 'Le PDF contient le nom, la photo, le matricule, le poste et la date d’embauche.'
                : 'Le PDF contient le profil ainsi que les rémunérations, contrats, congés, prêts, biens, évaluations et dossiers disciplinaires. Le registre des documents contient uniquement leurs métadonnées, sans leur contenu. Les coordonnées bancaires et codes de badge sont exclus. Le PDF n’est pas protégé par mot de passe ; enregistrez-le dans un dossier sécurisé.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(_t(context, 'إلغاء', 'Cancel', 'Annuler')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(_t(context, 'متابعة', 'Continue', 'Continuer')),
          ),
        ],
      ),
    );
    if (accepted != true || !mounted) return;
    final locale = Localizations.localeOf(context).languageCode;
    final token = ref.read(sessionProvider);
    if (token == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _t(
              context,
              'انتهت الجلسة. سجّل الدخول مجدداً.',
              'Your session ended. Sign in again.',
              'Votre session a expiré. Reconnectez-vous.',
            ),
          ),
        ),
      );
      return;
    }
    try {
      final host = ref.read(hostProvider);
      List<int>? photo;
      if (card) {
        try {
          final stored = await host.employeeProfilePhoto(
            token,
            widget.company.id,
            employee,
          );
          final encoded = stored?['content_base64'];
          if (encoded is String) photo = base64Decode(encoded);
        } catch (_) {
          // The card remains printable when no profile photo is available.
        }
      }
      final bundle = card
          ? null
          : await _employeePrintBundle(host, token, employee);
      final bytes = card
          ? await EmployeePrintouts.employeeCard(
              company: widget.company,
              employee: employee,
              locale: locale,
              photo: photo,
            )
          : await EmployeePrintouts.employeeFile(
              company: widget.company,
              employee: employee,
              locale: locale,
              bundle: bundle!,
            );
      final saved = await ref
          .read(employeePrintFilesProvider)
          .saveAndOpen(
            'employee-${card ? 'card' : 'file'}-${employee.employeeNo}',
            bytes,
          );
      if (mounted && saved) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _t(
                context,
                'فُتح ملف PDF. استخدم أمر الطباعة في عارض PDF.',
                'PDF opened. Use the Print command in your PDF viewer.',
                'PDF ouvert. Utilisez la commande Imprimer du lecteur PDF.',
              ),
            ),
          ),
        );
      }
    } on HostError catch (error) {
      if (!mounted) return;
      final message = switch (error.reason) {
        ApiFailure.unauthorized => _t(
          context,
          'انتهت الجلسة؛ لم يُنشأ الملف.',
          'The session ended; no file was created.',
          'La session a expiré ; aucun fichier n’a été créé.',
        ),
        ApiFailure.forbidden => _t(
          context,
          'لا تتوفر صلاحية قراءة كل سجلات الملف؛ لم يُنشأ PDF.',
          'You cannot read all employee records; no PDF was created.',
          'Vous ne pouvez pas lire tous les dossiers ; aucun PDF n’a été créé.',
        ),
        _ => _t(
          context,
          'تعذّر تحميل بعض السجلات؛ لم يُنشأ ملف ناقص.',
          'Some records could not be loaded; no partial file was created.',
          'Certains dossiers n’ont pas pu être chargés ; aucun fichier partiel n’a été créé.',
        ),
      };
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _t(
                context,
                'تعذّر إنشاء ملف PDF أو حفظه أو فتحه.',
                'Could not create, save, or open the PDF.',
                'Impossible de créer, d’enregistrer ou d’ouvrir le PDF.',
              ),
            ),
          ),
        );
      }
    }
  }

  Future<EmployeePrintBundle> _employeePrintBundle(
    HostClient host,
    String token,
    EmployeeRecord employee,
  ) async {
    final company = widget.company.id;
    final employment = await Future.wait([
      host.compensationHistory(token, company, employee),
      host.employeePromotions(token, company, employee),
      host.employeeWorkSchedules(token, company, employee),
      host.employeeContracts(token, company, employee),
    ]);
    final peopleRecords = await Future.wait([
      host.employeeDocuments(token, company, employee),
      host.employeeLeaves(token, company, employee),
      host.employeeLoans(token, company, employee),
      host.employeeAssets(token, company, employee),
    ]);
    final development = await Future.wait([
      host.employeePerformance(token, company, employee),
      host.employeeTraining(token, company, employee),
      host.employeeDisciplinaryRecords(token, company, employee),
      host.employeeHistory(token, company, employee),
    ]);
    return EmployeePrintBundle(
      compensation: employment[0],
      promotions: employment[1],
      workSchedules: employment[2],
      contracts: employment[3],
      documents: peopleRecords[0],
      leaves: peopleRecords[1],
      loans: peopleRecords[2],
      assets: peopleRecords[3],
      performance: development[0],
      training: development[1],
      disciplinary: development[2],
      history: development[3],
    );
  }

  Future<void> _loans(EmployeeRecord employee, bool canManage) async {
    await showDialog<void>(
      context: context,
      builder: (_) => EmployeeLoansDialog(
        company: widget.company,
        employee: employee,
        canManage: canManage,
      ),
    );
  }

  Future<void> _benefits(EmployeeRecord employee) async {
    await showDialog<void>(
      context: context,
      builder: (_) => EmployeeBenefitsDialog(
        company: widget.company,
        employee: employee,
      ),
    );
  }

  Future<void> _assets(EmployeeRecord employee, bool canManage) async {
    await showDialog<void>(
      context: context,
      builder: (_) => EmployeeAssetsDialog(
        company: widget.company,
        employee: employee,
        canManage: canManage,
      ),
    );
  }

  Future<void> _performance(EmployeeRecord employee, bool canManage) async {
    await showDialog<void>(
      context: context,
      builder: (_) => EmployeePerformanceDialog(
        company: widget.company,
        employee: employee,
        canManage: canManage,
      ),
    );
  }

  Future<void> _training(EmployeeRecord employee, bool canManage) async {
    await showDialog<void>(
      context: context,
      builder: (_) => EmployeeTrainingDialog(
        company: widget.company,
        employee: employee,
        canManage: canManage,
      ),
    );
  }

  Future<void> _disciplinary(EmployeeRecord employee, bool canManage) async {
    await showDialog<void>(
      context: context,
      builder: (_) => EmployeeDisciplinaryDialog(
        company: widget.company,
        employee: employee,
        canManage: canManage,
      ),
    );
  }

  Future<void> _profilePhoto(EmployeeRecord employee, bool canManage) async {
    await showDialog<void>(
      context: context,
      builder: (_) => EmployeeProfilePhotoDialog(
        company: widget.company,
        employee: employee,
        canManage: canManage,
      ),
    );
  }

  Future<void> _importEmployees(bool canManage) async {
    final changed = await showDialog<bool>(
      context: context,
      builder: (_) =>
          EmployeeImportDialog(company: widget.company, canManage: canManage),
    );
    if (!mounted || changed != true) return;
    ref.invalidate(employeesProvider(widget.company.id));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          _t(
            context,
            'تم تحديث دليل الموظفين بعد الاستيراد.',
            'The employee directory was refreshed after import.',
            'L’annuaire des salariés a été actualisé après l’importation.',
          ),
        ),
      ),
    );
  }

  Future<void> _bulkEditEmployees(EmployeeDirectoryResult directory) async {
    if (_busy) return;
    final selected = directory.items
        .where(
          (employee) =>
              _selectedEmployeeIds.contains(employee.id) &&
              employee.canManage &&
              employee.canReadSensitive &&
              employee.personal != null,
        )
        .toList();
    if (selected.isEmpty) return;
    final changed = await showDialog<bool>(
      context: context,
      builder: (_) =>
          EmployeeBulkEditDialog(company: widget.company, employees: selected),
    );
    if (!mounted || changed != true) return;
    setState(() => _selectedEmployeeIds.clear());
    ref.invalidate(employeesProvider(widget.company.id));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          _t(
            context,
            'اكتمل التعديل الجماعي وتم تحديث الدليل.',
            'Bulk edit finished and the directory was refreshed.',
            'Modification groupée terminée; annuaire actualisé.',
          ),
        ),
      ),
    );
  }

  Future<void> _increaseSelectedSalaries(
    EmployeeDirectoryResult directory,
  ) async {
    if (_busy || !directory.canManage || !directory.canReadSensitive) {
      return;
    }
    final selected =
        directory.items
            .where(
              (employee) =>
                  _selectedEmployeeIds.contains(employee.id) &&
                  employee.canManage &&
                  employee.canReadSensitive,
            )
            .toList()
          ..sort((a, b) => a.id.compareTo(b.id));
    if (selected.isEmpty) return;
    if (selected.length > 100 ||
        selected.any((employee) => employee.status != 'active')) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _t(
              context,
              'اختر حتى 100 موظف نشط فقط.',
              'Select up to 100 active employees.',
              'Sélectionnez jusqu’à 100 salariés actifs.',
            ),
          ),
        ),
      );
      return;
    }
    final input = await showDialog<SalaryIncreaseInput>(
      context: context,
      builder: (_) => EmployeeSalaryIncreaseDialog(employees: selected),
    );
    if (input == null || !mounted) return;
    final token = ref.read(sessionProvider);
    if (token == null) return;
    setState(() => _busy = true);
    try {
      final result = await ref
          .read(hostProvider)
          .increaseEmployeeSalaries(
            token,
            widget.company.id,
            newOperationId(),
            input.effectiveFrom,
            input.basisPoints,
            selected,
          );
      if (!mounted) return;
      setState(() => _selectedEmployeeIds.clear());
      ref.invalidate(employeesProvider(widget.company.id));
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _t(
              context,
              'تم تطبيق الزيادة على ${result['updated_count']} موظف.',
              'Salary increase applied to ${result['updated_count']} employees.',
              'Augmentation appliquée à ${result['updated_count']} salariés.',
            ),
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      final message = error is HostError && error.reason == ApiFailure.conflict
          ? _t(
              context,
              'تعذّر التطبيق: راجع تواريخ السريان والرواتب أو حدّث بيانات الموظفين ثم أعد المحاولة.',
              'The increase was not applied. Review effective dates and salary history, refresh the employee data, then retry.',
              'Augmentation non appliquée. Vérifiez les dates et l’historique des salaires, actualisez les dossiers puis réessayez.',
            )
          : error is HostError && error.reason == ApiFailure.forbidden
          ? AppLocalizations.of(context)!.accessDenied
          : AppLocalizations.of(context)!.serverUnavailable;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _assignGroupSchedule(EmployeeDirectoryResult directory) async {
    if (_busy) return;
    final selected = directory.items
        .where(
          (employee) =>
              _selectedEmployeeIds.contains(employee.id) &&
              employee.canManage &&
              employee.canReadSensitive,
        )
        .toList();
    if (selected.length < 2) return;
    if (selected.length > 100) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _t(
              context,
              'اختر 100 موظف أو أقل للتعيين الجماعي.',
              'Select no more than 100 employees for a group assignment.',
              'Sélectionnez au plus 100 salariés pour une attribution groupée.',
            ),
          ),
        ),
      );
      return;
    }
    if (selected.any((employee) => employee.status != 'active')) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _t(
              context,
              'التعيين الجماعي متاح للموظفين النشطين فقط.',
              'Group assignment is available for active employees only.',
              'L’attribution groupée est réservée aux salariés actifs.',
            ),
          ),
        ),
      );
      return;
    }
    final changed = await showDialog<bool>(
      context: context,
      builder: (_) => EmployeeWorkScheduleDialog(
        company: widget.company,
        employee: selected.first,
        groupEmployees: selected,
        canManage: directory.canManage && directory.canReadSensitive,
      ),
    );
    if (!mounted || changed != true) return;
    setState(() => _selectedEmployeeIds.clear());
    ref.invalidate(employeesProvider(widget.company.id));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          _t(
            context,
            'تم تعيين الدوام وتحديث دليل الموظفين.',
            'The schedules were assigned and the employee directory was refreshed.',
            'Les horaires ont été attribués et l’annuaire actualisé.',
          ),
        ),
      ),
    );
  }

  Future<void> _swapSelectedSchedules(EmployeeDirectoryResult directory) async {
    if (_busy) return;
    final selected = directory.items
        .where(
          (employee) =>
              _selectedEmployeeIds.contains(employee.id) &&
              employee.canManage &&
              employee.canReadSensitive,
        )
        .toList();
    if (selected.length != 2) return;
    if (selected.any((employee) => employee.status != 'active')) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _t(
              context,
              'تبديل الدوام متاح لموظفين نشطين فقط.',
              'Schedule swaps require two active employees.',
              'L’échange exige deux salariés actifs.',
            ),
          ),
        ),
      );
      return;
    }
    final effectiveFrom = await showDialog<String>(
      context: context,
      builder: (_) =>
          EmployeeScheduleSwapDialog(first: selected[0], second: selected[1]),
    );
    if (effectiveFrom == null || !mounted) return;
    final token = ref.read(sessionProvider);
    if (token == null) return;

    setState(() => _busy = true);
    try {
      final result = await ref
          .read(hostProvider)
          .swapEmployeeWorkSchedules(
            token,
            widget.company.id,
            newOperationId(),
            employees: selected.map((employee) => employee.id).toList(),
            effectiveFrom: effectiveFrom,
          );
      if (result['swapped_count'] != 2) {
        throw const HostError(ApiFailure.unavailable);
      }
      if (!mounted) return;
      setState(() => _selectedEmployeeIds.clear());
      ref.invalidate(employeesProvider(widget.company.id));
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _t(
              context,
              'تم تبديل الدوامين وتحديث دليل الموظفين.',
              'The schedules were swapped and the employee directory was refreshed.',
              'Les horaires ont été échangés et l’annuaire actualisé.',
            ),
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      final message = switch (error) {
        HostError(reason: ApiFailure.forbidden) => AppLocalizations.of(
          context,
        )!.accessDenied,
        HostError(
          reason: ApiFailure.conflict,
          code: 'work_schedule_not_assigned',
        ) =>
          _t(
            context,
            'يجب تعيين دوام دوري لكلا الموظفين قبل التبديل.',
            'Both employees need a recurring schedule before they can swap.',
            'Chaque salarié doit avoir un horaire récurrent avant l’échange.',
          ),
        HostError(
          reason: ApiFailure.conflict,
          code: 'attendance_period_closed',
        ) =>
          _t(
            context,
            'لا يمكن التبديل ضمن فترة حضور مقفلة.',
            'A schedule cannot be swapped inside a closed attendance period.',
            'Un échange est impossible dans une période de présence clôturée.',
          ),
        HostError(reason: ApiFailure.conflict, scheduleOverlap: final overlap?) => _t(
          context,
          'التبديل يتعارض مع مناوبة بتاريخ ${overlap.date} من ${overlap.start} إلى ${overlap.end}.',
          'The swap conflicts with a shift on ${overlap.date} from ${overlap.start} to ${overlap.end}.',
          'L’échange chevauche une vacation le ${overlap.date}, de ${overlap.start} à ${overlap.end}.',
        ),
        HostError(reason: ApiFailure.conflict) => _t(
          context,
          'تغيّرت الجداول أو تعذّر التبديل؛ لم يُحفظ أي تغيير.',
          'A schedule changed or the swap could not be completed; no changes were saved.',
          'Un horaire a changé ou l’échange a échoué; aucune modification n’a été enregistrée.',
        ),
        _ => AppLocalizations.of(context)!.serverUnavailable,
      };
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _organizationLinkCorrectionPanel(
    EmployeeDirectoryResult directory,
    String locale,
  ) {
    if (!_correctionInitialRequested) {
      _correctionInitialRequested = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_correctionLoaded && !_correctionLoading) {
          _loadOrganizationLinkCorrections();
        }
      });
    }
    final s = AppLocalizations.of(context)!;
    return Card(
      key: const ValueKey('employee-organization-link-corrections'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              _t(
                context,
                'تصحيح روابط الوحدات للموظفين المؤرشفين',
                'Archived employee unit link corrections',
                'Correction des liens d’unité des salariés archivés',
              ),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 6),
            Text(
              _t(
                context,
                'تظهر هنا السجلات المؤهلة فقط. يبقى الموظف مؤرشفاً ومنتهي الخدمة بعد تصحيح الرابط.',
                'Only eligible records appear here. Employees remain archived and terminated after the link is corrected.',
                'Seuls les dossiers admissibles sont affichés. Le salarié reste archivé et sorti après la correction du lien.',
              ),
            ),
            if (_correctionLoading && _correctionCandidates.isEmpty)
              const Padding(
                padding: EdgeInsets.all(16),
                child: Center(child: CircularProgressIndicator()),
              ),
            if (_correctionError != null) ...[
              const SizedBox(height: 8),
              Text(
                _correctionError is HostError &&
                        (_correctionError as HostError).reason ==
                            ApiFailure.forbidden
                    ? s.accessDenied
                    : s.serverUnavailable,
              ),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton(
                  onPressed: _correctionLoading
                      ? null
                      : () => _loadOrganizationLinkCorrections(),
                  child: Text(s.retry),
                ),
              ),
            ],
            if (!_correctionLoading &&
                _correctionError == null &&
                _correctionLoaded &&
                _correctionCandidates.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  _t(
                    context,
                    'لا توجد روابط مؤهلة للتصحيح.',
                    'No eligible links need correction.',
                    'Aucun lien admissible ne nécessite de correction.',
                  ),
                ),
              ),
            for (final candidate in _correctionCandidates)
              Builder(
                builder: (context) {
                  final branchName = _correctionBranchLabel(
                    directory,
                    candidate.branchId,
                    locale,
                  );
                  return ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      '${_t(context, 'الرقم الوظيفي', 'Employee number', 'Matricule')} ${candidate.employeeNo}',
                    ),
                    subtitle: Text(
                      '$branchName\n${candidate.organizationUnitName(locale)} · ${candidate.organizationUnitCode}',
                    ),
                    isThreeLine: true,
                    trailing: OutlinedButton(
                      onPressed: _busy
                          ? null
                          : () =>
                                _correctOrganizationLink(candidate, directory),
                      child: Text(
                        _t(
                          context,
                          'تصحيح الرابط',
                          'Correct link',
                          'Corriger le lien',
                        ),
                      ),
                    ),
                  );
                },
              ),
            if (_correctionLoading && _correctionCandidates.isNotEmpty)
              const LinearProgressIndicator(),
            if (_correctionNextCursor != null)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  onPressed: _correctionLoading || _busy
                      ? null
                      : () => _loadOrganizationLinkCorrections(
                          cursor: _correctionNextCursor,
                        ),
                  icon: const Icon(Icons.expand_more),
                  label: Text(
                    _t(
                      context,
                      'تحميل المزيد',
                      'Load more',
                      'Afficher la suite',
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = AppLocalizations.of(context)!;
    final locale = Localizations.localeOf(context).languageCode;
    final provider = employeesProvider(widget.company.id);
    final result = ref.watch(provider);
    return Scaffold(
      appBar: AppBar(
        title: Text(
          '${_t(context, 'الموظفون', 'Employees', 'Salariés')} · ${widget.company.name(locale)}',
        ),
        actions: [
          IconButton(
            tooltip: _t(context, 'الفروع', 'Branches', 'Succursales'),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => BranchDirectory(widget.company),
              ),
            ),
            icon: const Icon(Icons.apartment_outlined),
          ),
          IconButton(
            tooltip: s.refresh,
            onPressed: () {
              ref.invalidate(provider);
              final directory = ref.read(provider).value;
              if (directory?.canCorrectOrganizationLink == true) {
                _loadOrganizationLinkCorrections();
              }
            },
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, bounds) {
          final pad = bounds.maxWidth > 900 ? 32.0 : 16.0;
          return CustomScrollView(
            slivers: [
              SliverPadding(
                padding: EdgeInsets.fromLTRB(pad, 24, pad, 12),
                sliver: SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        '${s.workspace} / ${widget.company.code}',
                        style: Theme.of(context).textTheme.labelLarge,
                      ),
                      Text(
                        _t(
                          context,
                          'دليل الموظفين',
                          'Employee directory',
                          'Annuaire du personnel',
                        ),
                        style: Theme.of(context).textTheme.headlineMedium
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 16),
                      Wrap(
                        spacing: 12,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 380),
                            child: TextField(
                              onChanged: (value) => setState(
                                () => _query = value.trim().toLowerCase(),
                              ),
                              decoration: InputDecoration(
                                prefixIcon: const Icon(Icons.search),
                                labelText: _t(
                                  context,
                                  'ابحث بالاسم أو الرقم',
                                  'Search by name or number',
                                  'Rechercher par nom ou matricule',
                                ),
                              ),
                            ),
                          ),
                          if (result.value case final data?
                              when (data.canManage && data.canReadSensitive) ||
                                  data.branches.any(
                                    (branch) =>
                                        data.branchCapabilities[branch.id]
                                            ?.canCreateEmployee ==
                                        true,
                                  ))
                            FilledButton.icon(
                              onPressed: _busy ? null : _create,
                              icon: const Icon(Icons.person_add_alt_1),
                              label: Text(
                                _t(
                                  context,
                                  'إضافة موظف',
                                  'Add employee',
                                  'Ajouter un salarié',
                                ),
                              ),
                            ),
                          if (result.value case final data?
                              when data.canManage && data.canReadSensitive)
                            OutlinedButton.icon(
                              onPressed: _busy
                                  ? null
                                  : () => _importEmployees(data.canManage),
                              icon: const Icon(Icons.table_view_outlined),
                              label: Text(
                                _t(
                                  context,
                                  'استيراد Excel',
                                  'Import Excel',
                                  'Importer Excel',
                                ),
                              ),
                            ),
                          if (result.value case final data?
                              when data.canReadSensitive)
                            OutlinedButton.icon(
                              icon: const Icon(Icons.calendar_month_outlined),
                              label: Text(s.workCalendar),
                              onPressed: _busy
                                  ? null
                                  : () => showDialog<void>(
                                      context: context,
                                      builder: (_) =>
                                          WorkScheduleCalendarDialog(
                                            company: widget.company,
                                            branches: data.branches,
                                          ),
                                    ),
                            ),
                          if (_busy)
                            const SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              if (result.value case final data?
                  when data.canCorrectOrganizationLink)
                SliverPadding(
                  padding: EdgeInsets.symmetric(horizontal: pad, vertical: 8),
                  sliver: SliverToBoxAdapter(
                    child: _organizationLinkCorrectionPanel(data, locale),
                  ),
                ),
              SliverPadding(
                padding: EdgeInsets.symmetric(horizontal: pad, vertical: 8),
                sliver: result.when(
                  loading: () => const SliverToBoxAdapter(
                    child: Center(child: CircularProgressIndicator()),
                  ),
                  error: (error, _) => SliverToBoxAdapter(
                    child: Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Wrap(
                          spacing: 12,
                          children: [
                            Text(
                              error is HostError &&
                                      error.reason == ApiFailure.forbidden
                                  ? s.accessDenied
                                  : s.serverUnavailable,
                            ),
                            TextButton(
                              onPressed: () => ref.invalidate(provider),
                              child: Text(s.retry),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  data: (directory) {
                    final canBulkEdit =
                        directory.canManage && directory.canReadSensitive;
                    final filtered = directory.items.where((employee) {
                      final personal = employee.personal;
                      final names = [
                        personal?['name_en'],
                        personal?['name_ar'],
                        personal?['name_fr'],
                      ].whereType<String>();
                      return employee.employeeNo.toLowerCase().contains(_query) ||
                          names.any(
                            (name) => name.toLowerCase().contains(_query),
                          );
                    }).toList();
                    if (filtered.isEmpty) {
                      return SliverToBoxAdapter(
                        child: Card(
                          child: Padding(
                            padding: const EdgeInsets.all(18),
                            child: Text(
                              _t(
                                context,
                                'لا يوجد موظفون بعد.',
                                'No employees have been added yet.',
                                'Aucun salarié pour le moment.',
                              ),
                            ),
                          ),
                        ),
                      );
                    }
                    return SliverList.builder(
                      itemCount: filtered.length + (canBulkEdit ? 1 : 0),
                      itemBuilder: (context, index) {
                        if (canBulkEdit && index == 0) {
                          final visibleIds = filtered
                              .where(
                                (employee) =>
                                    employee.canManage &&
                                    employee.canReadSensitive &&
                                    employee.personal != null,
                              )
                              .map((employee) => employee.id)
                              .toSet();
                          final allVisibleSelected =
                              visibleIds.isNotEmpty &&
                              visibleIds.every(_selectedEmployeeIds.contains);
                          return Card(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 8,
                              ),
                              child: Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  Text(
                                    _t(
                                      context,
                                      'المحدد: ${_selectedEmployeeIds.length}',
                                      'Selected: ${_selectedEmployeeIds.length}',
                                      'Sélectionnés : ${_selectedEmployeeIds.length}',
                                    ),
                                  ),
                                  TextButton(
                                    onPressed: _busy
                                        ? null
                                        : () => setState(() {
                                            if (allVisibleSelected) {
                                              _selectedEmployeeIds.removeAll(
                                                visibleIds,
                                              );
                                            } else {
                                              _selectedEmployeeIds.addAll(
                                                visibleIds,
                                              );
                                            }
                                          }),
                                    child: Text(
                                      _t(
                                        context,
                                        allVisibleSelected
                                            ? 'إلغاء تحديد الظاهر'
                                            : 'تحديد الظاهر',
                                        allVisibleSelected
                                            ? 'Deselect visible'
                                            : 'Select visible',
                                        allVisibleSelected
                                            ? 'Désélectionner la liste'
                                            : 'Sélectionner la liste',
                                      ),
                                    ),
                                  ),
                                  if (_selectedEmployeeIds.isNotEmpty)
                                    TextButton(
                                      onPressed: _busy
                                          ? null
                                          : () => setState(
                                              _selectedEmployeeIds.clear,
                                            ),
                                      child: Text(
                                        _t(
                                          context,
                                          'مسح التحديد',
                                          'Clear selection',
                                          'Effacer la sélection',
                                        ),
                                      ),
                                    ),
                                  if (_selectedEmployeeIds.isNotEmpty)
                                    FilledButton.icon(
                                      onPressed: _busy
                                          ? null
                                          : () => _bulkEditEmployees(directory),
                                      icon: const Icon(Icons.edit_note),
                                      label: Text(
                                        '${_t(context, 'تعديل المحدد', 'Edit selected', 'Modifier la sélection')} (${_selectedEmployeeIds.length})',
                                      ),
                                    ),
                                  if (_selectedEmployeeIds.isNotEmpty &&
                                      directory.canManage &&
                                      directory.canReadSensitive)
                                    FilledButton.tonalIcon(
                                      key: const ValueKey(
                                        'increase-selected-salaries',
                                      ),
                                      onPressed: _busy
                                          ? null
                                          : () => _increaseSelectedSalaries(
                                              directory,
                                            ),
                                      icon: const Icon(Icons.trending_up),
                                      label: Text(
                                        _t(
                                          context,
                                          'زيادة الراتب',
                                          'Increase salary',
                                          'Augmenter le salaire',
                                        ),
                                      ),
                                    ),
                                  if (_selectedEmployeeIds.length > 1)
                                    FilledButton.tonalIcon(
                                      onPressed: _busy
                                          ? null
                                          : () =>
                                                _assignGroupSchedule(directory),
                                      icon: const Icon(Icons.schedule),
                                      label: Text(
                                        _t(
                                          context,
                                          'تعيين دوام جماعي',
                                          'Assign group schedule',
                                          'Attribuer un horaire au groupe',
                                        ),
                                      ),
                                    ),
                                  if (_selectedEmployeeIds.length == 2)
                                    FilledButton.tonalIcon(
                                      key: const ValueKey(
                                        'swap-work-schedules',
                                      ),
                                      onPressed: _busy
                                          ? null
                                          : () => _swapSelectedSchedules(
                                              directory,
                                            ),
                                      icon: const Icon(Icons.swap_horiz),
                                      label: Text(
                                        _t(
                                          context,
                                          'تبديل الدوامين',
                                          'Swap schedules',
                                          'Échanger les horaires',
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          );
                        }
                        final employee =
                            filtered[index - (canBulkEdit ? 1 : 0)];
                        final personal = employee.personal;
                        final name =
                            personal?[switch (locale) {
                                  'ar' => 'name_ar',
                                  'fr' => 'name_fr',
                                  _ => 'name_en',
                                }]
                                as String?;
                        final title = (name?.isNotEmpty == true
                            ? name!
                            : employee.employeeNo);
                        final branches = directory.branches
                            .where((branch) => branch.id == employee.branchId)
                            .toList();
                        final units = directory.organizationUnits
                            .where(
                              (unit) => unit.id == employee.organizationUnitId,
                            )
                            .toList();
                        final branch = branches.isEmpty
                            ? null
                            : branches.single;
                        final unit = units.isEmpty ? null : units.single;
                        final status = switch (employee.status) {
                          'active' => _t(context, 'نشط', 'Active', 'Actif'),
                          'suspended' => _t(
                            context,
                            'موقوف',
                            'Suspended',
                            'Suspendu',
                          ),
                          _ => _t(
                            context,
                            'منتهية خدمته',
                            'Terminated',
                            'Sorti',
                          ),
                        };
                        return Card(
                          child: ListTile(
                            onTap: () =>
                                _openEmployeeProfile(employee, directory),
                            leading: canBulkEdit
                                ? Checkbox(
                                    key: ValueKey(
                                      'employee-select-${employee.id}',
                                    ),
                                    value: _selectedEmployeeIds.contains(
                                      employee.id,
                                    ),
                                    onChanged:
                                        !employee.canManage ||
                                                !employee.canReadSensitive ||
                                                employee.personal == null ||
                                                _busy
                                        ? null
                                        : (selected) => setState(() {
                                            if (selected == true) {
                                              _selectedEmployeeIds.add(
                                                employee.id,
                                              );
                                            } else {
                                              _selectedEmployeeIds.remove(
                                                employee.id,
                                              );
                                            }
                                          }),
                                  )
                                : CircleAvatar(
                                    child: Text(
                                      employee.employeeNo.substring(0, 1),
                                    ),
                                  ),
                            title: Text(title, overflow: TextOverflow.ellipsis),
                            subtitle: Text(
                              [
                                employee.employeeNo,
                                status,
                                employee.hireDate,
                                if (branch != null)
                                  '${branch.names[locale] ?? branch.names['en'] ?? branch.code} · ${branch.code}',
                                if (unit != null)
                                  '${unit.names[locale] ?? unit.names['en'] ?? unit.code} · ${unit.code}',
                              ].join(' · '),
                              textDirection: TextDirection.ltr,
                            ),
                            trailing: PopupMenuButton<String>(
                              enabled: !_busy,
                              onSelected: (value) {
                                if (value == 'edit') {
                                  _editEmployee(employee);
                                } else if (value == 'history') {
                                  _history(employee);
                                } else if (value == 'transfer') {
                                  _transferEmployee(employee, directory);
                                } else if (value == 'compensation') {
                                  _compensation(
                                    employee,
                                    employee.canManage,
                                  );
                                } else if (value == 'promotion') {
                                  _promoteEmployee(
                                    employee,
                                    employee.canManage &&
                                        employee.canReadSensitive,
                                  );
                                } else if (value == 'work_schedule' ||
                                    value == 'one_day_schedule') {
                                  _changeWorkSchedule(
                                    employee,
                                    employee.canManage &&
                                        employee.canReadSensitive,
                                    oneDay: value == 'one_day_schedule',
                                  );
                                } else if (value == 'print_card') {
                                  _printEmployee(
                                    employee,
                                    card: true,
                                    canReadSensitive:
                                        employee.canReadSensitive,
                                  );
                                } else if (value == 'print_file') {
                                  _printEmployee(
                                    employee,
                                    card: false,
                                    canReadSensitive:
                                        employee.canReadSensitive,
                                  );
                                } else if (value == 'loans') {
                                  _loans(
                                    employee,
                                    employee.canManage &&
                                        employee.canReadSensitive,
                                  );
                                } else if (value == 'assets') {
                                  _assets(
                                    employee,
                                    employee.canManage &&
                                        employee.canReadSensitive,
                                  );
                                } else if (value == 'benefits') {
                                  _benefits(employee);
                                } else if (value == 'performance') {
                                  _performance(
                                    employee,
                                    employee.canManage &&
                                        employee.canReadSensitive,
                                  );
                                } else if (value == 'training') {
                                  _training(
                                    employee,
                                    employee.canManage &&
                                        employee.canReadSensitive,
                                  );
                                } else if (value == 'disciplinary') {
                                  _disciplinary(
                                    employee,
                                    employee.canManage &&
                                        employee.canReadSensitive,
                                  );
                                } else if (value == 'profile_photo') {
                                  _profilePhoto(
                                    employee,
                                    employee.canManage &&
                                        employee.canReadSensitive,
                                  );
                                } else if (value == 'archive') {
                                  _archive(employee);
                                } else {
                                  _changeStatus(employee, value);
                                }
                              },
                              itemBuilder: (_) => [
                                if (employee.canManage &&
                                    employee.status != 'terminated' &&
                                    (directory.canManage ||
                                        directory.branches.any(
                                          (branch) =>
                                              !branch.archived &&
                                              directory
                                                      .branchCapabilities[
                                                          branch.id]
                                                      ?.canManageEmployees ==
                                                  true,
                                        )))
                                  PopupMenuItem(
                                    value: 'transfer',
                                    child: Text(
                                      _t(
                                        context,
                                        'نقل الموظف',
                                        'Transfer employee',
                                        'Transférer le salarié',
                                      ),
                                    ),
                                  ),
                                if (employee.canManage &&
                                    employee.canReadSensitive)
                                  PopupMenuItem(
                                    value: 'edit',
                                    child: Text(
                                      _t(
                                        context,
                                        'تعديل الملف',
                                        'Edit profile',
                                        'Modifier le dossier',
                                      ),
                                    ),
                                  ),
                                if (employee.canReadSensitive)
                                  PopupMenuItem(
                                    value: 'history',
                                    child: Text(
                                      _t(
                                        context,
                                        'السجل الوظيفي',
                                        'History',
                                        'Historique',
                                      ),
                                    ),
                                  ),
                                if (employee.canReadSensitive)
                                  PopupMenuItem(
                                    value: 'compensation',
                                    child: Text(
                                      _t(
                                        context,
                                        'الراتب والبدلات',
                                        'Salary and allowances',
                                        'Salaire et indemnités',
                                      ),
                                    ),
                                  ),
                                if (employee.canManage &&
                                    employee.canReadSensitive &&
                                    employee.status == 'active')
                                  PopupMenuItem(
                                    value: 'promotion',
                                    child: Text(
                                      _t(
                                        context,
                                        'ترقية الموظف',
                                        'Promote employee',
                                        'Promouvoir le salarié',
                                      ),
                                    ),
                                  ),
                                if (employee.canManage &&
                                    employee.canReadSensitive &&
                                    employee.status == 'active')
                                  PopupMenuItem(
                                    value: 'work_schedule',
                                    child: Text(
                                      _t(
                                        context,
                                        'تغيير الدوام',
                                        'Change work schedule',
                                        'Modifier l’horaire',
                                      ),
                                    ),
                                  ),
                                if (employee.canManage &&
                                    employee.canReadSensitive &&
                                    employee.status == 'active')
                                  PopupMenuItem(
                                    value: 'one_day_schedule',
                                    child: Text(
                                      AppLocalizations.of(
                                        context,
                                      )!.oneDaySchedule,
                                    ),
                                  ),
                                if (employee.canReadSensitive)
                                  PopupMenuItem(
                                    value: 'print_card',
                                    child: Text(
                                      _t(
                                        context,
                                        'طباعة بطاقة الموظف',
                                        'Print employee card',
                                        'Imprimer la carte salarié',
                                      ),
                                    ),
                                  ),
                                if (employee.canReadSensitive)
                                  PopupMenuItem(
                                    value: 'print_file',
                                    child: Text(
                                      _t(
                                        context,
                                        'طباعة الملف الوظيفي',
                                        'Print employee file',
                                        'Imprimer le dossier salarié',
                                      ),
                                    ),
                                  ),
                                if (employee.canReadSensitive)
                                  PopupMenuItem(
                                    value: 'profile_photo',
                                    child: Text(
                                      _t(
                                        context,
                                        'الصورة الشخصية',
                                        'Profile photo',
                                        'Photo de profil',
                                      ),
                                    ),
                                  ),
                                if (employee.canReadSensitive)
                                  PopupMenuItem(
                                    value: 'loans',
                                    child: Text(
                                      _t(
                                        context,
                                        'السلف والقروض',
                                        'Loans and advances',
                                        'Prêts et avances',
                                      ),
                                    ),
                                  ),
                                if (employee.canReadSensitive)
                                  PopupMenuItem(
                                    value: 'assets',
                                    child: Text(
                                      _t(
                                        context,
                                        'عهدة الموظف',
                                        'Assigned assets',
                                        'Équipements attribués',
                                      ),
                                    ),
                                  ),
                                if (employee.canReadSensitive)
                                  PopupMenuItem(
                                    value: 'benefits',
                                    child: Text(
                                      _t(
                                        context,
                                        'المزايا والتغطية',
                                        'Benefits and coverage',
                                        'Avantages et couverture',
                                      ),
                                    ),
                                  ),
                                if (employee.canReadSensitive)
                                  PopupMenuItem(
                                    value: 'performance',
                                    child: Text(
                                      _t(
                                        context,
                                        'تقييم الأداء',
                                        'Performance reviews',
                                        'Évaluations de performance',
                                      ),
                                    ),
                                  ),
                                if (employee.canReadSensitive)
                                  PopupMenuItem(
                                    value: 'training',
                                    child: Text(
                                      _t(
                                        context,
                                        'التدريب',
                                        'Training',
                                        'Formation',
                                      ),
                                    ),
                                  ),
                                if (employee.canReadSensitive)
                                  PopupMenuItem(
                                    value: 'disciplinary',
                                    child: Text(
                                      _t(
                                        context,
                                        'السجل التأديبي',
                                        'Disciplinary record',
                                        'Dossier disciplinaire',
                                      ),
                                    ),
                                  ),
                                if (employee.canManage &&
                                    employee.status == 'active')
                                  PopupMenuItem(
                                    value: 'suspended',
                                    child: Text(
                                      _t(
                                        context,
                                        'إيقاف مؤقت',
                                        'Suspend',
                                        'Suspendre',
                                      ),
                                    ),
                                  ),
                                if (employee.canManage &&
                                    employee.status != 'active')
                                  PopupMenuItem(
                                    value: 'active',
                                    child: Text(
                                      _t(
                                        context,
                                        'إعادة تفعيل',
                                        'Reactivate / rehire',
                                        'Réactiver / réembaucher',
                                      ),
                                    ),
                                  ),
                                if (employee.canManage &&
                                    employee.status != 'terminated')
                                  PopupMenuItem(
                                    value: 'terminated',
                                    child: Text(
                                      _t(
                                        context,
                                        'إنهاء الخدمة',
                                        'Terminate',
                                        'Terminer',
                                      ),
                                    ),
                                  ),
                                if (employee.canManage)
                                  PopupMenuItem(
                                    value: 'archive',
                                    child: Text(
                                      _t(
                                        context,
                                        'أرشفة',
                                        'Archive',
                                        'Archiver',
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        );
                      },
                    );
                  },
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _OrganizationLinkCorrectionDialog extends StatefulWidget {
  const _OrganizationLinkCorrectionDialog({
    required this.candidate,
    required this.branchName,
    required this.locale,
  });

  final EmployeeOrganizationLinkCorrectionCandidate candidate;
  final String branchName, locale;

  @override
  State<_OrganizationLinkCorrectionDialog> createState() =>
      _OrganizationLinkCorrectionDialogState();
}

class _OrganizationLinkCorrectionDialogState
    extends State<_OrganizationLinkCorrectionDialog> {
  final _reason = TextEditingController();

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  int get _reasonBytes => utf8.encode(_reason.text.trim()).length;

  @override
  Widget build(BuildContext context) {
    final candidate = widget.candidate;
    final reasonValid = _reasonBytes >= 1 && _reasonBytes <= 500;
    final branchUnit = widget.locale == 'ar'
        ? 'الفرع'
        : widget.locale == 'fr'
        ? 'Succursale'
        : 'Branch';
    return AlertDialog(
      title: Text(
        _t(
          context,
          'تصحيح رابط الوحدة التنظيمية',
          'Correct organization unit link',
          'Corriger le lien de l’unité organisationnelle',
        ),
      ),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '${_t(context, 'الرقم الوظيفي', 'Employee number', 'Matricule')} ${candidate.employeeNo}',
              ),
              const SizedBox(height: 4),
              Text('$branchUnit: ${widget.branchName}'),
              Text(
                '${_t(context, 'الوحدة الحالية', 'Current unit', 'Unité actuelle')}: ${candidate.organizationUnitName(widget.locale)} · ${candidate.organizationUnitCode}',
              ),
              const SizedBox(height: 12),
              Text(
                _t(
                  context,
                  'سيُمسح رابط الوحدة الحالية فقط. سيبقى الموظف منتهي الخدمة ومؤرشفاً في الشركة والفرع نفسيهما. تبقى بقية بياناته وسجلاته السابقة كما هي، ويُسجّل هذا الإجراء في السجل والتدقيق. هذا الإجراء لا ينقل الموظف.',
                  'Only the current unit link will be cleared. The employee remains terminated and archived in the same company and branch. Other fields and prior records remain unchanged, and this action is recorded in history and audit. This does not transfer the employee.',
                  'Seul le lien avec l’unité actuelle sera supprimé. Le salarié reste sorti et archivé dans la même société et la même succursale. Les autres données et les dossiers antérieurs restent inchangés; l’action est inscrite dans l’historique et l’audit. Cette action ne transfère pas le salarié.',
                ),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _reason,
                autofocus: true,
                minLines: 3,
                maxLines: 5,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  labelText: _t(
                    context,
                    'سبب التصحيح',
                    'Reason for correction',
                    'Motif de la correction',
                  ),
                  helperText: _t(
                    context,
                    'مطلوب؛ من 1 إلى 500 بايت UTF-8 بعد إزالة المسافات الطرفية.',
                    'Required; 1 to 500 UTF-8 bytes after trimming.',
                    'Obligatoire; de 1 à 500 octets UTF-8 après suppression des espaces externes.',
                  ),
                  errorText: _reasonBytes > 500
                      ? _t(
                          context,
                          'يجب ألا يتجاوز السبب 500 بايت UTF-8.',
                          'The reason must be no more than 500 UTF-8 bytes.',
                          'Le motif ne doit pas dépasser 500 octets UTF-8.',
                        )
                      : null,
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(_t(context, 'إلغاء', 'Cancel', 'Annuler')),
        ),
        FilledButton(
          onPressed: reasonValid
              ? () => Navigator.pop(context, _reason.text.trim())
              : null,
          child: Text(
            _t(context, 'تأكيد التصحيح', 'Confirm correction', 'Confirmer la correction'),
          ),
        ),
      ],
    );
  }
}

class _EmployeeForm extends StatefulWidget {
  const _EmployeeForm({
    this.employee,
    this.branches = const [],
    this.allowNoBranch = true,
    this.organizationUnits = const [],
    this.jobTitles = const [],
    this.canManageJobTitles = false,
    this.jobTitleAssignments = const [],
    this.grades = const [],
    this.canManageGrades = false,
    this.gradeAssignments = const [],
    this.employmentTypes = const [],
    this.canManageEmploymentTypes = false,
    this.employmentTypeAssignments = const [],
  });
  final EmployeeRecord? employee;
  final List<BranchRecord> branches;
  final bool allowNoBranch;
  final List<OrganizationUnit> organizationUnits;
  final List<JobTitleRecord> jobTitles;
  final bool canManageJobTitles;
  final List<JobTitleAssignment> jobTitleAssignments;
  final List<GradeRecord> grades;
  final bool canManageGrades;
  final List<GradeAssignment> gradeAssignments;
  final List<EmploymentTypeRecord> employmentTypes;
  final bool canManageEmploymentTypes;
  final List<EmploymentTypeAssignment> employmentTypeAssignments;
  @override
  State<_EmployeeForm> createState() => _EmployeeFormState();
}

class _EmployeeTransferDialog extends StatefulWidget {
  const _EmployeeTransferDialog({
    required this.employee,
    required this.allowNoBranch,
    required this.branches,
    required this.organizationUnits,
  });

  final EmployeeRecord employee;
  final bool allowNoBranch;
  final List<BranchRecord> branches;
  final List<OrganizationUnit> organizationUnits;

  @override
  State<_EmployeeTransferDialog> createState() =>
      _EmployeeTransferDialogState();
}

class _EmployeeTransferDialogState extends State<_EmployeeTransferDialog> {
  late String? _branchId;
  late String? _organizationUnitId;

  @override
  void initState() {
    super.initState();
    _branchId = widget.branches.any((row) => row.id == widget.employee.branchId)
        ? widget.employee.branchId
        : null;
    _organizationUnitId = widget.employee.organizationUnitId;
  }

  @override
  Widget build(BuildContext context) {
    final locale = Localizations.localeOf(context).languageCode;
    final units = widget.organizationUnits
        .where(
          (unit) =>
              (widget.allowNoBranch || unit.branchId != null) &&
              (unit.branchId == null || unit.branchId == _branchId),
        )
        .toList();
    final selectedUnit = units.any((unit) => unit.id == _organizationUnitId)
        ? _organizationUnitId
        : null;
    return AlertDialog(
      title: Text(
        _t(context, 'نقل الموظف', 'Transfer employee', 'Transférer le salarié'),
      ),
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            DropdownButtonFormField<String>(
              key: const ValueKey('employee-transfer-branch'),
              initialValue: _branchId ?? '',
              decoration: InputDecoration(
                labelText: _t(
                  context,
                  'الفرع الجديد',
                  'New branch',
                  'Nouvelle succursale',
                ),
              ),
              items: [
                if (widget.allowNoBranch)
                  DropdownMenuItem(
                    value: '',
                    child: Text(
                      _t(
                        context,
                        'من دون فرع',
                        'No branch',
                        'Sans succursale',
                      ),
                    ),
                  ),
                for (final branch in widget.branches)
                  DropdownMenuItem(
                    value: branch.id,
                    child: Text(
                      '${branch.names[locale] ?? branch.names['en'] ?? branch.code} · ${branch.code}',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: (value) => setState(() {
                _branchId = value == null || value.isEmpty ? null : value;
                final currentUnitIsKnown = widget.organizationUnits.any(
                  (unit) => unit.id == _organizationUnitId,
                );
                final currentUnitMatchesBranch = widget.organizationUnits.any(
                  (unit) =>
                      unit.id == _organizationUnitId &&
                      (unit.branchId == null || unit.branchId == _branchId),
                );
                if (currentUnitIsKnown && !currentUnitMatchesBranch) {
                  _organizationUnitId = null;
                }
              }),
            ),
            if (units.isNotEmpty)
              DropdownButtonFormField<String>(
                key: const ValueKey('employee-transfer-unit'),
                initialValue: selectedUnit ?? '',
                decoration: InputDecoration(
                  labelText: _t(
                    context,
                    'القسم أو الوحدة الجديدة',
                    'New department or unit',
                    'Nouveau service ou unité',
                  ),
                ),
                items: [
                  DropdownMenuItem(
                    value: '',
                    child: Text(
                      _t(context, 'من دون قسم', 'No unit', 'Sans unité'),
                    ),
                  ),
                  for (final unit in units)
                    DropdownMenuItem(
                      value: unit.id,
                      child: Text(
                        '${unit.names[locale] ?? unit.names['en'] ?? unit.code} · ${unit.code}',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (value) => setState(
                  () => _organizationUnitId = value == null || value.isEmpty
                      ? null
                      : value,
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(AppLocalizations.of(context)!.cancel),
        ),
        FilledButton(
          key: const ValueKey('employee-transfer-save'),
          onPressed: () => Navigator.pop(context, <String, Object?>{
            'branch_id': _branchId,
            'organization_unit_id': _organizationUnitId,
          }),
          child: Text(
            _t(
              context,
              'حفظ النقل',
              'Save transfer',
              'Enregistrer le transfert',
            ),
          ),
        ),
      ],
    );
  }
}

class _FamilyMemberDraft {
  final name = TextEditingController();
  final relationship = TextEditingController();
  bool dependent = false;

  bool get isBlank =>
      name.text.trim().isEmpty &&
      relationship.text.trim().isEmpty &&
      !dependent;

  Map<String, Object?> toJson() => {
    'name': name.text.trim(),
    'relationship': relationship.text.trim(),
    'dependent': dependent,
  };

  void dispose() {
    name.dispose();
    relationship.dispose();
  }
}

class _EmergencyContactDraft {
  final name = TextEditingController();
  final relationship = TextEditingController();
  final phone = TextEditingController();

  bool get isBlank =>
      name.text.trim().isEmpty &&
      relationship.text.trim().isEmpty &&
      phone.text.trim().isEmpty;

  Map<String, String> toJson() => {
    'name': name.text.trim(),
    'relationship': relationship.text.trim(),
    'phone': phone.text.trim(),
  };

  void dispose() {
    name.dispose();
    relationship.dispose();
    phone.dispose();
  }
}

class _EducationDraft {
  final institution = TextEditingController();
  final degree = TextEditingController();
  final fieldOfStudy = TextEditingController();
  final graduationYear = TextEditingController();

  bool get isBlank =>
      institution.text.trim().isEmpty &&
      degree.text.trim().isEmpty &&
      fieldOfStudy.text.trim().isEmpty &&
      graduationYear.text.trim().isEmpty;

  Map<String, String> toJson() => {
    'institution': institution.text.trim(),
    'degree': degree.text.trim(),
    'field_of_study': fieldOfStudy.text.trim(),
    'graduation_year': graduationYear.text.trim(),
  };

  void dispose() {
    institution.dispose();
    degree.dispose();
    fieldOfStudy.dispose();
    graduationYear.dispose();
  }
}

class _WorkExperienceDraft {
  final employer = TextEditingController();
  final jobTitle = TextEditingController();
  final startDate = TextEditingController();
  final endDate = TextEditingController();
  final description = TextEditingController();

  bool get isBlank =>
      employer.text.trim().isEmpty &&
      jobTitle.text.trim().isEmpty &&
      startDate.text.trim().isEmpty &&
      endDate.text.trim().isEmpty &&
      description.text.trim().isEmpty;

  Map<String, String> toJson() => {
    'employer': employer.text.trim(),
    'job_title': jobTitle.text.trim(),
    'start_date': startDate.text.trim(),
    'end_date': endDate.text.trim(),
    'description': description.text.trim(),
  };

  void dispose() {
    employer.dispose();
    jobTitle.dispose();
    startDate.dispose();
    endDate.dispose();
    description.dispose();
  }
}

class _EmployeeFormState extends State<_EmployeeForm> {
  final _form = GlobalKey<FormState>();
  final _number = TextEditingController();
  final _nameAr = TextEditingController();
  final _nameEn = TextEditingController();
  final _nameFr = TextEditingController();
  final _identityNumber = TextEditingController();
  final _passportNumber = TextEditingController();
  final _jobTitle = TextEditingController();
  final _workLocation = TextEditingController();
  final _probationEndDate = TextEditingController();
  final _attendanceCode = TextEditingController();
  final _bankName = TextEditingController();
  final _bankBranch = TextEditingController();
  final _bankAccountHolder = TextEditingController();
  final _bankAccountNumber = TextEditingController();
  final _bankIban = TextEditingController();
  final _bankSwiftCode = TextEditingController();
  final _nssfNumber = TextEditingController();
  final _nssfRegistrationDate = TextEditingController();
  final _nssfStoppedDate = TextEditingController();
  final _taxIdentifier = TextEditingController();
  final _taxExemptionReference = TextEditingController();
  final _taxEligibleChildren = TextEditingController(text: '0');
  final _taxOpeningAsOf = TextEditingController();
  final _taxOpeningIncome = TextEditingController(text: '0');
  final _taxOpeningWithheld = TextEditingController(text: '0');
  final _taxOpeningDailyDays = TextEditingController(text: '0');
  final _phone = TextEditingController();
  final _email = TextEditingController();
  final _nationality = TextEditingController();
  final _address = TextEditingController();
  final _dependents = TextEditingController(text: '0');
  final _familyMembers = <_FamilyMemberDraft>[];
  final _emergencyContacts = <_EmergencyContactDraft>[];
  final _education = <_EducationDraft>[];
  final _workExperience = <_WorkExperienceDraft>[];
  DateTime _hireDate = DateTime.now();
  DateTime? _birthDate;
  String _marital = '';
  String _incomeTaxMethod = '';
  bool _incomeTaxPrimaryEmployer = false;
  bool _incomeTaxDependentSpouse = false;
  String? _branchId;
  String? _organizationUnitId;
  String _employmentType = '';
  String _attendanceMethod = 'not_tracked';
  String? _jobTitleId;
  late DateTime _jobTitleEffectiveFrom;
  bool _jobTitleDateEdited = false;
  String? _gradeId;
  late DateTime _gradeEffectiveFrom;
  bool _gradeDateEdited = false;
  String? _managedEmploymentTypeId;
  late DateTime _employmentTypeEffectiveFrom;
  bool _employmentTypeDateEdited = false;

  @override
  void initState() {
    super.initState();
    final employee = widget.employee;
    final personal = employee?.personal;
    if (employee != null) {
      _number.text = employee.employeeNo;
      _hireDate = DateTime.parse(employee.hireDate);
      _branchId = employee.branchId;
      _organizationUnitId = employee.organizationUnitId;
      final assignedTitleId = employee.jobTitleAssignment?.jobTitleId;
      _jobTitleId = widget.jobTitles.any(
        (title) => title.id == assignedTitleId && !title.archived,
      )
          ? assignedTitleId
          : null;
      _jobTitleEffectiveFrom = DateTime.tryParse(
            employee.jobTitleAssignment?.effectiveFrom ?? '',
          ) ??
          _hireDate;
      final assignedGradeId = employee.gradeAssignment?.gradeId;
      _gradeId = widget.grades.any(
        (grade) => grade.id == assignedGradeId && !grade.archived,
      )
          ? assignedGradeId
          : null;
      _gradeEffectiveFrom = DateTime.tryParse(
            employee.gradeAssignment?.effectiveFrom ?? '',
          ) ??
          _hireDate;
      final assignedEmploymentTypeId =
          employee.employmentTypeAssignment?.employmentTypeId;
      _managedEmploymentTypeId = widget.employmentTypes.any(
        (type) => type.id == assignedEmploymentTypeId && !type.archived,
      )
          ? assignedEmploymentTypeId
          : null;
      _employmentTypeEffectiveFrom = DateTime.tryParse(
            employee.employmentTypeAssignment?.effectiveFrom ?? '',
          ) ??
          _hireDate;
    } else {
      if (!widget.allowNoBranch && widget.branches.isNotEmpty) {
        _branchId = widget.branches.first.id;
      }
      _jobTitleEffectiveFrom = _hireDate;
      _gradeEffectiveFrom = _hireDate;
      _employmentTypeEffectiveFrom = _hireDate;
    }
    if (personal != null) {
      _nameAr.text = personal['name_ar'] as String? ?? '';
      _nameEn.text = personal['name_en'] as String? ?? '';
      _nameFr.text = personal['name_fr'] as String? ?? '';
      _identityNumber.text = personal['identity_number'] as String? ?? '';
      _passportNumber.text = personal['passport_number'] as String? ?? '';
      _jobTitle.text = personal['job_title'] as String? ?? '';
      _employmentType = personal['employment_type'] as String? ?? '';
      _workLocation.text = personal['work_location'] as String? ?? '';
      _probationEndDate.text = personal['probation_end_date'] as String? ?? '';
      _attendanceCode.text = personal['attendance_code'] as String? ?? '';
      _attendanceMethod =
          personal['attendance_method'] as String? ?? 'not_tracked';
      _bankName.text = personal['bank_name'] as String? ?? '';
      _bankBranch.text = personal['bank_branch'] as String? ?? '';
      _bankAccountHolder.text =
          personal['bank_account_holder'] as String? ?? '';
      _bankAccountNumber.text =
          personal['bank_account_number'] as String? ?? '';
      _bankIban.text = personal['bank_iban'] as String? ?? '';
      _bankSwiftCode.text = personal['bank_swift_code'] as String? ?? '';
      _nssfNumber.text = personal['nssf_number'] as String? ?? '';
      _nssfRegistrationDate.text =
          personal['nssf_registration_date'] as String? ?? '';
      _nssfStoppedDate.text = personal['nssf_stopped_date'] as String? ?? '';
      _taxIdentifier.text = personal['tax_identifier'] as String? ?? '';
      _taxExemptionReference.text =
          personal['tax_exemption_reference'] as String? ?? '';
      _taxOpeningAsOf.text =
          personal['income_tax_opening_as_of'] as String? ?? '';
      _taxOpeningIncome.text =
          personal['income_tax_opening_taxable_income_lbp'] as String? ?? '0';
      _taxOpeningWithheld.text =
          personal['income_tax_opening_withheld_lbp'] as String? ?? '0';
      _taxOpeningDailyDays.text =
          '${personal['income_tax_opening_daily_work_days'] ?? 0}';
      _incomeTaxMethod = personal['income_tax_method'] as String? ?? '';
      _incomeTaxPrimaryEmployer =
          personal['income_tax_primary_employer'] == true;
      _incomeTaxDependentSpouse =
          personal['income_tax_dependent_spouse'] == true;
      _taxEligibleChildren.text =
          '${personal['income_tax_eligible_children'] ?? 0}';
      _phone.text = personal['phone'] as String? ?? '';
      _email.text = personal['email'] as String? ?? '';
      _nationality.text = personal['nationality'] as String? ?? '';
      _address.text = personal['address'] as String? ?? '';
      _dependents.text = '${personal['dependents'] ?? 0}';
      _marital = personal['marital_status'] as String? ?? '';
      final familyMembers = personal['family_members'];
      if (familyMembers is List) {
        for (final row in familyMembers.whereType<Map>()) {
          final draft = _FamilyMemberDraft();
          draft.name.text = row['name'] as String? ?? '';
          draft.relationship.text = row['relationship'] as String? ?? '';
          draft.dependent = row['dependent'] == true;
          if (!draft.isBlank) _familyMembers.add(draft);
        }
      }
      final emergencyContacts = personal['emergency_contacts'];
      if (emergencyContacts is List) {
        for (final row in emergencyContacts.whereType<Map>()) {
          final draft = _EmergencyContactDraft();
          draft.name.text = row['name'] as String? ?? '';
          draft.relationship.text = row['relationship'] as String? ?? '';
          draft.phone.text = row['phone'] as String? ?? '';
          if (!draft.isBlank) _emergencyContacts.add(draft);
        }
      }
      final education = personal['education'];
      if (education is List) {
        for (final row in education.whereType<Map>()) {
          final draft = _EducationDraft();
          draft.institution.text = row['institution'] as String? ?? '';
          draft.degree.text = row['degree'] as String? ?? '';
          draft.fieldOfStudy.text = row['field_of_study'] as String? ?? '';
          draft.graduationYear.text = row['graduation_year'] as String? ?? '';
          if (!draft.isBlank) _education.add(draft);
        }
      }
      final workExperience = personal['work_experience'];
      if (workExperience is List) {
        for (final row in workExperience.whereType<Map>()) {
          final draft = _WorkExperienceDraft();
          draft.employer.text = row['employer'] as String? ?? '';
          draft.jobTitle.text = row['job_title'] as String? ?? '';
          draft.startDate.text = row['start_date'] as String? ?? '';
          draft.endDate.text = row['end_date'] as String? ?? '';
          draft.description.text = row['description'] as String? ?? '';
          if (!draft.isBlank) _workExperience.add(draft);
        }
      }
      final birthDate = personal['birth_date'] as String? ?? '';
      _birthDate = DateTime.tryParse(birthDate);
    }
  }

  String _nssfStatusLabel() {
    if (_nssfNumber.text.trim().isEmpty) {
      return _t(context, 'غير مسجّل', 'Not registered', 'Non inscrit');
    }
    final stopped = DateTime.tryParse(_nssfStoppedDate.text.trim());
    if (stopped != null &&
        !DateUtils.dateOnly(
          stopped,
        ).isAfter(DateUtils.dateOnly(DateTime.now()))) {
      return _t(context, 'موقوف', 'Stopped', 'Arrêté');
    }
    return _t(context, 'نشط', 'Active', 'Actif');
  }

  @override
  void dispose() {
    for (final controller in [
      _number,
      _nameAr,
      _nameEn,
      _nameFr,
      _identityNumber,
      _passportNumber,
      _jobTitle,
      _workLocation,
      _probationEndDate,
      _attendanceCode,
      _bankName,
      _bankBranch,
      _bankAccountHolder,
      _bankAccountNumber,
      _bankIban,
      _bankSwiftCode,
      _nssfNumber,
      _nssfRegistrationDate,
      _nssfStoppedDate,
      _taxIdentifier,
      _taxExemptionReference,
      _taxEligibleChildren,
      _taxOpeningAsOf,
      _taxOpeningIncome,
      _taxOpeningWithheld,
      _taxOpeningDailyDays,
      _phone,
      _email,
      _nationality,
      _address,
      _dependents,
    ]) {
      controller.dispose();
    }
    for (final member in _familyMembers) {
      member.dispose();
    }
    for (final contact in _emergencyContacts) {
      contact.dispose();
    }
    for (final record in _education) {
      record.dispose();
    }
    for (final record in _workExperience) {
      record.dispose();
    }
    super.dispose();
  }

  String? _requiredWhenStarted(String? value, bool started) =>
      started && (value == null || value.trim().isEmpty)
      ? _t(context, 'هذا الحقل مطلوب', 'This field is required', 'Champ requis')
      : null;

  String _date(DateTime? value) => value == null
      ? ''
      : '${value.year.toString().padLeft(4, '0')}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';

  Future<void> _pickDate({required bool birth}) async {
    final current = birth ? _birthDate : _hireDate;
    final picked = await showDatePicker(
      context: context,
      initialDate: current ?? DateTime.now(),
      firstDate: DateTime(1920),
      lastDate: DateTime.now(),
    );
    if (picked != null) {
      setState(() {
        if (birth) {
          _birthDate = picked;
        } else {
          _hireDate = picked;
          if (widget.employee == null && !_jobTitleDateEdited) {
            _jobTitleEffectiveFrom = picked;
          }
          if (widget.employee == null && !_gradeDateEdited) {
            _gradeEffectiveFrom = picked;
          }
          if (widget.employee == null && !_employmentTypeDateEdited) {
            _employmentTypeEffectiveFrom = picked;
          }
        }
      });
    }
  }

  String _jobTitleDate(DateTime value) => _date(value);

  Future<void> _pickJobTitleEffectiveDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _jobTitleEffectiveFrom,
      firstDate: DateTime(1920),
      lastDate: DateTime(2100),
    );
    if (picked != null && mounted) {
      setState(() {
        _jobTitleEffectiveFrom = picked;
        _jobTitleDateEdited = true;
      });
    }
  }

  String _gradeDate(DateTime value) => _date(value);

  Future<void> _pickGradeEffectiveDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _gradeEffectiveFrom,
      firstDate: DateTime(1920),
      lastDate: DateTime(2100),
    );
    if (picked != null && mounted) {
      setState(() {
        _gradeEffectiveFrom = picked;
        _gradeDateEdited = true;
      });
    }
  }

  String _employmentTypeDate(DateTime value) => _date(value);

  Future<void> _pickEmploymentTypeEffectiveDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _employmentTypeEffectiveFrom,
      firstDate: DateTime(1920),
      lastDate: DateTime(2100),
    );
    if (picked != null && mounted) {
      setState(() {
        _employmentTypeEffectiveFrom = picked;
        _employmentTypeDateEdited = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppLocalizations.of(context)!;
    final locale = Localizations.localeOf(context).languageCode;
    final compatibleUnits = widget.organizationUnits
        .where((unit) => unit.branchId == null || unit.branchId == _branchId)
        .toList();
    return AlertDialog(
      title: Text(
        widget.employee == null
            ? _t(
                context,
                'ملف موظف جديد',
                'New employee file',
                'Nouveau dossier salarié',
              )
            : _t(
                context,
                'تعديل ملف الموظف',
                'Edit employee file',
                'Modifier le dossier salarié',
              ),
      ),
      content: SizedBox(
        width: 640,
        child: Form(
          key: _form,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  key: const ValueKey('employee-number'),
                  controller: _number,
                  textCapitalization: TextCapitalization.characters,
                  decoration: InputDecoration(
                    labelText: _t(
                      context,
                      'الرقم الوظيفي (اختياري للتوليد التلقائي)',
                      'Employee number (leave blank for automatic)',
                      'Matricule (laisser vide pour attribution automatique)',
                    ),
                  ),
                ),
                TextFormField(
                  key: const ValueKey('employee-name-ar'),
                  controller: _nameAr,
                  textDirection: TextDirection.rtl,
                  decoration: InputDecoration(
                    labelText: _t(
                      context,
                      'الاسم الكامل بالعربية *',
                      'Full name in Arabic *',
                      'Nom complet en arabe *',
                    ),
                  ),
                  validator: (value) => value == null || value.trim().isEmpty
                      ? s.requiredField
                      : null,
                ),
                TextFormField(
                  key: const ValueKey('employee-name-en'),
                  controller: _nameEn,
                  decoration: InputDecoration(
                    labelText: _t(
                      context,
                      'الاسم بالإنجليزية',
                      'Name in English',
                      'Nom en anglais',
                    ),
                  ),
                ),
                TextFormField(
                  key: const ValueKey('employee-name-fr'),
                  controller: _nameFr,
                  decoration: InputDecoration(
                    labelText: _t(
                      context,
                      'الاسم بالفرنسية',
                      'Name in French',
                      'Nom en français',
                    ),
                  ),
                ),
                TextFormField(
                  key: const ValueKey('employee-national-id'),
                  controller: _identityNumber,
                  decoration: InputDecoration(
                    labelText: _t(
                      context,
                      'رقم الهوية الشخصية',
                      'National identity number',
                      'Numéro d’identité nationale',
                    ),
                  ),
                ),
                TextFormField(
                  key: const ValueKey('employee-passport-number'),
                  controller: _passportNumber,
                  textCapitalization: TextCapitalization.characters,
                  decoration: InputDecoration(
                    labelText: _t(
                      context,
                      'رقم جواز السفر',
                      'Passport number',
                      'Numéro de passeport',
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    _t(
                      context,
                      'تاريخ التوظيف',
                      'Hire date',
                      'Date d’embauche',
                    ),
                  ),
                  subtitle: Text(
                    _date(_hireDate),
                    textDirection: TextDirection.ltr,
                  ),
                  trailing: IconButton(
                    onPressed: () => _pickDate(birth: false),
                    icon: const Icon(Icons.calendar_month),
                  ),
                ),
                if (widget.branches.isNotEmpty)
                  DropdownButtonFormField<String>(
                    key: const ValueKey('employee-branch'),
                    initialValue: _branchId ?? '',
                    decoration: InputDecoration(
                      labelText: _t(context, 'الفرع', 'Branch', 'Succursale'),
                    ),
                    items: [
                      if (widget.allowNoBranch)
                        DropdownMenuItem(
                          value: '',
                          child: Text(
                            _t(
                              context,
                              'من دون فرع',
                              'No branch',
                              'Sans succursale',
                            ),
                          ),
                        ),
                      for (final branch in widget.branches)
                        DropdownMenuItem(
                          value: branch.id,
                          child: Text(
                            '${branch.names[locale] ?? branch.names['en'] ?? branch.code} · ${branch.code}',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: (value) => setState(() {
                      _branchId = value == null || value.isEmpty ? null : value;
                      if (!widget.organizationUnits.any(
                        (unit) =>
                            unit.id == _organizationUnitId &&
                            (unit.branchId == null ||
                                unit.branchId == _branchId),
                      )) {
                        _organizationUnitId = null;
                      }
                    }),
                  ),
                if (compatibleUnits.isNotEmpty)
                  DropdownButtonFormField<String>(
                    key: const ValueKey('employee-organization-unit'),
                    initialValue: _organizationUnitId ?? '',
                    decoration: InputDecoration(
                      labelText: _t(
                        context,
                        'القسم أو الوحدة',
                        'Department or unit',
                        'Service ou unité',
                      ),
                    ),
                    items: [
                      DropdownMenuItem(
                        value: '',
                        child: Text(
                          _t(context, 'من دون قسم', 'No unit', 'Sans unité'),
                        ),
                      ),
                      for (final unit in compatibleUnits)
                        DropdownMenuItem(
                          value: unit.id,
                          child: Text(
                            '${unit.names[locale] ?? unit.names['en'] ?? unit.code} · ${unit.code}',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: (value) => setState(
                      () => _organizationUnitId = value == null || value.isEmpty
                          ? null
                          : value,
                    ),
                  ),
                const Divider(height: 32),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Text(
                    _t(
                      context,
                      'معلومات التوظيف',
                      'Employment information',
                      'Informations sur l’emploi',
                    ),
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
                TextFormField(
                  key: const ValueKey('employee-job-title'),
                  controller: _jobTitle,
                  decoration: InputDecoration(
                    labelText: _t(
                      context,
                      'المسمّى الوظيفي',
                      'Job title',
                      'Intitulé du poste',
                    ),
                  ),
                ),
                if (_jobTitle.text.trim().isNotEmpty &&
                    widget.employee?.jobTitleAssignment == null)
                  Padding(
                    padding: const EdgeInsetsDirectional.only(top: 4, bottom: 8),
                    child: Text(
                      _t(
                        context,
                        'المسمّى القديم محفوظ كما هو حتى يتم تعيين مسمّى مُدار.',
                        'Legacy title is retained until a managed title is assigned.',
                        'L’ancien intitulé est conservé jusqu’à l’attribution d’un poste géré.',
                      ),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                if (widget.canManageJobTitles) ...[
                  DropdownButtonFormField<String>(
                    key: const ValueKey('employee-managed-job-title'),
                    initialValue: _jobTitleId ?? '',
                    decoration: InputDecoration(
                      labelText: _t(
                        context,
                        'المسمّى الوظيفي المُدار',
                        'Managed job title',
                        'Poste géré',
                      ),
                    ),
                    items: [
                      DropdownMenuItem(
                        value: '',
                        child: Text(
                          _t(
                            context,
                            'من دون تغيير',
                            'No change',
                            'Sans changement',
                          ),
                        ),
                      ),
                      for (final title in widget.jobTitles.where(
                        (title) => !title.archived,
                      ))
                        DropdownMenuItem(
                          value: title.id,
                          child: Text('${title.name(locale)} · ${title.code}'),
                        ),
                    ],
                    onChanged: (value) => setState(() {
                      final next = value == null || value.isEmpty
                          ? null
                          : value;
                      if (next != null) {
                        final current = widget.employee?.jobTitleAssignment;
                        _jobTitleEffectiveFrom = next == current?.jobTitleId
                            ? DateTime.tryParse(current!.effectiveFrom) ??
                                  DateUtils.dateOnly(DateTime.now())
                            : DateUtils.dateOnly(DateTime.now());
                        _jobTitleDateEdited = false;
                      }
                      _jobTitleId = next;
                    }),
                  ),
                  const SizedBox(height: 8),
                  ListTile(
                    key: const ValueKey('employee-job-title-effective-date'),
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      _t(
                        context,
                        'تاريخ سريان المسمّى المُدار',
                        'Managed title effective date',
                        'Date d’effet du poste géré',
                      ),
                    ),
                    subtitle: Text(_jobTitleDate(_jobTitleEffectiveFrom)),
                    trailing: IconButton(
                      tooltip: _t(
                        context,
                        'اختيار التاريخ',
                        'Choose date',
                        'Choisir la date',
                      ),
                      onPressed: _pickJobTitleEffectiveDate,
                      icon: const Icon(Icons.calendar_month),
                    ),
                  ),
                ],
                if (widget.jobTitleAssignments.isNotEmpty)
                  Padding(
                    padding: const EdgeInsetsDirectional.only(top: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          _t(
                            context,
                            'سجل المسميات المُدارة',
                            'Managed title history',
                            'Historique des postes gérés',
                          ),
                          style: Theme.of(context).textTheme.labelLarge,
                        ),
                        for (final assignment in widget.jobTitleAssignments)
                          Text(
                            '${assignment.name(locale)} · ${assignment.effectiveFrom}',
                            textDirection: TextDirection.ltr,
                          ),
                      ],
                    ),
                  ),
                if (widget.canManageGrades) ...[
                  DropdownButtonFormField<String>(
                    key: const ValueKey('employee-managed-grade'),
                    initialValue: _gradeId ?? '',
                    decoration: InputDecoration(
                      labelText: _t(
                        context,
                        'الدرجة الوظيفية المُدارة',
                        'Managed grade',
                        'Grade géré',
                      ),
                    ),
                    items: [
                      DropdownMenuItem(
                        value: '',
                        child: Text(
                          _t(
                            context,
                            'من دون تغيير',
                            'No change',
                            'Sans changement',
                          ),
                        ),
                      ),
                      for (final grade in widget.grades.where(
                        (grade) => !grade.archived,
                      ))
                        DropdownMenuItem(
                          value: grade.id,
                          child: Text('${grade.name(locale)} · ${grade.code}'),
                        ),
                    ],
                    onChanged: (value) => setState(() {
                      final next = value == null || value.isEmpty
                          ? null
                          : value;
                      if (next != null) {
                        final current = widget.employee?.gradeAssignment;
                        _gradeEffectiveFrom = next == current?.gradeId
                            ? DateTime.tryParse(current!.effectiveFrom) ??
                                  DateUtils.dateOnly(DateTime.now())
                            : DateUtils.dateOnly(DateTime.now());
                        _gradeDateEdited = false;
                      }
                      _gradeId = next;
                    }),
                  ),
                  const SizedBox(height: 8),
                  ListTile(
                    key: const ValueKey('employee-grade-effective-date'),
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      _t(
                        context,
                        'تاريخ سريان الدرجة',
                        'Grade effective date',
                        'Date d’effet du grade',
                      ),
                    ),
                    subtitle: Text(_gradeDate(_gradeEffectiveFrom)),
                    trailing: IconButton(
                      tooltip: _t(
                        context,
                        'اختيار التاريخ',
                        'Choose date',
                        'Choisir la date',
                      ),
                      onPressed: _pickGradeEffectiveDate,
                      icon: const Icon(Icons.calendar_month),
                    ),
                  ),
                ],
                if (widget.gradeAssignments.isNotEmpty)
                  Padding(
                    padding: const EdgeInsetsDirectional.only(top: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          _t(
                            context,
                            'سجل الدرجات',
                            'Grade history',
                            'Historique des grades',
                          ),
                          style: Theme.of(context).textTheme.labelLarge,
                        ),
                        for (final assignment in widget.gradeAssignments)
                          Text(
                            '${assignment.name(locale)} · ${assignment.effectiveFrom}',
                            textDirection: TextDirection.ltr,
                          ),
                      ],
                    ),
                  ),
                DropdownButtonFormField<String>(
                  key: const ValueKey('employee-employment-type'),
                  initialValue: _employmentType,
                  decoration: InputDecoration(
                    labelText: _t(
                      context,
                      'نوع التوظيف',
                      'Employment type',
                      'Type d’emploi',
                    ),
                  ),
                  items: [
                    DropdownMenuItem(
                      value: '',
                      child: Text(
                        _t(context, 'غير محدد', 'Not specified', 'Non précisé'),
                      ),
                    ),
                    DropdownMenuItem(
                      value: 'full_time',
                      child: Text(
                        _t(context, 'دوام كامل', 'Full-time', 'Temps plein'),
                      ),
                    ),
                    DropdownMenuItem(
                      value: 'part_time',
                      child: Text(
                        _t(context, 'دوام جزئي', 'Part-time', 'Temps partiel'),
                      ),
                    ),
                    DropdownMenuItem(
                      value: 'fixed_term',
                      child: Text(
                        _t(
                          context,
                          'محدّد المدة',
                          'Fixed-term',
                          'À durée déterminée',
                        ),
                      ),
                    ),
                    DropdownMenuItem(
                      value: 'temporary',
                      child: Text(
                        _t(context, 'مؤقت', 'Temporary', 'Temporaire'),
                      ),
                    ),
                    DropdownMenuItem(
                      value: 'contractor',
                      child: Text(
                        _t(context, 'متعاقد', 'Contractor', 'Contractuel'),
                      ),
                    ),
                  ],
                  onChanged: (value) =>
                      setState(() => _employmentType = value ?? ''),
                ),
                if (_employmentType.isNotEmpty)
                  Padding(
                    padding: const EdgeInsetsDirectional.only(top: 4, bottom: 8),
                    child: Text(
                      _t(
                        context,
                        'قيمة نوع التوظيف القديمة محفوظة بشكل منفصل عن النوع المُدار.',
                        'The legacy employment type remains stored separately from the managed type.',
                        'L’ancien type d’emploi reste enregistré séparément du type géré.',
                      ),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                if (widget.canManageEmploymentTypes) ...[
                  DropdownButtonFormField<String>(
                    key: const ValueKey('employee-managed-employment-type'),
                    initialValue: _managedEmploymentTypeId ?? '',
                    decoration: InputDecoration(
                      labelText: _t(
                        context,
                        'نوع التوظيف المُدار',
                        'Managed employment type',
                        'Type d’emploi géré',
                      ),
                    ),
                    items: [
                      DropdownMenuItem(
                        value: '',
                        child: Text(
                          _t(
                            context,
                            'من دون تغيير',
                            'No change',
                            'Sans changement',
                          ),
                        ),
                      ),
                      for (final type in widget.employmentTypes.where(
                        (type) => !type.archived,
                      ))
                        DropdownMenuItem(
                          value: type.id,
                          child: Text(
                            '${type.name(locale)} · ${_employmentClassificationLabel(context, type.classification)} · ${type.code}',
                          ),
                        ),
                    ],
                    onChanged: (value) => setState(() {
                      final next = value == null || value.isEmpty
                          ? null
                          : value;
                      if (next != null) {
                        final current =
                            widget.employee?.employmentTypeAssignment;
                        _employmentTypeEffectiveFrom =
                            next == current?.employmentTypeId
                            ? DateTime.tryParse(current!.effectiveFrom) ??
                                  DateUtils.dateOnly(DateTime.now())
                            : DateUtils.dateOnly(DateTime.now());
                        _employmentTypeDateEdited = false;
                      }
                      _managedEmploymentTypeId = next;
                    }),
                  ),
                  const SizedBox(height: 8),
                  ListTile(
                    key: const ValueKey(
                      'employee-employment-type-effective-date',
                    ),
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      _t(
                        context,
                        'تاريخ سريان نوع التوظيف المُدار',
                        'Managed employment type effective date',
                        'Date d’effet du type d’emploi géré',
                      ),
                    ),
                    subtitle: Text(
                      _employmentTypeDate(_employmentTypeEffectiveFrom),
                    ),
                    trailing: IconButton(
                      tooltip: _t(
                        context,
                        'اختيار التاريخ',
                        'Choose date',
                        'Choisir la date',
                      ),
                      onPressed: _pickEmploymentTypeEffectiveDate,
                      icon: const Icon(Icons.calendar_month),
                    ),
                  ),
                ],
                if (widget.employmentTypeAssignments.isNotEmpty)
                  Padding(
                    padding: const EdgeInsetsDirectional.only(top: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          _t(
                            context,
                            'سجل أنواع التوظيف',
                            'Employment type history',
                            'Historique des types d’emploi',
                          ),
                          style: Theme.of(context).textTheme.labelLarge,
                        ),
                        for (final assignment
                            in widget.employmentTypeAssignments)
                          Text(
                            '${assignment.name(locale)} · ${_employmentClassificationLabel(context, assignment.classification)} · ${assignment.effectiveFrom}',
                            textDirection: TextDirection.ltr,
                          ),
                      ],
                    ),
                  ),
                TextFormField(
                  key: const ValueKey('employee-work-location'),
                  controller: _workLocation,
                  decoration: InputDecoration(
                    labelText: _t(
                      context,
                      'موقع العمل',
                      'Work location',
                      'Lieu de travail',
                    ),
                  ),
                ),
                TextFormField(
                  key: const ValueKey('employee-probation-end-date'),
                  controller: _probationEndDate,
                  keyboardType: TextInputType.datetime,
                  decoration: InputDecoration(
                    labelText: _t(
                      context,
                      'نهاية فترة التجربة (اختياري · YYYY-MM-DD)',
                      'Probation end date (optional · YYYY-MM-DD)',
                      'Fin de période d’essai (facultatif · AAAA-MM-JJ)',
                    ),
                  ),
                ),
                const Divider(height: 32),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Text(
                    _t(
                      context,
                      'معلومات الحضور',
                      'Attendance information',
                      'Informations de présence',
                    ),
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
                TextFormField(
                  key: const ValueKey('employee-attendance-code'),
                  controller: _attendanceCode,
                  decoration: InputDecoration(
                    labelText: _t(
                      context,
                      'رمز الحضور أو البطاقة',
                      'Attendance or badge code',
                      'Code de présence ou badge',
                    ),
                  ),
                ),
                DropdownButtonFormField<String>(
                  key: const ValueKey('employee-attendance-method'),
                  initialValue: _attendanceMethod,
                  decoration: InputDecoration(
                    labelText: _t(
                      context,
                      'طريقة تسجيل الحضور',
                      'Attendance method',
                      'Méthode de pointage',
                    ),
                  ),
                  items: [
                    DropdownMenuItem(
                      value: 'not_tracked',
                      child: Text(
                        _t(context, 'غير مفعّل', 'Not tracked', 'Non suivi'),
                      ),
                    ),
                    DropdownMenuItem(
                      value: 'device',
                      child: Text(
                        _t(
                          context,
                          'جهاز حضور',
                          'Attendance device',
                          'Terminal de pointage',
                        ),
                      ),
                    ),
                    DropdownMenuItem(
                      value: 'mobile',
                      child: Text(
                        _t(
                          context,
                          'تطبيق الهاتف',
                          'Mobile app',
                          'Application mobile',
                        ),
                      ),
                    ),
                    DropdownMenuItem(
                      value: 'manual',
                      child: Text(
                        _t(
                          context,
                          'إدخال يدوي',
                          'Manual entry',
                          'Saisie manuelle',
                        ),
                      ),
                    ),
                  ],
                  onChanged: (value) => setState(
                    () => _attendanceMethod = value ?? 'not_tracked',
                  ),
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    _t(
                      context,
                      'تاريخ الميلاد',
                      'Date of birth',
                      'Date de naissance',
                    ),
                  ),
                  subtitle: Text(
                    _birthDate == null
                        ? _t(context, 'اختياري', 'Optional', 'Facultatif')
                        : _date(_birthDate),
                    textDirection: TextDirection.ltr,
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_birthDate != null)
                        IconButton(
                          onPressed: () => setState(() => _birthDate = null),
                          icon: const Icon(Icons.clear),
                        ),
                      IconButton(
                        onPressed: () => _pickDate(birth: true),
                        icon: const Icon(Icons.calendar_month),
                      ),
                    ],
                  ),
                ),
                TextFormField(
                  controller: _nationality,
                  decoration: InputDecoration(
                    labelText: _t(
                      context,
                      'الجنسية',
                      'Nationality',
                      'Nationalité',
                    ),
                  ),
                ),
                DropdownButtonFormField<String>(
                  initialValue: _marital,
                  decoration: InputDecoration(
                    labelText: _t(
                      context,
                      'الحالة الاجتماعية',
                      'Marital status',
                      'Situation familiale',
                    ),
                  ),
                  items:
                      [
                            (
                              '',
                              _t(
                                context,
                                'غير محدد',
                                'Not specified',
                                'Non précisée',
                              ),
                            ),
                            (
                              'single',
                              _t(
                                context,
                                'أعزب/عزباء',
                                'Single',
                                'Célibataire',
                              ),
                            ),
                            (
                              'married',
                              _t(context, 'متزوج/ة', 'Married', 'Marié(e)'),
                            ),
                            (
                              'divorced',
                              _t(context, 'مطلق/ة', 'Divorced', 'Divorcé(e)'),
                            ),
                            (
                              'widowed',
                              _t(context, 'أرمل/ة', 'Widowed', 'Veuf/veuve'),
                            ),
                          ]
                          .map(
                            (entry) => DropdownMenuItem(
                              value: entry.$1,
                              child: Text(entry.$2),
                            ),
                          )
                          .toList(),
                  onChanged: (value) => setState(() => _marital = value ?? ''),
                ),
                TextFormField(
                  controller: _dependents,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: _t(
                      context,
                      'عدد المعالين',
                      'Dependents',
                      'Personnes à charge',
                    ),
                  ),
                  validator: (value) {
                    final n = int.tryParse(value ?? '');
                    return n == null || n < 0 || n > 30
                        ? _t(
                            context,
                            'أدخل رقماً من 0 إلى 30',
                            'Enter a number from 0 to 30',
                            'Saisissez un nombre de 0 à 30',
                          )
                        : null;
                  },
                ),
                const Divider(height: 32),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Text(
                    _t(
                      context,
                      'معلومات العائلة',
                      'Family information',
                      'Informations familiales',
                    ),
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
                for (var i = 0; i < _familyMembers.length; i++)
                  Card(
                    key: ValueKey('employee-family-card-$i'),
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        children: [
                          Align(
                            alignment: AlignmentDirectional.centerEnd,
                            child: IconButton(
                              key: ValueKey('employee-remove-family-$i'),
                              tooltip: _t(
                                context,
                                'حذف فرد العائلة',
                                'Remove family member',
                                'Retirer ce proche',
                              ),
                              onPressed: () {
                                final member = _familyMembers.removeAt(i);
                                member.dispose();
                                setState(() {});
                              },
                              icon: const Icon(Icons.delete_outline),
                            ),
                          ),
                          TextFormField(
                            key: ValueKey('employee-family-name-$i'),
                            controller: _familyMembers[i].name,
                            decoration: InputDecoration(
                              labelText: _t(
                                context,
                                'اسم فرد العائلة',
                                'Family member name',
                                'Nom du proche',
                              ),
                            ),
                            validator: (value) => _requiredWhenStarted(
                              value,
                              !_familyMembers[i].isBlank,
                            ),
                          ),
                          TextFormField(
                            key: ValueKey('employee-family-relationship-$i'),
                            controller: _familyMembers[i].relationship,
                            decoration: InputDecoration(
                              labelText: _t(
                                context,
                                'صلة القرابة',
                                'Relationship',
                                'Lien de parenté',
                              ),
                            ),
                            validator: (value) => _requiredWhenStarted(
                              value,
                              !_familyMembers[i].isBlank,
                            ),
                          ),
                          SwitchListTile(
                            key: ValueKey('employee-family-dependent-$i'),
                            contentPadding: EdgeInsets.zero,
                            title: Text(
                              _t(
                                context,
                                'يُحتسب من المعالين',
                                'Count as a dependent',
                                'À compter comme personne à charge',
                              ),
                            ),
                            value: _familyMembers[i].dependent,
                            onChanged: (value) => setState(
                              () => _familyMembers[i].dependent = value,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                if (_familyMembers.length < 30)
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: OutlinedButton.icon(
                      key: const ValueKey('employee-add-family-member'),
                      onPressed: () => setState(
                        () => _familyMembers.add(_FamilyMemberDraft()),
                      ),
                      icon: const Icon(Icons.person_add_alt_1),
                      label: Text(
                        _t(
                          context,
                          'إضافة فرد من العائلة',
                          'Add family member',
                          'Ajouter un proche',
                        ),
                      ),
                    ),
                  ),
                const Divider(height: 32),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Text(
                    _t(context, 'التعليم', 'Education', 'Formation'),
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
                for (var i = 0; i < _education.length; i++)
                  Card(
                    key: ValueKey('employee-education-card-$i'),
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        children: [
                          Align(
                            alignment: AlignmentDirectional.centerEnd,
                            child: IconButton(
                              key: ValueKey('employee-remove-education-$i'),
                              tooltip: _t(
                                context,
                                'حذف شهادة',
                                'Remove education',
                                'Supprimer cette formation',
                              ),
                              onPressed: () {
                                final record = _education.removeAt(i);
                                record.dispose();
                                setState(() {});
                              },
                              icon: const Icon(Icons.delete_outline),
                            ),
                          ),
                          TextFormField(
                            key: ValueKey('employee-education-institution-$i'),
                            controller: _education[i].institution,
                            decoration: InputDecoration(
                              labelText: _t(
                                context,
                                'المؤسسة التعليمية',
                                'Institution',
                                'Établissement',
                              ),
                            ),
                            validator: (value) => _requiredWhenStarted(
                              value,
                              !_education[i].isBlank,
                            ),
                          ),
                          TextFormField(
                            key: ValueKey('employee-education-degree-$i'),
                            controller: _education[i].degree,
                            decoration: InputDecoration(
                              labelText: _t(
                                context,
                                'الشهادة أو الدرجة',
                                'Degree or qualification',
                                'Diplôme ou qualification',
                              ),
                            ),
                            validator: (value) => _requiredWhenStarted(
                              value,
                              !_education[i].isBlank,
                            ),
                          ),
                          TextFormField(
                            key: ValueKey('employee-education-field-$i'),
                            controller: _education[i].fieldOfStudy,
                            decoration: InputDecoration(
                              labelText: _t(
                                context,
                                'مجال الدراسة (اختياري)',
                                'Field of study (optional)',
                                'Domaine d’études (facultatif)',
                              ),
                            ),
                          ),
                          TextFormField(
                            key: ValueKey('employee-education-year-$i'),
                            controller: _education[i].graduationYear,
                            keyboardType: TextInputType.number,
                            decoration: InputDecoration(
                              labelText: _t(
                                context,
                                'سنة التخرّج (اختياري)',
                                'Graduation year (optional)',
                                'Année d’obtention (facultatif)',
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                if (_education.length < 20)
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: OutlinedButton.icon(
                      key: const ValueKey('employee-add-education'),
                      onPressed: () =>
                          setState(() => _education.add(_EducationDraft())),
                      icon: const Icon(Icons.school_outlined),
                      label: Text(
                        _t(
                          context,
                          'إضافة شهادة أو دراسة',
                          'Add education',
                          'Ajouter une formation',
                        ),
                      ),
                    ),
                  ),
                const Divider(height: 32),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Text(
                    _t(
                      context,
                      'الخبرة المهنية السابقة',
                      'Work experience',
                      'Expérience professionnelle',
                    ),
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
                for (var i = 0; i < _workExperience.length; i++)
                  Card(
                    key: ValueKey('employee-work-experience-card-$i'),
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        children: [
                          Align(
                            alignment: AlignmentDirectional.centerEnd,
                            child: IconButton(
                              key: ValueKey(
                                'employee-remove-work-experience-$i',
                              ),
                              tooltip: _t(
                                context,
                                'حذف الخبرة',
                                'Remove experience',
                                'Supprimer cette expérience',
                              ),
                              onPressed: () {
                                final record = _workExperience.removeAt(i);
                                record.dispose();
                                setState(() {});
                              },
                              icon: const Icon(Icons.delete_outline),
                            ),
                          ),
                          TextFormField(
                            key: ValueKey('employee-work-employer-$i'),
                            controller: _workExperience[i].employer,
                            decoration: InputDecoration(
                              labelText: _t(
                                context,
                                'اسم جهة العمل',
                                'Employer',
                                'Employeur',
                              ),
                            ),
                            validator: (value) => _requiredWhenStarted(
                              value,
                              !_workExperience[i].isBlank,
                            ),
                          ),
                          TextFormField(
                            key: ValueKey('employee-work-title-$i'),
                            controller: _workExperience[i].jobTitle,
                            decoration: InputDecoration(
                              labelText: _t(
                                context,
                                'المسمّى الوظيفي',
                                'Job title',
                                'Intitulé du poste',
                              ),
                            ),
                            validator: (value) => _requiredWhenStarted(
                              value,
                              !_workExperience[i].isBlank,
                            ),
                          ),
                          TextFormField(
                            key: ValueKey('employee-work-start-date-$i'),
                            controller: _workExperience[i].startDate,
                            keyboardType: TextInputType.datetime,
                            decoration: InputDecoration(
                              labelText: _t(
                                context,
                                'تاريخ البدء · YYYY-MM-DD',
                                'Start date · YYYY-MM-DD',
                                'Date de début · AAAA-MM-JJ',
                              ),
                            ),
                            validator: (value) => _requiredWhenStarted(
                              value,
                              !_workExperience[i].isBlank,
                            ),
                          ),
                          TextFormField(
                            key: ValueKey('employee-work-end-date-$i'),
                            controller: _workExperience[i].endDate,
                            keyboardType: TextInputType.datetime,
                            decoration: InputDecoration(
                              labelText: _t(
                                context,
                                'تاريخ الانتهاء (اختياري)',
                                'End date (optional)',
                                'Date de fin (facultative)',
                              ),
                            ),
                          ),
                          TextFormField(
                            key: ValueKey('employee-work-description-$i'),
                            controller: _workExperience[i].description,
                            maxLines: 2,
                            decoration: InputDecoration(
                              labelText: _t(
                                context,
                                'ملاحظات عن الخبرة (اختياري)',
                                'Experience notes (optional)',
                                'Notes sur l’expérience (facultatif)',
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                if (_workExperience.length < 20)
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: OutlinedButton.icon(
                      key: const ValueKey('employee-add-work-experience'),
                      onPressed: () => setState(
                        () => _workExperience.add(_WorkExperienceDraft()),
                      ),
                      icon: const Icon(Icons.work_history_outlined),
                      label: Text(
                        _t(
                          context,
                          'إضافة خبرة مهنية',
                          'Add work experience',
                          'Ajouter une expérience',
                        ),
                      ),
                    ),
                  ),
                const Divider(height: 32),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Text(
                    _t(
                      context,
                      'جهات الاتصال للطوارئ',
                      'Emergency contacts',
                      'Contacts d’urgence',
                    ),
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
                for (var i = 0; i < _emergencyContacts.length; i++)
                  Card(
                    key: ValueKey('employee-emergency-card-$i'),
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        children: [
                          Align(
                            alignment: AlignmentDirectional.centerEnd,
                            child: IconButton(
                              key: ValueKey('employee-remove-emergency-$i'),
                              tooltip: _t(
                                context,
                                'حذف جهة الاتصال',
                                'Remove emergency contact',
                                'Retirer ce contact',
                              ),
                              onPressed: () {
                                final contact = _emergencyContacts.removeAt(i);
                                contact.dispose();
                                setState(() {});
                              },
                              icon: const Icon(Icons.delete_outline),
                            ),
                          ),
                          TextFormField(
                            key: ValueKey('employee-emergency-name-$i'),
                            controller: _emergencyContacts[i].name,
                            decoration: InputDecoration(
                              labelText: _t(
                                context,
                                'اسم جهة الاتصال',
                                'Contact name',
                                'Nom du contact',
                              ),
                            ),
                            validator: (value) => _requiredWhenStarted(
                              value,
                              !_emergencyContacts[i].isBlank,
                            ),
                          ),
                          TextFormField(
                            key: ValueKey('employee-emergency-relationship-$i'),
                            controller: _emergencyContacts[i].relationship,
                            decoration: InputDecoration(
                              labelText: _t(
                                context,
                                'صلة القرابة',
                                'Relationship',
                                'Lien de parenté',
                              ),
                            ),
                            validator: (value) => _requiredWhenStarted(
                              value,
                              !_emergencyContacts[i].isBlank,
                            ),
                          ),
                          TextFormField(
                            key: ValueKey('employee-emergency-phone-$i'),
                            controller: _emergencyContacts[i].phone,
                            keyboardType: TextInputType.phone,
                            decoration: InputDecoration(
                              labelText: _t(
                                context,
                                'هاتف الطوارئ',
                                'Emergency phone',
                                'Téléphone d’urgence',
                              ),
                            ),
                            validator: (value) => _requiredWhenStarted(
                              value,
                              !_emergencyContacts[i].isBlank,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                if (_emergencyContacts.length < 10)
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: OutlinedButton.icon(
                      key: const ValueKey('employee-add-emergency-contact'),
                      onPressed: () => setState(
                        () => _emergencyContacts.add(_EmergencyContactDraft()),
                      ),
                      icon: const Icon(Icons.add_call),
                      label: Text(
                        _t(
                          context,
                          'إضافة جهة طوارئ',
                          'Add emergency contact',
                          'Ajouter un contact d’urgence',
                        ),
                      ),
                    ),
                  ),
                const Divider(height: 32),
                TextFormField(
                  key: const ValueKey('employee-phone'),
                  controller: _phone,
                  keyboardType: TextInputType.phone,
                  decoration: InputDecoration(
                    labelText: _t(context, 'الهاتف', 'Phone', 'Téléphone'),
                  ),
                ),
                TextFormField(
                  key: const ValueKey('employee-email'),
                  controller: _email,
                  keyboardType: TextInputType.emailAddress,
                  decoration: InputDecoration(
                    labelText: _t(
                      context,
                      'البريد الإلكتروني',
                      'Email',
                      'E-mail',
                    ),
                  ),
                ),
                TextFormField(
                  controller: _address,
                  maxLines: 2,
                  decoration: InputDecoration(
                    labelText: _t(context, 'العنوان', 'Address', 'Adresse'),
                  ),
                ),
                const Divider(height: 32),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Text(
                    _t(
                      context,
                      'المعلومات المصرفية',
                      'Bank information',
                      'Informations bancaires',
                    ),
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
                TextFormField(
                  key: const ValueKey('employee-bank-name'),
                  controller: _bankName,
                  decoration: InputDecoration(
                    labelText: _t(
                      context,
                      'اسم المصرف',
                      'Bank name',
                      'Nom de la banque',
                    ),
                  ),
                ),
                TextFormField(
                  key: const ValueKey('employee-bank-branch'),
                  controller: _bankBranch,
                  decoration: InputDecoration(
                    labelText: _t(
                      context,
                      'فرع المصرف',
                      'Bank branch',
                      'Agence bancaire',
                    ),
                  ),
                ),
                TextFormField(
                  key: const ValueKey('employee-bank-account-holder'),
                  controller: _bankAccountHolder,
                  decoration: InputDecoration(
                    labelText: _t(
                      context,
                      'صاحب الحساب',
                      'Account holder',
                      'Titulaire du compte',
                    ),
                  ),
                ),
                TextFormField(
                  key: const ValueKey('employee-bank-account-number'),
                  controller: _bankAccountNumber,
                  decoration: InputDecoration(
                    labelText: _t(
                      context,
                      'رقم الحساب',
                      'Account number',
                      'Numéro de compte',
                    ),
                  ),
                ),
                TextFormField(
                  key: const ValueKey('employee-bank-iban'),
                  controller: _bankIban,
                  textCapitalization: TextCapitalization.characters,
                  decoration: InputDecoration(
                    labelText: _t(context, 'IBAN', 'IBAN', 'IBAN'),
                  ),
                ),
                TextFormField(
                  key: const ValueKey('employee-bank-swift'),
                  controller: _bankSwiftCode,
                  textCapitalization: TextCapitalization.characters,
                  decoration: InputDecoration(
                    labelText: _t(
                      context,
                      'رمز SWIFT',
                      'SWIFT code',
                      'Code SWIFT',
                    ),
                  ),
                ),
                const Divider(height: 32),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Text(
                    _t(
                      context,
                      'معلومات الضمان الاجتماعي',
                      'NSSF information',
                      'Informations CNSS',
                    ),
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
                TextFormField(
                  key: const ValueKey('employee-nssf-number'),
                  controller: _nssfNumber,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    labelText: _t(
                      context,
                      'رقم الضمان',
                      'NSSF number',
                      'Numéro CNSS',
                    ),
                  ),
                ),
                TextFormField(
                  key: const ValueKey('employee-nssf-registration-date'),
                  controller: _nssfRegistrationDate,
                  decoration: InputDecoration(
                    labelText: _t(
                      context,
                      'تاريخ التسجيل بالضمان (اختياري)',
                      'NSSF registration date · YYYY-MM-DD',
                      'Date d’inscription CNSS · AAAA-MM-JJ',
                    ),
                  ),
                ),
                TextFormField(
                  key: const ValueKey('employee-nssf-stopped-date'),
                  controller: _nssfStoppedDate,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    labelText: _t(
                      context,
                      'تاريخ إيقاف الاشتراك (اختياري) · YYYY-MM-DD',
                      'NSSF stopped date (optional) · YYYY-MM-DD',
                      'Date d’arrêt CNSS (facultatif) · AAAA-MM-JJ',
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsetsDirectional.only(top: 8, bottom: 8),
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: Text(
                      _t(
                        context,
                        'حالة الضمان: ${_nssfStatusLabel()}',
                        'NSSF status: ${_nssfStatusLabel()}',
                        'Statut CNSS : ${_nssfStatusLabel()}',
                      ),
                    ),
                  ),
                ),
                const Divider(height: 32),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Text(
                    _t(
                      context,
                      'معلومات ضريبية',
                      'Tax information',
                      'Informations fiscales',
                    ),
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
                TextFormField(
                  key: const ValueKey('employee-tax-identifier'),
                  controller: _taxIdentifier,
                  decoration: InputDecoration(
                    labelText: _t(
                      context,
                      'المعرّف الضريبي',
                      'Tax identifier',
                      'Identifiant fiscal',
                    ),
                  ),
                ),
                TextFormField(
                  key: const ValueKey('employee-tax-exemption-reference'),
                  controller: _taxExemptionReference,
                  decoration: InputDecoration(
                    labelText: _t(
                      context,
                      'مرجع الإعفاء أو المستند',
                      'Exemption or document reference',
                      'Référence d’exonération ou du document',
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  key: const ValueKey('employee-income-tax-method'),
                  initialValue: _incomeTaxMethod,
                  decoration: InputDecoration(
                    labelText: _t(
                      context,
                      'طريقة ضريبة الرواتب',
                      'Payroll tax method',
                      'Méthode d’impôt sur salaire',
                    ),
                    helperText: _t(
                      context,
                      'اختيار الطريقة يحدد المعالجة؛ لا يُستنتج من الحالة الاجتماعية.',
                      'Choose the legally reviewed method; it is not inferred from marital status.',
                      'Choisissez la méthode validée; elle n’est pas déduite de la situation familiale.',
                    ),
                  ),
                  items: [
                    DropdownMenuItem(
                      value: '',
                      child: Text(
                        _t(
                          context,
                          'غير محدد',
                          'Not configured',
                          'Non configuré',
                        ),
                      ),
                    ),
                    DropdownMenuItem(
                      value: 'progressive',
                      child: Text(
                        _t(context, 'تصاعدية', 'Progressive', 'Progressive'),
                      ),
                    ),
                    DropdownMenuItem(
                      value: 'daily_paid_hourly',
                      child: Text(
                        _t(
                          context,
                          'يومي/بالساعة',
                          'Daily-paid/hourly',
                          'Journalier/horaire',
                        ),
                      ),
                    ),
                    DropdownMenuItem(
                      value: 'piecework',
                      child: Text(
                        _t(context, 'بالقطعة', 'Piecework', 'À la pièce'),
                      ),
                    ),
                  ],
                  onChanged: (value) =>
                      setState(() => _incomeTaxMethod = value ?? ''),
                ),
                SwitchListTile.adaptive(
                  key: const ValueKey('employee-tax-primary-employer'),
                  contentPadding: EdgeInsets.zero,
                  value: _incomeTaxPrimaryEmployer,
                  onChanged: (value) =>
                      setState(() => _incomeTaxPrimaryEmployer = value),
                  title: Text(
                    _t(
                      context,
                      'رب العمل الرئيسي للتصريح الضريبي',
                      'Primary employer for tax allowance',
                      'Employeur principal pour l’abattement fiscal',
                    ),
                  ),
                ),
                SwitchListTile.adaptive(
                  key: const ValueKey('employee-tax-dependent-spouse'),
                  contentPadding: EdgeInsets.zero,
                  value: _incomeTaxDependentSpouse,
                  onChanged: (value) =>
                      setState(() => _incomeTaxDependentSpouse = value),
                  title: Text(
                    _t(
                      context,
                      'زوج/ة مستحق/ة للحسم',
                      'Eligible dependent spouse',
                      'Conjoint éligible à l’abattement',
                    ),
                  ),
                ),
                TextFormField(
                  key: const ValueKey('employee-tax-eligible-children'),
                  controller: _taxEligibleChildren,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: _t(
                      context,
                      'الأطفال المستحقون للحسم (حتى 5)',
                      'Children eligible for allowance (up to 5)',
                      'Enfants éligibles à l’abattement (max. 5)',
                    ),
                  ),
                  validator: (value) {
                    final count = int.tryParse(value ?? '');
                    return count == null || count < 0 || count > 5
                        ? _t(
                            context,
                            'أدخل رقماً من 0 إلى 5',
                            'Enter a number from 0 to 5',
                            'Saisissez un nombre de 0 à 5',
                          )
                        : null;
                  },
                ),
                TextFormField(
                  key: const ValueKey('employee-tax-opening-as-of'),
                  controller: _taxOpeningAsOf,
                  decoration: InputDecoration(
                    labelText: _t(
                      context,
                      'أرصدة الضريبة السابقة حتى تاريخ (YYYY-MM-DD)',
                      'Prior tax balances through date (YYYY-MM-DD)',
                      'Soldes fiscaux antérieurs au (AAAA-MM-JJ)',
                    ),
                    helperText: _t(
                      context,
                      'أدخل الأرصدة السابقة قبل أول فترة ضريبية على النظام، حتى لو كانت صفراً.',
                      'Enter the opening balance before the first payroll period in this system, even when all amounts are zero.',
                      'Saisissez le solde antérieur avant la première période, même si les montants sont nuls.',
                    ),
                  ),
                  validator: (value) {
                    final text = value?.trim() ?? '';
                    if (_incomeTaxMethod.isEmpty && text.isEmpty) return null;
                    final date = DateTime.tryParse(text);
                    return date == null ||
                            date.toIso8601String().substring(0, 10) != text
                        ? _t(
                            context,
                            'أدخل تاريخاً صحيحاً',
                            'Enter a valid date',
                            'Saisissez une date valide',
                          )
                        : null;
                  },
                ),
                TextFormField(
                  key: const ValueKey('employee-tax-opening-income'),
                  controller: _taxOpeningIncome,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: _t(
                      context,
                      'الدخل الخاضع السابق منذ بداية السنة (ل.ل.)',
                      'Prior taxable income since year start (LBP)',
                      'Revenu imposable antérieur depuis janvier (LBP)',
                    ),
                  ),
                  validator: (value) {
                    final amount = BigInt.tryParse(value?.trim() ?? '');
                    return amount == null || amount.isNegative
                        ? _t(
                            context,
                            'أدخل مبلغاً صحيحاً غير سالب',
                            'Enter a valid non-negative amount',
                            'Saisissez un montant valide non négatif',
                          )
                        : null;
                  },
                ),
                TextFormField(
                  key: const ValueKey('employee-tax-opening-withheld'),
                  controller: _taxOpeningWithheld,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: _t(
                      context,
                      'الضريبة المقتطعة سابقاً منذ بداية السنة (ل.ل.)',
                      'Prior tax withheld since year start (LBP)',
                      'Impôt déjà retenu depuis janvier (LBP)',
                    ),
                  ),
                  validator: (value) {
                    final amount = BigInt.tryParse(value?.trim() ?? '');
                    return amount == null || amount.isNegative
                        ? _t(
                            context,
                            'أدخل مبلغاً صحيحاً غير سالب',
                            'Enter a valid non-negative amount',
                            'Saisissez un montant valide non négatif',
                          )
                        : null;
                  },
                ),
                TextFormField(
                  key: const ValueKey('employee-tax-opening-daily-days'),
                  controller: _taxOpeningDailyDays,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: _t(
                      context,
                      'أيام العمل اليومية السابقة (0–360)',
                      'Prior daily-paid workdays (0–360)',
                      'Jours travaillés antérieurs (0–360)',
                    ),
                  ),
                  validator: (value) {
                    final count = int.tryParse(value ?? '');
                    return count == null || count < 0 || count > 360
                        ? _t(
                            context,
                            'أدخل رقماً من 0 إلى 360',
                            'Enter a number from 0 to 360',
                            'Saisissez un nombre de 0 à 360',
                          )
                        : null;
                  },
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(s.cancel),
        ),
        FilledButton(
          onPressed: () {
            if (!_form.currentState!.validate()) return;
            Navigator.pop(context, <String, Object?>{
              if (_managedEmploymentTypeId != null &&
                  (widget.employee == null ||
                      widget.employee!.employmentTypeAssignment
                              ?.employmentTypeId !=
                          _managedEmploymentTypeId ||
                      widget.employee!.employmentTypeAssignment?.effectiveFrom !=
                          _employmentTypeDate(_employmentTypeEffectiveFrom))) ...{
                '_employment_type_id': _managedEmploymentTypeId,
                '_employment_type_effective_from':
                    _employmentTypeDate(_employmentTypeEffectiveFrom),
              },
              if (_gradeId != null &&
                  (widget.employee == null ||
                      widget.employee!.gradeAssignment?.gradeId != _gradeId ||
                      widget.employee!.gradeAssignment?.effectiveFrom !=
                          _gradeDate(_gradeEffectiveFrom))) ...{
                '_grade_id': _gradeId,
                '_grade_effective_from': _gradeDate(_gradeEffectiveFrom),
              },
              if (_jobTitleId != null &&
                  (widget.employee == null ||
                      widget.employee!.jobTitleAssignment?.jobTitleId !=
                          _jobTitleId ||
                      widget.employee!.jobTitleAssignment?.effectiveFrom !=
                          _jobTitleDate(_jobTitleEffectiveFrom))) ...{
                '_job_title_id': _jobTitleId,
                '_job_title_effective_from':
                    _jobTitleDate(_jobTitleEffectiveFrom),
              },
              'employee_no': _number.text.trim().isEmpty
                  ? widget.employee?.employeeNo
                  : _number.text.trim().toUpperCase(),
              'hire_date': _date(_hireDate),
              'branch_id': _branchId,
              'organization_unit_id': _organizationUnitId,
              'personal': {
                'name_ar': _nameAr.text.trim(),
                'name_en': _nameEn.text.trim(),
                'name_fr': _nameFr.text.trim(),
                'identity_number': _identityNumber.text.trim(),
                'passport_number': _passportNumber.text.trim().toUpperCase(),
                'job_title': _jobTitle.text.trim(),
                'employment_type': _employmentType,
                'work_location': _workLocation.text.trim(),
                'probation_end_date': _probationEndDate.text.trim(),
                'attendance_code': _attendanceCode.text.trim(),
                'attendance_method': _attendanceMethod,
                'bank_name': _bankName.text.trim(),
                'bank_branch': _bankBranch.text.trim(),
                'bank_account_holder': _bankAccountHolder.text.trim(),
                'bank_account_number': _bankAccountNumber.text.trim(),
                'bank_iban': _bankIban.text.trim().toUpperCase(),
                'bank_swift_code': _bankSwiftCode.text.trim().toUpperCase(),
                'nssf_number': _nssfNumber.text.trim(),
                'nssf_registration_date': _nssfRegistrationDate.text.trim(),
                'nssf_stopped_date': _nssfStoppedDate.text.trim(),
                'tax_identifier': _taxIdentifier.text.trim(),
                'tax_exemption_reference': _taxExemptionReference.text.trim(),
                'income_tax_method': _incomeTaxMethod,
                'income_tax_primary_employer': _incomeTaxPrimaryEmployer,
                'income_tax_dependent_spouse': _incomeTaxDependentSpouse,
                'income_tax_eligible_children':
                    int.tryParse(_taxEligibleChildren.text.trim()) ?? 0,
                'income_tax_opening_as_of': _taxOpeningAsOf.text.trim(),
                'income_tax_opening_taxable_income_lbp': _taxOpeningIncome.text
                    .trim(),
                'income_tax_opening_withheld_lbp': _taxOpeningWithheld.text
                    .trim(),
                'income_tax_opening_daily_work_days':
                    int.tryParse(_taxOpeningDailyDays.text.trim()) ?? 0,
                'birth_date': _date(_birthDate),
                'nationality': _nationality.text.trim(),
                'phone': _phone.text.trim(),
                'email': _email.text.trim(),
                'address': _address.text.trim(),
                'marital_status': _marital,
                'dependents': int.tryParse(_dependents.text.trim()) ?? 0,
                'education': [
                  for (final record in _education)
                    if (!record.isBlank) record.toJson(),
                ],
                'work_experience': [
                  for (final record in _workExperience)
                    if (!record.isBlank) record.toJson(),
                ],
                'family_members': [
                  for (final member in _familyMembers)
                    if (!member.isBlank) member.toJson(),
                ],
                'emergency_contacts': [
                  for (final contact in _emergencyContacts)
                    if (!contact.isBlank) contact.toJson(),
                ],
              },
            });
          },
          child: Text(
            widget.employee == null
                ? _t(context, 'حفظ', 'Save employee', 'Enregistrer')
                : _t(
                    context,
                    'حفظ التغييرات',
                    'Save changes',
                    'Enregistrer les modifications',
                  ),
          ),
        ),
      ],
    );
  }
}
