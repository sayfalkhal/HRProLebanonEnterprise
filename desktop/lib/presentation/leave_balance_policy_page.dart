import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/providers.dart';
import '../data/branch_record.dart';
import '../data/host_client.dart';

String _balancePolicyText(
  BuildContext context,
  String ar,
  String en,
  String fr,
) => switch (Localizations.localeOf(context).languageCode) {
  'ar' => ar,
  'fr' => fr,
  _ => en,
};

class LeaveBalancePolicyPage extends ConsumerStatefulWidget {
  const LeaveBalancePolicyPage({required this.company, super.key});

  final Company company;

  @override
  ConsumerState<LeaveBalancePolicyPage> createState() =>
      _LeaveBalancePolicyPageState();
}

class _LeaveBalancePolicyPageState
    extends ConsumerState<LeaveBalancePolicyPage> {
  static const _leaveTypes = [
    'annual',
    'sick',
    'unpaid',
    'personal',
    'other',
  ];

  final _formKey = GlobalKey<FormState>();
  final _effectiveDateController = TextEditingController();
  final List<_LeaveBalanceRuleDraft> _rules = [];
  final Set<String> _eligibleStateErrors = {};
  DateTime? _effectiveFrom;
  String? _leaveType;
  String? _historyLeaveType;
  String? _pendingConfiguration;
  String? _pendingLeaveType;
  String? _pendingEffectiveFrom;
  String? _pendingIdempotencyKey;
  List<Map<String, dynamic>> _policies = const [];
  List<EmployeeGroupRecord> _employeeGroups = const [];
  bool _employeeGroupsUnavailable = false;
  bool? _consumesBalance;
  var _loadGeneration = 0;
  bool _loading = true;
  bool _saving = false;
  String? _error;

  bool get _canWrite =>
      widget.company.canManageEmployees && widget.company.canReadSensitive;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _effectiveDateController.dispose();
    for (final rule in _rules) {
      rule.dispose();
    }
    super.dispose();
  }

  String _date(DateTime value) =>
      '${value.year.toString().padLeft(4, '0')}-'
      '${value.month.toString().padLeft(2, '0')}-'
      '${value.day.toString().padLeft(2, '0')}';

  String _leaveTypeLabel(BuildContext context, String type) => switch (type) {
    'annual' => _balancePolicyText(context, 'سنوية', 'Annual', 'Annuel'),
    'sick' => _balancePolicyText(context, 'مرضية', 'Sick', 'Maladie'),
    'unpaid' =>
      _balancePolicyText(context, 'من دون أجر', 'Unpaid', 'Sans solde'),
    'personal' =>
      _balancePolicyText(context, 'شخصية', 'Personal', 'Personnel'),
    _ => _balancePolicyText(context, 'أخرى', 'Other', 'Autre'),
  };

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    final token = ref.read(sessionProvider);
    if (token == null) {
      if (mounted) {
        setState(() {
          _policies = const [];
          _loading = false;
          _error = _balancePolicyText(
            context,
            'تعذّر تحميل نسخ سياسات أرصدة الإجازات.',
            'Could not load leave balance policy versions.',
            'Impossible de charger les versions des règles de congés.',
          );
        });
      }
      return;
    }
    final leaveType = _historyLeaveType;
    setState(() {
      _loading = true;
      _error = null;
      _policies = const [];
    });
    try {
      final policies = await ref
          .read(hostProvider)
          .companyLeaveBalancePolicies(
            token,
            widget.company.id,
            leaveType: leaveType,
          );
      if (mounted &&
          generation == _loadGeneration &&
          ref.read(sessionProvider) == token) {
        setState(() => _policies = policies);
      }
    } catch (_) {
      if (mounted &&
          generation == _loadGeneration &&
          ref.read(sessionProvider) == token) {
        setState(
          () => _error = _balancePolicyText(
            context,
            'تعذّر تحميل نسخ سياسات أرصدة الإجازات.',
            'Could not load leave balance policy versions.',
            'Impossible de charger les versions des règles de congés.',
          ),
        );
      }
    }
    if (_canWrite) {
      try {
        final groups = await ref
            .read(hostProvider)
            .employeeGroups(token, widget.company.id);
        if (mounted &&
            generation == _loadGeneration &&
            ref.read(sessionProvider) == token) {
          setState(() {
            _employeeGroups = groups.items
                .where((group) => !group.archived)
                .toList();
            _employeeGroupsUnavailable = false;
          });
        }
      } catch (_) {
        if (mounted &&
            generation == _loadGeneration &&
            ref.read(sessionProvider) == token) {
          setState(() {
            _employeeGroups = const [];
            _employeeGroupsUnavailable = true;
          });
        }
      }
    } else if (mounted && generation == _loadGeneration) {
      setState(() {
        _employeeGroups = const [];
        _employeeGroupsUnavailable = false;
      });
    }
    if (mounted && generation == _loadGeneration) {
      setState(() => _loading = false);
    }
  }

  Future<void> _chooseDate() async {
    final selected = await showDatePicker(
      context: context,
      initialDate: _effectiveFrom ?? DateTime.now(),
      firstDate: DateTime(1),
      lastDate: DateTime(9999, 12, 31),
    );
    if (selected == null || !mounted) return;
    setState(() {
      _effectiveFrom = DateTime(selected.year, selected.month, selected.day);
      _effectiveDateController.text = _date(_effectiveFrom!);
    });
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    final missingEligibility = _rules
        .where((rule) => rule.eligibleServiceStates.isEmpty)
        .map((rule) => rule.ruleId)
        .toSet();
    if (missingEligibility.isNotEmpty) {
      setState(() {
        _eligibleStateErrors
          ..clear()
          ..addAll(missingEligibility);
      });
      return;
    }
    if (_consumesBalance == true && _rules.isEmpty) {
      setState(() => _error = _balancePolicyText(
            context,
            'أضف قاعدة رصيد واحدة على الأقل لهذا النوع.',
            'Add at least one balance rule for this leave type.',
            'Ajoutez au moins une règle de solde pour ce type de congé.',
          ));
      return;
    }
    final token = ref.read(sessionProvider);
    if (token == null ||
        _leaveType == null ||
        _effectiveFrom == null ||
        _consumesBalance == null) {
      return;
    }
    final configuration = {
      'schema_version': 1,
      'consumes_balance': _consumesBalance,
      'rules': [for (final rule in _rules) rule.toJson()],
    };
    final effectiveFrom = _date(_effectiveFrom!);
    final configurationJson = jsonEncode(configuration);
    final samePendingRequest =
        _pendingLeaveType == _leaveType &&
        _pendingEffectiveFrom == effectiveFrom &&
        _pendingConfiguration == configurationJson &&
        _pendingIdempotencyKey != null;
    final idempotencyKey = samePendingRequest
        ? _pendingIdempotencyKey!
        : newOperationId();
    _pendingLeaveType = _leaveType;
    _pendingEffectiveFrom = effectiveFrom;
    _pendingConfiguration = configurationJson;
    _pendingIdempotencyKey = idempotencyKey;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref
          .read(hostProvider)
          .createCompanyLeaveBalancePolicy(
            token,
            widget.company.id,
            operationId: idempotencyKey,
            leaveType: _leaveType!,
            effectiveFrom: effectiveFrom,
            configuration: configuration,
          );
      for (final rule in _rules) {
        rule.dispose();
      }
      _rules.clear();
      _eligibleStateErrors.clear();
      _leaveType = null;
      _consumesBalance = null;
      _effectiveFrom = null;
      _effectiveDateController.clear();
      _pendingLeaveType = null;
      _pendingEffectiveFrom = null;
      _pendingConfiguration = null;
      _pendingIdempotencyKey = null;
      await _load();
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = error is HostError &&
                  error.reason == ApiFailure.conflict
              ? _balancePolicyText(
                  context,
                  'تعارضت نسخة السياسة مع سجل النسخ. حدّث السجل واختر تاريخ سريان غير متعارض.',
                  'This policy version conflicts with its history. Refresh the history and choose a non-conflicting effective date.',
                  'Cette version entre en conflit avec l’historique. Actualisez l’historique et choisissez une date d’effet sans conflit.',
                )
              : _balancePolicyText(
                  context,
                  'تعذّر حفظ نسخة السياسة. تحقق من الصلاحيات وتاريخ السريان.',
                  'Could not save the policy version. Check access and effective date.',
                  'Impossible d’enregistrer la version. Vérifiez les droits et la date d’effet.',
                ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _addRule() {
    if (_saving || _rules.length >= 256) return;
    setState(() {
      _rules.add(_LeaveBalanceRuleDraft(ruleId: newOperationId()));
    });
  }

  void _removeRule(_LeaveBalanceRuleDraft rule) {
    if (_saving) return;
    setState(() {
      _rules.remove(rule);
      _eligibleStateErrors.remove(rule.ruleId);
    });
    rule.dispose();
  }

  String _choiceLabel(BuildContext context, String value) => switch (value) {
    'company' => _balancePolicyText(context, 'الشركة', 'Company', 'Entreprise'),
    'employee' => _balancePolicyText(context, 'موظف', 'Employee', 'Employé'),
    'contract' => _balancePolicyText(context, 'عقد', 'Contract', 'Contrat'),
    'grade' => _balancePolicyText(context, 'درجة', 'Grade', 'Grade'),
    'employment_type' => _balancePolicyText(
      context,
      'نوع التوظيف',
      'Employment type',
      'Type d’emploi',
    ),
    'employee_group' => _balancePolicyText(
      context,
      'مجموعة موظفين',
      'Employee group',
      'Groupe de salariés',
    ),
    'days' => _balancePolicyText(context, 'أيام', 'Days', 'Jours'),
    'hours' => _balancePolicyText(context, 'ساعات', 'Hours', 'Heures'),
    'monthly' => _balancePolicyText(context, 'شهري', 'Monthly', 'Mensuel'),
    'annual' => _balancePolicyText(context, 'سنوي', 'Annual', 'Annuel'),
    'custom_days' => _balancePolicyText(
      context,
      'عدد أيام مخصص',
      'Custom number of days',
      'Nombre de jours personnalisé',
    ),
    'calendar_day' => _balancePolicyText(
      context,
      'أيام تقويمية',
      'Calendar days',
      'Jours calendaires',
    ),
    'scheduled_work_day' => _balancePolicyText(
      context,
      'أيام عمل مجدولة',
      'Scheduled workdays',
      'Jours ouvrés programmés',
    ),
    'count' => _balancePolicyText(
      context,
      'احتساب العطل الرسمية',
      'Count company holidays',
      'Compter les jours fériés de l’entreprise',
    ),
    'exclude_company_holidays' => _balancePolicyText(
      context,
      'استبعاد عطل الشركة',
      'Exclude company holidays',
      'Exclure les jours fériés de l’entreprise',
    ),
    'none' => _balancePolicyText(context, 'لا شيء', 'None', 'Aucun'),
    'eligible_days' => _balancePolicyText(
      context,
      'الأيام المؤهلة',
      'Eligible days',
      'Jours admissibles',
    ),
    'down' => _balancePolicyText(context, 'لأسفل', 'Down', 'Inférieur'),
    'half_up' => _balancePolicyText(context, 'نصف لأعلى', 'Half up', 'Demi-supérieur'),
    'half_even' => _balancePolicyText(context, 'نصف للزوجي', 'Half even', 'Demi-pair'),
    'up' => _balancePolicyText(context, 'لأعلى', 'Up', 'Supérieur'),
    'all' => _balancePolicyText(context, 'الكل', 'All', 'Tout'),
    'capped' => _balancePolicyText(context, 'بسقف', 'Capped', 'Plafonné'),
    'calendar_year' => _balancePolicyText(
      context,
      'السنة التقويمية',
      'Calendar year',
      'Année civile',
    ),
    'calendar_month' => _balancePolicyText(
      context,
      'الشهر التقويمي',
      'Calendar month',
      'Mois civil',
    ),
    'policy_year' => _balancePolicyText(
      context,
      'سنة السياسة',
      'Policy year',
      'Année de la règle',
    ),
    'custom_period' => _balancePolicyText(
      context,
      'الفترة المخصصة',
      'Custom period',
      'Période personnalisée',
    ),
    'after_days' => _balancePolicyText(
      context,
      'بعد عدد أيام',
      'After a number of days',
      'Après un nombre de jours',
    ),
    'unlimited' => _balancePolicyText(
      context,
      'بلا حد',
      'Unlimited',
      'Sans limite',
    ),
    'maximum_balance' => _balancePolicyText(
      context,
      'حد أقصى للرصيد',
      'Maximum balance',
      'Solde maximal',
    ),
    'forbidden' => _balancePolicyText(
      context,
      'ممنوع',
      'Forbidden',
      'Interdit',
    ),
    'in_service' => _balancePolicyText(
      context,
      'في الخدمة',
      'In service',
      'En service',
    ),
    'terminated' => _balancePolicyText(
      context,
      'منتهية خدمته',
      'Terminated',
      'Sorti',
    ),
    _ => value,
  };

  Widget _enumField(
    BuildContext context, {
    required String key,
    required String label,
    required String? value,
    required List<String> options,
    required ValueChanged<String?> onChanged,
  }) => DropdownButtonFormField<String>(
    key: ValueKey(key),
    initialValue: value,
    isExpanded: true,
    decoration: InputDecoration(labelText: label),
    items: [
      for (final option in options)
        DropdownMenuItem(
          value: option,
          child: Text(_choiceLabel(context, option)),
        ),
    ],
    onChanged: _saving ? null : onChanged,
    validator: (selected) => selected == null
        ? _balancePolicyText(
            context,
            'اختر قيمة صريحة.',
            'Select an explicit value.',
            'Sélectionnez une valeur explicite.',
          )
        : null,
  );

  Widget _ruleTextField(
    BuildContext context, {
    required String key,
    required String label,
    required TextEditingController controller,
    required String? Function(String?) validator,
    TextInputType? keyboardType,
    int? maxLength,
    String? helperText,
  }) => TextFormField(
    key: ValueKey(key),
    controller: controller,
    enabled: !_saving,
    keyboardType: keyboardType,
    maxLength: maxLength,
    decoration: InputDecoration(labelText: label, helperText: helperText),
    validator: validator,
  );

  String? _uuidValidation(BuildContext context, String? value) =>
      RegExp(
            r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[1-8][0-9a-fA-F]{3}-[89abAB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}$',
          ).hasMatch(value?.trim() ?? '')
          ? null
          : _balancePolicyText(
              context,
              'أدخل UUID صالحاً.',
              'Enter a valid UUID.',
              'Saisissez un UUID valide.',
            );

  String? _decimalValidation(BuildContext context, String? value) =>
      RegExp(r'^(0|[1-9][0-9]{0,17})(\.[0-9]{1,6})?$').hasMatch(value?.trim() ?? '')
          ? null
          : _balancePolicyText(
              context,
              'أدخل عدداً غير سالب حتى 18 رقماً صحيحاً و6 منازل عشرية، دون صيغة أسية.',
              'Enter a non-negative decimal with up to 18 integer digits and 6 fractional places, without exponent notation.',
              'Saisissez un décimal non négatif avec au plus 18 chiffres entiers et 6 décimales, sans notation exponentielle.',
            );

  String? _integerValidation(
    BuildContext context,
    String? value, {
    required int minimum,
    required int maximum,
  }) {
    final parsed = int.tryParse(value?.trim() ?? '');
    return parsed != null && parsed >= minimum && parsed <= maximum
        ? null
        : _balancePolicyText(
            context,
            'أدخل عدداً صحيحاً بين $minimum و$maximum.',
            'Enter an integer from $minimum to $maximum.',
            'Saisissez un entier entre $minimum et $maximum.',
          );
  }

  Widget _ruleEditor(BuildContext context, _LeaveBalanceRuleDraft rule) {
    final ruleNumber = _rules.indexOf(rule) + 1;
    final selectorKind = rule.selectorKind;
    final contractTarget = selectorKind == 'contract';
    final cadenceKind = rule.cadenceKind;
    final carryoverMode = rule.carryoverMode;
    final carryoverNeedsAnchor =
        carryoverMode == 'none' || carryoverMode == 'capped';
    final expiryMode = rule.expiryMode;
    final balanceCapMode = rule.balanceCapMode;
    final negativeBalanceMode = rule.negativeBalanceMode;
    final scheduled = rule.basisKind == 'scheduled_work_day';
    final gap = const SizedBox(height: 10);
    final amountKeyboard = const TextInputType.numberWithOptions(decimal: true);
    return Card(
      key: ValueKey('leave-balance-rule-${rule.ruleId}'),
      margin: const EdgeInsets.only(top: 12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    _balancePolicyText(
                      context,
                      'قاعدة $ruleNumber',
                      'Rule $ruleNumber',
                      'Règle $ruleNumber',
                    ),
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
                IconButton(
                  key: ValueKey('leave-balance-rule-remove-${rule.ruleId}'),
                  tooltip: _balancePolicyText(
                    context,
                    'إزالة القاعدة',
                    'Remove rule',
                    'Supprimer la règle',
                  ),
                  onPressed: _saving ? null : () => _removeRule(rule),
                  icon: const Icon(Icons.delete_outline),
                ),
              ],
            ),
            _ruleTextField(
              context,
              key: 'leave-balance-rule-priority-${rule.ruleId}',
              label: _balancePolicyText(
                context,
                'الأولوية *',
                'Priority *',
                'Priorité *',
              ),
              controller: rule.priorityController,
              keyboardType: TextInputType.number,
              validator: (value) => _integerValidation(
                context,
                value,
                minimum: 0,
                maximum: 1000000,
              ),
            ),
            gap,
            _enumField(
              context,
              key: 'leave-balance-rule-selector-${rule.ruleId}',
              label: _balancePolicyText(
                context,
                'نطاق الأهلية *',
                'Eligibility selector *',
                'Sélecteur d’admissibilité *',
              ),
              value: selectorKind,
              options: const [
                'company',
                'employee',
                'contract',
                'grade',
                'employment_type',
                'employee_group',
              ],
              onChanged: (value) => setState(() {
                rule.selectorKind = value;
                rule.selectorIdController.clear();
              }),
            ),
            if (selectorKind != null && selectorKind != 'company') ...[
              gap,
              if (selectorKind == 'employee_group')
                DropdownButtonFormField<String>(
                  key: ValueKey('leave-balance-rule-group-${rule.ruleId}'),
                  initialValue: _employeeGroups.any(
                    (group) => group.id == rule.selectorIdController.text,
                  )
                      ? rule.selectorIdController.text
                      : null,
                  isExpanded: true,
                  decoration: InputDecoration(
                    labelText: _balancePolicyText(
                      context,
                      'مجموعة الموظفين *',
                      'Employee group *',
                      'Groupe de salariés *',
                    ),
                    helperText: _employeeGroupsUnavailable
                        ? _balancePolicyText(
                            context,
                            'تعذّر تحميل مجموعات الشركة.',
                            'Could not load company employee groups.',
                            'Impossible de charger les groupes de salariés.',
                          )
                        : null,
                  ),
                  items: [
                    for (final group in _employeeGroups)
                      DropdownMenuItem(
                        value: group.id,
                        child: Text(
                          group.name(Localizations.localeOf(context).languageCode),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  validator: (value) => value == null
                      ? _balancePolicyText(
                          context,
                          'اختر مجموعة موظفين.',
                          'Select an employee group.',
                          'Sélectionnez un groupe de salariés.',
                        )
                      : null,
                  onChanged: _saving
                      ? null
                      : (value) => setState(() {
                          rule.selectorIdController.text = value ?? '';
                        }),
                )
              else
                _ruleTextField(
                  context,
                  key: 'leave-balance-rule-selector-id-${rule.ruleId}',
                  label: _balancePolicyText(
                    context,
                    contractTarget ? 'معرّف العقد UUID *' : 'معرّف الهدف UUID *',
                    contractTarget ? 'Contract UUID *' : 'Target UUID *',
                    contractTarget ? 'UUID du contrat *' : 'UUID de la cible *',
                  ),
                  controller: rule.selectorIdController,
                  maxLength: 36,
                  helperText: _balancePolicyText(
                    context,
                    contractTarget
                        ? 'أدخل UUID لعقد موجود. تُحسم الأهلية من أحداث صريحة مؤرخة؛ ولا تُستنتج من حالة العقد.'
                        : 'يجب أن يكون المعرّف تابعاً للشركة نفسها.',
                    contractTarget
                        ? 'Enter an existing contract UUID. Eligibility uses explicit dated events; contract status is not inferred.'
                        : 'The ID must belong to this company.',
                    contractTarget
                        ? 'Saisissez l’UUID d’un contrat existant. L’admissibilité repose sur des événements datés explicites ; le statut du contrat n’est pas déduit.'
                        : 'L’identifiant doit appartenir à cette entreprise.',
                  ),
                  validator: (value) => _uuidValidation(context, value),
                ),
            ],
            gap,
            _ruleTextField(
              context,
              key: 'leave-balance-rule-amount-${rule.ruleId}',
              label: _balancePolicyText(
                context,
                'مقدار الاستحقاق لكل فترة *',
                'Accrual amount per period *',
                'Montant acquis par période *',
              ),
              controller: rule.amountController,
              keyboardType: amountKeyboard,
              maxLength: 32,
              validator: (value) => _decimalValidation(context, value),
            ),
            gap,
            _enumField(
              context,
              key: 'leave-balance-rule-unit-${rule.ruleId}',
              label: _balancePolicyText(
                context,
                'وحدة الرصيد *',
                'Balance unit *',
                'Unité du solde *',
              ),
              value: rule.unit,
              options: const ['days', 'hours'],
              onChanged: (value) => setState(() => rule.unit = value),
            ),
            gap,
            _enumField(
              context,
              key: 'leave-balance-rule-cadence-${rule.ruleId}',
              label: _balancePolicyText(
                context,
                'تردد الاستحقاق *',
                'Accrual cadence *',
                'Périodicité d’acquisition *',
              ),
              value: cadenceKind,
              options: const ['monthly', 'annual', 'custom_days'],
              onChanged: (value) => setState(() {
                rule.cadenceKind = value;
                if (value != 'custom_days') {
                  rule.customDaysController.clear();
                }
              }),
            ),
            if (cadenceKind == 'custom_days') ...[
              gap,
              _ruleTextField(
                context,
                key: 'leave-balance-rule-custom-days-${rule.ruleId}',
                label: _balancePolicyText(
                  context,
                  'عدد أيام الفترة (1–3660) *',
                  'Period days (1–3660) *',
                  'Jours de période (1–3660) *',
                ),
                controller: rule.customDaysController,
                keyboardType: TextInputType.number,
                validator: (value) => _integerValidation(
                  context,
                  value,
                  minimum: 1,
                  maximum: 3660,
                ),
              ),
            ],
            gap,
            _enumField(
              context,
              key: 'leave-balance-rule-basis-${rule.ruleId}',
              label: _balancePolicyText(
                context,
                'أساس الأيام *',
                'Day-count basis *',
                'Base de décompte des jours *',
              ),
              value: rule.basisKind,
              options: const ['calendar_day', 'scheduled_work_day'],
              onChanged: (value) => setState(() {
                rule.basisKind = value;
                if (value != 'scheduled_work_day') {
                  rule.holidayTreatment = null;
                }
              }),
            ),
            if (scheduled) ...[
              gap,
              _enumField(
                context,
                key: 'leave-balance-rule-holiday-treatment-${rule.ruleId}',
                label: _balancePolicyText(
                  context,
                  'معالجة عطل الشركة *',
                  'Company holiday treatment *',
                  'Traitement des jours fériés *',
                ),
                value: rule.holidayTreatment,
                options: const ['count', 'exclude_company_holidays'],
                onChanged: (value) =>
                    setState(() => rule.holidayTreatment = value),
              ),
            ],
            gap,
            _enumField(
              context,
              key: 'leave-balance-rule-proration-${rule.ruleId}',
              label: _balancePolicyText(
                context,
                'التناسب *',
                'Proration *',
                'Proratisation *',
              ),
              value: rule.proration,
              options: const ['none', 'eligible_days'],
              onChanged: (value) => setState(() => rule.proration = value),
            ),
            gap,
            Text(
              _balancePolicyText(
                context,
                'حالات الخدمة المؤهلة *',
                'Eligible service states *',
                'États de service admissibles *',
              ),
              style: Theme.of(context).textTheme.labelLarge,
            ),
            for (final state in const ['in_service', 'terminated'])
              CheckboxListTile(
                key: ValueKey('leave-balance-rule-state-${rule.ruleId}-$state'),
                contentPadding: EdgeInsets.zero,
                dense: true,
                value: rule.eligibleServiceStates.contains(state),
                title: Text(_choiceLabel(context, state)),
                onChanged: _saving
                    ? null
                    : (checked) => setState(() {
                        if (checked == true) {
                          rule.eligibleServiceStates.add(state);
                        } else {
                          rule.eligibleServiceStates.remove(state);
                        }
                        _eligibleStateErrors.remove(rule.ruleId);
                      }),
              ),
            if (_eligibleStateErrors.contains(rule.ruleId))
              Text(
                _balancePolicyText(
                  context,
                  'اختر حالة خدمة واحدة على الأقل.',
                  'Select at least one service state.',
                  'Sélectionnez au moins un état de service.',
                ),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            gap,
            _enumField(
              context,
              key: 'leave-balance-rule-rounding-mode-${rule.ruleId}',
              label: _balancePolicyText(
                context,
                'طريقة التقريب *',
                'Rounding mode *',
                'Mode d’arrondi *',
              ),
              value: rule.roundingMode,
              options: const ['down', 'half_up', 'half_even', 'up'],
              onChanged: (value) => setState(() => rule.roundingMode = value),
            ),
            gap,
            _ruleTextField(
              context,
              key: 'leave-balance-rule-rounding-scale-${rule.ruleId}',
              label: _balancePolicyText(
                context,
                'مقياس التقريب (0–6) *',
                'Rounding scale (0–6) *',
                'Échelle d’arrondi (0–6) *',
              ),
              controller: rule.roundingScaleController,
              keyboardType: TextInputType.number,
              validator: (value) => _integerValidation(
                context,
                value,
                minimum: 0,
                maximum: 6,
              ),
            ),
            gap,
            _enumField(
              context,
              key: 'leave-balance-rule-carryover-${rule.ruleId}',
              label: _balancePolicyText(
                context,
                'ترحيل الرصيد *',
                'Carryover *',
                'Report du solde *',
              ),
              value: carryoverMode,
              options: const ['all', 'none', 'capped'],
              onChanged: (value) => setState(() {
                rule.carryoverMode = value;
                if (value != 'capped') rule.carryoverMaximumController.clear();
                if (!carryoverNeedsAnchor || value == 'all') {
                  rule.carryoverResetAnchor = null;
                }
              }),
            ),
            if (carryoverNeedsAnchor) ...[
              gap,
              _enumField(
                context,
                key: 'leave-balance-rule-carryover-reset-anchor-${rule.ruleId}',
                label: _balancePolicyText(
                  context,
                  'موعد إعادة ضبط الترحيل *',
                  'Carryover reset anchor *',
                  'Référence de réinitialisation du report *',
                ),
                value: rule.carryoverResetAnchor,
                options: const [
                  'calendar_year',
                  'calendar_month',
                  'policy_year',
                  'custom_period',
                ],
                onChanged: (value) =>
                    setState(() => rule.carryoverResetAnchor = value),
              ),
            ],
            if (carryoverMode == 'capped') ...[
              gap,
              _ruleTextField(
                context,
                key: 'leave-balance-rule-carryover-maximum-${rule.ruleId}',
                label: _balancePolicyText(
                  context,
                  'الحد الأعلى للترحيل *',
                  'Carryover maximum *',
                  'Maximum de report *',
                ),
                controller: rule.carryoverMaximumController,
                keyboardType: amountKeyboard,
                validator: (value) => _decimalValidation(context, value),
              ),
            ],
            gap,
            _enumField(
              context,
              key: 'leave-balance-rule-expiry-${rule.ruleId}',
              label: _balancePolicyText(
                context,
                'انتهاء الصلاحية *',
                'Expiry *',
                'Expiration *',
              ),
              value: expiryMode,
              options: const ['none', 'after_days'],
              onChanged: (value) => setState(() {
                rule.expiryMode = value;
                if (value != 'after_days') rule.expiryDaysController.clear();
              }),
            ),
            if (expiryMode == 'after_days') ...[
              gap,
              _ruleTextField(
                context,
                key: 'leave-balance-rule-expiry-days-${rule.ruleId}',
                label: _balancePolicyText(
                  context,
                  'أيام حتى الانتهاء (1–36500) *',
                  'Days until expiry (1–36500) *',
                  'Jours avant expiration (1–36500) *',
                ),
                controller: rule.expiryDaysController,
                keyboardType: TextInputType.number,
                validator: (value) => _integerValidation(
                  context,
                  value,
                  minimum: 1,
                  maximum: 36500,
                ),
              ),
            ],
            gap,
            _enumField(
              context,
              key: 'leave-balance-rule-balance-cap-${rule.ruleId}',
              label: _balancePolicyText(
                context,
                'سقف الرصيد *',
                'Balance cap *',
                'Plafond du solde *',
              ),
              value: balanceCapMode,
              options: const ['unlimited', 'maximum_balance'],
              onChanged: (value) => setState(() {
                rule.balanceCapMode = value;
                if (value != 'maximum_balance') {
                  rule.balanceMaximumController.clear();
                }
              }),
            ),
            if (balanceCapMode == 'maximum_balance') ...[
              gap,
              _ruleTextField(
                context,
                key: 'leave-balance-rule-balance-maximum-${rule.ruleId}',
                label: _balancePolicyText(
                  context,
                  'الحد الأقصى للرصيد *',
                  'Maximum balance *',
                  'Solde maximal *',
                ),
                controller: rule.balanceMaximumController,
                keyboardType: amountKeyboard,
                validator: (value) => _decimalValidation(context, value),
              ),
            ],
            gap,
            _enumField(
              context,
              key: 'leave-balance-rule-negative-balance-${rule.ruleId}',
              label: _balancePolicyText(
                context,
                'الرصيد السالب *',
                'Negative balance *',
                'Solde négatif *',
              ),
              value: negativeBalanceMode,
              options: const ['forbidden', 'capped'],
              onChanged: (value) => setState(() {
                rule.negativeBalanceMode = value;
                if (value != 'capped') rule.negativeMaximumDebtController.clear();
              }),
            ),
            if (negativeBalanceMode == 'capped') ...[
              gap,
              _ruleTextField(
                context,
                key: 'leave-balance-rule-negative-maximum-${rule.ruleId}',
                label: _balancePolicyText(
                  context,
                  'الحد الأقصى للدين *',
                  'Maximum negative debt *',
                  'Dette négative maximale *',
                ),
                controller: rule.negativeMaximumDebtController,
                keyboardType: amountKeyboard,
                validator: (value) => _decimalValidation(context, value),
              ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final language = Localizations.localeOf(context).languageCode;
    final companyName =
        widget.company.names[language] ??
        widget.company.names['en'] ??
        widget.company.code;
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(
          _balancePolicyText(
            context,
            'إعدادات أرصدة الإجازات',
            'Leave balance policies',
            'Règles des soldes de congés',
          ),
        ),
        actions: [
          IconButton(
            tooltip: _balancePolicyText(
              context,
              'تحديث',
              'Refresh',
              'Actualiser',
            ),
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text(
            _balancePolicyText(
              context,
              'الشركة: $companyName',
              'Company: $companyName',
              'Entreprise : $companyName',
            ),
            style: theme.textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          Text(
            _balancePolicyText(
              context,
              'تُحفظ كل نسخة بتاريخ ونوع إجازة. لا تُملأ قيم الاستحقاق أو الإعدادات تلقائياً؛ القواعد غير المطابقة أو المتعارضة لا تنتج رصيداً.',
              'Each version is stored by leave type and effective date. Accrual values are never prefilled; unmatched or conflicting rules produce no balance.',
              'Chaque version est enregistrée par type de congé et date d’effet. Les valeurs ne sont jamais préremplies ; les règles absentes ou conflictuelles ne produisent aucun solde.',
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
          ],
          const SizedBox(height: 16),
          if (_canWrite)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Form(
                  key: _formKey,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                    Text(
                      _balancePolicyText(
                        context,
                        'إضافة نسخة مؤرخة',
                        'Add dated version',
                        'Ajouter une version datée',
                      ),
                      style: theme.textTheme.titleMedium,
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      key: const ValueKey('leave-balance-policy-type'),
                      initialValue: _leaveType,
                      decoration: InputDecoration(
                        labelText: _balancePolicyText(
                          context,
                          'نوع الإجازة',
                          'Leave type',
                          'Type de congé',
                        ),
                      ),
                      items: [
                        for (final type in _leaveTypes)
                          DropdownMenuItem(
                            value: type,
                            child: Text(_leaveTypeLabel(context, type)),
                          ),
                      ],
                      onChanged: _saving
                          ? null
                          : (value) => setState(() {
                              if (_leaveType != value) {
                                for (final rule in _rules) {
                                  rule.dispose();
                                }
                                _rules.clear();
                                _eligibleStateErrors.clear();
                                _consumesBalance = null;
                              }
                              _leaveType = value;
                            }),
                      validator: (value) => value == null
                          ? _balancePolicyText(
                              context,
                              'اختر نوع الإجازة.',
                              'Select a leave type.',
                              'Sélectionnez un type de congé.',
                            )
                          : null,
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      key: const ValueKey(
                        'leave-balance-policy-effective-date',
                      ),
                      readOnly: true,
                      decoration: InputDecoration(
                        labelText: _balancePolicyText(
                          context,
                          'ساري من',
                          'Effective from',
                          'En vigueur à partir du',
                        ),
                        suffixIcon: const Icon(Icons.calendar_month_outlined),
                      ),
                      controller: _effectiveDateController,
                      onTap: _saving ? null : _chooseDate,
                      validator: (value) => _effectiveFrom == null
                          ? _balancePolicyText(
                              context,
                              'اختر تاريخ السريان.',
                              'Select an effective date.',
                              'Sélectionnez une date d’effet.',
                            )
                          : null,
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<bool>(
                      key: ValueKey(
                        'leave-balance-policy-consumes-balance-${_leaveType ?? 'none'}',
                      ),
                      initialValue: _consumesBalance,
                      decoration: InputDecoration(
                        labelText: _balancePolicyText(
                          context,
                          'هل يستهلك هذا النوع رصيد الإجازات؟ *',
                          'Does this leave type consume leave balance? *',
                          'Ce type de congé consomme-t-il le solde ? *',
                        ),
                        helperText: _balancePolicyText(
                          context,
                          'اختر سياسة الرصيد صراحةً. سياسة الأجر منفصلة ولا تحدد الخصم.',
                          'Choose the balance policy explicitly. Pay policy is separate and does not determine deductions.',
                          'Choisissez explicitement la règle de solde. La rémunération est séparée et ne détermine pas la déduction.',
                        ),
                      ),
                      items: [
                        DropdownMenuItem(
                          value: true,
                          child: Text(_balancePolicyText(
                            context,
                            'نعم، يستهلك الرصيد',
                            'Yes, consume balance',
                            'Oui, consommer le solde',
                          )),
                        ),
                        DropdownMenuItem(
                          value: false,
                          child: Text(_balancePolicyText(
                            context,
                            'لا، لا يستهلك الرصيد',
                            'No, do not consume balance',
                            'Non, ne pas consommer le solde',
                          )),
                        ),
                      ],
                      onChanged: _saving
                          ? null
                          : (value) => setState(() {
                              if (value == false) {
                                for (final rule in _rules) {
                                  rule.dispose();
                                }
                                _rules.clear();
                                _eligibleStateErrors.clear();
                              }
                              _consumesBalance = value;
                            }),
                      validator: (value) => value == null
                          ? _balancePolicyText(
                              context,
                              'اختر صراحةً هل يستهلك النوع الرصيد.',
                              'Explicitly choose whether this type consumes balance.',
                              'Indiquez explicitement si ce type consomme le solde.',
                            )
                          : null,
                    ),
                    if (_consumesBalance == true) ...[
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            _balancePolicyText(
                              context,
                              'قواعد الأهلية والاستحقاق',
                              'Eligibility and accrual rules',
                              'Règles d’admissibilité et d’acquisition',
                            ),
                            style: theme.textTheme.titleSmall,
                          ),
                        ),
                        OutlinedButton.icon(
                          key: const ValueKey('leave-balance-policy-add-rule'),
                          onPressed: _saving || _rules.length >= 256
                              ? null
                              : _addRule,
                          icon: const Icon(Icons.add),
                          label: Text(
                            _balancePolicyText(
                              context,
                              'إضافة قاعدة',
                              'Add rule',
                              'Ajouter une règle',
                            ),
                          ),
                        ),
                      ],
                    ),
                    Text(
                      _balancePolicyText(
                        context,
                        'كل قاعدة تتطلب اختيارات صريحة. الحد الأقصى 256 قاعدة. يجب أن تكون الأولوية واضحة؛ تعارض القواعد الأعلى أولوية لا ينتج رصيداً.',
                        'Every rule requires explicit choices. Up to 256 rules are allowed. Set priorities clearly; conflicting top-priority rules produce no balance.',
                        'Chaque règle exige des choix explicites. 256 règles au maximum. Définissez les priorités ; les conflits au niveau supérieur ne produisent aucun solde.',
                      ),
                    ),
                    if (_rules.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        child: Text(
                          _balancePolicyText(
                            context,
                            'لا توجد قواعد. حفظ قائمة فارغة لا ينشئ استحقاقاً.',
                            'No rules. Saving an empty list creates no accrual.',
                            'Aucune règle. Une liste vide ne crée aucune acquisition.',
                          ),
                        ),
                      ),
                    for (final rule in _rules) _ruleEditor(context, rule),
                    ],
                    if (_consumesBalance == false)
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: Text(_balancePolicyText(
                          context,
                          'لن يُسجل خصم أو تخصيص رصيد لهذا النوع. سياسة الأجر تُدار منفصلة.',
                          'No balance debit or allocation will be recorded for this type. Pay policy is configured separately.',
                          'Aucune déduction ni affectation de solde ne sera enregistrée pour ce type. La rémunération est configurée séparément.',
                        )),
                      ),
                    const SizedBox(height: 16),
                    Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: FilledButton.icon(
                        key: const ValueKey('leave-balance-policy-save'),
                        onPressed: _saving ? null : _save,
                        icon: _saving
                            ? const SizedBox.square(
                                dimension: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.save_outlined),
                        label: Text(
                          _balancePolicyText(
                            context,
                            'حفظ نسخة',
                            'Save version',
                            'Enregistrer la version',
                          ),
                        ),
                      ),
                    ),
                    ],
                  ),
                ),
              ),
            ),
          if (!_canWrite)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  _balancePolicyText(
                    context,
                    'يمكنك عرض سجل السياسات. تتطلب إضافة نسخة صلاحية إدارة الموظفين وقراءة البيانات الحساسة.',
                    'You can view policy history. Adding a version requires employee management and sensitive-data access.',
                    'Vous pouvez consulter l’historique. L’ajout d’une version nécessite la gestion des employés et l’accès aux données sensibles.',
                  ),
                ),
              ),
            ),
          const SizedBox(height: 16),
          Text(
            _balancePolicyText(
              context,
              'سجل النسخ',
              'Version history',
              'Historique des versions',
            ),
            style: theme.textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          DropdownButtonFormField<String?>(
            key: const ValueKey('leave-balance-policy-history-filter'),
            initialValue: _historyLeaveType,
            decoration: InputDecoration(
              labelText: _balancePolicyText(
                context,
                'تصفية حسب نوع الإجازة',
                'Filter by leave type',
                'Filtrer par type de congé',
              ),
            ),
            items: [
              DropdownMenuItem<String?>(
                value: null,
                child: Text(
                  _balancePolicyText(context, 'الكل', 'All', 'Tout'),
                ),
              ),
              for (final type in _leaveTypes)
                DropdownMenuItem(
                  value: type,
                  child: Text(_leaveTypeLabel(context, type)),
                ),
            ],
            onChanged: _loading || _saving
                ? null
                : (value) {
                    setState(() => _historyLeaveType = value);
                    _load();
                  },
          ),
          if (_loading)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_error == null && _policies.isEmpty)
            Padding(
              padding: const EdgeInsets.all(20),
              child: Text(
                _balancePolicyText(
                  context,
                  'لا توجد نسخ محفوظة.',
                  'No policy versions have been saved.',
                  'Aucune version de règle enregistrée.',
                ),
              ),
            )
          else
            for (final policy in _policies)
              Card(
                key: ValueKey('leave-balance-policy-${policy['id']}'),
                child: ListTile(
                  title: Text(
                    '${_leaveTypeLabel(context, policy['leave_type'] as String)} · v${policy['version']}',
                  ),
                  subtitle: Text(
                    '${_balancePolicyText(context, 'ساري من', 'Effective from', 'En vigueur à partir du')} ${policy['effective_from']}\n'
                    '${policy['created_by'] ?? ''}\n'
                    '${policy['created_at'] ?? ''}\n'
                    '${const JsonEncoder.withIndent('  ').convert(policy['configuration'])}',
                  ),
                  isThreeLine: true,
                ),
              ),
        ],
      ),
    );
  }
}

