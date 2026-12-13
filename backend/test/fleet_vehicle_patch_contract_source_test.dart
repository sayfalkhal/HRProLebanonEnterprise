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
  final request = File('lib/src/infrastructure/fleet_request.dart')
      .readAsStringSync();
  final fleet = File('lib/src/data/fleet.dart').readAsStringSync();
  final migration = File('../db/migrations/116_fleet_foundation.sql')
      .readAsStringSync();

  group('F47 vehicle PATCH contract source coverage (NOT RUN)', () {
    test('PATCH rejects branch_id and only maps approved mutable fields', () {
      final route = section(
        request,
        "if (request.method=='PATCH' && isVehicles && vehicleId!=null && vehicleChild==null) {",
        "if (request.method=='GET' && isVehicles && vehicleId!=null && vehicleChild=='assignments') {",
      );

      expect(
        route,
        contains(
          "const allowed={'vehicle_type','make','model','year','vin','plate','status','odometer_km','acquired_on','license_expires_on','insurance_expires_on'};",
        ),
      );
      expect(route, isNot(contains('branch_id')));
      expect(route, isNot(contains('company_id')));
      expect(route, contains('_keys(body,allowed)'));
      expect(route, contains('fleet.updateVehicle('));
    });

    test('update authorization uses the vehicle stored scope and version', () {
      final update = section(
        fleet,
        'Future<Map<String, dynamic>> updateVehicle({',
        'Future<List<Map<String, dynamic>>> assignments({',
      );

      expect(update, contains('final scope = await _vehicleScope(actor, company, id)'));
      expect(update, contains("permission: 'fleet.manage'"));
      expect(update, contains("scopeBranches: scope == null ? null : [scope]"));
      expect(update, contains("scopePermissions: const ['fleet.manage']"));
      expect(update, contains('version=@version'));
      expect(update, contains('version=version+1'));
      expect(update, isNot(contains("'branch_id' =>")));
      expect(update, isNot(contains('branch_id=')));
    });

    test('database guard keeps company and branch identity immutable', () {
      final guard = section(
        migration,
        'CREATE FUNCTION hr.fleet_vehicle_update_guard()',
        'CREATE TABLE hr.fleet_assignment',
      );

      expect(guard, contains('NEW.company_id<>OLD.company_id'));
      expect(guard, contains('NEW.branch_id IS DISTINCT FROM OLD.branch_id'));
      expect(guard, contains("RAISE EXCEPTION 'invalid fleet vehicle mutation'"));
      expect(
        guard,
        contains(
          'CREATE TRIGGER fleet_vehicle_update_guard BEFORE UPDATE OR DELETE ON hr.fleet_vehicle\n'
          'FOR EACH ROW EXECUTE FUNCTION hr.fleet_vehicle_update_guard();',
        ),
      );
    });
  });
}
