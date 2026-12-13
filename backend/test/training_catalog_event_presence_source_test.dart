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
  final migration = File(
    '../db/migrations/146_training_catalog_event_presence.sql',
  ).readAsStringSync();
  final originalMigration = File(
    '../db/migrations/117_training_catalog_sessions.sql',
  ).readAsStringSync();
  final catalog = File('lib/src/data/training_catalog.dart').readAsStringSync();
  final instructors = File('lib/src/data/training_instructors.dart')
      .readAsStringSync();
  final sessions = File('lib/src/data/training_sessions.dart').readAsStringSync();
  final registrations = File('lib/src/data/training_registrations.dart')
      .readAsStringSync();
  final fixtures = File('test/training_catalog_source_test.dart').readAsStringSync();

  group('F46 catalog/session/registration event presence source coverage (NOT RUN)', () {
    test('database maps each version kind to the matching event target/type', () {
      final guard = section(
        migration,
        'CREATE FUNCTION hr.guard_training_catalog_event_presence()',
        'REVOKE ALL ON FUNCTION hr.guard_training_catalog_event_presence()',
      );
      expect(guard, contains('resource_company uuid := NEW.company_id'));
      expect(guard, contains('resource_id uuid := NEW.id'));
      expect(guard, contains('v_resource_version integer := NEW.version'));
      expect(guard, contains('resource_actor uuid := NEW.last_changed_by'));
      expect(guard, contains('resource_kind text := NEW.last_change_kind'));
      for (final mapping in const [
        "WHEN 'created' THEN 'provider_created'",
        "WHEN 'changed' THEN 'provider_changed'",
        "WHEN 'created' THEN 'instructor_created'",
        "WHEN 'changed' THEN 'instructor_changed'",
        "WHEN 'created' THEN 'course_created'",
        "WHEN 'changed' THEN 'course_changed'",
        "WHEN 'created' THEN 'session_created'",
        "WHEN 'changed' THEN 'session_changed'",
        "WHEN 'invited' THEN 'registration_invited'",
        "WHEN 'created' THEN 'registration_created'",
        "WHEN 'changed' THEN 'registration_changed'",
      ]) {
        expect(guard, contains(mapping));
      }
      expect(guard, contains('e.company_id=resource_company'));
      expect(guard, contains('e.resource_version=v_resource_version'));
      expect(guard, contains('e.event_type=expected_event_type'));
      expect(guard, contains('e.actor_id=resource_actor'));
      expect(guard, contains("TG_TABLE_NAME='training_provider' AND e.provider_id=resource_id"));
      expect(guard, contains("TG_TABLE_NAME='training_instructor' AND e.instructor_id=resource_id"));
      expect(guard, contains("TG_TABLE_NAME='training_course' AND e.course_id=resource_id"));
      expect(guard, contains("TG_TABLE_NAME='training_session' AND e.session_id=resource_id"));
      expect(guard, contains("TG_TABLE_NAME='training_registration' AND e.registration_id=resource_id"));
      expect(guard, contains('IF expected_event_type IS NULL OR NOT EXISTS'));
      expect(guard, contains("USING ERRCODE='P0409'"));
      expect(guard, contains('SECURITY DEFINER'));
      expect(guard, contains('SET search_path=pg_catalog,hr'));
      final catalogVersion = section(
        originalMigration,
        'CREATE FUNCTION hr.guard_training_catalog_version()',
        'REVOKE ALL ON FUNCTION hr.guard_training_catalog_version()',
      );
      expect(catalogVersion, contains("NEW.last_change_kind:='created'"));
      expect(catalogVersion, contains("NEW.last_change_kind:='changed'"));
      expect(catalogVersion, contains('NEW.last_changed_by:=hr.actor_id()'));
      final registrationTransition = section(
        originalMigration,
        'CREATE FUNCTION hr.guard_training_registration_transition()',
        'REVOKE ALL ON FUNCTION hr.guard_training_registration_transition()',
      );
      expect(
        registrationTransition,
        contains("NEW.last_change_kind:=CASE WHEN NEW.status='invited' THEN 'invited' ELSE 'created' END"),
      );
      expect(registrationTransition, contains("NEW.last_change_kind:='changed'"));
      expect(registrationTransition, contains('NEW.last_changed_by:=hr.actor_id()'));
      final resourceDefinitions = <String>[
        section(
          originalMigration,
          'CREATE TABLE hr.training_provider (',
          'CREATE TABLE hr.training_instructor',
        ),
        section(
          originalMigration,
          'CREATE TABLE hr.training_instructor (',
          'CREATE TABLE hr.training_course',
        ),
        section(
          originalMigration,
          'CREATE TABLE hr.training_course (',
          'CREATE TABLE hr.training_session',
        ),
        section(
          originalMigration,
          'CREATE TABLE hr.training_session (',
          'CREATE TABLE hr.training_session_instructor',
        ),
        section(
          originalMigration,
          'CREATE TABLE hr.training_registration (',
          'CREATE INDEX training_registration_employee_idx',
        ),
      ];
      for (final definition in resourceDefinitions) {
        expect(definition, contains('company_id uuid NOT NULL'));
        expect(definition, contains('id uuid NOT NULL'));
        expect(definition, contains('version integer NOT NULL'));
        expect(definition, contains('last_changed_by uuid NOT NULL'));
        expect(definition, contains('last_change_kind text NOT NULL'));
      }
      expect(
        migration,
        contains('REVOKE ALL ON FUNCTION hr.guard_training_catalog_event_presence() FROM PUBLIC;'),
      );
    });

    test('all five event-backed entities bind deferred row triggers', () {
      for (final binding in const [
        'training_provider',
        'training_instructor',
        'training_course',
        'training_session',
        'training_registration',
      ]) {
        expect(
          migration,
          contains(
            'CREATE CONSTRAINT TRIGGER ${binding}_event_presence\n'
            '  AFTER INSERT OR UPDATE ON hr.$binding\n'
            '  DEFERRABLE INITIALLY DEFERRED\n'
            '  FOR EACH ROW EXECUTE FUNCTION hr.guard_training_catalog_event_presence();',
          ),
        );
      }
      for (final index in const [
        'training_event_provider_version_unique\n'
            '  ON hr.training_event(company_id,provider_id,resource_version)\n'
            '  WHERE provider_id IS NOT NULL;',
        'training_event_instructor_version_unique\n'
            '  ON hr.training_event(company_id,instructor_id,resource_version)\n'
            '  WHERE instructor_id IS NOT NULL;',
        'training_event_course_version_unique\n'
            '  ON hr.training_event(company_id,course_id,resource_version)\n'
            '  WHERE course_id IS NOT NULL;',
        'training_event_session_version_unique\n'
            '  ON hr.training_event(company_id,session_id,resource_version)\n'
            '  WHERE session_id IS NOT NULL;',
        'training_event_registration_version_unique\n'
            '  ON hr.training_event(company_id,registration_id,resource_version)\n'
            '  WHERE registration_id IS NOT NULL;',
      ]) {
        expect(originalMigration, contains('CREATE UNIQUE INDEX $index'));
      }
      expect(migration, isNot(contains('CREATE TABLE')));
      expect(migration, isNot(contains('ALTER TABLE')));
    });

    test('APIs write each resource and its event in the same operation transaction', () {
      final providerCreate = section(
        catalog,
        'Future<Map<String, dynamic>> createProvider({',
        'Future<Map<String, dynamic>> updateProvider({',
      );
      expectInOrder(providerCreate, [
        'mutate: (tx) async {',
        'INSERT INTO hr.training_provider',
        'await _event(',
        "'provider_created'",
      ]);
      final courseCreate = section(
        catalog,
        'Future<Map<String, dynamic>> createCourse({',
        'Future<Map<String, dynamic>> updateCourse({',
      );
      expectInOrder(courseCreate, [
        'mutate: (tx) async {',
        'INSERT INTO hr.training_course',
        'await _event(',
        "'course_created'",
      ]);
      final instructorCreate = section(
        instructors,
        'Future<Map<String, dynamic>> create({',
        'Future<Map<String, dynamic>> update({',
      );
      expectInOrder(instructorCreate, [
        'mutate: (tx) async {',
        'INSERT INTO hr.training_instructor',
        'await _event(',
        "'instructor_created'",
      ]);
      final sessionCreate = section(
        sessions,
        'Future<Map<String, dynamic>> create({',
        'Future<Map<String, dynamic>> update({',
      );
      expectInOrder(sessionCreate, [
        'mutate: (tx) async {',
        'INSERT INTO hr.training_session',
        'await _event(',
        "'session_created'",
      ]);
      final registrationCreate = section(
        registrations,
        'Future<Map<String, dynamic>> create({',
        'Future<Map<String, dynamic>> update({',
      );
      expectInOrder(registrationCreate, [
        'mutate: (tx) async {',
        'INSERT INTO hr.training_registration',
        'await _event(',
      ]);
      expect(registrationCreate, contains("? 'registration_invited'"));
      expect(registrationCreate, contains(": 'registration_created'"));
      final providerUpdate = section(
        catalog,
        'Future<Map<String, dynamic>> updateProvider({',
        'Future<List<Map<String, dynamic>>> courses({',
      );
      expectInOrder(providerUpdate, [
        'mutate: (tx) async {',
        'UPDATE hr.training_provider',
        'await _event(',
        "'provider_changed'",
      ]);
      final courseTypeUpdate = section(
        catalog,
        'Future<Map<String, dynamic>> setCourseTypeOnce({',
        'Future<void> _event(',
      );
      expectInOrder(courseTypeUpdate, [
        'mutate: (tx) async {',
        'UPDATE hr.training_course',
        'await _event(',
        "'course_changed'",
      ]);
      final instructorUpdate = section(
        instructors,
        'Future<Map<String, dynamic>> update({',
        'Future<void> _setActor(',
      );
      expectInOrder(instructorUpdate, [
        'mutate: (tx) async {',
        'UPDATE hr.training_instructor',
        'await _event(',
        "'instructor_changed'",
      ]);
      final sessionUpdate = section(
        sessions,
        'Future<Map<String, dynamic>> update({',
        'Future<_SessionSnapshot> _lockSession(',
      );
      expectInOrder(sessionUpdate, [
        'mutate: (tx) async {',
        'UPDATE hr.training_session',
        'await _event(',
        "'session_changed'",
      ]);
      final registrationUpdate = section(
        registrations,
        'Future<Map<String, dynamic>> update({',
        'Future<_SessionSnapshot> _lockSession(',
      );
      expectInOrder(registrationUpdate, [
        'mutate: (tx) async {',
        'UPDATE hr.training_registration',
        'await _event(',
        "event: 'registration_changed'",
      ]);
    });

    test('successful direct fixture writes append matching events before commit', () {
      final setup = section(
        fixtures,
        "companyB = (await owner.execute(",
        'final api = Api(',
      );
      expect(setup, contains('await owner.runTx((tx) async {'));
      final seed = section(
        fixtures,
        'provider = (await tx.execute(',
        'legacyTraining = (await tx.execute(',
      );
      expectInOrder(seed, [
        'INSERT INTO hr.training_provider',
        'INSERT INTO hr.training_course',
        'INSERT INTO hr.training_session',
        'INSERT INTO hr.training_registration',
        'INSERT INTO hr.training_event(company_id,provider_id,instructor_id,',
        "'provider_created',1",
        "'course_created',1",
        "'session_created',1",
        "'registration_created',1",
        "'registration_invited',1",
      ]);
      expect(seed, contains('CAST(@registration_e AS uuid)'));
      expect(seed, contains("'registration_created',1)"));

      final foreignProvider = section(
        fixtures,
        'final foreignProvider = await owner.runTx((tx) async {',
        'try {\n          final beforeForeignReference',
      );
      expectInOrder(foreignProvider, [
        'INSERT INTO hr.training_provider',
        'INSERT INTO hr.training_event',
        "'provider_created',1",
        'return id;',
      ]);

      final confirmedRegistration = section(
        fixtures,
        'final confirmed = await runtime.runTx((tx) async {',
        'final invalidTransitionCode = await sqlState(',
      );
      expectInOrder(confirmedRegistration, [
        'UPDATE hr.training_registration',
        'INSERT INTO hr.training_event',
        "'registration_changed',2",
      ]);

      final registrationProgress = section(
        fixtures,
        'final registrationProgress = await runtime.runTx((tx) async {',
        'final validResultInsert = await runtime.runTx(',
      );
      expectInOrder(registrationProgress, [
        "status='registered'",
        "'registration_changed',2",
        "status='confirmed'",
        "'registration_changed',3",
      ]);

      final providerUpdate = section(
        fixtures,
        'final updated = await runtime.runTx((tx) async {',
        'final eventRewriteCode = await sqlState(',
      );
      expectInOrder(providerUpdate, [
        'UPDATE hr.training_provider',
        'INSERT INTO hr.training_event',
        "'provider_changed',2",
      ]);
    });
  });
}
