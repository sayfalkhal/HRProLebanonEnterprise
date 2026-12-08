import 'dart:convert';
import 'dart:math';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import '../security/field_cipher.dart';

final class TrainingResults {
  TrainingResults(this.pool, this.cipher)
      : operations = IdempotentOperations(pool);

  final Pool<void> pool;
  final FieldCipher cipher;
  final IdempotentOperations operations;

  Future<Map<String, dynamic>> list({
    required String actor,
    required String company,
    required String session,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    final scope = await _sessionScope(tx, company, session);
    await _requireAnySessionPermission(tx, company, scope.branch, const [
      'training.attendance',
      'training.review',
    ]);
    final rows = await tx.execute(
      Sql.named('''
        SELECT r.id::text,r.session_id::text,r.employee_id::text,
          r.registration_id::text,r.attendance_status,r.completion_status,
          r.result_ciphertext,r.certificate_document_id::text,
          r.certificate_expires_on::text,r.follow_up_ciphertext,
          r.follow_up_due_on::text,r.follow_up_status,r.review_status,
          r.version,r.created_by::text,r.last_changed_by::text,
          r.reviewed_by::text,r.reviewed_at::text,r.created_at::text,
          r.updated_at::text
        FROM hr.training_result r
        WHERE r.company_id=CAST(@company AS uuid)
          AND r.session_id=CAST(@session AS uuid)
        ORDER BY r.created_at,r.id
      '''),
      parameters: {'company': company, 'session': session},
    );
    final results = <Map<String, dynamic>>[];
    for (final row in rows) {
      final employee = row[2] as String;
      results.add({
        'id': row[0],
        'session_id': row[1],
        'employee_id': employee,
        'registration_id': row[3],
        'attendance_status': row[4],
        'completion_status': row[5],
        'result': await _decrypt(row[6], company, employee),
        'certificate_document_id': row[7],
        'certificate_expires_on': row[8],
        'follow_up': await _decrypt(row[9], company, employee),
        'follow_up_due_on': row[10],
        'follow_up_status': row[11],
        'review_status': row[12],
        'version': row[13],
        'created_by': row[14],
        'last_changed_by': row[15],
        'reviewed_by': row[16],
        'reviewed_at': row[17],
        'created_at': row[18],
        'updated_at': row[19],
      });
    }
    return {
      'results': results,
      'capabilities': {
        'can_record_attendance': scope.canRecordAttendance,
        'can_review': scope.canReview,
      },
    };
  });

