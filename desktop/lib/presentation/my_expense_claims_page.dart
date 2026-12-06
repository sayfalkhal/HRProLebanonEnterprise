import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/providers.dart';
import '../data/host_client.dart';

String _myClaimText(BuildContext context, String ar, String en, String fr) =>
    switch (Localizations.localeOf(context).languageCode) {
      'ar' => ar,
      'fr' => fr,
      _ => en,
    };

String _myClaimStatus(BuildContext context, Object? value) => switch (value) {
  'draft' => _myClaimText(context, 'مسودة', 'Draft', 'Brouillon'),
  'withdrawn' => _myClaimText(context, 'مسحوبة', 'Withdrawn', 'Retirée'),
  'submitted' => _myClaimText(context, 'مرسلة', 'Submitted', 'Soumise'),
  'pending' => _myClaimText(context, 'قيد المراجعة', 'Pending', 'En attente'),
  'approved' => _myClaimText(context, 'موافق عليها', 'Approved', 'Approuvée'),
  'rejected' => _myClaimText(context, 'مرفوضة', 'Rejected', 'Rejetée'),
  _ => _myClaimText(context, 'حالة غير معروفة', 'Unknown status', 'État inconnu'),
};

String _myClaimDate(Object? value) {
  if (value is! String) return '—';
  if (value.length < 10) return '—';
  final dateText = value.substring(0, 10);
  if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(dateText)) return '—';
  final date = DateTime.tryParse('${dateText}T00:00:00Z');
  if (date == null || date.toIso8601String().substring(0, 10) != dateText) return '—';
  return '${date.year.toString().padLeft(4, '0')}-'
      '${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';
}

String _myClaimEvent(BuildContext context, Object? value) => switch (value) {
  'draft_created' => _myClaimText(context, 'إنشاء المسودة', 'Draft created', 'Brouillon créé'),
  'draft_revised' => _myClaimText(context, 'تعديل المسودة', 'Draft revised', 'Brouillon modifié'),
  'withdrawn' || 'draft_withdrawn' => _myClaimText(context, 'سحب الطلب', 'Claim withdrawn', 'Demande retirée'),
  'submitted' => _myClaimText(context, 'إرسال الطلب', 'Claim submitted', 'Demande soumise'),
  'approved' => _myClaimText(context, 'الموافقة على الطلب', 'Claim approved', 'Demande approuvée'),
  'rejected' => _myClaimText(context, 'رفض الطلب', 'Claim rejected', 'Demande rejetée'),
  'resubmitted' => _myClaimText(context, 'إعادة إرسال الطلب', 'Claim resubmitted', 'Demande renvoyée'),
  'corrected' => _myClaimText(context, 'تصحيح الطلب', 'Claim corrected', 'Demande corrigée'),
  _ => _myClaimText(context, 'تحديث الطلب', 'Claim updated', 'Demande mise à jour'),
};

String _myClaimReviewDecision(BuildContext context, Object? value) => switch (value) {
  'approve' => _myClaimText(context, 'تمت الموافقة', 'Approved', 'Approuvée'),
  'reject' => _myClaimText(context, 'تم الرفض', 'Rejected', 'Rejetée'),
  null => _myClaimText(context, 'بانتظار القرار', 'Awaiting decision', 'En attente de décision'),
  _ => _myClaimText(context, 'قرار آخر', 'Other decision', 'Autre décision'),
};

String _myClaimCostCenter(BuildContext context, Object? value) =>
    value is String && value.isNotEmpty
        ? _myClaimText(
            context,
            'مركز تكلفة مسجل',
            'Cost center recorded',
            'Centre de coûts enregistré',
          )
        : '—';

class MyExpenseClaimsPage extends ConsumerStatefulWidget {
  const MyExpenseClaimsPage({super.key, required this.company});

  final Company company;

  @override
  ConsumerState<MyExpenseClaimsPage> createState() => _MyExpenseClaimsPageState();
}

