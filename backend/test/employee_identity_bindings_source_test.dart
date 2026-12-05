import 'dart:io';

import 'package:test/test.dart';

void main() {
  final request = File('lib/src/infrastructure/employee_identity_binding_request.dart')
      .readAsStringSync();
  final data = File('lib/src/data/employee_identity_bindings.dart')
      .readAsStringSync();
  final migration = File('../db/migrations/126_employee_identity_bindings.sql')
      .readAsStringSync();
  final api = File('lib/src/infrastructure/api.dart').readAsStringSync();

  group('F49 identity-binding source contract (NOT RUN)', () {
    test('only the three approved company-scoped routes are dispatched', () {
      expect(request, contains(r"'^/v1/companies/($directoryUuid)/identity-bindings$'"));
      expect(request, contains(r"'^/v1/companies/($directoryUuid)/employees/($directoryUuid)/identity-binding$'"));
      expect(request, contains(r"'^/v1/companies/($directoryUuid)/identity-bindings/($directoryUuid)/revoke$'"));
      expect(request, contains("collection != null && request.method == 'GET'"));
      expect(request, contains("employee != null && request.method == 'PUT'"));
      expect(request, contains("revoke != null && request.method == 'POST'"));
      expect(request, contains("if (request.uri.hasQuery) throw const FormatException"));
      expect(api, contains("!await _employeeIdentityBindingRequest.handle(request)"));
      expect(data, contains("permission: 'company.manage'"));
    });

    test('write bodies are exact and reauthentication precedes operation replay', () {
      expect(request, contains("difference({'user_id','password'})"));
      expect(request, contains("difference({'password'})"));
      expect(request, contains("body.length != 1"));
      expect(request, contains('utf8.encode(body[\'password\'] as String).length > 256'));
      final createStart = request.indexOf("if (employee != null && request.method == 'PUT')");
      final revokeStart = request.indexOf("if (revoke != null && request.method == 'POST')");
      expect(createStart, isNonNegative);
      expect(revokeStart, greaterThan(createStart));
      final create = request.substring(createStart, revokeStart);
      final revoke = request.substring(revokeStart);
      for (final route in [create, revoke]) {
        final reauth = route.indexOf('store.reauthenticate(');
        final mutation = route.indexOf('bindings.');
        expect(reauth, isNonNegative);
        expect(mutation, greaterThan(reauth));
      }
      expect(request, isNot(contains('canonicalInput')));
      expect(data, isNot(contains('password')));
    });

    test('create binds only active same-company targets with company uniqueness', () {
      expect(data, contains('permission: \'company.manage\''));
      expect(data, contains('actorIds: [actor, user]'));
      expect(data, contains('WHERE e.company_id=CAST(@company AS uuid)'));
      expect(data, contains('AND e.id=CAST(@employee AS uuid) AND e.status=\'active\''));
      expect(data, contains('AND e.archived_at IS NULL'));
      expect(data, contains('m.user_id=CAST(@user AS uuid)'));
      expect(data, contains('u.disabled_at IS NULL'));
      expect(data, contains('expected != 1'));
      expect(migration, contains('UNIQUE INDEX employee_identity_binding_active_employee'));
      expect(migration, contains('ON hr.employee_identity_binding(company_id,employee_id) WHERE status=\'active\''));
      expect(migration, contains('UNIQUE INDEX employee_identity_binding_active_user'));
      expect(migration, contains('ON hr.employee_identity_binding(company_id,user_id) WHERE status=\'active\''));
      expect(migration, contains("CHECK (status IN ('active','revoked'))"));
    });

    test('create and revoke use versioned idempotent operations without password material', () {
      expect(data, contains('operation: operation'));
      expect(data, contains('canonicalInput: jsonEncode(['));
      expect(data, contains("'employee.identity_binding.create', employee, user, expected"));
      expect(data, contains("'employee.identity_binding.revoke', binding, expected"));
      expect(data, contains('expected != 1'));
      expect(data, contains("if (rows.single[1] != 'active' || current != expected)"));
      expect(data, contains('hr.revoke_employee_identity_binding_admin('));
      expect(data, contains('CAST(@expected AS integer)'));
      expect(migration, contains('CREATE FUNCTION hr.revoke_employee_identity_binding_admin('));
      expect(migration, contains('LANGUAGE plpgsql SECURITY DEFINER'));
      expect(migration, contains("current_status<>'active' OR current_version<>p_expected"));
      expect(migration, contains("revocation_reason='revoked'"));
      expect(migration, contains('version=b.version+1'));
      expect(migration, contains('REVOKE ALL ON FUNCTION hr.revoke_employee_identity_binding_admin(uuid,uuid,integer,uuid)'));
      expect(data, isNot(contains('password')));
      expect(request, contains('replayed ? 200 : 201'));
      expect(request, contains('operation: operationId(request)'));
      expect(request, contains('expected: expectedVersion(request)'));
    });

    test('employee subject is derived from the authenticated actor and active company binding', () {
      expect(migration, contains('CREATE FUNCTION hr.employee_identity_subject(p_company uuid)'));
      expect(migration, contains('b.user_id=hr.actor_id()'));
      expect(migration, contains('b.company_id=p_company'));
      expect(migration, contains("b.status='active' AND e.status='active' AND e.archived_at IS NULL"));
      expect(migration, contains('u.disabled_at IS NULL'));
      expect(migration, isNot(contains('p_employee')));
      expect(migration, contains('REVOKE ALL ON FUNCTION hr.employee_identity_subject(uuid) FROM PUBLIC'));
      expect(migration, contains('GRANT EXECUTE ON FUNCTION hr.employee_identity_subject(uuid) TO hrpro_api'));
    });

    test('binding history is append-only and lifecycle changes revoke bindings and sessions', () {
      expect(migration, contains('UNIQUE(company_id,binding_id,version)'));
      expect(migration, contains('employee_identity_binding_event_add'));
      expect(migration, contains('INSERT INTO hr.employee_identity_binding_event'));
      expect(migration, contains('INSERT INTO hr.audit_event'));
      expect(migration, contains("v_action:='employee_ended'"));
      expect(migration, contains("v_action:='user_disabled'"));
      expect(migration, contains('UPDATE hr.session SET revoked_at=clock_timestamp()'));
      expect(migration, contains('PERFORM hr.revoke_employee_identity_binding'));
      expect(migration, contains('employee_identity_binding_employee_lifecycle'));
      expect(migration, contains('employee_identity_binding_user_lifecycle'));
      expect(migration, contains("NEW.status<>'revoked'"));
      expect(migration, contains('NEW.version<>OLD.version+1'));
      expect(migration, contains("NEW.revocation_reason='employee_ended'"));
      expect(migration, contains("NEW.revocation_reason='user_disabled'"));
      expect(migration, contains("NEW.revocation_reason='revoked'"));
      expect(migration, contains("employee_status IS DISTINCT FROM 'terminated'"));
      expect(migration, contains('employee_archived IS NULL'));
      expect(migration, contains('account_disabled IS NULL'));
    });

    test('database roles and row policies limit reads and mutations to authorized API access', () {
      expect(migration, contains('ALTER TABLE hr.employee_identity_binding ENABLE ROW LEVEL SECURITY'));
      expect(migration, contains("hr.can_access(company_id,'company.manage')"));
      expect(migration, contains('ALTER TABLE hr.employee_identity_binding_event ENABLE ROW LEVEL SECURITY'));
      expect(migration, contains("GRANT SELECT,INSERT ON hr.employee_identity_binding TO hrpro_api"));
      expect(migration, contains('REVOKE UPDATE,DELETE ON hr.employee_identity_binding FROM hrpro_api'));
      expect(migration, contains('REVOKE INSERT,UPDATE,DELETE ON hr.employee_identity_binding_event FROM hrpro_api'));
      expect(migration, contains('GRANT SELECT ON hr.employee_identity_binding_event TO hrpro_api'));
      expect(migration, contains("GRANT SELECT,INSERT ON hr.employee_identity_binding TO hr_dev_api"));
      expect(migration, contains('REVOKE UPDATE,DELETE ON hr.employee_identity_binding FROM hr_dev_api'));
      expect(migration, contains('REVOKE INSERT,UPDATE,DELETE ON hr.employee_identity_binding_event FROM hr_dev_api'));
      expect(migration, contains('GRANT SELECT ON hr.employee_identity_binding_event TO hr_dev_api'));
      expect(migration, contains('GRANT EXECUTE ON FUNCTION hr.revoke_employee_identity_binding_admin(uuid,uuid,integer,uuid) TO hr_dev_api'));
      expect(File('../tools/start-dev-db.ps1').readAsStringSync(), contains('hr.revoke_employee_identity_binding_admin(uuid,uuid,integer,uuid) TO hr_dev_api'));
      expect(migration, contains('REVOKE ALL ON FUNCTION hr.guard_employee_identity_binding() FROM PUBLIC'));
      expect(migration, contains('REVOKE ALL ON FUNCTION hr.revoke_employee_identity_binding(uuid,uuid,text,uuid) FROM PUBLIC'));
    });
  });
}
