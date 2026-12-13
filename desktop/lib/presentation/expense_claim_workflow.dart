import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/providers.dart';
import '../data/branch_record.dart';
import '../data/host_client.dart';
import 'expense_claim_limits_page.dart';

String _expenseWorkflowText(BuildContext context, String ar, String en, String fr) =>
    switch (Localizations.localeOf(context).languageCode) {
      'ar' => ar,
      'fr' => fr,
      _ => en,
    };

bool _isExpenseUuid(String value) => RegExp(
  r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
).hasMatch(value.trim());

class ExpenseClaimConfigurationPage extends ConsumerStatefulWidget {
  const ExpenseClaimConfigurationPage({required this.company, super.key});
  final Company company;

  @override
  ConsumerState<ExpenseClaimConfigurationPage> createState() =>
      _ExpenseClaimConfigurationPageState();
}

class _ExpenseClaimConfigurationPageState
    extends ConsumerState<ExpenseClaimConfigurationPage> {
  final _branch = TextEditingController();
  final _code = TextEditingController();
  final _ar = TextEditingController();
  final _en = TextEditingController();
  final _fr = TextEditingController();
  final _currency = TextEditingController();
  final _reviewers = TextEditingController();
  bool _companyScope = true;
  bool _loading = false;
  bool _busy = false;
  bool _canConfigure = false;
  String? _error;
  int _loadGeneration = 0;
  List<Map<String, dynamic>> _categories = [];
  List<Map<String, dynamic>> _currencies = [];
  Map<String, dynamic>? _policy;
  final Map<String, String> _pending = {};

  String? get _branchId => _companyScope ? null : _branch.text.trim();

  void _clearScopeData() {
    _loadGeneration++;
    _loading = false;
    _categories = [];
    _currencies = [];
    _policy = null;
    _canConfigure = false;
    _error = null;
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _branch.dispose();
    _code.dispose();
    _ar.dispose();
    _en.dispose();
    _fr.dispose();
    _currency.dispose();
    _reviewers.dispose();
    super.dispose();
  }

  Future<String> _token() async {
    final value = ref.read(sessionProvider);
    if (value == null) throw const HostError(ApiFailure.unauthorized);
    return value;
  }

  List<Map<String, dynamic>> _rows(Object? raw) => raw is List
      ? [for (final value in raw) if (value is Map) Map<String, dynamic>.from(value)]
      : const [];

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    final branchId = _branchId;
    if (!_companyScope && !_isExpenseUuid(branchId!)) {
      setState(() {
        _clearScopeData();
        _error = _expenseWorkflowText(
          context,
          'أدخل UUID صالحاً لاختيار نطاق الفرع المحدد.',
          'Enter a valid UUID to select the exact branch scope.',
          'Saisissez un UUID valide pour choisir la portée exacte de la succursale.',
        );
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
      _categories = [];
      _currencies = [];
      _policy = null;
      _canConfigure = false;
    });
    try {
      final host = ref.read(hostProvider);
      final token = await _token();
      final responses = await Future.wait([
        host.expenseClaimCategories(token, widget.company.id, branchId: branchId),
        host.expenseClaimCurrencies(token, widget.company.id, branchId: branchId),
        host.expenseClaimReviewPolicy(token, widget.company.id, branchId: branchId),
      ]);
      if (!mounted || generation != _loadGeneration) return;
      final categories = responses[0];
      final currencies = responses[1];
      final policy = responses[2];
      final capabilities = categories['capabilities'];
      final currencyCapabilities = currencies['capabilities'];
      final policyCapabilities = policy['capabilities'];
      setState(() {
        _categories = _rows(categories['categories']);
        _currencies = _rows(currencies['currencies']);
        final value = policy['policy'];
        _policy = value is Map ? Map<String, dynamic>.from(value) : null;
        _canConfigure = capabilities is Map &&
            capabilities['can_configure'] == true &&
            currencyCapabilities is Map &&
            currencyCapabilities['can_configure'] == true &&
            policyCapabilities is Map &&
            policyCapabilities['can_configure'] == true;
      });
    } catch (error) {
      if (mounted && generation == _loadGeneration) setState(() => _error = _failure(error));
    } finally {
      if (mounted && generation == _loadGeneration) setState(() => _loading = false);
    }
  }

  String _failure(Object error) {
    if (error is HostError && error.reason == ApiFailure.forbidden) {
      return _expenseWorkflowText(
        context,
        'لا تملك صلاحية تهيئة المصاريف في هذا النطاق.',
        'You cannot configure expenses in this scope.',
        'Vous ne pouvez pas configurer les frais dans cette portée.',
      );
    }
    if (error is HostError && error.reason == ApiFailure.conflict) {
      return _expenseWorkflowText(
        context,
        'تغير إعداد النطاق. أعد تحميله قبل المتابعة.',
        'Scope configuration changed. Reload before continuing.',
        'La configuration a changé. Rechargez-la avant de continuer.',
      );
    }
    return _expenseWorkflowText(
      context,
      'تعذّر تحميل الإعدادات أو حفظها. أعد المحاولة.',
      'Could not load or save configuration. Retry.',
      'Impossible de charger ou d’enregistrer la configuration. Réessayez.',
    );
  }

  String _operation(String signature) => _pending.putIfAbsent(signature, newOperationId);

  Future<void> _save({
    required String action,
    required Map<String, Object?> fields,
    String? id,
    int? version,
  }) async {
    final scope = _branchId;
    final signature = jsonEncode({
      'action': action,
      'scope': scope,
      'id': id,
      'version': version,
      'fields': fields,
    });
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final token = await _token();
      final host = ref.read(hostProvider);
      if (action == 'category') {
        await host.saveExpenseClaimCategory(
          token,
          widget.company.id,
          _operation(signature),
          fields,
          categoryId: id,
          version: version,
        );
      } else if (action == 'currency') {
        await host.saveExpenseClaimCurrency(
          token,
          widget.company.id,
          _operation(signature),
          fields,
          currency: id,
          version: version,
        );
      } else {
        await host.saveExpenseClaimReviewPolicy(
          token,
          widget.company.id,
          _operation(signature),
          fields,
          policyId: id,
          version: version,
        );
      }
      _pending.remove(signature);
      if (mounted) await _load();
    } catch (error) {
      if (mounted && error is HostError && error.reason == ApiFailure.conflict) {
        await _load();
      }
      if (mounted) setState(() => _error = _failure(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _category({Map<String, dynamic>? row, bool active = true}) async {
    final source = row;
    _code.text = '${source?['code'] ?? ''}';
    _ar.text = '${source?['label_ar'] ?? ''}';
    _en.text = '${source?['label_en'] ?? ''}';
    _fr.text = '${source?['label_fr'] ?? ''}';
    final form = await showDialog<Map<String, Object?>>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(_expenseWorkflowText(dialogContext, 'فئة مصروف', 'Expense category', 'Catégorie de frais')),
        content: SizedBox(
          width: 460,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
              controller: _code,
              decoration: InputDecoration(
                labelText: _expenseWorkflowText(
                  dialogContext,
                  'الرمز',
                  'Code',
                  'Code',
                ),
              ),
            ),
            TextField(controller: _ar, decoration: const InputDecoration(labelText: 'العربية')),
            TextField(controller: _en, decoration: const InputDecoration(labelText: 'English')),
            TextField(controller: _fr, decoration: const InputDecoration(labelText: 'Français')),
            const SizedBox(height: 8),
            Text(_expenseWorkflowText(dialogContext, 'لا تُنشأ فئات تلقائياً.', 'Categories are never seeded automatically.', 'Aucune catégorie n’est créée automatiquement.')),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: Text(_expenseWorkflowText(dialogContext, 'إلغاء', 'Cancel', 'Annuler'))),
          FilledButton(
            key: const ValueKey('expense-category-save'),
            onPressed: () {
              final code = _code.text.trim();
              final ar = _ar.text.trim();
              final en = _en.text.trim();
              final fr = _fr.text.trim();
              if (code.isEmpty || ar.isEmpty || en.isEmpty || fr.isEmpty) return;
              Navigator.pop(dialogContext, {'code': code, 'label_ar': ar, 'label_en': en, 'label_fr': fr});
            },
            child: Text(_expenseWorkflowText(dialogContext, 'حفظ', 'Save', 'Enregistrer')),
          ),
        ],
      ),
    );
    if (form == null || !mounted) return;
    await _save(
      action: 'category',
      id: source?['id'] as String?,
      version: source?['version'] as int?,
      fields: {'branch_id': _branchId, ...form, 'active': source == null ? true : active},
    );
  }

  Future<void> _currency({Map<String, dynamic>? row, bool active = true}) async {
    _currency.text = '${row?['currency'] ?? ''}';
    final form = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(_expenseWorkflowText(dialogContext, 'رمز العملة', 'Currency code', 'Code devise')),
        content: TextField(controller: _currency, textCapitalization: TextCapitalization.characters, decoration: InputDecoration(labelText: _expenseWorkflowText(dialogContext, 'ثلاثة أحرف كبيرة فقط', 'Three uppercase letters', 'Trois lettres majuscules'))),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: Text(_expenseWorkflowText(dialogContext, 'إلغاء', 'Cancel', 'Annuler'))),
          FilledButton(key: const ValueKey('expense-currency-save'), onPressed: () { final value = _currency.text.trim().toUpperCase(); if (RegExp(r'^[A-Z]{3}$').hasMatch(value)) Navigator.pop(dialogContext, value); }, child: Text(_expenseWorkflowText(dialogContext, 'حفظ', 'Save', 'Enregistrer'))),
        ],
      ),
    );
    if (form == null || !mounted) return;
    await _save(action: 'currency', id: row?['currency'] as String?, version: row?['version'] as int?, fields: {'branch_id': _branchId, 'currency': form, 'active': row == null ? true : active});
  }

  Future<void> _reviewPolicy() async {
    final row = _policy;
    _reviewers.text = ((row?['reviewer_user_ids'] as List?) ?? const []).join('\n');
    final form = await showDialog<List<String>>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(_expenseWorkflowText(dialogContext, 'ترتيب المراجعين', 'Ordered reviewers', 'Ordre des réviseurs')),
        content: SizedBox(width: 460, child: Column(mainAxisSize: MainAxisSize.min, children: [TextField(controller: _reviewers, minLines: 3, maxLines: 8, decoration: InputDecoration(labelText: _expenseWorkflowText(dialogContext, 'معرّف مستخدم في كل سطر', 'One reviewer user UUID per line', 'Un UUID de réviseur par ligne'))), const SizedBox(height: 8), Text(_expenseWorkflowText(dialogContext, 'يُحفظ الترتيب كما أُدخل. يجب إدخال المراجعين صراحةً؛ لا يوجد مراجع افتراضي. لا يمكن لمقدم المطالبة مراجعتها.', 'Order is preserved exactly. Reviewers are explicit; no reviewer is defaulted. A claim submitter cannot review their own claim.', 'L’ordre saisi est conservé. Les réviseurs sont explicites ; aucun n’est prédéfini. Le demandeur ne peut pas examiner sa propre demande.'))])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: Text(_expenseWorkflowText(dialogContext, 'إلغاء', 'Cancel', 'Annuler'))),
          FilledButton(key: const ValueKey('expense-review-policy-save'), onPressed: () { final values = _reviewers.text.split(RegExp(r'[\s,]+')).where((e) => e.isNotEmpty).toList(); if (values.isEmpty || values.any((e) => !RegExp(r'^[0-9a-fA-F-]{36}$').hasMatch(e)) || values.toSet().length != values.length) return; Navigator.pop(dialogContext, values); }, child: Text(_expenseWorkflowText(dialogContext, 'حفظ الترتيب', 'Save order', 'Enregistrer l’ordre'))),
        ],
      ),
    );
    if (form == null || !mounted) return;
    await _save(action: 'policy', id: row?['id'] as String?, version: row?['version'] as int?, fields: {'branch_id': _branchId, 'reviewer_user_ids': form, 'active': row == null ? true : row['active'] == true});
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(_expenseWorkflowText(context, 'تهيئة مطالبات المصاريف', 'Expense claim setup', 'Configuration des notes de frais'))),
    body: ListView(padding: const EdgeInsets.all(16), children: [
      SwitchListTile(
        key: const ValueKey('expense-config-company-scope'),
        title: Text(_expenseWorkflowText(context, 'نطاق الشركة', 'Company scope', 'Portée de l’entreprise')),
        subtitle: Text(_expenseWorkflowText(context, 'إيقافه يختار فرعاً واحداً فقط؛ لا يوجد توريث بين النطاقات.', 'Off selects one exact branch. Configuration never inherits between scopes.', 'Désactivez pour choisir une seule succursale. Aucune portée n’hérite d’une autre.')),
        value: _companyScope,
        onChanged: _busy ? null : (value) => setState(() { _companyScope = value; _clearScopeData(); }),
      ),
      if (!_companyScope) TextField(key: const ValueKey('expense-config-branch-id'), controller: _branch, onChanged: (_) => setState(_clearScopeData), decoration: InputDecoration(labelText: _expenseWorkflowText(context, 'معرّف الفرع', 'Branch UUID', 'UUID de succursale'))),
      Row(children: [Expanded(child: Text(_branchId == null ? _expenseWorkflowText(context, 'نطاق الشركة', 'Company scope', 'Portée de l’entreprise') : _expenseWorkflowText(context, 'الفرع', 'Branch', 'Succursale') + ' $_branchId')), FilledButton.icon(key: const ValueKey('expense-config-load'), onPressed: _loading || _busy ? null : _load, icon: const Icon(Icons.refresh), label: Text(_expenseWorkflowText(context, 'تحميل النطاق', 'Load scope', 'Charger la portée')))]),
      if (_loading) const LinearProgressIndicator(),
      if (_error != null) MaterialBanner(content: Text(_error!), actions: [TextButton(onPressed: _load, child: Text(_expenseWorkflowText(context, 'إعادة المحاولة', 'Retry', 'Réessayer')))]),
      if (!_loading && _error == null && !_canConfigure) Padding(padding: const EdgeInsets.all(12), child: Text(_expenseWorkflowText(context, 'يمكن قراءة الحالة فقط إذا سمح الخادم؛ لا تتوفر صلاحية التهيئة في هذا النطاق.', 'Configuration is unavailable in this scope. The server remains authoritative.', 'La configuration est indisponible dans cette portée. Le serveur reste autoritaire.'))),
      if (_canConfigure) ...[
        _section(context, 'expense-categories-section', _expenseWorkflowText(context, 'الفئات', 'Categories', 'Catégories'), [
          FilledButton.icon(key: const ValueKey('expense-category-create'), onPressed: _busy ? null : () => _category(), icon: const Icon(Icons.add), label: Text(_expenseWorkflowText(context, 'إضافة فئة', 'Add category', 'Ajouter une catégorie'))),
          for (final row in _categories) ListTile(
            title: Text('${row['code']} · ${_categoryName(context, row)}'),
            subtitle: Text('${row['label_ar']} · ${row['label_en']} · ${row['label_fr']}'),
            trailing: Wrap(children: [
              IconButton(key: ValueKey('expense-category-edit-${row['id']}'), onPressed: _busy ? null : () => _category(row: row, active: row['active'] == true), icon: const Icon(Icons.edit_outlined), tooltip: _expenseWorkflowText(context, 'تعديل', 'Edit', 'Modifier')),
              IconButton(key: ValueKey('expense-category-toggle-${row['id']}'), onPressed: _busy ? null : () => _save(action: 'category', id: row['id'] as String?, version: row['version'] as int?, fields: {'branch_id': _branchId, 'code': row['code'], 'label_ar': row['label_ar'], 'label_en': row['label_en'], 'label_fr': row['label_fr'], 'active': row['active'] != true}), icon: Icon(row['active'] == true ? Icons.archive_outlined : Icons.restore), tooltip: _expenseWorkflowText(context, 'تفعيل/إيقاف', 'Activate/deactivate', 'Activer/désactiver')),
            ]),
          ),
        ]),
        _section(context, 'expense-currencies-section', _expenseWorkflowText(context, 'العملات', 'Currencies', 'Devises'), [
          FilledButton.icon(key: const ValueKey('expense-currency-create'), onPressed: _busy ? null : () => _currency(), icon: const Icon(Icons.add), label: Text(_expenseWorkflowText(context, 'إضافة رمز', 'Add code', 'Ajouter un code'))),
          for (final row in _currencies) ListTile(title: Text('${row['currency']}'), subtitle: Text(row['active'] == true ? _expenseWorkflowText(context, 'نشطة', 'Active', 'Active') : _expenseWorkflowText(context, 'متوقفة', 'Inactive', 'Inactive')), trailing: IconButton(key: ValueKey('expense-currency-toggle-${row['currency']}'), onPressed: _busy ? null : () => _save(action: 'currency', id: row['currency'] as String?, version: row['version'] as int?, fields: {'branch_id': _branchId, 'currency': row['currency'], 'active': row['active'] != true}), icon: Icon(row['active'] == true ? Icons.archive_outlined : Icons.restore))),
        ]),
        _section(context, 'expense-review-policy-section', _expenseWorkflowText(context, 'سياسة المراجعة المرتبة', 'Ordered review policy', 'Politique de révision ordonnée'), [
          FilledButton.icon(key: const ValueKey('expense-review-policy-edit'), onPressed: _busy ? null : _reviewPolicy, icon: const Icon(Icons.people_alt_outlined), label: Text(_expenseWorkflowText(context, _policy == null ? 'إعداد مراجعين صراحةً' : 'تعديل ترتيب المراجعين', _policy == null ? 'Set reviewers explicitly' : 'Edit reviewer order', _policy == null ? 'Définir explicitement les réviseurs' : 'Modifier l’ordre des réviseurs'))),
          if (_policy != null) ListTile(title: Text(_expenseWorkflowText(context, 'ترتيب المراجعين', 'Reviewer order', 'Ordre des réviseurs')), subtitle: Text((( _policy!['reviewer_user_ids'] as List?) ?? const []).join(' → ')), trailing: IconButton(key: const ValueKey('expense-review-policy-toggle'), onPressed: _busy ? null : () => _save(action: 'policy', id: _policy!['id'] as String?, version: _policy!['version'] as int?, fields: {'branch_id': _branchId, 'reviewer_user_ids': _policy!['reviewer_user_ids'], 'active': _policy!['active'] != true}), icon: Icon(_policy!['active'] == true ? Icons.archive_outlined : Icons.restore))),
          Text(_expenseWorkflowText(context, 'لا تُنشأ فئة أو عملة أو سلسلة مراجعين تلقائياً. يجب أن يطابق النطاق المحدد الموظف، ولا يجوز لمقدم المطالبة مراجعتها.', 'No category, currency, or reviewer chain is seeded. Scope must exactly match the employee, and submitters cannot review their own claim.', 'Aucune catégorie, devise ou chaîne de révision n’est prédéfinie. La portée doit correspondre à l’employé et le demandeur ne peut pas examiner sa propre demande.')),
        ]),
        _section(context, 'expense-claim-limits-section', _expenseWorkflowText(context, 'حدود كل مطالبة', 'Per-claim limits', 'Plafonds par demande'), [
          Text(_expenseWorkflowText(context, 'تُهيّأ الحدود للفئة والعملة والنطاق المحدد؛ يمكن اختيار دور وظيفي أو قاعدة عامة صراحةً.', 'Configure limits for this exact scope, category, and currency; choose a job title or general rule explicitly.', 'Configurez les plafonds pour cette portée, catégorie et devise exactes ; choisissez explicitement un poste ou une règle générale.'),
          const SizedBox(height: 8),
          FilledButton.icon(
            key: const ValueKey('expense-claim-limits-open'),
            onPressed: _busy ? null : () => Navigator.of(context).push<void>(
              MaterialPageRoute<void>(
                builder: (_) => ExpenseClaimLimitsPage(
                  company: widget.company,
                  branchId: _branchId,
                ),
              ),
            ),
            icon: const Icon(Icons.tune),
            label: Text(_expenseWorkflowText(context, 'تهيئة حدود المطالبات', 'Configure claim limits', 'Configurer les plafonds')),
          ),
        ]),
      ],
    ]),
  );

  Widget _section(BuildContext context, String key, String title, List<Widget> children) => Card(key: ValueKey(key), child: Padding(padding: const EdgeInsets.all(12), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [Text(title, style: Theme.of(context).textTheme.titleMedium), ...children])));

  String _categoryName(BuildContext context, Map<String, dynamic> row) {
    final language = Localizations.localeOf(context).languageCode;
    final key = switch (language) {
      'ar' => 'label_ar',
      'fr' => 'label_fr',
      _ => 'label_en',
    };
    return '${row[key] ?? row['label_en'] ?? ''}';
  }
}

