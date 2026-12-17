import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/providers.dart';
import '../data/branch_record.dart';
import '../data/expense_claim_limit_client.dart';
import '../data/host_client.dart';

String _expenseLimitText(BuildContext context, String ar, String en, String fr) =>
    switch (Localizations.localeOf(context).languageCode) {
      'ar' => ar,
      'fr' => fr,
      _ => en,
    };

bool _validLimitDate(String value) {
  if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) return false;
  final parsed = DateTime.tryParse(value);
  return parsed != null &&
      parsed.year > 0 &&
      parsed.toIso8601String().substring(0, 10) == value;
}

bool _validJobTitleId(String value) => RegExp(
  r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
).hasMatch(value.trim());

bool _validLimitAmount(String value) {
  return value.length <= 100 &&
      RegExp(r'^(?:0|[1-9][0-9]*)(?:\.[0-9]+)?$').hasMatch(value);
}

class ExpenseClaimLimitsPage extends ConsumerStatefulWidget {
  const ExpenseClaimLimitsPage({
    super.key,
    required this.company,
    required this.branchId,
    this.client,
  });

  final Company company;
  final String? branchId;
  final ExpenseClaimLimitClient? client;

  @override
  ConsumerState<ExpenseClaimLimitsPage> createState() =>
      _ExpenseClaimLimitsPageState();
}

class _ExpenseClaimLimitsPageState extends ConsumerState<ExpenseClaimLimitsPage> {
  ExpenseClaimLimitSnapshot? _snapshot;
  Object? _error;
  bool _loading = true;
  bool _busy = false;
  int _generation = 0;
  int _scopeGeneration = 0;
  final Map<String, String> _pendingOperations = {};
  final Map<Route<dynamic>, NavigatorState> _scopeDialogRoutes = {};

