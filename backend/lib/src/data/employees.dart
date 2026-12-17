import 'dart:convert';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import '../security/field_cipher.dart';
import '../security/passwords.dart';

final class Employees {
  Employees(this.pool, this.cipher) : operations = IdempotentOperations(pool);

  final Pool<void> pool;
  final FieldCipher cipher;
  final IdempotentOperations operations;
  static const _organizationLinkCorrectionPermissions = [
    'employee.organization_link.correct',
    'employee.manage',
    'employee.read_sensitive',
    'organization.manage',
  ];
  static final _uuid = RegExp(
    r'^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$',
    caseSensitive: false,
  );

  Future<
    ({
      List<Map<String, dynamic>> items,
      List<Map<String, dynamic>> branches,
      List<Map<String, dynamic>> organizationUnits,
      bool canManage,
      bool canReadSensitive,
      bool canCorrectOrganizationLink,
    })
  >
  list(String actor, String company) => pool.runTx((tx) async {
    await _actor(tx, actor);
    final access = await tx.execute(
      Sql.named('''
        SELECT hr.can_access(CAST(@company AS uuid),'employee.read')
          OR hr.can_access(CAST(@company AS uuid),'employee.manage'),
          hr.can_access(CAST(@company AS uuid),'employee.manage'),
          hr.can_access(CAST(@company AS uuid),'employee.read_sensitive'),
          hr.can_access(CAST(@company AS uuid),'branch.read')
            OR hr.can_access(CAST(@company AS uuid),'branch.manage')
            OR EXISTS (SELECT 1 FROM hr.branch b
              WHERE b.company_id=CAST(@company AS uuid) AND b.archived_at IS NULL
                AND (hr.can_access_branch(CAST(@company AS uuid),b.id,'branch.read')
                  OR hr.can_access_branch(CAST(@company AS uuid),b.id,'branch.manage')
                  OR hr.can_access_branch(CAST(@company AS uuid),b.id,'employee.read')
                  OR hr.can_access_branch(CAST(@company AS uuid),b.id,'employee.manage'))),
          hr.can_access(CAST(@company AS uuid),'organization.read')
            OR hr.can_access(CAST(@company AS uuid),'organization.manage'),
          EXISTS (SELECT 1 FROM hr.branch b
            WHERE b.company_id=CAST(@company AS uuid) AND b.archived_at IS NULL
              AND (hr.can_access_branch(CAST(@company AS uuid),b.id,'employee.read')
                OR hr.can_access_branch(CAST(@company AS uuid),b.id,'employee.manage'))),
          EXISTS (SELECT 1 FROM hr.branch b
            WHERE b.company_id=CAST(@company AS uuid) AND b.archived_at IS NULL
              AND (hr.can_access_branch(CAST(@company AS uuid),b.id,'organization.read')
                OR hr.can_access_branch(CAST(@company AS uuid),b.id,'organization.manage'))),
          hr.can_access(CAST(@company AS uuid),'employee.organization_link.correct')
            AND hr.can_access(CAST(@company AS uuid),'employee.manage')
            AND hr.can_access(CAST(@company AS uuid),'employee.read_sensitive')
            AND hr.can_access(CAST(@company AS uuid),'organization.manage')
      '''),
      parameters: {'company': company},
    );
    if (access.single[0] != true && access.single[5] != true) {
      throw const OperationDenied();
    }
    final canReadSensitive = access.single[2] == true;
    final rows = await tx.execute(
      Sql.named('''
        SELECT e.id::text,e.company_id::text,e.employee_no,e.status,e.hire_date::text,
          e.branch_id::text,e.organization_unit_id::text,e.version,
          CASE WHEN e.branch_id IS NULL THEN
            hr.can_access(e.company_id,'employee.manage')
          ELSE hr.can_access_branch(e.company_id,e.branch_id,'employee.manage') END
            AS can_manage,
          CASE WHEN e.branch_id IS NULL THEN
            hr.can_access(e.company_id,'employee.read_sensitive')
          ELSE hr.can_access_branch(e.company_id,e.branch_id,'employee.read_sensitive') END
            AS can_read_sensitive,
          title_assignment.id::text AS job_title_assignment_id,
          title_assignment.job_title_id::text AS job_title_id,
          title_assignment.title_code AS job_title_code,
          title_assignment.name_ar AS job_title_name_ar,
          title_assignment.name_en AS job_title_name_en,
          title_assignment.name_fr AS job_title_name_fr,
          title_assignment.effective_from::text AS job_title_effective_from,
          title_assignment.employee_version AS job_title_employee_version,
          grade_assignment.id::text AS grade_assignment_id,
          grade_assignment.grade_id::text AS grade_id,
          grade_assignment.grade_code AS grade_code,
          grade_assignment.name_ar AS grade_name_ar,
          grade_assignment.name_en AS grade_name_en,
          grade_assignment.name_fr AS grade_name_fr,
          grade_assignment.effective_from::text AS grade_effective_from,
          grade_assignment.employee_version AS grade_employee_version,
          type_assignment.id::text AS employment_type_assignment_id,
          type_assignment.employment_type_id::text AS employment_type_id,
          type_assignment.type_code AS employment_type_code,
          type_assignment.classification AS employment_type_classification,
          type_assignment.name_ar AS employment_type_name_ar,
          type_assignment.name_en AS employment_type_name_en,
          type_assignment.name_fr AS employment_type_name_fr,
          type_assignment.effective_from::text AS employment_type_effective_from,
          type_assignment.employee_version AS employment_type_employee_version,
          p.payload_ciphertext
        FROM hr.employee e
        LEFT JOIN LATERAL (
          SELECT a.id,a.job_title_id,a.title_code,a.name_ar,a.name_en,a.name_fr,
            a.effective_from,a.employee_version
          FROM hr.employee_job_title_assignment a
          WHERE a.company_id=e.company_id AND a.employee_id=e.id
            AND a.effective_from<=CURRENT_DATE
          ORDER BY a.effective_from DESC,a.created_at DESC LIMIT 1
        ) title_assignment ON TRUE
        LEFT JOIN LATERAL (
          SELECT a.id,a.grade_id,a.grade_code,a.name_ar,a.name_en,a.name_fr,
            a.effective_from,a.employee_version
          FROM hr.employee_grade_assignment a
          WHERE a.company_id=e.company_id AND a.employee_id=e.id
            AND a.effective_from<=CURRENT_DATE
          ORDER BY a.effective_from DESC,a.created_at DESC LIMIT 1
        ) grade_assignment ON TRUE
        LEFT JOIN LATERAL (
          SELECT a.id,a.employment_type_id,a.type_code,a.classification,
            a.name_ar,a.name_en,a.name_fr,a.effective_from,a.employee_version
          FROM hr.employee_employment_type_assignment a
          WHERE a.company_id=e.company_id AND a.employee_id=e.id
            AND a.effective_from<=CURRENT_DATE
          ORDER BY a.effective_from DESC,a.created_at DESC LIMIT 1
        ) type_assignment ON TRUE
        LEFT JOIN hr.employee_private p ON p.company_id=e.company_id AND p.employee_id=e.id
        WHERE e.company_id=CAST(@company AS uuid) AND e.archived_at IS NULL
          AND ((e.branch_id IS NULL AND (
            hr.can_access(e.company_id,'employee.read')
            OR hr.can_access(e.company_id,'employee.manage')
          )) OR (e.branch_id IS NOT NULL AND (
            hr.can_access_branch(e.company_id,e.branch_id,'employee.read')
            OR hr.can_access_branch(e.company_id,e.branch_id,'employee.manage')
          )))
        ORDER BY e.employee_no LIMIT 500
      '''),
      parameters: {'company': company},
    );
    final items = <Map<String, dynamic>>[];
    for (final row in rows) {
      final employee = row.toColumnMap();
      final assignmentId = employee.remove('job_title_assignment_id');
      final assignedTitleId = employee.remove('job_title_id');
      final assignedTitleCode = employee.remove('job_title_code');
      final assignedNameAr = employee.remove('job_title_name_ar');
      final assignedNameEn = employee.remove('job_title_name_en');
      final assignedNameFr = employee.remove('job_title_name_fr');
      final assignedEffectiveFrom = employee.remove('job_title_effective_from');
      final assignedEmployeeVersion = employee.remove(
        'job_title_employee_version',
      );
      employee['job_title_assignment'] = assignmentId == null
          ? null
          : {
              'id': assignmentId,
              'job_title_id': assignedTitleId,
              'code': assignedTitleCode,
              'name_ar': assignedNameAr,
              'name_en': assignedNameEn,
              'name_fr': assignedNameFr,
              'effective_from': assignedEffectiveFrom,
              'employee_version': assignedEmployeeVersion,
            };
      final gradeAssignmentId = employee.remove('grade_assignment_id');
      final assignedGradeId = employee.remove('grade_id');
      final assignedGradeCode = employee.remove('grade_code');
      final assignedGradeNameAr = employee.remove('grade_name_ar');
      final assignedGradeNameEn = employee.remove('grade_name_en');
      final assignedGradeNameFr = employee.remove('grade_name_fr');
      final assignedGradeEffectiveFrom = employee.remove('grade_effective_from');
      final assignedGradeEmployeeVersion = employee.remove(
        'grade_employee_version',
      );
      employee['grade_assignment'] = gradeAssignmentId == null
          ? null
          : {
              'id': gradeAssignmentId,
              'grade_id': assignedGradeId,
              'code': assignedGradeCode,
              'name_ar': assignedGradeNameAr,
              'name_en': assignedGradeNameEn,
              'name_fr': assignedGradeNameFr,
              'effective_from': assignedGradeEffectiveFrom,
              'employee_version': assignedGradeEmployeeVersion,
            };
      final employmentTypeAssignmentId = employee.remove(
        'employment_type_assignment_id',
      );
      final assignedEmploymentTypeId = employee.remove('employment_type_id');
      final assignedEmploymentTypeCode = employee.remove(
        'employment_type_code',
      );
      final assignedClassification = employee.remove(
        'employment_type_classification',
      );
      final assignedEmploymentTypeNameAr = employee.remove(
        'employment_type_name_ar',
      );
      final assignedEmploymentTypeNameEn = employee.remove(
        'employment_type_name_en',
      );
      final assignedEmploymentTypeNameFr = employee.remove(
        'employment_type_name_fr',
      );
      final assignedEmploymentTypeEffectiveFrom = employee.remove(
        'employment_type_effective_from',
      );
      final assignedEmploymentTypeEmployeeVersion = employee.remove(
        'employment_type_employee_version',
      );
      employee['employment_type_assignment'] = employmentTypeAssignmentId == null
          ? null
          : {
              'id': employmentTypeAssignmentId,
              'employment_type_id': assignedEmploymentTypeId,
              'code': assignedEmploymentTypeCode,
              'classification': assignedClassification,
              'name_ar': assignedEmploymentTypeNameAr,
              'name_en': assignedEmploymentTypeNameEn,
              'name_fr': assignedEmploymentTypeNameFr,
              'effective_from': assignedEmploymentTypeEffectiveFrom,
              'employee_version': assignedEmploymentTypeEmployeeVersion,
            };
      employee['personal'] = null;
      final encrypted = employee.remove('payload_ciphertext');
      if (employee['can_read_sensitive'] == true && encrypted != null) {
        employee['personal'] = await cipher.decrypt(
          encrypted as List<int>,
          company: company,
          employee: employee['id'] as String,
        );
      }
      items.add(employee);
    }
    final branches = <Map<String, dynamic>>[];
    if (access.single[3] == true) {
      final branchRows = await tx.execute(
        Sql.named('''
              SELECT id::text,code,name_ar,name_en,name_fr,version,false AS archived,
                hr.can_access_branch(CAST(@company AS uuid),id,'employee.manage')
                  AS can_manage_employees,
                hr.can_access_branch(CAST(@company AS uuid),id,'employee.read_sensitive')
                  AS can_read_sensitive,
                (hr.can_access_branch(CAST(@company AS uuid),id,'employee.manage')
                  AND hr.can_access_branch(CAST(@company AS uuid),id,'employee.read_sensitive'))
                  AS can_create_employee
              FROM hr.branch WHERE company_id=CAST(@company AS uuid)
                AND archived_at IS NULL
                AND (hr.can_access_branch(CAST(@company AS uuid),id,'branch.read')
                  OR hr.can_access_branch(CAST(@company AS uuid),id,'branch.manage')
                  OR hr.can_access_branch(CAST(@company AS uuid),id,'employee.read')
                  OR hr.can_access_branch(CAST(@company AS uuid),id,'employee.manage'))
              ORDER BY code
            '''),
        parameters: {'company': company},
      );
      branches.addAll(branchRows.map((row) => row.toColumnMap()));
    }
    final organizationUnits = <Map<String, dynamic>>[];
    if (access.single[4] == true || access.single[6] == true) {
      final unitRows = await tx.execute(
        Sql.named('''
              SELECT u.id::text,u.kind,u.code,u.name_ar,u.name_en,u.name_fr,u.version,
                0 AS depth,u.parent_id::text,u.branch_id::text,false AS archived,
                parent.code AS parent_code,branch.code AS branch_code
              FROM hr.organization_unit u
              LEFT JOIN hr.organization_unit parent ON parent.id=u.parent_id
              LEFT JOIN hr.branch branch ON branch.id=u.branch_id
              WHERE u.company_id=CAST(@company AS uuid) AND u.archived_at IS NULL
                AND ((u.branch_id IS NULL AND (
                  hr.can_access(CAST(@company AS uuid),'organization.read')
                  OR hr.can_access(CAST(@company AS uuid),'organization.manage')
                )) OR (u.branch_id IS NOT NULL AND (
                  hr.can_access_branch(CAST(@company AS uuid),u.branch_id,'organization.read')
                  OR hr.can_access_branch(CAST(@company AS uuid),u.branch_id,'organization.manage')
                )))
              ORDER BY u.code
            '''),
        parameters: {'company': company},
      );
      organizationUnits.addAll(unitRows.map((row) => row.toColumnMap()));
    }
    return (
      items: items,
      branches: branches,
      organizationUnits: organizationUnits,
      canManage: access.single[1] == true,
      canReadSensitive: canReadSensitive,
      canCorrectOrganizationLink: access.single[7] == true,
    );
  });

