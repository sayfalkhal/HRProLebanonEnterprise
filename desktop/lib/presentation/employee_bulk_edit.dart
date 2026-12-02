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
  var _notSent = 0;
  String? _error;
  final Map<String, String> _results = {};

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
    final token = ref.read(sessionProvider);
    if (token == null) {
      setState(() {
        _error = _bulkText(
          context,
          'انتهت الجلسة. سجّل الدخول مجدداً.',
          'Your session ended. Sign in again.',
          'Votre session a expiré. Reconnectez-vous.',
        );
      });
      return;
    }
    final changes = _changes();
    setState(() {
      _applying = true;
      _error = null;
      _succeeded = 0;
      _conflicts = 0;
      _failed = 0;
      _notSent = 0;
      _results.clear();
    });
    var cursor = 0;
    var stop = false;

    Future<void> worker() async {
      while (!stop) {
        if (cursor >= widget.employees.length) return;
        final employee = widget.employees[cursor++];
        final personal = Map<String, dynamic>.from(
          employee.personal ?? const <String, dynamic>{},
        )..addAll(changes);
        final fields = <String, Object?>{
          'employee_no': employee.employeeNo,
          'hire_date': employee.hireDate,
          'branch_id': employee.branchId,
          'organization_unit_id': employee.organizationUnitId,
          'personal': personal,
        };
        try {
          await ref
              .read(hostProvider)
              .updateEmployee(
                token,
                widget.company.id,
                employee,
                newOperationId(),
                fields,
              );
          if (!mounted) return;
          setState(() {
            _results[employee.id] = 'updated';
            _succeeded++;
          });
        } catch (error) {
          if (!mounted) return;
          final reason = error is HostError ? error.reason : null;
          final result = switch (reason) {
            ApiFailure.conflict => 'conflict',
            ApiFailure.forbidden => 'permission',
            _ => 'failed',
          };
          setState(() {
            _results[employee.id] = result;
            if (result == 'conflict') {
              _conflicts++;
            } else {
              _failed++;
            }
          });
          if ({
            ApiFailure.unavailable,
            ApiFailure.unauthorized,
            ApiFailure.rateLimited,
            ApiFailure.forbidden,
          }.contains(reason)) {
            stop = true;
          }
        }
      }
    }

    await Future.wait(List.generate(3, (_) => worker()));
    if (!mounted) return;
    setState(() {
      for (final employee in widget.employees) {
        if (!_results.containsKey(employee.id)) {
          _results[employee.id] = 'not_sent';
          _notSent++;
        }
      }
      _applying = false;
      _complete = true;
    });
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
    'conflict' => _bulkText(
      context,
      'تغيّرت بيانات الموظف؛ لم يُعدّل',
      'Record changed; not updated',
      'Dossier modifié; non mis à jour',
    ),
    'permission' => _bulkText(
      context,
      'لا توجد صلاحية؛ توقّف التنفيذ',
      'Access denied; processing stopped',
      'Accès refusé; traitement arrêté',
    ),
    'not_sent' => _bulkText(
      context,
      'لم يُرسل بعد توقّف التنفيذ',
      'Not sent after processing stopped',
      'Non envoyé après l’arrêt',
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
        if (!_complete)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(
              _bulkText(
                context,
                'سيُحفظ كل موظف على حدة؛ عند التعارض أو انقطاع الاتصال قد تنجح بعض التعديلات فقط.',
                'Each employee is saved separately. A conflict or connection loss may leave a partial result.',
                'Chaque salarié est enregistré séparément. Un conflit ou une coupure peut produire un résultat partiel.',
              ),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        if (_complete) ...[
          const Divider(),
          Text(
            _bulkText(
              context,
              'تم تعديل $_succeeded · تعارض $_conflicts · فشل $_failed · لم يُرسل $_notSent',
              'Updated $_succeeded · conflicts $_conflicts · failed $_failed · not sent $_notSent',
              'Modifiés $_succeeded · conflits $_conflicts · échecs $_failed · non envoyés $_notSent',
            ),
            key: const ValueKey('bulk-edit-results-summary'),
          ),
          for (final employee in widget.employees)
            ListTile(
              dense: true,
              title: Text(employee.employeeNo),
              subtitle: Text(_resultLabel(_results[employee.id] ?? 'failed')),
              leading: Icon(
                _results[employee.id] == 'updated'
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
