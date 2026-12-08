import 'dart:io';

import 'package:test/test.dart';

String _section(String source,String start,String end) {
  final first=source.indexOf(start);
  expect(first,isNonNegative,reason:'missing source start: $start');
  final last=source.indexOf(end,first+start.length);
  expect(last,greaterThan(first),reason:'missing source boundary: $end');
  return source.substring(first,last);
}

void main() {
  final route=File(
    'lib/src/infrastructure/recruitment_interviews_request.dart',
  ).readAsStringSync();
  final handler=_section(
    route,
    'Future<bool> handle(HttpRequest request) async {',
    'Map<String,dynamic> _scheduleFields(',
  );
  final migration=File(
    '../db/migrations/154_recruitment_interviews_legal_gate.sql',
  ).readAsStringSync();
  const tables=[
    'hr.recruitment_interview',
    'hr.recruitment_interview_evaluator',
    'hr.recruitment_interview_event',
    'hr.recruitment_interview_evaluation',
    'hr.recruitment_interview_evaluation_event',
  ];

  test('all matched F11 routes deny before session or interview data access',() {
    final routeMatch=handler.indexOf('if(match==null');
    final denial=handler.indexOf(
      'recruitment_interview_legal_approval_required',
    );
    expect(routeMatch,isNonNegative);
    expect(denial,greaterThan(routeMatch));
    expect(handler,contains("jsonReply(request.response,403"));
    expect(handler,contains('return true;'));
    expect(handler,isNot(contains('store.sessionUser')));
    expect(handler,isNot(contains('interviews.')));
    expect(handler,isNot(contains('operations.apply')));
  });

  test('database RLS is forced closed for every F11 table',() {
    for(final table in tables) {
      expect(migration,contains(
        'ALTER TABLE $table FORCE ROW LEVEL SECURITY;',
      ));
      expect(migration,contains('ON $table AS RESTRICTIVE'));
      expect(migration,contains('FOR ALL USING (false) WITH CHECK (false);'));
      expect(migration,contains(
        'REVOKE ALL PRIVILEGES ON TABLE $table FROM hr_app;',
      ));
    }
  });
}
