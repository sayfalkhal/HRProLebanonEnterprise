import 'dart:io';

import 'package:test/test.dart';

void main() {
  final client = File('../desktop/lib/data/host_client.dart').readAsStringSync();
  final groupPage = File('../desktop/lib/presentation/employee_groups_page.dart')
      .readAsStringSync();
  final attendance = File('../desktop/lib/presentation/attendance_page.dart')
      .readAsStringSync();
  final leavePolicy = File('../desktop/lib/presentation/leave_balance_policy_page.dart')
      .readAsStringSync();

  group('desktop employee group contract source (NOT RUN)', () {
    test('client uses company-scoped catalog and immutable dated assignments', () {
      expect(client, contains(r"'/v1/companies/$company/employee-groups'"));
      expect(client, contains(r"'/v1/companies/$company/employees/${employee.id}/employee-groups'"));
      expect(client, contains("'employee_group_id': employeeGroupId"));
      expect(client, contains("'membership_active': membershipActive"));
      expect(client, contains("'effective_from': effectiveFrom"));
      expect(client, contains("'if-match': '\${employee.version}'"));
      expect(client, contains("'x-operation-id': operation"));
    });

    test('group screen supports dated changes and exposes only employee number', () {
      expect(groupPage, contains('membershipActive: active'));
      expect(groupPage, contains('effectiveFrom: day'));
      expect(groupPage, contains('Membership event history'));
      expect(groupPage, contains('row.employeeNo}'));
      expect(groupPage, isNot(contains('personal[')));
      expect(groupPage, contains('group.name(locale)'));
    });

    test('leave and attendance rule editors send group IDs as selector targets', () {
      expect(leavePolicy, contains("'employee_group'"));
      expect(leavePolicy, contains('rule.selectorIdController.text = value ??'));
      expect(attendance, contains("value: 'employee_group'"));
      expect(attendance, contains('employeeGroupId: employeeGroupId'));
      expect(attendance, contains('employee_group_id'));
      expect(attendance, contains("'employee_group_rule'"));
      expect(attendance, contains("'employee_group_memberships_at_close'"));
      expect(attendance, contains('_employeeGroupCloseMemberships('));
      expect(
        attendance,
        contains('for (final membership in _employeeGroupCloseMemberships('),
      );
      expect(attendance, contains("membership['assignment_id']"));
      expect(attendance, contains("membership['effective_from']"));
    });
  });
}
