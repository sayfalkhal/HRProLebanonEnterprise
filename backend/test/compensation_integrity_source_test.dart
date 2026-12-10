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
  final promotionData =
      File('lib/src/data/employee_promotions.dart').readAsStringSync();
  final promotionRequest =
      File('lib/src/infrastructure/employee_promotion_request.dart')
          .readAsStringSync();
  final promotionDialog =
      File('../desktop/lib/presentation/employee_promotion.dart')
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
  final promotionDateParser = _section(
    promotionRequest,
    'String _date(Object? value) {',
    'String _text(Object? value,',
  );
  final promotionUIValidation = _section(
    promotionDialog,
    'String? _validate() {',
    'double? _parseAmount(',
  );
  final promotionSave = _section(
    promotionDialog,
    'Future<void> _promote() async {',
    'Future<void> _pickDate() async {',
  );
  final promotionHistoryLoad = _section(
    promotionDialog,
    'Future<void> _load() async {',
    'String? _validate() {',
  );
  final promotionPrivacyUpdate = _section(
    promotionDialog,
    'void didUpdateWidget(',
    '@override\n  void dispose()',
  );
  final promotionHistory = _section(
    promotionData,
    'Future<List<Map<String, dynamic>>> history(',
    'Future<Map<String, dynamic>> promote(',
  );
  final promote = _section(
    promotionData,
    'Future<Map<String, dynamic>> promote(',
    'Future<void> _actor(',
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
      expect(add, contains('MAX(revision)'));
      expect(add, contains('effective_from=CAST(@effective AS date)'));
    });

    test('valid same-date compensation history advances immutable revisions', () {
      expect(add, contains('MAX(revision)'));
      expect(add, contains('revisionRows.single[0]'));
      expect(add, contains('INSERT INTO hr.employee_compensation'));
      expect(add, contains('version=@version'));
      expect(add, contains('INSERT INTO hr.employee_history'));
      expect(add, isNot(contains('UPDATE hr.employee_compensation')));
      expect(add, isNot(contains('DELETE FROM hr.employee_compensation')));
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

    test('promotion effective date rejects year zero and invalid calendar days', () {
      expect(promotionDateParser, contains("RegExp(r'^\\d{4}-\\d{2}-\\d{2}$')"));
      expect(promotionDateParser, contains('DateTime.tryParse(value)'));
      expect(promotionDateParser, contains('toIso8601String().substring(0, 10)'));
      expect(promotionDateParser, contains('int.parse(value.substring(0, 4)) < 1'));
      expect(promotionUIValidation, contains('int.parse(date.substring(0, 4)) < 1'));
      expect(promotionUIValidation, contains('DateTime.tryParse(date)'));
    });

    test('promotion and effective-dated compensation commit as one history event', () {
      expect(promote, contains('operations.apply('));
      expect(promote, contains("permission: 'employee.manage'"));
      expect(promote, contains("'employee.read_sensitive'"));
      expect(promote, contains('scopeEmployee: employee'));
      expect(promote, contains("'salary': salary"));
      expect(promote, contains("'compensation': compensation"));
      expect(promote, contains('INSERT INTO hr.employee_compensation'));
      expect(promote, contains('effective_from,revision,payload_ciphertext'));
      expect(promote, contains('INSERT INTO hr.employee_promotion'));
      expect(promote, contains('INSERT INTO hr.employee_history'));
      expect(promote, contains("'employee_promoted'"));
      expect(promote, contains('INSERT INTO hr.audit_event'));
      expect(promote, contains('revisionRows'));
      expect(promote, isNot(contains('UPDATE hr.employee_compensation')));
      expect(promote, isNot(contains('DELETE FROM hr.employee_compensation')));
      expect(promote, contains('version=@version'));
      expect(promote, contains('FOR UPDATE OF e,p'));
    });

    test('promotion history remains sensitive, tenant-scoped and append-only', () {
      expect(promotionHistory, contains("'employee.read_sensitive'"));
      expect(promotionHistory, contains('company_id=CAST(@company AS uuid)'));
      expect(promotionHistory, contains('employee_id=CAST(@employee AS uuid)'));
      expect(promotionHistory, contains('await cipher.decrypt('));
      expect(promotionHistory, contains('ORDER BY effective_from DESC'));
      expect(promote, contains('cipher.encrypt('));
      expect(promote, isNot(contains('UPDATE hr.employee_promotion')));
      expect(promote, isNot(contains('DELETE FROM hr.employee_promotion')));
    });

    test('promotion replay and duplicate submissions use operation and version guards', () {
      expect(promote, contains('operation: operation'));
      expect(promote, contains('canonicalInput:'));
      expect(promote, contains('version'));
      expect(promote, contains('effectiveFrom'));
      expect(promote, contains('FOR UPDATE OF e,p'));
      expect(promote, contains('e.version=@version'));
      expect(promotionRequest, contains('expectedVersion(request)'));
      expect(promotionRequest, contains('operationId(request)'));
      expect(promotionSave, contains('newOperationId()'));
      expect(promotionSave, contains('version: widget.employee.version'));
      expect(promotionSave, contains('salary: _salaryPayload()'));
    });

    test('promotion UI clears stale sensitive history and blocks unauthorized salary changes', () {
      expect(promotionHistoryLoad, contains('!widget.employee.canReadSensitive'));
      expect(promotionHistoryLoad, contains('_historyGeneration'));
      expect(promotionHistoryLoad, contains('generation == _historyGeneration'));
      expect(promotionDialog, contains('didUpdateWidget('));
      expect(promotionDialog, contains('_history = []'));
      expect(promotionDialog, contains('_includeSalary = false'));
      expect(promotionPrivacyUpdate, contains('managerAccessChanged'));
      expect(promotionPrivacyUpdate, contains('_newTitle.clear()'));
      expect(promotionPrivacyUpdate, contains('_reason.clear()'));
      expect(promotionPrivacyUpdate, contains('_reviewing = false'));
      expect(promotionPrivacyUpdate, contains('_saved = false'));
      expect(promotionPrivacyUpdate, contains('_useManagedTitle = false'));
      expect(promotionPrivacyUpdate, contains('_managedTitleId = null'));
      expect(promotionPrivacyUpdate, contains('if (identityChanged)'));
      expect(promotionPrivacyUpdate, contains('_jobTitles = []'));
      expect(promotionPrivacyUpdate, contains('_catalogError = null'));
      expect(promotionDialog, contains('You do not have permission to view promotion history.'));
      expect(promotionDialog, contains('widget.canManage && widget.employee.canReadSensitive'));
      expect(promotionSave, contains('!_canManagePromotion'));
      expect(promotionDialog, contains('onChanged: _canManagePromotion && !_saving'));
    });
  });
}
