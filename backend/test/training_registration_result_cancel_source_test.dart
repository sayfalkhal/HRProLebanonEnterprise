import 'dart:io';

import 'package:test/test.dart';

String section(String source, String start, String end) {
  final startAt = source.indexOf(start);
  if (startAt < 0) throw StateError('Missing source start: $start');
  final endAt = source.indexOf(end, startAt + start.length);
  if (endAt < 0) throw StateError('Missing source end: $end');
  return source.substring(startAt, endAt);
}

void expectInOrder(String source, List<String> markers) {
  var previous = -1;
  for (final marker in markers) {
    final next = source.indexOf(marker, previous + 1);
    expect(next, greaterThan(previous), reason: 'Expected source order: $marker');
    previous = next;
  }
}

void main() {
  final registrations = File('lib/src/data/training_registrations.dart')
      .readAsStringSync();
  final results = File('lib/src/data/training_results.dart').readAsStringSync();
  final migration = File(
    '../db/migrations/143_training_result_registration_cancel_guard.sql',
  ).readAsStringSync();
  final resultScopeMigration = File(
    '../db/migrations/141_training_employee_scope_lock.sql',
  ).readAsStringSync();
  final originalMigration = File(
    '../db/migrations/117_training_catalog_sessions.sql',
  ).readAsStringSync();
  final registrationStateMigration = File(
    '../db/migrations/130_training_registration_session_state.sql',
  ).readAsStringSync();
  final capacityMigration = File(
    '../db/migrations/142_training_capacity_write_guards.sql',
  ).readAsStringSync();

  group('F46 registration/result cancellation source coverage (NOT RUN)', () {
    test('API blocks cancellation after locked registration/session checks', () {
      final update = section(
        registrations,
        'Future<Map<String, dynamic>> update({',
        'Future<_SessionSnapshot> _lockSession(',
      );
      expectInOrder(update, [
        'await _lockSensitiveEmployee(tx, company, employee)',
        'FROM hr.training_registration',
        'FOR UPDATE',
        'await _lockSession(tx, company, session)',
        'await _requireEnrollScope(tx, company, lockedSession.branch)',
        "if (status == 'cancelled'",
        '_registrationHasResult(tx, company, registration)',
        'UPDATE hr.training_registration',
      ]);
      expect(update, contains('throw const OperationConflict()'));

      final resultHelper = section(
        registrations,
        'Future<bool> _registrationHasResult(',
        'Future<Map<String, dynamic>> _capabilities(',
      );
      expect(
        resultHelper,
        contains('hr.training_registration_has_result('),
      );
    });

    test('result existence helper is scoped and returns no row details', () {
      final helper = section(
        migration,
        'CREATE FUNCTION hr.training_registration_has_result(',
        'REVOKE ALL ON FUNCTION hr.training_registration_has_result',
      );
      expect(helper, contains('RETURNS boolean'));
      expect(helper, contains('SECURITY DEFINER'));
      expect(helper, contains('SET search_path=pg_catalog,hr'));
      expect(helper, contains("'employee.read_sensitive'"));
      expect(helper, contains("'training.enroll'"));
      expect(helper, contains('hr.can_access_branch'));
      expect(helper, contains('RETURN EXISTS (SELECT 1 FROM hr.training_result'));
      expect(helper, contains('r.company_id=p_company_id'));
      expect(helper, contains('r.registration_id=p_registration_id'));
      expect(
        migration,
        contains(
          'REVOKE ALL ON FUNCTION hr.training_registration_has_result(uuid,uuid) FROM PUBLIC;',
        ),
      );
      expect(
        migration,
        contains(
          'GRANT EXECUTE ON FUNCTION hr.training_registration_has_result(uuid,uuid) TO hrpro_api',
        ),
      );
      expect(
        migration,
        contains(
          'GRANT EXECUTE ON FUNCTION hr.training_registration_has_result(uuid,uuid) TO hr_dev_api',
        ),
      );
    });

    test('direct cancellation is denied when any result exists', () {
      final guard = section(
        migration,
        'CREATE FUNCTION hr.guard_training_registration_result_cancellation()',
        'REVOKE ALL ON FUNCTION hr.guard_training_registration_result_cancellation()',
      );
      expect(guard, contains("NEW.status='cancelled'"));
      expect(guard, contains('FROM hr.training_result r'));
      expect(guard, contains('r.company_id=NEW.company_id'));
      expect(guard, contains('r.registration_id=NEW.id'));
      expect(guard, contains("USING ERRCODE='P0409'"));
      expect(guard, contains('LANGUAGE plpgsql VOLATILE SECURITY DEFINER'));
      expect(guard, contains('SET search_path=pg_catalog,hr'));
      expect(
        migration,
        contains('BEFORE UPDATE OF status ON hr.training_registration'),
      );
      expect(
        migration,
        contains('CREATE TRIGGER training_registration_zzz_result_cancel_guard'),
      );
      expect(
        'training_registration_zzz_result_cancel_guard'.compareTo(
          'training_registration_z_capacity_guard',
        ),
        greaterThan(0),
      );
      expect(
        'training_registration_zzz_result_cancel_guard'.compareTo(
          'training_registration_session_state_guard',
        ),
        greaterThan(0),
      );
      expect(
        'training_registration_zzz_result_cancel_guard'.compareTo(
          'training_registration_transition_guard',
        ),
        greaterThan(0),
      );
      expect(
        registrationStateMigration,
        contains('CREATE TRIGGER training_registration_session_state_guard'),
      );
      expect(
        originalMigration,
        contains('CREATE TRIGGER training_registration_transition_guard'),
      );
      expect(
        capacityMigration,
        contains('CREATE TRIGGER training_registration_z_capacity_guard'),
      );
      expect(
        migration,
        contains(
          'REVOKE ALL ON FUNCTION hr.guard_training_registration_result_cancellation() FROM PUBLIC;',
        ),
      );
    });

    test('cancelled historical result rows cannot be mutated further', () {
      final guard = section(
        migration,
        'CREATE FUNCTION hr.guard_training_result_registration_state()',
        'REVOKE ALL ON FUNCTION hr.guard_training_result_registration_state()',
      );
      expect(guard, contains('FROM hr.training_registration r'));
      expect(guard, contains('r.id=OLD.registration_id'));
      expect(guard, contains("registration_status NOT IN ('registered','confirmed')"));
      expect(guard, contains("USING ERRCODE='P0409'"));
      expect(guard, contains('LANGUAGE plpgsql VOLATILE SECURITY DEFINER'));
      expect(guard, contains('SET search_path=pg_catalog,hr'));
      expect(
        migration,
        contains(
          'REVOKE ALL ON FUNCTION hr.guard_training_result_registration_state() FROM PUBLIC;',
        ),
      );
      expect(
        migration,
        contains('BEFORE UPDATE ON hr.training_result'),
      );
      expect(
        migration,
        contains('CREATE TRIGGER training_result_zzz_registration_state_guard'),
      );
      expect(
        'training_result_zzz_registration_state_guard'.compareTo(
          'training_result_transition_guard',
        ),
        greaterThan(0),
      );
      expect(
        originalMigration,
        contains(
          'CREATE TRIGGER training_result_transition_guard\n  BEFORE INSERT OR UPDATE ON hr.training_result',
        ),
      );
      final resultWriteGuard = section(
        resultScopeMigration,
        'CREATE OR REPLACE FUNCTION hr.guard_training_result_transition()',
        'REVOKE ALL ON FUNCTION hr.guard_training_result_transition()',
      );
      expectInOrder(resultWriteGuard, [
        'hr.lock_authorized_employee',
        'FROM hr.training_registration r',
        'FOR UPDATE',
        'FROM hr.training_session s',
        'FOR SHARE',
      ]);

      final resultScope = section(
        results,
        'Future<_ResultScope> _resultScope(',
        'Future<_SessionScope> _sessionScope(',
      );
      expectInOrder(resultScope, [
        'FROM hr.training_registration',
        'FOR UPDATE',
        'registrationRows.single[2] != \'registered\'',
        'FROM hr.training_session',
        'FOR SHARE',
      ]);
      expect(resultScope, contains("registrationRows.single[2] != 'confirmed'"));

      final resultInsertGuard = section(
        resultScopeMigration,
        "IF TG_OP='INSERT' THEN",
        "  END IF;\n  PERFORM 1 FROM hr.lock_authorized_employee(\n    OLD.company_id",
      );
      expect(resultInsertGuard, contains("registration_status NOT IN ('registered','confirmed')"));
    });

    test('no-result cancellation path and additive migration remain available', () {
      final apiUpdate = section(
        registrations,
        'Future<Map<String, dynamic>> update({',
        'Future<_SessionSnapshot> _lockSession(',
      );
      expect(apiUpdate, contains("if (status == 'cancelled'"));
      expect(apiUpdate, contains('if (status != \'cancelled\' && lockedSession.status != \'scheduled\')'));
      final guard = section(
        migration,
        'CREATE FUNCTION hr.guard_training_registration_result_cancellation()',
        'REVOKE ALL ON FUNCTION hr.guard_training_registration_result_cancellation()',
      );
      expect(guard, contains('RETURN NEW;'));
      expect(migration, isNot(contains('CREATE TABLE')));
      expect(migration, isNot(contains('ALTER TABLE')));
    });
  });
}
