import 'dart:io';

import 'package:test/test.dart';

String _section(String source, String start, String end) {
  final startAt = source.indexOf(start);
  expect(startAt, isNonNegative, reason: 'missing source start: $start');
  final endAt = source.indexOf(end, startAt + start.length);
  expect(endAt, greaterThan(startAt), reason: 'missing source boundary: $end');
  return source.substring(startAt, endAt);
}

void main() {
  final data = File('lib/src/data/compensation.dart').readAsStringSync();
  final request =
      File('lib/src/infrastructure/compensation_request.dart').readAsStringSync();
  final dialog =
      File('../desktop/lib/presentation/employee_compensation.dart')
          .readAsStringSync();
  final history = _section(
    data,
    'Future<List<Map<String, dynamic>>> history(',
    'Future<Map<String, dynamic>> add(',
  );
  final add = _section(
    data,
    'Future<Map<String, dynamic>> add(',
    'Future<Map<String, dynamic>> increaseBaseSalary(',
  );
  final increase = _section(
    data,
    'Future<Map<String, dynamic>> increaseBaseSalary(',
    'Future<void> _actor(',
  );
  final dateParser = _section(
    request,
    'String _date(Object? value) {',
    'static Map<String, dynamic> parseSalary(',
  );
  final salaryParser = _section(
    request,
    'static Map<String, dynamic> parseSalary(',
    'Future<Map<String, dynamic>> _body(',
  );
  final loadHistory = _section(
    dialog,
    'Future<void> _load() async {',
    'double? _parseAmount(',
  );
  final privacyUpdate = _section(
    dialog,
    'void didUpdateWidget(',
    'void _clearSalaryInputs()',
  );
  final clearInputs = _section(
    dialog,
    'void _clearSalaryInputs()',
    'Future<void> _load() async {',
  );
  final dateValidator = _section(
    dialog,
    'String? _dateError(String? value) {',
    'Future<void> _save() async {',
  );
  final compensationAccess = _section(
    dialog,
    'bool get _canManageCompensation =>',
    'void didUpdateWidget(',
  );
  final save = _section(
    dialog,
    'Future<void> _save() async {',
    'String _amountSummary(',
  );

  group('T026 compensation integrity source contract (NOT RUN)', () {
    test('salary history is sensitive, tenant scoped, encrypted and ordered', () {
      expect(history, contains("'employee.read_sensitive'"));
      expect(
        history.indexOf('if (permitted.single[0] != true)'),
        lessThan(history.indexOf('SELECT id::text,effective_from::text')),
      );
      expect(history, contains('company_id=CAST(@company AS uuid)'));
      expect(history, contains('employee_id=CAST(@employee AS uuid)'));
      expect(history, contains('ORDER BY effective_from DESC,revision DESC'));
      expect(history, contains('await cipher.decrypt('));
      expect(history, contains('company: company'));
      expect(history, contains('employee: employee'));
    });

    test('individual compensation changes are authorized and append-only', () {
      expect(add, contains('operations.apply('));
      expect(add, contains("permission: 'employee.manage'"));
      expect(add, contains("'employee.read_sensitive'"));
      expect(add, contains("'employee.compensation.create'"));
      expect(add, contains('cipher.fingerprint('));
      expect(add, contains('version=@version'));
      expect(add, contains('archived_at IS NULL'));
      expect(add, contains('FOR UPDATE'));
      expect(add, contains('INSERT INTO hr.employee_compensation'));
      expect(add, contains('effective_from,revision,payload_ciphertext'));
      expect(add, contains('revisionRows'));
      expect(add, contains('UPDATE hr.employee SET version=version+1'));
      expect(add, contains("'compensation_changed'"));
      expect(add, contains('INSERT INTO hr.audit_event'));
      expect(add, isNot(contains('DELETE FROM hr.employee_compensation')));
      expect(add, isNot(contains('UPDATE hr.employee_compensation')));
    });

    test('bulk effective-dated increase rejects stale, duplicate and retroactive conflicts', () {
      expect(increase, contains('operations.apply('));
      expect(increase, contains("'employee.compensation.salary_increase'"));
      expect(increase, contains("'employee.manage'"));
      expect(increase, contains("'employee.read_sensitive'"));
      expect(increase, contains('resolveScopeBranches: (tx) async'));
      expect(increase, contains('hr.lock_authorized_employee('));
      expect(increase, contains('employees.isEmpty'));
      expect(increase, contains('employees.length > 100'));
      expect(
        increase,
        contains('employees.map((row) => row.employee).toSet().length'),
      );
      expect(increase, contains('version=@version'));
      expect(increase, contains('hire_date<=CAST(@effective AS date)'));
      expect(increase, contains('FOR UPDATE'));
      expect(increase, contains('effective_from>=CAST(@effective AS date)'));
      expect(increase, contains('throw const OperationConflict()'));
      expect(increase, contains('effective_from<CAST(@effective AS date)'));
      expect(increase, contains('INSERT INTO hr.employee_compensation'));
      expect(increase, contains("'employee.salary_increased'"));
      expect(increase, contains('INSERT INTO hr.employee_history'));
      expect(increase, contains('INSERT INTO hr.audit_event'));
      expect(increase, isNot(contains('UPDATE hr.employee_compensation')));
      expect(increase, isNot(contains('DELETE FROM hr.employee_compensation')));
    });

    test('request boundary rejects invalid dates, salary values and versions', () {
      expect(dateParser, contains("RegExp(r'^\\d{4}-\\d{2}-\\d{2}$')"));
      expect(dateParser, contains('DateTime.tryParse(value)'));
      expect(dateParser, contains('toIso8601String().substring(0, 10)'));
      expect(dateParser, contains('int.parse(value.substring(0, 4)) < 1'));
      expect(salaryParser, contains("{'monthly', 'daily', 'hourly'}"));
      expect(salaryParser, contains('raw.isFinite'));
      expect(salaryParser, contains('raw < 0'));
      expect(salaryParser, contains('1000000000000'));
      expect(salaryParser, contains('Invalid precision for'));
      expect(salaryParser, contains('A base salary is required'));
      expect(request, contains('expectedVersion(request)'));
      expect(request, contains("on OperationDenied"));
      expect(request, contains("jsonReply(request.response, 403"));
      expect(request, contains("on OperationConflict"));
      expect(request, contains("jsonReply(request.response, 409"));
      expect(request, contains('22008'));
    });

    test('salary history is cleared and hidden when sensitive access is absent', () {
      expect(loadHistory, contains('!widget.employee.canReadSensitive'));
      expect(loadHistory, contains('_history = []'));
      expect(loadHistory, contains('_historyGeneration'));
      expect(dialog, contains('if (!widget.employee.canReadSensitive)'));
      expect(dialog, contains('You do not have permission to view salary history.'));
      expect(dialog, contains('row[\'effective_from\']'));
      expect(dialog, contains('row[\'revision\']'));
      expect(privacyUpdate, contains('_historyGeneration++'));
      expect(privacyUpdate, contains('_history = []'));
      expect(privacyUpdate, contains('_clearSalaryInputs()'));
      expect(clearInputs, contains('controller.clear()'));
      expect(clearInputs, contains("_responsibilityBasis = 'monthly'"));
    });

    test('only managers can submit and invalid effective dates stop saving', () {
      expect(compensationAccess, contains('widget.canManage'));
      expect(compensationAccess, contains('widget.employee.canReadSensitive'));
      expect(dateValidator, contains(r'^\d{4}-\d{2}-\d{2}$'));
      expect(dateValidator, contains('int.parse(value.substring(0, 4)) < 1'));
      expect(save, contains('!_canManageCompensation'));
      expect(save, contains('!_form.currentState!.validate()'));
      expect(save, contains('addCompensation('));
      expect(save, contains('newOperationId()'));
      expect(save, contains('version: _version'));
      expect(dialog, contains('if (_canManageCompensation)'));
      expect(dialog, contains("'Add salary with effective date'"));
    });
  });
}
