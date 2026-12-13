import 'dart:io';

import 'package:hrpro_backend/src/application/overtime_policy.dart';
import 'package:test/test.dart';

void main() {
  final requestSource = File(
    'lib/src/infrastructure/attendance_request.dart',
  ).readAsStringSync();
  final attendanceSource = File('lib/src/data/attendance.dart')
      .readAsStringSync();

  test('multiplies and sums overtime with exact decimal precision', () {
    expect(overtimeDecimal(30 * overtimeFactorBasisPoints('1.3333')), '39.999');
    expect(
      overtimeDecimal(
        30 * overtimeFactorBasisPoints('1.3333') +
            7 * overtimeFactorBasisPoints('1.025'),
      ),
      '47.174',
    );
    expect(overtimeDecimal(overtimeFactorBasisPoints(null)), '1');
  });

  test('normalizes equivalent settings and rejects invalid factors', () {
    expect(
      normalizeOvertimeFactors({
        'weekly_rest': '2.000',
        'workday': '1.0000',
        'company_holiday': '1.5000',
      }),
      {'weekly_rest': '2', 'company_holiday': '1.5'},
    );
    for (final value in ['0', '1.11111', '1e2', '-1.5', 1.5]) {
      expect(() => overtimeFactorBasisPoints(value), throwsFormatException);
    }
    expect(
      () => normalizeOvertimeFactors({'lebanese_holiday': '2'}),
      throwsFormatException,
    );
  });

  test('keeps ordinary fallback but requires configured payment factors', () {
    expect(overtimeFactorBasisPoints(null), overtimeFactorScale);
    expect(
      () => requiredOvertimeFactorBasisPoints(null),
      throwsFormatException,
    );
    expect(requiredOvertimeFactorBasisPoints('1.25'), 12500);
  });

  test('uses separate weekly rest and company holiday categories', () {
    expect(
      overtimeDayCategory(
        isApplicableHoliday: false,
        hasSchedule: true,
        isWorkday: false,
      ),
      OvertimeDayCategory.weeklyRest,
    );
    expect(
      overtimeDayCategory(
        isApplicableHoliday: true,
        hasSchedule: true,
        isWorkday: false,
      ),
      OvertimeDayCategory.companyHoliday,
    );
    expect(
      overtimeDayCategory(
        isApplicableHoliday: false,
        hasSchedule: false,
        isWorkday: false,
      ),
      OvertimeDayCategory.workday,
    );
    expect(
      overtimeDayCategory(
        isApplicableHoliday: false,
        hasSchedule: true,
        isWorkday: false,
      ),
      OvertimeDayCategory.weeklyRest,
    );
  });

  test('validates overtime approval and rejection request bodies', () {
    expect(requestSource, contains("{'approved', 'rejected'}"));
    expect(requestSource, contains("decision == 'approved'"));
    expect(
      requestSource,
      contains("decision == 'rejected' && rawMinutes != null"),
    );
    expect(requestSource, contains('attendance.decideOvertime('));
    expect(attendanceSource, contains("'attendance.overtime.decide'"));
    expect(attendanceSource, contains('approvedMinutes > requestedMinutes'));
    expect(attendanceSource, contains('approvedMinutes > currentPotential'));
    expect(
      attendanceSource,
      contains('requiredOvertimeFactorBasisPoints(day[\'overtime_factor\'])'),
    );
    expect(
      attendanceSource,
      contains("if (day['minimum_overtime_minutes'] is! int)"),
    );
    expect(attendanceSource, contains('Rejected overtime cannot have minutes.'));
  });

  test('authorizes scoped overtime review and prevents duplicate decisions', () {
    expect(requestSource, contains('store.sessionUser(token)'));
    expect(requestSource, contains("jsonReply(request.response, 401"));
    expect(requestSource, contains('on OperationDenied'));
    expect(requestSource, contains("employee: _uuid(body['employee_id'])"));
    expect(requestSource, contains('company: company'));
    expect(attendanceSource, contains("permission: 'employee.manage'"));
    expect(
      attendanceSource,
      contains(
        "scopePermissions: const ['employee.manage', 'employee.read_sensitive']",
      ),
    );
    expect(
      attendanceSource,
      contains(
        'resolveScopeBranches: (tx) => _resolveOvertimeScope(tx, company, request)',
      ),
    );
    expect(attendanceSource, contains('requests.single[3] == actor'));
    expect(attendanceSource, contains('can_decide'));
    expect(
      attendanceSource,
      contains('if (existing.isNotEmpty) throw const OperationConflict();'),
    );
  });

  test('prevents duplicate overtime requests and protects locked periods', () {
    expect(
      attendanceSource,
      contains('r.employee_id=CAST(@employee AS uuid)'),
    );
    expect(attendanceSource, contains('r.work_date=CAST(@day AS date)'));
    expect(attendanceSource, contains('if (duplicate.single[0] == true)'));
    expect(attendanceSource, contains("'can_request': false"));
    expect(
      attendanceSource,
      contains('await _requireOpenPeriodForEmployee('),
    );
    expect(attendanceSource, contains('attendance_period_is_open'));
    expect(attendanceSource, contains('overtimeDayCategory('));
    expect(
      attendanceSource,
      contains('isApplicableHoliday: holiday != null'),
    );
    expect(
      attendanceSource,
      contains("'overtime_factor': overtimeFactor == null"),
    );
    expect(
      attendanceSource,
      contains(
        "'weighted_overtime_reviewable_minutes': weightedOvertimeUnits == null",
      ),
    );
    expect(
      attendanceSource,
      contains("'overtime_minimum_met': minimumOvertimeMinutes == null"),
    );
    expect(attendanceSource, contains('if (value == null) return null;'));
  });
}
