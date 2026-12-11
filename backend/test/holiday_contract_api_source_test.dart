import 'dart:io';

import 'package:test/test.dart';

String _section(String source, String startMarker, String endMarker) {
  final start = source.indexOf(startMarker);
  expect(start, greaterThanOrEqualTo(0), reason: 'Missing source marker: $startMarker');
  final end = source.indexOf(endMarker, start + startMarker.length);
  expect(end, greaterThan(start), reason: 'Missing section boundary: $endMarker');
  return source.substring(start, end);
}

void main() {
  final attendance = File('lib/src/data/attendance.dart').readAsStringSync();
  final timeline = File('lib/src/data/schedule_timeline.dart').readAsStringSync();
  final request = File('lib/src/infrastructure/attendance_request.dart').readAsStringSync();

  group('contract holiday applicability API source', () {
    test('creates a rule with contract_id and contract-specific employee permissions', () {
      final endpoint = _section(
        request,
        "if (segments.length == 3 &&\n          segments[0] == 'holidays' &&\n          segments[2] == 'applicability-rules' &&\n          request.method == 'POST') {",
        "segments[1] == 'calendar-import'",
      );
      final createRule = _section(
        attendance,
        '  Future<Map<String, dynamic>> createHolidayApplicabilityRule({',
        '  Future<Map<String, dynamic>> list({',
      );
      final normalized = createRule.replaceAll(RegExp(r'\s+'), ' ');

      expect(createRule, contains('String? contractId'));
      expect(createRule, contains('contractId,\n      if (contractId == null) employee'));
      expect(createRule, contains('(contractId != null && employee == null)'));
      expect(createRule, contains("permission: 'employee.manage'"));
      expect(createRule, contains('scopeEmployee: employee'));
      expect(createRule, contains("scopePermissions: const ['employee.manage', 'employee.read_sensitive']"));
      expect(createRule, contains("scopeAnyPermissions: employee == null\n          ? null\n          : const ['employee.read', 'employee.manage']"));
      expect(endpoint, contains("body['contract_id']"));
      expect(endpoint, contains('contractId: contractValue == null ? null : _uuid(contractValue)'));
      expect(endpoint, contains('contractValue'));
      final normalizedEndpoint = endpoint.replaceAll(RegExp(r'\s+'), ' ');
      expect(normalizedEndpoint, contains('.where((value) => value != null).length != 1'));
      expect(endpoint, contains('contractValue == null'));
      expect(endpoint, contains('employeeValue == null'));
      expect(endpoint, contains('[branchValue, employmentTypeValue, employeeGroupValue]'));
      expect(endpoint, contains('if (invalidTarget)'));

      // The contract itself and its employee must be bound under the same
      // company, and the submitted contract id must be carried into storage.
      expect(normalized, contains(
        'WHERE company_id=CAST(@company AS uuid) AND employee_id=CAST(@employee AS uuid) AND id=CAST(@contract AS uuid)'));
      expect(createRule, contains("'contract': contractId"));
      expect(createRule, contains('contract_id::text'));
      expect(createRule, contains("'contract_id': row[4]"));
    });

    test('reads contract rule history only for the supplied employee and contract', () {
      final getRoute = _section(
        request,
        "if (segments.length == 3 &&\n          segments[0] == 'holidays' &&\n          segments[2] == 'applicability-rules' &&\n          request.method == 'GET') {",
        "if (segments.length == 3 &&\n          segments[0] == 'holidays' &&\n          segments[2] == 'applicability-rules' &&\n          request.method == 'POST') {",
      );
      final normalizedRoute = getRoute.replaceAll(RegExp(r'\s+'), ' ');
      final holidaysRead = _section(
        attendance,
        '  Future<List<Map<String, dynamic>>> holidays({',
        '  Future<Map<String, dynamic>> createHoliday({',
      );
      final normalizedRead = holidaysRead.replaceAll(RegExp(r'\s+'), ' ');
      final contractEventResolution = _section(
        holidaysRead,
        'if (contractId != null) {',
        'final employeeTypeAtHoliday',
      );

      expect(getRoute, contains("queryParameters['employee_id']"));
      expect(getRoute, contains("queryParameters['contract_id']"));
      expect(getRoute, contains("!{'employee_id', 'contract_id'}.contains(key)"));
      expect(getRoute, contains("'Employee and contract are required to read contract applicability'"));
      expect(getRoute, contains('holiday: _uuid(segments[1])'));
      expect(getRoute, contains('employee: _uuid(employeeValue)'));
      expect(getRoute, contains('contractId: _uuid(contractValue)'));
      expect(getRoute, contains("rule['contract_id'] == _uuid(contractValue)"));
      expect(getRoute, contains("'rules': ruleHistory is List"));
      expect(normalizedRoute, contains('matching.first'));
      expect(getRoute, contains("segments[2] == 'applicability-rules'"));

      expect(holidaysRead, contains('String? contractId'));
      expect(holidaysRead, contains('String? holiday'));
      expect(holidaysRead, contains("'employee.read_sensitive'"));
      expect(holidaysRead, contains("'employee.read'"));
      expect(holidaysRead, contains("'employee.manage'"));
      expect(holidaysRead, contains('if (access.single[0] != true) throw const OperationDenied();'));
      expect(normalizedRead, contains('company_id=CAST(@company AS uuid)'));
      expect(normalizedRead, contains('employee_id=CAST(@employee AS uuid)'));
      expect(normalizedRead, contains('id=CAST(@contract AS uuid)'));
      expect(normalizedRead, contains("hr.attendance_employee_has_access( CAST(@company AS uuid),CAST(@employee AS uuid),'employee.read_sensitive')"));
      expect(normalizedRead, contains('OR hr.attendance_employee_has_access( CAST(@company AS uuid),CAST(@employee AS uuid),\'employee.manage\')'));
      expect(normalizedRead, contains('parameters: {\'company\': company, \'employee\': employee, \'contract\': contractId}'));
      expect(normalizedRead, contains('AND (CAST(@holiday AS uuid) IS NULL OR h.id=CAST(@holiday AS uuid))'));
      expect(normalizedRead, contains('parameters: {\'company\': company, \'holiday\': holiday}'));
      expect(normalizedRead, contains('AND effective_on<=CAST(@holiday_on AS date)'));
      expect(normalizedRead, contains('ORDER BY effective_on DESC,event_version DESC LIMIT 1'));
      expect(holidaysRead, contains('hr.employee_contract_eligibility_event'));
      expect(contractEventResolution, contains('eligibilityRows.single[1]'));
      expect(contractEventResolution, isNot(contains('status')));
      expect(contractEventResolution, isNot(contains('occurred_at')));
      expect(contractEventResolution, isNot(contains('current_')));
      expect(holidaysRead, contains("'contract_id': scoped"));
    });

    test('keeps existing branch, direct employee, type, and group selectors exclusive', () {
      final createRule = _section(
        attendance,
        '  Future<Map<String, dynamic>> createHolidayApplicabilityRule({',
        '  Future<Map<String, dynamic>> list({',
      );
      expect(createRule, contains('      branch,\n      contractId,\n      if (contractId == null) employee,\n      employmentType,\n      employeeGroup,'));
      expect(createRule, contains('if (scopeCount != 1 ||'));
      expect(createRule, contains('(contractId != null && employee == null)'));
      expect(createRule, contains('String? branch'));
      expect(createRule, contains('String? employee'));
      expect(createRule, contains('String? employmentType'));
      expect(createRule, contains('String? employeeGroup'));
    });

    test('reads only same-company employee contract events effective by the holiday date', () {
      final resolver = _section(
        timeline,
        'readScheduleHolidaysByEmployee(',
        'Future<Map<String, Map<String, dynamic>>> _readCompanyScheduleHolidays(',
      );
      final eventRead = _section(
        resolver,
        'final contractEventRows =',
        'final contractEventsByKey =',
      );
      final normalized = eventRead.replaceAll(RegExp(r'\s+'), ' ');

      expect(eventRead, contains('r.contract_id=c.id'));
      expect(eventRead, contains('e.company_id=c.company_id'));
      expect(eventRead, contains('e.employee_id=c.employee_id'));
      expect(eventRead, contains('e.contract_id=c.id'));
      expect(eventRead, contains('WHERE c.company_id=CAST(@company AS uuid)'));
      expect(eventRead, contains('c.employee_id=ANY(CAST(@employees AS uuid[]))'));
      expect(normalized, contains('e.effective_on<=CAST(@to AS date)'));
      expect(resolver, contains("contractEventsByKey['\$employee:\$contractId']"));
    });

    test('uses inclusive contract dates and latest eligible as-of event, failing closed when absent', () {
      final resolver = _section(
        timeline,
        'readScheduleHolidaysByEmployee(',
        'Future<Map<String, Map<String, dynamic>>> _readCompanyScheduleHolidays(',
      );
      final contractResolution = _section(
        resolver,
        'final contractRules =',
        'final hasAnyEffectiveTypeRule =',
      );

      expect(contractResolution, contains('if (events.isEmpty) throw const OperationConflict();'));
      expect(contractResolution, contains('date.compareTo(startsOn) < 0'));
      expect(contractResolution, contains('date.compareTo(endsOn) > 0'));
      expect(contractResolution, contains('(event[6] as String).compareTo(date) <= 0'));
      expect(contractResolution, contains('if (asOfEvents.isEmpty) throw const OperationConflict();'));
      expect(contractResolution, contains('asOfEvents.sort((left, right)'));
      expect(contractResolution, contains("if (latestEvent[7] != 'eligible') continue;"));
      expect(contractResolution, isNot(contains('status')));
      expect(contractResolution, isNot(contains('signature')));
      expect(contractResolution, isNot(contains('occurred_at')));
      expect(contractResolution, isNot(contains('current_')));
    });
  });
}