  ExpenseClaimLimitClient get _client => widget.client ??
      HostExpenseClaimLimitClient(ref.read(hostProvider));

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant ExpenseClaimLimitsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.company.id != widget.company.id ||
        oldWidget.branchId != widget.branchId) {
      _scopeGeneration++;
      _pendingOperations.clear();
      _busy = false;
      final staleRoutes = _scopeDialogRoutes.entries.toList();
      _scopeDialogRoutes.clear();
      for (final entry in staleRoutes) {
        if (entry.key.isActive) entry.value.removeRoute(entry.key);
      }
      _load();
    }
  }

  Future<T?> _showScopeDialog<T>(WidgetBuilder builder) async {
    final navigator = Navigator.of(context, rootNavigator: true);
    final route = DialogRoute<T>(context: context, builder: builder);
    _scopeDialogRoutes[route] = navigator;
    try {
      return await navigator.push<T>(route);
    } finally {
      _scopeDialogRoutes.remove(route);
    }
  }

  Future<String> _token() async {
    final token = ref.read(sessionProvider);
    if (token == null) throw const HostError(ApiFailure.unauthorized);
    return token;
  }

  Future<void> _load() async {
    final generation = ++_generation;
    setState(() {
      _snapshot = null;
      _error = null;
      _loading = true;
    });
    try {
      final result = await _client.load(
        await _token(),
        widget.company.id,
        branchId: widget.branchId,
      );
      if (!mounted || generation != _generation) return;
      setState(() {
        _snapshot = result.canConfigure ? result : null;
        _error = result.canConfigure ? null : const HostError(ApiFailure.forbidden);
      });
    } catch (error) {
      if (mounted && generation == _generation) {
        setState(() {
          _snapshot = null;
          _error = error;
        });
      }
    } finally {
      if (mounted && generation == _generation) {
        setState(() => _loading = false);
      }
    }
  }

  String _failure(Object error) {
    if (error is HostError && error.reason == ApiFailure.unauthorized) {
      return _expenseLimitText(context, 'انتهت الجلسة. سجّل الدخول مجدداً.', 'Your session ended. Sign in again.', 'Votre session a expiré. Reconnectez-vous.');
    }
    if (error is HostError && error.reason == ApiFailure.forbidden) {
      return _expenseLimitText(context, 'لا تملك صلاحية تهيئة الحدود في هذا النطاق.', 'You cannot configure limits in this exact scope.', 'Vous ne pouvez pas configurer les plafonds dans cette portée exacte.');
    }
    if (error is HostError && error.reason == ApiFailure.conflict) {
      return _expenseLimitText(context, 'تغير إعداد الحد. أعد تحميل النطاق قبل المتابعة.', 'The limit changed. Reload this scope before continuing.', 'Le plafond a changé. Rechargez cette portée avant de continuer.');
    }
    return _expenseLimitText(context, 'تعذّر تحميل حدود المطالبات أو حفظها.', 'Could not load or save claim limits.', 'Impossible de charger ou d’enregistrer les plafonds.');
  }

  String _operation(String signature) => _pendingOperations.putIfAbsent(
    signature,
    newOperationId,
  );

  Future<void> _create() async {
    final snapshot = _snapshot;
    if (snapshot == null || !snapshot.canConfigure || _busy) return;
    final scopeGeneration = _scopeGeneration;
    final companyId = widget.company.id;
    final branchId = widget.branchId;
    final activeCategories = snapshot.categories
        .where((category) => category.active)
        .toList();
    if (activeCategories.isEmpty || snapshot.currencies.isEmpty) {
      setState(() {
        _error = StateError('No active category or currency is configured in this exact scope.');
      });
      return;
    }
    final draft = await _showScopeDialog<_LimitDraft>(
      (context) => _LimitDialog(
        categories: activeCategories,
        currencies: snapshot.currencies,
      ),
    );
    if (draft == null ||
        !mounted ||
        scopeGeneration != _scopeGeneration ||
        companyId != widget.company.id ||
        branchId != widget.branchId) {
      return;
    }
    final fields = <String, Object?>{
      'category_id': draft.categoryId,
      'currency': draft.currency,
      'job_title_id': draft.jobTitleId,
      'effective_from': draft.effectiveFrom,
      'effective_to': draft.effectiveTo,
      'limit_kind': draft.kind,
      'maximum_amount': draft.maximumAmount,
      'active': true,
    };
    final signature = jsonEncode({
      'action': 'create',
      'company': companyId,
      'scope': branchId,
      'fields': fields,
    });
    final operationId = _operation(signature);
    await _save(signature, operationId, scopeGeneration, () async {
      await _client.create(
        await _token(),
        companyId,
        branchId: branchId,
        fields: fields,
        operationId: operationId,
      );
    });
  }

  Future<void> _edit(ExpenseClaimLimitRecord row) async {
    final snapshot = _snapshot;
    if (snapshot == null || !snapshot.canConfigure || _busy) return;
    final scopeGeneration = _scopeGeneration;
    final companyId = widget.company.id;
    final branchId = widget.branchId;
    final draft = await _showScopeDialog<_LimitEditDraft>(
      (context) => _LimitEditDialog(limit: row),
    );
    if (draft == null ||
        !mounted ||
        scopeGeneration != _scopeGeneration ||
        companyId != widget.company.id ||
        branchId != widget.branchId ||
        row.branchId != branchId) {
      return;
    }
    final fields = <String, Object?>{
      'effective_from': draft.effectiveFrom,
      'effective_to': draft.effectiveTo,
      'limit_kind': draft.kind,
      'maximum_amount': draft.maximumAmount,
      'active': draft.active,
    };
    final signature = jsonEncode({
      'action': 'update',
      'company': companyId,
      'scope': branchId,
      'id': row.id,
      'version': row.version,
      'fields': fields,
    });
    final operationId = _operation(signature);
    await _save(signature, operationId, scopeGeneration, () async {
      await _client.update(
        await _token(),
        companyId,
        row,
        fields: fields,
        operationId: operationId,
      );
    });
  }

  Future<void> _save(
    String signature,
    String operationId,
    int scopeGeneration,
    Future<void> Function() action,
  ) async {
    if (!mounted || scopeGeneration != _scopeGeneration) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
      if (!mounted || scopeGeneration != _scopeGeneration) return;
      if (_pendingOperations[signature] == operationId) {
        _pendingOperations.remove(signature);
      }
      if (mounted) await _load();
    } catch (error) {
      if (!mounted || scopeGeneration != _scopeGeneration) return;
      if (mounted && error is HostError && error.reason == ApiFailure.conflict) {
        await _load();
      }
      if (mounted && scopeGeneration == _scopeGeneration) {
        setState(() {
          _snapshot = null;
          _error = error;
        });
      }
    } finally {
      if (mounted && scopeGeneration == _scopeGeneration) {
        setState(() => _busy = false);
      }
    }
  }

  String _categoryLabel(String categoryId, String language) {
    final category = _snapshot?.categories
        .where((candidate) => candidate.id == categoryId)
        .firstOrNull;
    if (category == null) {
      return _expenseLimitText(
        context,
        'الفئة غير متاحة في هذا النطاق',
        'Category unavailable in this scope',
        'Catégorie indisponible dans cette portée',
      );
    }
    final inactiveLabel = category.active
        ? ''
        : _expenseLimitText(context, ' · غير نشطة', ' · Inactive', ' · Inactive');
    return '${category.code} · ${category.label(language)}$inactiveLabel';
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(_expenseLimitText(context, 'حدود مطالبات المصاريف', 'Expense claim limits', 'Plafonds des notes de frais')),
      actions: [
        IconButton(
          key: const ValueKey('expense-claim-limits-refresh'),
          tooltip: _expenseLimitText(context, 'تحديث', 'Refresh', 'Actualiser'),
          onPressed: _loading || _busy ? null : _load,
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          widget.branchId == null
              ? _expenseLimitText(context, 'نطاق الشركة فقط؛ لا يرث هذا النطاق قواعد الفروع.', 'Company scope only; this scope does not inherit branch rules.', 'Portée entreprise uniquement ; elle n’hérite pas des règles des succursales.')
              : _expenseLimitText(context, 'فرع واحد محدد فقط؛ لا يرث هذا النطاق قواعد الشركة أو الفروع الأخرى.', 'One exact branch only; this scope does not inherit company or other branch rules.', 'Une seule succursale exacte ; elle n’hérite pas des règles de l’entreprise ni des autres succursales.'),
        ),
        const SizedBox(height: 8),
        Text('${_expenseLimitText(context, 'الفئة والعملة', 'Category and currency', 'Catégorie et devise')}: ${widget.branchId ?? _expenseLimitText(context, 'الشركة', 'Company', 'Entreprise')}${widget.branchId == null ? '' : ' · ${widget.branchId}'}'),
        if (_loading) const LinearProgressIndicator(),
        if (_error != null)
          MaterialBanner(
            content: Text(_failure(_error!)),
            actions: [
              TextButton(
                onPressed: _loading || _busy ? null : _load,
                child: Text(_expenseLimitText(context, 'إعادة المحاولة', 'Retry', 'Réessayer')),
              ),
            ],
          ),
        if (_snapshot case final snapshot?) ...[
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: Text(
                  _expenseLimitText(context, 'القواعد (${snapshot.limits.length})', 'Rules (${snapshot.limits.length})', 'Règles (${snapshot.limits.length})'),
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              FilledButton.icon(
                key: const ValueKey('expense-claim-limit-create'),
                onPressed: _busy ? null : _create,
                icon: const Icon(Icons.add),
                label: Text(_expenseLimitText(context, 'إضافة حد', 'Add limit', 'Ajouter un plafond')),
              ),
            ],
          ),
          Text(_expenseLimitText(context, 'اختر صراحةً حدّاً أقصى أو غير محدود. لا يوجد حد أو تحويل عملات افتراضي.', 'Choose an explicit maximum or unlimited rule. No default cap or currency conversion is assumed.', 'Choisissez explicitement un maximum ou une règle illimitée. Aucun plafond ni conversion par défaut.'), style: Theme.of(context).textTheme.bodySmall),
          if (snapshot.limits.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 20),
              child: Text(_expenseLimitText(context, 'لا توجد قواعد في هذا النطاق؛ لن يُفترض حد تلقائي.', 'No rules exist in this scope; no limit is assumed.', 'Aucune règle dans cette portée ; aucun plafond ne sera supposé.')),
            ),
          for (final row in snapshot.limits)
            Card(
              child: ListTile(
                key: ValueKey('expense-claim-limit-${row.id}'),
                title: Text('${_categoryLabel(row.categoryId, Localizations.localeOf(context).languageCode)} · ${row.currency}'),
                subtitle: Text(_summary(row)),
                trailing: IconButton(
                  key: ValueKey('expense-claim-limit-edit-${row.id}'),
                  tooltip: _expenseLimitText(context, 'تعديل النسخة', 'Edit version', 'Modifier la version'),
                  onPressed: _busy ? null : () => _edit(row),
                  icon: const Icon(Icons.edit_outlined),
                ),
              ),
            ),
          Text(_expenseLimitText(context, 'يطبّق الخادم القاعدة الأكثر تحديداً ضمن النطاق والفئة والعملة، ويرفض الغموض. تحفظ كل مطالبة مقدمة لقطة من القاعدة النافذة؛ لا يتغير التاريخ عند تعديل إعداد لاحق.', 'The server selects the most specific rule within this exact scope, category, and currency, and rejects ambiguity. Each new submission snapshots its effective rule; later configuration changes do not rewrite history.', 'Le serveur choisit la règle la plus précise dans cette portée, catégorie et devise, et rejette toute ambiguïté. Chaque nouvelle soumission conserve une copie de la règle applicable ; les changements ultérieurs ne réécrivent pas l’historique.'), style: Theme.of(context).textTheme.bodySmall),
        ],
      ],
    ),
  );

  String _summary(ExpenseClaimLimitRecord row) {
    final target = row.jobTitleId == null
        ? _expenseLimitText(context, 'عام', 'General', 'Général')
        : _expenseLimitText(context, 'الدور الوظيفي ${row.jobTitleId}', 'Job title ${row.jobTitleId}', 'Fonction ${row.jobTitleId}');
    final amount = row.kind == 'unlimited'
        ? _expenseLimitText(context, 'غير محدود', 'Unlimited', 'Illimité')
        : '${row.maximumAmount} ${row.currency}';
    final dates = row.effectiveTo == null
        ? '${row.effectiveFrom} → ∞'
        : '${row.effectiveFrom} → ${row.effectiveTo}';
    final active = row.active
        ? _expenseLimitText(context, 'نشط', 'Active', 'Actif')
        : _expenseLimitText(context, 'متوقف', 'Inactive', 'Inactif');
    return '$target · $amount · $dates · $active · v${row.version}';
  }
}

