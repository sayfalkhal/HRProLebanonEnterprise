import 'dart:convert';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import '../security/field_cipher.dart';
import '../security/passwords.dart';

final class EmployeeDocuments {
  EmployeeDocuments(this.pool, this.cipher)
    : operations = IdempotentOperations(pool);

  final Pool<void> pool;
  final FieldCipher cipher;
  final IdempotentOperations operations;

  Future<List<Map<String, dynamic>>> list({
    required String actor,
    required String company,
    required String employee,
    String? leaveId,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    await _requireSensitive(tx, company, employee);
    final parameters = <String, Object?>{
      'company': company,
      'employee': employee,
    };
    if (leaveId != null) parameters['leave'] = leaveId;
    final rows = await tx.execute(
      Sql.named('''
        SELECT id::text,expires_on::text,version,created_at::text,payload_ciphertext,
          contract_id::text,contract_version,leave_id::text
        FROM hr.employee_document
        WHERE company_id=CAST(@company AS uuid) AND employee_id=CAST(@employee AS uuid)
          AND archived_at IS NULL
          ${leaveId == null ? '' : 'AND leave_id=CAST(@leave AS uuid)'}
        ORDER BY created_at DESC LIMIT 200
      '''),
      parameters: parameters,
    );
    final result = <Map<String, dynamic>>[];
    for (final row in rows) {
      final payload = await cipher.decrypt(
        row[4] as List<int>,
        company: company,
        employee: employee,
      );
      payload.remove('content_base64');
      result.add({
        'id': row[0],
        'expires_on': row[1],
        'version': row[2],
        'created_at': row[3],
        'contract_id': row[5],
        'contract_version': row[6],
        'leave_id': row[7],
        'metadata': payload,
      });
    }
    return result;
  });

