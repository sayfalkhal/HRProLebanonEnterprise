import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/providers.dart';
import '../data/host_client.dart';

String _policyText(BuildContext context, String ar, String en, String fr) =>
    switch (Localizations.localeOf(context).languageCode) {
      'ar' => ar,
      'fr' => fr,
      _ => en,
    };

class LeavePayPolicyPage extends ConsumerStatefulWidget {
  const LeavePayPolicyPage({required this.company, super.key});

  final Company company;

  @override
  ConsumerState<LeavePayPolicyPage> createState() => _LeavePayPolicyPageState();
}

class _LeavePayPolicyPageState extends ConsumerState<LeavePayPolicyPage> {
  final _formKey = GlobalKey<FormState>();
  final _paidPercent = TextEditingController();
  final _periodUnits = TextEditingController();
  final _dateController = TextEditingController();
  final _random = Random.secure();
  DateTime _effectiveFrom = DateTime.now();
  String? _leaveType;
  String? _unitBasis;
  List<Map<String, dynamic>> _policies = const [];
  bool _loading = true;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _dateController.text = _date(_effectiveFrom);
    _load();
  }

  @override
  void dispose() {
    _paidPercent.dispose();
    _periodUnits.dispose();
    _dateController.dispose();
    super.dispose();
  }

  String _date(DateTime value) =>
      '${value.year.toString().padLeft(4, '0')}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';

  String _operationId() {
    final bytes = List<int>.generate(16, (_) => _random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0'));
    final value = hex.join();
    return '${value.substring(0, 8)}-${value.substring(8, 12)}-${value.substring(12, 16)}-${value.substring(16, 20)}-${value.substring(20)}';
  }

  Future<void> _load() async {
    final token = ref.read(sessionProvider);
    if (token == null) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final policies = await ref
          .read(hostProvider)
          .companyLeavePayPolicies(
            token,
            widget.company.id,
            onDate: _date(_effectiveFrom),
          );
      if (mounted) setState(() => _policies = policies);
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = _policyText(
            context,
            'تعذّرت قراءة سياسات الإجازات. تحقق من صلاحية قراءة البيانات الحساسة.',
            'Could not load leave policies. Check sensitive-data access.',
            'Impossible de charger les règles. Vérifiez votre autorisation.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  int? _paidBasisPoints(String text) {
    final value = text.trim();
    if (!RegExp(r'^\d{1,3}(?:\.\d{1,2})?$').hasMatch(value)) return null;
    final parts = value.split('.');
    final whole = int.parse(parts.first);
    final fraction = parts.length == 1
        ? 0
        : int.parse(parts.last.padRight(2, '0'));
    final basisPoints = whole * 100 + fraction;
    return basisPoints <= 10000 ? basisPoints : null;
  }

  Future<void> _chooseDate() async {
    final selected = await showDatePicker(
      context: context,
      initialDate: _effectiveFrom,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (selected == null || !mounted) return;
    setState(() {
      _effectiveFrom = DateTime(selected.year, selected.month, selected.day);
      _dateController.text = _date(_effectiveFrom);
    });
    await _load();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    final token = ref.read(sessionProvider);
    if (token == null || _leaveType == null || _unitBasis == null) {
      setState(
        () => _error = _policyText(
          context,
          'الجلسة أو إعدادات السياسة المطلوبة غير متاحة. أعد تسجيل الدخول وتحقق من الحقول.',
          'The session or required policy selections are missing. Sign in again and check the form.',
          'La session ou les sélections requises manquent. Reconnectez-vous et vérifiez le formulaire.',
        ),
      );
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref
          .read(hostProvider)
          .setCompanyLeavePayPolicy(
            token,
            widget.company.id,
            operation: _operationId(),
            leaveType: _leaveType!,
            paidBasisPoints: _paidBasisPoints(_paidPercent.text)!,
            unitBasis: _unitBasis!,
            unitsPerPayrollPeriod: int.parse(_periodUnits.text.trim()),
            effectiveFrom: _date(_effectiveFrom),
          );
      _paidPercent.clear();
      _periodUnits.clear();
      setState(() => _leaveType = null);
      await _load();
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = error is HostError &&
                  error.reason == ApiFailure.conflict
              ? _policyText(
                  context,
                  'تعارضت السياسة مع سياسة موجودة. حدّث القائمة واختر تاريخ سريان غير متعارض.',
                  'This policy conflicts with an existing policy. Refresh the list and choose a non-conflicting effective date.',
                  'Cette règle entre en conflit avec une règle existante. Actualisez la liste et choisissez une date d’effet sans conflit.',
                )
              : _policyText(
                  context,
                  'تعذّر حفظ السياسة. تحقق من صلاحية الإدارة ومن تاريخ السريان.',
                  'Could not save the policy. Check manager access and the effective date.',
                  'Impossible d’enregistrer la règle. Vérifiez l’accès et la date d’effet.',
                ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  String _leaveTypeLabel(BuildContext context, String type) => switch (type) {
    'annual' => _policyText(context, 'سنوية', 'Annual', 'Annuel'),
    'sick' => _policyText(context, 'مرضية', 'Sick', 'Maladie'),
    'unpaid' => _policyText(context, 'من دون أجر', 'Unpaid', 'Sans solde'),
    'personal' => _policyText(context, 'شخصية', 'Personal', 'Personnel'),
    _ => _policyText(context, 'أخرى', 'Other', 'Autre'),
  };

  String _basisLabel(BuildContext context, String basis) =>
      basis == 'calendar_day'
      ? _policyText(
          context,
          'أيام تقويمية',
          'Calendar days',
          'Jours calendaires',
        )
      : _policyText(
          context,
          'أيام دوام مجدولة',
          'Scheduled workdays',
          'Jours de travail planifiés',
        );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final language = Localizations.localeOf(context).languageCode;
    final companyName =
        widget.company.names[language] ??
        widget.company.names['en'] ??
        widget.company.code;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          _policyText(
            context,
            'سياسات أجر الإجازات',
            'Leave pay policies',
            'Règles de rémunération des congés',
          ),
        ),
        actions: [
          IconButton(
            tooltip: _policyText(context, 'تحديث', 'Refresh', 'Actualiser'),
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text(
            _policyText(
              context,
              'الشركة: $companyName',
              'Company: $companyName',
              'Entreprise : $companyName',
            ),
            style: theme.textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          Text(
            _policyText(
              context,
              'لا توجد قاعدة افتراضية. هذه النسبة إعداد للشركة ولا تمثل حكماً قانونياً. يلزم ربط السياسة بدورة راتب قبل تطبيق أي مبلغ.',
              'There is no default. This is a company setting, not a legal rule. A payroll run must consume the policy before any amount is applied.',
              'Aucune règle par défaut. Ce paramètre appartient à l’entreprise et n’est pas une règle légale. Une période de paie doit l’utiliser avant tout calcul.',
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
          ],
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      _policyText(
                        context,
                        'إضافة سياسة مؤرخة',
                        'Add effective-dated policy',
                        'Ajouter une règle datée',
                      ),
                      style: theme.textTheme.titleMedium,
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      key: const ValueKey('leave-pay-policy-type'),
                      initialValue: _leaveType,
                      decoration: InputDecoration(
                        labelText: _policyText(
                          context,
                          'نوع الإجازة',
                          'Leave type',
                          'Type de congé',
                        ),
                      ),
                      items: [
                        for (final type in [
                          'annual',
                          'sick',
                          'unpaid',
                          'personal',
                          'other',
                        ])
                          DropdownMenuItem(
                            value: type,
                            child: Text(_leaveTypeLabel(context, type)),
                          ),
                      ],
                      onChanged: _saving
                          ? null
                          : (value) => setState(() => _leaveType = value),
                      validator: (value) => value == null
                          ? _policyText(
                              context,
                              'اختر النوع',
                              'Select a type',
                              'Choisissez un type',
                            )
                          : null,
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      key: const ValueKey('leave-pay-policy-paid-percent'),
                      controller: _paidPercent,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: InputDecoration(
                        labelText: _policyText(
                          context,
                          'نسبة الأجر %',
                          'Paid percentage %',
                          'Pourcentage payé %',
                        ),
                        helperText: _policyText(
                          context,
                          '0 إلى 100، حتى منزلتين عشريتين',
                          '0 to 100, up to two decimal places',
                          '0 à 100, deux décimales maximum',
                        ),
                      ),
                      validator: (value) =>
                          _paidBasisPoints(value ?? '') == null
                          ? _policyText(
                              context,
                              'أدخل نسبة صحيحة من 0 إلى 100',
                              'Enter a valid percentage from 0 to 100',
                              'Saisissez un pourcentage entre 0 et 100',
                            )
                          : null,
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      key: const ValueKey('leave-pay-policy-unit-basis'),
                      initialValue: _unitBasis,
                      decoration: InputDecoration(
                        labelText: _policyText(
                          context,
                          'أساس عدّ وحدات الإجازة',
                          'Leave unit basis',
                          'Base de calcul des jours',
                        ),
                      ),
                      items: [
                        DropdownMenuItem(
                          value: 'calendar_day',
                          child: Text(_basisLabel(context, 'calendar_day')),
                        ),
                        DropdownMenuItem(
                          value: 'scheduled_work_day',
                          child: Text(
                            _basisLabel(context, 'scheduled_work_day'),
                          ),
                        ),
                      ],
                      onChanged: _saving
                          ? null
                          : (value) => setState(() => _unitBasis = value),
                      validator: (value) => value == null
                          ? _policyText(
                              context,
                              'اختر الأساس',
                              'Select a basis',
                              'Choisissez une base',
                            )
                          : null,
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      key: const ValueKey('leave-pay-policy-period-units'),
                      controller: _periodUnits,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: _policyText(
                          context,
                          'وحدات فترة الراتب',
                          'Units in payroll period',
                          'Unités de la période de paie',
                        ),
                      ),
                      validator: (value) {
                        final units = int.tryParse(value?.trim() ?? '');
                        return units == null || units < 1 || units > 1000
                            ? _policyText(
                                context,
                                'أدخل عدداً من 1 إلى 1000',
                                'Enter a number from 1 to 1000',
                                'Saisissez un nombre de 1 à 1000',
                              )
                            : null;
                      },
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      key: const ValueKey('leave-pay-policy-effective-date'),
                      controller: _dateController,
                      readOnly: true,
                      decoration: InputDecoration(
                        labelText: _policyText(
                          context,
                          'ساري من',
                          'Effective from',
                          'En vigueur à partir du',
                        ),
                        suffixIcon: const Icon(Icons.calendar_month_outlined),
                      ),
                      onTap: _saving ? null : _chooseDate,
                    ),
                    const SizedBox(height: 16),
                    Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: FilledButton.icon(
                        key: const ValueKey('leave-pay-policy-save'),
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
                          _policyText(
                            context,
                            'حفظ السياسة',
                            'Save policy',
                            'Enregistrer la règle',
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),
          Text(
            _policyText(
              context,
              'السياسات السارية في ${_date(_effectiveFrom)}',
              'Policies effective on ${_date(_effectiveFrom)}',
              'Règles en vigueur le ${_date(_effectiveFrom)}',
            ),
            style: theme.textTheme.titleMedium,
          ),
          if (_loading)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_policies.isEmpty)
            Padding(
              padding: const EdgeInsets.all(20),
              child: Text(
                _policyText(
                  context,
                  'لا توجد سياسات سارية لهذا التاريخ.',
                  'No policies are effective on this date.',
                  'Aucune règle en vigueur à cette date.',
                ),
              ),
            )
          else
            for (final policy in _policies)
              Card(
                key: ValueKey('leave-pay-policy-${policy['id']}'),
                child: ListTile(
                  title: Text(
                    _leaveTypeLabel(context, policy['leave_type'] as String),
                  ),
                  subtitle: Text(
                    '${(policy['paid_basis_points'] as int) / 100}% · ${_basisLabel(context, policy['unit_basis'] as String)} · ${policy['units_per_payroll_period']} · ${policy['effective_from']}',
                  ),
                ),
              ),
        ],
      ),
    );
  }
}
