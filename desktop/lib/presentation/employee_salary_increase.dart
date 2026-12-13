import 'package:flutter/material.dart';

import '../data/host_client.dart';

String _increaseText(BuildContext context, String ar, String en, String fr) =>
    switch (Localizations.localeOf(context).languageCode) {
      'ar' => ar,
      'fr' => fr,
      _ => en,
    };

int? salaryIncreaseBasisPoints(String input) {
  final value = input.trim();
  final match = RegExp(r'^(\d{1,4})(?:\.(\d{1,2}))?$').firstMatch(value);
  if (match == null) return null;
  final whole = int.parse(match.group(1)!);
  final fraction = int.parse((match.group(2) ?? '').padRight(2, '0'));
  final basisPoints = whole * 100 + fraction;
  return basisPoints >= 1 && basisPoints <= 100000 ? basisPoints : null;
}

typedef SalaryIncreaseInput = ({String effectiveFrom, int basisPoints});

class EmployeeSalaryIncreaseDialog extends StatefulWidget {
  const EmployeeSalaryIncreaseDialog({required this.employees, super.key});

  final List<EmployeeRecord> employees;

  @override
  State<EmployeeSalaryIncreaseDialog> createState() =>
      _EmployeeSalaryIncreaseDialogState();
}

class _EmployeeSalaryIncreaseDialogState
    extends State<EmployeeSalaryIncreaseDialog> {
  final _percent = TextEditingController();
  late DateTime _effectiveDate = DateTime.now();
  String? _error;

  @override
  void dispose() {
    _percent.dispose();
    super.dispose();
  }

  Future<void> _chooseDate() async {
    final chosen = await showDatePicker(
      context: context,
      initialDate: _effectiveDate,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (chosen != null && mounted) setState(() => _effectiveDate = chosen);
  }

  void _submit() {
    final basisPoints = salaryIncreaseBasisPoints(_percent.text);
    if (basisPoints == null) {
      setState(
        () => _error = _increaseText(
          context,
          'أدخل نسبة من 0.01% إلى 1000% وبحد أقصى منزلتين عشريتين.',
          'Enter 0.01% to 1000%, with up to two decimal places.',
          'Saisissez de 0,01 % à 1000 %, avec deux décimales maximum.',
        ),
      );
      return;
    }
    final date = DateTime(
      _effectiveDate.year,
      _effectiveDate.month,
      _effectiveDate.day,
    );
    if (widget.employees.any((employee) {
      final hireDate = DateTime.tryParse(employee.hireDate);
      return hireDate == null ||
          date.isBefore(DateTime(hireDate.year, hireDate.month, hireDate.day));
    })) {
      setState(
        () => _error = _increaseText(
          context,
          'تاريخ السريان يجب أن يكون في أو بعد تاريخ مباشرة كل الموظفين.',
          'The effective date must be on or after every employee’s hire date.',
          'La date d’effet doit être égale ou postérieure à chaque embauche.',
        ),
      );
      return;
    }
    Navigator.of(context).pop((
      effectiveFrom:
          '${date.year.toString().padLeft(4, '0')}-'
          '${date.month.toString().padLeft(2, '0')}-'
          '${date.day.toString().padLeft(2, '0')}',
      basisPoints: basisPoints,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final date =
        '${_effectiveDate.year.toString().padLeft(4, '0')}-'
        '${_effectiveDate.month.toString().padLeft(2, '0')}-'
        '${_effectiveDate.day.toString().padLeft(2, '0')}';
    return AlertDialog(
      title: Text(
        _increaseText(
          context,
          'زيادة الرواتب الأساسية',
          'Increase base salaries',
          'Augmenter les salaires de base',
        ),
      ),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _increaseText(
                context,
                'سيتم تعديل الراتب الأساسي لـ ${widget.employees.length} موظف. البدلات تبقى كما هي، وتُحفظ التغييرات بتاريخ سريان مستقل.',
                'This updates the base salary for ${widget.employees.length} employees. Allowances stay unchanged, and the change is saved with its effective date.',
                'Le salaire de base de ${widget.employees.length} salariés sera modifié. Les indemnités restent inchangées et la date d’effet est conservée.',
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              key: const ValueKey('salary-increase-percent'),
              controller: _percent,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: InputDecoration(
                labelText: _increaseText(
                  context,
                  'نسبة الزيادة (%)',
                  'Increase percentage (%)',
                  'Pourcentage d’augmentation (%)',
                ),
                hintText: '5.00',
              ),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              key: const ValueKey('salary-increase-date'),
              onPressed: _chooseDate,
              icon: const Icon(Icons.calendar_month),
              label: Text(
                '$date  ·  ${_increaseText(context, 'تاريخ السريان', 'Effective date', 'Date d’effet')}',
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(_increaseText(context, 'إلغاء', 'Cancel', 'Annuler')),
        ),
        FilledButton(
          key: const ValueKey('salary-increase-confirm'),
          onPressed: _submit,
          child: Text(
            _increaseText(
              context,
              'تأكيد الزيادة',
              'Confirm increase',
              'Confirmer l’augmentation',
            ),
          ),
        ),
      ],
    );
  }
}
