final class LeaveBalanceConfiguration extends FormatException {
  const LeaveBalanceConfiguration() : super('Invalid leave balance policy');
}

final class LeaveBalanceRule {
  const LeaveBalanceRule({
    required this.id,
    required this.priority,
    required this.selectorKind,
    required this.selectorId,
    required this.amount,
    required this.unit,
    required this.eligibleServiceStates,
    required this.cadenceKind,
    required this.customDays,
    required this.basisKind,
    required this.holidayTreatment,
    required this.proration,
    required this.roundingMode,
    required this.roundingScale,
    required this.carryoverMode,
    required this.carryoverMaximum,
    required this.resetAnchor,
    required this.expiryMode,
    required this.expiryDays,
    required this.balanceCapMode,
    required this.balanceCap,
    required this.negativeBalanceMode,
    required this.maximumDebt,
  });

  final String id;
  final int priority;
  final String selectorKind;
  final String? selectorId;
  final String amount;
  final String unit;
  final List<String> eligibleServiceStates;
  final String cadenceKind;
  final int? customDays;
  final String basisKind;
  final String? holidayTreatment;
  final String proration;
  final String roundingMode;
  final int roundingScale;
  final String carryoverMode;
  final String? carryoverMaximum;
  final String? resetAnchor;
  final String expiryMode;
  final int? expiryDays;
  final String balanceCapMode;
  final String? balanceCap;
  final String negativeBalanceMode;
  final String? maximumDebt;

  static const _uuidPattern =
      r'^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$';
  static final _decimalPattern = RegExp(r'^(?:0|[1-9][0-9]{0,17})(?:\.[0-9]{1,6})?$');
  static final _signedDecimalPattern = RegExp(r'^-?(?:0|[1-9][0-9]{0,17})(?:\.[0-9]{1,6})?$');

  /// Returns an explicit balance decision, or null for readable legacy data.
  /// Absence is intentionally unresolved; it must never imply consumption.
  static bool? consumesBalance(Map<String, dynamic> configuration) {
    if (configuration.isEmpty) return null;
    final hasExplicitDecision = configuration.containsKey('consumes_balance');
    final expectedKeys = hasExplicitDecision
        ? {'schema_version', 'consumes_balance', 'rules'}
        : {'schema_version', 'rules'};
    if (!_keys(configuration, expectedKeys) ||
        configuration['schema_version'] != 1 ||
        configuration['rules'] is! List) {
      throw const LeaveBalanceConfiguration();
    }
    if (!hasExplicitDecision) return null;
    final value = configuration['consumes_balance'];
    if (value is! bool) throw const LeaveBalanceConfiguration();
    return value;
  }

  static List<LeaveBalanceRule> parse(Object? value, {bool allowMinutes = false}) {
    if (value is! Map<String, dynamic>) throw const LeaveBalanceConfiguration();
    if (value.isEmpty) return const [];
    final consumes = consumesBalance(value);
    if (value['rules'] is! List) {
      throw const LeaveBalanceConfiguration();
    }
    final rawRules = value['rules'] as List;
    if (rawRules.length > 256 ||
        (consumes == true && rawRules.isEmpty) ||
        (consumes == false && rawRules.isNotEmpty)) {
      throw const LeaveBalanceConfiguration();
    }
    final ids = <String>{};
    return [
      for (final raw in rawRules)
        _parseRule(raw, ids, allowMinutes: allowMinutes),
    ];
  }

