import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/providers.dart';
import '../data/branch_record.dart';
import '../data/host_client.dart';
import '../data/recruitment_request_client.dart';

String _recruitmentText(BuildContext context, String ar, String en, String fr) =>
    switch (Localizations.localeOf(context).languageCode) {
      'ar' => ar,
      'fr' => fr,
      _ => en,
    };

String _recruitmentError(BuildContext context, Object error) => switch (error) {
  HostError(reason: ApiFailure.unauthorized) => _recruitmentText(
    context, 'انتهت الجلسة. سجّل الدخول مجدداً.', 'Your session ended. Sign in again.', 'Votre session a expiré. Reconnectez-vous.',
  ),
  HostError(reason: ApiFailure.forbidden) => _recruitmentText(
    context, 'لا تملك صلاحية الوصول إلى طلبات التوظيف في هذا النطاق.', 'You cannot access recruitment requests in this scope.', 'Vous ne pouvez pas accéder aux demandes de recrutement dans ce périmètre.',
  ),
  HostError(reason: ApiFailure.conflict) => _recruitmentText(
    context, 'تغيّر الطلب. حدّث القائمة قبل المتابعة.', 'The request changed. Refresh the list before continuing.', 'La demande a changé. Actualisez la liste avant de continuer.',
  ),
  _ => _recruitmentText(
    context, 'تعذّر تحميل طلبات التوظيف أو حفظها.', 'Recruitment requests could not be loaded or saved.', 'Impossible de charger ou d’enregistrer les demandes de recrutement.',
  ),
};

class RecruitmentRequestsPage extends ConsumerStatefulWidget {
  const RecruitmentRequestsPage({super.key, required this.company});
  final Company company;

  @override
  ConsumerState<RecruitmentRequestsPage> createState() =>
      _RecruitmentRequestsPageState();
}

class _RecruitmentRequestsPageState extends ConsumerState<RecruitmentRequestsPage> {
  late final RecruitmentRequestClient _client;
  List<RecruitmentRequestRecord> _items = const [];
  Map<String, dynamic> _capabilities = const {};
  String? _status;
  bool _loading = true;
  Object? _error;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _client = RecruitmentRequestClient(ref.read(hostProvider));
    _load();
  }

  Future<void> _load() async {
    final generation = ++_generation;
    final token = ref.read(sessionProvider);
    if (token == null) {
      setState(() {
        _loading = false;
        _error = const HostError(ApiFailure.unauthorized);
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result = await _client.list(token, widget.company.id, status: _status);
      if (!mounted || generation != _generation) return;
      setState(() {
        _items = result.items;
        _capabilities = result.capabilities;
      });
    } catch (error) {
      if (mounted && generation == _generation) setState(() => _error = error);
    } finally {
      if (mounted && generation == _generation) setState(() => _loading = false);
    }
  }

  Future<void> _create() async {
    final token = ref.read(sessionProvider);
    if (token == null) return;
    final result = await showDialog<bool>(
      context: context,
      builder: (_) => _RecruitmentRequestForm(company: widget.company),
    );
    if (result != true || !mounted) return;
    await _load();
  }

  Future<void> _open(RecruitmentRequestRecord request) async {
    final token = ref.read(sessionProvider);
    if (token == null) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => _RecruitmentRequestDetailPage(
          client: _client,
          token: token,
          company: widget.company,
          requestId: request.id,
        ),
      ),
    );
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(_recruitmentText(context, 'طلبات التوظيف', 'Recruitment requests', 'Demandes de recrutement')),
      actions: [
        IconButton(
          key: const ValueKey('recruitment-request-refresh'),
          tooltip: _recruitmentText(context, 'تحديث', 'Refresh', 'Actualiser'),
          onPressed: _loading ? null : _load,
          icon: const Icon(Icons.refresh),
        ),
        if (_capabilities['can_create'] == true)
          IconButton(
            key: const ValueKey('recruitment-request-create'),
            tooltip: _recruitmentText(context, 'طلب جديد', 'New request', 'Nouvelle demande'),
            onPressed: _loading ? null : _create,
            icon: const Icon(Icons.add),
          ),
      ],
    ),
    body: Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: DropdownButtonFormField<String?>(
            key: const ValueKey('recruitment-request-status-filter'),
            initialValue: _status,
            decoration: InputDecoration(
              labelText: _recruitmentText(context, 'الحالة', 'Status', 'Statut'),
            ),
            items: [
              DropdownMenuItem(value: null, child: Text(_recruitmentText(context, 'كل الحالات', 'All statuses', 'Tous les statuts'))),
              for (final status in const ['draft', 'pending_approval', 'approved', 'rejected', 'closed', 'cancelled'])
                DropdownMenuItem(value: status, child: Text(_statusLabel(context, status))),
            ],
            onChanged: (value) { setState(() => _status = value); _load(); },
          ),
        ),
        Expanded(child: _body(context)),
      ],
    ),
  );

  Widget _body(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return Center(child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(_recruitmentError(context, _error!), textAlign: TextAlign.center),
          const SizedBox(height: 12),
          OutlinedButton(onPressed: _load, child: Text(_recruitmentText(context, 'إعادة المحاولة', 'Retry', 'Réessayer'))),
        ]),
      ));
    }
    if (_items.isEmpty) {
      return Center(child: Text(_recruitmentText(context, 'لا توجد طلبات توظيف.', 'No recruitment requests.', 'Aucune demande de recrutement.')));
    }
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        for (final request in _items)
          Card(
            child: ListTile(
              key: ValueKey('recruitment-request-${request.id}'),
              title: Text('${request.requestedHeadcount} · ${_statusLabel(context, request.status)}'),
              subtitle: Text(request.reason, maxLines: 2, overflow: TextOverflow.ellipsis),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _open(request),
            ),
          ),
      ],
    );
  }
}

