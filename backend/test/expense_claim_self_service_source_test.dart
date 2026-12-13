import 'dart:io';

import 'package:test/test.dart';

void main() {
  final request = File('lib/src/infrastructure/expense_claim_request.dart')
      .readAsStringSync();
  final claims = File('lib/src/data/expense_claims.dart').readAsStringSync();
  final workflow = File('lib/src/data/expense_claim_workflow.dart')
      .readAsStringSync();
  final listStart = claims.indexOf('Future<Map<String, dynamic>> list(');
  final listEnd = claims.indexOf('Future<Map<String, dynamic>> detail(', listStart);
  final claimsList = claims.substring(listStart, listEnd);
  final detailEnd = claims.indexOf('Future<Map<String, dynamic>> createDraft(', listEnd);
  final claimsDetail = claims.substring(listEnd, detailEnd);
  final routeStart = request.indexOf('static final _mineRoute');
  final routeEnd = request.indexOf('static final _route', routeStart);
  final mineRoute = request.substring(routeStart, routeEnd);
  final handlerStart = request.indexOf('Future<bool> _handleMine(');
  final handlerEnd = request.indexOf('Future<bool> _handleConfiguration(', handlerStart);
  final mineHandler = request.substring(handlerStart, handlerEnd);
  final historyStart = workflow.indexOf('Future<Map<String,dynamic>> reviewHistory(');
  final historyEnd = workflow.indexOf('Future<Map<String,bool>> capabilities(', historyStart);
  final reviewHistory = workflow.substring(historyStart, historyEnd);
  final detailAccessStart = workflow.indexOf('Future<void> _requireDetailEmployeeAccess(');
  final detailAccessEnd = workflow.indexOf('Future<Map<String,dynamic>> _lockIdentityScope(', detailAccessStart);
  final detailAccess = workflow.substring(detailAccessStart, detailAccessEnd);

  group('F42 identity-bound self-service source invariants (NOT RUN)', () {
    test('mine route contains no employee or branch selector', () {
      expect(
        mineRoute,
        contains(r"'^/v1/companies/($directoryUuid)/my-expense-claims'"),
      );
      expect(mineRoute, contains(r'($directoryUuid)(?:/(revisions|withdraw|submit|resubmit|corrections))?'));
      expect(mineRoute, isNot(contains('branch_id')));
      expect(mineRoute, isNot(contains('employee')));
    });

    test('handler derives its employee from the authenticated company binding', () {
      expect(mineHandler, contains('claims.identitySubject(actor: actor, company: company)'));
      expect(claims, contains('hr.lock_employee_identity_scope(CAST(@company AS uuid))'));
      expect(mineHandler, contains('selfService: true'));
      expect(mineHandler, isNot(contains("body['employee_id']")));
      expect(mineHandler, isNot(contains("body['branch_id']")));
    });

    test('self actions reuse the existing payload and version contracts', () {
      expect(mineHandler, contains('_revisionInput(request)'));
      expect(mineHandler, contains('await _emptyObject(request)'));
      expect(mineHandler, contains('expectedVersion(request)'));
      expect(mineHandler, contains('operationId(request)'));
      expect(mineHandler, isNot(contains("action == 'review'")));
    });

    test('subject is rechecked before self reads and mutations with existing scopes', () {
      expect(claims, contains('if (selfService) await _lockIdentityScope(tx, company, employee)'));
      expect(claims, contains("'expense.claim.submit', 'employee.read_sensitive'"));
      expect(claims, contains('_resolveSelfScope(tx, company, employee)'));
      expect(workflow, contains('if(selfService) await _lockIdentityScope(tx,company,employee)'));
      expect(workflow, contains("scopePermissions:[permission,'employee.read_sensitive']"));
    });

    test('same-transaction helper pins the active binding and employee scope', () {
      expect(claims, contains('FROM hr.lock_employee_identity_scope(CAST(@company AS uuid))'));
      expect(workflow, contains('FROM hr.lock_employee_identity_scope(CAST(@company AS uuid))'));
      expect(claims, contains('final scope = await _lockIdentityScope(tx, company, employee)'));
      expect(workflow, contains('final scope=await _lockIdentityScope(tx,company,employee)'));
    });

    test('review history rechecks current scoped access in its locked transaction', () {
      expect(reviewHistory, contains('if(selfService) await _lockIdentityScope(tx,company,employee)'));
      expect(reviewHistory, contains('if(selfService) await _requireDetailEmployeeAccess(tx,company,employee)'));
      expect(detailAccess, contains("'expense.claim.read'"));
      expect(detailAccess, contains("'expense.claim.submit'"));
      expect(detailAccess, contains("'expense.claim.review'"));
      expect(detailAccess, contains('hr.expense_claim_employee_access'));
    });

    test('self list returns the locked employee version without identity selectors', () {
      expect(claimsList, contains("final selfScope = selfService"));
      expect(claimsList, contains("if (selfScope != null) 'employee_version': selfScope['employee_version']"));
      expect(claimsList, contains("if (!selfService) 'branch_id_at_submission'"));
      expect(claimsList, contains("if (!selfService) 'submitted_by'"));
    });

    test('self detail and history omit other actor and scope identifiers', () {
      expect(claimsDetail, contains("if (!selfService) 'created_by'"));
      expect(claimsDetail, contains("if (!selfService) 'actor_id'"));
      expect(claimsDetail, contains("claimHeader.remove('branch_id_at_submission')"));
      expect(claimsDetail, contains("claimHeader.remove('submitted_by')"));
      expect(claimsDetail, contains("if (selfService) '_self_is_creator': isCreator"));
      expect(mineHandler, contains("result.remove('_self_is_creator')"));
      expect(mineHandler, contains('jsonReply(request.response, 200, result)'));
      expect(reviewHistory, contains("if(!selfService) 'reviewer_user_id'"));
      expect(reviewHistory, contains("if(!selfService) 'actor_id'"));
      expect(reviewHistory, contains("if(!selfService) 'submitted_by'"));
      expect(reviewHistory, contains("if(!selfService) 'policy_id'"));
      expect(reviewHistory, contains("if(!selfService) 'job_title_id'"));
    });

    test('manager employee-scoped route remains present', () {
      expect(
        request,
        contains(r"'^/v1/companies/($directoryUuid)/employees/($directoryUuid)'"),
      );
      expect(request, contains("if (mineRouteMatch != null)"));
    });
  });
}