final class _LeaveBalanceRuleDraft {
  _LeaveBalanceRuleDraft({required this.ruleId});

  final String ruleId;
  final priorityController = TextEditingController();
  final selectorIdController = TextEditingController();
  final amountController = TextEditingController();
  final customDaysController = TextEditingController();
  final roundingScaleController = TextEditingController();
  final carryoverMaximumController = TextEditingController();
  final expiryDaysController = TextEditingController();
  final balanceMaximumController = TextEditingController();
  final negativeMaximumDebtController = TextEditingController();
  final Set<String> eligibleServiceStates = {};

  String? selectorKind;
  String? unit;
  String? cadenceKind;
  String? basisKind;
  String? holidayTreatment;
  String? proration;
  String? roundingMode;
  String? carryoverMode;
  String? carryoverResetAnchor;
  String? expiryMode;
  String? balanceCapMode;
  String? negativeBalanceMode;

  Map<String, dynamic> toJson() {
    final selector = <String, dynamic>{'kind': selectorKind!};
    if (selectorKind != 'company') {
      selector['id'] = selectorIdController.text.trim();
    }
    final cadence = <String, dynamic>{'kind': cadenceKind!};
    if (cadenceKind == 'custom_days') {
      cadence['days'] = int.parse(customDaysController.text.trim());
    }
    final Object basis = basisKind == 'calendar_day'
        ? 'calendar_day'
        : {
            'kind': 'scheduled_work_day',
            'holiday_treatment': holidayTreatment!,
          };
    final Map<String, dynamic> carryover = switch (carryoverMode!) {
      'all' => {'mode': 'all'},
      'none' => {
        'mode': 'none',
        'reset_anchor': carryoverResetAnchor!,
      },
      _ => {
        'mode': 'capped',
        'maximum_units': carryoverMaximumController.text.trim(),
        'reset_anchor': carryoverResetAnchor!,
      },
    };
    final Map<String, dynamic> expiry = switch (expiryMode!) {
      'none' => {'mode': 'none'},
      _ => {
        'mode': 'after_days',
        'days': int.parse(expiryDaysController.text.trim()),
      },
    };
    final Map<String, dynamic> balanceCap = switch (balanceCapMode!) {
      'unlimited' => {'mode': 'unlimited'},
      _ => {
        'mode': 'maximum_balance',
        'maximum_units': balanceMaximumController.text.trim(),
      },
    };
    final Map<String, dynamic> negativeBalance =
        switch (negativeBalanceMode!) {
          'forbidden' => {'mode': 'forbidden'},
          _ => {
            'mode': 'capped',
            'maximum_debt': negativeMaximumDebtController.text.trim(),
          },
        };
    return {
      'rule_id': ruleId,
      'priority': int.parse(priorityController.text.trim()),
      'selector': selector,
      'amount_per_period': amountController.text.trim(),
      'unit': unit!,
      'cadence': cadence,
      'basis': basis,
      'proration': proration!,
      'eligible_service_states': [
        for (final state in const ['in_service', 'terminated'])
          if (eligibleServiceStates.contains(state)) state,
      ],
      'rounding': {
        'mode': roundingMode!,
        'scale': int.parse(roundingScaleController.text.trim()),
      },
      'carryover': carryover,
      'expiry': expiry,
      'balance_cap': balanceCap,
      'negative_balance': negativeBalance,
    };
  }

  void dispose() {
    priorityController.dispose();
    selectorIdController.dispose();
    amountController.dispose();
    customDaysController.dispose();
    roundingScaleController.dispose();
    carryoverMaximumController.dispose();
    expiryDaysController.dispose();
    balanceMaximumController.dispose();
    negativeMaximumDebtController.dispose();
  }
}
