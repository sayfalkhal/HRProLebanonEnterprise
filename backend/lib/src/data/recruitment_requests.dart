import 'dart:convert';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';

final class RecruitmentRequestCloseBlocked implements Exception {
  const RecruitmentRequestCloseBlocked();
}

final class RecruitmentRequests {
  static const _maxVersion = 2147483647;
  RecruitmentRequests(this.pool) : operations = IdempotentOperations(pool);

  final Pool<void> pool;
  final IdempotentOperations operations;

  Future<Map<String, dynamic>> list({
    required String actor,
    required String company,
    String? status,
    required int limit,
    required int offset,
  }) => pool.runTx((tx) async {
    await _setActor(tx, actor);
    final canCreate = await _canCreate(tx, company);
    final rows = await tx.execute(
      Sql.named('''
        SELECT r.id::text,r.company_id::text,r.department_id::text,
          r.staffing_plan_line_id::text,r.branch_id::text,
          r.job_title_id::text,r.requested_headcount,r.reason,r.budget_amount::text,
          r.budget_currency,r.budget_allocation_ranges,r.headcount_exception_requested,r.headcount_exception_reason,
          r.budget_exception_requested,r.budget_exception_reason,
          r.headcount_exception_approved,r.budget_exception_approved,r.status,r.version,
          r.created_by::text,r.created_at::text,r.updated_at::text,
          hr.recruitment_staffing_line_display(r.company_id,r.id)
            AS staffing_plan_line
        FROM hr.recruitment_request r
        WHERE r.company_id=CAST(@company AS uuid)
          AND (@status::text IS NULL OR r.status=@status)
          AND hr.recruitment_request_has_access(
            r.company_id,r.id,'recruitment.request.read')
        ORDER BY r.created_at DESC,r.id
        LIMIT @limit OFFSET @offset
      '''),
      parameters: {
        'company': company,
        'status': status,
        'limit': limit,
        'offset': offset,
      },
    );
    return {
      'recruitment_requests': [for (final row in rows) row.toColumnMap()],
      'limit': limit,
      'offset': offset,
      'capabilities': {'can_create': canCreate},
    };
  });

  Future<Map<String, dynamic>> detail({
    required String actor,
    required String company,
    required String request,
  }) => pool.runTx((tx) async {
    await _setActor(tx, actor);
    final requestRow = await _requestRow(tx, company, request);
    if (requestRow == null) throw const OperationDenied();
    final steps = await tx.execute(
      Sql.named('''
        SELECT step_number,stage_key,permission,decision,reason,
          actor_id::text,decided_at::text,created_at::text
        FROM hr.recruitment_approval_step
        WHERE company_id=CAST(@company AS uuid)
          AND request_id=CAST(@request AS uuid)
        ORDER BY step_number
      '''),
      parameters: {'company': company, 'request': request},
    );
    final events = await tx.execute(
      Sql.named('''
        SELECT version,event_type,from_status,to_status,actor_id::text,
          operation_id::text,details,occurred_at::text
        FROM hr.recruitment_event
        WHERE company_id=CAST(@company AS uuid)
          AND request_id=CAST(@request AS uuid)
        ORDER BY version,id
      '''),
      parameters: {'company': company, 'request': request},
    );
    final reservations = await tx.execute(
      Sql.named('''
        SELECT reservation_id::text,staffing_plan_line_id::text,
          approved_quantity,released_quantity,approved_budget_amount::text,
          budget_currency,released_budget_amount::text
        FROM hr.recruitment_headcount_reservation
        WHERE company_id=CAST(@company AS uuid)
          AND request_id=CAST(@request AS uuid)
      '''),
      parameters: {'company': company, 'request': request},
    );
    final capabilities = await _capabilities(
      tx, actor: actor, company: company, request: requestRow,
    );
    return {
      'recruitment_request': requestRow,
      'approval_steps': [for (final row in steps) row.toColumnMap()],
      'headcount_reservation': reservations.isEmpty
          ? null
          : {
              'reservation_id': reservations.single[0],
              'staffing_plan_line_id': reservations.single[1],
              'approved_headcount': reservations.single[2],
              'released_unfilled_headcount': reservations.single[3],
              'approved_budget_amount': reservations.single[4],
              'budget_currency': reservations.single[5],
              'released_unfilled_budget_amount': reservations.single[6],
            },
      'events': [for (final row in events) row.toColumnMap()],
      'capabilities': capabilities,
    };
  });

