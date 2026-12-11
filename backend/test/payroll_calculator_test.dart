import 'package:hrpro_backend/src/application/payroll_calculator.dart';
import 'package:hrpro_backend/src/application/payroll_formula_engine.dart';
import 'package:test/test.dart';

void main() {
  group('payroll formula engine', () {
    PayrollFormulaSnapshot snapshot(String expression, Set<String> names) =>
        PayrollFormulaSnapshot(
          formulaId: 'standard-overtime',
          version: 3,
          expression: expression,
          allowlist: names,
        );

    test(
      'evaluates safe integer arithmetic exactly with declared variables',
      () {
        final plan = snapshot('(base + hours * rate) / 2', {
          'base',
          'hours',
          'rate',
        }).compile();

        expect(
          plan.evaluate({
            'base': BigInt.from(100),
            'hours': BigInt.from(3),
            'rate': BigInt.from(10),
          }),
          BigInt.from(65),
        );
        expect(plan.formulaId, 'standard-overtime');
        expect(plan.version, 3);
        expect(plan.variables, containsAll({'base', 'hours', 'rate'}));
      },
    );

    test('rejects missing and extra variables', () {
      final plan = snapshot('base + allowance', {'base', 'allowance'}).compile();
      expect(
        () => plan.evaluate({'base': BigInt.from(100)}),
        throwsA(isA<ArgumentError>()),
      );
      expect(
        () => plan.evaluate({
          'base': BigInt.from(100),
          'allowance': BigInt.from(5),
          'unlisted': BigInt.one,
        }),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('rejects names, calls, and executable code outside the grammar', () {
      expect(
        () => snapshot('salary + injected', {'salary'}).compile(),
        throwsA(isA<ArgumentError>()),
      );
      expect(
        () => snapshot('max(salary, 1)', {'salary'}).compile(),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => snapshot('salary; throw 1', {'salary'}).compile(),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => snapshot('salary.toString()', {'salary'}).compile(),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => snapshot('salary + Process.start', {'salary'}).compile(),
        throwsA(isA<FormatException>()),
      );
    });

    test('rejects malformed and non-integral expressions', () {
      expect(
        () => snapshot('base + * 2', {'base'}).compile(),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => snapshot('7 / 2', {}).compile().evaluate({}),
        throwsA(isA<FormatException>()),
      );
      expect(snapshot('9 / 3', {}).compile().evaluate({}), BigInt.from(3));
      expect(
        () => snapshot('7 / divisor', {'divisor'}).compile().evaluate({
          'divisor': BigInt.zero,
        }),
        throwsA(isA<IntegerDivisionByZeroException>()),
      );
    });

    test('enforces expression, token, literal, and numeric bounds', () {
      expect(
        () => snapshot(List.filled(4097, '1').join(), {}).compile(),
        throwsA(isA<ArgumentError>()),
      );
      final maxLengthExpression = '1${List.filled(4095, ' ').join()}';
      expect(
        maxLengthExpression.length,
        4096,
      );
      expect(
        snapshot(maxLengthExpression, {}).compile().evaluate({}),
        BigInt.one,
      );
      expect(
        () => snapshot(List.filled(257, '1').join('+'), {}).compile(),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => snapshot(List.filled(1235, '1').join(), {}).compile(),
        throwsA(isA<FormatException>()),
      );
      final plan = snapshot('amount', {'amount'}).compile();
      expect(
        () => plan.evaluate({'amount': BigInt.one << 4096}),
        throwsA(isA<RangeError>()),
      );
    });

    test('binds result lines to the selected formula version', () {
      final selected = snapshot('base + bonus', {'base', 'bonus'});
      final line = evaluatePayrollFormulaLine(
        snapshot: selected,
        expectedFormulaId: 'standard-overtime',
        expectedVersion: 3,
        code: 'CUSTOM_EARNING',
        kind: PayrollLineKind.earning,
        currency: 'USD',
        variables: {'base': BigInt.from(1000), 'bonus': BigInt.from(25)},
        sourceKind: 'approved_formula',
        sourceId: 'run-source-1',
      );

      expect(line.amountMinor, 1025);
      expect(line.code, 'CUSTOM_EARNING');
      expect(line.kind, PayrollLineKind.earning);
      expect(line.currency, 'USD');
      expect(line.sourceKind, 'approved_formula');
      expect(line.sourceId, 'run-source-1');
      expect(
        () => evaluatePayrollFormulaLine(
          snapshot: selected,
          expectedFormulaId: 'standard-overtime',
          expectedVersion: 2,
          code: 'CUSTOM_EARNING',
          kind: PayrollLineKind.earning,
          currency: 'USD',
          variables: {'base': BigInt.from(1000), 'bonus': BigInt.from(25)},
        ),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('refuses nonpositive and out-of-int64 payroll amounts', () {
      for (final expression in ['0', '-1', '9223372036854775808']) {
        final selected = snapshot(expression, {}).compile();
        expect(
          () => evaluatePayrollFormulaLine(
            snapshot: PayrollFormulaSnapshot(
              formulaId: selected.formulaId,
              version: selected.version,
              expression: selected.expression,
              allowlist: selected.allowlist,
            ),
            expectedFormulaId: selected.formulaId,
            expectedVersion: selected.version,
            code: 'CUSTOM_EARNING',
            kind: PayrollLineKind.earning,
            currency: 'USD',
            variables: const {},
          ),
          throwsA(anyOf(isA<ArgumentError>(), isA<RangeError>())),
        );
      }
    });
  });

  group('approved overtime earnings', () {
    test(
      'hourly pay adds only the configured premium with half-up rounding',
      () {
        expect(
          overtimeEarningMinor(
            rateMinor: 1500,
            minutes: 60,
            factorBasisPoints: 15000,
            category: 'workday',
            payBasis: 'hourly',
            requiredWorkMinutes: null,
          ),
          750,
        );
        expect(
          overtimeEarningMinor(
            rateMinor: 1500,
            minutes: 60,
            factorBasisPoints: 10000,
            category: 'workday',
            payBasis: 'hourly',
            requiredWorkMinutes: null,
          ),
          0,
        );
      },
    );

    test(
      'monthly and daily pay use configured factor and schedule minutes',
      () {
        expect(
          overtimeEarningMinor(
            rateMinor: 250000,
            minutes: 60,
            factorBasisPoints: 15000,
            category: 'workday',
            payBasis: 'monthly',
            requiredWorkMinutes: 9600,
          ),
          2344,
        );
        expect(
          overtimeEarningMinor(
            rateMinor: 10000,
            minutes: 60,
            factorBasisPoints: 15000,
            category: 'workday',
            payBasis: 'daily',
            requiredWorkMinutes: 480,
          ),
          1875,
        );
      },
    );

    test('uses configured company-holiday factors without inference', () {
      expect(
        overtimeEarningMinor(
          rateMinor: 1500,
          minutes: 60,
          factorBasisPoints: 20000,
          category: 'company_holiday',
          payBasis: 'hourly',
          requiredWorkMinutes: null,
        ),
        1500,
      );
      expect(
        overtimeEarningMinor(
          rateMinor: 10000,
          minutes: 60,
          factorBasisPoints: 20000,
          category: 'company_holiday',
          payBasis: 'daily',
          requiredWorkMinutes: 480,
        ),
        2500,
      );
      expect(
        overtimeEarningMinor(
          rateMinor: 250000,
          minutes: 60,
          factorBasisPoints: 20000,
          category: 'company_holiday',
          payBasis: 'monthly',
          requiredWorkMinutes: 9600,
        ),
        3125,
      );
      expect(
        overtimeEarningMinor(
          rateMinor: 10000,
          minutes: 60,
          factorBasisPoints: 20000,
          category: 'weekly_rest',
          payBasis: 'daily',
          requiredWorkMinutes: null,
        ),
        isNull,
      );
      expect(
        overtimeEarningMinor(
          rateMinor: 1500,
          minutes: 60,
          factorBasisPoints: 20000,
          category: 'public_holiday',
          payBasis: 'monthly',
          requiredWorkMinutes: 9600,
        ),
        isNull,
      );
      expect(
        overtimeEarningMinor(
          rateMinor: 1500,
          minutes: 60,
          factorBasisPoints: 9000,
          category: 'workday',
          payBasis: 'hourly',
          requiredWorkMinutes: null,
        ),
        isNull,
      );
    });
  });

  group('28-to-27 payroll periods', () {
    test('accepts month boundaries including February and year rollover', () {
      expect(
        supportsPayrollPeriod(
          frequency: '28_to_27',
          startsOn: DateTime(2026, 1, 28),
          endsOn: DateTime(2026, 2, 27),
        ),
        isTrue,
      );
      expect(
        supportsPayrollPeriod(
          frequency: '28_to_27',
          startsOn: DateTime(2024, 2, 28),
          endsOn: DateTime(2024, 3, 27),
        ),
        isTrue,
      );
      expect(
        supportsPayrollPeriod(
          frequency: '28_to_27',
          startsOn: DateTime(2026, 12, 28),
          endsOn: DateTime(2027, 1, 27),
        ),
        isTrue,
      );
    });

    test('rejects misaligned dates and preserves a monthly salary exactly', () {
      final starts = DateTime(2026, 1, 28);
      final ends = DateTime(2026, 2, 27);
      expect(
        supportsPayrollPeriod(
          frequency: '28_to_27',
          startsOn: starts,
          endsOn: DateTime(2026, 2, 28),
        ),
        isFalse,
      );
      expect(
        payrollSalaryAmountMinor(
          salaryMinor: 120000,
          periodFrequency: '28_to_27',
          salaryFrequency: 'monthly',
          startsOn: starts,
          endsOn: ends,
        ),
        120000,
      );
      expect(
        payrollSalaryAmountMinor(
          salaryMinor: 120000,
          periodFrequency: '28_to_27',
          salaryFrequency: 'weekly',
          startsOn: starts,
          endsOn: ends,
        ),
        isNull,
      );
    });
  });

  group('semimonthly payroll periods', () {
    test('accepts the 1st-15th and 16th-through-month-end periods', () {
      expect(
        supportsPayrollPeriod(
          frequency: 'semimonthly',
          startsOn: DateTime(2026, 1, 1),
          endsOn: DateTime(2026, 1, 15),
        ),
        isTrue,
      );
      expect(
        supportsPayrollPeriod(
          frequency: 'semimonthly',
          startsOn: DateTime(2024, 2, 16),
          endsOn: DateTime(2024, 2, 29),
        ),
        isTrue,
      );
      expect(
        supportsPayrollPeriod(
          frequency: 'semimonthly',
          startsOn: DateTime(2026, 2, 16),
          endsOn: DateTime(2026, 2, 28),
        ),
        isTrue,
      );
      expect(
        supportsPayrollPeriod(
          frequency: 'semimonthly',
          startsOn: DateTime(2026, 1, 2),
          endsOn: DateTime(2026, 1, 15),
        ),
        isFalse,
      );
    });

    test('splits monthly salary exactly across both halves', () {
      const monthlyMinor = 250001;
      final first = payrollSalaryAmountMinor(
        salaryMinor: monthlyMinor,
        periodFrequency: 'semimonthly',
        salaryFrequency: 'monthly',
        startsOn: DateTime(2026, 1, 1),
        endsOn: DateTime(2026, 1, 15),
      );
      final second = payrollSalaryAmountMinor(
        salaryMinor: monthlyMinor,
        periodFrequency: 'semimonthly',
        salaryFrequency: 'monthly',
        startsOn: DateTime(2026, 1, 16),
        endsOn: DateTime(2026, 1, 31),
      );
      expect(first, 125000);
      expect(second, 125001);
      expect(first! + second!, monthlyMinor);
      expect(
        payrollSalaryAmountMinor(
          salaryMinor: 1,
          periodFrequency: 'semimonthly',
          salaryFrequency: 'monthly',
          startsOn: DateTime(2026, 1, 1),
          endsOn: DateTime(2026, 1, 15),
        ),
        isNull,
      );
    });
  });

  group('partial-period salary proration', () {
    test('counts inclusive calendar dates without daylight-saving drift', () {
      expect(
        payrollCalendarDayUnitsInclusive(
          from: DateTime(2029, 3, 1),
          to: DateTime(2029, 3, 31),
        ),
        31,
      );
      expect(
        payrollCalendarDayUnitsInclusive(
          from: DateTime(2028, 2, 1),
          to: DateTime(2028, 2, 29),
        ),
        29,
      );
      expect(
        payrollCalendarDayUnitsInclusive(
          from: DateTime(2026, 1, 2),
          to: DateTime(2026, 1, 1),
        ),
        isNull,
      );
    });

    test('rounds calendar-day shares in minor units across month lengths', () {
      expect(
        proratedPayrollAmountMinor(
          periodAmountMinor: 100000,
          eligibleUnits: 16,
          periodUnits: 31,
        ),
        51613,
      );
      expect(
        proratedPayrollAmountMinor(
          periodAmountMinor: 100000,
          eligibleUnits: 15,
          periodUnits: 29,
        ),
        51724,
      );
      expect(
        proratedPayrollAmountMinor(
          periodAmountMinor: 100000,
          eligibleUnits: 15,
          periodUnits: 28,
        ),
        53571,
      );
    });

    test('preserves full-period amount and rejects invalid unit ranges', () {
      expect(
        proratedPayrollAmountMinor(
          periodAmountMinor: 12345,
          eligibleUnits: 31,
          periodUnits: 31,
        ),
        12345,
      );
      expect(
        proratedPayrollAmountMinor(
          periodAmountMinor: 1000,
          eligibleUnits: 32,
          periodUnits: 31,
        ),
        isNull,
      );
      expect(
        proratedPayrollAmountMinor(
          periodAmountMinor: 1000,
          eligibleUnits: 1,
          periodUnits: 0,
        ),
        isNull,
      );
    });
  });

  group('hourly payroll earnings', () {
    final cleanAttendance = <String, dynamic>{
      'worked_minutes': 60,
      'overtime_candidate_minutes': 0,
      'missing_punches': 0,
      'duplicate_count': 0,
      'invalid_count': 0,
      'day_off_work_minutes': 0,
      'company_holiday_work_minutes': 0,
      'public_reference_holiday_work_minutes': 0,
      'night_work_minutes': null,
    };

    int? amount(int workedMinutes) => hourlyPayrollEarningsMinor(
      rateMinor: 1250,
      attendanceTotals: {...cleanAttendance, 'worked_minutes': workedMinutes},
      periodFrequency: 'monthly',
      startsOn: DateTime(2026, 1, 1),
      endsOn: DateTime(2026, 1, 31),
    );

    test('calculates hourly pay from verified rounded attendance minutes', () {
      expect(amount(60), 1250);
      expect(amount(30), 625);
      expect(amount(1), 21);
      expect(amount(0), 0);
    });

    test(
      'blocks incomplete attendance, data errors and unresolved overtime',
      () {
        for (final totals in <Map<String, dynamic>?>[
          null,
          {...cleanAttendance, 'worked_minutes': -1},
          {...cleanAttendance, 'missing_punches': 1},
          {...cleanAttendance, 'duplicate_count': 1},
          {...cleanAttendance, 'invalid_count': 1},
          {...cleanAttendance, 'overtime_candidate_minutes': 1},
          {...cleanAttendance, 'day_off_work_minutes': 60},
          {...cleanAttendance, 'company_holiday_work_minutes': 60},
          {...cleanAttendance, 'public_reference_holiday_work_minutes': 60},
          {...cleanAttendance, 'night_work_minutes': 60},
        ]) {
          expect(
            hourlyPayrollEarningsMinor(
              rateMinor: 1250,
              attendanceTotals: totals,
              periodFrequency: 'monthly',
              startsOn: DateTime(2026, 1, 1),
              endsOn: DateTime(2026, 1, 31),
            ),
            isNull,
          );
        }
        expect(
          hourlyPayrollEarningsMinor(
            rateMinor: 1250,
            attendanceTotals: cleanAttendance,
            periodFrequency: 'monthly',
            startsOn: DateTime(2026, 1, 2),
            endsOn: DateTime(2026, 1, 31),
          ),
          isNull,
        );
      },
    );
  });

  group('daily payroll earnings', () {
    final cleanAttendance = <String, dynamic>{
      'daily_full_work_days': 3,
      'daily_partial_work_days': 0,
      'overtime_candidate_minutes': 0,
      'missing_punches': 0,
      'duplicate_count': 0,
      'invalid_count': 0,
      'day_off_work_minutes': 0,
      'company_holiday_work_minutes': 0,
      'public_reference_holiday_work_minutes': 0,
      'night_work_minutes': null,
    };

    int? amount(Map<String, dynamic> totals) => dailyPayrollEarningsMinor(
      rateMinor: 5000,
      attendanceTotals: totals,
      periodFrequency: 'weekly',
      startsOn: DateTime(2026, 1, 5),
      endsOn: DateTime(2026, 1, 11),
    );

    test('pays the daily rate for complete scheduled workdays', () {
      expect(amount(cleanAttendance), 15000);
      expect(amount({...cleanAttendance, 'daily_full_work_days': 0}), 0);
      expect(amount({...cleanAttendance, 'daily_full_work_days': 5}), 25000);
    });

    test(
      'blocks partial days, attendance exceptions and unresolved overtime',
      () {
        for (final totals in [
          {...cleanAttendance, 'daily_partial_work_days': 1},
          {...cleanAttendance, 'missing_punches': 1},
          {...cleanAttendance, 'duplicate_count': 1},
          {...cleanAttendance, 'invalid_count': 1},
          {...cleanAttendance, 'overtime_candidate_minutes': 1},
          {...cleanAttendance, 'day_off_work_minutes': 60},
          {...cleanAttendance, 'company_holiday_work_minutes': 60},
          {...cleanAttendance, 'public_reference_holiday_work_minutes': 60},
          {...cleanAttendance, 'night_work_minutes': 60},
        ]) {
          expect(amount(totals), isNull);
        }
        expect(
          dailyPayrollEarningsMinor(
            rateMinor: 5000,
            attendanceTotals: cleanAttendance,
            periodFrequency: 'weekly',
            startsOn: DateTime(2026, 1, 6),
            endsOn: DateTime(2026, 1, 11),
          ),
          isNull,
        );
      },
    );
  });

  group('PayrollLine.parseMinorUnits', () {
    test('parses exact decimal text without binary floating point', () {
      expect(PayrollLine.parseMinorUnits('0.1'), 10);
      expect(
        PayrollLine.parseMinorUnits('123456789012345.67'),
        12345678901234567,
      );
      expect(PayrollLine.parseMinorUnits('9'), 900);
    });

    test('rejects signs, excess precision and oversized values', () {
      for (final invalid in ['-1.00', '+1.00', '1.001', '1000000000000000']) {
        expect(() => PayrollLine.parseMinorUnits(invalid), throwsArgumentError);
      }
    });
  });

  group('NSSF membership period eligibility', () {
    final starts = DateTime(2029, 3, 1);
    final ends = DateTime(2029, 3, 31);

    test('distinguishes registration, active, and stopped periods', () {
      expect(
        nssfPayrollEligibility(
          hasRegistrationNumber: false,
          registrationDate: null,
          stoppedDate: null,
          startsOn: starts,
          endsOn: ends,
        ),
        NssfPayrollEligibility.notRegistered,
      );
      expect(
        nssfPayrollEligibility(
          hasRegistrationNumber: true,
          registrationDate: DateTime(2020, 1, 1),
          stoppedDate: null,
          startsOn: starts,
          endsOn: ends,
        ),
        NssfPayrollEligibility.eligible,
      );
      expect(
        nssfPayrollEligibility(
          hasRegistrationNumber: true,
          registrationDate: DateTime(2020, 1, 1),
          stoppedDate: DateTime(2029, 2, 28),
          startsOn: starts,
          endsOn: ends,
        ),
        NssfPayrollEligibility.notRegistered,
      );
    });

    test('requires a split when membership begins or stops mid-period', () {
      expect(
        nssfPayrollEligibility(
          hasRegistrationNumber: true,
          registrationDate: DateTime(2029, 3, 15),
          stoppedDate: null,
          startsOn: starts,
          endsOn: ends,
        ),
        NssfPayrollEligibility.splitRequired,
      );
      expect(
        nssfPayrollEligibility(
          hasRegistrationNumber: true,
          registrationDate: DateTime(2020, 1, 1),
          stoppedDate: DateTime(2029, 3, 15),
          startsOn: starts,
          endsOn: ends,
        ),
        NssfPayrollEligibility.splitRequired,
      );
    });

    test('rejects inconsistent membership dates and periods', () {
      expect(
        nssfPayrollEligibility(
          hasRegistrationNumber: true,
          registrationDate: DateTime(2029, 3, 15),
          stoppedDate: DateTime(2029, 3, 14),
          startsOn: starts,
          endsOn: ends,
        ),
        NssfPayrollEligibility.invalid,
      );
    });
  });

  group('nssfEmployeeContributionMinor', () {
    test('applies a configured wage ceiling and half-up rounding', () {
      expect(
        nssfEmployeeContributionMinor(
          eligibleWagesMinor: 10001,
          employeeRateBasisPoints: 1000,
          wageBaseCapMinor: 10000,
        ),
        1000,
      );
      expect(
        nssfEmployeeContributionMinor(
          eligibleWagesMinor: 5,
          employeeRateBasisPoints: 1000,
          wageBaseCapMinor: null,
        ),
        1,
      );
    });

    test('keeps currency math exact and rejects invalid policy inputs', () {
      expect(
        nssfEmployeeContributionMinor(
          eligibleWagesMinor: 123456789012345,
          employeeRateBasisPoints: 300,
          wageBaseCapMinor: null,
        ),
        3703703670370,
      );
      expect(
        nssfEmployeeContributionMinor(
          eligibleWagesMinor: 100,
          employeeRateBasisPoints: 0,
          wageBaseCapMinor: null,
        ),
        0,
      );
      for (final input in [
        (-1, 1000, null),
        (100, -1, null),
        (100, 10001, null),
        (100, 1000, 0),
      ]) {
        expect(
          nssfEmployeeContributionMinor(
            eligibleWagesMinor: input.$1,
            employeeRateBasisPoints: input.$2,
            wageBaseCapMinor: input.$3,
          ),
          isNull,
        );
      }
    });
  });

  group('Lebanese payroll income-tax withholding', () {
    const brackets = [
      LebanonPayrollTaxBracket(
        annualUpperBoundMinor: 600000000,
        rateBasisPoints: 200,
      ),
      LebanonPayrollTaxBracket(
        annualUpperBoundMinor: 1500000000,
        rateBasisPoints: 400,
      ),
      LebanonPayrollTaxBracket(
        annualUpperBoundMinor: 3000000000,
        rateBasisPoints: 700,
      ),
      LebanonPayrollTaxBracket(
        annualUpperBoundMinor: 6000000000,
        rateBasisPoints: 1100,
      ),
      LebanonPayrollTaxBracket(
        annualUpperBoundMinor: 12000000000,
        rateBasisPoints: 1500,
      ),
      LebanonPayrollTaxBracket(
        annualUpperBoundMinor: null,
        rateBasisPoints: 2000,
      ),
    ];

    test(
      'calculates configured synthetic progressive bands for full-year income',
      () {
        final result = lebanonPayrollTaxWithholding(
          taxableIncomeToDateMinor: 2000000000,
          priorWithheldTaxMinor: 0,
          taxDaysToDate: 360,
          primaryEmployer: false,
          annualPersonalDeductionMinor: 0,
          annualSpouseDeductionMinor: 0,
          dependentSpouse: false,
          annualChildDeductionMinor: 0,
          eligibleDependentChildren: 0,
          dailyWorkDaysToDate: 0,
          dailyDeductionPerWorkedDayMinor: 0,
          method: LebanonPayrollTaxMethod.progressive,
          brackets: brackets,
        );

        expect(result?.taxDueToDateMinor, 83000000);
        expect(result?.withholdingMinor, 83000000);
        expect(result?.creditToDateMinor, 0);
      },
    );

    test(
      'prorates annual personal allowance and brackets by 30-day months',
      () {
        final result = lebanonPayrollTaxWithholding(
          taxableIncomeToDateMinor: 800000000,
          priorWithheldTaxMinor: 0,
          taxDaysToDate: 180,
          primaryEmployer: true,
          annualPersonalDeductionMinor: 750000000,
          annualSpouseDeductionMinor: 0,
          dependentSpouse: false,
          annualChildDeductionMinor: 0,
          eligibleDependentChildren: 0,
          dailyWorkDaysToDate: 0,
          dailyDeductionPerWorkedDayMinor: 0,
          method: LebanonPayrollTaxMethod.progressive,
          brackets: brackets,
        );

        expect(result?.taxableBaseToDateMinor, 425000000);
        expect(result?.taxDueToDateMinor, 11000000);
      },
    );

    test(
      'never emits negative withholding and exposes the cumulative credit',
      () {
        final result = lebanonPayrollTaxWithholding(
          taxableIncomeToDateMinor: 2000000000,
          priorWithheldTaxMinor: 90000000,
          taxDaysToDate: 360,
          primaryEmployer: false,
          annualPersonalDeductionMinor: 0,
          annualSpouseDeductionMinor: 0,
          dependentSpouse: false,
          annualChildDeductionMinor: 0,
          eligibleDependentChildren: 0,
          dailyWorkDaysToDate: 0,
          dailyDeductionPerWorkedDayMinor: 0,
          method: LebanonPayrollTaxMethod.progressive,
          brackets: brackets,
        );

        expect(result?.withholdingMinor, 0);
        expect(result?.creditToDateMinor, 7000000);
      },
    );

    test('uses the per-day relief for daily-paid hourly employees', () {
      final result = lebanonPayrollTaxWithholding(
        taxableIncomeToDateMinor: 500000000,
        priorWithheldTaxMinor: 0,
        taxDaysToDate: 180,
        primaryEmployer: true,
        annualPersonalDeductionMinor: 750000000,
        annualSpouseDeductionMinor: 250000000,
        dependentSpouse: true,
        annualChildDeductionMinor: 50000000,
        eligibleDependentChildren: 5,
        dailyWorkDaysToDate: 20,
        dailyDeductionPerWorkedDayMinor: 2500000,
        method: LebanonPayrollTaxMethod.dailyPaidHourly,
        brackets: brackets,
      );

      expect(result?.taxableBaseToDateMinor, 450000000);
      expect(result?.taxDueToDateMinor, 12000000);
    });

    test('uses the configured synthetic piecework rate without deductions', () {
      final result = lebanonPayrollTaxWithholding(
        taxableIncomeToDateMinor: 100000000,
        priorWithheldTaxMinor: 0,
        taxDaysToDate: 30,
        primaryEmployer: true,
        annualPersonalDeductionMinor: 750000000,
        annualSpouseDeductionMinor: 250000000,
        dependentSpouse: true,
        annualChildDeductionMinor: 50000000,
        eligibleDependentChildren: 5,
        dailyWorkDaysToDate: 30,
        dailyDeductionPerWorkedDayMinor: 2500000,
        pieceworkRateBasisPoints: 300,
        method: LebanonPayrollTaxMethod.piecework,
        brackets: brackets,
      );

      expect(result?.taxableBaseToDateMinor, 100000000);
      expect(result?.taxDueToDateMinor, 3000000);
      expect(result?.withholdingMinor, 3000000);
    });

    test('rejects daily workdays beyond the tax year-to-date span', () {
      LebanonPayrollTaxWithholding? calculate({
        required int taxDays,
        required int workedDays,
      }) => lebanonPayrollTaxWithholding(
            taxableIncomeToDateMinor: 1000000,
            priorWithheldTaxMinor: 0,
            taxDaysToDate: taxDays,
            primaryEmployer: false,
            annualPersonalDeductionMinor: 0,
            annualSpouseDeductionMinor: 0,
            dependentSpouse: false,
            annualChildDeductionMinor: 0,
            eligibleDependentChildren: 0,
            dailyWorkDaysToDate: workedDays,
            dailyDeductionPerWorkedDayMinor: 100,
            method: LebanonPayrollTaxMethod.dailyPaidHourly,
            brackets: brackets,
          );

      expect(calculate(taxDays: 30, workedDays: 30), isNotNull);
      expect(calculate(taxDays: 30, workedDays: 31), isNull);
    });

    test(
      'piecework tax rate is required and supports effective policy rates',
      () {
        LebanonPayrollTaxWithholding? calculate(int? rate) =>
            lebanonPayrollTaxWithholding(
              taxableIncomeToDateMinor: 100000000,
              priorWithheldTaxMinor: 0,
              taxDaysToDate: 30,
              primaryEmployer: true,
              annualPersonalDeductionMinor: 750000000,
              annualSpouseDeductionMinor: 250000000,
              dependentSpouse: true,
              annualChildDeductionMinor: 50000000,
              eligibleDependentChildren: 5,
              dailyWorkDaysToDate: 30,
              dailyDeductionPerWorkedDayMinor: 2500000,
              pieceworkRateBasisPoints: rate,
              method: LebanonPayrollTaxMethod.piecework,
              brackets: brackets,
            );

        expect(calculate(null), isNull);
        expect(calculate(500)?.taxDueToDateMinor, 5000000);
        expect(calculate(10001), isNull);
      },
    );

    test('rejects invalid year-to-date inputs and malformed schedules', () {
      LebanonPayrollTaxWithholding? calculate({
        int income = 1000000,
        int taxDays = 30,
        List<LebanonPayrollTaxBracket> schedule = brackets,
      }) => lebanonPayrollTaxWithholding(
        taxableIncomeToDateMinor: income,
        priorWithheldTaxMinor: 0,
        taxDaysToDate: taxDays,
        primaryEmployer: true,
        annualPersonalDeductionMinor: 0,
        annualSpouseDeductionMinor: 0,
        dependentSpouse: false,
        annualChildDeductionMinor: 0,
        eligibleDependentChildren: 0,
        dailyWorkDaysToDate: 0,
        dailyDeductionPerWorkedDayMinor: 0,
        method: LebanonPayrollTaxMethod.progressive,
        brackets: schedule,
      );

      expect(calculate(income: -1), isNull);
      expect(calculate(taxDays: 0), isNull);
      expect(
        calculate(
          schedule: const [
            LebanonPayrollTaxBracket(
              annualUpperBoundMinor: 100,
              rateBasisPoints: 500,
            ),
          ],
        ),
        isNull,
      );
    });

    test(
      'converts foreign minor units only with an exact sourced rational',
      () {
        expect(
          payrollTaxCurrencyToLbpMinor(
            amountMinor: 100,
            lbpPerCurrencyUnitNumerator: 89500,
            lbpPerCurrencyUnitDenominator: 1,
          ),
          8950000,
        );
        expect(
          payrollTaxCurrencyToLbpMinor(
            amountMinor: 1,
            lbpPerCurrencyUnitNumerator: 1,
            lbpPerCurrencyUnitDenominator: 2,
          ),
          1,
        );
        expect(
          payrollTaxCurrencyToLbpMinor(
            amountMinor: 100,
            lbpPerCurrencyUnitNumerator: 0,
            lbpPerCurrencyUnitDenominator: 1,
          ),
          isNull,
        );
      },
    );
  });

  test('calculates earnings, deductions and net separately per currency', () {
    final summary = calculatePayroll([
      PayrollLine(
        code: 'basic_salary',
        kind: PayrollLineKind.earning,
        currency: 'USD',
        amountMinor: PayrollLine.parseMinorUnits('1500.25'),
      ),
      PayrollLine(
        code: 'approved_unpaid_leave',
        kind: PayrollLineKind.deduction,
        currency: 'USD',
        amountMinor: PayrollLine.parseMinorUnits('25.10'),
        sourceKind: 'leave',
        sourceId: 'synthetic-leave-id',
      ),
      PayrollLine(
        code: 'transport',
        kind: PayrollLineKind.earning,
        currency: 'LBP',
        amountMinor: PayrollLine.parseMinorUnits('1000000'),
      ),
    ]);

    expect(summary.totalsByCurrency.keys, ['LBP', 'USD']);
    expect(summary.totalsByCurrency['USD']!.earningsMinor, 150025);
    expect(summary.totalsByCurrency['USD']!.deductionsMinor, 2510);
    expect(summary.totalsByCurrency['USD']!.netMinor, 147515);
    expect(summary.totalsByCurrency['LBP']!.netMinor, 100000000);
  });

  test('checks per-currency payroll total overflow', () {
    const maxInt64 = 0x7fffffffffffffff;
    expect(
      () => calculatePayroll([
        PayrollLine(
          code: 'large_salary',
          kind: PayrollLineKind.earning,
          currency: 'USD',
          amountMinor: maxInt64,
        ),
        PayrollLine(
          code: 'small_bonus',
          kind: PayrollLineKind.earning,
          currency: 'USD',
          amountMinor: 1,
        ),
      ]),
      throwsA(isA<RangeError>()),
    );
  });

  test('rejects invalid currency, amount, or incomplete source linkage', () {
    expect(
      () => PayrollLine(
        code: 'salary',
        kind: PayrollLineKind.earning,
        currency: 'US\$',
        amountMinor: 100,
      ),
      throwsArgumentError,
    );
    expect(
      () => PayrollLine(
        code: 'salary',
        kind: PayrollLineKind.earning,
        currency: 'USD',
        amountMinor: 0,
      ),
      throwsArgumentError,
    );
    expect(
      () => PayrollLine(
        code: 'leave',
        kind: PayrollLineKind.deduction,
        currency: 'USD',
        amountMinor: 100,
        sourceKind: 'leave',
      ),
      throwsArgumentError,
    );
  });

  group('calculateApprovedLeaveDeduction', () {
    const unpaidAnnualLeave = LeavePayPolicy(
      leaveType: 'annual',
      paidBasisPoints: 0,
      unitBasis: LeavePayUnitBasis.scheduledWorkDay,
      unitsPerPayrollPeriod: 22,
    );

    test('uses explicit employer policy and retains the leave source', () {
      final line = calculateApprovedLeaveDeduction(
        leaveId: 'synthetic-approved-leave',
        leaveType: 'annual',
        status: 'approved',
        unitsInPayrollPeriod: 1,
        baseSalaryMinor: 220000,
        currency: 'USD',
        policy: unpaidAnnualLeave,
      );

      expect(line, isNotNull);
      expect(line!.amountMinor, 10000);
      expect(line.kind, PayrollLineKind.deduction);
      expect(line.sourceKind, 'leave');
      expect(line.sourceId, 'synthetic-approved-leave');
    });

    test('ignores pending and rejected requests', () {
      for (final status in ['pending', 'rejected']) {
        expect(
          calculateApprovedLeaveDeduction(
            leaveId: 'synthetic-leave',
            leaveType: 'annual',
            status: status,
            unitsInPayrollPeriod: 1,
            baseSalaryMinor: 220000,
            currency: 'USD',
            policy: unpaidAnnualLeave,
          ),
          isNull,
        );
      }
    });

    test('respects partial and fully paid company rules', () {
      final halfPaid = calculateApprovedLeaveDeduction(
        leaveId: 'synthetic-half-paid-leave',
        leaveType: 'annual',
        status: 'approved',
        unitsInPayrollPeriod: 1,
        baseSalaryMinor: 220000,
        currency: 'USD',
        policy: const LeavePayPolicy(
          leaveType: 'annual',
          paidBasisPoints: 5000,
          unitBasis: LeavePayUnitBasis.calendarDay,
          unitsPerPayrollPeriod: 22,
        ),
      );
      expect(halfPaid!.amountMinor, 5000);
      expect(
        calculateApprovedLeaveDeduction(
          leaveId: 'synthetic-paid-leave',
          leaveType: 'annual',
          status: 'approved',
          unitsInPayrollPeriod: 1,
          baseSalaryMinor: 220000,
          currency: 'USD',
          policy: const LeavePayPolicy(
            leaveType: 'annual',
            paidBasisPoints: 10000,
            unitBasis: LeavePayUnitBasis.scheduledWorkDay,
            unitsPerPayrollPeriod: 22,
          ),
        ),
        isNull,
      );
    });

    test('rounds a half-minor-unit deduction up deterministically', () {
      final line = calculateApprovedLeaveDeduction(
        leaveId: 'synthetic-rounding-leave',
        leaveType: 'annual',
        status: 'approved',
        unitsInPayrollPeriod: 1,
        baseSalaryMinor: 1,
        currency: 'USD',
        policy: const LeavePayPolicy(
          leaveType: 'annual',
          paidBasisPoints: 0,
          unitBasis: LeavePayUnitBasis.scheduledWorkDay,
          unitsPerPayrollPeriod: 2,
        ),
      );
      expect(line!.amountMinor, 1);
    });

    test('rejects missing or mismatched policy inputs', () {
      expect(
        () => calculateApprovedLeaveDeduction(
          leaveId: 'synthetic-leave',
          leaveType: 'sick',
          status: 'approved',
          unitsInPayrollPeriod: 1,
          baseSalaryMinor: 220000,
          currency: 'USD',
          policy: unpaidAnnualLeave,
        ),
        throwsArgumentError,
      );
      expect(
        () => calculateApprovedLeaveDeduction(
          leaveId: 'synthetic-leave',
          leaveType: 'annual',
          status: 'approved',
          unitsInPayrollPeriod: 0,
          baseSalaryMinor: 220000,
          currency: 'USD',
          policy: unpaidAnnualLeave,
        ),
        throwsArgumentError,
      );
      expect(
        () => calculateApprovedLeaveDeduction(
          leaveId: 'synthetic-leave',
          leaveType: 'annual',
          status: 'approved',
          unitsInPayrollPeriod: 23,
          baseSalaryMinor: 220000,
          currency: 'USD',
          policy: unpaidAnnualLeave,
        ),
        throwsArgumentError,
      );
    });
  });

  group('calculateApprovedLeaveEarning', () {
    test('pays full and partial leave only under explicit policy', () {
      final fullPaid = calculateApprovedLeaveEarning(
        leaveId: 'synthetic-full-paid-leave',
        leaveType: 'annual',
        status: 'approved',
        unitsInPayrollPeriod: 1,
        baseSalaryMinor: 220000,
        currency: 'USD',
        policy: const LeavePayPolicy(
          leaveType: 'annual',
          paidBasisPoints: 10000,
          unitBasis: LeavePayUnitBasis.scheduledWorkDay,
          unitsPerPayrollPeriod: 22,
        ),
      );
      expect(fullPaid, isNotNull);
      expect(fullPaid!.amountMinor, 10000);
      expect(fullPaid.kind, PayrollLineKind.earning);
      expect(fullPaid.sourceKind, 'leave');
      expect(fullPaid.sourceId, 'synthetic-full-paid-leave');

      final halfPaid = calculateApprovedLeaveEarning(
        leaveId: 'synthetic-half-paid-leave',
        leaveType: 'annual',
        status: 'approved',
        unitsInPayrollPeriod: 1,
        baseSalaryMinor: 220000,
        currency: 'USD',
        policy: const LeavePayPolicy(
          leaveType: 'annual',
          paidBasisPoints: 5000,
          unitBasis: LeavePayUnitBasis.calendarDay,
          unitsPerPayrollPeriod: 22,
        ),
      );
      expect(halfPaid?.amountMinor, 5000);
      expect(halfPaid?.kind, PayrollLineKind.earning);
      expect(halfPaid?.sourceKind, 'leave');
    });

    test('returns no earning for unpaid or nonapproved leave', () {
      for (final status in ['approved', 'pending', 'rejected']) {
        expect(
          calculateApprovedLeaveEarning(
            leaveId: 'synthetic-unpaid-leave',
            leaveType: 'annual',
            status: status,
            unitsInPayrollPeriod: 1,
            baseSalaryMinor: 220000,
            currency: 'USD',
            policy: const LeavePayPolicy(
              leaveType: 'annual',
              paidBasisPoints: 0,
              unitBasis: LeavePayUnitBasis.scheduledWorkDay,
              unitsPerPayrollPeriod: 22,
            ),
          ),
          isNull,
        );
      }
    });

    test('rounds half-minor units up and suppresses a zero rounded earning', () {
      final roundedUp = calculateApprovedLeaveEarning(
        leaveId: 'synthetic-rounding-leave',
        leaveType: 'annual',
        status: 'approved',
        unitsInPayrollPeriod: 1,
        baseSalaryMinor: 1,
        currency: 'USD',
        policy: const LeavePayPolicy(
          leaveType: 'annual',
          paidBasisPoints: 10000,
          unitBasis: LeavePayUnitBasis.scheduledWorkDay,
          unitsPerPayrollPeriod: 2,
        ),
      );
      expect(roundedUp?.amountMinor, 1);

      expect(
        calculateApprovedLeaveEarning(
          leaveId: 'synthetic-zero-rounding-leave',
          leaveType: 'annual',
          status: 'approved',
          unitsInPayrollPeriod: 1,
          baseSalaryMinor: 1,
          currency: 'USD',
          policy: const LeavePayPolicy(
            leaveType: 'annual',
            paidBasisPoints: 5000,
            unitBasis: LeavePayUnitBasis.scheduledWorkDay,
            unitsPerPayrollPeriod: 2,
          ),
        ),
        isNull,
      );
    });

    test('keeps large intermediate arithmetic exact in minor units', () {
      const maxInt64 = 0x7fffffffffffffff;
      final line = calculateApprovedLeaveEarning(
        leaveId: 'synthetic-large-leave',
        leaveType: 'annual',
        status: 'approved',
        unitsInPayrollPeriod: 22,
        baseSalaryMinor: maxInt64,
        currency: 'LBP',
        policy: const LeavePayPolicy(
          leaveType: 'annual',
          paidBasisPoints: 10000,
          unitBasis: LeavePayUnitBasis.scheduledWorkDay,
          unitsPerPayrollPeriod: 22,
        ),
      );
      expect(line?.amountMinor, maxInt64);
    });

    test('rejects leave policy, denominator, identity, and currency mismatches', () {
      const annualPolicy = LeavePayPolicy(
        leaveType: 'annual',
        paidBasisPoints: 5000,
        unitBasis: LeavePayUnitBasis.scheduledWorkDay,
        unitsPerPayrollPeriod: 22,
      );
      for (final units in [0, 23]) {
        expect(
          () => calculateApprovedLeaveEarning(
            leaveId: 'synthetic-leave',
            leaveType: 'annual',
            status: 'approved',
            unitsInPayrollPeriod: units,
            baseSalaryMinor: 220000,
            currency: 'USD',
            policy: annualPolicy,
          ),
          throwsArgumentError,
        );
      }
      expect(
        () => calculateApprovedLeaveEarning(
          leaveId: 'synthetic-leave',
          leaveType: 'sick',
          status: 'approved',
          unitsInPayrollPeriod: 1,
          baseSalaryMinor: 220000,
          currency: 'USD',
          policy: annualPolicy,
        ),
        throwsArgumentError,
      );
      expect(
        () => calculateApprovedLeaveEarning(
          leaveId: '',
          leaveType: 'annual',
          status: 'approved',
          unitsInPayrollPeriod: 1,
          baseSalaryMinor: 220000,
          currency: 'USD',
          policy: annualPolicy,
        ),
        throwsArgumentError,
      );
      expect(
        () => calculateApprovedLeaveEarning(
          leaveId: 'synthetic-leave',
          leaveType: 'annual',
          status: 'approved',
          unitsInPayrollPeriod: 1,
          baseSalaryMinor: 220000,
          currency: 'US\$',
          policy: annualPolicy,
        ),
        throwsArgumentError,
      );
    });
  });

  group('night shift allowance', () {
    test('uses exact minor-unit hourly arithmetic and half-up rounding', () {
      expect(
        nightShiftAllowanceMinor(rateMinorPerHour: 300, minutes: 480),
        2400,
      );
      expect(nightShiftAllowanceMinor(rateMinorPerHour: 1, minutes: 30), 1);
      expect(nightShiftAllowanceMinor(rateMinorPerHour: 1, minutes: 29), 0);
    });

    test('rejects negative rates, minutes, and signed 64-bit overflow', () {
      expect(
        nightShiftAllowanceMinor(rateMinorPerHour: -1, minutes: 60),
        isNull,
      );
      expect(
        nightShiftAllowanceMinor(rateMinorPerHour: 1, minutes: -1),
        isNull,
      );
      expect(
        nightShiftAllowanceMinor(
          rateMinorPerHour: 0x7fffffffffffffff,
          minutes: 61,
        ),
        isNull,
      );
    });
  });

  group('unjustified absence deductions', () {
    test(
      'creates a currency-safe attendance-linked deduction with half-up rounding',
      () {
        final line = calculateAbsenceDeduction(
          absenceDays: 1,
          unitsInPayrollPeriod: 3,
          baseSalaryMinor: 100,
          currency: 'USD',
          attendancePeriodId: 'attendance-period-id',
        );
        expect(line?.amountMinor, 33);
        expect(line?.kind, PayrollLineKind.deduction);
        expect(line?.code, 'absence_deduction');
        expect(line?.sourceKind, 'attendance');
        expect(line?.sourceId, 'attendance-period-id');
      },
    );

    test('rejects invalid units and returns no line for zero absence', () {
      expect(
        calculateAbsenceDeduction(
          absenceDays: 0,
          unitsInPayrollPeriod: 20,
          baseSalaryMinor: 100000,
          currency: 'LBP',
          attendancePeriodId: 'attendance-period-id',
        ),
        isNull,
      );
      expect(
        calculateAbsenceDeduction(
          absenceDays: 2,
          unitsInPayrollPeriod: 1,
          baseSalaryMinor: 100000,
          currency: 'LBP',
          attendancePeriodId: 'attendance-period-id',
        ),
        isNull,
      );
    });
  });

  group('lateness deductions', () {
    test('prorates monthly salary over scheduled work minutes', () {
      final line = calculateLatenessDeduction(
        lateMinutes: 1,
        requiredWorkMinutes: 60,
        baseSalaryMinor: 100,
        currency: 'LBP',
        attendancePeriodId: 'attendance-period-id',
      );
      expect(line?.amountMinor, 2);
      expect(line?.code, 'lateness_deduction');
      expect(line?.kind, PayrollLineKind.deduction);
      expect(line?.sourceKind, 'attendance');
      expect(line?.sourceId, 'attendance-period-id');
    });

    test('rejects invalid lateness or schedule units', () {
      expect(
        calculateLatenessDeduction(
          lateMinutes: 0,
          requiredWorkMinutes: 60,
          baseSalaryMinor: 10000,
          currency: 'USD',
          attendancePeriodId: 'attendance-period-id',
        ),
        isNull,
      );
      expect(
        calculateLatenessDeduction(
          lateMinutes: 61,
          requiredWorkMinutes: 60,
          baseSalaryMinor: 10000,
          currency: 'USD',
          attendancePeriodId: 'attendance-period-id',
        ),
        isNull,
      );
    });
  });

  group('early-departure deductions', () {
    test('prorates monthly salary over scheduled work minutes', () {
      final line = calculateEarlyDepartureDeduction(
        earlyMinutes: 1,
        requiredWorkMinutes: 60,
        baseSalaryMinor: 100,
        currency: 'LBP',
        attendancePeriodId: 'attendance-period-id',
      );
      expect(line?.amountMinor, 2);
      expect(line?.code, 'early_departure_deduction');
      expect(line?.kind, PayrollLineKind.deduction);
      expect(line?.sourceKind, 'attendance');
      expect(line?.sourceId, 'attendance-period-id');
    });

    test('rejects early minutes above valid scheduled units', () {
      expect(
        calculateEarlyDepartureDeduction(
          earlyMinutes: 61,
          requiredWorkMinutes: 60,
          baseSalaryMinor: 10000,
          currency: 'USD',
          attendancePeriodId: 'attendance-period-id',
        ),
        isNull,
      );
    });
  });

  group('compensation allowance earnings', () {
    final starts = DateTime(2029, 3, 1);
    final ends = DateTime(2029, 3, 15);

    test('monthly amounts follow the exact semimonthly split', () {
      expect(
        compensationAllowanceMinor(
          rateMinor: 10001,
          basis: 'monthly',
          periodFrequency: 'semimonthly',
          startsOn: starts,
          endsOn: ends,
          attendanceTotals: null,
        ),
        5000,
      );
      expect(
        compensationAllowanceMinor(
          rateMinor: 10001,
          basis: 'monthly',
          periodFrequency: 'weekly',
          startsOn: DateTime(2029, 3, 5),
          endsOn: DateTime(2029, 3, 11),
          attendanceTotals: null,
        ),
        isNull,
      );
    });

    test('per-workday and per-hour rates use imported attendance', () {
      final attendance = {
        'daily_full_work_days': 1,
        'daily_partial_work_days': 1,
        'worked_minutes': 90,
      };
      expect(
        compensationAllowanceMinor(
          rateMinor: 500,
          basis: 'per_workday',
          periodFrequency: 'weekly',
          startsOn: DateTime(2029, 3, 5),
          endsOn: DateTime(2029, 3, 11),
          attendanceTotals: attendance,
        ),
        1000,
      );
      expect(
        compensationAllowanceMinor(
          rateMinor: 300,
          basis: 'per_worked_hour',
          periodFrequency: 'weekly',
          startsOn: DateTime(2029, 3, 5),
          endsOn: DateTime(2029, 3, 11),
          attendanceTotals: attendance,
        ),
        450,
      );
    });

    test('blocks attendance bases without complete summary inputs', () {
      expect(
        compensationAllowanceMinor(
          rateMinor: 500,
          basis: 'per_workday',
          periodFrequency: 'weekly',
          startsOn: DateTime(2029, 3, 5),
          endsOn: DateTime(2029, 3, 11),
          attendanceTotals: null,
        ),
        isNull,
      );
      expect(
        compensationAllowanceMinor(
          rateMinor: 500,
          basis: 'unknown',
          periodFrequency: 'weekly',
          startsOn: DateTime(2029, 3, 5),
          endsOn: DateTime(2029, 3, 11),
          attendanceTotals: const {},
        ),
        isNull,
      );
    });

    test('rejects a per-workday total beyond signed int64', () {
      const maxInt64 = 0x7fffffffffffffff;
      expect(
        compensationAllowanceMinor(
          rateMinor: 1,
          basis: 'per_workday',
          periodFrequency: 'weekly',
          startsOn: DateTime(2029, 3, 5),
          endsOn: DateTime(2029, 3, 11),
          attendanceTotals: {
            'daily_full_work_days': maxInt64,
            'daily_partial_work_days': 1,
          },
        ),
        isNull,
      );
    });
  });
}