  Future<Map<String, dynamic>> listOrganizationLinkCorrections({
    required String actor,
    required String company,
    required List<int> sessionDigest,
    required int limit,
    String? cursor,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    await IdempotentOperations.acquireAuthorizationGate(
      tx,
      AuthorizationGate(
        company: company,
        actorIds: [actor],
        mode: AuthorizationGateMode.shared,
      ),
    );
    await _authorizeOrganizationLinkCorrection(
      tx,
      actor: actor,
      company: company,
      sessionDigest: sessionDigest,
    );
    final after = _decodeOrganizationLinkCorrectionCursor(
      cursor,
      actor: actor,
      company: company,
      limit: limit,
    );
    final rows = await tx.execute(
      Sql.named('''
        SELECT e.id::text AS employee_id,e.employee_no,
          e.version AS employee_version,e.branch_id::text AS branch_id,
          unit.id::text AS organization_unit_id,unit.code AS organization_unit_code,
          unit.name_ar AS organization_unit_name_ar,
          unit.name_en AS organization_unit_name_en,
          unit.name_fr AS organization_unit_name_fr
        FROM hr.employee e
        JOIN hr.organization_unit unit
          ON unit.company_id=e.company_id AND unit.id=e.organization_unit_id
        WHERE e.company_id=CAST(@company AS uuid)
          AND e.status='terminated' AND e.archived_at IS NOT NULL
          AND e.organization_unit_id IS NOT NULL
          AND (unit.branch_id IS NULL OR unit.branch_id IS NOT DISTINCT FROM e.branch_id)
          AND (@after_employee_no IS NULL OR
            ROW(e.employee_no,e.id)>
              ROW(@after_employee_no,CAST(@after_employee_id AS uuid)))
        ORDER BY e.employee_no,e.id
        LIMIT @fetch_limit
      '''),
      parameters: {
        'company': company,
        'after_employee_no': after?['employee_no'],
        'after_employee_id': after?['employee_id'],
        'fetch_limit': limit + 1,
      },
    );
    final hasMore = rows.length > limit;
    final pageRows = hasMore ? rows.take(limit).toList() : rows;
    final corrections = pageRows.map((row) => row.toColumnMap()).toList();
    final nextCursor = hasMore && corrections.isNotEmpty
        ? _encodeOrganizationLinkCorrectionCursor(
            actor: actor,
            company: company,
            limit: limit,
            employeeNo: corrections.last['employee_no'] as String,
            employeeId: corrections.last['employee_id'] as String,
          )
        : null;
    return {'corrections': corrections, 'next_cursor': nextCursor};
  });

