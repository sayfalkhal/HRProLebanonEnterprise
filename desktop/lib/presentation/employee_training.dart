import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/providers.dart';
import '../data/branch_record.dart';
import '../data/host_client.dart';

String _trainingText(BuildContext context, String ar, String en, String fr) =>
    switch (Localizations.localeOf(context).languageCode) {
      'ar' => ar,
      'fr' => fr,
      _ => en,
    };

String _trainingDate(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

class EmployeeTrainingDialog extends ConsumerStatefulWidget {
  const EmployeeTrainingDialog({
    required this.company,
    required this.employee,
    required this.canManage,
    super.key,
  });

  final Company company;
  final EmployeeRecord employee;
  final bool canManage;

  @override
  ConsumerState<EmployeeTrainingDialog> createState() =>
      _EmployeeTrainingDialogState();
}

class _EmployeeTrainingDialogState
    extends ConsumerState<EmployeeTrainingDialog> {
  var _loading = true;
  String? _error;
  List<Map<String, dynamic>> _records = [];
  int _loadGeneration = 0;
  final Map<String, String> _pendingStatusOperations = {};
  final Map<String, String> _activeStatusSignatureByRecord = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    final token = ref.read(sessionProvider);
    if (token == null) {
      if (mounted) {
        setState(() {
          _records = [];
          _error = _trainingText(
            context,
            'انتهت الجلسة. سجّل الدخول مجدداً.',
            'Your session expired. Sign in again.',
            'Votre session a expiré. Reconnectez-vous.',
          );
          _loading = false;
        });
      }
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
      _records = [];
    });
    try {
      final rows = await ref
          .read(hostProvider)
          .employeeTraining(token, widget.company.id, widget.employee);
      if (mounted && generation == _loadGeneration) {
        setState(() => _records = rows);
      }
    } catch (_) {
      if (mounted && generation == _loadGeneration) {
        setState(
          () {
            _records = [];
            _error = _trainingText(
              context,
              'تعذّر تحميل سجل التدريب. تحقق من صلاحيات البيانات الحساسة.',
              'Could not load training records. Check sensitive-data access.',
              'Impossible de charger les formations. Vérifiez les accès.',
            );
          },
        );
      }
    } finally {
      if (mounted && generation == _loadGeneration) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _add() async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => _TrainingRecordForm(
        company: widget.company,
        employee: widget.employee,
      ),
    );
    if (saved == true && mounted) await _load();
  }

  Future<void> _changeStatus(Map<String, dynamic> record, String status) async {
    final note = await showDialog<String>(
      context: context,
      builder: (context) => _TrainingStatusDialog(status: status),
    );
    if (note == null) return;
    final token = ref.read(sessionProvider);
    if (token == null) return;
    final recordId = record['id'] as String;
    final signature = jsonEncode([
      widget.company.id,
      widget.employee.id,
      recordId,
      record['version'],
      status,
      note,
    ]);
    final previousSignature = _activeStatusSignatureByRecord[recordId];
    if (previousSignature != null && previousSignature != signature) {
      _pendingStatusOperations.remove(previousSignature);
    }
    _activeStatusSignatureByRecord[recordId] = signature;
    final operation = _pendingStatusOperations.putIfAbsent(
      signature,
      newOperationId,
    );
    try {
      await ref
          .read(hostProvider)
          .setEmployeeTrainingStatus(
            token,
            widget.company.id,
            widget.employee,
            record,
            operation,
            status,
            note,
          );
      _pendingStatusOperations.remove(signature);
      if (_activeStatusSignatureByRecord[recordId] == signature) {
        _activeStatusSignatureByRecord.remove(recordId);
      }
      if (mounted) await _load();
    } catch (error) {
      final conflict = error is HostError &&
          error.reason == ApiFailure.conflict;
      if (conflict) {
        _pendingStatusOperations.remove(signature);
        if (_activeStatusSignatureByRecord[recordId] == signature) {
          _activeStatusSignatureByRecord.remove(recordId);
        }
      }
      if (conflict && mounted) await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              conflict
                  ? _trainingText(
                      context,
                      'تغيّر سجل التدريب. تم تحديث القائمة؛ راجع الحالة الحالية وحاول مجدداً.',
                      'The training record changed. The list was refreshed; review its current status and retry.',
                      'La formation a changé. La liste a été actualisée; vérifiez son état puis réessayez.',
                    )
                  : _trainingText(
                      context,
                      'تعذّر تحديث حالة التدريب. يمكنك إعادة المحاولة دون تغيير الملاحظة.',
                      'Could not update the training status. Retry without changing the note to reuse the request safely.',
                      'Impossible de modifier le statut. Réessayez sans modifier la note pour réutiliser la demande.',
                    ),
            ),
          ),
        );
      }
    }
  }

  Future<void> _showHistory(Map<String, dynamic> record) async {
    final token = ref.read(sessionProvider);
    if (token == null) return;
    try {
      final events = await ref
          .read(hostProvider)
          .employeeTrainingHistory(
            token,
            widget.company.id,
            widget.employee,
            record['id'] as String,
          );
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(
            _trainingText(
              context,
              'سجل التدريب',
              'Training history',
              'Historique de formation',
            ),
          ),
          content: SizedBox(
            width: 460,
            child: events.isEmpty
                ? Text(
                    _trainingText(
                      context,
                      'لا توجد حركات مسجلة.',
                      'No history is available.',
                      'Aucun historique disponible.',
                    ),
                  )
                : ListView(
                    shrinkWrap: true,
                    children: [
                      for (final event in events)
                        ListTile(
                          leading: const Icon(Icons.history),
                          title: Text(
                            _trainingText(
                              context,
                              event['action'] == 'recorded'
                                  ? 'تم تسجيل التدريب'
                                  : 'تغيّرت الحالة',
                              event['action'] == 'recorded'
                                  ? 'Training recorded'
                                  : 'Status changed',
                              event['action'] == 'recorded'
                                  ? 'Formation enregistrée'
                                  : 'Statut modifié',
                            ),
                          ),
                          subtitle: Text(
                            event['occurred_at'] as String,
                            textDirection: TextDirection.ltr,
                          ),
                        ),
                    ],
                  ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(_trainingText(context, 'إغلاق', 'Close', 'Fermer')),
            ),
          ],
        ),
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _trainingText(
                context,
                'تعذّر تحميل سجل التدريب.',
                'Could not load training history.',
                'Impossible de charger l’historique.',
              ),
            ),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) => Dialog(
    child: SizedBox(
      width: 900,
      height: 640,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 12, 8),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _trainingText(
                          context,
                          'تدريب الموظف',
                          'Employee training',
                          'Formation du salarié',
                        ),
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      Text(widget.employee.employeeNo),
                    ],
                  ),
                ),
                IconButton(onPressed: _load, icon: const Icon(Icons.refresh)),
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _error != null
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(_error!),
                    ),
                  )
                : _records.isEmpty
                ? Center(
                    child: Text(
                      _trainingText(
                        context,
                        'لا توجد دورات تدريب مسجلة.',
                        'No training records.',
                        'Aucune formation enregistrée.',
                      ),
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.all(16),
                    itemCount: _records.length,
                    itemBuilder: (context, index) => _TrainingRecordCard(
                      record: _records[index],
                      canManage: widget.canManage,
                      onStatus: (status) =>
                          _changeStatus(_records[index], status),
                      onHistory: () => _showHistory(_records[index]),
                    ),
                  ),
          ),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: Text(
                    _trainingText(context, 'إغلاق', 'Close', 'Fermer'),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton.icon(
                  onPressed: widget.canManage ? _add : null,
                  icon: const Icon(Icons.add),
                  label: Text(
                    _trainingText(
                      context,
                      'إضافة تدريب',
                      'Add training',
                      'Ajouter une formation',
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

class _TrainingRecordCard extends StatelessWidget {
  const _TrainingRecordCard({
    required this.record,
    required this.canManage,
    required this.onStatus,
    required this.onHistory,
  });

  final Map<String, dynamic> record;
  final bool canManage;
  final ValueChanged<String> onStatus;
  final VoidCallback onHistory;

  @override
  Widget build(BuildContext context) {
    final details = Map<String, dynamic>.from(record['details'] as Map);
    final status = record['status'] as String;
    final statusText = switch (status) {
      'planned' => _trainingText(context, 'مخطط', 'Planned', 'Planifiée'),
      'in_progress' => _trainingText(
        context,
        'قيد التنفيذ',
        'In progress',
        'En cours',
      ),
      'completed' => _trainingText(context, 'مكتمل', 'Completed', 'Terminée'),
      'cancelled' => _trainingText(context, 'ملغى', 'Cancelled', 'Annulée'),
      _ => _trainingText(
        context,
        'حالة غير متاحة',
        'Status unavailable',
        'Statut indisponible',
      ),
    };
    final typeText = switch (record['training_type']) {
      'internal' => _trainingText(context, 'داخلي', 'Internal', 'Interne'),
      'external' => _trainingText(context, 'خارجي', 'External', 'Externe'),
      'other' => _trainingText(context, 'أخرى', 'Other', 'Autre'),
      _ => _trainingText(
        context,
        'نوع التدريب غير متاح',
        'Training type unavailable',
        'Type de formation indisponible',
      ),
    };
    final linkedSessionResult = record['status'] == 'completed' &&
        record['session_result_id'] is String &&
        (record['session_result_id'] as String).isNotEmpty;
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  '${details['course_name']} · $typeText',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                Wrap(
                  spacing: 6,
                  children: [
                    Chip(label: Text(statusText)),
                    if (linkedSessionResult)
                      Chip(
                        label: Text(
                          _trainingText(
                            context,
                            'نتيجة جلسة مراجعة',
                            'Reviewed session outcome',
                            'Résultat de session validé',
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
            Text(
              '${record['starts_on']} — ${record['ends_on']} · ${record['duration_hours']} ${_trainingText(context, 'ساعة', 'hours', 'heures')}',
              textDirection: TextDirection.ltr,
            ),
            for (final pair in [
              (
                'provider',
                _trainingText(context, 'الجهة', 'Provider', 'Organisme'),
              ),
              (
                'instructor',
                _trainingText(context, 'المدرّب', 'Instructor', 'Formateur'),
              ),
              (
                'result',
                _trainingText(context, 'النتيجة', 'Result', 'Résultat'),
              ),
              (
                'certificate_reference',
                _trainingText(
                  context,
                  'مرجع الشهادة',
                  'Certificate reference',
                  'Référence du certificat',
                ),
              ),
              ('note', _trainingText(context, 'ملاحظة', 'Note', 'Note')),
            ])
              if ((details[pair.$1] as String? ?? '').isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text('${pair.$2}: ${details[pair.$1]}'),
                ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                TextButton.icon(
                  onPressed: onHistory,
                  icon: const Icon(Icons.history),
                  label: Text(
                    _trainingText(context, 'السجل', 'History', 'Historique'),
                  ),
                ),
                if (canManage && status == 'planned') ...[
                  FilledButton.tonal(
                    onPressed: () => onStatus('in_progress'),
                    child: Text(
                      _trainingText(
                        context,
                        'بدء التدريب',
                        'Start training',
                        'Démarrer',
                      ),
                    ),
                  ),
                  OutlinedButton(
                    onPressed: () => onStatus('completed'),
                    child: Text(
                      _trainingText(
                        context,
                        'تسجيل الإكمال',
                        'Mark complete',
                        'Marquer terminée',
                      ),
                    ),
                  ),
                  OutlinedButton(
                    onPressed: () => onStatus('cancelled'),
                    child: Text(
                      _trainingText(context, 'إلغاء', 'Cancel', 'Annuler'),
                    ),
                  ),
                ],
                if (canManage && status == 'in_progress') ...[
                  FilledButton.tonal(
                    onPressed: () => onStatus('completed'),
                    child: Text(
                      _trainingText(
                        context,
                        'تسجيل الإكمال',
                        'Mark complete',
                        'Marquer terminée',
                      ),
                    ),
                  ),
                  OutlinedButton(
                    onPressed: () => onStatus('cancelled'),
                    child: Text(
                      _trainingText(context, 'إلغاء', 'Cancel', 'Annuler'),
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _TrainingRecordForm extends ConsumerStatefulWidget {
  const _TrainingRecordForm({required this.company, required this.employee});
  final Company company;
  final EmployeeRecord employee;

  @override
  ConsumerState<_TrainingRecordForm> createState() =>
      _TrainingRecordFormState();
}

class _TrainingRecordFormState extends ConsumerState<_TrainingRecordForm> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _provider = TextEditingController();
  final _instructor = TextEditingController();
  final _certificate = TextEditingController();
  final _result = TextEditingController();
  final _note = TextEditingController();
  final _start = TextEditingController(text: _trainingDate(DateTime.now()));
  final _end = TextEditingController(text: _trainingDate(DateTime.now()));
  final _hours = TextEditingController(text: '1');
  String _type = 'internal';
  String _status = 'planned';
  var _loadingLinkableResults = true;
  List<Map<String, dynamic>> _linkableResults = [];
  String? _linkableResultsError;
  String? _selectedSessionResultId;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _loadLinkableResults();
    });
  }

  Future<void> _loadLinkableResults() async {
    final token = ref.read(sessionProvider);
    if (token == null) {
      if (mounted) {
        setState(() {
          _loadingLinkableResults = false;
          _linkableResultsError = _trainingText(
            context,
            'انتهت الجلسة. سجّل الدخول مجدداً.',
            'Your session expired. Sign in again.',
            'Votre session a expiré. Reconnectez-vous.',
          );
        });
      }
      return;
    }
    setState(() {
      _loadingLinkableResults = true;
      _linkableResultsError = null;
    });
    try {
      final results = await ref
          .read(hostProvider)
          .linkableEmployeeTrainingResults(
            token,
            widget.company.id,
            widget.employee,
          );
      if (mounted) {
        setState(() {
          _linkableResults = results;
          _selectedSessionResultId = null;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _linkableResults = [];
          _linkableResultsError = _trainingText(
            context,
            'تعذّر تحميل نتائج التدريب المعتمدة.',
            'Could not load approved training results.',
            'Impossible de charger les résultats de formation approuvés.',
          );
        });
      }
    } finally {
      if (mounted) setState(() => _loadingLinkableResults = false);
    }
  }

  String _sessionResultName(Map<String, dynamic> result) {
    final courseName = result['course_name'];
    if (courseName is Map) {
      final localized = Map<String, dynamic>.from(courseName);
      final language = Localizations.localeOf(context).languageCode;
      final name = localized[language] ??
          localized['en'] ??
          localized['ar'] ??
          localized['fr'];
      if (name is String && name.trim().isNotEmpty) return name;
    } else if (courseName is String && courseName.trim().isNotEmpty) {
      return courseName;
    }
    return result['session_id'] as String? ??
        _trainingText(context, 'نتيجة تدريب', 'Training result', 'Résultat');
  }

  String _sessionResultSubtitle(Map<String, dynamic> result) {
    final startsAt = DateTime.tryParse(result['starts_at'] as String? ?? '');
    final endsAt = DateTime.tryParse(result['ends_at'] as String? ?? '');
    if (startsAt == null) return result['session_id'] as String? ?? '';
    final startDate = _trainingDate(startsAt);
    final endDate = endsAt == null ? null : _trainingDate(endsAt);
    return endDate == null || endDate == startDate
        ? startDate
        : '$startDate – $endDate';
  }

  @override
  void dispose() {
    for (final controller in [
      _name,
      _provider,
      _instructor,
      _certificate,
      _result,
      _note,
      _start,
      _end,
      _hours,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  String? _validDate(String? value) {
    final raw = value?.trim() ?? '';
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(raw)) {
      return _trainingText(
        context,
        'استخدم YYYY-MM-DD.',
        'Use YYYY-MM-DD.',
        'Utilisez AAAA-MM-JJ.',
      );
    }
    final date = DateTime.tryParse(raw);
    return date == null || date.toIso8601String().substring(0, 10) != raw
        ? _trainingText(
            context,
            'تاريخ غير صحيح.',
            'Enter a valid date.',
            'Saisissez une date valide.',
          )
        : null;
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    if (_end.text.trim().compareTo(_start.text.trim()) < 0) {
      setState(
        () => _error = _trainingText(
          context,
          'نهاية التدريب تسبق بدايته.',
          'Training ends before it starts.',
          'La formation se termine avant son début.',
        ),
      );
      return;
    }
    final token = ref.read(sessionProvider);
    if (token == null) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref.read(hostProvider).recordEmployeeTraining(
        token,
        widget.company.id,
        widget.employee,
        newOperationId(),
        {
          if (_selectedSessionResultId != null)
            'session_result_id': _selectedSessionResultId,
          'training_type': _type,
          'status': _status,
          'starts_on': _start.text.trim(),
          'ends_on': _end.text.trim(),
          'duration_hours': int.parse(_hours.text.trim()),
          'details': {
            'course_name': _name.text.trim(),
            'provider': _provider.text.trim(),
            'instructor': _instructor.text.trim(),
            'certificate_reference': _certificate.text.trim(),
            'result': _result.text.trim(),
            'note': _note.text.trim(),
          },
        },
      );
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = _trainingText(
            context,
            'تعذّر حفظ التدريب. تحقق من الصلاحيات والبيانات.',
            'Could not save the training record. Check access and the form.',
            'Impossible d’enregistrer. Vérifiez les accès et le formulaire.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      _trainingText(
        context,
        'إضافة سجل تدريب',
        'Add training record',
        'Ajouter une formation',
      ),
    ),
    content: SizedBox(
      width: 560,
      child: Form(
        key: _form,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_loadingLinkableResults)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: LinearProgressIndicator(),
                )
              else if (_linkableResults.isNotEmpty)
                DropdownButtonFormField<String>(
                  initialValue: _selectedSessionResultId,
                  isExpanded: true,
                  decoration: InputDecoration(
                    labelText: _trainingText(
                      context,
                      'ربط بنتيجة تدريب معتمدة (اختياري)',
                      'Link an approved training result (optional)',
                      'Lier à un résultat approuvé (facultatif)',
                    ),
                  ),
                  items: [
                    DropdownMenuItem<String>(
                      value: null,
                      child: Text(
                        _trainingText(
                          context,
                          'بدون ربط',
                          'Do not link',
                          'Ne pas lier',
                        ),
                      ),
                    ),
                    for (final result in _linkableResults)
                      DropdownMenuItem<String>(
                        value: result['id'] as String,
                        child: Text(
                          '${_sessionResultName(result)} · ${_sessionResultSubtitle(result)}',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: _saving
                      ? null
                      : (value) => setState(
                          () => _selectedSessionResultId = value,
                        ),
                )
              else if (_linkableResultsError != null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          _linkableResultsError!,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: _loadLinkableResults,
                        child: Text(
                          _trainingText(context, 'إعادة المحاولة', 'Retry', 'Réessayer'),
                        ),
                      ),
                    ],
                  ),
                )
              else
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: Text(
                      _trainingText(
                        context,
                        'لا توجد نتائج تدريب معتمدة قابلة للربط.',
                        'No approved training results are available to link.',
                        'Aucun résultat approuvé disponible pour le lien.',
                      ),
                    ),
                  ),
                ),
              DropdownButtonFormField<String>(
                initialValue: _type,
                decoration: InputDecoration(
                  labelText: _trainingText(
                    context,
                    'نوع التدريب',
                    'Training type',
                    'Type de formation',
                  ),
                ),
                items: [
                  DropdownMenuItem(
                    value: 'internal',
                    child: Text(
                      _trainingText(context, 'داخلي', 'Internal', 'Interne'),
                    ),
                  ),
                  DropdownMenuItem(
                    value: 'external',
                    child: Text(
                      _trainingText(context, 'خارجي', 'External', 'Externe'),
                    ),
                  ),
                  DropdownMenuItem(
                    value: 'other',
                    child: Text(
                      _trainingText(context, 'أخرى', 'Other', 'Autre'),
                    ),
                  ),
                ],
                onChanged: (value) => setState(() => _type = value ?? 'other'),
              ),
              DropdownButtonFormField<String>(
                initialValue: _status,
                decoration: InputDecoration(
                  labelText: _trainingText(
                    context,
                    'الحالة',
                    'Status',
                    'Statut',
                  ),
                ),
                items: [
                  DropdownMenuItem(
                    value: 'planned',
                    child: Text(
                      _trainingText(context, 'مخطط', 'Planned', 'Planifiée'),
                    ),
                  ),
                  DropdownMenuItem(
                    value: 'in_progress',
                    child: Text(
                      _trainingText(
                        context,
                        'قيد التنفيذ',
                        'In progress',
                        'En cours',
                      ),
                    ),
                  ),
                  DropdownMenuItem(
                    value: 'completed',
                    child: Text(
                      _trainingText(context, 'مكتمل', 'Completed', 'Terminée'),
                    ),
                  ),
                  DropdownMenuItem(
                    value: 'cancelled',
                    child: Text(
                      _trainingText(context, 'ملغى', 'Cancelled', 'Annulée'),
                    ),
                  ),
                ],
                onChanged: (value) =>
                    setState(() => _status = value ?? 'planned'),
              ),
              TextFormField(
                controller: _name,
                maxLength: 160,
                decoration: InputDecoration(
                  labelText: _trainingText(
                    context,
                    'اسم الدورة',
                    'Course name',
                    'Nom de la formation',
                  ),
                ),
                validator: (value) => value == null || value.trim().isEmpty
                    ? _trainingText(
                        context,
                        'هذا الحقل مطلوب.',
                        'Required.',
                        'Obligatoire.',
                      )
                    : null,
              ),
              TextFormField(
                controller: _provider,
                maxLength: 160,
                decoration: InputDecoration(
                  labelText: _trainingText(
                    context,
                    'الجهة المنظمة',
                    'Provider',
                    'Organisme',
                  ),
                ),
              ),
              TextFormField(
                controller: _instructor,
                maxLength: 160,
                decoration: InputDecoration(
                  labelText: _trainingText(
                    context,
                    'المدرّب',
                    'Instructor',
                    'Formateur',
                  ),
                ),
              ),
              TextFormField(
                controller: _certificate,
                maxLength: 120,
                decoration: InputDecoration(
                  labelText: _trainingText(
                    context,
                    'مرجع الشهادة (اختياري)',
                    'Certificate reference (optional)',
                    'Référence du certificat (facultative)',
                  ),
                ),
              ),
              TextFormField(
                controller: _start,
                decoration: InputDecoration(
                  labelText: _trainingText(
                    context,
                    'تاريخ البداية (YYYY-MM-DD)',
                    'Start date (YYYY-MM-DD)',
                    'Début (AAAA-MM-JJ)',
                  ),
                ),
                validator: _validDate,
              ),
              TextFormField(
                controller: _end,
                decoration: InputDecoration(
                  labelText: _trainingText(
                    context,
                    'تاريخ النهاية (YYYY-MM-DD)',
                    'End date (YYYY-MM-DD)',
                    'Fin (AAAA-MM-JJ)',
                  ),
                ),
                validator: _validDate,
              ),
              TextFormField(
                controller: _hours,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: _trainingText(
                    context,
                    'المدة بالساعات',
                    'Duration (hours)',
                    'Durée (heures)',
                  ),
                ),
                validator: (value) {
                  final hours = int.tryParse(value?.trim() ?? '');
                  return hours == null || hours < 0 || hours > 10000
                      ? _trainingText(
                          context,
                          'أدخل عدداً بين 0 و10000.',
                          'Enter a whole number from 0 to 10000.',
                          'Saisissez un entier de 0 à 10000.',
                        )
                      : null;
                },
              ),
              TextFormField(
                controller: _result,
                maxLength: 1000,
                maxLines: 2,
                decoration: InputDecoration(
                  labelText: _trainingText(
                    context,
                    'النتيجة أو التقييم',
                    'Result or assessment',
                    'Résultat ou évaluation',
                  ),
                ),
              ),
              TextFormField(
                controller: _note,
                maxLength: 1000,
                maxLines: 2,
                decoration: InputDecoration(
                  labelText: _trainingText(context, 'ملاحظة', 'Note', 'Note'),
                ),
              ),
              if (_error != null)
                Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
            ],
          ),
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: _saving ? null : () => Navigator.pop(context, false),
        child: Text(_trainingText(context, 'إلغاء', 'Cancel', 'Annuler')),
      ),
      FilledButton(
        onPressed: _saving ? null : _save,
        child: _saving
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : Text(
                _trainingText(
                  context,
                  'حفظ التدريب',
                  'Save training',
                  'Enregistrer',
                ),
              ),
      ),
    ],
  );
}

class _TrainingStatusDialog extends StatefulWidget {
  const _TrainingStatusDialog({required this.status});
  final String status;

  @override
  State<_TrainingStatusDialog> createState() => _TrainingStatusDialogState();
}

class _TrainingStatusDialogState extends State<_TrainingStatusDialog> {
  final _note = TextEditingController();

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      _trainingText(
        context,
        'تحديث حالة التدريب',
        'Update training status',
        'Modifier le statut',
      ),
    ),
    content: TextField(
      controller: _note,
      maxLength: 1000,
      maxLines: 3,
      decoration: InputDecoration(
        labelText: _trainingText(
          context,
          'ملاحظة (اختيارية)',
          'Note (optional)',
          'Note (facultative)',
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(_trainingText(context, 'إلغاء', 'Cancel', 'Annuler')),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, _note.text.trim()),
        child: Text(switch (widget.status) {
          'in_progress' => _trainingText(
            context,
            'بدء التدريب',
            'Start training',
            'Démarrer',
          ),
          'completed' => _trainingText(
            context,
            'تسجيل الإكمال',
            'Mark complete',
            'Marquer terminée',
          ),
          _ => _trainingText(
            context,
            'إلغاء التدريب',
            'Cancel training',
            'Annuler la formation',
          ),
        }),
      ),
    ],
  );
}
