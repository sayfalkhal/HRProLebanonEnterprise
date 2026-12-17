import 'dart:convert';
import 'dart:math';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import '../application/leave_balance_configuration.dart';
import '../security/field_cipher.dart';
import 'employee_leave_balance_engine.dart';
import 'leave_consumption_ledger.dart';
import 'schedule_timeline.dart';

final class EmployeeLeaves {
  EmployeeLeaves(this.pool, this.cipher)
    : operations = IdempotentOperations(pool);

  final Pool<void> pool;
  final FieldCipher cipher;
  final IdempotentOperations operations;

  Future<List<Map<String, dynamic>>> list({
    required String actor,
    required String company,
    required String employee,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    await _requireSensitive(tx, company, employee);
    final rows = await tx.execute(
      Sql.named('''
        SELECT id::text,leave_type,starts_on::text,ends_on::text,status,version,
          created_at::text,payload_ciphertext
        FROM hr.employee_leave
        WHERE company_id=CAST(@company AS uuid) AND employee_id=CAST(@employee AS uuid)
        ORDER BY starts_on DESC,created_at DESC LIMIT 200
      '''),
      parameters: {'company': company, 'employee': employee},
    );
    final result = <Map<String, dynamic>>[];
    for (final row in rows) {
      result.add({
        'id': row[0],
        'leave_type': row[1],
        'starts_on': row[2],
        'ends_on': row[3],
        'status': row[4],
        'version': row[5],
        'created_at': row[6],
        'details': await cipher.decrypt(
          row[7] as List<int>,
          company: company,
          employee: employee,
        ),
      });
    }
    return result;
  });

  Future<Map<String, dynamic>> companyQueue({
    required String actor,
    required String company,
    required String status,
    required int page,
    required int pageSize,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    await _requireSensitive(tx, company);
    final permissions = await tx.execute(
      Sql.named(
        "SELECT hr.can_access(CAST(@company AS uuid),'employee.manage')",
      ),
      parameters: {'company': company},
    );
    final canDecide = permissions.single[0] == true;
    final counts = await tx.execute(
      Sql.named('''
        SELECT count(*)::int
        FROM hr.employee_leave
        WHERE company_id=CAST(@company AS uuid)
          AND (@status='all' OR status=@status)
      '''),
      parameters: {'company': company, 'status': status},
    );
    final total = counts.single[0] as int;
    final totalPages = max(1, (total + pageSize - 1) ~/ pageSize);
    final boundedPage = page.clamp(1, totalPages).toInt();
    final rows = await tx.execute(
      Sql.named('''
        SELECT l.id::text,l.employee_id::text,e.employee_no,e.version,l.leave_type,
          l.starts_on::text,l.ends_on::text,l.status,l.version,
          l.created_at::text,l.payload_ciphertext
        FROM hr.employee_leave l
        JOIN hr.employee e ON e.company_id=l.company_id AND e.id=l.employee_id
        WHERE l.company_id=CAST(@company AS uuid)
          AND (@status='all' OR l.status=@status)
        ORDER BY (l.status='pending') DESC,l.created_at DESC,l.id
        LIMIT @limit OFFSET @offset
      '''),
      parameters: {
        'company': company,
        'status': status,
        'limit': pageSize,
        'offset': (boundedPage - 1) * pageSize,
      },
    );
    final requests = <Map<String, dynamic>>[];
    for (final row in rows) {
      final employee = row[1] as String;
      requests.add({
        'id': row[0],
        'employee_id': employee,
        'employee_no': row[2],
        'employee_version': row[3],
        'leave_type': row[4],
        'starts_on': row[5],
        'ends_on': row[6],
        'status': row[7],
        'version': row[8],
        'created_at': row[9],
        'details': await cipher.decrypt(
          row[10] as List<int>,
          company: company,
          employee: employee,
        ),
      });
    }
    return {
      'requests': requests,
      'page': boundedPage,
      'page_size': pageSize,
      'total': total,
      'total_pages': totalPages,
      'can_decide': canDecide,
    };
  });

