import 'dart:async';
import 'dart:io';

/// Reads already-decoded attendance rows from an explicitly configured source.
///
/// Implementations own source access and must provide a stable [source_key]
/// for every row. This interface deliberately does not prescribe a device
/// protocol, SDK, or transport.
abstract interface class DeviceAttendanceReader {
  Future<List<Map<String, Object?>>> readRecords();
}

/// Reads, validates, and normalizes device rows for the existing attendance
/// import contract.
class ZktecoConnector {
  ZktecoConnector({
    required DeviceAttendanceReader reader,
    int maxAttempts = 3,
    Duration retryDelay = const Duration(milliseconds: 250),
  }) : _reader = reader,
       _maxAttempts = _validateMaxAttempts(maxAttempts),
       _retryDelay = _validateRetryDelay(retryDelay);

  static const int maxBatchSize = 500;
  static const Set<String> supportedDirections = {
    'in',
    'out',
    'break_start',
    'break_end',
    'unknown',
  };
  static final RegExp _timestampWithOffset = RegExp(
    r'^\d{4}-\d{2}-\d{2}T.+(?:Z|[+-]\d{2}:\d{2})$',
  );

  final DeviceAttendanceReader _reader;
  final int _maxAttempts;
  final Duration _retryDelay;

  /// Returns rows using the field names accepted by the current import API.
  ///
  /// Only connection and timeout failures from the reader are retried.
  /// Validation errors are returned immediately and no partial batch is ever
  /// returned. Rows are preserved in source order; duplicate handling remains
  /// the responsibility of the attendance importer.
  Future<List<Map<String, dynamic>>> readAndNormalize() async {
    final rawRecords = await _readWithRetry();
    if (rawRecords.isEmpty || rawRecords.length > maxBatchSize) {
      throw const FormatException('Invalid device attendance record count');
    }

    return rawRecords.map(_normalizeRecord).toList(growable: false);
  }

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

  Map<String, dynamic> _normalizeRecord(Map<String, Object?> raw) {
    final userCodeValue = raw['external_user_code'];
    if (userCodeValue is! String) {
      throw const FormatException('Invalid external user code');
    }
    final userCode = userCodeValue.trim();
    if (userCodeValue.contains('\u0000') ||
        userCode.isEmpty ||
        userCode.runes.length > 160) {
      throw const FormatException('Invalid external user code');
    }

    final timestampValue = raw['occurred_at'];
    if (timestampValue is! String ||
        !_timestampWithOffset.hasMatch(timestampValue)) {
      throw const FormatException('Timestamp must include an offset');
    }
    final parsedTimestamp = DateTime.tryParse(timestampValue);
    if (parsedTimestamp == null) {
      throw const FormatException('Invalid timestamp');
    }

    final direction = raw['direction'];
    if (direction is! String || !supportedDirections.contains(direction)) {
      throw const FormatException('Invalid attendance direction');
    }

    final sourceKeyValue = raw['source_key'];
    if (sourceKeyValue is! String) {
      throw const FormatException('Invalid source key');
    }
    final sourceKey = sourceKeyValue.trim();
    if (sourceKeyValue.contains('\u0000') ||
        sourceKey.isEmpty ||
        sourceKey.runes.length > 200) {
      throw const FormatException('Invalid source key');
    }

    return <String, dynamic>{
      'external_user_code': userCode,
      'occurred_at': parsedTimestamp.toUtc().toIso8601String(),
      'direction': direction,
      'source_key': sourceKey,
    };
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
