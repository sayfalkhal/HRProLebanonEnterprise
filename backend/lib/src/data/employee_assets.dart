import 'dart:convert';
import 'dart:math';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import '../security/field_cipher.dart';

final class EmployeeAssets {
  EmployeeAssets(this.pool, this.cipher)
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
        SELECT id::text,asset_type,assigned_on::text,expected_return_on::text,
          status,version,created_at::text,payload_ciphertext
        FROM hr.employee_asset
        WHERE company_id=CAST(@company AS uuid) AND employee_id=CAST(@employee AS uuid)
        ORDER BY assigned_on DESC,created_at DESC LIMIT 200
      '''),
      parameters: {'company': company, 'employee': employee},
    );
    return [
      for (final row in rows)
        {
          'id': row[0],
          'asset_type': row[1],
          'assigned_on': row[2],
          'expected_return_on': row[3],
          'status': row[4],
          'version': row[5],
          'created_at': row[6],
          'details': await cipher.decrypt(
            row[7] as List<int>,
            company: company,
            employee: employee,
          ),
        },
    ];
  });

  Future<Map<String, dynamic>> assign({
    required String actor,
    required String company,
    required String employee,
    required String operation,
    required int employeeVersion,
    required String assetType,
    required String assignedOn,
    required String? expectedReturnOn,
    required Map<String, dynamic> details,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    scopeEmployee: employee,
    scopePermissions: ['employee.manage', 'employee.read_sensitive'],
    canonicalInput: jsonEncode([
      'employee.asset.assign',
      employee,
      employeeVersion,
      assetType,
      assignedOn,
      expectedReturnOn,
      cipher.fingerprint(jsonEncode(details)),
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
      final id = _uuidV4();
      final encrypted = await cipher.encrypt(
        details,
        company: company,
        employee: employee,
      );
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.employee_asset(id,company_id,employee_id,asset_type,
            assigned_on,expected_return_on,status,payload_ciphertext,created_by)
          VALUES(CAST(@id AS uuid),CAST(@company AS uuid),CAST(@employee AS uuid),
            @type,CAST(@assigned AS date),CAST(@expected AS date),'assigned',
            @payload,CAST(@actor AS uuid))
        '''),
        parameters: {
          'id': id,
          'company': company,
          'employee': employee,
          'type': assetType,
          'assigned': assignedOn,
          'expected': expectedReturnOn,
          'payload': encrypted,
          'actor': actor,
        },
      );
      await _history(
        tx,
        actor: actor,
        company: company,
        employee: employee,
        asset: id,
        action: 'assigned',
        version: 1,
        details: {'asset_type': assetType, 'action': 'assigned'},
      );
      await _audit(
        tx,
        actor: actor,
        company: company,
        employee: employee,
        action: 'employee.asset_assigned',
        changed: 'asset',
      );
      return {
        'id': id,
        'asset_type': assetType,
        'assigned_on': assignedOn,
        'expected_return_on': expectedReturnOn,
        'status': 'assigned',
        'version': 1,
        'details': details,
      };
    },
  );

  Future<Map<String, dynamic>> closeAssignment({
    required String actor,
    required String company,
    required String employee,
    required String asset,
    required String operation,
    required int version,
    required String status,
    required String note,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    scopeEmployee: employee,
    scopePermissions: ['employee.manage', 'employee.read_sensitive'],
    canonicalInput: jsonEncode([
      'employee.asset.status',
      employee,
      asset,
      version,
      status,
      cipher.fingerprint(note),
    ]),
    mutate: (tx) async {
      await _requireSensitive(tx, company, employee);
      final rows = await tx.execute(
        Sql.named('''
          SELECT asset_type,assigned_on::text,expected_return_on::text,status,
            version,created_at::text,payload_ciphertext
          FROM hr.employee_asset
          WHERE company_id=CAST(@company AS uuid) AND employee_id=CAST(@employee AS uuid)
            AND id=CAST(@asset AS uuid) AND version=@version FOR UPDATE
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'asset': asset,
          'version': version,
        },
      );
      if (rows.isEmpty || rows.single[3] != 'assigned') {
        throw const OperationConflict();
      }
      var details = await cipher.decrypt(
        rows.single[6] as List<int>,
        company: company,
        employee: employee,
      );
      details = {...details, 'closure_note': note};
      final encrypted = await cipher.encrypt(
        details,
        company: company,
        employee: employee,
      );
      final nextVersion = version + 1;
      await tx.execute(
        Sql.named('''
          UPDATE hr.employee_asset SET status=@status,version=@version,
            payload_ciphertext=@payload
          WHERE company_id=CAST(@company AS uuid) AND employee_id=CAST(@employee AS uuid)
            AND id=CAST(@asset AS uuid)
        '''),
        parameters: {
          'status': status,
          'version': nextVersion,
          'payload': encrypted,
          'company': company,
          'employee': employee,
          'asset': asset,
        },
      );
      await _history(
        tx,
        actor: actor,
        company: company,
        employee: employee,
        asset: asset,
        action: status,
        version: nextVersion,
        details: {'action': status, 'note': note},
      );
      await _audit(
        tx,
        actor: actor,
        company: company,
        employee: employee,
        action: 'employee.asset_status_changed',
        changed: 'status',
      );
      return {
        'id': asset,
        'asset_type': rows.single[0],
        'assigned_on': rows.single[1],
        'expected_return_on': rows.single[2],
        'status': status,
        'version': nextVersion,
        'created_at': rows.single[5],
        'details': details,
      };
    },
  );

  Future<List<Map<String, dynamic>>> history({
    required String actor,
    required String company,
    required String employee,
    required String asset,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    await _requireSensitive(tx, company, employee);
    final rows = await tx.execute(
      Sql.named('''
        SELECT action,version,occurred_at::text,payload_ciphertext
        FROM hr.employee_asset_history
        WHERE company_id=CAST(@company AS uuid) AND employee_id=CAST(@employee AS uuid)
          AND asset_id=CAST(@asset AS uuid)
        ORDER BY id DESC LIMIT 100
      '''),
      parameters: {'company': company, 'employee': employee, 'asset': asset},
    );
    return [
      for (final row in rows)
        {
          'action': row[0],
          'version': row[1],
          'occurred_at': row[2],
          'details': await cipher.decrypt(
            row[3] as List<int>,
            company: company,
            employee: employee,
          ),
        },
    ];
  });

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
    required String asset,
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
        INSERT INTO hr.employee_asset_history(company_id,employee_id,asset_id,
          user_id,action,version,payload_ciphertext)
        VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),CAST(@asset AS uuid),
          CAST(@actor AS uuid),@action,@version,@payload)
      '''),
      parameters: {
        'company': company,
        'employee': employee,
        'asset': asset,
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