  Future<Map<String, dynamic>> companyCalendar({
    required String actor,
    required String company,
    required String startsOn,
    required String endsOn,
    required String? day,
    required String status,
    required int page,
    required int pageSize,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    await _requireSensitive(tx, company);
    final dayFilter = day == null
        ? ''
        : 'AND l.starts_on <= CAST(@day AS date) AND l.ends_on >= CAST(@day AS date)';
    final countParameters = <String, Object?>{
      'company': company,
      'starts': startsOn,
      'ends': endsOn,
      'status': status,
    };
    if (day != null) countParameters['day'] = day;
    final counts = await tx.execute(
      Sql.named('''
        SELECT count(*)::int
        FROM hr.employee_leave l
        WHERE l.company_id=CAST(@company AS uuid)
          AND l.status IN ('pending','approved')
          AND (@status='all' OR l.status=@status)
          AND l.starts_on <= CAST(@ends AS date)
          AND l.ends_on >= CAST(@starts AS date)
          $dayFilter
      '''),
      parameters: countParameters,
    );
    final total = counts.single[0] as int;
    final totalPages = max(1, (total + pageSize - 1) ~/ pageSize);
    final boundedPage = page.clamp(1, totalPages).toInt();
    final dailyCounts = await tx.execute(
      Sql.named('''
        SELECT days.day::date::text,
          count(l.id) FILTER (WHERE l.status='pending')::int,
          count(l.id) FILTER (WHERE l.status='approved')::int
        FROM generate_series(
          CAST(@starts AS date),CAST(@ends AS date),interval '1 day'
        ) AS days(day)
        LEFT JOIN hr.employee_leave l ON l.company_id=CAST(@company AS uuid)
          AND l.status IN ('pending','approved')
          AND (@status='all' OR l.status=@status)
          AND l.starts_on <= days.day::date AND l.ends_on >= days.day::date
        GROUP BY days.day
        ORDER BY days.day
      '''),
      parameters: {
        'company': company,
        'starts': startsOn,
        'ends': endsOn,
        'status': status,
      },
    );
    final events = await tx.execute(
      Sql.named('''
        SELECT l.id::text,l.employee_id::text,e.employee_no,l.leave_type,
          l.starts_on::text,l.ends_on::text,l.status,l.version
        FROM hr.employee_leave l
        JOIN hr.employee e ON e.company_id=l.company_id AND e.id=l.employee_id
        WHERE l.company_id=CAST(@company AS uuid)
          AND l.status IN ('pending','approved')
          AND (@status='all' OR l.status=@status)
          AND l.starts_on <= CAST(@ends AS date)
          AND l.ends_on >= CAST(@starts AS date)
          $dayFilter
        ORDER BY l.starts_on,l.ends_on,e.employee_no,l.id
        LIMIT @limit OFFSET @offset
      '''),
      parameters: {
        ...countParameters,
        'limit': pageSize,
        'offset': (boundedPage - 1) * pageSize,
      },
    );
    final holidayRows = await tx.execute(
      Sql.named('''
        SELECT h.id::text,h.holiday_on::text,h.name_ar,h.name_en,h.name_fr,
          h.holiday_scope,h.public_source_scope,h.public_date_status,
          review.applicability
        FROM hr.attendance_company_holiday h
        LEFT JOIN LATERAL (
          SELECT r.applicability
          FROM hr.attendance_holiday_applicability_review r
          WHERE r.company_id=h.company_id AND r.holiday_id=h.id
          ORDER BY r.created_at DESC,r.id DESC LIMIT 1
        ) review ON true
        WHERE h.company_id=CAST(@company AS uuid) AND h.archived_at IS NULL
          AND h.holiday_on BETWEEN CAST(@starts AS date) AND CAST(@ends AS date)
        ORDER BY h.holiday_on,h.holiday_scope,h.id
      '''),
      parameters: {'company': company, 'starts': startsOn, 'ends': endsOn},
    );
    final eventEmployeeIds = events
        .map((row) => row[1] as String)
        .toSet()
        .toList(growable: false);
    final holidayApplicabilityByEmployee = <Map<String, dynamic>>[];
    if (eventEmployeeIds.isNotEmpty && holidayRows.isNotEmpty) {
      final decisionsByEmployee = await readScheduleHolidaysByEmployee(
        tx,
        company: company,
        employees: eventEmployeeIds,
        from: startsOn,
        to: endsOn,
      );
      final visibleHolidayIds = {
        for (final row in holidayRows) row[0] as String,
      };
      for (final employee in eventEmployeeIds) {
        final employeeDecisions = decisionsByEmployee[employee] ?? const {};
        for (final dateEntry in employeeDecisions.entries) {
          for (final holiday in dateEntry.value.values) {
            if (holiday is! Map<String, dynamic> ||
                !visibleHolidayIds.contains(holiday['id'])) {
              continue;
            }
            holidayApplicabilityByEmployee.add({
              'employee_id': employee,
              'holiday_id': holiday['id'],
              'holiday_on': dateEntry.key,
              'holiday_scope': holiday['holiday_scope'],
              'base_applicability': holiday['base_applicability_status'],
              'applicability': holiday['applicability_status'],
              'applicability_source': holiday['applicability_source'],
              'rule_id': holiday['applicability_rule_id'],
              'rule_effective_from':
                  holiday['applicability_effective_from'],
              'branch_id_at_snapshot':
                  holiday['holiday_branch_id_snapshot'],
              'employment_type_id_at_close':
                  holiday['employment_type_id_at_close'],
              'employment_type_assignment_id_at_close':
                  holiday['employment_type_assignment_id_at_close'],
              'employment_type_effective_from_at_close':
                  holiday['employment_type_effective_from_at_close'],
              'work_required': holiday['work_required'],
            });
          }
        }
      }
    }
    return {
      'days': [
        for (final row in dailyCounts)
          {'date': row[0], 'pending': row[1], 'approved': row[2]},
      ],
      'events': [
        for (final row in events)
          {
            'id': row[0],
            'employee_id': row[1],
            'employee_no': row[2],
            'leave_type': row[3],
            'starts_on': row[4],
            'ends_on': row[5],
            'status': row[6],
            'version': row[7],
          },
      ],
      'holidays': [
        for (final row in holidayRows)
          {
            'id': row[0],
            'holiday_on': row[1],
            'name_ar': row[2],
            'name_en': row[3],
            'name_fr': row[4],
            'holiday_scope': row[5],
            'public_source_scope': row[6],
            'public_date_status': row[7],
            'applicability_status': row[5] == 'company'
                ? 'company_policy'
                : row[8] ?? 'review_required',
          },
      ],
      'holiday_applicability_by_employee': holidayApplicabilityByEmployee,
      'page': boundedPage,
      'page_size': pageSize,
      'total': total,
      'total_pages': totalPages,
    };
  });

  Future<List<Map<String, dynamic>>> leavePayPolicies({
    required String actor,
    required String company,
    required String onDate,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    await _requireSensitive(tx, company);
    final rows = await tx.execute(
      Sql.named('''
        SELECT DISTINCT ON (leave_type) leave_type,paid_basis_points,
          unit_basis,units_per_payroll_period,effective_from::text,id::text
        FROM hr.company_leave_pay_policy
        WHERE company_id=CAST(@company AS uuid)
          AND effective_from <= CAST(@on_date AS date)
        ORDER BY leave_type,effective_from DESC,id DESC
      '''),
      parameters: {'company': company, 'on_date': onDate},
    );
    return [
      for (final row in rows)
        {
          'leave_type': row[0],
          'paid_basis_points': row[1],
          'unit_basis': row[2],
          'units_per_payroll_period': row[3],
          'effective_from': row[4],
          'id': row[5],
        },
    ];
  });

  /// Reads the latest explicit compensatory-leave expiry policy effective on
  /// [onDate]. An empty result is deliberately reported as unconfigured.
  Future<Map<String, dynamic>> compensatoryLeavePolicy({
    required String actor,
    required String company,
    required String onDate,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    await _requireSensitive(tx, company);
    final rows = await tx.execute(
      Sql.named('''
        SELECT version,effective_from::text,expiry_mode,expiry_days,
          created_by::text,created_at::text
        FROM hr.company_compensatory_leave_policy
        WHERE company_id=CAST(@company AS uuid)
          AND effective_from<=CAST(@on_date AS date)
        ORDER BY effective_from DESC,version DESC LIMIT 1
      '''),
      parameters: {'company': company, 'on_date': onDate},
    );
    if (rows.isEmpty) return {'configured': false, 'policy': null};
    final row = rows.single;
    return {
      'configured': true,
      'policy': {
        'version': row[0],
        'effective_from': row[1],
        'expiry_mode': row[2],
        'expiry_days': row[3],
        'created_by': row[4],
        'created_at': row[5],
      },
    };
  });

