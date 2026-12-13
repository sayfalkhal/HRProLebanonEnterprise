import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/providers.dart';
import '../data/branch_record.dart';
import '../data/host_client.dart';
import '../data/training_registration_client.dart';
import '../data/training_result_client.dart';

String _resultText(BuildContext context, String ar, String en, String fr) =>
    switch (Localizations.localeOf(context).languageCode) {
      'ar' => ar,
      'fr' => fr,
      _ => en,
    };

String _attendanceLabel(BuildContext context, TrainingAttendanceStatus value) =>
    switch (value) {
      TrainingAttendanceStatus.not_recorded => _resultText(context, 'غير مسجل', 'Not recorded', 'Non renseigné'),
      TrainingAttendanceStatus.present => _resultText(context, 'حاضر', 'Present', 'Présent'),
      TrainingAttendanceStatus.absent => _resultText(context, 'غائب', 'Absent', 'Absent'),
      TrainingAttendanceStatus.excused => _resultText(context, 'معذور', 'Excused', 'Excusé'),
    };

String _completionLabel(BuildContext context, TrainingCompletionStatus value) =>
    switch (value) {
      TrainingCompletionStatus.pending => _resultText(context, 'قيد الانتظار', 'Pending', 'En attente'),
      TrainingCompletionStatus.completed => _resultText(context, 'مكتمل', 'Completed', 'Terminé'),
      TrainingCompletionStatus.not_completed => _resultText(context, 'غير مكتمل', 'Not completed', 'Non terminé'),
    };

String _followUpStatusLabel(BuildContext context, TrainingFollowUpStatus value) =>
    switch (value) {
      TrainingFollowUpStatus.not_required => _resultText(context, 'غير مطلوب', 'Not required', 'Non requis'),
      TrainingFollowUpStatus.open => _resultText(context, 'مفتوح', 'Open', 'Ouvert'),
      TrainingFollowUpStatus.completed => _resultText(context, 'مكتمل', 'Completed', 'Terminé'),
      TrainingFollowUpStatus.cancelled => _resultText(context, 'ملغى', 'Cancelled', 'Annulé'),
    };

String _reviewStatusLabel(BuildContext context, TrainingReviewStatus value) =>
    switch (value) {
      TrainingReviewStatus.pending => _resultText(context, 'بانتظار المراجعة', 'Pending review', 'En attente de revue'),
      TrainingReviewStatus.approved => _resultText(context, 'معتمد', 'Approved', 'Approuvé'),
      TrainingReviewStatus.rejected => _resultText(context, 'مرفوض', 'Rejected', 'Rejeté'),
    };

String _registrationStatusLabel(
  BuildContext context,
  TrainingRegistrationStatus value,
) => switch (value) {
  TrainingRegistrationStatus.invited => _resultText(
    context,
    'أُرسلت الدعوة',
    'Invitation sent',
    'Invitation envoyée',
  ),
  TrainingRegistrationStatus.registered => _resultText(
    context,
    'تم التسجيل',
    'Registered',
    'Inscription enregistrée',
  ),
  TrainingRegistrationStatus.confirmed => _resultText(
    context,
    'تم التأكيد',
    'Confirmed',
    'Participation confirmée',
  ),
  TrainingRegistrationStatus.cancelled => _resultText(
    context,
    'تم الإلغاء',
    'Cancelled',
    'Inscription annulée',
  ),
  TrainingRegistrationStatus.waitlisted => _resultText(
    context,
    'على قائمة الانتظار',
    'Waitlisted',
    'Sur liste d’attente',
  ),
};

String _resultError(BuildContext context, Object error) => switch (error) {
  HostError(reason: ApiFailure.unauthorized) => _resultText(context, 'انتهت الجلسة. سجّل الدخول مجدداً.', 'Your session ended. Sign in again.', 'Votre session a expiré. Reconnectez-vous.'),
  HostError(reason: ApiFailure.forbidden) => _resultText(context, 'لا تملك صلاحية قراءة النتيجة أو تنفيذ هذا الإجراء.', 'You cannot read this result or perform this action.', 'Vous ne pouvez pas lire ce résultat ni effectuer cette action.'),
  HostError(reason: ApiFailure.conflict) => _resultText(context, 'تغيّرت النتيجة أو تمت مراجعتها. حدّث البيانات قبل إعادة المحاولة.', 'The result changed or was reviewed. Refresh before retrying.', 'Le résultat a changé ou a été revu. Actualisez avant de réessayer.'),
  HostError(reason: ApiFailure.rateLimited) => _resultText(context, 'طلبات كثيرة. انتظر قليلاً ثم أعد المحاولة.', 'Too many requests. Wait briefly and retry.', 'Trop de requêtes. Patientez puis réessayez.'),
  _ => _resultText(context, 'تعذّر تحميل النتيجة أو حفظ التغيير.', 'The result could not be loaded or saved.', 'Impossible de charger le résultat ou d’enregistrer la modification.'),
};

