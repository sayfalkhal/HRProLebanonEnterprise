import 'package:flutter/material.dart';

import '../data/host_client.dart';
import '../data/travel_request_read_model.dart';

String _travelText(BuildContext context, String ar, String en, String fr) =>
    switch (Localizations.localeOf(context).languageCode) {
      'ar' => ar,
      'fr' => fr,
      _ => en,
    };

String _travelStatusLabel(BuildContext context, String status) => switch (status) {
  'draft' => _travelText(context, 'مسودة', 'Draft', 'Brouillon'),
  'pending_approval' => _travelText(context, 'بانتظار الموافقة', 'Pending approval', 'En attente d’approbation'),
  'approved' => _travelText(context, 'معتمد', 'Approved', 'Approuvé'),
  'rejected' => _travelText(context, 'مرفوض', 'Rejected', 'Rejeté'),
  'cancelled' => _travelText(context, 'ملغى', 'Cancelled', 'Annulé'),
  _ => _travelText(context, 'حالة أخرى', 'Other status', 'Autre état'),
};

class TravelRequestReadPage extends StatefulWidget {
  const TravelRequestReadPage({
    super.key,
    required this.company,
    required this.client,
  });

  final Company company;
  final TravelRequestClient client;

  @override
  State<TravelRequestReadPage> createState() => _TravelRequestReadPageState();
}

class _TravelRequestReadPageState extends State<TravelRequestReadPage> {
  List<TravelRequestSubject>? _subjects;
  TravelRequestSubject? _subject;
  TravelRequestListResult? _result;
  bool _loading = true;
  String? _error;
  int _requestLoadGeneration = 0;
  int _subjectsLoadGeneration = 0;

  @override
  void initState() {
    super.initState();
    _loadSubjects();
  }

  Future<void> _loadSubjects() async {
    final generation = ++_subjectsLoadGeneration;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final subjects = await widget.client.availableSubjects();
      if (!mounted || generation != _subjectsLoadGeneration) return;
      setState(() {
        _subjects = subjects;
        _loading = false;
      });
    } catch (_) {
      if (!mounted || generation != _subjectsLoadGeneration) return;
      setState(() {
        _error = _travelText(context, 'تعذر تحميل قائمة الموظفين المصرح بها.', 'Could not load the authorized employee list.', 'Impossible de charger la liste des salariés autorisés.');
        _loading = false;
      });
    }
  }

  Future<void> _loadRequests(TravelRequestSubject? subject) async {
    final generation = ++_requestLoadGeneration;
    setState(() {
      _subject = subject;
      _result = null;
      _error = null;
      _loading = subject != null;
    });
    if (subject == null) return;
    try {
      final result = await widget.client.requestsForEmployee(subject.id);
      if (!mounted || generation != _requestLoadGeneration) return;
      setState(() {
        _result = result;
        _loading = false;
      });
    } catch (_) {
      if (!mounted || generation != _requestLoadGeneration) return;
      setState(() {
        _error = _travelText(context, 'تعذر تحميل طلبات السفر لهذا الموظف. تحقق من صلاحيات السفر وحاول مجدداً.', 'Could not load this employee’s travel requests. Check travel access and retry.', 'Impossible de charger les demandes de ce salarié. Vérifiez les droits de voyage et réessayez.');
        _loading = false;
      });
    }
  }

  Future<void> _openDetail(String id) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => TravelRequestDetailPage(
          requestId: id,
          client: widget.client,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(_travelText(context, 'طلبات السفر والتقديرات', 'Travel requests and estimates', 'Demandes de voyage et estimations')),
      actions: [
        IconButton(
          tooltip: _travelText(context, 'تحديث', 'Refresh', 'Actualiser'),
          onPressed: _subject == null ? _loadSubjects : () => _loadRequests(_subject),
          icon: const Icon(Icons.refresh),
        ),
        const SizedBox(width: 8),
      ],
    ),
    body: _loading
        ? const Center(child: CircularProgressIndicator())
        : _error != null
        ? _errorView(context, _error!, _subject == null ? _loadSubjects : () => _loadRequests(_subject))
        : _subjects == null
        ? const SizedBox.shrink()
        : ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text(_travelText(
                context,
                'اختر موظفاً مصرحاً به لعرض طلباته. نطاق الطلب يحدده الخادم من سجل الموظف؛ لا يرسل التطبيق مرشح فرع.',
                'Select an authorized employee to view their requests. The server resolves request scope from the employee; the app does not send a branch filter.',
                'Choisissez un salarié autorisé. Le serveur détermine le périmètre depuis son dossier; l’application n’envoie aucun filtre de succursale.',
              )),
              const SizedBox(height: 12),
              DropdownButtonFormField<TravelRequestSubject>(
                key: const ValueKey('f43-travel-subject'),
                initialValue: _subject,
                decoration: InputDecoration(
                  labelText: _travelText(context, 'الموظف', 'Employee', 'Salarié'),
                ),
                items: [
                  for (final subject in _subjects!)
                    DropdownMenuItem(
                      value: subject,
                      child: Text(subject.employeeNo),
                    ),
                ],
                onChanged: _loadRequests,
              ),
              const SizedBox(height: 16),
              if (_subjects!.isEmpty)
                Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 40),
                    child: Text(_travelText(context, 'لا يوجد موظفون ضمن نطاق السفر المصرح به.', 'No employees are available in your authorized travel scope.', 'Aucun salarié dans votre périmètre de voyage autorisé.')),
                  ),
                )
              else if (_subject == null)
                Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 40),
                    child: Text(_travelText(context, 'اختر موظفاً لعرض الطلبات.', 'Choose an employee to view requests.', 'Choisissez un salarié pour voir les demandes.')),
                  ),
                )
              else if (_result != null) ...[
                Text(
                  _travelText(context, 'التقديرات لكل طلب', 'Estimates by request', 'Estimations par demande'),
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 4),
                Text(_travelText(
                  context,
                  'هذه مبالغ تقديرية فقط. لا تُجمع العملات المختلفة ولا تُعرض تكاليف فعلية أو مدفوعات هنا.',
                  'These are estimates only. Different currencies are not combined; actual costs and payments are not shown here.',
                  'Il s’agit uniquement d’estimations. Les devises ne sont pas additionnées; les coûts réels et paiements ne sont pas affichés.',
                )),
                const SizedBox(height: 12),
                if (_result!.requests.isEmpty)
                  Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 40),
                      child: Text(_travelText(context, 'لا توجد طلبات سفر.', 'No travel requests.', 'Aucune demande de voyage.')),
                    ),
                  )
                else
                  for (final request in _result!.requests)
                    Card(
                      child: ListTile(
                        key: ValueKey('f43-travel-request-${request.id}'),
                        title: Text(request.destination),
                        subtitle: Text(
                          '${request.departureOn} – ${request.returnOn}\n${_travelText(context, 'الحالة', 'Status', 'Statut')}: ${_travelStatusLabel(context, request.status)} · ${_travelText(context, 'الإصدار', 'Version', 'Version')} ${request.version}',
                        ),
                        trailing: _estimateLine(context, request),
                        isThreeLine: true,
                        onTap: () => _openDetail(request.id),
                      ),
                    ),
              ],
            ),
  );
}

