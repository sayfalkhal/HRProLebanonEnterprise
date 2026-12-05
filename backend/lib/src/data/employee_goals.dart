import 'dart:convert';
import 'dart:math';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import '../security/field_cipher.dart';

final class EmployeeGoals {
  EmployeeGoals(this.pool, this.cipher)
    : operations = IdempotentOperations(pool);

  final Pool<void> pool;
  final FieldCipher cipher;
  final IdempotentOperations operations;

  Future<Map<String, dynamic>> list({
    required String actor,
    required String company,
    String? scopeKind,
    String? employee,
    String? team,
    String? branch,
    String? periodStart,
    String? periodEnd,
    int limit = 100,
    int offset = 0,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    final rows = await tx.execute(
      Sql.named('''
        SELECT g.id::text,g.scope_kind,g.employee_id::text,g.team_id::text,
          g.branch_id::text,g.status,g.version,g.current_revision,
          r.owner_employee_id::text,r.title_ciphertext,r.period_start::text,
          r.period_end::text,r.unit,r.direction,r.effective_from::text
        FROM hr.employee_goal g
        JOIN hr.employee_goal_revision r ON r.company_id=g.company_id
          AND r.goal_id=g.id AND r.revision=g.current_revision
        WHERE g.company_id=CAST(@company AS uuid)
          AND (@scope_kind IS NULL OR g.scope_kind=@scope_kind)
          AND (@employee IS NULL OR g.employee_id=CAST(@employee AS uuid))
          AND (@team IS NULL OR g.team_id=CAST(@team AS uuid))
          AND (@branch IS NULL OR g.branch_id=CAST(@branch AS uuid))
          AND (@period_start IS NULL OR r.period_end>=CAST(@period_start AS date))
          AND (@period_end IS NULL OR r.period_start<=CAST(@period_end AS date))
        ORDER BY r.period_end DESC,g.id
        LIMIT @limit OFFSET @offset
      '''),
      parameters: {
        'company': company,
        'scope_kind': scopeKind,
        'employee': employee,
        'team': team,
        'branch': branch,
        'period_start': periodStart,
        'period_end': periodEnd,
        'limit': limit,
        'offset': offset,
      },
    );
    final exactScope = scopeKind != null &&
        ((scopeKind == 'company' && employee == null && team == null && branch == null) ||
            (scopeKind == 'employee' && employee != null && team == null && branch == null) ||
            (scopeKind == 'team' && team != null && employee == null && branch == null) ||
            (scopeKind == 'branch' && branch != null && employee == null && team == null));
    final canRead = exactScope
        ? await _targetAccess(
            tx,
            company,
            scopeKind,
            employee: employee,
            team: team,
            branch: branch,
            permission: 'employee.read_sensitive',
          )
        : await _companyAccess(tx, company, 'employee.read_sensitive');
    final canManage = exactScope &&
        await _targetAccess(
          tx,
          company,
          scopeKind,
          employee: employee,
          team: team,
          branch: branch,
          permission: 'employee.manage',
        ) &&
        await _targetAccess(
          tx,
          company,
          scopeKind,
          employee: employee,
          team: team,
          branch: branch,
          permission: 'employee.read_sensitive',
        );
    return {
      'goals': [
        for (final row in rows)
          {
            'id': row[0],
            'scope_kind': row[1],
            'scope_id': row[2] ?? row[3] ?? row[4],
            'owner_employee_id': row[8],
            'status': row[5],
            'version': row[6],
            'current_revision': row[7],
            'period_start': row[10],
            'period_end': row[11],
            'title': (await _decryptText(
              row[9] as List<int>,
              company: company,
              employee: row[2] as String? ?? row[8] as String,
            )),
            'unit': row[12],
            'direction': row[13],
            'effective_from': row[14],
          },
      ],
      'capabilities': {'can_read': canRead, 'can_manage': canManage},
    };
  });

  Future<Map<String, dynamic>> detail({
    required String actor,
    required String company,
    required String goal,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    final base = await tx.execute(
      Sql.named('''
        SELECT id::text,scope_kind,employee_id::text,team_id::text,
          branch_id::text,status,version,current_revision,created_by::text,
          created_at::text,updated_at::text
        FROM hr.employee_goal
        WHERE company_id=CAST(@company AS uuid) AND id=CAST(@goal AS uuid)
      '''),
      parameters: {'company': company, 'goal': goal},
    );
    if (base.isEmpty) throw const OperationDenied();
    final row = base.single;
    final revision = await _revisionDetail(
      tx,
      company: company,
      goal: goal,
      revision: row[7] as int,
      employee: row[2] as String?,
    );
    final participants = await _participantIds(
      tx,
      company: company,
      goal: goal,
      revision: row[7] as int,
    );
    final actuals = await _actualDetails(
      tx,
      company: company,
      goal: goal,
    );
    final canManage = await _goalAccess(tx, company, goal, 'employee.manage') &&
        await _goalAccess(tx, company, goal, 'employee.read_sensitive');
    final hasActual = actuals.isNotEmpty;
    final latestActual = actuals.isEmpty ? null : actuals.last;
    final canReview = canManage &&
        row[5] == 'submitted' &&
        latestActual != null &&
        latestActual['decision'] == null &&
        row[8] != actor &&
        latestActual['submitted_by'] != actor;
    return {
      'goal': {
        'id': row[0],
        'scope_kind': row[1],
        'scope_id': row[2] ?? row[3] ?? row[4],
        'owner_employee_id': revision['owner_employee_id'],
        'participant_employee_ids': participants,
        'status': row[5],
        'version': row[6],
        'current_revision': revision,
        'actuals': actuals,
        'created_by': row[8],
        'created_at': row[9],
        'updated_at': row[10],
      },
      'capabilities': {
        'can_revise': canManage && !hasActual &&
            (row[5] == 'draft' || row[5] == 'assigned'),
        'can_assign': canManage && row[5] == 'draft',
        'can_submit_actual': canManage && row[5] == 'assigned',
        'can_review': canReview,
        'can_close': canManage && row[5] == 'approved',
      },
    };
  });

