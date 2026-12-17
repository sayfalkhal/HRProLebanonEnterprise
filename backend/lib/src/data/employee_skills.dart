import 'dart:convert';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';

/// Company-scoped skills, explicit company-authored levels and employee history.
/// No default level names, numeric ranks or score semantics are assumed.
final class EmployeeSkills {
  EmployeeSkills(this.pool) : operations = IdempotentOperations(pool);

  static const _keyPattern = r'^[a-z0-9][a-z0-9._-]{0,63}$';
  static const _uuidPattern =
      r'^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$';
  static const _maxVersion = 2147483647;

  final Pool<void> pool;
  final IdempotentOperations operations;

  Future<Map<String, dynamic>> listCatalog({
    required String actor,
    required String company,
    String? query,
    bool includeArchived = false,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    final access = await tx.execute(
      Sql.named('''
        SELECT hr.can_access(CAST(@company AS uuid),'employee.read'),
          hr.can_access(CAST(@company AS uuid),'employee.manage')
      '''),
      parameters: {'company': company},
    );
    if (access.isEmpty ||
        (access.single[0] != true && access.single[1] != true) ||
        (includeArchived && access.single[1] != true)) {
      throw const OperationDenied();
    }
    final normalizedQuery = _queryValue(query);
    final rows = await tx.execute(
      Sql.named('''
        SELECT s.skill_id::text,s.company_id::text,s.skill_key,
          s.name_ar,s.name_en,s.name_fr,s.version,s.archived_at::text
        FROM hr.employee_skill s
        WHERE s.company_id=CAST(@company AS uuid)
          AND (@include_archived OR s.archived_at IS NULL)
          AND (@query IS NULL OR position(lower(@query) in lower(
            s.skill_key||' '||s.name_ar||' '||s.name_en||' '||s.name_fr))>0
            OR EXISTS (SELECT 1 FROM hr.employee_skill_level l
              WHERE l.company_id=s.company_id AND l.skill_id=s.skill_id
                AND (@include_archived OR l.archived_at IS NULL)
                AND position(lower(@query) in lower(l.level_key||' '||l.label))>0))
        ORDER BY s.skill_key,s.skill_id
        LIMIT 200
      '''),
      parameters: {
        'company': company,
        'include_archived': includeArchived,
        'query': normalizedQuery,
      },
    );
    final skillIds = [for (final row in rows) row[0] as String];
    final levelsBySkill = <String, List<Map<String, dynamic>>>{};
    if (skillIds.isNotEmpty) {
      final levelRows = await tx.execute(
        Sql.named('''
          SELECT l.skill_id::text,l.level_id::text,l.level_key,l.label,
            l.version,l.archived_at::text
          FROM hr.employee_skill_level l
          WHERE l.company_id=CAST(@company AS uuid)
            AND l.skill_id=ANY(CAST(@skill_ids AS uuid[]))
            AND (@include_archived OR l.archived_at IS NULL)
          ORDER BY l.skill_id,l.level_key,l.level_id
        '''),
        parameters: {
          'company': company,
          'skill_ids': skillIds,
          'include_archived': includeArchived,
        },
      );
      for (final row in levelRows) {
        (levelsBySkill[row[0] as String] ??= []).add({
          'id': row[1],
          'level_key': row[2],
          'label': row[3],
          'version': row[4],
          'archived_at': row[5],
        });
      }
    }
    return {
      'items': [
        for (final row in rows)
          {
            'id': row[0],
            'company_id': row[1],
            'skill_key': row[2],
            'name_ar': row[3],
            'name_en': row[4],
            'name_fr': row[5],
            'version': row[6],
            'archived_at': row[7],
            'levels': levelsBySkill[row[0]] ?? const <Map<String, dynamic>>[],
          },
      ],
    };
  });

