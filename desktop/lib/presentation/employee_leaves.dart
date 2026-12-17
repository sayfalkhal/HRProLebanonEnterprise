import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/providers.dart';
import '../data/branch_record.dart';
import '../data/host_client.dart';

String _leaveText(BuildContext context, String ar, String en, String fr) =>
    switch (Localizations.localeOf(context).languageCode) {
      'ar' => ar,
      'fr' => fr,
      _ => en,
    };

class EmployeeLeavesPage extends ConsumerStatefulWidget {
  const EmployeeLeavesPage({required this.company, super.key});
  final Company company;

  @override
  ConsumerState<EmployeeLeavesPage> createState() => _EmployeeLeavesPageState();
}

class _EmployeeLeavesPageState extends ConsumerState<EmployeeLeavesPage> {
  List<EmployeeRecord> _employees = [];
  EmployeeRecord? _selected;
  List<Map<String, dynamic>> _leaves = [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadEmployees();
  }

  Future<void> _loadEmployees() async {
    final token = ref.read(sessionProvider);
    if (token == null) {
      if (!mounted) return;
      setState(() {
        _employees = [];
        _selected = null;
        _leaves = [];
        _loading = false;
        _error = null;
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final directory = await ref
          .read(hostProvider)
          .employees(token, widget.company.id);
      if (!mounted) return;
      setState(() {
        _employees = directory.items;
        _selected = directory.items.isEmpty ? null : directory.items.first;
      });
      if (_selected?.canReadSensitive == true) {
        await _loadLeaves(_selected!);
      } else {
        setState(() {
          _leaves = [];
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = _leaveText(
            context,
            'تعذّر تحميل قائمة الموظفين.',
            'Could not load the employee list.',
            'Impossible de charger la liste du personnel.',
          );
          _loading = false;
        });
      }
    }
    if (mounted && (_selected?.canReadSensitive != true || _selected == null)) {
      setState(() => _loading = false);
    }
  }

  Future<void> _loadLeaves(EmployeeRecord employee) async {
    final token = ref.read(sessionProvider);
    if (mounted && _selected?.id == employee.id) {
      setState(() {
        _leaves = [];
        _loading = true;
        _error = null;
      });
    }
    if (token == null || !employee.canReadSensitive) {
      if (mounted && _selected?.id == employee.id) {
        setState(() => _loading = false);
      }
      return;
    }
    try {
      final rows = await ref
          .read(hostProvider)
          .employeeLeaves(token, widget.company.id, employee);
      if (mounted && _selected?.id == employee.id) {
        setState(() => _leaves = rows);
      }
    } catch (_) {
      if (mounted && _selected?.id == employee.id) {
        setState(
          () => _error = _leaveText(
            context,
            'تعذّر تحميل الإجازات. تحقق من صلاحية قراءة البيانات الحساسة.',
            'Could not load leave requests. Check sensitive-data access.',
            'Impossible de charger les demandes. Vérifiez l’accès aux données sensibles.',
          ),
        );
      }
    } finally {
      if (mounted && _selected?.id == employee.id) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _requestLeave() async {
    final employee = _selected;
    if (employee == null ||
        !employee.canManage ||
        !employee.canReadSensitive) {
      return;
    }
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => EmployeeLeaveDialog(
        company: widget.company,
        employee: employee,
      ),
    );
    if (saved == true && mounted) await _loadLeaves(employee);
  }

  Future<void> _decide(Map<String, dynamic> leave, String status) async {
    final employee = _selected;
    final token = ref.read(sessionProvider);
    if (employee == null ||
        token == null ||
        !employee.canManage ||
        !employee.canReadSensitive) {
      return;
    }
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          status == 'approved'
              ? _leaveText(context, 'الموافقة على الإجازة', 'Approve leave', 'Approuver le congé')
              : _leaveText(context, 'رفض طلب الإجازة', 'Reject leave', 'Refuser le congé'),
        ),
        content: Text(
          _leaveText(
            context,
            'سيُحفظ القرار في سجل التدقيق.',
            'This decision will be recorded in the audit history.',
            'La décision sera enregistrée dans l’audit.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(_leaveText(context, 'إلغاء', 'Cancel', 'Annuler')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(
              status == 'approved'
                  ? _leaveText(context, 'موافقة', 'Approve', 'Approuver')
                  : _leaveText(context, 'رفض', 'Reject', 'Refuser'),
            ),
          ),
        ],
      ),
    );
    if (accepted != true) return;
    try {
      await ref
          .read(hostProvider)
          .setEmployeeLeaveStatus(
            token,
            widget.company.id,
            employee,
            leave,
            newOperationId(),
            status,
          );
      if (mounted) await _loadLeaves(employee);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _leaveText(
                context,
                'تعذّر حفظ القرار؛ ربما تغيّر الطلب أو الصلاحية.',
                'Could not save the decision. The request may have changed or access may be missing.',
                'Impossible d’enregistrer la décision. La demande ou les accès ont peut-être changé.',
              ),
            ),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final employee = _selected;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          _leaveText(context, 'الإجازات والغياب', 'Leaves and absences', 'Congés et absences'),
        ),
        actions: [
          IconButton(
            tooltip: _leaveText(context, 'تحديث', 'Refresh', 'Actualiser'),
            onPressed: _loadEmployees,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, bounds) {
          final padding = bounds.maxWidth >= 900 ? 32.0 : 16.0;
          return ListView(
            padding: EdgeInsets.all(padding),
            children: [
              Text(
                _leaveText(
                  context,
                  'طلبات الإجازة لكل موظف مع تسجيل الموافقات والقرارات.',
                  'Leave requests by employee, with recorded approvals and decisions.',
                  'Demandes de congé par employé et décisions consignées.',
                ),
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 16),
              if (_employees.isNotEmpty)
                Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<EmployeeRecord>(
                        initialValue: employee,
                        decoration: InputDecoration(
                          labelText: _leaveText(context, 'الموظف', 'Employee', 'Employé'),
                        ),
                        items: [
                          for (final item in _employees)
                            DropdownMenuItem(
                              value: item,
                              child: Text(
                                '${item.employeeNo}${item.personal?['first_name'] == null ? '' : ' · ${item.personal!['first_name']} ${item.personal!['last_name'] ?? ''}'}',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                        onChanged: (value) {
                          if (value != null) {
                            setState(() {
                              _selected = value;
                              _leaves = [];
                              _error = null;
                              _loading = true;
                            });
                            _loadLeaves(value);
                          }
                        },
                      ),
                    ),
                    const SizedBox(width: 12),
                    FilledButton.icon(
                      onPressed: employee == null ||
                              !employee.canManage ||
                              !employee.canReadSensitive
                          ? null
                          : _requestLeave,
                      icon: const Icon(Icons.add),
                      label: Text(_leaveText(context, 'طلب إجازة', 'New request', 'Nouvelle demande')),
                    ),
                  ],
                )
              else if (!_loading)
                Text(_leaveText(context, 'لا يوجد موظفون متاحون.', 'No employees are available.', 'Aucun employé disponible.')),
              if (employee != null &&
                  !employee.canReadSensitive &&
                  !_loading)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    _leaveText(
                      context,
                      'تحتاج إلى صلاحية قراءة البيانات الحساسة لعرض طلبات الإجازة.',
                      'Sensitive-data permission is required to view leave requests.',
                      'L’accès aux données sensibles est requis pour consulter les demandes.',
                    ),
                    style: TextStyle(color: colors.error),
                  ),
                ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Card(child: Padding(padding: const EdgeInsets.all(16), child: Text(_error!))),
                ),
              if (_loading)
                const Padding(
                  padding: EdgeInsets.all(32),
                  child: Center(child: CircularProgressIndicator()),
                ),
              if (!_loading &&
                  _error == null &&
                  _leaves.isEmpty &&
                  employee?.canReadSensitive == true)
                Padding(
                  padding: const EdgeInsets.only(top: 16),
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Text(_leaveText(context, 'لا توجد طلبات إجازة مسجلة لهذا الموظف.', 'No leave requests are recorded for this employee.', 'Aucune demande de congé pour cet employé.')),
                    ),
                  ),
                ),
              for (final leave in _leaves)
                _LeaveCard(
                  leave: leave,
                  canManage: employee?.canManage == true &&
                      employee?.canReadSensitive == true,
                  onDecision: (status) => _decide(leave, status),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _LeaveCard extends StatelessWidget {
  const _LeaveCard({required this.leave, required this.canManage, required this.onDecision});
  final Map<String, dynamic> leave;
  final bool canManage;
  final ValueChanged<String> onDecision;

  @override
  Widget build(BuildContext context) {
    final status = leave['status'] as String? ?? 'pending';
    final type = switch (leave['leave_type']) {
      'annual' => _leaveText(context, 'سنوية', 'Annual', 'Annuel'),
      'sick' => _leaveText(context, 'مرضية', 'Sick', 'Maladie'),
      'unpaid' => _leaveText(context, 'من دون أجر', 'Unpaid', 'Sans solde'),
      'personal' => _leaveText(context, 'شخصية', 'Personal', 'Personnel'),
      'compensatory' => _leaveText(context, 'تعويضية', 'Compensatory', 'Compensatoire'),
      _ => _leaveText(context, 'أخرى', 'Other', 'Autre'),
    };
    final state = switch (status) {
      'approved' => _leaveText(context, 'موافق عليها', 'Approved', 'Approuvé'),
      'rejected' => _leaveText(context, 'مرفوضة', 'Rejected', 'Refusé'),
      'cancelled' => _leaveText(context, 'ملغاة', 'Cancelled', 'Annulé'),
      _ => _leaveText(context, 'بانتظار القرار', 'Pending', 'En attente'),
    };
    final details = Map<String, dynamic>.from(leave['details'] as Map? ?? const {});
    final note = details['note'] as String? ?? '';
    return Card(
      margin: const EdgeInsets.only(top: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              runSpacing: 8,
              children: [
                Text(type, style: Theme.of(context).textTheme.titleMedium),
                Chip(label: Text(state)),
              ],
            ),
            const SizedBox(height: 4),
            Text('${leave['starts_on']}  —  ${leave['ends_on']}', textDirection: TextDirection.ltr),
            if (leave['leave_type'] == 'compensatory' &&
                details['requested_minutes'] is int)
              Text(
                '${details['requested_minutes']} ${_leaveText(context, 'دقيقة', 'minutes', 'minutes')}',
                textDirection: TextDirection.ltr,
              ),
            if (note.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(note),
            ],
            if (canManage && status == 'pending') ...[
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                children: [
                  FilledButton.icon(
                    onPressed: () => onDecision('approved'),
                    icon: const Icon(Icons.check),
                    label: Text(_leaveText(context, 'موافقة', 'Approve', 'Approuver')),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => onDecision('rejected'),
                    icon: const Icon(Icons.close),
                    label: Text(_leaveText(context, 'رفض', 'Reject', 'Refuser')),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class EmployeeLeaveDialog extends ConsumerStatefulWidget {
  const EmployeeLeaveDialog({required this.company, required this.employee, super.key});
  final Company company;
  final EmployeeRecord employee;

  @override
  ConsumerState<EmployeeLeaveDialog> createState() => _EmployeeLeaveDialogState();
}

class _EmployeeLeaveDialogState extends ConsumerState<EmployeeLeaveDialog> {
  final _form = GlobalKey<FormState>();
  final _note = TextEditingController();
  String _type = 'annual';
  final _requestedMinutes = TextEditingController();
  DateTime? _starts;
  DateTime? _ends;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _note.dispose();
    _requestedMinutes.dispose();
    super.dispose();
  }

  String _date(DateTime? value) => value == null
      ? _leaveText(context, 'اختر تاريخاً', 'Choose a date', 'Choisir une date')
      : '${value.year.toString().padLeft(4, '0')}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';

  int? get _requestedDays {
    if (_starts == null || _ends == null || _ends!.isBefore(_starts!)) return null;
    return _ends!.difference(_starts!).inDays + 1;
  }

  Future<void> _pickDate(bool start) async {
    final initial = (start ? _starts : _ends) ?? DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(1950),
      lastDate: DateTime(2100, 12, 31),
    );
    if (picked != null) {
      setState(() {
        if (start) {
          _starts = picked;
        } else {
          _ends = picked;
        }
        _error = null;
      });
    }
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    if (_starts == null || _ends == null) {
      setState(() => _error = _leaveText(context, 'اختر تاريخي البداية والنهاية.', 'Choose start and end dates.', 'Choisissez les dates de début et de fin.'));
      return;
    }
    if (_ends!.isBefore(_starts!)) {
      setState(() => _error = _leaveText(context, 'تاريخ النهاية يجب ألا يسبق البداية.', 'The end date must not be before the start date.', 'La fin ne peut pas précéder le début.'));
      return;
    }
    final requestedMinutes = _type == 'compensatory'
        ? int.tryParse(_requestedMinutes.text.trim())
        : null;
    if (_type == 'compensatory' &&
        (requestedMinutes == null || requestedMinutes < 1)) {
      setState(() => _error = _leaveText(
        context,
        'أدخل عدداً صحيحاً موجباً من الدقائق.',
        'Enter a positive whole number of minutes.',
        'Saisissez un nombre entier positif de minutes.',
      ));
      return;
    }
    final token = ref.read(sessionProvider);
    if (token == null) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref.read(hostProvider).addEmployeeLeave(
        token,
        widget.company.id,
        widget.employee,
        newOperationId(),
        {
          'leave_type': _type,
          'starts_on': _date(_starts),
          'ends_on': _date(_ends),
          'details': {
            'note': _note.text.trim(),
            if (requestedMinutes != null)
              'requested_minutes': requestedMinutes,
          },
        },
      );
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (mounted) setState(() => _error = _leaveText(context, 'تعذّر حفظ الطلب. تحقق من الصلاحيات وتواريخ طلبات هذا الموظف.', 'Could not save the request. Check access and the employee’s existing leave dates.', 'Impossible d’enregistrer. Vérifiez les accès et les dates déjà demandées.'));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(_leaveText(context, 'طلب إجازة', 'New leave request', 'Nouvelle demande de congé')),
    content: SizedBox(
      width: 460,
      child: Form(
        key: _form,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DropdownButtonFormField<String>(
                initialValue: _type,
                decoration: InputDecoration(labelText: _leaveText(context, 'نوع الإجازة', 'Leave type', 'Type de congé')),
                items: [
                  DropdownMenuItem(value: 'annual', child: Text(_leaveText(context, 'سنوية', 'Annual', 'Annuel'))),
                  DropdownMenuItem(value: 'sick', child: Text(_leaveText(context, 'مرضية', 'Sick', 'Maladie'))),
                  DropdownMenuItem(value: 'unpaid', child: Text(_leaveText(context, 'من دون أجر', 'Unpaid', 'Sans solde'))),
                  DropdownMenuItem(value: 'personal', child: Text(_leaveText(context, 'شخصية', 'Personal', 'Personnel'))),
                  DropdownMenuItem(value: 'compensatory', child: Text(_leaveText(context, 'تعويضية', 'Compensatory', 'Compensatory'))),
                  DropdownMenuItem(value: 'other', child: Text(_leaveText(context, 'أخرى', 'Other', 'Autre'))),
                ],
                onChanged: (value) => setState(() => _type = value ?? 'annual'),
              ),
              if (_type == 'compensatory') ...[
                const SizedBox(height: 12),
                TextFormField(
                  controller: _requestedMinutes,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: _leaveText(
                      context,
                      'عدد الدقائق المطلوبة',
                      'Requested minutes',
                      'Minutes demandées',
                    ),
                    helperText: _leaveText(
                      context,
                      'يُستهلك الرصيد بالدقائق الصحيحة كما هو، دون تحويل إلى أيام.',
                      'The balance is consumed in exact whole minutes, without conversion to days.',
                      'Le solde est consommé en minutes entières, sans conversion en jours.',
                    ),
                  ),
                  validator: (value) {
                    final parsed = int.tryParse(value?.trim() ?? '');
                    return parsed != null && parsed > 0
                        ? null
                        : _leaveText(
                            context,
                            'أدخل دقائق صحيحة موجبة.',
                            'Enter positive whole minutes.',
                            'Saisissez des minutes entières positives.',
                          );
                  },
                ),
              ],
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: () => _pickDate(true),
                icon: const Icon(Icons.calendar_today_outlined),
                label: Text('${_leaveText(context, 'من تاريخ', 'Start date', 'Début')}: ${_date(_starts)}'),
              ),
              OutlinedButton.icon(
                onPressed: () => _pickDate(false),
                icon: const Icon(Icons.event_outlined),
                label: Text('${_leaveText(context, 'إلى تاريخ', 'End date', 'Fin')}: ${_date(_ends)}'),
              ),
              if (_type != 'compensatory' && _requestedDays != null)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    _leaveText(
                      context,
                      'المدة: ${_requestedDays} يوم تقويمي كامل (شاملاً تاريخي البداية والنهاية).',
                      'Duration: $_requestedDays full calendar ${_requestedDays == 1 ? 'day' : 'days'}, including both dates.',
                      'Durée : $_requestedDays jour(s) civil(s) complet(s), dates de début et de fin incluses.',
                    ),
                  ),
                ),
              const SizedBox(height: 8),
              if (_type != 'compensatory') Text(
                _leaveText(
                  context,
                  'تُطلب الإجازة بأيام كاملة فقط. الطلبات بالساعات أو أنصاف الأيام غير متاحة.',
                  'Leave is requested in full calendar days. Hourly and half-day requests are unavailable.',
                  'Les congés se demandent en journées complètes. Les demandes à l’heure ou à la demi-journée ne sont pas disponibles.',
                ),
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _note,
                maxLength: 1000,
                minLines: 2,
                maxLines: 4,
                decoration: InputDecoration(labelText: _leaveText(context, 'ملاحظة (اختياري)', 'Note (optional)', 'Note (facultative)')),
              ),
              if (_error != null) Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ],
          ),
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: _saving ? null : () => Navigator.pop(context, false),
        child: Text(_leaveText(context, 'إلغاء', 'Cancel', 'Annuler')),
      ),
      FilledButton(
        onPressed: _saving ? null : _save,
        child: _saving
            ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
            : Text(_leaveText(context, 'حفظ الطلب', 'Save request', 'Enregistrer')),
      ),
    ],
  );
}
