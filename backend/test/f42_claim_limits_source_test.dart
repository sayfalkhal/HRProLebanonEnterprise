import 'dart:io';

import 'package:test/test.dart';

String _section(String source, String start, String end) {
  final startAt = source.indexOf(start);
  expect(startAt, greaterThanOrEqualTo(0), reason: 'missing source marker: $start');
  final endAt = source.indexOf(end, startAt + start.length);
  expect(endAt, greaterThan(startAt), reason: 'missing source marker: $end');
  return source.substring(startAt, endAt);
}

String _advisoryLock(String source) {
  final start = source.indexOf('PERFORM pg_advisory_xact_lock(');
  expect(start, greaterThanOrEqualTo(0), reason: 'missing scope advisory lock');
  final end = source.indexOf(';', start);
  expect(end, greaterThan(start), reason: 'unterminated scope advisory lock');
  return source.substring(start, end).replaceAll(RegExp(r'\s+'), '');
}

String _canonicalLock(String lock) => lock
    .replaceAll('NEW.company_id', 'COMPANY')
    .replaceAll('p_company', 'COMPANY')
    .replaceAll('NEW.branch_id', 'BRANCH')
    .replaceAll('p_branch', 'BRANCH')
    .replaceAll('NEW.category_id', 'CATEGORY')
    .replaceAll('rule_category', 'CATEGORY')
    .replaceAll('claim_category', 'CATEGORY')
    .replaceAll('category_id', 'CATEGORY')
    .replaceAll('NEW.currency', 'CURRENCY')
    .replaceAll('rule_currency', 'CURRENCY')
    .replaceAll('claim_currency', 'CURRENCY')
    .replaceAll('currency_code', 'CURRENCY');