  Future<Map<String, dynamic>> history({
    required String actor,
    required String company,
    required String goal,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    final goalRows = await tx.execute(
      Sql.named('''SELECT scope_kind,employee_id::text,current_revision
        FROM hr.employee_goal WHERE company_id=CAST(@company AS uuid)
          AND id=CAST(@goal AS uuid)'''),
      parameters: {'company': company, 'goal': goal},
    );
    if (goalRows.isEmpty) throw const OperationDenied();
    final revisions = await tx.execute(
      Sql.named('''
        SELECT revision,title_ciphertext,description_ciphertext,
          period_start::text,period_end::text,effective_from::text,baseline::text,
          target::text,unit,direction,source_kind,weight_percent::text,
          owner_employee_id::text,created_by::text,created_at::text
        FROM hr.employee_goal_revision
        WHERE company_id=CAST(@company AS uuid) AND goal_id=CAST(@goal AS uuid)
        ORDER BY revision
      '''),
      parameters: {'company': company, 'goal': goal},
    );
    if (revisions.isEmpty) throw const OperationConflict();
    final events = await tx.execute(
      Sql.named('''
        SELECT version,event_type,actor_id::text,details,occurred_at::text
        FROM hr.employee_goal_event
        WHERE company_id=CAST(@company AS uuid) AND goal_id=CAST(@goal AS uuid)
        ORDER BY version
      '''),
      parameters: {'company': company, 'goal': goal},
    );
    final historyItems = <Map<String, dynamic>>[];
    for (final row in revisions) {
      final revisionMap = await _revisionMap(
        row,
        company: company,
        employee: row[12] as String,
      );
      revisionMap['participant_employee_ids'] = await _participantIds(
        tx,
        company: company,
        goal: goal,
        revision: row[0] as int,
      );
      historyItems.add({
        'kind': 'revision',
        'version': row[0],
        'recorded_at': row[14],
        'revision': revisionMap,
      });
    }
    for (final row in events) {
      historyItems.add({
        'kind': 'event',
        'version': row[0],
        'event_type': row[1],
        'actor_id': row[2],
        'details': row[3],
        'occurred_at': row[4],
      });
    }
    final actuals = await _actualDetails(
      tx,
      company: company,
      goal: goal,
    );
    for (final row in actuals) {
      historyItems.add({'kind': 'actual', ...row});
    }
    historyItems.sort((left, right) => _historyTime(left).compareTo(_historyTime(right)));
    return {'history': historyItems};
  });

  Future<Map<String, dynamic>> create({
    required String actor,
    required String company,
    required String operation,
    required Map<String, dynamic> fields,
  }) {
    return operations.apply(
      actor: actor,
      company: company,
      operation: operation,
      permission: 'employee.manage',
      scopePermissions: const ['employee.manage','employee.read_sensitive'],
      resolveScopeBranches: (tx) => _resolveTargetBranch(tx, company, fields),
      canonicalInput: jsonEncode([
        'employee.goal.create',
        {...fields, 'title': cipher.fingerprint(fields['title'] as String),
          'description': fields['description'] == null
              ? null
              : cipher.fingerprint(fields['description'] as String)},
      ]),
      mutate: (tx) async {
        await _requireTargetAccess(tx, company, fields);
        final id = _uuidV4();
        final encryptedTitle = await _encryptText(
          fields['title'] as String,
          company: company,
          employee: fields['owner_employee_id'] as String,
        );
        final description = fields['description'] as String?;
        final encryptedDescription = description == null || description.isEmpty
            ? null
            : await _encryptText(description, company: company,
                employee: fields['owner_employee_id'] as String);
        await tx.execute(
          Sql.named('''
            INSERT INTO hr.employee_goal(id,company_id,scope_kind,employee_id,
              team_id,branch_id,status,version,current_revision,created_by)
            VALUES(CAST(@id AS uuid),CAST(@company AS uuid),@kind,
              CAST(@employee AS uuid),CAST(@team AS uuid),CAST(@branch AS uuid),
              'draft',1,1,CAST(@actor AS uuid))
          '''),
          parameters: {
            'id': id,
            'company': company,
            'kind': fields['scope_kind'],
            'employee': fields['employee_id'],
            'team': fields['team_id'],
            'branch': fields['branch_id'],
            'actor': actor,
          },
        );
        await _insertRevision(
          tx,
          company: company,
          goal: id,
          revision: 1,
          actor: actor,
          fields: fields,
          titleCiphertext: encryptedTitle,
          descriptionCiphertext: encryptedDescription,
        );
        await _insertParticipants(
          tx,
          company: company,
          goal: id,
          revision: 1,
          actor: actor,
          participantIds: fields['participant_employee_ids'] as List<String>,
        );
        await _appendEvent(tx, company, id, actor, 1, 'created', operation,
            {'revision': 1});
        await _audit(tx, company, actor, id, 'employee.goal_created',
            {'goal_id': id, 'scope_kind': fields['scope_kind'], 'version': 1});
        return {'goal': {'id': id, 'status': 'draft', 'version': 1}};
      },
    );
  }

