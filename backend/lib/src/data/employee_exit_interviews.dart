import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import '../security/field_cipher.dart';

/// Confidential, versioned F19 records. Answer fields remain opaque here: the
/// approved company/branch confidentiality contract owns the actual form.
final class EmployeeExitInterviews {
  EmployeeExitInterviews(this.pool, this.cipher)
    : operations = IdempotentOperations(pool);

  final Pool<void> pool;
  final FieldCipher cipher;
  final IdempotentOperations operations;

  Future<Map<String, dynamic>> list({
    required String actor,
    required String company,
    required String employee,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    final branch = await _employeeBranch(
      tx,
      company: company,
      employee: employee,
      permission: 'employee.exit_interview.read',
    );
    await _requireContractAndPermission(
      tx,
      company: company,
      employee: employee,
      branch: branch,
      permission: 'employee.exit_interview.read',
    );
    final rows = await tx.execute(
      Sql.named('''
        SELECT DISTINCT ON (v.interview_id)
          v.interview_id::text,v.version,v.status,v.answers_ciphertext,
          v.created_at::text,v.created_by::text
        FROM hr.employee_exit_interview_version v
        WHERE v.company_id=CAST(@company AS uuid)
          AND v.employee_id=CAST(@employee AS uuid)
          AND v.branch_id IS NOT DISTINCT FROM CAST(@branch AS uuid)
        ORDER BY v.interview_id,v.version DESC
      '''),
      parameters: {'company': company, 'employee': employee, 'branch': branch},
    );
    final interviews = <Map<String, dynamic>>[];
    for (final row in rows) {
      final id = row[0] as String;
      final answers = await _decryptAnswers(
        row[3] as List<int>,
        company: company,
        interview: id,
      );
      interviews.add({
        'id': id,
        'version': row[1],
        'status': row[2],
        'answers': answers,
        'created_at': row[4],
        'created_by': row[5],
      });
    }
    return {'interviews': interviews};
  });

  Future<Map<String, dynamic>> create({
    required String actor,
    required String company,
    required String employee,
    required String operation,
    required int expectedEmployeeVersion,
    required Map<String, dynamic> answers,
  }) async {
    _validateAnswers(answers);
    if (expectedEmployeeVersion != 0) throw const OperationConflict();
    return pool.runTx((tx) async {
      await _actor(tx, actor);
      final branch = await _employeeBranch(
        tx,
        company: company,
        employee: employee,
        permission: 'employee.exit_interview.write',
      );
      await _requireContractAndPermission(
        tx,
        company: company,
        employee: employee,
        branch: branch,
        permission: 'employee.exit_interview.write',
      );

      final interview = _uuidV4();
      final encryptedAnswers = await _encryptAnswers(
        answers,
        company: company,
        interview: interview,
      );
      final receipt = await operations.apply(
        actor: actor,
        company: company,
        operation: operation,
        permission: 'employee.exit_interview.write',
        scopeEmployee: employee,
        scopePermissions: const [
          'employee.exit_interview.write',
          'employee.read_sensitive',
        ],
        withinTransaction: tx,
        canonicalInput: jsonEncode([
          'employee.exit_interview.create',
          employee,
          expectedEmployeeVersion,
          cipher.fingerprint(jsonEncode(answers)),
        ]),
        mutate: (mutationTx) async {
          await _assertEmployeeContract(
            mutationTx,
            company: company,
            employee: employee,
            branch: branch,
            permission: 'employee.exit_interview.write',
          );
          final inserted = await mutationTx.execute(
            Sql.named('''
              INSERT INTO hr.employee_exit_interview_version(
                company_id,interview_id,version,branch_id,employee_id,status,
                answers_ciphertext,operation_id,created_by)
              VALUES(CAST(@company AS uuid),CAST(@interview AS uuid),1,
                CAST(@branch AS uuid),CAST(@employee AS uuid),'draft',@answers,
                CAST(@operation AS uuid),CAST(@actor AS uuid))
              RETURNING created_at::text
            '''),
            parameters: {
              'company': company,
              'interview': interview,
              'branch': branch,
              'employee': employee,
              'answers': encryptedAnswers,
              'operation': operation,
              'actor': actor,
            },
          );
          await _audit(
            mutationTx,
            actor: actor,
            company: company,
            employee: employee,
            interview: interview,
            version: 1,
            action: 'created',
          );
          return {
            'interview': {
              'id': interview,
              'version': 1,
              'status': 'draft',
              'created_at': inserted.single[0],
              'created_by': actor,
            },
            'version': 1,
          };
        },
      );
      return _publicReceipt(receipt);
    });
  }