  Future<Map<String, dynamic>> createSkill({
    required String actor,
    required String company,
    required String operation,
    required String skillKey,
    required String nameAr,
    required String nameEn,
    required String nameFr,
  }) {
    final key = _key(skillKey);
    final ar = _label(nameAr);
    final en = _label(nameEn);
    final fr = _label(nameFr);
    return operations.apply(
      actor: actor,
      company: company,
      operation: operation,
      permission: 'employee.manage',
      canonicalInput: jsonEncode([
        'employee_skill.create', key, ar, en, fr,
      ]),
      mutate: (tx) async {
        final rows = await tx.execute(
          Sql.named('''
            INSERT INTO hr.employee_skill(
              company_id,skill_key,name_ar,name_en,name_fr,created_by,
              updated_by,last_operation)
            VALUES(CAST(@company AS uuid),@key,@ar,@en,@fr,
              CAST(@actor AS uuid),CAST(@actor AS uuid),CAST(@operation AS uuid))
            RETURNING skill_id::text,company_id::text,skill_key,name_ar,name_en,
              name_fr,version,archived_at::text
          '''),
          parameters: {
            'company': company, 'key': key, 'ar': ar, 'en': en, 'fr': fr,
            'actor': actor, 'operation': operation,
          },
        );
        return {...rows.single.toColumnMap(), 'levels': <Map<String, dynamic>>[]};
      },
    );
  }

  Future<Map<String, dynamic>> updateSkill({
    required String actor,
    required String company,
    required String operation,
    required String skillId,
    required int version,
    String? skillKey,
    String? nameAr,
    String? nameEn,
    String? nameFr,
    bool archive = false,
  }) {
    final id = _uuid(skillId);
    final key = skillKey == null ? null : _key(skillKey);
    final ar = nameAr == null ? null : _label(nameAr);
    final en = nameEn == null ? null : _label(nameEn);
    final fr = nameFr == null ? null : _label(nameFr);
    if (version < 1 || version >= _maxVersion ||
        (archive && (key != null || ar != null || en != null || fr != null)) ||
        (!archive && key == null && ar == null && en == null && fr == null)) {
      throw const OperationConflict();
    }
    final input = <String, dynamic>{
      'skill_key': key, 'name_ar': ar, 'name_en': en, 'name_fr': fr,
      'archive': archive,
    };
    return operations.apply(
      actor: actor, company: company, operation: operation,
      permission: 'employee.manage',
      canonicalInput: jsonEncode(['employee_skill.update', id, version, input]),
      mutate: (tx) async {
        final before = await tx.execute(
          Sql.named('''
            SELECT skill_id FROM hr.employee_skill
            WHERE company_id=CAST(@company AS uuid)
              AND skill_id=CAST(@id AS uuid) AND version=@version
              AND archived_at IS NULL FOR UPDATE
          '''),
          parameters: {'company': company, 'id': id, 'version': version},
        );
        if (before.isEmpty) throw const OperationConflict();
        final set = <String>[
          'version=version+1', 'updated_by=CAST(@actor AS uuid)',
          'last_operation=CAST(@operation AS uuid)', 'updated_at=now()',
        ];
        final values = <String, Object?>{
          'company': company, 'id': id, 'version': version,
          'actor': actor, 'operation': operation,
        };
        if (archive) {
          set.add('archived_at=now()');
        } else {
          if (key != null) { set.add('skill_key=@key'); values['key'] = key; }
          if (ar != null) { set.add('name_ar=@ar'); values['ar'] = ar; }
          if (en != null) { set.add('name_en=@en'); values['en'] = en; }
          if (fr != null) { set.add('name_fr=@fr'); values['fr'] = fr; }
        }
        final rows = await tx.execute(
          Sql.named('''
            UPDATE hr.employee_skill SET ${set.join(',')}
            WHERE company_id=CAST(@company AS uuid)
              AND skill_id=CAST(@id AS uuid) AND version=@version
              AND archived_at IS NULL
            RETURNING skill_id::text,company_id::text,skill_key,name_ar,name_en,
              name_fr,version,archived_at::text
          '''),
          parameters: values,
        );
        if (rows.isEmpty) throw const OperationConflict();
        return {...rows.single.toColumnMap(), 'levels': <Map<String, dynamic>>[]};
      },
    );
  }

