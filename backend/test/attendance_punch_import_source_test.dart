import 'dart:io';

import 'package:test/test.dart';

void main() {
  final importer = File('lib/src/application/attendance_punch_import.dart')
      .readAsStringSync();
  // This file is supplied by T033 and remains an unmerged dependency while
  // this source contract is authored. Run after T033 is merged.
  final connector = File('lib/src/application/attendance_device_connector.dart')
      .readAsStringSync();
  final attendance = File('lib/src/data/attendance.dart').readAsStringSync();

  group('attendance multi-device import source contract', () {
    test('uses one normalized T033 batch per device and preserves record shape', () {
      expect(importer, contains('final class AttendancePunchImportBatch'));
      expect(importer, contains('Future<List<AttendancePunchImportDeviceResult>> importBatches'));
      expect(importer, contains('for (final batch in batches)'));
      expect(importer, contains('await attendance.importDeviceBatch('));
      expect(importer, contains('device: batch.deviceId'));
      expect(importer, contains('operation: batch.operationId'));
      expect(importer, contains('format: batch.format'));
      expect(importer, contains('movement.toImportRecord()'));
      expect(importer, contains('records: batch.movements'));
      expect(importer, contains('return List.unmodifiable(results)'));

      // T033 defines this exact four-key data-layer record; identity and
      // idempotency metadata stay on the normalized movement, not in records.
      expect(connector, contains("'external_user_code': externalUserCode"));
      expect(connector, contains("'occurred_at': occurredAt"));
      expect(connector, contains("'direction': direction"));
      expect(connector, contains("'source_key': sourceKey"));
      expect(connector, contains('final String sourceKey'));
      expect(connector, contains('final String idempotencyKey'));
      expect(connector, contains('AttendanceMovement.normalize('));
    });

    test('validates empty batches, unique identifiers, and movement ownership before calls', () {
      expect(importer, contains('if (batches.isEmpty)'));
      expect(importer, contains("final deviceIds = <String>{}"));
      expect(importer, contains("final operationIds = <String>{}"));
      expect(importer, contains('if (!deviceIds.add(batch.deviceId))'));
      expect(importer, contains('if (!operationIds.add(batch.operationId))'));
      expect(importer, contains('if (batch.movements.isEmpty)'));
      expect(importer, contains('if (movement.deviceId != batch.deviceId)'));
      expect(importer, contains('All batch metadata is validated before the first data-layer call'));
    });

    test('attendance owns identity mapping and retains unknown punches for later assignment', () {
      expect(attendance, contains('attendance_device_employee_mapping'));
      expect(attendance, contains('final employee = mapping.isEmpty ? null'));
      expect(attendance, contains('if (employee == null) unmappedCount++'));
      expect(attendance, contains('Future<Map<String, dynamic>> assignUnmapped('));
      expect(attendance, contains('WHERE company_id=CAST(@company AS uuid)'));
      expect(attendance, contains('AND id=CAST(@punch AS uuid) AND employee_id IS NULL'));
      expect(attendance, contains("'attendance.punch_assigned'"));
    });

    test('attendance enforces retry idempotency, locked periods, branch scope, and audit', () {
      expect(attendance, contains('ON CONFLICT(company_id,source,source_key)'));
      expect(attendance, contains('WHERE source_key IS NOT NULL DO NOTHING'));
      expect(attendance, contains('_requireOpenPeriodForBranches(tx, company, occurredAt, periodBranches)'));
      expect(attendance, contains('_resolveDeviceImportScope(tx, company, device, records)'));
      expect(attendance, contains("scopePermissions: const ['employee.manage', 'employee.read_sensitive']"));
      expect(attendance, contains('requireActiveBranches: true'));
      expect(attendance, contains("'attendance.device_import_completed'"));
      expect(attendance, contains('INSERT INTO hr.attendance_device_log('));
      expect(attendance, contains('hr.attendance_device_mapping_target('));
      expect(attendance, contains('await _requireWriteBranch(tx, company, employeeBranch)'));
    });
  });
}
