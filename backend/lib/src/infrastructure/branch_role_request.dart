import 'dart:convert';
import 'dart:io';

import '../application/idempotent_operations.dart';
import '../data/branch_roles.dart';
import '../data/store.dart';
import 'directory_input.dart';

final class BranchRoleRequest {
  BranchRoleRequest(this.store) : roles = BranchRoles(store.pool);

  final Store store;
  final BranchRoles roles;
  static final _assignmentsRoute = RegExp(
    '/v1/companies/($directoryUuid)/branches/($directoryUuid)/role-assignments',
    caseSensitive: false,
  );
  static final _memberRolesRoute = RegExp(
    '/v1/companies/($directoryUuid)/branches/($directoryUuid)/members/($directoryUuid)/roles',
    caseSensitive: false,
  );
  static final _roleCode = RegExp(r'^[a-z][a-z0-9_]{1,39}$');

  Future<bool> handle(HttpRequest request) async {
    final assignmentsMatch = _assignmentsRoute.matchAsPrefix(request.uri.path);
    if (assignmentsMatch != null &&
        assignmentsMatch.end == request.uri.path.length) {
      return _handleAssignments(
        request,
        assignmentsMatch.group(1)!.toLowerCase(),
        assignmentsMatch.group(2)!.toLowerCase(),
      );
    }
    final memberMatch = _memberRolesRoute.matchAsPrefix(request.uri.path);
    if (memberMatch != null && memberMatch.end == request.uri.path.length) {
      return _handleMemberRoles(
        request,
        memberMatch.group(1)!.toLowerCase(),
        memberMatch.group(2)!.toLowerCase(),
        memberMatch.group(3)!.toLowerCase(),
      );
    }
    return false;
  }

  Future<bool> _handleAssignments(
    HttpRequest request,
    String company,
    String branch,
  ) async {
    final actor = await _actor(request);
    if (actor == null) {
      jsonReply(request.response, 401, {'error': 'unauthorized'});
      return true;
    }
    if (request.method != 'GET') {
      jsonReply(request.response, 405, {'error': 'method_not_allowed'});
      return true;
    }
    try {
      final result = await roles.assignments(
        actor: actor,
        company: company,
        branch: branch,
      );
      jsonReply(request.response, 200, {
        'branch_id': branch,
        'assignments': result.assignments,
        'roles': result.roles,
        'can_manage': true,
      });
    } on OperationDenied {
      jsonReply(request.response, 403, {'error': 'forbidden'});
    } on BranchRoleBranchNotFound {
      jsonReply(request.response, 404, {'error': 'branch_not_found'});
    }
    return true;
  }

  Future<bool> _handleMemberRoles(
    HttpRequest request,
    String company,
    String branch,
    String member,
  ) async {
    final actor = await _actor(request);
    if (actor == null) {
      jsonReply(request.response, 401, {'error': 'unauthorized'});
      return true;
    }
    if (request.method != 'PUT') {
      jsonReply(request.response, 405, {'error': 'method_not_allowed'});
      return true;
    }
    try {
      final selectedRoles = await _roleList(request);
      final result = await roles.replaceMemberRoles(
        actor: actor,
        company: company,
        branch: branch,
        member: member,
        operation: operationId(request),
        version: expectedVersion(request),
        roles: selectedRoles,
      );
      jsonReply(request.response, 200, result);
    } on FormatException {
      jsonReply(request.response, 400, {'error': 'invalid_role_assignment'});
    } on OperationDenied {
      jsonReply(request.response, 403, {'error': 'forbidden'});
    } on OperationConflict {
      jsonReply(request.response, 409, {'error': 'role_assignment_conflict'});
    } on BranchRoleBranchNotFound {
      jsonReply(request.response, 404, {'error': 'branch_not_found'});
    } on BranchRoleMemberNotFound {
      jsonReply(request.response, 404, {'error': 'member_not_found'});
    } on BranchRoleCodeInvalid {
      jsonReply(request.response, 400, {'error': 'invalid_role_assignment'});
    } on ServerException catch (error) {
      switch (error.code) {
        case '42501':
          jsonReply(request.response, 403, {'error': 'forbidden'});
        case 'P0409' || '23505':
          jsonReply(request.response, 409, {'error': 'role_assignment_conflict'});
        case '23503' || '23514' || '22P02':
          jsonReply(request.response, 400, {'error': 'invalid_role_assignment'});
        default:
          rethrow;
      }
    }
    return true;
  }

  Future<List<String>> _roleList(HttpRequest request) async {
    final body = await _body(request);
    final value = body['roles'];
    if (value is! List<dynamic> || value.length > 64) {
      throw const FormatException('Invalid role list');
    }
    final selected = <String>[];
    for (final item in value) {
      if (item is! String ||
          !_roleCode.hasMatch(item) ||
          selected.contains(item)) {
        throw const FormatException('Invalid role code');
      }
      selected.add(item);
    }
    selected.sort();
    return selected;
  }

  Future<String?> _actor(HttpRequest request) async {
    final token = bearerToken(request);
    return token == null ? null : store.sessionUser(token);
  }

  Future<Map<String, dynamic>> _body(HttpRequest request) async {
    if (request.headers.contentType?.mimeType != 'application/json') {
      throw const FormatException('JSON is required');
    }
    final bytes = <int>[];
    await request.timeout(const Duration(seconds: 5)).forEach((chunk) {
      if (bytes.length + chunk.length > 8192) {
        throw const FormatException('Payload too large');
      }
      bytes.addAll(chunk);
    });
    final body = jsonDecode(utf8.decode(bytes));
    if (body is! Map<String, dynamic>) {
      throw const FormatException('Invalid request');
    }
    return body;
  }
}
