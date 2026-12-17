import 'dart:convert';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import '../application/leave_balance_configuration.dart';
import '../application/work_schedule_on_date.dart';
import '../security/field_cipher.dart';
import 'attendance_company_lock.dart';
import 'leave_consumption_ledger.dart';
import 'schedule_timeline.dart';

final class LeaveBalanceUnresolved implements Exception {
  const LeaveBalanceUnresolved();
}

final class EmployeeLeaveBalanceEngine {
  EmployeeLeaveBalanceEngine(this.pool, this.cipher)
    : operations = IdempotentOperations(pool);

  final Pool<void> pool;
  final FieldCipher cipher;
  final IdempotentOperations operations;

  static const leaveTypes = {
    'annual', 'sick', 'unpaid', 'personal', 'other', 'compensatory',
  };
  static const _maxPeriods = 100;
  static const _maxDays = 36600;

  /// Validates only the explicit effective balance-consumption policy for a
  /// pending request. This path intentionally avoids attendance, schedule,
  /// balance, and ledger reads; approval resolves those facts later.
  Future<bool> validateConsumptionPolicyWithinTransaction(
    Session tx, {
    required String company,
    required String employee,
    required String leaveType,
    required String startsOn,
    required String endsOn,
  }) async {
    if (!leaveTypes.contains(leaveType)) {
      throw const LeaveBalanceUnresolved();
    }
    final first = _date(startsOn);
    final last = _date(endsOn);
    final dayCount = last.difference(first).inDays + 1;
    if (dayCount < 1 || dayCount > _maxDays) {
      throw const LeaveBalanceUnresolved();
    }
    await _authorizeEmployee(tx, company, employee, manage: true);
    final policies = await _policies(tx, company, employee, leaveType);
    final decisions = <bool>{};
    for (var day = first;
        !day.isAfter(last);
        day = day.add(const Duration(days: 1))) {
      final policy = _policyAt(policies, _dateKey(day));
      if (policy == null) throw const LeaveBalanceUnresolved();
      final consumesBalance = policy.consumesBalance;
      if (consumesBalance == null) throw const LeaveBalanceUnresolved();
      decisions.add(consumesBalance);
    }
    if (decisions.length != 1) throw const LeaveBalanceUnresolved();
    return decisions.single;
  }

  /// Resolves a full-day leave request into dated candidate quantities.
  ///
  /// This read-only step shares the caller's transaction so an approval can
  /// validate the explicit balance-consumption policy before changing the
  /// request. Leave-pay policy is independent and is never used to infer this
  /// decision. Balance deduction and booking are performed by the atomic
  /// approval integration.
  Future<Map<String, dynamic>> previewConsumptionWithinTransaction(
    Session tx, {
    required String company,
    required String employee,
    required String leaveType,
    required String startsOn,
    required String endsOn,
  }) async {
    if (leaveType == 'compensatory') {
      // Compensatory requests carry a validated integer requested_minutes
      // value and must use previewCompensatoryMinutesWithinTransaction.
      throw const LeaveBalanceUnresolved();
    }
    if (!leaveTypes.contains(leaveType)) {
      throw const LeaveBalanceUnresolved();
    }
    final first = _date(startsOn);
    final last = _date(endsOn);
    final dayCount = last.difference(first).inDays + 1;
    if (dayCount < 1 || dayCount > _maxDays) {
      throw const LeaveBalanceUnresolved();
    }
    await _authorizeEmployee(tx, company, employee, manage: true);
    await lockAttendanceCompany(tx, company);
    final scoped = await tx.execute(
      Sql.named('''
        SELECT branch_id::text FROM hr.employee
        WHERE company_id=CAST(@company AS uuid)
          AND id=CAST(@employee AS uuid) AND archived_at IS NULL
        FOR SHARE
      '''),
      parameters: {'company': company, 'employee': employee},
    );
    if (scoped.length != 1) throw const OperationConflict();
    final branch = scoped.single[0] as String?;
    // The approved security-definer guard sees closed attendance periods
    // while preserving the employee's company or branch write scope.
    final attendanceOpen = await tx.execute(
      Sql.named('''
        SELECT COALESCE(bool_and(hr.attendance_period_is_open(
          CAST(@company AS uuid),CAST(@branches AS uuid[]),
          (days.day::date + TIME '12:00') AT TIME ZONE 'Asia/Beirut'
        )),false)
        FROM generate_series(CAST(@starts AS date),CAST(@ends AS date),
          interval '1 day') days(day)
      '''),
      parameters: {
        'company': company,
        'branches': branch == null ? null : [branch],
        'starts': startsOn,
        'ends': endsOn,
      },
    );
    if (attendanceOpen.single[0] != true) throw const OperationConflict();

    final policies = await _policies(tx, company, employee, leaveType);
    final dailyPolicies = <_PolicyVersion>[];
    for (var day = first;
        !day.isAfter(last);
        day = day.add(const Duration(days: 1))) {
      final policy = _policyAt(policies, _dateKey(day));
      if (policy == null) throw const LeaveBalanceUnresolved();
      dailyPolicies.add(policy);
    }
    final consumptionDecisions = <bool>{};
    for (final policy in dailyPolicies) {
      final consumesBalance = policy.consumesBalance;
      if (consumesBalance == null) throw const LeaveBalanceUnresolved();
      consumptionDecisions.add(consumesBalance);
    }
    if (consumptionDecisions.length != 1) {
      // One request cannot combine a debit and a non-debit period.
      throw const LeaveBalanceUnresolved();
    }
    if (consumptionDecisions.single == false) {
      return {
        'consumes_balance': false,
        'unit': null,
        'quantity': '0',
        'daily_facts': const <Map<String, dynamic>>[],
      };
    }
    final history = await _readHistory(tx, company, employee, endsOn);
    final schedules = await readScheduleTimelines(
      tx,
      cipher,
      company: company,
      employees: [employee],
      from: startsOn,
      to: endsOn,
    );
    final timeline = schedules[employee];
    final holidays = await readScheduleHolidays(
      tx,
      company: company,
      employee: employee,
      from: startsOn,
      to: endsOn,
    );
    String? unit;
    var totalMicros = BigInt.zero;
    final dailyFacts = <Map<String, dynamic>>[];
    for (var day = first;
        !day.isAfter(last);
        day = day.add(const Duration(days: 1))) {
      final date = _dateKey(day);
      final policy = _policyAt(policies, date);
      if (policy == null) throw const LeaveBalanceUnresolved();
      final selected = await _resolveRule(
        tx,
        company: company,
        employee: employee,
        date: date,
        configuration: policy.configuration,
        history: history,
      );
      if (selected == null) throw const LeaveBalanceUnresolved();
      final rule = selected.rule;
      if (unit != null && unit != rule.unit) {
        throw const LeaveBalanceUnresolved();
      }
      unit = rule.unit;

      final schedule = timeline?.onDay(date);
      final holiday = holidays[date];
      for (final source in holiday?.values ?? const <dynamic>[]) {
        if (source is! Map ||
            !{'applicable', 'not_applicable'}
                .contains(source['applicability_status'])) {
          throw const LeaveBalanceUnresolved();
        }
      }
      final applicableHoliday = applicableHolidayOnDate(holiday);
      final scheduledWorkday = switch (schedule?['override_kind']) {
        'work' => true,
        'rest' => false,
        _ => isScheduledWorkday(schedule, day.weekday),
      };
      if (rule.basisKind == 'scheduled_work_day' && schedule == null) {
        throw const LeaveBalanceUnresolved();
      }
      final excludedHoliday =
          rule.basisKind == 'scheduled_work_day' &&
          rule.holidayTreatment == 'exclude_company_holidays' &&
          applicableHoliday != null &&
          !holidayRequiresWork(schedule, holiday);
      final chargeable = rule.basisKind == 'calendar_day'
          ? true
          : scheduledWorkday && !excludedHoliday;
      BigInt quantityMicros;
      int? scheduledMinutes;
      if (!chargeable) {
        quantityMicros = BigInt.zero;
      } else if (rule.unit == 'days') {
        quantityMicros = BigInt.from(1000000);
      } else if (rule.unit == 'minutes' &&
          leaveType == 'compensatory' &&
          rule.basisKind == 'scheduled_work_day') {
        scheduledMinutes = _consumptionScheduledMinutes(schedule);
        if (scheduledMinutes == null ||
            scheduledMinutes <= 0 ||
            scheduledMinutes > 1440) {
          throw const LeaveBalanceUnresolved();
        }
        quantityMicros = BigInt.from(scheduledMinutes) * BigInt.from(1000000);
      } else if (rule.unit == 'hours' &&
          rule.basisKind == 'scheduled_work_day') {
        scheduledMinutes = _consumptionScheduledMinutes(schedule);
        if (scheduledMinutes == null ||
            scheduledMinutes <= 0 ||
            scheduledMinutes > 1440) {
          throw const LeaveBalanceUnresolved();
        }
        final numerator = BigInt.from(scheduledMinutes) *
            BigInt.from(1000000);
        if (numerator % BigInt.from(60) != BigInt.zero) {
          // The policy has no approved rounding rule for consumption.
          throw const LeaveBalanceUnresolved();
        }
        quantityMicros = numerator ~/ BigInt.from(60);
      } else {
        // Calendar-day hours need an explicit conversion policy.
        throw const LeaveBalanceUnresolved();
      }
      totalMicros += quantityMicros;
      dailyFacts.add({
        'date': date,
        'quantity': _consumptionDecimal(quantityMicros),
        'unit': rule.unit,
        'policy_id': policy.id,
        'policy_version': policy.version,
        'policy_effective_from': policy.effectiveFrom,
        'rule_id': rule.id,
        'scheduled_workday': scheduledWorkday,
        'holiday_applicable': applicableHoliday != null,
        if (scheduledMinutes != null) 'scheduled_minutes': scheduledMinutes,
      });
    }
    if (unit == null) throw const LeaveBalanceUnresolved();
    return {
      'consumes_balance': true,
      'unit': unit,
      'quantity': _consumptionDecimal(totalMicros),
      'daily_facts': dailyFacts,
    };
  }

  /// Returns an exact compensatory leave debit without converting the request
  /// through days, hours, schedules, or cash factors.
  Future<Map<String, dynamic>> previewCompensatoryMinutesWithinTransaction(
    Session tx, {
    required String company,
    required String employee,
    required String startsOn,
    required String endsOn,
    required int requestedMinutes,
  }) async {
    if (requestedMinutes <= 0 || requestedMinutes > 2147483647) {
      throw const LeaveBalanceUnresolved();
    }
    final first = _date(startsOn);
    final last = _date(endsOn);
    final dayCount = last.difference(first).inDays + 1;
    if (dayCount < 1 || dayCount > _maxDays) {
      throw const LeaveBalanceUnresolved();
    }
    await _authorizeEmployee(tx, company, employee, manage: true);
    return {
      'consumes_balance': true,
      'unit': 'minutes',
      'quantity': requestedMinutes.toString(),
      'requested_minutes': requestedMinutes,
      'daily_facts': const <Map<String, dynamic>>[],
    };
  }

  /// Enforces the existing leave-approval scope and open-period protections
  /// for compensatory requests without deriving an entitlement or debit.
  Future<void> validateCompensatoryApprovalWithinTransaction(
    Session tx, {
    required String company,
    required String employee,
    required String startsOn,
    required String endsOn,
  }) async {
    final first = _date(startsOn);
    final last = _date(endsOn);
    final dayCount = last.difference(first).inDays + 1;
    if (dayCount < 1 || dayCount > _maxDays) {
      throw const LeaveBalanceUnresolved();
    }
    await _authorizeEmployee(tx, company, employee, manage: true);
    await lockAttendanceCompany(tx, company);
    final scoped = await tx.execute(
      Sql.named('''
        SELECT branch_id::text,status FROM hr.employee
        WHERE company_id=CAST(@company AS uuid)
          AND id=CAST(@employee AS uuid) AND archived_at IS NULL
        FOR SHARE
      '''),
      parameters: {'company': company, 'employee': employee},
    );
    if (scoped.length != 1 || scoped.single[1] != 'active') {
      throw const OperationConflict();
    }
    final branch = scoped.single[0] as String?;
    final attendanceOpen = await tx.execute(
      Sql.named('''
        SELECT COALESCE(bool_and(hr.attendance_period_is_open(
          CAST(@company AS uuid),CAST(@branches AS uuid[]),
          (days.day::date + TIME '12:00') AT TIME ZONE 'Asia/Beirut'
        )),false)
        FROM generate_series(CAST(@starts AS date),CAST(@ends AS date),
          interval '1 day') days(day)
      '''),
      parameters: {
        'company': company,
        'branches': branch == null ? null : [branch],
        'starts': startsOn,
        'ends': endsOn,
      },
    );
    if (attendanceOpen.single[0] != true) throw const OperationConflict();
  }

  String _consumptionDecimal(BigInt micros) {
    final whole = micros ~/ BigInt.from(1000000);
    final fraction = (micros % BigInt.from(1000000))
        .toString()
        .padLeft(6, '0')
        .replaceFirst(RegExp(r'0+$'), '');
    return fraction.isEmpty ? '$whole' : '$whole.$fraction';
  }

  int? _consumptionScheduledMinutes(Map<String, dynamic>? schedule) {
    if (schedule == null) return null;
    final required = schedule['required_work_minutes'];
    if (required is int) return required;
    // Legacy fixed schedules can be resolved from their normalized clock
    // fields. Split/rotating shifts require an explicit required-work value.
    if (schedule['segments'] != null || schedule['type'] == 'rotating') {
      return null;
    }
    final start = schedule['start_time'];
    final end = schedule['end_time'];
    if (start is! String || end is! String ||
        !RegExp(r'^\d{2}:\d{2}$').hasMatch(start) ||
        !RegExp(r'^\d{2}:\d{2}$').hasMatch(end)) {
      return null;
    }
    final startMinute = int.parse(start.substring(0, 2)) * 60 +
        int.parse(start.substring(3, 5));
    final endMinute = int.parse(end.substring(0, 2)) * 60 +
        int.parse(end.substring(3, 5)) +
        (schedule['ends_next_day'] == true ? 1440 : 0);
    if (startMinute >= 1440 || endMinute > 2880 ||
        endMinute <= startMinute) {
      return null;
    }
    final breaks = schedule['breaks'];
    if (breaks is List && breaks.isNotEmpty &&
        schedule['break_policy'] != 'paid') {
      return null;
    }
    return endMinute - startMinute;
  }