  Future<Map<String, dynamic>> create({
    required String actor,
    required String company,
    required String operation,
    required Map<String, dynamic> fields,
  }) {
    String? branch;
    return operations.apply(
      actor: actor,
      company: company,
      operation: operation,
      permission: 'recruitment.request.manage',
      scopePermissions: const ['recruitment.request.manage'],
      canonicalInput: jsonEncode(['recruitment_request.create', fields]),
      resolveScopeBranches: (tx) async {
        final rows = await tx.execute(
          Sql.named('''
            SELECT branch_id::text
            FROM hr.recruitment_department_branch(
              CAST(@company AS uuid),CAST(@department AS uuid))
          '''),
          parameters: {
            'company': company,
            'department': fields['department_id'],
          },
        );
        if (rows.isEmpty) throw const OperationDenied();
        branch = rows.single[0] as String?;
        return branch == null ? null : [branch!];
      },
      mutate: (tx) async {
        final title = fields['job_title_id'] as String?;
        if (title != null) await _requireActiveTitle(tx, company, title);
        final planLine = fields['staffing_plan_line_id'] as String;
        await _requireStaffingPlanLine(
          tx, company, planLine, fields['department_id'] as String,
          fields['budget_currency'] as String?,
        );
        final rows = await tx.execute(
          Sql.named('''
            INSERT INTO hr.recruitment_request(
              company_id,department_id,staffing_plan_line_id,
              branch_id,job_title_id,requested_headcount,
              reason,budget_amount,budget_currency,budget_allocation_ranges,
              headcount_exception_requested,
              headcount_exception_reason,budget_exception_requested,
              budget_exception_reason,status,version,last_change_kind,created_by,
              last_changed_by,created_operation,last_operation)
            VALUES(CAST(@company AS uuid),CAST(@department AS uuid),
              CAST(@staffing_plan_line AS uuid),CAST(@branch AS uuid),
              CAST(@title AS uuid),@headcount,@reason,
              CAST(@budget AS numeric),@currency,
              CAST(@budget_ranges AS jsonb),@headcount_exception,
              @headcount_reason,@budget_exception,@budget_reason,'draft',1,'create',
              CAST(@actor AS uuid),CAST(@actor AS uuid),CAST(@operation AS uuid),
              CAST(@operation AS uuid))
            RETURNING id::text,company_id::text,department_id::text,
          staffing_plan_line_id::text,branch_id::text,
              job_title_id::text,requested_headcount,reason,budget_amount::text,
              budget_currency,budget_allocation_ranges,headcount_exception_requested,headcount_exception_reason,
              budget_exception_requested,budget_exception_reason,
              headcount_exception_approved,budget_exception_approved,status,version,
              created_by::text,created_at::text,updated_at::text
          '''),
          parameters: {
            'company': company,
            'department': fields['department_id'],
            'staffing_plan_line': planLine,
            'branch': branch,
            'title': title,
            'headcount': fields['requested_headcount'],
            'reason': fields['reason'],
            'budget': fields['budget_amount'],
            'currency': fields['budget_currency'],
            'budget_ranges': jsonEncode(fields['budget_allocation_ranges']),
            'headcount_exception': fields['headcount_exception_requested'],
            'headcount_reason': fields['headcount_exception_reason'],
            'budget_exception': fields['budget_exception_requested'],
            'budget_reason': fields['budget_exception_reason'],
            'actor': actor,
            'operation': operation,
          },
        );
        final current = rows.single.toColumnMap();
        await _event(
          tx,
          company: company,
          request: current['id'] as String,
          version: 1,
          type: 'request_created',
          from: null,
          to: 'draft',
          actor: actor,
          operation: operation,
          details: {'request_fields': fields},
        );
        return current;
      },
    );
  }

  Future<Map<String, dynamic>> updateDraft({
    required String actor,
    required String company,
    required String request,
    required int version,
    required String operation,
    required Map<String, dynamic> fields,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'recruitment.request.manage',
    scopePermissions: const ['recruitment.request.manage'],
    canonicalInput: jsonEncode(['recruitment_request.edit', request, version, fields]),
    resolveScopeBranches: (tx) => _requestBranch(
      tx, company, request, 'recruitment.request.manage',
    ),
    mutate: (tx) async {
      final before = await _lockedRequest(tx, company, request);
      if (before == null) throw const OperationDenied();
      if (before['version'] != version || before['status'] != 'draft' ||
          version >= _maxVersion) {
        throw const OperationConflict();
      }
      final title = fields['job_title_id'] as String?;
      if (title != null) await _requireActiveTitle(tx, company, title);
      final rows = await tx.execute(
        Sql.named('''
          UPDATE hr.recruitment_request SET
            job_title_id=CAST(@title AS uuid),requested_headcount=@headcount,
            reason=@reason,budget_amount=CAST(@budget AS numeric),
            budget_currency=@currency,
            budget_allocation_ranges=CAST(@budget_ranges AS jsonb),
            headcount_exception_requested=@headcount_exception,
            headcount_exception_reason=@headcount_reason,
            budget_exception_requested=@budget_exception,
            budget_exception_reason=@budget_reason,
            version=version+1,last_change_kind='edit',
            last_changed_by=CAST(@actor AS uuid),last_operation=CAST(@operation AS uuid),
            updated_at=now()
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@request AS uuid)
          RETURNING id::text,company_id::text,department_id::text,
          staffing_plan_line_id::text,branch_id::text,
            job_title_id::text,requested_headcount,reason,budget_amount::text,
            budget_currency,budget_allocation_ranges,headcount_exception_requested,headcount_exception_reason,
            budget_exception_requested,budget_exception_reason,
            headcount_exception_approved,budget_exception_approved,status,version,
            created_by::text,created_at::text,updated_at::text
        '''),
        parameters: {
          'company': company,
          'request': request,
          'title': title,
          'headcount': fields['requested_headcount'],
          'reason': fields['reason'],
          'budget': fields['budget_amount'],
          'currency': fields['budget_currency'],
          'budget_ranges': jsonEncode(fields['budget_allocation_ranges']),
          'headcount_exception': fields['headcount_exception_requested'],
          'headcount_reason': fields['headcount_exception_reason'],
          'budget_exception': fields['budget_exception_requested'],
          'budget_reason': fields['budget_exception_reason'],
          'actor': actor,
          'operation': operation,
        },
      );
      final current = rows.single.toColumnMap();
      await _event(
        tx,
        company: company,
        request: request,
        version: version + 1,
        type: 'request_updated',
        from: 'draft',
        to: 'draft',
        actor: actor,
        operation: operation,
        details: {'fields': fields},
      );
      return current;
    },
  );

  Future<Map<String, dynamic>> submit({
    required String actor,
    required String company,
    required String request,
    required int version,
    required String operation,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'recruitment.request.manage',
    scopePermissions: const ['recruitment.request.manage'],
    canonicalInput: jsonEncode(['recruitment_request.submit', request, version]),
    resolveScopeBranches: (tx) => _requestBranch(
      tx, company, request, 'recruitment.request.manage',
    ),
    mutate: (tx) async {
      final before = await _lockedRequest(tx, company, request);
      if (before == null) throw const OperationDenied();
      if (before['version'] != version || before['status'] != 'draft' ||
          version >= _maxVersion) {
        throw const OperationConflict();
      }
      final extras = await tx.execute(
        Sql.named('''
          SELECT stage_key,position,permission
          FROM hr.recruitment_approval_level
          WHERE company_id=CAST(@company AS uuid)
          ORDER BY position,stage_key
        '''),
        parameters: {'company': company},
      );
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.recruitment_approval_step(
            company_id,request_id,step_number,stage_key,permission)
          VALUES(CAST(@company AS uuid),CAST(@request AS uuid),1,'hr',
            'recruitment.approve.hr')
        '''),
        parameters: {'company': company, 'request': request},
      );
      for (final row in extras) {
        await tx.execute(
          Sql.named('''
            INSERT INTO hr.recruitment_approval_step(
              company_id,request_id,step_number,stage_key,permission)
            VALUES(CAST(@company AS uuid),CAST(@request AS uuid),@position,
              @stage,@permission)
          '''),
          parameters: {
            'company': company,
            'request': request,
            'position': row[1],
            'stage': row[0],
            'permission': row[2],
          },
        );
      }
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.recruitment_approval_step(
            company_id,request_id,step_number,stage_key,permission)
          VALUES(CAST(@company AS uuid),CAST(@request AS uuid),32,'senior',
            'recruitment.approve.senior')
        '''),
        parameters: {'company': company, 'request': request},
      );
      final rows = await tx.execute(
        Sql.named('''
          UPDATE hr.recruitment_request SET status='pending_approval',
            version=version+1,last_change_kind='submit',
            last_changed_by=CAST(@actor AS uuid),last_operation=CAST(@operation AS uuid),
            updated_at=now()
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@request AS uuid)
          RETURNING id::text,company_id::text,department_id::text,
          staffing_plan_line_id::text,branch_id::text,
            job_title_id::text,requested_headcount,reason,budget_amount::text,
            budget_currency,budget_allocation_ranges,headcount_exception_requested,headcount_exception_reason,
            budget_exception_requested,budget_exception_reason,
            headcount_exception_approved,budget_exception_approved,status,version,
            created_by::text,created_at::text,updated_at::text
        '''),
        parameters: {
          'company': company,
          'request': request,
          'actor': actor,
          'operation': operation,
        },
      );
      final current = rows.single.toColumnMap();
      await _event(
        tx,
        company: company,
        request: request,
        version: version + 1,
        type: 'request_submitted',
        from: 'draft',
        to: 'pending_approval',
        actor: actor,
        operation: operation,
        details: {'approval_stage_count': extras.length + 2},
      );
      return current;
    },
  );

