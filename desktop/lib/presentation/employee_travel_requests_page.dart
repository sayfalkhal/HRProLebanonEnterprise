import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/providers.dart';
import '../data/host_client.dart';
import '../data/travel_request_client.dart';
import 'employee_travel_request_detail_page.dart';

String _travelText(BuildContext context, String ar, String en, String fr) =>
    switch (Localizations.localeOf(context).languageCode) {
      'ar' => ar,
      'fr' => fr,
      _ => en,
    };

String _travelStatus(BuildContext context, String status) => switch (status) {
  'draft' => _travelText(context, 'مسودة', 'Draft', 'Brouillon'),
  'pending_approval' => _travelText(context, 'بانتظار الموافقة', 'Pending approval', 'En attente d’approbation'),
  'approved' => _travelText(context, 'موافق عليه', 'Approved', 'Approuvé'),
  'rejected' => _travelText(context, 'مرفوض', 'Rejected', 'Rejeté'),
  'cancelled' => _travelText(context, 'ملغى', 'Cancelled', 'Annulé'),
  _ => _travelText(context, 'حالة أخرى', 'Other status', 'Autre état'),
};

String _travelError(BuildContext context, Object error) => switch (error) {
  HostError(reason: ApiFailure.unauthorized) => _travelText(
    context,
    'انتهت الجلسة. سجّل الدخول مجدداً.',
    'Your session ended. Sign in again.',
    'Votre session a expiré. Reconnectez-vous.',
  ),
  HostError(reason: ApiFailure.forbidden) => _travelText(
    context,
    'لا تملك صلاحية إدارة طلبات السفر لهذا الموظف.',
    'You do not have access to manage travel requests for this employee.',
    'Vous ne pouvez pas gérer les demandes de déplacement de cet employé.',
  ),
  HostError(reason: ApiFailure.conflict) => _travelText(
    context,
    'تغيّر الطلب. حدّث القائمة قبل إعادة المحاولة.',
    'The request changed. Refresh the list before retrying.',
    'La demande a changé. Actualisez la liste avant de réessayer.',
  ),
  _ => _travelText(
    context,
    'تعذّر تحميل طلبات السفر أو حفظ التغيير.',
    'Travel requests could not be loaded or saved.',
    'Impossible de charger les demandes ou d’enregistrer la modification.',
  ),
};

class EmployeeTravelRequestsPage extends ConsumerStatefulWidget {
  const EmployeeTravelRequestsPage({
    super.key,
    required this.company,
    required this.employee,
  });

  final Company company;
  final EmployeeRecord employee;

  @override
  ConsumerState<EmployeeTravelRequestsPage> createState() =>
      _EmployeeTravelRequestsPageState();
}

