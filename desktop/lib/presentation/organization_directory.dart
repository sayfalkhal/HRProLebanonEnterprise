import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../application/providers.dart';
import '../data/branch_record.dart';
import '../data/host_client.dart';
import '../l10n/generated/app_localizations.dart';

String organizationError(AppLocalizations s, Object error) => switch (error) {
  HostError(
    reason: ApiFailure.conflict,
    code: 'organization_subtree_has_current_assignments',
  ) => s.organizationSubtreeHasCurrentAssignments,
  HostError(
    reason: ApiFailure.conflict,
    code: 'organization_conflict',
  ) => s.organizationRefreshAndRetry,
  HostError(
    reason: ApiFailure.unavailable,
    code: 'organization_subtree_too_large',
  ) => s.organizationSubtreeTooLarge,
  HostError(
    reason: ApiFailure.conflict,
    code: 'organization_unit_has_active_employees',
  ) => s.organizationUnitHasActiveEmployees,
  HostError(reason: ApiFailure.conflict) => s.organizationConflict,
  HostError(reason: ApiFailure.forbidden) => s.accessDenied,
  HostError(reason: ApiFailure.unauthorized) => s.sessionExpired,
  _ => s.serverUnavailable,
};
final _directory = FutureProvider.autoDispose
    .family<OrganizationDirectoryResult, String>((ref, id) async {
      final token = ref.watch(sessionProvider);
      if (token == null) throw const HostError(ApiFailure.unauthorized);
      return ref.watch(hostProvider).organizationUnits(token, id);
    });

class OrganizationDirectory extends ConsumerWidget {
  const OrganizationDirectory({super.key, required this.company});
  final Company company;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = AppLocalizations.of(context)!;
    final lang = Localizations.localeOf(context).languageCode;
    final provider = _directory(company.id);
    final result = ref.watch(provider);
    Future<void> edit(
      OrganizationDirectoryResult data, {
      OrganizationUnit? unit,
    }) async {
      final saved = await showDialog<bool>(
        context: context,
        builder: (_) => _UnitForm(company: company, data: data, unit: unit),
      );
      if (context.mounted && saved == true) ref.invalidate(provider);
    }

