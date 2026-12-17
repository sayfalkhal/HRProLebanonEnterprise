import 'dart:io';

import 'package:test/test.dart';

void main() {
  final migration = File('db/migrations/181_payroll_loan_collection_evidence.sql')
      .readAsStringSync();

  group('T076 payroll loan collection schema source contract (NOT RUN)', () {
    test('stable immutable installment identity is tenant and loan scoped', () {
      expect(migration, contains('CREATE TABLE hr.employee_loan_installment'));
      expect(migration, contains('UNIQUE(company_id,employee_id,loan_id,installment_no)'));
      final installment = migration.substring(
        migration.indexOf('CREATE TABLE hr.employee_loan_installment'),
        migration.indexOf('ALTER TABLE hr.employee_loan_installment ENABLE ROW LEVEL SECURITY'),
      );
      expect(installment, isNot(contains('branch_id')));
      expect(migration, contains('branch_id uuid,'));
      expect(migration, contains('amount_minor bigint NOT NULL CHECK (amount_minor > 0)'));
      expect(migration, contains('CREATE TRIGGER employee_loan_installment_immutable'));
      expect(migration, contains('CREATE TRIGGER employee_loan_installment_validate'));
      expect(migration, contains('loan_status IS DISTINCT FROM \'approved\''));
    });

    test('legacy aggregate payroll lines cannot prove installment settlement', () {
      expect(migration, contains('ADD COLUMN loan_installment_id uuid'));
      expect(migration, contains("loan_installment_id IS NULL OR source_kind IN ('loan','advance')"));
      expect(migration, contains("source_kind IN ('loan','advance')"));
      expect(migration, contains("line_source_kind NOT IN ('loan','advance')"));
      expect(migration, contains('stable installment-specific payroll line'));
      expect(migration, contains('UNIQUE INDEX payroll_run_line_installment_unique'));
    });

    test('evidence matches immutable line, full installment and same-run payment', () {
      expect(migration, contains('CREATE TABLE hr.payroll_loan_collection_evidence'));
      expect(migration, contains('evidence_reference_sha256 bytea NOT NULL'));
      expect(migration, contains('line_amount IS DISTINCT FROM NEW.amount_minor'));
      expect(migration, contains('installment_amount IS DISTINCT FROM NEW.amount_minor'));
      expect(migration, contains('FOREIGN KEY(company_id,run_id,payment_id)'));
      expect(migration, contains('payment_currency IS DISTINCT FROM NEW.currency'));
      expect(migration, contains('line_branch IS DISTINCT FROM NEW.branch_id'));
      expect(migration, contains('hr.can_access_branch(company_id,branch_id,\'employee.manage\')'));
      expect(migration, contains('branch_id IS NULL AND hr.can_access(company_id,\'employee.manage\')'));
    });

    test('approval separates duties and collection is unique until audited reversal', () {
      expect(migration, contains('payroll.loan_collection_approve'));
      expect(migration, contains('evidence_recorder IS NOT DISTINCT FROM NEW.approver_id'));
      expect(migration, contains('hr.can_access_branch(e.company_id,e.branch_id,\'payroll.loan_collection_approve\')'));
      expect(migration, contains('CREATE TABLE hr.payroll_loan_collection_settlement'));
      expect(migration, contains('PRIMARY KEY(company_id,loan_id,installment_id)'));
      expect(migration, contains('CREATE TABLE hr.payroll_loan_collection_reversal'));
      expect(migration, contains('active collection can only be removed with an audited reversal'));
      expect(migration, contains('payroll loan collection history is append-only'));
    });

    test('partial allocations and automatic proportional calculations are absent', () {
      expect(migration, contains('full scheduled installment exactly'));
      expect(migration, isNot(contains('proportional')));
      expect(migration, isNot(contains('partial allocation')));
      expect(migration, isNot(contains('UPDATE hr.employee_loan SET')));
    });
  });
}
