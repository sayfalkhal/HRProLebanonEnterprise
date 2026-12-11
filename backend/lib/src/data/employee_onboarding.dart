import 'dart:convert';
import 'dart:math';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';

final class EmployeeOnboarding {
  EmployeeOnboarding(this.pool) : operations = IdempotentOperations(pool);

  static final _uuid = RegExp(
    r'^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$',
    caseSensitive: false,
  );

  final Pool<void> pool;
  final IdempotentOperations operations;

  Future<List<Map<String, dynamic>>> listTemplates({
    required String actor,
    required String company,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    final rows = await tx.execute(
      Sql.named('''
        SELECT id::text,version,name,branch_id::text,updated_at::text
        FROM hr.employee_onboarding_template
        WHERE company_id=CAST(@company AS uuid) AND status='active'
          AND ((branch_id IS NULL
                AND hr.can_access(CAST(@company AS uuid),'employee.read_sensitive'))
            OR (branch_id IS NOT NULL
                AND hr.can_access_branch(CAST(@company AS uuid),branch_id,
                  'employee.read_sensitive')))
        ORDER BY branch_id NULLS FIRST,name,id LIMIT 100
      '''),
      parameters: {'company': company},
    );
    final result = <Map<String, dynamic>>[];
    for (final row in rows) {
      result.add({
        'id': row[0] as String,
        'version': row[1] as int,
        'name': row[2] as String,
        'branch_id': row[3] as String?,
        'updated_at': row[4] as String,
        'steps': await _steps(tx, company, row[0] as String, row[1] as int),
      });
    }
    return result;
  });

  /// Lists active and completed onboarding records visible in the caller's
  /// company/branch scope. Cancelled legacy rows are deliberately omitted.
  Future<List<Map<String, dynamic>>> listOnboardings({
    required String actor,
    required String company,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    final rows = await tx.execute(
      Sql.named('''
        SELECT o.id::text,o.employee_id::text,e.employee_no,o.branch_id::text,
          o.template_id::text,o.template_version,o.status,o.version,
          o.expected_task_count,o.updated_at::text
        FROM hr.employee_onboarding o
        JOIN hr.employee e ON e.company_id=o.company_id AND e.id=o.employee_id
        WHERE o.company_id=CAST(@company AS uuid)
          AND o.status IN ('started','completed')
          AND ((o.branch_id IS NULL
                AND hr.can_access(CAST(@company AS uuid),'employee.manage')
                AND hr.can_access(CAST(@company AS uuid),'employee.read_sensitive'))
            OR (o.branch_id IS NOT NULL
                AND hr.can_access_branch(CAST(@company AS uuid),o.branch_id,
                  'employee.manage')
                AND hr.can_access_branch(CAST(@company AS uuid),o.branch_id,
                  'employee.read_sensitive')))
        ORDER BY o.updated_at DESC,o.id LIMIT 200
      '''),
      parameters: {'company': company},
    );
    final result = <Map<String, dynamic>>[];
    for (final row in rows) {
      final id = row[0] as String;
      result.add({
        'id': id,
        'employee_id': row[1],
        'employee_no': row[2],
        'branch_id': row[3],
        'template_id': row[4],
        'template_version': row[5],
        'status': row[6],
        'version': row[7],
        'expected_task_count': row[8],
        'updated_at': row[9],
        'tasks': await _onboardingTasks(tx, company, id),
      });
    }
    return result;
  });

