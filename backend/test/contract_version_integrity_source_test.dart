import 'dart:io';

import 'package:test/test.dart';

String _section(String source, String start, String end) {
  final startAt = source.indexOf(start);
  expect(startAt, isNonNegative, reason: 'missing source start: $start');
  final endAt = source.indexOf(end, startAt + start.length);
  expect(endAt, greaterThan(startAt), reason: 'missing source boundary: $end');
  return source.substring(startAt, endAt);
}

void main() {
  final contracts = File('lib/src/data/employee_contracts.dart').readAsStringSync();
  final request = File('lib/src/infrastructure/employee_contract_request.dart')
      .readAsStringSync();
  final contractSchema = File('../db/migrations/015_employee_contracts.sql')
      .readAsStringSync();
  final contractHistory = File('../db/migrations/016_employee_contract_history.sql')
      .readAsStringSync();
  final renewals = File('../db/migrations/029_employee_contract_renewals.sql')
      .readAsStringSync();
  final revisions = File('../db/migrations/028_employee_contract_revisions.sql')
      .readAsStringSync();
  final approvals = File('../db/migrations/030_employee_contract_approvals.sql')
      .readAsStringSync();

  group('L01 contract version integrity source invariants (NOT RUN)', () {
    test('creating and renewing contracts starts a new, linked version history', () {
      final add = _section(
        contracts,
        'Future<Map<String, dynamic>> add({',
        'Future<Map<String, dynamic>> renew({',
      );
      final renew = _section(
        contracts,
        'Future<Map<String, dynamic>> renew({',
        'Future<Map<String, dynamic>> addRevision({',
      );

      expect(add, contains("'employee.contract.create'"));
      expect(add, contains('INSERT INTO hr.employee_contract_revision'));
      expect(add, contains("1,'original',CAST(@effective AS date),@payload,1"));
      expect(add, contains("WHERE company_id=CAST(@company AS uuid) AND id=CAST(@employee AS uuid)"));
      expect(add, contains("'employee.contract_added'"));

      expect(renew, contains("'employee.contract.renew'"));
      expect(renew, contains('AND id=CAST(@contract AS uuid) AND version=@version FOR UPDATE'));
      expect(renew, contains("previousContracts.single[0] != 'signed'"));
      expect(renew, contains('DateTime.parse(startsOn).isAfter(priorEnd)'));
      expect(renew, contains("'fixed_term'"));
      expect(renew, contains('renewal_of'));
      expect(renew, contains('INSERT INTO hr.employee_contract_revision'));
      expect(renew, contains("'employee.contract_renewed'"));
      expect(renew, isNot(contains('UPDATE hr.employee_contract SET')));
    });

    test('amendments use optimistic versions and preserve dated revision snapshots', () {
      final revise = _section(
        contracts,
        'Future<Map<String, dynamic>> addRevision({',
        'Future<Map<String, dynamic>> setStatus({',
      );
      expect(revise, contains('AND id=CAST(@contract AS uuid) AND version=@version FOR UPDATE'));
      expect(revise, contains("previousStatus == 'terminated'"));
      expect(revise, contains('DateTime.parse(effectiveOn).isBefore(DateTime.parse(startsOn))'));
      expect(revise, contains('COALESCE(MAX(revision_no),0)+1'));
      expect(revise, contains('UPDATE hr.employee_contract SET payload_ciphertext=@payload,status=@status'));
      expect(revise, contains('version=version+1'));
      expect(revise, contains('INSERT INTO hr.employee_contract_revision'));
      expect(revise, contains('CAST(@effective AS date)'));
      expect(revise, contains('summary_ciphertext'));
      expect(revise, contains('cipher.encrypt(\n        details'));
      expect(revise, contains("'employee.contract_amended'"));
      expect(revise, contains("'employee.contract_appendix_added'"));
    });

    test('renewal and revision rows retain company and employee identity', () {
      final revisionSchema = _section(
        revisions,
        'CREATE TABLE hr.employee_contract_revision (',
        'CREATE INDEX employee_contract_revision_timeline_idx',
      );
      final renewal = _section(
        contracts,
        'Future<Map<String, dynamic>> renew({',
        'Future<Map<String, dynamic>> addRevision({',
      );
      final revisionReader = _section(
        contracts,
        'Future<List<Map<String, dynamic>>> revisions({',
        'Future<Map<String, dynamic>> add({',
      );

      expect(revisionSchema, contains('company_id,employee_id,contract_id'));
      expect(revisionSchema, contains('UNIQUE(company_id,employee_id,contract_id,revision_no)'));
      expect(revisionSchema, contains('FOREIGN KEY(company_id,employee_id,contract_id)'));
      expect(revisionSchema, contains('effective_on date NOT NULL'));
      expect(revisionSchema, contains('contract_version integer NOT NULL'));
      expect(renewal, contains('WHERE company_id=CAST(@company AS uuid) AND employee_id=CAST(@employee AS uuid)'));
      expect(revisionReader, contains('WHERE company_id=CAST(@company AS uuid) AND employee_id=CAST(@employee AS uuid)'));
      expect(revisionReader, contains('AND contract_id=CAST(@contract AS uuid)'));
      expect(revisionReader, contains('ORDER BY revision_no DESC'));
    });

    test('approval is tied to the current version and cannot be self-approved', () {
      final submit = _section(
        contracts,
        'Future<Map<String, dynamic>> submitForApproval({',
        'Future<Map<String, dynamic>> decideApproval({',
      );
      final decide = _section(
        contracts,
        'Future<Map<String, dynamic>> decideApproval({',
        'Future<void> _actor(',
      );
      final sign = _section(
        contracts,
        'Future<Map<String, dynamic>> setStatus({',
        'Future<Map<String, dynamic>> submitForApproval({',
      );

      expect(submit, contains('pg_advisory_xact_lock'));
      expect(submit, contains('AND c.id=CAST(@contract AS uuid) AND c.version=@version'));
      expect(submit, contains("rows.single[0] != 'draft'"));
      expect(submit, contains("'submitted',@version"));
      expect(submit, contains("'employee.contract_submitted'"));
      expect(decide, contains("permission: 'employee.contract.approve'"));
      expect(decide, contains('pg_advisory_xact_lock'));
      expect(decide, contains("rows.single[2] != 'submitted' || rows.single[4] != version"));
      expect(decide, contains('rows.single[1] == actor || rows.single[3] == actor'));
      expect(decide, contains("'employee.contract_$decision'"));
      expect(sign, contains('approval.single[1] != version'));
      expect(sign, contains("previous == 'draft' && status == 'signed'"));
      expect(sign, contains("'employee.contract_status_changed'"));
    });

    test('API validates effective dates and exposes explicit versioned workflows', () {
      final createRoute = _section(
        request,
        "if (request.method == 'POST' && contract == null)",
        "if (request.method == 'POST' &&\n          contract != null &&\n          action == 'revisions')",
      );
      final revisionRoute = _section(
        request,
        "if (request.method == 'POST' &&\n          contract != null &&\n          action == 'revisions')",
        "if (request.method == 'POST' &&\n          contract != null &&\n          action == 'renewals')",
      );
      final renewalRoute = _section(
        request,
        "if (request.method == 'POST' &&\n          contract != null &&\n          action == 'renewals')",
        "if (request.method == 'POST' &&\n          contract != null &&\n          action == 'approvals')",
      );
      final approvalRoute = _section(
        request,
        "if (request.method == 'POST' &&\n          contract != null &&\n          action == 'approvals')",
        "if (request.method == 'PATCH' && contract != null && action == 'status')",
      );

      expect(request, contains('revisions|renewals|approvals'));
      expect(createRoute, contains("final starts = _date(body['starts_on']"));
      expect(createRoute, contains('if ((type == \'fixed_term\') != (ends != null))'));
      expect(createRoute, contains('expectedVersion(request)'));
      expect(revisionRoute, contains("final effective = _date(body['effective_on']"));
      expect(revisionRoute, contains('expectedVersion(request)'));
      expect(renewalRoute, contains("final sourceVersion = body['source_version']"));
      expect(renewalRoute, contains('startsOn: starts'));
      expect(renewalRoute, contains('endsOn: ends'));
      expect(approvalRoute, contains("if (decision == 'submit')"));
      expect(approvalRoute, contains('expectedVersion(request)'));
      expect(approvalRoute, contains("{'approve', 'reject'}"));
    });

    test('contract tables are company-scoped, access-guarded, and audited', () {
      final baseContract = _section(
        contractSchema,
        'CREATE TABLE hr.employee_contract (',
        'ALTER TABLE hr.employee_contract ENABLE ROW LEVEL SECURITY;',
      );
      final renewalSchema = _section(
        renewals,
        'ALTER TABLE hr.employee_contract',
        'ALTER TABLE hr.employee_history',
      );
      final historyPolicy = _section(
        contractHistory,
        'CREATE POLICY employee_contract_history_read',
        'CREATE POLICY employee_contract_history_append',
      );
      final approvalPolicy = _section(
        approvals,
        'ALTER TABLE hr.employee_contract_approval_event ENABLE ROW LEVEL SECURITY;',
        'CREATE POLICY employee_contract_approval_event_append',
      );
      final listing = _section(
        contracts,
        'Future<List<Map<String, dynamic>>> list({',
        'Future<List<Map<String, dynamic>>> revisions({',
      );

      expect(baseContract, contains('company_id uuid NOT NULL'));
      expect(baseContract, contains('employee_id uuid NOT NULL'));
      expect(baseContract, contains('version integer NOT NULL'));
      expect(renewalSchema, contains('ADD COLUMN renewal_of uuid'));
      expect(renewalSchema, contains('FOREIGN KEY(company_id,employee_id,renewal_of)'));
      expect(renewalSchema, contains('UNIQUE(company_id,employee_id,renewal_of)'));
      expect(historyPolicy, contains("hr.can_access(company_id,'employee.read_sensitive')"));
      expect(approvalPolicy, contains("hr.can_access(company_id,'employee.read_sensitive')"));
      expect(listing, contains("'employee.read_sensitive'"));
      expect(listing, contains('WHERE c.company_id=CAST(@company AS uuid) AND c.employee_id=CAST(@employee AS uuid)'));
      expect(listing, contains('c.version'));
      expect(listing, contains('approval_status'));
    });
  });
}
