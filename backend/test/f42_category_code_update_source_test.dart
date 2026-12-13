import 'dart:io';

import 'package:test/test.dart';

String _section(String source, String start, String end) {
  final startAt = source.indexOf(start);
  expect(startAt, greaterThanOrEqualTo(0), reason: 'missing source marker: $start');
  final endAt = source.indexOf(end, startAt + start.length);
  expect(endAt, greaterThan(startAt), reason: 'missing source marker: $end');
  return source.substring(startAt, endAt);
}

void main() {
  final workflow = File('lib/src/data/expense_claim_workflow.dart')
      .readAsStringSync();
  final migration = File('../db/migrations/120_expense_claim_workflow.sql')
      .readAsStringSync();

  test('category update can change code while retaining exact scope and optimistic version', () {
    final update = _section(workflow,
        'Future<Map<String, dynamic>> updateCategory(',
        'Future<Map<String, dynamic>> createCurrency(');
    expect(update, contains('UPDATE hr.expense_claim_category SET code=@code'));
    expect(update, contains('WHERE company_id=CAST(@company AS uuid) AND id=CAST(@id AS uuid)'));
    expect(update, contains('branch_id IS NOT DISTINCT FROM CAST(@branch AS uuid) AND version=@version'));
    expect(update, isNot(contains('AND code=@code')),
        reason: 'a desired new code must not be required to equal the stored old code');
    expect(update, contains('RETURNING active,version'));
    expect(update, contains('if(rows.isEmpty) throw const OperationConflict()'));
    expect(update, contains('final next=rows.single[1] as int'));
    expect(update, contains("canonicalInput:jsonEncode(['expense.category.update',id,version,branch,code"));
    expect(update, contains("event:'updated',actor:actor,snapshot:{'code':code"));
    expect(update, contains("return {'category':{'id':id,'active':active,'version':next}}"));
  });

  test('database trigger and exact-scope uniqueness remain in force for code changes', () {
    final guard = _section(migration,
        'CREATE FUNCTION hr.guard_expense_claim_category()',
        'CREATE FUNCTION hr.guard_expense_claim_currency()');
    expect(guard, contains('NEW.company_id IS DISTINCT FROM OLD.company_id'));
    expect(guard, contains('NEW.branch_id IS DISTINCT FROM OLD.branch_id'));
    expect(guard, contains('NEW.version<>OLD.version+1'));
    expect(guard, contains('hr.expense_claim_config_access(NEW.company_id,NEW.branch_id)'));
    expect(migration, contains('CREATE UNIQUE INDEX expense_claim_category_company_code_idx'));
    expect(migration, contains('ON hr.expense_claim_category(company_id,lower(code)) WHERE branch_id IS NULL'));
    expect(migration, contains('CREATE UNIQUE INDEX expense_claim_category_branch_code_idx'));
    expect(migration, contains('ON hr.expense_claim_category(company_id,branch_id,lower(code)) WHERE branch_id IS NOT NULL'));
  });
}
