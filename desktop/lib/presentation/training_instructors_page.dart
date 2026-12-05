import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/providers.dart';
import '../data/branch_record.dart';
import '../data/host_client.dart';

String _instructorText(BuildContext context, String ar, String en, String fr) =>
    switch (Localizations.localeOf(context).languageCode) {
      'ar' => ar,
      'fr' => fr,
      _ => en,
    };

String _instructorStatusLabel(BuildContext context, String status) => switch (status) {
  'active' => _instructorText(context, 'نشط', 'Active', 'Actif'),
  'archived' => _instructorText(context, 'مؤرشف', 'Archived', 'Archivé'),
  _ => _instructorText(context, 'حالة غير متاحة', 'Status unavailable', 'Statut indisponible'),
};

String _instructorError(BuildContext context, Object error) => switch (error) {
  HostError(reason: ApiFailure.unauthorized) => _instructorText(
    context,
    'انتهت الجلسة. سجّل الدخول مجدداً.',
    'Your session ended. Sign in again.',
    'Votre session a expiré. Reconnectez-vous.',
  ),
  HostError(reason: ApiFailure.forbidden) => _instructorText(
    context,
    'لا تملك صلاحية الوصول إلى قائمة المدربين.',
    'You do not have access to the instructor catalog.',
    'Vous n’avez pas accès au catalogue des formateurs.',
  ),
  HostError(reason: ApiFailure.conflict) => _instructorText(
    context,
    'تغيّرت بيانات المدرب. حدّث القائمة قبل إعادة المحاولة.',
    'The instructor changed. Refresh the list before retrying.',
    'Les données du formateur ont changé. Actualisez avant de réessayer.',
  ),
  _ => _instructorText(
    context,
    'تعذّر تحميل قائمة المدربين أو حفظ التغيير.',
    'The instructor catalog could not be loaded or saved.',
    'Impossible de charger le catalogue des formateurs ou d’enregistrer la modification.',
  ),
};

class TrainingInstructorsPage extends ConsumerStatefulWidget {
  const TrainingInstructorsPage({super.key, required this.company});

  final Company company;

  @override
  ConsumerState<TrainingInstructorsPage> createState() => _TrainingInstructorsPageState();
}

