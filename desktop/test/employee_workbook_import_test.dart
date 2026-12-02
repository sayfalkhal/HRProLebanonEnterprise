import 'package:excel/excel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/data/employee_workbook_import.dart';

void main() {
  test(
    'reads Arabic headers and typed Excel dates, flags workbook duplicates',
    () {
      final excel = Excel.createExcel();
      final sheet = excel[excel.getDefaultSheet()!];
      sheet.appendRow([
        TextCellValue('Matricule'),
        TextCellValue('Date d’embauche'),
        TextCellValue('الاسم بالعربية'),
        TextCellValue('Email'),
        TextCellValue('عدد المعالين'),
      ]);
      sheet.appendRow([
        TextCellValue('EMP-001'),
        DateCellValue(year: 2024, month: 2, day: 29),
        TextCellValue('سارة حداد'),
        TextCellValue('sara@example.invalid'),
        IntCellValue(2),
      ]);
      sheet.appendRow([
        TextCellValue('EMP-001'),
        TextCellValue('2024-03-01'),
        TextCellValue('رامي خوري'),
        TextCellValue('sara@example.invalid'),
        IntCellValue(0),
      ]);

      final preview = EmployeeWorkbookPreview.parse(excel.save()!);
      expect(preview.sheetName, 'Sheet1');
      expect(preview.rows, hasLength(2));
      expect(preview.validCount, 1);
      expect(preview.invalidCount, 1);
      expect(preview.rows.first.rowNumber, 2);
      expect(preview.rows.first.nameAr, 'سارة حداد');
      expect(preview.rows.first.hireDate, '2024-02-29');
      expect(
        (preview.rows.first.fields['personal']
            as Map<String, Object?>)['dependents'],
        2,
      );
      expect(preview.rows.last.errorCode, 'duplicate_in_workbook');
    },
  );

  test('requires the name and hire date columns and rejects invalid dates', () {
    final missingHeaders = Excel.createExcel();
    final missingSheet = missingHeaders[missingHeaders.getDefaultSheet()!];
    missingSheet.appendRow([TextCellValue('employee_no')]);
    expect(
      () => EmployeeWorkbookPreview.parse(missingHeaders.save()!),
      throwsA(isA<FormatException>()),
    );

    final badDate = Excel.createExcel();
    final sheet = badDate[badDate.getDefaultSheet()!];
    sheet.appendRow([TextCellValue('name_ar'), TextCellValue('hire_date')]);
    sheet.appendRow([TextCellValue('سارة'), TextCellValue('2024-02-30')]);
    expect(
      EmployeeWorkbookPreview.parse(badDate.save()!).rows.single.errorCode,
      'hire_date_invalid',
    );
  });
}
