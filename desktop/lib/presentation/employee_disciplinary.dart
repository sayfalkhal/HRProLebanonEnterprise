import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/providers.dart';
import '../data/branch_record.dart';
import '../data/host_client.dart';

String _disciplinaryText(
  BuildContext context,
  String ar,
  String en,
  String fr,
) => switch (Localizations.localeOf(context).languageCode) {
  'ar' => ar,
  'fr' => fr,
  _ => en,
};

String _disciplinaryDate(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

class EmployeeDisciplinaryDialog extends ConsumerStatefulWidget {
  const EmployeeDisciplinaryDialog({
    required this.company,
    required this.employee,
    required this.canManage,
    super.key,
  });

  final Company company;
  final EmployeeRecord employee;
  final bool canManage;

  @override
  ConsumerState<EmployeeDisciplinaryDialog> createState() =>
      _EmployeeDisciplinaryDialogState();
}

class _EmployeeDisciplinaryDialogState
    extends ConsumerState<EmployeeDisciplinaryDialog> {
  var _loading = true;
  String? _error;
  List<Map<String, dynamic>> _records = [];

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
      final records = await ref
          .read(hostProvider)
          .employeeDisciplinaryRecords(
            token,
            widget.company.id,
            widget.employee,
          );
      if (mounted) setState(() => _records = records);
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = _disciplinaryText(
            context,
            'تعذّر تحميل السجل. تحقق من صلاحيات البيانات الحساسة.',
            'Could not load disciplinary records. Check sensitive-data access.',
            'Impossible de charger le dossier. Vérifiez les accès.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _add() async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => _DisciplinaryRecordForm(
        company: widget.company,
        employee: widget.employee,
      ),
    );
    if (saved == true && mounted) await _load();
  }

  Future<void> _close(Map<String, dynamic> record) async {
    final note = await showDialog<String>(
      context: context,
      builder: (context) => _DisciplinaryCloseDialog(),
    );
    if (note == null) return;
    final token = ref.read(sessionProvider);
    if (token == null) return;
    try {
      await ref
          .read(hostProvider)
          .closeEmployeeDisciplinaryRecord(
            token,
            widget.company.id,
            widget.employee,
            record,
            newOperationId(),
            note,
          );
      if (mounted) await _load();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _disciplinaryText(
                context,
                'تعذّر إغلاق السجل.',
                'Could not close the record.',
                'Impossible de clôturer le dossier.',
              ),
            ),
          ),
        );
      }
    }
  }

  Future<void> _showHistory(Map<String, dynamic> record) async {
    final token = ref.read(sessionProvider);
    if (token == null) return;
    try {
      final events = await ref
          .read(hostProvider)
          .employeeDisciplinaryHistory(
            token,
            widget.company.id,
            widget.employee,
            record['id'] as String,
          );
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(
            _disciplinaryText(
              context,
              'سجل الحركات',
              'Record history',
              'Historique du dossier',
            ),
          ),
          content: SizedBox(
            width: 460,
            child: events.isEmpty
                ? Text(
                    _disciplinaryText(
                      context,
                      'لا توجد حركات مسجلة.',
                      'No history is available.',
                      'Aucun historique disponible.',
                    ),
                  )
                : ListView(
                    shrinkWrap: true,
                    children: [
                      for (final event in events)
                        ListTile(
                          leading: const Icon(Icons.history),
                          title: Text(
                            event['action'] == 'recorded'
                                ? _disciplinaryText(
                                    context,
                                    'تم تسجيل الملاحظة',
                                    'Record added',
                                    'Note enregistrée',
                                  )
                                : _disciplinaryText(
                                    context,
                                    'أُغلق السجل',
                                    'Record closed',
                                    'Dossier clôturé',
                                  ),
                          ),
                          subtitle: Text(
                            event['occurred_at'] as String,
                            textDirection: TextDirection.ltr,
                          ),
                        ),
                    ],
                  ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(
                _disciplinaryText(context, 'إغلاق', 'Close', 'Fermer'),
              ),
            ),
          ],
        ),
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _disciplinaryText(
                context,
                'تعذّر تحميل سجل الحركات.',
                'Could not load record history.',
                'Impossible de charger l’historique.',
              ),
            ),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) => Dialog(
    child: SizedBox(
      width: 900,
      height: 640,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 12, 8),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _disciplinaryText(
                          context,
                          'السجل التأديبي',
                          'Disciplinary record',
                          'Dossier disciplinaire',
                        ),
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      Text(widget.employee.employeeNo),
                    ],
                  ),
                ),
                IconButton(onPressed: _load, icon: const Icon(Icons.refresh)),
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _error != null
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(_error!),
                    ),
                  )
                : _records.isEmpty
                ? Center(
                    child: Text(
                      _disciplinaryText(
                        context,
                        'لا توجد سجلات.',
                        'No records.',
                        'Aucun dossier.',
                      ),
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.all(16),
                    itemCount: _records.length,
                    itemBuilder: (context, index) => _DisciplinaryRecordCard(
                      record: _records[index],
                      canManage: widget.canManage,
                      onClose: () => _close(_records[index]),
                      onHistory: () => _showHistory(_records[index]),
                    ),
                  ),
          ),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: Text(
                    _disciplinaryText(context, 'إغلاق', 'Close', 'Fermer'),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton.icon(
                  onPressed: widget.canManage ? _add : null,
                  icon: const Icon(Icons.add),
                  label: Text(
                    _disciplinaryText(
                      context,
                      'تسجيل ملاحظة',
                      'Add record',
                      'Ajouter une note',
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

class _DisciplinaryRecordCard extends StatelessWidget {
  const _DisciplinaryRecordCard({
    required this.record,
    required this.canManage,
    required this.onClose,
    required this.onHistory,
  });

  final Map<String, dynamic> record;
  final bool canManage;
  final VoidCallback onClose;
  final VoidCallback onHistory;

  @override
  Widget build(BuildContext context) {
    final details = Map<String, dynamic>.from(record['details'] as Map);
    final status = record['status'] as String;
    final category = switch (record['record_type']) {
      'conduct' => _disciplinaryText(context, 'سلوك', 'Conduct', 'Conduite'),
      'attendance' => _disciplinaryText(
        context,
        'حضور',
        'Attendance',
        'Présence',
      ),
      'safety' => _disciplinaryText(context, 'سلامة', 'Safety', 'Sécurité'),
      'policy' => _disciplinaryText(
        context,
        'سياسة داخلية',
        'Company policy',
        'Politique interne',
      ),
      _ => _disciplinaryText(context, 'أخرى', 'Other', 'Autre'),
    };
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              children: [
                Text(category, style: Theme.of(context).textTheme.titleMedium),
                Chip(
                  label: Text(
                    status == 'closed'
                        ? _disciplinaryText(
                            context,
                            'مغلق',
                            'Closed',
                            'Clôturé',
                          )
                        : _disciplinaryText(context, 'مفتوح', 'Open', 'Ouvert'),
                  ),
                ),
              ],
            ),
            Text(
              '${_disciplinaryText(context, 'التاريخ', 'Date', 'Date')}: ${record['recorded_on']}${record['follow_up_on'] == null ? '' : ' · ${_disciplinaryText(context, 'متابعة', 'Follow-up', 'Suivi')}: ${record['follow_up_on']}'}',
              textDirection: TextDirection.ltr,
            ),
            const SizedBox(height: 8),
            Text(details['summary'] as String),
            for (final pair in [
              (
                'employee_response',
                _disciplinaryText(
                  context,
                  'رد الموظف',
                  'Employee response',
                  'Réponse du salarié',
                ),
              ),
              (
                'management_notes',
                _disciplinaryText(
                  context,
                  'ملاحظات الإدارة',
                  'Management notes',
                  'Notes de gestion',
                ),
              ),
              (
                'action_recorded',
                _disciplinaryText(
                  context,
                  'الإجراء المسجل',
                  'Action recorded',
                  'Action enregistrée',
                ),
              ),
              (
                'case_reference',
                _disciplinaryText(
                  context,
                  'مرجع داخلي',
                  'Internal reference',
                  'Référence interne',
                ),
              ),
              (
                'closure_note',
                _disciplinaryText(
                  context,
                  'ملاحظة الإغلاق',
                  'Closure note',
                  'Note de clôture',
                ),
              ),
            ])
              if ((details[pair.$1] as String? ?? '').isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text('${pair.$2}: ${details[pair.$1]}'),
                ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                TextButton.icon(
                  onPressed: onHistory,
                  icon: const Icon(Icons.history),
                  label: Text(
                    _disciplinaryText(
                      context,
                      'السجل',
                      'History',
                      'Historique',
                    ),
                  ),
                ),
                if (canManage && status == 'open')
                  OutlinedButton.icon(
                    onPressed: onClose,
                    icon: const Icon(Icons.check_circle_outline),
                    label: Text(
                      _disciplinaryText(
                        context,
                        'إغلاق السجل',
                        'Close record',
                        'Clôturer le dossier',
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _DisciplinaryRecordForm extends ConsumerStatefulWidget {
  const _DisciplinaryRecordForm({
    required this.company,
    required this.employee,
  });
  final Company company;
  final EmployeeRecord employee;

  @override
  ConsumerState<_DisciplinaryRecordForm> createState() =>
      _DisciplinaryRecordFormState();
}

class _DisciplinaryRecordFormState
    extends ConsumerState<_DisciplinaryRecordForm> {
  final _form = GlobalKey<FormState>();
  final _date = TextEditingController(text: _disciplinaryDate(DateTime.now()));
  final _followUp = TextEditingController();
  final _summary = TextEditingController();
  final _response = TextEditingController();
  final _notes = TextEditingController();
  final _action = TextEditingController();
  final _reference = TextEditingController();
  String _type = 'other';
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    for (final controller in [
      _date,
      _followUp,
      _summary,
      _response,
      _notes,
      _action,
      _reference,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  String? _validDate(String? value, {bool optional = false}) {
    final raw = value?.trim() ?? '';
    if (optional && raw.isEmpty) return null;
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(raw)) {
      return _disciplinaryText(
        context,
        'استخدم YYYY-MM-DD.',
        'Use YYYY-MM-DD.',
        'Utilisez AAAA-MM-JJ.',
      );
    }
    final parsed = DateTime.tryParse(raw);
    return parsed == null || parsed.toIso8601String().substring(0, 10) != raw
        ? _disciplinaryText(
            context,
            'تاريخ غير صحيح.',
            'Enter a valid date.',
            'Saisissez une date valide.',
          )
        : null;
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    if (_followUp.text.trim().isNotEmpty &&
        _followUp.text.trim().compareTo(_date.text.trim()) < 0) {
      setState(
        () => _error = _disciplinaryText(
          context,
          'موعد المتابعة يسبق تاريخ التسجيل.',
          'The follow-up date is before the record date.',
          'La date de suivi précède l’enregistrement.',
        ),
      );
      return;
    }
    final token = ref.read(sessionProvider);
    if (token == null) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref.read(hostProvider).recordEmployeeDisciplinary(
        token,
        widget.company.id,
        widget.employee,
        newOperationId(),
        {
          'record_type': _type,
          'recorded_on': _date.text.trim(),
          'follow_up_on': _followUp.text.trim().isEmpty
              ? null
              : _followUp.text.trim(),
          'details': {
            'summary': _summary.text.trim(),
            'employee_response': _response.text.trim(),
            'management_notes': _notes.text.trim(),
            'action_recorded': _action.text.trim(),
            'case_reference': _reference.text.trim(),
          },
        },
      );
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = _disciplinaryText(
            context,
            'تعذّر حفظ السجل. تحقق من الصلاحيات والبيانات.',
            'Could not save the record. Check access and the form.',
            'Impossible d’enregistrer. Vérifiez les accès et les données.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      _disciplinaryText(
        context,
        'تسجيل ملاحظة داخلية',
        'Add an internal record',
        'Ajouter une note interne',
      ),
    ),
    content: SizedBox(
      width: 580,
      child: Form(
        key: _form,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              MaterialBanner(
                content: Text(
                  _disciplinaryText(
                    context,
                    'هذا سجل داخلي فقط ولا ينشئ حسمًا على الراتب.',
                    'This is an internal record only; it does not create a payroll deduction.',
                    'Ce dossier est interne et ne crée aucune retenue sur salaire.',
                  ),
                ),
                leading: const Icon(Icons.info_outline),
                actions: [const SizedBox.shrink()],
              ),
              DropdownButtonFormField<String>(
                initialValue: _type,
                decoration: InputDecoration(
                  labelText: _disciplinaryText(
                    context,
                    'التصنيف الداخلي',
                    'Internal category',
                    'Catégorie interne',
                  ),
                ),
                items: [
                  DropdownMenuItem(
                    value: 'conduct',
                    child: Text(
                      _disciplinaryText(context, 'سلوك', 'Conduct', 'Conduite'),
                    ),
                  ),
                  DropdownMenuItem(
                    value: 'attendance',
                    child: Text(
                      _disciplinaryText(
                        context,
                        'حضور',
                        'Attendance',
                        'Présence',
                      ),
                    ),
                  ),
                  DropdownMenuItem(
                    value: 'safety',
                    child: Text(
                      _disciplinaryText(context, 'سلامة', 'Safety', 'Sécurité'),
                    ),
                  ),
                  DropdownMenuItem(
                    value: 'policy',
                    child: Text(
                      _disciplinaryText(
                        context,
                        'سياسة داخلية',
                        'Company policy',
                        'Politique interne',
                      ),
                    ),
                  ),
                  DropdownMenuItem(
                    value: 'other',
                    child: Text(
                      _disciplinaryText(context, 'أخرى', 'Other', 'Autre'),
                    ),
                  ),
                ],
                onChanged: (value) => setState(() => _type = value ?? 'other'),
              ),
              TextFormField(
                controller: _date,
                decoration: InputDecoration(
                  labelText: _disciplinaryText(
                    context,
                    'تاريخ التسجيل (YYYY-MM-DD)',
                    'Record date (YYYY-MM-DD)',
                    'Date (AAAA-MM-JJ)',
                  ),
                ),
                validator: _validDate,
              ),
              TextFormField(
                controller: _followUp,
                decoration: InputDecoration(
                  labelText: _disciplinaryText(
                    context,
                    'موعد المتابعة (اختياري)',
                    'Follow-up date (optional)',
                    'Date de suivi (facultative)',
                  ),
                ),
                validator: (value) => _validDate(value, optional: true),
              ),
              TextFormField(
                controller: _summary,
                maxLength: 3000,
                maxLines: 3,
                decoration: InputDecoration(
                  labelText: _disciplinaryText(
                    context,
                    'ملخص الواقعة أو الملاحظة',
                    'Incident or record summary',
                    'Résumé du fait ou de la note',
                  ),
                ),
                validator: (value) => value == null || value.trim().isEmpty
                    ? _disciplinaryText(
                        context,
                        'هذا الحقل مطلوب.',
                        'Required.',
                        'Obligatoire.',
                      )
                    : null,
              ),
              TextFormField(
                controller: _response,
                maxLength: 3000,
                maxLines: 3,
                decoration: InputDecoration(
                  labelText: _disciplinaryText(
                    context,
                    'رد الموظف (اختياري)',
                    'Employee response (optional)',
                    'Réponse du salarié (facultative)',
                  ),
                ),
              ),
              TextFormField(
                controller: _notes,
                maxLength: 3000,
                maxLines: 3,
                decoration: InputDecoration(
                  labelText: _disciplinaryText(
                    context,
                    'ملاحظات الإدارة',
                    'Management notes',
                    'Notes de gestion',
                  ),
                ),
              ),
              TextFormField(
                controller: _action,
                maxLength: 2000,
                maxLines: 2,
                decoration: InputDecoration(
                  labelText: _disciplinaryText(
                    context,
                    'الإجراء المسجل',
                    'Action recorded',
                    'Action enregistrée',
                  ),
                ),
              ),
              TextFormField(
                controller: _reference,
                maxLength: 120,
                decoration: InputDecoration(
                  labelText: _disciplinaryText(
                    context,
                    'مرجع داخلي (اختياري)',
                    'Internal reference (optional)',
                    'Référence interne (facultative)',
                  ),
                ),
              ),
              if (_error != null)
                Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
            ],
          ),
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: _saving ? null : () => Navigator.pop(context, false),
        child: Text(_disciplinaryText(context, 'إلغاء', 'Cancel', 'Annuler')),
      ),
      FilledButton(
        onPressed: _saving ? null : _save,
        child: _saving
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : Text(
                _disciplinaryText(
                  context,
                  'حفظ السجل',
                  'Save record',
                  'Enregistrer',
                ),
              ),
      ),
    ],
  );
}

class _DisciplinaryCloseDialog extends StatefulWidget {
  @override
  State<_DisciplinaryCloseDialog> createState() =>
      _DisciplinaryCloseDialogState();
}

class _DisciplinaryCloseDialogState extends State<_DisciplinaryCloseDialog> {
  final _note = TextEditingController();

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      _disciplinaryText(
        context,
        'إغلاق السجل الداخلي',
        'Close internal record',
        'Clôturer le dossier interne',
      ),
    ),
    content: TextField(
      controller: _note,
      maxLength: 1000,
      maxLines: 3,
      decoration: InputDecoration(
        labelText: _disciplinaryText(
          context,
          'ملاحظة ختامية (اختيارية)',
          'Closing note (optional)',
          'Note de clôture (facultative)',
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(_disciplinaryText(context, 'إلغاء', 'Cancel', 'Annuler')),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, _note.text.trim()),
        child: Text(
          _disciplinaryText(
            context,
            'إغلاق السجل',
            'Close record',
            'Clôturer le dossier',
          ),
        ),
      ),
    ],
  );
}
