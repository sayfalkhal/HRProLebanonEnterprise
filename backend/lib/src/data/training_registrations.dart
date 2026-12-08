import 'dart:convert';
import 'dart:math';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';

final class TrainingRegistrations {
  TrainingRegistrations(this.pool) : operations = IdempotentOperations(pool);

  final Pool<void> pool;
  final IdempotentOperations operations;

  static const _seatStatuses = {'registered', 'confirmed'};
  static const _transitions = {
    'invited': {'registered', 'confirmed', 'cancelled', 'waitlisted'},
    'registered': {'confirmed', 'cancelled', 'waitlisted'},
    'confirmed': {'cancelled'},
    'waitlisted': {'registered', 'confirmed', 'cancelled'},
  };

  Future<Map<String, dynamic>> list({
    required String actor,
    required String company,
    required String session,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    final sessionRow = await tx.execute(
      Sql.named('''
        SELECT branch_id::text FROM hr.training_session
        WHERE company_id=CAST(@company AS uuid) AND id=CAST(@session AS uuid)
        FOR SHARE
      '''),
      parameters: {'company': company, 'session': session},
    );
    if (sessionRow.isEmpty) throw const OperationDenied();
    final branch = sessionRow.single[0] as String?;
    final rows = await tx.execute(
      Sql.named('''
        SELECT id::text,session_id::text,employee_id::text,
          branch_id_at_registration::text,status,version,created_at::text,
          updated_at::text
        FROM hr.training_registration
        WHERE company_id=CAST(@company AS uuid)
          AND session_id=CAST(@session AS uuid)
        ORDER BY created_at,id
      '''),
      parameters: {'company': company, 'session': session},
    );
    return {
      'registrations': [for (final row in rows) _registration(row)],
      'capabilities': await _capabilities(tx, company, branch),
    };
  });

  Future<Map<String, dynamic>> create({
    required String actor,
    required String company,
    required String session,
    required String employee,
    required String status,
    required String operation,
  }) {
    String? resolvedBranch;
    return operations.apply(
      actor: actor,
      company: company,
      operation: operation,
      permission: 'training.enroll',
      scopePermissions: const ['training.enroll'],
      resolveScopeBranches: (tx) async {
        final rows = await tx.execute(
          Sql.named('''
            SELECT branch_id::text FROM hr.training_session
            WHERE company_id=CAST(@company AS uuid) AND id=CAST(@session AS uuid)
          '''),
          parameters: {'company': company, 'session': session},
        );
        if (rows.isEmpty) throw const OperationDenied();
        resolvedBranch = rows.single[0] as String?;
        await _requireSensitiveEmployeeAccess(tx, company, employee);
        return resolvedBranch == null ? null : [resolvedBranch!];
      },
      canonicalInput: jsonEncode([
        'training.registration.create', session, employee, status,
      ]),
      mutate: (tx) async {
        await _lockSensitiveEmployee(tx, company, employee);
        final locked = await _lockSession(tx, company, session);
        await _requireEnrollScope(tx, company, locked.branch);
        final canCreateRegistration =
            (locked.status == 'draft' && status == 'invited') ||
            (locked.status == 'scheduled' &&
                (status == 'invited' || status == 'registered'));
        if (!canCreateRegistration) {
          throw const OperationConflict();
        }
        if (_seatStatuses.contains(status) && locked.capacity != null) {
          final count = await _registrationCount(tx, company, session);
          if (count >= locked.capacity!) throw const OperationConflict();
        }
        final rows = await tx.execute(
          Sql.named('''
            INSERT INTO hr.training_registration(company_id,session_id,employee_id,
              branch_id_at_registration,status,created_by)
            VALUES(CAST(@company AS uuid),CAST(@session AS uuid),CAST(@employee AS uuid),
              CAST(@branch AS uuid),@status,CAST(@actor AS uuid))
            RETURNING id::text,session_id::text,employee_id::text,
              branch_id_at_registration::text,status,version,created_at::text,
              updated_at::text
          '''),
          parameters: {
            'company': company,
            'session': session,
            'employee': employee,
            'branch': locked.branch,
            'status': status,
            'actor': actor,
          },
        );
        final record = _registration(rows.single);
        await _event(
          tx,
          company: company,
          session: session,
          registration: record['id'] as String,
          actor: actor,
          event: status == 'invited'
              ? 'registration_invited'
              : 'registration_created',
          version: record['version'] as int,
        );
        return {'registration': record};
      },
    );
  }