  /// Appends an explicit company expiry policy; no duration is inferred.
  Future<Map<String, dynamic>> setCompensatoryLeavePolicy({
    required String actor,
    required String company,
    required String operation,
    required String effectiveFrom,
    required String expiryMode,
    required int? expiryDays,
  }) {
    final date = DateTime.tryParse(effectiveFrom);
    if (effectiveFrom.length != 10 ||
        date == null ||
        date.toIso8601String().substring(0, 10) != effectiveFrom ||
        !{'none', 'after_days'}.contains(expiryMode) ||
        (expiryMode == 'none' && expiryDays != null) ||
        (expiryMode == 'after_days' &&
            (expiryDays == null || expiryDays < 1 || expiryDays > 36500))) {
      throw const LeaveBalanceConfiguration();
    }
    return operations.apply(
      actor: actor,
      company: company,
      operation: operation,
      permission: 'employee.manage',
      scopePermissions: const ['employee.manage', 'employee.read_sensitive'],
      canonicalInput: jsonEncode([
        'company.compensatory_leave.policy.create',
        effectiveFrom,
        expiryMode,
        expiryDays,
      ]),
      mutate: (tx) async {
        await _requireSensitive(tx, company);
        await tx.execute(
          Sql.named('''
            SELECT pg_advisory_xact_lock(hashtextextended(
              CAST(@company AS text) || ':compensatory-leave-policy',0))
          '''),
          parameters: {'company': company},
        );
        final latest = await tx.execute(
          Sql.named('''
            SELECT COALESCE(MAX(version),0)+1,MAX(effective_from)::text
            FROM hr.company_compensatory_leave_policy
            WHERE company_id=CAST(@company AS uuid)
          '''),
          parameters: {'company': company},
        );
        final version = latest.single[0] as int;
        final latestEffective = latest.single[1] as String?;
        if (latestEffective != null && effectiveFrom.compareTo(latestEffective) <= 0) {
          throw const OperationConflict();
        }
        await tx.execute(
          Sql.named('''
            INSERT INTO hr.company_compensatory_leave_policy(
              company_id,version,effective_from,expiry_mode,expiry_days,created_by)
            VALUES(CAST(@company AS uuid),@version,CAST(@effective_from AS date),
              @expiry_mode,@expiry_days,CAST(@actor AS uuid))
          '''),
          parameters: {
            'company': company,
            'version': version,
            'effective_from': effectiveFrom,
            'expiry_mode': expiryMode,
            'expiry_days': expiryDays,
            'actor': actor,
          },
        );
        await tx.execute(
          Sql.named('''
            INSERT INTO hr.audit_event(company_id,user_id,action,details)
            VALUES(CAST(@company AS uuid),CAST(@actor AS uuid),
              'company.compensatory_leave_policy_created',CAST(@details AS jsonb))
          '''),
          parameters: {
            'company': company,
            'actor': actor,
            'details': jsonEncode({
              'version': version,
              'effective_from': effectiveFrom,
              'expiry_mode': expiryMode,
              'expiry_days': expiryDays,
            }),
          },
        );
        return {
          'version': version,
          'effective_from': effectiveFrom,
          'expiry_mode': expiryMode,
          'expiry_days': expiryDays,
        };
      },
    );
  }

  Future<Map<String, dynamic>> compensatoryLeaveBalance({
    required String actor,
    required String company,
    required String employee,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    await _requireSensitive(tx, company, employee);
    final rows = await tx.execute(
      Sql.named('''
        SELECT COALESCE((SELECT balance_minutes
            FROM hr.employee_compensatory_leave_balance
            WHERE company_id=CAST(@company AS uuid)
              AND employee_id=CAST(@employee AS uuid)),0)::bigint,
          (SELECT count(*)::bigint FROM hr.employee_compensatory_leave_ledger
            WHERE company_id=CAST(@company AS uuid)
              AND employee_id=CAST(@employee AS uuid)),
          current_date::text
      '''),
      parameters: {'company': company, 'employee': employee},
    );
    final policy = await tx.execute(
      Sql.named('''
        SELECT version,effective_from::text,expiry_mode,expiry_days
        FROM hr.company_compensatory_leave_policy
        WHERE company_id=CAST(@company AS uuid)
          AND effective_from<=current_date
        ORDER BY effective_from DESC,version DESC LIMIT 1
      '''),
      parameters: {'company': company},
    );
    final policyRow = policy.isEmpty ? null : policy.single;
    return {
      'leave_type': 'compensatory',
      'balance': (rows.single[0] as int).toString(),
      'unit': 'minutes',
      'as_of': rows.single[2],
      'policy_version': policyRow?[0],
      'policy_effective_from': policyRow?[1],
      'expiry_mode': policyRow?[2],
      'expiry_days': policyRow?[3],
      'ledger_version': (rows.single[1] as int).toString(),
      'company_id': company,
      'employee_id': employee,
    };
  });

  Future<List<Map<String, dynamic>>> leaveBalancePolicies({
    required String actor,
    required String company,
    String? leaveType,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    await _requireSensitive(tx, company);
    final rows = await tx.execute(
      Sql.named('''
        SELECT id::text,leave_type,version,effective_from::text,
          configuration,created_by::text,created_at::text
        FROM hr.company_leave_balance_policy
        WHERE company_id=CAST(@company AS uuid)
          AND (CAST(@leave_type AS text) IS NULL OR leave_type=@leave_type)
        ORDER BY leave_type,version DESC
      '''),
      parameters: {'company': company, 'leave_type': leaveType},
    );
    return [
      for (final row in rows)
        {
          'id': row[0],
          'leave_type': row[1],
          'version': row[2],
          'effective_from': row[3],
          'configuration': row[4],
          'created_by': row[5],
          'created_at': row[6],
        },
    ];
  });

