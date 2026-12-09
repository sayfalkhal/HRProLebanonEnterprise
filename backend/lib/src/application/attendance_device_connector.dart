import 'dart:convert';

import 'package:crypto/crypto.dart' as crypto;

import 'device_network.dart';

/// Manufacturer-neutral movement direction expected by attendance imports.
enum AttendanceMovementDirection {
  inbound('in'),
  outbound('out');

  const AttendanceMovementDirection(this.value);

  final String value;

  static AttendanceMovementDirection parse(Object value) {
    if (value is AttendanceMovementDirection) return value;
    if (value is! String) {
      throw const FormatException('Invalid attendance movement direction');
    }
    switch (value.trim().toLowerCase()) {
      case 'in':
      case 'inbound':
      case 'entry':
      case 'check-in':
      case 'checkin':
        return AttendanceMovementDirection.inbound;
      case 'out':
      case 'outbound':
      case 'exit':
      case 'check-out':
      case 'checkout':
        return AttendanceMovementDirection.outbound;
      default:
        throw const FormatException('Invalid attendance movement direction');
    }
  }
}

/// A normalized, immutable movement record that contains no biometric data.
final class AttendanceMovement {
  AttendanceMovement._({
    required this.deviceId,
    required this.externalUserCode,
    required this.occurredAt,
    required this.direction,
    required this.sourceKey,
    required this.idempotencyKey,
  });

  /// Creates a stable event identity from an opaque device event ID when
  /// available, otherwise from the employee code, UTC time, and direction.
  ///
  /// Device IDs and event IDs are used only as identity material; this class
  /// does not read or produce fingerprints, templates, or images.
  factory AttendanceMovement.normalize({
    required String deviceId,
    required String externalUserCode,
    required DateTime occurredAt,
    required Object direction,
    String? sourceEventId,
  }) {
    final normalizedDeviceId = deviceId.trim();
    final normalizedUserCode = externalUserCode.trim();
    final normalizedEventId = sourceEventId?.trim();
    if (normalizedDeviceId.isEmpty) {
      throw ArgumentError.value(deviceId, 'deviceId', 'Must not be empty');
    }
    if (normalizedUserCode.isEmpty) {
      throw ArgumentError.value(
        externalUserCode,
        'externalUserCode',
        'Must not be empty',
      );
    }
    if (normalizedUserCode.contains('\u0000') ||
        normalizedUserCode.runes.length > 160) {
      throw ArgumentError.value(
        externalUserCode,
        'externalUserCode',
        'Must contain no NUL and at most 160 Unicode runes',
      );
    }
    if (normalizedEventId != null &&
        (normalizedEventId.isEmpty ||
            normalizedEventId.contains('\u0000') ||
            normalizedEventId.runes.length > 200)) {
      throw ArgumentError.value(
        sourceEventId,
        'sourceEventId',
        'When supplied, must be non-empty, contain no NUL, and have at most 200 Unicode runes',
      );
    }

    final utcTime = occurredAt.toUtc();
    final parsedDirection = AttendanceMovementDirection.parse(direction);
    final eventIdentity = normalizedEventId == null
        ? <Object?>[
            'movement-v1',
            normalizedUserCode,
            utcTime.toIso8601String(),
            parsedDirection.value,
          ]
        : <Object?>[
            'event-v1',
            normalizedEventId,
            normalizedUserCode,
            utcTime.toIso8601String(),
            parsedDirection.value,
          ];
    final sourceKey = 'v1_${_stableDigest(<Object?>[
      'attendance-device-source',
      normalizedDeviceId,
      eventIdentity,
    ])}';
    final idempotencyKey = 'v1_${_stableDigest(<Object?>[
      'attendance-device-movement',
      normalizedDeviceId,
      sourceKey,
    ])}';

    return AttendanceMovement._(
      deviceId: normalizedDeviceId,
      externalUserCode: normalizedUserCode,
      occurredAt: utcTime,
      direction: parsedDirection.value,
      sourceKey: sourceKey,
      idempotencyKey: idempotencyKey,
    );
  }

  final String deviceId;
  final String externalUserCode;
  final DateTime occurredAt;
  final String direction;

  /// Stable per-device key suitable for Attendance.importDeviceBatch.
  final String sourceKey;

  /// Stable per-device deduplication key for in-memory and batch processing.
  final String idempotencyKey;

  /// Returns the exact field shape consumed by Attendance.importDeviceBatch.
  Map<String, Object> toImportRecord() => Map<String, Object>.unmodifiable({
    'external_user_code': externalUserCode,
    'occurred_at': occurredAt,
    'direction': direction,
    'source_key': sourceKey,
  });
}

String _stableDigest(Object? value) =>
    crypto.sha256.convert(utf8.encode(jsonEncode(value))).toString();

/// Metadata and normalization contract shared by manufacturer adapters.
/// Implementations consume already-decoded neutral records; they perform no
/// network, process, native SDK, or device protocol operations.
abstract interface class AttendanceDeviceAdapter {
  String get manufacturer;

  String get adapterVersion;

  AttendanceMovement normalize({
    required String deviceId,
    required String externalUserCode,
    required DateTime occurredAt,
    required Object direction,
    String? sourceEventId,
  });
}

/// A vendor family descriptor with common, protocol-neutral normalization.
final class AttendanceDeviceRecordAdapter
    implements AttendanceDeviceAdapter {
  factory AttendanceDeviceRecordAdapter({
    required String manufacturer,
    String adapterVersion = 'neutral-record-v1',
  }) {
    final normalizedManufacturer = _normalizeManufacturer(manufacturer);
    if (normalizedManufacturer.isEmpty) {
      throw ArgumentError.value(
        manufacturer,
        'manufacturer',
        'Must not be empty',
      );
    }
    return AttendanceDeviceRecordAdapter._(
      manufacturer: normalizedManufacturer,
      adapterVersion: adapterVersion,
    );
  }

  const AttendanceDeviceRecordAdapter._({
    required this.manufacturer,
    required this.adapterVersion,
  });

  @override
  final String manufacturer;

  @override
  final String adapterVersion;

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
}

