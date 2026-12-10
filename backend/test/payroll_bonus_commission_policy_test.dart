import 'package:hrpro_backend/src/application/payroll_bonus_commission_policy.dart';
import 'package:test/test.dart';

PayrollBonusCommissionEntry entry({
  PayrollBonusCommissionKind kind = PayrollBonusCommissionKind.bonus,
  String companyId = 'company-a',
  String runId = 'run-a',
  String employeeId = 'employee-a',
  String sourceReference = 'source-a',
  String currency = 'USD',
  BigInt? amountMinor,
  PayrollBonusCommissionApprovalStatus approvalStatus =
      PayrollBonusCommissionApprovalStatus.approved,
  String? approvalReference = 'approval-a',
}) =>
    PayrollBonusCommissionEntry(
      kind: kind,
      companyId: companyId,
      runId: runId,
      employeeId: employeeId,
      sourceReference: sourceReference,
      currency: currency,
      amountMinor: amountMinor ?? BigInt.from(100),
      approvalStatus: approvalStatus,
      approvalReference: approvalReference,
    );

Set<PayrollBonusCommissionPolicyFailure> validate(
  List<PayrollBonusCommissionEntry> entries, {
  Set<String> existingIdentityKeys = const {},
  String runStatus = 'attendance_import',
  bool canManageEmployee = true,
  bool canReadSensitive = true,
}) =>
    PayrollBonusCommissionPolicy.validateImport(
      entries: entries,
      existingIdentityKeys: existingIdentityKeys,
      runStatus: runStatus,
      canManageEmployee: canManageEmployee,
      canReadSensitive: canReadSensitive,
    );

