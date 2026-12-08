import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/providers.dart';
import '../data/branch_record.dart';
import '../data/host_client.dart';
import '../data/training_session_instructor_client.dart';

String _assignmentText(BuildContext context, String ar, String en, String fr) =>
    switch (Localizations.localeOf(context).languageCode) {
      'ar' => ar,
      'fr' => fr,
      _ => en,
    };

String _assignmentError(BuildContext context, Object error) => switch (error) {
  HostError(reason: ApiFailure.unauthorized) => _assignmentText(
    context,
    'انتهت الجلسة. سجّل الدخول مجدداً.',
    'Your session ended. Sign in again.',
    'Votre session a expiré. Reconnectez-vous.',
  ),
  HostError(reason: ApiFailure.forbidden) => _assignmentText(
    context,
    'لا تملك صلاحية إدارة مدربي هذه الجلسة.',
    'You cannot manage instructors for this session.',
    'Vous ne pouvez pas gérer les formateurs de cette session.',
  ),
  HostError(reason: ApiFailure.conflict) => _assignmentText(
    context,
    'تغيّرت التعيينات. تم تحديث القائمة؛ راجعها قبل المحاولة مجدداً.',
    'Assignments changed. The list was refreshed; review it before retrying.',
    'Les affectations ont changé. La liste a été actualisée; vérifiez-la avant de réessayer.',
  ),
  _ => _assignmentText(
    context,
    'تعذّر تحميل المدربين أو حفظ التعيين.',
    'Instructors could not be loaded or the assignment could not be saved.',
    'Impossible de charger les formateurs ou d’enregistrer l’affectation.',
  ),
};

String _instructorStatusLabel(BuildContext context, String status) => switch (status) {
  'active' => _assignmentText(context, 'نشط', 'Active', 'Actif'),
  'archived' => _assignmentText(context, 'مؤرشف', 'Archived', 'Archivé'),
  _ => _assignmentText(context, 'حالة غير متاحة', 'Status unavailable', 'Statut indisponible'),
};

/// Embeddable, add-only instructor assignment panel for a training session.
/// The containing session page supplies its current manage capability and
/// receives the server's updated session version after a successful write.
class TrainingSessionInstructorsPanel extends ConsumerStatefulWidget {
  const TrainingSessionInstructorsPanel({
    super.key,
    required this.companyId,
    required this.sessionId,
    required this.sessionVersion,
    required this.canManage,
    this.onSessionVersionChanged,
  });

  final String companyId;
  final String sessionId;
  final int sessionVersion;
  final bool canManage;
  final ValueChanged<int>? onSessionVersionChanged;

  @override
  ConsumerState<TrainingSessionInstructorsPanel> createState() =>
      _TrainingSessionInstructorsPanelState();
}

