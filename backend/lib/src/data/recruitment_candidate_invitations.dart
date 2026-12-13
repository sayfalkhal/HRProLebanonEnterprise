import 'dart:convert';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';

final class RecruitmentCandidateInvitations {
  RecruitmentCandidateInvitations(this.pool)
    : operations = IdempotentOperations(pool);

  static const _maxInvitationVersion = 2147483647;

  final Pool<void> pool;
  final IdempotentOperations operations;

  Future<Map<String, dynamic>> list({
    required String actor,
    required String company,
    required String request,
  }) => pool.runTx((tx) async {
    await _setActor(tx, actor);
    final access = await tx.execute(
      Sql.named('''
        SELECT (
            hr.recruitment_request_has_access(
              CAST(@company AS uuid),CAST(@request AS uuid),
              'recruitment.request.read')
            AND hr.recruitment_request_has_access(
              CAST(@company AS uuid),CAST(@request AS uuid),
              'recruitment.candidate_invitation.read'))
          OR (
            hr.recruitment_request_has_access(
              CAST(@company AS uuid),CAST(@request AS uuid),
              'recruitment.request.manage')
            AND hr.recruitment_request_has_access(
              CAST(@company AS uuid),CAST(@request AS uuid),
              'recruitment.candidate_invitation.manage'))
      '''),
      parameters: {'company': company,'request': request},
    );
    if (access.isEmpty || access.single[0] != true) {
      throw const OperationDenied();
    }
    final canManageRows = await tx.execute(
      Sql.named('''
        SELECT hr.recruitment_request_has_access(
            CAST(@company AS uuid),CAST(@request AS uuid),
            'recruitment.request.manage')
          AND hr.recruitment_request_has_access(
            CAST(@company AS uuid),CAST(@request AS uuid),
            'recruitment.candidate_invitation.manage')
      '''),
      parameters: {'company': company, 'request': request},
    );
    final canManage = canManageRows.isNotEmpty && canManageRows.single[0] == true;
    final rows = await tx.execute(
      Sql.named('''
        SELECT invitation_id::text,request_id::text,reservation_id::text,
          seat_ordinal,status,expires_at::text,revoked_at::text,consumed_at::text,
          version,created_by::text,created_at::text,updated_at::text,
          replacement_invitation_id::text
        FROM hr.recruitment_candidate_invitation
        WHERE company_id=CAST(@company AS uuid)
          AND request_id=CAST(@request AS uuid)
        ORDER BY created_at DESC,invitation_id
      '''),
      parameters: {'company': company, 'request': request},
    );
    return {
      'items': rows.map((row) => row.toColumnMap()).toList(),
      'capabilities': {'manage': canManage},
    };
  });

