import 'dart:convert';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import '../security/field_cipher.dart';
import '../security/passwords.dart';

final class EmployeePromotions {
  EmployeePromotions(this.pool, this.cipher)
    : operations = IdempotentOperations(pool);

  final Pool<void> pool;
  final FieldCipher cipher;
  final IdempotentOperations operations;

  Future<List<Map<String, dynamic>>> history({
    required String actor,
    required String company,
    required String employee,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    final permitted = await tx.execute(
      Sql.named(
        "SELECT hr.employee_has_access(CAST(@company AS uuid),CAST(@employee AS uuid),'employee.read_sensitive')",
      ),
      parameters: {'company': company, 'employee': employee},
    );
    if (permitted.single[0] != true) throw const OperationDenied();
    final rows = await tx.execute(
      Sql.named('''
        SELECT id::text,effective_from::text,payload_ciphertext,created_at::text
        FROM hr.employee_promotion
        WHERE company_id=CAST(@company AS uuid)
          AND employee_id=CAST(@employee AS uuid)
        ORDER BY effective_from DESC,created_at DESC LIMIT 100
      '''),
      parameters: {'company': company, 'employee': employee},
    );
    final result = <Map<String, dynamic>>[];
    for (final row in rows) {
      result.add({
        'id': row[0],
        'effective_from': row[1],
        ...await cipher.decrypt(
          row[2] as List<int>,
          company: company,
          employee: employee,
        ),
        'created_at': row[3],
      });
    }
    return result;
  });

