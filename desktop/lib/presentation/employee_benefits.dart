import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/providers.dart';
import '../data/host_client.dart';

String _benefitText(BuildContext context, String ar, String en, String fr) =>
    switch (Localizations.localeOf(context).languageCode) {
      'ar' => ar,
      'fr' => fr,
      _ => en,
    };

String _benefitDate(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

bool _isBenefitDate(String value) {
  if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) return false;
  final parsed = DateTime.tryParse(value);
  return parsed != null && _benefitDate(parsed) == value;
}

Map<String, dynamic> _benefitMap(Object? value) =>
    value is Map ? Map<String, dynamic>.from(value) : const {};

List<Map<String, dynamic>> _benefitRows(Object? value) => value is List
    ? value.whereType<Map>().map((row) => Map<String, dynamic>.from(row)).toList()
    : const [];

const _benefitExportFields = <String>[
  'employee_no',
  'plan_version',
  'plan_code',
  'plan_name_ar',
  'plan_name_en',
  'plan_name_fr',
  'provider_name_ar',
  'provider_name_en',
  'provider_name_fr',
  'coverage_category_name_ar',
  'coverage_category_name_en',
  'coverage_category_name_fr',
  'status',
  'effective_from',
  'effective_to',
  'employee_contribution_minor',
  'employer_contribution_minor',
  'currency',
];

String _benefitCsvCell(Object? value) {
  final text = value?.toString() ?? '';
  final protected = RegExp(r'^[\t\r\n ]*[=+@\-]').hasMatch(text)
      ? "'$text"
      : text;
  final escaped = protected.replaceAll('"', '""');
  return RegExp(r'[",\r\n]').hasMatch(escaped) ? '"$escaped"' : escaped;
}

List<int> _benefitExportCsv(List<Map<String, dynamic>> rows) {
  final output = StringBuffer()..write('\uFEFF');
  output.writeln(_benefitExportFields.map(_benefitCsvCell).join(','));
  for (final row in rows) {
    output.writeln(
      _benefitExportFields.map((field) => _benefitCsvCell(row[field])).join(','),
    );
  }
  return utf8.encode(output.toString());
}

class EmployeeBenefitsDialog extends ConsumerStatefulWidget {
  const EmployeeBenefitsDialog({
    required this.company,
    required this.employee,
    super.key,
  });

  final Company company;
  final EmployeeRecord employee;

  @override
  ConsumerState<EmployeeBenefitsDialog> createState() =>
      _EmployeeBenefitsDialogState();
}

