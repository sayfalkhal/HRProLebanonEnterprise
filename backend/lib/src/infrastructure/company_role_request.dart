import 'dart:convert';
import 'dart:io';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import '../data/company_roles.dart';
import '../data/store.dart';
import 'directory_input.dart';

final class CompanyRoleRequest {
  CompanyRoleRequest(this.store) : roles = CompanyRoles(store.pool);

  final Store store;
  final CompanyRoles roles;
  static final _rolesRoute = RegExp(
    '/v1/companies/($directoryUuid)/roles',
    caseSensitive: false,
  );
  static final _membersRoute = RegExp(
    '/v1/companies/($directoryUuid)/members(?:/($directoryUuid)/roles)?',
    caseSensitive: false,
  );
  static final _workflowRoute = RegExp(
    '/v1/companies/($directoryUuid)/(role-approval-policies|role-delegations|role-change-requests)(?:/($directoryUuid)/(revoke|approve|reject))?',
    caseSensitive: false,
  );
  static final _roleCode = RegExp(r'^[a-z][a-z0-9_]{1,39}$');
  static final _uuid = RegExp('^$directoryUuid$', caseSensitive: false);

  Future<bool> handle(HttpRequest request) async {
    final workflowMatch = _workflowRoute.matchAsPrefix(request.uri.path);
    if (workflowMatch != null && workflowMatch.end == request.uri.path.length) {
      return _handleWorkflow(
        request,
        workflowMatch.group(1)!.toLowerCase(),
        workflowMatch.group(2)!.toLowerCase(),
        workflowMatch.group(3)?.toLowerCase(),
        workflowMatch.group(4)?.toLowerCase(),
      );
    }
    final roleMatch = _rolesRoute.matchAsPrefix(request.uri.path);
    if (roleMatch != null && roleMatch.end == request.uri.path.length) {
      return _handleRoles(request, roleMatch.group(1)!.toLowerCase());
    }
    final memberMatch = _membersRoute.matchAsPrefix(request.uri.path);
    if (memberMatch != null && memberMatch.end == request.uri.path.length) {
      return _handleMembers(
        request,
        memberMatch.group(1)!.toLowerCase(),
        memberMatch.group(2)?.toLowerCase(),
      );
    }
    return false;
  }

  Future<bool> _handleWorkflow(
    HttpRequest request,
    String company,
    String resource,
    String? id,
    String? action,
  ) async {
    final actor = await _actor(request);
    if (actor == null) {
      jsonReply(request.response, 401, {'error': 'unauthorized'});
      return true;
    }
    try {
      final branch = _queryBranch(request);
      if (resource == 'role-approval-policies') {
        if (id != null || action != null) {
          jsonReply(request.response, 404, {'error': 'not_found'});
          return true;
        }
        if (request.method == 'GET') {
          jsonReply(request.response, 200, await roles.roleApprovalPolicies(
            actor: actor, company: company, branch: branch,
          ));
          return true;
        }
        if (request.method != 'PUT') {
          jsonReply(request.response, 405, {'error': 'method_not_allowed'});
          return true;
        }
        final body = await _workflowBody(request, const {
          'branch_id','permission','approval_levels',
        });
        final bodyBranch = _optionalUuid(body, 'branch_id');
        final permission = body['permission'];
        final levels = body['approval_levels'];
        if (permission is! String || levels is! int) {
          throw const FormatException('Invalid role approval policy');
        }
        final result = await roles.setRoleApprovalPolicy(
          actor: actor,
          company: company,
          branch: bodyBranch,
          permission: permission,
          approvalLevels: levels,
          version: _policyVersion(request),
          operation: operationId(request),
        );
        jsonReply(request.response, 200, result);
        return true;
      }
      if (resource == 'role-delegations') {
        if (action == 'revoke' && id != null && request.method == 'POST') {
          final result = await roles.revokeRoleDelegation(
            actor: actor, company: company, id: id, operation: operationId(request),
          );
          jsonReply(request.response, 200, result);
          return true;
        }
        if (id != null || action != null) {
          jsonReply(request.response, 404, {'error': 'not_found'});
          return true;
        }
        if (request.method == 'GET') {
          jsonReply(request.response, 200, await roles.roleDelegations(
            actor: actor, company: company, branch: branch,
          ));
          return true;
        }
        if (request.method != 'POST') {
          jsonReply(request.response, 405, {'error': 'method_not_allowed'});
          return true;
        }
        final body = await _workflowBody(request, const {
          'branch_id','delegate_id','permissions','starts_at','ends_at',
        });
        final bodyBranch = _requiredUuid(body, 'branch_id');
        final delegate = _requiredUuid(body, 'delegate_id');
        final permissions = _permissionList(body['permissions']);
        final starts = body['starts_at'];
        final ends = body['ends_at'];
        if (starts is! String || ends is! String) {
          throw const FormatException('Invalid delegation period');
        }
        final result = await roles.createRoleDelegation(
          actor: actor,
          company: company,
          branch: bodyBranch,
          delegate: delegate,
          permissions: permissions,
          startsAt: starts,
          endsAt: ends,
          operation: operationId(request),
        );
        jsonReply(request.response, 201, result);
        return true;
      }
      if (resource == 'role-change-requests') {
        if (id != null && action != null &&
            {'approve','reject'}.contains(action) && request.method == 'POST') {
          final reason = await _decisionReason(request, approve: action == 'approve');
          final result = await roles.approveRoleChange(
            actor: actor,
            company: company,
            requestId: id,
            version: expectedVersion(request),
            operation: operationId(request),
            approve: action == 'approve',
            reason: reason,
          );
          jsonReply(request.response, 200, result);
          return true;
        }
        if (id != null || action != null) {
          jsonReply(request.response, 404, {'error': 'not_found'});
          return true;
        }
        if (request.method != 'GET') {
          jsonReply(request.response, 405, {'error': 'method_not_allowed'});
          return true;
        }
        jsonReply(request.response, 200, await roles.roleChangeRequests(
          actor: actor, company: company, branch: branch,
        ));
        return true;
      }
    } on FormatException {
      jsonReply(request.response, 400, {'error': 'invalid_role_workflow'});
    } on OperationDenied {
      jsonReply(request.response, 403, {'error': 'forbidden'});
    } on OperationConflict {
      jsonReply(request.response, 409, {'error': 'role_workflow_conflict'});
    } on RoleDelegationNotFound {
      jsonReply(request.response, 404, {'error': 'delegation_not_found'});
    } on RoleChangeRequestNotFound {
      jsonReply(request.response, 404, {'error': 'role_change_request_not_found'});
    } on CompanyRoleMemberNotFound {
      jsonReply(request.response, 404, {'error': 'member_not_found'});
    } on ServerException catch (error) {
      switch (error.code) {
        case '42501':
          jsonReply(request.response, 403, {'error': 'forbidden'});
        case 'P0409' || '23505':
          jsonReply(request.response, 409, {'error': 'role_workflow_conflict'});
        case '23503' || '23514' || '22P02' || '22023':
          jsonReply(request.response, 400, {'error': 'invalid_role_workflow'});
        default:
          rethrow;
      }
    }
    return true;
  }