  Future<Map<String, dynamic>> correctArchivedOrganizationLink({
    required String actor,
    required String company,
    required String employee,
    required String operation,
    required int version,
    required String reason,
    required List<int> sessionDigest,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    final gate = AuthorizationGate(
      company: company,
      actorIds: [actor],
      mode: AuthorizationGateMode.shared,
    );
    await IdempotentOperations.acquireAuthorizationGate(tx, gate);
    await _authorizeOrganizationLinkCorrection(
      tx,
      actor: actor,
      company: company,
      sessionDigest: sessionDigest,
    );
    final normalizedReason = reason.trim();
    return operations.apply(
      actor: actor,
      company: company,
      operation: operation,
      permission: 'employee.organization_link.correct',
      scopePermissions: _organizationLinkCorrectionPermissions,
      authorizationGate: null,
      withinTransaction: tx,
      canonicalInput: jsonEncode([
        'employee.organization_link.correct',
        company.toLowerCase(),
        employee.toLowerCase(),
        version,
        normalizedReason,
      ]),
      mutate: (transaction) async {
        await transaction.execute(
          Sql.named('''
            SELECT pg_advisory_xact_lock(
              hashtextextended(
                CAST(CAST(@company AS uuid) AS text)||':organization_tree',0))
          '''),
          parameters: {'company': company},
        );
        final rows = await transaction.execute(
          Sql.named('''
            SELECT employee_id,previous_organization_unit_id,version
            FROM hr.correct_archived_employee_organization_link(
              CAST(@company AS uuid),CAST(@employee AS uuid),@version)
          '''),
          parameters: {
            'company': company,
            'employee': employee,
            'version': version,
          },
        );
        if (rows.length != 1) throw const OperationConflict();
        final updated = rows.single;
        final nextVersion = updated[2] as int;
        final previousUnit = updated[1] as String;
        await _history(
          transaction,
          actor,
          company,
          employee,
          'organization_link_corrected',
          nextVersion,
          ['organization_unit_id'],
        );
        await transaction.execute(
          Sql.named('''
            INSERT INTO hr.employee_organization_link_correction_detail(
              company_id,employee_id,actor_id,previous_organization_unit_id,
              previous_version,new_version,reason)
            VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),
              CAST(@actor AS uuid),CAST(@previous_unit AS uuid),@previous_version,
              @new_version,@reason)
          '''),
          parameters: {
            'company': company,
            'employee': employee,
            'actor': actor,
            'previous_unit': previousUnit,
            'previous_version': version,
            'new_version': nextVersion,
            'reason': normalizedReason,
          },
        );
        await transaction.execute(
          Sql.named('''
            INSERT INTO hr.audit_event(company_id,user_id,action,resource_id,details)
            VALUES(CAST(@company AS uuid),CAST(@actor AS uuid),
              'employee.organization_link_corrected',CAST(@employee AS uuid),
              CAST(@details AS jsonb))
          '''),
          parameters: {
            'company': company,
            'actor': actor,
            'employee': employee,
            'details': jsonEncode({
              'changed_fields': ['organization_unit_id'],
              'reason': normalizedReason,
              'version': nextVersion,
            }),
          },
        );
        return {
          'employee_id': employee.toLowerCase(),
          'version': nextVersion,
          'corrected': true,
        };
      },
    );
  });

  Future<void> _authorizeOrganizationLinkCorrection(
    Session tx, {
    required String actor,
    required String company,
    required List<int> sessionDigest,
  }) async {
    final session = await tx.execute(
      Sql.named('''
        SELECT s.user_id::text
        FROM hr.session s
        JOIN hr.app_user u ON u.id=s.user_id
        JOIN hr.membership m ON m.user_id=s.user_id
          AND m.company_id=CAST(@company AS uuid)
        JOIN hr.company c ON c.id=m.company_id
        WHERE s.token_digest=@session_digest
          AND s.user_id=CAST(@actor AS uuid)
          AND s.revoked_at IS NULL AND s.expires_at>clock_timestamp()
          AND u.disabled_at IS NULL AND c.archived_at IS NULL
        FOR SHARE OF s,u,m,c
      '''),
      parameters: {
        'session_digest': sessionDigest,
        'actor': actor,
        'company': company,
      },
    );
    if (session.isEmpty || (session.single[0] as String) != actor) {
      throw const OperationDenied();
    }
    final permissions = await tx.execute(
      Sql.named('''
        SELECT COALESCE(bool_and(hr.can_access(CAST(@company AS uuid),scope.permission)),false)
        FROM unnest(CAST(@permissions AS text[])) AS scope(permission)
      '''),
      parameters: {
        'company': company,
        'permissions': _organizationLinkCorrectionPermissions,
      },
    );
    if (permissions.single[0] != true) throw const OperationDenied();
  }

  Map<String, dynamic>? _decodeOrganizationLinkCorrectionCursor(
    String? token, {
    required String actor,
    required String company,
    required int limit,
  }) {
    if (token == null) return null;
    try {
      if (token.isEmpty || token.length > 2048 ||
          !RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(token)) {
        throw const FormatException('Invalid cursor');
      }
      final decoded = jsonDecode(
        utf8.decode(base64Url.decode(base64Url.normalize(token))),
      );
      if (decoded is! Map<String, dynamic> || decoded.length != 9 ||
          !decoded.keys.toSet().containsAll({
            'v','company','actor','filter','limit','employee_no',
            'employee_id','expires_at','signature',
          })) {
        throw const FormatException('Invalid cursor');
      }
      final employeeNo = decoded['employee_no'];
      final employeeId = decoded['employee_id'];
      final expiresAt = decoded['expires_at'];
      if (decoded['v'] != 1 || decoded['company'] != company.toLowerCase() ||
          decoded['actor'] != actor.toLowerCase() ||
          decoded['filter'] != 'terminated_archived_linked_unit_v1' ||
          decoded['limit'] != limit || employeeNo is! String ||
          employeeId is! String || expiresAt is! int ||
          !RegExp(r'^[A-Z0-9_-]{2,32}$').hasMatch(employeeNo) ||
          !_uuid.hasMatch(employeeId)) {
        throw const FormatException('Invalid cursor');
      }
      final now = DateTime.now().toUtc().millisecondsSinceEpoch;
      if (expiresAt <= now || expiresAt > now + const Duration(minutes: 15).inMilliseconds + 1000) {
        throw const FormatException('Invalid cursor');
      }
      final signature = decoded['signature'];
      final expected = _organizationLinkCorrectionCursorSignature(
        actor: actor,
        company: company,
        limit: limit,
        employeeNo: employeeNo,
        employeeId: employeeId.toLowerCase(),
        expiresAt: expiresAt,
      );
      if (signature is! String || !_constantTimeEquals(signature, expected)) {
        throw const FormatException('Invalid cursor');
      }
      return {
        'employee_no': employeeNo,
        'employee_id': employeeId.toLowerCase(),
      };
    } on FormatException {
      throw const FormatException('Invalid cursor');
    }
  }

  String _encodeOrganizationLinkCorrectionCursor({
    required String actor,
    required String company,
    required int limit,
    required String employeeNo,
    required String employeeId,
  }) {
    final expiresAt = DateTime.now()
        .toUtc()
        .add(const Duration(minutes: 15))
        .millisecondsSinceEpoch;
    final cursor = <String, dynamic>{
      'v': 1,
      'company': company.toLowerCase(),
      'actor': actor.toLowerCase(),
      'filter': 'terminated_archived_linked_unit_v1',
      'limit': limit,
      'employee_no': employeeNo,
      'employee_id': employeeId.toLowerCase(),
      'expires_at': expiresAt,
      'signature': _organizationLinkCorrectionCursorSignature(
        actor: actor,
        company: company,
        limit: limit,
        employeeNo: employeeNo,
        employeeId: employeeId.toLowerCase(),
        expiresAt: expiresAt,
      ),
    };
    return base64Url.encode(utf8.encode(jsonEncode(cursor))).replaceAll('=', '');
  }

  String _organizationLinkCorrectionCursorSignature({
    required String actor,
    required String company,
    required int limit,
    required String employeeNo,
    required String employeeId,
    required int expiresAt,
  }) => cipher.fingerprint(jsonEncode([
    'employee-org-link-correction-cursor:v1',
    company.toLowerCase(),
    actor.toLowerCase(),
    'terminated_archived_linked_unit_v1',
    limit,
    employeeNo,
    employeeId.toLowerCase(),
    expiresAt,
  ]));

  bool _constantTimeEquals(String left, String right) {
    final leftBytes = utf8.encode(left);
    final rightBytes = utf8.encode(right);
    if (leftBytes.length != rightBytes.length) return false;
    var difference = 0;
    for (var index = 0; index < leftBytes.length; index++) {
      difference |= leftBytes[index] ^ rightBytes[index];
    }
    return difference == 0;
  }

