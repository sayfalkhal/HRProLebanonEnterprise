/// A read-only summary of the device and its persisted operation logs.
///
/// This monitor deliberately performs no network, database, or notification
/// work. Callers pass the device and log snapshots already returned by the
/// existing attendance API. Connector execution and alert delivery remain
/// separate integration work.
final class AttendanceDeviceMonitorResult {
  const AttendanceDeviceMonitorResult({
    required this.deviceId,
    required this.deviceName,
    required this.connectionStatus,
    required this.automaticSyncEnabled,
    required this.lastSyncAt,
    required this.lastConnectionTestAt,
    required this.latestSyncOperation,
    required this.latestSyncOutcome,
    required this.latestSyncErrorCode,
    required this.latestSyncDuplicates,
    required this.latestSyncUnmapped,
    required this.alertCodes,
  });

  final String deviceId;
  final String deviceName;
  final String connectionStatus;
  final bool automaticSyncEnabled;
  final String? lastSyncAt;
  final String? lastConnectionTestAt;
  final String? latestSyncOperation;
  final String? latestSyncOutcome;
  final String? latestSyncErrorCode;
  final int latestSyncDuplicates;
  final int latestSyncUnmapped;
  final List<String> alertCodes;

  bool get needsAttention => alertCodes.isNotEmpty;

  Map<String, Object?> toJson() => {
    'device_id': deviceId,
    'device_name': deviceName,
    'connection_status': connectionStatus,
    'automatic_sync_enabled': automaticSyncEnabled,
    'last_sync_at': lastSyncAt,
    'last_connection_test_at': lastConnectionTestAt,
    'latest_sync_operation': latestSyncOperation,
    'latest_sync_outcome': latestSyncOutcome,
    'latest_sync_error_code': latestSyncErrorCode,
    'latest_sync_duplicates': latestSyncDuplicates,
    'latest_sync_unmapped': latestSyncUnmapped,
    'alert_codes': List<String>.unmodifiable(alertCodes),
    'needs_attention': needsAttention,
  };
}

/// Converts existing device and log snapshots to a safe monitoring summary.
///
/// The accepted status and operation values match the current attendance
/// data contract. Unknown values are reduced to `unknown`; raw device details
/// and encrypted/log message content are never copied into the result.
final class AttendanceDeviceMonitor {
  static const _connectionStatuses = {
    'not_configured',
    'not_tested',
    'tcp_reachable',
    'tcp_unreachable',
    'test_blocked',
  };

  static const _syncOperations = {
    'manual_sync',
    'automatic_sync',
    'manual_import',
  };

  AttendanceDeviceMonitorResult summarize({
    required Map<String, Object?> device,
    Iterable<Map<String, Object?>> logs = const [],
  }) {
    final connectionStatus = _knownValue(
      device['connection_status'],
      _connectionStatuses,
    );
    final syncLog = _latestSyncLog(logs);
    final duplicateCount = _nonNegativeInt(syncLog?['records_duplicates']);
    final unmappedCount = _nonNegativeInt(syncLog?['records_unmapped']);
    final syncOutcome = _safeCode(syncLog?['outcome']);
    final syncError = _safeCode(syncLog?['error_code']);
    final alerts = <String>{};

    if (connectionStatus == 'tcp_unreachable') {
      alerts.add('connection_failed');
    } else if (connectionStatus == 'test_blocked') {
      alerts.add('connection_test_blocked');
    }
    if (syncLog != null && syncOutcome == 'failed') {
      alerts.add('sync_failed');
    }
    if (duplicateCount > 0) alerts.add('duplicate_records_reported');
    if (unmappedCount > 0) alerts.add('unmapped_records_reported');

    return AttendanceDeviceMonitorResult(
      deviceId: _safeText(device['id']),
      deviceName: _safeText(device['name']),
      connectionStatus: connectionStatus,
      automaticSyncEnabled: device['automatic_sync'] == true,
      lastSyncAt: _safeTimestamp(device['last_sync_at']),
      lastConnectionTestAt: _safeTimestamp(
        device['last_connection_test_at'],
      ),
      latestSyncOperation: _safeCode(syncLog?['operation']),
      latestSyncOutcome: syncOutcome,
      latestSyncErrorCode: syncError,
      latestSyncDuplicates: duplicateCount,
      latestSyncUnmapped: unmappedCount,
      alertCodes: List<String>.unmodifiable(alerts),
    );
  }

  Map<String, Object?>? _latestSyncLog(
    Iterable<Map<String, Object?>> logs,
  ) {
    Map<String, Object?>? latest;
    DateTime? latestAt;
    for (final log in logs) {
      final operation = log['operation'];
      if (operation is! String || !_syncOperations.contains(operation)) {
        continue;
      }
      final at = _dateTime(log['created_at']);
      if (at == null) continue;
      if (latestAt == null || at.isAfter(latestAt)) {
        latest = log;
        latestAt = at;
      }
    }
    return latest;
  }

  static String _knownValue(Object? value, Set<String> allowed) =>
      value is String && allowed.contains(value) ? value : 'unknown';

  static String _safeText(Object? value) =>
      value is String ? value : '';

  static String? _safeTimestamp(Object? value) {
    if (value is! String || _dateTime(value) == null) return null;
    return value;
  }

  static DateTime? _dateTime(Object? value) =>
      value is String ? DateTime.tryParse(value) : null;

  static int _nonNegativeInt(Object? value) =>
      value is int && value > 0 ? value : 0;

  static String? _safeCode(Object? value) {
    if (value is! String || value.isEmpty || value.length > 64) return null;
    final safe = RegExp(r'^[a-z0-9_]+$');
    return safe.hasMatch(value) ? value : null;
  }
}
