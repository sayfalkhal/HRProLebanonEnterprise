import 'package:excel/excel.dart';

class EmployeeImportRow {
  const EmployeeImportRow({
    required this.rowNumber,
    required this.fields,
    this.errorCode,
  });

  final int rowNumber;
  final Map<String, Object?> fields;
  final String? errorCode;
  String get nameAr =>
      (fields['personal'] as Map<String, Object?>?)?['name_ar'] as String? ??
      '';
  String get employeeNo => fields['employee_no'] as String? ?? '';
  String get hireDate => fields['hire_date'] as String? ?? '';
  bool get isValid => errorCode == null;
}

class EmployeeWorkbookPreview {
  const EmployeeWorkbookPreview({required this.rows, required this.sheetName});

  static const maxRows = 500;
  static const maxColumns = 32;
  static const maxBytes = 5 * 1024 * 1024;

  final List<EmployeeImportRow> rows;
  final String sheetName;

  int get validCount => rows.where((row) => row.isValid).length;
  int get invalidCount => rows.length - validCount;

  static const Map<String, List<String>> _aliases = {
    'employee_no': [
      'employee_no',
      'employee_number',
      'staff_no',
      'matricule',
      'numero_employe',
      'numéro_employé',
      'الرقم_الوظيفي',
      'رقم_الموظف',
    ],
    'hire_date': [
      'hire_date',
      'employment_date',
      'start_date',
      'date_embauche',
      'date_d_embauche',
      'date_d’embauche',
      'تاريخ_التعيين',
      'تاريخ_التوظيف',
    ],
    'name_ar': [
      'name_ar',
      'arabic_name',
      'nom_arabe',
      'الاسم_العربي',
      'الاسم_بالعربية',
    ],
    'name_en': ['name_en', 'english_name', 'nom_anglais', 'الاسم_بالإنجليزية'],
    'name_fr': [
      'name_fr',
      'french_name',
      'nom_francais',
      'nom_français',
      'الاسم_بالفرنسية',
    ],
    'identity_number': [
      'identity_number',
      'national_id',
      'numero_identite',
      'رقم_الهوية',
    ],
    'passport_number': [
      'passport_number',
      'numero_passeport',
      'رقم_جواز_السفر',
    ],
    'birth_date': [
      'birth_date',
      'date_of_birth',
      'date_naissance',
      'تاريخ_الميلاد',
    ],
    'nationality': ['nationality', 'nationalite', 'الجنسية'],
    'marital_status': ['marital_status', 'etat_civil', 'الحالة_الاجتماعية'],
    'dependents': ['dependents', 'personnes_a_charge', 'عدد_المعالين'],
    'phone': [
      'phone',
      'mobile',
      'telephone',
      'téléphone',
      'الهاتف',
      'رقم_الهاتف',
    ],
    'email': ['email', 'e_mail', 'courriel', 'البريد_الإلكتروني'],
    'address': ['address', 'adresse', 'العنوان'],
    'job_title': ['job_title', 'position', 'المسمى_الوظيفي'],
    'employment_type': ['employment_type', 'نوع_التوظيف'],
    'work_location': ['work_location', 'موقع_العمل'],
    'probation_end_date': ['probation_end_date', 'تاريخ_نهاية_التجربة'],
    'attendance_code': ['attendance_code', 'رمز_الحضور'],
    'attendance_method': ['attendance_method', 'طريقة_الحضور'],
    'bank_name': ['bank_name', 'اسم_المصرف'],
    'bank_branch': ['bank_branch', 'فرع_المصرف'],
    'bank_account_holder': ['bank_account_holder', 'صاحب_الحساب'],
    'bank_account_number': ['bank_account_number', 'رقم_الحساب'],
    'bank_iban': ['bank_iban', 'iban'],
    'bank_swift_code': ['bank_swift_code', 'swift'],
    'nssf_number': ['nssf_number', 'رقم_الضمان'],
    'nssf_registration_date': [
      'nssf_registration_date',
      'تاريخ_التسجيل_بالضمان',
    ],
    'tax_identifier': ['tax_identifier', 'رقم_الضريبة'],
    'tax_exemption_reference': [
      'tax_exemption_reference',
      'مرجع_الإعفاء_الضريبي',
    ],
  };

