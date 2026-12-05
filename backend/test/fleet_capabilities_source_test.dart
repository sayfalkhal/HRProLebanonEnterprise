import 'dart:io';

import 'package:test/test.dart';

void main() {
  final request = File('lib/src/infrastructure/fleet_request.dart')
      .readAsStringSync();
  final fleet = File('lib/src/data/fleet.dart').readAsStringSync();
  final migration = File('../db/migrations/116_fleet_foundation.sql')
      .readAsStringSync();
  final capabilityStart = fleet.indexOf(
    'Future<Map<String, dynamic>> capabilities({',
  );
  final capabilityEnd = fleet.indexOf(
    'Future<List<Map<String, dynamic>>> vehicles({',
    capabilityStart,
  );
  final scopeAccessStart = migration.indexOf(
    'CREATE FUNCTION hr.fleet_scope_access(',
  );
  final scopeAccessEnd = migration.indexOf(
    'CREATE FUNCTION hr.fleet_has_read_scope(',
    scopeAccessStart,
  );

  group('F47 exact-scope fleet capability source', () {
    test('GET route allows only an optional branch_id filter', () {
      expect(request, contains('/fleet(?:/capabilities'));
      expect(request, contains("request.uri.path.endsWith('/fleet/capabilities')"));
      expect(request, contains('request.uri.queryParametersAll'));
      expect(request, contains("query.keys.any((key)=>key!='branch_id')"));
      expect(request, contains("(query['branch_id']?.length ?? 0)>1"));
      expect(request, contains("query['branch_id']?.single"));
      expect(request, contains("_uuid(rawBranch,'branch_id')"));
      expect(request, contains('actor:actor,company:company,branch:branch'));
    });

    test('omitted branch means company-only fleet.manage', () {
      final implementation = fleet.substring(capabilityStart, capabilityEnd);
      expect(implementation, contains("'fleet.manage'"));
      expect(implementation, contains("CAST(@branch AS uuid)"));
      expect(implementation, contains("'can_manage': row[0] == true && row[1] == true"));
    });

    test('a foreign branch cannot inherit company or another branch access', () {
      final implementation = fleet.substring(capabilityStart, capabilityEnd);
      final scopeAccess = migration.substring(scopeAccessStart, scopeAccessEnd);
      expect(
        implementation,
        contains('hr.fleet_scope_access(\n            CAST(@company AS uuid),CAST(@branch AS uuid),\'fleet.manage\'\n          )'),
      );
      expect(implementation, isNot(contains('hr.can_access(')));
      expect(implementation, isNot(contains('branch ??')));
      expect(scopeAccess, contains('ELSE hr.can_access_branch(p_company,p_branch,p_permission)'));
      expect(scopeAccess, isNot(contains('hr.can_access(p_company,p_permission) OR')));
    });

    test('capability lookup reads no fleet vehicle or child rows', () {
      final implementation = fleet.substring(capabilityStart, capabilityEnd);
      expect(implementation, isNot(contains('fleet_vehicle')));
      expect(implementation, isNot(contains('fleet_assignment')));
      expect(implementation, isNot(contains('fleet_service_record')));
      expect(implementation, isNot(contains('fleet_expense_record')));
      expect(implementation, contains("'capabilities': {"));
      expect(
        implementation,
        isNot(contains("'vehicles':")),
      );
    });
  });
}
