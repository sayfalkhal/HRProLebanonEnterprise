import 'dart:io';

import 'package:test/test.dart';

void main() {
  final workflow = File('lib/src/data/recruitment_offer_workflow.dart')
      .readAsStringSync();
  final listMethod = workflow.substring(
    workflow.indexOf('Future<Map<String,dynamic>> list('),
    workflow.indexOf('Future<Map<String,dynamic>> create('),
  );

  test('offer list returns the exact scoped capabilities used by the client', () {
    expect(listMethod, contains("'capabilities':capabilityRows.single.toColumnMap()"));
    expect(listMethod, contains("'items':rows.map((row)=>row.toColumnMap()).toList()"));
    expect(listMethod, contains('AS can_manage'));
    expect(listMethod, contains('AS can_approve'));
    expect(listMethod, contains('AS can_confirm_actual_start'));
    expect(listMethod, contains("'recruitment.request.manage'"));
    expect(listMethod, contains("'recruitment.offer.manage'"));
    expect(listMethod, contains("'recruitment.offer.approve'"));
    expect(listMethod, contains('if(capabilityRows.isEmpty) throw const OperationDenied();'));
  });
}