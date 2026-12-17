import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/providers.dart';
import '../data/branch_record.dart';
import '../data/host_client.dart';

String _loanText(BuildContext context, String ar, String en, String fr) =>
    switch (Localizations.localeOf(context).languageCode) {
      'ar' => ar,
      'fr' => fr,
      _ => en,
    };

String _isoDate(DateTime value) =>
    '${value.year.toString().padLeft(4, '0')}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';

int? _minorUnits(Object? value) {
  final match = RegExp(r'^(\d{1,12})(?:\.(\d{1,2}))?$').firstMatch('$value');
  if (match == null) return null;
  final whole = int.tryParse(match.group(1)!);
  final fraction = int.tryParse((match.group(2) ?? '').padRight(2, '0'));
  if (whole == null || fraction == null) return null;
  return whole * 100 + fraction;
}

class EmployeeLoansDialog extends ConsumerStatefulWidget {
  const EmployeeLoansDialog({
    required this.company,
    required this.employee,
    required this.canManage,
    this.canRecordPayrollCollection = false,
    this.canApprovePayrollCollection = false,
    super.key,
  });

  final Company company;
  final EmployeeRecord employee;
  final bool canManage;
  final bool canRecordPayrollCollection;
  final bool canApprovePayrollCollection;

  @override
  ConsumerState<EmployeeLoansDialog> createState() =>
      _EmployeeLoansDialogState();
}

