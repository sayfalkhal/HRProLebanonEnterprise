import 'dart:convert';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import '../application/leave_balance_configuration.dart';
import '../application/work_schedule_on_date.dart';
import '../security/field_cipher.dart';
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

  static const leaveTypes = {'annual', 'sick', 'unpaid', 'personal', 'other'};
  static const _maxPeriods = 100;
  static const _maxDays = 36600;

  Future<Map<String, dynamic>> balance({
    required String actor,
    required String company,
    required String employee,
    required String leaveType,
    required String asOf,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    await _authorizeEmployee(tx, company, employee, manage: false);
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
        _requireSupportedReductions(selected.rule);
        final period = _periodFor(selected.rule, policy.effectiveFrom, cursor);
        if (period.start != cursor) throw const LeaveBalanceUnresolved();
        if (period.end.isAfter(through)) break;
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
          entries.add({
            ...row,
            'balance': await _balanceAt(
              tx,
              company: company,
              employee: employee,
              leaveType: leaveType,
              date: _dateKey(period.end),
            ),
          });
        }
        cursor = period.end.add(const Duration(days: 1));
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
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    scopeEmployee: employee,
    scopePermissions: const ['employee.manage', 'employee.read_sensitive'],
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
    ]),
    mutate: (tx) async {
      await _actor(tx, actor);
      await _lockLedger(tx, company, employee, leaveType);
      await _authorizeEmployee(tx, company, employee, manage: true);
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
      _requireSupportedReductions(selected.rule);
      if (selected.rule.unit != unit) throw const OperationConflict();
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
        sourceCipher: sourceCipher,
        reasonCipher: reasonCipher,
      );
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
      final decoded = row[3] is Map
          ? Map<String, dynamic>.from(row[3] as Map)
          : jsonDecode(row[3] as String) as Map<String, dynamic>;
      late final List<LeaveBalanceRule> rules;
      try {
        rules = LeaveBalanceRule.parse(decoded);
        LeaveBalanceRule.validateEffectiveBoundary(row[2] as String, rules);
      } on FormatException {
        throw const LeaveBalanceUnresolved();
      }
      result.add(_PolicyVersion(
        id: row[0] as String,
        version: row[1] as int,
        effectiveFrom: row[2] as String,
        configuration: decoded,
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
    final rules = LeaveBalanceRule.parse(configuration);
    if (rules.isEmpty) throw const LeaveBalanceUnresolved();
    final context = history ?? await _readHistory(tx, company, employee, date);
    final serviceState = context.serviceStateOn(date);
    if (serviceState == null) throw const LeaveBalanceUnresolved();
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
        'contract' => null,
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
    if (top.length != 1) throw const LeaveBalanceUnresolved();
    return _ResolvedRule(top.single, serviceState);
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
    if (gradeRows.length > 5000 || typeRows.length > 5000) {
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
    String? openingRequestId,
    List<int>? sourceCipher,
    List<int>? reasonCipher,
  }) async {
    final rows = await tx.execute(
      Sql.named('''
        INSERT INTO hr.employee_leave_balance_ledger(
          company_id,employee_id,leave_type,ledger_version,event_type,amount,unit,
          effective_on,period_start,period_end,policy_id,policy_version,rule_id,
          opening_request_id,operation_id,source_ciphertext,reason_ciphertext,created_by)
        VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),@leave_type,@version,
          @event_type,CAST(@amount AS numeric),@unit,CAST(@effective_on AS date),
          CAST(@period_start AS date),CAST(@period_end AS date),
          CAST(@policy_id AS uuid),@policy_version,CAST(@rule_id AS uuid),
          CAST(@opening_request_id AS uuid),CAST(@operation AS uuid),@source,
          @reason,CAST(@actor AS uuid))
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
        'operation': operation,
        'source': sourceCipher,
        'reason': reasonCipher,
        'actor': actor,
      },
    );
    return rows.single[0] as String;
  }

  Future<void> _authorizeEmployee(
    Session tx,
    String company,
    String employee, {
    required bool manage,
  }) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT EXISTS (SELECT 1 FROM hr.employee
            WHERE company_id=CAST(@company AS uuid) AND id=CAST(@employee AS uuid)
              AND archived_at IS NULL),
          (hr.employee_has_access(CAST(@company AS uuid),CAST(@employee AS uuid),'employee.read')
            OR hr.employee_has_access(CAST(@company AS uuid),CAST(@employee AS uuid),'employee.manage')),
          hr.attendance_employee_has_access(CAST(@company AS uuid),CAST(@employee AS uuid),'employee.read_sensitive'),
          hr.employee_has_access(CAST(@company AS uuid),CAST(@employee AS uuid),'employee.manage')
      '''),
      parameters: {'company': company, 'employee': employee},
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

  void _requireSupportedReductions(LeaveBalanceRule rule) {
    if (rule.expiryMode != 'none' ||
        rule.carryoverMode != 'all' ||
        rule.balanceCapMode != 'unlimited') {
      throw const LeaveBalanceUnresolved();
    }
  }

  bool _isZeroAmount(String value) =>
      value.replaceAll('.', '').split('').every((digit) => digit == '0');
}

final class _PolicyVersion {
  const _PolicyVersion({
    required this.id,
    required this.version,
    required this.effectiveFrom,
    required this.configuration,
    required this.rules,
  });

  final String id;
  final int version;
  final String effectiveFrom;
  final Map<String, dynamic> configuration;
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

final class _HistoryContext {
  const _HistoryContext({
    required this.services,
    required this.grades,
    required this.employmentTypes,
  });

  final List<_ServiceEvent> services;
  final List<_Assignment> grades;
  final List<_Assignment> employmentTypes;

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