class _LimitDraft {
  const _LimitDraft({
    required this.categoryId,
    required this.currency,
    required this.jobTitleId,
    required this.effectiveFrom,
    required this.effectiveTo,
    required this.kind,
    required this.maximumAmount,
  });

  final String categoryId;
  final String currency;
  final String? jobTitleId;
  final String effectiveFrom;
  final String? effectiveTo;
  final String kind;
  final String? maximumAmount;
}

class _LimitEditDraft {
  const _LimitEditDraft({
    required this.effectiveFrom,
    required this.effectiveTo,
    required this.kind,
    required this.maximumAmount,
    required this.active,
  });

  final String effectiveFrom;
  final String? effectiveTo;
  final String kind;
  final String? maximumAmount;
  final bool active;
}

class _LimitDialog extends StatefulWidget {
  const _LimitDialog({required this.categories, required this.currencies});
  final List<ExpenseClaimLimitCategory> categories;
  final List<String> currencies;

  @override
  State<_LimitDialog> createState() => _LimitDialogState();
}

class _LimitDialogState extends State<_LimitDialog> {
  final _form = GlobalKey<FormState>();
  final _jobTitleId = TextEditingController();
  final _effectiveFrom = TextEditingController();
  final _effectiveTo = TextEditingController();
  final _maximumAmount = TextEditingController();
  String? _categoryId;
  String? _currency;
  String _kind = 'maximum';

