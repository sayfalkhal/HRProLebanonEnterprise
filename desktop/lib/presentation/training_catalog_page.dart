import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/providers.dart';
import '../data/branch_record.dart';
import '../data/host_client.dart';
import 'training_instructors_page.dart';

String _trainingCatalogText(BuildContext context, String ar, String en, String fr) =>
    switch (Localizations.localeOf(context).languageCode) {
      'ar' => ar,
      'fr' => fr,
      _ => en,
    };

String _providerStatusLabel(BuildContext context, String status) => switch (status) {
  'active' => _trainingCatalogText(context, 'نشط', 'Active', 'Actif'),
  'archived' => _trainingCatalogText(context, 'مؤرشف', 'Archived', 'Archivé'),
  _ => _trainingCatalogText(context, 'حالة غير متاحة', 'Status unavailable', 'Statut indisponible'),
};

String _courseStatusLabel(BuildContext context, String status) => switch (status) {
  'draft' => _trainingCatalogText(context, 'مسودة', 'Draft', 'Brouillon'),
  'active' => _trainingCatalogText(context, 'نشط', 'Active', 'Actif'),
  'archived' => _trainingCatalogText(context, 'مؤرشف', 'Archived', 'Archivé'),
  _ => _trainingCatalogText(context, 'حالة غير متاحة', 'Status unavailable', 'Statut indisponible'),
};

String _trainingTypeLabel(BuildContext context, TrainingCourseType? type) => switch (type) {
  TrainingCourseType.internal => _trainingCatalogText(context, 'داخلي', 'Internal', 'Interne'),
  TrainingCourseType.external => _trainingCatalogText(context, 'خارجي', 'External', 'Externe'),
  TrainingCourseType.other => _trainingCatalogText(context, 'أخرى', 'Other', 'Autre'),
  null => _trainingCatalogText(context, 'غير محدد', 'Not configured', 'Non configuré'),
};

String _linkedProviderLabel(BuildContext context) =>
    _trainingCatalogText(context, 'مزوّد مرتبط', 'Linked provider', 'Prestataire associé');

String _trainingCatalogError(BuildContext context, Object error) => switch (error) {
  HostError(reason: ApiFailure.unauthorized) => _trainingCatalogText(
    context,
    'انتهت الجلسة. سجّل الدخول مجدداً.',
    'Your session ended. Sign in again.',
    'Votre session a expiré. Reconnectez-vous.',
  ),
  HostError(reason: ApiFailure.forbidden) => _trainingCatalogText(
    context,
    'لا تملك صلاحية الوصول إلى كتالوج التدريب.',
    'You do not have access to the training catalog.',
    'Vous n’avez pas accès au catalogue de formation.',
  ),
  HostError(reason: ApiFailure.conflict) => _trainingCatalogText(
    context,
    'تغيّر الكتالوج. حدّث البيانات ثم أعد المحاولة.',
    'The catalog changed. Refresh and retry.',
    'Le catalogue a changé. Actualisez et réessayez.',
  ),
  _ => _trainingCatalogText(
    context,
    'تعذّر تحميل كتالوج التدريب أو حفظ التغيير.',
    'The training catalog could not be loaded or saved.',
    'Impossible de charger ou d’enregistrer le catalogue de formation.',
  ),
};

class TrainingCatalogPage extends ConsumerStatefulWidget {
  const TrainingCatalogPage({super.key, required this.company});

  final Company company;

  @override
  ConsumerState<TrainingCatalogPage> createState() => _TrainingCatalogPageState();
}

