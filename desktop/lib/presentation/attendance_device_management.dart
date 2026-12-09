import 'package:flutter/material.dart';

/// Safe device state supplied by attendance APIs.
/// Saving schedule settings is an injected metadata operation; this screen
/// never starts synchronization or contacts device hardware.
class AttendanceDeviceLogEntry {
  const AttendanceDeviceLogEntry({
    required this.operation,
    required this.outcome,
    this.errorCode,
    this.createdAt,
  });

  final String operation;
  final String outcome;
  final String? errorCode;
  final DateTime? createdAt;
}

class AttendanceDeviceSyncAttemptEntry {
  const AttendanceDeviceSyncAttemptEntry({
    required this.attemptNumber,
    required this.outcome,
    required this.recordsSeen,
    required this.recordsImported,
    required this.recordsDuplicates,
    required this.recordsUnmapped,
    this.errorCode,
    this.createdAt,
  });

  final int attemptNumber;
  final String outcome;
  final String? errorCode;
  final int recordsSeen;
  final int recordsImported;
  final int recordsDuplicates;
  final int recordsUnmapped;
  final DateTime? createdAt;
}

class AttendanceDeviceSyncRunEntry {
  const AttendanceDeviceSyncRunEntry({
    required this.status,
    required this.scheduledAt,
    required this.attemptCount,
    this.attempts = const [],
  });

  final String status;
  final DateTime? scheduledAt;
  final int attemptCount;
  final List<AttendanceDeviceSyncAttemptEntry> attempts;
}

class AttendanceDeviceRecord {
  const AttendanceDeviceRecord({
    required this.id,
    required this.name,
    required this.manufacturer,
    required this.connectionStatus,
    this.branchName,
    this.lastConnectionTestAt,
    this.lastSyncAt,
    this.automaticSync = false,
    this.syncIntervalMinutes,
    this.retryDelaysSeconds = const [],
    this.syncExecutionEnabled = false,
    this.syncSettingsLoaded = false,
    this.canManage,
    this.logs = const [],
    this.syncRuns = const [],
  });

  final String id;
  final String name;
  final String manufacturer;
  final String connectionStatus;
  final String? branchName;
  final DateTime? lastConnectionTestAt;
  final DateTime? lastSyncAt;
  final bool automaticSync;
  final int? syncIntervalMinutes;
  final List<int> retryDelaysSeconds;
  final bool syncExecutionEnabled;
  final bool syncSettingsLoaded;
  final bool? canManage;
  final List<AttendanceDeviceLogEntry> logs;
  final List<AttendanceDeviceSyncRunEntry> syncRuns;
}

String _deviceText(BuildContext context, String ar, String en, String fr) =>
    switch (Localizations.localeOf(context).languageCode) {
      'ar' => ar,
      'fr' => fr,
      _ => en,
    };

String _connectionLabel(BuildContext context, String status) =>
    switch (status) {
      'not_configured' =>
        _deviceText(context, 'غير مهيأ', 'Not configured', 'Non configuré'),
      'not_tested' =>
        _deviceText(context, 'غير مختبر', 'Not tested', 'Non testé'),
      'tcp_reachable' =>
        _deviceText(
          context,
          'اختبار TCP الأخير: يمكن الوصول',
          'Last TCP test: reachable',
          'Dernier test TCP : accessible',
        ),
      'tcp_unreachable' =>
        _deviceText(
          context,
          'اختبار TCP الأخير: غير قابل للوصول',
          'Last TCP test: unreachable',
          'Dernier test TCP : inaccessible',
        ),
      'test_blocked' => _deviceText(
        context,
        'حُظر اختبار الاتصال',
        'Connection test blocked',
        'Test de connexion bloqué',
      ),
      _ => _deviceText(context, 'الحالة غير معروفة', 'Unknown status', 'État inconnu'),
    };

