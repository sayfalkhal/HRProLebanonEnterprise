import 'dart:io';

import 'package:test/test.dart';

void main() {
  final migration =
      File('../db/migrations/177_employee_onboarding_progress.sql')
          .readAsStringSync();
  final data = File('lib/src/data/employee_onboarding.dart').readAsStringSync();
  final request = File('lib/src/infrastructure/employee_onboarding_request.dart')
      .readAsStringSync();
  final api = File('lib/src/infrastructure/api.dart').readAsStringSync();
  final initialMigration =
      File('../db/migrations/173_employee_onboarding.sql').readAsStringSync();

  group('F14 onboarding progress source contract (NOT RUN)', () {
    test('task status changes are guarded, versioned and parent-locked', () {
      expect(data, contains('transitionTask('));
      expect(data, contains('required int expectedVersion'));
      expect(data, contains('operations.apply('));
      expect(data, contains('operation: operation'));
      expect(data, contains('canonicalInput: jsonEncode('));
      expect(data, contains('SELECT status,version FROM hr.employee_onboarding_task'));
      expect(data, contains('FOR UPDATE'));
      expect(data, contains('SELECT status,expected_task_count,version,updated_at::text'));
      expect(data, contains("status='started'"));
      expect(data, contains('version=version+1'));
      expect(data, contains('expectedVersion'));
      expect(data, contains("currentStatus == 'pending' && status == 'in_progress'"));
      expect(data, contains("currentStatus == 'in_progress' && status == 'completed'"));
      expect(data, contains('if (!allowed || currentVersion >= 2147483647)'));
      expect(migration, contains('hr.guard_employee_onboarding_task()'));
      expect(migration, contains('NEW.version<>OLD.version+1'));
      expect(migration, contains("(OLD.status='pending' AND NEW.status='in_progress')"));
      expect(migration, contains("(OLD.status='in_progress' AND NEW.status='completed')"));
      expect(migration, contains('employee_onboarding_task_progress_update'));
      expect(migration, contains('FOR UPDATE'));
    });

    test('completion requires the exact task count and every task completed', () {
      expect(data, contains('completeOnboarding('));
      expect(data, contains('expectedVersion'));
      expect(data, contains('actualCount != expectedCount || completedCount != expectedCount'));
      expect(migration, contains('expected_task_count'));
      expect(migration, contains('hr.guard_employee_onboarding_start()'));
      expect(migration, contains('employee_onboarding_progress_update'));
      expect(migration, contains('count(*)'));
      expect(migration, contains("status='completed'"));
      expect(migration, contains('expected_task_count'));
      expect(migration, contains('onboarding tasks are not complete'));
      expect(migration, contains("OLD.status<>'started' OR NEW.status<>'completed'"));
      expect(migration, contains('employee_onboarding_completion_complete_guard'));
      expect(data, contains('throw const OperationConflict()'));
    });

    test('status audit events record actor, transition, and resulting version', () {
      expect(migration, contains("'status_changed'"));
      expect(migration, contains("'task_status_changed'"));
      expect(migration, contains('hr.actor_id()'));
      expect(migration, contains('from_status'));
      expect(migration, contains('to_status'));
      expect(migration, contains('expected_version'));
      expect(migration, contains('NEW.version'));
      expect(migration, contains('employee_onboarding_status_event'));
      expect(migration, contains('employee_onboarding_task_status_event'));
      expect(migration, contains('hr.record_employee_onboarding_status_changed()'));
      expect(migration, contains('hr.record_employee_onboarding_task_status_changed()'));
      expect(migration, contains('employee_onboarding_one_status_event_idx'));
      expect(migration, contains('employee_onboarding_one_task_status_event_idx'));
      expect(migration, contains('employee_onboarding_completion_complete_guard'));
      expect(migration, contains('onboarding events are append-only'));
      expect(initialMigration, contains('REVOKE INSERT,UPDATE,DELETE ON hr.employee_onboarding_event'));
    });

    test('transitions retain company and branch authorization boundaries', () {
      expect(data, contains("permission: 'employee.manage'"));
      expect(data, contains("scopePermissions: const ['employee.manage', 'employee.read_sensitive']"));
      expect(data, contains('resolveScopeBranches: (tx) => _onboardingScope'));
      expect(data, contains('Future<List<String>?> _onboardingScope('));
      expect(migration, contains('hr.can_access_branch'));
      expect(migration, contains('employee_onboarding_progress_update'));
      expect(migration, contains('employee_onboarding_task_progress_update'));
      expect(initialMigration, contains('FORCE ROW LEVEL SECURITY'));
      expect(request, contains('expectedVersion(request)'));
      expect(request, contains('operationId(request)'));
      expect(request, contains('403'));
      expect(request, contains('409'));
    });

    test('progress routes require exact versioned payloads and reuse idempotency', () {
      expect(request, contains('_taskStatusRoute'));
      expect(request, contains('_completeRoute'));
      expect(request, contains("_exactKeys(body, {'expected_version', 'status'})"));
      expect(request, contains("_exactKeys(body, {'expected_version'})"));
      expect(request, contains("status != 'in_progress' && status != 'completed'"));
      expect(request, contains('onboarding.transitionTask('));
      expect(request, contains('onboarding.completeOnboarding('));
      expect(request, contains('operationId(request)'));
      expect(request, contains('_positiveVersion(body[\'expected_version\'])'));
      expect(request, contains("'task': task"));
      expect(request, contains("'onboarding': completed"));
    });

    test('T093 explicit start, task snapshot, and assignment auditing remain intact', () {
      expect(initialMigration, contains('employee_onboarding_one_started_per_employee_idx'));
      expect(initialMigration, contains('employee_onboarding_start_complete_guard'));
      expect(initialMigration, contains('employee_onboarding_started_event'));
      expect(initialMigration, contains('employee_onboarding_task_assigned_event'));
      expect(data, contains('startForEmployee('));
      expect(data, contains('responsibleEmployeeIds.length'));
      expect(data, contains('expected_task_count'));
      expect(api, contains("import 'employee_onboarding_request.dart';"));
      expect(api, contains('_employeeOnboardingRequest.handle(request)'));
    });
  });
}
