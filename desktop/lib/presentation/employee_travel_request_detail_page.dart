import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/providers.dart';
import '../data/branch_record.dart';
import '../data/host_client.dart';
import '../data/travel_request_client.dart';

String _travelHistoryText(BuildContext context, String ar, String en, String fr) =>
    switch (Localizations.localeOf(context).languageCode) {
      'ar' => ar,
      'fr' => fr,
      _ => en,
    };

String _revisionKindLabel(BuildContext context, String kind) => switch (kind) {
  'draft' => _travelHistoryText(context, 'مسودة', 'Draft', 'Brouillon'),
  'submission' => _travelHistoryText(context, 'تقديم', 'Submission', 'Soumission'),
  'amendment' => _travelHistoryText(context, 'تعديل', 'Amendment', 'Modification'),
  'cancellation' => _travelHistoryText(context, 'طلب إلغاء', 'Cancellation request', 'Demande d’annulation'),
  _ => _travelHistoryText(context, 'إصدار طلب آخر', 'Other revision', 'Autre révision'),
};

String _travelHistoryStatus(BuildContext context, String status) => switch (status) {
  'draft' => _travelHistoryText(context, 'مسودة', 'Draft', 'Brouillon'),
  'pending_approval' => _travelHistoryText(context, 'بانتظار الموافقة', 'Pending approval', 'En attente d’approbation'),
  'approved' => _travelHistoryText(context, 'موافق عليه', 'Approved', 'Approuvé'),
  'rejected' => _travelHistoryText(context, 'مرفوض', 'Rejected', 'Rejeté'),
  'cancelled' => _travelHistoryText(context, 'ملغى', 'Cancelled', 'Annulé'),
  _ => _travelHistoryText(context, 'حالة أخرى', 'Other status', 'Autre état'),
};

String _expenseClaimStatusLabel(BuildContext context, String status) =>
    switch (status) {
      'draft' => _travelHistoryText(context, 'مسودة', 'Draft', 'Brouillon'),
      'submitted' => _travelHistoryText(
        context,
        'مقدّمة للمراجعة',
        'Submitted',
        'Soumise',
      ),
      'approved' => _travelHistoryText(context, 'موافق عليها', 'Approved', 'Approuvée'),
      'rejected' => _travelHistoryText(context, 'مرفوضة', 'Rejected', 'Rejetée'),
      'withdrawn' => _travelHistoryText(context, 'مسحوبة', 'Withdrawn', 'Retirée'),
      _ => _travelHistoryText(context, 'حالة أخرى', 'Other status', 'Autre état'),
    };

class EmployeeTravelRequestDetailPage extends ConsumerStatefulWidget {
  const EmployeeTravelRequestDetailPage({
    super.key,
    required this.company,
    this.employee,
    required this.requestId,
    this.branches = const [],
  });

  final Company company;
  final EmployeeRecord? employee;
  final String requestId;
  final List<BranchRecord> branches;

  @override
  ConsumerState<EmployeeTravelRequestDetailPage> createState() =>
      _EmployeeTravelRequestDetailPageState();
}

