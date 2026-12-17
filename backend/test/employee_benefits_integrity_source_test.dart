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
  final data = File('lib/src/data/employee_benefits.dart').readAsStringSync();
  final idempotency = File(
    'lib/src/application/idempotent_operations.dart',
  ).readAsStringSync();
  final schema = File('../db/migrations/102_employee_benefits.sql')
      .readAsStringSync();

  group('F38 employee benefits integrity source contract (NOT RUN)', () {
    test('plan versions keep contributions and effective dates separate', () {
      final saveVersion = _section(
        data,
        'Future<void> _insertPlanVersion(',
        'Future<Map<String, dynamic>> _plan(',
      );
      final resolveVersion = _section(
        data,
        'Future<Result> _planVersionAt(',
        'Future<void> _assertDocuments(',
      );
      final versionTable = _section(
        schema,
        'CREATE TABLE hr.benefit_plan_version (',
        'CREATE INDEX benefit_plan_version_effective_idx',
      );

      expect(saveVersion, contains('effective_from,effective_to'));
      expect(
        saveVersion,
        contains('employee_contribution_minor,employer_contribution_minor,currency'),
      );
      expect(
        saveVersion,
        contains("'employee_contribution': fields['employee_contribution_minor']"),
      );
      expect(
        saveVersion,
        contains("'employer_contribution': fields['employer_contribution_minor']"),
      );
      expect(resolveVersion, contains('pv.effective_from<=CAST(@effective AS date)'));
      expect(
        resolveVersion,
        contains('(pv.effective_to IS NULL OR pv.effective_to>=CAST(@effective AS date))'),
      );
      expect(versionTable, contains('employee_contribution_minor bigint CHECK'));
      expect(versionTable, contains('employer_contribution_minor bigint CHECK'));
      expect(versionTable, contains('CHECK (effective_to IS NULL OR effective_to>=effective_from)'));
      expect(
        versionTable,
        contains('employee_contribution_minor IS NULL AND employer_contribution_minor IS NULL'),
        reason: 'both contribution amounts may remain unspecified without inventing rates',
      );
      expect(data.toLowerCase(), isNot(contains('nssf')));
    });

    test('enrollment writes are idempotent and reject duplicate document links', () {
      final request = _section(
        data,
        'Future<Map<String, dynamic>> requestEnrollment(',
        'Future<Result> _planVersionAt(',
      );
      final documentGuard = _section(
        data,
        'Future<void> _assertDocuments(',
        'Future<void> _insertDependents(',
      );
      final receiptWrite = _section(
        idempotency,
        'Future<Map<String, dynamic>> apply({',
        'static Future<void> acquireAuthorizationGate(',
      );

      expect(request, contains('operations.apply('));
      expect(request, contains("permission: 'benefit.enroll'"));
      expect(request, contains('scopeEmployee: employee'));
      expect(request, contains("scopePermissions: ['benefit.enroll', 'employee.read_sensitive']"));
      expect(request, contains("'employee.benefit_enrollment.request'"));
      expect(request, contains('employeeVersion'));
      expect(request, contains('cipher.fingerprint(jsonEncode(dependents))'));
      expect(request, contains('[...documentIds]..sort()'));
      expect(receiptWrite, contains('ON CONFLICT (company_id,user_id,operation_id) DO NOTHING'));
      expect(receiptWrite, contains('request_digest'));
      expect(receiptWrite, contains('OperationConflict'));
      expect(documentGuard, contains('ids.toSet().length != ids.length'));
      expect(documentGuard, contains('company_id=CAST(@company AS uuid)'));
      expect(documentGuard, contains('employee_id=CAST(@employee AS uuid)'));
      expect(documentGuard, contains('archived_at IS NULL'));
    });

    test('dependent and document data stay encrypted behind sensitive access', () {
      final insertDependents = _section(
        data,
        'Future<void> _insertDependents(',
        'Future<void> _linkDocuments(',
      );
      final enrollmentRead = _section(
        data,
        'Future<Map<String, dynamic>> _enrollment(',
        'Future<List<Map<String, dynamic>>> history(',
      );
      final documentDownload = _section(
        data,
        'Future<Map<String, dynamic>> downloadDocument(',
        'Future<List<Map<String, dynamic>>> exportEnrollments(',
      );
      final enrollmentTable = _section(
        schema,
        'CREATE TABLE hr.employee_benefit_enrollment_dependents (',
        'CREATE TABLE hr.employee_benefit_enrollment_document (',
      );

      expect(insertDependents, contains('cipher.encrypt('));
      expect(insertDependents, contains('payload_ciphertext'));
      expect(enrollmentTable, contains('payload_ciphertext bytea NOT NULL'));
      expect(enrollmentRead, contains('if (includeSensitive)'));
      expect(enrollmentRead, contains('cipher.decrypt('));
      expect(documentDownload, contains("_requireEmployee(tx, company, employee, 'benefit.review')"));
      expect(documentDownload, contains('doc.archived_at IS NULL'));
      expect(documentDownload, contains('cipher.decrypt('));
      expect(documentDownload, contains("action: 'employee.benefit_document_downloaded'"));
    });
  });
}
