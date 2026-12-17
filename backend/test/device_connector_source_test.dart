import 'dart:io';

import 'package:hrpro_backend/src/application/attendance_device_connector.dart';
import 'package:hrpro_backend/src/application/device_network.dart';
import 'package:test/test.dart';

String _section(String source, String start, String end) {
  final startAt = source.indexOf(start);
  expect(startAt, isNonNegative, reason: 'missing source start: $start');
  final endAt = source.indexOf(end, startAt + start.length);
  expect(endAt, greaterThan(startAt), reason: 'missing source boundary: $end');
  return source.substring(startAt, endAt);
}

void main() {
  final connector = File('lib/src/application/attendance_device_connector.dart')
      .readAsStringSync();
  final network = File('lib/src/application/device_network.dart')
      .readAsStringSync();
  final request = File('lib/src/infrastructure/attendance_request.dart')
      .readAsStringSync();
  final attendance = File('lib/src/data/attendance.dart').readAsStringSync();

  final movement = _section(
    connector,
    'factory AttendanceMovement.normalize({',
    'final class AttendanceDeviceAdapter',
  );
  final importRecord = _section(
    connector,
    'Map<String, Object> toImportRecord()',
    'String _stableDigest',
  );
  final connectorTest = _section(
    connector,
    'Future<AttendanceDeviceConnectionReport> testConnection({',
    'final result = await injectedProbe(endpoint);',
  );
  final connectionReport = _section(
    connector,
    'final class AttendanceDeviceConnectionReport {',
    '/// Connector orchestration',
  );
  final deviceImportRoute = _section(
    request,
    "segments[0] == 'devices' &&\n          segments[2] == 'import' &&",
    "if (segments.length == 3 &&\n          segments[0] == 'devices' &&\n          segments[2] == 'mappings'",
  );
  final deviceImport = _section(
    attendance,
    'Future<Map<String, dynamic>> importDeviceBatch({',
    'Future<List<String>?> _resolveDeviceImportScope(',
  );

  group('attendance device connector source contract (NOT RUN)', () {
    test('standard registry lists neutral manufacturer records and fallback', () {
      expect(connector, contains('AttendanceDeviceRegistry.standard()'));
      expect(connector, contains("manufacturer: 'zkteco'"));
      expect(connector, contains("manufacturer: 'fingertec'"));
      expect(connector, contains("manufacturer: 'suprema'"));
      expect(connector, contains("manufacturer: 'generic'"));
      expect(connector, contains('adapterFor(String manufacturer)'));
      expect(connector, contains('AttendanceDeviceRecordAdapter'));
      expect(connector, contains("String _normalizeManufacturer(String value) => value.trim().toLowerCase()"));
      expect(connector, contains('if (normalizedManufacturer.isEmpty)'));
      expect(connector, contains('if (normalizedAdapters.containsKey(manufacturer))'));
      expect(connector, contains('Duplicate manufacturer after normalization'));
      expect(connector, contains("manufacturer: _normalizeManufacturer(manufacturer)"));
      expect(
        connector,
        contains('Implementations consume already-decoded neutral records'),
      );
    });

    test('default connection report is not tested and never verifies protocol', () {
      expect(connector, contains('AttendanceDeviceConnectionStatus.notTested'));
      expect(connector, contains("'not_tested_unverified'"));
      expect(connectorTest, contains('if (injectedProbe == null)'));
      expect(connectorTest, contains('AttendanceDeviceConnectionStatus.notTested'));
      expect(connectionReport, contains('bool get protocolVerified => false;'));
      expect(connectionReport, isNot(contains('this.protocolVerified')));
      expect(connector, isNot(contains('protocolVerified: true')));
      expect(
        connector,
        contains('No default probe or real device connection is performed.'),
      );
      expect(network, contains('This value only validates configuration.'));
    });

    test('movement timestamps and source identity are UTC and scoped by device', () {
      expect(movement, contains('final utcTime = occurredAt.toUtc();'));
      expect(movement, contains("'attendance-device-source'"));
      expect(movement, contains('normalizedDeviceId'));
      expect(movement, contains('normalizedEventId'));
      expect(movement, contains("'attendance-device-movement'"));
      expect(movement, contains('sourceKey,'));
      expect(movement, contains("utcTime.toIso8601String()"));
      expect(movement, contains('final idempotencyKey ='));
      expect(movement, contains("normalizedUserCode.contains('\\u0000')"));
      expect(movement, contains('normalizedUserCode.runes.length > 160'));
      expect(movement, contains('normalizedEventId.isEmpty'));
      expect(movement, contains("normalizedEventId.contains('\\u0000')"));
      expect(movement, contains('normalizedEventId.runes.length > 200'));
      expect(movement, contains('sourceEventId'));
      expect(
        movement,
        contains('Must contain no NUL and at most 160 Unicode runes'),
      );
    });

    test('normalized movement matches the existing batch import minimum fields', () {
      for (final field in [
        "'external_user_code'",
        "'occurred_at'",
        "'direction'",
        "'source_key'",
      ]) {
        expect(importRecord, contains(field));
        expect(deviceImport, contains(field.substring(1, field.length - 1)));
      }
      expect(importRecord, contains('occurredAt'));
      expect(importRecord, contains('direction'));
      expect(importRecord, contains('sourceKey'));
      expect(deviceImport, contains("(row['occurred_at'] as DateTime).toUtc()"));
      expect(
        deviceImport,
        contains(r"cipher.fingerprint('$device:${row['source_key']}')"),
      );
    });

    test('device import input is bounded before normalization and persistence', () {
      expect(deviceImportRoute, contains('rawRecords.isEmpty'));
      expect(deviceImportRoute, contains('rawRecords.length > 500'));
      expect(deviceImportRoute, contains("_text(raw['external_user_code'],"));
      expect(deviceImportRoute, contains('160'));
      expect(deviceImportRoute, contains("_text(raw['source_key'], 200)"));
      expect(deviceImportRoute, contains("'occurred_at': _timestamp(raw['occurred_at'])"));
      expect(deviceImportRoute, contains("'direction': _direction(raw['direction'])"));
      expect(deviceImport, contains('for (final record in records)'));
      expect(deviceImport, contains("ON CONFLICT(company_id,source,source_key)"));
    });

    test('connector contains no device I/O, SDK invocation, or biometric fields', () {
      final implementation = '$connector\n$network';
      expect(implementation, isNot(contains('Socket.connect')));
      expect(implementation, isNot(contains('RawSocket.connect')));
      expect(implementation, isNot(contains('Process.start')));
      expect(implementation, isNot(contains('DynamicLibrary.open')));
      for (final field in [
        "'biometric_template'",
        "'fingerprint_template'",
        "'face_image'",
        'biometricTemplate',
        'fingerprintTemplate',
      ]) {
        expect(implementation, isNot(contains(field)));
      }
    });

    test('registry normalizes manufacturer lookup and rejects ambiguous keys', () {
      final registry = AttendanceDeviceRegistry.standard();
      expect(registry.adapterFor(' ZKTECO ')?.manufacturer, 'zkteco');
      expect(registry.adapterFor('FingerTec')?.manufacturer, 'fingertec');
      expect(
        () => AttendanceDeviceRegistry([
          AttendanceDeviceRecordAdapter(manufacturer: 'zkteco'),
          AttendanceDeviceRecordAdapter(manufacturer: ' ZKTECO '),
        ]),
        throwsArgumentError,
      );
      expect(
        () => AttendanceDeviceRecordAdapter(manufacturer: '   '),
        throwsArgumentError,
      );
    });

    test('default and injected probe reports never verify a protocol', () async {
      final endpoint = AttendanceDeviceEndpoint.tryParse(
        host: '192.168.1.20',
        port: 4370,
        timeoutMilliseconds: 1000,
      )!;
      final defaultReport = await const AttendanceDeviceConnector()
          .testConnection(endpoint: endpoint);
      expect(defaultReport.status, AttendanceDeviceConnectionStatus.notTested);
      expect(defaultReport.statusCode, 'not_tested_unverified');
      expect(defaultReport.protocolVerified, isFalse);

      final simulatedReport = await AttendanceDeviceConnector(
        probe: (_) async => const AttendanceDeviceProbeResult(
          AttendanceDeviceProbeOutcome.transportReachable,
        ),
      ).testConnection(endpoint: endpoint);
      expect(
        simulatedReport.status,
        AttendanceDeviceConnectionStatus.transportReachableSimulated,
      );
      expect(simulatedReport.protocolVerified, isFalse);
    });

    test('movement normalization returns UTC records with device-scoped keys', () {
      final localTimestamp = DateTime(2025, 5, 1, 9, 30);
      final first = AttendanceMovement.normalize(
        deviceId: 'device-a',
        externalUserCode: ' worker-7 ',
        occurredAt: localTimestamp,
        direction: 'ENTRY',
        sourceEventId: 'event-42',
      );
      final sameEvent = AttendanceMovement.normalize(
        deviceId: 'device-a',
        externalUserCode: 'worker-7',
        occurredAt: localTimestamp,
        direction: 'in',
        sourceEventId: 'event-42',
      );
      final otherDevice = AttendanceMovement.normalize(
        deviceId: 'device-b',
        externalUserCode: 'worker-7',
        occurredAt: localTimestamp,
        direction: 'in',
        sourceEventId: 'event-42',
      );
      final changedTimestamp = AttendanceMovement.normalize(
        deviceId: 'device-a',
        externalUserCode: 'worker-7',
        occurredAt: localTimestamp.add(const Duration(minutes: 1)),
        direction: 'in',
        sourceEventId: 'event-42',
      );
      final changedDirection = AttendanceMovement.normalize(
        deviceId: 'device-a',
        externalUserCode: 'worker-7',
        occurredAt: localTimestamp,
        direction: 'out',
        sourceEventId: 'event-42',
      );

      expect(first.occurredAt.isUtc, isTrue);
      expect(first.direction, 'in');
      expect(first.externalUserCode, 'worker-7');
      expect(first.sourceKey, sameEvent.sourceKey);
      expect(first.idempotencyKey, sameEvent.idempotencyKey);
      expect(first.sourceKey, isNot(otherDevice.sourceKey));
      expect(first.idempotencyKey, isNot(otherDevice.idempotencyKey));
      expect(first.sourceKey, isNot(changedTimestamp.sourceKey));
      expect(first.sourceKey, isNot(changedDirection.sourceKey));
      expect(first.toImportRecord().keys.toSet(), {
        'external_user_code',
        'occurred_at',
        'direction',
        'source_key',
      });
      expect(first.toImportRecord()['occurred_at'], first.occurredAt);
    });

    test('external code and source event ID limits count Unicode runes', () {
      String repeatedAstral(int count) => List.filled(count, '😀').join();
      final acceptedCode = AttendanceMovement.normalize(
        deviceId: 'device-a',
        externalUserCode: repeatedAstral(160),
        occurredAt: DateTime.utc(2025),
        direction: 'in',
      );
      expect(acceptedCode.externalUserCode.runes.length, 160);
      expect(
        () => AttendanceMovement.normalize(
          deviceId: 'device-a',
          externalUserCode: repeatedAstral(161),
          occurredAt: DateTime.utc(2025),
          direction: 'in',
        ),
        throwsArgumentError,
      );
      expect(
        () => AttendanceMovement.normalize(
          deviceId: 'device-a',
          externalUserCode: 'worker\u00007',
          occurredAt: DateTime.utc(2025),
          direction: 'in',
        ),
        throwsArgumentError,
      );

      final acceptedEvent = AttendanceMovement.normalize(
        deviceId: 'device-a',
        externalUserCode: 'worker-7',
        occurredAt: DateTime.utc(2025),
        direction: 'in',
        sourceEventId: repeatedAstral(200),
      );
      expect(acceptedEvent.sourceKey, isNotEmpty);
      for (final invalidEventId in [
        repeatedAstral(201),
        'event\u000042',
        '   ',
      ]) {
        expect(
          () => AttendanceMovement.normalize(
            deviceId: 'device-a',
            externalUserCode: 'worker-7',
            occurredAt: DateTime.utc(2025),
            direction: 'in',
            sourceEventId: invalidEventId,
          ),
          throwsArgumentError,
        );
      }
    });
  });
}
