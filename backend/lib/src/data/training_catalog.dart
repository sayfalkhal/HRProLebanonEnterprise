import 'dart:convert';
import 'dart:math';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';

final class TrainingCatalog {
  TrainingCatalog(this.pool) : operations = IdempotentOperations(pool);

  final Pool<void> pool;
  final IdempotentOperations operations;

  Future<Map<String, bool>> capabilities({
    required String actor,
    required String company,
  }) => pool.runTx((tx) async {
    await tx.execute(
      Sql.named("SELECT set_config('hr.actor_id',@actor,true)"),
      parameters: {'actor': actor},
    );
    final rows = await tx.execute(
      Sql.named('''
        SELECT EXISTS (SELECT 1 FROM hr.app_user u
            WHERE u.id=CAST(@actor AS uuid) AND u.disabled_at IS NULL),
          hr.can_access(CAST(@company AS uuid),'training.read'),
          hr.can_access(CAST(@company AS uuid),'training.manage'),
          hr.can_access(CAST(@company AS uuid),'training.enroll'),
          hr.can_access(CAST(@company AS uuid),'training.attendance'),
          hr.can_access(CAST(@company AS uuid),'training.review'),
          hr.can_access(CAST(@company AS uuid),'training.export')
      '''),
      parameters: {'actor': actor, 'company': company},
    );
    final row = rows.first;
    return {
      'can_read': row[0] == true && row[1] == true,
      'can_manage': row[0] == true && row[2] == true,
      'can_enroll': row[0] == true && row[3] == true,
      'can_record_attendance': row[0] == true && row[4] == true,
      'can_review': row[0] == true && row[5] == true,
      'can_export': row[0] == true && row[6] == true,
    };
  });

  Future<List<Map<String, dynamic>>> providers({
    required String actor,
    required String company,
  }) => pool.runTx((tx) async {
    await _requireAccess(tx, actor, company, 'training.read');
    final rows = await tx.execute(
      Sql.named('''
        SELECT id::text,name_ar,name_en,name_fr,status,version,
          created_at::text,updated_at::text
        FROM hr.training_provider
        WHERE company_id=CAST(@company AS uuid)
        ORDER BY name_en,id
      '''),
      parameters: {'company': company},
    );
    return [
      for (final row in rows)
        {
          'id': row[0], 'name_ar': row[1], 'name_en': row[2],
          'name_fr': row[3], 'status': row[4], 'version': row[5],
          'created_at': row[6], 'updated_at': row[7],
        },
    ];
  });

