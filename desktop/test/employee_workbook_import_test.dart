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

  test('rejects empty, unreadable, and over-limit workbook bytes', () {
    expect(
      () => EmployeeWorkbookPreview.parse(const <int>[]),
      throwsA(
        isA<FormatException>().having(
          (error) => error.message,
          'message',
          'workbook_size',
        ),
      ),
    );
    expect(
      () => EmployeeWorkbookPreview.parse([0]),
      throwsA(
        isA<FormatException>().having(
          (error) => error.message,
          'message',
          'workbook_unreadable',
        ),
      ),
    );
    expect(
      () => EmployeeWorkbookPreview.parse(
        List<int>.filled(EmployeeWorkbookPreview.maxBytes + 1, 0),
      ),
      throwsA(
        isA<FormatException>().having(
          (error) => error.message,
          'message',
          'workbook_size',
        ),
      ),
    );
    expect(
      () => EmployeeWorkbookPreview.parse(
        List<int>.filled(EmployeeWorkbookPreview.maxBytes, 0),
      ),
      throwsA(
        isA<FormatException>().having(
          (error) => error.message,
          'message',
          isNot('workbook_size'),
        ),
      ),
    );

    final emptySheet = Excel.createExcel();
    expect(
      () => EmployeeWorkbookPreview.parse(emptySheet.save()!),
      throwsA(
        isA<FormatException>().having(
          (error) => error.message,
          'message',
          'headers_missing',
        ),
      ),
    );
  });

  test('rejects duplicate mapped headers and formula cells', () {
    final duplicateHeaders = Excel.createExcel();
    final duplicateSheet =
        duplicateHeaders[duplicateHeaders.getDefaultSheet()!];
    duplicateSheet.appendRow([
      TextCellValue('name_ar'),
      TextCellValue('hire_date'),
      TextCellValue('employee_no'),
      TextCellValue('staff_no'),
    ]);
    duplicateSheet.appendRow([
      TextCellValue('سارة'),
      TextCellValue('2024-01-01'),
      TextCellValue('EMP-001'),
      TextCellValue('EMP-002'),
    ]);
    expect(
      () => EmployeeWorkbookPreview.parse(duplicateHeaders.save()!),
      throwsA(
        isA<FormatException>().having(
          (error) => error.message,
          'message',
          'headers_duplicate',
        ),
      ),
    );

    final formulaWorkbook = Excel.createExcel();
    final formulaSheet = formulaWorkbook[formulaWorkbook.getDefaultSheet()!];
    formulaSheet.appendRow([
      TextCellValue('name_ar'),
      TextCellValue('hire_date'),
    ]);
    formulaSheet.appendRow([
      FormulaCellValue('1+1'),
      TextCellValue('2024-01-01'),
    ]);
    expect(
      EmployeeWorkbookPreview.parse(
        formulaWorkbook.save()!,
      ).rows.single.errorCode,
      'formula_not_supported',
    );
  });

  test('enforces the 500 row and 32 column workbook limits', () {
    Excel makeWorkbook({required int dataRows, required int columns}) {
      final workbook = Excel.createExcel();
      final sheet = workbook[workbook.getDefaultSheet()!];
      final headers = <CellValue?>[
        TextCellValue('name_ar'),
        TextCellValue('hire_date'),
        for (var column = 3; column <= columns; column++)
          TextCellValue('unknown_$column'),
      ];
      final values = <CellValue?>[
        TextCellValue('سارة'),
        TextCellValue('2024-01-01'),
        for (var column = 3; column <= columns; column++)
          TextCellValue('ignored'),
      ];
      sheet.appendRow(headers);
      for (var row = 0; row < dataRows; row++) {
        sheet.appendRow([
          TextCellValue('موظف $row'),
          TextCellValue('2024-01-01'),
          ...values.skip(2),
        ]);
      }
      return workbook;
    }

    final maxRows = makeWorkbook(dataRows: 500, columns: 2);
    expect(
      EmployeeWorkbookPreview.parse(maxRows.save()!).rows,
      hasLength(500),
    );
    final tooManyRows = makeWorkbook(dataRows: 501, columns: 2);
    expect(
      () => EmployeeWorkbookPreview.parse(tooManyRows.save()!),
      throwsA(
        isA<FormatException>().having(
          (error) => error.message,
          'message',
          'workbook_limits',
        ),
      ),
    );

    expect(
      EmployeeWorkbookPreview.parse(
        makeWorkbook(dataRows: 1, columns: 32).save()!,
      ).validCount,
      1,
    );
    expect(
      () => EmployeeWorkbookPreview.parse(
        makeWorkbook(dataRows: 1, columns: 33).save()!,
      ),
      throwsA(
        isA<FormatException>().having(
          (error) => error.message,
          'message',
          'workbook_limits',
        ),
      ),
    );
  });

  test('flags malformed optional fields and skips blank rows', () {
    final workbook = Excel.createExcel();
    final sheet = workbook[workbook.getDefaultSheet()!];
    sheet.appendRow([
      TextCellValue('name_ar'),
      TextCellValue('hire_date'),
      TextCellValue('email'),
      TextCellValue('employment_type'),
      TextCellValue('job_title'),
      TextCellValue('phone'),
      TextCellValue('dependents'),
    ]);
    sheet.appendRow([
      TextCellValue('موظف بريد'),
      TextCellValue('2024-01-01'),
      TextCellValue('not-an-email'),
    ]);
    sheet.appendRow([
      TextCellValue('موظف نوع'),
      TextCellValue('2024-01-01'),
      null,
      TextCellValue('seasonal_unknown'),
    ]);
    sheet.appendRow([
      TextCellValue('موظف عنوان'),
      TextCellValue('2024-01-01'),
      null,
      null,
      TextCellValue(List<String>.filled(121, 'x').join()),
    ]);
    sheet.appendRow([
      TextCellValue('موظف هاتف'),
      TextCellValue('2024-01-01'),
      null,
      null,
      null,
      TextCellValue('bad\u0000phone'),
    ]);
    sheet.appendRow([
      TextCellValue('موظف معالين'),
      TextCellValue('2024-01-01'),
      null,
      null,
      null,
      null,
      IntCellValue(31),
    ]);
    sheet.appendRow([
      TextCellValue(''),
      TextCellValue(''),
      TextCellValue(''),
      TextCellValue(''),
      TextCellValue(''),
      TextCellValue(''),
      TextCellValue(''),
    ]);
    sheet.appendRow([
      TextCellValue('SPARSE-01'),
      TextCellValue('موظف ناقص التاريخ'),
      null,
      null,
      null,
      null,
      null,
    ]);

    final preview = EmployeeWorkbookPreview.parse(workbook.save()!);
    expect(preview.rows, hasLength(6));
    expect(preview.rows.map((row) => row.errorCode), [
      'email_invalid',
      'employment_type_invalid',
      'field_too_long',
      'field_too_long',
      'dependents_invalid',
      'hire_date_invalid',
    ]);
  });

  test('skips an interior blank row and preserves sparse source row numbers', () {
    final workbook = Excel.createExcel();
    final sheet = workbook[workbook.getDefaultSheet()!];
    sheet.appendRow([
      TextCellValue('name_ar'),
      null,
      TextCellValue('hire_date'),
      null,
      TextCellValue('employee_no'),
    ]);
    sheet.appendRow([
      TextCellValue(''),
      TextCellValue(''),
      TextCellValue(''),
      TextCellValue(''),
      TextCellValue(''),
    ]);
    sheet.appendRow([
      TextCellValue('موظف اصطناعي'),
      null,
      TextCellValue('2024-01-01'),
      null,
      TextCellValue('SPARSE-01'),
    ]);

    final preview = EmployeeWorkbookPreview.parse(workbook.save()!);
    expect(preview.rows, hasLength(1));
    expect(preview.rows.single.rowNumber, 3);
    expect(preview.rows.single.isValid, isTrue);
    expect(preview.rows.single.employeeNo, 'SPARSE-01');
    expect(preview.rows.single.hireDate, '2024-01-01');
  });
}
