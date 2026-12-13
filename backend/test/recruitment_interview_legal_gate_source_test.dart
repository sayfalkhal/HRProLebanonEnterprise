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
  final scheduleValidation=_section(
    route,
    'Map<String,dynamic> _scheduleFields(',
    'List<String> _evaluatorFields(',
  );
  final evaluatorValidation=_section(
    route,
    'List<String> _evaluatorFields(',
    'Map<String,dynamic> _evaluationFields(',
  );
  final timestampValidation=_section(
    route,
    'String _timestamp(',
    'Future<Map<String,dynamic>> _body(',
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
    expect(handler,isNot(contains('request.method')));
    expect(handler,contains("'error':'recruitment_interview_legal_approval_required'"));
  });

  test('route matcher covers only full interview paths and the supported subresource names',() {
    expect(route,contains(r"'^/v1/companies/($directoryUuid)/recruitment/requests'"));
    expect(route,contains(r"'/($directoryUuid)/interviews(?:/($directoryUuid)'"));
    expect(route,contains(r"'(?:/(evaluators|evaluations)(?:/($directoryUuid)"));
    expect(route,contains('match.end!=request.uri.path.length'));
    expect(route,isNot(contains('/candidates')));
  });

  test('disabled schedule and evaluator input validators reject ambiguous intervals and duplicate evaluators',() {
    expect(timestampValidation,contains('Timestamp must include an explicit timezone.'));
    expect(scheduleValidation,contains('Interview end must follow start.'));
    expect(timestampValidation,contains('parsed.toUtc().toIso8601String()'));
    expect(evaluatorValidation,contains('ids.toSet().length!=ids.length'));
    expect(evaluatorValidation,contains('Evaluator IDs must be unique.'));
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
