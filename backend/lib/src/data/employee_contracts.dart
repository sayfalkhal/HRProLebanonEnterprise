import 'dart:convert';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import '../security/field_cipher.dart';
import '../security/passwords.dart';

final class EmployeeContracts {
  EmployeeContracts(this.pool, this.cipher)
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
    final permitted = await tx.execute(
      Sql.named(
        "SELECT hr.employee_has_access(CAST(@company AS uuid),CAST(@employee AS uuid),'employee.read_sensitive')",
      ),
      parameters: {'company': company, 'employee': employee},
    );
    if (permitted.single[0] != true) throw const OperationDenied();
    final rows = await tx.execute(
      Sql.named('''
        SELECT c.id::text,c.contract_type,c.starts_on::text,c.ends_on::text,
          c.probation_ends_on::text,c.status,c.version,c.created_at::text,
          c.renewal_of::text,c.payload_ciphertext,
          CASE
            WHEN c.status='signed' AND approval.id IS NULL THEN 'grandfathered'
            WHEN c.status='signed' AND approval.event_type='approved'
              AND approval.contract_version=c.version-1 THEN 'approved'
            WHEN approval.contract_version IS DISTINCT FROM c.version THEN 'draft'
            WHEN approval.event_type='submitted' THEN 'pending'
            WHEN approval.event_type='approved' THEN 'approved'
            WHEN approval.event_type='rejected' THEN 'rejected'
            ELSE 'draft'
          END AS approval_status,
          (hr.employee_has_access(CAST(@company AS uuid),CAST(@employee AS uuid),'employee.contract.approve')
            AND c.created_by IS DISTINCT FROM hr.actor_id()
            AND approval.event_type='submitted'
            AND approval.actor_id IS DISTINCT FROM hr.actor_id()
            AND approval.contract_version=c.version) AS can_approve
        FROM hr.employee_contract c
        LEFT JOIN LATERAL (
          SELECT id,event_type,actor_id,contract_version
          FROM hr.employee_contract_approval_event e
          WHERE e.company_id=c.company_id AND e.employee_id=c.employee_id
            AND e.contract_id=c.id
          ORDER BY e.id DESC LIMIT 1
        ) approval ON TRUE
        WHERE c.company_id=CAST(@company AS uuid) AND c.employee_id=CAST(@employee AS uuid)
        ORDER BY c.starts_on DESC,c.created_at DESC LIMIT 100
      '''),
      parameters: {'company': company, 'employee': employee},
    );
    final attachmentRows = await tx.execute(
      Sql.named('''
        SELECT id::text,contract_id::text,contract_version,version,
          created_at::text,payload_ciphertext
        FROM hr.employee_document
        WHERE company_id=CAST(@company AS uuid)
          AND employee_id=CAST(@employee AS uuid)
          AND contract_id IS NOT NULL AND archived_at IS NULL
        ORDER BY created_at DESC LIMIT 500
      '''),
      parameters: {'company': company, 'employee': employee},
    );
    final attachmentsByContract = <String, List<Map<String, dynamic>>>{};
    for (final attachment in attachmentRows) {
      final metadata = await cipher.decrypt(
        attachment[5] as List<int>,
        company: company,
        employee: employee,
      );
      final contractId = attachment[1] as String;
      (attachmentsByContract[contractId] ??= []).add({
        'id': attachment[0],
        'contract_version': attachment[2],
        'version': attachment[3],
        'created_at': attachment[4],
        'file_name': metadata['file_name'],
        'content_type': metadata['content_type'],
        'file_size': metadata['file_size'],
      });
    }
    final result = <Map<String, dynamic>>[];
    for (final row in rows) {
      result.add({
        'id': row[0],
        'contract_type': row[1],
        'starts_on': row[2],
        'ends_on': row[3],
        'probation_ends_on': row[4],
        'status': row[5],
        'version': row[6],
        'created_at': row[7],
        'renewal_of': row[8],
        'approval_status': row[10],
        'can_approve': row[11] == true,
        'signed_documents': attachmentsByContract[row[0] as String] ?? const [],
        'details': await cipher.decrypt(
          row[9] as List<int>,
          company: company,
          employee: employee,
        ),
      });
    }
    return result;
  });

  Future<List<Map<String, dynamic>>> revisions({
    required String actor,
    required String company,
    required String employee,
    required String contract,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    final permitted = await tx.execute(
      Sql.named(
        "SELECT hr.employee_has_access(CAST(@company AS uuid),CAST(@employee AS uuid),'employee.read_sensitive')",
      ),
      parameters: {'company': company, 'employee': employee},
    );
    if (permitted.single[0] != true) throw const OperationDenied();
    final rows = await tx.execute(
      Sql.named('''
        SELECT revision_no,revision_type,effective_on::text,contract_version,
          created_by::text,recorded_at::text,payload_ciphertext,summary_ciphertext
        FROM hr.employee_contract_revision
        WHERE company_id=CAST(@company AS uuid) AND employee_id=CAST(@employee AS uuid)
          AND contract_id=CAST(@contract AS uuid)
        ORDER BY revision_no DESC
      '''),
      parameters: {
        'company': company,
        'employee': employee,
        'contract': contract,
      },
    );
    final result = <Map<String, dynamic>>[];
    for (final row in rows) {
      final summaryCiphertext = row[7] as List<int>?;
      final summary = summaryCiphertext == null
          ? null
          : (await cipher.decrypt(
              summaryCiphertext,
              company: company,
              employee: employee,
            ))['summary'];
      result.add({
        'revision_no': row[0],
        'revision_type': row[1],
        'effective_on': row[2],
        'contract_version': row[3],
        'created_by': row[4],
        'recorded_at': row[5],
        'summary': summary,
        'details': await cipher.decrypt(
          row[6] as List<int>,
          company: company,
          employee: employee,
        ),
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
    required String contractType,
    required String startsOn,
    required String? endsOn,
    required String? probationEndsOn,
    required Map<String, dynamic> details,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    scopeEmployee: employee,
    scopePermissions: ['employee.manage', 'employee.read_sensitive'],
    canonicalInput: jsonEncode([
      'employee.contract.create',
      employee,
      employeeVersion,
      contractType,
      startsOn,
      endsOn,
      probationEndsOn,
      cipher.fingerprint(jsonEncode(details)),
    ]),
    mutate: (tx) async {
      final privateAccess = await tx.execute(
        Sql.named(
          "SELECT hr.employee_has_access(CAST(@company AS uuid),CAST(@employee AS uuid),'employee.read_sensitive')",
        ),
        parameters: {'company': company, 'employee': employee},
      );
      if (privateAccess.single[0] != true) throw const OperationDenied();
      final employeeRows = await tx.execute(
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
      if (employeeRows.isEmpty) throw const OperationConflict();

      final id = _uuidV4();
      final encrypted = await cipher.encrypt(
        details,
        company: company,
        employee: employee,
      );
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.employee_contract(id,company_id,employee_id,contract_type,
            starts_on,ends_on,probation_ends_on,status,payload_ciphertext,created_by)
          VALUES(CAST(@id AS uuid),CAST(@company AS uuid),CAST(@employee AS uuid),
            @type,CAST(@starts AS date),CAST(@ends AS date),CAST(@probation AS date),
            @status,@payload,CAST(@actor AS uuid))
        '''),
        parameters: {
          'id': id,
          'company': company,
          'employee': employee,
          'type': contractType,
          'starts': startsOn,
          'ends': endsOn,
          'probation': probationEndsOn,
          'status': 'draft',
          'payload': encrypted,
          'actor': actor,
        },
      );
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.employee_contract_revision(company_id,employee_id,contract_id,
            revision_no,revision_type,effective_on,payload_ciphertext,contract_version,created_by)
          VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),CAST(@contract AS uuid),
            1,'original',CAST(@effective AS date),@payload,1,CAST(@actor AS uuid))
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'contract': id,
          'effective': startsOn,
          'payload': encrypted,
          'actor': actor,
        },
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
            'contract_added',@version,ARRAY['contract'])
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'actor': actor,
          'version': version,
        },
      );
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.employee_contract_history(company_id,employee_id,contract_id,user_id,
            previous_status,new_status,version)
          VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),CAST(@contract AS uuid),
            CAST(@actor AS uuid),NULL,@status,1)
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'contract': id,
          'actor': actor,
          'status': 'draft',
        },
      );
      final submitForApproval =
          details['submit_for_approval'] == true || details['signed'] == true;
      if (submitForApproval) {
        await tx.execute(
          Sql.named('''
            INSERT INTO hr.employee_contract_approval_event(
              company_id,employee_id,contract_id,actor_id,event_type,contract_version)
            VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),CAST(@contract AS uuid),
              CAST(@actor AS uuid),'submitted',1)
          '''),
          parameters: {
            'company': company,
            'employee': employee,
            'contract': id,
            'actor': actor,
          },
        );
      }
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.audit_event(company_id,user_id,action,resource_id,details)
          VALUES(CAST(@company AS uuid),CAST(@actor AS uuid),'employee.contract_added',
            CAST(@employee AS uuid),CAST(@details AS jsonb))
        '''),
        parameters: {
          'company': company,
          'actor': actor,
          'employee': employee,
          'details': jsonEncode({
            'changed_fields': ['contract'],
          }),
        },
      );
      return {
        'id': id,
        'contract_type': contractType,
        'starts_on': startsOn,
        'ends_on': endsOn,
        'probation_ends_on': probationEndsOn,
        'status': 'draft',
        'approval_status': submitForApproval ? 'pending' : 'draft',
        'version': 1,
        'employee_version': version,
        'details': details,
      };
    },
  );

  Future<Map<String, dynamic>> renew({
    required String actor,
    required String company,
    required String employee,
    required String sourceContract,
    required String operation,
    required int sourceVersion,
    required int employeeVersion,
    required String startsOn,
    required String endsOn,
    required String? probationEndsOn,
    required Map<String, dynamic> details,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    scopeEmployee: employee,
    scopePermissions: ['employee.manage', 'employee.read_sensitive'],
    canonicalInput: jsonEncode([
      'employee.contract.renew',
      employee,
      sourceContract,
      sourceVersion,
      employeeVersion,
      startsOn,
      endsOn,
      probationEndsOn,
      cipher.fingerprint(jsonEncode(details)),
    ]),
    mutate: (tx) async {
      final privateAccess = await tx.execute(
        Sql.named(
          "SELECT hr.employee_has_access(CAST(@company AS uuid),CAST(@employee AS uuid),'employee.read_sensitive')",
        ),
        parameters: {'company': company, 'employee': employee},
      );
      if (privateAccess.single[0] != true) throw const OperationDenied();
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
      final previousContracts = await tx.execute(
        Sql.named('''
          SELECT status,ends_on::text FROM hr.employee_contract
          WHERE company_id=CAST(@company AS uuid) AND employee_id=CAST(@employee AS uuid)
            AND id=CAST(@contract AS uuid) AND version=@version FOR UPDATE
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'contract': sourceContract,
          'version': sourceVersion,
        },
      );
      if (previousContracts.isEmpty ||
          previousContracts.single[0] != 'signed' ||
          previousContracts.single[1] == null) {
        throw const OperationConflict();
      }
      final priorEnd = DateTime.parse(previousContracts.single[1] as String);
      if (!DateTime.parse(startsOn).isAfter(priorEnd)) {
        throw const FormatException(
          'A renewal must begin after its source contract ends',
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
          INSERT INTO hr.employee_contract(id,company_id,employee_id,contract_type,
            starts_on,ends_on,probation_ends_on,status,payload_ciphertext,created_by,renewal_of)
          VALUES(CAST(@id AS uuid),CAST(@company AS uuid),CAST(@employee AS uuid),
            'fixed_term',CAST(@starts AS date),CAST(@ends AS date),CAST(@probation AS date),
            'draft',@payload,CAST(@actor AS uuid),CAST(@source AS uuid))
        '''),
        parameters: {
          'id': id,
          'company': company,
          'employee': employee,
          'starts': startsOn,
          'ends': endsOn,
          'probation': probationEndsOn,
          'payload': encrypted,
          'actor': actor,
          'source': sourceContract,
        },
      );
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.employee_contract_revision(company_id,employee_id,contract_id,
            revision_no,revision_type,effective_on,payload_ciphertext,contract_version,created_by)
          VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),CAST(@contract AS uuid),
            1,'original',CAST(@effective AS date),@payload,1,CAST(@actor AS uuid))
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'contract': id,
          'effective': startsOn,
          'payload': encrypted,
          'actor': actor,
        },
      );
      final updated = await tx.execute(
        Sql.named('''
          UPDATE hr.employee SET version=version+1,updated_at=now()
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@employee AS uuid)
          RETURNING version
        '''),
        parameters: {'company': company, 'employee': employee},
      );
      final nextEmployeeVersion = updated.single[0] as int;
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.employee_history(company_id,employee_id,user_id,action,version,changed_fields)
          VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),CAST(@actor AS uuid),
            'contract_renewed',@version,ARRAY['contract.renewal'])
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'actor': actor,
          'version': nextEmployeeVersion,
        },
      );
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.employee_contract_history(company_id,employee_id,contract_id,user_id,
            previous_status,new_status,version)
          VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),CAST(@contract AS uuid),
            CAST(@actor AS uuid),NULL,'draft',1)
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'contract': id,
          'actor': actor,
        },
      );
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.audit_event(company_id,user_id,action,resource_id,details)
          VALUES(CAST(@company AS uuid),CAST(@actor AS uuid),'employee.contract_renewed',
            CAST(@employee AS uuid),CAST(@details AS jsonb))
        '''),
        parameters: {
          'company': company,
          'actor': actor,
          'employee': employee,
          'details': jsonEncode({
            'changed_fields': ['contract.renewal'],
            'source_contract_id': sourceContract,
            'renewed_contract_id': id,
          }),
        },
      );
      return {
        'id': id,
        'contract_type': 'fixed_term',
        'starts_on': startsOn,
        'ends_on': endsOn,
        'probation_ends_on': probationEndsOn,
        'status': 'draft',
        'version': 1,
        'renewal_of': sourceContract,
        'employee_version': nextEmployeeVersion,
        'details': details,
      };
    },
  );

  Future<Map<String, dynamic>> addRevision({
    required String actor,
    required String company,
    required String employee,
    required String contract,
    required String operation,
    required int version,
    required String revisionType,
    required String effectiveOn,
    required String summary,
    required Map<String, dynamic> details,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    scopeEmployee: employee,
    scopePermissions: ['employee.manage', 'employee.read_sensitive'],
    canonicalInput: jsonEncode([
      'employee.contract.revision',
      employee,
      contract,
      version,
      revisionType,
      effectiveOn,
      cipher.fingerprint(jsonEncode(summary)),
      cipher.fingerprint(jsonEncode(details)),
    ]),
    mutate: (tx) async {
      final permitted = await tx.execute(
        Sql.named(
          "SELECT hr.employee_has_access(CAST(@company AS uuid),CAST(@employee AS uuid),'employee.read_sensitive')",
        ),
        parameters: {'company': company, 'employee': employee},
      );
      if (permitted.single[0] != true) throw const OperationDenied();
      final contracts = await tx.execute(
        Sql.named('''
          SELECT status,starts_on::text,version FROM hr.employee_contract
          WHERE company_id=CAST(@company AS uuid) AND employee_id=CAST(@employee AS uuid)
            AND id=CAST(@contract AS uuid) AND version=@version FOR UPDATE
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'contract': contract,
          'version': version,
        },
      );
      if (contracts.isEmpty) throw const OperationConflict();
      final previousStatus = contracts.single[0] as String;
      final startsOn = contracts.single[1] as String;
      if (previousStatus == 'terminated' ||
          DateTime.parse(effectiveOn).isBefore(DateTime.parse(startsOn))) {
        throw const OperationConflict();
      }
      final latest = await tx.execute(
        Sql.named('''
          SELECT COALESCE(MAX(revision_no),0)+1 FROM hr.employee_contract_revision
          WHERE company_id=CAST(@company AS uuid) AND employee_id=CAST(@employee AS uuid)
            AND contract_id=CAST(@contract AS uuid)
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'contract': contract,
        },
      );
      final revisionNo = latest.single[0] as int;
      final payload = await cipher.encrypt(
        details,
        company: company,
        employee: employee,
      );
      final summaryPayload = await cipher.encrypt(
        {'summary': summary},
        company: company,
        employee: employee,
      );
      final nextStatus = previousStatus == 'signed' ? 'draft' : previousStatus;
      final changed = await tx.execute(
        Sql.named('''
          UPDATE hr.employee_contract SET payload_ciphertext=@payload,status=@status,
            version=version+1
          WHERE company_id=CAST(@company AS uuid) AND employee_id=CAST(@employee AS uuid)
            AND id=CAST(@contract AS uuid) AND version=@version RETURNING version
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'contract': contract,
          'payload': payload,
          'status': nextStatus,
          'version': version,
        },
      );
      if (changed.isEmpty) throw const OperationConflict();
      final nextVersion = changed.single[0] as int;
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.employee_contract_revision(company_id,employee_id,contract_id,
            revision_no,revision_type,effective_on,payload_ciphertext,summary_ciphertext,
            contract_version,created_by)
          VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),CAST(@contract AS uuid),
            @revision,@type,CAST(@effective AS date),@payload,@summary,@version,CAST(@actor AS uuid))
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'contract': contract,
          'revision': revisionNo,
          'type': revisionType,
          'effective': effectiveOn,
          'payload': payload,
          'summary': summaryPayload,
          'version': nextVersion,
          'actor': actor,
        },
      );
      final eventType = revisionType == 'appendix'
          ? 'appendix_added'
          : 'amended';
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.employee_contract_history(company_id,employee_id,contract_id,user_id,
            previous_status,new_status,version,event_type)
          VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),CAST(@contract AS uuid),
            CAST(@actor AS uuid),@previous,@status,@version,@event)
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'contract': contract,
          'actor': actor,
          'previous': previousStatus,
          'status': nextStatus,
          'version': nextVersion,
          'event': eventType,
        },
      );
      final employeeRows = await tx.execute(
        Sql.named('''
          UPDATE hr.employee SET version=version+1,updated_at=now()
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@employee AS uuid)
          RETURNING version
        '''),
        parameters: {'company': company, 'employee': employee},
      );
      final employeeVersion = employeeRows.single[0] as int;
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.employee_history(company_id,employee_id,user_id,action,version,changed_fields)
          VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),CAST(@actor AS uuid),
            @action,@version,ARRAY['contract.details'])
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'actor': actor,
          'action': revisionType == 'appendix'
              ? 'contract_appendix_added'
              : 'contract_amended',
          'version': employeeVersion,
        },
      );
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.audit_event(company_id,user_id,action,resource_id,details)
          VALUES(CAST(@company AS uuid),CAST(@actor AS uuid),@action,
            CAST(@employee AS uuid),CAST(@details AS jsonb))
        '''),
        parameters: {
          'company': company,
          'actor': actor,
          'action': revisionType == 'appendix'
              ? 'employee.contract_appendix_added'
              : 'employee.contract_amended',
          'employee': employee,
          'details': jsonEncode({
            'changed_fields': ['contract.details'],
            'contract_id': contract,
            'revision': revisionNo,
            'revision_type': revisionType,
          }),
        },
      );
      return {
        'contract_id': contract,
        'revision_no': revisionNo,
        'revision_type': revisionType,
        'effective_on': effectiveOn,
        'status': nextStatus,
        'version': nextVersion,
        'employee_version': employeeVersion,
        'summary': summary,
        'details': details,
      };
    },
  );

  Future<Map<String, dynamic>> setStatus({
    required String actor,
    required String company,
    required String employee,
    required String contract,
    required String operation,
    required int version,
    required String status,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    scopeEmployee: employee,
    scopePermissions: ['employee.manage', 'employee.read_sensitive'],
    canonicalInput: jsonEncode([
      'employee.contract.status',
      employee,
      contract,
      version,
      status,
    ]),
    mutate: (tx) async {
      final permitted = await tx.execute(
        Sql.named(
          "SELECT hr.employee_has_access(CAST(@company AS uuid),CAST(@employee AS uuid),'employee.read_sensitive')",
        ),
        parameters: {'company': company, 'employee': employee},
      );
      if (permitted.single[0] != true) throw const OperationDenied();
      final rows = await tx.execute(
        Sql.named('''
          SELECT status FROM hr.employee_contract
          WHERE company_id=CAST(@company AS uuid) AND employee_id=CAST(@employee AS uuid)
            AND id=CAST(@contract AS uuid) AND version=@version FOR UPDATE
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'contract': contract,
          'version': version,
        },
      );
      if (rows.isEmpty) throw const OperationConflict();
      final previous = rows.single[0] as String;
      if (status == 'signed') {
        final approval = await tx.execute(
          Sql.named('''
            SELECT event_type,contract_version
            FROM hr.employee_contract_approval_event
            WHERE company_id=CAST(@company AS uuid) AND employee_id=CAST(@employee AS uuid)
              AND contract_id=CAST(@contract AS uuid)
            ORDER BY id DESC LIMIT 1
          '''),
          parameters: {
            'company': company,
            'employee': employee,
            'contract': contract,
          },
        );
        if (approval.isEmpty ||
            approval.single[0] != 'approved' ||
            approval.single[1] != version) {
          throw const OperationConflict();
        }
      }
      final allowed =
          (previous == 'draft' && status == 'signed') ||
          (previous == 'signed' && status == 'terminated');
      if (!allowed) throw const OperationConflict();
      final changed = await tx.execute(
        Sql.named('''
          UPDATE hr.employee_contract SET status=@status,version=version+1
          WHERE company_id=CAST(@company AS uuid) AND employee_id=CAST(@employee AS uuid)
            AND id=CAST(@contract AS uuid) RETURNING version
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'contract': contract,
          'status': status,
        },
      );
      final nextVersion = changed.single[0] as int;
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.employee_contract_history(company_id,employee_id,contract_id,user_id,
            previous_status,new_status,version)
          VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),CAST(@contract AS uuid),
            CAST(@actor AS uuid),@previous,@status,@version)
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'contract': contract,
          'actor': actor,
          'previous': previous,
          'status': status,
          'version': nextVersion,
        },
      );
      final employeeRows = await tx.execute(
        Sql.named('''
          UPDATE hr.employee SET version=version+1,updated_at=now()
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@employee AS uuid)
          RETURNING version
        '''),
        parameters: {'company': company, 'employee': employee},
      );
      final employeeVersion = employeeRows.single[0] as int;
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.employee_history(company_id,employee_id,user_id,action,version,changed_fields)
          VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),CAST(@actor AS uuid),
            'contract_status_changed',@version,ARRAY['contract.status'])
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'actor': actor,
          'version': employeeVersion,
        },
      );
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.audit_event(company_id,user_id,action,resource_id,details)
          VALUES(CAST(@company AS uuid),CAST(@actor AS uuid),'employee.contract_status_changed',
            CAST(@employee AS uuid),CAST(@details AS jsonb))
        '''),
        parameters: {
          'company': company,
          'actor': actor,
          'employee': employee,
          'details': jsonEncode({
            'changed_fields': ['contract.status'],
          }),
        },
      );
      return {
        'contract_id': contract,
        'previous_status': previous,
        'status': status,
        'version': nextVersion,
        'employee_version': employeeVersion,
      };
    },
  );

  Future<Map<String, dynamic>> submitForApproval({
    required String actor,
    required String company,
    required String employee,
    required String contract,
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
      'employee.contract.approval.submit',
      employee,
      contract,
      version,
    ]),
    mutate: (tx) async {
      final privateAccess = await tx.execute(
        Sql.named(
          "SELECT hr.employee_has_access(CAST(@company AS uuid),CAST(@employee AS uuid),'employee.read_sensitive')",
        ),
        parameters: {'company': company, 'employee': employee},
      );
      if (privateAccess.single[0] != true) throw const OperationDenied();
      await tx.execute(
        Sql.named('''
          SELECT pg_advisory_xact_lock(hashtextextended(@company || ':' || @contract,0))
        '''),
        parameters: {'company': company, 'contract': contract},
      );
      final rows = await tx.execute(
        Sql.named('''
          SELECT c.status,c.version,approval.event_type,approval.contract_version
          FROM hr.employee_contract c
          LEFT JOIN LATERAL (
            SELECT event_type,contract_version FROM hr.employee_contract_approval_event e
            WHERE e.company_id=c.company_id AND e.employee_id=c.employee_id
              AND e.contract_id=c.id ORDER BY e.id DESC LIMIT 1
          ) approval ON TRUE
          WHERE c.company_id=CAST(@company AS uuid) AND c.employee_id=CAST(@employee AS uuid)
            AND c.id=CAST(@contract AS uuid) AND c.version=@version
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'contract': contract,
          'version': version,
        },
      );
      if (rows.isEmpty || rows.single[0] != 'draft') {
        throw const OperationConflict();
      }
      final latestEvent = rows.single[2] as String?;
      final latestVersion = rows.single[3] as int?;
      if ((latestEvent == 'submitted' || latestEvent == 'approved') &&
          latestVersion == version) {
        throw const OperationConflict();
      }
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.employee_contract_approval_event(
            company_id,employee_id,contract_id,actor_id,event_type,contract_version)
          VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),CAST(@contract AS uuid),
            CAST(@actor AS uuid),'submitted',@version)
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'contract': contract,
          'actor': actor,
          'version': version,
        },
      );
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.audit_event(company_id,user_id,action,resource_id,details)
          VALUES(CAST(@company AS uuid),CAST(@actor AS uuid),'employee.contract_submitted',
            CAST(@employee AS uuid),CAST(@details AS jsonb))
        '''),
        parameters: {
          'company': company,
          'actor': actor,
          'employee': employee,
          'details': jsonEncode({
            'contract_id': contract,
            'contract_version': version,
          }),
        },
      );
      return {
        'contract_id': contract,
        'approval_status': 'pending',
        'contract_version': version,
      };
    },
  );

  Future<Map<String, dynamic>> decideApproval({
    required String actor,
    required String company,
    required String employee,
    required String contract,
    required String operation,
    required int version,
    required String decision,
    String? note,
  }) {
    final cleanNote = note?.trim() ?? '';
    return operations.apply(
      actor: actor,
      company: company,
      operation: operation,
      permission: 'employee.contract.approve',
      scopeEmployee: employee,
      scopePermissions: ['employee.contract.approve', 'employee.read_sensitive'],
      canonicalInput: jsonEncode([
        'employee.contract.approval.decision',
        employee,
        contract,
        version,
        decision,
        cleanNote.isEmpty ? null : cipher.fingerprint(cleanNote),
      ]),
      mutate: (tx) async {
        final privateAccess = await tx.execute(
          Sql.named(
            "SELECT hr.employee_has_access(CAST(@company AS uuid),CAST(@employee AS uuid),'employee.read_sensitive')",
          ),
          parameters: {'company': company, 'employee': employee},
        );
        if (privateAccess.single[0] != true) throw const OperationDenied();
        await tx.execute(
          Sql.named('''
            SELECT pg_advisory_xact_lock(hashtextextended(@company || ':' || @contract,0))
          '''),
          parameters: {'company': company, 'contract': contract},
        );
        final rows = await tx.execute(
          Sql.named('''
            SELECT c.status,c.created_by::text,approval.event_type,
              approval.actor_id::text,approval.contract_version
            FROM hr.employee_contract c
            LEFT JOIN LATERAL (
              SELECT event_type,actor_id,contract_version
              FROM hr.employee_contract_approval_event e
              WHERE e.company_id=c.company_id AND e.employee_id=c.employee_id
                AND e.contract_id=c.id ORDER BY e.id DESC LIMIT 1
            ) approval ON TRUE
            WHERE c.company_id=CAST(@company AS uuid) AND c.employee_id=CAST(@employee AS uuid)
              AND c.id=CAST(@contract AS uuid) AND c.version=@version
          '''),
          parameters: {
            'company': company,
            'employee': employee,
            'contract': contract,
            'version': version,
          },
        );
        if (rows.isEmpty || rows.single[0] != 'draft') {
          throw const OperationConflict();
        }
        if (rows.single[2] != 'submitted' || rows.single[4] != version) {
          throw const OperationConflict();
        }
        if (rows.single[1] == actor || rows.single[3] == actor) {
          throw const OperationConflict();
        }
        final encryptedNote = cleanNote.isEmpty
            ? null
            : await cipher.encrypt(
                {'note': cleanNote},
                company: company,
                employee: employee,
              );
        await tx.execute(
          Sql.named('''
            INSERT INTO hr.employee_contract_approval_event(
              company_id,employee_id,contract_id,actor_id,event_type,contract_version,note_ciphertext)
            VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),CAST(@contract AS uuid),
              CAST(@actor AS uuid),@decision,@version,@note)
          '''),
          parameters: {
            'company': company,
            'employee': employee,
            'contract': contract,
            'actor': actor,
            'decision': decision,
            'version': version,
            'note': encryptedNote,
          },
        );
        await tx.execute(
          Sql.named('''
            INSERT INTO hr.audit_event(company_id,user_id,action,resource_id,details)
            VALUES(CAST(@company AS uuid),CAST(@actor AS uuid),@action,
              CAST(@employee AS uuid),CAST(@details AS jsonb))
          '''),
          parameters: {
            'company': company,
            'actor': actor,
            'action': 'employee.contract_$decision',
            'employee': employee,
            'details': jsonEncode({
              'contract_id': contract,
              'contract_version': version,
              'note_recorded': cleanNote.isNotEmpty,
            }),
          },
        );
        return {
          'contract_id': contract,
          'approval_status': decision,
          'contract_version': version,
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

  String _uuidV4() {
    final bytes = randomBytes(16);
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }
}