  @override
  void initState() {
    super.initState();
    _categoryId = widget.categories.first.id;
    _currency = widget.currencies.first;
  }

  @override
  void dispose() {
    _jobTitleId.dispose();
    _effectiveFrom.dispose();
    _effectiveTo.dispose();
    _maximumAmount.dispose();
    super.dispose();
  }

  String? _dateValidator(String? value, {required bool requiredValue}) {
    final text = value?.trim() ?? '';
    if (text.isEmpty) {
      return requiredValue
          ? _expenseLimitText(context, 'تاريخ النفاذ مطلوب.', 'Effective date is required.', 'La date d’effet est obligatoire.')
          : null;
    }
    if (!_validLimitDate(text)) {
      return _expenseLimitText(context, 'استخدم تاريخاً صالحاً بصيغة YYYY-MM-DD.', 'Enter a valid YYYY-MM-DD date.', 'Saisissez une date valide au format AAAA-MM-JJ.');
    }
    return null;
  }

  String? _amountValidator(String? value) {
    if (_kind == 'unlimited') return null;
    final amount = value?.trim() ?? '';
    if (!_validLimitAmount(amount)) {
      return _expenseLimitText(context, 'أدخل مبلغاً عشرياً نصياً صالحاً.', 'Enter a plain decimal amount.', 'Saisissez un montant décimal simple.');
    }
    return null;
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(_expenseLimitText(context, 'قاعدة حد جديدة', 'New limit rule', 'Nouvelle règle de plafond')),
    content: SizedBox(
      width: 520,
      child: Form(
        key: _form,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<String>(
                key: const ValueKey('expense-limit-category'),
                initialValue: _categoryId,
                decoration: InputDecoration(labelText: _expenseLimitText(context, 'الفئة', 'Category', 'Catégorie')),
                items: [for (final row in widget.categories) DropdownMenuItem(value: row.id, child: Text('${row.code} · ${row.label(Localizations.localeOf(context).languageCode)}'))],
                onChanged: (value) => setState(() => _categoryId = value),
                validator: (value) => value == null ? _expenseLimitText(context, 'اختر فئة.', 'Choose a category.', 'Choisissez une catégorie.') : null,
              ),
              DropdownButtonFormField<String>(
                key: const ValueKey('expense-limit-currency'),
                initialValue: _currency,
                decoration: InputDecoration(labelText: _expenseLimitText(context, 'العملة', 'Currency', 'Devise')),
                items: [for (final code in widget.currencies) DropdownMenuItem(value: code, child: Text(code))],
                onChanged: (value) => setState(() => _currency = value),
                validator: (value) => value == null ? _expenseLimitText(context, 'اختر عملة.', 'Choose a currency.', 'Choisissez une devise.') : null,
              ),
              TextFormField(
                key: const ValueKey('expense-limit-job-title-id'),
                controller: _jobTitleId,
                decoration: InputDecoration(labelText: _expenseLimitText(context, 'UUID الدور الوظيفي (اختياري؛ فارغ = عام)', 'Job-title UUID (optional; empty = general)', 'UUID du poste (facultatif ; vide = général)')),
                validator: (value) {
                  final id = value?.trim() ?? '';
                  return id.isEmpty || _validJobTitleId(id)
                      ? null
                      : _expenseLimitText(context, 'معرّف الدور الوظيفي غير صالح.', 'Invalid job-title UUID.', 'UUID du poste invalide.');
                },
              ),
              TextFormField(
                key: const ValueKey('expense-limit-effective-from'),
                controller: _effectiveFrom,
                decoration: InputDecoration(labelText: _expenseLimitText(context, 'نافذ من (YYYY-MM-DD)', 'Effective from (YYYY-MM-DD)', 'Applicable à partir du (AAAA-MM-JJ)')),
                validator: (value) => _dateValidator(value, requiredValue: true),
              ),
              TextFormField(
                key: const ValueKey('expense-limit-effective-to'),
                controller: _effectiveTo,
                decoration: InputDecoration(labelText: _expenseLimitText(context, 'نافذ حتى (اختياري)', 'Effective to (optional)', 'Applicable jusqu’au (facultatif)')),
                validator: (value) {
                  final error = _dateValidator(value, requiredValue: false);
                  if (error != null) return error;
                  final end = value?.trim() ?? '';
                  if (end.isNotEmpty && _validLimitDate(_effectiveFrom.text.trim()) && end.compareTo(_effectiveFrom.text.trim()) < 0) {
                    return _expenseLimitText(context, 'تاريخ النهاية يسبق تاريخ البداية.', 'End date precedes start date.', 'La fin précède le début.');
                  }
                  return null;
                },
              ),
              DropdownButtonFormField<String>(
                key: const ValueKey('expense-limit-kind'),
                initialValue: _kind,
                decoration: InputDecoration(labelText: _expenseLimitText(context, 'نوع القاعدة', 'Rule type', 'Type de règle')),
                items: [
                  DropdownMenuItem(value: 'maximum', child: Text(_expenseLimitText(context, 'حد أقصى لكل مطالبة', 'Maximum per claim', 'Maximum par demande'))),
                  DropdownMenuItem(value: 'unlimited', child: Text(_expenseLimitText(context, 'غير محدود صراحةً', 'Explicitly unlimited', 'Explicitement illimité'))),
                ],
                onChanged: (value) => setState(() => _kind = value ?? 'maximum'),
              ),
              TextFormField(
                key: const ValueKey('expense-limit-maximum-amount'),
                controller: _maximumAmount,
                enabled: _kind == 'maximum',
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(labelText: _expenseLimitText(context, 'المبلغ العشري (اتركه فارغاً لغير المحدود)', 'Decimal amount (empty for unlimited)', 'Montant décimal (vide si illimité)')),
                validator: _amountValidator,
              ),
              const SizedBox(height: 8),
              Text(_expenseLimitText(context, 'أدخل المبلغ كنص عشري كما هو؛ لا يجري تقريب أو تحويل عملة.', 'Enter the amount as a plain decimal string; no rounding or currency conversion is performed.', 'Saisissez le montant comme chaîne décimale ; aucun arrondi ni conversion n’est effectué.'), style: Theme.of(context).textTheme.bodySmall),
            ],
          ),
        ),
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(_expenseLimitText(context, 'إلغاء', 'Cancel', 'Annuler'))),
      FilledButton(
        key: const ValueKey('expense-limit-save'),
        onPressed: () {
          if (!_form.currentState!.validate()) return;
          Navigator.pop(context, _LimitDraft(
            categoryId: _categoryId!,
            currency: _currency!,
            jobTitleId: _jobTitleId.text.trim().isEmpty ? null : _jobTitleId.text.trim(),
            effectiveFrom: _effectiveFrom.text.trim(),
            effectiveTo: _effectiveTo.text.trim().isEmpty ? null : _effectiveTo.text.trim(),
            kind: _kind,
            maximumAmount: _kind == 'unlimited' ? null : _maximumAmount.text.trim(),
          ));
        },
        child: Text(_expenseLimitText(context, 'إنشاء', 'Create', 'Créer')),
      ),
    ],
  );
}

