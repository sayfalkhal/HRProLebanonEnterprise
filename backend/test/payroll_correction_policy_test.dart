import 'dart:io';

import 'package:hrpro_backend/src/application/payroll_correction_policy.dart';
import 'package:test/test.dart';

String _compact(String source) => source.replaceAll(RegExp(r'\s+'), ' ');

String _sourceSection(String source, String start, String end) {
  final startAt = source.indexOf(start);
  final endAt = source.indexOf(end, startAt + start.length);
  if (startAt < 0 || endAt < 0) {
    fail('Missing source section: $start .. $end');
  }
  return _compact(source.substring(startAt, endAt));
}

void main() {
  group('Payroll correction request policy', () {
    test('accepts a reason at the documented length boundary on a locked run', () {
      expect(
        PayrollCorrectionPolicy.validateRequest(
          originalRunStatus: 'locked',
          reason: List.filled(PayrollCorrectionPolicy.maxReasonLength, 'r').join(),
          hasActiveCorrection: false,
        ),
        isNull,
      );
    });

    test('rejects blank or overlong reasons', () {
      expect(
        PayrollCorrectionPolicy.validateRequest(
          originalRunStatus: 'locked',
          reason: '  \n ',
          hasActiveCorrection: false,
        ),
        PayrollCorrectionRejection.emptyReason,
      );
      expect(
        PayrollCorrectionPolicy.validateRequest(
          originalRunStatus: 'locked',
          reason: List.filled(PayrollCorrectionPolicy.maxReasonLength + 1, 'r')
              .join(),
          hasActiveCorrection: false,
        ),
        PayrollCorrectionRejection.reasonTooLong,
      );
    });

    test('rejects changes to draft, paid, and accounting-exported runs', () {
      for (final status in ['draft', 'paid', 'accounting_exported']) {
        expect(
          PayrollCorrectionPolicy.validateRequest(
            originalRunStatus: status,
            reason: 'approved payroll difference',
            hasActiveCorrection: false,
          ),
          PayrollCorrectionRejection.originalRunNotLocked,
        );
      }
    });

    test('prevents a duplicate while a correction is pending or approved', () {
      // The transaction summarizes either pending or approved records as active.
      expect(
        PayrollCorrectionPolicy.validateRequest(
          originalRunStatus: 'locked',
          reason: 'approved payroll difference',
          hasActiveCorrection: true,
        ),
        PayrollCorrectionRejection.activeCorrectionExists,
      );
    });
  });

  group('Payroll correction approval policy', () {
    PayrollCorrectionRejection? decision({
      String requesterId = 'requester',
      String actorId = 'approver',
      String choice = 'approved',
      String correctionStatus = 'pending',
      String runStatus = 'locked',
      bool linked = true,
    }) => PayrollCorrectionPolicy.validateDecision(
      requesterId: requesterId,
      actorId: actorId,
      decision: choice,
      correctionStatus: correctionStatus,
      originalRunStatus: runStatus,
      hasOriginalRunLink: linked,
    );

    test('accepts a separate approver deciding a linked pending correction', () {
      expect(decision(), isNull);
      expect(decision(choice: 'rejected'), isNull);
    });

    test('rejects unsupported decisions, repeated decisions, and self-approval', () {
      expect(decision(choice: 'pending'), PayrollCorrectionRejection.invalidDecision);
      expect(
        decision(correctionStatus: 'approved'),
        PayrollCorrectionRejection.correctionNotPending,
      );
      expect(
        decision(requesterId: 'same-user', actorId: 'same-user'),
        PayrollCorrectionRejection.selfApproval,
      );
    });

    test('requires the original run to remain locked and explicitly linked', () {
      expect(
        decision(runStatus: 'paid'),
        PayrollCorrectionRejection.originalRunNotLocked,
      );
      expect(
        decision(linked: false),
        PayrollCorrectionRejection.missingOriginalRunLink,
      );
    });

    test('requires approval and a distinct corrective run linked to its source', () {
      expect(
        PayrollCorrectionPolicy.validateCorrectiveRun(
          originalRunId: 'source-run',
          correctiveRunCorrectsRunId: 'source-run',
          approvalRecorded: false,
        ),
        PayrollCorrectionRejection.approvalRequired,
      );
      expect(
        PayrollCorrectionPolicy.validateCorrectiveRun(
          originalRunId: 'source-run',
          correctiveRunCorrectsRunId: 'different-run',
          approvalRecorded: true,
        ),
        PayrollCorrectionRejection.missingOriginalRunLink,
      );
      expect(
        PayrollCorrectionPolicy.validateCorrectiveRun(
          originalRunId: 'source-run',
          correctiveRunCorrectsRunId: 'source-run',
          approvalRecorded: true,
        ),
        isNull,
      );
    });
  });

  group('Original payroll payment and correction settlement', () {
    test('keeps original payment blocked while a correction is active', () {
      expect(
        PayrollCorrectionPolicy.canRecordPayment(
          runStatus: 'locked',
          hasActiveCorrection: false,
        ),
        isTrue,
      );
      expect(
        PayrollCorrectionPolicy.canRecordPayment(
          runStatus: 'locked',
          hasActiveCorrection: true,
        ),
        isFalse,
      );
      expect(
        PayrollCorrectionPolicy.canRecordPayment(
          runStatus: 'paid',
          hasActiveCorrection: false,
        ),
        isFalse,
      );
    });

    test('requires approval and blocks a second settlement except an exact replay', () {
      expect(
        PayrollCorrectionPolicy.validateSettlement(
          approvalRecorded: false,
          settlementAlreadyExists: false,
          idempotentReplay: false,
        ),
        PayrollCorrectionRejection.approvalRequired,
      );
      expect(
        PayrollCorrectionPolicy.validateSettlement(
          approvalRecorded: true,
          settlementAlreadyExists: true,
          idempotentReplay: false,
        ),
        PayrollCorrectionRejection.duplicateSettlement,
      );
      expect(
        PayrollCorrectionPolicy.validateSettlement(
          approvalRecorded: true,
          settlementAlreadyExists: true,
          idempotentReplay: true,
        ),
        isNull,
      );
      expect(
        PayrollCorrectionPolicy.validateSettlement(
          approvalRecorded: true,
          settlementAlreadyExists: false,
          idempotentReplay: true,
        ),
        PayrollCorrectionRejection.settlementReplayMissing,
      );
    });
  });

  group('Payroll correction persistence source contracts', () {
    final source = _compact(
      File('lib/src/data/payroll_runs.dart').readAsStringSync(),
    );
    final request = _sourceSection(
      source,
      'Future<Map<String, dynamic>> requestCorrection({',
      'Future<Map<String, dynamic>> decideCorrection({',
    );
    final decision = _sourceSection(
      source,
      'Future<Map<String, dynamic>> decideCorrection({',
      'Future<Map<String, dynamic>> recordPayment({',
    );

    test('locks and audits correction requests without updating the original run', () {
      expect(request, contains('FOR UPDATE'));
      expect(request, contains("source.single[0] != 'locked'"));
      expect(request, contains('INSERT INTO hr.payroll_run_correction'));
      expect(request, contains("'payroll.correction_requested'"));
      expect(request, contains("_audit(tx, actor, company, 'payroll.correction_requested'"));
      expect(request, isNot(contains('UPDATE hr.payroll_run SET')));
    });

    test('approves into a linked corrective run and appends an audit event', () {
      expect(decision, contains('FOR UPDATE OF c,r'));
      expect(decision, contains("request.single[2] != 'locked'"));
      expect(decision, contains('INSERT INTO hr.payroll_run('));
      expect(decision, contains('corrects_run_id'));
      expect(decision, contains('UPDATE hr.payroll_run_correction'));
      expect(decision, contains("_audit(tx, actor, company, 'payroll.correction_\$decision'"));
      expect(decision, isNot(contains('UPDATE hr.payroll_run SET')));
    });
  });

  group('Payroll correction currency totals', () {
    test('rejects an empty correction amount set', () {
      expect(PayrollCorrectionAmounts.aggregateByCurrency([]), isNull);
    });

    test('sums deltas independently by currency without conversion', () {
      expect(
        PayrollCorrectionAmounts.aggregateByCurrency([
          const PayrollCorrectionAmount(currency: 'USD', amountMinor: 1250),
          const PayrollCorrectionAmount(currency: 'USD', amountMinor: -250),
          const PayrollCorrectionAmount(currency: 'LBP', amountMinor: 90000),
        ]),
        {'USD': 1000, 'LBP': 90000},
      );
    });

    test('rejects malformed currency codes instead of merging them', () {
      for (final currency in ['usd', 'US', 'USDT', ' USD']) {
        expect(
          PayrollCorrectionAmounts.aggregateByCurrency([
            PayrollCorrectionAmount(currency: currency, amountMinor: 1),
          ]),
          isNull,
        );
      }
    });

    test('accepts signed int64 bounds and rejects overflow in either direction', () {
      const maxInt = 0x7fffffffffffffff;
      const minInt = -0x8000000000000000;
      expect(
        PayrollCorrectionAmounts.aggregateByCurrency([
          const PayrollCorrectionAmount(currency: 'USD', amountMinor: maxInt),
        ]),
        {'USD': maxInt},
      );
      expect(
        PayrollCorrectionAmounts.aggregateByCurrency([
          const PayrollCorrectionAmount(currency: 'USD', amountMinor: minInt),
        ]),
        {'USD': minInt},
      );
      expect(
        PayrollCorrectionAmounts.aggregateByCurrency([
          const PayrollCorrectionAmount(currency: 'USD', amountMinor: maxInt),
          const PayrollCorrectionAmount(currency: 'USD', amountMinor: 1),
        ]),
        isNull,
      );
      expect(
        PayrollCorrectionAmounts.aggregateByCurrency([
          const PayrollCorrectionAmount(currency: 'USD', amountMinor: minInt),
          const PayrollCorrectionAmount(currency: 'USD', amountMinor: -1),
        ]),
        isNull,
      );
    });
  });
}