  Future<Map<String, dynamic>> create({
    required String actor,
    required String company,
    required String registration,
    required String operation,
    required Map<String, dynamic> fields,
  }) async {
    final clearResult = fields['result'] as Map<String, dynamic>?;
    final clearFollowUp = fields['follow_up'] as Map<String, dynamic>?;
    final resultFingerprint = _fingerprint(clearResult);
    final followUpFingerprint = _fingerprint(clearFollowUp);
    return pool.runTx((tx) async {
      await _actor(tx, actor);
      final registrationScope = await _registrationScope(
        tx,
        company,
        registration,
      );
      await _requireSessionPermission(
        tx,
        company,
        registrationScope.branch,
        'training.attendance',
      );
      final branchScopes = await _operationBranchScope(
        tx,
        company,
        registrationScope.branch,
        'training.attendance',
      );
      return operations.apply(
        actor: actor,
        company: company,
        operation: operation,
        permission: 'training.attendance',
        scopeBranches: branchScopes,
        scopePermissions: const ['training.attendance'],
        withinTransaction: tx,
        canonicalInput: jsonEncode([
          'training.result.create',
          registration,
          fields['attendance_status'],
          fields['completion_status'],
          resultFingerprint,
          fields['certificate_document_id'],
          fields['certificate_expires_on'],
          followUpFingerprint,
          fields['follow_up_due_on'],
          fields['follow_up_status'],
        ]),
        mutate: (tx) async {
          final current = await tx.execute(
            Sql.named('''
              SELECT status FROM hr.training_registration
              WHERE company_id=CAST(@company AS uuid)
                AND id=CAST(@registration AS uuid)
                AND session_id=CAST(@session AS uuid)
                AND employee_id=CAST(@employee AS uuid)
              FOR UPDATE
            '''),
            parameters: {
              'company': company,
              'registration': registration,
              'session': registrationScope.session,
              'employee': registrationScope.employee,
            },
          );
          if (current.isEmpty ||
              !const {'registered', 'confirmed'}.contains(current.single[0])) {
            throw const OperationConflict();
          }
          final encryptedResult = await _encrypt(
            clearResult,
            company,
            registrationScope.employee,
          );
          final encryptedFollowUp = await _encrypt(
            clearFollowUp,
            company,
            registrationScope.employee,
          );
          final id = _uuidV4();
          final inserted = await tx.execute(
            Sql.named('''
              INSERT INTO hr.training_result(company_id,id,session_id,employee_id,
                registration_id,attendance_status,completion_status,result_ciphertext,
                certificate_document_id,certificate_expires_on,follow_up_ciphertext,
                follow_up_due_on,follow_up_status,review_status,created_by)
              VALUES(CAST(@company AS uuid),CAST(@id AS uuid),
                CAST(@session AS uuid),CAST(@employee AS uuid),
                CAST(@registration AS uuid),@attendance,@completion,@result,
                CAST(@document AS uuid),CAST(@expires AS date),@follow_up,
                CAST(@follow_up_due AS date),@follow_up_status,'pending',
                CAST(@actor AS uuid))
              RETURNING version,review_status
            '''),
            parameters: {
              'company': company,
              'id': id,
              'session': registrationScope.session,
              'employee': registrationScope.employee,
              'registration': registration,
              'attendance': fields['attendance_status'],
              'completion': fields['completion_status'],
              'result': encryptedResult,
              'document': fields['certificate_document_id'],
              'expires': fields['certificate_expires_on'],
              'follow_up': encryptedFollowUp,
              'follow_up_due': fields['follow_up_due_on'],
              'follow_up_status': fields['follow_up_status'],
              'actor': actor,
            },
          );
          await _event(
            tx,
            company: company,
            actor: actor,
            result: id,
            type: 'result_created',
            version: inserted.single[0] as int,
          );
          return {
            'result': {
              'id': id,
              'version': inserted.single[0],
              'review_status': inserted.single[1],
            },
          };
        },
      );
    });
  }

  Future<Map<String, dynamic>> recordAttendance({
    required String actor,
    required String company,
    required String id,
    required int version,
    required String operation,
    required Map<String, dynamic> fields,
  }) async {
    final clearResult = fields['result'] as Map<String, dynamic>?;
    final resultFingerprint = _fingerprint(clearResult);
    return _mutateExisting(
      actor: actor,
      company: company,
      id: id,
      version: version,
      operation: operation,
      permission: 'training.attendance',
      operationKind: 'training.result.attendance',
      canonicalValues: [
        fields['attendance_status'],
        fields['completion_status'],
        resultFingerprint,
        fields['certificate_document_id'],
        fields['certificate_expires_on'],
      ],
      eventType: 'attendance_recorded',
      update: (tx, scope) async {
        final encryptedResult = await _encrypt(clearResult, company, scope.employee);
        final rows = await tx.execute(
          Sql.named('''
            UPDATE hr.training_result SET attendance_status=@attendance,
              completion_status=@completion,result_ciphertext=@result,
              certificate_document_id=CAST(@document AS uuid),
              certificate_expires_on=CAST(@expires AS date),version=version+1
            WHERE company_id=CAST(@company AS uuid) AND id=CAST(@id AS uuid)
              AND version=@version AND review_status='pending'
            RETURNING version,review_status
          '''),
          parameters: {
            'attendance': fields['attendance_status'],
            'completion': fields['completion_status'],
            'result': encryptedResult,
            'document': fields['certificate_document_id'],
            'expires': fields['certificate_expires_on'],
            'company': company,
            'id': id,
            'version': version,
          },
        );
        if (rows.isEmpty) throw const OperationConflict();
        return rows.single;
      },
    );
  }

