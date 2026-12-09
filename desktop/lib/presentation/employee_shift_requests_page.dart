import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/providers.dart';
import '../data/host_client.dart';
import '../data/shift_request_client.dart';

String _shiftRequestText(BuildContext context, String ar, String en, String fr) =>
    switch (Localizations.localeOf(context).languageCode) {
      'ar' => ar,
      'fr' => fr,
      _ => en,
    };

bool _validShiftRequestDate(String value) {
  if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) return false;
  final parsed = DateTime.tryParse(value);
  return parsed != null && parsed.toIso8601String().substring(0, 10) == value;
}

bool _validShiftEmployeeId(String value) => RegExp(
  r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
).hasMatch(value.trim());

String _shiftStatusLabel(BuildContext context, String status) => switch (status) {
  'pending' => _shiftRequestText(context, 'معلّق', 'Pending', 'En attente'),
  'peer_accepted' => _shiftRequestText(context, 'قبله الزميل', 'Peer accepted', 'Acceptée par le collègue'),
  'review' => _shiftRequestText(context, 'قيد المراجعة', 'In review', 'En révision'),
  'approved' => _shiftRequestText(context, 'موافق عليه', 'Approved', 'Approuvée'),
  'rejected' => _shiftRequestText(context, 'مرفوض', 'Rejected', 'Refusée'),
  'withdrawn' => _shiftRequestText(context, 'مسحوب', 'Withdrawn', 'Retirée'),
  _ => _shiftRequestText(context, 'حالة غير معروفة', 'Unknown status', 'État inconnu'),
};

String _shiftPeerDecisionLabel(BuildContext context, String decision) => switch (decision) {
  'accepted' => _shiftRequestText(context, 'مقبول', 'Accepted', 'Accepté'),
  'rejected' => _shiftRequestText(context, 'مرفوض', 'Rejected', 'Refusé'),
  _ => _shiftRequestText(context, 'غير معروف', 'Unknown', 'Inconnu'),
};

class EmployeeShiftRequestsPage extends ConsumerStatefulWidget {
  const EmployeeShiftRequestsPage({
    super.key,
    required this.company,
    this.client,
  });

  final Company company;
  final ShiftRequestClient? client;

  @override
  ConsumerState<EmployeeShiftRequestsPage> createState() =>
      _EmployeeShiftRequestsPageState();
}

