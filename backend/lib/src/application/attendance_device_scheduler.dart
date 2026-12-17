/// Pure scheduling primitives for an attendance-device sync adapter.
///
/// This module does not load devices, persist schedules, or contact hardware.
/// A caller must supply the schedule and any retry time from an approved
/// configuration/connector contract before asking for a plan.
final class AttendanceDeviceSchedule {
  /// Creates a schedule from explicit persisted configuration values.
  ///
  /// The attendance-device contract stores this setting as an integer number
  /// of minutes in the inclusive range 1..1440. Callers must provide both
  /// values; this factory does not supply a default interval or enablement.
  factory AttendanceDeviceSchedule.fromConfig({
    required bool enabled,
    required DateTime firstScheduledAt,
    required int intervalMinutes,
  }) {
    if (intervalMinutes < 1 || intervalMinutes > 1440) {
      throw ArgumentError.value(
        intervalMinutes,
        'intervalMinutes',
        'Must be between 1 and 1440 inclusive',
      );
    }
    return AttendanceDeviceSchedule(
      enabled: enabled,
      firstScheduledAt: firstScheduledAt,
      interval: Duration(minutes: intervalMinutes),
    );
  }

  AttendanceDeviceSchedule({
    required this.enabled,
    required DateTime firstScheduledAt,
    required this.interval,
  }) : firstScheduledAt = firstScheduledAt.toUtc() {
    if (interval <= Duration.zero) {
      throw ArgumentError.value(interval, 'interval', 'Must be positive');
    }
  }

  final bool enabled;
  final DateTime firstScheduledAt;
  final Duration interval;

  /// Returns the next schedule window using only an explicit schedule and
  /// last-success timestamp. Failed attempts are represented by [retryAt]
  /// when planning, not by changing the schedule anchor.
  DateTime nextScheduledAt({DateTime? lastSuccessfulRunAt}) {
    final lastSuccess = lastSuccessfulRunAt?.toUtc();
    return lastSuccess == null ? firstScheduledAt : lastSuccess.add(interval);
  }
}

/// Explicit retry delays supplied by configuration; no policy defaults here.
final class AttendanceDeviceRetryPolicy {
  /// Converts explicitly persisted whole-second delays without adding a retry
  /// when the supplied list is empty.
  factory AttendanceDeviceRetryPolicy.fromConfig(
    Iterable<int> retryDelaysSeconds,
  ) {
    final seconds = retryDelaysSeconds.toList(growable: false);
    if (seconds.length > 4 ||
        seconds.any((value) => value < 0 || value > 604800)) {
      throw ArgumentError.value(
        seconds,
        'retryDelaysSeconds',
        'Use at most four delays between zero and 604800 seconds',
      );
    }
    return AttendanceDeviceRetryPolicy(
      seconds.map((value) => Duration(seconds: value)),
    );
  }

  AttendanceDeviceRetryPolicy(Iterable<Duration> retryDelays)
    : retryDelays = List<Duration>.unmodifiable(retryDelays) {
    if (this.retryDelays.length > 4 ||
        this.retryDelays.any(
          (delay) => delay.isNegative || delay > const Duration(days: 7),
        )) {
      throw ArgumentError.value(
        this.retryDelays,
        'retryDelays',
        'Use at most four delays between zero and seven days',
      );
    }
  }

  final List<Duration> retryDelays;

  /// Initial attempt plus each caller-supplied retry delay.
  int get maxAttempts => retryDelays.length + 1;

  /// [failedAttempt] is one-based. Null means the caller-supplied retry budget
  /// is exhausted; this method never invents another retry.
  DateTime? retryAt({
    required int failedAttempt,
    required DateTime failedAt,
  }) {
    if (failedAttempt < 1) {
      throw ArgumentError.value(failedAttempt, 'failedAttempt');
    }
    if (failedAttempt > retryDelays.length) return null;
    return failedAt.toUtc().add(retryDelays[failedAttempt - 1]);
  }
}

enum AttendanceDeviceSyncPlanKind { disabled, waiting, scheduled, retry }

final class AttendanceDeviceSyncPlan {
  const AttendanceDeviceSyncPlan({
    required this.kind,
    required this.scheduledAt,
    required this.idempotencyKey,
  });

  final AttendanceDeviceSyncPlanKind kind;
  final DateTime? scheduledAt;
  final String? idempotencyKey;

  bool get isDue =>
      kind == AttendanceDeviceSyncPlanKind.scheduled ||
      kind == AttendanceDeviceSyncPlanKind.retry;
}

/// Computes a plan only; a T033/T034 connector must separately execute it.
final class AttendanceDeviceScheduler {
  const AttendanceDeviceScheduler();

  AttendanceDeviceSyncPlan plan({
    required String deviceId,
    required DateTime now,
    required AttendanceDeviceSchedule schedule,
    DateTime? lastSuccessfulRunAt,
    DateTime? retryAt,
  }) {
    if (deviceId.trim().isEmpty) {
      throw ArgumentError.value(deviceId, 'deviceId', 'Cannot be blank');
    }
    if (!schedule.enabled) {
      return const AttendanceDeviceSyncPlan(
        kind: AttendanceDeviceSyncPlanKind.disabled,
        scheduledAt: null,
        idempotencyKey: null,
      );
    }

    final isRetry = retryAt != null;
    final scheduledAt = (retryAt ??
            schedule.nextScheduledAt(lastSuccessfulRunAt: lastSuccessfulRunAt))
        .toUtc();
    final isDue = !now.toUtc().isBefore(scheduledAt);
    if (!isDue) {
      return AttendanceDeviceSyncPlan(
        kind: AttendanceDeviceSyncPlanKind.waiting,
        scheduledAt: scheduledAt,
        idempotencyKey: null,
      );
    }

    return AttendanceDeviceSyncPlan(
      kind: isRetry
          ? AttendanceDeviceSyncPlanKind.retry
          : AttendanceDeviceSyncPlanKind.scheduled,
      scheduledAt: scheduledAt,
      idempotencyKey: attendanceDeviceSyncIdempotencyKey(
        deviceId: deviceId,
        scheduleWindow: schedule.nextScheduledAt(
          lastSuccessfulRunAt: lastSuccessfulRunAt,
        ),
      ),
    );
  }
}

/// Stable token for one device and schedule window, independent of local
/// timezone formatting. The connector may use it as an idempotency key once
/// its API contract is available.
String attendanceDeviceSyncIdempotencyKey({
  required String deviceId,
  required DateTime scheduleWindow,
}) {
  if (deviceId.trim().isEmpty) {
    throw ArgumentError.value(deviceId, 'deviceId', 'Cannot be blank');
  }
  final window = scheduleWindow.toUtc().toIso8601String();
  return 'attendance-device-sync:$deviceId:$window';
}

/// Process-local guard against concurrent duplicate plans. It is intentionally
/// not a substitute for a persistent connector/ledger idempotency constraint.
final class AttendanceDeviceSyncRunGate {
  final Set<String> _inFlight = <String>{};

  bool tryClaim(AttendanceDeviceSyncPlan plan) {
    final key = plan.idempotencyKey;
    if (!plan.isDue || key == null) return false;
    return _inFlight.add(key);
  }

  void release(AttendanceDeviceSyncPlan plan) {
    final key = plan.idempotencyKey;
    if (key != null) _inFlight.remove(key);
  }

  bool isInFlight(AttendanceDeviceSyncPlan plan) {
    final key = plan.idempotencyKey;
    return key != null && _inFlight.contains(key);
  }
}
