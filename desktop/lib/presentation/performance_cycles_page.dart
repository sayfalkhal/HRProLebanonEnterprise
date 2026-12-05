import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/providers.dart';
import '../data/branch_record.dart';
import '../data/host_client.dart';
import '../data/performance_cycle_client.dart';

String _cycleText(BuildContext context, String ar, String en, String fr) =>
    switch (Localizations.localeOf(context).languageCode) {
      'ar' => ar,
      'fr' => fr,
      _ => en,
    };

String _cycleStatus(BuildContext context, String status) => switch (status) {
  'draft' => _cycleText(context, 'مسودة', 'Draft', 'Brouillon'),
  'open' => _cycleText(context, 'مفتوحة', 'Open', 'Ouverte'),
  'closed' => _cycleText(context, 'مغلقة', 'Closed', 'Fermée'),
  _ => _cycleText(context, 'حالة غير معروفة', 'Unknown status', 'État inconnu'),
};

String _cycleEventAction(BuildContext context, String action) => switch (action) {
  'created' => _cycleText(context, 'إنشاء الدورة', 'Cycle created', 'Cycle créée'),
  'subject_assigned' => _cycleText(context, 'تعيين مشارك', 'Participant assigned', 'Participant attribué'),
  'opened' => _cycleText(context, 'فتح الدورة', 'Cycle opened', 'Cycle ouverte'),
  'closed' => _cycleText(context, 'إغلاق الدورة', 'Cycle closed', 'Cycle fermée'),
  _ => _cycleText(context, 'تم تسجيل تغيير', 'Change recorded', 'Modification enregistrée'),
};

bool _cycleUuid(String value) => RegExp(
  r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
).hasMatch(value.trim());

bool _cycleDate(String value) {
  if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) return false;
  final parsed = DateTime.tryParse(value);
  return parsed != null && parsed.toIso8601String().substring(0, 10) == value;
}

class _InvalidCycleBranch implements Exception {
  const _InvalidCycleBranch();
}

class _DuplicateCycleSubject implements Exception {
  const _DuplicateCycleSubject();
}

class PerformanceCyclesPage extends ConsumerStatefulWidget {
  const PerformanceCyclesPage({
    super.key,
    required this.company,
    this.client,
  });

  final Company company;
  final PerformanceCycleClient? client;

  @override
  ConsumerState<PerformanceCyclesPage> createState() =>
      _PerformanceCyclesPageState();
}

class _PerformanceCyclesPageState extends ConsumerState<PerformanceCyclesPage> {
  final _branch = TextEditingController();
  final _pendingOperations = <String, String>{};
  PerformanceCycleListResult? _result;
  PerformanceCycleDetail? _detail;
  Object? _error;
  String? _loadedScope;
  bool _loading = true;
  bool _detailLoading = false;
  bool _saving = false;
  int _generation = 0;