class _RecruitmentRequestForm extends ConsumerStatefulWidget {
  const _RecruitmentRequestForm({required this.company});
  final Company company;

  @override
  ConsumerState<_RecruitmentRequestForm> createState() => _RecruitmentRequestFormState();
}

class _RecruitmentRequestFormState extends ConsumerState<_RecruitmentRequestForm> {
  final _form = GlobalKey<FormState>();
  final _headcount = TextEditingController();
  final _reason = TextEditingController();
  final _amount = TextEditingController();
  String? _departmentId;
  String? _jobTitleId;
  String _currency = 'USD';
  List<OrganizationUnit> _departments = const [];
  List<JobTitleRecord> _titles = const [];
  bool _loading = true;
  bool _saving = false;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _loadReferences();
  }

  @override
  void dispose() {
    _headcount.dispose();
    _reason.dispose();
    _amount.dispose();
    super.dispose();
  }

  Future<void> _loadReferences() async {
    final token = ref.read(sessionProvider);
    if (token == null) {
      setState(() { _loading = false; _error = const HostError(ApiFailure.unauthorized); });
      return;
    }
    try {
      final host = ref.read(hostProvider);
      final results = await Future.wait([
        host.organizationUnits(token, widget.company.id),
        host.jobTitles(token, widget.company.id),
      ]);
      if (!mounted) return;
      final units = results[0] as OrganizationDirectoryResult;
      final titles = results[1] as JobTitleDirectoryResult;
      setState(() {
        _departments = units.items.where((unit) => unit.kind == 'department' && !unit.archived).toList();
        _titles = titles.items.where((title) => !title.archived).toList();
        _loading = false;
      });
    } catch (error) {
      if (mounted) setState(() { _error = error; _loading = false; });
    }
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final token = ref.read(sessionProvider);
    if (token == null || _departmentId == null) return;
    setState(() => _saving = true);
    try {
      await RecruitmentRequestClient(ref.read(hostProvider)).create(
        token,
        widget.company.id,
        newOperationId(),
        departmentId: _departmentId!,
        jobTitleId: _jobTitleId,
        requestedHeadcount: int.parse(_headcount.text.trim()),
        reason: _reason.text.trim(),
        budgetAmount: _amount.text.trim().isEmpty ? null : _amount.text.trim(),
        budgetCurrency: _amount.text.trim().isEmpty ? null : _currency,
      );
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (mounted) setState(() { _error = error; _saving = false; });
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(_recruitmentText(context, 'إنشاء طلب توظيف', 'Create recruitment request', 'Créer une demande de recrutement')),
    content: SizedBox(
      width: 520,
      child: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null && _departments.isEmpty
              ? Text(_recruitmentError(context, _error!))
              : Form(
                  key: _form,
                  child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
                    DropdownButtonFormField<String>(
                      key: const ValueKey('recruitment-request-department'),
                      initialValue: _departmentId,
                      decoration: InputDecoration(labelText: _recruitmentText(context, 'القسم *', 'Department *', 'Département *')),
                      items: [for (final unit in _departments) DropdownMenuItem(value: unit.id, child: Text(unit.name(Localizations.localeOf(context).languageCode)))],
                      onChanged: _saving ? null : (value) => setState(() => _departmentId = value),
                      validator: (value) => value == null ? _recruitmentText(context, 'اختر القسم.', 'Select a department.', 'Sélectionnez un département.') : null,
                    ),
                    const SizedBox(height: 10),
                    DropdownButtonFormField<String?>(
                      key: const ValueKey('recruitment-request-title'),
                      initialValue: _jobTitleId,
                      decoration: InputDecoration(labelText: _recruitmentText(context, 'المسمّى الوظيفي (اختياري)', 'Job title (optional)', 'Intitulé de poste (facultatif)')),
                      items: [
                        DropdownMenuItem(value: null, child: Text(_recruitmentText(context, 'بدون مسمّى', 'No title', 'Sans intitulé'))),
                        for (final title in _titles) DropdownMenuItem(value: title.id, child: Text(title.name(Localizations.localeOf(context).languageCode))),
                      ],
                      onChanged: _saving ? null : (value) => setState(() => _jobTitleId = value),
                    ),
                    const SizedBox(height: 10),
                    TextFormField(
                      key: const ValueKey('recruitment-request-headcount'),
                      controller: _headcount,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(labelText: _recruitmentText(context, 'العدد المطلوب *', 'Requested headcount *', 'Effectif demandé *')),
                      validator: (value) {
                        final count = int.tryParse(value?.trim() ?? '');
                        return count == null || count < 1
                            ? _recruitmentText(context, 'أدخل عدداً صحيحاً موجباً.', 'Enter a positive whole number.', 'Saisissez un nombre entier positif.')
                            : null;
                      },
                    ),
                    const SizedBox(height: 10),
                    TextFormField(
                      key: const ValueKey('recruitment-request-reason'),
                      controller: _reason,
                      maxLength: 2000,
                      maxLines: 3,
                      decoration: InputDecoration(labelText: _recruitmentText(context, 'السبب *', 'Reason *', 'Motif *')),
                      validator: (value) => value == null || value.trim().isEmpty
                          ? _recruitmentText(context, 'السبب مطلوب.', 'A reason is required.', 'Un motif est obligatoire.')
                          : null,
                    ),
                    const SizedBox(height: 10),
                    Row(children: [
                      Expanded(child: TextFormField(
                        key: const ValueKey('recruitment-request-budget'),
                        controller: _amount,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: InputDecoration(labelText: _recruitmentText(context, 'المبلغ (اختياري)', 'Amount (optional)', 'Montant (facultatif)')),
                        validator: (value) {
                          final amount = value?.trim() ?? '';
                          if (amount.isEmpty) return null;
                          return RegExp(r'^\d{1,16}(?:\.\d{1,4})?$').hasMatch(amount)
                              ? null
                              : _recruitmentText(context, 'أدخل مبلغاً من 16 رقماً صحيحاً و4 منازل عشرية كحد أقصى.', 'Use up to 16 integer and 4 decimal digits.', 'Utilisez au plus 16 chiffres entiers et 4 décimales.');
                        },
                      )),
                      const SizedBox(width: 10),
                      SizedBox(width: 100, child: DropdownButtonFormField<String>(
                        key: const ValueKey('recruitment-request-currency'),
                        initialValue: _currency,
                        decoration: InputDecoration(labelText: _recruitmentText(context, 'العملة', 'Currency', 'Devise')),
                        items: const [DropdownMenuItem(value: 'USD', child: Text('USD')), DropdownMenuItem(value: 'LBP', child: Text('LBP'))],
                        onChanged: _saving ? null : (value) { if (value != null) setState(() => _currency = value); },
                      )),
                    ]),
                    if (_error != null) Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(_recruitmentError(context, _error!), style: TextStyle(color: Theme.of(context).colorScheme.error)),
                    ),
                  ])),
                ),
    ),
    actions: [
      TextButton(onPressed: _saving ? null : () => Navigator.pop(context), child: Text(_recruitmentText(context, 'إلغاء', 'Cancel', 'Annuler'))),
      if (!_loading && _departments.isNotEmpty)
        FilledButton(
          key: const ValueKey('recruitment-request-save'),
          onPressed: _saving ? null : _save,
          child: _saving ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : Text(_recruitmentText(context, 'حفظ مسودة', 'Save draft', 'Enregistrer le brouillon')),
        ),
    ],
  );
}

