import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/providers.dart';
import '../data/host_client.dart';

String _sessionText(BuildContext context, String ar, String en, String fr) =>
    switch (Localizations.localeOf(context).languageCode) {
      'ar' => ar,
      'fr' => fr,
      _ => en,
    };

String _sessionModeLabel(BuildContext context, String mode) => switch (mode) {
  'in_person' => _sessionText(context, 'حضوري', 'In person', 'En présentiel'),
  'remote' => _sessionText(context, 'عن بُعد', 'Remote', 'À distance'),
  'hybrid' => _sessionText(context, 'مختلط', 'Hybrid', 'Hybride'),
  _ => mode,
};

String _sessionStatusLabel(BuildContext context, String status) => switch (status) {
  'draft' => _sessionText(context, 'مسودة', 'Draft', 'Brouillon'),
  'scheduled' => _sessionText(context, 'مجدولة', 'Scheduled', 'Planifiée'),
  'cancelled' => _sessionText(context, 'ملغاة', 'Cancelled', 'Annulée'),
  'completed' => _sessionText(context, 'مكتملة', 'Completed', 'Terminée'),
  _ => status,
};

String _sessionError(BuildContext context, Object error) => switch (error) {
  HostError(reason: ApiFailure.unauthorized) => _sessionText(
    context,
    'انتهت الجلسة. سجّل الدخول مجدداً.',
    'Your session ended. Sign in again.',
    'Votre session a expiré. Reconnectez-vous.',
  ),
  HostError(reason: ApiFailure.forbidden) => _sessionText(
    context,
    'لا تملك صلاحية الوصول إلى جدول الجلسات.',
    'You do not have access to the session schedule.',
    'Vous n’avez pas accès au calendrier des sessions.',
  ),
  HostError(reason: ApiFailure.conflict) => _sessionText(
    context,
    'تغيّر جدول الجلسات. حدّث البيانات قبل إعادة المحاولة.',
    'The session changed. The schedule was refreshed; review it before retrying.',
    'La session a changé. Le calendrier a été actualisé; vérifiez-le avant de réessayer.',
  ),
  _ => _sessionText(
    context,
    'تعذّر تحميل جدول الجلسات أو حفظ التغيير.',
    'The session schedule could not be loaded or saved.',
    'Impossible de charger le calendrier des sessions ou d’enregistrer la modification.',
  ),
};

bool _validSessionUuid(String value) => RegExp(
  r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
).hasMatch(value.trim());

class TrainingSessionsPage extends ConsumerStatefulWidget {
  const TrainingSessionsPage({super.key, required this.company});

  final Company company;

  @override
  ConsumerState<TrainingSessionsPage> createState() => _TrainingSessionsPageState();
}

