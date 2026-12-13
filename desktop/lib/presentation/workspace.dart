import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/providers.dart';
import '../data/host_client.dart';
import '../l10n/generated/app_localizations.dart';
import 'company_dashboard.dart';
import 'company_profile.dart';
import 'employee_benefits.dart';
import 'organization_directory.dart';
import '../data/branch_record.dart';

String _errorText(AppLocalizations strings, Object error) => switch (error) {
  HostError(reason: ApiFailure.invalidCredentials) =>
    strings.invalidCredentials,
  HostError(reason: ApiFailure.unauthorized) => strings.sessionExpired,
  HostError(reason: ApiFailure.rateLimited) => strings.rateLimited,
  _ => strings.serverUnavailable,
};

class Workspace extends ConsumerWidget {
  const Workspace({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strings = AppLocalizations.of(context)!;
    final signedIn = ref.watch(sessionProvider) != null;
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            Icon(Icons.hub_outlined, color: colors.primary),
            const SizedBox(width: 12),
            Flexible(
              child: Text(strings.appTitle, overflow: TextOverflow.ellipsis),
            ),
          ],
        ),
        actions: [
          const _AppearanceMenu(),
          if (signedIn)
            IconButton(
              tooltip: strings.signOut,
              icon: const Icon(Icons.logout),
              onPressed: () async {
                try {
                  await ref.read(sessionProvider.notifier).signOut();
                } catch (error) {
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(_errorText(strings, error))),
                    );
                  }
                }
              },
            ),
          const SizedBox(width: 6),
        ],
      ),
      body: signedIn ? const _CompanyDirectory() : const _SignIn(),
    );
  }
}

enum _Choice { ar, en, fr, system, light, dark }

class _AppearanceMenu extends ConsumerWidget {
  const _AppearanceMenu();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strings = AppLocalizations.of(context)!;
    final appearance = ref.watch(appearanceProvider);
    final themes = {
      _Choice.system: strings.systemTheme,
      _Choice.light: strings.lightTheme,
      _Choice.dark: strings.darkTheme,
    };
    final languages = {
      _Choice.ar: strings.arabic,
      _Choice.en: strings.english,
      _Choice.fr: strings.french,
    };
    return PopupMenuButton<_Choice>(
      tooltip: '${strings.language} · ${strings.appearance}',
      icon: const Icon(Icons.tune),
      onSelected: (choice) {
        final controller = ref.read(appearanceProvider.notifier);
        if (languages.containsKey(choice)) {
          controller.setLocale(Locale(choice.name));
        } else {
          controller.setTheme(ThemeMode.values.byName(choice.name));
        }
      },
      itemBuilder: (_) => [
        for (final entry in languages.entries)
          CheckedPopupMenuItem(
            value: entry.key,
            checked: appearance.locale.languageCode == entry.key.name,
            child: Text(entry.value),
          ),
        const PopupMenuDivider(),
        for (final entry in themes.entries)
          CheckedPopupMenuItem(
            value: entry.key,
            checked: appearance.theme.name == entry.key.name,
            child: Text(entry.value),
          ),
      ],
    );
  }
}

class _SignIn extends ConsumerStatefulWidget {
  const _SignIn();
  @override
  ConsumerState<_SignIn> createState() => _SignInState();
}