  Future<Map<String, dynamic>> create({
    required String actor,
    required String company,
    required String operation,
    required String? employeeNo,
    required String hireDate,
    required String? branch,
    required String? organizationUnit,
    required Map<String, dynamic> personal,
    String? jobTitle,
    String? jobTitleEffectiveFrom,
    String? grade,
    String? gradeEffectiveFrom,
    String? employmentType,
    String? employmentTypeEffectiveFrom,
    Session? withinTransaction,
    void Function()? onReplay,
  }) {
    final personalDigest = cipher.fingerprint(jsonEncode(personal));
    final canonical = jsonEncode([
      'employee.create',
      employeeNo,
      hireDate,
      branch,
      organizationUnit,
      personalDigest,
      jobTitle,
      jobTitleEffectiveFrom,
      grade,
      gradeEffectiveFrom,
      employmentType,
      employmentTypeEffectiveFrom,
    ]);
    return operations.apply(
      actor: actor,
      company: company,
      operation: operation,
      permission: 'employee.manage',
      canonicalInput: canonical,
      scopeBranches: branch == null ? null : [branch],
      scopePermissions: ['employee.manage', 'employee.read_sensitive'],
      withinTransaction: withinTransaction,
      onReplay: onReplay,
      mutate: (tx) async {
        final privateAllowed = await tx.execute(
          Sql.named('''
            SELECT CASE WHEN CAST(@branch AS uuid) IS NULL
              THEN hr.can_access(CAST(@company AS uuid),'employee.read_sensitive')
              ELSE hr.can_access_branch(CAST(@company AS uuid),CAST(@branch AS uuid),
                'employee.read_sensitive') END
          '''),
          parameters: {'company': company, 'branch': branch},
        );
        if (privateAllowed.single[0] != true) throw const OperationDenied();
        final employeeId = _uuidV4();
        String code;
        if (employeeNo == null) {
          await tx.execute(
            Sql.named(
              'SELECT pg_advisory_xact_lock(hashtextextended(@company,0))',
            ),
            parameters: {'company': company},
          );
          final next = await tx.execute(
            Sql.named('''
              SELECT COALESCE(MAX(substring(employee_no FROM 5)::bigint),0)+1
              FROM hr.employee WHERE company_id=CAST(@company AS uuid)
                AND employee_no ~ '^EMP-[0-9]+\$'
            '''),
            parameters: {'company': company},
          );
          code = 'EMP-${(next.single[0] as int).toString().padLeft(6, '0')}';
        } else {
          code = employeeNo;
        }
        final encrypted = await cipher.encrypt(
          personal,
          company: company,
          employee: employeeId,
        );
        final rows = await tx.execute(
          Sql.named('''
            INSERT INTO hr.employee(id,company_id,employee_no,hire_date,branch_id,organization_unit_id)
            VALUES(CAST(@id AS uuid),CAST(@company AS uuid),@employee_no,CAST(@hire_date AS date),
              CAST(@branch AS uuid),CAST(@unit AS uuid))
            RETURNING id::text,company_id::text,employee_no,status,hire_date::text,
              branch_id::text,organization_unit_id::text,version
          '''),
          parameters: {
            'id': employeeId,
            'company': company,
            'employee_no': code,
            'hire_date': hireDate,
            'branch': branch,
            'unit': organizationUnit,
          },
        );
        final record = rows.single.toColumnMap();
        if (jobTitle != null) {
          await _insertJobTitleAssignment(
            tx,
            actor: actor,
            company: company,
            employee: employeeId,
            title: jobTitle,
            effectiveFrom: jobTitleEffectiveFrom ?? hireDate,
            employeeVersion: 1,
          );
        }
        if (grade != null) {
          await _insertGradeAssignment(
            tx,
            actor: actor,
            company: company,
            employee: employeeId,
            grade: grade,
            effectiveFrom: gradeEffectiveFrom ?? hireDate,
            employeeVersion: 1,
          );
        }
        if (employmentType != null) {
          await _insertEmploymentTypeAssignment(
            tx,
            actor: actor,
            company: company,
            employee: employeeId,
            employmentType: employmentType,
            effectiveFrom: employmentTypeEffectiveFrom ?? hireDate,
            employeeVersion: 1,
          );
        }
        record['job_title_assignment'] = await _currentJobTitleAssignment(
          tx,
          company,
          employeeId,
        );
        record['grade_assignment'] = await _currentGradeAssignment(
          tx,
          company,
          employeeId,
        );
        record['employment_type_assignment'] =
            await _currentEmploymentTypeAssignment(tx, company, employeeId);
        await tx.execute(
          Sql.named('''
            INSERT INTO hr.employee_private(company_id,employee_id,payload_ciphertext)
            VALUES(CAST(@company AS uuid),CAST(@id AS uuid),@payload)
          '''),
          parameters: {
            'company': company,
            'id': employeeId,
            'payload': encrypted,
          },
        );
        await _setEmailFingerprint(
          tx,
          company,
          employeeId,
          personal['email'] as String? ?? '',
        );
        await _history(tx, actor, company, employeeId, 'created', 1, [
          'employee_no',
          'hire_date',
          'branch_id',
          'organization_unit_id',
          if (jobTitle != null) 'job_title_assignment',
          if (grade != null) 'grade_assignment',
          if (employmentType != null) 'employment_type_assignment',
          ...personal.keys,
        ]);
        await _audit(tx, actor, company, employeeId, 'employee.created', [
          'employee_no',
          'hire_date',
          'branch_id',
          'organization_unit_id',
          if (jobTitle != null) 'job_title_assignment',
          if (grade != null) 'grade_assignment',
          if (employmentType != null) 'employment_type_assignment',
          ...personal.keys,
        ]);
        return record;
      },
    );
  }

