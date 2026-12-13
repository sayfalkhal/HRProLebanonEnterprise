import 'dart:convert';
import 'dart:math';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';

final class TravelRequests {
  TravelRequests(this.pool) : operations = IdempotentOperations(pool);

  final Pool<void> pool;
  final IdempotentOperations operations;

  Future<Map<String, bool>> capabilities({
    required String actor,
    required String company,
    String? branch,
  }) => pool.runTx((tx) async {
    await _setActor(tx, actor);
    return _capabilities(tx, actor, company, branch);
  });

  Future<Map<String, bool>> _capabilities(
    Session tx,
    String actor,
    String company,
    String? branch,
  ) async {
    final row = (await tx.execute(
      Sql.named('''
        SELECT EXISTS (SELECT 1 FROM hr.app_user u
            WHERE u.id=CAST(@actor AS uuid) AND u.disabled_at IS NULL),
          hr.travel_scope_access(CAST(@company AS uuid),CAST(@branch AS uuid),'travel.read'),
          hr.travel_scope_access(CAST(@company AS uuid),CAST(@branch AS uuid),'travel.manage'),
          hr.travel_scope_access(CAST(@company AS uuid),CAST(@branch AS uuid),'travel.review')
      '''),
      parameters: {'actor': actor, 'company': company, 'branch': branch},
    )).single;
    final active = row[0] == true;
    return {
      'can_read': active && row[1] == true,
      'can_manage': active && row[2] == true,
      'can_review': active && row[3] == true,
    };
  }

  Future<Map<String, dynamic>> branches({
    required String actor,
    required String company,
  }) => pool.runTx((tx) async {
    await _setActor(tx, actor);
    final rows = await tx.execute(
      Sql.named('SELECT id::text,code,name_ar,name_en,name_fr FROM hr.travel_manage_branches(CAST(@company AS uuid))'),
      parameters: {'company': company},
    );
    final companyManage = (await tx.execute(
      Sql.named('SELECT hr.can_access(CAST(@company AS uuid),\'travel.manage\')'),
      parameters: {'company': company},
    )).single.first == true;
    if (!companyManage && rows.isEmpty) throw const OperationDenied();
    return {
      'branches': [
        for (final row in rows)
          {'id': row[0], 'code': row[1], 'name_ar': row[2],
            'name_en': row[3], 'name_fr': row[4]},
      ],
      'capabilities': {
        'can_manage_company': companyManage,
        'can_manage_branch': rows.isNotEmpty,
      },
    };
  });

  Future<Map<String, dynamic>> reviewers({
    required String actor,
    required String company,
    String? branch,
  }) => pool.runTx((tx) async {
    await _requireScope(tx, actor, company, branch, 'travel.manage');
    final rows = await tx.execute(
      Sql.named('''
        SELECT user_id::text,username FROM hr.travel_eligible_reviewers(
          CAST(@company AS uuid),CAST(@branch AS uuid))
      '''),
      parameters: {'company': company, 'branch': branch},
    );
    return {
      'reviewers': [
        for (final row in rows) {'user_id': row[0], 'username': row[1]},
      ],
      'capabilities': {'can_manage': true},
    };
  });

  Future<Map<String, dynamic>> policies({
    required String actor,
    required String company,
    String? branch,
  }) => pool.runTx((tx) async {
    await _requireScope(tx, actor, company, branch, 'travel.manage');
    final rows = await tx.execute(
      Sql.named('''
        SELECT id::text,branch_id::text,reviewer_user_ids::text,version,
          created_at::text,updated_at::text
        FROM hr.travel_approval_policy
        WHERE company_id=CAST(@company AS uuid)
          AND branch_id IS NOT DISTINCT FROM CAST(@branch AS uuid)
      '''),
      parameters: {'company': company, 'branch': branch},
    );
    return {
      'policies': [for (final row in rows) _policy(row)],
      'capabilities': {'can_manage': true},
    };
  });

