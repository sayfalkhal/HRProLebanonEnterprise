import 'dart:convert';
import 'dart:io';

import 'package:excel/excel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/data/attendance_import.dart';

void main() {
  test('previews valid CSV rows and keeps unmatched codes for review', () {
    final preview = AttendanceImportPreview.parse(
      utf8.encode(
        'employee_no,occurred_at,direction,source_key\n'
        'SYNTH-01,2026-06-01T09:00:00+03:00,in,evt-1\n'
        'UNKNOWN-02,2026-06-01T17:00:00Z,غير معروفة,evt-2\n',
      ),
      'attendance.csv',
    );

    expect(preview.source, 'csv');
    expect(preview.validCount, 2);
    expect(preview.invalidCount, 0);
    expect(preview.rows.first.employeeCode, 'SYNTH-01');
    expect(preview.rows.first.direction, 'in');
    expect(preview.rows.first.occurredAt, '2026-06-01T06:00:00.000Z');
    expect(preview.rows.last.direction, 'unknown');
  });

  test('previews device exports by device user code', () {
    final preview = AttendanceImportPreview.parse(
      utf8.encode(
        'device_user_code,occurred_at,direction,source_key\n'
        'CLOCK-01,2026-06-01T09:00:00+03:00,in,event-01\n',
      ),
      'device-export.csv',
      deviceExport: true,
    );

    expect(preview.deviceExport, isTrue);
    expect(preview.validCount, 1);
    expect(preview.rows.single.employeeCode, 'CLOCK-01');
    expect(
      () => AttendanceImportPreview.parse(
        utf8.encode(
          'employee_no,occurred_at,direction\n'
          'SYNTH-01,2026-06-01T09:00:00Z,in\n',
        ),
        'device-export.csv',
        deviceExport: true,
      ),
      throwsA(
        isA<FormatException>().having(
          (error) => error.message,
          'message',
          'attendance_device_headers_required',
        ),
      ),
    );
  });

  test('reports invalid timestamps and required-column errors', () {
    final preview = AttendanceImportPreview.parse(
      utf8.encode(
        'employee_code,timestamp,event\n'
        'SYNTH-01,2026-06-01T09:00:00,in\n'
        'SYNTH-02,2026-06-01T09:00:00+03:00,out\n',
      ),
      'attendance.csv',
    );
    expect(preview.validCount, 1);
    expect(preview.invalidCount, 1);
    expect(preview.rows.first.error, 'timestamp');

    expect(
      () => AttendanceImportPreview.parse(
        utf8.encode('employee_no,occurred_at\nSYNTH-01,2026-06-01T09:00:00Z'),
        'bad.csv',
      ),
      throwsFormatException,
    );
  });

  test('supports escaped commas and quoted line breaks', () {
    final preview = AttendanceImportPreview.parse(
      utf8.encode(
        'employee_no,occurred_at,direction\n'
        '"SYNTH,01",2026-06-01T09:00:00Z,in\n',
      ),
      'attendance.csv',
    );
    expect(preview.rows.single.employeeCode, 'SYNTH,01');
  });

  test('reads text-based Excel attendance rows', () {
    final workbook = Excel.createExcel();
    final sheet = workbook[workbook.getDefaultSheet()!];
    sheet.appendRow([
      TextCellValue('employee_no'),
      TextCellValue('occurred_at'),
      TextCellValue('direction'),
    ]);
    sheet.appendRow([
      TextCellValue('SYNTH-XLSX'),
      TextCellValue('2026-06-01T09:00:00+03:00'),
      TextCellValue('out'),
    ]);

    final preview = AttendanceImportPreview.parse(
      workbook.save()!,
      'attendance.xlsx',
    );
    expect(preview.source, 'excel');
    expect(preview.validCount, 1);
    expect(preview.rows.single.direction, 'out');
  });

  test('previews a sourced annual public holiday CSV', () {
    final preview = PublicHolidayCalendarPreview.parse(
      utf8.encode(
        'holiday_on,name_ar,name_en,source_reference,public_source_scope,public_date_status\n'
        '2026-05-01,عيد العمال,Labour Day,https://example.test/labour,decree_15215,confirmed\n',
      ),
      'holidays.csv',
    );

    expect(preview.source, 'csv');
    expect(preview.calendarYear, 2026);
    expect(preview.validCount, 1);
    expect(preview.rows.single.toRequestEntry()['holiday_on'], '2026-05-01');
  });

  test('bundled Lebanese 2026 holiday references are import-ready', () async {
    final preview = PublicHolidayCalendarPreview.parse(
      File('assets/data/official_public_holidays_2026.csv').readAsBytesSync(),
      'official_public_holidays_2026.csv',
    );

    expect(preview.calendarYear, 2026);
    expect(preview.validCount, 24);
    expect(preview.invalidCount, 0);
    expect(preview.rows.map((row) => row.holidayOn).toSet(), hasLength(24));
    expect(
      preview.rows.where((row) => row.publicDateStatus == 'tentative'),
      hasLength(4),
    );
    expect(
      preview.rows.every(
        (row) => row.toRequestEntry()['source_reference'] != '',
      ),
      isTrue,
    );
  });

  test('reads annual public holiday rows from Excel', () {
    final workbook = Excel.createExcel();
    final sheet = workbook[workbook.getDefaultSheet()!];
    sheet.appendRow([
      TextCellValue('holiday_on'),
      TextCellValue('name_en'),
      TextCellValue('source_reference'),
      TextCellValue('public_source_scope'),
      TextCellValue('public_date_status'),
    ]);
    sheet.appendRow([
      TextCellValue('2026-11-22'),
      TextCellValue('Independence Day'),
      TextCellValue('https://example.test/independence'),
      TextCellValue('prime_minister_memo'),
      TextCellValue('confirmed'),
    ]);

    final preview = PublicHolidayCalendarPreview.parse(
      workbook.save()!,
      'holidays.xlsx',
    );
    expect(preview.source, 'excel');
    expect(preview.calendarYear, 2026);
    expect(preview.validCount, 1);
  });

  test('flags duplicate and mixed-year holiday dates', () {
    final preview = PublicHolidayCalendarPreview.parse(
      utf8.encode(
        'date,name_en,source_url,source_scope,date_status\n'
        '2026-01-01,New Year,https://example.test/2026,other_official_source,confirmed\n'
        '2026-01-01,Duplicate,https://example.test/duplicate,other_official_source,confirmed\n'
        '2027-01-01,Next year,https://example.test/2027,other_official_source,confirmed\n',
      ),
      'invalid-calendar.csv',
    );
    expect(preview.validCount, 1);
    expect(preview.rows[1].error, 'public_calendar_duplicate_date');
    expect(preview.rows[2].error, 'public_calendar_mixed_years');
  });
}