String? _safeErrorCode(String? value) {
  final normalized = value?.trim().toLowerCase();
  if (normalized == null || !RegExp(r'^[a-z0-9_]{1,48}$').hasMatch(normalized)) {
    return null;
  }
  return normalized;
}

String _logOperationLabel(BuildContext context, String operation) =>
    switch (operation) {
      'test_connection' =>
        _deviceText(
          context,
          'اختبار الاتصال',
          'Connection test',
          'Test de connexion',
        ),
      'manual_import' =>
        _deviceText(
          context,
          'استيراد يدوي',
          'Manual import',
          'Importation manuelle',
        ),
      'manual_sync' =>
        _deviceText(
          context,
          'مزامنة يدوية',
          'Manual sync',
          'Synchronisation manuelle',
        ),
      'automatic_sync' =>
        _deviceText(
          context,
          'مزامنة تلقائية',
          'Automatic sync',
          'Synchronisation automatique',
        ),
      _ => _deviceText(
        context,
        'عملية غير معروفة',
        'Unknown operation',
        'Opération inconnue',
      ),
    };

String _logOutcomeLabel(BuildContext context, String outcome) =>
    switch (outcome) {
      'success' => _deviceText(context, 'نجح', 'Succeeded', 'Réussie'),
      'failed' => _deviceText(context, 'فشل', 'Failed', 'Échec'),
      'blocked' => _deviceText(context, 'محظور', 'Blocked', 'Bloquée'),
      'skipped' => _deviceText(context, 'تم التخطي', 'Skipped', 'Ignorée'),
      'unsupported' =>
        _deviceText(context, 'غير مدعوم', 'Unsupported', 'Non pris en charge'),
      _ => _deviceText(
        context,
        'نتيجة غير معروفة',
        'Unknown outcome',
        'Résultat inconnu',
      ),
    };

String _syncRunStatusLabel(BuildContext context, String status) =>
    switch (status) {
      'pending' => _deviceText(context, 'قيد الانتظار', 'Pending', 'En attente'),
      'leased' => _deviceText(context, 'قيد المعالجة', 'In progress', 'En cours'),
      'failed' => _deviceText(context, 'فشل', 'Failed', 'Échec'),
      'succeeded' => _deviceText(context, 'نجح', 'Succeeded', 'Réussie'),
      _ => _deviceText(context, 'حالة غير معروفة', 'Unknown status', 'État inconnu'),
    };

/// A mockable device monitor. Schedule controls remain local drafts until the
/// optional settings callback persists them; they never start synchronization.
class AttendanceDeviceManagement extends StatefulWidget {
  const AttendanceDeviceManagement({
    required this.devices,
    required this.canReadSensitive,
    required this.canManage,
    this.onSaveScheduleSettings,
    super.key,
  });

  final List<AttendanceDeviceRecord> devices;
  final bool canReadSensitive;
  final bool canManage;
  final Future<Map<String, dynamic>> Function(
    AttendanceDeviceRecord device,
    bool automaticSync,
    int intervalMinutes,
    List<int> retryDelaysSeconds,
  )?
  onSaveScheduleSettings;

  @override
  State<AttendanceDeviceManagement> createState() =>
      _AttendanceDeviceManagementState();
}

