/// Pure recovery policy for attendance-device pulls.
///
/// This file deliberately owns no transport, persistence, timers, scheduler, or
/// import/deduplication behavior. Callers decide when a batch is durably
/// persisted, then use [advanceCheckpointAfterPersistedBatch] to advance its
/// opaque resume cursor. Retry decisions return a timestamp for a scheduler to
/// consume; they do not wait or enqueue work themselves.
///
/// `AttendanceMovement.normalize` remains the source of stable movement keys.
/// Retrying/replaying batches must continue to use those keys and the existing
/// attendance import contract for idempotency.

/// Failures are classified by the caller without passing exception text here.
enum AttendancePullFailureKind {
  transientTimeout,
  transientUnavailable,
  transientRateLimited,
  transientConnection,
  permanentAuthentication,
  permanentConfiguration,
  permanentProtocol,
  permanentValidation,
  unknown,
}

/// A tenant/branch/device boundary for a single pull and its checkpoint.
///
/// Identifiers are retained exactly as supplied so equality matches the
/// caller's canonical scope. They are intentionally omitted from [toString].
final class AttendancePullScope {
  AttendancePullScope({
    required String tenantId,
    required String? branchId,
    required String deviceId,
  }) : tenantId = _requireIdentifier(tenantId),
       branchId = _optionalIdentifier(branchId),
       deviceId = _requireIdentifier(deviceId);

  final String tenantId;
  /// Null denotes a company-wide device with no branch restriction.
  final String? branchId;
  final String deviceId;

  @override
  bool operator ==(Object other) =>
      other is AttendancePullScope &&
      tenantId == other.tenantId &&
      branchId == other.branchId &&
      deviceId == other.deviceId;

  @override
  int get hashCode => Object.hash(tenantId, branchId, deviceId);

  @override
  String toString() => 'AttendancePullScope(<redacted>)';
}

/// Opaque resume position associated with exactly one tenant/branch/device.
///
/// The cursor may contain connector-specific state. It is not normalized,
/// logged, exposed in this object's string representation, or interpreted by
/// this policy.
final class AttendancePullCheckpoint {
  const AttendancePullCheckpoint({
    required this.scope,
    required this.cursor,
  });

  final AttendancePullScope scope;
  final String cursor;

  @override
  String toString() => 'AttendancePullCheckpoint(<redacted>)';
}

/// Bounded, deterministic exponential retry policy.
///
/// [maxAttempts] is the number of retry attempts permitted after failures;
/// failure counts passed to [planRetry] are one-based. No random jitter is
/// added, so a caller can review and schedule the explicit [retryAt].
final class AttendancePullRecoveryPolicy {
  AttendancePullRecoveryPolicy({
    this.initialDelay = const Duration(seconds: 1),
    this.maxDelay = const Duration(minutes: 5),
    this.maxAttempts = 5,
  }) {
    if (initialDelay <= Duration.zero || maxDelay <= Duration.zero) {
      throw ArgumentError('Retry delays must be positive');
    }
    if (maxAttempts < 0) {
      throw ArgumentError('Maximum retry attempts must not be negative');
    }
  }

  final Duration initialDelay;
  final Duration maxDelay;
  final int maxAttempts;

  /// Returns a scheduler-ready timestamp for transient failures only.
  ///
  /// [failureCount] is the one-based number of the failure just observed.
  /// Exception objects and raw error strings are intentionally not accepted;
  /// [failure] maps to a stable, non-sensitive code in the result.
  AttendancePullRetryDecision planRetry({
    required AttendancePullScope scope,
    required AttendancePullFailureKind failure,
    required int failureCount,
    required DateTime now,
  }) {
    // The scope is required at this boundary so callers cannot plan a retry
    // detached from the tenant/branch/device whose state will be resumed.
    // Deliberately do not copy it into errors or scheduler metadata.
    if (failureCount < 1) {
      throw ArgumentError('Failure count must be at least one');
    }

    final errorCode = _safeErrorCode(failure);
    if (!_isTransient(failure) || failureCount > maxAttempts) {
      return AttendancePullRetryDecision._stop(
        scope: scope,
        failureCount: failureCount,
        safeErrorCode: errorCode,
      );
    }

    final delay = _delayForFailure(failureCount);
    return AttendancePullRetryDecision._retry(
      scope: scope,
      failureCount: failureCount,
      retryAt: now.toUtc().add(delay),
      safeErrorCode: errorCode,
    );
  }

  Duration _delayForFailure(int failureCount) {
    var delayMicros = initialDelay.inMicroseconds;
    final maxMicros = maxDelay.inMicroseconds;
    if (delayMicros >= maxMicros) return maxDelay;

    // Saturating doubling bounds both the runtime and the resulting Duration,
    // even when a caller supplies a very large failureCount.
    var remainingDoublings = failureCount - 1;
    while (remainingDoublings > 0 && delayMicros < maxMicros) {
      if (delayMicros > maxMicros ~/ 2) {
        delayMicros = maxMicros;
      } else {
        delayMicros *= 2;
      }
      remainingDoublings--;
    }
    return Duration(microseconds: delayMicros);
  }
}