  Future<Map<String, dynamic>> revise({
    required String actor,
    required String company,
    required String employee,
    required String interview,
    required String operation,
    required int expectedVersion,
    required String action,
    Map<String, dynamic>? answers,
  }) async {
    const actions = {'save', 'submit', 'approve', 'reject'};
    if (!actions.contains(action)) throw const FormatException('Invalid action');
    final answerAction = action == 'save' || action == 'submit';
    if (answerAction && answers == null || !answerAction && answers != null) {
      throw const FormatException('Invalid exit interview payload');
    }
    if (answers != null) _validateAnswers(answers);
    if (expectedVersion < 1) throw const OperationConflict();
    final permission = action == 'approve' || action == 'reject'
        ? 'employee.exit_interview.approve'
        : 'employee.exit_interview.write';

    return pool.runTx((tx) async {
      await _actor(tx, actor);
      final branch = await _employeeBranch(
        tx,
        company: company,
        employee: employee,
        permission: permission,
      );
      await _requireContractAndPermission(
        tx,
        company: company,
        employee: employee,
        branch: branch,
        permission: permission,
      );
      final receipt = await operations.apply(
        actor: actor,
        company: company,
        operation: operation,
        permission: permission,
        scopeEmployee: employee,
        scopePermissions: [permission, 'employee.read_sensitive'],
        withinTransaction: tx,
        canonicalInput: jsonEncode([
          'employee.exit_interview.revise',
          employee,
          interview,
          expectedVersion,
          action,
          answers == null ? null : cipher.fingerprint(jsonEncode(answers)),
        ]),
        mutate: (mutationTx) async {
          await _assertEmployeeContract(
            mutationTx,
            company: company,
            employee: employee,
            branch: branch,
            permission: permission,
          );
          final currentRows = await mutationTx.execute(
            Sql.named('''
              SELECT version,status,created_by::text,answers_ciphertext,
                branch_id::text
              FROM hr.employee_exit_interview_version
              WHERE company_id=CAST(@company AS uuid)
                AND employee_id=CAST(@employee AS uuid)
                AND interview_id=CAST(@interview AS uuid)
                AND branch_id IS NOT DISTINCT FROM CAST(@branch AS uuid)
              ORDER BY version DESC LIMIT 1
              FOR UPDATE
            '''),
            parameters: {
              'company': company,
              'employee': employee,
              'interview': interview,
              'branch': branch,
            },
          );
          if (currentRows.isEmpty) throw const OperationDenied();
          final current = currentRows.single;
          final currentVersion = current[0] as int;
          final currentStatus = current[1] as String;
          final currentAuthor = current[2] as String;
          if (currentVersion != expectedVersion) {
            throw const OperationConflict();
          }
          final nextStatus = switch (action) {
            'save' when currentStatus == 'draft' && currentAuthor == actor => 'draft',
            'submit' when currentStatus == 'draft' && currentAuthor == actor => 'submitted',
            'approve' when currentStatus == 'submitted' && currentAuthor != actor => 'approved',
            'reject' when currentStatus == 'submitted' && currentAuthor != actor => 'rejected',
            _ => throw const OperationConflict(),
          };
          final encryptedAnswers = answers == null
              ? current[3] as List<int>
              : await _encryptAnswers(
                  answers,
                  company: company,
                  interview: interview,
                );
          final nextVersion = currentVersion + 1;
          final inserted = await mutationTx.execute(
            Sql.named('''
              INSERT INTO hr.employee_exit_interview_version(
                company_id,interview_id,version,branch_id,employee_id,status,
                answers_ciphertext,operation_id,created_by)
              VALUES(CAST(@company AS uuid),CAST(@interview AS uuid),@version,
                CAST(@branch AS uuid),CAST(@employee AS uuid),@status,@answers,
                CAST(@operation AS uuid),CAST(@actor AS uuid))
              RETURNING created_at::text
            '''),
            parameters: {
              'company': company,
              'interview': interview,
              'version': nextVersion,
              'branch': branch,
              'employee': employee,
              'status': nextStatus,
              'answers': encryptedAnswers,
              'operation': operation,
              'actor': actor,
            },
          );
          await _audit(
            mutationTx,
            actor: actor,
            company: company,
            employee: employee,
            interview: interview,
            version: nextVersion,
            action: action,
          );
          return {
            'interview': {
              'id': interview,
              'version': nextVersion,
              'status': nextStatus,
              'created_at': inserted.single[0],
              'created_by': actor,
            },
            'version': nextVersion,
          };
        },
      );
      return _publicReceipt(receipt);
    });
  }

