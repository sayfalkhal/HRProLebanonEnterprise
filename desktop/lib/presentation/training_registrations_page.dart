import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/providers.dart';
import '../data/branch_record.dart';
import '../data/host_client.dart';
import '../data/training_registration_client.dart';
import 'training_results_page.dart';

String _registrationText(BuildContext context, String ar, String en, String fr) =>
    switch (Localizations.localeOf(context).languageCode) {
      'ar' => ar,
      'fr' => fr,
      _ => en,
    };

String _registrationStatusLabel(BuildContext context, String status) =>
    switch (status) {
      'invited' => _registrationText(context, 'مدعو', 'Invited', 'Invité'),
      'registered' => _registrationText(context, 'مسجل', 'Registered', 'Inscrit'),
      'confirmed' => _registrationText(context, 'مؤكد', 'Confirmed', 'Confirmé'),
      'cancelled' => _registrationText(context, 'ملغى', 'Cancelled', 'Annulé'),
      'waitlisted' => _registrationText(context, 'قائمة انتظار', 'Waitlisted', 'Liste d’attente'),
      _ => status,
    };

String _registrationError(BuildContext context, Object error) => switch (error) {
  HostError(reason: ApiFailure.unauthorized) => _registrationText(
    context,
    'انتهت الجلسة. سجّل الدخول مجدداً.',
    'Your session ended. Sign in again.',
    'Votre session a expiré. Reconnectez-vous.',
  ),
  HostError(reason: ApiFailure.forbidden) => _registrationText(
    context,
    'لا تملك صلاحية الوصول إلى سجل التسجيلات.',
    'You do not have access to this registration roster.',
    'Vous n’avez pas accès à cette liste d’inscriptions.',
  ),
  HostError(reason: ApiFailure.conflict) => _registrationText(
    context,
    'تغيّرت حالة التسجيل أو السعة. حدّث القائمة قبل إعادة المحاولة.',
    'The registration or session capacity changed. Refresh before retrying.',
    'L’inscription ou la capacité de la session a changé. Actualisez avant de réessayer.',
  ),
  _ => _registrationText(
    context,
    'تعذّر تحميل التسجيلات أو حفظ التغيير.',
    'Registrations could not be loaded or saved.',
    'Impossible de charger les inscriptions ou d’enregistrer la modification.',
  ),
};

class TrainingRegistrationsPage extends ConsumerStatefulWidget {
  const TrainingRegistrationsPage({
    super.key,
    required this.company,
    required this.sessionId,
  });

  final Company company;
  final String sessionId;

  @override
  ConsumerState<TrainingRegistrationsPage> createState() =>
      _TrainingRegistrationsPageState();
}