class _EmployeeShiftRequestsPageState
    extends ConsumerState<EmployeeShiftRequestsPage> {
  ShiftRequestSnapshot? _snapshot;
  Object? _error;
  bool _loading = true;
  bool _saving = false;
  int _generation = 0;
  final Map<String, String> _pendingOperations = {};

  ShiftRequestClient get _client =>
      widget.client ?? HostShiftRequestClient(ref.read(hostProvider));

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
      _snapshot = null;
      _error = null;
      _loading = true;
    });
    try {
      final result = await _client.load(await _token(), widget.company.id);
      if (mounted && generation == _generation) {
        setState(() => _snapshot = result);
      }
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

  String _operation(String signature) => _pendingOperations.putIfAbsent(
    signature,
    newOperationId,
  );

  String _errorText(Object error) {
    if (error is HostError && error.reason == ApiFailure.unauthorized) {
      return _shiftRequestText(context, 'انتهت الجلسة. سجّل الدخول مجدداً.', 'Your session ended. Sign in again.', 'Votre session a expiré. Reconnectez-vous.');
    }
    if (error is HostError && error.reason == ApiFailure.forbidden) {
      return _shiftRequestText(context, 'لا يوجد ربط موظف نشط أو لا تملك الوصول إلى طلباتك في هذه الشركة.', 'No active employee identity is linked to this account, or these requests are unavailable.', 'Aucun lien employé actif n’est associé à ce compte ou ces demandes sont indisponibles.');
    }
    if (error is HostError && error.reason == ApiFailure.conflict) {
      return _shiftRequestText(context, 'تغير الطلب أو الجدول. حدّث الصفحة قبل المحاولة.', 'The request or schedule changed. Refresh before trying again.', 'La demande ou le planning a changé. Actualisez avant de réessayer.');
    }
    return _shiftRequestText(context, 'تعذّر تحميل طلبات المناوبات أو حفظها.', 'Could not load or save shift requests.', 'Impossible de charger ou d’enregistrer les demandes de service.');
  }

  Future<void> _createSelfChange() async {
    if (_snapshot == null || _saving) return;
    final draft = await showDialog<_SelfChangeDraft>(
      context: context,
      builder: (_) => const _SelfChangeDialog(),
    );
    if (draft == null || !mounted) return;
    final change = draft.overrideKind == 'rest'
        ? <String, Object?>{
            'override_kind': 'rest',
            'reason': draft.reason,
          }
        : <String, Object?>{
            'override_kind': 'work',
            'reason': draft.reason,
            'schedule': draft.schedule!,
          };
    final signature = jsonEncode({
      'kind': 'self_change',
      'effective_on': draft.effectiveOn,
      'change': change,
    });
    await _mutate(signature, () async {
      await _client.createSelfChange(
        await _token(),
        widget.company.id,
        effectiveOn: draft.effectiveOn,
        change: change,
        operationId: _operation(signature),
      );
    });
  }

  Future<void> _createSwap() async {
    if (_snapshot == null || _saving) return;
    final draft = await showDialog<_SwapDraft>(
      context: context,
      builder: (_) => const _SwapDialog(),
    );
    if (draft == null || !mounted) return;
    final signature = jsonEncode({
      'kind': 'swap',
      'effective_on': draft.effectiveOn,
      'peer_employee_id': draft.peerEmployeeId,
    });
    await _mutate(signature, () async {
      await _client.createSwap(
        await _token(),
        widget.company.id,
        effectiveOn: draft.effectiveOn,
        peerEmployeeId: draft.peerEmployeeId,
        operationId: _operation(signature),
      );
    });
  }

  Future<String?> _rejectionReason() => showDialog<String>(
    context: context,
    builder: (_) => const _PeerRejectionDialog(),
  );

  Future<void> _respond(
    ShiftSwapInvitationRecord invitation, {
    required bool accept,
  }) async {
    if (_snapshot == null || _saving || invitation.status != 'pending') return;
    final reason = accept ? null : await _rejectionReason();
    if (!accept && (reason == null || reason.trim().isEmpty)) return;
    if (!mounted) return;
    final signature = jsonEncode({
      'peer_response': invitation.id,
      'version': invitation.version,
      'decision': accept ? 'accepted' : 'rejected',
      if (reason != null) 'reason': reason.trim(),
    });
    await _mutate(signature, () async {
      await _client.respondToInvitation(
        await _token(),
        widget.company.id,
        invitation,
        accept: accept,
        reason: reason?.trim(),
        operationId: _operation(signature),
      );
    });
  }

  Future<void> _withdraw(MyShiftRequestRecord request) async {
    if (_snapshot == null || _saving || request.status != 'pending') return;
    final signature = 'withdraw:${request.id}:${request.version}';
    await _mutate(signature, () async {
      await _client.withdraw(
        await _token(),
        widget.company.id,
        request,
        operationId: _operation(signature),
      );
    });
  }

  Future<void> _mutate(String signature, Future<void> Function() action) async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await action();
      _pendingOperations.remove(signature);
      if (mounted) await _load();
    } catch (error) {
      if (mounted && error is HostError && error.reason == ApiFailure.conflict) {
        _pendingOperations.remove(signature);
        await _load();
      }
      if (mounted) {
        setState(() {
          _snapshot = null;
          _error = error;
        });
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  String _requestTitle(MyShiftRequestRecord request) => request.kind == 'swap'
      ? _shiftRequestText(context, 'طلب تبديل مناوبة', 'Shift swap request', 'Demande d’échange de service')
      : _shiftRequestText(context, 'طلب تغيير مناوبة ذاتي', 'My shift change request', 'Ma demande de changement de service');

  String _requestSummary(MyShiftRequestRecord request) {
    final parts = <String>[
      '${_shiftRequestText(context, 'التاريخ', 'Date', 'Date')}: ${request.effectiveOn}',
      '${_shiftRequestText(context, 'الحالة', 'Status', 'Statut')}: ${_shiftStatusLabel(context, request.status)}',
      'v${request.version}',
    ];
    if (request.kind == 'swap' && request.peerEmployeeNo != null) {
      parts.add('${_shiftRequestText(context, 'رقم الزميل', 'Peer no.', 'N° collègue')}: ${request.peerEmployeeNo}');
      if (request.peerDecision != null) {
        parts.add('${_shiftRequestText(context, 'قرار الزميل', 'Peer decision', 'Décision du collègue')}: ${_shiftPeerDecisionLabel(context, request.peerDecision!)}');
      }
      if (request.peerReason != null && request.peerReason!.trim().isNotEmpty) {
        parts.add('${_shiftRequestText(context, 'السبب', 'Reason', 'Motif')}: ${request.peerReason}');
      }
    } else if (request.kind == 'self_change' && request.change != null) {
      final kind = request.change!['override_kind'];
      final reason = request.change!['reason'];
      if (kind == 'rest') {
        parts.add(_shiftRequestText(context, 'طلب يوم راحة', 'Rest-day proposal', 'Proposition de jour de repos'));
      } else if (kind == 'work' && request.change!['schedule'] is Map) {
        final schedule = Map<String, dynamic>.from(request.change!['schedule'] as Map);
        final name = schedule['name'];
        final start = schedule['start_time'];
        final end = schedule['end_time'];
        if (name is String) parts.add(name);
        if (start is String && end is String) parts.add('$start–$end');
      }
      if (reason is String && reason.trim().isNotEmpty) {
        parts.add('${_shiftRequestText(context, 'السبب', 'Reason', 'Motif')}: $reason');
      }
    }
    return parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(_shiftRequestText(context, 'طلباتي للمناوبات', 'My shift requests', 'Mes demandes de service')),
      actions: [
        IconButton(
          key: const ValueKey('my-shift-requests-refresh'),
          tooltip: _shiftRequestText(context, 'تحديث', 'Refresh', 'Actualiser'),
          onPressed: _loading || _saving ? null : _load,
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(_shiftRequestText(context, 'يستمد الخادم هويتك وفروع الجدول من الربط النشط؛ لا يُرسل التطبيق معرّف مقدم الطلب أو الفرع. الطلب لا يحجز المناوبة ولا يغيّر الجدول.', 'The server derives your employee identity and schedule branches from your active binding; this app sends no requester or branch ID. Requests do not reserve or change a schedule.', 'Le serveur déduit votre identité d’employé et les succursales du planning depuis votre lien actif ; l’application n’envoie aucun ID de demandeur ou de succursale. Une demande ne réserve ni ne modifie le planning.'), style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 12),
        if (_loading) const LinearProgressIndicator(),
        if (_error != null)
          MaterialBanner(
            content: Text(_errorText(_error!)),
            actions: [
              TextButton(
                onPressed: _loading || _saving ? null : _load,
                child: Text(_shiftRequestText(context, 'إعادة المحاولة', 'Retry', 'Réessayer')),
              ),
            ],
          ),
        if (_snapshot case final snapshot?) ...[
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                key: const ValueKey('my-shift-request-self-change'),
                onPressed: _saving ? null : _createSelfChange,
                icon: const Icon(Icons.edit_calendar_outlined),
                label: Text(_shiftRequestText(context, 'طلب تغيير ذاتي', 'Request a self change', 'Demander un changement personnel')),
              ),
              OutlinedButton.icon(
                key: const ValueKey('my-shift-request-swap'),
                onPressed: _saving ? null : _createSwap,
                icon: const Icon(Icons.swap_horiz),
                label: Text(_shiftRequestText(context, 'طلب تبديل', 'Request a swap', 'Demander un échange')),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Text(_shiftRequestText(context, 'طلباتي', 'My requests', 'Mes demandes'), style: Theme.of(context).textTheme.titleLarge),
          if (snapshot.requests.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(_shiftRequestText(context, 'لا توجد طلبات.', 'No requests.', 'Aucune demande.')),
            ),
          for (final request in snapshot.requests)
            Card(
              child: ListTile(
                key: ValueKey('my-shift-request-${request.id}'),
                title: Text(_requestTitle(request)),
                subtitle: Text(_requestSummary(request)),
                trailing: request.status == 'pending'
                    ? TextButton(
                        key: ValueKey('my-shift-request-withdraw-${request.id}'),
                        onPressed: _saving ? null : () => _withdraw(request),
                        child: Text(_shiftRequestText(context, 'سحب', 'Withdraw', 'Retirer')),
                      )
                    : null,
              ),
            ),
          const SizedBox(height: 16),
          Text(_shiftRequestText(context, 'دعوات تبديل المناوبة', 'Shift swap invitations', 'Invitations d’échange de service'), style: Theme.of(context).textTheme.titleLarge),
          if (snapshot.invitations.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(_shiftRequestText(context, 'لا توجد دعوات.', 'No invitations.', 'Aucune invitation.')),
            ),
          for (final invitation in snapshot.invitations)
            Card(
              child: ListTile(
                key: ValueKey('shift-swap-invitation-${invitation.id}'),
                title: Text(_shiftRequestText(context, 'طلب من الموظف رقم ${invitation.requesterEmployeeNo}', 'Request from employee ${invitation.requesterEmployeeNo}', 'Demande de l’employé ${invitation.requesterEmployeeNo}')),
                subtitle: Text('${_shiftRequestText(context, 'التاريخ', 'Date', 'Date')}: ${invitation.effectiveOn} · ${_shiftStatusLabel(context, invitation.status)} · v${invitation.version}'),
                trailing: invitation.status == 'pending'
                    ? Wrap(
                        children: [
                          TextButton(
                            key: ValueKey('shift-swap-invitation-accept-${invitation.id}'),
                            onPressed: _saving ? null : () => _respond(invitation, accept: true),
                            child: Text(_shiftRequestText(context, 'قبول', 'Accept', 'Accepter')),
                          ),
                          TextButton(
                            key: ValueKey('shift-swap-invitation-reject-${invitation.id}'),
                            onPressed: _saving ? null : () => _respond(invitation, accept: false),
                            child: Text(_shiftRequestText(context, 'رفض', 'Reject', 'Refuser')),
                          ),
                        ],
                      )
                    : null,
              ),
            ),
          const SizedBox(height: 12),
          Text(_shiftRequestText(context, 'يمكنك سحب طلبك المعلّق فقط. قبول الزميل لا يغيّر الجدول؛ يجري بعدها تسلسل الموافقات للنطاقات المتأثرة، ولا يطبق التغيير قبل اكتماله. يظهر الرفض مع سببه ضمن طلباتك.', 'You may withdraw only your pending request. Peer acceptance does not change the schedule; the affected scopes then follow their approval chains, and the change is applied only after all stages pass. A peer rejection and its reason appear in your requests.', 'Vous ne pouvez retirer que votre demande en attente. L’acceptation du collègue ne modifie pas le planning ; les périmètres concernés suivent ensuite leurs chaînes d’approbation, et le changement ne s’applique qu’après toutes les étapes. Un refus du collègue et son motif figurent dans vos demandes.'), style: Theme.of(context).textTheme.bodySmall),
        ],
      ],
    ),
  );
}

class _SelfChangeDraft {
  const _SelfChangeDraft({
    required this.effectiveOn,
    required this.overrideKind,
    required this.reason,
    this.schedule,
  });

  final String effectiveOn;
  final String overrideKind;
  final Map<String, Object?>? schedule;
  final String reason;
}

class _SelfChangeDialog extends StatefulWidget {
  const _SelfChangeDialog();

  @override
  State<_SelfChangeDialog> createState() => _SelfChangeDialogState();
}

class _SelfChangeDialogState extends State<_SelfChangeDialog> {
  final _form = GlobalKey<FormState>();
  final _date = TextEditingController();
  final _reason = TextEditingController();
  final _name = TextEditingController();
  final _start = TextEditingController();
  final _end = TextEditingController();
  String _kind = 'work';
  String _breakPolicy = 'unpaid';
  bool _overnight = false;

  @override
  void dispose() {
    _date.dispose();
    _reason.dispose();
    _name.dispose();
    _start.dispose();
    _end.dispose();
    super.dispose();
  }

  String? _validateDate(String? value) =>
      _validShiftRequestDate(value?.trim() ?? '')
          ? null
          : _shiftRequestText(context, 'أدخل تاريخاً صالحاً بصيغة YYYY-MM-DD.', 'Enter a valid YYYY-MM-DD date.', 'Saisissez une date valide au format AAAA-MM-JJ.');

  String? _validateTime(String? value) =>
      RegExp(r'^([01]\d|2[0-3]):[0-5]\d$').hasMatch(value?.trim() ?? '')
          ? null
          : _shiftRequestText(context, 'أدخل الوقت بصيغة HH:MM.', 'Enter a time as HH:MM.', 'Saisissez l’heure au format HH:MM.');

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(_shiftRequestText(context, 'طلب تغيير مناوبة ذاتي', 'Request a self shift change', 'Demander un changement de service personnel')),
    content: SizedBox(
      width: 520,
      child: Form(
        key: _form,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                key: const ValueKey('shift-request-effective-on'),
                controller: _date,
                decoration: InputDecoration(labelText: _shiftRequestText(context, 'التاريخ المقترح · YYYY-MM-DD', 'Proposed date · YYYY-MM-DD', 'Date proposée · AAAA-MM-JJ')),
                validator: _validateDate,
              ),
              DropdownButtonFormField<String>(
                key: const ValueKey('shift-request-self-change-kind'),
                initialValue: _kind,
                decoration: InputDecoration(labelText: _shiftRequestText(context, 'نوع التغيير', 'Change type', 'Type de changement')),
                items: [
                  DropdownMenuItem(value: 'work', child: Text(_shiftRequestText(context, 'مناوبة عمل', 'Work shift', 'Service de travail'))),
                  DropdownMenuItem(value: 'rest', child: Text(_shiftRequestText(context, 'يوم راحة', 'Rest day', 'Jour de repos'))),
                ],
                onChanged: (value) => setState(() => _kind = value ?? 'work'),
              ),
              if (_kind == 'work') ...[
                TextFormField(
                  key: const ValueKey('shift-request-schedule-name'),
                  controller: _name,
                  decoration: InputDecoration(labelText: _shiftRequestText(context, 'اسم المناوبة', 'Shift name', 'Nom du service')),
                  validator: (value) => _kind != 'work' || (value?.trim().isNotEmpty ?? false)
                      ? null
                      : _shiftRequestText(context, 'اسم المناوبة مطلوب.', 'Shift name is required.', 'Le nom du service est obligatoire.'),
                ),
                TextFormField(
                  key: const ValueKey('shift-request-start-time'),
                  controller: _start,
                  decoration: InputDecoration(labelText: _shiftRequestText(context, 'من · HH:MM', 'Start · HH:MM', 'Début · HH:MM')),
                  validator: (value) => _kind == 'work' ? _validateTime(value) : null,
                ),
                TextFormField(
                  key: const ValueKey('shift-request-end-time'),
                  controller: _end,
                  decoration: InputDecoration(labelText: _shiftRequestText(context, 'إلى · HH:MM', 'End · HH:MM', 'Fin · HH:MM')),
                  validator: (value) => _kind == 'work' ? _validateTime(value) : null,
                ),
                SwitchListTile(
                  key: const ValueKey('shift-request-ends-next-day'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(_shiftRequestText(context, 'تنتهي في اليوم التالي', 'Ends the next day', 'Se termine le lendemain')),
                  value: _overnight,
                  onChanged: (value) => setState(() => _overnight = value),
                ),
                DropdownButtonFormField<String>(
                  key: const ValueKey('shift-request-break-policy'),
                  initialValue: _breakPolicy,
                  decoration: InputDecoration(labelText: _shiftRequestText(context, 'سياسة الاستراحة', 'Break policy', 'Politique de pause')),
                  items: [
                    DropdownMenuItem(value: 'unpaid', child: Text(_shiftRequestText(context, 'غير مدفوعة', 'Unpaid', 'Non rémunérée'))),
                    DropdownMenuItem(value: 'paid', child: Text(_shiftRequestText(context, 'مدفوعة', 'Paid', 'Rémunérée'))),
                  ],
                  onChanged: (value) => setState(() => _breakPolicy = value ?? 'unpaid'),
                ),
                Text(_shiftRequestText(context, 'اقتراح مناوبة ثابتة ليوم واحد. يتحقق الخادم من الإسناد والتعارض والفترة المفتوحة؛ لا يُعدّل الجدول عند الإرسال.', 'One-day fixed-shift proposal. The server checks assignment, conflicts, and open period; submitting does not change the schedule.', 'Proposition de service fixe pour une journée. Le serveur vérifie l’affectation, les conflits et la période ouverte ; l’envoi ne modifie pas le planning.'), style: Theme.of(context).textTheme.bodySmall),
              ],
              TextFormField(
                key: const ValueKey('shift-request-reason'),
                controller: _reason,
                maxLines: 2,
                decoration: InputDecoration(labelText: _shiftRequestText(context, 'سبب التعديل (مطلوب)', 'Reason for the change (required)', 'Motif du changement (obligatoire)')),
                validator: (value) => value?.trim().isNotEmpty == true
                    ? null
                    : _shiftRequestText(context, 'السبب مطلوب.', 'A reason is required.', 'Un motif est obligatoire.'),
              ),
            ],
          ),
        ),
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(_shiftRequestText(context, 'إلغاء', 'Cancel', 'Annuler'))),
      FilledButton(
        key: const ValueKey('shift-request-self-change-save'),
        onPressed: () {
          if (!_form.currentState!.validate()) return;
          final schedule = _kind == 'work'
              ? <String, Object?>{
                  'name': _name.text.trim(),
                  'type': 'fixed',
                  'start_time': _start.text.trim(),
                  'end_time': _end.text.trim(),
                  'ends_next_day': _overnight,
                  'break_policy': _breakPolicy,
                  'breaks': const [],
                  'grace_minutes': 0,
                  'before_shift_grace_minutes': 0,
                  'after_shift_grace_minutes': 0,
                  'rounding_interval_minutes': 0,
                  'rounding_mode': 'nearest',
                  'minimum_overtime_minutes': 0,
                  'overtime_multipliers': const <String, Object?>{},
                }
              : null;
          Navigator.pop(
            context,
            _SelfChangeDraft(
              effectiveOn: _date.text.trim(),
              overrideKind: _kind,
              schedule: schedule,
              reason: _reason.text.trim(),
            ),
          );
        },
        child: Text(_shiftRequestText(context, 'إرسال الطلب', 'Send request', 'Envoyer la demande')),
      ),
    ],
  );
}