class _TrainingCatalogPageState extends ConsumerState<TrainingCatalogPage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs;
  TrainingProvidersResult? _providers;
  TrainingCoursesResult? _courses;
  Object? _providersError;
  Object? _coursesError;
  bool _loading = true;
  Object? _error;
  int _loadGeneration = 0;
  final Map<String, String> _pendingOperations = {};

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 3, vsync: this);
    _load();
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    final token = ref.read(sessionProvider);
    if (token == null) {
      setState(() {
        _providers = null;
        _courses = null;
        _error = const HostError(ApiFailure.unauthorized);
        _loading = false;
      });
      return;
    }
    setState(() {
      _providers = null;
      _courses = null;
      _providersError = null;
      _coursesError = null;
      _loading = true;
      _error = null;
    });
    try {
      final host = ref.read(hostProvider);
      Future<Object> capture<T>(Future<T> request) async {
        try {
          return await request;
        } catch (error) {
          return _TrainingCatalogLoadFailure(error);
        }
      }

      final values = await Future.wait<Object>([
        capture(host.trainingProviders(token, widget.company.id)),
        capture(host.trainingCourses(token, widget.company.id)),
      ]);
      if (mounted && generation == _loadGeneration) {
        setState(() {
          final providerValue = values[0];
          if (providerValue is TrainingProvidersResult) {
            _providers = providerValue;
          } else {
            _providers = TrainingProvidersResult(
              providers: const [],
              capabilities: const TrainingCatalogCapabilities(
                canRead: false,
                canManage: false,
                canEnroll: false,
                canRecordAttendance: false,
                canReview: false,
                canExport: false,
              ),
            );
            _providersError = (providerValue as _TrainingCatalogLoadFailure).error;
          }
          final courseValue = values[1];
          if (courseValue is TrainingCoursesResult) {
            _courses = courseValue;
          } else {
            _courses = TrainingCoursesResult(
              courses: const [],
              capabilities: const TrainingCatalogCapabilities(
                canRead: false,
                canManage: false,
                canEnroll: false,
                canRecordAttendance: false,
                canReview: false,
                canExport: false,
              ),
            );
            _coursesError = (courseValue as _TrainingCatalogLoadFailure).error;
          }
        });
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

  String _operationFor(String signature) =>
      _pendingOperations.putIfAbsent(signature, newOperationId);

  Future<void> _createProvider() async {
    final fields = await showDialog<_ProviderDraft>(
      context: context,
      builder: (_) => const _ProviderFormDialog(),
    );
    if (fields == null || !mounted) return;
    final signature = 'provider:create:${jsonEncode(fields.body)}';
    await _mutate(
      signature,
      (token, operation) => ref.read(hostProvider).createTrainingProvider(
        token,
        widget.company.id,
        operation,
        nameAr: fields.nameAr,
        nameEn: fields.nameEn,
        nameFr: fields.nameFr,
        status: fields.status,
      ),
    );
  }

  Future<void> _updateProvider(TrainingProviderRecord provider) async {
    final fields = await showDialog<_ProviderDraft>(
      context: context,
      builder: (_) => _ProviderFormDialog(provider: provider),
    );
    if (fields == null || !mounted) return;
    final signature = 'provider:${provider.id}:${provider.version}:${jsonEncode(fields.body)}';
    await _mutate(
      signature,
      (token, operation) => ref.read(hostProvider).updateTrainingProvider(
        token,
        widget.company.id,
        provider.id,
        provider.version,
        operation,
        nameAr: fields.nameAr,
        nameEn: fields.nameEn,
        nameFr: fields.nameFr,
        status: fields.status,
      ),
    );
  }

  Future<void> _createCourse() async {
    final fields = await showDialog<_CourseDraft>(
      context: context,
      builder: (_) => _CourseFormDialog(
        providers: _providers?.providers ?? const [],
      ),
    );
    if (fields == null || !mounted) return;
    final signature = 'course:create:${jsonEncode(fields.body)}';
    await _mutate(
      signature,
      (token, operation) => ref.read(hostProvider).createTrainingCourse(
        token,
        widget.company.id,
        operation,
        providerId: fields.providerId,
        code: fields.code,
        nameAr: fields.nameAr,
        nameEn: fields.nameEn,
        nameFr: fields.nameFr,
        descriptionAr: fields.descriptionAr,
        descriptionEn: fields.descriptionEn,
        descriptionFr: fields.descriptionFr,
        trainingType: fields.trainingType,
        status: fields.status,
      ),
    );
  }

  Future<void> _setCourseType(TrainingCourseRecord course) async {
    if (!course.canSetType || course.trainingType != null) {
      return;
    }
    final trainingType = await showDialog<TrainingCourseType>(
      context: context,
      builder: (_) => const _CourseTypeOnceDialog(),
    );
    if (trainingType == null || !mounted) return;
    final signature = 'course:type:${course.id}:${course.version}:${trainingType.name}';
    await _mutate(
      signature,
      (token, operation) => ref.read(hostProvider).setTrainingCourseType(
        token,
        widget.company.id,
        course,
        operation,
        trainingType: trainingType,
      ),
    );
  }

  Future<void> _mutate(
    String signature,
    Future<void> Function(String token, String operation) action,
  ) async {
    final token = ref.read(sessionProvider);
    if (token == null) return;
    final operation = _operationFor(signature);
    try {
      await action(token, operation);
      _pendingOperations.remove(signature);
      if (mounted) await _load();
    } catch (error) {
      if (mounted) {
        if (error is HostError && error.reason == ApiFailure.conflict) {
          _pendingOperations.remove(signature);
          await _load();
        }
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(_trainingCatalogError(context, error))),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final locale = Localizations.localeOf(context).languageCode;
    final canManage =
        (_providers?.capabilities.canManage ?? false) &&
        (_courses?.capabilities.canManage ?? false);
    return Scaffold(
      appBar: AppBar(
        title: Text(
          _trainingCatalogText(context, 'كتالوج التدريب', 'Training catalog', 'Catalogue de formation'),
        ),
        actions: [
          IconButton(
            key: const ValueKey('training-catalog-refresh'),
            tooltip: _trainingCatalogText(context, 'تحديث', 'Refresh', 'Actualiser'),
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
        bottom: TabBar(
          controller: _tabs,
          tabs: [
            Tab(
              key: const ValueKey('training-providers-tab'),
              text: _trainingCatalogText(context, 'المزوّدون', 'Providers', 'Prestataires'),
            ),
            Tab(
              key: const ValueKey('training-courses-tab'),
              text: _trainingCatalogText(context, 'الدورات', 'Courses', 'Cours'),
            ),
            Tab(
              key: const ValueKey('training-instructors-tab'),
              text: _trainingCatalogText(context, 'المدربون', 'Instructors', 'Formateurs'),
            ),
          ],
        ),
      ),
      floatingActionButton: !_loading && _error == null && canManage
          ? AnimatedBuilder(
              animation: _tabs,
              builder: (context, _) => _tabs.index == 2
                  ? const SizedBox.shrink()
                  : FloatingActionButton.extended(
                      key: ValueKey(_tabs.index == 0 ? 'training-add-provider' : 'training-add-course'),
                      onPressed: _tabs.index == 0 ? _createProvider : _createCourse,
                      icon: const Icon(Icons.add),
                      label: Text(
                        _tabs.index == 0
                            ? _trainingCatalogText(context, 'إضافة مزوّد', 'Add provider', 'Ajouter un prestataire')
                            : _trainingCatalogText(context, 'إضافة دورة', 'Add course', 'Ajouter un cours'),
                      ),
                    ),
            )
          : null,
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? _errorPanel(context)
          : TabBarView(
              controller: _tabs,
              children: [
                _providersPanel(context, locale),
                _coursesPanel(context, locale),
                TrainingInstructorsPage(company: widget.company),
              ],
            ),
    );
  }

  Widget _errorPanel(BuildContext context) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 520),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _trainingCatalogError(context, _error!),
              textAlign: TextAlign.center,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: _load,
              icon: const Icon(Icons.refresh),
              label: Text(_trainingCatalogText(context, 'إعادة المحاولة', 'Retry', 'Réessayer')),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _providersPanel(BuildContext context, String locale) {
    if (_providersError != null) return _panelError(context, _providersError!);
    final result = _providers!;
    final canList =
        result.capabilities.canRead ||
        result.capabilities.canReview ||
        result.capabilities.canManage;
    if (!canList) {
      return _emptyPanel(
        context,
        _trainingCatalogText(context, 'لا تملك صلاحية قراءة قائمة المزوّدين.', 'You cannot read the provider list.', 'Vous ne pouvez pas lire la liste des prestataires.'),
      );
    }
    if (result.providers.isEmpty) {
      return _emptyPanel(
        context,
        _trainingCatalogText(context, 'لا يوجد مزوّدون في الكتالوج.', 'No providers are in the catalog.', 'Aucun prestataire dans le catalogue.'),
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
      children: [
        for (final provider in result.providers)
          Card(
            child: ListTile(
              key: ValueKey('training-provider-${provider.id}'),
              leading: const Icon(Icons.business_outlined),
              title: Text(provider.name(locale)),
              subtitle: Text(_providerStatusLabel(context, provider.status)),
              trailing: result.capabilities.canManage
                  ? IconButton(
                      key: ValueKey('training-provider-edit-${provider.id}'),
                      tooltip: _trainingCatalogText(context, 'تعديل المزوّد', 'Edit provider', 'Modifier le prestataire'),
                      onPressed: () => _updateProvider(provider),
                      icon: const Icon(Icons.edit_outlined),
                    )
                  : null,
            ),
          ),
      ],
    );
  }

  Widget _coursesPanel(BuildContext context, String locale) {
    if (_coursesError != null) return _panelError(context, _coursesError!);
    final result = _courses!;
    final canList =
        result.capabilities.canRead ||
        result.capabilities.canReview ||
        result.capabilities.canManage;
    if (!canList) {
      return _emptyPanel(
        context,
        _trainingCatalogText(context, 'لا تملك صلاحية قراءة قائمة الدورات.', 'You cannot read the course list.', 'Vous ne pouvez pas lire la liste des cours.'),
      );
    }
    if (result.courses.isEmpty) {
      return _emptyPanel(
        context,
        _trainingCatalogText(context, 'لا توجد دورات في الكتالوج.', 'No courses are in the catalog.', 'Aucun cours dans le catalogue.'),
      );
    }
    final providersById = {
      for (final provider in _providers?.providers ?? const <TrainingProviderRecord>[])
        provider.id: provider,
    };
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
      children: [
        for (final course in result.courses)
          Builder(
            builder: (context) {
              final description = switch (locale) {
                'ar' => course.descriptionAr,
                'fr' => course.descriptionFr,
                _ => course.descriptionEn,
              };
              final provider = course.providerId == null
                  ? null
                  : providersById[course.providerId];
              return Card(
                child: ListTile(
                  key: ValueKey('training-course-${course.id}'),
                  leading: const Icon(Icons.school_outlined),
                  title: Text(course.name(locale)),
                  trailing: course.canSetType && course.trainingType == null
                      ? IconButton(
                          key: ValueKey('training-course-set-type-${course.id}'),
                          tooltip: _trainingCatalogText(
                            context,
                            'تحديد نوع التدريب لمرة واحدة',
                            'Set training type once',
                            'Définir le type de formation une seule fois',
                          ),
                          onPressed: () => _setCourseType(course),
                          icon: const Icon(Icons.category_outlined),
                        )
                      : null,
                  subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text([
                        if (course.code?.isNotEmpty == true) course.code!,
                        _courseStatusLabel(context, course.status),
                        _trainingTypeLabel(context, course.trainingType),
                        if (provider != null)
                          provider.name(locale)
                        else if (course.providerId != null)
                          _linkedProviderLabel(context),
                      ].join(' · ')),
                      if (description?.isNotEmpty == true) Text(description!),
                    ],
                  ),
                ),
              );
            },
          ),
      ],
    );
  }

  Widget _emptyPanel(BuildContext context, String message) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Text(message, textAlign: TextAlign.center),
    ),
  );

  Widget _panelError(BuildContext context, Object error) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            _trainingCatalogError(context, error),
            textAlign: TextAlign.center,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: _load,
            icon: const Icon(Icons.refresh),
            label: Text(_trainingCatalogText(context, 'إعادة المحاولة', 'Retry', 'Réessayer')),
          ),
        ],
      ),
    ),
  );
}

