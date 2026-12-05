import 'dart:io';

import 'package:test/test.dart';

void main() {
  final data = File('lib/src/data/employee_leaves.dart').readAsStringSync();
  final request = File('lib/src/infrastructure/employee_leave_request.dart')
      .readAsStringSync();
  final branchRls = File('../db/migrations/093_branch_scope_employee_records.sql')
      .readAsStringSync();

  final listStart = data.indexOf('Future<List<Map<String, dynamic>>> list({');
  final listEnd = data.indexOf('Future<Map<String, dynamic>> companyQueue({', listStart);
  final list = data.substring(listStart, listEnd);
  final createStart = data.indexOf('Future<Map<String, dynamic>> request({');
  final createEnd = data.indexOf('Future<Map<String, dynamic>> decide({', createStart);
  final create = data.substring(createStart, createEnd);
  final decideStart = data.indexOf('Future<Map<String, dynamic>> decide({');
  final decideEnd = data.indexOf('Future<void> _actor(', decideStart);
  final decide = data.substring(decideStart, decideEnd);
  final sensitiveStart = data.indexOf('Future<void> _requireSensitive(');
  final sensitiveEnd = data.indexOf('Future<void> _recordStatus(', sensitiveStart);
  final sensitive = data.substring(sensitiveStart, sensitiveEnd);

  group('F29 employee leave scope source contract', () {
    test('employee list is target-bound and sensitive-read gated', () {
      expect(list, contains("await _actor(tx, actor)"));
      expect(list, contains('await _requireSensitive(tx, company, employee)'));
      expect(list, contains('WHERE company_id=CAST(@company AS uuid) AND employee_id=CAST(@employee AS uuid)'));
      expect(list, contains("'details': await cipher.decrypt("));
      expect(list, contains('company: company,\n          employee: employee'));
      expect(
        request,
        contains("request.method == 'GET' && leave == null"),
      );
      expect(request, contains('leaves.list(\n            actor: actor,\n            company: company,\n            employee: employee'));
    });

    test('request and decision bind permissions to the exact employee', () {
      for (final mutation in [create, decide]) {
        expect(mutation, contains('scopeEmployee: employee'));
        expect(
          mutation,
          contains("scopePermissions: ['employee.manage', 'employee.read_sensitive']"),
        );
        expect(mutation, contains('await _requireSensitive(tx, company, employee)'));
      }
      expect(create, contains('id=CAST(@employee AS uuid)'));
      expect(create, contains("status IN ('active','suspended')"));
      expect(create, contains('version=@version FOR UPDATE'));
      expect(create, contains('starts_on <= CAST(@ends AS date) AND ends_on >= CAST(@starts AS date)'));
      expect(decide, contains('id=CAST(@leave AS uuid) AND version=@version FOR UPDATE'));
      expect(decide, contains("rows.single[3] != 'pending'"));
      expect(decide, contains("'employee.leave.status'"));
    });

    test('sensitive helper and branch RLS preserve tenant and employee scope', () {
      expect(sensitive, contains('employee == null'));
      expect(
        sensitive,
        contains("hr.employee_has_access(CAST(@company AS uuid),CAST(@employee AS uuid),'employee.read_sensitive')"),
      );
      expect(branchRls, contains('ALTER POLICY employee_leave_read ON hr.employee_leave USING ('));
      expect(branchRls, contains("hr.employee_has_access(company_id,employee_id,'employee.read_sensitive')"));
      expect(branchRls, contains('ALTER POLICY employee_leave_create ON hr.employee_leave WITH CHECK ('));
      expect(branchRls, contains("hr.employee_has_access(company_id,employee_id,'employee.manage')"));
      final decisionStart = branchRls.indexOf(
        'ALTER POLICY employee_leave_decide ON hr.employee_leave',
      );
      expect(decisionStart, isNonNegative);
      final decisionEnd = branchRls.indexOf(';', decisionStart);
      final decisionPolicy = branchRls.substring(decisionStart, decisionEnd);
      expect(decisionPolicy, contains('USING ('));
      expect(decisionPolicy, contains('WITH CHECK ('));
      expect(decisionPolicy, contains("hr.employee_has_access(company_id,employee_id,'employee.manage')"));
      expect(decisionPolicy, contains("hr.employee_has_access(company_id,employee_id,'employee.read_sensitive')"));
      expect(branchRls, contains('ALTER POLICY employee_leave_history_read ON hr.employee_leave_history USING ('));
      expect(branchRls, contains('ALTER POLICY employee_leave_history_append ON hr.employee_leave_history WITH CHECK ('));
      expect(branchRls, contains('AND user_id=hr.actor_id()'));
    });
  });
}
