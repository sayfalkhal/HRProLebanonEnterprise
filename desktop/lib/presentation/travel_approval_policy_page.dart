import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/providers.dart';
import '../data/branch_record.dart';
import '../data/host_client.dart';
import '../data/travel_approval_policy_client.dart';

final travelApprovalPolicyAccessProvider = FutureProvider.autoDispose
    .family<bool, String>((ref, companyId) async {
      final token = ref.watch(sessionProvider);
      if (token == null) throw const HostError(ApiFailure.unauthorized);
      final directory = await TravelApprovalPolicyClient(
        ref.watch(hostProvider),
      ).branches(token, companyId);
      return directory.canManageCompany || directory.canManageBranch;
    });

String _travelPolicyText(BuildContext context, String ar, String en, String fr) =>
    switch (Localizations.localeOf(context).languageCode) {
      'ar' => ar,
      'fr' => fr,
      _ => en,
    };

class TravelApprovalPolicyEntry extends ConsumerWidget {
  const TravelApprovalPolicyEntry({
    super.key,
    required this.company,
    required this.metricWidth,
  });

  final Company company;
  final double metricWidth;

  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      ref.watch(travelApprovalPolicyAccessProvider(company.id)).maybeWhen(
        data: (allowed) => allowed
            ? SizedBox(
                width: metricWidth,
                child: Card(
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    key: const ValueKey('dashboard-travel-approval-policy-entry'),
                    onTap: () => Navigator.of(context).push<void>(
                      MaterialPageRoute<void>(
                        builder: (_) => TravelApprovalPolicyPage(company: company),
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(18),
                      child: Row(
                        children: [
                          Icon(
                            Icons.rule_folder_outlined,
                            color: Theme.of(context).colorScheme.primary,
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  _travelPolicyText(context, 'سياسة موافقات السفر', 'Travel approval policy', 'Politique d’approbation des voyages'),
                                  style: Theme.of(context).textTheme.titleMedium,
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  _travelPolicyText(context, 'تهيئة سلسلة مراجعين حسب النطاق.', 'Configure an ordered reviewer chain by scope.', 'Configurer une chaîne ordonnée de réviseurs par périmètre.'),
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              ],
                            ),
                          ),
                          const Icon(Icons.chevron_right),
                        ],
                      ),
                    ),
                  ),
                ),
              )
            : const SizedBox.shrink(),
        orElse: () => const SizedBox.shrink(),
      );
}

enum _TravelPolicyScope { company, branch }

class TravelApprovalPolicyPage extends ConsumerStatefulWidget {
  const TravelApprovalPolicyPage({
    super.key,
    required this.company,
  });

  final Company company;

  @override
  ConsumerState<TravelApprovalPolicyPage> createState() =>
      _TravelApprovalPolicyPageState();
}

