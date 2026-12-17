import 'dart:convert';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';

/// Persisted device scheduler settings. Execution stays explicitly gated off
/// until an approved adapter contract is available.
final class AttendanceDeviceSyncSettings {
  AttendanceDeviceSyncSettings({
    required this.deviceId,
    required this.automaticSync,
    required this.intervalMinutes,
    required Iterable<int> retryDelaysSeconds,
    this.executionEnabled = false,
  }) : retryDelaysSeconds = List<int>.unmodifiable(retryDelaysSeconds);

  final String deviceId;
  final bool automaticSync;
  final int intervalMinutes;
  final List<int> retryDelaysSeconds;
  final bool executionEnabled;

  Map<String, Object?> toJson() => {
    'device_id': deviceId,
    'automatic_sync': automaticSync,
    'interval_minutes': intervalMinutes,
    'retry_delays_seconds': retryDelaysSeconds,
    'execution_enabled': executionEnabled,
  };
}

final class AttendanceDeviceSyncRun {
  const AttendanceDeviceSyncRun({
    required this.id,
    required this.deviceId,
    required this.scheduleWindow,
    required this.scheduledAt,
    required this.status,
    required this.attemptCount,
    required this.nextAttemptAt,
    required this.leaseExpiresAt,
  });

  final String id;
  final String deviceId;
  final DateTime scheduleWindow;
  final DateTime scheduledAt;
  final String status;
  final int attemptCount;
  final DateTime? nextAttemptAt;
  final DateTime? leaseExpiresAt;

  Map<String, Object?> toJson() => {
    'id': id,
    'device_id': deviceId,
    'schedule_window': scheduleWindow.toUtc().toIso8601String(),
    'scheduled_at': scheduledAt.toUtc().toIso8601String(),
    'status': status,
    'attempt_count': attemptCount,
    'next_attempt_at': nextAttemptAt?.toUtc().toIso8601String(),
    'lease_expires_at': leaseExpiresAt?.toUtc().toIso8601String(),
  };
}

final class AttendanceDeviceSyncClaim {
  const AttendanceDeviceSyncClaim({
    required this.claimed,
    required this.gateReason,
    required this.runId,
    required this.leaseToken,
    required this.leaseExpiresAt,
  });

  const AttendanceDeviceSyncClaim.disabled({
    required String gateReason,
    required String runId,
  }) : this(
         claimed: false,
         gateReason: gateReason,
         runId: runId,
         leaseToken: null,
         leaseExpiresAt: null,
       );

  final bool claimed;
  final String gateReason;
  final String runId;
  final String? leaseToken;
  final DateTime? leaseExpiresAt;

  Map<String, Object?> toJson() => {
    'claimed': claimed,
    'gate_reason': gateReason,
    'run_id': runId,
    'lease_token': leaseToken,
    'lease_expires_at': leaseExpiresAt?.toUtc().toIso8601String(),
  };
}

final class AttendanceDeviceSyncRunResult {
  const AttendanceDeviceSyncRunResult({
    required this.id,
    required this.runId,
    required this.attemptNumber,
    required this.outcome,
    required this.errorCode,
    required this.recordsSeen,
    required this.recordsImported,
    required this.recordsDuplicates,
    required this.recordsUnmapped,
    required this.nextAttemptAt,
    required this.createdAt,
  });

  final String id;
  final String runId;
  final int attemptNumber;
  final String outcome;
  final String errorCode;
  final int recordsSeen;
  final int recordsImported;
  final int recordsDuplicates;
  final int recordsUnmapped;
  final DateTime? nextAttemptAt;
  final DateTime createdAt;

  Map<String, Object?> toJson() => {
    'id': id,
    'run_id': runId,
    'attempt_number': attemptNumber,
    'outcome': outcome,
    'error_code': errorCode,
    'records_seen': recordsSeen,
    'records_imported': recordsImported,
    'records_duplicates': recordsDuplicates,
    'records_unmapped': recordsUnmapped,
    'next_attempt_at': nextAttemptAt?.toUtc().toIso8601String(),
    'created_at': createdAt.toUtc().toIso8601String(),
  };
}

