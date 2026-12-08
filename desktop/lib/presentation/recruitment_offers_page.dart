import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/providers.dart';
import '../data/branch_record.dart';
import '../data/host_client.dart';
import '../data/recruitment_offer_client.dart';

String _offerText(BuildContext context, String ar, String en, String fr) =>
    switch (Localizations.localeOf(context).languageCode) {
      'ar' => ar,
      'fr' => fr,
      _ => en,
    };

String _offerStatus(BuildContext context, String status) => switch (status) {
  'draft' => _offerText(context, 'مسودة', 'Draft', 'Brouillon'),
  'pending_approval' => _offerText(context, 'بانتظار اعتماد الإدارة', 'Pending management approval', 'En attente de l’approbation'),
  'approved' => _offerText(context, 'معتمد داخلياً', 'Internally approved', 'Approuvé en interne'),
  'accepted' => _offerText(context, 'مقبول', 'Accepted', 'Acceptée'),
  'actual_start_confirmed' => _offerText(context, 'تم تأكيد المباشرة', 'Start confirmed', 'Début confirmé'),
  _ => status,
};

String _offerError(BuildContext context, Object error) => switch (error) {
  HostError(reason: ApiFailure.unauthorized) => _offerText(context, 'انتهت الجلسة. سجّل الدخول مجدداً.', 'Your session ended. Sign in again.', 'Votre session a expiré. Reconnectez-vous.'),
  HostError(reason: ApiFailure.forbidden) => _offerText(context, 'هذا الإجراء غير متاح وفق حالة الطلب أو صلاحياتك. بقي سجل العرض كما هو؛ حدّث القائمة قبل المتابعة.', 'This action is unavailable for the current request state or your access. The offer record remains unchanged; refresh the list before continuing.', 'Cette action n’est pas disponible selon l’état de la demande ou vos droits. L’offre reste inchangée ; actualisez la liste avant de continuer.'),
  HostError(reason: ApiFailure.conflict) => _offerText(context, 'لم يُطبّق الإجراء لأن العرض أو الطلب ربما تغيّر. بقيت سجلات العروض وحالاتها كما هي؛ حدّث القائمة قبل المتابعة.', 'The action was not applied because the offer or request may have changed. Offer records and statuses remain unchanged; refresh the list before continuing.', 'L’action n’a pas été appliquée car l’offre ou la demande a peut-être changé. Les offres et leurs statuts restent inchangés ; actualisez la liste avant de continuer.'),
  _ => _offerText(context, 'تعذّر تحميل العروض أو حفظها.', 'Offers could not be loaded or saved.', 'Impossible de charger ou d’enregistrer les offres.'),
};

/// F12 internal offer workspace. Supply the company and a readable F09 request ID.
///
/// The request status comes from the already-loaded F09 detail DTO.
class RecruitmentOffersPage extends ConsumerStatefulWidget {
  const RecruitmentOffersPage({
    super.key,
    required this.company,
    required this.requestId,
    this.parentRequestStatus = 'unknown',
  });

  final Company company;
  final String requestId;
  final String parentRequestStatus;

  @override
  ConsumerState<RecruitmentOffersPage> createState() =>
      _RecruitmentOffersPageState();
}

class _RecruitmentOffersPageState extends ConsumerState<RecruitmentOffersPage> {
  List<RecruitmentOffer> _offers = const [];
  Map<String, dynamic> _capabilities = const {};
  bool _loading = true;
  bool _saving = false;
  bool _mutationsBlocked = false;
  Object? _error;