class _TrainingSessionsPageState extends ConsumerState<TrainingSessionsPage> {
  final _branchFilter = TextEditingController();
  TrainingSessionsResult? _result;
  bool _loading = true;
  Object? _error;
  int _loadGeneration = 0;
  final Map<String, String> _pendingOperations = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _branchFilter.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    final token = ref.read(sessionProvider);
    if (token == null) {
      setState(() {
        _result = null;
        _error = const HostError(ApiFailure.unauthorized);
        _loading = false;
      });
      return;
    }
    final branch = _branchFilter.text.trim();
    if (branch.isNotEmpty && !_validSessionUuid(branch)) {
      setState(() {
        _result = null;
        _error = _sessionText(
          context,
          'أدخل معرّف فرع صالحاً بصيغة UUID.',
          'Enter a valid branch UUID.',
          'Entrez un UUID de succursale valide.',
        );
        _loading = false;
      });
      return;
    }
    setState(() {
      _result = null;
      _error = null;
      _loading = true;
    });
    try {
      final result = await ref.read(hostProvider).trainingSessions(
        token,
        widget.company.id,
        branchId: branch.isEmpty ? null : branch,
      );
      if (mounted && generation == _loadGeneration) {
        setState(() => _result = result);
      }
    } catch (error) {
      if (mounted && generation == _loadGeneration) {
        setState(() => _error = error);
      }
    } finally {
      if (mounted && generation == _loadGeneration) {
        setState(() => _loading = false);
      }
    }
  }

  String _signature(String action, Map<String, Object?> body, {int? version}) =>
      '$action:${version ?? ''}:${jsonEncode(body)}';

  Future<void> _createSession() async {
    final token = ref.read(sessionProvider);
    if (token == null) return;
    final courses = await _loadCourses(token);
    if (courses == null || !mounted) return;
    final draft = await showDialog<_SessionDraft>(
      context: context,
      builder: (_) => _SessionFormDialog(courses: courses),
    );
    if (draft == null || !mounted) return;
    final signature = _signature('create', draft.body);
    await _mutate(
      signature,
      (operation) => ref.read(hostProvider).createTrainingSession(
        token,
        widget.company.id,
        operation,
        courseId: draft.courseId,
        branchId: draft.branchId,
        deliveryMode: draft.deliveryMode,
        location: draft.location,
        startsAt: draft.startsAt,
        endsAt: draft.endsAt,
        capacity: draft.capacity,
        status: draft.status,
      ),
    );
  }

  Future<void> _editSession(TrainingSessionRecord session) async {
    final token = ref.read(sessionProvider);
    if (token == null) return;
    final courses = await _loadCourses(token);
    if (courses == null || !mounted) return;
    final draft = await showDialog<_SessionDraft>(
      context: context,
      builder: (_) => _SessionFormDialog(session: session, courses: courses),
    );
    if (draft == null || !mounted) return;
    final signature = _signature('update:${session.id}', draft.body, version: session.version);
    await _mutate(
      signature,
      (operation) => ref.read(hostProvider).updateTrainingSession(
        token,
        widget.company.id,
        session.id,
        session.version,
        operation,
        courseId: draft.courseId,
        branchId: draft.branchId,
        deliveryMode: draft.deliveryMode,
        location: draft.location,
        startsAt: draft.startsAt,
        endsAt: draft.endsAt,
        capacity: draft.capacity,
        status: draft.status,
      ),
    );
  }

  Future<List<TrainingCourseRecord>?> _loadCourses(String token) async {
    try {
      return (await ref.read(hostProvider).trainingCourses(token, widget.company.id)).courses;
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(_sessionError(context, error))),
        );
      }
      return null;
    }
  }

  Future<void> _mutate(
    String signature,
    Future<void> Function(String operation) action,
  ) async {
    final operation = _pendingOperations.putIfAbsent(signature, newOperationId);
    try {
      await action(operation);
      _pendingOperations.remove(signature);
      if (mounted) await _load();
    } catch (error) {
      if (!mounted) return;
      if (error is HostError && error.reason == ApiFailure.conflict) {
        _pendingOperations.remove(signature);
        await _load();
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(_sessionError(context, error))),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final result = _result;
    final capabilities = result?.capabilities;
    final canManage = capabilities?.canManage == true;
    final canList = capabilities != null &&
        (capabilities.canRead ||
            capabilities.canManage ||
            capabilities.canEnroll ||
            capabilities.canRecordAttendance ||
            capabilities.canReview);
    return Scaffold(
      appBar: AppBar(
        title: Text(_sessionText(context, 'جلسات التدريب', 'Training sessions', 'Sessions de formation')),
        actions: [
          IconButton(
            key: const ValueKey('training-sessions-refresh'),
            tooltip: _sessionText(context, 'تحديث', 'Refresh', 'Actualiser'),
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      floatingActionButton: !_loading && _error == null && canManage
          ? FloatingActionButton.extended(
              key: const ValueKey('training-session-add'),
              onPressed: _createSession,
              icon: const Icon(Icons.add),
              label: Text(_sessionText(context, 'إضافة جلسة', 'Add session', 'Ajouter une session')),
            )
          : null,
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const ValueKey('training-sessions-branch-filter'),
                    controller: _branchFilter,
                    textDirection: TextDirection.ltr,
                    decoration: InputDecoration(
                      labelText: _sessionText(context, 'تصفية حسب الفرع · UUID (اختياري)', 'Filter by branch · UUID (optional)', 'Filtrer par succursale · UUID (facultatif)'),
                      helperText: _sessionText(context, 'اتركه فارغاً لعرض الجلسات ضمن صلاحياتك.', 'Leave blank to show sessions within your access.', 'Laissez vide pour afficher les sessions selon vos accès.'),
                    ),
                    onSubmitted: (_) => _load(),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filledTonal(
                  key: const ValueKey('training-sessions-branch-apply'),
                  tooltip: _sessionText(context, 'تطبيق التصفية', 'Apply filter', 'Appliquer le filtre'),
                  onPressed: _loading ? null : _load,
                  icon: const Icon(Icons.search),
                ),
              ],
            ),
          ),
          Expanded(child: _body(context, canList)),
        ],
      ),
    );
  }

  Widget _body(BuildContext context, bool canList) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _error is String ? _error as String : _sessionError(context, _error!),
                textAlign: TextAlign.center,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: _load,
                icon: const Icon(Icons.refresh),
                label: Text(_sessionText(context, 'إعادة المحاولة', 'Retry', 'Réessayer')),
              ),
            ],
          ),
        ),
      );
    }
    if (!canList) {
      return Center(
        child: Text(_sessionText(context, 'لا تملك صلاحية قراءة الجلسات.', 'You cannot read the session list.', 'Vous ne pouvez pas lire la liste des sessions.')),
      );
    }
    final sessions = _result!.sessions;
    if (sessions.isEmpty) {
      return Center(
        child: Text(_sessionText(context, 'لا توجد جلسات في هذا النطاق.', 'No sessions are in this scope.', 'Aucune session dans ce périmètre.')),
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
      children: [
        for (final session in sessions)
          Card(
            child: ListTile(
              key: ValueKey('training-session-${session.id}'),
              leading: const Icon(Icons.event_note_outlined),
              title: Text('${session.startsAt} – ${session.endsAt}', textDirection: TextDirection.ltr),
              subtitle: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${_sessionModeLabel(context, session.deliveryMode)} · ${_sessionStatusLabel(context, session.status)} · ${_sessionText(context, 'الدورة', 'Course', 'Cours')} ${session.courseId} · ${_sessionText(context, 'الإصدار', 'Version', 'Version')} ${session.version}',
                    textDirection: TextDirection.ltr,
                  ),
                  Text(
                    session.branchId == null
                        ? _sessionText(context, 'النطاق: الشركة', 'Scope: company-wide', 'Périmètre : entreprise entière')
                        : '${_sessionText(context, 'الفرع', 'Branch', 'Succursale')}: ${session.branchId}',
                    textDirection: TextDirection.ltr,
                  ),
                  if (session.location != null)
                    Text('${_sessionText(context, 'الموقع', 'Location', 'Lieu')}: ${session.location}'),
                  Text(
                    session.capacity == null
                        ? _sessionText(context, 'السعة: غير محددة', 'Capacity: not specified', 'Capacité : non précisée')
                        : '${_sessionText(context, 'السعة', 'Capacity', 'Capacité')}: ${session.capacity}',
                    textDirection: TextDirection.ltr,
                  ),
                ],
              ),
              trailing: canManageForSession
                  ? IconButton(
                      key: ValueKey('training-session-edit-${session.id}'),
                      tooltip: _sessionText(context, 'تعديل الجلسة', 'Edit session', 'Modifier la session'),
                      onPressed: () => _editSession(session),
                      icon: const Icon(Icons.edit_outlined),
                    )
                  : null,
            ),
          ),
      ],
    );
  }

  bool get canManageForSession => _result?.capabilities.canManage == true;
}