/// Durable scheduler state and append-only result storage for attendance
/// devices. This class never opens sockets or invokes a device adapter.
final class AttendanceDeviceSyncStore {
  AttendanceDeviceSyncStore(this.pool) : _operations = IdempotentOperations(pool);

  final Pool<void> pool;
  final IdempotentOperations _operations;

  // Keep execution closed until a reviewed connector can satisfy the approved
  // adapter contract. Setting automatic_sync does not open this gate.
  static const bool _automaticExecutionEnabled = false;

  static const Set<String> _safeErrorCodes = {
    'connector_error',
    'connector_unavailable',
    'connection_failed',
    'import_failed',
    'invalid_response',
    'protocol_error',
    'rate_limited',
    'timeout',
    'unsupported',
  };

  Future<AttendanceDeviceSyncSettings> readSettings({
    required String actor,
    required String company,
    required String device,
  }) => pool.runTx((tx) async {
    await _setActor(tx, actor);
    await _requireDeviceAccess(tx, company, device, write: false);
    final rows = await tx.execute(
      Sql.named('''
        SELECT id::text,automatic_sync,sync_interval_minutes,
          array_to_json(retry_delays_seconds)::text
        FROM hr.attendance_device
        WHERE company_id=CAST(@company AS uuid)
          AND id=CAST(@device AS uuid) AND archived_at IS NULL
      '''),
      parameters: {'company': company, 'device': device},
    );
    if (rows.isEmpty) throw const OperationConflict();
    return AttendanceDeviceSyncSettings(
      deviceId: rows.single[0] as String,
      automaticSync: rows.single[1] as bool,
      intervalMinutes: rows.single[2] as int,
      retryDelaysSeconds: _intList(rows.single[3]),
    );
  });

  Future<AttendanceDeviceSyncSettings> updateSettings({
    required String actor,
    required String company,
    required String device,
    required String operationId,
    required bool automaticSync,
    required int intervalMinutes,
    List<int> retryDelaysSeconds = const [],
  }) async {
    if (intervalMinutes < 1 || intervalMinutes > 1440) {
      throw ArgumentError.value(
        intervalMinutes,
        'intervalMinutes',
        'Must be between 1 and 1440 inclusive',
      );
    }
    _validateRetryDelays(retryDelaysSeconds);
    final response = await _operations.apply(
      actor: actor,
      company: company,
      operation: operationId,
      permission: 'employee.manage',
      resolveScopeBranches: (tx) => _resolveDeviceScope(tx, company, device),
      scopePermissions: const ['employee.manage', 'employee.read_sensitive'],
      requireActiveBranches: true,
      canonicalInput: jsonEncode([
        'attendance.device.sync_settings',
        device,
        automaticSync,
        intervalMinutes,
        retryDelaysSeconds,
      ]),
      mutate: (tx) async {
        final rows = await tx.execute(
          Sql.named('''
            UPDATE hr.attendance_device
            SET automatic_sync=@enabled,sync_interval_minutes=@interval,
              retry_delays_seconds=CAST(@retry_delays AS integer[])
            WHERE company_id=CAST(@company AS uuid)
              AND id=CAST(@device AS uuid) AND archived_at IS NULL
            RETURNING id::text,automatic_sync,sync_interval_minutes,
              array_to_json(retry_delays_seconds)::text
          '''),
          parameters: {
            'company': company,
            'device': device,
            'enabled': automaticSync,
            'interval': intervalMinutes,
            'retry_delays': retryDelaysSeconds,
          },
        );
        if (rows.isEmpty) throw const OperationConflict();
        await tx.execute(
          Sql.named('''
            INSERT INTO hr.audit_event(company_id,user_id,action,resource_id,details)
            VALUES(CAST(@company AS uuid),CAST(@actor AS uuid),
              'attendance.device.sync_settings_updated',CAST(@device AS uuid),
              CAST(@details AS jsonb))
          '''),
          parameters: {
            'company': company,
            'actor': actor,
            'device': device,
            'details': jsonEncode({
              'automatic_sync': automaticSync,
              'interval_minutes': intervalMinutes,
              'retry_delays_seconds': retryDelaysSeconds,
            }),
          },
        );
        return AttendanceDeviceSyncSettings(
          deviceId: rows.single[0] as String,
          automaticSync: rows.single[1] as bool,
          intervalMinutes: rows.single[2] as int,
          retryDelaysSeconds: _intList(rows.single[3]),
        ).toJson();
      },
    );
    return AttendanceDeviceSyncSettings(
      deviceId: response['device_id'] as String,
      automaticSync: response['automatic_sync'] as bool,
      intervalMinutes: response['interval_minutes'] as int,
      retryDelaysSeconds: _intList(response['retry_delays_seconds']),
    );
  }

