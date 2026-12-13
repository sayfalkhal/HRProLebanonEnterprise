import 'dart:io';

import 'package:test/test.dart';

void main() {
  final workflow = File('lib/src/data/expense_claim_workflow.dart')
      .readAsStringSync();
  final start = workflow.indexOf('Future<Map<String, dynamic>> createCurrency(');
  final end = workflow.indexOf('Future<Map<String, dynamic>> updateCurrency(', start);

  test('currency create receipt returns the version column, not the row ID', () {
    expect(start, greaterThanOrEqualTo(0));
    expect(end, greaterThan(start));
    final create = workflow.substring(start, end);
    expect(create, contains('RETURNING id::text,version'));
    expect(create, contains("version:rows.single[1]"));
    expect(create, contains("'version':rows.single[1]"));
    expect(create, contains("id:rows.single[0] as String,version:1"),
        reason: 'the config event uses the returned UUID while receipt version is the initial row version');
    expect(create, contains("return {'currency':{'branch_id':branch,'active':active,'version':rows.single[1]}}"));
    expect(create, isNot(contains("'version':rows.single[0]")));
  });
}
