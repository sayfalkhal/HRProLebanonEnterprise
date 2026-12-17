import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:postgres/postgres.dart';

import 'attendance.dart';
import '../application/payroll_calculator.dart';
import '../application/idempotent_operations.dart';
import '../application/work_schedule_on_date.dart';
import '../security/field_cipher.dart';
import 'schedule_timeline.dart';

final class PayrollPeriodUnsupported implements Exception {
  const PayrollPeriodUnsupported();
}

void validatePayrollPeriodDates({
  required String frequency,
  required String startsOn,
  required String endsOn,
}) {
  DateTime civilDate(String value) {
    final date = DateTime.tryParse('${value}T00:00:00Z');
    if (value.length != 10 ||
        date == null ||
        date.year < 1 ||
        !date.toIso8601String().startsWith('${value}T')) {
      throw const FormatException('Invalid payroll period date');
    }
    return date;
  }

  final start = civilDate(startsOn);
  final end = civilDate(endsOn);
  if (end.isBefore(start)) {
    throw const FormatException('Invalid payroll date range');
  }
  final valid = switch (frequency) {
    'monthly' =>
      start.day == 1 && end == DateTime.utc(start.year, start.month + 1, 0),
    '28_to_27' =>
      start.day == 28 && end == DateTime.utc(start.year, start.month + 1, 27),
    'custom' || 'weekly' || 'biweekly' || 'semimonthly' => true,
    _ => false,
  };
  if (!valid) throw const FormatException('Invalid payroll cycle');
}

final class PayrollRuns {
  PayrollRuns(this.pool, this.cipher, this.attendance)
    : operations = IdempotentOperations(pool);

  final Pool<void> pool;
  final FieldCipher cipher;
  final Attendance attendance;
  final IdempotentOperations operations;

  Future<List<Map<String, dynamic>>> nssfDeductionPolicies({
    required String actor,
    required String company,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    await _requireSensitive(tx, company);
    final rows = await tx.execute(
      Sql.named('''
        SELECT id::text,effective_from::text,currency,
          employee_rate_basis_points,employer_rate_basis_points,
          wage_base_cap_minor::text,
          eligible_earning_codes,legal_reference,legal_source_url,
          legal_reviewed_on::text,created_at::text
        FROM hr.company_nssf_deduction_policy
        WHERE company_id=CAST(@company AS uuid)
        ORDER BY effective_from DESC,currency,id DESC LIMIT 200
      '''),
      parameters: {'company': company},
    );
    return [
      for (final row in rows)
        {
          'id': row[0],
          'effective_from': row[1],
          'currency': row[2],
          'employee_rate_basis_points': row[3],
          'employer_rate_basis_points': row[4],
          'wage_base_cap_minor': row[5],
          'eligible_earning_codes': row[6],
          'legal_reference': row[7],
          'legal_source_url': row[8],
          'legal_reviewed_on': row[9],
          'created_at': row[10],
        },
    ];
  });

