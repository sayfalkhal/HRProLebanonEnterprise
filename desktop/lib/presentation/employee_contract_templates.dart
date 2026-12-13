import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/providers.dart';
import '../data/branch_record.dart';
import '../data/host_client.dart';

String _templateText(BuildContext context, String ar, String en, String fr) =>
    switch (Localizations.localeOf(context).languageCode) {
      'ar' => ar,
      'fr' => fr,
      _ => en,
    };

String _templateType(BuildContext context, String type) => switch (type) {
  'open_ended' => _templateText(
    context,
    'غير محدد المدة',
    'Open-ended',
    'Indéterminé',
  ),
  'fixed_term' => _templateText(
    context,
    'محدد المدة',
    'Fixed-term',
    'À durée déterminée',
  ),
  'part_time' => _templateText(
    context,
    'دوام جزئي',
    'Part-time',
    'À temps partiel',
  ),
  'temporary' => _templateText(context, 'مؤقت', 'Temporary', 'Temporaire'),
  'consultancy' => _templateText(context, 'استشاري', 'Consultancy', 'Conseil'),
  'internship' => _templateText(context, 'تدريب', 'Internship', 'Stage'),
  _ => type,
};

class EmployeeContractTemplatesDialog extends ConsumerStatefulWidget {
  const EmployeeContractTemplatesDialog({required this.company, super.key});

  final Company company;

  @override
  ConsumerState<EmployeeContractTemplatesDialog> createState() =>
      _EmployeeContractTemplatesDialogState();
}

class _EmployeeContractTemplatesDialogState
    extends ConsumerState<EmployeeContractTemplatesDialog> {
  List<Map<String, dynamic>> _templates = [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final token = ref.read(sessionProvider);
    if (token == null) {
      setState(() {
        _loading = false;
        _error = _templateText(
          context,
          'انتهت الجلسة. سجّل الدخول مجدداً.',
          'Your session ended. Sign in again.',
          'Votre session a expiré. Reconnectez-vous.',
        );
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final rows = await ref
          .read(hostProvider)
          .employeeContractTemplates(token, widget.company.id);
      if (!mounted) return;
      setState(() {
        _templates = rows;
        _loading = false;
      });
    } on HostError catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = error.reason == ApiFailure.forbidden
            ? _templateText(
                context,
                'لا تتوفر صلاحية قراءة قوالب العقود.',
                'You cannot read contract templates.',
                'Vous ne pouvez pas consulter les modèles de contrat.',
              )
            : _templateText(
                context,
                'تعذّر تحميل القوالب. تحقق من الاتصال.',
                'Could not load templates. Check the connection.',
                'Impossible de charger les modèles. Vérifiez la connexion.',
              );
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = _templateText(
            context,
            'تعذّر تحميل القوالب.',
            'Could not load templates.',
            'Impossible de charger les modèles.',
          );
        });
      }
    }
  }

  Future<void> _edit([Map<String, dynamic>? template]) async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => _EmployeeContractTemplateEditor(
        company: widget.company,
        template: template,
      ),
    );
    if (saved == true && mounted) {
      Navigator.of(context).pop(true);
    }
  }

  Future<void> _archive(Map<String, dynamic> template) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          _templateText(
            context,
            'أرشفة القالب',
            'Archive template',
            'Archiver le modèle',
          ),
        ),
        content: Text(
          _templateText(
            context,
            'سيُخفى هذا القالب عن الاستخدام الجديد مع الاحتفاظ بسجلّه.',
            'This template will be hidden from new use while its record is retained.',
            'Ce modèle sera masqué pour les nouveaux contrats, tout en conservant son historique.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(_templateText(context, 'إلغاء', 'Cancel', 'Annuler')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(_templateText(context, 'أرشفة', 'Archive', 'Archiver')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final token = ref.read(sessionProvider);
    if (token == null) return;
    try {
      await ref
          .read(hostProvider)
          .archiveEmployeeContractTemplate(
            token,
            widget.company.id,
            template,
            newOperationId(),
          );
      await _load();
    } on HostError catch (error) {
      if (!mounted) return;
      setState(
        () => _error = error.reason == ApiFailure.conflict
            ? _templateText(
                context,
                'تغيّر القالب. حدّث القائمة ثم أعد المحاولة.',
                'The template changed. Refresh the list and try again.',
                'Le modèle a changé. Actualisez la liste et réessayez.',
              )
            : _templateText(
                context,
                'تعذّرت أرشفة القالب.',
                'Could not archive the template.',
                'Impossible d’archiver le modèle.',
              ),
      );
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      _templateText(
        context,
        'قوالب عقود الشركة',
        'Company contract templates',
        'Modèles de contrat de l’entreprise',
      ),
    ),
    content: SizedBox(
      width: 680,
      height: (MediaQuery.sizeOf(context).height * 0.58)
          .clamp(260.0, 500.0)
          .toDouble(),
      child: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? Center(child: Text(_error!, textAlign: TextAlign.center))
          : _templates.isEmpty
          ? Center(
              child: Text(
                _templateText(
                  context,
                  'لا توجد قوالب بعد. أضف قالباً لتسهيل إنشاء العقود المتكررة.',
                  'There are no templates yet. Add one for recurring contract setups.',
                  'Aucun modèle pour le moment. Ajoutez-en un pour les contrats récurrents.',
                ),
                textAlign: TextAlign.center,
              ),
            )
          : ListView.separated(
              itemCount: _templates.length,
              separatorBuilder: (_, _) => const Divider(height: 1),
              itemBuilder: (context, index) {
                final template = _templates[index];
                return ListTile(
                  leading: const Icon(Icons.description_outlined),
                  title: Text(template['name'] as String? ?? ''),
                  subtitle: Text(
                    '${_templateType(context, template['contract_type'] as String? ?? '')} · ${_templateText(context, 'نسخة ${template['version']}', 'Version ${template['version']}', 'Version ${template['version']}')}',
                  ),
                  trailing: Wrap(
                    children: [
                      IconButton(
                        tooltip: _templateText(
                          context,
                          'تعديل',
                          'Edit',
                          'Modifier',
                        ),
                        onPressed: () => _edit(template),
                        icon: const Icon(Icons.edit_outlined),
                      ),
                      IconButton(
                        tooltip: _templateText(
                          context,
                          'أرشفة',
                          'Archive',
                          'Archiver',
                        ),
                        onPressed: () => _archive(template),
                        icon: const Icon(Icons.archive_outlined),
                      ),
                    ],
                  ),
                );
              },
            ),
    ),
    actions: [
      TextButton.icon(
        onPressed: _loading ? null : () => _edit(),
        icon: const Icon(Icons.add),
        label: Text(
          _templateText(context, 'قالب جديد', 'New template', 'Nouveau modèle'),
        ),
      ),
      TextButton(
        onPressed: () => Navigator.of(context).pop(false),
        child: Text(_templateText(context, 'إغلاق', 'Close', 'Fermer')),
      ),
    ],
  );
}