  /// Creates one durable record per device/window. Repeated calls return the
  /// original row even after process restarts.
  Future<AttendanceDeviceSyncRun> ensureWindow({
    required String actor,
    required String company,
    required String device,
    required DateTime scheduleWindow,
    required DateTime scheduledAt,
  }) => pool.runTx((tx) async {
    await _setActor(tx, actor);
    await _requireDeviceAccess(tx, company, device, write: true);
    final devices = await tx.execute(
      Sql.named('''
        SELECT automatic_sync FROM hr.attendance_device
        WHERE company_id=CAST(@company AS uuid)
          AND id=CAST(@device AS uuid) AND archived_at IS NULL
        FOR UPDATE
      '''),
      parameters: {'company': company, 'device': device},
    );
    if (devices.isEmpty || devices.single[0] != true) {
      throw const OperationConflict();
    }
    await tx.execute(
      Sql.named('''
        INSERT INTO hr.attendance_device_sync_run(
          company_id,device_id,schedule_window,scheduled_at,retry_delays_seconds)
        SELECT device.company_id,device.id,@window,@scheduled,
          device.retry_delays_seconds
        FROM hr.attendance_device device
        WHERE device.company_id=CAST(@company AS uuid)
          AND device.id=CAST(@device AS uuid)
        ON CONFLICT(company_id,device_id,schedule_window) DO NOTHING
      '''),
      parameters: {
        'company': company,
        'device': device,
        'window': scheduleWindow.toUtc(),
        'scheduled': scheduledAt.toUtc(),
      },
    );
    final rows = await tx.execute(
      Sql.named('''
        SELECT r.id::text,r.device_id::text,r.schedule_window,
          r.scheduled_at,r.status,r.attempt_count,r.next_attempt_at,
          r.lease_expires_at
        FROM hr.attendance_device_sync_run r
        WHERE r.company_id=CAST(@company AS uuid)
          AND r.device_id=CAST(@device AS uuid)
          AND r.schedule_window=@window
      '''),
      parameters: {
        'company': company,
        'device': device,
        'window': scheduleWindow.toUtc(),
      },
    );
    if (rows.isEmpty) throw const OperationConflict();
    return _runFromRow(rows.single);
  });