  Future<Map<String, dynamic>> configureNssfDeductionPolicy({
    required String actor,
    required String company,
    required String operation,
    required String effectiveFrom,
    required String currency,
    required int employeeRateBasisPoints,
    required int? employerRateBasisPoints,
    required int? wageBaseCapMinor,
    required List<String> eligibleEarningCodes,
    required String legalReference,
    required String legalSourceUrl,
    required String legalReviewedOn,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    canonicalInput: jsonEncode([
      'payroll.nssf_deduction.configure',
      effectiveFrom,
      currency,
      employeeRateBasisPoints,
      employerRateBasisPoints,
      wageBaseCapMinor,
      eligibleEarningCodes,
      legalReference,
      legalSourceUrl,
      legalReviewedOn,
    ]),
    mutate: (tx) async {
      await _requireSensitive(tx, company);
      if (employeeRateBasisPoints < 0 ||
          employeeRateBasisPoints > 10000 ||
          (employerRateBasisPoints != null &&
              (employerRateBasisPoints < 0 ||
                  employerRateBasisPoints > 10000)) ||
          (wageBaseCapMinor != null && wageBaseCapMinor <= 0) ||
          eligibleEarningCodes.isEmpty ||
          eligibleEarningCodes.toSet().length != eligibleEarningCodes.length ||
          legalReference.trim().isEmpty ||
          legalSourceUrl.trim().isEmpty) {
        throw const FormatException('Invalid NSSF policy');
      }
      final id = _uuidV4();
      final rows = await tx.execute(
        Sql.named('''
          INSERT INTO hr.company_nssf_deduction_policy(
            id,company_id,effective_from,currency,employee_rate_basis_points,
            employer_rate_basis_points,
            wage_base_cap_minor,eligible_earning_codes,legal_reference,
            legal_source_url,legal_reviewed_on,created_by)
          VALUES(CAST(@id AS uuid),CAST(@company AS uuid),CAST(@effective AS date),
            @currency,@rate,@employer_rate,@cap,@codes,@reference,@url,
            CAST(@reviewed AS date),CAST(@actor AS uuid))
          RETURNING id::text,effective_from::text,currency,
            employee_rate_basis_points,wage_base_cap_minor::text,
            employer_rate_basis_points,
            eligible_earning_codes,legal_reference,legal_source_url,
            legal_reviewed_on::text,created_at::text
        '''),
        parameters: {
          'id': id,
          'company': company,
          'effective': effectiveFrom,
          'currency': currency,
          'rate': employeeRateBasisPoints,
          'employer_rate': employerRateBasisPoints,
          'cap': wageBaseCapMinor,
          'codes': eligibleEarningCodes,
          'reference': legalReference.trim(),
          'url': legalSourceUrl.trim(),
          'reviewed': legalReviewedOn,
          'actor': actor,
        },
      );
      await _audit(tx, actor, company, 'payroll.nssf_policy_configured', {
        'policy_id': id,
        'effective_from': effectiveFrom,
        'currency': currency,
        'employee_rate_basis_points': employeeRateBasisPoints,
        'employer_rate_basis_points': employerRateBasisPoints,
        'wage_base_cap_minor': wageBaseCapMinor,
        'eligible_earning_codes': eligibleEarningCodes,
        'legal_reference': legalReference.trim(),
        'legal_source_url': legalSourceUrl.trim(),
        'legal_reviewed_on': legalReviewedOn,
      });
      final row = rows.single;
      return {
        'id': row[0],
        'effective_from': row[1],
        'currency': row[2],
        'employee_rate_basis_points': row[3],
        'wage_base_cap_minor': row[4],
        'employer_rate_basis_points': row[5],
        'eligible_earning_codes': row[6],
        'legal_reference': row[7],
        'legal_source_url': row[8],
        'legal_reviewed_on': row[9],
        'created_at': row[10],
      };
    },
  );

  Future<List<Map<String, dynamic>>> periods({
    required String actor,
    required String company,
    required int offset,
    required int limit,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    await _requireSensitive(tx, company);
    final rows = await tx.execute(
      Sql.named('''
        SELECT id::text,name,frequency,starts_on::text,ends_on::text,
          salary_proration_basis,created_at::text
        FROM hr.payroll_period
        WHERE company_id=CAST(@company AS uuid)
        ORDER BY starts_on DESC,created_at DESC,id DESC
        LIMIT @limit OFFSET @offset
      '''),
      parameters: {'company': company, 'limit': limit, 'offset': offset},
    );
    return [
      for (final row in rows)
        {
          'id': row[0],
          'name': row[1],
          'frequency': row[2],
          'starts_on': row[3],
          'ends_on': row[4],
          'salary_proration_basis': row[5],
          'created_at': row[6],
        },
    ];
  });

  Future<List<Map<String, dynamic>>> payrollIncomeTaxPolicies({
    required String actor,
    required String company,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    await _requireSensitive(tx, company);
    final rows = await tx.execute(
      Sql.named('''
        SELECT id::text,effective_from::text,eligible_earning_codes,
          exempt_earning_codes,annual_brackets::text,
          annual_personal_deduction_lbp_minor::text,
          annual_spouse_deduction_lbp_minor::text,
          annual_child_deduction_lbp_minor::text,
          daily_deduction_per_worked_day_lbp_minor::text,legal_reference,
          legal_source_url,legal_reviewed_on::text,created_at::text,
          piecework_rate_basis_points
        FROM hr.company_payroll_income_tax_policy
        WHERE company_id=CAST(@company AS uuid)
        ORDER BY effective_from DESC,id DESC LIMIT 200
      '''),
      parameters: {'company': company},
    );
    return [
      for (final row in rows)
        {
          'id': row[0],
          'effective_from': row[1],
          'eligible_earning_codes': row[2],
          'exempt_earning_codes': row[3],
          'annual_brackets': jsonDecode(row[4] as String),
          'annual_personal_deduction_lbp_minor': row[5],
          'annual_spouse_deduction_lbp_minor': row[6],
          'annual_child_deduction_lbp_minor': row[7],
          'daily_deduction_per_worked_day_lbp_minor': row[8],
          'legal_reference': row[9],
          'legal_source_url': row[10],
          'legal_reviewed_on': row[11],
          'created_at': row[12],
          'piecework_rate_basis_points': row[13],
        },
    ];
  });

  Future<Map<String, dynamic>> configurePayrollIncomeTaxPolicy({
    required String actor,
    required String company,
    required String operation,
    required String effectiveFrom,
    required List<String> eligibleEarningCodes,
    required List<String> exemptEarningCodes,
    required List<LebanonPayrollTaxBracket> annualBrackets,
    required int annualPersonalDeductionLbpMinor,
    required int annualSpouseDeductionLbpMinor,
    required int annualChildDeductionLbpMinor,
    required int dailyDeductionPerWorkedDayLbpMinor,
    required int? pieceworkRateBasisPoints,
    required String legalReference,
    required String legalSourceUrl,
    required String legalReviewedOn,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    canonicalInput: jsonEncode([
      'payroll.income_tax_policy.configure',
      effectiveFrom,
      eligibleEarningCodes,
      exemptEarningCodes,
      annualBrackets
          .map((b) => [b.annualUpperBoundMinor, b.rateBasisPoints])
          .toList(),
      annualPersonalDeductionLbpMinor,
      annualSpouseDeductionLbpMinor,
      annualChildDeductionLbpMinor,
      dailyDeductionPerWorkedDayLbpMinor,
      pieceworkRateBasisPoints,
      legalReference,
      legalSourceUrl,
      legalReviewedOn,
    ]),
    mutate: (tx) async {
      await _requireSensitive(tx, company);
      if (eligibleEarningCodes.isEmpty ||
          eligibleEarningCodes.toSet().length != eligibleEarningCodes.length ||
          exemptEarningCodes.toSet().length != exemptEarningCodes.length ||
          eligibleEarningCodes
              .toSet()
              .intersection(exemptEarningCodes.toSet())
              .isNotEmpty ||
          !validLebanonPayrollTaxBrackets(annualBrackets) ||
          annualPersonalDeductionLbpMinor < 0 ||
          annualSpouseDeductionLbpMinor < 0 ||
          annualChildDeductionLbpMinor < 0 ||
          dailyDeductionPerWorkedDayLbpMinor < 0 ||
          (pieceworkRateBasisPoints != null &&
              (pieceworkRateBasisPoints < 0 ||
                  pieceworkRateBasisPoints > 10000)) ||
          legalReference.trim().isEmpty ||
          legalSourceUrl.trim().isEmpty) {
        throw const FormatException('Invalid income tax policy');
      }
      final id = _uuidV4();
      final encodedBrackets = jsonEncode([
        for (final bracket in annualBrackets)
          {
            'annual_upper_bound_minor': bracket.annualUpperBoundMinor,
            'rate_basis_points': bracket.rateBasisPoints,
          },
      ]);
      final rows = await tx.execute(
        Sql.named('''
          INSERT INTO hr.company_payroll_income_tax_policy(
            id,company_id,effective_from,eligible_earning_codes,
            exempt_earning_codes,annual_brackets,
            annual_personal_deduction_lbp_minor,
            annual_spouse_deduction_lbp_minor,
            annual_child_deduction_lbp_minor,
            daily_deduction_per_worked_day_lbp_minor,legal_reference,
            legal_source_url,legal_reviewed_on,piecework_rate_basis_points,
            created_by)
          VALUES(CAST(@id AS uuid),CAST(@company AS uuid),CAST(@effective AS date),
            @codes,@exempt_codes,CAST(@brackets AS jsonb),@personal,@spouse,@child,@daily,
            @reference,@url,CAST(@reviewed AS date),@piecework,
            CAST(@actor AS uuid))
          RETURNING id::text,effective_from::text,eligible_earning_codes,
            exempt_earning_codes,annual_brackets::text,
            annual_personal_deduction_lbp_minor::text,
            annual_spouse_deduction_lbp_minor::text,
            annual_child_deduction_lbp_minor::text,
            daily_deduction_per_worked_day_lbp_minor::text,legal_reference,
            legal_source_url,legal_reviewed_on::text,created_at::text,
            piecework_rate_basis_points
        '''),
        parameters: {
          'id': id,
          'company': company,
          'effective': effectiveFrom,
          'codes': eligibleEarningCodes,
          'exempt_codes': exemptEarningCodes,
          'brackets': encodedBrackets,
          'personal': annualPersonalDeductionLbpMinor,
          'spouse': annualSpouseDeductionLbpMinor,
          'child': annualChildDeductionLbpMinor,
          'daily': dailyDeductionPerWorkedDayLbpMinor,
          'reference': legalReference.trim(),
          'url': legalSourceUrl.trim(),
          'reviewed': legalReviewedOn,
          'piecework': pieceworkRateBasisPoints,
          'actor': actor,
        },
      );
      final row = rows.single;
      await _audit(tx, actor, company, 'payroll.income_tax_policy_created', {
        'policy_id': id,
        'effective_from': effectiveFrom,
        'eligible_earning_codes': eligibleEarningCodes,
        'exempt_earning_codes': exemptEarningCodes,
        'piecework_rate_basis_points': pieceworkRateBasisPoints,
      });
      return {
        'id': row[0],
        'effective_from': row[1],
        'eligible_earning_codes': row[2],
        'exempt_earning_codes': row[3],
        'annual_brackets': jsonDecode(row[4] as String),
        'annual_personal_deduction_lbp_minor': row[5],
        'annual_spouse_deduction_lbp_minor': row[6],
        'annual_child_deduction_lbp_minor': row[7],
        'daily_deduction_per_worked_day_lbp_minor': row[8],
        'legal_reference': row[9],
        'legal_source_url': row[10],
        'legal_reviewed_on': row[11],
        'created_at': row[12],
        'piecework_rate_basis_points': row[13],
      };
    },
  );

  Future<List<Map<String, dynamic>>> payrollTaxFxRates({
    required String actor,
    required String company,
    required String taxMonth,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    await _requireSensitive(tx, company);
    final rows = await tx.execute(
      Sql.named('''
        SELECT id::text,tax_month::text,currency,
          lbp_per_currency_unit_numerator::text,
          lbp_per_currency_unit_denominator::text,rate_source_reference,
          rate_source_url,reviewed_on::text,created_at::text
        FROM hr.company_payroll_tax_fx_rate
        WHERE company_id=CAST(@company AS uuid)
          AND tax_month=CAST(@month AS date)
        ORDER BY currency,id DESC LIMIT 200
      '''),
      parameters: {'company': company, 'month': taxMonth},
    );
    return [
      for (final row in rows)
        {
          'id': row[0],
          'tax_month': row[1],
          'currency': row[2],
          'lbp_per_currency_unit_numerator': row[3],
          'lbp_per_currency_unit_denominator': row[4],
          'rate_source_reference': row[5],
          'rate_source_url': row[6],
          'reviewed_on': row[7],
          'created_at': row[8],
        },
    ];
  });

  Future<Map<String, dynamic>> configurePayrollTaxFxRate({
    required String actor,
    required String company,
    required String operation,
    required String taxMonth,
    required String currency,
    required int lbpPerCurrencyUnitNumerator,
    required int lbpPerCurrencyUnitDenominator,
    required String sourceReference,
    required String sourceUrl,
    required String reviewedOn,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    canonicalInput: jsonEncode([
      'payroll.tax_fx_rate.configure',
      taxMonth,
      currency,
      lbpPerCurrencyUnitNumerator,
      lbpPerCurrencyUnitDenominator,
      sourceReference,
      sourceUrl,
      reviewedOn,
    ]),
    mutate: (tx) async {
      await _requireSensitive(tx, company);
      if (currency == 'LBP' ||
          !RegExp(r'^[A-Z]{3}$').hasMatch(currency) ||
          lbpPerCurrencyUnitNumerator <= 0 ||
          lbpPerCurrencyUnitDenominator <= 0 ||
          sourceReference.trim().isEmpty ||
          sourceUrl.trim().isEmpty) {
        throw const FormatException('Invalid payroll FX rate');
      }
      final id = _uuidV4();
      final rows = await tx.execute(
        Sql.named('''
          INSERT INTO hr.company_payroll_tax_fx_rate(
            id,company_id,tax_month,currency,lbp_per_currency_unit_numerator,
            lbp_per_currency_unit_denominator,rate_source_reference,
            rate_source_url,reviewed_on,created_by)
          VALUES(CAST(@id AS uuid),CAST(@company AS uuid),CAST(@month AS date),
            @currency,@numerator,@denominator,@reference,@url,
            CAST(@reviewed AS date),CAST(@actor AS uuid))
          RETURNING id::text,tax_month::text,currency,
            lbp_per_currency_unit_numerator::text,
            lbp_per_currency_unit_denominator::text,rate_source_reference,
            rate_source_url,reviewed_on::text,created_at::text
        '''),
        parameters: {
          'id': id,
          'company': company,
          'month': taxMonth,
          'currency': currency,
          'numerator': lbpPerCurrencyUnitNumerator,
          'denominator': lbpPerCurrencyUnitDenominator,
          'reference': sourceReference.trim(),
          'url': sourceUrl.trim(),
          'reviewed': reviewedOn,
          'actor': actor,
        },
      );
      final row = rows.single;
      await _audit(tx, actor, company, 'payroll.tax_fx_rate_created', {
        'rate_id': id,
        'tax_month': taxMonth,
        'currency': currency,
      });
      return {
        'id': row[0],
        'tax_month': row[1],
        'currency': row[2],
        'lbp_per_currency_unit_numerator': row[3],
        'lbp_per_currency_unit_denominator': row[4],
        'rate_source_reference': row[5],
        'rate_source_url': row[6],
        'reviewed_on': row[7],
        'created_at': row[8],
      };
    },
  );

  Future<List<Map<String, dynamic>>> nightShiftAllowancePolicies({
    required String actor,
    required String company,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    await _requireSensitive(tx, company);
    final rows = await tx.execute(
      Sql.named('''
        SELECT id::text,effective_from::text,lbp_minor_per_hour::text,
          usd_minor_per_hour::text,created_at::text
        FROM hr.company_night_shift_allowance_policy
        WHERE company_id=CAST(@company AS uuid)
        ORDER BY effective_from DESC,id DESC LIMIT 100
      '''),
      parameters: {'company': company},
    );
    return [
      for (final row in rows)
        {
          'id': row[0],
          'effective_from': row[1],
          'lbp_minor_per_hour': row[2],
          'usd_minor_per_hour': row[3],
          'created_at': row[4],
        },
    ];
  });

  Future<Map<String, dynamic>> configureNightShiftAllowancePolicy({
    required String actor,
    required String company,
    required String operation,
    required String effectiveFrom,
    required int lbpMinorPerHour,
    required int usdMinorPerHour,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    canonicalInput: jsonEncode([
      'payroll.night_shift_allowance.configure',
      effectiveFrom,
      lbpMinorPerHour,
      usdMinorPerHour,
    ]),
    mutate: (tx) async {
      await _requireSensitive(tx, company);
      if (lbpMinorPerHour < 0 ||
          usdMinorPerHour < 0 ||
          (lbpMinorPerHour == 0 && usdMinorPerHour == 0)) {
        throw const FormatException('A positive currency rate is required.');
      }
      final id = _uuidV4();
      final rows = await tx.execute(
        Sql.named('''
          INSERT INTO hr.company_night_shift_allowance_policy(
            id,company_id,effective_from,lbp_minor_per_hour,
            usd_minor_per_hour,created_by)
          VALUES(CAST(@id AS uuid),CAST(@company AS uuid),CAST(@effective AS date),
            @lbp,@usd,CAST(@actor AS uuid))
          RETURNING id::text,effective_from::text,
            lbp_minor_per_hour::text,usd_minor_per_hour::text,created_at::text
        '''),
        parameters: {
          'id': id,
          'company': company,
          'effective': effectiveFrom,
          'lbp': lbpMinorPerHour,
          'usd': usdMinorPerHour,
          'actor': actor,
        },
      );
      await _audit(
        tx,
        actor,
        company,
        'payroll.night_shift_allowance_configured',
        {
          'policy_id': id,
          'effective_from': effectiveFrom,
          'lbp_minor_per_hour': lbpMinorPerHour,
          'usd_minor_per_hour': usdMinorPerHour,
        },
      );
      return {
        'id': rows.single[0],
        'effective_from': rows.single[1],
        'lbp_minor_per_hour': rows.single[2],
        'usd_minor_per_hour': rows.single[3],
        'created_at': rows.single[4],
      };
    },
  );

  Future<List<Map<String, dynamic>>> absenceDeductionPolicies({
    required String actor,
    required String company,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    await _requireSensitive(tx, company);
    final rows = await tx.execute(
      Sql.named('''
        SELECT id::text,effective_from::text,basis,created_at::text
        FROM hr.company_absence_deduction_policy
        WHERE company_id=CAST(@company AS uuid)
        ORDER BY effective_from DESC,id DESC LIMIT 100
      '''),
      parameters: {'company': company},
    );
    return [
      for (final row in rows)
        {
          'id': row[0],
          'effective_from': row[1],
          'basis': row[2],
          'created_at': row[3],
        },
    ];
  });

  Future<Map<String, dynamic>> configureAbsenceDeductionPolicy({
    required String actor,
    required String company,
    required String operation,
    required String effectiveFrom,
    required AbsenceDeductionBasis basis,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    canonicalInput: jsonEncode([
      'payroll.absence_deduction.configure',
      effectiveFrom,
      basis.name,
    ]),
    mutate: (tx) async {
      await _requireSensitive(tx, company);
      final id = _uuidV4();
      final rows = await tx.execute(
        Sql.named('''
          INSERT INTO hr.company_absence_deduction_policy(
            id,company_id,effective_from,basis,created_by)
          VALUES(CAST(@id AS uuid),CAST(@company AS uuid),CAST(@effective AS date),
            @basis,CAST(@actor AS uuid))
          RETURNING id::text,effective_from::text,basis,created_at::text
        '''),
        parameters: {
          'id': id,
          'company': company,
          'effective': effectiveFrom,
          'basis': switch (basis) {
            AbsenceDeductionBasis.scheduledWorkday => 'scheduled_workday',
            AbsenceDeductionBasis.calendarDay => 'calendar_day',
          },
          'actor': actor,
        },
      );
      await _audit(
        tx,
        actor,
        company,
        'payroll.absence_deduction_policy_configured',
        {'policy_id': id, 'effective_from': effectiveFrom, 'basis': basis.name},
      );
      return {
        'id': rows.single[0],
        'effective_from': rows.single[1],
        'basis': rows.single[2],
        'created_at': rows.single[3],
      };
    },
  );

  Future<List<Map<String, dynamic>>> latenessDeductionPolicies({
    required String actor,
    required String company,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    await _requireSensitive(tx, company);
    final rows = await tx.execute(
      Sql.named('''
        SELECT id::text,effective_from::text,basis,created_at::text
        FROM hr.company_lateness_deduction_policy
        WHERE company_id=CAST(@company AS uuid)
        ORDER BY effective_from DESC,id DESC LIMIT 100
      '''),
      parameters: {'company': company},
    );
    return [
      for (final row in rows)
        {
          'id': row[0],
          'effective_from': row[1],
          'basis': row[2],
          'created_at': row[3],
        },
    ];
  });

  Future<Map<String, dynamic>> configureLatenessDeductionPolicy({
    required String actor,
    required String company,
    required String operation,
    required String effectiveFrom,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    canonicalInput: jsonEncode([
      'payroll.lateness_deduction.configure',
      effectiveFrom,
      'scheduled_minute_proration',
    ]),
    mutate: (tx) async {
      await _requireSensitive(tx, company);
      final id = _uuidV4();
      final rows = await tx.execute(
        Sql.named('''
          INSERT INTO hr.company_lateness_deduction_policy(
            id,company_id,effective_from,created_by)
          VALUES(CAST(@id AS uuid),CAST(@company AS uuid),CAST(@effective AS date),
            CAST(@actor AS uuid))
          RETURNING id::text,effective_from::text,basis,created_at::text
        '''),
        parameters: {
          'id': id,
          'company': company,
          'effective': effectiveFrom,
          'actor': actor,
        },
      );
      await _audit(
        tx,
        actor,
        company,
        'payroll.lateness_deduction_policy_configured',
        {'policy_id': id, 'effective_from': effectiveFrom},
      );
      return {
        'id': rows.single[0],
        'effective_from': rows.single[1],
        'basis': rows.single[2],
        'created_at': rows.single[3],
      };
    },
  );

  Future<List<Map<String, dynamic>>> earlyDepartureDeductionPolicies({
    required String actor,
    required String company,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    await _requireSensitive(tx, company);
    final rows = await tx.execute(
      Sql.named('''
        SELECT id::text,effective_from::text,basis,created_at::text
        FROM hr.company_early_departure_deduction_policy
        WHERE company_id=CAST(@company AS uuid)
        ORDER BY effective_from DESC,id DESC LIMIT 100
      '''),
      parameters: {'company': company},
    );
    return [
      for (final row in rows)
        {
          'id': row[0],
          'effective_from': row[1],
          'basis': row[2],
          'created_at': row[3],
        },
    ];
  });

  Future<Map<String, dynamic>> configureEarlyDepartureDeductionPolicy({
    required String actor,
    required String company,
    required String operation,
    required String effectiveFrom,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    canonicalInput: jsonEncode([
      'payroll.early_departure_deduction.configure',
      effectiveFrom,
      'scheduled_minute_proration',
    ]),
    mutate: (tx) async {
      await _requireSensitive(tx, company);
      final id = _uuidV4();
      final rows = await tx.execute(
        Sql.named('''
          INSERT INTO hr.company_early_departure_deduction_policy(
            id,company_id,effective_from,created_by)
          VALUES(CAST(@id AS uuid),CAST(@company AS uuid),CAST(@effective AS date),
            CAST(@actor AS uuid))
          RETURNING id::text,effective_from::text,basis,created_at::text
        '''),
        parameters: {
          'id': id,
          'company': company,
          'effective': effectiveFrom,
          'actor': actor,
        },
      );
      await _audit(
        tx,
        actor,
        company,
        'payroll.early_departure_deduction_policy_configured',
        {'policy_id': id, 'effective_from': effectiveFrom},
      );
      return {
        'id': rows.single[0],
        'effective_from': rows.single[1],
        'basis': rows.single[2],
        'created_at': rows.single[3],
      };
    },
  );

  Future<Map<String, dynamic>> createPeriod({
    required String actor,
    required String company,
    required String operation,
    required String name,
    required String frequency,
    required String startsOn,
    required String endsOn,
    required String? salaryProrationBasis,
  }) => pool.runTx(
    (transaction) => operations.apply(
      withinTransaction: transaction,
      actor: actor,
      company: company,
      operation: operation,
      permission: 'employee.manage',
      canonicalInput: jsonEncode([
        'payroll.period.create',
        name,
        frequency,
        startsOn,
        endsOn,
        salaryProrationBasis,
      ]),
      mutate: (tx) async {
        await _requireSensitive(tx, company);
        validatePayrollPeriodDates(
          frequency: frequency,
          startsOn: startsOn,
          endsOn: endsOn,
        );
        // Lock even an empty calendar. The next statement then sees the last
        // writer's commit under READ COMMITTED.
        await tx.execute(
          Sql.named('''
            SELECT pg_advisory_xact_lock(hashtextextended(
              'payroll.period:' || CAST(@company AS uuid)::text,0))
          '''),
          parameters: {'company': company},
        );
        final overlap = await tx.execute(
          Sql.named('''
            SELECT 1 FROM hr.payroll_period
            WHERE company_id=CAST(@company AS uuid)
              AND starts_on <= CAST(@ends AS date)
              AND ends_on >= CAST(@starts AS date)
            LIMIT 1
          '''),
          parameters: {'company': company, 'starts': startsOn, 'ends': endsOn},
        );
        if (overlap.isNotEmpty) throw const OperationConflict();
        final id = _uuidV4();
        await tx.execute(
          Sql.named('''
            INSERT INTO hr.payroll_period(company_id,id,name,frequency,
              starts_on,ends_on,salary_proration_basis,created_by)
            VALUES(CAST(@company AS uuid),CAST(@id AS uuid),@name,@frequency,
              CAST(@starts AS date),CAST(@ends AS date),@basis,CAST(@actor AS uuid))
          '''),
          parameters: {
            'company': company,
            'id': id,
            'name': name,
            'frequency': frequency,
            'starts': startsOn,
            'ends': endsOn,
            'basis': salaryProrationBasis,
            'actor': actor,
          },
        );
        await _audit(tx, actor, company, 'payroll.period_created', {
          'period_id': id,
          'frequency': frequency,
          'starts_on': startsOn,
          'ends_on': endsOn,
          'salary_proration_basis': salaryProrationBasis,
        });
        return {
          'id': id,
          'name': name,
          'frequency': frequency,
          'starts_on': startsOn,
          'ends_on': endsOn,
          'salary_proration_basis': salaryProrationBasis,
        };
      },
    ),
    settings: TransactionSettings(isolationLevel: IsolationLevel.readCommitted),
  );

  Future<List<Map<String, dynamic>>> runs({
    required String actor,
    required String company,
    required String period,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    await _requireSensitive(tx, company);
    final rows = await tx.execute(
      Sql.named('''
        SELECT r.id::text,r.period_id::text,r.run_number,r.status,
          r.created_at::text,r.corrects_run_id::text,r.retry_of_run_id::text,
          parent.run_number,retry.run_number
        FROM hr.payroll_run r
        LEFT JOIN hr.payroll_run parent
          ON parent.company_id=r.company_id AND parent.id=r.retry_of_run_id
        LEFT JOIN hr.payroll_run retry
          ON retry.company_id=r.company_id AND retry.retry_of_run_id=r.id
        WHERE r.company_id=CAST(@company AS uuid)
          AND r.period_id=CAST(@period AS uuid)
        ORDER BY r.run_number DESC LIMIT 100
      '''),
      parameters: {'company': company, 'period': period},
    );
    return [
      for (final row in rows)
        {
          'id': row[0],
          'period_id': row[1],
          'run_number': row[2],
          'status': row[3],
          'created_at': row[4],
          'corrects_run_id': row[5],
          'retry_of_run_id': row[6],
          'retry_of_run_number': row[7],
          'retried_by_run_number': row[8],
        },
    ];
  });

  Future<Map<String, dynamic>> createDraftRun({
    required String actor,
    required String company,
    required String period,
    required String operation,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    canonicalInput: jsonEncode(['payroll.run.draft', period]),
    mutate: (tx) async {
      await _requireSensitive(tx, company);
      await tx.execute(
        Sql.named(
          "SELECT pg_advisory_xact_lock(hashtextextended(@company || ':' || @period,0))",
        ),
        parameters: {'company': company, 'period': period},
      );
      final finalizedRuns = await tx.execute(
        Sql.named('''
          SELECT EXISTS(
            SELECT 1 FROM hr.payroll_run
            WHERE company_id=CAST(@company AS uuid)
              AND period_id=CAST(@period AS uuid)
              AND status IN ('locked','paid','accounting_exported')
          )
        '''),
        parameters: {'company': company, 'period': period},
      );
      if (finalizedRuns.single[0] == true) {
        throw const OperationConflict();
      }
      final periodRows = await tx.execute(
        Sql.named('''
          SELECT id FROM hr.payroll_period
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@period AS uuid)
        '''),
        parameters: {'company': company, 'period': period},
      );
      if (periodRows.isEmpty) throw const OperationConflict();
      final numbers = await tx.execute(
        Sql.named('''
          SELECT COALESCE(max(run_number),0)::int
          FROM hr.payroll_run
          WHERE company_id=CAST(@company AS uuid)
            AND period_id=CAST(@period AS uuid)
        '''),
        parameters: {'company': company, 'period': period},
      );
      final runNumber = (numbers.single[0] as int) + 1;
      final id = _uuidV4();
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.payroll_run(company_id,id,period_id,run_number,
            status,created_by)
          VALUES(CAST(@company AS uuid),CAST(@id AS uuid),
            CAST(@period AS uuid),@run_number,'draft',CAST(@actor AS uuid))
        '''),
        parameters: {
          'company': company,
          'id': id,
          'period': period,
          'run_number': runNumber,
          'actor': actor,
        },
      );
      await _audit(tx, actor, company, 'payroll.draft_run_created', {
        'period_id': period,
        'run_id': id,
        'run_number': runNumber,
      });
      return {
        'id': id,
        'period_id': period,
        'run_number': runNumber,
        'status': 'draft',
      };
    },
  );

  Future<Map<String, dynamic>> createValidationRetry({
    required String actor,
    required String company,
    required String period,
    required String run,
    required String operation,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    canonicalInput: jsonEncode(['payroll.run.validation_retry', period, run]),
    mutate: (tx) async {
      await _requireSensitive(tx, company);
      await tx.execute(
        Sql.named(
          "SELECT pg_advisory_xact_lock(hashtextextended(@company || ':' || @period,0))",
        ),
        parameters: {'company': company, 'period': period},
      );
      final source = await tx.execute(
        Sql.named('''
          SELECT status FROM hr.payroll_run
          WHERE company_id=CAST(@company AS uuid)
            AND period_id=CAST(@period AS uuid) AND id=CAST(@run AS uuid)
          FOR UPDATE
        '''),
        parameters: {'company': company, 'period': period, 'run': run},
      );
      if (source.isEmpty || source.single[0] != 'validation') {
        throw const OperationConflict();
      }
      final priorRetry = await tx.execute(
        Sql.named('''
          SELECT id FROM hr.payroll_run
          WHERE company_id=CAST(@company AS uuid)
            AND retry_of_run_id=CAST(@run AS uuid)
        '''),
        parameters: {'company': company, 'run': run},
      );
      if (priorRetry.isNotEmpty) throw const OperationConflict();
      final numbers = await tx.execute(
        Sql.named('''
          SELECT COALESCE(max(run_number),0)::int+1
          FROM hr.payroll_run
          WHERE company_id=CAST(@company AS uuid)
            AND period_id=CAST(@period AS uuid)
        '''),
        parameters: {'company': company, 'period': period},
      );
      final id = _uuidV4();
      final number = numbers.single[0] as int;
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.payroll_run(company_id,id,period_id,run_number,
            status,created_by,retry_of_run_id)
          VALUES(CAST(@company AS uuid),CAST(@id AS uuid),
            CAST(@period AS uuid),@number,'draft',CAST(@actor AS uuid),
            CAST(@source AS uuid))
        '''),
        parameters: {
          'company': company,
          'id': id,
          'period': period,
          'number': number,
          'actor': actor,
          'source': run,
        },
      );
      await _audit(tx, actor, company, 'payroll.validation_retry_created', {
        'period_id': period,
        'source_run_id': run,
        'run_id': id,
        'run_number': number,
      });
      return {
        'id': id,
        'period_id': period,
        'run_number': number,
        'status': 'draft',
        'retry_of_run_id': run,
      };
    },
  );

  Future<Map<String, dynamic>> importAttendance({
    required String actor,
    required String company,
    required String period,
    required String run,
    required String operation,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    canonicalInput: jsonEncode(['payroll.run.attendance_import', period, run]),
    mutate: (tx) async {
      await _requireSensitive(tx, company);
      final runRows = await tx.execute(
        Sql.named('''
          SELECT r.status,p.starts_on::text,p.ends_on::text
          FROM hr.payroll_run r JOIN hr.payroll_period p
            ON p.company_id=r.company_id AND p.id=r.period_id
          WHERE r.company_id=CAST(@company AS uuid)
            AND r.period_id=CAST(@period AS uuid) AND r.id=CAST(@run AS uuid)
          FOR UPDATE OF r
        '''),
        parameters: {'company': company, 'period': period, 'run': run},
      );
      if (runRows.isEmpty || runRows.single[0] != 'draft') {
        throw const OperationConflict();
      }
      final from = runRows.single[1] as String;
      final to = runRows.single[2] as String;
      final imported = await attendance.payrollImportSummaries(
        transaction: tx,
        actor: actor,
        company: company,
        from: from,
        to: to,
      );
      final employees = imported['employees'] as List<Map<String, dynamic>>;
      for (final employee in employees) {
        await tx.execute(
          Sql.named('''
            INSERT INTO hr.payroll_run_attendance(company_id,run_id,
              attendance_period_id,employee_id,employee_no_snapshot,totals,
              imported_by,operation_id)
            VALUES(CAST(@company AS uuid),CAST(@run AS uuid),
              CAST(@attendance_period AS uuid),CAST(@employee AS uuid),@number,
              CAST(@totals AS jsonb),CAST(@actor AS uuid),CAST(@operation AS uuid))
          '''),
          parameters: {
            'company': company,
            'run': run,
            'attendance_period': imported['attendance_period_id'],
            'employee': employee['employee_id'],
            'number': employee['employee_no'],
            'totals': jsonEncode(employee['totals']),
            'actor': actor,
            'operation': operation,
          },
        );
      }
      final transitionNo = await _insertTransition(
        tx,
        company: company,
        run: run,
        from: 'draft',
        to: 'attendance_import',
        actor: actor,
        operation: operation,
      );
      await tx.execute(
        Sql.named('''
          UPDATE hr.payroll_run SET status='attendance_import'
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@run AS uuid)
        '''),
        parameters: {'company': company, 'run': run},
      );
      await _audit(tx, actor, company, 'payroll.attendance_imported', {
        'period_id': period,
        'run_id': run,
        'attendance_period_id': imported['attendance_period_id'],
        'employee_count': employees.length,
      });
      return {
        'run_id': run,
        'status': 'attendance_import',
        'attendance_period_id': imported['attendance_period_id'],
        'employee_count': employees.length,
        'transition_no': transitionNo,
      };
    },
  );

  Future<Map<String, dynamic>> importCommissions({
    required String actor,
    required String company,
    required String period,
    required String run,
    required List<Map<String, String>> commissions,
    required String operation,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    canonicalInput: jsonEncode([
      'payroll.run.commission_import',
      period,
      run,
      commissions,
    ]),
    mutate: (tx) async {
      await _requireSensitive(tx, company);
      final runRows = await tx.execute(
        Sql.named('''
          SELECT status FROM hr.payroll_run
          WHERE company_id=CAST(@company AS uuid)
            AND period_id=CAST(@period AS uuid) AND id=CAST(@run AS uuid)
          FOR UPDATE
        '''),
        parameters: {'company': company, 'period': period, 'run': run},
      );
      if (runRows.isEmpty || runRows.single[0] != 'attendance_import') {
        throw const OperationConflict();
      }
      for (final commission in commissions) {
        await tx.execute(
          Sql.named('''
            INSERT INTO hr.payroll_run_commission(company_id,run_id,employee_id,
              currency,amount_minor,external_reference,entered_by,operation_id)
            VALUES(CAST(@company AS uuid),CAST(@run AS uuid),
              CAST(@employee AS uuid),@currency,CAST(@amount AS bigint),
              @reference,CAST(@actor AS uuid),CAST(@operation AS uuid))
          '''),
          parameters: {
            'company': company,
            'run': run,
            'employee': commission['employee_id'],
            'currency': commission['currency'],
            'amount': commission['amount_minor'],
            'reference': commission['external_reference'],
            'actor': actor,
            'operation': operation,
          },
        );
      }
      await _audit(tx, actor, company, 'payroll.commissions_imported', {
        'period_id': period,
        'run_id': run,
        'count': commissions.length,
      });
      return {
        'run_id': run,
        'count': commissions.length,
        'status': 'attendance_import',
      };
    },
  );

  Future<Map<String, dynamic>> importBonuses({
    required String actor,
    required String company,
    required String period,
    required String run,
    required List<Map<String, String>> bonuses,
    required String operation,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    canonicalInput: jsonEncode([
      'payroll.run.bonus_import',
      period,
      run,
      bonuses,
    ]),
    mutate: (tx) async {
      await _requireSensitive(tx, company);
      final runRows = await tx.execute(
        Sql.named('''
          SELECT status FROM hr.payroll_run
          WHERE company_id=CAST(@company AS uuid)
            AND period_id=CAST(@period AS uuid) AND id=CAST(@run AS uuid)
          FOR UPDATE
        '''),
        parameters: {'company': company, 'period': period, 'run': run},
      );
      if (runRows.isEmpty || runRows.single[0] != 'attendance_import') {
        throw const OperationConflict();
      }
      for (final bonus in bonuses) {
        await tx.execute(
          Sql.named('''
            INSERT INTO hr.payroll_run_bonus(company_id,run_id,employee_id,
              currency,amount_minor,reason,entered_by,operation_id)
            VALUES(CAST(@company AS uuid),CAST(@run AS uuid),
              CAST(@employee AS uuid),@currency,CAST(@amount AS bigint),
              @reason,CAST(@actor AS uuid),CAST(@operation AS uuid))
          '''),
          parameters: {
            'company': company,
            'run': run,
            'employee': bonus['employee_id'],
            'currency': bonus['currency'],
            'amount': bonus['amount_minor'],
            'reason': bonus['reason'],
            'actor': actor,
            'operation': operation,
          },
        );
      }
      await _audit(tx, actor, company, 'payroll.bonuses_imported', {
        'period_id': period,
        'run_id': run,
        'count': bonuses.length,
      });
      return {
        'run_id': run,
        'count': bonuses.length,
        'status': 'attendance_import',
      };
    },
  );

  Future<Map<String, dynamic>> importIncentives({
    required String actor,
    required String company,
    required String period,
    required String run,
    required List<Map<String, String>> incentives,
    required String operation,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    canonicalInput: jsonEncode([
      'payroll.run.incentive_import',
      period,
      run,
      incentives,
    ]),
    mutate: (tx) async {
      await _requireSensitive(tx, company);
      final runRows = await tx.execute(
        Sql.named('''
          SELECT status FROM hr.payroll_run
          WHERE company_id=CAST(@company AS uuid)
            AND period_id=CAST(@period AS uuid) AND id=CAST(@run AS uuid)
          FOR UPDATE
        '''),
        parameters: {'company': company, 'period': period, 'run': run},
      );
      if (runRows.isEmpty || runRows.single[0] != 'attendance_import') {
        throw const OperationConflict();
      }
      for (final incentive in incentives) {
        await tx.execute(
          Sql.named('''
            INSERT INTO hr.payroll_run_incentive(company_id,run_id,employee_id,
              currency,amount_minor,reason,entered_by,operation_id)
            VALUES(CAST(@company AS uuid),CAST(@run AS uuid),
              CAST(@employee AS uuid),@currency,CAST(@amount AS bigint),
              @reason,CAST(@actor AS uuid),CAST(@operation AS uuid))
          '''),
          parameters: {
            'company': company,
            'run': run,
            'employee': incentive['employee_id'],
            'currency': incentive['currency'],
            'amount': incentive['amount_minor'],
            'reason': incentive['reason'],
            'actor': actor,
            'operation': operation,
          },
        );
      }
      await _audit(tx, actor, company, 'payroll.incentives_imported', {
        'period_id': period,
        'run_id': run,
        'count': incentives.length,
      });
      return {
        'run_id': run,
        'count': incentives.length,
        'status': 'attendance_import',
      };
    },
  );

  Future<Map<String, dynamic>> importCustomEarnings({
    required String actor,
    required String company,
    required String period,
    required String run,
    required List<Map<String, String>> earnings,
    required String operation,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    canonicalInput: jsonEncode([
      'payroll.run.custom_earning_import',
      period,
      run,
      earnings,
    ]),
    mutate: (tx) async {
      await _requireSensitive(tx, company);
      final runRows = await tx.execute(
        Sql.named('''
          SELECT status FROM hr.payroll_run
          WHERE company_id=CAST(@company AS uuid)
            AND period_id=CAST(@period AS uuid) AND id=CAST(@run AS uuid)
          FOR UPDATE
        '''),
        parameters: {'company': company, 'period': period, 'run': run},
      );
      if (runRows.isEmpty || runRows.single[0] != 'attendance_import') {
        throw const OperationConflict();
      }
      for (final earning in earnings) {
        await tx.execute(
          Sql.named('''
            INSERT INTO hr.payroll_run_custom_earning(company_id,run_id,employee_id,
              earning_name,currency,amount_minor,reason,entered_by,operation_id)
            VALUES(CAST(@company AS uuid),CAST(@run AS uuid),
              CAST(@employee AS uuid),@name,@currency,CAST(@amount AS bigint),
              @reason,CAST(@actor AS uuid),CAST(@operation AS uuid))
          '''),
          parameters: {
            'company': company,
            'run': run,
            'employee': earning['employee_id'],
            'name': earning['earning_name'],
            'currency': earning['currency'],
            'amount': earning['amount_minor'],
            'reason': earning['reason'],
            'actor': actor,
            'operation': operation,
          },
        );
      }
      await _audit(tx, actor, company, 'payroll.custom_earnings_imported', {
        'period_id': period,
        'run_id': run,
        'count': earnings.length,
      });
      return {
        'run_id': run,
        'count': earnings.length,
        'status': 'attendance_import',
      };
    },
  );

  Future<Map<String, dynamic>> importApprovedLegalDeductions({
    required String actor,
    required String company,
    required String period,
    required String run,
    required List<Map<String, String>> deductions,
    required String operation,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    canonicalInput: jsonEncode([
      'payroll.run.approved_legal_deduction_import',
      period,
      run,
      deductions,
    ]),
    mutate: (tx) async {
      await _requireSensitive(tx, company);
      final runRows = await tx.execute(
        Sql.named('''
          SELECT status FROM hr.payroll_run
          WHERE company_id=CAST(@company AS uuid)
            AND period_id=CAST(@period AS uuid) AND id=CAST(@run AS uuid)
          FOR UPDATE
        '''),
        parameters: {'company': company, 'period': period, 'run': run},
      );
      if (runRows.isEmpty || runRows.single[0] != 'attendance_import') {
        throw const OperationConflict();
      }
      for (final deduction in deductions) {
        final id = _uuidV4();
        final cipherContext = 'payroll-legal-deduction:$run:$id';
        final reason = await cipher.encrypt(
          {'value': deduction['reason']},
          company: company,
          employee: cipherContext,
        );
        final legalBasis = await cipher.encrypt(
          {'value': deduction['legal_basis']},
          company: company,
          employee: cipherContext,
        );
        final approvalReference = await cipher.encrypt(
          {'value': deduction['approval_reference']},
          company: company,
          employee: cipherContext,
        );
        await tx.execute(
          Sql.named('''
            INSERT INTO hr.payroll_run_approved_legal_deduction(
              company_id,id,run_id,employee_id,deduction_name,currency,
              amount_minor,reason_ciphertext,legal_basis_ciphertext,
              approval_reference_ciphertext,legal_source_url,legal_reviewed_on,
              entered_by,operation_id)
            VALUES(CAST(@company AS uuid),CAST(@id AS uuid),CAST(@run AS uuid),
              CAST(@employee AS uuid),@name,@currency,CAST(@amount AS bigint),
              @reason,@basis,@approval,@url,CAST(@reviewed AS date),
              CAST(@actor AS uuid),CAST(@operation AS uuid))
          '''),
          parameters: {
            'company': company,
            'id': id,
            'run': run,
            'employee': deduction['employee_id'],
            'name': deduction['deduction_name'],
            'currency': deduction['currency'],
            'amount': deduction['amount_minor'],
            'reason': reason,
            'basis': legalBasis,
            'approval': approvalReference,
            'url': deduction['legal_source_url'],
            'reviewed': deduction['legal_reviewed_on'],
            'actor': actor,
            'operation': operation,
          },
        );
      }
      await _audit(
        tx,
        actor,
        company,
        'payroll.approved_legal_deductions_imported',
        {'period_id': period, 'run_id': run, 'count': deductions.length},
      );
      return {
        'run_id': run,
        'count': deductions.length,
        'status': 'attendance_import',
      };
    },
  );

  Future<Map<String, dynamic>> importCustomDeductions({
    required String actor,
    required String company,
    required String period,
    required String run,
    required List<Map<String, String>> deductions,
    required String operation,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    canonicalInput: jsonEncode([
      'payroll.run.custom_deduction_import',
      period,
      run,
      deductions,
    ]),
    mutate: (tx) async {
      await _requireSensitive(tx, company);
      final runRows = await tx.execute(
        Sql.named('''
          SELECT status FROM hr.payroll_run
          WHERE company_id=CAST(@company AS uuid)
            AND period_id=CAST(@period AS uuid) AND id=CAST(@run AS uuid)
          FOR UPDATE
        '''),
        parameters: {'company': company, 'period': period, 'run': run},
      );
      if (runRows.isEmpty || runRows.single[0] != 'attendance_import') {
        throw const OperationConflict();
      }
      for (final deduction in deductions) {
        final id = _uuidV4();
        final cipherContext = 'payroll-custom-deduction:$run:$id';
        final reason = await cipher.encrypt(
          {'value': deduction['reason']},
          company: company,
          employee: cipherContext,
        );
        final approvalReference = await cipher.encrypt(
          {'value': deduction['approval_reference']},
          company: company,
          employee: cipherContext,
        );
        await tx.execute(
          Sql.named('''
            INSERT INTO hr.payroll_run_custom_deduction(
              company_id,id,run_id,employee_id,deduction_name,currency,
              amount_minor,reason_ciphertext,approval_reference_ciphertext,
              entered_by,operation_id)
            VALUES(CAST(@company AS uuid),CAST(@id AS uuid),CAST(@run AS uuid),
              CAST(@employee AS uuid),@name,@currency,CAST(@amount AS bigint),
              @reason,@approval,CAST(@actor AS uuid),CAST(@operation AS uuid))
          '''),
          parameters: {
            'company': company,
            'id': id,
            'run': run,
            'employee': deduction['employee_id'],
            'name': deduction['deduction_name'],
            'currency': deduction['currency'],
            'amount': deduction['amount_minor'],
            'reason': reason,
            'approval': approvalReference,
            'actor': actor,
            'operation': operation,
          },
        );
      }
      await _audit(tx, actor, company, 'payroll.custom_deductions_imported', {
        'period_id': period,
        'run_id': run,
        'count': deductions.length,
      });
      return {
        'run_id': run,
        'count': deductions.length,
        'status': 'attendance_import',
      };
    },
  );

  Future<Map<String, dynamic>> requestCorrection({
    required String actor,
    required String company,
    required String period,
    required String run,
    required String reason,
    required String operation,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    canonicalInput: jsonEncode([
      'payroll.run.correction.request',
      period,
      run,
      cipher.fingerprint(reason.trim()),
    ]),
    mutate: (tx) async {
      await _requireSensitive(tx, company);
      final source = await tx.execute(
        Sql.named('''
          SELECT status FROM hr.payroll_run
          WHERE company_id=CAST(@company AS uuid)
            AND period_id=CAST(@period AS uuid) AND id=CAST(@run AS uuid)
          FOR UPDATE
        '''),
        parameters: {'company': company, 'period': period, 'run': run},
      );
      if (source.isEmpty || source.single[0] != 'locked') {
        throw const OperationConflict();
      }
      if (reason.trim().isEmpty || reason.trim().length > 2000) {
        throw const FormatException('A correction reason is required');
      }
      final id = _uuidV4();
      final encryptedReason = await cipher.encrypt(
        {'reason': reason.trim()},
        company: company,
        employee: 'payroll-correction:$run:$id',
      );
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.payroll_run_correction(company_id,id,run_id,
            reason_ciphertext,requested_by,request_operation)
          VALUES(CAST(@company AS uuid),CAST(@id AS uuid),CAST(@run AS uuid),
            @reason,CAST(@actor AS uuid),CAST(@operation AS uuid))
        '''),
        parameters: {
          'company': company,
          'id': id,
          'run': run,
          'reason': encryptedReason,
          'actor': actor,
          'operation': operation,
        },
      );
      await _audit(tx, actor, company, 'payroll.correction_requested', {
        'period_id': period,
        'run_id': run,
        'correction_id': id,
      });
      return {'id': id, 'run_id': run, 'status': 'pending'};
    },
  );

  Future<Map<String, dynamic>> decideCorrection({
    required String actor,
    required String company,
    required String period,
    required String run,
    required String correction,
    required String decision,
    required String operation,
  }) {
    if (!{'approved', 'rejected'}.contains(decision)) {
      throw const FormatException('Invalid correction decision');
    }
    return operations.apply(
      actor: actor,
      company: company,
      operation: operation,
      permission: 'employee.manage',
      canonicalInput: jsonEncode([
        'payroll.run.correction.decision',
        period,
        run,
        correction,
        decision,
      ]),
      mutate: (tx) async {
        await _requireSensitive(tx, company);
        final request = await tx.execute(
          Sql.named('''
            SELECT c.status,c.requested_by::text,r.status,r.period_id::text
            FROM hr.payroll_run_correction c
            JOIN hr.payroll_run r
              ON r.company_id=c.company_id AND r.id=c.run_id
            WHERE c.company_id=CAST(@company AS uuid)
              AND c.id=CAST(@correction AS uuid)
              AND c.run_id=CAST(@run AS uuid)
              AND r.period_id=CAST(@period AS uuid)
            FOR UPDATE OF c,r
          '''),
          parameters: {
            'company': company,
            'period': period,
            'run': run,
            'correction': correction,
          },
        );
        if (request.isEmpty ||
            request.single[0] != 'pending' ||
            request.single[2] != 'locked' ||
            request.single[1] == actor) {
          throw const OperationConflict();
        }
        String? correctiveRun;
        if (decision == 'approved') {
          await tx.execute(
            Sql.named(
              "SELECT pg_advisory_xact_lock(hashtextextended(@company || ':' || @period,0))",
            ),
            parameters: {'company': company, 'period': period},
          );
          final numbers = await tx.execute(
            Sql.named('''
              SELECT COALESCE(max(run_number),0)::int+1
              FROM hr.payroll_run
              WHERE company_id=CAST(@company AS uuid)
                AND period_id=CAST(@period AS uuid)
            '''),
            parameters: {'company': company, 'period': period},
          );
          correctiveRun = _uuidV4();
          await tx.execute(
            Sql.named('''
              INSERT INTO hr.payroll_run(company_id,id,period_id,run_number,
                status,created_by,corrects_run_id)
              VALUES(CAST(@company AS uuid),CAST(@id AS uuid),
                CAST(@period AS uuid),@number,'draft',CAST(@actor AS uuid),
                CAST(@source AS uuid))
            '''),
            parameters: {
              'company': company,
              'id': correctiveRun,
              'period': period,
              'number': numbers.single[0],
              'actor': actor,
              'source': run,
            },
          );
        }
        await tx.execute(
          Sql.named('''
            UPDATE hr.payroll_run_correction
            SET status=@decision,decided_by=CAST(@actor AS uuid),
              decision_operation=CAST(@operation AS uuid),decided_at=now(),
              corrective_run_id=CAST(@corrective_run AS uuid)
            WHERE company_id=CAST(@company AS uuid)
              AND id=CAST(@correction AS uuid)
          '''),
          parameters: {
            'company': company,
            'correction': correction,
            'decision': decision,
            'actor': actor,
            'operation': operation,
            'corrective_run': correctiveRun,
          },
        );
        await _audit(tx, actor, company, 'payroll.correction_$decision', {
          'period_id': period,
          'run_id': run,
          'correction_id': correction,
          'corrective_run_id': correctiveRun,
        });
        return {
          'id': correction,
          'run_id': run,
          'status': decision,
          'corrective_run_id': correctiveRun,
        };
      },
    );
  }

  Future<Map<String, dynamic>> recordPayment({
    required String actor,
    required String company,
    required String period,
    required String run,
    required String operation,
    required List<Map<String, Object?>> payments,
  }) {
    final normalized = [...payments]
      ..sort((a, b) => '${a['currency']}'.compareTo('${b['currency']}'));
    return operations.apply(
      actor: actor,
      company: company,
      operation: operation,
      permission: 'employee.manage',
      canonicalInput: jsonEncode([
        'payroll.run.payment',
        period,
        run,
        [
          for (final payment in normalized)
            [
              payment['currency'],
              payment['amount_minor'],
              payment['method'],
              payment['paid_on'],
              cipher.fingerprint('${payment['reference']}'),
            ],
        ],
      ]),
      mutate: (tx) async {
        await _requireSensitive(tx, company);
        final runRows = await tx.execute(
          Sql.named('''
            SELECT status FROM hr.payroll_run
            WHERE company_id=CAST(@company AS uuid)
              AND period_id=CAST(@period AS uuid) AND id=CAST(@run AS uuid)
            FOR UPDATE
          '''),
          parameters: {'company': company, 'period': period, 'run': run},
        );
        if (runRows.isEmpty || runRows.single[0] != 'locked') {
          throw const OperationConflict();
        }
        final activeCorrections = await tx.execute(
          Sql.named('''
            SELECT EXISTS(
              SELECT 1 FROM hr.payroll_run_correction
              WHERE company_id=CAST(@company AS uuid)
                AND run_id=CAST(@run AS uuid)
                AND status IN ('pending','approved'))
          '''),
          parameters: {'company': company, 'run': run},
        );
        if (activeCorrections.single[0] == true) {
          throw const OperationConflict();
        }
        if (payments.isEmpty || payments.length > 10) {
          throw const FormatException('Invalid payroll payment entries');
        }
        final lineRows = await tx.execute(
          Sql.named('''
            SELECT currency,
              sum(CASE WHEN kind='earning' THEN amount_minor
                ELSE -amount_minor END)::text
            FROM hr.payroll_run_line
            WHERE company_id=CAST(@company AS uuid)
              AND run_id=CAST(@run AS uuid)
            GROUP BY currency ORDER BY currency
          '''),
          parameters: {'company': company, 'run': run},
        );
        if (lineRows.isEmpty) {
          throw const OperationConflict();
        }
        final expected = {
          for (final row in lineRows)
            row[0] as String: BigInt.parse(row[1] as String),
        };
        final settledRows = await tx.execute(
          Sql.named('''
            SELECT currency,sum(amount_minor)::text
            FROM hr.payroll_run_payment
            WHERE company_id=CAST(@company AS uuid)
              AND run_id=CAST(@run AS uuid)
            GROUP BY currency
          '''),
          parameters: {'company': company, 'run': run},
        );
        final settled = {
          for (final row in settledRows)
            row[0] as String: BigInt.parse(row[1] as String),
        };
        final voucherRows = await tx.execute(
          Sql.named('''
            SELECT COALESCE(max(voucher_no),0)+1
            FROM hr.payroll_run_payment
            WHERE company_id=CAST(@company AS uuid)
              AND run_id=CAST(@run AS uuid)
          '''),
          parameters: {'company': company, 'run': run},
        );
        final voucherNo = voucherRows.single[0] as int;
        final seen = <String>{};
        final now = DateTime.now();
        final inserted = <Map<String, dynamic>>[];
        for (final payment in payments) {
          final currency = payment['currency'];
          final amount = payment['amount_minor'];
          final method = payment['method'];
          final paidOn = payment['paid_on'];
          final reference = payment['reference'];
          if (currency is! String ||
              !RegExp(r'^[A-Z]{3}$').hasMatch(currency) ||
              !seen.add(currency) ||
              amount is! int ||
              amount <= 0 ||
              method is! String ||
              !{'cash', 'bank_transfer', 'cheque', 'other'}.contains(method) ||
              paidOn is! String ||
              reference is! String ||
              reference.length > 200 ||
              reference.contains(RegExp(r'[\x00-\x1f\x7f]'))) {
            throw const FormatException('Invalid payroll payment entry');
          }
          final date = DateTime.tryParse(paidOn);
          final outstanding =
              (expected[currency] ?? BigInt.zero) -
              (settled[currency] ?? BigInt.zero);
          if (date == null ||
              date.toIso8601String().substring(0, 10) != paidOn ||
              date.isAfter(DateTime(now.year, now.month, now.day)) ||
              !expected.containsKey(currency) ||
              BigInt.from(amount) > outstanding) {
            throw const OperationConflict();
          }
          final id = _uuidV4();
          final encryptedReference = await cipher.encrypt(
            {'reference': reference},
            company: company,
            employee: 'payroll-payment:$run:$id',
          );
          await tx.execute(
            Sql.named('''
              INSERT INTO hr.payroll_run_payment(company_id,id,run_id,currency,
                amount_minor,method,paid_on,reference_ciphertext,recorded_by,
                operation_id,voucher_no)
              VALUES(CAST(@company AS uuid),CAST(@id AS uuid),
                CAST(@run AS uuid),@currency,@amount,@method,CAST(@paid_on AS date),
                @reference,CAST(@actor AS uuid),CAST(@operation AS uuid),@voucher)
            '''),
            parameters: {
              'company': company,
              'id': id,
              'run': run,
              'currency': currency,
              'amount': amount,
              'method': method,
              'paid_on': paidOn,
              'reference': encryptedReference,
              'actor': actor,
              'operation': operation,
              'voucher': voucherNo,
            },
          );
          settled[currency] =
              (settled[currency] ?? BigInt.zero) + BigInt.from(amount);
          inserted.add({
            'id': id,
            'voucher_no': voucherNo,
            'currency': currency,
            'amount_minor': amount.toString(),
            'method': method,
            'paid_on': paidOn,
          });
        }
        if (expected.entries.any((entry) => entry.value <= BigInt.zero)) {
          throw const OperationConflict();
        }
        final fullySettled = expected.entries.every(
          (entry) => settled[entry.key] == entry.value,
        );
        int? transitionNo;
        if (fullySettled) {
          transitionNo = await _insertTransition(
            tx,
            company: company,
            run: run,
            from: 'locked',
            to: 'paid',
            actor: actor,
            operation: operation,
          );
          await tx.execute(
            Sql.named('''
              UPDATE hr.payroll_run SET status='paid'
              WHERE company_id=CAST(@company AS uuid) AND id=CAST(@run AS uuid)
            '''),
            parameters: {'company': company, 'run': run},
          );
        }
        await _audit(tx, actor, company, 'payroll.run_payment_recorded', {
          'period_id': period,
          'run_id': run,
          'voucher_no': voucherNo,
          'payment_ids': [for (final payment in inserted) payment['id']],
          'status': fullySettled ? 'paid' : 'partially_paid',
        });
        return {
          'run_id': run,
          'status': fullySettled ? 'paid' : 'partially_paid',
          'voucher_no': voucherNo,
          'payments': inserted,
          'paid_minor': {
            for (final entry in settled.entries)
              entry.key: entry.value.toString(),
          },
          'outstanding_minor': {
            for (final entry in expected.entries)
              entry.key: (entry.value - (settled[entry.key] ?? BigInt.zero))
                  .toString(),
          },
          'transition_no': transitionNo,
        };
      },
    );
  }

  Future<Map<String, dynamic>> exportAccounting({
    required String actor,
    required String company,
    required String period,
    required String run,
    required String operation,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    canonicalInput: jsonEncode(['payroll.run.accounting_export', period, run]),
    mutate: (tx) async {
      await _requireSensitive(tx, company);
      final runRows = await tx.execute(
        Sql.named('''
          SELECT r.status,r.run_number,p.starts_on::text,p.ends_on::text
          FROM hr.payroll_run r JOIN hr.payroll_period p
            ON p.company_id=r.company_id AND p.id=r.period_id
          WHERE r.company_id=CAST(@company AS uuid)
            AND r.period_id=CAST(@period AS uuid) AND r.id=CAST(@run AS uuid)
          FOR UPDATE OF r
        '''),
        parameters: {'company': company, 'period': period, 'run': run},
      );
      if (runRows.isEmpty) throw const OperationConflict();

      final existing = await tx.execute(
        Sql.named('''
          SELECT id::text,file_name,sha256,row_count
          FROM hr.payroll_accounting_export
          WHERE company_id=CAST(@company AS uuid) AND run_id=CAST(@run AS uuid)
        '''),
        parameters: {'company': company, 'run': run},
      );
      if (existing.isNotEmpty) {
        final row = existing.single;
        return {
          'id': row[0],
          'file_name': row[1],
          'sha256': (row[2] as String).trim(),
          'row_count': row[3],
          'status': 'accounting_exported',
        };
      }
      if (runRows.single[0] != 'paid') throw const OperationConflict();

      final lines = await tx.execute(
        Sql.named('''
          SELECT e.employee_no,l.line_no,l.code,l.kind,l.currency,
            l.amount_minor::text,l.source_kind,l.source_id::text
          FROM hr.payroll_run_line l JOIN hr.employee e
            ON e.company_id=l.company_id AND e.id=l.employee_id
          WHERE l.company_id=CAST(@company AS uuid) AND l.run_id=CAST(@run AS uuid)
          ORDER BY e.employee_no,l.line_no
        '''),
        parameters: {'company': company, 'run': run},
      );
      if (lines.isEmpty) throw const OperationConflict();

      final runNumber = runRows.single[1] as int;
      final startsOn = runRows.single[2] as String;
      final endsOn = runRows.single[3] as String;
      final csv = StringBuffer()
        ..writeln(
          'run_number,period_start,period_end,employee_number,line_number,'
          'code,line_kind,currency,amount_minor,source_kind,source_id',
        );
      for (final line in lines) {
        final cells = [
          runNumber.toString(),
          startsOn,
          endsOn,
          line[0] as String,
          (line[1] as int).toString(),
          line[2] as String,
          line[3] as String,
          line[4] as String,
          line[5] as String,
          line[6] as String,
          line[7] as String,
        ];
        csv.writeln(cells.map(_accountingCsvCell).join(','));
      }
      final csvBytes = <int>[0xef, 0xbb, 0xbf, ...utf8.encode(csv.toString())];
      if (csvBytes.length > 10 * 1024 * 1024) {
        throw const FormatException(
          'Accounting export exceeds the 10 MB limit',
        );
      }
      final fileName = 'payroll_${startsOn}_run_${runNumber}_accounting.csv';
      final exportId = _uuidV4();
      final contentBase64 = base64Encode(csvBytes);
      final digest = sha256.convert(csvBytes).toString();
      final encrypted = await cipher.encrypt(
        {'content_base64': contentBase64},
        company: company,
        employee: 'payroll-accounting-export:$run:$exportId',
      );
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.payroll_accounting_export(company_id,id,run_id,
            created_by,operation_id,file_name,sha256,row_count,content_ciphertext)
          VALUES(CAST(@company AS uuid),CAST(@id AS uuid),CAST(@run AS uuid),
            CAST(@actor AS uuid),CAST(@operation AS uuid),@file_name,@sha256,
            @row_count,@content)
        '''),
        parameters: {
          'company': company,
          'id': exportId,
          'run': run,
          'actor': actor,
          'operation': operation,
          'file_name': fileName,
          'sha256': digest,
          'row_count': lines.length,
          'content': encrypted,
        },
      );
      final transitionNo = await _insertTransition(
        tx,
        company: company,
        run: run,
        from: 'paid',
        to: 'accounting_exported',
        actor: actor,
        operation: operation,
      );
      await tx.execute(
        Sql.named('''
          UPDATE hr.payroll_run SET status='accounting_exported'
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@run AS uuid)
        '''),
        parameters: {'company': company, 'run': run},
      );
      await _audit(tx, actor, company, 'payroll.accounting_exported', {
        'period_id': period,
        'run_id': run,
        'export_id': exportId,
        'sha256': digest,
        'row_count': lines.length,
      });
      return {
        'id': exportId,
        'file_name': fileName,
        'sha256': digest,
        'row_count': lines.length,
        'status': 'accounting_exported',
        'transition_no': transitionNo,
      };
    },
  );

  Future<Map<String, dynamic>> downloadAccountingExport({
    required String actor,
    required String company,
    required String run,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    await _requireSensitive(tx, company);
    final rows = await tx.execute(
      Sql.named('''
        SELECT id::text,file_name,sha256,row_count,content_ciphertext
        FROM hr.payroll_accounting_export
        WHERE company_id=CAST(@company AS uuid) AND run_id=CAST(@run AS uuid)
      '''),
      parameters: {'company': company, 'run': run},
    );
    if (rows.isEmpty) throw const OperationConflict();
    final row = rows.single;
    final id = row[0] as String;
    final saved = await cipher.decrypt(
      row[4] as List<int>,
      company: company,
      employee: 'payroll-accounting-export:$run:$id',
    );
    return {
      'id': id,
      'file_name': row[1],
      'sha256': (row[2] as String).trim(),
      'row_count': row[3],
      'content_base64': saved['content_base64'],
      'status': 'accounting_exported',
    };
  });

  String _accountingCsvCell(String value) {
    var safe = value;
    if (RegExp(r'^[=+@\-\t\r]').hasMatch(safe)) safe = "'$safe";
    return '"${safe.replaceAll('"', '""')}"';
  }

  Future<Map<String, dynamic>> calculateDraftRun({
    required String actor,
    required String company,
    required String period,
    required String run,
    required String operation,
    List<String>? employeeIds,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    canonicalInput: jsonEncode(
      employeeIds == null
          ? ['payroll.run.calculate', period, run]
          : [
              'payroll.run.recalculate_employees',
              period,
              run,
              employeeIds.toSet().toList()..sort(),
            ],
    ),
    mutate: (tx) async {
      await _requireSensitive(tx, company);
      final selectedEmployees = employeeIds == null
          ? null
          : (employeeIds.toSet().toList()..sort());
      if (selectedEmployees != null &&
          (selectedEmployees.isEmpty ||
              selectedEmployees.length > 100 ||
              selectedEmployees.length != employeeIds!.length)) {
        throw const OperationConflict();
      }
      final runRows = await tx.execute(
        Sql.named('''
          SELECT r.status,p.frequency,p.starts_on::text,p.ends_on::text,
            p.salary_proration_basis
          FROM hr.payroll_run r JOIN hr.payroll_period p
            ON p.company_id=r.company_id AND p.id=r.period_id
          WHERE r.company_id=CAST(@company AS uuid)
            AND r.period_id=CAST(@period AS uuid) AND r.id=CAST(@run AS uuid)
          FOR UPDATE OF r
        '''),
        parameters: {'company': company, 'period': period, 'run': run},
      );
      final previousStatus = runRows.isEmpty
          ? null
          : runRows.single[0] as String;
      final allowedStatus = selectedEmployees == null
          ? previousStatus == 'attendance_import'
          : {'calculation', 'validation'}.contains(previousStatus);
      if (!allowedStatus) {
        throw const OperationConflict();
      }
      if (selectedEmployees != null) {
        for (final employee in selectedEmployees) {
          final activeEmployee = await tx.execute(
            Sql.named('''
              SELECT 1 FROM hr.employee
              WHERE company_id=CAST(@company AS uuid)
                AND id=CAST(@employee AS uuid)
                AND status='active' AND archived_at IS NULL
              FOR UPDATE
            '''),
            parameters: {'company': company, 'employee': employee},
          );
          final belongsToRun = await tx.execute(
            Sql.named('''
              SELECT EXISTS(
                SELECT 1 FROM hr.payroll_run_attendance
                WHERE company_id=CAST(@company AS uuid)
                  AND run_id=CAST(@run AS uuid)
                  AND employee_id=CAST(@employee AS uuid)
              ) OR EXISTS(
                SELECT 1 FROM hr.payroll_run_line
                WHERE company_id=CAST(@company AS uuid)
                  AND run_id=CAST(@run AS uuid)
                  AND employee_id=CAST(@employee AS uuid)
              ) OR EXISTS(
                SELECT 1 FROM hr.payroll_run_issue
                WHERE company_id=CAST(@company AS uuid)
                  AND run_id=CAST(@run AS uuid)
                  AND employee_id=CAST(@employee AS uuid)
              )
            '''),
            parameters: {'company': company, 'run': run, 'employee': employee},
          );
          if (activeEmployee.isEmpty || belongsToRun.single[0] != true) {
            throw const OperationConflict();
          }
        }
        await tx.execute(
          Sql.named('''
            SELECT hr.delete_payroll_employee_calculation(
              CAST(@company AS uuid),CAST(@run AS uuid),
              CAST(@employees AS uuid[]))
          '''),
          parameters: {
            'company': company,
            'run': run,
            'employees': selectedEmployees,
          },
        );
      }
      final frequency = runRows.single[1] as String;
      final starts = DateTime.parse(runRows.single[2] as String);
      final ends = DateTime.parse(runRows.single[3] as String);
      final salaryProrationBasis = runRows.single[4] as String?;
      if (!supportsPayrollPeriod(
        frequency: frequency,
        startsOn: starts,
        endsOn: ends,
      )) {
        throw const PayrollPeriodUnsupported();
      }

      final employeeFilter = selectedEmployees == null
          ? ''
          : 'AND e.id IN (${List.generate(selectedEmployees.length, (i) => 'CAST(@selected_$i AS uuid)').join(',')})';
      final employeeParameters = <String, Object?>{'company': company};
      if (selectedEmployees != null) {
        for (var i = 0; i < selectedEmployees.length; i++) {
          employeeParameters['selected_$i'] = selectedEmployees[i];
        }
      }
      final employees = await tx.execute(
        Sql.named('''
          SELECT e.id::text,e.employee_no,e.hire_date::text,
            p.payload_ciphertext,e.branch_id::text
          FROM hr.employee e
          LEFT JOIN hr.employee_private p
            ON p.company_id=e.company_id AND p.employee_id=e.id
          WHERE e.company_id=CAST(@company AS uuid) AND e.status='active'
            AND e.archived_at IS NULL
            $employeeFilter
          ORDER BY e.employee_no,e.id
        '''),
        parameters: employeeParameters,
      );
      if (employees.isEmpty && selectedEmployees == null) {
        await _insertIssue(
          tx,
          company,
          run,
          1,
          null,
          'no_active_employees',
          {},
        );
      }
      final attendanceRows = await tx.execute(
        Sql.named('''
          SELECT employee_id::text,employee_no_snapshot,totals::text,
            attendance_period_id::text
          FROM hr.payroll_run_attendance
          WHERE company_id=CAST(@company AS uuid) AND run_id=CAST(@run AS uuid)
        '''),
        parameters: {'company': company, 'run': run},
      );
      final attendanceByEmployee = {
        for (final row in attendanceRows)
          row[0] as String: {
            'employee_no': row[1],
            'totals': jsonDecode(row[2] as String),
            'attendance_period_id': row[3],
          },
      };
      final commissionRows = await tx.execute(
        Sql.named('''
          SELECT id::text,employee_id::text,currency,amount_minor::text
          FROM hr.payroll_run_commission
          WHERE company_id=CAST(@company AS uuid) AND run_id=CAST(@run AS uuid)
          ORDER BY employee_id,created_at,id
        '''),
        parameters: {'company': company, 'run': run},
      );
      final commissionsByEmployee = <String, List<List<dynamic>>>{};
      for (final row in commissionRows) {
        (commissionsByEmployee[row[1] as String] ??= []).add(row.toList());
      }
      final calculatedEmployeeIds = [
        for (final row in employees) row[0] as String,
      ];
      final scheduleTimelines = selectedEmployees != null
          ? <String, ScheduleTimeline>{}
          : await readScheduleTimelines(
              tx,
              cipher,
              company: company,
              employees: calculatedEmployeeIds,
              from: _dateText(starts),
              to: _dateText(ends),
            );
      final scheduleHolidaysByEmployee = selectedEmployees != null
          ? <String, Map<String, Map<String, dynamic>>>{}
          : await readScheduleHolidaysByEmployee(
              tx,
              company: company,
              employees: calculatedEmployeeIds,
              from: _dateText(starts),
              to: _dateText(ends),
            );
      final inputSnapshots = selectedEmployees == null
          ? <String, Map<String, dynamic>>{}
          : await loadPayrollInputSnapshots(
              tx,
              company: company,
              run: run,
              employees: selectedEmployees,
            );
      if (selectedEmployees == null) {
        for (final employeeRow in employees) {
          final employee = employeeRow[0] as String;
          inputSnapshots[employee] = await capturePayrollInputSnapshot(
            tx,
            actor: actor,
            company: company,
            run: run,
            employeeRow: employeeRow,
            starts: starts,
            ends: ends,
            frequency: frequency,
            salaryProrationBasis: salaryProrationBasis,
            schedule: scheduleTimelines[employee],
            holidays: scheduleHolidaysByEmployee[employee] ?? const {},
          );
        }
      }
      var lineCount = 0;
      var issueCount = employees.isEmpty
          ? 1
          : selectedEmployees == null
          ? 0
          : (await tx.execute(
                  Sql.named('''
                SELECT COALESCE(max(issue_no),0)::int
                FROM hr.payroll_run_issue
                WHERE company_id=CAST(@company AS uuid)
                  AND run_id=CAST(@run AS uuid)
              '''),
                  parameters: {'company': company, 'run': run},
                )).single[0]
                as int;
      final totals = <String, Map<String, BigInt>>{};
      for (final employeeRow in employees) {
        final employee = employeeRow[0] as String;
        final frozenInputs = inputSnapshots[employee]!['inputs'] as Map<String, dynamic>;
        final scheduleHolidays = (frozenInputs['holidays_by_day'] as Map?)
                ?.map((key, value) => MapEntry(key.toString(), value as Map<String, dynamic>)) ??
            <String, Map<String, dynamic>>{};
        if (!attendanceByEmployee.containsKey(employee)) {
          await _insertIssue(
            tx,
            company,
            run,
            ++issueCount,
            employee,
            'attendance_import_employee_missing',
            {},
          );
        }
        final scheduleByDay = (frozenInputs['schedule_by_day'] as Map?)?.cast<String, dynamic>() ?? {};
        final frozenContracts = frozenInputs['contract'];
        final contracts = frozenContracts is List
            ? frozenContracts.map((frozenContract) {
                final row = frozenContract as Map<String, dynamic>;
                return <Object?>[
                  row['id'], row['starts_on'], row['ends_on'], row['status'],
                  base64Decode(row['payload_ciphertext'] as String),
                  row['approval_status'],
                ];
              }).toList()
            : selectedEmployees != null
            ? <List<Object?>>[]
            : await tx.execute(
          Sql.named('''
            SELECT c.id::text,c.starts_on::text,c.ends_on::text,c.status,
              c.payload_ciphertext,
              CASE
                WHEN c.status='signed' AND approval.id IS NULL THEN 'grandfathered'
                WHEN c.status='signed' AND approval.event_type='approved'
                  AND approval.contract_version=c.version-1 THEN 'approved'
                WHEN approval.contract_version IS DISTINCT FROM c.version THEN 'draft'
                WHEN approval.event_type='submitted' THEN 'pending'
                WHEN approval.event_type='approved' THEN 'approved'
                WHEN approval.event_type='rejected' THEN 'rejected'
                ELSE 'draft'
              END AS approval_status
            FROM hr.employee_contract c
            LEFT JOIN LATERAL (
              SELECT id,event_type,contract_version
              FROM hr.employee_contract_approval_event e
              WHERE e.company_id=c.company_id AND e.employee_id=c.employee_id
                AND e.contract_id=c.id
              ORDER BY e.id DESC LIMIT 1
            ) approval ON TRUE
            WHERE c.company_id=CAST(@company AS uuid)
              AND c.employee_id=CAST(@employee AS uuid)
              AND c.starts_on<=CAST(@ends AS date)
              AND (c.ends_on IS NULL OR c.ends_on>=CAST(@starts AS date))
            ORDER BY c.starts_on DESC,c.created_at DESC
          '''),
          parameters: {
            'company': company,
            'employee': employee,
            'starts': runRows.single[2],
            'ends': runRows.single[3],
          },
        );
        final eligible = contracts
            .where(
              (row) =>
                  row[3] == 'signed' &&
                  (row[5] == 'approved' || row[5] == 'grandfathered'),
            )
            .toList();
        if (eligible.isEmpty) {
          await _insertIssue(
            tx,
            company,
            run,
            ++issueCount,
            employee,
            'no_approved_contract',
            {},
          );
          continue;
        }
        if (eligible.length != 1) {
          await _insertIssue(
            tx,
            company,
            run,
            ++issueCount,
            employee,
            'ambiguous_contract',
            {},
          );
          continue;
        }
        final contract = eligible.single;
        final details = await cipher.decrypt(
          contract[4] as List<int>,
          company: company,
          employee: employee,
        );
        final frozenEmployee = frozenInputs['employee'] as Map<String, dynamic>;
        final hireDate = DateTime.parse(frozenEmployee['hire_date'] as String);
        final contractStart = DateTime.parse(contract[1] as String);
        final contractEnd = contract[2] == null
            ? ends
            : DateTime.parse(contract[2] as String);
        final employedStart = [
          starts,
          hireDate,
          contractStart,
        ].reduce((a, b) => a.isAfter(b) ? a : b);
        final employedEnd = [
          ends,
          contractEnd,
        ].reduce((a, b) => a.isBefore(b) ? a : b);
        if (employedStart.isAfter(employedEnd)) {
          await _insertIssue(
            tx,
            company,
            run,
            ++issueCount,
            employee,
            'employee_not_employed_in_payroll_period',
            {},
          );
          continue;
        }
        final partialEmployment =
            employedStart.isAfter(starts) || employedEnd.isBefore(ends);
        final payFrequency = details['pay_frequency'];
        int? prorationPeriodUnits;
        int? prorationEligibleUnits;
        if (partialEmployment && payFrequency == 'monthly') {
          if (salaryProrationBasis == null) {
            await _insertIssue(
              tx,
              company,
              run,
              ++issueCount,
              employee,
              'partial_period_proration_basis_required',
              {},
            );
            continue;
          }
          prorationPeriodUnits = _prorationUnits(
            basis: salaryProrationBasis,
            from: starts,
            to: ends,
            schedule: scheduleByDay,
            holidays: scheduleHolidays,
          );
          prorationEligibleUnits = _prorationUnits(
            basis: salaryProrationBasis,
            from: employedStart,
            to: employedEnd,
            schedule: scheduleByDay,
            holidays: scheduleHolidays,
          );
          if (prorationPeriodUnits == null ||
              prorationEligibleUnits == null ||
              prorationPeriodUnits <= 0 ||
              prorationEligibleUnits <= 0 ||
              prorationEligibleUnits > prorationPeriodUnits) {
            await _insertIssue(
              tx,
              company,
              run,
              ++issueCount,
              employee,
              salaryProrationBasis == 'scheduled_work_day'
                  ? 'partial_period_schedule_required'
                  : 'partial_period_proration_invalid',
              {
                'period_units': prorationPeriodUnits,
                'eligible_units': prorationEligibleUnits,
              },
            );
            continue;
          }
        } else if (partialEmployment &&
            payFrequency != 'commission' &&
            payFrequency != 'hourly' &&
            payFrequency != 'daily') {
          await _insertIssue(
            tx,
            company,
            run,
            ++issueCount,
            employee,
            'contract_partial_period',
            {'salary_frequency': payFrequency},
          );
          continue;
        }
        final attendanceTotals = attendanceByEmployee[employee]?['totals'];
        final payrollAttendanceTotals = attendanceTotals is Map<String, dynamic>
            ? Map<String, dynamic>.from(attendanceTotals)
            : null;
        if (payrollAttendanceTotals != null) {
          final unresolved =
              payrollAttendanceTotals['overtime_unresolved_minutes'];
          if (payrollAttendanceTotals['overtime_snapshot_invalid'] == true ||
              unresolved is! int ||
              unresolved > 0) {
            await _insertIssue(
              tx,
              company,
              run,
              ++issueCount,
              employee,
              'overtime_attendance_review_required',
              {
                'unresolved_minutes': unresolved,
                'snapshot_invalid':
                    payrollAttendanceTotals['overtime_snapshot_invalid'] ==
                    true,
              },
            );
            continue;
          }
          final nightMinutes = payrollAttendanceTotals['night_work_minutes'];
          if (nightMinutes is int && nightMinutes > 0) {
            final rawNightRecords =
                payrollAttendanceTotals['night_shift_allowance_records'];
            var snapshottedNightMinutes = 0;
            var nightSnapshotValid = rawNightRecords is List;
            if (rawNightRecords is List) {
              for (final rawRecord in rawNightRecords) {
                if (rawRecord is! Map<String, dynamic> ||
                    rawRecord['work_date'] is! String ||
                    rawRecord['minutes'] is! int ||
                    (rawRecord['minutes'] as int) <= 0 ||
                    rawRecord['policy_id'] is! String ||
                    !RegExp(
                      r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[1-8][0-9a-fA-F]{3}-[89abAB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}$',
                    ).hasMatch(rawRecord['policy_id'] as String)) {
                  nightSnapshotValid = false;
                  continue;
                }
                final lbpRate = int.tryParse(
                  rawRecord['lbp_minor_per_hour']?.toString() ?? '',
                );
                final usdRate = int.tryParse(
                  rawRecord['usd_minor_per_hour']?.toString() ?? '',
                );
                if (lbpRate == null ||
                    usdRate == null ||
                    lbpRate < 0 ||
                    usdRate < 0 ||
                    (lbpRate == 0 && usdRate == 0)) {
                  nightSnapshotValid = false;
                  continue;
                }
                snapshottedNightMinutes += rawRecord['minutes'] as int;
              }
            }
            if (!nightSnapshotValid ||
                snapshottedNightMinutes != nightMinutes) {
              await _insertIssue(
                tx,
                company,
                run,
                ++issueCount,
                employee,
                'night_allowance_policy_required',
                {
                  'night_work_minutes': nightMinutes,
                  'snapshotted_minutes': snapshottedNightMinutes,
                },
              );
              continue;
            }
            // The allowance is calculated as its own source-linked payroll
            // earning below; base hourly/daily calculations must not reject
            // the same minutes after they have been validated and covered.
            payrollAttendanceTotals['night_work_minutes'] = 0;
          }
          payrollAttendanceTotals['overtime_candidate_minutes'] = 0;
          payrollAttendanceTotals['day_off_work_minutes'] = 0;
          final approvedOvertime = payrollAttendanceTotals['approved_overtime'];
          if (approvedOvertime is List &&
              approvedOvertime.any(
                (record) =>
                    record is Map && record['category'] == 'company_holiday',
              )) {
            payrollAttendanceTotals['company_holiday_work_minutes'] = 0;
          }
        }
        final compensationResult = details['pay_frequency'] == 'commission'
            ? (applied: false, lines: 0, issues: 0)
            : await _addCompensationPayroll(
                tx: tx,
                company: company,
                run: run,
                employee: employee,
                starts: starts,
                ends: ends,
                payrollFrequency: frequency,
                attendanceTotals: payrollAttendanceTotals,
                attendancePeriodId:
                    attendanceByEmployee[employee]?['attendance_period_id']
                        as String?,
                hireDate: hireDate,
                prorationPeriodUnits: prorationPeriodUnits,
                prorationEligibleUnits: prorationEligibleUnits,
                compensationSnapshot:
                    frozenInputs['compensation'] as Map<String, dynamic>,
                schedule: scheduleByDay,
                holidays: scheduleHolidays,
                totals: totals,
                firstIssue: issueCount + 1,
              );
        if (compensationResult.applied) {
          lineCount += compensationResult.lines;
          issueCount += compensationResult.issues;
          var employeeLine = compensationResult.lines;
          final employeeCommissions =
              commissionsByEmployee[employee] ?? const <List<dynamic>>[];
          for (final commission in employeeCommissions) {
            final amount = int.parse(commission[3] as String);
            await _insertLine(
              tx,
              company,
              run,
              employee,
              ++employeeLine,
              'commission',
              'earning',
              commission[2] as String,
              amount,
              'commission',
              commission[0] as String,
            );
            lineCount++;
            _addTotal(
              totals,
              commission[2] as String,
              'earning',
              BigInt.from(amount),
            );
          }
          continue;
        }
        final salary = details['salary_amount'];
        final currency = details['salary_currency'];
        final commissionOnly = payFrequency == 'commission';
        final salaryCurrency = currency is String ? currency : null;
        if (payFrequency is! String ||
            (!commissionOnly &&
                (salary is! String || salaryCurrency == null))) {
          await _insertIssue(
            tx,
            company,
            run,
            ++issueCount,
            employee,
            'missing_contract_salary',
            {},
          );
          continue;
        }
        final parsedSalary = commissionOnly
            ? 0
            : PayrollLine.parseMinorUnits(salary as String);
        if (!commissionOnly && parsedSalary <= 0) {
          await _insertIssue(
            tx,
            company,
            run,
            ++issueCount,
            employee,
            'salary_must_be_positive',
            {},
          );
          continue;
        }
        final unproratedSalaryMinor = commissionOnly
            ? 0
            : payFrequency == 'hourly'
            ? hourlyPayrollEarningsMinor(
                rateMinor: parsedSalary,
                attendanceTotals: payrollAttendanceTotals,
                periodFrequency: frequency,
                startsOn: starts,
                endsOn: ends,
              )
            : payFrequency == 'daily'
            ? dailyPayrollEarningsMinor(
                rateMinor: parsedSalary,
                attendanceTotals: payrollAttendanceTotals,
                periodFrequency: frequency,
                startsOn: starts,
                endsOn: ends,
              )
            : payrollSalaryAmountMinor(
                salaryMinor: parsedSalary,
                periodFrequency: frequency,
                salaryFrequency: payFrequency,
                startsOn: starts,
                endsOn: ends,
              );
        final salaryMinor =
            partialEmployment &&
                payFrequency == 'monthly' &&
                unproratedSalaryMinor != null
            ? proratedPayrollAmountMinor(
                periodAmountMinor: unproratedSalaryMinor,
                eligibleUnits: prorationEligibleUnits!,
                periodUnits: prorationPeriodUnits!,
              )
            : unproratedSalaryMinor;
        if (salaryMinor == null) {
          await _insertIssue(
            tx,
            company,
            run,
            ++issueCount,
            employee,
            payFrequency == 'hourly'
                ? 'hourly_attendance_or_overtime_review_required'
                : payFrequency == 'daily'
                ? 'daily_attendance_or_partial_day_review_required'
                : frequency == 'semimonthly' && payFrequency == 'monthly'
                ? 'salary_below_semimonthly_precision'
                : 'unsupported_salary_frequency',
            {'period_frequency': frequency, 'salary_frequency': payFrequency},
          );
          continue;
        }
        final leaveResult = commissionOnly
            ? (lines: 0, issues: 0, offsetByCurrency: <String, int>{})
            : await _addApprovedLeavePayroll(
                tx: tx,
                company: company,
                run: run,
                employee: employee,
                starts: starts,
                ends: ends,
                salaryByCurrency: {
                  salaryCurrency!: payFrequency == 'daily' ||
                          payFrequency == 'hourly'
                      ? parsedSalary
                      : salaryMinor,
                },
                payBasis: {'monthly', 'daily', 'hourly'}.contains(payFrequency)
                    ? payFrequency
                    : 'period',
                firstLine: 1,
                totals: totals,
                firstIssue: issueCount + 1,
                hireDate: hireDate,
                schedule: scheduleByDay,
                holidays: scheduleHolidays,
                approvedLeaves: frozenInputs['approved_leaves'] as List<dynamic>,
              );
        lineCount += leaveResult.lines;
        issueCount += leaveResult.issues;
        final salaryOffset = salaryCurrency == null
            ? 0
            : leaveResult.offsetByCurrency[salaryCurrency] ?? 0;
        final baseSalaryMinor = salaryMinor - salaryOffset;
        var employeeLine = leaveResult.lines;
        if (baseSalaryMinor > 0) {
          await _insertLine(
            tx,
            company,
            run,
            employee,
            ++employeeLine,
            payFrequency == 'hourly'
                ? 'hourly_base_salary'
                : payFrequency == 'daily'
                ? 'daily_base_salary'
                : 'base_salary',
            'earning',
            salaryCurrency!,
            baseSalaryMinor,
            'contract',
            contract[0] as String,
          );
          lineCount++;
          _addTotal(
            totals,
            salaryCurrency,
            'earning',
            BigInt.from(baseSalaryMinor),
          );
        }
        final allowances = details['allowances'];
        if (allowances is List) {
          for (var index = 0; index < allowances.length; index++) {
            final allowance = allowances[index];
            if (allowance is! Map<String, dynamic> ||
                allowance['amount'] is! String) {
              await _insertIssue(
                tx,
                company,
                run,
                ++issueCount,
                employee,
                'invalid_contract_allowance',
                {'index': index},
              );
              continue;
            }
            final unproratedAmount = payrollSalaryAmountMinor(
              salaryMinor: PayrollLine.parseMinorUnits(
                allowance['amount'] as String,
              ),
              periodFrequency: frequency,
              salaryFrequency: payFrequency,
              startsOn: starts,
              endsOn: ends,
            );
            final amount =
                partialEmployment &&
                    payFrequency == 'monthly' &&
                    unproratedAmount != null
                ? proratedPayrollAmountMinor(
                    periodAmountMinor: unproratedAmount,
                    eligibleUnits: prorationEligibleUnits!,
                    periodUnits: prorationPeriodUnits!,
                  )
                : unproratedAmount;
            if (amount == null) {
              await _insertIssue(
                tx,
                company,
                run,
                ++issueCount,
                employee,
                'invalid_contract_allowance',
                {'index': index},
              );
              continue;
            }
            if (amount == 0) continue;
            await _insertLine(
              tx,
              company,
              run,
              employee,
              ++employeeLine,
              'allowance_${index + 1}',
              'earning',
              salaryCurrency!,
              amount,
              'contract',
              contract[0] as String,
            );
            lineCount++;
            _addTotal(totals, salaryCurrency, 'earning', BigInt.from(amount));
          }
        }
        final overtimeRates = commissionOnly
            ? const <String, int>{}
            : <String, int>{
                salaryCurrency!:
                    payFrequency == 'hourly' || payFrequency == 'daily'
                    ? parsedSalary
                    : salaryMinor,
              };
        final overtimeResult = await _addApprovedOvertime(
          tx: tx,
          company: company,
          run: run,
          employee: employee,
          attendanceTotals: payrollAttendanceTotals,
          payBasis: payFrequency == 'hourly' || payFrequency == 'daily'
              ? payFrequency
              : 'monthly',
          baseRatesMinor: overtimeRates,
          firstLine: employeeLine + 1,
          firstIssue: issueCount + 1,
          totals: totals,
        );
        employeeLine += overtimeResult.lines;
        lineCount += overtimeResult.lines;
        issueCount += overtimeResult.issues;
        final nightAllowanceResult = await _addNightShiftAllowance(
          tx: tx,
          company: company,
          run: run,
          employee: employee,
          attendanceTotals: payrollAttendanceTotals,
          firstLine: employeeLine + 1,
          firstIssue: issueCount + 1,
          totals: totals,
        );
        employeeLine += nightAllowanceResult.lines;
        lineCount += nightAllowanceResult.lines;
        issueCount += nightAllowanceResult.issues;
        if (payFrequency == 'commission') {
          if ((frozenInputs['approved_leaves'] as List).isNotEmpty) {
            await _insertIssue(
              tx,
              company,
              run,
              ++issueCount,
              employee,
              'commission_salary_leave_policy_required',
              {},
            );
          }
        } else {
          if (payFrequency == 'monthly') {
            final absenceResult = await _addAbsenceDeduction(
              tx: tx,
              company: company,
              run: run,
              employee: employee,
              starts: starts,
              ends: ends,
              salaryMinor: salaryMinor,
              currency: salaryCurrency,
              attendanceTotals: attendanceByEmployee[employee]?['totals'],
              attendancePeriodId:
                  attendanceByEmployee[employee]?['attendance_period_id']
                      as String?,
              firstLine: employeeLine + 1,
              firstIssue: issueCount + 1,
              totals: totals,
            );
            employeeLine += absenceResult.lines;
            lineCount += absenceResult.lines;
            issueCount += absenceResult.issues;
            final latenessResult = await _addLatenessDeduction(
              tx: tx,
              company: company,
              run: run,
              employee: employee,
              starts: starts,
              ends: ends,
              salaryMinor: salaryMinor,
              currency: salaryCurrency,
              attendanceTotals: attendanceByEmployee[employee]?['totals'],
              attendancePeriodId:
                  attendanceByEmployee[employee]?['attendance_period_id']
                      as String?,
              firstLine: employeeLine + 1,
              firstIssue: issueCount + 1,
              totals: totals,
            );
            employeeLine += latenessResult.lines;
            lineCount += latenessResult.lines;
            issueCount += latenessResult.issues;
            final earlyDepartureResult = await _addEarlyDepartureDeduction(
              tx: tx,
              company: company,
              run: run,
              employee: employee,
              starts: starts,
              ends: ends,
              salaryMinor: salaryMinor,
              currency: salaryCurrency,
              attendanceTotals: attendanceByEmployee[employee]?['totals'],
              attendancePeriodId:
                  attendanceByEmployee[employee]?['attendance_period_id']
                      as String?,
              firstLine: employeeLine + 1,
              firstIssue: issueCount + 1,
              totals: totals,
            );
            employeeLine += earlyDepartureResult.lines;
            lineCount += earlyDepartureResult.lines;
            issueCount += earlyDepartureResult.issues;
          }
        }
        final advanceResult = await _addScheduledDebtDeductions(
          tx: tx,
          actor: actor,
          operation: operation,
          company: company,
          run: run,
          employee: employee,
          starts: starts,
          ends: ends,
          currency: salaryCurrency,
          loanType: 'advance',
          deductionCode: 'salary_advance_repayment',
          sourceKind: 'advance',
          branchId: frozenInputs['employee'] is Map<String, dynamic>
              ? (frozenInputs['employee'] as Map<String, dynamic>)['branch_id'] as String?
              : null,
          firstLine: employeeLine + 1,
          firstIssue: issueCount + 1,
          totals: totals,
        );
        employeeLine += advanceResult.lines;
        lineCount += advanceResult.lines;
        issueCount += advanceResult.issues;
        final loanInstallmentResult = await _addScheduledDebtDeductions(
          tx: tx,
          actor: actor,
          operation: operation,
          company: company,
          run: run,
          employee: employee,
          starts: starts,
          ends: ends,
          currency: salaryCurrency,
          loanType: 'loan',
          deductionCode: 'loan_installment',
          sourceKind: 'loan',
          branchId: frozenInputs['employee'] is Map<String, dynamic>
              ? (frozenInputs['employee'] as Map<String, dynamic>)['branch_id'] as String?
              : null,
          firstLine: employeeLine + 1,
          firstIssue: issueCount + 1,
          totals: totals,
        );
        employeeLine += loanInstallmentResult.lines;
        lineCount += loanInstallmentResult.lines;
        issueCount += loanInstallmentResult.issues;
        final employeeCommissions =
            commissionsByEmployee[employee] ?? const <List<dynamic>>[];
        if (commissionOnly && employeeCommissions.isEmpty) {
          await _insertIssue(
            tx,
            company,
            run,
            ++issueCount,
            employee,
            'commission_salary_requires_commission',
            {},
          );
        }
        for (final commission in employeeCommissions) {
          final amount = int.parse(commission[3] as String);
          await _insertLine(
            tx,
            company,
            run,
            employee,
            ++employeeLine,
            'commission',
            'earning',
            commission[2] as String,
            amount,
            'commission',
            commission[0] as String,
          );
          lineCount++;
          _addTotal(
            totals,
            commission[2] as String,
            'earning',
            BigInt.from(amount),
          );
        }
      }
      final bonusRows = await tx.execute(
        Sql.named('''
          SELECT id::text,employee_id::text,currency,amount_minor::text
          FROM hr.payroll_run_bonus
          WHERE company_id=CAST(@company AS uuid) AND run_id=CAST(@run AS uuid)
          ORDER BY employee_id,created_at,id
        '''),
        parameters: {'company': company, 'run': run},
      );
      for (final bonus in bonusRows) {
        final employee = bonus[1] as String;
        final nextLine = await tx.execute(
          Sql.named('''
            SELECT COALESCE(MAX(line_no),0)+1
            FROM hr.payroll_run_line
            WHERE company_id=CAST(@company AS uuid)
              AND run_id=CAST(@run AS uuid)
              AND employee_id=CAST(@employee AS uuid)
          '''),
          parameters: {'company': company, 'run': run, 'employee': employee},
        );
        final amount = int.parse(bonus[3] as String);
        await _insertLine(
          tx,
          company,
          run,
          employee,
          nextLine.single[0] as int,
          'bonus',
          'earning',
          bonus[2] as String,
          amount,
          'bonus',
          bonus[0] as String,
        );
        lineCount++;
        _addTotal(totals, bonus[2] as String, 'earning', BigInt.from(amount));
      }
      final incentiveRows = await tx.execute(
        Sql.named('''
          SELECT id::text,employee_id::text,currency,amount_minor::text
          FROM hr.payroll_run_incentive
          WHERE company_id=CAST(@company AS uuid) AND run_id=CAST(@run AS uuid)
          ORDER BY employee_id,created_at,id
        '''),
        parameters: {'company': company, 'run': run},
      );
      for (final incentive in incentiveRows) {
        final employee = incentive[1] as String;
        final nextLine = await tx.execute(
          Sql.named('''
            SELECT COALESCE(MAX(line_no),0)+1
            FROM hr.payroll_run_line
            WHERE company_id=CAST(@company AS uuid)
              AND run_id=CAST(@run AS uuid)
              AND employee_id=CAST(@employee AS uuid)
          '''),
          parameters: {'company': company, 'run': run, 'employee': employee},
        );
        final amount = int.parse(incentive[3] as String);
        await _insertLine(
          tx,
          company,
          run,
          employee,
          nextLine.single[0] as int,
          'incentive',
          'earning',
          incentive[2] as String,
          amount,
          'incentive',
          incentive[0] as String,
        );
        lineCount++;
        _addTotal(
          totals,
          incentive[2] as String,
          'earning',
          BigInt.from(amount),
        );
      }
      final earningRows = await tx.execute(
        Sql.named('''
          SELECT id::text,employee_id::text,currency,amount_minor::text
          FROM hr.payroll_run_custom_earning
          WHERE company_id=CAST(@company AS uuid) AND run_id=CAST(@run AS uuid)
          ORDER BY employee_id,created_at,id
        '''),
        parameters: {'company': company, 'run': run},
      );
      for (final earning in earningRows) {
        final employee = earning[1] as String;
        final nextLine = await tx.execute(
          Sql.named('''
            SELECT COALESCE(MAX(line_no),0)+1
            FROM hr.payroll_run_line
            WHERE company_id=CAST(@company AS uuid)
              AND run_id=CAST(@run AS uuid)
              AND employee_id=CAST(@employee AS uuid)
          '''),
          parameters: {'company': company, 'run': run, 'employee': employee},
        );
        final amount = int.parse(earning[3] as String);
        await _insertLine(
          tx,
          company,
          run,
          employee,
          nextLine.single[0] as int,
          'custom_earning',
          'earning',
          earning[2] as String,
          amount,
          'custom_earning',
          earning[0] as String,
        );
        lineCount++;
        _addTotal(totals, earning[2] as String, 'earning', BigInt.from(amount));
      }
      final legalDeductionRows = await tx.execute(
        Sql.named('''
          SELECT id::text,employee_id::text,currency,amount_minor::text
          FROM hr.payroll_run_approved_legal_deduction
          WHERE company_id=CAST(@company AS uuid) AND run_id=CAST(@run AS uuid)
          ORDER BY employee_id,created_at,id
        '''),
        parameters: {'company': company, 'run': run},
      );
      for (final deduction in legalDeductionRows) {
        final employee = deduction[1] as String;
        final nextLine = await tx.execute(
          Sql.named('''
            SELECT COALESCE(MAX(line_no),0)+1
            FROM hr.payroll_run_line
            WHERE company_id=CAST(@company AS uuid)
              AND run_id=CAST(@run AS uuid)
              AND employee_id=CAST(@employee AS uuid)
          '''),
          parameters: {'company': company, 'run': run, 'employee': employee},
        );
        final amount = int.parse(deduction[3] as String);
        await _insertLine(
          tx,
          company,
          run,
          employee,
          nextLine.single[0] as int,
          'approved_legal_deduction',
          'deduction',
          deduction[2] as String,
          amount,
          'approved_legal_deduction',
          deduction[0] as String,
        );
        lineCount++;
        _addTotal(
          totals,
          deduction[2] as String,
          'deduction',
          BigInt.from(amount),
        );
      }
      final customDeductionRows = await tx.execute(
        Sql.named('''
          SELECT id::text,employee_id::text,currency,amount_minor::text
          FROM hr.payroll_run_custom_deduction
          WHERE company_id=CAST(@company AS uuid) AND run_id=CAST(@run AS uuid)
          ORDER BY employee_id,created_at,id
        '''),
        parameters: {'company': company, 'run': run},
      );
      for (final deduction in customDeductionRows) {
        final employee = deduction[1] as String;
        final nextLine = await tx.execute(
          Sql.named('''
            SELECT COALESCE(MAX(line_no),0)+1
            FROM hr.payroll_run_line
            WHERE company_id=CAST(@company AS uuid)
              AND run_id=CAST(@run AS uuid)
              AND employee_id=CAST(@employee AS uuid)
          '''),
          parameters: {'company': company, 'run': run, 'employee': employee},
        );
        final amount = int.parse(deduction[3] as String);
        await _insertLine(
          tx,
          company,
          run,
          employee,
          nextLine.single[0] as int,
          'custom_deduction',
          'deduction',
          deduction[2] as String,
          amount,
          'custom_deduction',
          deduction[0] as String,
        );
        lineCount++;
        _addTotal(
          totals,
          deduction[2] as String,
          'deduction',
          BigInt.from(amount),
        );
      }
      for (final employeeRow in employees) {
        final employeeId = employeeRow[0] as String;
        final frozenEmployee =
            (inputSnapshots[employeeId]!['inputs'] as Map<String, dynamic>)['employee']
                as Map<String, dynamic>;
        final frozenPrivatePayload = frozenEmployee['private_payload_ciphertext'] is String
            ? base64Decode(frozenEmployee['private_payload_ciphertext'] as String)
            : null;
        final result = await _addNssfEmployeeDeduction(
          tx: tx,
          company: company,
          run: run,
          employee: employeeId,
          privatePayload: frozenPrivatePayload,
          starts: starts,
          ends: ends,
          firstIssue: issueCount + 1,
          totals: totals,
        );
        lineCount += result.lines;
        issueCount += result.issues;
      }
      for (final employeeRow in employees) {
        final employeeId = employeeRow[0] as String;
        final frozenEmployee =
            (inputSnapshots[employeeId]!['inputs'] as Map<String, dynamic>)['employee']
                as Map<String, dynamic>;
        final frozenPrivatePayload = frozenEmployee['private_payload_ciphertext'] is String
            ? base64Decode(frozenEmployee['private_payload_ciphertext'] as String)
            : null;
        final result = await _addIncomeTaxDeduction(
          tx: tx,
          company: company,
          run: run,
          employee: employeeId,
          hireDate: DateTime.parse(frozenEmployee['hire_date'] as String),
          privatePayload: frozenPrivatePayload,
          starts: starts,
          ends: ends,
          firstIssue: issueCount + 1,
          totals: totals,
        );
        lineCount += result.lines;
        issueCount += result.issues;
      }
      final negativeNetRows = await tx.execute(
        Sql.named('''
          SELECT l.employee_id::text,e.employee_no,l.currency,
            COALESCE(SUM(l.amount_minor) FILTER (WHERE l.kind='earning'),0)::text,
            COALESCE(SUM(l.amount_minor) FILTER (WHERE l.kind='deduction'),0)::text
          FROM hr.payroll_run_line l
          JOIN hr.employee e ON e.company_id=l.company_id AND e.id=l.employee_id
          WHERE l.company_id=CAST(@company AS uuid)
            AND l.run_id=CAST(@run AS uuid)
          GROUP BY l.employee_id,e.employee_no,l.currency
          HAVING COALESCE(SUM(l.amount_minor) FILTER (WHERE l.kind='deduction'),0)>
            COALESCE(SUM(l.amount_minor) FILTER (WHERE l.kind='earning'),0)
          ORDER BY e.employee_no,l.currency
        '''),
        parameters: {'company': company, 'run': run},
      );
      for (final row in negativeNetRows) {
        await _insertIssue(
          tx,
          company,
          run,
          issueCount + 1,
          row[0] as String,
          'payroll_negative_net',
          {
            'currency': row[2],
            'earnings_minor': row[3],
            'deductions_minor': row[4],
          },
        );
        issueCount++;
      }
      final finalIssueRows = await tx.execute(
        Sql.named('''
          SELECT count(*)::int FROM hr.payroll_run_issue
          WHERE company_id=CAST(@company AS uuid) AND run_id=CAST(@run AS uuid)
        '''),
        parameters: {'company': company, 'run': run},
      );
      final finalLineRows = await tx.execute(
        Sql.named('''
          SELECT count(*)::int FROM hr.payroll_run_line
          WHERE company_id=CAST(@company AS uuid) AND run_id=CAST(@run AS uuid)
        '''),
        parameters: {'company': company, 'run': run},
      );
      final finalTotalsRows = await tx.execute(
        Sql.named('''
          SELECT currency,kind,SUM(amount_minor)::text
          FROM hr.payroll_run_line
          WHERE company_id=CAST(@company AS uuid) AND run_id=CAST(@run AS uuid)
          GROUP BY currency,kind ORDER BY currency,kind
        '''),
        parameters: {'company': company, 'run': run},
      );
      final finalTotals = <String, Map<String, BigInt>>{};
      for (final row in finalTotalsRows) {
        _addTotal(
          finalTotals,
          row[0] as String,
          row[1] as String,
          BigInt.parse(row[2] as String),
        );
      }
      lineCount = finalLineRows.single[0] as int;
      issueCount = finalIssueRows.single[0] as int;
      final status = issueCount == 0 ? 'calculation' : 'validation';
      if (status != previousStatus) {
        await _insertTransition(
          tx,
          company: company,
          run: run,
          from: previousStatus!,
          to: status,
          actor: actor,
          operation: operation,
        );
        await tx.execute(
          Sql.named('''
            UPDATE hr.payroll_run SET status=@status
            WHERE company_id=CAST(@company AS uuid) AND id=CAST(@run AS uuid)
          '''),
          parameters: {'company': company, 'run': run, 'status': status},
        );
      }
      await _audit(
        tx,
        actor,
        company,
        selectedEmployees == null
            ? 'payroll.run_calculated'
            : 'payroll.run_employees_recalculated',
        {
          'period_id': period,
          'run_id': run,
          'line_count': lineCount,
          'issue_count': issueCount,
          'status': status,
          if (selectedEmployees != null)
            'employee_count': selectedEmployees.length,
        },
      );
      return {
        'run_id': run,
        'status': status,
        'line_count': lineCount,
        'issue_count': issueCount,
        if (selectedEmployees != null)
          'recalculated_employee_count': selectedEmployees.length,
        'totals': _totalsJson(finalTotals),
      };
    },
  );

  Future<Map<String, dynamic>> transitionRun({
    required String actor,
    required String company,
    required String period,
    required String run,
    required String targetStatus,
    required String operation,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    canonicalInput: jsonEncode([
      'payroll.run.transition',
      period,
      run,
      targetStatus,
    ]),
    mutate: (tx) async {
      await _requireSensitive(tx, company);
      if (targetStatus == 'locked') {
        await tx.execute(
          Sql.named(
            "SELECT pg_advisory_xact_lock(hashtextextended(@company || ':' || @period,0))",
          ),
          parameters: {'company': company, 'period': period},
        );
      }
      final runRows = await tx.execute(
        Sql.named('''
          SELECT status FROM hr.payroll_run
          WHERE company_id=CAST(@company AS uuid)
            AND period_id=CAST(@period AS uuid) AND id=CAST(@run AS uuid)
          FOR UPDATE
        '''),
        parameters: {'company': company, 'period': period, 'run': run},
      );
      if (runRows.isEmpty) throw const OperationConflict();
      final fromStatus = runRows.single[0] as String;
      final validSourceStatuses = switch (targetStatus) {
        'review' => const {'calculation'},
        'approval' => const {'review'},
        'locked' => const {'approval'},
        _ => const <String>{},
      };
      if (!validSourceStatuses.contains(fromStatus)) {
        throw const OperationConflict();
      }
      if (targetStatus == 'locked') {
        final otherFinalizedRuns = await tx.execute(
          Sql.named('''
            SELECT EXISTS(
              SELECT 1 FROM hr.payroll_run other_run
              WHERE other_run.company_id=CAST(@company AS uuid)
                AND other_run.period_id=CAST(@period AS uuid)
                AND other_run.id<>CAST(@run AS uuid)
                AND other_run.status IN ('locked','paid','accounting_exported')
                AND NOT EXISTS (
                  SELECT 1 FROM hr.payroll_run_correction correction
                  WHERE correction.company_id=other_run.company_id
                    AND correction.run_id=other_run.id
                    AND correction.corrective_run_id=CAST(@run AS uuid)
                    AND correction.status='approved'
                )
            )
          '''),
          parameters: {'company': company, 'period': period, 'run': run},
        );
        if (otherFinalizedRuns.single[0] == true) {
          throw const OperationConflict();
        }
        final otherOpenRuns = await tx.execute(
          Sql.named('''
            SELECT EXISTS(
              SELECT 1 FROM hr.payroll_run other_run
              WHERE other_run.company_id=CAST(@company AS uuid)
                AND other_run.period_id=CAST(@period AS uuid)
                AND other_run.id<>CAST(@run AS uuid)
                AND other_run.status IN
                  ('draft','attendance_import','calculation','validation',
                   'review','approval')
                AND NOT EXISTS (
                  SELECT 1 FROM hr.payroll_run_correction correction
                  WHERE correction.company_id=other_run.company_id
                    AND correction.corrective_run_id=other_run.id
                    AND correction.run_id=other_run.corrects_run_id
                    AND correction.status='approved'
                )
            )
          '''),
          parameters: {'company': company, 'period': period, 'run': run},
        );
        if (otherOpenRuns.single[0] == true) {
          throw const OperationConflict();
        }
      }
      final transitionNo = await _insertTransition(
        tx,
        company: company,
        run: run,
        from: fromStatus,
        to: targetStatus,
        actor: actor,
        operation: operation,
      );
      await tx.execute(
        Sql.named('''
          UPDATE hr.payroll_run SET status=@status
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@run AS uuid)
        '''),
        parameters: {'company': company, 'run': run, 'status': targetStatus},
      );
      await _audit(tx, actor, company, 'payroll.run_transitioned', {
        'period_id': period,
        'run_id': run,
        'from_status': fromStatus,
        'to_status': targetStatus,
        'transition_no': transitionNo,
      });
      return {
        'run_id': run,
        'from_status': fromStatus,
        'status': targetStatus,
        'transition_no': transitionNo,
      };
    },
  );

  Future<int> _insertTransition(
    Session tx, {
    required String company,
    required String run,
    required String from,
    required String to,
    required String actor,
    required String operation,
  }) async {
    final numberRows = await tx.execute(
      Sql.named('''
        SELECT COALESCE(max(transition_no),0)::int+1
        FROM hr.payroll_run_transition
        WHERE company_id=CAST(@company AS uuid) AND run_id=CAST(@run AS uuid)
      '''),
      parameters: {'company': company, 'run': run},
    );
    final number = numberRows.single[0] as int;
    await tx.execute(
      Sql.named('''
        INSERT INTO hr.payroll_run_transition(company_id,run_id,transition_no,
          from_status,to_status,actor_id,operation_id)
        VALUES(CAST(@company AS uuid),CAST(@run AS uuid),@number,@from,@to,
          CAST(@actor AS uuid),CAST(@operation AS uuid))
      '''),
      parameters: {
        'company': company,
        'run': run,
        'number': number,
        'from': from,
        'to': to,
        'actor': actor,
        'operation': operation,
      },
    );
    return number;
  }

  Future<Map<String, dynamic>> runDetails({
    required String actor,
    required String company,
    required String period,
    required String run,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    await _requireSensitive(tx, company);
    final runRows = await tx.execute(
      Sql.named('''
        SELECT r.id::text,r.status,p.frequency,p.starts_on::text,p.ends_on::text,
          r.corrects_run_id::text,p.salary_proration_basis
        FROM hr.payroll_run r JOIN hr.payroll_period p
          ON p.company_id=r.company_id AND p.id=r.period_id
        WHERE r.company_id=CAST(@company AS uuid)
          AND r.period_id=CAST(@period AS uuid) AND r.id=CAST(@run AS uuid)
      '''),
      parameters: {'company': company, 'period': period, 'run': run},
    );
    if (runRows.isEmpty) throw const OperationConflict();
    final lineRows = await tx.execute(
      Sql.named('''
        SELECT l.employee_id::text,e.employee_no,l.line_no,l.code,l.kind,
          l.currency,l.amount_minor::text,l.source_kind,l.source_id::text,
          l.calculation_method,p.payload_ciphertext
        FROM hr.payroll_run_line l JOIN hr.employee e
          ON e.company_id=l.company_id AND e.id=l.employee_id
        LEFT JOIN hr.employee_private p
          ON p.company_id=e.company_id AND p.employee_id=e.id
        WHERE l.company_id=CAST(@company AS uuid) AND l.run_id=CAST(@run AS uuid)
        ORDER BY e.employee_no,l.line_no
      '''),
      parameters: {'company': company, 'run': run},
    );
    final employees = <String, Map<String, Object?>>{};
    for (final row in lineRows) {
      final employeeId = row[0] as String;
      if (employees.containsKey(employeeId)) continue;
      final encryptedPersonal = row[10];
      final personal = encryptedPersonal is List<int>
          ? await cipher.decrypt(
              encryptedPersonal,
              company: company,
              employee: employeeId,
            )
          : <String, dynamic>{};
      String nameFor(List<String> keys) {
        for (final key in keys) {
          final value = personal[key];
          if (value is String && value.trim().isNotEmpty) return value.trim();
        }
        final first = personal['first_name'];
        final last = personal['last_name'];
        final full = [first, last]
            .whereType<String>()
            .map((part) => part.trim())
            .where((part) => part.isNotEmpty)
            .join(' ');
        return full;
      }

      employees[employeeId] = {
        'id': employeeId,
        'employee_no': row[1],
        'name_ar': nameFor(['name_ar', 'full_name_ar']),
        'name_en': nameFor(['name_en', 'full_name', 'full_name_en']),
        'name_fr': nameFor(['name_fr', 'full_name_fr']),
      };
    }
    final issueRows = await tx.execute(
      Sql.named('''
        SELECT i.employee_id::text,e.employee_no,i.issue_no,i.code,i.details::text
        FROM hr.payroll_run_issue i LEFT JOIN hr.employee e
          ON e.company_id=i.company_id AND e.id=i.employee_id
        WHERE i.company_id=CAST(@company AS uuid) AND i.run_id=CAST(@run AS uuid)
        ORDER BY i.issue_no
      '''),
      parameters: {'company': company, 'run': run},
    );
    final transitionRows = await tx.execute(
      Sql.named('''
        SELECT transition_no,from_status,to_status,actor_id::text,
          occurred_at::text
        FROM hr.payroll_run_transition
        WHERE company_id=CAST(@company AS uuid) AND run_id=CAST(@run AS uuid)
        ORDER BY transition_no
      '''),
      parameters: {'company': company, 'run': run},
    );
    final attendanceRows = await tx.execute(
      Sql.named('''
        SELECT a.employee_id::text,a.employee_no_snapshot,
          a.attendance_period_id::text,a.totals::text
        FROM hr.payroll_run_attendance a
        WHERE a.company_id=CAST(@company AS uuid) AND a.run_id=CAST(@run AS uuid)
        ORDER BY a.employee_no_snapshot,a.employee_id
      '''),
      parameters: {'company': company, 'run': run},
    );
    final incomeTaxRows = await tx.execute(
      Sql.named('''
        SELECT s.employee_id::text,e.employee_no,s.policy_id::text,s.tax_year,
          s.tax_month::text,s.method,s.taxable_income_period_lbp_minor::text,
          s.taxable_income_to_date_lbp_minor::text,
          s.taxable_base_to_date_lbp_minor::text,
          s.prior_withheld_tax_lbp_minor::text,s.tax_due_to_date_lbp_minor::text,
          s.withholding_lbp_minor::text,s.credit_to_date_lbp_minor::text,
          s.tax_days_to_date,s.fx_rate_snapshot::text,
          s.employee_declaration_snapshot::text,
          s.piecework_rate_basis_points
        FROM hr.payroll_run_income_tax_snapshot s
        JOIN hr.employee e ON e.company_id=s.company_id AND e.id=s.employee_id
        WHERE s.company_id=CAST(@company AS uuid) AND s.run_id=CAST(@run AS uuid)
        ORDER BY e.employee_no
      '''),
      parameters: {'company': company, 'run': run},
    );
    final commissionRows = await tx.execute(
      Sql.named('''
        SELECT c.id::text,a.employee_no_snapshot,c.currency,c.amount_minor::text,
          c.external_reference,c.entered_by::text,c.created_at::text
        FROM hr.payroll_run_commission c
        JOIN hr.payroll_run_attendance a
          ON a.company_id=c.company_id AND a.run_id=c.run_id
          AND a.employee_id=c.employee_id
        WHERE c.company_id=CAST(@company AS uuid) AND c.run_id=CAST(@run AS uuid)
        ORDER BY a.employee_no_snapshot,c.created_at,c.id
      '''),
      parameters: {'company': company, 'run': run},
    );
    final bonusRows = await tx.execute(
      Sql.named('''
        SELECT b.id::text,a.employee_no_snapshot,b.currency,b.amount_minor::text,
          b.reason,b.entered_by::text,b.created_at::text
        FROM hr.payroll_run_bonus b JOIN hr.payroll_run_attendance a
          ON a.company_id=b.company_id AND a.run_id=b.run_id
          AND a.employee_id=b.employee_id
        WHERE b.company_id=CAST(@company AS uuid) AND b.run_id=CAST(@run AS uuid)
        ORDER BY a.employee_no_snapshot,b.created_at,b.id
      '''),
      parameters: {'company': company, 'run': run},
    );
    final incentiveRows = await tx.execute(
      Sql.named('''
        SELECT b.id::text,a.employee_no_snapshot,b.currency,b.amount_minor::text,
          b.reason,b.entered_by::text,b.created_at::text
        FROM hr.payroll_run_incentive b JOIN hr.payroll_run_attendance a
          ON a.company_id=b.company_id AND a.run_id=b.run_id
          AND a.employee_id=b.employee_id
        WHERE b.company_id=CAST(@company AS uuid) AND b.run_id=CAST(@run AS uuid)
        ORDER BY a.employee_no_snapshot,b.created_at,b.id
      '''),
      parameters: {'company': company, 'run': run},
    );
    final earningRows = await tx.execute(
      Sql.named('''
        SELECT b.id::text,a.employee_no_snapshot,b.earning_name,b.currency,b.amount_minor::text,
          b.reason,b.entered_by::text,b.created_at::text
        FROM hr.payroll_run_custom_earning b JOIN hr.payroll_run_attendance a
          ON a.company_id=b.company_id AND a.run_id=b.run_id
          AND a.employee_id=b.employee_id
        WHERE b.company_id=CAST(@company AS uuid) AND b.run_id=CAST(@run AS uuid)
        ORDER BY a.employee_no_snapshot,b.created_at,b.id
      '''),
      parameters: {'company': company, 'run': run},
    );
    final approvedLegalDeductionRows = await tx.execute(
      Sql.named('''
        SELECT d.id::text,a.employee_no_snapshot,d.deduction_name,d.currency,
          d.amount_minor::text,d.reason_ciphertext,d.legal_basis_ciphertext,
          d.approval_reference_ciphertext,d.legal_source_url,
          d.legal_reviewed_on::text,d.entered_by::text,d.created_at::text
        FROM hr.payroll_run_approved_legal_deduction d
        JOIN hr.payroll_run_attendance a
          ON a.company_id=d.company_id AND a.run_id=d.run_id
          AND a.employee_id=d.employee_id
        WHERE d.company_id=CAST(@company AS uuid) AND d.run_id=CAST(@run AS uuid)
        ORDER BY a.employee_no_snapshot,d.created_at,d.id
      '''),
      parameters: {'company': company, 'run': run},
    );
    final approvedLegalDeductions = <Map<String, dynamic>>[];
    for (final row in approvedLegalDeductionRows) {
      final id = row[0] as String;
      final cipherContext = 'payroll-legal-deduction:$run:$id';
      final reason = await cipher.decrypt(
        row[5] as List<int>,
        company: company,
        employee: cipherContext,
      );
      final basis = await cipher.decrypt(
        row[6] as List<int>,
        company: company,
        employee: cipherContext,
      );
      final approval = await cipher.decrypt(
        row[7] as List<int>,
        company: company,
        employee: cipherContext,
      );
      approvedLegalDeductions.add({
        'id': id,
        'employee_no': row[1],
        'deduction_name': row[2],
        'currency': row[3],
        'amount_minor': row[4],
        'reason': reason['value'],
        'legal_basis': basis['value'],
        'approval_reference': approval['value'],
        'legal_source_url': row[8],
        'legal_reviewed_on': row[9],
        'entered_by': row[10],
        'created_at': row[11],
      });
    }
    final customDeductionRows = await tx.execute(
      Sql.named('''
        SELECT d.id::text,a.employee_no_snapshot,d.deduction_name,d.currency,
          d.amount_minor::text,d.reason_ciphertext,
          d.approval_reference_ciphertext,d.entered_by::text,d.created_at::text
        FROM hr.payroll_run_custom_deduction d
        JOIN hr.payroll_run_attendance a
          ON a.company_id=d.company_id AND a.run_id=d.run_id
          AND a.employee_id=d.employee_id
        WHERE d.company_id=CAST(@company AS uuid) AND d.run_id=CAST(@run AS uuid)
        ORDER BY a.employee_no_snapshot,d.created_at,d.id
      '''),
      parameters: {'company': company, 'run': run},
    );
    final customDeductions = <Map<String, dynamic>>[];
    for (final row in customDeductionRows) {
      final id = row[0] as String;
      final cipherContext = 'payroll-custom-deduction:$run:$id';
      final reason = await cipher.decrypt(
        row[5] as List<int>,
        company: company,
        employee: cipherContext,
      );
      final approvalReference = await cipher.decrypt(
        row[6] as List<int>,
        company: company,
        employee: cipherContext,
      );
      customDeductions.add({
        'id': id,
        'employee_no': row[1],
        'deduction_name': row[2],
        'currency': row[3],
        'amount_minor': row[4],
        'reason': reason['value'],
        'approval_reference': approvalReference['value'],
        'entered_by': row[7],
        'created_at': row[8],
      });
    }
    final correctionRows = await tx.execute(
      Sql.named('''
        SELECT id::text,requested_by::text,status,decided_by::text,
          decided_at::text,corrective_run_id::text,reason_ciphertext
        FROM hr.payroll_run_correction
        WHERE company_id=CAST(@company AS uuid) AND run_id=CAST(@run AS uuid)
        ORDER BY created_at,id
      '''),
      parameters: {'company': company, 'run': run},
    );
    final corrections = <Map<String, dynamic>>[];
    for (final row in correctionRows) {
      final id = row[0] as String;
      final reason = await cipher.decrypt(
        row[6] as List<int>,
        company: company,
        employee: 'payroll-correction:$run:$id',
      );
      corrections.add({
        'id': id,
        'requested_by': row[1],
        'status': row[2],
        'decided_by': row[3],
        'decided_at': row[4],
        'corrective_run_id': row[5],
        'reason': reason['reason'],
      });
    }
    final paymentRows = await tx.execute(
      Sql.named('''
        SELECT id::text,voucher_no,currency,amount_minor::text,method,
          paid_on::text,recorded_by::text,reference_ciphertext
        FROM hr.payroll_run_payment
        WHERE company_id=CAST(@company AS uuid) AND run_id=CAST(@run AS uuid)
        ORDER BY currency,paid_on,id
      '''),
      parameters: {'company': company, 'run': run},
    );
    final payments = <Map<String, dynamic>>[];
    for (final row in paymentRows) {
      final id = row[0] as String;
      final reference = await cipher.decrypt(
        row[7] as List<int>,
        company: company,
        employee: 'payroll-payment:$run:$id',
      );
      payments.add({
        'id': id,
        'voucher_no': row[1],
        'currency': row[2],
        'amount_minor': row[3],
        'method': row[4],
        'paid_on': row[5],
        'recorded_by': row[6],
        'reference': reference['reference'],
      });
    }
    final totals = <String, Map<String, BigInt>>{};
    final lines = [
      for (final row in lineRows)
        {
          'employee_id': row[0],
          'employee_no': row[1],
          'line_no': row[2],
          'code': row[3],
          'kind': row[4],
          'currency': row[5],
          'amount_minor': row[6],
          'source_kind': row[7],
          'source_id': row[8],
          'calculation_method': row[9],
        },
    ];
    for (final row in lineRows) {
      _addTotal(
        totals,
        row[5] as String,
        row[4] as String,
        BigInt.parse(row[6] as String),
      );
    }
    final totalsJson = _totalsJson(totals);
    final settledByCurrency = <String, BigInt>{};
    for (final payment in payments) {
      final currency = payment['currency'] as String;
      final amount = BigInt.parse(payment['amount_minor'] as String);
      settledByCurrency.update(
        currency,
        (current) => current + amount,
        ifAbsent: () => amount,
      );
    }
    var hasSettled = false;
    var allSettled = totalsJson.isNotEmpty;
    for (final entry in totalsJson.entries) {
      final total = entry.value as Map<String, Object?>;
      final expected = BigInt.parse(total['net_minor'] as String);
      final settled = settledByCurrency[entry.key] ?? BigInt.zero;
      final outstanding = expected - settled;
      total['paid_minor'] = settled.toString();
      total['outstanding_minor'] = outstanding.toString();
      hasSettled |= settled > BigInt.zero;
      allSettled &= expected > BigInt.zero && outstanding == BigInt.zero;
    }
    final paymentStatus = allSettled
        ? 'paid'
        : hasSettled
        ? 'partially_paid'
        : 'unpaid';
    final inputSnapshotRows = await tx.execute(
      Sql.named('''
        SELECT employee_id::text,snapshot_version,source_hash,captured_at::text
        FROM hr.payroll_run_input_snapshot
        WHERE company_id=CAST(@company AS uuid) AND run_id=CAST(@run AS uuid)
        ORDER BY employee_id
      '''),
      parameters: {'company': company, 'run': run},
    );
    return {
      'run': {
        'id': runRows.single[0],
        'status': runRows.single[1],
        'frequency': runRows.single[2],
        'starts_on': runRows.single[3],
        'ends_on': runRows.single[4],
        'corrects_run_id': runRows.single[5],
        'salary_proration_basis': runRows.single[6],
        'payment_status': paymentStatus,
      },
      'lines': lines,
      'employees': employees.values.toList(),
      'input_snapshots': [
        for (final row in inputSnapshotRows)
          {
            'employee_id': row[0], 'snapshot_version': row[1],
            'source_hash': row[2], 'captured_at': row[3],
          },
      ],
      'issues': [
        for (final row in issueRows)
          {
            'employee_id': row[0],
            'employee_no': row[1],
            'issue_no': row[2],
            'code': row[3],
            'details': jsonDecode(row[4] as String),
          },
      ],
      'transitions': [
        for (final row in transitionRows)
          {
            'transition_no': row[0],
            'from_status': row[1],
            'to_status': row[2],
            'actor_id': row[3],
            'occurred_at': row[4],
          },
      ],
      'attendance': [
        for (final row in attendanceRows)
          {
            'employee_id': row[0],
            'employee_no': row[1],
            'attendance_period_id': row[2],
            'totals': jsonDecode(row[3] as String),
          },
      ],
      'income_tax': [
        for (final row in incomeTaxRows)
          {
            'employee_id': row[0],
            'employee_no': row[1],
            'policy_id': row[2],
            'tax_year': row[3],
            'tax_month': row[4],
            'method': row[5],
            'taxable_income_period_lbp_minor': row[6],
            'taxable_income_to_date_lbp_minor': row[7],
            'taxable_base_to_date_lbp_minor': row[8],
            'prior_withheld_tax_lbp_minor': row[9],
            'tax_due_to_date_lbp_minor': row[10],
            'withholding_lbp_minor': row[11],
            'credit_to_date_lbp_minor': row[12],
            'tax_days_to_date': row[13],
            'fx_rate_snapshot': jsonDecode(row[14] as String),
            'employee_declaration_snapshot': jsonDecode(row[15] as String),
            'piecework_rate_basis_points': row[16],
          },
      ],
      'commissions': [
        for (final row in commissionRows)
          {
            'id': row[0],
            'employee_no': row[1],
            'currency': row[2],
            'amount_minor': row[3],
            'external_reference': row[4],
            'entered_by': row[5],
            'created_at': row[6],
          },
      ],
      'bonuses': [
        for (final row in bonusRows)
          {
            'id': row[0],
            'employee_no': row[1],
            'currency': row[2],
            'amount_minor': row[3],
            'reason': row[4],
            'entered_by': row[5],
            'created_at': row[6],
          },
      ],
      'incentives': [
        for (final row in incentiveRows)
          {
            'id': row[0],
            'employee_no': row[1],
            'currency': row[2],
            'amount_minor': row[3],
            'reason': row[4],
            'entered_by': row[5],
            'created_at': row[6],
          },
      ],
      'earnings': [
        for (final row in earningRows)
          {
            'id': row[0],
            'employee_no': row[1],
            'earning_name': row[2],
            'currency': row[3],
            'amount_minor': row[4],
            'reason': row[5],
            'entered_by': row[6],
            'created_at': row[7],
          },
      ],
      'approved_legal_deductions': approvedLegalDeductions,
      'custom_deductions': customDeductions,
      'corrections': corrections,
      'payments': payments,
      'totals': totalsJson,
    };
  });

  Future<void> _insertLine(
    Session tx,
    String company,
    String run,
    String employee,
    int number,
    String code,
    String kind,
    String currency,
    int amount,
    String sourceKind,
    String sourceId,
    {String? loanInstallmentId, String? branchId}
  ) async {
    final calculationMethod = switch (code) {
      'base_salary' => 'contract_salary_periodized_v1',
      'hourly_base_salary' => 'hourly_rate_times_eligible_minutes_v1',
      'daily_base_salary' => 'daily_rate_times_eligible_days_v1',
      'transport_allowance' ||
      'food_allowance' ||
      'housing_allowance' ||
      'responsibility_allowance' => 'allowance_basis_and_proration_v1',
      'overtime' => 'approved_overtime_rate_and_factor_v1',
      'night_shift_allowance' => 'night_policy_rate_times_minutes_v1',
      'absence_deduction' => 'absence_policy_salary_proration_v1',
      'lateness_deduction' => 'lateness_policy_scheduled_minutes_v1',
      'early_departure_deduction' =>
        'early_departure_policy_scheduled_minutes_v1',
      'nssf_employee_contribution' => 'approved_nssf_policy_v1',
      'employer_nssf_contribution' => 'approved_nssf_employer_policy_v1',
      'income_tax_withholding' => 'income_tax_policy_with_historical_fx_v1',
      'salary_advance_repayment' ||
      'loan_installment' => 'scheduled_installment_exact_amount_v1',
      _ when code.startsWith('unpaid_leave_') =>
        'approved_leave_policy_salary_proration_v1',
      _
          when {
            'commission',
            'bonus',
            'incentive',
            'custom_earning',
            'custom_deduction',
            'approved_legal_deduction',
          }.contains(code) =>
        'recorded_input_exact_amount_v1',
      _ => 'source_linked_amount_v1',
    };
    await tx.execute(
      Sql.named('''
        INSERT INTO hr.payroll_run_line(company_id,run_id,employee_id,line_no,
          code,kind,currency,amount_minor,source_kind,source_id,
          calculation_method,loan_installment_id,branch_id)
        VALUES(CAST(@company AS uuid),CAST(@run AS uuid),CAST(@employee AS uuid),
          @number,@code,@kind,@currency,@amount,@source_kind,CAST(@source AS uuid),
          @calculation_method,CAST(@installment AS uuid),CAST(@branch AS uuid))
      '''),
      parameters: {
        'company': company,
        'run': run,
        'employee': employee,
        'number': number,
        'code': code,
        'currency': currency,
        'amount': amount,
        'kind': kind,
        'source_kind': sourceKind,
        'source': sourceId,
        'calculation_method': calculationMethod,
        'installment': loanInstallmentId,
        'branch': branchId,
      },
    );
  }

  Future<({int lines, int issues})> _addNightShiftAllowance({
    required Session tx,
    required String company,
    required String run,
    required String employee,
    required Object? attendanceTotals,
    required int firstLine,
    required int firstIssue,
    required Map<String, Map<String, BigInt>> totals,
  }) async {
    if (attendanceTotals is! Map<String, dynamic>) {
      return (lines: 0, issues: 0);
    }
    final records = attendanceTotals['night_shift_allowance_records'];
    if (records is! List || records.isEmpty) return (lines: 0, issues: 0);
    var lines = 0;
    var issues = 0;
    final policies = <String, ({int minutes, int lbp, int usd})>{};
    for (final record in records) {
      if (record is! Map<String, dynamic> ||
          record['policy_id'] is! String ||
          record['minutes'] is! int ||
          (record['minutes'] as int) <= 0 ||
          record['work_date'] is! String) {
        issues++;
        continue;
      }
      final id = record['policy_id'] as String;
      final lbp = int.tryParse(record['lbp_minor_per_hour']?.toString() ?? '');
      final usd = int.tryParse(record['usd_minor_per_hour']?.toString() ?? '');
      if (lbp == null ||
          usd == null ||
          lbp < 0 ||
          usd < 0 ||
          (lbp == 0 && usd == 0)) {
        issues++;
        continue;
      }
      final prior = policies[id];
      if (prior != null && (prior.lbp != lbp || prior.usd != usd)) {
        issues++;
        continue;
      }
      policies[id] = (
        minutes: (prior?.minutes ?? 0) + (record['minutes'] as int),
        lbp: lbp,
        usd: usd,
      );
    }

    Future<void> addIssue() async {
      await _insertIssue(
        tx,
        company,
        run,
        firstIssue + issues,
        employee,
        'night_allowance_policy_required',
        const {},
      );
      issues++;
    }

    if (issues > 0) await addIssue();
    for (final entry in policies.entries) {
      for (final rate in {
        'LBP': entry.value.lbp,
        'USD': entry.value.usd,
      }.entries) {
        if (rate.value == 0) continue;
        final amount = nightShiftAllowanceMinor(
          rateMinorPerHour: rate.value,
          minutes: entry.value.minutes,
        );
        if (amount == null) {
          await _insertIssue(
            tx,
            company,
            run,
            firstIssue + issues,
            employee,
            'night_allowance_policy_required',
            {'currency': rate.key},
          );
          issues++;
          continue;
        }
        if (amount == 0) continue;
        await _insertLine(
          tx,
          company,
          run,
          employee,
          firstLine + lines,
          'night_shift_allowance',
          'earning',
          rate.key,
          amount,
          'night_policy',
          entry.key,
        );
        lines++;
        _addTotal(totals, rate.key, 'earning', BigInt.from(amount));
      }
    }
    return (lines: lines, issues: issues);
  }

  Future<({int lines, int issues})> _addApprovedOvertime({
    required Session tx,
    required String company,
    required String run,
    required String employee,
    required Object? attendanceTotals,
    required String payBasis,
    required Map<String, int> baseRatesMinor,
    required int firstLine,
    required int firstIssue,
    required Map<String, Map<String, BigInt>> totals,
  }) async {
    if (attendanceTotals is! Map<String, dynamic>) {
      return (lines: 0, issues: 0);
    }
    final records = attendanceTotals['approved_overtime'];
    if (records is! List || records.isEmpty) return (lines: 0, issues: 0);
    var lines = 0;
    var issues = 0;
    Future<void> addIssue(String code, Map<String, Object?> details) async {
      await _insertIssue(
        tx,
        company,
        run,
        firstIssue + issues,
        employee,
        code,
        details,
      );
      issues++;
    }

    if (baseRatesMinor.isEmpty || payBasis == 'commission') {
      await addIssue('overtime_pay_basis_required', {'pay_basis': payBasis});
      return (lines: lines, issues: issues);
    }
    for (final record in records) {
      if (record is! Map<String, dynamic> ||
          record['request_id'] is! String ||
          record['minutes'] is! int ||
          record['factor_basis_points'] is! int ||
          record['category'] is! String) {
        await addIssue('overtime_attendance_review_required', const {});
        continue;
      }
      final category = record['category'] as String;
      if (category == 'public_holiday') {
        await addIssue('overtime_holiday_pay_policy_required', {
          'work_date': record['work_date'],
        });
        continue;
      }
      final requiredWorkMinutes = payBasis == 'monthly'
          ? attendanceTotals['required_work_minutes']
          : payBasis == 'daily' && category == 'company_holiday'
          ? record['scheduled_work_minutes']
          : record['required_work_minutes'];
      for (final rate in baseRatesMinor.entries) {
        if (rate.value <= 0) continue;
        final amount = overtimeEarningMinor(
          rateMinor: rate.value,
          minutes: record['minutes'] as int,
          factorBasisPoints: record['factor_basis_points'] as int,
          category: category,
          payBasis: payBasis,
          requiredWorkMinutes: requiredWorkMinutes is int
              ? requiredWorkMinutes
              : null,
        );
        if (amount == null) {
          await addIssue('overtime_pay_basis_required', {
            'pay_basis': payBasis,
            'category': category,
            'currency': rate.key,
          });
          continue;
        }
        if (amount == 0) continue;
        await _insertLine(
          tx,
          company,
          run,
          employee,
          firstLine + lines,
          'overtime',
          'earning',
          rate.key,
          amount,
          'attendance',
          record['request_id'] as String,
        );
        lines++;
        _addTotal(totals, rate.key, 'earning', BigInt.from(amount));
      }
    }
    return (lines: lines, issues: issues);
  }

  Future<({bool applied, int lines, int issues})> _addCompensationPayroll({
    required Session tx,
    required String company,
    required String run,
    required String employee,
    required DateTime starts,
    required DateTime ends,
    required String payrollFrequency,
    required Object? attendanceTotals,
    required String? attendancePeriodId,
    required DateTime hireDate,
    required int? prorationPeriodUnits,
    required int? prorationEligibleUnits,
    required Map<String, dynamic> compensationSnapshot,
    required Map<String, dynamic> schedule,
    required Map<String, Map<String, dynamic>> holidays,
    required Map<String, Map<String, BigInt>> totals,
    required int firstIssue,
  }) async {
    final changeCount = compensationSnapshot['change_count'] as int;
    if (changeCount > 0) {
      await _insertIssue(
        tx,
        company,
        run,
        firstIssue,
        employee,
        'compensation_change_during_period',
        {'effective_changes': changeCount},
      );
      return (applied: true, lines: 0, issues: 1);
    }
    final current = compensationSnapshot['current'];
    if (current is! Map<String, dynamic>) {
      return (applied: false, lines: 0, issues: 0);
    }

    var lines = 0;
    var issues = 0;
    Future<void> addIssue(
      String code, [
      Map<String, Object?> details = const {},
    ]) async {
      await _insertIssue(
        tx,
        company,
        run,
        firstIssue + issues,
        employee,
        code,
        details,
      );
      issues++;
    }

    final compensation = await cipher.decrypt(
      base64Decode(current['payload_ciphertext'] as String),
      company: company,
      employee: employee,
    );
    final basis = compensation['pay_basis'];
    if (basis is! String || !{'monthly', 'daily', 'hourly'}.contains(basis)) {
      await addIssue('invalid_compensation_pay_basis');
      return (applied: true, lines: lines, issues: issues);
    }
    int? minorUnits(Object? value) {
      final number = value is num
          ? value.toDouble()
          : value is String
          ? double.tryParse(value)
          : null;
      if (number == null ||
          !number.isFinite ||
          number < 0 ||
          number > 1000000000000) {
        return null;
      }
      final scaled = number * 100;
      final rounded = scaled.round();
      return (scaled - rounded).abs() <= 0.000001 ? rounded : null;
    }

    int? applyPartialProration(int? amount, String amountBasis) {
      if (amountBasis != 'monthly' ||
          prorationPeriodUnits == null ||
          prorationEligibleUnits == null) {
        return amount;
      }
      if (amount == null) return null;
      return proratedPayrollAmountMinor(
        periodAmountMinor: amount,
        eligibleUnits: prorationEligibleUnits,
        periodUnits: prorationPeriodUnits,
      );
    }

    final base = <String, int>{};
    final transport = <String, int>{};
    final food = <String, int>{};
    final housing = <String, int>{};
    final responsibility = <String, int>{};
    for (final (currency, key) in [('LBP', 'base_lbp'), ('USD', 'base_usd')]) {
      final amount = minorUnits(compensation[key] ?? 0);
      if (amount == null) {
        await addIssue('invalid_compensation_salary', {'currency': currency});
        return (applied: true, lines: lines, issues: issues);
      }
      base[currency] = amount;
    }
    for (final (currency, key) in [
      ('LBP', 'transport_lbp'),
      ('USD', 'transport_usd'),
    ]) {
      final amount = minorUnits(compensation[key] ?? 0);
      if (amount == null) {
        await addIssue('invalid_compensation_allowance', {
          'currency': currency,
        });
        return (applied: true, lines: lines, issues: issues);
      }
      transport[currency] = amount;
    }
    for (final (currency, key) in [('LBP', 'food_lbp'), ('USD', 'food_usd')]) {
      final amount = minorUnits(compensation[key] ?? 0);
      if (amount == null) {
        await addIssue('invalid_compensation_allowance', {
          'currency': currency,
          'allowance': 'food',
        });
        return (applied: true, lines: lines, issues: issues);
      }
      food[currency] = amount;
    }
    for (final (currency, key) in [
      ('LBP', 'housing_lbp'),
      ('USD', 'housing_usd'),
    ]) {
      final amount = minorUnits(compensation[key] ?? 0);
      if (amount == null) {
        await addIssue('invalid_compensation_allowance', {
          'currency': currency,
          'allowance': 'housing',
        });
        return (applied: true, lines: lines, issues: issues);
      }
      housing[currency] = amount;
    }
    for (final (currency, key) in [
      ('LBP', 'responsibility_lbp'),
      ('USD', 'responsibility_usd'),
    ]) {
      final amount = minorUnits(compensation[key] ?? 0);
      if (amount == null) {
        await addIssue('invalid_compensation_allowance', {
          'currency': currency,
          'allowance': 'responsibility',
        });
        return (applied: true, lines: lines, issues: issues);
      }
      responsibility[currency] = amount;
    }
    if (base.values.every((amount) => amount == 0)) {
      await addIssue('invalid_compensation_salary');
      return (applied: true, lines: lines, issues: issues);
    }

    final earnings = <String, int>{};
    for (final entry in base.entries) {
      if (entry.value == 0) continue;
      final unproratedAmount = switch (basis) {
        'hourly' => hourlyPayrollEarningsMinor(
          rateMinor: entry.value,
          attendanceTotals: attendanceTotals is Map<String, dynamic>
              ? attendanceTotals
              : null,
          periodFrequency: payrollFrequency,
          startsOn: starts,
          endsOn: ends,
        ),
        'daily' => dailyPayrollEarningsMinor(
          rateMinor: entry.value,
          attendanceTotals: attendanceTotals is Map<String, dynamic>
              ? attendanceTotals
              : null,
          periodFrequency: payrollFrequency,
          startsOn: starts,
          endsOn: ends,
        ),
        _ => payrollSalaryAmountMinor(
          salaryMinor: entry.value,
          periodFrequency: payrollFrequency,
          salaryFrequency: 'monthly',
          startsOn: starts,
          endsOn: ends,
        ),
      };
      final amount = applyPartialProration(unproratedAmount, basis);
      if (amount == null) {
        await addIssue(
          basis == 'hourly'
              ? 'hourly_attendance_or_overtime_review_required'
              : basis == 'daily'
              ? 'daily_attendance_or_partial_day_review_required'
              : 'unsupported_salary_frequency',
          {'currency': entry.key, 'pay_basis': basis},
        );
        return (applied: true, lines: lines, issues: issues);
      }
      earnings[entry.key] = amount;
    }

    final overtimeBaseRates = Map<String, int>.from(earnings);
    final leaveResult = await _addApprovedLeavePayroll(
      tx: tx,
      company: company,
      run: run,
      employee: employee,
      starts: starts,
      ends: ends,
      salaryByCurrency: basis == 'monthly' ? earnings : base,
      payBasis: basis,
      firstLine: lines + 1,
      totals: totals,
      firstIssue: firstIssue + issues,
      hireDate: hireDate,
      schedule: schedule,
      holidays: holidays,
    );
    lines += leaveResult.lines;
    issues += leaveResult.issues;
    if (basis == 'monthly') {
      for (final entry in earnings.entries) {
        if (entry.value <= 0) continue;
        final absenceResult = await _addAbsenceDeduction(
          tx: tx,
          company: company,
          run: run,
          employee: employee,
          starts: starts,
          ends: ends,
          salaryMinor: entry.value,
          currency: entry.key,
          attendanceTotals: attendanceTotals,
          attendancePeriodId: attendancePeriodId,
          firstLine: lines + 1,
          firstIssue: firstIssue + issues,
          totals: totals,
        );
        lines += absenceResult.lines;
        issues += absenceResult.issues;
      }
    }
    if (basis == 'monthly') {
      for (final entry in leaveResult.offsetByCurrency.entries) {
        final periodEarning = earnings[entry.key] ?? 0;
        earnings[entry.key] = periodEarning - entry.value;
      }
    }

    for (final entry in earnings.entries) {
      if (entry.value <= 0) continue;
      await _insertLine(
        tx,
        company,
        run,
        employee,
        ++lines,
        basis == 'hourly'
            ? 'hourly_base_salary'
            : basis == 'daily'
            ? 'daily_base_salary'
            : 'base_salary',
        'earning',
        entry.key,
        entry.value,
        'compensation',
            current['id'] as String,
      );
      _addTotal(totals, entry.key, 'earning', BigInt.from(entry.value));
    }

    final overtimeResult = await _addApprovedOvertime(
      tx: tx,
      company: company,
      run: run,
      employee: employee,
      attendanceTotals: attendanceTotals,
      payBasis: basis,
      baseRatesMinor: basis == 'monthly' ? overtimeBaseRates : base,
      firstLine: lines + 1,
      firstIssue: firstIssue + issues,
      totals: totals,
    );
    lines += overtimeResult.lines;
    issues += overtimeResult.issues;

    final nightAllowanceResult = await _addNightShiftAllowance(
      tx: tx,
      company: company,
      run: run,
      employee: employee,
      attendanceTotals: attendanceTotals,
      firstLine: lines + 1,
      firstIssue: firstIssue + issues,
      totals: totals,
    );
    lines += nightAllowanceResult.lines;
    issues += nightAllowanceResult.issues;

    final transportBasis =
        compensation['transport_basis'] as String? ?? 'monthly';
    for (final entry in transport.entries) {
      if (entry.value == 0) continue;
      final unproratedAmount = compensationAllowanceMinor(
        rateMinor: entry.value,
        basis: transportBasis,
        periodFrequency: payrollFrequency,
        startsOn: starts,
        endsOn: ends,
        attendanceTotals: attendanceTotals is Map<String, dynamic>
            ? attendanceTotals
            : null,
      );
      final amount = applyPartialProration(unproratedAmount, transportBasis);
      if (amount == null) {
        await addIssue(
          transportBasis == 'monthly'
              ? 'transport_allowance_period_required'
              : 'transport_allowance_attendance_required',
          {
            'currency': entry.key,
            'transport_basis': transportBasis,
            'pay_basis': basis,
          },
        );
        continue;
      }
      if (amount == 0) continue;
      await _insertLine(
        tx,
        company,
        run,
        employee,
        ++lines,
        'transport_allowance',
        'earning',
        entry.key,
        amount,
        'compensation',
        rows.single[0] as String,
      );
      _addTotal(totals, entry.key, 'earning', BigInt.from(amount));
    }

    final foodBasis = compensation['food_basis'] as String? ?? 'monthly';
    for (final entry in food.entries) {
      if (entry.value == 0) continue;
      final unproratedAmount = compensationAllowanceMinor(
        rateMinor: entry.value,
        basis: foodBasis,
        periodFrequency: payrollFrequency,
        startsOn: starts,
        endsOn: ends,
        attendanceTotals: attendanceTotals is Map<String, dynamic>
            ? attendanceTotals
            : null,
      );
      final amount = applyPartialProration(unproratedAmount, foodBasis);
      if (amount == null) {
        await addIssue(
          foodBasis == 'monthly'
              ? 'food_allowance_period_required'
              : 'food_allowance_attendance_required',
          {'currency': entry.key, 'food_basis': foodBasis, 'pay_basis': basis},
        );
        continue;
      }
      if (amount == 0) continue;
      await _insertLine(
        tx,
        company,
        run,
        employee,
        ++lines,
        'food_allowance',
        'earning',
        entry.key,
        amount,
        'compensation',
        rows.single[0] as String,
      );
      _addTotal(totals, entry.key, 'earning', BigInt.from(amount));
    }

    final housingBasis = compensation['housing_basis'] as String? ?? 'monthly';
    for (final entry in housing.entries) {
      if (entry.value == 0) continue;
      final unproratedAmount = compensationAllowanceMinor(
        rateMinor: entry.value,
        basis: housingBasis,
        periodFrequency: payrollFrequency,
        startsOn: starts,
        endsOn: ends,
        attendanceTotals: attendanceTotals is Map<String, dynamic>
            ? attendanceTotals
            : null,
      );
      final amount = applyPartialProration(unproratedAmount, housingBasis);
      if (amount == null) {
        await addIssue(
          housingBasis == 'monthly'
              ? 'housing_allowance_period_required'
              : 'housing_allowance_attendance_required',
          {
            'currency': entry.key,
            'housing_basis': housingBasis,
            'pay_basis': basis,
          },
        );
        continue;
      }
      if (amount == 0) continue;
      await _insertLine(
        tx,
        company,
        run,
        employee,
        ++lines,
        'housing_allowance',
        'earning',
        entry.key,
        amount,
        'compensation',
        rows.single[0] as String,
      );
      _addTotal(totals, entry.key, 'earning', BigInt.from(amount));
    }

    final responsibilityBasis =
        compensation['responsibility_basis'] as String? ?? 'monthly';
    for (final entry in responsibility.entries) {
      if (entry.value == 0) continue;
      final unproratedAmount = compensationAllowanceMinor(
        rateMinor: entry.value,
        basis: responsibilityBasis,
        periodFrequency: payrollFrequency,
        startsOn: starts,
        endsOn: ends,
        attendanceTotals: attendanceTotals is Map<String, dynamic>
            ? attendanceTotals
            : null,
      );
      final amount = applyPartialProration(
        unproratedAmount,
        responsibilityBasis,
      );
      if (amount == null) {
        await addIssue(
          responsibilityBasis == 'monthly'
              ? 'responsibility_allowance_period_required'
              : 'responsibility_allowance_attendance_required',
          {
            'currency': entry.key,
            'responsibility_basis': responsibilityBasis,
            'pay_basis': basis,
          },
        );
        continue;
      }
      if (amount == 0) continue;
      await _insertLine(
        tx,
        company,
        run,
        employee,
        ++lines,
        'responsibility_allowance',
        'earning',
        entry.key,
        amount,
        'compensation',
        rows.single[0] as String,
      );
      _addTotal(totals, entry.key, 'earning', BigInt.from(amount));
    }

    return (applied: true, lines: lines, issues: issues);
  }

  Future<({int lines, int issues})> _addEarlyDepartureDeduction({
    required Session tx,
    required String company,
    required String run,
    required String employee,
    required DateTime starts,
    required DateTime ends,
    required int salaryMinor,
    required String currency,
    required Object? attendanceTotals,
    required String? attendancePeriodId,
    required int firstLine,
    required int firstIssue,
    required Map<String, Map<String, BigInt>> totals,
  }) async {
    if (attendanceTotals is! Map<String, dynamic>) {
      await _insertIssue(
        tx,
        company,
        run,
        firstIssue,
        employee,
        'early_departure_attendance_snapshot_invalid',
        {},
      );
      return (lines: 0, issues: 1);
    }
    final rawEarlyMinutes = attendanceTotals['left_early_minutes'];
    if (rawEarlyMinutes is! int || rawEarlyMinutes < 0) {
      await _insertIssue(
        tx,
        company,
        run,
        firstIssue,
        employee,
        'early_departure_attendance_snapshot_invalid',
        {},
      );
      return (lines: 0, issues: 1);
    }
    if (rawEarlyMinutes == 0) return (lines: 0, issues: 0);
    if (attendancePeriodId == null ||
        !RegExp(
          r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[1-8][0-9a-fA-F]{3}-[89abAB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}$',
        ).hasMatch(attendancePeriodId)) {
      await _insertIssue(
        tx,
        company,
        run,
        firstIssue,
        employee,
        'early_departure_attendance_snapshot_invalid',
        {},
      );
      return (lines: 0, issues: 1);
    }
    final midPeriodPolicyRows = await tx.execute(
      Sql.named('''
        SELECT 1 FROM hr.company_early_departure_deduction_policy
        WHERE company_id=CAST(@company AS uuid)
          AND effective_from>CAST(@starts AS date)
          AND effective_from<=CAST(@ends AS date)
        LIMIT 1
      '''),
      parameters: {
        'company': company,
        'starts': _dateText(starts),
        'ends': _dateText(ends),
      },
    );
    if (midPeriodPolicyRows.isNotEmpty) {
      await _insertIssue(
        tx,
        company,
        run,
        firstIssue,
        employee,
        'early_departure_deduction_policy_change_during_period',
        {},
      );
      return (lines: 0, issues: 1);
    }
    final policyRows = await tx.execute(
      Sql.named('''
        SELECT basis FROM hr.company_early_departure_deduction_policy
        WHERE company_id=CAST(@company AS uuid)
          AND effective_from<=CAST(@starts AS date)
        ORDER BY effective_from DESC,id DESC LIMIT 1
      '''),
      parameters: {'company': company, 'starts': _dateText(starts)},
    );
    if (policyRows.isEmpty ||
        policyRows.single[0] != 'scheduled_minute_proration') {
      await _insertIssue(
        tx,
        company,
        run,
        firstIssue,
        employee,
        'early_departure_deduction_policy_required',
        {'left_early_minutes': rawEarlyMinutes},
      );
      return (lines: 0, issues: 1);
    }
    final requiredMinutes = attendanceTotals['required_work_minutes'];
    final line = requiredMinutes is int
        ? calculateEarlyDepartureDeduction(
            earlyMinutes: rawEarlyMinutes,
            requiredWorkMinutes: requiredMinutes,
            baseSalaryMinor: salaryMinor,
            currency: currency,
            attendancePeriodId: attendancePeriodId,
          )
        : null;
    if (line == null) {
      await _insertIssue(
        tx,
        company,
        run,
        firstIssue,
        employee,
        'early_departure_attendance_snapshot_invalid',
        {
          'left_early_minutes': rawEarlyMinutes,
          'required_work_minutes': requiredMinutes,
        },
      );
      return (lines: 0, issues: 1);
    }
    await _insertLine(
      tx,
      company,
      run,
      employee,
      firstLine,
      line.code,
      'deduction',
      line.currency,
      line.amountMinor,
      line.sourceKind!,
      line.sourceId!,
    );
    _addTotal(
      totals,
      line.currency,
      'deduction',
      BigInt.from(line.amountMinor),
    );
    return (lines: 1, issues: 0);
  }

  Future<({int lines, int issues})> _addLatenessDeduction({
    required Session tx,
    required String company,
    required String run,
    required String employee,
    required DateTime starts,
    required DateTime ends,
    required int salaryMinor,
    required String currency,
    required Object? attendanceTotals,
    required String? attendancePeriodId,
    required int firstLine,
    required int firstIssue,
    required Map<String, Map<String, BigInt>> totals,
  }) async {
    if (attendanceTotals is! Map<String, dynamic>) {
      await _insertIssue(
        tx,
        company,
        run,
        firstIssue,
        employee,
        'lateness_attendance_snapshot_invalid',
        {},
      );
      return (lines: 0, issues: 1);
    }
    final rawLateMinutes = attendanceTotals['late_minutes'];
    if (rawLateMinutes is! int || rawLateMinutes < 0) {
      await _insertIssue(
        tx,
        company,
        run,
        firstIssue,
        employee,
        'lateness_attendance_snapshot_invalid',
        {},
      );
      return (lines: 0, issues: 1);
    }
    if (rawLateMinutes == 0) return (lines: 0, issues: 0);
    if (attendancePeriodId == null ||
        !RegExp(
          r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[1-8][0-9a-fA-F]{3}-[89abAB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}$',
        ).hasMatch(attendancePeriodId)) {
      await _insertIssue(
        tx,
        company,
        run,
        firstIssue,
        employee,
        'lateness_attendance_snapshot_invalid',
        {},
      );
      return (lines: 0, issues: 1);
    }
    final midPeriodPolicyRows = await tx.execute(
      Sql.named('''
        SELECT 1 FROM hr.company_lateness_deduction_policy
        WHERE company_id=CAST(@company AS uuid)
          AND effective_from>CAST(@starts AS date)
          AND effective_from<=CAST(@ends AS date)
        LIMIT 1
      '''),
      parameters: {
        'company': company,
        'starts': _dateText(starts),
        'ends': _dateText(ends),
      },
    );
    if (midPeriodPolicyRows.isNotEmpty) {
      await _insertIssue(
        tx,
        company,
        run,
        firstIssue,
        employee,
        'lateness_deduction_policy_change_during_period',
        {},
      );
      return (lines: 0, issues: 1);
    }
    final policyRows = await tx.execute(
      Sql.named('''
        SELECT basis FROM hr.company_lateness_deduction_policy
        WHERE company_id=CAST(@company AS uuid)
          AND effective_from<=CAST(@starts AS date)
        ORDER BY effective_from DESC,id DESC LIMIT 1
      '''),
      parameters: {'company': company, 'starts': _dateText(starts)},
    );
    if (policyRows.isEmpty ||
        policyRows.single[0] != 'scheduled_minute_proration') {
      await _insertIssue(
        tx,
        company,
        run,
        firstIssue,
        employee,
        'lateness_deduction_policy_required',
        {'late_minutes': rawLateMinutes},
      );
      return (lines: 0, issues: 1);
    }
    final requiredMinutes = attendanceTotals['required_work_minutes'];
    final line = requiredMinutes is int
        ? calculateLatenessDeduction(
            lateMinutes: rawLateMinutes,
            requiredWorkMinutes: requiredMinutes,
            baseSalaryMinor: salaryMinor,
            currency: currency,
            attendancePeriodId: attendancePeriodId,
          )
        : null;
    if (line == null) {
      await _insertIssue(
        tx,
        company,
        run,
        firstIssue,
        employee,
        'lateness_attendance_snapshot_invalid',
        {
          'late_minutes': rawLateMinutes,
          'required_work_minutes': requiredMinutes,
        },
      );
      return (lines: 0, issues: 1);
    }
    await _insertLine(
      tx,
      company,
      run,
      employee,
      firstLine,
      line.code,
      'deduction',
      line.currency,
      line.amountMinor,
      line.sourceKind!,
      line.sourceId!,
    );
    _addTotal(
      totals,
      line.currency,
      'deduction',
      BigInt.from(line.amountMinor),
    );
    return (lines: 1, issues: 0);
  }

  Future<({int lines, int issues})> _addAbsenceDeduction({
    required Session tx,
    required String company,
    required String run,
    required String employee,
    required DateTime starts,
    required DateTime ends,
    required int salaryMinor,
    required String currency,
    required Object? attendanceTotals,
    required String? attendancePeriodId,
    required int firstLine,
    required int firstIssue,
    required Map<String, Map<String, BigInt>> totals,
  }) async {
    if (attendanceTotals is! Map<String, dynamic>) {
      await _insertIssue(
        tx,
        company,
        run,
        firstIssue,
        employee,
        'absence_attendance_snapshot_invalid',
        {},
      );
      return (lines: 0, issues: 1);
    }
    final rawAbsenceDays = attendanceTotals['unjustified_absence_days'];
    if (rawAbsenceDays is! int || rawAbsenceDays < 0) {
      await _insertIssue(
        tx,
        company,
        run,
        firstIssue,
        employee,
        'absence_attendance_snapshot_invalid',
        {},
      );
      return (lines: 0, issues: 1);
    }
    if (rawAbsenceDays == 0) return (lines: 0, issues: 0);
    final approvedLeaveRows = await tx.execute(
      Sql.named('''
        SELECT 1
        FROM hr.employee_leave
        WHERE company_id=CAST(@company AS uuid)
          AND employee_id=CAST(@employee AS uuid) AND status='approved'
          AND starts_on<=CAST(@ends AS date) AND ends_on>=CAST(@starts AS date)
        LIMIT 1
      '''),
      parameters: {
        'company': company,
        'employee': employee,
        'starts': _dateText(starts),
        'ends': _dateText(ends),
      },
    );
    if (approvedLeaveRows.isNotEmpty) {
      await _insertIssue(
        tx,
        company,
        run,
        firstIssue,
        employee,
        'absence_leave_snapshot_mismatch',
        {'unjustified_absence_days': rawAbsenceDays},
      );
      return (lines: 0, issues: 1);
    }
    if (attendancePeriodId == null ||
        !RegExp(
          r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[1-8][0-9a-fA-F]{3}-[89abAB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}$',
        ).hasMatch(attendancePeriodId)) {
      await _insertIssue(
        tx,
        company,
        run,
        firstIssue,
        employee,
        'absence_attendance_snapshot_invalid',
        {},
      );
      return (lines: 0, issues: 1);
    }
    final midPeriodPolicyRows = await tx.execute(
      Sql.named('''
        SELECT 1 FROM hr.company_absence_deduction_policy
        WHERE company_id=CAST(@company AS uuid)
          AND effective_from>CAST(@starts AS date)
          AND effective_from<=CAST(@ends AS date)
        LIMIT 1
      '''),
      parameters: {
        'company': company,
        'starts': _dateText(starts),
        'ends': _dateText(ends),
      },
    );
    if (midPeriodPolicyRows.isNotEmpty) {
      await _insertIssue(
        tx,
        company,
        run,
        firstIssue,
        employee,
        'absence_deduction_policy_change_during_period',
        {},
      );
      return (lines: 0, issues: 1);
    }
    final policyRows = await tx.execute(
      Sql.named('''
        SELECT basis FROM hr.company_absence_deduction_policy
        WHERE company_id=CAST(@company AS uuid)
          AND effective_from<=CAST(@starts AS date)
        ORDER BY effective_from DESC,id DESC LIMIT 1
      '''),
      parameters: {'company': company, 'starts': _dateText(starts)},
    );
    if (policyRows.isEmpty) {
      await _insertIssue(
        tx,
        company,
        run,
        firstIssue,
        employee,
        'absence_deduction_policy_required',
        {'unjustified_absence_days': rawAbsenceDays},
      );
      return (lines: 0, issues: 1);
    }
    final rawBasis = policyRows.single[0] as String;
    final basis = switch (rawBasis) {
      'scheduled_workday' => AbsenceDeductionBasis.scheduledWorkday,
      'calendar_day' => AbsenceDeductionBasis.calendarDay,
      _ => null,
    };
    final rawScheduledDays = attendanceTotals['required_work_days'];
    final units = switch (basis) {
      AbsenceDeductionBasis.scheduledWorkday =>
        rawScheduledDays is int ? rawScheduledDays : null,
      AbsenceDeductionBasis.calendarDay => ends.difference(starts).inDays + 1,
      null => null,
    };
    if (basis == null ||
        units == null ||
        units <= 0 ||
        rawAbsenceDays > units) {
      await _insertIssue(
        tx,
        company,
        run,
        firstIssue,
        employee,
        'absence_attendance_snapshot_invalid',
        {
          'unjustified_absence_days': rawAbsenceDays,
          'required_work_days': rawScheduledDays,
          'basis': rawBasis,
        },
      );
      return (lines: 0, issues: 1);
    }
    final line = calculateAbsenceDeduction(
      absenceDays: rawAbsenceDays,
      unitsInPayrollPeriod: units,
      baseSalaryMinor: salaryMinor,
      currency: currency,
      attendancePeriodId: attendancePeriodId,
    );
    if (line == null) {
      await _insertIssue(
        tx,
        company,
        run,
        firstIssue,
        employee,
        'absence_attendance_snapshot_invalid',
        {'unjustified_absence_days': rawAbsenceDays, 'units': units},
      );
      return (lines: 0, issues: 1);
    }
    await _insertLine(
      tx,
      company,
      run,
      employee,
      firstLine,
      line.code,
      'deduction',
      line.currency,
      line.amountMinor,
      line.sourceKind!,
      line.sourceId!,
    );
    _addTotal(
      totals,
      line.currency,
      'deduction',
      BigInt.from(line.amountMinor),
    );
    return (lines: 1, issues: 0);
  }

  Future<({int lines, int issues})> _addIncomeTaxDeduction({
    required Session tx,
    required String company,
    required String run,
    required String employee,
    required DateTime hireDate,
    required List<int>? privatePayload,
    required DateTime starts,
    required DateTime ends,
    required int firstIssue,
    required Map<String, Map<String, BigInt>> totals,
  }) async {
    if (privatePayload == null) return (lines: 0, issues: 0);
    final declaration = await cipher.decrypt(
      privatePayload,
      company: company,
      employee: employee,
    );
    final methodText = declaration['income_tax_method'];
    final policyRows = await tx.execute(
      Sql.named('''
        SELECT id::text,effective_from::text,eligible_earning_codes,
          exempt_earning_codes,annual_brackets::text,
          annual_personal_deduction_lbp_minor::text,
          annual_spouse_deduction_lbp_minor::text,
          annual_child_deduction_lbp_minor::text,
          daily_deduction_per_worked_day_lbp_minor::text,legal_reference,
          legal_source_url,legal_reviewed_on::text,piecework_rate_basis_points
        FROM hr.company_payroll_income_tax_policy
        WHERE company_id=CAST(@company AS uuid)
          AND effective_from<=CAST(@starts AS date)
        ORDER BY effective_from DESC,id DESC LIMIT 1
      '''),
      parameters: {'company': company, 'starts': _dateText(starts)},
    );
    final taxableEarnings = await tx.execute(
      Sql.named('''
        SELECT currency,code,SUM(amount_minor)::text
        FROM hr.payroll_run_line
        WHERE company_id=CAST(@company AS uuid)
          AND run_id=CAST(@run AS uuid)
          AND employee_id=CAST(@employee AS uuid) AND kind='earning'
        GROUP BY currency,code ORDER BY currency,code
      '''),
      parameters: {'company': company, 'run': run, 'employee': employee},
    );
    if (taxableEarnings.isEmpty && methodText is! String) {
      return (lines: 0, issues: 0);
    }
    if (policyRows.isEmpty) {
      if (methodText == null || methodText == '') {
        return (lines: 0, issues: 0);
      }
      await _insertIssue(
        tx,
        company,
        run,
        firstIssue,
        employee,
        'income_tax_policy_required',
        {'method': methodText},
      );
      return (lines: 0, issues: 1);
    }
    final policy = policyRows.single;
    final policyId = policy[0] as String;
    final pieceworkRateBasisPoints = policy[12] as int?;
    if (methodText == 'piecework' && pieceworkRateBasisPoints == null) {
      await _insertIssue(
        tx,
        company,
        run,
        firstIssue,
        employee,
        'income_tax_piecework_rate_required',
        {'policy_id': policyId},
      );
      return (lines: 0, issues: 1);
    }
    final midPeriodPolicy = await tx.execute(
      Sql.named('''
        SELECT 1 FROM hr.company_payroll_income_tax_policy
        WHERE company_id=CAST(@company AS uuid)
          AND effective_from>CAST(@starts AS date)
          AND effective_from<=CAST(@ends AS date)
        LIMIT 1
      '''),
      parameters: {
        'company': company,
        'starts': _dateText(starts),
        'ends': _dateText(ends),
      },
    );
    if (midPeriodPolicy.isNotEmpty) {
      await _insertIssue(
        tx,
        company,
        run,
        firstIssue,
        employee,
        'income_tax_policy_change_during_period',
        {'policy_id': policyId},
      );
      return (lines: 0, issues: 1);
    }
    if (ends.year != starts.year) {
      await _insertIssue(
        tx,
        company,
        run,
        firstIssue,
        employee,
        'income_tax_period_crosses_tax_year',
        {'starts_on': _dateText(starts), 'ends_on': _dateText(ends)},
      );
      return (lines: 0, issues: 1);
    }
    final reviewedOn = DateTime.tryParse(policy[11] as String? ?? '');
    if (reviewedOn == null ||
        reviewedOn.isAfter(starts) ||
        policy[9] is! String ||
        (policy[9] as String).trim().isEmpty ||
        policy[10] is! String ||
        !(policy[10] as String).startsWith('https://')) {
      await _insertIssue(
        tx,
        company,
        run,
        firstIssue,
        employee,
        'income_tax_policy_source_invalid',
        {'policy_id': policyId, 'reviewed_on': policy[11]},
      );
      return (lines: 0, issues: 1);
    }
    final codes = policy[2] is List
        ? (policy[2] as List).whereType<String>().toSet()
        : <String>{};
    final exemptCodes = policy[3] is List
        ? (policy[3] as List).whereType<String>().toSet()
        : <String>{};
    final selectedEarnings = <String, BigInt>{};
    for (final row in taxableEarnings) {
      final amount = BigInt.tryParse(row[2] as String);
      if (amount == null || amount.isNegative) {
        await _insertIssue(
          tx,
          company,
          run,
          firstIssue,
          employee,
          'income_tax_earning_snapshot_invalid',
          {'currency': row[0], 'code': row[1]},
        );
        return (lines: 0, issues: 1);
      }
      final earningCode = row[1] as String;
      if (!codes.contains(earningCode) && !exemptCodes.contains(earningCode)) {
        await _insertIssue(
          tx,
          company,
          run,
          firstIssue,
          employee,
          'income_tax_earning_treatment_required',
          {'code': earningCode, 'policy_id': policyId},
        );
        return (lines: 0, issues: 1);
      }
      if (codes.contains(earningCode) && amount > BigInt.zero) {
        selectedEarnings.update(
          row[0] as String,
          (current) => current + amount,
          ifAbsent: () => amount,
        );
      }
    }
    if (selectedEarnings.isEmpty) return (lines: 0, issues: 0);
    if (!{
      'progressive',
      'daily_paid_hourly',
      'piecework',
    }.contains(methodText)) {
      await _insertIssue(
        tx,
        company,
        run,
        firstIssue,
        employee,
        'income_tax_declaration_required',
        {'policy_id': policyId},
      );
      return (lines: 0, issues: 1);
    }
    final openingAsOfText = declaration['income_tax_opening_as_of'];
    final openingAsOf = DateTime.tryParse(
      openingAsOfText is String ? openingAsOfText : '',
    );
    final openingIncomeLbp = BigInt.tryParse(
      '${declaration['income_tax_opening_taxable_income_lbp'] ?? '0'}',
    );
    final openingWithheldLbp = BigInt.tryParse(
      '${declaration['income_tax_opening_withheld_lbp'] ?? '0'}',
    );
    final openingDailyDays = declaration['income_tax_opening_daily_work_days'];
    const maxMinor = 0x7fffffffffffffff;
    final firstTaxDay = DateTime(ends.year);
    final zeroOpening =
        openingIncomeLbp == BigInt.zero &&
        openingWithheldLbp == BigInt.zero &&
        openingDailyDays == 0;
    final priorYearOpeningForJanFirst =
        starts == firstTaxDay &&
        openingAsOf == firstTaxDay.subtract(const Duration(days: 1)) &&
        zeroOpening;
    if (openingAsOf == null ||
        !openingAsOf.isBefore(starts) ||
        (openingAsOf.year != ends.year && !priorYearOpeningForJanFirst) ||
        openingIncomeLbp == null ||
        openingWithheldLbp == null ||
        openingIncomeLbp.isNegative ||
        openingWithheldLbp.isNegative ||
        openingIncomeLbp * BigInt.from(100) > BigInt.from(maxMinor) ||
        openingWithheldLbp * BigInt.from(100) > BigInt.from(maxMinor) ||
        openingDailyDays is! int ||
        openingDailyDays < 0 ||
        openingDailyDays > 360) {
      await _insertIssue(
        tx,
        company,
        run,
        firstIssue,
        employee,
        'income_tax_ytd_opening_required',
        {'policy_id': policyId},
      );
      return (lines: 0, issues: 1);
    }
    final primaryEmployer = declaration['income_tax_primary_employer'];
    final dependentSpouse = declaration['income_tax_dependent_spouse'];
    final childCount = declaration['income_tax_eligible_children'];
    if (primaryEmployer is! bool ||
        dependentSpouse is! bool ||
        childCount is! int ||
        childCount < 0 ||
        childCount > 5) {
      await _insertIssue(
        tx,
        company,
        run,
        firstIssue,
        employee,
        'income_tax_declaration_invalid',
        {'policy_id': policyId},
      );
      return (lines: 0, issues: 1);
    }
    List<LebanonPayrollTaxBracket> brackets;
    try {
      final raw = jsonDecode(policy[4] as String) as List;
      brackets = [
        for (final item in raw)
          if (item is Map<String, dynamic>)
            LebanonPayrollTaxBracket(
              annualUpperBoundMinor: item['annual_upper_bound_minor'] as int?,
              rateBasisPoints: item['rate_basis_points'] as int,
            )
          else
            throw const FormatException(),
      ];
    } catch (_) {
      brackets = const [];
    }
    if (!validLebanonPayrollTaxBrackets(brackets)) {
      await _insertIssue(
        tx,
        company,
        run,
        firstIssue,
        employee,
        'income_tax_schedule_invalid',
        {'policy_id': policyId},
      );
      return (lines: 0, issues: 1);
    }

    final rateMonth = DateTime(ends.year, ends.month);
    final fxSnapshot = <String, Object?>{};
    final currencyIncomeLbp = <String, BigInt>{};
    final currencyFx = <String, ({int numerator, int denominator})>{};
    var currentIncome = BigInt.zero;
    for (final entry in selectedEarnings.entries) {
      if (entry.value > BigInt.from(0x7fffffffffffffff)) {
        await _insertIssue(
          tx,
          company,
          run,
          firstIssue,
          employee,
          'income_tax_earning_snapshot_invalid',
          {'currency': entry.key},
        );
        return (lines: 0, issues: 1);
      }
      if (entry.key == 'LBP') {
        currentIncome += entry.value;
        currencyIncomeLbp[entry.key] = entry.value;
        currencyFx[entry.key] = (numerator: 1, denominator: 1);
        fxSnapshot[entry.key] = {'rate': '1/1', 'source': 'native LBP'};
        continue;
      }
      final rates = await tx.execute(
        Sql.named('''
          SELECT id::text,lbp_per_currency_unit_numerator::text,
            lbp_per_currency_unit_denominator::text,rate_source_reference,
            rate_source_url,reviewed_on::text
          FROM hr.company_payroll_tax_fx_rate
          WHERE company_id=CAST(@company AS uuid)
            AND tax_month=CAST(@month AS date) AND currency=@currency
          LIMIT 1
        '''),
        parameters: {
          'company': company,
          'month': _dateText(rateMonth),
          'currency': entry.key,
        },
      );
      if (rates.isEmpty) {
        await _insertIssue(
          tx,
          company,
          run,
          firstIssue,
          employee,
          'income_tax_fx_rate_required',
          {'currency': entry.key, 'tax_month': _dateText(rateMonth)},
        );
        return (lines: 0, issues: 1);
      }
      final rate = rates.single;
      final numerator = int.tryParse(rate[1] as String? ?? '');
      final denominator = int.tryParse(rate[2] as String? ?? '');
      final fxReviewed = DateTime.tryParse(rate[5] as String? ?? '');
      if (numerator == null ||
          denominator == null ||
          fxReviewed == null ||
          fxReviewed.isAfter(ends) ||
          rate[3] is! String ||
          (rate[3] as String).trim().isEmpty ||
          rate[4] is! String ||
          !(rate[4] as String).startsWith('https://')) {
        await _insertIssue(
          tx,
          company,
          run,
          firstIssue,
          employee,
          'income_tax_fx_source_invalid',
          {'currency': entry.key, 'rate_id': rate[0]},
        );
        return (lines: 0, issues: 1);
      }
      final converted = payrollTaxCurrencyToLbpMinor(
        amountMinor: entry.value.toInt(),
        lbpPerCurrencyUnitNumerator: numerator,
        lbpPerCurrencyUnitDenominator: denominator,
      );
      if (converted == null) {
        await _insertIssue(
          tx,
          company,
          run,
          firstIssue,
          employee,
          'income_tax_fx_conversion_invalid',
          {'currency': entry.key, 'rate_id': rate[0]},
        );
        return (lines: 0, issues: 1);
      }
      currentIncome += BigInt.from(converted);
      currencyIncomeLbp[entry.key] = BigInt.from(converted);
      currencyFx[entry.key] = (numerator: numerator, denominator: denominator);
      fxSnapshot[entry.key] = {
        'rate_id': rate[0],
        'numerator': numerator,
        'denominator': denominator,
        'reference': rate[3],
        'source_url': rate[4],
        'reviewed_on': rate[5],
      };
    }
    if (currentIncome <= BigInt.zero || currentIncome > BigInt.from(maxMinor)) {
      await _insertIssue(
        tx,
        company,
        run,
        firstIssue,
        employee,
        'income_tax_earning_snapshot_invalid',
        {'policy_id': policyId},
      );
      return (lines: 0, issues: 1);
    }

    final overlappingOpeningPeriod = await tx.execute(
      Sql.named('''
        SELECT 1
        FROM hr.payroll_run prior_run
        JOIN hr.payroll_period prior_period
          ON prior_period.company_id=prior_run.company_id
            AND prior_period.id=prior_run.period_id
        JOIN hr.payroll_run_line prior_line
          ON prior_line.company_id=prior_run.company_id
            AND prior_line.run_id=prior_run.id
        WHERE prior_run.company_id=CAST(@company AS uuid)
          AND prior_line.employee_id=CAST(@employee AS uuid)
          AND prior_line.kind='earning' AND prior_line.code=ANY(@codes)
          AND prior_period.starts_on<=CAST(@opening_as_of AS date)
          AND prior_period.ends_on>CAST(@opening_as_of AS date)
          AND prior_run.status IN ('locked','paid','accounting_exported')
        LIMIT 1
      '''),
      parameters: {
        'company': company,
        'employee': employee,
        'codes': codes.toList(),
        'opening_as_of': _dateText(openingAsOf),
      },
    );
    if (overlappingOpeningPeriod.isNotEmpty) {
      await _insertIssue(
        tx,
        company,
        run,
        firstIssue,
        employee,
        'income_tax_opening_date_overlaps_finalized_payroll',
        {'opening_as_of': _dateText(openingAsOf)},
      );
      return (lines: 0, issues: 1);
    }
    final priorRows = await tx.execute(
      Sql.named('''
        SELECT COALESCE(SUM(s.taxable_income_period_lbp_minor),0)::text,
          COALESCE(SUM(s.withholding_lbp_minor),0)::text,
          COALESCE(SUM(COALESCE(
            (s.employee_declaration_snapshot->>'daily_work_days_period')::integer,0)),0)::text
        FROM hr.payroll_run_income_tax_snapshot s
        JOIN hr.payroll_run prior_run
          ON prior_run.company_id=s.company_id AND prior_run.id=s.run_id
        JOIN hr.payroll_period prior_period
          ON prior_period.company_id=prior_run.company_id
            AND prior_period.id=prior_run.period_id
        WHERE s.company_id=CAST(@company AS uuid)
          AND s.employee_id=CAST(@employee AS uuid)
          AND s.tax_year=@tax_year
          AND prior_period.starts_on>CAST(@opening_as_of AS date)
          AND prior_period.ends_on<CAST(@starts AS date)
          AND prior_run.status IN ('locked','paid','accounting_exported')
          AND NOT EXISTS (
            SELECT 1 FROM hr.payroll_run replacement
            WHERE replacement.company_id=prior_run.company_id
              AND replacement.corrects_run_id=prior_run.id
              AND replacement.status IN ('locked','paid','accounting_exported'))
      '''),
      parameters: {
        'company': company,
        'employee': employee,
        'tax_year': ends.year,
        'opening_as_of': _dateText(openingAsOf),
        'starts': _dateText(starts),
      },
    );
    final untrackedPriorEarnings = await tx.execute(
      Sql.named('''
        SELECT 1
        FROM hr.payroll_run prior_run
        JOIN hr.payroll_period prior_period
          ON prior_period.company_id=prior_run.company_id
            AND prior_period.id=prior_run.period_id
        JOIN hr.payroll_run_line prior_line
          ON prior_line.company_id=prior_run.company_id
            AND prior_line.run_id=prior_run.id
        WHERE prior_run.company_id=CAST(@company AS uuid)
          AND prior_line.employee_id=CAST(@employee AS uuid)
          AND prior_line.kind='earning' AND prior_line.code=ANY(@codes)
          AND prior_period.starts_on>CAST(@opening_as_of AS date)
          AND prior_period.ends_on<CAST(@starts AS date)
          AND prior_run.status IN ('locked','paid','accounting_exported')
          AND NOT EXISTS (
            SELECT 1 FROM hr.payroll_run_income_tax_snapshot s
            WHERE s.company_id=prior_run.company_id AND s.run_id=prior_run.id
              AND s.employee_id=prior_line.employee_id)
          AND NOT EXISTS (
            SELECT 1 FROM hr.payroll_run replacement
            WHERE replacement.company_id=prior_run.company_id
              AND replacement.corrects_run_id=prior_run.id
              AND replacement.status IN ('locked','paid','accounting_exported'))
        LIMIT 1
      '''),
      parameters: {
        'company': company,
        'employee': employee,
        'codes': codes.toList(),
        'opening_as_of': _dateText(openingAsOf),
        'starts': _dateText(starts),
      },
    );
    if (untrackedPriorEarnings.isNotEmpty) {
      await _insertIssue(
        tx,
        company,
        run,
        firstIssue,
        employee,
        'income_tax_ytd_opening_must_include_finalized_runs',
        {'opening_as_of': _dateText(openingAsOf)},
      );
      return (lines: 0, issues: 1);
    }
    final priorIncome =
        (BigInt.tryParse(priorRows.single[0] as String) ?? BigInt.zero) +
        openingIncomeLbp * BigInt.from(100);
    final priorWithheld =
        (BigInt.tryParse(priorRows.single[1] as String) ?? BigInt.zero) +
        openingWithheldLbp * BigInt.from(100);
    final priorDailyDays =
        (int.tryParse(priorRows.single[2] as String) ?? 0) + openingDailyDays;
    final rawBracketAmounts = [
      policy[5],
      policy[6],
      policy[7],
      policy[8],
    ].map((value) => int.tryParse(value as String? ?? '')).toList();
    if (rawBracketAmounts.any((value) => value == null || value < 0)) {
      await _insertIssue(
        tx,
        company,
        run,
        firstIssue,
        employee,
        'income_tax_policy_invalid',
        {'policy_id': policyId},
      );
      return (lines: 0, issues: 1);
    }
    final attendanceRows = await tx.execute(
      Sql.named('''
        SELECT totals::text FROM hr.payroll_run_attendance
        WHERE company_id=CAST(@company AS uuid)
          AND run_id=CAST(@run AS uuid) AND employee_id=CAST(@employee AS uuid)
      '''),
      parameters: {'company': company, 'run': run, 'employee': employee},
    );
    var dailyDaysPeriod = 0;
    if (attendanceRows.isNotEmpty) {
      try {
        final attendanceTotals =
            jsonDecode(attendanceRows.single[0] as String) as Map;
        final fullDays = attendanceTotals['daily_full_work_days'];
        final partialDays = attendanceTotals['daily_partial_work_days'];
        if (fullDays is! int ||
            partialDays is! int ||
            fullDays < 0 ||
            partialDays < 0) {
          throw const FormatException();
        }
        dailyDaysPeriod = fullDays + partialDays;
      } catch (_) {
        await _insertIssue(
          tx,
          company,
          run,
          firstIssue,
          employee,
          'income_tax_daily_attendance_invalid',
          {},
        );
        return (lines: 0, issues: 1);
      }
    }
    if (methodText == 'daily_paid_hourly' && attendanceRows.isEmpty) {
      await _insertIssue(
        tx,
        company,
        run,
        firstIssue,
        employee,
        'income_tax_daily_attendance_required',
        {},
      );
      return (lines: 0, issues: 1);
    }
    final yearStart = DateTime(ends.year);
    final employedFrom = hireDate.isAfter(yearStart) ? hireDate : yearStart;
    final clampedStartDay = min(employedFrom.day, 30);
    final clampedEndDay = min(ends.day, 30);
    final taxDaysToDate =
        (((ends.year - employedFrom.year) * 360) +
                ((ends.month - employedFrom.month) * 30) +
                clampedEndDay -
                clampedStartDay +
                1)
            .clamp(1, 360);
    final dailyDaysToDate = priorDailyDays + dailyDaysPeriod;
    if (priorIncome + currentIncome > BigInt.from(maxMinor) ||
        priorWithheld > BigInt.from(maxMinor) ||
        dailyDaysToDate > 360) {
      await _insertIssue(
        tx,
        company,
        run,
        firstIssue,
        employee,
        'income_tax_year_to_date_invalid',
        {'policy_id': policyId},
      );
      return (lines: 0, issues: 1);
    }
    final result = lebanonPayrollTaxWithholding(
      taxableIncomeToDateMinor: (priorIncome + currentIncome).toInt(),
      priorWithheldTaxMinor: priorWithheld.toInt(),
      taxDaysToDate: taxDaysToDate,
      primaryEmployer: primaryEmployer,
      annualPersonalDeductionMinor: rawBracketAmounts[0]!,
      annualSpouseDeductionMinor: rawBracketAmounts[1]!,
      dependentSpouse: dependentSpouse,
      annualChildDeductionMinor: rawBracketAmounts[2]!,
      eligibleDependentChildren: childCount,
      dailyWorkDaysToDate: dailyDaysToDate,
      dailyDeductionPerWorkedDayMinor: rawBracketAmounts[3]!,
      method: switch (methodText) {
        'progressive' => LebanonPayrollTaxMethod.progressive,
        'daily_paid_hourly' => LebanonPayrollTaxMethod.dailyPaidHourly,
        'piecework' => LebanonPayrollTaxMethod.piecework,
        _ => throw StateError('Validated tax method became invalid'),
      },
      pieceworkRateBasisPoints: pieceworkRateBasisPoints,
      brackets: brackets,
    );
    if (result == null) {
      await _insertIssue(
        tx,
        company,
        run,
        firstIssue,
        employee,
        'income_tax_calculation_invalid',
        {'policy_id': policyId},
      );
      return (lines: 0, issues: 1);
    }
    final withholdingByCurrency = <String, int>{};
    if (result.withholdingMinor > 0) {
      final currencies = currencyIncomeLbp.keys.toList()..sort();
      var remainingTaxLbp = BigInt.from(result.withholdingMinor);
      for (var i = 0; i < currencies.length; i++) {
        final currency = currencies[i];
        final allocatedLbp = i == currencies.length - 1
            ? remainingTaxLbp
            : (BigInt.from(result.withholdingMinor) *
                      currencyIncomeLbp[currency]!) ~/
                  currentIncome;
        remainingTaxLbp -= allocatedLbp;
        if (allocatedLbp == BigInt.zero) continue;
        final fx = currencyFx[currency]!;
        final converted = currency == 'LBP'
            ? allocatedLbp
            : (allocatedLbp * BigInt.from(fx.denominator) +
                      BigInt.from(fx.numerator ~/ 2)) ~/
                  BigInt.from(fx.numerator);
        if (converted <= BigInt.zero || converted > BigInt.from(maxMinor)) {
          await _insertIssue(
            tx,
            company,
            run,
            firstIssue,
            employee,
            'income_tax_fx_conversion_invalid',
            {'currency': currency, 'policy_id': policyId},
          );
          return (lines: 0, issues: 1);
        }
        withholdingByCurrency[currency] = converted.toInt();
      }
    }
    final declarationSnapshot = <String, Object?>{
      'method': methodText,
      'primary_employer': primaryEmployer,
      'dependent_spouse': dependentSpouse,
      'eligible_children': childCount,
      'daily_work_days_period': dailyDaysPeriod,
      'daily_work_days_to_date': dailyDaysToDate,
      'tax_days_to_date': taxDaysToDate,
      'withholding_by_currency_minor': withholdingByCurrency,
    };
    await tx.execute(
      Sql.named('''
        INSERT INTO hr.payroll_run_income_tax_snapshot(
          company_id,run_id,employee_id,policy_id,tax_year,tax_month,method,
          taxable_income_period_lbp_minor,taxable_income_to_date_lbp_minor,
          taxable_base_to_date_lbp_minor,prior_withheld_tax_lbp_minor,
          tax_due_to_date_lbp_minor,withholding_lbp_minor,credit_to_date_lbp_minor,
          tax_days_to_date,fx_rate_snapshot,employee_declaration_snapshot,
          piecework_rate_basis_points)
        VALUES(CAST(@company AS uuid),CAST(@run AS uuid),CAST(@employee AS uuid),
          CAST(@policy AS uuid),@tax_year,CAST(@tax_month AS date),@method,
          @period_income,@income_to_date,@taxable_base,@prior_withheld,@tax_due,
          @withholding,@credit,@tax_days,CAST(@fx AS jsonb),CAST(@declaration AS jsonb),
          @piecework)
      '''),
      parameters: {
        'company': company,
        'run': run,
        'employee': employee,
        'policy': policyId,
        'tax_year': ends.year,
        'tax_month': _dateText(rateMonth),
        'method': methodText,
        'period_income': currentIncome.toInt(),
        'income_to_date': (priorIncome + currentIncome).toInt(),
        'taxable_base': result.taxableBaseToDateMinor,
        'prior_withheld': priorWithheld.toInt(),
        'tax_due': result.taxDueToDateMinor,
        'withholding': result.withholdingMinor,
        'credit': result.creditToDateMinor,
        'tax_days': taxDaysToDate,
        'piecework': pieceworkRateBasisPoints,
        'fx': jsonEncode(fxSnapshot),
        'declaration': jsonEncode(declarationSnapshot),
      },
    );
    if (withholdingByCurrency.isEmpty) return (lines: 0, issues: 0);
    var nextLine =
        (await tx.execute(
              Sql.named('''
        SELECT COALESCE(MAX(line_no),0)+1 FROM hr.payroll_run_line
        WHERE company_id=CAST(@company AS uuid)
          AND run_id=CAST(@run AS uuid) AND employee_id=CAST(@employee AS uuid)
      '''),
              parameters: {
                'company': company,
                'run': run,
                'employee': employee,
              },
            )).single[0]
            as int;
    for (final entry in withholdingByCurrency.entries) {
      await _insertLine(
        tx,
        company,
        run,
        employee,
        nextLine++,
        'income_tax_withholding',
        'deduction',
        entry.key,
        entry.value,
        'income_tax_policy',
        policyId,
      );
      _addTotal(totals, entry.key, 'deduction', BigInt.from(entry.value));
    }
    return (lines: withholdingByCurrency.length, issues: 0);
  }

  Future<({int lines, int issues})> _addNssfEmployeeDeduction({
    required Session tx,
    required String company,
    required String run,
    required String employee,
    required List<int>? privatePayload,
    required DateTime starts,
    required DateTime ends,
    required int firstIssue,
    required Map<String, Map<String, BigInt>> totals,
  }) async {
    if (privatePayload == null) return (lines: 0, issues: 0);
    final personal = await cipher.decrypt(
      privatePayload,
      company: company,
      employee: employee,
    );
    final nssfNumber = personal['nssf_number'];
    if (nssfNumber is! String || nssfNumber.trim().isEmpty) {
      return (lines: 0, issues: 0);
    }
    final registrationText = personal['nssf_registration_date'];
    final registrationDate = registrationText is String
        ? DateTime.tryParse(registrationText)
        : null;
    if (registrationDate == null) {
      await _insertIssue(
        tx,
        company,
        run,
        firstIssue,
        employee,
        'nssf_registration_date_required',
        {},
      );
      return (lines: 0, issues: 1);
    }
    final stoppedText = personal['nssf_stopped_date'];
    final stoppedDate = stoppedText is String && stoppedText.isNotEmpty
        ? DateTime.tryParse(stoppedText)
        : null;
    if ((stoppedText != null && stoppedText is! String) ||
        (stoppedText is String &&
            stoppedText.isNotEmpty &&
            stoppedDate == null)) {
      await _insertIssue(
        tx,
        company,
        run,
        firstIssue,
        employee,
        'nssf_membership_dates_invalid',
        {'registration_date': registrationText, 'stopped_date': stoppedText},
      );
      return (lines: 0, issues: 1);
    }
    final eligibility = nssfPayrollEligibility(
      hasRegistrationNumber: nssfNumber.trim().isNotEmpty,
      registrationDate: registrationDate,
      stoppedDate: stoppedDate,
      startsOn: starts,
      endsOn: ends,
    );
    if (eligibility == NssfPayrollEligibility.notRegistered) {
      return (lines: 0, issues: 0);
    }
    if (eligibility == NssfPayrollEligibility.invalid) {
      await _insertIssue(
        tx,
        company,
        run,
        firstIssue,
        employee,
        'nssf_membership_dates_invalid',
        {'registration_date': registrationText, 'stopped_date': stoppedText},
      );
      return (lines: 0, issues: 1);
    }
    if (eligibility == NssfPayrollEligibility.splitRequired) {
      final registrationInside = registrationDate.isAfter(starts);
      await _insertIssue(
        tx,
        company,
        run,
        firstIssue,
        employee,
        registrationInside
            ? 'nssf_registration_date_inside_payroll_period'
            : 'nssf_stopped_date_inside_payroll_period',
        registrationInside
            ? {'registration_date': _dateText(registrationDate)}
            : {'stopped_date': _dateText(stoppedDate!)},
      );
      return (lines: 0, issues: 1);
    }

    final earningRows = await tx.execute(
      Sql.named('''
        SELECT currency,code,SUM(amount_minor)::text
        FROM hr.payroll_run_line
        WHERE company_id=CAST(@company AS uuid)
          AND run_id=CAST(@run AS uuid)
          AND employee_id=CAST(@employee AS uuid) AND kind='earning'
        GROUP BY currency,code ORDER BY currency,code
      '''),
      parameters: {'company': company, 'run': run, 'employee': employee},
    );
    final earningsByCurrency = <String, Map<String, BigInt>>{};
    for (final row in earningRows) {
      final currency = row[0] as String;
      final code = row[1] as String;
      final amount = BigInt.tryParse(row[2] as String);
      if (amount == null || amount.isNegative) {
        await _insertIssue(
          tx,
          company,
          run,
          firstIssue,
          employee,
          'nssf_eligible_wage_snapshot_invalid',
          {'currency': currency, 'code': code},
        );
        return (lines: 0, issues: 1);
      }
      (earningsByCurrency[currency] ??= {})[code] = amount;
    }

    var lines = 0;
    var issues = 0;
    for (final entry in earningsByCurrency.entries) {
      final currency = entry.key;
      final midPeriod = await tx.execute(
        Sql.named('''
          SELECT 1 FROM hr.company_nssf_deduction_policy
          WHERE company_id=CAST(@company AS uuid) AND currency=@currency
            AND effective_from>CAST(@starts AS date)
            AND effective_from<=CAST(@ends AS date)
          LIMIT 1
        '''),
        parameters: {
          'company': company,
          'currency': currency,
          'starts': _dateText(starts),
          'ends': _dateText(ends),
        },
      );
      if (midPeriod.isNotEmpty) {
        await _insertIssue(
          tx,
          company,
          run,
          firstIssue + issues,
          employee,
          'nssf_policy_change_during_period',
          {'currency': currency},
        );
        issues++;
        continue;
      }
      final policies = await tx.execute(
        Sql.named('''
          SELECT id::text,effective_from::text,employee_rate_basis_points,
            employer_rate_basis_points,wage_base_cap_minor::text,
            eligible_earning_codes,legal_reference,legal_source_url,
            legal_reviewed_on::text
          FROM hr.company_nssf_deduction_policy
          WHERE company_id=CAST(@company AS uuid) AND currency=@currency
            AND effective_from<=CAST(@starts AS date)
          ORDER BY effective_from DESC,id DESC LIMIT 1
        '''),
        parameters: {
          'company': company,
          'currency': currency,
          'starts': _dateText(starts),
        },
      );
      if (policies.isEmpty) {
        await _insertIssue(
          tx,
          company,
          run,
          firstIssue + issues,
          employee,
          'nssf_policy_required',
          {'currency': currency},
        );
        issues++;
        continue;
      }
      final policy = policies.single;
      final rawCodes = policy[5];
      final eligibleCodes = rawCodes is List
          ? rawCodes.whereType<String>().toSet()
          : <String>{};
      final legalReviewedOn = policy[8] is String
          ? DateTime.tryParse(policy[8] as String)
          : null;
      final eligibleWages = entry.value.entries
          .where((wage) => eligibleCodes.contains(wage.key))
          .fold<BigInt>(BigInt.zero, (sum, wage) => sum + wage.value);
      final legalReviewIsLate =
          legalReviewedOn != null && legalReviewedOn.isAfter(starts);
      if (eligibleCodes.isEmpty ||
          policy[6] is! String ||
          (policy[6] as String).trim().isEmpty ||
          policy[7] is! String ||
          !(policy[7] as String).startsWith('https://') ||
          legalReviewedOn == null ||
          legalReviewIsLate) {
        await _insertIssue(
          tx,
          company,
          run,
          firstIssue + issues,
          employee,
          legalReviewIsLate
              ? 'nssf_policy_review_after_period_start'
              : 'nssf_policy_source_invalid',
          {'currency': currency, 'policy_id': policy[0]},
        );
        issues++;
        continue;
      }
      if (eligibleWages == BigInt.zero) continue;
      final rate = policy[2] as int;
      final employerRate = policy[3] as int?;
      final cap = policy[4] == null ? null : int.tryParse(policy[4] as String);
      final wagesMinor = eligibleWages > BigInt.from(0x7fffffffffffffff)
          ? null
          : eligibleWages.toInt();
      final contribution = wagesMinor == null
          ? null
          : nssfEmployeeContributionMinor(
              eligibleWagesMinor: wagesMinor,
              employeeRateBasisPoints: rate,
              wageBaseCapMinor: cap,
            );
      final employerContribution = wagesMinor == null || employerRate == null
          ? (wagesMinor == null ? null : 0)
          : nssfEmployeeContributionMinor(
              eligibleWagesMinor: wagesMinor,
              employeeRateBasisPoints: employerRate,
              wageBaseCapMinor: cap,
            );
      if (contribution == null || employerContribution == null) {
        await _insertIssue(
          tx,
          company,
          run,
          firstIssue + issues,
          employee,
          'nssf_calculation_invalid',
          {'currency': currency, 'policy_id': policy[0]},
        );
        issues++;
        continue;
      }
      if (contribution == 0 && employerContribution == 0) continue;
      final nextLine = await tx.execute(
        Sql.named('''
          SELECT COALESCE(MAX(line_no),0)+1
          FROM hr.payroll_run_line
          WHERE company_id=CAST(@company AS uuid)
            AND run_id=CAST(@run AS uuid)
            AND employee_id=CAST(@employee AS uuid)
        '''),
        parameters: {'company': company, 'run': run, 'employee': employee},
      );
      var lineNo = nextLine.single[0] as int;
      if (contribution > 0) {
        await _insertLine(
          tx,
          company,
          run,
          employee,
          lineNo++,
          'nssf_employee_contribution',
          'deduction',
          currency,
          contribution,
          'nssf_policy',
          policy[0] as String,
        );
        _addTotal(totals, currency, 'deduction', BigInt.from(contribution));
        lines++;
      }
      if (employerContribution > 0) {
        await _insertLine(
          tx,
          company,
          run,
          employee,
          lineNo,
          'employer_nssf_contribution',
          'employer_contribution',
          currency,
          employerContribution,
          'nssf_policy',
          policy[0] as String,
        );
        _addTotal(
          totals,
          currency,
          'employer_contribution',
          BigInt.from(employerContribution),
        );
        lines++;
      }
    }
    return (lines: lines, issues: issues);
  }

  Future<({int lines, int issues})> _addScheduledDebtDeductions({
    required Session tx,
    required String actor,
    required String operation,
    required String company,
    required String run,
    required String employee,
    required DateTime starts,
    required DateTime ends,
    required String? currency,
    required String loanType,
    required String deductionCode,
    required String sourceKind,
    required String? branchId,
    required int firstLine,
    required int firstIssue,
    required Map<String, Map<String, BigInt>> totals,
  }) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT id::text,currency,payload_ciphertext
        FROM hr.employee_loan
        WHERE company_id=CAST(@company AS uuid)
          AND employee_id=CAST(@employee AS uuid)
          AND loan_type=@loan_type AND status='approved'
        ORDER BY created_at,id FOR UPDATE
      '''),
      parameters: {
        'company': company,
        'employee': employee,
        'loan_type': loanType,
      },
    );
    var lines = 0;
    var issues = 0;
    for (final row in rows) {
      final loanId = row[0] as String;
      final loanCurrency = row[1] as String;
      List<({String id, BigInt remaining})> dueInstallments;
      try {
        final details = await cipher.decrypt(
          row[2] as List<int>,
          company: company,
          employee: employee,
        );
        final installments = details['installments'];
        if (installments is! List) throw const FormatException();
        dueInstallments = [];
        for (var index = 0; index < installments.length; index++) {
          final item = installments[index];
          if (item is! Map<String, dynamic> ||
              item['due_on'] is! String ||
              item['amount_minor'] is! String ||
              item['remaining_minor'] is! String) {
            throw const FormatException();
          }
          final dueOn = DateTime.tryParse(item['due_on'] as String);
          final amount = BigInt.tryParse(item['amount_minor'] as String);
          final remaining = BigInt.tryParse(item['remaining_minor'] as String);
          if (dueOn == null ||
              amount == null ||
              amount <= BigInt.zero ||
              remaining == null ||
              remaining.isNegative ||
              remaining > amount ||
              (remaining > BigInt.zero && remaining != amount)) {
            throw const FormatException();
          }
          final number = index + 1;
          final identities = await tx.execute(
            Sql.named('''
              SELECT id::text,due_on::text,amount_minor::text,currency
              FROM hr.employee_loan_installment
              WHERE company_id=CAST(@company AS uuid)
                AND employee_id=CAST(@employee AS uuid)
                AND loan_id=CAST(@loan AS uuid)
                AND installment_no=@number
              FOR UPDATE
            '''),
            parameters: {
              'company': company,
              'employee': employee,
              'loan': loanId,
              'number': number,
            },
          );
          String installmentId;
          if (identities.isEmpty) {
            installmentId = _uuidV4();
            await tx.execute(
              Sql.named('''
                INSERT INTO hr.employee_loan_installment(company_id,employee_id,
                  loan_id,id,installment_no,due_on,amount_minor,currency,created_by,
                  operation_id)
                VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),
                  CAST(@loan AS uuid),CAST(@id AS uuid),@number,
                  CAST(@due_on AS date),@amount,@currency,CAST(@actor AS uuid),
                  CAST(@operation AS uuid))
              '''),
              parameters: {
                'company': company,
                'employee': employee,
                'loan': loanId,
                'id': installmentId,
                'number': number,
                'due_on': item['due_on'],
                'amount': amount.toInt(),
                'currency': loanCurrency,
                'actor': actor,
                'operation': operation,
              },
            );
          } else {
            final identity = identities.single;
            if (identity[1] != item['due_on'] ||
                BigInt.parse(identity[2] as String) != amount ||
                identity[3] != loanCurrency) {
              throw const FormatException();
            }
            installmentId = identity[0] as String;
          }
          if (!dueOn.isBefore(starts) &&
              !dueOn.isAfter(ends) &&
              remaining > BigInt.zero) {
            dueInstallments.add((id: installmentId, remaining: remaining));
          }
        }
      } catch (_) {
        await _insertIssue(
          tx,
          company,
          run,
          firstIssue + issues,
          employee,
          'invalid_repayment_schedule',
          {'loan_id': loanId},
        );
        issues++;
        continue;
      }
      if (dueInstallments.isEmpty) continue;
      if (currency == null || currency != loanCurrency) {
        await _insertIssue(
          tx,
          company,
          run,
          firstIssue + issues,
          employee,
          'repayment_currency_mismatch',
          {'loan_id': loanId, 'loan_currency': loanCurrency},
        );
        issues++;
        continue;
      }
      for (final installment in dueInstallments) {
        if (installment.remaining > BigInt.from(0x7fffffffffffffff)) {
          await _insertIssue(
            tx,
            company,
            run,
            firstIssue + issues,
            employee,
            'invalid_repayment_schedule',
            {'loan_id': loanId},
          );
          issues++;
          continue;
        }
        await _insertLine(
          tx,
          company,
          run,
          employee,
          firstLine + lines,
          deductionCode,
          'deduction',
          loanCurrency,
          installment.remaining.toInt(),
          sourceKind,
          loanId,
          loanInstallmentId: installment.id,
          branchId: branchId,
        );
        lines++;
        _addTotal(totals, loanCurrency, 'deduction', installment.remaining);
      }
    }
    return (lines: lines, issues: issues);
  }

  Future<
    ({int lines, int issues, Map<String, int> offsetByCurrency})
  > _addApprovedLeavePayroll({
    required Session tx,
    required String company,
    required String run,
    required String employee,
    required DateTime starts,
    required DateTime ends,
    required Map<String, int> salaryByCurrency,
    required String payBasis,
    required int firstLine,
    required Map<String, Map<String, BigInt>> totals,
    required int firstIssue,
    required DateTime hireDate,
    required Map<String, dynamic> schedule,
    required Map<String, Map<String, dynamic>> holidays,
    required List<dynamic> approvedLeaves,
  }) async {
    final leaveRows = approvedLeaves.map((leave) {
      final row = leave as Map<String, dynamic>;
      return <Object?>[row['id'], row['leave_type'], row['starts_on'], row['ends_on'], row['pay_policies']];
    }).toList();
    if (leaveRows.isEmpty) {
      return (lines: 0, issues: 0, offsetByCurrency: <String, int>{});
    }
    final occupiedDays = <String, String>{};
    var overlapping = false;
    for (final leave in leaveRows) {
      final leaveStart = DateTime.parse(leave[2] as String);
      final leaveEnd = DateTime.parse(leave[3] as String);
      var day = leaveStart.isAfter(starts) ? leaveStart : starts;
      final last = leaveEnd.isBefore(ends) ? leaveEnd : ends;
      while (!day.isAfter(last)) {
        final key = _dateText(day);
        if (occupiedDays.containsKey(key)) overlapping = true;
        occupiedDays[key] = leave[0] as String;
        day = day.add(const Duration(days: 1));
      }
    }
    if (overlapping) {
      await _insertIssue(
        tx,
        company,
        run,
        firstIssue,
        employee,
        'overlapping_approved_leave',
        {},
      );
      return (lines: 0, issues: 1, offsetByCurrency: <String, int>{});
    }

    var lines = 0;
    var issues = 0;
    final offsetByCurrency = <String, int>{};
    for (final leave in leaveRows) {
      final leaveId = leave[0] as String;
      final leaveType = leave[1] as String;
      final leaveStart = DateTime.parse(leave[2] as String);
      final leaveEnd = DateTime.parse(leave[3] as String);
      var day = leaveStart.isAfter(starts) ? leaveStart : starts;
      final last = leaveEnd.isBefore(ends) ? leaveEnd : ends;
      final unitsByPolicy = <String, int>{};
      final datesByPolicy = <String, List<(String, int)>>{};
      final policyRows = <String, List<Object?>>{};
      final missingDates = <String>[];
      final missingScheduleDates = <String>[];
      final missingScheduleMinutesDates = <String>[];
      final preHireDates = <String>[];
      while (!day.isAfter(last)) {
        final policyRowsByDate = leave[4] as Map<String, dynamic>;
        final frozenPolicy = policyRowsByDate[_dateText(day)];
        if (frozenPolicy is! Map<String, dynamic>) {
          missingDates.add(_dateText(day));
        } else {
          final policy = frozenPolicy;
          final paidBasisPoints = policy['paid_basis_points'] as int;
          var unitCount = 0;
          var scheduledMinutes = 0;
          final dayKey = _dateText(day);
          final scheduleForDay = schedule[dayKey] as Map<String, dynamic>?;
          final applicableHoliday = applicableHolidayOnDate(holidays[dayKey]);
          if (policy['unit_basis'] == 'calendar_day') {
            unitCount = 1;
          } else if (day.isBefore(hireDate)) {
            preHireDates.add(dayKey);
          } else if (applicableHoliday != null &&
              !holidayRequiresWork(scheduleForDay, applicableHoliday)) {
            // A confirmed non-working holiday is not a scheduled-workday
            // unit even when no regular schedule is assigned that date.
          } else if (scheduleForDay == null) {
            missingScheduleDates.add(dayKey);
          } else {
            final scheduledWorkday =
                isScheduledWorkday(scheduleForDay, day.weekday) &&
                (applicableHoliday == null ||
                    holidayRequiresWork(scheduleForDay, applicableHoliday));
            if (scheduledWorkday) unitCount = 1;
          }
          if (payBasis == 'hourly' && unitCount > 0) {
            if (scheduleForDay == null) {
              missingScheduleDates.add(dayKey);
              unitCount = 0;
            } else {
              final scheduledWorkday =
                  isScheduledWorkday(scheduleForDay, day.weekday) ||
                  (applicableHoliday != null &&
                      holidayRequiresWork(scheduleForDay, applicableHoliday));
              if (!scheduledWorkday) {
                // Calendar-day leave on a confirmed rest day has no scheduled
                // hourly time and therefore produces no hourly leave earning.
                scheduledMinutes = 0;
              } else {
                final minutes = _payrollScheduleRequiredWorkMinutes(
                  scheduleForDay,
                );
                if (minutes == null || minutes <= 0) {
                  missingScheduleMinutesDates.add(dayKey);
                  unitCount = 0;
                } else {
                  scheduledMinutes = minutes;
                }
              }
            }
          }
          if (unitCount > 0) {
            final policyId = policy['id'] as String;
            unitsByPolicy.update(
              policyId,
              (current) => current + unitCount,
              ifAbsent: () => unitCount,
            );
            policyRows[policyId] = [policy['id'], policy['paid_basis_points'], policy['unit_basis'], policy['units_per_payroll_period']];
            datesByPolicy.putIfAbsent(policyId, () => []).add(
              (dayKey, scheduledMinutes),
            );
          }
        }
        day = day.add(const Duration(days: 1));
      }
      if (missingDates.isNotEmpty) {
        await _insertIssue(
          tx,
          company,
          run,
          firstIssue + issues,
          employee,
          'missing_leave_pay_policy',
          {'leave_type': leaveType, 'dates': missingDates},
        );
        issues++;
      }
      if (missingScheduleDates.isNotEmpty) {
        await _insertIssue(
          tx,
          company,
          run,
          firstIssue + issues,
          employee,
          'missing_schedule_for_leave',
          {'leave_type': leaveType, 'dates': missingScheduleDates},
        );
        issues++;
      }
      if (preHireDates.isNotEmpty) {
        await _insertIssue(
          tx,
          company,
          run,
          firstIssue + issues,
          employee,
          'leave_before_hire_date',
          {'leave_type': leaveType, 'dates': preHireDates},
        );
        issues++;
      }
      if (missingScheduleMinutesDates.isNotEmpty) {
        await _insertIssue(
          tx,
          company,
          run,
          firstIssue + issues,
          employee,
          'hourly_leave_schedule_minutes_required',
          {'leave_type': leaveType, 'dates': missingScheduleMinutesDates},
        );
        issues++;
      }
      for (final policyId in unitsByPolicy.keys) {
        final columns = policyRows[policyId]!;
        final paidBasisPoints = columns[1] as int;
        final unitCount = unitsByPolicy[policyId]!;
        final unitsPerPayrollPeriod = columns[3] as int;
        if (paidBasisPoints < 0 ||
            paidBasisPoints > 10000 ||
            unitsPerPayrollPeriod <= 0 ||
            unitCount > unitsPerPayrollPeriod) {
          await _insertIssue(
            tx,
            company,
            run,
            firstIssue + issues,
            employee,
            'approved_leave_policy_units_invalid',
            {
              'leave_type': leaveType,
              'units': unitCount,
              'units_per_payroll_period': unitsPerPayrollPeriod,
            },
          );
          issues++;
          continue;
        }
        final policy = LeavePayPolicy(
          leaveType: leaveType,
          paidBasisPoints: paidBasisPoints,
          unitBasis: columns[2] == 'calendar_day'
              ? LeavePayUnitBasis.calendarDay
              : LeavePayUnitBasis.scheduledWorkDay,
          unitsPerPayrollPeriod: unitsPerPayrollPeriod,
        );
        for (final currency in salaryByCurrency.keys) {
          final configuredAmount = salaryByCurrency[currency]!;
          if (configuredAmount <= 0) continue;
          int? periodBaseMinor;
          if (payBasis == 'monthly' || payBasis == 'period') {
            periodBaseMinor = configuredAmount;
          } else if (payBasis == 'daily') {
            final amount = BigInt.from(configuredAmount) *
                BigInt.from(unitsPerPayrollPeriod);
            if (amount <= BigInt.from(0x7fffffffffffffff)) {
              periodBaseMinor = amount.toInt();
            }
          }
          if (payBasis == 'hourly') {
            for (final (date, scheduledMinutes)
                in datesByPolicy[policyId] ?? const <(String, int)>[]) {
              if (scheduledMinutes <= 0) continue;
              final dailyNumerator =
                  BigInt.from(configuredAmount) * BigInt.from(scheduledMinutes);
              final dailyMinor =
                  (dailyNumerator * BigInt.two + BigInt.from(60)) ~/
                  BigInt.from(120);
              final periodMinor = dailyMinor *
                  BigInt.from(unitsPerPayrollPeriod);
              if (periodMinor > BigInt.from(0x7fffffffffffffff)) {
                await _insertIssue(
                  tx,
                  company,
                  run,
                  firstIssue + issues,
                  employee,
                  'hourly_leave_amount_exceeds_limit',
                  {'leave_type': leaveType, 'date': date, 'currency': currency},
                );
                issues++;
                continue;
              }
              final line = calculateApprovedLeaveEarning(
                leaveId: leaveId,
                leaveType: leaveType,
                status: 'approved',
                unitsInPayrollPeriod: 1,
                baseSalaryMinor: periodMinor.toInt(),
                currency: currency,
                policy: policy,
              );
              if (line == null) continue;
              await _insertLine(
                tx,
                company,
                run,
                employee,
                firstLine + lines,
                line.code,
                'earning',
                currency,
                line.amountMinor,
                'leave',
                leaveId,
              );
              lines++;
              _addTotal(totals, currency, 'earning', BigInt.from(line.amountMinor));
              continue;
            }
            continue;
          }
          if (periodBaseMinor == null || periodBaseMinor <= 0) {
            await _insertIssue(
              tx,
              company,
              run,
              firstIssue + issues,
              employee,
              'approved_leave_amount_exceeds_limit',
              {'leave_type': leaveType, 'currency': currency},
            );
            issues++;
            continue;
          }
          final supportsPaidLeaveEarning = {
            'monthly',
            'daily',
            'hourly',
          }.contains(payBasis);
          final earning = supportsPaidLeaveEarning
              ? calculateApprovedLeaveEarning(
                  leaveId: leaveId,
                  leaveType: leaveType,
                  status: 'approved',
                  unitsInPayrollPeriod: unitCount,
                  baseSalaryMinor: periodBaseMinor,
                  currency: currency,
                  policy: policy,
                )
              : null;
          if (earning != null) {
            final updatedOffset = BigInt.from(
              offsetByCurrency[currency] ?? 0,
            ) + BigInt.from(earning.amountMinor);
            if (payBasis == 'monthly' &&
                updatedOffset > BigInt.from(configuredAmount)) {
              await _insertIssue(
                tx,
                company,
                run,
                firstIssue + issues,
                employee,
                'paid_leave_earning_exceeds_base_salary',
                {'leave_type': leaveType, 'currency': currency},
              );
              issues++;
              continue;
            }
            await _insertLine(
              tx,
              company,
              run,
              employee,
              firstLine + lines,
              earning.code,
              'earning',
              currency,
              earning.amountMinor,
              'leave',
              leaveId,
            );
            lines++;
            _addTotal(totals, currency, 'earning', BigInt.from(earning.amountMinor));
            if (payBasis == 'monthly') {
              offsetByCurrency[currency] = updatedOffset.toInt();
            }
          }
          if (payBasis == 'monthly' || payBasis == 'period') {
            final deduction = calculateApprovedLeaveDeduction(
              leaveId: leaveId,
              leaveType: leaveType,
              status: 'approved',
              unitsInPayrollPeriod: unitCount,
              baseSalaryMinor: periodBaseMinor,
              currency: currency,
              policy: policy,
            );
            if (deduction == null) continue;
            await _insertLine(
              tx,
              company,
              run,
              employee,
              firstLine + lines,
              deduction.code,
              'deduction',
              currency,
              deduction.amountMinor,
              'leave',
              leaveId,
            );
            lines++;
            _addTotal(
              totals,
              currency,
              'deduction',
              BigInt.from(deduction.amountMinor),
            );
          }
        }
      }
    }
    return (lines: lines, issues: issues, offsetByCurrency: offsetByCurrency);
  }

  int? _payrollScheduleRequiredWorkMinutes(Map<String, dynamic> schedule) {
    final override = schedule['required_work_minutes'];
    if (override is int) return override >= 0 ? override : null;

    int? minuteOfDay(Object? value) {
      if (value is! String || !RegExp(r'^\d{2}:\d{2}$').hasMatch(value)) {
        return null;
      }
      final parts = value.split(':');
      final hour = int.tryParse(parts[0]);
      final minute = int.tryParse(parts[1]);
      if (hour == null || minute == null || hour > 23 || minute > 59) {
        return null;
      }
      return hour * 60 + minute;
    }

    int? duration(Object? start, Object? end, Object? overnight) {
      final from = minuteOfDay(start);
      final to = minuteOfDay(end);
      if (from == null || to == null) return null;
      final endMinute = to + (overnight == true ? 1440 : 0);
      return endMinute > from ? endMinute - from : null;
    }

    final workIntervals = <(int, int)>[];
    final segments = schedule['segments'];
    if (segments is List && segments.isNotEmpty) {
      final first = segments.first;
      if (first is! Map) return null;
      final baseStart = minuteOfDay(first['start_time']);
      if (baseStart == null) return null;
      for (final segment in segments) {
        if (segment is! Map) return null;
        final start = minuteOfDay(segment['start_time']);
        final end = minuteOfDay(segment['end_time']);
        if (start == null || end == null) return null;
        var absoluteStart = start;
        var absoluteEnd = end + (segment['ends_next_day'] == true ? 1440 : 0);
        if (absoluteStart < baseStart) {
          absoluteStart += 1440;
          absoluteEnd += 1440;
        }
        final startOffset = absoluteStart - baseStart;
        final endOffset = absoluteEnd - baseStart;
        if (endOffset <= startOffset) return null;
        workIntervals.add((startOffset, endOffset));
      }
    } else {
      final shiftMinutes = duration(
        schedule['start_time'],
        schedule['end_time'],
        schedule['ends_next_day'],
      );
      if (shiftMinutes == null) return null;
      workIntervals.add((0, shiftMinutes));
    }

    var unpaidBreakMinutes = 0;
    if (schedule['break_policy'] != 'paid' && schedule['breaks'] is List) {
      for (final scheduledBreak in schedule['breaks'] as List) {
        if (scheduledBreak is! Map) continue;
        final start = scheduledBreak['start_after_minutes'];
        final breakDuration = scheduledBreak['duration_minutes'];
        if (start is! int || breakDuration is! int || breakDuration < 0) {
          continue;
        }
        final end = start + breakDuration;
        for (final interval in workIntervals) {
          final overlapStart = start > interval.$1 ? start : interval.$1;
          final overlapEnd = end < interval.$2 ? end : interval.$2;
          if (overlapEnd > overlapStart) {
            unpaidBreakMinutes += overlapEnd - overlapStart;
          }
        }
      }
    }
    final grossMinutes = workIntervals.fold<int>(
      0,
      (total, interval) => total + interval.$2 - interval.$1,
    );
    final requiredMinutes = grossMinutes - unpaidBreakMinutes;
    return requiredMinutes < 0 ? 0 : requiredMinutes;
  }

  int? _prorationUnits({
    required String basis,
    required DateTime from,
    required DateTime to,
      required Map<String, dynamic> schedule,
    required Map<String, Map<String, dynamic>> holidays,
  }) {
    if (to.isBefore(from)) return null;
    if (basis == 'calendar_day') {
      return payrollCalendarDayUnitsInclusive(from: from, to: to);
    }
    if (basis != 'scheduled_work_day') return null;
    final firstDay = DateTime.utc(from.year, from.month, from.day);
    final lastDay = DateTime.utc(to.year, to.month, to.day);
    var units = 0;
    for (
      var day = firstDay;
      !day.isAfter(lastDay);
      day = day.add(const Duration(days: 1))
    ) {
      final key = _dateText(day);
      final dailySchedule = schedule[key] as Map<String, dynamic>?;
      final holiday = applicableHolidayOnDate(holidays[key]);
      final isWorkday = holiday == null
          ? isScheduledWorkday(dailySchedule, day.weekday)
          : holidayRequiresWork(dailySchedule, holiday);
      if (isWorkday) units++;
    }
    return units;
  }

  Future<Map<String, dynamic>> capturePayrollInputSnapshot(
    Session tx, {
    required String actor,
    required String company,
    required String run,
    required dynamic employeeRow,
    required DateTime starts,
    required DateTime ends,
    required String frequency,
    required String? salaryProrationBasis,
    required ScheduleTimeline? schedule,
    required Map<String, Map<String, dynamic>> holidays,
  }) async {
    final employee = employeeRow[0] as String;
    final contracts = await tx.execute(
      Sql.named('''
        SELECT c.id::text,c.starts_on::text,c.ends_on::text,c.status,
          c.payload_ciphertext,
          CASE
            WHEN c.status='signed' AND approval.id IS NULL THEN 'grandfathered'
            WHEN c.status='signed' AND approval.event_type='approved'
              AND approval.contract_version=c.version-1 THEN 'approved'
            WHEN approval.contract_version IS DISTINCT FROM c.version THEN 'draft'
            WHEN approval.event_type='submitted' THEN 'pending'
            WHEN approval.event_type='approved' THEN 'approved'
            WHEN approval.event_type='rejected' THEN 'rejected'
            ELSE 'draft'
          END AS approval_status
        FROM hr.employee_contract c
        LEFT JOIN LATERAL (
          SELECT id,event_type,contract_version
          FROM hr.employee_contract_approval_event e
          WHERE e.company_id=c.company_id AND e.employee_id=c.employee_id
            AND e.contract_id=c.id
          ORDER BY e.id DESC LIMIT 1
        ) approval ON TRUE
        WHERE c.company_id=CAST(@company AS uuid)
          AND c.employee_id=CAST(@employee AS uuid)
          AND c.starts_on<=CAST(@ends AS date)
          AND (c.ends_on IS NULL OR c.ends_on>=CAST(@starts AS date))
        ORDER BY c.starts_on DESC,c.created_at DESC
      '''),
      parameters: {
        'company': company, 'employee': employee,
        'starts': _dateText(starts), 'ends': _dateText(ends),
      },
    );
    final compensation = await tx.execute(
      Sql.named('''
        SELECT (SELECT count(DISTINCT effective_from)::int
          FROM hr.employee_compensation WHERE company_id=CAST(@company AS uuid)
            AND employee_id=CAST(@employee AS uuid)
            AND effective_from>CAST(@starts AS date)
            AND effective_from<=CAST(@ends AS date)) AS change_count,
          (SELECT jsonb_build_object('id',id::text,'payload_ciphertext',
             encode(payload_ciphertext,'base64'))
           FROM hr.employee_compensation WHERE company_id=CAST(@company AS uuid)
             AND employee_id=CAST(@employee AS uuid)
             AND effective_from<=CAST(@starts AS date)
           ORDER BY effective_from DESC,revision DESC LIMIT 1) AS current
      '''),
      parameters: {
        'company': company, 'employee': employee,
        'starts': _dateText(starts), 'ends': _dateText(ends),
      },
    );
    final leaveRows = await tx.execute(
      Sql.named('''
        SELECT id::text,leave_type,starts_on::text,ends_on::text
        FROM hr.employee_leave WHERE company_id=CAST(@company AS uuid)
          AND employee_id=CAST(@employee AS uuid) AND status='approved'
          AND starts_on<=CAST(@ends AS date) AND ends_on>=CAST(@starts AS date)
        ORDER BY starts_on,ends_on,id
      '''),
      parameters: {
        'company': company, 'employee': employee,
        'starts': _dateText(starts), 'ends': _dateText(ends),
      },
    );
    final leaves = <Map<String, dynamic>>[];
    for (final leave in leaveRows) {
      final policies = <String, dynamic>{};
      final leaveStart = DateTime.parse(leave[2] as String);
      final leaveEnd = DateTime.parse(leave[3] as String);
      var day = leaveStart.isAfter(starts) ? leaveStart : starts;
      final last = leaveEnd.isBefore(ends) ? leaveEnd : ends;
      while (!day.isAfter(last)) {
        final key = _dateText(day);
        final rows = await tx.execute(
          Sql.named('''
            SELECT id::text,paid_basis_points,unit_basis,units_per_payroll_period
            FROM hr.company_leave_pay_policy
            WHERE company_id=CAST(@company AS uuid) AND leave_type=@type
              AND effective_from<=CAST(@day AS date)
            ORDER BY effective_from DESC,id DESC LIMIT 1
          '''),
          parameters: {'company': company, 'type': leave[1], 'day': key},
        );
        policies[key] = rows.isEmpty ? null : {
          'id': rows.single[0], 'paid_basis_points': rows.single[1],
          'unit_basis': rows.single[2], 'units_per_payroll_period': rows.single[3],
        };
        day = day.add(const Duration(days: 1));
      }
      leaves.add({
        'id': leave[0], 'leave_type': leave[1], 'starts_on': leave[2],
        'ends_on': leave[3], 'pay_policies': policies,
      });
    }
    final scheduleByDay = <String, dynamic>{};
    for (var day = starts; !day.isAfter(ends); day = day.add(const Duration(days: 1))) {
      final key = _dateText(day);
      scheduleByDay[key] = schedule?.onDay(key);
    }
    final contract = [
      for (final row in contracts)
        {
          'id': row[0], 'starts_on': row[1], 'ends_on': row[2],
          'status': row[3], 'payload_ciphertext': base64Encode(row[4] as List<int>),
          'approval_status': row[5],
        },
    ];
    final compensationRow = compensation.single;
    final rawCompCurrent = compensationRow[1];
    final compCurrent = rawCompCurrent == null
        ? null
        : rawCompCurrent is String
        ? jsonDecode(rawCompCurrent)
        : rawCompCurrent;
    final inputs = <String, dynamic>{
      'version': 1,
      'employee': {
        'id': employee, 'employee_no': employeeRow[1], 'hire_date': employeeRow[2],
        'private_payload_ciphertext': employeeRow[3] is List<int>
            ? base64Encode(employeeRow[3] as List<int>) : null,
        'branch_id': employeeRow[4],
      },
      'period': {
        'frequency': frequency, 'starts_on': _dateText(starts),
        'ends_on': _dateText(ends), 'salary_proration_basis': salaryProrationBasis,
      },
      'contract': contract,
      'compensation': {'change_count': compensationRow[0], 'current': compCurrent},
      'schedule_by_day': scheduleByDay,
      'holidays_by_day': holidays,
      'approved_leaves': leaves,
    };
    final canonical = _canonicalPayrollJson(inputs);
    final sourceHash = sha256.convert(utf8.encode(jsonEncode(canonical))).toString();
    await tx.execute(
      Sql.named('''
        INSERT INTO hr.payroll_run_input_snapshot
          (company_id,run_id,employee_id,snapshot_version,inputs,source_hash,created_by)
        VALUES (CAST(@company AS uuid),CAST(@run AS uuid),CAST(@employee AS uuid),
          1,CAST(@inputs AS jsonb),@hash,CAST(@actor AS uuid))
      '''),
      parameters: {
        'company': company, 'run': run, 'employee': employee, 'actor': actor,
        'inputs': jsonEncode(inputs), 'hash': sourceHash,
      },
    );
    return {'inputs': inputs, 'source_hash': sourceHash, 'snapshot_version': 1};
  }

  Future<Map<String, Map<String, dynamic>>> loadPayrollInputSnapshots(
    Session tx, {
    required String company,
    required String run,
    required List<String> employees,
  }) async {
    final result = <String, Map<String, dynamic>>{};
    for (final employee in employees) {
      final rows = await tx.execute(
        Sql.named('''
          SELECT snapshot_version,inputs::text,source_hash,captured_at::text
          FROM hr.payroll_run_input_snapshot
          WHERE company_id=CAST(@company AS uuid) AND run_id=CAST(@run AS uuid)
            AND employee_id=CAST(@employee AS uuid)
        '''),
        parameters: {'company': company, 'run': run, 'employee': employee},
      );
      if (rows.isEmpty || rows.single[0] != 1) throw const OperationConflict();
      final inputs = jsonDecode(rows.single[1] as String) as Map<String, dynamic>;
      final hash = sha256.convert(utf8.encode(jsonEncode(_canonicalPayrollJson(inputs)))).toString();
      if (hash != rows.single[2]) throw const OperationConflict();
      result[employee] = {
        'snapshot_version': rows.single[0], 'inputs': inputs,
        'source_hash': rows.single[2], 'captured_at': rows.single[3],
      };
    }
    return result;
  }

  Object? _canonicalPayrollJson(Object? value) {
    if (value is Map) {
      final keys = value.keys.map((key) => key.toString()).toList()..sort();
      return {for (final key in keys) key: _canonicalPayrollJson(value[key])};
    }
    if (value is List) return value.map(_canonicalPayrollJson).toList();
    return value;
  }

  String _dateText(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

  Future<void> _insertIssue(
    Session tx,
    String company,
    String run,
    int number,
    String? employee,
    String code,
    Map<String, Object?> details,
  ) async {
    await tx.execute(
      Sql.named('''
        INSERT INTO hr.payroll_run_issue(company_id,run_id,issue_no,employee_id,code,details)
        VALUES(CAST(@company AS uuid),CAST(@run AS uuid),@number,
          CAST(@employee AS uuid),@code,CAST(@details AS jsonb))
      '''),
      parameters: {
        'company': company,
        'run': run,
        'number': number,
        'employee': employee,
        'code': code,
        'details': jsonEncode(details),
      },
    );
  }

  void _addTotal(
    Map<String, Map<String, BigInt>> totals,
    String currency,
    String kind,
    BigInt amount,
  ) {
    final currencyTotals = totals.putIfAbsent(currency, () => {});
    currencyTotals.update(
      kind,
      (current) => current + amount,
      ifAbsent: () => amount,
    );
  }

  Map<String, Object?> _totalsJson(Map<String, Map<String, BigInt>> totals) => {
    for (final currency in (totals.keys.toList()..sort()))
      currency: {
        'earnings_minor': (totals[currency]!['earning'] ?? BigInt.zero)
            .toString(),
        'deductions_minor': (totals[currency]!['deduction'] ?? BigInt.zero)
            .toString(),
        'employer_contributions_minor':
            (totals[currency]!['employer_contribution'] ?? BigInt.zero)
                .toString(),
        'employer_cost_minor':
            ((totals[currency]!['earning'] ?? BigInt.zero) +
                    (totals[currency]!['employer_contribution'] ?? BigInt.zero))
                .toString(),
        'net_minor':
            ((totals[currency]!['earning'] ?? BigInt.zero) -
                    (totals[currency]!['deduction'] ?? BigInt.zero))
                .toString(),
      },
  };

  Future<void> _actor(Session tx, String actor) async {
    await tx.execute(
      Sql.named("SELECT set_config('hr.actor_id',@actor,true)"),
      parameters: {'actor': actor},
    );
  }

  Future<void> _requireSensitive(Session tx, String company) async {
    final rows = await tx.execute(
      Sql.named(
        "SELECT hr.can_access(CAST(@company AS uuid),'employee.read_sensitive')",
      ),
      parameters: {'company': company},
    );
    if (rows.single[0] != true) throw const OperationDenied();
  }

  Future<void> _audit(
    Session tx,
    String actor,
    String company,
    String action,
    Map<String, Object?> details,
  ) async {
    await tx.execute(
      Sql.named('''
        INSERT INTO hr.audit_event(company_id,user_id,action,details)
        VALUES(CAST(@company AS uuid),CAST(@actor AS uuid),@action,
          CAST(@details AS jsonb))
      '''),
      parameters: {
        'company': company,
        'actor': actor,
        'action': action,
        'details': jsonEncode(details),
      },
    );
  }

  String _uuidV4() {
    final bytes = List<int>.generate(16, (_) => Random.secure().nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0'));
    final value = hex.join();
    return '${value.substring(0, 8)}-${value.substring(8, 12)}-${value.substring(12, 16)}-${value.substring(16, 20)}-${value.substring(20)}';
  }
}