class _MyExpenseClaimsPageState extends ConsumerState<MyExpenseClaimsPage> {
  MyExpenseClaimsResult? _list;
  MyExpenseClaimChoices? _choices;
  Map<String, dynamic>? _detail;
  String? _selectedId;
  Object? _error;
  bool _loading = true;
  bool _detailLoading = false;
  bool _saving = false;
  int _generation = 0;
  int _detailGeneration = 0;
  final Map<String, String> _operations = {};

  Future<String> _token() async {
    final token = ref.read(sessionProvider);
    if (token == null) throw const HostError(ApiFailure.unauthorized);
    return token;
  }

  Future<void> _load({bool retry = false}) async {
    final generation = ++_generation;
    if (mounted) {
      setState(() {
        _loading = true;
        if (retry) _error = null;
      });
    }
    try {
      final result = await ref.read(hostProvider).myExpenseClaims(
        await _token(), widget.company.id,
      );
      if (!mounted || generation != _generation) return;
      setState(() {
        _list = result;
        _error = null;
      });
      final selectedId = _selectedId;
      if (selectedId != null && result.claims.any((row) => row['id'] == selectedId)) {
        await _loadDetail(selectedId);
      } else if (selectedId != null && mounted) {
        // Invalidate any detail or choices request for the claim just removed.
        ++_detailGeneration;
        setState(() {
          _selectedId = null;
          _detail = null;
          _choices = null;
          _detailLoading = false;
        });
      }
    } catch (error) {
      if (mounted && generation == _generation) setState(() => _error = error);
    } finally {
      if (mounted && generation == _generation) setState(() => _loading = false);
    }
  }

  Future<void> _loadDetail(String id) async {
    final generation = ++_detailGeneration;
    setState(() {
      _selectedId = id;
      _detailLoading = true;
      _detail = null;
      _choices = null;
      _error = null;
    });
    try {
      final result = await ref.read(hostProvider).myExpenseClaimDetail(
        await _token(), widget.company.id, id,
      );
      if (!mounted || generation != _detailGeneration) return;
      setState(() { _detail = result; _detailLoading = false; });
      MyExpenseClaimChoices? choices;
      try {
        choices = await ref.read(hostProvider).myExpenseClaimChoices(
          await _token(), widget.company.id,
        );
      } catch (_) {
        // Claim detail remains available when the branch has no active choices.
      }
      if (mounted && generation == _detailGeneration) {
        setState(() => _choices = choices);
      }
    } catch (error) {
      if (mounted && generation == _detailGeneration) setState(() => _error = error);
    } finally {
      if (mounted && generation == _detailGeneration) setState(() => _detailLoading = false);
    }
  }

  String _operation(String signature) => _operations.putIfAbsent(signature, newOperationId);

  String _errorLabel(Object error) {
    if (error is HostError && error.reason == ApiFailure.unauthorized) {
      return _myClaimText(context, 'انتهت الجلسة. سجّل الدخول مجدداً.', 'Your session ended. Sign in again.', 'Votre session a expiré. Reconnectez-vous.');
    }
    if (error is HostError && error.reason == ApiFailure.forbidden) {
      return _myClaimText(context, 'لا يوجد ربط موظف نشط أو لا تتوفر صلاحية الوصول إلى مطالباتك.', 'No active employee identity is linked, or your claims are unavailable.', 'Aucun lien employé actif n’est associé à ce compte ou vos demandes sont indisponibles.');
    }
    if (error is HostError && error.reason == ApiFailure.conflict) {
      return _myClaimText(context, 'تغيرت المطالبة. حدّث البيانات قبل المحاولة مجدداً.', 'The claim changed. Refresh before trying again.', 'La demande a changé. Actualisez avant de réessayer.');
    }
    return _myClaimText(context, 'تعذر تحميل المطالبة أو حفظها.', 'Could not load or save the claim.', 'Impossible de charger ou d’enregistrer la demande.');
  }