class _TrainingCatalogLoadFailure {
  const _TrainingCatalogLoadFailure(this.error);
  final Object error;
}

class _ProviderDraft {
  const _ProviderDraft({
    required this.nameAr,
    required this.nameEn,
    required this.nameFr,
    required this.status,
  });

  final String nameAr, nameEn, nameFr;
  final TrainingProviderStatus status;

  Map<String, Object?> get body => {
    'name_ar': nameAr,
    'name_en': nameEn,
    'name_fr': nameFr,
    'status': status.name,
  };
}

class _ProviderFormDialog extends StatefulWidget {
  const _ProviderFormDialog({this.provider});
  final TrainingProviderRecord? provider;

  @override
  State<_ProviderFormDialog> createState() => _ProviderFormDialogState();
}

class _ProviderFormDialogState extends State<_ProviderFormDialog> {
  final _form = GlobalKey<FormState>();
  late final TextEditingController _ar;
  late final TextEditingController _en;
  late final TextEditingController _fr;
  TrainingProviderStatus? _status;

  @override
  void initState() {
    super.initState();
    _ar = TextEditingController(text: widget.provider?.nameAr ?? '');
    _en = TextEditingController(text: widget.provider?.nameEn ?? '');
    _fr = TextEditingController(text: widget.provider?.nameFr ?? '');
    _status = switch (widget.provider?.status) {
      'active' => TrainingProviderStatus.active,
      'archived' => TrainingProviderStatus.archived,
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

  String? _required(String? value) => _requiredWithin(value, 160);

  String? _requiredWithin(String? value, int maxRunes) {
    final text = value?.trim() ?? '';
    if (text.isEmpty) {
      return _trainingCatalogText(context, 'هذا الحقل مطلوب.', 'This field is required.', 'Ce champ est obligatoire.');
    }
    return _maximumLength(text, maxRunes);
  }

  String? _maximumLength(String value, int maxRunes) =>
      value.runes.length <= maxRunes
          ? null
          : _trainingCatalogText(
              context,
              'الحد الأقصى $maxRunes حرفاً.',
              'Use at most $maxRunes characters.',
              'Utilisez au plus $maxRunes caractères.',
            );

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(_trainingCatalogText(context, widget.provider == null ? 'إضافة مزوّد' : 'تعديل مزوّد', widget.provider == null ? 'Add provider' : 'Edit provider', widget.provider == null ? 'Ajouter un prestataire' : 'Modifier un prestataire')),
    content: SizedBox(
      width: 460,
      child: Form(
        key: _form,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _localizedField('training-provider-name-ar', _ar, 'الاسم بالعربية', 'Arabic name', 'Nom en arabe', maxRunes: 160),
              _localizedField('training-provider-name-en', _en, 'الاسم بالإنجليزية', 'English name', 'Nom en anglais', maxRunes: 160),
              _localizedField('training-provider-name-fr', _fr, 'الاسم بالفرنسية', 'French name', 'Nom en français', maxRunes: 160),
              DropdownButtonFormField<TrainingProviderStatus>(
                key: const ValueKey('training-provider-status'),
                initialValue: _status,
                validator: (value) => value == null ? _required(null) : null,
                decoration: InputDecoration(labelText: _trainingCatalogText(context, 'الحالة المطلوبة', 'Required status', 'Statut obligatoire')),
                items: [
                  for (final status in TrainingProviderStatus.values)
                    DropdownMenuItem(value: status, child: Text(_providerStatusLabel(context, status.name))),
                ],
                onChanged: (value) => setState(() => _status = value),
              ),
            ],
          ),
        ),
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(_trainingCatalogText(context, 'إلغاء', 'Cancel', 'Annuler'))),
      FilledButton(
        key: const ValueKey('training-provider-save'),
        onPressed: () {
          if (!_form.currentState!.validate()) return;
          Navigator.pop(context, _ProviderDraft(nameAr: _ar.text.trim(), nameEn: _en.text.trim(), nameFr: _fr.text.trim(), status: _status!));
        },
        child: Text(_trainingCatalogText(context, 'حفظ', 'Save', 'Enregistrer')),
      ),
    ],
  );

  Widget _localizedField(String key, TextEditingController controller, String ar, String en, String fr, {required int maxRunes}) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextFormField(
      key: ValueKey(key),
      controller: controller,
      validator: (value) => _requiredWithin(value, maxRunes),
      decoration: InputDecoration(labelText: _trainingCatalogText(context, ar, en, fr)),
    ),
  );
}

