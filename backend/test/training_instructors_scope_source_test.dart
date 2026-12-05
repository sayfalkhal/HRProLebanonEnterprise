import 'dart:io';

import 'package:test/test.dart';

void main() {
  test('instructor reads aggregate branch access without branch write scope', () {
    final local = File('lib/src/data/training_instructors.dart');
    final source = (local.existsSync()
            ? local
            : File('backend/lib/src/data/training_instructors.dart'))
        .readAsStringSync();
    final capabilitiesStart = source.indexOf('Future<Map<String, bool>> capabilities(');
    final listStart = source.indexOf('Future<List<Map<String, dynamic>>> list(');
    final createStart = source.indexOf('Future<Map<String, dynamic>> create(');
    final readGateStart = source.indexOf('Future<void> _requireCatalogRead(');
    final eventStart = source.indexOf('Future<void> _event(');
    expect(capabilitiesStart, greaterThanOrEqualTo(0));
    expect(listStart, greaterThan(capabilitiesStart));
    expect(createStart, greaterThan(listStart));
    expect(readGateStart, greaterThan(createStart));
    expect(eventStart, greaterThan(readGateStart));

    final capabilitySource = source.substring(capabilitiesStart, listStart);
    final readGate = source.substring(readGateStart, eventStart);
    for (final permission in ['read', 'manage', 'review']) {
      expect(
        capabilitySource,
        contains("training_can_access_any_branch(\n              CAST(@company AS uuid),'training.$permission')"),
      );
      expect(
        readGate,
        contains("training_can_access_any_branch(\n              CAST(@company AS uuid),'training.$permission')"),
      );
    }
    expect(capabilitySource, contains("'can_manage': active && row[2] == true"));
    final branchManageChecks = RegExp(
      r"training_can_access_any_branch\(\s*CAST\(@company AS uuid\),'training\.manage'\)",
    ).allMatches(capabilitySource).length;
    expect(branchManageChecks, 1);
    expect(
      capabilitySource,
      contains("hr.can_access(CAST(@company AS uuid),'training.manage'),"),
    );
    expect(
      source,
      contains("permission: 'training.manage'"),
    );
  });
}
