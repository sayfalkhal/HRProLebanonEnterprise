import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/providers.dart';
import '../data/branch_record.dart';
import '../data/host_client.dart';
import '../data/shift_approval_client.dart';

String _shiftApprovalText(BuildContext context, String ar, String en, String fr) =>
    switch (Localizations.localeOf(context).languageCode) {
      'ar' => ar,
      'fr' => fr,
      _ => en,
    };

class ShiftApprovalPage extends StatelessWidget {
  const ShiftApprovalPage({super.key, required this.company});

  final Company company;

  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: 2,
    child: Scaffold(
      appBar: AppBar(
        title: Text(_shiftApprovalText(context, 'موافقات المناوبات', 'Shift approvals', 'Approbations des services')),
        bottom: TabBar(
          tabs: [
            Tab(text: _shiftApprovalText(context, 'السياسات', 'Policies', 'Politiques')),
            Tab(text: _shiftApprovalText(context, 'طلبات المراجعة', 'Review queue', 'File de révision')),
          ],
        ),
      ),
      body: TabBarView(
        children: [
          _ShiftPolicyTab(company: company),
          _ShiftReviewQueueTab(company: company),
        ],
      ),
    ),
  );
}

class _ShiftPolicyTab extends ConsumerStatefulWidget {
  const _ShiftPolicyTab({required this.company});
  final Company company;

  @override
  ConsumerState<_ShiftPolicyTab> createState() => _ShiftPolicyTabState();
}

class _ShiftPolicyTabState extends ConsumerState<_ShiftPolicyTab> {
  List<BranchRecord> _branches = const [];
  List<ShiftApprovalPolicy> _policies = const [];
  List<ShiftApprovalReviewer> _eligibleReviewers = const [];
  String _scope = 'company';
  String? _selectedReviewer;
  List<String> _reviewerIds = const [];
  bool _active = true;
  bool _loading = true;
  bool _loadingReviewers = false;
  bool _saving = false;
  Object? _error;
  int _generation = 0;
  final Map<String, String> _operations = {};

  ShiftApprovalClient get _client => ShiftApprovalClient(ref.read(hostProvider));
  String? get _branchId => _scope == 'company' ? null : _scope;

  ShiftApprovalPolicy? get _policy {
    final matching = _policies.where((row) => row.branchId == _branchId).toList();
    return matching.length == 1 ? matching.single : null;
  }

  bool get _ambiguous => _policies.where((row) => row.branchId == _branchId).length > 1;
  Map<String, ShiftApprovalReviewer> get _reviewerById => {
    for (final reviewer in _eligibleReviewers) reviewer.userId: reviewer,
  };

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<String> _token() async {
    final token = ref.read(sessionProvider);
    if (token == null) throw const HostError(ApiFailure.unauthorized);
    return token;
  }