class _RecruitmentRequestDetailPage extends StatefulWidget {
  const _RecruitmentRequestDetailPage({
    required this.client,
    required this.token,
    required this.company,
    required this.requestId,
  });
  final RecruitmentRequestClient client;
  final String token;
  final Company company;
  final String requestId;

  @override
  State<_RecruitmentRequestDetailPage> createState() => _RecruitmentRequestDetailPageState();
}

class _RecruitmentRequestDetailPageState extends State<_RecruitmentRequestDetailPage> {
  RecruitmentRequestDetail? _detail;
  Object? _error;
  bool _loading = true;
  bool _mutating = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _runMutation(
    Future<RecruitmentRequestDetail> Function(RecruitmentRequestRecord) action,
  ) async {
    final current = _detail;
    if (current == null || _mutating) return;
    setState(() { _mutating = true; _error = null; });
    try {
      final updated = await action(current.request);
      if (mounted) setState(() { _detail = updated; _mutating = false; });
    } catch (error) {
      if (mounted) setState(() { _error = error; _mutating = false; });
    }
  }

  Future<void> _submit() async {
    final current = _detail;
    if (current == null || current.capabilities['can_submit'] != true) return;
    await _runMutation((request) => widget.client.submit(widget.token, widget.company.id, request));
  }