  Future<Map<String, dynamic>> createTemplate({
    required String actor,
    required String company,
    required String operation,
    required String name,
    String? branchId,
    required List<Map<String, dynamic>> steps,
  }) {
    final normalizedName = _name(name);
    final normalizedBranch = _branch(branchId);
    final normalizedSteps = _stepsInput(steps);
    return operations.apply(
      actor: actor,
      company: company,
      operation: operation,
      permission: 'employee.manage',
      scopePermissions: const ['employee.manage', 'employee.read_sensitive'],
      resolveScopeBranches: (tx) => _branchScope(tx, company, normalizedBranch),
      canonicalInput: jsonEncode([
        'employee.onboarding_template.create',
        normalizedName,
        normalizedBranch,
        normalizedSteps,
      ]),
      mutate: (tx) async {
        final id = _uuidV4();
        final inserted = await tx.execute(
          Sql.named('''
            INSERT INTO hr.employee_onboarding_template(
              company_id,id,branch_id,name,status,version,created_by,updated_by)
            VALUES(CAST(@company AS uuid),CAST(@id AS uuid),
              CAST(@branch AS uuid),@name,'active',1,CAST(@actor AS uuid),
              CAST(@actor AS uuid))
            RETURNING version
          '''),
          parameters: {
            'company': company,
            'id': id,
            'branch': normalizedBranch,
            'name': normalizedName,
            'actor': actor,
          },
        );
        final version = inserted.single[0] as int;
        await _insertSteps(
          tx,
          actor: actor,
          company: company,
          template: id,
          version: version,
          steps: normalizedSteps,
        );
        await _audit(
          tx,
          actor: actor,
          company: company,
          action: 'employee.onboarding_template_created',
          resource: id,
          details: {'version': version, 'step_count': normalizedSteps.length},
        );
        return _template(tx, company, id);
      },
    );
  }

  Future<Map<String, dynamic>> updateTemplate({
    required String actor,
    required String company,
    required String templateId,
    required String operation,
    required int expectedVersion,
    required String name,
    String? branchId,
    required List<Map<String, dynamic>> steps,
  }) {
    final normalizedName = _name(name);
    final normalizedBranch = _branch(branchId);
    final normalizedSteps = _stepsInput(steps);
    return operations.apply(
      actor: actor,
      company: company,
      operation: operation,
      permission: 'employee.manage',
      scopePermissions: const ['employee.manage', 'employee.read_sensitive'],
      resolveScopeBranches: (tx) => _templateScope(tx, company, templateId),
      canonicalInput: jsonEncode([
        'employee.onboarding_template.update',
        templateId,
        expectedVersion,
        normalizedName,
        normalizedBranch,
        normalizedSteps,
      ]),
      mutate: (tx) async {
        final current = await tx.execute(
          Sql.named('''
            SELECT branch_id::text FROM hr.employee_onboarding_template
            WHERE company_id=CAST(@company AS uuid)
              AND id=CAST(@template AS uuid) AND status='active'
            FOR UPDATE
          '''),
          parameters: {'company': company, 'template': templateId},
        );
        if (current.isEmpty) throw const OperationConflict();
        final currentBranch = current.single[0] as String?;
        if (currentBranch != normalizedBranch) {
          throw const OperationConflict();
        }
        final updated = await tx.execute(
          Sql.named('''
            UPDATE hr.employee_onboarding_template
            SET name=@name,version=version+1,updated_by=CAST(@actor AS uuid),
              updated_at=now()
            WHERE company_id=CAST(@company AS uuid)
              AND id=CAST(@template AS uuid) AND version=@version
              AND status='active' AND version<2147483647
            RETURNING version
          '''),
          parameters: {
            'company': company,
            'template': templateId,
            'version': expectedVersion,
            'name': normalizedName,
            'actor': actor,
          },
        );
        if (updated.isEmpty) throw const OperationConflict();
        final version = updated.single[0] as int;
        await _insertSteps(
          tx,
          actor: actor,
          company: company,
          template: templateId,
          version: version,
          steps: normalizedSteps,
        );
        await _audit(
          tx,
          actor: actor,
          company: company,
          action: 'employee.onboarding_template_updated',
          resource: templateId,
          details: {'version': version, 'step_count': normalizedSteps.length},
        );
        return _template(tx, company, templateId);
      },
    );
  }