class _EmployeeBenefitsDialogState
    extends ConsumerState<EmployeeBenefitsDialog> {
  final _asOf = TextEditingController(text: _benefitDate(DateTime.now()));
  Map<String, dynamic> _catalog = const {};
  Map<String, dynamic> _enrollmentResponse = const {};
  List<Map<String, dynamic>> _enrollments = const [];
  List<Map<String, dynamic>> _employeeDocuments = const [];
  bool _loading = true;
  bool _working = false;
  String? _error;

  bool get _canManageCatalog => _catalog['can_manage_catalog'] == true;
  bool get _canEnroll =>
      _catalog['can_enroll'] == true &&
      _enrollmentResponse['can_enroll'] == true;
  bool get _canReview =>
      _catalog['can_review'] == true &&
      _enrollmentResponse['can_review'] == true &&
      widget.employee.canReadSensitive;
  bool get _canExportCompany => _catalog['can_export_company'] == true;
  bool get _canExportBranch => _catalog['can_export_branch'] == true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _asOf.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final token = ref.read(sessionProvider);
    if (token == null) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      if (!widget.employee.canReadSensitive) {
        throw const HostError(ApiFailure.forbidden);
      }
      final host = ref.read(hostProvider);
      final catalog = await host.employeeBenefitsCatalog(
        token,
        widget.company.id,
        branchId: widget.employee.branchId,
      );
      final enrollments = await host.employeeBenefits(
        token,
        widget.company.id,
        widget.employee,
      );
      final canReview = catalog['can_review'] == true &&
          enrollments['can_review'] == true &&
          widget.employee.canReadSensitive;
      var employeeDocuments = <Map<String, dynamic>>[];
      if (canReview) {
        try {
          employeeDocuments = await host.employeeDocuments(
            token,
            widget.company.id,
            widget.employee,
          );
        } catch (_) {
          // Employee enrollment views remain available if the separate
          // sensitive document picker cannot load.
        }
      }
      if (!mounted) return;
      setState(() {
        _catalog = catalog;
        _enrollmentResponse = enrollments;
        _employeeDocuments = employeeDocuments;
        _enrollments = _benefitRows(
          enrollments['enrollments'] ?? enrollments['items'],
        );
      });
    } on HostError catch (error) {
      if (mounted) {
        setState(() {
          _error = error.reason == ApiFailure.forbidden
              ? _benefitText(
                  context,
                  'لا تتوفر صلاحية عرض المزايا لهذا الموظف.',
                  'You do not have permission to view benefits for this employee.',
                  'Vous n’êtes pas autorisé à consulter les avantages de ce salarié.',
                )
              : error.reason == ApiFailure.conflict
              ? _benefitText(
                  context,
                  'تغيّرت البيانات. حدّث القائمة وحاول مجدداً.',
                  'The data changed. Refresh and try again.',
                  'Les données ont changé. Actualisez puis réessayez.',
                )
              : _benefitText(
                  context,
                  'تعذّر تحميل كتالوج المزايا والتسجيلات.',
                  'Could not load the benefits catalog and enrollments.',
                  'Impossible de charger le catalogue et les inscriptions.',
                );
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = _benefitText(
            context,
            'تعذّر تحميل كتالوج المزايا والتسجيلات.',
            'Could not load the benefits catalog and enrollments.',
            'Impossible de charger le catalogue et les inscriptions.',
          );
        });
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _localizedName(Map<String, dynamic> row) {
    final locale = Localizations.localeOf(context).languageCode;
    final localized = _benefitMap(row['localized_name']);
    return (row['name_$locale'] as String?) ??
        (localized[locale] as String?) ??
        (row['name_en'] as String?) ??
        (localized['en'] as String?) ??
        (row['code'] as String?) ??
        (row['name'] as String?) ??
        '';
  }

  String _planName(Map<String, dynamic> enrollment) {
    final locale = Localizations.localeOf(context).languageCode;
    return (enrollment['plan_name_$locale'] as String?) ??
        (enrollment['plan_name_en'] as String?) ??
        (enrollment['code'] as String?) ??
        _benefitText(context, 'خطة مزايا', 'Benefit plan', 'Régime d’avantages');
  }

  String _benefitDocumentName(Map<String, dynamic> document) {
    final metadata = _benefitMap(document['metadata']);
    return (metadata['file_name'] as String?) ??
        (document['file_name'] as String?) ??
        _benefitText(context, 'وثيقة مرتبطة', 'Linked document', 'Document lié');
  }

  List<String> _contributionDetails(Map<String, dynamic> enrollment) {
    final currencyValue = enrollment['currency'];
    final currency = currencyValue is String && currencyValue.trim().isNotEmpty
        ? currencyValue.trim()
        : null;
    String? detail(String field, String ar, String en, String fr) {
      final value = enrollment[field];
      if (value == null || value.toString().trim().isEmpty) return null;
      final label = _benefitText(context, ar, en, fr);
      final units = _benefitText(
        context,
        'وحدات صغرى',
        'minor units',
        'unités mineures',
      );
      return '$label: $value $units${currency == null ? '' : ' ($currency)'}';
    }

    return [
      detail(
        'employee_contribution_minor',
        'مساهمة الموظف',
        'Employee contribution',
        'Contribution salarié',
      ),
      detail(
        'employer_contribution_minor',
        'مساهمة جهة العمل',
        'Employer contribution',
        'Contribution employeur',
      ),
    ].whereType<String>().toList(growable: false);
  }

  String _statusLabel(String? status) => switch (status) {
    'pending' => _benefitText(context, 'بانتظار المراجعة', 'Pending review', 'En attente de révision'),
    'active' => _benefitText(context, 'نشط', 'Active', 'Actif'),
    'ended' => _benefitText(context, 'منتهٍ', 'Ended', 'Terminé'),
    _ => _benefitText(context, 'غير معروف', 'Unknown', 'Inconnu'),
  };

  Future<void> _requestEnrollment() async {
    if (!_canEnroll || _working) return;
    final plans = _benefitRows(_catalog['plans']);
    final selected = await showDialog<({
      String planId,
      String effectiveFrom,
      List<Map<String, String>> dependents,
      List<String> documentIds,
    })>(
      context: context,
      builder: (context) => _BenefitEnrollmentDialog(
        plans: plans,
        localizedName: _localizedName,
        allowDocumentSelection: _canReview,
        availableDocuments: _employeeDocuments,
      ),
    );
    if (selected == null || !mounted) return;
    final token = ref.read(sessionProvider);
    if (token == null) return;
    setState(() => _working = true);
    try {
      await ref
          .read(hostProvider)
          .requestEmployeeBenefit(
            token,
            widget.company.id,
            widget.employee,
            newOperationId(),
            planId: selected.planId,
            effectiveFrom: selected.effectiveFrom,
            dependents: selected.dependents,
            documentIds: _canReview ? selected.documentIds : const [],
            employeeVersion: widget.employee.version,
          );
      await _load();
      if (mounted) _showMessage(
        _benefitText(context, 'تم إرسال طلب التسجيل للمراجعة.', 'Enrollment request submitted for review.', 'Demande d’inscription envoyée pour révision.'),
      );
    } catch (error) {
      if (mounted) _showError(error);
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _reviseEnrollment(Map<String, dynamic> enrollment) async {
    if (!_canReview || _working || enrollment['status'] != 'active') return;
    final id = enrollment['id'] as String?;
    final version = enrollment['version'] as int?;
    if (id == null || version == null) return;
    final previousDate = DateTime.tryParse(
      enrollment['effective_from'] as String? ?? '',
    );
    final suggestedDate = previousDate == null
        ? DateTime.now()
        : previousDate.add(const Duration(days: 1));
    final selected = await showDialog<({
      String planId,
      String effectiveFrom,
      List<Map<String, String>> dependents,
      List<String> documentIds,
    })>(
      context: context,
      builder: (context) => _BenefitEnrollmentDialog(
        plans: _benefitRows(_catalog['plans']),
        localizedName: _localizedName,
        allowDocumentSelection: _canReview,
        availableDocuments: _employeeDocuments,
        isRevision: true,
        initialEffectiveFrom: _benefitDate(suggestedDate),
        initialDependents: _benefitRows(enrollment['dependents']),
        initialDocuments: _benefitRows(enrollment['documents']),
      ),
    );
    if (selected == null || !mounted) return;
    final token = ref.read(sessionProvider);
    if (token == null) return;
    setState(() => _working = true);
    try {
      await ref
          .read(hostProvider)
          .reviseEmployeeBenefit(
            token,
            widget.company.id,
            widget.employee,
            id,
            newOperationId(),
            planId: selected.planId,
            effectiveFrom: selected.effectiveFrom,
            enrollmentVersion: version,
            dependents: selected.dependents,
            documentIds: selected.documentIds,
          );
      await _load();
      if (mounted) {
        _showMessage(
          _benefitText(
            context,
            'تم حفظ نسخة جديدة من التسجيل.',
            'A new enrollment revision was saved.',
            'Une nouvelle version de l’inscription a été enregistrée.',
          ),
        );
      }
    } catch (error) {
      if (mounted) _showError(error);
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _downloadBenefitDocument(
    Map<String, dynamic> enrollment,
    Map<String, dynamic> document,
  ) async {
    if (!_canReview || _working) return;
    final token = ref.read(sessionProvider);
    final enrollmentId = enrollment['id'] as String?;
    final documentId = document['id'] as String?;
    if (token == null || enrollmentId == null || documentId == null) return;
    setState(() => _working = true);
    try {
      final payload = await ref
          .read(hostProvider)
          .downloadEmployeeBenefitDocument(
            token,
            widget.company.id,
            widget.employee,
            enrollmentId,
            documentId,
          );
      final fileName = payload['file_name'] as String?;
      final encoded = payload['content_base64'] as String?;
      if (fileName == null || encoded == null) {
        throw const FormatException('Invalid document payload');
      }
      await ref
          .read(employeeDocumentFilesProvider)
          .save(fileName, base64Decode(encoded));
      if (mounted) {
        _showMessage(
          _benefitText(
            context,
            'تم تنزيل وثيقة المزايا.',
            'Benefit document downloaded.',
            'Document d’avantage téléchargé.',
          ),
        );
      }
    } catch (error) {
      if (mounted) _showError(error);
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _changeStatus(
    Map<String, dynamic> enrollment,
    String status,
  ) async {
    if (!_canReview || _working) return;
    final enrollmentId = enrollment['id'] as String?;
    final version = enrollment['version'] as int?;
    if (enrollmentId == null || version == null) return;
    final decision = await showDialog<({String effectiveOn, String reason})>(
      context: context,
      builder: (context) => _BenefitStatusDialog(status: status),
    );
    if (decision == null || !mounted) return;
    final token = ref.read(sessionProvider);
    if (token == null) return;
    setState(() => _working = true);
    try {
      await ref
          .read(hostProvider)
          .setEmployeeBenefitStatus(
            token,
            widget.company.id,
            widget.employee,
            enrollmentId,
            newOperationId(),
            status: status,
            effectiveOn: decision.effectiveOn,
            reason: decision.reason,
            enrollmentVersion: version,
          );
      await _load();
      if (mounted) _showMessage(
        _benefitText(context, 'تم تحديث حالة التسجيل.', 'Enrollment status updated.', 'Statut d’inscription mis à jour.'),
      );
    } catch (error) {
      if (mounted) _showError(error);
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _showHistory(Map<String, dynamic> enrollment) async {
    final token = ref.read(sessionProvider);
    final enrollmentId = enrollment['id'] as String?;
    if (token == null || enrollmentId == null) return;
    try {
      final response = await ref
          .read(hostProvider)
          .employeeBenefitHistory(
            token,
            widget.company.id,
            widget.employee,
            enrollmentId,
          );
      if (!mounted) return;
      final history = _benefitRows(response['history']);
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(_benefitText(context, 'سجل المزايا', 'Benefits history', 'Historique des avantages')),
          content: SizedBox(
            width: 540,
            child: history.isEmpty
                ? Text(_benefitText(context, 'لا يوجد سجل متاح.', 'No history is available.', 'Aucun historique disponible.'))
                : ListView(
                    shrinkWrap: true,
                    children: [
                      for (final row in history)
                        ListTile(
                          title: Text(
                            '${row['action'] ?? _statusLabel(row['status'] as String?)} · v${row['version'] ?? ''}',
                          ),
                          subtitle: Text(
                            [row['effective_on'], row['created_at']]
                                .whereType<String>()
                                .join(' · '),
                          ),
                        ),
                    ],
                  ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(_benefitText(context, 'إغلاق', 'Close', 'Fermer')),
            ),
          ],
        ),
      );
    } catch (error) {
      if (mounted) _showError(error);
    }
  }

  Future<void> _export({required bool companyWide}) async {
    if (_working ||
        (companyWide && !_canExportCompany) ||
        (!companyWide &&
            (!_canExportBranch || widget.employee.branchId == null))) {
      return;
    }
    final asOf = _asOf.text.trim();
    if (!_isBenefitDate(asOf)) {
      _showMessage(
        _benefitText(
          context,
          'أدخل تاريخاً بصيغة YYYY-MM-DD.',
          'Enter a date in YYYY-MM-DD format.',
          'Saisissez une date au format AAAA-MM-JJ.',
        ),
      );
      return;
    }
    final token = ref.read(sessionProvider);
    if (token == null) return;
    setState(() => _working = true);
    try {
      final response = await ref
          .read(hostProvider)
          .exportEmployeeBenefits(
            token,
            widget.company.id,
            asOf: asOf,
            branchId: companyWide ? null : widget.employee.branchId,
          );
      if (!mounted) return;
      final expectedBranchId = companyWide ? null : widget.employee.branchId;
      final rawRows = response['enrollments'];
      if (response['as_of'] != asOf ||
          response['branch_id'] != expectedBranchId ||
          rawRows is! List ||
          rawRows.any((row) => row is! Map)) {
        throw const FormatException('Invalid benefit export response');
      }
      final rows = rawRows
          .map((row) => Map<String, dynamic>.from(row as Map))
          .toList();
      final scopeLabel = companyWide
          ? 'company'
          : 'branch_${widget.employee.branchId}';
      final saved = await ref
          .read(accountingExportFilesProvider)
          .saveCsv(
            'benefit_enrollments_${scopeLabel}_${widget.company.code}_$asOf.csv',
            _benefitExportCsv(rows),
          );
      if (saved && mounted) {
        _showMessage(
          _benefitText(
            context,
            'تم حفظ ملف CSV لتسجيلات المزايا (${rows.length}).',
            'Benefits CSV saved (${rows.length} records).',
            'Fichier CSV des inscriptions enregistré (${rows.length}).',
          ),
        );
      }
    } catch (error) {
      if (mounted) _showError(error);
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  void _showError(Object error) {
    final message = error is HostError && error.reason == ApiFailure.forbidden
        ? _benefitText(context, 'لا تتوفر صلاحية لهذا الإجراء.', 'You do not have permission for this action.', 'Vous n’êtes pas autorisé à effectuer cette action.')
        : error is HostError && error.reason == ApiFailure.conflict
        ? _benefitText(context, 'تغيّرت البيانات. حدّث القائمة وحاول مجدداً.', 'The data changed. Refresh and try again.', 'Les données ont changé. Actualisez puis réessayez.')
        : _benefitText(context, 'تعذّر إكمال الإجراء.', 'Could not complete the action.', 'Impossible de terminer l’action.');
    _showMessage(message);
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      _benefitText(context, 'المزايا والتغطية', 'Benefits and coverage', 'Avantages et couverture'),
    ),
    content: SizedBox(
      width: 820,
      height: 620,
      child: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(_error!),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  key: const ValueKey('employee-benefits-refresh'),
                  onPressed: _load,
                  icon: const Icon(Icons.refresh),
                  label: Text(_benefitText(context, 'تحديث', 'Refresh', 'Actualiser')),
                ),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  '${widget.employee.employeeNo} · ${_benefitText(context, 'التسجيلات الحالية', 'Current enrollments', 'Inscriptions actuelles')}',
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (_canManageCatalog)
                      Chip(
                        avatar: const Icon(Icons.tune, size: 18),
                        label: Text(_benefitText(context, 'صلاحية إدارة الكتالوج', 'Catalog management access', 'Accès à la gestion du catalogue')),
                      ),
                    if (_canEnroll)
                      FilledButton.icon(
                        key: const ValueKey('employee-benefits-request'),
                        onPressed: _working ? null : _requestEnrollment,
                        icon: const Icon(Icons.add),
                        label: Text(_benefitText(context, 'طلب تسجيل', 'Request enrollment', 'Demander une inscription')),
                      ),
                    if (_canExportBranch && widget.employee.branchId != null)
                      OutlinedButton.icon(
                        key: const ValueKey('employee-benefits-export-branch'),
                        onPressed: _working ? null : () => _export(companyWide: false),
                        icon: const Icon(Icons.download_outlined),
                        label: Text(_benefitText(context, 'تصدير الفرع', 'Export branch', 'Exporter la succursale')),
                      ),
                    if (_canExportCompany)
                      OutlinedButton.icon(
                        key: const ValueKey('employee-benefits-export-company'),
                        onPressed: _working ? null : () => _export(companyWide: true),
                        icon: const Icon(Icons.download_outlined),
                        label: Text(_benefitText(context, 'تصدير الشركة', 'Export company', 'Exporter l’entreprise')),
                      ),
                    if (_canExportCompany || _canExportBranch)
                      SizedBox(
                        width: 190,
                        child: TextField(
                          key: const ValueKey('employee-benefits-export-as-of'),
                          controller: _asOf,
                          decoration: InputDecoration(
                            labelText: _benefitText(context, 'تاريخ التصدير', 'Export as-of date', 'Date de référence de l’export'),
                          ),
                        ),
                      ),
                    IconButton(
                      tooltip: _benefitText(context, 'تحديث', 'Refresh', 'Actualiser'),
                      onPressed: _working ? null : _load,
                      icon: const Icon(Icons.refresh),
                    ),
                  ],
                ),
                const Divider(height: 24),
                Text(
                  _benefitText(context, 'الخطط المتاحة', 'Plan catalog', 'Catalogue des régimes'),
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 6),
                _catalogSummary(),
                const Divider(height: 24),
                Text(
                  _benefitText(context, 'التسجيلات', 'Enrollments', 'Inscriptions'),
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 6),
                Expanded(child: _enrollmentList()),
              ],
            ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(_benefitText(context, 'إغلاق', 'Close', 'Fermer')),
      ),
    ],
  );

  Widget _catalogSummary() {
    final providers = _benefitRows(_catalog['providers']);
    final categories = _benefitRows(_catalog['coverage_categories']);
    final plans = _benefitRows(_catalog['plans']);
    if (plans.isEmpty) {
      return Text(
        _benefitText(context, 'لا توجد خطط في الكتالوج.', 'No plans are available in the catalog.', 'Aucun régime n’est disponible dans le catalogue.'),
      );
    }
    return Wrap(
      spacing: 8,
      runSpacing: 4,
      children: [
        for (final plan in plans)
          Chip(
            key: ValueKey('employee-benefit-plan-${plan['id']}'),
            label: Text(
              [
                _localizedName(plan),
                _lookupName(providers, plan['provider_id']),
                _lookupName(categories, plan['coverage_category_id']),
              ].where((part) => part.isNotEmpty).join(' · '),
            ),
          ),
      ],
    );
  }

  String _lookupName(List<Map<String, dynamic>> rows, Object? id) {
    final row = rows.where((row) => row['id'] == id).firstOrNull;
    return row == null ? '' : _localizedName(row);
  }

  Widget _enrollmentList() {
    if (_enrollments.isEmpty) {
      return Center(
        child: Text(
          _benefitText(context, 'لا توجد تسجيلات حالية.', 'No current enrollments.', 'Aucune inscription en cours.'),
        ),
      );
    }
    return ListView(
      children: [
        for (final enrollment in _enrollments)
          Card(
            key: ValueKey('employee-benefit-enrollment-${enrollment['id']}'),
            child: ListTile(
              title: Text(_planName(enrollment)),
              subtitle: Text(
                [
                  _statusLabel(enrollment['status'] as String?),
                  if (enrollment['effective_from'] is String)
                    '${_benefitText(context, 'من', 'From', 'Du')} ${enrollment['effective_from']}',
                  if (enrollment['effective_to'] is String)
                    '${_benefitText(context, 'إلى', 'To', 'Au')} ${enrollment['effective_to']}',
                  if (_canReview) ..._contributionDetails(enrollment),
                  if (_canReview)
                    ..._benefitRows(enrollment['dependents']).map(
                      (dependent) => [
                        dependent['name'],
                        dependent['relationship'],
                      ].whereType<String>().where((value) => value.isNotEmpty).join(' · '),
                    ),
                  if (_canReview)
                    ..._benefitRows(enrollment['documents']).map(
                      (document) => _benefitDocumentName(document),
                    ),
                ].join(' · '),
              ),
              trailing: Wrap(
                spacing: 2,
                children: [
                  IconButton(
                    key: ValueKey('employee-benefit-history-${enrollment['id']}'),
                    tooltip: _benefitText(context, 'السجل', 'History', 'Historique'),
                    onPressed: _working ? null : () => _showHistory(enrollment),
                    icon: const Icon(Icons.history),
                  ),
                  if (_canReview && enrollment['status'] == 'pending')
                    IconButton(
                      key: ValueKey('employee-benefit-activate-${enrollment['id']}'),
                      tooltip: _benefitText(context, 'تفعيل', 'Activate', 'Activer'),
                      onPressed: _working ? null : () => _changeStatus(enrollment, 'active'),
                      icon: const Icon(Icons.check_circle_outline),
                    ),
                  if (_canReview && enrollment['status'] == 'active')
                    IconButton(
                      key: ValueKey('employee-benefit-end-${enrollment['id']}'),
                      tooltip: _benefitText(context, 'إنهاء', 'End', 'Terminer'),
                      onPressed: _working ? null : () => _changeStatus(enrollment, 'ended'),
                      icon: const Icon(Icons.stop_circle_outlined),
                    ),
                  if (_canReview && enrollment['status'] == 'active')
                    IconButton(
                      key: ValueKey('employee-benefit-revise-${enrollment['id']}'),
                      tooltip: _benefitText(context, 'إنشاء نسخة جديدة', 'Create revision', 'Créer une révision'),
                      onPressed: _working ? null : () => _reviseEnrollment(enrollment),
                      icon: const Icon(Icons.edit_note_outlined),
                    ),
                  if (_canReview && enrollment['status'] != 'ended')
                    for (final document in _benefitRows(enrollment['documents']))
                      IconButton(
                        key: ValueKey('employee-benefit-document-${enrollment['id']}-${document['id']}'),
                        tooltip: _benefitText(context, 'تنزيل وثيقة مرتبطة', 'Download linked document', 'Télécharger le document lié'),
                        onPressed: _working ? null : () => _downloadBenefitDocument(enrollment, document),
                        icon: const Icon(Icons.download_outlined),
                      ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

enum _BenefitCatalogKind { provider, category, plan }

class EmployeeBenefitsCatalogDialog extends ConsumerStatefulWidget {
  const EmployeeBenefitsCatalogDialog({required this.company, super.key});

  final Company company;

  @override
  ConsumerState<EmployeeBenefitsCatalogDialog> createState() =>
      _EmployeeBenefitsCatalogDialogState();
}

class _EmployeeBenefitsCatalogDialogState
    extends ConsumerState<EmployeeBenefitsCatalogDialog> {
  Map<String, dynamic> _catalog = const {};
  bool _loading = true;
  bool _working = false;
  String? _error;

  bool get _canManage => _catalog['can_manage_catalog'] == true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final token = ref.read(sessionProvider);
    if (token == null) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final catalog = await ref
          .read(hostProvider)
          .employeeBenefitsCatalog(token, widget.company.id);
      if (!mounted) return;
      setState(() => _catalog = catalog);
    } on HostError catch (error) {
      if (!mounted) return;
      setState(
        () => _error = error.reason == ApiFailure.forbidden
            ? _benefitText(
                context,
                'لا تتوفر صلاحية عرض كتالوج المزايا.',
                'You do not have permission to view the benefits catalog.',
                'Vous n’êtes pas autorisé à consulter le catalogue des avantages.',
              )
            : _benefitText(
                context,
                'تعذّر تحميل كتالوج المزايا.',
                'Could not load the benefits catalog.',
                'Impossible de charger le catalogue des avantages.',
              ),
      );
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = _benefitText(
            context,
            'تعذّر تحميل كتالوج المزايا.',
            'Could not load the benefits catalog.',
            'Impossible de charger le catalogue des avantages.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _edit(
    _BenefitCatalogKind kind, {
    Map<String, dynamic>? item,
  }) async {
    if (!_canManage || _working) return;
    final editorData = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (context) => _BenefitCatalogEditor(
        kind: kind,
        item: item,
        providers: _benefitRows(_catalog['providers']),
        categories: _benefitRows(_catalog['coverage_categories']),
      ),
    );
    if (editorData == null || !mounted) return;
    final token = ref.read(sessionProvider);
    if (token == null) return;
    setState(() => _working = true);
    try {
      final host = ref.read(hostProvider);
      final operation = newOperationId();
      final isNew = item == null;
      final id = item?['id'] as String?;
      final version = item?['version'] as int?;
      switch (kind) {
        case _BenefitCatalogKind.provider:
          if (isNew) {
            await host.createBenefitProvider(
              token,
              widget.company.id,
              operation,
              fields: editorData,
            );
          } else if (id != null && version != null) {
            await host.updateBenefitProvider(
              token,
              widget.company.id,
              id,
              operation,
              version: version,
              fields: editorData,
            );
          }
        case _BenefitCatalogKind.category:
          if (isNew) {
            await host.createBenefitCoverageCategory(
              token,
              widget.company.id,
              operation,
              fields: editorData,
            );
          } else if (id != null && version != null) {
            await host.updateBenefitCoverageCategory(
              token,
              widget.company.id,
              id,
              operation,
              version: version,
              fields: editorData,
            );
          }
        case _BenefitCatalogKind.plan:
          if (isNew) {
            await host.createBenefitPlan(
              token,
              widget.company.id,
              operation,
              fields: editorData,
            );
          } else if (id != null && version != null) {
            await host.createBenefitPlanVersion(
              token,
              widget.company.id,
              id,
              operation,
              version: version,
              fields: editorData,
            );
          }
      }
      await _load();
      if (mounted) {
        _showMessage(
          _benefitText(
            context,
            'تم تحديث كتالوج المزايا.',
            'Benefits catalog updated.',
            'Catalogue des avantages mis à jour.',
          ),
        );
      }
    } catch (error) {
      if (mounted) _showError(error);
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _changeStatus(
    _BenefitCatalogKind kind,
    Map<String, dynamic> item,
  ) async {
    if (!_canManage || _working) return;
    final id = item['id'] as String?;
    final version = item['version'] as int?;
    if (id == null || version == null) return;
    final currentStatus = item['status'] as String?;
    final status = currentStatus == 'archived' ? 'active' : 'archived';
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          _benefitText(
            context,
            status == 'archived' ? 'أرشفة العنصر' : 'إعادة تفعيل العنصر',
            status == 'archived' ? 'Archive item' : 'Reactivate item',
            status == 'archived' ? 'Archiver l’élément' : 'Réactiver l’élément',
          ),
        ),
        content: Text(
          _benefitText(
            context,
            status == 'archived'
                ? 'ستبقى السجلات السابقة محفوظة.'
                : 'سيصبح العنصر نشطاً للاستخدام اللاحق.',
            status == 'archived'
                ? 'Existing records and snapshots will be preserved.'
                : 'The item will become available for future use.',
            status == 'archived'
                ? 'Les dossiers et instantanés existants seront conservés.'
                : 'L’élément sera disponible pour un usage futur.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(_benefitText(context, 'إلغاء', 'Cancel', 'Annuler')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(
              _benefitText(
                context,
                status == 'archived' ? 'أرشفة' : 'إعادة تفعيل',
                status == 'archived' ? 'Archive' : 'Reactivate',
                status == 'archived' ? 'Archiver' : 'Réactiver',
              ),
            ),
          ),
        ],
      ),
    );
    if (accepted != true || !mounted) return;
    final token = ref.read(sessionProvider);
    if (token == null) return;
    setState(() => _working = true);
    try {
      final host = ref.read(hostProvider);
      final operation = newOperationId();
      switch (kind) {
        case _BenefitCatalogKind.provider:
          await host.setBenefitProviderStatus(
            token,
            widget.company.id,
            id,
            operation,
            version: version,
            status: status,
          );
        case _BenefitCatalogKind.category:
          await host.setBenefitCoverageCategoryStatus(
            token,
            widget.company.id,
            id,
            operation,
            version: version,
            status: status,
          );
        case _BenefitCatalogKind.plan:
          await host.setBenefitPlanStatus(
            token,
            widget.company.id,
            id,
            operation,
            version: version,
            status: status,
          );
      }
      await _load();
    } catch (error) {
      if (mounted) _showError(error);
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  String _itemName(Map<String, dynamic> item) =>
      (item['name_${Localizations.localeOf(context).languageCode}'] as String?) ??
      (item['name_en'] as String?) ??
      (item['code'] as String?) ??
      '';

  String _itemStatus(String? status) => switch (status) {
    'active' => _benefitText(context, 'نشط', 'Active', 'Actif'),
    'archived' => _benefitText(context, 'مؤرشف', 'Archived', 'Archivé'),
    _ => _benefitText(context, 'غير معروف', 'Unknown', 'Inconnu'),
  };

  Widget _catalogSection(
    String title,
    _BenefitCatalogKind kind,
    List<Map<String, dynamic>> items,
  ) =>
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(title, style: Theme.of(context).textTheme.titleMedium),
              ),
              if (_canManage)
                IconButton(
                  key: ValueKey('benefit-catalog-add-${kind.name}'),
                  tooltip: _benefitText(context, 'إضافة', 'Add', 'Ajouter'),
                  onPressed: _working ? null : () => _edit(kind),
                  icon: const Icon(Icons.add),
                ),
            ],
          ),
          if (items.isEmpty)
            Padding(
              padding: const EdgeInsetsDirectional.only(start: 8, bottom: 8),
              child: Text(
                _benefitText(context, 'لا توجد عناصر.', 'No items.', 'Aucun élément.'),
              ),
            )
          else
            for (final item in items)
              ListTile(
                dense: true,
                title: Text(_itemName(item)),
                subtitle: Text(
                  [
                    item['code'],
                    _itemStatus(item['status'] as String?),
                    if (kind == _BenefitCatalogKind.plan) item['effective_from'],
                  ].whereType<String>().join(' · '),
                  textDirection: TextDirection.ltr,
                ),
                trailing: _canManage
                    ? Wrap(
                        spacing: 0,
                        children: [
                          if (kind != _BenefitCatalogKind.plan ||
                              item['status'] == 'active')
                            IconButton(
                              key: ValueKey('benefit-catalog-edit-${kind.name}-${item['id']}'),
                              tooltip: _benefitText(context, 'تعديل', 'Edit', 'Modifier'),
                              onPressed: _working ? null : () => _edit(kind, item: item),
                              icon: const Icon(Icons.edit_outlined),
                            ),
                          IconButton(
                            key: ValueKey('benefit-catalog-status-${kind.name}-${item['id']}'),
                            tooltip: item['status'] == 'archived'
                                ? _benefitText(context, 'إعادة تفعيل', 'Reactivate', 'Réactiver')
                                : _benefitText(context, 'أرشفة', 'Archive', 'Archiver'),
                            onPressed: _working ? null : () => _changeStatus(kind, item),
                            icon: Icon(
                              item['status'] == 'archived'
                                  ? Icons.unarchive_outlined
                                  : Icons.archive_outlined,
                            ),
                          ),
                        ],
                      )
                    : null,
              ),
        ],
      );

  void _showError(Object error) {
    final message = error is HostError && error.reason == ApiFailure.forbidden
        ? _benefitText(context, 'لا تتوفر صلاحية لهذا الإجراء.', 'You do not have permission for this action.', 'Vous n’êtes pas autorisé à effectuer cette action.')
        : error is HostError && error.reason == ApiFailure.conflict
        ? _benefitText(context, 'تغيّرت بيانات الكتالوج. حدّث الصفحة وحاول مجدداً.', 'Catalog data changed. Refresh and try again.', 'Le catalogue a changé. Actualisez puis réessayez.')
        : _benefitText(context, 'تعذّر إكمال الإجراء.', 'Could not complete the action.', 'Impossible de terminer l’action.');
    _showMessage(message);
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(_benefitText(context, 'كتالوج المزايا', 'Benefits catalog', 'Catalogue des avantages')),
    content: SizedBox(
      width: 860,
      height: 650,
      child: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(_error!),
                OutlinedButton.icon(
                  onPressed: _load,
                  icon: const Icon(Icons.refresh),
                  label: Text(_benefitText(context, 'تحديث', 'Refresh', 'Actualiser')),
                ),
              ],
            )
          : !_canManage
          ? Center(
              child: Text(
                _benefitText(context, 'لا تتوفر صلاحية إدارة الكتالوج.', 'You do not have catalog management access.', 'Vous ne disposez pas de l’accès à la gestion du catalogue.'),
              ),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  _benefitText(
                    context,
                    'تُنشئ تغييرات الخطط نسخاً جديدة وتحافظ على لقطات التسجيلات السابقة. المبالغ ثابتة كما أُدخلت ولا تُحسب هنا.',
                    'Plan edits create versions and preserve prior enrollment snapshots. Fixed amounts are stored as entered; no calculation is performed here.',
                    'Les modifications créent des versions et conservent les instantanés antérieurs. Les montants fixes sont enregistrés tels que saisis, sans calcul.',
                  ),
                ),
                const Divider(),
                Expanded(
                  child: ListView(
                    children: [
                      _catalogSection(
                        _benefitText(context, 'مقدمو التغطية', 'Providers', 'Prestataires'),
                        _BenefitCatalogKind.provider,
                        _benefitRows(_catalog['providers']),
                      ),
                      const Divider(),
                      _catalogSection(
                        _benefitText(context, 'فئات التغطية', 'Coverage categories', 'Catégories de couverture'),
                        _BenefitCatalogKind.category,
                        _benefitRows(_catalog['coverage_categories']),
                      ),
                      const Divider(),
                      _catalogSection(
                        _benefitText(context, 'الخطط', 'Plans', 'Régimes'),
                        _BenefitCatalogKind.plan,
                        _benefitRows(_catalog['plans']),
                      ),
                    ],
                  ),
                ),
              ],
            ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(_benefitText(context, 'إغلاق', 'Close', 'Fermer')),
      ),
    ],
  );
}

class _BenefitCatalogEditor extends StatefulWidget {
  const _BenefitCatalogEditor({
    required this.kind,
    required this.providers,
    required this.categories,
    this.item,
  });

  final _BenefitCatalogKind kind;
  final Map<String, dynamic>? item;
  final List<Map<String, dynamic>> providers;
  final List<Map<String, dynamic>> categories;

  @override
  State<_BenefitCatalogEditor> createState() => _BenefitCatalogEditorState();
}

class _BenefitCatalogEditorState extends State<_BenefitCatalogEditor> {
  late final TextEditingController _code;
  late final TextEditingController _nameAr;
  late final TextEditingController _nameEn;
  late final TextEditingController _nameFr;
  late final TextEditingController _effectiveFrom;
  late final TextEditingController _effectiveTo;
  late final TextEditingController _employeeAmount;
  late final TextEditingController _employerAmount;
  late final TextEditingController _currency;
  String? _providerId;
  String? _categoryId;
  bool _dependentsRequired = false;

  bool get _isPlan => widget.kind == _BenefitCatalogKind.plan;
  bool get _isVersion => _isPlan && widget.item != null;

  @override
  void initState() {
    super.initState();
    final item = widget.item ?? const <String, dynamic>{};
    _code = TextEditingController(text: item['code'] as String? ?? '');
    _nameAr = TextEditingController(text: item['name_ar'] as String? ?? '');
    _nameEn = TextEditingController(text: item['name_en'] as String? ?? '');
    _nameFr = TextEditingController(text: item['name_fr'] as String? ?? '');
    _effectiveFrom = TextEditingController(
      text: item['effective_from'] as String? ?? _benefitDate(DateTime.now()),
    );
    _effectiveTo = TextEditingController(text: item['effective_to'] as String? ?? '');
    _employeeAmount = TextEditingController(
      text: item['employee_contribution_minor']?.toString() ?? '',
    );
    _employerAmount = TextEditingController(
      text: item['employer_contribution_minor']?.toString() ?? '',
    );
    _currency = TextEditingController(text: item['currency'] as String? ?? '');
    final activeProviderIds = widget.providers
        .where((row) => row['status'] == 'active')
        .map((row) => row['id'])
        .toSet();
    final activeCategoryIds = widget.categories
        .where((row) => row['status'] == 'active')
        .map((row) => row['id'])
        .toSet();
    final initialProviderId = item['provider_id'] as String?;
    final initialCategoryId = item['coverage_category_id'] as String?;
    _providerId = activeProviderIds.contains(initialProviderId)
        ? initialProviderId
        : null;
    _categoryId = activeCategoryIds.contains(initialCategoryId)
        ? initialCategoryId
        : null;
    _dependentsRequired = item['dependents_required'] == true;
  }

  @override
  void dispose() {
    _code.dispose();
    _nameAr.dispose();
    _nameEn.dispose();
    _nameFr.dispose();
    _effectiveFrom.dispose();
    _effectiveTo.dispose();
    _employeeAmount.dispose();
    _employerAmount.dispose();
    _currency.dispose();
    super.dispose();
  }

  bool get _valid {
    final employeeAmount = _employeeAmount.text.trim();
    final employerAmount = _employerAmount.text.trim();
    final currency = _currency.text.trim().toUpperCase();
    final hasAmount = employeeAmount.isNotEmpty || employerAmount.isNotEmpty;
    final effectiveFrom = _effectiveFrom.text.trim();
    final effectiveTo = _effectiveTo.text.trim();
    bool validMinor(String value) {
      final amount = int.tryParse(value);
      return amount != null && amount >= 0 && amount <= 9000000000000000;
    }

    return (_isVersion || _code.text.trim().isNotEmpty) &&
        _nameAr.text.trim().isNotEmpty &&
        _nameEn.text.trim().isNotEmpty &&
        _nameFr.text.trim().isNotEmpty &&
        (!_isPlan ||
            (_providerId != null &&
                _categoryId != null &&
                _isBenefitDate(effectiveFrom) &&
                (effectiveTo.isEmpty ||
                    (_isBenefitDate(effectiveTo) &&
                        effectiveTo.compareTo(effectiveFrom) >= 0)) &&
                (employeeAmount.isEmpty || validMinor(employeeAmount)) &&
                (employerAmount.isEmpty || validMinor(employerAmount)) &&
                (currency.isEmpty || RegExp(r'^[A-Z]{3}$').hasMatch(currency)) &&
                (!hasAmount || currency.isNotEmpty)));
  }

  Map<String, dynamic> _values() {
    final values = <String, dynamic>{
      if (!_isVersion) 'code': _code.text.trim(),
      'name_ar': _nameAr.text.trim(),
      'name_en': _nameEn.text.trim(),
      'name_fr': _nameFr.text.trim(),
    };
    if (_isPlan) {
      values.addAll({
        'provider_id': _providerId,
        'coverage_category_id': _categoryId,
        'effective_from': _effectiveFrom.text.trim(),
        if (_effectiveTo.text.trim().isNotEmpty)
          'effective_to': _effectiveTo.text.trim(),
        'dependents_required': _dependentsRequired,
        if (_employeeAmount.text.trim().isNotEmpty)
          'employee_contribution_minor': int.parse(_employeeAmount.text.trim()),
        if (_employerAmount.text.trim().isNotEmpty)
          'employer_contribution_minor': int.parse(_employerAmount.text.trim()),
        if (_currency.text.trim().isNotEmpty)
          'currency': _currency.text.trim().toUpperCase(),
      });
    }
    return values;
  }

  Widget _field(
    TextEditingController controller,
    String key,
    String label, {
    TextInputType? keyboardType,
  }) =>
      TextField(
        key: ValueKey(key),
        controller: controller,
        onChanged: (_) => setState(() {}),
        keyboardType: keyboardType,
        decoration: InputDecoration(labelText: label),
      );

  @override
  Widget build(BuildContext context) {
    final lang = Localizations.localeOf(context).languageCode;
    String name(Map<String, dynamic> row) =>
        (row['name_$lang'] as String?) ??
        (row['name_en'] as String?) ??
        (row['code'] as String?) ??
        '';
    final kindLabel = switch (widget.kind) {
      _BenefitCatalogKind.provider => _benefitText(context, 'مقدم التغطية', 'Provider', 'Prestataire'),
      _BenefitCatalogKind.category => _benefitText(context, 'فئة التغطية', 'Coverage category', 'Catégorie de couverture'),
      _BenefitCatalogKind.plan => _benefitText(context, 'خطة', 'Plan', 'Régime'),
    };
    return AlertDialog(
      title: Text(
        _benefitText(
          context,
          widget.item == null ? 'إضافة $kindLabel' : 'تعديل $kindLabel',
          widget.item == null ? 'Add $kindLabel' : 'Edit $kindLabel',
          widget.item == null ? 'Ajouter · $kindLabel' : 'Modifier · $kindLabel',
        ),
      ),
      content: SizedBox(
        width: 560,
        height: 580,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!_isVersion)
                _field(
                  _code,
                  'benefit-catalog-code',
                  _benefitText(context, 'الرمز', 'Code', 'Code'),
                ),
              _field(_nameAr, 'benefit-catalog-name-ar', 'العربية'),
              _field(_nameEn, 'benefit-catalog-name-en', 'English'),
              _field(_nameFr, 'benefit-catalog-name-fr', 'Français'),
              if (_isPlan) ...[
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  key: const ValueKey('benefit-catalog-provider'),
                  initialValue: _providerId,
                  decoration: InputDecoration(
                    labelText: _benefitText(context, 'مقدم التغطية', 'Provider', 'Prestataire'),
                  ),
                  items: [
                    for (final row in widget.providers
                        .where((row) => row['status'] == 'active'))
                      DropdownMenuItem<String>(
                        value: row['id'] as String,
                        child: Text(name(row)),
                      ),
                  ],
                  onChanged: (value) => setState(() => _providerId = value),
                ),
                DropdownButtonFormField<String>(
                  key: const ValueKey('benefit-catalog-category'),
                  initialValue: _categoryId,
                  decoration: InputDecoration(
                    labelText: _benefitText(context, 'فئة التغطية', 'Coverage category', 'Catégorie de couverture'),
                  ),
                  items: [
                    for (final row in widget.categories
                        .where((row) => row['status'] == 'active'))
                      DropdownMenuItem<String>(
                        value: row['id'] as String,
                        child: Text(name(row)),
                      ),
                  ],
                  onChanged: (value) => setState(() => _categoryId = value),
                ),
                _field(
                  _effectiveFrom,
                  'benefit-catalog-effective-from',
                  _benefitText(context, 'ساري من', 'Effective from', 'Valable dès'),
                ),
                _field(
                  _effectiveTo,
                  'benefit-catalog-effective-to',
                  _benefitText(context, 'ساري حتى (اختياري)', 'Effective to (optional)', 'Valable jusqu’au (facultatif)'),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(_benefitText(context, 'جمع بيانات المُعال عند التسجيل', 'Collect dependent details', 'Collecter les renseignements sur une personne à charge')),
                  subtitle: Text(
                    _benefitText(
                      context,
                      'هذا الإعداد يحدد جمع البيانات فقط، ولا يحدد الأهلية.',
                      'This flag controls data collection only; it does not define eligibility.',
                      'Ce paramètre concerne uniquement la collecte des données, pas l’admissibilité.',
                    ),
                  ),
                  value: _dependentsRequired,
                  onChanged: (value) => setState(() => _dependentsRequired = value),
                ),
                _field(
                  _employeeAmount,
                  'benefit-catalog-employee-amount',
                  _benefitText(context, 'مساهمة الموظف (وحدات صغرى، اختياري)', 'Employee contribution (minor units, optional)', 'Contribution salarié (unités mineures, facultatif)'),
                  keyboardType: TextInputType.number,
                ),
                _field(
                  _employerAmount,
                  'benefit-catalog-employer-amount',
                  _benefitText(context, 'مساهمة جهة العمل (وحدات صغرى، اختياري)', 'Employer contribution (minor units, optional)', 'Contribution employeur (unités mineures, facultatif)'),
                  keyboardType: TextInputType.number,
                ),
                _field(
                  _currency,
                  'benefit-catalog-currency',
                  _benefitText(context, 'رمز العملة (مطلوب عند إدخال المساهمة)', 'Currency code (required with an amount)', 'Code devise (requis avec un montant)'),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(_benefitText(context, 'إلغاء', 'Cancel', 'Annuler')),
        ),
        FilledButton(
          key: const ValueKey('benefit-catalog-save'),
          onPressed: _valid ? () => Navigator.pop(context, _values()) : null,
          child: Text(_benefitText(context, 'حفظ', 'Save', 'Enregistrer')),
        ),
      ],
    );
  }
}

class _BenefitEnrollmentDialog extends StatefulWidget {
  const _BenefitEnrollmentDialog({
    required this.plans,
    required this.localizedName,
    required this.allowDocumentSelection,
    required this.availableDocuments,
    this.isRevision = false,
    this.initialEffectiveFrom,
    this.initialDependents = const [],
    this.initialDocuments = const [],
  });

  final List<Map<String, dynamic>> plans;
  final String Function(Map<String, dynamic>) localizedName;
  final bool allowDocumentSelection;
  final List<Map<String, dynamic>> availableDocuments;
  final bool isRevision;
  final String? initialEffectiveFrom;
  final List<Map<String, dynamic>> initialDependents;
  final List<Map<String, dynamic>> initialDocuments;

  @override
  State<_BenefitEnrollmentDialog> createState() =>
      _BenefitEnrollmentDialogState();
}

class _BenefitEnrollmentDialogState extends State<_BenefitEnrollmentDialog> {
  late final TextEditingController _date;
  final List<_BenefitDependentFields> _dependents = [];
  final Set<String> _documentIds = {};
  String? _planId;

  @override
  void initState() {
    super.initState();
    _date = TextEditingController(
      text: widget.initialEffectiveFrom ?? _benefitDate(DateTime.now()),
    );
    for (final dependent in widget.initialDependents) {
      _dependents.add(
        _BenefitDependentFields(
          dependent['name'] as String? ?? '',
          dependent['relationship'] as String? ?? '',
        ),
      );
    }
    _documentIds.addAll(
      widget.initialDocuments
          .map((document) => document['id'] as String?)
          .whereType<String>(),
    );
  }

  @override
  void dispose() {
    _date.dispose();
    for (final dependent in _dependents) {
      dependent.dispose();
    }
    super.dispose();
  }

  Map<String, dynamic>? get _selectedPlan => widget.plans
      .where((plan) => plan['id'] == _planId)
      .firstOrNull;

  bool get _requiresDependent =>
      _selectedPlan?['dependents_required'] == true;

  bool get _canSubmit =>
      _planId != null &&
      _isBenefitDate(_date.text.trim()) &&
      _dependents.length <= 20 &&
      _documentIds.length <= 20 &&
      (!_requiresDependent || _dependents.isNotEmpty) &&
      _dependents.every(
        (dependent) =>
            dependent.name.text.trim().isNotEmpty &&
            dependent.relationship.text.trim().isNotEmpty,
      );

  String _documentName(Map<String, dynamic> document) {
    final metadata = _benefitMap(document['metadata']);
    return (metadata['file_name'] as String?) ??
        (document['file_name'] as String?) ??
        (document['id'] as String?) ??
        '';
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      widget.isRevision
          ? _benefitText(context, 'تعديل تسجيل المزايا', 'Revise benefit enrollment', 'Modifier l’inscription aux avantages')
          : _benefitText(context, 'طلب تسجيل في خطة', 'Request plan enrollment', 'Demander une inscription à un régime'),
    ),
    content: SizedBox(
      width: 520,
      height: 540,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            DropdownButtonFormField<String>(
              key: const ValueKey('employee-benefits-plan-selection'),
              initialValue: _planId,
              decoration: InputDecoration(
                labelText: _benefitText(context, 'الخطة', 'Plan', 'Régime'),
              ),
              items: [
                for (final plan in widget.plans.where((plan) => plan['status'] == 'active'))
                  DropdownMenuItem(
                    value: plan['id'] as String,
                    child: Text(widget.localizedName(plan)),
                  ),
              ],
              onChanged: (value) => setState(() {
                _planId = value;
                if (_requiresDependent && _dependents.isEmpty) {
                  _dependents.add(_BenefitDependentFields('', ''));
                }
              }),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('employee-benefits-effective-from'),
              controller: _date,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: _benefitText(context, 'تاريخ السريان', 'Effective from', 'À compter du'),
              ),
            ),
            if (_requiresDependent || _dependents.isNotEmpty) ...[
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: Text(_benefitText(context, 'المعالون', 'Dependents', 'Personnes à charge')),
                  ),
                  IconButton(
                    key: const ValueKey('employee-benefits-dependent-add'),
                    tooltip: _dependents.length >= 20
                        ? _benefitText(context, 'الحد الأقصى 20 مُعالاً', 'Maximum 20 dependents', 'Maximum de 20 personnes à charge')
                        : _benefitText(context, 'إضافة مُعال', 'Add dependent', 'Ajouter une personne à charge'),
                    onPressed: _dependents.length >= 20
                        ? null
                        : () => setState(
                            () => _dependents.add(_BenefitDependentFields('', '')),
                          ),
                    icon: const Icon(Icons.add),
                  ),
                ],
              ),
              Text(
                _benefitText(context, 'الحد الأقصى 20 مُعالاً.', 'Maximum 20 dependents.', 'Maximum de 20 personnes à charge.'),
              ),
              for (var index = 0; index < _dependents.length; index++)
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        key: ValueKey(index == 0
                            ? 'employee-benefits-dependent-name'
                            : 'employee-benefits-dependent-name-$index'),
                        controller: _dependents[index].name,
                        onChanged: (_) => setState(() {}),
                        decoration: InputDecoration(
                          labelText: _benefitText(context, 'اسم المُعال', 'Dependent name', 'Nom de la personne à charge'),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        key: ValueKey(index == 0
                            ? 'employee-benefits-dependent-relationship'
                            : 'employee-benefits-dependent-relationship-$index'),
                        controller: _dependents[index].relationship,
                        onChanged: (_) => setState(() {}),
                        decoration: InputDecoration(
                          labelText: _benefitText(context, 'صلة القرابة', 'Relationship', 'Lien de parenté'),
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: _benefitText(context, 'إزالة', 'Remove', 'Supprimer'),
                      onPressed: () => setState(() {
                        _dependents.removeAt(index).dispose();
                      }),
                      icon: const Icon(Icons.remove_circle_outline),
                    ),
                  ],
                ),
            ],
            if (widget.allowDocumentSelection) ...[
              const Divider(),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: Text(_benefitText(context, 'ربط وثائق الموظف الموجودة', 'Link existing employee documents', 'Lier des documents salarié existants')),
              ),
              if (widget.availableDocuments.isEmpty)
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Text(_benefitText(context, 'لا توجد وثائق متاحة.', 'No documents are available.', 'Aucun document disponible.')),
                )
              if (widget.availableDocuments.isNotEmpty &&
                  _documentIds.length >= 20)
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Text(
                    _benefitText(context, 'الحد الأقصى 20 وثيقة.', 'Maximum 20 documents.', 'Maximum de 20 documents.'),
                  ),
                ),
              for (final document in widget.availableDocuments)
                CheckboxListTile(
                  key: ValueKey('employee-benefits-document-${document['id']}'),
                  dense: true,
                  value: _documentIds.contains(document['id']),
                  title: Text(_documentName(document)),
                  onChanged: !_documentIds.contains(document['id']) &&
                          _documentIds.length >= 20
                      ? null
                      : (selected) => setState(() {
                          final id = document['id'] as String?;
                          if (id == null) return;
                          if (selected == true) {
                            _documentIds.add(id);
                          } else {
                            _documentIds.remove(id);
                          }
                        }),
                ),
            ],
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(_benefitText(context, 'إلغاء', 'Cancel', 'Annuler')),
      ),
      FilledButton(
        key: const ValueKey('employee-benefits-submit'),
        onPressed: !_canSubmit
            ? null
            : () => Navigator.pop(
                context,
                (
                  planId: _planId!,
                  effectiveFrom: _date.text.trim(),
                  dependents: [
                    for (final dependent in _dependents)
                      {
                        'name': dependent.name.text.trim(),
                        'relationship': dependent.relationship.text.trim(),
                      },
                  ],
                  documentIds: _documentIds.toList(),
                ),
              ),
        child: Text(
          widget.isRevision
              ? _benefitText(context, 'حفظ التعديل', 'Save revision', 'Enregistrer la révision')
              : _benefitText(context, 'إرسال الطلب', 'Submit request', 'Envoyer la demande'),
        ),
      ),
    ],
  );
}

