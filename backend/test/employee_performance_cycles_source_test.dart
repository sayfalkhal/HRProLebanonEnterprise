import 'dart:io';

import 'package:test/test.dart';

void main() {
  final data = File('lib/src/data/employee_performance_cycles.dart')
      .readAsStringSync();
  final request = File('lib/src/infrastructure/employee_performance_cycles_request.dart')
      .readAsStringSync();
  final migration = File('../db/migrations/125_employee_performance_cycles.sql')
      .readAsStringSync();
  final cipher = File('lib/src/security/field_cipher.dart').readAsStringSync();
  final api = File('lib/src/infrastructure/api.dart').readAsStringSync();
  final hostGrants = File('../deploy/host/grant-runtime-role.sql')
      .readAsStringSync();
  final devSetup = File('../tools/start-dev-db.ps1').readAsStringSync();

  group('F45 performance cycle source contract', () {
    test('API dispatcher registers the encrypted cycle request and grants match', () {
      expect(api, contains("import '../data/employee_performance_cycles.dart';"));
      expect(api, contains("import 'employee_performance_cycles_request.dart';"));
      expect(api, contains('EmployeePerformanceCycles(store.pool, fieldCipher)'));
      expect(api, contains('_employeePerformanceCyclesRequest.handle(request)'));
      expect(hostGrants, contains('hr.employee_performance_cycle_event_id_seq TO hrpro_api'));
      expect(hostGrants, contains('hr.employee_performance_cycle_scope_access(uuid,uuid,text)'));
      expect(hostGrants, contains('GRANT UPDATE(status,version,updated_at,updated_by)'));
      expect(hostGrants, contains('REVOKE UPDATE,DELETE ON hr.employee_performance_cycle,'));
      expect(devSetup, contains('hr.employee_performance_cycle_event_id_seq TO hr_dev_api'));
      expect(devSetup, contains('hr.employee_performance_cycle_scope_access(uuid,uuid,text) TO hr_dev_api'));
      expect(devSetup, contains('GRANT UPDATE(status,version,updated_at,updated_by) ON hr.employee_performance_cycle TO hr_dev_api'));
      expect(devSetup, contains('REVOKE UPDATE, DELETE ON hr.employee_performance_cycle, hr.employee_performance_cycle_subject'));
    });

    test('request handlers expose only approved cycle setup routes', () {
      expect(request, contains("request.method == 'GET' && cycle == null"));
      expect(request, contains("request.method == 'POST' && cycle == null"));
      expect(request, contains("request.method == 'GET' && cycle != null"));
      expect(request, contains("request.method == 'POST' && cycle != null && action == 'subjects'"));
      expect(request, contains("(action == 'open' || action == 'close')"));
      expect(request, contains("'employee_id','reviewer_user_ids'"));
      expect(request, contains("'branch_id','title','period_start','period_end'"));
      expect(request, contains('expectedVersion: expectedVersion(request)'));
      expect(request, contains('operation: operationId(request)'));
      expect(request, isNot(contains("action == 'review'")));
      expect(request, isNot(contains("action == 'decision'")));
      expect(request, isNot(contains("action == 'self-assessment'")));
    });

    test('cycle list uses company-only or exactly one requested branch', () {
      expect(request, contains("final value = request.uri.queryParameters['branch_id']"));
      expect(request, contains("key != 'branch_id'"));
      expect(data, contains('branch_id IS NOT DISTINCT FROM CAST(@branch AS uuid)'));
      expect(data, contains("'capabilities': {'can_read': access.$1, 'can_manage': access.$2}"));
      expect(data, contains("'employee.read_sensitive'"));
    });

    test('detail IDs require both permissions on the stored exact scope', () {
      expect(data, contains('FOR SHARE'));
      expect(data, contains('final branch = row[1] as String?'));
      expect(data, contains('if (!access.$1 || !access.$2) throw const OperationDenied();'));
      expect(data, contains('branch_id_at_assignment::text'));
      expect(data, contains('reviewer_user_ids'));
      expect(data, contains('assigned_by::text'));
    });

    test('cycle title is encrypted at rest and decrypted only for authorized reads', () {
      expect(migration, contains('title_ciphertext bytea NOT NULL'));
      expect(migration, isNot(contains('title text NOT NULL')));
      expect(data, contains('cipher.encryptContext('));
      expect(data, contains(r"context: 'employee-performance-cycle:$id'"));
      expect(data, contains('cipher.decryptContext('));
      expect(data, contains("'title': await _decryptTitle("));
      expect(cipher, contains('Future<Uint8List> encryptContext('));
      expect(cipher, contains('Future<Map<String, dynamic>> decryptContext('));
      expect(cipher, contains(r"'hrpro:$company:$context:v1'"));
      final detailGuard = data.indexOf(
        'if (!access.$1 || !access.$2) throw const OperationDenied();',
      );
      final titleDecryption = data.indexOf("'title': await _decryptTitle(", detailGuard);
      expect(detailGuard, isNonNegative);
      expect(titleDecryption, greaterThan(detailGuard));
      expect(data, contains('cipher.fingerprint(title)'));
    });

    test('assignment validates active same-company employee and current branch', () {
      expect(data, contains('AND archived_at IS NULL'));
      expect(data, contains('FOR UPDATE'));
      expect(data, contains('if (branch != null && employeeBranch != branch)'));
      expect(migration, contains("AND e.status='active' FOR SHARE"));
      expect(migration, contains('reviewer_user_ids uuid[] NOT NULL'));
      expect(migration, contains('u.disabled_at IS NULL'));
      expect(migration, contains("'employee.manage')"));
      expect(migration, contains("'employee.read_sensitive')"));
      expect(migration, contains('NEW.branch_id_at_assignment IS DISTINCT FROM employee_branch'));
    });

    test('draft, open, closed transitions are versioned and event-backed', () {
      expect(data, contains("currentStatus == 'draft'"));
      expect(data, contains("currentStatus == 'open'"));
      expect(data, contains('version != expectedVersion'));
      expect(data, contains('SET status=@status,version=@next,updated_by=CAST(@actor AS uuid)'));
      expect(migration, contains("OLD.status='draft' AND NEW.status='open'"));
      expect(migration, contains("OLD.status='open' AND NEW.status='closed'"));
      expect(migration, contains('performance cycle has no subjects'));
      expect(migration, contains('employee_performance_cycle_version_event_required'));
      expect(migration, contains('employee_performance_cycle_event_receipt_required'));
    });

    test('history stays immutable and operation/audit records bind to the actor', () {
      expect(migration, contains('employee_performance_cycle_subject_immutable'));
      expect(migration, contains('employee_performance_cycle_event_immutable'));
      expect(migration, contains('NEW.actor_id IS DISTINCT FROM hr.actor_id()'));
      expect(migration, contains('NEW.operation_id IS DISTINCT FROM'));
      expect(migration, contains('INSERT INTO hr.audit_event'));
      expect(data, contains('scopePermissions: const [\'employee.manage\', \'employee.read_sensitive\']'));
    });
  });
}
