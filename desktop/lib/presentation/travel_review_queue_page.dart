import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/providers.dart';
import '../data/branch_record.dart';
import '../data/host_client.dart';

String _reviewQueueText(BuildContext context, String ar, String en, String fr) =>
    switch (Localizations.localeOf(context).languageCode) {
      'ar' => ar,
      'fr' => fr,
      _ => en,
    };

String _reviewQueueError(BuildContext context, Object error) => switch (error) {
  HostError(reason: ApiFailure.unauthorized) => _reviewQueueText(
    context,
    'انتهت الجلسة. سجّل الدخول مجدداً.',
    'Your session ended. Sign in again.',
    'Votre session a expiré. Reconnectez-vous.',
  ),
  HostError(reason: ApiFailure.forbidden) => _reviewQueueText(
    context,
    'لا تملك صلاحية مراجعة الطلبات في هذا النطاق.',
    'You cannot review requests in this scope.',
    'Vous ne pouvez pas examiner les demandes dans ce périmètre.',
  ),
  HostError(reason: ApiFailure.conflict) => _reviewQueueText(
    context,
    'تغيّر الطلب. تم تحديث القائمة؛ راجعها قبل إعادة القرار.',
    'The request changed. The queue was refreshed; review it before deciding again.',
    'La demande a changé. La file a été actualisée ; vérifiez-la avant de décider.',
  ),
  _ => _reviewQueueText(
    context,
    'تعذّر تحميل قائمة المراجعة أو تسجيل القرار.',
    'The review queue could not be loaded or the decision could not be recorded.',
    'Impossible de charger la file ou d’enregistrer la décision.',
  ),
};

bool _validReviewBranch(String value) => RegExp(
  r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
).hasMatch(value.trim());

class TravelReviewQueuePage extends ConsumerStatefulWidget {
  const TravelReviewQueuePage({super.key, required this.company});

  final Company company;

  @override
  ConsumerState<TravelReviewQueuePage> createState() =>
      _TravelReviewQueuePageState();
}

class _TravelReviewQueuePageState extends ConsumerState<TravelReviewQueuePage> {
  final _branchId = TextEditingController();
  final Map<String, String> _pendingOperations = {};
  String? _scope;
  List<TravelReviewQueueRecord> _requests = const [];
  bool? _canReview;
  bool _loading = false;
  Object? _error;
  int _generation = 0;

  @override
  void dispose() {
    _branchId.dispose();
    super.dispose();
  }

  bool get _companyScope => _scope == 'company';
  bool get _branchScope => _scope == 'branch';
  String get _canonicalBranchId => _branchId.text.trim().toLowerCase();

  void _clearQueueForScopeChange() {
    _generation++;
    _requests = const [];
    _canReview = null;
    _error = null;
    _loading = false;
  }

  Future<void> _loadQueue() async {
    final branch = _canonicalBranchId;
    if (_scope == null) {
      setState(() {
        _clearQueueForScopeChange();
        _error = _reviewQueueText(
          context,
          'اختر نطاق الشركة أو فرعاً محدداً أولاً.',
          'Choose company-wide scope or a specific branch first.',
          'Choisissez d’abord le périmètre entreprise ou une succursale précise.',
        );
        _requests = const [];
        _canReview = null;
      });
      return;
    }
    if (_branchScope && !_validReviewBranch(branch)) {
      setState(() {
        _clearQueueForScopeChange();
        _error = _reviewQueueText(
          context,
          'أدخل UUID صالحاً للفرع المطلوب.',
          'Enter a valid UUID for the selected branch.',
          'Saisissez un UUID valide pour la succursale sélectionnée.',
        );
        _requests = const [];
        _canReview = null;
      });
      return;
    }
    final generation = ++_generation;
    final token = ref.read(sessionProvider);
    if (token == null) {
      setState(() {
        _error = const HostError(ApiFailure.unauthorized);
        _requests = const [];
        _canReview = false;
        _loading = false;
      });
      return;
    }
    setState(() {
      _loading = true;
      _requests = const [];
      _canReview = null;
      _error = null;
    });
    try {
      final result = await ref.read(hostProvider).travelReviewQueue(
        token,
        widget.company.id,
        branchId: _branchScope ? branch : null,
      );
      if (mounted && generation == _generation) {
        setState(() {
          _canReview = result.canReview;
          if (result.canReview) {
            _requests = result.requests.where((request) {
              return _companyScope
                  ? request.branchId == null
                  : request.branchId == branch;
            }).toList();
          }
        });
      }
    } catch (error) {
      if (mounted && generation == _generation) {
        setState(() {
          _error = error;
          _requests = const [];
          _canReview = false;
        });
      }
    } finally {
      if (mounted && generation == _generation) {
        setState(() => _loading = false);
      }
    }
  }

