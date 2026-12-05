import 'dart:convert';
import 'dart:math';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import '../security/field_cipher.dart';

final class ExpenseClaimNotFound implements Exception {
  const ExpenseClaimNotFound();
}

final class ExpenseClaims {
  ExpenseClaims(this.pool, this.cipher)
    : operations = IdempotentOperations(pool);

  final Pool<void> pool;
  final FieldCipher cipher;
  final IdempotentOperations operations;

  Future<String> identitySubject({
    required String actor,
    required String company,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    final scope = await _lockIdentityScope(tx, company);
    return scope['employee_id'] as String;
  });

  Future<Map<String, dynamic>> list({
    required String actor,
    required String company,
    required String employee,
    bool selfService = false,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    final selfScope = selfService
        ? await _lockIdentityScope(tx, company, employee)
        : null;
    final permissions = await tx.execute(
      Sql.named('''
        SELECT hr.expense_claim_employee_access(
            CAST(@company AS uuid),CAST(@employee AS uuid),'expense.claim.read'),
          hr.expense_claim_employee_access(
            CAST(@company AS uuid),CAST(@employee AS uuid),'expense.claim.submit')
      '''),
      parameters: {'company': company, 'employee': employee},
    );
    final canRead = permissions.single[0] == true;
    final canCreate = permissions.single[1] == true;
    final canRevise = canCreate;
    final canWithdraw = canCreate;
    if (!canRead && !canCreate) throw const OperationDenied();
    final claims = <Map<String, dynamic>>[];
    if (canRead) {
      final rows = await tx.execute(
        Sql.named('''
          SELECT c.id::text,c.status,c.version,c.current_revision,
            c.branch_id_at_submission::text,c.submitted_by::text,
            c.created_at::text,c.updated_at::text
          FROM hr.expense_claim c
          WHERE c.company_id=CAST(@company AS uuid)
            AND c.employee_id=CAST(@employee AS uuid)
          ORDER BY c.created_at DESC,c.id DESC LIMIT 200
        '''),
        parameters: {'company': company, 'employee': employee},
      );
      claims.addAll([
        for (final row in rows)
          {
            'id': row[0],
            'status': row[1],
            'version': row[2],
            'current_revision': row[3],
            if (!selfService) 'branch_id_at_submission': row[4],
            if (!selfService) 'submitted_by': row[5],
            'created_at': row[6],
            'updated_at': row[7],
          },
      ]);
    }
    return {
      'claims': claims,
      if (selfScope != null) 'employee_version': selfScope['employee_version'],
      'capabilities': {
        'can_read': canRead,
        'can_create_draft': canCreate,
        'can_revise_draft': canRevise,
        'can_withdraw_draft': canWithdraw,
      },
    };
  });