  Future<Map<String, dynamic>> issue({
    required String actor,
    required String company,
    required String request,
    required String reservation,
    required int seatOrdinal,
    required String operation,
    required String tokenDigest,
    String? expiresAt,
    void Function()? onReplay,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'recruitment.candidate_invitation.manage',
    scopePermissions: const [
      'recruitment.request.manage',
      'recruitment.candidate_invitation.manage',
    ],
    canonicalInput: jsonEncode([
      'recruitment_candidate_invitation.issue',
      request,reservation,seatOrdinal,expiresAt,
    ]),
    resolveScopeBranches: (tx) => _requestBranches(
      tx, company, request,
    ),
    onReplay: onReplay,
    mutate: (tx) async {
      await _lockApprovedRequest(tx, company, request);
      final rows = await tx.execute(
        Sql.named('''
          INSERT INTO hr.recruitment_candidate_invitation(
            company_id,request_id,reservation_id,seat_ordinal,token_digest,
            status,expires_at,version,created_by,updated_by,last_operation)
          VALUES(CAST(@company AS uuid),CAST(@request AS uuid),
            CAST(@reservation AS uuid),@seat,@digest,'issued',
            COALESCE(CAST(@expires AS timestamptz),now()+interval '7 days'),
            1,CAST(@actor AS uuid),CAST(@actor AS uuid),CAST(@operation AS uuid))
          RETURNING invitation_id::text,request_id::text,reservation_id::text,
            seat_ordinal,status,expires_at::text,version,created_by::text,
            created_at::text,updated_at::text
        '''),
        parameters: {
          'company': company,
          'request': request,
          'reservation': reservation,
          'seat': seatOrdinal,
          'digest': tokenDigest,
          'expires': expiresAt,
          'actor': actor,
          'operation': operation,
        },
      );
      if (rows.isEmpty) throw const OperationDenied();
      final invitation = rows.single.toColumnMap();
      await _event(
        tx,
        company: company,
        invitation: invitation['invitation_id'] as String,
        version: 1,
        type: 'issued',
        actor: actor,
        operation: operation,
      );
      return invitation;
    },
  );

  Future<Map<String, dynamic>> revoke({
    required String actor,
    required String company,
    required String request,
    required String invitation,
    required int version,
    required String operation,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'recruitment.candidate_invitation.manage',
    scopePermissions: const [
      'recruitment.request.manage',
      'recruitment.candidate_invitation.manage',
    ],
    canonicalInput: jsonEncode([
      'recruitment_candidate_invitation.revoke',request,invitation,version,
    ]),
    resolveScopeBranches: (tx) => _requestBranches(tx,company,request),
    mutate: (tx) async {
      await _lockApprovedRequest(tx, company, request);
      final before = await _lockedInvitation(
        tx, company: company, request: request, invitation: invitation,
      );
      if (before == null) throw const OperationDenied();
      if (before['version'] != version || before['status'] != 'issued') {
        throw const OperationConflict();
      }
      final expired = !_date(
        before['expires_at'] as String,
      ).isAfter(DateTime.now().toUtc());
      final type = expired ? 'expired' : 'revoked';
      final rows = await tx.execute(
        Sql.named('''
          UPDATE hr.recruitment_candidate_invitation
          SET status=@status,version=version+1,
            revoked_at=CASE WHEN @status='revoked' THEN now() ELSE NULL END,
            revoked_by=CASE WHEN @status='revoked' THEN CAST(@actor AS uuid) ELSE NULL END,
            updated_by=CAST(@actor AS uuid),last_operation=CAST(@operation AS uuid),
            updated_at=now()
          WHERE company_id=CAST(@company AS uuid)
            AND invitation_id=CAST(@invitation AS uuid)
          RETURNING invitation_id::text,request_id::text,reservation_id::text,
            seat_ordinal,status,expires_at::text,version,created_by::text,
            created_at::text,updated_at::text
        '''),
        parameters: {
          'status': type,
          'actor': actor,
          'operation': operation,
          'company': company,
          'invitation': invitation,
        },
      );
      if (rows.isEmpty) throw const OperationDenied();
      final result = rows.single.toColumnMap();
      await _event(
        tx,
        company: company,
        invitation: invitation,
        version: version + 1,
        type: type,
        actor: actor,
        operation: operation,
      );
      return result;
    },
  );

  Future<Map<String, dynamic>> reissue({
    required String actor,
    required String company,
    required String request,
    required String invitation,
    required int version,
    required String operation,
    required String tokenDigest,
    String? expiresAt,
    void Function()? onReplay,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'recruitment.candidate_invitation.manage',
    scopePermissions: const [
      'recruitment.request.manage',
      'recruitment.candidate_invitation.manage',
    ],
    canonicalInput: jsonEncode([
      'recruitment_candidate_invitation.reissue',
      request,invitation,version,expiresAt,
    ]),
    resolveScopeBranches: (tx) => _requestBranches(tx,company,request),
    onReplay: onReplay,
    mutate: (tx) async {
      await _lockApprovedRequest(tx, company, request);
      final before = await _lockedInvitation(
        tx, company: company, request: request, invitation: invitation,
      );
      if (before == null) throw const OperationDenied();
      final status = before['status'] as String;
      const reissuableStatuses = {'issued', 'revoked', 'expired'};
      if (before['version'] != version ||
          !reissuableStatuses.contains(status) ||
          before['replacement_invitation_id'] != null) {
        throw const OperationConflict();
      }
      final requiredVersionIncrements = status == 'issued' ? 2 : 1;
      if (version > _maxInvitationVersion - requiredVersionIncrements) {
        throw const OperationConflict();
      }

      var oldStatus = status;
      var oldVersion = version;
      if (status == 'issued') {
        final expired = !_date(
          before['expires_at'] as String,
        ).isAfter(DateTime.now().toUtc());
        oldStatus = expired ? 'expired' : 'revoked';
        final oldRows = await tx.execute(
          Sql.named('''
            UPDATE hr.recruitment_candidate_invitation
            SET status=@status,version=version+1,
              revoked_at=CASE WHEN @status='revoked' THEN now() ELSE NULL END,
              revoked_by=CASE WHEN @status='revoked' THEN CAST(@actor AS uuid) ELSE NULL END,
              updated_by=CAST(@actor AS uuid),last_operation=CAST(@operation AS uuid),
              updated_at=now()
            WHERE company_id=CAST(@company AS uuid)
              AND invitation_id=CAST(@invitation AS uuid)
              AND version=@version AND status='issued'
              AND replacement_invitation_id IS NULL
            RETURNING version
          '''),
          parameters: {
            'status': oldStatus,
            'actor': actor,
            'operation': operation,
            'company': company,
            'invitation': invitation,
            'version': version,
          },
        );
        if (oldRows.isEmpty) throw const OperationConflict();
        oldVersion = oldRows.single[0] as int;
        await _event(
          tx,
          company: company,
          invitation: invitation,
          version: oldVersion,
          type: oldStatus,
          actor: actor,
          operation: operation,
        );
      }

      final newRows = await tx.execute(
        Sql.named('''
          INSERT INTO hr.recruitment_candidate_invitation(
            company_id,request_id,reservation_id,seat_ordinal,token_digest,
            status,expires_at,version,created_by,updated_by,last_operation)
          VALUES(CAST(@company AS uuid),CAST(@request AS uuid),
            CAST(@reservation AS uuid),@seat,@digest,'issued',
            COALESCE(CAST(@expires AS timestamptz),now()+interval '7 days'),
            1,CAST(@actor AS uuid),CAST(@actor AS uuid),CAST(@operation AS uuid))
          RETURNING invitation_id::text,request_id::text,reservation_id::text,
            seat_ordinal,status,expires_at::text,version,created_by::text,
            created_at::text,updated_at::text
        '''),
        parameters: {
          'company': company,
          'request': request,
          'reservation': before['reservation_id'],
          'seat': before['seat_ordinal'],
          'digest': tokenDigest,
          'expires': expiresAt,
          'actor': actor,
          'operation': operation,
        },
      );
      if (newRows.isEmpty) throw const OperationDenied();
      final replacement = newRows.single.toColumnMap();
      final replacementId = replacement['invitation_id'] as String;
      await _event(
        tx,
        company: company,
        invitation: replacementId,
        version: 1,
        type: 'issued',
        actor: actor,
        operation: operation,
      );
      final linkedRows = await tx.execute(
        Sql.named('''
          UPDATE hr.recruitment_candidate_invitation
          SET replacement_invitation_id=CAST(@replacement AS uuid),
              version=version+1,updated_by=CAST(@actor AS uuid),
              last_operation=CAST(@operation AS uuid),updated_at=now()
          WHERE company_id=CAST(@company AS uuid)
            AND invitation_id=CAST(@invitation AS uuid)
            AND status=@old_status AND version=@old_version
            AND replacement_invitation_id IS NULL
          RETURNING version
        '''),
        parameters: {
          'replacement': replacementId,
          'actor': actor,
          'operation': operation,
          'company': company,
          'invitation': invitation,
          'old_status': oldStatus,
          'old_version': oldVersion,
        },
      );
      if (linkedRows.isEmpty) throw const OperationConflict();
      await _event(
        tx,
        company: company,
        invitation: invitation,
        version: linkedRows.single[0] as int,
        type: 'replacement_linked',
        actor: actor,
        operation: operation,
      );
      return replacement;
    },
  );

  Future<void> _lockApprovedRequest(
    Session tx,String company,String request,
  ) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT status
        FROM hr.recruitment_request
        WHERE company_id=CAST(@company AS uuid)
          AND id=CAST(@request AS uuid)
        FOR UPDATE
      '''),
      parameters: {'company': company, 'request': request},
    );
    if (rows.isEmpty) throw const OperationDenied();
    if (rows.single[0] != 'approved') throw const OperationConflict();
  }

  Future<Map<String, dynamic>?> _lockedInvitation(
    Session tx, {
    required String company,
    required String request,
    required String invitation,
  }) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT invitation_id::text,request_id::text,reservation_id::text,
          seat_ordinal,status,expires_at::text,version,
          replacement_invitation_id::text
        FROM hr.recruitment_candidate_invitation
        WHERE company_id=CAST(@company AS uuid)
          AND request_id=CAST(@request AS uuid)
          AND invitation_id=CAST(@invitation AS uuid)
        FOR UPDATE
      '''),
      parameters: {
        'company': company,'request': request,'invitation': invitation,
      },
    );
    return rows.isEmpty ? null : rows.single.toColumnMap();
  }

