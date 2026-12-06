import 'dart:convert';

import 'package:flutter/material.dart';

import '../data/f44_goal_client.dart';
import '../data/f44_goal_history_client.dart';
import '../data/host_client.dart';
import 'f44_goal_history_page.dart';

String _goalText(BuildContext context, String ar, String en, String fr) =>
    switch (Localizations.localeOf(context).languageCode) {
      'ar' => ar,
      'fr' => fr,
      _ => en,
    };

String _scopeLabel(BuildContext context, F44GoalScopeType type) => switch (type) {
  F44GoalScopeType.employee => _goalText(context, 'موظف', 'Employee', 'Salarié'),
  F44GoalScopeType.team => _goalText(context, 'فريق', 'Team', 'Équipe'),
  F44GoalScopeType.branch => _goalText(context, 'فرع', 'Branch', 'Succursale'),
  F44GoalScopeType.company => _goalText(context, 'شركة', 'Company', 'Entreprise'),
};

String _goalScopeName(BuildContext context, F44GoalScope scope) =>
    scope.name(Localizations.localeOf(context).languageCode);

String _statusLabel(BuildContext context, String status) => switch (status) {
  'draft' => _goalText(context, 'مسودة', 'Draft', 'Brouillon'),
  'assigned' => _goalText(context, 'مُسند', 'Assigned', 'Attribué'),
  'submitted' => _goalText(context, 'مُرسل للمراجعة', 'Submitted', 'Soumis'),
  'approved' => _goalText(context, 'معتمد', 'Approved', 'Approuvé'),
  'closed' => _goalText(context, 'مغلق', 'Closed', 'Clôturé'),
  _ => _goalText(context, 'حالة غير معروفة', 'Unknown status', 'Statut inconnu'),
};

String _goalOperationSignature(Object value) => jsonEncode(value);

DateTime? _parseGoalDate(String? value) {
  if (value == null || !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) {
    return null;
  }
  final date = DateTime.tryParse(value);
  return date != null && date.toIso8601String().substring(0, 10) == value
      ? date
      : null;
}

class F44GoalManagementPage extends StatefulWidget {
  const F44GoalManagementPage({
    super.key,
    required this.company,
    required this.client,
  });

  final Company company;
  final F44GoalClient client;

  @override
  State<F44GoalManagementPage> createState() => _F44GoalManagementPageState();
}

class _F44GoalManagementPageState extends State<F44GoalManagementPage> {
  F44GoalListResult? _result;
  List<F44GoalScope> _scopeOptions = const [];
  F44GoalScope? _scope;
  bool _loading = true;
  String? _error;
  bool _creating = false;
  int _loadGeneration = 0;
  final Map<String, String> _operations = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    final requestedScope = _scope;
    setState(() {
      _loading = true;
      _error = null;
      _result = null;
    });
    try {
      if (_scopeOptions.isEmpty) {
        try {
          final scopes = await widget.client.availableScopes();
          if (!mounted || generation != _loadGeneration) return;
          setState(() => _scopeOptions = _mergeScopes(
                const [
                  F44GoalScope(
                    type: F44GoalScopeType.company,
                    id: null,
                    label: 'Company',
                    names: {'ar': 'الشركة', 'en': 'Company', 'fr': 'Entreprise'},
                  ),
                ],
                scopes,
              ));
        } catch (_) {
          // Goal data and capabilities come from the goals endpoint. A
          // directory failure must not grant access or block a direct scope
          // selected from the server response.
        }
      }
      final result = await widget.client.list(
        F44GoalListFilter(scope: requestedScope),
      );
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _result = result;
        _scopeOptions = _mergeScopes(_scopeOptions, result.scopes);
        _loading = false;
      });
    } catch (_) {
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _result = null;
        _error = _goalText(
          context,
          'تعذر تحميل الأهداف. تحقق من نطاق الوصول وحاول مجدداً.',
          'Goals could not be loaded. Check your scope access and retry.',
          'Impossible de charger les objectifs. Vérifiez votre accès et réessayez.',
        );
        _loading = false;
      });
    }
  }

  List<F44GoalScope> _mergeScopes(
    List<F44GoalScope> first,
    List<F44GoalScope> second,
  ) {
    final result = <F44GoalScope>[...first];
    for (final scope in second) {
      // Team-target choices stay closed until the owner resolves #228; a
      // directory row alone does not establish an F44 target capability.
      if (scope.type == F44GoalScopeType.team) continue;
      if (!result.contains(scope)) result.add(scope);
    }
    return result;
  }

  Widget _scopeFilter(BuildContext context) => DropdownButtonFormField<F44GoalScope?>(
    key: const ValueKey('f44-goal-scope-filter'),
    initialValue: _scope,
    decoration: InputDecoration(
      labelText: _goalText(context, 'نطاق الأهداف', 'Goal scope', 'Périmètre des objectifs'),
    ),
    items: [
      DropdownMenuItem<F44GoalScope?>(
        value: null,
        child: Text(_goalText(context, 'كل النطاقات المصرح بها', 'All authorized scopes', 'Tous les périmètres autorisés')),
      ),
      for (final scope in _scopeOptions)
        DropdownMenuItem<F44GoalScope?>(
          value: scope,
          child: Text('${_scopeLabel(context, scope.type)} · ${_goalScopeName(context, scope)}'),
        ),
    ],
    onChanged: _loading
        ? null
        : (scope) {
            setState(() {
              _scope = scope;
              _result = null;
            });
            _load();
          },
  );

  String _operation(String signature) =>
      _operations.putIfAbsent(signature, newOperationId);

  Future<void> _createGoal() async {
    if (_creating || _loading || _scope == null || _result?.canManage != true) {
      return;
    }
    final input = await showDialog<F44GoalRevisionInput>(
      context: context,
      builder: (_) => F44GoalCreateDialog(
        client: widget.client,
        scope: _scope!,
      ),
    );
    if (input == null || !mounted) return;
    final signature = 'create:${_goalOperationSignature({
      'scope_kind': input.scope.type.name,
      'scope_id': input.scope.id,
      'owner_employee_id': input.ownerEmployeeId,
      'participant_employee_ids': input.participantEmployeeIds,
      'title': input.title,
      'description': input.description,
      'period_start': input.periodStart,
      'period_end': input.periodEnd,
      'effective_from': input.effectiveFrom,
      'baseline': input.baseline,
      'target': input.target,
      'unit': input.unit,
      'direction': input.direction,
      'weight_percent': input.weight,
    })}';
    setState(() => _creating = true);
    try {
      final created = await widget.client.create(
        input,
        operationId: _operation(signature),
      );
      _operations.remove(signature);
      if (!mounted) return;
      setState(() => _creating = false);
      await _load();
      if (!mounted) return;
      await _openGoal(created.goalId);
    } catch (_) {
      if (!mounted) return;
      setState(() => _creating = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(_goalText(
            context,
            'تعذر إنشاء الهدف. أعد المحاولة.',
            'The goal could not be created. Retry.',
            'Impossible de créer l’objectif. Réessayez.',
          )),
        ),
      );
    }
  }

  Future<void> _openGoal(String id) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => F44GoalDetailPage(
          goalId: id,
          client: widget.client,
        ),
      ),
    );
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_goalText(context, 'الأهداف ومؤشرات الأداء', 'Goals and KPIs', 'Objectifs et indicateurs')),
        actions: [
          IconButton(
            tooltip: _goalText(context, 'تحديث', 'Refresh', 'Actualiser'),
            onPressed: _load,
            icon: const Icon(Icons.refresh),
          ),
          const SizedBox(width: 8),
        ],
      ),
      floatingActionButton: !_loading &&
              _scope != null &&
              _result?.canManage == true
          ? FloatingActionButton.extended(
              key: const ValueKey('f44-goal-create'),
              onPressed: _creating ? null : _createGoal,
              icon: const Icon(Icons.add),
              label: Text(_goalText(context, 'هدف جديد', 'New goal', 'Nouvel objectif')),
            )
          : null,
      body: _loading
          ? Column(
              children: [
                if (_scopeOptions.isNotEmpty) Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                  child: _scopeFilter(context),
                ),
                const Expanded(child: Center(child: CircularProgressIndicator())),
              ],
            )
          : _error != null
          ? Column(
              children: [
                if (_scopeOptions.isNotEmpty) Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                  child: _scopeFilter(context),
                ),
                Expanded(child: _errorPane(context, _error!, _load)),
              ],
            )
          : _result == null
          ? const SizedBox.shrink()
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                key: const ValueKey('f44-goal-list'),
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 88),
                children: [
                  Text(_goalText(
                    context,
                    'تُعرض النتائج حسب نطاق الهدف وصلاحيات الخادم. لا تُحسب نتيجة موحدة بين وحدات مختلفة.',
                    'Results follow the goal scope and server access. Different units are not combined into one score.',
                    'Les résultats suivent le périmètre et les droits du serveur. Les unités différentes ne sont pas agrégées en un score unique.',
                  )),
                  const SizedBox(height: 14),
                  _scopeFilter(context),
                  const SizedBox(height: 12),
                  if (_result!.goals.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 44),
                      child: Center(
                        child: Text(_goalText(context, 'لا توجد أهداف في النطاق المختار.', 'No goals are available in this scope.', 'Aucun objectif dans ce périmètre.')),
                      ),
                    )
                  else
                    for (final goal in _result!.goals)
                      Card(
                        child: ListTile(
                          key: ValueKey('f44-goal-row-${goal.id}'),
                          title: Text(goal.title),
                          subtitle: Text(
                            '${_scopeLabel(context, goal.scope.type)} · ${_goalScopeName(context, goal.scope)} · ${goal.periodStart} – ${goal.periodEnd}',
                          ),
                          leading: CircleAvatar(
                            child: Text(_statusLabel(context, goal.status).isEmpty
                                ? '?'
                                : _statusLabel(context, goal.status).substring(0, 1)),
                          ),
                          trailing: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Text(_statusLabel(context, goal.status)),
                              Text('${_goalText(context, 'نسخة', 'Version', 'Version')} ${goal.version}'),
                            ],
                          ),
                          onTap: () => _openGoal(goal.id),
                        ),
                      ),
                ],
              ),
            ),
    );
  }
}

