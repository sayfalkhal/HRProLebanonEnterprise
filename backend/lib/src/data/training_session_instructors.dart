import 'dart:convert';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';

final class TrainingSessionInstructors {
  TrainingSessionInstructors(this.pool)
      : operations = IdempotentOperations(pool);

  final Pool<void> pool;
  final IdempotentOperations operations;

  Future<Map<String, dynamic>> list({
    required String actor,
    required String company,
    required String session,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    final scope = await _sessionScope(tx, company, session);
    await _requireReadScope(tx, company, scope.branch);
    final rows = await tx.execute(
      Sql.named('''
        SELECT i.id::text,i.provider_id::text,i.name_ar,i.name_en,i.name_fr,
          i.status,i.version
        FROM hr.training_session_instructor si
        JOIN hr.training_instructor i
          ON i.company_id=si.company_id AND i.id=si.instructor_id
        WHERE si.company_id=CAST(@company AS uuid)
          AND si.session_id=CAST(@session AS uuid)
        ORDER BY i.name_en,i.id
      '''),
      parameters: {'company': company, 'session': session},
    );
    return {
      'instructors': [
        for (final row in rows)
          {
            'id': row[0],
            'provider_id': row[1],
            'name_ar': row[2],
            'name_en': row[3],
            'name_fr': row[4],
            'status': row[5],
            'version': row[6],
          },
      ],
      'capabilities': await _capabilities(tx, company, scope.branch),
    };
  });

  Future<Map<String, dynamic>> assign({
    required String actor,
    required String company,
    required String session,
    required String instructor,
    required String operation,
  }) {
    String? resolvedBranch;
    return operations.apply(
      actor: actor,
      company: company,
      operation: operation,
      permission: 'training.manage',
      scopePermissions: const ['training.manage'],
      resolveScopeBranches: (tx) async {
        final scope = await _sessionScope(tx, company, session);
        resolvedBranch = scope.branch;
        return resolvedBranch == null ? null : [resolvedBranch!];
      },
      canonicalInput: jsonEncode([
        'training.session.instructor.assign',
        session,
        instructor,
      ]),
      mutate: (tx) async {
        final locked = await _lockSession(tx, company, session);
        await _requireManageScope(tx, company, locked.branch);
        final target = await tx.execute(
          Sql.named('''
            SELECT status FROM hr.training_instructor
            WHERE company_id=CAST(@company AS uuid)
              AND id=CAST(@instructor AS uuid)
            FOR SHARE
          '''),
          parameters: {'company': company, 'instructor': instructor},
        );
        if (target.isEmpty || target.single[0] != 'active') {
          throw const OperationConflict();
        }
        await tx.execute(
          Sql.named('''
            INSERT INTO hr.training_session_instructor(
              company_id,session_id,instructor_id,created_by)
            VALUES(CAST(@company AS uuid),CAST(@session AS uuid),
              CAST(@instructor AS uuid),CAST(@actor AS uuid))
          '''),
          parameters: {
            'company': company,
            'session': session,
            'instructor': instructor,
            'actor': actor,
          },
        );
        final changed = await tx.execute(
          Sql.named('''
            UPDATE hr.training_session
            SET version=version+1,updated_at=now()
            WHERE company_id=CAST(@company AS uuid)
              AND id=CAST(@session AS uuid) AND version=@version
            RETURNING version
          '''),
          parameters: {
            'company': company,
            'session': session,
            'version': locked.version,
          },
        );
        if (changed.isEmpty) throw const OperationConflict();
        final version = changed.single[0] as int;
        await _sessionEvent(tx, company, actor, session, version);
        return {
          'assignment': {
            'session_id': session,
            'instructor_id': instructor,
            'session_version': version,
          },
        };
      },
    );
  }