  Future<Map<String, dynamic>> createLevel({
    required String actor,
    required String company,
    required String operation,
    required String skillId,
    required String levelKey,
    required String label,
  }) {
    final skill = _uuid(skillId);
    final key = _key(levelKey);
    final levelLabel = _label(label);
    return operations.apply(
      actor: actor, company: company, operation: operation,
      permission: 'employee.manage',
      canonicalInput: jsonEncode([
        'employee_skill.level.create', skill, key, levelLabel,
      ]),
      mutate: (tx) async {
        final skillRows = await tx.execute(
          Sql.named('''
            SELECT skill_id FROM hr.employee_skill
            WHERE company_id=CAST(@company AS uuid)
              AND skill_id=CAST(@skill AS uuid) AND archived_at IS NULL
            FOR SHARE
          '''),
          parameters: {'company': company, 'skill': skill},
        );
        if (skillRows.isEmpty) throw const OperationConflict();
        final rows = await tx.execute(
          Sql.named('''
            INSERT INTO hr.employee_skill_level(
              company_id,skill_id,level_key,label,created_by,updated_by,last_operation)
            VALUES(CAST(@company AS uuid),CAST(@skill AS uuid),@key,@label,
              CAST(@actor AS uuid),CAST(@actor AS uuid),CAST(@operation AS uuid))
            RETURNING level_id::text,company_id::text,skill_id::text,
              level_key,label,version,archived_at::text
          '''),
          parameters: {
            'company': company, 'skill': skill, 'key': key, 'label': levelLabel,
            'actor': actor, 'operation': operation,
          },
        );
        return rows.single.toColumnMap();
      },
    );
  }

  Future<Map<String, dynamic>> updateLevel({
    required String actor,
    required String company,
    required String operation,
    required String skillId,
    required String levelId,
    required int version,
    String? levelKey,
    String? label,
    bool archive = false,
  }) {
    final skill = _uuid(skillId);
    final id = _uuid(levelId);
    final key = levelKey == null ? null : _key(levelKey);
    final levelLabel = label == null ? null : _label(label);
    if (version < 1 || version >= _maxVersion ||
        (archive && (key != null || levelLabel != null)) ||
        (!archive && key == null && levelLabel == null)) {
      throw const OperationConflict();
    }
    final input = {'level_key': key, 'label': levelLabel, 'archive': archive};
    return operations.apply(
      actor: actor, company: company, operation: operation,
      permission: 'employee.manage',
      canonicalInput: jsonEncode([
        'employee_skill.level.update', skill, id, version, input,
      ]),
      mutate: (tx) async {
        final before = await tx.execute(
          Sql.named('''
            SELECT level_id FROM hr.employee_skill_level
            WHERE company_id=CAST(@company AS uuid)
              AND skill_id=CAST(@skill AS uuid) AND level_id=CAST(@id AS uuid)
              AND version=@version AND archived_at IS NULL FOR UPDATE
          '''),
          parameters: {
            'company': company, 'skill': skill, 'id': id, 'version': version,
          },
        );
        if (before.isEmpty) throw const OperationConflict();
        final set = <String>[
          'version=version+1', 'updated_by=CAST(@actor AS uuid)',
          'last_operation=CAST(@operation AS uuid)', 'updated_at=now()',
        ];
        final values = <String, Object?>{
          'company': company, 'skill': skill, 'id': id, 'version': version,
          'actor': actor, 'operation': operation,
        };
        if (archive) {
          set.add('archived_at=now()');
        } else {
          if (key != null) { set.add('level_key=@key'); values['key'] = key; }
          if (levelLabel != null) {
            set.add('label=@label'); values['label'] = levelLabel;
          }
        }
        final rows = await tx.execute(
          Sql.named('''
            UPDATE hr.employee_skill_level SET ${set.join(',')}
            WHERE company_id=CAST(@company AS uuid)
              AND skill_id=CAST(@skill AS uuid) AND level_id=CAST(@id AS uuid)
              AND version=@version AND archived_at IS NULL
            RETURNING level_id::text,company_id::text,skill_id::text,
              level_key,label,version,archived_at::text
          '''),
          parameters: values,
        );
        if (rows.isEmpty) throw const OperationConflict();
        return rows.single.toColumnMap();
      },
    );
  }

