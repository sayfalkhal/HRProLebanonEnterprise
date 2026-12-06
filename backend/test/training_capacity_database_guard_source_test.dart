import 'dart:io';

import 'package:test/test.dart';

String section(String source, String start, String end) {
  final startAt = source.indexOf(start);
  if (startAt < 0) throw StateError('Missing source start: $start');
  final endAt = source.indexOf(end, startAt + start.length);
  if (endAt < 0) throw StateError('Missing source end: $end');
  return source.substring(startAt, endAt);
}

void main() {
  final capacityMigration = File(
    '../db/migrations/142_training_capacity_write_guards.sql',
  ).readAsStringSync();
  final employeeScopeMigration = File(
    '../db/migrations/141_training_employee_scope_lock.sql',
  ).readAsStringSync();
  final registrationLifecycleMigration = File(
    '../db/migrations/130_training_registration_session_state.sql',
  ).readAsStringSync();
  final originalTrainingMigration = File(
    '../db/migrations/117_training_catalog_sessions.sql',
  ).readAsStringSync();
  final developmentDatabaseSetup = File('../tools/start-dev-db.ps1')
      .readAsStringSync();
  final registrations = File('lib/src/data/training_registrations.dart')
      .readAsStringSync();
  final sessions = File('lib/src/data/training_sessions.dart')
      .readAsStringSync();

  group('F46 database capacity guard source coverage (NOT RUN)', () {
    test('direct registration seat entries count under the session lock', () {
      final guard = section(
        capacityMigration,
        'CREATE FUNCTION hr.guard_training_registration_capacity()',
        'REVOKE ALL ON FUNCTION hr.guard_training_registration_capacity()',
      );
      final seatCount = section(
        guard,
        'SELECT count(*) INTO seat_count',
        'IF seat_count >= seat_capacity THEN',
      );

      expect(
        guard,
        contains("NEW.status NOT IN ('registered','confirmed')"),
      );
      expect(
        guard,
        contains("OLD.status IN ('registered','confirmed')"),
      );
      expect(guard, contains('FROM hr.training_session s'));
      expect(
        guard,
        contains('s.company_id=NEW.company_id AND s.id=NEW.session_id'),
      );
      expect(guard, contains('IF seat_capacity IS NULL THEN'));
      expect(seatCount, contains('FROM hr.training_registration r'));
      expect(seatCount, contains("r.status IN ('registered','confirmed')"));
      expect(seatCount, isNot(contains('FOR UPDATE')));
      expect(seatCount, isNot(contains('FOR SHARE')));
      expect(guard, contains('IF seat_count >= seat_capacity THEN'));
      expect(guard, contains("USING ERRCODE='P0409'"));
      expect(guard, contains('LANGUAGE plpgsql VOLATILE SECURITY DEFINER'));
      expect(
        capacityMigration,
        contains('BEFORE INSERT OR UPDATE OF status ON hr.training_registration'),
      );
      expect(
        capacityMigration,
        contains('CREATE TRIGGER training_registration_z_capacity_guard'),
      );

      final registrationScope = section(
        employeeScopeMigration,
        'CREATE OR REPLACE FUNCTION hr.guard_training_registration_session_state()',
        'REVOKE ALL ON FUNCTION hr.guard_training_registration_session_state()',
      );
      expectInOrder(registrationScope, [
        'hr.lock_authorized_employee',
        'FROM hr.training_session s',
        'FOR UPDATE',
      ]);
      expect(
        'training_registration_z_capacity_guard'.compareTo(
          'training_registration_session_state_guard',
        ),
        greaterThan(0),
      );
      expect(
        'training_registration_z_capacity_guard'.compareTo(
          'training_registration_transition_guard',
        ),
        greaterThan(0),
      );
      expect(
        originalTrainingMigration,
        contains(
          'CREATE TRIGGER training_registration_transition_guard\n  BEFORE INSERT OR UPDATE ON hr.training_registration',
        ),
      );
      expect(
        registrationLifecycleMigration,
        contains(
          'CREATE TRIGGER training_registration_session_state_guard\n  BEFORE INSERT OR UPDATE ON hr.training_registration',
        ),
      );
      expect(
        developmentDatabaseSetup,
        contains(
          'GRANT SELECT, INSERT, UPDATE ON hr.training_provider, hr.training_instructor, hr.training_course, hr.training_session, hr.training_registration, hr.training_result TO hr_dev_api;',
        ),
      );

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
        'await _lockSession(tx, company, session)',
        '_seatStatuses.contains(status)',
        '_registrationCount(tx, company, session)',
      ]);
      expectInOrder(update, [
        '_lockSession(tx, company, session)',
        '_seatStatuses.contains(status)',
        '_registrationCount(tx, company, session)',
      ]);
    });

    test('session capacity reductions preserve all existing active seats', () {
      final guard = section(
        capacityMigration,
        'CREATE FUNCTION hr.guard_training_session_capacity()',
        'REVOKE ALL ON FUNCTION hr.guard_training_session_capacity()',
      );
      final seatCount = section(
        guard,
        'SELECT count(*) INTO seat_count',
        'IF seat_count > NEW.capacity THEN',
      );

      expect(guard, contains('NEW.capacity IS NULL'));
      expect(
        guard,
        contains('OLD.capacity IS NOT NULL AND NEW.capacity >= OLD.capacity'),
      );
      expect(seatCount, contains('FROM hr.training_registration r'));
      expect(seatCount, contains("r.status IN ('registered','confirmed')"));
      expect(seatCount, isNot(contains('FOR UPDATE')));
      expect(seatCount, isNot(contains('FOR SHARE')));
      expect(guard, contains('IF seat_count > NEW.capacity THEN'));
      expect(guard, contains("USING ERRCODE='P0409'"));
      expect(guard, contains('LANGUAGE plpgsql VOLATILE SECURITY DEFINER'));
      expect(
        capacityMigration,
        contains('BEFORE UPDATE OF capacity ON hr.training_session'),
      );
      expect(
        capacityMigration,
        contains('CREATE TRIGGER training_session_z_capacity_guard'),
      );

      final sessionUpdate = section(
        sessions,
        'Future<Map<String, dynamic>> update({',
        'bool _validTransition(',
      );
      expectInOrder(sessionUpdate, [
        'FOR UPDATE',
        'if (newCapacity != null',
        'hr.training_registration_capacity_count',
      ]);
    });

    test('guards remain additive and protected from direct function execution', () {
      expect(
        capacityMigration,
        contains('CREATE FUNCTION hr.guard_training_registration_capacity()'),
      );
      expect(
        capacityMigration,
        contains('CREATE FUNCTION hr.guard_training_session_capacity()'),
      );
      expect(
        capacityMigration,
        contains(
          'REVOKE ALL ON FUNCTION hr.guard_training_registration_capacity() FROM PUBLIC;',
        ),
      );
      expect(
        capacityMigration,
        contains(
          'REVOKE ALL ON FUNCTION hr.guard_training_session_capacity() FROM PUBLIC;',
        ),
      );
      expect(capacityMigration, isNot(contains('CREATE TABLE')));
      expect(capacityMigration, isNot(contains('ALTER TABLE')));
    });
  });
}

void expectInOrder(String source, List<String> markers) {
  var previous = -1;
  for (final marker in markers) {
    final next = source.indexOf(marker, previous + 1);
    expect(next, greaterThan(previous), reason: 'Expected source order: $marker');
    previous = next;
  }
}
