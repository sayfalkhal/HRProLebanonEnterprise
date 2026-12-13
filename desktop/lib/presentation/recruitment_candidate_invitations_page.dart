import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/providers.dart';
import '../data/branch_record.dart';
import '../data/host_client.dart';
import '../data/recruitment_candidate_invitation_client.dart';
import '../data/recruitment_request_client.dart';

String _invitationText(BuildContext context, String ar, String en, String fr) =>
    switch (Localizations.localeOf(context).languageCode) {
      'ar' => ar,
      'fr' => fr,
      _ => en,
    };

String _invitationError(BuildContext context, Object error) => switch (error) {
  HostError(reason: ApiFailure.unauthorized) => _invitationText(
    context,
    'انتهت الجلسة. سجّل الدخول مجدداً.',
    'Your session ended. Sign in again.',
    'Votre session a expiré. Reconnectez-vous.',
  ),
  HostError(reason: ApiFailure.forbidden) => _invitationText(
    context,
    'الإجراء أو البيانات غير متاحة وفق حالة الطلب أو صلاحياتك. تبقى سجلات الدعوات محفوظة؛ ارجع إلى الطلب وحدّثه قبل المتابعة.',
    'This action or data is unavailable for the current request state or your access. Invitation records remain retained; return to the request and refresh before continuing.',
    'Cette action ou ces données ne sont pas disponibles selon l’état de la demande ou vos droits. Les invitations sont conservées ; revenez à la demande et actualisez-la avant de continuer.',
  ),
  HostError(reason: ApiFailure.conflict) => _invitationText(
    context,
    'لم يُطبّق الإجراء لأن الدعوة أو الطلب ربما تغيّر. بقي السجل محفوظاً؛ ارجع إلى تفاصيل الطلب وحدّثها قبل أي إجراء آخر.',
    'The action was not applied because the invitation or request may have changed. The record remains saved; return to request details and refresh before another action.',
    'L’action n’a pas été appliquée car l’invitation ou la demande a peut-être changé. L’enregistrement est conservé ; revenez aux détails de la demande et actualisez-les avant toute autre action.',
  ),
  _ => _invitationText(
    context,
    'تعذّر تحميل الدعوات أو حفظها.',
    'Invitations could not be loaded or saved.',
    'Impossible de charger ou d’enregistrer les invitations.',
  ),
};

/// Internal F10 invitation management for one already-approved request.
///
/// This page contains no candidate profile inputs. A newly-issued secret is
/// shown once to an authorized HR manager and is never persisted or logged.
/// The parent route should pass the F09 detail loaded for this company/request.
class RecruitmentCandidateInvitationsPage extends ConsumerStatefulWidget {
  const RecruitmentCandidateInvitationsPage({
    super.key,
    required this.company,
    required this.requestDetail,
  });

  final Company company;
  final RecruitmentRequestDetail requestDetail;

  @override
  ConsumerState<RecruitmentCandidateInvitationsPage> createState() =>
      _RecruitmentCandidateInvitationsPageState();
}