  Future<Map<String, dynamic>> add({
    required String actor,
    required String company,
    required String employee,
    required String operation,
    required int employeeVersion,
    required String? expiresOn,
    required Map<String, dynamic> payload,
    String? signedContractId,
    int? signedContractVersion,
    String? leaveId,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    scopeEmployee: employee,
    scopePermissions: ['employee.manage', 'employee.read_sensitive'],
    canonicalInput: jsonEncode([
      leaveId == null
          ? 'employee.document.create'
          : 'employee.leave.medical_attachment.create',
      employee,
      employeeVersion,
      expiresOn,
      signedContractId,
      signedContractVersion,
      ?leaveId,
      cipher.fingerprint(jsonEncode(payload)),
    ]),
    mutate: (tx) async {
      await _requireSensitive(tx, company, employee);
      if ((signedContractId == null) != (signedContractVersion == null) ||
          signedContractVersion != null && signedContractVersion < 1 ||
          signedContractId != null && payload['document_type'] != 'contract' ||
          leaveId != null && payload['document_type'] != 'medical' ||
          signedContractId != null && leaveId != null) {
        throw const FormatException('Invalid linked employee document');
      }
      final employees = await tx.execute(
        Sql.named('''
          SELECT version FROM hr.employee WHERE company_id=CAST(@company AS uuid)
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

      if (leaveId != null) {
        final leave = await tx.execute(
          Sql.named('''
            SELECT id FROM hr.employee_leave
            WHERE company_id=CAST(@company AS uuid)
              AND employee_id=CAST(@employee AS uuid)
              AND id=CAST(@leave AS uuid)
            FOR UPDATE
          '''),
          parameters: {
            'company': company,
            'employee': employee,
            'leave': leaveId,
          },
        );
        if (leave.isEmpty) throw const OperationConflict();
      }

      if (signedContractId != null && signedContractVersion != null) {
        final contract = await tx.execute(
          Sql.named('''
            SELECT status,version FROM hr.employee_contract
            WHERE company_id=CAST(@company AS uuid)
              AND employee_id=CAST(@employee AS uuid)
              AND id=CAST(@contract AS uuid) FOR UPDATE
          '''),
          parameters: {
            'company': company,
            'employee': employee,
            'contract': signedContractId,
          },
        );
        if (contract.isEmpty ||
            contract.single[0] != 'signed' ||
            contract.single[1] != signedContractVersion) {
          throw const OperationConflict();
        }
      }

      final id = _uuidV4();
      final storedPayload = Map<String, dynamic>.from(payload);
      if (signedContractId != null && signedContractVersion != null) {
        storedPayload['contract_id'] = signedContractId;
        storedPayload['contract_version'] = signedContractVersion;
      }
      final encrypted = await cipher.encrypt(
        storedPayload,
        company: company,
        employee: employee,
      );
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.employee_document(id,company_id,employee_id,expires_on,
            payload_ciphertext,created_by,contract_id,contract_version,leave_id)
          VALUES(CAST(@id AS uuid),CAST(@company AS uuid),CAST(@employee AS uuid),
            CAST(@expires AS date),@payload,CAST(@actor AS uuid),
            CAST(@contract AS uuid),@contract_version,CAST(@leave AS uuid))
        '''),
        parameters: {
          'id': id,
          'company': company,
          'employee': employee,
          'expires': expiresOn,
          'payload': encrypted,
          'actor': actor,
          'contract': signedContractId,
          'contract_version': signedContractVersion,
          'leave': leaveId,
        },
      );
      await _history(
        tx,
        company: company,
        employee: employee,
        document: id,
        actor: actor,
        action: 'uploaded',
        version: 1,
      );
      final updated = await tx.execute(
        Sql.named('''
          UPDATE hr.employee SET version=version+1,updated_at=now()
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@employee AS uuid)
          RETURNING version
        '''),
        parameters: {'company': company, 'employee': employee},
      );
      final version = updated.single[0] as int;
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.employee_history(company_id,employee_id,user_id,action,version,changed_fields)
          VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),CAST(@actor AS uuid),
            'document_added',@version,ARRAY['document'])
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'actor': actor,
          'version': version,
        },
      );
      await _audit(
        tx,
        company: company,
        employee: employee,
        actor: actor,
        action: leaveId != null
            ? 'employee.leave_medical_attachment_uploaded'
            : signedContractId == null
            ? 'employee.document_uploaded'
            : 'employee.contract_signed_file_attached',
        fields: leaveId != null
            ? const ['leave.medical_attachment']
            : signedContractId == null
            ? const ['document']
            : const ['contract.signed_document'],
      );
      final metadata = Map<String, dynamic>.from(storedPayload)
        ..remove('content_base64');
      return {
        'id': id,
        'expires_on': expiresOn,
        'version': 1,
        'employee_version': version,
        'contract_id': signedContractId,
        'contract_version': signedContractVersion,
        'leave_id': leaveId,
        'metadata': metadata,
      };
    },
  );

  Future<Map<String, dynamic>> download({
    required String actor,
    required String company,
    required String employee,
    required String document,
    String? leaveId,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    await _requireSensitive(tx, company, employee);
    final parameters = <String, Object?>{
      'company': company,
      'employee': employee,
      'document': document,
    };
    if (leaveId != null) parameters['leave'] = leaveId;
    final rows = await tx.execute(
      Sql.named('''
        SELECT version,payload_ciphertext FROM hr.employee_document
        WHERE company_id=CAST(@company AS uuid) AND employee_id=CAST(@employee AS uuid)
          AND id=CAST(@document AS uuid) AND archived_at IS NULL
          ${leaveId == null ? '' : 'AND leave_id=CAST(@leave AS uuid)'}
      '''),
      parameters: parameters,
    );
    if (rows.isEmpty) throw const OperationConflict();
    final payload = await cipher.decrypt(
      rows.single[1] as List<int>,
      company: company,
      employee: employee,
    );
    await _history(
      tx,
      company: company,
      employee: employee,
      document: document,
      actor: actor,
      action: 'downloaded',
      version: rows.single[0] as int,
    );
    await _audit(
      tx,
      company: company,
      employee: employee,
      actor: actor,
      action: leaveId == null
          ? 'employee.document_downloaded'
          : 'employee.leave_medical_attachment_downloaded',
      fields: leaveId == null
          ? const ['document.content']
          : const ['leave.medical_attachment.content'],
    );
    return payload;
  });

  Future<Map<String, dynamic>> archive({
    required String actor,
    required String company,
    required String employee,
    required String document,
    required String operation,
    required int version,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    scopeEmployee: employee,
    scopePermissions: ['employee.manage', 'employee.read_sensitive'],
    canonicalInput: jsonEncode([
      'employee.document.archive',
      employee,
      document,
      version,
    ]),
    mutate: (tx) async {
      await _requireSensitive(tx, company, employee);
      final changed = await tx.execute(
        Sql.named('''
          UPDATE hr.employee_document SET archived_at=now(),version=version+1
          WHERE company_id=CAST(@company AS uuid) AND employee_id=CAST(@employee AS uuid)
            AND id=CAST(@document AS uuid) AND archived_at IS NULL AND version=@version
          RETURNING version
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'document': document,
          'version': version,
        },
      );
      if (changed.isEmpty) throw const OperationConflict();
      final nextVersion = changed.single[0] as int;
      await _history(
        tx,
        company: company,
        employee: employee,
        document: document,
        actor: actor,
        action: 'archived',
        version: nextVersion,
      );
      final updated = await tx.execute(
        Sql.named('''
          UPDATE hr.employee SET version=version+1,updated_at=now()
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@employee AS uuid)
          RETURNING version
        '''),
        parameters: {'company': company, 'employee': employee},
      );
      final employeeVersion = updated.single[0] as int;
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.employee_history(company_id,employee_id,user_id,action,version,changed_fields)
          VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),CAST(@actor AS uuid),
            'document_archived',@version,ARRAY['document'])
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'actor': actor,
          'version': employeeVersion,
        },
      );
      await _audit(
        tx,
        company: company,
        employee: employee,
        actor: actor,
        action: 'employee.document_archived',
        fields: const ['document'],
      );
      return {
        'document_id': document,
        'version': nextVersion,
        'employee_version': employeeVersion,
        'archived': true,
      };
    },
  );

  Future<void> _requireSensitive(
    Session tx,
    String company, [
    String? employee,
  ]) async {
    final allowed = await tx.execute(
      Sql.named(employee == null
          ? "SELECT hr.can_access(CAST(@company AS uuid),'employee.read_sensitive')"
          : "SELECT hr.employee_has_access(CAST(@company AS uuid),CAST(@employee AS uuid),'employee.read_sensitive')"),
      parameters: {'company': company, if (employee != null) 'employee': employee},
    );
    if (allowed.single[0] != true) throw const OperationDenied();
  }

  Future<void> _actor(Session tx, String actor) async {
    await tx.execute(
      Sql.named("SELECT set_config('hr.actor_id',@actor,true)"),
      parameters: {'actor': actor},
    );
  }

  Future<void> _history(
    Session tx, {
    required String company,
    required String employee,
    required String document,
    required String actor,
    required String action,
    required int version,
  }) async {
    await tx.execute(
      Sql.named('''
        INSERT INTO hr.employee_document_history(company_id,employee_id,document_id,
          user_id,action,version)
        VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),CAST(@document AS uuid),
          CAST(@actor AS uuid),@action,@version)
      '''),
      parameters: {
        'company': company,
        'employee': employee,
        'document': document,
        'actor': actor,
        'action': action,
        'version': version,
      },
    );
  }

  Future<void> _audit(
    Session tx, {
    required String company,
    required String employee,
    required String actor,
    required String action,
    required List<String> fields,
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
        'details': jsonEncode({'changed_fields': fields}),
      },
    );
  }

  String _uuidV4() {
    final bytes = randomBytes(16);
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes
        .map((value) => value.toRadixString(16).padLeft(2, '0'))
        .join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }
}
