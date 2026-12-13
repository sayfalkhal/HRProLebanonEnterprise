import 'dart:convert';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import '../security/field_cipher.dart';

final class EmployeeProfilePhotos {
  EmployeeProfilePhotos(this.pool, this.cipher)
    : operations = IdempotentOperations(pool);

  final Pool<void> pool;
  final FieldCipher cipher;
  final IdempotentOperations operations;

  Future<Map<String, dynamic>?> get({
    required String actor,
    required String company,
    required String employee,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    await _requireSensitive(tx, company, employee);
    final rows = await tx.execute(
      Sql.named('''
        SELECT version,payload_ciphertext,updated_at::text
        FROM hr.employee_profile_photo
        WHERE company_id=CAST(@company AS uuid)
          AND employee_id=CAST(@employee AS uuid)
      '''),
      parameters: {'company': company, 'employee': employee},
    );
    if (rows.isEmpty) return null;
    final payload = await cipher.decrypt(
      rows.single[1] as List<int>,
      company: company,
      employee: employee,
    );
    return {
      'version': rows.single[0],
      'content_type': payload['content_type'],
      'content_base64': payload['content_base64'],
      'updated_at': rows.single[2],
    };
  });

  Future<Map<String, dynamic>> set({
    required String actor,
    required String company,
    required String employee,
    required String operation,
    required int employeeVersion,
    required int photoVersion,
    required String contentType,
    required List<int> bytes,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    scopeEmployee: employee,
    scopePermissions: ['employee.manage', 'employee.read_sensitive'],
    canonicalInput: jsonEncode([
      'employee.profile_photo.set',
      employee,
      employeeVersion,
      photoVersion,
      contentType,
      cipher.fingerprint(base64Encode(bytes)),
    ]),
    mutate: (tx) async {
      await _requireSensitive(tx, company, employee);
      final employees = await tx.execute(
        Sql.named('''
          SELECT id FROM hr.employee
          WHERE company_id=CAST(@company AS uuid)
            AND id=CAST(@employee AS uuid) AND archived_at IS NULL
            AND version=@version FOR UPDATE
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'version': employeeVersion,
        },
      );
      if (employees.isEmpty) throw const OperationConflict();
      final encrypted = await cipher.encrypt(
        {'content_type': contentType, 'content_base64': base64Encode(bytes)},
        company: company,
        employee: employee,
      );
      final existing = await tx.execute(
        Sql.named('''
          SELECT version FROM hr.employee_profile_photo
          WHERE company_id=CAST(@company AS uuid)
            AND employee_id=CAST(@employee AS uuid) FOR UPDATE
        '''),
        parameters: {'company': company, 'employee': employee},
      );
      final int nextVersion;
      if (photoVersion == 0 && existing.isEmpty) {
        nextVersion = 1;
        await tx.execute(
          Sql.named('''
            INSERT INTO hr.employee_profile_photo(company_id,employee_id,
              version,payload_ciphertext,created_by)
            VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),1,
              @payload,CAST(@actor AS uuid))
          '''),
          parameters: {
            'company': company,
            'employee': employee,
            'payload': encrypted,
            'actor': actor,
          },
        );
      } else if (existing.isNotEmpty && existing.single[0] == photoVersion) {
        nextVersion = photoVersion + 1;
        await tx.execute(
          Sql.named('''
            UPDATE hr.employee_profile_photo
            SET version=@next_version,payload_ciphertext=@payload,updated_at=now()
            WHERE company_id=CAST(@company AS uuid)
              AND employee_id=CAST(@employee AS uuid)
          '''),
          parameters: {
            'next_version': nextVersion,
            'payload': encrypted,
            'company': company,
            'employee': employee,
          },
        );
      } else {
        throw const OperationConflict();
      }
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.audit_event(company_id,user_id,action,resource_id,details)
          VALUES(CAST(@company AS uuid),CAST(@actor AS uuid),
            'employee.profile_photo_changed',CAST(@employee AS uuid),
            CAST(@details AS jsonb))
        '''),
        parameters: {
          'company': company,
          'actor': actor,
          'employee': employee,
          'details': jsonEncode({'changed': 'profile_photo'}),
        },
      );
      return {
        'version': nextVersion,
        'content_type': contentType,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      };
    },
  );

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
}
