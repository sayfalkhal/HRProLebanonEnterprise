import 'dart:io';

import 'package:test/test.dart';

void main() {
  test('registration writes recheck sensitive scope before receipt replay', () {
    final local = File('lib/src/data/training_registrations.dart');
    final source = (local.existsSync()
            ? local
            : File('backend/lib/src/data/training_registrations.dart'))
        .readAsStringSync();
    final createStart = source.indexOf('Future<Map<String, dynamic>> create({');
    final updateStart = source.indexOf('Future<Map<String, dynamic>> update({');
    final lockStart = source.indexOf('Future<_SessionSnapshot> _lockSession(');
    expect(createStart, greaterThanOrEqualTo(0));
    expect(updateStart, greaterThan(createStart));
    expect(lockStart, greaterThan(updateStart));

    final createSource = source.substring(createStart, updateStart);
    final updateSource = source.substring(updateStart, lockStart);
    for (final method in [createSource, updateSource]) {
      final resolver = method.indexOf('resolveScopeBranches:');
      final sensitiveCheck = method.indexOf(
        'await _requireSensitiveEmployeeAccess',
      );
      final mutation = method.indexOf('mutate:');
      expect(resolver, greaterThanOrEqualTo(0));
      expect(sensitiveCheck, greaterThan(resolver));
      expect(sensitiveCheck, lessThan(mutation));
    }
  });
}