  Future<void> _load() async {
    final generation = ++_generation;
    setState(() {
      _loading = true;
      _error = null;
      _eligibleReviewers = const [];
      _reviewerIds = const [];
      _selectedReviewer = null;
    });
    try {
      final token = await _token();
      final results = await Future.wait([
        ref.read(hostProvider).listBranches(token, widget.company.id),
        _client.policies(token, widget.company.id),
      ]);
      if (!mounted || generation != _generation) return;
      final branches = (results[0] as BranchDirectoryResult).items
          .where((branch) => !branch.archived)
          .toList();
      final policies = results[1] as List<ShiftApprovalPolicy>;
      final scopedPolicies = policies
          .where((row) => row.branchId == _branchId)
          .toList();
      setState(() {
        _branches = branches;
        _policies = policies;
        _reviewerIds = scopedPolicies.length == 1
            ? scopedPolicies.single.stages.map((stage) => stage.reviewerUserId).toList()
            : const [];
        _active = scopedPolicies.length == 1 ? scopedPolicies.single.active : true;
        _loading = false;
      });
      await _loadReviewers();
    } catch (error) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _loading = false;
        _error = error;
      });
    }
  }

  Future<void> _selectScope(String? value) async {
    if (value == null || _saving) return;
    ++_generation;
    setState(() {
      _scope = value;
      _error = null;
      _eligibleReviewers = const [];
      _selectedReviewer = null;
      final policy = _policies.where((row) => row.branchId == (value == 'company' ? null : value)).toList();
      _reviewerIds = policy.length == 1
          ? policy.single.stages.map((stage) => stage.reviewerUserId).toList()
          : const [];
      _active = policy.length == 1 ? policy.single.active : true;
    });
    await _loadReviewers();
  }

  Future<void> _loadReviewers() async {
    final generation = ++_generation;
    setState(() {
      _loadingReviewers = true;
      _eligibleReviewers = const [];
      _selectedReviewer = null;
    });
    try {
      final reviewers = await _client.eligibleReviewers(
        await _token(),
        widget.company.id,
        branchId: _branchId,
      );
      if (!mounted || generation != _generation) return;
      setState(() {
        _eligibleReviewers = reviewers;
        _loadingReviewers = false;
        _error = null;
      });
    } catch (error) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _eligibleReviewers = const [];
        _loadingReviewers = false;
        _error = error;
      });
    }
  }

  void _addReviewer() {
    final id = _selectedReviewer;
    if (id == null || _reviewerIds.contains(id) || !_reviewerById.containsKey(id)) return;
    setState(() {
      _reviewerIds = [..._reviewerIds, id];
      _selectedReviewer = null;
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

  void _removeReviewer(String id) => setState(() => _reviewerIds =
      _reviewerIds.where((reviewer) => reviewer != id).toList());

  Future<void> _save() async {
    if (_saving || _ambiguous || _reviewerIds.isEmpty ||
        _reviewerIds.toSet().length != _reviewerIds.length ||
        _reviewerIds.any((id) => !_reviewerById.containsKey(id))) return;
    final signature = jsonEncode({
      'branch_id': _branchId,
      'policy_id': _policy?.id,
      'version': _policy?.version,
      'active': _active,
      'reviewer_user_ids': _reviewerIds,
    });
    final operation = _operations.putIfAbsent(signature, newOperationId);
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final token = await _token();
      if (_policy == null) {
        await _client.createPolicy(
          token,
          widget.company.id,
          branchId: _branchId,
          reviewerUserIds: [..._reviewerIds],
          operationId: operation,
        );
      } else {
        await _client.updatePolicy(
          token,
          widget.company.id,
          _policy!,
          reviewerUserIds: [..._reviewerIds],
          active: _active,
          operationId: operation,
        );
      }
      _operations.remove(signature);
      if (mounted) await _load();
    } catch (error) {
      if (error is HostError && error.reason == ApiFailure.conflict) {
        _operations.remove(signature);
        if (mounted) await _load();
      }
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.all(16),
    children: [
      Text(_shiftApprovalText(context,
        'اختر نطاق الشركة أو فرعاً محدداً. لا يوجد رجوع تلقائي إلى سياسة نطاق آخر؛ غياب السياسة يمنع الإرسال للمراجعة.',
        'Choose company scope or one exact branch. Policies never fall back across scopes; a missing policy blocks submission to review.',
        'Choisissez l’entreprise ou une succursale précise. Aucune politique de secours entre périmètres ; sans politique, la demande ne passe pas en révision.',
      )),
      const SizedBox(height: 12),
      DropdownButtonFormField<String>(
        key: const ValueKey('shift-approval-policy-scope'),
        initialValue: _scope,
        decoration: InputDecoration(labelText: _shiftApprovalText(context, 'النطاق', 'Scope', 'Périmètre')),
        items: [
          DropdownMenuItem(value: 'company', child: Text(_shiftApprovalText(context, 'الشركة', 'Company', 'Entreprise'))),
          for (final branch in _branches)
            DropdownMenuItem(
              value: branch.id,
              child: Text(
                branch.names[Localizations.localeOf(context).languageCode] ??
                    branch.names['en'] ??
                    branch.code,
              ),
            ),
        ],
        onChanged: _loading || _saving ? null : _selectScope,
      ),
      const SizedBox(height: 12),
      if (_loading || _loadingReviewers) const LinearProgressIndicator(),
      if (_error != null) _errorBanner(context, _error!, _load),
      if (_ambiguous)
        _warning(context, _shiftApprovalText(context,
          'تعذر تحديد سياسة واحدة لهذا النطاق. تم تعطيل التعديل حتى تُعالج البيانات.',
          'More than one policy matches this exact scope. Editing is disabled until the data is corrected.',
          'Plusieurs politiques correspondent à ce périmètre précis. La modification est désactivée jusqu’à correction des données.',
        )),
      if (!_loading && !_loadingReviewers && _error == null && !_ambiguous) ...[
        Text(_policy == null
            ? _shiftApprovalText(context, 'لا توجد سياسة لهذا النطاق.', 'No policy exists for this scope.', 'Aucune politique pour ce périmètre.')
            : _shiftApprovalText(context, 'السياسة ${_policy!.id} · الإصدار ${_policy!.version}', 'Policy ${_policy!.id} · version ${_policy!.version}', 'Politique ${_policy!.id} · version ${_policy!.version}'),
          style: Theme.of(context).textTheme.titleMedium),
        if (_policy != null)
          SwitchListTile(
            key: const ValueKey('shift-approval-policy-active'),
            contentPadding: EdgeInsets.zero,
            title: Text(_shiftApprovalText(context, 'السياسة نشطة', 'Policy active', 'Politique active')),
            value: _active,
            onChanged: _saving ? null : (value) => setState(() => _active = value),
          ),
        const SizedBox(height: 8),
        if (_eligibleReviewers.isEmpty)
          _warning(context, _shiftApprovalText(context,
            'لا يوجد مراجعون مخولون في هذا النطاق. لا يمكن حفظ سياسة فارغة.',
            'No eligible reviewers are available in this scope. An empty policy cannot be saved.',
            'Aucun réviseur autorisé dans ce périmètre. Une politique vide ne peut pas être enregistrée.',
          )),
        if (_eligibleReviewers.isNotEmpty)
          Row(children: [
            Expanded(
              child: DropdownButtonFormField<String>(
                key: const ValueKey('shift-approval-reviewer-choice'),
                initialValue: _selectedReviewer,
                decoration: InputDecoration(labelText: _shiftApprovalText(context, 'مراجع مؤهل', 'Eligible reviewer', 'Réviseur autorisé')),
                items: [
                  for (final reviewer in _eligibleReviewers)
                    if (!_reviewerIds.contains(reviewer.userId))
                      DropdownMenuItem(value: reviewer.userId, child: Text(reviewer.displayName)),
                ],
                onChanged: _saving ? null : (value) => setState(() => _selectedReviewer = value),
              ),
            ),
            IconButton(
              key: const ValueKey('shift-approval-add-reviewer'),
              tooltip: _shiftApprovalText(context, 'إضافة', 'Add', 'Ajouter'),
              onPressed: _saving || _selectedReviewer == null ? null : _addReviewer,
              icon: const Icon(Icons.add),
            ),
          ]),
        for (var index = 0; index < _reviewerIds.length; index++)
          Card(
            key: ValueKey('shift-approval-stage-${index + 1}'),
            child: ListTile(
              leading: CircleAvatar(child: Text('${index + 1}')),
              title: Text(_reviewerById[_reviewerIds[index]]?.displayName ?? _reviewerIds[index]),
              subtitle: Text(_shiftApprovalText(context, 'الخطوة ${index + 1} · يجب أن يوافق هذا المراجع قبل التالي.', 'Step ${index + 1} · this reviewer must approve before the next.', 'Étape ${index + 1} · ce réviseur doit approuver avant le suivant.')),
              trailing: Wrap(children: [
                IconButton(
                  key: ValueKey('shift-approval-stage-up-${index + 1}'),
                  onPressed: _saving || index == 0 ? null : () => _moveReviewer(index, -1),
                  icon: const Icon(Icons.arrow_upward),
                ),
                IconButton(
                  key: ValueKey('shift-approval-stage-down-${index + 1}'),
                  onPressed: _saving || index == _reviewerIds.length - 1 ? null : () => _moveReviewer(index, 1),
                  icon: const Icon(Icons.arrow_downward),
                ),
                IconButton(
                  key: ValueKey('shift-approval-stage-remove-${index + 1}'),
                  onPressed: _saving ? null : () => _removeReviewer(_reviewerIds[index]),
                  icon: const Icon(Icons.delete_outline),
                ),
              ]),
            ),
          ),
        const SizedBox(height: 8),
        FilledButton.icon(
          key: const ValueKey('shift-approval-policy-save'),
          onPressed: _saving || _reviewerIds.isEmpty ? null : _save,
          icon: const Icon(Icons.save_outlined),
          label: Text(_saving
              ? _shiftApprovalText(context, 'جارٍ الحفظ…', 'Saving…', 'Enregistrement…')
              : _shiftApprovalText(context, 'حفظ السياسة المرتبة', 'Save ordered policy', 'Enregistrer la politique ordonnée')),
        ),
      ],
    ],
  );
}

class _ShiftReviewQueueTab extends ConsumerStatefulWidget {
  const _ShiftReviewQueueTab({required this.company});
  final Company company;

  @override
  ConsumerState<_ShiftReviewQueueTab> createState() => _ShiftReviewQueueTabState();
}

class _ShiftReviewQueueTabState extends ConsumerState<_ShiftReviewQueueTab> {
  List<ShiftReviewRequest>? _requests;
  Object? _error;
  bool _loading = true;
  bool _saving = false;
  final Map<String, String> _operations = {};
  ShiftApprovalClient get _client => ShiftApprovalClient(ref.read(hostProvider));

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<String> _token() async {
    final token = ref.read(sessionProvider);
    if (token == null) throw const HostError(ApiFailure.unauthorized);
    return token;
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _requests = null;
      _error = null;
    });
    try {
      final rows = await _client.reviewQueue(await _token(), widget.company.id);
      if (mounted) setState(() => _requests = rows);
    } catch (error) {
      if (mounted) {
        setState(() {
          _requests = null;
          _error = error;
        });
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<String?> _rejectionReason() => showDialog<String>(
    context: context,
    builder: (_) => const _ShiftRejectionDialog(),
  );

  Future<void> _decide(ShiftReviewRequest request, {required bool approve}) async {
    if (_saving || request.status != 'review') return;
    final reason = approve ? null : await _rejectionReason();
    if (!approve && (reason == null || reason.trim().isEmpty)) return;
    if (!mounted) return;
    final signature = jsonEncode({
      'request': request.id,
      'version': request.version,
      'step': request.approvalStep,
      'decision': approve ? 'approved' : 'rejected',
      if (reason != null) 'reason': reason.trim(),
    });
    final operation = _operations.putIfAbsent(signature, newOperationId);
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await _client.decide(
        await _token(),
        widget.company.id,
        request,
        approve: approve,
        reason: reason?.trim(),
        operationId: operation,
      );
      _operations.remove(signature);
      if (mounted) await _load();
    } catch (error) {
      if (error is HostError && error.reason == ApiFailure.conflict) {
        _operations.remove(signature);
        if (mounted) await _load();
      }
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  String _changeSummary(ShiftReviewRequest request) {
    final change = request.change;
    if (change == null) return _shiftApprovalText(context, 'تفاصيل التعديل مخفية بسبب صلاحية النطاق.', 'Proposal details are hidden because scope permissions are missing.', 'Les détails de la proposition sont masqués faute d’autorisation sur le périmètre.');
    final reason = change['reason'];
    final kind = change['override_kind'];
    if (kind == 'rest') {
      return '${_shiftApprovalText(context, 'يوم راحة', 'Rest day', 'Jour de repos')} · ${reason is String ? reason : ''}';
    }
    if (kind == 'work' && change['schedule'] is Map) {
      final schedule = Map<String, dynamic>.from(change['schedule'] as Map);
      final name = schedule['name'] is String ? schedule['name'] as String : '';
      final start = schedule['start_time'] is String ? schedule['start_time'] as String : '';
      final end = schedule['end_time'] is String ? schedule['end_time'] as String : '';
      return '$name · $start–$end · ${reason is String ? reason : ''}';
    }
    return _shiftApprovalText(context, 'تفاصيل غير معروفة', 'Unknown proposal details', 'Détails inconnus');
  }

  String _policySnapshotSummary(ShiftReviewRequest request) {
    if (request.policyVersions.isEmpty) {
      return _shiftApprovalText(
        context,
        'لم تُرجع نسخة سياسة.',
        'No policy version was returned.',
        'Aucune version de politique n’a été renvoyée.',
      );
    }
    return [
      for (var index = 0; index < request.policyVersions.length; index++)
        _formatPolicySnapshot(index + 1, request.policyVersions[index]),
    ].join(' → ');
  }

  String _formatPolicySnapshot(
    int order,
    ({String? branchId, int version}) snapshot,
  ) {
    final scope = snapshot.branchId == null
        ? _shiftApprovalText(context, 'نطاق الشركة', 'Company scope', 'Périmètre société')
        : '${_shiftApprovalText(context, 'نطاق الفرع', 'Branch scope', 'Périmètre succursale')} ${snapshot.branchId}';
    return '$order. $scope · v${snapshot.version}';
  }

  String _employeeNumberLabel(String? employeeNumber) => employeeNumber ??
      _shiftApprovalText(
        context,
        'مخفي حسب صلاحيات النطاق',
        'Hidden by scope permissions',
        'Masqué selon les autorisations du périmètre',
      );

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.all(16),
    children: [
      Text(_shiftApprovalText(context,
        'تعرض هذه القائمة الخطوة التالية المخصصة لك فقط، ولا تعرض الطلبات المرتبطة بهويتك كموظف. تتبع الموافقات ترتيب الفروع ثم ترتيب الخطوات داخل كل فرع؛ لا يطبق الجدول قبل اكتمالها جميعاً.',
        'This queue shows only your next assigned step and excludes requests involving your employee identity. Reviews follow branch order, then step order within each branch; schedules apply only after every required approval.',
        'Cette file affiche uniquement votre prochaine étape et exclut les demandes liées à votre identité d’employé. Les révisions suivent l’ordre des succursales puis celui des étapes dans chaque succursale ; le planning ne s’applique qu’après toutes les approbations.',
      )),
      const SizedBox(height: 12),
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: TextButton.icon(
          key: const ValueKey('shift-review-queue-refresh'),
          onPressed: _loading || _saving ? null : _load,
          icon: const Icon(Icons.refresh),
          label: Text(_shiftApprovalText(context, 'تحديث', 'Refresh', 'Actualiser')),
        ),
      ),
      if (_loading) const LinearProgressIndicator(),
      if (_error != null) _errorBanner(context, _error!, _load),
      if (_requests case final requests?) ...[
        if (requests.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Text(_shiftApprovalText(context, 'لا توجد خطوات مراجعة مخصصة لك.', 'No review steps are assigned to you.', 'Aucune étape de révision ne vous est attribuée.')),
          ),
        for (final request in requests)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    request.kind == 'swap'
                        ? _shiftApprovalText(context, 'طلب تبديل مناوبة', 'Shift swap request', 'Demande d’échange de service')
                        : _shiftApprovalText(context, 'طلب تغيير مناوبة ذاتي', 'Self shift change request', 'Demande de changement de service'),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 6),
                  Text('${_shiftApprovalText(context, 'التاريخ', 'Date', 'Date')}: ${request.effectiveOn} · ${_shiftApprovalText(context, 'الموظف', 'Employee', 'Employé')} ${_employeeNumberLabel(request.requesterEmployeeNo)}'),
                  if (request.kind == 'swap')
                    Text('${_shiftApprovalText(context, 'الزميل', 'Peer', 'Collègue')} ${_employeeNumberLabel(request.peerEmployeeNo)}'),
                  Text('${_shiftApprovalText(context, 'الخطوة ضمن سلسلة الفرع', 'Branch-chain step', 'Étape de la chaîne de la succursale')} ${request.approvalStep} / ${request.approvalSteps}'),
                  Text(
                    '${_shiftApprovalText(context, 'نطاقات السياسات بترتيب الفروع', 'Policy scopes in branch order', 'Périmètres des politiques dans l’ordre des succursales')}: ${_policySnapshotSummary(request)}',
                    textDirection: TextDirection.ltr,
                  ),
                  if (request.change != null || request.kind == 'self_change') ...[
                    const SizedBox(height: 6),
                    Text(_changeSummary(request)),
                  ],
                  const SizedBox(height: 8),
                  if (request.status == 'review')
                    Wrap(spacing: 8, children: [
                      FilledButton.icon(
                        key: ValueKey('shift-review-approve-${request.id}'),
                        onPressed: _saving ? null : () => _decide(request, approve: true),
                        icon: const Icon(Icons.check),
                        label: Text(_shiftApprovalText(context, 'الموافقة على الخطوة', 'Approve this step', 'Approuver cette étape')),
                      ),
                      OutlinedButton.icon(
                        key: ValueKey('shift-review-reject-${request.id}'),
                        onPressed: _saving ? null : () => _decide(request, approve: false),
                        icon: const Icon(Icons.close),
                        label: Text(_shiftApprovalText(context, 'رفض مع سبب', 'Reject with reason', 'Refuser avec motif')),
                      ),
                    ]),
                ],
              ),
            ),
          ),
      ],
    ],
  );
}

