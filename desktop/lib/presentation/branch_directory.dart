import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/providers.dart';
import '../data/branch_record.dart';
import '../data/host_client.dart';
import '../l10n/generated/app_localizations.dart';
import 'employee_directory.dart';

final _branches = FutureProvider.autoDispose
    .family<BranchDirectoryResult, String>((ref, companyId) async {
      final token = ref.watch(sessionProvider);
      if (token == null) throw const HostError(ApiFailure.unauthorized);
      return ref.watch(hostProvider).listBranches(token, companyId);
    });

String _problem(AppLocalizations s, Object problem) => switch (problem) {
  HostError(reason: ApiFailure.unauthorized) => s.sessionExpired,
  HostError(reason: ApiFailure.forbidden) => s.accessDenied,
  HostError(
    reason: ApiFailure.conflict,
    code: 'branch_has_active_employees',
  ) => s.branchHasActiveEmployees,
  HostError(reason: ApiFailure.conflict) => s.branchConflict,
  _ => s.serverUnavailable,
};

class BranchDirectory extends ConsumerWidget {
  const BranchDirectory(this.company, {super.key});
  final Company company;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = AppLocalizations.of(context)!;
    final locale = Localizations.localeOf(context).languageCode;
    final provider = _branches(company.id);
    final data = ref.watch(provider);
    void reload() => ref.invalidate(provider);
    Future<void> edit(BranchRecord? branch) async {
      final saved = await showDialog<bool>(
        context: context,
        builder: (_) => _BranchForm(company: company, branch: branch),
      );
      if (context.mounted && saved == true) reload();
    }

    Future<void> archive(BranchRecord branch) async {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(s.archiveBranch),
          content: Text(s.archiveBranchPrompt),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(s.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(s.archiveBranch),
            ),
          ],
        ),
      );
      if (!context.mounted || confirmed != true) return;
      final token = ref.read(sessionProvider);
      if (token == null) return;
      try {
        await ref
            .read(hostProvider)
            .archiveBranch(token, company.id, branch, newOperationId());
        if (context.mounted) reload();
      } catch (error) {
        if (context.mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text(_problem(s, error))));
        }
      }
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(company.name(locale)),
        actions: [
          IconButton(
            tooltip: Localizations.localeOf(context).languageCode == 'ar'
                ? 'الموظفون'
                : Localizations.localeOf(context).languageCode == 'fr'
                ? 'Salariés'
                : 'Employees',
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => EmployeeDirectoryPage(company: company),
              ),
            ),
            icon: const Icon(Icons.people_alt_outlined),
          ),
          IconButton(
            onPressed: reload,
            tooltip: s.refresh,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1100),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  runSpacing: 12,
                  children: [
                    Text(
                      s.branches,
                      style: Theme.of(context).textTheme.headlineMedium,
                    ),
                    if (data.value?.canManage == true)
                      FilledButton.icon(
                        onPressed: () => edit(null),
                        icon: const Icon(Icons.add),
                        label: Text(s.addBranch),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: data.when(
                  loading: () =>
                      const Center(child: CircularProgressIndicator()),
                  error: (error, _) => Center(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(_problem(s, error)),
                    ),
                  ),
                  data: (result) => result.items.isEmpty
                      ? Center(child: Text(s.noBranches))
                      : ListView.builder(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          itemCount: result.items.length,
                          itemBuilder: (context, index) {
                            final branch = result.items[index];
                            return Card(
                              child: ListTile(
                                leading: const Icon(Icons.store_outlined),
                                title: Text(
                                  branch.names[locale] ?? branch.code,
                                ),
                                subtitle: Text(
                                  branch.archived
                                      ? '${branch.code} · ${s.archived}'
                                      : branch.code,
                                ),
                                trailing: result.canManage && !branch.archived
                                    ? PopupMenuButton<bool>(
                                        onSelected: (remove) => remove
                                            ? archive(branch)
                                            : edit(branch),
                                        itemBuilder: (context) => [
                                          PopupMenuItem(
                                            value: false,
                                            child: Text(s.editBranch),
                                          ),
                                          PopupMenuItem(
                                            value: true,
                                            child: Text(s.archiveBranch),
                                          ),
                                        ],
                                      )
                                    : null,
                              ),
                            );
                          },
                        ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BranchForm extends ConsumerStatefulWidget {
  const _BranchForm({required this.company, required this.branch});
  final Company company;
  final BranchRecord? branch;

  @override
  ConsumerState<_BranchForm> createState() => _BranchFormState();
}

class _BranchFormState extends ConsumerState<_BranchForm> {
  final _form = GlobalKey<FormState>();
  late final _code = TextEditingController(text: widget.branch?.code);
  late final _names = {
    for (final lang in ['ar', 'en', 'fr'])
      lang: TextEditingController(text: widget.branch?.names[lang]),
  };
  String? _id;
  String? _previousPayload;
  Object? _error;
  bool _busy = false;

  @override
  void dispose() {
    _code.dispose();
    for (final controller in _names.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy || !_form.currentState!.validate()) return;
    final token = ref.read(sessionProvider);
    if (token == null) {
      setState(() => _error = const HostError(ApiFailure.unauthorized));
      return;
    }
    final data = {
      'code': _code.text.trim().toUpperCase(),
      for (final entry in _names.entries)
        'name_${entry.key}': entry.value.text.trim(),
    };
    final signature = jsonEncode(data);
    if (signature != _previousPayload) {
      _previousPayload = signature;
      _id = newOperationId();
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref
          .read(hostProvider)
          .writeBranch(
            token,
            widget.company.id,
            _id!,
            data,
            branch: widget.branch,
          );
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppLocalizations.of(context)!;
    final labels = {
      'ar': s.branchNameArabic,
      'en': s.branchNameEnglish,
      'fr': s.branchNameFrench,
    };
    return AlertDialog(
      scrollable: true,
      title: Text(widget.branch == null ? s.addBranch : s.editBranch),
      content: Form(
        key: _form,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextFormField(
                controller: _code,
                enabled: !_busy,
                maxLength: 20,
                decoration: InputDecoration(
                  labelText: s.branchCode,
                  counterText: '',
                ),
                validator: (value) =>
                    RegExp(
                      r'^[A-Z0-9_-]{2,20}$',
                    ).hasMatch((value ?? '').trim().toUpperCase())
                    ? null
                    : s.invalidBranchCode,
              ),
              for (final lang in labels.keys)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: TextFormField(
                    controller: _names[lang],
                    enabled: !_busy,
                    maxLength: 160,
                    textDirection: lang == 'ar'
                        ? TextDirection.rtl
                        : TextDirection.ltr,
                    decoration: InputDecoration(
                      labelText: labels[lang],
                      counterText: '',
                    ),
                    validator: (value) => value == null || value.trim().isEmpty
                        ? s.requiredField
                        : null,
                  ),
                ),
              if (_error case final Object issue)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    _problem(s, issue),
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