  Future<Map<String, dynamic>> searchAssignments({
    required String actor,
    required String company,
    String? employee,
    String? skillId,
    String? branch,
    String? query,
    int limit = 100,
    int offset = 0,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    if (limit < 1 || limit > 200 || offset < 0 || offset > 100000) {
      throw const FormatException('Invalid employee skill page.');
    }
    final targetEmployee = employee == null ? null : _uuid(employee);
    final targetSkill = skillId == null ? null : _uuid(skillId);
    final targetBranch = branch == null ? null : _uuid(branch);
    final normalizedQuery = _queryValue(query);
    if (targetEmployee != null) {
      final access = await tx.execute(
        Sql.named('''
          SELECT hr.employee_has_access(CAST(@company AS uuid),
              CAST(@employee AS uuid),'employee.read')
            OR hr.employee_has_access(CAST(@company AS uuid),
              CAST(@employee AS uuid),'employee.manage')
        '''),
        parameters: {'company': company, 'employee': targetEmployee},
      );
      if (access.isEmpty || access.single[0] != true) {
        throw const OperationDenied();
      }
    } else if (targetBranch != null) {
      final access = await tx.execute(
        Sql.named('''
          SELECT hr.can_access_branch(CAST(@company AS uuid),
              CAST(@branch AS uuid),'employee.read')
            OR hr.can_access_branch(CAST(@company AS uuid),
              CAST(@branch AS uuid),'employee.manage')
        '''),
        parameters: {'company': company, 'branch': targetBranch},
      );
      if (access.isEmpty || access.single[0] != true) {
        throw const OperationDenied();
      }
    } else {
      final access = await tx.execute(
        Sql.named('''
          SELECT hr.can_access(CAST(@company AS uuid),'employee.read')
            OR hr.can_access(CAST(@company AS uuid),'employee.manage')
        '''),
        parameters: {'company': company},
      );
      if (access.isEmpty || access.single[0] != true) {
        throw const OperationDenied();
      }
    }
    if (targetEmployee != null && targetBranch != null) {
      final access = await tx.execute(
        Sql.named('''
          SELECT hr.can_access_branch(CAST(@company AS uuid),
            CAST(@branch AS uuid),'employee.read')
            OR hr.can_access_branch(CAST(@company AS uuid),
            CAST(@branch AS uuid),'employee.manage')
        '''),
        parameters: {'company': company, 'branch': targetBranch},
      );
      if (access.isEmpty || access.single[0] != true) {
        throw const OperationDenied();
      }
    }
    final rows = await tx.execute(
      Sql.named('''
        SELECT a.assignment_id::text,a.employee_id::text,a.skill_id::text,
          s.skill_key,s.name_ar,s.name_en,s.name_fr,a.level_id::text,
          l.level_key,l.label,a.active,a.version,a.updated_by::text,
          a.last_operation::text,a.updated_at::text,e.branch_id::text
        FROM hr.employee_skill_assignment a
        JOIN hr.employee_skill s ON s.company_id=a.company_id
          AND s.skill_id=a.skill_id
        LEFT JOIN hr.employee_skill_level l ON l.company_id=a.company_id
          AND l.skill_id=a.skill_id AND l.level_id=a.level_id
        JOIN hr.employee e ON e.company_id=a.company_id AND e.id=a.employee_id
        WHERE a.company_id=CAST(@company AS uuid) AND a.active
          AND e.archived_at IS NULL
          AND (@employee IS NULL OR a.employee_id=CAST(@employee AS uuid))
          AND (@skill_id IS NULL OR a.skill_id=CAST(@skill_id AS uuid))
          AND (@branch IS NULL OR e.branch_id=CAST(@branch AS uuid))
          AND (@query IS NULL OR position(lower(@query) in lower(
            s.skill_key||' '||s.name_ar||' '||s.name_en||' '||s.name_fr||' '
            ||COALESCE(l.level_key,'')||' '||COALESCE(l.label,'')))>0)
          AND hr.employee_has_access(a.company_id,a.employee_id,'employee.read')
        ORDER BY s.skill_key,a.employee_id,a.assignment_id
        LIMIT @limit OFFSET @offset
      '''),
      parameters: {
        'company': company, 'employee': targetEmployee,
        'skill_id': targetSkill, 'branch': targetBranch,
        'query': normalizedQuery, 'limit': limit, 'offset': offset,
      },
    );
    return {
      'items': [
        for (final row in rows)
          {
            'assignment_id': row[0], 'employee_id': row[1], 'skill_id': row[2],
            'skill_key': row[3], 'name_ar': row[4], 'name_en': row[5],
            'name_fr': row[6], 'level_id': row[7], 'level_key': row[8],
            'level_label': row[9], 'active': row[10], 'version': row[11],
            'updated_by': row[12], 'operation_id': row[13],
            'updated_at': row[14], 'branch_id': row[15],
          },
      ],
      'limit': limit,
      'offset': offset,
    };
  });