  bool get _parentApproved => widget.parentRequestStatus == 'approved';
  bool get _canManage =>
      _parentApproved &&
      !_mutationsBlocked &&
      _capabilities['can_manage'] == true;
  bool _canApprove(RecruitmentOffer offer) =>
      _parentApproved &&
      !_mutationsBlocked &&
      offer.json['can_approve'] == true;
  bool get _hasAnyApprovalAction =>
      _offers.any((offer) => _canApprove(offer));
  bool get _canConfirmActualStart =>
      _parentApproved &&
      !_mutationsBlocked &&
      _capabilities['can_confirm_actual_start'] == true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
      _offers = const [];
      _capabilities = const {};
    });
    final token = ref.read(sessionProvider);
    if (token == null) {
      if (mounted) setState(() {
        _loading = false;
        _mutationsBlocked = true;
        _offers = const [];
        _capabilities = const {};
        _error = const HostError(ApiFailure.unauthorized);
      });
      return;
    }
    try {
      final result = await RecruitmentOfferClient(ref.read(hostProvider)).list(
        token: token,
        companyId: widget.company.id,
        requestId: widget.requestId,
      );
      if (mounted) setState(() {
        _offers = result.offers;
        _capabilities = result.capabilities;
      });
    } catch (error) {
      if (mounted) setState(() {
        _error = error;
        if (error is HostError &&
            (error.reason == ApiFailure.forbidden ||
                error.reason == ApiFailure.unauthorized)) {
          _mutationsBlocked = true;
          _offers = const [];
          _capabilities = const {};
        }
      });
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  bool _requiresCapabilityRefresh(Object error) =>
      error is HostError &&
      (error.reason == ApiFailure.forbidden ||
          error.reason == ApiFailure.conflict);

  Future<void> _recoverAfterMutationError(Object error) async {
    if (_requiresCapabilityRefresh(error) && mounted) {
      setState(() {
        _mutationsBlocked = true;
        _capabilities = const {};
      });
    }
    _showError(error);
    if (_requiresCapabilityRefresh(error) && mounted) await _load();
  }

  Future<void> _create() async {
    if (!_canManage) return;
    final values = await showDialog<_OfferFields>(
      context: context,
      builder: (_) => const _OfferForm(),
    );
    if (values == null || !mounted) return;
    final token = ref.read(sessionProvider);
    if (token == null) return;
    setState(() => _saving = true);
    try {
      await RecruitmentOfferClient(ref.read(hostProvider)).create(
        token: token,
        companyId: widget.company.id,
        requestId: widget.requestId,
        invitationId: values.invitationId,
        salaryAmount: values.salaryAmount,
        salaryCurrency: values.currency,
        payPeriod: values.period,
        expectedStartDate: values.expectedStartDate,
        expiresAt: values.expiresAt,
      );
      await _load();
    } catch (error) {
      if (mounted) await _recoverAfterMutationError(error);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _edit(RecruitmentOffer offer) async {
    if (!_canManage) return;
    final values = await showDialog<_OfferFields>(
      context: context,
      builder: (_) => _OfferForm(offer: offer),
    );
    if (values == null || !mounted) return;
    await _mutate(() async {
      final token = ref.read(sessionProvider);
      if (token == null) throw const HostError(ApiFailure.unauthorized);
      await RecruitmentOfferClient(ref.read(hostProvider)).updateDraft(
        token: token,
        companyId: widget.company.id,
        requestId: widget.requestId,
        offer: offer,
        salaryAmount: values.salaryAmount,
        salaryCurrency: values.currency,
        payPeriod: values.period,
        expectedStartDate: values.expectedStartDate,
        expiresAt: values.expiresAt,
      );
    });
  }

  Future<void> _transition(RecruitmentOffer offer, String action) async {
    final approving = action == 'approve';
    if (approving ? !_canApprove(offer) : !_canManage) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(_offerText(dialogContext,
          approving ? 'اعتماد العرض داخلياً؟' : 'إرسال للموافقة الداخلية؟',
          approving ? 'Approve internally?' : 'Submit for internal approval?',
          approving ? 'Approuver en interne ?' : 'Soumettre pour approbation interne ?',
        )),
        content: Text(_offerText(dialogContext,
          'هذا الإجراء داخلي فقط. لن يُرسل العرض إلى المرشح ولن ينشئ وثيقة أو توقيعاً قانونياً.',
          'This is an internal action only. It will not send an offer to the candidate or create a legal document or signature.',
          'Cette action est interne. Elle n’envoie pas l’offre au candidat et ne crée aucun document ou signature juridique.',
        )),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(_offerText(dialogContext, 'إلغاء', 'Cancel', 'Annuler'))),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(_offerText(dialogContext,
              approving ? 'اعتماد داخلي' : 'إرسال للمراجعة الداخلية',
              approving ? 'Approve internally' : 'Submit internally',
              approving ? 'Approuver en interne' : 'Soumettre en interne',
            ))),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _mutate(() async {
      final token = ref.read(sessionProvider);
      if (token == null) throw const HostError(ApiFailure.unauthorized);
      final client = RecruitmentOfferClient(ref.read(hostProvider));
      if (approving) {
        await client.approve(token: token, companyId: widget.company.id,
          requestId: widget.requestId, offer: offer);
      } else {
        await client.submit(token: token, companyId: widget.company.id,
          requestId: widget.requestId, offer: offer);
      }
    });
  }

  Future<void> _confirmStart(RecruitmentOffer offer) async {
    if (!_canConfirmActualStart) return;
    final values = await showDialog<({String employeeId, String date})>(
      context: context,
      builder: (_) => _ActualStartForm(),
    );
    if (values == null || !mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(_offerText(dialogContext, 'تأكيد المباشرة الفعلية', 'Confirm actual start', 'Confirmer le début réel')),
        content: Text(_offerText(dialogContext,
          'سيُتحقق الخادم من صلاحيتك، ومن ارتباط الموظف بالشركة نفسها، ومن أن العرض مقبول. سيُسجل تاريخ المباشرة الفعلي ولن يُنشأ راتب تلقائياً.',
          'The server will verify your HR authorization, that the employee belongs to this company, and that the offer is accepted. This records the actual start date and does not create payroll.',
          'Le serveur vérifiera votre autorisation RH, l’appartenance de l’employé à cette société et l’acceptation de l’offre. Cela enregistre la date réelle sans créer de paie.',
        )),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(_offerText(dialogContext, 'إلغاء', 'Cancel', 'Annuler'))),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(_offerText(dialogContext, 'تأكيد المباشرة', 'Confirm start', 'Confirmer le début'))),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _mutate(() async {
      final token = ref.read(sessionProvider);
      if (token == null) throw const HostError(ApiFailure.unauthorized);
      await RecruitmentOfferClient(ref.read(hostProvider)).confirmActualStart(
        token: token,
        companyId: widget.company.id,
        requestId: widget.requestId,
        offer: offer,
        employeeId: values.employeeId,
        actualStartDate: values.date,
      );
    });
  }

  Future<void> _mutate(Future<void> Function() action) async {
    setState(() => _saving = true);
    try {
      await action();
      await _load();
    } catch (error) {
      if (mounted) await _recoverAfterMutationError(error);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _showError(Object error) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(_offerError(context, error))),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(_offerText(context, 'العروض الداخلية', 'Internal offers', 'Offres internes')),
      actions: [
        IconButton(
          tooltip: _offerText(context, 'تحديث', 'Refresh', 'Actualiser'),
          onPressed: _loading || _saving ? null : _load,
          icon: const Icon(Icons.refresh),
        ),
        if (_canManage)
          IconButton(
          tooltip: _offerText(context, 'عرض داخلي جديد', 'New internal offer', 'Nouvelle offre interne'),
          onPressed: _loading || _saving ? null : _create,
          icon: const Icon(Icons.add),
        ),
      ],
    ),
    body: _loading && _offers.isEmpty
        ? const Center(child: CircularProgressIndicator())
        : ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (_mutationsBlocked)
                Card(
                  child: ListTile(
                    leading: const Icon(Icons.lock_outline),
                    title: Text(_offerText(context, 'الإجراءات متوقفة مؤقتاً', 'Offer actions are paused', 'Les actions sur l’offre sont suspendues')),
                    subtitle: Text(_offerText(
                      context,
                      'لم يُطبّق الإجراء؛ قد تكون حالة الطلب أو الصلاحية قد تغيّرت. حُفظت العروض وحالاتها، وأوقفت التعديلات حتى تعود إلى تفاصيل الطلب وتحدّثها.',
                      'The action was not applied; the request state or access may have changed. Offer records and statuses are retained. Mutations are paused until you return to request details and refresh.',
                      'L’action n’a pas été appliquée ; l’état de la demande ou vos droits ont peut-être changé. Les offres et leurs statuts sont conservés. Les modifications sont suspendues jusqu’au retour aux détails de la demande et à leur actualisation.',
                    )),
                    trailing: TextButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: Text(_offerText(context, 'العودة للطلب', 'Back to request', 'Retour à la demande')),
                    ),
                  ),
                )
              else if (!_parentApproved)
                Card(
                  child: ListTile(
                    leading: const Icon(Icons.lock_outline),
                    title: Text(_offerText(context, 'حالة الطلب لا تسمح بإجراءات العروض', 'Request state blocks offer actions', 'L’état de la demande bloque les actions sur l’offre')),
                    subtitle: Text(_offerText(
                      context,
                      'لا يمكن إنشاء عرض أو تعديله أو إرساله أو اعتماده أو تأكيد المباشرة. تبقى سجلات العروض وحالاتها محفوظة للعرض.',
                      'Offers cannot be created, changed, submitted, approved, or used to confirm a start. Existing offer records and statuses remain available for review.',
                      'Les offres ne peuvent pas être créées, modifiées, soumises, approuvées ou utilisées pour confirmer une prise de poste. Les offres et leurs statuts restent consultables.',
                    )),
                  ),
                )
              else if (!_canManage && !_hasAnyApprovalAction && !_canConfirmActualStart)
                Card(
                  child: ListTile(
                    leading: const Icon(Icons.info_outline),
                    title: Text(_offerText(context, 'الإجراءات غير متاحة', 'Offer actions are unavailable', 'Les actions sur l’offre ne sont pas disponibles')),
                    subtitle: Text(_offerText(
                      context,
                      'قد تمنع صلاحياتك الحالية هذه الإجراءات. تبقى سجلات العروض وحالاتها محفوظة؛ حدّث القائمة قبل المتابعة.',
                      'Your current access may block these actions. Offer records and statuses remain available; refresh the list before continuing.',
                      'Vos droits actuels peuvent bloquer ces actions. Les offres et leurs statuts restent disponibles ; actualisez la liste avant de continuer.',
                    )),
                  ),
                ),
              if (_error != null)
                Card(
                  child: ListTile(
                    leading: const Icon(Icons.error_outline),
                    title: Text(_offerError(context, _error!), textAlign: TextAlign.start),
                    trailing: TextButton(
                      onPressed: _loading || _saving ? null : _load,
                      child: Text(_offerText(context, 'إعادة المحاولة', 'Retry', 'Réessayer')),
                    ),
                  ),
                ),
              if (_offers.isEmpty && _error == null)
                Center(child: Text(_offerText(context,
                    'لا توجد عروض داخلية لهذا الطلب.',
                    'No internal offers for this request.',
                    'Aucune offre interne pour cette demande.'))),
              for (final offer in _offers) _offerCard(offer),
            ],
          ),
  );

  Widget _offerCard(RecruitmentOffer offer) => Card(
    key: ValueKey('recruitment-offer-' + offer.id),
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(_offerText(context, 'المقعد ', 'Seat ', 'Poste ') + offer.seatOrdinal.toString(),
                style: Theme.of(context).textTheme.titleMedium),
              Chip(label: Text(_offerStatus(context, offer.status))),
              Text(offer.salaryAmount + ' ' + offer.salaryCurrency + ' / ' +
                _periodLabel(context, offer.payPeriod)),
            ],
          ),
          const SizedBox(height: 8),
          Text(_offerText(context, 'المباشرة المتوقعة: ', 'Expected start: ', 'Début prévu : ') +
            (offer.expectedStartDate ?? '—')),
          Text(_offerText(context, 'الصلاحية حتى: ', 'Expires: ', 'Expire le : ') +
            (offer.expiresAt ?? '—')),
          if (offer.actualStartDate != null)
            Text(_offerText(context, 'المباشرة الفعلية: ', 'Actual start: ', 'Début réel : ') +
              offer.actualStartDate!),
          if (offer.employeeId != null)
            Text(_offerText(context, 'معرّف الموظف المرتبط: ', 'Linked employee ID: ', 'ID de l’employé lié : ') +
              offer.employeeId!),
          if (offer.status == 'approved')
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_offerText(context,
                'اعتماد داخلي فقط. الإرسال والقبول والتوقيع القانوني معطلة بانتظار اعتماد المالك.',
                'Internal approval only. Sending, candidate acceptance, and legal signature remain disabled pending owner approval.',
                'Approbation interne uniquement. Envoi, acceptation par le candidat et signature juridique désactivés en attente de l’accord du propriétaire.',
              )),
            ),
          if (offer.status == 'accepted')
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_offerText(context,
                'قبول العرض مسجل من مسار مخول. لا يُعد القبول وحده إثباتاً للمباشرة.',
                'Acceptance is recorded by an authorized workflow. Acceptance alone does not confirm that work has started.',
                'L’acceptation est enregistrée par un flux autorisé. Elle ne confirme pas à elle seule le début du travail.',
              )),
            ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (offer.status == 'draft' && _canManage)
                OutlinedButton(
                  onPressed: _saving ? null : () => _edit(offer),
                  child: Text(_offerText(context, 'تعديل الشروط المقترحة', 'Edit proposed terms', 'Modifier les conditions proposées')),
                ),
              if (offer.status == 'draft' && _canManage)
                FilledButton(
                  onPressed: _saving ? null : () => _transition(offer, 'submit'),
                  child: Text(_offerText(context, 'إرسال للاعتماد الداخلي', 'Submit for internal approval', 'Soumettre pour approbation interne')),
                ),
              if (offer.status == 'pending_approval' && _canApprove(offer))
                FilledButton(
                  onPressed: _saving ? null : () => _transition(offer, 'approve'),
                  child: Text(_offerText(context, 'اعتماد الإدارة', 'Management approval', 'Approbation de la direction')),
                ),
              if (offer.status == 'approved' && _canManage)
                OutlinedButton(
                  onPressed: _saving ? null : () => _edit(offer),
                  child: Text(_offerText(context, 'تعديل (يعيد طلب الاعتماد)', 'Edit (resets approval)', 'Modifier (réinitialise l’approbation)')),
                ),
              if (offer.status == 'accepted' && _canConfirmActualStart)
                FilledButton(
                  onPressed: _saving ? null : () => _confirmStart(offer),
                  child: Text(_offerText(context, 'تأكيد المباشرة الفعلية', 'Confirm actual start', 'Confirmer le début réel')),
                ),
            ],
          ),
        ],
      ),
    ),
  );

  String _periodLabel(BuildContext context, String period) => switch (period) {
    'monthly' => _offerText(context, 'شهري', 'Monthly', 'Mensuel'),
    'daily' => _offerText(context, 'يومي', 'Daily', 'Journalier'),
    'hourly' => _offerText(context, 'بالساعة', 'Hourly', 'Horaire'),
    _ => period,
  };
}