class _EmployeeTravelRequestsPageState
    extends ConsumerState<EmployeeTravelRequestsPage> {
  List<TravelRequestRecord> _requests = const [];
  TravelRequestCapabilities? _capabilities;
  List<TravelScopeBranch> _manageableBranches = const [];
  bool _canManageCompanyScope = false;
  bool _scopeTargetsAvailable = false;
  bool _scopeTargetsUnavailable = false;
  bool _loading = true;
  Object? _error;
  int _loadGeneration = 0;
  final Map<String, String> _pendingOperations = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  TravelRequestClient get _client => TravelRequestClient(ref.read(hostProvider));

  Future<TravelRequestsResult> _fetch(String token) => _client.list(
    token,
    widget.company.id,
    employeeId: widget.employee.id,
  );

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    final token = ref.read(sessionProvider);
    if (token == null) {
      setState(() {
        _requests = const [];
        _capabilities = null;
        _manageableBranches = const [];
        _canManageCompanyScope = false;
        _scopeTargetsAvailable = false;
        _scopeTargetsUnavailable = false;
        _error = const HostError(ApiFailure.unauthorized);
        _loading = false;
      });
      return;
    }
    setState(() {
      _requests = const [];
      _capabilities = null;
      _manageableBranches = const [];
      _canManageCompanyScope = false;
      _scopeTargetsAvailable = false;
      _scopeTargetsUnavailable = false;
      _error = null;
      _loading = true;
    });
    try {
      final result = await _fetch(token);
      TravelManageScopesResult? scopes;
      var scopeTargetsUnavailable = false;
      if (result.capabilities.canManage) {
        try {
          scopes = await _client.manageableScopes(token, widget.company.id);
          scopeTargetsUnavailable = !scopes.canManageCompany &&
              scopes.branches.isEmpty;
        } catch (_) {
          scopeTargetsUnavailable = true;
        }
      }
      if (mounted && generation == _loadGeneration) {
        setState(() {
          _requests = result.requests;
          _capabilities = result.capabilities;
          _manageableBranches = scopes?.branches ?? const [];
          _canManageCompanyScope = scopes?.canManageCompany ?? false;
          _scopeTargetsAvailable = scopes != null &&
              (scopes.canManageCompany || scopes.branches.isNotEmpty);
          _scopeTargetsUnavailable = scopeTargetsUnavailable;
        });
      }
    } catch (error) {
      if (mounted && generation == _loadGeneration) {
        setState(() => _error = error);
      }
    } finally {
      if (mounted && generation == _loadGeneration) {
        setState(() => _loading = false);
      }
    }
  }

  String _signature(String action, Map<String, Object?> body, {int? version}) =>
      '$action:${version ?? ''}:${jsonEncode(body)}';

  String _operationFor(String signature) =>
      _pendingOperations.putIfAbsent(signature, newOperationId);

  bool _canManageTarget(String? branchId) =>
      _capabilities?.canManage == true &&
      (branchId == null
          ? _canManageCompanyScope
          : _manageableBranches.any((branch) => branch.id == branchId));

  bool get _canCreateAtAuthorizedScope =>
      _capabilities?.canManage == true &&
      _scopeTargetsAvailable &&
      (widget.employee.branchId == null
          ? _canManageCompanyScope
          : _manageableBranches.any(
              (branch) => branch.id == widget.employee.branchId,
            ));

  List<TravelScopeBranch> _branchesForStoredScope(String? branchId) =>
      branchId == null
          ? const []
          : _manageableBranches
                .where((branch) => branch.id == branchId)
                .toList(growable: false);

  Future<void> _create() async {
    if (!_canCreateAtAuthorizedScope) return;
    final draft = await showDialog<_TravelDraft>(
      context: context,
      builder: (_) => _TravelRequestFormDialog(
        branches: _branchesForStoredScope(widget.employee.branchId),
        canManageCompanyScope:
            widget.employee.branchId == null && _canManageCompanyScope,
      ),
    );
    if (draft == null || !mounted) return;
    final body = draft.body(widget.employee.id);
    final signature = _signature('create', body);
    final token = ref.read(sessionProvider);
    if (token == null) return;
    await _mutate(
      signature,
      () => _client.create(
        token,
        widget.company.id,
        _operationFor(signature),
        employeeId: widget.employee.id,
        destination: draft.destination,
        businessPurpose: draft.businessPurpose,
        departureOn: draft.departureOn,
        returnOn: draft.returnOn,
        branchId: draft.branchId,
        projectId: draft.projectId,
        costCenterId: draft.costCenterId,
        estimatedAmount: draft.estimatedAmount,
        estimatedCurrency: draft.estimatedCurrency,
        status: 'draft',
      ),
    );
  }

  Future<void> _edit(TravelRequestRecord request) async {
    if (!_canManageTarget(request.branchId) || request.status != 'draft') return;
    final draft = await showDialog<_TravelDraft>(
      context: context,
      builder: (_) => _TravelRequestFormDialog(
        request: request,
        branches: _branchesForStoredScope(request.branchId),
        canManageCompanyScope:
            request.branchId == null && _canManageCompanyScope,
      ),
    );
    if (draft == null || !mounted) return;
    final body = draft.body(widget.employee.id);
    final signature = _signature(
      'update:${request.id}',
      body,
      version: request.version,
    );
    final token = ref.read(sessionProvider);
    if (token == null) return;
    await _mutate(
      signature,
      () => _client.updateDraft(
        token,
        widget.company.id,
        request.id,
        request.version,
        _operationFor(signature),
        employeeId: widget.employee.id,
        destination: draft.destination,
        businessPurpose: draft.businessPurpose,
        departureOn: draft.departureOn,
        returnOn: draft.returnOn,
        branchId: draft.branchId,
        projectId: draft.projectId,
        costCenterId: draft.costCenterId,
        estimatedAmount: draft.estimatedAmount,
        estimatedCurrency: draft.estimatedCurrency,
        status: 'draft',
      ),
    );
  }

  Future<void> _amendApproved(TravelRequestRecord request) async {
    if (!_canManageTarget(request.branchId) || request.status != 'approved') return;
    final draft = await showDialog<_TravelDraft>(
      context: context,
      builder: (_) => _TravelRequestFormDialog(
        request: request,
        amendment: true,
        branches: _branchesForStoredScope(request.branchId),
        canManageCompanyScope:
            request.branchId == null && _canManageCompanyScope,
      ),
    );
    if (draft == null || !mounted) return;
    final body = draft.amendmentBody();
    final signature = _signature(
      'amend:${request.id}',
      body,
      version: request.version,
    );
    final token = ref.read(sessionProvider);
    if (token == null) return;
    await _mutate(
      signature,
      () => _client.amendApproved(
        token,
        widget.company.id,
        request.id,
        request.version,
        _operationFor(signature),
        destination: draft.destination,
        businessPurpose: draft.businessPurpose,
        departureOn: draft.departureOn,
        returnOn: draft.returnOn,
        branchId: draft.branchId,
        projectId: draft.projectId,
        costCenterId: draft.costCenterId,
        estimatedAmount: draft.estimatedAmount,
        estimatedCurrency: draft.estimatedCurrency,
      ),
    );
  }

  Future<void> _requestApprovedCancellation(
    TravelRequestRecord request,
  ) async {
    if (!_canManageTarget(request.branchId) || request.status != 'approved') return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(_travelText(context, 'طلب إلغاء رحلة معتمدة؟', 'Request cancellation of approved travel?', 'Demander l’annulation du voyage approuvé ?')),
        content: Text(_travelText(
          context,
          'سيُرسل الإلغاء كتعديل جديد لمراجعة مستقلة؛ لن يُلغى الطلب فوراً.',
          'Cancellation will be submitted as a new amendment for independent review; the request will not be cancelled immediately.',
          'L’annulation sera soumise comme une nouvelle modification pour examen indépendant; la demande ne sera pas annulée immédiatement.',
        )),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(_travelText(context, 'رجوع', 'Keep', 'Conserver'))),
          FilledButton(
            key: const ValueKey('travel-request-cancellation-amendment-confirm'),
            onPressed: () => Navigator.pop(context, true),
            child: Text(_travelText(context, 'إرسال للإلغاء للمراجعة', 'Submit cancellation for review', 'Soumettre l’annulation pour examen')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final body = const {'kind': 'cancellation'};
    final signature = _signature(
      'cancellation-amendment:${request.id}',
      body,
      version: request.version,
    );
    final token = ref.read(sessionProvider);
    if (token == null) return;
    await _mutate(
      signature,
      () => _client.requestApprovedCancellation(
        token,
        widget.company.id,
        request.id,
        request.version,
        _operationFor(signature),
      ),
    );
  }

  Future<void> _transition(TravelRequestRecord request, String action) async {
    if (!_canManageTarget(request.branchId)) return;
    final signature = _signature(
      '$action:${request.id}',
      const {},
      version: request.version,
    );
    final token = ref.read(sessionProvider);
    if (token == null) return;
    await _mutate(
      signature,
      () => action == 'submit'
          ? _client.submit(
              token,
              widget.company.id,
              request.id,
              request.version,
              _operationFor(signature),
            )
          : _client.cancel(
              token,
              widget.company.id,
              request.id,
              request.version,
              _operationFor(signature),
            ),
    );
  }

  Future<void> _openRequestDetail(TravelRequestRecord request) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => EmployeeTravelRequestDetailPage(
          company: widget.company,
          employee: widget.employee,
          requestId: request.id,
        ),
      ),
    );
    if (mounted) await _load();
  }

  Future<void> _mutate(String signature, Future<void> Function() action) async {
    try {
      await action();
      _pendingOperations.remove(signature);
      if (mounted) await _load();
    } catch (error) {
      if (!mounted) return;
      if (error is HostError && error.reason == ApiFailure.conflict) {
        _pendingOperations.remove(signature);
        await _load();
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(_travelError(context, error))),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final canRead = _capabilities?.canRead == true ||
        _capabilities?.canManage == true ||
        _capabilities?.canReview == true;
    final canManage = _canCreateAtAuthorizedScope;
    return Scaffold(
      appBar: AppBar(
        title: Text(_travelText(context, 'طلبات السفر', 'Travel requests', 'Demandes de déplacement')),
        actions: [
          IconButton(
            key: const ValueKey('travel-requests-refresh'),
            tooltip: _travelText(context, 'تحديث', 'Refresh', 'Actualiser'),
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      floatingActionButton: !_loading && _error == null && canManage
          ? FloatingActionButton.extended(
              key: const ValueKey('travel-request-add'),
              onPressed: _create,
              icon: const Icon(Icons.add),
              label: Text(_travelText(context, 'طلب سفر', 'Travel request', 'Demande de déplacement')),
            )
          : null,
      body: _body(context, canRead, canManage),
    );
  }

  Widget _body(BuildContext context, bool canRead, bool canManage) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(_travelError(context, _error!), textAlign: TextAlign.center),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                key: const ValueKey('travel-requests-retry'),
                onPressed: _load,
                icon: const Icon(Icons.refresh),
                label: Text(_travelText(context, 'إعادة المحاولة', 'Retry', 'Réessayer')),
              ),
            ],
          ),
        ),
      );
    }
    if (!canRead) {
      return Center(
        child: Text(_travelText(context, 'لا تملك صلاحية قراءة طلبات السفر.', 'You cannot read travel requests.', 'Vous ne pouvez pas lire les demandes de déplacement.')),
      );
    }
    if (_requests.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (_scopeTargetsUnavailable && _capabilities?.canManage == true)
              _scopeWarning(context),
            Text(_travelText(context, 'لا توجد طلبات سفر لهذا الموظف.', 'This employee has no travel requests.', 'Cet employé n’a aucune demande de déplacement.')),
          ],
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
      children: [
        if (_scopeTargetsUnavailable && _capabilities?.canManage == true)
          _scopeWarning(context),
        for (final request in _requests)
          Card(
            child: ListTile(
              key: ValueKey('travel-request-${request.id}'),
              leading: const Icon(Icons.flight_outlined),
              title: Text(request.destination),
              subtitle: Text([
                '${_travelStatus(context, request.status)} · ${request.departureOn} – ${request.returnOn}',
                request.businessPurpose,
                if (request.estimatedAmount != null && request.estimatedCurrency != null)
                  '${request.estimatedAmount} ${request.estimatedCurrency}',
                '${_travelText(context, 'الإصدار', 'Version', 'Version')} ${request.version} · ${_travelText(context, 'المراجعة', 'Revision', 'Révision')} ${request.currentRevision}',
              ].join('\n')),
              isThreeLine: true,
              onTap: () => _openRequestDetail(request),
              trailing: canManage
                  ? (_canManageTarget(request.branchId)
                      ? _actions(context, request)
                      : null)
                  : null,
            ),
          ),
      ],
    );
  }

  Widget _scopeWarning(BuildContext context) => Padding(
    padding: const EdgeInsets.all(16),
    child: Text(_travelText(
      context,
      'تعذر تحميل النطاقات التي تملك صلاحية إدارتها؛ تم إخفاء إجراءات التعديل.',
      'Could not load your authorized travel scopes; management actions are hidden.',
      'Impossible de charger vos périmètres de voyage autorisés ; les actions de gestion sont masquées.',
    )),
  );

  Widget? _actions(BuildContext context, TravelRequestRecord request) {
    final actions = <Widget>[];
    if (request.status == 'draft') {
      actions.add(
        IconButton(
          key: ValueKey('travel-request-edit-${request.id}'),
          tooltip: _travelText(context, 'تعديل المسودة', 'Edit draft', 'Modifier le brouillon'),
          onPressed: () => _edit(request),
          icon: const Icon(Icons.edit_outlined),
        ),
      );
      actions.add(
        IconButton(
          key: ValueKey('travel-request-submit-${request.id}'),
          tooltip: _travelText(context, 'إرسال للمراجعة', 'Submit for review', 'Soumettre pour examen'),
          onPressed: () => _transition(request, 'submit'),
          icon: const Icon(Icons.send_outlined),
        ),
      );
    }
    if (request.status == 'draft' || request.status == 'pending_approval') {
      actions.add(
        IconButton(
          key: ValueKey('travel-request-cancel-${request.id}'),
          tooltip: _travelText(context, 'إلغاء الطلب', 'Cancel request', 'Annuler la demande'),
          onPressed: () => _confirmCancel(context, request),
          icon: const Icon(Icons.cancel_outlined),
        ),
      );
    }
    if (request.status == 'approved') {
      actions.add(
        IconButton(
          key: ValueKey('travel-request-amend-${request.id}'),
          tooltip: _travelText(context, 'تعديل الرحلة المعتمدة', 'Amend approved travel', 'Modifier le voyage approuvé'),
          onPressed: () => _amendApproved(request),
          icon: const Icon(Icons.edit_note_outlined),
        ),
      );
      actions.add(
        IconButton(
          key: ValueKey('travel-request-approved-cancel-${request.id}'),
          tooltip: _travelText(context, 'طلب إلغاء معتمد', 'Request approved-travel cancellation', 'Demander l’annulation du voyage approuvé'),
          onPressed: () => _requestApprovedCancellation(request),
          icon: const Icon(Icons.event_busy_outlined),
        ),
      );
    }
    if (actions.isEmpty) return null;
    return Row(mainAxisSize: MainAxisSize.min, children: actions);
  }

  Future<void> _confirmCancel(BuildContext context, TravelRequestRecord request) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(_travelText(context, 'إلغاء طلب السفر؟', 'Cancel this travel request?', 'Annuler cette demande ?')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(_travelText(context, 'رجوع', 'Keep', 'Conserver'))),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(_travelText(context, 'إلغاء الطلب', 'Cancel request', 'Annuler la demande'))),
        ],
      ),
    );
    if (confirmed == true) await _transition(request, 'cancel');
  }
}

