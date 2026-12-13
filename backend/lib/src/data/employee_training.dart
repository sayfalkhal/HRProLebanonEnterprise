import 'dart:convert';
import 'dart:math';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import '../security/field_cipher.dart';

final class EmployeeTraining {
  EmployeeTraining(this.pool, this.cipher)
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
        SELECT id::text,training_type,status,starts_on::text,ends_on::text,
          duration_hours,version,created_at::text,payload_ciphertext,
          session_result_id::text
        FROM hr.employee_training_record
        WHERE company_id=CAST(@company AS uuid)
          AND employee_id=CAST(@employee AS uuid)
        ORDER BY starts_on DESC,created_at DESC LIMIT 200
      '''),
      parameters: {'company': company, 'employee': employee},
    );
    return [
      for (final row in rows)
        {
          'id': row[0],
          'training_type': row[1],
          'status': row[2],
          'starts_on': row[3],
          'ends_on': row[4],
          'duration_hours': row[5],
          'version': row[6],
          'created_at': row[7],
          'session_result_id': row[9],
          'details': await cipher.decrypt(
            row[8] as List<int>,
            company: company,
            employee: employee,
          ),
        },
    ];
  });

  Future<List<Map<String, dynamic>>> linkableResults({
    required String actor,
    required String company,
    required String employee,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    final access = await tx.execute(
      Sql.named('''
        SELECT hr.employee_has_access(CAST(@company AS uuid),
            CAST(@employee AS uuid),'employee.manage')
          AND hr.employee_has_access(CAST(@company AS uuid),
            CAST(@employee AS uuid),'employee.read_sensitive')
      '''),
      parameters: {'company': company, 'employee': employee},
    );
    if (access.single[0] != true) throw const OperationDenied();
    final rows = await tx.execute(
      Sql.named('''
        SELECT r.id::text,r.session_id::text,s.starts_at::text,s.ends_at::text,
          c.id::text,c.name_ar,c.name_en,c.name_fr
        FROM hr.training_result r
        JOIN hr.training_session s
          ON s.company_id=r.company_id AND s.id=r.session_id
        LEFT JOIN hr.training_course c
          ON c.company_id=s.company_id AND c.id=s.course_id
        WHERE r.company_id=CAST(@company AS uuid)
          AND r.employee_id=CAST(@employee AS uuid)
          AND r.review_status='approved'
          AND NOT EXISTS (
            SELECT 1 FROM hr.employee_training_record et
            WHERE et.company_id=r.company_id
              AND et.employee_id=r.employee_id
              AND et.session_result_id=r.id
          )
        ORDER BY s.starts_at DESC,r.id
        LIMIT 100
      '''),
      parameters: {'company': company, 'employee': employee},
    );
    return [
      for (final row in rows)
        {
          'id': row[0],
          'session_id': row[1],
          'starts_at': row[2],
          'ends_at': row[3],
          'course_name': row[4] == null
              ? null
              : {'ar': row[5], 'en': row[6], 'fr': row[7]},
        },
    ];
  });

  Future<Map<String, dynamic>> record({
    required String actor,
    required String company,
    required String employee,
    required String operation,
    required int employeeVersion,
    required String trainingType,
    required String status,
    required String startsOn,
    required String endsOn,
    required int durationHours,
    required Map<String, dynamic> details,
    String? sessionResultId,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    scopeEmployee: employee,
    scopePermissions: ['employee.manage', 'employee.read_sensitive'],
    canonicalInput: jsonEncode([
      'employee.training.record',
      employee,
      employeeVersion,
      trainingType,
      status,
      startsOn,
      endsOn,
      durationHours,
      cipher.fingerprint(jsonEncode(details)),
      if (sessionResultId != null) sessionResultId,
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
      if (sessionResultId != null) {
        final results = await tx.execute(
          Sql.named('''
            SELECT id FROM hr.training_result
            WHERE company_id=CAST(@company AS uuid)
              AND employee_id=CAST(@employee AS uuid)
              AND id=CAST(@session_result AS uuid)
              AND review_status='approved'
            FOR SHARE
          '''),
          parameters: {
            'company': company,
            'employee': employee,
            'session_result': sessionResultId,
          },
        );
        if (results.isEmpty) throw const OperationConflict();
        final linkedRecords = await tx.execute(
          Sql.named('''
            SELECT id FROM hr.employee_training_record
            WHERE company_id=CAST(@company AS uuid)
              AND employee_id=CAST(@employee AS uuid)
              AND session_result_id=CAST(@session_result AS uuid)
            LIMIT 1
          '''),
          parameters: {
            'company': company,
            'employee': employee,
            'session_result': sessionResultId,
          },
        );
        if (linkedRecords.isNotEmpty) throw const OperationConflict();
      }
      final id = _uuidV4();
      final encrypted = await cipher.encrypt(
        details,
        company: company,
        employee: employee,
      );
      try {
        await tx.execute(
          Sql.named('''
            INSERT INTO hr.employee_training_record(id,company_id,employee_id,
              training_type,status,starts_on,ends_on,duration_hours,
              payload_ciphertext,created_by,session_result_id)
            VALUES(CAST(@id AS uuid),CAST(@company AS uuid),CAST(@employee AS uuid),
              @type,@status,CAST(@starts AS date),CAST(@ends AS date),@hours,
              @payload,CAST(@actor AS uuid),CAST(@session_result AS uuid))
          '''),
          parameters: {
            'id': id,
            'company': company,
            'employee': employee,
            'type': trainingType,
            'status': status,
            'starts': startsOn,
            'ends': endsOn,
            'hours': durationHours,
            'payload': encrypted,
            'actor': actor,
            'session_result': sessionResultId,
          },
        );
      } on ServerException catch (error) {
        if (sessionResultId != null && error.code == '23505') {
          throw const OperationConflict();
        }
        rethrow;
      }
      await _history(
        tx,
        actor: actor,
        company: company,
        employee: employee,
        training: id,
        action: 'recorded',
        version: 1,
        details: {
          'action': 'recorded',
          'status': status,
          if (sessionResultId != null) 'session_result_id': sessionResultId,
        },
      );
      await _audit(
        tx,
        actor: actor,
        company: company,
        employee: employee,
        action: 'employee.training_recorded',
        changed: 'training',
      );
      return {
        'id': id,
        'training_type': trainingType,
        'status': status,
        'starts_on': startsOn,
        'ends_on': endsOn,
        'duration_hours': durationHours,
        'version': 1,
        'created_at': DateTime.now().toUtc().toIso8601String(),
        'session_result_id': sessionResultId,
        'details': details,
      };
    },
  );

  Future<Map<String, dynamic>> setStatus({
    required String actor,
    required String company,
    required String employee,
    required String training,
    required String operation,
    required int version,
    required String status,
    required String note,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    scopeEmployee: employee,
    scopePermissions: ['employee.manage', 'employee.read_sensitive'],
    canonicalInput: jsonEncode([
      'employee.training.status',
      employee,
      training,
      version,
      status,
      cipher.fingerprint(note),
    ]),
    mutate: (tx) async {
      await _requireSensitive(tx, company, employee);
      final rows = await tx.execute(
        Sql.named('''
          SELECT training_type,status,starts_on::text,ends_on::text,
            duration_hours,version,created_at::text,payload_ciphertext,
            session_result_id::text
          FROM hr.employee_training_record
          WHERE company_id=CAST(@company AS uuid)
            AND employee_id=CAST(@employee AS uuid)
            AND id=CAST(@training AS uuid) AND version=@version FOR UPDATE
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'training': training,
          'version': version,
        },
      );
      if (rows.isEmpty) throw const OperationConflict();
      final oldStatus = rows.single[1] as String;
      final allowed = oldStatus == 'planned'
          ? {'in_progress', 'completed', 'cancelled'}.contains(status)
          : oldStatus == 'in_progress' &&
                {'completed', 'cancelled'}.contains(status);
      if (!allowed) throw const OperationConflict();
      var details = await cipher.decrypt(
        rows.single[7] as List<int>,
        company: company,
        employee: employee,
      );
      if (note.isNotEmpty) details = {...details, 'status_note': note};
      final encrypted = await cipher.encrypt(
        details,
        company: company,
        employee: employee,
      );
      final nextVersion = version + 1;
      await tx.execute(
        Sql.named('''
          UPDATE hr.employee_training_record
          SET status=@status,version=@next_version,payload_ciphertext=@payload
          WHERE company_id=CAST(@company AS uuid)
            AND employee_id=CAST(@employee AS uuid) AND id=CAST(@training AS uuid)
        '''),
        parameters: {
          'status': status,
          'next_version': nextVersion,
          'payload': encrypted,
          'company': company,
          'employee': employee,
          'training': training,
        },
      );
      await _history(
        tx,
        actor: actor,
        company: company,
        employee: employee,
        training: training,
        action: 'status_changed',
        version: nextVersion,
        details: {'from': oldStatus, 'to': status, 'note': note},
      );
      await _audit(
        tx,
        actor: actor,
        company: company,
        employee: employee,
        action: 'employee.training_status_changed',
        changed: 'status',
      );
      return {
        'id': training,
        'training_type': rows.single[0],
        'status': status,
        'starts_on': rows.single[2],
        'ends_on': rows.single[3],
        'duration_hours': rows.single[4],
        'version': nextVersion,
        'created_at': rows.single[6],
        'session_result_id': rows.single[8],
        'details': details,
      };
    },
  );

  Future<List<Map<String, dynamic>>> history({
    required String actor,
    required String company,
    required String employee,
    required String training,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    await _requireSensitive(tx, company, employee);
    final rows = await tx.execute(
      Sql.named('''
        SELECT action,version,occurred_at::text,payload_ciphertext
        FROM hr.employee_training_history
        WHERE company_id=CAST(@company AS uuid)
          AND employee_id=CAST(@employee AS uuid)
          AND training_id=CAST(@training AS uuid)
        ORDER BY id DESC LIMIT 100
      '''),
      parameters: {
        'company': company,
        'employee': employee,
        'training': training,
      },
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

  Future<void> _history(
    Session tx, {
    required String actor,
    required String company,
    required String employee,
    required String training,
    required String action,
    required int version,
    required Map<String, dynamic> details,
  }) async {
    final encrypted = await cipher.encrypt(
      details,
      company: company,
      employee: employee,
    );
    await tx.execute(
      Sql.named('''
        INSERT INTO hr.employee_training_history(company_id,employee_id,
          training_id,user_id,action,version,payload_ciphertext)
        VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),
          CAST(@training AS uuid),CAST(@actor AS uuid),@action,@version,@payload)
      '''),
      parameters: {
        'company': company,
        'employee': employee,
        'training': training,
        'actor': actor,
        'action': action,
        'version': version,
        'payload': encrypted,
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
        'details': jsonEncode({'changed': changed}),
      },
    );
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
