import 'dart:io';

import 'package:test/test.dart';

String _section(String source, String start, String end) {
  final startAt = source.indexOf(start);
  expect(startAt, isNonNegative, reason: 'missing source start: $start');
  final endAt = source.indexOf(end, startAt + start.length);
  expect(endAt, greaterThan(startAt), reason: 'missing source boundary: $end');
  return source.substring(startAt, endAt);
}

String _policy(String migration, String start) => _section(
      migration,
      start,
      ';',
    );

void main() {
  final travel = File('lib/src/data/travel_requests.dart').readAsStringSync();
  final migration = File('../db/migrations/123_travel_request_scope_read.sql')
      .readAsStringSync();

  final reviewQueue = _section(
    travel,
    'Future<Map<String, dynamic>> reviewQueue({',
    'Future<Map<String, dynamic>> getRequest({',
  );
  final detail = _section(
    travel,
    'Future<Map<String, dynamic>> getRequest({',
    'Future<Map<String, dynamic>> updateDraft({',
  );
  final decide = _section(
    travel,
    'Future<Map<String, dynamic>> decide({',
    'Future<Map<String, dynamic>> amend({',
  );
  final mutation = _section(
    travel,
    'Future<Map<String, dynamic>> _requestMutation({',
    'Future<Map<String, dynamic>> _submitInTransaction(',
  );
  final sensitiveScope = _section(
    travel,
    'Future<void> _requireSensitiveScope(',
    'Future<void> _requireSensitiveEmployee(',
  );
  final requestRead = _policy(
    migration,
    'CREATE POLICY travel_request_read ON hr.travel_request FOR SELECT USING (',
  );
  final requestUpdate = _policy(
    migration,
    'CREATE POLICY travel_request_update ON hr.travel_request FOR UPDATE',
  );
  final revisionInsert = _policy(
    migration,
    'CREATE POLICY travel_revision_append ON hr.travel_request_revision FOR INSERT WITH CHECK (',
  );
  final stepInsert = _policy(
    migration,
    'CREATE POLICY travel_step_append ON hr.travel_approval_step FOR INSERT WITH CHECK (',
  );
  final decisionInsert = _policy(
    migration,
    'CREATE POLICY travel_decision_append ON hr.travel_approval_decision FOR INSERT WITH CHECK (',
  );
  final eventInsert = _policy(
    migration,
    'CREATE POLICY travel_event_append ON hr.travel_event FOR INSERT WITH CHECK (',
  );

  group('F43 manager stored-scope authorization source invariants (NOT RUN)', () {
    test('review queue checks travel review and sensitive reads at the requested stored scope', () {
      final travelScope = reviewQueue.indexOf("await _requireScope(tx, actor, company, branch, 'travel.review')");
      final sensitiveScope = reviewQueue.indexOf('await _requireSensitiveScope(tx, actor, company, branch)');
      final query = reviewQueue.indexOf('SELECT r.id::text,r.employee_id::text');
      expect(travelScope, isNonNegative);
      expect(sensitiveScope, greaterThan(travelScope));
      expect(query, greaterThan(sensitiveScope));
      expect(reviewQueue, contains('r.branch_id IS NOT DISTINCT FROM CAST(@branch AS uuid)'));
      expect(reviewQueue, contains('s.reviewer_user_id=CAST(@actor AS uuid)'));
      expect(reviewQueue, contains("r.status='pending_approval'"));
      expect(reviewQueue, contains('AND CASE WHEN r.branch_id IS NULL'));
      expect(reviewQueue, contains("hr.can_access_branch(r.company_id,r.branch_id,'employee.read_sensitive')"));
      expect(sensitiveScope, contains('CASE WHEN CAST(@branch AS uuid) IS NULL'));
      expect(sensitiveScope, contains("hr.can_access(CAST(@company AS uuid),'employee.read_sensitive')"));
      expect(sensitiveScope, contains("hr.can_access_branch(CAST(@company AS uuid),CAST(@branch AS uuid),"));
    });

    test('request detail authorizes from the locked request branch before reading children', () {
      final parent = detail.indexOf('FROM hr.travel_request WHERE company_id=CAST(@company AS uuid)');
      final rowLock = detail.indexOf('FOR SHARE', parent);
      final sensitive = detail.indexOf("request['branch_id'] as String?", rowLock);
      final revisionRead = detail.indexOf('FROM hr.travel_request_revision');
      final approvalRead = detail.indexOf('FROM hr.travel_approval_step');
      final eventRead = detail.indexOf('FROM hr.travel_event');
      expect(parent, isNonNegative);
      expect(rowLock, greaterThan(parent));
      expect(sensitive, greaterThan(rowLock));
      expect(revisionRead, greaterThan(sensitive));
      expect(approvalRead, greaterThan(sensitive));
      expect(eventRead, greaterThan(sensitive));
      expect(detail, contains('await _requireAnyScope('));
      expect(detail, contains("const ['travel.read','travel.manage','travel.review']"));
    });

    test('versioned mutations resolve and authorize the stored branch before callback writes', () {
      expect(mutation, contains("scopePermissions: [permission, 'employee.read_sensitive']"));
      expect(mutation, contains('resolveScopeBranches: (tx) async {'));
      expect(mutation, contains('SELECT employee_id::text,branch_id::text FROM hr.travel_request'));
      expect(mutation, contains("branch = rows.single[1] as String?"));
      expect(mutation, contains('await _requireSensitiveScope(tx, actor, company, branch)'));
      final sensitive = mutation.indexOf('await _requireSensitiveScope(tx, actor, company, branch)');
      final resolved = mutation.indexOf('return branches.isEmpty ? null : branches.toList()');
      final callback = mutation.indexOf('mutate: (tx) async {');
      final lockedUpdate = mutation.indexOf('FROM hr.travel_request WHERE company_id=CAST(@company AS uuid)', callback);
      expect(sensitive, isNonNegative);
      expect(resolved, greaterThan(sensitive));
      expect(callback, greaterThan(resolved));
      expect(mutation.substring(callback), contains('FOR UPDATE'));
      expect(lockedUpdate, greaterThan(callback));
      expect(decide, contains("permission: 'travel.review'"));
      expect(decide, contains("current['status'] != 'pending_approval'"));
      expect(decide, contains('current[\'version\'] != version'));
      expect(decide, contains("'travel.request.decision'"));
    });

    test('RLS keeps request read/update and decision/event inserts at stored branch scope', () {
      expect(requestRead, contains("hr.can_access_branch(company_id,branch_id,'employee.read_sensitive')"));
      expect(requestRead, contains('CASE WHEN branch_id IS NULL'));
      expect(requestRead, contains("hr.can_access(company_id,'employee.read_sensitive')"));
      expect(requestRead, contains('hr.travel_scope_access(company_id,branch_id,\'travel.read\')'));
      expect(requestRead, contains("hr.travel_scope_access(company_id,branch_id,'travel.review')"));
      expect(requestUpdate, contains("hr.can_access_branch(company_id,branch_id,'employee.read_sensitive')"));
      expect(requestUpdate, contains('CASE WHEN branch_id IS NULL'));
      expect(requestUpdate, contains("hr.can_access(company_id,'employee.read_sensitive')"));
      expect(requestUpdate, contains("hr.travel_scope_access(company_id,branch_id,'travel.manage')"));
      expect(requestUpdate, contains("hr.travel_scope_access(company_id,branch_id,'travel.review')"));
      expect(revisionInsert, contains('created_by=hr.actor_id()'));
      expect(revisionInsert, contains('r.branch_id'));
      expect(revisionInsert, contains('r.employee_id=travel_request_revision.employee_id'));
      expect(revisionInsert, contains('CASE WHEN r.branch_id IS NULL'));
      expect(revisionInsert, contains("hr.can_access(r.company_id,'employee.read_sensitive')"));
      expect(revisionInsert, contains("hr.can_access_branch(r.company_id,r.branch_id,'employee.read_sensitive')"));
      expect(revisionInsert, contains("hr.travel_scope_access(r.company_id,r.branch_id,'travel.manage')"));
      expect(stepInsert, contains('created_by=hr.actor_id()'));
      expect(stepInsert, contains('r.branch_id'));
      expect(stepInsert, contains('r.employee_id=travel_approval_step.employee_id'));
      expect(stepInsert, contains('CASE WHEN r.branch_id IS NULL'));
      expect(stepInsert, contains("hr.can_access(r.company_id,'employee.read_sensitive')"));
      expect(stepInsert, contains("hr.can_access_branch(r.company_id,r.branch_id,'employee.read_sensitive')"));
      expect(stepInsert, contains("hr.travel_scope_access(r.company_id,r.branch_id,'travel.manage')"));
      expect(decisionInsert, contains('r.branch_id'));
      expect(decisionInsert, contains('CASE WHEN r.branch_id IS NULL'));
      expect(decisionInsert, contains("hr.can_access(r.company_id,'employee.read_sensitive')"));
      expect(decisionInsert, contains("hr.can_access_branch(r.company_id,r.branch_id,'employee.read_sensitive')"));
      expect(decisionInsert, contains("hr.travel_scope_access(r.company_id,r.branch_id,'travel.review')"));
      expect(decisionInsert, contains('actor_id=hr.actor_id()'));
      expect(eventInsert, contains('r.branch_id'));
      expect(eventInsert, contains('CASE WHEN r.branch_id IS NULL'));
      expect(eventInsert, contains("hr.can_access(r.company_id,'employee.read_sensitive')"));
      expect(eventInsert, contains("hr.can_access_branch(r.company_id,r.branch_id,'employee.read_sensitive')"));
      expect(eventInsert, contains("hr.travel_scope_access(r.company_id,r.branch_id,'travel.review')"));
      expect(requestRead, isNot(contains('hr.employee')));
      expect(requestUpdate, isNot(contains('hr.employee')));
    });
  });
}
