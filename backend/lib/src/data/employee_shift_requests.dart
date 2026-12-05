import 'dart:convert';
import 'dart:math';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import '../application/work_schedule_on_date.dart';
import '../data/attendance_company_lock.dart';
import '../security/field_cipher.dart';
import 'employee_work_schedules.dart';

final class ShiftRequestNotFound implements Exception {
  const ShiftRequestNotFound();
}

final class ShiftRequestTargetUnavailable implements Exception {
  const ShiftRequestTargetUnavailable();
}

final class ShiftPolicyNotFound implements Exception {
  const ShiftPolicyNotFound();
}

final class EmployeeShiftRequests {
  EmployeeShiftRequests(this.pool, this.cipher, this.schedules)
    : operations = IdempotentOperations(pool);

  final Pool<void> pool;
  final FieldCipher cipher;
  final EmployeeWorkSchedules schedules;
  final IdempotentOperations operations;

  Future<Map<String, dynamic>> policies({
    required String actor,
    required String company,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    final rows = await tx.execute(
      Sql.named('''
        SELECT p.id::text,p.branch_id::text,p.version,p.active,
          coalesce(jsonb_agg(jsonb_build_object(
            'step',s.step,'reviewer_user_id',s.reviewer_user_id::text)
            ORDER BY s.step) FILTER (WHERE s.step IS NOT NULL),'[]'::jsonb)::text
        FROM hr.employee_shift_approval_policy p
        LEFT JOIN hr.employee_shift_approval_policy_stage s
          ON s.company_id=p.company_id AND s.policy_id=p.id
        WHERE p.company_id=CAST(@company AS uuid)
        GROUP BY p.company_id,p.id
        ORDER BY p.branch_id NULLS FIRST,p.id
      '''),
      parameters: {'company': company},
    );
    return {'policies': [
      for (final row in rows)
        {
          'id': row[0], 'branch_id': row[1], 'version': row[2],
          'active': row[3], 'stages': jsonDecode(row[4] as String),
        },
    ]};
  });

  Future<String?> policyBranch({
    required String actor,
    required String company,
    required String id,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    final rows = await tx.execute(
      Sql.named('''
        SELECT branch_id::text FROM hr.employee_shift_approval_policy
        WHERE company_id=CAST(@company AS uuid) AND id=CAST(@id AS uuid)
      '''),
      parameters: {'company': company, 'id': id},
    );
    if (rows.isEmpty) throw const ShiftPolicyNotFound();
    return rows.single[0] as String?;
  });

  Future<Map<String, dynamic>> eligibleReviewers({
    required String actor,
    required String company,
    required String? branch,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    final requestedScope = await tx.execute(
      Sql.named('''
        SELECT CASE WHEN CAST(@branch AS text)='company' THEN NULL
          ELSE CAST(@branch AS uuid) END
      '''),
      parameters: {'branch': branch},
    );
    final scope = requestedScope.single[0] as String?;
    final authority = await tx.execute(
      Sql.named('''
        SELECT CASE WHEN CAST(@branch AS uuid) IS NULL
          THEN hr.can_access(CAST(@company AS uuid),'employee.manage')
            AND hr.can_access(CAST(@company AS uuid),'employee.read_sensitive')
          ELSE hr.can_access_branch(CAST(@company AS uuid),CAST(@branch AS uuid),
              'employee.manage')
            AND hr.can_access_branch(CAST(@company AS uuid),CAST(@branch AS uuid),
              'employee.read_sensitive') END
      '''),
      parameters: {'company': company, 'branch': scope},
    );
    if (authority.single[0] != true) throw const OperationDenied();
    final rows = await tx.execute(
      Sql.named('''
        SELECT u.id::text,u.username
        FROM hr.app_user u JOIN hr.membership m ON m.user_id=u.id
          AND m.company_id=CAST(@company AS uuid)
        WHERE u.disabled_at IS NULL
          AND hr.employee_shift_user_has_scope_permission(
            CAST(@company AS uuid),u.id,CAST(@branch AS uuid),'employee.manage')
          AND hr.employee_shift_user_has_scope_permission(
            CAST(@company AS uuid),u.id,CAST(@branch AS uuid),'employee.read_sensitive')
        ORDER BY u.username,u.id
      '''),
      parameters: {'company': company, 'branch': scope},
    );
    return {'reviewers': [
      for (final row in rows) {'user_id': row[0], 'display_name': row[1]},
    ]};
  });

