import 'dart:convert';
import 'dart:math';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import '../security/field_cipher.dart';

final class EmployeeDisciplinary {
  EmployeeDisciplinary(this.pool, this.cipher)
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
        SELECT id::text,record_type,status,recorded_on::text,
          follow_up_on::text,version,created_at::text,payload_ciphertext
        FROM hr.employee_disciplinary_record
        WHERE company_id=CAST(@company AS uuid)
          AND employee_id=CAST(@employee AS uuid)
        ORDER BY recorded_on DESC,created_at DESC LIMIT 200
      '''),
      parameters: {'company': company, 'employee': employee},
    );
    return [
      for (final row in rows)
        {
          'id': row[0],
          'record_type': row[1],
          'status': row[2],
          'recorded_on': row[3],
          'follow_up_on': row[4],
          'version': row[5],
          'created_at': row[6],
          'details': await cipher.decrypt(
            row[7] as List<int>,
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
    required String recordType,
    required String recordedOn,
    required String? followUpOn,
    required Map<String, dynamic> details,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    scopeEmployee: employee,
    scopePermissions: ['employee.manage', 'employee.read_sensitive'],
    canonicalInput: jsonEncode([
      'employee.disciplinary.record',
      employee,
      employeeVersion,
      recordType,
      recordedOn,
      followUpOn,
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
          INSERT INTO hr.employee_disciplinary_record(id,company_id,employee_id,
            record_type,status,recorded_on,follow_up_on,payload_ciphertext,created_by)
          VALUES(CAST(@id AS uuid),CAST(@company AS uuid),CAST(@employee AS uuid),
            @type,'open',CAST(@recorded AS date),CAST(@followup AS date),
            @payload,CAST(@actor AS uuid))
        '''),
        parameters: {
          'id': id,
          'company': company,
          'employee': employee,
          'type': recordType,
          'recorded': recordedOn,
          'followup': followUpOn,
          'payload': encrypted,
          'actor': actor,
        },
      );
      await _history(
        tx,
        actor: actor,
        company: company,
        employee: employee,
        record: id,
        action: 'recorded',
        version: 1,
        details: {'action': 'recorded', 'record_type': recordType},
      );
      await _audit(
        tx,
        actor: actor,
        company: company,
        employee: employee,
        action: 'employee.disciplinary_recorded',
        changed: 'disciplinary_record',
      );
      return {
        'id': id,
        'record_type': recordType,
        'status': 'open',
        'recorded_on': recordedOn,
        'follow_up_on': followUpOn,
        'version': 1,
        'created_at': DateTime.now().toUtc().toIso8601String(),
        'details': details,
      };
    },
  );

  Future<Map<String, dynamic>> close({
    required String actor,
    required String company,
    required String employee,
    required String record,
    required String operation,
    required int version,
    required String note,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    scopeEmployee: employee,
    scopePermissions: ['employee.manage', 'employee.read_sensitive'],
    canonicalInput: jsonEncode([
      'employee.disciplinary.close',
      employee,
      record,
      version,
      cipher.fingerprint(note),
    ]),
    mutate: (tx) async {
      await _requireSensitive(tx, company, employee);
      final rows = await tx.execute(
        Sql.named('''
          SELECT record_type,status,recorded_on::text,follow_up_on::text,
            version,created_at::text,payload_ciphertext
          FROM hr.employee_disciplinary_record
          WHERE company_id=CAST(@company AS uuid)
            AND employee_id=CAST(@employee AS uuid)
            AND id=CAST(@record AS uuid) AND version=@version FOR UPDATE
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'record': record,
          'version': version,
        },
      );
      if (rows.isEmpty || rows.single[1] != 'open') {
        throw const OperationConflict();
      }
      var details = await cipher.decrypt(
        rows.single[6] as List<int>,
        company: company,
        employee: employee,
      );
      if (note.isNotEmpty) details = {...details, 'closure_note': note};
      final encrypted = await cipher.encrypt(
        details,
        company: company,
        employee: employee,
      );
      final nextVersion = version + 1;
      await tx.execute(
        Sql.named('''
          UPDATE hr.employee_disciplinary_record
          SET status='closed',version=@next_version,payload_ciphertext=@payload
          WHERE company_id=CAST(@company AS uuid)
            AND employee_id=CAST(@employee AS uuid) AND id=CAST(@record AS uuid)
        '''),
        parameters: {
          'next_version': nextVersion,
          'payload': encrypted,
          'company': company,
          'employee': employee,
          'record': record,
        },
      );
      await _history(
        tx,
        actor: actor,
        company: company,
        employee: employee,
        record: record,
        action: 'closed',
        version: nextVersion,
        details: {'action': 'closed', 'note': note},
      );
      await _audit(
        tx,
        actor: actor,
        company: company,
        employee: employee,
        action: 'employee.disciplinary_record_closed',
        changed: 'status',
      );
      return {
        'id': record,
        'record_type': rows.single[0],
        'status': 'closed',
        'recorded_on': rows.single[2],
        'follow_up_on': rows.single[3],
        'version': nextVersion,
        'created_at': rows.single[5],
        'details': details,
      };
    },
  );

  Future<List<Map<String, dynamic>>> history({
    required String actor,
    required String company,
    required String employee,
    required String record,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    await _requireSensitive(tx, company, employee);
    final rows = await tx.execute(
      Sql.named('''
        SELECT action,version,occurred_at::text,payload_ciphertext
        FROM hr.employee_disciplinary_history
        WHERE company_id=CAST(@company AS uuid)
          AND employee_id=CAST(@employee AS uuid)
          AND record_id=CAST(@record AS uuid)
        ORDER BY id DESC LIMIT 100
      '''),
      parameters: {'company': company, 'employee': employee, 'record': record},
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
    required String record,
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
        INSERT INTO hr.employee_disciplinary_history(company_id,employee_id,
          record_id,user_id,action,version,payload_ciphertext)
        VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),
          CAST(@record AS uuid),CAST(@actor AS uuid),@action,@version,@payload)
      '''),
      parameters: {
        'company': company,
        'employee': employee,
        'record': record,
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