  Future<Map<String, dynamic>> detail({
    required String actor,
    required String company,
    required String employee,
    required String claim,
    bool selfService = false,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    if (selfService) await _lockIdentityScope(tx, company, employee);
    await _requireDetailEmployeeAccess(tx, company, employee);
    final claimRows = await tx.execute(
      Sql.named('''
        SELECT id::text,status,version,current_revision,
          branch_id_at_submission::text,submitted_by::text,created_at::text,
          updated_at::text
        FROM hr.expense_claim
        WHERE company_id=CAST(@company AS uuid)
          AND employee_id=CAST(@employee AS uuid) AND id=CAST(@claim AS uuid)
      '''),
      parameters: {'company': company, 'employee': employee, 'claim': claim},
    );
    if (claimRows.isEmpty) throw const ExpenseClaimNotFound();
    final claimHeader = _claimHeader(claimRows.single);
    final isCreator = claimRows.single[5] == actor;
    if (selfService) {
      claimHeader.remove('branch_id_at_submission');
      claimHeader.remove('submitted_by');
    }
    final revisionRows = await tx.execute(
      Sql.named('''
        SELECT revision,incurred_on::text,amount::text,currency,
          category_id::text,project_reference,cost_center_id::text,
          purpose_ciphertext,created_by::text,created_at::text
        FROM hr.expense_claim_revision
        WHERE company_id=CAST(@company AS uuid)
          AND employee_id=CAST(@employee AS uuid) AND claim_id=CAST(@claim AS uuid)
        ORDER BY revision
      '''),
      parameters: {'company': company, 'employee': employee, 'claim': claim},
    );
    final revisions = <Map<String, dynamic>>[];
    for (final row in revisionRows) {
      final purpose = await cipher.decrypt(
        row[7] as List<int>,
        company: company,
        employee: employee,
      );
      final text = purpose['purpose'];
      if (text is! String) throw const OperationConflict();
      revisions.add({
        'revision': row[0],
        'incurred_on': row[1],
        'amount': row[2],
        'currency': row[3],
        'category_id': row[4],
        'project_reference': row[5],
        'cost_center_id': row[6],
        'purpose': text,
        if (!selfService) 'created_by': row[8],
        'created_at': row[9],
      });
    }
    final eventRows = await tx.execute(
      Sql.named('''
        SELECT version,event,actor_id::text,created_at::text
        FROM hr.expense_claim_event
        WHERE company_id=CAST(@company AS uuid)
          AND employee_id=CAST(@employee AS uuid) AND claim_id=CAST(@claim AS uuid)
        ORDER BY version
      '''),
      parameters: {'company': company, 'employee': employee, 'claim': claim},
    );
    return {
      'claim': claimHeader,
      'revisions': revisions,
      if (selfService) '_self_is_creator': isCreator,
      'history': [
        for (final row in eventRows)
          {
            'version': row[0],
            'event': row[1],
            if (!selfService) 'actor_id': row[2],
            'created_at': row[3],
          },
      ],
    };
  });