class ExpenseClaimReviewQueuePage extends ConsumerStatefulWidget {
  const ExpenseClaimReviewQueuePage({required this.company, super.key});
  final Company company;

  @override
  ConsumerState<ExpenseClaimReviewQueuePage> createState() => _ExpenseClaimReviewQueuePageState();
}

class _ExpenseClaimReviewQueuePageState extends ConsumerState<ExpenseClaimReviewQueuePage> {
  final _branch = TextEditingController();
  bool _companyScope = true;
  bool _loading = false;
  bool _canReview = false;
  String? _error;
  List<Map<String, dynamic>> _claims = [];
  final Set<String> _busy = {};
  final Map<String, String> _pending = {};
  int _loadGeneration = 0;

  String? get _branchId => _companyScope ? null : _branch.text.trim();

  void _clearQueue() {
    _loadGeneration++;
    _claims = [];
    _canReview = false;
    _error = null;
    _loading = false;
  }

  @override
  void dispose() { _branch.dispose(); super.dispose(); }

  Future<String> _token() async {
    final value = ref.read(sessionProvider);
    if (value == null) throw const HostError(ApiFailure.unauthorized);
    return value;
  }

  Future<void> _load() async {
    if (!_companyScope && !_isExpenseUuid(_branchId ?? '')) {
      setState(() { _clearQueue(); _error = _expenseWorkflowText(context, 'أدخل UUID صالحاً لطلب قائمة الفرع المحددة.', 'Enter a valid UUID to load that exact branch queue.', 'Saisissez un UUID valide pour charger la file exacte de la succursale.'); });
      return;
    }
    final generation = ++_loadGeneration;
    setState(() { _loading = true; _error = null; _claims = []; _canReview = false; });
    try {
      final response = await ref.read(hostProvider).expenseClaimReviewQueue(await _token(), widget.company.id, branchId: _branchId);
      final rows = response['claims'];
      final caps = response['capabilities'];
      if (rows is! List || caps is! Map) throw const FormatException('Invalid expense review queue');
      if (mounted && generation == _loadGeneration) setState(() {
        _canReview = caps['can_review'] == true;
        _claims = _canReview
            ? [for (final row in rows) if (row is Map) Map<String, dynamic>.from(row)]
            : [];
      });
    } catch (error) {
      if (mounted && generation == _loadGeneration) setState(() { _error = error is HostError && error.reason == ApiFailure.forbidden ? _expenseWorkflowText(context, 'لا تملك صلاحية مراجعة المطالبات في هذا النطاق.', 'You cannot review claims in this scope.', 'Vous ne pouvez pas examiner les demandes dans cette portée.') : _expenseWorkflowText(context, 'تعذّر تحميل قائمة المراجعة.', 'Could not load the review queue.', 'Impossible de charger la file de révision.'); _claims = []; _canReview = false; });
    } finally { if (mounted && generation == _loadGeneration) setState(() => _loading = false); }
  }