enum _SessionBranchMode { company, branch }

class _SessionDraft {
  const _SessionDraft({
    required this.courseId,
    required this.branchId,
    required this.deliveryMode,
    required this.location,
    required this.startsAt,
    required this.endsAt,
    required this.capacity,
    required this.status,
  });

  final String courseId;
  final String? branchId, location;
  final TrainingDeliveryMode deliveryMode;
  final String startsAt, endsAt;
  final int? capacity;
  final TrainingSessionStatus status;

  Map<String, Object?> get body => {
    'course_id': courseId,
    'branch_id': branchId,
    'delivery_mode': deliveryMode.name,
    'location': location,
    'starts_at': startsAt,
    'ends_at': endsAt,
    'capacity': capacity,
    'status': status.name,
  };
}

class _SessionFormDialog extends StatefulWidget {
  const _SessionFormDialog({this.session, required this.courses});
  final TrainingSessionRecord? session;
  final List<TrainingCourseRecord> courses;

  @override
  State<_SessionFormDialog> createState() => _SessionFormDialogState();
}

class _SessionFormDialogState extends State<_SessionFormDialog> {
  final _form = GlobalKey<FormState>();
  final _branch = TextEditingController();
  final _location = TextEditingController();
  final _starts = TextEditingController();
  final _ends = TextEditingController();
  final _capacity = TextEditingController();
  String? _courseId;
  TrainingDeliveryMode? _mode;
  TrainingSessionStatus? _status;
  _SessionBranchMode? _branchMode;