class _AttendanceDeviceManagementState
    extends State<AttendanceDeviceManagement> {
  final Map<String, bool> _scheduleDrafts = {};
  final Map<String, String> _intervalDrafts = {};
  final Map<String, bool> _savedAutomaticSyncs = {};
  final Map<String, int> _savedSyncIntervals = {};
  final Map<String, List<int>> _savedRetryDelays = {};
  final Map<String, bool> _executionEnabled = {};
  final Map<String, String> _saveErrors = {};
  final Map<String, TextEditingController> _intervalControllers = {};
  final Map<String, TextEditingController> _retryControllers = {};
  final Map<String, String> _retryDrafts = {};
  final Set<String> _savingSettings = {};

  @override
  void dispose() {
    for (final controller in _intervalControllers.values) {
      controller.dispose();
    }
    for (final controller in _retryControllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  TextEditingController _intervalController(AttendanceDeviceRecord device) =>
      _intervalControllers.putIfAbsent(
        device.id,
        () => TextEditingController(
          text: device.syncIntervalMinutes?.toString() ?? '',
        ),
      );

  TextEditingController _retryController(AttendanceDeviceRecord device) =>
      _retryControllers.putIfAbsent(
        device.id,
        () => TextEditingController(
          text: device.retryDelaysSeconds.join(', '),
        ),
      );

  Future<void> _saveSchedule(AttendanceDeviceRecord device) async {
    final canManage = device.canManage ?? widget.canManage;
    final saveSettings = widget.onSaveScheduleSettings;
    if (!canManage ||
        saveSettings == null ||
        !device.syncSettingsLoaded ||
        _savingSettings.contains(device.id)) {
      return;
    }
    final interval = int.tryParse(
      _intervalDrafts[device.id] ??
          _savedSyncIntervals[device.id]?.toString() ??
          device.syncIntervalMinutes?.toString() ??
          '',
    );
    if (interval == null || interval < 1 || interval > 1440) {
      setState(() => _saveErrors[device.id] = _deviceStrings(context).intervalInvalid);
      return;
    }
    final retryDelaysText =
        _retryDrafts[device.id] ??
        _savedRetryDelays[device.id]?.join(', ') ??
        device.retryDelaysSeconds.join(', ');
    final retryDelays = _parseRetryDelays(retryDelaysText);
    if (retryDelays == null) {
      setState(() => _saveErrors[device.id] = _deviceStrings(context).retryInvalid);
      return;
    }
    setState(() {
      _savingSettings.add(device.id);
      _saveErrors.remove(device.id);
    });
    try {
      final result = await saveSettings(
        device,
        _scheduleDrafts[device.id] ??
            _savedAutomaticSyncs[device.id] ??
            device.automaticSync,
        interval,
        retryDelays,
      );
      if (!mounted) return;
      final savedAutomaticSync = result['automatic_sync'] == true;
      final savedInterval = result['interval_minutes'];
      setState(() {
        _savedAutomaticSyncs[device.id] = savedAutomaticSync;
        if (savedInterval is int) {
          _savedSyncIntervals[device.id] = savedInterval;
          _intervalDrafts[device.id] = '$savedInterval';
          _intervalController(device).text = '$savedInterval';
        }
        final savedRetries = result['retry_delays_seconds'];
        if (savedRetries is List) {
          final delays = savedRetries.whereType<int>().toList(growable: false);
          _savedRetryDelays[device.id] = delays;
          _retryDrafts[device.id] = delays.join(', ');
          _retryController(device).text = delays.join(', ');
        }
        _executionEnabled[device.id] = result['execution_enabled'] == true;
        _scheduleDrafts[device.id] = savedAutomaticSync;
      });
    } catch (_) {
      if (mounted) {
        setState(
          () => _saveErrors[device.id] = _deviceStrings(context).saveFailed,
        );
      }
    } finally {
      if (mounted) setState(() => _savingSettings.remove(device.id));
    }
  }

  List<int>? _parseRetryDelays(String value) {
    if (value.trim().isEmpty) return const [];
    final parts = value.split(',').map((part) => part.trim()).toList();
    if (parts.length > 4) return null;
    final delays = <int>[];
    for (final part in parts) {
      final delay = int.tryParse(part);
      if (delay == null || delay < 0 || delay > 604800) return null;
      delays.add(delay);
    }
    return delays;
  }

  @override
  Widget build(BuildContext context) {
    final strings = _deviceStrings(context);
    if (!widget.canReadSensitive) {
      return Scaffold(
        appBar: AppBar(title: Text(strings.title)),
        body: Center(child: Text(strings.denied)),
      );
    }

    return Scaffold(
      appBar: AppBar(title: Text(strings.title)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.info_outline),
                  const SizedBox(width: 12),
                  Expanded(child: Text(strings.safeMode)),
                ],
              ),
            ),
          ),
          if (widget.devices.isEmpty)
            Padding(
              padding: const EdgeInsets.all(24),
              child: Center(child: Text(strings.noDevices)),
            ),
          for (final device in widget.devices) _deviceCard(context, device),
        ],
      ),
    );
  }

  Widget _deviceCard(BuildContext context, AttendanceDeviceRecord device) {
    final strings = _deviceStrings(context);
    AttendanceDeviceLogEntry? recordedFailure;
    for (final log in device.logs) {
      if (log.outcome.toLowerCase() == 'failed') {
        recordedFailure = log;
        break;
      }
    }
    final statusAlert = switch (device.connectionStatus) {
      'tcp_unreachable' => strings.unreachableAlert,
      'test_blocked' => strings.blockedAlert,
      _ => recordedFailure == null ? null : strings.failureAlert,
    };
    final safeFailureCode = _safeErrorCode(recordedFailure?.errorCode);
    final savedAutomaticSync =
        _savedAutomaticSyncs[device.id] ?? device.automaticSync;
    final savedSyncInterval =
        _savedSyncIntervals[device.id] ?? device.syncIntervalMinutes;
    final savedRetryDelays =
        _savedRetryDelays[device.id] ?? device.retryDelaysSeconds;
    final canEditSchedule = (device.canManage ?? widget.canManage) &&
        (widget.onSaveScheduleSettings == null || device.syncSettingsLoaded);
    final scheduleDraft = _scheduleDrafts[device.id] ?? savedAutomaticSync;
    final executionEnabled =
        _executionEnabled[device.id] ?? device.syncExecutionEnabled;
    final status = _connectionLabel(context, device.connectionStatus);

    return Card(
      key: ValueKey('attendance-device-${device.id}'),
      margin: const EdgeInsets.only(top: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.devices),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    device.name,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                Chip(label: Text(status)),
              ],
            ),
            Text('${strings.manufacturer}: ${device.manufacturer}'),
            if ((device.branchName ?? '').isNotEmpty)
              Text('${strings.branch}: ${device.branchName}'),
            const SizedBox(height: 8),
            Text(
              '${strings.lastConnectionTest}: '
              '${_dateOrUnknown(context, device.lastConnectionTestAt)}',
            ),
            Text(
              '${strings.lastSync}: '
              '${_dateOrUnknown(context, device.lastSyncAt)}',
            ),
            Text(
              '${strings.savedAutomaticSync}: '
              '${savedAutomaticSync ? strings.enabled : strings.disabled}',
            ),
            if (statusAlert != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Semantics(
                  liveRegion: true,
                  child: Container(
                    key: ValueKey('attendance-device-alert-${device.id}'),
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.errorContainer,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      '$statusAlert${safeFailureCode == null ? '' : ' ($safeFailureCode)'}',
                    ),
                  ),
                ),
              ),
            const Divider(height: 24),
            Text(
              strings.scheduleTitle,
              style: Theme.of(context).textTheme.titleSmall,
            ),
            Text(
              '${strings.savedInterval}: ${savedSyncInterval == null ? strings.unknown : '$savedSyncInterval ${strings.minutes}'}',
            ),
            Text(
              '${strings.execution}: '
              '${executionEnabled ? strings.executionEnabled : strings.executionDisabled}',
            ),
            Text(
              '${strings.savedRetryDelays}: '
              '${!device.syncSettingsLoaded
                  ? strings.unknown
                  : savedRetryDelays.isEmpty
                  ? strings.noRetries
                  : savedRetryDelays.join(', ')}',
            ),
            if (widget.onSaveScheduleSettings != null &&
                !device.syncSettingsLoaded)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(strings.settingsUnavailable),
              ),
            SwitchListTile(
              key: ValueKey('attendance-device-schedule-draft-${device.id}'),
              contentPadding: EdgeInsets.zero,
              title: Text(strings.scheduleDraft),
              subtitle: Text(strings.draftOnly),
              value: scheduleDraft,
              onChanged: canEditSchedule
                  ? (value) => setState(() => _scheduleDrafts[device.id] = value)
                  : null,
            ),
            TextField(
              key: ValueKey('attendance-device-interval-draft-${device.id}'),
              controller: _intervalController(device),
              enabled: canEditSchedule,
              keyboardType: TextInputType.number,
              onChanged: (value) => setState(() {
                _intervalDrafts[device.id] = value;
              }),
              decoration: InputDecoration(
                labelText: strings.intervalDraft,
                helperText: widget.onSaveScheduleSettings == null
                    ? strings.draftOnly
                    : strings.intervalHelper,
              ),
            ),
            TextField(
              key: ValueKey('attendance-device-retry-draft-${device.id}'),
              controller: _retryController(device),
              enabled: canEditSchedule,
              keyboardType: TextInputType.number,
              onChanged: (value) => setState(() {
                _retryDrafts[device.id] = value;
              }),
              decoration: InputDecoration(
                labelText: strings.retryDelays,
                helperText: widget.onSaveScheduleSettings == null
                    ? strings.draftOnly
                    : strings.retryHelper,
              ),
            ),
            if (widget.onSaveScheduleSettings != null &&
                (device.canManage ?? widget.canManage) &&
                device.syncSettingsLoaded) ...[
              if (_saveErrors[device.id] case final error?)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    error,
                    style: TextStyle(color: Theme.of(context).colorScheme.error),
                  ),
                ),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: OutlinedButton.icon(
                    key: ValueKey('attendance-device-schedule-save-${device.id}'),
                    onPressed: _savingSettings.contains(device.id)
                        ? null
                        : () => _saveSchedule(device),
                    icon: _savingSettings.contains(device.id)
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.save_outlined),
                    label: Text(strings.saveSettings),
                  ),
                ),
              ),
            ],
            const SizedBox(height: 8),
            Text(strings.logTitle, style: Theme.of(context).textTheme.titleSmall),
            if (device.logs.isEmpty)
              Text(strings.noLogs)
            else
              for (final log in device.logs)
                ListTile(
                  key: ValueKey('attendance-device-log-${device.id}-${log.operation}-${log.createdAt ?? ''}'),
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    log.outcome.toLowerCase() == 'failed'
                        ? Icons.error_outline
                        : Icons.history,
                  ),
                  title: Text(
                    '${_logOperationLabel(context, log.operation)} · '
                    '${_logOutcomeLabel(context, log.outcome)}',
                  ),
                  subtitle: _safeErrorCode(log.errorCode) case final code?
                      ? Text(code)
                      : null,
                ),
            const SizedBox(height: 8),
            Text(strings.syncRunsTitle, style: Theme.of(context).textTheme.titleSmall),
            if (device.syncRuns.isEmpty)
              Text(strings.noSyncRuns)
            else
              for (final run in device.syncRuns) ...[
                ListTile(
                  key: ValueKey(
                    'attendance-device-sync-run-${device.id}-${run.scheduledAt ?? ''}',
                  ),
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.sync),
                  title: Text(
                    '${strings.syncRun} · ${_syncRunStatusLabel(context, run.status)}',
                  ),
                  subtitle: Text(
                    '${strings.scheduledAt}: ${_dateOrUnknown(context, run.scheduledAt)} · '
                    '${strings.attemptCount}: ${run.attemptCount}',
                  ),
                ),
                for (final attempt in run.attempts)
                  ListTile(
                    key: ValueKey(
                      'attendance-device-sync-attempt-${device.id}-${run.scheduledAt ?? ''}-${attempt.attemptNumber}',
                    ),
                    contentPadding: const EdgeInsetsDirectional.only(start: 28),
                    leading: Icon(
                      attempt.outcome == 'failed'
                          ? Icons.error_outline
                          : Icons.history,
                    ),
                    title: Text(
                      '${strings.attempt} ${attempt.attemptNumber} · '
                      '${_logOutcomeLabel(context, attempt.outcome)}',
                    ),
                    subtitle: Text(_syncAttemptDetails(context, attempt)),
                  ),
              ],
          ],
        ),
      ),
    );
  }

  String _dateOrUnknown(BuildContext context, DateTime? value) {
    if (value == null) return _deviceStrings(context).unknown;
    final local = value.toLocal();
    return '${local.year.toString().padLeft(4, '0')}-'
        '${local.month.toString().padLeft(2, '0')}-'
        '${local.day.toString().padLeft(2, '0')} '
        '${local.hour.toString().padLeft(2, '0')}:'
        '${local.minute.toString().padLeft(2, '0')}';
  }

  String _syncAttemptDetails(
    BuildContext context,
    AttendanceDeviceSyncAttemptEntry attempt,
  ) {
    final strings = _deviceStrings(context);
    final safeCode = _safeErrorCode(attempt.errorCode);
    return '${strings.recordsSeen}: ${attempt.recordsSeen} · '
        '${strings.recordsImported}: ${attempt.recordsImported} · '
        '${strings.duplicates}: ${attempt.recordsDuplicates} · '
        '${strings.unmapped}: ${attempt.recordsUnmapped} · '
        '${_dateOrUnknown(context, attempt.createdAt)}'
        '${safeCode == null ? '' : ' · $safeCode'}';
  }
}

