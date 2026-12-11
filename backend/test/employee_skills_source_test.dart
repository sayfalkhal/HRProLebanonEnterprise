import 'dart:io';

import 'package:test/test.dart';

String _section(String source, String start, String end) {
  final first = source.indexOf(start);
  expect(first, isNonNegative, reason: 'missing source start: $start');
  final last = source.indexOf(end, first + start.length);
  expect(last, greaterThan(first), reason: 'missing source boundary: $end');
  return source.substring(first, last);
}

void _expectBefore(String source, String first, String second) {
  final firstIndex = source.indexOf(first);
  final secondIndex = source.indexOf(second, firstIndex + first.length);
  expect(firstIndex, isNonNegative, reason: 'missing source token: $first');
  expect(secondIndex, greaterThan(firstIndex), reason: '$second must follow $first');
}

String _withoutLineComments(String source) => source
    .split('\n')
    .where((line) => !line.trimLeft().startsWith('--') &&
        !line.trimLeft().startsWith('//'))
    .join('\n');

void main() {
  final migration = File('../db/migrations/175_employee_skills.sql')
      .readAsStringSync();
  final data = File('lib/src/data/employee_skills.dart').readAsStringSync();
  final request = File('lib/src/infrastructure/employee_skills_request.dart')
      .readAsStringSync();

  final skillTable = _section(
    migration,
    'CREATE TABLE hr.employee_skill (',
    'CREATE TABLE hr.employee_skill_level (',
  );
  final levelTable = _section(
    migration,
    'CREATE TABLE hr.employee_skill_level (',
    'CREATE TABLE hr.employee_skill_catalog_event (',
  );
  final assignmentTable = _section(
    migration,
    'CREATE TABLE hr.employee_skill_assignment (',
    'CREATE TABLE hr.employee_skill_event (',
  );
  final catalogEventTable = _section(
    migration,
    'CREATE TABLE hr.employee_skill_catalog_event (',
    'CREATE TABLE hr.employee_skill_assignment (',
  );
  final assignmentEventTable = _section(
    migration,
    'CREATE TABLE hr.employee_skill_event (',
    'CREATE INDEX employee_skill_event_history_idx',
  );
  final history = _section(
    data,
    'Future<Map<String, dynamic>> history(',
    'Future<Map<String, dynamic>> setAssignment(',
  );
  final assignment = _section(
    data,
    'Future<Map<String, dynamic>> setAssignment(',
    'Future<bool> _requireActiveLevel(',
  );
  final catalogRead = _section(
    data,
    'Future<Map<String, dynamic>> listCatalog(',
    'Future<Map<String, dynamic>> createSkill(',
  );
  final search = _section(
    data,
    'Future<Map<String, dynamic>> searchAssignments(',
    'Future<Map<String, dynamic>> history(',
  );
  final skillUpdate = _section(
    data,
    'Future<Map<String, dynamic>> updateSkill(',
    'Future<Map<String, dynamic>> createLevel(',
  );
  final levelUpdate = _section(
    data,
    'Future<Map<String, dynamic>> updateLevel(',
    'Future<Map<String, dynamic>> searchAssignments(',
  );

  group('F17 employee skills source contract (NOT RUN)', () {
    test('normalized company catalog and level keys reject duplicates', () {
      expect(skillTable, contains('skill_key=btrim(skill_key)'));
      expect(skillTable, contains('skill_key=lower(skill_key)'));
      expect(skillTable, contains("'^[a-z0-9][a-z0-9._-]{0,63}$'"));
      expect(skillTable, contains('UNIQUE(company_id,skill_key)'));
      expect(levelTable, contains('level_key=btrim(level_key)'));
      expect(levelTable, contains('level_key=lower(level_key)'));
      expect(levelTable, contains('UNIQUE(company_id,skill_id,level_key)'));
      expect(levelTable, isNot(contains('level_key text NOT NULL DEFAULT')));
      expect(levelTable, isNot(contains('level_rank')));
      expect(levelTable, isNot(contains('score')));
      expect(request, contains("'P0409' || '23505'"));
      expect(request, contains("'error': 'employee_skill_conflict'"));
    });

    test('one current employee-skill row prevents duplicate or conflicting assignments', () {
      expect(assignmentTable, contains('UNIQUE(company_id,employee_id,skill_id)'));
      expect(assignmentTable, contains('FOREIGN KEY(company_id,employee_id)'));
      expect(assignmentTable, contains('REFERENCES hr.employee(company_id,id)'));
      expect(assignmentTable, contains('FOREIGN KEY(company_id,skill_id)'));
      expect(assignmentTable, contains('FOREIGN KEY(company_id,skill_id,level_id)'));
      expect(assignmentTable, contains(
        'CHECK ((active AND level_id IS NOT NULL) OR (NOT active AND level_id IS NULL))',
      ));
      expect(assignment, contains('WHERE company_id=CAST(@company AS uuid)'));
      expect(assignment, contains('AND employee_id=CAST(@employee AS uuid)'));
      expect(assignment, contains('AND skill_id=CAST(@skill AS uuid) FOR UPDATE'));
      expect(assignment, contains('expectedVersion'));
      expect(assignment, contains('operation: operation'));
      expect(assignment, contains('FOR UPDATE'));
      expect(assignment, contains('if (current.isEmpty)'));
      expect(assignment, contains('if (expectedVersion != 0 || !active)'));
      expect(assignment, contains('if (active && wasActive && row[1] == level)'));
      expect(assignment, contains('FROM hr.employee'));
      expect(assignment, contains('AND id=CAST(@employee AS uuid) AND archived_at IS NULL'));
      _expectBefore(assignment, 'FROM hr.employee', 'FOR UPDATE');
      expect(assignment, contains('_requireActiveLevel('));
      expect(assignment, contains('employeeRows.isEmpty'));
    });

    test('all catalog, assignment and history tables are company scoped by RLS', () {
      for (final table in [
        'employee_skill',
        'employee_skill_level',
        'employee_skill_catalog_event',
        'employee_skill_assignment',
        'employee_skill_event',
      ]) {
        expect(migration, contains(
          'ALTER TABLE hr.$table ENABLE ROW LEVEL SECURITY',
        ));
      }
      expect(migration, contains("hr.can_access(company_id,'employee.read')"));
      expect(migration, contains("hr.can_access(company_id,'employee.manage')"));
      expect(migration, contains(
        "hr.employee_has_access(company_id,employee_id,'employee.read')",
      ));
      expect(migration, contains(
        "hr.employee_has_access(company_id,employee_id,'employee.manage')",
      ));
      expect(data, contains('WHERE company_id=CAST(@company AS uuid)'));
      expect(data, contains('employee.read'));
      expect(data, contains('employee.manage'));
      expect(request, contains("'employee_id', 'skill_id', 'branch_id'"));
      expect(request, contains('branch: _uuidQuery(query[\'branch_id\']'));
      expect(search, contains('hr.can_access_branch('));
      expect(search, contains('e.branch_id=CAST(@branch AS uuid)'));
      expect(search, contains('hr.employee_has_access(a.company_id,a.employee_id'));
      expect(history, contains('WHERE company_id=CAST(@company AS uuid)'));
      expect(history, contains('AND employee_id=CAST(@employee AS uuid)'));
    });

    test('catalog and assignment changes are versioned and idempotent', () {
      for (final guard in [
        'guard_employee_skill_catalog',
        'guard_employee_skill_level_catalog',
        'guard_employee_skill_assignment',
      ]) {
        expect(migration, contains('CREATE FUNCTION hr.$guard()'));
      }
      expect(migration, contains('NEW.version<>OLD.version+1'));
      expect(migration, contains('NEW.last_operation IS DISTINCT FROM operation'));
      expect(data, contains('IdempotentOperations(pool)'));
      expect(data, contains('operations.apply('));
      expect(data, contains('canonicalInput: jsonEncode(['));
      expect(data, contains('version=@version'));
      expect(data, contains('static const _maxVersion = 2147483647'));
      expect(data, contains('version >= _maxVersion'));
      expect(data, contains('expectedVersion >= _maxVersion'));
      expect(data, contains('throw const OperationConflict()'));
      expect(skillUpdate, contains('version=@version'));
      expect(levelUpdate, contains('version=@version'));
      expect(skillUpdate, contains('archived_at IS NULL FOR UPDATE'));
      expect(levelUpdate, contains('archived_at IS NULL FOR UPDATE'));
      _expectBefore(skillUpdate, 'FOR UPDATE', 'UPDATE hr.employee_skill SET');
      _expectBefore(levelUpdate, 'FOR UPDATE', 'UPDATE hr.employee_skill_level SET');
      expect(assignment, contains('scopePermissions: const [\'employee.manage\']'));
      expect(assignment, contains('scopeEmployee: employeeId'));
      expect(catalogRead, contains('access.isEmpty'));
      expect(catalogRead, contains('throw const OperationDenied()'));
      expect(catalogRead, contains('levelsBySkill'));
      expect(catalogRead, contains("'levels': levelsBySkill[row[0]]"));
      expect(catalogRead, contains('includeArchived && access.single[1] != true'));
      expect(catalogRead, contains('AND (@include_archived OR s.archived_at IS NULL)'));
      expect(data, contains('return rows.isNotEmpty && rows.single[0] == true'));
      expect(search, contains('access.isEmpty'));
      expect(search, contains('throw const OperationDenied()'));
    });

    test('each catalog and assignment version has immutable actor-operation history', () {
      expect(catalogEventTable, contains('UNIQUE(company_id,entity_kind,subject_id,version)'));
      expect(catalogEventTable, contains('UNIQUE(company_id,entity_kind,subject_id,operation_id)'));
      expect(assignmentEventTable, contains('UNIQUE(company_id,assignment_id,version)'));
      expect(assignmentEventTable, contains('UNIQUE(company_id,assignment_id,operation_id)'));
      expect(migration, contains('employee skill events are append only'));
      expect(migration, contains('skill catalogue events are append only'));
      expect(migration, contains('BEFORE UPDATE OR DELETE OR TRUNCATE ON hr.employee_skill_event'));
      expect(migration, contains('BEFORE UPDATE OR DELETE OR TRUNCATE ON hr.employee_skill_catalog_event'));
      expect(migration, contains('employee skill event does not match assignment version'));
      expect(migration, contains('skill assignment version lacks its history event'));
      expect(migration, contains('skill version lacks its catalogue event'));
      expect(migration, contains('skill level version lacks its catalogue event'));
      expect(migration, contains(
        'REVOKE INSERT,UPDATE,DELETE ON hr.employee_skill_event FROM PUBLIC,hr_app',
      ));
      expect(migration, contains(
        'REVOKE INSERT,UPDATE,DELETE ON hr.employee_skill_catalog_event FROM PUBLIC,hr_app',
      ));
      expect(migration, contains('DEFERRABLE INITIALLY DEFERRED'));
      expect(migration, contains('AFTER INSERT OR UPDATE ON hr.employee_skill_assignment'));
      expect(migration, contains('AFTER INSERT OR UPDATE ON hr.employee_skill'));
      expect(migration, contains('AFTER INSERT OR UPDATE ON hr.employee_skill_level'));
      expect(RegExp(
        r'FOR EACH STATEMENT EXECUTE FUNCTION\s+hr\.guard_employee_skill_event_append_only\(\)',
      ).hasMatch(migration), isTrue);
      expect(data, contains('operations.apply('));
      expect(migration, contains('employee_skill_catalog_event_write'));
      expect(migration, contains('employee_skill_level_catalog_event_write'));
      expect(migration, contains('employee_skill_assignment_event'));
    });

    test('removal keeps the assignment row and records its previous level snapshot', () {
      expect(assignmentTable, contains('active boolean NOT NULL DEFAULT true'));
      expect(migration, contains('skill assignments are retained as history'));
      expect(migration, contains("kind:='removed'"));
      expect(migration, contains('prior_level_id:=OLD.level_id'));
      expect(migration, contains('old_level_key,old_level_label'));
      expect(request, contains("fields['level_id'] == null"));
      expect(assignment, contains('final active = level != null'));
      expect(assignment, contains('active=@active'));
      expect(data, isNot(contains('DELETE FROM hr.employee_skill_assignment')));
      expect(assignment, contains('level_id=CAST(@level AS uuid),active=@active'));
      expect(assignment, contains("'employee_skill.assignment', employeeId, skill, level, expectedVersion"));
    });

    test('reads fail closed, use scoped permissions and bounded search/history', () {
      expect(data, contains('throw const OperationDenied()'));
      expect(data, contains("'employee.read'"));
      expect(data, contains("'employee.manage'"));
      expect(data, contains('branch'));
      expect(data, contains('ORDER BY'));
      expect(data, contains('LIMIT'));
      expect(catalogRead, contains('LIMIT 200'));
      expect(search, contains('limit > 200'));
      expect(search, contains('offset > 100000'));
      expect(history, contains('limit > 500'));
      expect(history, contains('offset > 100000'));
      expect(history, contains('ORDER BY occurred_at DESC,event_id DESC,version DESC'));
      expect(history, contains('LIMIT @limit OFFSET @offset'));
      expect(request, contains('fallback: 100'));
      expect(request, contains('maximum: 200'));
      expect(request, contains('maximum: 500'));
      expect(request, contains('maximum: 100000'));
      expect(request, contains('value.runes.length > 160'));
      expect(request, contains('utf8.encode(value).length > 160'));
    });

    test('HTTP routes enforce auth, filters, bounded payloads and version-operation headers', () {
      expect(request, contains(r"'^/v1/companies/($directoryUuid)/employee-skills'"));
      expect(request, contains(r"'/skills(?:/(history))?$'"));
      expect(request, contains('if (actor == null)'));
      expect(request, contains("{'error': 'unauthorized'}"));
      expect(request, contains('queryParametersAll'));
      expect(request, contains('values.length != 1'));
      expect(request, contains('Unsupported or repeated skill filter.'));
      expect(request, contains('bytes.length + chunk.length > 8192'));
      expect(request, contains('request.timeout(const Duration(seconds: 5))'));
      expect(request, contains('_expectKeys(fields, const {'));
      expect(request, contains('_expectAllowedKeys(fields, const {'));
      expect(request, contains('value != value.trim()'));
      expect(request, contains('value != value.toLowerCase()'));
      expect(request, contains('normalized.runes.length > 160'));
      expect(request, contains('request.uri.hasQuery'));
      expect(request, contains('_assignmentVersion(request)'));
      expect(request, contains('expectedVersion(request)'));
      expect(request, contains('operationId(request)'));
      expect(request, contains('skills.listCatalog('));
      expect(request, contains('skills.searchAssignments('));
      expect(request, contains('skills.history('));
      expect(request, contains('skills.setAssignment('));
      expect(request, contains('skills.createSkill('));
      expect(request, contains('skills.updateSkill('));
      expect(request, contains('skills.createLevel('));
      expect(request, contains('skills.updateLevel('));
      expect(request, contains("if (skill != null && level == null && levelsPath"));
      expect(request, contains("if (skill != null && level != null && levelsPath"));
      expect(request, contains("if (request.method == 'GET' && action == 'assignments')"));
      expect(request, isNot(contains('skills.listLevels(')));
      expect(request, contains("if (request.method == 'GET' && history)"));
      expect(request, contains('No skill update fields were supplied.'));
      expect(request, contains('No level update fields were supplied.'));
      expect(request, contains('A null level_id requests removal'));
      expect(request, contains("{'error': 'method_not_allowed'}"));
    });

    test('skill scope does not create scoring or payroll consequences', () {
      for (final source in [migration, data, request]) {
        final executableSource = _withoutLineComments(source);
        for (final forbidden in [
          'payroll',
          'salary',
          'score',
          'rating',
          'rank',
        ]) {
          expect(executableSource, isNot(contains(forbidden)));
        }
      }
    });
  });
}