class TrainingResultsPage extends ConsumerStatefulWidget {
  const TrainingResultsPage({
    super.key,
    required this.company,
    required this.registration,
  });

  final Company company;
  final TrainingRegistrationRecord registration;

  @override
  ConsumerState<TrainingResultsPage> createState() => _TrainingResultsPageState();
}

class _TrainingResultsPageState extends ConsumerState<TrainingResultsPage> {
  TrainingResultsResult? _result;
  TrainingResultRecord? _record;
  Object? _error;
  bool _loading = true;
  bool _saving = false;
  int _loadGeneration = 0;
  final Map<String, String> _pendingOperations = {};

  Future<void> _load() async {
    final generation = ++_loadGeneration;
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
      final result = await TrainingResultClient(ref.read(hostProvider)).list(
        token,
        widget.company.id,
        widget.registration.sessionId,
      );
      if (!mounted || generation != _loadGeneration) return;
      final record = result.results.where(
        (item) => item.registrationId == widget.registration.id,
      ).firstOrNull;
      setState(() {
        _result = result;
        _record = record;
        _loading = false;
      });
    } catch (error) {
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _error = error;
        _loading = false;
      });
    }
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  bool get _canRecord => _result?.capabilities.canRecordAttendance == true;
  bool get _canReview => _result?.capabilities.canReview == true;

  Future<void> _createResult() async {
    final token = ref.read(sessionProvider);
    if (token == null || !_canRecord || !_eligibleRegistration) return;
    final draft = await showDialog<_ResultDraft>(
      context: context,
      builder: (context) => const _ResultFormDialog(),
    );
    if (draft == null || !mounted) return;
    final body = draft.createBody;
    final signature = _signature('create:${widget.registration.id}', body);
    await _mutate(signature, () => TrainingResultClient(ref.read(hostProvider)).create(
      token,
      widget.company.id,
      widget.registration.sessionId,
      widget.registration.id,
      operationId: _operationFor(signature),
      attendanceStatus: draft.attendanceStatus!,
      completionStatus: draft.completionStatus!,
      result: draft.result,
      certificateDocumentId: draft.certificateDocumentId,
      certificateExpiresOn: draft.certificateExpiresOn,
      followUp: draft.followUp,
      followUpDueOn: draft.followUpDueOn,
      followUpStatus: draft.followUpStatus!,
    ));
  }

  bool get _eligibleRegistration => const {
    TrainingRegistrationStatus.registered,
    TrainingRegistrationStatus.confirmed,
  }.contains(widget.registration.status);

  Future<void> _editAttendance(TrainingResultRecord record) async {
    if (!_canRecord || record.reviewStatus != TrainingReviewStatus.pending) return;
    final token = ref.read(sessionProvider);
    if (token == null) return;
    final draft = await showDialog<_AttendanceDraft>(
      context: context,
      builder: (context) => _AttendanceFormDialog(record: record),
    );
    if (draft == null || !mounted) return;
    final body = draft.body;
    final signature = _signature('attendance:${record.id}:${record.version}', body);
    await _mutate(signature, () => TrainingResultClient(ref.read(hostProvider)).updateAttendance(
      token,
      widget.company.id,
      record.id,
      version: record.version,
      operationId: _operationFor(signature),
      attendanceStatus: draft.attendanceStatus,
      completionStatus: draft.completionStatus,
      result: draft.result,
      certificateDocumentId: draft.certificateDocumentId,
      certificateExpiresOn: draft.certificateExpiresOn,
    ));
  }

  Future<void> _editFollowUp(TrainingResultRecord record) async {
    if (!_canRecord || record.reviewStatus != TrainingReviewStatus.pending) return;
    final token = ref.read(sessionProvider);
    if (token == null) return;
    final draft = await showDialog<_FollowUpDraft>(
      context: context,
      builder: (context) => _FollowUpFormDialog(record: record),
    );
    if (draft == null || !mounted) return;
    final body = draft.body;
    final signature = _signature('follow-up:${record.id}:${record.version}', body);
    await _mutate(signature, () => TrainingResultClient(ref.read(hostProvider)).updateFollowUp(
      token,
      widget.company.id,
      record.id,
      version: record.version,
      operationId: _operationFor(signature),
      followUp: draft.followUp,
      followUpDueOn: draft.followUpDueOn,
      followUpStatus: draft.followUpStatus,
    ));
  }

  Future<void> _review(TrainingResultRecord record) async {
    if (!_canReview || record.reviewStatus != TrainingReviewStatus.pending) return;
    final token = ref.read(sessionProvider);
    if (token == null) return;
    final status = await showDialog<TrainingReviewStatus>(
      context: context,
      builder: (context) => const _ReviewDialog(),
    );
    if (status == null || !mounted) return;
    final body = {'status': status.name};
    final signature = _signature('review:${record.id}:${record.version}', body);
    await _mutate(signature, () => TrainingResultClient(ref.read(hostProvider)).review(
      token,
      widget.company.id,
      record.id,
      version: record.version,
      operationId: _operationFor(signature),
      status: status,
    ));
  }

  String _signature(String action, Object body) =>
      '$action:${sha256.convert(utf8.encode(jsonEncode(body)))}';

  String _operationFor(String signature) =>
      _pendingOperations.putIfAbsent(signature, newOperationId);

  Future<void> _mutate(String signature, Future<void> Function() action) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await action();
      _pendingOperations.remove(signature);
      if (mounted) await _load();
    } catch (error) {
      if (error is HostError && error.reason == ApiFailure.conflict) {
        _pendingOperations.remove(signature);
        if (mounted) await _load();
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(_resultError(context, error))),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final record = _record;
    final canRecord = _canRecord;
    final canReview = _canReview;
    return Scaffold(
      appBar: AppBar(
        title: Text(_resultText(context, 'نتيجة التدريب', 'Training result', 'Résultat de formation')),
        actions: [
          IconButton(
            key: const ValueKey('training-result-refresh'),
            tooltip: _resultText(context, 'تحديث', 'Refresh', 'Actualiser'),
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      floatingActionButton: !_loading && _error == null &&
              record == null && canRecord && _eligibleRegistration
          ? FloatingActionButton.extended(
              key: const ValueKey('training-result-create'),
              onPressed: _saving ? null : _createResult,
              icon: const Icon(Icons.note_add_outlined),
              label: Text(_resultText(context, 'تسجيل النتيجة', 'Record outcome', 'Saisir le résultat')),
            )
          : null,
      body: _body(context, record, canRecord, canReview),
    );
  }

  Widget _body(
    BuildContext context,
    TrainingResultRecord? record,
    bool canRecord,
    bool canReview,
  ) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_resultError(context, _error!)),
            const SizedBox(height: 12),
            OutlinedButton(
              key: const ValueKey('training-result-retry'),
              onPressed: _load,
              child: Text(_resultText(context, 'إعادة المحاولة', 'Retry', 'Réessayer')),
            ),
          ],
        ),
      );
    }
    if (record == null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_resultText(
              context,
              'حالة التسجيل: ${_registrationStatusLabel(context, widget.registration.status)}',
              'Registration status: ${_registrationStatusLabel(context, widget.registration.status)}',
              'Statut d’inscription : ${_registrationStatusLabel(context, widget.registration.status)}',
            )),
            const SizedBox(height: 8),
            Text(_resultText(
              context,
              _eligibleRegistration
                  ? 'لا توجد نتيجة مسجلة لهذا التسجيل.'
                  : 'لا يمكن تسجيل نتيجة قبل حالة مسجل أو مؤكد.',
              _eligibleRegistration
                  ? 'No result is recorded for this registration.'
                  : 'An outcome requires a registered or confirmed enrollment.',
              _eligibleRegistration
                  ? 'Aucun résultat n’est enregistré pour cette inscription.'
                  : 'Un résultat exige une inscription ou une confirmation.',
            )),
          ],
        ),
      );
    }
    final editable = record.reviewStatus == TrainingReviewStatus.pending;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_resultText(
                  context,
                  'معرّف الموظف: ${record.employeeId}',
                  'Employee ID: ${record.employeeId}',
                  'ID employé : ${record.employeeId}',
                )),
                const SizedBox(height: 8),
                _detail(
                  context,
                  'registration-status',
                  _resultText(
                    context,
                    'حالة التسجيل',
                    'Registration status',
                    'Statut d’inscription',
                  ),
                  _registrationStatusLabel(context, widget.registration.status),
                ),
                _detail(context, 'attendance', _resultText(context, 'الحضور', 'Attendance', 'Présence'), _attendanceLabel(context, record.attendanceStatus)),
                _detail(context, 'completion', _resultText(context, 'الإكمال', 'Completion', 'Achèvement'), _completionLabel(context, record.completionStatus)),
                _detail(context, 'review', _resultText(context, 'المراجعة', 'Review', 'Revue'), _reviewStatusLabel(context, record.reviewStatus)),
                if (record.reviewStatus != TrainingReviewStatus.pending &&
                    record.reviewedAt != null &&
                    record.reviewedAt!.isNotEmpty)
                  _detail(context, 'reviewed-at', _resultText(context, 'تمت المراجعة (UTC)', 'Reviewed at (UTC)', 'Revu le (UTC)'), record.reviewedAt!),
                _detail(context, 'result', _resultText(context, 'النتيجة', 'Outcome', 'Résultat'), _jsonField(record.result)),
                _detail(context, 'certificate-document', _resultText(context, 'معرّف مستند الشهادة', 'Certificate document ID', 'ID du document de certificat'), record.certificateDocumentId ?? '—'),
                _detail(context, 'certificate-expiry', _resultText(context, 'انتهاء الشهادة', 'Certificate expiry', 'Expiration du certificat'), record.certificateExpiresOn ?? '—'),
                _detail(context, 'follow-up', _resultText(context, 'المتابعة', 'Follow-up', 'Suivi'), _jsonField(record.followUp)),
                _detail(context, 'follow-up-due', _resultText(context, 'موعد المتابعة', 'Follow-up due', 'Échéance du suivi'), record.followUpDueOn ?? '—'),
                _detail(context, 'follow-up-status', _resultText(context, 'حالة المتابعة', 'Follow-up status', 'Statut du suivi'), _followUpStatusLabel(context, record.followUpStatus)),
                _detail(context, 'version', _resultText(context, 'الإصدار', 'Version', 'Version'), '${record.version}'),
                if (canRecord && editable) ...[
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      OutlinedButton.icon(
                        key: const ValueKey('training-result-edit-attendance'),
                        onPressed: _saving ? null : () => _editAttendance(record),
                        icon: const Icon(Icons.fact_check_outlined),
                        label: Text(_resultText(context, 'تعديل الحضور والنتيجة', 'Edit attendance and outcome', 'Modifier présence et résultat')),
                      ),
                      OutlinedButton.icon(
                        key: const ValueKey('training-result-edit-follow-up'),
                        onPressed: _saving ? null : () => _editFollowUp(record),
                        icon: const Icon(Icons.edit_note_outlined),
                        label: Text(_resultText(context, 'تعديل المتابعة', 'Edit follow-up', 'Modifier le suivi')),
                      ),
                    ],
                  ),
                ],
                if (canReview && editable) ...[
                  const SizedBox(height: 12),
                  FilledButton.tonalIcon(
                    key: const ValueKey('training-result-review'),
                    onPressed: _saving ? null : () => _review(record),
                    icon: const Icon(Icons.fact_check),
                    label: Text(_resultText(context, 'مراجعة مستقلة', 'Independent review', 'Revue indépendante')),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _detail(BuildContext context, String key, String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(width: 190, child: Text(label)),
        Expanded(child: SelectableText(value, key: ValueKey('training-result-$key-value'))),
      ],
    ),
  );
}