  Future<Map<String, dynamic>> update({
    required String actor,
    required String company,
    required String employee,
    required String operation,
    required int version,
    required String employeeNo,
    required String hireDate,
    required String? expectedSourceBranch,
    required String? branch,
    required String? organizationUnit,
    required Map<String, dynamic> personal,
    String? jobTitle,
    String? jobTitleEffectiveFrom,
    String? grade,
    String? gradeEffectiveFrom,
    String? employmentType,
    String? employmentTypeEffectiveFrom,
    Session? withinTransaction,
    void Function()? onReplay,
  }) {
    final canonical = jsonEncode([
      'employee.update',
      employee,
      version,
      employeeNo,
      hireDate,
      expectedSourceBranch,
      branch,
      organizationUnit,
      cipher.fingerprint(jsonEncode(personal)),
      jobTitle,
      jobTitleEffectiveFrom,
      grade,
      gradeEffectiveFrom,
      employmentType,
      employmentTypeEffectiveFrom,
    ]);
    return operations.apply(
      actor: actor,
      company: company,
      operation: operation,
      permission: 'employee.manage',
      canonicalInput: canonical,
      scopeBranches: expectedSourceBranch == null || branch == null
          ? null
          : [expectedSourceBranch, branch],
      scopePermissions: ['employee.manage', 'employee.read_sensitive'],
      withinTransaction: withinTransaction,
      onReplay: onReplay,
      mutate: (tx) async {
        final previousRows = await tx.execute(
          Sql.named('''
            SELECT id::text,company_id::text,employee_no,status,hire_date::text,
              branch_id::text,organization_unit_id::text,version
            FROM hr.employee WHERE id=CAST(@id AS uuid)
              AND company_id=CAST(@company AS uuid) AND version=@version
              AND archived_at IS NULL FOR UPDATE
          '''),
          parameters: {'id': employee, 'company': company, 'version': version},
        );
        if (previousRows.isEmpty) throw const OperationConflict();
        final previous = previousRows.single.toColumnMap();
        if (previous['branch_id'] != expectedSourceBranch) {
          throw const OperationConflict();
        }
        final sensitiveAllowed = await tx.execute(
          Sql.named('''
            SELECT
              CASE WHEN CAST(@source AS uuid) IS NULL
                THEN hr.can_access(CAST(@company AS uuid),'employee.read_sensitive')
                ELSE hr.can_access_branch(CAST(@company AS uuid),CAST(@source AS uuid),
                  'employee.read_sensitive') END
              AND CASE WHEN CAST(@target AS uuid) IS NULL
                THEN hr.can_access(CAST(@company AS uuid),'employee.read_sensitive')
                ELSE hr.can_access_branch(CAST(@company AS uuid),CAST(@target AS uuid),
                  'employee.read_sensitive') END
          '''),
          parameters: {
            'company': company,
            'source': expectedSourceBranch,
            'target': branch,
          },
        );
        if (sensitiveAllowed.single[0] != true) {
          throw const OperationDenied();
        }
        final privateRows = await tx.execute(
          Sql.named('''
            SELECT payload_ciphertext FROM hr.employee_private
            WHERE company_id=CAST(@company AS uuid) AND employee_id=CAST(@id AS uuid)
            FOR UPDATE
          '''),
          parameters: {'company': company, 'id': employee},
        );
        if (privateRows.isEmpty) throw const OperationConflict();
        final oldPersonal = await cipher.decrypt(
          privateRows.single[0] as List<int>,
          company: company,
          employee: employee,
        );
        final changed = <String>[];
        if (previous['employee_no'] != employeeNo) {
          changed.add('employee_no');
        }
        if (previous['hire_date'] != hireDate) changed.add('hire_date');
        if (previous['branch_id'] != branch) changed.add('branch_id');
        if (previous['organization_unit_id'] != organizationUnit) {
          changed.add('organization_unit_id');
        }
        var assignTitle = false;
        if (jobTitle != null) {
          final titleDate = jobTitleEffectiveFrom;
          final currentTitle = await tx.execute(
            Sql.named('''
              SELECT job_title_id::text FROM hr.employee_job_title_assignment
              WHERE company_id=CAST(@company AS uuid)
                AND employee_id=CAST(@employee AS uuid)
                AND effective_from<=COALESCE(CAST(@effective AS date),CURRENT_DATE)
              ORDER BY effective_from DESC,created_at DESC LIMIT 1
            '''),
            parameters: {
              'company': company,
              'employee': employee,
              'effective': titleDate,
            },
          );
          assignTitle = currentTitle.isEmpty ||
              currentTitle.single[0] != jobTitle;
          if (assignTitle && titleDate == null) {
            throw const FormatException(
              'An effective date is required when changing the job title',
            );
          }
          if (assignTitle) changed.add('job_title_assignment');
        } else if (jobTitleEffectiveFrom != null) {
          throw const FormatException(
            'A job title is required with an effective date',
          );
        }
        var assignGrade = false;
        if (grade != null) {
          final gradeDate = gradeEffectiveFrom;
          final currentGrade = await tx.execute(
            Sql.named('''
              SELECT grade_id::text FROM hr.employee_grade_assignment
              WHERE company_id=CAST(@company AS uuid)
                AND employee_id=CAST(@employee AS uuid)
                AND effective_from<=COALESCE(CAST(@effective AS date),CURRENT_DATE)
              ORDER BY effective_from DESC,created_at DESC LIMIT 1
            '''),
            parameters: {
              'company': company,
              'employee': employee,
              'effective': gradeDate,
            },
          );
          assignGrade = currentGrade.isEmpty || currentGrade.single[0] != grade;
          if (assignGrade && gradeDate == null) {
            throw const FormatException(
              'An effective date is required when changing the grade',
            );
          }
          if (assignGrade) changed.add('grade_assignment');
        } else if (gradeEffectiveFrom != null) {
          throw const FormatException(
            'A grade is required with an effective date',
          );
        }
        var assignEmploymentType = false;
        if (employmentType != null) {
          final typeDate = employmentTypeEffectiveFrom;
          final currentType = await tx.execute(
            Sql.named('''
              SELECT employment_type_id::text
              FROM hr.employee_employment_type_assignment
              WHERE company_id=CAST(@company AS uuid)
                AND employee_id=CAST(@employee AS uuid)
                AND effective_from<=COALESCE(CAST(@effective AS date),CURRENT_DATE)
              ORDER BY effective_from DESC,created_at DESC LIMIT 1
            '''),
            parameters: {
              'company': company,
              'employee': employee,
              'effective': typeDate,
            },
          );
          assignEmploymentType = currentType.isEmpty ||
              currentType.single[0] != employmentType;
          if (assignEmploymentType && typeDate == null) {
            throw const FormatException(
              'An effective date is required when changing employment type',
            );
          }
          if (assignEmploymentType) {
            changed.add('employment_type_assignment');
          }
        } else if (employmentTypeEffectiveFrom != null) {
          throw const FormatException(
            'An employment type is required with an effective date',
          );
        }
        for (final key in personal.keys) {
          if (oldPersonal[key] != personal[key]) changed.add(key);
        }
        if (changed.isEmpty) {
          previous['job_title_assignment'] = await _currentJobTitleAssignment(
            tx,
            company,
            employee,
          );
          previous['grade_assignment'] = await _currentGradeAssignment(
            tx,
            company,
            employee,
          );
          previous['employment_type_assignment'] =
              await _currentEmploymentTypeAssignment(tx, company, employee);
          return previous;
        }
        final encrypted = await cipher.encrypt(
          personal,
          company: company,
          employee: employee,
        );
        final updatedRows = await tx.execute(
          Sql.named('''
            UPDATE hr.employee SET employee_no=@employee_no,hire_date=CAST(@hire_date AS date),
              branch_id=CAST(@branch AS uuid),organization_unit_id=CAST(@unit AS uuid),
              version=version+1,updated_at=now()
            WHERE id=CAST(@id AS uuid) AND company_id=CAST(@company AS uuid)
            RETURNING id::text,company_id::text,employee_no,status,hire_date::text,
              branch_id::text,organization_unit_id::text,version
          '''),
          parameters: {
            'id': employee,
            'company': company,
            'employee_no': employeeNo,
            'hire_date': hireDate,
            'branch': branch,
            'unit': organizationUnit,
          },
        );
        await tx.execute(
          Sql.named('''
            UPDATE hr.employee_private SET payload_ciphertext=@payload,updated_at=now()
            WHERE company_id=CAST(@company AS uuid) AND employee_id=CAST(@id AS uuid)
          '''),
          parameters: {
            'company': company,
            'id': employee,
            'payload': encrypted,
          },
        );
        final oldEmail = (oldPersonal['email'] as String? ?? '')
            .trim()
            .toLowerCase();
        final newEmail = (personal['email'] as String? ?? '')
            .trim()
            .toLowerCase();
        if (oldEmail != newEmail) {
          await tx.execute(
            Sql.named('''
              DELETE FROM hr.employee_private_index
              WHERE company_id=CAST(@company AS uuid)
                AND employee_id=CAST(@id AS uuid) AND index_type='email'
            '''),
            parameters: {'company': company, 'id': employee},
          );
          await _setEmailFingerprint(tx, company, employee, newEmail);
        }
        final record = updatedRows.single.toColumnMap();
        if (assignTitle) {
          await _insertJobTitleAssignment(
            tx,
            actor: actor,
            company: company,
            employee: employee,
            title: jobTitle!,
            effectiveFrom: jobTitleEffectiveFrom!,
            employeeVersion: record['version'] as int,
          );
        }
        if (assignGrade) {
          await _insertGradeAssignment(
            tx,
            actor: actor,
            company: company,
            employee: employee,
            grade: grade!,
            effectiveFrom: gradeEffectiveFrom!,
            employeeVersion: record['version'] as int,
          );
        }
        if (assignEmploymentType) {
          await _insertEmploymentTypeAssignment(
            tx,
            actor: actor,
            company: company,
            employee: employee,
            employmentType: employmentType!,
            effectiveFrom: employmentTypeEffectiveFrom!,
            employeeVersion: record['version'] as int,
          );
        }
        record['job_title_assignment'] = await _currentJobTitleAssignment(
          tx,
          company,
          employee,
        );
        record['grade_assignment'] = await _currentGradeAssignment(
          tx,
          company,
          employee,
        );
        record['employment_type_assignment'] =
            await _currentEmploymentTypeAssignment(tx, company, employee);
        await _history(
          tx,
          actor,
          company,
          employee,
          'updated',
          record['version'] as int,
          changed,
        );
        await _audit(tx, actor, company, employee, 'employee.updated', changed);
        return record;
      },
    );
  }