  Future<Map<String, dynamic>> balance({
    required String actor,
    required String company,
    required String employee,
    required String leaveType,
    required String asOf,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    await _authorizeEmployee(tx, company, employee, manage: false);
    if (leaveType == 'compensatory') {
      final asOfDate = _date(asOf);
      final rows = await tx.execute(
        Sql.named('''
          SELECT COALESCE(sum(CASE
              WHEN movement.event_type='expiry' THEN 0
              WHEN movement.event_type='credit'
                AND movement.expires_on IS NOT NULL
                AND movement.expires_on<=CAST(@as_of AS date) THEN 0
              WHEN movement.event_type='reversal' AND EXISTS (
                SELECT 1 FROM hr.employee_compensatory_leave_ledger source
                WHERE source.company_id=movement.company_id
                  AND source.id=movement.reverses_entry_id
                  AND source.event_type='credit'
                  AND source.expires_on IS NOT NULL
                  AND source.expires_on<=CAST(@as_of AS date)
              ) THEN 0
              WHEN movement.event_type IN ('consumption','consumption_reversal') AND EXISTS (
                SELECT 1
                FROM hr.employee_compensatory_leave_ledger source
                WHERE source.company_id=movement.company_id
                  AND source.id=COALESCE(movement.credit_entry_id,(
                    SELECT original.credit_entry_id
                    FROM hr.employee_compensatory_leave_ledger original
                    WHERE original.company_id=movement.company_id
                      AND original.id=movement.reverses_entry_id
                  ))
                  AND source.event_type='credit'
                  AND source.expires_on IS NOT NULL
                  AND source.expires_on<=CAST(@as_of AS date)
              ) THEN 0
              WHEN movement.effective_on<=CAST(@as_of AS date) THEN movement.minutes_delta
              ELSE 0 END),0)::bigint,
            count(*) FILTER (WHERE movement.effective_on<=CAST(@as_of AS date))::integer
          FROM hr.employee_compensatory_leave_ledger movement
          WHERE movement.company_id=CAST(@company AS uuid)
            AND movement.employee_id=CAST(@employee AS uuid)
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'as_of': _dateKey(asOfDate),
        },
      );
      return {
        'leave_type': 'compensatory',
        'balance': (rows.single[0] as int).toString(),
        'unit': 'minutes',
        'ledger_version': rows.single[1] as int,
        'as_of': asOf,
      };
    }
    final policies = await _policies(tx, company, employee, leaveType);
    final policy = _policyAt(policies, asOf);
    if (policy == null) throw const LeaveBalanceUnresolved();
    final history = await _readHistory(tx, company, employee, asOf);
    final resolved = await _resolveRule(
      tx,
      company: company,
      employee: employee,
      date: asOf,
      configuration: policy.configuration,
      history: history,
    );
    final pendingExpiry = await _hasPendingExpiry(
      tx,
      company: company,
      employee: employee,
      leaveType: leaveType,
      asOf: asOf,
    );
    if (pendingExpiry) throw const LeaveBalanceUnresolved();
    final rows = await tx.execute(
      Sql.named('''
        SELECT COALESCE(MAX(ledger_version),0),
          (array_agg(unit ORDER BY ledger_version DESC))[1],
          COALESCE(sum(amount) FILTER (WHERE effective_on<=CAST(@as_of AS date)),0)::numeric::text
        FROM hr.employee_leave_balance_ledger
        WHERE company_id=CAST(@company AS uuid) AND employee_id=CAST(@employee AS uuid)
          AND leave_type=@leave_type
      '''),
      parameters: {
        'company': company,
        'employee': employee,
        'leave_type': leaveType,
        'as_of': asOf,
      },
    );
    if (resolved == null) throw const LeaveBalanceUnresolved();
    if (resolved.rule.basisKind == 'scheduled_work_day') {
      await _validateScheduleHistory(
        tx,
        company: company,
        employee: employee,
        rule: resolved.rule,
        from: _dateKey(_periodStartFor(
          resolved.rule,
          policy.effectiveFrom,
          _date(asOf),
        )),
        to: asOf,
      );
    }
    final ledgerUnit = rows.single[1] as String?;
    if (ledgerUnit != null && ledgerUnit != resolved.rule.unit) {
      throw const LeaveBalanceUnresolved();
    }
    return {
      'leave_type': leaveType,
      'balance': rows.single[2] as String,
      'unit': ledgerUnit ?? resolved.rule.unit,
      'ledger_version': rows.single[0] as int,
      'as_of': asOf,
      'policy_version': policy.version,
      'policy_effective_from': policy.effectiveFrom,
    };
  });

  Future<Map<String, dynamic>> allocationCandidates({
    required String actor,
    required String company,
    required String employee,
    required String leaveType,
    required String effectiveOn,
  }) => pool.runTx((tx) async {
    if (leaveType == 'compensatory') throw const OperationConflict();
    await _actor(tx, actor);
    await _authorizeEmployee(
      tx, company, employee, manage: true, requireActive: true,
    );
    await _lockLedger(tx, company, employee, leaveType);
    final policies = await _policies(tx, company, employee, leaveType);
    final policy = _policyAt(policies, effectiveOn);
    if (policy == null) throw const LeaveBalanceUnresolved();
    final history = await _readHistory(tx, company, employee, effectiveOn);
    final selected = await _resolveRule(
      tx,
      company: company,
      employee: employee,
      date: effectiveOn,
      configuration: policy.configuration,
      history: history,
    );
    if (selected == null) throw const LeaveBalanceUnresolved();
    if (selected.rule.expiryMode != 'after_days') {
      throw const OperationConflict();
    }
    await _validateScheduleDay(
      tx,
      company: company,
      employee: employee,
      rule: selected.rule,
      date: effectiveOn,
    );
    final currentUnit = await _ledgerUnit(tx, company, employee, leaveType);
    if (currentUnit != null && currentUnit != selected.rule.unit) {
      throw const LeaveBalanceUnresolved();
    }
    final rows = await tx.execute(
      Sql.named('''
        SELECT l.id::text,
          (l.original_amount-COALESCE(
            sum(a.amount) FILTER (WHERE movement.effective_on<=CAST(@date AS date)),0
          ))::numeric::text,
          l.unit,l.effective_on::text,l.expires_on::text
        FROM hr.employee_leave_balance_lot l
        LEFT JOIN hr.employee_leave_balance_lot_allocation_net a
          ON a.company_id=l.company_id AND a.lot_id=l.id
        LEFT JOIN hr.employee_leave_balance_ledger movement
          ON movement.company_id=a.company_id AND movement.id=a.ledger_id
        WHERE l.company_id=CAST(@company AS uuid)
          AND l.employee_id=CAST(@employee AS uuid)
          AND l.leave_type=@leave_type
          AND l.unit=@unit
          AND l.effective_on<=CAST(@date AS date)
          AND (l.expires_on IS NULL OR l.expires_on>CAST(@date AS date))
        GROUP BY l.id,l.original_amount,l.unit,l.effective_on,l.expires_on
        HAVING l.original_amount>COALESCE(
          sum(a.amount) FILTER (WHERE movement.effective_on<=CAST(@date AS date)),0)
        ORDER BY l.effective_on,l.id
      '''),
      parameters: {
        'company': company,
        'employee': employee,
        'leave_type': leaveType,
        'unit': selected.rule.unit,
        'date': effectiveOn,
      },
    );
    return {
      'candidates': [
        for (final row in rows)
          {
            'lot_id': row[0], 'available': row[1], 'unit': row[2],
            'effective_on': row[3], 'expires_on': row[4],
          },
      ],
      'ledger_version': await _ledgerVersion(tx, company, employee, leaveType),
    };
  });

  /// Posts the exact minute allocations for one approved compensatory request.
  ///
  /// The leave approval transaction supplies explicit source-credit legs. This
  /// method does not choose a conversion, expiration period, or allocation
  /// order: callers must derive the exact minute total from the approved
  /// request and the company's explicit compensatory policy. The database
  /// trigger rechecks the employee, source credit, remaining balance, expiry,
  /// scope, and operation while the same transaction is open.
  Future<List<Map<String, dynamic>>> consumeCompensatoryWithinTransaction({
    required Session tx,
    required String actor,
    required String company,
    required String employee,
    required String leave,
    required String effectiveOn,
    required int leaveVersion,
    required int requestedMinutes,
    required String operation,
    required List<Map<String, dynamic>> allocations,
  }) async {
    if (allocations.isEmpty || leaveVersion < 1 || requestedMinutes < 1) {
      throw const OperationConflict();
    }
    _date(effectiveOn);
    await _actor(tx, actor);
    await tx.execute(
      Sql.named("SELECT set_config('hr.operation_id',@operation,true)"),
      parameters: {'operation': operation},
    );
    await _authorizeEmployee(tx, company, employee, manage: true);
    await _lockLedger(tx, company, employee, 'compensatory');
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
    final request = await tx.execute(
      Sql.named('''
        SELECT starts_on::text,ends_on::text FROM hr.employee_leave
        WHERE company_id=CAST(@company AS uuid)
          AND employee_id=CAST(@employee AS uuid)
          AND id=CAST(@leave AS uuid) AND leave_type='compensatory'
          AND status='approved' AND version=@version
          AND starts_on<=CAST(@date AS date) AND ends_on>=CAST(@date AS date)
        FOR KEY SHARE
      '''),
      parameters: {
        'company': company,
        'employee': employee,
        'leave': leave,
        'version': leaveVersion,
        'date': effectiveOn,
      },
    );
    if (request.length != 1 || request.single[0] != effectiveOn) {
      throw const OperationConflict();
    }
    final leaveEndsOn = request.single[1] as String;

    final seenCredits = <String>{};
    final rows = <Map<String, dynamic>>[];
    var allocatedMinutes = 0;
    for (final allocation in allocations) {
      final credit = allocation['credit_entry_id'];
      final minutes = allocation['minutes'];
      if (credit is! String ||
          !RegExp(
            r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
          ).hasMatch(credit) ||
          !seenCredits.add(credit.toLowerCase()) ||
          minutes is! int ||
          minutes <= 0) {
        throw const OperationConflict();
      }
      if (minutes > requestedMinutes - allocatedMinutes) {
        throw const OperationConflict();
      }
      allocatedMinutes += minutes;
      final eligibleCredit = await tx.execute(
        Sql.named('''
          SELECT id FROM hr.employee_compensatory_leave_ledger
          WHERE company_id=CAST(@company AS uuid)
            AND employee_id=CAST(@employee AS uuid)
            AND id=CAST(@credit AS uuid) AND event_type='credit'
            AND effective_on<=CAST(@date AS date)
            AND (expires_on IS NULL OR expires_on>CAST(@leave_ends AS date))
          FOR UPDATE
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'credit': credit,
          'date': effectiveOn,
          'leave_ends': leaveEndsOn,
        },
      );
      if (eligibleCredit.length != 1) throw const OperationConflict();
      final idempotencyKey =
          'compensatory-consumption:v1:$leave:${credit.toLowerCase()}';
      final inserted = await tx.execute(
        Sql.named('''
          INSERT INTO hr.employee_compensatory_leave_ledger(
            company_id,employee_id,event_type,minutes_delta,credit_entry_id,
            leave_id,effective_on,idempotency_key,operation_id,created_by)
          VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),'consumption',
            -@minutes,CAST(@credit AS uuid),CAST(@leave AS uuid),
            CAST(@date AS date),@idempotency,CAST(@operation AS uuid),
            CAST(@actor AS uuid))
          RETURNING id::text,minutes_delta
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'minutes': minutes,
          'credit': credit,
          'leave': leave,
          'date': effectiveOn,
          'idempotency': idempotencyKey,
          'operation': operation,
          'actor': actor,
        },
      );
      if (inserted.length != 1) throw const OperationConflict();
      rows.add({
        'id': inserted.single[0],
        'credit_entry_id': credit.toLowerCase(),
        'minutes': minutes,
      });
    }
    if (allocatedMinutes != requestedMinutes) {
      throw const OperationConflict();
    }
    return rows;
  }

  /// Restores minutes consumed by a cancelled compensatory leave as new
  /// append-only entries. Each original consumption is reversed at most once.
  Future<List<Map<String, dynamic>>> reverseCompensatoryConsumptionWithinTransaction({
    required Session tx,
    required String actor,
    required String company,
    required String employee,
    required String leave,
    required int cancelledLeaveVersion,
    required String effectiveOn,
    required String operation,
  }) async {
    if (cancelledLeaveVersion < 2) throw const OperationConflict();
    _date(effectiveOn);
    await _actor(tx, actor);
    await tx.execute(
      Sql.named("SELECT set_config('hr.operation_id',@operation,true)"),
      parameters: {'operation': operation},
    );
    await _authorizeEmployee(tx, company, employee, manage: true);
    await _lockLedger(tx, company, employee, 'compensatory');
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
    final cancelled = await tx.execute(
      Sql.named('''
        SELECT 1 FROM hr.employee_leave l
        JOIN hr.employee_leave_history h
          ON h.company_id=l.company_id AND h.employee_id=l.employee_id
          AND h.leave_id=l.id AND h.version=l.version
          AND h.previous_status='approved' AND h.new_status='cancelled'
        WHERE l.company_id=CAST(@company AS uuid)
          AND l.employee_id=CAST(@employee AS uuid)
          AND l.id=CAST(@leave AS uuid) AND l.leave_type='compensatory'
          AND l.status='cancelled' AND l.version=@version
        FOR KEY SHARE OF l
      '''),
      parameters: {
        'company': company,
        'employee': employee,
        'leave': leave,
        'version': cancelledLeaveVersion,
      },
    );
    if (cancelled.length != 1) throw const OperationConflict();
    final consumed = await tx.execute(
      Sql.named('''
        SELECT c.id::text,c.credit_entry_id::text,-c.minutes_delta
        FROM hr.employee_compensatory_leave_ledger c
        WHERE c.company_id=CAST(@company AS uuid)
          AND c.employee_id=CAST(@employee AS uuid)
          AND c.leave_id=CAST(@leave AS uuid)
          AND c.event_type='consumption'
          AND NOT EXISTS (
            SELECT 1 FROM hr.employee_compensatory_leave_ledger r
            WHERE r.company_id=c.company_id
              AND r.event_type='consumption_reversal'
              AND r.reverses_entry_id=c.id)
        ORDER BY c.credit_entry_id,c.id
        FOR UPDATE OF c
      '''),
      parameters: {
        'company': company,
        'employee': employee,
        'leave': leave,
      },
    );
    final rows = <Map<String, dynamic>>[];
    for (final consumption in consumed) {
      final id = consumption[0] as String;
      final credit = consumption[1] as String;
      final minutes = consumption[2] as int;
      final inserted = await tx.execute(
        Sql.named('''
          INSERT INTO hr.employee_compensatory_leave_ledger(
            company_id,employee_id,event_type,minutes_delta,credit_entry_id,
            leave_id,reverses_entry_id,effective_on,idempotency_key,
            operation_id,created_by)
          VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),
            'consumption_reversal',@minutes,CAST(@credit AS uuid),
            CAST(@leave AS uuid),CAST(@consumption AS uuid),CAST(@date AS date),
            @idempotency,CAST(@operation AS uuid),CAST(@actor AS uuid))
          RETURNING id::text
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'minutes': minutes,
          'credit': credit,
          'leave': leave,
          'consumption': id,
          'date': effectiveOn,
          'idempotency': 'compensatory-consumption-reversal:v1:$id',
          'operation': operation,
          'actor': actor,
        },
      );
      if (inserted.length != 1) throw const OperationConflict();
      rows.add({'id': inserted.single[0], 'reverses_id': id, 'minutes': minutes});
    }
    return rows;
  }

  Future<Map<String, dynamic>> accrue({
    required String actor,
    required String company,
    required String employee,
    required String operation,
    required int ledgerVersion,
    required String leaveType,
    required String throughDate,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    scopeEmployee: employee,
    scopePermissions: const ['employee.manage', 'employee.read_sensitive'],
    canonicalInput: jsonEncode([
      'employee.leave_balance.accrue',
      employee,
      leaveType,
      throughDate,
      ledgerVersion,
    ]),
    mutate: (tx) async {
      if (leaveType == 'compensatory') throw const OperationConflict();
      await _actor(tx, actor);
      await _lockLedger(tx, company, employee, leaveType);
      await _authorizeEmployee(tx, company, employee, manage: true);
      final currentVersion = await _ledgerVersion(tx, company, employee, leaveType);
      if (currentVersion != ledgerVersion) throw const OperationConflict();
      final policies = await _policies(tx, company, employee, leaveType);
      if (policies.isEmpty) throw const LeaveBalanceUnresolved();
      final firstConfigured = policies.where((policy) => policy.rules.isNotEmpty);
      if (firstConfigured.isEmpty) throw const LeaveBalanceUnresolved();
      final from = DateTime.parse('${firstConfigured.first.effectiveFrom}T00:00:00Z');
      final through = _date(throughDate);
      if (through.difference(from).inDays.abs() > _maxDays) {
        throw const LeaveBalanceUnresolved();
      }
      final history = await _readHistory(tx, company, employee, throughDate);
      final already = await tx.execute(
        Sql.named('''
          SELECT period_start::text,period_end::text,rule_id::text
          FROM hr.employee_leave_balance_ledger
          WHERE company_id=CAST(@company AS uuid) AND employee_id=CAST(@employee AS uuid)
            AND leave_type=@leave_type AND event_type='accrual'
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'leave_type': leaveType,
        },
      );
      final posted = {
        for (final row in already)
          '${row[0]}|${row[1]}|${row[2]}',
      };
      final existingLastPeriod = await tx.execute(
        Sql.named('''
          SELECT MAX(period_end) FILTER (WHERE event_type='accrual')::text,
            MAX(effective_on) FILTER (WHERE event_type='opening_balance')::text
          FROM hr.employee_leave_balance_ledger
          WHERE company_id=CAST(@company AS uuid) AND employee_id=CAST(@employee AS uuid)
            AND leave_type=@leave_type
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'leave_type': leaveType,
        },
      );
      var cursor = existingLastPeriod.single[0] == null
          ? from
          : _date(existingLastPeriod.single[0] as String).add(const Duration(days: 1));
      final openingDate = existingLastPeriod.single[1] as String?;
      if (openingDate != null) {
        if (openingDate.compareTo(throughDate) >= 0) {
          cursor = through.add(const Duration(days: 1));
        } else {
          final afterOpening = _date(openingDate).add(const Duration(days: 1));
          if (afterOpening.isAfter(cursor)) {
            final openingPolicy = _policyAt(policies, _dateKey(afterOpening));
            if (openingPolicy == null) {
              cursor = through.add(const Duration(days: 1));
            } else {
              final openingRule = await _resolveRule(
                tx,
                company: company,
                employee: employee,
                date: _dateKey(afterOpening),
                configuration: openingPolicy.configuration,
                history: history,
              );
              if (openingRule == null) throw const LeaveBalanceUnresolved();
              cursor = _nextPeriodStart(
                openingRule.rule,
                openingPolicy.effectiveFrom,
                afterOpening,
              );
            }
          }
        }
      }
      final entries = <Map<String, dynamic>>[];
      var count = 0;
      while (!cursor.isAfter(through)) {
        if (++count > _maxPeriods) throw const LeaveBalanceUnresolved();
        final policy = _policyAt(policies, _dateKey(cursor));
        if (policy == null) throw const LeaveBalanceUnresolved();
        final selected = await _resolveRule(
          tx,
          company: company,
          employee: employee,
          date: _dateKey(cursor),
          configuration: policy.configuration,
          history: history,
        );
        if (selected == null) throw const LeaveBalanceUnresolved();
        final period = _periodFor(selected.rule, policy.effectiveFrom, cursor);
        if (period.start != cursor) throw const LeaveBalanceUnresolved();
        if (period.end.isAfter(through)) break;
        await _processAutomaticEvents(
          tx,
          actor: actor,
          operation: operation,
          company: company,
          employee: employee,
          leaveType: leaveType,
          from: period.start,
          through: period.end,
          policies: policies,
          history: history,
          entries: entries,
        );
        final amount = await _accrualAmount(
          tx,
          company: company,
          employee: employee,
          policy: policy,
          rule: selected.rule,
          period: period,
          history: history,
        );
        final key = '${_dateKey(period.start)}|${_dateKey(period.end)}|${selected.rule.id}';
        Map<String, dynamic>? accrualEntry;
        if (!_isZeroAmount(amount) && !posted.contains(key)) {
          final row = await _appendEntry(
            tx,
            actor: actor,
            operation: operation,
            company: company,
            employee: employee,
            leaveType: leaveType,
            eventType: 'accrual',
            amount: amount,
            unit: selected.rule.unit,
            effectiveOn: _dateKey(period.end),
            periodStart: _dateKey(period.start),
            periodEnd: _dateKey(period.end),
            policyId: policy.id,
            policyVersion: policy.version,
            ruleId: selected.rule.id,
          );
          accrualEntry = <String, dynamic>{
            ...row,
            'balance': '',
          };
          entries.add(accrualEntry);
        }
        if (selected.rule.balanceCapMode == 'maximum_balance') {
          final capEntry = await _applyBalanceCap(
            tx,
            actor: actor,
            operation: operation,
            company: company,
            employee: employee,
            leaveType: leaveType,
            policy: policy,
            rule: selected.rule,
            effectiveOn: _dateKey(period.end),
            period: period,
          );
          if (capEntry != null) entries.add(capEntry);
        }
        if (accrualEntry != null) {
          accrualEntry['balance'] = await _balanceAt(
            tx,
            company: company,
            employee: employee,
            leaveType: leaveType,
            date: _dateKey(period.end),
          );
        }
        cursor = period.end.add(const Duration(days: 1));
      }
      if (!cursor.isAfter(through)) {
        await _processAutomaticEvents(
          tx,
          actor: actor,
          operation: operation,
          company: company,
          employee: employee,
          leaveType: leaveType,
          from: cursor,
          through: through,
          policies: policies,
          history: history,
          entries: entries,
        );
      }
      final version = await _ledgerVersion(tx, company, employee, leaveType);
      await _audit(
        tx,
        company: company,
        actor: actor,
        employee: employee,
        action: 'employee.leave_balance_accrued',
        details: {
          'leave_type': leaveType,
          'through_date': throughDate,
          'ledger_version': version,
          'entry_count': entries.length,
        },
      );
      return {
        'ledger_version': version,
        'entries': entries,
      };
    },
  );

  Future<Map<String, dynamic>> prepareOpening({
    required String actor,
    required String company,
    required String employee,
    required String operation,
    required String leaveType,
    required String amount,
    required String unit,
    required String effectiveOn,
    required Map<String, dynamic> source,
    required String reason,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    scopeEmployee: employee,
    scopePermissions: const ['employee.manage', 'employee.read_sensitive'],
    canonicalInput: jsonEncode([
      'employee.leave_balance.opening.prepare',
      employee,
      leaveType,
      amount,
      unit,
      effectiveOn,
      cipher.fingerprint(jsonEncode(source)),
      cipher.fingerprint(reason),
    ]),
    mutate: (tx) async {
      if (leaveType == 'compensatory') throw const OperationConflict();
      await _actor(tx, actor);
      await _authorizeEmployee(tx, company, employee, manage: true);
      // Serialize prepare requests for this employee/leave type so the
      // pending check remains authoritative under concurrent submissions.
      await _lockLedger(tx, company, employee, leaveType);
      if (await _ledgerVersion(tx, company, employee, leaveType) != 0) {
        throw const OperationConflict();
      }
      final pending = await tx.execute(
        Sql.named('''
          SELECT 1 FROM hr.employee_leave_balance_opening_request r
          WHERE r.company_id=CAST(@company AS uuid)
            AND r.employee_id=CAST(@employee AS uuid) AND r.leave_type=@leave_type
            AND NOT EXISTS (
              SELECT 1 FROM hr.employee_leave_balance_opening_review v
              WHERE v.company_id=r.company_id AND v.request_id=r.id)
          LIMIT 1
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'leave_type': leaveType,
        },
      );
      if (pending.isNotEmpty) throw const OperationConflict();
      final sourceCipher = await cipher.encrypt(source, company: company, employee: employee);
      final reasonCipher = await cipher.encrypt({'reason': reason}, company: company, employee: employee);
      final rows = await tx.execute(
        Sql.named('''
          INSERT INTO hr.employee_leave_balance_opening_request(
            company_id,employee_id,leave_type,amount,unit,effective_on,
            source_ciphertext,reason_ciphertext,submitted_by,operation_id)
          VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),@leave_type,
            CAST(@amount AS numeric),@unit,CAST(@effective_on AS date),@source,
            @reason,CAST(@actor AS uuid),CAST(@operation AS uuid))
          RETURNING id::text
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'leave_type': leaveType,
          'amount': amount,
          'unit': unit,
          'effective_on': effectiveOn,
          'source': sourceCipher,
          'reason': reasonCipher,
          'actor': actor,
          'operation': operation,
        },
      );
      final id = rows.single[0] as String;
      await _audit(
        tx,
        company: company,
        actor: actor,
        employee: employee,
        action: 'employee.leave_balance_opening_prepared',
        details: {'request_id': id, 'leave_type': leaveType},
      );
      return {
        'request': {
          'id': id,
          'status': 'pending',
          'leave_type': leaveType,
          'amount': amount,
          'unit': unit,
          'effective_on': effectiveOn,
        },
      };
    },
  );

  Future<Map<String, dynamic>> pendingOpenings({
    required String actor,
    required String company,
    required String employee,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    await _authorizeEmployee(tx, company, employee, manage: true);
    final rows = await tx.execute(
      Sql.named('''
        SELECT r.id::text,r.leave_type,r.amount::numeric::text,r.unit,
          r.effective_on::text,r.source_ciphertext,r.reason_ciphertext,
          r.submitted_by::text,r.created_at::text,
          (SELECT COALESCE(MAX(l.ledger_version),0)
            FROM hr.employee_leave_balance_ledger l
            WHERE l.company_id=r.company_id AND l.employee_id=r.employee_id
              AND l.leave_type=r.leave_type)
        FROM hr.employee_leave_balance_opening_request r
        WHERE r.company_id=CAST(@company AS uuid)
          AND r.employee_id=CAST(@employee AS uuid)
          AND NOT EXISTS (
            SELECT 1 FROM hr.employee_leave_balance_opening_review v
            WHERE v.company_id=r.company_id AND v.request_id=r.id)
        ORDER BY r.created_at,r.id
        LIMIT 6
      '''),
      parameters: {'company': company, 'employee': employee},
    );
    if (rows.length > leaveTypes.length) throw const OperationConflict();
    final requests = <Map<String, dynamic>>[];
    for (final row in rows) {
      try {
        final source = await cipher.decrypt(
          row[5] as List<int>,
          company: company,
          employee: employee,
        );
        final reason = await cipher.decrypt(
          row[6] as List<int>,
          company: company,
          employee: employee,
        );
        final kind = source['kind'];
        final reference = source['reference'];
        final text = reason['reason'];
        if (kind is! String || reference is! String || text is! String) {
          throw const LeaveBalanceUnresolved();
        }
        requests.add({
          'id': row[0],
          'leave_type': row[1],
          'amount': row[2],
          'unit': row[3],
          'effective_on': row[4],
          'source': {'kind': kind, 'reference': reference},
          'reason': text,
          'submitted_by': row[7],
          'submitted_at': row[8],
          'status': 'pending',
          'ledger_version': row[9] as int,
        });
      } on FormatException {
        throw const LeaveBalanceUnresolved();
      }
    }
    return {'requests': requests};
  });

  Future<Map<String, dynamic>> reviewOpening({
    required String actor,
    required String company,
    required String employee,
    required String requestId,
    required String operation,
    required int ledgerVersion,
    required String decision,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    scopeEmployee: employee,
    scopePermissions: const ['employee.manage', 'employee.read_sensitive'],
    canonicalInput: jsonEncode([
      'employee.leave_balance.opening.review',
      employee,
      requestId,
      ledgerVersion,
      decision,
    ]),
    mutate: (tx) async {
      await _actor(tx, actor);
      final request = await tx.execute(
        Sql.named('''
          SELECT id::text,leave_type,amount::numeric::text,unit,effective_on::text,
            source_ciphertext,reason_ciphertext,submitted_by::text
          FROM hr.employee_leave_balance_opening_request
          WHERE company_id=CAST(@company AS uuid) AND employee_id=CAST(@employee AS uuid)
            AND id=CAST(@request AS uuid)
          FOR UPDATE
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'request': requestId,
        },
      );
      if (request.isEmpty || request.single[7] == actor) {
        throw const OperationConflict();
      }
      final priorReview = await tx.execute(
        Sql.named('''
          SELECT decision FROM hr.employee_leave_balance_opening_review
          WHERE company_id=CAST(@company AS uuid) AND request_id=CAST(@request AS uuid)
        '''),
        parameters: {'company': company, 'request': requestId},
      );
      if (priorReview.isNotEmpty) throw const OperationConflict();
      await _lockLedger(tx, company, employee, request.single[1] as String);
      final leaveType = request.single[1] as String;
      final currentVersion = await _ledgerVersion(tx, company, employee, leaveType);
      if (currentVersion != ledgerVersion) throw const OperationConflict();
      await _authorizeEmployee(tx, company, employee, manage: true);
      Map<String, dynamic>? entry;
      int? nextVersion;
      String balance = await _balanceAt(
        tx,
        company: company,
        employee: employee,
        leaveType: leaveType,
        date: request.single[4] as String,
      );
      if (decision == 'approve') {
        if (currentVersion != 0) throw const OperationConflict();
        final id = await _insertLedger(
          tx,
          actor: actor,
          operation: operation,
          company: company,
          employee: employee,
          leaveType: leaveType,
          eventType: 'opening_balance',
          amount: request.single[2] as String,
          unit: request.single[3] as String,
          effectiveOn: request.single[4] as String,
          ledgerVersion: 1,
          openingRequestId: requestId,
          sourceCipher: request.single[5] as List<int>,
          reasonCipher: request.single[6] as List<int>,
        );
        nextVersion = 1;
        balance = await _balanceAt(
          tx,
          company: company,
          employee: employee,
          leaveType: leaveType,
          date: request.single[4] as String,
        );
        entry = {
          'id': id,
          'event_type': 'opening_balance',
          'effective_on': request.single[4],
          'amount': request.single[2],
          'unit': request.single[3],
          'ledger_version': nextVersion,
        };
      }
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.employee_leave_balance_opening_review(
            company_id,employee_id,request_id,decision,ledger_version,
            reviewed_by,operation_id)
          VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),
            CAST(@request AS uuid),@decision,@version,CAST(@actor AS uuid),
            CAST(@operation AS uuid))
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'request': requestId,
          'decision': decision == 'approve' ? 'approved' : 'rejected',
          'version': nextVersion,
          'actor': actor,
          'operation': operation,
        },
      );
      await _audit(
        tx,
        company: company,
        actor: actor,
        employee: employee,
        action: decision == 'approve'
            ? 'employee.leave_balance_opening_approved'
            : 'employee.leave_balance_opening_rejected',
        details: {'request_id': requestId, 'leave_type': leaveType},
      );
      return {
        'request': {
          'id': requestId,
          'status': decision == 'approve' ? 'approved' : 'rejected',
        },
        if (entry != null) 'entry': entry,
        'balance': balance,
        'ledger_version': nextVersion ?? currentVersion,
      };
    },
  );

  Future<Map<String, dynamic>> adjust({
    required String actor,
    required String company,
    required String employee,
    required String operation,
    required int ledgerVersion,
    required String leaveType,
    required String amount,
    required String unit,
    required String effectiveOn,
    required Map<String, dynamic> source,
    required String reason,
    List<Map<String, String>>? allocations,
    bool autoAllocateExpiringLots = false,
    Session? withinTransaction,
    String? approvedLeaveId,
    String? expectedPolicyId,
    int? expectedPolicyVersion,
    String? expectedRuleId,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    withinTransaction: withinTransaction,
    permission: 'employee.manage',
    scopePermissions: const ['employee.manage', 'employee.read_sensitive'],
    resolveScopeBranches: (tx) async {
      if (leaveType == 'compensatory') throw const OperationConflict();
      if (approvedLeaveId == null) {
        if (expectedPolicyId != null || expectedPolicyVersion != null ||
            expectedRuleId != null) {
          throw const OperationConflict();
        }
      } else if (withinTransaction == null ||
          !amount.startsWith('-') ||
          !autoAllocateExpiringLots ||
          allocations != null ||
          expectedPolicyId == null ||
          expectedPolicyVersion == null ||
          expectedPolicyVersion < 1 ||
          expectedRuleId == null ||
          !RegExp(
            r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
          ).hasMatch(approvedLeaveId)) {
        throw const OperationConflict();
      }
      final scoped = await tx.execute(
        Sql.named('''
          SELECT branch_id::text
          FROM hr.lock_authorized_employee(
            CAST(@company AS uuid),CAST(@employee AS uuid),
            ARRAY['employee.manage','employee.read_sensitive']::text[])
        '''),
        parameters: {'company': company, 'employee': employee},
      );
      if (scoped.isEmpty) throw const OperationDenied();
      final employeeStatus = await tx.execute(
        Sql.named('''
          SELECT status
          FROM hr.employee
          WHERE company_id=CAST(@company AS uuid)
            AND id=CAST(@employee AS uuid) AND archived_at IS NULL
        '''),
        parameters: {'company': company, 'employee': employee},
      );
      if (employeeStatus.isEmpty ||
          (employeeStatus.single[0] != 'active' &&
              (approvedLeaveId == null ||
                  employeeStatus.single[0] != 'suspended'))) {
        throw const OperationConflict();
      }
      if (approvedLeaveId != null) {
        final approvedLeave = await tx.execute(
          Sql.named('''
            SELECT 1 FROM hr.employee_leave
            WHERE company_id=CAST(@company AS uuid)
              AND employee_id=CAST(@employee AS uuid)
              AND id=CAST(@leave AS uuid) AND leave_type=@leave_type
              AND status='approved'
              AND starts_on<=CAST(@effective_on AS date)
              AND ends_on>=CAST(@effective_on AS date)
            FOR KEY SHARE
          '''),
          parameters: {
            'company': company,
            'employee': employee,
            'leave': approvedLeaveId,
            'leave_type': leaveType,
            'effective_on': effectiveOn,
          },
        );
        if (approvedLeave.length != 1) throw const OperationConflict();
      }
      final branch = scoped.single[0] as String?;
      return branch == null ? null : [branch];
    },
    canonicalInput: jsonEncode([
      'employee.leave_balance.adjust',
      employee,
      ledgerVersion,
      leaveType,
      amount,
      unit,
      effectiveOn,
      cipher.fingerprint(jsonEncode(source)),
      cipher.fingerprint(reason),
      if (autoAllocateExpiringLots) true,
      if (approvedLeaveId != null)
        ['approved_leave', approvedLeaveId, expectedPolicyId,
          expectedPolicyVersion, expectedRuleId],
      (allocations ?? const <Map<String, String>>[])
          .map((item) => [item['lot_id']!, item['amount']!])
          .toList()
        ..sort((a, b) => a.first.compareTo(b.first)),
    ]),
    mutate: (tx) async {
      await _actor(tx, actor);
      await _lockLedger(tx, company, employee, leaveType);
      await _authorizeEmployee(
        tx, company, employee, manage: true,
        requireActive: approvedLeaveId == null,
      );
      final version = await _ledgerVersion(tx, company, employee, leaveType);
      if (version != ledgerVersion) throw const OperationConflict();
      final latestEffectiveOn = await _latestEffectiveOn(
        tx,
        company,
        employee,
        leaveType,
      );
      if (latestEffectiveOn != null && effectiveOn.compareTo(latestEffectiveOn) < 0) {
        throw const OperationConflict();
      }
      if (await _hasPendingExpiry(
        tx,
        company: company,
        employee: employee,
        leaveType: leaveType,
        asOf: effectiveOn,
      )) {
        throw const LeaveBalanceUnresolved();
      }
      final asOf = await _balanceAt(
        tx,
        company: company,
        employee: employee,
        leaveType: leaveType,
        date: effectiveOn,
      );
      final currentUnit = await _ledgerUnit(tx, company, employee, leaveType);
      if (currentUnit != null && currentUnit != unit) {
        throw const OperationConflict();
      }
      final policies = await _policies(tx, company, employee, leaveType);
      final policy = _policyAt(policies, effectiveOn);
      if (policy == null) throw const LeaveBalanceUnresolved();
      final history = await _readHistory(tx, company, employee, effectiveOn);
      final selected = await _resolveRule(
        tx,
        company: company,
        employee: employee,
        date: effectiveOn,
        configuration: policy.configuration,
        history: history,
      );
      if (selected == null) throw const LeaveBalanceUnresolved();
      if (selected.rule.unit != unit) throw const OperationConflict();
      if (approvedLeaveId != null &&
          (policy.id != expectedPolicyId ||
              policy.version != expectedPolicyVersion ||
              selected.rule.id != expectedRuleId ||
              selected.serviceState != 'in_service' ||
              !selected.rule.eligibleServiceStates.contains('in_service'))) {
        throw const OperationConflict();
      }
      String? approvedLeaveEndsOn;
      if (approvedLeaveId != null) {
        final approvedLeave = await tx.execute(
          Sql.named('''
            SELECT ends_on::text FROM hr.employee_leave
            WHERE company_id=CAST(@company AS uuid)
              AND employee_id=CAST(@employee AS uuid)
              AND id=CAST(@leave AS uuid) AND leave_type=@leave_type
              AND status='approved'
              AND starts_on<=CAST(@effective_on AS date)
              AND ends_on>=CAST(@effective_on AS date)
            FOR KEY SHARE
          '''),
          parameters: {
            'company': company,
            'employee': employee,
            'leave': approvedLeaveId,
            'leave_type': leaveType,
            'effective_on': effectiveOn,
          },
        );
        if (approvedLeave.length != 1) throw const OperationConflict();
        approvedLeaveEndsOn = approvedLeave.single[0] as String;
      }
      final requiresAllocations = amount.startsWith('-') &&
          selected.rule.expiryMode == 'after_days';
      if (autoAllocateExpiringLots && allocations != null) {
        throw const OperationConflict();
      }
      if (requiresAllocations &&
          !autoAllocateExpiringLots &&
          (allocations == null || allocations.isEmpty)) {
        throw const OperationConflict();
      }
      if (allocations != null && !requiresAllocations) {
        throw const OperationConflict();
      }
      var ledgerAllocations = allocations;
      if (requiresAllocations && autoAllocateExpiringLots) {
        // Compute FIFO allocations after the ledger lock, using only lots
        // eligible on the debit date. Expiring balances require full coverage.
        final availableLots = await _eligibleLots(
          tx,
          company,
          employee,
          leaveType,
          effectiveOn,
          mustCoverThrough: approvedLeaveEndsOn,
        );
        final absoluteAmount = await _absoluteNumeric(tx, amount);
        if (await _compareNumeric(tx, absoluteAmount, '0') <= 0) {
          throw const OperationConflict();
        }
        final available = await _sumLotAmounts(tx, availableLots);
        if (await _compareNumeric(tx, available, absoluteAmount) < 0) {
          throw const OperationConflict();
        }
        ledgerAllocations = await _oldestAllocations(
          tx,
          availableLots,
          absoluteAmount,
        );
      }
      if (requiresAllocations) {
        final allocatedTotal = await _sumAllocationAmounts(tx, ledgerAllocations!);
        final absoluteAmount = await _absoluteNumeric(tx, amount);
        if (await _compareNumeric(tx, allocatedTotal, absoluteAmount) != 0) {
          throw const OperationConflict();
        }
      }
      if (amount.startsWith('-') && !requiresAllocations) {
        final availableLots = await _eligibleLots(
          tx,
          company,
          employee,
          leaveType,
          effectiveOn,
          mustCoverThrough: approvedLeaveEndsOn,
        );
        final available = await _sumLotAmounts(tx, availableLots);
        final absoluteAmount = await _absoluteNumeric(tx, amount);
        final target = await _minimumNumeric(tx, available, absoluteAmount);
        if (await _compareNumeric(tx, target, '0') > 0) {
          ledgerAllocations = await _oldestAllocations(
            tx,
            availableLots,
            target,
          );
        } else {
          ledgerAllocations = const [];
        }
      }
      await _validateScheduleDay(
        tx,
        company: company,
        employee: employee,
        rule: selected.rule,
        date: effectiveOn,
      );
      final resulting = await _addNumeric(tx, asOf, amount);
      final maxDebt = selected.rule.negativeBalanceMode == 'forbidden'
          ? '0'
          : selected.rule.maximumDebt!;
      if (amount.startsWith('-')) {
        final allowed = await tx.execute(
          Sql.named('SELECT CAST(@balance AS numeric)>=-CAST(@debt AS numeric)'),
          parameters: {'balance': resulting, 'debt': maxDebt},
        );
        if (allowed.single[0] != true) throw const OperationConflict();
      }
      final sourceCipher = await cipher.encrypt(source, company: company, employee: employee);
      final reasonCipher = await cipher.encrypt({'reason': reason}, company: company, employee: employee);
      final id = await _insertLedger(
        tx,
        actor: actor,
        operation: operation,
        company: company,
        employee: employee,
        leaveType: leaveType,
        eventType: 'adjustment',
        amount: amount,
        unit: unit,
        effectiveOn: effectiveOn,
        ledgerVersion: version + 1,
        allocationPolicyId: amount.startsWith('-') ? policy.id : null,
        allocationPolicyVersion: amount.startsWith('-') ? policy.version : null,
        allocationRuleId: amount.startsWith('-') ? selected.rule.id : null,
        sourceCipher: sourceCipher,
        reasonCipher: reasonCipher,
      );
      if (ledgerAllocations != null) {
        for (final allocation in ledgerAllocations) {
          await _insertAllocation(
            tx,
            actor: actor,
            operation: operation,
            company: company,
            employee: employee,
            leaveType: leaveType,
            reductionLedgerId: id,
            lotId: allocation['lot_id']!,
            amount: allocation['amount']!,
          );
        }
      }
      final balance = await _balanceAt(
        tx,
        company: company,
        employee: employee,
        leaveType: leaveType,
        date: effectiveOn,
      );
      await _audit(
        tx,
        company: company,
        actor: actor,
        employee: employee,
        action: 'employee.leave_balance_adjusted',
        details: {'id': id, 'leave_type': leaveType, 'ledger_version': version + 1},
      );
      return {
        'entry': {
          'id': id,
          'event_type': 'adjustment',
          'effective_on': effectiveOn,
          'amount': amount,
          'unit': unit,
          'ledger_version': version + 1,
        },
        'balance': balance,
        'ledger_version': version + 1,
      };
    },
  );

  /// Reverses the recorded effects of a cancellation inside its transaction.
  /// The caller has locked the employee and appended the cancellation history.
  /// The outer operation receipt covers the two ledgers and the restorations.
  Future<Map<String, dynamic>?> reverseApprovedLeaveWithinTransaction(
    Session tx, {
    required String actor,
    required String company,
    required String employee,
    required String leave,
    required String leaveType,
    required int cancelledLeaveVersion,
    required String operation,
    required String effectiveOn,
  }) async {
    if (leaveType == 'compensatory') throw const OperationConflict();
    _date(effectiveOn);
    await _authorizeEmployee(tx, company, employee, manage: true);
    await _lockLedger(tx, company, employee, leaveType);
    final scope = {
      'company': company,
      'employee': employee,
      'leave': leave,
      'leave_type': leaveType,
    };
    final records = await tx.execute(
      Sql.named('''
        SELECT approval.approval_balance_consumption,
          consumption.id::text, debit.id::text, debit.unit,
          debit.effective_on::text, link.debit_ledger_id::text,
          debit.amount::numeric::text,debit.allocation_required
        FROM hr.employee_leave request
        JOIN hr.employee_leave_history approval
          ON approval.company_id=request.company_id
          AND approval.employee_id=request.employee_id
          AND approval.leave_id=request.id
          AND approval.version=request.version-1
          AND approval.previous_status='pending'
          AND approval.new_status='approved'
        LEFT JOIN hr.employee_leave_consumption_ledger consumption
          ON consumption.company_id=request.company_id
          AND consumption.employee_id=request.employee_id
          AND consumption.leave_id=request.id
          AND consumption.event_type='consumption'
        LEFT JOIN hr.employee_leave_balance_debit_link link
          ON link.company_id=request.company_id
          AND link.employee_id=request.employee_id
          AND link.leave_type=request.leave_type AND link.leave_id=request.id
        LEFT JOIN hr.employee_leave_balance_ledger debit
          ON debit.company_id=link.company_id
          AND debit.employee_id=link.employee_id
          AND debit.leave_type=link.leave_type AND debit.id=link.debit_ledger_id
          AND consumption.id=link.consumption_id
          AND debit.event_type='adjustment' AND debit.amount=-consumption.amount
          AND debit.unit=consumption.unit
          AND debit.effective_on=consumption.effective_on
        WHERE request.company_id=CAST(@company AS uuid)
          AND request.employee_id=CAST(@employee AS uuid)
          AND request.id=CAST(@leave AS uuid) AND request.leave_type=@leave_type
          AND request.status='cancelled' AND request.version=@version
      '''),
      parameters: {...scope, 'version': cancelledLeaveVersion},
    );
    if (records.length != 1) throw const OperationConflict();
    final approvalConsumed = records.single[0] as bool?;
    final consumption = records.single[1] as String?;
    final debit = records.single[2] as String?;
    final linkedDebit = records.single[5] as String?;
    if (consumption == null && linkedDebit == null) {
      final proof = await tx.execute(
        Sql.named('''
          SELECT hr.leave_approval_is_non_consuming(
            CAST(@company AS uuid),CAST(@employee AS uuid),CAST(@leave AS uuid),
            @approved_version)
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'leave': leave,
          'approved_version': cancelledLeaveVersion - 1,
        },
      );
      if (proof.single[0] == true) return null;
      throw const OperationConflict();
    }
    if (approvalConsumed == false || consumption == null || debit == null) {
      throw const OperationConflict();
    }

    final debitDate = records.single[4] as String;
    final debitAmount = records.single[6] as String;
    final allocationRequired = records.single[7] as bool;
    final latestEffectiveOn = await _latestEffectiveOn(
      tx, company, employee, leaveType,
    );
    if (effectiveOn.compareTo(debitDate) < 0 || latestEffectiveOn == null ||
        effectiveOn.compareTo(latestEffectiveOn) < 0) {
      throw const OperationConflict();
    }

    final boundedResetCrossed = await _requirePostedCarryoverResets(
      tx,
      company: company,
      employee: employee,
      leaveType: leaveType,
      debitDate: debitDate,
      effectiveOn: effectiveOn,
    );
    final restoration = await _provableLeaveReversalAllocations(
      tx,
      company: company,
      employee: employee,
      leaveType: leaveType,
      debit: debit,
      debitAmount: debitAmount,
      allocationRequired: allocationRequired,
      effectiveOn: effectiveOn,
      allowLotRestoration: !boundedResetCrossed,
    );
    final reversal = await LeaveConsumptionLedger(pool).reverseConsumption(
      actor: actor,
      company: company,
      employee: employee,
      leave: leave,
      cancelledLeaveVersion: cancelledLeaveVersion,
      consumptionId: consumption,
      operation: operation,
      reversalEffectiveOn: effectiveOn,
      withinTransaction: tx,
    );
    final consumptionReversal = reversal['id'] as String;
    final version = await _ledgerVersion(tx, company, employee, leaveType) + 1;
    final balanceReversal = await _insertLedger(
      tx,
      actor: actor,
      operation: operation,
      company: company,
      employee: employee,
      leaveType: leaveType,
      eventType: 'leave_reversal',
      amount: restoration.balanceCredit,
      unit: records.single[3] as String,
      effectiveOn: effectiveOn,
      ledgerVersion: version,
      reversesLedgerId: debit,
      consumptionReversalId: consumptionReversal,
    );
    for (final allocation in restoration.allocations) {
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.employee_leave_balance_lot_allocation_reversal(
            company_id,employee_id,leave_type,original_allocation_id,
            reversal_ledger_id,lot_id,amount,restored_amount,operation_id,
            allocated_by)
          VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),@leave_type,
            CAST(@original_allocation AS uuid),CAST(@reversal AS uuid),
            CAST(@lot AS uuid),CAST(@amount AS numeric),
            CAST(@restored_amount AS numeric),CAST(@operation AS uuid),
            CAST(@actor AS uuid))
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'leave_type': leaveType,
          'original_allocation': allocation['original_allocation_id'],
          'reversal': balanceReversal,
          'lot': allocation['lot_id'],
          'amount': allocation['amount'],
          'restored_amount': allocation['restored_amount'],
          'operation': operation,
          'actor': actor,
        },
      );
    }
    await _audit(
      tx,
      company: company,
      actor: actor,
      employee: employee,
      action: 'employee.leave_balance_reversed',
      details: {
        'id': balanceReversal,
        'reverses_id': debit,
        'leave_id': leave,
        'leave_type': leaveType,
        'ledger_version': version,
      },
    );
    return {
      'balance_ledger_version': version,
      'consumption_reversal_id': consumptionReversal,
    };
  }

  Future<bool> _requirePostedCarryoverResets(
    Session tx, {
    required String company,
    required String employee,
    required String leaveType,
    required String debitDate,
    required String effectiveOn,
  }) async {
    final from = _date(debitDate);
    final through = _date(effectiveOn);
    if (from.isAfter(through)) return false;
    if (through.difference(from).inDays > _maxDays) {
      throw const OperationConflict();
    }
    try {
      final policies = await _policies(tx, company, employee, leaveType);
      final debitPolicy = _policyAt(policies, debitDate);
      if (debitPolicy == null) throw const OperationConflict();
      final relevant = policies.where(
        (policy) =>
            policy.effectiveFrom.compareTo(debitPolicy.effectiveFrom) >= 0 &&
            policy.effectiveFrom.compareTo(effectiveOn) <= 0,
      ).toList();
      if (relevant.isEmpty) throw const OperationConflict();
      // Migration 162 must fail closed when employee-group applicability is
      // unavailable at the database guard. Mirror its company/type-wide
      // policy check so the application does not attempt a positive restore
      // that the trigger must reject.
      final companyPolicy = await tx.execute(
        Sql.named('''
          SELECT EXISTS (
            SELECT 1 FROM hr.company_leave_balance_policy p
            WHERE p.company_id=CAST(@company AS uuid)
              AND p.leave_type=@leave_type
              AND p.effective_from<=CAST(@effective_on AS date)
              AND (p.effective_from>CAST(@debit_date AS date) OR p.id=(
                SELECT before_debit.id
                FROM hr.company_leave_balance_policy before_debit
                WHERE before_debit.company_id=p.company_id
                  AND before_debit.leave_type=p.leave_type
                  AND before_debit.effective_from<=CAST(@debit_date AS date)
                ORDER BY before_debit.effective_from DESC,
                  before_debit.version DESC
                LIMIT 1
              ))
              AND (
                jsonb_typeof(p.configuration->'rules') IS DISTINCT FROM 'array'
                OR jsonb_array_length(CASE
                  WHEN jsonb_typeof(p.configuration->'rules')='array'
                    THEN p.configuration->'rules' ELSE '[]'::jsonb END)=0
                OR EXISTS (
                  SELECT 1
                  FROM jsonb_array_elements(CASE
                    WHEN jsonb_typeof(p.configuration->'rules')='array'
                      THEN p.configuration->'rules' ELSE '[{}]'::jsonb END)
                    AS rule_record(rule)
                  WHERE COALESCE(
                    rule_record.rule->'carryover'->>'mode','')<>'all'
                )
              )
          )
        '''),
        parameters: {
          'company': company,
          'leave_type': leaveType,
          'debit_date': debitDate,
          'effective_on': effectiveOn,
        },
      );
      var boundedResetCrossed = companyPolicy.single[0] == true;
      for (final date in _resetDates(from, through, relevant)) {
        final policy = _policyAt(relevant, _dateKey(date));
        if (policy == null) throw const OperationConflict();
        final dateKey = _dateKey(date);
        final history = await _readHistory(tx, company, employee, dateKey);
        final selected = await _resolveRule(
          tx,
          company: company,
          employee: employee,
          date: dateKey,
          configuration: policy.configuration,
          history: history,
        );
        if (selected == null) throw const OperationConflict();
        final rule = selected.rule;
        if (rule.carryoverMode == 'all' || !_isResetAnchor(rule, policy, date)) {
          continue;
        }
        // Point-in-time employee-group/rule applicability is not provable for
        // a same-day reset from the current ledger snapshot. Treat every
        // bounded anchor as a reconciliation boundary and never restore its
        // pre-reset lot allocations.
        boundedResetCrossed = true;
        if (date.isAtSameMomentAs(_date(debitDate))) continue;
        if (await _hasNonAccrualCarryoverSource(
          tx,
          company: company,
          employee: employee,
          leaveType: leaveType,
          asOf: dateKey,
        )) {
          throw const OperationConflict();
        }
        final lots = await _eligibleLots(
          tx,
          company,
          employee,
          leaveType,
          dateKey,
          accrualOnly: true,
        );
        final total = await _sumLotAmounts(tx, lots);
        final allowed = rule.carryoverMode == 'none'
            ? '0'
            : rule.carryoverMaximum!;
        if (await _compareNumeric(tx, total, allowed) <= 0) continue;

        final reset = await tx.execute(
          Sql.named('''
            SELECT EXISTS (
              SELECT 1 FROM hr.employee_leave_balance_ledger
              WHERE company_id=CAST(@company AS uuid)
                AND employee_id=CAST(@employee AS uuid)
                AND leave_type=@leave_type
                AND event_type='carryover_expiry'
                AND effective_on=CAST(@date AS date)
            )
          '''),
          parameters: {
            'company': company,
            'employee': employee,
            'leave_type': leaveType,
            'date': dateKey,
          },
        );
        if (reset.single[0] != true) throw const OperationConflict();
      }
      return boundedResetCrossed;
    } on LeaveBalanceUnresolved {
      throw const OperationConflict();
    }
  }

  Future<({String balanceCredit, List<Map<String, String>> allocations})>
      _provableLeaveReversalAllocations(
    Session tx, {
    required String company,
    required String employee,
    required String leaveType,
    required String debit,
    required String debitAmount,
    required bool allocationRequired,
    required String effectiveOn,
    required bool allowLotRestoration,
  }) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT a.id::text,a.lot_id::text,a.amount::numeric::text,
          lot.original_amount::numeric::text,lot.expires_on::text,
          source.event_type,
          (lot.original_amount-COALESCE(sum(net.amount) FILTER (
            WHERE movement.effective_on<=CAST(@effective_on AS date)),0))::numeric::text
        FROM hr.employee_leave_balance_lot_allocation a
        JOIN hr.employee_leave_balance_lot lot
          ON lot.company_id=a.company_id AND lot.employee_id=a.employee_id
          AND lot.leave_type=a.leave_type AND lot.id=a.lot_id
        JOIN hr.employee_leave_balance_ledger source
          ON source.company_id=lot.company_id AND source.id=lot.source_ledger_id
        LEFT JOIN hr.employee_leave_balance_lot_allocation_net net
          ON net.company_id=a.company_id AND net.employee_id=a.employee_id
          AND net.leave_type=a.leave_type AND net.lot_id=a.lot_id
        LEFT JOIN hr.employee_leave_balance_ledger movement
          ON movement.company_id=net.company_id
          AND movement.employee_id=net.employee_id
          AND movement.leave_type=net.leave_type
          AND movement.id=net.ledger_id
        WHERE a.company_id=CAST(@company AS uuid)
          AND a.employee_id=CAST(@employee AS uuid)
          AND a.leave_type=@leave_type
          AND a.reduction_ledger_id=CAST(@debit AS uuid)
        GROUP BY a.id,a.lot_id,a.amount,lot.id,lot.original_amount,
          lot.expires_on,lot.effective_on,source.event_type
        ORDER BY lot.effective_on,lot.id,a.id
      '''),
      parameters: {
        'company': company,
        'employee': employee,
        'leave_type': leaveType,
        'debit': debit,
        'effective_on': effectiveOn,
      },
    );
    var allocated = '0';
    var restored = '0';
    final allocations = <Map<String, String>>[];
    for (final row in rows) {
      final allocationAmount = row[2] as String;
      final originalAmount = row[3] as String;
      final expiresOn = row[4] as String?;
      final sourceEvent = row[5] as String;
      final capacity = row[6] as String;
      if (sourceEvent != 'accrual' ||
          await _compareNumeric(tx, allocationAmount, '0') <= 0 ||
          await _compareNumeric(tx, capacity, '0') < 0 ||
          await _compareNumeric(tx, capacity, originalAmount) > 0) {
        throw const OperationConflict();
      }
      allocated = await _addNumeric(tx, allocated, allocationAmount);
      final expired = expiresOn != null && expiresOn.compareTo(effectiveOn) <= 0;
      final restorable = !allowLotRestoration || expired
          ? '0'
          : await _minimumNumeric(tx, allocationAmount, capacity);
      restored = await _addNumeric(tx, restored, restorable);
      allocations.add({
        'original_allocation_id': row[0] as String,
        'lot_id': row[1] as String,
        'amount': allocationAmount,
        'restored_amount': restorable,
      });
    }
    final absoluteDebit = await _absoluteNumeric(tx, debitAmount);
    if (await _compareNumeric(tx, allocated, absoluteDebit) > 0) {
      throw const OperationConflict();
    }
    if (allocationRequired &&
        await _compareNumeric(tx, allocated, absoluteDebit) != 0) {
      throw const OperationConflict();
    }
    final unallocatedDebt = await _subtractNumeric(tx, absoluteDebit, allocated);
    return (
      balanceCredit: await _addNumeric(tx, unallocatedDebt, restored),
      allocations: allocations,
    );
  }

  Future<List<_PolicyVersion>> _policies(
    Session tx,
    String company,
    String employee,
    String leaveType,
  ) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT id::text,version,effective_from::text,configuration
        FROM hr.leave_balance_policies_for_employee(
          CAST(@company AS uuid),CAST(@employee AS uuid),@leave_type)
      '''),
      parameters: {
        'company': company,
        'employee': employee,
        'leave_type': leaveType,
      },
    );
    final result = <_PolicyVersion>[];
    for (final row in rows) {
      late final Map<String, dynamic> decoded;
      late final List<LeaveBalanceRule> rules;
      try {
        final raw = row[3] is String ? jsonDecode(row[3] as String) : row[3];
        if (raw is! Map || raw.keys.any((key) => key is! String)) {
          throw const LeaveBalanceConfiguration();
        }
        decoded = Map<String, dynamic>.from(raw);
        rules = LeaveBalanceRule.parse(
          decoded,
          allowMinutes: leaveType == 'compensatory',
        );
        LeaveBalanceRule.validateEffectiveBoundary(row[2] as String, rules);
      } on FormatException {
        throw const LeaveBalanceUnresolved();
      } on TypeError {
        // A legacy or malformed row that cannot be decoded into the policy
        // contract is unresolved; do not let a cast error bypass the
        // fail-closed balance and reconciliation paths.
        throw const LeaveBalanceUnresolved();
      } on ArgumentError {
        throw const LeaveBalanceUnresolved();
      }
      result.add(_PolicyVersion(
        id: row[0] as String,
        version: row[1] as int,
        effectiveFrom: row[2] as String,
        configuration: decoded,
        consumesBalance: LeaveBalanceRule.consumesBalance(decoded),
        rules: rules,
      ));
    }
    for (var index = 1; index < result.length; index++) {
      try {
        LeaveBalanceRule.validateEffectiveBoundary(
          result[index].effectiveFrom,
          result[index - 1].rules,
          priorAnchor: result[index - 1].effectiveFrom,
        );
      } on FormatException {
        throw const LeaveBalanceUnresolved();
      }
    }
    return result;
  }

  _PolicyVersion? _policyAt(List<_PolicyVersion> values, String onDate) {
    _PolicyVersion? found;
    for (final value in values) {
      if (value.effectiveFrom.compareTo(onDate) <= 0) found = value;
    }
    return found;
  }

  Future<_ResolvedRule?> _resolveRule(
    Session tx, {
    required String company,
    required String employee,
    required String date,
    required Map<String, dynamic> configuration,
    _HistoryContext? history,
    bool allowNoMatch = false,
  }) async {
    if (LeaveBalanceRule.consumesBalance(configuration) != true) {
      throw const LeaveBalanceUnresolved();
    }
    final rules = LeaveBalanceRule.parse(configuration, allowMinutes: true);
    if (rules.isEmpty) throw const LeaveBalanceUnresolved();
    final context = history ?? await _readHistory(tx, company, employee, date);
    final serviceState = context.serviceStateOn(date);
    if (serviceState == null) throw const LeaveBalanceUnresolved();
    final contractEligibility = await _contractEligibilityAsOf(
      tx,
      company: company,
      employee: employee,
      date: date,
      rules: rules,
    );
    final matching = <LeaveBalanceRule>[];
    int? highestUnknownPriority;
    for (final rule in rules) {
      if (!rule.eligibleServiceStates.contains(serviceState)) continue;
      final match = switch (rule.selectorKind) {
        'company' => true,
        'employee' => rule.selectorId == employee.toLowerCase(),
        'grade' => context.assignmentOn(context.grades, date) == null
            ? null
            : context.assignmentOn(context.grades, date) == rule.selectorId,
        'employment_type' => context.assignmentOn(context.employmentTypes, date) == null
            ? null
            : context.assignmentOn(context.employmentTypes, date) == rule.selectorId,
        'employee_group' => context.memberOfGroup(rule.selectorId!, date),
        // A contract outside its inclusive starts_on/ends_on interval is a
        // known non-match; an in-interval date without an explicit event is
        // unknown and follows the same priority fail-closed rule as other
        // historical selectors.
        // Policy writes validate that a contract selector is a real,
        // same-company contract. employee_contract RLS may hide a valid
        // selector owned by another employee; an absent map key is therefore
        // a known non-match. A present key with null still means this
        // employee's visible contract has no effective eligibility event,
        // which remains unresolved.
        'contract' => contractEligibility.containsKey(rule.selectorId)
            ? contractEligibility[rule.selectorId]
            : false,
        _ => null,
      };
      if (match == true) {
        matching.add(rule);
      } else if (match == null) {
        if (highestUnknownPriority == null || rule.priority > highestUnknownPriority) {
          highestUnknownPriority = rule.priority;
        }
      }
    }
    if (matching.isEmpty) {
      if (allowNoMatch) return null;
      throw const LeaveBalanceUnresolved();
    }
    matching.sort((a, b) => b.priority.compareTo(a.priority));
    if (highestUnknownPriority != null &&
        highestUnknownPriority >= matching.first.priority) {
      throw const LeaveBalanceUnresolved();
    }
    final top = matching.where((rule) => rule.priority == matching.first.priority).toList();
    if (top.length > 1 &&
        top.skip(1).any((rule) => !_sameRuleOutcome(top.first, rule))) {
      throw const LeaveBalanceUnresolved();
    }
    return _ResolvedRule(top.first, serviceState);
  }

  bool _sameRuleOutcome(LeaveBalanceRule left, LeaveBalanceRule right) {
    return left.amount == right.amount &&
        left.unit == right.unit &&
        left.cadenceKind == right.cadenceKind &&
        left.customDays == right.customDays &&
        left.basisKind == right.basisKind &&
        left.holidayTreatment == right.holidayTreatment &&
        left.proration == right.proration &&
        left.roundingMode == right.roundingMode &&
        left.roundingScale == right.roundingScale &&
        left.carryoverMode == right.carryoverMode &&
        left.carryoverMaximum == right.carryoverMaximum &&
        left.resetAnchor == right.resetAnchor &&
        left.expiryMode == right.expiryMode &&
        left.expiryDays == right.expiryDays &&
        left.balanceCapMode == right.balanceCapMode &&
        left.balanceCap == right.balanceCap &&
        left.negativeBalanceMode == right.negativeBalanceMode &&
        left.maximumDebt == right.maximumDebt;
  }

  Future<Map<String, bool?>> _contractEligibilityAsOf(
    Session tx, {
    required String company,
    required String employee,
    required String date,
    required List<LeaveBalanceRule> rules,
  }) async {
    final contractIds = rules
        .where((rule) => rule.selectorKind == 'contract')
        .map((rule) => rule.selectorId!)
        .toSet()
        .toList();
    if (contractIds.isEmpty) return const {};
    final rows = await tx.execute(
      Sql.named('''
        SELECT c.id::text,
          -- Contract interval semantics match existing compensation queries.
          CASE
            WHEN c.starts_on>CAST(@date AS date)
              OR (c.ends_on IS NOT NULL AND c.ends_on<CAST(@date AS date))
              THEN 'ineligible'
            ELSE event.eligibility
          END
        FROM hr.employee_contract c
        LEFT JOIN LATERAL (
          SELECT e.eligibility
          FROM hr.employee_contract_eligibility_event e
          WHERE e.company_id=c.company_id AND e.employee_id=c.employee_id
            AND e.contract_id=c.id AND e.effective_on<=CAST(@date AS date)
          ORDER BY e.effective_on DESC,e.event_version DESC
          LIMIT 1
        ) event ON true
        WHERE c.company_id=CAST(@company AS uuid)
          AND c.employee_id=CAST(@employee AS uuid)
          AND c.id=ANY(CAST(@contracts AS uuid[]))
      '''),
      parameters: {
        'company': company,
        'employee': employee,
        'date': date,
        'contracts': contractIds,
      },
    );
    final result = <String, bool?>{};
    for (final row in rows) {
      final eligibility = row[1] as String?;
      result[row[0] as String] = switch (eligibility) {
        'eligible' => true,
        'ineligible' => false,
        _ => null,
      };
    }
    return result;
  }

  Future<_HistoryContext> _readHistory(
    Session tx,
    String company,
    String employee,
    String through,
  ) async {
    final serviceRows = await tx.execute(
      Sql.named('''
        SELECT event_version,event_type,effective_on::text
        FROM hr.employee_service_history_event
        WHERE company_id=CAST(@company AS uuid) AND employee_id=CAST(@employee AS uuid)
          AND effective_on<=CAST(@through AS date)
        ORDER BY event_version
        LIMIT 5001
      '''),
      parameters: {'company': company, 'employee': employee, 'through': through},
    );
    if (serviceRows.length > 5000) throw const LeaveBalanceUnresolved();
    final services = <_ServiceEvent>[];
    var expectedEventVersion = 1;
    String? previousDate;
    String? previousType;
    for (final row in serviceRows) {
      final eventType = row[1] as String;
      if (row[0] != expectedEventVersion ||
          (previousDate != null && (row[2] as String).compareTo(previousDate) <= 0) ||
          (previousType == null && eventType != 'service_started') ||
          (previousType != null &&
              (({'service_started', 'rehired'}.contains(previousType) &&
                      eventType != 'terminated') ||
                  (previousType == 'terminated' && eventType != 'rehired')))) {
        throw const LeaveBalanceUnresolved();
      }
      expectedEventVersion++;
      previousDate = row[2] as String;
      previousType = eventType;
      services.add(_ServiceEvent(
        eventType,
        row[2] as String,
      ));
    }
    final gradeRows = await tx.execute(
      Sql.named('''
        SELECT grade_id::text,effective_from::text
        FROM hr.employee_grade_assignment
        WHERE company_id=CAST(@company AS uuid) AND employee_id=CAST(@employee AS uuid)
          AND effective_from<=CAST(@through AS date)
        ORDER BY effective_from,created_at,id
        LIMIT 5001
      '''),
      parameters: {'company': company, 'employee': employee, 'through': through},
    );
    final typeRows = await tx.execute(
      Sql.named('''
        SELECT employment_type_id::text,effective_from::text
        FROM hr.employee_employment_type_assignment
        WHERE company_id=CAST(@company AS uuid) AND employee_id=CAST(@employee AS uuid)
          AND effective_from<=CAST(@through AS date)
        ORDER BY effective_from,created_at,id
        LIMIT 5001
      '''),
      parameters: {'company': company, 'employee': employee, 'through': through},
    );
    final groupRows = await tx.execute(
      Sql.named('''
        SELECT employee_group_id::text,membership_active,effective_from::text
        FROM hr.employee_group_assignment
        WHERE company_id=CAST(@company AS uuid) AND employee_id=CAST(@employee AS uuid)
          AND effective_from<=CAST(@through AS date)
        ORDER BY employee_group_id,effective_from,created_at,id
        LIMIT 5001
      '''),
      parameters: {'company': company, 'employee': employee, 'through': through},
    );
    if (gradeRows.length > 5000 || typeRows.length > 5000 ||
        groupRows.length > 5000) {
      throw const LeaveBalanceUnresolved();
    }
    List<_Assignment> assignments(List<List<dynamic>> rows) => [
      for (final row in rows)
        _Assignment(row[0] as String, row[1] as String),
    ];
    return _HistoryContext(
      services: services,
      grades: assignments(gradeRows.map((row) => row.toList()).toList()),
      employmentTypes: assignments(typeRows.map((row) => row.toList()).toList()),
      employeeGroups: [
        for (final row in groupRows)
          _GroupMembershipEvent(
            row[0] as String,
            row[1] as bool,
            row[2] as String,
          ),
      ],
    );
  }

  Future<String> _accrualAmount(
    Session tx, {
    required String company,
    required String employee,
    required _PolicyVersion policy,
    required LeaveBalanceRule rule,
    required _Period period,
    required _HistoryContext history,
  }) async {
    if (rule.proration == 'none') {
      await _validateSchedulePeriod(
        tx,
        company: company,
        employee: employee,
        rule: rule,
        period: period,
      );
      return _round(tx, rule.amount, rule.roundingMode, rule.roundingScale);
    }
    final counts = await _basisDayCounts(
      tx,
      company: company,
      employee: employee,
      rule: rule,
      period: period,
      history: history,
      configuration: policy.configuration,
    );
    final denominator = counts.$1;
    final numerator = counts.$2;
    if (denominator <= 0 || numerator < 0 || numerator > denominator) {
      throw const LeaveBalanceUnresolved();
    }
    final ratio = await tx.execute(
      Sql.named('''
        SELECT (CAST(@amount AS numeric)*CAST(@numerator AS numeric)
          /CAST(@denominator AS numeric))::numeric::text
      '''),
      parameters: {
        'amount': rule.amount,
        'numerator': numerator,
        'denominator': denominator,
      },
    );
    return _round(tx, ratio.single[0] as String, rule.roundingMode, rule.roundingScale);
  }

  Future<(int, int)> _basisDayCounts(
    Session tx, {
    required String company,
    required String employee,
    required LeaveBalanceRule rule,
    required _Period period,
    required _HistoryContext history,
    required Map<String, dynamic> configuration,
  }) async {
    final days = <DateTime>[];
    final Map<String, ScheduleTimeline> schedules = rule.basisKind == 'scheduled_work_day'
        ? await readScheduleTimelines(
            tx,
            cipher,
            company: company,
            employees: [employee],
            from: _dateKey(period.start),
            to: _dateKey(period.end),
          )
        : <String, ScheduleTimeline>{};
    final timeline = schedules[employee];
    if (rule.basisKind == 'scheduled_work_day' && timeline == null) {
      throw const LeaveBalanceUnresolved();
    }
    for (var day = period.start; !day.isAfter(period.end); day = day.add(const Duration(days: 1))) {
      if (rule.basisKind == 'calendar_day') {
        days.add(day);
      } else {
        final schedule = timeline?.onDay(_dateKey(day));
        if (schedule == null) throw const LeaveBalanceUnresolved();
        if (isScheduledWorkday(schedule, day.weekday)) days.add(day);
      }
    }
    if (rule.basisKind == 'scheduled_work_day' &&
        rule.holidayTreatment == 'exclude_company_holidays') {
      final companySensitive = await tx.execute(
        Sql.named("SELECT hr.can_access(CAST(@company AS uuid),'employee.read_sensitive')"),
        parameters: {'company': company},
      );
      if (companySensitive.single[0] != true) throw const LeaveBalanceUnresolved();
      final holidays = await tx.execute(
        Sql.named('''
          SELECT holiday_on::text FROM hr.attendance_company_holiday
          WHERE company_id=CAST(@company AS uuid)
            AND holiday_on BETWEEN CAST(@from AS date) AND CAST(@to AS date)
            AND (archived_at IS NULL OR holiday_on <=
              (archived_at AT TIME ZONE 'Asia/Beirut')::date)
        '''),
        parameters: {
          'company': company,
          'from': _dateKey(period.start),
          'to': _dateKey(period.end),
        },
      );
      final holidayDates = holidays.map((row) => row[0] as String).toSet();
      days.removeWhere((day) => holidayDates.contains(_dateKey(day)));
    }
    var matches = 0;
    for (final day in days) {
      final resolved = await _resolveRule(
        tx,
        company: company,
        employee: employee,
        date: _dateKey(day),
        configuration: configuration,
          history: history,
        allowNoMatch: true,
      );
      if (resolved?.rule.id == rule.id) matches++;
    }
    return (days.length, matches);
  }

  Future<void> _validateScheduleDay(
    Session tx, {
    required String company,
    required String employee,
    required LeaveBalanceRule rule,
    required String date,
  }) async {
    if (rule.basisKind != 'scheduled_work_day') return;
    await _validateScheduleHistory(
      tx,
      company: company,
      employee: employee,
      rule: rule,
      from: date,
      to: date,
    );
  }

  Future<void> _validateSchedulePeriod(
    Session tx, {
    required String company,
    required String employee,
    required LeaveBalanceRule rule,
    required _Period period,
  }) => _validateScheduleHistory(
    tx,
    company: company,
    employee: employee,
    rule: rule,
    from: _dateKey(period.start),
    to: _dateKey(period.end),
  );

  Future<void> _validateScheduleHistory(
    Session tx, {
    required String company,
    required String employee,
    required LeaveBalanceRule rule,
    required String from,
    required String to,
  }) async {
    if (rule.basisKind != 'scheduled_work_day') return;
    final schedules = await readScheduleTimelines(
      tx,
      cipher,
      company: company,
      employees: [employee],
      from: from,
      to: to,
    );
    final timeline = schedules[employee];
    if (timeline == null) throw const LeaveBalanceUnresolved();
    final start = _date(from);
    final end = _date(to);
    for (var day = start; !day.isAfter(end); day = day.add(const Duration(days: 1))) {
      if (timeline.onDay(_dateKey(day)) == null) {
        throw const LeaveBalanceUnresolved();
      }
    }
    if (rule.holidayTreatment == 'exclude_company_holidays') {
      final permission = await tx.execute(
        Sql.named("SELECT hr.can_access(CAST(@company AS uuid),'employee.read_sensitive')"),
        parameters: {'company': company},
      );
      if (permission.single[0] != true) throw const LeaveBalanceUnresolved();
    }
  }

  DateTime _periodStartFor(
    LeaveBalanceRule rule,
    String effectiveFrom,
    DateTime date,
  ) => switch (rule.cadenceKind) {
    'monthly' => DateTime.utc(date.year, date.month, 1),
    'annual' => DateTime.utc(date.year, 1, 1),
    'custom_days' => _customPeriodStart(
      _date(effectiveFrom),
      date,
      rule.customDays!,
    ),
    _ => throw const LeaveBalanceUnresolved(),
  };

  _Period _periodFor(LeaveBalanceRule rule, String effectiveFrom, DateTime cursor) {
    final start = switch (rule.cadenceKind) {
      'monthly' => DateTime.utc(cursor.year, cursor.month, 1),
      'annual' => DateTime.utc(cursor.year, 1, 1),
      'custom_days' => _customPeriodStart(
        _date(effectiveFrom),
        cursor,
        rule.customDays!,
      ),
      _ => throw const LeaveBalanceUnresolved(),
    };
    if (start != cursor) throw const LeaveBalanceUnresolved();
    final end = switch (rule.cadenceKind) {
      'monthly' => DateTime.utc(cursor.year, cursor.month + 1, 0),
      'annual' => DateTime.utc(cursor.year, 12, 31),
      'custom_days' => start.add(Duration(days: rule.customDays! - 1)),
      _ => throw const LeaveBalanceUnresolved(),
    };
    return _Period(start, end);
  }

  DateTime _customPeriodStart(DateTime anchor, DateTime cursor, int days) {
    final delta = cursor.difference(anchor).inDays;
    if (delta < 0) return anchor;
    return anchor.add(Duration(days: (delta ~/ days) * days));
  }

  DateTime _nextPeriodStart(
    LeaveBalanceRule rule,
    String effectiveFrom,
    DateTime minimum,
  ) {
    switch (rule.cadenceKind) {
      case 'monthly':
        final first = DateTime.utc(minimum.year, minimum.month, 1);
        return first.isBefore(minimum)
            ? DateTime.utc(minimum.year, minimum.month + 1, 1)
            : first;
      case 'annual':
        final first = DateTime.utc(minimum.year, 1, 1);
        return first.isBefore(minimum)
            ? DateTime.utc(minimum.year + 1, 1, 1)
            : first;
      case 'custom_days':
        final anchor = _date(effectiveFrom);
        if (!minimum.isAfter(anchor)) return anchor;
        final days = rule.customDays!;
        final elapsed = minimum.difference(anchor).inDays;
        final periods = (elapsed + days - 1) ~/ days;
        return anchor.add(Duration(days: periods * days));
      default:
        throw const LeaveBalanceUnresolved();
    }
  }

  Future<Map<String, dynamic>> _appendEntry(
    Session tx, {
    required String actor,
    required String operation,
    required String company,
    required String employee,
    required String leaveType,
    required String eventType,
    required String amount,
    required String unit,
    required String effectiveOn,
    required String periodStart,
    required String periodEnd,
    required String policyId,
    required int policyVersion,
    required String ruleId,
  }) async {
    final version = await _ledgerVersion(tx, company, employee, leaveType) + 1;
    final id = await _insertLedger(
      tx,
      actor: actor,
      operation: operation,
      company: company,
      employee: employee,
      leaveType: leaveType,
      eventType: eventType,
      amount: amount,
      unit: unit,
      effectiveOn: effectiveOn,
      periodStart: periodStart,
      periodEnd: periodEnd,
      policyId: policyId,
      policyVersion: policyVersion,
      ruleId: ruleId,
      ledgerVersion: version,
    );
    return {
      'id': id,
      'event_type': eventType,
      'effective_on': effectiveOn,
      'amount': amount,
      'unit': unit,
      'ledger_version': version,
      'period_start': periodStart,
      'period_end': periodEnd,
      'policy_id': policyId,
      'policy_version': policyVersion,
    };
  }

  Future<String> _insertLedger(
    Session tx, {
    required String actor,
    required String operation,
    required String company,
    required String employee,
    required String leaveType,
    required String eventType,
    required String amount,
    required String unit,
    required String effectiveOn,
    required int ledgerVersion,
    String? periodStart,
    String? periodEnd,
    String? policyId,
    int? policyVersion,
    String? ruleId,
    String? allocationTargetLotId,
    String? allocationPolicyId,
    int? allocationPolicyVersion,
    String? allocationRuleId,
    String? openingRequestId,
    String? reversesLedgerId,
    String? consumptionReversalId,
    List<int>? sourceCipher,
    List<int>? reasonCipher,
  }) async {
    final rows = await tx.execute(
      Sql.named('''
        INSERT INTO hr.employee_leave_balance_ledger(
          company_id,employee_id,leave_type,ledger_version,event_type,amount,unit,
          effective_on,period_start,period_end,policy_id,policy_version,rule_id,
          opening_request_id,operation_id,source_ciphertext,reason_ciphertext,created_by,
          allocation_target_lot_id,allocation_policy_id,allocation_policy_version,
          allocation_rule_id,reverses_ledger_id,consumption_reversal_id)
        VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),@leave_type,@version,
          @event_type,CAST(@amount AS numeric),@unit,CAST(@effective_on AS date),
          CAST(@period_start AS date),CAST(@period_end AS date),
          CAST(@policy_id AS uuid),@policy_version,CAST(@rule_id AS uuid),
          CAST(@opening_request_id AS uuid),CAST(@operation AS uuid),@source,
          @reason,CAST(@actor AS uuid),CAST(@allocation_target_lot AS uuid),
          CAST(@allocation_policy AS uuid),@allocation_policy_version,
          CAST(@allocation_rule AS uuid),CAST(@reverses_ledger AS uuid),
          CAST(@consumption_reversal AS uuid))
        RETURNING id::text
      '''),
      parameters: {
        'company': company,
        'employee': employee,
        'leave_type': leaveType,
        'version': ledgerVersion,
        'event_type': eventType,
        'amount': amount,
        'unit': unit,
        'effective_on': effectiveOn,
        'period_start': periodStart,
        'period_end': periodEnd,
        'policy_id': policyId,
        'policy_version': policyVersion,
        'rule_id': ruleId,
        'opening_request_id': openingRequestId,
        'allocation_target_lot': allocationTargetLotId,
        'allocation_policy': allocationPolicyId,
        'allocation_policy_version': allocationPolicyVersion,
        'allocation_rule': allocationRuleId,
        'reverses_ledger': reversesLedgerId,
        'consumption_reversal': consumptionReversalId,
        'operation': operation,
        'source': sourceCipher,
        'reason': reasonCipher,
        'actor': actor,
      },
    );
    return rows.single[0] as String;
  }

  Future<void> _insertAllocation(
    Session tx, {
    required String actor,
    required String operation,
    required String company,
    required String employee,
    required String leaveType,
    required String reductionLedgerId,
    required String lotId,
    required String amount,
  }) async {
    await tx.execute(
      Sql.named('''
        INSERT INTO hr.employee_leave_balance_lot_allocation(
          company_id,employee_id,leave_type,reduction_ledger_id,lot_id,amount,
          operation_id,allocated_by)
        VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),@leave_type,
          CAST(@reduction AS uuid),CAST(@lot AS uuid),CAST(@amount AS numeric),
          CAST(@operation AS uuid),CAST(@actor AS uuid))
      '''),
      parameters: {
        'company': company,
        'employee': employee,
        'leave_type': leaveType,
        'reduction': reductionLedgerId,
        'lot': lotId,
        'amount': amount,
        'operation': operation,
        'actor': actor,
      },
    );
  }

  Future<void> _processAutomaticEvents(
    Session tx, {
    required String actor,
    required String operation,
    required String company,
    required String employee,
    required String leaveType,
    required DateTime from,
    required DateTime through,
    required List<_PolicyVersion> policies,
    required _HistoryContext history,
    required List<Map<String, dynamic>> entries,
  }) async {
    final resetDates = _resetDates(from, through, policies);
    final expiryRows = await tx.execute(
      Sql.named('''
        SELECT DISTINCT l.expires_on::text
        FROM hr.employee_leave_balance_lot l
        JOIN hr.employee_leave_balance_ledger s
          ON s.company_id=l.company_id AND s.id=l.source_ledger_id
        WHERE l.company_id=CAST(@company AS uuid)
          AND l.employee_id=CAST(@employee AS uuid) AND l.leave_type=@leave_type
          AND s.event_type='accrual' AND l.expires_on<=CAST(@through AS date)
          AND l.original_amount>COALESCE((
            SELECT sum(a.amount)
            FROM hr.employee_leave_balance_lot_allocation_net a
            JOIN hr.employee_leave_balance_ledger r
              ON r.company_id=a.company_id AND r.id=a.ledger_id
            WHERE a.company_id=l.company_id AND a.lot_id=l.id
              AND r.effective_on<=l.expires_on),0)
        ORDER BY l.expires_on
      '''),
      parameters: {
        'company': company,
        'employee': employee,
        'leave_type': leaveType,
        'through': _dateKey(through),
      },
    );
    final eventDates = <String>{
      ...resetDates.map(_dateKey),
      ...expiryRows.map((row) => row[0] as String),
    }.toList()..sort();
    for (final date in eventDates) {
      await _expireLotsAt(
        tx,
        actor: actor,
        operation: operation,
        company: company,
        employee: employee,
        leaveType: leaveType,
        date: date,
        entries: entries,
      );
      if (!resetDates.contains(_date(date))) continue;
      final policy = _policyAt(policies, date);
      if (policy == null) continue;
      final selected = await _resolveRule(
        tx,
        company: company,
        employee: employee,
        date: date,
        configuration: policy.configuration,
        history: history,
      );
      if (selected == null) throw const LeaveBalanceUnresolved();
      if (selected.rule.carryoverMode == 'all' ||
          !_isResetAnchor(selected.rule, policy, _date(date))) {
        continue;
      }
      await _applyCarryoverReset(
        tx,
        actor: actor,
        operation: operation,
        company: company,
        employee: employee,
        leaveType: leaveType,
        policy: policy,
        rule: selected.rule,
        effectiveOn: date,
        entries: entries,
      );
    }
  }

  List<DateTime> _resetDates(
    DateTime from,
    DateTime through,
    List<_PolicyVersion> policies,
  ) {
    final dates = <String>{};
    for (final policy in policies) {
      for (final rule in policy.rules) {
        if (rule.carryoverMode == 'all') continue;
        switch (rule.resetAnchor) {
          case 'calendar_year':
            for (var year = from.year; year <= through.year; year++) {
              final date = DateTime.utc(year, 1, 1);
              if (!date.isBefore(from) && !date.isAfter(through)) {
                dates.add(_dateKey(date));
              }
            }
            break;
          case 'calendar_month':
            var monthBoundary = DateTime.utc(from.year, from.month, 1);
            while (!monthBoundary.isAfter(through)) {
              if (!monthBoundary.isBefore(from)) {
                dates.add(_dateKey(monthBoundary));
              }
              monthBoundary = DateTime.utc(
                monthBoundary.year,
                monthBoundary.month + 1,
                1,
              );
            }
            break;
          case 'policy_year':
            final anchor = _date(policy.effectiveFrom);
            for (var year = from.year; year <= through.year; year++) {
              if (year < anchor.year) continue;
              final date = DateTime.utc(year, anchor.month, anchor.day);
              if (date.month != anchor.month || date.day != anchor.day) {
                if (!date.isBefore(from) && !date.isAfter(through)) {
                  throw const LeaveBalanceUnresolved();
                }
                continue;
              }
              if (!date.isBefore(from) && !date.isAfter(through)) {
                dates.add(_dateKey(date));
              }
            }
            break;
          case 'custom_period':
            var customBoundary = _periodStartFor(rule, policy.effectiveFrom, from);
            if (customBoundary.isBefore(from)) {
              customBoundary = _nextPeriodStart(rule, policy.effectiveFrom, from);
            }
            while (!customBoundary.isAfter(through)) {
              dates.add(_dateKey(customBoundary));
              customBoundary = switch (rule.cadenceKind) {
                'monthly' => DateTime.utc(customBoundary.year, customBoundary.month + 1, 1),
                'annual' => DateTime.utc(customBoundary.year + 1, 1, 1),
                'custom_days' => customBoundary.add(Duration(days: rule.customDays!)),
                _ => throw const LeaveBalanceUnresolved(),
              };
            }
            break;
          default:
            throw const LeaveBalanceUnresolved();
        }
      }
    }
    return dates.map(_date).toList()..sort();
  }

  bool _isResetAnchor(
    LeaveBalanceRule rule,
    _PolicyVersion policy,
    DateTime date,
  ) => switch (rule.resetAnchor) {
    'calendar_year' => date.month == 1 && date.day == 1,
    'calendar_month' => date.day == 1,
    'policy_year' => date.year >= _date(policy.effectiveFrom).year &&
        date.month == _date(policy.effectiveFrom).month &&
        date.day == _date(policy.effectiveFrom).day,
    'custom_period' => _periodStartFor(rule, policy.effectiveFrom, date) == date,
    _ => false,
  };

  Future<void> _expireLotsAt(
    Session tx, {
    required String actor,
    required String operation,
    required String company,
    required String employee,
    required String leaveType,
    required String date,
    required List<Map<String, dynamic>> entries,
  }) async {
    final lots = await tx.execute(
      Sql.named('''
        SELECT l.id::text,l.original_amount::numeric::text,
          COALESCE(
            sum(a.amount) FILTER (WHERE r.effective_on<=CAST(@date AS date)),0
          )::numeric::text,
          s.policy_id::text,s.policy_version,s.rule_id::text,
          s.period_start::text,s.period_end::text,s.unit,
          l.effective_on::text,l.expires_on::text
        FROM hr.employee_leave_balance_lot l
        JOIN hr.employee_leave_balance_ledger s
          ON s.company_id=l.company_id AND s.id=l.source_ledger_id
        LEFT JOIN hr.employee_leave_balance_lot_allocation_net a
          ON a.company_id=l.company_id AND a.lot_id=l.id
        LEFT JOIN hr.employee_leave_balance_ledger r
          ON r.company_id=a.company_id AND r.id=a.ledger_id
        WHERE l.company_id=CAST(@company AS uuid)
          AND l.employee_id=CAST(@employee AS uuid) AND l.leave_type=@leave_type
          AND s.event_type='accrual' AND l.expires_on=CAST(@date AS date)
        GROUP BY l.id,s.policy_id,s.policy_version,s.rule_id,
          s.period_start,s.period_end,l.original_amount,l.effective_on,l.expires_on
        HAVING l.original_amount>COALESCE(
          sum(a.amount) FILTER (WHERE r.effective_on<=CAST(@date AS date)),0)
        ORDER BY l.effective_on,l.id
      '''),
      parameters: {
        'company': company,
        'employee': employee,
        'leave_type': leaveType,
        'date': date,
      },
    );
    for (final lot in lots) {
      final remaining = await _subtractNumeric(tx, lot[1] as String, lot[2] as String);
      if (_isZeroAmount(remaining)) continue;
      final id = await _insertLedger(
        tx,
        actor: actor,
        operation: operation,
        company: company,
        employee: employee,
        leaveType: leaveType,
        eventType: 'expiry',
        amount: await _negativeNumeric(tx, remaining),
        unit: lot[8] as String,
        effectiveOn: date,
        ledgerVersion: await _ledgerVersion(tx, company, employee, leaveType) + 1,
        periodStart: lot[6] as String,
        periodEnd: lot[7] as String,
        policyId: lot[3] as String,
        policyVersion: lot[4] as int,
        ruleId: lot[5] as String,
        allocationTargetLotId: lot[0] as String,
      );
      await _insertAllocation(
        tx,
        actor: actor,
        operation: operation,
        company: company,
        employee: employee,
        leaveType: leaveType,
        reductionLedgerId: id,
        lotId: lot[0] as String,
        amount: remaining,
      );
      entries.add({
        'id': id,
        'event_type': 'expiry',
        'effective_on': date,
        'amount': await _negativeNumeric(tx, remaining),
        'unit': lot[8],
        'ledger_version': await _ledgerVersion(tx, company, employee, leaveType),
        'period_start': lot[6],
        'period_end': lot[7],
        'policy_id': lot[3],
        'policy_version': lot[4],
        'allocations': [{
          'lot_id': lot[0],
          'amount': remaining,
          'effective_on': lot[9],
          'expires_on': lot[10],
        }],
        'balance': await _balanceAt(
          tx,
          company: company,
          employee: employee,
          leaveType: leaveType,
          date: date,
        ),
      });
    }
  }

  Future<void> _applyCarryoverReset(
    Session tx, {
    required String actor,
    required String operation,
    required String company,
    required String employee,
    required String leaveType,
    required _PolicyVersion policy,
    required LeaveBalanceRule rule,
    required String effectiveOn,
    required List<Map<String, dynamic>> entries,
  }) async {
    // Until the owner chooses whether opening imports and positive adjustments
    // are carryable, do not leave those balances untouched or silently reset
    // them. Accrual lots remain deterministic under the accepted v1 wording.
    if (await _hasNonAccrualCarryoverSource(
      tx,
      company: company,
      employee: employee,
      leaveType: leaveType,
      asOf: effectiveOn,
    )) {
      throw const LeaveBalanceUnresolved();
    }
    final accruedLots = await _eligibleLots(
      tx,
      company,
      employee,
      leaveType,
      effectiveOn,
      accrualOnly: true,
    );
    final total = await _sumLotAmounts(tx, accruedLots);
    final allowed = rule.carryoverMode == 'none'
        ? '0'
        : rule.carryoverMaximum!;
    if (await _compareNumeric(tx, total, allowed) <= 0) return;
    final reduction = await _subtractNumeric(tx, total, allowed);
    final period = _periodFor(
      rule,
      policy.effectiveFrom,
      _periodStartFor(rule, policy.effectiveFrom, _date(effectiveOn)),
    );
    final entry = await _appendAutomaticReduction(
      tx,
      actor: actor,
      operation: operation,
      company: company,
      employee: employee,
      leaveType: leaveType,
      eventType: 'carryover_expiry',
      effectiveOn: effectiveOn,
      reduction: reduction,
      unit: rule.unit,
      policy: policy,
      rule: rule,
      period: period,
      lots: accruedLots,
    );
    if (entry != null) entries.add(entry);
  }

  Future<Map<String, dynamic>?> _applyBalanceCap(
    Session tx, {
    required String actor,
    required String operation,
    required String company,
    required String employee,
    required String leaveType,
    required _PolicyVersion policy,
    required LeaveBalanceRule rule,
    required String effectiveOn,
    required _Period period,
  }) async {
    final balance = await _balanceAt(
      tx,
      company: company,
      employee: employee,
      leaveType: leaveType,
      date: effectiveOn,
    );
    final cap = rule.balanceCap!;
    if (await _compareNumeric(tx, balance, cap) <= 0) return null;
    final reduction = await _subtractNumeric(tx, balance, cap);
    final lots = await _eligibleLots(tx, company, employee, leaveType, effectiveOn);
    return _appendAutomaticReduction(
      tx,
      actor: actor,
      operation: operation,
      company: company,
      employee: employee,
      leaveType: leaveType,
      eventType: 'cap',
      effectiveOn: effectiveOn,
      reduction: reduction,
      unit: rule.unit,
      policy: policy,
      rule: rule,
      period: period,
      lots: lots,
    );
  }

  Future<Map<String, dynamic>?> _appendAutomaticReduction(
    Session tx, {
    required String actor,
    required String operation,
    required String company,
    required String employee,
    required String leaveType,
    required String eventType,
    required String effectiveOn,
    required String reduction,
    required String unit,
    required _PolicyVersion policy,
    required LeaveBalanceRule rule,
    required _Period period,
    required List<Map<String, String>> lots,
  }) async {
    final allocations = await _oldestAllocations(tx, lots, reduction);
    final allocationDetails = await _allocationDetails(
      tx,
      company: company,
      employee: employee,
      leaveType: leaveType,
      allocations: allocations,
    );
    final id = await _insertLedger(
      tx,
      actor: actor,
      operation: operation,
      company: company,
      employee: employee,
      leaveType: leaveType,
      eventType: eventType,
      amount: await _negativeNumeric(tx, reduction),
      unit: unit,
      effectiveOn: effectiveOn,
      ledgerVersion: await _ledgerVersion(tx, company, employee, leaveType) + 1,
      periodStart: _dateKey(period.start),
      periodEnd: _dateKey(period.end),
      policyId: policy.id,
      policyVersion: policy.version,
      ruleId: rule.id,
    );
    for (final allocation in allocations) {
      await _insertAllocation(
        tx,
        actor: actor,
        operation: operation,
        company: company,
        employee: employee,
        leaveType: leaveType,
        reductionLedgerId: id,
        lotId: allocation['lot_id']!,
        amount: allocation['amount']!,
      );
    }
    return {
      'id': id,
      'event_type': eventType,
      'effective_on': effectiveOn,
      'amount': await _negativeNumeric(tx, reduction),
      'unit': unit,
      'ledger_version': await _ledgerVersion(tx, company, employee, leaveType),
      'period_start': _dateKey(period.start),
      'period_end': _dateKey(period.end),
      'policy_id': policy.id,
      'policy_version': policy.version,
      'allocations': allocationDetails,
      'balance': await _balanceAt(
        tx,
        company: company,
        employee: employee,
        leaveType: leaveType,
        date: effectiveOn,
      ),
    };
  }

  Future<List<Map<String, String>>> _eligibleLots(
    Session tx,
    String company,
    String employee,
    String leaveType,
    String date,
    {bool accrualOnly = false, String? mustCoverThrough,}
  ) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT l.id::text,
          (l.original_amount-COALESCE(
            sum(a.amount) FILTER (WHERE r.effective_on<=CAST(@date AS date)),0
          ))::numeric::text
        FROM hr.employee_leave_balance_lot l
        JOIN hr.employee_leave_balance_ledger source
          ON source.company_id=l.company_id AND source.id=l.source_ledger_id
        LEFT JOIN hr.employee_leave_balance_lot_allocation_net a
          ON a.company_id=l.company_id AND a.lot_id=l.id
        LEFT JOIN hr.employee_leave_balance_ledger r
          ON r.company_id=a.company_id AND r.id=a.ledger_id
        WHERE l.company_id=CAST(@company AS uuid)
          AND l.employee_id=CAST(@employee AS uuid) AND l.leave_type=@leave_type
          AND (NOT CAST(@accrual_only AS boolean) OR source.event_type='accrual')
          AND l.effective_on<=CAST(@date AS date)
          AND (l.expires_on IS NULL OR l.expires_on>CAST(@date AS date))
          AND (CAST(@through AS date) IS NULL OR l.expires_on IS NULL
            OR l.expires_on>CAST(@through AS date))
        GROUP BY l.id,l.original_amount,l.effective_on
        HAVING l.original_amount>COALESCE(
          sum(a.amount) FILTER (WHERE r.effective_on<=CAST(@date AS date)),0)
        ORDER BY l.effective_on,l.id
      '''),
      parameters: {
        'company': company,
        'employee': employee,
        'leave_type': leaveType,
        'date': date,
        'accrual_only': accrualOnly,
        'through': mustCoverThrough,
      },
    );
    return [
      for (final row in rows)
        {'lot_id': row[0] as String, 'amount': row[1] as String},
    ];
  }

  Future<List<Map<String, Object?>>> _allocationDetails(
    Session tx, {
    required String company,
    required String employee,
    required String leaveType,
    required List<Map<String, String>> allocations,
  }) async {
    final details = <Map<String, Object?>>[];
    for (final allocation in allocations) {
      final rows = await tx.execute(
        Sql.named('''
          SELECT effective_on::text,expires_on::text
          FROM hr.employee_leave_balance_lot
          WHERE company_id=CAST(@company AS uuid)
            AND employee_id=CAST(@employee AS uuid)
            AND leave_type=@leave_type AND id=CAST(@lot AS uuid)
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'leave_type': leaveType,
          'lot': allocation['lot_id'],
        },
      );
      if (rows.length != 1) throw const LeaveBalanceUnresolved();
      details.add({
        'lot_id': allocation['lot_id'],
        'amount': allocation['amount'],
        'effective_on': rows.single[0],
        'expires_on': rows.single[1],
      });
    }
    return details;
  }

  Future<bool> _hasNonAccrualCarryoverSource(
    Session tx, {
    required String company,
    required String employee,
    required String leaveType,
    required String asOf,
  }) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT EXISTS (
          SELECT 1
          FROM hr.employee_leave_balance_lot l
          JOIN hr.employee_leave_balance_ledger source
            ON source.company_id=l.company_id AND source.id=l.source_ledger_id
          WHERE l.company_id=CAST(@company AS uuid)
            AND l.employee_id=CAST(@employee AS uuid) AND l.leave_type=@leave_type
            AND source.event_type<>'accrual'
            AND l.effective_on<=CAST(@as_of AS date)
            AND (l.expires_on IS NULL OR l.expires_on>CAST(@as_of AS date))
            AND l.original_amount>COALESCE((
              SELECT sum(a.amount)
              FROM hr.employee_leave_balance_lot_allocation_net a
              JOIN hr.employee_leave_balance_ledger r
                ON r.company_id=a.company_id AND r.id=a.ledger_id
              WHERE a.company_id=l.company_id AND a.lot_id=l.id
                AND r.effective_on<=CAST(@as_of AS date)),0)
        )
      '''),
      parameters: {
        'company': company,
        'employee': employee,
        'leave_type': leaveType,
        'as_of': asOf,
      },
    );
    return rows.single[0] == true;
  }

  Future<String> _sumLotAmounts(
    Session tx,
    List<Map<String, String>> lots,
  ) => _sumAllocationAmounts(tx, lots);

  Future<List<Map<String, String>>> _oldestAllocations(
    Session tx,
    List<Map<String, String>> lots,
    String reduction,
  ) async {
    var remaining = reduction;
    final result = <Map<String, String>>[];
    for (final lot in lots) {
      if (await _compareNumeric(tx, remaining, '0') <= 0) break;
      final allocation = await tx.execute(
        Sql.named('''
          SELECT LEAST(CAST(@remaining AS numeric),CAST(@available AS numeric))::numeric::text
        '''),
        parameters: {'remaining': remaining, 'available': lot['amount']},
      );
      final take = allocation.single[0] as String;
      if (_isZeroAmount(take)) continue;
      result.add({'lot_id': lot['lot_id']!, 'amount': take});
      remaining = await _subtractNumeric(tx, remaining, take);
    }
    if (await _compareNumeric(tx, remaining, '0') > 0) {
      throw const OperationConflict();
    }
    return result;
  }

  Future<String> _sumAllocationAmounts(
    Session tx,
    List<Map<String, String>> allocations,
  ) async {
    var total = '0';
    for (final allocation in allocations) {
      total = await _addNumeric(tx, total, allocation['amount']!);
    }
    return total;
  }

  Future<String> _absoluteNumeric(Session tx, String amount) async {
    final rows = await tx.execute(
      Sql.named('SELECT abs(CAST(@amount AS numeric))::numeric::text'),
      parameters: {'amount': amount},
    );
    return rows.single[0] as String;
  }

  Future<String> _minimumNumeric(Session tx, String left, String right) async {
    final rows = await tx.execute(
      Sql.named('SELECT LEAST(CAST(@left AS numeric),CAST(@right AS numeric))::numeric::text'),
      parameters: {'left': left, 'right': right},
    );
    return rows.single[0] as String;
  }

  Future<int> _compareNumeric(Session tx, String left, String right) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT CASE WHEN CAST(@left AS numeric)<CAST(@right AS numeric) THEN -1
          WHEN CAST(@left AS numeric)>CAST(@right AS numeric) THEN 1 ELSE 0 END
      '''),
      parameters: {'left': left, 'right': right},
    );
    return rows.single[0] as int;
  }

  Future<String> _subtractNumeric(Session tx, String left, String right) async {
    final rows = await tx.execute(
      Sql.named('SELECT (CAST(@left AS numeric)-CAST(@right AS numeric))::numeric::text'),
      parameters: {'left': left, 'right': right},
    );
    return rows.single[0] as String;
  }

  Future<String> _negativeNumeric(Session tx, String amount) async {
    final rows = await tx.execute(
      Sql.named('SELECT (-abs(CAST(@amount AS numeric)))::numeric::text'),
      parameters: {'amount': amount},
    );
    return rows.single[0] as String;
  }

  Future<bool> _hasPendingExpiry(
    Session tx, {
    required String company,
    required String employee,
    required String leaveType,
    required String asOf,
  }) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT EXISTS (
          SELECT 1
          FROM hr.employee_leave_balance_lot l
          JOIN hr.employee_leave_balance_ledger s
            ON s.company_id=l.company_id AND s.id=l.source_ledger_id
          WHERE l.company_id=CAST(@company AS uuid)
            AND l.employee_id=CAST(@employee AS uuid) AND l.leave_type=@leave_type
            AND s.event_type='accrual' AND l.expires_on<=CAST(@as_of AS date)
            AND l.original_amount>COALESCE((
              SELECT sum(a.amount)
              FROM hr.employee_leave_balance_lot_allocation_net a
              JOIN hr.employee_leave_balance_ledger r
                ON r.company_id=a.company_id AND r.id=a.ledger_id
              WHERE a.company_id=l.company_id AND a.lot_id=l.id
                AND r.effective_on<=CAST(@as_of AS date)),0)
        )
      '''),
      parameters: {
        'company': company,
        'employee': employee,
        'leave_type': leaveType,
        'as_of': asOf,
      },
    );
    return rows.single[0] == true;
  }

  Future<void> _authorizeEmployee(
    Session tx,
    String company,
    String employee, {
    required bool manage,
    bool requireActive = false,
  }) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT EXISTS (SELECT 1 FROM hr.employee
            WHERE company_id=CAST(@company AS uuid) AND id=CAST(@employee AS uuid)
              AND archived_at IS NULL
              AND (NOT @require_active OR status='active')),
          (hr.employee_has_access(CAST(@company AS uuid),CAST(@employee AS uuid),'employee.read')
            OR hr.employee_has_access(CAST(@company AS uuid),CAST(@employee AS uuid),'employee.manage')),
          hr.attendance_employee_has_access(CAST(@company AS uuid),CAST(@employee AS uuid),'employee.read_sensitive'),
          hr.employee_has_access(CAST(@company AS uuid),CAST(@employee AS uuid),'employee.manage')
      '''),
      parameters: {
        'company': company, 'employee': employee,
        'require_active': requireActive,
      },
    );
    if (rows.single[0] != true) throw const OperationConflict();
    if (rows.single[1] != true || rows.single[2] != true ||
        (manage && rows.single[3] != true)) {
      throw const OperationDenied();
    }
  }

  Future<void> _lockLedger(
    Session tx,
    String company,
    String employee,
    String leaveType,
  ) async {
    await tx.execute(
      Sql.named('''
        SELECT pg_advisory_xact_lock(hashtextextended(
          CAST(@company AS text)||':'||CAST(@employee AS text)||':'||@leave_type,0))
      '''),
      parameters: {'company': company, 'employee': employee, 'leave_type': leaveType},
    );
  }

  Future<int> _ledgerVersion(Session tx, String company, String employee, String leaveType) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT COALESCE(MAX(ledger_version),0) FROM hr.employee_leave_balance_ledger
        WHERE company_id=CAST(@company AS uuid) AND employee_id=CAST(@employee AS uuid)
          AND leave_type=@leave_type
      '''),
      parameters: {'company': company, 'employee': employee, 'leave_type': leaveType},
    );
    return rows.single[0] as int;
  }

  Future<String?> _ledgerUnit(Session tx, String company, String employee, String leaveType) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT unit FROM hr.employee_leave_balance_ledger
        WHERE company_id=CAST(@company AS uuid) AND employee_id=CAST(@employee AS uuid)
          AND leave_type=@leave_type ORDER BY ledger_version DESC LIMIT 1
      '''),
      parameters: {'company': company, 'employee': employee, 'leave_type': leaveType},
    );
    return rows.isEmpty ? null : rows.single[0] as String;
  }

  Future<String?> _latestEffectiveOn(
    Session tx,
    String company,
    String employee,
    String leaveType,
  ) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT MAX(effective_on)::text FROM hr.employee_leave_balance_ledger
        WHERE company_id=CAST(@company AS uuid) AND employee_id=CAST(@employee AS uuid)
          AND leave_type=@leave_type
      '''),
      parameters: {'company': company, 'employee': employee, 'leave_type': leaveType},
    );
    return rows.single[0] as String?;
  }

  Future<String> _balanceAt(
    Session tx, {
    required String company,
    required String employee,
    required String leaveType,
    required String date,
  }) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT COALESCE(sum(amount),0)::numeric::text
        FROM hr.employee_leave_balance_ledger
        WHERE company_id=CAST(@company AS uuid) AND employee_id=CAST(@employee AS uuid)
          AND leave_type=@leave_type AND effective_on<=CAST(@date AS date)
      '''),
      parameters: {'company': company, 'employee': employee, 'leave_type': leaveType, 'date': date},
    );
    return rows.single[0] as String;
  }

  Future<String> _round(Session tx, String amount, String mode, int scale) async {
    final rows = await tx.execute(
      Sql.named('''
        WITH x AS (
          SELECT CAST(@amount AS numeric) AS n,
            power(10::numeric,CAST(@scale AS int)) AS factor
        ), y AS (
          SELECT n,n*factor AS scaled,factor FROM x
        )
        SELECT (CASE @mode
          WHEN 'down' THEN trunc(n,CAST(@scale AS int))
          WHEN 'up' THEN sign(n)*ceil(abs(n)*factor)/factor
          WHEN 'half_up' THEN round(n,CAST(@scale AS int))
          WHEN 'half_even' THEN CASE
            WHEN abs(scaled-trunc(scaled))=0.5 AND mod(abs(trunc(scaled)),2)=0
              THEN trunc(scaled)/factor
            WHEN abs(scaled-trunc(scaled))=0.5
              THEN sign(n)*(abs(trunc(scaled))+1)/factor
            ELSE round(n,CAST(@scale AS int)) END
          ELSE NULL END)::numeric::text
        FROM y
      '''),
      parameters: {'amount': amount, 'mode': mode, 'scale': scale},
    );
    final result = rows.single[0];
    if (result == null) throw const LeaveBalanceUnresolved();
    return result as String;
  }

  Future<String> _addNumeric(Session tx, String left, String right) async {
    final rows = await tx.execute(
      Sql.named('SELECT (CAST(@left AS numeric)+CAST(@right AS numeric))::numeric::text'),
      parameters: {'left': left, 'right': right},
    );
    return rows.single[0] as String;
  }

  Future<void> _audit(
    Session tx, {
    required String company,
    required String actor,
    required String employee,
    required String action,
    required Map<String, dynamic> details,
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
        'action': action,
        'employee': employee,
        'details': jsonEncode(details),
      },
    );
  }

  Future<void> _actor(Session tx, String actor) async {
    await tx.execute(
      Sql.named("SELECT set_config('hr.actor_id',@actor,true)"),
      parameters: {'actor': actor},
    );
  }

  DateTime _date(String value) {
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) {
      throw const LeaveBalanceUnresolved();
    }
    final parsed = DateTime.tryParse('${value}T00:00:00Z');
    if (parsed == null || _dateKey(parsed) != value) {
      throw const LeaveBalanceUnresolved();
    }
    return parsed;
  }

  String _dateKey(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

  bool _isZeroAmount(String value) =>
      value.replaceAll('.', '').split('').every((digit) => digit == '0');
}