  Future<void> _mutate(String signature, Future<void> Function(String operation) action) async {
    if (_saving) return;
    final operation = _operation(signature);
    setState(() { _saving = true; _error = null; });
    try {
      await action(operation);
      _operations.remove(signature);
      await _load(retry: true);
    } catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _transition(String action) async {
    final claim = _detail?['claim'];
    if (claim is! Map || _selectedId == null) return;
    final id = _selectedId!;
    final version = claim['version'];
    if (version is! int) return;
    final signature = jsonEncode({'action': action, 'claim': id, 'version': version});
    await _mutate(signature, (operation) async {
      final host = ref.read(hostProvider);
      final token = await _token();
      if (action == 'withdraw') {
        await host.withdrawMyExpenseClaim(token, widget.company.id, id, version, operation);
      } else {
        await host.submitMyExpenseClaim(
          token, widget.company.id, id, version, operation,
          resubmit: action == 'resubmit',
        );
      }
    });
  }

  Future<void> _edit({required bool correction}) async {
    final claim = _detail?['claim'];
    final revisions = _detail?['revisions'];
    final capabilities = _detail?['capabilities'];
    if (claim is! Map || revisions is! List || revisions.isEmpty ||
        capabilities is! Map || _selectedId == null) return;
    final claimId = _selectedId!;
    final claimVersion = claim['version'];
    if (claimVersion is! int) return;
    final current = Map<String, dynamic>.from(revisions.last as Map);
    MyExpenseClaimChoices choices;
    try {
      choices = await ref.read(hostProvider).myExpenseClaimChoices(
        await _token(), widget.company.id,
      );
      if (!choices.canReadChoices) throw const HostError(ApiFailure.forbidden);
    } catch (error) {
      if (mounted) setState(() => _error = error);
      return;
    }
    if (!mounted || !_stillSelected(claimId, claimVersion)) return;
    final fields = await showDialog<Map<String, Object?>>(
      context: context,
      builder: (_) => _MyExpenseClaimEditor(
        initial: current,
        choices: choices,
        correction: correction,
      ),
    );
    if (fields == null || !mounted || !_stillSelected(claimId, claimVersion)) return;
    final id = claimId;
    final version = claimVersion;
    final action = correction ? 'corrections' : 'revisions';
    final signature = jsonEncode({'action': action, 'claim': id, 'version': version, 'fields': fields});
    await _mutate(signature, (operation) async {
      final host = ref.read(hostProvider);
      final token = await _token();
      if (correction) {
        await host.correctMyExpenseClaim(token, widget.company.id, id, version, operation, fields);
      } else {
        await host.reviseMyExpenseClaim(token, widget.company.id, id, version, operation, fields);
      }
    });
  }

  bool _stillSelected(String claimId, int version) {
    final currentClaim = _detail?['claim'];
    return _selectedId == claimId && currentClaim is Map &&
        currentClaim['id'] == claimId && currentClaim['version'] == version;
  }

  Future<void> _createDraft() async {
    final list = _list;
    if (_saving || list == null ||
        list.capabilities['can_create_draft'] != true) return;
    final employeeVersion = list.employeeVersion;
    if (employeeVersion == null) {
      setState(() => _error = const FormatException('Employee version unavailable'));
      return;
    }
    MyExpenseClaimChoices choices;
    try {
      choices = await ref.read(hostProvider).myExpenseClaimChoices(
        await _token(), widget.company.id,
      );
      if (!choices.canReadChoices) throw const HostError(ApiFailure.forbidden);
    } catch (error) {
      if (mounted) setState(() => _error = error);
      return;
    }
    if (!mounted || _list?.employeeVersion != employeeVersion) {
      if (mounted) setState(() => _error = const HostError(ApiFailure.conflict));
      return;
    }
    final fields = await showDialog<Map<String, Object?>>(
      context: context,
      builder: (_) => _MyExpenseClaimEditor(
        initial: const {},
        choices: choices,
        correction: false,
      ),
    );
    if (fields == null || !mounted) return;
    if (_list?.employeeVersion != employeeVersion) {
      setState(() => _error = const HostError(ApiFailure.conflict));
      return;
    }
    final signature = jsonEncode({
      'action': 'create',
      'employee_version': employeeVersion,
      'fields': fields,
    });
    String? createdId;
    await _mutate(signature, (operation) async {
      final receipt = await ref.read(hostProvider).createMyExpenseClaimDraft(
        await _token(), widget.company.id, employeeVersion, operation, fields,
      );
      createdId = receipt['id'] as String?;
    });
    if (createdId != null && mounted) await _loadDetail(createdId!);
  }

  @override
  void initState() { super.initState(); _load(); }

  @override
  Widget build(BuildContext context) {
    final list = _list;
    final detail = _detail;
    final claim = detail?['claim'];
    final capabilities = detail?['capabilities'];
    final status = claim is Map ? claim['status'] : null;
    final can = capabilities is Map
        ? Map<String, dynamic>.from(capabilities)
        : const <String, dynamic>{};
    return Scaffold(
      appBar: AppBar(
        title: Text(_myClaimText(context, 'مطالباتي', 'My expense claims', 'Mes notes de frais')),
        actions: [
          if (_list?.capabilities['can_create_draft'] == true &&
              _list?.employeeVersion != null)
            IconButton(
              key: const ValueKey('my-expense-claim-create'),
              tooltip: _myClaimText(context, 'مطالبة جديدة', 'New claim', 'Nouvelle demande'),
              onPressed: _saving ? null : _createDraft,
              icon: const Icon(Icons.add),
            ),
          IconButton(
            tooltip: _myClaimText(context, 'تحديث', 'Refresh', 'Actualiser'),
            onPressed: _loading || _saving ? null : () => _load(retry: true),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: list == null
          ? _loading
              ? const Center(child: CircularProgressIndicator())
              : _initialErrorPanel()
          : Row(
              children: [
                SizedBox(
                  width: 360,
                  child: _claimList(list),
                ),
                const VerticalDivider(width: 1),
                Expanded(
                  child: _selectedId == null
                      ? Center(child: Text(_myClaimText(context, 'اختر مطالبة لعرض التفاصيل.', 'Select a claim to view its details.', 'Sélectionnez une demande pour afficher ses détails.')))
                      : _detailLoading
                          ? const Center(child: CircularProgressIndicator())
                          : detail == null
                              ? _errorPanel()
                              : _detailPane(detail, claim, can, status),
                ),
              ],
            ),
    );
  }

  Widget _claimList(MyExpenseClaimsResult? result) {
    final rows = result?.claims ?? const <Map<String, dynamic>>[];
    return Column(
      children: [
        if (_error != null && _selectedId == null) _errorBanner(),
        Expanded(
          child: rows.isEmpty
              ? Center(child: Text(_myClaimText(context, 'لا توجد مطالبات مصاريف.', 'No expense claims yet.', 'Aucune note de frais.')))
              : ListView.builder(
                  itemCount: rows.length,
                  itemBuilder: (context, index) {
                    final row = rows[index];
                    final id = row['id'];
                    if (id is! String) return const SizedBox.shrink();
                    final selected = id == _selectedId;
                    final revision = row['current_revision'];
                    final updatedAt = row['updated_at'];
                    final updatedSummary = updatedAt is String &&
                            updatedAt != row['created_at']
                        ? ' · ${_myClaimText(context, 'آخر تحديث', 'Updated', 'Mise à jour')} ${_myClaimDate(updatedAt)}'
                        : '';
                    return ListTile(
                      selected: selected,
                      leading: const Icon(Icons.receipt_long_outlined),
                      title: Text(_myClaimStatus(context, row['status'])),
                      subtitle: Text(
                        '${_myClaimText(context, 'الإصدار ${revision ?? '—'}', 'Revision ${revision ?? '—'}', 'Révision ${revision ?? '—'}')} · '
                        '${_myClaimText(context, 'تاريخ الإنشاء', 'Created', 'Créée le')} ${_myClaimDate(row['created_at'])}'
                        '$updatedSummary',
                      ),
                      onTap: _saving ? null : () => _loadDetail(id),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _errorBanner() => MaterialBanner(
    content: Text(_errorLabel(_error!)),
    actions: [TextButton(onPressed: () => _load(retry: true), child: Text(_myClaimText(context, 'إعادة المحاولة', 'Retry', 'Réessayer')))],
  );

  Widget _initialErrorPanel() => Center(
    child: Column(mainAxisSize: MainAxisSize.min, children: [
      Text(_errorLabel(_error ?? StateError(''))),
      const SizedBox(height: 8),
      FilledButton(
        key: const ValueKey('my-expense-claims-retry'),
        onPressed: () => _load(retry: true),
        child: Text(_myClaimText(context, 'إعادة المحاولة', 'Retry', 'Réessayer')),
      ),
    ]),
  );

  Widget _errorPanel() => Center(
    child: Column(mainAxisSize: MainAxisSize.min, children: [
      Text(_errorLabel(_error ?? StateError(''))),
      const SizedBox(height: 8),
      FilledButton(onPressed: () { final id = _selectedId; if (id != null) _loadDetail(id); }, child: Text(_myClaimText(context, 'إعادة المحاولة', 'Retry', 'Réessayer'))),
    ]),
  );

  Widget _detailPane(Map<String, dynamic> detail, Object? rawClaim, Map<String, dynamic> can, Object? status) {
    final claim = rawClaim is Map ? rawClaim : const <String, dynamic>{};
    final revisions = detail['revisions'] is List ? detail['revisions'] as List : const [];
    final current = revisions.isEmpty ? const <String, dynamic>{} : Map<String, dynamic>.from(revisions.last as Map);
    final history = detail['history'] is List ? detail['history'] as List : const [];
    final reviewCycles = detail['review_cycles'] is List
        ? detail['review_cycles'] as List
        : const [];
    final locale = Localizations.localeOf(context).languageCode;
    ExpenseClaimCategoryChoice? category;
    for (final choice in _choices?.categories ?? const <ExpenseClaimCategoryChoice>[]) {
      if (choice.id == current['category_id']) { category = choice; break; }
    }
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Text(_myClaimStatus(context, status), style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 16),
        Wrap(spacing: 24, runSpacing: 12, children: [
          _value(_myClaimText(context, 'التاريخ', 'Date', 'Date'), '${current['incurred_on'] ?? '—'}'),
          _value(_myClaimText(context, 'المبلغ', 'Amount', 'Montant'), '${current['amount'] ?? '—'} ${current['currency'] ?? ''}'),
          _value(
            _myClaimText(context, 'الفئة', 'Category', 'Catégorie'),
            category?.label(locale) ??
                (current['category_id'] is String &&
                        (current['category_id'] as String).isNotEmpty
                    ? _myClaimText(
                        context,
                        'غير متاح',
                        'Unavailable',
                        'Indisponible',
                      )
                    : '—'),
          ),
          _value(_myClaimText(context, 'الغرض', 'Purpose', 'Motif'), '${current['purpose'] ?? '—'}'),
          _value(_myClaimText(context, 'مرجع المشروع', 'Project reference', 'Référence projet'), '${current['project_reference'] ?? '—'}'),
          _value(
            _myClaimText(context, 'مركز التكلفة', 'Cost center', 'Centre de coûts'),
            _myClaimCostCenter(context, current['cost_center_id']),
          ),
          _value(
            _myClaimText(
              context,
              'تاريخ تسجيل الإصدار',
              'Revision recorded',
              'Version créée',
            ),
            '${current['created_at'] ?? '—'}',
          ),
        ]),
        if (revisions.length > 1) ...[
          const SizedBox(height: 20),
          Text(
            _myClaimText(
              context,
              'سجل الإصدارات السابقة',
              'Previous revisions',
              'Versions précédentes',
            ),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          for (final rawRevision in revisions.take(revisions.length - 1).toList().reversed)
            if (rawRevision is Map)
              ExpansionTile(
                key: ValueKey('my-expense-claim-revision-${rawRevision['revision']}'),
                title: Text(
                  '${_myClaimText(context, 'الإصدار', 'Revision', 'Version')} ${rawRevision['revision'] ?? ''}',
                ),
                subtitle: Text('${rawRevision['created_at'] ?? ''}'),
                childrenPadding: const EdgeInsetsDirectional.only(start: 16, end: 16, bottom: 12),
                children: [
                  Wrap(spacing: 24, runSpacing: 12, children: [
                    _value(
                      _myClaimText(context, 'التاريخ', 'Date', 'Date'),
                      '${rawRevision['incurred_on'] ?? '—'}',
                    ),
                    _value(
                      _myClaimText(context, 'المبلغ', 'Amount', 'Montant'),
                      '${rawRevision['amount'] ?? '—'} ${rawRevision['currency'] ?? ''}',
                    ),
                    _value(
                      _myClaimText(context, 'الفئة', 'Category', 'Catégorie'),
                      () {
                        ExpenseClaimCategoryChoice? revisionCategory;
                        for (final choice in _choices?.categories ??
                            const <ExpenseClaimCategoryChoice>[]) {
                          if (choice.id == rawRevision['category_id']) {
                            revisionCategory = choice;
                            break;
                          }
                        }
                        return revisionCategory?.label(locale) ??
                            (rawRevision['category_id'] is String &&
                                    (rawRevision['category_id'] as String)
                                        .isNotEmpty
                                ? _myClaimText(
                                    context,
                                    'غير متاح',
                                    'Unavailable',
                                    'Indisponible',
                                  )
                                : '—');
                      }(),
                    ),
                    _value(
                      _myClaimText(context, 'الغرض', 'Purpose', 'Motif'),
                      '${rawRevision['purpose'] ?? '—'}',
                    ),
                    _value(
                      _myClaimText(
                        context,
                        'مركز التكلفة',
                        'Cost center',
                        'Centre de coûts',
                      ),
                      _myClaimCostCenter(context, rawRevision['cost_center_id']),
                    ),
                    if (rawRevision['project_reference'] is String &&
                        (rawRevision['project_reference'] as String).isNotEmpty)
                      _value(
                        _myClaimText(
                          context,
                          'مرجع المشروع',
                          'Project reference',
                          'Référence projet',
                        ),
                        rawRevision['project_reference'] as String,
                      ),
                  ]),
                ],
              ),
        ],
        if (_error != null) ...[const SizedBox(height: 12), _errorBanner()],
        if (_saving) const Padding(padding: EdgeInsets.symmetric(vertical: 12), child: LinearProgressIndicator()),
        const SizedBox(height: 16),
        Wrap(spacing: 8, runSpacing: 8, children: [
          if (can['can_submit'] == true && status == 'draft') _action('edit', _myClaimText(context, 'تعديل المسودة', 'Edit draft', 'Modifier le brouillon'), () => _edit(correction: false)),
          if (can['can_submit'] == true && status == 'draft') _action('submit', _myClaimText(context, 'إرسال', 'Submit', 'Soumettre'), () => _transition('submit')),
          if (can['can_submit'] == true && status == 'draft') _action('withdraw', _myClaimText(context, 'سحب', 'Withdraw', 'Retirer'), () => _transition('withdraw')),
          if (can['can_resubmit'] == true && status == 'rejected') _action('resubmit', _myClaimText(context, 'إعادة الإرسال', 'Resubmit', 'Renvoyer'), () => _transition('resubmit')),
          if (can['can_correct'] == true && (status == 'approved' || status == 'rejected')) _action('correct', _myClaimText(context, 'إضافة تصحيح', 'Add correction', 'Ajouter une correction'), () => _edit(correction: true)),
        ]),
        const SizedBox(height: 24),
        if (reviewCycles.isNotEmpty) ...[
          Text(
            _myClaimText(context, 'دورات المراجعة', 'Review cycles', 'Cycles de révision'),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          for (final rawCycle in reviewCycles)
            if (rawCycle is Map)
              ExpansionTile(
                key: ValueKey('my-expense-claim-review-cycle-${rawCycle['cycle']}'),
                title: Text(
                  '${_myClaimText(context, 'الدورة', 'Review cycle', 'Cycle de révision')} ${rawCycle['cycle'] ?? ''} · ${_myClaimText(context, 'الإصدار', 'Revision', 'Version')} ${rawCycle['revision'] ?? ''}',
                ),
                subtitle: Text(_myClaimStatus(context, rawCycle['status'])),
                children: [
                  for (final rawStep in (rawCycle['steps'] is List ? rawCycle['steps'] as List : const []))
                    if (rawStep is Map)
                      ListTile(
                        contentPadding: const EdgeInsetsDirectional.only(start: 24, end: 16),
                        leading: const Icon(Icons.rule_outlined),
                        title: Text(
                          '${_myClaimText(context, 'الخطوة', 'Step', 'Étape')} ${rawStep['step_number'] ?? ''} · ${_myClaimReviewDecision(context, rawStep['decision'])}',
                        ),
                        subtitle: Text([
                          if (rawStep['reason'] is String && (rawStep['reason'] as String).isNotEmpty)
                            '${_myClaimText(context, 'السبب:', 'Reason:', 'Motif :')} ${rawStep['reason']}',
                          if (rawStep['decided_at'] is String && (rawStep['decided_at'] as String).isNotEmpty)
                            '${_myClaimText(context, 'وقت القرار:', 'Decision time:', 'Date de décision :')} ${rawStep['decided_at']}',
                        ].join(' · ')),
                      ),
                ],
              ),
          const SizedBox(height: 16),
        ],
        Text(_myClaimText(context, 'السجل', 'History', 'Historique'), style: Theme.of(context).textTheme.titleMedium),
        for (final value in history)
          if (value is Map)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.history),
              title: Text(_myClaimEvent(context, value['event'])),
              subtitle: Text(
                '${_myClaimText(context, 'نسخة السجل', 'Record version', 'Version du dossier')} ${value['version'] ?? '—'} · ${value['created_at'] ?? ''}',
              ),
            ),
      ],
    );
  }

  Widget _value(String label, String value) => SizedBox(width: 220, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(label, style: Theme.of(context).textTheme.labelMedium), const SizedBox(height: 4), SelectableText(value)]));

  Widget _action(String key, String label, VoidCallback onPressed) => FilledButton.tonal(
    key: ValueKey('my-expense-claim-action-$key'),
    onPressed: _saving ? null : onPressed,
    child: Text(label),
  );
}

class _MyExpenseClaimEditor extends StatefulWidget {
  const _MyExpenseClaimEditor({required this.initial, required this.choices, required this.correction});
  final Map<String, dynamic> initial;
  final MyExpenseClaimChoices choices;
  final bool correction;

  @override
  State<_MyExpenseClaimEditor> createState() => _MyExpenseClaimEditorState();
}

class _MyExpenseClaimEditorState extends State<_MyExpenseClaimEditor> {
  late final TextEditingController _date = TextEditingController(text: '${widget.initial['incurred_on'] ?? ''}');
  late final TextEditingController _amount = TextEditingController(text: '${widget.initial['amount'] ?? ''}');
  late final TextEditingController _purpose = TextEditingController(text: '${widget.initial['purpose'] ?? ''}');
  late final TextEditingController _project = TextEditingController(text: '${widget.initial['project_reference'] ?? ''}');
  late final String? _costCenterId = widget.initial['cost_center_id'] as String?;
  late String? _category = widget.initial['category_id'] as String?;
  late String? _currency = widget.initial['currency'] as String?;
  String? _validation;

  @override
  void dispose() { _date.dispose(); _amount.dispose(); _purpose.dispose(); _project.dispose(); super.dispose(); }

  void _save() {
    final date = _date.text.trim();
    final amount = _amount.text.trim();
    final parsedDate = DateTime.tryParse(date);
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(date) ||
        parsedDate == null || parsedDate.toIso8601String().substring(0, 10) != date ||
        _category == null || _currency == null ||
        amount.length > 100 ||
        !RegExp(r'^(?:0|[1-9][0-9]*)(?:\.[0-9]+)?$').hasMatch(amount) ||
        amount.replaceAll('.', '').split('').every((digit) => digit == '0') ||
        _purpose.text.trim().isEmpty || _purpose.text.trim().length > 2000 ||
        _project.text.trim().length > 200) {
      setState(() => _validation = _myClaimText(context, 'أكمل التاريخ والمبلغ والفئة والعملة والغرض بصيغة صحيحة.', 'Enter a valid date, amount, category, currency, and purpose.', 'Saisissez une date, un montant, une catégorie, une devise et un motif valides.'));
      return;
    }
    Navigator.of(context).pop(<String, Object?>{
      'incurred_on': date,
      'amount': amount,
      'currency': _currency,
      'category_id': _category,
      'purpose': _purpose.text.trim(),
      'project_reference': _project.text.trim().isEmpty ? null : _project.text.trim(),
      'cost_center_id': _costCenterId,
    });
  }

  @override
  Widget build(BuildContext context) {
    final locale = Localizations.localeOf(context).languageCode;
    final categoryIds = widget.choices.categories.map((choice) => choice.id).toSet();
    final currencyCodes = widget.choices.currencies.toSet();
    if (_category != null && !categoryIds.contains(_category)) _category = null;
    if (_currency != null && !currencyCodes.contains(_currency)) _currency = null;
    return AlertDialog(
      title: Text(_myClaimText(context, widget.correction ? 'تصحيح المطالبة' : 'تعديل المسودة', widget.correction ? 'Correct claim' : 'Edit draft', widget.correction ? 'Corriger la demande' : 'Modifier le brouillon')),
      content: SizedBox(width: 460, child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(controller: _date, decoration: InputDecoration(labelText: _myClaimText(context, 'تاريخ المصروف (YYYY-MM-DD)', 'Expense date (YYYY-MM-DD)', 'Date de dépense (AAAA-MM-JJ)'))),
        TextField(controller: _amount, maxLength: 100, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(labelText: _myClaimText(context, 'المبلغ', 'Amount', 'Montant'))),
        DropdownButtonFormField<String>(value: _category, decoration: InputDecoration(labelText: _myClaimText(context, 'الفئة', 'Category', 'Catégorie')), items: [for (final choice in widget.choices.categories) DropdownMenuItem(value: choice.id, child: Text(choice.label(locale)))], onChanged: (value) => setState(() => _category = value)),
        DropdownButtonFormField<String>(value: _currency, decoration: InputDecoration(labelText: _myClaimText(context, 'العملة', 'Currency', 'Devise')), items: [for (final currency in widget.choices.currencies) DropdownMenuItem(value: currency, child: Text(currency))], onChanged: (value) => setState(() => _currency = value)),
        TextField(controller: _purpose, maxLength: 2000, maxLines: 3, decoration: InputDecoration(labelText: _myClaimText(context, 'الغرض', 'Purpose', 'Motif'))),
        TextField(controller: _project, maxLength: 200, decoration: InputDecoration(labelText: _myClaimText(context, 'مرجع المشروع (اختياري)', 'Project reference (optional)', 'Référence projet (facultative)'))),
        if (_validation != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(_validation!, style: TextStyle(color: Theme.of(context).colorScheme.error))),
      ]))),
      actions: [TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(_myClaimText(context, 'إلغاء', 'Cancel', 'Annuler'))), FilledButton(onPressed: _save, child: Text(_myClaimText(context, 'حفظ', 'Save', 'Enregistrer')))],
    );
  }
}
