import 'package:flutter/material.dart';

String _compareText(BuildContext context, String ar, String en, String fr) =>
    switch (Localizations.localeOf(context).languageCode) {
      'ar' => ar,
      'fr' => fr,
      _ => en,
    };

typedef PayrollComparisonRow = ({
  String employeeId,
  String employeeNo,
  String currency,
  BigInt baseBefore,
  BigInt baseAfter,
  BigInt earningsBefore,
  BigInt earningsAfter,
  BigInt deductionsBefore,
  BigInt deductionsAfter,
  BigInt netBefore,
  BigInt netAfter,
});

List<PayrollComparisonRow> comparePayrollRunDetails(
  Map<String, dynamic> before,
  Map<String, dynamic> after,
) {
  const comparableStatuses = {
    'calculation',
    'review',
    'approval',
    'locked',
    'paid',
    'accounting_exported',
  };
  for (final details in [before, after]) {
    final run = details['run'];
    if (run is! Map || !comparableStatuses.contains(run['status'])) {
      throw const FormatException(
        'Only calculated payroll runs can be compared',
      );
    }
    if ((details['issues'] as List? ?? const []).isNotEmpty) {
      throw const FormatException(
        'Payroll runs with validation issues cannot be compared',
      );
    }
  }

  Map<String, Map<String, Map<String, BigInt>>> totals(
    Map<String, dynamic> details,
  ) {
    final result = <String, Map<String, Map<String, BigInt>>>{};
    final lines = details['lines'];
    if (lines is! List) {
      throw const FormatException('Payroll lines are missing');
    }
    for (final raw in lines) {
      if (raw is! Map ||
          raw['employee_id'] is! String ||
          raw['employee_no'] is! String ||
          raw['currency'] is! String ||
          !{'earning', 'deduction'}.contains(raw['kind']) ||
          raw['amount_minor'] == null) {
        throw const FormatException('Invalid payroll line');
      }
      final amount = BigInt.tryParse(raw['amount_minor'].toString());
      if (amount == null || amount < BigInt.zero) {
        throw const FormatException('Invalid payroll amount');
      }
      final employee = raw['employee_id'] as String;
      final currency = raw['currency'] as String;
      final values = result
          .putIfAbsent(employee, () => {})
          .putIfAbsent(
            currency,
            () => {
              'base': BigInt.zero,
              'earnings': BigInt.zero,
              'deductions': BigInt.zero,
            },
          );
      final kind = raw['kind'] as String;
      values[kind == 'earning' ? 'earnings' : 'deductions'] =
          values[kind == 'earning' ? 'earnings' : 'deductions']! + amount;
      if (kind == 'earning' &&
          {
            'base_salary',
            'hourly_base_salary',
            'daily_base_salary',
          }.contains(raw['code'])) {
        values['base'] = values['base']! + amount;
      }
    }
    return result;
  }

  final beforeTotals = totals(before);
  final afterTotals = totals(after);
  final ids = {...beforeTotals.keys, ...afterTotals.keys}.toList()..sort();
  final beforeLines = before['lines'] as List;
  final afterLines = after['lines'] as List;
  final employeeNumbers = <String, String>{};
  for (final lines in [beforeLines, afterLines]) {
    for (final raw in lines) {
      if (raw is Map &&
          raw['employee_id'] is String &&
          raw['employee_no'] is String) {
        employeeNumbers[raw['employee_id'] as String] =
            raw['employee_no'] as String;
      }
    }
  }
  final rows = <PayrollComparisonRow>[];
  for (final employee in ids) {
    final currencies = {
      ...?beforeTotals[employee]?.keys,
      ...?afterTotals[employee]?.keys,
    }.toList()..sort();
    for (final currency in currencies) {
      final old = beforeTotals[employee]?[currency] ?? const <String, BigInt>{};
      final current =
          afterTotals[employee]?[currency] ?? const <String, BigInt>{};
      final oldBase = old['base'] ?? BigInt.zero;
      final newBase = current['base'] ?? BigInt.zero;
      final oldEarnings = old['earnings'] ?? BigInt.zero;
      final newEarnings = current['earnings'] ?? BigInt.zero;
      final oldDeductions = old['deductions'] ?? BigInt.zero;
      final newDeductions = current['deductions'] ?? BigInt.zero;
      rows.add((
        employeeId: employee,
        employeeNo: employeeNumbers[employee] ?? employee,
        currency: currency,
        baseBefore: oldBase,
        baseAfter: newBase,
        earningsBefore: oldEarnings,
        earningsAfter: newEarnings,
        deductionsBefore: oldDeductions,
        deductionsAfter: newDeductions,
        netBefore: oldEarnings - oldDeductions,
        netAfter: newEarnings - newDeductions,
      ));
    }
  }
  rows.sort((a, b) {
    final employee = a.employeeNo.compareTo(b.employeeNo);
    return employee != 0 ? employee : a.currency.compareTo(b.currency);
  });
  return rows;
}