  Future<Map<String, dynamic>> update({
    required String actor,
    required String company,
    required String registration,
    required int version,
    required String status,
    required String operation,
  }) {
    String? resolvedSession;
    String? resolvedEmployee;
    return operations.apply(
      actor: actor,
      company: company,
      operation: operation,
      permission: 'training.enroll',
      scopePermissions: const ['training.enroll'],
      resolveScopeBranches: (tx) async {
        final target = await tx.execute(
          Sql.named('''
            SELECT session_id::text,employee_id::text
            FROM hr.training_registration
            WHERE company_id=CAST(@company AS uuid)
              AND id=CAST(@registration AS uuid)
          '''),
          parameters: {'company': company, 'registration': registration},
        );
        if (target.isEmpty) throw const OperationDenied();
        resolvedSession = target.single[0] as String;
        resolvedEmployee = target.single[1] as String;
        await _requireSensitiveEmployeeAccess(tx, company, resolvedEmployee!);
        final sessionRows = await tx.execute(
          Sql.named('''
            SELECT branch_id::text FROM hr.training_session
            WHERE company_id=CAST(@company AS uuid)
              AND id=CAST(@session AS uuid)
          '''),
          parameters: {'company': company, 'session': resolvedSession},
        );
        if (sessionRows.isEmpty) throw const OperationDenied();
        final branch = sessionRows.single[0] as String?;
        return branch == null ? null : [branch];
      },
      canonicalInput: jsonEncode([
        'training.registration.change', registration, version, status,
      ]),
      mutate: (tx) async {
        final session = resolvedSession!;
        final employee = resolvedEmployee!;
        // Serialize employee scope before taking registration and session
        // locks, matching result writes and the direct-DML policy path.
        await _lockSensitiveEmployee(tx, company, employee);
        final current = await tx.execute(
          Sql.named('''
            SELECT status,version,employee_id::text,session_id::text
            FROM hr.training_registration
            WHERE company_id=CAST(@company AS uuid)
              AND id=CAST(@registration AS uuid)
            FOR UPDATE
          '''),
          parameters: {'company': company, 'registration': registration},
        );
        if (current.isEmpty) throw const OperationDenied();
        if (current.single[2] != employee || current.single[3] != session) {
          throw const OperationDenied();
        }
        final previousStatus = current.single[0] as String;
        final currentVersion = current.single[1] as int;
        if (currentVersion != version ||
            !(_transitions[previousStatus]?.contains(status) ?? false)) {
          throw const OperationConflict();
        }
        final lockedSession = await _lockSession(tx, company, session);
        await _requireEnrollScope(tx, company, lockedSession.branch);
        if (status == 'cancelled' &&
            await _registrationHasResult(tx, company, registration)) {
          throw const OperationConflict();
        }
        if (status != 'cancelled' && lockedSession.status != 'scheduled') {
          throw const OperationConflict();
        }
        if (!_seatStatuses.contains(previousStatus) &&
            _seatStatuses.contains(status) &&
            lockedSession.capacity != null) {
          final count = await _registrationCount(tx, company, session);
          if (count >= lockedSession.capacity!) throw const OperationConflict();
        }
        final rows = await tx.execute(
          Sql.named('''
            UPDATE hr.training_registration SET status=@status,version=version+1
            WHERE company_id=CAST(@company AS uuid)
              AND id=CAST(@registration AS uuid) AND version=@version
            RETURNING id::text,session_id::text,employee_id::text,
              branch_id_at_registration::text,status,version,created_at::text,
              updated_at::text
          '''),
          parameters: {
            'company': company,
            'registration': registration,
            'version': version,
            'status': status,
          },
        );
        if (rows.isEmpty) throw const OperationConflict();
        final record = _registration(rows.single);
        await _event(
          tx,
          company: company,
          session: session,
          registration: registration,
          actor: actor,
          event: 'registration_changed',
          version: record['version'] as int,
        );
        return {'registration': record};
      },
    );
  }