class F44GoalCreateDialog extends StatefulWidget {
  const F44GoalCreateDialog({
    super.key,
    required this.client,
    this.scope,
    this.initialGoal,
  });

  final F44GoalClient client;
  final F44GoalScope? scope;
  final F44GoalRecord? initialGoal;

  @override
  State<F44GoalCreateDialog> createState() => _F44GoalCreateDialogState();
}

class _F44GoalCreateDialogState extends State<F44GoalCreateDialog> {
  final _form = GlobalKey<FormState>();
  final _title = TextEditingController();
  final _description = TextEditingController();
  final _start = TextEditingController();
  final _end = TextEditingController();
  final _effectiveFrom = TextEditingController();
  final _baseline = TextEditingController();
  final _target = TextEditingController();
  final _weight = TextEditingController();
  final _unit = TextEditingController();
  F44GoalScopeType? _scopeType;
  F44GoalChoices? _choices;
  F44GoalChoice? _selectedTarget;
  F44GoalChoice? _owner;
  final Set<String> _participantIds = {};
  String? _direction;
  bool _loading = false;
  bool _saving = false;
  String? _error;
  int _choicesGeneration = 0;

  @override
  void initState() {
    super.initState();
    final initial = widget.initialGoal;
    if (initial != null) {
      _title.text = initial.title;
      _description.text = initial.description;
      _start.text = initial.periodStart;
      _end.text = initial.periodEnd;
      _effectiveFrom.text = initial.effectiveFrom;
      _baseline.text = initial.baseline;
      _target.text = initial.target;
      _weight.text = initial.weightPercent ?? '';
      _unit.text = initial.unit;
      _direction = initial.direction;
    }
    final scope = widget.scope;
    if (scope != null) _selectScope(scope.type);
  }

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    _start.dispose();
    _end.dispose();
    _effectiveFrom.dispose();
    _baseline.dispose();
    _target.dispose();
    _weight.dispose();
    _unit.dispose();
    super.dispose();
  }

  Future<void> _selectScope(F44GoalScopeType? type) async {
    final generation = ++_choicesGeneration;
    setState(() {
      _scopeType = type;
      _choices = null;
      _selectedTarget = null;
      _owner = null;
      _participantIds.clear();
      if (widget.initialGoal == null) {
        _unit.clear();
        _direction = null;
      }
      _error = null;
      _loading = false;
    });
    if (type == null) return;
    if (type == F44GoalScopeType.team) {
      setState(() {
        _error = _goalText(
          context,
          'خيارات أهداف الفرق تنتظر اعتماد مصدر النطاق.',
          'Team goal choices are unavailable pending an approved scope source.',
          'Les choix d’objectifs d’équipe attendent une source de périmètre approuvée.',
        );
      });
      return;
    }
    setState(() => _loading = true);
    try {
      final choices = await widget.client.choices(type);
      if (!mounted || generation != _choicesGeneration) return;
      setState(() {
        _choices = choices;
        _loading = false;
      });
      final selectedScope = widget.scope;
      if (selectedScope != null && type != F44GoalScopeType.company) {
        final target = choices.targets.where((choice) => choice.id == selectedScope.id);
        if (target.isEmpty) {
          setState(() => _error = _goalText(context, 'النطاق المختار غير متاح.', 'The selected scope is no longer available.', 'Le périmètre choisi n’est plus disponible.'));
          return;
        }
        await _selectTarget(target.first);
      } else {
        setState(() => _restoreInitialPeople(choices));
      }
    } catch (_) {
      if (!mounted || generation != _choicesGeneration) return;
      setState(() {
        _error = _goalText(context, 'تعذر تحميل الخيارات المصرح بها.', 'Authorized options could not be loaded.', 'Impossible de charger les choix autorisés.');
        _loading = false;
      });
    }
  }

  Future<void> _selectTarget(F44GoalChoice? target) async {
    final type = _scopeType;
    final generation = ++_choicesGeneration;
    setState(() {
      _selectedTarget = target;
      _loading = false;
      _owner = null;
      _participantIds.clear();
      _error = null;
      _choices = _choices == null
          ? null
          : F44GoalChoices(
              targets: _choices!.targets,
              people: const [],
            );
    });
    if (type == null || target == null || type == F44GoalScopeType.company) return;
    setState(() => _loading = true);
    try {
      final choices = await widget.client.choices(type, targetId: target.id);
      if (!mounted || generation != _choicesGeneration) return;
      setState(() {
        _choices = choices;
        _restoreInitialPeople(choices);
        _loading = false;
      });
    } catch (_) {
      if (!mounted || generation != _choicesGeneration) return;
      setState(() {
        _error = _goalText(context, 'تعذر تحميل المالكين والمشاركين المصرح بهم لهذا النطاق.', 'Authorized owners and participants could not be loaded for this scope.', 'Impossible de charger les responsables et participants autorisés pour ce périmètre.');
        _loading = false;
      });
    }
  }

  void _restoreInitialPeople(F44GoalChoices choices) {
    final initial = widget.initialGoal;
    if (initial == null) return;
    _owner = null;
    for (final person in choices.people) {
      if (person.id == initial.ownerEmployeeId) _owner = person;
    }
    _participantIds
      ..clear()
      ..addAll(initial.participantEmployeeIds);
  }

  String? _required(String? value) => value == null || value.trim().isEmpty
      ? _goalText(context, 'هذا الحقل مطلوب.', 'This field is required.', 'Ce champ est obligatoire.')
      : null;

  String? _maxRunes(String? value, int maximum) =>
      value != null &&
              (value.contains('\u0000') || value.trim().runes.length > maximum)
          ? _goalText(context, 'النص يحتوي محرفاً غير صالح أو يتجاوز الحد المسموح.', 'Text contains an invalid character or exceeds the allowed length.', 'Le texte contient un caractère invalide ou dépasse la longueur autorisée.')
          : null;

  String? _numericRequired(String? value) {
    final required = _required(value);
    if (required != null) return required;
    return RegExp(r'^-?(?:0|[1-9][0-9]{0,11})(?:\.[0-9]{1,8})?$').hasMatch(value!.trim())
        ? null
        : _goalText(context, 'أدخل قيمة عشرية صالحة.', 'Enter a valid decimal value.', 'Saisissez une valeur décimale valide.');
  }

  String? _validStart(String? value) {
    final required = _required(value);
    if (required != null) return required;
    return _parseGoalDate(value!.trim()) == null
        ? _goalText(context, 'استخدم التاريخ بصيغة YYYY-MM-DD.', 'Use the YYYY-MM-DD date format.', 'Utilisez le format de date AAAA-MM-JJ.')
        : null;
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final type = _scopeType;
    final choices = _choices;
    if (type == null || choices == null ||
        (type != F44GoalScopeType.employee && _owner == null) ||
        _unit.text.trim().isEmpty ||
        _direction == null ||
        (type != F44GoalScopeType.company && _selectedTarget == null)) {
      setState(() => _error = _goalText(context, 'أكمل خيارات النطاق والمالك والقياس.', 'Complete the scope, owner, and measurement selections.', 'Complétez le périmètre, le responsable et les mesures.'));
      return;
    }
    final start = _parseGoalDate(_start.text.trim());
    final end = _parseGoalDate(_end.text.trim());
    final effectiveFrom = _parseGoalDate(_effectiveFrom.text.trim());
    if (start == null || end == null || effectiveFrom == null ||
        end.isBefore(start) || effectiveFrom.isBefore(start) ||
        effectiveFrom.isAfter(end)) {
      setState(() => _error = _goalText(context, 'يجب أن يكون تاريخ النهاية في أو بعد تاريخ البداية.', 'The end date must be on or after the start date.', 'La date de fin doit être égale ou postérieure à la date de début.'));
      return;
    }
    final initial = widget.initialGoal;
    final previousEffective = initial == null
        ? null
        : _parseGoalDate(initial.effectiveFrom);
    if (previousEffective != null && !effectiveFrom.isAfter(previousEffective)) {
      setState(() => _error = _goalText(context, 'يجب أن يبدأ سريان النسخة الجديدة بعد تاريخ النسخة السابقة.', 'The new revision must take effect after the previous revision.', 'La nouvelle révision doit prendre effet après la révision précédente.'));
      return;
    }
    final rawWeight = _weight.text.trim();
    String? weight;
    if (rawWeight.isNotEmpty) {
      final parsedWeight = double.tryParse(rawWeight);
      if (parsedWeight == null || parsedWeight < 0 || parsedWeight > 100 ||
          !RegExp(r'^(?:0|[1-9][0-9]{0,2})(?:\.[0-9]{1,2})?$').hasMatch(rawWeight)) {
        setState(() => _error = _goalText(context, 'يجب أن تكون نسبة الوزن بين 0 و100.', 'Weight must be a percentage from 0 to 100.', 'Le poids doit être un pourcentage compris entre 0 et 100.'));
        return;
      }
      weight = rawWeight;
    }

    // Re-read the authorized directory immediately before returning employee
    // IDs to the mutation flow. This is only a stale-choice UX check; the
    // server remains authoritative and must validate active status under its
    // transaction.
    setState(() {
      _loading = true;
      _error = null;
    });
    F44GoalChoices currentChoices;
    try {
      currentChoices = await widget.client.choices(
        type,
        targetId: type == F44GoalScopeType.company ? null : _selectedTarget?.id,
      );
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = _goalText(
          context,
          'تعذر تحديث قائمة الموظفين النشطين. لم يُحفظ الهدف؛ حاول مجدداً.',
          'Active employee choices could not be refreshed. The goal was not saved; retry.',
          'Impossible d’actualiser les choix d’employés actifs. L’objectif n’a pas été enregistré ; réessayez.',
        );
      });
      return;
    }
    if (!mounted) return;

    final targetId = _selectedTarget?.id;
    final targetIsCurrent = type == F44GoalScopeType.company ||
        (targetId != null &&
            currentChoices.targets.any((choice) => choice.id == targetId));
    final currentPeople = currentChoices.people.map((person) => person.id).toSet();
    final ownerId = type == F44GoalScopeType.employee
        ? targetId
        : _owner?.id;
    final ownerIsCurrent = ownerId != null &&
        (type == F44GoalScopeType.employee
            ? currentChoices.targets.any((choice) => choice.id == ownerId)
            : currentPeople.contains(ownerId));
    final staleParticipants = _participantIds.difference(currentPeople);
    setState(() {
      _loading = false;
      _choices = currentChoices;
      if (!targetIsCurrent) _selectedTarget = null;
      if (!ownerIsCurrent) _owner = null;
      _participantIds.removeAll(staleParticipants);
    });
    if (!targetIsCurrent || !ownerIsCurrent || staleParticipants.isNotEmpty) {
      setState(() => _error = _goalText(
        context,
        'تغيّرت خيارات النطاق أو الموظفين النشطين. راجع الهدف والمالك والمشاركين ثم أعد الحفظ.',
        'The scope or active employee choices changed. Review the target, owner, and participants before saving again.',
        'Les choix de périmètre ou d’employés actifs ont changé. Vérifiez la cible, le responsable et les participants avant d’enregistrer à nouveau.',
      ));
      return;
    }

    final scope = F44GoalScope(
      type: type,
      id: type == F44GoalScopeType.company ? null : _selectedTarget!.id,
      label: type == F44GoalScopeType.company
          ? _goalText(context, 'الشركة', 'Company', 'Entreprise')
          : _selectedTarget!.name(Localizations.localeOf(context).languageCode),
    );
    setState(() {
      _saving = true;
      _error = null;
    });
    Navigator.of(context).pop(
      F44GoalRevisionInput(
        scope: scope,
        ownerEmployeeId: type == F44GoalScopeType.employee
            ? _selectedTarget!.id
            : _owner!.id,
        participantEmployeeIds: _participantIds.toList(growable: false),
        title: _title.text.trim(),
        description: _description.text.trim().isEmpty
            ? null
            : _description.text.trim(),
        periodStart: _start.text.trim(),
        periodEnd: _end.text.trim(),
        effectiveFrom: _effectiveFrom.text.trim(),
        baseline: _baseline.text.trim(),
        target: _target.text.trim(),
        unit: _unit.text.trim(),
        direction: _direction!,
        weight: weight,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.initialGoal == null
        ? _goalText(context, 'إنشاء هدف قابل للقياس', 'Create measurable goal', 'Créer un objectif mesurable')
        : _goalText(context, 'مراجعة بيانات الهدف', 'Revise goal details', 'Réviser les détails de l’objectif')),
    content: SizedBox(
      width: 560,
      child: Form(
        key: _form,
        child: ListView(
          shrinkWrap: true,
          children: [
            DropdownButtonFormField<F44GoalScopeType>(
              key: const ValueKey('f44-goal-create-scope-type'),
              initialValue: _scopeType,
              decoration: InputDecoration(labelText: _goalText(context, 'مستوى الهدف', 'Goal level', 'Niveau de l’objectif')),
              items: [
                // #426 requires the matching target with scope_kind. Team
                // targets remain unavailable pending the owner decision #228.
                for (final type in F44GoalScopeType.values
                    .where((type) => type != F44GoalScopeType.team))
                  DropdownMenuItem(value: type, child: Text(_scopeLabel(context, type))),
              ],
              validator: (value) => value == null ? _required(null) : null,
              onChanged: _saving || widget.scope != null ? null : _selectScope,
            ),
            if (_loading) const LinearProgressIndicator(),
            if (_choices != null && _scopeType != F44GoalScopeType.company)
              DropdownButtonFormField<F44GoalChoice>(
                key: const ValueKey('f44-goal-create-target-scope'),
                initialValue: _selectedTarget,
                decoration: InputDecoration(labelText: _goalText(context, 'الجهة المستهدفة', 'Target scope', 'Périmètre cible')),
                items: [
                  for (final choice in _choices!.targets)
                    DropdownMenuItem(value: choice, child: Text(choice.name(Localizations.localeOf(context).languageCode))),
                ],
                validator: (value) => value == null ? _required(null) : null,
                onChanged: _saving || widget.scope != null ? null : _selectTarget,
              ),
            if (_choices != null &&
                (_scopeType == F44GoalScopeType.company || _selectedTarget != null) &&
                _scopeType != F44GoalScopeType.employee)
              DropdownButtonFormField<F44GoalChoice>(
                key: const ValueKey('f44-goal-create-owner'),
                initialValue: _owner,
                decoration: InputDecoration(labelText: _goalText(context, 'مالك الهدف', 'Goal owner', 'Responsable de l’objectif')),
                items: [
                  for (final person in _choices!.people)
                    DropdownMenuItem(value: person, child: Text(person.name(Localizations.localeOf(context).languageCode))),
                ],
                validator: (value) => value == null ? _required(null) : null,
                onChanged: (value) => setState(() => _owner = value),
              ),
            if (_choices != null &&
                (_scopeType == F44GoalScopeType.company || _selectedTarget != null)) ...[
              Padding(
                padding: const EdgeInsets.only(top: 10, bottom: 4),
                child: Text(_goalText(context, 'المشاركون', 'Participants', 'Participants')),
              ),
              Wrap(
                spacing: 6,
                children: [
                  for (final person in _choices!.people.where(
                    (item) => item.id != (_scopeType == F44GoalScopeType.employee
                        ? _selectedTarget?.id
                        : _owner?.id),
                  ))
                    FilterChip(
                      key: ValueKey('f44-goal-participant-${person.id}'),
                      label: Text(person.name(Localizations.localeOf(context).languageCode)),
                      selected: _participantIds.contains(person.id),
                      onSelected: _saving
                          ? null
                          : (selected) => setState(() {
                              if (selected) {
                                if (_participantIds.length >= 50) {
                                  _error = _goalText(context, 'الحد الأقصى 50 مشاركاً.', 'A goal can have at most 50 participants.', 'Un objectif peut avoir au maximum 50 participants.');
                                  return;
                                }
                                _participantIds.add(person.id);
                              } else {
                                _participantIds.remove(person.id);
                              }
                            }),
                    ),
                ],
              ),
            ],
            TextFormField(
              key: const ValueKey('f44-goal-title'),
              controller: _title,
              decoration: InputDecoration(labelText: _goalText(context, 'عنوان الهدف', 'Goal title', 'Titre de l’objectif')),
              validator: (value) => _required(value) ?? _maxRunes(value, 200),
            ),
            TextFormField(
              key: const ValueKey('f44-goal-description'),
              controller: _description,
              maxLines: 2,
              decoration: InputDecoration(labelText: _goalText(context, 'الوصف (اختياري)', 'Description (optional)', 'Description (facultative)')),
              validator: (value) => _maxRunes(value, 2000),
            ),
            TextFormField(
              key: const ValueKey('f44-goal-period-start'),
              controller: _start,
              decoration: InputDecoration(labelText: _goalText(context, 'بداية الفترة (YYYY-MM-DD)', 'Period start (YYYY-MM-DD)', 'Début de période (AAAA-MM-JJ)')),
              validator: _validStart,
            ),
            TextFormField(
              key: const ValueKey('f44-goal-period-end'),
              controller: _end,
              decoration: InputDecoration(labelText: _goalText(context, 'نهاية الفترة (YYYY-MM-DD)', 'Period end (YYYY-MM-DD)', 'Fin de période (AAAA-MM-JJ)')),
              validator: _validStart,
            ),
            TextFormField(
              key: const ValueKey('f44-goal-effective-from'),
              controller: _effectiveFrom,
              decoration: InputDecoration(labelText: _goalText(context, 'سريان القيم من (YYYY-MM-DD)', 'Values effective from (YYYY-MM-DD)', 'Valeurs applicables à partir du (AAAA-MM-JJ)')),
              validator: _validStart,
            ),
            TextFormField(
              key: const ValueKey('f44-goal-baseline'),
              controller: _baseline,
              decoration: InputDecoration(labelText: _goalText(context, 'خط الأساس', 'Baseline', 'Valeur de référence')),
              validator: _numericRequired,
              keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
            ),
            TextFormField(
              key: const ValueKey('f44-goal-target'),
              controller: _target,
              decoration: InputDecoration(labelText: _goalText(context, 'القيمة المستهدفة', 'Target value', 'Valeur cible')),
              validator: _numericRequired,
              keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
            ),
            TextFormField(
              key: const ValueKey('f44-goal-weight'),
              controller: _weight,
              decoration: InputDecoration(labelText: _goalText(context, 'الوزن الاختياري (%)', 'Optional weight (%)', 'Poids facultatif (%)')),
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
            ),
            if (_choices != null &&
                (_scopeType == F44GoalScopeType.company || _selectedTarget != null)) ...[
              TextFormField(
                key: const ValueKey('f44-goal-unit'),
                controller: _unit,
                decoration: InputDecoration(labelText: _goalText(context, 'الوحدة', 'Unit', 'Unité')),
                validator: (value) {
                  final required = _required(value);
                  if (required != null) return required;
                  return RegExp(r'^[A-Za-z0-9._%/-]{1,32}$').hasMatch(value!.trim())
                      ? null
                      : _goalText(context, 'استخدم وحدة من 1 إلى 32 حرفاً لاتينياً أو رقماً.', 'Use a 1–32 character unit with letters, numbers, or . _ % / -.', 'Utilisez une unité de 1 à 32 caractères parmi les lettres latines, chiffres, . _ % / -.');
                },
              ),
              _choiceDropdown(
                context,
                key: const ValueKey('f44-goal-direction'),
                label: _goalText(context, 'اتجاه القياس', 'Measurement direction', 'Sens de mesure'),
                choices: [
                  F44GoalChoice(
                    id: 'higher_is_better',
                    label: _goalText(context, 'الأعلى أفضل', 'Higher is better', 'Plus élevé est préférable'),
                  ),
                  F44GoalChoice(
                    id: 'lower_is_better',
                    label: _goalText(context, 'الأدنى أفضل', 'Lower is better', 'Plus faible est préférable'),
                  ),
                ],
                value: _direction,
                onChanged: (value) => setState(() => _direction = value),
              ),
            ],
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
              ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: _saving ? null : () => Navigator.of(context).pop(),
        child: Text(_goalText(context, 'إلغاء', 'Cancel', 'Annuler')),
      ),
      FilledButton(
        key: const ValueKey('f44-goal-create-save'),
        onPressed: _loading || _saving ? null : _save,
        child: Text(_saving
            ? _goalText(context, 'جارٍ الحفظ…', 'Saving…', 'Enregistrement…')
            : widget.initialGoal == null
            ? _goalText(context, 'إنشاء', 'Create', 'Créer')
            : _goalText(context, 'حفظ النسخة', 'Save revision', 'Enregistrer la révision')),
      ),
    ],
  );

  Widget _choiceDropdown(
    BuildContext context, {
    required Key key,
    required String label,
    required List<F44GoalChoice> choices,
    required String? value,
    required ValueChanged<String?> onChanged,
  }) => DropdownButtonFormField<String>(
    key: key,
    initialValue: value,
    decoration: InputDecoration(labelText: label),
    items: [
      for (final choice in choices)
        DropdownMenuItem(value: choice.id, child: Text(choice.label)),
    ],
    validator: (selected) => selected == null ? _required(null) : null,
    onChanged: _saving ? null : onChanged,
  );
}

class F44GoalDetailPage extends StatefulWidget {
  const F44GoalDetailPage({
    super.key,
    required this.goalId,
    required this.client,
  });

  final String goalId;
  final F44GoalClient client;

  @override
  State<F44GoalDetailPage> createState() => _F44GoalDetailPageState();
}

class _F44GoalDetailPageState extends State<F44GoalDetailPage> {
  F44GoalRecord? _goal;
  F44GoalHistory? _history;
  bool _loading = true;
  bool _saving = false;
  String? _error;
  int _loadGeneration = 0;
  final Map<String, String> _operations = {};

  String _operation(String key) => _operations.putIfAbsent(key, newOperationId);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    setState(() {
      _loading = true;
      _error = null;
      _goal = null;
      _history = null;
    });
    try {
      final values = await Future.wait([
        widget.client.detail(widget.goalId),
        widget.client.history(widget.goalId),
      ]);
      final goal = values[0] as F44GoalRecord;
      final history = values[1] as F44GoalHistory;
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _goal = goal;
        _history = history;
        _loading = false;
        _saving = false;
      });
    } catch (_) {
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _goal = null;
        _history = null;
        _error = _goalText(context, 'تعذر تحميل تفاصيل الهدف.', 'Goal details could not be loaded.', 'Impossible de charger les détails de l’objectif.');
        _loading = false;
        _saving = false;
      });
    }
  }

  Future<void> _openHistory(F44GoalRecord goal) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => F44GoalHistoryPage(
          goalId: goal.id,
          client: F44GoalHistoryClient(widget.client),
        ),
      ),
    );
  }

  Future<void> _runMutation(
    String signature,
    Future<F44GoalMutationResult> Function(F44GoalRecord goal, String opId)
    mutation,
  ) async {
    final goal = _goal;
    if (goal == null || _saving) return;
    final key = '$signature:${goal.id}:${goal.version}';
    setState(() => _saving = true);
    try {
      await mutation(goal, _operation(key));
      _operations.remove(key);
      if (mounted) await _load();
    } catch (error) {
      await _handleMutationFailure(error, key);
    }
  }

  Future<void> _handleMutationFailure(Object error, String operationKey) async {
    if (!mounted) return;
    final conflict = error is HostError && error.reason == ApiFailure.conflict;
    if (conflict) {
      // A definite conflict is not an ambiguous transport retry. Drop the old
      // version-bound operation ID and reload the server's current state.
      _operations.remove(operationKey);
      await _load();
    } else {
      setState(() => _saving = false);
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(conflict
            ? _goalText(
                context,
                'تغيّر الهدف. راجع النسخة الحالية قبل إعادة المحاولة.',
                'The goal changed. Review the current version before retrying.',
                'L’objectif a changé. Vérifiez la version actuelle avant de réessayer.',
              )
            : _goalText(
                context,
                'تعذر حفظ التغيير. حدّث البيانات قبل إعادة المحاولة.',
                'Could not save the change. Refresh before retrying.',
                'Impossible d’enregistrer. Actualisez avant de réessayer.',
              )),
      ),
    );
  }

  Future<void> _assign() => _runMutation(
    'assign',
    (goal, opId) => widget.client.assign(goal.id, version: goal.version, operationId: opId),
  );

  Future<void> _revise() async {
    final goal = _goal;
    if (goal == null || !goal.capabilities.canRevise || _saving) return;
    if (goal.scope.type == F44GoalScopeType.team) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(_goalText(
            context,
            'لا تتوفر خيارات تعديل أهداف الفرق حتى اعتماد مصدر النطاق.',
            'Team goal revision is unavailable pending an approved scope source.',
            'La révision des objectifs d’équipe attend une source de périmètre approuvée.',
          )),
        ),
      );
      return;
    }
    final input = await showDialog<F44GoalRevisionInput>(
      context: context,
      builder: (_) => F44GoalCreateDialog(
        client: widget.client,
        scope: goal.scope,
        initialGoal: goal,
      ),
    );
    if (input == null || !mounted) return;
    final signature = 'revise:${_goalOperationSignature({
      'owner_employee_id': input.ownerEmployeeId,
      'participant_employee_ids': input.participantEmployeeIds,
      'title': input.title,
      'description': input.description,
      'period_start': input.periodStart,
      'period_end': input.periodEnd,
      'effective_from': input.effectiveFrom,
      'baseline': input.baseline,
      'target': input.target,
      'unit': input.unit,
      'direction': input.direction,
      'weight_percent': input.weight,
    })}';
    await _runMutation(
      signature,
      (current, opId) => widget.client.revise(
        current.id,
        input,
        version: current.version,
        operationId: opId,
      ),
    );
  }

  Future<void> _recordActual() async {
    final goal = _goal;
    if (goal == null || !goal.capabilities.canSubmitActual || _saving) return;
    final draft = await showDialog<F44GoalManualActualDraft>(
      context: context,
      builder: (_) => F44ManualActualDialog(goal: goal),
    );
    if (draft == null || !mounted) return;
    final input = F44GoalManualActualInput(
      effectiveOn: draft.effectiveOn,
      actual: draft.actual,
      revisionVersion: goal.currentRevisionVersion,
      sourceReference: draft.sourceReference,
      note: draft.note,
    );
    final signature = 'actual:${goal.id}:${goal.version}:${input.effectiveOn}:${input.actual}:${input.sourceReference}:${input.note}';
    setState(() => _saving = true);
    try {
      await widget.client.recordManualActual(
        goal.id,
        input,
        version: goal.version,
        operationId: _operation(signature),
      );
      _operations.remove(signature);
      if (mounted) await _load();
    } catch (error) {
      await _handleMutationFailure(error, signature);
    } finally {
      if (mounted && _saving) setState(() => _saving = false);
    }
  }

  Future<void> _review(F44GoalResultEntry actual) async {
    final goal = _goal;
    if (goal == null || !goal.capabilities.canReview || _saving) return;
    final decision = await showDialog<F44GoalReviewInput>(
      context: context,
      builder: (_) => F44ReviewDialog(actualId: actual.id),
    );
    if (decision == null || !mounted) return;
    final input = F44GoalReviewInput(
      actualId: actual.id,
      decision: decision.decision,
      note: decision.note,
    );
    final signature = 'review:${goal.id}:${goal.version}:${actual.id}:${input.decision.name}:${input.note}';
    await _runMutation(
      signature,
      (current, opId) => widget.client.review(
        current.id,
        input,
        version: current.version,
        operationId: opId,
      ),
    );
  }

  Future<void> _closeGoal() => _runMutation(
    'close',
    (goal, opId) => widget.client.close(goal.id, version: goal.version, operationId: opId),
  );

  @override
  Widget build(BuildContext context) {
    final goal = _goal;
    return Scaffold(
      appBar: AppBar(
        title: Text(_goalText(context, 'تفاصيل الهدف', 'Goal details', 'Détails de l’objectif')),
        actions: [
          IconButton(tooltip: _goalText(context, 'تحديث', 'Refresh', 'Actualiser'), onPressed: _load, icon: const Icon(Icons.refresh)),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? _errorPane(context, _error!, _load)
          : goal == null
          ? const SizedBox.shrink()
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(goal.title, style: Theme.of(context).textTheme.headlineSmall),
                        const SizedBox(height: 6),
                        Text('${_scopeLabel(context, goal.scope.type)} · ${_goalScopeName(context, goal.scope)}'),
                        Text('${goal.periodStart} – ${goal.periodEnd}', textDirection: TextDirection.ltr),
                        Text('${_goalText(context, 'الحالة', 'Status', 'Statut')}: ${_statusLabel(context, goal.status)} · ${_goalText(context, 'النسخة', 'Version', 'Version')} ${goal.version}'),
                        const Divider(height: 24),
                        _detailLine(
                          context,
                          _goalText(context, 'المالك', 'Owner', 'Responsable'),
                          goal.ownerLabel.isEmpty
                              ? _goalText(context, 'موظف', 'Employee', 'Salarié')
                              : goal.ownerLabel,
                        ),
                        _detailLine(
                          context,
                          _goalText(context, 'المشاركون', 'Participants', 'Participants'),
                          goal.participantLabels.isEmpty &&
                                  goal.participantEmployeeIds.isNotEmpty
                              ? _goalText(context, 'موظفون مصرح بهم', 'Authorized employees', 'Salariés autorisés')
                              : goal.participantLabels.join(', '),
                        ),
                        _detailLine(context, _goalText(context, 'خط الأساس', 'Baseline', 'Valeur de référence'), '${goal.baseline} ${goal.unit}'),
                        _detailLine(context, _goalText(context, 'المستهدف', 'Target', 'Cible'), '${goal.target} ${goal.unit}'),
                        _detailLine(context, _goalText(context, 'الاتجاه', 'Direction', 'Sens'), _directionLabel(context, goal.direction)),
                        _detailLine(context, _goalText(context, 'مصدر القياس', 'Measurement source', 'Source de mesure'), _sourceKindLabel(context, goal.sourceKind)),
                        _detailLine(context, _goalText(context, 'رقم المراجعة الحالية', 'Current revision', 'Révision actuelle'), '${goal.currentRevisionVersion}'),
                        if (goal.weightPercent != null)
                          _detailLine(context, _goalText(context, 'الوزن (بيانات وصفية فقط)', 'Weight (metadata only)', 'Poids (métadonnée uniquement)'), '${goal.weightPercent}%'),
                        if (goal.description.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          Text(goal.description),
                        ],
                      ],
                    ),
                  ),
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (goal.scope.type != F44GoalScopeType.team &&
                        goal.capabilities.canRevise &&
                        (goal.status == 'draft' || goal.status == 'assigned'))
                      OutlinedButton.icon(
                        key: const ValueKey('f44-goal-revise'),
                        onPressed: _saving ? null : _revise,
                        icon: const Icon(Icons.edit_outlined),
                        label: Text(_goalText(context, 'مراجعة النسخة', 'Revise goal', 'Réviser l’objectif')),
                      ),
                    if (goal.capabilities.canAssign && goal.status == 'draft')
                      OutlinedButton.icon(
                        key: const ValueKey('f44-goal-assign'),
                        onPressed: _saving ? null : _assign,
                        icon: const Icon(Icons.person_add_alt_1),
                        label: Text(_goalText(context, 'إسناد', 'Assign', 'Attribuer')),
                      ),
                    if (goal.capabilities.canSubmitActual && goal.status == 'assigned')
                      FilledButton.icon(
                        key: const ValueKey('f44-goal-record-actual'),
                        onPressed: _saving ? null : _recordActual,
                        icon: const Icon(Icons.edit_note),
                        label: Text(_goalText(context, 'تسجيل نتيجة يدوية', 'Record manual result', 'Saisir un résultat manuel')),
                      ),
                    if (goal.capabilities.canClose && goal.status == 'approved')
                      OutlinedButton.icon(
                        key: const ValueKey('f44-goal-close'),
                        onPressed: _saving ? null : _closeGoal,
                        icon: const Icon(Icons.lock_outline),
                        label: Text(_goalText(context, 'إغلاق الهدف', 'Close goal', 'Clôturer l’objectif')),
                      ),
                    OutlinedButton.icon(
                      key: const ValueKey('f44-goal-open-history'),
                      onPressed: () => _openHistory(goal),
                      icon: const Icon(Icons.history),
                      label: Text(_goalText(context, 'سجل الهدف', 'Goal history', 'Historique de l’objectif')),
                    ),
                  ],
                ),
                if (_saving) const LinearProgressIndicator(),
                const SizedBox(height: 16),
                Text(_goalText(context, 'سجل النتائج', 'Result history', 'Historique des résultats'), style: Theme.of(context).textTheme.titleLarge),
                if (goal.actuals.isEmpty)
                  Text(_goalText(context, 'لا توجد نتائج مسجلة.', 'No results have been recorded.', 'Aucun résultat enregistré.'))
                else
                  for (final result in goal.actuals)
                    ...[
                      Card(
                        child: ListTile(
                          leading: const Icon(Icons.show_chart),
                          title: Text('${result.actual} ${goal.unit} · ${_sourceKindLabel(context, result.source)} · ${_goalText(context, 'نسخة القياس', 'Revision', 'Révision')} ${result.revisionVersion}'),
                          subtitle: Text(
                            '${_goalText(context, 'معرّف النتيجة', 'Actual ID', 'ID du résultat')}: ${result.id}\n${_actualDecisionLabel(context, result.decision)} · ${result.effectiveOn} · ${result.recordedAt}',
                            textDirection: TextDirection.ltr,
                          ),
                          trailing: goal.capabilities.canReview &&
                                  goal.status == 'submitted' &&
                                  result.decision == null
                              ? IconButton(
                                  key: ValueKey('f44-goal-review-${result.id}'),
                                  tooltip: _goalText(context, 'مراجعة النتيجة', 'Review result', 'Examiner le résultat'),
                                  onPressed: _saving ? null : () => _review(result),
                                  icon: const Icon(Icons.rate_review_outlined),
                                )
                              : null,
                        ),
                      ),
                      if (result.reviewedAt != null)
                        Padding(
                          padding: const EdgeInsetsDirectional.only(
                            start: 16,
                            end: 16,
                            bottom: 12,
                          ),
                          child: Text(
                            '${_goalText(context, 'تاريخ المراجعة', 'Reviewed', 'Examiné')}: ${result.reviewedAt}',
                          ),
                        ),
                    ],
                const SizedBox(height: 12),
                Text(_goalText(context, 'سجل التدقيق والإصدارات', 'Audit and version history', 'Historique d’audit et des versions'), style: Theme.of(context).textTheme.titleLarge),
                if (_history?.entries.isEmpty ?? true)
                  Text(_goalText(context, 'لا يوجد سجل متاح.', 'No audit history is available.', 'Aucun historique d’audit disponible.'))
                else
                  for (final event in _history!.entries)
                    ListTile(
                      leading: const Icon(Icons.history),
                      title: Text('${_goalHistoryKindLabel(context, event.kind)} · ${_goalActionLabel(context, event.action)}'),
                      subtitle: Text(
                        [
                          if (event.summary != null && event.summary!.isNotEmpty)
                            event.summary!,
                          event.occurredAt,
                        ].join('\n'),
                        textDirection: TextDirection.ltr,
                      ),
                      trailing: event.version == null
                          ? null
                          : Text('${_goalText(context, 'نسخة', 'Version', 'Version')} ${event.version}'),
                    ),
              ],
            ),
    );
  }
}