final class _PolicyVersion {
  const _PolicyVersion({
    required this.id,
    required this.version,
    required this.effectiveFrom,
    required this.configuration,
    required this.consumesBalance,
    required this.rules,
  });

  final String id;
  final int version;
  final String effectiveFrom;
  final Map<String, dynamic> configuration;
  final bool? consumesBalance;
  final List<LeaveBalanceRule> rules;
}

final class _ResolvedRule {
  const _ResolvedRule(this.rule, this.serviceState);
  final LeaveBalanceRule rule;
  final String serviceState;
}

final class _Period {
  const _Period(this.start, this.end);
  final DateTime start;
  final DateTime end;
}

final class _ServiceEvent {
  const _ServiceEvent(this.type, this.effectiveOn);
  final String type;
  final String effectiveOn;
}

final class _Assignment {
  const _Assignment(this.id, this.effectiveFrom);
  final String id;
  final String effectiveFrom;
}

final class _GroupMembershipEvent {
  const _GroupMembershipEvent(this.groupId, this.active, this.effectiveFrom);

  final String groupId;
  final bool active;
  final String effectiveFrom;
}

final class _HistoryContext {
  const _HistoryContext({
    required this.services,
    required this.grades,
    required this.employmentTypes,
    required this.employeeGroups,
  });