  Future<Map<String, dynamic>> decide({
    required String actor,
    required String company,
    required String request,
    required int version,
    required String operation,
    required String decision,
    required String reason,
    required bool approveHeadcountException,
    required bool approveBudgetException,
  }) async {
    if (!{'approve', 'reject'}.contains(decision)) {
      throw const FormatException('Invalid recruitment decision.');
    }
    if (reason.trim().length > 2000 ||
        ((decision == 'reject' || approveHeadcountException ||
                approveBudgetException) &&
            reason.trim().isEmpty)) {
      throw const FormatException('A valid decision reason is required.');
    }
    final stage = await _currentStage(actor, company, request);
    final permission = stage['permission'] as String;
    final permissions = <String>{permission};
    if (approveBudgetException) {
      permissions.add('recruitment_request.budget_exception.approve');
    }
    return operations.apply(
      actor: actor,
      company: company,
      operation: operation,
      permission: permission,
      scopePermissions: permissions.toList()..sort(),
      canonicalInput: jsonEncode([
        'recruitment_request.decision',request,version,decision,reason,
        approveHeadcountException,approveBudgetException,
      ]),
      resolveScopeBranches: (tx) => _requestBranch(
        tx, company, request, permission,
      ),
      mutate: (tx) async {
        final before = await _lockedRequest(tx, company, request);
        if (before == null) throw const OperationDenied();
        if (before['version'] != version ||
            before['status'] != 'pending_approval' ||
            before['created_by'] == actor || version >= _maxVersion) {
          throw const OperationConflict();
        }
        final current = await _currentStageIn(tx, company, request);
        if (current == null ||
            current['step_number'] != stage['step_number'] ||
            current['permission'] != permission) {
          throw const OperationConflict();
        }
        final senior = current['stage_key'] == 'senior';
        if ((!senior && (approveHeadcountException || approveBudgetException)) ||
            (approveHeadcountException &&
                before['headcount_exception_requested'] != true) ||
            (approveBudgetException &&
                before['budget_exception_requested'] != true) ||
            (decision == 'reject' &&
                (approveHeadcountException || approveBudgetException)) ||
            (decision == 'approve' &&
                before['headcount_exception_requested'] == true &&
                senior && !approveHeadcountException) ||
            (decision == 'approve' &&
                before['budget_exception_requested'] == true &&
                senior && !approveBudgetException)) {
          throw const OperationConflict();
        }
        if (approveBudgetException &&
            !(await _hasScopePermission(
              tx, company, before['branch_id'] as String?,
              'recruitment_request.budget_exception.approve',
            ))) {
          throw const OperationDenied();
        }
        final nextVersion = version + 1;
        await tx.execute(
          Sql.named('''
            UPDATE hr.recruitment_approval_step SET decision=@decision,
              reason=@reason,actor_id=CAST(@actor AS uuid),
              operation_id=CAST(@operation AS uuid),decided_at=now()
            WHERE company_id=CAST(@company AS uuid)
              AND request_id=CAST(@request AS uuid)
              AND step_number=@step AND decision IS NULL
          '''),
          parameters: {
            'decision': decision == 'approve' ? 'approved' : 'rejected',
            'reason': decision == 'reject' || approveHeadcountException || approveBudgetException
                ? reason
                : null,
            'actor': actor,
            'operation': operation,
            'company': company,
            'request': request,
            'step': current['step_number'],
          },
        );
        final toStatus = decision == 'reject'
            ? 'rejected'
            : await _isFinalStage(tx, company, request)
                ? 'approved'
                : 'pending_approval';
        if (toStatus == 'approved') {
          await _checkReservationCapacity(
            tx,
            company: company,
            request: request,
            line: before['staffing_plan_line_id'] as String,
            quantity: before['requested_headcount'] as int,
            allowHeadcountException:
                before['headcount_exception_approved'] == true ||
                approveHeadcountException,
            budgetAmount: before['budget_amount'] as String?,
            budgetCurrency: before['budget_currency'] as String?,
            allowBudgetException:
                before['budget_exception_approved'] == true ||
                approveBudgetException,
          );
        }
        final rows = await tx.execute(
          Sql.named('''
            UPDATE hr.recruitment_request SET status=@status,
              headcount_exception_approved=
                headcount_exception_approved OR @headcount_exception,
              budget_exception_approved=
                budget_exception_approved OR @budget_exception,
              version=version+1,last_change_kind=@change_kind,
              last_changed_by=CAST(@actor AS uuid),last_operation=CAST(@operation AS uuid),
              updated_at=now()
            WHERE company_id=CAST(@company AS uuid) AND id=CAST(@request AS uuid)
            RETURNING id::text,company_id::text,department_id::text,
          staffing_plan_line_id::text,branch_id::text,
              job_title_id::text,requested_headcount,reason,budget_amount::text,
              budget_currency,budget_allocation_ranges,headcount_exception_requested,headcount_exception_reason,
              budget_exception_requested,budget_exception_reason,
              headcount_exception_approved,budget_exception_approved,status,version,
              created_by::text,created_at::text,updated_at::text
          '''),
          parameters: {
            'status': toStatus,
            'headcount_exception': approveHeadcountException,
            'budget_exception': approveBudgetException,
            'change_kind': decision == 'reject' ? 'reject' : 'approval',
            'actor': actor,
            'operation': operation,
            'company': company,
            'request': request,
          },
        );
        await _event(
          tx,
          company: company,
          request: request,
          version: nextVersion,
          type: decision == 'reject' ? 'request_rejected' : 'approval_approved',
          from: 'pending_approval',
          to: toStatus,
          actor: actor,
          operation: operation,
          details: {
            'stage_key': current['stage_key'],
            'decision': decision,
            'reason': reason.isEmpty ? null : reason,
            'headcount_exception_approved': approveHeadcountException,
            'budget_exception_approved': approveBudgetException,
          },
        );
        String? reservationId;
        if (toStatus == 'approved') {
          reservationId = await _createReservation(
            tx,
            company: company,
            request: request,
            line: before['staffing_plan_line_id'] as String,
            quantity: before['requested_headcount'] as int,
            budgetAmount: before['budget_amount'] as String?,
            budgetCurrency: before['budget_currency'] as String?,
          );
          await _createBudgetAllocationRanges(
            tx,
            company: company,
            reservation: reservationId!,
            line: before['staffing_plan_line_id'] as String,
            currency: before['budget_currency'] as String?,
            ranges: _allocationRanges(before['budget_allocation_ranges']),
          );
          await _event(
            tx,
            company: company,
            request: request,
            version: nextVersion,
            type: 'request_approved',
            from: 'pending_approval',
            to: 'approved',
            actor: actor,
            operation: operation,
            details: {'vacancy_headcount': before['requested_headcount']},
          );
          await _event(
            tx,
            company: company,
            request: request,
            version: nextVersion,
            type: 'headcount_reserved',
            from: 'pending_approval',
            to: 'approved',
            actor: actor,
            operation: operation,
            details: {
              'staffing_plan_line_id': before['staffing_plan_line_id'],
              'reservation_id': reservationId,
              'approved_headcount': before['requested_headcount'],
              'budget_amount': before['budget_amount'],
              'budget_currency': before['budget_currency'],
              'budget_allocation_ranges': before['budget_allocation_ranges'],
            },
          );
        }
        if (approveHeadcountException) {
          await _event(
            tx,
            company: company,
            request: request,
            version: nextVersion,
            type: 'headcount_exception_approved',
            from: 'pending_approval',
            to: toStatus,
            actor: actor,
            operation: operation,
            details: {'stage_key': current['stage_key'], 'reason': reason},
          );
        }
        if (approveBudgetException) {
          await _event(
            tx,
            company: company,
            request: request,
            version: nextVersion,
            type: 'budget_exception_approved',
            from: 'pending_approval',
            to: toStatus,
            actor: actor,
            operation: operation,
            details: {'stage_key': current['stage_key'], 'reason': reason},
          );
        }
        final result = rows.single.toColumnMap();
        if (toStatus == 'approved') {
          result['headcount_reservation_id'] = reservationId;
        }
        return result;
      },
    );
  }