  /// The production execution gate is intentionally closed. The claim code
  /// remains persisted and transactionally scoped for a future approved
  /// connector, but setting automatic_sync cannot enable physical reads.
  Future<AttendanceDeviceSyncClaim> claimDueRun({
    required String actor,
    required String company,
    required String device,
    required String runId,
    required DateTime now,
    required Duration leaseDuration,
  }) async {
    if (leaseDuration <= Duration.zero ||
        leaseDuration > const Duration(minutes: 15)) {
      throw ArgumentError.value(leaseDuration, 'leaseDuration');
    }
    return pool.runTx((tx) async {
      await _setActor(tx, actor);
      await _requireDeviceAccess(tx, company, device, write: true);
      final deviceRows = await tx.execute(
        Sql.named('''
          SELECT automatic_sync FROM hr.attendance_device
          WHERE company_id=CAST(@company AS uuid)
            AND id=CAST(@device AS uuid) AND archived_at IS NULL
          FOR UPDATE
        '''),
        parameters: {'company': company, 'device': device},
      );
      if (deviceRows.isEmpty) throw const OperationConflict();
      final runRows = await tx.execute(
        Sql.named('''
          SELECT id::text FROM hr.attendance_device_sync_run
          WHERE company_id=CAST(@company AS uuid)
            AND device_id=CAST(@device AS uuid)
            AND id=CAST(@run AS uuid)
        '''),
        parameters: {'company': company, 'device': device, 'run': runId},
      );
      if (runRows.isEmpty) throw const OperationConflict();
      if (deviceRows.single[0] != true) {
        return AttendanceDeviceSyncClaim.disabled(
          gateReason: 'automatic_sync_disabled',
          runId: runId,
        );
      }
      if (!_automaticExecutionEnabled) {
        return AttendanceDeviceSyncClaim.disabled(
          gateReason: 'execution_not_configured',
          runId: runId,
        );
      }
      final rows = await tx.execute(
        Sql.named('''
          UPDATE hr.attendance_device_sync_run AS run
          SET status='leased',
            attempt_count=CASE WHEN run.status='leased'
              THEN run.attempt_count ELSE run.attempt_count+1 END,
            lease_token=gen_random_uuid(),
            lease_expires_at=@now + @lease_seconds * interval '1 second',
            next_attempt_at=NULL,updated_at=@now
          FROM hr.attendance_device AS device_settings
          WHERE run.company_id=CAST(@company AS uuid)
            AND run.device_id=CAST(@device AS uuid)
            AND run.id=CAST(@run AS uuid)
            AND device_settings.company_id=run.company_id
            AND device_settings.id=run.device_id
            AND device_settings.automatic_sync=true
            AND run.status IN ('pending','failed','leased')
            AND run.scheduled_at<=@now
            AND COALESCE(run.next_attempt_at,run.scheduled_at)<=@now
            AND (run.lease_expires_at IS NULL OR run.lease_expires_at<=@now)
            AND (run.status='leased' OR
              run.attempt_count < 1 + cardinality(run.retry_delays_seconds))
          RETURNING run.id::text,run.lease_token::text,run.lease_expires_at
        '''),
        parameters: {
          'company': company,
          'device': device,
          'run': runId,
          'now': now.toUtc(),
          'lease_seconds': leaseDuration.inSeconds,
        },
      );
      if (rows.isEmpty) {
        return AttendanceDeviceSyncClaim.disabled(
          gateReason: 'run_not_due',
          runId: runId,
        );
      }
      return AttendanceDeviceSyncClaim(
        claimed: true,
        gateReason: '',
        runId: rows.single[0] as String,
        leaseToken: rows.single[1] as String,
        leaseExpiresAt: _date(rows.single[2]),
      );
    });
  }

