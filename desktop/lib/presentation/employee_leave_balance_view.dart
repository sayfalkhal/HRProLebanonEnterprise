import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/providers.dart';
import '../data/branch_record.dart';
import '../data/host_client.dart';
import 'employee_leave_balance_adjustment_workflow.dart';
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
  static const _leaveTypes = [
    'annual',
    'sick',
    'unpaid',
    'personal',
    'other',
    'compensatory',
  ];

  String? _leaveType;
  DateTime? _asOf;
  DateTime? _accrualThroughDate;
  Map<String, dynamic>? _balance;
  Map<String, dynamic>? _accrualResponse;
  ({
    String token,
    String leaveType,
    String throughDate,
    int ledgerVersion,
    String operationId,
  })? _pendingAccrual;
  ({String token, String leaveType, int ledgerVersion})? _freshAccrualVersion;
  String? _error;
  String? _accrualError;
  String? _accrualResponseLeaveType;
  String? _accrualResponseThroughDate;
  var _unresolved = false;
  var _loading = false;
  var _accruing = false;
  var _accrualVersionNeedsRefresh = false;
  var _generation = 0;

  String get _locale => Localizations.localeOf(context).languageCode;
  bool get _canAccrue =>
      widget.employee.canManage && widget.employee.canReadSensitive;

  bool get _hasAccrualVersion {
    final token = ref.read(sessionProvider);
    final leaveType = _leaveType;
    final throughDate = _accrualThroughDate;
    if (token == null || leaveType == null || throughDate == null) return false;
    final date = _date(throughDate);
    final pending = _pendingAccrual;
    if (pending != null &&
        pending.token == token &&
        pending.leaveType == leaveType &&
        pending.throughDate == date) {
      return true;
    }
    final fresh = _freshAccrualVersion;
    if (fresh != null &&
        fresh.token == token &&
        fresh.leaveType == leaveType) {
      return true;
    }
    return !_accrualVersionNeedsRefresh &&
        _balance != null &&
        _balance!['leave_type'] == leaveType &&
        _balance!['ledger_version'] is int;
  }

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
    'compensatory' => _leaveBalanceText(
      _locale,
      'تعويضية',
      'Compensatory',
      'Compensatoire',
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
        setState(() {
          _balance = response;
          _accrualVersionNeedsRefresh = false;
          _freshAccrualVersion = null;
          if (_pendingAccrual == null) _accrualError = null;
        });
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
      (leaveType == 'compensatory'
          ? response['unit'] == 'minutes' &&
                RegExp(r'^(0|[1-9][0-9]*)$').hasMatch(response['balance'] as String)
          : const {'days', 'hours'}.contains(response['unit'])) &&
      response['ledger_version'] is int &&
      response['policy_version'] is int &&
      response['policy_effective_from'] is String;

  Future<Map<String, dynamic>> _readBalanceForAccrualVersion(
    String token,
    String leaveType,
    String asOf,
  ) async {
    final current = await ref
        .read(hostProvider)
        .employeeLeaveBalance(
          token,
          widget.company.id,
          widget.employee,
          leaveType: leaveType,
          asOf: asOf,
        );
    if (!_isValidBalanceResponse(current, leaveType, asOf)) {
      throw const FormatException('Invalid leave balance response');
    }
    return current;
  }

  bool _isValidAccrualResponse(Map<String, dynamic> response) {
    final entries = response['entries'];
    if (response['ledger_version'] is! int || entries is! List) return false;
    return entries.every((value) {
      if (value is! Map) return false;
      final entry = Map<String, dynamic>.from(value);
      if (entry['id'] is! String ||
          !const {'accrual', 'expiry', 'carryover_expiry', 'cap'}
              .contains(entry['event_type']) ||
          entry['effective_on'] is! String ||
          entry['amount'] is! String ||
          !const {'days', 'hours'}.contains(entry['unit']) ||
          entry['ledger_version'] is! int ||
          entry['period_start'] is! String ||
          entry['period_end'] is! String ||
          entry['policy_id'] is! String ||
          entry['policy_version'] is! int ||
          entry['balance'] is! String) {
        return false;
      }
      final allocations = entry['allocations'];
      if (allocations == null) return true;
      if (allocations is! List) return false;
      return allocations.every(
        (allocation) =>
            allocation is Map &&
            allocation['lot_id'] is String &&
            allocation['amount'] is String,
      );
    });
  }

  Future<void> _chooseAccrualThroughDate() async {
    final selected = await showDatePicker(
      context: context,
      initialDate: _accrualThroughDate ?? DateTime.now(),
      firstDate: DateTime(1),
      lastDate: DateTime(9999, 12, 31),
    );
    if (selected == null || !mounted) return;
    final selectedDate = DateTime(selected.year, selected.month, selected.day);
    if (_accrualThroughDate != null &&
        _date(_accrualThroughDate!) == _date(selectedDate)) {
      return;
    }
    setState(() {
      _accrualThroughDate = selectedDate;
      _accrualError = null;
      _accrualResponse = null;
      _accrualResponseLeaveType = null;
      _accrualResponseThroughDate = null;
      _pendingAccrual = null;
    });
  }

  Future<void> _runAccrual() async {
    if (!_canAccrue) return;
    final token = ref.read(sessionProvider);
    final leaveType = _leaveType;
    final throughDate = _accrualThroughDate;
    if (token == null || leaveType == null || throughDate == null || _accruing) {
      return;
    }
    final throughDateText = _date(throughDate);
    setState(() {
      _accruing = true;
      _accrualError = null;
    });
    var posting = false;
    try {
      var ledgerVersion = 0;
      var operationId = '';
      final pending = _pendingAccrual;
      if (pending != null &&
          pending.token == token &&
          pending.leaveType == leaveType &&
          pending.throughDate == throughDateText) {
        ledgerVersion = pending.ledgerVersion;
        operationId = pending.operationId;
      } else {
        final refreshed = _freshAccrualVersion;
        if (refreshed != null &&
            refreshed.token == token &&
            refreshed.leaveType == leaveType) {
          ledgerVersion = refreshed.ledgerVersion;
        } else {
          final balance = _balance;
          if (_accrualVersionNeedsRefresh ||
              balance == null ||
              balance['leave_type'] != leaveType ||
              balance['ledger_version'] is! int) {
            setState(() {
              _accrualError = _leaveBalanceText(
                _locale,
                'حمّل رصيداً محسوباً لنوع الإجازة المحدد قبل تسجيل الاستحقاق للحصول على نسخة دفتر الحركات الحالية.',
                'Load a resolved balance for the selected leave type before posting accrual to obtain the current ledger version.',
                'Chargez un solde résolu pour le type de congé sélectionné avant d’enregistrer l’acquisition afin d’obtenir la version actuelle du registre.',
              );
            });
            return;
          }
          ledgerVersion = balance['ledger_version'] as int;
        }
        if (ref.read(sessionProvider) != token || !mounted) return;
        operationId = newOperationId();
        _pendingAccrual = (
          token: token,
          leaveType: leaveType,
          throughDate: throughDateText,
          ledgerVersion: ledgerVersion,
          operationId: operationId,
        );
      }
      posting = true;
      final response = await ref
          .read(hostProvider)
          .accrueEmployeeLeaveBalance(
            token,
            widget.company.id,
            widget.employee,
            operationId: operationId,
            ledgerVersion: ledgerVersion,
            leaveType: leaveType,
            throughDate: throughDateText,
          );
      if (!mounted || ref.read(sessionProvider) != token) return;
      if (!_isValidAccrualResponse(response)) {
        throw const FormatException('Invalid accrual response');
      }
      _pendingAccrual = null;
      _freshAccrualVersion = (
        token: token,
        leaveType: leaveType,
        ledgerVersion: response['ledger_version'] as int,
      );
      setState(() {
        _accrualResponse = response;
        _accrualResponseLeaveType = leaveType;
        _accrualResponseThroughDate = throughDateText;
        _accrualError = null;
        _accrualVersionNeedsRefresh = false;
      });
    } catch (error) {
      if (!mounted || ref.read(sessionProvider) != token) return;
      if (error is HostError && error.reason == ApiFailure.conflict) {
        _pendingAccrual = null;
        _freshAccrualVersion = null;
        if (error.code == 'leave_balance_unresolved' || !posting) {
          setState(() {
            _accrualError = _leaveBalanceText(
              _locale,
              'لا توجد سياسة وحيدة قابلة للتطبيق أو تعذّر حسم سجل الأهلية. لم يُنفّذ الاستحقاق.',
              'No unique applicable policy was found or eligibility history could not be resolved. Accrual was not applied.',
              'Aucune règle applicable unique n’a été trouvée ou l’historique d’éligibilité est irrésolu. Aucune acquisition n’a été appliquée.',
            );
          });
        } else {
          _accrualVersionNeedsRefresh = true;
          setState(() {
            _accrualError = _leaveBalanceText(
              _locale,
              'تغير إصدار دفتر الحركات. حُفظ تاريخ الاستحقاق؛ حدّث الرصيد ثم أعد المحاولة.',
              'The ledger version changed. Your accrual date is preserved; the version is refreshing before retry.',
              'La version du registre a changé. La date est conservée ; actualisation de la version avant nouvelle tentative.',
            );
          });
          try {
            final balanceDate = _asOf;
            if (balanceDate == null) throw const FormatException();
            final balanceDateText = _date(balanceDate);
            final current = await _readBalanceForAccrualVersion(
              token,
              leaveType,
              balanceDateText,
            );
            if (!mounted || ref.read(sessionProvider) != token) return;
            final version = current['ledger_version'] as int;
            _freshAccrualVersion = (
              token: token,
              leaveType: leaveType,
              ledgerVersion: version,
            );
            setState(() {
              _balance = current;
              _accrualVersionNeedsRefresh = false;
              _accrualError = _leaveBalanceText(
                _locale,
                'تم تحديث نسخة دفتر الحركات. بقي التاريخ محفوظاً؛ أعد المحاولة لإنشاء عملية جديدة بهذه النسخة.',
                'The ledger version was refreshed. Your date is preserved; retry to use the new version with a fresh operation ID.',
                'La version du registre a été actualisée. La date est conservée ; réessayez avec la nouvelle version et un nouvel identifiant d’opération.',
              );
            });
          } catch (_) {
            if (!mounted || ref.read(sessionProvider) != token) return;
            setState(() {
              _balance = null;
              _accrualError = _leaveBalanceText(
                _locale,
                'تغير إصدار دفتر الحركات ولم يمكن تحديثه عبر تاريخ الرصيد المحدد. بقي تاريخ الاستحقاق محفوظاً؛ اختر تاريخ رصيد قابلاً للحسم وحمّله قبل الإعادة.',
                'The ledger version could not be refreshed for the selected balance date. Your accrual date is preserved; choose a balance date that resolves and load it before retrying.',
                'La version du registre n’a pas pu être actualisée pour la date de solde choisie. La date d’acquisition est conservée ; choisissez une date de solde résolue et chargez-la avant de réessayer.',
              );
            });
          }
        }
      } else if (error is HostError && error.reason == ApiFailure.forbidden) {
        _pendingAccrual = null;
        setState(() {
          _accrualError = _leaveBalanceText(
            _locale,
            'تتطلب هذه العملية صلاحية إدارة الموظف وقراءة البيانات الحساسة.',
            'This action requires employee manage and sensitive-read permission.',
            'Cette action exige les droits de gestion des employés et de lecture sensible.',
          );
        });
      } else {
        setState(() {
          _accrualError = _leaveBalanceText(
            _locale,
            'تعذّر تأكيد نتيجة الاستحقاق. أعد المحاولة دون تغيير النوع أو التاريخ لإعادة استخدام معرف العملية نفسه.',
            'The accrual result could not be confirmed. Retry without changing the leave type or date to reuse the same operation ID.',
            'Le résultat de l’acquisition n’a pas pu être confirmé. Réessayez sans modifier le type ou la date pour réutiliser le même identifiant d’opération.',
          );
        });
      }
    } finally {
      if (mounted) setState(() => _accruing = false);
    }
  }

  String _accrualEventLabel(String eventType) => switch (eventType) {
    'accrual' => _leaveBalanceText(_locale, 'استحقاق', 'Accrual', 'Acquisition'),
    'expiry' => _leaveBalanceText(_locale, 'انتهاء', 'Expiry', 'Expiration'),
    'carryover_expiry' => _leaveBalanceText(
      _locale,
      'تخفيض الترحيل',
      'Carryover reduction',
      'Réduction du report',
    ),
    'cap' => _leaveBalanceText(
      _locale,
      'تخفيض سقف الرصيد',
      'Balance cap reduction',
      'Réduction du plafond de solde',
    ),
    _ => eventType,
  };

  Widget _accrualEntryCard(Map<String, dynamic> entry) {
    final allocations = entry['allocations'] as List? ?? const [];
    final unit = entry['unit'] == 'days'
        ? _leaveBalanceText(_locale, 'أيام', 'days', 'jours')
        : _leaveBalanceText(_locale, 'ساعات', 'hours', 'heures');
    return Card(
      key: ValueKey('employee-leave-balance-accrual-entry-${entry['id']}'),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              _accrualEventLabel(entry['event_type'] as String),
              style: Theme.of(context).textTheme.titleSmall,
            ),
            Text(
              '${_leaveBalanceText(_locale, 'معرف الحركة', 'Entry ID', 'ID de l’écriture')}: ${entry['id']}',
              textDirection: TextDirection.ltr,
            ),
            Text(
              '${entry['amount']} $unit',
              textDirection: TextDirection.ltr,
            ),
            Text(
              '${_leaveBalanceText(_locale, 'التاريخ', 'Date', 'Date')}: ${entry['effective_on']}',
            ),
            Text(
              '${_leaveBalanceText(_locale, 'الرصيد بعد الحركة', 'Balance after entry', 'Solde après écriture')}: ${entry['balance']}',
              textDirection: TextDirection.ltr,
            ),
            Text(
              '${_leaveBalanceText(_locale, 'فترة الاستحقاق', 'Accrual period', 'Période d’acquisition')}: ${entry['period_start']} – ${entry['period_end']}',
            ),
            Text(
              '${_leaveBalanceText(_locale, 'نسخة السياسة', 'Policy version', 'Version de règle')}: v${entry['policy_version']}',
            ),
            Text(
              '${_leaveBalanceText(_locale, 'معرف السياسة', 'Policy ID', 'ID de règle')}: ${entry['policy_id']}',
              textDirection: TextDirection.ltr,
            ),
            Text(
              '${_leaveBalanceText(_locale, 'نسخة دفتر الحركات', 'Entry ledger version', 'Version du registre de l’écriture')}: ${entry['ledger_version']}',
            ),
            if (allocations.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                _leaveBalanceText(
                  _locale,
                  'تخصيصات الدفعات',
                  'Lot allocations',
                  'Affectations des lots',
                ),
              ),
              for (final value in allocations)
                if (value is Map)
                  _accrualAllocationRow(
                    entry['id'] as String,
                    Map<String, dynamic>.from(value),
                    unit,
                  ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _accrualAllocationRow(
    String entryId,
    Map<String, dynamic> allocation,
    String unit,
  ) {
    final effectiveOn = allocation['effective_on'];
    final hasExpiry = allocation.containsKey('expires_on');
    final expiresOn = allocation['expires_on'];
    return Padding(
      key: ValueKey(
        'employee-leave-balance-accrual-allocation-$entryId-${allocation['lot_id']}',
      ),
      padding: const EdgeInsetsDirectional.only(start: 12, top: 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${allocation['lot_id']} · ${allocation['amount']} $unit',
            textDirection: TextDirection.ltr,
          ),
          if (effectiveOn is String)
            Text(
              '${_leaveBalanceText(_locale, 'تاريخ السريان', 'Effective date', 'Date d’effet')}: $effectiveOn',
              textDirection: TextDirection.ltr,
            ),
          if (hasExpiry && (expiresOn == null || expiresOn is String))
            Text(
              '${_leaveBalanceText(_locale, 'تاريخ الانتهاء', 'Expiry date', 'Date d’expiration')}: ${expiresOn is String ? expiresOn : _leaveBalanceText(_locale, 'بلا تاريخ انتهاء', 'No expiry date', 'Sans date d’expiration')}',
              textDirection: TextDirection.ltr,
            ),
        ],
      ),
    );
  }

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
          onChanged: _loading || _accruing
              ? null
              : (value) => setState(() {
                  if (value == _leaveType) return;
                  _leaveType = value;
                  _balance = null;
                  _error = null;
                  _unresolved = false;
                  _accrualResponse = null;
                  _accrualResponseLeaveType = null;
                  _accrualResponseThroughDate = null;
                  _accrualError = null;
                  _pendingAccrual = null;
                  _freshAccrualVersion = null;
                  _accrualVersionNeedsRefresh = false;
                }),
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          key: const ValueKey('employee-leave-balance-as-of'),
          onPressed: _loading || _accruing ? null : _chooseDate,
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
                    _accruing ||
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
        if (_canAccrue && _leaveType != 'compensatory') ...[
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    _leaveBalanceText(
                      _locale,
                      'تسجيل الاستحقاق حتى تاريخ محدد',
                      'Post accrual through a selected date',
                      'Enregistrer les acquisitions jusqu’à une date choisie',
                    ),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    _leaveBalanceText(
                      _locale,
                      'يستخدم هذا الإجراء السياسة المهيأة ويعرض الحركات التي أعادها الخادم دون حسابها في الواجهة.',
                      'This applies configured policy and displays the server’s returned entries without calculating them in the client.',
                      'Cette action applique la règle configurée et affiche les écritures renvoyées par le serveur sans les recalculer dans le client.',
                    ),
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    key: const ValueKey('employee-leave-balance-accrue-through'),
                    onPressed: _loading || _accruing
                        ? null
                        : _chooseAccrualThroughDate,
                    icon: const Icon(Icons.calendar_month_outlined),
                    label: Text(
                      _accrualThroughDate == null
                          ? _leaveBalanceText(
                              _locale,
                              'اختر تاريخ الاستحقاق حتى',
                              'Choose accrual through date',
                              'Choisir la date limite d’acquisition',
                            )
                          : '${_leaveBalanceText(_locale, 'الاستحقاق حتى', 'Accrue through', 'Acquis jusqu’au')} ${_date(_accrualThroughDate!)}',
                    ),
                  ),
                  if (_leaveType != null &&
                      _accrualThroughDate != null &&
                      !_hasAccrualVersion)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        _leaveBalanceText(
                          _locale,
                          'حمّل رصيداً محسوباً لنوع الإجازة نفسه للحصول على نسخة دفتر الحركات. إذا كان أحدث تاريخ غير محسوم، اختر تاريخاً سابقاً قابلاً للحسم وحمّله. لن تُستخدم نسخة افتراضية.',
                          'Load a resolved balance for this same leave type to obtain the ledger version. If the latest as-of date is unresolved, choose and load an earlier resolved date. No default version is used.',
                          'Chargez un solde résolu pour ce même type de congé afin d’obtenir la version du registre. Si la date la plus récente n’est pas résolue, choisissez et chargez une date antérieure résolue. Aucune version par défaut ne sera utilisée.',
                        ),
                        key: const ValueKey('employee-leave-balance-accrual-version-help'),
                      ),
                    ),
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: FilledButton.icon(
                      key: const ValueKey('employee-leave-balance-accrue'),
                      onPressed: _accruing ||
                              _loading ||
                              _leaveType == null ||
                              _accrualThroughDate == null ||
                              !_hasAccrualVersion
                          ? null
                          : _runAccrual,
                      icon: _accruing
                          ? const SizedBox.square(
                              dimension: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.play_arrow),
                      label: Text(
                        _leaveBalanceText(
                          _locale,
                          'تسجيل الاستحقاق',
                          'Post accrual',
                          'Enregistrer les acquisitions',
                        ),
                      ),
                    ),
                  ),
                  if (_accrualError != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        _accrualError!,
                        key: const ValueKey('employee-leave-balance-accrual-error'),
                        style: TextStyle(color: Theme.of(context).colorScheme.error),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
        if (_accrualResponse case final accrual?) ...[
          const SizedBox(height: 8),
          Card(
            key: const ValueKey('employee-leave-balance-accrual-result'),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    _leaveBalanceText(
                      _locale,
                      'نتيجة الاستحقاق',
                      'Accrual result',
                      'Résultat des acquisitions',
                    ),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  Text(
                    '${_leaveTypeLabel(_accrualResponseLeaveType ?? _leaveType ?? 'other')} · ${_leaveBalanceText(_locale, 'حتى', 'through', 'jusqu’au')} ${_accrualResponseThroughDate ?? ''}',
                  ),
                  Text(
                    '${_leaveBalanceText(_locale, 'نسخة دفتر الحركات', 'Ledger version', 'Version du registre')}: ${accrual['ledger_version']}',
                  ),
                  for (final value in accrual['entries'] as List)
                    if (value is Map)
                      _accrualEntryCard(Map<String, dynamic>.from(value)),
                  if ((accrual['entries'] as List).isEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        _leaveBalanceText(
                          _locale,
                          'لم تُضف حركات جديدة ضمن هذا الطلب.',
                          'No new entries were added by this request.',
                          'Aucune nouvelle écriture n’a été ajoutée par cette demande.',
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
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
                    balance['unit'] == 'minutes'
                        ? _leaveBalanceText(_locale, 'دقيقة', 'minutes', 'minutes')
                        : balance['unit'] == 'days'
                            ? _leaveBalanceText(_locale, 'أيام', 'days', 'jours')
                            : _leaveBalanceText(_locale, 'ساعات', 'hours', 'heures'),
                  ),
                  if (balance['leave_type'] == 'compensatory' &&
                      balance['expiry_mode'] is String)
                    Text(
                      balance['expiry_mode'] == 'after_days' &&
                              balance['expiry_days'] is int
                          ? _leaveBalanceText(
                              _locale,
                              'تنتهي الأهلية بعد ${balance['expiry_days']} يوماً وفق سياسة الشركة.',
                              'Expires after ${balance['expiry_days']} days under company policy.',
                              'Expire après ${balance['expiry_days']} jours selon la politique de l’entreprise.',
                            )
                          : balance['expiry_mode'] == 'none'
                              ? _leaveBalanceText(
                                  _locale,
                                  'لا تنتهي وفق سياسة الشركة الحالية.',
                                  'No expiry under the current company policy.',
                                  'Aucune expiration selon la politique actuelle de l’entreprise.',
                                )
                              : '',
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
        if (_leaveType != 'compensatory')
          EmployeeLeaveBalanceOpeningWorkflow(
            company: widget.company,
            employee: widget.employee,
          ),
        if (_leaveType != null && _leaveType != 'compensatory')
          EmployeeLeaveBalanceAdjustmentWorkflow(
            key: ValueKey('employee-leave-adjustment-${widget.employee.id}-$_leaveType'),
            company: widget.company,
            employee: widget.employee,
            leaveType: _leaveType,
            onAdjusted: () {
              if (mounted && _asOf != null && !_loading) _loadBalance();
            },
          ),
      ],
    );
  }
}
