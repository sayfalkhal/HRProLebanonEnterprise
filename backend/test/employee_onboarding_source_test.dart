import 'dart:io';

import 'package:test/test.dart';

void main() {
  final migration = File('../db/migrations/173_employee_onboarding.sql')
      .readAsStringSync();
  final data = File('lib/src/data/employee_onboarding.dart').readAsStringSync();
  final request = File('lib/src/infrastructure/employee_onboarding_request.dart')
      .readAsStringSync();
  final api = File('lib/src/infrastructure/api.dart').readAsStringSync();
  final dashboard =
      File('../desktop/lib/presentation/company_dashboard.dart').readAsStringSync();
  final t087Source = File('lib/src/data/recruitment_offers.dart').readAsStringSync();

  group('F14 onboarding templates and explicit start source contract (NOT RUN)', () {
    test('templates and start records are company and branch scoped', () {
      expect(migration, contains('company_id'));
      expect(migration, contains('branch_id'));
      expect(migration, contains('employee_id'));
      expect(migration, contains('FOREIGN KEY(company_id'));
      expect(migration, contains('ENABLE ROW LEVEL SECURITY'));
      expect(migration, contains('FORCE ROW LEVEL SECURITY'));
      for (final table in [
        'employee_onboarding_template',
        'employee_onboarding_template_step',
        'employee_onboarding',
        'employee_onboarding_task',
        'employee_onboarding_event',
      ]) {
        expect(migration, contains('ALTER TABLE hr.$table FORCE ROW LEVEL SECURITY'));
      }
      expect(migration, contains('CREATE POLICY'));
      expect(migration, contains('FOREIGN KEY(company_id,employee_id) REFERENCES hr.employee(company_id,id)'));
      expect(migration, contains('FOREIGN KEY(company_id,responsible_employee_id)'));
      expect(migration, contains("ON hr.employee_onboarding(company_id,employee_id) WHERE status='started'"));
      expect(migration, contains('hr.can_access_branch'));
      expect(data, contains('employee.manage'));
      expect(data, contains('company_id=CAST(@company AS uuid)'));
      expect(data, contains('branch_id'));
      expect(data, contains('hr.can_access_branch'));
      expect(dashboard, contains('company.canManageEmployees'));
      expect(dashboard, contains('company.canReadSensitive'));
      expect(dashboard, contains('EmployeeOnboardingPage'));
      expect(request, contains('/onboarding/templates'));
      expect(request, contains('/employees/'));
    });

    test('templates have explicit ordered title-only steps and versioned changes', () {
      expect(data, contains('listTemplates('));
      expect(data, contains('createTemplate('));
      expect(data, contains('updateTemplate('));
      expect(data, contains('archiveTemplate('));
      expect(migration, contains('steps'));
      expect(migration, contains("'title'"));
      expect(migration, contains('UNIQUE(company_id,template_id,template_version,position)'));
      expect(migration, contains('employee_onboarding_template_step_guard'));
      expect(migration, contains('onboarding template steps are append-only'));
      expect(data, contains('expectedVersion'));
      expect(data, contains('FOR UPDATE'));
      expect(data, contains('version=version+1'));
      expect(data, contains('expectedVersion'));
      expect(data, contains('jsonEncode'));
      expect(data, contains('ORDER BY position'));
      expect(request, contains('rawSteps.length > 100'));
      expect(request, contains('title.trim().length > 200'));
      expect(request, contains('rawName.trim().length > 120'));
      expect(request, contains("_exactKeys(body, {'name', 'branch_id', 'steps'})"));
    });

    test('start requires an existing active target and one eligible assignee per step', () {
      expect(data, contains('startForEmployee('));
      expect(data, contains('template_version'));
      expect(data, contains("status='active'"));
      expect(data, contains('archived_at IS NULL'));
      expect(data, contains('branch_id IS NOT DISTINCT FROM'));
      expect(data, contains('stepRows.length'));
      expect(data, contains('responsibleEmployeeIds.length'));
      expect(data, contains('throw const OperationConflict()'));
      expect(data, contains('employeeVersion >= 2147483647'));
      expect(data, contains('templateVersion >= 2147483647'));
      expect(migration, contains('employee_onboarding_one_started_per_employee_idx'));
      expect(migration, contains("employee_status<>'active'"));
      expect(migration, contains('employee_archived IS NOT NULL'));
      expect(migration, contains('template_branch IS NOT NULL'));
      expect(migration, contains("assignee_status<>'active'"));
      expect(migration, contains('assignee_archived IS NOT NULL'));
      expect(migration, contains('assignee_branch IS DISTINCT FROM target_branch'));
      expect(request, contains('_positiveVersion(body[\'employee_version\'])'));
      expect(request, contains('_positiveVersion(body[\'template_version\'])'));
      expect(request, contains("'responsible_employee_ids'"));
      expect(request, contains('if (value is! List || value.length > 100)'));
      expect(request, contains('value < 1 || value > 2147483647'));
    });

    test('start is idempotent and audited without candidate conversion or T087 coupling', () {
      expect(data, contains('operations.apply('));
      expect(data, contains('operation: operation'));
      expect(data, contains('canonicalInput: jsonEncode('));
      expect(data, contains('employee.onboarding'));
      expect(data, contains('await _audit('));
      expect(data, contains("action: 'employee.onboarding_started'"));
      expect(data, isNot(contains('INSERT INTO hr.employee_onboarding_event(')));
      expect(migration, contains('employee_onboarding_event'));
      expect(migration, contains('onboarding events are append-only'));
      expect(migration, contains('CREATE FUNCTION hr.record_employee_onboarding_started()'));
      expect(migration, contains('CREATE TRIGGER employee_onboarding_started_event'));
      expect(migration, contains('CREATE FUNCTION hr.record_employee_onboarding_task_assigned()'));
      expect(migration, contains('CREATE TRIGGER employee_onboarding_task_assigned_event'));
      expect(migration, contains('REVOKE INSERT,UPDATE,DELETE ON hr.employee_onboarding_event FROM hrpro_api'));
      expect(migration, contains('REVOKE INSERT,UPDATE,DELETE ON hr.employee_onboarding_event FROM hr_dev_api'));
      expect(data, isNot(contains('confirmActualStart(')));
      expect(data, isNot(contains('recruitment_offer')));
      expect(data, isNot(contains('INSERT INTO hr.employee(')));
      expect(data, isNot(contains('candidate')));
      expect(data, isNot(contains('account')));
      expect(data, isNot(contains('completeStep(')));
      expect(data, isNot(contains('remind(')));
      expect(t087Source, contains('confirmActualStart('));
      expect(t087Source, contains('employee_id'));
    });

    test('API exposes only scoped template maintenance and explicit start methods', () {
      expect(request, contains("request.method == 'GET'"));
      expect(request, contains("request.method == 'POST'"));
      expect(request, contains("request.method == 'PUT'"));
      expect(request, contains("'responsible_employee_ids'"));
      expect(request, contains("'employee_version'"));
      expect(request, contains("'template_version'"));
      expect(data, contains("permission: 'employee.manage'"));
      expect(request, contains('expectedVersion(request)'));
      expect(request, contains('operationId(request)'));
      expect(request, contains('OperationConflict'));
      expect(api, contains("import 'employee_onboarding_request.dart';"));
      expect(api, contains('_employeeOnboardingRequest.handle(request)'));
      expect(request, contains('403'));
      expect(request, contains('409'));
      expect(request, contains('invalid_onboarding_request'));
    });
  });
}
