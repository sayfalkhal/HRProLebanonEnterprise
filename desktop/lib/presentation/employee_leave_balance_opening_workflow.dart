import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/providers.dart';
import '../data/branch_record.dart';
import '../data/host_client.dart';

String _openingText(String locale, String ar, String en, String fr) =>
    locale == 'ar'
    ? ar
    : locale == 'fr'
    ? fr
    : en;

final class EmployeeLeaveBalanceOpeningWorkflow extends ConsumerStatefulWidget {
  const EmployeeLeaveBalanceOpeningWorkflow({
    required this.company,
    required this.employee,
    super.key,
  });

  final Company company;
  final EmployeeRecord employee;

  @override
  ConsumerState<EmployeeLeaveBalanceOpeningWorkflow> createState() =>
      _EmployeeLeaveBalanceOpeningWorkflowState();
}

final class _EmployeeLeaveBalanceOpeningWorkflowState
    extends ConsumerState<EmployeeLeaveBalanceOpeningWorkflow> {
  static const _leaveTypes = ['annual', 'sick', 'unpaid', 'personal', 'other'];
  final _formKey = GlobalKey<FormState>();
  final _amountController = TextEditingController();
  final _effectiveOnController = TextEditingController();
  final _sourceKindController = TextEditingController();
  final _sourceReferenceController = TextEditingController();
  final _reasonController = TextEditingController();
  final Map<String, ({String signature, String operation, String token})>
  _pendingReviews = {};
  String? _leaveType;
  String? _unit;
  DateTime? _effectiveOn;
  String? _pendingPrepareSignature;
  String? _pendingPrepareOperation;
  String? _pendingPrepareToken;
  List<Map<String, dynamic>> _requests = const [];
  String? _prepareError;
  String? _queueError;
  var _queueLoading = false;
  var _preparing = false;
  final Set<String> _reviewing = {};
  var _queueGeneration = 0;

  bool get _canManageSensitive =>
      widget.employee.canManage && widget.employee.canReadSensitive;

  String get _locale => Localizations.localeOf(context).languageCode;

  String _date(DateTime value) =>
      '${value.year.toString().padLeft(4, '0')}-'
      '${value.month.toString().padLeft(2, '0')}-'
      '${value.day.toString().padLeft(2, '0')}';

  String _leaveTypeLabel(String type) => switch (type) {
    'annual' => _openingText(_locale, 'سنوية', 'Annual', 'Annuelle'),
    'sick' => _openingText(_locale, 'مرضية', 'Sick', 'Maladie'),
    'unpaid' => _openingText(_locale, 'من دون أجر', 'Unpaid', 'Sans solde'),
    'personal' => _openingText(_locale, 'شخصية', 'Personal', 'Personnelle'),
    _ => _openingText(_locale, 'أخرى', 'Other', 'Autre'),
  };

  @override
  void initState() {
    super.initState();
    if (_canManageSensitive) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _loadQueue();
      });
    }
  }

  @override
  void dispose() {
    _amountController.dispose();
    _effectiveOnController.dispose();
    _sourceKindController.dispose();
    _sourceReferenceController.dispose();
    _reasonController.dispose();
    super.dispose();
  }

  Future<void> _loadQueue() async {
    if (!_canManageSensitive) return;
    final token = ref.read(sessionProvider);
    if (token == null) {
      setState(() {
        _requests = const [];
        _queueLoading = false;
        _queueError = _openingText(
          _locale,
          'تعذّر تحميل طلبات الافتتاح.',
          'Could not load opening requests.',
          'Impossible de charger les demandes d’ouverture.',
        );
      });
      return;
    }
    final generation = ++_queueGeneration;
    setState(() {
      _queueLoading = true;
      _queueError = null;
      _requests = const [];
    });
    try {
      final requests = await ref
          .read(hostProvider)
          .employeeLeaveBalanceOpeningRequests(
            token,
            widget.company.id,
            widget.employee,
          );
      if (!mounted ||
          generation != _queueGeneration ||
          ref.read(sessionProvider) != token) {
        return;
      }
      if (requests.any((request) => !_validRequest(request))) {
        setState(() {
          _queueError = _openingText(
            _locale,
            'استجابة قائمة طلبات الافتتاح غير صالحة.',
            'The opening-request queue response is invalid.',
            'La réponse de la file des demandes d’ouverture est invalide.',
          );
        });
      } else {
        setState(() => _requests = requests);
      }
    } catch (error) {
      if (!mounted ||
          generation != _queueGeneration ||
          ref.read(sessionProvider) != token) {
        return;
      }
      setState(() {
        _requests = const [];
        _queueError = error is HostError &&
                error.reason == ApiFailure.forbidden
            ? _openingText(
                _locale,
                'تتطلب قائمة المراجعة صلاحية إدارة الموظف وقراءة البيانات الحساسة.',
                'Review-queue access requires employee manage and sensitive-read permission.',
                'La file de révision exige les droits de gestion des employés et de lecture sensible.',
              )
            : _openingText(
                _locale,
                'تعذّر تحميل طلبات الافتتاح.',
                'Could not load opening requests.',
                'Impossible de charger les demandes d’ouverture.',
              );
      });
    } finally {
      if (mounted && generation == _queueGeneration) {
        setState(() => _queueLoading = false);
      }
    }
  }

  bool _validRequest(Map<String, dynamic> request) {
    final source = request['source'];
    return request['id'] is String &&
        _uuid.hasMatch(request['id'] as String) &&
        _leaveTypes.contains(request['leave_type']) &&
        request['amount'] is String &&
        _decimal.hasMatch(request['amount'] as String) &&
        const {'days', 'hours'}.contains(request['unit']) &&
        request['effective_on'] is String &&
        _validDate(request['effective_on'] as String) &&
        source is Map &&
        source['kind'] is String &&
        source['reference'] is String &&
        (source['kind'] as String).isNotEmpty &&
        (source['reference'] as String).isNotEmpty &&
        request['reason'] is String &&
        (request['reason'] as String).isNotEmpty &&
        request['submitted_by'] is String &&
        request['submitted_at'] is String &&
        request['status'] == 'pending' &&
        request['ledger_version'] is int &&
        (request['ledger_version'] as int) >= 0;
  }

  bool _validDate(String value) {
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) return false;
    final parsed = DateTime.tryParse('${value}T00:00:00Z');
    return parsed != null && _date(parsed) == value;
  }

  static final _uuid = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
  );
  static final _decimal = RegExp(
    r'^(0|[1-9][0-9]{0,17})(\.[0-9]{1,6})?$',
  );

  Future<void> _chooseDate() async {
    final selected = await showDatePicker(
      context: context,
      initialDate: _effectiveOn ?? DateTime.now(),
      firstDate: DateTime(1),
      lastDate: DateTime(9999, 12, 31),
    );
    if (selected == null || !mounted) return;
    setState(() {
      _effectiveOn = DateTime(selected.year, selected.month, selected.day);
      _effectiveOnController.text = _date(_effectiveOn!);
    });
  }

  String? _decimalValidation(String? value) {
    final trimmed = value?.trim() ?? '';
    if (!_decimal.hasMatch(trimmed) ||
        trimmed.replaceAll('.', '').split('').every((digit) => digit == '0')) {
      return _openingText(
        _locale,
        'أدخل مقداراً موجباً حتى 18 رقماً صحيحاً و6 منازل عشرية.',
        'Enter a positive amount with up to 18 integer digits and 6 fractional places.',
        'Saisissez un montant positif avec au plus 18 chiffres entiers et 6 décimales.',
      );
    }
    return null;
  }

  String? _sourceKindValidation(String? value) => _boundedRequired(
    value,
    maximum: 80,
    labelAr: 'نوع المصدر',
    labelEn: 'Source kind',
    labelFr: 'Type de source',
  );

  String? _sourceReferenceValidation(String? value) => _boundedRequired(
    value,
    maximum: 320,
    labelAr: 'مرجع المصدر',
    labelEn: 'Source reference',
    labelFr: 'Référence de source',
  );

  String? _reasonValidation(String? value) => _boundedRequired(
    value,
    maximum: 2000,
    labelAr: 'السبب',
    labelEn: 'Reason',
    labelFr: 'Motif',
  );

  String? _boundedRequired(
    String? value, {
    required int maximum,
    required String labelAr,
    required String labelEn,
    required String labelFr,
  }) {
    final text = value?.trim() ?? '';
    if (text.isEmpty || text.runes.length > maximum || text.contains('\u0000')) {
      return _openingText(
        _locale,
        'أدخل $labelAr من حرف واحد إلى $maximum حرفاً.',
        'Enter $labelEn using 1 to $maximum characters.',
        'Saisissez $labelFr avec 1 à $maximum caractères.',
      );
    }
    return null;
  }

  Future<void> _prepare() async {
    if (!_canManageSensitive || !_formKey.currentState!.validate()) return;
    final token = ref.read(sessionProvider);
    final leaveType = _leaveType;
    final unit = _unit;
    final effectiveOn = _effectiveOn;
    if (token == null || leaveType == null || unit == null || effectiveOn == null) {
      return;
    }
    final amount = _amountController.text.trim();
    final source = {
      'kind': _sourceKindController.text.trim(),
      'reference': _sourceReferenceController.text.trim(),
    };
    final reason = _reasonController.text.trim();
    final signature = jsonEncode([
      leaveType,
      amount,
      unit,
      _date(effectiveOn),
      source,
      reason,
    ]);
    final samePending = _pendingPrepareSignature == signature &&
        _pendingPrepareOperation != null &&
        _pendingPrepareToken == token;
    final operation = samePending
        ? _pendingPrepareOperation!
        : newOperationId();
    _pendingPrepareSignature = signature;
    _pendingPrepareOperation = operation;
    _pendingPrepareToken = token;
    setState(() {
      _preparing = true;
      _prepareError = null;
    });
    try {
      final response = await ref
          .read(hostProvider)
          .prepareEmployeeLeaveBalanceOpening(
            token,
            widget.company.id,
            widget.employee,
            operationId: operation,
            leaveType: leaveType,
            amount: amount,
            unit: unit,
            effectiveOn: _date(effectiveOn),
            source: source,
            reason: reason,
          );
      final request = response['request'];
      if (request is! Map ||
          request['id'] is! String ||
          request['status'] != 'pending') {
        throw const FormatException('Invalid opening prepare response');
      }
      _pendingPrepareSignature = null;
      _pendingPrepareOperation = null;
      _pendingPrepareToken = null;
      _formKey.currentState?.reset();
      _amountController.clear();
      _effectiveOnController.clear();
      _sourceKindController.clear();
      _sourceReferenceController.clear();
      _reasonController.clear();
      setState(() {
        _leaveType = null;
        _unit = null;
        _effectiveOn = null;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _openingText(
              _locale,
              'أُرسل الطلب للمراجعة المستقلة.',
              'Opening request submitted for independent review.',
              'Demande d’ouverture envoyée pour révision indépendante.',
            ),
          ),
        ),
      );
      await _loadQueue();
    } catch (error) {
      if (!mounted) return;
      if (error is HostError && error.reason == ApiFailure.conflict) {
        _pendingPrepareSignature = null;
        _pendingPrepareOperation = null;
        _pendingPrepareToken = null;
        setState(() {
          _prepareError = _openingText(
            _locale,
            'يوجد طلب افتتاح معلّق لهذا النوع أو تعذّر إنشاء الطلب. حدّث قائمة المراجعة.',
            'A pending opening may already exist for this leave type, or the request could not be created. Refresh the review queue.',
            'Une demande est peut-être déjà en attente pour ce type de congé. Actualisez la file de révision.',
          );
        });
        await _loadQueue();
      } else if (error is HostError && error.reason == ApiFailure.forbidden) {
        setState(() {
          _prepareError = _openingText(
            _locale,
            'تتطلب هذه العملية صلاحية إدارة الموظف وقراءة البيانات الحساسة.',
            'This action requires employee manage and sensitive-read permission.',
            'Cette action exige les droits de gestion des employés et de lecture sensible.',
          );
        });
      } else {
        setState(() {
          _prepareError = _openingText(
            _locale,
            'تعذّر تأكيد نتيجة الإرسال. أعد المحاولة دون تغيير البيانات لإعادة استخدام معرف العملية نفسه.',
            'The submission result could not be confirmed. Retry without changing the draft to reuse the same operation ID.',
            'Le résultat de l’envoi n’a pas pu être confirmé. Réessayez sans modifier le brouillon pour réutiliser le même identifiant d’opération.',
          );
        });
      }
    } finally {
      if (mounted) setState(() => _preparing = false);
    }
  }

  Future<void> _review(Map<String, dynamic> request, String decision) async {
    if (!_canManageSensitive) return;
    final token = ref.read(sessionProvider);
    if (token == null) return;
    final requestId = request['id'] as String;
    final ledgerVersion = request['ledger_version'] as int;
    final signature = jsonEncode([requestId, decision, ledgerVersion]);
    final pending = _pendingReviews[requestId];
    final operation = pending != null &&
            pending.signature == signature &&
            pending.token == token
        ? pending.operation
        : newOperationId();
    _pendingReviews[requestId] = (
      signature: signature,
      operation: operation,
      token: token,
    );
    setState(() {
      _reviewing.add(requestId);
      _queueError = null;
    });
    try {
      final response = await ref
          .read(hostProvider)
          .reviewEmployeeLeaveBalanceOpening(
            token,
            widget.company.id,
            widget.employee,
            requestId,
            decision: decision,
            ledgerVersion: ledgerVersion,
            operationId: operation,
          );
      final result = response['request'];
      final expectedStatus = decision == 'approve' ? 'approved' : 'rejected';
      if (result is! Map ||
          result['id'] != requestId ||
          result['status'] != expectedStatus ||
          response['ledger_version'] is! int) {
        throw const FormatException('Invalid opening review response');
      }
      _pendingReviews.remove(requestId);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            decision == 'approve'
                ? _openingText(
                    _locale,
                    'تمت الموافقة وتسجيل الرصيد الافتتاحي.',
                    'Opening approved and recorded.',
                    'Ouverture approuvée et enregistrée.',
                  )
                : _openingText(
                    _locale,
                    'رُفض الطلب دون تغيير دفتر الرصيد.',
                    'Request rejected without changing the balance ledger.',
                    'Demande rejetée sans modifier le registre du solde.',
                  ),
          ),
        ),
      );
      await _loadQueue();
    } catch (error) {
      if (!mounted) return;
      if (error is HostError && error.reason == ApiFailure.conflict) {
        _pendingReviews.remove(requestId);
        setState(() {
          _queueError = _openingText(
            _locale,
            'تغيّرت نسخة الدفتر أو تمت مراجعة الطلب. حدّث القائمة قبل المراجعة.',
            'The ledger version changed or the request was reviewed. Refresh the queue before reviewing again.',
            'La version du registre a changé ou la demande a été révisée. Actualisez la file avant de réessayer.',
          );
        });
        await _loadQueue();
      } else if (error is HostError && error.reason == ApiFailure.forbidden) {
        setState(() {
          _queueError = _openingText(
            _locale,
            'تتطلب المراجعة صلاحية إدارة الموظف وقراءة البيانات الحساسة. لا يستطيع المُعِد مراجعة طلبه.',
            'Review requires employee manage and sensitive-read permission. The preparer cannot review their own request.',
            'La révision exige les droits de gestion des employés et de lecture sensible. Le préparateur ne peut pas réviser sa propre demande.',
          );
        });
      } else {
        setState(() {
          _queueError = _openingText(
            _locale,
            'تعذّر تأكيد نتيجة المراجعة. أعد المحاولة دون تغيير القرار لإعادة استخدام معرف العملية نفسه.',
            'The review result could not be confirmed. Retry the same decision to reuse the same operation ID.',
            'Le résultat de la révision n’a pas pu être confirmé. Réessayez la même décision pour réutiliser l’identifiant d’opération.',
          );
        });
      }
    } finally {
      if (mounted) {
        setState(() => _reviewing.remove(requestId));
      }
    }
  }

  Widget _buildForm(BuildContext context) {
    final gap = const SizedBox(height: 10);
    return Form(
      key: _formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DropdownButtonFormField<String>(
            key: const ValueKey('employee-leave-opening-type'),
            initialValue: _leaveType,
            decoration: InputDecoration(
              labelText: _openingText(_locale, 'نوع الإجازة *', 'Leave type *', 'Type de congé *'),
            ),
            items: [
              for (final type in _leaveTypes)
                DropdownMenuItem(value: type, child: Text(_leaveTypeLabel(type))),
            ],
            validator: (value) => value == null
                ? _openingText(_locale, 'اختر نوع الإجازة.', 'Select a leave type.', 'Sélectionnez un type de congé.')
                : null,
            onChanged: _preparing ? null : (value) => setState(() => _leaveType = value),
          ),
          gap,
          TextFormField(
            key: const ValueKey('employee-leave-opening-amount'),
            controller: _amountController,
            enabled: !_preparing,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            maxLength: 25,
            decoration: InputDecoration(
              labelText: _openingText(_locale, 'المقدار الافتتاحي *', 'Opening amount *', 'Montant d’ouverture *'),
            ),
            validator: _decimalValidation,
          ),
          gap,
          DropdownButtonFormField<String>(
            key: const ValueKey('employee-leave-opening-unit'),
            initialValue: _unit,
            decoration: InputDecoration(
              labelText: _openingText(_locale, 'الوحدة *', 'Unit *', 'Unité *'),
            ),
            items: [
              DropdownMenuItem(value: 'days', child: Text(_openingText(_locale, 'أيام', 'Days', 'Jours'))),
              DropdownMenuItem(value: 'hours', child: Text(_openingText(_locale, 'ساعات', 'Hours', 'Heures'))),
            ],
            validator: (value) => value == null
                ? _openingText(_locale, 'اختر الوحدة.', 'Select a unit.', 'Sélectionnez une unité.')
                : null,
            onChanged: _preparing ? null : (value) => setState(() => _unit = value),
          ),
          gap,
          TextFormField(
            key: const ValueKey('employee-leave-opening-effective-on'),
            controller: _effectiveOnController,
            readOnly: true,
            enabled: !_preparing,
            decoration: InputDecoration(
              labelText: _openingText(_locale, 'تاريخ السريان *', 'Effective date *', 'Date d’effet *'),
              suffixIcon: const Icon(Icons.calendar_month_outlined),
            ),
            onTap: _preparing ? null : _chooseDate,
            validator: (value) => _effectiveOn == null
                ? _openingText(_locale, 'اختر تاريخ السريان.', 'Select an effective date.', 'Sélectionnez une date d’effet.')
                : null,
          ),
          gap,
          TextFormField(
            key: const ValueKey('employee-leave-opening-source-kind'),
            controller: _sourceKindController,
            enabled: !_preparing,
            maxLength: 80,
            decoration: InputDecoration(
              labelText: _openingText(_locale, 'نوع المصدر *', 'Source kind *', 'Type de source *'),
            ),
            validator: _sourceKindValidation,
          ),
          gap,
          TextFormField(
            key: const ValueKey('employee-leave-opening-source-reference'),
            controller: _sourceReferenceController,
            enabled: !_preparing,
            maxLength: 320,
            decoration: InputDecoration(
              labelText: _openingText(_locale, 'مرجع المصدر *', 'Source reference *', 'Référence de source *'),
            ),
            validator: _sourceReferenceValidation,
          ),
          gap,
          TextFormField(
            key: const ValueKey('employee-leave-opening-reason'),
            controller: _reasonController,
            enabled: !_preparing,
            maxLength: 2000,
            minLines: 2,
            maxLines: 4,
            decoration: InputDecoration(
              labelText: _openingText(_locale, 'السبب *', 'Reason *', 'Motif *'),
            ),
            validator: _reasonValidation,
          ),
          if (_prepareError != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                _prepareError!,
                key: const ValueKey('employee-leave-opening-prepare-error'),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: FilledButton.icon(
              key: const ValueKey('employee-leave-opening-prepare'),
              onPressed: _preparing ? null : _prepare,
              icon: _preparing
                  ? const SizedBox.square(
                      dimension: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.send_outlined),
              label: Text(_openingText(_locale, 'إرسال للمراجعة', 'Submit for review', 'Envoyer pour révision')),
            ),
          ),
        ],
      ),
    );
  }

  Widget _requestCard(Map<String, dynamic> request) {
    final id = request['id'] as String;
    final source = Map<String, dynamic>.from(request['source'] as Map);
    final busy = _reviewing.contains(id);
    return Card(
      key: ValueKey('employee-leave-opening-request-$id'),
      margin: const EdgeInsets.only(top: 10),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '${_leaveTypeLabel(request['leave_type'] as String)} · ${request['amount']} ${request['unit']}',
              style: Theme.of(context).textTheme.titleSmall,
            ),
            Text(
              '${request['effective_on']} · ${_openingText(_locale, 'بانتظار المراجعة', 'Pending review', 'En attente de révision')}',
            ),
            Text('${source['kind']} · ${source['reference']}'),
            Text(request['reason'] as String),
            Text(
              '${_openingText(_locale, 'مُعِدّ الطلب', 'Prepared by', 'Préparé par')}: ${request['submitted_by']} · ${request['submitted_at']}',
            ),
            Text(
              '${_openingText(_locale, 'نسخة الدفتر للمراجعة', 'Ledger version for review', 'Version du registre à réviser')}: ${request['ledger_version']}',
            ),
            const SizedBox(height: 8),
            Text(
              _openingText(
                _locale,
                'يجب أن يراجع الطلب مستخدم آخر غير مُعِدّه.',
                'A different user from the preparer must review this request.',
                'Un autre utilisateur que le préparateur doit réviser cette demande.',
              ),
            ),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              children: [
                OutlinedButton(
                  key: ValueKey('employee-leave-opening-reject-$id'),
                  onPressed: busy ? null : () => _review(request, 'reject'),
                  child: Text(_openingText(_locale, 'رفض', 'Reject', 'Rejeter')),
                ),
                FilledButton(
                  key: ValueKey('employee-leave-opening-approve-$id'),
                  onPressed: busy ? null : () => _review(request, 'approve'),
                  child: Text(_openingText(_locale, 'موافقة', 'Approve', 'Approuver')),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_canManageSensitive) {
      return Padding(
        padding: const EdgeInsets.only(top: 20),
        child: Text(
          _openingText(
            _locale,
            'تتطلب إدارة الأرصدة الافتتاحية صلاحية إدارة الموظف وقراءة البيانات الحساسة.',
            'Preparing and reviewing opening balances requires employee manage and sensitive-read permission.',
            'La préparation et la révision des soldes d’ouverture exigent les droits de gestion des employés et de lecture sensible.',
          ),
          key: const ValueKey('employee-leave-opening-permission-required'),
        ),
      );
    }
    return Column(
      key: const ValueKey('employee-leave-balance-opening-workflow'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Divider(height: 28),
        Text(
          _openingText(
            _locale,
            'طلب رصيد افتتاحي',
            'Opening balance request',
            'Demande de solde d’ouverture',
          ),
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 6),
        Text(
          _openingText(
            _locale,
            'يُسجّل الطلب بعد مراجعة مستقلة من مستخدم مخوّل آخر. لا يغيّر الإرسال الرصيد.',
            'The request is recorded only after an independent authorized reviewer approves it. Submission alone does not change the balance.',
            'La demande n’est enregistrée qu’après approbation indépendante par un autre utilisateur autorisé. L’envoi seul ne modifie pas le solde.',
          ),
        ),
        const SizedBox(height: 12),
        _buildForm(context),
        const Divider(height: 32),
        Row(
          children: [
            Expanded(
              child: Text(
                _openingText(_locale, 'طلبات بانتظار المراجعة', 'Pending opening requests', 'Demandes d’ouverture en attente'),
                style: Theme.of(context).textTheme.titleSmall,
              ),
            ),
            IconButton(
              key: const ValueKey('employee-leave-opening-queue-refresh'),
              tooltip: _openingText(_locale, 'تحديث', 'Refresh', 'Actualiser'),
              onPressed: _queueLoading ? null : _loadQueue,
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        if (_queueLoading) const LinearProgressIndicator(),
        if (_queueError != null)
          Text(
            _queueError!,
            key: const ValueKey('employee-leave-opening-queue-error'),
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        if (!_queueLoading && _queueError == null && _requests.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Text(
              _openingText(_locale, 'لا توجد طلبات معلّقة.', 'No pending opening requests.', 'Aucune demande d’ouverture en attente.'),
              key: const ValueKey('employee-leave-opening-queue-empty'),
            ),
          ),
        if (_requests.isNotEmpty)
          for (final request in _requests) _requestCard(request),
      ],
    );
  }
}
