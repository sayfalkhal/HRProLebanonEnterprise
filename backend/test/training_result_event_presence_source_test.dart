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
  final resultApi = File('lib/src/data/training_results.dart').readAsStringSync();
  final fixtureSource = File('test/training_catalog_source_test.dart')
      .readAsStringSync();
  final originalMigration = File(
    '../db/migrations/117_training_catalog_sessions.sql',
  ).readAsStringSync();
  final migration = File(
    '../db/migrations/145_training_result_event_presence.sql',
  ).readAsStringSync();

  group('F46 result event presence source coverage (NOT RUN)', () {
    test('API keeps result writes and matching events in one transaction', () {
      final create = section(
        resultApi,
        'Future<Map<String, dynamic>> create({',
        'Future<Map<String, dynamic>> recordAttendance({',
      );
      expectInOrder(create, [
        'return pool.runTx((tx) async {',
        'INSERT INTO hr.training_result',
        'await _event(',
        "type: 'result_created'",
      ]);
      final mutation = section(
        resultApi,
        'Future<Map<String, dynamic>> _mutateExisting({',
        'Future<_RegistrationScope> _registrationScope(',
      );
      expectInOrder(mutation, [
        '=> pool.runTx((tx) async {',
        'final row = await update(tx, scope);',
        'await _event(',
      ]);
      expect(resultApi, contains("eventType: 'attendance_recorded'"));
      expect(resultApi, contains("eventType: 'follow_up_changed'"));
      expect(resultApi, contains("eventType: 'result_reviewed'"));
      expect(resultApi, contains('withinTransaction: tx'));
    });

    test('deferred database guard requires expected type, actor and version', () {
      final guard = section(
        migration,
        'CREATE FUNCTION hr.guard_training_result_event_presence()',
        'REVOKE ALL ON FUNCTION hr.guard_training_result_event_presence()',
      );
      expect(guard, contains('IF NEW.session_id IS NULL THEN'));
      expect(guard, contains("WHEN 'created' THEN 'result_created'"));
      expect(guard, contains("WHEN 'attendance' THEN 'attendance_recorded'"));
      expect(guard, contains("WHEN 'follow_up' THEN 'follow_up_changed'"));
      expect(guard, contains("WHEN 'review' THEN 'result_reviewed'"));
      expect(guard, contains('e.company_id=NEW.company_id'));
      expect(guard, contains('e.result_id=NEW.id'));
      expect(guard, contains('e.resource_version=NEW.version'));
      expect(guard, contains('e.event_type=expected_event_type'));
      expect(guard, contains('e.actor_id=NEW.last_changed_by'));
      expect(guard, contains('IF expected_event_type IS NULL OR NOT EXISTS'));
      expect(guard, contains("USING ERRCODE='P0409'"));
      expect(guard, contains('SECURITY DEFINER'));
      expect(guard, contains('SET search_path=pg_catalog,hr'));
      expect(
        migration,
        contains('REVOKE ALL ON FUNCTION hr.guard_training_result_event_presence() FROM PUBLIC;'),
      );
      expect(
        migration,
        contains(
          'CREATE CONSTRAINT TRIGGER training_result_event_presence\n  AFTER INSERT OR UPDATE ON hr.training_result\n  DEFERRABLE INITIALLY DEFERRED',
        ),
      );
      expect(
        migration,
        contains(
          'FOR EACH ROW EXECUTE FUNCTION hr.guard_training_result_event_presence();',
        ),
      );
      expect(
        originalMigration,
        contains(
          'CREATE UNIQUE INDEX training_event_result_version_unique\n  ON hr.training_event(company_id,result_id,resource_version)\n  WHERE result_id IS NOT NULL;',
        ),
      );
      expect(migration, isNot(contains('CREATE TABLE')));
      expect(migration, isNot(contains('ALTER TABLE')));
    });

    test('successful direct result fixtures append their version-one events', () {
      expectInOrder(
        fixtureSource,
        [
          'resultA = (await tx.execute(',
          'resultB = (await tx.execute(',
          "'result_created',1),",
          "'result_created',1)",
        ],
      );
      final directResultCase = section(
        fixtureSource,
        'final validResultInsert = await runtime.runTx((tx) async {',
        'final invitedResultCode = await sqlState(',
      );
      expectInOrder(directResultCase, [
        'await setActor(tx, attendanceActor);',
        'INSERT INTO hr.training_result',
        'resultC = inserted.single.first as String;',
        'await tx.execute(',
        'INSERT INTO hr.training_event',
        "'result_created',1",
      ]);
      expect(fixtureSource, contains('CAST(@result_a AS uuid)'));
      expect(fixtureSource, contains('CAST(@result_b AS uuid)'));
      expect(fixtureSource, contains("'result_created',1"));
    });
  });
}
