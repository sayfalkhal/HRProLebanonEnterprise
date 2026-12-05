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
              created_at::text,updated_at::text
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
