import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/providers.dart';
import '../data/branch_record.dart';
import '../data/host_client.dart';
import '../data/staffing_plan_client.dart';

String _staffingText(BuildContext context, String ar, String en, String fr) =>
    switch (Localizations.localeOf(context).languageCode) {
      'ar' => ar,
      'fr' => fr,
      _ => en,
    };

String _staffingStatus(BuildContext context, String status) => switch (status) {
  'draft' => _staffingText(context, 'مسودة', 'Draft', 'Brouillon'),
  'archived' => _staffingText(context, 'مؤرشفة', 'Archived', 'Archivée'),
  _ => _staffingText(context, 'حالة غير معروفة', 'Unknown status', 'État inconnu'),
};

String _staffingError(BuildContext context, Object error) => switch (error) {
  HostError(reason: ApiFailure.unauthorized) => _staffingText(
    context, 'انتهت الجلسة. سجّل الدخول مجدداً.',
    'Your session ended. Sign in again.',
    'Votre session a expiré. Reconnectez-vous.',
  ),
  HostError(reason: ApiFailure.forbidden) => _staffingText(
    context, 'لا تملك صلاحية الوصول إلى خطط التوظيف.',
    'You do not have access to staffing plans.',
    'Vous n’avez pas accès aux plans de recrutement.',
  ),
  HostError(reason: ApiFailure.conflict) => _staffingText(
    context, 'تغيّرت الخطة أو حالتها. حدّث البيانات ثم أعد المحاولة.',
    'The plan or its status changed. Refresh and retry.',
    'Le plan ou son état a changé. Actualisez et réessayez.',
  ),
  _ => _staffingText(
    context, 'تعذّر تحميل الخطة أو حفظ التغيير.',
    'The plan could not be loaded or the change could not be saved.',
    'Impossible de charger le plan ou d’enregistrer la modification.',
  ),
};

bool _isIsoDate(String value) {
  if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) return false;
  final parsed = DateTime.tryParse(value);
  return parsed != null && parsed.toIso8601String().substring(0, 10) == value;
}

bool _isNonNegativeDecimal(String value) =>
    RegExp(r'^(?:0|[1-9][0-9]{0,15})(?:\.[0-9]{1,4})?$').hasMatch(value);

class StaffingPlanPage extends ConsumerStatefulWidget {
  const StaffingPlanPage({
    super.key,
    required this.company,
    required this.client,
    this.departmentNames = const {},
    this.jobTitleNames = const {},
  });

  final Company company;
  final StaffingPlanClient client;
  final Map<String, String> departmentNames;
  final Map<String, String> jobTitleNames;

  @override
  ConsumerState<StaffingPlanPage> createState() => _StaffingPlanPageState();
}

class _StaffingPlanPageState extends ConsumerState<StaffingPlanPage> {
  final _periodStartFilter = TextEditingController();
  final _periodEndFilter = TextEditingController();
  final _pendingOperations = <String, String>{};
  StaffingPlanListResult? _list;
  StaffingPlan? _detail;
  Object? _error;
  Object? _detailError;
  Object? _detailNotice;
  String? _selectedPlanId;
  String? _statusFilter;
  bool _loading = true;
  bool _hasMore = false;
  bool _detailLoading = false;
  bool _saving = false;
  bool _referenceLoading = true;
  Object? _referenceError;
  late Map<String, String> _departmentNames;
  late Map<String, String> _jobTitleNames;
  int _listGeneration = 0;
  int _detailGeneration = 0;
  int _offset = 0;
  static const _pageSize = 100;

  @override
  void initState() {
    super.initState();
    _departmentNames = Map.of(widget.departmentNames);
    _jobTitleNames = Map.of(widget.jobTitleNames);
    _loadPlans(reset: true);
    _loadReferenceNames();
  }

  @override
  void dispose() {
    _periodStartFilter.dispose();
    _periodEndFilter.dispose();
    super.dispose();
  }

  String? _token() => ref.read(sessionProvider);

  String _operationId(String key) =>
      _pendingOperations.putIfAbsent(key, newOperationId);

  void _clearOperation(String key) => _pendingOperations.remove(key);

