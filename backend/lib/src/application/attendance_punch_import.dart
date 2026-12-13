import '../data/attendance.dart';
import 'attendance_device_connector.dart';

/// A normalized, single-device batch ready for the attendance data layer.
///
/// [operationId] is the idempotency key for this device's call to the data
/// layer. A multi-device import therefore needs a distinct operation ID for
/// each batch.
final class AttendancePunchImportBatch {
  AttendancePunchImportBatch({
    required this.deviceId,
    required this.operationId,
    required this.format,
    required List<AttendanceMovement> movements,
  }) : movements = List.unmodifiable(movements);

  final String deviceId;
  final String operationId;
  final String format;
  final List<AttendanceMovement> movements;
}

/// A result for one device batch. It contains only counts and identifiers,
/// never employee codes or other punch details.
final class AttendancePunchImportDeviceResult {
  const AttendancePunchImportDeviceResult({
    required this.deviceId,
    required this.operationId,
    required this.imported,
    required this.duplicates,
    required this.unmapped,
  });

  final String deviceId;
  final String operationId;
  final int imported;
  final int duplicates;
  final int unmapped;
}

/// Coordinates per-device imports while leaving identity, authorization,
/// deduplication, locked-period, and audit policy in [Attendance].
final class AttendancePunchImport {
  const AttendancePunchImport(this.attendance);

  final Attendance attendance;

  /// Imports one batch per device, preserving the normalized T033 records.
  ///
  /// All batch metadata is validated before the first data-layer call. Calls
  /// are then made sequentially; a data-layer error propagates unchanged and
  /// stops further batches from being submitted.
  Future<List<AttendancePunchImportDeviceResult>> importBatches({
    required String actor,
    required String company,
    required List<AttendancePunchImportBatch> batches,
  }) async {
    if (batches.isEmpty) {
      throw ArgumentError.value(batches, 'batches', 'Must not be empty.');
    }

    final deviceIds = <String>{};
    final operationIds = <String>{};
    for (final batch in batches) {
      if (batch.deviceId.trim().isEmpty) {
        throw ArgumentError.value(batch.deviceId, 'deviceId', 'Must not be empty.');
      }
      if (batch.operationId.trim().isEmpty) {
        throw ArgumentError.value(
          batch.operationId,
          'operationId',
          'Must not be empty.',
        );
      }
      if (!deviceIds.add(batch.deviceId)) {
        throw ArgumentError.value(
          batch.deviceId,
          'batches',
          'Each device may appear only once.',
        );
      }
      if (!operationIds.add(batch.operationId)) {
        throw ArgumentError.value(
          batch.operationId,
          'batches',
          'Each batch must have a unique operation ID.',
        );
      }
      if (batch.movements.isEmpty) {
        throw ArgumentError.value(
          batch.deviceId,
          'batches',
          'Each device batch must contain at least one movement.',
        );
      }
      for (final movement in batch.movements) {
        if (movement.deviceId != batch.deviceId) {
          throw ArgumentError.value(
            movement.deviceId,
            'movement.deviceId',
            'Must match its batch device ID.',
          );
        }
      }
    }

    final results = <AttendancePunchImportDeviceResult>[];
    for (final batch in batches) {
      final imported = await attendance.importDeviceBatch(
        actor: actor,
        company: company,
        device: batch.deviceId,
        operation: batch.operationId,
        format: batch.format,
        records: batch.movements
            .map((movement) => movement.toImportRecord())
            .toList(growable: false),
      );
      results.add(
        AttendancePunchImportDeviceResult(
          deviceId: batch.deviceId,
          operationId: batch.operationId,
          imported: imported['imported'] as int,
          duplicates: imported['duplicates'] as int,
          unmapped: imported['unmapped'] as int,
        ),
      );
    }
    return List.unmodifiable(results);
  }
}