class _LimitEditDialog extends StatefulWidget {
  const _LimitEditDialog({required this.limit});
  final ExpenseClaimLimitRecord limit;

  @override
  State<_LimitEditDialog> createState() => _LimitEditDialogState();
}

class _LimitEditDialogState extends State<_LimitEditDialog> {
  final _form = GlobalKey<FormState>();
  late final _effectiveFrom = TextEditingController(text: widget.limit.effectiveFrom);
  late final _effectiveTo = TextEditingController(text: widget.limit.effectiveTo ?? '');
  late final _maximumAmount = TextEditingController(text: widget.limit.maximumAmount ?? '');
  late String _kind = widget.limit.kind;
  late bool _active = widget.limit.active;

  @override
  void dispose() {
    _effectiveFrom.dispose();
    _effectiveTo.dispose();
    _maximumAmount.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(_expenseLimitText(context, 'تعديل النسخة ${widget.limit.version}', 'Edit version ${widget.limit.version}', 'Modifier la version ${widget.limit.version}')),
    content: SizedBox(
      width: 500,
      child: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('${widget.limit.currency} · ${widget.limit.categoryId} · ${widget.limit.jobTitleId ?? _expenseLimitText(context, 'عام', 'General', 'Général')}'),
            TextFormField(
              key: const ValueKey('expense-limit-edit-effective-from'),
              controller: _effectiveFrom,
              decoration: InputDecoration(labelText: _expenseLimitText(context, 'نافذ من (YYYY-MM-DD)', 'Effective from (YYYY-MM-DD)', 'Applicable à partir du (AAAA-MM-JJ)')),
              validator: (value) => value == null || !_validLimitDate(value.trim()) ? _expenseLimitText(context, 'تاريخ النفاذ غير صالح.', 'Enter a valid effective date.', 'Saisissez une date d’effet valide.') : null,
            ),
            TextFormField(
              key: const ValueKey('expense-limit-edit-effective-to'),
              controller: _effectiveTo,
              decoration: InputDecoration(labelText: _expenseLimitText(context, 'نافذ حتى (اختياري)', 'Effective to (optional)', 'Applicable jusqu’au (facultatif)')),
              validator: (value) {
                final end = value?.trim() ?? '';
                if (end.isNotEmpty && !_validLimitDate(end)) return _expenseLimitText(context, 'تاريخ النهاية غير صالح.', 'Enter a valid end date.', 'Saisissez une date de fin valide.');
                if (end.isNotEmpty && _validLimitDate(_effectiveFrom.text.trim()) && end.compareTo(_effectiveFrom.text.trim()) < 0) return _expenseLimitText(context, 'تاريخ النهاية يسبق البداية.', 'End date precedes start date.', 'La fin précède le début.');
                return null;
              },
            ),
            DropdownButtonFormField<String>(
              key: const ValueKey('expense-limit-edit-kind'),
              initialValue: _kind,
              decoration: InputDecoration(labelText: _expenseLimitText(context, 'نوع القاعدة', 'Rule type', 'Type de règle')),
              items: [
                DropdownMenuItem(value: 'maximum', child: Text(_expenseLimitText(context, 'حد أقصى', 'Maximum', 'Maximum'))),
                DropdownMenuItem(value: 'unlimited', child: Text(_expenseLimitText(context, 'غير محدود صراحةً', 'Explicitly unlimited', 'Explicitement illimité'))),
              ],
              onChanged: (value) => setState(() => _kind = value ?? 'maximum'),
            ),
            TextFormField(
              key: const ValueKey('expense-limit-edit-maximum-amount'),
              controller: _maximumAmount,
              enabled: _kind == 'maximum',
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(labelText: _expenseLimitText(context, 'المبلغ العشري', 'Decimal amount', 'Montant décimal')),
              validator: (value) => _kind == 'unlimited' || _validLimitAmount(value?.trim() ?? '') ? null : _expenseLimitText(context, 'أدخل مبلغاً عشرياً صالحاً.', 'Enter a plain decimal amount.', 'Saisissez un montant décimal simple.'),
            ),
            SwitchListTile(
              key: const ValueKey('expense-limit-edit-active'),
              contentPadding: EdgeInsets.zero,
              title: Text(_expenseLimitText(context, 'نشط', 'Active', 'Actif')),
              value: _active,
              onChanged: (value) => setState(() => _active = value),
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(_expenseLimitText(context, 'إلغاء', 'Cancel', 'Annuler'))),
      FilledButton(
        key: const ValueKey('expense-limit-edit-save'),
        onPressed: () {
          if (!_form.currentState!.validate()) return;
          Navigator.pop(context, _LimitEditDraft(
            effectiveFrom: _effectiveFrom.text.trim(),
            effectiveTo: _effectiveTo.text.trim().isEmpty ? null : _effectiveTo.text.trim(),
            kind: _kind,
            maximumAmount: _kind == 'unlimited' ? null : _maximumAmount.text.trim(),
            active: _active,
          ));
        },
        child: Text(_expenseLimitText(context, 'حفظ النسخة', 'Save version', 'Enregistrer la version')),
      ),
    ],
  );
}
