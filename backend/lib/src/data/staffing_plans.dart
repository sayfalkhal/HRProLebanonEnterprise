import 'dart:convert';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';

final class StaffingPlans {
  static const _maxVersion = 2147483647;
  StaffingPlans(this.pool) : operations = IdempotentOperations(pool);

  final Pool<void> pool;
  final IdempotentOperations operations;

  Future<Map<String, dynamic>> list({
    required String actor,
    required String company,
    String? periodStart,
    String? periodEnd,
    String? status,
    int limit = 100,
    int offset = 0,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    final access = await tx.execute(
      Sql.named('''
        SELECT hr.can_access(CAST(@company AS uuid),'staffing_plan.read')
          OR hr.can_access(CAST(@company AS uuid),'staffing_plan.manage')
          OR hr.staffing_plan_any_department_access(
            CAST(@company AS uuid),'staffing_plan.read')
      '''),
      parameters: {'company': company},
    );
    if (access.single[0] != true) throw const OperationDenied();
    final rows = await tx.execute(
      Sql.named('''
        SELECT p.id::text,p.company_id::text,p.period_start::text,
          p.period_end::text,p.status,p.version,p.created_at::text,
          p.updated_at::text,
          (SELECT count(*)::int FROM hr.staffing_plan_line l
            WHERE l.company_id=p.company_id AND l.plan_id=p.id
              AND hr.staffing_plan_department_access(
                p.company_id,l.department_id,'staffing_plan.read')),
          (SELECT COALESCE(sum(l.planned_headcount),0)::bigint
            FROM hr.staffing_plan_line l
            WHERE l.company_id=p.company_id AND l.plan_id=p.id
              AND hr.staffing_plan_department_access(
                p.company_id,l.department_id,'staffing_plan.read')),
          (SELECT COALESCE(json_agg(json_build_object(
              'currency', totals.budget_currency, 'amount', totals.amount
            ) ORDER BY totals.budget_currency),'[]'::json)
            FROM (
              SELECT l.budget_currency,sum(l.budget_amount)::text AS amount
              FROM hr.staffing_plan_line l
              WHERE l.company_id=p.company_id AND l.plan_id=p.id
                AND hr.staffing_plan_department_access(
                  p.company_id,l.department_id,'staffing_plan.read')
              GROUP BY l.budget_currency
            ) totals)
        FROM hr.staffing_plan p
        WHERE p.company_id=CAST(@company AS uuid)
          AND (@period_start IS NULL OR p.period_end>=CAST(@period_start AS date))
          AND (@period_end IS NULL OR p.period_start<=CAST(@period_end AS date))
          AND (@status IS NULL OR p.status=@status)
          AND (
            hr.can_access(p.company_id,'staffing_plan.read')
            OR hr.can_access(p.company_id,'staffing_plan.manage')
            OR hr.staffing_plan_plan_access(
              p.company_id,p.id,'staffing_plan.read')
          )
        ORDER BY p.period_start DESC,p.id
        LIMIT @limit OFFSET @offset
      '''),
      parameters: {
        'company': company,
        'period_start': periodStart,
        'period_end': periodEnd,
        'status': status,
        'limit': limit,
        'offset': offset,
      },
    );
    final canCreate = await _companyAccess(
      tx,
      company,
      'staffing_plan.manage',
    );
    return {
      'staffing_plans': [
        for (final row in rows)
          {
            'id': row[0],
            'company_id': row[1],
            'period_start': row[2],
            'period_end': row[3],
            'status': row[4],
            'version': row[5],
            'created_at': row[6],
            'updated_at': row[7],
            'line_count': row[8],
            'planned_headcount': (row[9] as num).toInt(),
            'budgets_by_currency': _jsonList(row[10]),
          },
      ],
      'capabilities': {'can_create': canCreate},
      'limit': limit,
      'offset': offset,
    };
  });

  Future<Map<String, dynamic>> detail({
    required String actor,
    required String company,
    required String plan,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    return _detail(tx, company: company, plan: plan);
  });