String _goalActionLabel(BuildContext context, String action) => switch (action) {
  'created' => _goalText(context, 'تم الإنشاء', 'Created', 'Créé'),
  'assigned' => _goalText(context, 'تم الإسناد', 'Assigned', 'Attribué'),
  'submitted' => _goalText(context, 'تم الإرسال للمراجعة', 'Submitted for review', 'Soumis à la revue'),
  'actual_recorded' => _goalText(context, 'تم تسجيل النتيجة', 'Actual recorded', 'Résultat enregistré'),
  'actual_submitted' => _goalText(context, 'أُرسلت النتيجة', 'Actual submitted', 'Résultat soumis'),
  'actual_approve' => _goalText(context, 'تم اعتماد النتيجة', 'Actual approved', 'Résultat approuvé'),
  'actual_reject' => _goalText(context, 'رُفضت النتيجة', 'Actual rejected', 'Résultat rejeté'),
  'review_approved' => _goalText(context, 'تم اعتماد النتيجة', 'Actual approved', 'Résultat approuvé'),
  'review_rejected' => _goalText(context, 'رُفضت النتيجة', 'Actual rejected', 'Résultat rejeté'),
  'revised' => _goalText(context, 'تم تعديل النسخة', 'Revision added', 'Révision ajoutée'),
  'reviewed' => _goalText(context, 'تمت المراجعة', 'Reviewed', 'Examiné'),
  'approved' => _goalText(context, 'تم الاعتماد', 'Approved', 'Approuvé'),
  'closed' => _goalText(context, 'تم الإغلاق', 'Closed', 'Clôturé'),
  _ => _goalText(context, 'تغيير', 'Changed', 'Modifié'),
};

