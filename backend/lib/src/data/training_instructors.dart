import 'dart:convert';
import 'dart:math';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';

final class TrainingInstructors {
  TrainingInstructors(this.pool) : operations = IdempotentOperations(pool);

  final Pool<void> pool;
  final IdempotentOperations operations;

  Future<Map<String, bool>> capabilities({
    required String actor,
    required String company,
  }) => pool.runTx((tx) async {
    await _setActor(tx, actor);
    final rows = await tx.execute(
      Sql.named('''
        SELECT EXISTS (SELECT 1 FROM hr.app_user u
            WHERE u.id=CAST(@actor AS uuid) AND u.disabled_at IS NULL),
          (hr.can_access(CAST(@company AS uuid),'training.read')
            OR hr.can_access(CAST(@company AS uuid),'training.manage')
            OR hr.can_access(CAST(@company AS uuid),'training.review')
            OR hr.training_can_access_any_branch(
              CAST(@company AS uuid),'training.read')
            OR hr.training_can_access_any_branch(
              CAST(@company AS uuid),'training.manage')
            OR hr.training_can_access_any_branch(
              CAST(@company AS uuid),'training.review')),
          hr.can_access(CAST(@company AS uuid),'training.manage'),
          (hr.can_access(CAST(@company AS uuid),'training.review')
            OR hr.training_can_access_any_branch(
              CAST(@company AS uuid),'training.review')),
          hr.can_access(CAST(@company AS uuid),'training.export')
      '''),
      parameters: {'actor': actor, 'company': company},
    );
    final row = rows.first;
    final active = row[0] == true;
    return {
      'can_read': active && row[1] == true,
      'can_manage': active && row[2] == true,
      'can_review': active && row[3] == true,
      'can_export': active && row[4] == true,
    };
  });

  Future<List<Map<String, dynamic>>> list({
    required String actor,
    required String company,
    String? provider,
  }) => pool.runTx((tx) async {
    await _requireCatalogRead(tx, actor, company);
    final rows = await tx.execute(
      Sql.named('''
        SELECT id::text,provider_id::text,name_ar,name_en,name_fr,status,
          version,created_at::text,updated_at::text
        FROM hr.training_instructor
        WHERE company_id=CAST(@company AS uuid)
          AND (@provider IS NULL OR provider_id=CAST(@provider AS uuid))
        ORDER BY name_en,id
      '''),
      parameters: {'company': company, 'provider': provider},
    );
    return [for (final row in rows) _instructor(row)];
  });

  Future<Map<String, dynamic>> create({
    required String actor,
    required String company,
    required String operation,
    required String? provider,
    required String nameAr,
    required String nameEn,
    required String nameFr,
    required String status,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'training.manage',
    canonicalInput: jsonEncode([
      'training.instructor.create', provider, nameAr, nameEn, nameFr, status,
    ]),
    mutate: (tx) async {
      final id = _uuidV4();
      final rows = await tx.execute(
        Sql.named('''
          INSERT INTO hr.training_instructor(company_id,id,provider_id,name_ar,
            name_en,name_fr,status,created_by)
          VALUES(CAST(@company AS uuid),CAST(@id AS uuid),
            CAST(@provider AS uuid),@nameAr,@nameEn,@nameFr,@status,
            CAST(@actor AS uuid))
          RETURNING id::text,provider_id::text,name_ar,name_en,name_fr,status,
            version,created_at::text,updated_at::text
        '''),
        parameters: {
          'company': company, 'id': id, 'provider': provider,
          'nameAr': nameAr, 'nameEn': nameEn, 'nameFr': nameFr,
          'status': status, 'actor': actor,
        },
      );
      final instructor = _instructor(rows.single);
      await _event(tx, company, actor, id, 'instructor_created', 1);
      return instructor;
    },
  );

  Future<Map<String, dynamic>> update({
    required String actor,
    required String company,
    required String instructor,
    required String operation,
    required int version,
    required String? provider,
    required String nameAr,
    required String nameEn,
    required String nameFr,
    required String status,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'training.manage',
    canonicalInput: jsonEncode([
      'training.instructor.update', instructor, version, provider, nameAr,
      nameEn, nameFr, status,
    ]),
    mutate: (tx) async {
      final rows = await tx.execute(
        Sql.named('''
          UPDATE hr.training_instructor SET provider_id=CAST(@provider AS uuid),
            name_ar=@nameAr,name_en=@nameEn,name_fr=@nameFr,status=@status,
            version=version+1,updated_at=now()
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@id AS uuid)
            AND version=@version
          RETURNING id::text,provider_id::text,name_ar,name_en,name_fr,status,
            version,created_at::text,updated_at::text
        '''),
        parameters: {
          'company': company, 'id': instructor, 'version': version,
          'provider': provider, 'nameAr': nameAr, 'nameEn': nameEn,
          'nameFr': nameFr, 'status': status,
        },
      );
      if (rows.isEmpty) throw const OperationConflict();
      final result = _instructor(rows.single);
      await _event(
        tx, company, actor, instructor, 'instructor_changed',
        result['version'] as int,
      );
      return result;
    },
  );

  Future<void> _setActor(Session tx, String actor) async {
    await tx.execute(
      Sql.named("SELECT set_config('hr.actor_id',@actor,true)"),
      parameters: {'actor': actor},
    );
  }

  Future<void> _requireCatalogRead(
    Session tx,
    String actor,
    String company,
  ) async {
    await _setActor(tx, actor);
    final rows = await tx.execute(
      Sql.named('''
        SELECT EXISTS (SELECT 1 FROM hr.app_user u
          WHERE u.id=CAST(@actor AS uuid) AND u.disabled_at IS NULL)
          AND (hr.can_access(CAST(@company AS uuid),'training.read')
            OR hr.can_access(CAST(@company AS uuid),'training.manage')
            OR hr.can_access(CAST(@company AS uuid),'training.review')
            OR hr.training_can_access_any_branch(
              CAST(@company AS uuid),'training.read')
            OR hr.training_can_access_any_branch(
              CAST(@company AS uuid),'training.manage')
            OR hr.training_can_access_any_branch(
              CAST(@company AS uuid),'training.review'))
      '''),
      parameters: {'actor': actor, 'company': company},
    );
    if (rows.first[0] != true) throw const OperationDenied();
  }

  Future<void> _event(
    Session tx,
    String company,
    String actor,
    String instructor,
    String type,
    int version,
  ) async {
    await tx.execute(
      Sql.named('''
        INSERT INTO hr.training_event(company_id,instructor_id,actor_id,
          event_type,resource_version)
        VALUES(CAST(@company AS uuid),CAST(@instructor AS uuid),
          CAST(@actor AS uuid),@event,@version)
      '''),
      parameters: {
        'company': company, 'instructor': instructor, 'actor': actor,
        'event': type, 'version': version,
      },
    );
  }

  Map<String, dynamic> _instructor(ResultRow row) => {
    'id': row[0], 'provider_id': row[1], 'name_ar': row[2],
    'name_en': row[3], 'name_fr': row[4], 'status': row[5],
    'version': row[6], 'created_at': row[7], 'updated_at': row[8],
  };

  String _uuidV4() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes.map((v) => v.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0,8)}-${hex.substring(8,12)}-'
        '${hex.substring(12,16)}-${hex.substring(16,20)}-'
        '${hex.substring(20)}';
  }
}