class _EmployeeLoansDialogState extends ConsumerState<EmployeeLoansDialog> {
  List<Map<String, dynamic>> _items = [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final token = ref.read(sessionProvider);
    if (token == null) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final items = await ref
          .read(hostProvider)
          .employeeLoans(token, widget.company.id, widget.employee);
      if (mounted) setState(() => _items = items);
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = _loanText(
            context,
            'تعذّر تحميل السلف والقروض. تحقق من صلاحية البيانات الحساسة.',
            'Could not load loans and advances. Check sensitive-data access.',
            'Impossible de charger les prêts. Vérifiez les accès aux données sensibles.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _add() async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => _LoanRequestDialog(
        company: widget.company,
        employee: widget.employee,
      ),
    );
    if (saved == true && mounted) await _load();
  }

  Future<void> _status(Map<String, dynamic> loan, String status) async {
    final token = ref.read(sessionProvider);
    if (token == null) return;
    final decision = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          status == 'approved'
              ? _loanText(
                  context,
                  'الموافقة على السلفة',
                  'Approve request',
                  'Approuver la demande',
                )
              : _loanText(
                  context,
                  'رفض الطلب',
                  'Reject request',
                  'Refuser la demande',
                ),
        ),
        content: Text(
          _loanText(
            context,
            'سيُحفظ القرار في سجل التدقيق.',
            'The decision will be recorded in the audit history.',
            'La décision sera enregistrée dans l’audit.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(_loanText(context, 'إلغاء', 'Cancel', 'Annuler')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(
              status == 'approved'
                  ? _loanText(context, 'موافقة', 'Approve', 'Approuver')
                  : _loanText(context, 'رفض', 'Reject', 'Refuser'),
            ),
          ),
        ],
      ),
    );
    if (decision != true) return;
    try {
      await ref
          .read(hostProvider)
          .setEmployeeLoanStatus(
            token,
            widget.company.id,
            widget.employee,
            loan,
            newOperationId(),
            status,
          );
      if (mounted) await _load();
    } catch (_) {
      if (mounted) _showError();
    }
  }

  Future<void> _pay(Map<String, dynamic> loan) async {
    final paid = await showDialog<bool>(
      context: context,
      builder: (_) => _LoanPaymentDialog(
        company: widget.company,
        employee: widget.employee,
        loan: loan,
      ),
    );
    if (paid == true && mounted) await _load();
  }

  Future<void> _recordPayrollEvidence(
    Map<String, dynamic> loan,
    Map<String, dynamic> installment,
  ) async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => _PayrollCollectionEvidenceDialog(
        company: widget.company,
        employee: widget.employee,
        loan: loan,
        installment: installment,
      ),
    );
    if (saved == true && mounted) await _load();
  }

  Future<void> _approvePayrollEvidence() async {
    final approved = await showDialog<bool>(
      context: context,
      builder: (_) => _PayrollCollectionDecisionDialog(
        company: widget.company,
        approve: true,
      ),
    );
    if (approved == true && mounted) await _load();
  }

  Future<void> _reversePayrollEvidence() async {
    final reversed = await showDialog<bool>(
      context: context,
      builder: (_) => _PayrollCollectionDecisionDialog(
        company: widget.company,
        approve: false,
      ),
    );
    if (reversed == true && mounted) await _load();
  }

  Future<void> _history(Map<String, dynamic> loan) async {
    final token = ref.read(sessionProvider);
    if (token == null) return;
    try {
      final rows = await ref
          .read(hostProvider)
          .employeeLoanHistory(
            token,
            widget.company.id,
            widget.employee,
            loan['id'] as String,
          );
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(
            _loanText(
              context,
              'حركات السلفة',
              'Loan activity',
              'Historique du prêt',
            ),
          ),
          content: SizedBox(
            width: 520,
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final row in rows)
                  ListTile(
                    leading: const Icon(Icons.history),
                    title: Text(
                      _historyLabel(context, row['action'] as String),
                    ),
                    subtitle: Text(
                      '${row['occurred_at']}',
                      textDirection: TextDirection.ltr,
                    ),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(_loanText(context, 'إغلاق', 'Close', 'Fermer')),
            ),
          ],
        ),
      );
    } catch (_) {
      if (mounted) _showError();
    }
  }

  String _historyLabel(BuildContext context, String action) => switch (action) {
    'requested' => _loanText(context, 'طُلبت', 'Requested', 'Demandé'),
    'approved' => _loanText(context, 'تمت الموافقة', 'Approved', 'Approuvé'),
    'rejected' => _loanText(context, 'رُفضت', 'Rejected', 'Refusé'),
    'paid' => _loanText(context, 'سُدّدت بالكامل', 'Paid off', 'Remboursé'),
    _ => _loanText(
      context,
      'سُجّل تسديد',
      'Payment recorded',
      'Paiement enregistré',
    ),
  };

  void _showError() {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          _loanText(
            context,
            'تعذّر حفظ العملية أو تحميل السجل. تحقق من الصلاحيات والاتصال.',
            'Could not save the change or load the record. Check access and connection.',
            'Impossible d’enregistrer ou de charger. Vérifiez les accès et la connexion.',
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Dialog(
    child: SizedBox(
      width: 900,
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
                      Text(
                        _loanText(
                          context,
                          'السلف والقروض',
                          'Loans and advances',
                          'Prêts et avances',
                        ),
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      Text(widget.employee.employeeNo),
                    ],
                  ),
                ),
                IconButton(onPressed: _load, icon: const Icon(Icons.refresh)),
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _error != null
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(_error!),
                    ),
                  )
                : _items.isEmpty
                ? Center(
                    child: Text(
                      _loanText(
                        context,
                        'لا توجد سلف أو قروض مسجلة.',
                        'No loans or advances recorded.',
                        'Aucun prêt ni avance enregistré.',
                      ),
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.all(16),
                    itemCount: _items.length,
                    itemBuilder: (context, index) => _LoanCard(
                      loan: _items[index],
                      canManage: widget.canManage,
                      canRecordPayrollCollection:
                          widget.canRecordPayrollCollection,
                      canApprovePayrollCollection:
                          widget.canApprovePayrollCollection,
                      onStatus: (status) => _status(_items[index], status),
                      onPay: () => _pay(_items[index]),
                      onRecordCollection: (installment) =>
                          _recordPayrollEvidence(_items[index], installment),
                      onApproveCollection: _approvePayrollEvidence,
                      onReverseCollection: _reversePayrollEvidence,
                      onHistory: () => _history(_items[index]),
                    ),
                  ),
          ),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: Text(_loanText(context, 'إغلاق', 'Close', 'Fermer')),
                ),
                const SizedBox(width: 8),
                FilledButton.icon(
                  onPressed: widget.canManage ? _add : null,
                  icon: const Icon(Icons.add),
                  label: Text(
                    _loanText(
                      context,
                      'تسجيل طلب',
                      'New request',
                      'Nouvelle demande',
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

class _LoanCard extends StatelessWidget {
  const _LoanCard({
    required this.loan,
    required this.canManage,
    required this.canRecordPayrollCollection,
    required this.canApprovePayrollCollection,
    required this.onStatus,
    required this.onPay,
    required this.onRecordCollection,
    required this.onApproveCollection,
    required this.onReverseCollection,
    required this.onHistory,
  });

  final Map<String, dynamic> loan;
  final bool canManage;
  final bool canRecordPayrollCollection;
  final bool canApprovePayrollCollection;
  final ValueChanged<String> onStatus;
  final VoidCallback onPay;
  final ValueChanged<Map<String, dynamic>> onRecordCollection;
  final VoidCallback onApproveCollection;
  final VoidCallback onReverseCollection;
  final VoidCallback onHistory;

  @override
  Widget build(BuildContext context) {
    final details = Map<String, dynamic>.from(loan['details'] as Map);
    final status = loan['status'] as String;
    final currency = loan['currency'] as String;
    final type = loan['loan_type'] == 'advance'
        ? _loanText(context, 'سلفة', 'Advance', 'Avance')
        : _loanText(context, 'قرض', 'Loan', 'Prêt');
    final label = switch (status) {
      'approved' => _loanText(context, 'موافق عليه', 'Approved', 'Approuvé'),
      'rejected' => _loanText(context, 'مرفوض', 'Rejected', 'Refusé'),
      'paid' => _loanText(context, 'مسدّد', 'Paid', 'Remboursé'),
      _ => _loanText(
        context,
        'بانتظار الموافقة',
        'Pending approval',
        'En attente',
      ),
    };
    final installments = (details['installments'] as List? ?? const [])
        .map((item) => Map<String, dynamic>.from(item as Map))
        .toList();
    final payments = (details['payments'] as List? ?? const [])
        .map((item) => Map<String, dynamic>.from(item as Map))
        .toList();
    final balanceMinor = _minorUnits(details['balance']);
    final pendingInstallments = installments.where((item) {
      final remaining = _minorUnits(item['remaining']);
      return remaining != null && remaining > 0;
    }).toList();
    final nextInstallment =
        pendingInstallments.isEmpty ? null : pendingInstallments.first;
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 10,
              children: [
                Text(
                  '$type · $currency ${details['principal']}',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                Chip(label: Text(label)),
              ],
            ),
            Text(
              '${_loanText(context, 'الرصيد المتبقي', 'Outstanding', 'Solde restant')}: $currency ${details['balance']}',
              textDirection: TextDirection.ltr,
            ),
            if (balanceMinor != null &&
                balanceMinor > 0 &&
                nextInstallment != null)
              Text(
                '${_loanText(context, 'القسط القادم', 'Next installment', 'Prochaine échéance')}: ${nextInstallment['due_on']} · $currency ${nextInstallment['remaining']}',
                textDirection: TextDirection.ltr,
              ),
            if ((details['purpose'] as String? ?? '').isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(details['purpose'] as String),
              ),
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: Text(
                _loanText(
                  context,
                  'جدول الأقساط والحركات',
                  'Installments and payments',
                  'Échéances et paiements',
                ),
              ),
              children: [
                for (final item in installments)
                  ListTile(
                    dense: true,
                    title: Text(
                      '${item['due_on']} · $currency ${item['amount']}',
                      textDirection: TextDirection.ltr,
                    ),
                    subtitle: Text(
                      '${_loanText(context, 'المتبقي', 'Remaining', 'Restant')}: $currency ${item['remaining']}',
                      textDirection: TextDirection.ltr,
                    ),
                    trailing: canRecordPayrollCollection &&
                            status == 'approved' &&
                            item['remaining'] == item['amount']
                        ? IconButton(
                            tooltip: _loanText(
                              context,
                              'إثبات التحصيل من مسير الرواتب',
                              'Record payroll collection evidence',
                              'Enregistrer la preuve de retenue',
                            ),
                            onPressed: () => onRecordCollection(item),
                            icon: const Icon(Icons.receipt_long_outlined),
                          )
                        : null,
                  ),
                for (final item in payments)
                  ListTile(
                    dense: true,
                    leading: const Icon(Icons.payments_outlined),
                    title: Text(
                      '${item['paid_on']} · $currency ${item['amount']}',
                      textDirection: TextDirection.ltr,
                    ),
                    subtitle: Text(
                      _paymentMethod(context, item['method'] as String),
                    ),
                  ),
              ],
            ),
            Wrap(
              spacing: 8,
              children: [
                TextButton.icon(
                  onPressed: onHistory,
                  icon: const Icon(Icons.history),
                  label: Text(
                    _loanText(context, 'سجل التدقيق', 'Activity', 'Historique'),
                  ),
                ),
                if (canManage && status == 'pending') ...[
                  FilledButton.icon(
                    onPressed: () => onStatus('approved'),
                    icon: const Icon(Icons.check),
                    label: Text(
                      _loanText(context, 'موافقة', 'Approve', 'Approuver'),
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => onStatus('rejected'),
                    icon: const Icon(Icons.close),
                    label: Text(_loanText(context, 'رفض', 'Reject', 'Refuser')),
                  ),
                ],
                if (canManage &&
                    status == 'approved' &&
                    balanceMinor != null &&
                    balanceMinor > 0)
                  FilledButton.icon(
                    onPressed: onPay,
                    icon: const Icon(Icons.payments_outlined),
                    label: Text(
                      _loanText(
                        context,
                        'تسجيل تسديد خارج الرواتب',
                        'Record off-payroll payment',
                        'Enregistrer un paiement hors paie',
                      ),
                    ),
                  ),
                if (canApprovePayrollCollection)
                  OutlinedButton.icon(
                    onPressed: onApproveCollection,
                    icon: const Icon(Icons.verified_outlined),
                    label: Text(
                      _loanText(
                        context,
                        'مطابقة واعتماد إثبات التحصيل',
                        'Match and approve collection evidence',
                        'Vérifier et approuver la preuve',
                      ),
                    ),
                  ),
                if (canApprovePayrollCollection)
                  TextButton.icon(
                    onPressed: onReverseCollection,
                    icon: const Icon(Icons.undo),
                    label: Text(
                      _loanText(
                        context,
                        'عكس تحصيل معتمد',
                        'Reverse approved collection',
                        'Annuler un recouvrement approuvé',
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  String _paymentMethod(BuildContext context, String method) =>
      switch (method) {
        'payroll' => _loanText(
          context,
          'تحصيل عبر مسير الرواتب',
          'Payroll collection',
          'Retenue sur paie',
        ),
        'cash' => _loanText(context, 'نقداً', 'Cash', 'Espèces'),
        'bank' => _loanText(
          context,
          'تحويل مصرفي',
          'Bank transfer',
          'Virement',
        ),
        _ => _loanText(context, 'أخرى', 'Other', 'Autre'),
      };
}

class _PayrollCollectionEvidenceDialog extends ConsumerStatefulWidget {
  const _PayrollCollectionEvidenceDialog({
    required this.company,
    required this.employee,
    required this.loan,
    required this.installment,
  });

  final Company company;
  final EmployeeRecord employee;
  final Map<String, dynamic> loan;
  final Map<String, dynamic> installment;

  @override
  ConsumerState<_PayrollCollectionEvidenceDialog> createState() =>
      _PayrollCollectionEvidenceDialogState();
}

class _PayrollCollectionEvidenceDialogState
    extends ConsumerState<_PayrollCollectionEvidenceDialog> {
  final _run = TextEditingController();
  final _line = TextEditingController();
  final _payment = TextEditingController();
  final _reference = TextEditingController();
  bool _saving = false;

  @override
  void dispose() {
    _run.dispose();
    _line.dispose();
    _payment.dispose();
    _reference.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final token = ref.read(sessionProvider);
    final lineNo = int.tryParse(_line.text.trim());
    final run = _run.text.trim();
    final payment = _payment.text.trim();
    final reference = _reference.text.trim();
    if (token == null ||
        lineNo == null ||
        lineNo < 1 ||
        run.isEmpty ||
        payment.isEmpty ||
        reference.isEmpty) {
      return;
    }
    setState(() => _saving = true);
    try {
      await ref.read(hostProvider).recordPayrollLoanCollectionEvidence(
        token,
        widget.company.id,
        run,
        widget.employee.id,
        widget.loan['id'] as String,
        widget.installment['id'] as String,
        lineNo,
        payment,
        widget.loan['currency'] as String,
        widget.installment['amount'] as String,
        reference,
        newOperationId(),
      );
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _loanText(
                context,
                'تعذر حفظ إثبات التحصيل. تحقق من المسير والقسط والدفعة والصلاحية.',
                'Could not record evidence. Check the run, installment, payment and access.',
                'Impossible d’enregistrer la preuve. Vérifiez le bulletin, l’échéance, le paiement et l’accès.',
              ),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      _loanText(
        context,
        'تسجيل إثبات تحصيل القسط',
        'Record installment collection evidence',
        'Enregistrer la preuve de recouvrement',
      ),
    ),
    content: SizedBox(
      width: 480,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '${widget.loan['currency']} ${widget.installment['amount']} · ${widget.installment['due_on']}',
              textDirection: TextDirection.ltr,
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _run,
              decoration: InputDecoration(
                labelText: _loanText(context, 'معرف مسير الرواتب', 'Payroll run ID', 'ID du bulletin'),
              ),
            ),
            TextField(
              controller: _line,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: _loanText(context, 'رقم بند الراتب المجمد', 'Frozen payroll line number', 'Numéro de ligne figée'),
              ),
            ),
            TextField(
              controller: _payment,
              decoration: InputDecoration(
                labelText: _loanText(context, 'معرف دفعة الرواتب', 'Payroll payment ID', 'ID du paiement'),
              ),
            ),
            TextField(
              controller: _reference,
              decoration: InputDecoration(
                labelText: _loanText(context, 'مرجع إثبات التحصيل', 'Collection evidence reference', 'Référence de preuve'),
                helperText: _loanText(
                  context,
                  'سيُحفظ بصمة SHA-256 للمرجع.',
                  'Only a SHA-256 fingerprint of the reference is stored.',
                  'Seule l’empreinte SHA-256 de la référence est conservée.',
                ),
              ),
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: _saving ? null : () => Navigator.pop(context, false),
        child: Text(_loanText(context, 'إلغاء', 'Cancel', 'Annuler')),
      ),
      FilledButton(
        onPressed: _saving ? null : _save,
        child: Text(_loanText(context, 'تسجيل', 'Record', 'Enregistrer')),
      ),
    ],
  );
}

class _PayrollCollectionDecisionDialog extends ConsumerStatefulWidget {
  const _PayrollCollectionDecisionDialog({
    required this.company,
    required this.approve,
  });

  final Company company;
  final bool approve;

  @override
  ConsumerState<_PayrollCollectionDecisionDialog> createState() =>
      _PayrollCollectionDecisionDialogState();
}

class _PayrollCollectionDecisionDialogState
    extends ConsumerState<_PayrollCollectionDecisionDialog> {
  final _run = TextEditingController();
  final _evidence = TextEditingController();
  final _reason = TextEditingController();
  bool _saving = false;

  @override
  void dispose() {
    _run.dispose();
    _evidence.dispose();
    _reason.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final token = ref.read(sessionProvider);
    final run = _run.text.trim();
    final evidence = _evidence.text.trim();
    final reason = _reason.text.trim();
    if (token == null || run.isEmpty || evidence.isEmpty ||
        (!widget.approve && reason.isEmpty)) {
      return;
    }
    setState(() => _saving = true);
    try {
      final host = ref.read(hostProvider);
      if (widget.approve) {
        await host.approvePayrollLoanCollectionEvidence(
          token,
          widget.company.id,
          run,
          evidence,
          newOperationId(),
        );
      } else {
        await host.reversePayrollLoanCollection(
          token,
          widget.company.id,
          run,
          evidence,
          reason,
          newOperationId(),
        );
      }
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _loanText(
                context,
                'تعذر إتمام الإجراء. تحقق من معرف الإثبات والمسير والصلاحية.',
                'The action failed. Check the evidence ID, run and permission.',
                'Échec de l’opération. Vérifiez la preuve, le bulletin et l’accès.',
              ),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      widget.approve
          ? _loanText(context, 'مطابقة واعتماد التحصيل', 'Match and approve collection', 'Vérifier et approuver le recouvrement')
          : _loanText(context, 'عكس التحصيل', 'Reverse collection', 'Annuler le recouvrement'),
    ),
    content: SizedBox(
      width: 480,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _run,
            decoration: InputDecoration(
              labelText: _loanText(context, 'معرف مسير الرواتب', 'Payroll run ID', 'ID du bulletin'),
            ),
          ),
          TextField(
            controller: _evidence,
            decoration: InputDecoration(
              labelText: _loanText(context, 'معرف إثبات التحصيل', 'Evidence ID', 'ID de preuve'),
            ),
          ),
          if (!widget.approve)
            TextField(
              controller: _reason,
              maxLines: 3,
              decoration: InputDecoration(
                labelText: _loanText(context, 'سبب العكس المدقق', 'Audited reversal reason', 'Motif d’annulation audité'),
              ),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: _saving ? null : () => Navigator.pop(context, false),
        child: Text(_loanText(context, 'إلغاء', 'Cancel', 'Annuler')),
      ),
      FilledButton(
        onPressed: _saving ? null : _submit,
        child: Text(
          widget.approve
              ? _loanText(context, 'مطابقة واعتماد', 'Match and approve', 'Vérifier et approuver')
              : _loanText(context, 'عكس', 'Reverse', 'Annuler'),
        ),
      ),
    ],
  );
}

class _LoanRequestDialog extends ConsumerStatefulWidget {
  const _LoanRequestDialog({required this.company, required this.employee});
  final Company company;
  final EmployeeRecord employee;

  @override
  ConsumerState<_LoanRequestDialog> createState() => _LoanRequestDialogState();
}

class _LoanRequestDialogState extends ConsumerState<_LoanRequestDialog> {
  final _form = GlobalKey<FormState>();
  final _amount = TextEditingController();
  final _installments = TextEditingController(text: '1');
  final _dueDate = TextEditingController();
  final _purpose = TextEditingController();
  String _type = 'advance';
  String _currency = 'LBP';
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final today = DateTime.now();
    _dueDate.text = _isoDate(DateTime(today.year, today.month + 1, today.day));
  }

  @override
  void dispose() {
    _amount.dispose();
    _installments.dispose();
    _dueDate.dispose();
    _purpose.dispose();
    super.dispose();
  }

  String? _amountError(String? value) {
    final raw = (value ?? '').trim();
    if (!RegExp(r'^\d{1,12}(?:\.\d{1,2})?$').hasMatch(raw) ||
        RegExp(r'^0+(?:\.0{1,2})?$').hasMatch(raw)) {
      return _loanText(
        context,
        'أدخل مبلغاً موجباً حتى منزلتين عشريتين.',
        'Enter a positive amount with up to two decimals.',
        'Saisissez un montant positif avec deux décimales maximum.',
      );
    }
    return null;
  }

  String? _dateError(String? value) {
    if (value == null || !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) {
      return _loanText(
        context,
        'استخدم YYYY-MM-DD.',
        'Use YYYY-MM-DD.',
        'Utilisez AAAA-MM-JJ.',
      );
    }
    final parsed = DateTime.tryParse(value);
    return parsed == null || parsed.toIso8601String().substring(0, 10) != value
        ? _loanText(
            context,
            'تاريخ غير صحيح.',
            'Enter a valid date.',
            'Saisissez une date valide.',
          )
        : null;
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    final count = int.tryParse(_installments.text.trim());
    if (count == null || count < 1 || count > 120) {
      setState(
        () => _error = _loanText(
          context,
          'عدد الأقساط من 1 إلى 120.',
          'Installment count must be 1–120.',
          'Le nombre d’échéances doit être entre 1 et 120.',
        ),
      );
      return;
    }
    final token = ref.read(sessionProvider);
    if (token == null) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref.read(hostProvider).addEmployeeLoan(
        token,
        widget.company.id,
        widget.employee,
        newOperationId(),
        {
          'loan_type': _type,
          'currency': _currency,
          'principal': _amount.text.trim(),
          'installment_count': count,
          'first_due_on': _dueDate.text.trim(),
          'purpose': _purpose.text.trim(),
        },
      );
      if (mounted) Navigator.pop(context, true);
    } on HostError catch (error) {
      if (mounted) {
        setState(
          () => _error = error.reason == ApiFailure.conflict
              ? _loanText(
                  context,
                  'تغيّر ملف الموظف. أعد فتح النموذج.',
                  'The employee record changed. Reopen this form.',
                  'Le dossier a changé. Rouvrez le formulaire.',
                )
              : _loanText(
                  context,
                  'لم يُحفظ الطلب. تحقق من الصلاحيات والاتصال.',
                  'The request was not saved. Check access and connection.',
                  'La demande n’a pas été enregistrée. Vérifiez les accès.',
                ),
        );
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = _loanText(
            context,
            'تحقق من المبلغ والتاريخ.',
            'Check the amount and due date.',
            'Vérifiez le montant et la date.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      _loanText(
        context,
        'طلب سلفة أو قرض',
        'Loan or advance request',
        'Demande de prêt ou avance',
      ),
    ),
    content: SizedBox(
      width: 480,
      child: Form(
        key: _form,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<String>(
                initialValue: _type,
                decoration: InputDecoration(
                  labelText: _loanText(context, 'النوع', 'Type', 'Type'),
                ),
                items: [
                  DropdownMenuItem(
                    value: 'advance',
                    child: Text(
                      _loanText(
                        context,
                        'سلفة راتب',
                        'Salary advance',
                        'Avance sur salaire',
                      ),
                    ),
                  ),
                  DropdownMenuItem(
                    value: 'loan',
                    child: Text(
                      _loanText(
                        context,
                        'قرض موظف',
                        'Employee loan',
                        'Prêt salarié',
                      ),
                    ),
                  ),
                ],
                onChanged: (value) =>
                    setState(() => _type = value ?? 'advance'),
              ),
              DropdownButtonFormField<String>(
                initialValue: _currency,
                decoration: InputDecoration(
                  labelText: _loanText(context, 'العملة', 'Currency', 'Devise'),
                ),
                items: const [
                  DropdownMenuItem(value: 'LBP', child: Text('LBP')),
                  DropdownMenuItem(value: 'USD', child: Text('USD')),
                ],
                onChanged: (value) =>
                    setState(() => _currency = value ?? 'LBP'),
              ),
              TextFormField(
                controller: _amount,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(
                  labelText: _loanText(
                    context,
                    'المبلغ الأصلي',
                    'Principal amount',
                    'Montant principal',
                  ),
                ),
                validator: _amountError,
              ),
              TextFormField(
                controller: _installments,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: _loanText(
                    context,
                    'عدد الأقساط الشهرية',
                    'Number of monthly installments',
                    'Nombre d’échéances mensuelles',
                  ),
                ),
              ),
              TextFormField(
                controller: _dueDate,
                decoration: InputDecoration(
                  labelText: _loanText(
                    context,
                    'أول تاريخ استحقاق (YYYY-MM-DD)',
                    'First due date (YYYY-MM-DD)',
                    'Première échéance (AAAA-MM-JJ)',
                  ),
                ),
                validator: _dateError,
              ),
              TextFormField(
                controller: _purpose,
                maxLength: 500,
                decoration: InputDecoration(
                  labelText: _loanText(
                    context,
                    'الغرض (اختياري)',
                    'Purpose (optional)',
                    'Objet (facultatif)',
                  ),
                ),
              ),
              if (_error != null)
                Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
            ],
          ),
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: _saving ? null : () => Navigator.pop(context, false),
        child: Text(_loanText(context, 'إلغاء', 'Cancel', 'Annuler')),
      ),
      FilledButton(
        onPressed: _saving ? null : _save,
        child: _saving
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : Text(
                _loanText(
                  context,
                  'إرسال للموافقة',
                  'Submit for approval',
                  'Soumettre pour approbation',
                ),
              ),
      ),
    ],
  );
}

class _LoanPaymentDialog extends ConsumerStatefulWidget {
  const _LoanPaymentDialog({
    required this.company,
    required this.employee,
    required this.loan,
  });
  final Company company;
  final EmployeeRecord employee;
  final Map<String, dynamic> loan;

  @override
  ConsumerState<_LoanPaymentDialog> createState() => _LoanPaymentDialogState();
}

class _LoanPaymentDialogState extends ConsumerState<_LoanPaymentDialog> {
  final _form = GlobalKey<FormState>();
  final _amount = TextEditingController();
  final _date = TextEditingController(text: _isoDate(DateTime.now()));
  final _reference = TextEditingController();
  String _method = 'cash';
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _amount.dispose();
    _date.dispose();
    _reference.dispose();
    super.dispose();
  }

  String? _amountError(String? value) {
    final raw = (value ?? '').trim();
    if (!RegExp(r'^\d{1,12}(?:\.\d{1,2})?$').hasMatch(raw) ||
        RegExp(r'^0+(?:\.0{1,2})?$').hasMatch(raw)) {
      return _loanText(
        context,
        'أدخل مبلغاً موجباً صحيحاً.',
        'Enter a valid positive amount.',
        'Saisissez un montant positif valide.',
      );
    }
    final amountMinor = _minorUnits(raw);
    final details = Map<String, dynamic>.from(widget.loan['details'] as Map);
    final balanceMinor = _minorUnits(details['balance']);
    if (amountMinor == null ||
        balanceMinor == null ||
        amountMinor > balanceMinor) {
      return _loanText(
        context,
        'لا يمكن أن يتجاوز التسديد الرصيد المتبقي بنفس العملة.',
        'Payment cannot exceed the outstanding balance in this currency.',
        'Le paiement ne peut pas dépasser le solde restant dans cette devise.',
      );
    }
    return null;
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    final token = ref.read(sessionProvider);
    if (token == null) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref.read(hostProvider).recordEmployeeLoanPayment(
        token,
        widget.company.id,
        widget.employee,
        widget.loan,
        newOperationId(),
        {
          'amount': _amount.text.trim(),
          'paid_on': _date.text.trim(),
          'method': _method,
          'reference': _reference.text.trim(),
        },
      );
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = _loanText(
            context,
            'لم يُسجّل التسديد. راجع الرصيد والتاريخ.',
            'Payment was not recorded. Check the balance and date.',
            'Le paiement n’a pas été enregistré. Vérifiez le solde et la date.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      _loanText(
        context,
        'تسجيل تسديد خارج الرواتب',
        'Record off-payroll payment',
        'Enregistrer un paiement hors paie',
      ),
    ),
    content: SizedBox(
      width: 420,
      child: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                '${widget.loan['currency']} ${Map<String, dynamic>.from(widget.loan['details'] as Map)['balance']}',
              ),
            ),
            TextFormField(
              controller: _amount,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: InputDecoration(
                labelText: _loanText(
                  context,
                  'مبلغ التسديد',
                  'Payment amount',
                  'Montant du paiement',
                ),
              ),
              validator: _amountError,
            ),
            TextFormField(
              controller: _date,
              decoration: InputDecoration(
                labelText: _loanText(
                  context,
                  'تاريخ التسديد (YYYY-MM-DD)',
                  'Payment date (YYYY-MM-DD)',
                  'Date du paiement (AAAA-MM-JJ)',
                ),
              ),
              validator: (value) =>
                  value != null &&
                      RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value) &&
                      DateTime.tryParse(
                            value,
                          )?.toIso8601String().substring(0, 10) ==
                          value
                  ? null
                  : _loanText(
                      context,
                      'تاريخ غير صحيح.',
                      'Enter a valid date.',
                      'Saisissez une date valide.',
                    ),
            ),
            DropdownButtonFormField<String>(
              initialValue: _method,
              decoration: InputDecoration(
                labelText: _loanText(
                  context,
                  'طريقة التسديد',
                  'Payment method',
                  'Mode de paiement',
                ),
              ),
              items: [
                DropdownMenuItem(
                  value: 'cash',
                  child: Text(_loanText(context, 'نقداً', 'Cash', 'Espèces')),
                ),
                DropdownMenuItem(
                  value: 'bank',
                  child: Text(
                    _loanText(
                      context,
                      'تحويل مصرفي',
                      'Bank transfer',
                      'Virement',
                    ),
                  ),
                ),
                DropdownMenuItem(
                  value: 'other',
                  child: Text(_loanText(context, 'أخرى', 'Other', 'Autre')),
                ),
              ],
              onChanged: (value) => setState(() => _method = value ?? 'cash'),
            ),
            TextFormField(
              controller: _reference,
              maxLength: 160,
              decoration: InputDecoration(
                labelText: _loanText(
                  context,
                  'مرجع (اختياري)',
                  'Reference (optional)',
                  'Référence (facultative)',
                ),
              ),
            ),
            if (_error != null)
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: _saving ? null : () => Navigator.pop(context, false),
        child: Text(_loanText(context, 'إلغاء', 'Cancel', 'Annuler')),
      ),
      FilledButton(
        onPressed: _saving ? null : _save,
        child: _saving
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : Text(
                _loanText(
                  context,
                  'حفظ التسديد',
                  'Save payment',
                  'Enregistrer le paiement',
                ),
              ),
      ),
    ],
  );
}