  Future<Map<String, dynamic>> closeOrCancel({
    required String actor,
    required String company,
    required String request,
    required int version,
    required String operation,
    required String action,
    required String reason,
  }) async {
    if (!{'close', 'cancel'}.contains(action)) {
      throw const FormatException('Invalid recruitment request action.');
    }
    if (reason.trim().isEmpty || reason.trim().length > 2000) {
      throw const FormatException('A valid close or cancellation reason is required.');
    }
    final status = action == 'close' ? 'closed' : 'cancelled';
    final eventType = action == 'close' ? 'request_closed' : 'request_cancelled';
    return operations.apply(
      actor: actor,
      company: company,
      operation: operation,
      permission: 'recruitment.request.manage',
      scopePermissions: const ['recruitment.request.manage'],
      canonicalInput: jsonEncode([
        'recruitment_request.' + action,request,version,reason,
      ]),
      resolveScopeBranches: (tx) => _requestBranch(
        tx, company, request, 'recruitment.request.manage',
      ),
      mutate: (tx) async {
        final before = await _lockedRequest(tx, company, request);
        if (before == null) throw const OperationDenied();
        if (before['version'] != version || before['status'] != 'approved' ||
            version >= _maxVersion) {
          throw const OperationConflict();
        }
        if (action == 'close' &&
            await _hasOpenUnoccupiedSeatPath(tx, company, request)) {
          throw const RecruitmentRequestCloseBlocked();
        }
        final rows = await tx.execute(
          Sql.named('''
            UPDATE hr.recruitment_request SET status=@status,version=version+1,
              last_change_kind=@kind,last_changed_by=CAST(@actor AS uuid),
              last_operation=CAST(@operation AS uuid),updated_at=now()
            WHERE company_id=CAST(@company AS uuid) AND id=CAST(@request AS uuid)
            RETURNING id::text,company_id::text,department_id::text,
          staffing_plan_line_id::text,branch_id::text,
              job_title_id::text,requested_headcount,reason,budget_amount::text,
              budget_currency,budget_allocation_ranges,headcount_exception_requested,headcount_exception_reason,
              budget_exception_requested,budget_exception_reason,
              headcount_exception_approved,budget_exception_approved,status,version,
              created_by::text,created_at::text,updated_at::text
          '''),
          parameters: {
            'status': status,
            'kind': action,
            'actor': actor,
            'operation': operation,
            'company': company,
            'request': request,
          },
        );
        final result = rows.single.toColumnMap();
        if (action == 'cancel' || action == 'close') {
          await tx.execute(
            Sql.named('''
              UPDATE hr.recruitment_budget_allocation_range a
              SET released_quantity=(a.last_seat_ordinal-a.first_seat_ordinal+1)
                -COALESCE((
                  SELECT hr.recruitment_occupied_seat_count(
                    a.company_id,a.reservation_id,
                    a.first_seat_ordinal,a.last_seat_ordinal)
                ),0)
              WHERE a.company_id=CAST(@company AS uuid)
                AND a.reservation_id=(
                  SELECT r.reservation_id
                  FROM hr.recruitment_headcount_reservation r
                  WHERE r.company_id=CAST(@company AS uuid)
                    AND r.request_id=CAST(@request AS uuid)
                )
                AND a.released_quantity<
                  (a.last_seat_ordinal-a.first_seat_ordinal+1)
            '''),
            parameters: {'company': company, 'request': request},
          );
          final released = await tx.execute(
            Sql.named('''
              UPDATE hr.recruitment_headcount_reservation r
              SET released_quantity=r.approved_quantity-r.occupied_quantity,
                  released_budget_amount=COALESCE((
                    SELECT sum(a.released_quantity*a.amount_per_seat)
                    FROM hr.recruitment_budget_allocation_range a
                    WHERE a.company_id=r.company_id
                      AND a.reservation_id=r.reservation_id
                  ),0)
              WHERE r.company_id=CAST(@company AS uuid)
                AND r.request_id=CAST(@request AS uuid)
                AND r.released_quantity<r.approved_quantity-r.occupied_quantity
              RETURNING r.reservation_id::text,r.released_quantity,
                r.released_budget_amount::text
            '''),
            parameters: {'company': company, 'request': request},
          );
          if (released.isNotEmpty) {
            final row = released.single;
            await _event(
              tx,
              company: company,
              request: request,
              version: version + 1,
              type: 'headcount_reservation_released',
              from: 'approved',
              to: status,
              actor: actor,
              operation: operation,
              details: {
                'reservation_id': row[0],
                'released_unfilled_headcount': row[1],
                'released_unfilled_budget_amount': row[2],
              },
            );
            result['released_unfilled_headcount'] = row[1];
            result['released_unfilled_budget_amount'] = row[2];
          }
        }
        await _event(
          tx,
          company: company,
          request: request,
          version: version + 1,
          type: eventType,
          from: 'approved',
          to: status,
          actor: actor,
          operation: operation,
          details: {'reason': reason},
        );
        return result;
      },
    );
  }