class _CourseDraft {
  const _CourseDraft({
    required this.providerId,
    required this.code,
    required this.nameAr,
    required this.nameEn,
    required this.nameFr,
    required this.descriptionAr,
    required this.descriptionEn,
    required this.descriptionFr,
    required this.trainingType,
    required this.status,
  });

  final String? providerId, code, descriptionAr, descriptionEn, descriptionFr;
  final String nameAr, nameEn, nameFr;
  final TrainingCourseType trainingType;
  final TrainingCourseStatus status;

  Map<String, Object?> get body => {
    'provider_id': providerId,
    'code': code,
    'name_ar': nameAr,
    'name_en': nameEn,
    'name_fr': nameFr,
    'description_ar': descriptionAr,
    'description_en': descriptionEn,
    'description_fr': descriptionFr,
    'training_type': trainingType.name,
    'status': status.name,
  };
}

class _CourseFormDialog extends StatefulWidget {
  const _CourseFormDialog({required this.providers});
  final List<TrainingProviderRecord> providers;

  @override
  State<_CourseFormDialog> createState() => _CourseFormDialogState();
}

class _CourseFormDialogState extends State<_CourseFormDialog> {
  final _form = GlobalKey<FormState>();
  final _code = TextEditingController();
  final _ar = TextEditingController();
  final _en = TextEditingController();
  final _fr = TextEditingController();
  final _descriptionAr = TextEditingController();
  final _descriptionEn = TextEditingController();
  final _descriptionFr = TextEditingController();
  String? _providerId;
  TrainingCourseType? _trainingType;
  TrainingCourseStatus? _status;

