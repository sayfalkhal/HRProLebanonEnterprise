import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/providers.dart';
import '../data/branch_record.dart';
import '../data/host_client.dart';

String _eligibilityText(BuildContext context, String ar, String en, String fr) =>
    switch (Localizations.localeOf(context).languageCode) {
      'ar' => ar,
      'fr' => fr,
      _ => en,
    };

class EmployeeContractEligibilityDialog extends ConsumerStatefulWidget {
  const EmployeeContractEligibilityDialog({
    required this.company,
    required this.employee,
    required this.contract,
    required this.canManage,
    super.key,
  });

  final Company company;
  final EmployeeRecord employee;
  final Map<String, dynamic> contract;
  final bool canManage;

  @override
  ConsumerState<EmployeeContractEligibilityDialog> createState() =>
      _EmployeeContractEligibilityDialogState();
}

class _EmployeeContractEligibilityDialogState
    extends ConsumerState<EmployeeContractEligibilityDialog> {
  List<Map<String, dynamic>> _events = [];
  int? _version;
  int _loadGeneration = 0;
  String? _error;
  String? _notice;
  String? _eligibility;
  String? _effectiveOn;
  String? _pendingSignature;
  String? _pendingOperation;
  int? _pendingVersion;
  bool _loading = false;
  bool _saving = false;

  bool get _canRead => widget.employee.canReadSensitive;
  bool get _canWrite =>
      widget.canManage && widget.employee.canManage && _canRead;

  @override
  void initState() {
    super.initState();
    if (_canRead) _loadEvents();
  }

  void _invalidateOperationIfChanged() {
    final signature = _draftSignature();
    if (signature != _pendingSignature) {
      _pendingSignature = null;
      _pendingOperation = null;
      _pendingVersion = null;
    }
  }

  String? _draftSignature() {
    final eligibility = _eligibility;
    final date = _effectiveOn;
    if (eligibility == null || date == null) return null;
    return jsonEncode({
      'contract_id': widget.contract['id'],
      'eligibility': eligibility,
      'effective_on': date,
    });
  }

  Future<void> _loadEvents({bool preserveNotice = false}) async {
    if (!_canRead || _loading) return;
    final token = ref.read(sessionProvider);
    if (token == null) {
      if (mounted) {
        setState(() {
          _events = [];
          _version = null;
          _error = _eligibilityText(
            context,
            'انتهت الجلسة. سجّل الدخول مجدداً.',
            'Your session expired. Sign in again.',
            'Votre session a expiré. Reconnectez-vous.',
          );
        });
      }
      return;
    }
    final generation = ++_loadGeneration;
    setState(() {
      _loading = true;
      _error = null;
      if (!preserveNotice) _notice = null;
      _events = [];
      _version = null;
    });
    try {
      final result = await ref
          .read(hostProvider)
          .employeeContractEligibilityEvents(
            token,
            widget.company.id,
            widget.employee,
            widget.contract,
          );
      if (!mounted ||
          generation != _loadGeneration ||
          token != ref.read(sessionProvider)) {
        return;
      }
      setState(() {
        _version = result['version'] as int;
        _events = (result['events'] as List<Map<String, dynamic>>).toList();
      });
    } catch (error) {
      if (mounted && generation == _loadGeneration) {
        setState(() {
          _events = [];
          _version = null;
          _error = _messageFor(error);
        });
      }
    } finally {
      if (mounted && generation == _loadGeneration) {
        setState(() => _loading = false);
      }
    }
  }

  String _messageFor(Object error, {bool write = false}) {
    if (error is HostError && error.reason == ApiFailure.forbidden) {
      if (write) {
        return _eligibilityText(
          context,
          'لا تملك صلاحية إدارة سجل الأهلية مع قراءة البيانات الحساسة لهذا الموظف.',
          'Recording eligibility events requires manage and sensitive-data access for this employee.',
          'L’enregistrement exige les droits de gestion et l’accès aux données sensibles de cet employé.',
        );
      }
      return _eligibilityText(
        context,
        'لا تملك صلاحية قراءة سجل الأهلية.',
        'You are not authorized to read eligibility history.',
        'Vous n’êtes pas autorisé à lire l’historique d’éligibilité.',
      );
    }
    if (error is HostError && error.reason == ApiFailure.conflict) {
      return _eligibilityText(
        context,
        'تغيّر سجل الأهلية وأُعيد تحميله. راجعه قبل إعادة المحاولة.',
        'The eligibility history changed and was reloaded. Review it before retrying.',
        'L’historique a changé et a été rechargé. Vérifiez-le avant de réessayer.',
      );
    }
    if (write) {
      return _eligibilityText(
        context,
        'تعذّر تسجيل حدث الأهلية. راجع السجل ثم أعد المحاولة بالقيم نفسها.',
        'Could not record the eligibility event. Review the history, then retry with the same values.',
        'Impossible d’enregistrer l’événement. Vérifiez l’historique, puis réessayez avec les mêmes valeurs.',
      );
    }
    return _eligibilityText(
      context,
      'تعذّر تحميل سجل الأهلية. يمكنك إعادة المحاولة.',
      'Could not load eligibility history. You can retry.',
      'Impossible de charger l’historique d’éligibilité. Réessayez.',
    );
  }

  Future<void> _chooseEffectiveDate() async {
    if (!_canWrite || _saving) return;
    final start = DateTime.tryParse('${widget.contract['starts_on']}T00:00:00');
    final endValue = widget.contract['ends_on'];
    final end = endValue is String
        ? DateTime.tryParse('${endValue}T00:00:00')
        : null;
    final latestText = _events.isEmpty ? null : _events.last['effective_on'];
    final latest = latestText is String
        ? DateTime.tryParse('${latestText}T00:00:00')
        : null;
    if (start == null || (endValue != null && end == null)) return;
    final first = latest == null
        ? start
        : (latest.add(const Duration(days: 1)).isAfter(start)
              ? latest.add(const Duration(days: 1))
              : start);
    final last = end ?? DateTime(9999, 12, 31);
    if (first.isAfter(last)) return;
    final cursor = first.isAfter(DateTime.now()) ? first : DateTime.now();
    final initial = cursor.isAfter(last) ? last : cursor;
    final chosen = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: first,
      lastDate: last,
      helpText: _eligibilityText(
        context,
        'اختر تاريخ سريان الأهلية صراحةً',
        'Choose the eligibility effective date explicitly',
        'Choisissez explicitement la date d’effet',
      ),
    );
    if (chosen == null || !mounted) return;
    final text =
        '${chosen.year.toString().padLeft(4, '0')}-${chosen.month.toString().padLeft(2, '0')}-${chosen.day.toString().padLeft(2, '0')}';
    setState(() => _effectiveOn = text);
    _invalidateOperationIfChanged();
  }

  Future<void> _appendEvent() async {
    if (!_canWrite || _saving || _loading) return;
    final token = ref.read(sessionProvider);
    final version = _version;
    final eligibility = _eligibility;
    final effectiveOn = _effectiveOn;
    if (token == null || eligibility == null || effectiveOn == null) {
      return;
    }
    final signature = _draftSignature();
    if (signature == null) return;
    if (_pendingSignature != signature || _pendingOperation == null) {
      if (version == null) return;
      _pendingSignature = signature;
      _pendingOperation = newOperationId();
      _pendingVersion = version;
    }
    final operation = _pendingOperation!;
    final expectedVersion = _pendingVersion;
    if (expectedVersion == null) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref
          .read(hostProvider)
          .addEmployeeContractEligibilityEvent(
            token,
            widget.company.id,
            widget.employee,
            widget.contract,
            operation,
            expectedVersion,
            eligibility: eligibility,
            effectiveOn: effectiveOn,
          );
      _pendingSignature = null;
      _pendingOperation = null;
      _pendingVersion = null;
      if (!mounted) return;
      setState(() {
        _eligibility = null;
        _effectiveOn = null;
      });
      await _loadEvents();
    } catch (error) {
      if (!mounted) return;
      if (error is HostError && error.reason == ApiFailure.conflict) {
        _pendingSignature = null;
        _pendingOperation = null;
        _pendingVersion = null;
        setState(() => _notice = _messageFor(error));
        await _loadEvents(preserveNotice: true);
      } else {
        // Preserve the pending operation for an ambiguous retry with identical inputs.
        setState(() => _error = _messageFor(error, write: true));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final contractTitle =
        (widget.contract['details'] as Map?)?['position_title'] as String? ??
        widget.contract['id'] as String? ??
        '';
    return AlertDialog(
      title: Text(
        _eligibilityText(
          context,
          'سجل أهلية العقد',
          'Contract eligibility history',
          'Historique d’éligibilité du contrat',
        ),
      ),
      content: SizedBox(
        width: 700,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(contractTitle),
              if (!_canRead)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    _eligibilityText(
                      context,
                      'تتطلب قراءة سجل الأهلية صلاحية قراءة البيانات الحساسة لهذا الموظف.',
                      'Reading eligibility history requires sensitive-data access for this employee.',
                      'La lecture de l’historique requiert l’accès aux données sensibles de cet employé.',
                    ),
                  ),
                ),
              const SizedBox(height: 8),
              Text(
                _eligibilityText(
                  context,
                  'الأحداث التالية سجل مستقل عن حالة العقد ونسخه. كل تاريخ سريان محدد صراحةً.',
                  'These events are separate from contract status and versions. Each effective date is explicitly chosen.',
                  'Ces événements sont distincts du statut et des versions du contrat. Chaque date d’effet est choisie explicitement.',
                ),
              ),
              const Divider(height: 24),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      _eligibilityText(
                        context,
                        'الأحداث المسجلة',
                        'Recorded events',
                        'Événements enregistrés',
                      ),
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                  ),
                  IconButton(
                    key: const ValueKey('contract-eligibility-refresh'),
                    tooltip: _eligibilityText(
                      context,
                      'إعادة التحميل',
                      'Reload',
                      'Recharger',
                    ),
                    onPressed: _loading ? null : _loadEvents,
                    icon: const Icon(Icons.refresh),
                  ),
                ],
              ),
              if (_loading) const LinearProgressIndicator(),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(_error!, key: const ValueKey('eligibility-error')),
                ),
              if (_notice != null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(_notice!, key: const ValueKey('eligibility-notice')),
                ),
              if (_canRead && !_loading && _error == null && _events.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    _eligibilityText(
                      context,
                      'لا توجد أحداث أهلية مسجلة.',
                      'No eligibility events recorded.',
                      'Aucun événement d’éligibilité enregistré.',
                    ),
                  ),
                ),
              for (final event in _events) _eventTile(context, event),
              if (_canWrite) ...[
                const Divider(height: 24),
                Text(
                  _eligibilityText(
                    context,
                    'تسجيل حدث أهلية',
                    'Record an eligibility event',
                    'Enregistrer un événement d’éligibilité',
                  ),
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  key: const ValueKey('contract-eligibility-value'),
                  value: _eligibility,
                  decoration: InputDecoration(
                    labelText: _eligibilityText(
                      context,
                      'حالة الأهلية',
                      'Eligibility',
                      'Éligibilité',
                    ),
                  ),
                  items: [
                    DropdownMenuItem(
                      value: 'eligible',
                      child: Text(_eligibilityLabel(context, 'eligible')),
                    ),
                    DropdownMenuItem(
                      value: 'ineligible',
                      child: Text(_eligibilityLabel(context, 'ineligible')),
                    ),
                  ],
                  onChanged: _loading || _saving
                      ? null
                      : (value) {
                          setState(() => _eligibility = value);
                          _invalidateOperationIfChanged();
                        },
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  key: const ValueKey('contract-eligibility-choose-date'),
                  onPressed: _loading || _saving || _version == null
                      ? null
                      : _chooseEffectiveDate,
                  icon: const Icon(Icons.calendar_today_outlined),
                  label: Text(
                    _effectiveOn ??
                        _eligibilityText(
                          context,
                          'اختر تاريخ السريان',
                          'Choose effective date',
                          'Choisir la date d’effet',
                        ),
                  ),
                ),
                const SizedBox(height: 8),
                FilledButton.icon(
                  key: const ValueKey('contract-eligibility-save'),
                  onPressed: _loading ||
                          _saving ||
                          (_version == null && _pendingOperation == null) ||
                          _eligibility == null ||
                          _effectiveOn == null
                      ? null
                      : _appendEvent,
                  icon: _saving
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.event_available_outlined),
                  label: Text(
                    _eligibilityText(
                      context,
                      'تسجيل الحدث',
                      'Record event',
                      'Enregistrer l’événement',
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(_eligibilityText(context, 'إغلاق', 'Close', 'Fermer')),
        ),
      ],
    );
  }

  String _eligibilityLabel(BuildContext context, String value) =>
      value == 'eligible'
      ? _eligibilityText(context, 'مؤهل', 'Eligible', 'Éligible')
      : _eligibilityText(context, 'غير مؤهل', 'Ineligible', 'Non éligible');

  Widget _eventTile(BuildContext context, Map<String, dynamic> event) {
    final value = event['eligibility'] as String? ?? '';
    final effectiveOn = event['effective_on'] as String? ?? '';
    final actor = event['actor_id'] as String? ?? '';
    final recordedAt = event['recorded_at'] as String? ?? '';
    return ListTile(
      key: ValueKey('contract-eligibility-event-${event['event_version']}'),
      contentPadding: EdgeInsets.zero,
      leading: Icon(
        value == 'eligible' ? Icons.check_circle_outline : Icons.block_outlined,
      ),
      title: Text(_eligibilityLabel(context, value)),
      subtitle: Text(
        '${_eligibilityText(context, 'يسري في', 'Effective', 'Date d’effet')} $effectiveOn · ${_eligibilityText(context, 'المسجل', 'Recorded by', 'Enregistré par')} $actor · $recordedAt',
      ),
    );
  }
}