class _RecruitmentCandidateInvitationsPageState
    extends ConsumerState<RecruitmentCandidateInvitationsPage> {
  late final RecruitmentCandidateInvitationClient _client;
  CandidateInvitationList? _result;
  bool _loading = true;
  bool _mutating = false;
  bool _requestOrInvitationChanged = false;
  Object? _error;

  String get _requestId => widget.requestDetail.request.id;
  Map<String, dynamic>? get _reservation =>
      widget.requestDetail.headcountReservation;
  String? get _reservationId => _reservation?['reservation_id'] as String?;
  int get _approvedHeadcount =>
      _reservation?['approved_headcount'] as int? ?? 0;
  bool get _requestApproved => widget.requestDetail.request.status == 'approved';
  bool get _canManage =>
      !_requestOrInvitationChanged &&
      _requestApproved &&
      _result?.capabilities['manage'] == true;

  @override
  void initState() {
    super.initState();
    _client = RecruitmentCandidateInvitationClient(ref.read(hostProvider));
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
      _result = null;
    });
    final token = ref.read(sessionProvider);
    if (token == null) {
      setState(() {
        _loading = false;
        _requestOrInvitationChanged = true;
        _result = null;
        _error = const HostError(ApiFailure.unauthorized);
      });
      return;
    }
    try {
      final result = await _client.list(
        token: token,
        company: widget.company.id,
        request: _requestId,
      );
      if (!mounted) return;
      setState(() => _result = result);
    } catch (error) {
      if (mounted) setState(() {
        _error = error;
        if (error is HostError &&
            (error.reason == ApiFailure.forbidden ||
                error.reason == ApiFailure.unauthorized)) {
          _requestOrInvitationChanged = true;
          _result = null;
        }
      });
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _issue() async {
    final reservationId = _reservationId;
    final result = _result;
    if (!_canManage ||
        reservationId == null ||
        _approvedHeadcount < 1 ||
        result == null) {
      return;
    }
    final occupiedOrdinals = result.items
        .where((item) => item.reservationId == reservationId)
        .map((item) => item.seatOrdinal)
        .toSet();
    final available = [
      for (var ordinal = 1; ordinal <= _approvedHeadcount; ordinal++)
        if (!occupiedOrdinals.contains(ordinal)) ordinal,
    ];
    if (available.isEmpty) {
      _showMessage(_invitationText(
        context,
        'لا توجد مقاعد محجوزة متاحة للدعوة.',
        'No uninvited reserved seats are available.',
        'Aucun siège réservé sans invitation n’est disponible.',
      ));
      return;
    }
    final seat = await showDialog<int>(
      context: context,
      builder: (dialogContext) => _SeatSelectionDialog(ordinals: available),
    );
    if (seat == null || !mounted) return;
    final token = ref.read(sessionProvider);
    if (token == null) return;
    setState(() => _mutating = true);
    try {
      final mutation = await _client.issue(
        token: token,
        company: widget.company.id,
        request: _requestId,
        reservationId: reservationId,
        seatOrdinal: seat,
      );
      if (!mounted) return;
      await _showOneTimeReceipt(mutation.oneTimeToken);
      if (!mounted) return;
      await _load();
    } catch (error) {
      if (mounted) _showMessage(_invitationError(context, error));
    } finally {
      if (mounted) setState(() => _mutating = false);
    }
  }

  Future<void> _revoke(CandidateInvitation invitation) async {
    if (!_canManage || invitation.status != 'issued') return;
    final confirmed = await _confirm(
      title: _invitationText(context, 'إلغاء الدعوة؟', 'Revoke invitation?', 'Révoquer l’invitation ?'),
      message: _invitationText(context, 'سيُسجل الإلغاء في سجل التدقيق ولن يُحذف السجل.', 'Revocation is audited; the record will remain archived.', 'La révocation sera auditée ; l’enregistrement restera conservé.'),
    );
    if (!confirmed || !mounted) return;
    await _mutate(
      () => _client.revoke(
        token: ref.read(sessionProvider)!,
        company: widget.company.id,
        request: _requestId,
        invitation: invitation,
      ),
    );
  }

  Future<void> _reissue(CandidateInvitation invitation) async {
    if (!_canManage ||
        !['issued', 'revoked', 'expired'].contains(invitation.status) ||
        invitation.replacementInvitationId != null) {
      return;
    }
    final confirmed = await _confirm(
      title: _invitationText(context, 'إصدار بديل؟', 'Reissue invitation?', 'Réémettre l’invitation ?'),
      message: _invitationText(context, 'سيُبطل الخادم الدعوة السابقة ويصدر بديلاً ذرياً. سيُعرض الرمز الجديد مرة واحدة لمسؤول موارد بشرية مخوّل فقط.', 'The server will invalidate the prior invitation and issue a replacement atomically. The replacement token is shown once only to an authorized HR manager.', 'Le serveur invalidera l’ancienne invitation et en émettra une nouvelle atomiquement. Le jeton de remplacement est affiché une seule fois à un responsable RH autorisé.'),
    );
    if (!confirmed || !mounted) return;
    await _mutate(
      () => _client.reissue(
        token: ref.read(sessionProvider)!,
        company: widget.company.id,
        request: _requestId,
        invitation: invitation,
      ),
    );
  }

  Future<void> _mutate<T>(Future<T> Function() action) async {
    setState(() => _mutating = true);
    try {
      final result = await action();
      if (!mounted) return;
      if (result is CandidateInvitationMutation) {
        await _showOneTimeReceipt(result.oneTimeToken);
        if (!mounted) return;
      } else {
        _showMessage(_invitationText(
          context,
          'تم تحديث حالة الدعوة وتسجيل العملية.',
          'Invitation updated and the action was audited.',
          'Invitation mise à jour et action auditée.',
        ));
      }
      await _load();
    } catch (error) {
      if (!mounted) return;
      if (error is HostError &&
          (error.reason == ApiFailure.conflict ||
              error.reason == ApiFailure.forbidden)) {
        setState(() => _requestOrInvitationChanged = true);
        await _load();
        if (mounted) _showMessage(_invitationError(context, error));
      } else {
        _showMessage(_invitationError(context, error));
      }
    } finally {
      if (mounted) setState(() => _mutating = false);
    }
  }

  Future<void> _showOneTimeReceipt(String? token) async {
    if (token == null) {
      _showMessage(_invitationText(
        context,
        'لا يتوفر الرمز في إعادة المحاولة. أصدر بديلاً عند الحاجة.',
        'The token is unavailable on replay. Reissue the invitation if needed.',
        'Le jeton n’est pas disponible lors d’une répétition. Réémettez l’invitation si nécessaire.',
      ));
      return;
    }
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: Text(_invitationText(
          context,
          'إيصال دعوة لمرة واحدة',
          'One-time invitation receipt',
          'Reçu d’invitation à usage unique',
        )),
        content: SizedBox(
          width: 520,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(_invitationText(
                context,
                'يعرض هذا الرمز مرة واحدة لمسؤول مخوّل. لن يُحفظ أو يُرسل من التطبيق، ولا يوجد رابط مرشح حتى اعتماد البوابة القانونية.',
                'This secret is shown once to an authorized HR manager. The app does not save or send it, and no candidate URL exists while the legal gate is pending.',
                'Ce secret est affiché une seule fois à un responsable RH autorisé. L’application ne le conserve ni ne l’envoie, et aucune URL candidat n’existe tant que le contrôle juridique est en attente.',
              )),
              const SizedBox(height: 12),
              Text(
                token,
                key: const ValueKey('candidate-invitation-one-time-token'),
                style: const TextStyle(fontFamily: 'monospace'),
              ),
            ],
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(_invitationText(context, 'إغلاق', 'Close', 'Fermer')),
          ),
        ],
      ),
    );
  }

  Future<bool> _confirm({required String title, required String message}) async =>
      await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(title),
          content: Text(message),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(_invitationText(context, 'رجوع', 'Back', 'Retour')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: Text(_invitationText(context, 'تأكيد', 'Confirm', 'Confirmer')),
            ),
          ],
        ),
      ) ??
      false;

  void _showMessage(String message) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(_invitationText(
        context,
        'دعوات المرشحين',
        'Candidate invitations',
        'Invitations des candidats',
      )),
      actions: [
        IconButton(
          key: const ValueKey('candidate-invitation-refresh'),
          tooltip: _invitationText(context, 'تحديث', 'Refresh', 'Actualiser'),
          onPressed: _loading || _mutating ? null : _load,
          icon: const Icon(Icons.refresh),
        ),
        if (_canManage)
          IconButton(
            key: const ValueKey('candidate-invitation-issue'),
            tooltip: _invitationText(context, 'دعوة مقعد', 'Invite reserved seat', 'Inviter pour un siège réservé'),
            onPressed: _loading || _mutating ? null : _issue,
            icon: const Icon(Icons.person_add_alt_1),
          ),
      ],
    ),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (_requestOrInvitationChanged)
          Card(
            child: ListTile(
              leading: const Icon(Icons.info_outline),
              title: Text(_invitationText(context, 'الإجراء متوقف مؤقتاً', 'Actions are paused', 'Les actions sont suspendues')),
              subtitle: Text(_invitationText(
                context,
                'لم يتغير سجل الدعوة. قد تكون حالة الطلب أو الدعوة قد تغيّرت؛ ارجع إلى الطلب وحدّث تفاصيله قبل المتابعة.',
                'The invitation record was retained. The request or invitation may have changed; return to the request and refresh its details before continuing.',
                'L’invitation est conservée. La demande ou l’invitation a peut-être changé ; revenez à la demande et actualisez ses détails avant de continuer.',
              )),
              trailing: TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text(_invitationText(context, 'العودة للطلب', 'Back to request', 'Retour à la demande')),
              ),
            ),
          )
        else if (!_requestApproved)
          Card(
            child: ListTile(
              leading: const Icon(Icons.lock_outline),
              title: Text(_invitationText(context, 'تغيّرت حالة الطلب', 'Request is no longer approved', 'La demande n’est plus approuvée')),
              subtitle: Text(_invitationText(
                context,
                'تبقى سجلات الدعوات وحالاتها محفوظة للعرض؛ لا يمكن إصدار دعوات أو تعديلها أو إلغاؤها بعد الإغلاق أو الإلغاء.',
                'Invitation records and statuses remain available for review; issuing, changing, or revoking invitations is blocked after the request is closed or cancelled.',
                'Les invitations et leurs statuts restent consultables ; leur émission, modification ou révocation est bloquée après la clôture ou l’annulation de la demande.',
              )),
            ),
          ),
        _privacyGate(context),
        const SizedBox(height: 12),
        if (!_canManage && _loading == false && _error == null && _requestApproved && !_requestOrInvitationChanged)
          Card(
            child: ListTile(
              leading: const Icon(Icons.lock_outline),
              title: Text(_invitationText(context, 'إجراءات الإدارة غير متاحة', 'Invitation management is unavailable', 'La gestion des invitations n’est pas disponible')),
              subtitle: Text(_invitationText(
                context,
                'يعرض الخادم صلاحيات الدعوات؛ لا تُفترض الصلاحية عند غيابها.',
                'The server supplies invitation capabilities. Missing capability data is treated as no permission.',
                'Le serveur fournit les capacités d’invitation. Une capacité absente est traitée comme une absence de droit.',
              )),
            ),
          ),
        if (_reservationId == null || _approvedHeadcount < 1)
          Card(
            child: ListTile(
              leading: const Icon(Icons.info_outline),
              title: Text(_invitationText(context, 'لا يوجد حجز مقاعد معتمد', 'No approved seat reservation', 'Aucune réservation de sièges approuvée')),
              subtitle: Text(_invitationText(context, 'اربط صفحة الدعوات بإيصال الحجز المعتمد من طلب التوظيف.', 'Open this page from a request with its approved reservation receipt.', 'Ouvrez cette page depuis une demande avec son reçu de réservation approuvé.')),
            ),
          ),
        const SizedBox(height: 8),
        Text(
          _invitationText(context, 'سجل الدعوات', 'Invitation history', 'Historique des invitations'),
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 8),
        _body(context),
      ],
    ),
  );

  Widget _privacyGate(BuildContext context) => Card(
    color: Theme.of(context).colorScheme.surfaceContainerHighest,
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            const Icon(Icons.privacy_tip_outlined),
            const SizedBox(width: 8),
            Expanded(child: Text(
              _invitationText(context, 'الخصوصية والموافقة', 'Privacy and consent', 'Confidentialité et consentement'),
              style: Theme.of(context).textTheme.titleMedium,
            )),
          ]),
          const SizedBox(height: 8),
          Text(_invitationText(context, 'المتحكم: بانتظار اعتماد المالك', 'Controller: pending owner approval', 'Responsable du traitement : approbation du propriétaire en attente')),
          Text(_invitationText(context, 'الغرض: بانتظار اعتماد المالك', 'Purpose: pending owner approval', 'Finalité : approbation du propriétaire en attente')),
          Text(_invitationText(context, 'مرجع نص الموافقة وإصداره: غير مضبوط', 'Consent text reference and version: not configured', 'Référence et version du texte de consentement : non configurées')),
          const SizedBox(height: 8),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Icon(Icons.block, size: 20),
            const SizedBox(width: 8),
            Expanded(child: Text(
              _invitationText(
                context,
                'التحقق من الهوية وإرسال ملف المرشح متوقفان حتى اكتمال مخطط الهوية وسجل الموافقة في T080 واعتماد المتحكم والغرض ونص الموافقة وإصداره. لا تُجمع بيانات شخصية في هذه الصفحة.',
                'Identity verification and candidate profile submission remain disabled until the T080 identity schema and consent ledger are complete and the controller, purpose, consent text, and version are approved. This page collects no candidate personal data.',
                'La vérification d’identité et la soumission du profil candidat restent désactivées jusqu’à l’achèvement du schéma d’identité et du registre de consentement T080, ainsi qu’à l’approbation du responsable, de la finalité, du texte de consentement et de sa version. Cette page ne collecte aucune donnée personnelle.',
              ),
            )),
          ]),
          const SizedBox(height: 8),
          Tooltip(
            message: _invitationText(context, 'إرسال ملف المرشح متوقف حتى اعتماد المالك', 'Candidate profile submission remains disabled pending owner approval.', 'La soumission du profil candidat reste désactivée en attendant l’approbation du propriétaire.'),
            child: FilledButton.icon(
              key: const ValueKey('candidate-profile-submit-disabled'),
              onPressed: null,
              icon: const Icon(Icons.lock_outline),
              label: Text(_invitationText(context, 'إرسال ملف المرشح — متوقف', 'Submit candidate profile — disabled', 'Soumettre le profil candidat — désactivé')),
            ),
          ),
        ],
      ),
    ),
  );

  Widget _body(BuildContext context) {
    if (_loading && _result == null) {
      return const Padding(
        padding: EdgeInsets.all(32),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (_error != null && _result == null) {
      return Card(
        child: ListTile(
          leading: const Icon(Icons.error_outline),
          title: Text(_invitationError(context, _error!)),
          trailing: TextButton(
            onPressed: _load,
            child: Text(_invitationText(context, 'إعادة المحاولة', 'Retry', 'Réessayer')),
          ),
        ),
      );
    }
    final items = _result?.items ?? const <CandidateInvitation>[];
    if (items.isEmpty) {
      return Card(
        child: ListTile(
          leading: const Icon(Icons.inbox_outlined),
          title: Text(_invitationText(context, 'لا توجد دعوات لهذا الطلب.', 'No invitations for this request.', 'Aucune invitation pour cette demande.')),
        ),
      );
    }
    return Column(
      children: [
        if (_error != null)
          Card(
            child: ListTile(
              leading: const Icon(Icons.error_outline),
              title: Text(_invitationError(context, _error!)),
              trailing: TextButton(
                onPressed: _loading || _mutating ? null : _load,
                child: Text(_invitationText(context, 'إعادة المحاولة', 'Retry', 'Réessayer')),
              ),
            ),
          ),
        for (final invitation in items)
          Card(
            child: ListTile(
              key: ValueKey('candidate-invitation-${invitation.id}'),
              leading: Icon(_statusIcon(invitation.status)),
              title: Text(_invitationText(
                context,
                'المقعد ${invitation.seatOrdinal} · ${invitation.status}',
                'Seat ${invitation.seatOrdinal} · ${invitation.status}',
                'Siège ${invitation.seatOrdinal} · ${invitation.status}',
              )),
              subtitle: Text(_invitationText(
                context,
                'انتهاء الصلاحية: ${_date(invitation.expiresAt)} · الإصدار ${invitation.version}',
                'Expires: ${_date(invitation.expiresAt)} · version ${invitation.version}',
                'Expiration : ${_date(invitation.expiresAt)} · version ${invitation.version}',
              )),
              trailing: Wrap(spacing: 4, children: [
                IconButton(
                  key: ValueKey('candidate-invitation-details-${invitation.id}'),
                  tooltip: _invitationText(context, 'التفاصيل', 'Details', 'Détails'),
                  onPressed: () => _showDetails(invitation),
                  icon: const Icon(Icons.info_outline),
                ),
                if (_canManage && invitation.status == 'issued')
                  IconButton(
                    key: ValueKey('candidate-invitation-revoke-${invitation.id}'),
                    tooltip: _invitationText(context, 'إلغاء', 'Revoke', 'Révoquer'),
                    onPressed: _mutating ? null : () => _revoke(invitation),
                    icon: const Icon(Icons.block),
                  ),
                if (_canManage &&
                    ['issued', 'revoked', 'expired'].contains(invitation.status) &&
                    invitation.replacementInvitationId == null)
                  IconButton(
                    key: ValueKey('candidate-invitation-reissue-${invitation.id}'),
                    tooltip: _invitationText(context, 'إصدار بديل', 'Reissue', 'Réémettre'),
                    onPressed: _mutating ? null : () => _reissue(invitation),
                    icon: const Icon(Icons.refresh),
                  ),
              ]),
            ),
          ),
      ],
    );
  }

  void _showDetails(CandidateInvitation invitation) {
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(_invitationText(context, 'تفاصيل الدعوة', 'Invitation details', 'Détails de l’invitation')),
        content: SelectableText(
          'Invitation ID: ${invitation.id}\n'
          'Request ID: ${invitation.requestId}\n'
          'Reservation ID: ${invitation.reservationId}\n'
          'Seat ordinal: ${invitation.seatOrdinal}\n'
          'Status: ${invitation.status}\n'
          'Created: ${_date(invitation.createdAt)}\n'
          'Expires: ${_date(invitation.expiresAt)}\n'
          'Version: ${invitation.version}'
          '${invitation.revokedAt == null ? '' : '\\nRevoked: ${_date(invitation.revokedAt!)}'}'
          '${invitation.consumedAt == null ? '' : '\\nConsumed: ${_date(invitation.consumedAt!)}'}'
          '${invitation.replacementInvitationId == null ? '' : '\\nReplacement ID: ${invitation.replacementInvitationId}'}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(_invitationText(context, 'إغلاق', 'Close', 'Fermer')),
          ),
        ],
      ),
    );
  }

  String _date(String value) {
    if (value.isEmpty) return '—';
    final parsed = DateTime.tryParse(value);
    if (parsed == null) return '—';
    return parsed.toLocal().toString();
  }

  IconData _statusIcon(String status) => switch (status) {
    'issued' => Icons.mail_outline,
    'consumed' => Icons.verified_outlined,
    'revoked' => Icons.block,
    'expired' => Icons.schedule,
    _ => Icons.help_outline,
  };
}

class _SeatSelectionDialog extends StatefulWidget {
  const _SeatSelectionDialog({required this.ordinals});
  final List<int> ordinals;

  @override
  State<_SeatSelectionDialog> createState() => _SeatSelectionDialogState();
}

class _SeatSelectionDialogState extends State<_SeatSelectionDialog> {
  int? _selected;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(_invitationText(context, 'اختيار مقعد محجوز', 'Choose reserved seat', 'Choisir un siège réservé')),
    content: DropdownButtonFormField<int>(
      decoration: InputDecoration(
        labelText: _invitationText(context, 'رقم المقعد', 'Seat ordinal', 'Numéro du siège'),
      ),
      items: [
        for (final ordinal in widget.ordinals)
          DropdownMenuItem(value: ordinal, child: Text('$ordinal')),
      ],
      onChanged: (value) => setState(() => _selected = value),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(_invitationText(context, 'إلغاء', 'Cancel', 'Annuler')),
      ),
      FilledButton(
        onPressed: _selected == null ? null : () => Navigator.pop(context, _selected),
        child: Text(_invitationText(context, 'دعوة', 'Invite', 'Inviter')),
      ),
    ],
  );
}