  Future<Map<String, dynamic>> createLeaveBalancePolicy({
    required String actor,
    required String company,
    required String operation,
    required String leaveType,
    required String effectiveFrom,
    required Map<String, dynamic> configuration,
  }) {
    // New company policies must explicitly choose whether leave consumes
    // balance. Legacy policies may remain UNKNOWN for read compatibility.
    if (LeaveBalanceRule.consumesBalance(configuration) == null) {
      throw const LeaveBalanceConfiguration();
    }
    final rules = LeaveBalanceRule.parse(configuration);
    LeaveBalanceRule.validateEffectiveBoundary(effectiveFrom, rules);
    return operations.apply(
      actor: actor,
      company: company,
      operation: operation,
      permission: 'employee.manage',
      scopePermissions: const ['employee.manage', 'employee.read_sensitive'],
      canonicalInput: jsonEncode([
        'company.leave.balance.policy.create',
        leaveType,
        effectiveFrom,
        configuration,
      ]),
      mutate: (tx) async {
        await _requireSensitive(tx, company);
        await tx.execute(
          Sql.named('''
            SELECT pg_advisory_xact_lock(hashtextextended(
              CAST(@company AS text) || ':' || @leave_type,0))
          '''),
          parameters: {'company': company, 'leave_type': leaveType},
        );
        await _validateLeaveBalanceSelectors(tx, company, rules);
        final versions = await tx.execute(
          Sql.named('''
            SELECT COALESCE(MAX(version),0)+1,MAX(effective_from)::text,
              (SELECT configuration FROM hr.company_leave_balance_policy
                WHERE company_id=CAST(@company AS uuid) AND leave_type=@leave_type
                ORDER BY effective_from DESC,version DESC LIMIT 1)
            FROM hr.company_leave_balance_policy
            WHERE company_id=CAST(@company AS uuid) AND leave_type=@leave_type
          '''),
          parameters: {'company': company, 'leave_type': leaveType},
        );
        final version = versions.single[0] as int;
        final latestEffectiveFrom = versions.single[1] as String?;
        if (latestEffectiveFrom != null &&
            effectiveFrom.compareTo(latestEffectiveFrom) <= 0) {
          throw const OperationConflict();
        }
        final previousConfiguration = versions.single[2];
        if (previousConfiguration != null) {
          final parsedPrevious = LeaveBalanceRule.parse(
            previousConfiguration is Map<String, dynamic>
                ? previousConfiguration
                : jsonDecode(previousConfiguration as String),
          );
          LeaveBalanceRule.validateEffectiveBoundary(
            effectiveFrom,
            parsedPrevious,
            priorAnchor: latestEffectiveFrom,
          );
        }
        final id = _uuidV4();
        await tx.execute(
          Sql.named('''
            INSERT INTO hr.company_leave_balance_policy(
              company_id,id,leave_type,version,effective_from,
              configuration,created_by)
            VALUES(CAST(@company AS uuid),CAST(@id AS uuid),@leave_type,
              @version,CAST(@effective_from AS date),CAST(@configuration AS jsonb),
              CAST(@actor AS uuid))
          '''),
          parameters: {
            'company': company,
            'id': id,
            'leave_type': leaveType,
            'version': version,
            'effective_from': effectiveFrom,
            'configuration': jsonEncode(configuration),
            'actor': actor,
          },
        );
        await tx.execute(
          Sql.named('''
            INSERT INTO hr.audit_event(company_id,user_id,action,details)
            VALUES(CAST(@company AS uuid),CAST(@actor AS uuid),
              'company.leave_balance_policy_created',CAST(@details AS jsonb))
          '''),
          parameters: {
            'company': company,
            'actor': actor,
            'details': jsonEncode({
              'leave_type': leaveType,
              'version': version,
              'effective_from': effectiveFrom,
            }),
          },
        );
        return {
          'id': id,
          'leave_type': leaveType,
          'version': version,
          'effective_from': effectiveFrom,
          'configuration': configuration,
        };
      },
    );
  }

  Future<void> _validateLeaveBalanceSelectors(
    Session tx,
    String company,
    List<LeaveBalanceRule> rules,
  ) async {
    for (final rule in rules) {
      final selectorId = rule.selectorId;
      if (selectorId == null) continue;
      final query = switch (rule.selectorKind) {
        'employee' => '''
          SELECT id FROM hr.employee
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@id AS uuid)
            AND archived_at IS NULL
        ''',
        'grade' => '''
          SELECT id FROM hr.employee_grade
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@id AS uuid)
            AND archived_at IS NULL
        ''',
        'employment_type' => '''
          SELECT id FROM hr.employment_type
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@id AS uuid)
            AND archived_at IS NULL
        ''',
        'employee_group' => '''
          SELECT id FROM hr.employee_group
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@id AS uuid)
            AND archived_at IS NULL
        ''',
        'contract' => '''
          SELECT c.id FROM hr.employee_contract c
          JOIN hr.employee e
            ON e.company_id=c.company_id AND e.id=c.employee_id
          WHERE c.company_id=CAST(@company AS uuid)
            AND c.id=CAST(@id AS uuid) AND e.archived_at IS NULL
        ''',
        _ => throw const LeaveBalanceConfiguration(),
      };
      final rows = await tx.execute(
        Sql.named(query),
        parameters: {'company': company, 'id': selectorId},
      );
      if (rows.isEmpty) throw const OperationConflict();
    }
  }

