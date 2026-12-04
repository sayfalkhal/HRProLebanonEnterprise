import 'dart:convert';
import 'dart:math';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import '../security/field_cipher.dart';

final class EmployeeServiceHistory {
  EmployeeServiceHistory(this.pool, this.cipher)
    : operations = IdempotentOperations(pool);

  final Pool<void> pool;
  final FieldCipher cipher;
  final IdempotentOperations operations;

  Future<Map<String, dynamic>> list({
    required String actor,
    required String company,
    required String employee,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    await _requireReadAccess(tx, company, employee);
    final rows = await tx.execute(
      Sql.named('''
        SELECT id::text,event_version,event_type,effective_on::text,
          reason_ciphertext,source_ciphertext,created_at::text,created_by::text
        FROM hr.employee_service_history_event
        WHERE company_id=CAST(@company AS uuid)
          AND employee_id=CAST(@employee AS uuid)
        ORDER BY event_version
      '''),
      parameters: {'company': company, 'employee': employee},
    );
    final events = <Map<String, dynamic>>[];
    for (final row in rows) {
      final reason = await cipher.decrypt(
        row[4] as List<int>,
        company: company,
        employee: employee,
      );
      final source = await cipher.decrypt(
        row[5] as List<int>,
        company: company,
        employee: employee,
      );
      events.add({
        'id': row[0],
        'event_version': row[1],
        'event_type': row[2],
        'effective_on': row[3],
        'reason': reason['value'],
        'source': source,
        'created_at': row[6],
        'created_by': row[7],
      });
    }
    return {
      'version': events.isEmpty ? 0 : events.last['event_version'],
      'events': events,
    };
  });

