import 'dart:io';

import 'package:test/test.dart';

String _section(String source, String start, String end) {
  final first = source.indexOf(start);
  expect(first, isNonNegative, reason: 'missing source start: $start');
  final last = source.indexOf(end, first + start.length);
  expect(last, greaterThan(first), reason: 'missing source boundary: $end');
  return source.substring(first, last);
}

void main() {
  final migration = File(
    '../db/migrations/174_employee_exit_interviews.sql',
  ).readAsStringSync();
  final request = File(
    'lib/src/infrastructure/employee_exit_interviews_request.dart',
  ).readAsStringSync();
  final data = File('lib/src/data/employee_exit_interviews.dart')
      .readAsStringSync();

  group('T097 F19 exit-interview source contracts (NOT RUN)', () {
    test('confidentiality contract is explicit and has no default policy', () {
      final contract = _section(
        migration,
        'CREATE TABLE hr.employee_exit_interview_confidentiality_contract',
        'CREATE TABLE hr.employee_exit_interview_version',
      );
      final approved = _section(
        migration,
        'CREATE FUNCTION hr.employee_exit_interview_contract_is_approved(',
        'REVOKE ALL ON FUNCTION hr.employee_exit_interview_contract_is_approved',
      );

      expect(contract, contains('contract_reference text NOT NULL'));
      expect(contract, contains('contract_version text NOT NULL'));
      expect(contract, contains("read_permission='employee.exit_interview.read'"));
      expect(contract, contains("write_permission='employee.exit_interview.write'"));
      expect(contract, contains("approve_permission='employee.exit_interview.approve'"));
      expect(contract, contains('approved_by uuid NOT NULL'));
      expect(contract, contains('approved_at timestamptz NOT NULL'));
      expect(contract, contains('ENABLE ROW LEVEL SECURITY'));
      expect(contract, contains('CREATE POLICY employee_exit_interview_contract_read'));
      expect(contract, contains('REVOKE INSERT,UPDATE,DELETE'));

      expect(approved, contains('p_company_id IS NOT NULL AND EXISTS'));
      expect(approved, contains('c.company_id=p_company_id'));
      expect(approved, contains('c.branch_id IS NOT DISTINCT FROM p_branch_id'));
      expect(approved, contains('c.approved_by IS NOT NULL'));
      expect(approved, contains('c.approved_at IS NOT NULL'));
      expect(approved, contains('length(trim(c.contract_reference))>0'));
      expect(approved, contains('length(trim(c.contract_version))>0'));
      expect(approved, isNot(contains('COALESCE')));
      expect(approved, isNot(contains('DEFAULT')));
    });

    test('snapshots are tenant and exact-branch scoped with sensitive permission', () {
      final table = _section(
        migration,
        'CREATE TABLE hr.employee_exit_interview_version',
        'CREATE FUNCTION hr.guard_employee_exit_interview_version()',
      );
      final readPolicy = _section(
        migration,
        'CREATE POLICY employee_exit_interview_version_read',
        'CREATE POLICY employee_exit_interview_version_append',
      );
      final appendPolicy = _section(
        migration,
        'CREATE POLICY employee_exit_interview_version_append',
        'CREATE FUNCTION hr.guard_employee_exit_interview_version()',
      );

      expect(table, contains('PRIMARY KEY(company_id,interview_id,version)'));
      expect(table, contains('company_id uuid NOT NULL'));
      expect(table, contains('branch_id uuid'));
      expect(table, contains('employee_id uuid NOT NULL'));
      expect(table, contains('answers_ciphertext bytea NOT NULL'));
      expect(table, contains("status IN ('draft','submitted','approved','rejected')"));
      expect(table, contains('ENABLE ROW LEVEL SECURITY'));
      expect(readPolicy, contains('employee_exit_interview_contract_is_approved(company_id,branch_id)'));
      expect(readPolicy, contains('e.branch_id IS NOT DISTINCT FROM employee_exit_interview_version.branch_id'));
      expect(readPolicy, contains("'employee.exit_interview.read'"));
      expect(readPolicy, contains("'employee.read_sensitive'"));
      expect(appendPolicy, contains('employee_exit_interview_contract_is_approved(company_id,branch_id)'));
      expect(appendPolicy, contains('e.branch_id IS NOT DISTINCT FROM employee_exit_interview_version.branch_id'));
      expect(appendPolicy, contains("'employee.read_sensitive'"));
      expect(appendPolicy, contains("'employee.exit_interview.approve'"));
      expect(appendPolicy, contains("'employee.exit_interview.write'"));
      expect(migration, isNot(contains('GRANT employee.exit_interview.')));
    });

    test('version trigger enforces retries, transitions, and distinct approver', () {
      final table = _section(
        migration,
        'CREATE TABLE hr.employee_exit_interview_version',
        'CREATE FUNCTION hr.guard_employee_exit_interview_version()',
      );
      final guard = _section(
        migration,
        'CREATE FUNCTION hr.guard_employee_exit_interview_version()',
        'REVOKE ALL ON FUNCTION hr.guard_employee_exit_interview_version()',
      );
      expect(table, contains('UNIQUE(company_id,created_by,operation_id)'));
      expect(guard, contains('employee_branch IS DISTINCT FROM NEW.branch_id'));
      expect(guard, contains('NEW.version<>previous_version+1'));
      expect(guard, contains("NEW.status<>'draft'"));
      expect(guard, contains("previous_status='draft' AND NEW.status IN ('draft','submitted')"));
      expect(guard, contains("previous_status='submitted' AND NEW.status IN ('approved','rejected')"));
      expect(guard, contains('NEW.created_by IS NOT DISTINCT FROM previous_actor'));
      expect(guard, contains('independent exit interview approval required'));
      expect(guard, contains("'employee.exit_interview.approve'"));
      expect(guard, contains("'employee.exit_interview.write'"));
    });

    test('version rows are append only and database grants cannot rewrite them', () {
      final immutable = _section(
        migration,
        'CREATE FUNCTION hr.prevent_employee_exit_interview_version_mutation()',
        'DO $$',
      );
      final grants = migration.substring(migration.indexOf('DO $$'));
      expect(immutable, contains('BEFORE UPDATE OR DELETE'));
      expect(immutable, contains('REVOKE UPDATE,DELETE ON hr.employee_exit_interview_version FROM PUBLIC'));
      expect(grants, contains('REVOKE UPDATE,DELETE ON hr.employee_exit_interview_version FROM hrpro_api'));
      expect(grants, contains('REVOKE UPDATE,DELETE ON hr.employee_exit_interview_version FROM hr_dev_api'));
    });

    test('route is exact, versioned, and returns only generic denial responses', () {
      final handler = _section(
        request,
        'Future<bool> handle(HttpRequest request) async {',
        'int _initialVersion(HttpRequest request)',
      );
      expect(request, contains(r"exit-interviews(?:/($directoryUuid)/versions)?\$"));
      expect(handler, contains('match.end != request.uri.path.length'));
      expect(handler, contains("request.method == 'GET' && interview == null"));
      expect(handler, contains("request.method == 'POST' && interview == null"));
      expect(handler, contains("request.method == 'POST' && interview != null"));
      expect(handler, contains('_initialVersion(request)'));
      expect(handler, contains('_expectedVersion(request)'));
      expect(handler, contains("'error': 'unauthorized'"));
      expect(handler, contains("'error': 'forbidden'"));
      expect(handler, contains("'error': 'exit_interview_conflict'"));
      expect(handler, contains("'error': 'invalid_employee_exit_interview'"));
      expect(handler, isNot(contains("'answers':")));
      expect(handler, isNot(contains('answers_ciphertext')));
      expect(handler, contains('request.uri.hasQuery'));
      expect(handler, contains("'method_not_allowed'"));
    });

    test('request accepts opaque answers only and requires versioned idempotency', () {
      final create = _section(
        request,
        "if (request.method == 'POST' && interview == null)",
        "if (request.method == 'POST' && interview != null)",
      );
      final revise = _section(
        request,
        "if (request.method == 'POST' && interview != null)",
        '} on FormatException',
      );
      final initialVersion = _section(
        request,
        'int _initialVersion(HttpRequest request)',
        'int _expectedVersion(HttpRequest request)',
      );
      final expectedVersion = _section(
        request,
        'int _expectedVersion(HttpRequest request)',
        'Map<String, dynamic> _answers(',
      );
      expect(create, contains("body.length != 1"));
      expect(create, contains("body['answers'] is! Map<String, dynamic>"));
      expect(create, contains('operationId(request)'));
      expect(create, contains('_initialVersion(request)'));
      expect(revise, contains("_actions.contains(action)"));
      expect(revise, contains('writesAnswers != body.containsKey(\'answers\')'));
      expect(revise, contains('operationId(request)'));
      expect(revise, contains('_expectedVersion(request)'));
      expect(initialVersion, contains("request.headers.value('if-match') != '0'"));
      expect(expectedVersion, contains("request.headers.value('if-match')"));
      expect(request, contains('_answersLimitBytes = 16 * 1024'));
      expect(request, contains('encoded.length > _answersLimitBytes'));
      expect(request, isNot(contains('score')));
      expect(request, isNot(contains('rating')));
      expect(request, isNot(contains('retention_days')));
      expect(request, isNot(contains('expires_at')));
    });

    test('data gate denies before any answer decryption and binds employee branch', () {
      final list = _section(
        data,
        'Future<Map<String, dynamic>> list({',
        'Future<Map<String, dynamic>> create({',
      );
      final branchLookup = _section(
        data,
        'Future<String?> _employeeBranch(',
        'Future<void> _requireContractAndPermission(',
      );
      final gate = _section(
        data,
        'Future<void> _requireContractAndPermission(',
        'Future<void> _assertEmployeeContract(',
      );
      expect(list, contains('_employeeBranch('));
      expect(list, contains('_requireContractAndPermission('));
      expect(list, contains('v.company_id=CAST(@company AS uuid)'));
      expect(list, contains('v.employee_id=CAST(@employee AS uuid)'));
      expect(list, contains('v.branch_id IS NOT DISTINCT FROM CAST(@branch AS uuid)'));
      expect(list.indexOf('_requireContractAndPermission('), lessThan(list.indexOf('_decryptAnswers(')));
      expect(branchLookup, contains('company_id=CAST(@company AS uuid)'));
      expect(branchLookup, contains('id=CAST(@employee AS uuid)'));
      expect(branchLookup, contains('if (rows.isEmpty) throw const OperationDenied()'));
      expect(gate, contains('employee_exit_interview_contract_is_approved'));
      expect(gate, contains("'employee.read_sensitive'"));
      expect(gate, contains('rows.isEmpty'));
      expect(gate, contains('rows.single[0] != true'));
      expect(gate, contains('rows.single[1] != true'));
      expect(gate, contains('rows.single[2] != true'));
      expect(gate, contains('throw const OperationDenied()'));
    });

    test('create and revise use one transaction for idempotent snapshot plus audit', () {
      final create = _section(
        data,
        'Future<Map<String, dynamic>> create({',
        'Future<Map<String, dynamic>> revise({',
      );
      final revise = _section(
        data,
        'Future<Map<String, dynamic>> revise({',
        'Future<void> _actor(',
      );
      for (final mutation in [create, revise]) {
        expect(mutation, contains('pool.runTx((tx) async'));
        expect(mutation, contains('operations.apply('));
        expect(mutation, contains('withinTransaction: tx'));
        expect(mutation, contains('canonicalInput: jsonEncode(['));
        expect(mutation, contains('await _audit('));
        expect(mutation, contains('INSERT INTO hr.employee_exit_interview_version'));
      }
      expect(create.indexOf('withinTransaction: tx'), lessThan(create.indexOf('await _audit(')));
      expect(revise, contains('currentVersion != expectedVersion'));
      expect(revise, contains('version: nextVersion'));
      final createMutation = _section(
        create,
        'mutate: (mutationTx) async {',
        '        },\n      );',
      );
      final reviseMutation = _section(
        revise,
        'mutate: (mutationTx) async {',
        '        },\n      );',
      );
      for (final mutation in [createMutation, reviseMutation]) {
        expect(mutation, contains('INSERT INTO hr.employee_exit_interview_version'));
        expect(mutation, contains('await _audit('));
        expect(
          mutation.indexOf('INSERT INTO hr.employee_exit_interview_version'),
          lessThan(mutation.indexOf('await _audit(')),
        );
      }
    });

    test('audit and retry receipts keep answer content out of plaintext projections', () {
      final audit = _section(
        data,
        'Future<void> _audit(',
        'void _validateAnswers(',
      );
      final details = _section(
        audit,
        "'details': jsonEncode({",
        '}),',
      );
      final publicReceipt = _section(
        data,
        'Map<String, dynamic> _publicReceipt(',
        'Future<void> _audit(',
      );
      final create = _section(
        data,
        'Future<Map<String, dynamic>> create({',
        'Future<Map<String, dynamic>> revise({',
      );
      final revise = _section(
        data,
        'Future<Map<String, dynamic>> revise({',
        'Future<void> _actor(',
      );
      final list = _section(
        data,
        'Future<Map<String, dynamic>> list({',
        'Future<Map<String, dynamic>> create({',
      );
      final encrypt = _section(
        data,
        'Future<Uint8List> _encryptAnswers(',
        'Future<Map<String, dynamic>> _decryptAnswers(',
      );
      final decrypt = _section(
        data,
        'Future<Map<String, dynamic>> _decryptAnswers(',
        'Future<Map<String, dynamic>> _publicReceipt(',
      );
      expect(details, contains("'interview_id': interview"));
      expect(details, contains("'version': version"));
      expect(details, contains("'action': action"));
      expect(details, isNot(contains('answers')));
      expect(details, isNot(contains('ciphertext')));
      expect(publicReceipt, isNot(contains("'answers':")));
      expect(publicReceipt, isNot(contains('answers_ciphertext')));
      expect(publicReceipt, isNot(contains('_decryptAnswers(')));
      expect(list, contains("'answers': answers"));
      expect(list, contains('_decryptAnswers('));
      final createResult = _section(
        create,
        "return {\n            'interview':",
        '};\n        },',
      );
      final reviseResult = _section(
        revise,
        "return {\n            'interview':",
        '};\n        },',
      );
      for (final result in [createResult, reviseResult]) {
        expect(result, isNot(contains("'answers':")));
        expect(result, isNot(contains('answers_ciphertext')));
      }
      expect(encrypt, contains("context: 'employee_exit_interview:\$interview'"));
      expect(decrypt, contains("context: 'employee_exit_interview:\$interview'"));
      expect(data, contains('return _publicReceipt(receipt)'));
    });

    test('answers stay opaque with no invented score or retention defaults', () {
      final validate = _section(
        data,
        'void _validateAnswers(',
        'String _uuidV4(',
      );
      expect(validate, contains('Map<String, dynamic> answers'));
      expect(validate, contains('jsonEncode(answers)'));
      expect(validate, contains('16384'));
      expect(data, contains("'answers': answers"));
      expect(data, isNot(contains('retention_days')));
      expect(data, isNot(contains('expires_at')));
      expect(data, isNot(contains('score')));
      expect(data, isNot(contains('rating')));
      expect(migration, isNot(contains('employee_exit_interview_score')));
      expect(migration, isNot(contains('employee_exit_interview_retention')));
    });
  });
}