  Future<void> _decision(String decision) async {
    final current = _detail;
    if (current == null || current.capabilities['can_decide'] != true) return;
    final result = await showDialog<({String reason, bool headcount, bool budget})>(
      context: context,
      builder: (_) => _RequestDecisionDialog(
        request: current.request,
        capabilities: current.capabilities,
        decision: decision,
      ),
    );
    if (result == null || !mounted) return;
    await _runMutation((request) => widget.client.decide(
      widget.token,
      widget.company.id,
      request,
      decision: decision,
      reason: result.reason,
      approveHeadcountException: result.headcount,
      approveBudgetException: result.budget,
    ));
  }

  Future<void> _closeOrCancel(String action) async {
    final current = _detail;
    final capability = action == 'close' ? 'can_close' : 'can_cancel';
    if (current == null || current.capabilities[capability] != true) return;
    final reason = await showDialog<String>(
      context: context,
      builder: (_) => _RequestReasonDialog(action: action),
    );
    if (reason == null || !mounted) return;
    await _runMutation((request) => widget.client.closeOrCancel(
      widget.token,
      widget.company.id,
      request,
      action: action,
      reason: reason,
    ));
  }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    try {
      final detail = await widget.client.detail(widget.token, widget.company.id, widget.requestId);
      if (mounted) setState(() { _detail = detail; _loading = false; });
    } catch (error) {
      if (mounted) setState(() { _error = error; _loading = false; });
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(_recruitmentText(context, 'تفاصيل طلب التوظيف', 'Recruitment request', 'Demande de recrutement')),
      actions: [IconButton(onPressed: _loading || _mutating ? null : _load, icon: const Icon(Icons.refresh), tooltip: _recruitmentText(context, 'تحديث', 'Refresh', 'Actualiser'))],
    ),
    body: _loading
        ? const Center(child: CircularProgressIndicator())
        : _error != null
            ? Center(child: Text(_recruitmentError(context, _error!)))
            : _detail == null
                ? const SizedBox.shrink()
                : _content(context, _detail!),
  );

  Widget _content(BuildContext context, RecruitmentRequestDetail detail) {
    final request = detail.request;
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(_statusLabel(context, request.status), style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          Text('${_recruitmentText(context, 'العدد المطلوب', 'Requested headcount', 'Effectif demandé')}: ${request.requestedHeadcount}'),
          Text('${_recruitmentText(context, 'القسم', 'Department', 'Département')}: ${request.departmentId}', textDirection: TextDirection.ltr),
          if (request.jobTitleId != null) Text('${_recruitmentText(context, 'المسمّى الوظيفي', 'Job title', 'Intitulé de poste')}: ${request.jobTitleId}', textDirection: TextDirection.ltr),
          Text(request.reason),
          if (request.budgetAmount != null && request.budgetCurrency != null)
            Text('${request.budgetAmount} ${request.budgetCurrency}', textDirection: TextDirection.ltr),
          Text('${_recruitmentText(context, 'الإصدار', 'Version', 'Version')}: ${request.version}'),
        ]))),
        const SizedBox(height: 8),
        Text(_recruitmentText(context, 'مسار الموافقات', 'Approval workflow', 'Circuit d’approbation'), style: Theme.of(context).textTheme.titleMedium),
        if (detail.approvalSteps.isEmpty) Text(_recruitmentText(context, 'لا توجد خطوات موافقة بعد.', 'No approval steps yet.', 'Aucune étape d’approbation pour le moment.')),
        for (final step in detail.approvalSteps)
          Card(child: ListTile(
            title: Text('${step['step_number'] ?? ''} · ${step['stage_key'] ?? ''}'),
            subtitle: Text([
              if (step['decision'] is String) step['decision'],
              if (step['reason'] is String) step['reason'],
              if (step['decided_at'] is String) step['decided_at'],
            ].join(' · ')),
          )),
        const SizedBox(height: 8),
        Text(_recruitmentText(context, 'سجل التدقيق', 'Audit history', 'Historique d’audit'), style: Theme.of(context).textTheme.titleMedium),
        if (detail.events.isEmpty) Text(_recruitmentText(context, 'لا توجد أحداث مسجلة.', 'No events recorded.', 'Aucun événement enregistré.')),
        for (final event in detail.events)
          Card(child: ListTile(
            title: Text('${event['event_type'] ?? ''} · ${event['from_status'] ?? '—'} → ${event['to_status'] ?? ''}'),
            subtitle: Text('${event['occurred_at'] ?? ''} · v${event['version'] ?? ''}'),
          )),
        if (detail.capabilities['can_submit'] == true ||
            detail.capabilities['can_decide'] == true ||
            detail.capabilities['can_close'] == true ||
            detail.capabilities['can_cancel'] == true)
          Padding(
            padding: const EdgeInsets.only(top: 16),
            child: Wrap(spacing: 8, runSpacing: 8, children: [
              if (detail.capabilities['can_submit'] == true)
                FilledButton(
                  key: const ValueKey('recruitment-request-submit'),
                  onPressed: _mutating ? null : _submit,
                  child: Text(_recruitmentText(context, 'إرسال للموافقة', 'Submit for approval', 'Soumettre pour approbation')),
                ),
              if (detail.capabilities['can_decide'] == true)
                FilledButton(
                  key: const ValueKey('recruitment-request-approve'),
                  onPressed: _mutating ? null : () => _decision('approve'),
                  child: Text(_recruitmentText(context, 'موافقة', 'Approve', 'Approuver')),
                ),
              if (detail.capabilities['can_decide'] == true)
                OutlinedButton(
                  key: const ValueKey('recruitment-request-reject'),
                  onPressed: _mutating ? null : () => _decision('reject'),
                  child: Text(_recruitmentText(context, 'رفض', 'Reject', 'Rejeter')),
                ),
              if (detail.capabilities['can_close'] == true)
                OutlinedButton(
                  key: const ValueKey('recruitment-request-close'),
                  onPressed: _mutating ? null : () => _closeOrCancel('close'),
                  child: Text(_recruitmentText(context, 'إغلاق', 'Close', 'Clôturer')),
                ),
              if (detail.capabilities['can_cancel'] == true)
                OutlinedButton(
                  key: const ValueKey('recruitment-request-cancel'),
                  onPressed: _mutating ? null : () => _closeOrCancel('cancel'),
                  child: Text(_recruitmentText(context, 'إلغاء الطلب', 'Cancel request', 'Annuler la demande')),
                ),
            ]),
          ),
        if (detail.capabilities.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 16),
            child: Text(
              _recruitmentText(context, 'لا تتوفر صلاحيات الإجراءات في استجابة الخادم؛ الطلب للعرض فقط.', 'Action permissions are not present in the server response; this request is read-only.', 'Les autorisations d’action ne figurent pas dans la réponse du serveur ; cette demande est en lecture seule.'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
      ],
    );
  }
}

