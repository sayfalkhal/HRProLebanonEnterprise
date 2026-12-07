import 'dart:io';

import 'package:test/test.dart';

void main() {
  final staffing = File('lib/src/data/staffing_plans.dart').readAsStringSync();
  final recruitment =
      File('lib/src/data/recruitment_requests.dart').readAsStringSync();
  final staffingRoute =
      File('lib/src/infrastructure/staffing_plan_request.dart').readAsStringSync();
  final recruitmentRoute =
      File('lib/src/infrastructure/recruitment_request.dart').readAsStringSync();

  group('F08/F09 version exhaustion source contract (NOT RUN)', () {
    test('F08 checks plan and line versions before incrementing', () {
      expect(staffing, contains('static const _maxVersion = 2147483647;'));
      expect(staffing, contains('current.version >= _maxVersion'));
      expect(staffing, contains('(previous.single[1] as int) >= _maxVersion'));
      expect(staffing, contains('throw const OperationConflict();'));
    });

    test('F09 checks every draft, approval and close/cancel transition', () {
      expect(recruitment, contains('static const _maxVersion = 2147483647;'));
      expect(recruitment.split('version >= _maxVersion').length - 1, 4);
      expect(recruitment, contains('actual >= _maxVersion'));
      expect(recruitment.split('_maxVersion)').length - 1, 5);
      expect(recruitment, contains('throw const OperationConflict();'));
    });

    test('conflicts return HTTP 409 for both modules', () {
      expect(staffingRoute, contains('on OperationConflict'));
      expect(staffingRoute, contains("409, {'error': 'staffing_plan_conflict'}"));
      expect(recruitmentRoute, contains('on OperationConflict'));
      expect(
        recruitmentRoute,
        contains("409, {'error': 'recruitment_request_conflict'}"),
      );
    });
  });
}
