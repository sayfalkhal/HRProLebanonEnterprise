import 'package:flutter/material.dart';

/// Safe, display-only device state supplied by the existing attendance API.
/// This screen deliberately has no connector or network dependency.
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
    this.logs = const [],
  });

  final String id;
  final String name;
  final String manufacturer;
  final String connectionStatus;
  final String? branchName;
  final DateTime? lastConnectionTestAt;
  final DateTime? lastSyncAt;
  final bool automaticSync;
  final List<AttendanceDeviceLogEntry> logs;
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
      _ => _deviceText(
        context,
        'نتيجة غير معروفة',
        'Unknown outcome',
        'Résultat inconnu',
      ),
    };

/// A mockable device-management view. Schedule controls are local drafts only:
/// they do not persist settings, start synchronization, or contact hardware.
class AttendanceDeviceManagement extends StatefulWidget {
  const AttendanceDeviceManagement({
    required this.devices,
    required this.canReadSensitive,
    required this.canManage,
    super.key,
  });

  final List<AttendanceDeviceRecord> devices;
  final bool canReadSensitive;
  final bool canManage;

  @override
  State<AttendanceDeviceManagement> createState() =>
      _AttendanceDeviceManagementState();
}

class _AttendanceDeviceManagementState
    extends State<AttendanceDeviceManagement> {
  final Map<String, bool> _scheduleDrafts = {};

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
    final scheduleDraft = _scheduleDrafts[device.id] ?? false;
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
              '${device.automaticSync ? strings.enabled : strings.disabled}',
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
            SwitchListTile(
              key: ValueKey('attendance-device-schedule-draft-${device.id}'),
              contentPadding: EdgeInsets.zero,
              title: Text(strings.scheduleDraft),
              subtitle: Text(strings.draftOnly),
              value: scheduleDraft,
              onChanged: widget.canManage
                  ? (value) => setState(() => _scheduleDrafts[device.id] = value)
                  : null,
            ),
            TextField(
              key: ValueKey('attendance-device-interval-draft-${device.id}'),
              enabled: widget.canManage,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: strings.intervalDraft,
                helperText: strings.draftOnly,
              ),
            ),
            TextField(
              key: ValueKey('attendance-device-retry-draft-${device.id}'),
              enabled: widget.canManage,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: strings.retryDraft,
                helperText: strings.draftOnly,
              ),
            ),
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
  String enabled,
  String disabled,
  String failureAlert,
  String unreachableAlert,
  String blockedAlert,
  String scheduleTitle,
  String scheduleDraft,
  String draftOnly,
  String intervalDraft,
  String retryDraft,
  String logTitle,
  String noLogs,
  String unknown,
}) _deviceStrings(BuildContext context) {
  final locale = Localizations.localeOf(context).languageCode;
  if (locale == 'ar') {
    return (
      title: 'إدارة أجهزة الحضور',
      denied: 'لا تملك صلاحية قراءة بيانات الأجهزة.',
      safeMode: 'عرض تجريبي فقط. لا يتصل هذا العرض بجهاز حقيقي ولا ينفذ مزامنة.',
      noDevices: 'لا توجد أجهزة لعرضها.',
      manufacturer: 'الشركة المصنعة',
      branch: 'الفرع',
      lastConnectionTest: 'آخر اختبار اتصال',
      lastSync: 'آخر مزامنة',
      savedAutomaticSync: 'إعداد المزامنة المحفوظ',
      enabled: 'مفعّل',
      disabled: 'متوقف',
      failureAlert: 'تنبيه: فشل آخر إجراء مسجل',
      unreachableAlert: 'تنبيه: آخر اختبار TCP لم يصل إلى الجهاز',
      blockedAlert: 'تنبيه: حُظر اختبار الاتصال ولم يُنفذ اتصال بالجهاز',
      scheduleTitle: 'جدولة المزامنة وإعادة المحاولة',
      scheduleDraft: 'تضمين المزامنة التلقائية (مسودة)',
      draftOnly: 'مسودة محلية فقط؛ لا تُحفظ ولا تشغّل مزامنة.',
      intervalDraft: 'الفاصل المقترح (مسودة)',
      retryDraft: 'عدد محاولات الإعادة المقترح (مسودة)',
      logTitle: 'سجل الأجهزة',
      noLogs: 'لا توجد سجلات.',
      unknown: 'غير متوفر',
    );
  }
  if (locale == 'fr') {
    return (
      title: 'Gestion des appareils de présence',
      denied: 'Vous ne pouvez pas consulter les appareils.',
      safeMode: 'Aperçu uniquement. Aucun appareil réel ni synchronisation ne sont contactés.',
      noDevices: 'Aucun appareil à afficher.',
      manufacturer: 'Fabricant',
      branch: 'Site',
      lastConnectionTest: 'Dernier test de connexion',
      lastSync: 'Dernière synchronisation',
      savedAutomaticSync: 'Paramètre de synchronisation enregistré',
      enabled: 'Activé',
      disabled: 'Désactivé',
      failureAlert: 'Alerte : dernière opération enregistrée en échec',
      unreachableAlert: 'Alerte : le dernier test TCP n’a pas atteint l’appareil',
      blockedAlert: 'Alerte : test bloqué ; aucun accès à l’appareil n’a été tenté',
      scheduleTitle: 'Planification et nouvelle tentative',
      scheduleDraft: 'Inclure la synchronisation automatique (brouillon)',
      draftOnly: 'Brouillon local uniquement ; aucun enregistrement ni lancement.',
      intervalDraft: 'Intervalle proposé (brouillon)',
      retryDraft: 'Nombre de tentatives proposé (brouillon)',
      logTitle: 'Journal des appareils',
      noLogs: 'Aucun journal.',
      unknown: 'Indisponible',
    );
  }
  return (
    title: 'Attendance device management',
    denied: 'You do not have permission to view device information.',
    safeMode: 'Preview only. This view does not contact a real device or run synchronization.',
    noDevices: 'No devices to display.',
    manufacturer: 'Manufacturer',
    branch: 'Branch',
    lastConnectionTest: 'Last connection test',
    lastSync: 'Last sync',
    savedAutomaticSync: 'Saved automatic-sync setting',
    enabled: 'Enabled',
    disabled: 'Disabled',
    failureAlert: 'Alert: the latest recorded operation failed',
    unreachableAlert: 'Alert: the last TCP test could not reach the device',
    blockedAlert: 'Alert: connection test blocked; no device call was made',
    scheduleTitle: 'Synchronization schedule and retry',
    scheduleDraft: 'Include automatic sync (draft)',
    draftOnly: 'Local draft only; it is not saved and starts no sync.',
    intervalDraft: 'Proposed interval (draft)',
    retryDraft: 'Proposed retry count (draft)',
    logTitle: 'Device log',
    noLogs: 'No log entries.',
    unknown: 'Not available',
  );
}