class TravelRequestDetailPage extends StatefulWidget {
  const TravelRequestDetailPage({
    super.key,
    required this.requestId,
    required this.client,
  });

  final String requestId;
  final TravelRequestClient client;

  @override
  State<TravelRequestDetailPage> createState() => _TravelRequestDetailPageState();
}

class _TravelRequestDetailPageState extends State<TravelRequestDetailPage> {
  TravelRequestDetail? _detail;
  String? _error;
  bool _loading = true;
  int _loadGeneration = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    setState(() {
      _loading = true;
      _error = null;
      _detail = null;
    });
    try {
      final detail = await widget.client.detail(widget.requestId);
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _detail = detail;
        _loading = false;
      });
    } catch (_) {
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _detail = null;
        _error = _travelText(context, 'تعذر تحميل تفاصيل الطلب المصرح بها.', 'Could not load authorized request details.', 'Impossible de charger les détails autorisés de la demande.');
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final request = _detail?.request;
    return Scaffold(
      appBar: AppBar(
        title: Text(_travelText(context, 'تفاصيل طلب السفر', 'Travel request details', 'Détails de la demande de voyage')),
        actions: [
          IconButton(
            tooltip: _travelText(context, 'تحديث', 'Refresh', 'Actualiser'),
            onPressed: _load,
            icon: const Icon(Icons.refresh),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? _errorView(context, _error!, _load)
          : request == null
          ? const SizedBox.shrink()
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(request.destination, style: Theme.of(context).textTheme.headlineSmall),
                        const SizedBox(height: 8),
                        Text('${_travelText(context, 'الغرض التجاري', 'Business purpose', 'Objet professionnel')}: ${request.businessPurpose}'),
                        Text('${_travelText(context, 'التواريخ', 'Dates', 'Dates')}: ${request.departureOn} – ${request.returnOn}', textDirection: TextDirection.ltr),
                        Text('${_travelText(context, 'الحالة', 'Status', 'Statut')}: ${_travelStatusLabel(context, request.status)} · ${_travelText(context, 'الإصدار', 'Version', 'Version')} ${request.version}'),
                        const Divider(height: 24),
                        Text(_travelText(context, 'ملخص التقدير', 'Estimate summary', 'Résumé de l’estimation'), style: Theme.of(context).textTheme.titleMedium),
                        const SizedBox(height: 6),
                        _estimateLine(context, request),
                        Text(_travelText(context, 'قيمة تقديرية محفوظة بعملتها الأصلية؛ لا تحويل ولا جمع.', 'Estimated value in its original currency; no conversion or aggregation.', 'Montant estimatif dans sa devise d’origine; sans conversion ni agrégation.')),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  _travelText(context, 'تاريخ تقديرات الطلب', 'Estimate revision history', 'Historique des révisions d’estimation'),
                  key: const ValueKey('f43-travel-estimate-revisions'),
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                if (_detail!.revisions.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Text(_travelText(
                      context,
                      'لا توجد إصدارات تقدير مسجلة.',
                      'No estimate revisions are recorded.',
                      'Aucune révision d’estimation enregistrée.',
                    )),
                  )
                else
                  for (final revision in _detail!.revisions)
                    Card(
                      key: ValueKey('f43-travel-estimate-revision-${revision.revision}'),
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              '${_travelText(context, 'الإصدار', 'Revision', 'Révision')} ${revision.revision} · ${_travelRevisionKindLabel(context, revision.revisionKind)}${revision.revision == request.currentRevision ? ' · ${_travelText(context, 'الإصدار الحالي', 'Current revision', 'Révision actuelle')}' : ''}',
                              style: Theme.of(context).textTheme.titleSmall,
                            ),
                            const SizedBox(height: 6),
                            Text(revision.destination),
                            Text(revision.businessPurpose),
                            Text(
                              '${revision.departureOn} – ${revision.returnOn}',
                              textDirection: TextDirection.ltr,
                            ),
                            if (revision.branchId != null)
                              Text(
                                '${_travelText(context, 'معرّف الفرع المسجل', 'Recorded branch ID', 'ID de succursale enregistré')}: ${revision.branchId}',
                                textDirection: TextDirection.ltr,
                              ),
                            if (revision.projectId != null)
                              Text(
                                '${_travelText(context, 'معرّف المشروع المسجل', 'Recorded project ID', 'ID de projet enregistré')}: ${revision.projectId}',
                                textDirection: TextDirection.ltr,
                              ),
                            if (revision.costCenterId != null)
                              Text(
                                '${_travelText(context, 'معرّف مركز التكلفة المسجل', 'Recorded cost center ID', 'ID de centre de coûts enregistré')}: ${revision.costCenterId}',
                                textDirection: TextDirection.ltr,
                              ),
                            const SizedBox(height: 4),
                            Text(
                              _travelText(context, 'التقدير المحفوظ', 'Saved estimate', 'Estimation enregistrée'),
                            ),
                            Text(
                              revision.estimatedAmount == null ||
                                      revision.estimatedCurrency == null
                                  ? _travelText(context, 'لا يوجد تقدير', 'No estimate', 'Aucune estimation')
                                  : '${revision.estimatedAmount} ${revision.estimatedCurrency}',
                              key: ValueKey('f43-travel-revision-estimate-${revision.revision}'),
                              textDirection: TextDirection.ltr,
                            ),
                            Text(
                              '${_travelText(context, 'تاريخ التسجيل', 'Recorded at', 'Enregistré le')}: ${revision.createdAt}',
                              textDirection: TextDirection.ltr,
                            ),
                          ],
                        ),
                      ),
                    ),
                const SizedBox(height: 12),
                Text(_travelText(context, 'خطوات الموافقة', 'Approval steps', 'Étapes d’approbation'), style: Theme.of(context).textTheme.titleLarge),
                if (_detail!.approvalSteps.isEmpty)
                  Text(_travelText(context, 'لا توجد خطوات موافقة مسجلة.', 'No approval steps are recorded.', 'Aucune étape d’approbation enregistrée.'))
                else
                  for (final step in _detail!.approvalSteps)
                    ListTile(
                      leading: CircleAvatar(child: Text('${step.stepNumber}')),
                      title: Text('${_travelText(context, 'الإصدار', 'Revision', 'Révision')} ${step.revision} · ${_travelText(context, 'الخطوة', 'Step', 'Étape')} ${step.stepNumber} · ${step.decision == null ? _travelText(context, 'بانتظار القرار', 'Pending', 'En attente') : _travelDecisionLabel(context, step.decision!)}'),
                      subtitle: Text([
                        if (step.reason != null && step.reason!.isNotEmpty)
                          '${_travelText(context, 'سبب القرار: ', 'Reason: ', 'Motif : ')}${step.reason!}',
                        if (step.decidedAt != null)
                          '${_travelText(context, 'وقت القرار: ', 'Decision time: ', 'Date de décision : ')}${step.decidedAt!}',
                      ].join('\n')),
                    ),
                const SizedBox(height: 12),
                Text(_travelText(context, 'سجل التغييرات', 'Request history', 'Historique de la demande'), style: Theme.of(context).textTheme.titleLarge),
                if (_detail!.events.isEmpty)
                  Text(_travelText(context, 'لا يوجد سجل متاح.', 'No history is available.', 'Aucun historique disponible.'))
                else
                  for (final event in _detail!.events)
                    ListTile(
                      leading: const Icon(Icons.history),
                      title: Text(_travelEventLabel(context, event.event)),
                      subtitle: Text(
                        '${_travelText(context, 'وقت التسجيل', 'Recorded at', 'Enregistré le')}: ${event.occurredAt}',
                      ),
                      trailing: Text('${_travelText(context, 'الإصدار', 'Version', 'Version')} ${event.version}'),
                    ),
              ],
            ),
    );
  }
}