void main() {
  group('PayrollBonusCommissionPolicy.validateImport', () {
    test('accepts a valid single-currency entry with existing permissions', () {
      expect(validate([entry()]), isEmpty);
    });

    test('preserves both existing payroll permissions', () {
      expect(
        validate([entry()], canManageEmployee: false),
        contains(PayrollBonusCommissionPolicyFailure.missingManagePermission),
      );
      expect(
        validate([entry()], canReadSensitive: false),
        contains(
          PayrollBonusCommissionPolicyFailure.missingSensitiveReadPermission,
        ),
      );
      expect(
        validate(
          [entry()],
          canManageEmployee: false,
          canReadSensitive: false,
        ),
        containsAll({
          PayrollBonusCommissionPolicyFailure.missingManagePermission,
          PayrollBonusCommissionPolicyFailure.missingSensitiveReadPermission,
        }),
      );
    });

    test('allows imports only during the editable attendance-import stage', () {
      expect(
        validate([entry()], runStatus: 'calculation'),
        contains(PayrollBonusCommissionPolicyFailure.runNotEditable),
      );
      expect(
        validate([entry()], runStatus: 'locked'),
        contains(PayrollBonusCommissionPolicyFailure.runNotEditable),
      );
    });

    test('rejects empty and oversized import batches', () {
      expect(
        validate(const []),
        contains(PayrollBonusCommissionPolicyFailure.emptyBatch),
      );
      final oversized = [
        for (var index = 0; index < 501; index++)
          entry(sourceReference: 'source-$index'),
      ];
      expect(
        validate(oversized),
        contains(PayrollBonusCommissionPolicyFailure.tooManyEntries),
      );
    });

    test('rejects empty scope values and mixed company or run batches', () {
      expect(
        validate([entry(companyId: ' ')]),
        contains(PayrollBonusCommissionPolicyFailure.invalidScope),
      );
      expect(
        validate([entry(runId: '')]),
        contains(PayrollBonusCommissionPolicyFailure.invalidScope),
      );
      expect(
        validate([entry(employeeId: '')]),
        contains(PayrollBonusCommissionPolicyFailure.invalidScope),
      );
      expect(
        validate([entry(), entry(companyId: 'company-b')]),
        contains(PayrollBonusCommissionPolicyFailure.mixedScope),
      );
      expect(
        validate([entry(), entry(runId: 'run-b')]),
        contains(PayrollBonusCommissionPolicyFailure.mixedScope),
      );
    });

    test('requires a stable non-empty source reference', () {
      for (final reference in ['', '  ', 'source\nreference']) {
        expect(
          validate([entry(sourceReference: reference)]),
          contains(PayrollBonusCommissionPolicyFailure.invalidSourceReference),
          reason: 'source reference: $reference',
        );
      }
    });

    test('rejects malformed currency codes without converting currencies', () {
      for (final currency in ['usd', 'US', 'USDD']) {
        expect(
          validate([entry(currency: currency)]),
          contains(PayrollBonusCommissionPolicyFailure.invalidCurrency),
          reason: 'currency: $currency',
        );
      }
      expect(validate([entry(currency: 'USD')]), isEmpty);
      expect(validate([entry(currency: 'LBP')]), isEmpty);
    });

    test('accepts positive amounts through the signed 64-bit boundary', () {
      expect(
        validate([
          entry(amountMinor: PayrollBonusCommissionPolicy.maxAmountMinor),
        ]),
        isEmpty,
      );
      expect(
        validate([
          entry(
            amountMinor: PayrollBonusCommissionPolicy.maxAmountMinor +
                BigInt.one,
          ),
        ]),
        contains(PayrollBonusCommissionPolicyFailure.invalidAmount),
      );
      for (final amount in [BigInt.zero, -BigInt.one]) {
        expect(
          validate([entry(amountMinor: amount)]),
          contains(PayrollBonusCommissionPolicyFailure.invalidAmount),
          reason: 'amount: $amount',
        );
      }
    });

    test('rejects repeated source identities within or across imports', () {
      final candidate = entry();
      final key = PayrollBonusCommissionPolicy.identityKey(candidate)!;
      expect(
        validate([candidate, candidate]),
        contains(PayrollBonusCommissionPolicyFailure.duplicateSourceReference),
      );
      expect(
        validate([candidate], existingIdentityKeys: {key}),
        contains(PayrollBonusCommissionPolicyFailure.duplicateSourceReference),
      );
    });

    test('does not treat a currency change as a new source event', () {
      final usd = entry(currency: 'USD');
      final lbp = entry(currency: 'LBP');
      expect(
        PayrollBonusCommissionPolicy.identityKey(usd),
        PayrollBonusCommissionPolicy.identityKey(lbp),
      );
      expect(
        validate([usd, lbp]),
        contains(PayrollBonusCommissionPolicyFailure.duplicateSourceReference),
      );
    });

    test('encodes source identity parts without separator collisions', () {
      final first = entry(
        employeeId: 'employee-a|source-b',
        sourceReference: 'source-c',
      );
      final second = entry(
        employeeId: 'employee-a',
        sourceReference: 'source-b|source-c',
      );

      expect(
        PayrollBonusCommissionPolicy.identityKey(first),
        isNot(PayrollBonusCommissionPolicy.identityKey(second)),
      );
    });

    test('scopes source identities to company, run, employee and kind', () {
      final original = entry();
      final key = PayrollBonusCommissionPolicy.identityKey(original);
      expect(
        PayrollBonusCommissionPolicy.identityKey(
          entry(companyId: 'company-b'),
        ),
        isNot(key),
      );
      expect(
        PayrollBonusCommissionPolicy.identityKey(entry(runId: 'run-b')),
        isNot(key),
      );
      expect(
        PayrollBonusCommissionPolicy.identityKey(
          entry(employeeId: 'employee-b'),
        ),
        isNot(key),
      );
      expect(
        PayrollBonusCommissionPolicy.identityKey(
          entry(kind: PayrollBonusCommissionKind.commission),
        ),
        isNot(key),
      );
    });
  });

  group('approval and disbursement gates', () {
    test('pending and rejected entries cannot enter payroll or be disbursed', () {
      for (final status in [
        PayrollBonusCommissionApprovalStatus.pending,
        PayrollBonusCommissionApprovalStatus.rejected,
      ]) {
        final candidate = entry(approvalStatus: status);
        expect(PayrollBonusCommissionPolicy.canUseInPayroll(candidate), isFalse);
        expect(
          PayrollBonusCommissionPolicy.canDisburse(
            entry: candidate,
            runStatus: 'locked',
            canManageEmployee: true,
            canReadSensitive: true,
          ),
          isFalse,
        );
      }
    });

    test('approval requires an explicit approval reference', () {
      final candidate = entry(approvalReference: ' ');
      expect(PayrollBonusCommissionPolicy.canUseInPayroll(candidate), isFalse);
      expect(
        PayrollBonusCommissionPolicy.canDisburse(
          entry: candidate,
          runStatus: 'locked',
          canManageEmployee: true,
          canReadSensitive: true,
        ),
        isFalse,
      );
    });

    test('rejects invalid amount, currency or scope before payroll use', () {
      for (final candidate in [
        entry(amountMinor: BigInt.zero),
        entry(
          amountMinor: PayrollBonusCommissionPolicy.maxAmountMinor +
              BigInt.one,
        ),
        entry(currency: 'usd'),
        entry(companyId: ''),
        entry(runId: ''),
        entry(employeeId: ''),
      ]) {
        expect(PayrollBonusCommissionPolicy.canUseInPayroll(candidate), isFalse);
        expect(
          PayrollBonusCommissionPolicy.canDisburse(
            entry: candidate,
            runStatus: 'locked',
            canManageEmployee: true,
            canReadSensitive: true,
          ),
          isFalse,
        );
      }
    });

    test('approved entries are disbursable only for a locked run and with permissions', () {
      final candidate = entry();
      expect(PayrollBonusCommissionPolicy.canUseInPayroll(candidate), isTrue);
      expect(
        PayrollBonusCommissionPolicy.canDisburse(
          entry: candidate,
          runStatus: 'attendance_import',
          canManageEmployee: true,
          canReadSensitive: true,
        ),
        isFalse,
      );
      expect(
        PayrollBonusCommissionPolicy.canDisburse(
          entry: candidate,
          runStatus: 'locked',
          canManageEmployee: false,
          canReadSensitive: true,
        ),
        isFalse,
      );
      expect(
        PayrollBonusCommissionPolicy.canDisburse(
          entry: candidate,
          runStatus: 'locked',
          canManageEmployee: true,
          canReadSensitive: true,
        ),
        isTrue,
      );
    });
  });

  group('currency grouping', () {
    test('keeps USD and LBP entries separate without summing or converting', () {
      final usd = entry(currency: 'USD', amountMinor: BigInt.from(100));
      final lbp = entry(
        kind: PayrollBonusCommissionKind.commission,
        sourceReference: 'source-b',
        currency: 'LBP',
        amountMinor: BigInt.from(900000),
      );

      final groups = PayrollBonusCommissionPolicy.groupByCurrency([usd, lbp]);

      expect(groups.keys, containsAll({'USD', 'LBP'}));
      expect(groups['USD'], [usd]);
      expect(groups['LBP'], [lbp]);
      expect(groups.length, 2);
    });
  });
}