  Future<Map<String, dynamic>> append({
    required String actor,
    required String company,
    required String employee,
    required String operation,
    required int expectedHistoryVersion,
    required String eventType,
    required String effectiveOn,
    required String reason,
    required Map<String, dynamic> source,
  }) async {
    final receipt = await operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    scopeEmployee: employee,
    scopePermissions: ['employee.manage', 'employee.read_sensitive'],
    canonicalInput: jsonEncode([
      'employee.service_history.append',
      employee,
      expectedHistoryVersion,
      eventType,
      effectiveOn,
      cipher.fingerprint(jsonEncode({'value': reason})),
      cipher.fingerprint(jsonEncode(source)),
    ]),
    mutate: (tx) async {
      final employeeRows = await tx.execute(
        Sql.named('''
          SELECT archived_at FROM hr.employee
          WHERE company_id=CAST(@company AS uuid)
            AND id=CAST(@employee AS uuid)
          FOR UPDATE
        '''),
        parameters: {'company': company, 'employee': employee},
      );
      if (employeeRows.isEmpty || employeeRows.single[0] != null) {
        throw const OperationConflict();
      }

      final latestRows = await tx.execute(
        Sql.named('''
          SELECT event_version,event_type,effective_on::text
          FROM hr.employee_service_history_event
          WHERE company_id=CAST(@company AS uuid)
            AND employee_id=CAST(@employee AS uuid)
          ORDER BY event_version DESC
          LIMIT 1
        '''),
        parameters: {'company': company, 'employee': employee},
      );
      final previousVersion = latestRows.isEmpty
          ? 0
          : latestRows.single[0] as int;
      if (previousVersion != expectedHistoryVersion) {
        throw const OperationConflict();
      }
      final previousType = latestRows.isEmpty
          ? null
          : latestRows.single[1] as String;
      final previousDate = latestRows.isEmpty
          ? null
          : latestRows.single[2] as String;
      if (!_transitionAllowed(previousType, eventType) ||
          previousDate != null && effectiveOn.compareTo(previousDate) <= 0) {
        throw const OperationConflict();
      }

      final eventId = _uuidV4();
      final encryptedReason = await cipher.encrypt(
        {'value': reason},
        company: company,
        employee: employee,
      );
      final encryptedSource = await cipher.encrypt(
        source,
        company: company,
        employee: employee,
      );
      final nextVersion = previousVersion + 1;
      final rows = await tx.execute(
        Sql.named('''
          INSERT INTO hr.employee_service_history_event(
            id,company_id,employee_id,event_version,event_type,effective_on,
            reason_ciphertext,source_ciphertext,created_by)
          VALUES(CAST(@id AS uuid),CAST(@company AS uuid),
            CAST(@employee AS uuid),@version,@event_type,
            CAST(@effective_on AS date),@reason,@source,CAST(@actor AS uuid))
          RETURNING created_at::text
        '''),
        parameters: {
          'id': eventId,
          'company': company,
          'employee': employee,
          'version': nextVersion,
          'event_type': eventType,
          'effective_on': effectiveOn,
          'reason': encryptedReason,
          'source': encryptedSource,
          'actor': actor,
        },
      );
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.audit_event(company_id,user_id,action,resource_id,details)
          VALUES(CAST(@company AS uuid),CAST(@actor AS uuid),
            'employee.service_history_event_created',CAST(@employee AS uuid),
            CAST(@details AS jsonb))
        '''),
        parameters: {
          'company': company,
          'actor': actor,
          'employee': employee,
          'details': jsonEncode({
            'event_id': eventId,
            'event_version': nextVersion,
            'event_type': eventType,
            'effective_on': effectiveOn,
          }),
        },
      );
      return {
        'event': {
          'id': eventId,
          'event_version': nextVersion,
          'event_type': eventType,
          'effective_on': effectiveOn,
          // IdempotentOperations stores its response JSON in the receipt.
          // Keep the replay payload encrypted at rest too.
          'reason_ciphertext': base64Encode(encryptedReason),
          'source_ciphertext': base64Encode(encryptedSource),
          'created_at': rows.single[0],
          'created_by': actor,
        },
        'version': nextVersion,
      };
    },
  );
    final event = receipt['event'] as Map<String, dynamic>;
    final reason = await cipher.decrypt(
      base64Decode(event['reason_ciphertext'] as String),
      company: company,
      employee: employee,
    );
    final source = await cipher.decrypt(
      base64Decode(event['source_ciphertext'] as String),
      company: company,
      employee: employee,
    );
    return {
      'event': {
        'id': event['id'],
        'event_version': event['event_version'],
        'event_type': event['event_type'],
        'effective_on': event['effective_on'],
        'reason': reason['value'],
        'source': source,
        'created_at': event['created_at'],
        'created_by': event['created_by'],
      },
      'version': receipt['version'],
    };
  }

  bool _transitionAllowed(String? previousType, String nextType) {
    if (previousType == null) return nextType == 'service_started';
    if (previousType == 'service_started' || previousType == 'rehired') {
      return nextType == 'terminated';
    }
    return previousType == 'terminated' && nextType == 'rehired';
  }

  Future<void> _actor(Session tx, String actor) async {
    await tx.execute(
      Sql.named("SELECT set_config('hr.actor_id',@actor,true)"),
      parameters: {'actor': actor},
    );
  }

  Future<void> _requireReadAccess(
    Session tx,
    String company,
    String employee,
  ) async {
    final access = await tx.execute(
      Sql.named('''
        SELECT hr.employee_has_access(
            CAST(@company AS uuid),CAST(@employee AS uuid),'employee.read_sensitive')
          AND (
            hr.employee_has_access(
              CAST(@company AS uuid),CAST(@employee AS uuid),'employee.read')
            OR hr.employee_has_access(
              CAST(@company AS uuid),CAST(@employee AS uuid),'employee.manage')
          )
      '''),
      parameters: {'company': company, 'employee': employee},
    );
    if (access.single[0] != true) throw const OperationDenied();
  }

  String _uuidV4() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes.map((value) => value.toRadixString(16).padLeft(2, '0'));
    final value = hex.join();
    return '${value.substring(0, 8)}-${value.substring(8, 12)}-'
        '${value.substring(12, 16)}-${value.substring(16, 20)}-'
        '${value.substring(20)}';
  }
}