class _TravelDraft {
  const _TravelDraft({
    required this.destination,
    required this.businessPurpose,
    required this.departureOn,
    required this.returnOn,
    required this.branchId,
    required this.projectId,
    required this.costCenterId,
    required this.estimatedAmount,
    required this.estimatedCurrency,
  });

  final String destination, businessPurpose, departureOn, returnOn;
  final String? branchId, projectId, costCenterId, estimatedAmount, estimatedCurrency;

  Map<String, Object?> body(String employeeId) => {
    'employee_id': employeeId,
    'destination': destination,
    'business_purpose': businessPurpose,
    'departure_on': departureOn,
    'return_on': returnOn,
    'branch_id': branchId,
    'project_id': projectId,
    'cost_center_id': costCenterId,
    'estimated_amount': estimatedAmount,
    'estimated_currency': estimatedCurrency,
    'status': 'draft',
  };

  Map<String, Object?> amendmentBody() => {
    'kind': 'amendment',
    'destination': destination,
    'business_purpose': businessPurpose,
    'departure_on': departureOn,
    'return_on': returnOn,
    'branch_id': branchId,
    'project_id': projectId,
    'cost_center_id': costCenterId,
    'estimated_amount': estimatedAmount,
    'estimated_currency': estimatedCurrency,
  };
}

