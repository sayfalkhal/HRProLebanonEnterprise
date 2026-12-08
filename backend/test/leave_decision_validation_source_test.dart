import 'dart:io';

import 'package:test/test.dart';

void main() {
  final source = File('lib/src/data/employee_leaves.dart').readAsStringSync();
  final operations =
      File('lib/src/application/idempotent_operations.dart').readAsStringSync();
  final decideStart = source.indexOf('Future<Map<String, dynamic>> decide({');
  final decideEnd = source.indexOf('Future<void> _actor(', decideStart);
  final decide = source.substring(decideStart, decideEnd);
  final compact = decide.replaceAll(RegExp(r'\s+'), '');

  group('employee leave decision validation source contract (NOT RUN)', () {
    test('data layer accepts only approved or rejected decisions', () {
      final allowlist = RegExp(
        r"!(?:const)?(?:<String>)?\{'approved','rejected'\}\.contains\(status\)",
      );
      final match = allowlist.firstMatch(compact);

      expect(match, isNotNull);
      expect(match!.start, lessThan(compact.indexOf('operations.apply(')));
    });

    test('decision remains pending-only, version-locked, and idempotent', () {
      expect(decide, contains('operations.apply('));
      expect(
        compact,
        contains("'employee.leave.status',employee,leave,version,status,"),
      );
      expect(
        compact,
        contains('ANDid=CAST(@leaveASuuid)ANDversion=@versionFORUPDATE'),
      );
      expect(
        compact,
        contains("if(rows.isEmpty||rows.single[3]!='pending'){throwconstOperationConflict();"),
      );
      expect(
        operations,
        contains('request_digest = @digest AND permission = @permission'),
      );
      expect(
        operations,
        contains('return jsonDecode(previous.single[0] as String) as Map<String, dynamic>;'),
      );
      expect(
        operations,
        contains('if (previous.isEmpty ||\n            previous.single[1] != true ||\n            previous.single[0] == null) {\n          throw const OperationConflict();'),
      );
    });
  });
}