class _TrainingSessionInstructorsPanelState
    extends ConsumerState<TrainingSessionInstructorsPanel> {
  SessionInstructorRoster? _roster;
  List<SessionInstructorRecord> _catalog = const [];
  String? _selectedInstructorId;
  final Map<String, String> _pendingOperationIds = {};
  bool _loading = true;
  bool _catalogLoading = false;
  bool _saving = false;
  Object? _error;
  int _generation = 0;

  TrainingSessionInstructorClient get _client =>
      TrainingSessionInstructorClient(ref.read(hostProvider));

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant TrainingSessionInstructorsPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.companyId != widget.companyId ||
        oldWidget.sessionId != widget.sessionId) {
      _roster = null;
      _catalog = const [];
      _selectedInstructorId = null;
      _pendingOperationIds.clear();
      _load();
    }
  }

  Future<void> _load() async {
    final generation = ++_generation;
    final token = ref.read(sessionProvider);
    if (token == null) {
      setState(() {
        _roster = null;
        _error = const HostError(ApiFailure.unauthorized);
        _loading = false;
      });
      return;
    }
    setState(() {
      _roster = null;
      _catalog = const [];
      _error = null;
      _loading = true;
      _catalogLoading = widget.canManage;
    });
    try {
      final roster = await _client.list(
        token,
        widget.companyId,
        widget.sessionId,
      );
      if (!mounted || generation != _generation) return;
      setState(() => _roster = roster);
      if (widget.canManage && roster.capabilities.canManage) {
        try {
          final catalog = await _client.activeCatalog(token, widget.companyId);
          if (mounted && generation == _generation) {
            setState(() => _catalog = catalog);
          }
        } catch (error) {
          if (mounted && generation == _generation) {
            setState(() => _error = error);
          }
        }
      }
    } catch (error) {
      if (mounted && generation == _generation) {
        setState(() {
          _roster = null;
          _error = error;
        });
      }
    } finally {
      if (mounted && generation == _generation) {
        setState(() {
          _loading = false;
          _catalogLoading = false;
        });
      }
    }
  }

  Future<void> _assign() async {
    final instructorId = _selectedInstructorId;
    final token = ref.read(sessionProvider);
    final roster = _roster;
    if (token == null ||
        instructorId == null ||
        roster == null ||
        !widget.canManage ||
        !roster.capabilities.canManage) {
      return;
    }
    final operationId = _pendingOperationIds.putIfAbsent(
      instructorId,
      newOperationId,
    );
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final result = await _client.assign(
        token,
        widget.companyId,
        widget.sessionId,
        instructorId,
        operationId,
      );
      _pendingOperationIds.remove(instructorId);
      widget.onSessionVersionChanged?.call(
        result.sessionVersion > widget.sessionVersion
            ? result.sessionVersion
            : widget.sessionVersion,
      );
      _selectedInstructorId = null;
      await _load();
    } catch (error) {
      if (error is HostError && error.reason == ApiFailure.conflict) {
        _pendingOperationIds.remove(instructorId);
        await _load();
      }
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final locale = Localizations.localeOf(context).languageCode;
    final roster = _roster;
    final assignedIds = roster?.instructors.map((row) => row.id).toSet() ?? {};
    final candidates = _catalog
        .where((row) => !assignedIds.contains(row.id))
        .toList();
    final canAssign = widget.canManage &&
        roster?.capabilities.canManage == true &&
        !_loading &&
        !_catalogLoading &&
        !_saving &&
        _selectedInstructorId != null &&
        candidates.isNotEmpty;

    return Card(
      key: ValueKey('training-session-instructors-${widget.sessionId}'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _assignmentText(context, 'المدربون المعيّنون', 'Assigned instructors', 'Formateurs affectés'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            if (_loading)
              const LinearProgressIndicator()
            else if (roster == null && _error != null)
              Text(
                _assignmentError(context, _error!),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              )
            else if (roster != null && roster.instructors.isEmpty)
              Text(_assignmentText(context, 'لا يوجد مدربون معيّنون.', 'No instructors are assigned.', 'Aucun formateur n’est affecté.'))
            else if (roster != null)
              ...roster.instructors.map(
                (row) => ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.person_outline),
                  title: Text(row.name(locale)),
                  subtitle: Text(
                    '${_instructorStatusLabel(context, row.status)} · ${_assignmentText(context, 'إصدار سجل المدرب', 'Instructor version', 'Version du formateur')} ${row.version}',
                  ),
                ),
              ),
            if (_error != null && roster != null) ...[
              const SizedBox(height: 6),
              Text(
                _assignmentError(context, _error!),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
            if (widget.canManage && roster?.capabilities.canManage == true) ...[
              const Divider(),
              if (_catalogLoading)
                const LinearProgressIndicator()
              else if (_catalog.isEmpty)
                Text(_assignmentText(context, 'لا يوجد مدربون نشطون متاحون في كتالوج الشركة.', 'No active instructors are available in the company catalog.', 'Aucun formateur actif n’est disponible dans le catalogue de l’entreprise.'))
              else if (candidates.isEmpty)
                Text(_assignmentText(context, 'تم تعيين جميع المدربين النشطين.', 'All active instructors are already assigned.', 'Tous les formateurs actifs sont déjà affectés.'))
              else
                Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        value: candidates.any((row) => row.id == _selectedInstructorId)
                            ? _selectedInstructorId
                            : null,
                        decoration: InputDecoration(
                          labelText: _assignmentText(context, 'إضافة مدرب نشط', 'Add active instructor', 'Ajouter un formateur actif'),
                        ),
                        items: [
                          for (final row in candidates)
                            DropdownMenuItem(
                              value: row.id,
                              child: Text(row.name(locale)),
                            ),
                        ],
                        onChanged: _saving
                            ? null
                            : (value) => setState(() => _selectedInstructorId = value),
                      ),
                    ),
                    const SizedBox(width: 12),
                    FilledButton.icon(
                      onPressed: canAssign ? _assign : null,
                      icon: _saving
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.person_add_alt_1),
                      label: Text(_assignmentText(context, 'تعيين', 'Assign', 'Affecter')),
                    ),
                  ],
                ),
            ],
          ],
        ),
      ),
    );
  }
}