class _ShiftRejectionDialog extends StatefulWidget {
  const _ShiftRejectionDialog();

  @override
  State<_ShiftRejectionDialog> createState() => _ShiftRejectionDialogState();
}

class _ShiftRejectionDialogState extends State<_ShiftRejectionDialog> {
  final _form = GlobalKey<FormState>();
  final _reason = TextEditingController();

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(_shiftApprovalText(context, 'رفض طلب المناوبة', 'Reject shift request', 'Refuser la demande de service')),
    content: Form(
      key: _form,
      child: TextFormField(
        key: const ValueKey('shift-review-rejection-reason'),
        controller: _reason,
        minLines: 2,
        maxLines: 4,
        decoration: InputDecoration(labelText: _shiftApprovalText(context, 'سبب الرفض (مطلوب)', 'Reason for rejection (required)', 'Motif du refus (obligatoire)')),
        validator: (value) => value?.trim().isNotEmpty == true
            ? null
            : _shiftApprovalText(context, 'سبب الرفض مطلوب.', 'A rejection reason is required.', 'Un motif de refus est obligatoire.'),
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(_shiftApprovalText(context, 'إلغاء', 'Cancel', 'Annuler'))),
      FilledButton(
        key: const ValueKey('shift-review-rejection-submit'),
        onPressed: () {
          if (!_form.currentState!.validate()) return;
          Navigator.pop(context, _reason.text.trim());
        },
        child: Text(_shiftApprovalText(context, 'تأكيد الرفض', 'Confirm rejection', 'Confirmer le refus')),
      ),
    ],
  );
}