  Future<Map<String, dynamic>> savePolicy({
    required String actor,
    required String company,
    required String operation,
    required String? id,
    required String? branch,
    required int? version,
    required bool active,
    required List<String> reviewers,
  }) {
    final reviewerIds = reviewers.map((id) => id.toLowerCase()).toList();
    if (reviewerIds.isEmpty || reviewerIds.length > 32 ||
        reviewerIds.toSet().length != reviewerIds.length ||
        reviewerIds.any((id) => !RegExp(
          r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
        ).hasMatch(id))) {
      throw const FormatException('Invalid shift approval stages');
    }
    if ((id == null) != (version == null) || (version != null && version < 1)) {
      throw const FormatException('Invalid shift approval policy version');
    }
    final branchId = branch?.toLowerCase();
    if (branchId != null && !RegExp(
      r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
    ).hasMatch(branchId)) {
      throw const FormatException('Invalid policy branch');
    }
    return operations.apply(
      actor: actor,
      company: company,
      operation: operation,
      permission: 'employee.manage',
      scopeBranches: branchId == null ? null : [branchId],
      scopePermissions: const ['employee.manage', 'employee.read_sensitive'],
      canonicalInput: jsonEncode([
        'employee.shift_approval_policy.save',id,branchId,version,active,reviewerIds,
      ]),
      mutate: (tx) async {
        final reviewerRows = await tx.execute(
          Sql.named('''
            SELECT reviewer.user_id FROM unnest(CAST(@reviewers AS uuid[]))
              AS reviewer(user_id)
            WHERE NOT hr.employee_shift_user_has_scope_permission(
              CAST(@company AS uuid),reviewer.user_id,CAST(@branch AS uuid),
              'employee.manage')
              OR NOT hr.employee_shift_user_has_scope_permission(
              CAST(@company AS uuid),reviewer.user_id,CAST(@branch AS uuid),
              'employee.read_sensitive')
          '''),
          parameters: {'company': company, 'branch': branchId, 'reviewers': reviewerIds},
        );
        if (reviewerRows.isNotEmpty) throw const FormatException(
          'A reviewer lacks current authority for this scope',
        );
        final policyId = id ?? _uuidV4();
        if (id == null) {
          final inserted = await tx.execute(
            Sql.named('''
              INSERT INTO hr.employee_shift_approval_policy(
                company_id,id,branch_id,version,active,created_by,updated_by)
              VALUES(CAST(@company AS uuid),CAST(@id AS uuid),CAST(@branch AS uuid),
                1,@active,CAST(@actor AS uuid),CAST(@actor AS uuid))
              RETURNING version
            '''),
            parameters: {
              'company': company,'id': policyId,'branch': branchId,
              'active': active,'actor': actor,
            },
          );
          if (inserted.isEmpty) throw const OperationConflict();
        } else {
          final updated = await tx.execute(
            Sql.named('''
              UPDATE hr.employee_shift_approval_policy SET version=version+1,
                active=@active,updated_by=CAST(@actor AS uuid),updated_at=now()
              WHERE company_id=CAST(@company AS uuid) AND id=CAST(@id AS uuid)
                AND branch_id IS NOT DISTINCT FROM CAST(@branch AS uuid)
                AND version=@version
              RETURNING version
            '''),
            parameters: {
              'company': company,'id': policyId,'branch': branchId,
              'version': version,'active': active,'actor': actor,
            },
          );
          if (updated.isEmpty) throw const OperationConflict();
          await tx.execute(
            Sql.named('''DELETE FROM hr.employee_shift_approval_policy_stage
              WHERE company_id=CAST(@company AS uuid)
                AND policy_id=CAST(@id AS uuid)'''),
            parameters: {'company': company, 'id': policyId},
          );
        }
        for (var index = 0; index < reviewerIds.length; index++) {
          await tx.execute(
            Sql.named('''
              INSERT INTO hr.employee_shift_approval_policy_stage(
                company_id,policy_id,step,reviewer_user_id)
              VALUES(CAST(@company AS uuid),CAST(@id AS uuid),@step,
                CAST(@reviewer AS uuid))
            '''),
            parameters: {
              'company': company,'id': policyId,'step': index + 1,
              'reviewer': reviewerIds[index],
            },
          );
        }
        final selected = await tx.execute(
          Sql.named('''
            SELECT p.id::text,p.branch_id::text,p.version,p.active,
              coalesce(jsonb_agg(jsonb_build_object(
                'step',s.step,'reviewer_user_id',s.reviewer_user_id::text)
                ORDER BY s.step) FILTER (WHERE s.step IS NOT NULL),'[]'::jsonb)::text
            FROM hr.employee_shift_approval_policy p
            LEFT JOIN hr.employee_shift_approval_policy_stage s
              ON s.company_id=p.company_id AND s.policy_id=p.id
            WHERE p.company_id=CAST(@company AS uuid) AND p.id=CAST(@id AS uuid)
            GROUP BY p.company_id,p.id
          '''),
          parameters: {'company': company, 'id': policyId},
        );
        final row = selected.single;
        final policy = {
          'id': row[0], 'branch_id': row[1], 'version': row[2],
          'active': row[3], 'stages': jsonDecode(row[4] as String),
        };
        await tx.execute(
          Sql.named('''
            INSERT INTO hr.employee_shift_approval_policy_event(
              company_id,policy_id,actor_id,operation_id,version,action,details)
            VALUES(CAST(@company AS uuid),CAST(@id AS uuid),CAST(@actor AS uuid),
              CAST(@operation AS uuid),@version,@action,CAST(@details AS jsonb))
          '''),
          parameters: {
            'company': company,'id': policyId,'actor': actor,'operation': operation,
            'version': row[2],'action': id == null ? 'created' : 'updated',
            'details': jsonEncode({'active': active, 'stages': policy['stages']}),
          },
        );
        await tx.execute(
          Sql.named('''
            INSERT INTO hr.audit_event(company_id,user_id,action,resource_id,details)
            VALUES(CAST(@company AS uuid),CAST(@actor AS uuid),
              'employee.shift_approval_policy.${id == null ? 'created' : 'updated'}',
              CAST(@id AS uuid),CAST(@details AS jsonb))
          '''),
          parameters: {
            'company': company,'actor': actor,'id': policyId,
            'details': jsonEncode({'branch_id': branchId,'version': row[2],
              'active': active,'stage_count': reviewerIds.length}),
          },
        );
        return {'policy': policy};
      },
    );
  }

