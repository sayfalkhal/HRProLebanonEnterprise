import 'dart:io';

import 'package:hrpro_backend/src/application/attendance_pull_recovery.dart';
import 'package:test/test.dart';

String _section(String source, String start, String end) {
  final startAt = source.indexOf(start);
  expect(startAt, isNonNegative, reason: 'missing source start: $start');
  final endAt = source.indexOf(end, startAt + start.length);
  expect(endAt, greaterThan(startAt), reason: 'missing source boundary: $end');
  return source.substring(startAt, endAt);
}

void main() {
  final recovery = File('lib/src/application/attendance_pull_recovery.dart')
      .readAsStringSync();
  final planRetry = _section(
    recovery,
    'AttendancePullRetryDecision planRetry({',
    'AttendancePullCheckpoint advanceCheckpointAfterPersistedBatch({',
  );
  final decisionSource = _section(
    recovery,
    'final class AttendancePullRetryDecision {',
    '/// Minimal immutable payload',
  );
  final auditSource = _section(
    recovery,
    'final class AttendancePullRecoveryAudit {',
    '/// Advances a resume cursor',
  );

  group('attendance pull recovery source contract (OWNER-CONFIRMED / RUNTIME UNVERIFIED)', () {
    final scope = AttendancePullScope(
      tenantId: 'tenant-a',
      branchId: 'branch-a',
      deviceId: 'device-a',
    );
    final policy = AttendancePullRecoveryPolicy(
      initialDelay: const Duration(seconds: 2),
      maxDelay: const Duration(seconds: 5),
      maxAttempts: 5,
    );
    final now = DateTime.utc(2026, 1, 2, 3, 4, 5);

    test('valid scope and checkpoint retain exact scope and opaque cursor', () {
      final checkpoint = AttendancePullCheckpoint(
        scope: scope,
        cursor: 'cursor/opaque + value',
      );

      expect(checkpoint.scope, scope);
      expect(checkpoint.cursor, 'cursor/opaque + value');
      expect(scope, AttendancePullScope(
        tenantId: 'tenant-a',
        branchId: 'branch-a',
        deviceId: 'device-a',
      ));

      final companyWideScope = AttendancePullScope(
        tenantId: 'tenant-a',
        branchId: null,
        deviceId: 'device-a',
      );
      final branchScope = AttendancePullScope(
        tenantId: 'tenant-a',
        branchId: 'branch-a',
        deviceId: 'device-a',
      );
      expect(companyWideScope.branchId, isNull);
      expect(companyWideScope, isNot(branchScope));
      expect(
        () => advanceCheckpointAfterPersistedBatch(
          current: AttendancePullCheckpoint(
            scope: branchScope,
            cursor: 'branch-cursor',
          ),
          scope: companyWideScope,
          nextCursor: 'company-cursor',
          batchPersisted: true,
        ),
        throwsStateError,
      );
    });

    test('scope rejects missing or whitespace-only identifiers', () {
      for (final values in [
        (tenantId: '', branchId: 'branch-a', deviceId: 'device-a'),
        (tenantId: '  ', branchId: 'branch-a', deviceId: 'device-a'),
        (tenantId: 'tenant-a', branchId: '', deviceId: 'device-a'),
        (tenantId: 'tenant-a', branchId: 'branch-a', deviceId: '  '),
      ]) {
        expect(
          () => AttendancePullScope(
            tenantId: values.tenantId,
            branchId: values.branchId,
            deviceId: values.deviceId,
          ),
          throwsArgumentError,
        );
      }
    });

    test('policy rejects invalid delay bounds and retry limits', () {
      expect(
        () => AttendancePullRecoveryPolicy(
          initialDelay: Duration.zero,
          maxDelay: const Duration(seconds: 1),
        ),
        throwsArgumentError,
      );
      expect(
        () => AttendancePullRecoveryPolicy(maxAttempts: -1),
        throwsArgumentError,
      );
      final lowerCapPolicy = AttendancePullRecoveryPolicy(
        initialDelay: const Duration(seconds: 2),
        maxDelay: const Duration(seconds: 1),
        maxAttempts: 1,
      );
      expect(
        lowerCapPolicy
            .planRetry(
              scope: scope,
              failure: AttendancePullFailureKind.transientTimeout,
              failureCount: 1,
              now: now,
            )
            .retryAt,
        now.add(const Duration(seconds: 1)),
      );
    });

    test('transient failures return deterministic bounded retry times', () {
      final first = policy.planRetry(
        scope: scope,
        failure: AttendancePullFailureKind.transientTimeout,
        failureCount: 1,
        now: now,
      );
      final second = policy.planRetry(
        scope: scope,
        failure: AttendancePullFailureKind.transientConnection,
        failureCount: 2,
        now: now,
      );
      final capped = policy.planRetry(
        scope: scope,
        failure: AttendancePullFailureKind.transientUnavailable,
        failureCount: 5,
        now: now,
      );

      expect(first.shouldRetry, isTrue);
      expect(first.retryAt, now.add(const Duration(seconds: 2)));
      expect(first.safeErrorCode, 'transient_timeout');
      expect(first.scope, scope);
      expect(second.retryAt, now.add(const Duration(seconds: 4)));
      expect(capped.retryAt, now.add(const Duration(seconds: 5)));
      expect(capped.shouldRetry, isTrue);
    });

    test('transient retry limit and permanent failures do not schedule retries', () {
      for (final failure in [
        AttendancePullFailureKind.transientTimeout,
        AttendancePullFailureKind.transientUnavailable,
        AttendancePullFailureKind.transientRateLimited,
        AttendancePullFailureKind.transientConnection,
      ]) {
        final withinLimit = policy.planRetry(
          scope: scope,
          failure: failure,
          failureCount: 5,
          now: now,
        );
        expect(withinLimit.shouldRetry, isTrue, reason: '$failure');
        final exhausted = policy.planRetry(
          scope: scope,
          failure: failure,
          failureCount: 6,
          now: now,
        );
        expect(exhausted.shouldRetry, isFalse, reason: '$failure');
        expect(exhausted.retryAt, isNull, reason: '$failure');
      }

      for (final failure in [
        AttendancePullFailureKind.permanentAuthentication,
        AttendancePullFailureKind.permanentConfiguration,
        AttendancePullFailureKind.permanentProtocol,
        AttendancePullFailureKind.permanentValidation,
        AttendancePullFailureKind.unknown,
      ]) {
        final decision = policy.planRetry(
          scope: scope,
          failure: failure,
          failureCount: 1,
          now: now,
        );
        expect(decision.shouldRetry, isFalse, reason: '$failure');
        expect(decision.retryAt, isNull, reason: '$failure');
      }
    });

    test('retry planning rejects invalid failure counts', () {
      for (final count in [0, -1]) {
        expect(
          () => policy.planRetry(
            scope: scope,
            failure: AttendancePullFailureKind.transientTimeout,
            failureCount: count,
            now: now,
          ),
          throwsArgumentError,
        );
      }
    });

    test('retry decision exposes only stable safe error codes', () {
      const expectedCodes = <AttendancePullFailureKind, String>{
        AttendancePullFailureKind.transientTimeout: 'transient_timeout',
        AttendancePullFailureKind.transientUnavailable: 'transient_unavailable',
        AttendancePullFailureKind.transientRateLimited: 'transient_rate_limited',
        AttendancePullFailureKind.transientConnection: 'transient_connection',
        AttendancePullFailureKind.permanentAuthentication:
            'permanent_authentication',
        AttendancePullFailureKind.permanentConfiguration:
            'permanent_configuration',
        AttendancePullFailureKind.permanentProtocol: 'permanent_protocol',
        AttendancePullFailureKind.permanentValidation: 'permanent_validation',
        AttendancePullFailureKind.unknown: 'unknown_failure',
      };
      for (final entry in expectedCodes.entries) {
        final decision = policy.planRetry(
          scope: scope,
          failure: entry.key,
          failureCount: 1,
          now: now,
        );
        expect(decision.safeErrorCode, entry.value);
        expect(decision.safeErrorCode, isNot(contains(scope.tenantId)));
        expect(decision.safeErrorCode, isNot(contains(scope.branchId!)));
        expect(decision.safeErrorCode, isNot(contains(scope.deviceId)));
      }

      final checkpoint = AttendancePullCheckpoint(
        scope: scope,
        cursor: 'secret-cursor-value',
      );
      expect(checkpoint.toString(), isNot(contains('secret-cursor-value')));
      expect(scope.toString(), isNot(contains(scope.tenantId)));
      expect(scope.toString(), isNot(contains(scope.branchId!)));
      expect(scope.toString(), isNot(contains(scope.deviceId)));
    });

    test('audit metadata derives safe outcome from the decision', () {
      const cursor = 'secret-cursor-value';
      const rawError = 'secret transport detail';
      final retryDecision = policy.planRetry(
        scope: AttendancePullScope(
          tenantId: 'sensitive-tenant',
          branchId: 'sensitive-branch',
          deviceId: 'sensitive-device',
        ),
        failure: AttendancePullFailureKind.transientConnection,
        failureCount: 2,
        now: now,
      );
      final retryAudit = AttendancePullRecoveryAudit.fromDecision(
        decision: retryDecision,
      );
      expect(retryAudit.safeErrorCode, 'transient_connection');
      expect(retryAudit.retryScheduled, isTrue);
      expect(retryAudit.failureCount, 2);
      expect(retryAudit.retryAt, now.add(const Duration(seconds: 4)));

      final stopDecision = policy.planRetry(
        scope: scope,
        failure: AttendancePullFailureKind.permanentAuthentication,
        failureCount: 1,
        now: now,
      );
      final stopAudit = AttendancePullRecoveryAudit.fromDecision(
        decision: stopDecision,
      );
      expect(stopAudit.safeErrorCode, 'permanent_authentication');
      expect(stopAudit.retryScheduled, isFalse);
      expect(stopAudit.failureCount, 1);
      expect(stopAudit.retryAt, isNull);

      final visible = '${retryAudit.toString()} ${stopAudit.toString()}';
      for (final sensitive in [
        'sensitive-tenant',
        'sensitive-branch',
        'sensitive-device',
        cursor,
        rawError,
      ]) {
        expect(visible, isNot(contains(sensitive)), reason: sensitive);
      }
      for (final forbiddenField in [
        'final AttendancePullScope scope;',
        'final String cursor;',
        'final String rawError;',
        'final String tenantId;',
        'final String branchId;',
        'final String deviceId;',
      ]) {
        expect(auditSource, isNot(contains(forbiddenField)));
      }
    });

    test('checkpoint advances only after persistence in the same scope', () {
      final current = AttendancePullCheckpoint(scope: scope, cursor: 'c-1');
      final advanced = advanceCheckpointAfterPersistedBatch(
        current: current,
        scope: scope,
        nextCursor: 'c-2',
        batchPersisted: true,
      );
      expect(advanced.scope, scope);
      expect(advanced.cursor, 'c-2');
      expect(current.cursor, 'c-1');

      expect(
        () => advanceCheckpointAfterPersistedBatch(
          current: current,
          scope: scope,
          nextCursor: 'uncommitted',
          batchPersisted: false,
        ),
        throwsStateError,
      );
      expect(current.cursor, 'c-1');

      final mismatchedScopes = [
        AttendancePullScope(
          tenantId: 'tenant-b',
          branchId: 'branch-a',
          deviceId: 'device-a',
        ),
        AttendancePullScope(
          tenantId: 'tenant-a',
          branchId: 'branch-b',
          deviceId: 'device-a',
        ),
        AttendancePullScope(
          tenantId: 'tenant-a',
          branchId: 'branch-a',
          deviceId: 'device-b',
        ),
      ];
      for (final mismatchedScope in mismatchedScopes) {
        expect(
          () => advanceCheckpointAfterPersistedBatch(
            current: current,
            scope: mismatchedScope,
            nextCursor: 'other-scope',
            batchPersisted: true,
          ),
          throwsStateError,
        );
      }
    });

    test('recovery module plans only and imports no scheduler or device I/O', () {
      expect(recovery, contains('DateTime? retryAt'));
      for (final forbidden in [
        'Timer(',
        'Timer.periodic',
        'Future.delayed',
        'DateTime.now(',
        'Socket.connect',
        'RawSocket.connect',
        'Process.start',
        'DynamicLibrary.open',
        'AttendanceDeviceConnector',
        'attendance_device_connector.dart',
      ]) {
        expect(recovery, isNot(contains(forbidden)), reason: forbidden);
      }
      expect(planRetry, contains('failureCount'));
      expect(planRetry, contains('safeErrorCode'));
      expect(recovery, contains('batchPersisted'));
      expect(decisionSource, contains('AttendancePullRetryDecision._retry('));
      expect(decisionSource, contains('AttendancePullRetryDecision._stop('));
      expect(decisionSource, isNot(contains('AttendancePullRetryDecision({')));
      expect(auditSource, contains('AttendancePullRecoveryAudit.fromDecision({'));
      expect(auditSource, contains('required AttendancePullRetryDecision decision'));
      expect(auditSource, contains('final String safeErrorCode;'));
      expect(auditSource, contains('final bool retryScheduled;'));
      expect(auditSource, contains('final int failureCount;'));
      expect(auditSource, contains('final DateTime? retryAt;'));
      expect(recovery, contains('AttendanceMovement.normalize'));
      expect(recovery, contains('existing attendance import contract'));
      expect(recovery, contains('idempotency'));
    });
  });
}