  Future<Map<String, dynamic>> history({
    required String actor,
    required String company,
    required String employee,
    String? skillId,
    int limit = 100,
    int offset = 0,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    if (limit < 1 || limit > 500 || offset < 0 || offset > 100000) {
      throw const FormatException('Invalid employee skill history page.');
    }
    final employeeId = _uuid(employee);
    final targetSkill = skillId == null ? null : _uuid(skillId);
    final access = await tx.execute(
      Sql.named('''
        SELECT hr.can_access(CAST(@company AS uuid),'employee.read')
          OR hr.can_access(CAST(@company AS uuid),'employee.manage')
          OR hr.employee_has_access(CAST(@company AS uuid),
              CAST(@employee AS uuid),'employee.read')
          OR hr.employee_has_access(CAST(@company AS uuid),
              CAST(@employee AS uuid),'employee.manage')
      '''),
      parameters: {'company': company, 'employee': employeeId},
    );
    if (access.isEmpty || access.single[0] != true) {
      throw const OperationDenied();
    }
    final rows = await tx.execute(
      Sql.named('''
        SELECT event_id::text,assignment_id::text,skill_id::text,version,
          event_type,skill_key,skill_name_ar,skill_name_en,skill_name_fr,
          old_level_id::text,old_level_key,old_level_label,
          new_level_id::text,new_level_key,new_level_label,
          actor_id::text,operation_id::text,occurred_at::text
        FROM hr.employee_skill_event
        WHERE company_id=CAST(@company AS uuid)
          AND employee_id=CAST(@employee AS uuid)
          AND (@skill_id IS NULL OR skill_id=CAST(@skill_id AS uuid))
        ORDER BY occurred_at DESC,event_id DESC,version DESC
        LIMIT @limit OFFSET @offset
      '''),
      parameters: {
        'company': company, 'employee': employeeId, 'skill_id': targetSkill,
        'limit': limit, 'offset': offset,
      },
    );
    return {
      'items': rows.map((row) => row.toColumnMap()).toList(),
      'limit': limit,
      'offset': offset,
    };
  });

  Future<Map<String, dynamic>> setAssignment({
    required String actor,
    required String company,
    required String employee,
    required String skillId,
    required String? levelId,
    required int expectedVersion,
    required String operation,
  }) {
    final employeeId = _uuid(employee);
    final skill = _uuid(skillId);
    final level = levelId == null ? null : _uuid(levelId);
    if (expectedVersion < 0 || expectedVersion >= _maxVersion) {
      throw const OperationConflict();
    }
    return operations.apply(
      actor: actor, company: company, operation: operation,
      permission: 'employee.manage',
      scopePermissions: const ['employee.manage'],
      scopeEmployee: employeeId,
      canonicalInput: jsonEncode([
        'employee_skill.assignment', employeeId, skill, level, expectedVersion,
      ]),
      mutate: (tx) async {
        final employeeRows = await tx.execute(
          Sql.named('''
            SELECT archived_at IS NULL FROM hr.employee
            WHERE company_id=CAST(@company AS uuid)
              AND id=CAST(@employee AS uuid)
            FOR UPDATE
          '''),
          parameters: {'company': company, 'employee': employeeId},
        );
        if (employeeRows.isEmpty ||
            (level != null && employeeRows.single[0] != true)) {
          throw const OperationConflict();
        }
        final current = await tx.execute(
          Sql.named('''
            SELECT assignment_id::text,level_id::text,active,version
            FROM hr.employee_skill_assignment
            WHERE company_id=CAST(@company AS uuid)
              AND employee_id=CAST(@employee AS uuid)
              AND skill_id=CAST(@skill AS uuid) FOR UPDATE
          '''),
          parameters: {
            'company': company, 'employee': employeeId, 'skill': skill,
          },
        );
        final active = level != null;
        if (current.isEmpty) {
          if (expectedVersion != 0 || !active) throw const OperationConflict();
          final available = await _requireActiveLevel(
            tx, company: company, skill: skill, level: level,
          );
          if (!available) throw const OperationConflict();
          await tx.execute(
            Sql.named('''
              INSERT INTO hr.employee_skill_assignment(
                company_id,employee_id,skill_id,level_id,active,version,
                updated_by,last_operation)
              VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),
                CAST(@skill AS uuid),CAST(@level AS uuid),true,1,
                CAST(@actor AS uuid),CAST(@operation AS uuid))
            '''),
            parameters: {
              'company': company, 'employee': employeeId, 'skill': skill,
              'level': level, 'actor': actor, 'operation': operation,
            },
          );
        } else {
          final row = current.single;
          if (row[3] != expectedVersion || expectedVersion == 0) {
            throw const OperationConflict();
          }
          final wasActive = row[2] == true;
          if (active && wasActive && row[1] == level) {
            throw const OperationConflict();
          }
          if (!active && !wasActive) throw const OperationConflict();
          if (active && !await _requireActiveLevel(
            tx, company: company, skill: skill, level: level,
          )) {
            throw const OperationConflict();
          }
          final updated = await tx.execute(
            Sql.named('''
              UPDATE hr.employee_skill_assignment
              SET level_id=CAST(@level AS uuid),active=@active,
                version=version+1,updated_by=CAST(@actor AS uuid),
                last_operation=CAST(@operation AS uuid),updated_at=now()
              WHERE company_id=CAST(@company AS uuid)
                AND employee_id=CAST(@employee AS uuid)
                AND skill_id=CAST(@skill AS uuid) AND version=@version
              RETURNING assignment_id
            '''),
            parameters: {
              'company': company, 'employee': employeeId, 'skill': skill,
              'level': level, 'active': active, 'actor': actor,
              'operation': operation, 'version': expectedVersion,
            },
          );
          if (updated.isEmpty) throw const OperationConflict();
        }
        final rows = await tx.execute(
          Sql.named('''
            SELECT a.assignment_id::text,a.employee_id::text,a.skill_id::text,
              s.skill_key,s.name_ar,s.name_en,s.name_fr,a.level_id::text,
              l.level_key,l.label,a.active,a.version,a.updated_by::text,
              a.last_operation::text,a.updated_at::text,e.branch_id::text
            FROM hr.employee_skill_assignment a
            JOIN hr.employee_skill s ON s.company_id=a.company_id
              AND s.skill_id=a.skill_id
            LEFT JOIN hr.employee_skill_level l ON l.company_id=a.company_id
              AND l.skill_id=a.skill_id AND l.level_id=a.level_id
            JOIN hr.employee e ON e.company_id=a.company_id AND e.id=a.employee_id
            WHERE a.company_id=CAST(@company AS uuid)
              AND a.employee_id=CAST(@employee AS uuid)
              AND a.skill_id=CAST(@skill AS uuid)
          '''),
          parameters: {
            'company': company, 'employee': employeeId, 'skill': skill,
          },
        );
        if (rows.isEmpty) throw const OperationConflict();
        return rows.single.toColumnMap();
      },
    );
  }