  static const _personalFields = {
    'name_ar',
    'name_en',
    'name_fr',
    'identity_number',
    'passport_number',
    'birth_date',
    'nationality',
    'marital_status',
    'phone',
    'email',
    'address',
    'job_title',
    'employment_type',
    'work_location',
    'probation_end_date',
    'attendance_code',
    'attendance_method',
    'bank_name',
    'bank_branch',
    'bank_account_holder',
    'bank_account_number',
    'bank_iban',
    'bank_swift_code',
    'nssf_number',
    'nssf_registration_date',
    'tax_identifier',
    'tax_exemption_reference',
  };

  static const _maxLength = {
    'name_ar': 160,
    'name_en': 160,
    'name_fr': 160,
    'identity_number': 80,
    'passport_number': 80,
    'birth_date': 10,
    'nationality': 80,
    'marital_status': 20,
    'phone': 40,
    'email': 254,
    'address': 500,
    'job_title': 120,
    'employment_type': 24,
    'work_location': 160,
    'probation_end_date': 10,
    'attendance_code': 80,
    'attendance_method': 24,
    'bank_name': 120,
    'bank_branch': 120,
    'bank_account_holder': 120,
    'bank_account_number': 80,
    'bank_iban': 80,
    'bank_swift_code': 20,
    'nssf_number': 80,
    'nssf_registration_date': 10,
    'tax_identifier': 80,
    'tax_exemption_reference': 80,
  };

  factory EmployeeWorkbookPreview.parse(List<int> bytes) {
    if (bytes.isEmpty || bytes.length > maxBytes) {
      throw const FormatException('workbook_size');
    }
    final Excel workbook;
    try {
      workbook = Excel.decodeBytes(bytes);
    } catch (_) {
      throw const FormatException('workbook_unreadable');
    }
    if (workbook.tables.isEmpty) throw const FormatException('workbook_empty');
    final sheetName = workbook.tables.keys.first;
    final sheet = workbook.tables[sheetName]!;
    if (sheet.maxRows > maxRows + 1 || sheet.maxColumns > maxColumns) {
      throw const FormatException('workbook_limits');
    }
    final sourceRows = sheet.rows;
    final headerIndex = sourceRows.indexWhere(
      (row) => row.any((cell) => _cellText(cell).trim().isNotEmpty),
    );
    if (headerIndex < 0) throw const FormatException('headers_missing');
    final headers = <int, String>{};
    for (var column = 0; column < sourceRows[headerIndex].length; column++) {
      final raw = _cellText(sourceRows[headerIndex][column]);
      final field = _fieldForHeader(raw);
      if (field == null) continue;
      if (headers.containsValue(field)) {
        throw const FormatException('headers_duplicate');
      }
      headers[column] = field;
    }
    final mappedFields = headers.values.toSet();
    if (!mappedFields.contains('name_ar') ||
        !mappedFields.contains('hire_date')) {
      throw const FormatException('headers_required');
    }

    final rows = <EmployeeImportRow>[];
    final employeeNumberRows = <String, List<int>>{};
    final emailRows = <String, List<int>>{};
    for (var index = headerIndex + 1; index < sourceRows.length; index++) {
      final sourceRow = sourceRows[index];
      final values = <String, String>{};
      String? error;
      for (final entry in headers.entries) {
        try {
          values[entry.value] = _cellText(
            entry.key < sourceRow.length ? sourceRow[entry.key] : null,
          ).trim();
        } on FormatException {
          error = 'formula_not_supported';
        }
      }
      if (values.values.every((value) => value.isEmpty) && error == null) {
        continue;
      }
      final employeeNo = values['employee_no'] ?? '';
      final hireDate = values['hire_date'] ?? '';
      final nameAr = values['name_ar'] ?? '';
      final personal = <String, Object?>{
        for (final field in _personalFields)
          if (values[field]?.isNotEmpty == true) field: values[field]!,
      };
      if (values['dependents']?.isNotEmpty == true) {
        final dependents = int.tryParse(values['dependents']!);
        if (dependents == null || dependents < 0 || dependents > 30) {
          error ??= 'dependents_invalid';
        } else {
          personal['dependents'] = dependents;
        }
      }
      if (nameAr.isEmpty) error ??= 'name_required';
      if (employeeNo.isNotEmpty &&
          !RegExp(r'^[A-Za-z0-9_-]{2,32}$').hasMatch(employeeNo)) {
        error ??= 'employee_no_invalid';
      }
      if (!_validDate(hireDate)) error ??= 'hire_date_invalid';
      if (personal['email'] case final String email
          when email.isNotEmpty &&
              !RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(email)) {
        error ??= 'email_invalid';
      }
      for (final entry in personal.entries) {
        final maximum = _maxLength[entry.key];
        if (entry.value is String &&
            ((entry.value as String).runes.length > maximum! ||
                (entry.value as String).contains('\u0000'))) {
          error ??= 'field_too_long';
        }
      }
      if (personal['birth_date'] case final String date
          when date.isNotEmpty && !_validDate(date)) {
        error ??= 'birth_date_invalid';
      }
      if (personal['nssf_registration_date'] case final String date
          when date.isNotEmpty && !_validDate(date)) {
        error ??= 'nssf_date_invalid';
      }
      if (personal['probation_end_date'] case final String date
          when date.isNotEmpty && !_validDate(date)) {
        error ??= 'probation_date_invalid';
      }
      if (personal['employment_type'] case final String value
          when !{
            'full_time',
            'part_time',
            'fixed_term',
            'temporary',
            'contractor',
          }.contains(value)) {
        error ??= 'employment_type_invalid';
      }
      if (personal['marital_status'] case final String value
          when !{
            'single',
            'married',
            'divorced',
            'widowed',
            'other',
          }.contains(value)) {
        error ??= 'marital_status_invalid';
      }
      if (personal['attendance_method'] case final String value
          when !{'not_tracked', 'device', 'mobile', 'manual'}.contains(value)) {
        error ??= 'attendance_method_invalid';
      }
      if (employeeNo.isNotEmpty) {
        employeeNumberRows
            .putIfAbsent(employeeNo.toUpperCase(), () => <int>[])
            .add(rows.length);
      }
      final email = personal['email'] as String? ?? '';
      if (email.isNotEmpty) {
        emailRows
            .putIfAbsent(email.toLowerCase(), () => <int>[])
            .add(rows.length);
      }
      rows.add(
        EmployeeImportRow(
          rowNumber: index + 1,
          fields: {
            'employee_no': employeeNo,
            'hire_date': hireDate,
            'personal': personal,
          },
          errorCode: error,
        ),
      );
    }
    if (rows.isEmpty) throw const FormatException('rows_missing');
    final duplicateRowIndexes = <int>{
      for (final indexes in employeeNumberRows.values)
        if (indexes.length > 1) ...indexes,
      for (final indexes in emailRows.values)
        if (indexes.length > 1) ...indexes,
    };
    final validatedRows = [
      for (var index = 0; index < rows.length; index++)
        if (duplicateRowIndexes.contains(index))
          EmployeeImportRow(
            rowNumber: rows[index].rowNumber,
            fields: rows[index].fields,
            errorCode: 'duplicate_in_workbook',
          )
        else
          rows[index],
    ];
    return EmployeeWorkbookPreview(rows: validatedRows, sheetName: sheetName);
  }

