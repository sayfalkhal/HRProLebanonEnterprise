import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/providers.dart';
import '../data/branch_record.dart';
import '../data/host_client.dart';

String _fleetText(BuildContext context, String ar, String en, String fr) =>
    switch (Localizations.localeOf(context).languageCode) {
      'ar' => ar,
      'fr' => fr,
      _ => en,
    };

String _fleetDate(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

bool _fleetDateIsValid(String value) {
  final trimmed = value.trim();
  if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(trimmed)) return false;
  final parsed = DateTime.tryParse('${trimmed}T00:00:00Z');
  return parsed != null && _fleetDate(parsed.toUtc()) == trimmed;
}

bool _fleetUuidIsValid(String value) => RegExp(
  r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
).hasMatch(value.trim());

String _fleetOperationKey(
  String action,
  Map<String, Object?> fields, {
  int? version,
}) =>
    '$action:${version ?? ''}:${jsonEncode(fields)}';

String _fleetStatus(BuildContext context, String status) => switch (status) {
  'active' => _fleetText(context, 'نشطة', 'Active', 'Actif'),
  'inactive' => _fleetText(context, 'غير نشطة', 'Inactive', 'Inactif'),
  'disposed' => _fleetText(context, 'مستبعدة', 'Disposed', 'Retiré'),
  'maintenance' => _fleetText(context, 'صيانة', 'Maintenance', 'Entretien'),
  _ => _fleetText(context, 'حالة أخرى', 'Other status', 'Autre état'),
};

String _fleetServiceType(BuildContext context, String value) => switch (value) {
  'maintenance' => _fleetText(context, 'صيانة', 'Maintenance', 'Entretien'),
  'repair' => _fleetText(context, 'إصلاح', 'Repair', 'Réparation'),
  'inspection' => _fleetText(context, 'فحص', 'Inspection', 'Inspection'),
  _ => _fleetText(context, 'نوع خدمة آخر', 'Other service type', 'Autre type de service'),
};

String _fleetServiceState(BuildContext context, String value) => switch (value) {
  'scheduled' => _fleetText(context, 'مجدولة', 'Scheduled', 'Planifié'),
  'completed' => _fleetText(context, 'مكتملة', 'Completed', 'Terminé'),
  'cancelled' => _fleetText(context, 'ملغاة', 'Cancelled', 'Annulé'),
  _ => _fleetText(context, 'حالة خدمة أخرى', 'Other service status', 'Autre état de service'),
};

String _fleetExpenseType(BuildContext context, String value) => switch (value) {
  'fuel' => _fleetText(context, 'وقود', 'Fuel', 'Carburant'),
  'expense' => _fleetText(context, 'مصروف آخر', 'Other expense', 'Autre dépense'),
  _ => _fleetText(context, 'نوع مصروف آخر', 'Other expense type', 'Autre type de dépense'),
};

String? _fleetCorrectionLabel(BuildContext context, Object? correctsRecordId) =>
    correctsRecordId is String && correctsRecordId.trim().isNotEmpty
        ? _fleetText(
            context,
            'تصحيح لسجل سابق',
            'Correction of a prior record',
            'Correction d’un dossier antérieur',
          )
        : null;

String? _fleetRecordNote(BuildContext context, Object? value) =>
    value is String && value.trim().isNotEmpty
        ? '${_fleetText(context, 'ملاحظة', 'Note', 'Note')}: $value'
        : null;

String? _fleetAttachmentCountLabel(BuildContext context, Object? value) {
  if (value is! List) return null;
  final count = value
      .whereType<String>()
      .where((reference) => reference.trim().isNotEmpty)
      .length;
  if (count == 0) return null;
  return _fleetText(
    context,
    'المرفقات ($count)',
    'Attachments ($count)',
    'Pièces jointes ($count)',
  );
}

String _fleetCorrectedByOtherLabel(BuildContext context) => _fleetText(
  context,
  'تم تصحيحه بسجل آخر',
  'Corrected by another record',
  'Corrigé par un autre dossier',
);

Set<String> _fleetCorrectedRecordIds(
  Iterable<Map<String, dynamic>> records,
) {
  final ids = <String>{};
  for (final record in records) {
    final priorId = record['corrects_record_id'];
    if (priorId is String && priorId.trim().isNotEmpty) {
      ids.add(priorId.trim());
    }
  }
  return ids;
}

String _fleetAssignmentStatus(BuildContext context, String value) => switch (value) {
  'active' => _fleetText(context, 'قيد الاستخدام', 'Active', 'En cours'),
  'returned' => _fleetText(context, 'مُعادة', 'Returned', 'Retourné'),
  _ => _fleetText(context, 'حالة تعيين أخرى', 'Other assignment status', 'Autre état d’affectation'),
};

String _fleetReturnCondition(BuildContext context, String value) => switch (value) {
  'good' => _fleetText(context, 'جيدة', 'Good', 'Bon'),
  'damaged' => _fleetText(context, 'متضررة', 'Damaged', 'Endommagé'),
  'needs_service' => _fleetText(context, 'تحتاج صيانة', 'Needs service', 'À entretenir'),
  _ => _fleetText(context, 'حالة إرجاع أخرى', 'Other return condition', 'Autre état de retour'),
};

String _fleetHistoryResource(BuildContext context, String value) => switch (value) {
  'vehicle' => _fleetText(context, 'مركبة', 'Vehicle', 'Véhicule'),
  'assignment' => _fleetText(context, 'تعيين مركبة', 'Vehicle assignment', 'Affectation du véhicule'),
  'service_record' => _fleetText(context, 'سجل خدمة', 'Service record', 'Dossier d’entretien'),
  'expense_record' => _fleetText(context, 'مصروف مركبة', 'Vehicle expense', 'Dépense du véhicule'),
  _ => _fleetText(context, 'سجل أسطول', 'Fleet record', 'Dossier de flotte'),
};

String _fleetHistoryAction(BuildContext context, String value) => switch (value) {
  'created' => _fleetText(context, 'أُنشئ', 'Created', 'Créé'),
  'updated' => _fleetText(context, 'حُدّث', 'Updated', 'Mis à jour'),
  'assigned' => _fleetText(context, 'عُيّنت', 'Assigned', 'Affecté'),
  'returned' => _fleetText(context, 'أُعيدت', 'Returned', 'Retourné'),
  _ => _fleetText(context, 'تغيير', 'Changed', 'Modifié'),
};

String _fleetAlert(BuildContext context, String value) => switch (value) {
  'license_expiry' => _fleetText(
    context,
    'انتهاء الترخيص خلال 30 يوماً أو أقل',
    'License expiry due within 30 days or already due',
    'Expiration du permis dans les 30 jours ou dépassée',
  ),
  'insurance_expiry' => _fleetText(
    context,
    'انتهاء التأمين خلال 30 يوماً أو أقل',
    'Insurance expiry due within 30 days or already due',
    'Expiration de l’assurance dans les 30 jours ou dépassée',
  ),
  'service_due' => _fleetText(
    context,
    'موعد الصيانة المجدول خلال 30 يوماً أو أقل',
    'Scheduled service due within 30 days or overdue',
    'Entretien planifié dans les 30 jours ou en retard',
  ),
  _ => _fleetText(context, 'تنبيه آخر', 'Other alert', 'Autre alerte'),
};

String _fleetVehicleCount(BuildContext context, int count) => switch (
  Localizations.localeOf(context).languageCode,
) {
  'ar' => '$count مركبة',
  'fr' => '$count ${count == 1 ? 'véhicule' : 'véhicules'}',
  _ => '$count ${count == 1 ? 'vehicle' : 'vehicles'}',
};

String _fleetError(BuildContext context, Object error) => switch (error) {
  HostError(reason: ApiFailure.unauthorized) => _fleetText(
    context,
    'انتهت الجلسة. سجّل الدخول مجدداً.',
    'Your session ended. Sign in again.',
    'Votre session a expiré. Reconnectez-vous.',
  ),
  HostError(reason: ApiFailure.forbidden) => _fleetText(
    context,
    'ليس لديك صلاحية الوصول إلى سجل الأسطول.',
    'You do not have access to fleet records.',
    'Vous n’avez pas accès aux dossiers de flotte.',
  ),
  HostError(reason: ApiFailure.conflict) => _fleetText(
    context,
    'تعارض سجل الأسطول. حدّث البيانات وحاول مجدداً.',
    'A fleet record conflict occurred. Refresh and try again.',
    'Un conflit de dossier de flotte est survenu. Actualisez et réessayez.',
  ),
  _ => _fleetText(
    context,
    'تعذّر تحميل بيانات الأسطول أو حفظها. تحقق من الاتصال وحاول مجدداً.',
    'Fleet data could not be loaded or saved. Check the connection and retry.',
    'Impossible de charger ou d’enregistrer la flotte. Vérifiez la connexion et réessayez.',
  ),
};

class FleetManagementPage extends ConsumerStatefulWidget {
  const FleetManagementPage({super.key, required this.company});
  final Company company;

  @override
  ConsumerState<FleetManagementPage> createState() =>
      _FleetManagementPageState();
}