  Future<Map<String, dynamic>> approvalPolicy({
    required String actor,
    required String company,
  }) => pool.runTx((tx) async {
    await _setActor(tx, actor);
    final permitted = await tx.execute(
      Sql.named('''
        SELECT hr.recruitment_scope_access(
          CAST(@company AS uuid),NULL,'recruitment.approval_policy.manage')
          OR hr.recruitment_scope_access(
            CAST(@company AS uuid),NULL,'recruitment.request.manage')
      '''),
      parameters: {'company': company},
    );
    if (permitted.single.first != true) throw const OperationDenied();
    final header = await tx.execute(
      Sql.named('''
        SELECT version FROM hr.recruitment_approval_policy
        WHERE company_id=CAST(@company AS uuid)
      '''),
      parameters: {'company': company},
    );
    final extras = await tx.execute(
      Sql.named('''
        SELECT stage_key,position,permission
        FROM hr.recruitment_approval_level
        WHERE company_id=CAST(@company AS uuid)
        ORDER BY position,stage_key
      '''),
      parameters: {'company': company},
    );
    return {
      'version': header.isEmpty ? 0 : header.single.first,
      'stages': [
        {'stage_key': 'hr', 'position': 1, 'permission': 'recruitment.approve.hr'},
        for (final row in extras)
          {'stage_key': row[0], 'position': row[1], 'permission': row[2]},
        {'stage_key': 'senior', 'position': 32, 'permission': 'recruitment.approve.senior'},
      ],
    };
  });