String _statusLabel(BuildContext context, String status) => switch (status) {
  'draft' => _recruitmentText(context, 'مسودة', 'Draft', 'Brouillon'),
  'pending_approval' => _recruitmentText(context, 'بانتظار الموافقة', 'Pending approval', 'En attente d’approbation'),
  'approved' => _recruitmentText(context, 'معتمد', 'Approved', 'Approuvé'),
  'rejected' => _recruitmentText(context, 'مرفوض', 'Rejected', 'Rejeté'),
  'closed' => _recruitmentText(context, 'مغلق', 'Closed', 'Clôturé'),
  'cancelled' => _recruitmentText(context, 'ملغى', 'Cancelled', 'Annulé'),
  _ => status,
};

class _RequestDecisionDialog extends StatefulWidget {
  const _RequestDecisionDialog({
    required this.request,
    required this.capabilities,
    required this.decision,
  });
  final RecruitmentRequestRecord request;
  final Map<String, dynamic> capabilities;
  final String decision;

  @override
  State<_RequestDecisionDialog> createState() => _RequestDecisionDialogState();
}

class _RequestDecisionDialogState extends State<_RequestDecisionDialog> {
  final _form = GlobalKey<FormState>();
  final _reason = TextEditingController();
  bool _headcount = false;
  bool _budget = false;

