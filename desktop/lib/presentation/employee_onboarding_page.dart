import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/providers.dart';
import '../data/employee_onboarding_client.dart';
import '../data/host_client.dart';

String _onboardingText(BuildContext context, String ar, String en, String fr) =>
    switch (Localizations.localeOf(context).languageCode) {
      'ar' => ar,
      'fr' => fr,
      _ => en,
    };

class EmployeeOnboardingPage extends ConsumerStatefulWidget {
  const EmployeeOnboardingPage({
    required this.company,
    this.client,
    super.key,
  });

  final Company company;
  final EmployeeOnboardingClient? client;

  @override
  ConsumerState<EmployeeOnboardingPage> createState() =>
      _EmployeeOnboardingPageState();
}

class _EmployeeOnboardingPageState
    extends ConsumerState<EmployeeOnboardingPage> {
  final _name = TextEditingController();
  final _stepTitle = TextEditingController();
  final List<TextEditingController> _steps = [TextEditingController()];
  List<Map<String, dynamic>> _templates = const [];
  List<Map<String, dynamic>> _onboardings = const [];
  List<Map<String, dynamic>> _employees = const [];
  List<Map<String, dynamic>> _branches = const [];
  Map<String, dynamic>? _editing;
  String? _branchId;
  Object? _error;
  bool _loading = true;
  bool _saving = false;
  bool _starting = false;

  EmployeeOnboardingClient get _client =>
      widget.client ?? EmployeeOnboardingClient(ref.read(hostProvider));
  bool get _canManage =>
      widget.company.canManageEmployees && widget.company.canReadSensitive;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _name.dispose();
    _stepTitle.dispose();
    for (final controller in _steps) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    if (!_canManage) {
      setState(() {
        _loading = false;
        _error = const HostError(ApiFailure.forbidden);
        _templates = const [];
        _employees = const [];
        _branches = const [];
      });
      return;
    }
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
      final templates = await _client.listTemplates(token, widget.company.id);
      final onboardings = await _client.listOnboardings(token, widget.company.id);
      final directory = await _client.listDirectory(token, widget.company.id);
      if (!mounted || ref.read(sessionProvider) != token) return;
      setState(() {
        _templates = templates;
        _onboardings = onboardings;
        _employees = (directory['employees'] as List? ?? const [])
            .map((row) => Map<String, dynamic>.from(row as Map))
            .where((row) => row['status'] == 'active' && row['archived_at'] == null)
            .toList();
        _branches = (directory['branches'] as List? ?? const [])
            .map((row) => Map<String, dynamic>.from(row as Map))
            .toList();
      });
    } catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _errorText(Object? error) => switch (error) {
    HostError(reason: ApiFailure.unauthorized) => _onboardingText(
        context, 'يلزم تسجيل الدخول مجدداً.', 'Sign in to continue.', 'Connectez-vous pour continuer.'),
    HostError(reason: ApiFailure.forbidden) => _onboardingText(
        context, 'لا تملك صلاحية إدارة الإعدادات أو الموظفين في هذا النطاق.',
        'You do not have permission for this company or branch.',
        'Vous n’avez pas accès à cette entreprise ou agence.'),
    HostError(reason: ApiFailure.conflict) => _onboardingText(
        context, 'تغيرت البيانات أو لم يعد الموظف أو القالب متاحاً. حدّث القائمة.',
        'The record changed or is unavailable. Refresh the list.',
        'Les données ont changé ou ne sont plus disponibles. Actualisez la liste.'),
    _ => _onboardingText(
        context, 'تعذر إكمال العملية. حاول مرة أخرى.',
        'The operation could not be completed. Try again.',
        'Impossible de terminer l’opération. Réessayez.'),
  };

  String _branchName(Map<String, dynamic> branch) =>
      (branch['name_${Localizations.localeOf(context).languageCode}'] as String?) ??
      (branch['name_en'] as String?) ?? (branch['code'] as String?) ??
      (branch['id'] as String? ?? '');

  String _employeeName(Map<String, dynamic> employee) =>
      '${employee['employee_no'] ?? ''} · ${employee['id'] ?? ''}';

  void _edit(Map<String, dynamic> template) {
    final rows = (template['steps'] as List? ?? const [])
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
    for (final controller in _steps) {
      controller.dispose();
    }
    _steps
      ..clear()
      ..addAll(rows.map((row) => TextEditingController(text: row['title'] as String? ?? '')));
    if (_steps.isEmpty) _steps.add(TextEditingController());
    setState(() {
      _editing = template;
      _name.text = template['name'] as String? ?? '';
      _branchId = template['branch_id'] as String?;
    });
  }

  void _newTemplate() {
    for (final controller in _steps) {
      controller.dispose();
    }
    setState(() {
      _editing = null;
      _name.clear();
      _branchId = null;
      _steps
        ..clear()
        ..add(TextEditingController());
    });
  }

  Future<void> _saveTemplate() async {
    if (!_canManage) return;
    final token = ref.read(sessionProvider);
    if (token == null) {
      setState(() => _error = const HostError(ApiFailure.unauthorized));
      return;
    }
    final stepRows = _steps.map((controller) => {'title': controller.text.trim()}).toList();
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final template = _editing;
      if (template == null) {
        await _client.createTemplate(
          token: token,
          companyId: widget.company.id,
          operationId: newEmployeeOnboardingOperationId(),
          name: _name.text.trim(),
          branchId: _branchId,
          steps: stepRows,
        );
      } else {
        await _client.updateTemplate(
          token: token,
          companyId: widget.company.id,
          templateId: template['id'] as String,
          operationId: newEmployeeOnboardingOperationId(),
          expectedVersion: template['version'] as int,
          name: _name.text.trim(),
          branchId: template['branch_id'] as String?,
          steps: stepRows,
        );
      }
      if (!mounted) return;
      _newTemplate();
      await _load();
    } catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _archive(Map<String, dynamic> template) async {
    if (!_canManage) return;
    final token = ref.read(sessionProvider);
    if (token == null) {
      setState(() => _error = const HostError(ApiFailure.unauthorized));
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await _client.archiveTemplate(
        token: token,
        companyId: widget.company.id,
        templateId: template['id'] as String,
        operationId: newEmployeeOnboardingOperationId(),
        expectedVersion: template['version'] as int,
      );
      if (!mounted) return;
      if (_editing?['id'] == template['id']) _newTemplate();
      await _load();
    } catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _start(Map<String, dynamic> template) async {
    if (!_canManage) return;
    if (_employees.isEmpty) {
      setState(() => _error = const FormatException('No eligible employee is available.'));
      return;
    }
    final targetById = {for (final row in _employees) row['id'] as String: row};
    final templateBranchId = template['branch_id'] as String?;
    final eligibleTargets = _employees
        .where((row) => templateBranchId == null || row['branch_id'] == templateBranchId)
        .toList();
    if (eligibleTargets.isEmpty) {
      setState(() => _error = const FormatException('No eligible employee is available for this template.'));
      return;
    }
    String? employeeId;
    final templateSteps = (template['steps'] as List? ?? const [])
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
    final assignees = List<String?>.filled(templateSteps.length, null);
    Object? dialogError;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, refreshDialog) {
          final target = employeeId == null ? null : targetById[employeeId];
          final branch = target?['branch_id'];
          final eligible = _employees.where((row) => row['branch_id'] == branch).toList();
          return AlertDialog(
            title: Text(_onboardingText(context, 'بدء قائمة مباشرة', 'Start onboarding', 'Démarrer l’intégration')),
            content: SizedBox(
              width: 520,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    DropdownButtonFormField<String>(
                      key: const ValueKey('onboarding-employee'),
                      value: eligibleTargets.any((row) => row['id'] == employeeId)
                          ? employeeId
                          : null,
                      decoration: InputDecoration(labelText: _onboardingText(context, 'الموظف', 'Employee', 'Employé')),
                      items: [
                        for (final row in eligibleTargets)
                          DropdownMenuItem(value: row['id'] as String, child: Text(_employeeName(row))),
                      ],
                      onChanged: (value) => refreshDialog(() {
                        employeeId = value;
                        final selectedBranch = value == null
                            ? null
                            : targetById[value]?['branch_id'];
                        final newEligible = _employees
                            .where((row) => row['branch_id'] == selectedBranch)
                            .toList();
                        for (var index = 0; index < assignees.length; index++) {
                          if (!newEligible.any((row) => row['id'] == assignees[index])) {
                            assignees[index] = null;
                          }
                        }
                      }),
                    ),
                    const SizedBox(height: 12),
                    for (var index = 0; index < templateSteps.length; index++)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: DropdownButtonFormField<String>(
                          key: ValueKey('onboarding-assignee-$index'),
                          value: eligible.any((row) => row['id'] == assignees[index])
                              ? assignees[index]
                              : null,
                          decoration: InputDecoration(
                            labelText: '${_onboardingText(context, 'المسؤول', 'Responsible employee', 'Responsable')} · ${templateSteps[index]['title']}',
                          ),
                          items: [
                            for (final row in eligible)
                              DropdownMenuItem(value: row['id'] as String, child: Text(_employeeName(row))),
                          ],
                          onChanged: employeeId == null
                              ? null
                              : (value) => refreshDialog(() => assignees[index] = value),
                        ),
                      ),
                    if (dialogError != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(_errorText(dialogError), style: TextStyle(color: Theme.of(context).colorScheme.error)),
                      ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: Text(_onboardingText(context, 'إلغاء', 'Cancel', 'Annuler')),
              ),
              FilledButton(
                key: const ValueKey('onboarding-start'),
                onPressed: employeeId == null || assignees.any((id) => id == null) || _starting
                    ? null
                    : () async {
                        final token = ref.read(sessionProvider);
                        if (token == null) {
                          refreshDialog(() => dialogError = const HostError(ApiFailure.unauthorized));
                          return;
                        }
                        refreshDialog(() => _starting = true);
                        try {
                          await _client.startForEmployee(
                            token: token,
                            companyId: widget.company.id,
                            employeeId: employeeId!,
                            operationId: newEmployeeOnboardingOperationId(),
                            templateId: template['id'] as String,
                            employeeVersion: targetById[employeeId]!['version'] as int,
                            templateVersion: template['version'] as int,
                            responsibleEmployeeIds: assignees.cast<String>(),
                          );
                          if (!dialogContext.mounted) return;
                          Navigator.pop(dialogContext);
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                              content: Text(_onboardingText(context, 'بدأت قائمة المباشرة.', 'Onboarding started.', 'L’intégration a commencé.')),
                            ));
                            await _load();
                          }
                        } catch (error) {
                          refreshDialog(() => dialogError = error);
                        } finally {
                          if (dialogContext.mounted) refreshDialog(() => _starting = false);
                        }
                      },
                child: Text(_onboardingText(context, 'بدء', 'Start onboarding', 'Démarrer')),
              ),
            ],
          );
        },
      ),
    );
  }

  bool _allExpectedTasksComplete(Map<String, dynamic> onboarding) {
    final expected = onboarding['expected_task_count'];
    final rawTasks = onboarding['tasks'];
    if (expected is! int || expected < 1 || rawTasks is! List ||
        rawTasks.length != expected) {
      return false;
    }
    return rawTasks.every((raw) =>
        raw is Map && Map<String, dynamic>.from(raw)['status'] == 'completed');
  }

  String _taskStatusText(String status) => switch (status) {
    'pending' => _onboardingText(context, 'معلّقة', 'Pending', 'En attente'),
    'in_progress' => _onboardingText(context, 'قيد التنفيذ', 'In progress', 'En cours'),
    'completed' => _onboardingText(context, 'مكتملة', 'Completed', 'Terminée'),
    _ => _onboardingText(context, 'غير متاحة', 'Unavailable', 'Indisponible'),
  };

  Future<void> _transitionTask(
    Map<String, dynamic> onboarding,
    Map<String, dynamic> task,
    String status,
  ) async {
    if (!_canManage) return;
    final token = ref.read(sessionProvider);
    if (token == null) {
      setState(() => _error = const HostError(ApiFailure.unauthorized));
      return;
    }
    setState(() { _saving = true; _error = null; });
    try {
      await _client.transitionTask(
        token: token,
        companyId: widget.company.id,
        onboardingId: onboarding['id'] as String,
        taskId: task['id'] as String,
        operationId: newEmployeeOnboardingOperationId(),
        expectedVersion: task['version'] as int,
        status: status,
      );
      if (!mounted) return;
      await _load();
    } catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _completeOnboarding(Map<String, dynamic> onboarding) async {
    if (!_canManage ||
        onboarding['status'] != 'started' ||
        !_allExpectedTasksComplete(onboarding)) return;
    final token = ref.read(sessionProvider);
    if (token == null) {
      setState(() => _error = const HostError(ApiFailure.unauthorized));
      return;
    }
    setState(() { _saving = true; _error = null; });
    try {
      await _client.completeOnboarding(
        token: token,
        companyId: widget.company.id,
        onboardingId: onboarding['id'] as String,
        operationId: newEmployeeOnboardingOperationId(),
        expectedVersion: onboarding['version'] as int,
      );
      if (!mounted) return;
      await _load();
    } catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(_onboardingText(context, 'إعداد قوائم المباشرة', 'Onboarding templates', 'Modèles d’intégration')),
      actions: [IconButton(onPressed: _loading ? null : _load, icon: const Icon(Icons.refresh), tooltip: _onboardingText(context, 'تحديث', 'Refresh', 'Actualiser'))],
    ),
    body: !_canManage
        ? Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(_errorText(const HostError(ApiFailure.forbidden))),
            ),
          )
        : _loading
        ? const Center(child: CircularProgressIndicator())
        : RefreshIndicator(
            onRefresh: _load,
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (_error != null)
                  Card(
                    color: Theme.of(context).colorScheme.errorContainer,
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Text(_errorText(_error)),
                    ),
                  ),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(_editing == null
                            ? _onboardingText(context, 'قالب جديد', 'New template', 'Nouveau modèle')
                            : _onboardingText(context, 'تعديل القالب', 'Edit template', 'Modifier le modèle'),
                          style: Theme.of(context).textTheme.titleLarge),
                        const SizedBox(height: 12),
                        TextField(
                          key: const ValueKey('onboarding-template-name'),
                          controller: _name,
                          maxLength: 120,
                          decoration: InputDecoration(labelText: _onboardingText(context, 'اسم القالب', 'Template name', 'Nom du modèle')),
                        ),
                        DropdownButtonFormField<String?>(
                          key: const ValueKey('onboarding-template-branch'),
                          value: _branchId,
                          decoration: InputDecoration(labelText: _onboardingText(context, 'النطاق', 'Branch (optional)', 'Agence (facultatif)')),
                          items: [
                            DropdownMenuItem<String?>(
                              value: null,
                              child: Text(_onboardingText(context, 'كل الشركة', 'Entire company', 'Toute l’entreprise')),
                            ),
                            for (final branch in _branches)
                              DropdownMenuItem<String?>(
                                value: branch['id'] as String,
                                child: Text(_branchName(branch)),
                              ),
                          ],
                          onChanged: _editing == null ? (value) => setState(() => _branchId = value) : null,
                        ),
                        const SizedBox(height: 12),
                        for (var index = 0; index < _steps.length; index++)
                          Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  key: ValueKey('onboarding-task-title-$index'),
                                  controller: _steps[index],
                                  maxLength: 200,
                                  decoration: InputDecoration(
                                    labelText: '${_onboardingText(context, 'المهمة', 'Task title', 'Tâche')} ${index + 1}',
                                  ),
                                ),
                              ),
                              IconButton(
                                tooltip: _onboardingText(context, 'حذف المهمة', 'Remove task', 'Supprimer la tâche'),
                                onPressed: _steps.length <= 1
                                    ? null
                                    : () => setState(() {
                                          _steps.removeAt(index).dispose();
                                        }),
                                icon: const Icon(Icons.remove_circle_outline),
                              ),
                            ],
                          ),
                        Wrap(
                          spacing: 8,
                          children: [
                            OutlinedButton.icon(
                              key: const ValueKey('onboarding-add-task'),
                              onPressed: _steps.length >= 100
                                  ? null
                                  : () => setState(() => _steps.add(TextEditingController())),
                              icon: const Icon(Icons.add),
                              label: Text(_onboardingText(context, 'إضافة مهمة', 'Add task', 'Ajouter une tâche')),
                            ),
                            FilledButton.icon(
                              key: const ValueKey('onboarding-save-template'),
                              onPressed: _saving ? null : _saveTemplate,
                              icon: const Icon(Icons.save_outlined),
                              label: Text(_onboardingText(context, 'حفظ القالب', 'Save template', 'Enregistrer le modèle')),
                            ),
                            if (_editing != null)
                              TextButton(
                                onPressed: _saving ? null : _newTemplate,
                                child: Text(_onboardingText(context, 'إلغاء التعديل', 'Cancel edit', 'Annuler la modification')),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Text(_onboardingText(context, 'القوالب المتاحة', 'Available templates', 'Modèles disponibles'), style: Theme.of(context).textTheme.titleLarge),
                for (final template in _templates)
                  Card(
                    child: ExpansionTile(
                      title: Text(template['name'] as String? ?? ''),
                      subtitle: Text('${_onboardingText(context, 'الإصدار', 'Version', 'Version')} ${template['version']} · ${template['branch_id'] == null ? _onboardingText(context, 'كل الشركة', 'Company-wide', 'Toute l’entreprise') : template['branch_id']}'),
                      children: [
                        for (final step in template['steps'] as List? ?? const [])
                          ListTile(
                            dense: true,
                            leading: const Icon(Icons.checklist),
                            title: Text(Map<String, dynamic>.from(step as Map)['title'] as String? ?? ''),
                          ),
                        ButtonBar(
                          children: [
                            TextButton.icon(
                              onPressed: _saving ? null : () => _edit(template),
                              icon: const Icon(Icons.edit_outlined),
                              label: Text(_onboardingText(context, 'تعديل', 'Edit', 'Modifier')),
                            ),
                            TextButton.icon(
                              key: ValueKey('onboarding-archive-${template['id']}'),
                              onPressed: _saving ? null : () => _archive(template),
                              icon: const Icon(Icons.archive_outlined),
                              label: Text(_onboardingText(context, 'أرشفة', 'Archive', 'Archiver')),
                            ),
                            FilledButton.icon(
                              onPressed: _starting ? null : () => _start(template),
                              icon: const Icon(Icons.play_arrow),
                              label: Text(_onboardingText(context, 'بدء لموظف', 'Start for employee', 'Démarrer pour un employé')),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                if (_templates.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 24),
                    child: Center(
                      child: Text(_onboardingText(
                        context,
                        'لا توجد قوالب بعد.',
                        'No onboarding templates yet.',
                        'Aucun modèle pour le moment.',
                      )),
                    ),
                  ),
                const SizedBox(height: 16),
                Text(_onboardingText(context, 'متابعة قوائم المباشرة', 'Onboarding follow-up', 'Suivi des intégrations'), style: Theme.of(context).textTheme.titleLarge),
                for (final onboarding in _onboardings)
                  Card(
                    key: ValueKey('onboarding-instance-${onboarding['id']}'),
                    child: ExpansionTile(
                      title: Text(_employeeName({
                        'employee_no': onboarding['employee_no'],
                        'id': onboarding['employee_id'],
                      })),
                      subtitle: Text('${_onboardingText(context, 'الحالة', 'Status', 'Statut')}: ${onboarding['status']} · ${_onboardingText(context, 'الإصدار', 'Version', 'Version')} ${onboarding['version']}'),
                      children: [
                        for (final rawTask in onboarding['tasks'] as List? ?? const [])
                          Builder(builder: (context) {
                            final task = Map<String, dynamic>.from(rawTask as Map);
                            final status = task['status'] as String? ?? '';
                            final nextStatus = status == 'pending'
                                ? 'in_progress'
                                : status == 'in_progress' ? 'completed' : null;
                            return ListTile(
                              title: Text(task['title'] as String? ?? ''),
                              subtitle: Text(_taskStatusText(status)),
                              trailing: nextStatus == null
                                  ? null
                                  : TextButton(
                                      key: ValueKey('onboarding-task-${nextStatus == 'in_progress' ? 'in-progress' : 'complete'}-${task['id']}'),
                                      onPressed: _saving ? null : () => _transitionTask(onboarding, task, nextStatus),
                                      child: Text(nextStatus == 'in_progress'
                                          ? _onboardingText(context, 'بدء المهمة', 'Start task', 'Démarrer la tâche')
                                          : _onboardingText(context, 'إكمال المهمة', 'Complete task', 'Terminer la tâche')),
                                    ),
                            );
                          }),
                        if (onboarding['status'] == 'started' && _allExpectedTasksComplete(onboarding))
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: FilledButton.icon(
                              key: ValueKey('onboarding-complete-${onboarding['id']}'),
                              onPressed: _saving ? null : () => _completeOnboarding(onboarding),
                              icon: const Icon(Icons.done_all),
                              label: Text(_onboardingText(context, 'إنهاء قائمة المباشرة', 'Complete onboarding', 'Terminer l’intégration')),
                            ),
                          ),
                      ],
                    ),
                  ),
                if (_onboardings.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: Center(child: Text(_onboardingText(context, 'لا توجد قوائم مباشرة قيد المتابعة.', 'No onboarding processes to follow up.', 'Aucun processus d’intégration à suivre.'))),
                  ),
              ],
            ),
          ),
  );
}