  Future<Map<String, dynamic>> updateFollowUp({
    required String actor,
    required String company,
    required String id,
    required int version,
    required String operation,
    required Map<String, dynamic> fields,
  }) async {
    final clearFollowUp = fields['follow_up'] as Map<String, dynamic>?;
    final followUpFingerprint = _fingerprint(clearFollowUp);
    return _mutateExisting(
      actor: actor,
      company: company,
      id: id,
      version: version,
      operation: operation,
      permission: 'training.attendance',
      operationKind: 'training.result.follow_up',
      canonicalValues: [
        followUpFingerprint,
        fields['follow_up_due_on'],
        fields['follow_up_status'],
      ],
      eventType: 'follow_up_changed',
      update: (tx, scope) async {
        final encryptedFollowUp = await _encrypt(
          clearFollowUp,
          company,
          scope.employee,
        );
        final rows = await tx.execute(
          Sql.named('''
            UPDATE hr.training_result SET follow_up_ciphertext=@follow_up,
              follow_up_due_on=CAST(@due AS date),follow_up_status=@status,
              version=version+1
            WHERE company_id=CAST(@company AS uuid) AND id=CAST(@id AS uuid)
              AND version=@version AND review_status='pending'
            RETURNING version,review_status
          '''),
          parameters: {
            'follow_up': encryptedFollowUp,
            'due': fields['follow_up_due_on'],
            'status': fields['follow_up_status'],
            'company': company,
            'id': id,
            'version': version,
          },
        );
        if (rows.isEmpty) throw const OperationConflict();
        return rows.single;
      },
    );
  }

  Future<Map<String, dynamic>> review({
    required String actor,
    required String company,
    required String id,
    required int version,
    required String operation,
    required String status,
  }) => _mutateExisting(
    actor: actor,
    company: company,
    id: id,
    version: version,
    operation: operation,
    permission: 'training.review',
    operationKind: 'training.result.review',
    canonicalValues: [status],
    eventType: 'result_reviewed',
    update: (tx, scope) async {
      final rows = await tx.execute(
        Sql.named('''
          UPDATE hr.training_result SET review_status=@status,
            reviewed_by=CAST(@actor AS uuid),version=version+1
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@id AS uuid)
            AND version=@version AND review_status='pending'
          RETURNING version,review_status
        '''),
        parameters: {
          'status': status,
          'actor': actor,
          'company': company,
          'id': id,
          'version': version,
        },
      );
      if (rows.isEmpty) throw const OperationConflict();
      return rows.single;
    },
  );

  Future<Map<String, dynamic>> _mutateExisting({
    required String actor,
    required String company,
    required String id,
    required int version,
    required String operation,
    required String permission,
    required String operationKind,
    required List<Object?> canonicalValues,
    required String eventType,
    required Future<ResultRow> Function(Session tx, _ResultScope scope) update,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    final scope = await _resultScope(tx, company, id);
    await _requireSessionPermission(tx, company, scope.branch, permission);
    final branchScopes = await _operationBranchScope(
      tx,
      company,
      scope.branch,
      permission,
    );
    return operations.apply(
      actor: actor,
      company: company,
      operation: operation,
      permission: permission,
      scopeBranches: branchScopes,
      scopePermissions: [permission],
      withinTransaction: tx,
      canonicalInput: jsonEncode([
        operationKind,
        id,
        version,
        ...canonicalValues,
      ]),
      mutate: (tx) async {
        final row = await update(tx, scope);
        final nextVersion = row[0] as int;
        await _event(
          tx,
          company: company,
          actor: actor,
          result: id,
          type: eventType,
          version: nextVersion,
        );
        return {
          'result': {
            'id': id,
            'version': nextVersion,
            'review_status': row[1],
          },
        };
      },
    );
  });