class _ResultDraft {
  const _ResultDraft({
    required this.attendanceStatus,
    required this.completionStatus,
    required this.result,
    required this.certificateDocumentId,
    required this.certificateExpiresOn,
    required this.followUp,
    required this.followUpDueOn,
    required this.followUpStatus,
  });

  final TrainingAttendanceStatus? attendanceStatus;
  final TrainingCompletionStatus? completionStatus;
  final Map<String, dynamic>? result;
  final String? certificateDocumentId;
  final String? certificateExpiresOn;
  final Map<String, dynamic>? followUp;
  final String? followUpDueOn;
  final TrainingFollowUpStatus? followUpStatus;

  Map<String, Object?> get createBody => {
    'attendance_status': attendanceStatus?.name,
    'completion_status': completionStatus?.name,
    'result': result,
    'certificate_document_id': certificateDocumentId,
    'certificate_expires_on': certificateExpiresOn,
    'follow_up': followUp,
    'follow_up_due_on': followUpDueOn,
    'follow_up_status': followUpStatus?.name,
  };
}

class _ResultFormDialog extends StatefulWidget {
  const _ResultFormDialog();
  @override
  State<_ResultFormDialog> createState() => _ResultFormDialogState();
}

class _ResultFormDialogState extends State<_ResultFormDialog> {
  final _form = GlobalKey<FormState>();
  final _result = TextEditingController();
  final _certificateId = TextEditingController();
  final _certificateExpires = TextEditingController();
  final _followUp = TextEditingController();
  final _followUpDue = TextEditingController();
  TrainingAttendanceStatus? _attendance;
  TrainingCompletionStatus? _completion;
  TrainingFollowUpStatus? _followUpStatus;

