import 'dart:convert';
import 'dart:math';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import '../security/field_cipher.dart';

final class EmployeeBenefits {
  EmployeeBenefits(this.pool, this.cipher)
    : operations = IdempotentOperations(pool);

  final Pool<void> pool;
  final FieldCipher cipher;
  final IdempotentOperations operations;

  Future<({
    List<Map<String, dynamic>> providers,
    List<Map<String, dynamic>> categories,
    List<Map<String, dynamic>> plans,
    bool canManageCatalog,
    bool canEnroll,
    bool canReview,
    bool canExport,
    bool canExportCompany,
    bool canExportBranch,
  })> listCatalog({
    required String actor,
    required String company,
    String? branch,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    if (branch != null) {
      final active = await tx.execute(
        Sql.named('''
          SELECT hr.attendance_branch_is_active(
            CAST(@company AS uuid),CAST(@branch AS uuid))
        '''),
        parameters: {'company': company, 'branch': branch},
      );
      if (active.single.first != true) throw const OperationDenied();
    }
    await tx.execute(
      Sql.named("SELECT set_config('hr.benefit_branch_id',@branch,true)"),
      parameters: {'branch': branch ?? ''},
    );
    final allowed = await tx.execute(
      Sql.named('SELECT hr.benefit_catalog_access(CAST(@company AS uuid))'),
      parameters: {'company': company},
    );
    if (allowed.single[0] != true) throw const OperationDenied();
    final capabilityValues = await _catalogCapabilities(tx, company, branch);
    final providers = await tx.execute(
      Sql.named('''
        SELECT id::text,code,name_ar,name_en,name_fr,status,version
        FROM hr.benefit_provider
        WHERE company_id=CAST(@company AS uuid)
        ORDER BY status,code
      '''),
      parameters: {'company': company},
    );
    final categories = await tx.execute(
      Sql.named('''
        SELECT id::text,code,name_ar,name_en,name_fr,status,version
        FROM hr.benefit_coverage_category
        WHERE company_id=CAST(@company AS uuid)
        ORDER BY status,code
      '''),
      parameters: {'company': company},
    );
    final plans = await tx.execute(
      Sql.named('''
        SELECT p.id::text,p.code,p.status,p.version,pv.version AS plan_version,
          pv.provider_id::text,pv.provider_name_ar,pv.provider_name_en,
          pv.provider_name_fr,pv.coverage_category_id::text,
          pv.coverage_category_name_ar,pv.coverage_category_name_en,
          pv.coverage_category_name_fr,pv.name_ar,pv.name_en,pv.name_fr,
          pv.effective_from::text,pv.effective_to::text,
          pv.dependents_required,pv.employee_contribution_minor::text,
          pv.employer_contribution_minor::text,pv.currency
        FROM hr.benefit_plan p
        JOIN LATERAL (
          SELECT candidate.* FROM hr.benefit_plan_version candidate
          WHERE candidate.company_id=p.company_id AND candidate.plan_id=p.id
          ORDER BY candidate.version DESC LIMIT 1
        ) pv ON true
        WHERE p.company_id=CAST(@company AS uuid)
        ORDER BY p.status,p.code
      '''),
      parameters: {'company': company},
    );
    return (
      providers: providers.map((row) => row.toColumnMap()).toList(),
      categories: categories.map((row) => row.toColumnMap()).toList(),
      plans: plans.map((row) => row.toColumnMap()).toList(),
      canManageCatalog: capabilityValues[0],
      canEnroll: capabilityValues[1],
      canReview: capabilityValues[2],
      canExport: capabilityValues[3],
      canExportCompany: capabilityValues[4],
      canExportBranch: capabilityValues[5],
    );
  });

