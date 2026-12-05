import 'dart:io';

import 'package:test/test.dart';

void main() {
  final migration = File('../db/migrations/116_fleet_foundation.sql')
      .readAsStringSync();
  final eventTableStart = migration.indexOf('CREATE TABLE hr.fleet_event');
  final eventGuardStart = migration.indexOf('CREATE FUNCTION hr.fleet_event_fact_guard()');
  final eventGuardEnd = migration.indexOf('CREATE FUNCTION hr.fleet_append_only()');

  group('F47 fleet event source integrity', () {
    test('a target can have only one event fact per version', () {
      final eventTable = migration.substring(eventTableStart, eventGuardStart);
      expect(
        eventTable,
        contains('UNIQUE(company_id,resource_type,resource_id,version)'),
      );
    });

    test('insert guard resolves one company target and checks its scope fact', () {
      final guard = migration.substring(eventGuardStart, eventGuardEnd);
      for (final target in [
        'fleet_vehicle',
        'fleet_assignment',
        'fleet_service_record',
        'fleet_expense_record',
      ]) {
        expect(guard, contains('FROM hr.$target'));
      }
      expect(guard, contains('IF target_count<>1 THEN'));
      expect(guard, contains('target_version IS DISTINCT FROM NEW.version'));
      expect(guard, contains('target_branch IS DISTINCT FROM NEW.branch_id'));
      expect(guard, contains('target_action IS DISTINCT FROM NEW.action'));
      expect(guard, contains('NEW.occurred_at:=clock_timestamp()'));
      expect(
        migration,
        contains('CREATE TRIGGER fleet_event_fact_guard BEFORE INSERT ON hr.fleet_event'),
      );
    });

    test('event details are constrained to the corresponding source record', () {
      final guard = migration.substring(eventGuardStart, eventGuardEnd);
      expect(guard, contains("'assigned_on',assigned_on::text"));
      expect(guard, contains("'returned_on',returned_on::text"));
      expect(guard, contains("'condition_on_return',condition_on_return"));
      expect(guard, contains("ELSIF target_details IS DISTINCT FROM NEW.details THEN"));
      expect(guard, contains("ELSE '{}'::jsonb END"));
    });
  });
}
