import 'dart:io';

import 'package:test/test.dart';

void main() {
  final migration = File('../db/migrations/116_fleet_foundation.sql')
      .readAsStringSync();
  final fleetData = File('lib/src/data/fleet.dart').readAsStringSync();
  final historySqlStart = migration.indexOf(
    'CREATE FUNCTION hr.fleet_vehicle_history(',
  );
  final historySqlEnd = migration.indexOf(
    'CREATE FUNCTION hr.fleet_vehicle_report(',
  );
  final historyDataStart = fleetData.indexOf(
    'Future<List<Map<String,dynamic>>> history(',
  );
  final historyDataEnd = fleetData.indexOf(
    'Future<Map<String,dynamic>> report(',
  );
  final scopeResolverStart = migration.indexOf(
    'CREATE FUNCTION hr.fleet_vehicle_scope(',
  );
  final scopeResolverEnd = migration.indexOf(
    'CREATE FUNCTION hr.fleet_vehicle_history(',
  );

  group('F47 fleet history authorization source', () {
    test('same-branch history requires fleet.read', () {
      final historyData = fleetData.substring(historyDataStart, historyDataEnd);
      expect(
        historyData,
        contains("await _scope(tx,company,branch,'fleet.read');"),
      );
      expect(
        historyData,
        isNot(contains("_scopeAny(tx,company,branch,const ['fleet.read','fleet.review'])")),
      );
    });

    test('same-branch review-only cannot authorize history', () {
      final historyData = fleetData.substring(historyDataStart, historyDataEnd);
      expect(
        historyData,
        contains("on OperationDenied {\n          await _scope(tx,company,null,'fleet.review');"),
      );
      expect(
        historyData,
        isNot(contains("await _scope(tx,company,branch,'fleet.review');")),
      );
    });

    test('company review crosses only into a branch-scoped history query', () {
      final historySql = migration.substring(historySqlStart, historySqlEnd);
      expect(
        historySql,
        contains("hr.can_access(p_company,'fleet.review')"),
      );
      expect(
        historySql,
        isNot(contains("hr.fleet_scope_access(p_company,scoped_branch,'fleet.review')")),
      );
      expect(
        historySql,
        contains("CASE WHEN scoped_branch IS NULL THEN hr.can_access(p_company,'fleet.read')"),
      );
    });

    test('branch mismatch is denied by the target vehicle scope resolver', () {
      final scopeResolver = migration.substring(
        scopeResolverStart,
        scopeResolverEnd,
      );
      expect(scopeResolver, contains('hr.fleet_scope_access(v.company_id,v.branch_id,\'fleet.read\')'));
      expect(scopeResolver, contains('hr.fleet_scope_access(v.company_id,v.branch_id,\'fleet.review\')'));
      expect(fleetData, contains('if(rows.single[1]!=true) throw const OperationDenied();'));
    });
  });
}
