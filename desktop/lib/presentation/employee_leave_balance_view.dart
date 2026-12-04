import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/providers.dart';
import '../data/branch_record.dart';
import '../data/host_client.dart';
import 'employee_leave_balance_opening_workflow.dart';

String _leaveBalanceText(String locale, String ar, String en, String fr) =>
    locale == 'ar'
    ? ar
    : locale == 'fr'
    ? fr
    : en;

final class EmployeeLeaveBalanceView extends ConsumerStatefulWidget {
  const EmployeeLeaveBalanceView({
    required this.company,
    required this.employee,
    super.key,
  });

  final Company company;
  final EmployeeRecord employee;

  @override
  ConsumerState<EmployeeLeaveBalanceView> createState() =>
      _EmployeeLeaveBalanceViewState();
}

final class _EmployeeLeaveBalanceViewState
    extends ConsumerState<EmployeeLeaveBalanceView> {
  static const _leaveTypes = ['annual', 'sick', 'unpaid', 'personal', 'other'];

  String? _leaveType;
  DateTime? _asOf;
  Map<String, dynamic>? _balance;
  String? _error;
  var _unresolved = false;
  var _loading = false;
  var _generation = 0;

  String get _locale => Localizations.localeOf(context).languageCode;

  String _date(DateTime value) =>
      '${value.year.toString().padLeft(4, '0')}-'
      '${value.month.toString().padLeft(2, '0')}-'
      '${value.day.toString().padLeft(2, '0')}';

  String _leaveTypeLabel(String type) => switch (type) {
    'annual' => _leaveBalanceText(_locale, 'سنوية', 'Annual', 'Annuelle'),
    'sick' => _leaveBalanceText(_locale, 'مرضية', 'Sick', 'Maladie'),
    'unpaid' => _leaveBalanceText(
      _locale,
      'من دون أجر',
      'Unpaid',
      'Sans solde',
    ),
    'personal' => _leaveBalanceText(
      _locale,
      'شخصية',
      'Personal',
      'Personnelle',
    ),
    _ => _leaveBalanceText(_locale, 'أخرى', 'Other', 'Autre'),
  };

  Future<void> _chooseDate() async {
    final selected = await showDatePicker(
      context: context,
      initialDate: _asOf ?? DateTime.now(),
      firstDate: DateTime(1),
      lastDate: DateTime(9999, 12, 31),
    );
    if (selected == null || !mounted) return;
    setState(() {
      _asOf = DateTime(selected.year, selected.month, selected.day);
      _balance = null;
      _error = null;
      _unresolved = false;
    });
  }

  Future<void> _loadBalance() async {
    final token = ref.read(sessionProvider);
    final leaveType = _leaveType;
    final asOf = _asOf;
    if (token == null || leaveType == null || asOf == null || _loading) return;
    final generation = ++_generation;
    final asOfText = _date(asOf);
    setState(() {
      _loading = true;
      _balance = null;
      _error = null;
      _unresolved = false;
    });
    try {
      final response = await ref
          .read(hostProvider)
          .employeeLeaveBalance(
            token,
            widget.company.id,
            widget.employee,
            leaveType: leaveType,
            asOf: asOfText,
          );
      if (!mounted ||
          generation != _generation ||
          ref.read(sessionProvider) != token) {
        return;
      }
      if (!_isValidBalanceResponse(response, leaveType, asOfText)) {
        setState(() {
          _error = _leaveBalanceText(
            _locale,
            'استجابة رصيد الإجازة غير صالحة.',
            'The leave balance response is invalid.',
            'La réponse du solde de congé est invalide.',
          );
        });
      } else {
        setState(() => _balance = response);
      }
    } catch (error) {
      if (!mounted ||
          generation != _generation ||
          ref.read(sessionProvider) != token) {
        return;
      }
      if (error is HostError && error.reason == ApiFailure.conflict) {
        setState(() => _unresolved = true);
      } else {
        setState(
          () => _error = _leaveBalanceText(
            _locale,
            'تعذّر تحميل رصيد الإجازة.',
            'Could not load the leave balance.',
            'Impossible de charger le solde de congé.',
          ),
        );
      }
    } finally {
      if (mounted && generation == _generation) {
        setState(() => _loading = false);
      }
    }
  }

  bool _isValidBalanceResponse(
    Map<String, dynamic> response,
    String leaveType,
    String asOf,
  ) =>
      response['leave_type'] == leaveType &&
      response['as_of'] == asOf &&
      response['balance'] is String &&
      (response['balance'] as String).isNotEmpty &&
      const {'days', 'hours'}.contains(response['unit']) &&
      response['ledger_version'] is int &&
      response['policy_version'] is int &&
      response['policy_effective_from'] is String;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          _leaveBalanceText(
            _locale,
            'رصيد الإجازة',
            'Leave balance',
            'Solde de congé',
          ),
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        Text(
          _leaveBalanceText(
            _locale,
            'يعرض هذا الرصيد كما أعاده الخادم. تعارض السياسة أو السجل غير المحسوم لا ينتج رصيداً افتراضياً.',
            'This shows the balance returned by the server. An unresolved policy or history produces no fallback balance.',
            'Le solde affiché est celui renvoyé par le serveur. Une règle ou un historique non résolu ne produit aucun solde de remplacement.',
          ),
        ),
        const SizedBox(height: 16),
        DropdownButtonFormField<String>(
          key: const ValueKey('employee-leave-balance-type'),
          initialValue: _leaveType,
          decoration: InputDecoration(
            labelText: _leaveBalanceText(
              _locale,
              'نوع الإجازة',
              'Leave type',
              'Type de congé',
            ),
          ),
          items: [
            for (final type in _leaveTypes)
              DropdownMenuItem(value: type, child: Text(_leaveTypeLabel(type))),
          ],
          onChanged: _loading
              ? null
              : (value) => setState(() {
                  _leaveType = value;
                  _balance = null;
                  _error = null;
                  _unresolved = false;
                }),
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          key: const ValueKey('employee-leave-balance-as-of'),
          onPressed: _loading ? null : _chooseDate,
          icon: const Icon(Icons.calendar_month_outlined),
          label: Text(
            _asOf == null
                ? _leaveBalanceText(
                    _locale,
                    'اختر تاريخ الرصيد',
                    'Choose balance date',
                    'Choisir la date du solde',
                  )
                : '${_leaveBalanceText(_locale, 'الرصيد في', 'Balance as of', 'Solde au')} ${_date(_asOf!)}',
          ),
        ),
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: FilledButton.icon(
            key: const ValueKey('employee-leave-balance-load'),
            onPressed: _loading ||
                    _leaveType == null ||
                    _asOf == null
                ? null
                : _loadBalance,
            icon: _loading
                ? const SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.search),
            label: Text(
              _leaveBalanceText(_locale, 'عرض الرصيد', 'View balance', 'Afficher le solde'),
            ),
          ),
        ),
        if (_unresolved)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(
              _leaveBalanceText(
                _locale,
                'لا توجد سياسة وحيدة قابلة للتطبيق أو تعذّر حسم سجل الأهلية. لم يُعرض أي رصيد.',
                'No unique applicable policy was found or eligibility history could not be resolved. No balance is shown.',
                'Aucune règle applicable unique n’a été trouvée ou l’historique d’éligibilité est irrésolu. Aucun solde n’est affiché.',
              ),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        if (_balance case final balance?) ...[
          const SizedBox(height: 8),
          Card(
            key: const ValueKey('employee-leave-balance-result'),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    _leaveTypeLabel(balance['leave_type'] as String),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    balance['balance'] as String,
                    key: const ValueKey('employee-leave-balance-value'),
                    textDirection: TextDirection.ltr,
                    style: Theme.of(context).textTheme.headlineMedium,
                  ),
                  Text(
                    balance['unit'] == 'days'
                        ? _leaveBalanceText(_locale, 'أيام', 'days', 'jours')
                        : _leaveBalanceText(_locale, 'ساعات', 'hours', 'heures'),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '${_leaveBalanceText(_locale, 'تاريخ الرصيد', 'Balance as of', 'Solde au')}: ${balance['as_of']}',
                  ),
                  Text(
                    '${_leaveBalanceText(_locale, 'نسخة السياسة', 'Policy version', 'Version de règle')}: v${balance['policy_version']} · ${balance['policy_effective_from']}',
                  ),
                  Text(
                    '${_leaveBalanceText(_locale, 'نسخة دفتر الحركات', 'Ledger version', 'Version du registre')}: ${balance['ledger_version']}',
                  ),
                ],
              ),
            ),
          ),
        ],
        EmployeeLeaveBalanceOpeningWorkflow(
          company: widget.company,
          employee: widget.employee,
        ),
      ],
    );
  }
}