  PerformanceCycleClient get _client =>
      widget.client ?? PerformanceCycleHttpClient(ref.read(hostProvider));

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _branch.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final generation = ++_generation;
    final scope = _branch.text.trim();
    _loadedScope = null;
    if (scope.isNotEmpty && !_cycleUuid(scope)) {
      setState(() {
        _result = null;
        _detail = null;
        _detailLoading = false;
        _error = const _InvalidCycleBranch();
        _loading = false;
      });
      return;
    }
    final token = ref.read(sessionProvider);
    if (token == null) {
      setState(() {
        _result = null;
        _detail = null;
        _detailLoading = false;
        _error = const HostError(ApiFailure.unauthorized);
        _loading = false;
      });
      return;
    }
    setState(() {
      _result = null;
      _detail = null;
      _detailLoading = false;
      _error = null;
      _loading = true;
    });
    try {
      final result = await _client.list(
        token,
        widget.company.id,
        branchId: scope.isEmpty ? null : scope,
      );
      if (!mounted || generation != _generation) return;
      setState(() {
        _result = result.canRead ? result : null;
        _loadedScope = result.canRead ? scope : null;
        _error = result.canRead ? null : const HostError(ApiFailure.forbidden);
      });
    } catch (error) {
      if (mounted && generation == _generation) {
        setState(() {
          _result = null;
          _detail = null;
          _error = error;
        });
      }
    } finally {
      if (mounted && generation == _generation) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _loadDetail(PerformanceCycleRecord cycle) async {
    final token = ref.read(sessionProvider);
    if (token == null) {
      setState(() {
        _detail = null;
        _error = const HostError(ApiFailure.unauthorized);
      });
      return;
    }
    if (_result?.canManage != true) {
      setState(() => _detail = null);
      return;
    }
    final generation = ++_generation;
    setState(() {
      _detail = null;
      _error = null;
      _detailLoading = true;
    });
    try {
      final detail = await _client.detail(token, widget.company.id, cycle.id);
      if (mounted && generation == _generation) setState(() => _detail = detail);
    } catch (error) {
      if (mounted && generation == _generation) {
        setState(() {
          _detail = null;
          _error = error;
        });
      }
    } finally {
      if (mounted && generation == _generation) {
        setState(() => _detailLoading = false);
      }
    }
  }

  String _operationFor(String signature) => _pendingOperations.putIfAbsent(
    signature,
    newOperationId,
  );

  void _clearOperation(String signature) => _pendingOperations.remove(signature);

  bool get _scopeIsCurrent =>
      _loadedScope != null && _loadedScope == _branch.text.trim();

  void _invalidateLoadedScope(String value) {
    if (_loadedScope == value.trim()) return;
    setState(() {
      ++_generation;
      _loadedScope = null;
      _result = null;
      _detail = null;
      _error = null;
      _loading = false;
      _detailLoading = false;
    });
  }

  String _errorText(Object error) => switch (error) {
    HostError(reason: ApiFailure.unauthorized) => _cycleText(context, 'انتهت الجلسة. سجّل الدخول مجدداً.', 'Your session ended. Sign in again.', 'Votre session a expiré. Reconnectez-vous.'),
    HostError(reason: ApiFailure.forbidden) => _cycleText(context, 'لا تملك صلاحية الوصول إلى هذه الدورة أو نطاقها.', 'You cannot access this cycle or its scope.', 'Vous ne pouvez pas accéder à ce cycle ou à son périmètre.'),
    HostError(reason: ApiFailure.conflict) => _cycleText(context, 'تغيّرت الدورة. أعد تحميلها قبل المحاولة.', 'The cycle changed. Reload it before retrying.', 'Le cycle a changé. Rechargez-le avant de réessayer.'),
    _InvalidCycleBranch() => _cycleText(context, 'أدخل معرّف فرع صالحاً بصيغة UUID.', 'Enter one valid branch UUID.', 'Saisissez un UUID de succursale valide.'),
    _DuplicateCycleSubject() => _cycleText(context, 'هذا الموظف معيّن مسبقاً في الدورة.', 'This employee is already assigned to the cycle.', 'Cet employé est déjà attribué à ce cycle.'),
    FormatException() => _cycleText(context, 'استجابة الخادم غير صالحة.', 'The server response was invalid.', 'La réponse du serveur est invalide.'),
    _ => _cycleText(context, 'تعذّر إكمال الطلب.', 'The request could not be completed.', 'La demande n’a pas pu aboutir.'),
  };

  Future<void> _createCycle() async {
    if (!_scopeIsCurrent || _result?.canManage != true || _saving) return;
    final draft = await showDialog<_CycleDraft>(
      context: context,
      builder: (context) => _CreateCycleDialog(
        branchId: _branch.text.trim().isEmpty ? null : _branch.text.trim(),
      ),
    );
    if (draft == null || !mounted || !_scopeIsCurrent) return;
    final token = ref.read(sessionProvider);
    if (token == null) return;
    final body = {
      'branch_id': draft.branchId,
      'title': draft.title,
      'period_start': draft.periodStart,
      'period_end': draft.periodEnd,
    };
    final signature = 'create:${jsonEncode(body)}';
    setState(() => _saving = true);
    try {
      await _client.create(
        token,
        widget.company.id,
        title: draft.title,
        periodStart: draft.periodStart,
        periodEnd: draft.periodEnd,
        branchId: draft.branchId,
        operationId: _operationFor(signature),
      );
      _clearOperation(signature);
      await _load();
    } catch (error) {
      if (mounted) {
        setState(() {
          _result = null;
          _detail = null;
          _error = error;
        });
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _assignSubject() async {
    final detail = _detail;
    if (detail == null ||
        !_scopeIsCurrent ||
        _result?.canManage != true ||
        detail.cycle.status != 'draft' ||
        _saving) {
      return;
    }
    final draft = await showDialog<_SubjectDraft>(
      context: context,
      builder: (context) => const _AssignSubjectDialog(),
    );
    if (draft == null || !mounted || !_scopeIsCurrent || _result?.canManage != true) {
      return;
    }
    if (detail.subjects.any((subject) => subject.employeeId == draft.employeeId)) {
      setState(() {
        _detail = null;
        _error = const _DuplicateCycleSubject();
      });
      return;
    }
    final token = ref.read(sessionProvider);
    if (token == null) return;
    final body = {
      'employee_id': draft.employeeId,
      'reviewer_user_ids': draft.reviewerUserIds,
    };
    final signature = 'assign:${detail.cycle.id}:${detail.cycle.version}:${jsonEncode(body)}';
    setState(() => _saving = true);
    try {
      await _client.assignSubject(
        token,
        widget.company.id,
        detail.cycle.id,
        employeeId: draft.employeeId,
        reviewerUserIds: draft.reviewerUserIds,
        version: detail.cycle.version,
        operationId: _operationFor(signature),
      );
      _clearOperation(signature);
      await _load();
      final refreshed = _result?.cycles
          .where((cycle) => cycle.id == detail.cycle.id)
          .firstOrNull;
      if (refreshed != null) await _loadDetail(refreshed);
    } catch (error) {
      if (mounted) {
        setState(() {
          _result = null;
          _detail = null;
          _error = error;
        });
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _transition(String action) async {
    final detail = _detail;
    if (detail == null ||
        !_scopeIsCurrent ||
        _result?.canManage != true ||
        _saving) {
      return;
    }
    if (action == 'open' &&
        (detail.cycle.status != 'draft' || detail.subjects.isEmpty)) {
      return;
    }
    if (action == 'close' && detail.cycle.status != 'open') return;
    final token = ref.read(sessionProvider);
    if (token == null) return;
    final signature = '$action:${detail.cycle.id}:${detail.cycle.version}';
    setState(() => _saving = true);
    try {
      await _client.transition(
        token,
        widget.company.id,
        detail.cycle.id,
        action: action,
        version: detail.cycle.version,
        operationId: _operationFor(signature),
      );
      _clearOperation(signature);
      await _load();
      final refreshed = _result?.cycles
          .where((cycle) => cycle.id == detail.cycle.id)
          .firstOrNull;
      if (refreshed != null) await _loadDetail(refreshed);
    } catch (error) {
      if (mounted) {
        setState(() {
          _result = null;
          _detail = null;
          _error = error;
        });
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(_cycleText(context, 'دورات تقييم الأداء', 'Performance cycles', 'Cycles d’évaluation')),
      actions: [
        IconButton(
          tooltip: _cycleText(context, 'تحديث', 'Refresh', 'Actualiser'),
          onPressed: _loading ? null : _load,
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1050),
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Text(
              _cycleText(context, 'كل قراءة وكتابة يعاد تفويضها على الخادم ضمن شركة أو فرع واحد محدد.', 'Every read and write is reauthorized by the server within one explicit company or branch scope.', 'Chaque lecture et écriture est réautorisée par le serveur dans un périmètre explicite d’entreprise ou de succursale.'),
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const ValueKey('performance-cycle-branch-scope'),
                    controller: _branch,
                    decoration: InputDecoration(
                      labelText: _cycleText(context, 'معرّف الفرع (اتركه فارغاً لنطاق الشركة)', 'Branch UUID (leave empty for company scope)', 'UUID de succursale (laisser vide pour l’entreprise)'),
                      border: const OutlineInputBorder(),
                    ),
                    onChanged: _invalidateLoadedScope,
                    onSubmitted: (_) => _load(),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton.tonal(
                  onPressed: _loading ? null : _load,
                  child: Text(_cycleText(context, 'عرض', 'Load', 'Charger')),
                ),
              ],
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              MaterialBanner(
                content: Text(_errorText(_error!)),
                actions: [
                  TextButton(
                    onPressed: _loading ? null : _load,
                    child: Text(_cycleText(context, 'إعادة المحاولة', 'Retry', 'Réessayer')),
                  ),
                ],
              ),
            ],
            if (_loading) const LinearProgressIndicator(),
            if (_result case final result?) ...[
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      _cycleText(context, 'الدورات (${result.cycles.length})', 'Cycles (${result.cycles.length})', 'Cycles (${result.cycles.length})'),
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  if (result.canManage && result.canRead)
                    FilledButton.icon(
                      onPressed: _saving ? null : _createCycle,
                      icon: const Icon(Icons.add),
                      label: Text(_cycleText(context, 'دورة جديدة', 'New cycle', 'Nouveau cycle')),
                    ),
                ],
              ),
              if (result.cycles.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 20),
                  child: Text(_cycleText(context, 'لا توجد دورات في هذا النطاق.', 'No cycles in this scope.', 'Aucun cycle dans ce périmètre.')),
                ),
              for (final cycle in result.cycles)
                Card(
                  child: ListTile(
                    key: ValueKey('performance-cycle-${cycle.id}'),
                    title: Text(cycle.title),
                    subtitle: Text('${cycle.periodStart} – ${cycle.periodEnd} · ${_cycleStatus(context, cycle.status)} · v${cycle.version}'),
                    trailing: result.canManage && result.canRead
                        ? const Icon(Icons.chevron_right)
                        : null,
                    onTap: result.canManage && result.canRead
                        ? () => _loadDetail(cycle)
                        : null,
                  ),
                ),
            ],
            if (_detailLoading) ...[
              const SizedBox(height: 12),
              const LinearProgressIndicator(),
            ],
            if (_detail case final detail?) ...[
              const Divider(height: 32),
              Row(
                children: [
                  Expanded(
                    child: Text(detail.cycle.title, style: Theme.of(context).textTheme.titleLarge),
                  ),
                  if (detail.cycle.status == 'draft')
                    OutlinedButton.icon(
                      onPressed: _saving ? null : _assignSubject,
                      icon: const Icon(Icons.person_add_alt_1),
                      label: Text(_cycleText(context, 'تعيين موظف', 'Assign employee', 'Attribuer un employé')),
                    ),
                  const SizedBox(width: 8),
                  if (detail.cycle.status == 'draft' && detail.subjects.isNotEmpty)
                    FilledButton(
                      onPressed: _saving ? null : () => _transition('open'),
                      child: Text(_cycleText(context, 'فتح الدورة', 'Open cycle', 'Ouvrir le cycle')),
                    ),
                  if (detail.cycle.status == 'open')
                    FilledButton.tonal(
                      onPressed: _saving ? null : () => _transition('close'),
                      child: Text(_cycleText(context, 'إغلاق الدورة', 'Close cycle', 'Fermer le cycle')),
                    ),
                ],
              ),
              Text('${_cycleStatus(context, detail.cycle.status)} · v${detail.cycle.version}'),
              const SizedBox(height: 12),
              Text(
                _cycleText(context, 'المشاركون (${detail.subjects.length})', 'Participants (${detail.subjects.length})', 'Participants (${detail.subjects.length})'),
                style: Theme.of(context).textTheme.titleMedium,
              ),
              for (final subject in detail.subjects)
                ListTile(
                  leading: const Icon(Icons.badge_outlined),
                  title: Text(_cycleText(context, 'معرّف الموظف: ${subject.employeeId}', 'Employee ID: ${subject.employeeId}', 'ID employé : ${subject.employeeId}')),
                  subtitle: Text(_cycleText(context, '${subject.reviewerUserIds.length} مراجع معيّن · إصدار التعيين ${subject.assignmentVersion}', '${subject.reviewerUserIds.length} assigned reviewers · assignment v${subject.assignmentVersion}', '${subject.reviewerUserIds.length} évaluateurs attribués · affectation v${subject.assignmentVersion}')),
                ),
              if (detail.subjects.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(_cycleText(context, 'أضف مشاركاً واحداً على الأقل قبل فتح الدورة.', 'Assign at least one participant before opening the cycle.', 'Attribuez au moins un participant avant d’ouvrir le cycle.')),
                ),
              const SizedBox(height: 12),
              Text(_cycleText(context, 'سجل تغييرات الدورة', 'Cycle change history', 'Historique des changements'), style: Theme.of(context).textTheme.titleMedium),
              for (final event in detail.events)
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.history),
                  title: Text(_cycleEventAction(context, event.action)),
                  subtitle: Text('${event.recordedAt} · v${event.version}'),
                ),
              const SizedBox(height: 8),
              Text(
                _cycleText(context, 'هذه الشاشة تدير الفترات والتعيينات فقط؛ لا تعرض تقييمات أو ملاحظات مراجعة أو درجات أو آثاراً على التعويض.', 'This screen manages periods and assignments only; it does not expose assessments, review notes, scores, or compensation effects.', 'Cet écran gère uniquement les périodes et les affectations; il n’affiche ni évaluations, ni commentaires de révision, ni scores, ni effets sur la rémunération.'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ],
        ),
      ),
    ),
  );
}

class _CycleDraft {
  const _CycleDraft({
    required this.title,
    required this.periodStart,
    required this.periodEnd,
    required this.branchId,
  });
  final String title;
  final String periodStart;
  final String periodEnd;
  final String? branchId;
}

class _CreateCycleDialog extends StatefulWidget {
  const _CreateCycleDialog({required this.branchId});
  final String? branchId;

  @override
  State<_CreateCycleDialog> createState() => _CreateCycleDialogState();
}

class _CreateCycleDialogState extends State<_CreateCycleDialog> {
  final _form = GlobalKey<FormState>();
  final _title = TextEditingController();
  final _start = TextEditingController();
  final _end = TextEditingController();

  @override
  void dispose() {
    _title.dispose();
    _start.dispose();
    _end.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(_cycleText(context, 'إنشاء دورة', 'Create cycle', 'Créer un cycle')),
    content: Form(
      key: _form,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextFormField(
            key: const ValueKey('performance-cycle-title'),
            controller: _title,
            decoration: InputDecoration(labelText: _cycleText(context, 'اسم الدورة', 'Cycle title', 'Titre du cycle')),
            validator: (value) => value == null || value.trim().isEmpty
                ? _cycleText(context, 'أدخل الاسم.', 'Enter a title.', 'Saisissez un titre.')
                : null,
          ),
          TextFormField(
            key: const ValueKey('performance-cycle-start'),
            controller: _start,
            decoration: InputDecoration(labelText: _cycleText(context, 'بداية الفترة (YYYY-MM-DD)', 'Period start (YYYY-MM-DD)', 'Début de période (AAAA-MM-JJ)')),
            validator: (value) => value == null || !_cycleDate(value.trim())
                ? _cycleText(context, 'تاريخ البداية غير صالح.', 'Enter a valid start date.', 'Saisissez une date de début valide.')
                : null,
          ),
          TextFormField(
            key: const ValueKey('performance-cycle-end'),
            controller: _end,
            decoration: InputDecoration(labelText: _cycleText(context, 'نهاية الفترة (YYYY-MM-DD)', 'Period end (YYYY-MM-DD)', 'Fin de période (AAAA-MM-JJ)')),
            validator: (value) {
              final end = value?.trim() ?? '';
              if (!_cycleDate(end)) return _cycleText(context, 'تاريخ النهاية غير صالح.', 'Enter a valid end date.', 'Saisissez une date de fin valide.');
              if (_cycleDate(_start.text.trim()) && end.compareTo(_start.text.trim()) < 0) {
                return _cycleText(context, 'يجب ألا تسبق النهاية البداية.', 'The end date must not precede the start date.', 'La fin ne peut pas précéder le début.');
              }
              return null;
            },
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(_cycleText(context, 'إلغاء', 'Cancel', 'Annuler')),
      ),
      FilledButton(
        onPressed: () {
          if (!_form.currentState!.validate()) return;
          Navigator.pop(
            context,
            _CycleDraft(
              title: _title.text.trim(),
              periodStart: _start.text.trim(),
              periodEnd: _end.text.trim(),
              branchId: widget.branchId,
            ),
          );
        },
        child: Text(_cycleText(context, 'إنشاء', 'Create', 'Créer')),
      ),
    ],
  );
}

class _SubjectDraft {
  const _SubjectDraft({required this.employeeId, required this.reviewerUserIds});
  final String employeeId;
  final List<String> reviewerUserIds;
}

class _AssignSubjectDialog extends StatefulWidget {
  const _AssignSubjectDialog();

  @override
  State<_AssignSubjectDialog> createState() => _AssignSubjectDialogState();
}

class _AssignSubjectDialogState extends State<_AssignSubjectDialog> {
  final _form = GlobalKey<FormState>();
  final _employee = TextEditingController();
  final _reviewers = TextEditingController();

  @override
  void dispose() {
    _employee.dispose();
    _reviewers.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(_cycleText(context, 'تعيين مشارك ومراجعين', 'Assign participant and reviewers', 'Attribuer le participant et les évaluateurs')),
    content: Form(
      key: _form,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextFormField(
            key: const ValueKey('performance-cycle-employee-id'),
            controller: _employee,
            decoration: InputDecoration(labelText: _cycleText(context, 'معرّف الموظف (UUID)', 'Employee UUID', 'UUID de l’employé')),
            validator: (value) => !_cycleUuid(value?.trim() ?? '')
                ? _cycleText(context, 'أدخل معرّف موظف صالحاً.', 'Enter a valid employee UUID.', 'Saisissez un UUID d’employé valide.')
                : null,
          ),
          TextFormField(
            key: const ValueKey('performance-cycle-reviewers'),
            controller: _reviewers,
            maxLines: 3,
            decoration: InputDecoration(labelText: _cycleText(context, 'معرّفات المستخدمين المراجعين (UUID، مفصولة بفاصلة)', 'Reviewer user UUIDs (comma separated)', 'UUID des évaluateurs (séparés par des virgules)')),
            validator: (value) {
              final ids = (value ?? '').split(RegExp(r'[,\n]')).map((id) => id.trim()).where((id) => id.isNotEmpty).toList();
              if (ids.isEmpty || ids.any((id) => !_cycleUuid(id)) || ids.toSet().length != ids.length) {
                return _cycleText(context, 'أدخل معرّفات فريدة وصالحة للمراجعين.', 'Enter unique valid reviewer UUIDs.', 'Saisissez des UUID uniques et valides pour les évaluateurs.');
              }
              return null;
            },
          ),
          const SizedBox(height: 8),
          Text(
            _cycleText(context, 'يتحقق الخادم من نشاط الموظف والمراجعين وصلاحياتهم ونطاقهم الحالي.', 'The server validates employee and reviewer status, permissions, and current scope.', 'Le serveur vérifie le statut, les permissions et le périmètre actuel de l’employé et des évaluateurs.'),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(_cycleText(context, 'إلغاء', 'Cancel', 'Annuler'))),
      FilledButton(
        onPressed: () {
          if (!_form.currentState!.validate()) return;
          Navigator.pop(
            context,
            _SubjectDraft(
              employeeId: _employee.text.trim(),
              reviewerUserIds: _reviewers.text.split(RegExp(r'[,\n]')).map((id) => id.trim()).where((id) => id.isNotEmpty).toList(),
            ),
          );
        },
        child: Text(_cycleText(context, 'تعيين', 'Assign', 'Attribuer')),
      ),
    ],
  );
}