  Future<_SessionInstructorScope> _sessionScope(
    Session tx,
    String company,
    String session,
  ) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT branch_id::text FROM hr.training_session
        WHERE company_id=CAST(@company AS uuid)
          AND id=CAST(@session AS uuid)
      '''),
      parameters: {'company': company, 'session': session},
    );
    if (rows.isEmpty) throw const OperationDenied();
    return _SessionInstructorScope(rows.single[0] as String?);
  }

  Future<_LockedSessionInstructorScope> _lockSession(
    Session tx,
    String company,
    String session,
  ) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT branch_id::text,version FROM hr.training_session
        WHERE company_id=CAST(@company AS uuid)
          AND id=CAST(@session AS uuid)
        FOR UPDATE
      '''),
      parameters: {'company': company, 'session': session},
    );
    if (rows.isEmpty) throw const OperationDenied();
    return _LockedSessionInstructorScope(
      rows.single[0] as String?,
      rows.single[1] as int,
    );
  }

  Future<void> _requireReadScope(
    Session tx,
    String company,
    String? branch,
  ) => _requireAnyScope(
    tx,
    company,
    branch,
    const ['training.read', 'training.manage', 'training.review'],
  );

  Future<void> _requireManageScope(
    Session tx,
    String company,
    String? branch,
  ) => _requireAnyScope(tx, company, branch, const ['training.manage']);

  Future<void> _requireAnyScope(
    Session tx,
    String company,
    String? branch,
    List<String> permissions,
  ) async {
    for (final permission in permissions) {
      final rows = await tx.execute(
        Sql.named(branch == null
            ? 'SELECT hr.can_access(CAST(@company AS uuid),@permission)'
            : '''SELECT hr.can_access_branch(
                CAST(@company AS uuid),CAST(@branch AS uuid),@permission)'''),
        parameters: {
          'company': company,
          'branch': branch,
          'permission': permission,
        },
      );
      if (rows.single[0] == true) return;
    }
    throw const OperationDenied();
  }

  Future<Map<String, bool>> _capabilities(
    Session tx,
    String company,
    String? branch,
  ) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT EXISTS (SELECT 1 FROM hr.app_user u
            WHERE u.id=hr.actor_id() AND u.disabled_at IS NULL),
          CASE WHEN CAST(@branch AS uuid) IS NULL
            THEN hr.can_access(CAST(@company AS uuid),'training.read')
            ELSE hr.can_access_branch(CAST(@company AS uuid),
              CAST(@branch AS uuid),'training.read') END,
          CASE WHEN CAST(@branch AS uuid) IS NULL
            THEN hr.can_access(CAST(@company AS uuid),'training.manage')
            ELSE hr.can_access_branch(CAST(@company AS uuid),
              CAST(@branch AS uuid),'training.manage') END,
          CASE WHEN CAST(@branch AS uuid) IS NULL
            THEN hr.can_access(CAST(@company AS uuid),'training.review')
            ELSE hr.can_access_branch(CAST(@company AS uuid),
              CAST(@branch AS uuid),'training.review') END
      '''),
      parameters: {'company': company, 'branch': branch},
    );
    final row = rows.single;
    final active = row[0] == true;
    return {
      'can_read': active && row[1] == true,
      'can_manage': active && row[2] == true,
      'can_review': active && row[3] == true,
    };
  }

  Future<void> _actor(Session tx, String actor) async {
    await tx.execute(
      Sql.named("SELECT set_config('hr.actor_id',@actor,true)"),
      parameters: {'actor': actor},
    );
  }

  Future<void> _sessionEvent(
    Session tx,
    String company,
    String actor,
    String session,
    int version,
  ) async {
    await tx.execute(
      Sql.named('''
        INSERT INTO hr.training_event(company_id,session_id,actor_id,event_type,
          resource_version)
        VALUES(CAST(@company AS uuid),CAST(@session AS uuid),CAST(@actor AS uuid),
          'session_changed',@version)
      '''),
      parameters: {
        'company': company,
        'session': session,
        'actor': actor,
        'version': version,
      },
    );
  }
}

final class _SessionInstructorScope {
  const _SessionInstructorScope(this.branch);
  final String? branch;
}

final class _LockedSessionInstructorScope {
  const _LockedSessionInstructorScope(this.branch, this.version);
  final String? branch;
  final int version;
}