class _TravelRequestFormDialog extends StatefulWidget {
  const _TravelRequestFormDialog({
    this.request,
    this.amendment = false,
    required this.branches,
    required this.canManageCompanyScope,
  });

  final TravelRequestRecord? request;
  final bool amendment;
  final List<TravelScopeBranch> branches;
  final bool canManageCompanyScope;

  @override
  State<_TravelRequestFormDialog> createState() => _TravelRequestFormDialogState();
}

class _TravelRequestFormDialogState extends State<_TravelRequestFormDialog> {
  final _form = GlobalKey<FormState>();
  final _destination = TextEditingController();
  final _purpose = TextEditingController();
  final _departure = TextEditingController();
  final _return = TextEditingController();
  final _project = TextEditingController();
  final _costCenter = TextEditingController();
  final _amount = TextEditingController();
  final _currency = TextEditingController();
  String? _branchChoice;

  @override
  void initState() {
    super.initState();
    final request = widget.request;
    _destination.text = request?.destination ?? '';
    _purpose.text = request?.businessPurpose ?? '';
    _departure.text = request?.departureOn ?? '';
    _return.text = request?.returnOn ?? '';
    _project.text = request?.projectId ?? '';
    _costCenter.text = request?.costCenterId ?? '';
    _amount.text = request?.estimatedAmount ?? '';
    _currency.text = request?.estimatedCurrency ?? '';
    _branchChoice = request == null
        ? null
        : request.branchId == null
        ? 'company'
        : request.branchId;
  }

