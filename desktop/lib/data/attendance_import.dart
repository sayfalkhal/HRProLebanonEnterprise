import 'dart:convert';

import 'package:excel/excel.dart';

class AttendanceImportRow {
  const AttendanceImportRow({
    required this.employeeCode,
    required this.occurredAt,
    required this.direction,
    required this.sourceKey,
    this.error,
  });

  final String employeeCode;
  final String occurredAt;
  final String direction;
  final String sourceKey;
  final String? error;

  bool get isValid => error == null;
}

class AttendanceImportPreview {
  const AttendanceImportPreview({
    required this.rows,
    required this.source,
    this.deviceExport = false,
  });

  final List<AttendanceImportRow> rows;
  final String source;
  final bool deviceExport;
  int get validCount => rows.where((row) => row.isValid).length;
  int get invalidCount => rows.length - validCount;

  factory AttendanceImportPreview.parse(
    List<int> bytes,
    String filename, {
    bool deviceExport = false,
  }) {
    if (bytes.isEmpty || bytes.length > 5 * 1024 * 1024) {
      throw const FormatException('attendance_file_size');
    }
    final extension = filename.toLowerCase().split('.').last;
    final source = switch (extension) {
      'csv' => 'csv',
      'xlsx' => 'excel',
      _ => throw const FormatException('attendance_file_type'),
    };
    final matrix = source == 'csv'
        ? _csv(
            utf8
                .decode(bytes, allowMalformed: false)
                .replaceFirst('\uFEFF', ''),
          )
        : _xlsx(bytes);
    if (matrix.isEmpty || matrix.length < 2) {
      throw const FormatException('attendance_rows_missing');
    }
    if (matrix.length > 501 || matrix.any((row) => row.length > 16)) {
      throw const FormatException('attendance_file_limits');
    }
    final headers = <String, int>{};
    for (var column = 0; column < matrix.first.length; column++) {
      final key = _header(matrix.first[column]);
      if (key.isNotEmpty && headers.containsKey(key)) {
        throw const FormatException('attendance_headers_duplicate');
      }
      if (key.isNotEmpty) headers[key] = column;
    }
    final codeColumn = deviceExport
        ? headers['device_user_code']
        : headers['employee_no'] ?? headers['employee_code'];
    final timeColumn = headers['occurred_at'];
    final directionColumn = headers['direction'];
    if (codeColumn == null || timeColumn == null || directionColumn == null) {
      throw FormatException(
        deviceExport
            ? 'attendance_device_headers_required'
            : 'attendance_headers_required',
      );
    }
    final keyColumn = headers['source_key'];
    final rows = <AttendanceImportRow>[];
    for (var index = 1; index < matrix.length; index++) {
      final values = matrix[index];
      if (values.every((value) => value.trim().isEmpty)) continue;
      final code = _value(values, codeColumn).trim();
      final time = _value(values, timeColumn).trim();
      final rawDirection = _value(values, directionColumn).trim().toLowerCase();
      final sourceKey = keyColumn == null
          ? ''
          : _value(values, keyColumn).trim();
      String? error;
      var canonicalTime = time;
      var direction = _direction(rawDirection);
      if (code.isEmpty || code.runes.length > 160) {
        error = deviceExport ? 'attendance_device_user_code' : 'employee_code';
      } else if (time.isEmpty) {
        error = 'timestamp';
      } else {
        try {
          if (!RegExp(
            r'^\d{4}-\d{2}-\d{2}T.+(?:Z|[+-]\d{2}:\d{2})$',
          ).hasMatch(time)) {
            throw const FormatException();
          }
          canonicalTime = DateTime.parse(time).toUtc().toIso8601String();
        } on FormatException {
          error = 'timestamp';
        }
      }
      if (rawDirection.isEmpty) error ??= 'direction';
      if (sourceKey.runes.length > 200) error ??= 'source_key';
      rows.add(
        AttendanceImportRow(
          employeeCode: code,
          occurredAt: canonicalTime,
          direction: direction,
          sourceKey: sourceKey,
          error: error,
        ),
      );
    }
    if (rows.isEmpty) throw const FormatException('attendance_rows_missing');
    return AttendanceImportPreview(
      rows: rows,
      source: source,
      deviceExport: deviceExport,
    );
  }

  static List<List<String>> _xlsx(List<int> bytes) {
    try {
      final workbook = Excel.decodeBytes(bytes);
      if (workbook.tables.isEmpty) throw const FormatException();
      final table = workbook.tables.values.first;
      return table.rows
          .map(
            (row) => row.map((cell) => cell?.value?.toString() ?? '').toList(),
          )
          .toList();
    } catch (_) {
      throw const FormatException('attendance_workbook_invalid');
    }
  }