  static LeaveBalanceRule _parseRule(
    Object? raw,
    Set<String> ids, {
    required bool allowMinutes,
  }) {
    if (raw is! Map<String, dynamic> ||
        !_keys(raw, {
          'rule_id',
          'priority',
          'selector',
          'amount_per_period',
          'unit',
          'eligible_service_states',
          'cadence',
          'basis',
          'proration',
          'rounding',
          'carryover',
          'expiry',
          'balance_cap',
          'negative_balance',
        })) {
      throw const LeaveBalanceConfiguration();
    }
    final id = _uuid(raw['rule_id']);
    if (!ids.add(id)) throw const LeaveBalanceConfiguration();
    final priority = raw['priority'];
    if (priority is! int || priority < 0 || priority > 1000000) {
      throw const LeaveBalanceConfiguration();
    }

    final selector = raw['selector'];
    if (selector is! Map<String, dynamic> ||
        selector['kind'] is! String) {
      throw const LeaveBalanceConfiguration();
    }
    final selectorKind = selector['kind'] as String;
    final selectorId = selector['id'];
    if (selectorKind == 'company') {
      if (!_keys(selector, {'kind'}) || selectorId != null) {
        throw const LeaveBalanceConfiguration();
      }
    } else if ({'employee', 'grade', 'employment_type', 'employee_group', 'contract'}
        .contains(selectorKind)) {
      if (!_keys(selector, {'kind', 'id'})) throw const LeaveBalanceConfiguration();
    } else {
      throw const LeaveBalanceConfiguration();
    }
    final normalizedSelectorId = selectorKind == 'company'
        ? null
        : _uuid(selectorId);

    final amount = _decimal(raw['amount_per_period']);
    final unit = raw['unit'];
    if (unit is! String ||
        !{'days', 'hours', if (allowMinutes) 'minutes'}.contains(unit)) {
      throw const LeaveBalanceConfiguration();
    }
    if (unit == 'minutes' && !_wholeMinutes(amount)) {
      throw const LeaveBalanceConfiguration();
    }

    final cadence = raw['cadence'];
    if (cadence is! Map<String, dynamic> || cadence['kind'] is! String) {
      throw const LeaveBalanceConfiguration();
    }
    final cadenceKind = cadence['kind'] as String;
    int? customDays;
    if (cadenceKind == 'monthly' || cadenceKind == 'annual') {
      if (!_keys(cadence, {'kind'})) throw const LeaveBalanceConfiguration();
    } else if (cadenceKind == 'custom_days') {
      customDays = cadence['days'];
      if (!_keys(cadence, {'kind', 'days'}) ||
          customDays is! int || customDays < 1 || customDays > 3660) {
        throw const LeaveBalanceConfiguration();
      }
    } else {
      throw const LeaveBalanceConfiguration();
    }

    final stateValues = raw['eligible_service_states'];
    if (stateValues is! List ||
        stateValues.isEmpty ||
        stateValues.length > 2 ||
        stateValues.any(
          (state) => !{'in_service', 'terminated'}.contains(state),
        ) ||
        stateValues.toSet().length != stateValues.length) {
      throw const LeaveBalanceConfiguration();
    }
    final eligibleServiceStates = stateValues.cast<String>();

    final basisValue = raw['basis'];
    late final String basisKind;
    String? holidayTreatment;
    if (basisValue == 'calendar_day') {
      basisKind = 'calendar_day';
    } else if (basisValue is Map<String, dynamic> &&
        basisValue['kind'] == 'scheduled_work_day' &&
        _keys(basisValue, {'kind', 'holiday_treatment'}) &&
        {'count', 'exclude_company_holidays'}
            .contains(basisValue['holiday_treatment'])) {
      basisKind = 'scheduled_work_day';
      holidayTreatment = basisValue['holiday_treatment'] as String;
    } else {
      throw const LeaveBalanceConfiguration();
    }
    final proration = raw['proration'];
    if (proration is! String || !{'none', 'eligible_days'}.contains(proration)) {
      throw const LeaveBalanceConfiguration();
    }

    final rounding = _object(raw['rounding'], {'mode', 'scale'});
    final roundingMode = rounding['mode'];
    final roundingScale = rounding['scale'];
    if (roundingMode is! String ||
        !{'down', 'half_up', 'half_even', 'up'}.contains(roundingMode) ||
        roundingScale is! int ||
        roundingScale < 0 ||
        roundingScale > 6) {
      throw const LeaveBalanceConfiguration();
    }

    final carryover = raw['carryover'];
    if (carryover is! Map<String, dynamic> || carryover['mode'] is! String) {
      throw const LeaveBalanceConfiguration();
    }
    final carryoverMode = carryover['mode'] as String;
    String? carryoverMaximum;
    String? resetAnchor;
    if (carryoverMode == 'all') {
      if (!_keys(carryover, {'mode'})) throw const LeaveBalanceConfiguration();
    } else if (carryoverMode == 'none') {
      if (!_keys(carryover, {'mode', 'reset_anchor'})) {
        throw const LeaveBalanceConfiguration();
      }
      resetAnchor = _resetAnchor(carryover['reset_anchor']);
    } else if (carryoverMode == 'capped') {
      if (!_keys(carryover, {'mode', 'maximum_units', 'reset_anchor'})) {
        throw const LeaveBalanceConfiguration();
      }
      carryoverMaximum = _decimal(carryover['maximum_units']);
      if (unit == 'minutes' && !_wholeMinutes(carryoverMaximum)) {
        throw const LeaveBalanceConfiguration();
      }
      resetAnchor = _resetAnchor(carryover['reset_anchor']);
    } else {
      throw const LeaveBalanceConfiguration();
    }

    final expiry = raw['expiry'];
    if (expiry is! Map<String, dynamic> || expiry['mode'] is! String) {
      throw const LeaveBalanceConfiguration();
    }
    final expiryMode = expiry['mode'] as String;
    int? expiryDays;
    if (expiryMode == 'none') {
      if (!_keys(expiry, {'mode'})) throw const LeaveBalanceConfiguration();
    } else if (expiryMode == 'after_days') {
      expiryDays = expiry['days'];
      if (!_keys(expiry, {'mode', 'days'}) ||
          expiryDays is! int || expiryDays < 1 || expiryDays > 36500) {
        throw const LeaveBalanceConfiguration();
      }
    } else {
      throw const LeaveBalanceConfiguration();
    }

    final cap = raw['balance_cap'];
    if (cap is! Map<String, dynamic> || cap['mode'] is! String) {
      throw const LeaveBalanceConfiguration();
    }
    final balanceCapMode = cap['mode'] as String;
    String? balanceCap;
    if (balanceCapMode == 'unlimited') {
      if (!_keys(cap, {'mode'})) throw const LeaveBalanceConfiguration();
    } else if (balanceCapMode == 'maximum_balance') {
      if (!_keys(cap, {'mode', 'maximum_units'})) {
        throw const LeaveBalanceConfiguration();
      }
      balanceCap = _decimal(cap['maximum_units']);
      if (unit == 'minutes' && !_wholeMinutes(balanceCap)) {
        throw const LeaveBalanceConfiguration();
      }
    } else {
      throw const LeaveBalanceConfiguration();
    }

    final negative = raw['negative_balance'];
    if (negative is! Map<String, dynamic> || negative['mode'] is! String) {
      throw const LeaveBalanceConfiguration();
    }
    final negativeBalanceMode = negative['mode'] as String;
    String? maximumDebt;
    if (negativeBalanceMode == 'forbidden') {
      if (!_keys(negative, {'mode'})) throw const LeaveBalanceConfiguration();
    } else if (negativeBalanceMode == 'capped') {
      if (!_keys(negative, {'mode', 'maximum_debt'})) {
        throw const LeaveBalanceConfiguration();
      }
      maximumDebt = _decimal(negative['maximum_debt']);
      if (unit == 'minutes' && !_wholeMinutes(maximumDebt)) {
        throw const LeaveBalanceConfiguration();
      }
    } else {
      throw const LeaveBalanceConfiguration();
    }
    if (unit == 'minutes' && negativeBalanceMode != 'forbidden') {
      throw const LeaveBalanceConfiguration();
    }

    return LeaveBalanceRule(
      id: id,
      priority: priority,
      selectorKind: selectorKind,
      selectorId: normalizedSelectorId,
      amount: amount,
      unit: unit,
      eligibleServiceStates: List.unmodifiable(eligibleServiceStates),
      cadenceKind: cadenceKind,
      customDays: customDays,
      basisKind: basisKind,
      holidayTreatment: holidayTreatment,
      proration: proration,
      roundingMode: roundingMode,
      roundingScale: roundingScale,
      carryoverMode: carryoverMode,
      carryoverMaximum: carryoverMaximum,
      resetAnchor: resetAnchor,
      expiryMode: expiryMode,
      expiryDays: expiryDays,
      balanceCapMode: balanceCapMode,
      balanceCap: balanceCap,
      negativeBalanceMode: negativeBalanceMode,
      maximumDebt: maximumDebt,
    );
  }