  Future<Map<String, dynamic>> createDraft({
    required String actor,
    required String company,
    required String employee,
    required int employeeVersion,
    required String operation,
    required String incurredOn,
    required String amount,
    required String currency,
    required String? categoryId,
    required String? projectReference,
    required String? costCenterId,
    required String purpose,
    bool selfService = false,
  }) async {
    return operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'expense.claim.submit',
    scopeEmployee: selfService ? null : employee,
    scopePermissions: const ['expense.claim.submit', 'employee.read_sensitive'],
    resolveScopeBranches: selfService
        ? (tx) => _resolveSelfScope(tx, company, employee)
        : null,
    requireActiveBranches: true,
    canonicalInput: jsonEncode([
      'expense.claim.draft.create',
      employee,
      employeeVersion,
      incurredOn,
      amount,
      currency,
      categoryId,
      projectReference,
      costCenterId,
      cipher.fingerprint(purpose),
    ]),
    mutate: (tx) async {
      await _actor(tx, actor);
      if (selfService) await _lockIdentityScope(tx, company, employee);
      final employeeRows = await tx.execute(
        Sql.named('''
          SELECT branch_id::text,employee_version
          FROM hr.expense_claim_employee_snapshot(
            CAST(@company AS uuid),CAST(@employee AS uuid),'expense.claim.submit')
        '''),
        parameters: {
          'company': company,
          'employee': employee,
        },
      );
      if (employeeRows.isEmpty) throw const OperationConflict();
      if (employeeRows.single[1] != employeeVersion) {
        throw const OperationConflict();
      }
      final claimId = _uuidV4();
      final encryptedPurpose = await cipher.encrypt(
        {'purpose': purpose},
        company: company,
        employee: employee,
      );
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.expense_claim(company_id,id,employee_id,
            branch_id_at_submission,status,version,current_revision,submitted_by,
            created_operation)
          VALUES(CAST(@company AS uuid),CAST(@claim AS uuid),
            CAST(@employee AS uuid),CAST(@branch AS uuid),'draft',1,1,
            CAST(@actor AS uuid),CAST(@operation AS uuid))
        '''),
        parameters: {
          'company': company,
          'claim': claimId,
          'employee': employee,
          'branch': employeeRows.single[0],
          'actor': actor,
          'operation': operation,
        },
      );
      await _insertRevision(
        tx,
        actor: actor,
        company: company,
        employee: employee,
        claim: claimId,
        revision: 1,
        operation: operation,
        incurredOn: incurredOn,
        amount: amount,
        currency: currency,
        categoryId: categoryId,
        projectReference: projectReference,
        costCenterId: costCenterId,
        purposeCiphertext: encryptedPurpose,
      );
      await _insertEvent(
        tx,
        actor: actor,
        company: company,
        employee: employee,
        claim: claimId,
        version: 1,
        event: 'draft_created',
        operation: operation,
      );
      await _audit(
        tx,
        actor: actor,
        company: company,
        employee: employee,
        claim: claimId,
        action: 'expense.claim_draft_created',
        version: 1,
        revision: 1,
        event: 'draft_created',
      );
      return {'id': claimId, 'status': 'draft', 'version': 1, 'revision': 1};
    },
  );
  }

  Future<Map<String, dynamic>> reviseDraft({
    required String actor,
    required String company,
    required String employee,
    required String claim,
    required int expectedClaimVersion,
    required String operation,
    required String incurredOn,
    required String amount,
    required String currency,
    required String? categoryId,
    required String? projectReference,
    required String? costCenterId,
    required String purpose,
    bool selfService = false,
  }) async {
    final isCreator = await _isCreatorForMutation(
      actor: actor,
      company: company,
      employee: employee,
      claim: claim,
    );
    return operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'expense.claim.submit',
    scopeEmployee: selfService ? null : employee,
    scopePermissions: [
      'expense.claim.submit',
      'employee.read_sensitive',
      if (!isCreator) 'expense.claim.read',
    ],
    resolveScopeBranches: selfService
        ? (tx) => _resolveSelfScope(tx, company, employee)
        : null,
    requireActiveBranches: true,
    canonicalInput: jsonEncode([
      'expense.claim.draft.revise',
      employee,
      claim,
      expectedClaimVersion,
      incurredOn,
      amount,
      currency,
      categoryId,
      projectReference,
      costCenterId,
      cipher.fingerprint(purpose),
    ]),
    mutate: (tx) async {
      await _actor(tx, actor);
      if (selfService) await _lockIdentityScope(tx, company, employee);
      final rows = await tx.execute(
        Sql.named('''
          SELECT version,current_revision,status
          FROM hr.expense_claim
          WHERE company_id=CAST(@company AS uuid)
            AND employee_id=CAST(@employee AS uuid) AND id=CAST(@claim AS uuid)
          FOR UPDATE
        '''),
        parameters: {'company': company, 'employee': employee, 'claim': claim},
      );
      if (rows.isEmpty) throw const ExpenseClaimNotFound();
      final version = rows.single[0] as int;
      final revision = rows.single[1] as int;
      if (version != expectedClaimVersion || rows.single[2] != 'draft') {
        throw const OperationConflict();
      }
      final nextVersion = version + 1;
      final nextRevision = revision + 1;
      final encryptedPurpose = await cipher.encrypt(
        {'purpose': purpose},
        company: company,
        employee: employee,
      );
      await _insertRevision(
        tx,
        actor: actor,
        company: company,
        employee: employee,
        claim: claim,
        revision: nextRevision,
        operation: operation,
        incurredOn: incurredOn,
        amount: amount,
        currency: currency,
        categoryId: categoryId,
        projectReference: projectReference,
        costCenterId: costCenterId,
        purposeCiphertext: encryptedPurpose,
      );
      await tx.execute(
        Sql.named('''
          UPDATE hr.expense_claim SET current_revision=@revision,
            version=@version,updated_at=now()
          WHERE company_id=CAST(@company AS uuid)
            AND employee_id=CAST(@employee AS uuid) AND id=CAST(@claim AS uuid)
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'claim': claim,
          'version': nextVersion,
          'revision': nextRevision,
        },
      );
      await _insertEvent(
        tx,
        actor: actor,
        company: company,
        employee: employee,
        claim: claim,
        version: nextVersion,
        event: 'draft_revised',
        operation: operation,
      );
      await _audit(
        tx,
        actor: actor,
        company: company,
        employee: employee,
        claim: claim,
        action: 'expense.claim_draft_revised',
        version: nextVersion,
        revision: nextRevision,
        event: 'draft_revised',
      );
      return {
        'id': claim,
        'status': 'draft',
        'version': nextVersion,
        'revision': nextRevision,
      };
    },
    );
  }

  Future<Map<String, dynamic>> withdrawDraft({
    required String actor,
    required String company,
    required String employee,
    required String claim,
    required int expectedClaimVersion,
    required String operation,
    bool selfService = false,
  }) async {
    final isCreator = await _isCreatorForMutation(
      actor: actor,
      company: company,
      employee: employee,
      claim: claim,
    );
    return operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'expense.claim.submit',
    scopeEmployee: selfService ? null : employee,
    scopePermissions: [
      'expense.claim.submit',
      'employee.read_sensitive',
      if (!isCreator) 'expense.claim.read',
    ],
    resolveScopeBranches: selfService
        ? (tx) => _resolveSelfScope(tx, company, employee)
        : null,
    requireActiveBranches: true,
    canonicalInput: jsonEncode([
      'expense.claim.draft.withdraw',
      employee,
      claim,
      expectedClaimVersion,
    ]),
    mutate: (tx) async {
      await _actor(tx, actor);
      if (selfService) await _lockIdentityScope(tx, company, employee);
      final rows = await tx.execute(
        Sql.named('''
          SELECT version,current_revision,status
          FROM hr.expense_claim
          WHERE company_id=CAST(@company AS uuid)
            AND employee_id=CAST(@employee AS uuid) AND id=CAST(@claim AS uuid)
          FOR UPDATE
        '''),
        parameters: {'company': company, 'employee': employee, 'claim': claim},
      );
      if (rows.isEmpty) throw const ExpenseClaimNotFound();
      final version = rows.single[0] as int;
      final revision = rows.single[1] as int;
      if (version != expectedClaimVersion || rows.single[2] != 'draft') {
        throw const OperationConflict();
      }
      final nextVersion = version + 1;
      await tx.execute(
        Sql.named('''
          UPDATE hr.expense_claim SET status='withdrawn',version=@version,
            updated_at=now()
          WHERE company_id=CAST(@company AS uuid)
            AND employee_id=CAST(@employee AS uuid) AND id=CAST(@claim AS uuid)
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'claim': claim,
          'version': nextVersion,
        },
      );
      await _insertEvent(
        tx,
        actor: actor,
        company: company,
        employee: employee,
        claim: claim,
        version: nextVersion,
        event: 'withdrawn',
        operation: operation,
      );
      await _audit(
        tx,
        actor: actor,
        company: company,
        employee: employee,
        claim: claim,
        action: 'expense.claim_draft_withdrawn',
        version: nextVersion,
        revision: revision,
        event: 'withdrawn',
      );
      return {
        'id': claim,
        'status': 'withdrawn',
        'version': nextVersion,
        'revision': revision,
      };
    },
    );
  }

  Future<void> _requireEmployeeAccess(
    Session tx,
    String company,
    String employee,
    String permission,
  ) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT hr.expense_claim_employee_access(
          CAST(@company AS uuid),CAST(@employee AS uuid),@permission)
      '''),
      parameters: {
        'company': company,
        'employee': employee,
        'permission': permission,
      },
    );
    if (rows.single[0] != true) throw const OperationDenied();
  }

  Future<void> _requireDetailEmployeeAccess(
    Session tx,
    String company,
    String employee,
  ) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT hr.expense_claim_employee_access(
            CAST(@company AS uuid),CAST(@employee AS uuid),'expense.claim.read')
          OR hr.expense_claim_employee_access(
            CAST(@company AS uuid),CAST(@employee AS uuid),'expense.claim.submit')
          OR hr.expense_claim_employee_access(
            CAST(@company AS uuid),CAST(@employee AS uuid),'expense.claim.review')
      '''),
      parameters: {'company': company, 'employee': employee},
    );
    if (rows.single[0] != true) throw const OperationDenied();
  }

  Future<bool> _isCreatorForMutation({
    required String actor,
    required String company,
    required String employee,
    required String claim,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    final rows = await tx.execute(
      Sql.named('''
        SELECT submitted_by::text
        FROM hr.expense_claim
        WHERE company_id=CAST(@company AS uuid)
          AND employee_id=CAST(@employee AS uuid) AND id=CAST(@claim AS uuid)
      '''),
      parameters: {'company': company, 'employee': employee, 'claim': claim},
    );
    if (rows.isEmpty) throw const ExpenseClaimNotFound();
    return rows.single[0] == actor;
  });

  Future<void> _insertRevision(
    Session tx, {
    required String actor,
    required String company,
    required String employee,
    required String claim,
    required int revision,
    required String operation,
    required String incurredOn,
    required String amount,
    required String currency,
    required String? categoryId,
    required String? projectReference,
    required String? costCenterId,
    required List<int> purposeCiphertext,
  }) async {
    await tx.execute(
      Sql.named('''
        INSERT INTO hr.expense_claim_revision(company_id,employee_id,claim_id,
          revision,incurred_on,amount,currency,category_id,project_reference,
          cost_center_id,purpose_ciphertext,created_by,operation_id)
        VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),CAST(@claim AS uuid),
          @revision,CAST(@incurred_on AS date),CAST(@amount AS numeric),@currency,
          CAST(@category AS uuid),@project,CAST(@cost_center AS uuid),@purpose,
          CAST(@actor AS uuid),CAST(@operation AS uuid))
      '''),
      parameters: {
        'company': company,
        'employee': employee,
        'claim': claim,
        'revision': revision,
        'incurred_on': incurredOn,
        'amount': amount,
        'currency': currency,
        'category': categoryId,
        'project': projectReference,
        'cost_center': costCenterId,
        'purpose': purposeCiphertext,
        'actor': actor,
        'operation': operation,
      },
    );
  }

  Future<void> _insertEvent(
    Session tx, {
    required String actor,
    required String company,
    required String employee,
    required String claim,
    required int version,
    required String event,
    required String operation,
  }) async {
    await tx.execute(
      Sql.named('''
        INSERT INTO hr.expense_claim_event(company_id,employee_id,claim_id,
          version,event,actor_id,operation_id)
        VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),CAST(@claim AS uuid),
          @version,@event,CAST(@actor AS uuid),CAST(@operation AS uuid))
      '''),
      parameters: {
        'company': company,
        'employee': employee,
        'claim': claim,
        'version': version,
        'event': event,
        'actor': actor,
        'operation': operation,
      },
    );
  }

  Future<void> _audit(
    Session tx, {
    required String actor,
    required String company,
    required String employee,
    required String claim,
    required String action,
    required int version,
    required int revision,
    required String event,
  }) async {
    await tx.execute(
      Sql.named('''
        INSERT INTO hr.audit_event(company_id,user_id,action,resource_id,details)
        VALUES(CAST(@company AS uuid),CAST(@actor AS uuid),@action,
          CAST(@claim AS uuid),CAST(@details AS jsonb))
      '''),
      parameters: {
        'company': company,
        'actor': actor,
        'details': jsonEncode({
          'claim_id': claim,
          'employee_id': employee,
          'event': event,
          'version': version,
          'revision': revision,
        }),
        'action': action,
      },
    );
  }

  Future<void> _actor(Session tx, String actor) async {
    await tx.execute(
      Sql.named("SELECT set_config('hr.actor_id',@actor,true)"),
      parameters: {'actor': actor},
    );
  }

  Future<Map<String, dynamic>> _lockIdentityScope(
    Session tx,
    String company, [
    String? expectedEmployee,
  ]) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT employee_id::text,branch_id::text,employee_version
        FROM hr.lock_employee_identity_scope(CAST(@company AS uuid))
      '''),
      parameters: {'company': company},
    );
    if (rows.isEmpty || (expectedEmployee != null &&
        (rows.single[0] as String?) != expectedEmployee)) {
      throw const OperationDenied();
    }
    return {'employee_id': rows.single[0], 'branch_id': rows.single[1],
      'employee_version': rows.single[2]};
  }

  Future<List<String>?> _resolveSelfScope(
    Session tx,
    String company,
    String employee,
  ) async {
    final scope = await _lockIdentityScope(tx, company, employee);
    final branch = scope['branch_id'] as String?;
    return branch == null ? null : [branch];
  }

  Map<String, dynamic> _claimHeader(List<dynamic> row) => {
    'id': row[0],
    'status': row[1],
    'version': row[2],
    'current_revision': row[3],
    'branch_id_at_submission': row[4],
    'submitted_by': row[5],
    'created_at': row[6],
    'updated_at': row[7],
  };

  String _uuidV4() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }
}
