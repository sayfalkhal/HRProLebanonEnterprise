import 'package:postgres/postgres.dart';

final class ReportsCatalog {
  ReportsCatalog(this.pool);

  final Pool<void> pool;

  Future<Map<String, dynamic>> list({
    required String actor,
    required String company,
  }) => pool.runTx((tx) async {
    await tx.execute(
      Sql.named("SELECT set_config('hr.actor_id',@actor,true)"),
      parameters: {'actor': actor},
    );
    final rows = await tx.execute(
      Sql.named('''
        SELECT EXISTS(SELECT 1 FROM hr.app_user u
            WHERE u.id=CAST(@actor AS uuid) AND u.disabled_at IS NULL),
          hr.can_access(CAST(@company AS uuid),'employee.read_sensitive'),
          (hr.can_access(CAST(@company AS uuid),'employee.read')
            OR hr.can_access(CAST(@company AS uuid),'employee.manage'))
      '''),
      parameters: {'actor': actor, 'company': company},
    );
    final row = rows.single;
    final active = row[0] == true;
    final sensitive = active && row[1] == true;
    final employeeRows = row[2] == true;
    return {
      'reports': [
        {
          'id': 'attendance',
          'capabilities': {'can_read': sensitive && employeeRows},
        },
        {
          'id': 'payroll',
          'capabilities': {'can_read': sensitive},
        },
      ],
    };
  });
}
