import 'dart:convert';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';

/// Append-only, request-scoped leave consumption and reversal records.
///
/// Quantities are decimal strings so callers can preserve the exact value
/// produced by the leave consumption calculator without a floating-point hop.
/// The leave balance engine remains the authority for balance calculation and
/// is intentionally not called from this ledger.
final class LeaveConsumptionLedger {
  LeaveConsumptionLedger(this.pool)
    : operations = IdempotentOperations(pool);

  final Pool<void> pool;
  final IdempotentOperations operations;

  static const _scopePermissions = <String>[
    'employee.manage',
    'employee.read_sensitive',
  ];
  static final _amountPattern = RegExp(
    r'^(?:0|[1-9][0-9]{0,8})(?:\.[0-9]{1,6})?$',
  );
  static final _datePattern = RegExp(r'^\d{4}-\d{2}-\d{2}$');

  /// Records one consumption for an already approved leave request.
  ///
  /// The caller supplies an exact positive decimal quantity and its unit; this
  /// method does not derive legal or policy quantities from dates. A unique
  /// database constraint and operation receipt prevent duplicate consumption
  /// records. This method does not debit the leave balance or allocate balance
  /// lots. A caller must include this call in the same transaction as the
  /// matching balance reduction and lot allocations; a standalone call only
  /// records consumption and is not a balance deduction.
  Future<Map<String, dynamic>> recordConsumption({
    required String actor,
    required String company,
    required String employee,
    required String leave,
    required int leaveVersion,
    required String operation,
    required String amount,
    required String unit,
    required String effectiveOn,
    Session? withinTransaction,
  }) {
    _validateAmount(amount, positive: true);
    _validateUnit(unit);
    _validateDate(effectiveOn);
    if (leaveVersion < 1) throw const FormatException('Invalid leave version');

    return operations.apply(
      actor: actor,
      company: company,
      operation: operation,
      permission: 'employee.manage',
      scopeEmployee: employee,
      scopePermissions: _scopePermissions,
      withinTransaction: withinTransaction,
      canonicalInput: jsonEncode([
        'employee.leave.consumption',
        employee,
        leave,
        leaveVersion,
        amount,
        unit,
        effectiveOn,
      ]),
      mutate: (tx) async {
        final request = await tx.execute(
          Sql.named('''
            SELECT leave_type,starts_on::text,ends_on::text,status,version
            FROM hr.employee_leave
            WHERE company_id=CAST(@company AS uuid)
              AND employee_id=CAST(@employee AS uuid)
              AND id=CAST(@leave AS uuid)
            FOR UPDATE
          '''),
          parameters: {
            'company': company,
            'employee': employee,
            'leave': leave,
          },
        );
        if (request.isEmpty ||
            request.single[3] != 'approved' ||
            request.single[4] != leaveVersion) {
          throw const OperationConflict();
        }
        final startsOn = request.single[1] as String;
        final endsOn = request.single[2] as String;
        if (effectiveOn.compareTo(startsOn) < 0 ||
            effectiveOn.compareTo(endsOn) > 0) {
          throw const OperationConflict();
        }
        await _requireOpenPayrollPeriod(
          tx,
          company: company,
          effectiveOn: effectiveOn,
        );

        try {
          final inserted = await tx.execute(
            Sql.named('''
              INSERT INTO hr.employee_leave_consumption_ledger(
                company_id,employee_id,leave_id,event_type,amount,unit,
                effective_on,operation_id,created_by)
              VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),
                CAST(@leave AS uuid),'consumption',CAST(@amount AS numeric),
                @unit,CAST(@effective_on AS date),CAST(@operation AS uuid),
                CAST(@actor AS uuid))
              RETURNING id::text
            '''),
            parameters: {
              'company': company,
              'employee': employee,
              'leave': leave,
              'amount': amount,
              'unit': unit,
              'effective_on': effectiveOn,
              'operation': operation,
              'actor': actor,
            },
          );
          final id = inserted.single[0] as String;
          await _audit(
            tx,
            actor: actor,
            company: company,
            employee: employee,
            action: 'employee.leave_consumption_recorded',
            details: {'ledger_id': id, 'leave_id': leave},
          );
          return {
            'id': id,
            'leave_id': leave,
            'event_type': 'consumption',
            'amount': amount,
            'unit': unit,
            'effective_on': effectiveOn,
          };
        } on ServerException catch (error) {
          if (error.code == '23505' || error.code == 'P0409') {
            throw const OperationConflict();
          }
          rethrow;
        }
      },
    );
  }