  String? _queryBranch(HttpRequest request) {
    final values = request.uri.queryParametersAll['branch_id'];
    if (values == null) return null;
    if (values.length != 1 || !_uuid.hasMatch(values.single)) {
      throw const FormatException('Invalid branch filter');
    }
    return values.single.toLowerCase();
  }

  int _policyVersion(HttpRequest request) {
    final value = int.tryParse(request.headers.value('if-match') ?? '');
    if (value == null || value < 0 || value > 2147483647) {
      throw const FormatException('Invalid policy version');
    }
    return value;
  }

  Future<Map<String, dynamic>> _workflowBody(
    HttpRequest request,
    Set<String> allowedKeys,
  ) async {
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
    if (body is! Map<String, dynamic> ||
        body.keys.any((key) => !allowedKeys.contains(key))) {
      throw const FormatException('Invalid request');
    }
    return body;
  }

  Future<String?> _decisionReason(
    HttpRequest request, {
    required bool approve,
  }) async {
    if (request.contentLength == 0) {
      if (!approve) throw const FormatException('Rejection reason is required');
      return null;
    }
    final body = await _workflowBody(request, const {'reason'});
    final reason = body['reason'];
    if (approve) {
      if (reason != null) throw const FormatException('Approval reason is not accepted');
      return null;
    }
    if (reason is! String || reason.trim().isEmpty || reason.runes.length > 1000) {
      throw const FormatException('Rejection reason is required');
    }
    return reason.trim();
  }

  String _requiredUuid(Map<String, dynamic> body, String key) {
    final value = body[key];
    if (value is! String || !_uuid.hasMatch(value)) {
      throw FormatException('Invalid $key');
    }
    return value.toLowerCase();
  }

  String? _optionalUuid(Map<String, dynamic> body, String key) {
    final value = body[key];
    if (value == null) return null;
    if (value is! String || !_uuid.hasMatch(value)) {
      throw FormatException('Invalid $key');
    }
    return value.toLowerCase();
  }

  List<String> _permissionList(dynamic value) {
    if (value is! List<dynamic> || value.isEmpty || value.length > 64) {
      throw const FormatException('Invalid permission list');
    }
    final selected = <String>[];
    final pattern = RegExp(r'^[a-z][a-z_.]{2,79}$');
    for (final item in value) {
      if (item is! String || !pattern.hasMatch(item) || selected.contains(item)) {
        throw const FormatException('Invalid permission');
      }
      selected.add(item);
    }
    selected.sort();
    return selected;
  }

  Future<bool> _handleRoles(HttpRequest request, String company) async {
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
      final result = await roles.roles(actor, company);
      jsonReply(request.response, 200, {
        'roles': result.items,
        'can_manage': result.canManage,
      });
    } on OperationDenied {
      jsonReply(request.response, 403, {'error': 'forbidden'});
    }
    return true;
  }

  Future<bool> _handleMembers(
    HttpRequest request,
    String company,
    String? member,
  ) async {
    final actor = await _actor(request);
    if (actor == null) {
      jsonReply(request.response, 401, {'error': 'unauthorized'});
      return true;
    }
    if (member == null && request.method == 'GET') {
      try {
        final result = await roles.members(actor, company);
        jsonReply(request.response, 200, {
          'members': result.items,
          'can_manage': result.canManage,
        });
      } on OperationDenied {
        jsonReply(request.response, 403, {'error': 'forbidden'});
      }
      return true;
    }
    if (member == null || request.method != 'PUT') {
      jsonReply(request.response, 405, {'error': 'method_not_allowed'});
      return true;
    }
    try {
      final selectedRoles = await _roleList(request);
      final result = await roles.replaceMemberRoles(
        actor: actor,
        company: company,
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
    } on CompanyRoleMemberNotFound {
      jsonReply(request.response, 404, {'error': 'member_not_found'});
    } on CompanyRoleCodeInvalid {
      jsonReply(request.response, 400, {'error': 'invalid_role_assignment'});
    } on FinalCompanyAdministratorConflict {
      jsonReply(request.response, 409, {'error': 'last_administrator'});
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
      if (item is! String || !_roleCode.hasMatch(item) || selected.contains(item)) {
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