  Future<Map<String, dynamic>> createProvider({
    required String actor,
    required String company,
    required String operation,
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
      'training.provider.create', nameAr, nameEn, nameFr, status,
    ]),
    mutate: (tx) async {
      final id = _uuidV4();
      final inserted = await tx.execute(
        Sql.named('''
          INSERT INTO hr.training_provider(company_id,id,name_ar,name_en,
            name_fr,status,created_by)
          VALUES(CAST(@company AS uuid),CAST(@id AS uuid),@nameAr,@nameEn,
            @nameFr,@status,CAST(@actor AS uuid))
          RETURNING created_at::text,updated_at::text
        '''),
        parameters: {
          'company': company, 'id': id, 'nameAr': nameAr, 'nameEn': nameEn,
          'nameFr': nameFr, 'status': status, 'actor': actor,
        },
      );
      await _event(tx, company, actor, 'provider_id', id, 'provider_created', 1);
      return {
        'id': id, 'name_ar': nameAr, 'name_en': nameEn, 'name_fr': nameFr,
        'status': status, 'version': 1,
        'created_at': inserted.first[0], 'updated_at': inserted.first[1],
      };
    },
  );

  Future<Map<String, dynamic>> updateProvider({
    required String actor,
    required String company,
    required String provider,
    required String operation,
    required int version,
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
      'training.provider.update', provider, version, nameAr, nameEn, nameFr,
      status,
    ]),
    mutate: (tx) async {
      final rows = await tx.execute(
        Sql.named('''
          UPDATE hr.training_provider SET name_ar=@nameAr,name_en=@nameEn,
            name_fr=@nameFr,status=@status,version=version+1,updated_at=now()
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@id AS uuid)
            AND version=@version
          RETURNING id::text,name_ar,name_en,name_fr,status,version,
            created_at::text,updated_at::text
        '''),
        parameters: {
          'company': company, 'id': provider, 'version': version,
          'nameAr': nameAr, 'nameEn': nameEn, 'nameFr': nameFr,
          'status': status,
        },
      );
      if (rows.isEmpty) throw const OperationConflict();
      await _event(
        tx, company, actor, 'provider_id', provider, 'provider_changed',
        rows.first[5] as int,
      );
      final row = rows.first;
      return {
        'id': row[0], 'name_ar': row[1], 'name_en': row[2],
        'name_fr': row[3], 'status': row[4], 'version': row[5],
        'created_at': row[6], 'updated_at': row[7],
      };
    },
  );

  Future<List<Map<String, dynamic>>> courses({
    required String actor,
    required String company,
  }) => pool.runTx((tx) async {
    await _requireAccess(tx, actor, company, 'training.read');
    final rows = await tx.execute(
      Sql.named('''
        SELECT id::text,provider_id::text,code,name_ar,name_en,name_fr,
          description_ar,description_en,description_fr,status,version,
          created_at::text,updated_at::text,training_type,
          (hr.can_access(company_id,'training.manage') AND training_type IS NULL
            AND NOT EXISTS (SELECT 1 FROM hr.training_session s
              WHERE s.company_id=training_course.company_id
                AND s.course_id=training_course.id)
            AND NOT EXISTS (SELECT 1 FROM hr.training_result r
              JOIN hr.training_session s
                ON s.company_id=r.company_id AND s.id=r.session_id
              WHERE s.company_id=training_course.company_id
                AND s.course_id=training_course.id)) AS can_set_type
        FROM hr.training_course
        WHERE company_id=CAST(@company AS uuid)
        ORDER BY name_en,id
      '''),
      parameters: {'company': company},
    );
    return [for (final row in rows) _course(row)];
  });

  Future<Map<String, dynamic>> createCourse({
    required String actor,
    required String company,
    required String operation,
    required String? provider,
    required String? code,
    required String nameAr,
    required String nameEn,
    required String nameFr,
    required String? descriptionAr,
    required String? descriptionEn,
    required String? descriptionFr,
    required String status,
    required String trainingType,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'training.manage',
    canonicalInput: jsonEncode([
      'training.course.create', provider, code, nameAr, nameEn, nameFr,
      descriptionAr, descriptionEn, descriptionFr, status, trainingType,
    ]),
    mutate: (tx) async {
      final id = _uuidV4();
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.training_course(company_id,id,provider_id,code,
            name_ar,name_en,name_fr,description_ar,description_en,
            description_fr,status,training_type,created_by)
          VALUES(CAST(@company AS uuid),CAST(@id AS uuid),
            CAST(@provider AS uuid),@code,@nameAr,@nameEn,@nameFr,
            @descriptionAr,@descriptionEn,@descriptionFr,@status,@trainingType,
            CAST(@actor AS uuid))
        '''),
        parameters: {
          'company': company, 'id': id, 'provider': provider, 'code': code,
          'nameAr': nameAr, 'nameEn': nameEn, 'nameFr': nameFr,
          'descriptionAr': descriptionAr, 'descriptionEn': descriptionEn,
          'descriptionFr': descriptionFr, 'status': status,
          'trainingType': trainingType, 'actor': actor,
        },
      );
      await _event(tx, company, actor, 'course_id', id, 'course_created', 1);
      final rows = await tx.execute(
        Sql.named('''
          SELECT id::text,provider_id::text,code,name_ar,name_en,name_fr,
            description_ar,description_en,description_fr,status,version,
            created_at::text,updated_at::text,training_type,false AS can_set_type
          FROM hr.training_course
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@id AS uuid)
        '''),
        parameters: {'company': company, 'id': id},
      );
      return _course(rows.single);
    },
  );

  Future<Map<String, dynamic>> setCourseTypeOnce({
    required String actor,
    required String company,
    required String course,
    required String operation,
    required int version,
    required String trainingType,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'training.manage',
    canonicalInput: jsonEncode([
      'training.course.set_type_once', course, version, trainingType,
    ]),
    mutate: (tx) async {
      final locked = await tx.execute(
        Sql.named('''
          SELECT version,training_type FROM hr.training_course
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@course AS uuid)
          FOR UPDATE
        '''),
        parameters: {'company': company,'course': course},
      );
      if (locked.isEmpty || locked.single[0] != version ||
          locked.single[1] != null) throw const OperationConflict();
      final existing = await tx.execute(
        Sql.named('''
          SELECT EXISTS (SELECT 1 FROM hr.training_session s
            WHERE s.company_id=CAST(@company AS uuid)
              AND s.course_id=CAST(@course AS uuid))
            OR EXISTS (SELECT 1 FROM hr.training_result r
              JOIN hr.training_session s
                ON s.company_id=r.company_id AND s.id=r.session_id
              WHERE s.company_id=CAST(@company AS uuid)
                AND s.course_id=CAST(@course AS uuid))
        '''),
        parameters: {'company': company,'course': course},
      );
      if (existing.single[0] == true) throw const OperationConflict();
      final rows = await tx.execute(
        Sql.named('''
          UPDATE hr.training_course SET training_type=@trainingType,
            version=version+1,last_changed_by=CAST(@actor AS uuid),updated_at=now()
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@course AS uuid)
            AND version=@version AND training_type IS NULL
          RETURNING id::text,provider_id::text,code,name_ar,name_en,name_fr,
            description_ar,description_en,description_fr,status,version,
            created_at::text,updated_at::text,training_type,false AS can_set_type
        '''),
        parameters: {
          'company': company,'course': course,'version': version,
          'trainingType': trainingType,'actor': actor,
        },
      );
      if (rows.isEmpty) throw const OperationConflict();
      await _event(tx, company, actor, 'course_id', course, 'course_changed',
        rows.single[10] as int);
      return _course(rows.single);
    },
  );

  Future<void> _event(
    Session tx,
    String company,
    String actor,
    String idColumn,
    String id,
    String eventType,
    int version,
  ) async {
    const columns = {
      'provider_id', 'instructor_id', 'course_id', 'session_id',
      'registration_id', 'result_id',
    };
    if (!columns.contains(idColumn)) throw ArgumentError('Invalid event target');
    await tx.execute(
      Sql.named('''
        INSERT INTO hr.training_event(company_id,$idColumn,actor_id,event_type,
          resource_version)
        VALUES(CAST(@company AS uuid),CAST(@id AS uuid),CAST(@actor AS uuid),
          @event,@version)
      '''),
      parameters: {
        'company': company, 'id': id, 'actor': actor, 'event': eventType,
        'version': version,
      },
    );
  }

  Future<void> _requireAccess(
    Session tx,
    String actor,
    String company,
    String permission,
  ) async {
    await tx.execute(
      Sql.named("SELECT set_config('hr.actor_id',@actor,true)"),
      parameters: {'actor': actor},
    );
    final rows = await tx.execute(
      Sql.named('''
        SELECT EXISTS (SELECT 1 FROM hr.app_user u
          WHERE u.id=CAST(@actor AS uuid) AND u.disabled_at IS NULL)
          AND (hr.can_access(CAST(@company AS uuid),@permission)
            OR (@permission='training.read' AND (
              hr.can_access(CAST(@company AS uuid),'training.manage')
              OR hr.can_access(CAST(@company AS uuid),'training.review')))
      '''),
      parameters: {'actor': actor, 'company': company, 'permission': permission},
    );
    if (rows.first[0] != true) throw const OperationDenied();
  }

  Map<String, dynamic> _course(ResultRow row) => {
    'id': row[0], 'provider_id': row[1], 'code': row[2],
    'name_ar': row[3], 'name_en': row[4], 'name_fr': row[5],
    'description_ar': row[6], 'description_en': row[7],
    'description_fr': row[8], 'status': row[9], 'version': row[10],
    'created_at': row[11], 'updated_at': row[12],
    'training_type': row[13], 'can_set_type': row[14],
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