  Future<void> _decide(Map<String, dynamic> row, String decision) async {
    final id = row['claim_id'];
    final employee = row['employee_id'];
    final version = row['version'];
    if (id is! String || employee is! String || version is! int) return;
    String? reason;
    if (decision == 'reject') {
      final controller = TextEditingController();
      String? reasonError;
      reason = await showDialog<String>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (dialogContext, setDialogState) => AlertDialog(
            title: Text(_expenseWorkflowText(dialogContext, 'سبب الرفض', 'Reason for rejection', 'Motif du rejet')),
            content: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(
                key: const ValueKey('expense-review-rejection-reason'),
                controller: controller,
                minLines: 2,
                maxLines: 5,
                onChanged: (_) => setDialogState(() => reasonError = null),
              ),
              if (reasonError != null) ...[
                const SizedBox(height: 8),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Text(reasonError!, style: TextStyle(color: Theme.of(dialogContext).colorScheme.error)),
                ),
              ],
            ]),
            actions: [
              TextButton(onPressed: () => Navigator.pop(dialogContext), child: Text(_expenseWorkflowText(dialogContext, 'إلغاء', 'Cancel', 'Annuler'))),
              FilledButton(
                key: const ValueKey('expense-review-confirm-reject'),
                onPressed: () {
                  final value = controller.text.trim();
                  if (value.isEmpty) {
                    setDialogState(() => reasonError = _expenseWorkflowText(dialogContext, 'سبب الرفض مطلوب.', 'A rejection reason is required.', 'Le motif du rejet est obligatoire.'));
                    return;
                  }
                  if (value.runes.length > 2000) {
                    setDialogState(() => reasonError = _expenseWorkflowText(
                      dialogContext,
                      'يجب ألا يتجاوز سبب الرفض 2000 رمز Unicode.',
                      'The rejection reason must be at most 2000 Unicode code points.',
                      'Le motif de rejet ne peut pas dépasser 2 000 points de code Unicode.',
                    ));
                    return;
                  }
                  Navigator.pop(dialogContext, value);
                },
                child: Text(_expenseWorkflowText(dialogContext, 'رفض', 'Reject', 'Rejeter')),
              ),
            ],
          ),
        ),
      );
      controller.dispose();
      if (reason == null || reason.trim().isEmpty) return;
    }
    final signature = jsonEncode({'claim': id, 'employee': employee, 'version': version, 'decision': decision, 'reason': reason});
    setState(() { _busy.add(id); _error = null; });
    try {
      final response = await ref.read(hostProvider).reviewExpenseClaim(await _token(), widget.company.id, employee, id, version, _pending.putIfAbsent(signature, newOperationId), decision: decision, reason: reason);
      _pending.remove(signature);
      final claim = response['claim'];
      if (claim is! Map) throw const FormatException('Invalid review receipt');
      if (mounted) await _load();
    } catch (error) {
      if (mounted && error is HostError && error.reason == ApiFailure.conflict) {
        _pending.remove(signature);
        await _load();
        if (mounted) {
          setState(() => _error = _expenseWorkflowText(
            context,
            'تغيرت المطالبة بعد تحميل القائمة. حُدثت القائمة؛ راجع الخطوة قبل القرار.',
            'The claim changed after you loaded the queue. The queue was refreshed; review the current step before deciding.',
            'La demande a changé depuis le chargement de la file. Elle a été actualisée ; vérifiez l’étape avant de décider.',
          ));
        }
        return;
      }
      if (mounted) setState(() => _error = error is HostError && error.reason == ApiFailure.forbidden ? _expenseWorkflowText(context, 'لا تملك صلاحية تنفيذ هذا القرار.', 'You cannot make this decision.', 'Vous ne pouvez pas prendre cette décision.') : _expenseWorkflowText(context, 'تعذّر تسجيل القرار. أعد المحاولة بالقيم نفسها.', 'Could not record the decision. Retry with the same values.', 'Impossible d’enregistrer la décision. Réessayez avec les mêmes valeurs.'));
    } finally { if (mounted) setState(() => _busy.remove(id)); }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(_expenseWorkflowText(context, 'قائمة مراجعة المصاريف', 'Expense review queue', 'File de révision des frais')), actions: [IconButton(tooltip: _expenseWorkflowText(context, 'تحديث', 'Refresh', 'Actualiser'), onPressed: _loading ? null : _load, icon: const Icon(Icons.refresh))]),
    body: ListView(padding: const EdgeInsets.all(16), children: [
      SwitchListTile(key: const ValueKey('expense-queue-company-scope'), title: Text(_expenseWorkflowText(context, 'نطاق الشركة', 'Company scope', 'Portée de l’entreprise')), subtitle: Text(_expenseWorkflowText(context, 'نطاق الشركة لا يجمع مطالبات الفروع.', 'Company scope does not aggregate branch claims.', 'La portée de l’entreprise ne regroupe pas les demandes des succursales.')), value: _companyScope, onChanged: (value) => setState(() { _companyScope = value; _clearQueue(); })),
      if (!_companyScope) TextField(key: const ValueKey('expense-queue-branch-id'), controller: _branch, onChanged: (_) => setState(_clearQueue), decoration: InputDecoration(labelText: _expenseWorkflowText(context, 'معرّف الفرع', 'Branch UUID', 'UUID de succursale'))),
      FilledButton(key: const ValueKey('expense-review-queue-load'), onPressed: _loading ? null : _load, child: Text(_expenseWorkflowText(context, 'تحميل القائمة المحددة', 'Load exact queue', 'Charger la file exacte'))),
      if (_loading) const LinearProgressIndicator(),
      if (_error != null) MaterialBanner(content: Text(_error!), actions: [TextButton(onPressed: _load, child: Text(_expenseWorkflowText(context, 'إعادة المحاولة', 'Retry', 'Réessayer')))]),
      if (!_loading && _error == null && _claims.isEmpty) Padding(padding: const EdgeInsets.all(16), child: Text(_expenseWorkflowText(context, 'لا توجد خطوات معلقة مخصصة لك في هذا النطاق.', 'No pending steps are assigned to you in this scope.', 'Aucune étape en attente ne vous est attribuée dans cette portée.'))),
      for (final row in _claims) _queueCard(context, row),
    ]),
  );

  Widget _queueCard(BuildContext context, Map<String, dynamic> row) {
    final id = row['claim_id'];
    final canAct = _canReview && id is String && !_busy.contains(id);
    return Card(key: ValueKey('expense-review-row-$id'), child: Padding(padding: const EdgeInsets.all(12), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text('${row['incurred_on'] ?? ''} · ${row['amount'] ?? ''} ${row['currency'] ?? ''}', textDirection: TextDirection.ltr),
      Text('${_expenseWorkflowText(context, 'الخطوة الحالية', 'Current step', 'Étape actuelle')} ${row['current_step'] ?? ''}/${row['step_count'] ?? ''} · ${_expenseWorkflowText(context, 'الدورة', 'Cycle', 'Cycle')} ${row['cycle'] ?? ''}'),
      if (row['purpose'] is String) Text(row['purpose'] as String),
      Row(children: [Expanded(child: OutlinedButton(key: ValueKey('expense-review-reject-$id'), onPressed: canAct ? () => _decide(row, 'reject') : null, child: Text(_expenseWorkflowText(context, 'رفض', 'Reject', 'Rejeter')))), const SizedBox(width: 8), Expanded(child: FilledButton(key: ValueKey('expense-review-approve-$id'), onPressed: canAct ? () => _decide(row, 'approve') : null, child: Text(_expenseWorkflowText(context, 'موافقة', 'Approve', 'Approuver'))))]),
    ])));
  }
}
