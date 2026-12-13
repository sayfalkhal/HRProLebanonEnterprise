import 'dart:io';

import 'package:test/test.dart';

String sourceSection(String source, String start, String end) {
  final startAt = source.indexOf(start);
  if (startAt < 0) throw StateError('Source section not found: $start');
  final endAt = source.indexOf(end, startAt + start.length);
  if (endAt < 0) throw StateError('End of source section not found: $end');
  return source.substring(startAt, endAt);
}

void main() {
  final request = File('lib/src/infrastructure/company_request.dart')
      .readAsStringSync();
  final fields = File('lib/src/infrastructure/directory_input.dart')
      .readAsStringSync();
  final profile = File('../desktop/lib/presentation/company_profile.dart')
      .readAsStringSync();
  final writeCompany = File('../db/migrations/097_company_audit_redaction.sql')
      .readAsStringSync();

  group('F01 company profile source contract (NOT RUN)', () {
    test(
      'existing company profile stays read-only without manage permission',
      () {
      expect(
        profile,
        contains('widget.company != null && !widget.company!.canManage'),
      );
      expect(profile, contains('if (busy || _readOnly ||'));
      expect(profile, contains('final readOnly = _readOnly'));
      expect(profile, contains('readOnly: readOnly'));
      expect(profile, contains('if (!readOnly)'));
      },
    );

    test(
      'company writes require a live authenticated session and explicit methods',
      () {
      expect(
        request,
        contains(r"'/v1/companies(?:/($directoryUuid))?\$'"),
      );
      expect(request, contains('final match = _route.matchAsPrefix(request.uri.path)'));
      expect(request, contains('final token = bearerToken(request)'));
      expect(request, contains('await store.sessionUser(token)'));
      expect(request, contains("('POST', null) => 'create'"));
      expect(request, contains("('PUT', String()) => 'edit'"));
      expect(request, contains("('DELETE', String()) => 'archive'"));
      expect(request, contains("jsonReply(res, 401, {'error': 'unauthorized'})"));
      expect(request, contains("jsonReply(res, 405, {'error': 'method_not_allowed'})"));
      },
    );

    test('the request passes versions, operation IDs, and no archive body', () {
      expect(request, contains('id == null ? null : expectedVersion(request)'));
      expect(request, contains('operationId(request)'));
      expect(request, contains("action == 'archive'"));
      expect(request, contains(': await directoryFields(request, company: true)'));
      expect(request, contains('id == null ? 201 : 200'));
      expect(request, contains("case '42501':"));
      expect(request, contains("case '23505' || 'P0409':"));
    });

    test('company input is constrained to validated directory fields', () {
      final companyFields = sourceSection(
        fields,
        'Future<Map<String, String>> directoryFields(',
        'void jsonReply(',
      );
      expect(
        companyFields,
        contains("request.headers.contentType?.mimeType != 'application/json'"),
      );
      expect(companyFields, contains('bytes.length + chunk.length > 8192'));
      expect(companyFields, contains("for (final lang in ['ar', 'en', 'fr'])"));
      expect(companyFields, contains("'tax_number'"));
      expect(companyFields, contains("'registration_number'"));
      expect(companyFields, contains("'nssf_number'"));
      expect(companyFields, contains("'address'"));
      expect(companyFields, contains("'phone'"));
      expect(companyFields, contains("'currency'"));
      expect(companyFields, contains("RegExp(r'^[A-Z]{3}$')"));
      expect(companyFields, contains('value.runes.length > max'));
    });

    test(
      'database remains the authority for company creation and management permission',
      () {
      final function = sourceSection(
        writeCompany,
        'CREATE OR REPLACE FUNCTION hr.write_company(',
        'REVOKE ALL ON FUNCTION hr.write_company',
      );
      expect(function, contains('SECURITY DEFINER SET search_path=pg_catalog,hr'));
      expect(function, contains("disabled_at IS NULL"));
      expect(function, contains('hr.company_creator WHERE user_id=actor'));
      expect(function, contains("hr.assigned_permission(p_id,'company.manage')"));
      expect(function, contains("RAISE EXCEPTION 'permission denied' USING ERRCODE='42501'"));
      expect(function, contains('prior.version<>p_version'));
      expect(function, contains('prior.archived_at IS NOT NULL'));
      expect(function, contains('hr.company_write_receipt'));
      expect(function, contains("RAISE EXCEPTION 'operation conflict' USING ERRCODE='P0409'"));
      },
    );
  });
}
