import 'dart:io';
import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'host_client.dart';

/// Renders an employee's finalized payroll lines without employer-only costs.
final class PayrollPayslipPrintouts {
  static Future<Uint8List> render({
    required Company company,
    required Map<String, dynamic> employee,
    required Map<String, dynamic> run,
    required List<Map<String, dynamic>> lines,
    required String locale,
  }) async {
    if (!{'ar', 'en', 'fr'}.contains(locale)) {
      throw ArgumentError.value(locale, 'locale', 'Expected ar, en or fr.');
    }
    if (!{'approved', 'locked'}.contains(run['status'])) {
      throw StateError('Payslips are available only after payroll approval.');
    }
    final employeeNo = _withoutArabicMarks(_string(employee['employee_no']));
    final employeeName = _withoutArabicMarks(
      _string(employee['name_$locale']).trim(),
    );
    final employeeLabel = employeeName.isEmpty ? employeeNo : employeeName;
    // Keep only the fields needed to render an employee copy. Payroll
    // calculations stay in the payroll run; this layer only presents its
    // persisted earning and deduction lines.
    final visibleLines = <Map<String, dynamic>>[];
    for (final line in lines) {
      final kind = line['kind'];
      if (kind != 'earning' && kind != 'deduction') continue;
      final lineNo = line['line_no'];
      final code = _string(line['code']);
      final currency = _string(line['currency']);
      final amount = BigInt.tryParse(_string(line['amount_minor']));
      if (lineNo is! int ||
          lineNo < 1 ||
          !RegExp(r'^[a-z][a-z0-9_]{0,63}$').hasMatch(code) ||
          !RegExp(r'^[A-Z]{3}$').hasMatch(currency) ||
          amount == null ||
          amount < BigInt.zero) {
        throw const FormatException('Invalid payslip line.');
      }
      visibleLines.add({
        'line_no': lineNo,
        'code': code,
        'kind': kind,
        'currency': currency,
        'amount_minor': amount.toString(),
      });
    }
    visibleLines.sort(
      (a, b) => (a['line_no'] as int).compareTo(b['line_no'] as int),
    );
    if (employeeNo.isEmpty || visibleLines.isEmpty) {
      throw const FormatException('The employee has no payslip lines.');
    }

    final currencies = <String, List<Map<String, dynamic>>>{};
    for (final line in visibleLines) {
      final currency = _string(line['currency']);
      // Currency buckets are deliberately independent: the payslip never
      // applies an exchange rate or combines USD, LBP, or another currency.
      currencies.putIfAbsent(currency, () => []).add(line);
    }
    final (regular, bold) = _fonts();
    final document = pw.Document(
      theme: pw.ThemeData.withFont(base: regular, bold: bold),
      title: _tr(locale, 'قسيمة راتب', 'Payslip', 'Bulletin de paie'),
      subject: _tr(
        locale,
        'تفاصيل راتب معتمد',
        'Finalized payroll details',
        'Détails de paie finalisés',
      ),
    );
    final period = _tr(locale, 'الفترة', 'Period', 'Période');
    final starts = _string(run['starts_on']);
    final ends = _string(run['ends_on']);
    document.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.fromLTRB(38, 46, 38, 48),
        header: (_) => pw.Container(
          alignment: _alignment(locale),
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
                  _withoutArabicMarks(company.name(locale)),
                  textDirection: _valueDirection(
                    _withoutArabicMarks(company.name(locale)),
                  ),
                  style: pw.TextStyle(
                    fontSize: 11,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
              ),
              pw.Text(
                _tr(locale, 'قسيمة راتب', 'PAYSLIP', 'BULLETIN DE PAIE'),
                textDirection: _direction(locale),
                style: pw.TextStyle(
                  fontSize: 9,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
            ],
          ),
        ),
        footer: (context) => pw.Directionality(
          textDirection: _direction(locale),
          child: pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Text(
                _tr(locale, 'سري', 'Confidential', 'Confidentiel'),
                textDirection: _valueDirection(
                  _tr(locale, 'سري', 'Confidential', 'Confidentiel'),
                ),
                style: const pw.TextStyle(
                  fontSize: 8,
                  color: PdfColors.blueGrey700,
                ),
              ),
              pw.Text(
                '${context.pageNumber}/${context.pagesCount}',
                textDirection: pw.TextDirection.ltr,
                style: const pw.TextStyle(
                  fontSize: 8,
                  color: PdfColors.blueGrey700,
                ),
              ),
            ],
          ),
        ),
        build: (_) => [
          _heading(
            _tr(locale, 'بيانات الموظف', 'Employee', 'Salarié'),
            bold,
            locale,
          ),
          _field(
            _tr(locale, 'الاسم', 'Name', 'Nom'),
            employeeLabel,
            locale,
            bold,
          ),
          _field(
            _tr(locale, 'الرقم الوظيفي', 'Employee number', 'Matricule'),
            employeeNo,
            locale,
            bold,
          ),
          _field(period, _withoutArabicMarks('$starts — $ends'), locale, bold),
          _heading(
            _tr(
              locale,
              'تفاصيل الرواتب حسب العملة',
              'Payroll details by currency',
              'Détails de paie par devise',
            ),
            bold,
            locale,
          ),
          for (final entry in currencies.entries) ...[
            _heading(entry.key, bold, locale),
            _table(entry.value, locale, regular, bold),
            _currencyTotals(entry.value, entry.key, locale, regular, bold),
          ],
          pw.SizedBox(height: 12),
          pw.Column(
            crossAxisAlignment: locale == 'ar'
                ? pw.CrossAxisAlignment.end
                : pw.CrossAxisAlignment.start,
            children: [
              pw.Text(
                _tr(
                  locale,
                  'أعدت هذه القسيمة من بنود الرواتب المحفوظة في النظام. المبالغ مجمعة حسب العملة.',
                  'This payslip was generated from payroll lines saved in the system. Amounts are grouped by currency.',
                  'Ce bulletin a été généré à partir des lignes de paie enregistrées. Les montants sont groupés par devise.',
                ),
                textDirection: _direction(locale),
                textAlign: _textAlign(locale),
                style: const pw.TextStyle(fontSize: 8, lineSpacing: 3),
              ),
              pw.Text(
                _tr(
                  locale,
                  'مساهمات صاحب العمل ليست جزءا من صافي الموظف.',
                  'Employer contributions are not part of employee net pay.',
                  'Les cotisations employeur ne font pas partie du net salarié.',
                ),
                textDirection: _direction(locale),
                textAlign: _textAlign(locale),
                style: const pw.TextStyle(fontSize: 8, lineSpacing: 3),
              ),
            ],
          ),
        ],
      ),
    );
    return document.save();
  }

  static pw.Widget _heading(String text, pw.Font bold, String locale) =>
      pw.Container(
        width: double.infinity,
        padding: const pw.EdgeInsets.only(top: 14, bottom: 6),
        child: pw.Text(
          text,
          textDirection: _valueDirection(text),
          textAlign: _textAlign(locale),
          style: pw.TextStyle(
            font: bold,
            fontSize: 11,
            fontWeight: pw.FontWeight.bold,
          ),
        ),
      );

  static pw.Widget _field(
    String label,
    String value,
    String locale,
    pw.Font bold,
  ) => pw.Container(
    width: double.infinity,
    padding: const pw.EdgeInsets.symmetric(vertical: 5, horizontal: 4),
    decoration: const pw.BoxDecoration(
      border: pw.Border(bottom: pw.BorderSide(color: PdfColors.blueGrey100)),
    ),
    child: pw.Directionality(
      textDirection: _direction(locale),
      child: pw.Row(
        children: [
          pw.Expanded(
            flex: 2,
            child: pw.Text(
              label,
              textDirection: _valueDirection(label),
              style: pw.TextStyle(
                font: bold,
                fontSize: 9,
                fontWeight: pw.FontWeight.bold,
              ),
            ),
          ),
          pw.SizedBox(width: 12),
          pw.Expanded(
            flex: 3,
            child: pw.Text(
              value,
              textDirection: _valueDirection(value),
              style: const pw.TextStyle(fontSize: 9),
            ),
          ),
        ],
      ),
    ),
  );

  static pw.Widget _table(
    List<Map<String, dynamic>> lines,
    String locale,
    pw.Font regular,
    pw.Font bold,
  ) {
    final header = <String>[
      _tr(locale, 'البند', 'Line', 'Ligne'),
      _tr(locale, 'النوع', 'Type', 'Type'),
      _tr(locale, 'المبلغ', 'Amount', 'Montant'),
    ];
    pw.Widget cell(String text, {bool heading = false}) => pw.Padding(
      padding: const pw.EdgeInsets.all(6),
      child: pw.Text(
        text,
        textDirection: _valueDirection(text),
        textAlign: pw.TextAlign.start,
        style: pw.TextStyle(
          font: heading ? bold : regular,
          fontSize: heading ? 9 : 8,
        ),
      ),
    );
    return pw.Table(
      border: pw.TableBorder.all(color: PdfColors.blueGrey100, width: 0.5),
      columnWidths: const {
        0: pw.FlexColumnWidth(3),
        1: pw.FlexColumnWidth(2),
        2: pw.FlexColumnWidth(2),
      },
      children: [
        pw.TableRow(
          decoration: const pw.BoxDecoration(color: PdfColors.blueGrey50),
          children: [for (final value in header) cell(value, heading: true)],
        ),
        for (final line in lines)
          pw.TableRow(
            children: [
              cell(_lineLabel(locale, _string(line['code']))),
              cell(
                line['kind'] == 'earning'
                    ? _tr(locale, 'استحقاق', 'Earning', 'Gain')
                    : _tr(locale, 'حسم', 'Deduction', 'Retenue'),
              ),
              cell(_moneyMinor(_string(line['amount_minor']))),
            ],
          ),
      ],
    );
  }

  static pw.Widget _currencyTotals(
    List<Map<String, dynamic>> lines,
    String currency,
    String locale,
    pw.Font regular,
    pw.Font bold,
  ) {
    // These are presentation totals from persisted final run lines, not a
    // payroll calculation. No policy, rate, or exchange conversion is applied.
    var earnings = BigInt.zero;
    var deductions = BigInt.zero;
    for (final line in lines) {
      final amount = BigInt.parse(_string(line['amount_minor']));
      if (line['kind'] == 'earning') {
        earnings += amount;
      } else {
        deductions += amount;
      }
    }
    final net = earnings - deductions;
    pw.Widget total(
      String label,
      BigInt amount, {
      bool strong = false,
    }) => pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 4),
      child: pw.Directionality(
        textDirection: _direction(locale),
        child: pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Text(
              label,
              textDirection: _valueDirection(label),
              style: pw.TextStyle(
                font: strong ? bold : regular,
                fontSize: 9,
                fontWeight: strong ? pw.FontWeight.bold : pw.FontWeight.normal,
              ),
            ),
            pw.Text(
              '$currency ${_moneyMinor(amount.toString())}',
              textDirection: pw.TextDirection.ltr,
              style: pw.TextStyle(
                font: strong ? bold : regular,
                fontSize: 9,
                fontWeight: strong ? pw.FontWeight.bold : pw.FontWeight.normal,
              ),
            ),
          ],
        ),
      ),
    );
    return pw.Container(
      alignment: _alignment(locale),
      padding: const pw.EdgeInsets.symmetric(vertical: 4, horizontal: 8),
      color: PdfColors.blueGrey50,
      child: pw.Column(
        children: [
          total(
            _tr(
              locale,
              'إجمالي الاستحقاقات',
              'Total earnings',
              'Total des gains',
            ),
            earnings,
          ),
          total(
            _tr(
              locale,
              'إجمالي الحسميات',
              'Total deductions',
              'Total des retenues',
            ),
            deductions,
          ),
          total(
            _tr(locale, 'صافي الراتب', 'Net salary', 'Salaire net'),
            net,
            strong: true,
          ),
        ],
      ),
    );
  }

  static String _lineLabel(String locale, String code) => switch (code) {
    'base_salary' || 'hourly_base_salary' || 'daily_base_salary' => _tr(
      locale,
      'الراتب الأساسي',
      'Base salary',
      'Salaire de base',
    ),
    'overtime' => _tr(
      locale,
      'العمل الإضافي',
      'Overtime',
      'Heures supplémentaires',
    ),
    'commission' => _tr(locale, 'عمولة', 'Commission', 'Commission'),
    'bonus' => _tr(locale, 'مكافأة', 'Bonus', 'Prime'),
    'incentive' => _tr(locale, 'حافز', 'Incentive', 'Incitation'),
    'custom_earning' => _tr(
      locale,
      'استحقاق إضافي',
      'Additional earning',
      'Gain supplémentaire',
    ),
    'transport_allowance' => _tr(
      locale,
      'بدل نقل',
      'Transport allowance',
      'Indemnité de transport',
    ),
    'food_allowance' => _tr(
      locale,
      'بدل طعام',
      'Food allowance',
      'Indemnité de repas',
    ),
    'housing_allowance' => _tr(
      locale,
      'بدل سكن',
      'Housing allowance',
      'Indemnité de logement',
    ),
    'responsibility_allowance' => _tr(
      locale,
      'بدل مسؤولية',
      'Responsibility allowance',
      'Indemnité de responsabilité',
    ),
    'absence_deduction' => _tr(
      locale,
      'حسم غياب',
      'Absence deduction',
      'Retenue pour absence',
    ),
    'lateness_deduction' => _tr(
      locale,
      'حسم تأخير',
      'Lateness deduction',
      'Retenue pour retard',
    ),
    'early_departure_deduction' => _tr(
      locale,
      'حسم مغادرة مبكرة',
      'Early-departure deduction',
      'Retenue pour départ anticipé',
    ),
    'nssf_employee_contribution' => _tr(
      locale,
      'اشتراك الموظف بالضمان',
      'Employee NSSF contribution',
      'Cotisation NSSF du salarié',
    ),
    'income_tax_withholding' => _tr(
      locale,
      'ضريبة الرواتب',
      'Income-tax withholding',
      'Retenue d’impôt sur le revenu',
    ),
    'salary_advance_repayment' => _tr(
      locale,
      'تسديد سلفة',
      'Salary advance repayment',
      'Remboursement d’avance',
    ),
    'loan_installment' => _tr(
      locale,
      'قسط قرض',
      'Loan installment',
      'Échéance de prêt',
    ),
    'custom_deduction' => _tr(
      locale,
      'حسم إضافي',
      'Additional deduction',
      'Retenue supplémentaire',
    ),
    _ => code.replaceAll('_', ' '),
  };

  static String _moneyMinor(String raw) {
    final value = BigInt.parse(raw);
    final negative = value.isNegative;
    final absolute = value.abs();
    final whole = (absolute ~/ BigInt.from(100)).toString().replaceAllMapped(
      RegExp(r'\B(?=(\d{3})+(?!\d))'),
      (_) => ',',
    );
    final fraction = (absolute % BigInt.from(100)).toString().padLeft(2, '0');
    return '${negative ? '-' : ''}$whole.$fraction';
  }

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

  static pw.TextDirection _direction(String locale) =>
      locale == 'ar' ? pw.TextDirection.rtl : pw.TextDirection.ltr;

  static pw.Alignment _alignment(String locale) =>
      locale == 'ar' ? pw.Alignment.centerRight : pw.Alignment.centerLeft;

  static pw.TextAlign _textAlign(String locale) =>
      locale == 'ar' ? pw.TextAlign.right : pw.TextAlign.left;

  static pw.TextDirection _valueDirection(String value) =>
      RegExp(r'[\u0600-\u06FF]').hasMatch(value)
      ? pw.TextDirection.rtl
      : pw.TextDirection.ltr;

  static String _tr(String locale, String ar, String en, String fr) =>
      _withoutArabicMarks(switch (locale) {
        'ar' => ar,
        'fr' => fr,
        _ => en,
      });

  static String _withoutArabicMarks(String value) =>
      value.replaceAll(RegExp(r'[\u064B-\u065F\u0670\u06D6-\u06ED]'), '');

  static String _string(Object? value) => value?.toString() ?? '';
}