  Future<_SessionSnapshot> _lockSession(
    Session tx,
    String company,
    String session,
  ) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT branch_id::text,capacity,status FROM hr.training_session
        WHERE company_id=CAST(@company AS uuid) AND id=CAST(@session AS uuid)
        FOR UPDATE
      '''),
      parameters: {'company': company, 'session': session},
    );
    if (rows.isEmpty) throw const OperationDenied();
    return _SessionSnapshot(
      rows.single[0] as String?,
      rows.single[1] as int?,
      rows.single[2] as String,
    );
  }

  Future<void> _requireEnrollScope(
    Session tx,
    String company,
    String? branch,
  ) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT CASE WHEN CAST(@branch AS uuid) IS NULL
          THEN hr.can_access(CAST(@company AS uuid),'training.enroll')
          ELSE hr.can_access_branch(CAST(@company AS uuid),
            CAST(@branch AS uuid),'training.enroll') END
      '''),
      parameters: {'company': company, 'branch': branch},
    );
    if (rows.single[0] != true) throw const OperationDenied();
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

  Future<void> _requireSensitiveEmployeeAccess(
    Session tx,
    String company,
    String employee,
  ) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT hr.employee_has_access(CAST(@company AS uuid),
          CAST(@employee AS uuid),'employee.read_sensitive')
      '''),
      parameters: {'company': company, 'employee': employee},
    );
    if (rows.single[0] != true) throw const OperationDenied();
  }

  Future<int> _registrationCount(
    Session tx,
    String company,
    String session,
  ) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT hr.training_registration_capacity_count(
          CAST(@company AS uuid),CAST(@session AS uuid))
      '''),
      parameters: {'company': company, 'session': session},
    );
    return rows.single[0] as int;
  }

  Future<bool> _registrationHasResult(
    Session tx,
    String company,
    String registration,
  ) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT hr.training_registration_has_result(
          CAST(@company AS uuid),CAST(@registration AS uuid))
      '''),
      parameters: {'company': company, 'registration': registration},
    );
    return rows.single[0] == true;
  }

  Future<Map<String, dynamic>> _capabilities(
    Session tx,
    String company,
    String? branch,
  ) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT EXISTS (SELECT 1 FROM hr.app_user u
            WHERE u.id=hr.actor_id() AND u.disabled_at IS NULL),
          CASE WHEN CAST(@branch AS uuid) IS NULL
            THEN hr.can_access(CAST(@company AS uuid),'training.enroll')
            ELSE hr.can_access_branch(CAST(@company AS uuid),
              CAST(@branch AS uuid),'training.enroll') END,
          CASE WHEN CAST(@branch AS uuid) IS NULL
            THEN hr.can_access(CAST(@company AS uuid),'training.attendance')
            ELSE hr.can_access_branch(CAST(@company AS uuid),
              CAST(@branch AS uuid),'training.attendance') END,
          CASE WHEN CAST(@branch AS uuid) IS NULL
            THEN hr.can_access(CAST(@company AS uuid),'training.review')
            ELSE hr.can_access_branch(CAST(@company AS uuid),
              CAST(@branch AS uuid),'training.review') END,
          CASE WHEN CAST(@branch AS uuid) IS NULL
            THEN hr.can_access(CAST(@company AS uuid),'employee.read_sensitive')
            ELSE hr.can_access_branch(CAST(@company AS uuid),
              CAST(@branch AS uuid),'employee.read_sensitive') END
      '''),
      parameters: {'company': company, 'branch': branch},
    );
    final row = rows.single;
    final active = row[0] == true;
    final sensitive = active && row[4] == true;
    return {
      'can_enroll': sensitive && row[1] == true,
      'can_record_attendance': sensitive && row[2] == true,
      'can_review': sensitive && row[3] == true,
    };
  }

  Future<void> _actor(Session tx, String actor) async {
    await tx.execute(
      Sql.named("SELECT set_config('hr.actor_id',@actor,true)"),
      parameters: {'actor': actor},
    );
  }

  Future<void> _event(
    Session tx, {
    required String company,
    required String session,
    required String registration,
    required String actor,
    required String event,
    required int version,
  }) async {
    await tx.execute(
      Sql.named('''
        INSERT INTO hr.training_event(company_id,session_id,registration_id,
          actor_id,event_type,resource_version)
        VALUES(CAST(@company AS uuid),CAST(@session AS uuid),
          CAST(@registration AS uuid),CAST(@actor AS uuid),@event,@version)
      '''),
      parameters: {
        'company': company,
        'session': session,
        'registration': registration,
        'actor': actor,
        'event': event,
        'version': version,
      },
    );
  }

  Map<String, dynamic> _registration(List<dynamic> row) => {
    'id': row[0],
    'session_id': row[1],
    'employee_id': row[2],
    'branch_id_at_registration': row[3],
    'status': row[4],
    'version': row[5],
    'created_at': row[6],
    'updated_at': row[7],
  };
}

final class _SessionSnapshot {
  const _SessionSnapshot(this.branch, this.capacity, this.status);

  final String? branch;
  final int? capacity;
  final String status;
}
