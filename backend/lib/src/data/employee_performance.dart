import 'dart:convert';
import 'dart:math';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import '../security/field_cipher.dart';

final class EmployeePerformance {
  EmployeePerformance(this.pool, this.cipher)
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
        SELECT id::text,review_period,period_start::text,period_end::text,
          overall_rating,created_at::text,payload_ciphertext
        FROM hr.employee_performance_review
        WHERE company_id=CAST(@company AS uuid)
          AND employee_id=CAST(@employee AS uuid)
        ORDER BY period_end DESC,created_at DESC LIMIT 200
      '''),
      parameters: {'company': company, 'employee': employee},
    );
    return [
      for (final row in rows)
        {
          'id': row[0],
          'review_period': row[1],
          'period_start': row[2],
          'period_end': row[3],
          'overall_rating': row[4],
          'created_at': row[5],
          'details': await cipher.decrypt(
            row[6] as List<int>,
            company: company,
            employee: employee,
          ),
        },
    ];
  });

  Future<Map<String, dynamic>> record({
    required String actor,
    required String company,
    required String employee,
    required String operation,
    required int employeeVersion,
    required String reviewPeriod,
    required String periodStart,
    required String periodEnd,
    required int rating,
    required Map<String, dynamic> details,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    scopeEmployee: employee,
    scopePermissions: ['employee.manage', 'employee.read_sensitive'],
    canonicalInput: jsonEncode([
      'employee.performance.record',
      employee,
      employeeVersion,
      reviewPeriod,
      periodStart,
      periodEnd,
      rating,
      cipher.fingerprint(jsonEncode(details)),
    ]),
    mutate: (tx) async {
      await _requireSensitive(tx, company, employee);
      final employees = await tx.execute(
        Sql.named('''
          SELECT id FROM hr.employee
          WHERE company_id=CAST(@company AS uuid)
            AND id=CAST(@employee AS uuid) AND archived_at IS NULL
            AND status IN ('active','suspended') AND version=@version FOR UPDATE
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'version': employeeVersion,
        },
      );
      if (employees.isEmpty) throw const OperationConflict();
      final id = _uuidV4();
      final encrypted = await cipher.encrypt(
        details,
        company: company,
        employee: employee,
      );
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.employee_performance_review(id,company_id,employee_id,
            review_period,period_start,period_end,overall_rating,
            payload_ciphertext,created_by)
          VALUES(CAST(@id AS uuid),CAST(@company AS uuid),CAST(@employee AS uuid),
            @period,CAST(@starts AS date),CAST(@ends AS date),@rating,
            @payload,CAST(@actor AS uuid))
        '''),
        parameters: {
          'id': id,
          'company': company,
          'employee': employee,
          'period': reviewPeriod,
          'starts': periodStart,
          'ends': periodEnd,
          'rating': rating,
          'payload': encrypted,
          'actor': actor,
        },
      );
      final event = {
        'action': 'recorded',
        'review_period': reviewPeriod,
        'overall_rating': rating,
      };
      final eventCiphertext = await cipher.encrypt(
        event,
        company: company,
        employee: employee,
      );
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.employee_performance_history(company_id,employee_id,
            review_id,user_id,action,version,payload_ciphertext)
          VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),
            CAST(@review AS uuid),CAST(@actor AS uuid),'recorded',1,@payload)
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'review': id,
          'actor': actor,
          'payload': eventCiphertext,
        },
      );
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.audit_event(company_id,user_id,action,resource_id,details)
          VALUES(CAST(@company AS uuid),CAST(@actor AS uuid),
            'employee.performance_review_recorded',CAST(@employee AS uuid),
            CAST(@details AS jsonb))
        '''),
        parameters: {
          'company': company,
          'actor': actor,
          'employee': employee,
          'details': jsonEncode({'changed': 'performance_review'}),
        },
      );
      return {
        'id': id,
        'review_period': reviewPeriod,
        'period_start': periodStart,
        'period_end': periodEnd,
        'overall_rating': rating,
        'created_at': DateTime.now().toUtc().toIso8601String(),
        'details': details,
      };
    },
  );

  Future<List<Map<String, dynamic>>> history({
    required String actor,
    required String company,
    required String employee,
    required String review,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    await _requireSensitive(tx, company, employee);
    final rows = await tx.execute(
      Sql.named('''
        SELECT action,version,occurred_at::text,payload_ciphertext
        FROM hr.employee_performance_history
        WHERE company_id=CAST(@company AS uuid)
          AND employee_id=CAST(@employee AS uuid)
          AND review_id=CAST(@review AS uuid)
        ORDER BY id DESC LIMIT 100
      '''),
      parameters: {'company': company, 'employee': employee, 'review': review},
    );
    return [
      for (final row in rows)
        {
          'action': row[0],
          'version': row[1],
          'occurred_at': row[2],
          'details': await cipher.decrypt(
            row[3] as List<int>,
            company: company,
            employee: employee,
          ),
        },
    ];
  });

  Future<void> _actor(Session tx, String actor) async {
    await tx.execute(
      Sql.named("SELECT set_config('hr.actor_id',@actor,true)"),
      parameters: {'actor': actor},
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

  String _uuidV4() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes.map((value) => value.toRadixString(16).padLeft(2, '0'));
    final value = hex.join();
    return '${value.substring(0, 8)}-${value.substring(8, 12)}-'
        '${value.substring(12, 16)}-${value.substring(16, 20)}-'
        '${value.substring(20)}';
  }
}