  @override
  void dispose() {
    _destination.dispose();
    _purpose.dispose();
    _departure.dispose();
    _return.dispose();
    _project.dispose();
    _costCenter.dispose();
    _amount.dispose();
    _currency.dispose();
    super.dispose();
  }

  String? _required(String? value) => value == null || value.trim().isEmpty
      ? _travelText(context, 'هذا الحقل مطلوب.', 'This field is required.', 'Ce champ est obligatoire.')
      : null;

  String? _maxRunes(String? value, int max) =>
      value != null &&
              (value.contains('\u0000') || value.trim().runes.length > max)
          ? _travelText(context, 'تجاوز النص الحد المسموح أو يحتوي محرفاً غير صالح.', 'Text exceeds the allowed length or contains an invalid character.', 'Le texte dépasse la longueur autorisée ou contient un caractère invalide.')
          : null;

  String? _date(String? value) {
    final text = value?.trim() ?? '';
    if (text.isEmpty) return _required(value);
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(text)) {
      return _travelText(context, 'أدخل التاريخ بصيغة YYYY-MM-DD.', 'Use the YYYY-MM-DD date format.', 'Utilisez le format de date AAAA-MM-JJ.');
    }
    final parsed = DateTime.tryParse(text);
    if (parsed == null || _travelDate(parsed) != text) {
      return _travelText(context, 'أدخل تاريخاً تقويمياً صالحاً.', 'Enter a valid calendar date.', 'Entrez une date calendaire valide.');
    }
    return null;
  }

  String? _reference(String? value) {
    if (value == null || value.trim().isEmpty) return null;
    return RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$')
            .hasMatch(value.trim())
        ? null
        : _travelText(context, 'أدخل UUID صالحاً أو اترك الحقل فارغاً.', 'Enter a valid UUID or leave this field blank.', 'Entrez un UUID valide ou laissez ce champ vide.');
  }

  String? _estimateAmount(String? value) {
    final amount = value?.trim() ?? '';
    final currency = _currency.text.trim();
    if (amount.isEmpty && currency.isEmpty) return null;
    if (amount.isEmpty || currency.isEmpty) {
      return _travelText(context, 'أدخل المبلغ والعملة معاً أو اتركهما فارغين.', 'Enter both estimate amount and currency, or leave both blank.', 'Saisissez le montant et la devise ensemble, ou laissez les deux vides.');
    }
    if (!RegExp(r'^(?:0|[1-9][0-9]*)(?:\.[0-9]+)?$').hasMatch(amount)) {
      return _travelText(context, 'أدخل مبلغاً عشرياً صالحاً دون تقريب.', 'Enter a decimal amount without rounding.', 'Saisissez un montant décimal sans arrondi.');
    }
    return null;
  }

  String? _estimateCurrency(String? value) {
    final amount = _amount.text.trim();
    final currency = value?.trim() ?? '';
    if (amount.isEmpty && currency.isEmpty) return null;
    if (amount.isEmpty || currency.isEmpty) {
      return _travelText(context, 'أدخل المبلغ والعملة معاً أو اتركهما فارغين.', 'Enter both estimate amount and currency, or leave both blank.', 'Saisissez le montant et la devise ensemble, ou laissez les deux vides.');
    }
    return RegExp(r'^[A-Z]{3}$').hasMatch(currency)
        ? null
        : _travelText(context, 'أدخل رمز عملة مكوناً من ثلاثة أحرف كبيرة.', 'Enter a three-letter uppercase currency code.', 'Saisissez un code devise de trois lettres majuscules.');
  }

  Future<void> _chooseDate(TextEditingController controller) async {
    final current = DateTime.now();
    final parsed = DateTime.tryParse(controller.text);
    final date = await showDatePicker(
      context: context,
      initialDate: parsed ?? current,
      firstDate: DateTime(1),
      lastDate: DateTime(9999, 12, 31),
    );
    if (date != null) setState(() => controller.text = _travelDate(date));
  }

  @override
  Widget build(BuildContext context) {
    final editing = widget.request != null;
    final branchIds = widget.branches.map((branch) => branch.id).toSet();
    final branches = widget.branches;
    final selectedBranch = _branchChoice;
    final selectedBranchExists =
        (selectedBranch == 'company' && widget.canManageCompanyScope) ||
        (selectedBranch != null && branchIds.contains(selectedBranch));
    return AlertDialog(
      title: Text(_travelText(context, widget.amendment ? 'تعديل رحلة معتمدة' : editing ? 'تعديل مسودة السفر' : 'طلب سفر جديد', widget.amendment ? 'Amend approved travel' : editing ? 'Edit travel draft' : 'New travel request', widget.amendment ? 'Modifier le voyage approuvé' : editing ? 'Modifier le brouillon' : 'Nouvelle demande de déplacement')),
      content: SizedBox(
        width: 560,
        child: Form(
          key: _form,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _field('travel-request-destination', _destination, _travelText(context, 'الوجهة', 'Destination', 'Destination'), validator: (value) => _required(value) ?? _maxRunes(value, 240)),
                _field('travel-request-purpose', _purpose, _travelText(context, 'الغرض التجاري', 'Business purpose', 'Objet professionnel'), validator: (value) => _required(value) ?? _maxRunes(value, 4000), maxLines: 3),
                _dateField('travel-request-departure', _departure, _travelText(context, 'تاريخ المغادرة', 'Departure date', 'Date de départ')),
                _dateField('travel-request-return', _return, _travelText(context, 'تاريخ العودة', 'Return date', 'Date de retour'), validator: (value) {
                  final valid = _date(value);
                  if (valid != null) return valid;
                  final departure = DateTime.tryParse(_departure.text.trim());
                  final returned = DateTime.tryParse(value!.trim());
                  return departure != null && returned != null && !returned.isBefore(departure)
                      ? null
                      : _travelText(context, 'يجب أن يكون تاريخ العودة في يوم المغادرة أو بعده.', 'Return date must be on or after departure.', 'La date de retour doit être le jour du départ ou après.');
                }),
                DropdownButtonFormField<String>(
                  key: const ValueKey('travel-request-branch'),
                  initialValue: selectedBranchExists ? selectedBranch : null,
                  decoration: InputDecoration(labelText: _travelText(context, 'نطاق الفرع *', 'Branch scope *', 'Périmètre de succursale *')),
                  validator: (value) => value == null ? _required(null) : null,
                  items: [
                    if (widget.canManageCompanyScope)
                      DropdownMenuItem(value: 'company', child: Text(_travelText(context, 'على مستوى الشركة (null)', 'Company-wide (null)', 'Entreprise entière (null)'))),
                    for (final branch in branches)
                      DropdownMenuItem(value: branch.id, child: Text(branch.names[Localizations.localeOf(context).languageCode] ?? branch.code)),
                  ],
                  onChanged: widget.amendment
                      ? null
                      : (value) => setState(() => _branchChoice = value),
                ),
                _field('travel-request-project-id', _project, _travelText(context, 'معرّف المشروع (اختياري)', 'Project ID (optional)', 'ID du projet (facultatif)'), validator: _reference, direction: TextDirection.ltr),
                _field('travel-request-cost-center-id', _costCenter, _travelText(context, 'معرّف مركز التكلفة (اختياري)', 'Cost center ID (optional)', 'ID du centre de coûts (facultatif)'), validator: _reference, direction: TextDirection.ltr),
                _field('travel-request-estimated-amount', _amount, _travelText(context, 'المبلغ التقديري (اختياري)', 'Estimated amount (optional)', 'Montant estimé (facultatif)'), validator: _estimateAmount, controllerChanged: () => _form.currentState?.validate(), keyboardType: const TextInputType.numberWithOptions(decimal: true), direction: TextDirection.ltr),
                _field('travel-request-estimated-currency', _currency, _travelText(context, 'العملة التقديرية (اختيارية)', 'Estimated currency (optional)', 'Devise estimée (facultative)'), validator: _estimateCurrency, controllerChanged: () => _form.currentState?.validate(), direction: TextDirection.ltr),
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: Text(_travelText(
                      context,
                      widget.amendment
                          ? 'سيُرسل التعديل كمراجعة مستقلة. لا يمكن تغيير نطاق الفرع.'
                          : 'سيُحفظ هذا الطلب كمسودة. استخدم إجراء الإرسال بعد مراجعتها.',
                      widget.amendment
                          ? 'This amendment will enter independent review. Its branch scope cannot change.'
                          : 'This request will be saved as a draft. Use Submit after reviewing it.',
                      widget.amendment
                          ? 'Cette modification sera soumise à un examen indépendant. Le périmètre de succursale ne peut pas changer.'
                          : 'Cette demande sera enregistrée comme brouillon. Utilisez Soumettre après vérification.',
                    )),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(_travelText(context, 'إلغاء', 'Close', 'Fermer'))),
        FilledButton(
          key: const ValueKey('travel-request-save'),
          onPressed: () {
            if (!_form.currentState!.validate()) return;
            final departure = DateTime.parse(_departure.text.trim());
            final returned = DateTime.parse(_return.text.trim());
            if (returned.isBefore(departure)) return;
            Navigator.pop(
              context,
              _TravelDraft(
                destination: _destination.text.trim(),
                businessPurpose: _purpose.text.trim(),
                departureOn: _departure.text.trim(),
                returnOn: _return.text.trim(),
                branchId: _branchChoice == 'company' ? null : _branchChoice,
                projectId: _nullIfBlank(_project.text),
                costCenterId: _nullIfBlank(_costCenter.text),
                estimatedAmount: _nullIfBlank(_amount.text),
                estimatedCurrency: _nullIfBlank(_currency.text),
              ),
            );
          },
          child: Text(_travelText(context, widget.amendment ? 'إرسال التعديل للمراجعة' : 'حفظ', widget.amendment ? 'Submit amendment for review' : 'Save', widget.amendment ? 'Soumettre la modification' : 'Enregistrer')),
        ),
      ],
    );
  }

  String? _nullIfBlank(String value) => value.trim().isEmpty ? null : value.trim();

  Widget _dateField(
    String key,
    TextEditingController controller,
    String label, {
    String? Function(String?)? validator,
  }) => Padding(
    padding: const EdgeInsets.only(top: 10),
    child: TextFormField(
      key: ValueKey(key),
      controller: controller,
      readOnly: true,
      validator: validator ?? _date,
      onTap: () => _chooseDate(controller),
      decoration: InputDecoration(
        labelText: label,
        suffixIcon: const Icon(Icons.calendar_today_outlined),
      ),
      textDirection: TextDirection.ltr,
    ),
  );

  Widget _field(
    String key,
    TextEditingController controller,
    String label, {
    String? Function(String?)? validator,
    int maxLines = 1,
    TextDirection? direction,
    TextInputType? keyboardType,
    VoidCallback? controllerChanged,
  }) => Padding(
    padding: const EdgeInsets.only(top: 10),
    child: TextFormField(
      key: ValueKey(key),
      controller: controller,
      validator: validator,
      maxLines: maxLines,
      textDirection: direction,
      keyboardType: keyboardType,
      onChanged: controllerChanged == null ? null : (_) => controllerChanged(),
      decoration: InputDecoration(labelText: label),
    ),
  );
}

String _travelDate(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
