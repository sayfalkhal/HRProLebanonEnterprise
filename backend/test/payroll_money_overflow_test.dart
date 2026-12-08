import 'package:hrpro_backend/src/application/payroll_calculator.dart';
import 'package:test/test.dart';

void main() {
  const maxInt = 0x7fffffffffffffff;

  group('biweekly weekly salary int64 boundaries', () {
    final startsOn = DateTime(2026, 1, 5);
    final endsOn = DateTime(2026, 1, 18);

    test('keeps the largest safe doubled weekly salary', () {
      expect(
        payrollSalaryAmountMinor(
          salaryMinor: maxInt ~/ 2,
          periodFrequency: 'biweekly',
          salaryFrequency: 'weekly',
          startsOn: startsOn,
          endsOn: endsOn,
        ),
        maxInt - 1,
      );
    });

    test('rejects a weekly salary whose biweekly amount exceeds int64', () {
      expect(
        payrollSalaryAmountMinor(
          salaryMinor: (maxInt ~/ 2) + 1,
          periodFrequency: 'biweekly',
          salaryFrequency: 'weekly',
          startsOn: startsOn,
          endsOn: endsOn,
        ),
        isNull,
      );
    });
  });

  group('approved leave deduction int64 boundaries', () {
    const unpaidAnnualLeave = LeavePayPolicy(
      leaveType: 'annual',
      paidBasisPoints: 0,
      unitBasis: LeavePayUnitBasis.scheduledWorkDay,
      unitsPerPayrollPeriod: 1,
    );

    test('accepts a deduction exactly at the int64 maximum', () {
      final line = calculateApprovedLeaveDeduction(
        leaveId: 'synthetic-max-leave',
        leaveType: 'annual',
        status: 'approved',
        unitsInPayrollPeriod: 1,
        baseSalaryMinor: maxInt,
        currency: 'USD',
        policy: unpaidAnnualLeave,
      );

      expect(line, isNotNull);
      expect(line!.amountMinor, maxInt);
    });

    test('rejects a deduction above the int64 maximum', () {
      expect(
        () => calculateApprovedLeaveDeduction(
          leaveId: 'synthetic-overflow-leave',
          leaveType: 'annual',
          status: 'approved',
          unitsInPayrollPeriod: 2,
          baseSalaryMinor: maxInt,
          currency: 'USD',
          policy: unpaidAnnualLeave,
        ),
        throwsRangeError,
      );
    });

    test('preserves ordinary formula and half-up rounding', () {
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

      expect(line, isNotNull);
      expect(line!.amountMinor, 1);
    });
  });
}
