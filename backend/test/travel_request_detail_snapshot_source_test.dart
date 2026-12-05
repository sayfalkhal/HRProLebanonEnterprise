import 'dart:io';

import 'package:test/test.dart';

void main() {
  final source = File('../lib/src/data/travel_requests.dart').readAsStringSync();

  group('F43 detail read snapshot source invariants (NOT RUN)', () {
    test('parent request row is locked before child snapshot queries', () {
      final methodStart = source.indexOf(
        'Future<Map<String, dynamic>> getRequest({',
      );
      expect(methodStart, isNonNegative);

      final parentSelect = source.indexOf(
        'SELECT id::text,employee_id::text',
        methodStart,
      );
      expect(parentSelect, greaterThan(methodStart));
      final parentQueryEnd = source.indexOf("''')", parentSelect);
      expect(parentQueryEnd, greaterThan(parentSelect));

      final parentQuery = source.substring(parentSelect, parentQueryEnd);
      final rowLock = source.indexOf('FOR SHARE', parentSelect);
      expect(parentQuery, contains('FOR SHARE'));
      expect(rowLock, greaterThan(parentSelect));
      expect(rowLock, lessThan(parentQueryEnd));

      final revisionRead = source.indexOf(
        'FROM hr.travel_request_revision',
        parentQueryEnd,
      );
      final approvalRead = source.indexOf(
        'FROM hr.travel_approval_step',
        parentQueryEnd,
      );
      final eventRead = source.indexOf('FROM hr.travel_event', parentQueryEnd);
      expect(revisionRead, greaterThan(rowLock));
      expect(approvalRead, greaterThan(rowLock));
      expect(eventRead, greaterThan(rowLock));
    });
  });
}