  @override
  void dispose() {
    _result.dispose();
    _certificateId.dispose();
    _certificateExpires.dispose();
    _followUp.dispose();
    _followUpDue.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(_resultText(context, 'تسجيل الحضور والنتيجة', 'Record attendance and outcome', 'Saisir présence et résultat')),
    content: SizedBox(
      width: 540,
      child: Form(
        key: _form,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _requiredChoice<TrainingAttendanceStatus>(
                context,
                'training-result-create-attendance',
                _resultText(context, 'حالة الحضور المطلوبة', 'Required attendance status', 'Statut de présence obligatoire'),
                _attendance,
                TrainingAttendanceStatus.values,
                _attendanceLabel,
                _resultText(context, 'هذا الحقل مطلوب.', 'This field is required.', 'Ce champ est obligatoire.'),
                (value) => setState(() => _attendance = value),
              ),
              _requiredChoice<TrainingCompletionStatus>(
                context,
                'training-result-create-completion',
                _resultText(context, 'حالة الإكمال المطلوبة', 'Required completion status', 'Statut d’achèvement obligatoire'),
                _completion,
                TrainingCompletionStatus.values,
                _completionLabel,
                _resultText(context, 'هذا الحقل مطلوب.', 'This field is required.', 'Ce champ est obligatoire.'),
                (value) => setState(() => _completion = value),
              ),
              _textField('training-result-create-result', _result, _resultText(context, 'النتيجة · كائن JSON نصي (اختياري؛ فارغ يرسل null)', 'Outcome · plaintext JSON object (optional; blank sends null)', 'Résultat · objet JSON en clair (facultatif ; vide envoie null)'), validator: (value) => _optionalJsonObject(context, value), maxLines: 4),
              _textField(
                'training-result-create-certificate-id',
                _certificateId,
                _resultText(context, 'معرّف مستند الشهادة (اختياري)', 'Certificate document ID (optional)', 'ID du document de certificat (facultatif)'),
                validator: (value) => _optionalUuid(context, value),
              ),
              _textField(
                'training-result-create-certificate-expires',
                _certificateExpires,
                _resultText(context, 'انتهاء الشهادة YYYY-MM-DD (اختياري)', 'Certificate expiry YYYY-MM-DD (optional)', 'Expiration YYYY-MM-DD (facultatif)'),
                validator: (value) => _optionalDate(context, value),
              ),
              _textField('training-result-create-follow-up', _followUp, _resultText(context, 'المتابعة · كائن JSON نصي (اختياري؛ فارغ يرسل null)', 'Follow-up · plaintext JSON object (optional; blank sends null)', 'Suivi · objet JSON en clair (facultatif ; vide envoie null)'), validator: (value) => _optionalJsonObject(context, value), maxLines: 4),
              _textField(
                'training-result-create-follow-up-due',
                _followUpDue,
                _resultText(context, 'موعد المتابعة YYYY-MM-DD (اختياري)', 'Follow-up due YYYY-MM-DD (optional)', 'Échéance YYYY-MM-DD (facultatif)'),
                validator: (value) => _followUpStatus == TrainingFollowUpStatus.open && (value == null || value.trim().isEmpty)
                    ? _resultText(context, 'موعد المتابعة مطلوب عند فتحها.', 'A due date is required when follow-up is open.', 'Une échéance est obligatoire lorsque le suivi est ouvert.')
                    : _optionalDate(context, value),
              ),
              _requiredChoice<TrainingFollowUpStatus>(
                context,
                'training-result-create-follow-up-status',
                _resultText(context, 'حالة المتابعة المطلوبة', 'Required follow-up status', 'Statut de suivi obligatoire'),
                _followUpStatus,
                TrainingFollowUpStatus.values,
                _followUpStatusLabel,
                _resultText(context, 'هذا الحقل مطلوب.', 'This field is required.', 'Ce champ est obligatoire.'),
                (value) => setState(() => _followUpStatus = value),
              ),
              const SizedBox(height: 8),
              Text(_resultText(context, 'تُرسل القيم النصية عبر TLS؛ يشفرها الخادم عند التخزين. لا تُرسل ملفات شهادة.', 'Text fields are sent over TLS and encrypted by the server at rest. Certificate files are not uploaded here.', 'Les champs texte sont transmis via TLS et chiffrés par le serveur au repos. Aucun fichier de certificat n’est envoyé ici.')),
            ],
          ),
        ),
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(_resultText(context, 'إلغاء', 'Cancel', 'Annuler'))),
      FilledButton(
        key: const ValueKey('training-result-create-save'),
        onPressed: () {
          if (!_form.currentState!.validate()) return;
          Navigator.pop(context, _ResultDraft(
            attendanceStatus: _attendance,
            completionStatus: _completion,
            result: _parseNullableJsonObject(_result.text),
            certificateDocumentId: _nullableText(_certificateId.text),
            certificateExpiresOn: _nullableText(_certificateExpires.text),
            followUp: _parseNullableJsonObject(_followUp.text),
            followUpDueOn: _nullableText(_followUpDue.text),
            followUpStatus: _followUpStatus,
          ));
        },
        child: Text(_resultText(context, 'حفظ', 'Save', 'Enregistrer')),
      ),
    ],
  );
}