({
  String title,
  String denied,
  String safeMode,
  String noDevices,
  String manufacturer,
  String branch,
  String lastConnectionTest,
  String lastSync,
  String savedAutomaticSync,
  String savedInterval,
  String minutes,
  String execution,
  String executionEnabled,
  String executionDisabled,
  String enabled,
  String disabled,
  String failureAlert,
  String unreachableAlert,
  String blockedAlert,
  String scheduleTitle,
  String scheduleDraft,
  String draftOnly,
  String intervalDraft,
  String intervalHelper,
  String intervalInvalid,
  String saveSettings,
  String saveFailed,
  String savedRetryDelays,
  String noRetries,
  String retryDelays,
  String retryHelper,
  String retryInvalid,
  String settingsUnavailable,
  String logTitle,
  String noLogs,
  String syncRunsTitle,
  String noSyncRuns,
  String syncRun,
  String scheduledAt,
  String attemptCount,
  String attempt,
  String recordsSeen,
  String recordsImported,
  String duplicates,
  String unmapped,
  String unknown,
}) _deviceStrings(BuildContext context) {
  final locale = Localizations.localeOf(context).languageCode;
  if (locale == 'ar') {
    return (
      title: 'إدارة أجهزة الحضور',
      denied: 'لا تملك صلاحية قراءة بيانات الأجهزة.',
      safeMode: 'حفظ الإعدادات يخزنها فقط. التنفيذ المجدول معطل، وهذا العرض لا يتصل بأي جهاز.',
      noDevices: 'لا توجد أجهزة لعرضها.',
      manufacturer: 'الشركة المصنعة',
      branch: 'الفرع',
      lastConnectionTest: 'آخر اختبار اتصال',
      lastSync: 'آخر مزامنة',
      savedAutomaticSync: 'إعداد المزامنة المحفوظ',
      savedInterval: 'الفاصل المحفوظ',
      minutes: 'دقيقة',
      execution: 'التنفيذ المجدول',
      executionEnabled: 'متاح',
      executionDisabled: 'معطل',
      enabled: 'مفعّل',
      disabled: 'متوقف',
      failureAlert: 'تنبيه: فشل آخر إجراء مسجل',
      unreachableAlert: 'تنبيه: آخر اختبار TCP لم يصل إلى الجهاز',
      blockedAlert: 'تنبيه: حُظر اختبار الاتصال ولم يُنفذ اتصال بالجهاز',
      scheduleTitle: 'إعدادات المزامنة ومسودة الإعادة',
      scheduleDraft: 'تضمين المزامنة التلقائية (مسودة)',
      draftOnly: 'التعديلات مسودة حتى الحفظ؛ الحفظ لا يبدأ المزامنة.',
      intervalDraft: 'الفاصل بالدقائق',
      intervalHelper: 'الفاصل من 1 إلى 1440 دقيقة؛ الحفظ يخزن الإعداد فقط.',
      intervalInvalid: 'أدخل فاصلاً صحيحاً بين 1 و1440 دقيقة.',
      saveSettings: 'حفظ الإعدادات',
      saveFailed: 'تعذر حفظ الإعدادات. راجع الصلاحية وحاول مجدداً.',
      savedRetryDelays: 'فواصل الإعادة المحفوظة (ثوانٍ)',
      noRetries: 'لا توجد محاولات إعادة',
      retryDelays: 'فواصل الإعادة بالثواني',
      retryHelper: 'حتى 4 فواصل مفصولة بفواصل؛ كل منها من 0 إلى 604800 ثانية. اتركه فارغاً بلا إعادة.',
      retryInvalid: 'أدخل حتى 4 فواصل بين 0 و604800 ثانية، أو اترك الحقل فارغاً.',
      settingsUnavailable: 'تعذر تحميل الإعدادات المحفوظة؛ لن يتم تفعيل الحفظ لتجنب استبدالها.',
      logTitle: 'سجل الأجهزة',
      noLogs: 'لا توجد سجلات.',
      syncRunsTitle: 'تشغيلات المزامنة المسجلة',
      noSyncRuns: 'لا توجد تشغيلات مجدولة مسجلة.',
      syncRun: 'تشغيل مزامنة',
      scheduledAt: 'موعد التشغيل',
      attemptCount: 'عدد المحاولات',
      attempt: 'المحاولة',
      recordsSeen: 'المسجلة',
      recordsImported: 'المستوردة',
      duplicates: 'المكررة',
      unmapped: 'غير المعيّنة',
      unknown: 'غير متوفر',
    );
  }
  if (locale == 'fr') {
    return (
      title: 'Gestion des appareils de présence',
      denied: 'Vous ne pouvez pas consulter les appareils.',
      safeMode: 'L’enregistrement stocke uniquement les paramètres. L’exécution planifiée est désactivée et aucun appareil n’est contacté.',
      noDevices: 'Aucun appareil à afficher.',
      manufacturer: 'Fabricant',
      branch: 'Site',
      lastConnectionTest: 'Dernier test de connexion',
      lastSync: 'Dernière synchronisation',
      savedAutomaticSync: 'Paramètre de synchronisation enregistré',
      savedInterval: 'Intervalle enregistré',
      minutes: 'min',
      execution: 'Exécution planifiée',
      executionEnabled: 'Disponible',
      executionDisabled: 'Désactivée',
      enabled: 'Activé',
      disabled: 'Désactivé',
      failureAlert: 'Alerte : dernière opération enregistrée en échec',
      unreachableAlert: 'Alerte : le dernier test TCP n’a pas atteint l’appareil',
      blockedAlert: 'Alerte : test bloqué ; aucun accès à l’appareil n’a été tenté',
      scheduleTitle: 'Paramètres de synchronisation et brouillon de reprise',
      scheduleDraft: 'Inclure la synchronisation automatique (brouillon)',
      draftOnly: 'Les modifications restent en brouillon jusqu’à l’enregistrement ; aucun lancement.',
      intervalDraft: 'Intervalle en minutes',
      intervalHelper: 'Intervalle de 1 à 1 440 minutes ; l’enregistrement stocke le paramètre uniquement.',
      intervalInvalid: 'Saisissez un intervalle entre 1 et 1 440 minutes.',
      saveSettings: 'Enregistrer les paramètres',
      saveFailed: 'Impossible d’enregistrer. Vérifiez vos droits et réessayez.',
      savedRetryDelays: 'Délais de reprise enregistrés (s)',
      noRetries: 'Aucune reprise configurée',
      retryDelays: 'Délais de reprise en secondes',
      retryHelper: 'Jusqu’à 4 délais séparés par des virgules, de 0 à 604 800 s. Laissez vide pour aucune reprise.',
      retryInvalid: 'Saisissez jusqu’à 4 délais de 0 à 604 800 s, ou laissez vide.',
      settingsUnavailable: 'Paramètres enregistrés indisponibles ; l’enregistrement est désactivé pour éviter de les remplacer.',
      logTitle: 'Journal des appareils',
      noLogs: 'Aucun journal.',
      syncRunsTitle: 'Exécutions de synchronisation enregistrées',
      noSyncRuns: 'Aucune exécution planifiée enregistrée.',
      syncRun: 'Exécution de synchronisation',
      scheduledAt: 'Planifiée',
      attemptCount: 'Tentatives',
      attempt: 'Tentative',
      recordsSeen: 'Vues',
      recordsImported: 'Importées',
      duplicates: 'Doublons',
      unmapped: 'Sans correspondance',
      unknown: 'Indisponible',
    );
  }
  return (
    title: 'Attendance device management',
    denied: 'You do not have permission to view device information.',
    safeMode: 'Saving stores configuration only. Scheduled execution is disabled, and this view never contacts a device.',
    noDevices: 'No devices to display.',
    manufacturer: 'Manufacturer',
    branch: 'Branch',
    lastConnectionTest: 'Last connection test',
    lastSync: 'Last sync',
    savedAutomaticSync: 'Saved automatic-sync setting',
    savedInterval: 'Saved interval',
    minutes: 'min',
    execution: 'Scheduled execution',
    executionEnabled: 'Available',
    executionDisabled: 'Disabled',
    enabled: 'Enabled',
    disabled: 'Disabled',
    failureAlert: 'Alert: the latest recorded operation failed',
    unreachableAlert: 'Alert: the last TCP test could not reach the device',
    blockedAlert: 'Alert: connection test blocked; no device call was made',
    scheduleTitle: 'Synchronization settings and retry draft',
    scheduleDraft: 'Include automatic sync (draft)',
    draftOnly: 'Edits remain a draft until saved; saving never starts a sync.',
    intervalDraft: 'Interval in minutes',
    intervalHelper: 'Use 1–1440 minutes. Saving stores the setting only.',
    intervalInvalid: 'Enter an interval from 1 to 1440 minutes.',
    saveSettings: 'Save settings',
    saveFailed: 'Settings could not be saved. Check access and retry.',
    savedRetryDelays: 'Saved retry delays (seconds)',
    noRetries: 'No retries configured',
    retryDelays: 'Retry delays in seconds',
    retryHelper: 'Up to 4 comma-separated delays from 0 to 604800 seconds. Leave blank for no retries.',
    retryInvalid: 'Enter up to 4 delays from 0 to 604800 seconds, or leave blank.',
    settingsUnavailable: 'Saved settings could not be loaded; saving is disabled to avoid replacing them.',
    logTitle: 'Device log',
    noLogs: 'No log entries.',
    syncRunsTitle: 'Recorded sync runs',
    noSyncRuns: 'No scheduled runs are recorded.',
    syncRun: 'Sync run',
    scheduledAt: 'Scheduled',
    attemptCount: 'Attempts',
    attempt: 'Attempt',
    recordsSeen: 'Seen',
    recordsImported: 'Imported',
    duplicates: 'Duplicates',
    unmapped: 'Unmapped',
    unknown: 'Not available',
  );
}