class _TravelApprovalPolicyPageState
    extends ConsumerState<TravelApprovalPolicyPage> {
  TravelApprovalBranchesResult? _branchDirectory;
  TravelApprovalPoliciesResult? _policyResult;
  TravelPolicyReviewersResult? _reviewerResult;
  TravelApprovalPolicy? _policy;
  _TravelPolicyScope? _scope;
  String? _branchId;
  String? _selectedReviewerId;
  List<String> _reviewerIds = const [];
  Object? _error;
  bool _loadingBranches = true;
  bool _loadingScope = false;
  bool _saving = false;
  int _generation = 0;
  int _branchesLoadGeneration = 0;
  final Map<String, String> _pendingOperations = {};

  @override
  void initState() {
    super.initState();
    _loadBranches();
  }

  Future<void> _loadBranches() async {
    final generation = ++_branchesLoadGeneration;
    final token = ref.read(sessionProvider);
    if (token == null) {
      setState(() {
        _loadingBranches = false;
        _error = const HostError(ApiFailure.unauthorized);
      });
      return;
    }
    setState(() {
      _loadingBranches = true;
      _error = null;
    });
    try {
      final result = await TravelApprovalPolicyClient(
        ref.read(hostProvider),
      ).branches(token, widget.company.id);
      if (!mounted || generation != _branchesLoadGeneration) return;
      setState(() {
        _branchDirectory = result;
        _error = null;
      });
    } catch (error) {
      if (!mounted || generation != _branchesLoadGeneration) return;
      setState(() {
        _error = error;
      });
    } finally {
      if (mounted && generation == _branchesLoadGeneration) {
        setState(() => _loadingBranches = false);
      }
    }
  }

  String? get _scopeBranchId =>
      _scope == _TravelPolicyScope.branch ? _branchId : null;

  Future<void> _setScope(_TravelPolicyScope? value) async {
    _generation++;
    setState(() {
      _scope = value;
      _branchId = null;
      _policy = null;
      _policyResult = null;
      _reviewerResult = null;
      _reviewerIds = const [];
      _selectedReviewerId = null;
      _error = null;
      _loadingScope = false;
    });
    if (value == _TravelPolicyScope.company) await _loadScope();
  }

  Future<void> _setBranch(String? value) async {
    _generation++;
    setState(() {
      _branchId = value;
      _policy = null;
      _policyResult = null;
      _reviewerResult = null;
      _reviewerIds = const [];
      _selectedReviewerId = null;
      _error = null;
    });
    if (value != null) await _loadScope();
  }

  Future<void> _loadScope() async {
    final branchId = _scopeBranchId;
    if (_scope == null || (_scope == _TravelPolicyScope.branch && branchId == null)) {
      return;
    }
    final token = ref.read(sessionProvider);
    if (token == null) {
      setState(() => _error = const HostError(ApiFailure.unauthorized));
      return;
    }
    final generation = ++_generation;
    setState(() {
      _loadingScope = true;
      _error = null;
    });
    try {
      final client = TravelApprovalPolicyClient(ref.read(hostProvider));
      final results = await Future.wait([
        client.policies(token, widget.company.id, branchId: branchId),
        client.reviewers(token, widget.company.id, branchId: branchId),
      ]);
      if (!mounted || generation != _generation) return;
      final policies = results[0] as TravelApprovalPoliciesResult;
      final reviewers = results[1] as TravelPolicyReviewersResult;
      if (policies.policies.length > 1) {
        throw const HostError(ApiFailure.unavailable);
      }
      final policy = policies.policies.isEmpty ? null : policies.policies.single;
      if (policy != null && policy.branchId != branchId) {
        throw const HostError(ApiFailure.unavailable);
      }
      setState(() {
        _policyResult = policies;
        _reviewerResult = reviewers;
        _policy = policy;
        _reviewerIds = policy?.reviewerUserIds ?? const [];
        _loadingScope = false;
      });
    } catch (error) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _error = error;
        _loadingScope = false;
      });
    }
  }

  List<TravelApprovalBranch> get _branches =>
      _branchDirectory?.branches ?? const [];

  List<TravelPolicyReviewer> get _reviewers =>
      _reviewerResult?.reviewers ?? const [];

  Map<String, TravelPolicyReviewer> get _reviewerById => {
    for (final reviewer in _reviewers) reviewer.userId: reviewer,
  };

  bool get _canManageScope =>
      _policyResult?.canManage == true && _reviewerResult?.canManage == true;

  List<TravelPolicyReviewer> get _availableReviewers => [
    for (final reviewer in _reviewers)
      if (!_reviewerIds.contains(reviewer.userId)) reviewer,
  ];

  void _addReviewer() {
    final id = _selectedReviewerId;
    if (id == null || !_reviewers.any((reviewer) => reviewer.userId == id)) return;
    if (_reviewerIds.contains(id)) return;
    setState(() {
      _reviewerIds = [..._reviewerIds, id];
      _selectedReviewerId = null;
    });
  }

  void _moveReviewer(int index, int delta) {
    final target = index + delta;
    if (target < 0 || target >= _reviewerIds.length) return;
    final ids = [..._reviewerIds];
    final selected = ids.removeAt(index);
    ids.insert(target, selected);
    setState(() => _reviewerIds = ids);
  }

  void _removeReviewer(String id) => setState(() {
    _reviewerIds = _reviewerIds.where((value) => value != id).toList();
    if (_selectedReviewerId == id) _selectedReviewerId = null;
  });

  bool get _reviewerChainValid =>
      _reviewerIds.length >= 2 &&
      _reviewerIds.toSet().length == _reviewerIds.length &&
      _reviewerIds.every(_reviewerById.containsKey);

  String _operationFor(String signature) =>
      _pendingOperations.putIfAbsent(signature, newOperationId);

  String _signature(Map<String, Object?> body) =>
      sha256.convert(utf8.encode(jsonEncode(body))).toString();

  Future<void> _savePolicy() async {
    final branchId = _scopeBranchId;
    if (!_canManageScope || !_reviewerChainValid || _saving) return;
    if (_scope == _TravelPolicyScope.branch && branchId == null) return;
    final token = ref.read(sessionProvider);
    if (token == null) return;
    final body = <String, Object?>{
      'branch_id': branchId,
      'reviewer_user_ids': [..._reviewerIds],
    };
    final signature = _signature(body);
    setState(() => _saving = true);
    try {
      final client = TravelApprovalPolicyClient(ref.read(hostProvider));
      if (_policy == null) {
        await client.create(
          token,
          widget.company.id,
          _operationFor('create:$signature'),
          branchId: branchId,
          reviewerUserIds: [..._reviewerIds],
        );
      } else {
        await client.update(
          token,
          widget.company.id,
          _policy!.id,
          _policy!.version,
          _operationFor('update:${_policy!.id}:${_policy!.version}:$signature'),
          branchId: branchId,
          reviewerUserIds: [..._reviewerIds],
        );
      }
      _pendingOperations.removeWhere((key, _) => key.contains(signature));
      if (mounted) await _loadScope();
    } catch (error) {
      if (error is HostError && error.reason == ApiFailure.conflict) {
        _pendingOperations.removeWhere((key, _) => key.contains(signature));
        if (mounted) await _loadScope();
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(_travelPolicyError(context, error))),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final branchAccess = _branchDirectory;
    final canChooseCompany = branchAccess?.canManageCompany == true;
    final canChooseBranch = branchAccess?.canManageBranch == true &&
        _branches.isNotEmpty;
    return Scaffold(
      appBar: AppBar(
        title: Text(_travelPolicyText(context, 'سياسة موافقات السفر', 'Travel approval policy', 'Politique d’approbation des voyages')),
      ),
      body: _loadingBranches
          ? const Center(child: CircularProgressIndicator())
          : _error != null && _scope == null
          ? _errorView(context, _error!, _loadBranches)
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text(_travelPolicyText(
                  context,
                  'اختر نطاق الشركة أو فرعاً محدداً. لا تنتقل السياسة بين النطاقات.',
                  'Choose company scope or one exact branch. Policies never fall back across scopes.',
                  'Choisissez l’entreprise ou une succursale précise. Aucune politique ne bascule vers un autre périmètre.',
                )),
                const SizedBox(height: 12),
                DropdownButtonFormField<_TravelPolicyScope>(
                  key: const ValueKey('travel-policy-scope'),
                  initialValue: _scope,
                  decoration: InputDecoration(
                    labelText: _travelPolicyText(context, 'النطاق المطلوب', 'Required scope', 'Périmètre obligatoire'),
                  ),
                  items: [
                    if (canChooseCompany)
                      DropdownMenuItem(
                        value: _TravelPolicyScope.company,
                        child: Text(_travelPolicyText(context, 'الشركة', 'Company', 'Entreprise')),
                      ),
                    if (canChooseBranch)
                      DropdownMenuItem(
                        value: _TravelPolicyScope.branch,
                        child: Text(_travelPolicyText(context, 'فرع محدد', 'Exact branch', 'Succursale précise')),
                      ),
                  ],
                  onChanged: _saving ? null : _setScope,
                ),
                if (_scope == _TravelPolicyScope.branch) ...[
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    key: const ValueKey('travel-policy-branch'),
                    initialValue: _branchId,
                    decoration: InputDecoration(
                      labelText: _travelPolicyText(context, 'الفرع المطلوب', 'Required branch', 'Succursale obligatoire'),
                    ),
                    items: [
                      for (final branch in _branches)
                        DropdownMenuItem(
                          value: branch.id,
                          child: Text(branch.name(Localizations.localeOf(context).languageCode)),
                        ),
                    ],
                    onChanged: _saving ? null : _setBranch,
                  ),
                ],
                if (_error != null && _scope != null) ...[
                  const SizedBox(height: 12),
                  _errorView(context, _error!, _loadScope),
                ],
                if (_loadingScope) ...[
                  const SizedBox(height: 20),
                  const Center(child: CircularProgressIndicator()),
                ],
                if (!_loadingScope && _error == null && _scope != null &&
                    (_scope == _TravelPolicyScope.company || _branchId != null))
                  _policyEditor(context),
              ],
            ),
    );
  }

  Widget _policyEditor(BuildContext context) {
    if (!_canManageScope || _policyResult == null || _reviewerResult == null) {
      return Padding(
        padding: const EdgeInsets.only(top: 20),
        child: Text(_travelPolicyText(context, 'لا تملك صلاحية إعداد هذه السياسة.', 'You cannot configure this policy scope.', 'Vous ne pouvez pas configurer ce périmètre.')),
      );
    }
    final noPolicy = _policy == null;
    return Padding(
      padding: const EdgeInsets.only(top: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            noPolicy
                ? _travelPolicyText(context, 'لا توجد سياسة لهذا النطاق الدقيق.', 'No policy exists for this exact scope.', 'Aucune politique pour ce périmètre précis.')
                : _travelPolicyText(context, 'سياسة مرتبة حسب تسلسل المراجعين.', 'Policy ordered by reviewer sequence.', 'Politique ordonnée selon la séquence des réviseurs.'),
          ),
          const SizedBox(height: 6),
          Text(_travelPolicyText(
            context,
            'يلزم مراجعان مختلفان على الأقل. يراجع الشخص التالي فقط كل طلب؛ إعداد هذه السلسلة لا يوافق على رحلة.',
            'At least two distinct reviewers are required. Only the next reviewer may decide a request; configuring this chain does not approve travel.',
            'Deux réviseurs distincts au minimum sont requis. Seul le prochain réviseur peut décider; configurer cette chaîne n’approuve aucun voyage.',
          )),
          if (_reviewers.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(_travelPolicyText(context, 'لا يوجد مراجعون نشطون لديهم صلاحية travel.review في هذا النطاق.', 'No active reviewers with travel.review are available in this scope.', 'Aucun réviseur actif avec travel.review dans ce périmètre.')),
            )
          else
            _reviewerPicker(context),
          const SizedBox(height: 8),
          for (var index = 0; index < _reviewerIds.length; index++)
            _reviewerRow(context, index),
          if (!_reviewerChainValid)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_travelPolicyText(
                context,
                'أضف مراجعين نشطين مختلفين على الأقل من القائمة المصرح بها.',
                'Select at least two distinct active reviewers from the authorized list.',
                'Sélectionnez au moins deux réviseurs actifs et distincts dans la liste autorisée.',
              )),
            ),
          const SizedBox(height: 16),
          FilledButton.icon(
            key: const ValueKey('travel-policy-save'),
            onPressed: _saving || !_reviewerChainValid ? null : _savePolicy,
            icon: const Icon(Icons.save_outlined),
            label: Text(noPolicy
                ? _travelPolicyText(context, 'إنشاء السياسة', 'Create policy', 'Créer la politique')
                : _travelPolicyText(context, 'حفظ التغيير', 'Save changes', 'Enregistrer les modifications')),
          ),
          if (_saving)
            const Padding(
              padding: EdgeInsets.only(top: 12),
              child: LinearProgressIndicator(),
            ),
        ],
      ),
    );
  }

  Widget _reviewerPicker(BuildContext context) {
    final available = _availableReviewers;
    if (available.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Text(_travelPolicyText(context, 'تمت إضافة جميع المراجعين المتاحين.', 'All available reviewers have been selected.', 'Tous les réviseurs disponibles ont été sélectionnés.')),
      );
    }
    return Row(
      children: [
        Expanded(
          child: DropdownButtonFormField<String>(
            key: const ValueKey('travel-policy-reviewer-choice'),
            initialValue: _selectedReviewerId,
            decoration: InputDecoration(
              labelText: _travelPolicyText(context, 'اختر مراجعاً', 'Select reviewer', 'Choisir un réviseur'),
            ),
            items: [
              for (final reviewer in available)
                DropdownMenuItem(
                  value: reviewer.userId,
                  child: Text(reviewer.username),
                ),
            ],
            onChanged: _saving
                ? null
                : (value) => setState(() => _selectedReviewerId = value),
          ),
        ),
        IconButton(
          key: const ValueKey('travel-policy-add-reviewer'),
          tooltip: _travelPolicyText(context, 'إضافة المراجع إلى التسلسل', 'Add reviewer to sequence', 'Ajouter le réviseur à la séquence'),
          onPressed: _saving || _selectedReviewerId == null ? null : _addReviewer,
          icon: const Icon(Icons.add_circle_outline),
        ),
      ],
    );
  }

  Widget _reviewerRow(BuildContext context, int index) {
    final id = _reviewerIds[index];
    final reviewer = _reviewerById[id];
    return Card(
      key: ValueKey('travel-policy-reviewer-$id'),
      child: ListTile(
        leading: CircleAvatar(child: Text('${index + 1}')),
        title: Text(
          reviewer?.username ?? _travelPolicyText(
            context,
            'مراجع غير متاح',
            'Unavailable reviewer',
            'Réviseur indisponible',
          ),
        ),
        subtitle: reviewer == null ? Text(id) : null,
        trailing: Wrap(
          children: [
            IconButton(
              key: ValueKey('travel-policy-reviewer-up-$id'),
              tooltip: _travelPolicyText(context, 'رفع الترتيب', 'Move up', 'Monter'),
              onPressed: _saving || index == 0 ? null : () => _moveReviewer(index, -1),
              icon: const Icon(Icons.arrow_upward),
            ),
            IconButton(
              key: ValueKey('travel-policy-reviewer-down-$id'),
              tooltip: _travelPolicyText(context, 'خفض الترتيب', 'Move down', 'Descendre'),
              onPressed: _saving || index == _reviewerIds.length - 1
                  ? null
                  : () => _moveReviewer(index, 1),
              icon: const Icon(Icons.arrow_downward),
            ),
            IconButton(
              key: ValueKey('travel-policy-reviewer-remove-$id'),
              tooltip: _travelPolicyText(context, 'إزالة المراجع', 'Remove reviewer', 'Retirer le réviseur'),
              onPressed: _saving ? null : () => _removeReviewer(id),
              icon: const Icon(Icons.remove_circle_outline),
            ),
          ],
        ),
      ),
    );
  }

  Widget _errorView(BuildContext context, Object error, VoidCallback retry) =>
      Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_travelPolicyError(context, error)),
            const SizedBox(height: 12),
            OutlinedButton(
              key: const ValueKey('travel-policy-retry'),
              onPressed: retry,
              child: Text(_travelPolicyText(context, 'إعادة المحاولة', 'Retry', 'Réessayer')),
            ),
          ],
        ),
      );
}

