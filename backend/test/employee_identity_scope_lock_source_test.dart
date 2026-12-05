import 'dart:io';

import 'package:test/test.dart';

void main() {
  final migration = File('../db/migrations/134_employee_identity_scope_lock.sql')
      .readAsStringSync();
  final bindingMigration = File('../db/migrations/126_employee_identity_bindings.sql')
      .readAsStringSync();
  final start = migration.indexOf('CREATE FUNCTION hr.lock_employee_identity_scope');
  final end = migration.indexOf('\n$$;', start);
  final helper = migration.substring(start, end);

  group('F49 identity scope lock source invariants (NOT RUN)', () {
    test('derives only the authenticated employee subject', () {
      expect(helper, contains('v_actor:=hr.actor_id()'));
      expect(helper, contains('b.user_id=v_actor'));
      expect(helper, contains('b.company_id=p_company'));
      expect(helper, isNot(contains('p_employee')));
      expect(helper, contains('RETURNS TABLE(employee_id uuid,branch_id uuid,employee_version integer)'));
    });

    test('locks employee, account, then active binding and revalidates state', () {
      final employeeLock = helper.indexOf('FOR UPDATE;');
      final accountLock = helper.indexOf('FOR SHARE;', employeeLock + 1);
      final bindingLock = helper.indexOf('FOR SHARE;', accountLock + 1);
      expect(employeeLock, isNonNegative);
      expect(accountLock, greaterThan(employeeLock));
      expect(bindingLock, greaterThan(accountLock));
      expect(helper, contains("e.status='active' AND e.archived_at IS NULL"));
      expect(helper, contains("b.status='active'"));
      expect(helper, contains('v_disabled_at IS NOT NULL'));
      expect(helper, contains('b.employee_id=v_employee'));
    });

    test('uses a safe definer boundary and grants only API roles', () {
      expect(helper, contains('VOLATILE SECURITY DEFINER'));
      expect(helper, contains('SET search_path=pg_catalog,hr'));
      expect(migration, contains('REVOKE ALL ON FUNCTION hr.lock_employee_identity_scope(uuid) FROM PUBLIC'));
      expect(migration, contains('TO hrpro_api'));
      expect(migration, contains('TO hr_dev_api'));
      expect(migration, isNot(contains('TO PUBLIC')));
    });

    test('API roles cannot take direct binding mutation locks', () {
      for (final role in ['hrpro_api', 'hr_dev_api']) {
        expect(bindingMigration, contains('GRANT SELECT,INSERT ON hr.employee_identity_binding TO $role'));
        expect(bindingMigration, contains('REVOKE UPDATE,DELETE ON hr.employee_identity_binding FROM $role'));
        expect(bindingMigration, contains('REVOKE INSERT,UPDATE,DELETE ON hr.employee_identity_binding_event FROM $role'));
      }
    });
  });
}
