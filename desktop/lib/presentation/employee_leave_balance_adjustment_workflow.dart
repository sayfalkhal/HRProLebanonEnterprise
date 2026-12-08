import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/providers.dart';
import '../data/host_client.dart';

String _adjustmentText(String locale, String ar, String en, String fr) =>
    locale == 'ar' ? ar : locale == 'fr' ? fr : en;

final class EmployeeLeaveBalanceAdjustmentWorkflow extends ConsumerStatefulWidget {
  const EmployeeLeaveBalanceAdjustmentWorkflow({
    required this.company,
    required this.employee,
    required this.leaveType,
    this.onAdjusted,
    super.key,
  });

  final Company company;
  final EmployeeRecord employee;
  final String? leaveType;
  final VoidCallback? onAdjusted;

  @override
  ConsumerState<EmployeeLeaveBalanceAdjustmentWorkflow> createState() =>
      _EmployeeLeaveBalanceAdjustmentWorkflowState();
}

class _EmployeeLeaveBalanceAdjustmentWorkflowState
    extends ConsumerState<EmployeeLeaveBalanceAdjustmentWorkflow> {
  static final _signedDecimal = RegExp(
    r'^-?(?:0|[1-9][0-9]{0,17})(?:\.[0-9]{1,6})?$',
  );
  static final _positiveDecimal = RegExp(
    r'^(?:0|[1-9][0-9]{0,17})(?:\.[0-9]{1,6})?$',
  );

  final _amount = TextEditingController();
  final _sourceKind = TextEditingController();
  final _sourceReference = TextEditingController();
  final _reason = TextEditingController();
  final Map<String, TextEditingController> _allocationAmounts = {};
  String? _unit;
  DateTime? _effectiveOn;
  List<Map<String, dynamic>>? _candidates;
  int? _candidateLedgerVersion;
  var _expiryNone = false;
  var _loadingCandidates = false;
  var _saving = false;
  String? _error;
  String? _notice;
  Map<String, dynamic>? _result;
  _PendingAdjustment? _pending;
  int _candidateGeneration = 0;

  String get _locale => Localizations.localeOf(context).languageCode;
  List<Map<String, dynamic>>? get _displayCandidates =>
      _amount.text.trim().startsWith('-') ? _candidates : null;
  String? get _leaveType => widget.leaveType;
  bool get _canWrite =>
      widget.employee.canManage && widget.employee.canReadSensitive;

  String _date(DateTime value) =>
      '${value.year.toString().padLeft(4, '0')}-'
      '${value.month.toString().padLeft(2, '0')}-'
      '${value.day.toString().padLeft(2, '0')}';

  @override
  void dispose() {
    _amount.dispose();
    _sourceKind.dispose();
    _sourceReference.dispose();
    _reason.dispose();
    for (final controller in _allocationAmounts.values) {
      controller.dispose();
    }
    super.dispose();
  }

  BigInt _scaled(String value) {
    final negative = value.startsWith('-');
    final unsigned = negative ? value.substring(1) : value;
    final parts = unsigned.split('.');
    final whole = BigInt.parse(parts.first);
    final fraction = parts.length == 1 ? '' : parts[1];
    final scaled = whole * BigInt.from(1000000) +
        BigInt.parse(fraction.padRight(6, '0'));
    return negative ? -scaled : scaled;
  }

  void _invalidateRequest() {
    _pending = null;
    _result = null;
    _error = null;
    _notice = null;
  }

  bool _candidateRequestStillCurrent({
    required int generation,
    required String token,
    required String leaveType,
    required String effectiveOn,
  }) =>
      mounted &&
      generation == _candidateGeneration &&
      ref.read(sessionProvider) == token &&
      _leaveType == leaveType &&
      _effectiveOn != null &&
      _date(_effectiveOn!) == effectiveOn;

  Future<void> _chooseEffectiveDate() async {
    final selected = await showDatePicker(
      context: context,
      initialDate: _effectiveOn ?? DateTime.now(),
      firstDate: DateTime(1),
      lastDate: DateTime(9999, 12, 31),
    );
    if (selected == null || !mounted) return;
    final date = DateTime(selected.year, selected.month, selected.day);
    if (_effectiveOn != null && _date(_effectiveOn!) == _date(date)) return;
    _candidateGeneration++;
    setState(() {
      _effectiveOn = date;
      _candidates = null;
      _candidateLedgerVersion = null;
      _expiryNone = false;
      _loadingCandidates = false;
      _clearAllocationAmounts();
      _invalidateRequest();
    });
  }

  Future<int> _balanceVersion(String token, String leaveType, String date) async {
    final balance = await ref.read(hostProvider).employeeLeaveBalance(
      token,
      widget.company.id,
      widget.employee,
      leaveType: leaveType,
      asOf: date,
    );
    if (balance['leave_type'] != leaveType ||
        balance['as_of'] != date ||
        balance['ledger_version'] is! int ||
        balance['unit'] is! String ||
        !const {'days', 'hours'}.contains(balance['unit'])) {
      throw const FormatException('Invalid balance version response');
    }
    if (_unit != balance['unit']) throw const _AdjustmentUnitMismatch();
    return balance['ledger_version'] as int;
  }

  void _clearAllocationAmounts() {
    for (final controller in _allocationAmounts.values) {
      controller.dispose();
    }
    _allocationAmounts.clear();
  }

  String? _validateFields() {
    if (_leaveType == null) {
      return _adjustmentText(
        _locale,
        'اختر نوع الإجازة أولاً.',
        'Choose a leave type first.',
        'Choisissez d’abord un type de congé.',
      );
    }
    if (_effectiveOn == null) {
      return _adjustmentText(
        _locale,
        'اختر تاريخ السريان.',
        'Choose an effective date.',
        'Choisissez une date d’effet.',
      );
    }
    final amount = _amount.text.trim();
    if (!_signedDecimal.hasMatch(amount) || _scaled(amount) == BigInt.zero) {
      return _adjustmentText(
        _locale,
        'أدخل مقداراً عشرياً صحيحاً غير صفري.',
        'Enter a valid nonzero decimal amount.',
        'Saisissez un montant décimal valide et non nul.',
      );
    }
    if (_unit == null) {
      return _adjustmentText(
        _locale,
        'اختر الوحدة.',
        'Choose a unit.',
        'Choisissez une unité.',
      );
    }
    if (_sourceKind.text.trim().isEmpty ||
        _sourceKind.text.trim().runes.length > 80 ||
        _sourceReference.text.trim().isEmpty ||
        _sourceReference.text.trim().runes.length > 320) {
      return _adjustmentText(
        _locale,
        'أدخل نوع المصدر ومرجعه ضمن الحدود المسموحة.',
        'Enter a source kind and reference within the allowed limits.',
        'Saisissez le type et la référence de source dans les limites autorisées.',
      );
    }
    if (_reason.text.trim().isEmpty || _reason.text.trim().runes.length > 2000) {
      return _adjustmentText(
        _locale,
        'أدخل سبباً ضمن الحدود المسموحة.',
        'Enter a reason within the allowed limit.',
        'Saisissez un motif dans la limite autorisée.',
      );
    }
    return null;
  }

  List<Map<String, String>>? _validatedAllocations() {
    final amount = _amount.text.trim();
    if (!amount.startsWith('-')) return null;
    if (_expiryNone) return null;
    final candidates = _candidates;
    if (candidates == null || candidates.isEmpty) return null;
    final allocations = <Map<String, String>>[];
    var total = BigInt.zero;
    for (final candidate in candidates) {
      final lotId = candidate['lot_id'] as String;
      final value = _allocationAmounts[lotId]?.text.trim() ?? '';
      if (value.isEmpty) continue;
      if (!_positiveDecimal.hasMatch(value) || _scaled(value) <= BigInt.zero) {
        return null;
      }
      final available = candidate['available'] as String;
      if (!_positiveDecimal.hasMatch(available) ||
          _scaled(value) > _scaled(available)) {
        return null;
      }
      total += _scaled(value);
      allocations.add({'lot_id': lotId, 'amount': value});
    }
    if (total != -_scaled(amount)) return null;
    return allocations.isEmpty ? null : allocations;
  }

  String _signature({
    required String leaveType,
    required String amount,
    required String unit,
    required String effectiveOn,
    required Map<String, String> source,
    required String reason,
    required int ledgerVersion,
    required List<Map<String, String>>? allocations,
  }) => jsonEncode([
    leaveType,
    amount,
    unit,
    effectiveOn,
    source,
    reason,
    ledgerVersion,
    allocations,
  ]);

  Future<void> _startOrRetry() async {
    if (!_canWrite || _saving || _loadingCandidates) return;
    final validation = _validateFields();
    if (validation != null) {
      setState(() => _error = validation);
      return;
    }
    final token = ref.read(sessionProvider);
    final leaveType = _leaveType!;
    final effectiveOn = _date(_effectiveOn!);
    final amount = _amount.text.trim();
    final isNegative = amount.startsWith('-');
    setState(() {
      _error = null;
      _notice = null;
      _saving = true;
    });
    try {
      if (_pending != null) {
        final pending = _pending!;
        final allocations = isNegative && !_expiryNone
            ? _validatedAllocations()
            : null;
        final signature = _signature(
          leaveType: leaveType,
          amount: amount,
          unit: _unit!,
          effectiveOn: effectiveOn,
          source: {
            'kind': _sourceKind.text.trim(),
            'reference': _sourceReference.text.trim(),
          },
          reason: _reason.text.trim(),
          ledgerVersion: pending.ledgerVersion,
          allocations: allocations,
        );
        if (signature == pending.signature &&
            jsonEncode(allocations) == jsonEncode(pending.allocations)) {
          await _sendPending(token);
          return;
        }
        _pending = null;
      }

      int ledgerVersion;
      List<Map<String, String>>? allocations;
      if (isNegative && _candidates == null && !_expiryNone) {
        final candidateGeneration = ++_candidateGeneration;
        setState(() => _loadingCandidates = true);
        try {
          final body = await ref
              .read(hostProvider)
              .employeeLeaveBalanceAllocationCandidates(
                token,
                widget.company.id,
                widget.employee,
                leaveType: leaveType,
                effectiveOn: effectiveOn,
              );
          final candidatesValue = body['candidates'];
          final version = body['ledger_version'];
          if (candidatesValue is! List || version is! int) {
            throw const FormatException('Invalid allocation candidates');
          }
          final candidates = candidatesValue.map((value) {
            if (value is! Map) throw const FormatException();
            final candidate = Map<String, dynamic>.from(value);
            if (candidate['lot_id'] is! String ||
                candidate['available'] is! String ||
                !_positiveDecimal.hasMatch(candidate['available'] as String) ||
                _scaled(candidate['available'] as String) <= BigInt.zero ||
                candidate['unit'] is! String ||
                !const {'days', 'hours'}.contains(candidate['unit']) ||
                candidate['effective_on'] is! String ||
                !(candidate['expires_on'] == null ||
                    candidate['expires_on'] is String)) {
              throw const FormatException('Invalid allocation candidate');
            }
            return candidate;
          }).toList(growable: false);
          if (candidates.any((candidate) => candidate['unit'] != _unit)) {
            throw const _AdjustmentUnitMismatch();
          }
          if (!_candidateRequestStillCurrent(
            generation: candidateGeneration,
            token: token,
            leaveType: leaveType,
            effectiveOn: effectiveOn,
          )) {
            return;
          }
          setState(() {
            _candidates = candidates;
            _candidateLedgerVersion = version;
            _expiryNone = false;
            _clearAllocationAmounts();
            for (final candidate in candidates) {
              _allocationAmounts[candidate['lot_id'] as String] =
                  TextEditingController();
            }
            _notice = candidates.isEmpty
                ? _adjustmentText(
                    _locale,
                    'لا توجد دفعات موجبة مؤهلة وغير منتهية لهذا التاريخ.',
                    'No eligible unexpired positive lots are available for this date.',
                    'Aucun lot positif admissible et non expiré n’est disponible pour cette date.',
                  )
                : _adjustmentText(
                    _locale,
                    'اختر مبالغ الدفعات صراحةً. يجب أن يساوي مجموعها مقدار التعديل السالب.',
                    'Enter explicit lot amounts. Their total must equal the absolute negative adjustment.',
                    'Saisissez les montants par lot. Leur total doit égaler la valeur absolue de l’ajustement négatif.',
                  );
          });
          return;
        } catch (error) {
          if (!_candidateRequestStillCurrent(
            generation: candidateGeneration,
            token: token,
            leaveType: leaveType,
            effectiveOn: effectiveOn,
          )) {
            return;
          }
          if (error is HostError &&
              error.reason == ApiFailure.conflict &&
              error.code == 'employee_conflict') {
            ledgerVersion = await _balanceVersion(token, leaveType, effectiveOn);
            allocations = null;
            if (!_candidateRequestStillCurrent(
              generation: candidateGeneration,
              token: token,
              leaveType: leaveType,
              effectiveOn: effectiveOn,
            )) {
              return;
            }
            setState(() {
              _expiryNone = true;
              _candidates = null;
              _candidateLedgerVersion = null;
              _notice = _adjustmentText(
                _locale,
                'لا تتطلب القاعدة الحالية اختيار دفعات؛ سيعيد الخادم التحقق ويخصص FIFO.',
                'The selected rule does not require lot choices; the server will revalidate and allocate FIFO.',
                'La règle sélectionnée ne nécessite pas de choix de lots ; le serveur revérifiera et appliquera FIFO.',
              );
            });
          } else {
            rethrow;
          }
        } finally {
          if (mounted && candidateGeneration == _candidateGeneration) {
            setState(() => _loadingCandidates = false);
          }
        }
      } else if (isNegative && _expiryNone) {
        ledgerVersion = await _balanceVersion(token, leaveType, effectiveOn);
        allocations = null;
      } else if (isNegative) {
        final candidates = _candidates;
        if (candidates == null || candidates.isEmpty) {
          setState(() {
            _error = _adjustmentText(
              _locale,
              'حمّل قائمة الدفعات المؤهلة قبل الإرسال.',
              'Load eligible lots before submitting.',
              'Chargez les lots admissibles avant l’envoi.',
            );
          });
          return;
        }
        allocations = _validatedAllocations();
        if (allocations == null) {
          setState(() {
            _error = _adjustmentText(
              _locale,
              'يجب أن تكون التخصيصات موجبة وألا تتجاوز المتاح، وأن يساوي مجموعها مقدار التعديل.',
              'Allocations must be positive, within each available amount, and total the adjustment amount.',
              'Les affectations doivent être positives, inférieures au disponible et totaliser le montant de l’ajustement.',
            );
          });
          return;
        }
        ledgerVersion = _candidateLedgerVersion!;
      } else {
        ledgerVersion = await _balanceVersion(token, leaveType, effectiveOn);
        allocations = null;
      }

      if (!mounted || ref.read(sessionProvider) != token) return;
      final source = <String, String>{
        'kind': _sourceKind.text.trim(),
        'reference': _sourceReference.text.trim(),
      };
      final reason = _reason.text.trim();
      final signature = _signature(
        leaveType: leaveType,
        amount: amount,
        unit: _unit!,
        effectiveOn: effectiveOn,
        source: source,
        reason: reason,
        ledgerVersion: ledgerVersion,
        allocations: allocations,
      );
      final pending = _PendingAdjustment(
        signature: signature,
        operationId: newOperationId(),
        ledgerVersion: ledgerVersion,
        leaveType: leaveType,
        amount: amount,
        unit: _unit!,
        effectiveOn: effectiveOn,
        source: source,
        reason: reason,
        allocations: allocations,
      );
      _pending = pending;
      await _sendPending(token);
    } catch (error) {
      if (!mounted || ref.read(sessionProvider) != token) return;
      if (error is HostError && error.reason == ApiFailure.forbidden) {
        _pending = null;
        setState(() {
          _error = _adjustmentText(
            _locale,
            'يتطلب التعديل صلاحية إدارة الموظف وقراءة البيانات الحساسة.',
            'Adjustments require employee manage and sensitive-read permission.',
            'Les ajustements exigent les droits de gestion des employés et de lecture sensible.',
          );
        });
      } else if (error is HostError && error.reason == ApiFailure.conflict) {
        _pending = null;
        setState(() {
          _error = error.code == 'leave_balance_unresolved'
              ? _adjustmentText(
                  _locale,
                  'تعذّر حسم السياسة أو سجل الأهلية لهذا التاريخ؛ لم يُسجل التعديل.',
                  'Policy or eligibility history is unresolved for this date; no adjustment was posted.',
                  'La règle ou l’historique d’éligibilité n’est pas résolu pour cette date ; aucun ajustement n’a été enregistré.',
                )
              : _adjustmentText(
                  _locale,
                  'تغير دفتر الحركات. حُفظت المدخلات؛ حدّث قائمة الدفعات أو الرصيد ثم أكّد الإرسال مجدداً.',
                  'The ledger changed. Inputs are preserved; refresh candidates or balance, then confirm again.',
                  'Le registre a changé. Les données sont conservées ; actualisez les lots ou le solde puis confirmez à nouveau.',
                );
          if (isNegative && !_expiryNone) {
            _candidates = null;
            _candidateLedgerVersion = null;
            _clearAllocationAmounts();
          }
          if (isNegative) _expiryNone = false;
        });
      } else if (error is _AdjustmentUnitMismatch) {
        _pending = null;
        setState(() {
          _error = _adjustmentText(
            _locale,
            'الوحدة لا تطابق وحدة القاعدة أو الرصيد الحالي.',
            'The selected unit does not match the rule or current balance unit.',
            'L’unité choisie ne correspond pas à la règle ou au solde actuel.',
          );
        });
      } else {
        setState(() {
          _error = _pending == null
              ? _adjustmentText(
                  _locale,
                  'تعذّر تحميل خيارات التخصيص أو نسخة الرصيد. حُفظت المدخلات؛ أعد المحاولة.',
                  'Could not load allocation choices or the balance version. Inputs are preserved; retry.',
                  'Impossible de charger les choix d’affectation ou la version du solde. Les données sont conservées ; réessayez.',
                )
              : _adjustmentText(
                  _locale,
                  'تعذّر تأكيد نتيجة التعديل. أعد المحاولة دون تغيير المدخلات لإعادة استخدام معرف العملية نفسه.',
                  'The adjustment result could not be confirmed. Retry without changing inputs to reuse the same operation ID.',
                  'Le résultat de l’ajustement n’a pas pu être confirmé. Réessayez sans modifier les données pour réutiliser le même identifiant d’opération.',
                );
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _saving = false;
          _loadingCandidates = false;
        });
      }
    }
  }

  Future<void> _sendPending(String token) async {
    final pending = _pending;
    if (pending == null) return;
    final response = await ref.read(hostProvider).adjustEmployeeLeaveBalance(
      token,
      widget.company.id,
      widget.employee,
      operationId: pending.operationId,
      ledgerVersion: pending.ledgerVersion,
      leaveType: pending.leaveType,
      amount: pending.amount,
      unit: pending.unit,
      effectiveOn: pending.effectiveOn,
      source: pending.source,
      reason: pending.reason,
      allocations: pending.allocations,
    );
    final rawEntry = response['entry'];
    if (rawEntry is! Map ||
        response['ledger_version'] is! int ||
        response['balance'] is! String) {
      throw const FormatException('Invalid adjustment response');
    }
    final entry = Map<String, dynamic>.from(rawEntry);
    if (entry['id'] is! String ||
        entry['event_type'] != 'adjustment' ||
        entry['effective_on'] is! String ||
        entry['amount'] is! String ||
        entry['unit'] != pending.unit ||
        entry['ledger_version'] is! int) {
      throw const FormatException('Invalid adjustment entry');
    }
    if (!mounted || ref.read(sessionProvider) != token) return;
    _pending = null;
    setState(() {
      _result = Map<String, dynamic>.from(response);
      _result!['entry'] = entry;
      // The adjustment receipt is intentionally compact and omits allocation
      // rows. Preserve the exact explicit allocation accepted by the server so
      // the result remains auditable in the UI after candidate inputs clear.
      _result!['allocations'] = pending.allocations;
      _candidates = null;
      _candidateLedgerVersion = null;
      _expiryNone = false;
      _clearAllocationAmounts();
      _error = null;
      _notice = null;
    });
    widget.onAdjusted?.call();
  }

  void _fillOldestFirst() {
    final amount = _amount.text.trim();
    final candidates = _candidates;
    if (!amount.startsWith('-') || candidates == null) return;
    var remaining = -_scaled(amount);
    for (final candidate in candidates) {
      final controller = _allocationAmounts[candidate['lot_id'] as String];
      if (controller == null) continue;
      final available = _scaled(candidate['available'] as String);
      final selected = remaining < available ? remaining : available;
      controller.text = selected <= BigInt.zero ? '' : _formatScaled(selected);
      remaining -= selected;
    }
    setState(() {
      _pending = null;
      _error = null;
    });
  }

  String _formatScaled(BigInt value) {
    final whole = value ~/ BigInt.from(1000000);
    final fraction = (value % BigInt.from(1000000))
        .toString()
        .padLeft(6, '0')
        .replaceFirst(RegExp(r'0+$'), '');
    return fraction.isEmpty ? '$whole' : '$whole.$fraction';
  }

  @override
  Widget build(BuildContext context) {
    if (!_canWrite) {
      return Card(
        key: const ValueKey('employee-leave-adjustment-permission-required'),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Text(_adjustmentText(
            _locale,
            'يتطلب إعداد التعديل صلاحية إدارة الموظف وقراءة البيانات الحساسة.',
            'Preparing an adjustment requires employee manage and sensitive-read permission.',
            'Préparer un ajustement exige les droits de gestion des employés et de lecture sensible.',
          )),
        ),
      );
    }
    return Card(
      key: const ValueKey('employee-leave-balance-adjustment'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              _adjustmentText(
                _locale,
                'تعديل رصيد الإجازة',
                'Adjust leave balance',
                'Ajuster le solde de congé',
              ),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 6),
            Text(_adjustmentText(
              _locale,
              'تعديل موثق بتاريخ ومصدر وسبب صريح. التعديلات السالبة تتطلب اختيار دفعات إذا كانت القاعدة تستخدم الانتهاء.',
              'Record an adjustment with an explicit date, source, and reason. Negative adjustments require lot choices when the selected rule expires lots.',
              'Enregistrez un ajustement avec une date, une source et un motif explicites. Les ajustements négatifs exigent des choix de lots si la règle prévoit une expiration.',
            )),
            const SizedBox(height: 12),
            TextFormField(
              key: const ValueKey('employee-leave-adjustment-amount'),
              controller: _amount,
              enabled: !_saving,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
                signed: true,
              ),
              decoration: InputDecoration(
                labelText: _adjustmentText(_locale, 'المقدار الموقع *', 'Signed amount *', 'Montant signé *'),
                helperText: _adjustmentText(_locale, 'عشري دقيق، حتى 6 منازل.', 'Exact decimal, up to 6 fractional digits.', 'Décimal exact, jusqu’à 6 décimales.'),
              ),
              onChanged: (_) => setState(() => _invalidateRequest()),
            ),
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              key: const ValueKey('employee-leave-adjustment-unit'),
              initialValue: _unit,
              decoration: InputDecoration(
                labelText: _adjustmentText(_locale, 'الوحدة *', 'Unit *', 'Unité *'),
              ),
              items: [
                DropdownMenuItem(value: 'days', child: Text(_adjustmentText(_locale, 'أيام', 'Days', 'Jours'))),
                DropdownMenuItem(value: 'hours', child: Text(_adjustmentText(_locale, 'ساعات', 'Hours', 'Heures'))),
              ],
              onChanged: _saving ? null : (value) => setState(() {
                if (value == _unit) return;
                _unit = value;
                _candidates = null;
                _candidateLedgerVersion = null;
                _expiryNone = false;
                _clearAllocationAmounts();
                _invalidateRequest();
              }),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              key: const ValueKey('employee-leave-adjustment-effective-on'),
              onPressed: _saving && !_loadingCandidates
                  ? null
                  : _chooseEffectiveDate,
              icon: const Icon(Icons.calendar_month_outlined),
              label: Text(_effectiveOn == null
                  ? _adjustmentText(_locale, 'اختر تاريخ السريان *', 'Choose effective date *', 'Choisir la date d’effet *')
                  : '${_adjustmentText(_locale, 'تاريخ السريان', 'Effective date', 'Date d’effet')}: ${_date(_effectiveOn!)}'),
            ),
            TextFormField(
              key: const ValueKey('employee-leave-adjustment-source-kind'),
              controller: _sourceKind,
              enabled: !_saving,
              maxLength: 80,
              decoration: InputDecoration(labelText: _adjustmentText(_locale, 'نوع المصدر *', 'Source kind *', 'Type de source *')),
              onChanged: (_) => setState(() => _invalidateRequest()),
            ),
            TextFormField(
              key: const ValueKey('employee-leave-adjustment-source-reference'),
              controller: _sourceReference,
              enabled: !_saving,
              maxLength: 320,
              decoration: InputDecoration(labelText: _adjustmentText(_locale, 'مرجع المصدر *', 'Source reference *', 'Référence de source *')),
              onChanged: (_) => setState(() => _invalidateRequest()),
            ),
            TextFormField(
              key: const ValueKey('employee-leave-adjustment-reason'),
              controller: _reason,
              enabled: !_saving,
              maxLength: 2000,
              maxLines: 3,
              decoration: InputDecoration(labelText: _adjustmentText(_locale, 'السبب *', 'Reason *', 'Motif *')),
              onChanged: (_) => setState(() => _invalidateRequest()),
            ),
            if (_displayCandidates case final candidates?) ...[
              const SizedBox(height: 8),
              Text(
                _adjustmentText(_locale, 'الدفعات المؤهلة', 'Eligible lots', 'Lots admissibles'),
                style: Theme.of(context).textTheme.titleSmall,
              ),
              if (candidates.isNotEmpty)
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: TextButton.icon(
                    key: const ValueKey('employee-leave-adjustment-fill-oldest'),
                    onPressed: _saving ? null : _fillOldestFirst,
                    icon: const Icon(Icons.playlist_add),
                    label: Text(_adjustmentText(_locale, 'تعبئة حسب الأقدم', 'Fill oldest first', 'Remplir les plus anciens d’abord')),
                  ),
                ),
              for (final candidate in candidates)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: [
                      Expanded(
                        flex: 3,
                        child: Text(
                          '${candidate['effective_on']} – ${candidate['expires_on'] ?? _adjustmentText(_locale, 'بلا انتهاء', 'No expiry date', 'Sans date d’expiration')}\n${candidate['available']} ${candidate['unit']}',
                          textDirection: TextDirection.ltr,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        flex: 2,
                        child: TextField(
                          key: ValueKey('employee-leave-adjustment-allocation-${candidate['lot_id']}'),
                          controller: _allocationAmounts[candidate['lot_id'] as String],
                          enabled: !_saving,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: InputDecoration(
                            labelText: _adjustmentText(_locale, 'المخصص', 'Allocate', 'Affecter'),
                          ),
                          onChanged: (_) => setState(() {
                            _pending = null;
                            _error = null;
                            _result = null;
                          }),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
            if (_notice != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(_notice!, key: const ValueKey('employee-leave-adjustment-notice')),
              ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  _error!,
                  key: const ValueKey('employee-leave-adjustment-error'),
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            const SizedBox(height: 8),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: FilledButton.icon(
                key: const ValueKey('employee-leave-adjustment-submit'),
                onPressed: _saving || _loadingCandidates || _leaveType == null
                        || (_amount.text.trim().startsWith('-') &&
                            _candidates != null &&
                            _candidates!.isEmpty &&
                            !_expiryNone)
                    ? null
                    : _startOrRetry,
                icon: _saving
                    ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.save_outlined),
                label: Text(_adjustmentText(_locale, 'تسجيل التعديل', 'Post adjustment', 'Enregistrer l’ajustement')),
              ),
            ),
            if (_result case final result?) ...[
              const Divider(height: 24),
              Text(_adjustmentText(_locale, 'تم تسجيل التعديل', 'Adjustment recorded', 'Ajustement enregistré'), style: Theme.of(context).textTheme.titleSmall),
              Text('${_adjustmentText(_locale, 'معرف الحركة', 'Entry ID', 'ID de l’écriture')}: ${result['entry']['id']}', textDirection: TextDirection.ltr),
              Text('${_adjustmentText(_locale, 'النوع', 'Event', 'Événement')}: ${_adjustmentText(_locale, 'تعديل', 'Adjustment', 'Ajustement')} · ${result['entry']['effective_on']}'),
              Text('${result['entry']['amount']} ${result['entry']['unit']}', textDirection: TextDirection.ltr),
              Text('${_adjustmentText(_locale, 'نسخة الحركة', 'Entry ledger version', 'Version de l’écriture')}: ${result['entry']['ledger_version']}'),
              Text('${_adjustmentText(_locale, 'الرصيد بعد التعديل', 'Balance after adjustment', 'Solde après ajustement')}: ${result['balance']}', textDirection: TextDirection.ltr),
              Text('${_adjustmentText(_locale, 'نسخة دفتر الحركات', 'Ledger version', 'Version du registre')}: ${result['ledger_version']}'),
              if (result['allocations'] is List && (result['allocations'] as List).isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(_adjustmentText(_locale, 'تخصيص الدفعات المسجل', 'Recorded lot allocations', 'Affectations de lots enregistrées')),
                for (final allocation in result['allocations'] as List)
                  if (allocation is Map)
                    Text(
                      '${allocation['lot_id']} · ${allocation['amount']} ${result['entry']['unit']}',
                      key: ValueKey('employee-leave-adjustment-result-allocation-${allocation['lot_id']}'),
                      textDirection: TextDirection.ltr,
                    ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

final class _PendingAdjustment {
  const _PendingAdjustment({
    required this.signature,
    required this.operationId,
    required this.ledgerVersion,
    required this.leaveType,
    required this.amount,
    required this.unit,
    required this.effectiveOn,
    required this.source,
    required this.reason,
    required this.allocations,
  });

  final String signature;
  final String operationId;
  final int ledgerVersion;
  final String leaveType;
  final String amount;
  final String unit;
  final String effectiveOn;
  final Map<String, String> source;
  final String reason;
  final List<Map<String, String>>? allocations;
}

final class _AdjustmentUnitMismatch implements Exception {
  const _AdjustmentUnitMismatch();
}
