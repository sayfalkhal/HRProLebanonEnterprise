import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/providers.dart';
import '../data/branch_record.dart';
import '../data/host_client.dart';
import 'leave_medical_attachment_dialog.dart';

String _leaveManagementText(
  BuildContext context,
  String ar,
  String en,
  String fr,
) => switch (Localizations.localeOf(context).languageCode) {
  'ar' => ar,
  'fr' => fr,
  _ => en,
};

class LeaveManagementPage extends ConsumerStatefulWidget {
  const LeaveManagementPage({required this.company, super.key});

  final Company company;

  @override
  ConsumerState<LeaveManagementPage> createState() =>
      _LeaveManagementPageState();
}

class _LeaveManagementPageState extends ConsumerState<LeaveManagementPage> {
  static const _pageSize = 50;
  static const _statuses = ['pending', 'approved', 'rejected', 'all'];

  List<Map<String, dynamic>> _requests = [];
  String _status = 'pending';
  int _page = 1;
  int _total = 0;
  int _totalPages = 1;
  bool _loading = true;
  bool _working = false;
  bool _canDecide = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({int? page}) async {
    final token = ref.read(sessionProvider);
    if (token == null) return;
    final requestedPage = page ?? _page;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result = await ref
          .read(hostProvider)
          .companyLeaveQueue(
            token,
            widget.company.id,
            status: _status,
            page: requestedPage,
            pageSize: _pageSize,
          );
      if (!mounted) return;
      setState(() {
        _requests = (result['requests'] as List)
            .map((row) => Map<String, dynamic>.from(row as Map))
            .toList(growable: false);
        _page = result['page'] as int;
        _total = result['total'] as int;
        _totalPages = result['total_pages'] as int;
        _canDecide = result['can_decide'] == true;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = _leaveManagementText(
            context,
            'تعذّر تحميل الطلبات. تحقق من اتصالك وصلاحية قراءة بيانات الإجازات.',
            'Could not load leave requests. Check connectivity and sensitive-data access.',
            'Impossible de charger les demandes. Vérifiez la connexion et l’accès aux données sensibles.',
          );
        });
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _decide(Map<String, dynamic> request, String decision) async {
    if (!_canDecide || _working) return;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          decision == 'approved'
              ? _leaveManagementText(
                  context,
                  'الموافقة على الإجازة',
                  'Approve leave request',
                  'Approuver la demande',
                )
              : _leaveManagementText(
                  context,
                  'رفض طلب الإجازة',
                  'Reject leave request',
                  'Refuser la demande',
                ),
        ),
        content: Text(
          _leaveManagementText(
            context,
            'سيُحفظ القرار في سجل التدقيق.',
            'The decision will be recorded in the audit history.',
            'La décision sera enregistrée dans l’historique d’audit.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(
              _leaveManagementText(context, 'إلغاء', 'Cancel', 'Annuler'),
            ),
          ),
          FilledButton(
            key: const ValueKey('leave-queue-confirm-decision'),
            onPressed: () => Navigator.pop(context, true),
            child: Text(
              decision == 'approved'
                  ? _leaveManagementText(
                      context,
                      'موافقة',
                      'Approve',
                      'Approuver',
                    )
                  : _leaveManagementText(context, 'رفض', 'Reject', 'Refuser'),
            ),
          ),
        ],
      ),
    );
    if (accepted != true || !mounted) return;
    final token = ref.read(sessionProvider);
    if (token == null) return;
    setState(() => _working = true);
    try {
      await ref
          .read(hostProvider)
          .decideCompanyLeaveRequest(
            token,
            widget.company.id,
            request,
            newOperationId(),
            decision,
          );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              decision == 'approved'
                  ? _leaveManagementText(
                      context,
                      'تمت الموافقة على الطلب.',
                      'Leave request approved.',
                      'Demande approuvée.',
                    )
                  : _leaveManagementText(
                      context,
                      'تم رفض الطلب.',
                      'Leave request rejected.',
                      'Demande refusée.',
                    ),
            ),
          ),
        );
      }
      await _load();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _leaveManagementText(
                context,
                'تعذّر حفظ القرار؛ ربما تغيّر الطلب أو الصلاحية.',
                'Could not save the decision. The request or access may have changed.',
                'Impossible d’enregistrer la décision. La demande ou les accès ont changé.',
              ),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _manageAttachments(Map<String, dynamic> request) async {
    if (!_canDecide || _working) return;
    setState(() => _working = true);
    try {
      final changed = await showDialog<bool>(
        context: context,
        builder: (_) => LeaveMedicalAttachmentDialog(
          company: widget.company,
          leave: request,
        ),
      );
      if (changed == true && mounted) await _load();
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  String _typeLabel(BuildContext context, String? type) => switch (type) {
    'annual' => _leaveManagementText(context, 'سنوية', 'Annual', 'Annuel'),
    'sick' => _leaveManagementText(context, 'مرضية', 'Sick', 'Maladie'),
    'unpaid' => _leaveManagementText(
      context,
      'من دون أجر',
      'Unpaid',
      'Sans solde',
    ),
    'personal' => _leaveManagementText(
      context,
      'شخصية',
      'Personal',
      'Personnel',
    ),
    _ => _leaveManagementText(context, 'أخرى', 'Other', 'Autre'),
  };

  String _statusLabel(BuildContext context, String? status) => switch (status) {
    'approved' => _leaveManagementText(
      context,
      'موافق عليها',
      'Approved',
      'Approuvée',
    ),
    'rejected' => _leaveManagementText(
      context,
      'مرفوضة',
      'Rejected',
      'Refusée',
    ),
    _ => _leaveManagementText(
      context,
      'بانتظار القرار',
      'Pending',
      'En attente',
    ),
  };

  bool _hasVisibleDateOverlap(Map<String, dynamic> request) {
    if (!{'pending', 'approved'}.contains(request['status'])) return false;
    final employeeId = request['employee_id'];
    final start = DateTime.tryParse(request['starts_on']?.toString() ?? '');
    final end = DateTime.tryParse(request['ends_on']?.toString() ?? '');
    if (employeeId is! String || start == null || end == null) return false;
    return _requests.any((other) {
      if (other['id'] == request['id'] ||
          other['employee_id'] != employeeId ||
          !{'pending', 'approved'}.contains(other['status'])) {
        return false;
      }
      final otherStart = DateTime.tryParse(
        other['starts_on']?.toString() ?? '',
      );
      final otherEnd = DateTime.tryParse(other['ends_on']?.toString() ?? '');
      return otherStart != null &&
          otherEnd != null &&
          !start.isAfter(otherEnd) &&
          !end.isBefore(otherStart);
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          _leaveManagementText(
            context,
            'طلبات الإجازات',
            'Leave requests',
            'Demandes de congé',
          ),
        ),
        actions: [
          IconButton(
            key: const ValueKey('leave-queue-refresh'),
            tooltip: _leaveManagementText(
              context,
              'تحديث',
              'Refresh',
              'Actualiser',
            ),
            onPressed: _loading || _working ? null : () => _load(),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final padding = constraints.maxWidth >= 1000 ? 32.0 : 16.0;
          return SingleChildScrollView(
            padding: EdgeInsets.all(padding),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1100),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      _leaveManagementText(
                        context,
                        'مراجعة طلبات الإجازة حسب الشركة والحالة.',
                        'Review leave requests across the company by status.',
                        'Consultez les demandes de congé par entreprise et par statut.',
                      ),
                      style: Theme.of(context).textTheme.bodyLarge,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      _leaveManagementText(
                        context,
                        'تُظهر الإشارات تداخل تواريخ الإجازة للموظف نفسه ضمن الطلبات الظاهرة في هذه الصفحة فقط؛ لا تتوفر أوقات بالساعات.',
                        'Overlap cues compare calendar dates for the same employee among requests on this page. Hour-level times are not available.',
                        'Les indicateurs comparent les dates pour un même employé parmi les demandes de cette page. Les heures ne sont pas disponibles.',
                      ),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 16),
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: SizedBox(
                        width: 260,
                        child: DropdownButtonFormField<String>(
                          key: const ValueKey('leave-queue-status'),
                          initialValue: _status,
                          decoration: InputDecoration(
                            labelText: _leaveManagementText(
                              context,
                              'الحالة',
                              'Status',
                              'Statut',
                            ),
                          ),
                          items: [
                            for (final status in _statuses)
                              DropdownMenuItem(
                                value: status,
                                child: Text(switch (status) {
                                  'pending' => _statusLabel(context, status),
                                  'approved' => _statusLabel(context, status),
                                  'rejected' => _statusLabel(context, status),
                                  _ => _leaveManagementText(
                                    context,
                                    'الكل',
                                    'All',
                                    'Tous',
                                  ),
                                }),
                              ),
                          ],
                          onChanged: _loading || _working
                              ? null
                              : (value) {
                                  if (value == null) return;
                                  setState(() {
                                    _status = value;
                                    _page = 1;
                                  });
                                  _load(page: 1);
                                },
                        ),
                      ),
                    ),
                    if (_loading)
                      const Padding(
                        padding: EdgeInsets.all(32),
                        child: Center(child: CircularProgressIndicator()),
                      )
                    else if (_error != null)
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(20),
                          child: Column(
                            children: [
                              Icon(Icons.lock_outline, color: colors.error),
                              const SizedBox(height: 8),
                              Text(_error!, textAlign: TextAlign.center),
                              const SizedBox(height: 12),
                              OutlinedButton.icon(
                                onPressed: () => _load(),
                                icon: const Icon(Icons.refresh),
                                label: Text(
                                  _leaveManagementText(
                                    context,
                                    'إعادة المحاولة',
                                    'Retry',
                                    'Réessayer',
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      )
                    else if (_requests.isEmpty)
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(
                            _leaveManagementText(
                              context,
                              'لا توجد طلبات بهذه الحالة.',
                              'There are no requests in this status.',
                              'Aucune demande pour ce statut.',
                            ),
                            textAlign: TextAlign.center,
                          ),
                        ),
                      )
                    else ...[
                      const SizedBox(height: 8),
                      for (final request in _requests)
                        Card(
                          key: ValueKey('leave-request-${request['id']}'),
                          margin: const EdgeInsets.only(bottom: 10),
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Wrap(
                                  alignment: WrapAlignment.spaceBetween,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  spacing: 12,
                                  runSpacing: 8,
                                  children: [
                                    Text(
                                      '${request['employee_no']} · ${_typeLabel(context, request['leave_type'] as String?)}',
                                      style: Theme.of(
                                        context,
                                      ).textTheme.titleMedium,
                                    ),
                                    Chip(
                                      label: Text(
                                        _statusLabel(
                                          context,
                                          request['status'] as String?,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  '${request['starts_on']}  —  ${request['ends_on']}',
                                  textDirection: TextDirection.ltr,
                                ),
                                if (_hasVisibleDateOverlap(request)) ...[
                                  const SizedBox(height: 8),
                                  Align(
                                    alignment: AlignmentDirectional.centerStart,
                                    child: Chip(
                                      avatar: const Icon(Icons.date_range),
                                      label: Text(
                                        _leaveManagementText(
                                          context,
                                          'تداخل في تواريخ ظاهرة',
                                          'Date overlap in this page',
                                          'Dates qui se chevauchent sur cette page',
                                        ),
                                      ),
                                      backgroundColor: colors.errorContainer,
                                    ),
                                  ),
                                ],
                                if ((request['details'] as Map?)?['note']
                                    case final String note
                                    when note.isNotEmpty) ...[
                                  const SizedBox(height: 8),
                                  Text(note),
                                ],
                                if (_canDecide &&
                                    request['status'] != 'rejected') ...[
                                  const SizedBox(height: 12),
                                  Wrap(
                                    spacing: 8,
                                    children: [
                                      if (request['status'] == 'pending') ...[
                                        FilledButton.icon(
                                          key: ValueKey(
                                            'leave-request-approve-${request['id']}',
                                          ),
                                          onPressed: _working
                                              ? null
                                              : () => _decide(
                                                  request,
                                                  'approved',
                                                ),
                                          icon: const Icon(Icons.check),
                                          label: Text(
                                            _leaveManagementText(
                                              context,
                                              'موافقة',
                                              'Approve',
                                              'Approuver',
                                            ),
                                          ),
                                        ),
                                        OutlinedButton.icon(
                                          key: ValueKey(
                                            'leave-request-reject-${request['id']}',
                                          ),
                                          onPressed: _working
                                              ? null
                                              : () => _decide(
                                                  request,
                                                  'rejected',
                                                ),
                                          icon: const Icon(Icons.close),
                                          label: Text(
                                            _leaveManagementText(
                                              context,
                                              'رفض',
                                              'Reject',
                                              'Refuser',
                                            ),
                                          ),
                                        ),
                                      ],
                                      OutlinedButton.icon(
                                        key: ValueKey(
                                          'leave-request-attachments-${request['id']}',
                                        ),
                                        onPressed: _working
                                            ? null
                                            : () => _manageAttachments(request),
                                        icon: const Icon(Icons.attach_file),
                                        label: Text(
                                          _leaveManagementText(
                                            context,
                                            'المرفقات الطبية',
                                            'Medical files',
                                            'Pièces médicales',
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          IconButton(
                            key: const ValueKey('leave-queue-previous'),
                            tooltip: _leaveManagementText(
                              context,
                              'الصفحة السابقة',
                              'Previous page',
                              'Page précédente',
                            ),
                            onPressed: _page <= 1 || _loading
                                ? null
                                : () => _load(page: _page - 1),
                            icon: const Icon(Icons.chevron_left),
                          ),
                          Text(
                            _leaveManagementText(
                              context,
                              'صفحة $_page من $_totalPages · $_total طلب',
                              'Page $_page of $_totalPages · $_total requests',
                              'Page $_page sur $_totalPages · $_total demandes',
                            ),
                          ),
                          IconButton(
                            key: const ValueKey('leave-queue-next'),
                            tooltip: _leaveManagementText(
                              context,
                              'الصفحة التالية',
                              'Next page',
                              'Page suivante',
                            ),
                            onPressed: _page >= _totalPages || _loading
                                ? null
                                : () => _load(page: _page + 1),
                            icon: const Icon(Icons.chevron_right),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