class _OfferFields {
  const _OfferFields({
    required this.invitationId,
    required this.salaryAmount,
    required this.currency,
    required this.period,
    required this.expectedStartDate,
    required this.expiresAt,
  });
  final String invitationId, salaryAmount, currency, period;
  final String expectedStartDate, expiresAt;
}

class _OfferForm extends StatefulWidget {
  const _OfferForm({this.offer});
  final RecruitmentOffer? offer;

  @override
  State<_OfferForm> createState() => _OfferFormState();
}

class _OfferFormState extends State<_OfferForm> {
  final _key = GlobalKey<FormState>();
  late final TextEditingController _invitation;
  late final TextEditingController _amount;
  late String _currency;
  late String _period;
  late DateTime _expected;
  late DateTime _expiry;
  bool get _editing => widget.offer != null;

  @override
  void initState() {
    super.initState();
    _invitation = TextEditingController(text: widget.offer?.invitationId ?? '');
    _amount = TextEditingController(text: widget.offer?.salaryAmount ?? '');
    _currency = widget.offer?.salaryCurrency ?? 'USD';
    _period = widget.offer?.payPeriod ?? 'monthly';
    _expected = DateTime.tryParse(widget.offer?.expectedStartDate ?? '') ??
        DateTime.now().add(const Duration(days: 30));
    _expiry = DateTime.tryParse(widget.offer?.expiresAt ?? '') ??
        DateTime.now().add(const Duration(days: 14));
  }

