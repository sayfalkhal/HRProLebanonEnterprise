import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/providers.dart';
import '../data/branch_record.dart';
import '../data/host_client.dart';
import '../l10n/generated/app_localizations.dart';

String _accessText(BuildContext context, String ar, String en, String fr) =>
    switch (Localizations.localeOf(context).languageCode) {
      'ar' => ar,
      'fr' => fr,
      _ => en,
    };

class CompanyAccessPage extends ConsumerStatefulWidget {
  const CompanyAccessPage({required this.company, super.key});

  final Company company;

  @override
  ConsumerState<CompanyAccessPage> createState() => _CompanyAccessPageState();
}

class _CompanyAccessPageState extends ConsumerState<CompanyAccessPage> {
  List<CompanyRoleDefinition> _roles = const [];
  List<CompanyMemberRoles> _members = const [];
  List<BranchRecord> _branches = const [];
  List<CompanyRoleDefinition> _branchRoles = const [];
  List<BranchMemberRoleAssignment> _branchAssignments = const [];
  List<RoleApprovalPolicy> _companyApprovalPolicies = const [];
  List<RoleApprovalPolicy> _branchApprovalPolicies = const [];
  List<RoleDelegationRecord> _branchDelegations = const [];
  List<RoleChangeRequestRecord> _companyRoleRequests = const [];
  List<RoleChangeRequestRecord> _branchRoleRequests = const [];
  final Set<String> _saving = {};
  final Set<String> _branchSaving = {};
  String? _selectedBranchId;
  bool _canManage = false;
  bool _loading = true;
  bool _branchLoading = false;
  bool _branchCanManage = false;
  Object? _error;
  Object? _branchError;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
        _branchError = null;
        _branchAssignments = const [];
        _branchRoles = const [];
        _branchCanManage = false;
        _companyApprovalPolicies = const [];
        _companyRoleRequests = const [];
      });
    }
    final token = ref.read(sessionProvider);
    if (token == null) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = const HostError(ApiFailure.unauthorized);
        });
      }
      return;
    }
    try {
      final host = ref.read(hostProvider);
      final roleDirectory = await host.companyRoles(token, widget.company.id);
      final memberDirectory = await host.companyMembers(
        token,
        widget.company.id,
      );
      if (mounted) {
        setState(() {
          _roles = roleDirectory.roles;
          _members = memberDirectory.members;
          _canManage = roleDirectory.canManage && memberDirectory.canManage;
        });
        if (roleDirectory.canManage && memberDirectory.canManage) {
          final policies = await host.roleApprovalPolicies(
            token,
            widget.company.id,
          );
          final requests = await host.roleChangeRequests(
            token,
            widget.company.id,
          );
          if (mounted) {
            setState(() {
              _companyApprovalPolicies = policies;
              _companyRoleRequests = requests;
            });
          }
        }
      }
    } catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
    if (mounted && _error == null && _canManage) {
      await _loadBranches(token);
    } else if (mounted) {
      setState(() {
        _branches = const [];
        _selectedBranchId = null;
        _branchLoading = false;
      });
    }
  }

  Future<void> _loadBranches(String token) async {
    if (mounted) {
      setState(() {
        _branchLoading = true;
        _branchError = null;
        _branchAssignments = const [];
        _branchRoles = const [];
        _branchCanManage = false;
        _branchApprovalPolicies = const [];
        _branchDelegations = const [];
        _branchRoleRequests = const [];
      });
    }
    try {
      final result = await ref
          .read(hostProvider)
          .listBranches(token, widget.company.id);
      final active = result.items.where((branch) => !branch.archived).toList();
      final selected = active.any((branch) => branch.id == _selectedBranchId)
          ? _selectedBranchId
          : active.isEmpty
          ? null
          : active.first.id;
      if (!mounted) return;
      setState(() {
        _branches = active;
        _selectedBranchId = selected;
        _branchLoading = false;
      });
      if (selected != null) await _loadBranchAssignments(token, selected);
    } catch (error) {
      if (mounted) {
        setState(() {
          _branches = const [];
          _selectedBranchId = null;
          _branchLoading = false;
          _branchCanManage = false;
          _branchAssignments = const [];
          _branchRoles = const [];
          _branchError = error;
        });
      }
    }
  }

  Future<void> _loadBranchAssignments(String token, String branchId) async {
    if (!mounted ||
        !_canManage ||
        !_branches.any((branch) => branch.id == branchId)) {
      return;
    }
    setState(() {
      _branchLoading = true;
      _branchError = null;
      _branchAssignments = const [];
      _branchRoles = const [];
      _branchCanManage = false;
    });
    try {
      final result = await ref
          .read(hostProvider)
          .branchRoleAssignments(token, widget.company.id, branchId);
      final policies = await ref
          .read(hostProvider)
          .roleApprovalPolicies(token, widget.company.id, branchId: branchId);
      final delegations = await ref
          .read(hostProvider)
          .roleDelegations(token, widget.company.id, branchId: branchId);
      final requests = await ref
          .read(hostProvider)
          .roleChangeRequests(token, widget.company.id, branchId: branchId);
      if (result.branchId != branchId) {
        throw const HostError(ApiFailure.unavailable);
      }
      final byUser = {
        for (final assignment in result.assignments)
          assignment.userId: assignment,
      };
      final assignments = [
        for (final member in _members)
          byUser[member.userId] ??
              BranchMemberRoleAssignment(
                userId: member.userId,
                username: member.username,
                disabled: member.disabled,
                roles: const [],
                version: 1,
              ),
      ];
      if (!mounted || _selectedBranchId != branchId) return;
      setState(() {
        _branchAssignments = assignments;
        _branchRoles = result.roles;
        _branchCanManage = result.canManage;
        _branchApprovalPolicies = policies;
        _branchDelegations = delegations;
        _branchRoleRequests = requests;
      });
    } catch (error) {
      if (mounted && _selectedBranchId == branchId) {
        setState(() {
          _branchAssignments = const [];
          _branchRoles = const [];
          _branchApprovalPolicies = const [];
          _branchDelegations = const [];
          _branchRoleRequests = const [];
          _branchCanManage = false;
          _branchError = error;
        });
      }
    } finally {
      if (mounted && _selectedBranchId == branchId) {
        setState(() => _branchLoading = false);
      }
    }
  }

  Future<void> _selectBranch(String? branchId) async {
    if (branchId == null || !_branches.any((branch) => branch.id == branchId)) {
      return;
    }
    setState(() {
      _selectedBranchId = branchId;
      _branchLoading = true;
      _branchError = null;
      _branchAssignments = const [];
      _branchRoles = const [];
      _branchCanManage = false;
    });
    final token = ref.read(sessionProvider);
    if (token == null) {
      setState(() {
        _branchLoading = false;
        _branchError = const HostError(ApiFailure.unauthorized);
      });
      return;
    }
    await _loadBranchAssignments(token, branchId);
  }

  String _errorText(Object error) {
    final strings = AppLocalizations.of(context)!;
    return switch (error) {
      HostError(reason: ApiFailure.unauthorized) => strings.sessionExpired,
      HostError(reason: ApiFailure.forbidden) => strings.accessDenied,
      _ => strings.serverUnavailable,
    };
  }

  String _saveError(Object error) {
    if (error case HostError(
      reason: ApiFailure.conflict,
      code: 'last_administrator',
    )) {
      return _accessText(
        context,
        'لا يمكن إزالة آخر مسؤول نشط في الشركة.',
        'The final active company administrator cannot be removed.',
        'Le dernier administrateur actif de l’entreprise ne peut pas être retiré.',
      );
    }
    if (error case HostError(reason: ApiFailure.conflict)) {
      return _accessText(
        context,
        'تغيّرت أدوار العضو. حدّث القائمة ثم أعد المحاولة.',
        'This member’s roles changed. Refresh the list and try again.',
        'Les rôles de ce membre ont changé. Actualisez puis réessayez.',
      );
    }
    return _errorText(error);
  }

  Future<void> _editRoles(CompanyMemberRoles member) async {
    if (!_canManage || member.disabled || _saving.contains(member.userId)) {
      return;
    }
    final roles = await showDialog<List<String>>(
      context: context,
      builder: (_) => _CompanyRoleEditor(
        member: member,
        roles: _roles,
      ),
    );
    if (roles == null || !mounted || !_canManage) return;
    final currentMember = _members.where(
      (row) => row.userId == member.userId,
    );
    if (currentMember.isEmpty ||
        currentMember.first.disabled ||
        currentMember.first.roleVersion != member.roleVersion) {
      return;
    }
    final sortedRoles = [...roles]..sort();
    final currentRoles = [...member.roles]..sort();
    if (_sameRoles(sortedRoles, currentRoles)) return;
    final token = ref.read(sessionProvider);
    if (token == null) return;
    setState(() => _saving.add(member.userId));
    try {
      final updated = await ref
          .read(hostProvider)
          .updateCompanyMemberRoles(
            token,
            widget.company.id,
            member,
            newOperationId(),
            sortedRoles,
          );
      if (!mounted) return;
      if (updated.pending) {
        await _load();
      } else if (updated.member != null) {
        setState(() {
          _members = [
            for (final row in _members)
              if (row.userId == member.userId) updated.member! else row,
          ];
        });
      } else {
        throw const HostError(ApiFailure.unavailable);
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _accessText(
              context,
              updated.pending
                  ? 'أُرسل تغيير الأدوار للموافقة متعددة المستويات.'
                  : 'تم حفظ أدوار العضو.',
              updated.pending
                  ? 'Role change submitted for multi-level approval.'
                  : 'Member roles saved.',
              updated.pending
                  ? 'Le changement de rôle attend les approbations.'
                  : 'Les rôles du membre ont été enregistrés.',
            ),
          ),
        ),
      );
    } catch (error) {
      if (mounted) {
        final stale =
            error is HostError && error.reason == ApiFailure.conflict;
        final forbidden =
            error is HostError && error.reason == ApiFailure.forbidden;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(_saveError(error))),
        );
        if (stale || forbidden) await _load();
      }
    } finally {
      if (mounted) setState(() => _saving.remove(member.userId));
    }
  }

  Future<void> _editBranchRoles(BranchMemberRoleAssignment member) async {
    final branchId = _selectedBranchId;
    if (!_canManage ||
        !_branchCanManage ||
        branchId == null ||
        member.disabled ||
        _branchSaving.contains(member.userId)) {
      return;
    }
    final roles = await showDialog<List<String>>(
      context: context,
      builder: (_) => _BranchRoleEditor(
        member: member,
        roles: _branchRoles,
      ),
    );
    if (roles == null ||
        !mounted ||
        !_canManage ||
        !_branchCanManage ||
        _selectedBranchId != branchId) {
      return;
    }
    final currentMember = _branchAssignments.where(
      (row) => row.userId == member.userId,
    );
    if (currentMember.isEmpty ||
        currentMember.first.disabled ||
        currentMember.first.version != member.version) {
      return;
    }
    final sortedRoles = [...roles]..sort();
    final currentRoles = [...member.roles]..sort();
    if (_sameRoles(sortedRoles, currentRoles)) return;
    final token = ref.read(sessionProvider);
    if (token == null) {
      setState(() {
        _branchAssignments = const [];
        _branchCanManage = false;
        _branchError = const HostError(ApiFailure.unauthorized);
      });
      return;
    }
    setState(() => _branchSaving.add(member.userId));
    try {
      final updated = await ref
          .read(hostProvider)
          .updateBranchMemberRoles(
            token,
            widget.company.id,
            branchId,
            member,
            newOperationId(),
            sortedRoles,
          );
      if (!mounted || _selectedBranchId != branchId) return;
      if (updated.pending) {
        await _loadBranchAssignments(token, branchId);
      } else if (updated.assignment != null) {
        setState(() {
          _branchAssignments = [
            for (final row in _branchAssignments)
              if (row.userId == member.userId) updated.assignment! else row,
          ];
        });
      } else {
        throw const HostError(ApiFailure.unavailable);
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _accessText(
              context,
              updated.pending
                  ? 'أُرسل تغيير أدوار الفرع للموافقة متعددة المستويات.'
                  : 'تم حفظ أدوار الفرع.',
              updated.pending
                  ? 'Branch role change submitted for multi-level approval.'
                  : 'Branch roles saved.',
              updated.pending
                  ? 'Le changement de rôle attend les approbations.'
                  : 'Les rôles de la succursale ont été enregistrés.',
            ),
          ),
        ),
      );
    } catch (error) {
      if (mounted && _selectedBranchId == branchId) {
        setState(() {
          _branchAssignments = const [];
          _branchRoles = const [];
          _branchCanManage = false;
          _branchError = error;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(_branchSaveError(error))),
        );
        if (error is HostError &&
            (error.reason == ApiFailure.conflict ||
                error.reason == ApiFailure.forbidden)) {
          await _loadBranchAssignments(token, branchId);
        }
      }
    } finally {
      if (mounted) setState(() => _branchSaving.remove(member.userId));
    }
  }

  Future<void> _setApprovalPolicy({String? branchId, String? permission}) async {
    final token = ref.read(sessionProvider);
    if (token == null || !_canManage) return;
    final policies = branchId == null
        ? _companyApprovalPolicies
        : _branchApprovalPolicies;
    final roleDefinitions = branchId == null ? _roles : _branchRoles;
    final knownPermissions = {
      for (final role in roleDefinitions) ...role.permissions,
    }.toList()..sort();
    if (knownPermissions.isEmpty) return;
    final selectedPermission = await showDialog<({String permission, int levels})>(
      context: context,
      builder: (context) => _RoleApprovalPolicyEditor(
        permissions: knownPermissions,
        policies: policies,
        initialPermission: permission,
      ),
    );
    if (selectedPermission == null || !mounted) return;
    final currentPolicy = policies.where(
      (policy) => policy.permission == selectedPermission.permission,
    );
    final version = currentPolicy.isEmpty ? 0 : currentPolicy.first.version;
    try {
      final saved = await ref.read(hostProvider).updateRoleApprovalPolicy(
        token,
        widget.company.id,
        selectedPermission.permission,
        selectedPermission.levels,
        version,
        newOperationId(),
        branchId: branchId,
      );
      if (!mounted) return;
      setState(() {
        if (branchId == null) {
          _companyApprovalPolicies = [
            for (final row in _companyApprovalPolicies)
              if (row.permission != saved.permission) row,
            saved,
          ];
        } else {
          _branchApprovalPolicies = [
            for (final row in _branchApprovalPolicies)
              if (row.permission != saved.permission) row,
            saved,
          ];
        }
      });
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(_errorText(error))),
      );
      if (error is HostError &&
          (error.reason == ApiFailure.conflict ||
              error.reason == ApiFailure.forbidden)) {
        if (branchId == null) {
          await _load();
        } else {
          await _loadBranchAssignments(token, branchId);
        }
      }
    }
  }

  Future<void> _createRoleDelegation(String branchId) async {
    final token = ref.read(sessionProvider);
    if (token == null || !_canManage || !_branchCanManage) return;
    final permissions = {
      for (final role in _branchRoles) ...role.permissions,
    }..remove('company.manage');
    final selectablePermissions = permissions.toList()..sort();
    final eligibleMembers = _members.where((member) => !member.disabled).toList();
    if (selectablePermissions.isEmpty || eligibleMembers.isEmpty) return;
    final draft = await showDialog<_RoleDelegationDraft>(
      context: context,
      builder: (context) => _RoleDelegationEditor(
        members: eligibleMembers,
        permissions: selectablePermissions,
      ),
    );
    if (draft == null || !mounted || _selectedBranchId != branchId) return;
    try {
      await ref.read(hostProvider).createRoleDelegation(
        token,
        widget.company.id,
        branchId: branchId,
        delegateId: draft.delegateId,
        permissions: draft.permissions,
        startsAt: draft.startsAt,
        endsAt: draft.endsAt,
        operation: newOperationId(),
      );
      await _loadBranchAssignments(token, branchId);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(_errorText(error))),
      );
    }
  }

  Future<void> _revokeRoleDelegation(
    RoleDelegationRecord delegation,
    String branchId,
  ) async {
    final token = ref.read(sessionProvider);
    if (token == null || !_canManage || !_branchCanManage) return;
    try {
      await ref.read(hostProvider).revokeRoleDelegation(
        token,
        widget.company.id,
        delegation.id,
        newOperationId(),
      );
      await _loadBranchAssignments(token, branchId);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(_errorText(error))),
      );
    }
  }

  Future<void> _decideRoleChange(
    RoleChangeRequestRecord request,
    String branchId,
    {required bool approve},
  ) async {
    final token = ref.read(sessionProvider);
    if (token == null || !_canManage) return;
    String? reason;
    if (!approve) {
      reason = await showDialog<String>(
        context: context,
        builder: (context) => const _RoleChangeRejectionDialog(),
      );
      if (reason == null || reason.trim().isEmpty || !mounted) return;
    }
    try {
      await ref.read(hostProvider).decideRoleChangeRequest(
        token,
        widget.company.id,
        request.id,
        approve: approve,
        operation: newOperationId(),
        version: request.version,
        reason: reason,
      );
      if (request.branchId == null) {
        await _load();
      } else {
        await _loadBranchAssignments(token, branchId);
      }
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(_errorText(error))),
      );
    }
  }

  String _branchSaveError(Object error) {
    if (error case HostError(reason: ApiFailure.conflict)) {
      return _accessText(
        context,
        'تغيّرت أدوار العضو في هذا الفرع. حدّث القائمة ثم أعد المحاولة.',
        'This member’s roles for this branch changed. Refresh and try again.',
        'Les rôles de ce membre dans cette succursale ont changé. Actualisez puis réessayez.',
      );
    }
    return _errorText(error);
  }

  String _branchRoleTitle(String code) {
    for (final role in _branchRoles) {
      if (role.roleCode == code) return role.title;
    }
    return code;
  }

  bool _sameRoles(List<String> left, List<String> right) {
    if (left.length != right.length) return false;
    for (var index = 0; index < left.length; index++) {
      if (left[index] != right[index]) return false;
    }
    return true;
  }

  String _roleTitle(String code) {
    for (final role in _roles) {
      if (role.roleCode == code) return role.title;
    }
    return code;
  }

  Widget _approvalPolicySection({String? branchId}) {
    final policies = branchId == null
        ? _companyApprovalPolicies
        : _branchApprovalPolicies;
    final permissions = {
      for (final role in (branchId == null ? _roles : _branchRoles))
        ...role.permissions,
    }.toList()..sort();
    final canManageScope = branchId == null || _branchCanManage;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          _accessText(context, 'سياسات الموافقة', 'Approval policies', 'Politiques d’approbation'),
          style: Theme.of(context).textTheme.titleSmall,
        ),
        for (final policy in policies)
          ListTile(
            dense: true,
            title: Text(policy.permission, textDirection: TextDirection.ltr),
            subtitle: Text(
              _accessText(
                context,
                '${policy.approvalLevels} مراحل اعتماد',
                '${policy.approvalLevels} approval levels',
                '${policy.approvalLevels} niveaux d’approbation',
              ),
            ),
            trailing: canManageScope
                ? IconButton(
                    key: ValueKey('role-policy-edit-${branchId ?? 'company'}-${policy.permission}'),
                    tooltip: _accessText(context, 'تعديل', 'Edit', 'Modifier'),
                    onPressed: () => _setApprovalPolicy(
                      branchId: branchId,
                      permission: policy.permission,
                    ),
                    icon: const Icon(Icons.edit_outlined),
                  )
                : null,
          ),
        if (canManageScope && permissions.isNotEmpty)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              key: ValueKey('role-policy-add-${branchId ?? 'company'}'),
              onPressed: () => _setApprovalPolicy(branchId: branchId),
              icon: const Icon(Icons.add),
              label: Text(_accessText(context, 'إعداد سياسة', 'Configure policy', 'Configurer la politique')),
            ),
          ),
      ],
    );
  }

  Widget _roleRequestCards(
    List<RoleChangeRequestRecord> requests,
    String branchId, {
    required bool branchScope,
  }) {
    final pending = requests.where((request) => request.status == 'pending_approval');
    if (pending.isEmpty) {
      return Text(
        _accessText(context, 'لا توجد طلبات موافقة معلقة.', 'No pending role approvals.', 'Aucune approbation de rôle en attente.'),
      );
    }
    return Column(
      children: [
        for (final request in pending)
          Card(
            key: ValueKey('role-change-request-${request.id}'),
            child: ListTile(
              title: Text(
                _accessText(
                  context,
                  'تغيير أدوار ${_roleRequestMemberName(request.memberId, branchScope)}',
                  'Role change for ${_roleRequestMemberName(request.memberId, branchScope)}',
                  'Changement de rôle pour ${_roleRequestMemberName(request.memberId, branchScope)}',
                ),
              ),
              subtitle: Text(
                '${request.requestedRoles.join(', ')} · ${request.currentLevel}/${request.approvalLevels}',
                textDirection: TextDirection.ltr,
              ),
              trailing: Wrap(
                spacing: 4,
                children: [
                  IconButton(
                    key: ValueKey('role-request-approve-${request.id}'),
                    tooltip: _accessText(context, 'موافقة', 'Approve', 'Approuver'),
                    onPressed: () => _decideRoleChange(request, branchId, approve: true),
                    icon: const Icon(Icons.check_circle_outline),
                  ),
                  IconButton(
                    key: ValueKey('role-request-reject-${request.id}'),
                    tooltip: _accessText(context, 'رفض', 'Reject', 'Rejeter'),
                    onPressed: () => _decideRoleChange(request, branchId, approve: false),
                    icon: const Icon(Icons.cancel_outlined),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  String _roleRequestMemberName(String memberId, bool branchScope) {
    if (branchScope) {
      for (final member in _branchAssignments) {
        if (member.userId == memberId) return member.username;
      }
    }
    for (final member in _members) {
      if (member.userId == memberId) return member.username;
    }
    return memberId;
  }

  Widget _branchDelegationSection(String branchId) {
    final now = DateTime.now().toUtc();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                _accessText(context, 'التفويضات المؤقتة', 'Temporary delegations', 'Délégations temporaires'),
                style: Theme.of(context).textTheme.titleSmall,
              ),
            ),
            if (_branchCanManage)
              IconButton(
                key: const ValueKey('role-delegation-create'),
                tooltip: _accessText(context, 'إضافة تفويض', 'Add delegation', 'Ajouter une délégation'),
                onPressed: () => _createRoleDelegation(branchId),
                icon: const Icon(Icons.add),
              ),
          ],
        ),
        for (final delegation in _branchDelegations)
          Card(
            key: ValueKey('role-delegation-${delegation.id}'),
            child: ListTile(
              title: Text(_roleRequestMemberName(delegation.delegateId, true)),
              subtitle: Text(
                '${delegation.permissions.join(', ')}\n${delegation.startsAt} – ${delegation.endsAt}',
                textDirection: TextDirection.ltr,
              ),
              isThreeLine: true,
              trailing: _branchCanManage &&
                      delegation.revokedAt == null &&
                      DateTime.tryParse(delegation.endsAt)?.isAfter(now) == true
                  ? IconButton(
                      key: ValueKey('role-delegation-revoke-${delegation.id}'),
                      tooltip: _accessText(context, 'إلغاء التفويض', 'Revoke delegation', 'Révoquer la délégation'),
                      onPressed: () => _revokeRoleDelegation(delegation, branchId),
                      icon: const Icon(Icons.block_outlined),
                    )
                  : null,
            ),
          ),
      ],
    );
  }

  Widget _branchAccessSection(String locale) {
    if (!_canManage) return const SizedBox.shrink();
    final selectedBranch = _branches.where(
      (branch) => branch.id == _selectedBranchId,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Divider(height: 32),
        Text(
          _accessText(
            context,
            'صلاحيات الفروع',
            'Branch-specific access',
            'Accès par succursale',
          ),
          style: Theme.of(context).textTheme.titleMedium,
        ),
        Text(
          _accessText(
            context,
            'تنطبق أدوار هذا القسم على الفرع المختار فقط، ولا تغيّر أدوار الشركة أعلاه.',
            'Roles here apply only to the selected branch and do not change company roles above.',
            'Ces rôles s’appliquent uniquement à la succursale choisie et ne modifient pas les rôles de l’entreprise.',
          ),
        ),
        if (_branchError != null) ...[
          const SizedBox(height: 10),
          Text(
            _errorText(_branchError!),
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
          TextButton.icon(
            key: const ValueKey('branch-access-retry'),
            onPressed: _branchLoading
                ? null
                : () async {
                    final token = ref.read(sessionProvider);
                    if (token == null) {
                      setState(
                        () => _branchError =
                            const HostError(ApiFailure.unauthorized),
                      );
                      return;
                    }
                    if (_branches.isEmpty) {
                      await _loadBranches(token);
                    } else if (_selectedBranchId != null) {
                      await _loadBranchAssignments(
                        token,
                        _selectedBranchId!,
                      );
                    }
                  },
            icon: const Icon(Icons.refresh),
            label: Text(AppLocalizations.of(context)!.retry),
          ),
        ] else if (_branches.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(
              _accessText(
                context,
                'لا توجد فروع نشطة لإدارة صلاحياتها.',
                'There are no active branches to manage.',
                'Aucune succursale active à gérer.',
              ),
            ),
          )
        else ...[
          const SizedBox(height: 10),
          DropdownButtonFormField<String>(
            key: const ValueKey('branch-access-branch-selector'),
            initialValue: selectedBranch.isEmpty ? null : _selectedBranchId,
            decoration: InputDecoration(
              labelText: _accessText(
                context,
                'الفرع',
                'Branch',
                'Succursale',
              ),
            ),
            items: [
              for (final branch in _branches)
                DropdownMenuItem(
                  value: branch.id,
                  child: Text(
                    '${branch.names[locale] ?? branch.names['en'] ?? branch.code} · ${branch.code}',
                  ),
                ),
            ],
            onChanged: _branchLoading ? null : _selectBranch,
          ),
          if (_branchLoading)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_branchError == null && _selectedBranchId != null) ...[
            const SizedBox(height: 12),
            _approvalPolicySection(branchId: _selectedBranchId),
            const SizedBox(height: 12),
            _branchDelegationSection(_selectedBranchId!),
            const SizedBox(height: 12),
            Text(
              _accessText(context, 'طلبات موافقة أدوار الفرع', 'Branch role approvals', 'Approbations des rôles de succursale'),
              style: Theme.of(context).textTheme.titleSmall,
            ),
            _roleRequestCards(
              _branchRoleRequests,
              _selectedBranchId!,
              branchScope: true,
            ),
            const SizedBox(height: 12),
            Text(
              _accessText(
                context,
                'الأدوار المتاحة في هذا الفرع',
                'Roles available for this branch',
                'Rôles disponibles dans cette succursale',
              ),
              style: Theme.of(context).textTheme.titleSmall,
            ),
            for (final role in _branchRoles)
              Card(
                key: ValueKey('branch-access-role-summary-${role.roleCode}'),
                child: ExpansionTile(
                  title: Text(role.title),
                  subtitle: Text(
                    role.roleCode,
                    textDirection: TextDirection.ltr,
                  ),
                  children: [
                    for (final permission in role.permissions)
                      ListTile(
                        dense: true,
                        title: Text(
                          permission,
                          textDirection: TextDirection.ltr,
                        ),
                      ),
                  ],
                ),
              ),
            const SizedBox(height: 12),
            Text(
              _accessText(
                context,
                'أعضاء الفرع',
                'Branch members',
                'Membres de la succursale',
              ),
              style: Theme.of(context).textTheme.titleSmall,
            ),
            for (final member in _branchAssignments)
              Card(
                key: ValueKey('branch-access-member-${member.userId}'),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.person_outline),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              member.username,
                              textDirection: TextDirection.ltr,
                            ),
                          ),
                          if (member.disabled)
                            Chip(
                              label: Text(
                                _accessText(
                                  context,
                                  'معطّل',
                                  'Disabled',
                                  'Désactivé',
                                ),
                              ),
                            ),
                          if (_branchCanManage && !member.disabled)
                            TextButton.icon(
                              key: ValueKey(
                                'branch-access-edit-roles-${member.userId}',
                              ),
                              onPressed: _branchSaving.contains(member.userId)
                                  ? null
                                  : () => _editBranchRoles(member),
                              icon: _branchSaving.contains(member.userId)
                                  ? const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(Icons.edit_outlined),
                              label: Text(
                                _accessText(
                                  context,
                                  'تعديل أدوار الفرع',
                                  'Edit branch roles',
                                  'Modifier les rôles de la succursale',
                                ),
                              ),
                            ),
                        ],
                      ),
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        children: member.roles.isEmpty
                            ? [
                                Chip(
                                  label: Text(
                                    _accessText(
                                      context,
                                      'بلا أدوار في هذا الفرع',
                                      'No roles for this branch',
                                      'Aucun rôle pour cette succursale',
                                    ),
                                  ),
                                ),
                              ]
                            : [
                                for (final code in member.roles)
                                  Chip(
                                    label: Text(_branchRoleTitle(code)),
                                  ),
                              ],
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final locale = Localizations.localeOf(context).languageCode;
    return Scaffold(
      key: const ValueKey('company-access-page'),
      appBar: AppBar(
        title: Text(
          _accessText(
            context,
            'أدوار الشركة',
            'Company access',
            'Accès à l’entreprise',
          ),
        ),
        actions: [
          IconButton(
            tooltip: AppLocalizations.of(context)!.refresh,
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(_errorText(_error!)),
                  TextButton(
                    onPressed: _load,
                    child: Text(AppLocalizations.of(context)!.retry),
                  ),
                ],
              ),
            )
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                key: const PageStorageKey('company-access-list'),
                padding: const EdgeInsets.all(16),
                children: [
                  Text(
                    widget.company.name(locale),
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  Text(
                    _canManage
                        ? _accessText(
                            context,
                            'يمكنك إدارة أدوار الأعضاء الموجودين في هذه الشركة.',
                            'Manage roles for existing members of this company.',
                            'Gérez les rôles des membres existants de cette entreprise.',
                          )
                        : _accessText(
                            context,
                            'عرض الأدوار وعضويات الشركة بحسب صلاحيات حسابك.',
                            'Roles and company memberships available to your account.',
                            'Rôles et adhésions visibles selon vos accès.',
                          ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    _accessText(
                      context,
                      'الأدوار الثابتة',
                      'Available roles',
                      'Rôles disponibles',
                    ),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  for (final role in _roles)
                    Card(
                      key: ValueKey(
                        'company-access-role-summary-${role.roleCode}',
                      ),
                      child: ExpansionTile(
                        title: Text(role.title),
                        subtitle: Text(
                          role.roleCode,
                          textDirection: TextDirection.ltr,
                        ),
                        children: [
                          for (final permission in role.permissions)
                            ListTile(
                              dense: true,
                              title: Text(
                                permission,
                                textDirection: TextDirection.ltr,
                              ),
                            ),
                        ],
                      ),
                    ),
                  const SizedBox(height: 16),
                  Text(
                    _accessText(
                      context,
                      'أعضاء الشركة',
                      'Company members',
                      'Membres de l’entreprise',
                    ),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  if (_members.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 20),
                      child: Text(
                        _accessText(
                          context,
                          'لا توجد عضويات لعرضها.',
                          'No company memberships are available.',
                          'Aucune adhésion à afficher.',
                        ),
                      ),
                    ),
                  for (final member in _members)
                    Card(
                      key: ValueKey('company-access-member-${member.userId}'),
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              children: [
                                const Icon(Icons.person_outline),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    member.username,
                                    textDirection: TextDirection.ltr,
                                  ),
                                ),
                                if (member.disabled)
                                  Chip(
                                    label: Text(
                                      _accessText(
                                        context,
                                        'معطّل',
                                        'Disabled',
                                        'Désactivé',
                                      ),
                                    ),
                                  ),
                                if (_canManage && !member.disabled)
                                  TextButton.icon(
                                    key: ValueKey(
                                      'company-access-edit-roles-${member.userId}',
                                    ),
                                    onPressed: _saving.contains(member.userId)
                                        ? null
                                        : () => _editRoles(member),
                                    icon: _saving.contains(member.userId)
                                        ? const SizedBox(
                                            width: 16,
                                            height: 16,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                            ),
                                          )
                                        : const Icon(Icons.edit_outlined),
                                    label: Text(
                                      _accessText(
                                        context,
                                        'تعديل الأدوار',
                                        'Edit roles',
                                        'Modifier les rôles',
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                            Wrap(
                              spacing: 8,
                              runSpacing: 4,
                              children: member.roles.isEmpty
                                  ? [
                                      Chip(
                                        label: Text(
                                          _accessText(
                                            context,
                                            'بلا أدوار',
                                            'No roles',
                                            'Aucun rôle',
                                          ),
                                        ),
                                      ),
                                    ]
                                  : [
                                      for (final code in member.roles)
                                        Chip(
                                          label: Text(_roleTitle(code)),
                                        ),
                                    ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  _branchAccessSection(locale),
                  const Divider(height: 32),
                  _approvalPolicySection(),
                  const SizedBox(height: 12),
                  Text(
                    _accessText(context, 'طلبات موافقة أدوار الشركة', 'Company role approvals', 'Approbations des rôles de l’entreprise'),
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  _roleRequestCards(
                    _companyRoleRequests,
                    _selectedBranchId ?? '',
                    branchScope: false,
                  ),
                ],
              ),
            ),
    );
  }
}

class _CompanyRoleEditor extends StatefulWidget {
  const _CompanyRoleEditor({required this.member, required this.roles});

  final CompanyMemberRoles member;
  final List<CompanyRoleDefinition> roles;

  @override
  State<_CompanyRoleEditor> createState() => _CompanyRoleEditorState();
}

class _CompanyRoleEditorState extends State<_CompanyRoleEditor> {
  late final Set<String> _selected = {...widget.member.roles};

  @override
  Widget build(BuildContext context) {
    final s = AppLocalizations.of(context)!;
    return AlertDialog(
      title: Text(
        _accessText(
          context,
          'أدوار ${widget.member.username}',
          'Roles for ${widget.member.username}',
          'Rôles de ${widget.member.username}',
        ),
      ),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final role in widget.roles)
                CheckboxListTile(
                  key: ValueKey('company-access-role-${role.roleCode}'),
                  value: _selected.contains(role.roleCode),
                  title: Text(role.title),
                  subtitle: Text(
                    '${role.roleCode} · ${role.permissions.join(', ')}',
                    textDirection: TextDirection.ltr,
                  ),
                  controlAffinity: ListTileControlAffinity.leading,
                  onChanged: (checked) => setState(() {
                    if (checked == true) {
                      _selected.add(role.roleCode);
                    } else {
                      _selected.remove(role.roleCode);
                    }
                  }),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(s.cancel),
        ),
        FilledButton(
          key: const ValueKey('company-access-save-roles'),
          onPressed: () => Navigator.pop(context, _selected.toList()..sort()),
          child: Text(s.save),
        ),
      ],
    );
  }
}

class _BranchRoleEditor extends StatefulWidget {
  const _BranchRoleEditor({required this.member, required this.roles});

  final BranchMemberRoleAssignment member;
  final List<CompanyRoleDefinition> roles;

  @override
  State<_BranchRoleEditor> createState() => _BranchRoleEditorState();
}

class _BranchRoleEditorState extends State<_BranchRoleEditor> {
  late final Set<String> _selected = {...widget.member.roles};

  @override
  Widget build(BuildContext context) {
    final strings = AppLocalizations.of(context)!;
    return AlertDialog(
      title: Text(
        _accessText(
          context,
          'أدوار الفرع لـ ${widget.member.username}',
          'Branch roles for ${widget.member.username}',
          'Rôles de succursale pour ${widget.member.username}',
        ),
      ),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final role in widget.roles)
                CheckboxListTile(
                  key: ValueKey('branch-access-role-${role.roleCode}'),
                  value: _selected.contains(role.roleCode),
                  title: Text(role.title),
                  subtitle: Text(
                    '${role.roleCode} · ${role.permissions.join(', ')}',
                    textDirection: TextDirection.ltr,
                  ),
                  controlAffinity: ListTileControlAffinity.leading,
                  onChanged: (checked) => setState(() {
                    if (checked == true) {
                      _selected.add(role.roleCode);
                    } else {
                      _selected.remove(role.roleCode);
                    }
                  }),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(strings.cancel),
        ),
        FilledButton(
          key: const ValueKey('branch-access-save-roles'),
          onPressed: () => Navigator.pop(context, _selected.toList()..sort()),
          child: Text(strings.save),
        ),
      ],
    );
  }
}

class _RoleApprovalPolicyEditor extends StatefulWidget {
  const _RoleApprovalPolicyEditor({
    required this.permissions,
    required this.policies,
    this.initialPermission,
  });

  final List<String> permissions;
  final List<RoleApprovalPolicy> policies;
  final String? initialPermission;

  @override
  State<_RoleApprovalPolicyEditor> createState() =>
      _RoleApprovalPolicyEditorState();
}

class _RoleApprovalPolicyEditorState extends State<_RoleApprovalPolicyEditor> {
  late String _permission = widget.initialPermission ??
      (widget.policies.isEmpty
          ? widget.permissions.first
          : widget.policies.first.permission);
  late int _levels = _initialLevels;

  int get _initialLevels {
    final policy = widget.policies.where(
      (row) => row.permission == _permission,
    );
    return policy.isEmpty ? 2 : policy.first.approvalLevels.clamp(2, 8).toInt();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(_accessText(context, 'إعداد الموافقة', 'Approval policy', 'Politique d’approbation')),
    content: SizedBox(
      width: 480,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          DropdownButtonFormField<String>(
            key: const ValueKey('role-policy-permission'),
            initialValue: _permission,
            decoration: InputDecoration(labelText: _accessText(context, 'الصلاحية', 'Permission', 'Permission')),
            items: [
              for (final permission in widget.permissions)
                DropdownMenuItem(value: permission, child: Text(permission, textDirection: TextDirection.ltr)),
            ],
            onChanged: (value) => setState(() {
              _permission = value ?? _permission;
              final policy = widget.policies.where(
                (row) => row.permission == _permission,
              );
              _levels = policy.isEmpty ? 2 : policy.first.approvalLevels;
            }),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<int>(
            key: const ValueKey('role-policy-levels'),
            initialValue: _levels,
            decoration: InputDecoration(labelText: _accessText(context, 'عدد مراحل الموافقة', 'Approval levels', 'Niveaux d’approbation')),
            items: [
              for (var level = 2; level <= 8; level++)
                DropdownMenuItem(value: level, child: Text('$level')),
            ],
            onChanged: (value) => setState(() => _levels = value ?? _levels),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(_accessText(context, 'إلغاء', 'Cancel', 'Annuler'))),
      FilledButton(
        key: const ValueKey('role-policy-save'),
        onPressed: () => Navigator.pop(context, (permission: _permission, levels: _levels)),
        child: Text(_accessText(context, 'حفظ', 'Save', 'Enregistrer')),
      ),
    ],
  );
}

class _RoleDelegationDraft {
  const _RoleDelegationDraft({
    required this.delegateId,
    required this.permissions,
    required this.startsAt,
    required this.endsAt,
  });

  final String delegateId;
  final List<String> permissions;
  final DateTime startsAt, endsAt;
}

class _RoleDelegationEditor extends StatefulWidget {
  const _RoleDelegationEditor({
    required this.members,
    required this.permissions,
  });

  final List<CompanyMemberRoles> members;
  final List<String> permissions;

  @override
  State<_RoleDelegationEditor> createState() => _RoleDelegationEditorState();
}

class _RoleDelegationEditorState extends State<_RoleDelegationEditor> {
  late String _delegateId = widget.members.first.userId;
  final Set<String> _permissions = {};
  DateTime _startsAt = DateTime.now();
  DateTime _endsAt = DateTime.now().add(const Duration(days: 1));

  Future<DateTime?> _pickDate(DateTime initial) => showDatePicker(
    context: context,
    initialDate: initial,
    firstDate: DateTime.now().subtract(const Duration(days: 1)),
    lastDate: DateTime.now().add(const Duration(days: 3660)),
  );

  Future<void> _pickStart() async {
    final selected = await _pickDate(_startsAt);
    if (selected != null) setState(() => _startsAt = selected);
  }

  Future<void> _pickEnd() async {
    final selected = await _pickDate(_endsAt);
    if (selected != null) setState(() => _endsAt = selected);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(_accessText(context, 'تفويض مؤقت', 'Temporary delegation', 'Délégation temporaire')),
    content: SizedBox(
      width: 520,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            DropdownButtonFormField<String>(
              key: const ValueKey('role-delegation-member'),
              initialValue: _delegateId,
              decoration: InputDecoration(labelText: _accessText(context, 'المفوّض إليه', 'Delegate', 'Délégué')),
              items: [
                for (final member in widget.members)
                  DropdownMenuItem(value: member.userId, child: Text(member.username)),
              ],
              onChanged: (value) => setState(() => _delegateId = value ?? _delegateId),
            ),
            const SizedBox(height: 8),
            for (final permission in widget.permissions)
              CheckboxListTile(
                dense: true,
                key: ValueKey('role-delegation-permission-$permission'),
                value: _permissions.contains(permission),
                title: Text(permission, textDirection: TextDirection.ltr),
                onChanged: (value) => setState(() {
                  if (value == true) {
                    _permissions.add(permission);
                  } else {
                    _permissions.remove(permission);
                  }
                }),
              ),
            ListTile(
              title: Text(_accessText(context, 'يبدأ', 'Starts', 'Commence')),
              subtitle: Text(_startsAt.toLocal().toString()),
              trailing: IconButton(onPressed: _pickStart, icon: const Icon(Icons.calendar_today)),
            ),
            ListTile(
              title: Text(_accessText(context, 'ينتهي', 'Ends', 'Se termine')),
              subtitle: Text(_endsAt.toLocal().toString()),
              trailing: IconButton(onPressed: _pickEnd, icon: const Icon(Icons.calendar_today)),
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(_accessText(context, 'إلغاء', 'Cancel', 'Annuler'))),
      FilledButton(
        key: const ValueKey('role-delegation-save'),
        onPressed: _permissions.isEmpty || !_endsAt.isAfter(_startsAt)
            ? null
            : () => Navigator.pop(
                context,
                _RoleDelegationDraft(
                  delegateId: _delegateId,
                  permissions: _permissions.toList()..sort(),
                  startsAt: _startsAt,
                  endsAt: _endsAt,
                ),
              ),
        child: Text(_accessText(context, 'حفظ', 'Save', 'Enregistrer')),
      ),
    ],
  );
}

class _RoleChangeRejectionDialog extends StatefulWidget {
  const _RoleChangeRejectionDialog();

  @override
  State<_RoleChangeRejectionDialog> createState() =>
      _RoleChangeRejectionDialogState();
}

class _RoleChangeRejectionDialogState extends State<_RoleChangeRejectionDialog> {
  final TextEditingController _reason = TextEditingController();

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(_accessText(context, 'رفض طلب تغيير الأدوار', 'Reject role change', 'Refuser le changement de rôle')),
    content: TextField(
      key: const ValueKey('role-change-rejection-reason'),
      controller: _reason,
      maxLength: 1000,
      minLines: 2,
      maxLines: 5,
      decoration: InputDecoration(labelText: _accessText(context, 'سبب الرفض', 'Reason for rejection', 'Motif du refus')),
      onChanged: (_) => setState(() {}),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(_accessText(context, 'إلغاء', 'Cancel', 'Annuler'))),
      FilledButton(
        onPressed: _reason.text.trim().isEmpty
            ? null
            : () => Navigator.pop(context, _reason.text.trim()),
        child: Text(_accessText(context, 'رفض', 'Reject', 'Rejeter')),
      ),
    ],
  );
}
