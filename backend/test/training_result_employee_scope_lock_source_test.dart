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
  final results = File('lib/src/data/training_results.dart').readAsStringSync();
  final registrations = File('lib/src/data/training_registrations.dart')
      .readAsStringSync();
  final sessions = File('lib/src/data/training_sessions.dart').readAsStringSync();
  final migration = File(
    '../db/migrations/141_training_employee_scope_lock.sql',
  ).readAsStringSync();
  final originalMigration = File(
    '../db/migrations/117_training_catalog_sessions.sql',
  ).readAsStringSync();
  final employeeScopeMigration = File(
    '../db/migrations/093_branch_scope_employee_records.sql',
  ).readAsStringSync();
  final courseTypeMigration = File(
    '../db/migrations/129_training_course_type_snapshot.sql',
  ).readAsStringSync();

  group('F46 employee branch scope lock source coverage (NOT RUN)', () {
    test('result creation locks employee before registration and session', () {
      final scope = section(
        results,
        'Future<_RegistrationScope> _registrationScope(',
        'Future<_ResultScope> _resultScope(',
      );

      expectInOrder(scope, [
        'await _lockSensitiveEmployee(tx, company, employee)',
        'FROM hr.training_registration',
        'FOR UPDATE',
        'FROM hr.training_session',
        'FOR SHARE',
      ]);
      expect(scope, contains('registrationRows.single[0] != employee'));
      expect(scope, contains('registrationRows.single[1] != session'));
    });

    test('result edits lock employee before registration and session', () {
      final scope = section(
        results,
        'Future<_ResultScope> _resultScope(',
        'Future<_SessionScope> _sessionScope(',
      );

      expectInOrder(scope, [
        'await _lockSensitiveEmployee(tx, company, employee)',
        'FROM hr.training_registration',
        'FOR UPDATE',
        'FROM hr.training_session',
        'FOR SHARE',
        'FROM hr.training_result',
        'FOR SHARE',
      ]);
      expect(scope, contains('registrationRows.single[0] != employee'));
      expect(scope, contains('registrationRows.single[1] != session'));
      expect(scope, contains('resultRows.single[0] != employee'));
      expect(scope, contains('resultRows.single[1] != registration'));
      expect(scope, contains('resultRows.single[2] != session'));
    });

    test('registration create and update APIs use employee-first locking', () {
      final create = section(
        registrations,
        'Future<Map<String, dynamic>> create({',
        'Future<Map<String, dynamic>> update({',
      );
      final update = section(
        registrations,
        'Future<Map<String, dynamic>> update({',
        'Future<_SessionSnapshot> _lockSession(',
      );

      expectInOrder(create, [
        'await _lockSensitiveEmployee(tx, company, employee)',
        'await _lockSession(tx, company, session)',
      ]);
      expectInOrder(update, [
        'await _lockSensitiveEmployee(tx, company, employee)',
        'FROM hr.training_registration',
        'FOR UPDATE',
        'await _lockSession(tx, company, session)',
      ]);
      expect(update, contains('current.single[2] != employee'));
      expect(update, contains('current.single[3] != session'));
    });

    test('direct DML prelocks scopes before tuple locks and preserves order', () {
      final resultInsert = section(
        migration,
        "IF TG_OP='INSERT' THEN",
        '  END IF;\n  NEW.last_changed_by',
      );
      final resultUpdate = section(
        migration,
        'PERFORM 1 FROM hr.lock_authorized_employee(\n    OLD.company_id',
        '  NEW.last_changed_by:=hr.actor_id();',
      );
      final registrationGuard = section(
        migration,
        'CREATE OR REPLACE FUNCTION hr.guard_training_registration_session_state()',
        'REVOKE ALL ON FUNCTION hr.guard_training_registration_session_state()',
      );
      final employeeLockHelper = section(
        employeeScopeMigration,
        'CREATE FUNCTION hr.lock_authorized_employee(',
        'REVOKE ALL ON FUNCTION hr.lock_authorized_employee',
      );
      final resultScopeHelper = section(
        migration,
        'CREATE FUNCTION hr.lock_training_result_scope(',
        'REVOKE ALL ON FUNCTION hr.lock_training_result_scope',
      );

      expectInOrder(resultInsert, [
        'hr.lock_authorized_employee',
        'FROM hr.training_registration',
        'FOR UPDATE',
        'FROM hr.training_session',
        'FOR SHARE',
      ]);
      expectInOrder(resultUpdate, [
        'hr.lock_authorized_employee',
        'FROM hr.training_registration',
        'FOR UPDATE',
        'FROM hr.training_session',
        'FOR SHARE',
      ]);
      expectInOrder(registrationGuard, [
        'hr.lock_authorized_employee',
        'FROM hr.training_session',
        'FOR UPDATE',
      ]);
      expectInOrder(resultScopeHelper, [
        'hr.lock_authorized_employee',
        'FROM hr.training_registration',
        'FOR UPDATE',
        'FROM hr.training_session',
        'FOR SHARE',
      ]);
      expect(employeeLockHelper, contains('FOR UPDATE'));
      expect(employeeLockHelper, contains('hr.can_access_branch'));
      expect(resultScopeHelper, contains('r.employee_id=p_employee_id'));
      expect(resultScopeHelper, contains('r.session_id=p_session_id'));
      expect(resultScopeHelper, contains("'training.attendance'"));
      expect(resultScopeHelper, contains("'training.review'"));
      expect(
        resultScopeHelper,
        contains('LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,hr AS $$'),
      );
      expect(
        migration,
        contains(
          'REVOKE ALL ON FUNCTION hr.lock_training_result_scope(uuid,uuid,uuid,uuid) FROM PUBLIC;',
        ),
      );
      expect(
        migration,
        contains('GRANT EXECUTE ON FUNCTION hr.lock_training_result_scope'),
      );
      final resultPolicy = migration.substring(
        migration.indexOf('ALTER POLICY training_result_update'),
      );
      final registrationPolicy = migration.substring(
        migration.indexOf('ALTER POLICY training_registration_update'),
      );
      final sessionUpdate = section(
        sessions,
        'Future<Map<String, dynamic>> update({',
        'bool _validTransition(',
      );
      final capacityCount = section(
        originalMigration,
        'CREATE FUNCTION hr.training_registration_capacity_count(',
        'REVOKE ALL ON FUNCTION hr.training_registration_capacity_count',
      );
      final sessionTypeGuard = section(
        courseTypeMigration,
        'CREATE FUNCTION hr.snapshot_training_session_type()',
        'REVOKE ALL ON FUNCTION hr.snapshot_training_session_type()',
      );
      final sessionLinkedRows = section(
        sessionTypeGuard,
        'OR EXISTS (SELECT 1 FROM hr.training_registration r',
        'SELECT c.training_type INTO v_training_type',
      );
      expectInOrder(resultPolicy, [
        'USING (',
        'hr.lock_training_result_scope',
        'WITH CHECK (',
        'hr.lock_training_result_scope',
      ]);
      final resultUsing = section(resultPolicy, 'USING (', 'WITH CHECK (');
      expect(
        resultUsing.indexOf('hr.lock_training_result_scope'),
        lessThan(resultUsing.indexOf('AND EXISTS (SELECT 1 FROM hr.training_session')),
      );
      expect(
        migration,
        contains(
          'no direct result UPDATE may hold its result row while waiting behind that session lock',
        ),
      );
      expect(sessionUpdate, contains('FOR UPDATE'));
      expect(sessionUpdate, contains('hr.training_registration_capacity_count'));
      expect(capacityCount, contains('SELECT count(*) INTO seat_count FROM hr.training_registration'));
      expect(capacityCount, isNot(contains('FOR UPDATE')));
      expect(capacityCount, isNot(contains('FOR SHARE')));
      expect(sessionLinkedRows, contains('hr.training_registration'));
      expect(sessionLinkedRows, contains('hr.training_result'));
      expect(sessionLinkedRows, isNot(contains('FOR UPDATE')));
      expect(sessionLinkedRows, isNot(contains('FOR SHARE')));
      expectInOrder(registrationPolicy, [
        'USING (',
        'hr.lock_authorized_employee',
        'WITH CHECK (',
        'hr.lock_authorized_employee',
      ]);
    });

    test('review and edit transition guards preserve lifecycle validation', () {
      expect(migration, contains("OLD.review_status<>'pending'"));
      expect(migration, contains('NEW.version<>OLD.version+1'));
      expect(migration, contains("NEW.review_status NOT IN ('approved','rejected')"));
      expect(migration, contains("NEW.reviewed_by<>hr.actor_id()"));
      expect(migration, contains('NEW.reviewed_by IS NOT DISTINCT FROM OLD.created_by'));
      expect(migration, contains('NEW.reviewed_by IS NOT DISTINCT FROM OLD.last_changed_by'));
      expect(migration, contains("NEW.last_change_kind:='review'"));
      expect(migration, contains("NEW.last_change_kind:='attendance'"));
      expect(migration, contains("NEW.last_change_kind:='follow_up'"));
      expect(migration, contains('training result update must change one authorized result area'));
      expect(originalMigration, contains('CREATE FUNCTION hr.guard_training_event_fact()'));
      expect(originalMigration, contains('CREATE TRIGGER training_event_fact_guard'));
    });

    test('registration lifecycle rules remain unchanged under the new lock order', () {
      final guard = section(
        migration,
        'CREATE OR REPLACE FUNCTION hr.guard_training_registration_session_state()',
        'REVOKE ALL ON FUNCTION hr.guard_training_registration_session_state()',
      );

      expect(guard, contains('training registration identity is immutable'));
      expect(guard, contains('employee is already registered for this session'));
      expect(guard, contains("session_status='draft' AND NEW.status='invited'"));
      expect(guard, contains("session_status='scheduled'"));
      expect(guard, contains("IF NEW.status='cancelled' THEN"));
      expect(guard, contains('live enrollment changes require a scheduled session'));
    });
  });
}