  Future<List<String>?> _requestBranches(
    Session tx,String company,String request,
  ) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT branch_id::text
        FROM hr.recruitment_request_branch_scope(
          CAST(@company AS uuid),CAST(@request AS uuid),
          'recruitment.request.manage')
      '''),
      parameters: {'company': company,'request': request},
    );
    if (rows.isEmpty) throw const OperationDenied();
    final branch = rows.single[0] as String?;
    return branch == null ? null : [branch];
  }

  Future<void> _event(
    Session tx, {
    required String company,
    required String invitation,
    required int version,
    required String type,
    required String actor,
    required String operation,
  }) async {
    await tx.execute(
      Sql.named('''
        INSERT INTO hr.recruitment_candidate_invitation_event(
          company_id,invitation_id,version,event_type,actor_id,operation_id)
        VALUES(CAST(@company AS uuid),CAST(@invitation AS uuid),@version,
          @type,CAST(@actor AS uuid),CAST(@operation AS uuid))
      '''),
      parameters: {
        'company': company,'invitation': invitation,'version': version,
        'type': type,'actor': actor,'operation': operation,
      },
    );
  }

  Future<void> _setActor(Session tx,String actor) async {
    await tx.execute(
      Sql.named("SELECT set_config('hr.actor_id',@actor,true)"),
      parameters: {'actor': actor},
    );
  }

  DateTime _date(String value) => DateTime.parse(value).toUtc();
}