class _TrainingInstructorsPageState extends ConsumerState<TrainingInstructorsPage> {
  TrainingInstructorsResult? _result;
  List<TrainingProviderRecord> _providers = const [];
  bool _providerCatalogAvailable = false;
  bool _providerCatalogLoading = true;
  String? _providerFilter;
  bool _loading = true;
  Object? _error;
  int _loadGeneration = 0;
  final Map<String, String> _pendingOperations = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    final token = ref.read(sessionProvider);
    if (token == null) {
      setState(() {
        _result = null;
        _error = const HostError(ApiFailure.unauthorized);
        _loading = false;
      });
      return;
    }
    setState(() {
      _result = null;
      _error = null;
      _loading = true;
      _providerCatalogLoading = true;
    });
    try {
      final result = await ref.read(hostProvider).trainingInstructors(
        token,
        widget.company.id,
        providerId: _providerFilter,
      );
      if (mounted && generation == _loadGeneration) {
        setState(() => _result = result);
        // Provider data is optional for reading instructors: branch-scoped
        // readers may not have company access to the provider catalogue.
        unawaited(_loadProviderCatalog(generation));
      }
    } catch (error) {
      if (mounted && generation == _loadGeneration) {
        setState(() => _error = error);
      }
    } finally {
      if (mounted && generation == _loadGeneration) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _loadProviderCatalog(int generation) async {
    final token = ref.read(sessionProvider);
    if (token == null) return;
    try {
      final result = await ref
          .read(hostProvider)
          .trainingProviders(token, widget.company.id);
      if (mounted && generation == _loadGeneration) {
        setState(() {
          _providers = result.providers;
          _providerCatalogAvailable = true;
          _providerCatalogLoading = false;
        });
      }
    } catch (_) {
      if (mounted && generation == _loadGeneration) {
        setState(() {
          _providers = const [];
          _providerCatalogAvailable = false;
          _providerCatalogLoading = false;
        });
      }
    }
  }

  String _signature(String action, Map<String, Object?> body, {int? version}) =>
      '$action:${version ?? ''}:${jsonEncode(body)}';

  String _operationFor(String signature) =>
      _pendingOperations.putIfAbsent(signature, newOperationId);

  Future<void> _createInstructor() async {
    final draft = await showDialog<_InstructorDraft>(
      context: context,
      builder: (_) => _InstructorFormDialog(providers: _providers),
    );
    if (draft == null || !mounted) return;
    final signature = _signature('create', draft.body);
    await _mutate(
      signature,
      (token, operation) => ref.read(hostProvider).createTrainingInstructor(
        token,
        widget.company.id,
        operation,
        providerId: draft.providerId,
        nameAr: draft.nameAr,
        nameEn: draft.nameEn,
        nameFr: draft.nameFr,
        status: draft.status,
      ),
    );
  }

  Future<void> _updateInstructor(TrainingInstructorRecord instructor) async {
    final draft = await showDialog<_InstructorDraft>(
      context: context,
      builder: (_) => _InstructorFormDialog(
        instructor: instructor,
        providers: _providers,
      ),
    );
    if (draft == null || !mounted) return;
    final signature = _signature(
      'update:${instructor.id}',
      draft.body,
      version: instructor.version,
    );
    await _mutate(
      signature,
      (token, operation) => ref.read(hostProvider).updateTrainingInstructor(
        token,
        widget.company.id,
        instructor.id,
        instructor.version,
        operation,
        providerId: draft.providerId,
        nameAr: draft.nameAr,
        nameEn: draft.nameEn,
        nameFr: draft.nameFr,
        status: draft.status,
      ),
    );
  }

  Future<void> _mutate(
    String signature,
    Future<void> Function(String token, String operation) action,
  ) async {
    final token = ref.read(sessionProvider);
    if (token == null) return;
    try {
      await action(token, _operationFor(signature));
      _pendingOperations.remove(signature);
      if (mounted) await _load();
    } catch (error) {
      if (!mounted) return;
      if (error is HostError && error.reason == ApiFailure.conflict) {
        _pendingOperations.remove(signature);
        await _load();
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(_instructorError(context, error))),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final result = _result;
    final capabilities = result?.capabilities;
    final canRead = capabilities != null &&
        (capabilities.canRead || capabilities.canManage || capabilities.canReview);
    final canManage = capabilities?.canManage == true &&
        _providerCatalogAvailable;
    return Scaffold(
      floatingActionButton: !_loading && _error == null && canManage
          ? FloatingActionButton.extended(
              key: const ValueKey('training-instructor-add'),
              onPressed: _createInstructor,
              icon: const Icon(Icons.person_add_alt_1),
              label: Text(_instructorText(context, 'إضافة مدرب', 'Add instructor', 'Ajouter un formateur')),
            )
          : null,
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: DropdownButtonFormField<String?>(
              key: const ValueKey('training-instructor-provider-filter'),
              initialValue: _providerFilter,
              decoration: InputDecoration(
                labelText: _instructorText(context, 'تصفية حسب المزوّد', 'Filter by provider', 'Filtrer par prestataire'),
                helperText: !_providerCatalogAvailable && !_providerCatalogLoading
                    ? _instructorText(context, 'قائمة المزوّدين غير متاحة؛ ما زال بإمكانك قراءة قائمة المدربين.', 'Provider choices are unavailable; the instructor list remains available.', 'La liste des prestataires est indisponible; la liste des formateurs reste accessible.')
                    : null,
              ),
              items: [
                DropdownMenuItem<String?>(
                  value: null,
                  child: Text(_instructorText(context, 'كل المزوّدين', 'All providers', 'Tous les prestataires')),
                ),
                for (final provider in _providers)
                  DropdownMenuItem<String?>(
                    value: provider.id,
                    child: Text(provider.name(Localizations.localeOf(context).languageCode)),
                  ),
              ],
              onChanged: !_providerCatalogAvailable || _providerCatalogLoading
                  ? null
                  : (value) {
                _providerFilter = value;
                _load();
              },
            ),
          ),
          Expanded(child: _body(context, canRead, canManage)),
        ],
      ),
    );
  }

  Widget _body(BuildContext context, bool canRead, bool canManage) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _instructorError(context, _error!),
                textAlign: TextAlign.center,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: _load,
                icon: const Icon(Icons.refresh),
                label: Text(_instructorText(context, 'إعادة المحاولة', 'Retry', 'Réessayer')),
              ),
            ],
          ),
        ),
      );
    }
    if (!canRead) {
      return Center(
        child: Text(_instructorText(context, 'لا تملك صلاحية قراءة قائمة المدربين.', 'You cannot read the instructor list.', 'Vous ne pouvez pas lire la liste des formateurs.')),
      );
    }
    final instructors = _result!.instructors;
    if (instructors.isEmpty) {
      return Center(
        child: Text(_instructorText(context, 'لا يوجد مدربون في هذا النطاق.', 'No instructors are in this scope.', 'Aucun formateur dans ce périmètre.')),
      );
    }
    final providersById = {for (final provider in _providers) provider.id: provider};
    final locale = Localizations.localeOf(context).languageCode;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
      children: [
        for (final instructor in instructors)
          Card(
            child: ListTile(
              key: ValueKey('training-instructor-${instructor.id}'),
              leading: const Icon(Icons.person_outline),
              title: Text(instructor.name(locale)),
              subtitle: Text([
                _instructorStatusLabel(context, instructor.status),
                if (instructor.providerId != null && providersById[instructor.providerId] != null)
                  providersById[instructor.providerId]!.name(locale),
                '${_instructorText(context, 'الإصدار', 'Version', 'Version')} ${instructor.version}',
              ].join(' · ')),
              trailing: canManage
                  ? IconButton(
                      key: ValueKey('training-instructor-edit-${instructor.id}'),
                      tooltip: _instructorText(context, 'تعديل المدرب', 'Edit instructor', 'Modifier le formateur'),
                      onPressed: () => _updateInstructor(instructor),
                      icon: const Icon(Icons.edit_outlined),
                    )
                  : null,
            ),
          ),
      ],
    );
  }
}