String _moneyMinor(BigInt amount) {
  final negative = amount.isNegative;
  final absolute = amount.abs().toString().padLeft(3, '0');
  final major = absolute.substring(0, absolute.length - 2);
  final minor = absolute.substring(absolute.length - 2);
  return '${negative ? '-' : ''}$major.$minor';
}

String _change(BigInt before, BigInt after) {
  final difference = after - before;
  final sign = difference.isNegative
      ? '−'
      : difference > BigInt.zero
      ? '+'
      : '';
  return '${_moneyMinor(before)} → ${_moneyMinor(after)} ($sign${_moneyMinor(difference.abs())})';
}

class PayrollRunComparisonDialog extends StatelessWidget {
  const PayrollRunComparisonDialog({
    required this.beforeLabel,
    required this.afterLabel,
    required this.rows,
    super.key,
  });

  final String beforeLabel;
  final String afterLabel;
  final List<PayrollComparisonRow> rows;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      _compareText(
        context,
        'مقارنة الرواتب',
        'Payroll comparison',
        'Comparaison des salaires',
      ),
    ),
    content: SizedBox(
      width: MediaQuery.sizeOf(context).width * .88 > 900
          ? 900
          : MediaQuery.sizeOf(context).width * .88,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('$beforeLabel  →  $afterLabel'),
          const SizedBox(height: 12),
          if (rows.isEmpty)
            Text(
              _compareText(
                context,
                'لا توجد بنود رواتب للمقارنة.',
                'There are no payroll lines to compare.',
                'Aucune ligne de salaire à comparer.',
              ),
            )
          else
            Flexible(
              child: SingleChildScrollView(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: DataTable(
                    columns: [
                      DataColumn(
                        label: Text(
                          _compareText(
                            context,
                            'الموظف',
                            'Employee',
                            'Salarié',
                          ),
                        ),
                      ),
                      DataColumn(
                        label: Text(
                          _compareText(context, 'العملة', 'Currency', 'Devise'),
                        ),
                      ),
                      DataColumn(
                        label: Text(
                          _compareText(
                            context,
                            'الراتب الأساسي قبل ← بعد',
                            'Base before → after',
                            'Base avant → après',
                          ),
                        ),
                      ),
                      DataColumn(
                        label: Text(
                          _compareText(
                            context,
                            'الإضافات قبل ← بعد',
                            'Earnings before → after',
                            'Gains avant → après',
                          ),
                        ),
                      ),
                      DataColumn(
                        label: Text(
                          _compareText(
                            context,
                            'الحسميات قبل ← بعد',
                            'Deductions before → after',
                            'Retenues avant → après',
                          ),
                        ),
                      ),
                      DataColumn(
                        label: Text(
                          _compareText(
                            context,
                            'الصافي قبل ← بعد',
                            'Net before → after',
                            'Net avant → après',
                          ),
                        ),
                      ),
                    ],
                    rows: [
                      for (final row in rows)
                        DataRow(
                          cells: [
                            DataCell(Text(row.employeeNo)),
                            DataCell(Text(row.currency)),
                            DataCell(
                              Text(_change(row.baseBefore, row.baseAfter)),
                            ),
                            DataCell(
                              Text(
                                _change(row.earningsBefore, row.earningsAfter),
                              ),
                            ),
                            DataCell(
                              Text(
                                _change(
                                  row.deductionsBefore,
                                  row.deductionsAfter,
                                ),
                              ),
                            ),
                            DataCell(
                              Text(_change(row.netBefore, row.netAfter)),
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: Text(_compareText(context, 'إغلاق', 'Close', 'Fermer')),
      ),
    ],
  );
}
