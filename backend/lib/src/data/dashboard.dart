import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';

final class DashboardData {
  DashboardData(this.pool);

  final Pool<void> pool;

  Future<Map<String, dynamic>> summary({
    required String actor,
    required String company,
  }) => pool.runTx((tx) async {
    await tx.execute(
      Sql.named("SELECT set_config('hr.actor_id',@actor,true)"),
      parameters: {'actor': actor},
    );
    final permissions = await tx.execute(
      Sql.named('''
        SELECT
          hr.can_access(CAST(@company AS uuid),'employee.read')
            OR hr.can_access(CAST(@company AS uuid),'employee.manage'),
          hr.can_access(CAST(@company AS uuid),'branch.read')
            OR hr.can_access(CAST(@company AS uuid),'branch.manage'),
          hr.can_access(CAST(@company AS uuid),'organization.read')
            OR hr.can_access(CAST(@company AS uuid),'organization.manage'),
          hr.can_access(CAST(@company AS uuid),'company.read')
            OR hr.can_access(CAST(@company AS uuid),'company.manage')
      '''),
      parameters: {'company': company},
    );
    final canReadEmployees = permissions.single[0] == true;
    final canReadBranches = permissions.single[1] == true;
    final canReadOrganization = permissions.single[2] == true;
    if (!canReadEmployees &&
        !canReadBranches &&
        !canReadOrganization &&
        permissions.single[3] != true) {
      throw const OperationDenied();
    }

    Map<String, int>? employees;
    if (canReadEmployees) {
      final rows = await tx.execute(
        Sql.named('''
          SELECT
            count(*) FILTER (WHERE status='active')::bigint AS active,
            count(*) FILTER (WHERE status='suspended')::bigint AS suspended,
            count(*) FILTER (WHERE status='terminated')::bigint AS terminated,
            count(*) FILTER (
              WHERE hire_date >= date_trunc('month',timezone('Asia/Beirut',now()))::date
                AND hire_date < (date_trunc('month',timezone('Asia/Beirut',now()))
                  + interval '1 month')::date
            )::bigint AS hired_this_month
          FROM hr.employee
          WHERE company_id=CAST(@company AS uuid) AND archived_at IS NULL
        '''),
        parameters: {'company': company},
      );
      final row = rows.single.toColumnMap();
      employees = {
        'active': row['active'] as int,
        'suspended': row['suspended'] as int,
        'terminated': row['terminated'] as int,
        'hired_this_month': row['hired_this_month'] as int,
      };
    }

    int? branches;
    if (canReadBranches) {
      final rows = await tx.execute(
        Sql.named('''
          SELECT count(*)::bigint FROM hr.branch
          WHERE company_id=CAST(@company AS uuid) AND archived_at IS NULL
        '''),
        parameters: {'company': company},
      );
      branches = rows.single[0] as int;
    }

    Map<String, int>? organizationUnits;
    if (canReadOrganization) {
      final rows = await tx.execute(
        Sql.named('''
          SELECT kind,count(*)::bigint AS total FROM hr.organization_unit
          WHERE company_id=CAST(@company AS uuid) AND archived_at IS NULL
          GROUP BY kind
        '''),
        parameters: {'company': company},
      );
      organizationUnits = {
        'department': 0,
        'section': 0,
        'team': 0,
        'cost_center': 0,
        for (final row in rows) row[0] as String: row[1] as int,
      };
    }

    return {
      'employees': employees,
      'branches': branches,
      'organization_units': organizationUnits,
      'permissions': {
        'employees': canReadEmployees,
        'branches': canReadBranches,
        'organization': canReadOrganization,
      },
    };
  });
}