class _SignInState extends ConsumerState<_SignIn> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _password = TextEditingController();
  Object? _error;
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy || !_form.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref
          .read(sessionProvider.notifier)
          .signIn(_name.text, _password.text);
    } catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    String? requiredText(String? value) =>
        value == null || value.isEmpty ? strings.requiredField : null;
    return LayoutBuilder(
      builder: (context, bounds) => SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: (bounds.maxHeight - 32)
                .clamp(0, double.infinity)
                .toDouble(),
          ),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 500),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Form(
                    key: _form,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: CircleAvatar(
                            backgroundColor: theme.colorScheme.primaryContainer,
                            foregroundColor:
                                theme.colorScheme.onPrimaryContainer,
                            child: const Icon(Icons.lock_outline),
                          ),
                        ),
                        const SizedBox(height: 20),
                        Text(
                          strings.signInHeading,
                          style: theme.textTheme.headlineSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          strings.signInDetail,
                          style: TextStyle(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 20),
                        TextFormField(
                          controller: _name,
                          enabled: !_busy,
                          maxLength: 80,
                          textInputAction: TextInputAction.next,
                          autofillHints: const [AutofillHints.username],
                          decoration: InputDecoration(
                            labelText: strings.username,
                            counterText: '',
                          ),
                          validator: (value) => requiredText(value?.trim()),
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: _password,
                          enabled: !_busy,
                          obscureText: true,
                          textInputAction: TextInputAction.done,
                          autofillHints: const [AutofillHints.password],
                          decoration: InputDecoration(
                            labelText: strings.password,
                          ),
                          validator: requiredText,
                          onFieldSubmitted: (_) => _submit(),
                        ),
                        if (_error case final Object error) ...[
                          const SizedBox(height: 12),
                          Semantics(
                            liveRegion: true,
                            child: Text(
                              _errorText(strings, error),
                              style: TextStyle(color: theme.colorScheme.error),
                            ),
                          ),
                        ],
                        const SizedBox(height: 18),
                        FilledButton(
                          onPressed: _busy ? null : _submit,
                          child: _busy
                              ? const SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : Text(strings.signIn),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _CompanyDirectory extends ConsumerStatefulWidget {
  const _CompanyDirectory();
  @override
  ConsumerState<_CompanyDirectory> createState() => _CompanyDirectoryState();
}

class _CompanyDirectoryState extends ConsumerState<_CompanyDirectory> {
  var _query = '';
  final _archiveOperations = <(String, int), String>{};

  Future<void> _benefitsCatalog(Company company) async {
    await showDialog<void>(
      context: context,
      builder: (_) => EmployeeBenefitsCatalogDialog(company: company),
    );
  }

  Future<void> _profile({Company? company, bool readOnly = false}) async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => CompanyProfile(company: company, readOnly: readOnly),
    );
    if (mounted && saved == true) ref.invalidate(companiesProvider);
  }

  Future<void> _archive(Company company) async {
    final s = AppLocalizations.of(context)!;
    final title = company.name(Localizations.localeOf(context).languageCode);
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('${s.archiveCompany} · $title'),
        content: Text(s.archiveCompanyPrompt),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(s.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(s.archiveCompany),
          ),
        ],
      ),
    );
    if (!mounted || accepted != true) return;
    final token = ref.read(sessionProvider);
    if (token == null) return;
    final key = (company.id, company.version);
    try {
      await ref
          .read(hostProvider)
          .archiveCompany(
            token,
            _archiveOperations.putIfAbsent(key, newOperationId),
            company,
          );
      if (mounted) {
        _archiveOperations.remove(key);
        ref.invalidate(companiesProvider);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(companyError(s, e))));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppLocalizations.of(context)!;
    final locale = Localizations.localeOf(context).languageCode;
    final companies = ref.watch(companiesProvider);
    return LayoutBuilder(
      builder: (context, bounds) {
        final padding = bounds.maxWidth >= 880 ? 32.0 : 16.0;
        return CustomScrollView(
          slivers: [
            SliverPadding(
              padding: EdgeInsets.fromLTRB(padding, 24, padding, 12),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      '${strings.workspace} / ${strings.companies}',
                      style: Theme.of(context).textTheme.labelLarge,
                    ),
                    Text(
                      strings.companyDirectory,
                      style: Theme.of(context).textTheme.headlineMedium
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    Text(strings.companyIntro),
                    const SizedBox(height: 16),
                    Wrap(
                      spacing: 12,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 340),
                          child: TextField(
                            onChanged: (value) => setState(
                              () => _query = value.trim().toLowerCase(),
                            ),
                            decoration: InputDecoration(
                              prefixIcon: const Icon(Icons.search),
                              labelText: strings.searchCompanies,
                            ),
                          ),
                        ),
                        if (companies.value?.canCreate == true)
                          FilledButton.icon(
                            onPressed: () => _profile(),
                            icon: const Icon(Icons.add_business_outlined),
                            label: Text(strings.addCompany),
                          ),
                        IconButton.outlined(
                          onPressed: () => ref.invalidate(companiesProvider),
                          tooltip: strings.refresh,
                          icon: const Icon(Icons.refresh),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            SliverPadding(
              padding: EdgeInsets.symmetric(horizontal: padding, vertical: 8),
              sliver: companies.when(
                loading: () => const SliverToBoxAdapter(
                  child: Center(child: CircularProgressIndicator()),
                ),
                error: (error, _) => SliverToBoxAdapter(
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Wrap(
                        spacing: 12,
                        runSpacing: 8,
                        children: [
                          Text(_errorText(strings, error)),
                          if (error is HostError &&
                              error.reason == ApiFailure.unauthorized)
                            TextButton(
                              onPressed: () {
                                final token = ref.read(sessionProvider);
                                if (token != null) {
                                  ref
                                      .read(sessionProvider.notifier)
                                      .expire(token);
                                }
                              },
                              child: Text(strings.signIn),
                            )
                          else
                            TextButton(
                              onPressed: () =>
                                  ref.invalidate(companiesProvider),
                              child: Text(strings.retry),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
                data: (directory) {
                  final items = directory.items;
                  final filtered = items
                      .where(
                        (company) =>
                            company.code.toLowerCase().contains(_query) ||
                            company.names.values.any(
                              (name) => name.toLowerCase().contains(_query),
                            ),
                      )
                      .toList();
                  if (filtered.isEmpty) {
                    return SliverToBoxAdapter(
                      child: Card(
                        child: Padding(
                          padding: const EdgeInsets.all(18),
                          child: Text(
                            items.isEmpty
                                ? strings.noCompanies
                                : strings.noSearchResults,
                          ),
                        ),
                      ),
                    );
                  }
                  return SliverList.builder(
                    itemCount: filtered.length,
                    itemBuilder: (context, index) {
                      final company = filtered[index];
                      return Card(
                        child: ListTile(
                          onTap: () => Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) =>
                                  CompanyDashboardPage(company: company),
                            ),
                          ),
                          trailing: PopupMenuButton<String>(
                            onSelected: (action) {
                              switch (action) {
                                case 'profile':
                                  _profile(company: company, readOnly: true);
                                case 'edit':
                                  _profile(company: company);
                                case 'archive':
                                  _archive(company);
                                case 'organization':
                                  Navigator.of(context).push(
                                    MaterialPageRoute<void>(
                                      builder: (_) => OrganizationDirectory(
                                        company: company,
                                      ),
                                    ),
                                  );
                                case 'benefits_catalog':
                                  _benefitsCatalog(company);
                              }
                            },
                            itemBuilder: (_) => [
                              PopupMenuItem(
                                value: 'profile',
                                child: Text(strings.companyProfile),
                              ),
                              PopupMenuItem(
                                value: 'benefits_catalog',
                                child: Text(
                                  switch (Localizations.localeOf(context).languageCode) {
                                    'ar' => 'كتالوج المزايا',
                                    'fr' => 'Catalogue des avantages',
                                    _ => 'Benefits catalog',
                                  },
                                ),
                              ),
                              if (company.canReadOrganization)
                                PopupMenuItem(
                                  value: 'organization',
                                  child: Text(strings.organizationUnits),
                                ),
                              if (company.canManage)
                                PopupMenuItem(
                                  value: 'edit',
                                  child: Text(strings.editCompany),
                                ),
                              if (company.canManage)
                                PopupMenuItem(
                                  value: 'archive',
                                  child: Text(strings.archiveCompany),
                                ),
                            ],
                          ),
                          leading: const Icon(Icons.apartment_outlined),
                          title: Text(company.name(locale)),
                          subtitle: Text(
                            company.code,
                            textDirection: TextDirection.ltr,
                          ),
                        ),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  }
}
