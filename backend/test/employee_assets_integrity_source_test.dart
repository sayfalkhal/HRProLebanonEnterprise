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
  final data = File('lib/src/data/employee_assets.dart').readAsStringSync();
  final request =
      File('lib/src/infrastructure/employee_asset_request.dart').readAsStringSync();
  final list = _section(
    data,
    'Future<List<Map<String, dynamic>>> list({',
    'Future<Map<String, dynamic>> assign({',
  );
  final assign = _section(
    data,
    'Future<Map<String, dynamic>> assign({',
    'Future<Map<String, dynamic>> closeAssignment({',
  );
  final close = _section(
    data,
    'Future<Map<String, dynamic>> closeAssignment({',
    'Future<List<Map<String, dynamic>>> history({',
  );
  final history = _section(
    data,
    'Future<List<Map<String, dynamic>>> history({',
    'Future<void> _actor(',
  );
  final historyAppend = _section(
    data,
    'Future<void> _history(',
    'Future<void> _audit(',
  );

  group('Employee asset custody source integrity (NOT RUN)', () {
    test('list is restricted to the authorized company and employee', () {
      expect(list, contains('await _actor(tx, actor)'));
      expect(list, contains("await _requireSensitive(tx, company, employee)"));
      expect(
        list,
        contains('WHERE company_id=CAST(@company AS uuid) AND employee_id=CAST(@employee AS uuid)'),
      );
      expect(list, contains("'company': company, 'employee': employee"));
      expect(list, contains('LIMIT 200'));
      expect(list, contains('company: company'));
      expect(list, contains('employee: employee'));
    });

    test('assignment is authorized, versioned, idempotent, encrypted and audited', () {
      expect(assign, contains('operations.apply('));
      expect(assign, contains('operation: operation'));
      expect(assign, contains('company: company'));
      expect(assign, contains("permission: 'employee.manage'"));
      expect(assign, contains('scopeEmployee: employee'));
      expect(assign, contains("'employee.read_sensitive'"));
      expect(assign, contains("'employee.asset.assign'"));
      expect(assign, contains('employeeVersion,'));
      expect(assign, contains('cipher.fingerprint(jsonEncode(details))'));
      expect(assign, contains('await _requireSensitive(tx, company, employee)'));
      expect(
        assign,
        contains('AND archived_at IS NULL AND status IN (\'active\',\'suspended\')'),
      );
      expect(assign, contains('AND version=@version FOR UPDATE'));
      expect(
        assign,
        contains('WHERE company_id=CAST(@company AS uuid) AND id=CAST(@employee AS uuid)'),
      );
      expect(assign, contains('INSERT INTO hr.employee_asset('));
      expect(assign, contains('CAST(@company AS uuid),CAST(@employee AS uuid)'));
      expect(assign, contains("'assigned'"));
      expect(assign, contains('await _history('));
      expect(assign, contains("action: 'assigned'"));
      expect(assign, contains("action: 'employee.asset_assigned'"));
      expect(
        assign.indexOf('canonicalInput: jsonEncode(['),
        lessThan(assign.indexOf('mutate: (tx) async {')),
      );
      expect(
        assign.indexOf("'employee.asset.assign'"),
        lessThan(assign.indexOf('employee,\n      employeeVersion')),
      );
    });

    test('closure accepts only the current assigned version and appends history', () {
      expect(close, contains('operations.apply('));
      expect(close, contains('operation: operation'));
      expect(close, contains("permission: 'employee.manage'"));
      expect(close, contains('scopeEmployee: employee'));
      expect(close, contains("'employee.read_sensitive'"));
      expect(close, contains("'employee.asset.status'"));
      expect(
        close,
        contains('WHERE company_id=CAST(@company AS uuid) AND employee_id=CAST(@employee AS uuid)'),
      );
      expect(close, contains('AND id=CAST(@asset AS uuid) AND version=@version FOR UPDATE'));
      expect(close, contains("rows.single[3] != 'assigned'"));
      expect(close, contains('UPDATE hr.employee_asset SET status=@status,version=@version'));
      expect(close, contains('await _history('));
      expect(close, contains('await _audit('));
      expect(close, contains('details = {...details, \'closure_note\': note}'));
      expect(
        close.indexOf('FOR UPDATE'),
        lessThan(close.indexOf('UPDATE hr.employee_asset SET status=')),
      );
      expect(
        close.indexOf('UPDATE hr.employee_asset SET status='),
        lessThan(close.indexOf('await _history(')),
      );
    });

    test('history reads are scoped and writes are append-only', () {
      expect(history, contains('await _actor(tx, actor)'));
      expect(history, contains('await _requireSensitive(tx, company, employee)'));
      expect(
        history,
        contains('WHERE company_id=CAST(@company AS uuid) AND employee_id=CAST(@employee AS uuid)'),
      );
      expect(history, contains('AND asset_id=CAST(@asset AS uuid)'));
      expect(history, contains('ORDER BY id DESC LIMIT 100'));
      expect(historyAppend, contains('INSERT INTO hr.employee_asset_history('));
      expect(historyAppend, contains('CAST(@company AS uuid),CAST(@employee AS uuid)'));
      expect(historyAppend, isNot(contains('UPDATE hr.employee_asset_history')));
      expect(historyAppend, isNot(contains('DELETE FROM hr.employee_asset_history')));
    });

    test('API bounds the route, dates, type, status and note and maps invalid input', () {
      expect(request, contains('match.end != request.uri.path.length'));
      expect(request, contains("final token = bearerToken(request);"));
      expect(request, contains("final _types = {'equipment', 'accessory', 'uniform', 'other'}"));
      expect(request, contains('expected.compareTo(assigned) < 0'));
      expect(request, contains("!{'returned', 'lost', 'damaged'}.contains(status)"));
      expect(request, contains('note.trim().runes.length > 1000'));
      expect(request, contains('on FormatException'));
      expect(request, contains("{'error': 'invalid_asset'}"));
      expect(request, contains("on OperationDenied"));
      expect(request, contains("on OperationConflict"));
    });
  });
}
