import 'dart:io';

import 'package:test/test.dart';

String section(String source, String start, String end) {
  final startAt = source.indexOf(start);
  expect(startAt, isNonNegative, reason: 'missing source start: $start');
  final endAt = source.indexOf(end, startAt + start.length);
  expect(endAt, greaterThan(startAt), reason: 'missing source boundary: $end');
  return source.substring(startAt, endAt);
}

void main() {
  final plans = File('lib/src/data/staffing_plans.dart').readAsStringSync();
  final migration =
      File('../db/migrations/148_staffing_plans.sql').readAsStringSync();
  final idempotency = File('lib/src/application/idempotent_operations.dart')
      .readAsStringSync();
  final receipts = File('../db/migrations/004_operation_receipts.sql')
      .readAsStringSync();
  final request =
      File('lib/src/infrastructure/staffing_plan_request.dart').readAsStringSync();

  final planScope = section(
    migration,
    'CREATE FUNCTION hr.staffing_plan_plan_scope(',
    'REVOKE ALL ON FUNCTION hr.staffing_plan_plan_scope(uuid,uuid,text)',
  );
  final planGuard = section(
    migration,
    'CREATE FUNCTION hr.guard_staffing_plan()',
    'REVOKE ALL ON FUNCTION hr.guard_staffing_plan() FROM PUBLIC;',
  );

  group('F08 staffing-plan branch scope and version source (NOT RUN)', () {
    test('list and detail aggregates filter each line by read scope', () {
      expect(plans, contains('hr.staffing_plan_department_access('));
      expect(plans, contains("'budgets_by_currency': _jsonList(row[10])"));
      expect(plans, contains("'can_create_line':"));
      expect(
        migration,
        contains("hr.staffing_plan_department_access(company_id,department_id,'staffing_plan.read')"),
      );
    });

    test('line writes resolve submitted department scope', () {
      final createLine = section(
        plans,
        'Future<Map<String, dynamic>> createLine({',
        'Future<Map<String, dynamic>> changeLine({',
      );
      final changeLine = section(
        plans,
        'Future<Map<String, dynamic>> changeLine({',
        'Future<Map<String, dynamic>> archive({',
      );
      expect(createLine, contains('scopePermissions: const'));
      expect(createLine, contains('_departmentScope('));
      expect(createLine, contains("fields['department_id']"));
      expect(changeLine, contains('_departmentScope('));
      expect(changeLine, contains('Department cannot be changed.'));
      expect(migration, contains("NEW.department_id,'staffing_plan.manage'"));
    });

    test('period changes and archive require full-plan manage scope', () {
      final changePeriod = section(
        plans,
        'Future<Map<String, dynamic>> changePeriod({',
        'Future<Map<String, dynamic>> createLine({',
      );
      final archive = section(
        plans,
        'Future<Map<String, dynamic>> archive({',
        'Future<Map<String, dynamic>> _detail(',
      );
      expect(changePeriod, contains('_planScope('));
      expect(archive, contains('_planScope('));
      expect(planScope, contains('FOR SHARE'));
      expect(planScope, contains('hr.staffing_plan_department_scope('));
      expect(planScope, contains('IF line_count=0 THEN'));
      expect(planScope, contains('IF NOT FOUND OR scoped_branch IS NULL THEN'));
      expect(planGuard, contains('hr.staffing_plan_plan_access('));
    });

    test('version-only bump is internal, constrained, and audited atomically', () {
      final advancePlan = section(
        plans,
        'Future<int> _advancePlan(',
        'Future<bool> _companyAccess(',
      );
      expect(advancePlan, contains("set_config('hr.staffing_plan_line_write',@plan,true)"));
      expect(planGuard, contains("current_setting('hr.staffing_plan_line_write',true)"));
      expect(planGuard, contains('NEW.period_start IS DISTINCT FROM OLD.period_start'));
      expect(planGuard, contains('NEW.period_end IS DISTINCT FROM OLD.period_end'));
      expect(planGuard, contains('NEW.status IS DISTINCT FROM OLD.status'));
      expect(planGuard, contains('NEW.archived_at IS DISTINCT FROM OLD.archived_at'));
      expect(planGuard, contains("l.department_id,'staffing_plan.manage'"));
      expect(advancePlan, contains('version=version+1'));
      expect(plans, contains('await _audit('));
      expect(plans, contains('INSERT INTO hr.audit_event'));
    });

    test('create uses the compact idempotency receipt', () {
      final create = section(
        plans,
        'Future<Map<String, dynamic>> create({',
        'Future<Map<String, dynamic>> changePeriod({',
      );
      expect(create, contains("return {'staffing_plan_id': plan, 'version': 1};"));
      expect(create, isNot(contains('_detail(')));
      expect(create, contains('operations.apply('));
      expect(create, contains('canonicalInput:'));
      expect(
        idempotency,
        contains('ON CONFLICT (company_id,user_id,operation_id) DO NOTHING'),
      );
      expect(idempotency, contains('request_digest'));
      expect(receipts, contains('PRIMARY KEY (company_id, user_id, operation_id)'));
    });

    test('period, amount, note, and headcount validation match contract', () {
      expect(request, contains('end.compareTo(start) < 0'));
      expect(request, contains(r'{0,15}'));
      expect(request, contains(r'{1,4}'));
      expect(request, contains('trimmedNote.runes.length > 1000'));
      expect(request, contains('headcount > 2147483647'));
      expect(migration, contains('budget_amount numeric NOT NULL CHECK ('));
      expect(migration, contains('scale(budget_amount) <= 4'));
      expect(migration, contains('budget_amount >= 0'));
      expect(migration, contains('budget_amount < 10000000000000000'));
      expect(migration, contains('length(need_note) BETWEEN 1 AND 1000'));
      expect(migration, contains('CHECK (period_end >= period_start)'));
      expect(migration, contains('CREATE TRIGGER staffing_plan_no_delete'));
      expect(migration, contains(r'SET search_path=pg_catalog,hr AS $function$'));
      expect(migration, contains('BEFORE DELETE ON hr.staffing_plan'));
      expect(migration, contains("RAISE EXCEPTION 'staffing plans are archived, not deleted'"));
    });

    test(
      'budget bounds remain currency-specific and are not combined by FX',
      () {
        final budgetTotals = section(
          plans,
          'Future<Map<String, dynamic>> _summary(',
          'Future<({int version, String status})> _lockPlan(',
        );
        final lineInput = section(
          request,
          'Map<String, dynamic> _lineFields(',
          'String _date(',
        );
        expect(lineInput, contains("!{'USD', 'LBP'}.contains(currency)"));
        expect(lineInput, contains(r'{1,4}'));
        expect(budgetTotals, contains('sum(l.budget_amount)::text'));
        expect(budgetTotals, contains('GROUP BY l.budget_currency'));
        expect(budgetTotals, isNot(contains('exchange_rate')));
        expect(budgetTotals, isNot(contains('sum(l.budget_amount) OVER')));
      },
    );

    test(
      'duplicate department allocations and stale concurrent edits conflict',
      () {
        final lineTable = section(
          migration,
          'CREATE TABLE hr.staffing_plan_line (',
          'CREATE INDEX staffing_plan_line_company_department_idx',
        );
        final planLock = section(
          plans,
          'Future<({int version, String status})> _lockPlan(',
          'Future<void> _resolvePlanVersion(',
        );
        final createLine = section(
          plans,
          'Future<Map<String, dynamic>> createLine({',
          'Future<Map<String, dynamic>> changeLine({',
        );
        expect(
          lineTable,
          contains('UNIQUE(company_id,plan_id,department_id)'),
        );
        expect(planLock, contains('FOR UPDATE'));
        expect(createLine, contains('_requireDraftVersion(current, version)'));
        expect(plans, contains('current.version != expected'));
        expect(request, contains("case 'P0409' || '23505':"));
        expect(request, contains("'staffing_plan_conflict'"));
      },
    );
  });
}