  Future<Map<String, dynamic>> promote({
    required String actor,
    required String company,
    required String employee,
    required String operation,
    required int version,
    required String effectiveFrom,
    required String? newTitle,
    required String? jobTitleId,
    required String reason,
    Map<String, dynamic>? salary,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'employee.manage',
    scopeEmployee: employee,
    scopePermissions: ['employee.manage', 'employee.read_sensitive'],
    canonicalInput: jsonEncode([
      'employee.promote',
      employee,
      version,
      effectiveFrom,
      cipher.fingerprint(
        jobTitleId == null && salary == null
            ? jsonEncode({'new_title': newTitle, 'reason': reason})
            : jsonEncode({
                'new_title': newTitle,
                'job_title_id': jobTitleId,
                'reason': reason,
                'salary': salary == null
                    ? null
                    : cipher.fingerprint(jsonEncode(salary)),
              }),
      ),
    ]),
    mutate: (tx) async {
      final privateAllowed = await tx.execute(
        Sql.named(
          "SELECT hr.employee_has_access(CAST(@company AS uuid),CAST(@employee AS uuid),'employee.read_sensitive')",
        ),
        parameters: {'company': company, 'employee': employee},
      );
      if (privateAllowed.single[0] != true) throw const OperationDenied();

      final employeeRows = await tx.execute(
        Sql.named('''
          SELECT e.version,e.status,p.payload_ciphertext
          FROM hr.employee e
          JOIN hr.employee_private p
            ON p.company_id=e.company_id AND p.employee_id=e.id
          WHERE e.company_id=CAST(@company AS uuid)
            AND e.id=CAST(@employee AS uuid)
            AND e.version=@version AND e.archived_at IS NULL
          FOR UPDATE OF e,p
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'version': version,
        },
      );
      if (employeeRows.isEmpty || employeeRows.single[1] != 'active') {
        throw const OperationConflict();
      }

      final todayRows = await tx.execute('SELECT CURRENT_DATE::text');
      final today = todayRows.single[0] as String;
      if (effectiveFrom.compareTo(today) > 0) {
        throw const FormatException('Promotion cannot be future-dated');
      }
      final previousPersonal = await cipher.decrypt(
        employeeRows.single[2] as List<int>,
        company: company,
        employee: employee,
      );
      final previousTitle = previousPersonal['job_title'] as String? ?? '';
      Map<String, dynamic>? managedTitle;
      late final String promotedTitle;
      if (jobTitleId != null) {
        final titleRows = await tx.execute(
          Sql.named('''
            SELECT id::text,code,name_ar,name_en,name_fr FROM hr.job_title
            WHERE company_id=CAST(@company AS uuid)
              AND id=CAST(@title AS uuid) AND archived_at IS NULL
            FOR SHARE
          '''),
          parameters: {'company': company, 'title': jobTitleId},
        );
        if (titleRows.isEmpty) {
          throw const FormatException('Managed job title is unavailable');
        }
        managedTitle = titleRows.single.toColumnMap();
        promotedTitle = managedTitle['name_en'] as String;
        if (newTitle != null && newTitle.isNotEmpty && newTitle != promotedTitle) {
          throw const FormatException('New title does not match managed title');
        }
        final currentAssignment = await tx.execute(
          Sql.named('''
            SELECT job_title_id::text FROM hr.employee_job_title_assignment
            WHERE company_id=CAST(@company AS uuid)
              AND employee_id=CAST(@employee AS uuid)
              AND effective_from<=CAST(@effective AS date)
            ORDER BY effective_from DESC,created_at DESC LIMIT 1
          '''),
          parameters: {
            'company': company,
            'employee': employee,
            'effective': effectiveFrom,
          },
        );
        if (currentAssignment.isNotEmpty &&
            currentAssignment.single[0] == jobTitleId) {
          throw const OperationConflict();
        }
      } else {
        if (newTitle == null || newTitle.isEmpty) {
          throw const FormatException('New job title is required');
        }
        if (previousTitle == newTitle) {
          throw const OperationConflict();
        }
        promotedTitle = newTitle;
      }

      final promotionId = _uuidV4();
      final nextPersonal = {...previousPersonal, 'job_title': promotedTitle};
      final personalCiphertext = await cipher.encrypt(
        nextPersonal,
        company: company,
        employee: employee,
      );
      final promotionCiphertext = await cipher.encrypt(
        {
          'previous_title': previousTitle,
          'new_title': promotedTitle,
          'reason': reason,
        },
        company: company,
        employee: employee,
      );
      final updated = await tx.execute(
        Sql.named('''
          UPDATE hr.employee
          SET version=version+1,updated_at=now()
          WHERE company_id=CAST(@company AS uuid)
            AND id=CAST(@employee AS uuid) AND version=@version
            AND status='active' AND archived_at IS NULL
          RETURNING version
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'version': version,
        },
      );
      if (updated.isEmpty) throw const OperationConflict();
      final newVersion = updated.single[0] as int;
      await tx.execute(
        Sql.named('''
          UPDATE hr.employee_private
          SET payload_ciphertext=@payload,updated_at=now()
          WHERE company_id=CAST(@company AS uuid)
            AND employee_id=CAST(@employee AS uuid)
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'payload': personalCiphertext,
        },
      );
      Map<String, dynamic>? titleAssignment;
      if (managedTitle != null) {
        final assignmentRows = await tx.execute(
          Sql.named('''
            INSERT INTO hr.employee_job_title_assignment(
              company_id,employee_id,job_title_id,title_code,name_ar,name_en,name_fr,
              effective_from,employee_version,created_by)
            VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),CAST(@title AS uuid),
              @code,@name_ar,@name_en,@name_fr,CAST(@effective AS date),@version,
              CAST(@actor AS uuid))
            RETURNING id::text,job_title_id::text, title_code AS code,
              name_ar,name_en,name_fr,effective_from::text,employee_version
          '''),
          parameters: {
            'company': company,
            'employee': employee,
            'title': jobTitleId,
            'code': managedTitle['code'],
            'name_ar': managedTitle['name_ar'],
            'name_en': managedTitle['name_en'],
            'name_fr': managedTitle['name_fr'],
            'effective': effectiveFrom,
            'version': newVersion,
            'actor': actor,
          },
        );
        titleAssignment = assignmentRows.single.toColumnMap();
      }
      Map<String, dynamic>? compensation;
      if (salary != null) {
        final revisionRows = await tx.execute(
          Sql.named('''
            SELECT COALESCE(MAX(revision),0)+1
            FROM hr.employee_compensation
            WHERE company_id=CAST(@company AS uuid)
              AND employee_id=CAST(@employee AS uuid)
              AND effective_from=CAST(@effective AS date)
          '''),
          parameters: {
            'company': company,
            'employee': employee,
            'effective': effectiveFrom,
          },
        );
        final revision = revisionRows.single[0] as int;
        final salaryCiphertext = await cipher.encrypt(
          salary,
          company: company,
          employee: employee,
        );
        final compensationRows = await tx.execute(
          Sql.named('''
            INSERT INTO hr.employee_compensation(
              company_id,employee_id,effective_from,revision,payload_ciphertext,created_by)
            VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),CAST(@effective AS date),
              @revision,@payload,CAST(@actor AS uuid))
            RETURNING id::text
          '''),
          parameters: {
            'company': company,
            'employee': employee,
            'effective': effectiveFrom,
            'revision': revision,
            'payload': salaryCiphertext,
            'actor': actor,
          },
        );
        compensation = {
          'id': compensationRows.single[0],
          'effective_from': effectiveFrom,
          'revision': revision,
          'salary': salary,
          'employee_version': newVersion,
        };
      }
      final changedFields = [
        'job_title',
        'effective_from',
        if (titleAssignment != null) 'job_title_assignment',
        if (compensation != null) 'compensation',
      ];
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.employee_promotion(
            company_id,employee_id,id,effective_from,payload_ciphertext,created_by)
          VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),CAST(@id AS uuid),
            CAST(@effective AS date),@payload,CAST(@actor AS uuid))
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'id': promotionId,
          'effective': effectiveFrom,
          'payload': promotionCiphertext,
          'actor': actor,
        },
      );
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.employee_history(
            company_id,employee_id,user_id,action,version,changed_fields)
          VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),CAST(@actor AS uuid),
            'employee_promoted',@version,CAST(@fields AS text[]))
        '''),
        parameters: {
          'company': company,
          'employee': employee,
          'actor': actor,
          'version': newVersion,
          'fields': changedFields,
        },
      );
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.audit_event(company_id,user_id,action,resource_id,details)
          VALUES(CAST(@company AS uuid),CAST(@actor AS uuid),
            'employee.promoted',CAST(@employee AS uuid),CAST(@details AS jsonb))
        '''),
        parameters: {
          'company': company,
          'actor': actor,
          'employee': employee,
          'details': jsonEncode({'changed_fields': changedFields}),
        },
      );
      return {
        'id': promotionId,
        'effective_from': effectiveFrom,
        'employee_version': newVersion,
        if (titleAssignment != null) 'title_assignment': titleAssignment,
        if (compensation != null) 'compensation': compensation,
      };
    },
  );

  Future<void> _actor(Session tx, String actor) async {
    await tx.execute(
      Sql.named("SELECT set_config('hr.actor_id',@actor,true)"),
      parameters: {'actor': actor},
    );
  }

  String _uuidV4() {
    final bytes = randomBytes(16);
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final value = bytes
        .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
        .join();
    return '${value.substring(0, 8)}-${value.substring(8, 12)}-'
        '${value.substring(12, 16)}-${value.substring(16, 20)}-'
        '${value.substring(20)}';
  }
}