class _InstructorDraft {
  const _InstructorDraft({
    required this.providerId,
    required this.nameAr,
    required this.nameEn,
    required this.nameFr,
    required this.status,
  });

  final String? providerId;
  final String nameAr, nameEn, nameFr;
  final TrainingInstructorStatus status;

  Map<String, Object?> get body => {
    'provider_id': providerId,
    'name_ar': nameAr,
    'name_en': nameEn,
    'name_fr': nameFr,
    'status': status.name,
  };
}

class _InstructorFormDialog extends StatefulWidget {
  const _InstructorFormDialog({this.instructor, required this.providers});

  final TrainingInstructorRecord? instructor;
  final List<TrainingProviderRecord> providers;

  @override
  State<_InstructorFormDialog> createState() => _InstructorFormDialogState();
}

class _InstructorFormDialogState extends State<_InstructorFormDialog> {
  final _form = GlobalKey<FormState>();
  late final TextEditingController _ar;
  late final TextEditingController _en;
  late final TextEditingController _fr;
  String? _providerId;
  TrainingInstructorStatus? _status;

  @override
  void initState() {
    super.initState();
    _ar = TextEditingController(text: widget.instructor?.nameAr ?? '');
    _en = TextEditingController(text: widget.instructor?.nameEn ?? '');
    _fr = TextEditingController(text: widget.instructor?.nameFr ?? '');
    _providerId = widget.instructor?.providerId;
    _status = switch (widget.instructor?.status) {
      'active' => TrainingInstructorStatus.active,
      'archived' => TrainingInstructorStatus.archived,
      _ => null,
    };
  }

  @override
  void dispose() {
    _ar.dispose();
    _en.dispose();
    _fr.dispose();
    super.dispose();
  }

  String? _required(String? value) => value == null || value.trim().isEmpty
      ? _instructorText(context, 'هذا الحقل مطلوب.', 'This field is required.', 'Ce champ est obligatoire.')
      : null;

  Widget _nameField(String key, TextEditingController controller, String ar, String en, String fr) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: TextFormField(
          key: ValueKey(key),
          controller: controller,
          validator: _required,
          decoration: InputDecoration(labelText: _instructorText(context, ar, en, fr)),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final editing = widget.instructor != null;
    return AlertDialog(
      title: Text(_instructorText(context, editing ? 'تعديل مدرب' : 'إضافة مدرب', editing ? 'Edit instructor' : 'Add instructor', editing ? 'Modifier le formateur' : 'Ajouter un formateur')),
      content: SizedBox(
        width: 480,
        child: Form(
          key: _form,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<String?>(
                  key: const ValueKey('training-instructor-provider'),
                  initialValue: _providerId,
                  decoration: InputDecoration(labelText: _instructorText(context, 'المزوّد (اختياري)', 'Provider (optional)', 'Prestataire (facultatif)')),
                  items: [
                    DropdownMenuItem<String?>(
                      value: null,
                      child: Text(_instructorText(context, 'بلا مزوّد', 'No provider', 'Sans prestataire')),
                    ),
                    for (final provider in widget.providers)
                      DropdownMenuItem<String?>(
                        value: provider.id,
                        child: Text(provider.name(Localizations.localeOf(context).languageCode)),
                      ),
                  ],
                  onChanged: (value) => setState(() => _providerId = value),
                ),
                _nameField('training-instructor-name-ar', _ar, 'الاسم بالعربية', 'Name in Arabic', 'Nom en arabe'),
                _nameField('training-instructor-name-en', _en, 'الاسم بالإنجليزية', 'Name in English', 'Nom en anglais'),
                _nameField('training-instructor-name-fr', _fr, 'الاسم بالفرنسية', 'Name in French', 'Nom en français'),
                DropdownButtonFormField<TrainingInstructorStatus>(
                  key: const ValueKey('training-instructor-status'),
                  initialValue: _status,
                  validator: (value) => value == null ? _required(null) : null,
                  decoration: InputDecoration(labelText: _instructorText(context, 'الحالة المطلوبة', 'Required status', 'Statut obligatoire')),
                  items: [
                    for (final status in TrainingInstructorStatus.values)
                      DropdownMenuItem(value: status, child: Text(_instructorStatusLabel(context, status.name))),
                  ],
                  onChanged: (value) => setState(() => _status = value),
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(_instructorText(context, 'إلغاء', 'Cancel', 'Annuler')),
        ),
        FilledButton(
          key: const ValueKey('training-instructor-save'),
          onPressed: () {
            if (!_form.currentState!.validate()) return;
            Navigator.pop(
              context,
              _InstructorDraft(
                providerId: _providerId,
                nameAr: _ar.text.trim(),
                nameEn: _en.text.trim(),
                nameFr: _fr.text.trim(),
                status: _status!,
              ),
            );
          },
          child: Text(_instructorText(context, 'حفظ', 'Save', 'Enregistrer')),
        ),
      ],
    );
  }
}