  static void validateEffectiveBoundary(
    String effectiveFrom,
    List<LeaveBalanceRule> rules, {
    String? priorAnchor,
  }) {
    final date = _date(effectiveFrom);
    if (date == null) throw const LeaveBalanceConfiguration();
    final anchor = priorAnchor == null
        ? null
        : _date(priorAnchor);
    if (priorAnchor != null && anchor == null) {
      throw const LeaveBalanceConfiguration();
    }
    if (anchor != null && !date.isAfter(anchor)) {
      throw const LeaveBalanceConfiguration();
    }
    for (final rule in rules) {
      if ((rule.cadenceKind == 'monthly' && date.day != 1) ||
          (rule.cadenceKind == 'annual' &&
              (date.month != 1 || date.day != 1)) ||
          (rule.cadenceKind == 'custom_days' &&
              anchor != null &&
              (date.difference(anchor).inDays < 0 ||
                  date.difference(anchor).inDays % rule.customDays! != 0))) {
        throw const LeaveBalanceConfiguration();
      }
    }
  }

  static DateTime? _date(String value) {
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) return null;
    final date = DateTime.tryParse('${value}T00:00:00Z');
    if (date == null ||
        date.year.toString().padLeft(4, '0') != value.substring(0, 4) ||
        date.month.toString().padLeft(2, '0') != value.substring(5, 7) ||
        date.day.toString().padLeft(2, '0') != value.substring(8, 10)) {
      return null;
    }
    return date;
  }

  static String _uuid(Object? value) {
    if (value is! String || !RegExp(_uuidPattern).hasMatch(value)) {
      throw const LeaveBalanceConfiguration();
    }
    return value.toLowerCase();
  }

  static String _decimal(Object? value) {
    if (value is! String || !_decimalPattern.hasMatch(value)) {
      throw const LeaveBalanceConfiguration();
    }
    return value;
  }

  static String _signedDecimal(Object? value) {
    if (value is! String ||
        !_signedDecimalPattern.hasMatch(value) ||
        value.startsWith('-') && _isZero(value.substring(1))) {
      throw const LeaveBalanceConfiguration();
    }
    return value;
  }

  static bool _isZero(String value) =>
      value.replaceAll('.', '').split('').every((digit) => digit == '0');

  static bool _wholeMinutes(String value) =>
      RegExp(r'^(?:0|[1-9][0-9]{0,17})$').hasMatch(value);

  static String _resetAnchor(Object? value) {
    if (value is! String ||
        !{'calendar_year', 'calendar_month', 'policy_year', 'custom_period'}
            .contains(value)) {
      throw const LeaveBalanceConfiguration();
    }
    return value;
  }

  static Map<String, dynamic> _object(
    Object? value,
    Set<String> keys,
  ) {
    if (value is! Map<String, dynamic> || !_keys(value, keys)) {
      throw const LeaveBalanceConfiguration();
    }
    return value;
  }

  static bool _keys(Map<String, dynamic> value, Set<String> keys) =>
      value.keys.toSet().length == keys.length &&
      value.keys.every(keys.contains);
}

// Keeps decimal protocol validation anchored to PostgreSQL's exact numeric.
String validateLeaveBalanceDecimal(Object? value, {bool signed = false}) =>
    signed
        ? LeaveBalanceRule._signedDecimal(value)
        : LeaveBalanceRule._decimal(value);

