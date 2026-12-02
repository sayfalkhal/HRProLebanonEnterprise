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
  final Set<String> _saving = {};
  bool _canManage = false;
  bool _loading = true;
  Object? _error;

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
      }
    } catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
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
    if (roles == null || !mounted) return;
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
      setState(() {
        _members = [
          for (final row in _members)
            if (row.userId == member.userId) updated else row,
        ];
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _accessText(
              context,
              'تم حفظ أدوار العضو.',
              'Member roles saved.',
              'Les rôles du membre ont été enregistrés.',
            ),
          ),
        ),
      );
    } catch (error) {
      if (mounted) {
        final stale =
            error is HostError && error.reason == ApiFailure.conflict;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(_saveError(error))),
        );
        if (stale) await _load();
      }
    } finally {
      if (mounted) setState(() => _saving.remove(member.userId));
    }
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
