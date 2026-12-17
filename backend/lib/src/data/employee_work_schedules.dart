import 'dart:convert';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import '../application/work_schedule_on_date.dart';
import '../application/work_schedule_overlap.dart';
import '../security/field_cipher.dart';
import '../security/passwords.dart';
import 'attendance_company_lock.dart';
import 'schedule_timeline.dart';
import 'work_schedule_conflicts.dart';

final class ScheduleTouchesClosedAttendance implements Exception {
  const ScheduleTouchesClosedAttendance();
}

final class WorkScheduleNotAssigned implements Exception {
  const WorkScheduleNotAssigned();
}

final class InvalidScheduleHistoryQuery implements Exception {
  const InvalidScheduleHistoryQuery();
}

final class EmployeeWorkSchedules {
  EmployeeWorkSchedules(this.pool, this.cipher)
    : operations = IdempotentOperations(pool);

  final Pool<void> pool;
  final FieldCipher cipher;
  final IdempotentOperations operations;

  Future<Map<String, dynamic>> calendar({
    required String actor,
    required String company,
    required String from,
    required String to,
    required int page,
    required int pageSize,
    String? branch,
  }) => pool.runTx(
    (tx) async {
      await _actor(tx, actor);
      final permissions = await tx.execute(
        Sql.named('''
        SELECT hr.can_access(CAST(@company AS uuid),'employee.read_sensitive'),
          hr.can_access(CAST(@company AS uuid),'branch.read')
          OR hr.can_access(CAST(@company AS uuid),'branch.manage')
      '''),
        parameters: {'company': company},
      );
      if (permissions.single[0] != true ||
          (branch != null && permissions.single[1] != true)) {
        throw const OperationDenied();
      }
      final employees = await tx.execute(
        Sql.named('''
        SELECT e.id::text,e.employee_no,e.hire_date::text,p.payload_ciphertext
        FROM hr.employee e
        LEFT JOIN hr.employee_private p
          ON p.company_id=e.company_id AND p.employee_id=e.id
        WHERE e.company_id=CAST(@company AS uuid) AND e.archived_at IS NULL
          AND (CAST(@branch AS uuid) IS NULL OR e.branch_id=CAST(@branch AS uuid))
        ORDER BY e.employee_no,e.id
        LIMIT @limit OFFSET @offset
      '''),
        parameters: {
          'company': company,
          'branch': branch,
          'limit': pageSize + 1,
          'offset': (page - 1) * pageSize,
        },
      );
      final rows = employees.take(pageSize).toList();
      final first = DateTime.parse('${from}T00:00:00Z');
      final last = DateTime.parse('${to}T00:00:00Z');
      final adjacentFrom = first.isAfter(firstScheduleDate)
          ? first.subtract(scheduleDay)
          : first;
      final adjacentTo = last.isBefore(lastScheduleDate)
          ? last.add(scheduleDay)
          : last;
      final timelines = await readScheduleTimelines(
        tx,
        cipher,
        company: company,
        employees: [for (final row in rows) row[0] as String],
        from: scheduleDateKey(adjacentFrom),
        to: scheduleDateKey(adjacentTo),
      );
      final holidaysByEmployee = await readScheduleHolidaysByEmployee(
        tx,
        company: company,
        employees: [for (final row in rows) row[0] as String],
        from: scheduleDateKey(adjacentFrom),
        to: scheduleDateKey(adjacentTo),
      );
      final days = [
        for (
          var day = first;
          !day.isAfter(last);
          day = day.add(const Duration(days: 1))
        )
          (scheduleDateKey(day), day.weekday),
      ];
      final entries = <Map<String, dynamic>>[];
      for (final row in rows) {
        final employee = row[0] as String;
        final holidays =
            holidaysByEmployee[employee] ?? <String, Map<String, dynamic>>{};
        final hireDate = row[2] as String;
        final timeline = timelines[employee]!;
        final conflicts = <String, List<String>>{};
        for (
          var day = adjacentFrom;
          day.isBefore(adjacentTo);
          day = day.add(scheduleDay)
        ) {
          final earlier = scheduleDateKey(day);
          if (earlier.compareTo(hireDate) < 0) continue;
          final later = scheduleDateKey(day.add(scheduleDay));
          if (overnightShiftOverlaps(
            timeline.onDay(earlier),
            timeline.onDay(later),
            earlierWeekday: day.weekday,
            earlierHoliday: holidays[earlier],
            laterHoliday: holidays[later],
          ).isEmpty) {
            continue;
          }
          if (earlier.compareTo(from) >= 0) {
            (conflicts[earlier] ??= []).add(later);
          }
          if (later.compareTo(to) <= 0) (conflicts[later] ??= []).add(earlier);
        }
        final names = row[3] == null
            ? const <String, dynamic>{}
            : await cipher.decrypt(
                row[3] as List<int>,
                company: company,
                employee: employee,
              );
        entries.add({
          'employee_id': employee,
          'employee_no': row[1],
          'names': {
            for (final language in ['ar', 'en', 'fr'])
              if (names['name_$language'] case final String name)
                language: name,
          },
          'days': [
            for (final (date, weekday) in days)
              {
                ..._plannedDay(
                  date,
                  weekday,
                  hireDate,
                  timeline.onDay(date),
                  holidays[date],
                ),
                'conflicts_with': ?conflicts[date],
              },
          ],
        });
      }
      return {
        'from': from,
        'to': to,
        'page': page,
        'has_more': employees.length > pageSize,
        'days': [
          for (final (date, _) in days)
            {
              'date': date,
              if (holidayForDisplayOnDate(holidays[date])
                  case final Map<String, dynamic> holiday)
                'holiday_names': {
                  for (final language in ['ar', 'en', 'fr'])
                    if (holiday['name_$language'] case final String name)
                      language: name,
                },
            },
        ],
        'employees': entries,
      };
    },
    settings: TransactionSettings(
      isolationLevel: IsolationLevel.repeatableRead,
      accessMode: AccessMode.readOnly,
    ),
  );

