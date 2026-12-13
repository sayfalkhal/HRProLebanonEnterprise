import 'dart:convert';
import 'dart:math';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import '../security/field_cipher.dart';

final class EmployeePerformanceCycles {
  EmployeePerformanceCycles(this.pool, this.cipher)
    : operations = IdempotentOperations(pool);

  final Pool<void> pool;
  final FieldCipher cipher;
  final IdempotentOperations operations;

  Future<Map<String, dynamic>> list({
    required String actor,
    required String company,
    required String? branch,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    final access = await _scopeAccess(tx, company, branch);
    if (!access.$1) throw const OperationDenied();
    final rows = await tx.execute(
      Sql.named('''
        SELECT id::text,branch_id::text,title_ciphertext,period_start::text,
          period_end::text,status,version
        FROM hr.employee_performance_cycle
        WHERE company_id=CAST(@company AS uuid)
          AND branch_id IS NOT DISTINCT FROM CAST(@branch AS uuid)
        ORDER BY period_start DESC,id
      '''),
      parameters: {'company': company, 'branch': branch},
    );
    return {
      'cycles': [
        for (final row in rows)
          {
            'id': row[0],
            'branch_id': row[1],
            'title': await _decryptTitle(
              row[2] as List<int>, company, row[0] as String),
            'period_start': row[3],
            'period_end': row[4],
            'status': row[5],
            'version': row[6],
          },
      ],
      'capabilities': {'can_read': access.$1, 'can_manage': access.$2},
    };
  });

  Future<Map<String, dynamic>> detail({
    required String actor,
    required String company,
    required String cycle,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    final rows = await tx.execute(
      Sql.named('''
        SELECT id::text,branch_id::text,title_ciphertext,period_start::text,
          period_end::text,status,version,created_by::text,created_at::text
        FROM hr.employee_performance_cycle
        WHERE company_id=CAST(@company AS uuid) AND id=CAST(@cycle AS uuid)
        FOR SHARE
      '''),
      parameters: {'company': company, 'cycle': cycle},
    );
    if (rows.isEmpty) throw const OperationDenied();
    final row = rows.single;
    final branch = row[1] as String?;
    final access = await _scopeAccess(tx, company, branch);
    // This response contains employee and reviewer identifiers. Require both
    // the exact-scope sensitive read and manage grants before returning them.
    if (!access.$1 || !access.$2) throw const OperationDenied();
    final subjects = await tx.execute(
      Sql.named('''
        SELECT id::text,employee_id::text,branch_id_at_assignment::text,
          to_json(reviewer_user_ids)::text,assignment_version,assigned_by::text,
          assigned_at::text
        FROM hr.employee_performance_cycle_subject
        WHERE company_id=CAST(@company AS uuid) AND cycle_id=CAST(@cycle AS uuid)
        ORDER BY assigned_at,id
      '''),
      parameters: {'company': company, 'cycle': cycle},
    );
    final events = await tx.execute(
      Sql.named('''
        SELECT version,action,subject_id::text,actor_id::text,recorded_at::text
        FROM hr.employee_performance_cycle_event
        WHERE company_id=CAST(@company AS uuid) AND cycle_id=CAST(@cycle AS uuid)
        ORDER BY version
      '''),
      parameters: {'company': company, 'cycle': cycle},
    );
    return {
      'cycle': {
        'id': row[0],
        'branch_id': branch,
        'title': await _decryptTitle(
          row[2] as List<int>, company, row[0] as String),
        'period_start': row[3],
        'period_end': row[4],
        'status': row[5],
        'version': row[6],
        'created_by': row[7],
        'created_at': row[8],
      },
      'subjects': [
        for (final subject in subjects)
          {
            'id': subject[0],
            'employee_id': subject[1],
            'branch_id_at_assignment': subject[2],
            'reviewer_user_ids': jsonDecode(subject[3] as String),
            'assignment_version': subject[4],
            'assigned_by': subject[5],
            'assigned_at': subject[6],
          },
      ],
      'events': [
        for (final event in events)
          {
            'version': event[0],
            'action': event[1],
            'subject_id': event[2],
            'actor_id': event[3],
            'recorded_at': event[4],
          },
      ],
    };
  });