class _TemplateAllowanceFields {
  final name = TextEditingController();
  final amount = TextEditingController();
  void dispose() {
    name.dispose();
    amount.dispose();
  }
}

class _EmployeeContractTemplateEditor extends ConsumerStatefulWidget {
  const _EmployeeContractTemplateEditor({required this.company, this.template});

  final Company company;
  final Map<String, dynamic>? template;

  @override
  ConsumerState<_EmployeeContractTemplateEditor> createState() =>
      _EmployeeContractTemplateEditorState();
}

class _EmployeeContractTemplateEditorState
    extends ConsumerState<_EmployeeContractTemplateEditor> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _title = TextEditingController();
  final _location = TextEditingController();
  final _salary = TextEditingController();
  final _hours = TextEditingController();
  final _leaveDays = TextEditingController();
  final _schedule = TextEditingController();
  final _terms = TextEditingController();
  final _clauses = TextEditingController();
  final _allowances = <_TemplateAllowanceFields>[];
  String _type = 'open_ended';
  String _currency = 'LBP';
  String _frequency = 'monthly';
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final template = widget.template;
    final details = Map<String, dynamic>.from(
      template?['details'] as Map? ?? const {},
    );
    _name.text = template?['name'] as String? ?? '';
    _type = template?['contract_type'] as String? ?? 'open_ended';
    _title.text = details['position_title'] as String? ?? '';
    _location.text = details['work_location'] as String? ?? '';
    _salary.text = details['salary_amount'] as String? ?? '';
    _currency = details['salary_currency'] as String? ?? 'LBP';
    _frequency = details['pay_frequency'] as String? ?? 'monthly';
    _hours.text = details['work_hours_per_week']?.toString() ?? '';
    _leaveDays.text = details['annual_leave_days']?.toString() ?? '';
    _schedule.text = details['work_schedule'] as String? ?? '';
    _terms.text = details['terms'] as String? ?? '';
    _clauses.text = details['additional_clauses'] as String? ?? '';
    final rows = details['allowances'];
    if (rows is List) {
      for (final row in rows) {
        if (row is Map) {
          final fields = _TemplateAllowanceFields()
            ..name.text = row['name'] as String? ?? ''
            ..amount.text = row['amount'] as String? ?? '';
          _allowances.add(fields);
        }
      }
    }
    if (_allowances.isEmpty) _allowances.add(_TemplateAllowanceFields());
  }

  @override
  void dispose() {
    _name.dispose();
    _title.dispose();
    _location.dispose();
    _salary.dispose();
    _hours.dispose();
    _leaveDays.dispose();
    _schedule.dispose();
    _terms.dispose();
    _clauses.dispose();
    for (final item in _allowances) {
      item.dispose();
    }
    super.dispose();
  }

  String? _numberValidator(String? value, int maximum, String label) {
    final text = value?.trim() ?? '';
    if (text.isEmpty) return null;
    final parsed = int.tryParse(text);
    if (parsed == null || parsed < 0 || parsed > maximum) {
      return _templateText(
        context,
        'أدخل قيمة صحيحة بين 0 و$maximum.',
        'Enter a whole number from 0 to $maximum.',
        'Saisissez un nombre entier de 0 à $maximum.',
      );
    }
    return null;
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    final token = ref.read(sessionProvider);
    if (token == null) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    final fields = <String, Object?>{
      'name': _name.text.trim(),
      'contract_type': _type,
      'details': {
        'position_title': _title.text.trim(),
        'work_location': _location.text.trim(),
        'salary_amount': _frequency == 'commission'
            ? null
            : _salary.text.trim(),
        'salary_currency': _frequency == 'commission' ? null : _currency,
        'pay_frequency': _frequency,
        'allowances': [
          for (final item in _allowances)
            if (item.name.text.trim().isNotEmpty ||
                item.amount.text.trim().isNotEmpty)
              {
                'name': item.name.text.trim(),
                'amount': item.amount.text.trim(),
              },
        ],
        'work_hours_per_week': int.tryParse(_hours.text.trim()),
        'annual_leave_days': int.tryParse(_leaveDays.text.trim()),
        'work_schedule': _schedule.text.trim(),
        'terms': _terms.text.trim(),
        'additional_clauses': _clauses.text.trim(),
      },
    };
    try {
      if (widget.template == null) {
        await ref
            .read(hostProvider)
            .addEmployeeContractTemplate(
              token,
              widget.company.id,
              newOperationId(),
              fields,
            );
      } else {
        await ref
            .read(hostProvider)
            .updateEmployeeContractTemplate(
              token,
              widget.company.id,
              widget.template!,
              newOperationId(),
              fields,
            );
      }
      if (mounted) Navigator.of(context).pop(true);
    } on HostError catch (error) {
      if (!mounted) return;
      setState(
        () => _error = error.reason == ApiFailure.conflict
            ? _templateText(
                context,
                'تغيّر القالب. أعد فتحه قبل الحفظ.',
                'The template changed. Reopen it before saving.',
                'Le modèle a changé. Rouvrez-le avant l’enregistrement.',
              )
            : _templateText(
                context,
                'تعذّر حفظ القالب. تحقق من الصلاحيات والاتصال.',
                'Could not save the template. Check access and connection.',
                'Impossible d’enregistrer le modèle. Vérifiez l’accès et la connexion.',
              ),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _textField(
    TextEditingController controller,
    String key,
    String ar,
    String en,
    String fr, {
    int maxLength = 240,
    int maxLines = 1,
    String? Function(String?)? validator,
  }) => TextFormField(
    controller: controller,
    key: ValueKey(key),
    maxLength: maxLength,
    maxLines: maxLines,
    decoration: InputDecoration(labelText: _templateText(context, ar, en, fr)),
    validator: validator,
  );

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      _templateText(
        context,
        widget.template == null ? 'قالب عقد جديد' : 'تعديل قالب العقد',
        widget.template == null
            ? 'New contract template'
            : 'Edit contract template',
        widget.template == null
            ? 'Nouveau modèle de contrat'
            : 'Modifier le modèle',
      ),
    ),
    content: SizedBox(
      width: 620,
      height: (MediaQuery.sizeOf(context).height * 0.62)
          .clamp(280.0, 540.0)
          .toDouble(),
      child: Form(
        key: _form,
        child: ListView(
          children: [
            _textField(
              _name,
              'contract-template-name',
              'اسم القالب',
              'Template name',
              'Nom du modèle',
              maxLength: 100,
              validator: (value) => value == null || value.trim().isEmpty
                  ? _templateText(
                      context,
                      'هذا الحقل مطلوب.',
                      'Required.',
                      'Champ obligatoire.',
                    )
                  : null,
            ),
            DropdownButtonFormField<String>(
              key: const ValueKey('contract-template-type'),
              initialValue: _type,
              decoration: InputDecoration(
                labelText: _templateText(
                  context,
                  'نوع العقد',
                  'Contract type',
                  'Type de contrat',
                ),
              ),
              items: [
                for (final type in [
                  'open_ended',
                  'fixed_term',
                  'part_time',
                  'temporary',
                  'consultancy',
                  'internship',
                ])
                  DropdownMenuItem(
                    value: type,
                    child: Text(_templateType(context, type)),
                  ),
              ],
              onChanged: (value) {
                if (value != null) setState(() => _type = value);
              },
            ),
            const SizedBox(height: 8),
            _textField(
              _title,
              'contract-template-position-title',
              'المسمى الوظيفي',
              'Position title',
              'Intitulé du poste',
              maxLength: 160,
              validator: (value) => value == null || value.trim().isEmpty
                  ? _templateText(
                      context,
                      'هذا الحقل مطلوب.',
                      'Required.',
                      'Champ obligatoire.',
                    )
                  : null,
            ),
            _textField(
              _location,
              'contract-template-work-location',
              'موقع العمل',
              'Work location',
              'Lieu de travail',
            ),
            if (_frequency != 'commission')
              Row(
                children: [
                  Expanded(
                    child: _textField(
                      _salary,
                      'contract-template-salary',
                      'الراتب الأساسي',
                      'Base salary',
                      'Salaire de base',
                      validator: (value) {
                        if (value == null ||
                            !RegExp(
                              r'^\d{1,15}(?:\.\d{1,2})?$',
                            ).hasMatch(value.trim())) {
                          return _templateText(
                            context,
                            'أدخل مبلغاً صحيحاً.',
                            'Enter a valid amount.',
                            'Saisissez un montant valide.',
                          );
                        }
                        return null;
                      },
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      initialValue: _currency,
                      decoration: InputDecoration(
                        labelText: _templateText(
                          context,
                          'العملة',
                          'Currency',
                          'Devise',
                        ),
                      ),
                      items: [
                        for (final value in ['LBP', 'USD', 'EUR'])
                          DropdownMenuItem(value: value, child: Text(value)),
                      ],
                      onChanged: (value) {
                        if (value != null) setState(() => _currency = value);
                      },
                    ),
                  ),
                ],
              )
            else
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  _templateText(
                    context,
                    'قالب عمولة فقط: لا يتضمن راتباً أساسياً أو بدلات ثابتة.',
                    'Commission-only template: it has no fixed base salary or allowances.',
                    'Modèle à commission uniquement : sans salaire de base ni indemnités fixes.',
                  ),
                ),
              ),
            DropdownButtonFormField<String>(
              initialValue: _frequency,
              decoration: InputDecoration(
                labelText: _templateText(
                  context,
                  'تواتر الدفع',
                  'Pay frequency',
                  'Périodicité',
                ),
              ),
              items: [
                DropdownMenuItem(
                  value: 'monthly',
                  child: Text(
                    _templateText(context, 'شهري', 'Monthly', 'Mensuelle'),
                  ),
                ),
                DropdownMenuItem(
                  value: 'weekly',
                  child: Text(
                    _templateText(context, 'أسبوعي', 'Weekly', 'Hebdomadaire'),
                  ),
                ),
                DropdownMenuItem(
                  value: 'daily',
                  child: Text(
                    _templateText(context, 'يومي', 'Daily', 'Journalière'),
                  ),
                ),
                DropdownMenuItem(
                  value: 'hourly',
                  child: Text(
                    _templateText(context, 'بالساعة', 'Hourly', 'À l’heure'),
                  ),
                ),
                DropdownMenuItem(
                  value: 'commission',
                  child: Text(
                    _templateText(
                      context,
                      'عمولة فقط',
                      'Commission-only',
                      'Commission uniquement',
                    ),
                  ),
                ),
              ],
              onChanged: (value) {
                if (value != null) setState(() => _frequency = value);
              },
            ),
            Row(
              children: [
                Expanded(
                  child: _textField(
                    _hours,
                    'contract-template-hours',
                    'ساعات أسبوعية',
                    'Hours per week',
                    'Heures par semaine',
                    validator: (value) => _numberValidator(value, 168, 'hours'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _textField(
                    _leaveDays,
                    'contract-template-leave-days',
                    'أيام الإجازة السنوية',
                    'Annual leave days',
                    'Jours de congé annuel',
                    validator: (value) =>
                        _numberValidator(value, 366, 'leave days'),
                  ),
                ),
              ],
            ),
            _textField(
              _schedule,
              'contract-template-work-schedule',
              'جدول العمل',
              'Work schedule',
              'Horaire de travail',
              maxLength: 400,
            ),
            const SizedBox(height: 12),
            Text(
              _templateText(context, 'البدلات', 'Allowances', 'Indemnités'),
              style: Theme.of(context).textTheme.titleSmall,
            ),
            for (var index = 0; index < _allowances.length; index++)
              Row(
                children: [
                  Expanded(
                    flex: 3,
                    child: _textField(
                      _allowances[index].name,
                      'contract-template-allowance-name-$index',
                      'اسم البدل',
                      'Allowance name',
                      'Nom de l’indemnité',
                      maxLength: 80,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    flex: 2,
                    child: _textField(
                      _allowances[index].amount,
                      'contract-template-allowance-amount-$index',
                      'المبلغ',
                      'Amount',
                      'Montant',
                      validator: (value) =>
                          value == null || value.trim().isEmpty
                          ? null
                          : RegExp(
                              r'^\d{1,15}(?:\.\d{1,2})?$',
                            ).hasMatch(value.trim())
                          ? null
                          : _templateText(
                              context,
                              'أدخل مبلغاً صحيحاً.',
                              'Enter a valid amount.',
                              'Saisissez un montant valide.',
                            ),
                    ),
                  ),
                  IconButton(
                    tooltip: _templateText(
                      context,
                      'إزالة البدل',
                      'Remove allowance',
                      'Supprimer l’indemnité',
                    ),
                    onPressed: _allowances.length == 1
                        ? () {
                            _allowances.single.name.clear();
                            _allowances.single.amount.clear();
                          }
                        : () => setState(
                            () => _allowances.removeAt(index).dispose(),
                          ),
                    icon: const Icon(Icons.remove_circle_outline),
                  ),
                ],
              ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: _allowances.length >= 20
                    ? null
                    : () => setState(
                        () => _allowances.add(_TemplateAllowanceFields()),
                      ),
                icon: const Icon(Icons.add),
                label: Text(
                  _templateText(
                    context,
                    'إضافة بدل',
                    'Add allowance',
                    'Ajouter une indemnité',
                  ),
                ),
              ),
            ),
            _textField(
              _terms,
              'contract-template-terms',
              'شروط العمل',
              'Work terms',
              'Conditions de travail',
              maxLength: 6000,
              maxLines: 4,
            ),
            _textField(
              _clauses,
              'contract-template-clauses',
              'الشروط الإضافية',
              'Additional clauses',
              'Clauses supplémentaires',
              maxLength: 4000,
              maxLines: 4,
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: _saving ? null : () => Navigator.of(context).pop(false),
        child: Text(_templateText(context, 'إلغاء', 'Cancel', 'Annuler')),
      ),
      FilledButton.icon(
        onPressed: _saving ? null : _save,
        icon: _saving
            ? const SizedBox.square(
                dimension: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Icon(Icons.save_outlined),
        label: Text(
          _templateText(
            context,
            'حفظ القالب',
            'Save template',
            'Enregistrer le modèle',
          ),
        ),
      ),
    ],
  );
}
