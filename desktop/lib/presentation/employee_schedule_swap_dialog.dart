import 'package:flutter/material.dart';

import '../data/host_client.dart';

class EmployeeScheduleSwapDialog extends StatefulWidget {
  const EmployeeScheduleSwapDialog({
    required this.first,
    required this.second,
    super.key,
  });

  final EmployeeRecord first;
  final EmployeeRecord second;

  @override
  State<EmployeeScheduleSwapDialog> createState() =>
      _EmployeeScheduleSwapDialogState();
}

class _EmployeeScheduleSwapDialogState
    extends State<EmployeeScheduleSwapDialog> {
  late DateTime _effectiveDate = DateUtils.dateOnly(DateTime.now());

  String _t(String ar, String en, String fr) =>
      switch (Localizations.localeOf(context).languageCode) {
        'ar' => ar,
        'fr' => fr,
        _ => en,
      };

  String _name(EmployeeRecord employee) {
    final locale = Localizations.localeOf(context).languageCode;
    final key = switch (locale) {
      'ar' => 'name_ar',
      'fr' => 'name_fr',
      _ => 'name_en',
    };
    final name = employee.personal?[key] as String?;
    return name?.trim().isNotEmpty == true ? name! : employee.employeeNo;
  }

  String _dateValue(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-'
      '${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';

  Future<void> _pickDate() async {
    final selected = await showDatePicker(
      context: context,
      initialDate: _effectiveDate,
      firstDate: DateTime(1970),
      lastDate: DateTime(2100, 12, 31),
    );
    if (selected != null) {
      setState(() => _effectiveDate = DateUtils.dateOnly(selected));
    }
  }

  @override
  Widget build(BuildContext context) {
    final firstName = _name(widget.first);
    final secondName = _name(widget.second);
    return AlertDialog(
      title: Text(
        _t(
          'تبديل الدوام الدوري',
          'Swap recurring schedules',
          'Échanger les horaires récurrents',
        ),
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.swap_horiz),
              title: Text(firstName),
              subtitle: Text(
                _t(
                  'سيستلم الدوام الدوري لـ $secondName',
                  'Will receive $secondName’s recurring schedule',
                  'Recevra l’horaire récurrent de $secondName',
                ),
              ),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.swap_horiz),
              title: Text(secondName),
              subtitle: Text(
                _t(
                  'سيستلم الدوام الدوري لـ $firstName',
                  'Will receive $firstName’s recurring schedule',
                  'Recevra l’horaire récurrent de $firstName',
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '${_t('تاريخ السريان', 'Effective date', 'Date d’effet')}: '
              '${_dateValue(_effectiveDate)}',
            ),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                key: const ValueKey('work-schedule-swap-date'),
                onPressed: _pickDate,
                icon: const Icon(Icons.calendar_month),
                label: Text(
                  _t('اختيار التاريخ', 'Choose date', 'Choisir la date'),
                ),
              ),
            ),
            Text(
              _t(
                'سيُحفظ التبديل للموظفين مع التحقق من الفترات المقفلة وتعارض المناوبات.',
                'The swap is recorded for both employees and checked against closed periods and shift conflicts.',
                'L’échange est enregistré pour les deux salariés et vérifié selon les périodes clôturées et les chevauchements.',
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(_t('إلغاء', 'Cancel', 'Annuler')),
        ),
        FilledButton(
          key: const ValueKey('confirm-work-schedule-swap'),
          onPressed: () =>
              Navigator.of(context).pop(_dateValue(_effectiveDate)),
          child: Text(
            _t('تأكيد التبديل', 'Confirm swap', 'Confirmer l’échange'),
          ),
        ),
      ],
    );
  }
}
