const _localizedDigits = '٠١٢٣٤٥٦٧٨٩۰۱۲۳۴۵۶۷۸۹';
final _localizedDigit = RegExp('[$_localizedDigits]');
final _westernDigit = RegExp(r'[0-9]');

String normalizeOvertimeDecimal(String value) => value
    .trim()
    .replaceAll(',', '.')
    .replaceAll('٫', '.')
    .replaceAllMapped(
      _localizedDigit,
      (digit) => (_localizedDigits.indexOf(digit[0]!) % 10).toString(),
    );

String formatOvertimeDecimal(String value, String language) =>
    switch (language) {
      'ar' =>
        value
            .replaceAll('.', '٫')
            .replaceAllMapped(
              _westernDigit,
              (digit) => _localizedDigits[int.parse(digit[0]!)],
            ),
      'fr' => value.replaceAll('.', ','),
      _ => value,
    };