  /// Appends a reversal for one prior consumption after an explicit
  /// cancellation transition. Integration must perform that transition in
  /// [withinTransaction]; the current T021 decision flow has no cancellation
  /// state and therefore cannot call this successfully yet.
  Future<Map<String, dynamic>> reverseConsumption({
    required String actor,
    required String company,
    required String employee,
    required String leave,
    required int cancelledLeaveVersion,
    required String consumptionId,
    required String operation,
    required String reversalEffectiveOn,
    Session? withinTransaction,
  }) {
    _validateDate(reversalEffectiveOn);
    if (cancelledLeaveVersion < 1) {
      throw const FormatException('Invalid leave version');
    }

    return operations.apply(
      actor: actor,
      company: company,
      operation: operation,
      permission: 'employee.manage',
      scopeEmployee: employee,
      scopePermissions: _scopePermissions,
      withinTransaction: withinTransaction,
      canonicalInput: jsonEncode([
        'employee.leave.consumption.reverse',
        employee,
        leave,
        cancelledLeaveVersion,
        consumptionId,
        reversalEffectiveOn,
      ]),
      mutate: (tx) async {
        final request = await tx.execute(
          Sql.named('''
            SELECT status,version
            FROM hr.employee_leave
            WHERE company_id=CAST(@company AS uuid)
              AND employee_id=CAST(@employee AS uuid)
              AND id=CAST(@leave AS uuid)
            FOR UPDATE
          '''),
          parameters: {
            'company': company,
            'employee': employee,
            'leave': leave,
          },
        );
        if (request.isEmpty ||
            request.single[0] != 'cancelled' ||
            request.single[1] != cancelledLeaveVersion) {
          throw const OperationConflict();
        }

        final consumption = await tx.execute(
          Sql.named('''
            SELECT amount::text,unit,effective_on::text
            FROM hr.employee_leave_consumption_ledger
            WHERE company_id=CAST(@company AS uuid)
              AND employee_id=CAST(@employee AS uuid)
              AND leave_id=CAST(@leave AS uuid)
              AND id=CAST(@consumption AS uuid)
              AND event_type='consumption'
            FOR UPDATE
          '''),
          parameters: {
            'company': company,
            'employee': employee,
            'leave': leave,
            'consumption': consumptionId,
          },
        );
        if (consumption.isEmpty) throw const OperationConflict();
        final amount = consumption.single[0] as String;
        final unit = consumption.single[1] as String;
        final consumedOn = consumption.single[2] as String;
        if (reversalEffectiveOn.compareTo(consumedOn) < 0) {
          throw const OperationConflict();
        }
        await _requireOpenPayrollPeriod(
          tx,
          company: company,
          effectiveOn: reversalEffectiveOn,
        );

        try {
          final inserted = await tx.execute(
            Sql.named('''
              INSERT INTO hr.employee_leave_consumption_ledger(
                company_id,employee_id,leave_id,event_type,amount,unit,
                effective_on,operation_id,reverses_id,created_by)
              VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),
                CAST(@leave AS uuid),'reversal',-CAST(@amount AS numeric),
                @unit,CAST(@effective_on AS date),CAST(@operation AS uuid),
                CAST(@reverses_id AS uuid),CAST(@actor AS uuid))
              RETURNING id::text
            '''),
            parameters: {
              'company': company,
              'employee': employee,
              'leave': leave,
              'amount': amount,
              'unit': unit,
              'effective_on': reversalEffectiveOn,
              'operation': operation,
              'reverses_id': consumptionId,
              'actor': actor,
            },
          );
          final id = inserted.single[0] as String;
          await _audit(
            tx,
            actor: actor,
            company: company,
            employee: employee,
            action: 'employee.leave_consumption_reversed',
            details: {
              'ledger_id': id,
              'reverses_id': consumptionId,
              'leave_id': leave,
            },
          );
          return {
            'id': id,
            'leave_id': leave,
            'event_type': 'reversal',
            'amount': '-$amount',
            'unit': unit,
            'effective_on': reversalEffectiveOn,
            'reverses_id': consumptionId,
          };
        } on ServerException catch (error) {
          if (error.code == '23505' || error.code == 'P0409') {
            throw const OperationConflict();
          }
          rethrow;
        }
      },
    );
  }