void main() {
  final migration = File('../db/migrations/124_expense_claim_limits.sql')
      .readAsStringSync();
  final request = File('lib/src/infrastructure/expense_claim_request.dart')
      .readAsStringSync();
  final limits = File('lib/src/data/expense_claim_limits.dart').readAsStringSync();
  final limitsPage = File('../desktop/lib/presentation/expense_claim_limits_page.dart')
      .readAsStringSync();
  final claimView = File('../desktop/lib/presentation/employee_expense_claims.dart')
      .readAsStringSync();
  final claimWidgetTest = File('../desktop/test/employee_expense_claims_widget_test.dart')
      .readAsStringSync();
  final workflow = File('lib/src/data/expense_claim_workflow.dart')
      .readAsStringSync();
  final claims = File('lib/src/data/expense_claims.dart').readAsStringSync();
  final hostGrants = File('../deploy/host/grant-runtime-role.sql')
      .readAsStringSync();
  final devDb = File('../tools/start-dev-db.ps1').readAsStringSync();

  group('F42 configurable per-claim limit source invariants', () {
    test('configuration route is exact-scope and rejects duplicate query scope', () {
      expect(request, contains('expense-claim-limits'));
      expect(request, contains('final query=request.uri.queryParametersAll'));
      expect(request, contains("query.keys.any((key)=>key!='branch_id')"));
      expect(request, contains("(query['branch_id']?.length ?? 0)>1"));
      expect(request, contains('final branch=_nullableUuid(query[\'branch_id\']?.first)'));
      expect(request, contains("'expense-claim-limits'=>await limits.list(actor:actor,company:company,branch:branch)"));
      expect(request, contains("'expense-claim-limits'=>await _createLimit(actor,company,branch,operation,body)"));
      expect(request, contains("'expense-claim-limits'=>await _updateLimit(actor,company,branch,id,version,operation,body)"));
    });

    test('create and update accept only the frozen scope and limit DTO fields', () {
      final create = _section(request, 'Future<Map<String,dynamic>> _createLimit(',
          'Future<Map<String,dynamic>> _updateLimit(');
      final update = _section(request, 'Future<Map<String,dynamic>> _updateLimit(',
          'Future<({');
      expect(create, contains("_exactKeys(body,{'branch_id','category_id','currency','job_title_id','effective_from'"));
      expect(create, contains("if(_nullableUuid(body['branch_id'])!=branch)"));
      expect(create, contains("_limitKind(body['limit_kind'])"));
      expect(create, contains("_configuredCurrency(body['currency'])"));
      expect(create, contains("_nullableUuid(body['job_title_id'])"));
      expect(update, contains("_exactKeys(body,{'branch_id','effective_from','effective_to','limit_kind','maximum_amount','active'})"));
      expect(update, contains("if(_nullableUuid(body['branch_id'])!=branch)"));
      expect(update, contains('version:version'));
      expect(request, contains("{'maximum','unlimited'}"));
      expect(request, contains("if(kind=='unlimited')"));
      expect(request, contains("if(value!=null) throw const FormatException('Unlimited policy has no amount')"));
      expect(request, contains(r"RegExp(r'^(?:0|[1-9][0-9]*)(?:\.[0-9]+)?$')"));
    });

    test('claim and limit dates reject year zero at request and UI boundaries', () {
      final incurredDate = _section(
        request,
        'String _date(Object? value) {',
        'String _amount(Object? value) {',
      );
      final configuredDate = _section(
        request,
        'String _configDate(Object? value) {',
        'String? _nullableConfigDate(',
      );
      expect(incurredDate, contains('int.parse(value.substring(0, 4)) < 1'));
      expect(configuredDate, contains('int.parse(value.substring(0, 4)) < 1'));
      expect(
        File('../desktop/lib/presentation/expense_claim_limits_page.dart')
            .readAsStringSync(),
        contains('parsed.year > 0'),
      );
    });

    test('limits page discards old scope data and rejects stale loads', () {
      final scopeUpdate = _section(
        limitsPage,
        'void didUpdateWidget(',
        'Future<String> _token() async {',
      );
      final load = _section(
        limitsPage,
        'Future<void> _load() async {',
        'String _failure(Object error) {',
      );
      expect(scopeUpdate, contains('oldWidget.company.id != widget.company.id'));
      expect(scopeUpdate, contains('oldWidget.branchId != widget.branchId'));
      expect(scopeUpdate, contains('_scopeGeneration++'));
      expect(scopeUpdate, contains('_pendingOperations.clear()'));
      expect(scopeUpdate, contains('_load()'));
      expect(load, contains('_snapshot = null'));
      expect(load, contains('_error = null'));
      expect(load, contains('generation != _generation'));
    });

    test('employee claim view clears identity data and guards late responses', () {
      final scopeUpdate = _section(
        claimView,
        'void didUpdateWidget(',
        'Future<String> _token() async {',
      );
      final loadList = _section(
        claimView,
        'Future<void> _loadList(',
        'Future<void> _retrySelected() async {',
      );
      final loadDetail = _section(
        claimView,
        'Future<void> _loadDetail(',
        'Future<void> _loadActiveChoicesForClaim(',
      );
      expect(scopeUpdate, contains('oldWidget.company.id != widget.company.id'));
      expect(scopeUpdate, contains('oldWidget.employee.id != widget.employee.id'));
      expect(scopeUpdate, contains('oldWidget.directory != widget.directory'));
      expect(scopeUpdate, contains('++_scopeGeneration'));
      expect(scopeUpdate, contains('_pendingOperations.clear()'));
      expect(scopeUpdate, contains('_directory = ('));
      expect(scopeUpdate, contains('_detail = null'));
      expect(scopeUpdate, contains('_selectedClaimId = null'));
      expect(scopeUpdate, contains('await navigator.maybePop()'));
      expect(scopeUpdate, contains('await Future<void>.delayed(Duration.zero)'));
      expect(claimView, contains('if (!_isCurrentScope(scopeGeneration))'));
      expect(claimView, contains('Navigator.pop(dialogContext)'));
      expect(loadList, contains('_isCurrentScope(scopeGeneration)'));
      expect(loadDetail, contains('_isCurrentScope(scopeGeneration)'));
      expect(claimWidgetTest, contains('switching employee scope clears old claim details'));
    });

    test('limits scope changes remove active dialogs from the old scope', () {
      final scopeUpdate = _section(
        limitsPage,
        'void didUpdateWidget(',
        'Future<String> _token() async {',
      );
      final showDialog = _section(
        limitsPage,
        'Future<T?> _showScopeDialog<T>(',
        'Future<void> _load() async {',
      );
      expect(scopeUpdate, contains('_scopeDialogRoutes.entries.toList()'));
      expect(scopeUpdate, contains('_scopeDialogRoutes.clear()'));
      expect(scopeUpdate, contains('entry.value.removeRoute(entry.key)'));
      expect(showDialog, contains('_scopeDialogRoutes[route] = navigator'));
      expect(showDialog, contains('navigator.push<T>(route)'));
    });

    test('configuration storage uses exact scope, stable role IDs, versioning and audit receipts', () {
      expect(limits, contains("permission: 'expense.claim.configure'"));
      expect(limits, contains("scopePermissions: const ['expense.claim.configure']"));
      expect(limits, contains("scopeBranches: branch == null ? null : [branch]"));
      expect(limits, contains('branch_id IS NOT DISTINCT FROM CAST(@branch AS uuid)'));
      expect(limits, contains('job_title_id::text'));
      expect(limits, contains('final rows = await tx.execute(Sql.named'));
      expect(limits, contains("'expense.claim.limit.create'"));
      expect(limits, contains("'expense.claim.limit.update'"));
      expect(limits, contains('_event(tx, actor: actor'));
      expect(limits, contains("'limit_policy'"));
      expect(limits, contains('hr.expense_claim_config_access(CAST(@company AS uuid),CAST(@branch AS uuid))'));
      expect(limits, contains('FROM hr.update_expense_claim_limit_policy('));
    });

    test('policy validation binds category, currency and fixed job title to the same scope', () {
      final guard = _section(migration,
          'CREATE FUNCTION hr.guard_expense_claim_limit_policy()',
          'CREATE FUNCTION hr.update_expense_claim_limit_policy(');
      expect(guard, contains('hr.expense_claim_config_access(NEW.company_id,NEW.branch_id)'));
      expect(guard, contains('category_branch IS DISTINCT FROM NEW.branch_id'));
      expect(guard, contains('currency_branch IS DISTINCT FROM NEW.branch_id'));
      expect(guard, contains('FROM hr.job_title'));
      expect(guard, contains('title_archived IS NOT NULL'));
      expect(guard, contains('p.branch_id IS NOT DISTINCT FROM NEW.branch_id'));
      expect(guard, contains('p.category_id=NEW.category_id AND p.currency=NEW.currency'));
      expect(guard, contains('p.job_title_id IS NOT DISTINCT FROM NEW.job_title_id'));
      expect(guard, contains("daterange(p.effective_from,p.effective_to,'[]')"));
      expect(guard, contains("RAISE EXCEPTION 'overlapping expense limit policy windows'"));
    });

    test('job title rule wins only in identical scope/category/currency, then general rule', () {
      final resolver = _section(migration,
          'CREATE FUNCTION hr.resolve_expense_claim_limit()',
          '-- Use one lock order for config edits and submissions: scope key first');
      final titleLookup = resolver.substring(
        resolver.indexOf('IF current_job_title IS NOT NULL THEN'),
        resolver.indexOf('IF selected_count=0 OR current_job_title IS NULL THEN'),
      );
      final generalLookup = resolver.substring(
        resolver.indexOf('IF selected_count=0 OR current_job_title IS NULL THEN'),
        resolver.indexOf('IF selected_count=0 THEN'),
      );
      expect(titleLookup, contains('p.job_title_id=current_job_title'));
      expect(titleLookup, contains('p.branch_id IS NOT DISTINCT FROM NEW.branch_id'));
      expect(titleLookup, contains('p.category_id=claim_category AND p.currency=claim_currency'));
      expect(titleLookup, contains('IF selected_count>1 THEN'));
      expect(titleLookup, contains("match_kind:='job_title'"));
      expect(generalLookup, contains('p.job_title_id IS NULL'));
      expect(generalLookup, contains('p.branch_id IS NOT DISTINCT FROM NEW.branch_id'));
      expect(generalLookup, contains('p.category_id=claim_category AND p.currency=claim_currency'));
      expect(generalLookup, contains('IF selected_count>1 THEN'));
      expect(generalLookup, contains("match_kind:='general'"));
      expect(resolver, contains("RAISE EXCEPTION 'ambiguous employee-role expense limit' USING ERRCODE='P0415'"));
      expect(resolver, contains("RAISE EXCEPTION 'ambiguous general expense limit' USING ERRCODE='P0415'"));
      expect(resolver, contains("NEW.limit_match_kind:=match_kind"));
    });

    test('maximum uses decimal numeric comparison, allows equality, and distinguishes unlimited from missing', () {
      final resolver = _section(migration,
          'CREATE FUNCTION hr.resolve_expense_claim_limit()',
          '-- Use one lock order for config edits and submissions: scope key first');
      expect(resolver, contains("IF selected_policy.limit_kind='maximum' AND claim_amount>selected_policy.maximum_amount THEN"));
      expect(resolver, contains('RAISE EXCEPTION \'expense claim exceeds configured maximum\' USING ERRCODE=\'P0413\''));
      expect(migration, contains('claim_amount numeric;'));
      expect(migration, contains('maximum_amount numeric'));
      expect(migration, contains("limit_kind IN ('maximum','unlimited')"));
      expect(resolver, contains("IF selected_count=0 THEN\n    RAISE EXCEPTION 'expense claim limit configuration required' USING ERRCODE='P0414'"));
      expect(request, contains("{'maximum','unlimited'}"));
      expect(request, contains("if(kind=='unlimited')"));
      expect(migration, contains("limit_kind='unlimited' AND maximum_amount IS NULL"));
    });

    test('only submit and resubmit create a limit snapshot; draft save does not', () {
      final submit = _section(workflow, 'Future<Map<String,dynamic>> submit(',
          'Future<Map<String,dynamic>> resubmit(');
      final resubmit = _section(workflow, 'Future<Map<String,dynamic>> resubmit(',
          'Future<Map<String,dynamic>> review(');
      final createDraft = _section(claims, 'Future<Map<String, dynamic>> createDraft(',
          'Future<Map<String, dynamic>> reviseDraft(');
      expect(submit, contains('await _openCycle('));
      expect(resubmit, contains('await _openCycle('));
      expect(createDraft, isNot(contains('_openCycle(')));
      expect(submit, contains("row['status']!='draft'"));
      expect(resubmit, contains("row['status']!='rejected'"));
      expect(submit, contains("event:'submitted'"));
      expect(resubmit, contains("event:'resubmitted'"));
    });

    test('submission locks exact claim and uses the same scope key as configuration', () {
      final opener = _section(migration,
          'CREATE OR REPLACE FUNCTION hr.open_expense_claim_review_cycle(',
          'CREATE FUNCTION hr.guard_expense_claim_review_cycle_limit_snapshot()');
      final resolver = _section(migration,
          'CREATE FUNCTION hr.resolve_expense_claim_limit()',
          '-- Use one lock order for config edits and submissions: scope key first');
      final configGuard = _section(migration,
          'CREATE FUNCTION hr.guard_expense_claim_limit_policy()',
          'CREATE FUNCTION hr.update_expense_claim_limit_policy(');
      final updateFunction = _section(migration,
          'CREATE FUNCTION hr.update_expense_claim_limit_policy(',
          'REVOKE ALL ON FUNCTION hr.update_expense_claim_limit_policy(');
      expect(opener, contains('FOR UPDATE'));
      expect(opener, contains('claim_row.branch_id_at_submission IS DISTINCT FROM p_branch'));
      expect(opener, contains('pg_advisory_xact_lock'));
      expect(resolver, contains('pg_advisory_xact_lock'));
      expect(configGuard, contains('pg_advisory_xact_lock'));
      expect(opener, contains('hr.expense_claim_review_policy'));
      expect(opener, contains('FOR UPDATE OF p,cat,cur'));
      expect(resolver, contains('FROM hr.employee_job_title_assignment'));
      expect(resolver, contains('FOR UPDATE'));
      expect(migration, contains('expense_claim_review_cycle_limit_guard'));

      final configLock = _canonicalLock(_advisoryLock(configGuard));
      expect(configLock,
          contains("concat_ws('|',COMPANY::text,COALESCE(BRANCH::text,'<company>'),CATEGORY::text,CURRENCY),124)"));
      expect(_canonicalLock(_advisoryLock(updateFunction)), configLock);
      expect(_canonicalLock(_advisoryLock(resolver)), configLock);
      expect(_canonicalLock(_advisoryLock(opener)), configLock);
      expect(configGuard.indexOf('PERFORM pg_advisory_xact_lock('),
          lessThan(configGuard.indexOf('SELECT branch_id INTO category_branch')));
      expect(updateFunction.indexOf('PERFORM pg_advisory_xact_lock('),
          lessThan(updateFunction.indexOf('RETURN QUERY UPDATE')));
      expect(opener.indexOf('PERFORM pg_advisory_xact_lock('),
          lessThan(opener.indexOf('SELECT p.id,p.version,p.reviewer_user_ids')));
      expect(opener.indexOf('PERFORM pg_advisory_xact_lock('),
          lessThan(opener.indexOf('INSERT INTO hr.expense_claim_review_cycle(')));
      expect(resolver.indexOf('PERFORM pg_advisory_xact_lock('),
          lessThan(resolver.indexOf('SELECT count(*) INTO selected_count')));
    });

    test('cycle limit snapshot is immutable and retains rule/version/match basis', () {
      final snapshot = _section(migration,
          'CREATE FUNCTION hr.guard_expense_claim_review_cycle_limit_snapshot()',
          'ALTER TABLE hr.expense_claim_limit_policy ENABLE ROW LEVEL SECURITY;');
      for (final field in [
        'limit_policy_id',
        'limit_policy_version',
        'limit_kind',
        'limit_amount',
        'limit_match_kind',
        'limit_job_title_id',
        'limit_effective_on',
      ]) {
        expect(snapshot, contains('NEW.$field IS DISTINCT FROM OLD.$field'));
      }
      expect(snapshot, contains("RAISE EXCEPTION 'expense claim limit snapshot is immutable'"));
      expect(migration, contains('BEFORE UPDATE ON hr.expense_claim_review_cycle'));
      expect(workflow, contains("'limit':c[6]==null ? null"));
      expect(workflow, contains("'version':c[7],'kind':c[8],'amount':c[9]"));
      expect(workflow, contains("'match_kind':c[10],'job_title_id':c[11],'effective_on':c[12]"));
    });

    test('idempotency and optimistic versioning cover configuration and claim submission', () {
      expect(limits, contains('operations.apply('));
      expect(limits, contains("canonicalInput: jsonEncode(["));
      expect(limits, contains("'expense.claim.limit.create'"));
      expect(limits, contains("'expense.claim.limit.update'"));
      expect(request, contains('final version=expectedVersion(request)'));
      expect(workflow, contains('operations.apply(actor:actor,company:company,operation:operation'));
      expect(workflow, contains('scopePermissions:[permission,\'employee.read_sensitive\']'));
      expect(workflow, contains('canonicalInput:jsonEncode(canonical)'));
      expect(workflow, contains('FOR UPDATE'));
      expect(workflow, contains("if(row['version']!=version) throw const OperationConflict()"));
      expect(migration, contains('version=p.version+1'));
      expect(migration, contains('WHERE p.version=p_version'));
    });

    test('RLS and host/development grants remain least privilege', () {
      final updateFunction = _section(migration,
          'CREATE FUNCTION hr.update_expense_claim_limit_policy(',
          'REVOKE ALL ON FUNCTION hr.update_expense_claim_limit_policy(');
      final policyGuard = _section(migration,
          'CREATE FUNCTION hr.guard_expense_claim_limit_policy()',
          'CREATE FUNCTION hr.update_expense_claim_limit_policy(');
      expect(updateFunction, contains('LANGUAGE plpgsql SECURITY DEFINER'));
      expect(updateFunction, contains('hr.actor_id() IS NULL OR NOT hr.expense_claim_config_access(p_company,p_branch)'));
      expect(updateFunction, contains('p.company_id=p_company AND p.id=p_id'));
      expect(updateFunction, contains('p.branch_id IS NOT DISTINCT FROM p_branch AND p.version=p_version'));
      expect(updateFunction, contains('version=p.version+1'));
      expect(policyGuard, contains('NEW.version IS DISTINCT FROM OLD.version+1'));
      expect(policyGuard, contains('NEW.company_id IS DISTINCT FROM OLD.company_id'));
      expect(policyGuard, contains('NEW.id IS DISTINCT FROM OLD.id'));
      expect(policyGuard, contains('NEW.branch_id IS DISTINCT FROM OLD.branch_id'));
      expect(migration, contains('CREATE POLICY expense_claim_limit_policy_read'));
      expect(migration, contains('CREATE POLICY expense_claim_limit_policy_insert'));
      expect(migration, contains('CREATE POLICY expense_claim_limit_policy_update'));
      expect(migration, contains('hr.expense_claim_config_access(company_id,branch_id)'));
      expect(migration, contains('REVOKE UPDATE,DELETE ON hr.expense_claim_limit_policy FROM PUBLIC'));
      expect(migration, contains('GRANT SELECT,INSERT ON hr.expense_claim_limit_policy TO hrpro_api'));
      expect(migration, contains('REVOKE UPDATE,DELETE ON hr.expense_claim_limit_policy FROM hrpro_api'));
      expect(migration, contains('GRANT SELECT,INSERT ON hr.expense_claim_limit_policy TO hr_dev_api'));
      expect(migration, contains('REVOKE UPDATE,DELETE ON hr.expense_claim_limit_policy FROM hr_dev_api'));
      expect(hostGrants, contains('expense_claim_limit_policy'));
      expect(hostGrants, contains('GRANT EXECUTE ON FUNCTION hr.update_expense_claim_limit_policy('));
      expect(hostGrants, isNot(contains('GRANT UPDATE(effective_from')),
          reason: 'runtime role must use the versioned update function');
      expect(devDb, contains('expense_claim_limit_policy'));
      expect(devDb, contains('GRANT EXECUTE ON FUNCTION hr.update_expense_claim_limit_policy('));
      expect(devDb, isNot(contains('GRANT UPDATE(effective_from')),
          reason: 'development role must use the versioned update function');
    });
  });
}