  Future<Map<String, dynamic>> setLeavePayPolicy({
    required String actor,
    required String company,
    required String operation,
    required String leaveType,
    required int paidBasisPoints,
    required String unitBasis,
    required int unitsPerPayrollPeriod,
    required String effectiveFrom,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    canonicalInput: jsonEncode([
      'company.leave.pay.policy',
      leaveType,
      paidBasisPoints,
      unitBasis,
      unitsPerPayrollPeriod,
      effectiveFrom,
    ]),
    mutate: (tx) async {
      await _requireSensitive(tx, company);
      final id = _uuidV4();
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.company_leave_pay_policy(company_id,id,leave_type,
            paid_basis_points,unit_basis,units_per_payroll_period,effective_from,created_by)
          VALUES(CAST(@company AS uuid),CAST(@id AS uuid),@leave_type,
            @paid_basis_points,@unit_basis,@units_per_payroll_period,
            CAST(@effective_from AS date),CAST(@actor AS uuid))
        '''),
        parameters: {
          'company': company,
          'id': id,
          'leave_type': leaveType,
          'paid_basis_points': paidBasisPoints,
          'unit_basis': unitBasis,
          'units_per_payroll_period': unitsPerPayrollPeriod,
          'effective_from': effectiveFrom,
          'actor': actor,
        },
      );
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.audit_event(company_id,user_id,action,details)
          VALUES(CAST(@company AS uuid),CAST(@actor AS uuid),
            'company.leave_pay_policy_created',CAST(@details AS jsonb))
        '''),
        parameters: {
          'company': company,
          'actor': actor,
          'details': jsonEncode({
            'leave_type': leaveType,
            'effective_from': effectiveFrom,
            'paid_basis_points': paidBasisPoints,
            'unit_basis': unitBasis,
            'units_per_payroll_period': unitsPerPayrollPeriod,
          }),
        },
      );
      return {
        'id': id,
        'leave_type': leaveType,
        'paid_basis_points': paidBasisPoints,
        'unit_basis': unitBasis,
        'units_per_payroll_period': unitsPerPayrollPeriod,
        'effective_from': effectiveFrom,
      };
    },
  );

  Future<Map<String, dynamic>> request({
    required String actor,
    required String company,
    required String employee,
    required String operation,
    required int employeeVersion,
    required String leaveType,
    required String startsOn,
    required String endsOn,
    required Map<String, dynamic> details,
    int? requestedMinutes,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    scopeEmployee: employee,
    scopePermissions: ['employee.manage', 'employee.read_sensitive'],
    canonicalInput: jsonEncode([
      'employee.leave.request',
      employee,
      employeeVersion,
      leaveType,
      startsOn,
      endsOn,
      requestedMinutes,
      cipher.fingerprint(jsonEncode(details)),
    ]),
    mutate: (tx) async {
      if (leaveType == 'compensatory'
          ? requestedMinutes == null ||
                requestedMinutes < 1 ||
                requestedMinutes > 2147483647 ||
                details.keys.any((key) => !{'note', 'requested_minutes'}.contains(key)) ||
                details['requested_minutes'] != requestedMinutes
          : requestedMinutes != null ||
                details.keys.any((key) => key != 'note')) {
        throw const FormatException('Unsupported leave details');
      }
      await _requireSensitive(tx, company, employee);
      final employees = await tx.execute(
        Sql.named('''
          SELECT id FROM hr.employee
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@employee AS uuid)
            AND archived_at IS NULL AND status IN ('active','suspended')
            AND version=@version FOR UPDATE
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'version': employeeVersion,
        },
      );
      if (employees.isEmpty) throw const OperationConflict();
      final overlap = await tx.execute(
        Sql.named('''
          SELECT id FROM hr.employee_leave
          WHERE company_id=CAST(@company AS uuid) AND employee_id=CAST(@employee AS uuid)
            AND status IN ('pending','approved')
            AND starts_on <= CAST(@ends AS date) AND ends_on >= CAST(@starts AS date)
          LIMIT 1
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'starts': startsOn,
          'ends': endsOn,
        },
      );
      if (overlap.isNotEmpty) throw const OperationConflict();

      // A leave request must carry an explicit, consistent effective balance
      // policy even while pending. This policy-only check does not require
      // attendance or schedule facts before the request is submitted.
      if (leaveType == 'compensatory') {
        // Compensatory credit validity is determined by the explicit company
        // expiry policy attached to each overtime decision. A leave request
        // does not invent an accrual rate or convert its requested minutes.
        if (requestedMinutes == null) throw const OperationConflict();
      } else {
        await EmployeeLeaveBalanceEngine(
          pool,
          cipher,
        ).validateConsumptionPolicyWithinTransaction(
          tx,
          company: company,
          employee: employee,
          leaveType: leaveType,
          startsOn: startsOn,
          endsOn: endsOn,
        );
      }

      final id = _uuidV4();
      final encrypted = await cipher.encrypt(
        details,
        company: company,
        employee: employee,
      );
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.employee_leave(id,company_id,employee_id,leave_type,
            starts_on,ends_on,status,payload_ciphertext,created_by)
          VALUES(CAST(@id AS uuid),CAST(@company AS uuid),CAST(@employee AS uuid),
            @type,CAST(@starts AS date),CAST(@ends AS date),'pending',@payload,
            CAST(@actor AS uuid))
        '''),
        parameters: {
          'id': id,
          'company': company,
          'employee': employee,
          'type': leaveType,
          'starts': startsOn,
          'ends': endsOn,
          'payload': encrypted,
          'actor': actor,
        },
      );
      await _recordStatus(
        tx,
        actor: actor,
        company: company,
        employee: employee,
        leave: id,
        previous: null,
        next: 'pending',
        version: 1,
      );
      await _audit(
        tx,
        actor: actor,
        company: company,
        employee: employee,
        action: 'employee.leave_requested',
        changed: 'leave',
      );
      return {
        'id': id,
        'leave_type': leaveType,
        'starts_on': startsOn,
        'ends_on': endsOn,
        'status': 'pending',
        'version': 1,
        'details': details,
      };
    },
  );

  Future<Map<String, dynamic>> decide({
    required String actor,
    required String company,
    required String employee,
    required String leave,
    required String operation,
    required int version,
    required String status,
  }) {
    if (!{'approved', 'rejected'}.contains(status)) {
      throw const FormatException('Invalid leave status');
    }
    return operations.apply(
      actor: actor,
      company: company,
      operation: operation,
      permission: 'employee.manage',
      scopeEmployee: employee,
      scopePermissions: ['employee.manage', 'employee.read_sensitive'],
      canonicalInput: jsonEncode([
        'employee.leave.status',
        employee,
        leave,
        version,
        status,
      ]),
      mutate: (tx) async {
        await _requireSensitive(tx, company, employee);
        final rows = await tx.execute(
          Sql.named('''
            SELECT leave_type,starts_on::text,ends_on::text,status,version,
              payload_ciphertext
            FROM hr.employee_leave
            WHERE company_id=CAST(@company AS uuid) AND employee_id=CAST(@employee AS uuid)
              AND id=CAST(@leave AS uuid) AND version=@version FOR UPDATE
          '''),
          parameters: {
            'company': company,
            'employee': employee,
            'leave': leave,
            'version': version,
          },
        );
        if (rows.isEmpty || rows.single[3] != 'pending') {
          throw const OperationConflict();
        }
        final details = await cipher.decrypt(
          rows.single[5] as List<int>,
          company: company,
          employee: employee,
        );
        final leaveType = rows.single[0] as String;
        if (status == 'approved' &&
            details.keys.any((key) => leaveType == 'compensatory'
                ? !{'note', 'requested_minutes'}.contains(key)
                : key != 'note')) {
          throw const FormatException('Unsupported leave details');
        }
        final requestedMinutes = leaveType == 'compensatory'
            ? details['requested_minutes']
            : null;
        if (leaveType == 'compensatory' &&
            (requestedMinutes is! int || requestedMinutes < 1 ||
                requestedMinutes > 2147483647)) {
          throw const OperationConflict();
        }
        final leaveBalanceEngine = EmployeeLeaveBalanceEngine(pool, cipher);
        if (status == 'approved' && leaveType == 'compensatory') {
          await leaveBalanceEngine.validateCompensatoryApprovalWithinTransaction(
            tx,
            company: company,
            employee: employee,
            startsOn: rows.single[1] as String,
            endsOn: rows.single[2] as String,
          );
        }
        final consumptionPreview = status != 'approved'
            ? null
            : leaveType == 'compensatory'
            ? await leaveBalanceEngine.previewCompensatoryMinutesWithinTransaction(
                tx,
                company: company,
                employee: employee,
                startsOn: rows.single[1] as String,
                endsOn: rows.single[2] as String,
                requestedMinutes: requestedMinutes as int,
              )
            : await leaveBalanceEngine.previewConsumptionWithinTransaction(
                tx,
                company: company,
                employee: employee,
                leaveType: leaveType,
                startsOn: rows.single[1] as String,
                endsOn: rows.single[2] as String,
              );
        String? consumptionQuantity;
        String? consumptionUnit;
        String? selectedPolicyId;
        int? selectedPolicyVersion;
        String? selectedRuleId;
        bool? consumesBalance;
        if (consumptionPreview != null) {
          final policyFlag = consumptionPreview['consumes_balance'];
          if (policyFlag is! bool) throw const LeaveBalanceUnresolved();
          consumesBalance = policyFlag;
          if (!policyFlag) {
            // An explicit non-consuming balance policy is independent of
            // paid/unpaid payroll treatment and produces no ledger booking.
            // Status and audit writes below remain in this same transaction.
          } else {
            final quantity = consumptionPreview['quantity'];
            final unit = consumptionPreview['unit'];
            final facts = consumptionPreview['daily_facts'];
            if (quantity is! String ||
                !(leaveType == 'compensatory'
                    ? RegExp(r'^[1-9][0-9]{0,9}$').hasMatch(quantity)
                    : RegExp(r'^(?:0|[1-9][0-9]{0,8})(?:\.[0-9]{1,6})?$')
                        .hasMatch(quantity)) ||
                unit is! String ||
                !(leaveType == 'compensatory'
                    ? unit == 'minutes'
                    : {'days', 'hours'}.contains(unit)) ||
                facts is! List ||
                (leaveType != 'compensatory' &&
                    (facts.isEmpty || facts.first is! Map))) {
              throw const LeaveBalanceUnresolved();
            }
            if (leaveType != 'compensatory') {
              final firstFact = Map<String, dynamic>.from(facts.first as Map);
              final policyId = firstFact['policy_id'];
              final policyVersion = firstFact['policy_version'];
              final ruleId = firstFact['rule_id'];
              if (policyId is! String ||
                  policyVersion is! int ||
                  ruleId is! String) {
                throw const LeaveBalanceUnresolved();
              }
              for (final rawFact in facts) {
                if (rawFact is! Map) throw const LeaveBalanceUnresolved();
                final fact = Map<String, dynamic>.from(rawFact);
                if (fact['policy_id'] != policyId ||
                    fact['policy_version'] != policyVersion ||
                    fact['rule_id'] != ruleId ||
                    fact['unit'] != unit) {
                  throw const LeaveBalanceUnresolved();
                }
              }
              selectedPolicyId = policyId;
              selectedPolicyVersion = policyVersion;
              selectedRuleId = ruleId;
            }
            consumptionQuantity = quantity;
            consumptionUnit = unit;
          }
        }
        final nextVersion = version + 1;
        await tx.execute(
          Sql.named('''
            UPDATE hr.employee_leave SET status=@status,version=@next
            WHERE company_id=CAST(@company AS uuid) AND employee_id=CAST(@employee AS uuid)
              AND id=CAST(@leave AS uuid)
          '''),
          parameters: {
            'company': company,
            'employee': employee,
            'leave': leave,
            'status': status,
            'next': nextVersion,
          },
        );
        await _recordStatus(
          tx,
          actor: actor,
          company: company,
          employee: employee,
          leave: leave,
          previous: 'pending',
          next: status,
          version: nextVersion,
          approvalBalanceConsumption: consumesBalance == null
              ? null
              : consumesBalance &&
                    consumptionQuantity != null &&
                    consumptionQuantity.contains(RegExp(r'[1-9]')),
        );
        await _audit(
          tx,
          actor: actor,
          company: company,
          employee: employee,
          action: 'employee.leave_status_changed',
          changed: 'status',
        );
        Map<String, dynamic>? balanceAdjustment;
        Map<String, dynamic>? consumptionRecord;
        if (consumptionQuantity != null &&
            !RegExp(r'^0(?:\.0+)?$').hasMatch(consumptionQuantity)) {
          if (leaveType == 'compensatory') {
            consumptionRecord = await _consumeCompensatoryMinutes(
              tx,
              actor: actor,
              company: company,
              employee: employee,
              leave: leave,
              leaveVersion: nextVersion,
              operation: operation,
              effectiveOn: rows.single[1] as String,
              endsOn: rows.single[2] as String,
              minutes: int.parse(consumptionQuantity),
            );
          } else {
          // The ledger records one aggregate event at the request start date.
          // Policy and rule boundaries were rejected
          // above because they require separate dated events.
          final effectiveOn = rows.single[1] as String;
          final expectedVersion = await tx.execute(
            Sql.named('''
              SELECT COALESCE(MAX(ledger_version),0)
              FROM hr.employee_leave_balance_ledger
              WHERE company_id=CAST(@company AS uuid)
                AND employee_id=CAST(@employee AS uuid)
                AND leave_type=@leave_type
            '''),
            parameters: {
              'company': company,
              'employee': employee,
              'leave_type': leaveType,
            },
          );
          // Separate child receipts share this transaction with the leave
          // decision; a failed debit or consumption insert rolls all back.
          final balanceOperation = _uuidV4();
          final consumptionOperation = _uuidV4();
          balanceAdjustment = await EmployeeLeaveBalanceEngine(
            pool,
            cipher,
          ).adjust(
            actor: actor,
            company: company,
            employee: employee,
            operation: balanceOperation,
            ledgerVersion: expectedVersion.single[0] as int,
            leaveType: leaveType,
            amount: '-$consumptionQuantity',
            unit: consumptionUnit!,
            effectiveOn: effectiveOn,
            source: {
              'kind': 'approved_employee_leave',
              'leave_id': leave,
              'leave_version': nextVersion,
            },
            reason: 'Approved leave consumption',
            autoAllocateExpiringLots: true,
            approvedLeaveId: leave,
            expectedPolicyId: selectedPolicyId!,
            expectedPolicyVersion: selectedPolicyVersion!,
            expectedRuleId: selectedRuleId!,
            withinTransaction: tx,
          );
          consumptionRecord = await LeaveConsumptionLedger(
            pool,
          ).recordConsumption(
            actor: actor,
            company: company,
            employee: employee,
            leave: leave,
            leaveVersion: nextVersion,
            operation: consumptionOperation,
            amount: consumptionQuantity,
            unit: consumptionUnit!,
            effectiveOn: effectiveOn,
            withinTransaction: tx,
          );
          final debit = balanceAdjustment['entry'] as Map<String, dynamic>;
          await _linkApprovalDebit(
            tx,
            company: company,
            employee: employee,
            leave: leave,
            leaveType: leaveType,
            operation: operation,
            consumption: consumptionRecord['id'] as String,
            debitLedger: debit['id'] as String,
          );
          }
        }
        return {
          'id': leave,
          'leave_type': rows.single[0],
          'starts_on': rows.single[1],
          'ends_on': rows.single[2],
          'status': status,
          'version': nextVersion,
          'details': details,
          if (consumesBalance != null) 'consumes_balance': consumesBalance,
          if (consumptionPreview != null)
            'consumption_preview': {
              'consumes_balance': consumesBalance,
              if (consumesBalance == true) ...{
                'unit': consumptionPreview['unit'],
                'quantity': consumptionPreview['quantity'],
              },
            },
          if (balanceAdjustment != null)
            'balance_ledger_version': balanceAdjustment['ledger_version'],
          if (consumptionRecord != null)
            'consumption_id': consumptionRecord['id'],
          if (leaveType == 'compensatory' && consumptionRecord != null)
            'balance_minutes': consumptionRecord['balance_minutes'],
        };
      },
    );
  }

  Future<void> _actor(Session tx, String actor) async {
    await tx.execute(
      Sql.named("SELECT set_config('hr.actor_id',@actor,true)"),
      parameters: {'actor': actor},
    );
  }

  /// Consumes exact caller-requested minutes from explicit credit lots.
  /// The employee lock and credit allocations make concurrent approvals
  /// serialize; the ledger trigger is the final no-negative-balance guard.
  Future<Map<String, dynamic>> _consumeCompensatoryMinutes(
    Session tx, {
    required String actor,
    required String company,
    required String employee,
    required String leave,
    required int leaveVersion,
    required String operation,
    required String effectiveOn,
    required String endsOn,
    required int minutes,
  }) async {
    if (minutes <= 0) throw const OperationConflict();
    final employees = await tx.execute(
      Sql.named('''
        SELECT id FROM hr.employee
        WHERE company_id=CAST(@company AS uuid)
          AND id=CAST(@employee AS uuid) FOR UPDATE
      '''),
      parameters: {'company': company, 'employee': employee},
    );
    if (employees.length != 1) throw const OperationConflict();
    final credits = await tx.execute(
      Sql.named('''
        SELECT c.id::text,c.expires_on::text,
          (c.minutes_delta+COALESCE(sum(e.minutes_delta),0))::bigint
        FROM hr.employee_compensatory_leave_ledger c
        LEFT JOIN hr.employee_compensatory_leave_ledger e
          ON e.company_id=c.company_id AND e.credit_entry_id=c.id
        WHERE c.company_id=CAST(@company AS uuid)
          AND c.employee_id=CAST(@employee AS uuid)
          AND c.event_type='credit'
          AND c.effective_on<=CAST(@effective_on AS date)
          AND (c.expires_on IS NULL OR c.expires_on>CAST(@ends_on AS date))
        GROUP BY c.id,c.expires_on,c.minutes_delta,c.effective_on,c.created_at
        HAVING c.minutes_delta+COALESCE(sum(e.minutes_delta),0)>0
        ORDER BY c.expires_on NULLS LAST,c.effective_on,c.created_at,c.id
      '''),
      parameters: {
        'company': company,
        'employee': employee,
        'effective_on': effectiveOn,
        'ends_on': endsOn,
      },
    );
    var remaining = minutes;
    final allocations = <Map<String, dynamic>>[];
    for (final credit in credits) {
      if (remaining == 0) break;
      final available = credit[2] as int;
      if (available <= 0) continue;
      final allocated = available < remaining ? available : remaining;
      allocations.add({'credit_entry_id': credit[0], 'minutes': allocated});
      remaining -= allocated;
    }
    if (remaining != 0) throw const OperationConflict();
    final consumptionEntries = await EmployeeLeaveBalanceEngine(
      pool,
      cipher,
    ).consumeCompensatoryWithinTransaction(
      tx: tx,
      actor: actor,
      company: company,
      employee: employee,
      leave: leave,
      leaveVersion: leaveVersion,
      effectiveOn: effectiveOn,
      operation: operation,
      requestedMinutes: minutes,
      allocations: allocations,
    );
    final balance = await tx.execute(
      Sql.named('''
        SELECT COALESCE((SELECT balance_minutes
          FROM hr.employee_compensatory_leave_balance
          WHERE company_id=CAST(@company AS uuid)
            AND employee_id=CAST(@employee AS uuid)),0)::bigint
      '''),
      parameters: {'company': company, 'employee': employee},
    );
    return {
      'id': (consumptionEntries.first as Map)['id'],
      'entries': consumptionEntries,
      'minutes': minutes,
      'balance_minutes': balance.single[0],
    };
  }

  Future<int> _compensatoryBalanceWithinTransaction(
    Session tx, {
    required String company,
    required String employee,
  }) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT COALESCE((SELECT balance_minutes
          FROM hr.employee_compensatory_leave_balance
          WHERE company_id=CAST(@company AS uuid)
            AND employee_id=CAST(@employee AS uuid)),0)::bigint
      '''),
      parameters: {'company': company, 'employee': employee},
    );
    return rows.single[0] as int;
  }

  Future<Map<String, dynamic>> cancel({
    required String actor,
    required String company,
    required String employee,
    required String leave,
    required String operation,
    required int version,
    required String effectiveOn,
    required String reason,
  }) {
    final date = DateTime.tryParse(effectiveOn);
    if (effectiveOn.length != 10 ||
        date == null ||
        date.year < 1 ||
        date.toIso8601String().substring(0, 10) != effectiveOn) {
      throw const FormatException('Invalid leave cancellation effective date');
    }
    final cancellationReason = reason.trim();
    if (cancellationReason.isEmpty ||
        cancellationReason.contains('\u0000') ||
        cancellationReason.runes.length > 1000) {
      throw const FormatException('Invalid leave cancellation reason');
    }
    if (version < 1 || version > 2147483647) {
      throw const FormatException('Invalid leave version');
    }
    return operations.apply(
      actor: actor,
      company: company,
      operation: operation,
      permission: 'employee.manage',
      scopeEmployee: employee,
      scopePermissions: ['employee.manage', 'employee.read_sensitive'],
      canonicalInput: jsonEncode([
        'employee.leave.cancel',
        employee,
        leave,
        version,
        effectiveOn,
        cipher.fingerprint(cancellationReason),
      ]),
      mutate: (tx) async {
        await _requireSensitive(tx, company, employee);
        final scope = {
          'company': company,
          'employee': employee,
          'leave': leave,
        };
        final rows = await tx.execute(
          Sql.named('''
            SELECT leave_type,starts_on::text,ends_on::text,status
            FROM hr.employee_leave
            WHERE company_id=CAST(@company AS uuid)
              AND employee_id=CAST(@employee AS uuid)
              AND id=CAST(@leave AS uuid) AND version=@version FOR UPDATE
          '''),
          parameters: {...scope, 'version': version},
        );
        if (rows.isEmpty ||
            rows.single[3] != 'approved' ||
            version == 2147483647) {
          throw const OperationConflict();
        }
        final leaveType = rows.single[0] as String;
        final nextVersion = version + 1;
        final reasonCiphertext = await cipher.encrypt(
          {'reason': cancellationReason},
          company: company,
          employee: employee,
        );
        await tx.execute(
          Sql.named('''
            UPDATE hr.employee_leave SET status='cancelled',version=@next
            WHERE company_id=CAST(@company AS uuid)
              AND employee_id=CAST(@employee AS uuid) AND id=CAST(@leave AS uuid)
          '''),
          parameters: {...scope, 'next': nextVersion},
        );
        await _recordStatus(
          tx,
          actor: actor,
          company: company,
          employee: employee,
          leave: leave,
          previous: 'approved',
          next: 'cancelled',
          version: nextVersion,
          cancellation: (
            effectiveOn: effectiveOn,
            operation: operation,
            reasonCiphertext: reasonCiphertext,
          ),
        );
        final Map<String, dynamic>? reversal;
        if (leaveType == 'compensatory') {
          final reversed = await EmployeeLeaveBalanceEngine(
            pool,
            cipher,
          ).reverseCompensatoryConsumptionWithinTransaction(
            tx: tx,
            actor: actor,
            company: company,
            employee: employee,
            leave: leave,
            cancelledLeaveVersion: nextVersion,
            operation: operation,
            effectiveOn: effectiveOn,
          );
          reversal = {
            'consumption_reversal_ids': reversed
                .map((entry) => entry['id'])
                .toList(growable: false),
            'balance_minutes': await _compensatoryBalanceWithinTransaction(
              tx,
              company: company,
              employee: employee,
            ),
          };
        } else {
          reversal = await EmployeeLeaveBalanceEngine(
            pool,
            cipher,
          ).reverseApprovedLeaveWithinTransaction(
            tx,
            actor: actor,
            company: company,
            employee: employee,
            leave: leave,
            leaveType: leaveType,
            cancelledLeaveVersion: nextVersion,
            operation: operation,
            effectiveOn: effectiveOn,
          );
        }
        await _audit(
          tx,
          actor: actor,
          company: company,
          employee: employee,
          action: 'employee.leave_cancelled',
          changed: 'status',
          fields: {
            'leave_id': leave,
            'version': nextVersion,
            'effective_on': effectiveOn,
          },
        );
        return {
          'id': leave,
          'leave_type': leaveType,
          'starts_on': rows.single[1],
          'ends_on': rows.single[2],
          'status': 'cancelled',
          'version': nextVersion,
          'effective_on': effectiveOn,
          if (reversal != null) ...{
            if (reversal['balance_ledger_version'] != null)
              'balance_ledger_version': reversal['balance_ledger_version'],
            if (reversal['consumption_reversal_id'] != null)
              'consumption_reversal_id': reversal['consumption_reversal_id'],
            if (reversal['consumption_reversal_ids'] != null)
              'consumption_reversal_ids': reversal['consumption_reversal_ids'],
            if (reversal['balance_minutes'] != null)
              'balance_minutes': reversal['balance_minutes'],
          },
        };
      },
    );
  }

  Future<void> _linkApprovalDebit(
    Session tx, {
    required String company,
    required String employee,
    required String leave,
    required String leaveType,
    required String operation,
    required String consumption,
    required String debitLedger,
  }) async {
    // Child receipt calls leave their operation in the transaction context.
    await tx.execute(
      Sql.named("SELECT set_config('hr.operation_id',@operation,true)"),
      parameters: {'operation': operation},
    );
    await tx.execute(
      Sql.named('''
        INSERT INTO hr.employee_leave_balance_debit_link(
          company_id,employee_id,leave_type,leave_id,consumption_id,debit_ledger_id)
        VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),@leave_type,
          CAST(@leave AS uuid),CAST(@consumption AS uuid),CAST(@debit AS uuid))
      '''),
      parameters: {
        'company': company,
        'employee': employee,
        'leave_type': leaveType,
        'leave': leave,
        'consumption': consumption,
        'debit': debitLedger,
      },
    );
  }

  Future<void> _requireSensitive(
    Session tx,
    String company, [
    String? employee,
  ]) async {
    final rows = await tx.execute(
      Sql.named(employee == null
          ? "SELECT hr.can_access(CAST(@company AS uuid),'employee.read_sensitive')"
          : "SELECT hr.employee_has_access(CAST(@company AS uuid),CAST(@employee AS uuid),'employee.read_sensitive')"),
      parameters: {'company': company, if (employee != null) 'employee': employee},
    );
    if (rows.single[0] != true) throw const OperationDenied();
  }

  Future<void> _recordStatus(
    Session tx, {
    required String actor,
    required String company,
    required String employee,
    required String leave,
    required String? previous,
    required String next,
    required int version,
    bool? approvalBalanceConsumption,
    ({
      String effectiveOn,
      String operation,
      List<int> reasonCiphertext,
    })? cancellation,
  }) async {
    await tx.execute(
      Sql.named('''
        INSERT INTO hr.employee_leave_history(company_id,employee_id,leave_id,
          user_id,previous_status,new_status,version,approval_balance_consumption,
          cancellation_effective_on,cancellation_operation_id,cancellation_reason_ciphertext)
        VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),CAST(@leave AS uuid),
          CAST(@actor AS uuid),@previous,@next,@version,CAST(@approval_consumption AS boolean),
          CAST(@cancellation_effective_on AS date),CAST(@cancellation_operation AS uuid),
          CAST(@cancellation_reason AS bytea))
      '''),
      parameters: {
        'company': company,
        'employee': employee,
        'leave': leave,
        'actor': actor,
        'previous': previous,
        'next': next,
        'version': version,
        'approval_consumption': approvalBalanceConsumption,
        'cancellation_effective_on': cancellation?.effectiveOn,
        'cancellation_operation': cancellation?.operation,
        'cancellation_reason': cancellation?.reasonCiphertext,
      },
    );
  }

  Future<void> _audit(
    Session tx, {
    required String actor,
    required String company,
    required String employee,
    required String action,
    required String changed,
    Map<String, Object?> fields = const {},
  }) async {
    await tx.execute(
      Sql.named('''
        INSERT INTO hr.audit_event(company_id,user_id,action,resource_id,details)
        VALUES(CAST(@company AS uuid),CAST(@actor AS uuid),@action,
          CAST(@employee AS uuid),CAST(@details AS jsonb))
      '''),
      parameters: {
        'company': company,
        'actor': actor,
        'employee': employee,
        'action': action,
        'details': jsonEncode({
          'changed_fields': [changed],
          ...fields,
        }),
      },
    );
  }

  String _uuidV4() {
    final bytes = List<int>.generate(16, (_) => Random.secure().nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes.map((v) => v.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }
}