  static String? _fieldForHeader(String text) {
    final header = text.trim().toLowerCase().replaceAll(RegExp(r'[\s-]+'), '_');
    for (final entry in _aliases.entries) {
      if (entry.value.contains(header)) return entry.key;
    }
    return null;
  }

  static String _cellText(Data? cell) {
    final value = cell?.value;
    if (value == null) return '';
    if (value is FormulaCellValue) throw const FormatException('formula');
    if (value is TextCellValue) return value.value.text ?? '';
    if (value is IntCellValue) return value.value.toString();
    if (value is DoubleCellValue) {
      return value.value == value.value.truncateToDouble()
          ? value.value.toInt().toString()
          : value.value.toString();
    }
    if (value is DateCellValue) {
      return _date(value.year, value.month, value.day);
    }
    if (value is DateTimeCellValue) {
      return _date(value.year, value.month, value.day);
    }
    if (value is BoolCellValue) return value.value ? 'true' : 'false';
    return value.toString();
  }

  static String _date(int year, int month, int day) =>
      '${year.toString().padLeft(4, '0')}-${month.toString().padLeft(2, '0')}-${day.toString().padLeft(2, '0')}';

  static bool _validDate(String value) {
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) return false;
    final parsed = DateTime.tryParse(value);
    return parsed != null && parsed.toIso8601String().substring(0, 10) == value;
  }
}
