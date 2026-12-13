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
  final source = File('lib/src/data/travel_requests.dart').readAsStringSync();
  final create = _section(
    source,
    'Future<Map<String, dynamic>> createRequest({',
    'Future<Map<String, dynamic>> updateDraft({',
  );
  final scope = _section(
    create,
    'resolveScopeBranches: (tx) async {',
    'canonicalInput:',
  );

  group('F43 request create branch scope source contract (NOT RUN)', () {
    test('request subject is locked and payload branch must match current employee branch', () {
      expect(
        scope,
        contains("SELECT branch_id::text FROM hr.lock_authorized_employee("),
      );
      expect(scope, contains("ARRAY['employee.read_sensitive']::text[]"));
      expect(scope, contains("final branch = fields['branch_id'] as String?"));
      expect(
        scope,
        contains('(employeeScope.single[0] as String?) != branch'),
      );
      expect(scope, contains('employeeScope.isEmpty'));
      expect(scope, contains('throw const OperationDenied()'));
      expect(scope, contains('return branch == null ? null : [branch]'));

      final mismatch = scope.indexOf('(employeeScope.single[0] as String?) != branch');
      final denied = scope.indexOf('throw const OperationDenied()', mismatch);
      final actorSensitive = scope.indexOf('_requireSensitiveScope(tx, actor, company, branch)');
      final resolved = scope.indexOf('return branch == null ? null : [branch]');
      expect(mismatch, isNonNegative);
      expect(denied, greaterThan(mismatch));
      expect(actorSensitive, greaterThan(denied));
      expect(resolved, greaterThan(actorSensitive));
    });

    test('branch mismatch is rejected before the request insert callback', () {
      final mismatch = create.indexOf('(employeeScope.single[0] as String?) != branch');
      final denial = create.indexOf('throw const OperationDenied()', mismatch);
      final mutation = create.indexOf('mutate: (tx) async {');
      final insert = create.indexOf('INSERT INTO hr.travel_request(', mutation);
      expect(mismatch, isNonNegative);
      expect(denial, greaterThan(mismatch));
      expect(mutation, greaterThan(denial));
      expect(insert, greaterThan(mutation));
    });

    test('operation wrapper requires travel management and sensitive employee scope', () {
      expect(create, contains("permission: 'travel.manage'"));
      expect(
        create,
        contains("scopePermissions: const ['travel.manage', 'employee.read_sensitive']"),
      );
      expect(create, contains('resolveScopeBranches: (tx) async {'));
      expect(create, contains('_requireSensitiveScope(tx, actor, company, branch)'));
      expect(create, contains('canonicalInput: jsonEncode([\'travel.request.create\', employee, fields])'));
    });
  });
}