  @override
  void initState() {
    super.initState();
    final session = widget.session;
    _branch.text = session?.branchId ?? '';
    _location.text = session?.location ?? '';
    _starts.text = session?.startsAt ?? '';
    _ends.text = session?.endsAt ?? '';
    _capacity.text = session?.capacity?.toString() ?? '';
    _courseId = session?.courseId;
    _mode = switch (session?.deliveryMode) {
      'in_person' => TrainingDeliveryMode.in_person,
      'remote' => TrainingDeliveryMode.remote,
      'hybrid' => TrainingDeliveryMode.hybrid,
      _ => null,
    };
    _status = switch (session?.status) {
      'draft' => TrainingSessionStatus.draft,
      'scheduled' => TrainingSessionStatus.scheduled,
      'cancelled' => TrainingSessionStatus.cancelled,
      'completed' => TrainingSessionStatus.completed,
      _ => null,
    };
    _branchMode = session == null
        ? null
        : session.branchId == null
        ? _SessionBranchMode.company
        : _SessionBranchMode.branch;
  }

  @override
  void dispose() {
    _branch.dispose();
    _location.dispose();
    _starts.dispose();
    _ends.dispose();
    _capacity.dispose();
    super.dispose();
  }

  String? _required(String? value) => value == null || value.trim().isEmpty
      ? _sessionText(context, 'هذا الحقل مطلوب.', 'This field is required.', 'Ce champ est obligatoire.')
      : null;

  String? _timestamp(String? value) {
    if (value == null || value.trim().isEmpty) return _required(value);
    final trimmed = value.trim();
    final hasZone = RegExp(r'(?:Z|[+-]\d{2}:\d{2})$').hasMatch(trimmed);
    return DateTime.tryParse(trimmed) != null && hasZone
        ? null
        : _sessionText(context, 'أدخل تاريخاً ووقتاً صالحين مع المنطقة الزمنية.', 'Enter a valid date and time with its time zone.', 'Entrez une date et une heure valides avec fuseau horaire.');
  }

  String? _branchUuid(String? value) => _validSessionUuid(value?.trim() ?? '')
      ? null
      : _sessionText(context, 'أدخل معرّف فرع صالحاً بصيغة UUID.', 'Enter a valid branch UUID.', 'Entrez un UUID de succursale valide.');

  String? _capacityValue(String? value) {
    if (value == null || value.trim().isEmpty) return null;
    final number = int.tryParse(value.trim());
    return number != null && number >= 1 && number <= 100000
        ? null
        : _sessionText(context, 'أدخل سعة بين 1 و100000، أو اتركها فارغة لإرسال null.', 'Enter capacity from 1 to 100000, or leave blank to send null.', 'Entrez une capacité de 1 à 100000, ou laissez vide pour envoyer null.');
  }