  Future<AttendanceDeviceSyncRunResult> appendAttemptResult({
    required String actor,
    required String company,
    required String device,
    required String runId,
    required String leaseToken,
    required int attemptNumber,
    required String outcome,
    required String? errorCode,
    required int recordsSeen,
    required int recordsImported,
    required int recordsDuplicates,
    required int recordsUnmapped,
  }) => pool.runTx((tx) async {
    if (attemptNumber < 1 ||
        !const {'success', 'failed', 'unsupported'}.contains(outcome) ||
        [recordsSeen, recordsImported, recordsDuplicates, recordsUnmapped]
            .any((value) => value < 0)) {
      throw ArgumentError('Invalid attendance device sync result');
    }
    await _setActor(tx, actor);
    await _requireDeviceAccess(tx, company, device, write: true);
    final current = await tx.execute(
      Sql.named('''
        SELECT run.status,run.attempt_count,run.lease_token::text,
          array_to_json(run.retry_delays_seconds)::text
        FROM hr.attendance_device_sync_run run
        JOIN hr.attendance_device device
          ON device.company_id=run.company_id AND device.id=run.device_id
        WHERE run.company_id=CAST(@company AS uuid)
          AND run.device_id=CAST(@device AS uuid)
          AND run.id=CAST(@run AS uuid)
          AND run.lease_expires_at>now()
        FOR UPDATE OF run,device
      '''),
      parameters: {'company': company, 'device': device, 'run': runId},
    );
    if (current.isEmpty ||
        current.single[0] != 'leased' ||
        current.single[1] != attemptNumber ||
        current.single[2] != leaseToken) {
      throw const OperationConflict();
    }
    final retryDelays = _intList(current.single[3]);
    if (attemptNumber > retryDelays.length + 1) {
      throw const OperationConflict();
    }
    final safeErrorCode = _safeErrorCode(outcome, errorCode);
    final rows = await tx.execute(
      Sql.named('''
        INSERT INTO hr.attendance_device_sync_run_result(
          company_id,device_id,run_id,attempt_number,outcome,error_code,
          records_seen,records_imported,records_duplicates,records_unmapped,
          next_attempt_at,actor_id)
        SELECT CAST(@company AS uuid),CAST(@device AS uuid),CAST(@run AS uuid),
          @attempt,@outcome,@error,@seen,@imported,@duplicates,@unmapped,
          CASE WHEN @outcome='failed' AND @attempt<=cardinality(run.retry_delays_seconds)
            THEN now() + run.retry_delays_seconds[@attempt] * interval '1 second'
            ELSE NULL END,
          CAST(@actor AS uuid)
        FROM hr.attendance_device_sync_run run
        WHERE run.company_id=CAST(@company AS uuid)
          AND run.device_id=CAST(@device AS uuid)
          AND run.id=CAST(@run AS uuid)
        RETURNING id::text,run_id::text,attempt_number,outcome,error_code,
          records_seen,records_imported,records_duplicates,records_unmapped,
          next_attempt_at,created_at
      '''),
      parameters: {
        'company': company,
        'device': device,
        'run': runId,
        'attempt': attemptNumber,
        'outcome': outcome,
        'error': safeErrorCode,
        'seen': recordsSeen,
        'imported': recordsImported,
        'duplicates': recordsDuplicates,
        'unmapped': recordsUnmapped,
        'actor': actor,
      },
    );
    if (rows.isEmpty) throw const OperationConflict();
    final nextAttemptAt = _date(rows.single[9]);
    await tx.execute(
      Sql.named('''
        UPDATE hr.attendance_device_sync_run
        SET status=@status,next_attempt_at=@next_attempt,
          lease_token=NULL,lease_expires_at=NULL,updated_at=now()
        WHERE company_id=CAST(@company AS uuid)
          AND device_id=CAST(@device AS uuid)
          AND id=CAST(@run AS uuid)
      '''),
      parameters: {
        'company': company,
        'device': device,
        'run': runId,
        'status': outcome == 'success' ? 'succeeded' : 'failed',
        'next_attempt': nextAttemptAt,
      },
    );
    return _resultFromRow(rows.single);
  });

  Future<List<AttendanceDeviceSyncRun>> listRuns({
    required String actor,
    required String company,
    required String device,
    int limit = 100,
  }) => pool.runTx((tx) async {
    if (limit < 1 || limit > 100) throw ArgumentError.value(limit, 'limit');
    await _setActor(tx, actor);
    await _requireDeviceAccess(tx, company, device, write: false);
    final rows = await tx.execute(
      Sql.named('''
        SELECT id::text,device_id::text,schedule_window,scheduled_at,status,
          attempt_count,next_attempt_at,lease_expires_at
        FROM hr.attendance_device_sync_run
        WHERE company_id=CAST(@company AS uuid)
          AND device_id=CAST(@device AS uuid)
        ORDER BY schedule_window DESC,id DESC LIMIT @limit
      '''),
      parameters: {'company': company, 'device': device, 'limit': limit},
    );
    return [for (final row in rows) _runFromRow(row)];
  });

  Future<List<AttendanceDeviceSyncRunResult>> listAttemptResults({
    required String actor,
    required String company,
    required String device,
    required String runId,
  }) => pool.runTx((tx) async {
    await _setActor(tx, actor);
    await _requireDeviceAccess(tx, company, device, write: false);
    final rows = await tx.execute(
      Sql.named('''
        SELECT id::text,run_id::text,attempt_number,outcome,error_code,
          records_seen,records_imported,records_duplicates,records_unmapped,
          next_attempt_at,created_at
        FROM hr.attendance_device_sync_run_result
        WHERE company_id=CAST(@company AS uuid)
          AND device_id=CAST(@device AS uuid)
          AND run_id=CAST(@run AS uuid)
        ORDER BY attempt_number,id
      '''),
      parameters: {
        'company': company,
        'device': device,
        'run': runId,
      },
    );
    return [for (final row in rows) _resultFromRow(row)];
  });