  Future<_RegistrationScope> _registrationScope(
    Session tx,
    String company,
    String registration,
  ) async {
    // Resolve the employee first, then serialize its sensitive scope before
    // taking registration and parent-session locks.
    final targetRows = await tx.execute(
      Sql.named('''
        SELECT employee_id::text,session_id::text
        FROM hr.training_registration
        WHERE company_id=CAST(@company AS uuid)
          AND id=CAST(@registration AS uuid)
      '''),
      parameters: {'company': company, 'registration': registration},
    );
    if (targetRows.isEmpty) throw const OperationDenied();
    final employee = targetRows.single[0] as String;
    final session = targetRows.single[1] as String;
    await _lockSensitiveEmployee(tx, company, employee);
    final registrationRows = await tx.execute(
      Sql.named('''
        SELECT employee_id::text,session_id::text
        FROM hr.training_registration
        WHERE company_id=CAST(@company AS uuid)
          AND id=CAST(@registration AS uuid)
        FOR UPDATE
      '''),
      parameters: {'company': company, 'registration': registration},
    );
    if (registrationRows.isEmpty ||
        registrationRows.single[0] != employee ||
        registrationRows.single[1] != session) {
      throw const OperationDenied();
    }
    final sessionRows = await tx.execute(
      Sql.named('''
        SELECT branch_id::text FROM hr.training_session
        WHERE company_id=CAST(@company AS uuid) AND id=CAST(@session AS uuid)
        FOR SHARE
      '''),
      parameters: {'company': company, 'session': session},
    );
    if (sessionRows.isEmpty) throw const OperationDenied();
    return _RegistrationScope(
      employee,
      session,
      sessionRows.single[0] as String?,
    );
  }

