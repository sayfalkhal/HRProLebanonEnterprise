import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/providers.dart';
import '../data/branch_record.dart';
import '../data/employee_eos_policy_source_client.dart';
import '../data/host_client.dart';

String _eosSourceText(BuildContext context, String ar, String en, String fr) =>
    switch (Localizations.localeOf(context).languageCode) {
      'ar' => ar,
      'fr' => fr,
      _ => en,
    };

class EmployeeEosPolicySourcesEntry extends StatelessWidget {
  const EmployeeEosPolicySourcesEntry({
    super.key,
    required this.company,
    required this.width,
  });

  final Company company;
  final double width;

  @override
  Widget build(BuildContext context) {
    if (!company.canReadSensitive) return const SizedBox.shrink();
    return SizedBox(
      width: width,
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: const ValueKey('dashboard-eos-policy-sources-entry'),
          onTap: () => Navigator.of(context).push<void>(
            MaterialPageRoute<void>(
              builder: (_) => EmployeeEosPolicySourcesPage(company: company),
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Row(
              children: [
                Icon(
                  Icons.library_books_outlined,
                  color: Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _eosSourceText(
                          context,
                          'مراجع مصادر نهاية الخدمة',
                          'EOS source register',
                          'Références des sources de fin de service',
                        ),
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _eosSourceText(
                          context,
                          'سجل مراجع ومواعيد النفاذ؛ غير معتمد كقاعدة.',
                          'Record source references and effective dates; entries are not adopted rules.',
                          'Enregistrez références et dates d’effet; les entrées ne sont pas des règles adoptées.',
                        ),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                const Icon(Icons.chevron_right),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class EmployeeEosPolicySourcesPage extends ConsumerStatefulWidget {
  const EmployeeEosPolicySourcesPage({
    super.key,
    required this.company,
  });

  final Company company;

  @override
  ConsumerState<EmployeeEosPolicySourcesPage> createState() =>
      _EmployeeEosPolicySourcesPageState();
}

class _EmployeeEosPolicySourcesPageState
    extends ConsumerState<EmployeeEosPolicySourcesPage> {
  final _formKey = GlobalKey<FormState>();
  final _title = TextEditingController();
  final _jurisdiction = TextEditingController();
  final _reference = TextEditingController();
  final _publishedOn = TextEditingController();
  final _effectiveFrom = TextEditingController();
  final _effectiveTo = TextEditingController();
  final _contentHash = TextEditingController();
  final Map<String, String> _pendingOperations = {};
  List<EmployeeEosPolicySource> _sources = const [];
  Object? _error;
  bool _errorForWrite = false;
  bool _loading = true;
  bool _saving = false;
  int _generation = 0;

  bool get _canWrite =>
      widget.company.canManageEmployees && widget.company.canReadSensitive;

  @override
  void initState() {
    super.initState();
    if (!widget.company.canReadSensitive) {
      _loading = false;
      _error = const HostError(ApiFailure.forbidden);
    } else {
      _load();
    }
  }

  @override
  void dispose() {
    _title.dispose();
    _jurisdiction.dispose();
    _reference.dispose();
    _publishedOn.dispose();
    _effectiveFrom.dispose();
    _effectiveTo.dispose();
    _contentHash.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (!widget.company.canReadSensitive) {
      if (mounted) {
        setState(() {
          _sources = const [];
          _loading = false;
          _error = const HostError(ApiFailure.forbidden);
          _errorForWrite = false;
        });
      }
      return;
    }
    final generation = ++_generation;
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
        _errorForWrite = false;
        _sources = const [];
      });
    }
    final token = ref.read(sessionProvider);
    if (token == null) {
      if (mounted && generation == _generation) {
        setState(() {
          _loading = false;
          _error = const HostError(ApiFailure.unauthorized);
          _errorForWrite = false;
        });
      }
      return;
    }
    try {
      final sources = await EmployeeEosPolicySourceClient(
        ref.read(hostProvider),
      ).list(token, widget.company.id);
      if (!mounted || generation != _generation) return;
      setState(() {
        _sources = sources;
        _loading = false;
      });
    } catch (error) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _sources = const [];
        _error = error;
        _errorForWrite = false;
        _loading = false;
      });
    }
  }

  String? _requiredText(
    String? value, {
    required String label,
    required int maxCodePoints,
  }) {
    final text = value?.trim() ?? '';
    if (text.isEmpty) {
      return _eosSourceText(
        context,
        'أدخل $label.',
        'Enter $label.',
        'Saisissez $label.',
      );
    }
    if (text.runes.length > maxCodePoints) {
      return _eosSourceText(
        context,
        'يجب ألا يتجاوز النص $maxCodePoints نقطة Unicode.',
        'Text must contain at most $maxCodePoints Unicode code points.',
        'Le texte ne doit pas dépasser $maxCodePoints points de code Unicode.',
      );
    }
    return null;
  }

  String? _dateValue(String? value, {required bool isRequired}) {
    final text = value?.trim() ?? '';
    if (text.isEmpty) {
      return isRequired
          ? _eosSourceText(
              context,
              'أدخل التاريخ بصيغة YYYY-MM-DD.',
              'Enter a date in YYYY-MM-DD format.',
              'Saisissez une date au format YYYY-MM-DD.',
            )
          : null;
    }
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(text)) {
      return _eosSourceText(
        context,
        'استخدم صيغة YYYY-MM-DD.',
        'Use YYYY-MM-DD format.',
        'Utilisez le format YYYY-MM-DD.',
      );
    }
    final parsed = DateTime.tryParse(text);
    if (parsed == null || parsed.toIso8601String().substring(0, 10) != text) {
      return _eosSourceText(
        context,
        'التاريخ غير صالح.',
        'The date is invalid.',
        'La date n’est pas valide.',
      );
    }
    return null;
  }

  String? _hashValue(String? value) {
    final text = value?.trim() ?? '';
    if (text.isNotEmpty && !RegExp(r'^[a-fA-F0-9]{64}$').hasMatch(text)) {
      return _eosSourceText(
        context,
        'يجب أن يتكون SHA-256 من 64 خانة سداسية عشرية.',
        'SHA-256 must contain 64 hexadecimal characters.',
        'SHA-256 doit contenir 64 caractères hexadécimaux.',
      );
    }
    return null;
  }

  Map<String, Object?> _draftBody() => {
    'source_title': _title.text.trim(),
    'jurisdiction_reference': _jurisdiction.text.trim(),
    'source_reference': _reference.text.trim(),
    'source_published_on': _nullable(_publishedOn.text),
    'effective_from': _effectiveFrom.text.trim(),
    'effective_to': _nullable(_effectiveTo.text),
    'content_sha256': _nullable(_contentHash.text)?.toLowerCase(),
  };

  String? _nullable(String value) => value.trim().isEmpty ? null : value.trim();

  Future<void> _append() async {
    if (!_canWrite || _saving || !_formKey.currentState!.validate()) return;
    final body = _draftBody();
    final from = DateTime.tryParse(body['effective_from'] as String);
    final toText = body['effective_to'] as String?;
    final to = toText == null ? null : DateTime.tryParse(toText);
    if (to != null && from != null && to.isBefore(from)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _eosSourceText(
              context,
              'يجب ألا يسبق تاريخ الانتهاء تاريخ البداية.',
              'The end date cannot be before the start date.',
              'La date de fin ne peut pas précéder la date de début.',
            ),
          ),
        ),
      );
      return;
    }
    final signature = jsonEncode(body);
    final token = ref.read(sessionProvider);
    if (token == null) {
      setState(() {
        _error = const HostError(ApiFailure.unauthorized);
        _errorForWrite = true;
      });
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
      _errorForWrite = false;
    });
    try {
      final receipt = await EmployeeEosPolicySourceClient(
        ref.read(hostProvider),
      ).append(
        token,
        widget.company.id,
        _pendingOperations.putIfAbsent(signature, newOperationId),
        body,
      );
      _pendingOperations.remove(signature);
      if (!mounted) return;
      _title.clear();
      _jurisdiction.clear();
      _reference.clear();
      _publishedOn.clear();
      _effectiveFrom.clear();
      _effectiveTo.clear();
      _contentHash.clear();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(_receiptMessage(receipt.verificationStatus))),
      );
      await _load();
    } catch (error) {
      if (error is HostError && error.reason == ApiFailure.conflict) {
        _pendingOperations.remove(signature);
        if (mounted) await _load();
      }
      if (mounted) {
        setState(() {
          _error = error;
          _errorForWrite = true;
        });
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  String _receiptMessage(String status) => status == 'unverified'
      ? _eosSourceText(
          context,
          'سُجل المرجع كغير متحقق منه. لم تُعتمد أي قاعدة.',
          'Source reference recorded as unverified. No rule was adopted.',
          'Référence enregistrée comme non vérifiée. Aucune règle n’a été adoptée.',
        )
      : _eosSourceText(
          context,
          'سُجل المرجع بحالة تحقق غير معروفة. لم تُعتمد أي قاعدة.',
          'Source reference recorded with an unknown verification status. No rule was adopted.',
          'Référence enregistrée avec un statut de vérification inconnu. Aucune règle n’a été adoptée.',
        );

  String _errorText(Object error, {required bool write}) => switch (error) {
    HostError(reason: ApiFailure.unauthorized) => _eosSourceText(
      context,
      'انتهت الجلسة. سجّل الدخول مجدداً.',
      'Your session ended. Sign in again.',
      'Votre session a expiré. Reconnectez-vous.',
    ),
    HostError(reason: ApiFailure.forbidden) => write
        ? _eosSourceText(
            context,
            'لا تملك صلاحية تسجيل مرجع المصدر.',
            'You cannot record a source reference.',
            'Vous ne pouvez pas enregistrer une référence source.',
          )
        : _eosSourceText(
            context,
            'لا تملك صلاحية قراءة مصادر هذه الشركة.',
            'You cannot read this company’s source register.',
            'Vous ne pouvez pas consulter le registre des sources de cette entreprise.',
          ),
    HostError(reason: ApiFailure.conflict) => _eosSourceText(
      context,
      'تعارض تسجيل المصدر. حدّث القائمة ثم راجع البيانات.',
      'The source append conflicted. Refresh the list and review the entry.',
      'L’ajout de la source est en conflit. Actualisez la liste et vérifiez l’entrée.',
    ),
    HostError(reason: ApiFailure.rateLimited) => _eosSourceText(
      context,
      'طلبات كثيرة. انتظر قليلاً ثم أعد المحاولة.',
      'Too many requests. Wait briefly and retry.',
      'Trop de requêtes. Patientez puis réessayez.',
    ),
    _ => _eosSourceText(
      context,
      'تعذر تحميل سجل المصادر أو تسجيل المرجع.',
      'Could not load the source register or record the reference.',
      'Impossible de charger le registre ou d’enregistrer la référence.',
    ),
  };

  @override
  Widget build(BuildContext context) => Scaffold(
    key: const ValueKey('employee-eos-policy-sources-page'),
    appBar: AppBar(
      title: Text(
        _eosSourceText(
          context,
          'مراجع مصادر نهاية الخدمة',
          'EOS source register',
          'Références des sources de fin de service',
        ),
      ),
      actions: [
        IconButton(
          key: const ValueKey('eos-policy-sources-refresh'),
          tooltip: _eosSourceText(context, 'تحديث', 'Refresh', 'Actualiser'),
          onPressed: _loading || _saving ? null : _load,
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          _eosSourceText(
            context,
            'هذا سجل مراجع مصدرية فقط. كل إدخال غير متحقق منه ولا يحدد أهلية أو قاعدة أو مبلغاً.',
            'This is a source-reference register only. Every entry is unverified and defines no eligibility, rule, or amount.',
            'Ce registre contient uniquement des références. Chaque entrée est non vérifiée et ne définit aucune admissibilité, règle ou valeur.',
          ),
        ),
        if (!_canWrite)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(
              _eosSourceText(
                context,
                'العرض فقط؛ يتطلب التسجيل صلاحية employee.manage مع employee.read_sensitive.',
                'Read only; recording requires employee.manage and employee.read_sensitive.',
                'Lecture seule ; l’enregistrement exige employee.manage et employee.read_sensitive.',
              ),
            ),
          ),
        if (_canWrite) ...[
          const SizedBox(height: 16),
          _appendForm(context),
        ],
        if (_loading)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (_error != null) ...[
          const SizedBox(height: 16),
          MaterialBanner(
            content: Text(_errorText(_error!, write: _errorForWrite)),
            actions: [
              TextButton(
                key: const ValueKey('eos-policy-sources-retry'),
                onPressed: _load,
                child: Text(_eosSourceText(context, 'إعادة المحاولة', 'Retry', 'Réessayer')),
              ),
            ],
          ),
        ] else if (_sources.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: Text(
              _eosSourceText(
                context,
                'لا توجد مراجع مسجلة.',
                'No source references have been recorded.',
                'Aucune référence n’a été enregistrée.',
              ),
              key: const ValueKey('eos-policy-sources-empty'),
            ),
          )
        else ...[
          const SizedBox(height: 20),
          for (final source in _sources) _sourceCard(context, source),
        ],
      ],
    ),
  );

  Widget _appendForm(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              _eosSourceText(
                context,
                'تسجيل مرجع مصدر غير متحقق منه',
                'Record an unverified source reference',
                'Enregistrer une référence non vérifiée',
              ),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            _textField(
              key: 'eos-source-title',
              controller: _title,
              label: _eosSourceText(context, 'عنوان المصدر', 'Source title', 'Titre de la source'),
              validator: (value) => _requiredText(
                value,
                label: _eosSourceText(context, 'عنوان المصدر', 'source title', 'le titre de la source'),
                maxCodePoints: 300,
              ),
              maxLength: 300,
            ),
            _textField(
              key: 'eos-source-jurisdiction',
              controller: _jurisdiction,
              label: _eosSourceText(context, 'مرجع الاختصاص', 'Jurisdiction reference', 'Référence de juridiction'),
              validator: (value) => _requiredText(
                value,
                label: _eosSourceText(context, 'مرجع الاختصاص', 'jurisdiction reference', 'la référence de juridiction'),
                maxCodePoints: 240,
              ),
              maxLength: 240,
            ),
            _textField(
              key: 'eos-source-reference',
              controller: _reference,
              label: _eosSourceText(context, 'الرابط أو المرجع العام', 'Public source reference', 'Référence publique de la source'),
              validator: (value) => _requiredText(
                value,
                label: _eosSourceText(context, 'مرجع المصدر', 'source reference', 'la référence de la source'),
                maxCodePoints: 1024,
              ),
              maxLength: 1024,
            ),
            _textField(
              key: 'eos-source-published-on',
              controller: _publishedOn,
              label: _eosSourceText(context, 'تاريخ النشر (اختياري)', 'Publication date (optional)', 'Date de publication (facultative)'),
              validator: (value) => _dateValue(value, isRequired: false),
              hint: 'YYYY-MM-DD',
            ),
            _textField(
              key: 'eos-source-effective-from',
              controller: _effectiveFrom,
              label: _eosSourceText(context, 'تاريخ السريان من', 'Effective from', 'En vigueur à partir du'),
              validator: (value) => _dateValue(value, isRequired: true),
              hint: 'YYYY-MM-DD',
            ),
            _textField(
              key: 'eos-source-effective-to',
              controller: _effectiveTo,
              label: _eosSourceText(context, 'تاريخ السريان إلى (اختياري)', 'Effective to (optional)', 'En vigueur jusqu’au (facultatif)'),
              validator: (value) => _dateValue(value, isRequired: false),
              hint: 'YYYY-MM-DD',
            ),
            _textField(
              key: 'eos-source-content-hash',
              controller: _contentHash,
              label: _eosSourceText(context, 'بصمة SHA-256 (اختيارية)', 'SHA-256 content hash (optional)', 'Empreinte SHA-256 (facultative)'),
              validator: _hashValue,
              maxLength: 64,
            ),
            const SizedBox(height: 8),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: FilledButton.icon(
                key: const ValueKey('eos-policy-source-append'),
                onPressed: _saving ? null : _append,
                icon: _saving
                    ? const SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.add),
                label: Text(_eosSourceText(context, 'تسجيل المرجع', 'Record source reference', 'Enregistrer la référence')),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _textField({
    required String key,
    required TextEditingController controller,
    required String label,
    required String? Function(String?) validator,
    String? hint,
    int? maxLength,
  }) => Padding(
    padding: const EdgeInsets.only(top: 10),
    child: TextFormField(
      key: ValueKey(key),
      controller: controller,
      decoration: InputDecoration(labelText: label, hintText: hint),
      enabled: !_saving,
      validator: validator,
      maxLength: maxLength,
      textDirection: hint == 'YYYY-MM-DD' || key == 'eos-source-content-hash'
          ? TextDirection.ltr
          : null,
    ),
  );

  Widget _sourceCard(BuildContext context, EmployeeEosPolicySource source) =>
      Card(
        key: ValueKey('eos-policy-source-${source.id}'),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '${source.title} · v${source.version}',
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                  ),
                  Chip(
                    label: Text(_statusLabel(context, source.verificationStatus)),
                  ),
                ],
              ),
              _metadata(context, 'Jurisdiction', source.jurisdictionReference, 'الاختصاص', 'Juridiction'),
              _metadata(context, 'Source reference', source.sourceReference, 'مرجع المصدر', 'Référence'),
              if (source.sourcePublishedOn != null)
                _metadata(context, 'Published on', source.sourcePublishedOn!, 'تاريخ النشر', 'Publié le'),
              _metadata(context, 'Effective from', source.effectiveFrom, 'السريان من', 'En vigueur depuis'),
              if (source.effectiveTo != null)
                _metadata(context, 'Effective to', source.effectiveTo!, 'السريان إلى', 'En vigueur jusqu’au'),
              if (source.contentSha256 != null)
                _metadata(context, 'SHA-256', source.contentSha256!, 'بصمة SHA-256', 'SHA-256'),
              _metadata(context, 'Record ID', source.id, 'معرف السجل', 'ID du registre'),
              _metadata(context, 'Recorded by', source.createdBy, 'سجله', 'Enregistré par'),
              _metadata(context, 'Recorded at', source.createdAt, 'وقت التسجيل', 'Enregistré le'),
            ],
          ),
        ),
      );

  Widget _metadata(
    BuildContext context,
    String en,
    String value,
    String ar,
    String fr,
  ) => Padding(
    padding: const EdgeInsets.only(top: 5),
    child: Text(
      '${_eosSourceText(context, ar, en, fr)}: $value',
      textDirection: _looksDirectional(value) ? TextDirection.ltr : null,
    ),
  );

  bool _looksDirectional(String value) =>
      value.contains('-') || value.contains(':') || value.contains('/') || value.contains('.');

  String _statusLabel(BuildContext context, String status) => switch (status) {
    'unverified' => _eosSourceText(
      context,
      'غير متحقق منه',
      'Unverified',
      'Non vérifié',
    ),
    _ => _eosSourceText(
      context,
      'حالة تحقق غير معروفة',
      'Unknown verification status',
      'Statut de vérification inconnu',
    ),
  };
}