  Future<void> _loadReferenceNames() async {
    final token = _token();
    if (token == null) {
      if (mounted) {
        setState(() {
          _referenceLoading = false;
          _referenceError = const HostError(ApiFailure.unauthorized);
        });
      }
      return;
    }
    try {
      final directory = await ref
          .read(hostProvider)
          .organizationUnits(token, widget.company.id);
      if (!mounted) return;
      setState(() {
        _departmentNames = {
          ...widget.departmentNames,
          for (final unit in directory.items)
            if (unit.kind.toLowerCase() == 'department' && !unit.archived)
              unit.id: unit.name(Localizations.localeOf(context).languageCode),
        };
        _referenceError = null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _referenceError = error);
    }
    try {
      final titles = await ref
          .read(hostProvider)
          .jobTitles(token, widget.company.id);
      if (!mounted) return;
      setState(() {
        _jobTitleNames = {
          ...widget.jobTitleNames,
          for (final title in titles.items)
            if (!title.archived)
              title.id: title.name(Localizations.localeOf(context).languageCode),
        };
      });
    } catch (_) {
      // A job title is optional; an unavailable title directory must not
      // prevent a department-scoped plan line from being created.
    } finally {
      if (mounted) setState(() => _referenceLoading = false);
    }
  }

  Future<void> _loadPlans({bool reset = false}) async {
    final token = _token();
    if (token == null) {
      if (mounted) {
        setState(() => _error = const HostError(ApiFailure.unauthorized));
      }
      return;
    }
    final generation = ++_listGeneration;
    final offset = reset ? 0 : _offset;
    setState(() {
      _loading = true;
      _error = null;
      if (reset) {
        _offset = 0;
        _list = null;
        _hasMore = false;
      }
    });
    try {
      final result = await widget.client.listPlans(
        token: token,
        companyId: widget.company.id,
        periodStart: _periodStartFilter.text.trim().isEmpty
            ? null
            : _periodStartFilter.text.trim(),
        periodEnd: _periodEndFilter.text.trim().isEmpty
            ? null
            : _periodEndFilter.text.trim(),
        status: _statusFilter,
        limit: _pageSize,
        offset: offset,
      );
      if (!mounted || generation != _listGeneration) return;
      setState(() {
        _list = reset || _list == null
            ? result
            : StaffingPlanListResult(
                plans: [..._list!.plans, ...result.plans],
                canCreate: result.canCreate,
                limit: result.limit,
                offset: result.offset,
              );
        _offset = offset + result.plans.length;
        _hasMore = result.plans.length == result.limit;
        _loading = false;
      });
      if (_selectedPlanId != null &&
          result.plans.any((plan) => plan.id == _selectedPlanId)) {
        await _loadDetail(_selectedPlanId!);
      }
    } catch (error) {
      if (!mounted || generation != _listGeneration) return;
      setState(() {
        _error = error;
        _loading = false;
      });
    }
  }

  Future<void> _loadDetail(String planId) async {
    final token = _token();
    if (token == null) return;
    final generation = ++_detailGeneration;
    setState(() {
      _detailLoading = true;
      _detailError = null;
    });
    try {
      final result = await widget.client.getPlan(
        token: token,
        companyId: widget.company.id,
        planId: planId,
      );
      if (!mounted || generation != _detailGeneration) return;
      setState(() {
        _detail = result.plan;
        _detailLoading = false;
      });
    } catch (error) {
      if (!mounted || generation != _detailGeneration) return;
      setState(() {
        _detail = null;
        _detailError = error;
        _detailLoading = false;
      });
    }
  }

  Future<void> _select(StaffingPlan plan) async {
    setState(() {
      _selectedPlanId = plan.id;
      _detail = null;
      _detailError = null;
      _detailNotice = null;
    });
    await _loadDetail(plan.id);
  }

  Future<({String start, String end})?> _periodDialog({
    String? start,
    String? end,
  }) async {
    final form = GlobalKey<FormState>();
    final startController = TextEditingController(text: start ?? '');
    final endController = TextEditingController(text: end ?? '');
    try {
      return await showDialog<({String start, String end})>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(_staffingText(
            dialogContext,
            start == null ? 'خطة توظيف جديدة' : 'تعديل الفترة',
            start == null ? 'New staffing plan' : 'Edit plan period',
            start == null ? 'Nouveau plan de recrutement' : 'Modifier la période',
          )),
          content: Form(
            key: form,
            child: SizedBox(
              width: 420,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextFormField(
                    controller: startController,
                    keyboardType: TextInputType.datetime,
                    decoration: InputDecoration(
                      labelText: _staffingText(
                        dialogContext, 'من تاريخ', 'Period start', 'Début de période',
                      ),
                      hintText: 'YYYY-MM-DD',
                    ),
                    validator: (value) {
                      if (_isIsoDate(value?.trim() ?? '')) return null;
                      return _staffingText(
                        dialogContext,
                        'أدخل تاريخاً صحيحاً بصيغة YYYY-MM-DD.',
                        'Enter a valid YYYY-MM-DD date.',
                        'Saisissez une date valide au format AAAA-MM-JJ.',
                      );
                    },
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: endController,
                    keyboardType: TextInputType.datetime,
                    decoration: InputDecoration(
                      labelText: _staffingText(
                        dialogContext, 'إلى تاريخ', 'Period end', 'Fin de période',
                      ),
                      hintText: 'YYYY-MM-DD',
                    ),
                    validator: (value) {
                      final end = value?.trim() ?? '';
                      if (!_isIsoDate(end)) {
                        return _staffingText(
                          dialogContext,
                          'أدخل تاريخاً صحيحاً بصيغة YYYY-MM-DD.',
                          'Enter a valid YYYY-MM-DD date.',
                          'Saisissez une date valide au format AAAA-MM-JJ.',
                        );
                      }
                      final periodStart = startController.text.trim();
                      if (_isIsoDate(periodStart) &&
                          end.compareTo(periodStart) < 0) {
                        return _staffingText(
                          dialogContext,
                          'يجب أن يكون تاريخ الانتهاء في يوم البداية أو بعده.',
                          'The end date must be on or after the start date.',
                          'La date de fin doit être égale ou postérieure à la date de début.',
                        );
                      }
                      return null;
                    },
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(_staffingText(dialogContext, 'إلغاء', 'Cancel', 'Annuler')),
            ),
            FilledButton(
              onPressed: () {
                if (form.currentState?.validate() != true) return;
                Navigator.pop(
                  dialogContext,
                  (
                    start: startController.text.trim(),
                    end: endController.text.trim(),
                  ),
                );
              },
              child: Text(_staffingText(dialogContext, 'حفظ', 'Save', 'Enregistrer')),
            ),
          ],
        ),
      );
    } finally {
      startController.dispose();
      endController.dispose();
    }
  }

