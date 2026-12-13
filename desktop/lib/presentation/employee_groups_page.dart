import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/providers.dart';
import '../data/host_client.dart';

String _groupText(BuildContext context, String ar, String en, String fr) =>
    switch (Localizations.localeOf(context).languageCode) {
      'ar' => ar,
      'fr' => fr,
      _ => en,
    };

class EmployeeGroupsPage extends ConsumerStatefulWidget {
  const EmployeeGroupsPage({required this.company, super.key});

  final Company company;

  @override
  ConsumerState<EmployeeGroupsPage> createState() => _EmployeeGroupsPageState();
}

class _EmployeeGroupsPageState extends ConsumerState<EmployeeGroupsPage> {
  List<EmployeeGroupRecord> _groups = const [];
  List<EmployeeRecord> _employees = const [];
  List<EmployeeGroupAssignment> _assignments = const [];
  String? _employeeId;
  DateTime _effectiveDate = DateUtils.dateOnly(DateTime.now());
  bool _canManage = false;
  bool _loading = true;
  bool _working = false;
  String? _error;

  EmployeeRecord? get _selectedEmployee => _employees
      .where((employee) => employee.id == _employeeId)
      .firstOrNull;

  @override
  void initState() {
    super.initState();
    _load();
  }

  String _date(DateTime value) =>
      '${value.year.toString().padLeft(4, '0')}-'
      '${value.month.toString().padLeft(2, '0')}-'
      '${value.day.toString().padLeft(2, '0')}';