String _goalHistoryKindLabel(BuildContext context, String kind) => switch (kind) {
  'revision' => _goalText(context, 'نسخة', 'Revision', 'Révision'),
  'event' => _goalText(context, 'حدث', 'Workflow event', 'Événement'),
  'actual' => _goalText(context, 'نتيجة', 'Actual', 'Résultat'),
  _ => _goalText(context, 'سجل الهدف', 'Goal history', 'Historique de l’objectif'),
};

String _actualDecisionLabel(BuildContext context, String? decision) => switch (decision) {
  'approve' => _goalText(context, 'معتمدة', 'Approved', 'Approuvé'),
  'reject' => _goalText(context, 'مرفوضة', 'Rejected', 'Rejeté'),
  null => _goalText(context, 'بانتظار المراجعة', 'Awaiting review', 'En attente de revue'),
  _ => _goalText(context, 'قرار غير معروف', 'Unknown decision', 'Décision inconnue'),
};

String _directionLabel(BuildContext context, String direction) => switch (direction) {
  'higher_is_better' => _goalText(context, 'الأعلى أفضل', 'Higher is better', 'Plus élevé est préférable'),
  'lower_is_better' => _goalText(context, 'الأدنى أفضل', 'Lower is better', 'Plus faible est préférable'),
  _ => _goalText(context, 'اتجاه غير معروف', 'Unknown direction', 'Sens inconnu'),
};

