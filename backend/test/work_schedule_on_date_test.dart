import 'package:hrpro_backend/src/application/work_schedule_on_date.dart';
import 'package:test/test.dart';

void main() {
  group('applicable holiday resolution', () {
    test('keeps legacy company holidays applicable when status is absent', () {
      final holiday = applicableHolidayOnDate({
        'company_holiday': {'id': 'legacy-company-holiday'},
      });

      expect(holiday, {'id': 'legacy-company-holiday'});
    });

    test('falls back to an applicable public reference when the company '
        'holiday is not applicable', () {
      final holiday = applicableHolidayOnDate({
        'company_holiday': {
          'id': 'excluded-company-holiday',
          'applicability_status': 'not_applicable',
        },
        'public_reference': {
          'id': 'applicable-public-reference',
          'applicability_status': 'applicable',
        },
      });

      expect(holiday, {
        'id': 'applicable-public-reference',
        'applicability_status': 'applicable',
      });
    });

    test('does not fall back to a public reference marked for review', () {
      final holiday = applicableHolidayOnDate({
        'company_holiday': {
          'id': 'excluded-company-holiday',
          'applicability_status': 'not_applicable',
        },
        'public_reference': {
          'id': 'unreviewed-public-reference',
          'applicability_status': 'review_required',
        },
      });

      expect(holiday, isNull);
    });
  });
}