  Future<bool> _requireActiveLevel(
    Session tx, {
    required String company,
    required String skill,
    required String? level,
  }) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT EXISTS (
          SELECT 1 FROM hr.employee_skill s
          JOIN hr.employee_skill_level l ON l.company_id=s.company_id
            AND l.skill_id=s.skill_id
          WHERE s.company_id=CAST(@company AS uuid)
            AND s.skill_id=CAST(@skill AS uuid)
            AND l.level_id=CAST(@level AS uuid)
            AND s.archived_at IS NULL AND l.archived_at IS NULL)
      '''),
      parameters: {'company': company, 'skill': skill, 'level': level},
    );
    return rows.isNotEmpty && rows.single[0] == true;
  }

  Future<void> _actor(Session tx, String actor) async {
    await tx.execute(
      Sql.named("SELECT set_config('hr.actor_id',@actor,true)"),
      parameters: {'actor': actor},
    );
  }

  static String _key(String value) {
    if (value != value.trim() || value != value.toLowerCase() ||
        !RegExp(_keyPattern).hasMatch(value)) {
      throw const FormatException('Skill keys must be canonical slugs.');
    }
    return value;
  }

  static String _label(String value) {
    final trimmed = value.trim();
    if (trimmed.isEmpty || trimmed.runes.length > 160) {
      throw const FormatException('Skill labels must contain 1 to 160 characters.');
    }
    return trimmed;
  }

  static String? _queryValue(String? value) {
    if (value == null) return null;
    final normalized = value.trim();
    if (normalized.runes.length > 160 || utf8.encode(normalized).length > 160 ||
        normalized.contains('\u0000')) {
      throw const FormatException('Skill search query is too long or invalid.');
    }
    return normalized.isEmpty ? null : normalized;
  }

  static String _uuid(String value) {
    final normalized = value.toLowerCase();
    if (!RegExp(_uuidPattern).hasMatch(normalized)) {
      throw const FormatException('Invalid UUID.');
    }
    return normalized;
  }
}