  Future<Map<String, dynamic>> revise({
    required String actor,
    required String company,
    required String goal,
    required int version,
    required String operation,
    required Map<String, dynamic> fields,
  }) => _applyGoalMutation(
    actor: actor,
    company: company,
    goal: goal,
    operation: operation,
    action: 'employee.goal.revise',
    permission: 'employee.manage',
    scopePermissions: const ['employee.manage','employee.read_sensitive'],
    input: [goal, version, {...fields,
      'title': cipher.fingerprint(fields['title'] as String),
      'description': fields['description'] == null ? null :
        cipher.fingerprint(fields['description'] as String)}],
    mutate: (tx) async {
      final locked = await _lockGoal(tx, company, goal);
      await _requireSameGoalScope(tx, company, goal, fields);
      if (locked.version != version ||
          !{'draft','assigned'}.contains(locked.status) ||
          await _hasActual(tx, company, goal)) {
        throw const OperationConflict();
      }
      final revision = locked.currentRevision + 1;
      final title = await _encryptText(fields['title'] as String,
          company: company, employee: fields['owner_employee_id'] as String);
      final descriptionText = fields['description'] as String?;
      final description = descriptionText == null || descriptionText.isEmpty
          ? null
          : await _encryptText(descriptionText, company: company,
              employee: fields['owner_employee_id'] as String);
      await _insertRevision(tx, company: company, goal: goal,
          revision: revision, actor: actor, fields: fields,
          titleCiphertext: title, descriptionCiphertext: description);
      await _insertParticipants(tx, company: company, goal: goal,
          revision: revision, actor: actor,
          participantIds: fields['participant_employee_ids'] as List<String>);
      final updated = await _bumpGoal(tx, company: company, goal: goal,
          version: version, status: locked.status, currentRevision: revision);
      await _appendEvent(tx, company, goal, actor, updated, 'revised', operation,
          {'revision': revision});
      await _audit(tx, company, actor, goal, 'employee.goal_revised',
          {'goal_id': goal, 'revision': revision, 'version': updated});
      return {'goal': {'id': goal, 'status': locked.status, 'version': updated}};
    },
  );

  Future<Map<String, dynamic>> assign({
    required String actor,
    required String company,
    required String goal,
    required int version,
    required String operation,
  }) => _applyGoalMutation(
    actor: actor, company: company, goal: goal, operation: operation,
    action: 'employee.goal.assign', permission: 'employee.manage',
    scopePermissions: const ['employee.manage','employee.read_sensitive'],
    input: [goal,version],
    mutate: (tx) async {
      final locked = await _lockGoal(tx, company, goal);
      if (locked.version != version || locked.status != 'draft') {
        throw const OperationConflict();
      }
      final updated = await _bumpGoal(tx, company: company, goal: goal,
          version: version, status: 'assigned', currentRevision: locked.currentRevision);
      await _appendEvent(tx, company, goal, actor, updated, 'assigned', operation, {});
      await _audit(tx, company, actor, goal, 'employee.goal_assigned',
          {'goal_id': goal, 'version': updated});
      return {'goal': {'id': goal, 'status': 'assigned', 'version': updated}};
    },
  );