  Future<_ResultScope> _resultScope(
    Session tx,
    String company,
    String id,
  ) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT employee_id::text,registration_id::text,session_id::text
        FROM hr.training_result
        WHERE company_id=CAST(@company AS uuid) AND id=CAST(@id AS uuid)
      '''),
      parameters: {'company': company, 'id': id},
    );
    if (rows.isEmpty) throw const OperationDenied();
    final employee = rows.single[0] as String;
    final registration = rows.single[1] as String;
    final session = rows.single[2] as String;
    await _lockSensitiveEmployee(tx, company, employee);
    final registrationRows = await tx.execute(
      Sql.named('''
        SELECT employee_id::text,session_id::text,status FROM hr.training_registration
        WHERE company_id=CAST(@company AS uuid)
          AND id=CAST(@registration AS uuid)
        FOR UPDATE
      '''),
      parameters: {'company': company, 'registration': registration},
    );
    if (registrationRows.isEmpty ||
        registrationRows.single[0] != employee ||
        registrationRows.single[1] != session) {
      throw const OperationDenied();
    }
    if (registrationRows.single[2] != 'registered' &&
        registrationRows.single[2] != 'confirmed') {
      throw const OperationConflict();
    }
    final sessionRows = await tx.execute(
      Sql.named('''
        SELECT branch_id::text FROM hr.training_session
        WHERE company_id=CAST(@company AS uuid) AND id=CAST(@session AS uuid)
        FOR SHARE
      '''),
      parameters: {'company': company, 'session': session},
    );
    if (sessionRows.isEmpty) throw const OperationDenied();
    final resultRows = await tx.execute(
      Sql.named('''
        SELECT employee_id::text,registration_id::text,session_id::text
        FROM hr.training_result
        WHERE company_id=CAST(@company AS uuid) AND id=CAST(@id AS uuid)
        FOR SHARE
      '''),
      parameters: {'company': company, 'id': id},
    );
    if (resultRows.isEmpty ||
        resultRows.single[0] != employee ||
        resultRows.single[1] != registration ||
        resultRows.single[2] != session) {
      throw const OperationDenied();
    }
    return _ResultScope(
      employee,
      sessionRows.single[0] as String?,
    );
  }

  Future<_SessionScope> _sessionScope(
    Session tx,
    String company,
    String session,
  ) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT branch_id::text FROM hr.training_session
        WHERE company_id=CAST(@company AS uuid) AND id=CAST(@session AS uuid)
        FOR SHARE
      '''),
      parameters: {'company': company, 'session': session},
    );
    if (rows.isEmpty) throw const OperationDenied();
    final branch = rows.single[0] as String?;
    return _SessionScope(
      branch,
      await _hasSessionPermission(tx, company, branch, 'training.attendance'),
      await _hasSessionPermission(tx, company, branch, 'training.review'),
    );
  }

  Future<bool> _hasSessionPermission(
    Session tx,
    String company,
    String? branch,
    String permission,
  ) async {
    final rows = await tx.execute(
      Sql.named(branch == null
          ? 'SELECT hr.can_access(CAST(@company AS uuid),@permission)'
          : '''SELECT hr.can_access(CAST(@company AS uuid),@permission)
              OR hr.can_access_branch(CAST(@company AS uuid),CAST(@branch AS uuid),@permission)'''),
      parameters: {'company': company, 'branch': branch, 'permission': permission},
    );
    return rows.single[0] == true;
  }

  Future<void> _requireAnySessionPermission(
    Session tx,
    String company,
    String? branch,
    List<String> permissions,
  ) async {
    for (final permission in permissions) {
      if (await _hasSessionPermission(tx, company, branch, permission)) return;
    }
    throw const OperationDenied();
  }

  Future<void> _requireSessionPermission(
    Session tx,
    String company,
    String? branch,
    String permission,
  ) async {
    if (!await _hasSessionPermission(tx, company, branch, permission)) {
      throw const OperationDenied();
    }
  }

  Future<List<String>?> _operationBranchScope(
    Session tx,
    String company,
    String? branch,
    String permission,
  ) async {
    if (branch == null) return null;
    final companyRows = await tx.execute(
      Sql.named('SELECT hr.can_access(CAST(@company AS uuid),@permission)'),
      parameters: {'company': company, 'permission': permission},
    );
    if (companyRows.single[0] == true) return null;
    final branchRows = await tx.execute(
      Sql.named('''SELECT hr.can_access_branch(
        CAST(@company AS uuid),CAST(@branch AS uuid),@permission)'''),
      parameters: {
        'company': company,
        'branch': branch,
        'permission': permission,
      },
    );
    if (branchRows.single[0] != true) throw const OperationDenied();
    return [branch];
  }

  Future<void> _lockSensitiveEmployee(
    Session tx,
    String company,
    String employee,
  ) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT branch_id FROM hr.lock_authorized_employee(
          CAST(@company AS uuid),CAST(@employee AS uuid),
          ARRAY['employee.read_sensitive']::text[])
      '''),
      parameters: {'company': company, 'employee': employee},
    );
    if (rows.isEmpty) throw const OperationDenied();
  }

  Future<void> _actor(Session tx, String actor) async {
    await tx.execute(
      Sql.named("SELECT set_config('hr.actor_id',@actor,true)"),
      parameters: {'actor': actor},
    );
  }

  Future<List<int>?> _encrypt(
    Map<String, dynamic>? value,
    String company,
    String employee,
  ) async {
    if (value == null) return null;
    if (utf8.encode(jsonEncode(value)).length > 8160) {
      throw const FormatException('Encrypted training field is too large');
    }
    final encrypted = await cipher.encrypt(
      value,
      company: company,
      employee: employee,
    );
    if (encrypted.length > 8192) {
      throw const FormatException('Encrypted training field is too large');
    }
    return encrypted;
  }

  Future<Map<String, dynamic>?> _decrypt(
    Object? ciphertext,
    String company,
    String employee,
  ) async {
    if (ciphertext == null) return null;
    return cipher.decrypt(
      ciphertext as List<int>,
      company: company,
      employee: employee,
    );
  }

  String? _fingerprint(Map<String, dynamic>? value) =>
      value == null ? null : cipher.fingerprint(jsonEncode(value));

  Future<void> _event(
    Session tx, {
    required String company,
    required String actor,
    required String result,
    required String type,
    required int version,
  }) async {
    await tx.execute(
      Sql.named('''
        INSERT INTO hr.training_event(company_id,result_id,actor_id,event_type,
          resource_version)
        VALUES(CAST(@company AS uuid),CAST(@result AS uuid),CAST(@actor AS uuid),
          @type,@version)
      '''),
      parameters: {
        'company': company,
        'result': result,
        'actor': actor,
        'type': type,
        'version': version,
      },
    );
  }

  String _uuidV4() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes.map((value) => value.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }
}

final class _SessionScope {
  const _SessionScope(this.branch, this.canRecordAttendance, this.canReview);
  final String? branch;
  final bool canRecordAttendance;
  final bool canReview;
}

final class _RegistrationScope {
  const _RegistrationScope(this.employee, this.session, this.branch);
  final String employee;
  final String session;
  final String? branch;
}

final class _ResultScope {
  const _ResultScope(this.employee, this.branch);
  final String employee;
  final String? branch;
}
