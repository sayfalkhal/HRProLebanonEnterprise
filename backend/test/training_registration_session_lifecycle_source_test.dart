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
  final data = File('lib/src/data/training_registrations.dart')
      .readAsStringSync();
  final lifecycle = File('../db/migrations/130_training_registration_session_state.sql')
      .readAsStringSync();
  final originalMigration = File('../db/migrations/117_training_catalog_sessions.sql')
      .readAsStringSync();

  group('F46 registration/session lifecycle source coverage (NOT RUN)', () {
    test('draft invite and scheduled create statuses are explicit and closed sessions fail closed', () {
      final create = section(
        data,
        'Future<Map<String, dynamic>> create({',
        'Future<Map<String, dynamic>> update({',
      );
      expect(create, contains("permission: 'training.enroll'"));
      expect(create, contains("scopePermissions: const ['training.enroll']"));
      expect(create, contains('final locked = await _lockSession(tx, company, session)'));
      expect(create, contains("(locked.status == 'draft' && status == 'invited')"));
      expect(create, contains("(locked.status == 'scheduled'"));
      expect(create, contains("status == 'invited' || status == 'registered'"));
      expect(create, contains('if (!canCreateRegistration)'));
      expect(create, contains('throw const OperationConflict()'));
      expect(create, isNot(contains("status == 'confirmed'")));
      expect(create.indexOf('_lockSession(tx, company, session)'), isNonNegative);
      expect(
        create.indexOf('INSERT INTO hr.training_registration'),
        greaterThan(create.indexOf('_lockSession(tx, company, session)')),
      );

      final insertGuard = section(
        lifecycle,
        "IF TG_OP='INSERT' THEN",
        '  -- Cancellation remains available',
      );
      expect(insertGuard, contains("session_status='draft' AND NEW.status='invited'"));
      expect(insertGuard, contains("session_status='scheduled'"));
      expect(insertGuard, contains("NEW.status IN ('invited','registered')"));
      expect(insertGuard, isNot(contains("NEW.status='confirmed'")));
      expect(insertGuard, contains('RAISE EXCEPTION'));
      expect(originalMigration, contains("NEW.status NOT IN ('invited','registered')"));
    });

    test('registered creates and all promotions into seat states check capacity', () {
      expect(data, contains("static const _seatStatuses = {'registered', 'confirmed'};"));
      final create = section(
        data,
        'Future<Map<String, dynamic>> create({',
        'Future<Map<String, dynamic>> update({',
      );
      expect(create, contains('if (_seatStatuses.contains(status) && locked.capacity != null)'));
      expect(create, contains('final count = await _registrationCount(tx, company, session)'));
      expect(create, contains('if (count >= locked.capacity!) throw const OperationConflict()'));
      final databaseCount = section(
        originalMigration,
        'CREATE FUNCTION hr.training_registration_capacity_count(',
        'REVOKE ALL ON FUNCTION hr.training_registration_capacity_count',
      );
      expect(databaseCount, contains("status IN ('registered','confirmed')"));

      final update = section(
        data,
        'Future<Map<String, dynamic>> update({',
        'Future<_SessionSnapshot> _lockSession(',
      );
      expect(update, contains('if (!_seatStatuses.contains(previousStatus) &&'));
      expect(update, contains('_seatStatuses.contains(status) && lockedSession.capacity != null'));
      expect(update, contains('final count = await _registrationCount(tx, company, session)'));
      expect(update, contains('if (count >= lockedSession.capacity!) throw const OperationConflict()'));
    });

    test('only the existing status transition map remains available for updates', () {
      final transitions = section(
        data,
        'static const _transitions = {',
        'Future<Map<String, dynamic>> list({',
      );
      expect(transitions, contains("'invited': {'registered', 'confirmed', 'cancelled', 'waitlisted'}"));
      expect(transitions, contains("'registered': {'confirmed', 'cancelled', 'waitlisted'}"));
      expect(transitions, contains("'confirmed': {'cancelled'}"));
      expect(transitions, contains("'waitlisted': {'registered', 'confirmed', 'cancelled'}"));

      final update = section(
        data,
        'Future<Map<String, dynamic>> update({',
        'Future<_SessionSnapshot> _lockSession(',
      );
      expect(update, contains('!(_transitions[previousStatus]?.contains(status) ?? false)'));
      expect(update, contains("if (status != 'cancelled' && lockedSession.status != 'scheduled')"));
      expect(update, contains("event: 'registration_changed'"));
      expect(update, contains('operations.apply('));
      expect(update, contains("'training.registration.change', registration, version, status"));
    });

    test('cancellation remains a safe cleanup transition after session closure', () {
      final update = section(
        data,
        'Future<Map<String, dynamic>> update({',
        'Future<_SessionSnapshot> _lockSession(',
      );
      expect(update, contains("if (status != 'cancelled' && lockedSession.status != 'scheduled')"));
      final trigger = section(
        lifecycle,
        'CREATE FUNCTION hr.guard_training_registration_session_state()',
        'REVOKE ALL ON FUNCTION hr.guard_training_registration_session_state() FROM PUBLIC;',
      );
      expect(trigger, contains("IF NEW.status='cancelled' THEN"));
      expect(trigger, contains('RETURN NEW;'));
      expect(trigger, contains("IF session_status='scheduled' THEN"));
      expect(trigger, contains('live enrollment changes require a scheduled session'));
    });

    test('API locks the exact registration then exact parent session before mutation', () {
      final update = section(
        data,
        'Future<Map<String, dynamic>> update({',
        'Future<_SessionSnapshot> _lockSession(',
      );
      final registrationLock = update.indexOf('FROM hr.training_registration');
      final sessionLock = update.indexOf('_lockSession(tx, company, session)');
      expect(registrationLock, isNonNegative);
      expect(sessionLock, greaterThan(registrationLock));
      expect(update, contains('AND id=CAST(@registration AS uuid)'));
      expect(update, contains('FOR UPDATE'));

      final lockSession = section(
        data,
        'Future<_SessionSnapshot> _lockSession(',
        'Future<void> _requireEnrollScope(',
      );
      expect(lockSession, contains('WHERE company_id=CAST(@company AS uuid) AND id=CAST(@session AS uuid)'));
      expect(lockSession, contains('FOR UPDATE'));
    });

    test('concurrent creates serialize at parent and precheck duplicate without child-row lock', () {
      final trigger = section(
        lifecycle,
        'CREATE FUNCTION hr.guard_training_registration_session_state()',
        'REVOKE ALL ON FUNCTION hr.guard_training_registration_session_state() FROM PUBLIC;',
      );
      final parentLock = trigger.indexOf('FOR UPDATE');
      final duplicateCheck = trigger.indexOf('IF EXISTS (SELECT 1 FROM hr.training_registration r');
      expect(parentLock, isNonNegative);
      expect(duplicateCheck, greaterThan(parentLock));

      final duplicateGuard = section(
        trigger,
        'IF EXISTS (SELECT 1 FROM hr.training_registration r',
        'END IF;',
      );
      expect(duplicateGuard, contains('r.company_id=NEW.company_id'));
      expect(duplicateGuard, contains('r.session_id=NEW.session_id'));
      expect(duplicateGuard, contains('r.employee_id=NEW.employee_id'));
      expect(duplicateGuard, isNot(contains('FOR UPDATE')));
      expect(duplicateGuard, contains("USING ERRCODE='23505'"));
      expect(originalMigration, contains('UNIQUE(company_id,session_id,employee_id)'));
    });

    test('additive DB trigger serializes direct writes and preserves RLS transition guard', () {
      final trigger = section(
        lifecycle,
        'CREATE FUNCTION hr.guard_training_registration_session_state()',
        'REVOKE ALL ON FUNCTION hr.guard_training_registration_session_state() FROM PUBLIC;',
      );
      expect(trigger, contains('SECURITY DEFINER'));
      expect(trigger, contains('SET search_path=pg_catalog,hr'));
      expect(trigger, contains('WHERE s.company_id=NEW.company_id AND s.id=NEW.session_id'));
      expect(trigger, contains('FOR UPDATE'));
      expect(trigger, contains("USING ERRCODE='P0409'"));
      expect(lifecycle, contains('BEFORE INSERT OR UPDATE ON hr.training_registration'));
      expect(originalMigration, contains('CREATE TRIGGER training_registration_transition_guard'));
      expect(originalMigration, contains('CREATE POLICY training_registration_create'));
      expect(originalMigration, contains('CREATE POLICY training_registration_update'));
      expect(lifecycle, isNot(contains('CREATE TABLE')));
    });
  });
}
