import 'dart:io';

import 'package:test/test.dart';

void main() {
  final migration = File('../db/migrations/122_travel_expense_claim_links.sql')
      .readAsStringSync();
  final workflow = File('lib/src/data/expense_claim_workflow.dart')
      .readAsStringSync();
  final triggerStart = migration.indexOf(
    'CREATE FUNCTION hr.record_expense_claim_link_event()',
  );
  final triggerEnd = migration.indexOf(
    'CREATE FUNCTION hr.record_travel_claim_link_event()',
  );
  final linkEventTrigger = migration.substring(triggerStart, triggerEnd);
  final claimMutationStart = workflow.indexOf('Future<Map<String,dynamic>> _claimMutation(');
  final claimMutationEnd = workflow.indexOf('Future<Map<String,dynamic>> queue(', claimMutationStart);
  final claimMutation = workflow.substring(claimMutationStart, claimMutationEnd);

  group('F43 linked-claim correction source invariants', () {
    test('claim mutation holds claim lock before trigger lock order', () {
      final claimLock = claimMutation.indexOf('FOR UPDATE');
      final claimEventInsert = claimMutation.indexOf('return mutate(tx,row)');
      expect(claimLock, greaterThanOrEqualTo(0));
      expect(claimEventInsert, greaterThan(claimLock));
      expect(linkEventTrigger, contains("NEW.event IN ('submitted','resubmitted','corrected')"));
    });

    test('correction locks current employee branch before trip and event', () {
      final employeeLock = linkEventTrigger.indexOf(
        'SELECT e.branch_id INTO employee_branch FROM hr.employee e',
      );
      final employeeForShare = linkEventTrigger.indexOf('FOR SHARE', employeeLock);
      final travelLock = linkEventTrigger.indexOf(
        'SELECT t.status,t.version,t.current_revision INTO travel_status,travel_version,travel_revision',
      );
      final appendEvent = linkEventTrigger.indexOf(
        'INSERT INTO hr.travel_expense_claim_link_event(',
      );
      expect(employeeLock, greaterThanOrEqualTo(0));
      expect(employeeForShare, greaterThan(employeeLock));
      expect(employeeForShare, lessThan(travelLock));
      expect(travelLock, greaterThan(employeeForShare));
      expect(appendEvent, greaterThan(travelLock));
      expect(linkEventTrigger, contains('employee_branch IS DISTINCT FROM link_row.branch_id'));
      expect(linkEventTrigger, contains("NEW.event='corrected' AND claim_status<>'draft'"));
    });
  });
}
