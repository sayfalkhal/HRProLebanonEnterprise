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
      ).readAndNormalize();

      expect(reader.calls, 3);
      expect(rows, hasLength(1));
      expect(rows.single['source_key'], 'device-row-001');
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
        ).readAndNormalize(),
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
        ).readAndNormalize(),
        throwsFormatException,
      );
      expect(reader.calls, 1);
    });

    test('rejects missing or empty source keys without retrying', () async {
      final missingKey = _row()..remove('source_key');
      final reader = _FakeReader([
        [missingKey],
        [_row()],
      ]);

      await expectLater(
        ZktecoConnector(
          reader: reader,
          maxAttempts: 3,
          retryDelay: Duration.zero,
        ).readAndNormalize(),
        throwsFormatException,
      );
      expect(reader.calls, 1);

      final emptyKeyReader = _FakeReader([
        [_row(sourceKey: '   ')],
        [_row()],
      ]);
      await expectLater(
        ZktecoConnector(
          reader: emptyKeyReader,
          maxAttempts: 3,
          retryDelay: Duration.zero,
        ).readAndNormalize(),
        throwsFormatException,
      );
      expect(emptyKeyReader.calls, 1);
    });

    test('normalizes the import fields and UTC timestamp', () async {
      final reader = _FakeReader([
        [
          _row(
            externalUserCode: '  EMP-007  ',
            occurredAt: '2026-07-08T11:15:00+03:00',
            direction: 'break_start',
            sourceKey: '  device-row-007  ',
          ),
        ],
      ]);

      final rows = await ZktecoConnector(reader: reader).readAndNormalize();

      expect(rows.single, {
        'external_user_code': 'EMP-007',
        'occurred_at': '2026-07-08T08:15:00.000Z',
        'direction': 'break_start',
        'source_key': 'device-row-007',
      });
    });

    test('preserves stable source keys and repeated rows for Attendance', () async {
      final repeated = _row(sourceKey: 'device-row-009');
      final reader = _FakeReader([
        [repeated, repeated],
        [repeated],
      ]);
      final connector = ZktecoConnector(reader: reader);

      final firstRead = await connector.readAndNormalize();
      final secondRead = await connector.readAndNormalize();

      expect(firstRead, hasLength(2));
      expect(firstRead.map((row) => row['source_key']), [
        'device-row-009',
        'device-row-009',
      ]);
      expect(secondRead.single['source_key'], firstRead.first['source_key']);
      expect(reader.calls, 2);
    });

    test('accepts the current batch limit and rejects a 501-row batch', () async {
      final accepted = _FakeReader([
        List<Map<String, Object?>>.generate(500, (index) => _row(
          externalUserCode: 'EMP-${index.toString().padLeft(3, '0')}',
          sourceKey: 'device-row-$index',
        )),
      ]);
      final rows = await ZktecoConnector(reader: accepted).readAndNormalize();
      expect(rows, hasLength(500));
      expect(rows.first.keys.toSet(), {
        'external_user_code',
        'occurred_at',
        'direction',
        'source_key',
      });

      final rejected = _FakeReader([
        List<Map<String, Object?>>.generate(501, (index) => _row(
          sourceKey: 'device-row-$index',
        )),
      ]);
      await expectLater(
        ZktecoConnector(reader: rejected).readAndNormalize(),
        throwsFormatException,
      );
      expect(rejected.calls, 1);
    });

    test('rejects directions outside the existing Attendance values', () async {
      final reader = _FakeReader([
        [_row(direction: 'clock_in')],
      ]);

      await expectLater(
        ZktecoConnector(reader: reader).readAndNormalize(),
        throwsFormatException,
      );
      expect(reader.calls, 1);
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

  test('connector rejects NUL and enforces rune limits on source fields', () {
    final source = File('lib/src/application/zkteco_connector.dart')
        .readAsStringSync();

    expect(source, contains(r"userCodeValue.contains('\u0000')"));
    expect(source, contains('userCode.runes.length > 160'));
    expect(source, contains(r"sourceKeyValue.contains('\u0000')"));
    expect(source, contains('sourceKey.runes.length > 200'));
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

class _FakeReader implements DeviceAttendanceReader {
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
  String occurredAt = '2026-07-08T08:15:00Z',
  String direction = 'in',
  String sourceKey = 'device-row-001',
}) => {
  'external_user_code': externalUserCode,
  'occurred_at': occurredAt,
  'direction': direction,
  'source_key': sourceKey,
};
