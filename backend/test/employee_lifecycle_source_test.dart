import 'dart:io';

import 'package:test/test.dart';

String sourceSection(String source, String start, String end) {
  final startAt = source.indexOf(start);
  if (startAt < 0) throw StateError('Missing source start: $start');
  final endAt = source.indexOf(end, startAt + start.length);
  if (endAt < 0) throw StateError('Missing source end: $end');
  return source.substring(startAt, endAt);
}

void main() {
  final data = File('lib/src/data/employees.dart').readAsStringSync();
  final request = File('lib/src/infrastructure/employee_request.dart')
      .readAsStringSync();
  final employeeScopeMigration = File(
    '../db/migrations/093_branch_scope_employee_records.sql',
  ).readAsStringSync();

  group('F06 employee lifecycle source contracts (NOT RUN)', () {
    test('employee routes require an authenticated actor', () {
      expect(
        request,
        contains(
          r"'/v1/companies/($directoryUuid)/employees(?:/($directoryUuid)(?:/(status|history|transfer))?)?\$'",
        ),
      );
      expect(
        request,
        contains(
          'final actor = token == null ? null : await store.sessionUser(token);',
        ),
      );
      expect(request, contains('if (actor == null)'));
      expect(
        request,
        contains("jsonReply(request.response, 401, {'error': 'unauthorized'})"),
      );
    });

    test('internal hiring is company scoped and records the initial history', () {
      final create = sourceSection(
        data,
        'Future<Map<String, dynamic>> create({',
        'Future<Map<String, dynamic>> update({',
      );
      expect(create, contains("permission: 'employee.manage'"));
      expect(
        create,
        contains("scopeBranches: branch == null ? null : [branch]"),
      );
      expect(
        create,
        contains(
          "scopePermissions: ['employee.manage', 'employee.read_sensitive']",
        ),
      );
      expect(
        create,
        contains(
          'INSERT INTO hr.employee(id,company_id,employee_no,hire_date,branch_id,organization_unit_id)',
        ),
      );
      expect(create, contains("'company': company"));
      expect(create, contains('_insertJobTitleAssignment('));
      expect(create, contains('_insertGradeAssignment('));
      expect(create, contains('_insertEmploymentTypeAssignment('));
      expect(
        create,
        contains("await _history(tx, actor, company, employeeId, 'created', 1"),
      );
      expect(create, contains("'employee.created'"));
    });

    test('employee edits check company, source branch, and sensitive scope', () {
      final updateRequest = sourceSection(
        request,
        "if (request.method == 'PUT' && employee != null && action == null)",
        "if (request.method == 'PATCH' &&\n          action == 'transfer'",
      );
      expect(updateRequest, contains('requireSourceBranch: true'));
      expect(updateRequest, contains('requireDestinationBranch: true'));
      expect(updateRequest, contains('employees.update('));

      final update = sourceSection(
        data,
        'Future<Map<String, dynamic>> update({',
        'Future<Map<String, dynamic>> bulk({',
      );
      expect(update, contains("permission: 'employee.manage'"));
      expect(
        update,
        contains("scopePermissions: ['employee.manage', 'employee.read_sensitive']"),
      );
      expect(update, contains('AND company_id=CAST(@company AS uuid)'));
      expect(update, contains('AND archived_at IS NULL FOR UPDATE'));
      expect(update, contains("previous['branch_id'] != expectedSourceBranch"));
      expect(update, contains('hr.can_access_branch'));
      expect(update, contains("'employee.updated'"));
    });

    test('status requests validate the state and rehire date before writing', () {
      final statusRequest = sourceSection(
        request,
        "if (request.method == 'PATCH' && action == 'status'",
        "if (request.method == 'DELETE' && employee != null && action == null)",
      );
      expect(
        statusRequest,
        contains("!{'active', 'suspended', 'terminated'}.contains(status)"),
      );
      expect(
        statusRequest,
        contains("throw const FormatException('Invalid employee status')"),
      );
      expect(
        statusRequest,
        contains("RegExp(r'^\\d{4}-\\d{2}-\\d{2}\$')"),
      );
      expect(
        statusRequest,
        contains(
          'expectedSourceBranchProvided: body.containsKey(\'source_branch_id\')',
        ),
      );
      expect(statusRequest, contains('employees.setStatus('));

      final status = sourceSection(
        data,
        'Future<Map<String, dynamic>> setStatus({',
        'Future<void> archive({',
      );
      expect(status, contains("permission: 'employee.manage'"));
      expect(
        status,
        contains(
          'AND company_id=CAST(@company AS uuid) AND version=@version AND archived_at IS NULL',
        ),
      );
      expect(status, contains('FOR UPDATE'));
      expect(
        status,
        contains("scopePermissions: const ['employee.manage']"),
      );
      expect(
        status,
        contains('resolveScopeBranches: (tx) async {'),
      );
      expect(status, contains('hr.lock_authorized_employee('));
      expect(status, contains("ARRAY['employee.manage']::text[]"));
      expect(
        status,
        contains('if (scoped.isEmpty) throw const OperationDenied();'),
      );
      expect(status, contains('return branch == null ? null : [branch];'));
      expect(
        status,
        contains(
          '(expectedSourceBranchProvided &&\n              current.single[1] != expectedSourceBranch)',
        ),
      );
      expect(status, contains("previous == 'terminated'"));
      expect(status, contains("status != 'active' || rehireDate == null"));
      expect(status, contains("'rehired'"));
      expect(status, contains('version=version+1,updated_at=now()'));
      expect(status, contains('await _history('));
      expect(status, contains("'employee.\$action'"));
    });

    test('transfers pin the source branch and retain a versioned record', () {
      final transferRequest = sourceSection(
        request,
        "if (request.method == 'PATCH' &&\n          action == 'transfer'",
        "if (request.method == 'PATCH' && action == 'status'",
      );
      expect(
        transferRequest,
        contains("body.containsKey('source_branch_id')"),
      );
      expect(transferRequest, contains("body.containsKey('branch_id')"));
      expect(
        transferRequest,
        contains('expectedSourceBranch: optionalId(\'source_branch_id\')'),
      );
      expect(transferRequest, contains('employees.transfer('));

      final transfer = sourceSection(
        data,
        'Future<Map<String, dynamic>> transfer({',
        'Future<Map<String, dynamic>> setStatus({',
      );
      expect(transfer, contains("permission: 'employee.manage'"));
      expect(
        transfer,
        contains('AND company_id=CAST(@company AS uuid) AND version=@version'),
      );
      expect(transfer, contains('AND archived_at IS NULL FOR UPDATE'));
      expect(
        transfer,
        contains("previous['branch_id'] != expectedSourceBranch"),
      );
      expect(transfer, contains("previous['status'] == 'terminated'"));
      expect(transfer, contains('version=version+1,updated_at=now()'));
      expect(transfer, contains("'transferred'"));
      expect(transfer, contains("'employee.transferred'"));
    });

    test('archiving is a versioned soft-delete with history and audit', () {
      final archiveRequest = sourceSection(
        request,
        "if (request.method == 'DELETE' && employee != null && action == null)",
        "jsonReply(request.response, 405, {'error': 'method_not_allowed'});",
      );
      expect(archiveRequest, contains('employees.archive('));
      expect(archiveRequest, contains('expectedSourceBranchProvided'));
      expect(archiveRequest, contains('request.response.statusCode = 204'));

      final archive = sourceSection(
        data,
        'Future<void> archive({',
        'Future<List<Map<String, dynamic>>> history(',
      );
      expect(archive, contains("permission: 'employee.manage'"));
      expect(archive, contains('AND company_id=CAST(@company AS uuid)'));
      expect(
        archive,
        contains('AND version=@version AND archived_at IS NULL FOR UPDATE'),
      );
      expect(
        archive,
        contains("scopePermissions: const ['employee.manage']"),
      );
      expect(archive, contains('resolveScopeBranches: (tx) async {'));
      expect(archive, contains('hr.lock_authorized_employee('));
      expect(archive, contains("ARRAY['employee.manage']::text[]"));
      expect(
        archive,
        contains('if (scoped.isEmpty) throw const OperationDenied();'),
      );
      expect(archive, contains('return branch == null ? null : [branch];'));
      expect(
        archive,
        contains(
          '(expectedSourceBranchProvided &&\n                prior.single[0] != expectedSourceBranch)',
        ),
      );
      expect(
        archive,
        contains('SET archived_at=now(),version=version+1,updated_at=now()'),
      );
      expect(archive, contains("'archived'"));
      expect(archive, contains("'employee.archived'"));
    });

    test(
      'history requires sensitive, company, and branch scoped read access',
      () {
        final historyRequest = sourceSection(
          request,
          "if (request.method == 'GET' && action == 'history' && employee != null)",
          "if (request.method == 'POST' && employee == null)",
        );
        expect(
          historyRequest,
          contains('employees.history(actor, company, employee)'),
        );
        expect(
          historyRequest,
          contains('''jsonReply(request.response, 200, {
          'history': await employees.history(actor, company, employee),
        });'''),
        );

        final history = sourceSection(
          data,
          'Future<List<Map<String, dynamic>>> history(',
          'Future<Map<String, dynamic>?> _currentJobTitleAssignment(',
        );
        final historyAuthorization = sourceSection(
          history,
          'final access = await tx.execute(',
          'final rows = await tx.execute(',
        );
        expect(historyAuthorization, contains('hr.lock_authorized_employee('));
        expect(
          historyAuthorization,
          contains("ARRAY['employee.read_sensitive']::text[]"),
        );
        expect(
          historyAuthorization,
          contains('CAST(@company AS uuid),CAST(@employee AS uuid)'),
        );
        expect(
          historyAuthorization,
          contains("hr.can_access(CAST(@company AS uuid),'employee.read')"),
        );
        expect(
          historyAuthorization,
          contains("hr.can_access(CAST(@company AS uuid),'employee.manage')"),
        );
        expect(
          historyAuthorization,
          contains('hr.can_access_branch(CAST(@company AS uuid),scoped.branch_id'),
        );
        expect(
          historyAuthorization,
          contains('if (access.isEmpty || access.single[1] != true)'),
        );
        expect(historyAuthorization, contains('throw const OperationDenied()'));

        final employeeScope = sourceSection(
          employeeScopeMigration,
          'CREATE FUNCTION hr.lock_authorized_employee(',
          'REVOKE ALL ON FUNCTION hr.lock_authorized_employee',
        );
        expect(
          employeeScope,
          contains('WHERE e.company_id=p_company_id AND e.id=p_employee'),
        );
        expect(employeeScope, contains('FOR UPDATE'));
        expect(
          employeeScope,
          contains('hr.can_access_branch(p_company_id,employee_branch,required_permission)'),
        );
        expect(employeeScope, isNot(contains('archived_at')));

        expect(
          history,
          contains(
            'FROM hr.employee_history WHERE company_id=CAST(@company AS uuid)',
          ),
        );
        expect(history, contains('AND employee_id=CAST(@employee AS uuid)'));
        expect(history, contains('ORDER BY occurred_at DESC,id DESC LIMIT 200'));

        final recorders = sourceSection(
          data,
          'Future<void> _history(',
          'String _uuidV4() {',
        );
        expect(recorders, contains('INSERT INTO hr.employee_history'));
        expect(recorders, contains('user_id,action,version,changed_fields'));
        expect(recorders, contains('INSERT INTO hr.audit_event'));
        expect(recorders, contains("jsonEncode({'changed_fields': fields})"));
        expect(recorders, isNot(contains('DELETE FROM hr.employee_history')));
      },
    );

    test(
      'request failures map permission, conflicts, and malformed input safely',
      () {
        final handler = sourceSection(
          request,
          'Future<bool> handle(HttpRequest request) async {',
          'Future<\n',
        );
        expect(handler, contains('on OperationDenied'));
        expect(
          handler,
          contains("jsonReply(request.response, 403, {'error': 'forbidden'})"),
        );
        expect(handler, contains('on OperationConflict'));
        expect(
          handler,
          contains(
            "jsonReply(request.response, 409, {'error': 'employee_conflict'})",
          ),
        );
        expect(handler, contains('on FormatException'));
        expect(
          handler,
          contains(
            "jsonReply(request.response, 400, {'error': 'invalid_employee'})",
          ),
        );
      },
    );
  });
}


