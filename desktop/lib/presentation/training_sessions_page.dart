import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/providers.dart';
import '../data/branch_record.dart';
import '../data/host_client.dart';
import 'training_registrations_page.dart';
import 'training_session_instructors.dart';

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
  _ => _sessionText(context, 'نمط غير متاح', 'Mode unavailable', 'Mode indisponible'),
};

String _sessionStatusLabel(BuildContext context, String status) => switch (status) {
  'draft' => _sessionText(context, 'مسودة', 'Draft', 'Brouillon'),
  'scheduled' => _sessionText(context, 'مجدولة', 'Scheduled', 'Planifiée'),
  'cancelled' => _sessionText(context, 'ملغاة', 'Cancelled', 'Annulée'),
  'completed' => _sessionText(context, 'مكتملة', 'Completed', 'Terminée'),
  _ => _sessionText(context, 'حالة غير معروفة', 'Unknown status', 'Statut inconnu'),
};

String _sessionTrainingTypeLabel(
  BuildContext context,
  TrainingCourseType? type,
) => switch (type) {
  TrainingCourseType.internal => _sessionText(context, 'داخلي', 'Internal', 'Interne'),
  TrainingCourseType.external => _sessionText(context, 'خارجي', 'External', 'Externe'),
  TrainingCourseType.other => _sessionText(context, 'أخرى', 'Other', 'Autre'),
  null => _sessionText(context, 'غير محدد', 'Not configured', 'Non configuré'),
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

const _allTrainingSessionScopes = '';
const _companyTrainingSessionScope = '@company-wide';

bool _validSessionTimestamp(String value) {
  final match = RegExp(
    r'^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2}):(\d{2})(?:\.(\d{1,6}))?(Z|[+-]\d{2}:\d{2})$',
    caseSensitive: false,
  ).firstMatch(value.trim());
  if (match == null) return false;
  final year = int.parse(match[1]!);
  final month = int.parse(match[2]!);
  final day = int.parse(match[3]!);
  final hour = int.parse(match[4]!);
  final minute = int.parse(match[5]!);
  final second = int.parse(match[6]!);
  final date = DateTime.utc(year, month, day);
  if (year < 1 || date.year != year || date.month != month || date.day != day) {
    return false;
  }
  if (hour > 23 || minute > 59 || second > 59) return false;
  final zone = match[8]!.toUpperCase();
  if (zone == 'Z') return true;
  final hours = int.parse(zone.substring(1, 3));
  final minutes = int.parse(zone.substring(4, 6));
  return hours <= 14 && minutes <= 59 && (hours != 14 || minutes == 0);
}

String _trainingBranchLabel(BranchRecord branch, String locale) {
  final localizedName = branch.names[locale]?.trim();
  if (localizedName != null && localizedName.isNotEmpty) return localizedName;
  final code = branch.code.trim();
  return code.isNotEmpty ? code : branch.id;
}

class TrainingSessionsPage extends ConsumerStatefulWidget {
  const TrainingSessionsPage({super.key, required this.company});

  final Company company;

  @override
  ConsumerState<TrainingSessionsPage> createState() => _TrainingSessionsPageState();
}

class _TrainingSessionsPageState extends ConsumerState<TrainingSessionsPage> {
  final _branchFilter = TextEditingController();
  List<BranchRecord> _branches = const [];
  bool _branchesLoaded = false;
  TrainingSessionsResult? _result;
  bool _loading = true;
  bool _scopeDirty = false;
  Object? _error;
  int _loadGeneration = 0;
  final Map<String, String> _pendingOperations = {};

  @override
  void initState() {
    super.initState();
    _load();
    _loadBranches();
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
        _scopeDirty = false;
      });
      return;
    }
    final scope = _branchFilter.text.trim();
    final isCompany = scope == _companyTrainingSessionScope ||
        scope.toLowerCase() == 'company';
    final branch = scope == _allTrainingSessionScopes || isCompany
        ? ''
        : scope;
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
        _scopeDirty = false;
      });
      return;
    }
    setState(() {
      _result = null;
      _error = null;
      _loading = true;
      _scopeDirty = false;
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

  void _invalidateLoadedScope(String _) {
    if (!mounted) return;
    setState(() {
      // Invalidate any in-flight response too, so an older request cannot
      // restore rows and capability flags after the scope field has changed.
      _loadGeneration++;
      _result = null;
      _error = null;
      _loading = false;
      _scopeDirty = true;
    });
  }

  Future<void> _loadBranches() async {
    final token = ref.read(sessionProvider);
    if (token == null) return;
    try {
      final result = await ref.read(hostProvider).listBranches(
        token,
        widget.company.id,
      );
      if (mounted) {
        setState(() {
          _branches = result.items;
          _branchesLoaded = true;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _branchesLoaded = false);
    }
  }

  String _branchDisplayName(String branchId, String locale) {
    for (final branch in _branches) {
      if (branch.id != branchId) continue;
      return _trainingBranchLabel(branch, locale);
    }
    return branchId;
  }

  String _signature(String action, Map<String, Object?> body, {int? version}) =>
      '$action:${version ?? ''}:${jsonEncode(body)}';

  Future<void> _createSession() async {
    if (!canManageCurrentScope) return;
    final token = ref.read(sessionProvider);
    if (token == null) return;
    final courses = await _loadCourses(token);
    if (courses == null || !mounted) return;
    final configuredCourses = courses
        .where((course) => course.trainingType != null)
        .toList(growable: false);
    if (configuredCourses.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(_sessionText(
            context,
            'لا توجد دورة بنوع تدريب محدد. حدّد النوع من كتالوج التدريب أولاً.',
            'No course has a configured training type. Set a course type in the training catalog first.',
            'Aucun cours n’a de type de formation configuré. Définissez d’abord le type dans le catalogue.',
          )),
        ),
      );
      return;
    }
    final draft = await showDialog<_SessionDraft>(
      context: context,
      builder: (_) => _SessionFormDialog(
        courses: configuredCourses,
        branches: _branches,
        companyScope: _isCompanyScope,
        scopeBranchId: _selectedBranchId,
      ),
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
    if (!canManageForSession(session)) return;
    final token = ref.read(sessionProvider);
    if (token == null) return;
    final courses = await _loadCourses(token);
    if (courses == null || !mounted) return;
    final selectableCourses = courses
        .where((course) =>
            course.trainingType != null || course.id == session.courseId)
        .toList(growable: false);
    final draft = await showDialog<_SessionDraft>(
      context: context,
      builder: (_) => _SessionFormDialog(
        session: session,
        courses: selectableCourses,
        branches: _branches,
        companyScope: _isCompanyScope,
        scopeBranchId: _selectedBranchId,
      ),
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

  Future<void> _manageSessionInstructors(
    TrainingSessionRecord session,
  ) async {
    await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(
            _sessionText(
              dialogContext,
              'مدربو الجلسة',
              'Session instructors',
              'Formateurs de la session',
            ),
          ),
          content: SizedBox(
            width: 620,
            child: SingleChildScrollView(
              child: TrainingSessionInstructorsPanel(
                key: ValueKey('session-instructors-${session.id}'),
                companyId: widget.company.id,
                sessionId: session.id,
                sessionVersion: session.version,
                canManage: canManageForSession,
                onSessionVersionChanged: (version) =>
                    _updateSessionVersion(session.id, version),
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text(_sessionText(dialogContext, 'إغلاق', 'Close', 'Fermer')),
            ),
          ],
        ),
      );
  }

  void _updateSessionVersion(String sessionId, int version) {
    final current = _result;
    if (!mounted || current == null) return;
    setState(() {
      _result = TrainingSessionsResult(
        sessions: [
          for (final session in current.sessions)
            if (session.id == sessionId)
              TrainingSessionRecord(
                id: session.id,
                courseId: session.courseId,
                branchId: session.branchId,
                deliveryMode: session.deliveryMode,
                location: session.location,
                startsAt: session.startsAt,
                endsAt: session.endsAt,
                capacity: session.capacity,
                trainingType: session.trainingType,
                status: session.status,
                version: version > session.version ? version : session.version,
                createdAt: session.createdAt,
                updatedAt: session.updatedAt,
              )
            else
              session,
        ],
        capabilities: current.capabilities,
      );
    });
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

  String? get _selectedBranchId {
    final scope = _branchFilter.text.trim();
    return scope.isEmpty || _isCompanyScope ? null : scope;
  }

  bool get _isCompanyScope =>
      _branchFilter.text.trim() == _companyTrainingSessionScope ||
      _branchFilter.text.trim().toLowerCase() == 'company';

  bool get canManageCurrentScope {
    final capabilities = _result?.capabilities;
    if (capabilities == null) return false;
    if (_isCompanyScope) return capabilities.canManageCompany;
    if (_selectedBranchId != null) return capabilities.canManage;
    return false;
  }

  bool canManageForSession(TrainingSessionRecord session) {
    final capabilities = _result?.capabilities;
    if (capabilities == null) return false;
    if (_isCompanyScope) {
      return capabilities.canManageCompany && session.branchId == null;
    }
    final branchId = _selectedBranchId;
    return branchId != null &&
        capabilities.canManage &&
        session.branchId == branchId;
  }

  bool canOpenRegistrationsForSession(TrainingSessionRecord session) {
    final capabilities = _result?.capabilities;
    if (capabilities == null) return false;
    final hasTrainingScope = capabilities.canRead ||
        capabilities.canManage ||
        capabilities.canManageCompany ||
        capabilities.canEnroll ||
        capabilities.canRecordAttendance ||
        capabilities.canReview;
    if (!hasTrainingScope) return false;
    if (_isCompanyScope) return session.branchId == null;
    final branchId = _selectedBranchId;
    if (branchId != null) return session.branchId == branchId;
    // The unfiltered session list is RLS-filtered; its capability envelope is
    // aggregate-only. The roster endpoint rechecks the session and employee
    // scope before returning any participant identifiers.
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final result = _result;
    final capabilities = result?.capabilities;
    // An unfiltered aggregate is for viewing only. Management requires an
    // explicit company-wide or branch scope and its matching server gate.
    final canManage = canManageCurrentScope;
    final canList = capabilities != null &&
        (capabilities.canRead ||
            capabilities.canManage ||
            capabilities.canManageCompany ||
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
                  child: _branchesLoaded && _branches.isNotEmpty
                      ? DropdownButtonFormField<String>(
                          key: const ValueKey('training-sessions-branch-picker'),
                          initialValue: _branchFilter.text == _companyTrainingSessionScope
                              ? _companyTrainingSessionScope
                              : _branches.any((branch) => branch.id == _branchFilter.text)
                              ? _branchFilter.text
                              : '',
                          decoration: InputDecoration(
                            labelText: _sessionText(context, 'تصفية حسب الفرع', 'Filter by branch', 'Filtrer par succursale'),
                            helperText: _sessionText(context, 'اختر فرعاً لإرسال نطاق صريح.', 'Choose a branch to send an explicit scope.', 'Choisissez une succursale pour envoyer un périmètre explicite.'),
                          ),
                          items: [
                            DropdownMenuItem(
                              value: _allTrainingSessionScopes,
                              child: Text(_sessionText(context, 'كل النطاقات المتاحة · عرض فقط', 'All available scope · view only', 'Tout le périmètre disponible · lecture seule')),
                            ),
                            if (_result?.capabilities.canManageCompany == true ||
                                _isCompanyScope)
                              DropdownMenuItem(
                                value: _companyTrainingSessionScope,
                                child: Text(_sessionText(context, 'نطاق الشركة', 'Company-wide scope', 'Périmètre entreprise')),
                              ),
                            for (final branch in _branches)
                              DropdownMenuItem(
                                value: branch.id,
                                child: Text(_trainingBranchLabel(branch, Localizations.localeOf(context).languageCode)),
                              ),
                          ],
                          onChanged: (value) {
                            _branchFilter.text = value ?? '';
                            _load();
                          },
                        )
                      : TextField(
                          key: const ValueKey('training-sessions-branch-filter'),
                          controller: _branchFilter,
                          textDirection: TextDirection.ltr,
                          decoration: InputDecoration(
                            labelText: _sessionText(context, 'تصفية حسب الفرع · UUID (اختياري)', 'Filter by branch · UUID (optional)', 'Filtrer par succursale · UUID (facultatif)'),
                            helperText: _result?.capabilities.canManageCompany == true
                                ? _sessionText(context, 'اتركه فارغاً للعرض فقط؛ أدخل company لاختيار نطاق الشركة.', 'Leave blank for view-only; enter company to select company-wide scope.', 'Laissez vide pour lecture seule ; saisissez company pour le périmètre entreprise.')
                                : _sessionText(context, 'اتركه فارغاً للعرض فقط أو أدخل معرّف فرع صالحاً.', 'Leave blank for view-only or enter a valid branch UUID.', 'Laissez vide pour lecture seule ou saisissez un UUID de succursale valide.'),
                          ),
                          onChanged: _invalidateLoadedScope,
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
    if (_scopeDirty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            _sessionText(
              context,
              'تغيّر نطاق الفرع. طبّق التصفية لتحميل الجلسات مجدداً.',
              'The branch scope changed. Apply the filter to load sessions again.',
              'Le périmètre de succursale a changé. Appliquez le filtre pour recharger les sessions.',
            ),
            textAlign: TextAlign.center,
          ),
        ),
      );
    }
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
    final sessions = _result!.sessions.where((session) {
      if (_isCompanyScope) return session.branchId == null;
      final branchId = _selectedBranchId;
      return branchId == null || session.branchId == branchId;
    }).toList();
    if (sessions.isEmpty) {
      return Center(
        child: Text(_sessionText(context, 'لا توجد جلسات في هذا النطاق.', 'No sessions are in this scope.', 'Aucune session dans ce périmètre.')),
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
      children: [
        for (final session in sessions)
          Builder(builder: (context) {
            final actions = <Widget>[];
            if (canOpenRegistrationsForSession(session)) {
              actions.add(IconButton(
                key: ValueKey('training-session-registrations-${session.id}'),
                tooltip: _sessionText(
                  context,
                  'التسجيلات والحضور والنتائج',
                  'Registrations and outcomes',
                  'Inscriptions et résultats',
                ),
                onPressed: () => Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (_) => TrainingRegistrationsPage(
                      company: widget.company,
                      sessionId: session.id,
                      sessionStatus: session.status,
                    ),
                  ),
                ),
                icon: const Icon(Icons.groups_outlined),
              ));
            }
            if (canManageForSession(session)) {
              actions.add(IconButton(
                key: ValueKey('training-session-instructors-${session.id}'),
                tooltip: _sessionText(
                  context,
                  'إدارة مدربي الجلسة',
                  'Manage session instructors',
                  'Gérer les formateurs de la session',
                ),
                onPressed: () => _manageSessionInstructors(session),
                icon: const Icon(Icons.group_add_outlined),
              ));
              actions.add(IconButton(
                key: ValueKey('training-session-edit-${session.id}'),
                tooltip: _sessionText(context, 'تعديل الجلسة', 'Edit session', 'Modifier la session'),
                onPressed: () => _editSession(session),
                icon: const Icon(Icons.edit_outlined),
              ));
            }
            return Card(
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
                      '${_sessionText(context, 'لقطة نوع التدريب', 'Training type snapshot', 'Instantané du type de formation')}: ${_sessionTrainingTypeLabel(context, session.trainingType)}',
                      key: ValueKey('training-session-type-${session.id}'),
                    ),
                    Text(
                      session.branchId == null
                          ? _sessionText(context, 'النطاق: الشركة', 'Scope: company-wide', 'Périmètre : entreprise entière')
                          : '${_sessionText(context, 'الفرع', 'Branch', 'Succursale')}: ${_branchDisplayName(session.branchId!, Localizations.localeOf(context).languageCode)}',
                    ),
                    if (session.location?.trim().isNotEmpty == true)
                      Text('${_sessionText(context, 'الموقع', 'Location', 'Lieu')}: ${session.location}'),
                    Text(
                      session.capacity == null
                          ? _sessionText(context, 'السعة: غير محددة', 'Capacity: not specified', 'Capacité : non précisée')
                          : '${_sessionText(context, 'السعة', 'Capacity', 'Capacité')}: ${session.capacity}',
                      textDirection: TextDirection.ltr,
                    ),
                  ],
                ),
                trailing: actions.isEmpty
                    ? null
                    : Row(mainAxisSize: MainAxisSize.min, children: actions),
              ),
            );
          }),
      ],
    );
  }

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
  const _SessionFormDialog({
    this.session,
    required this.courses,
    required this.branches,
    required this.companyScope,
    required this.scopeBranchId,
  });
  final TrainingSessionRecord? session;
  final List<TrainingCourseRecord> courses;
  final List<BranchRecord> branches;
  final bool companyScope;
  final String? scopeBranchId;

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
    _branch.text = session?.branchId ?? widget.scopeBranchId ?? '';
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
    return _validSessionTimestamp(value)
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
    final currentStatus = widget.session?.status;
    final statuses = !isEditing
        ? const [TrainingSessionStatus.draft, TrainingSessionStatus.scheduled]
        : switch (currentStatus) {
            'draft' => const [
              TrainingSessionStatus.draft,
              TrainingSessionStatus.scheduled,
              TrainingSessionStatus.cancelled,
            ],
            'scheduled' => const [
              TrainingSessionStatus.scheduled,
              TrainingSessionStatus.cancelled,
              TrainingSessionStatus.completed,
            ],
            'cancelled' => const [TrainingSessionStatus.cancelled],
            'completed' => const [TrainingSessionStatus.completed],
            _ => const <TrainingSessionStatus>[],
          };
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
                      DropdownMenuItem(
                        value: course.id,
                        child: Text(
                          '${course.name(Localizations.localeOf(context).languageCode)} · ${_sessionTrainingTypeLabel(context, course.trainingType)}',
                        ),
                      ),
                  ],
                  onChanged: (value) => setState(() => _courseId = value),
                ),
                DropdownButtonFormField<_SessionBranchMode>(
                  key: const ValueKey('training-session-branch-mode'),
                  initialValue: _branchMode,
                  decoration: InputDecoration(labelText: _sessionText(context, 'نطاق الفرع *', 'Branch scope *', 'Périmètre de succursale *')),
                  validator: (value) => value == null ? _required(null) : null,
                  items: [
                    if (widget.companyScope)
                      DropdownMenuItem(value: _SessionBranchMode.company, child: Text(_sessionText(context, 'على مستوى الشركة (null)', 'Company-wide (null)', 'Entreprise entière (null)')))
                    else
                      DropdownMenuItem(value: _SessionBranchMode.branch, child: Text(_sessionText(context, 'الفرع المحدد أعلاه', 'The selected branch above', 'La succursale sélectionnée ci-dessus'))),
                  ],
                  onChanged: (value) => setState(() => _branchMode = value),
                ),
                if (_branchMode == _SessionBranchMode.branch)
                  widget.branches.any((branch) => branch.id == widget.scopeBranchId)
                      ? DropdownButtonFormField<String>(
                          key: const ValueKey('training-session-branch-picker'),
                          initialValue: widget.branches.any((branch) => branch.id == widget.scopeBranchId)
                              ? widget.scopeBranchId
                              : null,
                          decoration: InputDecoration(labelText: _sessionText(context, 'الفرع *', 'Branch *', 'Succursale *')),
                          validator: (value) => value == null ? _required(null) : null,
                          items: [
                            for (final branch in widget.branches.where((branch) => branch.id == widget.scopeBranchId))
                              DropdownMenuItem(
                                value: branch.id,
                                child: Text(_trainingBranchLabel(branch, Localizations.localeOf(context).languageCode)),
                              ),
                          ],
                          onChanged: (value) {
                            if (value != null) setState(() => _branch.text = value);
                          },
                        )
                      : _field(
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
