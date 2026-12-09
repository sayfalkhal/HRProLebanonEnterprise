import 'dart:async';
import 'dart:io';

import 'package:hrpro_backend/src/application/zkteco_connector.dart';
import 'package:test/test.dart';

void main() {
  group('ZktecoConnector', () {
    test('retries transient reader failures within the configured bound', () async {
      final reader = _FakeReader([
        SocketException('temporary disconnect'),
        TimeoutException('temporary read timeout'),
        [_row()],
      ]);

      final rows = await ZktecoConnector(
        reader: reader,
        maxAttempts: 3,
        retryDelay: Duration.zero,
      ).readAndNormalize(deviceId: 'device-retry');

      expect(reader.calls, 3);
      expect(rows, hasLength(1));
      expect(rows.single.toImportRecord()['source_key'], isA<String>());
    });

    test('stops after the maximum number of transient failures', () async {
      final reader = _FakeReader([
        SocketException('first disconnect'),
        SocketException('second disconnect'),
        SocketException('third disconnect'),
      ]);

      await expectLater(
        ZktecoConnector(
          reader: reader,
          maxAttempts: 3,
          retryDelay: Duration.zero,
        ).readAndNormalize(deviceId: 'device-retry'),
        throwsA(isA<SocketException>()),
      );
      expect(reader.calls, 3);
    });

    test('does not retry invalid records returned by the reader', () async {
      final reader = _FakeReader([
        [
          _row(occurredAt: '2026-07-08T08:15:00'), // No explicit offset.
        ],
        [_row()],
      ]);

      await expectLater(
        ZktecoConnector(
          reader: reader,
          maxAttempts: 3,
          retryDelay: Duration.zero,
        ).readAndNormalize(deviceId: 'device-invalid-time'),
        throwsFormatException,
      );
      expect(reader.calls, 1);
    });

    test('rejects normalized overflow dates, times and offsets', () async {
      for (final timestamp in [
        '2026-02-30T08:15:00Z',
        '0000-01-01T08:15:00Z',
        '2026-07-08T24:00:00Z',
        '2026-07-08T08:60:00Z',
        '2026-07-08T08:15:60Z',
        '2026-07-08T08:15:00+03:60',
      ]) {
        final reader = _FakeReader([[_row(occurredAt: timestamp)]]);
        await expectLater(
          ZktecoConnector(reader: reader).readAndNormalize(deviceId: 'invalid-time'),
          throwsFormatException,
        );
        expect(reader.calls, 1);
      }
    });

    test('normalizes the import fields and UTC timestamp', () async {
      final reader = _FakeReader([
        [
          _row(
            externalUserCode: '  EMP-007  ',
            occurredAt: '2026-07-08T11:15:00+03:00',
            direction: 'outbound',
            sourceEventId: '  event-007  ',
          ),
        ],
      ]);

      final movements = await ZktecoConnector(reader: reader)
          .readAndNormalize(deviceId: 'device-007');
      final record = movements.single.toImportRecord();

      expect(record['external_user_code'], 'EMP-007');
      expect(record['occurred_at'], DateTime.utc(2026, 7, 8, 8, 15));
      expect(record['direction'], 'out');
      expect(record['source_key'], isA<String>());
      expect((record['source_key'] as String).isNotEmpty, isTrue);
    });

    test('keeps stable keys for a fixed source event and preserves duplicates', () async {
      final repeated = _row(sourceEventId: 'event-009');
      final reader = _FakeReader([
        [repeated, repeated],
        [repeated],
      ]);
      final connector = ZktecoConnector(reader: reader);

      final firstRead = await connector.readAndNormalize(
        deviceId: 'device-009',
      );
      final secondRead = await connector.readAndNormalize(
        deviceId: 'device-009',
      );
      final firstRecord = firstRead.first.toImportRecord();
      final duplicateRecord = firstRead.last.toImportRecord();
      final repeatedRecord = secondRead.single.toImportRecord();

      expect(firstRead, hasLength(2));
      expect(firstRecord['source_key'], duplicateRecord['source_key']);
      expect(repeatedRecord['source_key'], firstRecord['source_key']);
      expect(firstRead.first.idempotencyKey, firstRead.last.idempotencyKey);
      expect(secondRead.single.idempotencyKey, firstRead.first.idempotencyKey);
      expect(reader.calls, 2);

      final fallbackReader = _FakeReader([
        [_row()],
        [_row()],
      ]);
      final fallbackConnector = ZktecoConnector(reader: fallbackReader);
      final fallbackFirst = (await fallbackConnector.readAndNormalize(
        deviceId: 'device-fallback',
      )).single;
      final fallbackSecond = (await fallbackConnector.readAndNormalize(
        deviceId: 'device-fallback',
      )).single;

      expect(
        fallbackFirst.toImportRecord()['source_key'],
        fallbackSecond.toImportRecord()['source_key'],
      );
      expect(fallbackFirst.idempotencyKey, fallbackSecond.idempotencyKey);
    });

    test('accepts the current batch limit and rejects a 501-row batch', () async {
      final accepted = _FakeReader([
        List<Map<String, Object?>>.generate(
          500,
          (index) => _row(
            externalUserCode: 'EMP-${index.toString().padLeft(3, '0')}',
            sourceEventId: 'event-$index',
          ),
        ),
      ]);
      final rows = await ZktecoConnector(
        reader: accepted,
      ).readAndNormalize(deviceId: 'device-batch');
      expect(rows, hasLength(500));
      expect(rows.first.toImportRecord().keys.toSet(), {
        'external_user_code',
        'occurred_at',
        'direction',
        'source_key',
      });

      final rejected = _FakeReader([
        List<Map<String, Object?>>.generate(
          501,
          (index) => _row(sourceEventId: 'event-$index'),
        ),
      ]);
      await expectLater(
        ZktecoConnector(
          reader: rejected,
        ).readAndNormalize(deviceId: 'device-batch'),
        throwsFormatException,
      );
      expect(rejected.calls, 1);
    });

    test('rejects directions that are not supported aliases', () async {
      for (final direction in ['break_start', 'clock_in']) {
        final reader = _FakeReader([
          [_row(direction: direction)],
        ]);

        await expectLater(
          ZktecoConnector(
            reader: reader,
          ).readAndNormalize(deviceId: 'device-invalid-direction'),
          throwsFormatException,
        );
        expect(reader.calls, 1, reason: direction);
      }
    });
  });

  test('current endpoint accepts csv or excel and caps imports at 500 rows', () {
    final source = File('lib/src/infrastructure/attendance_request.dart')
        .readAsStringSync();

    expect(source, contains("!{'csv', 'excel'}.contains(format)"));
    expect(source, contains('rawRecords.length > 500'));
    expect(source, contains("'external_user_code': _text("));
    expect(source, contains("'occurred_at': _timestamp(raw['occurred_at'])"));
    expect(source, contains("'direction': _direction(raw['direction'])"));
    expect(source, contains("'source_key': _text(raw['source_key'], 200)"));
  });

  test('device text validation rejects NUL and excessive rune lengths', () {
    final source = File('lib/src/infrastructure/attendance_request.dart')
        .readAsStringSync();
    final validatorStart = source.indexOf('String _text(');
    final validator = source.substring(
      validatorStart,
      source.indexOf('Future<Map<String, dynamic>> _body(', validatorStart),
    );

    expect(validator, contains("value.contains('\\u0000')"));
    expect(validator, contains('value.trim().runes.length > maximum'));
    expect(source, contains("_text(raw['external_user_code'], 160"));
    expect(source, contains("_text(raw['source_key'], 200)"));
  });

  test('connector delegates movement normalization and stable keys to T033', () {
    final source = File('lib/src/application/zkteco_connector.dart')
        .readAsStringSync();

    expect(source, contains('class ZktecoConnector implements AttendanceDeviceAdapter'));
    expect(source, contains('AttendanceMovement.normalize('));
    expect(source, contains('sourceEventId: sourceEventId'));
    expect(source, contains('toList(growable: false)'));
  });

  test('Attendance retains duplicate and idempotency ownership', () {
    final source = File('lib/src/data/attendance.dart').readAsStringSync();
    final deviceImport = source.substring(
      source.indexOf('Future<Map<String, dynamic>> importDeviceBatch('),
      source.indexOf('Future<Map<String, dynamic>> importDeviceBatch(') + 9000,
    );

    expect(deviceImport, contains('duplicateInBatch'));
    expect(deviceImport, contains('ON CONFLICT(company_id,source,source_key)'));
  });

  test('Attendance resolves the latest mapping and retains unmapped punches', () {
    final source = File('lib/src/data/attendance.dart').readAsStringSync();
    final importStart = source.indexOf(
      'Future<Map<String, dynamic>> importDeviceBatch(',
    );
    final deviceImport = source.substring(importStart, importStart + 9000);

    expect(deviceImport, contains('FROM hr.attendance_device_employee_mapping'));
    expect(deviceImport, contains('AND external_user_fingerprint=@fingerprint'));
    expect(deviceImport, contains('ORDER BY created_at DESC,id DESC LIMIT 1'));
    expect(deviceImport, contains('SELECT employee_id::text'));
    expect(deviceImport, contains('final employee = mapping.isEmpty ? null'));
    expect(deviceImport, contains('if (employee == null) unmappedCount++'));
  });

  test('connector is a read-only adapter with no biometric mutation path', () {
    final source = File('lib/src/application/zkteco_connector.dart')
        .readAsStringSync();

    expect(source, contains('Future<List<Map<String, Object?>>> readRecords()'));
    expect(source, isNot(contains('biometric')));
    expect(source, isNot(contains('DELETE FROM')));
    expect(source, isNot(contains('UPDATE hr.')));
  });
}

class _FakeReader implements ZktecoAttendanceReader {
  _FakeReader(this._responses);

  final List<Object> _responses;
  int calls = 0;

  @override
  Future<List<Map<String, Object?>>> readRecords() async {
    final response = _responses[calls++];
    if (response is Exception) throw response;
    return (response as List<Map<String, Object?>>)
        .map((row) => Map<String, Object?>.of(row))
        .toList(growable: false);
  }
}

Map<String, Object?> _row({
  String externalUserCode = 'EMP-001',
  Object occurredAt = '2026-07-08T08:15:00Z',
  String direction = 'in',
  String? sourceEventId,
}) => {
  'external_user_code': externalUserCode,
  'occurred_at': occurredAt,
  'direction': direction,
  if (sourceEventId != null) 'source_event_id': sourceEventId,
};
