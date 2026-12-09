import 'dart:io';

import 'package:test/test.dart';

String sourceSection(String source, String start, String end) {
  final startAt = source.indexOf(start);
  if (startAt < 0) throw StateError('Missing source start: $start');
  final endAt = source.indexOf(end, startAt + start.length);
  if (endAt < 0) throw StateError('Missing source end: $end');
  return source.substring(startAt, endAt);
}

void main() {
  // These source-contract tests are intentionally not run as part of T019.
  final data = File('lib/src/data/organization_units.dart').readAsStringSync();
  final request = File('lib/src/infrastructure/organization_request.dart')
      .readAsStringSync();
  final treeMigration = File('../db/migrations/099_organization_subtree_branch_move.sql')
      .readAsStringSync();
  final archiveMigration = File('../db/migrations/095_block_archive_with_active_employees.sql')
      .readAsStringSync();
  final directory = File('../desktop/lib/presentation/organization_directory.dart')
      .readAsStringSync();

  group('F03 organization tree integrity source contracts', () {
    test('reads, creates, edits, and archives stay bound to the requested company', () {
      final list = sourceSection(data, 'list(String actor, String company)', 'Future<Map<String, dynamic>> create({');
      final create = sourceSection(data, 'Future<Map<String, dynamic>> create({', 'Future<Map<String, dynamic>> change({');
      final change = sourceSection(data, 'Future<Map<String, dynamic>> change({', 'Future<Map<String, dynamic>> _moveSubtree(');

      expect(list, contains('u.company_id=CAST(@company AS uuid)'));
      expect(list, contains('child.company_id=CAST(@company AS uuid)'));
      expect(list, contains('parent.company_id=CAST(@company AS uuid)'));
      expect(create, contains('INSERT INTO hr.organization_unit(company_id,branch_id,parent_id'));
      expect(create, contains("'company': company"));
      expect(change, contains('await _lockTree(tx, company)'));
      expect(change, contains('id=CAST(@id AS uuid) AND company_id=CAST(@company AS uuid)'));
      expect(change, contains('SET archived_at=now(),version=version+1'));
    });

    test('subtree moves reject stale, cyclic, cross-company, and cross-branch trees', () {
      final move = sourceSection(data, 'Future<Map<String, dynamic>> _moveSubtree(', 'Future<List<Map<String, dynamic>>> _readSubtree(');
      final subtree = sourceSection(data, 'Future<List<Map<String, dynamic>>> _readSubtree(', 'bool _sameIds(');

      expect(move, contains('requestedSource != sourceBranch'));
      expect(move, contains("row['cycle'] == true"));
      expect(move, contains('subtreeVersions.length != lockedSubtree.length - 1'));
      expect(move, contains('subtreeIds.contains(parent)'));
      expect(move, contains("parentRow['branch_id'] != destinationBranch"));
      expect(move, contains('company_id=CAST(@company AS uuid)'));
      expect(subtree, contains('unit.company_id=CAST(@company AS uuid)'));
      expect(subtree, contains('child.company_id=tree.company_id'));
      expect(subtree, contains('child.id=ANY(tree.path) AS cycle'));
    });

    test('database guards block cycles, invalid parents, and unsafe archives', () {
      final rowGuard = sourceSection(treeMigration, 'CREATE OR REPLACE FUNCTION hr.check_organization_unit()', 'DO $$');
      final finalTreeGuard = sourceSection(treeMigration, 'CREATE FUNCTION hr.validate_organization_unit_final_tree()', 'REVOKE ALL ON FUNCTION hr.validate_organization_unit_final_tree()');
      final employeeArchiveGuard = sourceSection(archiveMigration, 'CREATE FUNCTION hr.protect_organization_unit_employees()', 'REVOKE ALL ON FUNCTION hr.protect_organization_unit_employees()');

      expect(rowGuard, contains('child.company_id=NEW.company_id'));
      expect(rowGuard, contains('cyclic organization hierarchy'));
      expect(rowGuard, contains('child.parent_id=NEW.id'));
      expect(rowGuard, contains('active children must be archived first'));
      expect(finalTreeGuard, contains('p.company_id=current_unit.company_id'));
      expect(finalTreeGuard, contains('child.branch_id IS DISTINCT FROM current_unit.branch_id'));
      expect(treeMigration, contains('CREATE CONSTRAINT TRIGGER organization_unit_final_tree_integrity'));
      expect(employeeArchiveGuard, contains('e.company_id=OLD.company_id'));
      expect(employeeArchiveGuard, contains("e.status='active'"));
      expect(employeeArchiveGuard, contains("USING ERRCODE='P0411'"));
    });

    test('request parser scopes identifiers to UUIDs and versions to the submitted subtree', () {
      final route = sourceSection(request, 'final class OrganizationRequest', 'Future<bool> handle(HttpRequest request)');
      final handle = sourceSection(request, 'Future<bool> handle(HttpRequest request)', 'Future<Map<String, dynamic>> _fields(');
      final fields = request.substring(request.indexOf('Future<Map<String, dynamic>> _fields('));

      expect(route, contains(r"'/v1/companies/($directoryUuid)/organization-units"));
      expect(handle, contains('units.change('));
      expect(handle, contains('company: company'));
      expect(handle, contains('} on FormatException {'));
      expect(handle, contains("jsonReply(res, 400, {'error': 'invalid_organization'})"));
      expect(fields, contains(r"RegExp('^$directoryUuid\$"));
      expect(fields, contains('rawVersions.length > 10000'));
      expect(fields, contains('rawVersion < 1'));
      expect(fields, contains('Duplicate subtree version id'));
      expect(fields, isNot(contains("'company_id':")));
    });

    test('the directory limits parent choices and snapshots descendants for a move', () {
      final parentChoices = sourceSection(directory, 'final parents = widget.data.items', 'return AlertDialog(');
      final snapshot = sourceSection(directory, 'Map<String, int> _subtreeVersions(', 'Future<void> _save()');
      final moveSubmission = sourceSection(directory, 'final movingSubtree =', 'final signature = jsonEncode(values);');
      final save = sourceSection(directory, 'Future<void> _save() async {', 'final movingSubtree =');
      final branchChange = sourceSection(directory, 'void setBranch(String? value) {', 'return AlertDialog(');

      expect(parentChoices, contains('!u.archived'));
      expect(parentChoices, contains('u.id != widget.unit?.id'));
      expect(parentChoices, contains('u.branchId == _branch'));
      expect(save, contains('candidate.id == selectedParent'));
      expect(save, contains('candidate.id != widget.unit?.id'));
      expect(save, contains('!candidate.archived'));
      expect(save, contains('candidate.branchId == _branch'));
      expect(save, contains('_allowed[_kind]!.contains(candidate.kind)'));
      expect(save, contains('selectedParent != null && validParent == null'));
      expect(save, contains('HostError(ApiFailure.conflict)'));
      expect(save.indexOf('selectedParent != null && validParent == null'),
          lessThan(save.indexOf("'parent_id': validParent")));
      expect(save, contains("'parent_id': validParent"));
      expect(branchChange, contains('old.isEmpty'));
      expect(branchChange, contains('old.first.archived'));
      expect(branchChange, contains('old.first.branchId != _branch'));
      expect(branchChange, contains('!_allowed[_kind]!.contains(old.first.kind)'));
      expect(snapshot, contains('final visited = <String>{root.id}'));
      expect(snapshot, contains('if (!visited.add(child.id)) continue'));
      expect(moveSubmission, contains("'source_branch_id': widget.unit!.branchId"));
      expect(moveSubmission, contains("'subtree_versions': _subtreeVersions(widget.unit!)"));
    });
  });
}
