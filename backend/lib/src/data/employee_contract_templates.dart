import 'dart:convert';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import '../security/field_cipher.dart';

final class EmployeeContractTemplates {
  EmployeeContractTemplates(this.pool, this.cipher)
    : operations = IdempotentOperations(pool);

  static const _cipherSubject = 'contract-template';
  final Pool<void> pool;
  final FieldCipher cipher;
  final IdempotentOperations operations;

  Future<List<Map<String, dynamic>>> list({
    required String actor,
    required String company,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    await _requireSensitiveRead(tx, company);
    final rows = await tx.execute(
      Sql.named('''
        SELECT id::text,version,created_at::text,updated_at::text,
          payload_ciphertext
        FROM hr.employee_contract_template
        WHERE company_id=CAST(@company AS uuid) AND archived_at IS NULL
        ORDER BY updated_at DESC,id LIMIT 100
      '''),
      parameters: {'company': company},
    );
    final result = <Map<String, dynamic>>[];
    for (final row in rows) {
      result.add({
        'id': row[0],
        'version': row[1],
        'created_at': row[2],
        'updated_at': row[3],
        ...await cipher.decrypt(
          row[4] as List<int>,
          company: company,
          employee: _cipherSubject,
        ),
      });
    }
    return result;
  });

  Future<Map<String, dynamic>> create({
    required String actor,
    required String company,
    required String operation,
    required Map<String, dynamic> template,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    canonicalInput: jsonEncode(['employee.contract_template.create', template]),
    mutate: (tx) async {
      await _requireSensitiveRead(tx, company);
      final ciphertext = await cipher.encrypt(
        template,
        company: company,
        employee: _cipherSubject,
      );
      final rows = await tx.execute(
        Sql.named('''
          INSERT INTO hr.employee_contract_template(
            company_id,created_by,updated_by,payload_ciphertext)
          VALUES(CAST(@company AS uuid),CAST(@actor AS uuid),
            CAST(@actor AS uuid),@payload)
          RETURNING id::text,version
        '''),
        parameters: {'company': company, 'actor': actor, 'payload': ciphertext},
      );
      final id = rows.single[0] as String;
      final version = rows.single[1] as int;
      await _audit(
        tx,
        actor: actor,
        company: company,
        action: 'employee.contract_template_created',
        template: id,
        version: version,
      );
      return {'id': id, 'version': version};
    },
  );

  Future<Map<String, dynamic>> update({
    required String actor,
    required String company,
    required String templateId,
    required String operation,
    required int expectedVersion,
    required Map<String, dynamic> template,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    canonicalInput: jsonEncode([
      'employee.contract_template.update',
      templateId,
      expectedVersion,
      template,
    ]),
    mutate: (tx) async {
      await _requireSensitiveRead(tx, company);
      final ciphertext = await cipher.encrypt(
        template,
        company: company,
        employee: _cipherSubject,
      );
      final rows = await tx.execute(
        Sql.named('''
          UPDATE hr.employee_contract_template
          SET payload_ciphertext=@payload,version=version+1,
            updated_by=CAST(@actor AS uuid),updated_at=now()
          WHERE company_id=CAST(@company AS uuid)
            AND id=CAST(@template AS uuid) AND version=@version
            AND archived_at IS NULL
          RETURNING version
        '''),
        parameters: {
          'company': company,
          'template': templateId,
          'version': expectedVersion,
          'actor': actor,
          'payload': ciphertext,
        },
      );
      if (rows.isEmpty) throw const OperationConflict();
      final version = rows.single[0] as int;
      await _audit(
        tx,
        actor: actor,
        company: company,
        action: 'employee.contract_template_updated',
        template: templateId,
        version: version,
      );
      return {'id': templateId, 'version': version};
    },
  );

  Future<Map<String, dynamic>> archive({
    required String actor,
    required String company,
    required String templateId,
    required String operation,
    required int expectedVersion,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    canonicalInput: jsonEncode([
      'employee.contract_template.archive',
      templateId,
      expectedVersion,
    ]),
    mutate: (tx) async {
      await _requireSensitiveRead(tx, company);
      final rows = await tx.execute(
        Sql.named('''
          UPDATE hr.employee_contract_template
          SET archived_at=now(),version=version+1,
            updated_by=CAST(@actor AS uuid),updated_at=now()
          WHERE company_id=CAST(@company AS uuid)
            AND id=CAST(@template AS uuid) AND version=@version
            AND archived_at IS NULL
          RETURNING version
        '''),
        parameters: {
          'company': company,
          'template': templateId,
          'version': expectedVersion,
          'actor': actor,
        },
      );
      if (rows.isEmpty) throw const OperationConflict();
      final version = rows.single[0] as int;
      await _audit(
        tx,
        actor: actor,
        company: company,
        action: 'employee.contract_template_archived',
        template: templateId,
        version: version,
      );
      return {'id': templateId, 'version': version, 'archived': true};
    },
  );

  Future<void> _requireSensitiveRead(Session tx, String company) async {
    final permission = await tx.execute(
      Sql.named(
        "SELECT hr.can_access(CAST(@company AS uuid),'employee.read_sensitive')",
      ),
      parameters: {'company': company},
    );
    if (permission.single[0] != true) throw const OperationDenied();
  }

  Future<void> _audit(
    Session tx, {
    required String actor,
    required String company,
    required String action,
    required String template,
    required int version,
  }) async {
    await tx.execute(
      Sql.named('''
        INSERT INTO hr.audit_event(company_id,user_id,action,details)
        VALUES(CAST(@company AS uuid),CAST(@actor AS uuid),@action,
          CAST(@details AS jsonb))
      '''),
      parameters: {
        'company': company,
        'actor': actor,
        'action': action,
        'details': jsonEncode({
          'template_id': template,
          'version': version,
          'changed_fields': ['template'],
        }),
      },
    );
  }

  Future<void> _actor(Session tx, String actor) async {
    await tx.execute(
      Sql.named("SELECT set_config('hr.actor_id',@actor,true)"),
      parameters: {'actor': actor},
    );
  }
}
