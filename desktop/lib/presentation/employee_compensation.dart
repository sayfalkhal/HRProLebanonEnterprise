import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/providers.dart';
import '../data/branch_record.dart';
import '../data/host_client.dart';

String _compText(BuildContext context, String ar, String en, String fr) =>
    switch (Localizations.localeOf(context).languageCode) {
      'ar' => ar,
      'fr' => fr,
      _ => en,
    };

class EmployeeCompensationDialog extends ConsumerStatefulWidget {
  const EmployeeCompensationDialog({
    super.key,
    required this.company,
    required this.employee,
    required this.canManage,
  });

  final Company company;
  final EmployeeRecord employee;
  final bool canManage;

  @override
  ConsumerState<EmployeeCompensationDialog> createState() =>
      _EmployeeCompensationDialogState();
}

class _EmployeeCompensationDialogState
    extends ConsumerState<EmployeeCompensationDialog> {
  final _form = GlobalKey<FormState>();
  final _effectiveFrom = TextEditingController();
  final _baseLbp = TextEditingController();
  final _baseUsd = TextEditingController();
  final _transportLbp = TextEditingController();
  final _transportUsd = TextEditingController();
  final _foodLbp = TextEditingController();
  final _foodUsd = TextEditingController();
  final _housingLbp = TextEditingController();
  final _housingUsd = TextEditingController();
  final _responsibilityLbp = TextEditingController();
  final _responsibilityUsd = TextEditingController();
  List<Map<String, dynamic>> _history = [];
  String _basis = 'monthly';
  String _transportBasis = 'monthly';
  String _foodBasis = 'monthly';
  String _housingBasis = 'monthly';
  String _responsibilityBasis = 'monthly';
  String? _error;
  int _version = 1;
  int _historyGeneration = 0;
  bool _loading = true;
  bool _saving = false;

  bool get _canManageCompensation =>
      widget.canManage && widget.employee.canReadSensitive;

  @override
  void initState() {
    super.initState();
    _version = widget.employee.version;
    final today = DateTime.now();
    _effectiveFrom.text =
        '${today.year.toString().padLeft(4, '0')}-${today.month.toString().padLeft(2, '0')}-${today.day.toString().padLeft(2, '0')}';
    _load();
  }

  @override
  void didUpdateWidget(covariant EmployeeCompensationDialog oldWidget) {
    super.didUpdateWidget(oldWidget);
    final identityChanged = oldWidget.company.id != widget.company.id ||
        oldWidget.employee.id != widget.employee.id;
    final accessChanged = oldWidget.employee.canReadSensitive !=
        widget.employee.canReadSensitive;
    if (identityChanged || accessChanged) {
      _historyGeneration++;
      _history = [];
      _error = null;
      _version = widget.employee.version;
      if (identityChanged || !widget.employee.canReadSensitive) {
        _clearSalaryInputs();
      }
      if (widget.employee.canReadSensitive) {
        _load();
      } else {
        _loading = false;
      }
    }
  }

  void _clearSalaryInputs() {
    for (final controller in [
      _baseLbp,
      _baseUsd,
      _transportLbp,
      _transportUsd,
      _foodLbp,
      _foodUsd,
      _housingLbp,
      _housingUsd,
      _responsibilityLbp,
      _responsibilityUsd,
    ]) {
      controller.clear();
    }
    _basis = 'monthly';
    _transportBasis = 'monthly';
    _foodBasis = 'monthly';
    _housingBasis = 'monthly';
    _responsibilityBasis = 'monthly';
  }

  @override
  void dispose() {
    _effectiveFrom.dispose();
    _baseLbp.dispose();
    _baseUsd.dispose();
    _transportLbp.dispose();
    _transportUsd.dispose();
    _foodLbp.dispose();
    _foodUsd.dispose();
    _housingLbp.dispose();
    _housingUsd.dispose();
    _responsibilityLbp.dispose();
    _responsibilityUsd.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final generation = ++_historyGeneration;
    final token = ref.read(sessionProvider);
    if (token == null || !widget.employee.canReadSensitive) {
      if (mounted) {
        setState(() {
          _history = [];
          _loading = false;
          _error = null;
        });
      }
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final rows = await ref
          .read(hostProvider)
          .compensationHistory(token, widget.company.id, widget.employee);
      if (mounted &&
          generation == _historyGeneration &&
          widget.employee.canReadSensitive) {
        setState(() => _history = rows);
      }
    } catch (_) {
      if (mounted &&
          generation == _historyGeneration &&
          widget.employee.canReadSensitive) {
        setState(() {
          _history = [];
          _error = _compText(
            context,
            'تعذّر تحميل سجل الرواتب.',
            'Could not load salary history.',
            'Impossible de charger l’historique des salaires.',
          );
        });
      }
    } finally {
      if (mounted && generation == _historyGeneration) {
        setState(() => _loading = false);
      }
    }
  }

  double? _parseAmount(TextEditingController controller) {
    final raw = controller.text.trim().replaceAll(',', '.');
    if (raw.isEmpty) return 0;
    final value = double.tryParse(raw);
    if (value == null ||
        !value.isFinite ||
        value < 0 ||
        value > 1000000000000) {
      return null;
    }
    return value;
  }

  String? _amountError(String? value) {
    final parsed = double.tryParse((value ?? '').trim().replaceAll(',', '.'));
    if (value == null || value.trim().isEmpty) return null;
    if (parsed == null ||
        !parsed.isFinite ||
        parsed < 0 ||
        parsed > 1000000000000 ||
        (parsed * 100 - (parsed * 100).round()).abs() > 0.000001) {
      return _compText(
        context,
        'أدخل مبلغاً صحيحاً حتى منزلتين عشريتين.',
        'Enter a valid amount with up to two decimal places.',
        'Saisissez un montant valide avec deux décimales maximum.',
      );
    }
    return null;
  }

  String? _dateError(String? value) {
    if (value == null || !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) {
      return _compText(
        context,
        'استخدم صيغة YYYY-MM-DD.',
        'Use YYYY-MM-DD.',
        'Utilisez le format AAAA-MM-JJ.',
      );
    }
    if (int.parse(value.substring(0, 4)) < 1) {
      return _compText(
        context,
        'تاريخ غير صحيح.',
        'Enter a valid date.',
        'Saisissez une date valide.',
      );
    }
    final date = DateTime.tryParse(value);
    return date == null || date.toIso8601String().substring(0, 10) != value
        ? _compText(
            context,
            'تاريخ غير صحيح.',
            'Enter a valid date.',
            'Saisissez une date valide.',
          )
        : null;
  }

  Future<void> _save() async {
    if (_saving || !_canManageCompensation || !_form.currentState!.validate()) {
      return;
    }
    final lbp = _parseAmount(_baseLbp);
    final usd = _parseAmount(_baseUsd);
    final transportLbp = _parseAmount(_transportLbp);
    final transportUsd = _parseAmount(_transportUsd);
    final foodLbp = _parseAmount(_foodLbp);
    final foodUsd = _parseAmount(_foodUsd);
    final housingLbp = _parseAmount(_housingLbp);
    final housingUsd = _parseAmount(_housingUsd);
    final responsibilityLbp = _parseAmount(_responsibilityLbp);
    final responsibilityUsd = _parseAmount(_responsibilityUsd);
    if (lbp == null ||
        usd == null ||
        transportLbp == null ||
        transportUsd == null ||
        foodLbp == null ||
        foodUsd == null ||
        housingLbp == null ||
        housingUsd == null ||
        responsibilityLbp == null ||
        responsibilityUsd == null) {
      return;
    }
    if (lbp == 0 && usd == 0) {
      setState(
        () => _error = _compText(
          context,
          'أدخل راتباً أساسياً بالليرة أو بالدولار.',
          'Enter a base salary in LBP or USD.',
          'Saisissez un salaire de base en LBP ou USD.',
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
      await ref.read(hostProvider).addCompensation(
        token,
        widget.company.id,
        widget.employee,
        newOperationId(),
        _effectiveFrom.text.trim(),
        {
          'pay_basis': _basis,
          'transport_basis': _transportBasis,
          'base_lbp': lbp,
          'base_usd': usd,
          'transport_lbp': transportLbp,
          'transport_usd': transportUsd,
          'food_basis': _foodBasis,
          'food_lbp': foodLbp,
          'food_usd': foodUsd,
          'housing_basis': _housingBasis,
          'housing_lbp': housingLbp,
          'housing_usd': housingUsd,
          'responsibility_basis': _responsibilityBasis,
          'responsibility_lbp': responsibilityLbp,
          'responsibility_usd': responsibilityUsd,
        },
        version: _version,
      );
      if (mounted) Navigator.pop(context, true);
    } on HostError catch (error) {
      if (mounted) {
        setState(
          () => _error = error.reason == ApiFailure.conflict
              ? _compText(
                  context,
                  'تغيّر ملف الموظف. أغلق النافذة وأعد فتحها قبل الحفظ.',
                  'The employee file changed. Reopen this window before saving.',
                  'Le dossier a changé. Rouvrez cette fenêtre avant d’enregistrer.',
                )
              : _compText(
                  context,
                  'لم يتم حفظ التغيير. تحقق من الصلاحيات والاتصال.',
                  'The change was not saved. Check access and connection.',
                  'Modification non enregistrée. Vérifiez les accès et la connexion.',
                ),
        );
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = _compText(
            context,
            'لم يتم حفظ التغيير. راجع المبالغ وتاريخ السريان.',
            'The change was not saved. Check the amounts and effective date.',
            'Modification non enregistrée. Vérifiez les montants et la date.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  String _amountSummary(Map<String, dynamic> salary) {
    final pieces = <String>[];
    final lbp = salary['base_lbp'] as num? ?? 0;
    final usd = salary['base_usd'] as num? ?? 0;
    final transportLbp = salary['transport_lbp'] as num? ?? 0;
    final transportUsd = salary['transport_usd'] as num? ?? 0;
    final foodLbp = salary['food_lbp'] as num? ?? 0;
    final foodUsd = salary['food_usd'] as num? ?? 0;
    final housingLbp = salary['housing_lbp'] as num? ?? 0;
    final housingUsd = salary['housing_usd'] as num? ?? 0;
    final responsibilityLbp = salary['responsibility_lbp'] as num? ?? 0;
    final responsibilityUsd = salary['responsibility_usd'] as num? ?? 0;
    final transportBasis = switch (salary['transport_basis']) {
      'per_workday' => ' / workday',
      'per_worked_hour' => ' / hour',
      _ => ' / month',
    };
    final foodBasis = switch (salary['food_basis']) {
      'per_workday' => ' / workday',
      'per_worked_hour' => ' / hour',
      _ => ' / month',
    };
    final housingBasis = switch (salary['housing_basis']) {
      'per_workday' => ' / workday',
      'per_worked_hour' => ' / hour',
      _ => ' / month',
    };
    final responsibilityBasis = switch (salary['responsibility_basis']) {
      'per_workday' => ' / workday',
      'per_worked_hour' => ' / hour',
      _ => ' / month',
    };
    if (lbp > 0) pieces.add('LBP ${lbp.toString()}');
    if (usd > 0) pieces.add('USD ${usd.toString()}');
    if (transportLbp > 0) {
      pieces.add('+ LBP ${transportLbp.toString()}$transportBasis');
    }
    if (transportUsd > 0) {
      pieces.add('+ USD ${transportUsd.toString()}$transportBasis');
    }
    if (foodLbp > 0) {
      pieces.add('+ LBP ${foodLbp.toString()} food$foodBasis');
    }
    if (foodUsd > 0) {
      pieces.add('+ USD ${foodUsd.toString()} food$foodBasis');
    }
    if (housingLbp > 0) {
      pieces.add('+ LBP ${housingLbp.toString()} housing$housingBasis');
    }
    if (housingUsd > 0) {
      pieces.add('+ USD ${housingUsd.toString()} housing$housingBasis');
    }
    if (responsibilityLbp > 0) {
      pieces.add(
        '+ LBP ${responsibilityLbp.toString()} responsibility$responsibilityBasis',
      );
    }
    if (responsibilityUsd > 0) {
      pieces.add(
        '+ USD ${responsibilityUsd.toString()} responsibility$responsibilityBasis',
      );
    }
    return pieces.join('  ');
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final height = (MediaQuery.sizeOf(context).height - 160)
        .clamp(170.0, 520.0)
        .toDouble();
    final salaryFields = [
      _salaryField(
        key: const ValueKey('salary-base-lbp'),
        controller: _baseLbp,
        label: _compText(
          context,
          'الراتب الأساسي LBP',
          'Base salary · LBP',
          'Salaire de base · LBP',
        ),
      ),
      _salaryField(
        key: const ValueKey('salary-base-usd'),
        controller: _baseUsd,
        label: _compText(
          context,
          'الراتب الأساسي USD',
          'Base salary · USD',
          'Salaire de base · USD',
        ),
      ),
      _salaryField(
        key: const ValueKey('salary-transport-lbp'),
        controller: _transportLbp,
        label: _compText(
          context,
          'بدل النقل LBP',
          'Transport allowance · LBP',
          'Transport · LBP',
        ),
      ),
      _salaryField(
        key: const ValueKey('salary-transport-usd'),
        controller: _transportUsd,
        label: _compText(
          context,
          'بدل النقل USD',
          'Transport allowance · USD',
          'Transport · USD',
        ),
      ),
      _salaryField(
        key: const ValueKey('salary-food-lbp'),
        controller: _foodLbp,
        label: _compText(
          context,
          'بدل الطعام LBP',
          'Food allowance · LBP',
          'Indemnité repas · LBP',
        ),
      ),
      _salaryField(
        key: const ValueKey('salary-food-usd'),
        controller: _foodUsd,
        label: _compText(
          context,
          'بدل الطعام USD',
          'Food allowance · USD',
          'Indemnité repas · USD',
        ),
      ),
      _salaryField(
        key: const ValueKey('salary-housing-lbp'),
        controller: _housingLbp,
        label: _compText(
          context,
          'بدل السكن LBP',
          'Housing allowance · LBP',
          'Indemnité de logement · LBP',
        ),
      ),
      _salaryField(
        key: const ValueKey('salary-housing-usd'),
        controller: _housingUsd,
        label: _compText(
          context,
          'بدل السكن USD',
          'Housing allowance · USD',
          'Indemnité de logement · USD',
        ),
      ),
      _salaryField(
        key: const ValueKey('salary-responsibility-lbp'),
        controller: _responsibilityLbp,
        label: _compText(
          context,
          'بدل المسؤولية LBP',
          'Responsibility allowance · LBP',
          'Indemnité de responsabilité · LBP',
        ),
      ),
      _salaryField(
        key: const ValueKey('salary-responsibility-usd'),
        controller: _responsibilityUsd,
        label: _compText(
          context,
          'بدل المسؤولية USD',
          'Responsibility allowance · USD',
          'Indemnité de responsabilité · USD',
        ),
      ),
    ];
    return AlertDialog(
      title: Text(
        '${_compText(context, 'الراتب والبدلات', 'Salary and allowances', 'Salaire et indemnités')} · ${widget.employee.employeeNo}',
      ),
      content: SizedBox(
        width: width < 700 ? width * 0.86 : 620,
        height: height,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!widget.employee.canReadSensitive)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  child: Text(
                    _compText(
                      context,
                      'لا تملك صلاحية عرض سجل الرواتب.',
                      'You do not have permission to view salary history.',
                      'Vous ne pouvez pas consulter l’historique des salaires.',
                    ),
                  ),
                )
              else if (_loading)
                const Padding(
                  padding: EdgeInsets.all(20),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (_history.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  child: Text(
                    _compText(
                      context,
                      'لا توجد تغييرات راتب مسجلة.',
                      'No salary changes have been recorded.',
                      'Aucun changement de salaire enregistré.',
                    ),
                  ),
                )
              else
                for (final row in _history)
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.payments_outlined),
                      title: Text(
                        '${row['effective_from']} · ${_compText(context, 'مراجعة', 'Revision', 'Révision')} ${row['revision']}',
                        textDirection: TextDirection.ltr,
                      ),
                      subtitle: Text(
                        _amountSummary(
                          Map<String, dynamic>.from(row['salary'] as Map),
                        ),
                        textDirection: TextDirection.ltr,
                      ),
                    ),
                  ),
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
                if (!_loading && _history.isEmpty)
                  TextButton.icon(
                    onPressed: _load,
                    icon: const Icon(Icons.refresh),
                    label: Text(
                      _compText(
                        context,
                        'إعادة المحاولة',
                        'Retry',
                        'Réessayer',
                      ),
                    ),
                  ),
              ],
              if (_canManageCompensation) ...[
                const Divider(height: 28),
                Text(
                  _compText(
                    context,
                    'إضافة راتب بتاريخ سريان',
                    'Add salary with effective date',
                    'Ajouter un salaire avec date d’effet',
                  ),
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const SizedBox(height: 8),
                Form(
                  key: _form,
                  child: Column(
                    children: [
                      TextFormField(
                        key: const ValueKey('salary-effective-date'),
                        controller: _effectiveFrom,
                        decoration: InputDecoration(
                          labelText: _compText(
                            context,
                            'تاريخ السريان',
                            'Effective date · YYYY-MM-DD',
                            'Date d’effet · AAAA-MM-JJ',
                          ),
                        ),
                        validator: _dateError,
                      ),
                      DropdownButtonFormField<String>(
                        key: const ValueKey('salary-pay-basis'),
                        initialValue: _basis,
                        decoration: InputDecoration(
                          labelText: _compText(
                            context,
                            'أساس الأجر',
                            'Pay basis',
                            'Base de rémunération',
                          ),
                        ),
                        items: [
                          DropdownMenuItem(
                            value: 'monthly',
                            child: Text(
                              _compText(context, 'شهري', 'Monthly', 'Mensuel'),
                            ),
                          ),
                          DropdownMenuItem(
                            value: 'daily',
                            child: Text(
                              _compText(context, 'يومي', 'Daily', 'Journalier'),
                            ),
                          ),
                          DropdownMenuItem(
                            value: 'hourly',
                            child: Text(
                              _compText(
                                context,
                                'بالساعة',
                                'Hourly',
                                'Horaire',
                              ),
                            ),
                          ),
                        ],
                        onChanged: (value) =>
                            setState(() => _basis = value ?? 'monthly'),
                      ),
                      const SizedBox(height: 8),
                      DropdownButtonFormField<String>(
                        key: const ValueKey('salary-transport-basis'),
                        initialValue: _transportBasis,
                        decoration: InputDecoration(
                          labelText: _compText(
                            context,
                            'طريقة احتساب بدل النقل',
                            'Transport allowance basis',
                            'Base de calcul du transport',
                          ),
                        ),
                        items: [
                          DropdownMenuItem(
                            value: 'monthly',
                            child: Text(
                              _compText(
                                context,
                                'مبلغ شهري',
                                'Monthly amount',
                                'Montant mensuel',
                              ),
                            ),
                          ),
                          DropdownMenuItem(
                            value: 'per_workday',
                            child: Text(
                              _compText(
                                context,
                                'عن كل يوم حضور',
                                'Per attended workday',
                                'Par journée travaillée',
                              ),
                            ),
                          ),
                          DropdownMenuItem(
                            value: 'per_worked_hour',
                            child: Text(
                              _compText(
                                context,
                                'عن كل ساعة عمل',
                                'Per worked hour',
                                'Par heure travaillée',
                              ),
                            ),
                          ),
                        ],
                        onChanged: (value) => setState(
                          () => _transportBasis = value ?? 'monthly',
                        ),
                      ),
                      const SizedBox(height: 8),
                      DropdownButtonFormField<String>(
                        key: const ValueKey('salary-food-basis'),
                        initialValue: _foodBasis,
                        decoration: InputDecoration(
                          labelText: _compText(
                            context,
                            'طريقة احتساب بدل الطعام',
                            'Food allowance basis',
                            'Base de calcul de l’indemnité repas',
                          ),
                        ),
                        items: [
                          DropdownMenuItem(
                            value: 'monthly',
                            child: Text(
                              _compText(
                                context,
                                'مبلغ شهري',
                                'Monthly amount',
                                'Montant mensuel',
                              ),
                            ),
                          ),
                          DropdownMenuItem(
                            value: 'per_workday',
                            child: Text(
                              _compText(
                                context,
                                'عن كل يوم حضور',
                                'Per attended workday',
                                'Par journée travaillée',
                              ),
                            ),
                          ),
                          DropdownMenuItem(
                            value: 'per_worked_hour',
                            child: Text(
                              _compText(
                                context,
                                'عن كل ساعة عمل',
                                'Per worked hour',
                                'Par heure travaillée',
                              ),
                            ),
                          ),
                        ],
                        onChanged: (value) =>
                            setState(() => _foodBasis = value ?? 'monthly'),
                      ),
                      const SizedBox(height: 8),
                      DropdownButtonFormField<String>(
                        key: const ValueKey('salary-housing-basis'),
                        initialValue: _housingBasis,
                        decoration: InputDecoration(
                          labelText: _compText(
                            context,
                            'طريقة احتساب بدل السكن',
                            'Housing allowance basis',
                            'Base de calcul de l’indemnité de logement',
                          ),
                        ),
                        items: [
                          DropdownMenuItem(
                            value: 'monthly',
                            child: Text(
                              _compText(
                                context,
                                'مبلغ شهري',
                                'Monthly amount',
                                'Montant mensuel',
                              ),
                            ),
                          ),
                          DropdownMenuItem(
                            value: 'per_workday',
                            child: Text(
                              _compText(
                                context,
                                'عن كل يوم حضور',
                                'Per attended workday',
                                'Par journée travaillée',
                              ),
                            ),
                          ),
                          DropdownMenuItem(
                            value: 'per_worked_hour',
                            child: Text(
                              _compText(
                                context,
                                'عن كل ساعة عمل',
                                'Per worked hour',
                                'Par heure travaillée',
                              ),
                            ),
                          ),
                        ],
                        onChanged: (value) =>
                            setState(() => _housingBasis = value ?? 'monthly'),
                      ),
                      const SizedBox(height: 8),
                      DropdownButtonFormField<String>(
                        key: const ValueKey('salary-responsibility-basis'),
                        initialValue: _responsibilityBasis,
                        decoration: InputDecoration(
                          labelText: _compText(
                            context,
                            'طريقة احتساب بدل المسؤولية',
                            'Responsibility allowance basis',
                            'Base de calcul de l’indemnité de responsabilité',
                          ),
                        ),
                        items: [
                          DropdownMenuItem(
                            value: 'monthly',
                            child: Text(
                              _compText(
                                context,
                                'مبلغ شهري',
                                'Monthly amount',
                                'Montant mensuel',
                              ),
                            ),
                          ),
                          DropdownMenuItem(
                            value: 'per_workday',
                            child: Text(
                              _compText(
                                context,
                                'عن كل يوم حضور',
                                'Per attended workday',
                                'Par journée travaillée',
                              ),
                            ),
                          ),
                          DropdownMenuItem(
                            value: 'per_worked_hour',
                            child: Text(
                              _compText(
                                context,
                                'عن كل ساعة عمل',
                                'Per worked hour',
                                'Par heure travaillée',
                              ),
                            ),
                          ),
                        ],
                        onChanged: (value) => setState(
                          () => _responsibilityBasis = value ?? 'monthly',
                        ),
                      ),
                      for (
                        var index = 0;
                        index < salaryFields.length;
                        index += 2
                      )
                        Row(
                          children: [
                            Expanded(child: salaryFields[index]),
                            const SizedBox(width: 10),
                            Expanded(child: salaryFields[index + 1]),
                          ],
                        ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: Text(_compText(context, 'إغلاق', 'Close', 'Fermer')),
        ),
        if (_canManageCompensation)
          FilledButton(
            onPressed: _saving ? null : _save,
            child: _saving
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Text(
                    _compText(
                      context,
                      'حفظ التغيير',
                      'Save change',
                      'Enregistrer',
                    ),
                  ),
          ),
      ],
    );
  }

  Widget _salaryField({
    required Key key,
    required TextEditingController controller,
    required String label,
  }) => TextFormField(
    key: key,
    controller: controller,
    keyboardType: const TextInputType.numberWithOptions(decimal: true),
    decoration: InputDecoration(labelText: label),
    validator: _amountError,
  );
}