  final List<_ServiceEvent> services;
  final List<_Assignment> grades;
  final List<_Assignment> employmentTypes;
  final List<_GroupMembershipEvent> employeeGroups;

  String? serviceStateOn(String date) {
    final index = _latestIndex(services, date, (value) => value.effectiveOn);
    if (index < 0) return null;
    final event = services[index];
    return switch (event.type) {
      'service_started' || 'rehired' => 'in_service',
      'terminated' => 'terminated',
      _ => null,
    };
  }

  String? assignmentOn(List<_Assignment> assignments, String date) {
    final index = _latestIndex(assignments, date, (value) => value.effectiveFrom);
    if (index < 0) return null;
    final selected = assignments[index];
    final selectedDate = selected.effectiveFrom;
    if ((index > 0 && assignments[index - 1].effectiveFrom == selectedDate) ||
        (index + 1 < assignments.length &&
            assignments[index + 1].effectiveFrom == selectedDate)) {
      return null;
    }
    return selected.id;
  }

  bool? memberOfGroup(String groupId, String date) {
    String? latestDate;
    bool? active;
    for (final event in employeeGroups) {
      if (event.groupId != groupId || event.effectiveFrom.compareTo(date) > 0) {
        continue;
      }
      if (latestDate == event.effectiveFrom) return null;
      if (latestDate == null || latestDate.compareTo(event.effectiveFrom) < 0) {
        latestDate = event.effectiveFrom;
        active = event.active;
      }
    }
    return active ?? false;
  }

  int _latestIndex<T>(List<T> values, String date, String Function(T) key) {
    var low = 0;
    var high = values.length - 1;
    var found = -1;
    while (low <= high) {
      final middle = (low + high) >> 1;
      if (key(values[middle]).compareTo(date) <= 0) {
        found = middle;
        low = middle + 1;
      } else {
        high = middle - 1;
      }
    }
    return found;
  }
}
