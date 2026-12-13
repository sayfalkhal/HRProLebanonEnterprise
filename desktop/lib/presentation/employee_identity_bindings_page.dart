import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/providers.dart';
import '../data/branch_record.dart';
import '../data/employee_identity_binding_client.dart';
import '../data/host_client.dart';

String _identityBindingText(BuildContext context, String ar, String en, String fr) =>
    switch (Localizations.localeOf(context).languageCode) {
      'ar' => ar,
      'fr' => fr,
      _ => en,
    };

class EmployeeIdentityBindingsPage extends ConsumerStatefulWidget {
  const EmployeeIdentityBindingsPage({
    super.key,
    required this.company,
    this.client,
  });

  final Company company;
  final EmployeeIdentityBindingClient? client;

  @override
  ConsumerState<EmployeeIdentityBindingsPage> createState() =>
      _EmployeeIdentityBindingsPageState();
}

class _EmployeeIdentityBindingsPageState
    extends ConsumerState<EmployeeIdentityBindingsPage> {
  List<EmployeeIdentityBinding>? _bindings;
  Object? _error;
  bool _loading = true;
  bool _saving = false;
  final Map<String, String> _operations = {};

  EmployeeIdentityBindingClient get _client =>
      widget.client ?? EmployeeIdentityBindingClient(ref.read(hostProvider));

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<String> _token() async {
    final token = ref.read(sessionProvider);
    if (token == null) throw const IdentityBindingError(IdentityBindingFailure.unauthorized);
    return token;
  }

  Future<void> _load() async {
    setState(() {
      _bindings = null;
      _error = null;
      _loading = true;
    });
    try {
      final bindings = await _client.list(await _token(), widget.company.id);
      if (mounted) setState(() => _bindings = bindings);
    } catch (error) {
      if (mounted) {
        setState(() {
          _bindings = null;
          _error = error;
        });
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _errorLabel(Object error) {
    if (error is IdentityBindingError) {
      return switch (error.reason) {
        IdentityBindingFailure.unauthorized => _identityBindingText(context,
            'انتهت الجلسة. سجّل الدخول مجدداً.',
            'Your session ended. Sign in again.',
            'Votre session a expiré. Reconnectez-vous.'),
        IdentityBindingFailure.reauthenticationRequired => _identityBindingText(context,
            'تعذرت إعادة المصادقة. تحقق من كلمة مرور حسابك الحالي.',
            'Re-authentication failed. Check the password for your signed-in account.',
            'La réauthentification a échoué. Vérifiez le mot de passe du compte connecté.'),
        IdentityBindingFailure.forbidden => _identityBindingText(context,
            'تتطلب إدارة ربط الهوية صلاحية إدارة الشركة.',
            'Managing identity bindings requires company management permission.',
            'La gestion des liens d’identité exige le droit de gestion de l’entreprise.'),
        IdentityBindingFailure.targetUnavailable => _identityBindingText(context,
            'تعذر استخدام أحد الهدفين ضمن هذه الشركة أو لم يعد متاحاً.',
            'One of the targets is unavailable or not usable in this company.',
            'L’une des cibles est indisponible ou ne peut pas être utilisée dans cette entreprise.'),
        IdentityBindingFailure.conflict => _identityBindingText(context,
            'تغير الربط أو تعارض مع ربط قائم. حدّث القائمة قبل المحاولة.',
            'The binding changed or conflicts with an existing binding. Refresh before retrying.',
            'Le lien a changé ou entre en conflit avec un lien existant. Actualisez avant de réessayer.'),
        IdentityBindingFailure.invalid => _identityBindingText(context,
            'تحقق من معرفات UUID المطلوبة.',
            'Check the required UUID values.',
            'Vérifiez les valeurs UUID requises.'),
        IdentityBindingFailure.unavailable => _identityBindingText(context,
            'تعذر تحميل روابط الهوية أو حفظها.',
            'Could not load or save identity bindings.',
            'Impossible de charger ou d’enregistrer les liens d’identité.'),
      };
    }
    return _identityBindingText(context,
        'تعذر تحميل روابط الهوية أو حفظها.',
        'Could not load or save identity bindings.',
        'Impossible de charger ou d’enregistrer les liens d’identité.');
  }

  Future<void> _createBinding() async {
    if (_saving || _bindings == null) return;
    final draft = await showDialog<_IdentityBindingDraft>(
      context: context,
      builder: (_) => const _IdentityBindingDialog(),
    );
    if (draft == null || !mounted) return;
    final signature = 'bind:${draft.employeeId}:${draft.userId}';
    final operation = _operations.putIfAbsent(signature, newOperationId);
    setState(() {
      _saving = true;
      _error = null;
    });
    var password = draft.password;
    try {
      await _client.bind(
        token: await _token(),
        companyId: widget.company.id,
        employeeId: draft.employeeId,
        userId: draft.userId,
        password: password,
        operationId: operation,
      );
      _operations.remove(signature);
      if (mounted) await _load();
    } catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      password = '';
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _revokeBinding(EmployeeIdentityBinding binding) async {
    if (_saving || binding.status != 'active') return;
    final password = await showDialog<String>(
      context: context,
      builder: (_) => const _IdentityBindingRevokeDialog(),
    );
    if (password == null || password.trim().isEmpty || !mounted) return;
    final signature = 'revoke:${binding.id}:${binding.version}';
    final operation = _operations.putIfAbsent(signature, newOperationId);
    setState(() {
      _saving = true;
      _error = null;
    });
    var currentPassword = password;
    try {
      await _client.revoke(
        token: await _token(),
        companyId: widget.company.id,
        binding: binding,
        password: currentPassword,
        operationId: operation,
      );
      _operations.remove(signature);
      if (mounted) await _load();
    } catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      currentPassword = '';
      if (mounted) setState(() => _saving = false);
    }
  }

  String _statusLabel(String status) => switch (status) {
    'active' => _identityBindingText(context, 'نشط', 'Active', 'Actif'),
    'revoked' => _identityBindingText(context, 'ملغى', 'Revoked', 'Révoqué'),
    _ => _identityBindingText(context, 'حالة غير معروفة', 'Unknown status', 'État inconnu'),
  };

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(_identityBindingText(context, 'ربط حسابات الموظفين', 'Employee identity bindings', 'Liens d’identité des employés')),
      actions: [
        IconButton(
          key: const ValueKey('employee-identity-binding-refresh'),
          tooltip: _identityBindingText(context, 'تحديث', 'Refresh', 'Actualiser'),
          onPressed: _loading || _saving ? null : _load,
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(_identityBindingText(context,
          'اربط حساباً مفعّلاً وعضواً قائماً في الشركة بموظف واحد. يتطلب الإنشاء والإلغاء إعادة مصادقة بكلمة مرور حسابك الحالي. لا تنشئ هذه الصفحة حسابات أو دعوات، ولا تخزن كلمة المرور.',
          'Bind an existing enabled company-member account to one employee. Creation and revocation require your current account password for re-authentication. This page does not create accounts or invitations and does not store passwords.',
          'Liez un compte existant et activé, membre de l’entreprise, à un seul employé. La création et la révocation exigent le mot de passe du compte connecté pour réauthentification. Cette page ne crée ni comptes ni invitations et ne stocke pas les mots de passe.'),
        ),
        const SizedBox(height: 12),
        if (_loading) const LinearProgressIndicator(),
        if (_error != null)
          MaterialBanner(
            content: Text(_errorLabel(_error!)),
            actions: [
              TextButton(
                onPressed: _loading || _saving ? null : _load,
                child: Text(_identityBindingText(context, 'إعادة المحاولة', 'Retry', 'Réessayer')),
              ),
            ],
          ),
        if (_bindings case final bindings?) ...[
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                key: const ValueKey('employee-identity-binding-create'),
                onPressed: _saving ? null : _createBinding,
                icon: const Icon(Icons.person_add_alt_1),
                label: Text(_identityBindingText(context, 'إنشاء ربط', 'Create binding', 'Créer un lien')),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(_identityBindingText(context, 'الروابط المسجلة', 'Recorded bindings', 'Liens enregistrés'), style: Theme.of(context).textTheme.titleLarge),
          if (bindings.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(_identityBindingText(context, 'لا توجد روابط حسابات.', 'No account bindings.', 'Aucun lien de compte.')),
            ),
          for (final binding in bindings)
            Card(
              key: ValueKey('employee-identity-binding-${binding.id}'),
              child: ListTile(
                title: Text('${_identityBindingText(context, 'الحالة', 'Status', 'Statut')}: ${_statusLabel(binding.status)} · v${binding.version}'),
                subtitle: SelectableText(
                  '${_identityBindingText(context, 'معرف الموظف', 'Employee ID', 'ID employé')}: ${binding.employeeId}\n'
                  '${_identityBindingText(context, 'معرف الحساب', 'Account ID', 'ID du compte')}: ${binding.userId}\n'
                  '${_identityBindingText(context, 'تاريخ الإنشاء', 'Created', 'Créé')}: ${binding.createdAt}'
                  '${binding.revokedAt == null ? '' : '\n${_identityBindingText(context, 'تاريخ الإلغاء', 'Revoked', 'Révoqué')}: ${binding.revokedAt}'}',
                  textDirection: TextDirection.ltr,
                ),
                trailing: binding.status == 'active'
                    ? TextButton(
                        key: ValueKey('employee-identity-binding-revoke-${binding.id}'),
                        onPressed: _saving ? null : () => _revokeBinding(binding),
                        child: Text(_identityBindingText(context, 'إلغاء الربط', 'Revoke', 'Révoquer')),
                      )
                    : null,
              ),
            ),
        ],
      ],
    ),
  );
}

class _IdentityBindingDraft {
  const _IdentityBindingDraft({
    required this.employeeId,
    required this.userId,
    required this.password,
  });

  final String employeeId;
  final String userId;
  final String password;
}

class _IdentityBindingDialog extends StatefulWidget {
  const _IdentityBindingDialog();

  @override
  State<_IdentityBindingDialog> createState() => _IdentityBindingDialogState();
}

class _IdentityBindingDialogState extends State<_IdentityBindingDialog> {
  final _form = GlobalKey<FormState>();
  final _employee = TextEditingController();
  final _user = TextEditingController();
  final _password = TextEditingController();

  @override
  void dispose() {
    _employee.dispose();
    _user.dispose();
    _password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(_identityBindingText(context, 'إنشاء ربط هوية', 'Create identity binding', 'Créer un lien d’identité')),
    content: SizedBox(
      width: 520,
      child: Form(
        key: _form,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                key: const ValueKey('employee-identity-binding-employee-id'),
                controller: _employee,
                textDirection: TextDirection.ltr,
                decoration: InputDecoration(labelText: _identityBindingText(context, 'معرف الموظف UUID', 'Employee UUID', 'UUID de l’employé')),
                validator: (value) => isIdentityUuid(value?.trim() ?? '')
                    ? null
                    : _identityBindingText(context, 'أدخل UUID صالحاً للموظف.', 'Enter a valid employee UUID.', 'Saisissez un UUID valide pour l’employé.'),
              ),
              TextFormField(
                key: const ValueKey('employee-identity-binding-user-id'),
                controller: _user,
                textDirection: TextDirection.ltr,
                decoration: InputDecoration(labelText: _identityBindingText(context, 'معرف حساب الشركة UUID', 'Company account UUID', 'UUID du compte d’entreprise')),
                validator: (value) => isIdentityUuid(value?.trim() ?? '')
                    ? null
                    : _identityBindingText(context, 'أدخل UUID صالحاً للحساب.', 'Enter a valid account UUID.', 'Saisissez un UUID valide pour le compte.'),
              ),
              TextFormField(
                key: const ValueKey('employee-identity-binding-password'),
                controller: _password,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                decoration: InputDecoration(labelText: _identityBindingText(context, 'كلمة مرور الحساب الحالي للتأكيد *', 'Current account password for confirmation *', 'Mot de passe du compte actuel pour confirmation *')),
                validator: (value) => value?.isNotEmpty == true
                    ? null
                    : _identityBindingText(context, 'كلمة المرور مطلوبة لإعادة المصادقة.', 'Password is required for re-authentication.', 'Le mot de passe est requis pour la réauthentification.'),
              ),
              const SizedBox(height: 8),
              Text(_identityBindingText(context,
                'أدخل معرفات UUID الموثوقة فقط. يجب أن يكون الحساب عضواً مفعّلاً مسبقاً في هذه الشركة؛ إنشاء الحسابات والدعوات خارج هذا المسار.',
                'Use trusted UUIDs only. The account must already be an enabled member of this company; account provisioning and invitations are outside this flow.',
                'Utilisez uniquement des UUID fiables. Le compte doit déjà être un membre activé de cette entreprise ; le provisionnement et les invitations sont hors de ce flux.'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(_identityBindingText(context, 'إلغاء', 'Cancel', 'Annuler'))),
      FilledButton(
        key: const ValueKey('employee-identity-binding-submit'),
        onPressed: () {
          if (!_form.currentState!.validate()) return;
          final draft = _IdentityBindingDraft(
            employeeId: _employee.text.trim(),
            userId: _user.text.trim(),
            password: _password.text,
          );
          _password.clear();
          Navigator.pop(context, draft);
        },
        child: Text(_identityBindingText(context, 'إنشاء الربط', 'Create binding', 'Créer le lien')),
      ),
    ],
  );
}

class _IdentityBindingRevokeDialog extends StatefulWidget {
  const _IdentityBindingRevokeDialog();

  @override
  State<_IdentityBindingRevokeDialog> createState() => _IdentityBindingRevokeDialogState();
}

class _IdentityBindingRevokeDialogState extends State<_IdentityBindingRevokeDialog> {
  final _form = GlobalKey<FormState>();
  final _password = TextEditingController();

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(_identityBindingText(context, 'إلغاء ربط الهوية', 'Revoke identity binding', 'Révoquer le lien d’identité')),
    content: Form(
      key: _form,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(_identityBindingText(context,
            'الإلغاء نهائي لهذا الربط. يتطلب إعادة المصادقة بكلمة مرور حسابك الحالي؛ إعادة التوظيف تحتاج ربطاً جديداً.',
            'Revocation is terminal for this binding. Re-authenticate with your current account password; rehire requires a new binding.',
            'La révocation est définitive pour ce lien. Réauthentifiez-vous avec le mot de passe actuel ; une réembauche exige un nouveau lien.'),
          ),
          const SizedBox(height: 12),
          TextFormField(
            key: const ValueKey('employee-identity-binding-revoke-password'),
            controller: _password,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(labelText: _identityBindingText(context, 'كلمة مرور الحساب الحالي *', 'Current account password *', 'Mot de passe du compte actuel *')),
            validator: (value) => value?.isNotEmpty == true
                ? null
                : _identityBindingText(context, 'كلمة المرور مطلوبة.', 'Password is required.', 'Le mot de passe est requis.'),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(_identityBindingText(context, 'إلغاء', 'Cancel', 'Annuler'))),
      FilledButton(
        key: const ValueKey('employee-identity-binding-revoke-submit'),
        onPressed: () {
          if (!_form.currentState!.validate()) return;
          final value = _password.text;
          _password.clear();
          Navigator.pop(context, value);
        },
        child: Text(_identityBindingText(context, 'تأكيد الإلغاء', 'Confirm revocation', 'Confirmer la révocation')),
      ),
    ],
  );
}