  Future<Map<String, dynamic>> reviewQueue({
    required String actor,
    required String company,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    final rows = await tx.execute(
      Sql.named('''
        SELECT r.id::text,r.requester_employee_id::text,r.kind,
          r.effective_on::text,r.status,r.version,r.requester_employee_no,
          r.peer_employee_no,r.requester_branch_id::text,r.peer_branch_id::text,
          r.policy_snapshot::text,d.branch_order,d.step,
          (SELECT count(*) FROM hr.employee_shift_approval_decision all_steps
            WHERE all_steps.company_id=r.company_id AND all_steps.request_id=r.id
              AND all_steps.branch_order=d.branch_order),
          (SELECT count(*) FROM hr.employee_shift_approval_decision completed
            WHERE completed.company_id=r.company_id AND completed.request_id=r.id
              AND completed.branch_order=d.branch_order
              AND completed.decision IS NOT NULL),
          r.proposed_change_ciphertext,
          CASE WHEN r.requester_branch_id IS NULL
            THEN hr.can_access(r.company_id,'employee.read_sensitive')
            ELSE hr.can_access_branch(r.company_id,r.requester_branch_id,
              'employee.read_sensitive') END
          AND CASE WHEN r.peer_employee_id IS NULL THEN true
            WHEN r.peer_branch_id IS NULL
              THEN hr.can_access(r.company_id,'employee.read_sensitive')
            ELSE hr.can_access_branch(r.company_id,r.peer_branch_id,
              'employee.read_sensitive') END AS can_read_change,
          CASE WHEN r.requester_branch_id IS NULL
            THEN hr.can_access(r.company_id,'employee.read_sensitive')
            ELSE hr.can_access_branch(r.company_id,r.requester_branch_id,
              'employee.read_sensitive') END AS can_read_requester,
          CASE WHEN r.peer_employee_id IS NULL THEN true
            WHEN r.peer_branch_id IS NULL
              THEN hr.can_access(r.company_id,'employee.read_sensitive')
            ELSE hr.can_access_branch(r.company_id,r.peer_branch_id,
              'employee.read_sensitive') END AS can_read_peer
        FROM hr.employee_shift_request r
        JOIN hr.employee_shift_approval_decision d
          ON d.company_id=r.company_id AND d.request_id=r.id
        WHERE r.company_id=CAST(@company AS uuid)
          AND r.status IN ('pending','peer_accepted','review')
          AND r.approval_policy_complete
          AND d.decision IS NULL AND d.reviewer_user_id=CAST(@actor AS uuid)
          AND CASE WHEN d.branch_id IS NULL
            THEN hr.can_access(r.company_id,'employee.manage')
              AND hr.can_access(r.company_id,'employee.read_sensitive')
            ELSE hr.can_access_branch(r.company_id,d.branch_id,'employee.manage')
              AND hr.can_access_branch(r.company_id,d.branch_id,'employee.read_sensitive')
          END
          AND (hr.employee_identity_subject(r.company_id) IS NULL OR
            r.requester_employee_id IS DISTINCT FROM
              hr.employee_identity_subject(r.company_id))
          AND (r.peer_employee_id IS NULL OR
            hr.employee_identity_subject(r.company_id) IS NULL OR
            r.peer_employee_id IS DISTINCT FROM
              hr.employee_identity_subject(r.company_id))
          AND NOT EXISTS (SELECT 1 FROM hr.employee_shift_approval_decision prior
            WHERE prior.company_id=d.company_id AND prior.request_id=d.request_id
              AND (prior.branch_order<d.branch_order OR
                (prior.branch_order=d.branch_order AND prior.step<d.step))
              AND prior.decision IS DISTINCT FROM 'approved')
          AND NOT EXISTS (SELECT 1 FROM hr.employee_shift_approval_decision stale
            LEFT JOIN hr.employee_shift_approval_policy p
              ON p.company_id=stale.company_id AND p.id=stale.policy_id
            WHERE stale.company_id=r.company_id AND stale.request_id=r.id
              AND (p.id IS NULL OR NOT p.active OR p.version<>stale.policy_version))
        ORDER BY r.effective_on,r.id,d.branch_order,d.step
      '''),
      parameters: {'company': company, 'actor': actor},
    );
    final requests = <Map<String, dynamic>>[];
    final seenRequests = <String>{};
    for (final row in rows) {
      if (!seenRequests.add(row[0] as String)) continue;
      final request = <String, dynamic>{
        'id': row[0], 'kind': row[2], 'effective_on': row[3],
        'status': row[4], 'version': row[5],
        'requester_employee_no': row[17] == true ? row[6] : null,
        if (row[7] != null)
          'peer_employee_no': row[18] == true ? row[7] : null,
        'branch_ids': [row[8], if (row[9] != null && row[9] != row[8]) row[9]],
        'approval_step': row[12],
        'approval_steps': row[13],
        'policy_versions': [
          for (final policy in (jsonDecode(row[10] as String) as List<dynamic>))
            {
              'branch_id': policy['branch_id'],
              'version': policy['policy_version'],
            },
        ],
      };
      if (row[15] != null && row[16] == true) {
        request['change'] = await cipher.decrypt(
          row[15] as List<int>, company: company, employee: row[1] as String,
        );
      }
      requests.add(request);
    }
    return {'requests': requests};
  });