class _FleetManagementPageState extends ConsumerState<FleetManagementPage> {
  final _summaryForm = GlobalKey<FormState>();
  final _summaryFrom = TextEditingController();
  final _summaryTo = TextEditingController();
  final _summaryBranchId = TextEditingController();
  List<Map<String, dynamic>> _vehicles = [];
  String _vehicleStatusFilter = '';
  bool _loading = true;
  Object? _error;
  int _loadGeneration = 0;
  Map<String, dynamic>? _summary;
  Object? _summaryError;
  bool _summaryLoading = false;
  final _pendingOperations = <String, String>{};

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _summaryFrom.dispose();
    _summaryTo.dispose();
    _summaryBranchId.dispose();
    super.dispose();
  }

  String? _summaryDateValidator(String? value) {
    if (value == null || value.trim().isEmpty) return null;
    return _fleetDateIsValid(value)
        ? null
        : _fleetText(context, 'استخدم YYYY-MM-DD.', 'Use YYYY-MM-DD.', 'Utilisez AAAA-MM-JJ.');
  }

  String? _summaryBranchValidator(String? value) {
    if (value == null || value.trim().isEmpty) return null;
    return _fleetUuidIsValid(value)
        ? null
        : _fleetText(
            context,
            'أدخل معرّف فرع صالحاً بصيغة UUID.',
            'Enter a valid branch UUID.',
            'Entrez un UUID de succursale valide.',
          );
  }

  void _summaryFiltersChanged() {
    if (_summary == null && _summaryError == null) return;
    setState(() {
      _summary = null;
      _summaryError = null;
    });
  }

  Future<void> _loadSummary() async {
    if (!_summaryForm.currentState!.validate()) {
      setState(() {
        _summary = null;
        _summaryError = null;
      });
      return;
    }
    final from = _summaryFrom.text.trim();
    final to = _summaryTo.text.trim();
    if (from.isNotEmpty && to.isNotEmpty && from.compareTo(to) > 0) {
      setState(
        () {
          _summary = null;
          _summaryError = _fleetText(
            context,
            'يجب أن يكون تاريخ البداية قبل تاريخ النهاية.',
            'The start date must be on or before the end date.',
            'La date de début doit précéder ou correspondre à la date de fin.',
          );
        },
      );
      return;
    }
    final token = ref.read(sessionProvider);
    if (token == null) {
      setState(() {
        _summary = null;
        _summaryError = const HostError(ApiFailure.unauthorized);
      });
      return;
    }
    setState(() {
      _summary = null;
      _summaryLoading = true;
      _summaryError = null;
    });
    try {
      final summary = await ref.read(hostProvider).fleetSummary(
        token,
        widget.company.id,
        from: from.isEmpty ? null : from,
        to: to.isEmpty ? null : to,
        branchId: _summaryBranchId.text.trim().isEmpty
            ? null
            : _summaryBranchId.text.trim(),
      );
      if (mounted) setState(() => _summary = summary);
    } catch (error) {
      if (mounted) setState(() => _summaryError = error);
    } finally {
      if (mounted) setState(() => _summaryLoading = false);
    }
  }

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    final token = ref.read(sessionProvider);
    if (token == null) {
      if (mounted) {
        setState(() {
          _vehicles = [];
          _error = const HostError(ApiFailure.unauthorized);
          _loading = false;
        });
      }
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final vehicles = await ref
          .read(hostProvider)
          .fleetVehicles(
            token,
            widget.company.id,
            status: _vehicleStatusFilter.isEmpty ? null : _vehicleStatusFilter,
          );
      if (mounted && generation == _loadGeneration) {
        setState(() => _vehicles = vehicles);
      }
    } catch (error) {
      if (mounted && generation == _loadGeneration) {
        setState(() {
          _vehicles = [];
          _error = error;
        });
      }
    } finally {
      if (mounted && generation == _loadGeneration) {
        setState(() => _loading = false);
      }
    }
  }

  Future<bool> _canManageScope(String? branchId) async {
    final token = ref.read(sessionProvider);
    if (token == null ||
        (branchId != null && !_fleetUuidIsValid(branchId))) {
      return false;
    }
    try {
      return await ref.read(hostProvider).fleetCanManage(
        token,
        widget.company.id,
        branchId: branchId,
      );
    } catch (_) {
      return false;
    }
  }

  Future<void> _createVehicle() async {
    final fields = await showDialog<Map<String, Object?>>(
      context: context,
      builder: (_) => _FleetVehicleFormDialog(
        canManageScope: _canManageScope,
      ),
    );
    if (fields == null || !mounted) return;
    final token = ref.read(sessionProvider);
    if (token == null) return;
    final branchId = fields['branch_id'] as String?;
    if (!await _canManageScope(branchId)) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(_fleetError(context, const HostError(ApiFailure.forbidden))),
          ),
        );
      }
      return;
    }
    final operationKey = _fleetOperationKey('vehicle:new', fields);
    final operation = _pendingOperations.putIfAbsent(operationKey, newOperationId);
    try {
      await ref
          .read(hostProvider)
          .createFleetVehicle(token, widget.company.id, operation, fields);
      _pendingOperations.remove(operationKey);
      if (mounted) await _load();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(_fleetError(context, error))),
        );
      }
    }
  }

  Future<void> _details(Map<String, dynamic> vehicle) async {
    final changed = await showDialog<bool>(
      context: context,
      builder: (_) => _FleetVehicleDetailsDialog(
        company: widget.company,
        vehicle: vehicle,
        canManageScope: _canManageScope,
      ),
    );
    if (changed == true && mounted) await _load();
  }

  Future<void> _reviewHistory(String vehicleId) async {
    await showDialog<void>(
      context: context,
      builder: (_) => _FleetReviewHistoryDialog(
        company: widget.company,
        vehicleId: vehicleId,
      ),
    );
  }

  Widget _summaryCard(BuildContext context) {
    final summary = _summary;
    final currencies = summary == null
        ? <Map<String, dynamic>>[]
        : (summary['currencies'] as List)
              .map((row) => Map<String, dynamic>.from(row as Map))
              .toList();
    final vehicles = summary == null
        ? <Map<String, dynamic>>[]
        : (summary['vehicles'] as List)
              .map((row) => Map<String, dynamic>.from(row as Map))
              .toList();
    final errorText = _summaryError == null
        ? null
        : _summaryError is String
        ? _summaryError as String
        : _fleetError(context, _summaryError!);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Form(
          key: _summaryForm,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Icon(Icons.summarize_outlined),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      _fleetText(context, 'ملخص الأسطول', 'Fleet summary', 'Résumé de la flotte'),
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                _fleetText(
                  context,
                  'تعرض التكاليف منفصلة لكل عملة، دون تحويل أو جمع بين العملات.',
                  'Costs stay grouped by currency, with no conversion or cross-currency total.',
                  'Les coûts restent regroupés par devise, sans conversion ni total entre devises.',
                ),
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 12,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.end,
                children: [
                  SizedBox(
                    width: 220,
                    child: TextFormField(
                      key: const ValueKey('fleet-summary-from'),
                      controller: _summaryFrom,
                      validator: _summaryDateValidator,
                      enabled: !_summaryLoading,
                      onChanged: (_) => _summaryFiltersChanged(),
                      textDirection: TextDirection.ltr,
                      decoration: InputDecoration(
                        labelText: _fleetText(context, 'من · YYYY-MM-DD (اختياري)', 'From · YYYY-MM-DD (optional)', 'Du · AAAA-MM-JJ (facultatif)'),
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 220,
                    child: TextFormField(
                      key: const ValueKey('fleet-summary-to'),
                      controller: _summaryTo,
                      validator: _summaryDateValidator,
                      enabled: !_summaryLoading,
                      onChanged: (_) => _summaryFiltersChanged(),
                      textDirection: TextDirection.ltr,
                      decoration: InputDecoration(
                        labelText: _fleetText(context, 'إلى · YYYY-MM-DD (اختياري)', 'To · YYYY-MM-DD (optional)', 'Au · AAAA-MM-JJ (facultatif)'),
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 340,
                    child: TextFormField(
                      key: const ValueKey('fleet-summary-branch'),
                      controller: _summaryBranchId,
                      validator: _summaryBranchValidator,
                      enabled: !_summaryLoading,
                      onChanged: (_) => _summaryFiltersChanged(),
                      textDirection: TextDirection.ltr,
                      decoration: InputDecoration(
                        labelText: _fleetText(context, 'معرّف الفرع · UUID (اختياري)', 'Branch ID · UUID (optional)', 'ID de succursale · UUID (facultatif)'),
                      ),
                    ),
                  ),
                  FilledButton.icon(
                    key: const ValueKey('fleet-summary-load'),
                    onPressed: _summaryLoading ? null : _loadSummary,
                    icon: _summaryLoading
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.search),
                    label: Text(_fleetText(context, 'عرض الملخص', 'Load summary', 'Afficher le résumé')),
                  ),
                ],
              ),
              if (errorText != null) ...[
                const SizedBox(height: 10),
                Text(
                  errorText,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
              if (summary != null && !_summaryLoading) ...[
                const Divider(height: 28),
                if (currencies.isEmpty)
                  Text(_fleetText(context, 'لا توجد تكاليف في الفترة والنطاق المحددين.', 'No costs match this period and scope.', 'Aucun coût pour cette période et ce périmètre.'))
                else ...[
                  Text(
                    _fleetText(context, 'الإجماليات حسب العملة', 'Totals by currency', 'Totaux par devise'),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  for (final row in currencies) ...[
                    const SizedBox(height: 6),
                    Card(
                      child: ListTile(
                        leading: const Icon(Icons.account_balance_wallet_outlined),
                        title: Text(
                          '${row['currency']} · ${_fleetVehicleCount(context, row['vehicle_count'] as int)}',
                          textDirection: TextDirection.ltr,
                        ),
                        subtitle: Text(
                          '${_fleetText(context, 'الخدمة', 'Service', 'Entretien')}: ${row['service_cost']} ${row['currency']}  ·  ${_fleetText(context, 'المصروفات', 'Expenses', 'Dépenses')}: ${row['expense_cost']} ${row['currency']}',
                          textDirection: TextDirection.ltr,
                        ),
                      ),
                    ),
                  ],
                ],
                const SizedBox(height: 12),
                Text(
                  _fleetText(context, 'تنبيهات المركبات', 'Vehicle alerts', 'Alertes des véhicules'),
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                if (vehicles.isEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(_fleetText(context, 'لا توجد مركبات في النطاق المحدد.', 'No vehicles in this scope.', 'Aucun véhicule dans ce périmètre.')),
                  )
                else
                  for (final vehicle in vehicles)
                    _FleetReportVehicleTile(
                      vehicle: vehicle,
                      onHistory: () => _reviewHistory(vehicle['vehicle_id'] as String),
                    ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final locale = Localizations.localeOf(context).languageCode;
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          _fleetText(context, 'أسطول المركبات', 'Fleet', 'Parc automobile'),
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          IconButton(
            tooltip: _fleetText(context, 'تحديث', 'Refresh', 'Actualiser'),
            onPressed: _load,
            icon: const Icon(Icons.refresh),
          ),
          const SizedBox(width: 4),
        ],
      ),
      floatingActionButton: !_loading && _error == null
          ? FloatingActionButton.extended(
              key: const ValueKey('fleet-add-vehicle'),
              onPressed: _createVehicle,
              icon: const Icon(Icons.add),
              label: Text(
                _fleetText(context, 'إضافة مركبة', 'Add vehicle', 'Ajouter un véhicule'),
              ),
            )
          : null,
      body: LayoutBuilder(
        builder: (context, bounds) {
          final padding = bounds.maxWidth >= 920 ? 32.0 : 16.0;
          return ListView(
            padding: EdgeInsets.fromLTRB(padding, 20, padding, 100),
            children: [
              Text(
                widget.company.name(locale),
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 6),
              Text(
                _fleetText(
                  context,
                  'سجل مركبات الشركة وتعييناتها وسجل الخدمة والمصروفات.',
                  'Company vehicles, assignments, service history, and expenses.',
                  'Véhicules, affectations, historique d’entretien et dépenses de l’entreprise.',
                ),
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 20),
              _summaryCard(context),
              const SizedBox(height: 20),
              DropdownButtonFormField<String>(
                key: const ValueKey('fleet-vehicle-status-filter'),
                value: _vehicleStatusFilter,
                decoration: InputDecoration(
                  labelText: _fleetText(
                    context,
                    'حالة المركبة',
                    'Vehicle status',
                    'Statut du véhicule',
                  ),
                ),
                items: [
                  DropdownMenuItem(
                    value: '',
                    child: Text(
                      _fleetText(context, 'كل الحالات', 'All statuses', 'Tous les statuts'),
                    ),
                  ),
                  for (final status in const [
                    'active',
                    'inactive',
                    'disposed',
                    'maintenance',
                  ])
                    DropdownMenuItem(
                      value: status,
                      child: Text(_fleetStatus(context, status)),
                    ),
                ],
                onChanged: _loading
                    ? null
                    : (status) {
                        if (status == null || status == _vehicleStatusFilter) return;
                        setState(() => _vehicleStatusFilter = status);
                        _load();
                      },
              ),
              const SizedBox(height: 12),
              if (_loading)
                const Padding(
                  padding: EdgeInsets.all(32),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (_error != null)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(18),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(_fleetError(context, _error!)),
                        const SizedBox(height: 12),
                        OutlinedButton.icon(
                          onPressed: _load,
                          icon: const Icon(Icons.refresh),
                          label: Text(
                            _fleetText(context, 'إعادة المحاولة', 'Retry', 'Réessayer'),
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              else if (_vehicles.isEmpty)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      _fleetText(
                        context,
                        _vehicleStatusFilter.isEmpty
                            ? 'لا توجد مركبات في نطاق صلاحياتك.'
                            : 'لا توجد مركبات بهذه الحالة في نطاق صلاحياتك.',
                        _vehicleStatusFilter.isEmpty
                            ? 'No vehicles are available in your access scope.'
                            : 'No vehicles with this status are available in your access scope.',
                        _vehicleStatusFilter.isEmpty
                            ? 'Aucun véhicule n’est disponible dans votre périmètre d’accès.'
                            : 'Aucun véhicule avec ce statut n’est disponible dans votre périmètre d’accès.',
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ),
                )
              else
                for (final vehicle in _vehicles)
                  _FleetVehicleCard(
                    vehicle: vehicle,
                    onTap: () => _details(vehicle),
                  ),
            ],
          );
        },
      ),
    );
  }
}

class _FleetVehicleCard extends StatelessWidget {
  const _FleetVehicleCard({required this.vehicle, required this.onTap});
  final Map<String, dynamic> vehicle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final plate = vehicle['plate'] as String?;
    final subtitle = <String>[
      vehicle['vehicle_type'] as String? ?? '',
      if (plate != null && plate.isNotEmpty) plate,
      _fleetText(
        context,
        'عداد ${vehicle['odometer_km']} كم',
        '${vehicle['odometer_km']} km odometer',
        'Compteur ${vehicle['odometer_km']} km',
      ),
    ].where((value) => value.isNotEmpty).join(' · ');
    return Card(
      child: ListTile(
        key: ValueKey('fleet-vehicle-${vehicle['id']}'),
        onTap: onTap,
        leading: const CircleAvatar(child: Icon(Icons.directions_car_outlined)),
        title: Text(
          '${vehicle['make'] ?? ''} ${vehicle['model'] ?? ''}'.trim(),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Text(subtitle, textDirection: TextDirection.ltr),
        trailing: Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          children: [
            Chip(label: Text(_fleetStatus(context, vehicle['status'] as String))),
            const Icon(Icons.chevron_right),
          ],
        ),
      ),
    );
  }
}

class _FleetReportVehicleTile extends StatelessWidget {
  const _FleetReportVehicleTile({required this.vehicle, required this.onHistory});
  final Map<String, dynamic> vehicle;
  final VoidCallback onHistory;

  @override
  Widget build(BuildContext context) {
    final alerts = (vehicle['alerts'] as List).cast<String>();
    final odometer = vehicle['odometer_km'];
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.directions_car_filled_outlined),
              title: Text(
                '${_fleetText(context, 'المركبة', 'Vehicle', 'Véhicule')} · ${vehicle['vehicle_id']}',
                textDirection: TextDirection.ltr,
              ),
              subtitle: Text(
                '${_fleetStatus(context, vehicle['status'] as String)} · ${_fleetText(context, 'العداد', 'Odometer', 'Compteur')} $odometer km',
                textDirection: TextDirection.ltr,
              ),
            ),
            if (alerts.isEmpty)
              Padding(
                padding: const EdgeInsetsDirectional.only(start: 56, bottom: 8),
                child: Text(
                  _fleetText(
                    context,
                    'لا توجد تنبيهات للمواعيد المهيأة.',
                    'No configured date alerts.',
                    'Aucune alerte de date configurée.',
                  ),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              )
            else
              Padding(
                padding: const EdgeInsetsDirectional.only(start: 56, bottom: 8),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    for (final alert in alerts)
                      Chip(label: Text(_fleetAlert(context, alert))),
                  ],
                ),
              ),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: TextButton.icon(
                key: ValueKey('fleet-summary-history-${vehicle['vehicle_id']}'),
                onPressed: onHistory,
                icon: const Icon(Icons.history),
                label: Text(
                  _fleetText(
                    context,
                    'عرض سجل التدقيق',
                    'View audit history',
                    'Voir l’historique d’audit',
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FleetVehicleFormDialog extends StatefulWidget {
  const _FleetVehicleFormDialog({
    required this.canManageScope,
    this.vehicle,
  });

  final Future<bool> Function(String? branchId) canManageScope;
  final Map<String, dynamic>? vehicle;

  @override
  State<_FleetVehicleFormDialog> createState() => _FleetVehicleFormDialogState();
}

class _FleetVehicleFormDialogState extends State<_FleetVehicleFormDialog> {
  final _form = GlobalKey<FormState>();
  final _type = TextEditingController();
  final _make = TextEditingController();
  final _model = TextEditingController();
  final _year = TextEditingController();
  final _vin = TextEditingController();
  final _plate = TextEditingController();
  final _odometer = TextEditingController();
  final _branchId = TextEditingController();
  final _acquiredOn = TextEditingController();
  final _licenseExpires = TextEditingController();
  final _insuranceExpires = TextEditingController();
  String? _status;
  bool _scopeCanManage = false;
  bool _scopeChecking = true;
  int _scopeGeneration = 0;

  @override
  void initState() {
    super.initState();
    final vehicle = widget.vehicle;
    if (vehicle != null) {
      String value(String key) {
        final field = vehicle[key];
        return field == null ? '' : '$field';
      }

      _type.text = value('vehicle_type');
      _make.text = value('make');
      _model.text = value('model');
      _year.text = value('year');
      _vin.text = value('vin');
      _plate.text = value('plate');
      _odometer.text = value('odometer_km');
      _branchId.text = value('branch_id');
      _acquiredOn.text = value('acquired_on');
      _licenseExpires.text = value('license_expires_on');
      _insuranceExpires.text = value('insurance_expires_on');
      _status = vehicle['status'] as String?;
    }
    _branchId.addListener(_refreshScopeCapability);
    _refreshScopeCapability();
  }

  void _refreshScopeCapability() {
    final branchText = _branchId.text.trim();
    if (branchText.isNotEmpty && !_fleetUuidIsValid(branchText)) {
      _scopeGeneration++;
      setState(() {
        _scopeCanManage = false;
        _scopeChecking = false;
      });
      return;
    }
    final generation = ++_scopeGeneration;
    setState(() {
      _scopeCanManage = false;
      _scopeChecking = true;
    });
    widget.canManageScope(branchText.isEmpty ? null : branchText).then((allowed) {
      if (!mounted || generation != _scopeGeneration) return;
      setState(() {
        _scopeCanManage = allowed;
        _scopeChecking = false;
      });
    });
  }

  @override
  void dispose() {
    _branchId.removeListener(_refreshScopeCapability);
    for (final controller in [
      _type,
      _make,
      _model,
      _year,
      _vin,
      _plate,
      _odometer,
      _branchId,
      _acquiredOn,
      _licenseExpires,
      _insuranceExpires,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  String? _required(String? value) =>
      value == null || value.trim().isEmpty ? _fleetText(context, 'مطلوب', 'Required', 'Obligatoire') : null;

  String? _date(String? value) {
    if (value == null || value.trim().isEmpty) return null;
    if (!_fleetDateIsValid(value)) {
      return _fleetText(context, 'استخدم YYYY-MM-DD.', 'Use YYYY-MM-DD.', 'Utilisez AAAA-MM-JJ.');
    }
    return null;
  }

  String? _integer(String? value, {bool required = false}) {
    if (value == null || value.trim().isEmpty) {
      return required ? _required(value) : null;
    }
    final parsed = int.tryParse(value.trim());
    return parsed == null || parsed < 0
        ? _fleetText(context, 'أدخل عدداً صحيحاً موجباً.', 'Enter a non-negative whole number.', 'Entrez un nombre entier positif.')
        : null;
  }

  String? _branchIdValidator(String? value) {
    final trimmed = value?.trim() ?? '';
    if (trimmed.isEmpty || _fleetUuidIsValid(trimmed)) return null;
    return _fleetText(
      context,
      'أدخل معرّف فرع صالحاً بصيغة UUID.',
      'Enter a valid branch UUID.',
      'Entrez un UUID de succursale valide.',
    );
  }

  void _save() {
    if (!_form.currentState!.validate()) return;
    final nullable = (TextEditingController controller) =>
        controller.text.trim().isEmpty ? null : controller.text.trim();
    Navigator.pop(context, <String, Object?>{
      'vehicle_type': _type.text.trim(),
      'make': _make.text.trim(),
      'model': _model.text.trim(),
      'status': _status!,
      'odometer_km': int.parse(_odometer.text.trim()),
      if (widget.vehicle == null) 'branch_id': nullable(_branchId),
      'year': _year.text.trim().isEmpty ? null : int.parse(_year.text.trim()),
      'vin': nullable(_vin),
      'plate': nullable(_plate),
      'acquired_on': nullable(_acquiredOn),
      'license_expires_on': nullable(_licenseExpires),
      'insurance_expires_on': nullable(_insuranceExpires),
    });
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      widget.vehicle == null
          ? _fleetText(context, 'إضافة مركبة', 'Add vehicle', 'Ajouter un véhicule')
          : _fleetText(context, 'تعديل المركبة', 'Edit vehicle', 'Modifier le véhicule'),
    ),
    content: SizedBox(
      width: 560,
      child: Form(
        key: _form,
        child: SingleChildScrollView(
          child: Column(
            children: [
              _field(_type, _fleetText(context, 'نوع المركبة', 'Vehicle type', 'Type de véhicule'), validator: _required, key: const ValueKey('fleet-vehicle-type')),
              _field(_make, _fleetText(context, 'الصانع', 'Make', 'Marque'), validator: _required, key: const ValueKey('fleet-vehicle-make')),
              _field(_model, _fleetText(context, 'الطراز', 'Model', 'Modèle'), validator: _required, key: const ValueKey('fleet-vehicle-model')),
              _field(_year, _fleetText(context, 'سنة الصنع (اختياري)', 'Year (optional)', 'Année (facultatif)'), validator: _integer),
              _field(_vin, 'VIN', direction: TextDirection.ltr),
              _field(_plate, _fleetText(context, 'لوحة التسجيل', 'Plate', 'Immatriculation'), direction: TextDirection.ltr),
              _field(_odometer, _fleetText(context, 'قراءة العداد (كم)', 'Odometer (km)', 'Compteur (km)'), validator: (value) => _integer(value, required: true), direction: TextDirection.ltr, key: const ValueKey('fleet-vehicle-odometer')),
              _field(
                _branchId,
                widget.vehicle == null
                    ? _fleetText(
                        context,
                        'معرّف الفرع · UUID (اختياري)',
                        'Branch ID · UUID (optional)',
                        'ID de succursale · UUID (facultatif)',
                      )
                    : _fleetText(
                        context,
                        'نطاق الفرع (ثابت)',
                        'Branch scope (fixed)',
                        'Périmètre de succursale (fixe)',
                      ),
                validator: _branchIdValidator,
                direction: TextDirection.ltr,
                key: const ValueKey('fleet-vehicle-branch-id'),
                readOnly: widget.vehicle != null,
              ),
              _field(_acquiredOn, _fleetText(context, 'تاريخ الاقتناء', 'Acquired on', 'Acquis le'), validator: _date, direction: TextDirection.ltr),
              _field(_licenseExpires, _fleetText(context, 'انتهاء الترخيص (اختياري)', 'License expiry (optional)', 'Expiration du permis (facultatif)'), validator: _date, direction: TextDirection.ltr),
              _field(_insuranceExpires, _fleetText(context, 'انتهاء التأمين (اختياري)', 'Insurance expiry (optional)', 'Expiration de l’assurance (facultatif)'), validator: _date, direction: TextDirection.ltr),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                key: const ValueKey('fleet-vehicle-status'),
                initialValue: _status,
                decoration: InputDecoration(labelText: _fleetText(context, 'الحالة', 'Status', 'Statut')),
                items: [
                  for (final value in ['active', 'inactive', 'disposed', 'maintenance'])
                    DropdownMenuItem(value: value, child: Text(_fleetStatus(context, value))),
                ],
                validator: (value) => value == null
                    ? _fleetText(context, 'اختر حالة.', 'Choose a status.', 'Choisissez un statut.')
                    : null,
                onChanged: (value) => setState(() => _status = value),
              ),
              const SizedBox(height: 8),
              Text(
                _fleetText(context, 'تواريخ الترخيص والتأمين اختيارية ولا تضيف هذه الشاشة قواعد قانونية.', 'License and insurance dates are optional; this screen does not infer legal rules.', 'Les dates de permis et d’assurance sont facultatives; cet écran ne déduit aucune règle juridique.'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(_fleetText(context, 'إلغاء', 'Cancel', 'Annuler'))),
      FilledButton(
        key: const ValueKey('fleet-vehicle-save'),
        onPressed: _scopeCanManage && !_scopeChecking ? _save : null,
        child: Text(_fleetText(context, 'حفظ', 'Save', 'Enregistrer')),
      ),
    ],
  );

  Widget _field(
    TextEditingController controller,
    String label, {
    String? Function(String?)? validator,
    TextDirection? direction,
    Key? key,
    bool readOnly = false,
  }) => Padding(
    padding: const EdgeInsets.only(top: 10),
    child: TextFormField(
      key: key,
      controller: controller,
      validator: validator,
      readOnly: readOnly,
      textDirection: direction,
      decoration: InputDecoration(labelText: label),
    ),
  );
}

class _FleetVehicleDetailsDialog extends ConsumerStatefulWidget {
  const _FleetVehicleDetailsDialog({
    required this.company,
    required this.vehicle,
    required this.canManageScope,
  });
  final Company company;
  final Map<String, dynamic> vehicle;
  final Future<bool> Function(String? branchId) canManageScope;

  @override
  ConsumerState<_FleetVehicleDetailsDialog> createState() =>
      _FleetVehicleDetailsDialogState();
}

class _FleetVehicleDetailsDialogState
    extends ConsumerState<_FleetVehicleDetailsDialog> {
  List<Map<String, dynamic>> _assignments = [];
  List<Map<String, dynamic>> _serviceRecords = [];
  List<Map<String, dynamic>> _expenseRecords = [];
  List<Map<String, dynamic>> _history = [];
  late Map<String, dynamic> _vehicle;
  bool _loading = true;
  Object? _error;
  bool _changed = false;
  bool _canManage = false;
  int _loadGeneration = 0;
  final _pendingOperations = <String, String>{};

  @override
  void initState() {
    super.initState();
    _vehicle = widget.vehicle;
    _load();
  }

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    final token = ref.read(sessionProvider);
    if (token == null) {
      if (mounted) {
        setState(() {
          _assignments = [];
          _serviceRecords = [];
          _expenseRecords = [];
          _history = [];
          _canManage = false;
          _error = const HostError(ApiFailure.unauthorized);
          _loading = false;
        });
      }
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
      _canManage = false;
        _assignments = [];
        _serviceRecords = [];
        _expenseRecords = [];
        _history = [];
    });
    try {
      final client = ref.read(hostProvider);
      final vehicleId = widget.vehicle['id'] as String;
      final currentVehicle = await client.fleetVehicle(
        token,
        widget.company.id,
        vehicleId,
      );
      var canManage = false;
      try {
        canManage = await client.fleetCanManage(
          token,
          widget.company.id,
          branchId: currentVehicle['branch_id'] as String?,
        );
      } catch (_) {
        canManage = false;
      }
      final items = await client.fleetAssignments(
        token,
        widget.company.id,
        vehicleId,
      );
      final serviceRecords = await client.fleetServiceRecords(
        token,
        widget.company.id,
        vehicleId,
      );
      final expenseRecords = await client.fleetExpenseRecords(
        token,
        widget.company.id,
        vehicleId,
      );
      final history = await client.fleetVehicleHistory(
        token,
        widget.company.id,
        vehicleId,
      );
      if (mounted && generation == _loadGeneration) {
        setState(() {
          _vehicle = currentVehicle;
          _canManage = canManage;
          _assignments = items;
          _serviceRecords = serviceRecords;
          _expenseRecords = expenseRecords;
          _history = history;
        });
      }
    } catch (error) {
      if (mounted && generation == _loadGeneration) {
        setState(() {
          _assignments = [];
          _serviceRecords = [];
          _expenseRecords = [];
          _history = [];
          _canManage = false;
          _error = error;
        });
      }
    } finally {
      if (mounted && generation == _loadGeneration) {
        setState(() => _loading = false);
      }
    }
  }

  Future<bool> _refreshManageCapability() async {
    final token = ref.read(sessionProvider);
    if (token == null) {
      if (mounted) {
        setState(() => _canManage = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(_fleetError(context, const HostError(ApiFailure.unauthorized)))),
        );
      }
      return false;
    }
    try {
      final allowed = await ref.read(hostProvider).fleetCanManage(
        token,
        widget.company.id,
        branchId: _vehicle['branch_id'] as String?,
      );
      if (mounted) setState(() => _canManage = allowed);
      if (!allowed && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(_fleetError(context, const HostError(ApiFailure.forbidden)))),
        );
      }
      return allowed;
    } catch (error) {
      if (mounted) {
        setState(() => _canManage = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(_fleetError(context, error))),
        );
      }
      return false;
    }
  }

  Future<void> _editVehicle() async {
    if (!await _refreshManageCapability()) return;
    final fields = await showDialog<Map<String, Object?>>(
      context: context,
      builder: (_) => _FleetVehicleFormDialog(
        canManageScope: widget.canManageScope,
        vehicle: _vehicle,
      ),
    );
    if (fields == null || !mounted) return;
    final token = ref.read(sessionProvider);
    if (token == null) return;
    if (!await _refreshManageCapability()) return;
    final vehicleId = widget.vehicle['id'] as String;
    final vehicleVersion = _vehicle['version'] as int;
    final operationKey = _fleetOperationKey(
      'vehicle:$vehicleId',
      fields,
      version: vehicleVersion,
    );
    final operation = _pendingOperations.putIfAbsent(
      operationKey,
      newOperationId,
    );
    try {
      await ref.read(hostProvider).updateFleetVehicle(
        token,
        widget.company.id,
        vehicleId,
        vehicleVersion,
        operation,
        fields,
      );
      _pendingOperations.remove(operationKey);
      if (mounted) {
        _changed = true;
        await _load();
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(_fleetError(context, error))),
        );
      }
    }
  }

  Future<void> _assign() async {
    if (!await _refreshManageCapability()) return;
    final fields = await showDialog<Map<String, Object?>>(
      context: context,
      builder: (_) => const _FleetAssignmentFormDialog(),
    );
    if (fields == null || !mounted) return;
    final token = ref.read(sessionProvider);
    if (token == null) return;
    if (!await _refreshManageCapability()) return;
    final vehicleId = widget.vehicle['id'] as String;
    final vehicleVersion = _vehicle['version'] as int;
    final operationKey = _fleetOperationKey(
      'assignment:$vehicleId',
      fields,
      version: vehicleVersion,
    );
    final operation = _pendingOperations.putIfAbsent(operationKey, newOperationId);
    try {
      await ref.read(hostProvider).createFleetAssignment(
        token,
        widget.company.id,
        vehicleId,
        vehicleVersion,
        operation,
        fields,
      );
      _pendingOperations.remove(operationKey);
      if (mounted) {
        _changed = true;
        await _load();
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(_fleetError(context, error))),
        );
      }
    }
  }

  Future<void> _return(Map<String, dynamic> assignment) async {
    if (!await _refreshManageCapability()) return;
    final fields = await showDialog<Map<String, Object?>>(
      context: context,
      builder: (_) => const _FleetReturnFormDialog(),
    );
    if (fields == null || !mounted) return;
    final token = ref.read(sessionProvider);
    if (token == null) return;
    if (!await _refreshManageCapability()) return;
    final key = _fleetOperationKey(
      'return:${assignment['id']}',
      fields,
      version: assignment['version'] as int,
    );
    final operation = _pendingOperations.putIfAbsent(key, newOperationId);
    try {
      await ref.read(hostProvider).returnFleetAssignment(
        token,
        widget.company.id,
        assignment,
        operation,
        fields,
      );
      _pendingOperations.remove(key);
      if (mounted) {
        _changed = true;
        await _load();
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(_fleetError(context, error))),
        );
      }
    }
  }

  Future<void> _addServiceRecord() async {
    if (!await _refreshManageCapability()) return;
    final fields = await showDialog<Map<String, Object?>>(
      context: context,
      builder: (_) => _FleetServiceFormDialog(records: _serviceRecords),
    );
    if (fields == null || !mounted) return;
    final token = ref.read(sessionProvider);
    if (token == null) return;
    if (!await _refreshManageCapability()) return;
    final vehicleId = widget.vehicle['id'] as String;
    final vehicleVersion = _vehicle['version'] as int;
    final operationKey = _fleetOperationKey(
      'service:$vehicleId',
      fields,
      version: vehicleVersion,
    );
    final operation = _pendingOperations.putIfAbsent(operationKey, newOperationId);
    try {
      await ref.read(hostProvider).createFleetServiceRecord(
        token,
        widget.company.id,
        vehicleId,
        vehicleVersion,
        operation,
        fields,
      );
      _pendingOperations.remove(operationKey);
      if (mounted) {
        _changed = true;
        await _load();
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(_fleetError(context, error))),
        );
      }
    }
  }

  Future<void> _addExpenseRecord() async {
    if (!await _refreshManageCapability()) return;
    final fields = await showDialog<Map<String, Object?>>(
      context: context,
      builder: (_) => _FleetExpenseFormDialog(records: _expenseRecords),
    );
    if (fields == null || !mounted) return;
    final token = ref.read(sessionProvider);
    if (token == null) return;
    if (!await _refreshManageCapability()) return;
    final vehicleId = widget.vehicle['id'] as String;
    final vehicleVersion = _vehicle['version'] as int;
    final operationKey = _fleetOperationKey(
      'expense:$vehicleId',
      fields,
      version: vehicleVersion,
    );
    final operation = _pendingOperations.putIfAbsent(operationKey, newOperationId);
    try {
      await ref.read(hostProvider).createFleetExpenseRecord(
        token,
        widget.company.id,
        vehicleId,
        vehicleVersion,
        operation,
        fields,
      );
      _pendingOperations.remove(operationKey);
      if (mounted) {
        _changed = true;
        await _load();
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(_fleetError(context, error))),
        );
      }
    }
  }

  Widget _vehicleFactsView(BuildContext context) {
    String? dateValue(String key) {
      final value = _vehicle[key];
      return value is String && value.isNotEmpty ? value : null;
    }

    final acquiredOn = dateValue('acquired_on');
    final licenseExpiry = dateValue('license_expires_on');
    final insuranceExpiry = dateValue('insurance_expires_on');
    final rawType = _vehicle['vehicle_type'];
    final vehicleType = rawType is String && rawType.isNotEmpty ? rawType : null;
    final rawYear = _vehicle['year'];
    final year = rawYear is int ? rawYear : null;
    final rawVin = _vehicle['vin'];
    final vin = rawVin is String && rawVin.isNotEmpty ? rawVin : null;
    final rawBranchId = _vehicle['branch_id'];
    final branchId = rawBranchId is String && _fleetUuidIsValid(rawBranchId)
        ? rawBranchId
        : null;
    final hasValidScope = rawBranchId == null || branchId != null;
    final hasFacts = vehicleType != null ||
        year != null ||
        vin != null ||
        acquiredOn != null ||
        licenseExpiry != null ||
        insuranceExpiry != null ||
        hasValidScope;
    if (!hasFacts && !_canManage) {
      return Center(
        child: Text(
          _fleetText(
            context,
            'لا توجد بيانات للمركبة مسجلة.',
            'No vehicle facts are recorded.',
            'Aucune donnée de véhicule n’est enregistrée.',
          ),
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        if (_canManage)
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: OutlinedButton.icon(
              key: const ValueKey('fleet-edit-vehicle'),
              onPressed: _editVehicle,
              icon: const Icon(Icons.edit_outlined),
              label: Text(
                _fleetText(
                  context,
                  'تعديل المركبة',
                  'Edit vehicle',
                  'Modifier le véhicule',
                ),
              ),
            ),
          ),
        if (!hasFacts)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 20),
            child: Center(
              child: Text(
                _fleetText(
                  context,
                  'لا توجد بيانات للمركبة مسجلة.',
                  'No vehicle facts are recorded.',
                  'Aucune donnée de véhicule n’est enregistrée.',
                ),
              ),
            ),
          ),
        if (hasValidScope)
          ListTile(
            key: const ValueKey('fleet-vehicle-scope'),
            title: Text(_fleetText(context, 'نطاق المركبة', 'Vehicle scope', 'Périmètre du véhicule')),
            subtitle: Text(
              branchId == null
                  ? _fleetText(context, 'على مستوى الشركة', 'Company-wide', 'À l’échelle de l’entreprise')
                  : '${_fleetText(context, 'الفرع', 'Branch', 'Succursale')} · $branchId',
              textDirection: TextDirection.ltr,
            ),
          ),
        if (vehicleType != null)
          ListTile(
            key: const ValueKey('fleet-vehicle-type-fact'),
            title: Text(_fleetText(context, 'نوع المركبة', 'Vehicle type', 'Type de véhicule')),
            subtitle: Text(vehicleType, textDirection: TextDirection.ltr),
          ),
        if (year != null)
          ListTile(
            key: const ValueKey('fleet-vehicle-year'),
            title: Text(_fleetText(context, 'سنة الطراز', 'Model year', 'Année modèle')),
            subtitle: Text('$year', textDirection: TextDirection.ltr),
          ),
        if (vin != null)
          ListTile(
            key: const ValueKey('fleet-vehicle-vin'),
            title: Text(_fleetText(context, 'رقم الهيكل (VIN)', 'VIN', 'VIN')),
            subtitle: Text(vin, textDirection: TextDirection.ltr),
          ),
        if (acquiredOn != null)
          ListTile(
            key: const ValueKey('fleet-vehicle-acquired-on'),
            title: Text(_fleetText(context, 'تاريخ الاقتناء', 'Acquired on', 'Acquis le')),
            subtitle: Text(acquiredOn, textDirection: TextDirection.ltr),
          ),
        if (licenseExpiry != null)
          ListTile(
            key: const ValueKey('fleet-vehicle-license-expiry'),
            title: Text(_fleetText(context, 'انتهاء الترخيص المسجل', 'Recorded license expiry', 'Expiration du permis enregistrée')),
            subtitle: Text(licenseExpiry, textDirection: TextDirection.ltr),
          ),
        if (insuranceExpiry != null)
          ListTile(
            key: const ValueKey('fleet-vehicle-insurance-expiry'),
            title: Text(_fleetText(context, 'انتهاء التأمين المسجل', 'Recorded insurance expiry', 'Expiration de l’assurance enregistrée')),
            subtitle: Text(insuranceExpiry, textDirection: TextDirection.ltr),
          ),
      ],
    );
  }

  Widget _assignmentsView(BuildContext context) => Column(
    children: [
      _sectionHeader(
        context,
        _fleetText(context, 'سجل التعيينات', 'Assignment history', 'Historique des affectations'),
        _fleetText(context, 'تعيين', 'Assign', 'Affecter'),
        Icons.person_add_alt_1_outlined,
        const ValueKey('fleet-add-assignment'),
        _assign,
        showAction: _canManage,
      ),
      Expanded(
        child: _assignments.isEmpty
            ? Center(child: Text(_fleetText(context, 'لا توجد تعيينات مسجلة.', 'No assignments recorded.', 'Aucune affectation enregistrée.')))
            : ListView.builder(
                itemCount: _assignments.length,
                itemBuilder: (context, index) {
                  final assignment = _assignments[index];
                  final open = assignment['returned_on'] == null;
                  final rawEmployeeLabel = assignment['employee_label'];
                  final employeeLabel = rawEmployeeLabel is String &&
                          rawEmployeeLabel.isNotEmpty
                      ? rawEmployeeLabel
                      : null;
                  final title = employeeLabel == null || employeeLabel.isEmpty
                      ? _fleetText(context, 'تعيين موظف', 'Employee assignment', 'Affectation employé')
                      : employeeLabel;
                  final note = _fleetRecordNote(context, assignment['note']);
                  final facts = [
                    '${_fleetText(context, 'الحالة', 'Status', 'Statut')}: ${_fleetAssignmentStatus(context, assignment['status'] as String)}',
                    '${_fleetText(context, 'تاريخ التسليم', 'Assigned', 'Affecté le')}: ${assignment['assigned_on']}',
                    if (assignment['expected_return_on'] != null)
                      '${_fleetText(context, 'الإرجاع المتوقع', 'Expected return', 'Retour prévu')}: ${assignment['expected_return_on']}',
                    if (assignment['returned_on'] != null)
                      '${_fleetText(context, 'تم الإرجاع', 'Returned', 'Retourné le')}: ${assignment['returned_on']}',
                    '${_fleetText(context, 'عداد التسليم', 'Start odometer', 'Compteur au départ')}: ${assignment['odometer_start_km']} km',
                    if (assignment['odometer_end_km'] != null)
                      '${_fleetText(context, 'عداد الإرجاع', 'Return odometer', 'Compteur au retour')}: ${assignment['odometer_end_km']} km',
                    if (assignment['condition_on_return'] is String)
                      '${_fleetText(context, 'الحالة عند الإرجاع', 'Condition on return', 'État au retour')}: ${_fleetReturnCondition(context, assignment['condition_on_return'] as String)}',
                    if (note != null) note,
                  ].join(' · ');
                  return Card(
                    margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                    child: ListTile(
                      leading: Icon(open ? Icons.assignment_ind_outlined : Icons.assignment_turned_in_outlined),
                      title: Text(title),
                      subtitle: Text(facts, textDirection: TextDirection.ltr),
                      trailing: open && _canManage
                          ? TextButton(
                              onPressed: () => _return(assignment),
                              child: Text(_fleetText(context, 'إرجاع', 'Return', 'Retourner')),
                            )
                          : null,
                    ),
                  );
                },
              ),
      ),
    ],
  );

  Widget _serviceView(BuildContext context) {
    final correctedRecordIds = _fleetCorrectedRecordIds(_serviceRecords);
    return Column(
      children: [
      _sectionHeader(
        context,
        _fleetText(context, 'سجل الخدمة', 'Service history', 'Historique d’entretien'),
        _fleetText(context, 'إضافة سجل', 'Add record', 'Ajouter un dossier'),
        Icons.build_outlined,
        const ValueKey('fleet-add-service'),
        _addServiceRecord,
        showAction: _canManage,
      ),
      Expanded(
        child: _serviceRecords.isEmpty
            ? Center(child: Text(_fleetText(context, 'لا توجد سجلات خدمة.', 'No service records.', 'Aucun dossier d’entretien.')))
            : ListView.builder(
                itemCount: _serviceRecords.length,
                itemBuilder: (context, index) {
                  final row = _serviceRecords[index];
                  final isCorrected = correctedRecordIds.contains(row['id']);
                  final amount = row['cost'] == null
                      ? null
                      : '${row['cost']} ${row['currency'] ?? ''}';
                  final vendor = row['vendor'] as String?;
                  final completedOn = row['completed_on'] as String?;
                  final dueOn = row['due_on'] as String?;
                  final reference = row['reference'] as String?;
                  final note = _fleetRecordNote(context, row['note']);
                  final attachments = _fleetAttachmentCountLabel(
                    context,
                    row['attachment_refs'],
                  );
                  final correction = _fleetCorrectionLabel(
                    context,
                    row['corrects_record_id'],
                  );
                  final facts = [
                    '${row['scheduled_on']} · ${_fleetText(context, 'العداد', 'Odometer', 'Compteur')} ${row['odometer_km']} km',
                    if (completedOn != null && completedOn.isNotEmpty)
                      '${_fleetText(context, 'اكتمل في', 'Completed', 'Terminé le')}: $completedOn',
                    if (dueOn != null && dueOn.isNotEmpty)
                      '${_fleetText(context, 'موعد الاستحقاق', 'Due', 'Échéance')}: $dueOn',
                    if (vendor != null && vendor.isNotEmpty) vendor,
                    if (reference != null && reference.isNotEmpty)
                      '${_fleetText(context, 'المرجع', 'Reference', 'Référence')}: $reference',
                    if (amount != null) amount,
                    if (note != null) note,
                    if (attachments != null) attachments,
                    if (correction != null) correction,
                    if (isCorrected) _fleetCorrectedByOtherLabel(context),
                  ].join(' · ');
                  return Card(
                    key: ValueKey('fleet-service-record-${row['id']}'),
                    margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                    child: ListTile(
                      leading: const Icon(Icons.build_circle_outlined),
                      title: Text(
                        '${_fleetServiceType(context, row['service_type'] as String)} · ${_fleetServiceState(context, row['status'] as String)}',
                      ),
                      subtitle: Text(
                        facts,
                        textDirection: TextDirection.ltr,
                      ),
                    ),
                  );
                },
              ),
      ),
      ],
    );
  }

  Widget _expensesView(BuildContext context) {
    final correctedRecordIds = _fleetCorrectedRecordIds(_expenseRecords);
    return Column(
      children: [
      _sectionHeader(
        context,
        _fleetText(context, 'مصروفات المركبة', 'Vehicle expenses', 'Dépenses du véhicule'),
        _fleetText(context, 'إضافة مصروف', 'Add expense', 'Ajouter une dépense'),
        Icons.receipt_long_outlined,
        const ValueKey('fleet-add-expense'),
        _addExpenseRecord,
        showAction: _canManage,
      ),
      Expanded(
        child: _expenseRecords.isEmpty
            ? Center(child: Text(_fleetText(context, 'لا توجد مصروفات مسجلة.', 'No expenses recorded.', 'Aucune dépense enregistrée.')))
            : ListView.builder(
                itemCount: _expenseRecords.length,
                itemBuilder: (context, index) {
                  final row = _expenseRecords[index];
                  final isCorrected = correctedRecordIds.contains(row['id']);
                  final vendor = row['vendor'] as String?;
                  final reference = row['reference'] as String?;
                  final odometer = row['odometer_km'];
                  final note = _fleetRecordNote(context, row['note']);
                  final attachments = _fleetAttachmentCountLabel(
                    context,
                    row['attachment_refs'],
                  );
                  final correction = _fleetCorrectionLabel(
                    context,
                    row['corrects_record_id'],
                  );
                  final facts = [
                    row['occurred_on'] as String,
                    if (vendor != null && vendor.isNotEmpty) vendor,
                    if (reference != null && reference.isNotEmpty)
                      '${_fleetText(context, 'المرجع', 'Reference', 'Référence')}: $reference',
                    if (odometer is int)
                      '${_fleetText(context, 'العداد', 'Odometer', 'Compteur')}: $odometer km',
                    if (note != null) note,
                    if (attachments != null) attachments,
                    if (correction != null) correction,
                    if (isCorrected) _fleetCorrectedByOtherLabel(context),
                  ].join(' · ');
                  return Card(
                    key: ValueKey('fleet-expense-record-${row['id']}'),
                    margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                    child: ListTile(
                      leading: const Icon(Icons.receipt_outlined),
                      title: Text(
                        '${_fleetExpenseType(context, row['expense_type'] as String)} · ${row['amount']} ${row['currency']}',
                      ),
                      subtitle: Text(
                        facts,
                        textDirection: TextDirection.ltr,
                      ),
                    ),
                  );
                },
              ),
      ),
      ],
    );
  }

  Widget _historyView(BuildContext context) => Column(
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          child: Text(
            _fleetText(context, 'سجل تدقيق المركبة', 'Vehicle audit history', 'Historique d’audit du véhicule'),
            style: Theme.of(context).textTheme.titleMedium,
          ),
        ),
      ),
      Expanded(
        child: _FleetHistoryEvents(history: _history),
      ),
    ],
  );

  Widget _sectionHeader(
    BuildContext context,
    String title,
    String action,
    IconData icon,
    Key actionKey,
    VoidCallback onPressed, {
    bool showAction = true,
  }) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
    child: Row(
      children: [
        Expanded(child: Text(title, style: Theme.of(context).textTheme.titleMedium)),
        if (showAction)
          FilledButton.icon(
            key: actionKey,
            onPressed: onPressed,
            icon: Icon(icon),
            label: Text(action),
          ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: 5,
    child: Dialog(
      child: SizedBox(
        width: 800,
        height: 640,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 12, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (_error != null || _loading) ...[
                          Text(
                            _fleetText(context, 'تفاصيل المركبة', 'Vehicle details', 'Détails du véhicule'),
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                        ] else ...[
                          Text(
                            '${_vehicle['make'] ?? ''} ${_vehicle['model'] ?? ''}'.trim(),
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                          Text(
                            '${_vehicle['plate'] ?? ''} · ${_fleetStatus(context, _vehicle['status'] as String)}',
                            textDirection: TextDirection.ltr,
                          ),
                        ],
                      ],
                    ),
                  ),
                  IconButton(onPressed: _load, icon: const Icon(Icons.refresh)),
                  IconButton(
                    onPressed: () => Navigator.pop(context, _changed),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            TabBar(
              tabs: [
                Tab(text: _fleetText(context, 'التعيينات', 'Assignments', 'Affectations')),
                Tab(text: _fleetText(context, 'الخدمة', 'Service', 'Entretien')),
                Tab(text: _fleetText(context, 'المصروفات', 'Expenses', 'Dépenses')),
                Tab(text: _fleetText(context, 'السجل', 'History', 'Historique')),
                Tab(text: _fleetText(context, 'بيانات المركبة', 'Vehicle facts', 'Fiche véhicule')),
              ],
            ),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(_fleetError(context, _error!)),
                      ),
                    )
                  : TabBarView(
                      children: [
                        _assignmentsView(context),
                        _serviceView(context),
                        _expensesView(context),
                        _historyView(context),
                        _vehicleFactsView(context),
                      ],
                    ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _FleetHistoryEvents extends StatelessWidget {
  const _FleetHistoryEvents({required this.history});

  final List<Map<String, dynamic>> history;

  @override
  Widget build(BuildContext context) => history.isEmpty
      ? Center(
          child: Text(
            _fleetText(
              context,
              'لا يوجد سجل تدقيق للمركبة.',
              'No vehicle history recorded.',
              'Aucun historique du véhicule.',
            ),
          ),
        )
      : ListView.builder(
          itemCount: history.length,
          itemBuilder: (context, index) {
            final event = history[index];
            final resource = _fleetHistoryResource(
              context,
              event['resource_type'] as String? ?? '',
            );
            final action = _fleetHistoryAction(
              context,
              event['action'] as String? ?? '',
            );
            return Card(
              key: ValueKey('fleet-history-${event['id']}'),
              margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
              child: ListTile(
                leading: const Icon(Icons.history),
                title: Text('$resource · $action'),
                subtitle: Text(
                  '${event['occurred_at']} · ${_fleetText(context, 'الإصدار', 'Version', 'Version')} ${event['version']}',
                  textDirection: TextDirection.ltr,
                ),
              ),
            );
          },
        );
}

class _FleetReviewHistoryDialog extends ConsumerStatefulWidget {
  const _FleetReviewHistoryDialog({required this.company, required this.vehicleId});

  final Company company;
  final String vehicleId;

  @override
  ConsumerState<_FleetReviewHistoryDialog> createState() =>
      _FleetReviewHistoryDialogState();
}

class _FleetReviewHistoryDialogState
    extends ConsumerState<_FleetReviewHistoryDialog> {
  List<Map<String, dynamic>> _history = [];
  Object? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool retry = false}) async {
    if (retry && mounted) {
      setState(() {
        _history = [];
        _error = null;
        _loading = true;
      });
    }
    final token = ref.read(sessionProvider);
    if (token == null) {
      setState(() {
        _error = const HostError(ApiFailure.unauthorized);
        _loading = false;
      });
      return;
    }
    try {
      final history = await ref.read(hostProvider).fleetVehicleHistory(
        token,
        widget.company.id,
        widget.vehicleId,
      );
      if (mounted) setState(() => _history = history);
    } catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      _fleetText(
        context,
        'سجل تدقيق المركبة',
        'Vehicle audit history',
        'Historique d’audit du véhicule',
      ),
    ),
    content: SizedBox(
      width: 640,
      height: 460,
      child: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(_fleetError(context, _error!)),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    key: const ValueKey('fleet-review-history-retry'),
                    onPressed: _loading ? null : () => _load(retry: true),
                    icon: const Icon(Icons.refresh),
                    label: Text(
                      _fleetText(context, 'إعادة المحاولة', 'Retry', 'Réessayer'),
                    ),
                  ),
                ],
              ),
            )
          : _FleetHistoryEvents(history: _history),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(_fleetText(context, 'إغلاق', 'Close', 'Fermer')),
      ),
    ],
  );
}

