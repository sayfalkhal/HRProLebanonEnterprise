import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:postgres/postgres.dart';

import '../application/attendance_calculator.dart';
import '../application/compensatory_leave_policy.dart';
import '../application/device_network.dart';
import '../application/idempotent_operations.dart';
import '../application/overtime_policy.dart';
import '../application/work_schedule_on_date.dart';
import '../security/field_cipher.dart';
import '../security/passwords.dart';
import 'attendance_company_lock.dart';
import 'schedule_timeline.dart';

final class AttendanceReportTooLarge implements Exception {
  const AttendanceReportTooLarge();
}

final class AttendanceResourceNotFound implements Exception {
  const AttendanceResourceNotFound();
}

String _dateKey(DateTime value) =>
    '${value.year.toString().padLeft(4, '0')}-'
    '${value.month.toString().padLeft(2, '0')}-'
    '${value.day.toString().padLeft(2, '0')}';

String _minuteLabel(int value) =>
    '${(value ~/ 60).toString().padLeft(2, '0')}:'
    '${(value % 60).toString().padLeft(2, '0')}';

int? _optionalOvertimeFactorBasisPoints(Object? value) {
  if (value == null) return null;
  try {
    return overtimeFactorBasisPoints(value);
  } on FormatException {
    return null;
  }
}

int? _scheduleRequiredWorkMinutes(Map<String, dynamic> schedule) {
  final override = schedule['required_work_minutes'];
  if (override is int) return override;

  int? duration(Object? start, Object? end, Object? overnight) {
    if (start is! String || end is! String) return null;
    final startMinute =
        int.parse(start.substring(0, 2)) * 60 +
        int.parse(start.substring(3, 5));
    final endMinute =
        int.parse(end.substring(0, 2)) * 60 +
        int.parse(end.substring(3, 5)) +
        (overnight == true ? 1440 : 0);
    return endMinute > startMinute ? endMinute - startMinute : null;
  }

  int minuteOfDay(String value) =>
      int.parse(value.substring(0, 2)) * 60 + int.parse(value.substring(3, 5));

  final workIntervals = <(int, int)>[];
  final segments = schedule['segments'];
  if (segments is List && segments.isNotEmpty) {
    final first = segments.first;
    if (first is! Map || first['start_time'] is! String) return null;
    final baseStart = minuteOfDay(first['start_time'] as String);
    for (final segment in segments) {
      if (segment is! Map) return null;
      final start = segment['start_time'];
      final end = segment['end_time'];
      if (start is! String || end is! String) return null;
      var absoluteStart = minuteOfDay(start);
      var absoluteEnd =
          minuteOfDay(end) + (segment['ends_next_day'] == true ? 1440 : 0);
      if (absoluteStart < baseStart) {
        absoluteStart += 1440;
        absoluteEnd += 1440;
      }
      final startOffset = absoluteStart - baseStart;
      final endOffset = absoluteEnd - baseStart;
      if (endOffset <= startOffset) return null;
      workIntervals.add((startOffset, endOffset));
    }
  } else {
    final shiftMinutes = duration(
      schedule['start_time'],
      schedule['end_time'],
      schedule['ends_next_day'],
    );
    if (shiftMinutes == null) return null;
    workIntervals.add((0, shiftMinutes));
  }

  var unpaidBreakMinutes = 0;
  if (schedule['break_policy'] != 'paid' && schedule['breaks'] is List) {
    for (final scheduledBreak in schedule['breaks'] as List) {
      if (scheduledBreak is Map && scheduledBreak['duration_minutes'] is int) {
        final start = scheduledBreak['start_after_minutes'];
        final duration = scheduledBreak['duration_minutes'] as int;
        if (start is! int) continue;
        final end = start + duration;
        for (final interval in workIntervals) {
          final overlapStart = start > interval.$1 ? start : interval.$1;
          final overlapEnd = end < interval.$2 ? end : interval.$2;
          if (overlapEnd > overlapStart) {
            unpaidBreakMinutes += overlapEnd - overlapStart;
          }
        }
      }
    }
  }
  final grossMinutes = workIntervals.fold<int>(
    0,
    (total, interval) => total + interval.$2 - interval.$1,
  );
  final requiredMinutes = grossMinutes - unpaidBreakMinutes;
  return requiredMinutes < 0 ? 0 : requiredMinutes;
}

final class Attendance {
  Attendance(this.pool, this.cipher) : operations = IdempotentOperations(pool);

  final Pool<void> pool;
  final FieldCipher cipher;
  final IdempotentOperations operations;

  Future<List<Map<String, dynamic>>> devices({
    required String actor,
    required String company,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    final canRead = await tx.execute(
      Sql.named('''
        SELECT hr.can_access(CAST(@company AS uuid),'employee.read_sensitive')
          OR EXISTS (SELECT 1 FROM hr.branch b
            WHERE b.company_id=CAST(@company AS uuid) AND b.archived_at IS NULL
              AND hr.attendance_branch_access(b.company_id,b.id,'employee.read_sensitive'))
      '''),
      parameters: {'company': company},
    );
    if (canRead.single[0] != true) throw const OperationDenied();
    final rows = await tx.execute(
      Sql.named('''
        SELECT d.id::text,d.name,d.manufacturer,d.model,d.serial_number,
          host(d.host)::text,d.port,d.branch_id::text,b.code,d.adapter_version,
          d.automatic_sync,d.last_sync_at::text,d.archived_at::text,
          d.created_at::text,d.connection_timeout_ms,test.outcome,
          test.created_at::text,
          CASE WHEN d.branch_id IS NULL THEN
            hr.can_access(d.company_id,'employee.read_sensitive')
              AND (hr.can_access(d.company_id,'employee.read')
                OR hr.can_access(d.company_id,'employee.manage'))
          ELSE hr.can_access_branch(d.company_id,d.branch_id,'employee.read_sensitive')
            AND (hr.can_access_branch(d.company_id,d.branch_id,'employee.read')
              OR hr.can_access_branch(d.company_id,d.branch_id,'employee.manage'))
          END,
          d.archived_at IS NULL AND CASE WHEN d.branch_id IS NULL THEN
            hr.can_access(d.company_id,'employee.manage')
              AND hr.can_access(d.company_id,'employee.read_sensitive')
          ELSE EXISTS (SELECT 1 FROM hr.branch active_branch
              WHERE active_branch.company_id=d.company_id
                AND active_branch.id=d.branch_id AND active_branch.archived_at IS NULL)
            AND hr.can_access_branch(d.company_id,d.branch_id,'employee.manage')
            AND hr.can_access_branch(d.company_id,d.branch_id,'employee.read_sensitive')
          END
        FROM hr.attendance_device d
        LEFT JOIN hr.branch b ON b.company_id=d.company_id AND b.id=d.branch_id
        LEFT JOIN LATERAL (
          SELECT l.outcome,l.created_at
          FROM hr.attendance_device_log l
          WHERE l.company_id=d.company_id AND l.device_id=d.id
            AND l.operation='test_connection'
            AND l.created_at>=d.communication_settings_updated_at
          ORDER BY l.created_at DESC,l.id DESC LIMIT 1
        ) test ON true
        WHERE d.company_id=CAST(@company AS uuid)
        ORDER BY d.archived_at NULLS FIRST,d.name,d.id
      '''),
      parameters: {'company': company},
    );
    return [
      for (final row in rows)
        {
          'id': row[0],
          'name': row[1],
          'manufacturer': row[2],
          'model': row[3],
          'serial_number': row[4],
          'host': row[5],
          'port': row[6],
          'branch_id': row[7],
          'branch_code': row[8],
          'adapter_version': row[9],
          'automatic_sync': row[10],
          'last_sync_at': row[11],
          'archived': row[12] != null,
          'created_at': row[13],
          'connection_timeout_ms': row[14],
          'can_read_attendance': row[17] == true,
          'can_manage_attendance': row[18] == true,
          'last_connection_test_at': row[16],
          'connection_status': row[5] == null
              ? 'not_configured'
              : row[15] == null
              ? 'not_tested'
              : row[15] == 'success'
              ? 'tcp_reachable'
              : row[15] == 'unsupported'
              ? 'test_blocked'
              : 'tcp_unreachable',
        },
    ];
  });

  Future<List<Map<String, dynamic>>> deviceLogs({
    required String actor,
    required String company,
    required String device,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    final deviceRows = await tx.execute(
      Sql.named('''
        SELECT 1 FROM hr.attendance_device
        WHERE company_id=CAST(@company AS uuid)
          AND id=CAST(@device AS uuid)
      '''),
      parameters: {'company': company, 'device': device},
    );
    if (deviceRows.isEmpty) throw const OperationConflict();
    final rows = await tx.execute(
      Sql.named('''
        SELECT id::text,operation,outcome,records_seen,records_imported,
          records_duplicates,records_unmapped,error_code,detail_ciphertext,
          created_at::text
        FROM hr.attendance_device_log
        WHERE company_id=CAST(@company AS uuid)
          AND device_id=CAST(@device AS uuid)
        ORDER BY created_at DESC,id DESC LIMIT 100
      '''),
      parameters: {'company': company, 'device': device},
    );
    final logs = <Map<String, dynamic>>[];
    for (final row in rows) {
      final id = row[0] as String;
      final detail = row[1] == 'manual_import' || row[1] == 'test_connection'
          ? await cipher.decrypt(
              row[8] as List<int>,
              company: company,
              employee: 'attendance-device-log:$id',
            )
          : <String, dynamic>{};
      logs.add({
        'id': id,
        'device_id': device,
        'operation': row[1],
        'outcome': row[2],
        'records_seen': row[3],
        'records_imported': row[4],
        'records_duplicates': row[5],
        'records_unmapped': row[6],
        'error_code': row[7],
        'format': detail['format'],
        'message_code': detail['message_code'],
        'created_at': row[9],
      });
    }
    return logs;
  });

