import 'dart:io';

import 'package:test/test.dart';

String _section(String source, String start, String end) {
  final startAt = source.indexOf(start);
  expect(startAt, isNonNegative, reason: 'missing source start: $start');
  final endAt = source.indexOf(end, startAt + start.length);
  expect(endAt, greaterThan(startAt), reason: 'missing source boundary: $end');
  return source.substring(startAt, endAt);
}

void main() {
  final goals = File('lib/src/data/employee_goals.dart').readAsStringSync();
  final request = File('lib/src/infrastructure/employee_goals_request.dart')
      .readAsStringSync();
  final migration = File('../db/migrations/119_employee_goals.sql')
      .readAsStringSync();

  final list = _section(
    goals,
    'Future<Map<String, dynamic>> list({',
    'Future<Map<String, dynamic>> detail({',
  );
  final listQuery = _section(
    request,
    'Map<String, dynamic> _listQuery(',
    'Map<String, dynamic> _createFields(',
  );
  final targetAccess = _section(
    goals,
    'Future<bool> _targetAccess(',
    'Future<bool> _companyAccess(',
  );
  final accessHelper = _section(
    migration,
    'CREATE FUNCTION hr.employee_goal_has_access(',
    'CREATE FUNCTION hr.employee_goal_team_branch(',
  );

  group('F44 collection capability scope source invariants (NOT RUN)', () {
    test('list query rejects malformed, duplicate, or spanning target selectors', () {
      expect(listQuery, contains("'scope_kind','employee_id','team_id','branch_id'"));
      expect(listQuery, contains('request.uri.queryParameters.keys.any((key) => !allowed.contains(key))'));
      expect(listQuery, contains('request.uri.queryParametersAll.values.any((values) => values.length != 1)'));
      expect(listQuery, contains("if (scope != null && !_scopes.contains(scope))"));
      expect(listQuery, contains('if ([employee,team,branch].whereType<String>().length > 1)'));
      expect(listQuery, contains("throw const FormatException('Only one goal target can be selected.')"));
    });

    test('read and manage flags require an exact target selector or company selector', () {
      expect(list, contains('final targetCount = [employee, team, branch].whereType<String>().length'));
      expect(list, contains("final companyScope = scopeKind == 'company' && targetCount == 0"));
      expect(list, contains('final exactTargetScope = targetCount == 1 && scopeKind == targetKind'));
      expect(list, contains('final exactScope = companyScope || exactTargetScope'));
      expect(list, contains('final hasScopeSelector = scopeKind != null ||'));
      expect(
        list,
        contains("!hasScopeSelector &&\n            await _companyAccess(tx, company, 'employee.read_sensitive')"),
      );
      final manage = _section(list, 'final canManage =', "return {\n      'goals': [");
      expect(manage, contains('exactScope &&'));
      expect(manage, contains("permission: 'employee.manage'"));
      expect(manage, contains("permission: 'employee.read_sensitive'"));
      expect(manage, contains("'capabilities': {'can_read': canRead, 'can_manage': canManage}"));
    });

    test('each exact target permission is resolved by its corresponding server scope helper', () {
      expect(targetAccess, contains("kind == 'employee' && employee != null"));
      expect(targetAccess, contains('hr.employee_has_access('));
      expect(targetAccess, contains("kind == 'team' && team != null"));
      expect(targetAccess, contains('hr.employee_goal_team_branch('));
      expect(targetAccess, contains("kind == 'branch' && branch != null"));
      expect(targetAccess, contains('hr.employee_goal_branch_scope('));
      expect(targetAccess, contains("if (kind == 'company') return _companyAccess(tx, company, permission)"));
      expect(targetAccess, contains('return false;'));
    });

    test('participant membership is not an alternate goal access grant', () {
      expect(accessHelper, contains("p_permission NOT IN ('employee.manage','employee.read_sensitive')"));
      expect(accessHelper, contains("WHEN g.scope_kind='employee'"));
      expect(accessHelper, contains("WHEN g.scope_kind='team'"));
      expect(accessHelper, contains("WHEN g.scope_kind='branch'"));
      expect(accessHelper, contains("WHEN g.scope_kind='company' THEN hr.can_access(g.company_id,p_permission)"));
      expect(accessHelper, isNot(contains('employee_goal_revision_participant')));
      expect(accessHelper, isNot(contains('participant_employee_id')));
      expect(migration, contains("CREATE POLICY employee_goal_read ON hr.employee_goal FOR SELECT USING (\n  hr.employee_goal_has_access(company_id,id,'employee.read_sensitive'))"));
      expect(migration, contains("ON hr.employee_goal_revision_participant FOR SELECT\n  USING (hr.employee_goal_has_access(company_id,goal_id,'employee.read_sensitive'))"));
    });
  });
}
