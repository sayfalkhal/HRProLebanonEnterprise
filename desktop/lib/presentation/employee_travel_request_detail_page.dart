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

class EmployeeTravelRequestDetailPage extends ConsumerStatefulWidget {
  const EmployeeTravelRequestDetailPage({
    super.key,
    required this.company,
    required this.requestId,
    this.branches = const [],
  });

  final Company company;
  final String requestId;
  final List<BranchRecord> branches;

  @override
  ConsumerState<EmployeeTravelRequestDetailPage> createState() =>
      _EmployeeTravelRequestDetailPageState();
}

class _EmployeeTravelRequestDetailPageState
    extends ConsumerState<EmployeeTravelRequestDetailPage> {
  TravelRequestDetailResult? _detail;
  Object? _error;
  bool _loading = true;

  TravelRequestClient get _client => TravelRequestClient(ref.read(hostProvider));

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final token = ref.read(sessionProvider);
    if (token == null) {
      setState(() {
        _error = const HostError(ApiFailure.unauthorized);
        _loading = false;
      });
      return;
    }
    setState(() {
      _error = null;
      _loading = true;
    });
    try {
      final detail = await _client.detail(
        token,
        widget.company.id,
        widget.requestId,
      );
      if (!mounted) return;
      setState(() {
        _detail = detail;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error;
        _loading = false;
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