String _sourceKindLabel(BuildContext context, String source) => switch (source) {
  'manual' => _goalText(context, 'يدوي', 'Manual', 'Manuel'),
  _ => _goalText(context, 'مصدر غير معروف', 'Unknown source', 'Source inconnue'),
};

Widget _detailLine(BuildContext context, String label, String value) => Padding(
  padding: const EdgeInsets.symmetric(vertical: 3),
  child: Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      SizedBox(width: 150, child: Text(label, style: Theme.of(context).textTheme.labelLarge)),
      Expanded(child: Text(value)),
    ],
  ),
);

class F44ManualActualDialog extends StatefulWidget {
  const F44ManualActualDialog({super.key, required this.goal});

  final F44GoalRecord goal;

  @override
  State<F44ManualActualDialog> createState() => _F44ManualActualDialogState();
}

class _F44ManualActualDialogState extends State<F44ManualActualDialog> {
  final _form = GlobalKey<FormState>();
  final _effectiveOn = TextEditingController();
  final _actual = TextEditingController();
  final _sourceReference = TextEditingController();
  final _note = TextEditingController();
  bool _saving = false;

  @override
  void dispose() {
    _effectiveOn.dispose();
    _actual.dispose();
    _sourceReference.dispose();
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(_goalText(context, 'تسجيل نتيجة فعلية يدوياً', 'Record manual actual', 'Saisir le résultat réel manuellement')),
    content: Form(
      key: _form,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextFormField(
            key: const ValueKey('f44-goal-manual-actual-date'),
            controller: _effectiveOn,
            decoration: InputDecoration(labelText: _goalText(context, 'تاريخ النتيجة (YYYY-MM-DD)', 'Actual date (YYYY-MM-DD)', 'Date du résultat (AAAA-MM-JJ)')),
            validator: (value) {
              final date = _parseGoalDate(value?.trim());
              final start = _parseGoalDate(widget.goal.periodStart);
              final end = _parseGoalDate(widget.goal.periodEnd);
              final effective = _parseGoalDate(widget.goal.effectiveFrom);
              if (date == null || start == null || end == null || effective == null ||
                  date.isBefore(start) || date.isAfter(end) || date.isBefore(effective)) {
                return _goalText(context, 'اختر تاريخاً ضمن الفترة وبعد بدء سريان النسخة.', 'Choose a date within the period and on/after this revision’s effective date.', 'Choisissez une date dans la période et après la date d’effet de cette révision.');
              }
              return null;
            },
          ),
          TextFormField(
            key: const ValueKey('f44-goal-manual-actual-value'),
            controller: _actual,
            keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
            decoration: InputDecoration(labelText: _goalText(context, 'القيمة الفعلية', 'Actual value', 'Valeur réelle')),
            validator: (value) => value == null || !RegExp(r'^-?(?:0|[1-9][0-9]{0,11})(?:\.[0-9]{1,8})?$').hasMatch(value.trim())
                ? _goalText(context, 'أدخل قيمة عشرية صالحة.', 'Enter a valid decimal value.', 'Saisissez une valeur décimale valide.')
                : null,
          ),
          TextFormField(
            key: const ValueKey('f44-goal-manual-actual-source-reference'),
            controller: _sourceReference,
            decoration: InputDecoration(labelText: _goalText(context, 'مرجع المصدر (اختياري)', 'Source reference (optional)', 'Référence source (facultatif)')),
            validator: (value) => value != null &&
                    (value.trim().runes.length > 240 ||
                        RegExp(r'[\x00-\x1F\x7F]').hasMatch(value))
                ? _goalText(context, 'المرجع أقصى 240 حرفاً ولا يقبل محارف التحكم.', 'Reference must be at most 240 characters and contain no control characters.', 'La référence doit contenir au maximum 240 caractères et aucun caractère de contrôle.')
                : null,
          ),
          TextFormField(
            key: const ValueKey('f44-goal-manual-actual-note'),
            controller: _note,
            maxLines: 3,
            decoration: InputDecoration(labelText: _goalText(context, 'ملاحظة توثيقية', 'Evidence note', 'Note justificative')),
            validator: (value) => value != null &&
                    (value.contains('\u0000') || value.trim().runes.length > 2000)
                ? _goalText(context, 'الملاحظة تتجاوز 2000 حرف.', 'Note exceeds 2,000 characters.', 'La note dépasse 2 000 caractères.')
                : null,
          ),
        ],
      ),
    ),
    actions: [
      TextButton(onPressed: _saving ? null : () => Navigator.of(context).pop(), child: Text(_goalText(context, 'إلغاء', 'Cancel', 'Annuler'))),
      FilledButton(
        key: const ValueKey('f44-goal-manual-actual-save'),
        onPressed: _saving
            ? null
            : () {
                if (!_form.currentState!.validate()) return;
                setState(() => _saving = true);
                Navigator.of(context).pop(F44GoalManualActualDraft(
                  effectiveOn: _effectiveOn.text.trim(),
                  actual: _actual.text.trim(),
                  sourceReference: _sourceReference.text.trim().isEmpty ? null : _sourceReference.text.trim(),
                  note: _note.text.trim().isEmpty ? null : _note.text.trim(),
                ));
              },
        child: Text(_goalText(context, 'تسجيل', 'Record', 'Enregistrer')),
      ),
    ],
  );
}