Widget _estimateLine(BuildContext context, TravelRequestRecord request) {
  final amount = request.estimatedAmount;
  final currency = request.estimatedCurrency;
  if (amount == null || currency == null) {
    return Text(_travelText(context, 'لا يوجد تقدير', 'No estimate', 'Aucune estimation'));
  }
  return Text('$amount $currency', textDirection: TextDirection.ltr);
}

String _travelDecisionLabel(BuildContext context, String decision) => switch (decision) {
  'approved' => _travelText(context, 'موافقة', 'Approved', 'Approuvé'),
  'rejected' => _travelText(context, 'رفض', 'Rejected', 'Rejeté'),
  _ => _travelText(context, 'قرار آخر', 'Other decision', 'Autre décision'),
};

String _travelRevisionKindLabel(BuildContext context, String kind) => switch (kind) {
  'draft' => _travelText(context, 'مسودة', 'Draft', 'Brouillon'),
  'submission' => _travelText(context, 'تقديم', 'Submission', 'Soumission'),
  'amendment' => _travelText(context, 'تعديل', 'Amendment', 'Modification'),
  'cancellation' => _travelText(context, 'إلغاء', 'Cancellation', 'Annulation'),
  _ => _travelText(context, 'إصدار طلب', 'Request revision', 'Révision de la demande'),
};