  Future<void> _setActor(Session tx, String actor) async {
    await tx.execute(
      Sql.named("SELECT set_config('hr.actor_id',@actor,true)"),
      parameters: {'actor': actor},
    );
  }

  Future<void> _requireDeviceAccess(
    Session tx,
    String company,
    String device, {
    required bool write,
  }) async {
    final permissions = write
        ? const ['employee.manage', 'employee.read_sensitive']
        : const ['employee.read_sensitive'];
    final rows = await tx.execute(
      Sql.named('''
        SELECT COALESCE(bool_and(CASE WHEN @write THEN
          hr.attendance_device_write_access(CAST(@company AS uuid),
            CAST(@device AS uuid),permission)
        ELSE hr.attendance_device_has_access(CAST(@company AS uuid),
          CAST(@device AS uuid),permission) END),false)
        FROM unnest(CAST(@permissions AS text[])) AS needed(permission)
      '''),
      parameters: {
        'write': write,
        'company': company,
        'device': device,
        'permissions': permissions,
      },
    );
    if (rows.single[0] != true) throw const OperationDenied();
  }

  Future<List<String>?> _resolveDeviceScope(
    Session tx,
    String company,
    String device,
  ) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT branch_id::text FROM hr.attendance_device
        WHERE company_id=CAST(@company AS uuid)
          AND id=CAST(@device AS uuid) AND archived_at IS NULL FOR UPDATE
      '''),
      parameters: {'company': company, 'device': device},
    );
    if (rows.isEmpty) throw const OperationDenied();
    final branch = rows.single[0] as String?;
    return branch == null ? null : [branch];
  }

  static AttendanceDeviceSyncRun _runFromRow(ResultRow row) =>
      AttendanceDeviceSyncRun(
        id: row[0] as String,
        deviceId: row[1] as String,
        scheduleWindow: _date(row[2])!,
        scheduledAt: _date(row[3])!,
        status: row[4] as String,
        attemptCount: row[5] as int,
        nextAttemptAt: _date(row[6]),
        leaseExpiresAt: _date(row[7]),
      );

  static AttendanceDeviceSyncRunResult _resultFromRow(ResultRow row) =>
      AttendanceDeviceSyncRunResult(
        id: row[0] as String,
        runId: row[1] as String,
        attemptNumber: row[2] as int,
        outcome: row[3] as String,
        errorCode: row[4] as String,
        recordsSeen: row[5] as int,
        recordsImported: row[6] as int,
        recordsDuplicates: row[7] as int,
        recordsUnmapped: row[8] as int,
        nextAttemptAt: _date(row[9]),
        createdAt: _date(row[10])!,
      );

  static DateTime? _date(Object? value) => switch (value) {
    DateTime dateTime => dateTime.toUtc(),
    String text => DateTime.tryParse(text)?.toUtc(),
    _ => null,
  };

  static String _safeErrorCode(String outcome, String? candidate) {
    if (outcome == 'success' || candidate == null || candidate.isEmpty) {
      return '';
    }
    return _safeErrorCodes.contains(candidate) ? candidate : 'connector_error';
  }

  static void _validateRetryDelays(Iterable<int> delays) {
    final values = delays.toList(growable: false);
    if (values.length > 4 || values.any((seconds) => seconds < 0 || seconds > 604800)) {
      throw ArgumentError.value(
        values,
        'retryDelaysSeconds',
        'Use at most four delays between 0 and 604800 seconds',
      );
    }
  }

  static List<int> _intList(Object? value) {
    final decoded = switch (value) {
      String text => jsonDecode(text),
      List<dynamic> list => list,
      _ => const <Object?>[],
    };
    if (decoded is! List || decoded.any((item) => item is! int)) {
      throw const FormatException('Persisted retry delays are invalid');
    }
    final delays = decoded.cast<int>();
    _validateRetryDelays(delays);
    return List<int>.unmodifiable(delays);
  }
}