  Map<String, dynamic> _plannedDay(
    String date,
    int weekday,
    String hireDate,
    Map<String, dynamic>? schedule,
    Map<String, dynamic>? holiday,
  ) {
    if (date.compareTo(hireDate) < 0) return {'status': 'no_schedule'};
    final companyHoliday = holiday?['company_holiday'];
    if (companyHoliday is Map &&
        companyHoliday['applicability_status'] == 'not_applicable') {
      holiday = Map<String, dynamic>.from(holiday!)..remove('company_holiday');
    }
    holiday = applicableHolidayOnDate(holiday);
    final workday = isScheduledWorkday(schedule, weekday);
    final holidayWork = holidayRequiresWork(schedule, holiday);
    final timed =
        workday &&
        (holiday == null || holidayWork) &&
        schedule?['start_time'] != null &&
        schedule?['end_time'] != null;
    return {
      'status': holiday != null
          ? (holidayWork ? 'holiday_workday' : 'holiday')
          : schedule == null
          ? 'no_schedule'
          : !workday
          ? 'rest'
          : timed
          ? 'scheduled'
          : 'flexible',
      'override_kind': ?schedule?['override_kind'],
      if (workday && (holiday == null || holidayWork)) ...{
        'schedule_name': ?schedule?['name'],
        'schedule_type': ?schedule?['type'],
      },
      if (timed) ...{
        'start_time': schedule!['start_time'],
        'end_time': schedule['end_time'],
        'ends_next_day': schedule['ends_next_day'] == true,
        'segments': ?schedule['segments'],
      },
    };
  }

  Future<Map<String, dynamic>> history({
    required String actor,
    required String company,
    required String employee,
    bool oneDay = false,
    int limit = 100,
    String? cursor,
  }) => pool.runTx((tx) async {
    if (limit < 1 || limit > 100) {
      throw const InvalidScheduleHistoryQuery();
    }
    await _actor(tx, actor);
    final permitted = await tx.execute(
      Sql.named(
        "SELECT hr.employee_has_access(CAST(@company AS uuid),CAST(@employee AS uuid),'employee.read_sensitive')",
      ),
      parameters: {'company': company, 'employee': employee},
    );
    if (permitted.single[0] != true) throw const OperationDenied();
    final decodedCursor = await _decodeHistoryCursor(
      cursor,
      actor: actor,
      company: company,
      employee: employee,
      oneDay: oneDay,
      limit: limit,
    );
    final rows = await tx.execute(
      Sql.named('''
        SELECT id::text,effective_from::text,payload_ciphertext,created_at::text,
          override_kind
        FROM hr.employee_work_schedule_change
        WHERE company_id=CAST(@company AS uuid)
          AND employee_id=CAST(@employee AS uuid)
          AND (override_kind IS NOT NULL)=@one_day
          AND (NOT @has_cursor OR
            (effective_from,created_at,id) <
              (CAST(@cursor_effective_from AS date),
               CAST(@cursor_created_at AS timestamptz),
               CAST(@cursor_id AS uuid)))
        ORDER BY effective_from DESC,created_at DESC,id DESC LIMIT @limit
      '''),
      parameters: {
        'company': company,
        'employee': employee,
        'one_day': oneDay,
        'has_cursor': decodedCursor != null,
        'cursor_effective_from': decodedCursor?['effective_from'],
        'cursor_created_at': decodedCursor?['created_at'],
        'cursor_id': decodedCursor?['id'],
        'limit': limit + 1,
      },
    );
    final hasMore = rows.length > limit;
    final pageRows = rows.take(limit).toList();
    final result = <Map<String, dynamic>>[];
    for (final row in pageRows) {
      result.add({
        'id': row[0],
        'effective_from': row[1],
        ...await cipher.decrypt(
          row[2] as List<int>,
          company: company,
          employee: employee,
        ),
        'created_at': row[3],
        if (row[4] != null) 'override_kind': row[4],
      });
    }
    final nextCursor = hasMore
        ? await _encodeHistoryCursor(
            actor: actor,
            company: company,
            employee: employee,
            oneDay: oneDay,
            limit: limit,
            lastEffectiveFrom: pageRows.last[1] as String,
            lastCreatedAt: pageRows.last[3] as String,
            lastId: pageRows.last[0] as String,
          )
        : null;
    return {'changes': result, 'next_cursor': nextCursor};
  });