  Future<StaffingPlanLineInput?> _lineDialog({StaffingPlanLine? line}) async {
    final form = GlobalKey<FormState>();
    final headcount = TextEditingController(
      text: line?.plannedHeadcount.toString() ?? '0',
    );
    final amount = TextEditingController(text: line?.budgetAmount ?? '0');
    final note = TextEditingController(text: line?.needNote ?? '');
    String? departmentId = line?.departmentId;
    String? jobTitleId = line?.jobTitleId;
    var currency = line?.budgetCurrency ?? 'USD';
    try {
      return await showDialog<StaffingPlanLineInput>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            title: Text(_staffingText(
              context,
              line == null ? 'سطر تخطيط جديد' : 'تعديل سطر التخطيط',
              line == null ? 'New planning line' : 'Edit planning line',
              line == null ? 'Nouvelle ligne de planification' : 'Modifier la ligne',
            )),
            content: Form(
              key: form,
              child: SizedBox(
                width: 460,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (line == null)
                        DropdownButtonFormField<String>(
                          initialValue: departmentId,
                          decoration: InputDecoration(
                            labelText: _staffingText(
                              context, 'القسم', 'Department', 'Département',
                            ),
                          ),
                          items: [
                            for (final option in _departmentNames.entries)
                              DropdownMenuItem(
                                value: option.key,
                                child: Text(option.value),
                              ),
                          ],
                          onChanged: (value) =>
                              setDialogState(() => departmentId = value),
                          validator: (value) => value == null
                              ? _staffingText(
                                  context, 'اختر قسماً.', 'Select a department.',
                                  'Sélectionnez un département.',
                                )
                              : null,
                        )
                      else
                        InputDecorator(
                          decoration: InputDecoration(
                            labelText: _staffingText(
                              context, 'القسم', 'Department', 'Département',
                            ),
                          ),
                          child: Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: Text(
                              _departmentNames[line.departmentId] ??
                                  _staffingText(
                                    context,
                                    'القسم المحدد في هذا السطر',
                                    'Department on this line',
                                    'Département de cette ligne',
                                  ),
                            ),
                          ),
                        ),
                      const SizedBox(height: 10),
                      DropdownButtonFormField<String?>(
                        initialValue: jobTitleId,
                        decoration: InputDecoration(
                          labelText: _staffingText(
                            context, 'المسمى الوظيفي (اختياري)',
                            'Job title (optional)', 'Poste (facultatif)',
                          ),
                        ),
                        items: [
                          DropdownMenuItem<String?>(
                            value: null,
                            child: Text(_staffingText(
                              context, 'دون مسمى', 'No job title', 'Sans poste',
                            )),
                          ),
                          if (line?.jobTitleId != null &&
                              !_jobTitleNames.containsKey(line!.jobTitleId))
                            DropdownMenuItem<String?>(
                              value: line.jobTitleId,
                              child: Text(_staffingText(
                                context,
                                'المسمى المحدد في هذا السطر',
                                'Job title on this line',
                                'Poste de cette ligne',
                              )),
                            ),
                          for (final option in _jobTitleNames.entries)
                            DropdownMenuItem<String?>(
                              value: option.key,
                              child: Text(option.value),
                            ),
                        ],
                        onChanged: (value) =>
                            setDialogState(() => jobTitleId = value),
                      ),
                      const SizedBox(height: 10),
                      TextFormField(
                        controller: headcount,
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(
                          labelText: _staffingText(
                            context,
                            'المقاعد الإضافية المخططة',
                            'Additional planned seats',
                            'Places supplémentaires prévues',
                          ),
                        ),
                        validator: (value) {
                          final parsed = int.tryParse(value?.trim() ?? '');
                          if (parsed == null || parsed < 0) {
                            return _staffingText(
                              context, 'أدخل عدداً صحيحاً غير سالب.',
                              'Enter a non-negative whole number.',
                              'Saisissez un entier positif ou nul.',
                            );
                          }
                          if (parsed > 2147483647) {
                            return _staffingText(
                              context,
                              'يجب ألا يتجاوز العدد 2,147,483,647.',
                              'Headcount must not exceed 2,147,483,647.',
                              'L’effectif ne doit pas dépasser 2 147 483 647.',
                            );
                          }
                          return null;
                        },
                      ),
                      const SizedBox(height: 10),
                      TextFormField(
                        controller: amount,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: InputDecoration(
                          labelText: _staffingText(
                            context, 'المبلغ المخطط', 'Planning amount',
                            'Montant prévisionnel',
                          ),
                          helperText: _staffingText(
                            context,
                            'قيمة إدخال فقط؛ لا يجري تحويل العملات أو جمعها.',
                            'Planning input only; currencies are not converted or combined.',
                            'Saisie prévisionnelle uniquement ; les devises ne sont ni converties ni additionnées.',
                          ),
                        ),
                        validator: (value) =>
                            _isNonNegativeDecimal(value?.trim() ?? '')
                                ? null
                                : _staffingText(
                                    context, 'أدخل مبلغاً عشرياً غير سالب.',
                                    'Enter a non-negative decimal amount.',
                                    'Saisissez un montant décimal positif ou nul.',
                                  ),
                      ),
                      const SizedBox(height: 10),
                      DropdownButtonFormField<String>(
                        initialValue: currency,
                        decoration: InputDecoration(
                          labelText: _staffingText(
                            context, 'العملة', 'Currency', 'Devise',
                          ),
                        ),
                        items: const [
                          DropdownMenuItem(value: 'USD', child: Text('USD')),
                          DropdownMenuItem(value: 'LBP', child: Text('LBP')),
                        ],
                        onChanged: (value) {
                          if (value != null) {
                            setDialogState(() => currency = value);
                          }
                        },
                      ),
                      const SizedBox(height: 10),
                      TextFormField(
                        controller: note,
                        maxLines: 3,
                        validator: (value) {
                          final count = (value ?? '').trim().runes.length;
                          return count <= 1000
                              ? null
                              : _staffingText(
                                  context,
                                  'يجب ألا تتجاوز الملاحظة 1000 محرف.',
                                  'The note must contain at most 1,000 characters.',
                                  'La note doit contenir au plus 1 000 caractères.',
                                );
                        },
                        decoration: InputDecoration(
                          labelText: _staffingText(
                            context, 'ملاحظة الاحتياج (اختياري)', 'Need note (optional)',
                            'Note sur le besoin (facultatif)',
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: Text(_staffingText(context, 'إلغاء', 'Cancel', 'Annuler')),
              ),
              FilledButton(
                onPressed: () {
                  if (form.currentState?.validate() != true) return;
                  Navigator.pop(
                    dialogContext,
                    StaffingPlanLineInput(
                      departmentId: line?.departmentId ?? departmentId!,
                      jobTitleId: jobTitleId,
                      plannedHeadcount: int.parse(headcount.text.trim()),
                      budgetAmount: amount.text.trim(),
                      budgetCurrency: currency,
                      needNote: note.text.trim().isEmpty
                          ? null
                          : note.text.trim(),
                    ),
                  );
                },
                child: Text(_staffingText(context, 'حفظ', 'Save', 'Enregistrer')),
              ),
            ],
          ),
        ),
      );
    } finally {
      headcount.dispose();
      amount.dispose();
      note.dispose();
    }
  }

  Future<void> _createPlan() async {
    final period = await _periodDialog();
    final token = _token();
    if (period == null || token == null) return;
    final key = 'create:' + period.start + ':' + period.end;
    setState(() => _saving = true);
    try {
      final result = await widget.client.createPlan(
        token: token,
        companyId: widget.company.id,
        operationId: _operationId(key),
        periodStart: period.start,
        periodEnd: period.end,
      );
      _clearOperation(key);
      if (!mounted) return;
      setState(() {
        _selectedPlanId = result.plan.id;
        _detail = result.plan;
        _error = null;
      });
      await _loadPlans(reset: true);
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _editPlan(StaffingPlan plan) async {
    final period = await _periodDialog(
      start: plan.periodStart,
      end: plan.periodEnd,
    );
    final token = _token();
    if (period == null || token == null) return;
    final key = 'update:' + plan.id + ':' + plan.version.toString() +
        ':' + period.start + ':' + period.end;
    setState(() => _saving = true);
    try {
      final result = await widget.client.updatePlan(
        token: token,
        companyId: widget.company.id,
        planId: plan.id,
        expectedVersion: plan.version,
        operationId: _operationId(key),
        periodStart: period.start,
        periodEnd: period.end,
      );
      _clearOperation(key);
      if (!mounted) return;
      setState(() {
        _detail = result.plan;
        _error = null;
      });
      await _loadPlans(reset: true);
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = error);
      if (error is HostError && error.reason == ApiFailure.conflict) {
        await _loadDetail(plan.id);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _saveLine(StaffingPlan plan, {StaffingPlanLine? line}) async {
    final input = await _lineDialog(line: line);
    final token = _token();
    if (input == null || token == null) return;
    final bodyKey = jsonEncode([
      input.departmentId, input.jobTitleId, input.plannedHeadcount,
      input.budgetAmount, input.budgetCurrency, input.needNote,
    ]);
    final key = 'line:' + plan.id + ':' + (line?.id ?? 'new') + ':' +
        plan.version.toString() + ':' + bodyKey;
    setState(() => _saving = true);
    try {
      final result = line == null
          ? await widget.client.createLine(
              token: token,
              companyId: widget.company.id,
              planId: plan.id,
              expectedPlanVersion: plan.version,
              operationId: _operationId(key),
              input: input,
            )
          : await widget.client.updateLine(
              token: token,
              companyId: widget.company.id,
              planId: plan.id,
              lineId: line.id,
              expectedPlanVersion: plan.version,
              operationId: _operationId(key),
              input: input,
            );
      _clearOperation(key);
      if (!mounted) return;
      setState(() {
        _detail = result.plan;
        _detailError = null;
        _detailNotice = null;
      });
      await _loadPlans(reset: true);
    } catch (error) {
      if (!mounted) return;
      if (error is HostError && error.reason == ApiFailure.conflict) {
        setState(() {
          _detailNotice = error;
          _detailError = null;
        });
        await _loadDetail(plan.id);
      } else {
        setState(() => _detailError = error);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _archive(StaffingPlan plan) async {
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(_staffingText(
          context, 'أرشفة الخطة', 'Archive plan', 'Archiver le plan',
        )),
        content: Text(_staffingText(
          context,
          'ستصبح الخطة للقراءة فقط. لا يمكن التراجع عن الأرشفة.',
          'The plan will become read-only. Archiving cannot be undone.',
          'Le plan deviendra en lecture seule. L’archivage est irréversible.',
        )),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(_staffingText(context, 'إلغاء', 'Cancel', 'Annuler')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(_staffingText(context, 'أرشفة', 'Archive', 'Archiver')),
          ),
        ],
      ),
    );
    final token = _token();
    if (accepted != true || token == null) return;
    final key = 'archive:' + plan.id + ':' + plan.version.toString();
    setState(() => _saving = true);
    try {
      final result = await widget.client.archivePlan(
        token: token,
        companyId: widget.company.id,
        planId: plan.id,
        expectedVersion: plan.version,
        operationId: _operationId(key),
      );
      _clearOperation(key);
      if (!mounted) return;
      setState(() {
        _detail = result.plan;
        _error = null;
      });
      await _loadPlans(reset: true);
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = error);
      if (error is HostError && error.reason == ApiFailure.conflict) {
        await _loadDetail(plan.id);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _budgetTotals(List<StaffingPlanBudgetTotal> totals) {
    if (totals.isEmpty) {
      return Text(_staffingText(
        context, 'لا يوجد مبلغ مخطط', 'No planning amount',
        'Aucun montant prévisionnel',
      ));
    }
    return Wrap(
      spacing: 8,
      runSpacing: 4,
      children: [
        for (final total in totals)
          Chip(label: Text(total.amount + ' ' + total.currency)),
      ],
    );
  }

  Widget _planCard(StaffingPlan plan) {
    final selected = _selectedPlanId == plan.id;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: _saving ? null : () => _select(plan),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 12,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    plan.periodStart + ' – ' + plan.periodEnd,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  Chip(label: Text(_staffingStatus(context, plan.status))),
                  if (selected)
                    Chip(label: Text(_staffingText(
                      context, 'محددة', 'Selected', 'Sélectionné',
                    ))),
                ],
              ),
              const SizedBox(height: 8),
              Text(_staffingText(
                context,
                'أسطر التخطيط: ' + plan.lineCount.toString() +
                    ' · المقاعد الإضافية المخططة: ' +
                    plan.plannedHeadcount.toString(),
                'Planning lines: ' + plan.lineCount.toString() +
                    ' · Additional planned seats: ' +
                    plan.plannedHeadcount.toString(),
                'Lignes de planification : ' + plan.lineCount.toString() +
                    ' · Places supplémentaires prévues : ' +
                    plan.plannedHeadcount.toString(),
              )),
              const SizedBox(height: 4),
              _budgetTotals(plan.budgetsByCurrency),
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: TextButton.icon(
                  onPressed: _saving ? null : () => _select(plan),
                  icon: const Icon(Icons.open_in_new),
                  label: Text(_staffingText(
                    context, 'عرض التفاصيل', 'View details', 'Voir les détails',
                  )),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _lineCard(StaffingPlan plan, StaffingPlanLine line) {
    final department = _departmentNames[line.departmentId] ??
        _staffingText(
          context,
          'بيانات القسم غير متاحة',
          'Department information unavailable',
          'Informations du département indisponibles',
        );
    final title = line.jobTitleId == null
        ? _staffingText(
            context, 'دون مسمى محدد', 'No job title specified',
            'Aucun poste précisé',
          )
        : _jobTitleNames[line.jobTitleId] ??
            _staffingText(
              context,
              'المسمى المحدد في هذا السطر',
              'Job title on this line',
              'Poste de cette ligne',
            );
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(department, style: Theme.of(context).textTheme.titleSmall),
            Text(title),
            const SizedBox(height: 6),
            Text(_staffingText(
              context,
              'المقاعد الإضافية المخططة: ' + line.plannedHeadcount.toString(),
              'Additional planned seats: ' + line.plannedHeadcount.toString(),
              'Places supplémentaires prévues : ' + line.plannedHeadcount.toString(),
            )),
            Text(line.budgetAmount + ' ' + line.budgetCurrency),
            if (line.needNote?.isNotEmpty == true) Text(line.needNote!),
            if (line.canManage && plan.isDraft)
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: TextButton.icon(
                  onPressed: _saving ? null : () => _saveLine(plan, line: line),
                  icon: const Icon(Icons.edit_outlined),
                  label: Text(_staffingText(
                    context, 'تعديل السطر', 'Edit line', 'Modifier la ligne',
                  )),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _detailPanel() {
    final plan = _detail;
    if (_selectedPlanId == null) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Text(_staffingText(
            context, 'اختر خطة لعرض تفاصيلها.',
            'Select a plan to view its details.',
            'Sélectionnez un plan pour afficher ses détails.',
          )),
        ),
      );
    }
    if (_detailLoading) {
      return const Card(
        child: Padding(
          padding: EdgeInsets.all(32),
          child: Center(child: CircularProgressIndicator()),
        ),
      );
    }
    if (_detailError != null || plan == null) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(_staffingError(
                context, _detailError ?? const HostError(ApiFailure.unavailable),
              )),
              const SizedBox(height: 8),
              TextButton.icon(
                onPressed: _saving
                    ? null
                    : () => _loadDetail(_selectedPlanId!),
                icon: const Icon(Icons.refresh),
                label: Text(_staffingText(
                  context, 'إعادة المحاولة', 'Retry', 'Réessayer',
                )),
              ),
            ],
          ),
        ),
      );
    }
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_detailNotice != null)
              MaterialBanner(
                content: Text(_staffingError(context, _detailNotice!)),
                actions: [
                  TextButton(
                    onPressed: () => setState(() => _detailNotice = null),
                    child: Text(_staffingText(
                      context, 'إخفاء', 'Dismiss', 'Fermer',
                    )),
                  ),
                ],
              ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  _staffingText(
                    context, 'تفاصيل الخطة', 'Plan details', 'Détails du plan',
                  ),
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                Chip(label: Text(_staffingStatus(context, plan.status))),
                if (plan.isDraft && plan.canEditPlan)
                  OutlinedButton.icon(
                    onPressed: _saving ? null : () => _editPlan(plan),
                    icon: const Icon(Icons.edit_calendar_outlined),
                    label: Text(_staffingText(
                      context, 'تعديل الفترة', 'Edit period',
                      'Modifier la période',
                    )),
                  ),
                if (plan.isDraft && plan.canArchive)
                  OutlinedButton.icon(
                    onPressed: _saving ? null : () => _archive(plan),
                    icon: const Icon(Icons.archive_outlined),
                    label: Text(_staffingText(
                      context, 'أرشفة', 'Archive', 'Archiver',
                    )),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Text(plan.periodStart + ' – ' + plan.periodEnd),
            Text(_staffingText(
              context,
              'المقاعد الإضافية المخططة: ' + plan.plannedHeadcount.toString(),
              'Additional planned seats: ' + plan.plannedHeadcount.toString(),
              'Places supplémentaires prévues : ' + plan.plannedHeadcount.toString(),
            )),
            _budgetTotals(plan.budgetsByCurrency),
            const Divider(height: 24),
            Row(
              children: [
                Expanded(
                  child: Text(
                    _staffingText(
                      context, 'أسطر التخطيط', 'Planning lines',
                      'Lignes de planification',
                    ),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                if (plan.isDraft &&
                    plan.canCreateLine &&
                    !_referenceLoading &&
                    _departmentNames.isNotEmpty)
                  FilledButton.icon(
                    onPressed: _saving ? null : () => _saveLine(plan),
                    icon: const Icon(Icons.add),
                    label: Text(_staffingText(
                      context, 'إضافة سطر', 'Add line', 'Ajouter une ligne',
                    )),
                  ),
              ],
            ),
            if (plan.isDraft &&
                plan.canCreateLine &&
                !_referenceLoading &&
                _departmentNames.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(
                  _staffingText(
                    context,
                    _referenceError == null
                        ? 'لا تتوفر قائمة الأقسام المصرح بها. لا يمكن إضافة سطر دون اختيار قسم من قائمة النطاق.'
                        : 'تعذر تحميل قائمة الأقسام المصرح بها. لا يمكن إدخال معرّفات الأقسام يدوياً.',
                    _referenceError == null
                        ? 'No authorized department list is available. A line cannot be added without selecting a department from the scoped list.'
                        : 'The authorized department list could not be loaded. Department IDs cannot be entered manually.',
                    _referenceError == null
                        ? 'Aucune liste de départements autorisés n’est disponible. Une ligne ne peut pas être ajoutée sans sélection dans la liste de périmètre.'
                        : 'Impossible de charger la liste des départements autorisés. Les identifiants ne peuvent pas être saisis manuellement.',
                  ),
                ),
              ),
            if (plan.isDraft && plan.canCreateLine && _referenceLoading)
              const Padding(
                padding: EdgeInsets.only(top: 10),
                child: LinearProgressIndicator(),
              ),
            if (plan.lines.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: Text(_staffingText(
                  context, 'لا توجد أسطر في هذه الخطة.',
                  'This plan has no lines.',
                  'Ce plan ne contient aucune ligne.',
                )),
              )
            else
              for (final line in plan.lines) _lineCard(plan, line),
            if (_saving) const LinearProgressIndicator(),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final result = _list;
    return Scaffold(
      body: LayoutBuilder(
        builder: (context, constraints) {
          final padding = constraints.maxWidth >= 960 ? 28.0 : 16.0;
          return CustomScrollView(
            slivers: [
              SliverPadding(
                padding: EdgeInsets.fromLTRB(padding, 24, padding, 12),
                sliver: SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(_staffingText(
                        context, 'مساحة العمل / تخطيط القوى العاملة',
                        'Workspace / Staffing plan',
                        'Espace de travail / Plan de recrutement',
                      )),
                      Text(
                        _staffingText(
                          context, 'خطط التوظيف', 'Staffing plans',
                          'Plans de recrutement',
                        ),
                        style: Theme.of(context).textTheme.headlineMedium
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      Text(_staffingText(
                        context,
                        'خطط عدد الوظائف والمبالغ التقديرية حسب الفترة والقسم. لا تتضمن هذه الشاشة بيانات أفراد.',
                        'Plan headcount and budget inputs by period and department. This page contains no individual employee data.',
                        'Planifiez les effectifs et les montants prévisionnels par période et département. Cette page ne contient aucune donnée individuelle.',
                      )),
                      const SizedBox(height: 16),
                      Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          SizedBox(
                            width: 170,
                            child: TextField(
                              controller: _periodStartFilter,
                              keyboardType: TextInputType.datetime,
                              decoration: InputDecoration(
                                labelText: _staffingText(
                                  context, 'من تاريخ', 'Period start',
                                  'Début de période',
                                ),
                                hintText: 'YYYY-MM-DD',
                              ),
                            ),
                          ),
                          SizedBox(
                            width: 170,
                            child: TextField(
                              controller: _periodEndFilter,
                              keyboardType: TextInputType.datetime,
                              decoration: InputDecoration(
                                labelText: _staffingText(
                                  context, 'إلى تاريخ', 'Period end',
                                  'Fin de période',
                                ),
                                hintText: 'YYYY-MM-DD',
                              ),
                            ),
                          ),
                          SizedBox(
                            width: 170,
                            child: DropdownButtonFormField<String?>(
                              initialValue: _statusFilter,
                              decoration: InputDecoration(
                                labelText: _staffingText(
                                  context, 'الحالة', 'Status', 'État',
                                ),
                              ),
                              items: [
                                DropdownMenuItem<String?>(
                                  value: null,
                                  child: Text(_staffingText(
                                    context, 'الكل', 'All', 'Tous',
                                  )),
                                ),
                                DropdownMenuItem<String?>(
                                  value: 'draft',
                                  child: Text(_staffingStatus(context, 'draft')),
                                ),
                                DropdownMenuItem<String?>(
                                  value: 'archived',
                                  child: Text(_staffingStatus(context, 'archived')),
                                ),
                              ],
                              onChanged: (value) =>
                                  setState(() => _statusFilter = value),
                            ),
                          ),
                          FilledButton.icon(
                            onPressed: _loading || _saving
                                ? null
                                : () => _loadPlans(reset: true),
                            icon: const Icon(Icons.search),
                            label: Text(_staffingText(
                              context, 'تطبيق', 'Apply', 'Appliquer',
                            )),
                          ),
                          IconButton.outlined(
                            onPressed: _loading || _saving
                                ? null
                                : () => _loadPlans(reset: true),
                            tooltip: _staffingText(
                              context, 'تحديث', 'Refresh', 'Actualiser',
                            ),
                            icon: const Icon(Icons.refresh),
                          ),
                          if (result?.canCreate == true)
                            FilledButton.icon(
                              onPressed: _saving ? null : _createPlan,
                              icon: const Icon(Icons.add),
                              label: Text(_staffingText(
                                context, 'خطة جديدة', 'New plan',
                                'Nouveau plan',
                              )),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              SliverPadding(
                padding: EdgeInsets.symmetric(
                  horizontal: padding,
                  vertical: 8,
                ),
                sliver: SliverToBoxAdapter(
                  child: _error != null
                      ? Card(
                          child: Padding(
                            padding: const EdgeInsets.all(18),
                            child: Wrap(
                              spacing: 12,
                              runSpacing: 8,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Text(_staffingError(context, _error!)),
                                TextButton.icon(
                                  onPressed: _loading
                                      ? null
                                      : () => _loadPlans(reset: true),
                                  icon: const Icon(Icons.refresh),
                                  label: Text(_staffingText(
                                    context, 'إعادة المحاولة', 'Retry',
                                    'Réessayer',
                                  )),
                                ),
                              ],
                            ),
                          ),
                        )
                      : _loading && result == null
                          ? const Card(
                              child: Padding(
                                padding: EdgeInsets.all(32),
                                child: Center(
                                  child: CircularProgressIndicator(),
                                ),
                              ),
                            )
                          : result == null || result.plans.isEmpty
                              ? Card(
                                  child: Padding(
                                    padding: const EdgeInsets.all(18),
                                    child: Text(_staffingText(
                                      context,
                                      'لا توجد خطط ضمن عوامل التصفية.',
                                      'No plans match these filters.',
                                      'Aucun plan ne correspond à ces filtres.',
                                    )),
                                  ),
                                )
                              : Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    for (final plan in result.plans)
                                      _planCard(plan),
                                    if (_loading)
                                      const LinearProgressIndicator(),
                                    if (_hasMore)
                                      Align(
                                        alignment:
                                            AlignmentDirectional.center,
                                        child: TextButton.icon(
                                          onPressed: _loading
                                              ? null
                                              : () => _loadPlans(),
                                          icon: const Icon(
                                            Icons.expand_more,
                                          ),
                                          label: Text(_staffingText(
                                            context, 'تحميل المزيد',
                                            'Load more', 'Charger plus',
                                          )),
                                        ),
                                      ),
                                  ],
                                ),
                ),
              ),
              SliverPadding(
                padding: EdgeInsets.fromLTRB(padding, 8, padding, 24),
                sliver: SliverToBoxAdapter(child: _detailPanel()),
              ),
            ],
          );
        },
      ),
    );
  }
}


