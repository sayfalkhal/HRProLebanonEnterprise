import 'dart:io';

import 'package:test/test.dart';

String _section(String source, String start, String end) {
  final startAt = source.indexOf(start);
  expect(startAt, isNonNegative, reason: 'missing source start: $start');
  final endAt = source.indexOf(end, startAt + start.length);
  expect(endAt, greaterThan(startAt), reason: 'missing source end: $end');
  return source.substring(startAt, endAt);
}

void main() {
  final migration = File('../db/migrations/137_travel_reviewer_subject_separation.sql')
      .readAsStringSync();
  final helper = _section(
    migration,
    'CREATE FUNCTION hr.travel_reviewer_is_employee_subject(',
    'REVOKE ALL ON FUNCTION hr.travel_reviewer_is_employee_subject',
  );
  final stepGuard = _section(
    migration,
    'CREATE OR REPLACE FUNCTION hr.guard_travel_step()',
    'REVOKE ALL ON FUNCTION hr.guard_travel_step()',
  );
  final decisionGuard = _section(
    migration,
    'CREATE OR REPLACE FUNCTION hr.guard_travel_decision()',
    'REVOKE ALL ON FUNCTION hr.guard_travel_decision()',
  );

  group('F43 subject-versus-reviewer source contract (NOT RUN)', () {
    test('subject helper locks employee then active identity binding', () {
      final employeeRead = helper.indexOf('FROM hr.employee e');
      final employeeLock = helper.indexOf('FOR UPDATE', employeeRead);
      final bindingRead = helper.indexOf('FROM hr.employee_identity_binding b');
      final bindingLock = helper.indexOf('FOR SHARE', bindingRead);

      expect(helper, contains('LANGUAGE plpgsql SECURITY DEFINER'));
      expect(helper, contains('SET search_path=pg_catalog,hr'));
      expect(employeeRead, isNonNegative);
      expect(employeeLock, greaterThan(employeeRead));
      expect(bindingRead, greaterThan(employeeLock));
      expect(bindingLock, greaterThan(bindingRead));
      for (final required in [
        'e.company_id=p_company AND e.id=p_employee',
        'b.company_id=p_company AND b.employee_id=p_employee',
        'b.user_id=p_reviewer AND b.status=\'active\'',
        'RETURN FOUND',
      ]) {
        expect(helper, contains(required), reason: 'helper must require $required');
      }
      expect(helper, contains("RAISE EXCEPTION 'travel employee unavailable'"));
      expect(migration, contains(
        'REVOKE ALL ON FUNCTION hr.travel_reviewer_is_employee_subject(uuid,uuid,uuid)\n  FROM PUBLIC',
      ));
      expect(migration, isNot(contains(
        'GRANT EXECUTE ON FUNCTION hr.travel_reviewer_is_employee_subject',
      )));
    });

    test('approval-step snapshot denies a bound employee from reviewing their request', () {
      expect(stepGuard, contains('NEW.reviewer_user_id=request_row.submitted_by'));
      final originalGuard = stepGuard.indexOf("RAISE EXCEPTION 'travel approval step invalid'");
      final subjectGuard = stepGuard.indexOf('hr.travel_reviewer_is_employee_subject(');
      expect(originalGuard, isNonNegative);
      expect(subjectGuard, greaterThan(originalGuard));
      expect(
        stepGuard.substring(subjectGuard),
        contains('NEW.company_id,NEW.employee_id,NEW.reviewer_user_id'),
      );
      expect(
        stepGuard.substring(subjectGuard),
        contains("RAISE EXCEPTION 'travel reviewer matches employee subject' USING ERRCODE='P0409'"),
      );
      expect(stepGuard, contains('NEW.step_number>cardinality(policy_row.reviewer_user_ids)'));
      expect(stepGuard, contains('policy_row.reviewer_user_ids[NEW.step_number] IS DISTINCT FROM NEW.reviewer_user_id'));
      expect(stepGuard, contains("request_row.status<>'pending_approval'"));
    });

    test('decision insert denies subject while preserving assigned reviewer and submitter checks', () {
      expect(decisionGuard, contains('expected_reviewer IS DISTINCT FROM hr.actor_id()'));
      expect(decisionGuard, contains('NEW.actor_id IS DISTINCT FROM hr.actor_id()'));
      expect(decisionGuard, contains('submitter=NEW.actor_id'));
      expect(decisionGuard, contains('request_status<>' + "'pending_approval'"));
      expect(decisionGuard, contains('request_revision<>NEW.revision'));
      expect(decisionGuard, contains("NEW.operation_id IS DISTINCT FROM NULLIF(current_setting('hr.operation_id',true),'')::uuid"));

      final originalGuard = decisionGuard.indexOf("RAISE EXCEPTION 'travel decision reviewer/order mismatch'");
      final subjectGuard = decisionGuard.indexOf('hr.travel_reviewer_is_employee_subject(');
      expect(originalGuard, isNonNegative);
      expect(subjectGuard, greaterThan(originalGuard));
      expect(
        decisionGuard.substring(subjectGuard),
        contains('NEW.company_id,NEW.employee_id,NEW.actor_id'),
      );
      expect(
        decisionGuard.substring(subjectGuard),
        contains("RAISE EXCEPTION 'travel reviewer matches employee subject' USING ERRCODE='P0409'"),
      );
      expect(decisionGuard, contains("d.decision<>'approved'"));
    });
  });
}