  String _signature(
    TravelReviewQueueRecord request,
    String decision,
    String? reason,
  ) => jsonEncode([
    request.id,
    request.version,
    request.currentStep,
    decision,
    reason,
  ]);

  Future<void> _approve(TravelReviewQueueRecord request) =>
      _decide(request, 'approved', null);

  Future<void> _reject(TravelReviewQueueRecord request) async {
    final reason = await showDialog<String>(
      context: context,
      builder: (context) => _ReviewReasonDialog(),
    );
    if (reason == null || !mounted) return;
    await _decide(request, 'rejected', reason);
  }

  Future<void> _decide(
    TravelReviewQueueRecord request,
    String decision,
    String? reason,
  ) async {
    if (_canReview != true) return;
    final signature = _signature(request, decision, reason);
    final token = ref.read(sessionProvider);
    if (token == null) return;
    final operation = _pendingOperations.putIfAbsent(
      signature,
      newOperationId,
    );
    try {
      await ref.read(hostProvider).decideTravelRequest(
        token,
        widget.company.id,
        request.id,
        request.version,
        operation,
        decision: decision,
        reason: reason,
      );
      _pendingOperations.remove(signature);
      if (mounted) await _loadQueue();
    } catch (error) {
      if (!mounted) return;
      if (error is HostError && error.reason == ApiFailure.conflict) {
        _pendingOperations.remove(signature);
        await _loadQueue();
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(_reviewQueueError(context, error))),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_reviewQueueText(
          context,
          'مراجعة طلبات السفر',
          'Travel review queue',
          'File de révision des voyages',
        )),
        actions: [
          IconButton(
            key: const ValueKey('travel-review-queue-refresh'),
            tooltip: _reviewQueueText(context, 'تحديث', 'Refresh', 'Actualiser'),
            onPressed: _loading || _scope == null ? null : _loadQueue,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: Column(
              children: [
                DropdownButtonFormField<String>(
                  key: const ValueKey('travel-review-queue-scope'),
                  initialValue: _scope,
                  decoration: InputDecoration(
                    labelText: _reviewQueueText(
                      context,
                      'نطاق المراجعة *',
                      'Review scope *',
                      'Périmètre de révision *',
                    ),
                  ),
                  items: [
                    DropdownMenuItem(
                      value: 'company',
                      child: Text(_reviewQueueText(
                        context,
                        'طلبات الشركة فقط',
                        'Company-wide requests only',
                        'Demandes entreprise uniquement',
                      )),
                    ),
                    DropdownMenuItem(
                      value: 'branch',
                      child: Text(_reviewQueueText(
                        context,
                        'فرع محدد',
                        'Specific branch',
                        'Succursale précise',
                      )),
                    ),
                  ],
                  onChanged: (value) {
                    setState(() {
                      _clearQueueForScopeChange();
                      _scope = value;
                    });
                  },
                ),
                if (_branchScope)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: TextField(
                      key: const ValueKey('travel-review-queue-branch-id'),
                      controller: _branchId,
                      textDirection: TextDirection.ltr,
                      onChanged: (_) => setState(_clearQueueForScopeChange),
                      decoration: InputDecoration(
                        labelText: _reviewQueueText(
                          context,
                          'UUID الفرع *',
                          'Branch UUID *',
                          'UUID de la succursale *',
                        ),
                        helperText: _reviewQueueText(
                          context,
                          'سيُطلب سجل الفرع المحدد فقط.',
                          'Only the selected branch queue will be requested.',
                          'Seule la file de la succursale sélectionnée sera demandée.',
                        ),
                      ),
                    ),
                  ),
                const SizedBox(height: 8),
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: FilledButton.icon(
                    key: const ValueKey('travel-review-queue-load'),
                    onPressed: _loading ? null : _loadQueue,
                    icon: const Icon(Icons.search),
                    label: Text(_reviewQueueText(
                      context,
                      'تحميل الطلبات المسندة إليك',
                      'Load requests assigned to you',
                      'Charger les demandes qui vous sont attribuées',
                    )),
                  ),
                ),
              ],
            ),
          ),
          Expanded(child: _body(context)),
        ],
      ),
    );
  }

  Widget _body(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            _error is String
                ? _error as String
                : _reviewQueueError(context, _error!),
            textAlign: TextAlign.center,
          ),
        ),
      );
    }
    if (_scope == null || _canReview == null) {
      return Center(
        child: Text(_reviewQueueText(
          context,
          'اختر نطاقاً ثم حمّل قائمة المراجعة.',
          'Choose a scope, then load the review queue.',
          'Choisissez un périmètre, puis chargez la file de révision.',
        )),
      );
    }
    if (!_canReview!) {
      return Center(
        child: Text(_reviewQueueText(
          context,
          'لا تملك صلاحية مراجعة الطلبات في هذا النطاق.',
          'You cannot review requests in this scope.',
          'Vous ne pouvez pas examiner les demandes dans ce périmètre.',
        )),
      );
    }
    if (_requests.isEmpty) {
      return Center(
        child: Text(_reviewQueueText(
          context,
          'لا توجد خطوات مراجعة معلّقة مسندة إليك في هذا النطاق.',
          'No pending review steps are assigned to you in this scope.',
          'Aucune étape en attente ne vous est attribuée dans ce périmètre.',
        )),
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(_reviewQueueText(
            context,
            'تظهر هنا الخطوات الحالية المسندة إلى حسابك فقط.',
            'Only current steps assigned to your account appear here.',
            'Seules les étapes actuelles attribuées à votre compte apparaissent ici.',
          )),
        ),
        for (final request in _requests)
          Card(
            key: ValueKey('travel-review-request-${request.id}'),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(request.destination, style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 6),
                  Text(
                    '${_reviewQueueText(context, 'معرّف الموظف', 'Employee ID', 'ID du salarié')}: ${request.employeeId}',
                    textDirection: TextDirection.ltr,
                  ),
                  Text(request.businessPurpose),
                  Text(
                    '${request.departureOn} – ${request.returnOn}',
                    textDirection: TextDirection.ltr,
                  ),
                  if (request.estimatedAmount != null &&
                      request.estimatedCurrency != null)
                    Text(
                      '${request.estimatedAmount} ${request.estimatedCurrency}',
                      textDirection: TextDirection.ltr,
                    ),
                  Text(_reviewQueueText(
                    context,
                    'الخطوة الحالية ${request.currentStep} · إصدار الطلب ${request.version}',
                    'Current step ${request.currentStep} · request version ${request.version}',
                    'Étape actuelle ${request.currentStep} · version ${request.version}',
                  )),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    children: [
                      FilledButton.icon(
                        key: ValueKey('travel-review-approve-${request.id}'),
                        onPressed: _canReview == true
                            ? () => _approve(request)
                            : null,
                        icon: const Icon(Icons.check),
                        label: Text(_reviewQueueText(context, 'موافقة', 'Approve', 'Approuver')),
                      ),
                      OutlinedButton.icon(
                        key: ValueKey('travel-review-reject-${request.id}'),
                        onPressed: _canReview == true
                            ? () => _reject(request)
                            : null,
                        icon: const Icon(Icons.close),
                        label: Text(_reviewQueueText(context, 'رفض', 'Reject', 'Rejeter')),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _ReviewReasonDialog extends StatefulWidget {
  @override
  State<_ReviewReasonDialog> createState() => _ReviewReasonDialogState();
}

class _ReviewReasonDialogState extends State<_ReviewReasonDialog> {
  final _form = GlobalKey<FormState>();
  final _reason = TextEditingController();

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(_reviewQueueText(context, 'سبب الرفض', 'Reason for rejection', 'Motif du rejet')),
    content: Form(
      key: _form,
      child: TextFormField(
        key: const ValueKey('travel-review-reject-reason'),
        controller: _reason,
        maxLength: 2000,
        maxLines: 4,
        validator: (value) {
          final reason = value?.trim();
          if (reason == null || reason.isEmpty) {
            return _reviewQueueText(
              context,
              'سبب الرفض مطلوب.',
              'A rejection reason is required.',
              'Un motif de rejet est obligatoire.',
            );
          }
          if (reason.runes.length > 2000) {
            return _reviewQueueText(
              context,
              'يجب ألا يتجاوز سبب الرفض 2000 رمز Unicode.',
              'The rejection reason must be at most 2000 Unicode code points.',
              'Le motif de rejet ne peut pas dépasser 2 000 points de code Unicode.',
            );
          }
          return null;
        },
        decoration: InputDecoration(
          labelText: _reviewQueueText(context, 'السبب *', 'Reason *', 'Motif *'),
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(_reviewQueueText(context, 'إلغاء', 'Cancel', 'Annuler')),
      ),
      FilledButton(
        key: const ValueKey('travel-review-reject-confirm'),
        onPressed: () {
          if (!_form.currentState!.validate()) return;
          Navigator.pop(context, _reason.text.trim());
        },
        child: Text(_reviewQueueText(context, 'تأكيد الرفض', 'Confirm rejection', 'Confirmer le rejet')),
      ),
    ],
  );