class _TrainingRegistrationsPageState
    extends ConsumerState<TrainingRegistrationsPage> {
  TrainingRegistrationResult? _result;
  Object? _error;
  bool _loading = true;
  bool _saving = false;
  int _loadGeneration = 0;
  final Map<String, String> _pendingOperations = {};

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    final token = ref.read(sessionProvider);
    if (token == null) {
      setState(() {
        _loading = false;
        _error = const HostError(ApiFailure.unauthorized);
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final host = ref.read(hostProvider);
      final result = await TrainingRegistrationClient(host).list(
        token,
        widget.company.id,
        widget.sessionId,
      );
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _result = result;
        _loading = false;
      });
    } catch (error) {
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _error = error;
        _loading = false;
      });
    }
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _createRegistration() async {
    final token = ref.read(sessionProvider);
    if (token == null || _result?.capabilities.canEnroll != true) return;
    final draft = await showDialog<_RegistrationDraft>(
      context: context,
      builder: (context) => const _RegistrationFormDialog(),
    );
    if (draft == null || !mounted) return;
    final signature = 'create:${draft.employeeId}:${draft.status.name}';
    await _mutate(signature, () => TrainingRegistrationClient(
      ref.read(hostProvider),
    ).create(
      token,
      widget.company.id,
      widget.sessionId,
      operationId: _operationFor(signature),
      employeeId: draft.employeeId,
      status: draft.status,
    ));
  }

  Future<void> _changeStatus(
    TrainingRegistrationRecord registration,
    TrainingRegistrationStatus next,
  ) async {
    final token = ref.read(sessionProvider);
    if (token == null || _result?.capabilities.canEnroll != true) return;
    final signature = 'status:${registration.id}:${registration.version}:${next.name}';
    await _mutate(signature, () => TrainingRegistrationClient(
      ref.read(hostProvider),
    ).updateStatus(
      token,
      widget.company.id,
      registration.id,
      version: registration.version,
      operationId: _operationFor(signature),
      status: next,
    ));
  }

  String _operationFor(String signature) =>
      _pendingOperations.putIfAbsent(signature, newOperationId);

  Future<void> _mutate(String signature, Future<void> Function() action) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await action();
      _pendingOperations.remove(signature);
      if (mounted) await _load();
    } catch (error) {
      if (error is HostError && error.reason == ApiFailure.conflict) {
        _pendingOperations.remove(signature);
        if (mounted) await _load();
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(_registrationError(context, error))),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final result = _result;
    final canEnroll = result?.capabilities.canEnroll == true;
    final canOpenResults = result?.capabilities.canRecordAttendance == true ||
        result?.capabilities.canReview == true;
    return Scaffold(
      appBar: AppBar(
        title: Text(_registrationText(
          context,
          'تسجيلات الجلسة',
          'Session registrations',
          'Inscriptions à la session',
        )),
        actions: [
          IconButton(
            key: const ValueKey('training-registration-refresh'),
            tooltip: _registrationText(context, 'تحديث', 'Refresh', 'Actualiser'),
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      floatingActionButton: !_loading && _error == null && canEnroll
          ? FloatingActionButton.extended(
              key: const ValueKey('training-registration-add'),
              onPressed: _saving ? null : _createRegistration,
              icon: const Icon(Icons.person_add_alt_1),
              label: Text(_registrationText(
                context,
                'إضافة تسجيل',
                'Add registration',
                'Ajouter une inscription',
              )),
            )
          : null,
      body: _body(context, result, canEnroll, canOpenResults),
    );
  }

  Widget _body(
    BuildContext context,
    TrainingRegistrationResult? result,
    bool canEnroll,
    bool canOpenResults,
  ) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_registrationError(context, _error!)),
            const SizedBox(height: 12),
            OutlinedButton(
              key: const ValueKey('training-registration-retry'),
              onPressed: _load,
              child: Text(_registrationText(context, 'إعادة المحاولة', 'Retry', 'Réessayer')),
            ),
          ],
        ),
      );
    }
    final registrations = result?.registrations ?? const [];
    if (registrations.isEmpty) {
      return Center(
        child: Text(_registrationText(
          context,
          'لا توجد تسجيلات متاحة ضمن نطاق صلاحيتك.',
          'No registrations are available in your authorized scope.',
          'Aucune inscription disponible dans votre périmètre autorisé.',
        )),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.only(bottom: 88),
      itemCount: registrations.length,
      itemBuilder: (context, index) {
        final registration = registrations[index];
        final transitions = _allowedTransitions(registration.status);
        return Card(
          key: ValueKey('training-registration-${registration.id}'),
          margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
          child: ListTile(
            title: Text(_registrationText(
              context,
              'معرّف الموظف: ${registration.employeeId}',
              'Employee ID: ${registration.employeeId}',
              'ID employé : ${registration.employeeId}',
            )),
            subtitle: Text([
              '${_registrationText(context, 'الحالة', 'Status', 'Statut')}: ${_registrationStatusLabel(context, registration.status.name)}',
              '${_registrationText(context, 'الفرع عند التسجيل', 'Branch at registration', 'Succursale à l’inscription')}: ${registration.branchIdAtRegistration ?? _registrationText(context, 'على مستوى الشركة', 'Company-wide', 'Entreprise entière')}',
              '${_registrationText(context, 'الإصدار', 'Version', 'Version')}: ${registration.version}',
              '${_registrationText(context, 'أُنشئ', 'Created', 'Créé')}: ${registration.createdAt}',
              '${_registrationText(context, 'حُدّث', 'Updated', 'Mis à jour')}: ${registration.updatedAt}',
            ].join('\n')),
            isThreeLine: true,
            trailing: canOpenResults || (canEnroll && transitions.isNotEmpty)
                ? Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (canOpenResults)
                        IconButton(
                          key: ValueKey('training-registration-result-${registration.id}'),
                          tooltip: _registrationText(context, 'الحضور والنتيجة والمراجعة', 'Attendance, outcome, and review', 'Présence, résultat et revue'),
                          onPressed: () => Navigator.of(context).push<void>(
                            MaterialPageRoute(
                              builder: (_) => TrainingResultsPage(
                                company: widget.company,
                                registration: registration,
                              ),
                            ),
                          ),
                          icon: const Icon(Icons.assignment_outlined),
                        ),
                      if (canEnroll && transitions.isNotEmpty)
                        PopupMenuButton<TrainingRegistrationStatus>(
                          key: ValueKey('training-registration-status-${registration.id}'),
                          tooltip: _registrationText(context, 'تغيير الحالة', 'Change status', 'Modifier le statut'),
                          enabled: !_saving,
                          onSelected: (status) => _changeStatus(registration, status),
                          itemBuilder: (context) => [
                            for (final status in transitions)
                              PopupMenuItem(
                                value: status,
                                child: Text(_registrationStatusLabel(context, status.name)),
                              ),
                          ],
                          icon: const Icon(Icons.more_vert),
                        ),
                    ],
                  )
                : null,
          ),
        );
      },
    );
  }
}