String _travelPolicyError(BuildContext context, Object error) => switch (error) {
  HostError(reason: ApiFailure.unauthorized) => _travelPolicyText(context, 'انتهت الجلسة. سجّل الدخول مجدداً.', 'Your session ended. Sign in again.', 'Votre session a expiré. Reconnectez-vous.'),
  HostError(reason: ApiFailure.forbidden) => _travelPolicyText(context, 'لا تملك صلاحية السفر لهذا النطاق.', 'You do not have travel access for this scope.', 'Vous n’avez pas accès aux voyages pour ce périmètre.'),
  HostError(reason: ApiFailure.conflict) => _travelPolicyText(context, 'تغيرت سياسة الموافقة. حدّث البيانات قبل إعادة المحاولة.', 'The approval policy changed. Refresh before retrying.', 'La politique d’approbation a changé. Actualisez avant de réessayer.'),
  HostError(reason: ApiFailure.rateLimited) => _travelPolicyText(context, 'طلبات كثيرة. انتظر قليلاً ثم أعد المحاولة.', 'Too many requests. Wait briefly and retry.', 'Trop de requêtes. Patientez puis réessayez.'),
  _ => _travelPolicyText(context, 'تعذر تحميل سياسة السفر أو حفظها.', 'The travel policy could not be loaded or saved.', 'Impossible de charger ou d’enregistrer la politique de voyage.'),
};