  Future<Map<String, dynamic>> createPolicy({
    required String actor,
    required String company,
    required String operation,
    required String? branch,
    required List<String> reviewers,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'travel.manage',
    scopePermissions: const ['travel.manage'],
    scopeBranches: branch == null ? null : [branch],
    canonicalInput: jsonEncode([
      'travel.policy.create', branch, reviewers,
    ]),
    mutate: (tx) async {
      final id = _uuidV4();
      final rows = await tx.execute(
        Sql.named('''
          INSERT INTO hr.travel_approval_policy(company_id,id,branch_id,
            reviewer_user_ids,created_by)
          VALUES(CAST(@company AS uuid),CAST(@id AS uuid),CAST(@branch AS uuid),
            CAST(@reviewers AS uuid[]),CAST(@actor AS uuid))
          RETURNING id::text,branch_id::text,reviewer_user_ids::text,version,
            created_at::text,updated_at::text
        '''),
        parameters: {
          'company': company, 'id': id, 'branch': branch,
          'reviewers': reviewers, 'actor': actor,
        },
      );
      await _policyEvent(
        tx, company, id, branch, reviewers, actor, operation,
        'policy_created', 1,
      );
      return {'policy': _policy(rows.single)};
    },
  );

  Future<Map<String, dynamic>> updatePolicy({
    required String actor,
    required String company,
    required String id,
    required String operation,
    required int version,
    required String? branch,
    required List<String> reviewers,
  }) {
    String? scopeBranch;
    return operations.apply(
      actor: actor,
      company: company,
      operation: operation,
      permission: 'travel.manage',
      scopePermissions: const ['travel.manage'],
      resolveScopeBranches: (tx) async {
        final current = await tx.execute(
          Sql.named('''
            SELECT branch_id::text FROM hr.travel_approval_policy
            WHERE company_id=CAST(@company AS uuid) AND id=CAST(@id AS uuid)
          '''),
          parameters: {'company': company, 'id': id},
        );
        if (current.isEmpty) throw const OperationDenied();
        scopeBranch = current.single[0] as String?;
        if (scopeBranch != branch) throw const OperationConflict();
        return scopeBranch == null ? null : [scopeBranch!];
      },
      canonicalInput: jsonEncode([
        'travel.policy.update', id, version, branch, reviewers,
      ]),
      mutate: (tx) async {
        final rows = await tx.execute(
          Sql.named('''
            UPDATE hr.travel_approval_policy
            SET reviewer_user_ids=CAST(@reviewers AS uuid[]),version=version+1,
              last_changed_by=CAST(@actor AS uuid),updated_at=now()
            WHERE company_id=CAST(@company AS uuid) AND id=CAST(@id AS uuid)
              AND branch_id IS NOT DISTINCT FROM CAST(@branch AS uuid)
              AND version=@version
            RETURNING id::text,branch_id::text,reviewer_user_ids::text,version,
              created_at::text,updated_at::text
          '''),
          parameters: {
            'company': company, 'id': id, 'branch': branch,
            'version': version, 'reviewers': reviewers, 'actor': actor,
          },
        );
        if (rows.isEmpty) throw const OperationConflict();
        await _policyEvent(
          tx, company, id, branch, reviewers, actor, operation, 'policy_updated',
          rows.single[3] as int,
        );
        return {'policy': _policy(rows.single)};
      },
    );
  }

  Future<Map<String, dynamic>> listEmployee({
    required String actor,
    required String company,
    required String employee,
  }) => pool.runTx((tx) async {
    await _setActor(tx, actor);
    final sensitive = await tx.execute(
      Sql.named('''
        SELECT branch_id::text FROM hr.lock_authorized_employee(
          CAST(@company AS uuid),CAST(@employee AS uuid),
          ARRAY['employee.read_sensitive']::text[])
      '''),
      parameters: {'company': company, 'employee': employee},
    );
    if (sensitive.isEmpty) throw const OperationDenied();
    final branch = sensitive.single[0] as String?;
    await _requireScope(tx, actor, company, branch, 'travel.manage');
    final rows = await tx.execute(
      Sql.named('''
        SELECT id::text,employee_id::text,branch_id::text,destination,
          business_purpose,departure_on::text,return_on::text,project_id::text,
          cost_center_id::text,estimated_amount::text,estimated_currency,status,
          version,current_revision,created_by::text,submitted_by::text,
          created_at::text,updated_at::text
        FROM hr.travel_request WHERE company_id=CAST(@company AS uuid)
          AND employee_id=CAST(@employee AS uuid)
          AND hr.travel_scope_access(company_id,branch_id,'travel.manage')
        ORDER BY created_at DESC,id
      '''),
      parameters: {'company': company, 'employee': employee},
    );
    return {
      'requests': [for (final row in rows) _request(row)],
      'capabilities': await _capabilities(tx, actor, company, branch),
    };
  });

  Future<Map<String, dynamic>> readSubjects({
    required String actor,
    required String company,
  }) => pool.runTx((tx) async {
    await _setActor(tx, actor);
    final rows = await tx.execute(
      Sql.named('''
        SELECT employee_id::text,employee_no
        FROM hr.travel_read_subjects(CAST(@company AS uuid))
        ORDER BY employee_no,employee_id
      '''),
      parameters: {'company': company},
    );
    return {
      'subjects': [
        for (final row in rows) {'id': row[0], 'employee_no': row[1]},
      ],
    };
  });

  Future<Map<String, dynamic>> listEmployeeRead({
    required String actor,
    required String company,
    required String employee,
  }) => pool.runTx((tx) async {
    await _setActor(tx, actor);
    final allowed = await tx.execute(
      Sql.named('''
        SELECT EXISTS (
          SELECT 1 FROM hr.travel_read_subjects(CAST(@company AS uuid)) s
          WHERE s.employee_id=CAST(@employee AS uuid)
        )
      '''),
      parameters: {'company': company, 'employee': employee},
    );
    if (allowed.single[0] != true) throw const OperationDenied();
    final rows = await tx.execute(
      Sql.named('''
        SELECT id::text,employee_id::text,branch_id::text,destination,
          business_purpose,departure_on::text,return_on::text,project_id::text,
          cost_center_id::text,estimated_amount::text,estimated_currency,status,
          version,current_revision,created_by::text,submitted_by::text,
          created_at::text,updated_at::text
        FROM hr.travel_request WHERE company_id=CAST(@company AS uuid)
          AND employee_id=CAST(@employee AS uuid)
          AND hr.travel_scope_access(company_id,branch_id,'travel.read')
          AND CASE WHEN branch_id IS NULL
            THEN hr.can_access(company_id,'employee.read_sensitive')
            ELSE hr.can_access_branch(company_id,branch_id,'employee.read_sensitive')
          END
        ORDER BY created_at DESC,id
      '''),
      parameters: {'company': company, 'employee': employee},
    );
    return {
      'requests': [for (final row in rows) _request(row)],
      'capabilities': {'can_read': true},
    };
  });

  Future<Map<String, dynamic>> reviewQueue({
    required String actor,
    required String company,
    String? branch,
  }) => pool.runTx((tx) async {
    await _requireScope(tx, actor, company, branch, 'travel.review');
    await _requireSensitiveScope(tx, actor, company, branch);
    final rows = await tx.execute(
      Sql.named('''
        SELECT r.id::text,r.employee_id::text,r.branch_id::text,r.destination,
          r.business_purpose,r.departure_on::text,r.return_on::text,
          r.estimated_amount::text,r.estimated_currency,r.version,s.step_number
        FROM hr.travel_request r
        JOIN hr.travel_approval_step s ON s.company_id=r.company_id
          AND s.request_id=r.id AND s.employee_id=r.employee_id
          AND s.revision=r.current_revision
        WHERE r.company_id=CAST(@company AS uuid)
          AND r.branch_id IS NOT DISTINCT FROM CAST(@branch AS uuid)
          AND r.status='pending_approval'
          AND s.reviewer_user_id=CAST(@actor AS uuid)
          AND CASE WHEN r.branch_id IS NULL
            THEN hr.can_access(r.company_id,'employee.read_sensitive')
            ELSE hr.can_access_branch(r.company_id,r.branch_id,'employee.read_sensitive')
          END
          AND NOT EXISTS (SELECT 1 FROM hr.travel_approval_decision d
            WHERE d.company_id=s.company_id AND d.request_id=s.request_id
              AND d.revision=s.revision AND d.step_number=s.step_number)
          AND NOT EXISTS (SELECT 1 FROM hr.travel_approval_step earlier
            WHERE earlier.company_id=s.company_id AND earlier.request_id=s.request_id
              AND earlier.revision=s.revision AND earlier.step_number<s.step_number
              AND NOT EXISTS (SELECT 1 FROM hr.travel_approval_decision d
                WHERE d.company_id=earlier.company_id AND d.request_id=earlier.request_id
                  AND d.revision=earlier.revision AND d.step_number=earlier.step_number
                  AND d.decision='approved'))
        ORDER BY r.departure_on,r.id
      '''),
      parameters: {'company': company, 'branch': branch, 'actor': actor},
    );
    return {
      'requests': [
        for (final row in rows)
          {'id': row[0], 'employee_id': row[1], 'branch_id': row[2],
            'destination': row[3], 'business_purpose': row[4],
            'departure_on': row[5], 'return_on': row[6],
            'estimated_amount': row[7], 'estimated_currency': row[8],
            'version': row[9], 'current_step': row[10]},
      ],
      'capabilities': {'can_review': true},
    };
  });

  Future<Map<String, dynamic>> getRequest({
    required String actor,
    required String company,
    required String id,
  }) => pool.runTx((tx) async {
    await _setActor(tx, actor);
    final rows = await tx.execute(
      Sql.named('''
        SELECT id::text,employee_id::text,branch_id::text,destination,
          business_purpose,departure_on::text,return_on::text,project_id::text,
          cost_center_id::text,estimated_amount::text,estimated_currency,status,
          version,current_revision,created_by::text,submitted_by::text,
          created_at::text,updated_at::text,current_policy_id::text,
          current_policy_version
        FROM hr.travel_request WHERE company_id=CAST(@company AS uuid)
          AND id=CAST(@id AS uuid)
        FOR SHARE
      '''),
      parameters: {'company': company, 'id': id},
    );
    if (rows.isEmpty) throw const OperationDenied();
    final request = _request(rows.single);
    await _requireSensitiveScope(
      tx, actor, company, request['branch_id'] as String?,
    );
    await _requireAnyScope(
      tx, actor, company, request['branch_id'] as String?,
      const ['travel.read','travel.manage','travel.review'],
    );
    final revisions = await tx.execute(
      Sql.named('''
        SELECT revision,revision_kind,branch_id::text,destination,
          business_purpose,departure_on::text,return_on::text,project_id::text,
          cost_center_id::text,estimated_amount::text,estimated_currency,
          approval_policy_id::text,approval_policy_version,submitted_by::text,
          created_by::text,created_at::text
        FROM hr.travel_request_revision
        WHERE company_id=CAST(@company AS uuid)
          AND request_id=CAST(@id AS uuid)
          AND employee_id=CAST(@employee AS uuid)
        ORDER BY revision
      '''),
      parameters: {
        'company': company, 'id': id, 'employee': request['employee_id'],
      },
    );
    final approvals = await tx.execute(
      Sql.named('''
        SELECT s.revision,s.step_number,s.reviewer_user_id::text,
          d.decision,d.reason,d.actor_id::text,d.decided_at::text
        FROM hr.travel_approval_step s
        LEFT JOIN hr.travel_approval_decision d
          ON d.company_id=s.company_id AND d.request_id=s.request_id
          AND d.revision=s.revision AND d.step_number=s.step_number
        WHERE s.company_id=CAST(@company AS uuid) AND s.request_id=CAST(@id AS uuid)
        ORDER BY s.revision DESC,s.step_number
      '''),
      parameters: {'company': company, 'id': id},
    );
    final events = await tx.execute(
      Sql.named('''
        SELECT version,event,actor_id::text,details::text,occurred_at::text
        FROM hr.travel_event WHERE company_id=CAST(@company AS uuid)
          AND request_id=CAST(@id AS uuid) ORDER BY version
      '''),
      parameters: {'company': company, 'id': id},
    );
    return {
      'request': request,
      'revisions': [
        for (final row in revisions)
          {
            'revision': row[0], 'revision_kind': row[1],
            'branch_id': row[2], 'destination': row[3],
            'business_purpose': row[4], 'departure_on': row[5],
            'return_on': row[6], 'project_id': row[7],
            'cost_center_id': row[8], 'estimated_amount': row[9],
            'estimated_currency': row[10], 'approval_policy_id': row[11],
            'approval_policy_version': row[12], 'submitted_by': row[13],
            'created_by': row[14], 'created_at': row[15],
          },
      ],
      'approval_steps': [
        for (final row in approvals)
          {'revision': row[0], 'step_number': row[1],
            'reviewer_user_id': row[2], 'decision': row[3],
            'reason': row[4], 'actor_id': row[5], 'decided_at': row[6]},
      ],
      'events': [
        for (final row in events)
          {'version': row[0], 'event': row[1], 'actor_id': row[2],
            'details': jsonDecode(row[3] as String), 'occurred_at': row[4]},
      ],
      'capabilities': await _capabilities(
        tx, actor, company, request['branch_id'] as String?,
      ),
    };
  });

  Future<Map<String, dynamic>> createRequest({
    required String actor,
    required String company,
    required String operation,
    required String employee,
    required Map<String, dynamic> fields,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'travel.manage',
    scopePermissions: const ['travel.manage', 'employee.read_sensitive'],
    resolveScopeBranches: (tx) async {
      final branch = fields['branch_id'] as String?;
      final employeeScope = await tx.execute(
        Sql.named('''
          SELECT branch_id::text FROM hr.lock_authorized_employee(
            CAST(@company AS uuid),CAST(@employee AS uuid),
            ARRAY['employee.read_sensitive']::text[])
        '''),
        parameters: {'company': company, 'employee': employee},
      );
      if (employeeScope.isEmpty ||
          (employeeScope.single[0] as String?) != branch) {
        throw const OperationDenied();
      }
      await _requireSensitiveScope(tx, actor, company, branch);
      return branch == null ? null : [branch];
    },
    canonicalInput: jsonEncode(['travel.request.create', employee, fields]),
    mutate: (tx) async {
      if (fields['status'] != 'draft') {
        throw const FormatException('Travel request must start as draft');
      }
      final id = _uuidV4();
      final rows = await tx.execute(
        Sql.named('''
          INSERT INTO hr.travel_request(company_id,id,employee_id,branch_id,
            destination,business_purpose,departure_on,return_on,project_id,
            cost_center_id,estimated_amount,estimated_currency,status,version,
            current_revision,current_revision_kind,created_by,submitted_by,
            last_changed_by,created_operation)
          VALUES(CAST(@company AS uuid),CAST(@id AS uuid),CAST(@employee AS uuid),
            CAST(@branch AS uuid),@destination,@purpose,CAST(@departure AS date),
            CAST(@return AS date),CAST(@project AS uuid),CAST(@costCenter AS uuid),
            CAST(@amount AS numeric),@currency,'draft',1,1,'draft',
            CAST(@actor AS uuid),NULL,CAST(@actor AS uuid),
            CAST(@operation AS uuid))
          RETURNING id::text,employee_id::text,branch_id::text,destination,
            business_purpose,departure_on::text,return_on::text,project_id::text,
            cost_center_id::text,estimated_amount::text,estimated_currency,status,
            version,current_revision,created_by::text,submitted_by::text,
            created_at::text,updated_at::text
        '''),
        parameters: {
          'company': company, 'id': id, 'employee': employee,
          'branch': fields['branch_id'], 'destination': fields['destination'],
          'purpose': fields['business_purpose'], 'departure': fields['departure_on'],
          'return': fields['return_on'], 'project': fields['project_id'],
          'costCenter': fields['cost_center_id'], 'amount': fields['estimated_amount'],
          'currency': fields['estimated_currency'], 'actor': actor,
          'operation': operation,
        },
      );
      final record = _request(rows.single);
      await _revision(tx, company, record, actor, operation, 'draft');
      await _event(tx, company, id, employee, actor, operation,
        'request_created', 1);
      return {'request': record};
    },
  );

  Future<Map<String, dynamic>> updateDraft({
    required String actor,
    required String company,
    required String id,
    required String operation,
    required int version,
    required String employee,
    required Map<String, dynamic> fields,
  }) => _requestMutation(
    actor: actor, company: company, id: id, operation: operation,
    permission: 'travel.manage',
    targetBranch: fields['branch_id'] as String?,
    includeTargetBranch: true,
    canonicalInput: jsonEncode(['travel.request.update', id, version, employee, fields]),
    mutate: (tx, current) async {
      if (current['status'] != 'draft' || current['version'] != version ||
          fields['status'] != 'draft' || current['employee_id'] != employee) {
        throw const OperationConflict();
      }
      final updated = await _advanceRequest(tx, company, id, actor, version,
        fields: fields, status: 'draft', revisionKind: 'draft');
      await _revision(tx, company, updated, actor, operation, 'draft');
      await _event(tx, company, id, current['employee_id'] as String,
        actor, operation, 'request_updated', updated['version'] as int);
      return {'request': updated};
    },
  );

  Future<Map<String, dynamic>> submit({
    required String actor,
    required String company,
    required String id,
    required String operation,
    required int version,
  }) => _requestMutation(
    actor: actor, company: company, id: id, operation: operation,
    permission: 'travel.manage',
    canonicalInput: jsonEncode(['travel.request.submit', id, version]),
    mutate: (tx, current) async {
      if (current['status'] != 'draft' || current['version'] != version) {
        throw const OperationConflict();
      }
      return {'request': await _submitInTransaction(
        tx, actor, company, operation, current,
      )};
    },
  );

  Future<Map<String, dynamic>> cancel({
    required String actor,
    required String company,
    required String id,
    required String operation,
    required int version,
  }) => _requestMutation(
    actor: actor, company: company, id: id, operation: operation,
    permission: 'travel.manage',
    canonicalInput: jsonEncode(['travel.request.cancel', id, version]),
    mutate: (tx, current) async {
      if (!{'draft','pending_approval'}.contains(current['status']) ||
          current['version'] != version) throw const OperationConflict();
      final updated = await _setStatus(
        tx, company, id, actor, version, 'cancelled',
      );
      await _event(tx, company, id, current['employee_id'] as String,
        actor, operation, 'request_cancelled', updated['version'] as int);
      return {'request': updated};
    },
  );

  Future<Map<String, dynamic>> decide({
    required String actor,
    required String company,
    required String id,
    required String operation,
    required int version,
    required String decision,
    required String? reason,
  }) => _requestMutation(
    actor: actor, company: company, id: id, operation: operation,
    permission: 'travel.review',
    canonicalInput: jsonEncode([
      'travel.request.decision', id, version, decision, reason,
    ]),
    mutate: (tx, current) async {
      if (current['status'] != 'pending_approval' ||
          current['version'] != version) throw const OperationConflict();
      final revision = current['current_revision'] as int;
      final next = await tx.execute(
        Sql.named('''
          SELECT s.step_number FROM hr.travel_approval_step s
          WHERE s.company_id=CAST(@company AS uuid) AND s.request_id=CAST(@id AS uuid)
            AND s.revision=@revision
            AND NOT EXISTS (SELECT 1 FROM hr.travel_approval_decision d
              WHERE d.company_id=s.company_id AND d.request_id=s.request_id
                AND d.revision=s.revision AND d.step_number=s.step_number)
          ORDER BY s.step_number LIMIT 1
        '''),
        parameters: {'company': company, 'id': id, 'revision': revision},
      );
      if (next.isEmpty) throw const OperationConflict();
      final step = next.single[0] as int;
      final expected = await tx.execute(
        Sql.named('''
          SELECT reviewer_user_id::text FROM hr.travel_approval_step
          WHERE company_id=CAST(@company AS uuid) AND request_id=CAST(@id AS uuid)
            AND revision=@revision AND step_number=@step
        '''),
        parameters: {'company': company, 'id': id, 'revision': revision, 'step': step},
      );
      if (expected.single[0] != actor) throw const OperationDenied();
      if (decision == 'rejected' && (reason == null || reason.trim().isEmpty)) {
        throw const FormatException('Reject reason required');
      }
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.travel_approval_decision(company_id,employee_id,request_id,
            revision,step_number,decision,reason,actor_id,operation_id)
          VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),CAST(@id AS uuid),
            @revision,@step,@decision,@reason,CAST(@actor AS uuid),CAST(@operation AS uuid))
        '''),
        parameters: {
          'company': company, 'employee': current['employee_id'], 'id': id,
          'revision': revision, 'step': step, 'decision': decision,
          'reason': reason, 'actor': actor, 'operation': operation,
        },
      );
      if (decision == 'rejected') {
        final isAmendment = current['current_revision_kind'] != 'submission';
        final nextStatus = isAmendment ? 'approved' : 'rejected';
        final updated = isAmendment
            ? await _rejectAmendment(tx, company, id, actor, version, revision)
            : await _setStatus(tx, company, id, actor, version, nextStatus);
        final event = isAmendment ? 'amendment_rejected' : 'request_rejected';
        await _event(tx, company, id, current['employee_id'] as String,
          actor, operation, event, updated['version'] as int,
          details: {'reason': reason});
        return {'request': updated};
      }
      final pending = await tx.execute(
        Sql.named('''
          SELECT EXISTS (SELECT 1 FROM hr.travel_approval_step s
            WHERE s.company_id=CAST(@company AS uuid) AND s.request_id=CAST(@id AS uuid)
              AND s.revision=@revision AND NOT EXISTS (
                SELECT 1 FROM hr.travel_approval_decision d
                WHERE d.company_id=s.company_id AND d.request_id=s.request_id
                  AND d.revision=s.revision AND d.step_number=s.step_number))
        '''),
        parameters: {'company': company, 'id': id, 'revision': revision},
      );
      if (pending.single[0] == true) {
        final updated = await _setStatus(
          tx, company, id, actor, version, 'pending_approval',
        );
        await _event(tx, company, id, current['employee_id'] as String,
          actor, operation, 'approval_approved', updated['version'] as int);
        return {'request': updated};
      }
      final cancellation = current['current_revision_kind'] == 'cancellation';
      final updated = await _setStatus(
        tx, company, id, actor, version, cancellation ? 'cancelled' : 'approved',
      );
      await _event(tx, company, id, current['employee_id'] as String,
        actor, operation, cancellation ? 'request_cancelled' :
          current['current_revision_kind'] == 'submission'
            ? 'request_approved' : 'amendment_approved',
        updated['version'] as int);
      return {'request': updated};
    },
  );

  Future<Map<String, dynamic>> amend({
    required String actor,
    required String company,
    required String id,
    required String operation,
    required int version,
    required Map<String, dynamic> fields,
    required String kind,
  }) => _requestMutation(
    actor: actor, company: company, id: id, operation: operation,
    permission: 'travel.manage',
    targetBranch: kind == 'amendment' ? fields['branch_id'] as String? : null,
    includeTargetBranch: kind == 'amendment',
    canonicalInput: jsonEncode(['travel.request.amend', id, version, kind, fields]),
    mutate: (tx, current) async {
      if (current['status'] != 'approved' || current['version'] != version ||
          !{'amendment','cancellation'}.contains(kind) ||
          (kind == 'amendment' && fields['branch_id'] != current['branch_id'])) {
        throw const OperationConflict();
      }
      final policy = await _policyAndReviewers(tx, actor, company, current);
      final amendmentFields = kind == 'cancellation'
          ? {
              'branch_id': current['branch_id'],
              'destination': current['destination'],
              'business_purpose': current['business_purpose'],
              'departure_on': current['departure_on'],
              'return_on': current['return_on'],
              'project_id': current['project_id'],
              'cost_center_id': current['cost_center_id'],
              'estimated_amount': current['estimated_amount'],
              'estimated_currency': current['estimated_currency'],
            }
          : fields;
      final updated = await _advanceRequest(tx, company, id, actor, version,
        fields: amendmentFields, status: 'pending_approval', revisionKind: kind,
        policyId: policy['id'] as String,
        policyVersion: policy['version'] as int, recordSubmitter: true);
      await _revision(tx, company, updated, actor, operation, kind);
      final pending = await _insertSteps(
        tx, company, actor, updated, policy['reviewers'] as List<String>,
      );
      await _event(tx, company, id, current['employee_id'] as String,
        actor, operation, 'amendment_submitted', pending['version'] as int);
      return {'request': pending};
    },
  );

  Future<Map<String, dynamic>> _requestMutation({
    required String actor,
    required String company,
    required String id,
    required String operation,
    required String permission,
    required String canonicalInput,
    String? targetBranch,
    bool includeTargetBranch = false,
    required Future<Map<String, dynamic>> Function(
      Session tx, Map<String, dynamic> current,
    ) mutate,
  }) {
    String? branch;
    return operations.apply(
      actor: actor,
      company: company,
      operation: operation,
      permission: permission,
      scopePermissions: [permission, 'employee.read_sensitive'],
      resolveScopeBranches: (tx) async {
        final rows = await tx.execute(
          Sql.named('''
            SELECT employee_id::text,branch_id::text FROM hr.travel_request
            WHERE company_id=CAST(@company AS uuid) AND id=CAST(@id AS uuid)
          '''),
          parameters: {'company': company, 'id': id},
        );
        if (rows.isEmpty) throw const OperationDenied();
        branch = rows.single[1] as String?;
        await _requireSensitiveScope(tx, actor, company, branch);
        if (includeTargetBranch && (branch == null || targetBranch == null)) {
          return null;
        }
        final branches = <String>{
          if (branch != null) branch!,
          if (includeTargetBranch && targetBranch != null) targetBranch,
        };
        return branches.isEmpty ? null : branches.toList();
      },
      canonicalInput: canonicalInput,
      mutate: (tx) async {
        final rows = await tx.execute(
          Sql.named('''
            SELECT id::text,employee_id::text,branch_id::text,destination,
              business_purpose,departure_on::text,return_on::text,project_id::text,
              cost_center_id::text,estimated_amount::text,estimated_currency,status,
              version,current_revision,created_by::text,submitted_by::text,
              created_at::text,updated_at::text,current_revision_kind
            FROM hr.travel_request WHERE company_id=CAST(@company AS uuid)
              AND id=CAST(@id AS uuid) FOR UPDATE
          '''),
          parameters: {'company': company, 'id': id},
        );
        if (rows.isEmpty) throw const OperationDenied();
        final current = _request(rows.single);
        current['current_revision_kind'] = rows.single[18];
        return await mutate(tx, current);
      },
    );
  }

  Future<Map<String, dynamic>> _submitInTransaction(
    Session tx,
    String actor,
    String company,
    String operation,
    Map<String, dynamic> current,
  ) async {
    final fields = {
      'branch_id': current['branch_id'], 'destination': current['destination'],
      'business_purpose': current['business_purpose'],
      'departure_on': current['departure_on'], 'return_on': current['return_on'],
      'project_id': current['project_id'], 'cost_center_id': current['cost_center_id'],
      'estimated_amount': current['estimated_amount'],
      'estimated_currency': current['estimated_currency'],
    };
    final policy = await _policyAndReviewers(tx, actor, company, current);
    final updated = await _advanceRequest(
      tx, company, current['id'] as String, actor, current['version'] as int,
      fields: fields, status: 'pending_approval', revisionKind: 'submission',
      policyId: policy['id'] as String,
      policyVersion: policy['version'] as int,
      recordSubmitter: true,
    );
    await _revision(tx, company, updated, actor, operation, 'submission');
    final result = await _insertSteps(
      tx, company, actor, updated, policy['reviewers'] as List<String>,
    );
    await _event(tx, company, current['id'] as String,
      current['employee_id'] as String, actor, operation,
      'request_submitted', result['version'] as int);
    return result;
  }

  Future<Map<String, dynamic>> _policyAndReviewers(
    Session tx,
    String actor,
    String company,
    Map<String, dynamic> request,
  ) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT id::text,version,reviewer_user_ids::text FROM hr.travel_approval_policy
        WHERE company_id=CAST(@company AS uuid)
          AND branch_id IS NOT DISTINCT FROM CAST(@branch AS uuid)
        FOR SHARE
      '''),
      parameters: {'company': company, 'branch': request['branch_id']},
    );
    if (rows.isEmpty) throw const OperationConflict();
    final policy = rows.single;
    final reviewerIds = _uuidArray(policy[2] as String);
    if (reviewerIds.length < 2 || reviewerIds.contains(actor)) {
      throw const OperationConflict();
    }
    for (final reviewer in reviewerIds) {
      final allowed = await tx.execute(
        Sql.named('''
          SELECT hr.travel_user_has_permission(CAST(@reviewer AS uuid),
            CAST(@company AS uuid),CAST(@branch AS uuid),'travel.review')
        '''),
        parameters: {
          'reviewer': reviewer, 'company': company,
          'branch': request['branch_id'],
        },
      );
      if (allowed.single[0] != true) throw const OperationConflict();
    }
    return {
      'id': policy[0] as String,
      'version': policy[1] as int,
      'reviewers': reviewerIds,
    };
  }

  Future<Map<String, dynamic>> _insertSteps(
    Session tx,
    String company,
    String actor,
    Map<String, dynamic> request,
    List<String> reviewerIds,
  ) async {
    for (var i = 0; i < reviewerIds.length; i++) {
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.travel_approval_step(company_id,employee_id,request_id,
            revision,step_number,reviewer_user_id,created_by)
          VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),CAST(@id AS uuid),
            @revision,@step,CAST(@reviewer AS uuid),CAST(@actor AS uuid))
        '''),
        parameters: {
          'company': company, 'employee': request['employee_id'],
          'id': request['id'], 'revision': request['current_revision'],
          'step': i + 1, 'reviewer': reviewerIds[i], 'actor': actor,
        },
      );
    }
    return request;
  }

  Future<Map<String, dynamic>> _advanceRequest(
    Session tx,
    String company,
    String id,
    String actor,
    int version, {
    required Map<String, dynamic> fields,
    required String status,
    required String revisionKind,
    String? policyId,
    int? policyVersion,
    bool recordSubmitter = false,
  }) async {
    final rows = await tx.execute(
      Sql.named('''
        UPDATE hr.travel_request SET branch_id=CAST(@branch AS uuid),
          destination=@destination,business_purpose=@purpose,
          departure_on=CAST(@departure AS date),return_on=CAST(@return AS date),
          project_id=CAST(@project AS uuid),cost_center_id=CAST(@costCenter AS uuid),
          estimated_amount=CAST(@amount AS numeric),estimated_currency=@currency,
          status=@status,version=version+1,current_revision=current_revision+1,
          current_revision_kind=@kind,last_changed_by=CAST(@actor AS uuid),
          submitted_by=CASE WHEN @recordSubmitter
            THEN CAST(@actor AS uuid) ELSE submitted_by END,
          current_policy_id=CAST(@policy AS uuid),current_policy_version=@policyVersion,
          updated_at=now()
        WHERE company_id=CAST(@company AS uuid) AND id=CAST(@id AS uuid)
          AND version=@version
        RETURNING id::text,employee_id::text,branch_id::text,destination,
          business_purpose,departure_on::text,return_on::text,project_id::text,
          cost_center_id::text,estimated_amount::text,estimated_currency,status,
          version,current_revision,created_by::text,submitted_by::text,
          created_at::text,updated_at::text,current_policy_id::text,
          current_policy_version
      '''),
      parameters: {
        'company': company, 'id': id, 'version': version,
        'branch': fields['branch_id'], 'destination': fields['destination'],
        'purpose': fields['business_purpose'], 'departure': fields['departure_on'],
        'return': fields['return_on'], 'project': fields['project_id'],
        'costCenter': fields['cost_center_id'], 'amount': fields['estimated_amount'],
        'currency': fields['estimated_currency'], 'status': status,
        'kind': revisionKind, 'actor': actor,
        'policy': policyId, 'policyVersion': policyVersion,
        'recordSubmitter': recordSubmitter,
      },
    );
    if (rows.isEmpty) throw const OperationConflict();
    final result = _request(rows.single);
    result['current_revision_kind'] = revisionKind;
    result['current_policy_id'] = rows.single[18];
    result['current_policy_version'] = rows.single[19];
    return result;
  }

  Future<Map<String, dynamic>> _setStatus(
    Session tx,
    String company,
    String id,
    String actor,
    int version,
    String status,
  ) async {
    final rows = await tx.execute(
      Sql.named('''
        UPDATE hr.travel_request SET status=@status,version=version+1,
          last_changed_by=CAST(@actor AS uuid),updated_at=now()
        WHERE company_id=CAST(@company AS uuid) AND id=CAST(@id AS uuid)
          AND version=@version
        RETURNING id::text,employee_id::text,branch_id::text,destination,
          business_purpose,departure_on::text,return_on::text,project_id::text,
          cost_center_id::text,estimated_amount::text,estimated_currency,status,
          version,current_revision,created_by::text,submitted_by::text,
          created_at::text,updated_at::text
      '''),
      parameters: {
        'company': company, 'id': id, 'version': version,
        'status': status, 'actor': actor,
      },
    );
    if (rows.isEmpty) throw const OperationConflict();
    return _request(rows.single);
  }

  Future<Map<String, dynamic>> _rejectAmendment(
    Session tx,
    String company,
    String id,
    String actor,
    int version,
    int revision,
  ) async {
    final rows = await tx.execute(
      Sql.named('''
        UPDATE hr.travel_request r SET branch_id=prior.branch_id,
          destination=prior.destination,business_purpose=prior.business_purpose,
          departure_on=prior.departure_on,return_on=prior.return_on,
          project_id=prior.project_id,cost_center_id=prior.cost_center_id,
          estimated_amount=prior.estimated_amount,
          estimated_currency=prior.estimated_currency,
          submitted_by=prior.submitted_by,status='approved',
          version=version+1,last_changed_by=CAST(@actor AS uuid),updated_at=now()
        FROM hr.travel_request_revision prior
        WHERE r.company_id=CAST(@company AS uuid) AND r.id=CAST(@id AS uuid)
          AND r.version=@version AND r.current_revision=@revision
          AND prior.company_id=r.company_id AND prior.request_id=r.id
          AND prior.employee_id=r.employee_id AND prior.revision=@revision-1
        RETURNING r.id::text,r.employee_id::text,r.branch_id::text,r.destination,
          r.business_purpose,r.departure_on::text,r.return_on::text,r.project_id::text,
          r.cost_center_id::text,r.estimated_amount::text,r.estimated_currency,
          r.status,r.version,r.current_revision,r.created_by::text,r.submitted_by::text,
          r.created_at::text,r.updated_at::text
      '''),
      parameters: {
        'company': company, 'id': id, 'version': version,
        'revision': revision, 'actor': actor,
      },
    );
    if (rows.isEmpty) throw const OperationConflict();
    final result = _request(rows.single);
    result['current_revision_kind'] = 'amendment';
    return result;
  }

  Future<void> _revision(
    Session tx,
    String company,
    Map<String, dynamic> request,
    String actor,
    String operation,
    String kind,
  ) async {
    await tx.execute(
      Sql.named('''
        INSERT INTO hr.travel_request_revision(company_id,employee_id,request_id,
          revision,revision_kind,destination,business_purpose,departure_on,return_on,
          branch_id,project_id,cost_center_id,estimated_amount,estimated_currency,
          approval_policy_id,approval_policy_version,submitted_by,created_by,operation_id)
        VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),CAST(@id AS uuid),
          @revision,@kind,@destination,@purpose,CAST(@departure AS date),
          CAST(@return AS date),CAST(@branch AS uuid),CAST(@project AS uuid),
          CAST(@costCenter AS uuid),CAST(@amount AS numeric),@currency,
          CAST(@policy AS uuid),@policyVersion,CAST(@submittedBy AS uuid),
          CAST(@actor AS uuid),
          CAST(@operation AS uuid))
      '''),
      parameters: {
        'company': company, 'employee': request['employee_id'], 'id': request['id'],
        'revision': request['current_revision'], 'kind': kind,
        'destination': request['destination'], 'purpose': request['business_purpose'],
        'departure': request['departure_on'], 'return': request['return_on'],
        'branch': request['branch_id'], 'project': request['project_id'],
        'costCenter': request['cost_center_id'], 'amount': request['estimated_amount'],
        'currency': request['estimated_currency'], 'actor': actor,
        'policy': request['current_policy_id'],
        'policyVersion': request['current_policy_version'],
        'submittedBy': request['submitted_by'],
        'operation': operation,
      },
    );
  }

  Future<void> _event(
    Session tx,
    String company,
    String id,
    String employee,
    String actor,
    String operation,
    String event,
    int version, {
    Map<String, dynamic> details = const {},
  }) async {
    await tx.execute(
      Sql.named('''
        INSERT INTO hr.travel_event(company_id,employee_id,request_id,version,
          event,actor_id,operation_id,details)
        VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),CAST(@id AS uuid),
          @version,@event,CAST(@actor AS uuid),CAST(@operation AS uuid),CAST(@details AS jsonb))
      '''),
      parameters: {
        'company': company, 'employee': employee, 'id': id,
        'version': version, 'event': event, 'actor': actor,
        'operation': operation, 'details': jsonEncode(details),
      },
    );
  }

  Future<void> _policyEvent(
    Session tx,
    String company,
    String id,
    String? branch,
    List<String> reviewers,
    String actor,
    String operation,
    String event,
    int version,
  ) async {
    await tx.execute(
      Sql.named('''
        INSERT INTO hr.travel_policy_event(company_id,policy_id,branch_id,
          reviewer_user_ids,version,event,actor_id,operation_id)
        VALUES(CAST(@company AS uuid),CAST(@id AS uuid),CAST(@branch AS uuid),
          CAST(@reviewers AS uuid[]),@version,@event,CAST(@actor AS uuid),
          CAST(@operation AS uuid))
      '''),
      parameters: {
        'company': company, 'id': id, 'version': version,
        'branch': branch, 'reviewers': reviewers, 'event': event,
        'actor': actor, 'operation': operation,
      },
    );
  }

  Future<void> _requireSensitiveScope(
    Session tx,
    String actor,
    String company,
    String? branch,
  ) async {
    await _setActor(tx, actor);
    final rows = await tx.execute(
      Sql.named('''
        SELECT EXISTS (SELECT 1 FROM hr.app_user u
            WHERE u.id=CAST(@actor AS uuid) AND u.disabled_at IS NULL)
          AND CASE WHEN CAST(@branch AS uuid) IS NULL
            THEN hr.can_access(CAST(@company AS uuid),'employee.read_sensitive')
            ELSE hr.can_access_branch(CAST(@company AS uuid),CAST(@branch AS uuid),
              'employee.read_sensitive')
          END
      '''),
      parameters: {'actor': actor, 'company': company, 'branch': branch},
    );
    if (rows.single.first != true) throw const OperationDenied();
  }

  Future<void> _requireSensitiveEmployee(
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

  Future<void> _requireScope(
    Session tx,
    String actor,
    String company,
    String? branch,
    String permission,
  ) async {
    await _setActor(tx, actor);
    final rows = await tx.execute(
      Sql.named('''
        SELECT EXISTS (SELECT 1 FROM hr.app_user u
            WHERE u.id=CAST(@actor AS uuid) AND u.disabled_at IS NULL)
          AND hr.travel_scope_access(CAST(@company AS uuid),
            CAST(@branch AS uuid),@permission)
      '''),
      parameters: {
        'actor': actor, 'company': company, 'branch': branch,
        'permission': permission,
      },
    );
    if (rows.single.first != true) throw const OperationDenied();
  }

  Future<void> _requireAnyScope(
    Session tx,
    String actor,
    String company,
    String? branch,
    List<String> permissions,
  ) async {
    await _setActor(tx, actor);
    final rows = await tx.execute(
      Sql.named('''
        SELECT EXISTS (SELECT 1 FROM hr.app_user u
          WHERE u.id=CAST(@actor AS uuid) AND u.disabled_at IS NULL)
          AND EXISTS (SELECT 1 FROM unnest(CAST(@permissions AS text[])) p(permission)
            WHERE hr.travel_scope_access(CAST(@company AS uuid),
              CAST(@branch AS uuid),p.permission))
      '''),
      parameters: {
        'actor': actor, 'company': company, 'branch': branch,
        'permissions': permissions,
      },
    );
    if (rows.single.first != true) throw const OperationDenied();
  }

  Map<String, dynamic> _policy(ResultRow row) => {
    'id': row[0], 'branch_id': row[1],
    'reviewer_user_ids': _uuidArray(row[2] as String),
    'version': row[3], 'created_at': row[4], 'updated_at': row[5],
  };

  Map<String, dynamic> _request(ResultRow row) => {
    'id': row[0], 'employee_id': row[1], 'branch_id': row[2],
    'destination': row[3], 'business_purpose': row[4],
    'departure_on': row[5], 'return_on': row[6], 'project_id': row[7],
    'cost_center_id': row[8], 'estimated_amount': row[9],
    'estimated_currency': row[10], 'status': row[11], 'version': row[12],
    'current_revision': row[13], 'created_by': row[14], 'submitted_by': row[15],
    'created_at': row[16], 'updated_at': row[17],
  };

  List<String> _uuidArray(String value) => value
      .replaceAll('{', '').replaceAll('}', '').split(',')
      .where((v) => v.isNotEmpty).map((v) => v.toLowerCase()).toList();

  String _uuidV4() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes.map((v) => v.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0,8)}-${hex.substring(8,12)}-'
        '${hex.substring(12,16)}-${hex.substring(16,20)}-'
        '${hex.substring(20)}';
  }
}