class _SwapDraft {
  const _SwapDraft({required this.effectiveOn, required this.peerEmployeeId});
  final String effectiveOn;
  final String peerEmployeeId;
}

class _SwapDialog extends StatefulWidget {
  const _SwapDialog();

  @override
  State<_SwapDialog> createState() => _SwapDialogState();
}

class _SwapDialogState extends State<_SwapDialog> {
  final _form = GlobalKey<FormState>();
  final _date = TextEditingController();
  final _peer = TextEditingController();

  @override
  void dispose() {
    _date.dispose();
    _peer.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(_shiftRequestText(context, 'طلب تبديل مناوبة', 'Request a shift swap', 'Demander un échange de service')),
    content: Form(
      key: _form,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextFormField(
            key: const ValueKey('shift-swap-effective-on'),
            controller: _date,
            decoration: InputDecoration(labelText: _shiftRequestText(context, 'التاريخ المقترح · YYYY-MM-DD', 'Proposed date · YYYY-MM-DD', 'Date proposée · AAAA-MM-JJ')),
            validator: (value) => _validShiftRequestDate(value?.trim() ?? '')
                ? null
                : _shiftRequestText(context, 'أدخل تاريخاً صالحاً.', 'Enter a valid date.', 'Saisissez une date valide.'),
          ),
          TextFormField(
            key: const ValueKey('shift-swap-peer-employee-id'),
            controller: _peer,
            textDirection: TextDirection.ltr,
            decoration: InputDecoration(labelText: _shiftRequestText(context, 'UUID الزميل في الشركة نفسها', 'Peer employee UUID in the same company', 'UUID du collègue dans la même entreprise')),
            validator: (value) => _validShiftEmployeeId(value?.trim() ?? '')
                ? null
                : _shiftRequestText(context, 'أدخل UUID صالحاً للزميل.', 'Enter a valid peer UUID.', 'Saisissez un UUID valide pour le collègue.'),
          ),
          Text(_shiftRequestText(context, 'يُرسل الخادم الدعوة للزميل المخول فقط ويتحقق من المناوبتين والنطاقين. لا تُعرض جداول أو بيانات خاصة للزميل.', 'The server sends the invitation only to the designated peer and validates both shifts and scopes. Peer schedules and private data are not shown.', 'Le serveur envoie l’invitation uniquement au collègue désigné et vérifie les deux services et périmètres. Les plannings et données privées du collègue ne sont pas affichés.'), style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(_shiftRequestText(context, 'إلغاء', 'Cancel', 'Annuler'))),
      FilledButton(
        key: const ValueKey('shift-swap-save'),
        onPressed: () {
          if (!_form.currentState!.validate()) return;
          Navigator.pop(
            context,
            _SwapDraft(
              effectiveOn: _date.text.trim(),
              peerEmployeeId: _peer.text.trim(),
            ),
          );
        },
        child: Text(_shiftRequestText(context, 'إرسال الدعوة', 'Send invitation', 'Envoyer l’invitation')),
      ),
    ],
  );
}