  @override
  void dispose() { _reason.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.decision == 'approve'
        ? _recruitmentText(context, 'تأكيد الموافقة', 'Confirm approval', 'Confirmer l’approbation')
        : _recruitmentText(context, 'تأكيد الرفض', 'Confirm rejection', 'Confirmer le rejet')),
    content: Form(
      key: _form,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        TextFormField(
          key: const ValueKey('recruitment-request-decision-reason'),
          controller: _reason,
          maxLength: 2000,
          maxLines: 3,
          decoration: InputDecoration(labelText: _recruitmentText(context, 'السبب (مطلوب)', 'Reason (required)', 'Motif (obligatoire)')),
          validator: (value) => value == null || value.trim().isEmpty
              ? _recruitmentText(context, 'السبب مطلوب.', 'A reason is required.', 'Un motif est obligatoire.')
              : null,
        ),
        if (widget.decision == 'approve' &&
            widget.request.json['headcount_exception_requested'] == true &&
            widget.capabilities['can_approve_headcount_exception'] == true)
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: _headcount,
            onChanged: (value) => setState(() => _headcount = value == true),
            title: Text(_recruitmentText(context, 'اعتماد استثناء العدد', 'Approve headcount exception', 'Approuver la dérogation d’effectif')),
          ),
        if (widget.decision == 'approve' &&
            widget.request.json['budget_exception_requested'] == true &&
            widget.capabilities['can_approve_budget_exception'] == true)
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: _budget,
            onChanged: (value) => setState(() => _budget = value == true),
            title: Text(_recruitmentText(context, 'اعتماد استثناء الميزانية', 'Approve budget exception', 'Approuver la dérogation budgétaire')),
          ),
      ]),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(_recruitmentText(context, 'إلغاء', 'Cancel', 'Annuler'))),
      FilledButton(
        onPressed: () {
          if (!_form.currentState!.validate()) return;
          Navigator.pop(context, (reason: _reason.text.trim(), headcount: _headcount, budget: _budget));
        },
        child: Text(widget.decision == 'approve'
            ? _recruitmentText(context, 'تأكيد', 'Confirm', 'Confirmer')
            : _recruitmentText(context, 'رفض الطلب', 'Reject request', 'Rejeter la demande')),
      ),
    ],
  );
}

class _RequestReasonDialog extends StatefulWidget {
  const _RequestReasonDialog({required this.action});
  final String action;
  @override
  State<_RequestReasonDialog> createState() => _RequestReasonDialogState();
}

class _RequestReasonDialogState extends State<_RequestReasonDialog> {
  final _form = GlobalKey<FormState>();
  final _reason = TextEditingController();
  @override
  void dispose() { _reason.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.action == 'close'
        ? _recruitmentText(context, 'إغلاق الطلب', 'Close request', 'Clôturer la demande')
        : _recruitmentText(context, 'إلغاء الطلب', 'Cancel request', 'Annuler la demande')),
    content: Form(
      key: _form,
      child: TextFormField(
        controller: _reason,
        maxLength: 2000,
        maxLines: 3,
        decoration: InputDecoration(labelText: _recruitmentText(context, 'السبب *', 'Reason *', 'Motif *')),
        validator: (value) => value == null || value.trim().isEmpty
            ? _recruitmentText(context, 'السبب مطلوب.', 'A reason is required.', 'Un motif est obligatoire.')
            : null,
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(_recruitmentText(context, 'رجوع', 'Back', 'Retour'))),
      FilledButton(
        onPressed: () {
          if (!_form.currentState!.validate()) return;
          Navigator.pop(context, _reason.text.trim());
        },
        child: Text(_recruitmentText(context, 'تأكيد', 'Confirm', 'Confirmer')),
      ),
    ],
  );
}
