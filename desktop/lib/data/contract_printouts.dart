import 'dart:io';
import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'host_client.dart';

/// Builds a print-ready view of the contract fields saved in HR Pro Lebanon.
/// It does not add legal clauses or represent a handwritten signature.
final class ContractPrintouts {
  static Future<Uint8List> render({
    required Company company,
    required EmployeeRecord employee,
    required Map<String, dynamic> contract,
    required String locale,
  }) async {
    if (!{'ar', 'en', 'fr'}.contains(locale)) {
      throw ArgumentError.value(locale, 'locale', 'Expected ar, en or fr.');
    }
    final (regular, bold) = _fonts();
    final details = Map<String, dynamic>.from(
      contract['details'] as Map? ?? const {},
    );
    final person = employee.personal ?? const <String, dynamic>{};
    final employeeName = _first(person, [
      'name_$locale',
      'full_name_$locale',
      'name_ar',
      'full_name',
      'name_en',
      'name_fr',
    ]);
    final type = _type(locale, contract['contract_type'] as String? ?? '');
    final status = _status(locale, contract['status'] as String? ?? 'draft');
    final currency = _string(details['salary_currency']);
    final document = pw.Document(
      theme: pw.ThemeData.withFont(base: regular, bold: bold),
      title: _tr(
        locale,
        'عقد عمل',
        'Employment contract',
        'Contrat de travail',
      ),
      subject: _tr(
        locale,
        'نسخة طباعة عن بيانات العقد المحفوظة',
        'Printable copy of saved contract details',
        'Copie imprimable des données du contrat enregistrées',
      ),
    );

    final content = <pw.Widget>[
      _section(_tr(locale, 'بيانات الأطراف', 'Parties', 'Parties'), bold),
      _field(
        _tr(locale, 'الشركة', 'Company', 'Entreprise'),
        company.name(locale),
        locale,
        bold,
      ),
      if ((company.profile['address'] ?? '').trim().isNotEmpty)
        _field(
          _tr(
            locale,
            'عنوان الشركة',
            'Company address',
            'Adresse de l’entreprise',
          ),
          company.profile['address']!.trim(),
          locale,
          bold,
        ),
      _field(
        _tr(locale, 'الموظف', 'Employee', 'Salarié'),
        employeeName.isEmpty ? employee.employeeNo : employeeName,
        locale,
        bold,
      ),
      _field(
        _tr(locale, 'الرقم الوظيفي', 'Employee number', 'Matricule'),
        employee.employeeNo,
        locale,
        bold,
      ),
      _section(
        _tr(locale, 'تفاصيل العقد', 'Contract details', 'Détails du contrat'),
        bold,
      ),
      _field(
        _tr(locale, 'المسمّى الوظيفي', 'Position title', 'Intitulé du poste'),
        _string(details['position_title']),
        locale,
        bold,
      ),
      _field(
        _tr(locale, 'نوع العقد', 'Contract type', 'Type de contrat'),
        type,
        locale,
        bold,
      ),
      _field(_tr(locale, 'الحالة', 'Status', 'Statut'), status, locale, bold),
      _field(
        _tr(locale, 'تاريخ البدء', 'Start date', 'Date de début'),
        _string(contract['starts_on']),
        locale,
        bold,
      ),
      if (contract['ends_on'] != null)
        _field(
          _tr(locale, 'تاريخ الانتهاء', 'End date', 'Date de fin'),
          _string(contract['ends_on']),
          locale,
          bold,
        ),
      if (contract['probation_ends_on'] != null)
        _field(
          _tr(
            locale,
            'نهاية فترة التجربة',
            'Probation end date',
            'Fin de la période d’essai',
          ),
          _string(contract['probation_ends_on']),
          locale,
          bold,
        ),
      if (_string(details['work_location']).isNotEmpty)
        _field(
          _tr(locale, 'موقع العمل', 'Work location', 'Lieu de travail'),
          _string(details['work_location']),
          locale,
          bold,
        ),
      if (_string(details['salary_amount']).isNotEmpty &&
          details['pay_frequency'] != 'commission')
        _field(
          _tr(locale, 'الأجر', 'Compensation', 'Rémunération'),
          '${_string(details['salary_amount'])} $currency · ${_frequency(locale, _string(details['pay_frequency']))}',
          locale,
          bold,
        ),
      if (details['pay_frequency'] == 'commission')
        _field(
          _tr(locale, 'الأجر', 'Compensation', 'Rémunération'),
          _frequency(locale, 'commission'),
          locale,
          bold,
        ),
      if (details['work_hours_per_week'] != null)
        _field(
          _tr(
            locale,
            'ساعات العمل أسبوعياً',
            'Work hours per week',
            'Heures de travail par semaine',
          ),
          _string(details['work_hours_per_week']),
          locale,
          bold,
        ),
      if (details['annual_leave_days'] != null)
        _field(
          _tr(
            locale,
            'أيام الإجازة السنوية المسجّلة',
            'Recorded annual leave days',
            'Jours de congé annuel enregistrés',
          ),
          _string(details['annual_leave_days']),
          locale,
          bold,
        ),
      if (details['allowances'] is List &&
          (details['allowances'] as List).isNotEmpty) ...[
        _section(_tr(locale, 'البدلات', 'Allowances', 'Indemnités'), bold),
        for (final raw in details['allowances'] as List)
          if (raw is Map)
            _field(
              _string(raw['name']),
              '${_string(raw['amount'])} $currency',
              locale,
              bold,
            ),
      ],
      if (_string(details['work_schedule']).isNotEmpty)
        _field(
          _tr(locale, 'جدول العمل', 'Work schedule', 'Horaire de travail'),
          _string(details['work_schedule']),
          locale,
          bold,
        ),
      if (_string(details['terms']).isNotEmpty) ...[
        _section(
          _tr(
            locale,
            'شروط العمل المسجّلة',
            'Recorded work terms',
            'Conditions de travail enregistrées',
          ),
          bold,
        ),
        _paragraph(_string(details['terms']), locale),
      ],
      if (_string(details['additional_clauses']).isNotEmpty) ...[
        _section(
          _tr(
            locale,
            'الشروط الإضافية المسجّلة',
            'Recorded additional clauses',
            'Clauses supplémentaires enregistrées',
          ),
          bold,
        ),
        _paragraph(_string(details['additional_clauses']), locale),
      ],
      pw.SizedBox(height: 22),
      pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Expanded(
            child: _signatureBlock(
              _tr(locale, 'عن الشركة', 'For the company', 'Pour l’entreprise'),
              locale,
            ),
          ),
          pw.SizedBox(width: 28),
          pw.Expanded(
            child: _signatureBlock(
              _tr(locale, 'الموظف', 'Employee', 'Salarié'),
              locale,
            ),
          ),
        ],
      ),
      pw.SizedBox(height: 18),
      pw.Text(
        _tr(
          locale,
          'أعدت هذه النسخة من بيانات العقد المحفوظة في النظام. تترجم العناوين فقط وتبقى الشروط كما أُدخلت. راجعوا البيانات قبل التوقيع. هذا الملف لا يتضمن توقيعاً يدوياً ولا يثبت حصوله.',
          'This printout was generated from contract details saved in the system. Section labels are translated; entered terms stay as saved. Review the details before signing. It contains no handwritten signature and does not certify that one was made.',
          'Cette copie a été générée à partir des données du contrat enregistrées dans le système. Seuls les libellés sont traduits ; les clauses restent telles qu’enregistrées. Vérifiez-les avant signature. Elle ne contient aucune signature manuscrite et n’en certifie pas l’apposition.',
        ),
        textDirection: _direction(locale),
        textAlign: _align(locale),
        style: const pw.TextStyle(fontSize: 8, color: PdfColors.blueGrey700),
      ),
    ];

    document.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        maxPages: 100,
        theme: pw.ThemeData.withFont(base: regular, bold: bold),
        margin: const pw.EdgeInsets.fromLTRB(42, 46, 42, 48),
        header: (_) => pw.Container(
          padding: const pw.EdgeInsets.only(bottom: 10),
          margin: const pw.EdgeInsets.only(bottom: 18),
          decoration: const pw.BoxDecoration(
            border: pw.Border(
              bottom: pw.BorderSide(color: PdfColors.blueGrey200),
            ),
          ),
          child: pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Expanded(
                child: pw.Text(
                  company.name(locale),
                  textDirection: _valueDirection(company.name(locale)),
                  textAlign: _valueAlign(company.name(locale)),
                  style: pw.TextStyle(
                    fontSize: 10,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
              ),
              pw.Text(
                _tr(
                  locale,
                  'عقد عمل',
                  'EMPLOYMENT CONTRACT',
                  'CONTRAT DE TRAVAIL',
                ),
                textDirection: _direction(locale),
                style: pw.TextStyle(
                  fontSize: 8,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
            ],
          ),
        ),
        footer: (context) => pw.Container(
          alignment: pw.Alignment.center,
          margin: const pw.EdgeInsets.only(top: 12),
          padding: const pw.EdgeInsets.only(top: 8),
          decoration: const pw.BoxDecoration(
            border: pw.Border(top: pw.BorderSide(color: PdfColors.blueGrey200)),
          ),
          child: pw.Text(
            '${_tr(locale, 'صفحة', 'Page', 'Page')} ${context.pageNumber} / ${context.pagesCount}',
            style: const pw.TextStyle(
              fontSize: 8,
              color: PdfColors.blueGrey600,
            ),
          ),
        ),
        build: (_) => [
          pw.Container(
            padding: const pw.EdgeInsets.symmetric(
              vertical: 12,
              horizontal: 14,
            ),
            decoration: pw.BoxDecoration(
              color: PdfColors.blueGrey900,
              borderRadius: pw.BorderRadius.circular(5),
            ),
            child: pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Expanded(
                  child: pw.Text(
                    _tr(
                      locale,
                      'عقد عمل',
                      'Employment contract',
                      'Contrat de travail',
                    ),
                    textDirection: _direction(locale),
                    textAlign: _align(locale),
                    style: pw.TextStyle(
                      color: PdfColors.white,
                      fontSize: 17,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                ),
                pw.Text(
                  status,
                  textDirection: _valueDirection(status),
                  style: const pw.TextStyle(
                    color: PdfColors.white,
                    fontSize: 9,
                  ),
                ),
              ],
            ),
          ),
          pw.SizedBox(height: 12),
          ...content,
        ],
      ),
    );
    return Uint8List.fromList(await document.save());
  }

  static pw.Widget _section(String text, pw.Font bold) => pw.Container(
    width: double.infinity,
    margin: const pw.EdgeInsets.only(top: 14, bottom: 5),
    padding: const pw.EdgeInsets.symmetric(vertical: 5, horizontal: 8),
    decoration: const pw.BoxDecoration(
      color: PdfColors.blueGrey50,
      border: pw.Border(
        left: pw.BorderSide(color: PdfColors.blueGrey700, width: 2),
      ),
    ),
    child: pw.Text(
      text,
      style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold),
    ),
  );

  static pw.Widget _field(
    String label,
    String value,
    String locale,
    pw.Font bold,
  ) => pw.Container(
    width: double.infinity,
    padding: const pw.EdgeInsets.symmetric(vertical: 5, horizontal: 5),
    decoration: const pw.BoxDecoration(
      border: pw.Border(bottom: pw.BorderSide(color: PdfColors.blueGrey100)),
    ),
    child: pw.Directionality(
      textDirection: _direction(locale),
      child: pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Expanded(
            flex: 2,
            child: pw.Text(
              label,
              textDirection: _valueDirection(label),
              textAlign: _valueAlign(label),
              style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold),
            ),
          ),
          pw.SizedBox(width: 12),
          pw.Expanded(
            flex: 3,
            child: pw.Text(
              value,
              textDirection: _valueDirection(value),
              textAlign: _valueAlign(value),
              style: const pw.TextStyle(fontSize: 9),
            ),
          ),
        ],
      ),
    ),
  );

  static pw.Widget _paragraph(String text, String locale) => pw.Container(
    width: double.infinity,
    padding: const pw.EdgeInsets.fromLTRB(8, 5, 8, 10),
    child: pw.Text(
      text,
      textDirection: _valueDirection(text),
      textAlign: _valueAlign(text),
      style: const pw.TextStyle(fontSize: 9, lineSpacing: 3),
    ),
  );

  static pw.Widget _signatureBlock(String label, String locale) =>
      pw.Directionality(
        textDirection: _direction(locale),
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Text(
              label,
              style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold),
            ),
            pw.SizedBox(height: 34),
            pw.Container(
              height: 1,
              color: PdfColors.blueGrey500,
              width: double.infinity,
            ),
            pw.SizedBox(height: 5),
            pw.Text(
              _tr(
                locale,
                'الاسم والتوقيع والتاريخ',
                'Name, signature and date',
                'Nom, signature et date',
              ),
              textDirection: _direction(locale),
              style: const pw.TextStyle(
                fontSize: 8,
                color: PdfColors.blueGrey700,
              ),
            ),
          ],
        ),
      );

  static String _type(String locale, String type) => switch (type) {
    'open_ended' => _tr(
      locale,
      'غير محدد المدة',
      'Open-ended',
      'À durée indéterminée',
    ),
    'fixed_term' => _tr(
      locale,
      'محدد المدة',
      'Fixed-term',
      'À durée déterminée',
    ),
    'part_time' => _tr(locale, 'دوام جزئي', 'Part-time', 'À temps partiel'),
    'temporary' => _tr(locale, 'مؤقت', 'Temporary', 'Temporaire'),
    'consultancy' => _tr(locale, 'استشاري', 'Consultancy', 'Conseil'),
    'internship' => _tr(locale, 'تدريب', 'Internship', 'Stage'),
    _ => type,
  };

  static String _status(String locale, String status) => switch (status) {
    'signed' => _tr(locale, 'موقّع', 'Signed', 'Signé'),
    'terminated' => _tr(locale, 'منتهٍ', 'Terminated', 'Résilié'),
    _ => _tr(locale, 'مسودة', 'Draft', 'Brouillon'),
  };

  static String _frequency(String locale, String value) => switch (value) {
    'commission' => _tr(
      locale,
      'عمولة فقط بحسب المبيعات المسجّلة',
      'Commission-only, based on recorded commissions',
      'Commission uniquement, selon les commissions enregistrées',
    ),
    'hourly' => _tr(locale, 'بالساعة', 'Hourly', 'À l’heure'),
    'daily' => _tr(locale, 'يومياً', 'Daily', 'Par jour'),
    'weekly' => _tr(locale, 'أسبوعياً', 'Weekly', 'Par semaine'),
    _ => _tr(locale, 'شهرياً', 'Monthly', 'Par mois'),
  };

  static pw.TextDirection _direction(String locale) =>
      locale == 'ar' ? pw.TextDirection.rtl : pw.TextDirection.ltr;

  static pw.TextAlign _align(String locale) =>
      locale == 'ar' ? pw.TextAlign.right : pw.TextAlign.left;

  static pw.TextDirection _valueDirection(String value) =>
      RegExp(r'[\u0600-\u06ff]').hasMatch(value)
      ? pw.TextDirection.rtl
      : pw.TextDirection.ltr;

  static pw.TextAlign _valueAlign(String value) =>
      RegExp(r'[\u0600-\u06ff]').hasMatch(value)
      ? pw.TextAlign.right
      : pw.TextAlign.left;

  static String _first(Map<String, dynamic> values, List<String> keys) {
    for (final key in keys) {
      final value = _string(values[key]).trim();
      if (value.isNotEmpty) return value;
    }
    final first = _string(values['first_name']).trim();
    final last = _string(values['last_name']).trim();
    return [first, last].where((part) => part.isNotEmpty).join(' ');
  }

  static String _string(Object? value) => value?.toString() ?? '';

  static String _tr(String locale, String ar, String en, String fr) =>
      switch (locale) {
        'ar' => ar,
        'fr' => fr,
        _ => en,
      };

  static (pw.Font, pw.Font) _fonts() {
    final windows = Platform.environment['WINDIR'] ?? r'C:\Windows';
    final regularPath = [
      '$windows\\Fonts\\tahoma.ttf',
      '$windows\\Fonts\\arial.ttf',
    ].firstWhere((path) => File(path).existsSync());
    final regularBytes = Uint8List.fromList(
      File(regularPath).readAsBytesSync(),
    );
    final regular = pw.Font.ttf(ByteData.sublistView(regularBytes));
    final boldPath = regularPath.toLowerCase().endsWith('tahoma.ttf')
        ? '$windows\\Fonts\\tahomabd.ttf'
        : '$windows\\Fonts\\arialbd.ttf';
    final bold = File(boldPath).existsSync()
        ? pw.Font.ttf(
            ByteData.sublistView(
              Uint8List.fromList(File(boldPath).readAsBytesSync()),
            ),
          )
        : regular;
    return (regular, bold);
  }
}