  @override
  void dispose() {
    _code.dispose();
    _ar.dispose();
    _en.dispose();
    _fr.dispose();
    _descriptionAr.dispose();
    _descriptionEn.dispose();
    _descriptionFr.dispose();
    super.dispose();
  }

  String? _required(String? value) => _requiredWithin(value, 200);

  String? _requiredWithin(String? value, int maxRunes) {
    final text = value?.trim() ?? '';
    if (text.isEmpty) {
      return _trainingCatalogText(context, 'هذا الحقل مطلوب.', 'This field is required.', 'Ce champ est obligatoire.');
    }
    return _maximumLength(text, maxRunes);
  }

  String? _maximumLength(String? value, int maxRunes) =>
      (value ?? '').trim().runes.length <= maxRunes
          ? null
          : _trainingCatalogText(
              context,
              'الحد الأقصى $maxRunes حرفاً.',
              'Use at most $maxRunes characters.',
              'Utilisez au plus $maxRunes caractères.',
            );

  String? _requiredTrainingType() => _trainingType == null
      ? _trainingCatalogText(
          context,
          'نوع التدريب مطلوب.',
          'A training type is required.',
          'Le type de formation est obligatoire.',
        )
      : null;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(_trainingCatalogText(context, 'إضافة دورة', 'Add course', 'Ajouter un cours')),
    content: SizedBox(
      width: 500,
      child: Form(
        key: _form,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<String?>(
                key: const ValueKey('training-course-provider'),
                initialValue: _providerId,
                decoration: InputDecoration(labelText: _trainingCatalogText(context, 'المزوّد (اختياري)', 'Provider (optional)', 'Prestataire (facultatif)')),
                items: [
                  DropdownMenuItem<String?>(value: null, child: Text(_trainingCatalogText(context, 'بلا مزوّد', 'No provider', 'Sans prestataire'))),
                  for (final provider in widget.providers)
                    DropdownMenuItem(value: provider.id, child: Text(provider.name(Localizations.localeOf(context).languageCode))),
                ],
                onChanged: (value) => setState(() => _providerId = value),
              ),
              _field('training-course-code', _code, 'رمز الدورة (اختياري)', 'Course code (optional)', 'Code du cours (facultatif)', maxRunes: 32),
              _field('training-course-name-ar', _ar, 'الاسم بالعربية', 'Name in Arabic', 'Nom en arabe', required: true, maxRunes: 200),
              _field('training-course-name-en', _en, 'الاسم بالإنجليزية', 'Name in English', 'Nom en anglais', required: true, maxRunes: 200),
              _field('training-course-name-fr', _fr, 'الاسم بالفرنسية', 'Name in French', 'Nom en français', required: true, maxRunes: 200),
              _field('training-course-description-ar', _descriptionAr, 'الوصف بالعربية (اختياري)', 'Description in Arabic (optional)', 'Description en arabe (facultative)', maxRunes: 4000),
              _field('training-course-description-en', _descriptionEn, 'الوصف بالإنجليزية (اختياري)', 'Description in English (optional)', 'Description en anglais (facultative)', maxRunes: 4000),
              _field('training-course-description-fr', _descriptionFr, 'الوصف بالفرنسية (اختياري)', 'Description in French (optional)', 'Description en français (facultative)', maxRunes: 4000),
              DropdownButtonFormField<TrainingCourseType>(
                key: const ValueKey('training-course-type'),
                initialValue: _trainingType,
                validator: (_) => _requiredTrainingType(),
                decoration: InputDecoration(
                  labelText: _trainingCatalogText(
                    context,
                    'نوع التدريب المطلوب',
                    'Required training type',
                    'Type de formation obligatoire',
                  ),
                ),
                items: [
                  for (final type in TrainingCourseType.values)
                    DropdownMenuItem(
                      value: type,
                      child: Text(_trainingTypeLabel(context, type)),
                    ),
                ],
                onChanged: (value) => setState(() => _trainingType = value),
              ),
              DropdownButtonFormField<TrainingCourseStatus>(
                key: const ValueKey('training-course-status'),
                initialValue: _status,
                validator: (value) => value == null ? _required(null) : null,
                decoration: InputDecoration(labelText: _trainingCatalogText(context, 'الحالة المطلوبة', 'Required status', 'Statut obligatoire')),
                items: [
                  for (final status in TrainingCourseStatus.values)
                    DropdownMenuItem(value: status, child: Text(_courseStatusLabel(context, status.name))),
                ],
                onChanged: (value) => setState(() => _status = value),
              ),
            ],
          ),
        ),
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(_trainingCatalogText(context, 'إلغاء', 'Cancel', 'Annuler'))),
      FilledButton(
        key: const ValueKey('training-course-save'),
        onPressed: () {
          if (!_form.currentState!.validate()) return;
          Navigator.pop(context, _CourseDraft(
            providerId: _providerId,
            code: _optional(_code.text),
            nameAr: _ar.text.trim(),
            nameEn: _en.text.trim(),
            nameFr: _fr.text.trim(),
            descriptionAr: _optional(_descriptionAr.text),
            descriptionEn: _optional(_descriptionEn.text),
            descriptionFr: _optional(_descriptionFr.text),
            trainingType: _trainingType!,
            status: _status!,
          ));
        },
        child: Text(_trainingCatalogText(context, 'حفظ', 'Save', 'Enregistrer')),
      ),
    ],
  );

  String? _optional(String value) => value.trim().isEmpty ? null : value.trim();

  Widget _field(String key, TextEditingController controller, String ar, String en, String fr, {bool required = false, required int maxRunes}) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextFormField(
      key: ValueKey(key),
      controller: controller,
      validator: required
          ? (value) => _requiredWithin(value, maxRunes)
          : (value) => _maximumLength(value, maxRunes),
      decoration: InputDecoration(labelText: _trainingCatalogText(context, ar, en, fr)),
    ),
  );
}

