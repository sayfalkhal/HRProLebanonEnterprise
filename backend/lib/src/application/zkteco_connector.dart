import 'dart:async';
import 'dart:io';

import 'attendance_device_connector.dart';

/// Reads already-decoded attendance rows from an explicitly configured source.
///
/// Implementations own source access and must not assume a device protocol,
/// SDK, or transport. This boundary does not connect to a physical device.
abstract interface class ZktecoAttendanceReader {
  Future<List<Map<String, Object?>>> readRecords();
}

/// ZKTeco manufacturer adapter for neutral, already-decoded attendance rows.
///
/// Normalization and stable source-key generation are delegated to
/// [AttendanceMovement.normalize].
class ZktecoConnector implements AttendanceDeviceAdapter {
  ZktecoConnector({
    required ZktecoAttendanceReader reader,
    int maxAttempts = 3,
    Duration retryDelay = const Duration(milliseconds: 250),
  }) : _reader = reader,
       _maxAttempts = _validateMaxAttempts(maxAttempts),
       _retryDelay = _validateRetryDelay(retryDelay);

  static const int maxBatchSize = 500;
  static final RegExp _timestampWithOffset = RegExp(
    r'^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2})(?::(\d{2})(?:\.\d{1,6})?)?(?:Z|[+-](\d{2}):(\d{2}))$',
  );

  final ZktecoAttendanceReader _reader;
  final int _maxAttempts;
  final Duration _retryDelay;

  @override
  String get manufacturer => 'zkteco';

  @override
  String get adapterVersion => 'zkteco-neutral-record-v1';

  /// Reads a complete batch and delegates each row to the shared movement
  /// normalizer. Input rows use `external_user_code`, `occurred_at`
  /// (DateTime or an offset-bearing timestamp string), `direction`, and an
  /// optional `source_event_id`. The normalizer generates stable source and
  /// idempotency keys; rows and their order are preserved without deduping.
  Future<List<AttendanceMovement>> readAndNormalize({
    required String deviceId,
  }) async {
    final rawRecords = await _readWithRetry();
    if (rawRecords.isEmpty || rawRecords.length > maxBatchSize) {
      throw const FormatException('Invalid device attendance record count');
    }

    return rawRecords
        .map((record) => _normalizeRecord(deviceId, record))
        .toList(growable: false);
  }

  @override
  AttendanceMovement normalize({
    required String deviceId,
    required String externalUserCode,
    required DateTime occurredAt,
    required Object direction,
    String? sourceEventId,
  }) => AttendanceMovement.normalize(
    deviceId: deviceId,
    externalUserCode: externalUserCode,
    occurredAt: occurredAt,
    direction: direction,
    sourceEventId: sourceEventId,
  );

  Future<List<Map<String, Object?>>> _readWithRetry() async {
    for (var attempt = 1; ; attempt++) {
      try {
        return await _reader.readRecords();
      } on SocketException {
        if (attempt >= _maxAttempts) rethrow;
      } on TimeoutException {
        if (attempt >= _maxAttempts) rethrow;
      }
      await Future<void>.delayed(_retryDelay);
    }
  }

  AttendanceMovement _normalizeRecord(
    String deviceId,
    Map<String, Object?> raw,
  ) {
    final externalUserCode = raw['external_user_code'];
    if (externalUserCode is! String) {
      throw const FormatException('Invalid external user code');
    }

    final occurredAt = _readTimestamp(raw['occurred_at']);
    final direction = raw['direction'];
    if (direction == null) {
      throw const FormatException('Invalid attendance direction');
    }

    final sourceEventIdValue = raw['source_event_id'];
    if (sourceEventIdValue != null && sourceEventIdValue is! String) {
      throw const FormatException('Invalid source event id');
    }

    return normalize(
      deviceId: deviceId,
      externalUserCode: externalUserCode,
      occurredAt: occurredAt,
      direction: direction,
      sourceEventId: sourceEventIdValue as String?,
    );
  }

  DateTime _readTimestamp(Object? value) {
    if (value is DateTime) return value;
    if (value is! String) {
      throw const FormatException('Timestamp must include an offset');
    }
    final match = _timestampWithOffset.firstMatch(value);
    if (match == null || match.end != value.length) {
      throw const FormatException('Timestamp must include an offset');
    }
    final year = int.parse(match.group(1)!);
    final month = int.parse(match.group(2)!);
    final day = int.parse(match.group(3)!);
    final civil = DateTime.utc(year, month, day);
    if (year < 1 || civil.year != year || civil.month != month ||
        civil.day != day || int.parse(match.group(4)!) > 23 ||
        int.parse(match.group(5)!) > 59 ||
        int.parse(match.group(6) ?? '0') > 59 ||
        int.parse(match.group(7) ?? '0') > 23 ||
        int.parse(match.group(8) ?? '0') > 59) {
      throw const FormatException('Invalid timestamp');
    }
    final parsed = DateTime.tryParse(value);
    if (parsed == null) throw const FormatException('Invalid timestamp');
    return parsed;
  }

  static int _validateMaxAttempts(int value) {
    if (value < 1 || value > 5) {
      throw ArgumentError.value(value, 'maxAttempts', 'must be between 1 and 5');
    }
    return value;
  }

  static Duration _validateRetryDelay(Duration value) {
    if (value.isNegative) {
      throw ArgumentError.value(value, 'retryDelay', 'must not be negative');
    }
    return value;
  }
}