class _AttendanceDraft {
  const _AttendanceDraft({
    required this.attendanceStatus,
    required this.completionStatus,
    required this.result,
    required this.certificateDocumentId,
    required this.certificateExpiresOn,
  });
  final TrainingAttendanceStatus attendanceStatus;
  final TrainingCompletionStatus completionStatus;
  final Map<String, dynamic>? result;
  final String? certificateDocumentId;
  final String? certificateExpiresOn;

  Map<String, Object?> get body => {
    'attendance_status': attendanceStatus.name,
    'completion_status': completionStatus.name,
    'result': result,
    'certificate_document_id': certificateDocumentId,
    'certificate_expires_on': certificateExpiresOn,
  };
}

class _AttendanceFormDialog extends StatefulWidget {
  const _AttendanceFormDialog({required this.record});
  final TrainingResultRecord record;
  @override
  State<_AttendanceFormDialog> createState() => _AttendanceFormDialogState();
}

class _AttendanceFormDialogState extends State<_AttendanceFormDialog> {
  final _form = GlobalKey<FormState>();
  String? _changeError;
  late final _result = TextEditingController(text: _jsonField(widget.record.result, empty: true));
  late final _certificateId = TextEditingController(text: widget.record.certificateDocumentId ?? '');
  late final _certificateExpires = TextEditingController(text: widget.record.certificateExpiresOn ?? '');
  TrainingAttendanceStatus? _attendance;
  TrainingCompletionStatus? _completion;