  Future<Map<String, dynamic>> archiveTemplate({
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
    scopePermissions: const ['employee.manage', 'employee.read_sensitive'],
    resolveScopeBranches: (tx) => _templateScope(tx, company, templateId),
    canonicalInput: jsonEncode([
      'employee.onboarding_template.archive',
      templateId,
      expectedVersion,
    ]),
    mutate: (tx) async {
      final rows = await tx.execute(
        Sql.named('''
          UPDATE hr.employee_onboarding_template
          SET status='archived',archived_at=now(),version=version+1,
            updated_by=CAST(@actor AS uuid),updated_at=now()
          WHERE company_id=CAST(@company AS uuid)
            AND id=CAST(@template AS uuid) AND status='active'
            AND version=@version AND version<2147483647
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
        action: 'employee.onboarding_template_archived',
        resource: templateId,
        details: {'version': version},
      );
      return {'id': templateId, 'version': version, 'archived': true};
    },
  );

  Future<Map<String, dynamic>> startForEmployee({
    required String actor,
    required String company,
    required String operation,
    required String employee,
    required String templateId,
    required int employeeVersion,
    required int templateVersion,
    required List<String> responsibleEmployeeIds,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    scopeEmployee: employee,
    scopePermissions: const ['employee.manage', 'employee.read_sensitive'],
    canonicalInput: jsonEncode([
      'employee.onboarding.start',
      employee,
      employeeVersion,
      templateId,
      templateVersion,
      responsibleEmployeeIds,
    ]),
    mutate: (tx) async {
      final targetRows = await tx.execute(
        Sql.named('''
          SELECT branch_id::text,status,version
          FROM hr.employee
          WHERE company_id=CAST(@company AS uuid)
            AND id=CAST(@employee AS uuid) AND archived_at IS NULL
          FOR UPDATE
        '''),
        parameters: {'company': company, 'employee': employee},
      );
      if (targetRows.isEmpty || targetRows.single[1] != 'active') {
        throw const OperationDenied();
      }
      if (targetRows.single[2] != employeeVersion) {
        throw const OperationConflict();
      }
      final targetBranch = targetRows.single[0] as String?;
      final templateRows = await tx.execute(
        Sql.named('''
          SELECT branch_id::text,name,version,status
          FROM hr.employee_onboarding_template
          WHERE company_id=CAST(@company AS uuid)
            AND id=CAST(@template AS uuid)
          FOR SHARE
        '''),
        parameters: {'company': company, 'template': templateId},
      );
      if (templateRows.isEmpty || templateRows.single[3] != 'active') {
        throw const OperationConflict();
      }
      final templateBranch = templateRows.single[0] as String?;
      if (templateRows.single[2] != templateVersion) {
        throw const OperationConflict();
      }
      if (templateBranch != null && templateBranch != targetBranch) {
        throw const OperationDenied();
      }
      final stepRows = await tx.execute(
        Sql.named('''
          SELECT id::text,position,title
          FROM hr.employee_onboarding_template_step
          WHERE company_id=CAST(@company AS uuid)
            AND template_id=CAST(@template AS uuid)
            AND template_version=@version
          ORDER BY position
        '''),
        parameters: {
          'company': company,
          'template': templateId,
          'version': templateVersion,
        },
      );
      if (stepRows.isEmpty || stepRows.length != responsibleEmployeeIds.length) {
        throw const FormatException('Responsible employee count must match the template.');
      }
      final normalizedAssignees = responsibleEmployeeIds
          .map((id) => _requiredUuid(id, 'assignee'))
          .toList(growable: false);
      final distinctAssignees = normalizedAssignees.toSet().toList();
      final assigneeRows = await tx.execute(
        Sql.named('''
          SELECT id::text FROM hr.employee
          WHERE company_id=CAST(@company AS uuid)
            AND id=ANY(CAST(@assignees AS uuid[]))
            AND status='active' AND archived_at IS NULL
            AND branch_id IS NOT DISTINCT FROM CAST(@branch AS uuid)
          FOR SHARE
        '''),
        parameters: {
          'company': company,
          'assignees': distinctAssignees,
          'branch': targetBranch,
        },
      );
      if (assigneeRows.length != distinctAssignees.length) {
        throw const OperationDenied();
      }
      final existing = await tx.execute(
        Sql.named('''
          SELECT id FROM hr.employee_onboarding
          WHERE company_id=CAST(@company AS uuid)
            AND employee_id=CAST(@employee AS uuid) AND status='started'
          LIMIT 1 FOR UPDATE
        '''),
        parameters: {'company': company, 'employee': employee},
      );
      if (existing.isNotEmpty) throw const OperationConflict();

      final onboardingId = _uuidV4();
      final inserted = await tx.execute(
        Sql.named('''
          INSERT INTO hr.employee_onboarding(
            company_id,id,branch_id,employee_id,template_id,template_version,
            expected_task_count,status,version,created_by)
          VALUES(CAST(@company AS uuid),CAST(@id AS uuid),CAST(@branch AS uuid),
            CAST(@employee AS uuid),CAST(@template AS uuid),@template_version,
            @expected_task_count,'started',1,CAST(@actor AS uuid))
          RETURNING version,status
        '''),
        parameters: {
          'company': company,
          'id': onboardingId,
          'branch': targetBranch,
          'employee': employee,
          'template': templateId,
          'template_version': templateVersion,
          'expected_task_count': stepRows.length,
          'actor': actor,
        },
      );
      final tasks = <Map<String, dynamic>>[];
      for (var index = 0; index < stepRows.length; index++) {
        final step = stepRows[index];
        final taskId = _uuidV4();
        final assignee = normalizedAssignees[index];
        await tx.execute(
          Sql.named('''
            INSERT INTO hr.employee_onboarding_task(
              company_id,onboarding_id,id,template_id,template_version,
              template_step_id,position,title,responsible_employee_id,status,
              version,created_by)
            VALUES(CAST(@company AS uuid),CAST(@onboarding AS uuid),CAST(@id AS uuid),
              CAST(@template AS uuid),@template_version,CAST(@step AS uuid),
              @position,@title,CAST(@assignee AS uuid),'pending',1,
              CAST(@actor AS uuid))
          '''),
          parameters: {
            'company': company,
            'onboarding': onboardingId,
            'id': taskId,
            'template': templateId,
            'template_version': templateVersion,
            'step': step[0],
            'position': step[1],
            'title': step[2],
            'assignee': assignee,
            'actor': actor,
          },
        );
        final task = {
          'id': taskId,
          'position': step[1],
          'title': step[2],
          'responsible_employee_id': assignee,
          'status': 'pending',
          'version': 1,
        };
        tasks.add(task);
      }
      await _audit(
        tx,
        actor: actor,
        company: company,
        action: 'employee.onboarding_started',
        resource: onboardingId,
        details: {
          'template_id': templateId,
          'template_version': templateVersion,
          'task_count': tasks.length,
        },
      );
      return {
        'id': onboardingId,
        'employee_id': employee,
        'template_id': templateId,
        'template_version': templateVersion,
        'version': inserted.single[0],
        'status': inserted.single[1],
        'tasks': tasks,
      };
    },
  );

  /// Moves a task along its only supported lifecycle:
  /// pending -> in_progress -> completed.
  ///
  /// The onboarding row is locked before the task row so a concurrent process
  /// completion cannot race an in-flight task transition. The database trigger
  /// appends the corresponding immutable status event in this transaction.
  Future<Map<String, dynamic>> transitionTask({
    required String actor,
    required String company,
    required String onboardingId,
    required String taskId,
    required String operation,
    required int expectedVersion,
    required String status,
  }) {
    final onboarding = _requiredUuid(onboardingId, 'onboarding');
    final task = _requiredUuid(taskId, 'task');
    if (expectedVersion < 1 ||
        (status != 'in_progress' && status != 'completed')) {
      throw const FormatException('Invalid onboarding task transition.');
    }
    return operations.apply(
      actor: actor,
      company: company,
      operation: operation,
      permission: 'employee.manage',
      scopePermissions: const ['employee.manage', 'employee.read_sensitive'],
      resolveScopeBranches: (tx) => _onboardingScope(tx, company, onboarding),
      canonicalInput: jsonEncode([
        'employee.onboarding_task.transition',
        onboarding,
        task,
        expectedVersion,
        status,
      ]),
      mutate: (tx) async {
        final parent = await tx.execute(
          Sql.named('''
            SELECT status,expected_task_count,version,updated_at::text
            FROM hr.employee_onboarding
            WHERE company_id=CAST(@company AS uuid)
              AND id=CAST(@onboarding AS uuid)
            FOR UPDATE
          '''),
          parameters: {'company': company, 'onboarding': onboarding},
        );
        if (parent.isEmpty || parent.single[0] != 'started') {
          throw const OperationConflict();
        }
        final taskRows = await tx.execute(
          Sql.named('''
            SELECT status,version FROM hr.employee_onboarding_task
            WHERE company_id=CAST(@company AS uuid)
              AND onboarding_id=CAST(@onboarding AS uuid)
              AND id=CAST(@task AS uuid)
            FOR UPDATE
          '''),
          parameters: {
            'company': company,
            'onboarding': onboarding,
            'task': task,
          },
        );
        if (taskRows.isEmpty) throw const OperationDenied();
        final currentStatus = taskRows.single[0] as String;
        final currentVersion = taskRows.single[1] as int;
        if (currentVersion != expectedVersion) {
          throw const OperationConflict();
        }
        final allowed = (currentStatus == 'pending' && status == 'in_progress') ||
            (currentStatus == 'in_progress' && status == 'completed');
        if (!allowed || currentVersion >= 2147483647) {
          throw const OperationConflict();
        }
        final updated = await tx.execute(
          Sql.named('''
            UPDATE hr.employee_onboarding_task
            SET status=@status,version=version+1,updated_at=now()
            WHERE company_id=CAST(@company AS uuid)
              AND onboarding_id=CAST(@onboarding AS uuid)
              AND id=CAST(@task AS uuid) AND version=@version
            RETURNING status,version,updated_at::text
          '''),
          parameters: {
            'company': company,
            'onboarding': onboarding,
            'task': task,
            'status': status,
            'version': expectedVersion,
          },
        );
        if (updated.isEmpty) throw const OperationConflict();
        return {
          'onboarding_id': onboarding,
          'task_id': task,
          'status': updated.single[0],
          'version': updated.single[1],
          'updated_at': updated.single[2],
        };
      },
    );
  }

  /// Explicitly completes an onboarding only after every expected task row is
  /// present and completed. Completion is never inferred from the last task.
  Future<Map<String, dynamic>> completeOnboarding({
    required String actor,
    required String company,
    required String onboardingId,
    required String operation,
    required int expectedVersion,
  }) {
    final onboarding = _requiredUuid(onboardingId, 'onboarding');
    if (expectedVersion < 1) {
      throw const FormatException('Invalid onboarding version.');
    }
    return operations.apply(
      actor: actor,
      company: company,
      operation: operation,
      permission: 'employee.manage',
      scopePermissions: const ['employee.manage', 'employee.read_sensitive'],
      resolveScopeBranches: (tx) => _onboardingScope(tx, company, onboarding),
      canonicalInput: jsonEncode([
        'employee.onboarding.complete',
        onboarding,
        expectedVersion,
      ]),
      mutate: (tx) async {
        final parent = await tx.execute(
          Sql.named('''
            SELECT status,expected_task_count,version
            FROM hr.employee_onboarding
            WHERE company_id=CAST(@company AS uuid)
              AND id=CAST(@onboarding AS uuid)
            FOR UPDATE
          '''),
          parameters: {'company': company, 'onboarding': onboarding},
        );
        if (parent.isEmpty || parent.single[0] != 'started') {
          throw const OperationConflict();
        }
        final currentVersion = parent.single[2] as int;
        if (currentVersion != expectedVersion || currentVersion >= 2147483647) {
          throw const OperationConflict();
        }
        final expectedCount = parent.single[1] as int;
        final taskCount = await tx.execute(
          Sql.named('''
            SELECT count(*)::bigint,
              count(*) FILTER (WHERE status='completed')::bigint
            FROM hr.employee_onboarding_task
            WHERE company_id=CAST(@company AS uuid)
              AND onboarding_id=CAST(@onboarding AS uuid)
          '''),
          parameters: {'company': company, 'onboarding': onboarding},
        );
        final actualCount = taskCount.single[0] as int;
        final completedCount = taskCount.single[1] as int;
        if (actualCount != expectedCount || completedCount != expectedCount) {
          throw const OperationConflict();
        }
        final updated = await tx.execute(
          Sql.named('''
            UPDATE hr.employee_onboarding
            SET status='completed',version=version+1,updated_at=now()
            WHERE company_id=CAST(@company AS uuid)
              AND id=CAST(@onboarding AS uuid) AND status='started'
              AND version=@version
            RETURNING status,version,updated_at::text
          '''),
          parameters: {
            'company': company,
            'onboarding': onboarding,
            'version': expectedVersion,
          },
        );
        if (updated.isEmpty) throw const OperationConflict();
        return {
          'id': onboarding,
          'status': updated.single[0],
          'version': updated.single[1],
          'updated_at': updated.single[2],
        };
      },
    );
  }

  Future<Map<String, dynamic>> _template(
    Session tx,
    String company,
    String templateId,
  ) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT id::text,version,name,branch_id::text,updated_at::text
        FROM hr.employee_onboarding_template
        WHERE company_id=CAST(@company AS uuid)
          AND id=CAST(@template AS uuid) AND status='active'
      '''),
      parameters: {'company': company, 'template': templateId},
    );
    if (rows.isEmpty) throw const OperationConflict();
    final row = rows.single;
    return {
      'id': row[0],
      'version': row[1],
      'name': row[2],
      'branch_id': row[3],
      'updated_at': row[4],
      'steps': await _steps(tx, company, templateId, row[1] as int),
    };
  }

  Future<List<Map<String, dynamic>>> _steps(
    Session tx,
    String company,
    String template,
    int version,
  ) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT id::text,position,title
        FROM hr.employee_onboarding_template_step
        WHERE company_id=CAST(@company AS uuid)
          AND template_id=CAST(@template AS uuid) AND template_version=@version
        ORDER BY position
      '''),
      parameters: {'company': company, 'template': template, 'version': version},
    );
    return [
      for (final row in rows)
        {'id': row[0], 'position': row[1], 'title': row[2]},
    ];
  }

  Future<List<Map<String, dynamic>>> _onboardingTasks(
    Session tx,
    String company,
    String onboarding,
  ) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT id::text,position,title,responsible_employee_id::text,
          status,version,updated_at::text
        FROM hr.employee_onboarding_task
        WHERE company_id=CAST(@company AS uuid)
          AND onboarding_id=CAST(@onboarding AS uuid)
        ORDER BY position,id
      '''),
      parameters: {'company': company, 'onboarding': onboarding},
    );
    return [
      for (final row in rows)
        {
          'id': row[0],
          'position': row[1],
          'title': row[2],
          'responsible_employee_id': row[3],
          'status': row[4],
          'version': row[5],
          'updated_at': row[6],
        },
    ];
  }

  Future<void> _insertSteps(
    Session tx, {
    required String actor,
    required String company,
    required String template,
    required int version,
    required List<String> steps,
  }) async {
    for (var index = 0; index < steps.length; index++) {
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.employee_onboarding_template_step(
            company_id,template_id,template_version,id,position,title,created_by)
          VALUES(CAST(@company AS uuid),CAST(@template AS uuid),@version,
            CAST(@id AS uuid),@position,@title,CAST(@actor AS uuid))
        '''),
        parameters: {
          'company': company,
          'template': template,
          'version': version,
          'id': _uuidV4(),
          'position': index + 1,
          'title': steps[index],
          'actor': actor,
        },
      );
    }
  }

  Future<List<String>?> _branchScope(
    Session tx,
    String company,
    String? branch,
  ) async {
    if (branch == null) return null;
    final rows = await tx.execute(
      Sql.named('''
        SELECT archived_at IS NULL FROM hr.branch
        WHERE company_id=CAST(@company AS uuid) AND id=CAST(@branch AS uuid)
      '''),
      parameters: {'company': company, 'branch': branch},
    );
    if (rows.isEmpty || rows.single[0] != true) throw const OperationDenied();
    return [branch];
  }

  Future<List<String>?> _templateScope(
    Session tx,
    String company,
    String template,
  ) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT branch_id::text FROM hr.employee_onboarding_template
        WHERE company_id=CAST(@company AS uuid)
          AND id=CAST(@template AS uuid) AND status='active'
        FOR SHARE
      '''),
      parameters: {'company': company, 'template': template},
    );
    if (rows.isEmpty) throw const OperationDenied();
    final branch = rows.single[0] as String?;
    return branch == null ? null : [branch];
  }

  Future<List<String>?> _onboardingScope(
    Session tx,
    String company,
    String onboarding,
  ) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT branch_id::text FROM hr.employee_onboarding
        WHERE company_id=CAST(@company AS uuid)
          AND id=CAST(@onboarding AS uuid)
      '''),
      parameters: {'company': company, 'onboarding': onboarding},
    );
    if (rows.isEmpty) throw const OperationDenied();
    final branch = rows.single[0] as String?;
    return branch == null ? null : [branch];
  }

  Future<void> _audit(
    Session tx, {
    required String actor,
    required String company,
    required String action,
    required String resource,
    required Map<String, dynamic> details,
  }) async {
    await tx.execute(
      Sql.named('''
        INSERT INTO hr.audit_event(company_id,user_id,action,resource_id,details)
        VALUES(CAST(@company AS uuid),CAST(@actor AS uuid),@action,
          CAST(@resource AS uuid),CAST(@details AS jsonb))
      '''),
      parameters: {
        'company': company,
        'actor': actor,
        'action': action,
        'resource': resource,
        'details': jsonEncode(details),
      },
    );
  }

  Future<void> _actor(Session tx, String actor) async {
    await tx.execute(
      Sql.named("SELECT set_config('hr.actor_id',@actor,true)"),
      parameters: {'actor': actor},
    );
  }

  String _name(String value) {
    final name = value.trim();
    if (name.isEmpty || name.length > 120 || name.contains('\u0000')) {
      throw const FormatException('Invalid onboarding template name.');
    }
    return name;
  }

  String? _branch(String? value) {
    if (value == null || value.trim().isEmpty) return null;
    return _requiredUuid(value, 'branch');
  }

  List<String> _stepsInput(List<Map<String, dynamic>> values) {
    if (values.isEmpty || values.length > 100) {
      throw const FormatException('An onboarding template needs 1 to 100 tasks.');
    }
    return [
      for (final step in values)
        if (step.keys.toSet().difference({'title'}).isEmpty &&
            step['title'] is String &&
            (step['title'] as String).trim().isNotEmpty &&
            (step['title'] as String).trim().length <= 200 &&
            !(step['title'] as String).contains('\u0000'))
          (step['title'] as String).trim()
        else
          throw const FormatException('Invalid onboarding task title.'),
    ];
  }

  String _requiredUuid(String value, String field) {
    final normalized = value.trim().toLowerCase();
    if (!_uuid.hasMatch(normalized)) {
      throw FormatException('Invalid onboarding $field id.');
    }
    return normalized;
  }

  String _uuidV4() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final value = bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
    return '${value.substring(0, 8)}-${value.substring(8, 12)}-'
        '${value.substring(12, 16)}-${value.substring(16, 20)}-'
        '${value.substring(20)}';
  }
}
