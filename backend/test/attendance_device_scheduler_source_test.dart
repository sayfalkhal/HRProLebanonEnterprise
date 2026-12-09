import 'package:test/test.dart';

import '../lib/src/application/attendance_device_monitor.dart';
import '../lib/src/application/attendance_device_scheduler.dart';

void main() {
  group('attendance device scheduler source contract (NOT RUN)', () {
    test('uses explicit first-run time and interval at exact window boundary', () {
      final schedule = AttendanceDeviceSchedule(
        enabled: true,
        firstScheduledAt: DateTime.utc(2026, 5, 1, 10),
        interval: const Duration(hours: 2),
      );
      const scheduler = AttendanceDeviceScheduler();

      final before = scheduler.plan(
        deviceId: 'device-1',
        now: DateTime.utc(2026, 5, 1, 9, 59, 59),
        schedule: schedule,
      );
      final boundary = scheduler.plan(
        deviceId: 'device-1',
        now: DateTime.utc(2026, 5, 1, 10),
        schedule: schedule,
      );

      expect(before.kind, AttendanceDeviceSyncPlanKind.waiting);
      expect(before.idempotencyKey, isNull);
      expect(boundary.kind, AttendanceDeviceSyncPlanKind.scheduled);
      expect(boundary.scheduledAt, DateTime.utc(2026, 5, 1, 10));
      expect(boundary.idempotencyKey, isNotNull);
    });

    test('disabled schedules never produce a run plan', () {
      final schedule = AttendanceDeviceSchedule(
        enabled: false,
        firstScheduledAt: DateTime.utc(2026, 5, 1),
        interval: const Duration(minutes: 15),
      );
      final plan = const AttendanceDeviceScheduler().plan(
        deviceId: 'device-1',
        now: DateTime.utc(2026, 5, 2),
        schedule: schedule,
      );

      expect(plan.kind, AttendanceDeviceSyncPlanKind.disabled);
      expect(plan.isDue, isFalse);
      expect(plan.idempotencyKey, isNull);
    });

    test('configuration factory consumes explicit enabled and interval values', () {
      final enabled = AttendanceDeviceSchedule.fromConfig(
        enabled: true,
        firstScheduledAt: DateTime.utc(2026, 5, 1, 10),
        intervalMinutes: 1,
      );
      final disabled = AttendanceDeviceSchedule.fromConfig(
        enabled: false,
        firstScheduledAt: DateTime.utc(2026, 5, 1, 10),
        intervalMinutes: 1440,
      );

      expect(enabled.enabled, isTrue);
      expect(enabled.interval, const Duration(minutes: 1));
      expect(disabled.enabled, isFalse);
      expect(disabled.interval, const Duration(minutes: 1440));
      expect(
        () => AttendanceDeviceSchedule.fromConfig(
          enabled: true,
          firstScheduledAt: DateTime.utc(2026, 5, 1, 10),
          intervalMinutes: 0,
        ),
        throwsArgumentError,
      );
      expect(
        () => AttendanceDeviceSchedule.fromConfig(
          enabled: true,
          firstScheduledAt: DateTime.utc(2026, 5, 1, 10),
          intervalMinutes: 1441,
        ),
        throwsArgumentError,
      );
    });

    test('retry budget and retry-time boundaries use caller-supplied delays', () {
      final configuredPolicy = AttendanceDeviceRetryPolicy.fromConfig([
        300,
        1200,
      ]);
      final policy = AttendanceDeviceRetryPolicy([
        const Duration(minutes: 5),
        const Duration(minutes: 20),
      ]);
      final failedAt = DateTime.utc(2026, 5, 1, 10);

      expect(policy.maxAttempts, 3);
      expect(configuredPolicy.maxAttempts, 3);
      expect(
        AttendanceDeviceRetryPolicy.fromConfig(const []).maxAttempts,
        1,
      );
      expect(
        AttendanceDeviceRetryPolicy.fromConfig([604800]).retryDelays.single,
        const Duration(days: 7),
      );
      expect(
        () => AttendanceDeviceRetryPolicy.fromConfig([604801]),
        throwsArgumentError,
      );
      expect(
        () => AttendanceDeviceRetryPolicy.fromConfig([1, 2, 3, 4, 5]),
        throwsArgumentError,
      );
      expect(
        policy.retryAt(failedAttempt: 1, failedAt: failedAt),
        DateTime.utc(2026, 5, 1, 10, 5),
      );
      expect(
        policy.retryAt(failedAttempt: 2, failedAt: failedAt),
        DateTime.utc(2026, 5, 1, 10, 20),
      );
      expect(policy.retryAt(failedAttempt: 3, failedAt: failedAt), isNull);
      expect(
        () => AttendanceDeviceRetryPolicy(
          List<Duration>.filled(5, const Duration(seconds: 1)),
        ),
        throwsArgumentError,
      );
      expect(
        () => AttendanceDeviceRetryPolicy([const Duration(days: 8)]),
        throwsArgumentError,
      );
      expect(
        () => policy.retryAt(failedAttempt: 0, failedAt: failedAt),
        throwsArgumentError,
      );

      final schedule = AttendanceDeviceSchedule(
        enabled: true,
        firstScheduledAt: failedAt,
        interval: const Duration(hours: 1),
      );
      final retryWaiting = const AttendanceDeviceScheduler().plan(
        deviceId: 'device-1',
        now: DateTime.utc(2026, 5, 1, 10, 4, 59),
        schedule: schedule,
        retryAt: policy.retryAt(failedAttempt: 1, failedAt: failedAt),
      );
      final retryDue = const AttendanceDeviceScheduler().plan(
        deviceId: 'device-1',
        now: DateTime.utc(2026, 5, 1, 10, 5),
        schedule: schedule,
        retryAt: policy.retryAt(failedAttempt: 1, failedAt: failedAt),
      );
      expect(retryWaiting.kind, AttendanceDeviceSyncPlanKind.waiting);
      expect(retryDue.kind, AttendanceDeviceSyncPlanKind.retry);

      final scheduled = const AttendanceDeviceScheduler().plan(
        deviceId: 'device-1',
        now: DateTime.utc(2026, 5, 1, 10),
        schedule: schedule,
      );
      final retryLater = const AttendanceDeviceScheduler().plan(
        deviceId: 'device-1',
        now: DateTime.utc(2026, 5, 1, 10, 6),
        schedule: schedule,
        retryAt: policy.retryAt(failedAttempt: 1, failedAt: failedAt),
      );
      expect(retryLater.kind, AttendanceDeviceSyncPlanKind.retry);
      expect(retryLater.idempotencyKey, scheduled.idempotencyKey);
    });

    test('same device and window share a stable UTC idempotency key', () {
      final utc = attendanceDeviceSyncIdempotencyKey(
        deviceId: 'device-1',
        scheduleWindow: DateTime.utc(2026, 5, 1, 10),
      );
      final offset = attendanceDeviceSyncIdempotencyKey(
        deviceId: 'device-1',
        scheduleWindow: DateTime.parse('2026-05-01T12:00:00+02:00'),
      );
      final nextWindow = attendanceDeviceSyncIdempotencyKey(
        deviceId: 'device-1',
        scheduleWindow: DateTime.utc(2026, 5, 1, 11),
      );

      expect(offset, utc);
      expect(nextWindow, isNot(utc));
    });

    test('run gate rejects duplicate in-flight claims and releases on completion', () {
      final schedule = AttendanceDeviceSchedule(
        enabled: true,
        firstScheduledAt: DateTime.utc(2026, 5, 1, 10),
        interval: const Duration(hours: 1),
      );
      const scheduler = AttendanceDeviceScheduler();
      final first = scheduler.plan(
        deviceId: 'device-1',
        now: DateTime.utc(2026, 5, 1, 10),
        schedule: schedule,
      );
      final duplicate = scheduler.plan(
        deviceId: 'device-1',
        now: DateTime.utc(2026, 5, 1, 10, 1),
        schedule: schedule,
      );
      final otherDevice = scheduler.plan(
        deviceId: 'device-2',
        now: DateTime.utc(2026, 5, 1, 10),
        schedule: schedule,
      );
      final gate = AttendanceDeviceSyncRunGate();

      expect(gate.tryClaim(first), isTrue);
      expect(gate.tryClaim(duplicate), isFalse);
      expect(gate.isInFlight(first), isTrue);
      expect(gate.tryClaim(otherDevice), isTrue);
      gate.release(first);
      expect(gate.isInFlight(first), isFalse);
      expect(gate.tryClaim(duplicate), isTrue);
    });

    test('schedule configuration rejects nonpositive intervals', () {
      expect(
        () => AttendanceDeviceSchedule(
          enabled: true,
          firstScheduledAt: DateTime.utc(2026, 5, 1),
          interval: Duration.zero,
        ),
        throwsArgumentError,
      );
    });

    test('reports an explicit unreachable-device failure', () {
      final summary = AttendanceDeviceMonitor().summarize(
        device: {
          'id': 'device-1',
          'name': 'Front desk',
          'connection_status': 'tcp_unreachable',
        },
      );

      expect(summary.connectionStatus, 'tcp_unreachable');
      expect(summary.alertCodes, contains('connection_failed'));
      expect(summary.needsAttention, isTrue);
    });

    test('reports failed sync logs and preserves a safe error code', () {
      final summary = AttendanceDeviceMonitor().summarize(
        device: {
          'id': 'device-1',
          'name': 'Front desk',
          'connection_status': 'tcp_reachable',
        },
        logs: [
          {
            'operation': 'manual_import',
            'outcome': 'failed',
            'error_code': 'connector_timeout',
            'created_at': '2026-05-01T10:00:00Z',
            'message': 'raw device payload must not be copied',
          },
        ],
      );

      expect(summary.latestSyncOperation, 'manual_import');
      expect(summary.latestSyncOutcome, 'failed');
      expect(summary.latestSyncErrorCode, 'connector_timeout');
      expect(summary.alertCodes, contains('sync_failed'));
      expect(
        summary.toJson().values,
        isNot(contains('raw device payload must not be copied')),
      );
    });

    test('reports persisted duplicate and unmapped record counts', () {
      final summary = AttendanceDeviceMonitor().summarize(
        device: {
          'id': 'device-1',
          'name': 'Front desk',
          'connection_status': 'not_tested',
        },
        logs: [
          {
            'operation': 'manual_import',
            'outcome': 'success',
            'created_at': '2026-05-01T10:00:00Z',
            'records_duplicates': 2,
            'records_unmapped': 3,
          },
        ],
      );

      expect(summary.latestSyncDuplicates, 2);
      expect(summary.latestSyncUnmapped, 3);
      expect(summary.alertCodes, contains('duplicate_records_reported'));
      expect(summary.alertCodes, contains('unmapped_records_reported'));
    });

    test('sanitizes unknown connection statuses and malformed error codes', () {
      final summary = AttendanceDeviceMonitor().summarize(
        device: {
          'id': 'device-1',
          'name': 'Front desk',
          'connection_status': 'vendor_private_state',
        },
        logs: [
          {
            'operation': 'manual_import',
            'outcome': 'failed',
            'error_code': 'tcp failure: secret detail',
            'created_at': '2026-05-01T10:00:00Z',
          },
        ],
      );

      expect(summary.connectionStatus, 'unknown');
      expect(summary.latestSyncErrorCode, isNull);
      expect(summary.alertCodes, contains('sync_failed'));
      expect(
        summary.toJson().values,
        isNot(contains('vendor_private_state')),
      );
      expect(
        summary.toJson().values,
        isNot(contains('tcp failure: secret detail')),
      );
    });

    test('ignores unsupported future sync log operations', () {
      final summary = AttendanceDeviceMonitor().summarize(
        device: {
          'id': 'device-1',
          'name': 'Front desk',
          'connection_status': 'not_tested',
        },
        logs: [
          {
            'operation': 'automatic_sync',
            'outcome': 'failed',
            'error_code': 'future_connector_failure',
            'created_at': '2026-05-01T10:00:00Z',
            'records_duplicates': 2,
            'records_unmapped': 3,
          },
          {
            'operation': 'manual_sync',
            'outcome': 'success',
            'error_code': 'future_connector_status',
            'created_at': '2026-05-01T10:01:00Z',
          },
        ],
      );

      expect(summary.latestSyncOperation, isNull);
      expect(summary.latestSyncOutcome, isNull);
      expect(summary.latestSyncErrorCode, isNull);
      expect(summary.latestSyncDuplicates, 0);
      expect(summary.latestSyncUnmapped, 0);
      expect(summary.alertCodes, isEmpty);
      expect(
        summary.toJson().values,
        isNot(contains('automatic_sync')),
      );
      expect(summary.toJson().values, isNot(contains('manual_sync')));
      expect(summary.toJson().values, isNot(contains('failed')));
      expect(
        summary.toJson().values,
        isNot(contains('future_connector_failure')),
      );
      expect(
        summary.toJson().values,
        isNot(contains('future_connector_status')),
      );
    });
  });
}
