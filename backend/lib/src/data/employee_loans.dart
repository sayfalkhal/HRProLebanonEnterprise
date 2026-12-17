import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import '../security/field_cipher.dart';

final class EmployeeLoans {
  EmployeeLoans(this.pool, this.cipher)
    : operations = IdempotentOperations(pool);

  final Pool<void> pool;
  final FieldCipher cipher;
  final IdempotentOperations operations;

  Future<List<Map<String, dynamic>>> list({
    required String actor,
    required String company,
    required String employee,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    await _requireSensitive(tx, company, employee);
    final rows = await tx.execute(
      Sql.named('''
        SELECT id::text,loan_type,currency,status,version,created_at::text,
          payload_ciphertext
        FROM hr.employee_loan
        WHERE company_id=CAST(@company AS uuid) AND employee_id=CAST(@employee AS uuid)
        ORDER BY created_at DESC LIMIT 200
      '''),
      parameters: {'company': company, 'employee': employee},
    );
    final result = <Map<String, dynamic>>[];
    for (final row in rows) {
      result.add(
        await _publicLoan(
          id: row[0] as String,
          type: row[1] as String,
          currency: row[2] as String,
          status: row[3] as String,
          version: row[4] as int,
          createdAt: row[5] as String,
          encrypted: row[6] as List<int>,
          company: company,
          employee: employee,
        ),
      );
    }
    return result;
  });