  Future<List<Map<String, dynamic>>> bulk({
    required String actor,
    required String company,
    required List<int> sessionDigest,
    required String mode,
    required List<Map<String, dynamic>> rows,
  }) => pool.runTx((tx) async {
    await tx.execute('SET TRANSACTION ISOLATION LEVEL READ COMMITTED');
    await _actor(tx, actor);
    final targets = <String?>[
      for (final row in rows)
        mode == 'update' ? row['employee_id'] as String : null,
    ];
    final destinations = <String?>[
      for (final row in rows) row['branch_id'] as String?,
    ];
    final units = <String?>[
      for (final row in rows) row['organization_unit_id'] as String?,
    ];
    final preflight = await tx.execute(
      Sql.named('''
        SELECT hr.l07_preflight_employee_batch(
          CAST(@company AS uuid),CAST(@actor AS uuid),@session_digest,@mode,
          CAST(@targets AS uuid[]),CAST(@branches AS uuid[]),CAST(@units AS uuid[]))
      '''),
      parameters: {
        'company': company,
        'actor': actor,
        'session_digest': sessionDigest,
        'mode': mode,
        'targets': targets,
        'branches': destinations,
        'units': units,
      },
    );
    if (preflight.single[0] != true) throw const OperationDenied();

    final sourceBranches = <String?>[for (var i = 0; i < rows.length; i++) null];
    if (mode == 'update') {
      final employeeIds = targets.cast<String>();
      final current = await tx.execute(
        Sql.named('''
          SELECT id::text,branch_id::text FROM hr.employee
          WHERE company_id=CAST(@company AS uuid) AND id=ANY(CAST(@employees AS uuid[]))
          ORDER BY id
        '''),
        parameters: {'company': company, 'employees': employeeIds},
      );
      if (current.length != rows.length) throw const OperationDenied();
      final byId = <String, String?>{
        for (final row in current) row[0] as String: row[1] as String?,
      };
      for (var i = 0; i < rows.length; i++) {
        final source = byId[employeeIds[i]];
        if (!byId.containsKey(employeeIds[i])) throw const OperationDenied();
        sourceBranches[i] = source;
      }
    }

    final permissions = ['employee.manage', 'employee.read_sensitive'];
    final canonicals = <String>[];
    final receiptScopes = <List<String>?>[];
    for (var i = 0; i < rows.length; i++) {
      final row = rows[i];
      final personalDigest = cipher.fingerprint(
        jsonEncode(row['personal'] as Map<String, dynamic>),
      );
      if (mode == 'create') {
        canonicals.add(jsonEncode([
          'employee.create',
          row['employee_no'],
          row['hire_date'],
          row['branch_id'],
          row['organization_unit_id'],
          personalDigest,
          row['job_title_id'],
          row['job_title_effective_from'],
          row['grade_id'],
          row['grade_effective_from'],
          row['employment_type_id'],
          row['employment_type_effective_from'],
        ]));
        final branch = row['branch_id'] as String?;
        receiptScopes.add(branch == null ? null : [branch]);
      } else {
        final source = sourceBranches[i];
        final destination = row['branch_id'] as String?;
        canonicals.add(jsonEncode([
          'employee.update',
          row['employee_id'],
          row['expected_version'],
          row['employee_no'],
          row['hire_date'],
          source,
          destination,
          row['organization_unit_id'],
          personalDigest,
          row['job_title_id'],
          row['job_title_effective_from'],
          row['grade_id'],
          row['grade_effective_from'],
          row['employment_type_id'],
          row['employment_type_effective_from'],
        ]));
        receiptScopes.add(
          source == null || destination == null ? null : [source, destination],
        );
      }
    }
    if (canonicals.any((value) => utf8.encode(value).length > 65536)) {
      throw const FormatException('Bulk row exceeds the operation limit');
    }

    // Inspect every visible row receipt before opening any write savepoint.
    final previouslyRecorded = <Map<String, dynamic>?>[];
    for (var i = 0; i < rows.length; i++) {
      previouslyRecorded.add(
        await operations.readOutcomeInTransaction(
          transaction: tx,
          actor: actor,
          company: company,
          operation: rows[i]['operation_id'] as String,
          permission: 'employee.manage',
          canonicalInput: canonicals[i],
          scopeBranches: receiptScopes[i],
          scopePermissions: permissions,
        ),
      );
    }

    final results = <Map<String, dynamic>>[];
    for (var i = 0; i < rows.length; i++) {
      final row = rows[i];
      final previous = previouslyRecorded[i];
      if (previous != null) {
        results.add(_bulkReplayResult(i, previous));
        continue;
      }

      final savepoint = 'l07_row_$i';
      await tx.execute('SAVEPOINT $savepoint');
      var replayedConcurrently = false;
      try {
        final Map<String, dynamic> record;
        if (mode == 'create') {
          record = await create(
            actor: actor,
            company: company,
            operation: row['operation_id'] as String,
            employeeNo: row['employee_no'] as String?,
            hireDate: row['hire_date'] as String,
            branch: row['branch_id'] as String?,
            organizationUnit: row['organization_unit_id'] as String?,
            personal: row['personal'] as Map<String, dynamic>,
            jobTitle: row['job_title_id'] as String?,
            jobTitleEffectiveFrom: row['job_title_effective_from'] as String?,
            grade: row['grade_id'] as String?,
            gradeEffectiveFrom: row['grade_effective_from'] as String?,
            employmentType: row['employment_type_id'] as String?,
            employmentTypeEffectiveFrom:
                row['employment_type_effective_from'] as String?,
            withinTransaction: tx,
            onReplay: () => replayedConcurrently = true,
          );
        } else {
          record = await update(
            actor: actor,
            company: company,
            employee: row['employee_id'] as String,
            operation: row['operation_id'] as String,
            version: row['expected_version'] as int,
            employeeNo: row['employee_no'] as String,
            hireDate: row['hire_date'] as String,
            expectedSourceBranch: sourceBranches[i],
            branch: row['branch_id'] as String?,
            organizationUnit: row['organization_unit_id'] as String?,
            personal: row['personal'] as Map<String, dynamic>,
            jobTitle: row['job_title_id'] as String?,
            jobTitleEffectiveFrom: row['job_title_effective_from'] as String?,
            grade: row['grade_id'] as String?,
            gradeEffectiveFrom: row['grade_effective_from'] as String?,
            employmentType: row['employment_type_id'] as String?,
            employmentTypeEffectiveFrom:
                row['employment_type_effective_from'] as String?,
            withinTransaction: tx,
            onReplay: () => replayedConcurrently = true,
          );
        }
        await tx.execute('RELEASE SAVEPOINT $savepoint');
        if (_isStoredBulkFailure(record)) {
          results.add(_bulkReplayResult(i, record));
        } else {
          results.add({
            'row_index': i,
            'status': replayedConcurrently
                ? 'replayed'
                : (mode == 'create' ? 'created' : 'updated'),
            'employee_id': record['id'],
          });
        }
      } on OperationDenied {
        rethrow;
      } on OperationConflict catch (error) {
        await tx.execute('ROLLBACK TO SAVEPOINT $savepoint');
        await tx.execute('RELEASE SAVEPOINT $savepoint');
        // A mismatched receipt is a whole-request conflict; row-version conflicts
        // are partial outcomes only after the full authorization preflight.
        final nowRecorded = await operations.readOutcomeInTransaction(
          transaction: tx,
          actor: actor,
          company: company,
          operation: row['operation_id'] as String,
          permission: 'employee.manage',
          canonicalInput: canonicals[i],
          scopeBranches: receiptScopes[i],
          scopePermissions: permissions,
        );
        if (nowRecorded != null) throw error;
        results.add(await _recordBulkFailure(
          tx,
          actor: actor,
          company: company,
          rowIndex: i,
          operation: row['operation_id'] as String,
          canonicalInput: canonicals[i],
          scopeBranches: receiptScopes[i],
          scopePermissions: permissions,
          outcome: 'conflict',
          error: 'employee_conflict',
        ));
      } on FormatException {
        await tx.execute('ROLLBACK TO SAVEPOINT $savepoint');
        await tx.execute('RELEASE SAVEPOINT $savepoint');
        results.add(await _recordBulkFailure(
          tx,
          actor: actor,
          company: company,
          rowIndex: i,
          operation: row['operation_id'] as String,
          canonicalInput: canonicals[i],
          scopeBranches: receiptScopes[i],
          scopePermissions: permissions,
          outcome: 'invalid',
          error: 'invalid_employee',
        ));
      } on ServerException catch (error) {
        final classified = _classifyBulkFailure(error);
        if (classified == null) rethrow;
        await tx.execute('ROLLBACK TO SAVEPOINT $savepoint');
        await tx.execute('RELEASE SAVEPOINT $savepoint');
        results.add(await _recordBulkFailure(
          tx,
          actor: actor,
          company: company,
          rowIndex: i,
          operation: row['operation_id'] as String,
          canonicalInput: canonicals[i],
          scopeBranches: receiptScopes[i],
          scopePermissions: permissions,
          outcome: classified.$1,
          error: classified.$2,
        ));
      }
    }
    final sessionStillValid = await tx.execute(
      Sql.named('''
        SELECT EXISTS (
          SELECT 1 FROM hr.session
          WHERE token_digest=@session_digest AND user_id=CAST(@actor AS uuid)
            AND revoked_at IS NULL AND expires_at>clock_timestamp()
        )
      '''),
      parameters: {'session_digest': sessionDigest, 'actor': actor},
    );
    if (sessionStillValid.single[0] != true) throw const OperationDenied();
    return results;
  });

  Map<String, dynamic> _bulkReplayResult(
    int index,
    Map<String, dynamic> stored,
  ) {
    if (_isStoredBulkFailure(stored)) {
      return {
        'row_index': index,
        'status': 'replayed',
        'outcome': stored['_l07_outcome'],
        'error': stored['error'],
      };
    }
    return {
      'row_index': index,
      'status': 'replayed',
      'employee_id': stored['id'],
    };
  }

  bool _isStoredBulkFailure(Map<String, dynamic> response) =>
      response['_l07_outcome'] == 'invalid' ||
      response['_l07_outcome'] == 'conflict';

  Future<Map<String, dynamic>> _recordBulkFailure(
    Session tx, {
    required String actor,
    required String company,
    required int rowIndex,
    required String operation,
    required String canonicalInput,
    required List<String>? scopeBranches,
    required List<String> scopePermissions,
    required String outcome,
    required String error,
  }) async {
    final stored = await operations.storeOutcomeInTransaction(
      transaction: tx,
      actor: actor,
      company: company,
      operation: operation,
      permission: 'employee.manage',
      canonicalInput: canonicalInput,
      scopeBranches: scopeBranches,
      scopePermissions: scopePermissions,
      response: {'_l07_outcome': outcome, 'error': error},
    );
    return stored.replayed
        ? _bulkReplayResult(rowIndex, stored.result)
        : {
            'row_index': rowIndex,
            'status': outcome,
            'error': error,
          };
  }

  (String, String)? _classifyBulkFailure(ServerException error) {
    return switch (error.code) {
      // The client exposes a SQLSTATE here, not a trustworthy constraint-level
      // duplicate diagnosis. Keep uniqueness and version conflicts indistinct.
      '23505' || 'P0409' => ('conflict', 'employee_conflict'),
      '23514' || '22023' || '22P02' || '22007' =>
        ('invalid', 'invalid_employee'),
      _ => null,
    };
  }