class _FleetAssignmentFormDialog extends StatefulWidget {
  const _FleetAssignmentFormDialog();

  @override
  State<_FleetAssignmentFormDialog> createState() => _FleetAssignmentFormDialogState();
}

class _FleetAssignmentFormDialogState extends State<_FleetAssignmentFormDialog> {
  final _form = GlobalKey<FormState>();
  final _employeeId = TextEditingController();
  final _assignedOn = TextEditingController();
  final _expectedReturn = TextEditingController();
  final _odometer = TextEditingController();

  @override
  void dispose() {
    _employeeId.dispose();
    _assignedOn.dispose();
    _expectedReturn.dispose();
    _odometer.dispose();
    super.dispose();
  }

  String? _date(String? value, {bool required = false}) {
    if (value == null || value.trim().isEmpty) {
      return required ? _fleetText(context, 'مطلوب', 'Required', 'Obligatoire') : null;
    }
    return !_fleetDateIsValid(value)
        ? _fleetText(context, 'استخدم YYYY-MM-DD.', 'Use YYYY-MM-DD.', 'Utilisez AAAA-MM-JJ.')
        : null;
  }

  String? _employeeUuid(String? value) {
    final trimmed = value?.trim() ?? '';
    if (trimmed.isEmpty) {
      return _fleetText(context, 'مطلوب', 'Required', 'Obligatoire');
    }
    return RegExp(
      r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[1-8][0-9a-fA-F]{3}-[89abAB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}$',
    ).hasMatch(trimmed)
        ? null
        : _fleetText(
            context,
            'أدخل معرّف موظف صالحاً بصيغة UUID.',
            'Enter a valid employee UUID.',
            'Entrez un UUID d’employé valide.',
          );
  }