/// Resolves supported manufacturer families without implying protocol support.
final class AttendanceDeviceRegistry {
  factory AttendanceDeviceRegistry(Iterable<AttendanceDeviceAdapter> adapters) {
    final normalizedAdapters = <String, AttendanceDeviceAdapter>{};
    for (final adapter in adapters) {
      final manufacturer = _normalizeManufacturer(adapter.manufacturer);
      if (manufacturer.isEmpty) {
        throw ArgumentError.value(
          adapter.manufacturer,
          'adapter.manufacturer',
          'Must not be empty',
        );
      }
      if (normalizedAdapters.containsKey(manufacturer)) {
        throw ArgumentError.value(
          adapter.manufacturer,
          'adapters',
          'Duplicate manufacturer after normalization: $manufacturer',
        );
      }
      normalizedAdapters[manufacturer] = _RegisteredAttendanceDeviceAdapter(
        manufacturer: manufacturer,
        delegate: adapter,
      );
    }
    return AttendanceDeviceRegistry._(Map.unmodifiable(normalizedAdapters));
  }

  AttendanceDeviceRegistry._(this._adapters);

  factory AttendanceDeviceRegistry.standard() => AttendanceDeviceRegistry([
    AttendanceDeviceRecordAdapter(manufacturer: 'zkteco'),
    AttendanceDeviceRecordAdapter(manufacturer: 'fingertec'),
    AttendanceDeviceRecordAdapter(manufacturer: 'suprema'),
    AttendanceDeviceRecordAdapter(manufacturer: 'generic'),
  ]);

  final Map<String, AttendanceDeviceAdapter> _adapters;

  List<String> get manufacturers => List.unmodifiable(_adapters.keys);

  AttendanceDeviceAdapter? adapterFor(String manufacturer) =>
      _adapters[_normalizeManufacturer(manufacturer)];
}

String _normalizeManufacturer(String value) => value.trim().toLowerCase();

final class _RegisteredAttendanceDeviceAdapter
    implements AttendanceDeviceAdapter {
  const _RegisteredAttendanceDeviceAdapter({
    required this.manufacturer,
    required this.delegate,
  });

  @override
  final String manufacturer;

  final AttendanceDeviceAdapter delegate;

  @override
  String get adapterVersion => delegate.adapterVersion;

  @override
  AttendanceMovement normalize({
    required String deviceId,
    required String externalUserCode,
    required DateTime occurredAt,
    required Object direction,
    String? sourceEventId,
  }) => delegate.normalize(
    deviceId: deviceId,
    externalUserCode: externalUserCode,
    occurredAt: occurredAt,
    direction: direction,
    sourceEventId: sourceEventId,
  );
}

/// Outcomes supplied by an injected test probe, never by device I/O here.
enum AttendanceDeviceProbeOutcome {
  transportReachable,
  transportUnreachable,
  unsupported,
}

/// Explicit status that cannot be mistaken for verified device protocol.
enum AttendanceDeviceConnectionStatus {
  notTested,
  transportReachableSimulated,
  transportUnreachableSimulated,
  unsupportedSimulated,
}

final class AttendanceDeviceProbeResult {
  const AttendanceDeviceProbeResult(this.outcome);

  final AttendanceDeviceProbeOutcome outcome;
}

typedef AttendanceDeviceConnectionProbe = Future<AttendanceDeviceProbeResult>
    Function(AttendanceDeviceEndpoint endpoint);

final class AttendanceDeviceConnectionReport {
  const AttendanceDeviceConnectionReport({required this.status});

  final AttendanceDeviceConnectionStatus status;

  /// Always false: a transport probe is not manufacturer protocol validation.
  bool get protocolVerified => false;

  String get statusCode => switch (status) {
    AttendanceDeviceConnectionStatus.notTested => 'not_tested_unverified',
    AttendanceDeviceConnectionStatus.transportReachableSimulated =>
      'transport_reachable_simulated',
    AttendanceDeviceConnectionStatus.transportUnreachableSimulated =>
      'transport_unreachable_simulated',
    AttendanceDeviceConnectionStatus.unsupportedSimulated =>
      'unsupported_simulated',
  };
}

/// Connector orchestration with an optional injected simulation-only probe.
/// No default probe or real device connection is performed.
final class AttendanceDeviceConnector {
  const AttendanceDeviceConnector({this.probe});

  final AttendanceDeviceConnectionProbe? probe;

  Future<AttendanceDeviceConnectionReport> testConnection({
    required AttendanceDeviceEndpoint endpoint,
  }) async {
    final injectedProbe = probe;
    if (injectedProbe == null) {
      return const AttendanceDeviceConnectionReport(
        status: AttendanceDeviceConnectionStatus.notTested,
      );
    }

    final result = await injectedProbe(endpoint);
    final status = switch (result.outcome) {
      AttendanceDeviceProbeOutcome.transportReachable =>
        AttendanceDeviceConnectionStatus.transportReachableSimulated,
      AttendanceDeviceProbeOutcome.transportUnreachable =>
        AttendanceDeviceConnectionStatus.transportUnreachableSimulated,
      AttendanceDeviceProbeOutcome.unsupported =>
        AttendanceDeviceConnectionStatus.unsupportedSimulated,
    };
    return AttendanceDeviceConnectionReport(status: status);
  }
}