  Future<Map<String, dynamic>> setApprovalPolicy({
    required String actor,
    required String company,
    required int version,
    required String operation,
    required List<Map<String, dynamic>> insertedLevels,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'recruitment.approval_policy.manage',
    scopePermissions: const ['recruitment.approval_policy.manage'],
    canonicalInput: jsonEncode(['recruitment_approval_policy.set',version,insertedLevels]),
    mutate: (tx) async {
      await tx.execute(
        Sql.named('SELECT id FROM hr.company WHERE id=CAST(@company AS uuid) FOR UPDATE'),
        parameters: {'company': company},
      );
      final current = await tx.execute(
        Sql.named('''
          SELECT version FROM hr.recruitment_approval_policy
          WHERE company_id=CAST(@company AS uuid) FOR UPDATE
        '''),
        parameters: {'company': company},
      );
      final actual = current.isEmpty ? 0 : current.single.first as int;
      if (actual != version || actual >= _maxVersion) {
        throw const OperationConflict();
      }
      final next = actual + 1;
      if (current.isEmpty) {
        await tx.execute(
          Sql.named('''
            INSERT INTO hr.recruitment_approval_policy(company_id,version,updated_by)
            VALUES(CAST(@company AS uuid),@version,CAST(@actor AS uuid))
          '''),
          parameters: {'company': company, 'version': next, 'actor': actor},
        );
      } else {
        await tx.execute(
          Sql.named('''
            UPDATE hr.recruitment_approval_policy
            SET version=@version,updated_by=CAST(@actor AS uuid),updated_at=now()
            WHERE company_id=CAST(@company AS uuid)
          '''),
          parameters: {'company': company, 'version': next, 'actor': actor},
        );
      }
      await tx.execute(
        Sql.named('DELETE FROM hr.recruitment_approval_level WHERE company_id=CAST(@company AS uuid)'),
        parameters: {'company': company},
      );
      for (final level in insertedLevels) {
        await tx.execute(
          Sql.named('''
            INSERT INTO hr.recruitment_approval_level(
              company_id,stage_key,position,permission)
            VALUES(CAST(@company AS uuid),@stage,@position,@permission)
          '''),
          parameters: {
            'company': company,
            'stage': level['stage_key'],
            'position': level['position'],
            'permission': level['permission'],
          },
        );
      }
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.recruitment_approval_policy_event(
            company_id,version,actor_id,operation_id,inserted_levels)
          VALUES(CAST(@company AS uuid),@version,CAST(@actor AS uuid),
            CAST(@operation AS uuid),CAST(@levels AS jsonb))
        '''),
        parameters: {
          'company': company,
          'version': next,
          'actor': actor,
          'operation': operation,
          'levels': jsonEncode(insertedLevels),
        },
      );
      return {'version': next, 'inserted_levels': insertedLevels};
    },
  );

  Future<bool> _canCreate(Session tx,String company) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT EXISTS (
          SELECT 1 FROM hr.organization_unit d
          WHERE d.company_id=CAST(@company AS uuid)
            AND d.kind='department' AND d.archived_at IS NULL
            AND (
              (d.branch_id IS NULL AND hr.recruitment_scope_access(
                d.company_id,NULL,'recruitment.request.manage'))
              OR (d.branch_id IS NOT NULL AND hr.recruitment_scope_access(
                d.company_id,d.branch_id,'recruitment.request.manage'))
            )
        )
      '''),
      parameters: {'company': company},
    );
    return rows.single.first == true;
  }

