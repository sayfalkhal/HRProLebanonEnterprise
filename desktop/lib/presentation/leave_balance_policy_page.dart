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
  final _configuration = TextEditingController();
  final _effectiveDateController = TextEditingController();
  DateTime? _effectiveFrom;
  String? _leaveType;
  String? _historyLeaveType;
  String? _pendingConfiguration;
  String? _pendingLeaveType;
  String? _pendingEffectiveFrom;
  String? _pendingIdempotencyKey;
  List<Map<String, dynamic>> _policies = const [];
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
    _configuration.dispose();
    _effectiveDateController.dispose();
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
    } finally {
      if (mounted && generation == _loadGeneration) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _chooseDate() async {
    final selected = await showDatePicker(
      context: context,
      initialDate: _effectiveFrom ?? DateTime.now(),
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (selected == null || !mounted) return;
    setState(() {
      _effectiveFrom = DateTime(selected.year, selected.month, selected.day);
      _effectiveDateController.text = _date(_effectiveFrom!);
    });
  }

  Map<String, dynamic>? _parseConfiguration(String value) {
    try {
      final decoded = jsonDecode(value);
      return decoded is Map<String, dynamic> ? decoded : null;
    } on FormatException {
      return null;
    }
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    final token = ref.read(sessionProvider);
    final configuration = _parseConfiguration(_configuration.text.trim());
    if (token == null ||
        _leaveType == null ||
        _effectiveFrom == null ||
        configuration == null) {
      return;
    }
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
      _configuration.clear();
      _pendingLeaveType = null;
      _pendingEffectiveFrom = null;
      _pendingConfiguration = null;
      _pendingIdempotencyKey = null;
      await _load();
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = _balancePolicyText(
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
              'تُحفظ كل نسخة بتاريخ ونوع إجازة. الإعدادات محفوظة كما أدخلها المسؤول ولا تحتسب أرصدة أو استحقاقات.',
              'Each version is stored by leave type and effective date. Configuration is kept as entered and does not calculate balances or entitlements.',
              'Chaque version est enregistrée par type de congé et date d’effet. La configuration est conservée telle quelle et ne calcule aucun solde ni droit.',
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
                          : (value) => setState(() => _leaveType = value),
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
                    TextFormField(
                      key: const ValueKey(
                        'leave-balance-policy-configuration',
                      ),
                      controller: _configuration,
                      minLines: 4,
                      maxLines: 10,
                      decoration: InputDecoration(
                        labelText: _balancePolicyText(
                          context,
                          'إعداد السياسة بصيغة JSON',
                          'Policy configuration JSON',
                          'Configuration JSON de la règle',
                        ),
                        helperText: _balancePolicyText(
                          context,
                          'أدخل كائناً JSON. لا تُفسّر هذه الشاشة حقوله.',
                          'Enter a JSON object. This screen does not interpret its fields.',
                          'Saisissez un objet JSON. Cet écran n’interprète pas ses champs.',
                        ),
                      ),
                      validator: (value) =>
                          _parseConfiguration(value?.trim() ?? '') == null
                          ? _balancePolicyText(
                              context,
                              'أدخل كائناً JSON صالحاً.',
                              'Enter a valid JSON object.',
                              'Saisissez un objet JSON valide.',
                            )
                          : null,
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