  Future<Map<String, dynamic>> create({
    required String actor,
    required String company,
    required String operation,
    required String? branch,
    required String title,
    required String periodStart,
    required String periodEnd,
  }) {
    final id = _uuidV4();
    return operations.apply(
      actor: actor,
      company: company,
      operation: operation,
      permission: 'employee.manage',
      scopePermissions: const ['employee.manage', 'employee.read_sensitive'],
      scopeBranches: branch == null ? null : [branch],
      requireActiveBranches: true,
      canonicalInput: jsonEncode([
        'employee.performance_cycle.create',
        branch,
        cipher.fingerprint(title),
        periodStart,
        periodEnd,
      ]),
      mutate: (tx) async {
        final rows = await tx.execute(
          Sql.named('''
            INSERT INTO hr.employee_performance_cycle(
              id,company_id,branch_id,title_ciphertext,period_start,period_end,status,version,
              created_by,updated_by)
            VALUES(CAST(@id AS uuid),CAST(@company AS uuid),CAST(@branch AS uuid),
              @title_ciphertext,CAST(@starts AS date),CAST(@ends AS date),'draft',1,
              CAST(@actor AS uuid),CAST(@actor AS uuid))
            RETURNING id::text,branch_id::text,status,version
          '''),
          parameters: {
            'id': id,
            'company': company,
            'branch': branch,
            'title_ciphertext': await cipher.encryptContext(
              {'value': title},
              company: company,
              context: 'employee-performance-cycle:$id',
            ),
            'starts': periodStart,
            'ends': periodEnd,
            'actor': actor,
          },
        );
        await _event(
          tx,
          company: company,
          cycle: id,
          branch: branch,
          version: 1,
          action: 'created',
          actor: actor,
          operation: operation,
        );
        final row = rows.single;
        return {'cycle': {'id': row[0], 'status': row[2], 'version': row[3]}};
      },
    );
  }