  Future<bool> _hasOpenUnoccupiedSeatPath(
    Session tx,String company,String request,
  ) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT hr.recruitment_unresolved_seat_path_exists(
          CAST(@company AS uuid),CAST(@request AS uuid))
      '''),
      parameters: {'company': company, 'request': request},
    );
    return rows.isEmpty || rows.single.first != false;
  }

  Future<Map<String, bool>> _capabilities(
    Session tx,{
    required String actor,
    required String company,
    required Map<String, dynamic> request,
  }) async {
    final status = request['status'] as String;
    final branch = request['branch_id'] as String?;
    final manage = await _hasScopePermission(
      tx, company, branch, 'recruitment.request.manage',
    );
    Map<String, dynamic>? stage;
    var canDecide = false;
    if (status == 'pending_approval' && request['created_by'] != actor) {
      stage = await _currentStageIn(
        tx, company, request['id'] as String,
      );
      if (stage != null) {
        canDecide = await _hasScopePermission(
          tx, company, branch, stage['permission'] as String,
        );
      }
    }
    final closeBlockedByOpenAssignment = status == 'approved' && manage
        ? await _hasOpenUnoccupiedSeatPath(
            tx, company, request['id'] as String,
          )
        : false;
    final seniorStep = stage?['stage_key'] == 'senior';
    final canApproveHeadcount = canDecide && seniorStep &&
        request['headcount_exception_requested'] == true;
    final canApproveBudget = canDecide && seniorStep &&
        request['budget_exception_requested'] == true &&
        await _hasScopePermission(
          tx, company, branch,
          'recruitment_request.budget_exception.approve',
        );
    return {
      'can_edit_draft': status == 'draft' && manage,
      'can_submit': status == 'draft' && manage,
      'can_decide': canDecide,
      'can_close': status == 'approved' && manage && !closeBlockedByOpenAssignment,
      'close_blocked_by_open_assignment': closeBlockedByOpenAssignment,
      'can_cancel': status == 'approved' && manage,
      'can_approve_headcount_exception': canApproveHeadcount,
      'can_approve_budget_exception': canApproveBudget,
    };
  }

  Future<Map<String, dynamic>> _currentStage(
    String actor,String company,String request,
  ) => pool.runTx((tx) async {
    await _setActor(tx, actor);
    final requestRow = await _requestRow(tx, company, request);
    if (requestRow == null || requestRow['status'] != 'pending_approval') {
      throw const OperationConflict();
    }
    if (requestRow['created_by'] == actor) throw const OperationDenied();
    final stage = await _currentStageIn(tx, company, request);
    if (stage == null) throw const OperationConflict();
    if (!(await _hasScopePermission(
      tx,company,requestRow['branch_id'] as String?,stage['permission'] as String,
    ))) throw const OperationDenied();
    return stage;
  });

  Future<Map<String, dynamic>?> _currentStageIn(
    Session tx,String company,String request,
  ) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT step_number,stage_key,permission
        FROM hr.recruitment_approval_step
        WHERE company_id=CAST(@company AS uuid)
          AND request_id=CAST(@request AS uuid) AND decision IS NULL
        ORDER BY step_number LIMIT 1
      '''),
      parameters: {'company': company, 'request': request},
    );
    return rows.isEmpty ? null : rows.single.toColumnMap();
  }

  Future<bool> _isFinalStage(Session tx,String company,String request) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT NOT EXISTS (
          SELECT 1 FROM hr.recruitment_approval_step
          WHERE company_id=CAST(@company AS uuid)
            AND request_id=CAST(@request AS uuid) AND decision IS NULL
        )
      '''),
      parameters: {'company': company, 'request': request},
    );
    return rows.single.first == true;
  }

  Future<bool> _hasScopePermission(
    Session tx,String company,String? branch,String permission,
  ) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT hr.recruitment_scope_access(
          CAST(@company AS uuid),CAST(@branch AS uuid),@permission)
      '''),
      parameters: {'company': company, 'branch': branch, 'permission': permission},
    );
    return rows.single.first == true;
  }

  Future<List<String>?> _requestBranch(
    Session tx,String company,String request,String permission,
  ) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT branch_id::text
        FROM hr.recruitment_request_branch_scope(
          CAST(@company AS uuid),CAST(@request AS uuid),@permission)
      '''),
      parameters: {'company': company, 'request': request, 'permission': permission},
    );
    if (rows.isEmpty) throw const OperationDenied();
    final branch = rows.single.first as String?;
    return branch == null ? null : [branch];
  }

  Future<Map<String, dynamic>?> _requestRow(
    Session tx,String company,String request,
  ) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT r.id::text,r.company_id::text,r.department_id::text,
          r.staffing_plan_line_id::text,r.branch_id::text,
          r.job_title_id::text,r.requested_headcount,r.reason,r.budget_amount::text,
          r.budget_currency,r.budget_allocation_ranges,
          r.headcount_exception_requested,r.headcount_exception_reason,
          r.budget_exception_requested,r.budget_exception_reason,
          r.headcount_exception_approved,r.budget_exception_approved,r.status,r.version,
          r.created_by::text,r.created_at::text,r.updated_at::text,
          hr.recruitment_staffing_line_display(r.company_id,r.id)
            AS staffing_plan_line
        FROM hr.recruitment_request r
        WHERE r.company_id=CAST(@company AS uuid) AND r.id=CAST(@request AS uuid)
      '''),
      parameters: {'company': company, 'request': request},
    );
    return rows.isEmpty ? null : rows.single.toColumnMap();
  }

  Future<Map<String, dynamic>?> _lockedRequest(
    Session tx,String company,String request,
  ) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT id::text,company_id::text,department_id::text,
          staffing_plan_line_id::text,branch_id::text,
          job_title_id::text,requested_headcount,reason,budget_amount::text,
          budget_currency,budget_allocation_ranges,headcount_exception_requested,headcount_exception_reason,
          budget_exception_requested,budget_exception_reason,
          headcount_exception_approved,budget_exception_approved,status,version,
          created_by::text,created_at::text,updated_at::text
        FROM hr.recruitment_request
        WHERE company_id=CAST(@company AS uuid) AND id=CAST(@request AS uuid)
        FOR UPDATE
      '''),
      parameters: {'company': company, 'request': request},
    );
    return rows.isEmpty ? null : rows.single.toColumnMap();
  }

  Future<void> _requireStaffingPlanLine(
    Session tx,String company,String line,String department,String? budgetCurrency,
  ) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT hr.recruitment_staffing_plan_line_department(
          CAST(@company AS uuid),CAST(@line AS uuid))::text
      '''),
      parameters: {'company': company, 'line': line},
    );
    final currencyRows = await tx.execute(
      Sql.named('''
        SELECT hr.recruitment_staffing_plan_line_currency(
          CAST(@company AS uuid),CAST(@line AS uuid))
      '''),
      parameters: {'company': company, 'line': line},
    );
    if (rows.isEmpty || rows.single[0] != department ||
        currencyRows.isEmpty ||
        (budgetCurrency != null && currencyRows.single[0] != budgetCurrency)) {
      throw const FormatException('Invalid staffing plan line.');
    }
  }

  Future<void> _checkReservationCapacity(
    Session tx,{
    required String company,
    required String request,
    required String line,
    required int quantity,
    required bool allowHeadcountException,
    required String? budgetAmount,
    required String? budgetCurrency,
    required bool allowBudgetException,
  }) async {
    final lineRows = await tx.execute(
      Sql.named('''
        SELECT planned_headcount
        FROM hr.lock_recruitment_staffing_plan_line(
          CAST(@company AS uuid),CAST(@request AS uuid))
      '''),
      parameters: {'company': company, 'request': request},
    );
    if (lineRows.isEmpty) throw const OperationConflict();
    final activeRows = await tx.execute(
      Sql.named('''
        SELECT COALESCE(sum(approved_quantity-released_quantity),0)
        FROM hr.recruitment_headcount_reservation
        WHERE company_id=CAST(@company AS uuid)
          AND staffing_plan_line_id=CAST(@line AS uuid)
      '''),
      parameters: {'company': company, 'line': line},
    );
    final planned = (lineRows.single[0] as num).toInt();
    final active = (activeRows.single[0] as num).toInt();
    if (active + quantity > planned && !allowHeadcountException) {
      throw const OperationConflict();
    }
    if (budgetAmount != null) {
      final budgetRows = await tx.execute(
        Sql.named('''
          SELECT budget_amount::text,budget_currency
          FROM hr.recruitment_staffing_plan_line_budget(
            CAST(@company AS uuid),CAST(@request AS uuid))
        '''),
        parameters: {'company': company, 'request': request},
      );
      if (budgetRows.isEmpty || budgetRows.single[1] != budgetCurrency) {
        throw const OperationConflict();
      }
      final overrunRows = await tx.execute(
        Sql.named('''
          SELECT CAST(@budget AS numeric)+COALESCE(sum(
            (a.last_seat_ordinal-a.first_seat_ordinal+1-a.released_quantity)
              * a.amount_per_seat),0)>CAST(@line_budget AS numeric)
          FROM hr.recruitment_budget_allocation_range a
          WHERE a.company_id=CAST(@company AS uuid)
            AND a.staffing_plan_line_id=CAST(@line AS uuid)
            AND a.budget_currency=@currency
        '''),
        parameters: {
          'budget': budgetAmount,
          'line_budget': budgetRows.single[0],
          'company': company,
          'line': line,
          'currency': budgetCurrency,
        },
      );
      if (overrunRows.single.first == true && !allowBudgetException) {
        throw const OperationConflict();
      }
    }
  }

  List<Map<String, dynamic>> _allocationRanges(Object? value) {
    if (value is List) {
      return [
        for (final item in value)
          Map<String, dynamic>.from(item as Map),
      ];
    }
    if (value is String) {
      final decoded = jsonDecode(value);
      if (decoded is List) {
        return [
          for (final item in decoded)
            Map<String, dynamic>.from(item as Map),
        ];
      }
    }
    return const [];
  }

  Future<String> _createReservation(
    Session tx,{
    required String company,
    required String request,
    required String line,
    required int quantity,
    required String? budgetAmount,
    required String? budgetCurrency,
  }) async {
    final rows = await tx.execute(
      Sql.named('''
        INSERT INTO hr.recruitment_headcount_reservation(
          company_id,request_id,staffing_plan_line_id,approved_quantity,
          approved_budget_amount,budget_currency)
        VALUES(CAST(@company AS uuid),CAST(@request AS uuid),
          CAST(@line AS uuid),@quantity,CAST(@budget AS numeric),@currency)
        RETURNING reservation_id::text
      '''),
      parameters: {
        'company': company,
        'request': request,
        'line': line,
        'quantity': quantity,
        'budget': budgetAmount,
        'currency': budgetCurrency,
      },
    );
    return rows.single[0] as String;
  }

  Future<void> _createBudgetAllocationRanges(
    Session tx,{
    required String company,
    required String reservation,
    required String line,
    required String? currency,
    required List<Map<String, dynamic>> ranges,
  }) async {
    if (ranges.isEmpty) return;
    if (currency == null) throw const OperationConflict();
    for (final range in ranges) {
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.recruitment_budget_allocation_range(
            company_id,reservation_id,staffing_plan_line_id,
            first_seat_ordinal,last_seat_ordinal,amount_per_seat,budget_currency)
          VALUES(CAST(@company AS uuid),CAST(@reservation AS uuid),
            CAST(@line AS uuid),@first,@last,CAST(@amount AS numeric),@currency)
        '''),
        parameters: {
          'company': company,
          'reservation': reservation,
          'line': line,
          'first': range['first_seat_ordinal'],
          'last': range['last_seat_ordinal'],
          'amount': range['amount_per_seat'],
          'currency': currency,
        },
      );
    }
  }

  Future<void> _requireActiveTitle(Session tx,String company,String title) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT hr.recruitment_job_title_is_active(
          CAST(@company AS uuid),CAST(@title AS uuid))
      '''),
      parameters: {'company': company, 'title': title},
    );
    if (rows.isEmpty || rows.single.first != true) {
      throw const FormatException('Invalid job title.');
    }
  }

  Future<void> _event(
    Session tx,{
    required String company,
    required String request,
    required int version,
    required String type,
    required String? from,
    required String to,
    required String actor,
    required String operation,
    required Map<String, dynamic> details,
  }) async {
    await tx.execute(
      Sql.named('''
        INSERT INTO hr.recruitment_event(
          company_id,request_id,version,event_type,from_status,to_status,
          actor_id,operation_id,details)
        VALUES(CAST(@company AS uuid),CAST(@request AS uuid),@version,@type,
          @from,@to,CAST(@actor AS uuid),CAST(@operation AS uuid),
          CAST(@details AS jsonb))
      '''),
      parameters: {
        'company': company,
        'request': request,
        'version': version,
        'type': type,
        'from': from,
        'to': to,
        'actor': actor,
        'operation': operation,
        'details': jsonEncode(details),
      },
    );
  }

  Future<void> _setActor(Session tx,String actor) async {
    await tx.execute(
      Sql.named("SELECT set_config('hr.actor_id',@actor,true)"),
      parameters: {'actor': actor},
    );
  }
}
