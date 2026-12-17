import 'dart:io';

import 'package:test/test.dart';

String between(String source, String start, String end) {
  final from = source.indexOf(start);
  if (from < 0) throw StateError('Missing source marker: $start');
  final to = source.indexOf(end, from + start.length);
  if (to < 0) throw StateError('Missing source marker: $end');
  return source.substring(from, to);
}

void inOrder(String source, List<String> markers) {
  var cursor = -1;
  for (final marker in markers) {
    final found = source.indexOf(marker, cursor + 1);
    expect(found, greaterThan(cursor), reason: 'Expected source order: $marker');
    cursor = found;
  }
}

void main() {
  final requests = File('lib/src/data/employee_shift_requests.dart')
      .readAsStringSync();
  final routes = File('lib/src/infrastructure/employee_shift_request_request.dart')
      .readAsStringSync();
  final operations = File('lib/src/application/idempotent_operations.dart')
      .readAsStringSync();
  final schedules = File('lib/src/data/employee_work_schedules.dart')
      .readAsStringSync();
  final applyMigration = File(
    '../db/migrations/128_employee_shift_approval_atomic_apply.sql',
  ).readAsStringSync();
  final requestMigration = File(
    '../db/migrations/127_employee_shift_requests.sql',
  ).readAsStringSync();
  final ui = File('../desktop/lib/presentation/employee_shift_requests_page.dart')
      .readAsStringSync();
  final adminSwapUi = File('../desktop/lib/presentation/employee_schedule_swap_dialog.dart')
      .readAsStringSync();
  final approvalQueueUi = File('../desktop/lib/presentation/shift_approval_page.dart')
      .readAsStringSync();

  group('T044 shift swap integrity source coverage (NOT RUN)', () {
    test('request creation captures employee, schedule, and policy snapshots', () {
      final create = between(requests, 'Future<Map<String, dynamic>> create({',
          'Future<Map<String, dynamic>> respondToSwap({');
      expect(create, contains("'employee.shift_request.create'"));
      expect(create, contains('await _lockEmployees(tx, company, ids)'));
      expect(create, contains('scheduleForShiftRequest('));
      expect(create, contains("'pending',1"));
      expect(requestMigration, contains('policy_snapshot'));
      expect(requestMigration, contains('approval_policy_complete'));
    });

    test('peer response is actor-bound, version guarded, and moves only to peer state', () {
      final response = between(requests, 'Future<Map<String, dynamic>> respondToSwap({',
          'Future<Map<String, dynamic>> withdraw({');
      expect(response, contains("'employee.shift_request.peer_response'"));
      expect(response, contains('peer_employee_id=CAST(@subject AS uuid)'));
      expect(response, contains("row[8] != 'pending' || row[9] != version"));
      expect(response, contains("decision == 'accepted' ? 'peer_accepted' : 'rejected'"));
      expect(response, contains('SET status=@status,version=version+1'));
      expect(response, contains('RETURNING id::text,status,version,peer_decision'));
    });

    test('approval transition checks self approval, version, policy, and ordered stages', () {
      final decision = between(requests, 'Future<Map<String, dynamic>> decide({',
          'Future<Map<String, dynamic>> _updateApprovalStatus(');
      expect(decision, contains("'employee.shift_request.approval_decision'"));
      expect(decision, contains('WHERE company_id=CAST(@company AS uuid) AND id=CAST(@request AS uuid)\n          FOR UPDATE'));
      expect(decision, contains('row[12] != version'));
      expect(decision, contains("subject == row[1] || subject == row[5]"));
      expect(decision, contains('step[8] != step[4] || step[9] != true'));
      expect(decision, contains('final nextIndex = approvalRows.indexWhere((step) => step[7] == null)'));
      expect(decision, contains('if (next[6] != actor) throw const OperationDenied()'));
      expect(decision, contains('if (earlier.isNotEmpty) throw const OperationConflict()'));
      expect(decision, contains('WHERE id=@id AND decision IS NULL'));
    });

    test('only final required approval starts atomic schedule application', () {
      final decision = between(requests, 'Future<Map<String, dynamic>> decide({',
          'Future<Map<String, dynamic>> _updateApprovalStatus(');
      inOrder(decision, [
        'final remaining = approvalRows.where',
        'if (remaining) {',
        'hr.begin_employee_shift_request_apply',
        '_lockApprovedEmployees(tx, company, employeeIds)',
        'scheduleForShiftRequest(',
        'if (row[9] == \'swap\')',
        'if (!await _dateOpen(tx, company, date, overnight))',
        'schedules.applyApprovedShiftRequestChange(',
        'hr.complete_employee_shift_request_apply',
        "_updateApprovalStatus(\n        tx, company, request, version, 'approved'",
        'hr.end_employee_shift_request_apply',
      ]);
      expect(decision, contains("row[11] != 'peer_accepted' && row[11] != 'review'"));
      expect(decision, contains('peerSchedule?'));
      expect(decision, contains('final change = await cipher.decrypt('));
    });

    test('overlap and applied schedule evidence are guarded by database functions', () {
      final appendChange = between(schedules, 'Future<Map<String, dynamic>> _appendChange(',
          'Future<String?> _requireUnclosedScheduleDates(');
      expect(appendChange, contains('requireNoNewScheduleConflicts('));
      expect(requestMigration, contains('employee_shift_request_date_open'));
      expect(applyMigration, contains('CREATE FUNCTION hr.employee_shift_request_apply_valid'));
      expect(applyMigration, contains('hr.employee_shift_request_date_open(p_company,r.effective_on,false)'));
      expect(applyMigration, contains('NEW.override_kind IS NULL'));
      expect(applyMigration, contains('CREATE FUNCTION hr.employee_shift_request_apply_items_complete'));
      expect(applyMigration, contains('employee_updated'));
      expect(applyMigration, contains('schedule_inserted'));
      expect(applyMigration, contains('history_inserted'));
      expect(applyMigration, contains('employee_shift_request_apply_context_consumed'));
    });

    test('event, audit, idempotency, and company scope are tied to the operation', () {
      final statusUpdate = between(requests, 'Future<Map<String, dynamic>> _updateApprovalStatus(',
          'Future<Map<String, Map<String, dynamic>>> _lockApprovedEmployees(');
      expect(statusUpdate, contains('company_id=CAST(@company AS uuid)'));
      expect(statusUpdate, contains('version=@version'));
      expect(statusUpdate, contains('RETURNING id::text,status,version,approval_step'));
      expect(operations, contains('request_digest'));
      expect(operations, contains('operation_id=CAST(@operation AS uuid)'));
      expect(operations, contains('scope_branch_ids'));
      expect(requestMigration, contains('employee_shift_request_event'));
      expect(requestMigration, contains('employee_shift_request_audit'));
      expect(requestMigration, contains("'employee.shift_request.'||v_action"));
      expect(applyMigration, contains('REVOKE ALL ON hr.employee_shift_request_apply_context FROM hrpro_api'));
      expect(applyMigration, contains('REVOKE ALL ON hr.employee_shift_request_apply_item FROM hr_dev_api'));
    });

    test('API distinguishes peer and approval decisions and requires rejection reason', () {
      expect(routes, contains("requests.group(3)?.toLowerCase()"));
      expect(routes, contains("decision == 'accepted'"));
      expect(routes, contains("decision == 'approved'"));
      expect(routes, contains("_text(body['reason'], required: true)"));
      expect(routes, contains('expectedVersion(request)'));
      expect(routes, contains('operationId(request)'));
    });

    test('UI says peer acceptance and pending review do not apply the schedule', () {
      expect(ui, contains("'pending' => _shiftRequestText"));
      expect(ui, contains("'peer_accepted' => _shiftRequestText"));
      expect(ui, contains("'review' => _shiftRequestText"));
      expect(ui, contains('Peer acceptance does not change the schedule'));
      expect(ui, contains('applied only after all stages pass'));
      expect(adminSwapUi, contains('This administrative action updates both recurring schedules when confirmed'));
      expect(adminSwapUi, contains('Employee requests use a separate approval flow'));
      expect(approvalQueueUi, contains('excludes requests involving your employee identity'));
    });
  });
}