  Future<Map<String, dynamic>> assignSubject({
    required String actor,
    required String company,
    required String cycle,
    required int expectedVersion,
    required String operation,
    required String employee,
    required List<String> reviewerUserIds,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    scopePermissions: const ['employee.manage', 'employee.read_sensitive'],
    resolveScopeBranches: (tx) async {
      final rows = await tx.execute(
        Sql.named('''
          SELECT branch_id::text FROM hr.employee_performance_cycle
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@cycle AS uuid)
        '''),
        parameters: {'company': company, 'cycle': cycle},
      );
      if (rows.isEmpty) return null;
      final branch = rows.single[0] as String?;
      return branch == null ? null : [branch];
    },
    requireActiveBranches: true,
    canonicalInput: jsonEncode([
      'employee.performance_cycle.subject.assign',
      cycle,
      expectedVersion,
      employee,
      reviewerUserIds,
    ]),
    mutate: (tx) async {
      // Lock order is cycle first, then employee. Transfer locks only employee;
      // this lets the assignment observe and snapshot either the pre-transfer
      // branch (before transfer commits) or the post-transfer branch.
      final cycleRows = await tx.execute(
        Sql.named('''
          SELECT branch_id::text,status,version FROM hr.employee_performance_cycle
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@cycle AS uuid)
          FOR UPDATE
        '''),
        parameters: {'company': company, 'cycle': cycle},
      );
      if (cycleRows.isEmpty) throw const OperationDenied();
      final cycleRow = cycleRows.single;
      final branch = cycleRow[0] as String?;
      final version = cycleRow[2] as int;
      if (cycleRow[1] != 'draft' || version != expectedVersion) {
        throw const OperationConflict();
      }
      final employees = await tx.execute(
        Sql.named('''
          SELECT branch_id::text FROM hr.employee
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@employee AS uuid)
            AND archived_at IS NULL
          FOR UPDATE
        '''),
        parameters: {'company': company, 'employee': employee},
      );
      if (employees.isEmpty) throw const OperationConflict();
      final employeeBranch = employees.single[0] as String?;
      if (branch != null && employeeBranch != branch) {
        throw const OperationConflict();
      }
      final nextVersion = version + 1;
      await tx.execute(
        Sql.named('''
          UPDATE hr.employee_performance_cycle
            SET version=@next,updated_by=CAST(@actor AS uuid)
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@cycle AS uuid)
        '''),
        parameters: {
          'next': nextVersion,
          'actor': actor,
          'company': company,
          'cycle': cycle,
        },
      );
      final subjectId = _uuidV4();
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.employee_performance_cycle_subject(
            id,company_id,cycle_id,scope_branch_id,employee_id,
            branch_id_at_assignment,reviewer_user_ids,assignment_version,assigned_by)
          VALUES(CAST(@id AS uuid),CAST(@company AS uuid),CAST(@cycle AS uuid),
            CAST(@scope_branch AS uuid),CAST(@employee AS uuid),CAST(@employee_branch AS uuid),
            CAST(@reviewers AS uuid[]),@version,CAST(@actor AS uuid))
        '''),
        parameters: {
          'id': subjectId,
          'company': company,
          'cycle': cycle,
          'scope_branch': branch,
          'employee': employee,
          'employee_branch': employeeBranch,
          'reviewers': reviewerUserIds,
          'version': nextVersion,
          'actor': actor,
        },
      );
      await _event(
        tx,
        company: company,
        cycle: cycle,
        branch: branch,
        version: nextVersion,
        action: 'subject_assigned',
        subject: subjectId,
        actor: actor,
        operation: operation,
      );
      return {
        'subject': {'id': subjectId, 'assignment_version': nextVersion},
        'cycle_version': nextVersion,
      };
    },
  );

  Future<Map<String, dynamic>> transition({
    required String actor,
    required String company,
    required String cycle,
    required int expectedVersion,
    required String operation,
    required String action,
  }) {
    if (action != 'open' && action != 'close') {
      throw ArgumentError.value(action, 'action');
    }
    return operations.apply(
      actor: actor,
      company: company,
      operation: operation,
      permission: 'employee.manage',
      scopePermissions: const ['employee.manage', 'employee.read_sensitive'],
      resolveScopeBranches: (tx) async {
        final rows = await tx.execute(
          Sql.named('''
            SELECT branch_id::text FROM hr.employee_performance_cycle
            WHERE company_id=CAST(@company AS uuid) AND id=CAST(@cycle AS uuid)
          '''),
          parameters: {'company': company, 'cycle': cycle},
        );
        if (rows.isEmpty) return null;
        final branch = rows.single[0] as String?;
        return branch == null ? null : [branch];
      },
      requireActiveBranches: true,
      canonicalInput: jsonEncode([
        'employee.performance_cycle.$action',
        cycle,
        expectedVersion,
      ]),
      mutate: (tx) async {
        final rows = await tx.execute(
          Sql.named('''
            SELECT branch_id::text,status,version FROM hr.employee_performance_cycle
            WHERE company_id=CAST(@company AS uuid) AND id=CAST(@cycle AS uuid)
            FOR UPDATE
          '''),
          parameters: {'company': company, 'cycle': cycle},
        );
        if (rows.isEmpty) throw const OperationDenied();
        final row = rows.single;
        final branch = row[0] as String?;
        final currentStatus = row[1] as String;
        final version = row[2] as int;
        final nextStatus = action == 'open' ? 'open' : 'closed';
        final valid = action == 'open'
            ? currentStatus == 'draft'
            : currentStatus == 'open';
        if (!valid || version != expectedVersion) {
          throw const OperationConflict();
        }
        final nextVersion = version + 1;
        await tx.execute(
          Sql.named('''
            UPDATE hr.employee_performance_cycle
            SET status=@status,version=@next,updated_by=CAST(@actor AS uuid)
            WHERE company_id=CAST(@company AS uuid) AND id=CAST(@cycle AS uuid)
          '''),
          parameters: {
            'status': nextStatus,
            'next': nextVersion,
            'actor': actor,
            'company': company,
            'cycle': cycle,
          },
        );
        await _event(
          tx,
          company: company,
          cycle: cycle,
          branch: branch,
          version: nextVersion,
          action: action == 'open' ? 'opened' : 'closed',
          actor: actor,
          operation: operation,
        );
        return {'cycle': {'id': cycle, 'status': nextStatus, 'version': nextVersion}};
      },
    );
  }

  Future<(bool, bool)> _scopeAccess(Session tx, String company, String? branch) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT
          CASE WHEN CAST(@branch AS uuid) IS NULL
            THEN hr.can_access(CAST(@company AS uuid),'employee.read_sensitive')
            ELSE hr.can_access_branch(CAST(@company AS uuid),CAST(@branch AS uuid),
              'employee.read_sensitive') END,
          CASE WHEN CAST(@branch AS uuid) IS NULL
            THEN hr.can_access(CAST(@company AS uuid),'employee.manage')
              AND hr.can_access(CAST(@company AS uuid),'employee.read_sensitive')
            ELSE hr.can_access_branch(CAST(@company AS uuid),CAST(@branch AS uuid),
              'employee.manage')
              AND hr.can_access_branch(CAST(@company AS uuid),CAST(@branch AS uuid),
                'employee.read_sensitive') END
      '''),
      parameters: {'company': company, 'branch': branch},
    );
    return (rows.single[0] == true, rows.single[1] == true);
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
    required String cycle,
    required String? branch,
    required int version,
    required String action,
    String? subject,
    required String actor,
    required String operation,
  }) async {
    await tx.execute(
      Sql.named('''
        INSERT INTO hr.employee_performance_cycle_event(
          company_id,cycle_id,scope_branch_id,version,action,subject_id,
          actor_id,operation_id)
        VALUES(CAST(@company AS uuid),CAST(@cycle AS uuid),CAST(@branch AS uuid),
          @version,@action,CAST(@subject AS uuid),CAST(@actor AS uuid),
          CAST(@operation AS uuid))
      '''),
      parameters: {
        'company': company,
        'cycle': cycle,
        'branch': branch,
        'version': version,
        'action': action,
        'subject': subject,
        'actor': actor,
        'operation': operation,
      },
    );
  }

  Future<String> _decryptTitle(
    List<int> encrypted, String company, String cycle,
  ) async {
    final fields = await cipher.decryptContext(
      encrypted,
      company: company,
      context: 'employee-performance-cycle:$cycle',
    );
    final title = fields['value'];
    if (title is! String) {
      throw const FormatException('Invalid encrypted performance cycle title.');
    }
    return title;
  }

  String _uuidV4() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final value = bytes.map((item) => item.toRadixString(16).padLeft(2, '0')).join();
    return '${value.substring(0, 8)}-${value.substring(8, 12)}-'
        '${value.substring(12, 16)}-${value.substring(16, 20)}-'
        '${value.substring(20)}';
  }
}