  static List<List<String>> _csv(String text) {
    final rows = <List<String>>[];
    final row = <String>[];
    final field = StringBuffer();
    var quoted = false;
    for (var i = 0; i < text.length; i++) {
      final char = text[i];
      if (quoted) {
        if (char == '"') {
          if (i + 1 < text.length && text[i + 1] == '"') {
            field.write('"');
            i++;
          } else {
            quoted = false;
          }
        } else {
          field.write(char);
        }
      } else if (char == '"') {
        if (field.isNotEmpty) {
          throw const FormatException('attendance_csv_invalid');
        }
        quoted = true;
      } else if (char == ',') {
        row.add(field.toString());
        field.clear();
      } else if (char == '\n' || char == '\r') {
        if (char == '\r' && i + 1 < text.length && text[i + 1] == '\n') i++;
        row.add(field.toString());
        field.clear();
        rows.add(List.unmodifiable(row));
        row.clear();
      } else {
        field.write(char);
      }
    }
    if (quoted) throw const FormatException('attendance_csv_invalid');
    if (field.isNotEmpty || row.isNotEmpty) {
      row.add(field.toString());
      rows.add(List.unmodifiable(row));
    }
    return rows;
  }

  static String _header(String value) {
    final normalized = value.trim().toLowerCase().replaceAll(
      RegExp(r'[\s-]+'),
      '_',
    );
    return switch (normalized) {
      'employee_no' ||
      'employee_number' ||
      'الرقم_الوظيفي' ||
      'رقم_الموظف' => 'employee_no',
      'employee_code' ||
      'badge' ||
      'رمز_الموظف' ||
      'رمز_البصمة' => 'employee_code',
      'device_user_code' ||
      'external_user_code' ||
      'user_code' ||
      'user_id' ||
      'رمز_الجهاز' ||
      'رمز_مستخدم_الجهاز' ||
      'رقم_مستخدم_الجهاز' => 'device_user_code',
      'occurred_at' ||
      'timestamp' ||
      'date_time' ||
      'التاريخ_والوقت' => 'occurred_at',
      'direction' || 'event' || 'نوع_الحركة' || 'الحركة' => 'direction',
      'source_key' ||
      'record_id' ||
      'event_id' ||
      'معرف_الحركة' => 'source_key',
      'date' || 'holiday_date' || 'تاريخ_العطلة' => 'holiday_on',
      'official_source' || 'source_url' || 'citation' => 'source_reference',
      'authority_scope' || 'source_scope' => 'public_source_scope',
      'date_status' => 'public_date_status',
      'اسم_عربي' || 'الاسم_بالعربية' => 'name_ar',
      'اسم_انجليزي' || 'الاسم_بالانجليزية' => 'name_en',
      'اسم_فرنسي' || 'الاسم_بالفرنسية' => 'name_fr',
      _ => normalized,
    };
  }

  static String _value(List<String> values, int column) =>
      column < values.length ? values[column] : '';

  static String _direction(String value) => switch (value) {
    'in' || 'clock_in' || 'check_in' || 'دخول' => 'in',
    'out' || 'clock_out' || 'check_out' || 'خروج' => 'out',
    'break_start' || 'pause_start' || 'بداية_استراحة' => 'break_start',
    'break_end' || 'pause_end' || 'نهاية_استراحة' => 'break_end',
    '' => 'unknown',
    _ => 'unknown',
  };
}

class PublicHolidayCalendarRow {
  const PublicHolidayCalendarRow({
    required this.holidayOn,
    required this.nameAr,
    required this.nameEn,
    required this.nameFr,
    required this.sourceReference,
    required this.publicSourceScope,
    required this.publicDateStatus,
    this.error,
  });

  final String holidayOn;
  final String nameAr;
  final String nameEn;
  final String nameFr;
  final String sourceReference;
  final String publicSourceScope;
  final String publicDateStatus;
  final String? error;

  bool get isValid => error == null;

  Map<String, dynamic> toRequestEntry() => {
    'holiday_on': holidayOn,
    'name_ar': nameAr,
    'name_en': nameEn,
    'name_fr': nameFr,
    'source_reference': sourceReference,
    'public_source_scope': publicSourceScope,
    'public_date_status': publicDateStatus,
  };
}

class PublicHolidayCalendarPreview {
  const PublicHolidayCalendarPreview({
    required this.rows,
    required this.source,
  });

  final List<PublicHolidayCalendarRow> rows;
  final String source;