class _PeerRejectionDialog extends StatefulWidget {
  const _PeerRejectionDialog();

  @override
  State<_PeerRejectionDialog> createState() => _PeerRejectionDialogState();
}

class _PeerRejectionDialogState extends State<_PeerRejectionDialog> {
  final _form = GlobalKey<FormState>();
  final _reason = TextEditingController();

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(_shiftRequestText(context, 'رفض دعوة التبديل', 'Reject swap invitation', 'Refuser l’invitation d’échange')),
    content: Form(
      key: _form,
      child: TextFormField(
        key: const ValueKey('shift-swap-rejection-reason'),
        controller: _reason,
        minLines: 2,
        maxLines: 4,
        decoration: InputDecoration(labelText: _shiftRequestText(context, 'سبب الرفض (مطلوب)', 'Reason for rejection (required)', 'Motif du refus (obligatoire)')),
        validator: (value) => value?.trim().isNotEmpty == true
            ? null
            : _shiftRequestText(context, 'سبب الرفض مطلوب.', 'A rejection reason is required.', 'Un motif de refus est obligatoire.'),
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(_shiftRequestText(context, 'إلغاء', 'Cancel', 'Annuler'))),
      FilledButton(
        key: const ValueKey('shift-swap-rejection-submit'),
        onPressed: () {
          if (!_form.currentState!.validate()) return;
          Navigator.pop(context, _reason.text.trim());
        },
        child: Text(_shiftRequestText(context, 'تأكيد الرفض', 'Confirm rejection', 'Confirmer le refus')),
      ),
    ],
  );
}