  /// Reads the immutable history for a single employee leave request.
  Future<List<Map<String, dynamic>>> history({
    required String actor,
    required String company,
    required String employee,
    required String leave,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    final authorized = await tx.execute(
      Sql.named('''
        SELECT branch_id::text
        FROM hr.lock_authorized_employee(
          CAST(@company AS uuid),CAST(@employee AS uuid),
          ARRAY['employee.read_sensitive']::text[])
      '''),
      parameters: {'company': company, 'employee': employee},
    );
    if (authorized.isEmpty) throw const OperationDenied();
    final rows = await tx.execute(
      Sql.named('''
        SELECT l.id::text,l.event_type,l.amount::text,l.unit,
          l.effective_on::text,l.reverses_id::text,l.created_at::text
        FROM hr.employee_leave_consumption_ledger l
        JOIN hr.employee_leave r ON r.company_id=l.company_id
          AND r.employee_id=l.employee_id AND r.id=l.leave_id
        WHERE l.company_id=CAST(@company AS uuid)
          AND l.employee_id=CAST(@employee AS uuid)
          AND l.leave_id=CAST(@leave AS uuid)
        ORDER BY l.created_at,l.id
        LIMIT 200
      '''),
      parameters: {
        'company': company,
        'employee': employee,
        'leave': leave,
      },
    );
    return [
      for (final row in rows)
        {
          'id': row[0],
          'event_type': row[1],
          'amount': row[2],
          'unit': row[3],
          'effective_on': row[4],
          'reverses_id': row[5],
          'created_at': row[6],
        },
    ];
  });

  Future<void> _requireOpenPayrollPeriod(
    Session tx, {
    required String company,
    required String effectiveOn,
  }) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT EXISTS (
          SELECT 1
          FROM hr.payroll_period p
          JOIN hr.payroll_run r ON r.company_id=p.company_id
            AND r.period_id=p.id
          WHERE p.company_id=CAST(@company AS uuid)
            AND CAST(@effective_on AS date) BETWEEN p.starts_on AND p.ends_on
            AND r.status IN ('locked','paid','accounting_exported')
        )
      '''),
      parameters: {'company': company, 'effective_on': effectiveOn},
    );
    if (rows.single[0] == true) throw const OperationConflict();
  }

  Future<void> _actor(Session tx, String actor) async {
    await tx.execute(
      Sql.named("SELECT set_config('hr.actor_id',@actor,true)"),
      parameters: {'actor': actor},
    );
  }

  Future<void> _audit(
    Session tx, {
    required String actor,
    required String company,
    required String employee,
    required String action,
    required Map<String, String> details,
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

  void _validateAmount(String amount, {required bool positive}) {
    if (!_amountPattern.hasMatch(amount)) {
      throw const FormatException('Invalid leave consumption amount');
    }
    if (positive && !amount.replaceAll('.', '').contains(RegExp(r'[1-9]'))) {
      throw const FormatException('Leave consumption amount must be positive');
    }
  }

  void _validateUnit(String unit) {
    if (!{'days', 'hours'}.contains(unit)) {
      throw const FormatException('Invalid leave consumption unit');
    }
  }

  void _validateDate(String value) {
    final parsed = DateTime.tryParse(value);
    if (!_datePattern.hasMatch(value) ||
        parsed == null ||
        parsed.toIso8601String().substring(0, 10) != value) {
      throw const FormatException('Invalid leave consumption date');
    }
  }
}