  Future<void> _load() async {
    final token = ref.read(sessionProvider);
    if (token == null) {
      setState(() {
        _loading = false;
        _groups = const [];
        _employees = const [];
        _assignments = const [];
        _error = _groupText(context, 'يلزم تسجيل الدخول.', 'Sign in to continue.', 'Connectez-vous pour continuer.');
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final host = ref.read(hostProvider);
      final groups = await host.employeeGroups(token, widget.company.id);
      final employees = groups.canManage &&
              widget.company.canManageEmployees &&
              widget.company.canReadSensitive
          ? await host.employees(token, widget.company.id)
          : null;
      if (!mounted || ref.read(sessionProvider) != token) return;
      final manageableEmployees = (employees?.items ?? const <EmployeeRecord>[])
          .where((employee) => employee.canManage && employee.canReadSensitive)
          .toList()
        ..sort((a, b) => a.employeeNo.compareTo(b.employeeNo));
      final selected = manageableEmployees.any((e) => e.id == _employeeId)
          ? _employeeId
          : manageableEmployees.firstOrNull?.id;
      setState(() {
        _groups = groups.items;
        _canManage = groups.canManage &&
            widget.company.canManageEmployees &&
            widget.company.canReadSensitive;
        _employees = manageableEmployees;
        _employeeId = selected;
      });
      await _loadAssignments(token, selected);
    } catch (_) {
      if (mounted && ref.read(sessionProvider) == token) {
        setState(() {
          _groups = const [];
          _employees = const [];
          _assignments = const [];
          _error = _groupText(
            context,
            'تعذّر تحميل مجموعات الموظفين.',
            'Could not load employee groups.',
            'Impossible de charger les groupes de salariés.',
          );
        });
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _loadAssignments(String token, String? employeeId) async {
    final employee = _employees.where((row) => row.id == employeeId).firstOrNull;
    if (employee == null) {
      if (mounted) setState(() => _assignments = const []);
      return;
    }
    try {
      final assignments = await ref
          .read(hostProvider)
          .employeeGroupAssignments(token, widget.company.id, employee);
      if (mounted && ref.read(sessionProvider) == token && _employeeId == employeeId) {
        setState(() => _assignments = assignments);
      }
    } catch (_) {
      if (mounted && ref.read(sessionProvider) == token && _employeeId == employeeId) {
        setState(() {
          _assignments = const [];
          _error = _groupText(
            context,
            'تعذّر تحميل سجل العضوية.',
            'Could not load membership history.',
            'Impossible de charger l’historique des adhésions.',
          );
        });
      }
    }
  }

  Future<void> _chooseEmployee(String? id) async {
    if (id == null || id == _employeeId) return;
    final token = ref.read(sessionProvider);
    if (token == null) return;
    setState(() {
      _employeeId = id;
      _assignments = const [];
      _error = null;
    });
    await _loadAssignments(token, id);
  }

  EmployeeGroupAssignment? _latestAssignment(String groupId) {
    final rows = _assignments
        .where((row) => row.employeeGroupId == groupId)
        .toList()
      ..sort((a, b) => a.effectiveFrom.compareTo(b.effectiveFrom));
    return rows.lastOrNull;
  }

  Future<void> _setMembership(EmployeeGroupRecord group, bool active) async {
    final employee = _selectedEmployee;
    final token = ref.read(sessionProvider);
    if (employee == null || token == null || !_canManage || _working) return;
    final day = _date(_effectiveDate);
    final latest = _latestAssignment(group.id);
    if ((latest != null && day.compareTo(latest.effectiveFrom) <= 0) ||
        day.compareTo(employee.hireDate) < 0) {
      setState(() {
        _error = _groupText(
          context,
          'اختر تاريخاً بعد آخر حدث عضوية وفي يوم التوظيف أو بعده.',
          'Choose a date after the latest membership event and on or after the hire date.',
          'Choisissez une date après le dernier événement et à partir de la date d’embauche.',
        );
      });
      return;
    }
    setState(() {
      _working = true;
      _error = null;
    });
    try {
      await ref.read(hostProvider).setEmployeeGroupMembership(
            token,
            widget.company.id,
            employee,
            newOperationId(),
            employeeGroupId: group.id,
            membershipActive: active,
            effectiveFrom: day,
          );
      await _load();
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = _groupText(
            context,
            'تعذّر حفظ العضوية. حدّث البيانات وتحقق من تاريخ السريان.',
            'Could not save membership. Refresh and check the effective date.',
            'Impossible d’enregistrer l’adhésion. Actualisez et vérifiez la date d’effet.',
          );
        });
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _editGroup([EmployeeGroupRecord? group]) async {
    final fields = await showDialog<_EmployeeGroupFields>(
      context: context,
      builder: (_) => _EmployeeGroupDialog(group: group),
    );
    if (fields == null || !mounted) return;
    final token = ref.read(sessionProvider);
    if (token == null) return;
    setState(() {
      _working = true;
      _error = null;
    });
    try {
      if (group == null) {
        await ref.read(hostProvider).createEmployeeGroup(
              token,
              widget.company.id,
              newOperationId(),
              code: fields.code,
              nameAr: fields.nameAr,
              nameEn: fields.nameEn,
              nameFr: fields.nameFr,
            );
      } else {
        await ref.read(hostProvider).updateEmployeeGroup(
              token,
              widget.company.id,
              group,
              newOperationId(),
              code: fields.code,
              nameAr: fields.nameAr,
              nameEn: fields.nameEn,
              nameFr: fields.nameFr,
            );
      }
      await _load();
    } catch (_) {
      if (mounted) {
        setState(() => _error = _groupText(
          context,
          'تعذّر حفظ المجموعة. تحقق من الرمز والأسماء والصلاحيات.',
          'Could not save the group. Check its code, names, and access.',
          'Impossible d’enregistrer le groupe. Vérifiez le code, les noms et les droits.',
        ));
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _archiveGroup(EmployeeGroupRecord group) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(_groupText(context, 'أرشفة المجموعة؟', 'Archive group?', 'Archiver le groupe ?')),
        content: Text(_groupText(
          context,
          'ستبقى أحداث العضوية السابقة محفوظة.',
          'Past membership events will remain in history.',
          'Les événements d’adhésion antérieurs resteront dans l’historique.',
        )),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(_groupText(context, 'إلغاء', 'Cancel', 'Annuler'))),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(_groupText(context, 'أرشفة', 'Archive', 'Archiver'))),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final token = ref.read(sessionProvider);
    if (token == null) return;
    setState(() => _working = true);
    try {
      await ref.read(hostProvider).archiveEmployeeGroup(
            token,
            widget.company.id,
            group,
            newOperationId(),
          );
      await _load();
    } catch (_) {
      if (mounted) setState(() => _error = _groupText(context, 'تعذّرت أرشفة المجموعة.', 'Could not archive the group.', 'Impossible d’archiver le groupe.'));
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _chooseDate() async {
    final value = await showDatePicker(
      context: context,
      initialDate: _effectiveDate,
      firstDate: DateTime(1),
      lastDate: DateTime(9999, 12, 31),
    );
    if (value != null && mounted) {
      setState(() => _effectiveDate = DateUtils.dateOnly(value));
    }
  }

  @override
  Widget build(BuildContext context) {
    final locale = Localizations.localeOf(context).languageCode;
    final membershipGroups = _groups.where((group) {
      return !group.archived ||
          _latestAssignment(group.id)?.membershipActive == true;
    }).toList();
    final employee = _selectedEmployee;
    return Scaffold(
      appBar: AppBar(
        title: Text(_groupText(context, 'مجموعات الموظفين', 'Employee groups', 'Groupes de salariés')),
        actions: [
          IconButton(
            tooltip: _groupText(context, 'تحديث', 'Refresh', 'Actualiser'),
            onPressed: _loading || _working ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(20),
              children: [
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
                  ),
                if (!_canManage)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Text(_groupText(
                      context,
                      'تتطلب إدارة العضويات صلاحية إدارة الموظفين والوصول إلى بياناتهم الحساسة.',
                      'Managing memberships requires employee management and sensitive-data access.',
                      'La gestion des adhésions exige l’accès de gestion et aux données sensibles.',
                    )),
                  ),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Expanded(child: Text(_groupText(context, 'كتالوج المجموعات', 'Group catalogue', 'Catalogue des groupes'), style: Theme.of(context).textTheme.titleLarge)),
                            if (_canManage)
                              FilledButton.icon(
                                key: const ValueKey('employee-groups-add'),
                                onPressed: _working ? null : () => _editGroup(),
                                icon: const Icon(Icons.add),
                                label: Text(_groupText(context, 'إضافة', 'Add', 'Ajouter')),
                              ),
                          ],
                        ),
                        if (_groups.isEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 12),
                            child: Text(_groupText(context, 'لا توجد مجموعات.', 'No employee groups.', 'Aucun groupe de salariés.')),
                          ),
                        for (final group in _groups)
                          ListTile(
                            key: ValueKey('employee-group-${group.id}'),
                            contentPadding: EdgeInsets.zero,
                            leading: Icon(group.archived ? Icons.inventory_2_outlined : Icons.groups_outlined),
                            title: Text(group.name(locale)),
                            subtitle: Text('${group.code} · ${group.archived ? _groupText(context, 'مؤرشفة', 'Archived', 'Archivé') : _groupText(context, 'نشطة', 'Active', 'Actif')}'),
                            trailing: _canManage && !group.archived
                                ? Wrap(
                                    children: [
                                      IconButton(tooltip: _groupText(context, 'تعديل', 'Edit', 'Modifier'), onPressed: _working ? null : () => _editGroup(group), icon: const Icon(Icons.edit_outlined)),
                                      IconButton(tooltip: _groupText(context, 'أرشفة', 'Archive', 'Archiver'), onPressed: _working ? null : () => _archiveGroup(group), icon: const Icon(Icons.archive_outlined)),
                                    ],
                                  )
                                : null,
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(_groupText(context, 'العضويات المؤرخة', 'Dated memberships', 'Adhésions datées'), style: Theme.of(context).textTheme.titleLarge),
                        const SizedBox(height: 10),
                        DropdownButtonFormField<String>(
                          key: const ValueKey('employee-groups-employee'),
                          initialValue: _employees.any((row) => row.id == _employeeId) ? _employeeId : null,
                          isExpanded: true,
                          decoration: InputDecoration(labelText: _groupText(context, 'رقم الموظف', 'Employee number', 'Numéro de salarié')),
                          items: [
                            for (final row in _employees)
                              DropdownMenuItem(value: row.id, child: Text('${row.employeeNo} · ${row.status}')),
                          ],
                          onChanged: _working ? null : _chooseEmployee,
                        ),
                        const SizedBox(height: 8),
                        OutlinedButton.icon(
                          key: const ValueKey('employee-groups-effective-date'),
                          onPressed: _working || !_canManage ? null : _chooseDate,
                          icon: const Icon(Icons.calendar_today_outlined),
                          label: Text('${_groupText(context, 'تاريخ السريان', 'Effective date', 'Date d’effet')}: ${_date(_effectiveDate)}'),
                        ),
                        if (employee == null)
                          Padding(
                            padding: const EdgeInsets.only(top: 12),
                            child: Text(_groupText(
                              context,
                              'لا توجد ملفات موظفين متاحة ضمن صلاحياتك.',
                              'No employee records are available within your access.',
                              'Aucun dossier salarié n’est accessible avec vos droits.',
                            )),
                          ),
                        for (final group in membershipGroups)
                          Builder(builder: (context) {
                            final latest = _latestAssignment(group.id);
                            final isActive = latest?.membershipActive == true;
                            return ListTile(
                              key: ValueKey('employee-group-membership-${group.id}'),
                              contentPadding: EdgeInsets.zero,
                              title: Text(group.name(locale)),
                              subtitle: Text(latest == null
                                  ? _groupText(context, 'لا توجد عضوية مسجلة', 'No membership recorded', 'Aucune adhésion enregistrée')
                                  : '${_groupText(context, isActive ? 'عضوية نشطة' : 'عضوية منتهية', isActive ? 'Active membership' : 'Membership ended', isActive ? 'Adhésion active' : 'Adhésion terminée')} · ${latest.effectiveFrom}${group.archived ? ' · ${_groupText(context, 'مؤرشفة', 'Archived', 'Archivé')}' : ''}'),
                              trailing: _canManage && employee != null &&
                                      (!group.archived || isActive)
                                  ? TextButton(
                                      key: ValueKey('employee-group-membership-toggle-${group.id}'),
                                      onPressed: _working ? null : () => _setMembership(group, !isActive),
                                      child: Text(_groupText(context, isActive ? 'إنهاء' : 'إضافة', isActive ? 'End' : 'Add', isActive ? 'Terminer' : 'Ajouter')),
                                    )
                                  : null,
                            );
                          }),
                        const Divider(),
                        Text(_groupText(context, 'سجل أحداث العضوية', 'Membership event history', 'Historique des événements d’adhésion'), style: Theme.of(context).textTheme.titleMedium),
                        if (_assignments.isEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Text(_groupText(context, 'لا توجد أحداث عضوية.', 'No membership events.', 'Aucun événement d’adhésion.')),
                          ),
                        for (final event in _assignments.reversed)
                          ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            leading: Icon(event.membershipActive ? Icons.person_add_alt_1 : Icons.person_remove_alt_1),
                            title: Text('${event.name(locale)} · ${event.membershipActive ? _groupText(context, 'إضافة', 'Added', 'Ajout') : _groupText(context, 'إنهاء', 'Ended', 'Fin')}'),
                            subtitle: Text('${event.effectiveFrom} · ${event.code}'),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}

class _EmployeeGroupFields {
  const _EmployeeGroupFields(this.code, this.nameAr, this.nameEn, this.nameFr);
  final String code, nameAr, nameEn, nameFr;
}

class _EmployeeGroupDialog extends StatefulWidget {
  const _EmployeeGroupDialog({this.group});
  final EmployeeGroupRecord? group;

  @override
  State<_EmployeeGroupDialog> createState() => _EmployeeGroupDialogState();
}

class _EmployeeGroupDialogState extends State<_EmployeeGroupDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _code;
  late final TextEditingController _ar;
  late final TextEditingController _en;
  late final TextEditingController _fr;

  @override
  void initState() {
    super.initState();
    _code = TextEditingController(text: widget.group?.code ?? '');
    _ar = TextEditingController(text: widget.group?.names['ar'] ?? '');
    _en = TextEditingController(text: widget.group?.names['en'] ?? '');
    _fr = TextEditingController(text: widget.group?.names['fr'] ?? '');
  }

  @override
  void dispose() {
    _code.dispose();
    _ar.dispose();
    _en.dispose();
    _fr.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(_groupText(context, widget.group == null ? 'إضافة مجموعة' : 'تعديل مجموعة', widget.group == null ? 'Add employee group' : 'Edit employee group', widget.group == null ? 'Ajouter un groupe' : 'Modifier le groupe')),
        content: Form(
          key: _formKey,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(controller: _code, maxLength: 20, decoration: InputDecoration(labelText: _groupText(context, 'الرمز *', 'Code *', 'Code *')), validator: (value) => value == null || !RegExp(r'^[A-Za-z0-9_-]{2,20}$').hasMatch(value.trim()) ? _groupText(context, 'استخدم حرفين إلى 20 من A-Z أو 0-9 أو _ أو -.', 'Use 2–20 letters, digits, underscores, or hyphens.', 'Utilisez 2 à 20 lettres, chiffres, tirets ou soulignés.') : null),
                TextFormField(controller: _ar, maxLength: 160, decoration: InputDecoration(labelText: _groupText(context, 'الاسم بالعربية *', 'Arabic name *', 'Nom arabe *')), validator: (value) => value == null || value.trim().isEmpty ? _groupText(context, 'الاسم مطلوب.', 'Name is required.', 'Le nom est obligatoire.') : null),
                TextFormField(controller: _en, maxLength: 160, decoration: InputDecoration(labelText: _groupText(context, 'الاسم بالإنجليزية *', 'English name *', 'Nom anglais *')), validator: (value) => value == null || value.trim().isEmpty ? _groupText(context, 'الاسم مطلوب.', 'Name is required.', 'Le nom est obligatoire.') : null),
                TextFormField(controller: _fr, maxLength: 160, decoration: InputDecoration(labelText: _groupText(context, 'الاسم بالفرنسية *', 'French name *', 'Nom français *')), validator: (value) => value == null || value.trim().isEmpty ? _groupText(context, 'الاسم مطلوب.', 'Name is required.', 'Le nom est obligatoire.') : null),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(_groupText(context, 'إلغاء', 'Cancel', 'Annuler'))),
          FilledButton(onPressed: () { if (_formKey.currentState!.validate()) { Navigator.pop(context, _EmployeeGroupFields(_code.text.trim().toUpperCase(), _ar.text.trim(), _en.text.trim(), _fr.text.trim())); } }, child: Text(_groupText(context, 'حفظ', 'Save', 'Enregistrer'))),
        ],
      );
}
