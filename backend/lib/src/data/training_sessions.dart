import 'dart:convert';
import 'dart:math';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';

final class TrainingSessions {
  TrainingSessions(this.pool) : operations = IdempotentOperations(pool);

  final Pool<void> pool;
  final IdempotentOperations operations;

  Future<Map<String, dynamic>> list({
    required String actor,
    required String company,
    String? branch,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    await _requireListAccess(tx, company, branch);
    final rows = await tx.execute(
      Sql.named('''
        SELECT id::text,course_id::text,branch_id::text,delivery_mode,location,
          starts_at::text,ends_at::text,capacity,status,version,
          created_at::text,updated_at::text,training_type
        FROM hr.training_session
        WHERE company_id=CAST(@company AS uuid)
          AND (@branch IS NULL OR branch_id=CAST(@branch AS uuid))
        ORDER BY starts_at,id
      '''),
      parameters: {'company': company, 'branch': branch},
    );
    return {
      'sessions': [for (final row in rows) _session(row)],
      'capabilities': await _capabilities(tx, company, branch),
    };
  });

  Future<void> _requireListAccess(
    Session tx,
    String company,
    String? branch,
  ) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT EXISTS (SELECT 1 FROM hr.app_user u
          WHERE u.id=hr.actor_id() AND u.disabled_at IS NULL)
          AND (
            CASE WHEN CAST(@branch AS uuid) IS NULL THEN
              hr.can_access(CAST(@company AS uuid),'training.read')
                OR hr.training_can_access_any_branch(CAST(@company AS uuid),'training.read')
                OR hr.can_access(CAST(@company AS uuid),'training.manage')
                OR hr.training_can_access_any_branch(CAST(@company AS uuid),'training.manage')
                OR hr.can_access(CAST(@company AS uuid),'training.review')
                OR hr.training_can_access_any_branch(CAST(@company AS uuid),'training.review')
                OR hr.can_access(CAST(@company AS uuid),'training.enroll')
                OR hr.training_can_access_any_branch(CAST(@company AS uuid),'training.enroll')
                OR hr.can_access(CAST(@company AS uuid),'training.attendance')
                OR hr.training_can_access_any_branch(CAST(@company AS uuid),'training.attendance')
                OR hr.can_access(CAST(@company AS uuid),'training.export')
                OR hr.training_can_access_any_branch(CAST(@company AS uuid),'training.export')
            ELSE
              hr.can_access(CAST(@company AS uuid),'training.read')
                OR hr.can_access_branch(CAST(@company AS uuid),CAST(@branch AS uuid),'training.read')
                OR hr.can_access(CAST(@company AS uuid),'training.manage')
                OR hr.can_access_branch(CAST(@company AS uuid),CAST(@branch AS uuid),'training.manage')
                OR hr.can_access(CAST(@company AS uuid),'training.review')
                OR hr.can_access_branch(CAST(@company AS uuid),CAST(@branch AS uuid),'training.review')
                OR hr.can_access(CAST(@company AS uuid),'training.enroll')
                OR hr.can_access_branch(CAST(@company AS uuid),CAST(@branch AS uuid),'training.enroll')
                OR hr.can_access(CAST(@company AS uuid),'training.attendance')
                OR hr.can_access_branch(CAST(@company AS uuid),CAST(@branch AS uuid),'training.attendance')
                OR hr.can_access(CAST(@company AS uuid),'training.export')
                OR hr.can_access_branch(CAST(@company AS uuid),CAST(@branch AS uuid),'training.export')
            END
          )
      '''),
      parameters: {'company': company, 'branch': branch},
    );
    if (rows.single[0] != true) throw const OperationDenied();
  }

  Future<Map<String, dynamic>> create({
    required String actor,
    required String company,
    required String operation,
    required Map<String, dynamic> fields,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'training.manage',
    scopeBranches: fields['branch_id'] == null
        ? null
        : [fields['branch_id'] as String],
    scopePermissions: const ['training.manage'],
    canonicalInput: jsonEncode(['training.session.create', fields]),
    mutate: (tx) async {
      final id = _uuidV4();
      final rows = await tx.execute(
        Sql.named('''
          INSERT INTO hr.training_session(company_id,id,course_id,branch_id,
            delivery_mode,location,starts_at,ends_at,capacity,status,created_by)
          VALUES(CAST(@company AS uuid),CAST(@id AS uuid),CAST(@course AS uuid),
            CAST(@branch AS uuid),@mode,@location,CAST(@starts AS timestamptz),
            CAST(@ends AS timestamptz),CAST(@capacity AS integer),@status,
            CAST(@actor AS uuid))
          RETURNING id::text,course_id::text,branch_id::text,delivery_mode,location,
            starts_at::text,ends_at::text,capacity,status,version,
            created_at::text,updated_at::text,training_type
        '''),
        parameters: {
          'company': company,
          'id': id,
          'course': fields['course_id'],
          'branch': fields['branch_id'],
          'mode': fields['delivery_mode'],
          'location': fields['location'],
          'starts': fields['starts_at'],
          'ends': fields['ends_at'],
          'capacity': fields['capacity'],
          'status': fields['status'],
          'actor': actor,
        },
      );
      await _event(tx, company, actor, id, 'session_created', 1);
      return {'session': _session(rows.single)};
    },
  );

  Future<Map<String, dynamic>> update({
    required String actor,
    required String company,
    required String id,
    required int version,
    required String operation,
    required Map<String, dynamic> fields,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'training.manage',
    scopeBranches: fields['branch_id'] == null
        ? null
        : [fields['branch_id'] as String],
    scopePermissions: const ['training.manage'],
    canonicalInput: jsonEncode([
      'training.session.update', id, version, fields,
    ]),
    mutate: (tx) async {
      final locked = await tx.execute(
        Sql.named('''
          SELECT status,capacity,version FROM hr.training_session
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@id AS uuid)
          FOR UPDATE
        '''),
        parameters: {'company': company, 'id': id},
      );
      if (locked.isEmpty || locked.single[2] != version) {
        throw const OperationConflict();
      }
      final oldStatus = locked.single[0] as String;
      final oldCapacity = locked.single[1] as int?;
      final newStatus = fields['status'] as String;
      if (!_validTransition(oldStatus, newStatus)) {
        throw const OperationConflict();
      }
      final newCapacity = fields['capacity'] as int?;
      if (newCapacity != null &&
          (oldCapacity == null || newCapacity < oldCapacity)) {
        final count = await tx.execute(
          Sql.named('''
            SELECT hr.training_registration_capacity_count(
              CAST(@company AS uuid),CAST(@id AS uuid))
          '''),
          parameters: {'company': company, 'id': id},
        );
        if ((count.single[0] as int) > newCapacity) {
          throw const OperationConflict();
        }
      }
      final rows = await tx.execute(
        Sql.named('''
          UPDATE hr.training_session SET course_id=CAST(@course AS uuid),
            branch_id=CAST(@branch AS uuid),delivery_mode=@mode,location=@location,
            starts_at=CAST(@starts AS timestamptz),ends_at=CAST(@ends AS timestamptz),
            capacity=CAST(@capacity AS integer),status=@status,version=version+1,
            updated_at=now()
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@id AS uuid)
            AND version=@version
          RETURNING id::text,course_id::text,branch_id::text,delivery_mode,location,
            starts_at::text,ends_at::text,capacity,status,version,
            created_at::text,updated_at::text,training_type
        '''),
        parameters: {
          'company': company,
          'id': id,
          'version': version,
          'course': fields['course_id'],
          'branch': fields['branch_id'],
          'mode': fields['delivery_mode'],
          'location': fields['location'],
          'starts': fields['starts_at'],
          'ends': fields['ends_at'],
          'capacity': fields['capacity'],
          'status': fields['status'],
        },
      );
      if (rows.isEmpty) throw const OperationConflict();
      final result = _session(rows.single);
      await _event(tx, company, actor, id, 'session_changed', version + 1);
      return {'session': result};
    },
  );

  bool _validTransition(String from, String to) {
    if (from == to) return true;
    return switch (from) {
      'draft' => to == 'scheduled' || to == 'cancelled',
      'scheduled' => to == 'cancelled' || to == 'completed',
      _ => false,
    };
  }

  Future<Map<String, bool>> _capabilities(
    Session tx,
    String company,
    String? branch,
  ) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT
          CASE WHEN CAST(@branch AS uuid) IS NULL THEN
            hr.can_access(CAST(@company AS uuid),'training.read')
              OR hr.training_can_access_any_branch(CAST(@company AS uuid),'training.read')
          ELSE hr.can_access(CAST(@company AS uuid),'training.read')
            OR hr.can_access_branch(CAST(@company AS uuid),CAST(@branch AS uuid),'training.read') END,
          CASE WHEN CAST(@branch AS uuid) IS NULL THEN
            hr.can_access(CAST(@company AS uuid),'training.manage')
              OR hr.training_can_access_any_branch(CAST(@company AS uuid),'training.manage')
          ELSE hr.can_access(CAST(@company AS uuid),'training.manage')
            OR hr.can_access_branch(CAST(@company AS uuid),CAST(@branch AS uuid),'training.manage') END,
          CASE WHEN CAST(@branch AS uuid) IS NULL THEN
            hr.can_access(CAST(@company AS uuid),'training.enroll')
              OR hr.training_can_access_any_branch(CAST(@company AS uuid),'training.enroll')
          ELSE hr.can_access(CAST(@company AS uuid),'training.enroll')
            OR hr.can_access_branch(CAST(@company AS uuid),CAST(@branch AS uuid),'training.enroll') END,
          CASE WHEN CAST(@branch AS uuid) IS NULL THEN
            hr.can_access(CAST(@company AS uuid),'training.attendance')
              OR hr.training_can_access_any_branch(CAST(@company AS uuid),'training.attendance')
          ELSE hr.can_access(CAST(@company AS uuid),'training.attendance')
            OR hr.can_access_branch(CAST(@company AS uuid),CAST(@branch AS uuid),'training.attendance') END,
          CASE WHEN CAST(@branch AS uuid) IS NULL THEN
            hr.can_access(CAST(@company AS uuid),'training.review')
              OR hr.training_can_access_any_branch(CAST(@company AS uuid),'training.review')
          ELSE hr.can_access(CAST(@company AS uuid),'training.review')
            OR hr.can_access_branch(CAST(@company AS uuid),CAST(@branch AS uuid),'training.review') END,
          CASE WHEN CAST(@branch AS uuid) IS NULL THEN
            hr.can_access(CAST(@company AS uuid),'training.export')
              OR hr.training_can_access_any_branch(CAST(@company AS uuid),'training.export')
          ELSE hr.can_access(CAST(@company AS uuid),'training.export')
            OR hr.can_access_branch(CAST(@company AS uuid),CAST(@branch AS uuid),'training.export') END,
          hr.can_access(CAST(@company AS uuid),'training.manage')
      '''),
      parameters: {'company': company, 'branch': branch},
    );
    final row = rows.single;
    return {
      'can_read': row[0] == true,
      'can_manage': row[1] == true,
      'can_enroll': row[2] == true,
      'can_record_attendance': row[3] == true,
      'can_review': row[4] == true,
      'can_export': row[5] == true,
      'can_manage_company': row[6] == true,
    };
  }

  Future<void> _actor(Session tx, String actor) async {
    await tx.execute(
      Sql.named("SELECT set_config('hr.actor_id',@actor,true)"),
      parameters: {'actor': actor},
    );
  }

  Future<void> _event(
    Session tx,
    String company,
    String actor,
    String session,
    String type,
    int version,
  ) async {
    await tx.execute(
      Sql.named('''
        INSERT INTO hr.training_event(company_id,session_id,actor_id,event_type,
          resource_version)
        VALUES(CAST(@company AS uuid),CAST(@session AS uuid),CAST(@actor AS uuid),
          @type,@version)
      '''),
      parameters: {
        'company': company,
        'session': session,
        'actor': actor,
        'type': type,
        'version': version,
      },
    );
  }

  Map<String, dynamic> _session(List<dynamic> row) => {
    'id': row[0],
    'course_id': row[1],
    'branch_id': row[2],
    'delivery_mode': row[3],
    'location': row[4],
    'starts_at': row[5],
    'ends_at': row[6],
    'capacity': row[7],
    'status': row[8],
    'version': row[9],
    'created_at': row[10],
    'updated_at': row[11],
    'training_type': row[12],
  };

  String _uuidV4() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes.map((value) => value.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }
}
