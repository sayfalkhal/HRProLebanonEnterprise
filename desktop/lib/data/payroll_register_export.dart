import 'dart:convert';
import 'dart:typed_data';

typedef PayrollRegisterEntry = ({
  String employeeNo,
  String employeeName,
  String currency,
  BigInt earningsMinor,
  BigInt deductionsMinor,
  BigInt netMinor,
});

/// Builds an employee-by-currency register from saved payroll run lines.
final class PayrollRegisterExport {
  static List<PayrollRegisterEntry> rows({
    required List<Map> employees,
    required List<Map> lines,
    required String locale,
  }) {
    if (!{'ar', 'en', 'fr'}.contains(locale)) {
      throw ArgumentError.value(locale, 'locale', 'Expected ar, en or fr.');
    }
    final employeeById = <String, Map>{
      for (final employee in employees)
        if (employee['id'] is String) employee['id'] as String: employee,
    };
    final totals = <String, Map<String, Object?>>{};
    for (final line in lines) {
      final kind = line['kind'];
      if (kind != 'earning' && kind != 'deduction') continue;
      final employeeId = line['employee_id'];
      final employee = employeeId is String ? employeeById[employeeId] : null;
      final currency = line['currency'];
      if (employee == null ||
          currency is! String ||
          !RegExp(r'^[A-Z]{3}$').hasMatch(currency)) {
        throw const FormatException('Invalid payroll register line.');
      }
      final amount = BigInt.tryParse('${line['amount_minor']}');
      if (amount == null || amount < BigInt.zero) {
        throw const FormatException('Invalid payroll register amount.');
      }
      if (amount == BigInt.zero) continue;
      final key = '$employeeId|$currency';
      final entry = totals.putIfAbsent(
        key,
        () => {
          'employee': employee,
          'currency': currency,
          'earnings': BigInt.zero,
          'deductions': BigInt.zero,
        },
      );
      final totalKey = kind == 'earning' ? 'earnings' : 'deductions';
      entry[totalKey] = (entry[totalKey] as BigInt) + amount;
    }
    final result = <PayrollRegisterEntry>[];
    for (final entry in totals.values) {
      final employee = entry['employee'] as Map;
      final earnings = entry['earnings'] as BigInt;
      final deductions = entry['deductions'] as BigInt;
      final name = employee['name_$locale'];
      result.add((
        employeeNo: employee['employee_no']?.toString() ?? '',
        employeeName: name is String && name.trim().isNotEmpty
            ? name.trim()
            : employee['employee_no']?.toString() ?? '',
        currency: entry['currency'] as String,
        earningsMinor: earnings,
        deductionsMinor: deductions,
        netMinor: earnings - deductions,
      ));
    }
    result.sort((a, b) {
      final employeeOrder = a.employeeNo.compareTo(b.employeeNo);
      return employeeOrder == 0
          ? a.currency.compareTo(b.currency)
          : employeeOrder;
    });
    return result;
  }

  static Uint8List csv({
    required Map<String, dynamic> run,
    required List<PayrollRegisterEntry> rows,
    required String locale,
  }) {
    if (!{'approved', 'locked'}.contains(run['status'])) {
      throw StateError('The payroll register is available after approval.');
    }
    if (!{'ar', 'en', 'fr'}.contains(locale)) {
      throw ArgumentError.value(locale, 'locale', 'Expected ar, en or fr.');
    }
    final header = [
      _tr(locale, 'الرقم الوظيفي', 'Employee number', 'Matricule'),
      _tr(locale, 'اسم الموظف', 'Employee name', 'Nom du salarié'),
      _tr(locale, 'من تاريخ', 'Period start', 'Début de période'),
      _tr(locale, 'إلى تاريخ', 'Period end', 'Fin de période'),
      _tr(locale, 'العملة', 'Currency', 'Devise'),
      _tr(locale, 'الاستحقاقات', 'Earnings', 'Gains'),
      _tr(locale, 'الحسميات', 'Deductions', 'Retenues'),
      _tr(locale, 'الصافي', 'Net pay', 'Net à payer'),
    ];
    final output = StringBuffer()..write('\uFEFF');
    output.writeln(header.map(_cell).join(','));
    for (final row in rows) {
      output.writeln(
        [
          row.employeeNo,
          row.employeeName,
          run['starts_on']?.toString() ?? '',
          run['ends_on']?.toString() ?? '',
          row.currency,
          _moneyMinor(row.earningsMinor),
          _moneyMinor(row.deductionsMinor),
          _moneyMinor(row.netMinor),
        ].map(_cell).join(','),
      );
    }
    return Uint8List.fromList(utf8.encode(output.toString()));
  }

  static String _moneyMinor(BigInt value) {
    final negative = value.isNegative;
    final absolute = value.abs();
    final whole = (absolute ~/ BigInt.from(100)).toString();
    final fraction = (absolute % BigInt.from(100)).toString().padLeft(2, '0');
    return '${negative ? '-' : ''}$whole.$fraction';
  }

  static String _cell(String value) {
    final protected = RegExp(r'^[\t\r ]*[=+@\-]').hasMatch(value)
        ? "'$value"
        : value;
    final escaped = protected.replaceAll('"', '""');
    return RegExp(r'[",\r\n]').hasMatch(escaped) ? '"$escaped"' : escaped;
  }

  static String _tr(String locale, String ar, String en, String fr) =>
      switch (locale) {
        'ar' => ar,
        'fr' => fr,
        _ => en,
      };
}
