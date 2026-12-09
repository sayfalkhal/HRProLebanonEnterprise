import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/providers.dart';
import '../data/branch_record.dart';
import '../data/host_client.dart';

String _bulkText(BuildContext context, String ar, String en, String fr) =>
    switch (Localizations.localeOf(context).languageCode) {
      'ar' => ar,
      'fr' => fr,
      _ => en,
    };

class EmployeeBulkEditDialog extends ConsumerStatefulWidget {
  const EmployeeBulkEditDialog({
    required this.company,
    required this.employees,
    super.key,
  });

  final Company company;
  final List<EmployeeRecord> employees;

  @override
  ConsumerState<EmployeeBulkEditDialog> createState() =>
      _EmployeeBulkEditDialogState();
}

class _EmployeeBulkEditDialogState
    extends ConsumerState<EmployeeBulkEditDialog> {
  final _jobTitle = TextEditingController();
  final _workLocation = TextEditingController();
  var _setJobTitle = false;
  var _setWorkLocation = false;
  var _setEmploymentType = false;
  var _setAttendanceMethod = false;
  var _employmentType = '';
  var _attendanceMethod = '';
  var _reviewing = false;
  var _applying = false;
  var _complete = false;
  var _succeeded = 0;
  var _conflicts = 0;
  var _failed = 0;
  String? _error;
  String? _batchError;
  final Map<String, String> _results = {};
  final Map<String, String> _operationIds = {};

  @override
  void dispose() {
    _jobTitle.dispose();
    _workLocation.dispose();
    super.dispose();
  }

  Map<String, Object?> _changes() => {
    if (_setJobTitle) 'job_title': _jobTitle.text.trim(),
    if (_setWorkLocation) 'work_location': _workLocation.text.trim(),
    if (_setEmploymentType) 'employment_type': _employmentType,
    if (_setAttendanceMethod) 'attendance_method': _attendanceMethod,
  };

  bool _valid() {
    if (_changes().isEmpty) {
      _error = _bulkText(
        context,
        'اختر حقلاً واحداً على الأقل للتعديل.',
        'Choose at least one field to change.',
        'Choisissez au moins un champ à modifier.',
      );
      return false;
    }
    if ((_setJobTitle && _jobTitle.text.trim().runes.length > 120) ||
        (_setWorkLocation && _workLocation.text.trim().runes.length > 160) ||
        (_setJobTitle && _jobTitle.text.contains('\u0000')) ||
        (_setWorkLocation && _workLocation.text.contains('\u0000'))) {
      _error = _bulkText(
        context,
        'تجاوز أحد الحقول الحد المسموح.',
        'One of the fields exceeds its allowed length.',
        'Un champ dépasse la longueur autorisée.',
      );
      return false;
    }
    _error = null;
    return true;
  }

  void _review() {
    if (!_valid()) {
      setState(() {});
      return;
    }
    setState(() => _reviewing = true);
  }

  Future<void> _apply() async {
    if (_applying || !_valid()) {
      setState(() {});
      return;
    }
    if (widget.employees.length > 500) {
      setState(() {
        _batchError = _bulkText(
          context,
          'الحد الأقصى 500 موظف في الدفعة. حدّد عدداً أقل.',
          'The batch limit is 500 employees. Select fewer employees.',
          'Le lot est limité à 500 salariés. Sélectionnez-en moins.',
        );
      });
      return;
    }
    final token = ref.read(sessionProvider);
    if (token == null) {
      setState(() {
        _batchError = _bulkText(
          context,
          'انتهت الجلسة. سجّل الدخول مجدداً.',
          'Your session ended. Sign in again.',
          'Votre session a expiré. Reconnectez-vous.',
        );
      });
      return;
    }
    final changes = _changes();
    for (final employee in widget.employees) {
      _operationIds.putIfAbsent(employee.id, newOperationId);
    }
    setState(() {
      _applying = true;
      _error = null;
      _batchError = null;
      _succeeded = 0;
      _conflicts = 0;
      _failed = 0;
      _results.clear();
    });
    try {
      final rows = [
        for (final employee in widget.employees)
          <String, Object?>{
            'operation_id': _operationIds[employee.id]!,
            'employee_id': employee.id,
            'expected_version': employee.version,
            'employee_no': employee.employeeNo,
            'hire_date': employee.hireDate,
            'branch_id': employee.branchId,
            'organization_unit_id': employee.organizationUnitId,
            'personal': Map<String, dynamic>.from(
              employee.personal ?? const <String, dynamic>{},
            )..addAll(changes),
          },
      ];
      final results = await ref
          .read(hostProvider)
          .batchEmployees(
            token,
            widget.company.id,
            mode: 'update',
            rows: rows,
          );
      if (!mounted) return;
      final resultByEmployee = <String, String>{};
      var succeeded = 0;
      var conflicts = 0;
      var failed = 0;
      final seenRows = <int>{};
      for (final result in results) {
        final rowIndex = result.rowIndex;
        if (rowIndex < 0 ||
            rowIndex >= widget.employees.length ||
            !seenRows.add(rowIndex)) {
          throw const FormatException('Invalid bulk result rows');
        }
        final outcome = result.effectiveStatus;
        resultByEmployee[widget.employees[rowIndex].id] = outcome;
        if (outcome == 'updated' || outcome == 'replayed') {
          succeeded++;
        } else if (outcome == 'conflict') {
          conflicts++;
        } else {
          failed++;
        }
      }
      if (seenRows.length != widget.employees.length) {
        throw const FormatException('Incomplete bulk result rows');
      }
      setState(() {
        _results
          ..clear()
          ..addAll(resultByEmployee);
        _succeeded = succeeded;
        _conflicts = conflicts;
        _failed = failed;
        _applying = false;
        _complete = true;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _batchError = error is HostError && error.code == 'batch_too_large'
            ? _bulkText(
                context,
                'حجم الدفعة أكبر من الحد المسموح. حدّد موظفين أقل.',
                'The batch exceeds the request size limit. Select fewer employees.',
                'Le lot dépasse la taille autorisée. Sélectionnez moins de salariés.',
              )
            : _bulkText(
                context,
                'تعذّر تنفيذ الدفعة. لم تُعرض تفاصيل الموظفين؛ يمكنك إعادة المحاولة.',
                'The batch could not be completed. Employee details are unavailable; you can retry.',
                'Le traitement du lot a échoué. Les détails des salariés sont indisponibles ; vous pouvez réessayer.',
              );
        _applying = false;
        _complete = false;
        _succeeded = 0;
        _conflicts = 0;
        _failed = 0;
        _results.clear();
      });
    }
  }

  String _fieldLabel(String key) => switch (key) {
    'job_title' => _bulkText(context, 'المسمّى الوظيفي', 'Job title', 'Poste'),
    'work_location' => _bulkText(
      context,
      'موقع العمل',
      'Work location',
      'Lieu de travail',
    ),
    'employment_type' => _bulkText(
      context,
      'نوع التوظيف',
      'Employment type',
      'Type d’emploi',
    ),
    _ => _bulkText(
      context,
      'طريقة تسجيل الحضور',
      'Attendance method',
      'Méthode de présence',
    ),
  };

  String _enumLabel(String value) => switch (value) {
    '' => _bulkText(context, 'مسح القيمة', 'Clear value', 'Effacer la valeur'),
    'full_time' => _bulkText(context, 'دوام كامل', 'Full time', 'Temps plein'),
    'part_time' => _bulkText(
      context,
      'دوام جزئي',
      'Part time',
      'Temps partiel',
    ),
    'fixed_term' => _bulkText(
      context,
      'عقد محدد المدة',
      'Fixed term',
      'Durée déterminée',
    ),
    'temporary' => _bulkText(context, 'مؤقت', 'Temporary', 'Temporaire'),
    'contractor' => _bulkText(context, 'متعاقد', 'Contractor', 'Prestataire'),
    'device' => _bulkText(context, 'جهاز بصمة', 'Time clock', 'Pointeuse'),
    'mobile' => _bulkText(context, 'الهاتف', 'Mobile', 'Téléphone'),
    'manual' => _bulkText(context, 'يدوي', 'Manual', 'Manuelle'),
    'not_tracked' => _bulkText(
      context,
      'غير متابع',
      'Not tracked',
      'Non suivi',
    ),
    _ => value,
  };

  String _resultLabel(String result) => switch (result) {
    'updated' => _bulkText(context, 'تم التعديل', 'Updated', 'Modifié'),
    'replayed' => _bulkText(
      context,
      'تم تأكيد التعديل السابق',
      'Previous update confirmed',
      'Modification précédente confirmée',
    ),
    'conflict' => _bulkText(
      context,
      'تغيّرت بيانات الموظف؛ لم يُعدّل',
      'Record changed; not updated',
      'Dossier modifié; non mis à jour',
    ),
    'invalid' => _bulkText(
      context,
      'بيانات الموظف غير صالحة للتعديل',
      'Employee data is not valid for this update',
      'Les données du salarié ne sont pas valides pour cette modification',
    ),
    _ => _bulkText(context, 'تعذّر التعديل', 'Update failed', 'Échec'),
  };

  Widget _textField({
    required String key,
    required bool selected,
    required ValueChanged<bool?> onChanged,
    required String label,
    required TextEditingController controller,
    required int maxLength,
  }) => Row(
    crossAxisAlignment: CrossAxisAlignment.center,
    children: [
      Checkbox(
        key: ValueKey('$key-checkbox'),
        value: selected,
        onChanged: _applying ? null : onChanged,
      ),
      Expanded(
        child: TextField(
          key: ValueKey(key),
          controller: controller,
          enabled: selected && !_applying,
          maxLength: maxLength,
          decoration: InputDecoration(
            labelText: label,
            helperText: _bulkText(
              context,
              'اتركه فارغاً لمسح القيمة.',
              'Leave empty to clear the value.',
              'Laissez vide pour effacer la valeur.',
            ),
          ),
        ),
      ),
    ],
  );

  Widget _choiceField({
    required String key,
    required bool selected,
    required ValueChanged<bool?> onChanged,
    required String label,
    required String value,
    required List<String> options,
    required ValueChanged<String?> onValueChanged,
  }) => Row(
    children: [
      Checkbox(
        key: ValueKey('$key-checkbox'),
        value: selected,
        onChanged: _applying ? null : onChanged,
      ),
      Expanded(
        child: DropdownButtonFormField<String>(
          key: ValueKey(key),
          initialValue: value,
          decoration: InputDecoration(labelText: label),
          items: [
            for (final option in options)
              DropdownMenuItem(value: option, child: Text(_enumLabel(option))),
          ],
          onChanged: selected && !_applying ? onValueChanged : null,
        ),
      ),
    ],
  );

  Widget _editContent() => SingleChildScrollView(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          _bulkText(
            context,
            'حدّد الحقول التي تريد تعميمها على الموظفين المحددين.',
            'Choose the fields to apply to all selected employees.',
            'Choisissez les champs à appliquer aux salariés sélectionnés.',
          ),
        ),
        const SizedBox(height: 12),
        _textField(
          key: 'bulk-job-title',
          selected: _setJobTitle,
          onChanged: (value) => setState(() => _setJobTitle = value ?? false),
          label: _fieldLabel('job_title'),
          controller: _jobTitle,
          maxLength: 120,
        ),
        _textField(
          key: 'bulk-work-location',
          selected: _setWorkLocation,
          onChanged: (value) =>
              setState(() => _setWorkLocation = value ?? false),
          label: _fieldLabel('work_location'),
          controller: _workLocation,
          maxLength: 160,
        ),
        _choiceField(
          key: 'bulk-employment-type',
          selected: _setEmploymentType,
          onChanged: (value) =>
              setState(() => _setEmploymentType = value ?? false),
          label: _fieldLabel('employment_type'),
          value: _employmentType,
          options: const [
            '',
            'full_time',
            'part_time',
            'fixed_term',
            'temporary',
            'contractor',
          ],
          onValueChanged: (value) =>
              setState(() => _employmentType = value ?? ''),
        ),
        _choiceField(
          key: 'bulk-attendance-method',
          selected: _setAttendanceMethod,
          onChanged: (value) =>
              setState(() => _setAttendanceMethod = value ?? false),
          label: _fieldLabel('attendance_method'),
          value: _attendanceMethod,
          options: const ['', 'not_tracked', 'device', 'mobile', 'manual'],
          onValueChanged: (value) =>
              setState(() => _attendanceMethod = value ?? ''),
        ),
        if (_error != null)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
      ],
    ),
  );

  Widget _reviewContent() {
    final changes = _changes();
    return ListView(
      shrinkWrap: true,
      children: [
        Text(
          _bulkText(
            context,
            'سيتم تطبيق التغييرات على ${widget.employees.length} موظفاً.',
            'These changes will be applied to ${widget.employees.length} employees.',
            'Ces changements seront appliqués à ${widget.employees.length} salariés.',
          ),
        ),
        const SizedBox(height: 12),
        for (final entry in changes.entries)
          ListTile(
            dense: true,
            title: Text(_fieldLabel(entry.key)),
            subtitle: Text(
              entry.value is String && (entry.value as String).isEmpty
                  ? _enumLabel('')
                  : entry.value.toString(),
            ),
          ),
        if (_batchError != null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(
              _batchError!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        if (!_complete)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(
              _bulkText(
                context,
                'يتحقق الخادم من صلاحية كل الموظفين قبل أي تعديل. رفض الصلاحية أو النطاق يتركهم دون تغيير؛ وتظهر نتائج الصفوف لأخطاء التحقق وتعارض الإصدار فقط.',
                'The server checks access for every employee before writing. An access or scope rejection leaves all unchanged; row results cover validation errors and version conflicts only.',
                'Le serveur vérifie les droits de tous les salariés avant toute écriture. Un refus d’accès ou de périmètre ne modifie aucun dossier ; les résultats par ligne concernent uniquement les validations et conflits de version.',
              ),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        if (_complete) ...[
          const Divider(),
          Text(
            _bulkText(
              context,
              'تم تعديل $_succeeded · تعارض $_conflicts · بيانات غير صالحة $_failed',
              'Updated $_succeeded · conflicts $_conflicts · invalid $_failed',
              'Modifiés $_succeeded · conflits $_conflicts · invalides $_failed',
            ),
            key: const ValueKey('bulk-edit-results-summary'),
          ),
          for (var index = 0; index < widget.employees.length; index++)
            ListTile(
              dense: true,
              title: Text(
                _bulkText(
                  context,
                  'الموظف ${index + 1}',
                  'Employee ${index + 1}',
                  'Salarié ${index + 1}',
                ),
              ),
              subtitle: Text(
                _resultLabel(_results[widget.employees[index].id] ?? 'failed'),
              ),
              leading: Icon(
                _results[widget.employees[index].id] == 'updated' ||
                        _results[widget.employees[index].id] == 'replayed'
                    ? Icons.check_circle_outline
                    : Icons.info_outline,
              ),
            ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      _bulkText(
        context,
        _complete ? 'نتيجة التعديل الجماعي' : 'تعديل جماعي للموظفين',
        _complete ? 'Bulk edit results' : 'Bulk edit employees',
        _complete ? 'Résultats de la modification' : 'Modification groupée',
      ),
    ),
    content: SizedBox(
      width: 620,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 620),
        child: _reviewing ? _reviewContent() : _editContent(),
      ),
    ),
    actions: [
      if (!_applying && !_complete)
        TextButton(
          onPressed: () {
            if (_reviewing) {
              setState(() {
                _reviewing = false;
                _error = null;
                _batchError = null;
                _operationIds.clear();
              });
            } else {
              Navigator.pop(context, false);
            }
          },
          child: Text(
            _bulkText(
              context,
              _reviewing ? 'رجوع' : 'إلغاء',
              _reviewing ? 'Back' : 'Cancel',
              _reviewing ? 'Retour' : 'Annuler',
            ),
          ),
        ),
      if (!_reviewing && !_complete)
        FilledButton(
          onPressed: _applying ? null : _review,
          child: Text(
            _bulkText(
              context,
              'مراجعة التغييرات',
              'Review changes',
              'Vérifier',
            ),
          ),
        ),
      if (_reviewing && !_complete)
        FilledButton(
          onPressed: _applying ? null : _apply,
          child: _applying
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(
                  _bulkText(
                    context,
                    'تطبيق على الموظفين',
                    'Apply to employees',
                    'Appliquer aux salariés',
                  ),
                ),
        ),
      if (_complete)
        FilledButton(
          onPressed: () => Navigator.pop(context, _succeeded > 0),
          child: Text(_bulkText(context, 'إغلاق', 'Close', 'Fermer')),
        ),
    ],
  );
}
