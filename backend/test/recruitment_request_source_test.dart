import 'dart:io';

import 'package:test/test.dart';

void main() {
  test('all six migration function bodies use paired unique tags', () {
    final source = File('../db/migrations/149_recruitment_requests_approval.sql')
        .readAsStringSync();
    for (final name in ["recruitment_any_approver_access","recruitment_job_title_is_active","guard_recruitment_event_presence","guard_recruitment_headcount_reservation","guard_recruitment_request_insert","recruitment_reservation_access"]) {
      expect(
        source,
        contains('SET search_path=pg_catalog,hr AS $'+name+'$'),
        reason: name,
      );
      expect(source, contains('$'+name+'$;'), reason: name);
    }
    expect(source, isNot(contains('AS $\n')));
  });
}
