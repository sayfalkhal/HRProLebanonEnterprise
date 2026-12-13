import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/providers.dart';
import '../data/branch_record.dart';
import '../data/host_client.dart';
import '../l10n/generated/app_localizations.dart';

String _promotionText(BuildContext context, String ar, String en, String fr) =>
    switch (Localizations.localeOf(context).languageCode) {
      'ar' => ar,
      'fr' => fr,
      _ => en,
    };

String _isoDay(DateTime value) =>
    '${value.year.toString().padLeft(4, '0')}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';

class EmployeePromotionDialog extends ConsumerStatefulWidget {
  const EmployeePromotionDialog({
    required this.company,
    required this.employee,
    required this.canManage,
    super.key,
  });

  final Company company;
  final EmployeeRecord employee;
  final bool canManage;

  @override
  ConsumerState<EmployeePromotionDialog> createState() =>
      _EmployeePromotionDialogState();
}

class _EmployeePromotionDialogState
    extends ConsumerState<EmployeePromotionDialog> {
  final _newTitle = TextEditingController();
  final _reason = TextEditingController();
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
  List<JobTitleRecord> _jobTitles = [];
  var _loading = true;
  var _reviewing = false;
  var _saving = false;
  var _saved = false;
  var _useManagedTitle = false;
  var _includeSalary = false;
  var _historyGeneration = 0;
  String? _managedTitleId;
  String _payBasis = 'monthly';
  String _transportBasis = 'monthly';
  String _foodBasis = 'monthly';
  String _housingBasis = 'monthly';
  String _responsibilityBasis = 'monthly';
  String? _error;
  String? _catalogError;

  bool get _canManagePromotion =>
      widget.canManage && widget.employee.canReadSensitive;

  String _currentTitle(String locale) =>
      widget.employee.jobTitleAssignment?.name(locale) ??
      widget.employee.personal?['job_title'] as String? ??
      '';

  JobTitleRecord? get _selectedManagedTitle {
    for (final title in _jobTitles) {
      if (title.id == _managedTitleId && !title.archived) return title;
    }
    return null;
  }

  String _newTitleValue([String locale = 'en']) => _useManagedTitle
      ? (_selectedManagedTitle?.name(locale) ?? '')
      : _newTitle.text.trim();

  @override
  void initState() {
    super.initState();
    _effectiveFrom.text = _isoDay(DateTime.now());
    _load();
  }

  @override
  void didUpdateWidget(covariant EmployeePromotionDialog oldWidget) {
    super.didUpdateWidget(oldWidget);
    final identityChanged = oldWidget.company.id != widget.company.id ||
        oldWidget.employee.id != widget.employee.id;
    final accessChanged = oldWidget.employee.canReadSensitive !=
        widget.employee.canReadSensitive;
    final managerAccessChanged = oldWidget.canManage != widget.canManage;
    if (identityChanged || accessChanged || managerAccessChanged) {
      _historyGeneration++;
      _history = [];
      _error = null;
      _reviewing = false;
      _saved = false;
      _useManagedTitle = false;
      _managedTitleId = null;
      _includeSalary = false;
      if (identityChanged) {
        _jobTitles = [];
        _catalogError = null;
      }
      if (identityChanged || !widget.employee.canReadSensitive) {
        _newTitle.clear();
        _reason.clear();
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
      }
      if (widget.employee.canReadSensitive) {
        _load();
      } else {
        _loading = false;
      }
    }
  }

  @override
  void dispose() {
    _newTitle.dispose();
    _reason.dispose();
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
          _error = token == null
              ? _promotionText(
                  context,
                  'انتهت الجلسة. سجّل الدخول مجدداً.',
                  'Your session ended. Sign in again.',
                  'Votre session a expiré. Reconnectez-vous.',
                )
              : null;
        });
      }
      return;
    }
    final host = ref.read(hostProvider);
    try {
      final rows = await host.employeePromotions(
        token,
        widget.company.id,
        widget.employee,
      );
      if (mounted &&
          generation == _historyGeneration &&
          widget.employee.canReadSensitive) {
        setState(() => _history = rows);
      }
    } catch (error) {
      if (mounted &&
          generation == _historyGeneration &&
          widget.employee.canReadSensitive) {
        setState(
          () => _error =
              error is HostError && error.reason == ApiFailure.forbidden
              ? AppLocalizations.of(context)!.accessDenied
              : _promotionText(
                  context,
                  'تعذّر تحميل سجل الترقيات.',
                  'Could not load the promotion history.',
                  'Impossible de charger l’historique des promotions.',
                ),
        );
      }
    }
    try {
      final catalog = await host.jobTitles(token, widget.company.id);
      if (mounted && generation == _historyGeneration) {
        setState(() {
          _jobTitles = catalog.items.where((title) => !title.archived).toList();
          _managedTitleId = widget.employee.jobTitleAssignment?.jobTitleId;
        });
      }
    } catch (_) {
      if (mounted && generation == _historyGeneration) {
        setState(
          () => _catalogError = _promotionText(
            context,
            'تعذّر تحميل قائمة المسميات؛ يمكنك استخدام المسمّى النصي.',
            'Could not load managed titles; you can still enter a free-text title.',
            'Impossible de charger les postes; vous pouvez saisir un titre libre.',
          ),
        );
      }
    } finally {
      if (mounted && generation == _historyGeneration) {
        setState(() => _loading = false);
      }
    }
  }

  String? _validate() {
    final title = _newTitleValue();
    if (_useManagedTitle && _selectedManagedTitle == null) {
      return _promotionText(
        context,
        'اختر مسمّى من القائمة.',
        'Choose a managed title.',
        'Choisissez un poste géré.',
      );
    }
    if (title.isEmpty || title.runes.length > 120 || title.contains('\u0000')) {
      return _promotionText(
        context,
        'أدخل مسمّى جديداً لا يتجاوز 120 حرفاً.',
        'Enter a new title up to 120 characters.',
        'Saisissez un nouveau titre de 120 caractères maximum.',
      );
    }
    if (_useManagedTitle &&
        (_selectedManagedTitle?.id ==
                widget.employee.jobTitleAssignment?.jobTitleId ||
            title == _currentTitle('en'))) {
      return _promotionText(
        context,
        'المسمّى الجديد مطابق للمسمّى الحالي.',
        'The new title matches the current title.',
        'Le nouveau titre est identique au titre actuel.',
      );
    }
    if (!_useManagedTitle && title == _currentTitle('en')) {
      return _promotionText(
        context,
        'المسمّى الجديد مطابق للمسمّى الحالي.',
        'The new title matches the current title.',
        'Le nouveau titre est identique au titre actuel.',
      );
    }
    final date = _effectiveFrom.text.trim();
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(date) ||
        int.tryParse(date.substring(0, 4)) == null ||
        int.parse(date.substring(0, 4)) < 1 ||
        DateTime.tryParse(date)?.toIso8601String().substring(0, 10) != date) {
      return _promotionText(
        context,
        'أدخل تاريخ سريان صحيحاً بصيغة YYYY-MM-DD.',
        'Enter a valid effective date in YYYY-MM-DD format.',
        'Saisissez une date valide au format AAAA-MM-JJ.',
      );
    }
    final today = DateTime.now();
    if (date.compareTo(_isoDay(today)) > 0) {
      return _promotionText(
        context,
        'تاريخ الترقية لا يمكن أن يكون في المستقبل.',
        'A promotion cannot be effective in the future.',
        'La date de promotion ne peut pas être future.',
      );
    }
    if (_reason.text.runes.length > 500 || _reason.text.contains('\u0000')) {
      return _promotionText(
        context,
        'سبب الترقية يتجاوز 500 حرف.',
        'The promotion reason exceeds 500 characters.',
        'Le motif dépasse 500 caractères.',
      );
    }
    if (_includeSalary) {
      final amounts = [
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
      ].map(_parseAmount).toList();
      if (amounts.any((amount) => amount == null)) {
        return _promotionText(
          context,
          'أدخل مبالغ صحيحة حتى منزلتين عشريتين.',
          'Enter valid amounts with up to two decimal places.',
          'Saisissez des montants valides avec deux décimales maximum.',
        );
      }
      if (amounts[0]! == 0 && amounts[1]! == 0) {
        return _promotionText(
          context,
          'أدخل راتباً أساسياً بالليرة أو بالدولار.',
          'Enter a base salary in LBP or USD.',
          'Saisissez un salaire de base en LBP ou USD.',
        );
      }
    }
    return null;
  }

  double? _parseAmount(TextEditingController controller) {
    final raw = controller.text.trim().replaceAll(',', '.');
    if (raw.isEmpty) return 0;
    final value = double.tryParse(raw);
    if (value == null ||
        !value.isFinite ||
        value < 0 ||
        value > 1000000000000 ||
        (value * 100 - (value * 100).round()).abs() > 0.000001) {
      return null;
    }
    return value;
  }

  Map<String, Object?>? _salaryPayload() {
    if (!_includeSalary) return null;
    double amount(TextEditingController controller) =>
        _parseAmount(controller) ?? 0;
    return {
      'pay_basis': _payBasis,
      'transport_basis': _transportBasis,
      'base_lbp': amount(_baseLbp),
      'base_usd': amount(_baseUsd),
      'transport_lbp': amount(_transportLbp),
      'transport_usd': amount(_transportUsd),
      'food_basis': _foodBasis,
      'food_lbp': amount(_foodLbp),
      'food_usd': amount(_foodUsd),
      'housing_basis': _housingBasis,
      'housing_lbp': amount(_housingLbp),
      'housing_usd': amount(_housingUsd),
      'responsibility_basis': _responsibilityBasis,
      'responsibility_lbp': amount(_responsibilityLbp),
      'responsibility_usd': amount(_responsibilityUsd),
    };
  }

  void _review() {
    final problem = _validate();
    setState(() {
      _error = problem;
      if (problem == null) _reviewing = true;
    });
  }

  Future<void> _promote() async {
    if (_saving || !_canManagePromotion) return;
    final problem = _validate();
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    final token = ref.read(sessionProvider);
    if (token == null) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref
          .read(hostProvider)
          .promoteEmployee(
            token,
            widget.company.id,
            widget.employee,
            newOperationId(),
            version: widget.employee.version,
            effectiveFrom: _effectiveFrom.text.trim(),
            newTitle: _useManagedTitle ? null : _newTitle.text.trim(),
            reason: _reason.text.trim(),
            jobTitleId: _useManagedTitle ? _selectedManagedTitle!.id : null,
            salary: _salaryPayload(),
          );
      _saved = true;
      _reviewing = false;
      await _load();
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = error is HostError && error.reason == ApiFailure.conflict
              ? _promotionText(
                  context,
                  'تغيّر ملف الموظف أو حالته. حدّث الدليل وأعد المحاولة.',
                  'The employee record or status changed. Refresh and try again.',
                  'Le dossier ou le statut a changé. Actualisez puis réessayez.',
                )
              : error is HostError && error.reason == ApiFailure.forbidden
              ? AppLocalizations.of(context)!.accessDenied
              : _promotionText(
                  context,
                  'تعذّر حفظ الترقية. تحقق من البيانات والاتصال.',
                  'Could not save the promotion. Check the details and connection.',
                  'Impossible d’enregistrer. Vérifiez les données et la connexion.',
                );
        });
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _pickDate() async {
    final current = DateTime.tryParse(_effectiveFrom.text) ?? DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: current,
      firstDate: DateTime(1920),
      lastDate: DateTime.now(),
    );
    if (picked != null && mounted) {
      setState(() {
        _effectiveFrom.text = _isoDay(picked);
        _error = null;
      });
    }
  }

  Widget _salaryAmountField({
    required String key,
    required TextEditingController controller,
    required String label,
  }) =>
      TextField(
        key: ValueKey(key),
        controller: controller,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        enabled: _canManagePromotion && !_saving,
        decoration: InputDecoration(labelText: label),
      );

  Widget _salaryBasisField({
    required String key,
    required String value,
    required String label,
    required ValueChanged<String> onChanged,
    bool allowance = false,
  }) =>
      DropdownButtonFormField<String>(
        key: ValueKey(key),
        initialValue: value,
        decoration: InputDecoration(labelText: label),
        items: [
          for (final option in allowance
              ? const ['monthly', 'per_workday', 'per_worked_hour']
              : const ['monthly', 'daily', 'hourly'])
            DropdownMenuItem(
              value: option,
              child: Text(
                switch (option) {
                  'monthly' => _promotionText(
                    context,
                    'شهري',
                    'Monthly',
                    'Mensuel',
                  ),
                  'daily' => _promotionText(
                    context,
                    'يومي',
                    'Daily',
                    'Journalier',
                  ),
                  'hourly' => _promotionText(
                    context,
                    'بالساعة',
                    'Hourly',
                    'Horaire',
                  ),
                  'per_workday' => _promotionText(
                    context,
                    'عن كل يوم حضور',
                    'Per attended workday',
                    'Par journée travaillée',
                  ),
                  _ => _promotionText(
                    context,
                    'عن كل ساعة عمل',
                    'Per worked hour',
                    'Par heure travaillée',
                  ),
                },
              ),
            ),
        ],
        onChanged: _canManagePromotion && !_saving
            ? (next) {
                if (next != null) onChanged(next);
              }
            : null,
      );

  Widget _salaryFields() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _salaryBasisField(
        key: 'promotion-salary-pay-basis',
        value: _payBasis,
        label: _promotionText(context, 'أساس الأجر', 'Pay basis', 'Base de rémunération'),
        onChanged: (value) => setState(() => _payBasis = value),
      ),
      _salaryAmountField(
        key: 'promotion-salary-base-lbp',
        controller: _baseLbp,
        label: _promotionText(context, 'الراتب الأساسي LBP', 'Base salary · LBP', 'Salaire de base · LBP'),
      ),
      _salaryAmountField(
        key: 'promotion-salary-base-usd',
        controller: _baseUsd,
        label: _promotionText(context, 'الراتب الأساسي USD', 'Base salary · USD', 'Salaire de base · USD'),
      ),
      _salaryBasisField(
        key: 'promotion-salary-transport-basis',
        value: _transportBasis,
        label: _promotionText(context, 'طريقة احتساب بدل النقل', 'Transport allowance basis', 'Base du transport'),
        allowance: true,
        onChanged: (value) => setState(() => _transportBasis = value),
      ),
      _salaryAmountField(key: 'promotion-salary-transport-lbp', controller: _transportLbp, label: _promotionText(context, 'بدل النقل LBP', 'Transport allowance · LBP', 'Transport · LBP')),
      _salaryAmountField(key: 'promotion-salary-transport-usd', controller: _transportUsd, label: _promotionText(context, 'بدل النقل USD', 'Transport allowance · USD', 'Transport · USD')),
      _salaryBasisField(
        key: 'promotion-salary-food-basis',
        value: _foodBasis,
        label: _promotionText(context, 'طريقة احتساب بدل الطعام', 'Food allowance basis', 'Base de l’indemnité repas'),
        allowance: true,
        onChanged: (value) => setState(() => _foodBasis = value),
      ),
      _salaryAmountField(key: 'promotion-salary-food-lbp', controller: _foodLbp, label: _promotionText(context, 'بدل الطعام LBP', 'Food allowance · LBP', 'Repas · LBP')),
      _salaryAmountField(key: 'promotion-salary-food-usd', controller: _foodUsd, label: _promotionText(context, 'بدل الطعام USD', 'Food allowance · USD', 'Repas · USD')),
      _salaryBasisField(
        key: 'promotion-salary-housing-basis',
        value: _housingBasis,
        label: _promotionText(context, 'طريقة احتساب بدل السكن', 'Housing allowance basis', 'Base du logement'),
        allowance: true,
        onChanged: (value) => setState(() => _housingBasis = value),
      ),
      _salaryAmountField(key: 'promotion-salary-housing-lbp', controller: _housingLbp, label: _promotionText(context, 'بدل السكن LBP', 'Housing allowance · LBP', 'Logement · LBP')),
      _salaryAmountField(key: 'promotion-salary-housing-usd', controller: _housingUsd, label: _promotionText(context, 'بدل السكن USD', 'Housing allowance · USD', 'Logement · USD')),
      _salaryBasisField(
        key: 'promotion-salary-responsibility-basis',
        value: _responsibilityBasis,
        label: _promotionText(context, 'طريقة احتساب بدل المسؤولية', 'Responsibility allowance basis', 'Base de la responsabilité'),
        allowance: true,
        onChanged: (value) => setState(() => _responsibilityBasis = value),
      ),
      _salaryAmountField(key: 'promotion-salary-responsibility-lbp', controller: _responsibilityLbp, label: _promotionText(context, 'بدل المسؤولية LBP', 'Responsibility allowance · LBP', 'Responsabilité · LBP')),
      _salaryAmountField(key: 'promotion-salary-responsibility-usd', controller: _responsibilityUsd, label: _promotionText(context, 'بدل المسؤولية USD', 'Responsibility allowance · USD', 'Responsabilité · USD')),
    ],
  );

  String _salaryReviewSummary() {
    final salary = _salaryPayload();
    if (salary == null) return '';
    return [
      '${_promotionText(context, 'أساسي', 'Base', 'Base')}: LBP ${salary['base_lbp']} · USD ${salary['base_usd']}',
      '${_promotionText(context, 'النقل', 'Transport', 'Transport')}: LBP ${salary['transport_lbp']} · USD ${salary['transport_usd']} (${salary['transport_basis']})',
      '${_promotionText(context, 'الطعام', 'Food', 'Repas')}: LBP ${salary['food_lbp']} · USD ${salary['food_usd']} (${salary['food_basis']})',
      '${_promotionText(context, 'السكن', 'Housing', 'Logement')}: LBP ${salary['housing_lbp']} · USD ${salary['housing_usd']} (${salary['housing_basis']})',
      '${_promotionText(context, 'المسؤولية', 'Responsibility', 'Responsabilité')}: LBP ${salary['responsibility_lbp']} · USD ${salary['responsibility_usd']} (${salary['responsibility_basis']})',
      '${_promotionText(context, 'أساس الأجر', 'Pay basis', 'Base de rémunération')}: ${salary['pay_basis']}',
    ].join('\n');
  }

  Widget _historyList() => _history.isEmpty
      ? Text(
          _promotionText(
            context,
            'لا توجد ترقيات مسجلة.',
            'No promotions have been recorded.',
            'Aucune promotion enregistrée.',
          ),
        )
      : Column(
          children: [
            for (final entry in _history)
              ListTile(
                dense: true,
                leading: const Icon(Icons.trending_up),
                title: Text(
                  '${entry['previous_title']}  →  ${entry['new_title']}',
                ),
                subtitle: Text(
                  [
                    '${_promotionText(context, 'ساري من', 'Effective from', 'En vigueur le')} ${entry['effective_from']}',
                    if ((entry['reason'] as String? ?? '').isNotEmpty)
                      entry['reason'] as String,
                  ].join('\n'),
                ),
              ),
          ],
        );

  @override
  Widget build(BuildContext context) {
    final locale = Localizations.localeOf(context).languageCode;
    return AlertDialog(
    title: Text(
      _promotionText(
        context,
        _saved ? 'تم تسجيل الترقية' : 'ترقية الموظف',
        _saved ? 'Promotion recorded' : 'Promote employee',
        _saved ? 'Promotion enregistrée' : 'Promouvoir le salarié',
      ),
    ),
    content: SizedBox(
      width: 560,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 600),
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_saved)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Text(
                          _promotionText(
                            context,
                            _includeSalary
                                ? 'تم تحديث المسمّى وحفظ الترقية والتعويض.'
                                : 'تم تحديث المسمّى الوظيفي وحفظ سجل الترقية.',
                            _includeSalary
                                ? 'The title, promotion, and compensation were saved.'
                                : 'The job title was updated and the promotion was recorded.',
                            _includeSalary
                                ? 'Le poste, la promotion et la rémunération ont été enregistrés.'
                                : 'Le poste a été mis à jour et la promotion enregistrée.',
                          ),
                        ),
                      )
                    else if (_reviewing) ...[
                      ListTile(
                        title: Text(
                          _promotionText(
                            context,
                            'المسمّى الحالي',
                            'Current title',
                            'Poste actuel',
                          ),
                        ),
                        subtitle: Text(_currentTitle(locale)),
                      ),
                      ListTile(
                        title: Text(
                          _promotionText(
                            context,
                            'المسمّى الجديد',
                            'New title',
                            'Nouveau poste',
                          ),
                        ),
                        subtitle: Text(_newTitleValue(locale)),
                      ),
                      ListTile(
                        title: Text(
                          _promotionText(
                            context,
                            'تاريخ السريان',
                            'Effective date',
                            'Date d’effet',
                          ),
                        ),
                        subtitle: Text(_effectiveFrom.text.trim()),
                      ),
                      if (_reason.text.trim().isNotEmpty)
                        ListTile(
                          title: Text(
                            _promotionText(context, 'السبب', 'Reason', 'Motif'),
                          ),
                          subtitle: Text(_reason.text.trim()),
                        ),
                      if (_includeSalary)
                        ListTile(
                          title: Text(
                            _promotionText(
                              context,
                              'التعويض الجديد',
                              'New compensation',
                              'Nouvelle rémunération',
                            ),
                          ),
                          subtitle: Text(
                            _salaryReviewSummary(),
                            textDirection: TextDirection.ltr,
                          ),
                        ),
                    ] else ...[
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          _promotionText(
                            context,
                            'المسمّى الحالي',
                            'Current title',
                            'Poste actuel',
                          ),
                        ),
                        subtitle: Text(
                          _currentTitle(locale).isEmpty
                              ? '—'
                              : _currentTitle(locale),
                        ),
                      ),
                      if (_jobTitles.isNotEmpty)
                        SwitchListTile(
                          key: const ValueKey('promotion-managed-title-mode'),
                          contentPadding: EdgeInsets.zero,
                          value: _useManagedTitle,
                          onChanged: _canManagePromotion && !_saving
                              ? (value) => setState(() {
                                  _useManagedTitle = value;
                                  _error = null;
                                })
                              : null,
                          title: Text(
                            _promotionText(
                              context,
                              'اختيار مسمّى مُدار',
                              'Choose a managed title',
                              'Choisir un poste géré',
                            ),
                          ),
                        ),
                      if (_catalogError != null)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Text(_catalogError!),
                        ),
                      if (_useManagedTitle)
                        DropdownButtonFormField<String>(
                          key: const ValueKey('promotion-managed-title'),
                          initialValue: _jobTitles.any(
                            (title) => title.id == _managedTitleId,
                          )
                              ? _managedTitleId
                              : null,
                          decoration: InputDecoration(
                            labelText: _promotionText(
                              context,
                              'المسمّى الجديد *',
                              'New managed title *',
                              'Nouveau poste géré *',
                            ),
                          ),
                          items: [
                            for (final title in _jobTitles)
                              DropdownMenuItem(
                                value: title.id,
                                child: Text(
                                  '${title.name(locale)} · ${title.code}',
                                ),
                              ),
                          ],
                          onChanged: _canManagePromotion && !_saving
                              ? (value) => setState(() {
                                  _managedTitleId = value;
                                  _error = null;
                                })
                              : null,
                        )
                      else
                        TextField(
                          key: const ValueKey('promotion-new-title'),
                          controller: _newTitle,
                          maxLength: 120,
                          enabled: _canManagePromotion && !_saving,
                          decoration: InputDecoration(
                            labelText: _promotionText(
                              context,
                              'المسمّى الجديد *',
                              'New job title *',
                              'Nouveau poste *',
                            ),
                          ),
                        ),
                      TextField(
                        key: const ValueKey('promotion-effective-date'),
                        controller: _effectiveFrom,
                        enabled: _canManagePromotion && !_saving,
                        decoration: InputDecoration(
                          labelText: _promotionText(
                            context,
                            'ساري من · YYYY-MM-DD',
                            _includeSalary
                                ? 'Promotion and salary effective from · YYYY-MM-DD'
                                : 'Effective from · YYYY-MM-DD',
                            'En vigueur le · AAAA-MM-JJ',
                          ),
                          suffixIcon: IconButton(
                            onPressed: _saving ? null : _pickDate,
                            icon: const Icon(Icons.calendar_month),
                          ),
                        ),
                      ),
                      TextField(
                        key: const ValueKey('promotion-reason'),
                        controller: _reason,
                        maxLength: 500,
                        maxLines: 3,
                        enabled: _canManagePromotion && !_saving,
                        decoration: InputDecoration(
                          labelText: _promotionText(
                            context,
                            'سبب الترقية (اختياري)',
                            'Reason (optional)',
                            'Motif (facultatif)',
                          ),
                        ),
                      ),
                      SwitchListTile(
                        key: const ValueKey('promotion-include-salary'),
                        contentPadding: EdgeInsets.zero,
                        value: _includeSalary,
                        onChanged: _canManagePromotion && !_saving
                            ? (value) => setState(() {
                                _includeSalary = value;
                                _error = null;
                              })
                            : null,
                        title: Text(
                          _promotionText(
                            context,
                            'تحديث الراتب والبدلات مع الترقية',
                            'Update salary and allowances with promotion',
                            'Mettre à jour salaire et indemnités avec la promotion',
                          ),
                        ),
                      ),
                      if (_includeSalary) _salaryFields(),
                    ],
                    if (_error != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          _error!,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ),
                    const Divider(height: 28),
                    Text(
                      _promotionText(
                        context,
                        'سجل الترقيات',
                        'Promotion history',
                        'Historique des promotions',
                      ),
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    const SizedBox(height: 8),
                    if (!widget.employee.canReadSensitive)
                      Text(
                        _promotionText(
                          context,
                          'لا تملك صلاحية عرض سجل الترقيات.',
                          'You do not have permission to view promotion history.',
                          'Vous ne pouvez pas consulter l’historique des promotions.',
                        ),
                      )
                    else
                      _historyList(),
                  ],
                ),
              ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: _saving ? null : () => Navigator.pop(context, _saved),
        child: Text(
          _promotionText(
            context,
            _saved ? 'إغلاق' : 'إلغاء',
            _saved ? 'Close' : 'Cancel',
            _saved ? 'Fermer' : 'Annuler',
          ),
        ),
      ),
      if (!_saved && !_reviewing)
        FilledButton(
          onPressed:
              _loading || _saving || !_canManagePromotion ? null : _review,
          child: Text(
            _promotionText(
              context,
              'مراجعة الترقية',
              'Review promotion',
              'Vérifier la promotion',
            ),
          ),
        ),
      if (!_saved && _reviewing) ...[
        TextButton(
          onPressed: _saving
              ? null
              : () => setState(() {
                  _reviewing = false;
                  _error = null;
                }),
          child: Text(_promotionText(context, 'رجوع', 'Back', 'Retour')),
        ),
        FilledButton(
          onPressed: _saving || !_canManagePromotion ? null : _promote,
          child: _saving
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(
                  _promotionText(
                    context,
                    'تأكيد الترقية',
                    'Confirm promotion',
                    'Confirmer',
                  ),
                ),
        ),
      ],
    ],
    );
  }
}
