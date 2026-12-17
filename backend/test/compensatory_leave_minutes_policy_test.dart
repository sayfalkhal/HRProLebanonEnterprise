import 'dart:io';

import 'package:test/test.dart';

import '../lib/src/application/leave_balance_configuration.dart';
import '../lib/src/application/leave_consumption_calculator.dart';

Map<String, dynamic> _configuration({
  String amount = '480',
  String unit = 'minutes',
  Map<String, dynamic>? negativeBalance,
}) => {
  'schema_version': 1,
  'consumes_balance': true,
  'rules': [
    {
      'rule_id': '11111111-1111-4111-8111-111111111111',
      'priority': 1,
      'selector': {'kind': 'company'},
      'amount_per_period': amount,
      'unit': unit,
      'eligible_service_states': ['in_service'],
      'cadence': {'kind': 'monthly'},
      'basis': {
        'kind': 'scheduled_work_day',
        'holiday_treatment': 'exclude_company_holidays',
      },
      'proration': 'none',
      'rounding': {'mode': 'down', 'scale': 0},
      'carryover': {'mode': 'none', 'reset_anchor': 'calendar_year'},
      'expiry': {'mode': 'none'},
      'balance_cap': {'mode': 'unlimited'},
      'negative_balance': negativeBalance ?? {'mode': 'forbidden'},
    },
  ],
};

void main() {
  group('T056 minute policy and consumption (NOT RUN)', () {
    test('approval path uses exact request minutes and retains open-period guards', () {
      final engine = File('lib/src/data/employee_leave_balance_engine.dart')
          .readAsStringSync();
      final preview = engine.substring(
        engine.indexOf('previewCompensatoryMinutesWithinTransaction'),
        engine.indexOf('validateCompensatoryApprovalWithinTransaction'),
      );
      final approval = engine.substring(
        engine.indexOf('validateCompensatoryApprovalWithinTransaction'),
        engine.indexOf('String _consumptionDecimal'),
      );

      expect(preview, contains("'unit': 'minutes'"));
      expect(preview, contains("'quantity': requestedMinutes.toString()"));
      expect(preview, isNot(contains('_consumptionScheduledMinutes')));
      expect(approval, contains('lockAttendanceCompany(tx, company)'));
      expect(approval, contains("scoped.single[1] != 'active'"));
      expect(approval, contains('attendance_period_is_open'));
    });

    test('accepts minute rules only when the caller identifies compensatory leave', () {
      final rules = LeaveBalanceRule.parse(
        _configuration(),
        allowMinutes: true,
      );

      expect(rules.single.unit, 'minutes');
      expect(rules.single.amount, '480');
      expect(
        () => LeaveBalanceRule.parse(_configuration()),
        throwsA(isA<LeaveBalanceConfiguration>()),
      );
    });

    test('rejects fractional minutes and any negative-balance policy', () {
      expect(
        () => LeaveBalanceRule.parse(
          _configuration(amount: '60.5'),
          allowMinutes: true,
        ),
        throwsA(isA<LeaveBalanceConfiguration>()),
      );
      expect(
        () => LeaveBalanceRule.parse(
          _configuration(
            negativeBalance: {'mode': 'capped', 'maximum_debt': '1'},
          ),
          allowMinutes: true,
        ),
        throwsA(isA<LeaveBalanceConfiguration>()),
      );
    });

    test('adds exact whole minutes without converting to hours or days', () {
      final result = calculateLeaveConsumption(
        const [
          LeaveConsumptionDayFact(
            date: '2026-01-01',
            quantityMicros: 480000000,
            unitCode: 'minutes',
          ),
          LeaveConsumptionDayFact(
            date: '2026-01-02',
            quantityMicros: 0,
            unitCode: 'minutes',
          ),
        ],
        const LeaveConsumptionPolicy(
          unitCode: 'minutes',
          consumesBalance: true,
        ),
        requestStartDate: '2026-01-01',
        requestEndDate: '2026-01-02',
      );

      expect(result.unitCode, 'minutes');
      expect(result.decimalQuantity, '480');
    });

    test('rejects fractional minute facts and unit mismatches', () {
      expect(
        () => calculateLeaveConsumption(
          const [
            LeaveConsumptionDayFact(
              date: '2026-01-01',
              quantityMicros: 500000,
              unitCode: 'minutes',
            ),
          ],
          const LeaveConsumptionPolicy(
            unitCode: 'minutes',
            consumesBalance: true,
          ),
          requestStartDate: '2026-01-01',
          requestEndDate: '2026-01-01',
        ),
        throwsArgumentError,
      );
      expect(
        () => calculateLeaveConsumption(
          const [
            LeaveConsumptionDayFact(
              date: '2026-01-01',
              quantityMicros: 1000000,
              unitCode: 'hours',
            ),
          ],
          const LeaveConsumptionPolicy(
            unitCode: 'minutes',
            consumesBalance: true,
          ),
          requestStartDate: '2026-01-01',
          requestEndDate: '2026-01-01',
        ),
        throwsArgumentError,
      );
    });
  });
}