/// A decision with no scheduler side effects.
final class AttendancePullRetryDecision {
  const AttendancePullRetryDecision._({
    required this.scope,
    required this.failureCount,
    required this.shouldRetry,
    required this.retryAt,
    required this.safeErrorCode,
  });

  const AttendancePullRetryDecision._retry({
    required AttendancePullScope scope,
    required int failureCount,
    required DateTime retryAt,
    required String safeErrorCode,
  }) : this._(
         scope: scope,
         failureCount: failureCount,
         shouldRetry: true,
         retryAt: retryAt,
         safeErrorCode: safeErrorCode,
       );

  const AttendancePullRetryDecision._stop({
    required AttendancePullScope scope,
    required int failureCount,
    required String safeErrorCode,
  })
    : this._(
        scope: scope,
        failureCount: failureCount,
        shouldRetry: false,
        retryAt: null,
        safeErrorCode: safeErrorCode,
      );

  /// Tenant/branch/device scope to which this decision applies.
  final AttendancePullScope scope;

  /// One-based failure count used by the policy for this decision.
  final int failureCount;

  final bool shouldRetry;
  final DateTime? retryAt;

  /// Fixed category code suitable for a redacted error log field.
  ///
  /// This is not an audit record and creates no persistence side effect; it
  /// never contains an exception message, credential, identifier, or cursor.
  final String safeErrorCode;
}

/// Minimal immutable payload a caller may pass to its existing audit path.
///
/// This value deliberately contains only a fixed category, retry outcome,
/// failure count, and optional retry timestamp. It excludes scope identifiers,
/// cursor, exception details, credentials, network/device identifiers, and
/// attendance movement data. Creating this value does not persist or emit an
/// audit record; persistence and wiring remain the caller's responsibility.
final class AttendancePullRecoveryAudit {
  AttendancePullRecoveryAudit._({
    required this.safeErrorCode,
    required this.retryScheduled,
    required this.failureCount,
    required this.retryAt,
  });

  factory AttendancePullRecoveryAudit.fromDecision({
    required AttendancePullRetryDecision decision,
  }) {
    return AttendancePullRecoveryAudit._(
      safeErrorCode: decision.safeErrorCode,
      retryScheduled: decision.shouldRetry,
      failureCount: decision.failureCount,
      retryAt: decision.retryAt,
    );
  }

  /// Fixed category code only; see [AttendancePullRetryDecision.safeErrorCode].
  final String safeErrorCode;
  final bool retryScheduled;
  final int failureCount;
  final DateTime? retryAt;
}

/// Advances a resume cursor only after its corresponding batch was persisted.
///
/// The caller must invoke this transition after the durable batch write has
/// succeeded. This pure policy boundary cannot itself verify external storage.
/// Cross-tenant, cross-branch, and cross-device checkpoint reuse is rejected.
AttendancePullCheckpoint advanceCheckpointAfterPersistedBatch({
  required AttendancePullCheckpoint current,
  required AttendancePullScope scope,
  required String nextCursor,
  required bool batchPersisted,
}) {
  if (current.scope != scope) {
    throw StateError('Attendance pull scope does not match checkpoint');
  }
  if (!batchPersisted) {
    throw StateError('Attendance batch must be persisted before checkpoint');
  }
  return AttendancePullCheckpoint(scope: scope, cursor: nextCursor);
}

String _requireIdentifier(String value) {
  if (value.trim().isEmpty) {
    throw ArgumentError('Attendance pull scope identifiers must not be empty');
  }
  return value;
}

String? _optionalIdentifier(String? value) {
  if (value != null && value.trim().isEmpty) {
    throw ArgumentError('Attendance pull branch identifier must not be empty');
  }
  return value;
}

bool _isTransient(AttendancePullFailureKind failure) => switch (failure) {
  AttendancePullFailureKind.transientTimeout ||
  AttendancePullFailureKind.transientUnavailable ||
  AttendancePullFailureKind.transientRateLimited ||
  AttendancePullFailureKind.transientConnection => true,
  AttendancePullFailureKind.permanentAuthentication ||
  AttendancePullFailureKind.permanentConfiguration ||
  AttendancePullFailureKind.permanentProtocol ||
  AttendancePullFailureKind.permanentValidation ||
  AttendancePullFailureKind.unknown => false,
};

String _safeErrorCode(AttendancePullFailureKind failure) => switch (failure) {
  AttendancePullFailureKind.transientTimeout => 'transient_timeout',
  AttendancePullFailureKind.transientUnavailable => 'transient_unavailable',
  AttendancePullFailureKind.transientRateLimited => 'transient_rate_limited',
  AttendancePullFailureKind.transientConnection => 'transient_connection',
  AttendancePullFailureKind.permanentAuthentication =>
    'permanent_authentication',
  AttendancePullFailureKind.permanentConfiguration =>
    'permanent_configuration',
  AttendancePullFailureKind.permanentProtocol => 'permanent_protocol',
  AttendancePullFailureKind.permanentValidation => 'permanent_validation',
  AttendancePullFailureKind.unknown => 'unknown_failure',
};