  Future<String> _encodeHistoryCursor({
    required String actor,
    required String company,
    required String employee,
    required bool oneDay,
    required int limit,
    required String lastEffectiveFrom,
    required String lastCreatedAt,
    required String lastId,
  }) async {
    final expiresAt = DateTime.now()
        .toUtc()
        .add(const Duration(minutes: 15))
        .millisecondsSinceEpoch;
    final ciphertext = await cipher.encrypt(
      {
        'v': 1,
        'actor': actor.toLowerCase(),
        'company': company.toLowerCase(),
        'employee': employee.toLowerCase(),
        'history_kind': oneDay ? 'one_day' : 'recurring',
        'limit': limit,
        'effective_from': lastEffectiveFrom,
        'created_at': lastCreatedAt,
        'id': lastId,
        'expires_at': expiresAt,
      },
      company: company,
      employee: employee,
    );
    return base64Url.encode(ciphertext).replaceAll('=', '');
  }

  Future<Map<String, dynamic>?> _decodeHistoryCursor(
    String? token, {
    required String actor,
    required String company,
    required String employee,
    required bool oneDay,
    required int limit,
  }) async {
    if (token == null) return null;
    try {
      if (token.isEmpty ||
          token.length > 4096 ||
          !RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(token)) {
        throw const FormatException('Invalid schedule history cursor');
      }
      final decoded = await cipher.decrypt(
        base64Url.decode(base64Url.normalize(token)),
        company: company,
        employee: employee,
      );
      if (decoded.length != 10 ||
          decoded['v'] != 1 ||
          decoded['actor'] != actor.toLowerCase() ||
          decoded['company'] != company.toLowerCase() ||
          decoded['employee'] != employee.toLowerCase() ||
          decoded['history_kind'] != (oneDay ? 'one_day' : 'recurring') ||
          decoded['limit'] != limit ||
          decoded['effective_from'] is! String ||
          decoded['created_at'] is! String ||
          decoded['id'] is! String ||
          decoded['expires_at'] is! int) {
        throw const FormatException('Invalid schedule history cursor');
      }
      final effectiveFrom = decoded['effective_from'] as String;
      final createdAt = decoded['created_at'] as String;
      final id = decoded['id'] as String;
      final expiresAt = decoded['expires_at'] as int;
      if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(effectiveFrom) ||
          DateTime.tryParse(effectiveFrom)?.toIso8601String().substring(0, 10) !=
              effectiveFrom ||
          DateTime.tryParse(createdAt) == null ||
          !RegExp(
            r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
          ).hasMatch(id)) {
        throw const FormatException('Invalid schedule history cursor');
      }
      final now = DateTime.now().toUtc().millisecondsSinceEpoch;
      if (expiresAt <= now ||
          expiresAt >
              now + const Duration(minutes: 15).inMilliseconds + 1000) {
        throw const FormatException('Invalid schedule history cursor');
      }
      return decoded;
    } on Object {
      throw const InvalidScheduleHistoryQuery();
    }
  }

  Future<Map<String, dynamic>> change({
    required String actor,
    required String company,
    required String employee,
    required String operation,
    required int version,
    required String effectiveFrom,
    required Map<String, Object?> schedule,
    String? overrideKind,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    scopeEmployee: employee,
    scopePermissions: ['employee.manage', 'employee.read_sensitive'],
    canonicalInput: jsonEncode([
      'employee.work_schedule.change',
      employee,
      version,
      effectiveFrom,
      cipher.fingerprint(jsonEncode(schedule)),
      ?overrideKind,
    ]),
    mutate: (tx) async {
      final privateAllowed = await tx.execute(
        Sql.named(
          "SELECT hr.employee_has_access(CAST(@company AS uuid),CAST(@employee AS uuid),'employee.read_sensitive')",
        ),
        parameters: {'company': company, 'employee': employee},
      );
      if (privateAllowed.single[0] != true) throw const OperationDenied();
      await lockAttendanceCompany(tx, company);

      final employeeRows = await tx.execute(
        Sql.named('''
          SELECT version,status,hire_date::text FROM hr.employee
          WHERE company_id=CAST(@company AS uuid)
            AND id=CAST(@employee AS uuid)
            AND version=@version AND archived_at IS NULL
          FOR UPDATE
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'version': version,
        },
      );
      if (employeeRows.isEmpty || employeeRows.single[1] != 'active') {
        throw const OperationConflict();
      }
      return _appendChange(
        tx,
        actor: actor,
        company: company,
        employee: employee,
        version: employeeRows.single[0] as int,
        hireDate: employeeRows.single[2] as String,
        effectiveFrom: effectiveFrom,
        schedule: schedule,
        overrideKind: overrideKind,
      );
    },
  );

  Future<Map<String, dynamic>> assignGroup({
    required String actor,
    required String company,
    required String operation,
    required List<String> employees,
    required String effectiveFrom,
    required Map<String, Object?> schedule,
  }) {
    final employeeIds = _validatedGroup(
      employeeIds: employees,
      effectiveFrom: effectiveFrom,
    );
    return operations.apply(
      actor: actor,
      company: company,
      operation: operation,
      permission: 'employee.manage',
      scopePermissions: const ['employee.manage', 'employee.read_sensitive'],
      requireActiveBranches: true,
      resolveScopeBranches: (tx) async {
        await lockAttendanceCompany(tx, company);
        final rows = await _groupEmployeeRows(
          tx,
          company: company,
          employeeIds: employeeIds,
          forUpdate: true,
        );
        _requireEligibleGroup(rows, employeeIds);
        final branches = rows.map((row) => row[4] as String?).toSet();
        if (branches.contains(null)) return null;
        return branches.cast<String>().toList();
      },
      canonicalInput: jsonEncode([
        'employee.work_schedule.assign_group',
        employeeIds,
        effectiveFrom,
        cipher.fingerprint(jsonEncode(schedule)),
      ]),
      mutate: (tx) async {
        // Branch-scoped authorization is handled by operations.apply above.
        // Employees without a branch still require both company permissions.
        final preflight = await _groupEmployeeRows(
          tx,
          company: company,
          employeeIds: employeeIds,
          forUpdate: false,
        );
        _requireEligibleGroup(preflight, employeeIds);
        if (preflight.any((row) => row[4] == null)) {
          final companyAllowed = await tx.execute(
            Sql.named('''
              SELECT hr.can_access(CAST(@company AS uuid),'employee.manage'),
                     hr.can_access(CAST(@company AS uuid),'employee.read_sensitive')
            '''),
            parameters: {'company': company},
          );
          if (companyAllowed.single[0] != true ||
              companyAllowed.single[1] != true) {
            throw const OperationDenied();
          }
        }
        await lockAttendanceCompany(tx, company);
        final employeeRows = await _groupEmployeeRows(
          tx,
          company: company,
          employeeIds: employeeIds,
          forUpdate: true,
        );
        _requireEligibleGroup(employeeRows, employeeIds);

        final changes = <Map<String, dynamic>>[];
        for (final row in employeeRows) {
          if (effectiveFrom.compareTo(row[3] as String) < 0) {
            throw const OperationConflict();
          }
          final change = await _appendChange(
            tx,
            actor: actor,
            company: company,
            employee: row[0] as String,
            version: row[1] as int,
            hireDate: row[3] as String,
            effectiveFrom: effectiveFrom,
            schedule: schedule,
          );
          changes.add({'employee_id': row[0], ...change});
        }
        return {'assigned_count': changes.length, 'changes': changes};
      },
    );
  }

  Future<Map<String, dynamic>> previewGroup({
    required String actor,
    required String company,
    required List<String> employees,
    required String effectiveFrom,
    required Map<String, Object?> schedule,
  }) async {
    final employeeIds = _validatedGroup(
      employeeIds: employees,
      effectiveFrom: effectiveFrom,
    );
    return pool.runTx(
      (tx) async {
        await _actor(tx, actor);
        final employeeRows = await _groupEmployeeRows(
          tx,
          company: company,
          employeeIds: employeeIds,
          forUpdate: false,
        );
        _requireEligibleGroup(employeeRows, employeeIds);
        for (final row in employeeRows) {
          final employee = row[0] as String;
          final branch = row[4] as String?;
          if (branch != null) {
            final activeBranch = await tx.execute(
              Sql.named('''
                SELECT hr.attendance_branch_is_active(
                  CAST(@company AS uuid),CAST(@branch AS uuid))
              '''),
              parameters: {'company': company, 'branch': branch},
            );
            if (activeBranch.single[0] != true) {
              throw const OperationConflict();
            }
          }
          final allowed = await tx.execute(
            Sql.named(branch == null
                ? '''
                  SELECT hr.can_access(CAST(@company AS uuid),'employee.manage'),
                         hr.can_access(CAST(@company AS uuid),'employee.read_sensitive')
                '''
                : '''
                  SELECT hr.employee_has_access(CAST(@company AS uuid),
                    CAST(@employee AS uuid),'employee.manage'),
                    hr.employee_has_access(CAST(@company AS uuid),
                    CAST(@employee AS uuid),'employee.read_sensitive')
                '''),
            parameters: {'company': company, 'employee': employee},
          );
          if (allowed.single[0] != true || allowed.single[1] != true) {
            throw const OperationDenied();
          }
        }

        final conflicts = <Map<String, dynamic>>[];
        for (final row in employeeRows) {
          final employee = row[0] as String;
          final hireDate = row[3] as String;
          if (effectiveFrom.compareTo(hireDate) < 0) {
            throw const OperationConflict();
          }
          final nextRevision = await _requireUnclosedScheduleDates(
            tx,
            company: company,
            employee: employee,
            effectiveFrom: effectiveFrom,
            schedule: schedule,
          );
          final employeeConflicts = await collectNewScheduleConflicts(
            tx,
            cipher,
            company: company,
            employee: employee,
            hireDate: hireDate,
            effectiveFrom: effectiveFrom,
            draft: schedule,
            overrideKind: null,
            nextRevision: nextRevision,
          );
          for (final conflict in employeeConflicts) {
            conflicts.add({
              'employee_id': employee,
              'date': conflict.date,
              'start_time': shiftClockTime(conflict.overlap.start),
              'end_time': shiftClockTime(conflict.overlap.end),
            });
          }
        }
        conflicts.sort((left, right) {
          final byDate = (left['date'] as String).compareTo(
            right['date'] as String,
          );
          return byDate != 0
              ? byDate
              : (left['employee_id'] as String)
                  .compareTo(right['employee_id'] as String);
        });
        return {'eligible_count': employeeRows.length, 'conflicts': conflicts};
      },
      settings: TransactionSettings(
        isolationLevel: IsolationLevel.repeatableRead,
        accessMode: AccessMode.readOnly,
      ),
    );
  }

  List<String> _validatedGroup({
    required List<String> employeeIds,
    required String effectiveFrom,
  }) {
    final ids = employeeIds.map((employee) => employee.toLowerCase()).toList()
      ..sort();
    if (ids.isEmpty ||
        ids.length > 100 ||
        ids.toSet().length != ids.length ||
        ids.any((id) => !RegExp(
          r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
        ).hasMatch(id))) {
      throw const FormatException('Invalid work schedule group');
    }
    final date = DateTime.tryParse(effectiveFrom);
    if (date == null ||
        date.toIso8601String().substring(0, 10) != effectiveFrom ||
        effectiveFrom.compareTo(scheduleDateKey(firstScheduleDate)) < 0 ||
        effectiveFrom.compareTo(scheduleDateKey(lastScheduleDate)) > 0) {
      throw const FormatException('Invalid work schedule effective date');
    }
    return ids;
  }

  Future<List<dynamic>> _groupEmployeeRows(
    Session tx, {
    required String company,
    required List<String> employeeIds,
    required bool forUpdate,
  }) async => tx.execute(
    Sql.named('''
      SELECT e.id::text,e.version,e.status,e.hire_date::text,e.branch_id::text
      FROM hr.employee e
      JOIN jsonb_array_elements_text(CAST(@employees AS jsonb)) chosen(id)
        ON e.id=CAST(chosen.id AS uuid)
      WHERE e.company_id=CAST(@company AS uuid) AND e.archived_at IS NULL
      ORDER BY e.id
      ${forUpdate ? 'FOR UPDATE OF e' : ''}
    '''),
    parameters: {'company': company, 'employees': jsonEncode(employeeIds)},
  );

  void _requireEligibleGroup(
    List<dynamic> rows,
    List<String> employeeIds,
  ) {
    if (rows.length != employeeIds.length ||
        rows.any((row) => row[2] != 'active')) {
      throw const OperationConflict();
    }
  }

  Future<Map<String, dynamic>> swapSchedules({
    required String actor,
    required String company,
    required String operation,
    required List<String> employees,
    required String effectiveFrom,
  }) {
    final employeeIds =
        employees.map((employee) => employee.toLowerCase()).toList()..sort();
    if (employeeIds.length != 2 || employeeIds.toSet().length != 2) {
      throw const FormatException('A schedule swap requires two employees');
    }
    return operations.apply(
      actor: actor,
      company: company,
      operation: operation,
      permission: 'employee.manage',
      canonicalInput: jsonEncode([
        'employee.work_schedule.swap',
        employeeIds,
        effectiveFrom,
      ]),
      mutate: (tx) async {
        final privateAllowed = await tx.execute(
          Sql.named(
            "SELECT hr.can_access(CAST(@company AS uuid),'employee.read_sensitive')",
          ),
          parameters: {'company': company},
        );
        if (privateAllowed.single[0] != true) throw const OperationDenied();
        await lockAttendanceCompany(tx, company);

        final employeeRows = await tx.execute(
          Sql.named('''
            SELECT e.id::text,e.version,e.status,e.hire_date::text
            FROM hr.employee e
            JOIN jsonb_array_elements_text(CAST(@employees AS jsonb)) chosen(id)
              ON e.id=CAST(chosen.id AS uuid)
            WHERE e.company_id=CAST(@company AS uuid)
              AND e.archived_at IS NULL
            ORDER BY e.id
            FOR UPDATE OF e
          '''),
          parameters: {
            'company': company,
            'employees': jsonEncode(employeeIds),
          },
        );
        if (employeeRows.length != 2 ||
            employeeRows.any((row) => row[2] != 'active')) {
          throw const OperationConflict();
        }

        final firstId = employeeRows[0][0] as String;
        final secondId = employeeRows[1][0] as String;
        final firstSchedule = await _recurringScheduleAt(
          tx,
          company: company,
          employee: firstId,
          date: effectiveFrom,
        );
        final secondSchedule = await _recurringScheduleAt(
          tx,
          company: company,
          employee: secondId,
          date: effectiveFrom,
        );
        if (firstSchedule == null || secondSchedule == null) {
          throw const WorkScheduleNotAssigned();
        }

        final changes = <Map<String, dynamic>>[];
        for (var index = 0; index < employeeRows.length; index++) {
          final row = employeeRows[index];
          final employee = row[0] as String;
          final change = await _appendChange(
            tx,
            actor: actor,
            company: company,
            employee: employee,
            version: row[1] as int,
            hireDate: row[3] as String,
            effectiveFrom: effectiveFrom,
            schedule: index == 0 ? secondSchedule : firstSchedule,
          );
          changes.add({'employee_id': employee, ...change});
        }
        return {'swapped_count': changes.length, 'changes': changes};
      },
    );
  }

  Future<Map<String, Object?>?> _recurringScheduleAt(
    Session tx, {
    required String company,
    required String employee,
    required String date,
  }) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT payload_ciphertext
        FROM hr.employee_work_schedule_change
        WHERE company_id=CAST(@company AS uuid)
          AND employee_id=CAST(@employee AS uuid)
          AND override_kind IS NULL
          AND effective_from <= CAST(@date AS date)
        ORDER BY effective_from DESC,created_at DESC,id DESC
        LIMIT 1
      '''),
      parameters: {'company': company, 'employee': employee, 'date': date},
    );
    if (rows.isEmpty) return null;
    final schedule = await cipher.decrypt(
      rows.single[0] as List<int>,
      company: company,
      employee: employee,
    );
    return schedule.map((key, value) => MapEntry(key, value));
  }

  Future<Map<String, dynamic>?> scheduleForShiftRequest({
    required Session transaction,
    required String company,
    required String employee,
    required String date,
  }) async {
    final rows = await transaction.execute(
      Sql.named('''
        SELECT effective_on::text,payload_ciphertext,override_kind
        FROM hr.employee_shift_schedule_history_for_request(
          CAST(@company AS uuid),CAST(@employee AS uuid),CAST(@date AS date))
      '''),
      parameters: {'company': company, 'employee': employee, 'date': date},
    );
    Map<String, dynamic>? regular;
    Map<String, dynamic>? override;
    for (final row in rows) {
      final fields = {
        ...await cipher.decrypt(row[1] as List<int>,
          company: company, employee: employee),
        'effective_from': row[0] as String,
      };
      if (row[2] == null) {
        regular = workScheduleOnDate(fields, date);
      } else {
        override = {...fields, 'override_kind': row[2]};
      }
    }
    return applyScheduleOverride(regular, override);
  }

  Future<Map<String, dynamic>> applyApprovedShiftRequestChange({
    required Session transaction,
    required String actor,
    required String company,
    required String employee,
    required int version,
    required String effectiveOn,
    required Map<String, Object?> schedule,
    required String overrideKind,
  }) async {
    final rows = await transaction.execute(
      Sql.named('''
        SELECT version,status,hire_date::text
        FROM hr.employee WHERE company_id=CAST(@company AS uuid)
          AND id=CAST(@employee AS uuid) AND version=@version
          AND archived_at IS NULL FOR UPDATE
      '''),
      parameters: {
        'company': company,'employee': employee,'version': version,
      },
    );
    if (rows.isEmpty || rows.single[1] != 'active') {
      throw const OperationConflict();
    }
    return _appendChange(
      transaction,
      actor: actor,
      company: company,
      employee: employee,
      version: rows.single[0] as int,
      hireDate: rows.single[2] as String,
      effectiveFrom: effectiveOn,
      schedule: schedule,
      overrideKind: overrideKind,
    );
  }

  Future<Map<String, dynamic>> _appendChange(
    Session tx, {
    required String actor,
    required String company,
    required String employee,
    required int version,
    required String hireDate,
    required String effectiveFrom,
    required Map<String, Object?> schedule,
    String? overrideKind,
  }) async {
    String? nextRevision;
    if (overrideKind == null) {
      nextRevision = await _requireUnclosedScheduleDates(
        tx,
        company: company,
        employee: employee,
        effectiveFrom: effectiveFrom,
        schedule: schedule,
      );
    } else {
      await _requireUnclosedOverride(
        tx,
        company: company,
        employee: employee,
        date: effectiveFrom,
        override: {...schedule, 'override_kind': overrideKind},
      );
    }
    await requireNoNewScheduleConflicts(
      tx,
      cipher,
      company: company,
      employee: employee,
      hireDate: hireDate,
      effectiveFrom: effectiveFrom,
      draft: schedule,
      overrideKind: overrideKind,
      nextRevision: nextRevision,
    );

    final scheduleId = _uuidV4();
    final encrypted = await cipher.encrypt(
      schedule,
      company: company,
      employee: employee,
    );
    final updated = await tx.execute(
      Sql.named('''
        UPDATE hr.employee
        SET version=version+1,updated_at=now()
        WHERE company_id=CAST(@company AS uuid)
          AND id=CAST(@employee AS uuid) AND version=@version
          AND status='active' AND archived_at IS NULL
        RETURNING version
      '''),
      parameters: {
        'company': company,
        'employee': employee,
        'version': version,
      },
    );
    if (updated.isEmpty) throw const OperationConflict();
    final newVersion = updated.single[0] as int;
    await tx.execute(
      Sql.named('''
        INSERT INTO hr.employee_work_schedule_change(
          company_id,employee_id,id,effective_from,payload_ciphertext,created_by,
          override_kind,created_at)
        VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),CAST(@id AS uuid),
          CAST(@effective AS date),@payload,CAST(@actor AS uuid),@override_kind,
          clock_timestamp())
      '''),
      parameters: {
        'company': company,
        'employee': employee,
        'id': scheduleId,
        'effective': effectiveFrom,
        'payload': encrypted,
        'actor': actor,
        'override_kind': overrideKind,
      },
    );
    await tx.execute(
      Sql.named('''
        INSERT INTO hr.employee_history(
          company_id,employee_id,user_id,action,version,changed_fields)
        VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),CAST(@actor AS uuid),
          'employee_schedule_changed',@version,ARRAY['work_schedule'])
      '''),
      parameters: {
        'company': company,
        'actor': actor,
        'employee': employee,
        'version': newVersion,
      },
    );
    await tx.execute(
      Sql.named('''
        INSERT INTO hr.audit_event(company_id,user_id,action,resource_id,details)
        VALUES(CAST(@company AS uuid),CAST(@actor AS uuid),
          'employee.work_schedule_changed',CAST(@employee AS uuid),CAST(@details AS jsonb))
      '''),
      parameters: {
        'company': company,
        'actor': actor,
        'employee': employee,
        'details': jsonEncode({
          'changed_fields': ['work_schedule', 'effective_from'],
          'override_kind': ?overrideKind,
        }),
      },
    );
    return {
      'id': scheduleId,
      'effective_from': effectiveFrom,
      'employee_version': newVersion,
      'override_kind': ?overrideKind,
    };
  }

  Future<String?> _requireUnclosedScheduleDates(
    Session tx, {
    required String company,
    required String employee,
    required String effectiveFrom,
    required Map<String, Object?> schedule,
  }) async {
    final periods = await tx.execute(
      Sql.named('''
        WITH following_change AS (
          SELECT min(effective_from) AS starts_on
          FROM hr.employee_work_schedule_change
          WHERE company_id=CAST(@company AS uuid)
            AND employee_id=CAST(@employee AS uuid)
            AND effective_from > CAST(@effective AS date)
            AND override_kind IS NULL
        ), closed_periods AS (
          SELECT p.starts_on
          FROM hr.attendance_period p
          JOIN LATERAL (
            SELECT event FROM hr.attendance_period_event e
            WHERE e.company_id=p.company_id AND e.period_id=p.id
            ORDER BY e.sequence DESC LIMIT 1
          ) latest ON true
          WHERE p.company_id=CAST(@company AS uuid)
            AND p.ends_on >= CAST(@effective AS date)
            AND latest.event='closed'
        )
        SELECT f.starts_on::text,
          EXISTS(SELECT 1 FROM closed_periods p
                 WHERE f.starts_on IS NULL OR p.starts_on < f.starts_on),
          EXISTS(SELECT 1 FROM closed_periods p WHERE p.starts_on=f.starts_on)
        FROM following_change f
      '''),
      parameters: {
        'company': company,
        'employee': employee,
        'effective': effectiveFrom,
      },
    );
    if (periods.single[1] == true) {
      throw const ScheduleTouchesClosedAttendance();
    }
    final boundary = periods.single[0] as String?;
    if (periods.single[2] != true || boundary == null) return boundary;

    // A shift on the day before a closed period can move its next-day punch.
    final precedingDay = DateTime.parse(
      '${boundary}T00:00:00Z',
    ).subtract(const Duration(days: 1)).toIso8601String().substring(0, 10);
    final (original, override) = await _schedulesOnDate(
      tx,
      company: company,
      employee: employee,
      date: precedingDay,
    );
    if (override?['override_kind'] case 'work' || 'rest') return boundary;
    final replacement = workScheduleOnDate({
      ...schedule,
      'effective_from': effectiveFrom,
    }, precedingDay);
    if (replacement['ends_next_day'] == true ||
        original?['ends_next_day'] == true) {
      throw const ScheduleTouchesClosedAttendance();
    }
    return boundary;
  }

  Future<void> _requireUnclosedOverride(
    Session tx, {
    required String company,
    required String employee,
    required String date,
    required Map<String, dynamic> override,
  }) async {
    final periods = await tx.execute(
      Sql.named('''
        SELECT p.starts_on <= CAST(@date AS date)
        FROM hr.attendance_period p
        JOIN LATERAL (
          SELECT event FROM hr.attendance_period_event e
          WHERE e.company_id=p.company_id AND e.period_id=p.id
          ORDER BY e.sequence DESC LIMIT 1
        ) latest ON true
        WHERE p.company_id=CAST(@company AS uuid) AND latest.event='closed'
          AND p.starts_on <= CAST(@date AS date)+1
          AND p.ends_on >= CAST(@date AS date)
      '''),
      parameters: {'company': company, 'date': date},
    );
    if (periods.isEmpty) return;
    if (periods.any((row) => row[0] == true)) {
      throw const ScheduleTouchesClosedAttendance();
    }
    final (regular, previousOverride) = await _schedulesOnDate(
      tx,
      company: company,
      employee: employee,
      date: date,
    );
    final before = applyScheduleOverride(regular, previousOverride);
    final after = applyScheduleOverride(regular, override);
    if (before?['ends_next_day'] == true || after?['ends_next_day'] == true) {
      throw const ScheduleTouchesClosedAttendance();
    }
  }

  Future<(Map<String, dynamic>?, Map<String, dynamic>?)> _schedulesOnDate(
    Session tx, {
    required String company,
    required String employee,
    required String date,
  }) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT DISTINCT ON ((override_kind IS NOT NULL))
          effective_from::text,payload_ciphertext,override_kind
        FROM hr.employee_work_schedule_change
        WHERE company_id=CAST(@company AS uuid)
          AND employee_id=CAST(@employee AS uuid)
          AND (override_kind IS NULL AND effective_from <= CAST(@date AS date)
               OR override_kind IS NOT NULL AND effective_from = CAST(@date AS date))
        ORDER BY (override_kind IS NOT NULL),effective_from DESC,created_at DESC,id DESC
      '''),
      parameters: {'company': company, 'employee': employee, 'date': date},
    );
    Map<String, dynamic>? regular;
    Map<String, dynamic>? override;
    for (final row in rows) {
      final schedule = {
        ...await cipher.decrypt(
          row[1] as List<int>,
          company: company,
          employee: employee,
        ),
        'effective_from': row[0] as String,
      };
      if (row[2] == null) {
        regular = workScheduleOnDate(schedule, date);
      } else {
        override = {...schedule, 'override_kind': row[2]};
      }
    }
    return (regular, override);
  }

  Future<void> _actor(Session tx, String actor) async {
    await tx.execute(
      Sql.named("SELECT set_config('hr.actor_id',@actor,true)"),
      parameters: {'actor': actor},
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