  Future<Map<String, dynamic>> transfer({
    required String actor,
    required String company,
    required String employee,
    required String operation,
    required int version,
    required String? expectedSourceBranch,
    required String? branch,
    required String? organizationUnit,
    String? effectiveFrom,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    canonicalInput: jsonEncode([
      'employee.transfer',
      employee,
      version,
      expectedSourceBranch,
      branch,
      organizationUnit,
      effectiveFrom,
    ]),
    scopeBranches: expectedSourceBranch == null || branch == null
        ? null
        : [expectedSourceBranch, branch],
    mutate: (tx) async {
      final rows = await tx.execute(
        Sql.named('''
          SELECT id::text,company_id::text,employee_no,status,hire_date::text,
            branch_id::text,organization_unit_id::text,version
          FROM hr.employee WHERE id=CAST(@id AS uuid)
            AND company_id=CAST(@company AS uuid) AND version=@version
            AND archived_at IS NULL FOR UPDATE
        '''),
        parameters: {'id': employee, 'company': company, 'version': version},
      );
      if (rows.isEmpty) throw const OperationConflict();
      final previous = rows.single.toColumnMap();
      if (previous['branch_id'] != expectedSourceBranch ||
          previous['status'] == 'terminated' ||
          (previous['branch_id'] == branch &&
              previous['organization_unit_id'] == organizationUnit)) {
        throw const OperationConflict();
      }
      final effectiveDateRows = await tx.execute(
        Sql.named('''
          SELECT effective_on::text,effective_on>CURRENT_DATE
          FROM (SELECT COALESCE(CAST(@effective AS date),CURRENT_DATE) AS effective_on) date_value
        '''),
        parameters: {'effective': effectiveFrom},
      );
      final effectiveDate = effectiveDateRows.single[0] as String;
      if (effectiveDateRows.single[1] == true) {
        throw const FormatException(
          'Future employee transfers are not supported.',
        );
      }
      final changed = <String>[];
      if (previous['branch_id'] != branch) changed.add('branch_id');
      if (previous['organization_unit_id'] != organizationUnit) {
        changed.add('organization_unit_id');
      }
      final updated = await tx.execute(
        Sql.named('''
          UPDATE hr.employee SET branch_id=CAST(@branch AS uuid),
            organization_unit_id=CAST(@unit AS uuid),version=version+1,updated_at=now()
          WHERE id=CAST(@id AS uuid) AND company_id=CAST(@company AS uuid)
          RETURNING id::text,company_id::text,employee_no,status,hire_date::text,
            branch_id::text,organization_unit_id::text,version
        '''),
        parameters: {
          'id': employee,
          'company': company,
          'branch': branch,
          'unit': organizationUnit,
        },
      );
      final record = updated.single.toColumnMap();
      final nextVersion = record['version'] as int;
      record['effective_from'] = effectiveDate;
      await _history(
        tx,
        actor,
        company,
        employee,
        'transferred',
        nextVersion,
        changed,
      );
      await _audit(
        tx,
        actor,
        company,
        employee,
        'employee.transferred',
        changed,
        extraDetails: {
          'version': nextVersion,
          'effective_from': effectiveDate,
          'from': {
            'branch_id': previous['branch_id'],
            'organization_unit_id': previous['organization_unit_id'],
          },
          'to': {
            'branch_id': record['branch_id'],
            'organization_unit_id': record['organization_unit_id'],
          },
        },
      );
      return record;
    },
  );

  Future<Map<String, dynamic>> setStatus({
    required String actor,
    required String company,
    required String employee,
    required String operation,
    required int version,
    required String? expectedSourceBranch,
    required bool expectedSourceBranchProvided,
    required String status,
    required String? rehireDate,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    canonicalInput: jsonEncode([
      'employee.status',
      employee,
      version,
      expectedSourceBranch,
      expectedSourceBranchProvided,
      status,
      rehireDate,
    ]),
    scopePermissions: const ['employee.manage'],
    resolveScopeBranches: (tx) async {
      final scoped = await tx.execute(
        Sql.named('''
          SELECT branch_id::text FROM hr.lock_authorized_employee(
            CAST(@company AS uuid),CAST(@employee AS uuid),
            ARRAY['employee.manage']::text[])
        '''),
        parameters: {'company': company, 'employee': employee},
      );
      if (scoped.isEmpty) throw const OperationDenied();
      final branch = scoped.single[0] as String?;
      return branch == null ? null : [branch];
    },
    mutate: (tx) async {
      final current = await tx.execute(
        Sql.named('''
          SELECT status,branch_id::text FROM hr.employee WHERE id=CAST(@id AS uuid)
            AND company_id=CAST(@company AS uuid) AND version=@version AND archived_at IS NULL
          FOR UPDATE
        '''),
        parameters: {'id': employee, 'company': company, 'version': version},
      );
      if (current.isEmpty ||
          (expectedSourceBranchProvided &&
              current.single[1] != expectedSourceBranch) ||
          !{'active', 'suspended', 'terminated'}.contains(status)) {
        throw const OperationConflict();
      }
      final previous = current.single[0] as String;
      if (previous == status) throw const OperationConflict();
      if (previous == 'terminated' &&
              (status != 'active' || rehireDate == null) ||
          previous != 'terminated' && rehireDate != null) {
        throw const OperationConflict();
      }
      final action = status == 'terminated'
          ? 'terminated'
          : previous == 'terminated'
          ? 'rehired'
          : status == 'suspended'
          ? 'suspended'
          : 'reactivated';
      final rows = await tx.execute(
        Sql.named('''
          UPDATE hr.employee SET status=@status,
            hire_date=COALESCE(CAST(@hire_date AS date),hire_date),
            version=version+1,updated_at=now()
          WHERE id=CAST(@id AS uuid) AND company_id=CAST(@company AS uuid)
          RETURNING id::text,company_id::text,employee_no,status,hire_date::text,
            branch_id::text,organization_unit_id::text,version
        '''),
        parameters: {
          'id': employee,
          'company': company,
          'status': status,
          'hire_date': rehireDate,
        },
      );
      final record = rows.single.toColumnMap();
      final fields = action == 'rehired' ? ['status', 'hire_date'] : ['status'];
      await _history(
        tx,
        actor,
        company,
        employee,
        action,
        record['version'] as int,
        fields,
      );
      await _audit(tx, actor, company, employee, 'employee.$action', fields);
      return record;
    },
  );

  Future<void> archive({
    required String actor,
    required String company,
    required String employee,
    required String operation,
    required int version,
    required String? expectedSourceBranch,
    required bool expectedSourceBranchProvided,
  }) async {
    await operations.apply(
      actor: actor,
      company: company,
      operation: operation,
      permission: 'employee.manage',
      canonicalInput: jsonEncode([
        'employee.archive',
        employee,
        version,
        expectedSourceBranch,
        expectedSourceBranchProvided,
      ]),
      scopePermissions: const ['employee.manage'],
      resolveScopeBranches: (tx) async {
        final scoped = await tx.execute(
          Sql.named('''
            SELECT branch_id::text FROM hr.lock_authorized_employee(
              CAST(@company AS uuid),CAST(@employee AS uuid),
              ARRAY['employee.manage']::text[])
          '''),
          parameters: {'company': company, 'employee': employee},
        );
        if (scoped.isEmpty) throw const OperationDenied();
        final branch = scoped.single[0] as String?;
        return branch == null ? null : [branch];
      },
      mutate: (tx) async {
        final prior = await tx.execute(
          Sql.named('''
            SELECT branch_id::text FROM hr.employee
            WHERE id=CAST(@id AS uuid) AND company_id=CAST(@company AS uuid)
              AND version=@version AND archived_at IS NULL FOR UPDATE
          '''),
          parameters: {'id': employee, 'company': company, 'version': version},
        );
        if (prior.isEmpty ||
            (expectedSourceBranchProvided &&
                prior.single[0] != expectedSourceBranch)) {
          throw const OperationConflict();
        }
        final rows = await tx.execute(
          Sql.named('''
            UPDATE hr.employee SET archived_at=now(),version=version+1,updated_at=now()
            WHERE id=CAST(@id AS uuid) AND company_id=CAST(@company AS uuid)
              AND version=@version AND archived_at IS NULL
            RETURNING id::text,version
          '''),
          parameters: {'id': employee, 'company': company, 'version': version},
        );
        if (rows.isEmpty) throw const OperationConflict();
        final nextVersion = rows.single[1] as int;
        await _history(tx, actor, company, employee, 'archived', nextVersion, [
          'archived_at',
        ]);
        await _audit(tx, actor, company, employee, 'employee.archived', [
          'archived_at',
        ]);
        return {'id': employee, 'version': nextVersion};
      },
    );
  }

  Future<List<Map<String, dynamic>>> history(
    String actor,
    String company,
    String employee,
  ) => pool.runTx((tx) async {
    await _actor(tx, actor);
    final access = await tx.execute(
      Sql.named('''
        SELECT scoped.branch_id::text,
          CASE WHEN scoped.branch_id IS NULL THEN
            hr.can_access(CAST(@company AS uuid),'employee.read')
              OR hr.can_access(CAST(@company AS uuid),'employee.manage')
          ELSE
            hr.can_access_branch(CAST(@company AS uuid),scoped.branch_id,'employee.read')
              OR hr.can_access_branch(CAST(@company AS uuid),scoped.branch_id,'employee.manage')
          END AS can_read_history
        FROM hr.lock_authorized_employee(
          CAST(@company AS uuid),CAST(@employee AS uuid),
          ARRAY['employee.read_sensitive']::text[]
        ) AS scoped(branch_id)
      '''),
      parameters: {'company': company, 'employee': employee},
    );
    if (access.isEmpty || access.single[1] != true) {
      throw const OperationDenied();
    }
    final rows = await tx.execute(
      Sql.named('''
            SELECT id,employee_id::text,action,version,changed_fields,occurred_at::text
            FROM hr.employee_history WHERE company_id=CAST(@company AS uuid)
              AND employee_id=CAST(@employee AS uuid)
            ORDER BY occurred_at DESC,id DESC LIMIT 200
          '''),
      parameters: {'company': company, 'employee': employee},
    );
    return rows.map((row) => row.toColumnMap()).toList();
  });

  Future<Map<String, dynamic>?> _currentJobTitleAssignment(
    Session tx,
    String company,
    String employee,
  ) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT id::text,job_title_id::text,title_code AS code,name_ar,name_en,name_fr,
          effective_from::text,employee_version
        FROM hr.employee_job_title_assignment
        WHERE company_id=CAST(@company AS uuid)
          AND employee_id=CAST(@employee AS uuid)
          AND effective_from<=CURRENT_DATE
        ORDER BY effective_from DESC,created_at DESC LIMIT 1
      '''),
      parameters: {'company': company, 'employee': employee},
    );
    return rows.isEmpty ? null : rows.single.toColumnMap();
  }

  Future<void> _insertJobTitleAssignment(
    Session tx, {
    required String actor,
    required String company,
    required String employee,
    required String title,
    required String effectiveFrom,
    required int employeeVersion,
  }) async {
    final titleRows = await tx.execute(
      Sql.named('''
        SELECT id::text,code,name_ar,name_en,name_fr FROM hr.job_title
        WHERE company_id=CAST(@company AS uuid) AND id=CAST(@title AS uuid)
          AND archived_at IS NULL
        FOR SHARE
      '''),
      parameters: {'company': company, 'title': title},
    );
    if (titleRows.isEmpty) throw const OperationConflict();
    final titleRecord = titleRows.single.toColumnMap();
    await tx.execute(
      Sql.named('''
        INSERT INTO hr.employee_job_title_assignment(
          company_id,employee_id,job_title_id,title_code,name_ar,name_en,name_fr,
          effective_from,employee_version,created_by)
        VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),CAST(@title AS uuid),
          @code,@name_ar,@name_en,@name_fr,CAST(@effective AS date),@version,
          CAST(@actor AS uuid))
      '''),
      parameters: {
        'company': company,
        'employee': employee,
        'title': title,
        'code': titleRecord['code'],
        'name_ar': titleRecord['name_ar'],
        'name_en': titleRecord['name_en'],
        'name_fr': titleRecord['name_fr'],
        'effective': effectiveFrom,
        'version': employeeVersion,
        'actor': actor,
      },
    );
  }

  Future<Map<String, dynamic>?> _currentGradeAssignment(
    Session tx,
    String company,
    String employee,
  ) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT id::text,grade_id::text,grade_code AS code,name_ar,name_en,name_fr,
          effective_from::text,employee_version
        FROM hr.employee_grade_assignment
        WHERE company_id=CAST(@company AS uuid)
          AND employee_id=CAST(@employee AS uuid)
          AND effective_from<=CURRENT_DATE
        ORDER BY effective_from DESC,created_at DESC LIMIT 1
      '''),
      parameters: {'company': company, 'employee': employee},
    );
    return rows.isEmpty ? null : rows.single.toColumnMap();
  }

  Future<void> _insertGradeAssignment(
    Session tx, {
    required String actor,
    required String company,
    required String employee,
    required String grade,
    required String effectiveFrom,
    required int employeeVersion,
  }) async {
    final gradeRows = await tx.execute(
      Sql.named('''
        SELECT id::text,code,name_ar,name_en,name_fr FROM hr.employee_grade
        WHERE company_id=CAST(@company AS uuid) AND id=CAST(@grade AS uuid)
          AND archived_at IS NULL
        FOR SHARE
      '''),
      parameters: {'company': company, 'grade': grade},
    );
    if (gradeRows.isEmpty) throw const OperationConflict();
    final gradeRecord = gradeRows.single.toColumnMap();
    await tx.execute(
      Sql.named('''
        INSERT INTO hr.employee_grade_assignment(
          company_id,employee_id,grade_id,grade_code,name_ar,name_en,name_fr,
          effective_from,employee_version,created_by)
        VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),CAST(@grade AS uuid),
          @code,@name_ar,@name_en,@name_fr,CAST(@effective AS date),@version,
          CAST(@actor AS uuid))
      '''),
      parameters: {
        'company': company,
        'employee': employee,
        'grade': grade,
        'code': gradeRecord['code'],
        'name_ar': gradeRecord['name_ar'],
        'name_en': gradeRecord['name_en'],
        'name_fr': gradeRecord['name_fr'],
        'effective': effectiveFrom,
        'version': employeeVersion,
        'actor': actor,
      },
    );
  }

  Future<Map<String, dynamic>?> _currentEmploymentTypeAssignment(
    Session tx,
    String company,
    String employee,
  ) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT id::text,employment_type_id::text,type_code AS code,
          classification,name_ar,name_en,name_fr,effective_from::text,
          employee_version
        FROM hr.employee_employment_type_assignment
        WHERE company_id=CAST(@company AS uuid)
          AND employee_id=CAST(@employee AS uuid)
          AND effective_from<=CURRENT_DATE
        ORDER BY effective_from DESC,created_at DESC LIMIT 1
      '''),
      parameters: {'company': company, 'employee': employee},
    );
    return rows.isEmpty ? null : rows.single.toColumnMap();
  }

  Future<void> _insertEmploymentTypeAssignment(
    Session tx, {
    required String actor,
    required String company,
    required String employee,
    required String employmentType,
    required String effectiveFrom,
    required int employeeVersion,
  }) async {
    final typeRows = await tx.execute(
      Sql.named('''
        SELECT id::text,code,classification,name_ar,name_en,name_fr
        FROM hr.employment_type
        WHERE company_id=CAST(@company AS uuid)
          AND id=CAST(@employment_type AS uuid) AND archived_at IS NULL
        FOR SHARE
      '''),
      parameters: {'company': company, 'employment_type': employmentType},
    );
    if (typeRows.isEmpty) throw const OperationConflict();
    final typeRecord = typeRows.single.toColumnMap();
    await tx.execute(
      Sql.named('''
        INSERT INTO hr.employee_employment_type_assignment(
          company_id,employee_id,employment_type_id,type_code,classification,
          name_ar,name_en,name_fr,effective_from,employee_version,created_by)
        VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),
          CAST(@employment_type AS uuid),@code,@classification,@name_ar,@name_en,
          @name_fr,CAST(@effective AS date),@version,CAST(@actor AS uuid))
      '''),
      parameters: {
        'company': company,
        'employee': employee,
        'employment_type': employmentType,
        'code': typeRecord['code'],
        'classification': typeRecord['classification'],
        'name_ar': typeRecord['name_ar'],
        'name_en': typeRecord['name_en'],
        'name_fr': typeRecord['name_fr'],
        'effective': effectiveFrom,
        'version': employeeVersion,
        'actor': actor,
      },
    );
  }

  Future<void> _actor(Session tx, String actor) async {
    await tx.execute(
      Sql.named("SELECT set_config('hr.actor_id',@actor,true)"),
      parameters: {'actor': actor},
    );
  }

  Future<void> _setEmailFingerprint(
    Session tx,
    String company,
    String employee,
    String email,
  ) async {
    final normalized = email.trim().toLowerCase();
    if (normalized.isEmpty) return;
    await tx.execute(
      Sql.named('''
        INSERT INTO hr.employee_private_index(company_id,employee_id,index_type,fingerprint)
        VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),'email',@fingerprint)
      '''),
      parameters: {
        'company': company,
        'employee': employee,
        'fingerprint': cipher.fingerprint(
          'employee-email:$company:$normalized',
        ),
      },
    );
  }

  Future<void> _history(
    Session tx,
    String actor,
    String company,
    String employee,
    String action,
    int version,
    List<String> fields,
  ) async {
    await tx.execute(
      Sql.named('''
        INSERT INTO hr.employee_history(company_id,employee_id,user_id,action,version,changed_fields)
        VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),CAST(@actor AS uuid),@action,@version,@fields)
      '''),
      parameters: {
        'company': company,
        'employee': employee,
        'actor': actor,
        'action': action,
        'version': version,
        'fields': fields,
      },
    );
  }

  Future<void> _audit(
    Session tx,
    String actor,
    String company,
    String employee,
    String action,
    List<String> fields, {
    Map<String, dynamic>? extraDetails,
  }) async {
    final details = <String, dynamic>{
      'changed_fields': fields,
      if (extraDetails != null) ...extraDetails,
    };
    await tx.execute(
      Sql.named('''
        INSERT INTO hr.audit_event(company_id,user_id,action,resource_id,details)
        VALUES(CAST(@company AS uuid),CAST(@actor AS uuid),@action,CAST(@employee AS uuid),
          CAST(@details AS jsonb))
      '''),
      parameters: {
        'company': company,
        'actor': actor,
        'action': action,
        'employee': employee,
        'details': jsonEncode(details),
      },
    );
  }

  String _uuidV4() {
    final bytes = randomBytes(16);
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes
        .map((value) => value.toRadixString(16).padLeft(2, '0'))
        .join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-'
        '${hex.substring(16, 20)}-${hex.substring(20)}';
  }
}