  Future<Map<String, dynamic>> request({
    required String actor,
    required String company,
    required String employee,
    required String operation,
    required int employeeVersion,
    required String type,
    required String currency,
    required BigInt principalMinor,
    required int installmentCount,
    required String firstDueOn,
    required String purpose,
  }) {
    if (!{'advance', 'loan'}.contains(type) ||
        !{'LBP', 'USD'}.contains(currency) ||
        principalMinor <= BigInt.zero ||
        principalMinor > BigInt.from(0x7fffffffffffffff) ||
        installmentCount < 1 ||
        installmentCount > 120 ||
        BigInt.from(installmentCount) > principalMinor ||
        !_isDate(firstDueOn) ||
        purpose.runes.length > 500) {
      throw const FormatException('Invalid employee loan request');
    }
    return operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    scopeEmployee: employee,
    scopePermissions: ['employee.manage', 'employee.read_sensitive'],
    canonicalInput: jsonEncode([
      'employee.loan.request',
      employee,
      employeeVersion,
      type,
      currency,
      principalMinor.toString(),
      installmentCount,
      firstDueOn,
      cipher.fingerprint(purpose),
    ]),
    mutate: (tx) async {
      await _requireSensitive(tx, company, employee);
      final employees = await tx.execute(
        Sql.named('''
          SELECT id FROM hr.employee
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@employee AS uuid)
            AND archived_at IS NULL AND status IN ('active','suspended')
            AND version=@version FOR UPDATE
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'version': employeeVersion,
        },
      );
      if (employees.isEmpty) throw const OperationConflict();

      final first = DateTime.parse(firstDueOn);
      final base = principalMinor ~/ BigInt.from(installmentCount);
      final remainder = principalMinor.remainder(BigInt.from(installmentCount));
      final installments = <Map<String, dynamic>>[];
      for (var index = 0; index < installmentCount; index++) {
        final amount =
            base + (BigInt.from(index) < remainder ? BigInt.one : BigInt.zero);
        final installmentId = _uuidV4();
        installments.add({
          'id': installmentId,
          'due_on': _monthDate(first, index),
          'amount_minor': amount.toString(),
          'remaining_minor': amount.toString(),
        });
      }
      final details = {
        'principal_minor': principalMinor.toString(),
        'balance_minor': principalMinor.toString(),
        'installments': installments,
        'payments': <Map<String, dynamic>>[],
        'purpose': purpose,
      };
      final encrypted = await cipher.encrypt(
        details,
        company: company,
        employee: employee,
      );
      final id = _uuidV4();
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.employee_loan(id,company_id,employee_id,loan_type,currency,
            status,payload_ciphertext,created_by)
          VALUES(CAST(@id AS uuid),CAST(@company AS uuid),CAST(@employee AS uuid),
            @type,@currency,'pending',@payload,CAST(@actor AS uuid))
        '''),
        parameters: {
          'id': id,
          'company': company,
          'employee': employee,
          'type': type,
          'currency': currency,
          'payload': encrypted,
          'actor': actor,
        },
      );
      await _history(
        tx,
        actor: actor,
        company: company,
        employee: employee,
        loan: id,
        action: 'requested',
        version: 1,
        details: {'action': 'requested'},
      );
      await _audit(
        tx,
        actor: actor,
        company: company,
        employee: employee,
        action: 'employee.loan_requested',
        changed: 'loan',
      );
      return {
        'id': id,
        'loan_type': type,
        'currency': currency,
        'status': 'pending',
        'version': 1,
        'details': _publicDetails(details),
      };
    },
    );
  }

  Future<Map<String, dynamic>> decide({
    required String actor,
    required String company,
    required String employee,
    required String loan,
    required String operation,
    required int version,
    required String status,
  }) {
    if (!{'approved', 'rejected'}.contains(status)) {
      throw const FormatException('Invalid employee loan status');
    }
    return operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    scopeEmployee: employee,
    scopePermissions: ['employee.manage', 'employee.read_sensitive'],
    canonicalInput: jsonEncode([
      'employee.loan.status',
      employee,
      loan,
      version,
      status,
    ]),
    mutate: (tx) async {
      await _requireSensitive(tx, company, employee);
      final rows = await tx.execute(
        Sql.named('''
          SELECT loan_type,currency,status,version,created_at::text,
            payload_ciphertext,created_by::text
          FROM hr.employee_loan
          WHERE company_id=CAST(@company AS uuid) AND employee_id=CAST(@employee AS uuid)
            AND id=CAST(@loan AS uuid) AND version=@version FOR UPDATE
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'loan': loan,
          'version': version,
        },
      );
      if (rows.isEmpty ||
          rows.single[2] != 'pending' ||
          rows.single[6] == actor) {
        throw const OperationConflict();
      }
      await tx.execute(
        Sql.named('''
          UPDATE hr.employee_loan SET status=@status,version=version+1
          WHERE company_id=CAST(@company AS uuid) AND employee_id=CAST(@employee AS uuid)
            AND id=CAST(@loan AS uuid)
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'loan': loan,
          'status': status,
        },
      );
      if (status == 'approved') {
        final details = await cipher.decrypt(
          rows.single[5] as List<int>,
          company: company,
          employee: employee,
        );
        final installments = details['installments'];
        if (installments is! List || installments.isEmpty) {
          throw const OperationConflict();
        }
        var payloadChanged = false;
        for (var index = 0; index < installments.length; index++) {
          final item = installments[index];
          if (item is! Map<String, dynamic> ||
              item['due_on'] is! String ||
              item['amount_minor'] is! String ||
              !_isDate(item['due_on'])) {
            throw const OperationConflict();
          }
          final amount = BigInt.tryParse(item['amount_minor'] as String);
          if (amount == null ||
              amount <= BigInt.zero ||
              amount > BigInt.from(0x7fffffffffffffff)) {
            throw const OperationConflict();
          }
          var installmentId = item['id'];
          if (installmentId is! String) {
            installmentId = _uuidV4();
            item['id'] = installmentId;
            payloadChanged = true;
          }
          await tx.execute(
            Sql.named('''
              INSERT INTO hr.employee_loan_installment(company_id,employee_id,
                loan_id,id,installment_no,due_on,amount_minor,currency,created_by,
                operation_id)
              VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),
                CAST(@loan AS uuid),CAST(@installment AS uuid),@number,
                CAST(@due_on AS date),@amount,@currency,CAST(@actor AS uuid),
                CAST(@operation AS uuid))
            '''),
            parameters: {
              'company': company,
              'employee': employee,
              'loan': loan,
              'installment': installmentId,
              'number': index + 1,
              'due_on': item['due_on'],
              'amount': amount.toInt(),
              'currency': rows.single[1],
              'actor': actor,
              'operation': operation,
            },
          );
        }
        if (payloadChanged) {
          final encryptedDetails = await cipher.encrypt(
            details,
            company: company,
            employee: employee,
          );
          await tx.execute(
            Sql.named('''
              UPDATE hr.employee_loan SET payload_ciphertext=@payload
              WHERE company_id=CAST(@company AS uuid)
                AND employee_id=CAST(@employee AS uuid)
                AND id=CAST(@loan AS uuid)
            '''),
            parameters: {
              'payload': encryptedDetails,
              'company': company,
              'employee': employee,
              'loan': loan,
            },
          );
        }
      }
      final nextVersion = version + 1;
      await _history(
        tx,
        actor: actor,
        company: company,
        employee: employee,
        loan: loan,
        action: status,
        version: nextVersion,
        details: {'action': status},
      );
      await _audit(
        tx,
        actor: actor,
        company: company,
        employee: employee,
        action: 'employee.loan_status_changed',
        changed: 'status',
      );
      return await _publicLoan(
        id: loan,
        type: rows.single[0] as String,
        currency: rows.single[1] as String,
        status: status,
        version: nextVersion,
        createdAt: rows.single[4] as String,
        encrypted: rows.single[5] as List<int>,
        company: company,
        employee: employee,
      );
    },
    );
  }

  Future<Map<String, dynamic>> recordPayment({
    required String actor,
    required String company,
    required String employee,
    required String loan,
    required String operation,
    required int version,
    required BigInt amountMinor,
    required String paidOn,
    required String method,
    required String reference,
  }) {
    if (amountMinor <= BigInt.zero ||
        !_isDate(paidOn) ||
        !{'cash', 'bank', 'other'}.contains(method) ||
        reference.runes.length > 160) {
      throw const FormatException('Invalid employee loan payment');
    }
    return operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    scopeEmployee: employee,
    scopePermissions: ['employee.manage', 'employee.read_sensitive'],
    canonicalInput: jsonEncode([
      'employee.loan.payment',
      employee,
      loan,
      version,
      amountMinor.toString(),
      paidOn,
      method,
      cipher.fingerprint(reference),
    ]),
    mutate: (tx) async {
      await _requireSensitive(tx, company, employee);
      final rows = await tx.execute(
        Sql.named('''
          SELECT loan_type,currency,status,version,created_at::text,payload_ciphertext
          FROM hr.employee_loan
          WHERE company_id=CAST(@company AS uuid) AND employee_id=CAST(@employee AS uuid)
            AND id=CAST(@loan AS uuid) AND version=@version FOR UPDATE
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'loan': loan,
          'version': version,
        },
      );
      if (rows.isEmpty || rows.single[2] != 'approved') {
        throw const OperationConflict();
      }
      final current = await cipher.decrypt(
        rows.single[5] as List<int>,
        company: company,
        employee: employee,
      );
      _validateLedger(current);
      final balance = BigInt.parse(current['balance_minor'] as String);
      if (amountMinor > balance) throw const OperationConflict();
      var remainingPayment = amountMinor;
      final installments = (current['installments'] as List)
          .map((row) => Map<String, dynamic>.from(row as Map))
          .toList();
      for (final installment in installments) {
        if (remainingPayment == BigInt.zero) break;
        final due = BigInt.parse(installment['remaining_minor'] as String);
        if (remainingPayment < due) throw const OperationConflict();
        installment['remaining_minor'] = '0';
        remainingPayment -= due;
      }
      if (remainingPayment != BigInt.zero) throw const OperationConflict();
      final updatedBalance = balance - amountMinor;
      final payment = {
        'amount_minor': amountMinor.toString(),
        'paid_on': paidOn,
        'method': method,
        'reference': reference,
      };
      current['balance_minor'] = updatedBalance.toString();
      current['installments'] = installments;
      current['payments'] = [...(current['payments'] as List), payment];
      _validateLedger(current);
      final encrypted = await cipher.encrypt(
        current,
        company: company,
        employee: employee,
      );
      final status = updatedBalance == BigInt.zero ? 'paid' : 'approved';
      final nextVersion = version + 1;
      await tx.execute(
        Sql.named('''
          UPDATE hr.employee_loan SET payload_ciphertext=@payload,status=@status,
            version=@next
          WHERE company_id=CAST(@company AS uuid) AND employee_id=CAST(@employee AS uuid)
            AND id=CAST(@loan AS uuid)
        '''),
        parameters: {
          'payload': encrypted,
          'status': status,
          'next': nextVersion,
          'company': company,
          'employee': employee,
          'loan': loan,
        },
      );
      await _history(
        tx,
        actor: actor,
        company: company,
        employee: employee,
        loan: loan,
        action: updatedBalance == BigInt.zero ? 'paid' : 'payment_recorded',
        version: nextVersion,
        details: payment,
      );
      await _audit(
        tx,
        actor: actor,
        company: company,
        employee: employee,
        action: 'employee.loan_payment_recorded',
        changed: 'loan_balance',
      );
      return await _publicLoan(
        id: loan,
        type: rows.single[0] as String,
        currency: rows.single[1] as String,
        status: status,
        version: nextVersion,
        createdAt: rows.single[4] as String,
        encrypted: encrypted,
        company: company,
        employee: employee,
      );
    },
    );
  }

  Future<Map<String, dynamic>> recordPayrollCollectionEvidence({
    required String actor,
    required String company,
    required String employee,
    required String loan,
    required String installment,
    required String run,
    required int lineNumber,
    required String payment,
    required String currency,
    required BigInt amountMinor,
    required String evidenceReference,
    required String operation,
  }) {
    final reference = evidenceReference.trim();
    if (lineNumber <= 0 ||
        amountMinor <= BigInt.zero ||
        amountMinor > BigInt.from(0x7fffffffffffffff) ||
        !{'LBP', 'USD'}.contains(currency) ||
        reference.isEmpty ||
        reference.runes.length > 500) {
      throw const FormatException('Invalid payroll collection evidence');
    }
    final referenceDigest = sha256.convert(utf8.encode(reference));
    final referenceHash = referenceDigest.toString();
    return operations.apply(
      actor: actor,
      company: company,
      operation: operation,
      permission: 'employee.manage',
      scopeEmployee: employee,
      scopePermissions: ['employee.manage', 'employee.read_sensitive'],
      canonicalInput: jsonEncode([
        'payroll.loan_collection.evidence',
        employee,
        loan,
        installment,
        run,
        lineNumber,
        payment,
        currency,
        amountMinor.toString(),
        referenceHash,
      ]),
      mutate: (tx) async {
        await _requireSensitive(tx, company, employee);
        final loanRows = await tx.execute(
          Sql.named('''
            SELECT currency,status FROM hr.employee_loan
            WHERE company_id=CAST(@company AS uuid)
              AND employee_id=CAST(@employee AS uuid)
              AND id=CAST(@loan AS uuid)
            FOR UPDATE
          '''),
          parameters: {
            'company': company,
            'employee': employee,
            'loan': loan,
          },
        );
        if (loanRows.isEmpty ||
            loanRows.single[0] != currency ||
            !{'approved', 'paid'}.contains(loanRows.single[1])) {
          throw const OperationConflict();
        }
        final links = await tx.execute(
          Sql.named('''
            SELECT l.branch_id::text,l.amount_minor::text,l.currency,
              r.status,p.id::text
            FROM hr.payroll_run_line l
            JOIN hr.payroll_run r
              ON r.company_id=l.company_id AND r.id=l.run_id
            JOIN hr.payroll_run_payment p
              ON p.company_id=r.company_id AND p.run_id=r.id
                AND p.id=CAST(@payment AS uuid)
            JOIN hr.employee_loan_installment i
              ON i.company_id=l.company_id AND i.employee_id=l.employee_id
                AND i.loan_id=l.source_id AND i.id=l.loan_installment_id
            WHERE l.company_id=CAST(@company AS uuid)
              AND l.run_id=CAST(@run AS uuid)
              AND l.employee_id=CAST(@employee AS uuid)
              AND l.line_no=@line
              AND l.source_kind IN ('loan','advance')
              AND l.source_id=CAST(@loan AS uuid)
              AND l.loan_installment_id=CAST(@installment AS uuid)
              AND l.kind='deduction'
              AND l.currency=@currency AND l.amount_minor=@amount
              AND i.currency=@currency AND i.amount_minor=@amount
              AND p.currency=@currency
              AND r.status='paid'
            FOR UPDATE OF r,l,p,i
          '''),
          parameters: {
            'company': company,
            'run': run,
            'employee': employee,
            'line': lineNumber,
            'payment': payment,
            'loan': loan,
            'installment': installment,
            'currency': currency,
            'amount': amountMinor.toInt(),
          },
        );
        if (links.isEmpty) throw const OperationConflict();
        await _requirePayrollCollectionBranchAccess(
          tx,
          company,
          employee,
          links.single[0] as String?,
        );
        final id = _uuidV4();
        await tx.execute(
          Sql.named('''
            INSERT INTO hr.payroll_loan_collection_evidence(company_id,id,
              branch_id,employee_id,loan_id,installment_id,run_id,line_no,
              payment_id,currency,amount_minor,evidence_reference_sha256,
              recorded_by,operation_id)
            VALUES(CAST(@company AS uuid),CAST(@id AS uuid),
              CAST(@branch AS uuid),CAST(@employee AS uuid),CAST(@loan AS uuid),
              CAST(@installment AS uuid),CAST(@run AS uuid),@line,
              CAST(@payment AS uuid),@currency,@amount,@reference_hash,
              CAST(@actor AS uuid),CAST(@operation AS uuid))
          '''),
          parameters: {
            'company': company,
            'id': id,
            'branch': links.single[0],
            'employee': employee,
            'loan': loan,
            'installment': installment,
            'run': run,
            'line': lineNumber,
            'payment': payment,
            'currency': currency,
            'amount': amountMinor.toInt(),
            'reference_hash': referenceDigest.bytes,
            'actor': actor,
            'operation': operation,
          },
        );
        return {
          'id': id,
          'status': 'recorded',
          'branch_id': links.single[0],
          'employee_id': employee,
          'loan_id': loan,
          'installment_id': installment,
          'run_id': run,
          'line_no': lineNumber,
          'payment_id': payment,
          'currency': currency,
          'amount_minor': amountMinor.toString(),
        };
      },
    );
  }

  Future<Map<String, dynamic>> approvePayrollCollectionEvidence({
    required String actor,
    required String company,
    required String run,
    required String evidence,
    required String operation,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    canonicalInput: jsonEncode([
      'payroll.loan_collection.approve',
      evidence,
    ]),
    mutate: (tx) async {
      final rows = await tx.execute(
        Sql.named('''
          SELECT employee_id::text,loan_id::text,installment_id::text,
            run_id::text,line_no,payment_id::text,currency,amount_minor::text,
            evidence_reference_sha256,recorded_by::text,branch_id::text,
            recorded_at::text
          FROM hr.payroll_loan_collection_evidence
          WHERE company_id=CAST(@company AS uuid)
            AND id=CAST(@evidence AS uuid)
            AND run_id=CAST(@run AS uuid)
          FOR UPDATE
        '''),
        parameters: {'company': company, 'evidence': evidence, 'run': run},
      );
      if (rows.isEmpty || rows.single[9] == actor) {
        throw const OperationConflict();
      }
      final row = rows.single;
      final employee = row[0] as String;
      await _requirePayrollCollectionBranchAccess(
        tx,
        company,
        employee,
        row[10] as String?,
        requiredPermission: 'payroll.loan_collection_approve',
      );
      final loans = await tx.execute(
        Sql.named('''
          SELECT currency,status,version,payload_ciphertext
          FROM hr.employee_loan
          WHERE company_id=CAST(@company AS uuid)
            AND employee_id=CAST(@employee AS uuid)
            AND id=CAST(@loan AS uuid)
          FOR UPDATE
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'loan': row[1],
        },
      );
      if (loans.isEmpty ||
          loans.single[0] != row[6] ||
          !{'approved', 'paid'}.contains(loans.single[1])) {
        throw const OperationConflict();
      }
      final existing = await tx.execute(
        Sql.named('''
          SELECT 1 FROM hr.payroll_loan_collection_approval
          WHERE company_id=CAST(@company AS uuid)
            AND evidence_id=CAST(@evidence AS uuid)
          UNION ALL
          SELECT 1 FROM hr.payroll_loan_collection_settlement
          WHERE company_id=CAST(@company AS uuid)
            AND (evidence_id=CAST(@evidence AS uuid)
              OR installment_id=CAST(@installment AS uuid)
                AND loan_id=CAST(@loan AS uuid))
          LIMIT 1
        '''),
        parameters: {
          'company': company,
          'evidence': evidence,
          'installment': row[2],
          'loan': row[1],
        },
      );
      if (existing.isNotEmpty) throw const OperationConflict();
      final line = await tx.execute(
        Sql.named('''
          SELECT l.branch_id::text,l.amount_minor::text,l.currency,
            r.status,p.id::text
          FROM hr.payroll_run_line l
          JOIN hr.payroll_run r
            ON r.company_id=l.company_id AND r.id=l.run_id
          JOIN hr.payroll_run_payment p
            ON p.company_id=r.company_id AND p.run_id=r.id
              AND p.id=CAST(@payment AS uuid)
          WHERE l.company_id=CAST(@company AS uuid)
            AND l.run_id=CAST(@run AS uuid)
            AND l.employee_id=CAST(@employee AS uuid)
            AND l.line_no=@line
            AND l.source_kind IN ('loan','advance')
            AND l.source_id=CAST(@loan AS uuid)
            AND l.loan_installment_id=CAST(@installment AS uuid)
            AND l.kind='deduction'
            AND l.currency=@currency AND l.amount_minor=@amount
            AND p.currency=@currency AND r.status='paid'
          FOR UPDATE OF r,l,p
        '''),
        parameters: {
          'company': company,
          'run': row[3],
          'employee': employee,
          'line': row[4],
          'payment': row[5],
          'loan': row[1],
          'installment': row[2],
          'currency': row[6],
          'amount': int.parse(row[7] as String),
        },
      );
      if (line.isEmpty || line.single[0] != row[10]) {
        throw const OperationConflict();
      }
      final details = await cipher.decrypt(
        loans.single[3] as List<int>,
        company: company,
        employee: employee,
      );
      _validateLedger(details);
      final installmentRows = await tx.execute(
        Sql.named('''
          SELECT installment_no,due_on::text,amount_minor::text,currency
          FROM hr.employee_loan_installment
          WHERE company_id=CAST(@company AS uuid)
            AND employee_id=CAST(@employee AS uuid)
            AND loan_id=CAST(@loan AS uuid)
            AND id=CAST(@installment AS uuid)
          FOR UPDATE
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'loan': row[1],
          'installment': row[2],
        },
      );
      if (installmentRows.isEmpty ||
          installmentRows.single[3] != row[6] ||
          installmentRows.single[2] != row[7]) {
        throw const OperationConflict();
      }
      final schedule = (details['installments'] as List)
          .map((item) => Map<String, dynamic>.from(item as Map))
          .toList();
      final number = installmentRows.single[0] as int;
      if (number < 1 || number > schedule.length) {
        throw const OperationConflict();
      }
      final target = schedule[number - 1];
      final amountMinor = BigInt.parse(row[7] as String);
      if (target['due_on'] != installmentRows.single[1] ||
          BigInt.parse(target['amount_minor'] as String) != amountMinor ||
          BigInt.parse(target['remaining_minor'] as String) != amountMinor) {
        throw const OperationConflict();
      }
      final balance = BigInt.parse(details['balance_minor'] as String);
      if (balance < amountMinor) throw const OperationConflict();
      final nextBalance = balance - amountMinor;
      target['remaining_minor'] = '0';
      details['installments'] = schedule;
      details['balance_minor'] = nextBalance.toString();
      final payrollPayment = {
        'id': evidence,
        'evidence_id': evidence,
        'installment_id': row[2],
        'payment_id': row[5],
        'amount_minor': amountMinor.toString(),
        'paid_on': (row[11] as String).substring(0, 10),
        'method': 'payroll',
        'reference': row[8],
        'balance_after_minor': nextBalance.toString(),
      };
      details['payments'] = [...(details['payments'] as List), payrollPayment];
      details['reversals'] ??= <Map<String, dynamic>>[];
      _validateLedger(details);
      final encrypted = await cipher.encrypt(
        details,
        company: company,
        employee: employee,
      );
      final newVersion = (loans.single[2] as int) + 1;
      final loanStatus = nextBalance == BigInt.zero ? 'paid' : 'approved';
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.payroll_loan_collection_approval(company_id,
            evidence_id,approver_id,operation_id)
          VALUES(CAST(@company AS uuid),CAST(@evidence AS uuid),
            CAST(@actor AS uuid),CAST(@operation AS uuid))
        '''),
        parameters: {
          'company': company,
          'evidence': evidence,
          'actor': actor,
          'operation': operation,
        },
      );
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.payroll_loan_collection_settlement(company_id,
            loan_id,employee_id,installment_id,evidence_id,run_id,line_no,
            settled_by,operation_id)
          VALUES(CAST(@company AS uuid),CAST(@loan AS uuid),
            CAST(@employee AS uuid),CAST(@installment AS uuid),
            CAST(@evidence AS uuid),CAST(@run AS uuid),@line,
            CAST(@actor AS uuid),CAST(@operation AS uuid))
        '''),
        parameters: {
          'company': company,
          'loan': row[1],
          'employee': employee,
          'installment': row[2],
          'evidence': evidence,
          'run': row[3],
          'line': row[4],
          'actor': actor,
          'operation': operation,
        },
      );
      await tx.execute(
        Sql.named('''
          UPDATE hr.employee_loan SET payload_ciphertext=@payload,
            status=@status,version=@version
          WHERE company_id=CAST(@company AS uuid)
            AND employee_id=CAST(@employee AS uuid)
            AND id=CAST(@loan AS uuid)
        '''),
        parameters: {
          'payload': encrypted,
          'status': loanStatus,
          'version': newVersion,
          'company': company,
          'employee': employee,
          'loan': row[1],
        },
      );
      await _history(
        tx,
        actor: actor,
        company: company,
        employee: employee,
        loan: row[1] as String,
        action: nextBalance == BigInt.zero ? 'paid' : 'payment_recorded',
        version: newVersion,
        details: payrollPayment,
      );
      await _audit(
        tx,
        actor: actor,
        company: company,
        employee: employee,
        action: 'employee.loan_payroll_collection_approved',
        changed: 'loan_balance',
      );
      return {
        'evidence_id': evidence,
        'installment_id': row[2],
        'loan_id': row[1],
        'amount_minor': amountMinor.toString(),
        'currency': row[6],
        'status': 'settled',
        'balance_minor': nextBalance.toString(),
      };
    },
  );

  Future<Map<String, dynamic>> reversePayrollCollection({
    required String actor,
    required String company,
    required String run,
    required String evidence,
    required String operation,
    required String reason,
  }) {
    final normalizedReason = reason.trim();
    if (normalizedReason.isEmpty || normalizedReason.runes.length > 1000) {
      throw const FormatException('A collection reversal reason is required');
    }
    final reasonDigest = sha256.convert(utf8.encode(normalizedReason));
    final reasonHash = reasonDigest.toString();
    return operations.apply(
      actor: actor,
      company: company,
      operation: operation,
      permission: 'employee.manage',
      canonicalInput: jsonEncode([
        'payroll.loan_collection.reverse',
        evidence,
        reasonHash,
      ]),
      mutate: (tx) async {
        final rows = await tx.execute(
          Sql.named('''
            SELECT e.employee_id::text,e.loan_id::text,e.installment_id::text,
              e.amount_minor::text,e.currency,e.recorded_by::text,
              a.approver_id::text,s.run_id::text,s.line_no,
              i.installment_no,e.operation_id::text,a.operation_id::text,
              e.branch_id::text
            FROM hr.payroll_loan_collection_evidence e
            JOIN hr.payroll_loan_collection_approval a
              ON a.company_id=e.company_id AND a.evidence_id=e.id
            JOIN hr.payroll_loan_collection_settlement s
              ON s.company_id=e.company_id AND s.evidence_id=e.id
            JOIN hr.employee_loan_installment i
              ON i.company_id=e.company_id AND i.employee_id=e.employee_id
                AND i.loan_id=e.loan_id AND i.id=e.installment_id
            WHERE e.company_id=CAST(@company AS uuid)
              AND e.id=CAST(@evidence AS uuid)
              AND e.run_id=CAST(@run AS uuid)
            FOR UPDATE OF e,a,s,i
          '''),
          parameters: {'company': company, 'evidence': evidence, 'run': run},
        );
        if (rows.isEmpty || rows.single[5] == actor || rows.single[6] == actor) {
          throw const OperationConflict();
        }
        final row = rows.single;
        final employee = row[0] as String;
        await _requirePayrollCollectionBranchAccess(
          tx,
          company,
          employee,
          row[12] as String?,
          requiredPermission: 'payroll.loan_collection_approve',
        );
        final loanRows = await tx.execute(
          Sql.named('''
            SELECT status,version,payload_ciphertext
            FROM hr.employee_loan
            WHERE company_id=CAST(@company AS uuid)
              AND employee_id=CAST(@employee AS uuid)
              AND id=CAST(@loan AS uuid)
            FOR UPDATE
          '''),
          parameters: {
            'company': company,
            'employee': employee,
            'loan': row[1],
          },
        );
        if (loanRows.isEmpty ||
            !{'approved', 'paid'}.contains(loanRows.single[0])) {
          throw const OperationConflict();
        }
        final details = await cipher.decrypt(
          loanRows.single[2] as List<int>,
          company: company,
          employee: employee,
        );
        _validateLedger(details);
        final payments = (details['payments'] as List)
            .map((item) => Map<String, dynamic>.from(item as Map))
            .toList();
        if (payments.isEmpty || payments.last['evidence_id'] != evidence) {
          throw const OperationConflict();
        }
        final amount = BigInt.parse(row[3] as String);
        if (BigInt.parse(payments.last['amount_minor'] as String) != amount) {
          throw const OperationConflict();
        }
        final schedule = (details['installments'] as List)
            .map((item) => Map<String, dynamic>.from(item as Map))
            .toList();
        final installmentNumber = row[9] as int;
        if (installmentNumber < 1 || installmentNumber > schedule.length) {
          throw const OperationConflict();
        }
        final installment = schedule[installmentNumber - 1];
        if (BigInt.parse(installment['remaining_minor'] as String) !=
                BigInt.zero ||
            BigInt.parse(installment['amount_minor'] as String) != amount) {
          throw const OperationConflict();
        }
        final balance = BigInt.parse(details['balance_minor'] as String);
        final nextBalance = balance + amount;
        if (nextBalance > BigInt.parse(details['principal_minor'] as String)) {
          throw const OperationConflict();
        }
        installment['remaining_minor'] = amount.toString();
        details['installments'] = schedule;
        details['balance_minor'] = nextBalance.toString();
        final reversal = {
          'evidence_id': evidence,
          'installment_id': row[2],
          'amount_minor': amount.toString(),
          'reason_sha256': reasonHash,
          'reversed_by': actor,
        };
        details['reversals'] = [
          ...(details['reversals'] as List? ?? const <dynamic>[]),
          reversal,
        ];
        _validateLedger(details);
        final encrypted = await cipher.encrypt(
          details,
          company: company,
          employee: employee,
        );
        final nextVersion = (loanRows.single[1] as int) + 1;
        final id = _uuidV4();
        await tx.execute(
          Sql.named('''
            INSERT INTO hr.payroll_loan_collection_reversal(company_id,id,
              loan_id,employee_id,installment_id,evidence_id,reason_sha256,
              reversed_by,operation_id)
            VALUES(CAST(@company AS uuid),CAST(@id AS uuid),
              CAST(@loan AS uuid),CAST(@employee AS uuid),
              CAST(@installment AS uuid),CAST(@evidence AS uuid),@reason_hash,
              CAST(@actor AS uuid),CAST(@operation AS uuid))
          '''),
          parameters: {
            'company': company,
            'id': id,
            'loan': row[1],
            'employee': employee,
            'installment': row[2],
            'evidence': evidence,
            'reason_hash': reasonDigest.bytes,
            'actor': actor,
            'operation': operation,
          },
        );
        await tx.execute(
          Sql.named('''
            DELETE FROM hr.payroll_loan_collection_settlement
            WHERE company_id=CAST(@company AS uuid)
              AND evidence_id=CAST(@evidence AS uuid)
              AND installment_id=CAST(@installment AS uuid)
          '''),
          parameters: {
            'company': company,
            'evidence': evidence,
            'installment': row[2],
          },
        );
        await tx.execute(
          Sql.named('''
            UPDATE hr.employee_loan SET payload_ciphertext=@payload,
              status='approved',version=@version
            WHERE company_id=CAST(@company AS uuid)
              AND employee_id=CAST(@employee AS uuid)
              AND id=CAST(@loan AS uuid)
          '''),
          parameters: {
            'payload': encrypted,
            'version': nextVersion,
            'company': company,
            'employee': employee,
            'loan': row[1],
          },
        );
        await _history(
          tx,
          actor: actor,
          company: company,
          employee: employee,
          loan: row[1] as String,
          action: 'payment_recorded',
          version: nextVersion,
          details: {'action': 'payroll_collection_reversed', ...reversal},
        );
        await _audit(
          tx,
          actor: actor,
          company: company,
          employee: employee,
          action: 'employee.loan_payroll_collection_reversed',
          changed: 'loan_balance',
        );
        return {
          'id': id,
          'evidence_id': evidence,
          'installment_id': row[2],
          'status': 'reversed',
          'balance_minor': nextBalance.toString(),
        };
      },
    );
  }

  Future<List<Map<String, dynamic>>> history({
    required String actor,
    required String company,
    required String employee,
    required String loan,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    await _requireSensitive(tx, company, employee);
    final rows = await tx.execute(
      Sql.named('''
        SELECT action,version,occurred_at::text,payload_ciphertext
        FROM hr.employee_loan_history
        WHERE company_id=CAST(@company AS uuid) AND employee_id=CAST(@employee AS uuid)
          AND loan_id=CAST(@loan AS uuid)
        ORDER BY id DESC LIMIT 200
      '''),
      parameters: {'company': company, 'employee': employee, 'loan': loan},
    );
    final output = <Map<String, dynamic>>[];
    for (final row in rows) {
      output.add({
        'action': row[0],
        'version': row[1],
        'occurred_at': row[2],
        'details': await cipher.decrypt(
          row[3] as List<int>,
          company: company,
          employee: employee,
        ),
      });
    }
    return output;
  });

  Future<Map<String, dynamic>> _publicLoan({
    required String id,
    required String type,
    required String currency,
    required String status,
    required int version,
    required String createdAt,
    required List<int> encrypted,
    required String company,
    required String employee,
  }) async => {
    'id': id,
    'loan_type': type,
    'currency': currency,
    'status': status,
    'version': version,
    'created_at': createdAt,
    'details': _publicDetails(
      await cipher.decrypt(encrypted, company: company, employee: employee),
    ),
  };

  Map<String, dynamic> _publicDetails(Map<String, dynamic> details) => {
    'principal': formatMinor(
      BigInt.parse(details['principal_minor'] as String),
    ),
    'balance': formatMinor(BigInt.parse(details['balance_minor'] as String)),
    'purpose': details['purpose'],
    'installments': [
      for (final row in details['installments'] as List)
        {
          'id': row['id'],
          'installment_no': row['installment_no'],
          'due_on': row['due_on'],
          'amount': formatMinor(BigInt.parse(row['amount_minor'] as String)),
          'remaining': formatMinor(
            BigInt.parse(row['remaining_minor'] as String),
          ),
        },
    ],
    'payments': [
      for (final row in details['payments'] as List)
        {
          'amount': formatMinor(BigInt.parse(row['amount_minor'] as String)),
          'paid_on': row['paid_on'],
          'method': row['method'],
          'reference': row['reference'],
        },
    ],
  };

  static BigInt parseMinor(String amount) {
    final match = RegExp(r'^(\d{1,12})(?:\.(\d{1,2}))?$').firstMatch(amount);
    if (match == null) throw const FormatException('Invalid money amount');
    final whole = BigInt.parse(match.group(1)!);
    final decimals = (match.group(2) ?? '').padRight(2, '0');
    return whole * BigInt.from(100) +
        BigInt.parse(decimals.isEmpty ? '0' : decimals);
  }

  static String formatMinor(BigInt minor) {
    final whole = minor ~/ BigInt.from(100);
    final fraction = (minor % BigInt.from(100)).toString().padLeft(2, '0');
    return '$whole.$fraction';
  }

  void _validateLedger(Map<String, dynamic> details) {
    final principalValue = details['principal_minor'];
    final balanceValue = details['balance_minor'];
    final principal = principalValue is String
        ? BigInt.tryParse(principalValue)
        : null;
    final balance = balanceValue is String
        ? BigInt.tryParse(balanceValue)
        : null;
    final rawInstallments = details['installments'];
    final rawPayments = details['payments'];
    if (principal == null ||
        balance == null ||
        principal <= BigInt.zero ||
        balance.isNegative ||
        balance > principal ||
        rawInstallments is! List ||
        rawInstallments.isEmpty ||
        rawPayments is! List) {
      throw const OperationConflict();
    }

    var scheduledMinor = BigInt.zero;
    var remainingMinor = BigInt.zero;
    for (final raw in rawInstallments) {
      if (raw is! Map<String, dynamic> || !_isDate(raw['due_on'])) {
        throw const OperationConflict();
      }
      final amountValue = raw['amount_minor'];
      final remainingValue = raw['remaining_minor'];
      final amount = amountValue is String
          ? BigInt.tryParse(amountValue)
          : null;
      final remaining = remainingValue is String
          ? BigInt.tryParse(remainingValue)
          : null;
      if (amount == null ||
          remaining == null ||
          amount <= BigInt.zero ||
          remaining.isNegative ||
          remaining > amount) {
        throw const OperationConflict();
      }
      scheduledMinor += amount;
      remainingMinor += remaining;
    }

    var paidMinor = BigInt.zero;
    final reversedEvidence = <String, BigInt>{};
    final rawReversals = details['reversals'] ?? const <dynamic>[];
    if (rawReversals is! List) throw const OperationConflict();
    for (final raw in rawReversals) {
      if (raw is! Map<String, dynamic> ||
          raw['evidence_id'] is! String ||
          raw['amount_minor'] is! String ||
          reversedEvidence.containsKey(raw['evidence_id'] as String)) {
        throw const OperationConflict();
      }
      final amount = BigInt.tryParse(raw['amount_minor'] as String);
      if (amount == null || amount <= BigInt.zero) {
        throw const OperationConflict();
      }
      reversedEvidence[raw['evidence_id'] as String] = amount;
    }
    final matchedReversals = <String>{};
    for (final raw in rawPayments) {
      if (raw is! Map<String, dynamic> || !_isDate(raw['paid_on'])) {
        throw const OperationConflict();
      }
      final amountValue = raw['amount_minor'];
      final amount = amountValue is String
          ? BigInt.tryParse(amountValue)
          : null;
      final method = raw['method'];
      final payrollEvidence = method == 'payroll' ? raw['evidence_id'] : null;
      if (amount == null ||
          amount <= BigInt.zero ||
          !{'cash', 'bank', 'other', 'payroll'}.contains(method) ||
          raw['reference'] is! String ||
          (method == 'payroll' &&
              (payrollEvidence is! String ||
                  raw['installment_id'] is! String ||
                  raw['payment_id'] is! String)) ||
          (method != 'payroll' && payrollEvidence != null)) {
        throw const OperationConflict();
      }
      final reversalAmount = payrollEvidence is String
          ? reversedEvidence[payrollEvidence]
          : null;
      if (reversalAmount != null && reversalAmount != amount) {
        throw const OperationConflict();
      }
      if (reversalAmount != null) matchedReversals.add(payrollEvidence as String);
      if (reversalAmount == null) {
        paidMinor += amount;
      }
    }
    if (matchedReversals.length != reversedEvidence.length) {
      throw const OperationConflict();
    }

    if (scheduledMinor != principal ||
        remainingMinor != balance ||
        paidMinor != principal - balance) {
      throw const OperationConflict();
    }
  }

  bool _isDate(Object? value) {
    if (value is! String ||
        !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) {
      return false;
    }
    final parsed = DateTime.tryParse(value);
    return parsed != null &&
        parsed.year > 0 &&
        parsed.toIso8601String().substring(0, 10) == value;
  }

  String _monthDate(DateTime first, int offset) {
    final monthIndex = first.year * 12 + first.month - 1 + offset;
    final year = monthIndex ~/ 12;
    final month = monthIndex % 12 + 1;
    final day = first.day.clamp(1, DateTime.utc(year, month + 1, 0).day);
    return '${year.toString().padLeft(4, '0')}-'
        '${month.toString().padLeft(2, '0')}-${day.toString().padLeft(2, '0')}';
  }

  Future<void> _actor(Session tx, String actor) async {
    await tx.execute(
      Sql.named("SELECT set_config('hr.actor_id',@actor,true)"),
      parameters: {'actor': actor},
    );
  }

  Future<void> _requireSensitive(
    Session tx,
    String company, [
    String? employee,
  ]) async {
    final rows = await tx.execute(
      Sql.named(employee == null
          ? "SELECT hr.can_access(CAST(@company AS uuid),'employee.read_sensitive')"
          : "SELECT hr.employee_has_access(CAST(@company AS uuid),CAST(@employee AS uuid),'employee.read_sensitive')"),
      parameters: {'company': company, if (employee != null) 'employee': employee},
    );
    if (rows.single[0] != true) throw const OperationDenied();
  }

  Future<void> _requirePayrollCollectionBranchAccess(
    Session tx,
    String company,
    String employee,
    String? branch,
    {String? requiredPermission}
  ) async {
    await _requireSensitive(tx, company, employee);
    final branchPermissions = <String>['employee.manage', 'employee.read_sensitive'];
    if (requiredPermission != null) branchPermissions.add(requiredPermission);
    final branchAccess = branch == null
        ? "hr.can_access(CAST(@company AS uuid),'employee.manage') AND hr.can_access(CAST(@company AS uuid),'employee.read_sensitive')"
        : branchPermissions
            .map((permission) => "hr.can_access_branch(CAST(@company AS uuid),CAST(@branch AS uuid),'$permission')")
            .join(' AND ');
    final rows = await tx.execute(
      Sql.named('SELECT $branchAccess'),
      parameters: {'company': company, if (branch != null) 'branch': branch},
    );
    if (rows.single[0] != true) throw const OperationDenied();
    if (branch == null && requiredPermission != null) {
      final permission = await tx.execute(
        Sql.named("SELECT hr.can_access(CAST(@company AS uuid),@permission)"),
        parameters: {'company': company, 'permission': requiredPermission},
      );
      if (permission.single[0] != true) throw const OperationDenied();
    }
  }

  Future<void> _history(
    Session tx, {
    required String actor,
    required String company,
    required String employee,
    required String loan,
    required String action,
    required int version,
    required Map<String, dynamic> details,
  }) async {
    final encrypted = await cipher.encrypt(
      details,
      company: company,
      employee: employee,
    );
    await tx.execute(
      Sql.named('''
        INSERT INTO hr.employee_loan_history(company_id,employee_id,loan_id,
          user_id,action,version,payload_ciphertext)
        VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),CAST(@loan AS uuid),
          CAST(@actor AS uuid),@action,@version,@payload)
      '''),
      parameters: {
        'company': company,
        'employee': employee,
        'loan': loan,
        'actor': actor,
        'action': action,
        'version': version,
        'payload': encrypted,
      },
    );
  }

  Future<void> _audit(
    Session tx, {
    required String actor,
    required String company,
    required String employee,
    required String action,
    required String changed,
  }) async {
    await tx.execute(
      Sql.named('''
        INSERT INTO hr.audit_event(company_id,user_id,action,resource_id,details)
        VALUES(CAST(@company AS uuid),CAST(@actor AS uuid),@action,
          CAST(@employee AS uuid),CAST(@details AS jsonb))
      '''),
      parameters: {
        'company': company,
        'actor': actor,
        'employee': employee,
        'action': action,
        'details': jsonEncode({
          'changed_fields': [changed],
        }),
      },
    );
  }

  String _uuidV4() {
    final bytes = List<int>.generate(16, (_) => Random.secure().nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes
        .map((value) => value.toRadixString(16).padLeft(2, '0'))
        .join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }
}