class F44ReviewDialog extends StatefulWidget {
  const F44ReviewDialog({super.key, required this.actualId});

  final String actualId;

  @override
  State<F44ReviewDialog> createState() => _F44ReviewDialogState();
}

class _F44ReviewDialogState extends State<F44ReviewDialog> {
  final _form = GlobalKey<FormState>();
  final _note = TextEditingController();
  F44GoalReviewDecision? _decision;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(_goalText(context, 'مراجعة النتيجة', 'Review submitted actual', 'Examiner le résultat soumis')),
    content: Form(
      key: _form,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          DropdownButtonFormField<F44GoalReviewDecision>(
            key: const ValueKey('f44-goal-review-decision'),
            initialValue: _decision,
            decoration: InputDecoration(labelText: _goalText(context, 'القرار', 'Decision', 'Décision')),
            items: [
              DropdownMenuItem(value: F44GoalReviewDecision.approve, child: Text(_goalText(context, 'اعتماد', 'Approve', 'Approuver'))),
              DropdownMenuItem(value: F44GoalReviewDecision.reject, child: Text(_goalText(context, 'رفض', 'Reject', 'Rejeter'))),
            ],
            validator: (value) => value == null ? _goalText(context, 'اختر قراراً.', 'Choose a decision.', 'Choisissez une décision.') : null,
            onChanged: (value) => setState(() => _decision = value),
          ),
          TextFormField(
            key: const ValueKey('f44-goal-review-note'),
            controller: _note,
            maxLines: 4,
            decoration: InputDecoration(labelText: _goalText(context, 'ملاحظة المراجع (اختيارية)', 'Reviewer note (optional)', 'Note du réviseur (facultative)')),
            validator: (value) => value != null &&
                    (value.contains('\u0000') || value.trim().runes.length > 2000)
                ? _goalText(context, 'الملاحظة تتجاوز 2000 حرف.', 'Note exceeds 2,000 characters.', 'La note dépasse 2 000 caractères.')
                : null,
          ),
        ],
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(_goalText(context, 'إلغاء', 'Cancel', 'Annuler'))),
      FilledButton(
        key: const ValueKey('f44-goal-review-confirm'),
        onPressed: () {
          if (!_form.currentState!.validate()) return;
          Navigator.of(context).pop(F44GoalReviewInput(
            actualId: widget.actualId,
            decision: _decision!,
            note: _note.text.trim().isEmpty ? null : _note.text.trim(),
          ));
        },
        child: Text(_goalText(context, 'حفظ القرار', 'Save decision', 'Enregistrer la décision')),
      ),
    ],
  );
}

Widget _errorPane(BuildContext context, String message, VoidCallback retry) => Center(
  child: Padding(
    padding: const EdgeInsets.all(24),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(message, textAlign: TextAlign.center),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          key: const ValueKey('f44-goal-retry'),
          onPressed: retry,
          icon: const Icon(Icons.refresh),
          label: Text(_goalText(context, 'إعادة المحاولة', 'Retry', 'Réessayer')),
        ),
      ],
    ),
  ),
);