List<TrainingRegistrationStatus> _allowedTransitions(
  TrainingRegistrationStatus current,
) => switch (current) {
  TrainingRegistrationStatus.invited => const [
    TrainingRegistrationStatus.registered,
    TrainingRegistrationStatus.confirmed,
    TrainingRegistrationStatus.cancelled,
    TrainingRegistrationStatus.waitlisted,
  ],
  TrainingRegistrationStatus.registered => const [
    TrainingRegistrationStatus.confirmed,
    TrainingRegistrationStatus.cancelled,
    TrainingRegistrationStatus.waitlisted,
  ],
  TrainingRegistrationStatus.confirmed => const [
    TrainingRegistrationStatus.cancelled,
  ],
  TrainingRegistrationStatus.waitlisted => const [
    TrainingRegistrationStatus.registered,
    TrainingRegistrationStatus.confirmed,
    TrainingRegistrationStatus.cancelled,
  ],
  TrainingRegistrationStatus.cancelled => const [],
};

class _RegistrationDraft {
  const _RegistrationDraft(this.employeeId, this.status);
  final String employeeId;
  final TrainingRegistrationStatus status;
}

class _RegistrationFormDialog extends StatefulWidget {
  const _RegistrationFormDialog();

  @override
  State<_RegistrationFormDialog> createState() => _RegistrationFormDialogState();
}

class _RegistrationFormDialogState extends State<_RegistrationFormDialog> {
  final _form = GlobalKey<FormState>();
  final _employeeId = TextEditingController();
  TrainingRegistrationStatus? _status;

  @override
  void dispose() {
    _employeeId.dispose();
    super.dispose();
  }

  String? _employeeUuid(String? value) {
    final id = value?.trim() ?? '';
    if (RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$')
        .hasMatch(id)) {
      return null;
    }
    return _registrationText(
      context,
      'أدخل معرّف موظف صالحاً بصيغة UUID.',
      'Enter a valid employee UUID.',
      'Entrez un UUID employé valide.',
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(_registrationText(context, 'إضافة تسجيل', 'Add registration', 'Ajouter une inscription')),
    content: SizedBox(
      width: 460,
      child: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(
              key: const ValueKey('training-registration-employee-id'),
              controller: _employeeId,
              validator: _employeeUuid,
              textDirection: TextDirection.ltr,
              decoration: InputDecoration(
                labelText: _registrationText(context, 'معرّف الموظف · UUID', 'Employee ID · UUID', 'ID employé · UUID'),
              ),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<TrainingRegistrationStatus>(
              key: const ValueKey('training-registration-create-status'),
              initialValue: _status,
              decoration: InputDecoration(
                labelText: _registrationText(context, 'الحالة الأولية المطلوبة', 'Required initial status', 'Statut initial obligatoire'),
              ),
              validator: (value) => value == null
                  ? _registrationText(context, 'هذا الحقل مطلوب.', 'This field is required.', 'Ce champ est obligatoire.')
                  : null,
              items: [
                for (final status in const [
                  TrainingRegistrationStatus.invited,
                  TrainingRegistrationStatus.registered,
                ])
                  DropdownMenuItem(
                    value: status,
                    child: Text(_registrationStatusLabel(context, status.name)),
                  ),
              ],
              onChanged: (value) => setState(() => _status = value),
            ),
            const SizedBox(height: 8),
            Text(_registrationText(
              context,
              'لا تُعرض أسماء أو بيانات ملف الموظف. يتحقق الخادم من نطاق الفرع والصلاحيات والسعة.',
              'Employee names and profile data are not shown. The server checks employee scope, permissions, and capacity.',
              'Les noms et profils des employés ne sont pas affichés. Le serveur vérifie le périmètre, les permissions et la capacité.',
            )),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(_registrationText(context, 'إلغاء', 'Cancel', 'Annuler')),
      ),
      FilledButton(
        key: const ValueKey('training-registration-save'),
        onPressed: () {
          if (!_form.currentState!.validate()) return;
          Navigator.pop(
            context,
            _RegistrationDraft(_employeeId.text.trim(), _status!),
          );
        },
        child: Text(_registrationText(context, 'حفظ', 'Save', 'Enregistrer')),
      ),
    ],
  );
}