  void _save() {
    if (!_form.currentState!.validate()) return;
    Navigator.pop(context, <String, Object?>{
      'employee_id': _employeeId.text.trim(),
      'assigned_on': _assignedOn.text.trim(),
      'expected_return_on': _expectedReturn.text.trim().isEmpty ? null : _expectedReturn.text.trim(),
      'odometer_start_km': int.parse(_odometer.text.trim()),
    });
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(_fleetText(context, 'تعيين المركبة', 'Assign vehicle', 'Affecter le véhicule')),
    content: SizedBox(
      width: 480,
      child: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(
              key: const ValueKey('fleet-assignment-employee-id'),
              controller: _employeeId,
              textDirection: TextDirection.ltr,
              decoration: InputDecoration(
                labelText: _fleetText(context, 'معرّف الموظف', 'Employee ID', 'ID de l’employé'),
                helperText: _fleetText(context, 'أدخل معرّف الموظف داخل الشركة.', 'Enter an employee ID within this company.', 'Entrez un ID d’employé de cette entreprise.'),
              ),
              validator: _employeeUuid,
            ),
            const SizedBox(height: 10),
            _dateField(_assignedOn, _fleetText(context, 'تاريخ التسليم · YYYY-MM-DD', 'Assigned on · YYYY-MM-DD', 'Affecté le · AAAA-MM-JJ'), (value) => _date(value, required: true), key: const ValueKey('fleet-assignment-date')),
            _dateField(_expectedReturn, _fleetText(context, 'الإرجاع المتوقع (اختياري)', 'Expected return (optional)', 'Retour prévu (facultatif)'), _date),
            const SizedBox(height: 10),
            TextFormField(
              key: const ValueKey('fleet-assignment-odometer'),
              controller: _odometer,
              keyboardType: TextInputType.number,
              textDirection: TextDirection.ltr,
              decoration: InputDecoration(labelText: _fleetText(context, 'عداد البداية (كم)', 'Starting odometer (km)', 'Compteur initial (km)')),
              validator: (value) {
                final number = int.tryParse(value?.trim() ?? '');
                return number == null || number < 0
                    ? _fleetText(context, 'أدخل عدداً صحيحاً موجباً.', 'Enter a non-negative whole number.', 'Entrez un nombre entier positif.')
                    : null;
              },
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(_fleetText(context, 'إلغاء', 'Cancel', 'Annuler'))),
      FilledButton(key: const ValueKey('fleet-assignment-save'), onPressed: _save, child: Text(_fleetText(context, 'تعيين', 'Assign', 'Affecter'))),
    ],
  );

