import 'dart:io';

import 'package:test/test.dart';

String _section(String source, String start, String end) {
  final startAt = source.indexOf(start);
  if (startAt < 0) throw StateError('Missing source start: $start');
  final endAt = source.indexOf(end, startAt + start.length);
  if (endAt < 0) throw StateError('Missing source end: $end');
  return source.substring(startAt, endAt);
}

void main() {
  final data = File('lib/src/data/employee_eos_policy_sources.dart')
      .readAsStringSync();
  final request = File('lib/src/infrastructure/employee_eos_policy_sources_request.dart')
      .readAsStringSync();
  final schema = File(
    '../db/migrations/121_employee_eos_policy_source_versions.sql',
  ).readAsStringSync();

  group('T075 F41 policy-source integrity source contracts (NOT RUN)', () {
    test('policy provenance and dates are caller-supplied metadata', () {
      final fields = _section(
        request,
        'Map<String, dynamic> _sourceFields(',
        'String? _digest(',
      );
      for (final field in [
        'source_title',
        'jurisdiction_reference',
        'source_reference',
        'source_published_on',
        'effective_from',
        'effective_to',
        'content_sha256',
      ]) {
        expect(fields, contains("'$field'"));
      }
      expect(fields, contains("_date(body['effective_from'], 'effective_from')"));
      expect(fields, contains("_date(body['effective_to'], 'effective_to')"));
      expect(fields, contains("_date(body['source_published_on'], 'source_published_on')"));
      expect(fields, contains("body['source_published_on'] == null"));
      expect(fields, contains("body['effective_to'] == null"));

      final date = _section(request, 'String _date(', 'String _text(');
      expect(date, contains(r"RegExp(r'^\d{4}-\d{2}-\d{2}$')"));
      expect(date, contains('DateTime.tryParse(value)'));
      expect(date, contains("date.toIso8601String().substring(0, 10) != value"));
      expect(schema, contains('CHECK (effective_to IS NULL OR effective_to>=effective_from)'));
    });

    test('source fields are scoped, append-only, versioned, and audited', () {
      final list = _section(
        data,
        'Future<Map<String, dynamic>> list({',
        'Future<Map<String, dynamic>> append({',
      );
      expect(list, contains("_companyAccess(tx, company, 'employee.read_sensitive')"));
      expect(list, contains('WHERE company_id=CAST(@company AS uuid)'));
      expect(list, contains("'source_reference': row[4]"));
      expect(list, contains("'effective_from': row[6]"));
      expect(list, contains("'effective_to': row[7]"));

      final append = _section(
        data,
        'Future<Map<String, dynamic>> append({',
        'Future<bool> _companyAccess(',
      );
      expect(append, contains('operations.apply('));
      expect(append, contains("permission: 'employee.manage'"));
      expect(append, contains("scopePermissions: const ['employee.manage','employee.read_sensitive']"));
      expect(append, contains("'employee.eos.policy_source.append'"));
      expect(append, contains('COALESCE(MAX(source_version),0)+1'));
      expect(append, contains('source_published_on,effective_from,effective_to'));
      expect(append, contains("'effective_from': source['effective_from']"));
      expect(append, contains("'effective_to': source['effective_to']"));
      expect(append, contains("'published': source['source_published_on']"));
      expect(append, contains("'employee.eos_policy_source_recorded'"));
      expect(append, contains("'source_version': version"));
      expect(append, contains("'verification_status': 'unverified'"));
      final auditDetails = _section(
        append,
        "'details': jsonEncode({",
        '}),',
      );
      expect(auditDetails, contains("'source_id': id"));
      expect(auditDetails, contains("'source_version': version"));
      expect(auditDetails, contains("'verification_status': 'unverified'"));
      expect(auditDetails, isNot(contains('source_title')));
      expect(auditDetails, isNot(contains('jurisdiction_reference')));
      expect(auditDetails, isNot(contains('source_reference')));
      expect(auditDetails, isNot(contains('content_sha256')));

      expect(schema, contains('ENABLE ROW LEVEL SECURITY'));
      expect(schema, contains("hr.can_access(company_id,'employee.read_sensitive')"));
      expect(schema, contains("hr.can_access(NEW.company_id,'employee.manage')"));
      expect(schema, contains("hr.can_access(NEW.company_id,'employee.read_sensitive')"));
      expect(schema, contains('UNIQUE(company_id,source_version)'));
      expect(schema, contains('pg_advisory_xact_lock('));
      expect(schema, contains('SELECT COALESCE(MAX(source_version),0)+1 INTO expected_version'));
      expect(schema, contains('AND c.archived_at IS NULL'));
      expect(schema, contains("USING ERRCODE='P0409'"));
      expect(schema, contains('employee_eos_policy_source_version_immutable'));
      expect(schema, contains('BEFORE UPDATE OR DELETE'));
      expect(schema, contains('REVOKE UPDATE,DELETE ON hr.employee_eos_policy_source_version'));
    });

    test('dates and content digest are validated without legal interpretation', () {
      final fields = _section(
        request,
        'Map<String, dynamic> _sourceFields(',
        'String? _digest(',
      );
      expect(fields, contains("'content_sha256': _digest(body['content_sha256'])"));
      expect(request, contains(r"RegExp(r'^[a-fA-F0-9]{64}$')"));
      expect(request, contains("case '23514' || '23503' || '22P02' || '22007' || '22008':"));
      expect(request, contains("{'error': 'invalid_eos_policy_source'}"));
      expect(schema, contains("CHECK (verification_status='unverified')"));
      expect(schema, contains("NEW.verification_status IS DISTINCT FROM 'unverified'"));
    });

    test('only the metadata registry is exposed; calculation remains blocked', () {
      expect(
        request,
        contains(r"'^/v1/companies/($directoryUuid)/eos/policy-sources\$'"),
      );
      expect(request, contains("if (request.method == 'GET')"));
      expect(request, contains("if (request.method == 'POST')"));
      expect(request, contains("'method_not_allowed'"));
      final fields = _section(
        request,
        'Map<String, dynamic> _sourceFields(',
        'String? _digest(',
      );
      expect(fields, isNot(contains('verification_status')));
      expect(request, isNot(contains('/calculate')));
      expect(request, isNot(contains('/settlement')));
      expect(data, isNot(contains('calculate')));
      expect(data, isNot(contains('settlement_amount')));
      expect(data, contains("'verification_status': 'unverified'"));
    });
  });
}