  @override
  Widget build(BuildContext context) {
    final isEditing = widget.session != null;
    final statuses = isEditing
        ? TrainingSessionStatus.values
        : const [TrainingSessionStatus.draft, TrainingSessionStatus.scheduled];
    return AlertDialog(
      title: Text(_sessionText(context, isEditing ? 'تعديل جلسة' : 'إضافة جلسة', isEditing ? 'Edit session' : 'Add session', isEditing ? 'Modifier la session' : 'Ajouter une session')),
      content: SizedBox(
        width: 520,
        child: Form(
          key: _form,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<String>(
                  key: const ValueKey('training-session-course'),
                  initialValue: _courseId,
                  decoration: InputDecoration(labelText: _sessionText(context, 'الدورة', 'Course', 'Cours')),
                  validator: (value) => value == null ? _required(null) : null,
                  items: [
                    for (final course in widget.courses)
                      DropdownMenuItem(value: course.id, child: Text(course.name(Localizations.localeOf(context).languageCode))),
                  ],
                  onChanged: (value) => setState(() => _courseId = value),
                ),
                DropdownButtonFormField<_SessionBranchMode>(
                  key: const ValueKey('training-session-branch-mode'),
                  initialValue: _branchMode,
                  decoration: InputDecoration(labelText: _sessionText(context, 'نطاق الفرع *', 'Branch scope *', 'Périmètre de succursale *')),
                  validator: (value) => value == null ? _required(null) : null,
                  items: [
                    DropdownMenuItem(value: _SessionBranchMode.company, child: Text(_sessionText(context, 'على مستوى الشركة (null)', 'Company-wide (null)', 'Entreprise entière (null)'))),
                    DropdownMenuItem(value: _SessionBranchMode.branch, child: Text(_sessionText(context, 'فرع محدد', 'Specific branch', 'Succursale précise'))),
                  ],
                  onChanged: (value) => setState(() => _branchMode = value),
                ),
                if (_branchMode == _SessionBranchMode.branch)
                  _field(
                    'training-session-branch-id',
                    _branch,
                    _sessionText(context, 'معرّف الفرع · UUID', 'Branch ID · UUID', 'ID de succursale · UUID'),
                    validator: _branchUuid,
                    direction: TextDirection.ltr,
                  ),
                DropdownButtonFormField<TrainingDeliveryMode>(
                  key: const ValueKey('training-session-mode'),
                  initialValue: _mode,
                  decoration: InputDecoration(labelText: _sessionText(context, 'طريقة التنفيذ *', 'Delivery mode *', 'Mode de réalisation *')),
                  validator: (value) => value == null ? _required(null) : null,
                  items: [
                    for (final mode in TrainingDeliveryMode.values)
                      DropdownMenuItem(value: mode, child: Text(_sessionModeLabel(context, mode.name))),
                  ],
                  onChanged: (value) => setState(() => _mode = value),
                ),
                _field('training-session-location', _location, _sessionText(context, 'الموقع (اختياري؛ فارغ يرسل null)', 'Location (optional; blank sends null)', 'Lieu (facultatif; vide envoie null)')),
                _field(
                  'training-session-starts-at',
                  _starts,
                  _sessionText(context, 'البداية · ISO 8601 مع المنطقة الزمنية', 'Starts · ISO 8601 with time zone', 'Début · ISO 8601 avec fuseau horaire'),
                  validator: _timestamp,
                  direction: TextDirection.ltr,
                ),
                _field(
                  'training-session-ends-at',
                  _ends,
                  _sessionText(context, 'النهاية · ISO 8601 مع المنطقة الزمنية', 'Ends · ISO 8601 with time zone', 'Fin · ISO 8601 avec fuseau horaire'),
                  validator: (value) {
                    final valid = _timestamp(value);
                    if (valid != null) return valid;
                    final start = DateTime.tryParse(_starts.text.trim());
                    final end = DateTime.tryParse(value!.trim());
                    return start != null && end != null && end.isAfter(start)
                        ? null
                        : _sessionText(context, 'يجب أن تكون النهاية بعد البداية.', 'End time must be after the start time.', 'La fin doit être postérieure au début.');
                  },
                  direction: TextDirection.ltr,
                ),
                _field(
                  'training-session-capacity',
                  _capacity,
                  _sessionText(context, 'السعة (اختياري؛ فارغ يرسل null)', 'Capacity (optional; blank sends null)', 'Capacité (facultative; vide envoie null)'),
                  validator: _capacityValue,
                  keyboardType: TextInputType.number,
                  direction: TextDirection.ltr,
                ),
                DropdownButtonFormField<TrainingSessionStatus>(
                  key: const ValueKey('training-session-status'),
                  initialValue: _status,
                  decoration: InputDecoration(labelText: _sessionText(context, 'الحالة المطلوبة', 'Required status', 'Statut obligatoire')),
                  validator: (value) => value == null ? _required(null) : null,
                  items: [
                    for (final status in statuses)
                      DropdownMenuItem(value: status, child: Text(_sessionStatusLabel(context, status.name))),
                  ],
                  onChanged: (value) => setState(() => _status = value),
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(_sessionText(context, 'إلغاء', 'Cancel', 'Annuler')),
        ),
        FilledButton(
          key: const ValueKey('training-session-save'),
          onPressed: () {
            if (!_form.currentState!.validate()) return;
            final branch = _branchMode == _SessionBranchMode.branch ? _branch.text.trim() : null;
            Navigator.pop(
              context,
              _SessionDraft(
                courseId: _courseId!,
                branchId: branch,
                deliveryMode: _mode!,
                location: _location.text.trim().isEmpty ? null : _location.text.trim(),
                startsAt: _starts.text.trim(),
                endsAt: _ends.text.trim(),
                capacity: _capacity.text.trim().isEmpty ? null : int.parse(_capacity.text.trim()),
                status: _status!,
              ),
            );
          },
          child: Text(_sessionText(context, 'حفظ', 'Save', 'Enregistrer')),
        ),
      ],
    );
  }

  Widget _field(
    String key,
    TextEditingController controller,
    String label, {
    String? Function(String?)? validator,
    TextInputType? keyboardType,
    TextDirection? direction,
  }) => Padding(
    padding: const EdgeInsets.only(top: 10),
    child: TextFormField(
      key: ValueKey(key),
      controller: controller,
      validator: validator,
      keyboardType: keyboardType,
      textDirection: direction,
      decoration: InputDecoration(labelText: label),
    ),
  );
}