Widget _warning(BuildContext context, String message) => Padding(
  padding: const EdgeInsets.symmetric(vertical: 8),
  child: Card(
    child: ListTile(
      leading: const Icon(Icons.info_outline),
      title: Text(message),
    ),
  ),
);

Widget _errorBanner(BuildContext context, Object error, Future<void> Function() retry) {
  final label = error is HostError && error.reason == ApiFailure.unauthorized
      ? _shiftApprovalText(context, 'انتهت الجلسة. سجّل الدخول مجدداً.', 'Your session ended. Sign in again.', 'Votre session a expiré. Reconnectez-vous.')
      : error is HostError && error.reason == ApiFailure.forbidden
      ? _shiftApprovalText(context, 'لا تملك صلاحية الإدارة أو المراجعة لهذا النطاق.', 'You are not authorized to configure or review this scope.', 'Vous n’êtes pas autorisé à gérer ou réviser ce périmètre.')
      : error is HostError && error.reason == ApiFailure.conflict
      ? _shiftApprovalText(context, 'تغير الإصدار أو النطاق. حدّث البيانات قبل المحاولة.', 'The version or scope changed. Refresh before trying again.', 'La version ou le périmètre a changé. Actualisez avant de réessayer.')
      : _shiftApprovalText(context, 'تعذر تحميل أو حفظ موافقات المناوبات.', 'Could not load or save shift approvals.', 'Impossible de charger ou d’enregistrer les approbations des services.');
  return MaterialBanner(
    content: Text(label),
    actions: [
      TextButton(
        onPressed: retry,
        child: Text(_shiftApprovalText(context, 'إعادة المحاولة', 'Retry', 'Réessayer')),
      ),
    ],
  );
}
