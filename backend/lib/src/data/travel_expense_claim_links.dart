import 'dart:convert';
import 'dart:math';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';

final class TravelExpenseClaimLinks {
  TravelExpenseClaimLinks(this.pool) : operations = IdempotentOperations(pool);

  final Pool<void> pool;
  final IdempotentOperations operations;

  Future<Map<String, dynamic>> list({
    required String actor,
    required String company,
    required String travelRequest,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    final tripRows = await tx.execute(
      Sql.named('''
        SELECT employee_id::text,branch_id::text,status,version,current_revision,
          current_revision_kind,
          hr.travel_scope_access(company_id,branch_id,'travel.read'),
          hr.travel_scope_access(company_id,branch_id,'travel.manage'),
          hr.travel_scope_access(company_id,branch_id,'travel.review'),
          (branch_id IS NULL OR hr.attendance_branch_is_active(company_id,branch_id)),
          EXISTS (SELECT 1 FROM hr.expense_claim_employee_snapshot(
            company_id,employee_id,'expense.claim.submit') snapshot
            WHERE snapshot.branch_id IS NOT DISTINCT FROM hr.travel_request.branch_id)
        FROM hr.travel_request WHERE company_id=CAST(@company AS uuid)
          AND id=CAST(@travel AS uuid)
      '''),
      parameters: {'company': company, 'travel': travelRequest},
    );
    if (tripRows.isEmpty) throw const OperationDenied();
    final trip = tripRows.single;
    final employee = trip[0] as String;
    final canTravelRead = trip[6] == true || trip[7] == true || trip[8] == true;
    final employeePermissions = await tx.execute(
      Sql.named('''
        SELECT hr.expense_claim_employee_access(
            CAST(@company AS uuid),CAST(@employee AS uuid),'expense.claim.read'),
          hr.expense_claim_employee_access(
            CAST(@company AS uuid),CAST(@employee AS uuid),'expense.claim.submit'),
          hr.employee_has_access(
            CAST(@company AS uuid),CAST(@employee AS uuid),'employee.read_sensitive')
      '''),
      parameters: {'company': company, 'employee': employee},
    );
    final canClaimRead = employeePermissions.single[0] == true;
    final canClaimSubmit = employeePermissions.single[1] == true;
    final canReadSensitive = employeePermissions.single[2] == true;
    if (!canTravelRead || !canReadSensitive || !canClaimRead) {
      throw const OperationDenied();
    }
    final rows = await tx.execute(
      Sql.named('''
        SELECT link_id::text,claim_id::text,claim_status,claim_version,
          claim_revision,linked_at::text,linked_by::text,approved_travel_revision,
          review_required
        FROM hr.travel_expense_claim_links_for_employee(
          CAST(@company AS uuid),CAST(@travel AS uuid))
        ORDER BY linked_at,link_id
      '''),
      parameters: {'company': company, 'travel': travelRequest},
    );
    final canLink = trip[2] == 'approved'
        && const {'submission', 'amendment'}.contains(trip[5])
        && trip[7] == true
        && trip[9] == true
        && trip[10] == true
        && canReadSensitive
        && canClaimSubmit;
    return {
      'links': [
        for (final row in rows)
          {
            'id': row[0],
            'claim_id': row[1],
            'claim_status': row[2],
            'claim_version': row[3],
            'claim_revision': row[4],
            'linked_at': row[5],
            'linked_by': row[6],
            'approved_travel_revision': row[7],
            'review_required': row[8],
          },
      ],
      'capabilities': {'can_link': canLink},
    };
  });

  Future<Map<String, dynamic>> link({
    required String actor,
    required String company,
    required String travelRequest,
    required String claim,
    required int claimVersion,
    required int travelVersion,
    required String operation,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'travel.manage',
    scopePermissions: const ['travel.manage'],
    resolveScopeBranches: (tx) async {
      final rows = await tx.execute(
        Sql.named('''
          SELECT branch_id::text FROM hr.travel_expense_claim_link_context(
            CAST(@company AS uuid),CAST(@travel AS uuid),CAST(@claim AS uuid))
        '''),
        parameters: {
          'company': company,
          'travel': travelRequest,
          'claim': claim,
        },
      );
      if (rows.isEmpty) throw const OperationDenied();
      final branch = rows.single[0] as String?;
      return branch == null ? null : [branch];
    },
    requireActiveBranches: true,
    canonicalInput: jsonEncode([
      'travel.expense_claim.link',
      travelRequest,
      claim,
      claimVersion,
      travelVersion,
    ]),
    mutate: (tx) async {
      final contexts = await tx.execute(
        Sql.named('''
          SELECT employee_id::text,branch_id::text,travel_status,
            travel_version,travel_revision,travel_revision_kind,
            claim_status,claim_version,claim_revision,claim_branch_id::text
          FROM hr.lock_travel_expense_claim_link_context(
            CAST(@company AS uuid),CAST(@travel AS uuid),CAST(@claim AS uuid))
        '''),
        parameters: {
          'company': company,
          'travel': travelRequest,
          'claim': claim,
        },
      );
      if (contexts.isEmpty) throw const OperationDenied();
      final row = contexts.single;
      if (row[3] != travelVersion || row[7] != claimVersion ||
          row[2] != 'approved' || row[5] != 'submission' && row[5] != 'amendment' ||
          row[6] != 'draft' || row[1] != row[9]) {
        throw const OperationConflict();
      }
      final linkId = _uuidV4();
      final inserted = await tx.execute(
        Sql.named('''
          INSERT INTO hr.travel_expense_claim_link(
            company_id,id,employee_id,travel_request_id,claim_id,branch_id,
            baseline_travel_revision,linked_travel_version,linked_claim_version,
            linked_claim_revision,linked_by,operation_id)
          VALUES(CAST(@company AS uuid),CAST(@id AS uuid),CAST(@employee AS uuid),
            CAST(@travel AS uuid),CAST(@claim AS uuid),CAST(@branch AS uuid),
            @travelRevision,@travelVersion,@claimVersion,@claimRevision,
            CAST(@actor AS uuid),CAST(@operation AS uuid))
          RETURNING id::text,travel_request_id::text,claim_id::text,
            linked_claim_version,linked_travel_version
        '''),
        parameters: {
          'company': company,
          'id': linkId,
          'employee': row[0],
          'travel': travelRequest,
          'claim': claim,
          'branch': row[1],
          'travelRevision': row[4],
          'travelVersion': row[3],
          'claimVersion': row[7],
          'claimRevision': row[8],
          'actor': actor,
          'operation': operation,
        },
      );
      if (inserted.isEmpty) throw const OperationConflict();
      final value = inserted.single;
      return {
        'link': {
          'id': value[0],
          'travel_request_id': value[1],
          'claim_id': value[2],
          'claim_version': value[3],
          'travel_version': value[4],
        },
      };
    },
  );

  Future<void> _actor(Session tx, String actor) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT id FROM hr.app_user WHERE id=CAST(@actor AS uuid)
          AND disabled_at IS NULL
      '''),
      parameters: {'actor': actor},
    );
    if (rows.isEmpty) throw const OperationDenied();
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
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-'
        '${hex.substring(16, 20)}-${hex.substring(20)}';
  }
}
