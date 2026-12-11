import 'dart:convert';
import 'dart:math';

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
        installments.add({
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
        final applied = remainingPayment < due ? remainingPayment : due;
        installment['remaining_minor'] = (due - applied).toString();
        remainingPayment -= applied;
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
    for (final raw in rawPayments) {
      if (raw is! Map<String, dynamic> || !_isDate(raw['paid_on'])) {
        throw const OperationConflict();
      }
      final amountValue = raw['amount_minor'];
      final amount = amountValue is String
          ? BigInt.tryParse(amountValue)
          : null;
      if (amount == null ||
          amount <= BigInt.zero ||
          !{'cash', 'bank', 'other'}.contains(raw['method']) ||
          raw['reference'] is! String) {
        throw const OperationConflict();
      }
      paidMinor += amount;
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