  Future<Map<String, dynamic>> submitActual({
    required String actor,
    required String company,
    required String goal,
    required int version,
    required String operation,
    required int revisionVersion,
    required String effectiveOn,
    required String actual,
    required String sourceReference,
    required String note,
  }) => _applyGoalMutation(
    actor: actor, company: company, goal: goal, operation: operation,
    action: 'employee.goal.actual.submit', permission: 'employee.manage',
    scopePermissions: const ['employee.manage','employee.read_sensitive'],
    input: [goal,version,revisionVersion,effectiveOn,actual,
      sourceReference,cipher.fingerprint(note)],
    mutate: (tx) async {
      final locked = await _lockGoal(tx, company, goal);
      if (locked.version != version || locked.status != 'assigned' ||
          locked.currentRevision != revisionVersion) {
        throw const OperationConflict();
      }
      final revision = await _currentRevision(tx, company, goal, revisionVersion);
      final date = DateTime.parse(effectiveOn);
      if (date.isBefore(DateTime.parse(revision['period_start'] as String)) ||
          date.isAfter(DateTime.parse(revision['period_end'] as String)) ||
          date.isBefore(DateTime.parse(revision['effective_from'] as String))) {
        throw const OperationConflict();
      }
      final sequence = await _nextActualSequence(tx, company, goal);
      final goalVersion = version + 1;
      final owner = revision['owner_employee_id'] as String;
      final encryptedNote = note.isEmpty ? null : await _encryptText(note,
          company: company, employee: owner);
      final actualId = _uuidV4();
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.employee_goal_actual(id,company_id,goal_id,
            actual_sequence,goal_version,revision,effective_on,actual,source_kind,
            source_reference,note_ciphertext,submitted_by,operation_id)
          VALUES(CAST(@id AS uuid),CAST(@company AS uuid),CAST(@goal AS uuid),
            @sequence,@goal_version,@revision,CAST(@effective AS date),
            CAST(@actual AS numeric),'manual',NULLIF(@reference,''),@note,
            CAST(@actor AS uuid),CAST(@operation AS uuid))
        '''),
        parameters: {'id': actualId, 'company': company, 'goal': goal,
          'sequence': sequence, 'goal_version': goalVersion,
          'revision': revisionVersion, 'effective': effectiveOn,
          'actual': actual, 'reference': sourceReference,
          'note': encryptedNote, 'actor': actor, 'operation': operation},
      );
      final updated = await _bumpGoal(tx, company: company, goal: goal,
          version: version, status: 'submitted', currentRevision: revisionVersion);
      await _appendEvent(tx, company, goal, actor, updated, 'actual_submitted',
          operation, {'actual_id': actualId, 'revision_version': revisionVersion});
      await _audit(tx, company, actor, goal, 'employee.goal_actual_submitted',
          {'goal_id': goal, 'actual_id': actualId, 'revision_version': revisionVersion,
            'version': updated});
      return {
        'goal': {'id': goal, 'status': 'submitted', 'version': updated},
        'actual': {'actual_id': actualId, 'revision_version': revisionVersion,
          'effective_on': effectiveOn, 'actual': actual, 'source': 'manual',
          if (sourceReference.isNotEmpty) 'source_reference': sourceReference},
      };
    },
  );

  Future<Map<String, dynamic>> review({
    required String actor,
    required String company,
    required String goal,
    required String actualId,
    required int version,
    required String operation,
    required String decision,
    required String note,
  }) => _applyGoalMutation(
    actor: actor, company: company, goal: goal, operation: operation,
    action: 'employee.goal.actual.review', permission: 'employee.manage',
    scopePermissions: const ['employee.manage','employee.read_sensitive'],
    input: [goal,actualId,version,decision,cipher.fingerprint(note)],
    mutate: (tx) async {
      final locked = await _lockGoal(tx, company, goal);
      if (locked.version != version || locked.status != 'submitted') {
        throw const OperationConflict();
      }
      final actualRows = await tx.execute(
        Sql.named('''
          SELECT actual_sequence,submitted_by::text
          FROM hr.employee_goal_actual
          WHERE company_id=CAST(@company AS uuid) AND goal_id=CAST(@goal AS uuid)
            AND id=CAST(@actual AS uuid)
          ORDER BY actual_sequence DESC LIMIT 1
        '''),
        parameters: {'company': company, 'goal': goal, 'actual': actualId},
      );
      if (actualRows.isEmpty || actualRows.single[1] == actor) {
        throw const OperationConflict();
      }
      final priorReview = await tx.execute(
        Sql.named('''SELECT 1 FROM hr.employee_goal_review
          WHERE company_id=CAST(@company AS uuid) AND actual_id=CAST(@actual AS uuid)'''),
        parameters: {'company': company, 'actual': actualId},
      );
      if (priorReview.isNotEmpty) throw const OperationConflict();
      final goalCreator = await tx.execute(
        Sql.named('''SELECT created_by::text FROM hr.employee_goal
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@goal AS uuid)'''),
        parameters: {'company': company, 'goal': goal},
      );
      if (goalCreator.isEmpty || goalCreator.single[0] == actor) {
        throw const OperationConflict();
      }
      final reviewId = _uuidV4();
      final revision = await _currentRevision(tx, company, goal, locked.currentRevision);
      final reviewNote = note.isEmpty ? null : await _encryptText(note,
          company: company, employee: revision['owner_employee_id'] as String);
      final updatedStatus = decision == 'approve' ? 'approved' : 'assigned';
      final updated = version + 1;
      final reviewRows = await tx.execute(
        Sql.named('''
          INSERT INTO hr.employee_goal_review(id,company_id,goal_id,actual_id,
            goal_version,decision,note_ciphertext,reviewer_id,operation_id)
          VALUES(CAST(@id AS uuid),CAST(@company AS uuid),CAST(@goal AS uuid),
            CAST(@actual AS uuid),@goal_version,@decision,@note,CAST(@actor AS uuid),
            CAST(@operation AS uuid))
          RETURNING reviewed_at::text
        '''),
        parameters: {'id': reviewId, 'company': company, 'goal': goal,
          'actual': actualId, 'goal_version': updated, 'decision': decision,
          'note': reviewNote, 'actor': actor, 'operation': operation},
      );
      await _bumpGoal(tx, company: company, goal: goal, version: version,
          status: updatedStatus, currentRevision: locked.currentRevision);
      final eventType = decision == 'approve' ? 'review_approved' : 'review_rejected';
      await _appendEvent(tx, company, goal, actor, updated, eventType, operation,
          {'actual_id': actualId, 'decision': decision});
      await _audit(tx, company, actor, goal, 'employee.goal_actual_reviewed',
          {'goal_id': goal, 'actual_id': actualId, 'decision': decision,
            'version': updated});
      return {
        'goal': {'id': goal, 'status': updatedStatus, 'version': updated},
        'review': {'actual_id': actualId, 'decision': decision,
          'reviewed_by': actor, 'reviewed_at': reviewRows.single[0]},
      };
    },
  );

  Future<Map<String, dynamic>> close({
    required String actor,
    required String company,
    required String goal,
    required int version,
    required String operation,
  }) => _applyGoalMutation(
    actor: actor, company: company, goal: goal, operation: operation,
    action: 'employee.goal.close', permission: 'employee.manage',
    scopePermissions: const ['employee.manage','employee.read_sensitive'],
    input: [goal,version],
    mutate: (tx) async {
      final locked = await _lockGoal(tx, company, goal);
      if (locked.version != version || locked.status != 'approved') {
        throw const OperationConflict();
      }
      final updated = await _bumpGoal(tx, company: company, goal: goal,
          version: version, status: 'closed', currentRevision: locked.currentRevision);
      await _appendEvent(tx, company, goal, actor, updated, 'closed', operation, {});
      await _audit(tx, company, actor, goal, 'employee.goal_closed',
          {'goal_id': goal, 'version': updated});
      return {'goal': {'id': goal, 'status': 'closed', 'version': updated}};
    },
  );

  Future<Map<String, dynamic>> _applyGoalMutation({
    required String actor,
    required String company,
    required String goal,
    required String operation,
    required String action,
    required String permission,
    required List<String> scopePermissions,
    required Object input,
    required Future<Map<String, dynamic>> Function(Session tx) mutate,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: permission,
    scopePermissions: scopePermissions,
    resolveScopeBranches: (tx) => _resolveGoalBranch(tx, company, goal),
    canonicalInput: jsonEncode([action,input]),
    mutate: mutate,
  );

  Future<List<String>?> _resolveTargetBranch(
    Session tx,
    String company,
    Map<String, dynamic> fields,
  ) async {
    final kind = fields['scope_kind'] as String;
    if (kind == 'company') return null;
    final rows = switch (kind) {
      'employee' => await tx.execute(
        Sql.named('''SELECT branch_id::text FROM hr.employee_goal_employee_scope(
          CAST(@company AS uuid),CAST(@target AS uuid),'employee.manage')'''),
        parameters: {'company': company, 'target': fields['employee_id']},
      ),
      'team' => await tx.execute(
        Sql.named('''SELECT branch_id::text FROM hr.employee_goal_team_branch(
          CAST(@company AS uuid),CAST(@target AS uuid),'employee.manage')'''),
        parameters: {'company': company, 'target': fields['team_id']},
      ),
      'branch' => await tx.execute(
        Sql.named('''SELECT branch_id::text FROM hr.employee_goal_branch_scope(
          CAST(@company AS uuid),CAST(@target AS uuid),'employee.manage')'''),
        parameters: {'company': company, 'target': fields['branch_id']},
      ),
      _ => throw const OperationDenied(),
    };
    if (rows.isEmpty) throw const OperationDenied();
    final branch = rows.single[0] as String?;
    return branch == null ? null : [branch.toLowerCase()];
  }

  Future<List<String>?> _resolveGoalBranch(
    Session tx,
    String company,
    String goal,
  ) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT g.scope_kind,g.employee_id::text,g.team_id::text,g.branch_id::text
        FROM hr.employee_goal g
        WHERE g.company_id=CAST(@company AS uuid) AND g.id=CAST(@goal AS uuid)
      '''),
      parameters: {'company': company, 'goal': goal},
    );
    if (rows.isEmpty) throw const OperationDenied();
    final row = rows.single;
    switch (row[0]) {
      case 'company':
        return null;
      case 'branch':
        final target = row[3] as String;
        final allowed = await tx.execute(
          Sql.named('''SELECT branch_id::text FROM hr.employee_goal_branch_scope(
            CAST(@company AS uuid),CAST(@branch AS uuid),'employee.manage')'''),
          parameters: {'company': company, 'branch': target},
        );
        if (allowed.isEmpty ||
            !await _targetAccess(tx, company, 'branch', branch: target,
              permission: 'employee.read_sensitive')) {
          throw const OperationDenied();
        }
        return [(allowed.single[0] as String).toLowerCase()];
      case 'team':
        final target = row[2] as String;
        final unit = await tx.execute(
          Sql.named('''SELECT branch_id::text FROM hr.employee_goal_team_branch(
            CAST(@company AS uuid),CAST(@team AS uuid),'employee.manage')'''),
          parameters: {'company': company, 'team': target},
        );
        if (unit.isEmpty) throw const OperationDenied();
        final branch = unit.single[0] as String?;
        final allowed = await _targetAccess(tx, company, 'team', team: target,
            permission: 'employee.manage') &&
            await _targetAccess(tx, company, 'team', team: target,
                permission: 'employee.read_sensitive');
        if (!allowed) throw const OperationDenied();
        return branch == null ? null : [branch.toLowerCase()];
      case 'employee':
        final target = row[1] as String;
        final employee = await tx.execute(
          Sql.named('''SELECT branch_id::text FROM hr.employee_goal_employee_scope(
            CAST(@company AS uuid),CAST(@employee AS uuid),'employee.manage')'''),
          parameters: {'company': company, 'employee': target},
        );
        if (employee.isEmpty) throw const OperationDenied();
        final allowed = await _targetAccess(tx, company, 'employee',
            employee: target, permission: 'employee.manage') &&
            await _targetAccess(tx, company, 'employee', employee: target,
                permission: 'employee.read_sensitive');
        if (!allowed) throw const OperationDenied();
        final branch = employee.single[0] as String?;
        return branch == null ? null : [branch.toLowerCase()];
      default:
        throw const OperationDenied();
    }
  }

  Future<void> _requireTargetAccess(
    Session tx,
    String company,
    Map<String, dynamic> fields,
  ) async {
    final kind = fields['scope_kind'] as String;
    final allowed = await _targetAccess(tx, company, kind,
        employee: fields['employee_id'] as String?,
        team: fields['team_id'] as String?,
        branch: fields['branch_id'] as String?,
        permission: 'employee.manage') &&
        await _targetAccess(tx, company, kind,
            employee: fields['employee_id'] as String?,
            team: fields['team_id'] as String?,
            branch: fields['branch_id'] as String?,
            permission: 'employee.read_sensitive');
    if (!allowed) throw const OperationDenied();
    final owner = fields['owner_employee_id'] as String;
    final ownerRows = await tx.execute(
      Sql.named('''SELECT 1 FROM hr.employee_goal_employee_scope(
        CAST(@company AS uuid),CAST(@owner AS uuid),'employee.read_sensitive')'''),
      parameters: {'company': company, 'owner': owner},
    );
    if (ownerRows.isEmpty) {
      throw const OperationConflict();
    }
    final participants = fields['participant_employee_ids'] as List<String>;
    if (participants.isNotEmpty) {
      final rows = await tx.execute(
        Sql.named('''SELECT count(*) FROM unnest(CAST(@employees AS uuid[])) AS x(id)
          CROSS JOIN LATERAL hr.employee_goal_employee_scope(
            CAST(@company AS uuid),x.id,'employee.read_sensitive')'''),
        parameters: {'company': company, 'employees': participants},
      );
      if ((rows.single[0] as int) != participants.length) {
        throw const OperationConflict();
      }
    }
  }

  Future<bool> _targetAccess(
    Session tx,
    String company,
    String? kind, {
    String? employee,
    String? team,
    String? branch,
    required String permission,
  }) async {
    if (kind == 'employee' && employee != null) {
      final rows = await tx.execute(
        Sql.named('''SELECT hr.employee_has_access(
          CAST(@company AS uuid),CAST(@employee AS uuid),@permission)'''),
        parameters: {'company': company, 'employee': employee, 'permission': permission},
      );
      return rows.single[0] == true;
    }
    if (kind == 'team' && team != null) {
      final rows = await tx.execute(
        Sql.named('''SELECT EXISTS (SELECT 1 FROM hr.employee_goal_team_branch(
          CAST(@company AS uuid),CAST(@team AS uuid),@permission))'''),
        parameters: {'company': company, 'team': team, 'permission': permission},
      );
      return rows.single[0] == true;
    }
    if (kind == 'branch' && branch != null) {
      final rows = await tx.execute(
        Sql.named('''SELECT EXISTS(SELECT 1 FROM hr.employee_goal_branch_scope(
          CAST(@company AS uuid),CAST(@branch AS uuid),@permission))'''),
        parameters: {'company': company, 'branch': branch, 'permission': permission},
      );
      return rows.single[0] == true;
    }
    if (kind == 'company') return _companyAccess(tx, company, permission);
    return false;
  }

  Future<bool> _companyAccess(Session tx, String company, String permission) async {
    final rows = await tx.execute(
      Sql.named('SELECT hr.can_access(CAST(@company AS uuid),@permission)'),
      parameters: {'company': company, 'permission': permission},
    );
    return rows.single[0] == true;
  }

  Future<bool> _goalAccess(
    Session tx,
    String company,
    String goal,
    String permission,
  ) async {
    final rows = await tx.execute(
      Sql.named('''SELECT hr.employee_goal_has_access(
        CAST(@company AS uuid),CAST(@goal AS uuid),@permission)'''),
      parameters: {'company': company, 'goal': goal, 'permission': permission},
    );
    return rows.single[0] == true;
  }

  Future<_LockedGoal> _lockGoal(Session tx, String company, String goal) async {
    final rows = await tx.execute(
      Sql.named('''SELECT status,version,current_revision FROM hr.employee_goal
        WHERE company_id=CAST(@company AS uuid) AND id=CAST(@goal AS uuid)
        FOR UPDATE'''),
      parameters: {'company': company, 'goal': goal},
    );
    if (rows.isEmpty) throw const OperationDenied();
    return _LockedGoal(rows.single[0] as String, rows.single[1] as int,
        rows.single[2] as int);
  }

  Future<int> _bumpGoal(
    Session tx, {
    required String company,
    required String goal,
    required int version,
    required String status,
    required int currentRevision,
  }) async {
    final rows = await tx.execute(
      Sql.named('''UPDATE hr.employee_goal SET status=@status,version=version+1,
          current_revision=@revision,updated_at=now()
        WHERE company_id=CAST(@company AS uuid) AND id=CAST(@goal AS uuid)
          AND version=@version RETURNING version'''),
      parameters: {'company': company, 'goal': goal, 'version': version,
        'status': status, 'revision': currentRevision},
    );
    if (rows.isEmpty) throw const OperationConflict();
    return rows.single[0] as int;
  }

  Future<bool> _hasActual(Session tx, String company, String goal) async {
    final rows = await tx.execute(
      Sql.named('''SELECT EXISTS(SELECT 1 FROM hr.employee_goal_actual
        WHERE company_id=CAST(@company AS uuid) AND goal_id=CAST(@goal AS uuid))'''),
      parameters: {'company': company, 'goal': goal},
    );
    return rows.single[0] == true;
  }

  Future<void> _requireSameGoalScope(
    Session tx,
    String company,
    String goal,
    Map<String, dynamic> fields,
  ) async {
    final rows = await tx.execute(
      Sql.named('''SELECT scope_kind,employee_id::text,team_id::text,branch_id::text
        FROM hr.employee_goal
        WHERE company_id=CAST(@company AS uuid) AND id=CAST(@goal AS uuid)'''),
      parameters: {'company': company, 'goal': goal},
    );
    if (rows.isEmpty) throw const OperationDenied();
    final row = rows.single;
    if (fields['scope_kind'] != row[0] ||
        fields['employee_id'] != row[1] ||
        fields['team_id'] != row[2] ||
        fields['branch_id'] != row[3]) {
      throw const OperationConflict();
    }
  }

  Future<int> _nextActualSequence(Session tx, String company, String goal) async {
    final rows = await tx.execute(
      Sql.named('''SELECT COALESCE(MAX(actual_sequence),0)+1
        FROM hr.employee_goal_actual
        WHERE company_id=CAST(@company AS uuid) AND goal_id=CAST(@goal AS uuid)'''),
      parameters: {'company': company, 'goal': goal},
    );
    return rows.single[0] as int;
  }

  Future<Map<String, dynamic>> _currentRevision(
    Session tx,
    String company,
    String goal,
    int revision,
  ) async {
    final rows = await tx.execute(
      Sql.named('''SELECT revision,title_ciphertext,description_ciphertext,
        period_start::text,period_end::text,effective_from::text,baseline::text,
        target::text,unit,direction,source_kind,weight_percent::text,
        owner_employee_id::text,created_by::text,created_at::text
        FROM hr.employee_goal_revision
        WHERE company_id=CAST(@company AS uuid) AND goal_id=CAST(@goal AS uuid)
          AND revision=@revision'''),
      parameters: {'company': company, 'goal': goal, 'revision': revision},
    );
    if (rows.isEmpty) throw const OperationConflict();
    final goalRow = await tx.execute(
      Sql.named('''SELECT employee_id::text FROM hr.employee_goal
        WHERE company_id=CAST(@company AS uuid) AND id=CAST(@goal AS uuid)'''),
      parameters: {'company': company, 'goal': goal},
    );
    final employee = goalRow.single[0] as String? ?? rows.single[12] as String;
    return _revisionMap(rows.single, company: company, employee: employee);
  }

  Future<Map<String, dynamic>> _revisionDetail(
    Session tx, {
    required String company,
    required String goal,
    required int revision,
    required String? employee,
  }) async {
    final rows = await tx.execute(
      Sql.named('''SELECT revision,title_ciphertext,description_ciphertext,
        period_start::text,period_end::text,effective_from::text,baseline::text,
        target::text,unit,direction,source_kind,weight_percent::text,
        owner_employee_id::text,created_by::text,created_at::text
        FROM hr.employee_goal_revision
        WHERE company_id=CAST(@company AS uuid) AND goal_id=CAST(@goal AS uuid)
          AND revision=@revision'''),
      parameters: {'company': company, 'goal': goal, 'revision': revision},
    );
    if (rows.isEmpty) throw const OperationDenied();
    final owner = rows.single[12] as String;
    return _revisionMap(rows.single, company: company, employee: employee ?? owner);
  }

  Future<Map<String, dynamic>> _revisionMap(
    List<dynamic> row, {
    required String company,
    required String employee,
  }) async => {
    'revision': row[0],
    'title': await _decryptText(row[1] as List<int>, company: company, employee: employee),
    if (row[2] != null)
      'description': await _decryptText(row[2] as List<int>, company: company, employee: employee),
    'period_start': row[3],
    'period_end': row[4],
    'effective_from': row[5],
    'baseline': row[6],
    'target': row[7],
    'unit': row[8],
    'direction': row[9],
    'source_kind': row[10],
    'weight_percent': row[11],
    'owner_employee_id': row[12],
    'created_by': row[13],
    'created_at': row[14],
  };

  Future<List<String>> _participantIds(
    Session tx, {
    required String company,
    required String goal,
    required int revision,
  }) async {
    final rows = await tx.execute(
      Sql.named('''SELECT employee_id::text FROM hr.employee_goal_revision_participant
        WHERE company_id=CAST(@company AS uuid) AND goal_id=CAST(@goal AS uuid)
          AND revision=@revision ORDER BY employee_id'''),
      parameters: {'company': company, 'goal': goal, 'revision': revision},
    );
    return rows.map((row) => row[0] as String).toList();
  }

  Future<List<Map<String, dynamic>>> _actualDetails(
    Session tx, {
    required String company,
    required String goal,
  }) async {
    final rows = await tx.execute(
      Sql.named('''SELECT a.id::text,a.revision,a.effective_on::text,a.actual::text,
        a.source_kind,a.source_reference,a.note_ciphertext,a.submitted_by::text,
        a.submitted_at::text,r.decision,r.reviewer_id::text,r.reviewed_at::text,
        r.note_ciphertext,rev.owner_employee_id::text
        FROM hr.employee_goal_actual a
        LEFT JOIN hr.employee_goal_review r ON r.company_id=a.company_id
          AND r.goal_id=a.goal_id AND r.actual_id=a.id
        JOIN hr.employee_goal_revision rev ON rev.company_id=a.company_id
          AND rev.goal_id=a.goal_id AND rev.revision=a.revision
        WHERE a.company_id=CAST(@company AS uuid) AND a.goal_id=CAST(@goal AS uuid)
        ORDER BY a.actual_sequence'''),
      parameters: {'company': company, 'goal': goal},
    );
    return [
      for (final row in rows)
        {
          'actual_id': row[0],
          'revision_version': row[1],
          'effective_on': row[2],
          'actual': row[3],
          'source': row[4],
          if (row[5] != null) 'source_reference': row[5],
          'submitted_by': row[7],
          'submitted_at': row[8],
          'decision': row[9],
          'reviewer_id': row[10],
          'reviewed_at': row[11],
          if (row[12] != null) 'review_note': await _decryptText(
            row[12] as List<int>, company: company, employee: row[13] as String),
          if (row[6] != null) 'note': await _decryptText(
            row[6] as List<int>, company: company, employee: row[13] as String),
        },
    ];
  }

  Future<List<int>> _encryptText(
    String value, {
    required String company,
    required String employee,
  }) async => cipher.encrypt({'value': value}, company: company, employee: employee);

  Future<String> _decryptText(
    List<int> value, {
    required String company,
    required String employee,
  }) async {
    final decoded = await cipher.decrypt(value, company: company, employee: employee);
    final text = decoded['value'];
    if (text is! String) throw const FormatException('Invalid encrypted goal field.');
    return text;
  }

  Future<void> _insertRevision(
    Session tx, {
    required String company,
    required String goal,
    required int revision,
    required String actor,
    required Map<String, dynamic> fields,
    required List<int> titleCiphertext,
    required List<int>? descriptionCiphertext,
  }) async {
    await tx.execute(
      Sql.named('''INSERT INTO hr.employee_goal_revision(company_id,goal_id,
        revision,title_ciphertext,description_ciphertext,period_start,period_end,
        effective_from,baseline,target,unit,direction,source_kind,weight_percent,
        owner_employee_id,created_by)
        VALUES(CAST(@company AS uuid),CAST(@goal AS uuid),@revision,@title,
          @description,CAST(@period_start AS date),CAST(@period_end AS date),
          CAST(@effective_from AS date),CAST(@baseline AS numeric),
          CAST(@target AS numeric),@unit,@direction,'manual',CAST(@weight AS numeric),
          CAST(@owner AS uuid),CAST(@actor AS uuid))'''),
      parameters: {
        'company': company, 'goal': goal, 'revision': revision,
        'title': titleCiphertext, 'description': descriptionCiphertext,
        'period_start': fields['period_start'], 'period_end': fields['period_end'],
        'effective_from': fields['effective_from'], 'baseline': fields['baseline'],
        'target': fields['target'], 'unit': fields['unit'],
        'direction': fields['direction'], 'weight': fields['weight_percent'],
        'owner': fields['owner_employee_id'], 'actor': actor,
      },
    );
  }

  Future<void> _insertParticipants(
    Session tx, {
    required String company,
    required String goal,
    required int revision,
    required String actor,
    required List<String> participantIds,
  }) async {
    for (final employee in participantIds) {
      await tx.execute(
        Sql.named('''INSERT INTO hr.employee_goal_revision_participant(
          company_id,goal_id,revision,employee_id,created_by)
          VALUES(CAST(@company AS uuid),CAST(@goal AS uuid),@revision,
            CAST(@employee AS uuid),CAST(@actor AS uuid))'''),
        parameters: {'company': company, 'goal': goal, 'revision': revision,
          'employee': employee, 'actor': actor},
      );
    }
  }

  Future<void> _appendEvent(
    Session tx,
    String company,
    String goal,
    String actor,
    int version,
    String type,
    String operation,
    Map<String, Object?> details,
  ) async {
    await tx.execute(
      Sql.named('''INSERT INTO hr.employee_goal_event(company_id,goal_id,
        version,event_type,actor_id,details,operation_id)
        VALUES(CAST(@company AS uuid),CAST(@goal AS uuid),@version,@type,
          CAST(@actor AS uuid),CAST(@details AS jsonb),CAST(@operation AS uuid))'''),
      parameters: {'company': company, 'goal': goal, 'version': version,
        'type': type, 'actor': actor, 'details': jsonEncode(details),
        'operation': operation},
    );
  }

  Future<void> _audit(
    Session tx,
    String company,
    String actor,
    String goal,
    String action,
    Map<String, Object?> details,
  ) async {
    await tx.execute(
      Sql.named('''INSERT INTO hr.audit_event(company_id,user_id,action,
        resource_id,details) VALUES(CAST(@company AS uuid),CAST(@actor AS uuid),
        @action,CAST(@goal AS uuid),CAST(@details AS jsonb))'''),
      parameters: {'company': company, 'actor': actor, 'action': action,
        'goal': goal, 'details': jsonEncode(details)},
    );
  }

  Future<void> _actor(Session tx, String actor) async {
    await tx.execute(
      Sql.named("SELECT set_config('hr.actor_id',@actor,true)"),
      parameters: {'actor': actor},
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

  String _historyTime(Map<String, dynamic> item) =>
      (item['recorded_at'] ?? item['submitted_at'] ??
          item['reviewed_at'] ?? item['occurred_at']) as String;
}

final class _LockedGoal {
  const _LockedGoal(this.status, this.version, this.currentRevision);
  final String status;
  final int version;
  final int currentRevision;
}