  @override
  void initState() {
    super.initState();
    _attendance = widget.record.attendanceStatus ==
            TrainingAttendanceStatus.not_recorded
        ? null
        : widget.record.attendanceStatus;
    _completion = widget.record.completionStatus;
  }

  @override
  void dispose() {
    _result.dispose();
    _certificateId.dispose();
    _certificateExpires.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(_resultText(context, 'تعديل الحضور والنتيجة', 'Edit attendance and outcome', 'Modifier présence et résultat')),
    content: SizedBox(
      width: 500,
      child: Form(
        key: _form,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _requiredChoice<TrainingAttendanceStatus>(context, 'training-result-edit-attendance-status', _resultText(context, 'حالة الحضور المطلوبة', 'Required attendance status', 'Statut de présence obligatoire'), _attendance, TrainingAttendanceStatus.values.where((value) => value != TrainingAttendanceStatus.not_recorded).toList(), _attendanceLabel, _resultText(context, 'هذا الحقل مطلوب.', 'This field is required.', 'Ce champ est obligatoire.'), (value) => setState(() => _attendance = value)),
              _requiredChoice<TrainingCompletionStatus>(context, 'training-result-edit-completion-status', _resultText(context, 'حالة الإكمال المطلوبة', 'Required completion status', 'Statut d’achèvement obligatoire'), _completion, TrainingCompletionStatus.values, _completionLabel, _resultText(context, 'هذا الحقل مطلوب.', 'This field is required.', 'Ce champ est obligatoire.'), (value) => setState(() => _completion = value)),
              _textField('training-result-edit-result', _result, _resultText(context, 'النتيجة · كائن JSON نصي (اختياري؛ فارغ يرسل null)', 'Outcome · plaintext JSON object (optional; blank sends null)', 'Résultat · objet JSON en clair (facultatif ; vide envoie null)'), validator: (value) => _optionalJsonObject(context, value), maxLines: 4),
              _textField('training-result-edit-certificate-id', _certificateId, _resultText(context, 'معرّف مستند الشهادة (اختياري)', 'Certificate document ID (optional)', 'ID du document de certificat (facultatif)'), validator: (value) => _optionalUuid(context, value)),
              _textField('training-result-edit-certificate-expires', _certificateExpires, _resultText(context, 'انتهاء الشهادة YYYY-MM-DD (اختياري)', 'Certificate expiry YYYY-MM-DD (optional)', 'Expiration YYYY-MM-DD (facultatif)'), validator: (value) => _optionalDate(context, value)),
              if (_changeError != null) Text(_changeError!),
            ],
          ),
        ),
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(_resultText(context, 'إلغاء', 'Cancel', 'Annuler'))),
      FilledButton(
        key: const ValueKey('training-result-edit-attendance-save'),
        onPressed: () {
          if (!_form.currentState!.validate()) return;
          final draft = _AttendanceDraft(
            attendanceStatus: _attendance!,
            completionStatus: _completion!,
            result: _parseNullableJsonObject(_result.text),
            certificateDocumentId: _nullableText(_certificateId.text),
            certificateExpiresOn: _nullableText(_certificateExpires.text),
          );
          if (draft.attendanceStatus == widget.record.attendanceStatus &&
              draft.completionStatus == widget.record.completionStatus &&
              _sameJsonObject(draft.result, widget.record.result) &&
              draft.certificateDocumentId == widget.record.certificateDocumentId &&
              draft.certificateExpiresOn == widget.record.certificateExpiresOn) {
            setState(() => _changeError = _resultText(
              context,
              'غيّر قيمة واحدة على الأقل قبل الحفظ.',
              'Change at least one field before saving.',
              'Modifiez au moins un champ avant d’enregistrer.',
            ));
            return;
          }
          Navigator.pop(context, draft);
        },
        child: Text(_resultText(context, 'حفظ', 'Save', 'Enregistrer')),
      ),
    ],
  );
}

