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
  final catalog = File('lib/src/data/training_catalog.dart').readAsStringSync();
  final sessions = File('lib/src/data/training_sessions.dart').readAsStringSync();
  final request = File('lib/src/infrastructure/training_catalog_request.dart')
      .readAsStringSync();
  final sessionRequest =
      File('lib/src/infrastructure/training_sessions_request.dart')
          .readAsStringSync();
  final migration = File('../db/migrations/129_training_course_type_snapshot.sql')
      .readAsStringSync();
  final previousMigration = File('../db/migrations/117_training_catalog_sessions.sql')
      .readAsStringSync();

  group('F46 training type and session snapshot source coverage (NOT RUN)', () {
    test('migration adds constrained nullable types without rewriting legacy rows', () {
      expect(migration, contains('ALTER TABLE hr.training_course'));
      expect(migration, contains('ALTER TABLE hr.training_session'));
      expect(migration, contains("training_type IN ('internal','external','other')"));
      expect(migration, isNot(contains('training_type text NOT NULL')));
      expect(migration, isNot(contains('UPDATE hr.training_course')));
      expect(migration, isNot(contains('UPDATE hr.training_session')));
      expect(previousMigration, contains('CREATE TABLE hr.training_course'));
      expect(previousMigration, isNot(contains('training_type')));
    });

    test('course creation requires an explicit allowed type and persists it', () {
      expect(request, contains("static const _trainingTypes = {'internal', 'external', 'other'};"));
      final createRoute = section(
        request,
        "if (request.method == 'POST' && id == null) {",
        "if (request.method == 'PATCH' && resource == 'courses'",
      );
      expect(createRoute, contains("'training_type'"));
      expect(createRoute, contains('trainingType: _trainingType(body)'));
      expect(request, contains("if (!_trainingTypes.contains(value))"));

      final create = section(
        catalog,
        'Future<Map<String, dynamic>> createCourse({',
        'Future<Map<String, dynamic>> setCourseTypeOnce({',
      );
      expect(create, contains('operations.apply('));
      expect(create, contains('company: company'));
      expect(create, contains("permission: 'training.manage'"));
      expect(create, contains('trainingType'));
      expect(create, contains('status,training_type,created_by'));
      expect(create, contains("'training_type': row[13]"));
    });

    test('legacy course type can be set once through the exact dedicated route', () {
      final route = section(
        request,
        "if (request.method == 'PATCH' && resource == 'courses' &&",
        "if (request.method == 'PATCH' && resource == 'providers'",
      );
      expect(request, contains('(\$directoryUuid)(?:/(type))?)?'));
      expect(request, contains('match.end != request.uri.path.length'));
      expect(route, contains("_keys(body, const {'training_type'})"));
      expect(route, contains("action == 'type'"));
      expect(route, contains('if (request.uri.hasQuery)'));
      expect(route, contains('operation: operationId(request)'));
      expect(route, contains('version: expectedVersion(request)'));
      expect(route, contains('catalog.setCourseTypeOnce('));

      final setType = section(
        catalog,
        'Future<Map<String, dynamic>> setCourseTypeOnce({',
        'Future<',
      );
      expect(setType, contains('operations.apply('));
      expect(setType, contains('operation: operation'));
      expect(setType, contains("permission: 'training.manage'"));
      expect(setType, contains("'training.course.set_type_once'"));
      expect(setType, contains("'training.course.set_type_once', course, version, trainingType"));
      expect(setType, contains('FOR UPDATE'));
      expect(setType, contains('WHERE company_id=CAST(@company AS uuid)'));
      expect(setType, contains('AND id=CAST(@course AS uuid)'));
      expect(setType, contains('parameters: {\'company\': company,\'course\': course}'));
      expect(setType, contains('locked.single[0] != version'));
      expect(setType, contains('locked.single[1] != null'));
      expect(setType, contains('AND version=@version AND training_type IS NULL'));
      expect(setType, contains("'course_changed'"));
    });

    test('type assignment fails after any session or result exists', () {
      final setType = section(
        catalog,
        'Future<Map<String, dynamic>> setCourseTypeOnce({',
        'Future<',
      );
      expect(setType, contains('FROM hr.training_session s'));
      expect(setType, contains('JOIN hr.training_session s'));
      expect(setType, contains('FROM hr.training_result r'));
      expect(setType, contains('if (existing.single[0] == true) throw const OperationConflict()'));
      final trigger = section(
        migration,
        'CREATE FUNCTION hr.guard_training_course_type()',
        'REVOKE ALL ON FUNCTION hr.guard_training_course_type() FROM PUBLIC;',
      );
      expect(trigger, contains('OLD.training_type IS NOT NULL'));
      expect(trigger, contains('NEW.version<>OLD.version+1'));
      expect(trigger, contains('hr.actor_id()'));
      expect(trigger, contains("'training.manage'"));
      expect(trigger, contains('hr.training_session'));
      expect(trigger, contains('hr.training_result'));
    });

    test('course list only advertises eligible one-time type assignment', () {
      final list = section(
        catalog,
        'Future<List<Map<String, dynamic>>> courses({',
        'Future<Map<String, dynamic>> createCourse({',
      );
      expect(list, contains("hr.can_access(company_id,'training.manage')"));
      expect(list, contains('training_type IS NULL'));
      expect(list, contains('NOT EXISTS (SELECT 1 FROM hr.training_session s'));
      expect(list, contains('NOT EXISTS (SELECT 1 FROM hr.training_result r'));
      expect(list, contains('AS can_set_type'));
      expect(list, contains('WHERE company_id=CAST(@company AS uuid)'));
      expect(catalog, contains("'can_set_type': row[14]"));
    });

    test('database derives each new session snapshot from its exact company course', () {
      final trigger = section(
        migration,
        'CREATE FUNCTION hr.snapshot_training_session_type()',
        'REVOKE ALL ON FUNCTION hr.snapshot_training_session_type() FROM PUBLIC;',
      );
      expect(trigger, contains('IF TG_OP=\'INSERT\' THEN'));
      expect(trigger, contains('WHERE c.company_id=NEW.company_id AND c.id=NEW.course_id'));
      expect(trigger, contains('FOR SHARE'));
      expect(trigger, contains('IF NOT FOUND OR v_training_type IS NULL'));
      expect(trigger, contains('NEW.training_type:=v_training_type'));
      expect(trigger, contains('NEW.training_type IS DISTINCT FROM OLD.training_type'));

      final create = section(
        sessions,
        'Future<Map<String, dynamic>> create({',
        'Future<Map<String, dynamic>> update({',
      );
      expect(create, contains('INSERT INTO hr.training_session'));
      expect(create, contains("scopePermissions: const ['training.manage']"));
      expect(create, contains('RETURNING id::text,course_id::text'));
      expect(create, contains('updated_at::text,training_type'));
      expect(create, isNot(contains('fields[\'training_type\']')));
      expect(sessions, contains("'training_type': row[12]"));

      final acceptedFields = section(
        sessionRequest,
        'static const _fields = {',
        '};',
      );
      expect(acceptedFields, contains("'course_id'"));
      expect(acceptedFields, isNot(contains('training_type')));
      expect(sessionRequest, contains('body.keys.toSet().difference(_fields)'));
    });

    test('course reassignment refreshes type only for an unused draft session', () {
      final trigger = section(
        migration,
        'CREATE FUNCTION hr.snapshot_training_session_type()',
        'REVOKE ALL ON FUNCTION hr.snapshot_training_session_type() FROM PUBLIC;',
      );
      expect(trigger, contains('ELSIF NEW.course_id IS DISTINCT FROM OLD.course_id THEN'));
      expect(trigger, contains("OLD.status IS DISTINCT FROM 'draft'"));
      expect(trigger, contains("NEW.status IS DISTINCT FROM 'draft'"));
      expect(trigger, contains('hr.training_registration'));
      expect(trigger, contains('hr.training_result'));
      expect(trigger, contains('WHERE c.company_id=NEW.company_id AND c.id=NEW.course_id'));
      expect(trigger, contains('NEW.training_type:=v_training_type'));

      final update = section(
        sessions,
        'Future<Map<String, dynamic>> update({',
        'Future<Map<String, dynamic>>',
      );
      expect(update, contains("'training.session.update'"));
      expect(update, contains('course_id=CAST(@course AS uuid)'));
      expect(update, contains("'session_changed'"));
    });

    test('course type update requires matching event and completed operation receipt', () {
      final eventGuard = section(
        migration,
        'CREATE FUNCTION hr.guard_training_course_type_event()',
        'REVOKE ALL ON FUNCTION hr.guard_training_course_type_event() FROM PUBLIC;',
      );
      expect(eventGuard, contains('SECURITY DEFINER'));
      expect(eventGuard, contains("e.event_type='course_changed'"));
      expect(eventGuard, contains('e.resource_version=NEW.version'));
      expect(eventGuard, contains('e.actor_id=NEW.last_changed_by'));
      expect(eventGuard, contains('e.company_id=NEW.company_id'));
      expect(eventGuard, contains('o.operation_id=nullif(current_setting'));
      expect(eventGuard, contains('o.company_id=NEW.company_id'));
      expect(eventGuard, contains("o.permission='training.manage'"));
      expect(eventGuard, contains('o.response IS NOT NULL'));
      expect(migration, contains('DEFERRABLE INITIALLY DEFERRED'));
    });
  });
}