  Future<void> _actor(Session tx, String actor) async {
    await tx.execute(
      Sql.named("SELECT set_config('hr.actor_id',@actor,true)"),
      parameters: {'actor': actor},
    );
    final rows = await tx.execute(
      Sql.named('''SELECT 1 FROM hr.app_user
        WHERE id=CAST(@actor AS uuid) AND disabled_at IS NULL'''),
      parameters: {'actor': actor},
    );
    if (rows.isEmpty) throw const OperationDenied();
  }

  Future<String?> _employeeBranch(
    Session tx, {
    required String company,
    required String employee,
    required String permission,
  }) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT branch_id::text FROM hr.lock_authorized_employee(
          CAST(@company AS uuid),CAST(@employee AS uuid),CAST(@permissions AS text[]))
      '''),
      parameters: {
        'company': company,
        'employee': employee,
        'permissions': [permission, 'employee.read_sensitive'],
      },
    );
    if (rows.isEmpty) throw const OperationDenied();
    return rows.single[0] as String?;
  }

  Future<void> _requireContractAndPermission(
    Session tx, {
    required String company,
    required String employee,
    required String? branch,
    required String permission,
  }) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT hr.employee_exit_interview_contract_is_approved(
            CAST(@company AS uuid),CAST(@branch AS uuid)),
          hr.employee_has_access(CAST(@company AS uuid),CAST(@employee AS uuid),@permission),
          hr.employee_has_access(CAST(@company AS uuid),CAST(@employee AS uuid),
            'employee.read_sensitive')
      '''),
      parameters: {
        'company': company,
        'employee': employee,
        'branch': branch,
        'permission': permission,
      },
    );
    if (rows.isEmpty || rows.single[0] != true ||
        rows.single[1] != true || rows.single[2] != true) {
      throw const OperationDenied();
    }
  }

  Future<void> _assertEmployeeContract(
    Session tx, {
    required String company,
    required String employee,
    required String? branch,
    required String permission,
  }) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT hr.employee_exit_interview_employee_branch_matches(
            CAST(@company AS uuid),CAST(@employee AS uuid),CAST(@branch AS uuid)),
          hr.employee_exit_interview_contract_is_approved(
            CAST(@company AS uuid),CAST(@branch AS uuid)),
          hr.employee_has_access(CAST(@company AS uuid),CAST(@employee AS uuid),@permission),
          hr.employee_has_access(CAST(@company AS uuid),CAST(@employee AS uuid),
            'employee.read_sensitive')
      '''),
      parameters: {
        'company': company,
        'employee': employee,
        'branch': branch,
        'permission': permission,
      },
    );
    if (rows.isEmpty || rows.single[0] != true ||
        rows.single[1] != true || rows.single[2] != true ||
        rows.single[3] != true) {
      throw const OperationDenied();
    }
  }

  Future<Uint8List> _encryptAnswers(
    Map<String, dynamic> answers, {
    required String company,
    required String interview,
  }) => cipher.encryptContext(
    {'answers': answers},
    company: company,
    context: 'employee_exit_interview:$interview',
  );

  Future<Map<String, dynamic>> _decryptAnswers(
    List<int> ciphertext, {
    required String company,
    required String interview,
  }) async {
    final clear = await cipher.decryptContext(
      ciphertext,
      company: company,
      context: 'employee_exit_interview:$interview',
    );
    final answers = clear['answers'];
    if (answers is! Map<String, dynamic>) {
      throw const FormatException('Invalid exit interview record');
    }
    return answers;
  }

  Map<String, dynamic> _publicReceipt(Map<String, dynamic> receipt) {
    final interview = receipt['interview'] as Map<String, dynamic>;
    return {
      'interview': {
        'id': interview['id'],
        'version': interview['version'],
        'status': interview['status'],
        'created_at': interview['created_at'],
        'created_by': interview['created_by'],
      },
      'version': receipt['version'],
    };
  }

  Future<void> _audit(
    Session tx, {
    required String actor,
    required String company,
    required String employee,
    required String interview,
    required int version,
    required String action,
  }) async {
    await tx.execute(
      Sql.named('''
        INSERT INTO hr.audit_event(company_id,user_id,action,resource_id,details)
        VALUES(CAST(@company AS uuid),CAST(@actor AS uuid),
          'employee.exit_interview.$action',CAST(@employee AS uuid),CAST(@details AS jsonb))
      '''),
      parameters: {
        'company': company,
        'actor': actor,
        'employee': employee,
        'details': jsonEncode({
          'interview_id': interview,
          'version': version,
          'action': action,
        }),
      },
    );
  }

  void _validateAnswers(Map<String, dynamic> answers) {
    if (answers.keys.any((key) => key.contains('\u0000')) ||
        utf8.encode(jsonEncode(answers)).length > 16384) {
      throw const FormatException('Invalid exit interview answers');
    }
  }

  String _uuidV4() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes.map((value) => value.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }
}