  Future<Map<String, dynamic>> createDevice({
    required String actor,
    required String company,
    required String operation,
    required String name,
    required String manufacturer,
    required String model,
    required String serialNumber,
    required String? host,
    required int? port,
    required String? branch,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    scopeBranches: branch == null ? null : [branch],
    scopePermissions: const ['employee.manage', 'employee.read_sensitive'],
    requireActiveBranches: true,
    canonicalInput: jsonEncode([
      'attendance.device.create',
      name,
      manufacturer,
      model,
      serialNumber,
      host,
      port,
      branch,
    ]),
    mutate: (tx) async {
      await lockAttendanceCompany(tx, company);
      final id = _uuidV4();
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.attendance_device(
            company_id,id,name,manufacturer,model,serial_number,host,port,
            branch_id,adapter_version,automatic_sync,created_by)
          VALUES(CAST(@company AS uuid),CAST(@id AS uuid),@name,@manufacturer,
            @model,@serial,CAST(@host AS inet),@port,CAST(@branch AS uuid),
            'unconfigured',false,CAST(@actor AS uuid))
        '''),
        parameters: {
          'company': company,
          'id': id,
          'name': name,
          'manufacturer': manufacturer,
          'model': model,
          'serial': serialNumber,
          'host': host,
          'port': port,
          'branch': branch,
          'actor': actor,
        },
      );
      await _audit(
        tx,
        actor,
        company,
        id,
        'attendance.device_registered',
        '$manufacturer:$model',
      );
      return {
        'id': id,
        'name': name,
        'manufacturer': manufacturer,
        'model': model,
        'serial_number': serialNumber,
        'host': host,
        'port': port,
        'branch_id': branch,
        'adapter_version': 'unconfigured',
        'automatic_sync': false,
        'last_sync_at': null,
        'archived': false,
        'connection_timeout_ms': 3000,
        'last_connection_test_at': null,
        'connection_status': host == null ? 'not_configured' : 'not_tested',
      };
    },
  );

  Future<Map<String, dynamic>> updateDeviceCommunicationSettings({
    required String actor,
    required String company,
    required String device,
    required String operation,
    required String? host,
    required int? port,
    required int timeoutMilliseconds,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    resolveScopeBranches: (tx) => _resolveDeviceScope(tx, company, device),
    scopePermissions: const ['employee.manage', 'employee.read_sensitive'],
    requireActiveBranches: true,
    canonicalInput: jsonEncode([
      'attendance.device.communication_settings',
      device,
      host,
      port,
      timeoutMilliseconds,
    ]),
    mutate: (tx) async {
      if ((host == null) != (port == null) ||
          timeoutMilliseconds < 500 ||
          timeoutMilliseconds > 15000 ||
          (host != null &&
              !isPrivateAttendanceDeviceAddress(
                host,
                allowLoopback:
                    Platform.environment['HRPRO_RUN_DB_TESTS'] == '1',
              ))) {
        throw const FormatException('Invalid private device settings');
      }
      final rows = await tx.execute(
        Sql.named('''
          UPDATE hr.attendance_device
          SET host=CAST(@host AS inet),port=@port,
            connection_timeout_ms=@timeout,
            communication_settings_updated_at=now()
          WHERE company_id=CAST(@company AS uuid)
            AND id=CAST(@device AS uuid) AND archived_at IS NULL
          RETURNING name,host(host)::text,port,connection_timeout_ms
        '''),
        parameters: {
          'company': company,
          'device': device,
          'host': host,
          'port': port,
          'timeout': timeoutMilliseconds,
        },
      );
      if (rows.isEmpty) throw const OperationConflict();
      await _audit(
        tx,
        actor,
        company,
        device,
        'attendance.device_communication_settings_updated',
        '${rows.single[1] ?? ''}:${rows.single[2] ?? ''}:$timeoutMilliseconds',
      );
      return {
        'device_id': device,
        'host': rows.single[1],
        'port': rows.single[2],
        'connection_timeout_ms': rows.single[3],
        'connection_status': host == null ? 'not_configured' : 'not_tested',
      };
    },
  );

  Future<Map<String, dynamic>> testDeviceConnection({
    required String actor,
    required String company,
    required String device,
    required String operation,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    resolveScopeBranches: (tx) => _resolveDeviceScope(tx, company, device),
    scopePermissions: const ['employee.manage', 'employee.read_sensitive'],
    requireActiveBranches: true,
    canonicalInput: jsonEncode(['attendance.device.test_connection', device]),
    mutate: (tx) async {
      final rows = await tx.execute(
        Sql.named('''
          SELECT host(host)::text,port,connection_timeout_ms
          FROM hr.attendance_device
          WHERE company_id=CAST(@company AS uuid)
            AND id=CAST(@device AS uuid) AND archived_at IS NULL
          FOR UPDATE
        '''),
        parameters: {'company': company, 'device': device},
      );
      if (rows.isEmpty) throw const OperationConflict();
      final host = rows.single[0] as String?;
      final port = rows.single[1] as int?;
      final timeout = rows.single[2] as int;
      var outcome = 'unsupported';
      var errorCode = 'private_address_required';
      var messageCode = 'private_lan_address_required';
      if (host != null &&
          port != null &&
          isPrivateAttendanceDeviceAddress(
            host,
            allowLoopback: Platform.environment['HRPRO_RUN_DB_TESTS'] == '1',
          )) {
        try {
          final socket = await Socket.connect(
            InternetAddress(host),
            port,
            timeout: Duration(milliseconds: timeout),
          );
          socket.destroy();
          outcome = 'success';
          errorCode = '';
          messageCode = 'tcp_port_reachable_protocol_unverified';
        } on TimeoutException {
          outcome = 'failed';
          errorCode = 'tcp_timeout';
          messageCode = 'tcp_connection_timed_out';
        } on SocketException {
          outcome = 'failed';
          errorCode = 'tcp_connect_failed';
          messageCode = 'tcp_connection_failed';
        }
      }
      final logId = _uuidV4();
      final detail = await cipher.encrypt(
        {'message_code': messageCode, 'target_host': host, 'target_port': port},
        company: company,
        employee: 'attendance-device-log:$logId',
      );
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.attendance_device_log(
            id,company_id,device_id,operation,outcome,error_code,
            detail_ciphertext,actor_id)
          VALUES(CAST(@id AS uuid),CAST(@company AS uuid),CAST(@device AS uuid),
            'test_connection',@outcome,@error,@detail,CAST(@actor AS uuid))
        '''),
        parameters: {
          'id': logId,
          'company': company,
          'device': device,
          'outcome': outcome,
          'error': errorCode,
          'detail': detail,
          'actor': actor,
        },
      );
      await _audit(
        tx,
        actor,
        company,
        device,
        'attendance.device_connection_tested',
        '$outcome:$errorCode',
      );
      return {
        'device_id': device,
        'outcome': outcome,
        'error_code': errorCode,
        'message_code': messageCode,
        'connection_status': outcome == 'success'
            ? 'tcp_reachable'
            : outcome == 'failed'
            ? 'tcp_unreachable'
            : 'test_blocked',
      };
    },
  );

  Future<List<Map<String, dynamic>>> deviceMappings({
    required String actor,
    required String company,
    required String device,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    final rows = await tx.execute(
      Sql.named('''
        SELECT DISTINCT ON (m.external_user_fingerprint)
          m.id::text,m.external_user_ciphertext,m.employee_id::text,
          e.employee_no,e.status,m.created_at::text
        FROM hr.attendance_device_employee_mapping m
        JOIN hr.employee e ON e.company_id=m.company_id AND e.id=m.employee_id
        JOIN hr.attendance_device d ON d.company_id=m.company_id AND d.id=m.device_id
        WHERE m.company_id=CAST(@company AS uuid)
          AND m.device_id=CAST(@device AS uuid) AND d.archived_at IS NULL
        ORDER BY m.external_user_fingerprint,m.created_at DESC,m.id DESC
      '''),
      parameters: {'company': company, 'device': device},
    );
    final result = <Map<String, dynamic>>[];
    for (final row in rows) {
      final id = row[0] as String;
      final value = await cipher.decrypt(
        row[1] as List<int>,
        company: company,
        employee: 'attendance-device-map:$id',
      );
      result.add({
        'id': id,
        'external_user_code': value['external_user_code'],
        'employee_id': row[2],
        'employee_no': row[3],
        'employee_status': row[4],
        'created_at': row[5],
      });
    }
    return result;
  });

  Future<Map<String, dynamic>> mapDeviceEmployee({
    required String actor,
    required String company,
    required String device,
    required String operation,
    required String externalUserCode,
    required String employee,
  }) {
    final normalized = externalUserCode.trim();
    final value = cipher.fingerprintBytes('$company:$device:$normalized');
    return operations.apply(
      actor: actor,
      company: company,
      operation: operation,
      permission: 'employee.manage',
      resolveScopeBranches: (tx) =>
          _resolveDeviceEmployeeScope(tx, company, device, employee),
      scopePermissions: const ['employee.manage', 'employee.read_sensitive'],
      requireActiveBranches: true,
      canonicalInput: jsonEncode([
        'attendance.device.map_employee',
        device,
        cipher.fingerprint('$company:$device:$normalized'),
        employee,
      ]),
      mutate: (tx) async {
        await lockAttendanceCompany(tx, company);
        final target = await tx.execute(
          Sql.named('''
            SELECT d.name,e.employee_no,e.status
            FROM hr.attendance_device d
            CROSS JOIN hr.employee e
            WHERE d.company_id=CAST(@company AS uuid)
              AND d.id=CAST(@device AS uuid) AND d.archived_at IS NULL
              AND e.company_id=d.company_id AND e.id=CAST(@employee AS uuid)
              AND e.status='active'
          '''),
          parameters: {
            'company': company,
            'device': device,
            'employee': employee,
          },
        );
        if (target.isEmpty) throw const OperationConflict();
        final id = _uuidV4();
        final ciphertext = await cipher.encrypt(
          {'external_user_code': externalUserCode.trim()},
          company: company,
          employee: 'attendance-device-map:$id',
        );
        await tx.execute(
          Sql.named('''
            INSERT INTO hr.attendance_device_employee_mapping(
              id,company_id,device_id,external_user_fingerprint,
              external_user_ciphertext,employee_id,mapped_by)
            VALUES(CAST(@id AS uuid),CAST(@company AS uuid),
              CAST(@device AS uuid),@fingerprint,@ciphertext,
              CAST(@employee AS uuid),CAST(@actor AS uuid))
          '''),
          parameters: {
            'id': id,
            'company': company,
            'device': device,
            'fingerprint': value,
            'ciphertext': ciphertext,
            'employee': employee,
            'actor': actor,
          },
        );
        await _audit(
          tx,
          actor,
          company,
          id,
          'attendance.device_employee_mapped',
          '${target.single[0]}:${target.single[1]}',
        );
        return {
          'id': id,
          'device_id': device,
          'employee_id': employee,
          'employee_no': target.single[1],
          'created_at': DateTime.now().toUtc().toIso8601String(),
        };
      },
    );
  }

  Future<List<Map<String, dynamic>>> holidays({
    required String actor,
    required String company,
    String? holiday,
    String? branch,
    String? employee,
    String? contractId,
    String? employmentType,
    String? employeeGroup,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    if (contractId != null && employee == null) {
      throw const FormatException('A contract holiday query requires an employee');
    }
    var canReadCompanyEmploymentType = false;
    var canReadCompanyEmployeeGroup = false;
    if (employmentType != null) {
      final access = await tx.execute(
        Sql.named(
          "SELECT hr.can_access(CAST(@company AS uuid),'employee.read_sensitive')",
        ),
        parameters: {'company': company},
      );
      if (access.single[0] != true) throw const OperationDenied();
      canReadCompanyEmploymentType = true;
      final activeType = await tx.execute(
        Sql.named('''
          SELECT hr.attendance_employment_type_is_active(
            CAST(@company AS uuid),CAST(@employment_type AS uuid))
        '''),
        parameters: {'company': company, 'employment_type': employmentType},
      );
      if (activeType.single[0] != true) {
        throw const AttendanceResourceNotFound();
      }
    } else if (employeeGroup != null) {
      final access = await tx.execute(
        Sql.named("SELECT hr.can_access(CAST(@company AS uuid),'employee.read_sensitive')"),
        parameters: {'company': company},
      );
      if (access.single[0] != true) throw const OperationDenied();
      canReadCompanyEmployeeGroup = true;
      final activeGroup = await tx.execute(
        Sql.named('''
          SELECT hr.attendance_employee_group_is_active(
            CAST(@company AS uuid),CAST(@employee_group AS uuid))
        '''),
        parameters: {'company': company, 'employee_group': employeeGroup},
      );
      if (activeGroup.single[0] != true) {
        throw const AttendanceResourceNotFound();
      }
    } else if (branch != null) {
      await _requireBranchAccess(tx, company, branch);
      await tx.execute(
        Sql.named("SELECT set_config('hr.attendance_branch_id',@branch,true)"),
        parameters: {'branch': branch},
      );
    } else if (employee != null) {
      final employeeRows = await tx.execute(
        Sql.named('''
          SELECT branch_id::text FROM hr.employee
          WHERE company_id=CAST(@company AS uuid)
            AND id=CAST(@employee AS uuid) AND archived_at IS NULL
          FOR KEY SHARE
        '''),
        parameters: {'company': company, 'employee': employee},
      );
      if (employeeRows.isEmpty) throw const AttendanceResourceNotFound();
      final employeeBranch = employeeRows.single[0] as String?;
      final access = await tx.execute(
        Sql.named('''
          SELECT hr.attendance_employee_has_access(
              CAST(@company AS uuid),CAST(@employee AS uuid),'employee.read_sensitive')
            AND (hr.attendance_employee_has_access(
                CAST(@company AS uuid),CAST(@employee AS uuid),'employee.read')
              OR hr.attendance_employee_has_access(
                CAST(@company AS uuid),CAST(@employee AS uuid),'employee.manage'))
        '''),
        parameters: {'company': company, 'employee': employee},
      );
      if (access.single[0] != true) throw const OperationDenied();
      final companySensitiveAccess = await tx.execute(
        Sql.named(
          "SELECT hr.can_access(CAST(@company AS uuid),'employee.read_sensitive')",
        ),
        parameters: {'company': company},
      );
      canReadCompanyEmploymentType = companySensitiveAccess.single[0] == true;
      canReadCompanyEmployeeGroup = companySensitiveAccess.single[0] == true;
      if (employeeBranch != null) {
        await tx.execute(
          Sql.named(
            "SELECT set_config('hr.attendance_branch_id',@branch,true)",
          ),
          parameters: {'branch': employeeBranch},
        );
      }
    } else {
      await _requireRead(tx, company);
    }
    List<dynamic>? selectedContract;
    if (contractId != null) {
      final contractRows = await tx.execute(
        Sql.named('''
          SELECT starts_on::text,ends_on::text
          FROM hr.employee_contract
          WHERE company_id=CAST(@company AS uuid)
            AND employee_id=CAST(@employee AS uuid)
            AND id=CAST(@contract AS uuid)
          FOR KEY SHARE
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'contract': contractId,
        },
      );
      if (contractRows.isEmpty) throw const AttendanceResourceNotFound();
      selectedContract = contractRows.single.toList();
    }
    final rows = await tx.execute(
      Sql.named('''
        SELECT h.id::text,h.holiday_on::text,h.name_ar,h.name_en,h.name_fr,
          CASE WHEN h.holiday_scope='company' THEN h.work_required
            ELSE COALESCE(review.work_required,false) END,
          h.holiday_scope,h.source_reference,h.public_source_scope,
          h.public_date_status,h.created_at::text,review.id::text,
          review.applicability,review.reason_ciphertext,
          review.reviewed_by::text,review.created_at::text
        FROM hr.attendance_company_holiday h
        LEFT JOIN LATERAL (
          SELECT r.id,r.applicability,r.work_required,r.reason_ciphertext,
            r.reviewed_by,r.created_at
          FROM hr.attendance_holiday_applicability_review r
          WHERE r.company_id=h.company_id AND r.holiday_id=h.id
          ORDER BY r.created_at DESC,r.id DESC LIMIT 1
        ) review ON true
        WHERE h.company_id=CAST(@company AS uuid) AND h.archived_at IS NULL
          AND (CAST(@holiday AS uuid) IS NULL OR h.id=CAST(@holiday AS uuid))
        ORDER BY h.holiday_on DESC,h.id DESC LIMIT 500
      '''),
      parameters: {'company': company, 'holiday': holiday},
    );
    if (holiday != null && rows.isEmpty) {
      throw const AttendanceResourceNotFound();
    }
    final result = <Map<String, dynamic>>[];
    String? firstDate;
    String? lastDate;
    if (employee != null && rows.isNotEmpty) {
      final dates = [for (final row in rows) row[1] as String]..sort();
      firstDate = dates.first;
      lastDate = dates.last;
    }
    final resolvedEmployeeHolidays = employee == null || rows.isEmpty
        ? null
        : await readScheduleHolidays(
            tx,
            company: company,
            from: firstDate!,
            to: lastDate!,
            employee: employee,
          );
    for (final row in rows) {
      final publicReference = row[6] == 'public_reference';
      final scopeKey = row[6] == 'company'
          ? 'company_holiday'
          : 'public_reference';
      final employeeHoliday = employee == null
          ? null
          : resolvedEmployeeHolidays![row[1] as String]?[scopeKey]
                as Map<String, dynamic>?;
      String? contractEligibility;
      int? contractEligibilityEventId;
      String? contractEligibilityEffectiveOn;
      int? contractEligibilityEventVersion;
      if (contractId != null) {
        final holidayDate = row[1] as String;
        final contract = selectedContract!;
        final contractStartsOn = contract[0] as String;
        final contractEndsOn = contract[1] as String?;
        if (holidayDate.compareTo(contractStartsOn) >= 0 &&
            (contractEndsOn == null || holidayDate.compareTo(contractEndsOn) <= 0)) {
          final eligibilityRows = await tx.execute(
            Sql.named('''
              SELECT id,eligibility,effective_on::text,event_version
              FROM hr.employee_contract_eligibility_event
              WHERE company_id=CAST(@company AS uuid)
                AND employee_id=CAST(@employee AS uuid)
                AND contract_id=CAST(@contract AS uuid)
                AND effective_on<=CAST(@holiday_on AS date)
              ORDER BY effective_on DESC,event_version DESC
              LIMIT 1
            '''),
            parameters: {
              'company': company,
              'employee': employee,
              'contract': contractId,
              'holiday_on': holidayDate,
            },
          );
          if (eligibilityRows.isEmpty) throw const OperationConflict();
          contractEligibilityEventId = eligibilityRows.single[0] as int;
          contractEligibility = eligibilityRows.single[1] as String;
          contractEligibilityEffectiveOn = eligibilityRows.single[2] as String;
          contractEligibilityEventVersion = eligibilityRows.single[3] as int;
        }
      }
      final employeeTypeAtHoliday =
          employeeHoliday?['employment_type_id_at_close'] as String?;
      final queriedEmploymentType = employmentType ?? employeeTypeAtHoliday;
      final employeeGroupMemberships = (employeeHoliday?[
                'employee_group_memberships_at_close'] as List?) ??
          (employeeHoliday?['employee_group_memberships_as_of'] as List?) ??
          const [];
      final queriedEmployeeGroups = employeeGroup != null
          ? [employeeGroup]
          : [
              for (final membership in employeeGroupMemberships)
                if (membership is Map<String, dynamic>)
                  membership['employee_group_id'] as String,
            ];
      final reviewId = row[11] as String?;
      final reviewReason = reviewId == null
          ? null
          : await cipher.decrypt(
              row[13] as List<int>,
              company: company,
              employee: 'attendance-holiday-review:$reviewId',
            );
      final rules = <Map<String, dynamic>>[];
      if (branch != null || employee != null || employmentType != null ||
          employeeGroup != null) {
        if (publicReference && reviewId != null) {
          rules.add({
            'kind': 'company_review',
            'id': reviewId,
            'holiday_id': row[0],
            'applicability': row[12],
            'work_required': row[5],
            'reason': reviewReason?['reason'],
            'reviewed_by': row[14],
            'created_at': row[15],
          });
        }
        final scopedRows = await tx.execute(
          Sql.named('''
            SELECT id::text,holiday_id::text,branch_id::text,employee_id::text,
              employment_type_id::text,employee_group_id::text,contract_id::text,
              effective_from::text,applicability,
              reason_ciphertext,
              created_by::text,created_at::text
            FROM hr.attendance_holiday_applicability_rule
            WHERE company_id=CAST(@company AS uuid)
              AND holiday_id=CAST(@holiday AS uuid)
              AND effective_from<=CAST(@holiday_on AS date)
              AND ((CAST(@branch AS uuid) IS NOT NULL
                    AND branch_id=CAST(@branch AS uuid))
                OR (CAST(@employee AS uuid) IS NOT NULL
                    AND (employee_id=CAST(@employee AS uuid)
                      AND (contract_id IS NULL OR CAST(@contract AS uuid) IS NULL
                        OR contract_id=CAST(@contract AS uuid))
                      OR (CAST(@contract AS uuid) IS NOT NULL
                        AND contract_id=CAST(@contract AS uuid))
                      OR employment_type_id=CAST(@employee_type AS uuid)
                      OR employee_group_id=ANY(CAST(@employee_groups AS uuid[]))))
                OR (CAST(@employee_type AS uuid) IS NOT NULL
                    AND employment_type_id=CAST(@employee_type AS uuid))
                OR (CARDINALITY(CAST(@employee_groups AS uuid[]))>0
                    AND employee_group_id=ANY(CAST(@employee_groups AS uuid[]))))
            ORDER BY effective_from DESC,created_at DESC,id DESC
          '''),
          parameters: {
            'company': company,
            'holiday': row[0],
            'holiday_on': row[1],
            'branch': branch ?? (employee == null ? null : await _employeeBranch(tx, company, employee)),
            'employee': employee,
            'contract': contractId,
            'employee_type': queriedEmploymentType,
            'employee_groups': queriedEmployeeGroups,
          },
        );
        for (final scoped in scopedRows) {
          // Employee-scoped readers can resolve their own schedule, but the
          // type rule catalog is company-wide sensitive data. The resolver
          // above keeps its internal inputs intact; omit hidden type rules
          // from this response-only history projection.
          if (employee != null &&
              ((!canReadCompanyEmploymentType && scoped[4] != null) ||
                  (!canReadCompanyEmployeeGroup && scoped[5] != null))) {
            continue;
          }
          final reason = await cipher.decrypt(
            scoped[9] as List<int>,
            company: company,
            employee: 'attendance-holiday-rule:${scoped[0]}',
          );
          rules.add({
            'kind': scoped[2] != null
                ? 'branch_rule'
                : scoped[6] != null
                ? 'contract_rule'
                : scoped[3] != null
                ? 'employee_rule'
                : scoped[4] != null
                ? 'employment_type_rule'
                : 'employee_group_rule',
            'id': scoped[0],
            'holiday_id': scoped[1],
            'branch_id': scoped[2],
            'employee_id': scoped[3],
            'employment_type_id': scoped[4],
            'employee_group_id': scoped[5],
            'contract_id': scoped[6],
            if (scoped[6] != null && scoped[6] == contractId) ...{
              'contract_eligibility_as_of': contractEligibility,
              'contract_eligibility_event_id': contractEligibilityEventId,
              'contract_eligibility_effective_on':
                  contractEligibilityEffectiveOn,
              'contract_eligibility_event_version':
                  contractEligibilityEventVersion,
            },
            'effective_from': scoped[7],
            'applicability': scoped[8],
            'reason': reason['reason'],
            'created_by': scoped[10],
            'created_at': scoped[11],
          });
        }
      }
      final baseStatus = publicReference
          ? (row[12] as String? ?? 'review_required')
          : 'applicable';
      final employeeBranch = employee == null
          ? null
          : await _employeeBranch(tx, company, employee);
      final resolved = employeeGroup != null
          ? _resolveEmployeeGroupHolidayRules(
              rules,
              employeeGroup,
              baseStatus,
            )
          : employmentType != null
          ? _resolveEmploymentTypeHolidayRules(
              rules,
              employmentType,
              baseStatus,
            )
          : branch != null
          ? _resolveBranchHolidayRules(rules, branch, baseStatus)
          : employee == null
          ? <String, dynamic>{
              'applicability_status': baseStatus,
              'applicability_source': 'company',
              'applicability_rule_id': null,
              'applicability_effective_from': null,
            }
          : _resolvedHolidayFields(
              resolvedEmployeeHolidays![row[1] as String],
              row[6] as String,
              baseStatus,
            );
      result.add({
        'id': row[0],
        'holiday_on': row[1],
        'calendar_year': DateTime.parse(row[1] as String).year,
        'name_ar': row[2],
        'name_en': row[3],
        'name_fr': row[4],
        'work_required': row[5],
        'holiday_scope': row[6],
        'source_reference': row[7],
        'public_source_scope': row[8],
        'public_date_status': row[9],
        'created_at': row[10],
        'base_applicability_status': baseStatus,
        'applicability_status': resolved['applicability_status'],
        'applicability_source': resolved['applicability_source'],
        'applicability_rule_id': resolved['applicability_rule_id'],
        'applicability_effective_from':
            resolved['applicability_effective_from'],
        'holiday_branch_id_snapshot': employee == null
            ? branch
            : employeeBranch,
        'employment_type_id': employmentType,
        'employee_group_id': employeeGroup,
        'contract_id': contractId,
        'contract_eligibility_as_of': contractEligibility,
        'contract_eligibility_event_id': contractEligibilityEventId,
        'contract_eligibility_effective_on': contractEligibilityEffectiveOn,
        'contract_eligibility_event_version': contractEligibilityEventVersion,
        'employee_group_memberships': canReadCompanyEmployeeGroup
            ? employeeGroupMemberships
            : null,
        'employment_type_id_at_close': canReadCompanyEmploymentType
            ? employeeHoliday?['employment_type_id_at_close'] ??
                  resolved['employment_type_id_at_close']
            : null,
        'employment_type_assignment_id_at_close': canReadCompanyEmploymentType
            ? employeeHoliday?['employment_type_assignment_id_at_close'] ??
                  resolved['employment_type_assignment_id_at_close']
            : null,
        'employment_type_effective_from_at_close':
            canReadCompanyEmploymentType
            ? employeeHoliday?['employment_type_effective_from_at_close'] ??
                  resolved['employment_type_effective_from_at_close']
            : null,
        'employee_group_memberships_at_close': canReadCompanyEmployeeGroup
            ? employeeHoliday?['employee_group_memberships_at_close'] ??
                  employeeHoliday?['employee_group_memberships_as_of']
            : null,
        'applicability_rule_sources': resolved['applicability_rule_sources'] ??
            employeeHoliday?['applicability_rule_sources'],
        'applicability_rule_history': rules,
        'applicability_review_reason': reviewReason?['reason'],
        'applicability_reviewed_by': row[14],
        'applicability_reviewed_at': row[15],
      });
    }
    return result;
  });

  Future<List<Map<String, dynamic>>> nightWindows({
    required String actor,
    required String company,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    await _requireRead(tx, company);
    final rows = await tx.execute(
      Sql.named('''
        SELECT effective_from::text,start_minute,end_minute,created_at::text
        FROM hr.attendance_night_window
        WHERE company_id=CAST(@company AS uuid)
        ORDER BY effective_from DESC LIMIT 100
      '''),
      parameters: {'company': company},
    );
    return [
      for (final row in rows)
        {
          'effective_from': row[0],
          'start_time': _minuteLabel(row[1] as int),
          'end_time': _minuteLabel(row[2] as int),
          'timezone': 'Asia/Beirut',
          'created_at': row[3],
        },
    ];
  });

  Future<Map<String, dynamic>> configureNightWindow({
    required String actor,
    required String company,
    required String operation,
    required String effectiveFrom,
    required int startMinute,
    required int endMinute,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    canonicalInput: jsonEncode([
      'attendance.night_window.configure',
      effectiveFrom,
      startMinute,
      endMinute,
    ]),
    mutate: (tx) async {
      await _requireRead(tx, company);
      await lockAttendanceCompany(tx, company);
      final rows = await tx.execute(
        Sql.named('''
          INSERT INTO hr.attendance_night_window(
            company_id,effective_from,start_minute,end_minute,created_by)
          VALUES(CAST(@company AS uuid),CAST(@effective AS date),@start,@end,
            CAST(@actor AS uuid))
          ON CONFLICT(company_id,effective_from) DO NOTHING
          RETURNING effective_from::text,created_at::text
        '''),
        parameters: {
          'company': company,
          'effective': effectiveFrom,
          'start': startMinute,
          'end': endMinute,
          'actor': actor,
        },
      );
      if (rows.isEmpty) throw const OperationConflict();
      final startTime = _minuteLabel(startMinute);
      final endTime = _minuteLabel(endMinute);
      await _audit(
        tx,
        actor,
        company,
        null,
        'attendance.night_window_configured',
        jsonEncode({
          'effective_from': effectiveFrom,
          'start_time': startTime,
          'end_time': endTime,
        }),
      );
      return {
        'effective_from': rows.single[0],
        'start_time': startTime,
        'end_time': endTime,
        'timezone': 'Asia/Beirut',
        'created_at': rows.single[1],
      };
    },
  );

  Future<Map<String, dynamic>> createHoliday({
    required String actor,
    required String company,
    required String operation,
    required String date,
    required String nameAr,
    required String nameEn,
    required String nameFr,
    required bool workRequired,
    String holidayScope = 'company',
    String sourceReference = '',
    String publicSourceScope = 'not_applicable',
    String publicDateStatus = 'not_applicable',
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    canonicalInput: jsonEncode([
      'attendance.company_holiday.create',
      date,
      nameAr,
      nameEn,
      nameFr,
      workRequired,
      holidayScope,
      sourceReference,
      publicSourceScope,
      publicDateStatus,
    ]),
    mutate: (tx) async {
      await _requireRead(tx, company);
      await lockAttendanceCompany(tx, company);
      final id = _uuidV4();
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.attendance_company_holiday(
            id,company_id,holiday_on,name_ar,name_en,name_fr,work_required,
            holiday_scope,source_reference,public_source_scope,
            public_date_status,created_by)
          VALUES(CAST(@id AS uuid),CAST(@company AS uuid),CAST(@date AS date),
            @name_ar,@name_en,@name_fr,@work_required,@scope,@source,
            @source_scope,@date_status,CAST(@actor AS uuid))
        '''),
        parameters: {
          'id': id,
          'company': company,
          'date': date,
          'name_ar': nameAr,
          'name_en': nameEn,
          'name_fr': nameFr,
          'work_required': workRequired,
          'scope': holidayScope,
          'source': sourceReference,
          'source_scope': publicSourceScope,
          'date_status': publicDateStatus,
          'actor': actor,
        },
      );
      await _audit(
        tx,
        actor,
        company,
        id,
        'attendance.company_holiday_created',
        '$date:$workRequired:$holidayScope',
      );
      return {
        'id': id,
        'holiday_on': date,
        'name_ar': nameAr,
        'name_en': nameEn,
        'name_fr': nameFr,
        'work_required': workRequired,
        'holiday_scope': holidayScope,
        'source_reference': sourceReference,
        'public_source_scope': publicSourceScope,
        'public_date_status': publicDateStatus,
        'applicability_status': holidayScope == 'public_reference'
            ? 'review_required'
            : 'applicable',
      };
    },
  );

  Future<Map<String, dynamic>> archiveHoliday({
    required String actor,
    required String company,
    required String holiday,
    required String operation,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    canonicalInput: jsonEncode(['attendance.company_holiday.archive', holiday]),
    mutate: (tx) async {
      await _requireRead(tx, company);
      await lockAttendanceCompany(tx, company);
      final rows = await tx.execute(
        Sql.named('''
          UPDATE hr.attendance_company_holiday SET archived_at=now()
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@holiday AS uuid)
            AND archived_at IS NULL
          RETURNING holiday_on::text
        '''),
        parameters: {'company': company, 'holiday': holiday},
      );
      if (rows.isEmpty) throw const OperationConflict();
      await _audit(
        tx,
        actor,
        company,
        holiday,
        'attendance.company_holiday_archived',
        rows.single[0] as String,
      );
      return {'id': holiday, 'archived': true};
    },
  );

  Future<Map<String, dynamic>> importPublicHolidayCalendar({
    required String actor,
    required String company,
    required String operation,
    required int year,
    required List<Map<String, dynamic>> entries,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    canonicalInput: jsonEncode([
      'attendance.public_holiday_calendar.import',
      year,
      entries,
    ]),
    mutate: (tx) async {
      await _requireRead(tx, company);
      await lockAttendanceCompany(tx, company);
      if (year < 2000 ||
          year > 2100 ||
          entries.isEmpty ||
          entries.length > 100) {
        throw const FormatException('Invalid public holiday calendar');
      }
      final dates = <String>{};
      final skippedDates = <String>[];
      var importedCount = 0;
      for (final entry in entries) {
        final date = entry['holiday_on'] as String? ?? '';
        final sourceScope = entry['public_source_scope'] as String? ?? '';
        final dateStatus = entry['public_date_status'] as String? ?? '';
        final source = entry['source_reference'] as String? ?? '';
        final parsedDate = DateTime.tryParse(date);
        if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(date) ||
            parsedDate == null ||
            parsedDate.toIso8601String().substring(0, 10) != date ||
            parsedDate.year != year ||
            !dates.add(date) ||
            source.trim().isEmpty ||
            source.runes.length > 500 ||
            [
              entry['name_ar'] as String? ?? '',
              entry['name_en'] as String? ?? '',
              entry['name_fr'] as String? ?? '',
            ].any((name) => name.runes.length > 120) ||
            !{
              'decree_15215',
              'prime_minister_memo',
              'bdl_banking_calendar',
              'other_official_source',
            }.contains(sourceScope) ||
            !{'confirmed', 'tentative', 'unverified'}.contains(dateStatus)) {
          throw const FormatException('Invalid public holiday calendar entry');
        }
        final inserted = await tx.execute(
          Sql.named('''
            INSERT INTO hr.attendance_company_holiday(
              id,company_id,holiday_on,name_ar,name_en,name_fr,work_required,
              holiday_scope,source_reference,public_source_scope,
              public_date_status,created_by)
            VALUES(CAST(@id AS uuid),CAST(@company AS uuid),CAST(@date AS date),
              @name_ar,@name_en,@name_fr,false,'public_reference',@source,
              @source_scope,@date_status,CAST(@actor AS uuid))
            ON CONFLICT DO NOTHING
            RETURNING id::text
          '''),
          parameters: {
            'id': _uuidV4(),
            'company': company,
            'date': date,
            'name_ar': entry['name_ar'] as String? ?? '',
            'name_en': entry['name_en'] as String? ?? '',
            'name_fr': entry['name_fr'] as String? ?? '',
            'source': source,
            'source_scope': sourceScope,
            'date_status': dateStatus,
            'actor': actor,
          },
        );
        if (inserted.isEmpty) {
          skippedDates.add(date);
        } else {
          importedCount++;
        }
      }
      await _audit(
        tx,
        actor,
        company,
        null,
        'attendance.public_holiday_calendar_imported',
        '$year:$importedCount:${skippedDates.length}',
      );
      return {
        'calendar_year': year,
        'imported_count': importedCount,
        'skipped_count': skippedDates.length,
        'skipped_dates': skippedDates,
        'applicability_status': 'review_required',
      };
    },
  );

  Future<Map<String, dynamic>> reviewHolidayApplicability({
    required String actor,
    required String company,
    required String holiday,
    required String operation,
    required String applicability,
    required bool workRequired,
    required String reason,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    canonicalInput: jsonEncode([
      'attendance.holiday.applicability.review',
      holiday,
      applicability,
      workRequired,
      cipher.fingerprint(reason),
    ]),
    mutate: (tx) async {
      await _requireRead(tx, company);
      await lockAttendanceCompany(tx, company);
      if (!{'applicable', 'not_applicable'}.contains(applicability) ||
          (applicability == 'not_applicable' && workRequired) ||
          reason.trim().isEmpty) {
        throw const FormatException('Invalid public holiday review');
      }
      final holidays = await tx.execute(
        Sql.named('''
          SELECT holiday_on::text,holiday_scope
          FROM hr.attendance_company_holiday
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@holiday AS uuid)
            AND archived_at IS NULL
        '''),
        parameters: {'company': company, 'holiday': holiday},
      );
      if (holidays.isEmpty || holidays.single[1] != 'public_reference') {
        throw const OperationConflict();
      }
      final workDate = holidays.single[0] as String;
      final localStart = await tx.execute(
        Sql.named(
          "SELECT CAST(@day AS date)::timestamp AT TIME ZONE 'Asia/Beirut'",
        ),
        parameters: {'day': workDate},
      );
      await _requireOpenPeriod(tx, company, localStart.single[0] as DateTime);
      final id = _uuidV4();
      final encryptedReason = await cipher.encrypt(
        {'reason': reason.trim()},
        company: company,
        employee: 'attendance-holiday-review:$id',
      );
      final inserted = await tx.execute(
        Sql.named('''
          INSERT INTO hr.attendance_holiday_applicability_review(
            id,company_id,holiday_id,applicability,work_required,
            reason_ciphertext,reviewed_by)
          VALUES(CAST(@id AS uuid),CAST(@company AS uuid),CAST(@holiday AS uuid),
            @applicability,@work_required,@reason,CAST(@actor AS uuid))
          RETURNING created_at::text
        '''),
        parameters: {
          'id': id,
          'company': company,
          'holiday': holiday,
          'applicability': applicability,
          'work_required': workRequired,
          'reason': encryptedReason,
          'actor': actor,
        },
      );
      await _audit(
        tx,
        actor,
        company,
        holiday,
        'attendance.public_holiday_applicability_reviewed',
        '$workDate:$applicability:$workRequired',
      );
      return {
        'holiday_id': holiday,
        'holiday_on': workDate,
        'applicability_status': applicability,
        'work_required': workRequired,
        'reviewed_by': actor,
        'reviewed_at': inserted.single[0],
      };
    },
  );

  Future<Map<String, dynamic>> createHolidayApplicabilityRule({
    required String actor,
    required String company,
    required String holiday,
    required String operation,
    required String effectiveFrom,
    required String applicability,
    required String reason,
    String? branch,
    String? employee,
    String? contractId,
    String? employmentType,
    String? employeeGroup,
  }) {
    final effectiveDate = DateTime.tryParse(effectiveFrom);
    final scopeCount = [
      branch,
      contractId,
      if (contractId == null) employee,
      employmentType,
      employeeGroup,
    ].where((value) => value != null).length;
    if (scopeCount != 1 ||
        (contractId != null && employee == null) ||
        effectiveDate == null ||
        _dateKey(effectiveDate) != effectiveFrom ||
        !{'applicable', 'not_applicable'}.contains(applicability) ||
        reason.trim().isEmpty) {
      throw const FormatException('Invalid scoped holiday applicability');
    }
    final canonical = jsonEncode([
      'attendance.holiday.applicability.rule.create',
      holiday,
      branch,
      employee,
      contractId,
      employmentType,
      employeeGroup,
      effectiveFrom,
      applicability,
      cipher.fingerprint(reason),
    ]);
    return operations.apply(
      actor: actor,
      company: company,
      operation: operation,
      permission: 'employee.manage',
      scopeBranches: employee == null && branch != null ? [branch] : null,
      scopeEmployee: employee,
      scopePermissions: const ['employee.manage', 'employee.read_sensitive'],
      scopeAnyPermissions: employee == null
          ? null
          : const ['employee.read', 'employee.manage'],
      requireActiveBranches: true,
      canonicalInput: canonical,
      mutate: (tx) async {
        await lockAttendanceCompany(tx, company);
        if (employmentType != null) {
          final typeRows = await tx.execute(
            Sql.named('''
              SELECT id::text FROM hr.employment_type
              WHERE company_id=CAST(@company AS uuid)
                AND id=CAST(@employment_type AS uuid)
                AND archived_at IS NULL
              FOR SHARE
            '''),
            parameters: {'company': company, 'employment_type': employmentType},
          );
          if (typeRows.isEmpty) throw const AttendanceResourceNotFound();
        }
        if (employeeGroup != null) {
          final groupRows = await tx.execute(
            Sql.named('''
              SELECT hr.attendance_employee_group_is_active(
                CAST(@company AS uuid),CAST(@employee_group AS uuid))
            '''),
            parameters: {'company': company, 'employee_group': employeeGroup},
          );
          if (groupRows.single[0] != true) {
            throw const AttendanceResourceNotFound();
          }
        }
        final holidayRows = await tx.execute(
          Sql.named('''
            SELECT h.holiday_on::text,h.holiday_scope,h.work_required
            FROM hr.attendance_company_holiday h
            WHERE h.company_id=CAST(@company AS uuid)
              AND h.id=CAST(@holiday AS uuid) AND h.archived_at IS NULL
            FOR UPDATE
          '''),
          parameters: {'company': company, 'holiday': holiday},
        );
        if (holidayRows.isEmpty) throw const AttendanceResourceNotFound();
        final holidayDate = holidayRows.single[0] as String;
        if (effectiveFrom.compareTo(holidayDate) > 0) {
          throw const FormatException(
            'Effective date cannot follow the holiday date',
          );
        }
        final baseReview = await tx.execute(
          Sql.named('''
            SELECT applicability
            FROM hr.attendance_holiday_applicability_review
            WHERE company_id=CAST(@company AS uuid)
              AND holiday_id=CAST(@holiday AS uuid)
            ORDER BY created_at DESC,id DESC LIMIT 1
          '''),
          parameters: {'company': company, 'holiday': holiday},
        );
        if (holidayRows.single[1] == 'public_reference' &&
            baseReview.isEmpty) {
          throw const OperationConflict();
        }
        final holidayStart = await tx.execute(
          Sql.named(
            "SELECT CAST(@day AS date)::timestamp AT TIME ZONE 'Asia/Beirut'",
          ),
          parameters: {'day': holidayDate},
        );
        String? targetBranch = branch;
        if (employee != null) {
          final branchRows = await tx.execute(
                Sql.named('''
                  SELECT branch_id::text FROM hr.employee
                  WHERE company_id=CAST(@company AS uuid)
                    AND id=CAST(@employee AS uuid) AND archived_at IS NULL
                  FOR SHARE
                '''),
                parameters: {'company': company, 'employee': employee},
              );
          if (branchRows.isEmpty) throw const AttendanceResourceNotFound();
          targetBranch = branchRows.single[0] as String?;
        }
        if (contractId != null) {
          final contracts = await tx.execute(
            Sql.named('''
              SELECT starts_on::text,ends_on::text
              FROM hr.employee_contract
              WHERE company_id=CAST(@company AS uuid)
                AND employee_id=CAST(@employee AS uuid)
                AND id=CAST(@contract AS uuid)
              FOR SHARE
            '''),
            parameters: {
              'company': company,
              'employee': employee,
              'contract': contractId,
            },
          );
          if (contracts.isEmpty) throw const AttendanceResourceNotFound();
          final startsOn = contracts.single[0] as String;
          final endsOn = contracts.single[1] as String?;
          if (holidayDate.compareTo(startsOn) < 0 ||
              (endsOn != null && holidayDate.compareTo(endsOn) > 0)) {
            throw const OperationConflict();
          }
          final eligibilityEvents = await tx.execute(
            Sql.named('''
              SELECT eligibility
              FROM hr.employee_contract_eligibility_event
              WHERE company_id=CAST(@company AS uuid)
                AND employee_id=CAST(@employee AS uuid)
                AND contract_id=CAST(@contract AS uuid)
                AND effective_on<=CAST(@holiday_date AS date)
              ORDER BY effective_on DESC,event_version DESC
              LIMIT 1
            '''),
            parameters: {
              'company': company,
              'employee': employee,
              'contract': contractId,
              'holiday_date': holidayDate,
            },
          );
          if (eligibilityEvents.isEmpty ||
              eligibilityEvents.single[0] != 'eligible') {
            throw const OperationConflict();
          }
        }
        await _requireOpenPeriodForBranches(
          tx,
          company,
          holidayStart.single[0] as DateTime,
          employmentType != null || employeeGroup != null || targetBranch == null
              ? null
              : [targetBranch],
        );
        final id = _uuidV4();
        final encryptedReason = await cipher.encrypt(
          {'reason': reason.trim()},
          company: company,
          employee: 'attendance-holiday-rule:$id',
        );
        final rows = await tx.execute(
          Sql.named('''
            INSERT INTO hr.attendance_holiday_applicability_rule(
              id,company_id,holiday_id,branch_id,employee_id,contract_id,
              employment_type_id,employee_group_id,effective_from,
              applicability,reason_ciphertext,created_by)
            VALUES(CAST(@id AS uuid),CAST(@company AS uuid),CAST(@holiday AS uuid),
              CAST(@branch AS uuid),CAST(@employee AS uuid),
              CAST(@contract AS uuid),
              CAST(@employment_type AS uuid),CAST(@employee_group AS uuid),
              CAST(@effective AS date),
              @applicability,@reason,CAST(@actor AS uuid))
            RETURNING id::text,holiday_id::text,branch_id::text,employee_id::text,
              contract_id::text,employment_type_id::text,employee_group_id::text,
              effective_from::text,applicability,
              created_at::text
          '''),
          parameters: {
            'id': id,
            'company': company,
            'holiday': holiday,
            'branch': branch,
            'employee': employee,
            'contract': contractId,
            'employment_type': employmentType,
            'employee_group': employeeGroup,
            'effective': effectiveFrom,
            'applicability': applicability,
            'reason': encryptedReason,
            'actor': actor,
          },
        );
        final row = rows.single;
        await _audit(
          tx,
          actor,
          company,
          holiday,
          'attendance.holiday.applicability_rule_created',
          '${branch ?? contractId ?? employee ?? employmentType ?? employeeGroup}:$effectiveFrom:$applicability',
        );
        return {
          'id': row[0],
          'holiday_id': row[1],
          'branch_id': row[2],
          'employee_id': row[3],
          'contract_id': row[4],
          'employment_type_id': row[5],
          'employee_group_id': row[6],
          'effective_from': row[7],
          'applicability': row[8],
          'created_at': row[9],
        };
      },
    );
  }

  Future<Map<String, dynamic>> list({
    required String actor,
    required String company,
    required String from,
    required String to,
    String? employee,
    int limit = 10000,
    int offset = 0,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    if (employee == null) {
      await _requireRead(tx, company);
    } else {
      await _requireEmployeeAccess(
        tx,
        company,
        employee,
        'employee.read_sensitive',
      );
    }
    final rows = await tx.execute(
      Sql.named('''
        SELECT p.id::text,COALESCE(assignment.employee_id,p.employee_id)::text,
          e.employee_no,e.branch_id::text,
          p.occurred_at,p.direction,p.source,p.payload_ciphertext,
          p.created_at::text,latest.proposed_at,latest.proposed_direction,
          assignment.employee_id IS NOT NULL,p.device_id::text,
          device.branch_id::text
        FROM hr.attendance_punch p
        LEFT JOIN LATERAL (
          SELECT a.employee_id
          FROM hr.attendance_punch_assignment a
          WHERE a.company_id=p.company_id AND a.punch_id=p.id
          ORDER BY a.created_at DESC,a.id DESC LIMIT 1
        ) assignment ON true
        LEFT JOIN hr.employee e ON e.company_id=p.company_id
          AND e.id=COALESCE(assignment.employee_id,p.employee_id)
        LEFT JOIN hr.attendance_device device ON device.company_id=p.company_id
          AND device.id=p.device_id
        LEFT JOIN LATERAL (
          SELECT c.proposed_at,c.proposed_direction
          FROM hr.attendance_correction c
          JOIN hr.attendance_correction_decision d
            ON d.company_id=c.company_id AND d.correction_id=c.id
          WHERE c.company_id=p.company_id AND c.punch_id=p.id
            AND d.decision='approved'
          ORDER BY d.created_at DESC,d.id DESC LIMIT 1
        ) latest ON true
        WHERE p.company_id=CAST(@company AS uuid)
          AND p.occurred_at >= (CAST(@from AS date)::timestamp AT TIME ZONE 'Asia/Beirut')
          AND p.occurred_at < ((CAST(@to AS date)+1)::timestamp AT TIME ZONE 'Asia/Beirut')
          AND (CAST(@employee AS uuid) IS NULL OR
            COALESCE(assignment.employee_id,p.employee_id)=CAST(@employee AS uuid))
        ORDER BY p.occurred_at,p.id
        LIMIT CAST(@fetch_limit AS integer)
      '''),
      parameters: {
        'company': company,
        'from': from,
        'to': to,
        'employee': employee,
        'fetch_limit': offset + limit + 1,
      },
    );
    final hasMore = rows.length > offset + limit;
    final events = <Map<String, dynamic>>[];
    final seen = <String>{};
    for (final row in rows.take(offset)) {
      final meta = await cipher.decrypt(
        row[7] as List<int>,
        company: company,
        employee: 'attendance:${row[0] as String}',
      );
      final occurredAt = (row[4] as DateTime).toUtc();
      seen.add(
        '${row[1] ?? meta['employee_code'] ?? '?'}:'
        '${occurredAt.microsecondsSinceEpoch}:${row[5]}',
      );
    }
    for (final row in rows.skip(offset).take(limit)) {
      final id = row[0] as String;
      final meta = await cipher.decrypt(
        row[7] as List<int>,
        company: company,
        employee: 'attendance:$id',
      );
      final occurredAt = (row[4] as DateTime).toUtc();
      final effectiveAt = (row[9] as DateTime?)?.toUtc() ?? occurredAt;
      final effectiveDirection = row[10] as String? ?? row[5] as String;
      final dedupeKey =
          '${row[1] ?? meta['employee_code'] ?? '?'}:'
          '${occurredAt.microsecondsSinceEpoch}:${row[5]}';
      final duplicate = !seen.add(dedupeKey);
      events.add({
        'id': id,
        'employee_id': row[1],
        'employee_no': row[2],
        'employee_branch_id': row[3],
        'employee_code': meta['employee_code'],
        'occurred_at': effectiveAt.toIso8601String(),
        'direction': effectiveDirection,
        'original_occurred_at': occurredAt.toIso8601String(),
        'original_direction': row[5],
        'corrected': row[9] != null,
        'assigned': row[11] == true,
        'source': row[6],
        'device_id': row[12],
        'branch_id': row[13],
        'duplicate': duplicate,
        'created_at': row[8],
      });
    }
    return {
      'events': events,
      'limit': limit,
      'offset': offset,
      'has_more': hasMore,
      'next_offset': hasMore ? offset + events.length : null,
    };
  });

  Future<Map<String, dynamic>> unmapped({
    required String actor,
    required String company,
    String? branch,
    int page = 1,
    int pageSize = 50,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    if (branch == null) {
      await _requireRead(tx, company);
    } else {
      await _requireBranchAccess(tx, company, branch);
    }
    final parameters = {
      'company': company,
      'branch': branch,
      'limit': pageSize,
      'offset': (page - 1) * pageSize,
    };
    final countRows = await tx.execute(
      Sql.named('''
        SELECT count(*)
        FROM hr.attendance_punch p
        LEFT JOIN hr.attendance_device source_device
          ON source_device.company_id=p.company_id AND source_device.id=p.device_id
        LEFT JOIN LATERAL (
          SELECT a.employee_id FROM hr.attendance_punch_assignment a
          WHERE a.company_id=p.company_id AND a.punch_id=p.id
          ORDER BY a.created_at DESC,a.id DESC LIMIT 1
        ) assigned ON true
        WHERE p.company_id=CAST(@company AS uuid)
          AND p.employee_id IS NULL AND assigned.employee_id IS NULL
          AND (CAST(@branch AS uuid) IS NULL OR source_device.branch_id=CAST(@branch AS uuid))
      '''),
      parameters: parameters,
    );
    final total = countRows.single[0] as int;
    final rows = await tx.execute(
      Sql.named('''
        SELECT p.id::text,p.source,p.payload_ciphertext,
          COALESCE(c.proposed_at,p.occurred_at),
          COALESCE(c.proposed_direction,p.direction),p.created_at::text,
          source_device.branch_id::text,
          hr.attendance_punch_has_access(p.company_id,p.id,'employee.manage')
        FROM hr.attendance_punch p
        LEFT JOIN hr.attendance_device source_device
          ON source_device.company_id=p.company_id AND source_device.id=p.device_id
        LEFT JOIN LATERAL (
          SELECT a.employee_id
          FROM hr.attendance_punch_assignment a
          WHERE a.company_id=p.company_id AND a.punch_id=p.id
          ORDER BY a.created_at DESC,a.id DESC LIMIT 1
        ) assigned ON true
        LEFT JOIN LATERAL (
          SELECT c.proposed_at,c.proposed_direction
          FROM hr.attendance_correction c
          JOIN hr.attendance_correction_decision d
            ON d.company_id=c.company_id AND d.correction_id=c.id
          WHERE c.company_id=p.company_id AND c.punch_id=p.id
            AND d.decision='approved'
          ORDER BY d.created_at DESC,d.id DESC LIMIT 1
        ) c ON true
        WHERE p.company_id=CAST(@company AS uuid)
          AND p.employee_id IS NULL AND assigned.employee_id IS NULL
          AND (CAST(@branch AS uuid) IS NULL OR source_device.branch_id=CAST(@branch AS uuid))
        ORDER BY COALESCE(c.proposed_at,p.occurred_at) DESC,p.id DESC
        LIMIT @limit OFFSET @offset
      '''),
      parameters: parameters,
    );
    final result = <Map<String, dynamic>>[];
    for (final row in rows) {
      final id = row[0] as String;
      final payload = await cipher.decrypt(
        row[2] as List<int>,
        company: company,
        employee: 'attendance:$id',
      );
      result.add({
        'id': id,
        'source': row[1],
        'employee_code': payload['employee_code'],
        'occurred_at': (row[3] as DateTime).toUtc().toIso8601String(),
        'direction': row[4],
        'created_at': row[5],
        'branch_id': row[6],
        'can_assign': row[7] == true,
      });
    }
    return {
      'events': result,
      'branch_id': branch,
      'page': page,
      'page_size': pageSize,
      'total': total,
      'total_pages': total == 0 ? 0 : (total + pageSize - 1) ~/ pageSize,
    };
  });

  Future<Map<String, dynamic>> assignUnmapped({
    required String actor,
    required String company,
    required String punch,
    required String employee,
    required String operation,
    required String reason,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    resolveScopeBranches: (tx) =>
        _resolvePunchAssignmentScope(tx, company, punch, employee),
    scopePermissions: const ['employee.manage', 'employee.read_sensitive'],
    requireActiveBranches: true,
    canonicalInput: jsonEncode([
      'attendance.punch.assign',
      punch,
      employee,
      cipher.fingerprint(reason),
    ]),
    mutate: (tx) async {
      await lockAttendanceCompany(tx, company);
      final assignmentBranches = await _resolvePunchAssignmentScope(
        tx,
        company,
        punch,
        employee,
      );
      final punchRows = await tx.execute(
        Sql.named('''
          SELECT occurred_at FROM hr.attendance_punch
          WHERE company_id=CAST(@company AS uuid)
            AND id=CAST(@punch AS uuid) AND employee_id IS NULL
          FOR UPDATE
        '''),
        parameters: {'company': company, 'punch': punch},
      );
      final employeeRows = await tx.execute(
        Sql.named('''
          SELECT employee_no FROM hr.employee
          WHERE company_id=CAST(@company AS uuid)
            AND id=CAST(@employee AS uuid) AND archived_at IS NULL
        '''),
        parameters: {'company': company, 'employee': employee},
      );
      if (punchRows.isEmpty || employeeRows.isEmpty) {
        throw const OperationConflict();
      }
      await _requireOpenPeriodForBranches(
        tx,
        company,
        punchRows.single[0] as DateTime,
        assignmentBranches,
      );
      final id = _uuidV4();
      final encryptedReason = await cipher.encrypt(
        {'reason': reason.trim()},
        company: company,
        employee: 'attendance-assignment:$id',
      );
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.attendance_punch_assignment(
            company_id,id,punch_id,employee_id,reason_ciphertext,assigned_by)
          VALUES(CAST(@company AS uuid),CAST(@id AS uuid),CAST(@punch AS uuid),
            CAST(@employee AS uuid),@reason,CAST(@actor AS uuid))
        '''),
        parameters: {
          'company': company,
          'id': id,
          'punch': punch,
          'employee': employee,
          'reason': encryptedReason,
          'actor': actor,
        },
      );
      await _audit(
        tx,
        actor,
        company,
        punch,
        'attendance.punch_assigned',
        employee,
      );
      return {
        'id': id,
        'punch_id': punch,
        'employee_id': employee,
        'employee_no': employeeRows.single[0],
        'status': 'assigned',
      };
    },
  );

  Future<Map<String, dynamic>> report({
    required String actor,
    required String company,
    required String employee,
    required String from,
    required String to,
  }) => pool.runTx(
    (tx) => _report(
      tx,
      actor: actor,
      company: company,
      employee: employee,
      from: from,
      to: to,
    ),
  );

  Future<Map<String, dynamic>> payrollImportSummaries({
    required Session transaction,
    required String actor,
    required String company,
    required String from,
    required String to,
  }) async {
    await _actor(transaction, actor);
    await _requireRead(transaction, company);
    await lockAttendanceCompany(transaction, company);
    final periods = await transaction.execute(
      Sql.named('''
        SELECT p.id::text,COALESCE(latest.event,'open')
        FROM hr.attendance_period p
        LEFT JOIN LATERAL (
          SELECT event FROM hr.attendance_period_event e
          WHERE e.company_id=p.company_id AND e.period_id=p.id
          ORDER BY e.sequence DESC LIMIT 1
        ) latest ON true
        WHERE p.company_id=CAST(@company AS uuid)
          AND p.starts_on=CAST(@from AS date) AND p.ends_on=CAST(@to AS date)
      '''),
      parameters: {'company': company, 'from': from, 'to': to},
    );
    if (periods.length != 1 || periods.single[1] != 'closed') {
      throw const OperationConflict();
    }
    final employees = await transaction.execute(
      Sql.named('''
        SELECT id::text,employee_no FROM hr.employee
        WHERE company_id=CAST(@company AS uuid) AND status='active'
          AND archived_at IS NULL
        ORDER BY employee_no,id
      '''),
      parameters: {'company': company},
    );
    if (employees.isEmpty) throw const OperationConflict();
    final nightPolicies = await transaction.execute(
      Sql.named('''
        SELECT id::text,effective_from::text,lbp_minor_per_hour::text,
          usd_minor_per_hour::text
        FROM hr.company_night_shift_allowance_policy
        WHERE company_id=CAST(@company AS uuid)
          AND effective_from<=CAST(@to AS date)
        ORDER BY effective_from DESC,id DESC
      '''),
      parameters: {'company': company, 'to': to},
    );
    final summaries = <Map<String, dynamic>>[];
    for (final employee in employees) {
      final report = await _report(
        transaction,
        actor: actor,
        company: company,
        employee: employee[0] as String,
        from: from,
        to: to,
      );
      final reportDays = report['days'] as List<Map<String, dynamic>>;
      final overtimeRows = await transaction.execute(
        Sql.named('''
          SELECT r.id::text,r.work_date::text,r.potential_minutes,
            r.requested_minutes,r.reason_ciphertext,d.decision,d.approved_minutes,
            d.settlement_method,d.reason_ciphertext,d.id::text
          FROM hr.attendance_overtime_request r
          LEFT JOIN hr.attendance_overtime_decision d
            ON d.company_id=r.company_id AND d.request_id=r.id
          LEFT JOIN hr.attendance_overtime_decision_cancellation c
            ON c.company_id=d.company_id AND c.decision_id=d.id
          WHERE r.company_id=CAST(@company AS uuid)
            AND r.employee_id=CAST(@employee AS uuid)
            AND c.id IS NULL
            AND r.work_date BETWEEN CAST(@from AS date) AND CAST(@to AS date)
          ORDER BY r.work_date,r.created_at,r.id
        '''),
        parameters: {
          'company': company,
          'employee': employee[0],
          'from': from,
          'to': to,
        },
      );
      final overtimeByDate = <String, List<List<dynamic>>>{};
      for (final row in overtimeRows) {
        overtimeByDate.putIfAbsent(row[1] as String, () => []).add(row);
      }
      final approvedOvertime = <Map<String, dynamic>>[];
      final compensatoryLeaveEntitlements = <Map<String, dynamic>>[];
      final nightShiftAllowanceRecords = <Map<String, dynamic>>[];
      var unresolvedOvertimeMinutes = 0;
      var invalidOvertimeSnapshot = false;
      for (final day in reportDays) {
        final date = day['date'] as String;
        final nightMinutes = day['night_work_minutes'];
        if (nightMinutes is int && nightMinutes > 0) {
          final policy = nightPolicies
              .where((row) => (row[1] as String).compareTo(date) <= 0)
              .firstOrNull;
          nightShiftAllowanceRecords.add({
            'work_date': date,
            'minutes': nightMinutes,
            'policy_id': policy?[0],
            'lbp_minor_per_hour': policy?[2],
            'usd_minor_per_hour': policy?[3],
          });
        }
        final candidate = day['overtime_reviewable_minutes'] as int;
        if (candidate <= 0) continue;
        final requests = overtimeByDate[date] ?? const <List<dynamic>>[];
        var fullyReviewed = false;
        var approvedForDay = 0;
        for (final request in requests) {
          final requestId = request[0] as String;
          final decision = request[5] as String?;
          final requestedMinutes = request[3] as int;
          if (decision != null && requestedMinutes >= candidate) {
            fullyReviewed = true;
          }
          if (decision != 'approved') continue;
          final approvedMinutes = request[6] as int?;
          if (approvedMinutes == null || approvedMinutes < 1) {
            invalidOvertimeSnapshot = true;
            continue;
          }
          approvedForDay += approvedMinutes;
          final decisionReason = request[8] == null
              ? <String, dynamic>{}
              : await cipher.decrypt(
                  request[8] as List<int>,
                  company: company,
                  employee: 'attendance-overtime-decision:$requestId',
                );
          // New decisions have an authoritative, queryable discriminator.
          // Keep the encrypted snapshot as a read-only fallback for historical
          // rows whose settlement_method remains NULL after migration.
          final settlementMethod = request[7] ??
              decisionReason['settlement_method'];
          if (settlementMethod == 'compensatoryLeave' ||
              settlementMethod == 'compensatory_leave') {
            final compensatoryLeaveMinutes =
                decisionReason['compensatory_leave_minutes'];
            if (compensatoryLeaveMinutes is! int ||
                compensatoryLeaveMinutes != approvedMinutes) {
              invalidOvertimeSnapshot = true;
              continue;
            }
            compensatoryLeaveEntitlements.add({
              'request_id': requestId,
              'decision_id': request[9],
              'company_id': company,
              'employee_id': employee[0],
              'work_date': date,
              'minutes': approvedMinutes,
              'compensatory_leave_minutes': approvedMinutes,
              'settlement_method': 'compensatory_leave',
            });
            continue;
          }
          if ((settlementMethod != null && settlementMethod != 'financial' &&
                  settlementMethod != 'cash') ||
              decisionReason['compensatory_leave_minutes'] != null) {
            invalidOvertimeSnapshot = true;
            continue;
          }
          final reason = await cipher.decrypt(
            request[4] as List<int>,
            company: company,
            employee: 'attendance-overtime-request:$requestId',
          );
          final factor = _optionalOvertimeFactorBasisPoints(
            reason['overtime_factor'],
          );
          if (factor == null) invalidOvertimeSnapshot = true;
          approvedOvertime.add({
            'request_id': requestId,
            'work_date': date,
            'minutes': approvedMinutes,
            'factor_basis_points': factor,
            'factor': factor == null ? null : overtimeDecimal(factor),
            'category': reason['overtime_factor_category'] is String
                ? reason['overtime_factor_category']
                : day['overtime_factor_category'],
            'required_work_minutes': day['required_work_minutes'],
            'scheduled_work_minutes': day['scheduled_work_minutes'],
          });
        }
        if (approvedForDay > candidate) invalidOvertimeSnapshot = true;
        if (!fullyReviewed) unresolvedOvertimeMinutes += candidate;
      }
      var dailyFullWorkDays = 0;
      var dailyPartialWorkDays = 0;
      for (final day in reportDays) {
        final requiredMinutes = day['required_work_minutes'];
        final workedMinutes = day['worked_minutes'];
        if (requiredMinutes is! int ||
            workedMinutes is! int ||
            requiredMinutes <= 0) {
          continue;
        }
        if (workedMinutes >= requiredMinutes) {
          dailyFullWorkDays++;
        } else if (workedMinutes > 0 && workedMinutes < requiredMinutes) {
          dailyPartialWorkDays++;
        }
      }
      final totals = Map<String, dynamic>.from(report['totals'] as Map)
        ..['daily_full_work_days'] = dailyFullWorkDays
        ..['daily_partial_work_days'] = dailyPartialWorkDays
        ..['approved_overtime'] = approvedOvertime
        ..['compensatory_leave_entitlements'] =
            compensatoryLeaveEntitlements
        ..['overtime_unresolved_minutes'] = unresolvedOvertimeMinutes
        ..['overtime_snapshot_invalid'] = invalidOvertimeSnapshot
        ..['night_shift_allowance_records'] = nightShiftAllowanceRecords
        ..['holiday_applicability_snapshots'] = [
          for (final day in reportDays)
            if (day['holiday_id'] != null)
              {
                'holiday_id': day['holiday_id'],
                'holiday_on': day['date'],
                'holiday_applicability': day['holiday_applicability_status'],
                'base_applicability': day['holiday_base_applicability_status'],
                'applicability_source': day['holiday_applicability_source'],
                'rule_id': day['holiday_applicability_rule_id'],
                'rule_effective_from':
                    day['holiday_applicability_effective_from'],
                'branch_id_at_snapshot': day['holiday_branch_id_snapshot'],
                'employment_type_id_at_close':
                    day['holiday_employment_type_id_at_close'],
                'employment_type_assignment_id_at_close':
                    day['holiday_employment_type_assignment_id_at_close'],
                'employment_type_effective_from_at_close':
                    day['holiday_employment_type_effective_from_at_close'],
                'work_required': day['holiday_work_required'],
              },
        ];
      summaries.add({
        'employee_id': employee[0],
        'employee_no': employee[1],
        'totals': totals,
      });
    }
    return {
      'attendance_period_id': periods.single[0],
      'from': from,
      'to': to,
      'employee_count': summaries.length,
      'employees': summaries,
    };
  }

  Future<Map<String, dynamic>> reportPage({
    required String actor,
    required String company,
    required String from,
    required String to,
    required int page,
    required int pageSize,
    String? branch,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    var canReadBranches = false;
    if (branch != null) {
      await _requireBranchAccess(tx, company, branch);
      await tx.execute(
        Sql.named("SELECT set_config('hr.attendance_branch_id',@branch,true)"),
        parameters: {'branch': branch},
      );
      canReadBranches = true;
    } else {
      await _requireRead(tx, company);
      final branchAccess = await tx.execute(
        Sql.named('''
          SELECT hr.can_access(CAST(@company AS uuid),'branch.read')
            OR hr.can_access(CAST(@company AS uuid),'branch.manage')
        '''),
        parameters: {'company': company},
      );
      canReadBranches = branchAccess.single[0] == true;
    }
    final countRows = await tx.execute(
      Sql.named('''
        SELECT count(*)
        FROM hr.employee e
        WHERE e.company_id=CAST(@company AS uuid)
          AND e.archived_at IS NULL
          AND (CAST(@branch AS uuid) IS NULL OR
            e.branch_id=CAST(@branch AS uuid))
      '''),
      parameters: {'company': company, 'branch': branch},
    );
    final totalEmployees = countRows.single[0] as int;
    final pageRows = await tx.execute(
      Sql.named('''
        SELECT e.id::text,e.employee_no,e.branch_id::text,
          CASE WHEN @read_branches THEN b.code ELSE NULL END
        FROM hr.employee e
        LEFT JOIN hr.branch b
          ON b.company_id=e.company_id AND b.id=e.branch_id
        WHERE e.company_id=CAST(@company AS uuid)
          AND e.archived_at IS NULL
          AND (CAST(@branch AS uuid) IS NULL OR
            e.branch_id=CAST(@branch AS uuid))
        ORDER BY e.employee_no,e.id
        LIMIT @page_size OFFSET @offset
      '''),
      parameters: {
        'company': company,
        'branch': branch,
        'read_branches': canReadBranches,
        'page_size': pageSize,
        'offset': (page - 1) * pageSize,
      },
    );
    final totals = <String, int>{};
    final employees = <Map<String, dynamic>>[];
    for (final row in pageRows) {
      final employee = row[0] as String;
      final report = await _report(
        tx,
        actor: actor,
        company: company,
        employee: employee,
        from: from,
        to: to,
      );
      final employeeTotals = Map<String, dynamic>.from(report['totals'] as Map);
      for (final entry in employeeTotals.entries) {
        if (entry.value is int) {
          totals.update(
            entry.key,
            (value) => value + (entry.value as int),
            ifAbsent: () => entry.value as int,
          );
        }
      }
      employees.add({
        'employee_id': employee,
        'employee_no': row[1],
        'branch_id': canReadBranches ? row[2] : null,
        'branch_code': row[3],
        'totals': employeeTotals,
      });
    }
    return {
      'from': from,
      'to': to,
      'timezone': 'Asia/Beirut',
      'branch_id': branch,
      'page': page,
      'page_size': pageSize,
      'total_employees': totalEmployees,
      'total_pages': totalEmployees == 0
          ? 0
          : (totalEmployees + pageSize - 1) ~/ pageSize,
      'employees': employees,
      'page_totals': totals,
    };
  });

  Future<Map<String, dynamic>> _report(
    Session tx, {
    required String actor,
    required String company,
    required String employee,
    required String from,
    required String to,
  }) async {
    await _actor(tx, actor);
    await _requireEmployeeAccess(
      tx,
      company,
      employee,
      'employee.read_sensitive',
    );
    final employeeRows = await tx.execute(
      Sql.named('''
        SELECT employee_no,branch_id::text FROM hr.employee
        WHERE company_id=CAST(@company AS uuid)
          AND id=CAST(@employee AS uuid) AND archived_at IS NULL
      '''),
      parameters: {'company': company, 'employee': employee},
    );
    if (employeeRows.isEmpty) throw const OperationConflict();
    final employeeBranch = employeeRows.single[1] as String?;
    if (employeeBranch != null) {
      await tx.execute(
        Sql.named("SELECT set_config('hr.attendance_branch_id',@branch,true)"),
        parameters: {'branch': employeeBranch},
      );
    }

    final timelines = await readScheduleTimelines(
      tx,
      cipher,
      company: company,
      employees: [employee],
      from: from,
      to: to,
    );
    final scheduleFor = timelines[employee]!.onDay;
    final nightWindowRows = await tx.execute(
      Sql.named('''
        WITH days AS (
          SELECT generated.work_day::date AS work_day
          FROM generate_series(
            CAST(@from AS date)-1,CAST(@to AS date),interval '1 day'
          ) AS generated(work_day)
        )
        SELECT days.work_day::text,n.effective_from::text,
          n.start_minute,n.end_minute,
          (days.work_day::timestamp + n.start_minute * interval '1 minute')
            AT TIME ZONE 'Asia/Beirut',
          (days.work_day::timestamp +
            CASE WHEN n.end_minute <= n.start_minute
              THEN interval '1 day' ELSE interval '0' END +
            n.end_minute * interval '1 minute') AT TIME ZONE 'Asia/Beirut'
        FROM days
        JOIN LATERAL (
          SELECT effective_from,start_minute,end_minute
          FROM hr.attendance_night_window
          WHERE company_id=CAST(@company AS uuid)
            AND effective_from <= days.work_day
          ORDER BY effective_from DESC LIMIT 1
        ) n ON true
        ORDER BY days.work_day
      '''),
      parameters: {'company': company, 'from': from, 'to': to},
    );
    final nightWindowsByStartDate = <String, Map<String, dynamic>>{
      for (final row in nightWindowRows)
        row[0] as String: {
          'effective_from': row[1],
          'start_time': _minuteLabel(row[2] as int),
          'end_time': _minuteLabel(row[3] as int),
          'starts_at': (row[4] as DateTime).toUtc(),
          'ends_at': (row[5] as DateTime).toUtc(),
        },
    };

    final holidaysByDay = await readScheduleHolidays(
      tx,
      company: company,
      from: from,
      to: to,
      employee: employee,
    );
    final leaveRows = await tx.execute(
      Sql.named('''
        SELECT leave_type,starts_on::text,ends_on::text
        FROM hr.employee_leave
        WHERE company_id=CAST(@company AS uuid)
          AND employee_id=CAST(@employee AS uuid) AND status='approved'
          AND starts_on <= CAST(@to AS date) AND ends_on >= CAST(@from AS date)
        ORDER BY starts_on,ends_on,id LIMIT 200
      '''),
      parameters: {
        'company': company,
        'employee': employee,
        'from': from,
        'to': to,
      },
    );

    final eventRows = await tx.execute(
      Sql.named('''
        SELECT p.id::text,effective.occurred_at,effective.direction,
          (effective.occurred_at AT TIME ZONE 'Asia/Beirut')::date::text,
          to_char(effective.occurred_at AT TIME ZONE 'Asia/Beirut','HH24:MI')
        FROM hr.attendance_punch p
        LEFT JOIN LATERAL (
          SELECT a.employee_id
          FROM hr.attendance_punch_assignment a
          WHERE a.company_id=p.company_id AND a.punch_id=p.id
          ORDER BY a.created_at DESC,a.id DESC LIMIT 1
        ) assignment ON true
        LEFT JOIN LATERAL (
          SELECT c.proposed_at,c.proposed_direction
          FROM hr.attendance_correction c
          JOIN hr.attendance_correction_decision d
            ON d.company_id=c.company_id AND d.correction_id=c.id
          WHERE c.company_id=p.company_id AND c.punch_id=p.id
            AND d.decision='approved'
          ORDER BY d.created_at DESC,d.id DESC LIMIT 1
        ) latest ON true
        CROSS JOIN LATERAL (
          SELECT COALESCE(latest.proposed_at,p.occurred_at) AS occurred_at,
            COALESCE(latest.proposed_direction,p.direction) AS direction
        ) effective
        WHERE p.company_id=CAST(@company AS uuid)
          AND COALESCE(assignment.employee_id,p.employee_id)=CAST(@employee AS uuid)
          AND effective.occurred_at >=
            (CAST(@from AS date)::timestamp AT TIME ZONE 'Asia/Beirut')
          AND effective.occurred_at <
            ((CAST(@to AS date)+2)::timestamp AT TIME ZONE 'Asia/Beirut')
        ORDER BY effective.occurred_at,p.id LIMIT 10001
      '''),
      parameters: {
        'company': company,
        'employee': employee,
        'from': from,
        'to': to,
      },
    );
    if (eventRows.length > 10000) throw const AttendanceReportTooLarge();

    final firstDay = DateTime.parse('${from}T00:00:00Z');
    final lastDay = DateTime.parse('${to}T00:00:00Z');
    final dayKeys = <String>[];
    for (
      var day = firstDay;
      !day.isAfter(lastDay);
      day = day.add(const Duration(days: 1))
    ) {
      dayKeys.add(_dateKey(day));
    }
    final eventsByDay = {for (final day in dayKeys) day: <AttendanceEvent>[]};
    final localTimeByEventId = <String, String>{};
    final rawEvents = eventRows.map((row) {
      final id = row[0] as String;
      localTimeByEventId[id] = row[4] as String;
      return {
        'id': id,
        'at': (row[1] as DateTime).toUtc(),
        'kind': row[2] as String,
        'day': row[3] as String,
      };
    }).toList();

    String? openShiftDay;
    for (final event in rawEvents) {
      final naturalDay = event['day'] as String;
      var assignedDay = naturalDay;
      if (openShiftDay != null &&
          _dateKey(
                DateTime.parse(
                  '${openShiftDay}T00:00:00Z',
                ).add(const Duration(days: 1)),
              ) ==
              naturalDay &&
          scheduleFor(openShiftDay)?['ends_next_day'] == true) {
        assignedDay = openShiftDay;
      }
      if (eventsByDay[assignedDay] case final List<AttendanceEvent> dayEvents) {
        dayEvents.add(
          AttendanceEvent(
            id: event['id'] as String,
            at: event['at'] as DateTime,
            kind: event['kind'] as String,
          ),
        );
      }
      final direction = event['kind'];
      if (direction == 'in' && openShiftDay == null) {
        openShiftDay = assignedDay;
      } else if (direction == 'out') {
        openShiftDay = null;
      }
    }

    final days = <Map<String, dynamic>>[];
    var totalWorked = 0;
    var totalPaidBreak = 0;
    var totalUnpaidBreak = 0;
    var totalLate = 0;
    var totalEarly = 0;
    var totalBefore = 0;
    var totalAfter = 0;
    var totalNightWork = 0;
    var hasNightWindow = false;
    var totalReviewable = 0;
    var totalWeightedOvertimeUnits = 0;
    var hasWeightedOvertime = false;
    var hasUnweightedOvertime = false;
    var totalDayOffWorked = 0;
    var totalCompanyHolidayWorked = 0;
    var totalPublicReferenceHolidayWorked = 0;
    var totalMissing = 0;
    var totalDuplicates = 0;
    var totalInvalid = 0;
    var totalJustifiedAbsences = 0;
    var totalUnjustifiedAbsences = 0;
    var totalRequiredWorkMinutes = 0;
    var totalWorkVarianceMinutes = 0;
    var totalRequiredWorkDays = 0;
    var totalRawWorked = 0;
    var totalRoundingDelta = 0;
    var totalRoundingDays = 0;
    var totalOvertimeCandidate = 0;
    var totalOvertimeBelowMinimumMinutes = 0;
    var totalOvertimeBelowMinimumDays = 0;
    var totalReviewableOvertimeBefore = 0;
    var totalReviewableOvertimeAfter = 0;
    for (final day in dayKeys) {
      final scheduled = scheduleFor(day);
      final holidayEntries = holidaysByDay[day];
      final companyHolidayCandidate =
          holidayEntries?['company_holiday'] as Map<String, dynamic>?;
      final publicHolidayReference =
          holidayEntries?['public_reference'] as Map<String, dynamic>?;
      final referenceNeedsReview =
          publicHolidayReference != null &&
          publicHolidayReference['applicability_status'] != 'applicable';
      final companyHoliday = companyHolidayCandidate != null &&
              companyHolidayCandidate['applicability_status'] == 'applicable'
          ? companyHolidayCandidate
          : null;
      final holiday =
          companyHoliday ??
          (referenceNeedsReview ? null : publicHolidayReference);
      final holidayForDisplay =
          holiday ?? companyHolidayCandidate ?? publicHolidayReference;
      final overrideKind = scheduled?['override_kind'];
      final holidayWorkRequired = holidayRequiresWork(scheduled, holiday);
      final weekday = DateTime.parse('${day}T00:00:00Z').weekday;
      final isWorkday = isScheduledWorkday(scheduled, weekday);
      final startTime = scheduled?['start_time'] as String?;
      final endTime = scheduled?['end_time'] as String?;
      final overnight = scheduled?['ends_next_day'] == true;
      DateTime? startsAt;
      DateTime? endsAt;
      if (isWorkday &&
          (holiday == null || holidayWorkRequired) &&
          startTime != null &&
          endTime != null) {
        final endDay = _dateKey(
          DateTime.parse(
            '${day}T00:00:00Z',
          ).add(Duration(days: overnight ? 1 : 0)),
        );
        final instants = await tx.execute(
          Sql.named('''
            SELECT
              (CAST(@day AS date)+CAST(@start AS time)) AT TIME ZONE 'Asia/Beirut',
              (CAST(@end_day AS date)+CAST(@end AS time)) AT TIME ZONE 'Asia/Beirut'
          '''),
          parameters: {
            'day': day,
            'start': startTime,
            'end_day': endDay,
            'end': endTime,
          },
        );
        startsAt = (instants.single[0] as DateTime).toUtc();
        endsAt = (instants.single[1] as DateTime).toUtc();
      }
      final dayEvents = eventsByDay[day]!;
      final previousDay = _dateKey(
        DateTime.parse('${day}T00:00:00Z').subtract(const Duration(days: 1)),
      );
      final applicableNightWindows = [
        nightWindowsByStartDate[previousDay],
        nightWindowsByStartDate[day],
      ].whereType<Map<String, dynamic>>().toList();
      final paidBreaks = scheduled?['break_policy'] == 'paid';
      final graceMinutes = scheduled?['grace_minutes'] as int? ?? 0;
      final beforeShiftGraceMinutes =
          scheduled?['before_shift_grace_minutes'] as int? ?? 0;
      final afterShiftGraceMinutes =
          scheduled?['after_shift_grace_minutes'] as int? ?? 0;
      final configuredRoundingInterval =
          scheduled?['rounding_interval_minutes'] as int? ?? 0;
      final roundingIntervalMinutes =
          isWorkday && (holiday == null || holidayWorkRequired)
          ? configuredRoundingInterval
          : 0;
      final roundingMode = scheduled?['rounding_mode'] as String? ?? 'nearest';
      final minimumOvertimeMinutes =
          scheduled?['minimum_overtime_minutes'] as int?;
      final minimumOvertimeMinutesForCalculation =
          minimumOvertimeMinutes ?? 0;
      final result = calculateAttendanceDay(
        dayEvents,
        schedule: startsAt == null || endsAt == null
            ? null
            : AttendanceSchedule(
                startsAt: startsAt,
                endsAt: endsAt,
                graceMinutes: graceMinutes,
                beforeShiftGraceMinutes: beforeShiftGraceMinutes,
                afterShiftGraceMinutes: afterShiftGraceMinutes,
              ),
        paidBreaks: paidBreaks,
        nightWindows: [
          for (final window in applicableNightWindows)
            (window['starts_at'] as DateTime, window['ends_at'] as DateTime),
        ],
      );
      final rawWorkedMinutes = result.workedMinutes;
      final workedMinutes = roundWorkedMinutes(
        rawWorkedMinutes,
        roundingIntervalMinutes,
        roundingMode,
      );
      final roundingDeltaMinutes = workedMinutes - rawWorkedMinutes;
      var status = holiday != null && !holidayWorkRequired
          ? 'holiday'
          : holiday != null
          ? 'holiday_workday'
          : scheduled == null
          ? 'no_schedule'
          : !isWorkday
          ? 'day_off'
          : startTime == null || endTime == null
          ? 'flexible'
          : 'scheduled';
      final scheduledRequiredWorkMinutes = scheduled == null
          ? null
          : _scheduleRequiredWorkMinutes(scheduled);
      final expectsAttendance =
          status == 'scheduled' ||
          status == 'flexible' ||
          status == 'holiday_workday' &&
              (overrideKind == 'work' ||
                  (startsAt != null && endsAt != null) ||
                  scheduledRequiredWorkMinutes != null);
      final approvedLeave = leaveRows
          .where(
            (row) =>
                (row[1] as String).compareTo(day) <= 0 &&
                (row[2] as String).compareTo(day) >= 0,
          )
          .firstOrNull;
      String? absenceType;
      if (expectsAttendance && dayEvents.isEmpty) {
        if (approvedLeave != null) {
          status = 'absence_justified';
          absenceType = 'justified';
        } else {
          status = 'absence_unjustified';
          absenceType = 'unjustified';
        }
      }
      var missing = result.missingEventIds.length;
      if (expectsAttendance) {
        if (result.firstIn == null && result.lastOut == null) {
          missing = missing < 2 ? 2 : missing;
        } else if (result.firstIn == null || result.lastOut == null) {
          missing = missing < 1 ? 1 : missing;
        }
      }
      if (absenceType == 'justified' && dayEvents.isEmpty) missing = 0;
      final requiredWorkMinutes =
          isWorkday &&
              (holiday == null || holidayWorkRequired) &&
              absenceType != 'justified'
          ? scheduledRequiredWorkMinutes
          : null;
      final workVarianceMinutes = requiredWorkMinutes == null
          ? null
          : workedMinutes - requiredWorkMinutes;
      final overtimeCandidateMinutes =
          status == 'day_off' ||
              status == 'holiday' ||
              status == 'holiday_workday' &&
                  (startsAt == null || endsAt == null)
          ? rawWorkedMinutes
          : result.reviewableOvertimeBeforeMinutes +
                result.reviewableOvertimeAfterMinutes;
      final overtimeReviewableMinutes = applyOvertimeMinimum(
        overtimeCandidateMinutes,
        minimumOvertimeMinutesForCalculation,
      );
      final overtimeCategory = overtimeDayCategory(
        isApplicableHoliday: holiday != null,
        hasSchedule: scheduled != null,
        isWorkday: isWorkday,
      );
      final overtimeFactors = scheduled?['overtime_multipliers'] as Map?;
      final overtimeFactor = _optionalOvertimeFactorBasisPoints(
        overtimeFactors?[overtimeCategory.key],
      );
      final weightedOvertimeUnits = overtimeFactor == null
          ? null
          : overtimeReviewableMinutes * overtimeFactor;
      final overtimeBelowMinimumMinutes =
          overtimeCandidateMinutes > 0 && overtimeReviewableMinutes == 0
          ? overtimeCandidateMinutes
          : 0;
      final firstInId = result.firstIn == null
          ? null
          : dayEvents
                .where(
                  (event) => event.kind == 'in' && event.at == result.firstIn,
                )
                .firstOrNull
                ?.id;
      final lastOutId = result.lastOut == null
          ? null
          : dayEvents
                .where(
                  (event) => event.kind == 'out' && event.at == result.lastOut,
                )
                .lastOrNull
                ?.id;
      final dayResult = <String, dynamic>{
        'date': day,
        'status': status,
        'schedule_name': scheduled?['name'],
        'schedule_type': scheduled?['type'],
        'rotation_week': scheduled?['rotation_week'],
        'rotation_cycle_weeks': scheduled?['rotation_cycle_weeks'],
        'start_time': startTime,
        'end_time': endTime,
        'schedule_segments': scheduled?['segments'] ?? const [],
        'ends_next_day': overnight,
        'grace_minutes': graceMinutes,
        'before_shift_grace_minutes': beforeShiftGraceMinutes,
        'after_shift_grace_minutes': afterShiftGraceMinutes,
        'scheduled_breaks': scheduled?['breaks'] ?? const [],
        'holiday_name_ar': holidayForDisplay?['name_ar'],
        'holiday_name_en': holidayForDisplay?['name_en'],
        'holiday_name_fr': holidayForDisplay?['name_fr'],
        'holiday_id': holidayForDisplay?['id'],
        'holiday_scope': holidayForDisplay?['holiday_scope'],
        'holiday_source_reference': publicHolidayReference?['source_reference'],
        'holiday_public_source_scope':
            publicHolidayReference?['public_source_scope'],
        'holiday_public_date_status':
            publicHolidayReference?['public_date_status'],
        'holiday_base_applicability_status':
            holidayForDisplay?['base_applicability_status'],
        'holiday_applicability_status':
            holidayForDisplay?['applicability_status'],
        'holiday_applicability_source':
            holidayForDisplay?['applicability_source'],
        'holiday_applicability_rule_id':
            holidayForDisplay?['applicability_rule_id'],
        'holiday_applicability_effective_from':
            holidayForDisplay?['applicability_effective_from'],
        'holiday_branch_id_snapshot':
            holidayForDisplay?['holiday_branch_id_snapshot'],
        'holiday_employment_type_id_at_close':
            holidayForDisplay?['employment_type_id_at_close'],
        'holiday_employment_type_assignment_id_at_close':
            holidayForDisplay?['employment_type_assignment_id_at_close'],
        'holiday_employment_type_effective_from_at_close':
            holidayForDisplay?['employment_type_effective_from_at_close'],
        'holiday_applicable': holidayForDisplay == null
            ? null
            : holidayForDisplay['applicability_status'] == 'applicable',
        'holiday_public_reference_present': publicHolidayReference != null,
        'holiday_work_required': holiday == null ? null : holidayWorkRequired,
        'schedule_override_kind': ?overrideKind,
        'leave_type': absenceType == 'justified' ? approvedLeave![0] : null,
        'absence_type': absenceType,
        'event_count': dayEvents.length,
        'worked_minutes': workedMinutes,
        'worked_minutes_raw': rawWorkedMinutes,
        'rounding_interval_minutes': roundingIntervalMinutes,
        'rounding_mode': roundingMode,
        'rounding_delta_minutes': roundingDeltaMinutes,
        'minimum_overtime_minutes': minimumOvertimeMinutes,
        'required_work_minutes': requiredWorkMinutes,
        'scheduled_work_minutes': scheduledRequiredWorkMinutes,
        'work_variance_minutes': workVarianceMinutes,
        'night_work_minutes': applicableNightWindows.isEmpty
            ? null
            : result.nightWorkMinutes,
        'night_window_start_time': nightWindowsByStartDate[day]?['start_time'],
        'night_window_end_time': nightWindowsByStartDate[day]?['end_time'],
        'night_window_effective_from':
            nightWindowsByStartDate[day]?['effective_from'],
        'break_policy': paidBreaks ? 'paid' : 'unpaid',
        'paid_break_minutes': result.paidBreakMinutes,
        'unpaid_break_minutes': result.unpaidBreakMinutes,
        'late_minutes': result.lateMinutes,
        'left_early_minutes': result.leftEarlyMinutes,
        'overtime_before_minutes': result.overtimeBeforeMinutes,
        'overtime_after_minutes': result.overtimeAfterMinutes,
        'reviewable_overtime_before_minutes':
            result.reviewableOvertimeBeforeMinutes,
        'reviewable_overtime_after_minutes':
            result.reviewableOvertimeAfterMinutes,
        'day_off_work_minutes': status == 'day_off' ? workedMinutes : 0,
        'company_holiday_work_minutes': companyHoliday != null
            ? workedMinutes
            : 0,
        'public_reference_holiday_work_minutes':
            publicHolidayReference?['applicability_status'] == 'applicable'
            ? workedMinutes
            : 0,
        'overtime_candidate_minutes': overtimeCandidateMinutes,
        'overtime_minimum_met': minimumOvertimeMinutes == null
            ? null
            : overtimeReviewableMinutes > 0 ||
                  (minimumOvertimeMinutes == 0 &&
                      overtimeCandidateMinutes == 0),
        'overtime_below_minimum_minutes': overtimeBelowMinimumMinutes,
        'overtime_reviewable_minutes': overtimeReviewableMinutes,
        'overtime_factor_category': overtimeCategory.key,
        'overtime_factor': overtimeFactor == null
            ? null
            : overtimeDecimal(overtimeFactor),
        'weighted_overtime_reviewable_minutes': weightedOvertimeUnits == null
            ? null
            : overtimeDecimal(weightedOvertimeUnits),
        'missing_punches': missing,
        'duplicate_count': result.duplicateEventIds.length,
        'invalid_count': result.invalidEventIds.length,
        'first_in_local': firstInId == null
            ? null
            : localTimeByEventId[firstInId],
        'last_out_local': lastOutId == null
            ? null
            : localTimeByEventId[lastOutId],
      };
      days.add(dayResult);
      totalWorked += workedMinutes;
      totalRawWorked += rawWorkedMinutes;
      totalRoundingDelta += roundingDeltaMinutes;
      if (roundingIntervalMinutes > 0) totalRoundingDays++;
      if (requiredWorkMinutes != null && workVarianceMinutes != null) {
        totalRequiredWorkMinutes += requiredWorkMinutes;
        totalWorkVarianceMinutes += workVarianceMinutes;
        totalRequiredWorkDays++;
      }
      totalPaidBreak += result.paidBreakMinutes;
      totalUnpaidBreak += result.unpaidBreakMinutes;
      totalLate += result.lateMinutes;
      totalEarly += result.leftEarlyMinutes;
      totalBefore += result.overtimeBeforeMinutes;
      totalAfter += result.overtimeAfterMinutes;
      totalReviewableOvertimeBefore += result.reviewableOvertimeBeforeMinutes;
      totalReviewableOvertimeAfter += result.reviewableOvertimeAfterMinutes;
      totalOvertimeCandidate += overtimeCandidateMinutes;
      totalOvertimeBelowMinimumMinutes += overtimeBelowMinimumMinutes;
      if (overtimeBelowMinimumMinutes > 0) totalOvertimeBelowMinimumDays++;
      if (applicableNightWindows.isNotEmpty) {
        totalNightWork += result.nightWorkMinutes;
        hasNightWindow = true;
      }
      totalReviewable += overtimeReviewableMinutes;
      if (weightedOvertimeUnits != null) {
        totalWeightedOvertimeUnits += weightedOvertimeUnits;
      }
      hasWeightedOvertime |=
          overtimeReviewableMinutes > 0 &&
          overtimeFactor != null &&
          overtimeFactor != overtimeFactorScale;
      hasUnweightedOvertime |=
          overtimeReviewableMinutes > 0 && overtimeFactor == null;
      totalDayOffWorked += dayResult['day_off_work_minutes'] as int;
      totalCompanyHolidayWorked +=
          dayResult['company_holiday_work_minutes'] as int;
      totalPublicReferenceHolidayWorked +=
          dayResult['public_reference_holiday_work_minutes'] as int;
      totalMissing += missing;
      totalDuplicates += result.duplicateEventIds.length;
      totalInvalid += result.invalidEventIds.length;
      if (absenceType == 'justified') totalJustifiedAbsences++;
      if (absenceType == 'unjustified') totalUnjustifiedAbsences++;
    }
    return {
      'employee_id': employee,
      'employee_no': employeeRows.single[0],
      'from': from,
      'to': to,
      'timezone': 'Asia/Beirut',
      'days': days,
      'totals': {
        'worked_minutes': totalWorked,
        'worked_minutes_raw': totalRawWorked,
        'rounding_delta_minutes': totalRoundingDelta,
        'rounding_days': totalRoundingDays,
        'required_work_minutes': totalRequiredWorkMinutes,
        'work_variance_minutes': totalWorkVarianceMinutes,
        'required_work_days': totalRequiredWorkDays,
        'paid_break_minutes': totalPaidBreak,
        'unpaid_break_minutes': totalUnpaidBreak,
        'late_minutes': totalLate,
        'left_early_minutes': totalEarly,
        'overtime_before_minutes': totalBefore,
        'overtime_after_minutes': totalAfter,
        'reviewable_overtime_before_minutes': totalReviewableOvertimeBefore,
        'reviewable_overtime_after_minutes': totalReviewableOvertimeAfter,
        'overtime_candidate_minutes': totalOvertimeCandidate,
        'overtime_below_minimum_minutes': totalOvertimeBelowMinimumMinutes,
        'overtime_below_minimum_days': totalOvertimeBelowMinimumDays,
        'night_work_minutes': hasNightWindow ? totalNightWork : null,
        'overtime_reviewable_minutes': totalReviewable,
        'weighted_overtime_reviewable_minutes': hasUnweightedOvertime
            ? null
            : overtimeDecimal(totalWeightedOvertimeUnits),
        'weighted_overtime_available': !hasUnweightedOvertime,
        'has_weighted_overtime': hasWeightedOvertime,
        'day_off_work_minutes': totalDayOffWorked,
        'company_holiday_work_minutes': totalCompanyHolidayWorked,
        'public_reference_holiday_work_minutes':
            totalPublicReferenceHolidayWorked,
        'missing_punches': totalMissing,
        'duplicate_count': totalDuplicates,
        'invalid_count': totalInvalid,
        'justified_absence_days': totalJustifiedAbsences,
        'unjustified_absence_days': totalUnjustifiedAbsences,
      },
    };
  }

  Future<List<Map<String, dynamic>>> overtimeRequests({
    required String actor,
    required String company,
    required String employee,
    required String from,
    required String to,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    await _requireEmployeeAccess(
      tx,
      company,
      employee,
      'employee.read_sensitive',
    );
    final allowed = await tx.execute(
      Sql.named(
        "SELECT hr.attendance_employee_has_access(CAST(@company AS uuid),CAST(@employee AS uuid),'employee.manage')",
      ),
      parameters: {'company': company, 'employee': employee},
    );
    final rows = await tx.execute(
      Sql.named('''
        SELECT r.id::text,r.employee_id::text,e.employee_no,r.work_date::text,
          r.potential_minutes,r.requested_minutes,r.reason_ciphertext,
          r.requested_by::text,r.created_at::text,d.decision,d.approved_minutes,
          d.reason_ciphertext,d.decided_by::text,d.created_at::text,
          e.branch_id::text,d.settlement_method,d.id::text
          ,c.id::text,c.effective_on::text,c.cancelled_at::text
        FROM hr.attendance_overtime_request r
        JOIN hr.employee e ON e.company_id=r.company_id AND e.id=r.employee_id
        LEFT JOIN hr.attendance_overtime_decision d
          ON d.company_id=r.company_id AND d.request_id=r.id
        LEFT JOIN hr.attendance_overtime_decision_cancellation c
          ON c.company_id=d.company_id AND c.decision_id=d.id
        WHERE r.company_id=CAST(@company AS uuid)
          AND r.employee_id=CAST(@employee AS uuid)
          AND r.work_date BETWEEN CAST(@from AS date) AND CAST(@to AS date)
        ORDER BY r.work_date DESC,r.created_at DESC,r.id DESC LIMIT 300
      '''),
      parameters: {
        'company': company,
        'employee': employee,
        'from': from,
        'to': to,
      },
    );
    final result = <Map<String, dynamic>>[];
    for (final row in rows) {
      final id = row[0] as String;
      final requester = row[7] as String;
      final decision = row[9] as String?;
      final reason = await cipher.decrypt(
        row[6] as List<int>,
        company: company,
        employee: 'attendance-overtime-request:$id',
      );
      final decisionReason = row[11] == null
          ? null
          : await cipher.decrypt(
              row[11] as List<int>,
              company: company,
              employee: 'attendance-overtime-decision:$id',
            );
      final factor = _optionalOvertimeFactorBasisPoints(
        reason['overtime_factor'],
      );
      final requestedMinutes = row[5] as int;
      final approvedMinutes = row[10] as int?;
      final storedSettlementMethod = row[15] ??
          decisionReason?['settlement_method'];
      final storedLeaveMinutes = decisionReason?['compensatory_leave_minutes'];
      final isCompensatoryLeave =
          (storedSettlementMethod == 'compensatoryLeave' ||
              storedSettlementMethod == 'compensatory_leave') &&
          approvedMinutes != null && approvedMinutes > 0 &&
          storedLeaveMinutes is int && storedLeaveMinutes == approvedMinutes;
      final isFinancialSettlement =
          (storedSettlementMethod == null ||
              storedSettlementMethod == 'financial' ||
              storedSettlementMethod == 'cash') && storedLeaveMinutes == null;
      final settlementMethod = decision == 'approved'
          ? isCompensatoryLeave
                ? 'compensatory_leave'
                : isFinancialSettlement
                ? 'cash'
                : null
          : null;
      result.add({
        'id': id,
        'employee_id': row[1],
        'employee_no': row[2],
        'branch_id': row[14],
        'work_date': row[3],
        'potential_minutes': row[4],
        'requested_minutes': requestedMinutes,
        'overtime_factor': factor == null ? null : overtimeDecimal(factor),
        'overtime_factor_category': reason['overtime_factor_category'],
        'weighted_requested_minutes': factor == null
            ? null
            : overtimeDecimal(requestedMinutes * factor),
        'reason': reason['reason'],
        'requested_by': requester,
        'created_at': row[8],
        'status': row[17] == null ? decision ?? 'pending' : 'cancelled',
        'decision_id': row[16],
        if (row[17] != null) 'cancellation_id': row[17],
        if (row[18] != null) 'cancellation_effective_on': row[18],
        if (row[19] != null) 'cancelled_at': row[19],
        'approved_minutes': approvedMinutes,
        'weighted_approved_minutes':
            approvedMinutes == null ||
                factor == null ||
                !isFinancialSettlement
            ? null
            : overtimeDecimal(approvedMinutes * factor),
        'decision_reason': decisionReason?['reason'],
        'settlement_method': settlementMethod,
        'compensatory_leave_minutes':
            decision == 'approved' && isCompensatoryLeave
            ? approvedMinutes
            : null,
        'decided_by': row[12],
        'decided_at': row[13],
        'can_decide':
            allowed.single[0] == true && decision == null && requester != actor,
        'can_cancel': allowed.single[0] == true &&
            row[17] == null && decision == 'approved' &&
            storedSettlementMethod == 'compensatory_leave',
        'can_request': false,
      });
    }
    return result;
  });

  Future<Map<String, dynamic>> requestOvertime({
    required String actor,
    required String company,
    required String operation,
    required String employee,
    required String workDate,
    required int requestedMinutes,
    required String reason,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    scopeEmployee: employee,
    scopePermissions: const ['employee.manage', 'employee.read_sensitive'],
    requireActiveBranches: true,
    canonicalInput: jsonEncode([
      'attendance.overtime.request',
      employee,
      workDate,
      requestedMinutes,
      cipher.fingerprint(reason),
    ]),
    mutate: (tx) async {
      await lockAttendanceCompany(tx, company);
      final report = await _report(
        tx,
        actor: actor,
        company: company,
        employee: employee,
        from: workDate,
        to: workDate,
      );
      final day = (report['days'] as List).single as Map<String, dynamic>;
      final potential = day['overtime_reviewable_minutes'] as int;
      if (!{
            'scheduled',
            'holiday_workday',
            'day_off',
            'holiday',
          }.contains(day['status']) ||
          potential < 1 ||
          requestedMinutes < 1 ||
          requestedMinutes > potential) {
        throw const OperationConflict();
      }
      final localStart = await tx.execute(
        Sql.named(
          "SELECT CAST(@day AS date)::timestamp AT TIME ZONE 'Asia/Beirut'",
        ),
        parameters: {'day': workDate},
      );
      await _requireOpenPeriodForEmployee(
        tx,
        company,
        employee,
        localStart.single[0] as DateTime,
      );
      if (day['minimum_overtime_minutes'] is! int) {
        throw const OperationConflict();
      }
      final factorUnits = requiredOvertimeFactorBasisPoints(
        day['overtime_factor'],
      );
      final duplicate = await tx.execute(
        Sql.named('''
          SELECT EXISTS(
            SELECT 1 FROM hr.attendance_overtime_request r
            WHERE r.company_id=CAST(@company AS uuid)
              AND r.employee_id=CAST(@employee AS uuid)
              AND r.work_date=CAST(@day AS date))
        '''),
        parameters: {'company': company, 'employee': employee, 'day': workDate},
      );
      if (duplicate.single[0] == true) throw const OperationConflict();
      final id = _uuidV4();
      final factor = overtimeDecimal(factorUnits);
      final encryptedReason = await cipher.encrypt(
        {
          'reason': reason.trim(),
          'overtime_factor': factor,
          'overtime_factor_category': day['overtime_factor_category'],
        },
        company: company,
        employee: 'attendance-overtime-request:$id',
      );
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.attendance_overtime_request(
            id,company_id,employee_id,work_date,potential_minutes,
            requested_minutes,reason_ciphertext,requested_by)
          VALUES(CAST(@id AS uuid),CAST(@company AS uuid),CAST(@employee AS uuid),
            CAST(@day AS date),@potential,@requested,@reason,CAST(@actor AS uuid))
        '''),
        parameters: {
          'id': id,
          'company': company,
          'employee': employee,
          'day': workDate,
          'potential': potential,
          'requested': requestedMinutes,
          'reason': encryptedReason,
          'actor': actor,
        },
      );
      await _audit(
        tx,
        actor,
        company,
        id,
        'attendance.overtime_requested',
        '$workDate:$requestedMinutes',
      );
      return {
        'id': id,
        'employee_id': employee,
        'work_date': workDate,
        'potential_minutes': potential,
        'requested_minutes': requestedMinutes,
        'overtime_factor': factor,
        'weighted_requested_minutes': overtimeDecimal(
          requestedMinutes * factorUnits,
        ),
        'status': 'pending',
      };
    },
  );

  Future<Map<String, dynamic>> decideOvertime({
    required String actor,
    required String company,
    required String request,
    required String operation,
    required String decision,
    required int? approvedMinutes,
    required String reason,
    String? settlementMethod,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    resolveScopeBranches: (tx) => _resolveOvertimeScope(tx, company, request),
    scopePermissions: const ['employee.manage', 'employee.read_sensitive'],
    requireActiveBranches: true,
    canonicalInput: jsonEncode([
      'attendance.overtime.decide',
      request,
      decision,
      approvedMinutes,
      settlementMethod ?? 'cash',
      cipher.fingerprint(reason),
    ]),
    mutate: (tx) async {
        await tx.execute(
          Sql.named("SELECT set_config('hr.operation_id',@operation,true)"),
          parameters: {'operation': operation},
        );
      await lockAttendanceCompany(tx, company);
      if (decision != 'approved' && decision != 'rejected') {
        throw const FormatException('Invalid overtime decision.');
      }
      final normalizedSettlementMethod = settlementMethod ?? 'cash';
      if (decision == 'approved' &&
          !{'cash', 'compensatory_leave'}.contains(
            normalizedSettlementMethod,
          )) {
        throw const FormatException('Invalid overtime settlement method.');
      }
      if (decision == 'rejected' && settlementMethod != null) {
        throw const FormatException(
          'Rejected overtime cannot have a settlement method.',
        );
      }
      final requests = await tx.execute(
        Sql.named('''
          SELECT employee_id::text,work_date::text,requested_minutes,
            requested_by::text,reason_ciphertext
          FROM hr.attendance_overtime_request
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@request AS uuid)
          FOR UPDATE
        '''),
        parameters: {'company': company, 'request': request},
      );
      if (requests.isEmpty || requests.single[3] == actor) {
        throw const OperationDenied();
      }
      final existing = await tx.execute(
        Sql.named('''
          SELECT id FROM hr.attendance_overtime_decision
          WHERE company_id=CAST(@company AS uuid) AND request_id=CAST(@request AS uuid)
        '''),
        parameters: {'company': company, 'request': request},
      );
      if (existing.isNotEmpty) throw const OperationConflict();
      final employee = requests.single[0] as String;
      final workDate = requests.single[1] as String;
      final requestedMinutes = requests.single[2] as int;
      final localStart = await tx.execute(
        Sql.named(
          "SELECT CAST(@day AS date)::timestamp AT TIME ZONE 'Asia/Beirut'",
        ),
        parameters: {'day': workDate},
      );
      await _requireOpenPeriodForEmployee(
        tx,
        company,
        employee,
        localStart.single[0] as DateTime,
      );
      String? weightedApprovedMinutes;
      CompensatoryLeaveSettlement? settlement;
      if (decision == 'approved') {
        final report = await _report(
          tx,
          actor: actor,
          company: company,
          employee: employee,
          from: workDate,
          to: workDate,
        );
        final day = (report['days'] as List).single as Map<String, dynamic>;
        final currentPotential = day['overtime_reviewable_minutes'] as int;
        if (!{
              'scheduled',
              'holiday_workday',
              'day_off',
              'holiday',
            }.contains(day['status']) ||
            approvedMinutes == null ||
            approvedMinutes < 1 ||
            approvedMinutes > requestedMinutes ||
            approvedMinutes > currentPotential) {
          throw const OperationConflict();
        }
        if (day['minimum_overtime_minutes'] is! int) {
          throw const OperationConflict();
        }
        settlement = const CompensatoryLeavePolicy().settle(
          requestId: request,
          isApproved: true,
          approvedOvertimeMinutes: approvedMinutes,
          choice: normalizedSettlementMethod == 'compensatory_leave'
              ? OvertimeSettlementChoice.compensatoryLeave
              : OvertimeSettlementChoice.financial,
        );
        requiredOvertimeFactorBasisPoints(day['overtime_factor']);
        final requestDetails = await cipher.decrypt(
          requests.single[4] as List<int>,
          company: company,
          employee: 'attendance-overtime-request:$request',
        );
        final factor = requiredOvertimeFactorBasisPoints(
          requestDetails['overtime_factor'],
        );
        if (!settlement.isCompensatoryLeave) {
          weightedApprovedMinutes = overtimeDecimal(approvedMinutes * factor);
        }
      } else if (approvedMinutes != null) {
        throw const FormatException('Rejected overtime cannot have minutes.');
      }
      final id = _uuidV4();
      final encryptedReason = await cipher.encrypt(
        {
          'reason': reason.trim(),
          if (decision == 'approved')
            'settlement_method': settlement!.choice.apiValue,
          if (decision == 'approved' && settlement!.isCompensatoryLeave)
            'compensatory_leave_minutes':
                settlement!.compensatoryLeaveMinutes,
        },
        company: company,
        employee: 'attendance-overtime-decision:$request',
      );
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.attendance_overtime_decision(
            id,company_id,request_id,decision,approved_minutes,settlement_method,
            reason_ciphertext,decided_by)
          VALUES(CAST(@id AS uuid),CAST(@company AS uuid),CAST(@request AS uuid),
            @decision,@minutes,@settlement,@reason,CAST(@actor AS uuid))
        '''),
        parameters: {
          'id': id,
          'company': company,
          'request': request,
          'decision': decision,
          'minutes': approvedMinutes,
          'settlement': decision == 'approved'
              ? normalizedSettlementMethod
              : null,
          'reason': encryptedReason,
          'actor': actor,
        },
      );
      if (decision == 'approved' && settlement!.isCompensatoryLeave) {
        final policy = await tx.execute(
          Sql.named('''
            SELECT version,expiry_mode,expiry_days
            FROM hr.company_compensatory_leave_policy
            WHERE company_id=CAST(@company AS uuid)
              AND effective_from<=CAST(@effective AS date)
            ORDER BY effective_from DESC,version DESC
            LIMIT 1 FOR SHARE
          '''),
          parameters: {'company': company, 'effective': workDate},
        );
        if (policy.isEmpty) throw const OperationConflict();
        final expiryMode = policy.single[1] as String;
        final expiryDays = policy.single[2] as int?;
        if ((expiryMode == 'none' && expiryDays != null) ||
            (expiryMode == 'after_days' &&
                (expiryDays == null || expiryDays < 1))) {
          throw const OperationConflict();
        }
        final entryId = _uuidV4();
        await tx.execute(
          Sql.named('''
            INSERT INTO hr.employee_compensatory_leave_ledger(
              id,company_id,employee_id,event_type,minutes_delta,decision_id,
              request_id,policy_version,effective_on,expires_on,idempotency_key,
              operation_id,created_by)
            VALUES(CAST(@id AS uuid),CAST(@company AS uuid),CAST(@employee AS uuid),
              'credit',@minutes,CAST(@decision AS uuid),CAST(@request AS uuid),
              @policy_version,CAST(@effective AS date),
              CASE WHEN @expiry_mode='after_days'
              THEN CAST(@effective AS date)+CAST(@expiry_days AS int) ELSE NULL END,
              @idempotency,CAST(@operation AS uuid),CAST(@actor AS uuid))
          '''),
          parameters: {
            'id': entryId,
            'company': company,
            'employee': employee,
            'minutes': approvedMinutes,
            'decision': id,
            'request': request,
            'policy_version': policy.single[0],
            'effective': workDate,
            'expiry_mode': expiryMode,
            'expiry_days': expiryDays,
            'idempotency': 'compensatory-leave:v1:$company:$id',
            'operation': operation,
            'actor': actor,
          },
        );
      }
      await _audit(
        tx,
        actor,
        company,
        request,
        'attendance.overtime_decided',
        decision,
      );
      return {
        'id': request,
        'decision_id': id,
        'status': decision,
        'approved_minutes': approvedMinutes,
        'weighted_approved_minutes': weightedApprovedMinutes,
        if (decision == 'approved')
          'settlement_method': normalizedSettlementMethod,
        if (decision == 'approved' &&
            normalizedSettlementMethod == 'compensatory_leave')
          ...{
            'compensatory_leave_minutes': approvedMinutes,
          'compensatory_leave_credit_state': 'posted',
          },
      };
    },
  );

  Future<Map<String, dynamic>> cancelOvertimeDecision({
    required String actor,
    required String company,
    required String request,
    required String operation,
    required String effectiveOn,
    required String reason,
  }) {
    final date = DateTime.tryParse(effectiveOn);
    final normalizedReason = reason.trim();
    if (effectiveOn.length != 10 ||
        date == null ||
        date.toIso8601String().substring(0, 10) != effectiveOn ||
        normalizedReason.isEmpty ||
        normalizedReason.contains('\u0000') ||
        normalizedReason.runes.length > 1000) {
      throw const FormatException('Invalid overtime cancellation details.');
    }
    return operations.apply(
      actor: actor,
      company: company,
      operation: operation,
      permission: 'employee.manage',
      resolveScopeBranches: (tx) => _resolveOvertimeScope(tx, company, request),
      scopePermissions: const ['employee.manage', 'employee.read_sensitive'],
      requireActiveBranches: true,
      canonicalInput: jsonEncode([
        'attendance.overtime.cancel',
        request,
        effectiveOn,
        cipher.fingerprint(normalizedReason),
      ]),
      mutate: (tx) async {
        await tx.execute(
          Sql.named("SELECT set_config('hr.operation_id',@operation,true)"),
          parameters: {'operation': operation},
        );
        await lockAttendanceCompany(tx, company);
        final rows = await tx.execute(
          Sql.named('''
            SELECT r.employee_id::text,r.work_date::text,d.id::text,
              d.decision,d.approved_minutes,d.settlement_method
            FROM hr.attendance_overtime_request r
            JOIN hr.attendance_overtime_decision d
              ON d.company_id=r.company_id AND d.request_id=r.id
            LEFT JOIN hr.attendance_overtime_decision_cancellation c
              ON c.company_id=d.company_id AND c.decision_id=d.id
            WHERE r.company_id=CAST(@company AS uuid)
              AND r.id=CAST(@request AS uuid) AND c.id IS NULL
            FOR UPDATE OF r,d
          '''),
          parameters: {'company': company, 'request': request},
        );
        if (rows.isEmpty ||
            rows.single[3] != 'approved' ||
            rows.single[5] != 'compensatory_leave') {
          throw const OperationConflict();
        }
        final employee = rows.single[0] as String;
        final localStart = await tx.execute(
          Sql.named(
            "SELECT CAST(@day AS date)::timestamp AT TIME ZONE 'Asia/Beirut'",
          ),
          parameters: {'day': effectiveOn},
        );
        await _requireOpenPeriodForEmployee(
          tx,
          company,
          employee,
          localStart.single[0] as DateTime,
        );
        await tx.execute(
          Sql.named('''
            SELECT pg_advisory_xact_lock(hashtextextended(
              CAST(@company AS text)||':'||CAST(@employee AS text)||':compensatory',0))
          '''),
          parameters: {'company': company, 'employee': employee},
        );
        final employeeLock = await tx.execute(
          Sql.named('''
            SELECT id FROM hr.employee
            WHERE company_id=CAST(@company AS uuid)
              AND id=CAST(@employee AS uuid) AND archived_at IS NULL
            FOR UPDATE
          '''),
          parameters: {'company': company, 'employee': employee},
        );
        if (employeeLock.length != 1) throw const OperationConflict();
        final decision = rows.single[2] as String;
        final credits = await tx.execute(
          Sql.named('''
            SELECT id::text,minutes_delta
            FROM hr.employee_compensatory_leave_ledger
            WHERE company_id=CAST(@company AS uuid)
              AND employee_id=CAST(@employee AS uuid)
              AND decision_id=CAST(@decision AS uuid) AND event_type='credit'
            FOR UPDATE
          '''),
          parameters: {
            'company': company,
            'employee': employee,
            'decision': decision,
          },
        );
        if (credits.length != 1) throw const OperationConflict();
        final creditId = credits.single[0] as String;
        final consumption = await tx.execute(
          Sql.named('''
            SELECT 1 FROM hr.employee_compensatory_leave_ledger
            WHERE company_id=CAST(@company AS uuid)
              AND employee_id=CAST(@employee AS uuid)
              AND credit_entry_id=CAST(@credit AS uuid)
              AND event_type='consumption'
            LIMIT 1
          '''),
          parameters: {
            'company': company,
            'employee': employee,
            'credit': creditId,
          },
        );
        if (consumption.isNotEmpty) throw const OperationConflict();
        final reasonCiphertext = await cipher.encrypt(
          {'reason': normalizedReason},
          company: company,
          employee: 'attendance-overtime-decision:$request',
        );
        await tx.execute(
          Sql.named('''
            INSERT INTO hr.attendance_overtime_decision_cancellation(
              id,company_id,decision_id,request_id,employee_id,operation_id,
              idempotency_key,cancelled_by,effective_on,reason_ciphertext)
            VALUES(CAST(@id AS uuid),CAST(@company AS uuid),CAST(@decision AS uuid),
              CAST(@request AS uuid),CAST(@employee AS uuid),
              CAST(@operation AS uuid),@idempotency,CAST(@actor AS uuid),
              CAST(@effective AS date),@reason)
          '''),
          parameters: {
            'id': _uuidV4(),
            'company': company,
            'request': request,
            'decision': decision,
            'employee': employee,
            'effective': effectiveOn,
            'reason': reasonCiphertext,
            'idempotency': 'compensatory-leave-cancel:v1:$company:$decision',
            'operation': operation,
            'actor': actor,
          },
        );
        final balance = await tx.execute(
          Sql.named('''
            SELECT COALESCE(sum(minutes_delta),0)::bigint
            FROM hr.employee_compensatory_leave_ledger
            WHERE company_id=CAST(@company AS uuid)
              AND employee_id=CAST(@employee AS uuid)
              AND credit_entry_id=CAST(@credit AS uuid)
          '''),
          parameters: {
            'company': company,
            'employee': employee,
            'credit': creditId,
          },
        );
        final availableMinutes = balance.single[0] as int;
        if (availableMinutes < 0) throw const OperationConflict();
        if (availableMinutes > 0) {
          await tx.execute(
            Sql.named('''
              INSERT INTO hr.employee_compensatory_leave_ledger(
                company_id,employee_id,event_type,minutes_delta,
                credit_entry_id,reverses_entry_id,effective_on,
                idempotency_key,operation_id,created_by)
              VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),'reversal',
                -@minutes,CAST(@credit AS uuid),CAST(@credit AS uuid),
                CAST(@effective AS date),@idempotency,CAST(@operation AS uuid),
                CAST(@actor AS uuid))
            '''),
            parameters: {
              'company': company,
              'employee': employee,
              'minutes': availableMinutes,
              'decision': decision,
              'request': request,
              'credit': creditId,
              'effective': effectiveOn,
              'idempotency':
                  'compensatory-leave-cancel:v1:$company:$decision',
              'operation': operation,
              'actor': actor,
            },
          );
        }
        await _audit(
          tx,
          actor,
          company,
          request,
          'attendance.overtime_cancelled',
          'decision:$decision',
        );
        return {
          'id': request,
          'decision_id': decision,
          'status': 'cancelled',
          'compensatory_leave_reversed_minutes': availableMinutes,
          'effective_on': effectiveOn,
        };
      },
    );
  }

  Future<Map<String, dynamic>> corrections({
    required String actor,
    required String company,
    String? branch,
    int page = 1,
    int pageSize = 50,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    if (branch == null) {
      await _requireRead(tx, company);
    } else {
      await _requireBranchAccess(tx, company, branch);
    }
    final parameters = {
      'company': company,
      'branch': branch,
      'limit': pageSize,
      'offset': (page - 1) * pageSize,
    };
    final countRows = await tx.execute(
      Sql.named('''
        SELECT count(*)
        FROM hr.attendance_correction c
        JOIN hr.attendance_punch p
          ON p.company_id=c.company_id AND p.id=c.punch_id
        LEFT JOIN LATERAL (
          SELECT a.employee_id FROM hr.attendance_punch_assignment a
          WHERE a.company_id=p.company_id AND a.punch_id=p.id
          ORDER BY a.created_at DESC,a.id DESC LIMIT 1
        ) assignment ON true
        LEFT JOIN hr.employee e ON e.company_id=p.company_id
          AND e.id=COALESCE(assignment.employee_id,p.employee_id)
        LEFT JOIN hr.attendance_device source_device
          ON source_device.company_id=p.company_id AND source_device.id=p.device_id
        WHERE c.company_id=CAST(@company AS uuid)
          AND (CAST(@branch AS uuid) IS NULL OR e.branch_id=CAST(@branch AS uuid)
            OR source_device.branch_id=CAST(@branch AS uuid))
      '''),
      parameters: parameters,
    );
    final total = countRows.single[0] as int;
    final rows = await tx.execute(
      Sql.named('''
        SELECT c.id::text,c.punch_id::text,c.proposed_at,c.proposed_direction,
          c.reason_ciphertext,c.requested_by::text,c.created_at::text,
          COALESCE(assignment.employee_id,p.employee_id)::text,e.employee_no,
          p.occurred_at,p.direction,d.decision,d.reason_ciphertext,
          e.branch_id::text,source_device.branch_id::text,
          hr.attendance_punch_has_access(p.company_id,p.id,'employee.manage')
        FROM hr.attendance_correction c
        JOIN hr.attendance_punch p
          ON p.company_id=c.company_id AND p.id=c.punch_id
        LEFT JOIN LATERAL (
          SELECT a.employee_id FROM hr.attendance_punch_assignment a
          WHERE a.company_id=p.company_id AND a.punch_id=p.id
          ORDER BY a.created_at DESC,a.id DESC LIMIT 1
        ) assignment ON true
        LEFT JOIN hr.employee e
          ON e.company_id=p.company_id
            AND e.id=COALESCE(assignment.employee_id,p.employee_id)
        LEFT JOIN hr.attendance_device source_device
          ON source_device.company_id=p.company_id AND source_device.id=p.device_id
        LEFT JOIN hr.attendance_correction_decision d
          ON d.company_id=c.company_id AND d.correction_id=c.id
        WHERE c.company_id=CAST(@company AS uuid)
          AND (CAST(@branch AS uuid) IS NULL OR e.branch_id=CAST(@branch AS uuid)
            OR source_device.branch_id=CAST(@branch AS uuid))
        ORDER BY c.created_at DESC,c.id DESC LIMIT @limit OFFSET @offset
      '''),
      parameters: parameters,
    );
    final result = <Map<String, dynamic>>[];
    for (final row in rows) {
      final id = row[0] as String;
      final reason = await cipher.decrypt(
        row[4] as List<int>,
        company: company,
        employee: 'attendance-correction:$id',
      );
      final decisionReason = row[12] == null
          ? const <String, dynamic>{}
          : await cipher.decrypt(
              row[12] as List<int>,
              company: company,
              employee: 'attendance-correction-decision:$id',
            );
      result.add({
        'id': id,
        'punch_id': row[1],
        'employee_id': row[7],
        'employee_no': row[8],
        'employee_branch_id': row[13],
        'device_branch_id': row[14],
        'branch_id': row[13] ?? row[14],
        'previous_at': (row[9] as DateTime).toUtc().toIso8601String(),
        'previous_direction': row[10],
        'proposed_at': (row[2] as DateTime).toUtc().toIso8601String(),
        'proposed_direction': row[3],
        'reason': reason['reason'],
        'status': row[11] ?? 'pending',
        'decision_reason': decisionReason['reason'] ?? '',
        'created_at': row[6],
        'can_decide': row[15] == true && row[5] != actor && row[11] == null,
      });
    }
    return {
      'corrections': result,
      'branch_id': branch,
      'page': page,
      'page_size': pageSize,
      'total': total,
      'total_pages': total == 0 ? 0 : (total + pageSize - 1) ~/ pageSize,
    };
  });

  Future<Map<String, dynamic>> requestCorrection({
    required String actor,
    required String company,
    required String punch,
    required String operation,
    required DateTime proposedAt,
    required String proposedDirection,
    required String reason,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    resolveScopeBranches: (tx) => _resolvePunchScope(tx, company, punch),
    scopePermissions: const ['employee.manage', 'employee.read_sensitive'],
    requireActiveBranches: true,
    canonicalInput: jsonEncode([
      'attendance.correction.request',
      punch,
      proposedAt.toUtc().toIso8601String(),
      proposedDirection,
      cipher.fingerprint(reason),
    ]),
    mutate: (tx) async {
      await lockAttendanceCompany(tx, company);
      final rows = await tx.execute(
        Sql.named('''
          SELECT p.occurred_at,p.direction,p.employee_id::text,
            current.proposed_at,current.proposed_direction
          FROM hr.attendance_punch p
          LEFT JOIN LATERAL (
            SELECT c.proposed_at,c.proposed_direction
            FROM hr.attendance_correction c
            JOIN hr.attendance_correction_decision d
              ON d.company_id=c.company_id AND d.correction_id=c.id
            WHERE c.company_id=p.company_id AND c.punch_id=p.id
              AND d.decision='approved'
            ORDER BY d.created_at DESC,d.id DESC LIMIT 1
          ) current ON true
          WHERE p.company_id=CAST(@company AS uuid)
            AND p.id=CAST(@punch AS uuid)
          FOR UPDATE OF p
        '''),
        parameters: {'company': company, 'punch': punch},
      );
      if (rows.isEmpty) throw const OperationConflict();
      final openCorrection = await tx.execute(
        Sql.named('''
          SELECT EXISTS(SELECT 1 FROM hr.attendance_correction c
            LEFT JOIN hr.attendance_correction_decision d
              ON d.company_id=c.company_id AND d.correction_id=c.id
            WHERE c.company_id=CAST(@company AS uuid)
              AND c.punch_id=CAST(@punch AS uuid) AND d.id IS NULL)
        '''),
        parameters: {'company': company, 'punch': punch},
      );
      if (openCorrection.single[0] == true) throw const OperationConflict();
      final oldAt = (rows.single[3] as DateTime?) ?? rows.single[0] as DateTime;
      final oldDirection =
          rows.single[4] as String? ?? rows.single[1] as String;
      final punchBranches = await _resolvePunchScope(tx, company, punch);
      await _requireOpenPeriodsForBranches(
        tx,
        company,
        [rows.single[0] as DateTime, oldAt, proposedAt],
        punchBranches,
      );
      final id = _uuidV4();
      final encryptedReason = await cipher.encrypt(
        {'reason': reason.trim()},
        company: company,
        employee: 'attendance-correction:$id',
      );
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.attendance_correction(
            id,company_id,punch_id,proposed_at,proposed_direction,
            reason_ciphertext,requested_by)
          VALUES(CAST(@id AS uuid),CAST(@company AS uuid),CAST(@punch AS uuid),
            @at,@direction,@reason,CAST(@actor AS uuid))
        '''),
        parameters: {
          'id': id,
          'company': company,
          'punch': punch,
          'at': proposedAt.toUtc(),
          'direction': proposedDirection,
          'reason': encryptedReason,
          'actor': actor,
        },
      );
      await _audit(
        tx,
        actor,
        company,
        id,
        'attendance.correction_requested',
        'timestamp,direction',
      );
      return {
        'id': id,
        'previous_at': oldAt.toUtc().toIso8601String(),
        'previous_direction': oldDirection,
        'proposed_at': proposedAt.toUtc().toIso8601String(),
        'proposed_direction': proposedDirection,
        'status': 'pending',
      };
    },
  );

  Future<Map<String, dynamic>> decideCorrection({
    required String actor,
    required String company,
    required String correction,
    required String operation,
    required String decision,
    required String reason,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    resolveScopeBranches: (tx) =>
        _resolveCorrectionScope(tx, company, correction),
    scopePermissions: const ['employee.manage', 'employee.read_sensitive'],
    requireActiveBranches: true,
    canonicalInput: jsonEncode([
      'attendance.correction.decide',
      correction,
      decision,
      cipher.fingerprint(reason),
    ]),
    mutate: (tx) async {
      await lockAttendanceCompany(tx, company);
      final rows = await tx.execute(
        Sql.named('''
          SELECT c.requested_by::text,c.proposed_at,p.occurred_at,
            c.punch_id::text,current.proposed_at
          FROM hr.attendance_correction c
          JOIN hr.attendance_punch p
            ON p.company_id=c.company_id AND p.id=c.punch_id
          LEFT JOIN LATERAL (
            SELECT c2.proposed_at
            FROM hr.attendance_correction c2
            JOIN hr.attendance_correction_decision d2
              ON d2.company_id=c2.company_id AND d2.correction_id=c2.id
            WHERE c2.company_id=p.company_id AND c2.punch_id=p.id
              AND d2.decision='approved'
            ORDER BY d2.created_at DESC,d2.id DESC LIMIT 1
          ) current ON true
          WHERE c.company_id=CAST(@company AS uuid)
            AND c.id=CAST(@correction AS uuid)
          FOR UPDATE OF c,p
        '''),
        parameters: {'company': company, 'correction': correction},
      );
      if (rows.isEmpty || rows.single[0] == actor) {
        throw const OperationDenied();
      }
      final existing = await tx.execute(
        Sql.named('''
          SELECT id FROM hr.attendance_correction_decision
          WHERE company_id=CAST(@company AS uuid)
            AND correction_id=CAST(@correction AS uuid)
        '''),
        parameters: {'company': company, 'correction': correction},
      );
      if (existing.isNotEmpty) throw const OperationConflict();
      final punchBranches = await _resolvePunchScope(
        tx,
        company,
        rows.single[3] as String,
      );
      final originalAt = rows.single[2] as DateTime;
      final currentAt = (rows.single[4] as DateTime?) ?? originalAt;
      await _requireOpenPeriodsForBranches(
        tx,
        company,
        [originalAt, currentAt, rows.single[1] as DateTime],
        punchBranches,
      );
      final id = _uuidV4();
      final encryptedReason = await cipher.encrypt(
        {'reason': reason.trim()},
        company: company,
        employee: 'attendance-correction-decision:$correction',
      );
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.attendance_correction_decision(
            id,company_id,correction_id,decision,decided_by,reason_ciphertext)
          VALUES(CAST(@id AS uuid),CAST(@company AS uuid),CAST(@correction AS uuid),
            @decision,CAST(@actor AS uuid),@reason)
        '''),
        parameters: {
          'id': id,
          'company': company,
          'correction': correction,
          'decision': decision,
          'actor': actor,
          'reason': encryptedReason,
        },
      );
      await _audit(
        tx,
        actor,
        company,
        correction,
        'attendance.correction_decided',
        decision,
      );
      return {'id': correction, 'status': decision};
    },
  );

  Future<List<Map<String, dynamic>>> periods({
    required String actor,
    required String company,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    await _requireRead(tx, company);
    final rows = await tx.execute(
      Sql.named('''
        SELECT p.id::text,p.starts_on::text,p.ends_on::text,
          COALESCE(latest.event,'open') AS status,
          COALESCE(latest.actor_id::text,p.created_by::text) AS last_actor,
          p.created_at::text
        FROM hr.attendance_period p
        LEFT JOIN LATERAL (
          SELECT event,actor_id FROM hr.attendance_period_event e
          WHERE e.company_id=p.company_id AND e.period_id=p.id
          ORDER BY e.sequence DESC LIMIT 1
        ) latest ON true
        WHERE p.company_id=CAST(@company AS uuid)
        ORDER BY p.starts_on DESC LIMIT 100
      '''),
      parameters: {'company': company},
    );
    final manage = await tx.execute(
      Sql.named(
        "SELECT hr.can_access(CAST(@company AS uuid),'employee.manage')",
      ),
      parameters: {'company': company},
    );
    return rows
        .map(
          (row) => {
            'id': row[0],
            'starts_on': row[1],
            'ends_on': row[2],
            'status': row[3],
            'can_decide':
                manage.single[0] == true &&
                row[3] == 'submitted' &&
                row[4] != actor,
            'created_at': row[5],
          },
        )
        .toList();
  });

  Future<Map<String, dynamic>> createPeriod({
    required String actor,
    required String company,
    required String operation,
    required String startsOn,
    required String endsOn,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    canonicalInput: jsonEncode(['attendance.period.create', startsOn, endsOn]),
    mutate: (tx) async {
      await _requireRead(tx, company);
      await lockAttendanceCompany(tx, company);
      final overlap = await tx.execute(
        Sql.named('''
          SELECT EXISTS(SELECT 1 FROM hr.attendance_period
            WHERE company_id=CAST(@company AS uuid)
              AND starts_on <= CAST(@ends AS date)
              AND ends_on >= CAST(@starts AS date))
        '''),
        parameters: {'company': company, 'starts': startsOn, 'ends': endsOn},
      );
      if (overlap.single[0] == true) throw const OperationConflict();
      final id = _uuidV4();
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.attendance_period(company_id,id,starts_on,ends_on,created_by)
          VALUES(CAST(@company AS uuid),CAST(@id AS uuid),CAST(@starts AS date),
            CAST(@ends AS date),CAST(@actor AS uuid))
        '''),
        parameters: {
          'company': company,
          'id': id,
          'starts': startsOn,
          'ends': endsOn,
          'actor': actor,
        },
      );
      await _audit(
        tx,
        actor,
        company,
        id,
        'attendance.period_created',
        '$startsOn:$endsOn',
      );
      return {
        'id': id,
        'starts_on': startsOn,
        'ends_on': endsOn,
        'status': 'open',
      };
    },
  );

  Future<Map<String, dynamic>> changePeriod({
    required String actor,
    required String company,
    required String period,
    required String operation,
    required String event,
    required String reason,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: event == 'reopened'
        ? 'attendance.period.reopen'
        : 'employee.manage',
    canonicalInput: jsonEncode([
      'attendance.period.event',
      period,
      event,
      cipher.fingerprint(reason),
    ]),
    mutate: (tx) async {
      await _requireRead(tx, company);
      await lockAttendanceCompany(tx, company);
      if (event == 'reopened' && reason.trim().isEmpty) {
        throw const OperationConflict();
      }
      final locked = await tx.execute(
        Sql.named('''
          SELECT starts_on::text,ends_on::text FROM hr.attendance_period
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@period AS uuid)
          FOR UPDATE
        '''),
        parameters: {'company': company, 'period': period},
      );
      if (locked.isEmpty) throw const OperationConflict();
      final periodStarts = locked.single[0] as String;
      final periodEnds = locked.single[1] as String;
      final latest = await tx.execute(
        Sql.named('''
          SELECT event,actor_id::text FROM hr.attendance_period_event
          WHERE company_id=CAST(@company AS uuid) AND period_id=CAST(@period AS uuid)
          ORDER BY sequence DESC LIMIT 1
        '''),
        parameters: {'company': company, 'period': period},
      );
      final status = latest.isEmpty ? 'open' : latest.single[0] as String;
      final previousActor = latest.isEmpty ? null : latest.single[1] as String;
      final valid = switch (event) {
        'submitted' => status == 'open' || status == 'reopened',
        'approved' ||
        'rejected' => status == 'submitted' && previousActor != actor,
        'closed' => status == 'approved',
        'reopened' => status == 'closed' || status == 'rejected',
        _ => false,
      };
      if (!valid) throw const OperationConflict();
      Map<String, Map<String, Map<String, dynamic>>>? holidaySnapshots;
      final snapshotBranches = <String, String?>{};
      if (event == 'closed') {
        final pending = await tx.execute(
          Sql.named('''
          SELECT EXISTS(
              SELECT 1 FROM hr.attendance_correction c
              JOIN hr.attendance_punch p
                ON p.company_id=c.company_id AND p.id=c.punch_id
              JOIN hr.attendance_period ap
                ON ap.company_id=c.company_id AND ap.id=CAST(@period AS uuid)
              LEFT JOIN hr.attendance_correction_decision d
                ON d.company_id=c.company_id AND d.correction_id=c.id
              LEFT JOIN LATERAL (
                SELECT c2.proposed_at
                FROM hr.attendance_correction c2
                JOIN hr.attendance_correction_decision d2
                  ON d2.company_id=c2.company_id AND d2.correction_id=c2.id
                WHERE c2.company_id=p.company_id AND c2.punch_id=p.id
                  AND d2.decision='approved'
                ORDER BY d2.created_at DESC,d2.id DESC LIMIT 1
              ) current ON true
              WHERE c.company_id=CAST(@company AS uuid) AND d.id IS NULL
                AND (
                  (p.occurred_at >= (ap.starts_on::timestamp AT TIME ZONE 'Asia/Beirut')
                    AND p.occurred_at < ((ap.ends_on+1)::timestamp AT TIME ZONE 'Asia/Beirut'))
                  OR (COALESCE(current.proposed_at,p.occurred_at) >=
                    (ap.starts_on::timestamp AT TIME ZONE 'Asia/Beirut')
                    AND COALESCE(current.proposed_at,p.occurred_at) <
                    ((ap.ends_on+1)::timestamp AT TIME ZONE 'Asia/Beirut'))
                  OR (c.proposed_at >= (ap.starts_on::timestamp AT TIME ZONE 'Asia/Beirut')
                    AND c.proposed_at < ((ap.ends_on+1)::timestamp AT TIME ZONE 'Asia/Beirut'))
                ))
            OR EXISTS(
              SELECT 1 FROM hr.attendance_overtime_request r
              JOIN hr.attendance_period ap
                ON ap.company_id=r.company_id AND ap.id=CAST(@period AS uuid)
              WHERE r.company_id=CAST(@company AS uuid)
                AND r.work_date BETWEEN ap.starts_on AND ap.ends_on
                AND NOT EXISTS(
                  SELECT 1 FROM hr.attendance_overtime_decision d
                  WHERE d.company_id=r.company_id AND d.request_id=r.id))
          '''),
          parameters: {'company': company, 'period': period},
        );
        if (pending.single[0] == true) throw const OperationConflict();
        final employeeRows = await tx.execute(
          Sql.named('''
            SELECT id::text,branch_id::text FROM hr.employee
            WHERE company_id=CAST(@company AS uuid)
            ORDER BY id
            FOR UPDATE
          '''),
          parameters: {'company': company},
        );
        final employees = [for (final row in employeeRows) row[0] as String];
        for (final row in employeeRows) {
          snapshotBranches[row[0] as String] = row[1] as String?;
        }
        holidaySnapshots = await readScheduleHolidaysByEmployee(
          tx,
          company: company,
          employees: employees,
          from: periodStarts,
          to: periodEnds,
        );
      }
      final id = _uuidV4();
      final encryptedReason = await cipher.encrypt(
        {'reason': reason.trim()},
        company: company,
        employee: 'attendance-period:$period:$id',
      );
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.attendance_period_event(
            id,company_id,period_id,event,reason_ciphertext,actor_id,
            f26_holiday_snapshot_version)
          VALUES(CAST(@id AS uuid),CAST(@company AS uuid),CAST(@period AS uuid),
            @event,@reason,CAST(@actor AS uuid),CAST(@snapshot_version AS smallint))
        '''),
        parameters: {
          'id': id,
          'company': company,
          'period': period,
          'event': event,
          'reason': encryptedReason,
          'actor': actor,
          'snapshot_version': event == 'closed' ? 1 : null,
        },
      );
      if (holidaySnapshots != null) {
        for (final employeeEntry in holidaySnapshots.entries) {
          final expectedHolidayIds = <String>{};
          for (final dayEntry in employeeEntry.value.entries) {
            for (final holidayValue in dayEntry.value.values) {
              if (holidayValue is Map<String, dynamic>) {
                expectedHolidayIds.add(holidayValue['id'] as String);
              }
            }
          }
          final sortedHolidayIds = expectedHolidayIds.toList()..sort();
          await tx.execute(
            Sql.named('''
              INSERT INTO hr.attendance_period_holiday_snapshot_set(
                company_id,period_id,close_event_id,employee_id,
                branch_id_at_close,expected_row_count,expected_holiday_ids,
                created_by)
              VALUES(CAST(@company AS uuid),CAST(@period AS uuid),
                CAST(@close_event AS uuid),CAST(@employee AS uuid),
                CAST(@branch AS uuid),@expected_count,CAST(@holidays AS uuid[]),
                CAST(@actor AS uuid))
            '''),
            parameters: {
              'company': company,
              'period': period,
              'close_event': id,
              'employee': employeeEntry.key,
              'branch': snapshotBranches[employeeEntry.key],
              'expected_count': sortedHolidayIds.length,
              'holidays': sortedHolidayIds,
              'actor': actor,
            },
          );
          for (final dayEntry in employeeEntry.value.entries) {
            for (final holidayValue in dayEntry.value.values) {
              if (holidayValue is! Map<String, dynamic>) continue;
              await tx.execute(
                Sql.named('''
                  INSERT INTO hr.attendance_period_holiday_snapshot(
                    company_id,period_id,close_event_id,employee_id,holiday_id,
                    holiday_on,branch_id_at_close,base_applicability,
                    applicability,work_required,applicability_source,rule_id,
                    rule_effective_from,employment_type_id_at_close,
                    employment_type_assignment_id_at_close,
                    employment_type_effective_from_at_close,
                    expected_rule_source_count,created_by)
                  VALUES(CAST(@company AS uuid),CAST(@period AS uuid),
                    CAST(@close_event AS uuid),CAST(@employee AS uuid),
                    CAST(@holiday AS uuid),CAST(@holiday_on AS date),
                    CAST(@branch AS uuid),@base,@applicability,@work_required,
                    @source,CAST(@rule AS uuid),CAST(@effective AS date),
                    CAST(@employment_type AS uuid),
                    CAST(@employment_type_assignment AS uuid),
                    CAST(@employment_type_effective AS date),
                    @expected_rule_source_count,
                    CAST(@actor AS uuid))
                '''),
                parameters: {
                  'company': company,
                  'period': period,
                  'close_event': id,
                  'employee': employeeEntry.key,
                  'holiday': holidayValue['id'],
                  'holiday_on': dayEntry.key,
                  'branch': holidayValue['holiday_branch_id_snapshot'],
                  'base': holidayValue['base_applicability_status'],
                  'applicability': holidayValue['applicability_status'],
                  'work_required': holidayValue['work_required'] == true,
                  'source': holidayValue['applicability_source'],
                  'rule': holidayValue['applicability_rule_id'],
                  'effective': holidayValue['applicability_effective_from'],
                  'employment_type':
                      holidayValue['employment_type_id_at_close'],
                  'employment_type_assignment':
                      holidayValue['employment_type_assignment_id_at_close'],
                  'employment_type_effective':
                      holidayValue['employment_type_effective_from_at_close'],
                  'expected_rule_source_count':
                      (holidayValue['applicability_rule_sources'] as List?)?.length ?? 0,
                  'actor': actor,
                },
              );
              final ruleSources =
                  holidayValue['applicability_rule_sources'] as List? ?? const [];
              for (final source in ruleSources) {
                if (source is! Map<String, dynamic>) {
                  throw const OperationConflict();
                }
                await tx.execute(
                  Sql.named('''
                    INSERT INTO hr.attendance_period_holiday_snapshot_rule_source(
                      company_id,close_event_id,employee_id,holiday_id,rule_id,
                      source_kind,effective_from,applicability,
                      employee_group_id,employee_group_assignment_id,
                      membership_effective_from,created_by)
                    VALUES(CAST(@company AS uuid),CAST(@close_event AS uuid),
                      CAST(@employee AS uuid),CAST(@holiday AS uuid),
                      CAST(@rule AS uuid),@source_kind,CAST(@effective AS date),
                      @applicability,CAST(@employee_group AS uuid),
                      CAST(@employee_group_assignment AS uuid),
                      CAST(@membership_effective AS date),CAST(@actor AS uuid))
                  '''),
                  parameters: {
                    'company': company,
                    'close_event': id,
                    'employee': employeeEntry.key,
                    'holiday': holidayValue['id'],
                    'rule': source['rule_id'],
                    'source_kind': source['source_kind'],
                    'effective': source['effective_from'],
                    'applicability': source['applicability'],
                    'employee_group': source['employee_group_id'],
                    'employee_group_assignment':
                        source['employee_group_assignment_id'],
                    'membership_effective':
                        source['membership_effective_from'],
                    'actor': actor,
                  },
                );
              }
            }
          }
        }
      }
      await _audit(
        tx,
        actor,
        company,
        period,
        'attendance.period_event',
        event,
      );
      return {'id': period, 'status': event};
    },
  );

  Future<Map<String, dynamic>> recordManual({
    required String actor,
    required String company,
    required String operation,
    required String employee,
    required DateTime occurredAt,
    required String direction,
    required String reason,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    scopeEmployee: employee,
    scopePermissions: const ['employee.manage', 'employee.read_sensitive'],
    requireActiveBranches: true,
    canonicalInput: jsonEncode([
      'attendance.manual',
      employee,
      occurredAt.toUtc().toIso8601String(),
      direction,
      cipher.fingerprint(reason),
    ]),
    mutate: (tx) async {
      await lockAttendanceCompany(tx, company);
      await _requireOpenPeriodForEmployee(tx, company, employee, occurredAt);
      final id = _uuidV4();
      final payload = await cipher.encrypt(
        {'reason': reason.trim()},
        company: company,
        employee: 'attendance:$id',
      );
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.attendance_punch(
            id,company_id,employee_id,occurred_at,direction,source,
            payload_ciphertext,created_by)
          VALUES(CAST(@id AS uuid),CAST(@company AS uuid),CAST(@employee AS uuid),
            @at,@direction,'manual',@payload,CAST(@actor AS uuid))
        '''),
        parameters: {
          'id': id,
          'company': company,
          'employee': employee,
          'at': occurredAt.toUtc(),
          'direction': direction,
          'payload': payload,
          'actor': actor,
        },
      );
      await _audit(
        tx,
        actor,
        company,
        id,
        'attendance.punch_recorded',
        'manual',
      );
      return {
        'id': id,
        'duplicate': await _isDuplicate(
          tx,
          company,
          employee,
          occurredAt,
          direction,
          id,
        ),
      };
    },
  );

  Future<Map<String, dynamic>> importBatch({
    required String actor,
    required String company,
    required String operation,
    required List<Map<String, dynamic>> records,
    required String source,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    resolveScopeBranches: (tx) =>
        _preflightCompanyImportScope(tx, company, records),
    scopePermissions: const ['employee.manage', 'employee.read_sensitive'],
    canonicalInput: jsonEncode([
      'attendance.import',
      source,
      records
          .map(
            (row) => [
              row['employee_id'],
              row['employee_code'],
              (row['occurred_at'] as DateTime).toUtc().toIso8601String(),
              row['direction'],
              cipher.fingerprint(row['source_key'] as String? ?? ''),
            ],
          )
          .toList(),
    ]),
    mutate: (tx) async {
      await _requireRead(tx, company);
      await lockAttendanceCompany(tx, company);
      var duplicateCount = 0;
      var unmappedCount = 0;
      final ids = <String>[];
      for (final record in records) {
        final employee = record['employee_id'] as String?;
        final occurredAt = record['occurred_at'] as DateTime;
        await _requireOpenPeriod(tx, company, occurredAt);
        final id = _uuidV4();
        final employeeCode = (record['employee_code'] as String? ?? '').trim();
        final payload = await cipher.encrypt(
          {
            'employee_code': employeeCode,
            'source_key': record['source_key'] as String? ?? '',
          },
          company: company,
          employee: 'attendance:$id',
        );
        final duplicate = employee == null
            ? false
            : await _isDuplicate(
                tx,
                company,
                employee,
                occurredAt,
                record['direction'] as String,
              );
        final sourceKey = (record['source_key'] as String? ?? '').trim();
        final sourceFingerprint = sourceKey.isEmpty
            ? null
            : cipher.fingerprint(sourceKey);
        final inserted = await tx.execute(
          Sql.named('''
            INSERT INTO hr.attendance_punch(
              id,company_id,employee_id,occurred_at,direction,source,source_key,
              payload_ciphertext,created_by)
            VALUES(CAST(@id AS uuid),CAST(@company AS uuid),
              CAST(@employee AS uuid),@at,@direction,@source,@source_key,
              @payload,CAST(@actor AS uuid))
            ON CONFLICT(company_id,source,source_key)
              WHERE source_key IS NOT NULL DO NOTHING
            RETURNING id::text
          '''),
          parameters: {
            'id': id,
            'company': company,
            'employee': employee,
            'at': occurredAt.toUtc(),
            'direction': record['direction'],
            'source': source,
            'source_key': sourceFingerprint,
            'payload': payload,
            'actor': actor,
          },
        );
        if (inserted.isEmpty) {
          duplicateCount++;
          continue;
        }
        ids.add(id);
        if (employee == null) {
          unmappedCount++;
        } else if (duplicate) {
          duplicateCount++;
        }
      }
      await _audit(
        tx,
        actor,
        company,
        null,
        'attendance.import_completed',
        '$source:${ids.length}:$duplicateCount:$unmappedCount',
      );
      return {
        'imported': ids.length,
        'duplicates': duplicateCount,
        'unmapped': unmappedCount,
      };
    },
  );

  Future<Map<String, dynamic>> importDeviceBatch({
    required String actor,
    required String company,
    required String device,
    required String operation,
    required String format,
    required List<Map<String, dynamic>> records,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    resolveScopeBranches: (tx) =>
        _resolveDeviceImportScope(tx, company, device, records),
    scopePermissions: const ['employee.manage', 'employee.read_sensitive'],
    requireActiveBranches: true,
    canonicalInput: jsonEncode([
      'attendance.device_import',
      device,
      format,
      records
          .map(
            (row) => [
              cipher.fingerprint(
                '$company:$device:${row['external_user_code']}',
              ),
              (row['occurred_at'] as DateTime).toUtc().toIso8601String(),
              row['direction'],
              cipher.fingerprint('$device:${row['source_key']}'),
            ],
          )
          .toList(),
    ]),
    mutate: (tx) async {
      await lockAttendanceCompany(tx, company);
      final activeDevice = await tx.execute(
        Sql.named('''
          SELECT branch_id::text FROM hr.attendance_device
          WHERE company_id=CAST(@company AS uuid)
            AND id=CAST(@device AS uuid) AND archived_at IS NULL
        '''),
        parameters: {'company': company, 'device': device},
      );
      if (activeDevice.isEmpty) throw const OperationConflict();
      final deviceBranch = activeDevice.single[0] as String?;

      var duplicateCount = 0;
      var unmappedCount = 0;
      final ids = <String>[];
      final seenMovements = <String>{};
      for (final record in records) {
        final externalUserCode = (record['external_user_code'] as String)
            .trim();
        final occurredAt = record['occurred_at'] as DateTime;
        final direction = record['direction'] as String;
        final sourceKey = (record['source_key'] as String? ?? '').trim();
        final mapping = await tx.execute(
          Sql.named('''
            SELECT employee_id::text
            FROM hr.attendance_device_employee_mapping
            WHERE company_id=CAST(@company AS uuid)
              AND device_id=CAST(@device AS uuid)
              AND external_user_fingerprint=@fingerprint
            ORDER BY created_at DESC,id DESC LIMIT 1
          '''),
          parameters: {
            'company': company,
            'device': device,
            'fingerprint': cipher.fingerprintBytes(
              '$company:$device:$externalUserCode',
            ),
          },
        );
        final employee = mapping.isEmpty ? null : mapping.single[0] as String;
        List<String>? periodBranches;
        if (employee == null) {
          periodBranches = deviceBranch == null ? null : [deviceBranch];
        } else {
          final employeeBranchRows = await tx.execute(
            Sql.named('''
              SELECT branch_id::text FROM hr.employee
              WHERE company_id=CAST(@company AS uuid) AND id=CAST(@employee AS uuid)
            '''),
            parameters: {'company': company, 'employee': employee},
          );
          if (employeeBranchRows.isEmpty) throw const OperationConflict();
          final employeeBranch = employeeBranchRows.single[0] as String?;
          periodBranches = deviceBranch == null || employeeBranch == null
              ? null
              : [deviceBranch, employeeBranch];
        }
        await _requireOpenPeriodForBranches(tx, company, occurredAt, periodBranches);
        final movementCode =
            employee ??
            cipher.fingerprint('$company:$device:$externalUserCode');
        final duplicateInBatch = !seenMovements.add(
          '$movementCode:${occurredAt.toUtc().microsecondsSinceEpoch}:$direction',
        );
        final duplicate =
            duplicateInBatch ||
            employee != null &&
                await _isDuplicate(
                  tx,
                  company,
                  employee,
                  occurredAt,
                  direction,
                );
        final id = _uuidV4();
        final payload = await cipher.encrypt(
          {'employee_code': externalUserCode, 'source_key': sourceKey},
          company: company,
          employee: 'attendance:$id',
        );
        final sourceFingerprint = sourceKey.isEmpty
            ? null
            : cipher.fingerprint('$device:$sourceKey');
        final inserted = await tx.execute(
          Sql.named('''
            INSERT INTO hr.attendance_punch(
              id,company_id,employee_id,device_id,occurred_at,direction,source,
              source_key,payload_ciphertext,created_by)
            VALUES(CAST(@id AS uuid),CAST(@company AS uuid),
              CAST(@employee AS uuid),CAST(@device AS uuid),@at,@direction,
              'device',@source_key,@payload,CAST(@actor AS uuid))
            ON CONFLICT(company_id,source,source_key)
              WHERE source_key IS NOT NULL DO NOTHING
            RETURNING id::text
          '''),
          parameters: {
            'id': id,
            'company': company,
            'employee': employee,
            'device': device,
            'at': occurredAt.toUtc(),
            'direction': direction,
            'source_key': sourceFingerprint,
            'payload': payload,
            'actor': actor,
          },
        );
        if (inserted.isEmpty) {
          duplicateCount++;
          continue;
        }
        ids.add(id);
        if (employee == null) unmappedCount++;
        if (duplicate) duplicateCount++;
      }
      await _audit(
        tx,
        actor,
        company,
        device,
        'attendance.device_import_completed',
        '${ids.length}:$duplicateCount:$unmappedCount',
      );
      final logId = _uuidV4();
      final logDetail = await cipher.encrypt(
        {'format': format},
        company: company,
        employee: 'attendance-device-log:$logId',
      );
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.attendance_device_log(
            id,company_id,device_id,operation,outcome,records_seen,
            records_imported,records_duplicates,records_unmapped,error_code,
            detail_ciphertext,actor_id)
          VALUES(CAST(@id AS uuid),CAST(@company AS uuid),
            CAST(@device AS uuid),'manual_import','success',@seen,@imported,
            @duplicates,@unmapped,'',@detail,CAST(@actor AS uuid))
        '''),
        parameters: {
          'id': logId,
          'company': company,
          'device': device,
          'seen': records.length,
          'imported': ids.length,
          'duplicates': duplicateCount,
          'unmapped': unmappedCount,
          'detail': logDetail,
          'actor': actor,
        },
      );
      final sync = await tx.execute(
        Sql.named('''
          UPDATE hr.attendance_device
          SET last_sync_at=now()
          WHERE company_id=CAST(@company AS uuid)
            AND id=CAST(@device AS uuid) AND archived_at IS NULL
          RETURNING last_sync_at::text
        '''),
        parameters: {'company': company, 'device': device},
      );
      if (sync.isEmpty) throw const OperationConflict();
      return {
        'imported': ids.length,
        'duplicates': duplicateCount,
        'unmapped': unmappedCount,
        'device_id': device,
        'last_sync_at': sync.single[0],
      };
    },
  );

  Future<bool> _isDuplicate(
    Session tx,
    String company,
    String employee,
    DateTime at,
    String direction, [
    String? excluding,
  ]) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT EXISTS(SELECT 1 FROM hr.attendance_punch
          WHERE company_id=CAST(@company AS uuid)
            AND employee_id=CAST(@employee AS uuid)
            AND occurred_at=@at AND direction=@direction
            AND (CAST(@excluding AS uuid) IS NULL OR id<>CAST(@excluding AS uuid)))
      '''),
      parameters: {
        'company': company,
        'employee': employee,
        'at': at.toUtc(),
        'direction': direction,
        'excluding': excluding,
      },
    );
    return rows.single[0] == true;
  }

  Future<void> _requireOpenPeriod(
    Session tx,
    String company,
    DateTime at,
  ) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT EXISTS(
          SELECT 1 FROM hr.attendance_period p
          JOIN LATERAL (
            SELECT event FROM hr.attendance_period_event e
            WHERE e.company_id=p.company_id AND e.period_id=p.id
            ORDER BY e.sequence DESC LIMIT 1
          ) latest ON true
          WHERE p.company_id=CAST(@company AS uuid)
            AND p.starts_on <= (@at AT TIME ZONE 'Asia/Beirut')::date
            AND p.ends_on >= (@at AT TIME ZONE 'Asia/Beirut')::date
            AND latest.event='closed')
      '''),
      parameters: {'company': company, 'at': at.toUtc()},
    );
    if (rows.single[0] == true) throw const OperationConflict();
  }

  Future<void> _requireOpenPeriodForEmployee(
    Session tx,
    String company,
    String employee,
    DateTime at,
  ) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT branch_id::text FROM hr.employee
        WHERE company_id=CAST(@company AS uuid) AND id=CAST(@employee AS uuid)
      '''),
      parameters: {'company': company, 'employee': employee},
    );
    if (rows.isEmpty) throw const OperationConflict();
    final branch = rows.single[0] as String?;
    await _requireOpenPeriodForBranches(
      tx,
      company,
      at,
      branch == null ? null : [branch],
    );
  }

  Future<void> _requireOpenPeriodForBranches(
    Session tx,
    String company,
    DateTime at,
    List<String>? branches,
  ) async {
    final normalized = branches == null
        ? null
        : (branches.map((branch) => branch.toLowerCase()).toSet().toList()..sort());
    final rows = await tx.execute(
      Sql.named('''
        SELECT hr.attendance_period_is_open(CAST(@company AS uuid),
          CAST(@branches AS uuid[]),@at)
      '''),
      parameters: {'company': company, 'branches': normalized, 'at': at.toUtc()},
    );
    if (rows.single[0] != true) throw const OperationConflict();
  }

  Future<void> _requireOpenPeriodsForBranches(
    Session tx,
    String company,
    Iterable<DateTime> timestamps,
    List<String>? branches,
  ) async {
    for (final at in timestamps.map((timestamp) => timestamp.toUtc()).toSet()) {
      await _requireOpenPeriodForBranches(tx, company, at, branches);
    }
  }

  Future<void> _requireRead(Session tx, String company) async {
    final rows = await tx.execute(
      Sql.named("""
        SELECT hr.can_access(CAST(@company AS uuid),'employee.read_sensitive')
      """),
      parameters: {'company': company},
    );
    if (rows.single[0] != true) throw const OperationDenied();
  }

  Future<List<String>?> _resolveEmployeeScope(
    Session tx,
    String company,
    String employee,
  ) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT branch_id::text FROM hr.lock_authorized_employee(
          CAST(@company AS uuid),CAST(@employee AS uuid),
          ARRAY['employee.manage','employee.read_sensitive']::text[])
      '''),
      parameters: {'company': company, 'employee': employee},
    );
    if (rows.isEmpty) throw const OperationDenied();
    final branch = rows.single[0] as String?;
    return branch == null ? null : [branch];
  }

  Future<List<String>?> _resolveDeviceScope(
    Session tx,
    String company,
    String device,
  ) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT branch_id::text FROM hr.attendance_device
        WHERE company_id=CAST(@company AS uuid) AND id=CAST(@device AS uuid)
        FOR UPDATE
      '''),
      parameters: {'company': company, 'device': device},
    );
    if (rows.isEmpty) throw const OperationDenied();
    final branch = rows.single[0] as String?;
    return branch == null ? null : [branch];
  }

  Future<List<String>?> _resolveDeviceEmployeeScope(
    Session tx,
    String company,
    String device,
    String employee,
  ) async {
    final deviceRows = await tx.execute(
      Sql.named('''
        SELECT branch_id::text FROM hr.attendance_device
        WHERE company_id=CAST(@company AS uuid) AND id=CAST(@device AS uuid)
          AND archived_at IS NULL FOR UPDATE
      '''),
      parameters: {'company': company, 'device': device},
    );
    if (deviceRows.isEmpty) throw const OperationDenied();
    final employeeRows = await tx.execute(
      Sql.named('''
        SELECT branch_id::text FROM hr.lock_authorized_employee(
          CAST(@company AS uuid),CAST(@employee AS uuid),
          ARRAY['employee.manage','employee.read_sensitive']::text[])
      '''),
      parameters: {'company': company, 'employee': employee},
    );
    if (employeeRows.isEmpty) throw const OperationDenied();
    final deviceBranch = deviceRows.single[0] as String?;
    final employeeBranch = employeeRows.single[0] as String?;
    if (deviceBranch != null) await _requireWriteBranch(tx, company, deviceBranch);
    if (employeeBranch != null) {
      await _requireWriteBranch(tx, company, employeeBranch);
    }
    if (deviceBranch != null && employeeBranch != null &&
        deviceBranch != employeeBranch) {
      final companyAllowed = await tx.execute(
        Sql.named('''
          SELECT hr.can_access(CAST(@company AS uuid),'employee.manage')
            AND hr.can_access(CAST(@company AS uuid),'employee.read_sensitive')
        '''),
        parameters: {'company': company},
      );
      if (companyAllowed.single[0] != true) throw const OperationConflict();
    }
    if (deviceBranch == null || employeeBranch == null) return null;
    return [deviceBranch, employeeBranch];
  }

  Future<List<String>?> _resolvePunchScope(
    Session tx,
    String company,
    String punch,
  ) async {
    final lockedPunch = await tx.execute(
      Sql.named('''
        SELECT id FROM hr.attendance_punch
        WHERE company_id=CAST(@company AS uuid) AND id=CAST(@punch AS uuid)
        FOR UPDATE
      '''),
      parameters: {'company': company, 'punch': punch},
    );
    if (lockedPunch.isEmpty) throw const OperationDenied();
    final rows = await tx.execute(
      Sql.named('''
        SELECT employee_id::text,employee_branch_id::text,device_id::text,
          device_branch_id::text
        FROM hr.attendance_punch_scope(CAST(@company AS uuid),CAST(@punch AS uuid))
      '''),
      parameters: {'company': company, 'punch': punch},
    );
    if (rows.isEmpty) throw const OperationDenied();
    final employee = rows.single[0] as String?;
    String? employeeBranch = rows.single[1] as String?;
    if (employee != null) {
      final locked = await tx.execute(
        Sql.named('''
          SELECT branch_id::text FROM hr.lock_authorized_employee(
            CAST(@company AS uuid),CAST(@employee AS uuid),
            ARRAY['employee.manage','employee.read_sensitive']::text[])
        '''),
        parameters: {'company': company, 'employee': employee},
      );
      if (locked.isEmpty) throw const OperationDenied();
      employeeBranch = locked.single[0] as String?;
    }
    final device = rows.single[2] as String?;
    String? deviceBranch = rows.single[3] as String?;
    if (device != null) {
      final lockedDevice = await tx.execute(
        Sql.named('''
          SELECT branch_id::text FROM hr.attendance_device
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@device AS uuid)
          FOR UPDATE
        '''),
        parameters: {'company': company, 'device': device},
      );
      if (lockedDevice.isEmpty) throw const OperationDenied();
      deviceBranch = lockedDevice.single[0] as String?;
    }
    if (employeeBranch != null) await _requireWriteBranch(tx, company, employeeBranch);
    if (deviceBranch != null) await _requireWriteBranch(tx, company, deviceBranch);
    if (employeeBranch != null && deviceBranch != null &&
        employeeBranch != deviceBranch &&
        !await _hasCompanyAttendanceAccess(tx, company)) {
      throw const OperationConflict();
    }
    if (employee != null && employeeBranch == null) return null;
    if (employeeBranch == null && deviceBranch == null) return null;
    return [if (employeeBranch != null) employeeBranch,
      if (deviceBranch != null) deviceBranch];
  }

  Future<List<String>?> _resolvePunchAssignmentScope(
    Session tx,
    String company,
    String punch,
    String employee,
  ) async {
    final sourceBranches = await _resolvePunchScope(tx, company, punch);
    final targetRows = await tx.execute(
      Sql.named('''
        SELECT branch_id::text FROM hr.lock_authorized_employee(
          CAST(@company AS uuid),CAST(@employee AS uuid),
          ARRAY['employee.manage','employee.read_sensitive']::text[])
      '''),
      parameters: {'company': company, 'employee': employee},
    );
    if (targetRows.isEmpty) throw const OperationDenied();
    final source = await tx.execute(
      Sql.named('''
        SELECT device_branch_id::text FROM hr.attendance_punch_scope(
          CAST(@company AS uuid),CAST(@punch AS uuid))
      '''),
      parameters: {'company': company, 'punch': punch},
    );
    if (source.isEmpty) throw const OperationDenied();
    final deviceBranch = source.single[0] as String?;
    final employeeBranch = targetRows.single[0] as String?;
    if (deviceBranch != null) await _requireWriteBranch(tx, company, deviceBranch);
    if (employeeBranch != null) {
      await _requireWriteBranch(tx, company, employeeBranch);
    }
    if (deviceBranch == null || employeeBranch == null) return null;
    if (deviceBranch != employeeBranch) {
      final companyAllowed = await _hasCompanyAttendanceAccess(tx, company);
      if (!companyAllowed) throw const OperationConflict();
    }
    return [...?sourceBranches, employeeBranch];
  }

  Future<List<String>?> _resolveDeviceImportScope(
    Session tx,
    String company,
    String device,
    List<Map<String, dynamic>> records,
  ) async {
    await lockAttendanceCompany(tx, company);
    final deviceRows = await tx.execute(
      Sql.named('''
        SELECT branch_id::text FROM hr.attendance_device
        WHERE company_id=CAST(@company AS uuid) AND id=CAST(@device AS uuid)
          AND archived_at IS NULL FOR UPDATE
      '''),
      parameters: {'company': company, 'device': device},
    );
    if (deviceRows.isEmpty) throw const OperationDenied();
    final deviceBranch = deviceRows.single[0] as String?;
    final branches = <String>{};
    if (deviceBranch != null) branches.add(deviceBranch);
    var companyOnly = deviceBranch == null;
    for (final record in records) {
      final code = (record['external_user_code'] as String).trim();
      final mapping = await tx.execute(
        Sql.named('''
          SELECT mapped,employee_id::text FROM hr.attendance_device_mapping_target(
            CAST(@company AS uuid),CAST(@device AS uuid),@fingerprint)
        '''),
        parameters: {
          'company': company,
          'device': device,
          'fingerprint': cipher.fingerprintBytes('$company:$device:$code'),
        },
      );
      if (mapping.isEmpty) continue;
      final employee = mapping.single[1] as String?;
      if (employee == null) throw const OperationDenied();
      final employeeRows = await tx.execute(
        Sql.named('''
          SELECT branch_id::text FROM hr.lock_authorized_employee(
            CAST(@company AS uuid),CAST(@employee AS uuid),
            ARRAY['employee.manage','employee.read_sensitive']::text[])
        '''),
        parameters: {'company': company, 'employee': employee},
      );
      if (employeeRows.isEmpty) throw const OperationDenied();
      final employeeBranch = employeeRows.single[0] as String?;
      if (employeeBranch == null || deviceBranch == null) {
        companyOnly = true;
      } else {
        await _requireWriteBranch(tx, company, employeeBranch);
        branches.add(employeeBranch);
        if (employeeBranch != deviceBranch &&
            !await _hasCompanyAttendanceAccess(tx, company)) {
          throw const OperationConflict();
        }
      }
    }
    if (deviceBranch != null) await _requireWriteBranch(tx, company, deviceBranch);
    return companyOnly ? null : branches.toList();
  }

  Future<List<String>?> _preflightCompanyImportScope(
    Session tx,
    String company,
    List<Map<String, dynamic>> records,
  ) async {
    await lockAttendanceCompany(tx, company);
    final checked = <String>{};
    for (final record in records) {
      final employee = record['employee_id'] as String?;
      if (employee == null || !checked.add(employee)) continue;
      final rows = await tx.execute(
        Sql.named('''
          SELECT branch_id::text FROM hr.lock_authorized_employee(
            CAST(@company AS uuid),CAST(@employee AS uuid),
            ARRAY['employee.manage','employee.read_sensitive']::text[])
        '''),
        parameters: {'company': company, 'employee': employee},
      );
      if (rows.isEmpty) throw const OperationDenied();
      final branch = rows.single[0] as String?;
      if (branch != null) {
        final active = await tx.execute(
          Sql.named('''
            SELECT hr.attendance_branch_is_active(CAST(@company AS uuid),
              CAST(@branch AS uuid))
          '''),
          parameters: {'company': company, 'branch': branch},
        );
        if (active.single[0] != true) throw const OperationConflict();
      }
    }
    return null;
  }

  Future<bool> _hasCompanyAttendanceAccess(Session tx, String company) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT hr.can_access(CAST(@company AS uuid),'employee.manage')
          AND hr.can_access(CAST(@company AS uuid),'employee.read_sensitive')
      '''),
      parameters: {'company': company},
    );
    return rows.single[0] == true;
  }

  Future<List<String>?> _resolveCorrectionScope(
    Session tx,
    String company,
    String correction,
  ) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT punch_id::text FROM hr.attendance_correction
        WHERE company_id=CAST(@company AS uuid) AND id=CAST(@correction AS uuid)
        FOR UPDATE
      '''),
      parameters: {'company': company, 'correction': correction},
    );
    if (rows.isEmpty) throw const OperationDenied();
    return _resolvePunchScope(tx, company, rows.single[0] as String);
  }

  Future<List<String>?> _resolveOvertimeScope(
    Session tx,
    String company,
    String request,
  ) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT employee_id::text FROM hr.attendance_overtime_request
        WHERE company_id=CAST(@company AS uuid) AND id=CAST(@request AS uuid)
        FOR UPDATE
      '''),
      parameters: {'company': company, 'request': request},
    );
    if (rows.isEmpty) throw const OperationDenied();
    return _resolveEmployeeScope(tx, company, rows.single[0] as String);
  }

  Future<void> _requireEmployeeAccess(
    Session tx,
    String company,
    String employee,
    String permission,
  ) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT hr.attendance_employee_has_access(CAST(@company AS uuid),
          CAST(@employee AS uuid),@permission)
      '''),
      parameters: {'company': company, 'employee': employee, 'permission': permission},
    );
    if (rows.single[0] != true) throw const OperationDenied();
  }

  Future<String?> _employeeBranch(
    Session tx,
    String company,
    String employee,
  ) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT branch_id::text FROM hr.employee
        WHERE company_id=CAST(@company AS uuid)
          AND id=CAST(@employee AS uuid) AND archived_at IS NULL
      '''),
      parameters: {'company': company, 'employee': employee},
    );
    if (rows.isEmpty) throw const AttendanceResourceNotFound();
    return rows.single[0] as String?;
  }

  Map<String, dynamic> _resolveBranchHolidayRules(
    List<Map<String, dynamic>> rules,
    String branch,
    String baseStatus,
  ) {
    final rule = _latestUnambiguousHolidayRule(
      rules.where(
        (item) =>
            item['kind'] == 'branch_rule' && item['branch_id'] == branch,
      ),
    );
    return {
      'applicability_status':
          baseStatus == 'review_required'
              ? baseStatus
              : rule?['applicability'] ?? baseStatus,
      'applicability_source': rule == null ? 'company' : 'branch',
      'applicability_rule_id': rule?['id'],
      'applicability_effective_from': rule?['effective_from'],
    };
  }

  Map<String, dynamic> _resolveEmploymentTypeHolidayRules(
    List<Map<String, dynamic>> rules,
    String employmentType,
    String baseStatus,
  ) {
    final rule = _latestUnambiguousHolidayRule(
      rules.where(
        (item) =>
            item['kind'] == 'employment_type_rule' &&
            item['employment_type_id'] == employmentType,
      ),
    );
    final applies = rule != null && baseStatus != 'review_required';
    return {
      'applicability_status': applies
          ? rule['applicability']
          : baseStatus,
      'applicability_source': applies ? 'employment_type' : 'company',
      'applicability_rule_id': applies ? rule['id'] : null,
      'applicability_effective_from':
          applies ? rule['effective_from'] : null,
      'employment_type_id_at_close': null,
      'employment_type_assignment_id_at_close': null,
      'employment_type_effective_from_at_close': null,
    };
  }

  Map<String, dynamic> _resolveEmployeeGroupHolidayRules(
    List<Map<String, dynamic>> rules,
    String employeeGroup,
    String baseStatus,
  ) {
    final rule = _latestUnambiguousHolidayRule(
      rules.where(
        (item) =>
            item['kind'] == 'employee_group_rule' &&
            item['employee_group_id'] == employeeGroup,
      ),
    );
    final applies = rule != null && baseStatus != 'review_required';
    return {
      'applicability_status': applies ? rule['applicability'] : baseStatus,
      'applicability_source': applies ? 'employee_group' : 'company',
      'applicability_rule_id': applies ? rule['id'] : null,
      'applicability_effective_from': applies ? rule['effective_from'] : null,
      'employee_group_id_at_close': null,
      'employee_group_assignment_id_at_close': null,
      'employee_group_effective_from_at_close': null,
      'applicability_rule_sources': [
        if (applies)
          {
            'rule_id': rule['id'],
            'source_kind': 'employee_group',
            'employee_group_id': rule['employee_group_id'],
            'effective_from': rule['effective_from'],
            'applicability': rule['applicability'],
          },
      ],
    };
  }

  Map<String, dynamic>? _latestUnambiguousHolidayRule(
    Iterable<Map<String, dynamic>> rules,
  ) {
    final matching = rules.toList(growable: false);
    if (matching.isEmpty) return null;
    String? latestDate;
    for (final rule in matching) {
      final effectiveFrom = rule['effective_from'];
      if (effectiveFrom is! String) throw const OperationConflict();
      if (latestDate == null || effectiveFrom.compareTo(latestDate) > 0) {
        latestDate = effectiveFrom;
      }
    }
    final latest = matching
        .where((rule) => rule['effective_from'] == latestDate)
        .toList(growable: false);
    if (latest.length != 1) throw const OperationConflict();
    return latest.single;
  }

  Map<String, dynamic> _resolvedHolidayFields(
    Map<String, dynamic>? byDate,
    String scope,
    String baseStatus,
  ) {
    final scopeKey = scope == 'company'
        ? 'company_holiday'
        : 'public_reference';
    final holiday = byDate?[scopeKey] as Map<String, dynamic>?;
    return {
      'applicability_status':
          holiday?['applicability_status'] ?? baseStatus,
      'applicability_source':
          holiday?['applicability_source'] ?? 'company',
      'applicability_rule_id': holiday?['applicability_rule_id'],
      'applicability_effective_from':
          holiday?['applicability_effective_from'],
      'employment_type_id_at_close': holiday?['employment_type_id_at_close'],
      'employment_type_assignment_id_at_close':
          holiday?['employment_type_assignment_id_at_close'],
      'employment_type_effective_from_at_close':
          holiday?['employment_type_effective_from_at_close'],
    };
  }

  Future<void> _requireBranchAccess(
    Session tx,
    String company,
    String branch,
  ) async {
    final branchRows = await tx.execute(
      Sql.named('''
        SELECT hr.attendance_branch_is_active(CAST(@company AS uuid),
          CAST(@branch AS uuid))
      '''),
      parameters: {'company': company, 'branch': branch},
    );
    if (branchRows.single[0] != true) throw const OperationConflict();
    final rows = await tx.execute(
      Sql.named('''
        SELECT hr.attendance_branch_read_access(CAST(@company AS uuid),
          CAST(@branch AS uuid))
      '''),
      parameters: {'company': company, 'branch': branch},
    );
    if (rows.single[0] != true) throw const OperationDenied();
  }

  Future<void> _requireWriteBranch(
    Session tx,
    String company,
    String branch,
  ) async {
    final active = await tx.execute(
      Sql.named('''
        SELECT hr.attendance_branch_is_active(CAST(@company AS uuid),
          CAST(@branch AS uuid))
      '''),
      parameters: {'company': company, 'branch': branch},
    );
    if (active.single[0] != true) throw const OperationConflict();
    final rows = await tx.execute(
      Sql.named('''
        SELECT hr.attendance_branch_write_access(CAST(@company AS uuid),
          CAST(@branch AS uuid),'employee.manage')
          AND hr.attendance_branch_write_access(CAST(@company AS uuid),
            CAST(@branch AS uuid),'employee.read_sensitive')
      '''),
      parameters: {'company': company, 'branch': branch},
    );
    if (rows.single[0] != true) throw const OperationDenied();
  }

  Future<void> _actor(Session tx, String actor) async {
    await tx.execute(
      Sql.named("SELECT set_config('hr.actor_id',@actor,true)"),
      parameters: {'actor': actor},
    );
  }

  Future<void> _audit(
    Session tx,
    String actor,
    String company,
    String? resource,
    String action,
    String details,
  ) async {
    await tx.execute(
      Sql.named('''
        INSERT INTO hr.audit_event(company_id,user_id,action,resource_id,details)
        VALUES(CAST(@company AS uuid),CAST(@actor AS uuid),@action,
          CAST(@resource AS uuid),CAST(@details AS jsonb))
      '''),
      parameters: {
        'company': company,
        'actor': actor,
        'action': action,
        'resource': resource,
        'details': jsonEncode({'attendance': details}),
      },
    );
  }

  String _uuidV4() {
    final bytes = randomBytes(16);
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final value = bytes
        .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
        .join();
    return '${value.substring(0, 8)}-${value.substring(8, 12)}-'
        '${value.substring(12, 16)}-${value.substring(16, 20)}-'
        '${value.substring(20)}';
  }
}