String _travelEventLabel(BuildContext context, String event) => switch (event) {
  'request_created' => _travelText(context, 'تم إنشاء الطلب', 'Request created', 'Demande créée'),
  'request_updated' => _travelText(context, 'تم تعديل المسودة', 'Draft updated', 'Brouillon modifié'),
  'request_submitted' => _travelText(context, 'تم تقديم الطلب', 'Request submitted', 'Demande soumise'),
  'approval_approved' => _travelText(context, 'تم اعتماد خطوة الموافقة', 'Approval step approved', 'Étape approuvée'),
  'request_cancelled' => _travelText(context, 'تم إلغاء الطلب', 'Request cancelled', 'Demande annulée'),
  'request_approved' => _travelText(context, 'تمت الموافقة', 'Request approved', 'Demande approuvée'),
  'request_rejected' => _travelText(context, 'تم الرفض', 'Request rejected', 'Demande rejetée'),
  'amendment_submitted' => _travelText(context, 'تم تقديم تعديل', 'Amendment submitted', 'Modification soumise'),
  'amendment_approved' => _travelText(context, 'تم اعتماد التعديل', 'Amendment approved', 'Modification approuvée'),
  'amendment_rejected' => _travelText(context, 'رُفض التعديل', 'Amendment rejected', 'Modification rejetée'),
  _ => _travelText(context, 'حدث آخر', 'Other event', 'Autre événement'),
};

Widget _errorView(BuildContext context, String message, VoidCallback retry) =>
    Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(message, textAlign: TextAlign.center),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              key: const ValueKey('f43-travel-retry'),
              onPressed: retry,
              icon: const Icon(Icons.refresh),
              label: Text(_travelText(context, 'إعادة المحاولة', 'Retry', 'Réessayer')),
            ),
          ],
        ),
      ),
    );