  Widget _dateField(
    TextEditingController controller,
    String label,
    String? Function(String?) validator,
    {Key? key}
  ) => Padding(
    padding: const EdgeInsets.only(top: 10),
    child: TextFormField(
      key: key,
      controller: controller,
      validator: validator,
      textDirection: TextDirection.ltr,
      decoration: InputDecoration(labelText: label),
    ),
  );
}

class _FleetReturnFormDialog extends StatefulWidget {
  const _FleetReturnFormDialog();

  @override
  State<_FleetReturnFormDialog> createState() => _FleetReturnFormDialogState();
}

class _FleetReturnFormDialogState extends State<_FleetReturnFormDialog> {
  final _form = GlobalKey<FormState>();
  final _date = TextEditingController();
  final _odometer = TextEditingController();
  final _note = TextEditingController();
  String? _condition;

  @override
  void dispose() {
    _date.dispose();
    _odometer.dispose();
    _note.dispose();
    super.dispose();
  }

  void _save() {
    if (!_form.currentState!.validate()) return;
    Navigator.pop(context, <String, Object?>{
      'returned_on': _date.text.trim(),
      'odometer_end_km': int.parse(_odometer.text.trim()),
      'condition_on_return': _condition!,
      'note': _note.text.trim(),
    });
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(_fleetText(context, 'إرجاع المركبة', 'Return vehicle', 'Retour du véhicule')),
    content: SizedBox(
      width: 480,
      child: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(
              controller: _date,
              textDirection: TextDirection.ltr,
              decoration: InputDecoration(labelText: _fleetText(context, 'تاريخ الإرجاع · YYYY-MM-DD', 'Returned on · YYYY-MM-DD', 'Retourné le · AAAA-MM-JJ')),
              validator: (value) {
                return value == null || !_fleetDateIsValid(value)
                    ? _fleetText(context, 'استخدم YYYY-MM-DD.', 'Use YYYY-MM-DD.', 'Utilisez AAAA-MM-JJ.')
                    : null;
              },
            ),
            const SizedBox(height: 10),
            TextFormField(
              controller: _odometer,
              keyboardType: TextInputType.number,
              textDirection: TextDirection.ltr,
              decoration: InputDecoration(labelText: _fleetText(context, 'عداد النهاية (كم)', 'Ending odometer (km)', 'Compteur final (km)')),
              validator: (value) {
                final number = int.tryParse(value?.trim() ?? '');
                return number == null || number < 0
                    ? _fleetText(context, 'أدخل عدداً صحيحاً موجباً.', 'Enter a non-negative whole number.', 'Entrez un nombre entier positif.')
                    : null;
              },
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              initialValue: _condition,
              decoration: InputDecoration(labelText: _fleetText(context, 'الحالة عند الإرجاع', 'Condition on return', 'État au retour')),
              items: [
                DropdownMenuItem(value: 'good', child: Text(_fleetText(context, 'جيدة', 'Good', 'Bon'))),
                DropdownMenuItem(value: 'damaged', child: Text(_fleetText(context, 'متضررة', 'Damaged', 'Endommagé'))),
                DropdownMenuItem(value: 'needs_service', child: Text(_fleetText(context, 'تحتاج صيانة', 'Needs service', 'À entretenir'))),
              ],
              validator: (value) => value == null
                  ? _fleetText(context, 'اختر حالة.', 'Choose a condition.', 'Choisissez un état.')
                  : null,
              onChanged: (value) => setState(() => _condition = value),
            ),
            const SizedBox(height: 10),
            TextFormField(
              controller: _note,
              maxLength: 1000,
              maxLines: 3,
              decoration: InputDecoration(labelText: _fleetText(context, 'ملاحظة', 'Note', 'Note')),
              validator: (value) => value == null || value.trim().isEmpty
                  ? _fleetText(context, 'مطلوب', 'Required', 'Obligatoire')
                  : null,
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(_fleetText(context, 'إلغاء', 'Cancel', 'Annuler'))),
      FilledButton(onPressed: _save, child: Text(_fleetText(context, 'تأكيد الإرجاع', 'Confirm return', 'Confirmer le retour'))),
    ],
  );
}