class _CourseTypeOnceDialog extends StatefulWidget {
  const _CourseTypeOnceDialog();

  @override
  State<_CourseTypeOnceDialog> createState() => _CourseTypeOnceDialogState();
}

class _CourseTypeOnceDialogState extends State<_CourseTypeOnceDialog> {
  final _form = GlobalKey<FormState>();
  TrainingCourseType? _trainingType;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(_trainingCatalogText(
      context,
      'تحديد نوع التدريب لمرة واحدة',
      'Set training type once',
      'Définir le type de formation une seule fois',
    )),
    content: Form(
      key: _form,
      child: DropdownButtonFormField<TrainingCourseType>(
        key: const ValueKey('training-course-set-type-value'),
        initialValue: _trainingType,
        validator: (_) => _trainingType == null
            ? _trainingCatalogText(
                context,
                'نوع التدريب مطلوب.',
                'A training type is required.',
                'Le type de formation est obligatoire.',
              )
            : null,
        decoration: InputDecoration(
          labelText: _trainingCatalogText(
            context,
            'نوع التدريب المطلوب',
            'Required training type',
            'Type de formation obligatoire',
          ),
        ),
        items: [
          for (final type in TrainingCourseType.values)
            DropdownMenuItem(
              value: type,
              child: Text(_trainingTypeLabel(context, type)),
            ),
        ],
        onChanged: (value) => setState(() => _trainingType = value),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(_trainingCatalogText(context, 'إلغاء', 'Cancel', 'Annuler')),
      ),
      FilledButton(
        key: const ValueKey('training-course-set-type-save'),
        onPressed: () {
          if (!_form.currentState!.validate()) return;
          Navigator.pop(context, _trainingType);
        },
        child: Text(_trainingCatalogText(context, 'حفظ النوع', 'Save type', 'Enregistrer le type')),
      ),
    ],
  );
}