class _FollowUpDraft {
  const _FollowUpDraft({required this.followUp, required this.followUpDueOn, required this.followUpStatus});
  final Map<String, dynamic>? followUp;
  final String? followUpDueOn;
  final TrainingFollowUpStatus followUpStatus;
  Map<String, Object?> get body => {
    'follow_up': followUp,
    'follow_up_due_on': followUpDueOn,
    'follow_up_status': followUpStatus.name,
  };
}

class _FollowUpFormDialog extends StatefulWidget {
  const _FollowUpFormDialog({required this.record});
  final TrainingResultRecord record;
  @override
  State<_FollowUpFormDialog> createState() => _FollowUpFormDialogState();
}

class _FollowUpFormDialogState extends State<_FollowUpFormDialog> {
  final _form = GlobalKey<FormState>();
  String? _changeError;
  late final _followUp = TextEditingController(text: _jsonField(widget.record.followUp, empty: true));
  late final _dueOn = TextEditingController(text: widget.record.followUpDueOn ?? '');
  TrainingFollowUpStatus? _status;

  @override
  void initState() {
    super.initState();
    _status = widget.record.followUpStatus;
  }

  @override
  void dispose() {
    _followUp.dispose();
    _dueOn.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(_resultText(context, 'تعديل المتابعة', 'Edit follow-up', 'Modifier le suivi')),
    content: Form(
      key: _form,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _textField('training-result-edit-follow-up-text', _followUp, _resultText(context, 'المتابعة · كائن JSON نصي (اختياري؛ فارغ يرسل null)', 'Follow-up · plaintext JSON object (optional; blank sends null)', 'Suivi · objet JSON en clair (facultatif ; vide envoie null)'), validator: (value) => _optionalJsonObject(context, value), maxLines: 4),
          _textField('training-result-edit-follow-up-due', _dueOn, _resultText(context, 'موعد المتابعة YYYY-MM-DD (اختياري)', 'Follow-up due YYYY-MM-DD (optional)', 'Échéance YYYY-MM-DD (facultatif)'), validator: (value) => _status == TrainingFollowUpStatus.open && (value == null || value.trim().isEmpty)
              ? _resultText(context, 'موعد المتابعة مطلوب عند فتحها.', 'A due date is required when follow-up is open.', 'Une échéance est obligatoire lorsque le suivi est ouvert.')
              : _optionalDate(context, value)),
          _requiredChoice<TrainingFollowUpStatus>(context, 'training-result-edit-follow-up-status', _resultText(context, 'حالة المتابعة المطلوبة', 'Required follow-up status', 'Statut de suivi obligatoire'), _status, TrainingFollowUpStatus.values, _followUpStatusLabel, _resultText(context, 'هذا الحقل مطلوب.', 'This field is required.', 'Ce champ est obligatoire.'), (value) => setState(() => _status = value)),
          if (_changeError != null) Text(_changeError!),
        ],
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(_resultText(context, 'إلغاء', 'Cancel', 'Annuler'))),
      FilledButton(
        key: const ValueKey('training-result-edit-follow-up-save'),
        onPressed: () {
          if (!_form.currentState!.validate()) return;
          final draft = _FollowUpDraft(
            followUp: _parseNullableJsonObject(_followUp.text),
            followUpDueOn: _nullableText(_dueOn.text),
            followUpStatus: _status!,
          );
          if (_sameJsonObject(draft.followUp, widget.record.followUp) &&
              draft.followUpDueOn == widget.record.followUpDueOn &&
              draft.followUpStatus == widget.record.followUpStatus) {
            setState(() => _changeError = _resultText(
              context,
              'غيّر قيمة واحدة على الأقل قبل الحفظ.',
              'Change at least one field before saving.',
              'Modifiez au moins un champ avant d’enregistrer.',
            ));
            return;
          }
          Navigator.pop(context, draft);
        },
        child: Text(_resultText(context, 'حفظ', 'Save', 'Enregistrer')),
      ),
    ],
  );
}

class _ReviewDialog extends StatefulWidget {
  const _ReviewDialog();
  @override
  State<_ReviewDialog> createState() => _ReviewDialogState();
}