class _FleetServiceFormDialog extends StatefulWidget {
  const _FleetServiceFormDialog({required this.records});
  final List<Map<String, dynamic>> records;

  @override
  State<_FleetServiceFormDialog> createState() => _FleetServiceFormDialogState();
}

class _FleetServiceFormDialogState extends State<_FleetServiceFormDialog> {
  final _form = GlobalKey<FormState>();
  final _scheduledOn = TextEditingController();
  final _completedOn = TextEditingController();
  final _dueOn = TextEditingController();
  final _vendor = TextEditingController();
  final _reference = TextEditingController();
  final _odometer = TextEditingController();
  final _cost = TextEditingController();
  final _currency = TextEditingController();
  final _note = TextEditingController();
  String? _type;
  String? _status;
  String? _correctsRecordId;

  @override
  void dispose() {
    for (final controller in [
      _scheduledOn,
      _completedOn,
      _dueOn,
      _vendor,
      _reference,
      _odometer,
      _cost,
      _currency,
      _note,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  String? _date(String? value, {bool required = false}) {
    if (value == null || value.trim().isEmpty) {
      return required ? _fleetText(context, 'مطلوب', 'Required', 'Obligatoire') : null;
    }
    final trimmed = value.trim();
    return !_fleetDateIsValid(trimmed)
        ? _fleetText(context, 'استخدم YYYY-MM-DD.', 'Use YYYY-MM-DD.', 'Utilisez AAAA-MM-JJ.')
        : null;
  }

  String? _decimal(String? value, {bool required = false}) {
    final trimmed = value?.trim() ?? '';
    if (trimmed.isEmpty) {
      return required ? _fleetText(context, 'مطلوب', 'Required', 'Obligatoire') : null;
    }
    return RegExp(r'^\d+(?:\.\d+)?$').hasMatch(trimmed)
        ? null
        : _fleetText(context, 'أدخل مبلغاً عشرياً موجباً.', 'Enter a non-negative decimal amount.', 'Entrez un montant décimal positif.');
  }

  String? _currencyCode(String? value, {bool required = false}) {
    final trimmed = value?.trim() ?? '';
    if (trimmed.isEmpty) {
      return required ? _fleetText(context, 'مطلوب', 'Required', 'Obligatoire') : null;
    }
    return RegExp(r'^[A-Za-z]{3}$').hasMatch(trimmed)
        ? null
        : _fleetText(context, 'استخدم رمز عملة من ثلاثة أحرف.', 'Use a three-letter currency code.', 'Utilisez un code de devise de trois lettres.');
  }

  void _save() {
    if (!_form.currentState!.validate()) return;
    String? nullable(TextEditingController controller) =>
        controller.text.trim().isEmpty ? null : controller.text.trim();
    final cost = nullable(_cost);
    final currency = nullable(_currency)?.toUpperCase();
    Navigator.pop(context, <String, Object?>{
      'service_type': _type!,
      'status': _status!,
      'scheduled_on': _scheduledOn.text.trim(),
      'completed_on': nullable(_completedOn),
      'due_on': nullable(_dueOn),
      'vendor': nullable(_vendor),
      'reference': nullable(_reference),
      'odometer_km': int.parse(_odometer.text.trim()),
      'cost': cost,
      'currency': cost == null ? null : currency,
      'note': nullable(_note),
      'attachment_refs': const <String>[],
      'corrects_record_id': _correctsRecordId,
    });
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(_fleetText(context, 'إضافة سجل خدمة', 'Add service record', 'Ajouter un dossier d’entretien')),
    content: SizedBox(
      width: 560,
      child: Form(
        key: _form,
        child: SingleChildScrollView(
          child: Column(
            children: [
              DropdownButtonFormField<String>(
                key: const ValueKey('fleet-service-type'),
                initialValue: _type,
                decoration: InputDecoration(labelText: _fleetText(context, 'نوع الخدمة', 'Service type', 'Type d’entretien')),
                items: [
                  DropdownMenuItem(value: 'maintenance', child: Text(_fleetText(context, 'صيانة', 'Maintenance', 'Entretien'))),
                  DropdownMenuItem(value: 'repair', child: Text(_fleetText(context, 'إصلاح', 'Repair', 'Réparation'))),
                  DropdownMenuItem(value: 'inspection', child: Text(_fleetText(context, 'فحص', 'Inspection', 'Inspection'))),
                ],
                validator: (value) => value == null
                    ? _fleetText(context, 'اختر نوع الخدمة.', 'Choose a service type.', 'Choisissez un type de service.')
                    : null,
                onChanged: (value) => setState(() => _type = value),
              ),
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Text(
                    _fleetText(
                      context,
                      'تُسجّل مشتريات الوقود ضمن مصروفات المركبة.',
                      'Record fuel purchases as vehicle expenses.',
                      'Enregistrez le carburant dans les dépenses du véhicule.',
                    ),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                key: const ValueKey('fleet-service-status'),
                initialValue: _status,
                decoration: InputDecoration(labelText: _fleetText(context, 'الحالة (مطلوبة)', 'Status (required)', 'Statut (obligatoire)')),
                items: [
                  DropdownMenuItem(value: 'scheduled', child: Text(_fleetText(context, 'مجدولة', 'Scheduled', 'Planifié'))),
                  DropdownMenuItem(value: 'completed', child: Text(_fleetText(context, 'مكتملة', 'Completed', 'Terminé'))),
                  DropdownMenuItem(value: 'cancelled', child: Text(_fleetText(context, 'ملغاة', 'Cancelled', 'Annulé'))),
                ],
                validator: (value) => value == null
                    ? _fleetText(context, 'اختر حالة.', 'Choose a status.', 'Choisissez un statut.')
                    : null,
                onChanged: (value) => setState(() => _status = value),
              ),
              _dateInput(_scheduledOn, _fleetText(context, 'موعد الخدمة · YYYY-MM-DD', 'Scheduled on · YYYY-MM-DD', 'Planifié le · AAAA-MM-JJ'), (value) => _date(value, required: true), key: const ValueKey('fleet-service-date')),
              _dateInput(_completedOn, _fleetText(context, 'تاريخ الإكمال (اختياري)', 'Completed on (optional)', 'Terminé le (facultatif)'), _date),
              _dateInput(_dueOn, _fleetText(context, 'تاريخ الاستحقاق (اختياري)', 'Due on (optional)', 'Échéance (facultatif)'), _date),
              _input(_vendor, _fleetText(context, 'المورّد (اختياري)', 'Vendor (optional)', 'Fournisseur (facultatif)')),
              _input(_reference, _fleetText(context, 'المرجع (اختياري)', 'Reference (optional)', 'Référence (facultatif)')),
              _input(
                _odometer,
                _fleetText(context, 'قراءة العداد (كم)', 'Odometer (km)', 'Compteur (km)'),
                key: const ValueKey('fleet-service-odometer'),
                keyboardType: TextInputType.number,
                validator: (value) {
                  final number = int.tryParse(value?.trim() ?? '');
                  return number == null || number < 0
                      ? _fleetText(context, 'أدخل عدداً صحيحاً موجباً.', 'Enter a non-negative whole number.', 'Entrez un nombre entier positif.')
                      : null;
                },
              ),
              _input(_cost, _fleetText(context, 'التكلفة (اختياري)', 'Cost (optional)', 'Coût (facultatif)'), validator: (value) => _decimal(value)),
              _input(_currency, _fleetText(context, 'العملة إذا أُدخلت تكلفة', 'Currency if cost is entered', 'Devise si un coût est saisi'), validator: (value) => _currencyCode(value, required: _cost.text.trim().isNotEmpty), textDirection: TextDirection.ltr),
              DropdownButtonFormField<String>(
                initialValue: _correctsRecordId ?? '',
                decoration: InputDecoration(
                  labelText: _fleetText(
                    context,
                    'تصحيح سجل سابق (اختياري)',
                    'Corrects prior record (optional)',
                    'Corrige un dossier antérieur (facultatif)',
                  ),
                ),
                items: [
                  DropdownMenuItem(
                    value: '',
                    child: Text(_fleetText(context, 'لا يوجد', 'None', 'Aucun')),
                  ),
                  for (final record in widget.records)
                    DropdownMenuItem(
                      value: record['id'] as String,
                      child: Text(
                        '${_fleetServiceType(context, record['service_type'] as String)} · ${record['scheduled_on']}',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (value) => setState(
                  () => _correctsRecordId =
                      value == null || value.isEmpty ? null : value,
                ),
              ),
              _input(_note, _fleetText(context, 'ملاحظة (اختياري)', 'Note (optional)', 'Note (facultatif)'), maxLines: 3),
            ],
          ),
        ),
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(_fleetText(context, 'إلغاء', 'Cancel', 'Annuler'))),
      FilledButton(onPressed: _save, child: Text(_fleetText(context, 'حفظ', 'Save', 'Enregistrer'))),
    ],
  );

  Widget _dateInput(
    TextEditingController controller,
    String label,
    String? Function(String?) validator, {
    Key? key,
  }) => _input(
    controller,
    label,
    validator: validator,
    textDirection: TextDirection.ltr,
    key: key,
  );

  Widget _input(
    TextEditingController controller,
    String label, {
    String? Function(String?)? validator,
    TextInputType? keyboardType,
    TextDirection? textDirection,
    Key? key,
    int maxLines = 1,
  }) => Padding(
    padding: const EdgeInsets.only(top: 10),
    child: TextFormField(
      key: key,
      controller: controller,
      validator: validator,
      keyboardType: keyboardType,
      textDirection: textDirection,
      maxLines: maxLines,
      decoration: InputDecoration(labelText: label),
    ),
  );
}

class _FleetExpenseFormDialog extends StatefulWidget {
  const _FleetExpenseFormDialog({required this.records});
  final List<Map<String, dynamic>> records;

  @override
  State<_FleetExpenseFormDialog> createState() => _FleetExpenseFormDialogState();
}

class _FleetExpenseFormDialogState extends State<_FleetExpenseFormDialog> {
  final _form = GlobalKey<FormState>();
  final _occurredOn = TextEditingController();
  final _vendor = TextEditingController();
  final _reference = TextEditingController();
  final _odometer = TextEditingController();
  final _amount = TextEditingController();
  final _currency = TextEditingController();
  final _note = TextEditingController();
  String? _type;
  String? _correctsRecordId;

  @override
  void dispose() {
    for (final controller in [
      _occurredOn,
      _vendor,
      _reference,
      _odometer,
      _amount,
      _currency,
      _note,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  String? _date(String? value) {
    final trimmed = value?.trim() ?? '';
    return !_fleetDateIsValid(trimmed)
        ? _fleetText(context, 'استخدم YYYY-MM-DD.', 'Use YYYY-MM-DD.', 'Utilisez AAAA-MM-JJ.')
        : null;
  }

  String? _amountValue(String? value) {
    final trimmed = value?.trim() ?? '';
    return RegExp(r'^\d+(?:\.\d+)?$').hasMatch(trimmed)
        ? null
        : _fleetText(context, 'أدخل مبلغاً عشرياً موجباً.', 'Enter a non-negative decimal amount.', 'Entrez un montant décimal positif.');
  }

  String? _currencyValue(String? value) =>
      RegExp(r'^[A-Za-z]{3}$').hasMatch(value?.trim() ?? '')
          ? null
          : _fleetText(context, 'استخدم رمز عملة من ثلاثة أحرف.', 'Use a three-letter currency code.', 'Utilisez un code de devise de trois lettres.');

  void _save() {
    if (!_form.currentState!.validate()) return;
    String? nullable(TextEditingController controller) =>
        controller.text.trim().isEmpty ? null : controller.text.trim();
    Navigator.pop(context, <String, Object?>{
      'expense_type': _type!,
      'occurred_on': _occurredOn.text.trim(),
      'vendor': nullable(_vendor),
      'reference': nullable(_reference),
      'odometer_km': _odometer.text.trim().isEmpty
          ? null
          : int.parse(_odometer.text.trim()),
      'amount': _amount.text.trim(),
      'currency': _currency.text.trim().toUpperCase(),
      'note': nullable(_note),
      'attachment_refs': const <String>[],
      'corrects_record_id': _correctsRecordId,
    });
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(_fleetText(context, 'إضافة مصروف مركبة', 'Add vehicle expense', 'Ajouter une dépense du véhicule')),
    content: SizedBox(
      width: 560,
      child: Form(
        key: _form,
        child: SingleChildScrollView(
          child: Column(
            children: [
              DropdownButtonFormField<String>(
                key: const ValueKey('fleet-expense-type'),
                initialValue: _type,
                decoration: InputDecoration(labelText: _fleetText(context, 'نوع المصروف', 'Expense type', 'Type de dépense')),
                items: [
                  DropdownMenuItem(value: 'fuel', child: Text(_fleetText(context, 'وقود', 'Fuel', 'Carburant'))),
                  DropdownMenuItem(value: 'expense', child: Text(_fleetText(context, 'مصروف آخر', 'Other expense', 'Autre dépense'))),
                ],
                validator: (value) => value == null
                    ? _fleetText(context, 'اختر نوع المصروف.', 'Choose an expense type.', 'Choisissez un type de dépense.')
                    : null,
                onChanged: (value) => setState(() => _type = value),
              ),
              _input(_occurredOn, _fleetText(context, 'تاريخ المصروف · YYYY-MM-DD', 'Occurred on · YYYY-MM-DD', 'Date · AAAA-MM-JJ'), validator: _date, textDirection: TextDirection.ltr, key: const ValueKey('fleet-expense-date')),
              _input(_amount, _fleetText(context, 'المبلغ', 'Amount', 'Montant'), validator: _amountValue, keyboardType: const TextInputType.numberWithOptions(decimal: true), textDirection: TextDirection.ltr, key: const ValueKey('fleet-expense-amount')),
              _input(_currency, _fleetText(context, 'رمز العملة', 'Currency code', 'Code de devise'), validator: _currencyValue, textDirection: TextDirection.ltr, key: const ValueKey('fleet-expense-currency')),
              _input(_vendor, _fleetText(context, 'المورّد (اختياري)', 'Vendor (optional)', 'Fournisseur (facultatif)')),
              _input(_reference, _fleetText(context, 'المرجع (اختياري)', 'Reference (optional)', 'Référence (facultatif)')),
              _input(
                _odometer,
                _fleetText(context, 'قراءة العداد (كم، اختياري)', 'Odometer (km, optional)', 'Compteur (km, facultatif)'),
                keyboardType: TextInputType.number,
                textDirection: TextDirection.ltr,
                validator: (value) {
                  if (value == null || value.trim().isEmpty) return null;
                  final number = int.tryParse(value.trim());
                  return number == null || number < 0
                      ? _fleetText(context, 'أدخل عدداً صحيحاً موجباً.', 'Enter a non-negative whole number.', 'Entrez un nombre entier positif.')
                      : null;
                },
              ),
              DropdownButtonFormField<String>(
                initialValue: _correctsRecordId ?? '',
                decoration: InputDecoration(
                  labelText: _fleetText(
                    context,
                    'تصحيح سجل سابق (اختياري)',
                    'Corrects prior record (optional)',
                    'Corrige un dossier antérieur (facultatif)',
                  ),
                ),
                items: [
                  DropdownMenuItem(
                    value: '',
                    child: Text(_fleetText(context, 'لا يوجد', 'None', 'Aucun')),
                  ),
                  for (final record in widget.records)
                    DropdownMenuItem(
                      value: record['id'] as String,
                      child: Text(
                        '${_fleetExpenseType(context, record['expense_type'] as String)} · ${record['occurred_on']}',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (value) => setState(
                  () => _correctsRecordId =
                      value == null || value.isEmpty ? null : value,
                ),
              ),
              _input(_note, _fleetText(context, 'ملاحظة (اختياري)', 'Note (optional)', 'Note (facultatif)'), maxLines: 3),
              const SizedBox(height: 8),
              Text(
                _fleetText(context, 'هذا سجل تكلفة للأسطول، وليس مطالبة أو تسوية أو دفعة.', 'This is a fleet cost record, not a claim, settlement, or payment.', 'Il s’agit d’un coût de flotte, pas d’une demande, d’un règlement ou d’un paiement.'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(_fleetText(context, 'إلغاء', 'Cancel', 'Annuler'))),
      FilledButton(onPressed: _save, child: Text(_fleetText(context, 'حفظ', 'Save', 'Enregistrer'))),
    ],
  );

  Widget _input(
    TextEditingController controller,
    String label, {
    String? Function(String?)? validator,
    TextInputType? keyboardType,
    TextDirection? textDirection,
    Key? key,
    int maxLines = 1,
  }) => Padding(
    padding: const EdgeInsets.only(top: 10),
    child: TextFormField(
      key: key,
      controller: controller,
      validator: validator,
      keyboardType: keyboardType,
      textDirection: textDirection,
      maxLines: maxLines,
      decoration: InputDecoration(labelText: label),
    ),
  );
}
