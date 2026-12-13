import 'dart:io';

import 'package:test/test.dart';

void main() {
  final workflow = File('lib/src/data/recruitment_offer_workflow.dart')
      .readAsStringSync();
  final listMethod = workflow.substring(
    workflow.indexOf('Future<Map<String,dynamic>> list('),
    workflow.indexOf('Future<Map<String,dynamic>> create('),
  );
  final transitionMethod = workflow.substring(
    workflow.indexOf('Future<Map<String,dynamic>> _transition('),
    workflow.indexOf('Future<List<String>?> _requestBranches('),
  );

  test('offer list returns scoped and per-item approval capabilities', () {
    expect(listMethod, contains("'capabilities':capabilityRows.single.toColumnMap()"));
    expect(listMethod, contains("'items':items"));
    expect(listMethod, contains('AS can_manage'));
    expect(listMethod, contains('AS can_approve'));
    expect(listMethod, contains('AS can_confirm_actual_start'));
    expect(listMethod, contains("final canApprove = capabilityRows.single[1] == true;"));
    expect(listMethod, contains("final createdBy = item.remove('created_by')"));
    expect(listMethod, contains("item['can_approve'] = canApprove &&"));
    expect(listMethod, contains("item['status'] == 'pending_approval' && createdBy != actor"));
    expect(listMethod, contains("'recruitment.request.manage'"));
    expect(listMethod, contains("'recruitment.offer.manage'"));
    expect(listMethod, contains("'recruitment.offer.approve'"));
    expect(listMethod, contains('if(capabilityRows.isEmpty) throw const OperationDenied();'));
  });

  test('approval transition rejects self-approval before database update', () {
    expect(transitionMethod, contains("permission:'recruitment.offer.approve'"));
    expect(transitionMethod, contains('created_by::text FROM hr.recruitment_offer'));
    final selfApproval = transitionMethod.indexOf(
      "if(to=='approved' && current.single[2]==actor)",
    );
    final update = transitionMethod.indexOf('UPDATE hr.recruitment_offer');
    expect(selfApproval, isNonNegative);
    expect(update, greaterThan(selfApproval));
    expect(transitionMethod, contains('throw const OperationDenied();'));
  });
}