  Future<Map<String, dynamic>> decide({
    required String actor,
    required String company,
    required String request,
    required String operation,
    required int version,
    required String decision,
    required String? reason,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    scopePermissions: const ['employee.manage', 'employee.read_sensitive'],
    resolveScopeBranches: (tx) async {
      final receipt = await tx.execute(
        Sql.named('''
          SELECT to_json(scope_branch_ids)::text FROM hr.operation_receipt
          WHERE company_id=CAST(@company AS uuid) AND user_id=CAST(@actor AS uuid)
            AND operation_id=CAST(@operation AS uuid)
            AND permission='employee.manage'
        '''),
        parameters: {'company': company, 'actor': actor, 'operation': operation},
      );
      if (receipt.isNotEmpty) {
        final storedScopes = jsonDecode(receipt.single[0] as String? ?? 'null');
        return storedScopes == null
            ? null
            : (storedScopes as List<dynamic>).cast<String>();
      }
      final rows = await tx.execute(
        Sql.named('''
          SELECT d.branch_id::text
          FROM hr.employee_shift_approval_decision d
          WHERE d.company_id=CAST(@company AS uuid)
            AND d.request_id=CAST(@request AS uuid)
            AND d.reviewer_user_id=CAST(@actor AS uuid) AND d.decision IS NULL
            AND NOT EXISTS (SELECT 1 FROM hr.employee_shift_approval_decision prior
              WHERE prior.company_id=d.company_id AND prior.request_id=d.request_id
                AND (prior.branch_order<d.branch_order OR
                  (prior.branch_order=d.branch_order AND prior.step<d.step))
                AND prior.decision IS DISTINCT FROM 'approved')
          ORDER BY d.branch_order,d.step LIMIT 1
        '''),
        parameters: {'company': company, 'request': request, 'actor': actor},
      );
      if (rows.isEmpty) throw const ShiftRequestNotFound();
      final branch = rows.single[0] as String?;
      return branch == null ? null : [branch.toLowerCase()];
    },
    canonicalInput: jsonEncode([
      'employee.shift_request.approval_decision',request,version,decision,reason,
    ]),
    mutate: (tx) async {
      if (decision != 'approved' && decision != 'rejected') {
        throw const FormatException('Invalid shift approval decision');
      }
      if (decision == 'rejected' && (reason == null || reason.trim().isEmpty)) {
        throw const FormatException('Shift rejection reason required');
      }
      await lockAttendanceCompany(tx, company);
      final requests = await tx.execute(
        Sql.named('''
          SELECT id::text,requester_employee_id::text,requester_employee_no,
            requester_branch_id::text,requester_employee_version,
            peer_employee_id::text,peer_employee_no,peer_branch_id::text,
            peer_employee_version,kind,effective_on::text,status,version,
            proposed_change_ciphertext,proposed_reason,policy_snapshot::text,
            approval_policy_complete,approval_step,peer_decision
          FROM hr.employee_shift_request
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@request AS uuid)
          FOR UPDATE
        '''),
        parameters: {'company': company, 'request': request},
      );
      if (requests.isEmpty) throw const ShiftRequestNotFound();
      final row = requests.single;
      if (row[12] != version ||
          !{'pending','peer_accepted','review'}.contains(row[11]) ||
          (row[9] == 'swap' && row[11] == 'pending') ||
          (row[9] == 'swap' && row[18] != 'accepted') ||
          row[16] != true) throw const OperationConflict();
      final currentSubject = await tx.execute(
        Sql.named('''SELECT hr.employee_identity_subject(CAST(@company AS uuid))::text'''),
        parameters: {'company': company},
      );
      final subject = currentSubject.single[0] as String?;
      if (subject != null && (subject == row[1] || subject == row[5])) {
        throw const OperationDenied();
      }

      final approvalRows = await tx.execute(
        Sql.named('''
          SELECT d.id,d.branch_order,d.branch_id::text,d.policy_id::text,
            d.policy_version,d.step,d.reviewer_user_id::text,d.decision,
            p.version,p.active
          FROM hr.employee_shift_approval_decision d
          LEFT JOIN hr.employee_shift_approval_policy p
            ON p.company_id=d.company_id AND p.id=d.policy_id
          WHERE d.company_id=CAST(@company AS uuid)
            AND d.request_id=CAST(@request AS uuid)
          ORDER BY d.branch_order,d.step
          FOR UPDATE OF d
        '''),
        parameters: {'company': company, 'request': request},
      );
      if (approvalRows.isEmpty || approvalRows.any((step) =>
          step[8] != step[4] || step[9] != true)) {
        throw const OperationConflict();
      }
      final lockedPolicies = await tx.execute(
        Sql.named('''
          SELECT p.id::text,p.version,p.active
          FROM hr.employee_shift_approval_policy p
          WHERE p.company_id=CAST(@company AS uuid)
            AND p.id=ANY(CAST(@policies AS uuid[]))
          ORDER BY p.id FOR SHARE
        '''),
        parameters: {
          'company': company,
          'policies': approvalRows.map((step) => step[3] as String).toSet().toList(),
        },
      );
      if (lockedPolicies.length != approvalRows
              .map((step) => step[3]).toSet().length ||
          lockedPolicies.any((policy) => policy[2] != true) ||
          lockedPolicies.any((policy) => approvalRows.any((step) =>
              step[3] == policy[0] && step[4] != policy[1]))) {
        throw const OperationConflict();
      }
      final nextIndex = approvalRows.indexWhere((step) => step[7] == null);
      if (nextIndex < 0) throw const OperationConflict();
      final next = approvalRows[nextIndex];
      if (next[6] != actor) throw const OperationDenied();
      final earlier = approvalRows.where((step) {
        final before = (step[1] as int) < (next[1] as int) ||
            (step[1] == next[1] && (step[5] as int) < (next[5] as int));
        return before && step[7] != 'approved';
      });
      if (earlier.isNotEmpty) throw const OperationConflict();
      final updatedApproval = await tx.execute(
        Sql.named('''
          UPDATE hr.employee_shift_approval_decision SET decision=@decision,
            reason=@reason,actor_id=CAST(@actor AS uuid),
            operation_id=CAST(@operation AS uuid),decided_at=clock_timestamp()
          WHERE id=@id AND decision IS NULL
          RETURNING id
        '''),
        parameters: {
          'id': next[0], 'decision': decision, 'reason': reason,
          'actor': actor, 'operation': operation,
        },
      );
      if (updatedApproval.isEmpty) throw const OperationConflict();
      final completedCount = approvalRows
          .where((step) => step[7] != null).length + 1;
      if (decision == 'rejected') {
        return _updateApprovalStatus(
          tx, company, request, version, 'rejected', completedCount,
        );
      }
      final remaining = approvalRows.where((step) =>
          step[7] == null && step[0] != next[0]).isNotEmpty;
      if (remaining) {
        return _updateApprovalStatus(
          tx, company, request, version, 'review', completedCount,
        );
      }
      final employeeIds = <String>[
        row[1] as String,
        if (row[5] != null) row[5] as String,
      ];
      final applyContext = await tx.execute(
        Sql.named('''SELECT hr.begin_employee_shift_request_apply(
          CAST(@company AS uuid),CAST(@request AS uuid))'''),
        parameters: {'company': company, 'request': request},
      );
      if (applyContext.single[0] != true) throw const OperationConflict();
      final employees = await _lockApprovedEmployees(tx, company, employeeIds);
      if (employees.length != employeeIds.length) throw const OperationConflict();
      final date = row[10] as String;
      final requester = employees[row[1] as String]!;
      final requesterSchedule = await schedules.scheduleForShiftRequest(
        transaction: tx, company: company, employee: row[1] as String, date: date,
      );
      if (requester['status'] != 'active' || requester['archived_at'] != null ||
          requester['branch_id'] != row[3] || requester['version'] != row[4] ||
          (requester['hire_date'] as String).compareTo(date) > 0 ||
          requesterSchedule == null) throw const OperationConflict();
      final weekday = DateTime.parse('${date}T00:00:00Z').weekday;
      var overnight = false;
      if (row[9] == 'swap') {
        final peer = employees[row[5] as String]!;
        final peerSchedule = await schedules.scheduleForShiftRequest(
          transaction: tx, company: company, employee: row[5] as String, date: date,
        );
        if (row[11] != 'peer_accepted' && row[11] != 'review' ||
            peer['status'] != 'active' || peer['archived_at'] != null ||
            peer['branch_id'] != row[7] || peer['version'] != row[8] ||
            (peer['hire_date'] as String).compareTo(date) > 0 ||
            !_isAssignedShift(requesterSchedule, weekday) ||
            !_isAssignedShift(peerSchedule, weekday)) {
          throw const OperationConflict();
        }
        overnight = requesterSchedule['ends_next_day'] == true ||
            peerSchedule?['ends_next_day'] == true;
        if (!await _dateOpen(tx, company, date, overnight)) {
          throw const OperationConflict();
        }
        final first = _schedulePayload(requesterSchedule!);
        final second = _schedulePayload(peerSchedule!);
        await schedules.applyApprovedShiftRequestChange(
          transaction: tx, actor: actor, company: company,
          employee: row[1] as String, version: row[4] as int,
          effectiveOn: date, schedule: second, overrideKind: 'work',
        );
        await schedules.applyApprovedShiftRequestChange(
          transaction: tx, actor: actor, company: company,
          employee: row[5] as String, version: row[8] as int,
          effectiveOn: date, schedule: first, overrideKind: 'work',
        );
      } else {
        final change = await cipher.decrypt(
          row[13] as List<int>,company: company,employee: row[1] as String,
        );
        final overrideKind = change['override_kind'] as String?;
        final schedulePayload = overrideKind == 'rest'
            ? <String, Object?>{'reason': row[14] as String}
            : Map<String, Object?>.from(change['schedule'] as Map);
        overnight = schedulePayload['ends_next_day'] == true;
        if (!await _dateOpen(tx, company, date, overnight)) {
          throw const OperationConflict();
        }
        await schedules.applyApprovedShiftRequestChange(
          transaction: tx, actor: actor, company: company,
          employee: row[1] as String, version: row[4] as int,
          effectiveOn: date, schedule: schedulePayload,
          overrideKind: overrideKind!,
        );
      }
      final applyCompleted = await tx.execute(
        Sql.named('''SELECT hr.complete_employee_shift_request_apply(
          CAST(@company AS uuid),CAST(@request AS uuid))'''),
        parameters: {'company': company, 'request': request},
      );
      if (applyCompleted.single[0] != true) throw const OperationConflict();
      final result = await _updateApprovalStatus(
        tx, company, request, version, 'approved', completedCount,
      );
      final applyEnded = await tx.execute(
        Sql.named('''SELECT hr.end_employee_shift_request_apply(
          CAST(@company AS uuid),CAST(@request AS uuid))'''),
        parameters: {'company': company, 'request': request},
      );
      if (applyEnded.single[0] != true) throw const OperationConflict();
      return result;
    },
  );

  Future<Map<String, dynamic>> _updateApprovalStatus(
    Session tx,
    String company,
    String request,
    int version,
    String status,
    int approvalStep,
  ) async {
    final rows = await tx.execute(
      Sql.named('''
        UPDATE hr.employee_shift_request SET status=@status,
          approval_step=@step,version=version+1,updated_at=now()
        WHERE company_id=CAST(@company AS uuid) AND id=CAST(@request AS uuid)
          AND version=@version
        RETURNING id::text,status,version,approval_step
      '''),
      parameters: {
        'company': company,'request': request,'version': version,
        'status': status,'step': approvalStep,
      },
    );
    if (rows.isEmpty) throw const OperationConflict();
    final row = rows.single;
    final total = await tx.execute(
      Sql.named('''SELECT count(*) FROM hr.employee_shift_approval_decision
        WHERE company_id=CAST(@company AS uuid) AND request_id=CAST(@request AS uuid)'''),
      parameters: {'company': company, 'request': request},
    );
    return {'request': {
      'id': row[0], 'status': row[1], 'version': row[2],
      'approval_step': row[3], 'approval_steps': total.single[0],
    }};
  }

  Future<Map<String, Map<String, dynamic>>> _lockApprovedEmployees(
    Session tx,
    String company,
    List<String> employees,
  ) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT e.id::text,e.employee_no,e.branch_id::text,e.version,e.status,
          e.hire_date::text,e.archived_at::text
        FROM hr.employee e
        WHERE e.company_id=CAST(@company AS uuid)
          AND e.id=ANY(CAST(@employees AS uuid[]))
          AND ((hr.employee_has_access(e.company_id,e.id,'employee.manage')
            AND hr.employee_has_access(e.company_id,e.id,'employee.read_sensitive'))
            OR hr.employee_shift_request_apply_allowed(e.company_id,e.id))
        ORDER BY e.id FOR UPDATE OF e
      '''),
      parameters: {'company': company, 'employees': employees},
    );
    return {
      for (final row in rows)
        row[0] as String: {
          'employee_no': row[1], 'branch_id': row[2], 'version': row[3],
          'status': row[4], 'hire_date': row[5], 'archived_at': row[6],
        },
    };
  }

  Map<String, Object?> _schedulePayload(Map<String, dynamic> schedule) {
    final payload = Map<String, Object?>.from(schedule)
      ..remove('effective_from')
      ..remove('override_kind');
    return payload;
  }

  Future<Map<String, dynamic>> mine({
    required String actor,
    required String company,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    final subject = await _subject(tx, company);
    final rows = await tx.execute(
      Sql.named('''
        SELECT id::text,kind,effective_on::text,status,version,
          created_at::text,updated_at::text,peer_employee_no,peer_decision,
          peer_reason,proposed_change_ciphertext
        FROM hr.employee_shift_request
        WHERE company_id=CAST(@company AS uuid)
          AND requester_employee_id=CAST(@subject AS uuid)
        ORDER BY created_at DESC,id DESC LIMIT 100
      '''),
      parameters: {'company': company, 'subject': subject},
    );
    final requests = <Map<String, dynamic>>[];
    for (final row in rows) {
      final item = <String, dynamic>{
        'id': row[0], 'kind': row[1], 'effective_on': row[2],
        'status': row[3], 'version': row[4], 'created_at': row[5],
        'updated_at': row[6],
      };
      if (row[7] != null) item['peer_employee_no'] = row[7];
      if (row[8] != null) item['peer_decision'] = row[8];
      if (row[9] != null) item['peer_reason'] = row[9];
      if (row[10] != null) {
        item['change'] = await cipher.decrypt(
          row[10] as List<int>, company: company, employee: subject,
        );
      }
      requests.add(item);
    }
    return {'requests': requests};
  });

  Future<Map<String, dynamic>> invitations({
    required String actor,
    required String company,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    final subject = await _subject(tx, company);
    final rows = await tx.execute(
      Sql.named('''
        SELECT id::text,effective_on::text,requester_employee_no,status,
          version,created_at::text
        FROM hr.employee_shift_request
        WHERE company_id=CAST(@company AS uuid)
          AND peer_employee_id=CAST(@subject AS uuid)
          AND kind='swap' AND status='pending'
        ORDER BY created_at,id LIMIT 100
      '''),
      parameters: {'company': company, 'subject': subject},
    );
    return {
      'invitations': [
        for (final row in rows)
          {
            'id': row[0], 'effective_on': row[1],
            'requester_employee_no': row[2], 'status': row[3],
            'version': row[4], 'created_at': row[5],
          },
      ],
    };
  });

  Future<Map<String, dynamic>> create({
    required String actor,
    required String company,
    required String operation,
    required String kind,
    required String effectiveOn,
    required Map<String, Object?>? change,
    required String? peerEmployee,
  }) async {
    final canonical = jsonEncode([
      'employee.shift_request.create',kind,effectiveOn,peerEmployee,
      if (change != null) cipher.fingerprint(jsonEncode(change)),
    ]);
    return operations.apply(
      actor: actor,
      company: company,
      operation: operation,
      permission: 'employee.self.shift_request',
      canonicalInput: canonical,
      authorizationGate: AuthorizationGate(
        company: company, actorIds: [actor], mode: AuthorizationGateMode.exclusive,
      ),
      mutate: (tx) async {
        await lockAttendanceCompany(tx, company);
        final subject = await _subject(tx, company);
        final ids = [subject, if (peerEmployee != null) peerEmployee];
        final employeeRows = await _lockEmployees(tx, company, ids);
        if (employeeRows.length != ids.length) {
          throw const ShiftRequestTargetUnavailable();
        }
        final requester = employeeRows[subject]!;
        if (requester['status'] != 'active' || requester['archived_at'] != null ||
            (requester['hire_date'] as String).compareTo(effectiveOn) > 0) {
          throw const ShiftRequestTargetUnavailable();
        }
        final requesterSchedule = await schedules.scheduleForShiftRequest(
          transaction: tx, company: company, employee: subject, date: effectiveOn,
        );
        if (requesterSchedule == null) throw const OperationConflict();

        Map<String, dynamic>? peer;
        Map<String, dynamic>? peerSchedule;
        if (kind == 'swap') {
          peer = employeeRows[peerEmployee]!;
          if (peer['status'] != 'active' || peer['archived_at'] != null ||
              (peer['hire_date'] as String).compareTo(effectiveOn) > 0) {
            throw const ShiftRequestTargetUnavailable();
          }
          peerSchedule = await schedules.scheduleForShiftRequest(
            transaction: tx, company: company, employee: peerEmployee!, date: effectiveOn,
          );
          final weekday = DateTime.parse('${effectiveOn}T00:00:00Z').weekday;
          if (!_isAssignedShift(peerSchedule, weekday) ||
              !_isAssignedShift(requesterSchedule, weekday)) {
            throw const OperationConflict();
          }
        }
        final overnight = kind == 'self_change'
            ? change?['schedule'] case final Map<String, dynamic> proposed
                ? proposed['ends_next_day'] == true
                : false
            : requesterSchedule['ends_next_day'] == true ||
                peerSchedule?['ends_next_day'] == true;
        if (!await _dateOpen(tx, company, effectiveOn, overnight)) {
          throw const OperationConflict();
        }

        final id = _uuidV4();
        final encrypted = change == null
            ? null
            : await cipher.encrypt(
                change.map((key, value) => MapEntry(key, value)),
                company: company,
                employee: subject,
              );
        final rows = await tx.execute(
          Sql.named('''
            INSERT INTO hr.employee_shift_request(
              company_id,id,requester_employee_id,requester_employee_no,
              requester_branch_id,requester_employee_version,peer_employee_id,
              peer_employee_no,peer_branch_id,peer_employee_version,kind,
              effective_on,proposed_change_ciphertext,proposed_reason,status,
              version,created_by)
            VALUES(CAST(@company AS uuid),CAST(@id AS uuid),
              CAST(@requester AS uuid),@requester_no,CAST(@requester_branch AS uuid),
              @requester_version,CAST(@peer AS uuid),@peer_no,CAST(@peer_branch AS uuid),
              @peer_version,@kind,CAST(@date AS date),@proposal,@reason,'pending',1,
              CAST(@actor AS uuid))
            RETURNING id::text,kind,effective_on::text,status,version,
              created_at::text,updated_at::text,approval_policy_complete
          '''),
          parameters: {
            'company': company, 'id': id, 'requester': subject,
            'requester_no': requester['employee_no'],
            'requester_branch': requester['branch_id'],
            'requester_version': requester['version'],
            'peer': peerEmployee, 'peer_no': peer?['employee_no'],
            'peer_branch': peer?['branch_id'], 'peer_version': peer?['version'],
            'kind': kind, 'date': effectiveOn, 'proposal': encrypted,
            'reason': change?['reason'],
            'actor': actor,
          },
        );
        final row = rows.single;
        if (row[7] != true) throw const OperationConflict();
        return {'request': {
          'id': row[0], 'kind': row[1], 'effective_on': row[2],
          'status': row[3], 'version': row[4], 'created_at': row[5],
          'updated_at': row[6],
        }};
      },
    );
  }

  Future<Map<String, dynamic>> respondToSwap({
    required String actor,
    required String company,
    required String request,
    required String operation,
    required int version,
    required String decision,
    required String? reason,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.self.shift_request',
    canonicalInput: jsonEncode([
      'employee.shift_request.peer_response',request,version,decision,reason,
    ]),
    authorizationGate: AuthorizationGate(
      company: company, actorIds: [actor], mode: AuthorizationGateMode.exclusive,
    ),
    mutate: (tx) async {
      await lockAttendanceCompany(tx, company);
      final subject = await _subject(tx, company);
      final rows = await tx.execute(
        Sql.named('''
          SELECT kind,requester_employee_id::text,requester_branch_id::text,
            requester_employee_version,peer_employee_id::text,peer_branch_id::text,
            peer_employee_version,effective_on::text,status,version
          FROM hr.employee_shift_request
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@request AS uuid)
            AND peer_employee_id=CAST(@subject AS uuid) AND kind='swap'
          FOR UPDATE
        '''),
        parameters: {'company': company, 'request': request, 'subject': subject},
      );
      if (rows.isEmpty) throw const ShiftRequestNotFound();
      final row = rows.single;
      if (row[8] != 'pending' || row[9] != version) {
        throw const OperationConflict();
      }
      final requesterId = row[1] as String;
      final peerId = row[4] as String;
      final snapshots = await _lockEmployees(tx, company, [requesterId, peerId]);
      final requester = snapshots[requesterId];
      final peer = snapshots[peerId];
      if (requester == null || peer == null ||
          requester['status'] != 'active' || peer['status'] != 'active' ||
          requester['archived_at'] != null || peer['archived_at'] != null ||
          requester['branch_id'] != row[2] || requester['version'] != row[3] ||
          peer['branch_id'] != row[5] || peer['version'] != row[6] ||
          (requester['hire_date'] as String).compareTo(row[7] as String) > 0 ||
          (peer['hire_date'] as String).compareTo(row[7] as String) > 0) {
        throw const OperationConflict();
      }
      final requesterSchedule = await schedules.scheduleForShiftRequest(
        transaction: tx, company: company, employee: requesterId,
        date: row[7] as String,
      );
      final peerSchedule = await schedules.scheduleForShiftRequest(
        transaction: tx, company: company, employee: peerId,
        date: row[7] as String,
      );
      final weekday = DateTime.parse('${row[7]}T00:00:00Z').weekday;
      if (!_isAssignedShift(requesterSchedule, weekday) ||
          !_isAssignedShift(peerSchedule, weekday) ||
          !await _dateOpen(tx, company, row[7] as String,
            requesterSchedule?['ends_next_day'] == true ||
                peerSchedule?['ends_next_day'] == true)) {
        throw const OperationConflict();
      }
      final nextStatus = decision == 'accepted' ? 'peer_accepted' : 'rejected';
      final changed = await tx.execute(
        Sql.named('''
          UPDATE hr.employee_shift_request SET status=@status,version=version+1,
            peer_decision=@decision,peer_reason=@reason,
            peer_responded_by=CAST(@actor AS uuid),peer_responded_at=now(),
            updated_at=now()
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@request AS uuid)
          RETURNING id::text,status,version,peer_decision
        '''),
        parameters: {
          'status': nextStatus, 'decision': decision, 'reason': reason,
          'actor': actor, 'company': company, 'request': request,
        },
      );
      final result = changed.single;
      return {'request': {
        'id': result[0], 'status': result[1], 'version': result[2],
        'peer_decision': result[3],
      }};
    },
  );

  Future<Map<String, dynamic>> withdraw({
    required String actor,
    required String company,
    required String request,
    required String operation,
    required int version,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.self.shift_request',
    canonicalInput: jsonEncode([
      'employee.shift_request.withdraw',request,version,
    ]),
    authorizationGate: AuthorizationGate(
      company: company, actorIds: [actor], mode: AuthorizationGateMode.exclusive,
    ),
    mutate: (tx) async {
      final subject = await _subject(tx, company);
      final rows = await tx.execute(
        Sql.named('''
          SELECT id::text,status,version FROM hr.employee_shift_request
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@request AS uuid)
            AND requester_employee_id=CAST(@subject AS uuid) FOR UPDATE
        '''),
        parameters: {'company': company, 'request': request, 'subject': subject},
      );
      if (rows.isEmpty) throw const ShiftRequestNotFound();
      if (rows.single[1] != 'pending' || rows.single[2] != version) {
        throw const OperationConflict();
      }
      final changed = await tx.execute(
        Sql.named('''
          UPDATE hr.employee_shift_request SET status='withdrawn',
            version=version+1,withdrawn_by=CAST(@actor AS uuid),
            withdrawn_at=now(),updated_at=now()
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@request AS uuid)
          RETURNING id::text,status,version
        '''),
        parameters: {'company': company, 'request': request, 'actor': actor},
      );
      final result = changed.single;
      return {'request': {
        'id': result[0], 'status': result[1], 'version': result[2],
      }};
    },
  );

  Future<String> _subject(Session tx, String company) async {
    final rows = await tx.execute(
      Sql.named('SELECT hr.employee_identity_subject(CAST(@company AS uuid))::text'),
      parameters: {'company': company},
    );
    final subject = rows.single[0] as String?;
    if (subject == null) throw const OperationDenied();
    return subject;
  }

  Future<Map<String, Map<String, dynamic>>> _lockEmployees(
    Session tx,
    String company,
    List<String> employees,
  ) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT employee_id::text,employee_no,branch_id::text,version,status,
          hire_date::text,archived_at::text
        FROM hr.lock_employee_shift_request_employees(
          CAST(@company AS uuid),CAST(@employees AS uuid[]))
        ORDER BY employee_id
      '''),
      parameters: {'company': company, 'employees': employees},
    );
    return {
      for (final row in rows)
        row[0] as String: {
          'employee_no': row[1], 'branch_id': row[2], 'version': row[3],
          'status': row[4], 'hire_date': row[5], 'archived_at': row[6],
        },
    };
  }

  Future<bool> _dateOpen(
    Session tx,
    String company,
    String date,
    bool overnight,
  ) async {
    final rows = await tx.execute(
      Sql.named('''SELECT hr.employee_shift_request_date_open(
        CAST(@company AS uuid),CAST(@date AS date),@overnight)'''),
      parameters: {'company': company, 'date': date, 'overnight': overnight},
    );
    return rows.single[0] == true;
  }

  bool _isAssignedShift(Map<String, dynamic>? schedule, int weekday) =>
      schedule != null && schedule['override_kind'] != 'rest' &&
      isScheduledWorkday(schedule, weekday);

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
    final value = bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
    return '${value.substring(0, 8)}-${value.substring(8, 12)}-'
        '${value.substring(12, 16)}-${value.substring(16, 20)}-'
        '${value.substring(20)}';
  }
}