  Future<List<bool>> _catalogCapabilities(
    Session tx,
    String company,
    String? branch,
  ) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT
          hr.can_access(CAST(@company AS uuid),'benefit.catalog.manage'),
          hr.can_access(CAST(@company AS uuid),'benefit.enroll')
            OR (@branch::uuid IS NOT NULL AND hr.can_access_branch(
              CAST(@company AS uuid),@branch::uuid,'benefit.enroll')),
          hr.can_access(CAST(@company AS uuid),'benefit.review')
            OR (@branch::uuid IS NOT NULL AND hr.can_access_branch(
              CAST(@company AS uuid),@branch::uuid,'benefit.review')),
          (hr.can_access(CAST(@company AS uuid),'benefit.export')
            AND hr.can_access(CAST(@company AS uuid),'employee.read_sensitive')
            AND (hr.can_access(CAST(@company AS uuid),'employee.read')
              OR hr.can_access(CAST(@company AS uuid),'employee.manage')))
          OR (@branch::uuid IS NOT NULL
            AND hr.can_access_branch(CAST(@company AS uuid),@branch::uuid,'benefit.export')
            AND hr.can_access_branch(CAST(@company AS uuid),@branch::uuid,'employee.read_sensitive')
            AND (hr.can_access_branch(CAST(@company AS uuid),@branch::uuid,'employee.read')
              OR hr.can_access_branch(CAST(@company AS uuid),@branch::uuid,'employee.manage'))),
          hr.can_access(CAST(@company AS uuid),'benefit.export')
            AND hr.can_access(CAST(@company AS uuid),'employee.read_sensitive')
            AND (hr.can_access(CAST(@company AS uuid),'employee.read')
              OR hr.can_access(CAST(@company AS uuid),'employee.manage')),
          @branch::uuid IS NOT NULL
            AND hr.can_access_branch(CAST(@company AS uuid),@branch::uuid,'benefit.export')
            AND hr.can_access_branch(CAST(@company AS uuid),@branch::uuid,'employee.read_sensitive')
            AND (hr.can_access_branch(CAST(@company AS uuid),@branch::uuid,'employee.read')
              OR hr.can_access_branch(CAST(@company AS uuid),@branch::uuid,'employee.manage'))
      '''),
      parameters: {'company': company, 'branch': branch},
    );
    return [for (final value in rows.single) value == true];
  }

  Future<Map<String, dynamic>> createProvider({
    required String actor,
    required String company,
    required String operation,
    required Map<String, String> fields,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'benefit.catalog.manage',
    canonicalInput: jsonEncode(['benefit.provider.create', fields]),
    mutate: (tx) async {
      final rows = await tx.execute(
        Sql.named('''
          INSERT INTO hr.benefit_provider(company_id,code,name_ar,name_en,name_fr,
            created_by)
          VALUES(CAST(@company AS uuid),@code,@name_ar,@name_en,@name_fr,
            CAST(@actor AS uuid))
          RETURNING id::text,code,name_ar,name_en,name_fr,status,version
        '''),
        parameters: {'company': company, 'actor': actor, ...fields},
      );
      final provider = rows.single.toColumnMap();
      await _audit(
        tx,
        actor: actor,
        company: company,
        resource: provider['id'] as String,
        action: 'benefit.provider_created',
        fields: const ['code', 'name'],
      );
      return {'provider': provider};
    },
  );

  Future<Map<String, dynamic>> changeProvider({
    required String actor,
    required String company,
    required String provider,
    required String operation,
    required int version,
    required Map<String, String> fields,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'benefit.catalog.manage',
    canonicalInput: jsonEncode([
      'benefit.provider.change',
      provider,
      version,
      fields,
    ]),
    mutate: (tx) async {
      final previous = await tx.execute(
        Sql.named('''
          SELECT id::text,code,name_ar,name_en,name_fr,status,version
          FROM hr.benefit_provider
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@id AS uuid)
            AND version=@version
          FOR UPDATE
        '''),
        parameters: {'company': company, 'id': provider, 'version': version},
      );
      if (previous.isEmpty) throw const OperationConflict();
      final rows = await tx.execute(
        Sql.named('''
          UPDATE hr.benefit_provider SET code=@code,name_ar=@name_ar,
            name_en=@name_en,name_fr=@name_fr,status=@status,
            version=version+1,updated_at=now()
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@id AS uuid)
            AND version=@version
          RETURNING id::text,code,name_ar,name_en,name_fr,status,version
        '''),
        parameters: {
          'company': company,
          'id': provider,
          'version': version,
          'status': fields['status'] ?? previous.single[5] as String,
          ...fields,
        },
      );
      if (rows.isEmpty) throw const OperationConflict();
      final current = rows.single.toColumnMap();
      await _audit(
        tx,
        actor: actor,
        company: company,
        resource: provider,
        action: 'benefit.provider_updated',
        fields: const ['code', 'name', 'status'],
      );
      return {'provider': current};
    },
  );

  Future<Map<String, dynamic>> changeProviderStatus({
    required String actor,
    required String company,
    required String provider,
    required String operation,
    required int version,
    required String status,
  }) => _changeCatalogStatus(
    actor: actor,
    company: company,
    id: provider,
    operation: operation,
    version: version,
    status: status,
    table: 'benefit_provider',
    key: 'provider',
    auditAction: 'benefit.provider_status_changed',
  );

  Future<Map<String, dynamic>> createCategory({
    required String actor,
    required String company,
    required String operation,
    required Map<String, String> fields,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'benefit.catalog.manage',
    canonicalInput: jsonEncode(['benefit.coverage_category.create', fields]),
    mutate: (tx) async {
      final rows = await tx.execute(
        Sql.named('''
          INSERT INTO hr.benefit_coverage_category(
            company_id,code,name_ar,name_en,name_fr,created_by)
          VALUES(CAST(@company AS uuid),@code,@name_ar,@name_en,@name_fr,
            CAST(@actor AS uuid))
          RETURNING id::text,code,name_ar,name_en,name_fr,status,version
        '''),
        parameters: {'company': company, 'actor': actor, ...fields},
      );
      final category = rows.single.toColumnMap();
      await _audit(
        tx,
        actor: actor,
        company: company,
        resource: category['id'] as String,
        action: 'benefit.coverage_category_created',
        fields: const ['code', 'name'],
      );
      return {'coverage_category': category};
    },
  );

  Future<Map<String, dynamic>> changeCategory({
    required String actor,
    required String company,
    required String category,
    required String operation,
    required int version,
    required Map<String, String> fields,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'benefit.catalog.manage',
    canonicalInput: jsonEncode([
      'benefit.coverage_category.change',
      category,
      version,
      fields,
    ]),
    mutate: (tx) async {
      final previous = await tx.execute(
        Sql.named('''
          SELECT id,status FROM hr.benefit_coverage_category
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@id AS uuid)
            AND version=@version
          FOR UPDATE
        '''),
        parameters: {'company': company, 'id': category, 'version': version},
      );
      if (previous.isEmpty) throw const OperationConflict();
      final rows = await tx.execute(
        Sql.named('''
          UPDATE hr.benefit_coverage_category SET code=@code,name_ar=@name_ar,
            name_en=@name_en,name_fr=@name_fr,status=@status,
            version=version+1,updated_at=now()
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@id AS uuid)
            AND version=@version
          RETURNING id::text,code,name_ar,name_en,name_fr,status,version
        '''),
        parameters: {
          'company': company,
          'id': category,
          'version': version,
          'status': fields['status'] ?? previous.single[1] as String,
          ...fields,
        },
      );
      if (rows.isEmpty) throw const OperationConflict();
      final current = rows.single.toColumnMap();
      await _audit(
        tx,
        actor: actor,
        company: company,
        resource: category,
        action: 'benefit.coverage_category_updated',
        fields: const ['code', 'name', 'status'],
      );
      return {'coverage_category': current};
    },
  );

  Future<Map<String, dynamic>> changeCategoryStatus({
    required String actor,
    required String company,
    required String category,
    required String operation,
    required int version,
    required String status,
  }) => _changeCatalogStatus(
    actor: actor,
    company: company,
    id: category,
    operation: operation,
    version: version,
    status: status,
    table: 'benefit_coverage_category',
    key: 'coverage_category',
    auditAction: 'benefit.coverage_category_status_changed',
  );

  Future<Map<String, dynamic>> _changeCatalogStatus({
    required String actor,
    required String company,
    required String id,
    required String operation,
    required int version,
    required String status,
    required String table,
    required String key,
    required String auditAction,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'benefit.catalog.manage',
    canonicalInput: jsonEncode(['$table.status', id, version, status]),
    mutate: (tx) async {
      final rows = await tx.execute(
        Sql.named('''
          UPDATE hr.$table SET status=@status,version=version+1,updated_at=now()
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@id AS uuid)
            AND version=@version
          RETURNING id::text,code,name_ar,name_en,name_fr,status,version
        '''),
        parameters: {
          'company': company,
          'id': id,
          'version': version,
          'status': status,
        },
      );
      if (rows.isEmpty) throw const OperationConflict();
      final current = rows.single.toColumnMap();
      await _audit(
        tx,
        actor: actor,
        company: company,
        resource: id,
        action: auditAction,
        fields: const ['status'],
      );
      return {key: current};
    },
  );

  Future<Map<String, dynamic>> createPlan({
    required String actor,
    required String company,
    required String operation,
    required Map<String, Object?> fields,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'benefit.catalog.manage',
    canonicalInput: jsonEncode(['benefit.plan.create', fields]),
    mutate: (tx) async {
      final provider = await _activeProvider(
        tx,
        company,
        fields['provider_id'] as String,
      );
      final category = await _activeCategory(
        tx,
        company,
        fields['coverage_category_id'] as String,
      );
      final planRows = await tx.execute(
        Sql.named('''
          INSERT INTO hr.benefit_plan(company_id,code,created_by)
          VALUES(CAST(@company AS uuid),@code,CAST(@actor AS uuid))
          RETURNING id::text,code,status,version
        '''),
        parameters: {
          'company': company,
          'actor': actor,
          'code': fields['code'],
        },
      );
      final plan = planRows.single.toColumnMap();
      final planId = plan['id'] as String;
      await _insertPlanVersion(
        tx,
        actor: actor,
        company: company,
        plan: planId,
        version: 1,
        provider: provider,
        category: category,
        fields: fields,
      );
      await _audit(
        tx,
        actor: actor,
        company: company,
        resource: planId,
        action: 'benefit.plan_created',
        fields: const ['code', 'plan_version'],
      );
      return {'plan': await _plan(tx, company, planId)};
    },
  );

  Future<Map<String, dynamic>> createPlanVersion({
    required String actor,
    required String company,
    required String plan,
    required String operation,
    required int version,
    required Map<String, Object?> fields,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'benefit.catalog.manage',
    canonicalInput: jsonEncode([
      'benefit.plan.version.create',
      plan,
      version,
      fields,
    ]),
    mutate: (tx) async {
      final previous = await tx.execute(
        Sql.named('''
          SELECT p.version,p.status,COALESCE((
            SELECT max(pv.version) FROM hr.benefit_plan_version pv
            WHERE pv.company_id=p.company_id AND pv.plan_id=p.id
          ),0) AS plan_version
          FROM hr.benefit_plan p
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@id AS uuid)
            AND version=@version
          FOR UPDATE
        '''),
        parameters: {'company': company, 'id': plan, 'version': version},
      );
      if (previous.isEmpty || previous.single[1] != 'active') {
        throw const OperationConflict();
      }
      final provider = await _activeProvider(
        tx,
        company,
        fields['provider_id'] as String,
      );
      final category = await _activeCategory(
        tx,
        company,
        fields['coverage_category_id'] as String,
      );
      await _insertPlanVersion(
        tx,
        actor: actor,
        company: company,
        plan: plan,
        version: (previous.single[2] as int) + 1,
        provider: provider,
        category: category,
        fields: fields,
      );
      final updated = await tx.execute(
        Sql.named('''
          UPDATE hr.benefit_plan SET version=version+1,updated_at=now()
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@id AS uuid)
            AND version=@version
          RETURNING version
        '''),
        parameters: {'company': company, 'id': plan, 'version': version},
      );
      if (updated.isEmpty) throw const OperationConflict();
      await _audit(
        tx,
        actor: actor,
        company: company,
        resource: plan,
        action: 'benefit.plan_version_created',
        fields: const ['plan_version'],
      );
      return {'plan': await _plan(tx, company, plan)};
    },
  );

  Future<Map<String, dynamic>> changePlanStatus({
    required String actor,
    required String company,
    required String plan,
    required String operation,
    required int version,
    required String status,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'benefit.catalog.manage',
    canonicalInput: jsonEncode([
      'benefit.plan.status',
      plan,
      version,
      status,
    ]),
    mutate: (tx) async {
      final rows = await tx.execute(
        Sql.named('''
          UPDATE hr.benefit_plan SET status=@status,version=version+1,updated_at=now()
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@id AS uuid)
            AND version=@version
          RETURNING id::text
        '''),
        parameters: {
          'company': company,
          'id': plan,
          'version': version,
          'status': status,
        },
      );
      if (rows.isEmpty) throw const OperationConflict();
      await _audit(
        tx,
        actor: actor,
        company: company,
        resource: plan,
        action: 'benefit.plan_status_changed',
        fields: const ['status'],
      );
      return {'plan': await _plan(tx, company, plan)};
    },
  );

  Future<List<dynamic>> _activeProvider(
    Session tx,
    String company,
    String id,
  ) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT id::text,name_ar,name_en,name_fr FROM hr.benefit_provider
        WHERE company_id=CAST(@company AS uuid) AND id=CAST(@id AS uuid)
          AND status='active'
        FOR SHARE
      '''),
      parameters: {'company': company, 'id': id},
    );
    if (rows.isEmpty) throw const OperationConflict();
    return rows.single.toList();
  }

  Future<List<dynamic>> _activeCategory(
    Session tx,
    String company,
    String id,
  ) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT id::text,name_ar,name_en,name_fr
        FROM hr.benefit_coverage_category
        WHERE company_id=CAST(@company AS uuid) AND id=CAST(@id AS uuid)
          AND status='active'
        FOR SHARE
      '''),
      parameters: {'company': company, 'id': id},
    );
    if (rows.isEmpty) throw const OperationConflict();
    return rows.single.toList();
  }

  Future<void> _insertPlanVersion(
    Session tx, {
    required String actor,
    required String company,
    required String plan,
    required int version,
    required List<dynamic> provider,
    required List<dynamic> category,
    required Map<String, Object?> fields,
  }) async {
    await tx.execute(
      Sql.named('''
        INSERT INTO hr.benefit_plan_version(
          company_id,plan_id,version,provider_id,coverage_category_id,
          provider_name_ar,provider_name_en,provider_name_fr,
          coverage_category_name_ar,coverage_category_name_en,
          coverage_category_name_fr,name_ar,name_en,name_fr,
          effective_from,effective_to,dependents_required,
          employee_contribution_minor,employer_contribution_minor,currency,created_by)
        VALUES(CAST(@company AS uuid),CAST(@plan AS uuid),@version,
          CAST(@provider AS uuid),CAST(@category AS uuid),
          @provider_ar,@provider_en,@provider_fr,@category_ar,@category_en,
          @category_fr,@name_ar,@name_en,@name_fr,CAST(@effective_from AS date),
          CAST(@effective_to AS date),@dependents_required,
          @employee_contribution,@employer_contribution,@currency,CAST(@actor AS uuid))
      '''),
      parameters: {
        'company': company,
        'plan': plan,
        'version': version,
        'provider': provider[0],
        'category': category[0],
        'provider_ar': provider[1],
        'provider_en': provider[2],
        'provider_fr': provider[3],
        'category_ar': category[1],
        'category_en': category[2],
        'category_fr': category[3],
        'effective_from': fields['effective_from'],
        'effective_to': fields['effective_to'],
        'dependents_required': fields['dependents_required'],
        'employee_contribution': fields['employee_contribution_minor'],
        'employer_contribution': fields['employer_contribution_minor'],
        'currency': fields['currency'],
        'actor': actor,
        'name_ar': fields['name_ar'],
        'name_en': fields['name_en'],
        'name_fr': fields['name_fr'],
      },
    );
  }

  Future<Map<String, dynamic>> _plan(
    Session tx,
    String company,
    String plan,
  ) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT p.id::text,p.code,p.status,p.version,pv.version AS plan_version,
          pv.provider_id::text,pv.provider_name_ar,pv.provider_name_en,
          pv.provider_name_fr,pv.coverage_category_id::text,
          pv.coverage_category_name_ar,pv.coverage_category_name_en,
          pv.coverage_category_name_fr,pv.name_ar,pv.name_en,pv.name_fr,
          pv.effective_from::text,pv.effective_to::text,
          pv.dependents_required,pv.employee_contribution_minor::text,
          pv.employer_contribution_minor::text,pv.currency
        FROM hr.benefit_plan p
        JOIN LATERAL (
          SELECT candidate.* FROM hr.benefit_plan_version candidate
          WHERE candidate.company_id=p.company_id AND candidate.plan_id=p.id
          ORDER BY candidate.version DESC LIMIT 1
        ) pv ON true
        WHERE p.company_id=CAST(@company AS uuid) AND p.id=CAST(@plan AS uuid)
      '''),
      parameters: {'company': company, 'plan': plan},
    );
    if (rows.isEmpty) throw const OperationConflict();
    return rows.single.toColumnMap();
  }

  Future<({List<Map<String, dynamic>> enrollments, bool canEnroll, bool canReview})>
  listEnrollments({
    required String actor,
    required String company,
    required String employee,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    await _requireEmployee(tx, company, employee, 'employee.read_sensitive');
    final canReview = await _employeeAccess(
      tx,
      company,
      employee,
      'benefit.review',
    );
    final canEnroll = await _employeeAccess(
      tx,
      company,
      employee,
      'benefit.enroll',
    );
    final rows = await tx.execute(
      Sql.named('''
        SELECT e.id::text,e.status,e.version,e.ended_on::text,
          e.created_by::text,e.created_at::text,
          r.revision_no,r.plan_id::text,r.plan_version,r.effective_from::text,
          p.code,pv.name_ar AS plan_name_ar,pv.name_en AS plan_name_en,
          pv.name_fr AS plan_name_fr,pv.provider_id::text,
          pv.provider_name_ar,pv.provider_name_en,pv.provider_name_fr,
          pv.coverage_category_id::text,pv.coverage_category_name_ar,
          pv.coverage_category_name_en,pv.coverage_category_name_fr,
          pv.employee_contribution_minor::text,pv.employer_contribution_minor::text,
          pv.currency,pv.dependents_required
        FROM hr.employee_benefit_enrollment e
        JOIN LATERAL (
          SELECT revision_no,plan_id,plan_version,effective_from
          FROM hr.employee_benefit_enrollment_revision r
          WHERE r.company_id=e.company_id AND r.employee_id=e.employee_id
            AND r.enrollment_id=e.id
          ORDER BY revision_no DESC LIMIT 1
        ) r ON true
        JOIN hr.benefit_plan p ON p.company_id=e.company_id AND p.id=r.plan_id
        JOIN hr.benefit_plan_version pv ON pv.company_id=e.company_id
          AND pv.plan_id=r.plan_id AND pv.version=r.plan_version
        WHERE e.company_id=CAST(@company AS uuid)
          AND e.employee_id=CAST(@employee AS uuid)
        ORDER BY e.created_at DESC,e.id
      '''),
      parameters: {'company': company, 'employee': employee},
    );
    final enrollments = <Map<String, dynamic>>[];
    for (final row in rows) {
      final item = row.toColumnMap();
      final enrollment = item['id'] as String;
      final revision = item['revision_no'] as int;
      item['effective_to'] = item.remove('ended_on');
      if (canReview) {
        final dependents = await tx.execute(
          Sql.named('''
            SELECT payload_ciphertext
            FROM hr.employee_benefit_enrollment_dependents
            WHERE company_id=CAST(@company AS uuid)
              AND employee_id=CAST(@employee AS uuid)
              AND enrollment_id=CAST(@enrollment AS uuid)
              AND revision_no=@revision
          '''),
          parameters: {
            'company': company,
            'employee': employee,
            'enrollment': enrollment,
            'revision': revision,
          },
        );
        if (dependents.isNotEmpty) {
          item['dependents'] = (await cipher.decrypt(
            dependents.single.first as List<int>,
            company: company,
            employee: employee,
          ))['dependents'];
        }
        item['documents'] = await _documentMetadata(
          tx,
          company: company,
          employee: employee,
          enrollment: enrollment,
          revision: revision,
        );
      }
      enrollments.add(item);
    }
    return (
      enrollments: enrollments,
      canEnroll: canEnroll,
      canReview: canReview,
    );
  });

  Future<List<Map<String, dynamic>>> _documentMetadata(
    Session tx, {
    required String company,
    required String employee,
    required String enrollment,
    required int revision,
  }) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT d.document_id::text,doc.expires_on::text,doc.version,
          doc.created_at::text,doc.payload_ciphertext
        FROM hr.employee_benefit_enrollment_document d
        JOIN hr.employee_document doc ON doc.company_id=d.company_id
          AND doc.employee_id=d.employee_id AND doc.id=d.document_id
        WHERE d.company_id=CAST(@company AS uuid)
          AND d.employee_id=CAST(@employee AS uuid)
          AND d.enrollment_id=CAST(@enrollment AS uuid)
          AND d.revision_no=@revision AND doc.archived_at IS NULL
        ORDER BY doc.created_at DESC,d.document_id
      '''),
      parameters: {
        'company': company,
        'employee': employee,
        'enrollment': enrollment,
        'revision': revision,
      },
    );
    final documents = <Map<String, dynamic>>[];
    for (final row in rows) {
      final metadata = await cipher.decrypt(
        row[4] as List<int>,
        company: company,
        employee: employee,
      );
      metadata.remove('content_base64');
      documents.add({
        'id': row[0],
        'expires_on': row[1],
        'version': row[2],
        'created_at': row[3],
        'metadata': metadata,
      });
    }
    return documents;
  }

  Future<Map<String, dynamic>> requestEnrollment({
    required String actor,
    required String company,
    required String employee,
    required String operation,
    required int employeeVersion,
    required String plan,
    required String effectiveFrom,
    required List<Map<String, String>> dependents,
    required List<String> documentIds,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'benefit.enroll',
    scopeEmployee: employee,
    scopePermissions: ['benefit.enroll', 'employee.read_sensitive'],
    scopeAnyPermissions: ['employee.read', 'employee.manage'],
    setBenefitBranchContext: true,
    canonicalInput: jsonEncode([
      'employee.benefit_enrollment.request',
      employee,
      employeeVersion,
      plan,
      effectiveFrom,
      cipher.fingerprint(jsonEncode(dependents)),
      [...documentIds]..sort(),
    ]),
    mutate: (tx) async {
      await _requireEmployee(tx, company, employee, 'benefit.enroll');
      final employeeRows = await tx.execute(
        Sql.named('''
          SELECT version FROM hr.employee
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@employee AS uuid)
            AND version=@version AND archived_at IS NULL
            AND status IN ('active','suspended')
          FOR UPDATE
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'version': employeeVersion,
        },
      );
      if (employeeRows.isEmpty) throw const OperationConflict();
      final planRows = await _planVersionAt(tx, company, plan, effectiveFrom);
      if (planRows.isEmpty) throw const OperationConflict();
      final planVersion = planRows.single;
      if (planVersion[1] != 'active') throw const OperationConflict();
      final dependentsRequired = planVersion[2] == true;
      if (dependentsRequired && dependents.isEmpty) {
        throw const FormatException('Plan requires dependent information');
      }
      await _assertDocuments(tx, company, employee, documentIds);
      final enrollment = _uuidV4();
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.employee_benefit_enrollment(
            company_id,employee_id,id,status,version,created_by)
          VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),
            CAST(@id AS uuid),'pending',1,CAST(@actor AS uuid))
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'id': enrollment,
          'actor': actor,
        },
      );
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.employee_benefit_enrollment_revision(
            company_id,employee_id,enrollment_id,revision_no,plan_id,
            plan_version,effective_from,created_by)
          VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),
            CAST(@enrollment AS uuid),1,CAST(@plan AS uuid),@plan_version,
            CAST(@effective_from AS date),CAST(@actor AS uuid))
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'enrollment': enrollment,
          'plan': plan,
          'plan_version': planVersion[0],
          'effective_from': effectiveFrom,
          'actor': actor,
        },
      );
      if (dependents.isNotEmpty) {
        await _insertDependents(
          tx,
          actor: actor,
          company: company,
          employee: employee,
          enrollment: enrollment,
          revision: 1,
          dependents: dependents,
        );
      }
      await _linkDocuments(
        tx,
        actor: actor,
        company: company,
        employee: employee,
        enrollment: enrollment,
        revision: 1,
        documentIds: documentIds,
      );
      await _history(
        tx,
        actor: actor,
        company: company,
        employee: employee,
        enrollment: enrollment,
        action: 'requested',
        version: 1,
        effectiveOn: effectiveFrom,
        details: {
          'status': 'pending',
          'plan_id': plan,
          'plan_version': planVersion[0],
          'effective_from': effectiveFrom,
          'dependents': dependents.isNotEmpty,
          'documents': documentIds.length,
        },
      );
      await _audit(
        tx,
        actor: actor,
        company: company,
        resource: enrollment,
        action: 'employee.benefit_enrollment_requested',
        fields: const ['plan', 'effective_from', 'dependents', 'documents'],
      );
      return {
        'enrollment': await _enrollment(
          tx,
          company,
          employee,
          enrollment,
          // The idempotent receipt is replayed under the enrollment permission
          // set. Keep private dependent/document fields out of that cached
          // response; reviewers can fetch them through the separately gated GET.
          includeSensitive: false,
        ),
      };
    },
  );

  Future<Result> _planVersionAt(
    Session tx,
    String company,
    String plan,
    String effectiveFrom,
  ) async {
    return tx.execute(
      Sql.named('''
        SELECT pv.version,p.status,pv.dependents_required
        FROM hr.benefit_plan p
        JOIN hr.benefit_plan_version pv ON pv.company_id=p.company_id
          AND pv.plan_id=p.id
        WHERE p.company_id=CAST(@company AS uuid)
          AND p.id=CAST(@plan AS uuid)
          AND pv.effective_from<=CAST(@effective AS date)
          AND (pv.effective_to IS NULL OR pv.effective_to>=CAST(@effective AS date))
        ORDER BY pv.effective_from DESC,pv.version DESC
        LIMIT 1
        FOR SHARE OF p
      '''),
      parameters: {
        'company': company,
        'plan': plan,
        'effective': effectiveFrom,
      },
    );
  }

  Future<void> _assertDocuments(
    Session tx,
    String company,
    String employee,
    List<String> ids,
  ) async {
    if (ids.toSet().length != ids.length) throw const FormatException();
    for (final id in ids) {
      final rows = await tx.execute(
        Sql.named('''
          SELECT id FROM hr.employee_document
          WHERE company_id=CAST(@company AS uuid)
            AND employee_id=CAST(@employee AS uuid)
            AND id=CAST(@id AS uuid) AND archived_at IS NULL
          FOR SHARE
        '''),
        parameters: {'company': company, 'employee': employee, 'id': id},
      );
      if (rows.isEmpty) throw const OperationConflict();
    }
  }

  Future<void> _insertDependents(
    Session tx, {
    required String actor,
    required String company,
    required String employee,
    required String enrollment,
    required int revision,
    required List<Map<String, String>> dependents,
  }) async {
    final encrypted = await cipher.encrypt(
      {'dependents': dependents},
      company: company,
      employee: employee,
    );
    await tx.execute(
      Sql.named('''
        INSERT INTO hr.employee_benefit_enrollment_dependents(
          company_id,employee_id,enrollment_id,revision_no,payload_ciphertext,
          created_by)
        VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),
          CAST(@enrollment AS uuid),@revision,@payload,CAST(@actor AS uuid))
      '''),
      parameters: {
        'company': company,
        'employee': employee,
        'enrollment': enrollment,
        'revision': revision,
        'payload': encrypted,
        'actor': actor,
      },
    );
  }

  Future<void> _linkDocuments(
    Session tx, {
    required String actor,
    required String company,
    required String employee,
    required String enrollment,
    required int revision,
    required List<String> documentIds,
  }) async {
    for (final document in documentIds) {
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.employee_benefit_enrollment_document(
            company_id,employee_id,enrollment_id,revision_no,document_id,linked_by)
          VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),
            CAST(@enrollment AS uuid),@revision,CAST(@document AS uuid),
            CAST(@actor AS uuid))
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'enrollment': enrollment,
          'revision': revision,
          'document': document,
          'actor': actor,
        },
      );
    }
  }

  Future<Map<String, dynamic>> changeEnrollmentStatus({
    required String actor,
    required String company,
    required String employee,
    required String enrollment,
    required String operation,
    required int version,
    required String status,
    required String effectiveOn,
    required String reason,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'benefit.review',
    scopeEmployee: employee,
    scopePermissions: ['benefit.review', 'employee.read_sensitive'],
    scopeAnyPermissions: ['employee.read', 'employee.manage'],
    setBenefitBranchContext: true,
    canonicalInput: jsonEncode([
      'employee.benefit_enrollment.status',
      employee,
      enrollment,
      version,
      status,
      effectiveOn,
      cipher.fingerprint(reason),
    ]),
    mutate: (tx) async {
      await _requireEmployee(tx, company, employee, 'benefit.review');
      final rows = await tx.execute(
        Sql.named('''
          SELECT status,version,created_by::text,ended_on::text
          FROM hr.employee_benefit_enrollment
          WHERE company_id=CAST(@company AS uuid)
            AND employee_id=CAST(@employee AS uuid)
            AND id=CAST(@enrollment AS uuid) AND version=@version
          FOR UPDATE
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'enrollment': enrollment,
          'version': version,
        },
      );
      if (rows.isEmpty) throw const OperationConflict();
      final currentStatus = rows.single[0] as String;
      if (status == 'active') {
        if (currentStatus != 'pending' || rows.single[2] == actor) {
          throw const OperationConflict();
        }
      } else if (status == 'ended' && currentStatus != 'active') {
        throw const OperationConflict();
      }
      if (status == 'active' || status == 'ended') {
        final latest = await tx.execute(
          Sql.named('''
            SELECT effective_from::text
            FROM hr.employee_benefit_enrollment_revision
            WHERE company_id=CAST(@company AS uuid)
              AND employee_id=CAST(@employee AS uuid)
              AND enrollment_id=CAST(@enrollment AS uuid)
            ORDER BY revision_no DESC LIMIT 1
          '''),
          parameters: {
            'company': company,
            'employee': employee,
            'enrollment': enrollment,
          },
        );
        if (latest.isEmpty || effectiveOn.compareTo(latest.single.first as String) < 0) {
          throw const OperationConflict();
        }
      } else if (status != 'active' && status != 'ended') {
        throw const FormatException('Invalid benefit enrollment status');
      }
      final updated = await tx.execute(
        Sql.named('''
          UPDATE hr.employee_benefit_enrollment
          SET status=@status,ended_on=CAST(@ended_on AS date),
            version=version+1,updated_at=now()
          WHERE company_id=CAST(@company AS uuid)
            AND employee_id=CAST(@employee AS uuid)
            AND id=CAST(@enrollment AS uuid) AND version=@version
          RETURNING version
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'enrollment': enrollment,
          'version': version,
          'status': status,
          'ended_on': status == 'ended' ? effectiveOn : null,
        },
      );
      if (updated.isEmpty) throw const OperationConflict();
      final nextVersion = updated.single.first as int;
      await _history(
        tx,
        actor: actor,
        company: company,
        employee: employee,
        enrollment: enrollment,
        action: status == 'active' ? 'activated' : 'ended',
        version: nextVersion,
        effectiveOn: effectiveOn,
        details: {
          'status': status,
          'reason': reason,
          'effective_on': effectiveOn,
        },
      );
      await _audit(
        tx,
        actor: actor,
        company: company,
        resource: enrollment,
        action: status == 'active'
            ? 'employee.benefit_enrollment_activated'
            : 'employee.benefit_enrollment_ended',
        fields: const ['status', 'effective_on'],
      );
      return {
        'enrollment': await _enrollment(
          tx,
          company,
          employee,
          enrollment,
          includeSensitive: true,
        ),
      };
    },
  );

  Future<Map<String, dynamic>> reviseEnrollment({
    required String actor,
    required String company,
    required String employee,
    required String enrollment,
    required String operation,
    required int version,
    required String plan,
    required String effectiveFrom,
    required List<Map<String, String>> dependents,
    required List<String> documentIds,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'benefit.review',
    scopeEmployee: employee,
    scopePermissions: ['benefit.review', 'employee.read_sensitive'],
    scopeAnyPermissions: ['employee.read', 'employee.manage'],
    setBenefitBranchContext: true,
    canonicalInput: jsonEncode([
      'employee.benefit_enrollment.revise',
      employee,
      enrollment,
      version,
      plan,
      effectiveFrom,
      cipher.fingerprint(jsonEncode(dependents)),
      [...documentIds]..sort(),
    ]),
    mutate: (tx) async {
      await _requireEmployee(tx, company, employee, 'benefit.review');
      final current = await tx.execute(
        Sql.named('''
          SELECT status,version FROM hr.employee_benefit_enrollment
          WHERE company_id=CAST(@company AS uuid)
            AND employee_id=CAST(@employee AS uuid)
            AND id=CAST(@enrollment AS uuid) AND version=@version
          FOR UPDATE
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'enrollment': enrollment,
          'version': version,
        },
      );
      if (current.isEmpty || current.single[0] != 'active') {
        throw const OperationConflict();
      }
      final latest = await tx.execute(
        Sql.named('''
          SELECT revision_no,effective_from::text
          FROM hr.employee_benefit_enrollment_revision
          WHERE company_id=CAST(@company AS uuid)
            AND employee_id=CAST(@employee AS uuid)
            AND enrollment_id=CAST(@enrollment AS uuid)
          ORDER BY revision_no DESC LIMIT 1
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'enrollment': enrollment,
        },
      );
      if (latest.isEmpty ||
          effectiveFrom.compareTo(latest.single[1] as String) <= 0) {
        throw const OperationConflict();
      }
      final planVersionRows = await _planVersionAt(
        tx,
        company,
        plan,
        effectiveFrom,
      );
      if (planVersionRows.isEmpty || planVersionRows.single[1] != 'active') {
        throw const OperationConflict();
      }
      if (planVersionRows.single[2] == true && dependents.isEmpty) {
        throw const FormatException('Plan requires dependent information');
      }
      await _assertDocuments(tx, company, employee, documentIds);
      final revision = (latest.single[0] as int) + 1;
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.employee_benefit_enrollment_revision(
            company_id,employee_id,enrollment_id,revision_no,plan_id,
            plan_version,effective_from,created_by)
          VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),
            CAST(@enrollment AS uuid),@revision,CAST(@plan AS uuid),@plan_version,
            CAST(@effective_from AS date),CAST(@actor AS uuid))
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'enrollment': enrollment,
          'revision': revision,
          'plan': plan,
          'plan_version': planVersionRows.single[0],
          'effective_from': effectiveFrom,
          'actor': actor,
        },
      );
      if (dependents.isNotEmpty) {
        await _insertDependents(
          tx,
          actor: actor,
          company: company,
          employee: employee,
          enrollment: enrollment,
          revision: revision,
          dependents: dependents,
        );
      }
      await _linkDocuments(
        tx,
        actor: actor,
        company: company,
        employee: employee,
        enrollment: enrollment,
        revision: revision,
        documentIds: documentIds,
      );
      final updated = await tx.execute(
        Sql.named('''
          UPDATE hr.employee_benefit_enrollment
          SET version=version+1,updated_at=now()
          WHERE company_id=CAST(@company AS uuid)
            AND employee_id=CAST(@employee AS uuid)
            AND id=CAST(@enrollment AS uuid) AND version=@version
          RETURNING version
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'enrollment': enrollment,
          'version': version,
        },
      );
      if (updated.isEmpty) throw const OperationConflict();
      final nextVersion = updated.single.first as int;
      await _history(
        tx,
        actor: actor,
        company: company,
        employee: employee,
        enrollment: enrollment,
        action: 'revised',
        version: nextVersion,
        effectiveOn: effectiveFrom,
        details: {
          'status': 'active',
          'plan_id': plan,
          'plan_version': planVersionRows.single[0],
          'effective_from': effectiveFrom,
          'dependents': dependents.isNotEmpty,
          'documents': documentIds.length,
        },
      );
      await _audit(
        tx,
        actor: actor,
        company: company,
        resource: enrollment,
        action: 'employee.benefit_enrollment_revised',
        fields: const ['plan', 'effective_from', 'dependents', 'documents'],
      );
      return {
        'enrollment': await _enrollment(
          tx,
          company,
          employee,
          enrollment,
          includeSensitive: true,
        ),
      };
    },
  );

  Future<Map<String, dynamic>> _enrollment(
    Session tx,
    String company,
    String employee,
    String enrollment, {
    required bool includeSensitive,
  }) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT e.id::text,r.revision_no,r.plan_id::text,r.plan_version,
          p.code,pv.name_ar AS plan_name_ar,pv.name_en AS plan_name_en,
          pv.name_fr AS plan_name_fr,pv.provider_id::text,
          pv.provider_name_ar,pv.provider_name_en,pv.provider_name_fr,
          pv.coverage_category_id::text,pv.coverage_category_name_ar,
          pv.coverage_category_name_en,pv.coverage_category_name_fr,
          e.status,r.effective_from::text,e.ended_on::text AS effective_to,
          e.version,pv.employee_contribution_minor::text,
          pv.employer_contribution_minor::text,pv.currency,pv.dependents_required
        FROM hr.employee_benefit_enrollment e
        JOIN LATERAL (
          SELECT revision_no,plan_id,plan_version,effective_from
          FROM hr.employee_benefit_enrollment_revision r
          WHERE r.company_id=e.company_id AND r.employee_id=e.employee_id
            AND r.enrollment_id=e.id
          ORDER BY revision_no DESC LIMIT 1
        ) r ON true
        JOIN hr.benefit_plan p ON p.company_id=e.company_id AND p.id=r.plan_id
        JOIN hr.benefit_plan_version pv ON pv.company_id=e.company_id
          AND pv.plan_id=r.plan_id AND pv.version=r.plan_version
        WHERE e.company_id=CAST(@company AS uuid)
          AND e.employee_id=CAST(@employee AS uuid)
          AND e.id=CAST(@enrollment AS uuid)
      '''),
      parameters: {
        'company': company,
        'employee': employee,
        'enrollment': enrollment,
      },
    );
    if (rows.isEmpty) throw const OperationConflict();
    final item = rows.single.toColumnMap();
    if (includeSensitive) {
      final revision = item['revision_no'] as int;
      final dependents = await tx.execute(
        Sql.named('''
          SELECT payload_ciphertext
          FROM hr.employee_benefit_enrollment_dependents
          WHERE company_id=CAST(@company AS uuid)
            AND employee_id=CAST(@employee AS uuid)
            AND enrollment_id=CAST(@enrollment AS uuid)
            AND revision_no=@revision
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'enrollment': enrollment,
          'revision': revision,
        },
      );
      if (dependents.isNotEmpty) {
        item['dependents'] = (await cipher.decrypt(
          dependents.single.first as List<int>,
          company: company,
          employee: employee,
        ))['dependents'];
      }
      item['documents'] = await _documentMetadata(
        tx,
        company: company,
        employee: employee,
        enrollment: enrollment,
        revision: revision,
      );
    }
    return item;
  }

  Future<List<Map<String, dynamic>>> history({
    required String actor,
    required String company,
    required String employee,
    required String enrollment,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    await _requireEmployee(tx, company, employee, 'employee.read_sensitive');
    final canReview = await _employeeAccess(
      tx,
      company,
      employee,
      'benefit.review',
    );
    final rows = await tx.execute(
      Sql.named('''
        SELECT action,version,effective_on::text,user_id::text,occurred_at::text,
          payload_ciphertext
        FROM hr.employee_benefit_enrollment_history
        WHERE company_id=CAST(@company AS uuid)
          AND employee_id=CAST(@employee AS uuid)
          AND enrollment_id=CAST(@enrollment AS uuid)
        ORDER BY id DESC LIMIT 200
      '''),
      parameters: {
        'company': company,
        'employee': employee,
        'enrollment': enrollment,
      },
    );
    final result = <Map<String, dynamic>>[];
    for (final row in rows) {
      final entry = <String, dynamic>{
        'action': row[0],
        'version': row[1],
        'effective_on': row[2],
        'actor_id': row[3],
        'created_at': row[4],
      };
      if (canReview) {
        entry['details'] = await cipher.decrypt(
          row[5] as List<int>,
          company: company,
          employee: employee,
        );
      }
      result.add(entry);
    }
    return result;
  });

  Future<Map<String, dynamic>> downloadDocument({
    required String actor,
    required String company,
    required String employee,
    required String enrollment,
    required String document,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    await _requireEmployee(tx, company, employee, 'benefit.review');
    final rows = await tx.execute(
      Sql.named('''
        SELECT doc.version,doc.payload_ciphertext
        FROM hr.employee_benefit_enrollment_document link
        JOIN hr.employee_benefit_enrollment e ON e.company_id=link.company_id
          AND e.employee_id=link.employee_id AND e.id=link.enrollment_id
        JOIN hr.employee_document doc ON doc.company_id=link.company_id
          AND doc.employee_id=link.employee_id AND doc.id=link.document_id
        WHERE link.company_id=CAST(@company AS uuid)
          AND link.employee_id=CAST(@employee AS uuid)
          AND link.enrollment_id=CAST(@enrollment AS uuid)
          AND link.document_id=CAST(@document AS uuid)
          AND doc.archived_at IS NULL
      '''),
      parameters: {
        'company': company,
        'employee': employee,
        'enrollment': enrollment,
        'document': document,
      },
    );
    if (rows.isEmpty) throw const OperationConflict();
    final payload = await cipher.decrypt(
      rows.single[1] as List<int>,
      company: company,
      employee: employee,
    );
    await tx.execute(
      Sql.named('''
        INSERT INTO hr.employee_document_history(
          company_id,employee_id,document_id,user_id,action,version)
        VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),
          CAST(@document AS uuid),CAST(@actor AS uuid),'downloaded',@version)
      '''),
      parameters: {
        'company': company,
        'employee': employee,
        'document': document,
        'actor': actor,
        'version': rows.single[0],
      },
    );
    await _audit(
      tx,
      actor: actor,
      company: company,
      resource: document,
      action: 'employee.benefit_document_downloaded',
      fields: const ['document.content'],
    );
    return {'document': payload};
  });

  Future<List<Map<String, dynamic>>> exportEnrollments({
    required String actor,
    required String company,
    required String asOf,
    String? branch,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    if (branch != null) {
      final active = await tx.execute(
        Sql.named('''
          SELECT hr.attendance_branch_is_active(
            CAST(@company AS uuid),CAST(@branch AS uuid))
        '''),
        parameters: {'company': company, 'branch': branch},
      );
      if (active.single.first != true) throw const OperationDenied();
    }
    await tx.execute(
      Sql.named("SELECT set_config('hr.benefit_branch_id',@branch,true)"),
      parameters: {'branch': branch ?? ''},
    );
    final capability = await tx.execute(
      Sql.named(branch == null
          ? '''
              SELECT hr.can_access(CAST(@company AS uuid),'benefit.export')
                AND hr.can_access(CAST(@company AS uuid),'employee.read_sensitive')
                AND (hr.can_access(CAST(@company AS uuid),'employee.read')
                  OR hr.can_access(CAST(@company AS uuid),'employee.manage'))
            '''
          : '''
              SELECT hr.can_access_branch(CAST(@company AS uuid),CAST(@branch AS uuid),
                  'benefit.export')
                AND hr.can_access_branch(CAST(@company AS uuid),CAST(@branch AS uuid),
                  'employee.read_sensitive')
                AND (hr.can_access_branch(CAST(@company AS uuid),CAST(@branch AS uuid),
                    'employee.read')
                  OR hr.can_access_branch(CAST(@company AS uuid),CAST(@branch AS uuid),
                    'employee.manage'))
            '''),
      parameters: {'company': company, if (branch != null) 'branch': branch},
    );
    if (capability.single.first != true) throw const OperationDenied();
    final employees = await tx.execute(
      Sql.named('''
        SELECT e.id::text AS employee_id,e.employee_no,
          enrollment.id::text AS id,enrollment.status,enrollment.version,
          revision.plan_id::text,plan.code AS plan_code,revision.plan_version,
          pv.name_ar AS plan_name_ar,pv.name_en AS plan_name_en,
          pv.name_fr AS plan_name_fr,pv.provider_id::text,
          pv.provider_name_ar,pv.provider_name_en,pv.provider_name_fr,
          pv.coverage_category_id::text,pv.coverage_category_name_ar,
          pv.coverage_category_name_en,pv.coverage_category_name_fr,
          revision.effective_from::text,enrollment.ended_on::text AS effective_to,
          pv.employee_contribution_minor::text,pv.employer_contribution_minor::text,
          pv.currency
        FROM hr.employee e
        JOIN hr.employee_benefit_enrollment enrollment
          ON enrollment.company_id=e.company_id AND enrollment.employee_id=e.id
        JOIN LATERAL (
          SELECT revision_no,plan_id,plan_version,effective_from
          FROM hr.employee_benefit_enrollment_revision revision
          WHERE revision.company_id=enrollment.company_id
            AND revision.employee_id=enrollment.employee_id
            AND revision.enrollment_id=enrollment.id
            AND revision.effective_from<=CAST(@as_of AS date)
          ORDER BY revision.effective_from DESC,revision_no DESC LIMIT 1
        ) revision ON true
        JOIN hr.benefit_plan plan ON plan.company_id=e.company_id
          AND plan.id=revision.plan_id
        JOIN hr.benefit_plan_version pv ON pv.company_id=e.company_id
          AND pv.plan_id=revision.plan_id AND pv.version=revision.plan_version
        WHERE e.company_id=CAST(@company AS uuid)
          AND (@branch::uuid IS NULL OR e.branch_id=CAST(@branch AS uuid))
          AND (enrollment.status='active'
            OR (enrollment.status='ended' AND enrollment.ended_on>=CAST(@as_of AS date)))
        ORDER BY e.employee_no,enrollment.id
      '''),
      parameters: {'company': company, 'as_of': asOf, 'branch': branch},
    );
    return employees.map((row) => row.toColumnMap()).toList();
  });

  Future<bool> _employeeAccess(
    Session tx,
    String company,
    String employee,
    String permission,
  ) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT hr.benefit_employee_has_access(
          CAST(@company AS uuid),CAST(@employee AS uuid),@permission)
      '''),
      parameters: {
        'company': company,
        'employee': employee,
        'permission': permission,
      },
    );
    return rows.single.first == true;
  }

  Future<void> _requireEmployee(
    Session tx,
    String company,
    String employee,
    String permission,
  ) async {
    final employeeRows = await tx.execute(
      Sql.named('''
        SELECT branch_id::text FROM hr.employee
        WHERE company_id=CAST(@company AS uuid) AND id=CAST(@employee AS uuid)
        FOR SHARE
      '''),
      parameters: {'company': company, 'employee': employee},
    );
    if (employeeRows.isEmpty) throw const OperationDenied();
    if (!await _employeeAccess(tx, company, employee, permission)) {
      throw const OperationDenied();
    }
    await tx.execute(
      Sql.named("SELECT set_config('hr.benefit_branch_id',@branch,true)"),
      parameters: {'branch': (employeeRows.single.first as String?) ?? ''},
    );
  }

  Future<void> _actor(Session tx, String actor) async {
    await tx.execute(
      Sql.named("SELECT set_config('hr.actor_id',@actor,true)"),
      parameters: {'actor': actor},
    );
  }

  Future<void> _history(
    Session tx, {
    required String actor,
    required String company,
    required String employee,
    required String enrollment,
    required String action,
    required int version,
    required String effectiveOn,
    required Map<String, dynamic> details,
  }) async {
    final payload = await cipher.encrypt(
      details,
      company: company,
      employee: employee,
    );
    await tx.execute(
      Sql.named('''
        INSERT INTO hr.employee_benefit_enrollment_history(
          company_id,employee_id,enrollment_id,user_id,action,version,
          effective_on,payload_ciphertext)
        VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),
          CAST(@enrollment AS uuid),CAST(@actor AS uuid),@action,@version,
          CAST(@effective_on AS date),@payload)
      '''),
      parameters: {
        'company': company,
        'employee': employee,
        'enrollment': enrollment,
        'actor': actor,
        'action': action,
        'version': version,
        'effective_on': effectiveOn,
        'payload': payload,
      },
    );
  }

  Future<void> _audit(
    Session tx, {
    required String actor,
    required String company,
    required String resource,
    required String action,
    required List<String> fields,
  }) async {
    await tx.execute(
      Sql.named('''
        INSERT INTO hr.audit_event(company_id,user_id,action,resource_id,details)
        VALUES(CAST(@company AS uuid),CAST(@actor AS uuid),@action,
          CAST(@resource AS uuid),CAST(@details AS jsonb))
      '''),
      parameters: {
        'company': company,
        'actor': actor,
        'action': action,
        'resource': resource,
        'details': jsonEncode({'changed_fields': fields}),
      },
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
}
