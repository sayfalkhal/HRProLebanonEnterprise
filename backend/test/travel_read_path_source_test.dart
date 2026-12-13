import 'dart:io';

import 'package:test/test.dart';

String _between(String source, String start, String end) {
  final startAt = source.indexOf(start);
  expect(startAt, isNonNegative, reason: 'missing source section: $start');
  final endAt = source.indexOf(end, startAt + start.length);
  expect(endAt, greaterThan(startAt), reason: 'missing source boundary: $end');
  return source.substring(startAt, endAt);
}

void main() {
  final request = File('lib/src/infrastructure/travel_requests_request.dart')
      .readAsStringSync();
  final travel = File('lib/src/data/travel_requests.dart').readAsStringSync();
  final subjectsMigration = File('../db/migrations/135_travel_read_subjects.sql')
      .readAsStringSync();
  final requestReadMigration = File('../db/migrations/123_travel_request_scope_read.sql')
      .readAsStringSync();
  final client = File('../desktop/lib/data/travel_request_http_client.dart')
      .readAsStringSync();

  final subjectsRoute = _between(
    request,
    "if (request.method == 'GET' && resource == 'read-subjects'",
    "if (request.method == 'GET' && resource == 'read-requests'",
  );
  final requestsRoute = _between(
    request,
    "if (request.method == 'GET' && resource == 'read-requests'",
    "if (request.method == 'GET' && resource == 'approval-policies'",
  );
  final employeeQuery = _between(
    request,
    'String _queryEmployee(HttpRequest request) {',
    'String? _queryUuid(',
  );
  final readSubjects = _between(
    travel,
    'Future<Map<String, dynamic>> readSubjects({',
    'Future<Map<String, dynamic>> listEmployeeRead({',
  );
  final listEmployeeRead = _between(
    travel,
    'Future<Map<String, dynamic>> listEmployeeRead({',
    'Future<Map<String, dynamic>> reviewQueue(',
  );
  final subjectsClient = _between(
    client,
    'Future<List<TravelRequestSubject>> availableSubjects() async {',
    'Future<TravelRequestListResult> requestsForEmployee(',
  );
  final requestsClient = _between(
    client,
    'Future<TravelRequestListResult> requestsForEmployee(',
    'Future<TravelRequestDetail> detail(',
  );
  final storedScopePolicy = _between(
    requestReadMigration,
    'CREATE POLICY travel_request_read ON hr.travel_request FOR SELECT USING (',
    '\n);',
  );

  group('F43 travel read-path source invariants (NOT RUN)', () {
    test('subject route is read-only and accepts no selectors', () {
      expect(request, contains('(requests|read-subjects|read-requests|'));
      expect(subjectsRoute, contains("request.method == 'GET'"));
      expect(subjectsRoute, contains('id == null'));
      expect(subjectsRoute, contains('_noQuery(request)'));
      expect(subjectsRoute, contains('travel.readSubjects('));
      expect(subjectsRoute, isNot(contains('_queryEmployee(request)')));
      expect(subjectsRoute, isNot(contains('branch_id')));
      expect(subjectsRoute, isNot(contains('employee_id')));
    });

    test('request list requires one UUID employee selector and read helper', () {
      expect(requestsRoute, contains("request.method == 'GET'"));
      expect(requestsRoute, contains('id == null'));
      expect(requestsRoute, contains('final employee = _queryEmployee(request)'));
      expect(requestsRoute, contains('travel.listEmployeeRead('));
      expect(employeeQuery, contains('query.keys.length != 1'));
      expect(employeeQuery, contains("!query.containsKey('employee_id')"));
      expect(employeeQuery, contains("query['employee_id']?.length != 1"));
      expect(employeeQuery, contains("Exactly one employee_id is required"));
      expect(employeeQuery, contains("_queryUuid(query['employee_id']!.single, 'employee_id')!"));
      expect(requestsRoute, isNot(contains("request.method == 'POST'")));
    });

    test('subject response contains only ID and employee number', () {
      expect(readSubjects, contains('hr.travel_read_subjects(CAST(@company AS uuid))'));
      expect(readSubjects, contains("'id': row[0], 'employee_no': row[1]"));
      expect(readSubjects, isNot(contains('branch_id')));
      expect(readSubjects, isNot(contains("'employee_id':")));
    });

    test('subject helper limits discovery to active employees with read scopes', () {
      expect(subjectsMigration, contains('e.company_id=p_company'));
      expect(subjectsMigration, contains("e.status='active' AND e.archived_at IS NULL"));
      expect(subjectsMigration, contains("hr.employee_has_access(e.company_id,e.id,'employee.read_sensitive')"));
      expect(subjectsMigration, contains("employee.read_sensitive"));
      expect(subjectsMigration, contains("travel_scope_access(e.company_id,e.branch_id,'travel.read')"));
      expect(subjectsMigration, contains("travel_scope_access(r.company_id,r.branch_id,'travel.read')"));
      expect(subjectsMigration, contains('hr.can_access_branch(r.company_id,r.branch_id,'));
      expect(subjectsMigration, contains("'employee.read_sensitive'"));
      expect(subjectsMigration, contains('SELECT DISTINCT e.id,e.employee_no'));
      expect(subjectsMigration, isNot(contains('travel_expense_claim')));
      expect(subjectsMigration, isNot(contains('expense_claim')));
    });

    test('stored-scope RLS policy pairs travel and sensitive reads on branch', () {
      expect(storedScopePolicy, contains('CASE WHEN branch_id IS NULL'));
      expect(storedScopePolicy, contains("hr.can_access(company_id,'employee.read_sensitive')"));
      expect(storedScopePolicy, contains("hr.can_access_branch(company_id,branch_id,'employee.read_sensitive')"));
      expect(storedScopePolicy, contains("hr.travel_scope_access(company_id,branch_id,'travel.read')"));
      expect(storedScopePolicy, contains('employee.read_sensitive'));
    });

    test('subject helper is hardened and executable only by API roles', () {
      expect(subjectsMigration, contains('LANGUAGE sql STABLE SECURITY DEFINER'));
      expect(subjectsMigration, contains('SET search_path=pg_catalog,hr'));
      expect(subjectsMigration, contains('REVOKE ALL ON FUNCTION hr.travel_read_subjects(uuid) FROM PUBLIC'));
      expect(subjectsMigration, contains('GRANT EXECUTE ON FUNCTION hr.travel_read_subjects(uuid) TO hrpro_api'));
      expect(subjectsMigration, contains('GRANT EXECUTE ON FUNCTION hr.travel_read_subjects(uuid) TO hr_dev_api'));
    });

    test('stored-scope request list uses travel.read and exact sensitive scope', () {
      expect(listEmployeeRead, contains('hr.travel_read_subjects(CAST(@company AS uuid))'));
      expect(listEmployeeRead, contains('if (allowed.single[0] != true) throw const OperationDenied()'));
      expect(listEmployeeRead, contains("hr.travel_scope_access(company_id,branch_id,'travel.read')"));
      expect(listEmployeeRead, contains("hr.can_access(company_id,'employee.read_sensitive')"));
      expect(listEmployeeRead, contains("hr.can_access_branch(company_id,branch_id,'employee.read_sensitive')"));
      expect(listEmployeeRead, contains("'capabilities': {'can_read': true}"));
      expect(listEmployeeRead, isNot(contains("'can_manage':")));
    });

    test('desktop client uses only the read endpoints and exact employee query', () {
      expect(subjectsClient, contains(r"'/v1/companies/$companyId/travel/read-subjects'"));
      expect(subjectsClient, contains("'GET'"));
      expect(requestsClient, contains(r"'/v1/companies/$companyId/travel/read-requests'"));
      expect(requestsClient, contains("query: {'employee_id': employeeId}"));
      expect(subjectsClient, isNot(contains('employeeId')));
      expect(requestsClient, isNot(contains('branch_id')));
      expect(requestsClient, isNot(contains('expense-claim')));
    });

    test('manager routes remain separate and unchanged by read routes', () {
      expect(request, contains("resource == 'branches'"));
      expect(request, contains('await travel.branches('));
      expect(request, contains("resource == 'requests' && id == null"));
      expect(request, contains('await travel.listEmployee('));
      expect(subjectsRoute, isNot(contains('travel.branches(')));
      expect(requestsRoute, isNot(contains('travel.listEmployee(')));
    });
  });
}