  @override
  void dispose() {
    _invitation.dispose();
    _amount.dispose();
    super.dispose();
  }

  Future<DateTime?> _pickDate(DateTime initial) => showDatePicker(
    context: context,
    initialDate: initial,
    firstDate: DateTime.now().subtract(const Duration(days: 3650)),
    lastDate: DateTime.now().add(const Duration(days: 3650)),
  );

  String _date(DateTime value) =>
      value.year.toString().padLeft(4, '0') + '-' +
      value.month.toString().padLeft(2, '0') + '-' +
      value.day.toString().padLeft(2, '0');

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(_offerText(context,
      _editing ? 'تعديل الشروط المقترحة' : 'إعداد عرض داخلي',
      _editing ? 'Edit proposed terms' : 'Prepare internal offer',
      _editing ? 'Modifier les conditions proposées' : 'Préparer une offre interne',
    )),
    content: SizedBox(
      width: 460,
      child: Form(
        key: _key,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!_editing) TextFormField(
                controller: _invitation,
                decoration: InputDecoration(
                  labelText: _offerText(context, 'معرّف دعوة مستهلكة', 'Consumed invitation ID', 'ID d’invitation consommée'),
                  helperText: _offerText(context,
                    'يقبل الخادم الدعوات المستهلكة فقط. إدخال الدعوة أو إرسال العرض للمرشح غير متاح هنا.',
                    'The server accepts consumed invitations only. This screen cannot issue invitations or send an offer to a candidate.',
                    'Le serveur accepte uniquement les invitations consommées. Cet écran ne peut pas créer d’invitation ni envoyer une offre.',
                  ),
                ),
                validator: (value) => RegExp(r'^[0-9a-fA-F-]{36}$').hasMatch(value?.trim() ?? '')
                    ? null
                    : _offerText(context, 'أدخل معرّف UUID صالحاً.', 'Enter a valid UUID.', 'Saisissez un UUID valide.'),
              ),
              TextFormField(
                controller: _amount,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: _offerText(context, 'الراتب المقترح', 'Proposed salary', 'Salaire proposé'),
                  helperText: _offerText(context, 'المبلغ المقترح كما أُدخل؛ لا تحويل عملة ولا إنشاء رواتب.', 'Proposed amount as entered; no FX conversion or payroll generation.', 'Montant proposé tel que saisi ; sans conversion ni génération de paie.'),
                ),
                validator: (value) => RegExp(r'^(0|[1-9][0-9]{0,15})(\.[0-9]{1,4})?$').hasMatch(value?.trim() ?? '')
                    ? null
                    : _offerText(context, 'استخدم مبلغاً عشرياً حتى 4 خانات دون تقريب.', 'Enter a decimal amount with up to 4 places; no rounding.', 'Saisissez un montant décimal jusqu’à 4 décimales, sans arrondi.'),
              ),
              DropdownButtonFormField<String>(
                initialValue: _currency,
                decoration: InputDecoration(labelText: _offerText(context, 'العملة', 'Currency', 'Devise')),
                items: const [
                  DropdownMenuItem(value: 'USD', child: Text('USD')),
                  DropdownMenuItem(value: 'LBP', child: Text('LBP')),
                ],
                onChanged: (value) { if (value != null) setState(() => _currency = value); },
              ),
              DropdownButtonFormField<String>(
                initialValue: _period,
                decoration: InputDecoration(labelText: _offerText(context, 'فترة الراتب', 'Pay period', 'Période de paie')),
                items: [
                  DropdownMenuItem(value: 'monthly', child: Text(_offerText(context, 'شهري', 'Monthly', 'Mensuel'))),
                  DropdownMenuItem(value: 'daily', child: Text(_offerText(context, 'يومي', 'Daily', 'Journalier'))),
                  DropdownMenuItem(value: 'hourly', child: Text(_offerText(context, 'بالساعة', 'Hourly', 'Horaire'))),
                ],
                onChanged: (value) { if (value != null) setState(() => _period = value); },
              ),
              ListTile(
                title: Text(_offerText(context, 'تاريخ المباشرة المتوقع', 'Expected start date', 'Date de début prévue')),
                subtitle: Text(_date(_expected)),
                trailing: IconButton(icon: const Icon(Icons.calendar_month),
                  onPressed: () async {
                    final value = await _pickDate(_expected);
                    if (value != null) setState(() => _expected = value);
                  }),
              ),
              ListTile(
                title: Text(_offerText(context, 'تاريخ انتهاء الصلاحية', 'Expiry date', 'Date d’expiration')),
                subtitle: Text(_date(_expiry)),
                trailing: IconButton(icon: const Icon(Icons.event),
                  onPressed: () async {
                    final value = await _pickDate(_expiry);
                    if (value != null) setState(() => _expiry = value);
                  }),
              ),
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(_offerText(context,
                  'هذا سجل داخلي لا يمثل عرضاً قانونياً. القالب والشروط والتوقيع والإرسال والقبول معطلة بانتظار اعتماد المالك.',
                  'This is an internal record, not a legal offer. The template, legal terms, signature, delivery, and candidate acceptance remain disabled pending owner approval.',
                  'Ce dossier interne n’est pas une offre juridique. Modèle, conditions légales, signature, envoi et acceptation restent désactivés en attente de l’accord du propriétaire.',
                )),
              ),
            ],
          ),
        ),
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context),
        child: Text(_offerText(context, 'إلغاء', 'Cancel', 'Annuler'))),
      FilledButton(
        onPressed: () {
          if (!_key.currentState!.validate()) return;
          if (!_expiry.isAfter(DateTime.now())) {
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(
              _offerText(context, 'يجب أن يكون تاريخ الانتهاء في المستقبل.', 'Expiry must be in the future.', 'La date d’expiration doit être future.'),
            )));
            return;
          }
          Navigator.pop(context, _OfferFields(
            invitationId: _invitation.text.trim(),
            salaryAmount: _amount.text.trim(),
            currency: _currency,
            period: _period,
            expectedStartDate: _date(_expected),
            expiresAt: DateTime.utc(_expiry.year, _expiry.month, _expiry.day, 23, 59, 59).toIso8601String(),
          ));
        },
        child: Text(_offerText(context, 'حفظ المسودة', 'Save internal offer', 'Enregistrer l’offre interne')),
      ),
    ],
  );
}