  Future<Map<String, dynamic>> create({
    required String actor,
    required String company,
    required String operation,
    required Map<String, String> fields,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'staffing_plan.manage',
    canonicalInput: jsonEncode(['staffing_plan.create', fields]),
    mutate: (tx) async {
      final rows = await tx.execute(
        Sql.named('''
          INSERT INTO hr.staffing_plan(
            company_id,period_start,period_end,status,version,created_by,updated_by)
          VALUES(CAST(@company AS uuid),CAST(@period_start AS date),
            CAST(@period_end AS date),'draft',1,CAST(@actor AS uuid),CAST(@actor AS uuid))
          RETURNING id::text
        '''),
        parameters: {'company': company, 'actor': actor, ...fields},
      );
      final plan = rows.single[0] as String;
      await _audit(
        tx,
        actor: actor,
        company: company,
        plan: plan,
        action: 'staffing_plan.create',
        version: 1,
        details: fields,
      );
      return {'staffing_plan_id': plan, 'version': 1};
    },
  );

  Future<Map<String, dynamic>> changePeriod({
    required String actor,
    required String company,
    required String plan,
    required String operation,
    required int version,
    required Map<String, String> fields,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'staffing_plan.manage',
    scopePermissions: const ['staffing_plan.manage'],
    resolveScopeBranches: (tx) async {
      await _resolvePlanVersion(
        tx,
        company: company,
        plan: plan,
        version: version,
      );
      return _planScope(tx, company: company, plan: plan);
    },
    canonicalInput: jsonEncode([
      'staffing_plan.change_period', plan, version, fields,
    ]),
    mutate: (tx) async {
      final current = await _lockPlan(tx, company: company, plan: plan);
      _requireDraftVersion(current, version);
      final rows = await tx.execute(
        Sql.named('''
          UPDATE hr.staffing_plan
          SET period_start=CAST(@period_start AS date),
              period_end=CAST(@period_end AS date),
              version=version+1,updated_by=CAST(@actor AS uuid),updated_at=now()
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@plan AS uuid)
            AND version=@version AND status='draft'
          RETURNING version
        '''),
        parameters: {
          'company': company,
          'plan': plan,
          'version': version,
          'actor': actor,
          ...fields,
        },
      );
      if (rows.isEmpty) throw const OperationConflict();
      final nextVersion = rows.single[0] as int;
      await _audit(
        tx,
        actor: actor,
        company: company,
        plan: plan,
        action: 'staffing_plan.period_changed',
        version: nextVersion,
        details: fields,
      );
      return {'staffing_plan_id': plan, 'version': nextVersion};
    },
  );

  Future<Map<String, dynamic>> createLine({
    required String actor,
    required String company,
    required String plan,
    required String operation,
    required int version,
    required Map<String, dynamic> fields,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'staffing_plan.manage',
    scopePermissions: const ['staffing_plan.manage'],
    resolveScopeBranches: (tx) async {
      await _resolvePlanVersion(
        tx,
        company: company,
        plan: plan,
        version: version,
      );
      return _departmentScope(
        tx,
        company: company,
        department: fields['department_id'] as String,
      );
    },
    canonicalInput: jsonEncode([
      'staffing_plan.line.create', plan, version, fields,
    ]),
    mutate: (tx) async {
      final current = await _lockPlan(tx, company: company, plan: plan);
      _requireDraftVersion(current, version);
      final rows = await tx.execute(
        Sql.named('''
          INSERT INTO hr.staffing_plan_line(
            company_id,plan_id,department_id,job_title_id,planned_headcount,
            budget_amount,budget_currency,need_note,version,created_by,updated_by)
          VALUES(CAST(@company AS uuid),CAST(@plan AS uuid),
            CAST(@department_id AS uuid),CAST(@job_title_id AS uuid),
            @planned_headcount,CAST(@budget_amount AS numeric),@budget_currency,
            @need_note,1,CAST(@actor AS uuid),CAST(@actor AS uuid))
          RETURNING id::text
        '''),
        parameters: {
          'company': company,
          'plan': plan,
          'actor': actor,
          ...fields,
        },
      );
      final line = rows.single[0] as String;
      final nextVersion = await _advancePlan(
        tx,
        actor: actor,
        company: company,
        plan: plan,
        version: version,
      );
      await _audit(
        tx,
        actor: actor,
        company: company,
        plan: plan,
        action: 'staffing_plan.line_created',
        version: nextVersion,
        details: {'line_id': line, ...fields},
      );
      return {
        'staffing_plan_id': plan,
        'version': nextVersion,
        'line': {
          'id': line,
          ...fields,
          'version': 1,
        },
      };
    },
  );

  Future<Map<String, dynamic>> changeLine({
    required String actor,
    required String company,
    required String plan,
    required String line,
    required String operation,
    required int version,
    required Map<String, dynamic> fields,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'staffing_plan.manage',
    scopePermissions: const ['staffing_plan.manage'],
    resolveScopeBranches: (tx) async {
      await _resolvePlanVersion(
        tx,
        company: company,
        plan: plan,
        version: version,
      );
      final rows = await tx.execute(
        Sql.named('''
          SELECT department_id::text
          FROM hr.staffing_plan_line
          WHERE company_id=CAST(@company AS uuid)
            AND plan_id=CAST(@plan AS uuid) AND id=CAST(@line AS uuid)
        '''),
        parameters: {'company': company, 'plan': plan, 'line': line},
      );
      if (rows.isEmpty) throw const OperationDenied();
      final department = rows.single[0] as String;
      if (department != fields['department_id']) {
        throw const FormatException('Department cannot be changed.');
      }
      return _departmentScope(tx, company: company, department: department);
    },
    canonicalInput: jsonEncode([
      'staffing_plan.line.change', plan, line, version, fields,
    ]),
    mutate: (tx) async {
      final current = await _lockPlan(tx, company: company, plan: plan);
      _requireDraftVersion(current, version);
      final previous = await tx.execute(
        Sql.named('''
          SELECT department_id::text,version
          FROM hr.staffing_plan_line
          WHERE company_id=CAST(@company AS uuid)
            AND plan_id=CAST(@plan AS uuid) AND id=CAST(@line AS uuid)
          FOR UPDATE
        '''),
        parameters: {'company': company, 'plan': plan, 'line': line},
      );
      if (previous.isEmpty) throw const OperationDenied();
      if ((previous.single[1] as int) >= _maxVersion) {
        throw const OperationConflict();
      }
      if (previous.single[0] != fields['department_id']) {
        throw const FormatException('Department cannot be changed.');
      }
      final rows = await tx.execute(
        Sql.named('''
          UPDATE hr.staffing_plan_line
          SET job_title_id=CAST(@job_title_id AS uuid),
              planned_headcount=@planned_headcount,
              budget_amount=CAST(@budget_amount AS numeric),
              budget_currency=@budget_currency,need_note=@need_note,
              version=version+1,updated_by=CAST(@actor AS uuid),updated_at=now()
          WHERE company_id=CAST(@company AS uuid)
            AND plan_id=CAST(@plan AS uuid) AND id=CAST(@line AS uuid)
          RETURNING version
        '''),
        parameters: {
          'company': company,
          'plan': plan,
          'line': line,
          'actor': actor,
          ...fields,
        },
      );
      if (rows.isEmpty) throw const OperationConflict();
      final nextVersion = await _advancePlan(
        tx,
        actor: actor,
        company: company,
        plan: plan,
        version: version,
      );
      await _audit(
        tx,
        actor: actor,
        company: company,
        plan: plan,
        action: 'staffing_plan.line_changed',
        version: nextVersion,
        details: {'line_id': line, ...fields},
      );
      return {
        'staffing_plan_id': plan,
        'version': nextVersion,
        'line': {
          'id': line,
          ...fields,
          'version': rows.single[0],
        },
      };
    },
  );

  Future<Map<String, dynamic>> archive({
    required String actor,
    required String company,
    required String plan,
    required String operation,
    required int version,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'staffing_plan.manage',
    scopePermissions: const ['staffing_plan.manage'],
    resolveScopeBranches: (tx) async {
      await _resolvePlanVersion(
        tx,
        company: company,
        plan: plan,
        version: version,
      );
      return _planScope(tx, company: company, plan: plan);
    },
    canonicalInput: jsonEncode(['staffing_plan.archive', plan, version]),
    mutate: (tx) async {
      final current = await _lockPlan(tx, company: company, plan: plan);
      _requireDraftVersion(current, version);
      final rows = await tx.execute(
        Sql.named('''
          UPDATE hr.staffing_plan
          SET status='archived',archived_at=now(),version=version+1,
              updated_by=CAST(@actor AS uuid),updated_at=now()
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@plan AS uuid)
            AND version=@version AND status='draft'
          RETURNING version
        '''),
        parameters: {
          'company': company,
          'plan': plan,
          'version': version,
          'actor': actor,
        },
      );
      if (rows.isEmpty) throw const OperationConflict();
      final nextVersion = rows.single[0] as int;
      await _audit(
        tx,
        actor: actor,
        company: company,
        plan: plan,
        action: 'staffing_plan.archived',
        version: nextVersion,
        details: const {},
      );
      return {
        'staffing_plan_id': plan,
        'version': nextVersion,
        'status': 'archived',
      };
    },
  );

  Future<Map<String, dynamic>> _detail(
    Session tx, {
    required String company,
    required String plan,
  }) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT p.id::text,p.company_id::text,p.period_start::text,
          p.period_end::text,p.status,p.version,p.created_at::text,
          p.updated_at::text,
          hr.staffing_plan_plan_access(
            p.company_id,p.id,'staffing_plan.manage'),
          hr.staffing_plan_any_department_access(
            p.company_id,'staffing_plan.manage')
        FROM hr.staffing_plan p
        WHERE p.company_id=CAST(@company AS uuid) AND p.id=CAST(@plan AS uuid)
          AND (
            hr.can_access(p.company_id,'staffing_plan.read')
            OR hr.can_access(p.company_id,'staffing_plan.manage')
            OR hr.staffing_plan_plan_access(
              p.company_id,p.id,'staffing_plan.read')
          )
      '''),
      parameters: {'company': company, 'plan': plan},
    );
    if (rows.isEmpty) throw const OperationDenied();
    final header = rows.single;
    final canManagePlan = header[8] == true;
    final lines = await tx.execute(
      Sql.named('''
        SELECT l.id::text,l.department_id::text,l.job_title_id::text,
          l.planned_headcount,l.budget_amount::text,l.budget_currency,l.need_note,
          l.version,l.created_at::text,l.updated_at::text,
          hr.staffing_plan_department_access(
            l.company_id,l.department_id,'staffing_plan.manage')
        FROM hr.staffing_plan_line l
        WHERE l.company_id=CAST(@company AS uuid)
          AND l.plan_id=CAST(@plan AS uuid)
          AND hr.staffing_plan_department_access(
            l.company_id,l.department_id,'staffing_plan.read')
        ORDER BY l.department_id,l.id
      '''),
      parameters: {'company': company, 'plan': plan},
    );
    final summary = await _summary(tx, company: company, plan: plan);
    return {
      'staffing_plan': {
        'id': header[0],
        'company_id': header[1],
        'period_start': header[2],
        'period_end': header[3],
        'status': header[4],
        'version': header[5],
        'created_at': header[6],
        'updated_at': header[7],
        'lines': [
          for (final row in lines)
            {
              'id': row[0],
              'department_id': row[1],
              'job_title_id': row[2],
              'planned_headcount': row[3],
              'budget_amount': row[4],
              'budget_currency': row[5],
              'need_note': row[6],
              'version': row[7],
              'created_at': row[8],
              'updated_at': row[9],
              'can_manage': row[10] == true,
            },
        ],
        'summary': summary,
      },
      'capabilities': {
        'can_edit_plan': canManagePlan && header[4] == 'draft',
        'can_archive': canManagePlan && header[4] == 'draft',
        'can_create_line': header[9] == true && header[4] == 'draft',
      },
    };
  }

  Future<Map<String, dynamic>> _summary(
    Session tx, {
    required String company,
    required String plan,
  }) async {
    final headcount = await tx.execute(
      Sql.named('''
        SELECT COALESCE(sum(l.planned_headcount),0)::bigint
        FROM hr.staffing_plan_line l
        WHERE l.company_id=CAST(@company AS uuid)
          AND l.plan_id=CAST(@plan AS uuid)
          AND hr.staffing_plan_department_access(
            l.company_id,l.department_id,'staffing_plan.read')
      '''),
      parameters: {'company': company, 'plan': plan},
    );
    final budgets = await tx.execute(
      Sql.named('''
        SELECT l.budget_currency,sum(l.budget_amount)::text
        FROM hr.staffing_plan_line l
        WHERE l.company_id=CAST(@company AS uuid)
          AND l.plan_id=CAST(@plan AS uuid)
          AND hr.staffing_plan_department_access(
            l.company_id,l.department_id,'staffing_plan.read')
        GROUP BY l.budget_currency ORDER BY l.budget_currency
      '''),
      parameters: {'company': company, 'plan': plan},
    );
    return {
      'planned_headcount': (headcount.single[0] as num).toInt(),
      'budgets_by_currency': [
        for (final row in budgets)
          {'currency': row[0], 'amount': row[1]},
      ],
    };
  }

  Future<({int version, String status})> _lockPlan(
    Session tx, {
    required String company,
    required String plan,
  }) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT version,status FROM hr.staffing_plan
        WHERE company_id=CAST(@company AS uuid) AND id=CAST(@plan AS uuid)
        FOR UPDATE
      '''),
      parameters: {'company': company, 'plan': plan},
    );
    if (rows.isEmpty) throw const OperationDenied();
    return (version: rows.single[0] as int, status: rows.single[1] as String);
  }

  Future<void> _resolvePlanVersion(
    Session tx, {
    required String company,
    required String plan,
    required int version,
  }) async {
    final current = await _lockPlan(tx, company: company, plan: plan);
    _requireDraftVersion(current, version);
  }

  Future<List<String>?> _departmentScope(
    Session tx, {
    required String company,
    required String department,
  }) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT branch_id::text
        FROM hr.staffing_plan_department_scope(
          CAST(@company AS uuid),CAST(@department AS uuid),'staffing_plan.manage')
      '''),
      parameters: {'company': company, 'department': department},
    );
    if (rows.isEmpty) throw const OperationDenied();
    final branch = rows.single[0] as String?;
    return branch == null ? null : [branch];
  }

  Future<List<String>?> _planScope(
    Session tx, {
    required String company,
    required String plan,
  }) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT branch_id::text
        FROM hr.staffing_plan_plan_scope(
          CAST(@company AS uuid),CAST(@plan AS uuid),'staffing_plan.manage')
      '''),
      parameters: {'company': company, 'plan': plan},
    );
    if (rows.isEmpty) throw const OperationDenied();
    final branches = rows.map((row) => row[0] as String?).toList();
    if (branches.length == 1 && branches.single == null) return null;
    if (branches.any((branch) => branch == null)) throw const OperationDenied();
    return branches.cast<String>();
  }

  int _requireDraftVersion(({int version, String status}) current, int expected) {
    if (current.version != expected || current.status != 'draft' ||
        current.version >= _maxVersion) {
      throw const OperationConflict();
    }
    return current.version;
  }

  Future<int> _advancePlan(
    Session tx, {
    required String actor,
    required String company,
    required String plan,
    required int version,
  }) async {
    await tx.execute(
      Sql.named("SELECT set_config('hr.staffing_plan_line_write',@plan,true)"),
      parameters: {'plan': plan},
    );
    final rows = await tx.execute(
      Sql.named('''
        UPDATE hr.staffing_plan
        SET version=version+1,updated_by=CAST(@actor AS uuid),updated_at=now()
        WHERE company_id=CAST(@company AS uuid) AND id=CAST(@plan AS uuid)
          AND version=@version AND status='draft'
        RETURNING version
      '''),
      parameters: {
        'actor': actor,
        'company': company,
        'plan': plan,
        'version': version,
      },
    );
    if (rows.isEmpty) throw const OperationConflict();
    return rows.single[0] as int;
  }

  Future<bool> _companyAccess(
    Session tx,
    String company,
    String permission,
  ) async {
    final query = permission == 'staffing_plan.read'
        ? '''
            SELECT hr.can_access(CAST(@company AS uuid),'staffing_plan.read')
              OR hr.can_access(CAST(@company AS uuid),'staffing_plan.manage')
          '''
        : 'SELECT hr.can_access(CAST(@company AS uuid),@permission)';
    final rows = await tx.execute(
      Sql.named(query),
      parameters: {'company': company, 'permission': permission},
    );
    return rows.single[0] == true;
  }

  Future<void> _audit(
    Session tx, {
    required String actor,
    required String company,
    required String plan,
    required String action,
    required int version,
    required Map<String, dynamic> details,
  }) async {
    await tx.execute(
      Sql.named('''
        INSERT INTO hr.audit_event(company_id,user_id,action,resource_id,details)
        VALUES(CAST(@company AS uuid),CAST(@actor AS uuid),@action,
          CAST(@plan AS uuid),CAST(@details AS jsonb))
      '''),
      parameters: {
        'company': company,
        'actor': actor,
        'action': action,
        'plan': plan,
        'details': jsonEncode({'version': version, ...details}),
      },
    );
  }

  Future<void> _actor(Session tx, String actor) async {
    await tx.execute(
      Sql.named("SELECT set_config('hr.actor_id',@actor,true)"),
      parameters: {'actor': actor},
    );
  }

  List<Map<String, dynamic>> _jsonList(dynamic value) {
    final decoded = value is String ? jsonDecode(value) : value;
    if (decoded is! List) return const [];
    return decoded
        .whereType<Map>()
        .map((item) => Map<String, dynamic>.from(item))
        .toList();
  }
}