  int get validCount => rows.where((row) => row.isValid).length;
  int get invalidCount => rows.length - validCount;
  int? get calendarYear {
    final years = rows
        .where((row) => row.isValid)
        .map((row) => DateTime.parse(row.holidayOn).year)
        .toSet();
    return years.length == 1 ? years.single : null;
  }

  factory PublicHolidayCalendarPreview.parse(List<int> bytes, String filename) {
    if (bytes.isEmpty || bytes.length > 5 * 1024 * 1024) {
      throw const FormatException('public_calendar_file_size');
    }
    final extension = filename.toLowerCase().split('.').last;
    final source = switch (extension) {
      'csv' => 'csv',
      'xlsx' => 'excel',
      _ => throw const FormatException('public_calendar_file_type'),
    };
    final matrix = source == 'csv'
        ? AttendanceImportPreview._csv(
            utf8
                .decode(bytes, allowMalformed: false)
                .replaceFirst('\uFEFF', ''),
          )
        : AttendanceImportPreview._xlsx(bytes);
    if (matrix.length < 2) {
      throw const FormatException('public_calendar_rows_missing');
    }
    if (matrix.length > 101 || matrix.any((row) => row.length > 16)) {
      throw const FormatException('public_calendar_file_limits');
    }
    final headers = <String, int>{};
    for (var column = 0; column < matrix.first.length; column++) {
      final key = AttendanceImportPreview._header(matrix.first[column]);
      if (key.isNotEmpty && headers.containsKey(key)) {
        throw const FormatException('public_calendar_headers_duplicate');
      }
      if (key.isNotEmpty) headers[key] = column;
    }
    const required = [
      'holiday_on',
      'source_reference',
      'public_source_scope',
      'public_date_status',
    ];
    if (required.any((header) => !headers.containsKey(header)) ||
        !headers.keys.any(
          (header) => const {'name_ar', 'name_en', 'name_fr'}.contains(header),
        )) {
      throw const FormatException('public_calendar_headers_required');
    }
    const validScopes = {
      'decree_15215',
      'prime_minister_memo',
      'bdl_banking_calendar',
      'other_official_source',
    };
    const validDateStatuses = {'confirmed', 'tentative', 'unverified'};
    String value(List<String> row, String name) {
      final column = headers[name];
      return column == null
          ? ''
          : AttendanceImportPreview._value(row, column).trim();
    }

    final seenDates = <String>{};
    final rows = <PublicHolidayCalendarRow>[];
    int? firstYear;
    for (var index = 1; index < matrix.length; index++) {
      final values = matrix[index];
      if (values.every((value) => value.trim().isEmpty)) continue;
      final date = value(values, 'holiday_on');
      final nameAr = value(values, 'name_ar');
      final nameEn = value(values, 'name_en');
      final nameFr = value(values, 'name_fr');
      final sourceReference = value(values, 'source_reference');
      final sourceScope = value(values, 'public_source_scope');
      final dateStatus = value(values, 'public_date_status');
      String? error;
      final parsedDate = DateTime.tryParse(date);
      if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(date) ||
          parsedDate == null ||
          parsedDate.toIso8601String().substring(0, 10) != date) {
        error = 'public_calendar_date';
      } else {
        firstYear ??= parsedDate.year;
        if (parsedDate.year != firstYear) {
          error = 'public_calendar_mixed_years';
        }
        if (!seenDates.add(date)) error = 'public_calendar_duplicate_date';
      }
      if (nameAr.isEmpty && nameEn.isEmpty && nameFr.isEmpty) {
        error ??= 'public_calendar_name';
      }
      if ([nameAr, nameEn, nameFr].any((name) => name.runes.length > 120)) {
        error ??= 'public_calendar_name_length';
      }
      if (sourceReference.isEmpty || sourceReference.runes.length > 500) {
        error ??= 'public_calendar_source';
      }
      if (!validScopes.contains(sourceScope)) {
        error ??= 'public_calendar_source_scope';
      }
      if (!validDateStatuses.contains(dateStatus)) {
        error ??= 'public_calendar_date_status';
      }
      rows.add(
        PublicHolidayCalendarRow(
          holidayOn: date,
          nameAr: nameAr,
          nameEn: nameEn,
          nameFr: nameFr,
          sourceReference: sourceReference,
          publicSourceScope: sourceScope,
          publicDateStatus: dateStatus,
          error: error,
        ),
      );
    }
    if (rows.isEmpty) {
      throw const FormatException('public_calendar_rows_missing');
    }
    return PublicHolidayCalendarPreview(rows: rows, source: source);
  }
}