    Future<void> archive(OrganizationUnit unit) async {
      final accepted = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(s.archiveOrganizationUnit),
          content: Text(s.archiveOrganizationPrompt),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: Text(s.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: Text(s.archiveOrganizationUnit),
            ),
          ],
        ),
      );
      if (!context.mounted || accepted != true) return;
      final token = ref.read(sessionProvider);
      if (token == null) return;
      try {
        await ref
            .read(hostProvider)
            .archiveOrganizationUnit(token, company.id, unit, newOperationId());
        if (context.mounted) ref.invalidate(provider);
      } catch (error) {
        if (context.mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text(organizationError(s, error))));
        }
      }
    }

    String kind(String v) => switch (v) {
      'department' => s.department,
      'section' => s.section,
      'team' => s.team,
      'cost_center' => s.costCenter,
      _ => v,
    };
    return Scaffold(
      appBar: AppBar(
        title: Text(s.organizationUnits),
        actions: [
          IconButton(
            tooltip: s.refresh,
            onPressed: () => ref.invalidate(provider),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: result.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(organizationError(s, e)),
              TextButton(
                onPressed: () => ref.invalidate(provider),
                child: Text(s.retry),
              ),
            ],
          ),
        ),
        data: (data) => Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1100),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    runSpacing: 10,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            company.name(lang),
                            style: Theme.of(context).textTheme.labelLarge,
                          ),
                          Text(
                            s.organizationIntro,
                            style: Theme.of(context).textTheme.headlineSmall,
                          ),
                        ],
                      ),
                      if (data.canManage)
                        FilledButton.icon(
                          onPressed: () => edit(data),
                          icon: const Icon(Icons.add),
                          label: Text(s.addOrganizationUnit),
                        ),
                    ],
                  ),
                ),
                Expanded(
                  child: data.items.isEmpty
                      ? Center(child: Text(s.emptyOrganization))
                      : ListView.builder(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          itemCount: data.items.length,
                          itemBuilder: (context, index) {
                            final u = data.items[index];
                            final details = [
                              u.code,
                              if (u.parentCode != null)
                                '${s.parentUnit}: ${u.parentCode!}',
                              if (u.branchCode != null)
                                '${s.branches}: ${u.branchCode!}',
                              if (u.archived) s.archived,
                            ].join(' · ');
                            return Card(
                              child: ListTile(
                                contentPadding: EdgeInsetsDirectional.only(
                                  start: 16 + u.depth * 22,
                                  end: 8,
                                ),
                                leading: Icon(switch (u.kind) {
                                  'department' => Icons.apartment_outlined,
                                  'section' => Icons.domain_outlined,
                                  'team' => Icons.groups_outlined,
                                  _ => Icons.account_balance_wallet_outlined,
                                }),
                                title: Text(
                                  '${u.name(lang)} · ${kind(u.kind)}',
                                ),
                                subtitle: Text(
                                  details,
                                  textDirection: TextDirection.ltr,
                                ),
                                trailing: data.canManage && !u.archived
                                    ? PopupMenuButton<String>(
                                        onSelected: (v) => v == 'edit'
                                            ? edit(data, unit: u)
                                            : archive(u),
                                        itemBuilder: (_) => [
                                          PopupMenuItem(
                                            value: 'edit',
                                            child: Text(s.editOrganizationUnit),
                                          ),
                                          PopupMenuItem(
                                            value: 'archive',
                                            child: Text(
                                              s.archiveOrganizationUnit,
                                            ),
                                          ),
                                        ],
                                      )
                                    : null,
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _UnitForm extends ConsumerStatefulWidget {
  const _UnitForm({required this.company, required this.data, this.unit});
  final Company company;
  final OrganizationDirectoryResult data;
  final OrganizationUnit? unit;
  @override
  ConsumerState<_UnitForm> createState() => _UnitFormState();
}

class _UnitFormState extends ConsumerState<_UnitForm> {
  final _form = GlobalKey<FormState>();
  late final _code = TextEditingController(text: widget.unit?.code);
  late final _names = {
    for (final l in ['ar', 'en', 'fr'])
      l: TextEditingController(text: widget.unit?.names[l]),
  };
  late String _kind = widget.unit?.kind ?? 'department';
  String? _branch, _parent, _operation, _signature;
  Object? _problem;
  bool _busy = false;
  static const _allowed = {
    'department': <String>{},
    'section': {'department'},
    'team': {'department', 'section'},
    'cost_center': {'department', 'section', 'team'},
  };
  @override
  void initState() {
    super.initState();
    _branch = widget.unit?.branchId;
    _parent = widget.unit?.parentId;
  }

  @override
  void dispose() {
    _code.dispose();
    for (final c in _names.values) {
      c.dispose();
    }
    super.dispose();
  }

  Map<String, int> _subtreeVersions(OrganizationUnit root) {
    final children = <String, List<OrganizationUnit>>{};
    for (final candidate in widget.data.items) {
      final parentId = candidate.parentId;
      if (parentId == null) continue;
      children.putIfAbsent(parentId, () => []).add(candidate);
    }
    final versions = <String, int>{};
    final visited = <String>{root.id};
    final pending = <String>[root.id];
    while (pending.isNotEmpty) {
      final parentId = pending.removeLast();
      for (final child in children[parentId] ?? const <OrganizationUnit>[]) {
        if (!visited.add(child.id)) continue;
        versions[child.id] = child.version;
        pending.add(child.id);
      }
    }
    return versions;
  }

  Future<void> _save() async {
    if (_busy) return;
    if (!widget.data.canManage) {
      setState(() => _problem = const HostError(ApiFailure.forbidden));
      return;
    }
    if (!_form.currentState!.validate()) return;
    final token = ref.read(sessionProvider);
    if (token == null) {
      setState(() => _problem = const HostError(ApiFailure.unauthorized));
      return;
    }
    // Keep the submitted parent consistent with the options the operator can
    // actually select. A stale or archived parent can remain in _parent when
    // the directory refreshes or a parent is removed from the company tree.
    final selectedParent = _parent;
    final validParent = selectedParent != null &&
            widget.data.items.any(
              (candidate) =>
                  candidate.id == selectedParent &&
                  candidate.id != widget.unit?.id &&
                  !candidate.archived &&
                  candidate.branchId == _branch &&
                  _allowed[_kind]!.contains(candidate.kind),
            )
        ? selectedParent
        : null;
    if (selectedParent != null && validParent == null) {
      setState(() => _problem = const HostError(ApiFailure.conflict));
      return;
    }
    final values = <String, Object?>{
      'kind': _kind,
      'code': _code.text.trim().toUpperCase(),
      for (final e in _names.entries) 'name_${e.key}': e.value.text.trim(),
      'branch_id': _branch,
      'parent_id': validParent,
    };
    final movingSubtree =
        widget.unit != null && _branch != widget.unit!.branchId;
    if (movingSubtree) {
      final accepted = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(
            AppLocalizations.of(dialogContext)!.organizationMoveSubtreeTitle,
          ),
          content: Text(
            AppLocalizations.of(dialogContext)!
                .organizationMoveSubtreeConfirmation,
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(AppLocalizations.of(dialogContext)!.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: Text(
                AppLocalizations.of(dialogContext)!.organizationMoveSubtreeAction,
              ),
            ),
          ],
        ),
      );
      if (!mounted || accepted != true) return;
      values.addAll({
        'source_branch_id': widget.unit!.branchId,
        'subtree_versions': _subtreeVersions(widget.unit!),
      });
    }
    final signature = jsonEncode(values);
    if (signature != _signature) {
      _signature = signature;
      _operation = newOperationId();
    }
    setState(() => _busy = true);
    try {
      await ref
          .read(hostProvider)
          .writeOrganizationUnit(
            token,
            widget.company.id,
            _operation!,
            values,
            unit: widget.unit,
          );
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) setState(() => _problem = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppLocalizations.of(context)!;
    final lang = Localizations.localeOf(context).languageCode;
    final types = {
      'department': s.department,
      'section': s.section,
      'team': s.team,
      'cost_center': s.costCenter,
    };
    final labels = {
      'ar': s.unitNameArabic,
      'en': s.unitNameEnglish,
      'fr': s.unitNameFrench,
    };
    final parents = widget.data.items
        .where(
          (u) =>
              !u.archived &&
              u.id != widget.unit?.id &&
              _allowed[_kind]!.contains(u.kind) &&
              u.branchId == _branch,
        )
        .toList();
    final parent = parents.any((u) => u.id == _parent) ? _parent : null;
    void setBranch(String? value) {
      _branch = value;
      final old = widget.data.items.where((u) => u.id == _parent);
      if (old.isEmpty ||
          old.first.archived ||
          old.first.branchId != _branch ||
          !_allowed[_kind]!.contains(old.first.kind)) {
        _parent = null;
      }
    }

    return AlertDialog(
      scrollable: true,
      title: Text(
        widget.unit == null ? s.addOrganizationUnit : s.editOrganizationUnit,
      ),
      content: SizedBox(
        width: 460,
        child: Form(
          key: _form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DropdownButtonFormField<String>(
                key: const ValueKey('organization-kind'),
                initialValue: _kind,
                decoration: InputDecoration(labelText: s.organizationLevel),
                items: [
                  for (final e in types.entries)
                    DropdownMenuItem(value: e.key, child: Text(e.value)),
                ],
                onChanged: _busy
                    ? null
                    : (v) {
                        if (v != null) {
                          setState(() {
                            _kind = v;
                            final old = widget.data.items.where(
                              (u) => u.id == _parent,
                            );
                            if (old.isEmpty ||
                                !_allowed[v]!.contains(old.first.kind)) {
                              _parent = null;
                            }
                          });
                        }
                      },
              ),
              const SizedBox(height: 10),
              TextFormField(
                key: const ValueKey('organization-code'),
                controller: _code,
                enabled: !_busy,
                maxLength: 20,
                decoration: InputDecoration(
                  labelText: s.organizationCode,
                  counterText: '',
                ),
                validator: (v) =>
                    RegExp(
                      r'^[A-Z0-9_-]{2,20}$',
                    ).hasMatch((v ?? '').trim().toUpperCase())
                    ? null
                    : s.invalidBranchCode,
              ),
              for (final e in labels.entries)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: TextFormField(
                    key: ValueKey('organization-name-${e.key}'),
                    controller: _names[e.key],
                    enabled: !_busy,
                    maxLength: 160,
                    textDirection: e.key == 'ar'
                        ? TextDirection.rtl
                        : TextDirection.ltr,
                    decoration: InputDecoration(
                      labelText: e.value,
                      counterText: '',
                    ),
                    validator: (v) =>
                        v == null || v.trim().isEmpty ? s.requiredField : null,
                  ),
                ),
              if (widget.data.branches.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: DropdownButtonFormField<String>(
                    key: const ValueKey('organization-branch'),
                    initialValue: _branch ?? '',
                    decoration: InputDecoration(labelText: s.branches),
                    items: [
                      DropdownMenuItem(value: '', child: Text(s.companyWide)),
                      for (final b in widget.data.branches)
                        DropdownMenuItem(
                          value: b.id,
                          child: Text('${b.names[lang] ?? b.code} · ${b.code}'),
                        ),
                    ],
                    onChanged: _busy
                        ? null
                        : (v) => setState(
                            () => setBranch(v == null || v.isEmpty ? null : v),
                          ),
                  ),
                ),
              if (_allowed[_kind]!.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: DropdownButtonFormField<String>(
                    key: ValueKey(
                      'organization-parent-$_kind-${_branch ?? ''}',
                    ),
                    initialValue: parent ?? '',
                    decoration: InputDecoration(labelText: s.parentUnit),
                    items: [
                      DropdownMenuItem(value: '', child: Text(s.parentUnit)),
                      for (final p in parents)
                        DropdownMenuItem(
                          value: p.id,
                          child: Text('${p.name(lang)} · ${p.code}'),
                        ),
                    ],
                    validator: (v) =>
                        (_kind == 'section' || _kind == 'team') &&
                            (v == null || v.isEmpty)
                        ? s.requiredField
                        : null,
                    onChanged: _busy
                        ? null
                        : (v) => setState(
                            () => _parent = v == null || v.isEmpty ? null : v,
                          ),
                  ),
                ),
              if (_problem case final Object e)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    organizationError(s, e),
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context, false),
          child: Text(s.cancel),
        ),
        FilledButton(onPressed: _busy ? null : _save, child: Text(s.save)),
      ],
    );
  }
}