class _ActualStartForm extends StatefulWidget {
  @override
  State<_ActualStartForm> createState() => _ActualStartFormState();
}

class _ActualStartFormState extends State<_ActualStartForm> {
  final _key = GlobalKey<FormState>();
  final _employee = TextEditingController();
  DateTime _actual = DateTime.now();

  @override
  void dispose() {
    _employee.dispose();
    super.dispose();
  }

  String _date(DateTime value) =>
      value.year.toString().padLeft(4, '0') + '-' +
      value.month.toString().padLeft(2, '0') + '-' +
      value.day.toString().padLeft(2, '0');

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(_offerText(context, 'تأكيد المباشرة الفعلية', 'Confirm actual start', 'Confirmer le début réel')),
    content: SizedBox(
      width: 440,
      child: Form(
        key: _key,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(
              controller: _employee,
              decoration: InputDecoration(
                labelText: _offerText(context, 'معرّف سجل الموظف الموجود', 'Existing employee record ID', 'ID du dossier employé existant'),
                helperText: _offerText(context,
                  'يتحقق الخادم من وجود سجل مرتبط بالشركة نفسها ومن صلاحية HR. لا يُنشأ موظف جديد.',
                  'The server verifies an existing employee linked to the same company and HR authorization. No employee is created.',
                  'Le serveur vérifie un employé existant lié à la même société et l’autorisation RH. Aucun employé n’est créé.',
                ),
              ),
              validator: (value) => RegExp(r'^[0-9a-fA-F-]{36}$').hasMatch(value?.trim() ?? '')
                  ? null
                  : _offerText(context, 'أدخل معرّف UUID صالحاً.', 'Enter a valid UUID.', 'Saisissez un UUID valide.'),
            ),
            ListTile(
              title: Text(_offerText(context, 'تاريخ المباشرة الفعلي', 'Actual start date', 'Date de début réelle')),
              subtitle: Text(_date(_actual)),
              trailing: IconButton(
                icon: const Icon(Icons.calendar_month),
                onPressed: () async {
                  final value = await showDatePicker(
                    context: context,
                    initialDate: _actual,
                    firstDate: DateTime.now().subtract(const Duration(days: 3650)),
                    lastDate: DateTime.now(),
                  );
                  if (value != null) setState(() => _actual = value);
                },
              ),
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context),
        child: Text(_offerText(context, 'إلغاء', 'Cancel', 'Annuler'))),
      FilledButton(
        onPressed: () {
          if (!_key.currentState!.validate()) return;
          Navigator.pop(context, (
            employeeId: _employee.text.trim(),
            date: _date(_actual),
          ));
        },
        child: Text(_offerText(context, 'متابعة', 'Continue', 'Continuer')),
      ),
    ],
  );
}
