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
  final request =
      File('lib/src/infrastructure/branch_request.dart').readAsStringSync();
  final branches = File('lib/src/data/branches.dart').readAsStringSync();
  final store = File('lib/src/data/store.dart').readAsStringSync();
  final directoryInput =
      File('lib/src/infrastructure/directory_input.dart').readAsStringSync();
  final branchSchema = File('../db/migrations/005_company_branches.sql')
      .readAsStringSync();
  final branchGuards =
      File('../db/migrations/095_block_archive_with_active_employees.sql')
          .readAsStringSync();
  final api = File('lib/src/infrastructure/api.dart').readAsStringSync();
  final companyReadPolicy =
      File('../db/migrations/003_company_roles.sql').readAsStringSync();
  final companyWrites =
      File('../db/migrations/006_company_profiles.sql').readAsStringSync();

  final branchList = _section(
    branches,
    'Future<({List<Map<String, dynamic>> items, bool canManage})> list(',
    'Future<Map<String, dynamic>> create({',
  );
  final branchCreate = _section(
    branches,
    'Future<Map<String, dynamic>> create({',
    'Future<Map<String, dynamic>> change({',
  );
  final branchChange = _section(
    branches,
    'Future<Map<String, dynamic>> change({',
    'Future<void> _audit(',
  );
  final branchAudit = _section(
    branches,
    'Future<void> _audit(',
    '\n  }\n}',
  );
  final companyDirectory = _section(
    store,
    'Future<Map<String, dynamic>> companyDirectory(',
    'Future<Map<String, dynamic>> writeCompany(',
  );
  final writeCompany = _section(
    store,
    'Future<Map<String, dynamic>> writeCompany(',
    'Future<void> _actor(',
  );
  final writeCompanyFunction = _section(
    companyWrites,
    'CREATE FUNCTION hr.write_company(',
    'REVOKE ALL ON FUNCTION hr.write_company',
  );

  group('company branch isolation source contract', () {
    test('denial and unsupported input fail closed', () {
      expect(request, contains('if (actor == null)'));
      expect(request, contains("jsonReply(res, 401, {'error': 'unauthorized'})"));
      expect(request, contains('if (request.uri.hasQuery)'));
      expect(
        request.indexOf('if (request.uri.hasQuery)'),
        greaterThan(request.indexOf('if (actor == null)')),
      );
      expect(request, contains("on OperationDenied {\n      jsonReply(res, 403"));
      expect(api, contains('} on FormatException {\n      _reply(res, 400'));
    });

    test('branch reads bind each visible row to company and branch access', () {
      expect(branchList, contains('CAST(@company AS uuid)'));
      expect(branchList, contains('WHERE b.company_id=CAST(@company AS uuid)'));
      expect(branchList, contains('WHERE company_id=CAST(@company AS uuid)'));
      expect(branchList, contains('hr.can_access_branch'));
      expect(branchList, contains('hr.can_access(CAST(@company AS uuid)'));
      expect(branchList, contains('throw const OperationDenied()'));
    });

    test('mutations require branch management and enforce company identity', () {
      for (final mutation in [branchCreate, branchChange]) {
        expect(mutation, contains("permission: 'branch.manage'"));
        expect(mutation, contains('AuthorizationGateMode.exclusive'));
        expect(mutation, contains('company: company'));
        expect(mutation, contains('CAST(@company AS uuid)'));
        expect(mutation, contains('await _audit('));
      }
      expect(branchChange, contains('id=CAST(@id AS uuid) AND company_id=CAST(@company AS uuid)'));
      expect(branchChange, contains('version=@version AND archived_at IS NULL'));
    });

    test('archive is a soft versioned update with retained audit history', () {
      expect(request, contains("method == 'DELETE' ? null"));
      expect(branchChange, contains("final archive = fields == null"));
      expect(branchChange, contains("'archived_at=now()'"));
      expect(branchChange, contains("'UPDATE hr.branch SET version=version+1"));
      expect(branchChange, contains("archive ? 'branch.archive' : 'branch.edit'"));
      expect(branchAudit, contains("'previous': previous, 'new': current"));
      expect(branchSchema, contains('archived_at timestamptz'));
      expect(branchGuards, contains("e.status='active' AND e.archived_at IS NULL"));
      expect(branchGuards, contains('hr.organization_unit u'));
      expect(branchChange, isNot(contains('DELETE FROM hr.branch')));
    });

    test('request-controlled fields are parsed and version stays in the header', () {
      expect(request, contains('await directoryFields(request)'));
      expect(request, contains('expectedVersion(request)'));
      expect(directoryInput, contains("final code = field('code', 20).toUpperCase()"));
      expect(directoryInput, contains("'code': code"));
      for (final field in ['name_ar', 'name_en', 'name_fr']) {
        expect(directoryInput, contains("'${field}': field('$field', 160)"));
      }
      expect(directoryInput, isNot(contains("'branch_id': data['branch_id']")));
      expect(directoryInput, isNot(contains("'company_id': data['company_id']")));
      expect(directoryInput, isNot(contains("'version': data['version']")));
    });

    test('company directory and writes retain active tenant and audit controls', () {
      expect(companyDirectory, contains('await _actor(tx, userId)'));
      expect(companyDirectory, contains('hr.can_access(id,\'company.manage\') AS can_manage'));
      expect(companyDirectory, contains('hr.can_access(id,\'employee.manage\')'));
      expect(companyReadPolicy, contains("archived_at IS NULL AND hr.can_access(id, 'company.read')"));
      expect(writeCompany, contains('await _actor(tx, actor)'));
      expect(writeCompany, contains('hr.write_company('));

      expect(writeCompanyFunction, contains("p_action NOT IN ('create','edit','archive')"));
      expect(writeCompanyFunction, contains("NOT hr.assigned_permission(p_id,'company.manage')"));
      expect(writeCompanyFunction, contains('prior.version<>p_version'));
      expect(writeCompanyFunction, contains('version=version+1'));
      expect(writeCompanyFunction, contains('archived_at=now(),version=version+1'));
      expect(writeCompanyFunction, contains("'company.'||p_action"));
      expect(writeCompanyFunction, contains("'previous',CASE WHEN p_action<>'create' THEN to_jsonb(prior) END,'new',result"));
      expect(writeCompanyFunction, contains('INSERT INTO hr.company_write_receipt'));
      expect(writeCompanyFunction, isNot(contains('DELETE FROM hr.company')));
    });
  });
}