class _ReviewDialogState extends State<_ReviewDialog> {
  final _form = GlobalKey<FormState>();
  TrainingReviewStatus? _status;
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(_resultText(context, 'مراجعة مستقلة', 'Independent review', 'Revue indépendante')),
    content: Form(
      key: _form,
      child: DropdownButtonFormField<TrainingReviewStatus>(
        key: const ValueKey('training-result-review-status'),
        initialValue: _status,
        decoration: InputDecoration(labelText: _resultText(context, 'القرار المطلوب', 'Required decision', 'Décision obligatoire')),
        validator: (value) => value == null ? _resultText(context, 'اختر قراراً.', 'Choose a decision.', 'Choisissez une décision.') : null,
        items: [
          DropdownMenuItem(value: TrainingReviewStatus.approved, child: Text(_reviewStatusLabel(context, TrainingReviewStatus.approved))),
          DropdownMenuItem(value: TrainingReviewStatus.rejected, child: Text(_reviewStatusLabel(context, TrainingReviewStatus.rejected))),
        ],
        onChanged: (value) => setState(() => _status = value),
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(_resultText(context, 'إلغاء', 'Cancel', 'Annuler'))),
      FilledButton(
        key: const ValueKey('training-result-review-save'),
        onPressed: () {
          if (!_form.currentState!.validate()) return;
          Navigator.pop(context, _status);
        },
        child: Text(_resultText(context, 'إرسال المراجعة', 'Submit review', 'Soumettre la revue')),
      ),
    ],
  );
}

Widget _requiredChoice<T>(
  BuildContext context,
  String key,
  String label,
  T? value,
  List<T> values,
  String Function(BuildContext, T) labelFor,
  String requiredMessage,
  ValueChanged<T?> onChanged,
) => DropdownButtonFormField<T>(
  key: ValueKey(key),
  initialValue: value,
  decoration: InputDecoration(labelText: label),
  validator: (value) => value == null ? requiredMessage : null,
  items: [for (final item in values) DropdownMenuItem(value: item, child: Text(labelFor(context, item)))],
  onChanged: onChanged,
);

Widget _textField(
  String key,
  TextEditingController controller,
  String label, {
  String? Function(String?)? validator,
  TextDirection? direction,
  int maxLines = 1,
}) => TextFormField(
  key: ValueKey(key),
  controller: controller,
  validator: validator,
  textDirection: direction,
  maxLines: maxLines,
  decoration: InputDecoration(labelText: label),
);

String? _nullableText(String value) => value.trim().isEmpty ? null : value.trim();

bool _sameJsonObject(Map<String, dynamic>? first, Map<String, dynamic>? second) =>
    jsonEncode(first) == jsonEncode(second);

Map<String, dynamic>? _parseNullableJsonObject(String value) {
  if (value.trim().isEmpty) return null;
  return Map<String, dynamic>.from(jsonDecode(value.trim()) as Map);
}

String _jsonField(Map<String, dynamic>? value, {bool empty = false}) =>
    value == null
        ? (empty ? '' : '—')
        : const JsonEncoder.withIndent('  ').convert(value);

String? _optionalJsonObject(BuildContext context, String? value) {
  if (value == null || value.trim().isEmpty) return null;
  try {
    final decoded = jsonDecode(value.trim());
    if (decoded is Map<String, dynamic>) {
      if (utf8.encode(jsonEncode(decoded)).length <= 8160) return null;
      return _resultText(
        context,
        'حجم الكائن يتجاوز الحد المسموح.',
        'The object exceeds the allowed size.',
        'L’objet dépasse la taille autorisée.',
      );
    }
  } on FormatException {
    // Show a localized validation message below.
  }
  return _resultText(
    context,
    'أدخل كائن JSON صالحاً أو اتركه فارغاً لإرسال null.',
    'Enter a valid JSON object or leave blank to send null.',
    'Entrez un objet JSON valide ou laissez vide pour envoyer null.',
  );
}

String? _optionalUuid(BuildContext context, String? value) {
  final text = value?.trim() ?? '';
  if (text.isEmpty ||
      RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$')
          .hasMatch(text)) {
    return null;
  }
  return _resultText(
    context,
    'أدخل معرّف مستند صالحاً بصيغة UUID أو اتركه فارغاً.',
    'Enter a valid document UUID or leave blank.',
    'Entrez un UUID de document valide ou laissez vide.',
  );
}

String? _optionalDate(BuildContext context, String? value) {
  final text = value?.trim() ?? '';
  if (text.isEmpty) return null;
  if (RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(text)) {
    final parsed = DateTime.tryParse(text);
    if (parsed != null && parsed.year >= 1 &&
        parsed.toIso8601String().substring(0, 10) == text) {
      return null;
    }
  }
  return _resultText(
    context,
    'أدخل تاريخاً صالحاً بصيغة YYYY-MM-DD أو اتركه فارغاً.',
    'Enter a valid YYYY-MM-DD date or leave blank.',
    'Entrez une date valide au format YYYY-MM-DD ou laissez vide.',
  );
}
