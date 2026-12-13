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
  final request = File('lib/src/infrastructure/training_sessions_request.dart')
      .readAsStringSync();
  final data = File('lib/src/data/training_sessions.dart').readAsStringSync();
  final originalMigration = File(
    '../db/migrations/117_training_catalog_sessions.sql',
  ).readAsStringSync();
  final capacityMigration = File(
    '../db/migrations/142_training_capacity_write_guards.sql',
  ).readAsStringSync();
  final migration = File(
    '../db/migrations/144_training_session_status_transition_guard.sql',
  ).readAsStringSync();
  final devDatabaseSetup = File('../tools/start-dev-db.ps1').readAsStringSync();

  group('F46 session status transition source coverage (NOT RUN)', () {
    test('API create/update state machine remains the approved contract', () {
      expect(
        request,
        contains("static const _createStatuses = {'draft', 'scheduled'};"),
      );
      expect(
        request,
        contains(
          "static const _updateStatuses = {\n    'draft', 'scheduled', 'cancelled', 'completed',\n  };",
        ),
      );
      final parseFields = section(
        request,
        'Future<Map<String, dynamic>> _parseFields(',
        'Future<Map<String, dynamic>> _body(',
      );
      expect(
        parseFields,
        contains('(create ? _createStatuses : _updateStatuses).contains(status)'),
      );
      final transition = section(
        data,
        'bool _validTransition(String from, String to) {',
        'Future<Map<String, bool>> _capabilities(',
      );
      expect(transition, contains('if (from == to) return true;'));
      expect(
        transition,
        contains("'draft' => to == 'scheduled' || to == 'cancelled'"),
      );
      expect(
        transition,
        contains("'scheduled' => to == 'cancelled' || to == 'completed'"),
      );
      expect(transition, contains("_ => false"));
    });

    test('database insert/update guards match API status transitions', () {
      final guard = section(
        migration,
        'CREATE FUNCTION hr.guard_training_session_status_transition()',
        'REVOKE ALL ON FUNCTION hr.guard_training_session_status_transition()',
      );
      expect(guard, contains("NEW.status NOT IN ('draft','scheduled')"));
      expect(
        guard,
        contains("OLD.status='draft' AND NEW.status IN ('scheduled','cancelled')"),
      );
      expect(
        guard,
        contains("OLD.status='scheduled' AND NEW.status IN ('cancelled','completed')"),
      );
      expect(guard, contains('IF NEW.status=OLD.status THEN'));
      expect(guard, contains('RETURN NEW;'));
      expect(guard, contains('USING ERRCODE=\'P0409\''));
      expect(guard, contains('SECURITY DEFINER'));
      expect(guard, contains('SET search_path=pg_catalog,hr'));
      expect(
        migration,
        contains(
          'CREATE TRIGGER training_session_zz_status_transition_guard\n  BEFORE INSERT OR UPDATE OF status ON hr.training_session',
        ),
      );
      expect(
        migration,
        contains(
          'REVOKE ALL ON FUNCTION hr.guard_training_session_status_transition() FROM PUBLIC;',
        ),
      );
      expect(
        'training_session_zz_status_transition_guard'.compareTo(
          'training_session_version_guard',
        ),
        greaterThan(0),
      );
      expect(
        'training_session_zz_status_transition_guard'.compareTo(
          'training_session_z_capacity_guard',
        ),
        greaterThan(0),
      );
      expect(
        originalMigration,
        contains(
          'CREATE TRIGGER training_session_version_guard BEFORE INSERT OR UPDATE',
        ),
      );
      expect(
        capacityMigration,
        contains('CREATE TRIGGER training_session_z_capacity_guard'),
      );
    });

    test('direct DML path is authorized but cannot bypass the lifecycle', () {
      final createPolicy = section(
        originalMigration,
        'CREATE POLICY training_session_create ON hr.training_session FOR INSERT',
        'CREATE POLICY training_session_update ON hr.training_session FOR UPDATE',
      );
      final updatePolicy = section(
        originalMigration,
        'CREATE POLICY training_session_update ON hr.training_session FOR UPDATE',
        'CREATE POLICY training_session_instructor_read',
      );
      expect(
        originalMigration,
        contains(
          'CREATE POLICY training_session_update ON hr.training_session FOR UPDATE',
        ),
      );
      expect(
        originalMigration,
        contains(
          'CREATE POLICY training_session_create ON hr.training_session FOR INSERT',
        ),
      );
      expect(
        createPolicy,
        contains(
          'WITH CHECK (created_by=hr.actor_id() AND (branch_id IS NULL\n    AND hr.can_access(company_id,\'training.manage\')\n    OR branch_id IS NOT NULL\n    AND hr.can_access_branch(company_id,branch_id,\'training.manage\')))',
        ),
      );
      expect(
        updatePolicy,
        contains(
          'USING (branch_id IS NULL\n    AND hr.can_access(company_id,\'training.manage\')\n    OR branch_id IS NOT NULL\n    AND hr.can_access_branch(company_id,branch_id,\'training.manage\'))',
        ),
      );
      expect(
        updatePolicy,
        contains(
          'WITH CHECK (branch_id IS NULL\n    AND hr.can_access(company_id,\'training.manage\')\n    OR branch_id IS NOT NULL\n    AND hr.can_access_branch(company_id,branch_id,\'training.manage\'))',
        ),
      );
      expect(
        devDatabaseSetup,
        contains(
          'GRANT SELECT, INSERT, UPDATE ON hr.training_provider, hr.training_instructor, hr.training_course, hr.training_session, hr.training_registration, hr.training_result TO hr_dev_api;',
        ),
      );
      final versionGuard = section(
        originalMigration,
        'CREATE FUNCTION hr.guard_training_catalog_version()',
        'REVOKE ALL ON FUNCTION hr.guard_training_catalog_version()',
      );
      expect(versionGuard, contains('NEW.version<>OLD.version+1'));
      expect(versionGuard, isNot(contains('valid_transition')));
      expect(versionGuard, isNot(contains("OLD.status='draft'")));
      expect(migration, isNot(contains('CREATE TABLE')));
      expect(migration, isNot(contains('ALTER TABLE')));
    });
  });
}
