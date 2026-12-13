import 'dart:io';

import 'package:test/test.dart';

void main() {
  test('report catalog capabilities match existing report read gates', () {
    final local = File('lib/src/data/reports_catalog.dart');
    final source = (local.existsSync()
            ? local
            : File('backend/lib/src/data/reports_catalog.dart'))
        .readAsStringSync();

    expect(
      source,
      contains("WHERE u.id=CAST(@actor AS uuid) AND u.disabled_at IS NULL"),
    );
    expect(
      source,
      contains("hr.can_access(CAST(@company AS uuid),'employee.read_sensitive')"),
    );
    expect(
      source,
      contains("hr.can_access(CAST(@company AS uuid),'employee.read')"),
    );
    expect(
      source,
      contains("hr.can_access(CAST(@company AS uuid),'employee.manage')"),
    );
    expect(source, contains("'can_read': sensitive && employeeRows"));
    expect(source, contains("'can_read': sensitive"));
    expect(source, contains("'id': 'attendance'"));
    expect(source, contains("'id': 'payroll'"));
    expect(source, isNot(contains('FROM hr.attendance_')));
    expect(source, isNot(contains('FROM hr.payroll_')));
  });

  test('report catalog request is authenticated read-only and unfiltered', () {
    final local = File('lib/src/infrastructure/reports_catalog_request.dart');
    final source = (local.existsSync()
            ? local
            : File('backend/lib/src/infrastructure/reports_catalog_request.dart'))
        .readAsStringSync();

    expect(source, contains(r"'/v1/companies/($directoryUuid)/reports/catalog$'"));
    expect(source, contains("if (request.method != 'GET')"));
    expect(source, contains("{'error': 'method_not_allowed'}"));
    expect(source, contains('request.uri.queryParameters.isNotEmpty'));
    expect(source, contains("{'error': 'invalid_report_catalog_request'}"));
    expect(source, contains('store.sessionUser(token)'));
    expect(source, contains("{'error': 'unauthorized'}"));
  });
}