class _BenefitDependentFields {
  _BenefitDependentFields(String name, String relationship)
    : name = TextEditingController(text: name),
      relationship = TextEditingController(text: relationship);

  final TextEditingController name;
  final TextEditingController relationship;

  void dispose() {
    name.dispose();
    relationship.dispose();
  }
}

class _BenefitStatusDialog extends StatefulWidget {
  const _BenefitStatusDialog({required this.status});

  final String status;

  @override
  State<_BenefitStatusDialog> createState() => _BenefitStatusDialogState();
}

class _BenefitStatusDialogState extends State<_BenefitStatusDialog> {
  final _date = TextEditingController(text: _benefitDate(DateTime.now()));
  final _reason = TextEditingController();

  @override
  void dispose() {
    _date.dispose();
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      widget.status == 'active'
          ? _benefitText(context, 'مراجعة طلب التسجيل', 'Review enrollment', 'Réviser l’inscription')
          : _benefitText(context, 'إنهاء التسجيل', 'End enrollment', 'Terminer l’inscription'),
    ),
    content: SizedBox(
      width: 440,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            key: const ValueKey('employee-benefits-status-effective-on'),
            controller: _date,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              labelText: _benefitText(context, 'تاريخ السريان', 'Effective on', 'À compter du'),
            ),
          ),
          TextField(
            key: const ValueKey('employee-benefits-status-reason'),
            controller: _reason,
            maxLength: 500,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              labelText: _benefitText(context, 'السبب', 'Reason', 'Motif'),
            ),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(_benefitText(context, 'إلغاء', 'Cancel', 'Annuler')),
      ),
      FilledButton(
        key: const ValueKey('employee-benefits-status-submit'),
        onPressed: !_isBenefitDate(_date.text.trim()) ||
                _reason.text.trim().isEmpty
            ? null
            : () => Navigator.pop(
                context,
                (effectiveOn: _date.text.trim(), reason: _reason.text.trim()),
              ),
        child: Text(_benefitText(context, 'حفظ', 'Save', 'Enregistrer')),
      ),
    ],
  );
}