class _EmployeeTravelRequestDetailPageState
    extends ConsumerState<EmployeeTravelRequestDetailPage> {
  TravelRequestDetailResult? _detail;
  TravelExpenseClaimLinksResult? _expenseClaimLinks;
  EmployeeExpenseClaimsDirectory? _expenseClaims;
  Object? _error;
  String? _expenseClaimError;
  bool _loading = true;
  bool _loadingExpenseClaims = false;
  String? _selectedClaimId;
  bool _linkingClaim = false;
  final Map<String, String> _pendingLinkOperations = {};
  int _loadGeneration = 0;

  TravelRequestClient get _client => TravelRequestClient(ref.read(hostProvider));

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    final token = ref.read(sessionProvider);
    if (token == null) {
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _detail = null;
        _expenseClaimLinks = null;
        _expenseClaims = null;
        _selectedClaimId = null;
        _error = const HostError(ApiFailure.unauthorized);
        _loading = false;
        _loadingExpenseClaims = false;
      });
      return;
    }
    setState(() {
      _detail = null;
      _error = null;
      _loading = true;
      _expenseClaimLinks = null;
      _expenseClaims = null;
      _expenseClaimError = null;
      _selectedClaimId = null;
      _loadingExpenseClaims = false;
      _linkingClaim = false;
    });
    try {
      final detail = await _client.detail(
        token,
        widget.company.id,
        widget.requestId,
      );
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _detail = detail;
        _loading = false;
      });
      if (widget.employee != null &&
          (detail.capabilities.canRead || detail.capabilities.canManage || detail.capabilities.canReview)) {
        await _loadExpenseClaims(token, detail, generation);
      }
    } catch (error) {
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _detail = null;
        _expenseClaimLinks = null;
        _expenseClaims = null;
        _selectedClaimId = null;
        _error = error;
        _loading = false;
      });
    }
  }

  Future<void> _loadExpenseClaims(
    String token,
    TravelRequestDetailResult detail,
    int generation,
  ) async {
    if (!mounted || generation != _loadGeneration) return;
    if (mounted) setState(() => _loadingExpenseClaims = true);
    try {
      final links = await _client.expenseClaimLinks(
        token,
        widget.company.id,
        widget.requestId,
      );
      if (!mounted || generation != _loadGeneration) return;
      EmployeeExpenseClaimsDirectory? claims;
      final employee = widget.employee;
      if (links.canLink && employee != null && detail.request.employeeId == employee.id) {
        claims = await ref
            .read(hostProvider)
            .employeeExpenseClaims(
              token,
              widget.company.id,
              employee,
            );
      }
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _expenseClaimLinks = links;
        _expenseClaims = claims;
        _expenseClaimError = null;
        _loadingExpenseClaims = false;
      });
    } catch (error) {
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _expenseClaimLinks = null;
        _expenseClaims = null;
        _expenseClaimError = error is HostError &&
                error.reason == ApiFailure.forbidden
            ? _travelHistoryText(context, 'لا تملك صلاحية قراءة روابط المطالبات لهذا الطلب.', 'You cannot read linked claim metadata for this request.', 'Vous ne pouvez pas lire les métadonnées des demandes liées à ce voyage.')
            : _travelHistoryText(context, 'تعذر تحميل روابط مطالبات المصاريف.', 'Could not load expense claim links.', 'Impossible de charger les liens des notes de frais.');
        _loadingExpenseClaims = false;
      });
    }
  }

  List<Map<String, dynamic>> _linkableClaims(TravelRequestRecord request) {
    final directory = _expenseClaims;
    if (directory == null ||
        !directory.canRead ||
        !directory.canCreateDraft ||
        request.status != 'approved' ||
        request.employeeId != widget.employee?.id) {
      return const [];
    }
    final linkedIds = {
      for (final link in _expenseClaimLinks?.links ?? const <TravelExpenseClaimLink>[])
        link.claimId,
    };
    return directory.claims.where((claim) {
      return claim['status'] == 'draft' &&
          claim['branch_id_at_submission'] == request.branchId &&
          claim['id'] is String &&
          claim['version'] is int &&
          !linkedIds.contains(claim['id']);
    }).toList();
  }

  String _claimOperationId(String claimId, int claimVersion, int travelVersion) {
    final signature = '$claimId:$claimVersion:$travelVersion';
    return _pendingLinkOperations.putIfAbsent(signature, newOperationId);
  }

  Future<void> _linkSelectedClaim() async {
    final detail = _detail;
    final claimId = _selectedClaimId;
    if (detail == null || claimId == null || _linkingClaim) return;
    final matches = _linkableClaims(detail.request)
        .where((claim) => claim['id'] == claimId)
        .toList();
    if (matches.length != 1 || matches.single['version'] is! int) return;
    final claimVersion = matches.single['version'] as int;
    final signature = '$claimId:$claimVersion:${detail.request.version}';
    setState(() {
      _linkingClaim = true;
      _expenseClaimError = null;
    });
    try {
      final token = ref.read(sessionProvider);
      if (token == null) throw const HostError(ApiFailure.unauthorized);
      await _client.linkExpenseClaim(
        token,
        widget.company.id,
        detail.request.id,
        detail.request.version,
        _claimOperationId(claimId, claimVersion, detail.request.version),
        claimId: claimId,
        claimVersion: claimVersion,
      );
      _pendingLinkOperations.remove(signature);
      if (!mounted) return;
      setState(() {
        _linkingClaim = false;
        _selectedClaimId = null;
      });
      await _load();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _linkingClaim = false;
        _expenseClaimError = error is HostError &&
                error.reason == ApiFailure.conflict
            ? _travelHistoryText(context, 'تغير الطلب أو المطالبة. حدّث البيانات قبل إعادة المحاولة.', 'The request or claim changed. Refresh before retrying.', 'La demande ou la réclamation a changé. Actualisez avant de réessayer.')
            : _travelHistoryText(context, 'تعذر ربط مطالبة المصاريف. يمكنك إعادة المحاولة.', 'Could not link the expense claim. You can retry.', 'Impossible de lier la note de frais. Vous pouvez réessayer.');
      });
    }
  }

  String _branchLabel(String? id) {
    if (id == null) {
      return _travelHistoryText(context, 'على مستوى الشركة', 'Company-wide', 'À l’échelle de l’entreprise');
    }
    for (final branch in widget.branches) {
      if (branch.id == id) {
        return branch.names[Localizations.localeOf(context).languageCode] ??
            branch.code;
      }
    }
    return _travelHistoryText(context, 'نطاق فرع', 'Branch scope', 'Périmètre de succursale');
  }

  @override
  Widget build(BuildContext context) {
    final detail = _detail;
    return Scaffold(
      appBar: AppBar(
        title: Text(_travelHistoryText(context, 'تاريخ طلب السفر', 'Travel request history', 'Historique de la demande de voyage')),
        actions: [
          IconButton(
            key: const ValueKey('travel-request-detail-refresh'),
            tooltip: _travelHistoryText(context, 'تحديث', 'Refresh', 'Actualiser'),
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? _errorPane(context, _error!, _load)
          : detail == null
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
                        Text(detail.request.destination, style: Theme.of(context).textTheme.headlineSmall),
                        const SizedBox(height: 8),
                        Text('${_travelHistoryText(context, 'الحالة', 'Status', 'Statut')}: ${_travelHistoryStatus(context, detail.request.status)} · ${_travelHistoryText(context, 'الإصدار', 'Version', 'Version')} ${detail.request.version}'),
                        Text('${detail.request.departureOn} – ${detail.request.returnOn}', textDirection: TextDirection.ltr),
                        if (detail.request.estimatedAmount != null &&
                            detail.request.estimatedCurrency != null)
                          Text(
                            '${_travelHistoryText(context, 'المبلغ التقديري', 'Estimated amount', 'Montant estimé')}: ${detail.request.estimatedAmount} ${detail.request.estimatedCurrency}',
                            textDirection: TextDirection.ltr,
                          ),
                      ],
                    ),
                  ),
                ),
                if (_expenseClaimLinks != null ||
                    _loadingExpenseClaims ||
                    _expenseClaimError != null) ...[
                  const SizedBox(height: 12),
                  _expenseClaimLinksCard(detail),
                ],
                const SizedBox(height: 12),
                Text(_travelHistoryText(context, 'إصدارات الطلب غير القابلة للتغيير', 'Immutable request revisions', 'Révisions immuables de la demande'), style: Theme.of(context).textTheme.titleLarge),
                Text(_travelHistoryText(
                  context,
                  'كل مبلغ ظاهر هو تقدير محفوظ بعملته الأصلية. لا تتضمن هذه الصفحة تكاليف فعلية أو مطالبات أو مدفوعات.',
                  'Amounts are estimates preserved in their original currencies. This history contains no actual costs, claims, or payments.',
                  'Les montants sont des estimations conservées dans leur devise d’origine. Cet historique n’inclut aucun coût réel, réclamation ou paiement.',
                )),
                const SizedBox(height: 8),
                if (detail.revisions.isEmpty)
                  Text(_travelHistoryText(context, 'لا توجد إصدارات محفوظة.', 'No revisions are recorded.', 'Aucune révision enregistrée.'))
                else
                  for (final revision in detail.revisions)
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${_travelHistoryText(context, 'الإصدار', 'Revision', 'Révision')} ${revision.revision} · ${_revisionKindLabel(context, revision.revisionKind)}',
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            const SizedBox(height: 8),
                            _revisionLine(context, 'الوجهة', 'Destination', 'Destination', revision.destination),
                            _revisionLine(context, 'الغرض', 'Purpose', 'Objet', revision.businessPurpose),
                            _revisionLine(context, 'التواريخ', 'Dates', 'Dates', '${revision.departureOn} – ${revision.returnOn}'),
                            _revisionLine(context, 'نطاق الفرع', 'Branch scope', 'Périmètre de succursale', _branchLabel(revision.branchId)),
                            if (revision.branchId != null)
                              _revisionLine(context, 'معرّف الفرع', 'Branch ID', 'ID de succursale', revision.branchId!, ltr: true),
                            if (revision.projectId != null)
                              _revisionLine(context, 'معرّف المشروع', 'Project ID', 'ID du projet', revision.projectId!, ltr: true),
                            if (revision.costCenterId != null)
                              _revisionLine(context, 'معرّف مركز التكلفة', 'Cost center ID', 'ID du centre de coûts', revision.costCenterId!, ltr: true),
                            if (revision.estimatedAmount != null &&
                                revision.estimatedCurrency != null)
                              _revisionLine(context, 'التقدير', 'Estimate', 'Estimation', '${revision.estimatedAmount} ${revision.estimatedCurrency}', ltr: true),
                            if (revision.approvalPolicyId != null)
                              _revisionLine(context, 'إصدار سياسة الموافقة', 'Approval policy version', 'Version de la politique d’approbation', '${revision.approvalPolicyVersion ?? ''}'),
                            if (revision.approvalPolicyId != null)
                              _revisionLine(context, 'معرّف سياسة الموافقة', 'Approval policy ID', 'ID de la politique d’approbation', revision.approvalPolicyId!, ltr: true),
                            if (revision.submittedBy != null)
                              _revisionLine(context, 'معرّف مقدم الطلب', 'Submitter ID', 'ID du demandeur', revision.submittedBy!, ltr: true),
                            _revisionLine(context, 'معرّف منشئ السجل', 'Recorded by ID', 'ID du créateur', revision.createdBy, ltr: true),
                            _revisionLine(context, 'تاريخ الحفظ', 'Recorded', 'Enregistré', revision.createdAt, ltr: true),
                          ],
                        ),
                      ),
                    ),
              ],
            ),
    );
  }

  Widget _expenseClaimLinksCard(TravelRequestDetailResult detail) {
    final result = _expenseClaimLinks;
    final linkable = _linkableClaims(detail.request);
    final canOfferLink = result?.canLink == true &&
        detail.request.status == 'approved' &&
        detail.request.employeeId == widget.employee?.id &&
        _expenseClaims?.canRead == true &&
        _expenseClaims?.canCreateDraft == true;
    final linked = result?.links ?? const <TravelExpenseClaimLink>[];
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _travelHistoryText(context, 'مطالبات المصاريف المرتبطة', 'Linked expense claims', 'Notes de frais liées'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            if (_loadingExpenseClaims)
              const LinearProgressIndicator()
            else if (_expenseClaimError != null)
              Text(_expenseClaimError!)
            else if (linked.isEmpty)
              Text(_travelHistoryText(context, 'لا توجد مطالبات مرتبطة.', 'No expense claims are linked.', 'Aucune note de frais n’est liée.'))
            else
              for (final link in linked)
                ListTile(
                  key: ValueKey('travel-expense-link-${link.claimId}'),
                  contentPadding: EdgeInsets.zero,
                  title: Text('${_travelHistoryText(context, 'معرّف المطالبة', 'Claim ID', 'ID de la note')}: ${link.claimId}', textDirection: TextDirection.ltr),
                  subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('${_travelHistoryText(context, 'الحالة', 'Status', 'Statut')}: ${_expenseClaimStatusLabel(context, link.claimStatus)} · ${_travelHistoryText(context, 'الإصدار', 'Version', 'Version')} ${link.claimVersion}'),
                      if (link.reviewRequired)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            _travelHistoryText(
                              context,
                              'تتطلب هذه المطالبة مراجعة يدوية بسبب تغيير في أهلية الرحلة أو إلغائها. لم يتم عكس الربط تلقائياً.',
                              'This claim needs manual review because the trip eligibility changed or the trip was cancelled. The link was not reversed automatically.',
                              'Cette note nécessite une vérification manuelle, car l’admissibilité du voyage a changé ou le voyage a été annulé. Le lien n’a pas été annulé automatiquement.',
                            ),
                            key: ValueKey('travel-expense-link-review-${link.claimId}'),
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.error,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
            if (canOfferLink) ...[
              const SizedBox(height: 8),
              if (linkable.isEmpty)
                Text(_travelHistoryText(context, 'لا توجد مسودات مؤهلة ضمن نطاق هذا الطلب.', 'No eligible drafts exist in this request scope.', 'Aucun brouillon admissible dans le périmètre de cette demande.'))
              else ...[
                DropdownButtonFormField<String>(
                  key: const ValueKey('travel-expense-claim-picker'),
                  value: linkable.any((claim) => claim['id'] == _selectedClaimId)
                      ? _selectedClaimId
                      : null,
                  decoration: InputDecoration(
                    labelText: _travelHistoryText(context, 'مسودة المطالبة', 'Draft claim', 'Brouillon de note'),
                  ),
                  items: [
                    for (final claim in linkable)
                      DropdownMenuItem<String>(
                        value: claim['id'] as String,
                        child: Text('${claim['id']} · v${claim['version']}', textDirection: TextDirection.ltr),
                      ),
                  ],
                  onChanged: _linkingClaim
                      ? null
                      : (value) => setState(() => _selectedClaimId = value),
                ),
                const SizedBox(height: 8),
                FilledButton.icon(
                  key: const ValueKey('travel-expense-claim-link-submit'),
                  onPressed: _selectedClaimId == null || _linkingClaim
                      ? null
                      : _linkSelectedClaim,
                  icon: _linkingClaim
                      ? const SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.link),
                  label: Text(_travelHistoryText(context, 'ربط المسودة', 'Link draft', 'Lier le brouillon')),
                ),
              ],
            ],
            if (_expenseClaimError != null && !_loadingExpenseClaims)
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: TextButton.icon(
                  onPressed: _loadingExpenseClaims ? null : _load,
                  icon: const Icon(Icons.refresh),
                  label: Text(_travelHistoryText(context, 'إعادة المحاولة', 'Retry', 'Réessayer')),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

Widget _revisionLine(
  BuildContext context,
  String ar,
  String en,
  String fr,
  String value, {
  bool ltr = false,
}) => Padding(
  padding: const EdgeInsets.symmetric(vertical: 2),
  child: Text(
    '${_travelHistoryText(context, ar, en, fr)}: $value',
    textDirection: ltr ? TextDirection.ltr : null,
  ),
);

Widget _errorPane(BuildContext context, Object error, VoidCallback retry) =>
    Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(error is HostError && error.reason == ApiFailure.forbidden
                ? _travelHistoryText(context, 'ليس لديك صلاحية قراءة هذا السجل.', 'You are not authorized to read this history.', 'Vous n’êtes pas autorisé à lire cet historique.')
                : _travelHistoryText(context, 'تعذر تحميل سجل الطلب.', 'Could not load request history.', 'Impossible de charger l’historique de la demande.'), textAlign: TextAlign.center),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: retry,
              icon: const Icon(Icons.refresh),
              label: Text(_travelHistoryText(context, 'إعادة المحاولة', 'Retry', 'Réessayer')),
            ),
          ],
        ),
      ),
    );
