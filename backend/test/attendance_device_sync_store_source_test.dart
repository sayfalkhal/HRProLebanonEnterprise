import 'dart:io';

import 'package:test/test.dart';

void main() {
  final store = File(
    'lib/src/data/attendance_device_sync_store.dart',
  ).readAsStringSync();
  final migration = File(
    '../db/migrations/158_attendance_device_sync_runs.sql',
  ).readAsStringSync();

  group('attendance device sync store source contract (NOT RUN)', () {
    test('persists explicit settings while keeping execution disabled', () {
      expect(store, contains('required bool automaticSync'));
      expect(store, contains('required int intervalMinutes'));
      expect(store, contains('retry_delays_seconds'));
      expect(store, contains('retryDelaysSeconds = const []'));
      expect(store, contains('values.length > 4'));
      expect(store, contains('seconds < 0 || seconds > 604800'));
      expect(store, contains('intervalMinutes < 1'));
      expect(store, contains('intervalMinutes > 1440'));
      expect(store, contains('static const bool _automaticExecutionEnabled = false'));
      expect(store, contains("'execution_enabled': executionEnabled"));
      expect(store, contains("gateReason: 'execution_not_configured'"));
      expect(store, isNot(contains("import 'dart:io'")));
      expect(store, isNot(contains('Socket.connect')));
    });

    test('uses device authorization and idempotent setting updates', () {
      expect(store, contains('IdempotentOperations(pool)'));
      expect(store, contains("scopePermissions: const ['employee.manage', 'employee.read_sensitive']"));
      expect(store, contains('hr.attendance_device_write_access'));
      expect(store, contains('hr.attendance_device_has_access'));
      expect(store, contains('attendance.device.sync_settings'));
      expect(store, contains('automatic_sync=@enabled,sync_interval_minutes=@interval'));
    });

    test('persists unique schedule windows, leases, retries and append-only results', () {
      expect(
        migration,
        contains('UNIQUE(company_id,device_id,schedule_window)'),
      );
      expect(migration, contains('attempt_count integer NOT NULL DEFAULT 0'));
      expect(migration, contains('retry_delays_seconds integer[] NOT NULL DEFAULT ARRAY[]::integer[]'));
      expect(
        migration,
        contains('ADD COLUMN retry_delays_seconds integer[] NOT NULL DEFAULT ARRAY[]::integer[]'),
      );
      expect(migration, contains('cardinality(retry_delays_seconds) <= 4'));
      expect(migration, contains('604800 >= ALL(retry_delays_seconds)'));
      expect(migration, contains('next_attempt_at timestamptz'));
      expect(migration, contains('lease_token uuid'));
      expect(migration, contains('lease_expires_at timestamptz'));
      expect(
        migration,
        contains('UNIQUE(company_id,run_id,attempt_number)'),
      );
      expect(migration, contains('attendance_device_sync_run_result_append_only'));
      expect(migration, contains('attendance_device_sync_run_result_lease_guard'));
      expect(migration, contains('BEFORE UPDATE OR DELETE'));
      expect(migration, contains('hr.attendance_device_write_access'));
      expect(migration, isNot(contains('DELETE ON hr.attendance_device_sync_run')));
      expect(store, contains('ON CONFLICT(company_id,device_id,schedule_window) DO NOTHING'));
      expect(store, contains('lease_token=gen_random_uuid()'));
      expect(
        store,
        contains('run.attempt_count < 1 + cardinality(run.retry_delays_seconds)'),
      );
      expect(
        store,
        contains("CASE WHEN @outcome='failed' AND @attempt<=cardinality(run.retry_delays_seconds)"),
      );
      expect(store, contains('run.lease_expires_at>now()'));
      expect(store, contains('FOR UPDATE'));
    });

    test('sanitizes persisted result errors and validates lease-bound attempts', () {
      expect(store, contains('_safeErrorCodes'));
      expect(store, contains("'connector_error'"));
      expect(store, contains("return _safeErrorCodes.contains(candidate) ? candidate : 'connector_error'"));
      expect(store, contains("current.single[0] != 'leased'"));
      expect(store, contains('current.single[2] != leaseToken'));
      expect(
        migration,
        contains("error_code ~ '^[a-z][a-z0-9_]{0,63}$'"),
      );
    });
  });
}
