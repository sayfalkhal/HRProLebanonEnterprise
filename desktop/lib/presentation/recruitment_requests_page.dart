import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/providers.dart';
import '../data/branch_record.dart';
import '../data/host_client.dart';
import '../data/recruitment_request_client.dart';
import '../data/staffing_plan_client.dart';
import '../data/staffing_plan_http_client.dart';
import 'recruitment_candidate_invitations_page.dart';
import 'recruitment_offers_page.dart';

String _recruitmentText(BuildContext context, String ar, String en, String fr) =>
    switch (Localizations.localeOf(context).languageCode) {
      'ar' => ar,
      'fr' => fr,
      _ => en,
    };

String _recruitmentError(BuildContext context, Object error) => switch (error) {
  HostError(reason: ApiFailure.unauthorized) => _recruitmentText(
    context, 'انتهت الجلسة. سجّل الدخول مجدداً.', 'Your session ended. Sign in again.', 'Votre session a expiré. Reconnectez-vous.',
  ),
  HostError(reason: ApiFailure.forbidden) => _recruitmentText(
    context, 'لا تملك صلاحية الوصول إلى طلبات التوظيف في هذا النطاق.', 'You cannot access recruitment requests in this scope.', 'Vous ne pouvez pas accéder aux demandes de recrutement dans ce périmètre.',
  ),
  HostError(reason: ApiFailure.conflict) => _recruitmentText(
    context, 'تغيّر الطلب. حدّث القائمة قبل المتابعة.', 'The request changed. Refresh the list before continuing.', 'La demande a changé. Actualisez la liste avant de continuer.',
  ),
  _ => _recruitmentText(
    context, 'تعذّر تحميل طلبات التوظيف أو حفظها.', 'Recruitment requests could not be loaded or saved.', 'Impossible de charger ou d’enregistrer les demandes de recrutement.',
  ),
};

String _recruitmentCloseBlockedNotice(BuildContext context) => _recruitmentText(
  context,
  'الإغلاق متاح بعد تسوية دعوة صادرة ما زالت سارية الصلاحية، أو دعوة مستهلكة بصرف النظر عن انتهاء صلاحية الرمز، أو عرض غير نهائي مرتبط بمقعد غير مشغول. استخدم المسار المصرح به؛ لا تُلغى الدعوة أو العرض تلقائياً.',
  'Close becomes available after resolving an issued invitation that has not expired, or a consumed invitation regardless of token expiry, or a non-terminal offer, linked to an unoccupied seat. Use its authorized workflow; invitations and offers are not cancelled automatically.',
  'La clôture sera disponible après le règlement d’une invitation émise non expirée, ou d’une invitation consommée quelle que soit l’expiration du jeton, ou d’une offre non terminale liée à un poste inoccupé. Utilisez le parcours autorisé ; les invitations et offres ne sont pas annulées automatiquement.',
);

String _recruitmentActionError(
  BuildContext context,
  Object error, {
  String? action,
}) {
  if (action == 'close' &&
      error is HostError &&
      error.code == 'recruitment_request_close_blocked_by_open_assignment') {
    return _recruitmentCloseBlockedNotice(context);
  }
  if (action == 'close' &&
      error is HostError &&
      error.reason == ApiFailure.conflict) {
    return _recruitmentText(
      context,
      'لم يُغلق الطلب لأن حالته تغيّرت أو تعذر التحقق من شروط الإغلاق. حدّث التفاصيل قبل المتابعة.',
      'The request was not closed because its state changed or closure conditions could not be confirmed. Refresh the details before continuing.',
      'La demande n’a pas été clôturée car son état a changé ou les conditions de clôture n’ont pas pu être confirmées. Actualisez les détails avant de continuer.',
    );
  }
  return _recruitmentError(context, error);
}

class RecruitmentRequestAccessGate extends ConsumerStatefulWidget {
  const RecruitmentRequestAccessGate({
    super.key,
    required this.company,
    required this.child,
  });

  final Company company;
  final Widget child;

  @override
  ConsumerState<RecruitmentRequestAccessGate> createState() =>
      _RecruitmentRequestAccessGateState();
}

class _RecruitmentRequestAccessGateState
    extends ConsumerState<RecruitmentRequestAccessGate> {
  String? _checkedToken;
  String? _checkedCompany;
  Future<bool>? _canAccess;

  Future<bool> _loadListAccess(String token) async {
    try {
      await RecruitmentRequestClient(
        ref.read(hostProvider),
      ).list(token, widget.company.id);
      // A successful list response proves this user may open the list.
      // Create remains gated by the response capability inside the page.
      return true;
    } catch (_) {
      return false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final token = ref.watch(sessionProvider);
    if (token == null) {
      _checkedToken = null;
      _canAccess = null;
      return const SizedBox.shrink();
    }
    if (_checkedToken != token || _checkedCompany != widget.company.id) {
      _checkedToken = token;
      _checkedCompany = widget.company.id;
      _canAccess = _loadListAccess(token);
    }
    return FutureBuilder<bool>(
      future: _canAccess,
      builder: (context, snapshot) =>
          snapshot.data == true ? widget.child : const SizedBox.shrink(),
    );
  }
}

class RecruitmentRequestsPage extends ConsumerStatefulWidget {
  const RecruitmentRequestsPage({super.key, required this.company});
  final Company company;

  @override
  ConsumerState<RecruitmentRequestsPage> createState() =>
      _RecruitmentRequestsPageState();
}

class _RecruitmentRequestsPageState extends ConsumerState<RecruitmentRequestsPage> {
  late final RecruitmentRequestClient _client;
  List<RecruitmentRequestRecord> _items = const [];
  Map<String, dynamic> _capabilities = const {};
  String? _status;
  bool _loading = true;
  Object? _error;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _client = RecruitmentRequestClient(ref.read(hostProvider));
    _load();
  }

  Future<void> _load() async {
    final generation = ++_generation;
    final token = ref.read(sessionProvider);
    if (token == null) {
      setState(() {
        _loading = false;
        _error = const HostError(ApiFailure.unauthorized);
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result = await _client.list(token, widget.company.id, status: _status);
      if (!mounted || generation != _generation) return;
      setState(() {
        _items = result.items;
        _capabilities = result.capabilities;
      });
    } catch (error) {
      if (mounted && generation == _generation) setState(() => _error = error);
    } finally {
      if (mounted && generation == _generation) setState(() => _loading = false);
    }
  }

  Future<void> _create() async {
    final token = ref.read(sessionProvider);
    if (token == null) return;
    final result = await showDialog<bool>(
      context: context,
      builder: (_) => _RecruitmentRequestForm(company: widget.company),
    );
    if (result != true || !mounted) return;
    await _load();
  }

  Future<void> _open(RecruitmentRequestRecord request) async {
    final token = ref.read(sessionProvider);
    if (token == null) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => _RecruitmentRequestDetailPage(
          client: _client,
          token: token,
          company: widget.company,
          requestId: request.id,
        ),
      ),
    );
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(_recruitmentText(context, 'طلبات التوظيف', 'Recruitment requests', 'Demandes de recrutement')),
      actions: [
        IconButton(
          key: const ValueKey('recruitment-request-refresh'),
          tooltip: _recruitmentText(context, 'تحديث', 'Refresh', 'Actualiser'),
          onPressed: _loading ? null : _load,
          icon: const Icon(Icons.refresh),
        ),
        if (_capabilities['can_create'] == true)
          IconButton(
            key: const ValueKey('recruitment-request-create'),
            tooltip: _recruitmentText(context, 'طلب جديد', 'New request', 'Nouvelle demande'),
            onPressed: _loading ? null : _create,
            icon: const Icon(Icons.add),
          ),
      ],
    ),
    body: Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: DropdownButtonFormField<String?>(
            key: const ValueKey('recruitment-request-status-filter'),
            initialValue: _status,
            decoration: InputDecoration(
              labelText: _recruitmentText(context, 'الحالة', 'Status', 'Statut'),
            ),
            items: [
              DropdownMenuItem(value: null, child: Text(_recruitmentText(context, 'كل الحالات', 'All statuses', 'Tous les statuts'))),
              for (final status in const ['draft', 'pending_approval', 'approved', 'rejected', 'closed', 'cancelled'])
                DropdownMenuItem(value: status, child: Text(_statusLabel(context, status))),
            ],
            onChanged: (value) { setState(() => _status = value); _load(); },
          ),
        ),
        Expanded(child: _body(context)),
      ],
    ),
  );

  Widget _body(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return Center(child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(_recruitmentError(context, _error!), textAlign: TextAlign.center),
          const SizedBox(height: 12),
          OutlinedButton(onPressed: _load, child: Text(_recruitmentText(context, 'إعادة المحاولة', 'Retry', 'Réessayer'))),
        ]),
      ));
    }
    if (_items.isEmpty) {
      return Center(child: Text(_recruitmentText(context, 'لا توجد طلبات توظيف.', 'No recruitment requests.', 'Aucune demande de recrutement.')));
    }
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        for (final request in _items)
          Card(
            child: ListTile(
              key: ValueKey('recruitment-request-${request.id}'),
              title: Text('${request.requestedHeadcount} · ${_statusLabel(context, request.status)}'),
              subtitle: Text(request.reason, maxLines: 2, overflow: TextOverflow.ellipsis),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _open(request),
            ),
          ),
      ],
    );
  }
}

class _RecruitmentPlanLineChoice {
  const _RecruitmentPlanLineChoice({
    required this.plan,
    required this.line,
  });

  final StaffingPlan plan;
  final StaffingPlanLine line;

  String get key => plan.id + '/' + line.id;
}

class _RecruitmentRequestForm extends ConsumerStatefulWidget {
  const _RecruitmentRequestForm({required this.company});
  final Company company;

  @override
  ConsumerState<_RecruitmentRequestForm> createState() =>
      _RecruitmentRequestFormState();
}

class _RecruitmentRequestFormState extends ConsumerState<_RecruitmentRequestForm> {
  final _form = GlobalKey<FormState>();
  final _headcount = TextEditingController();
  final _reason = TextEditingController();
  final _amount = TextEditingController();
  final _headcountExceptionReason = TextEditingController();
  final _budgetExceptionReason = TextEditingController();
  String? _staffingPlanLineKey;
  String _currency = 'USD';
  bool _headcountExceptionRequested = false;
  bool _budgetExceptionRequested = false;
  List<_RecruitmentPlanLineChoice> _staffingPlanLines = const [];
  List<OrganizationUnit> _departments = const [];
  List<JobTitleRecord> _titles = const [];
  bool _loading = true;
  bool _saving = false;
  Object? _error;
  String? _allocationError;
  late final List<_BudgetAllocationRangeInput> _budgetRanges;

  _RecruitmentPlanLineChoice? get _selectedStaffingPlanLine {
    for (final choice in _staffingPlanLines) {
      if (choice.key == _staffingPlanLineKey) return choice;
    }
    return null;
  }

  String _staffingLineLabel(
    BuildContext context,
    _RecruitmentPlanLineChoice choice,
  ) {
    final language = Localizations.localeOf(context).languageCode;
    String? department;
    for (final unit in _departments) {
      if (unit.id == choice.line.departmentId) {
        department = unit.name(language);
        break;
      }
    }
    var title = _recruitmentText(
      context, 'دون مسمّى', 'No title', 'Sans intitulé',
    );
    if (choice.line.jobTitleId != null) {
      for (final item in _titles) {
        if (item.id == choice.line.jobTitleId) {
          title = item.name(language);
          break;
        }
      }
    }
    final parts = [
      choice.plan.periodStart + ' – ' + choice.plan.periodEnd,
      department,
      title,
    ].whereType<String>().where((value) => value.trim().isNotEmpty);
    return parts.join(' · ');
  }

  @override
  void initState() {
    super.initState();
    _budgetRanges = [_BudgetAllocationRangeInput(first: '1')];
    _loadReferences();
  }

  @override
  void dispose() {
    _headcount.dispose();
    _reason.dispose();
    _amount.dispose();
    _headcountExceptionReason.dispose();
    _budgetExceptionReason.dispose();
    for (final range in _budgetRanges) {
      range.dispose();
    }
    super.dispose();
  }

  Future<void> _loadReferences() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    final token = ref.read(sessionProvider);
    if (token == null) {
      setState(() {
        _loading = false;
        _error = const HostError(ApiFailure.unauthorized);
      });
      return;
    }
    try {
      final host = ref.read(hostProvider);
      final units = await host.organizationUnits(token, widget.company.id);
      final titles = await host.jobTitles(token, widget.company.id);
      final activeDepartments = units.items
          .where((unit) => unit.kind == 'department' && !unit.archived)
          .toList();
      final activeTitles = titles.items.where((title) => !title.archived).toList();
      final staffingClient = HostStaffingPlanClient(host);
      final choices = <_RecruitmentPlanLineChoice>[];
      var offset = 0;
      const pageSize = 200;
      while (offset <= 100000) {
        final planPage = await staffingClient.listPlans(
          token: token,
          companyId: widget.company.id,
          status: 'draft',
          limit: pageSize,
          offset: offset,
        );
        final plans = planPage.plans
            .where((plan) => plan.status == 'draft')
            .toList(growable: false);
        for (var index = 0; index < plans.length; index += 20) {
          final batch = plans.skip(index).take(20);
          final details = await Future.wait(batch.map((plan) =>
              staffingClient.getPlan(
                token: token,
                companyId: widget.company.id,
                planId: plan.id,
              )));
          for (final detail in details) {
            for (final line in detail.plan.lines) {
              final activeDepartment = activeDepartments.any(
                (unit) => unit.id == line.departmentId,
              );
              final activeTitle = line.jobTitleId == null ||
                  activeTitles.any((title) => title.id == line.jobTitleId);
              if (activeDepartment && activeTitle) {
                choices.add(
                  _RecruitmentPlanLineChoice(
                    plan: detail.plan,
                    line: line,
                  ),
                );
              }
            }
          }
        }
        if (planPage.plans.length < pageSize) break;
        offset += planPage.plans.length;
        if (planPage.plans.isEmpty) break;
      }
      if (!mounted) return;
      setState(() {
        _departments = activeDepartments;
        _titles = activeTitles;
        _staffingPlanLines = choices;
        _loading = false;
        _error = null;
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = error;
          _loading = false;
        });
      }
    }
  }

  List<Map<String, dynamic>>? _validatedBudgetAllocationRanges() {
    final total = _amount.text.trim();
    if (total.isEmpty) {
      setState(() => _allocationError = null);
      return const [];
    }
    final headcount = int.tryParse(_headcount.text.trim());
    final amountPattern = RegExp(r'^(?:0|[1-9][0-9]{0,15})(?:\.[0-9]{1,4})?$');
    if (headcount == null || headcount < 1 || !amountPattern.hasMatch(total)) {
      setState(() => _allocationError = _recruitmentText(context, 'أدخل العدد والمبلغ أولاً بصيغة صحيحة.', 'Enter a valid headcount and total budget first.', 'Saisissez d’abord un effectif et un budget valides.'));
      return null;
    }
    BigInt scaled(String value) {
      final parts = value.split('.');
      final fraction = parts.length == 1 ? '' : parts[1];
      final padded = fraction.padRight(4, '0');
      return BigInt.parse(parts[0]) * BigInt.from(10000) + BigInt.parse(padded.isEmpty ? '0' : padded);
    }
    final rows = <({int first, int last, String amount})>[];
    for (final range in _budgetRanges) {
      final first = int.tryParse(range.first.text.trim());
      final last = int.tryParse(range.last.text.trim());
      final amount = range.amountPerSeat.text.trim();
      if (first == null || last == null || first < 1 || last < first || last > headcount || !amountPattern.hasMatch(amount)) {
        setState(() => _allocationError = _recruitmentText(context, 'أكمل حدود كل نطاق ومبلغ المقعد بصيغة صحيحة.', 'Enter valid seat bounds and a per-seat amount for every range.', 'Saisissez des bornes et un montant par siège valides pour chaque plage.'));
        return null;
      }
      rows.add((first: first, last: last, amount: amount));
    }
    rows.sort((a, b) => a.first.compareTo(b.first));
    var next = 1;
    var allocated = BigInt.zero;
    for (final row in rows) {
      if (row.first != next) {
        setState(() => _allocationError = _recruitmentText(context, 'يجب أن تغطي النطاقات كل مقعد مرة واحدة دون فجوات أو تداخل.', 'Ranges must cover every seat exactly once, with no gaps or overlaps.', 'Les plages doivent couvrir chaque siège une seule fois, sans lacune ni chevauchement.'));
        return null;
      }
      next = row.last + 1;
      allocated += BigInt.from(row.last - row.first + 1) * scaled(row.amount);
    }
    if (next != headcount + 1) {
      setState(() => _allocationError = _recruitmentText(context, 'مدّ النطاقات لتغطية العدد المطلوب كاملاً.', 'Extend the ranges to cover the full requested headcount.', 'Étendez les plages afin de couvrir tout l’effectif demandé.'));
      return null;
    }
    if (allocated != scaled(total)) {
      setState(() => _allocationError = _recruitmentText(context, 'يجب أن يساوي مجموع تخصيص المقاعد المبلغ الإجمالي بدقة، دون تقريب.', 'Seat allocations must exactly equal the total budget, with no rounding.', 'La somme des allocations par siège doit égaler exactement le budget total, sans arrondi.'));
      return null;
    }
    setState(() => _allocationError = null);
    return [for (final row in rows) {'first_seat_ordinal': row.first, 'last_seat_ordinal': row.last, 'amount_per_seat': row.amount}];
  }

  void _addBudgetRange() {
    final previousEnd = int.tryParse(_budgetRanges.last.last.text.trim());
    _budgetRanges.add(_BudgetAllocationRangeInput(first: previousEnd == null ? '' : '${previousEnd + 1}', last: _headcount.text.trim()));
    setState(() => _allocationError = null);
  }

  void _removeBudgetRange(int index) {
    if (_budgetRanges.length <= 1) return;
    _budgetRanges.removeAt(index).dispose();
    setState(() => _allocationError = null);
  }

  Widget _budgetAllocationEditor() {
    if (_amount.text.trim().isEmpty) return const SizedBox.shrink();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SizedBox(height: 12),
      Text(_recruitmentText(context, 'توزيع المبلغ على المقاعد — أدخل مبلغ كل مقعد صراحةً؛ يجب أن يساوي المجموع الإجمالي.', 'Seat budget ranges — enter each per-seat amount explicitly; the exact sum must match the total.', 'Répartition par siège — saisissez explicitement chaque montant; la somme exacte doit égaler le total.')),
      for (var index = 0; index < _budgetRanges.length; index++)
        Padding(padding: const EdgeInsets.only(top: 8), child: Row(children: [
          Expanded(child: TextFormField(key: ValueKey('recruitment-budget-range-first-$index'), controller: _budgetRanges[index].first, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: _recruitmentText(context, 'من المقعد', 'First seat', 'Premier siège')), onChanged: (_) => setState(() => _allocationError = null))),
          const SizedBox(width: 8),
          Expanded(child: TextFormField(key: ValueKey('recruitment-budget-range-last-$index'), controller: _budgetRanges[index].last, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: _recruitmentText(context, 'إلى المقعد', 'Last seat', 'Dernier siège')), onChanged: (_) => setState(() => _allocationError = null))),
          const SizedBox(width: 8),
          Expanded(flex: 2, child: TextFormField(key: ValueKey('recruitment-budget-range-amount-$index'), controller: _budgetRanges[index].amountPerSeat, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(labelText: _recruitmentText(context, 'مبلغ المقعد', 'Per-seat amount', 'Montant par siège')), onChanged: (_) => setState(() => _allocationError = null))),
          if (_budgetRanges.length > 1) IconButton(tooltip: _recruitmentText(context, 'حذف النطاق', 'Remove range', 'Supprimer la plage'), onPressed: _saving ? null : () => _removeBudgetRange(index), icon: const Icon(Icons.remove_circle_outline)),
        ])),
      Align(alignment: AlignmentDirectional.centerStart, child: TextButton.icon(key: const ValueKey('recruitment-budget-range-add'), onPressed: _saving ? null : _addBudgetRange, icon: const Icon(Icons.add), label: Text(_recruitmentText(context, 'إضافة نطاق مقاعد', 'Add seat range', 'Ajouter une plage de sièges')))),
      if (_allocationError != null) Text(_allocationError!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
    ]);
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final token = ref.read(sessionProvider);
    final selectedLine = _selectedStaffingPlanLine;
    if (token == null || selectedLine == null) return;
    final allocationRanges = _validatedBudgetAllocationRanges();
    if (allocationRanges == null) return;
    setState(() => _saving = true);
    try {
      await RecruitmentRequestClient(ref.read(hostProvider)).create(
        token,
        widget.company.id,
        newOperationId(),
        staffingPlanLineId: selectedLine.line.id,
        departmentId: selectedLine.line.departmentId,
        jobTitleId: selectedLine.line.jobTitleId,
        requestedHeadcount: int.parse(_headcount.text.trim()),
        reason: _reason.text.trim(),
        budgetAmount: _amount.text.trim().isEmpty ? null : _amount.text.trim(),
        budgetCurrency: _amount.text.trim().isEmpty ? null : _currency,
        budgetAllocationRanges: allocationRanges,
        headcountExceptionRequested: _headcountExceptionRequested,
        headcountExceptionReason: _headcountExceptionRequested
            ? _headcountExceptionReason.text.trim()
            : null,
        budgetExceptionRequested: _budgetExceptionRequested,
        budgetExceptionReason: _budgetExceptionRequested
            ? _budgetExceptionReason.text.trim()
            : null,
      );
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (mounted) setState(() { _error = error; _saving = false; });
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(_recruitmentText(context, 'إنشاء طلب توظيف', 'Create recruitment request', 'Créer une demande de recrutement')),
    content: SizedBox(
      width: 520,
      child: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null && _departments.isEmpty
              ? Column(mainAxisSize: MainAxisSize.min, children: [
                  Text(_recruitmentError(context, _error!), textAlign: TextAlign.center),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: _loadReferences,
                    icon: const Icon(Icons.refresh),
                    label: Text(_recruitmentText(context, 'إعادة المحاولة', 'Retry', 'Réessayer')),
                  ),
                ])
              : Form(
                  key: _form,
                  child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
                    if (_error != null)
                      MaterialBanner(
                        content: Text(_recruitmentError(context, _error!)),
                        actions: [
                          TextButton(
                            onPressed: _saving ? null : _loadReferences,
                            child: Text(_recruitmentText(context, 'إعادة المحاولة', 'Retry', 'Réessayer')),
                          ),
                        ],
                      ),
                    DropdownButtonFormField<String>(
                      key: const ValueKey('recruitment-request-staffing-plan-line'),
                      initialValue: _staffingPlanLineKey,
                      decoration: InputDecoration(
                        labelText: _recruitmentText(
                          context,
                          'سطر خطة التوظيف *',
                          'Staffing plan line *',
                          'Ligne du plan de recrutement *',
                        ),
                      ),
                      items: [
                        for (final choice in _staffingPlanLines)
                          DropdownMenuItem(
                            value: choice.key,
                            child: Text(_staffingLineLabel(context, choice)),
                          ),
                      ],
                      onChanged: _saving
                          ? null
                          : (value) => setState(() => _staffingPlanLineKey = value),
                      validator: (value) => value == null
                          ? _recruitmentText(
                              context,
                              'اختر سطراً متاحاً من خطة التوظيف.',
                              'Select an available staffing plan line.',
                              'Sélectionnez une ligne disponible du plan.',
                            )
                          : null,
                    ),
                    if (_staffingPlanLines.isEmpty && !_loading)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          _recruitmentText(
                            context,
                            'لا توجد أسطر خطة متاحة ضمن نطاقك.',
                            'No staffing plan lines are available in your scope.',
                            'Aucune ligne de plan n’est disponible dans votre périmètre.',
                          ),
                        ),
                      ),
                    const SizedBox(height: 10),
                    TextFormField(
                      key: const ValueKey('recruitment-request-headcount'),
                      controller: _headcount,
                      keyboardType: TextInputType.number,
                      onChanged: (value) {
                        setState(() => _allocationError = null);
                        if (_budgetRanges.length == 1) _budgetRanges.first.last.text = value.trim();
                      },
                      decoration: InputDecoration(labelText: _recruitmentText(context, 'العدد المطلوب *', 'Requested headcount *', 'Effectif demandé *')),
                      validator: (value) {
                        final count = int.tryParse(value?.trim() ?? '');
                        return count == null || count < 1
                            ? _recruitmentText(context, 'أدخل عدداً صحيحاً موجباً.', 'Enter a positive whole number.', 'Saisissez un nombre entier positif.')
                            : null;
                      },
                    ),
                    const SizedBox(height: 10),
                    TextFormField(
                      key: const ValueKey('recruitment-request-reason'),
                      controller: _reason,
                      maxLength: 2000,
                      maxLines: 3,
                      decoration: InputDecoration(labelText: _recruitmentText(context, 'السبب *', 'Reason *', 'Motif *')),
                      validator: (value) => value == null || value.trim().isEmpty
                          ? _recruitmentText(context, 'السبب مطلوب.', 'A reason is required.', 'Un motif est obligatoire.')
                          : null,
                    ),
                    const SizedBox(height: 10),
                    Row(children: [
                      Expanded(child: TextFormField(
                        key: const ValueKey('recruitment-request-budget'),
                        controller: _amount,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: InputDecoration(labelText: _recruitmentText(context, 'المبلغ (اختياري)', 'Amount (optional)', 'Montant (facultatif)')),
                        validator: (value) {
                          final amount = value?.trim() ?? '';
                          if (amount.isEmpty) {
                            return _budgetExceptionRequested
                                ? _recruitmentText(
                                    context,
                                    'أدخل مبلغ الطلب عند طلب استثناء الميزانية.',
                                    'Enter the request amount when asking for a budget exception.',
                                    'Saisissez le montant demandé pour solliciter une exception de budget.',
                                  )
                                : null;
                          }
                          return RegExp(r'^(?:0|[1-9][0-9]{0,15})(?:\.[0-9]{1,4})?$').hasMatch(amount)
                              ? null
                              : _recruitmentText(context, 'أدخل مبلغاً من 16 رقماً صحيحاً و4 منازل عشرية كحد أقصى.', 'Use up to 16 integer and 4 decimal digits.', 'Utilisez au plus 16 chiffres entiers et 4 décimales.');
                        },
                        onChanged: (value) {
                          setState(() => _allocationError = null);
                          if (value.trim().isNotEmpty && _budgetRanges.length == 1 && _budgetRanges.first.last.text.isEmpty) _budgetRanges.first.last.text = _headcount.text.trim();
                        },
                      )),
                      const SizedBox(width: 10),
                      SizedBox(width: 100, child: DropdownButtonFormField<String>(
                        key: const ValueKey('recruitment-request-currency'),
                        initialValue: _currency,
                        decoration: InputDecoration(labelText: _recruitmentText(context, 'العملة', 'Currency', 'Devise')),
                        items: const [DropdownMenuItem(value: 'USD', child: Text('USD')), DropdownMenuItem(value: 'LBP', child: Text('LBP'))],
                        onChanged: _saving ? null : (value) { if (value != null) setState(() => _currency = value); },
                      )),
                    ]),
                    _budgetAllocationEditor(),
                    CheckboxListTile(
                      key: const ValueKey('recruitment-request-headcount-exception'),
                      contentPadding: EdgeInsets.zero,
                      value: _headcountExceptionRequested,
                      onChanged: _saving
                          ? null
                          : (value) => setState(
                              () => _headcountExceptionRequested = value == true,
                            ),
                      title: Text(_recruitmentText(
                        context,
                        'طلب استثناء للعدد',
                        'Request a headcount exception',
                        'Demander une exception d’effectif',
                      )),
                    ),
                    if (_headcountExceptionRequested)
                      TextFormField(
                        key: const ValueKey('recruitment-request-headcount-exception-reason'),
                        controller: _headcountExceptionReason,
                        maxLength: 1000,
                        maxLines: 2,
                        decoration: InputDecoration(
                          labelText: _recruitmentText(
                            context,
                            'سبب استثناء العدد *',
                            'Headcount exception reason *',
                            'Motif de l’exception d’effectif *',
                          ),
                        ),
                        validator: (value) =>
                            !_headcountExceptionRequested ||
                                (value != null && value.trim().isNotEmpty)
                            ? null
                            : _recruitmentText(
                                context,
                                'أدخل سبب استثناء العدد.',
                                'Enter a headcount exception reason.',
                                'Saisissez le motif de l’exception d’effectif.',
                              ),
                      ),
                    CheckboxListTile(
                      key: const ValueKey('recruitment-request-budget-exception'),
                      contentPadding: EdgeInsets.zero,
                      value: _budgetExceptionRequested,
                      onChanged: _saving
                          ? null
                          : (value) => setState(
                              () => _budgetExceptionRequested = value == true,
                            ),
                      title: Text(_recruitmentText(
                        context,
                        'طلب استثناء للميزانية',
                        'Request a budget exception',
                        'Demander une exception de budget',
                      )),
                    ),
                    if (_budgetExceptionRequested)
                      TextFormField(
                        key: const ValueKey('recruitment-request-budget-exception-reason'),
                        controller: _budgetExceptionReason,
                        maxLength: 1000,
                        maxLines: 2,
                        decoration: InputDecoration(
                          labelText: _recruitmentText(
                            context,
                            'سبب استثناء الميزانية *',
                            'Budget exception reason *',
                            'Motif de l’exception de budget *',
                          ),
                        ),
                        validator: (value) =>
                            !_budgetExceptionRequested ||
                                (value != null && value.trim().isNotEmpty)
                            ? null
                            : _recruitmentText(
                                context,
                                'أدخل سبب استثناء الميزانية.',
                                'Enter a budget exception reason.',
                                'Saisissez le motif de l’exception de budget.',
                              ),
                      ),
                    if (_budgetExceptionRequested &&
                        _amount.text.trim().isEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          _recruitmentText(
                            context,
                            'أدخل مبلغ الطلب عند طلب استثناء الميزانية.',
                            'Enter the request amount when asking for a budget exception.',
                            'Saisissez le montant demandé pour solliciter une exception de budget.',
                          ),
                        ),
                      ),
                    if (_error != null) Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(_recruitmentError(context, _error!), style: TextStyle(color: Theme.of(context).colorScheme.error)),
                    ),
                  ])),
                ),
    ),
    actions: [
      TextButton(onPressed: _saving ? null : () => Navigator.pop(context), child: Text(_recruitmentText(context, 'إلغاء', 'Cancel', 'Annuler'))),
      if (!_loading && _staffingPlanLines.isNotEmpty)
        FilledButton(
          key: const ValueKey('recruitment-request-save'),
          onPressed: _saving ? null : _save,
          child: _saving ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : Text(_recruitmentText(context, 'حفظ مسودة', 'Save draft', 'Enregistrer le brouillon')),
        ),
    ],
  );
}

class _BudgetAllocationRangeInput {
  _BudgetAllocationRangeInput({String first = '', String last = ''})
      : first = TextEditingController(text: first),
        last = TextEditingController(text: last),
        amountPerSeat = TextEditingController();

  final TextEditingController first;
  final TextEditingController last;
  final TextEditingController amountPerSeat;

  void dispose() {
    first.dispose();
    last.dispose();
    amountPerSeat.dispose();
  }
}

class _RecruitmentRequestDetailPage extends StatefulWidget {
  const _RecruitmentRequestDetailPage({
    required this.client,
    required this.token,
    required this.company,
    required this.requestId,
  });
  final RecruitmentRequestClient client;
  final String token;
  final Company company;
  final String requestId;

  @override
  State<_RecruitmentRequestDetailPage> createState() => _RecruitmentRequestDetailPageState();
}

class _RecruitmentRequestDetailPageState extends State<_RecruitmentRequestDetailPage> {
  RecruitmentRequestDetail? _detail;
  Object? _error;
  Object? _mutationError;
  String? _mutationErrorAction;
  bool _loading = true;
  bool _mutating = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _runMutation(
    Future<RecruitmentRequestDetail> Function(RecruitmentRequestRecord) mutation, {
    String? requestAction,
  }) async {
    final current = _detail;
    if (current == null || _mutating) return;
    setState(() {
      _mutating = true;
      _error = null;
      _mutationError = null;
      _mutationErrorAction = null;
    });
    try {
      final updated = await mutation(current.request);
      if (mounted) {
        setState(() {
          _detail = updated;
          _mutating = false;
          _mutationError = null;
          _mutationErrorAction = null;
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _mutationError = error;
          _mutationErrorAction = requestAction;
          _mutating = false;
        });
      }
    }
  }

  Future<void> _submit() async {
    final current = _detail;
    if (current == null || current.capabilities['can_submit'] != true) return;
    await _runMutation((request) => widget.client.submit(widget.token, widget.company.id, request));
  }

  Future<void> _editDraft() async {
    final current = _detail;
    if (current == null ||
        current.request.status != 'draft' ||
        current.capabilities['can_edit_draft'] != true ||
        _mutating) {
      return;
    }
    final values = await showDialog<_RecruitmentDraftValues>(
      context: context,
      builder: (_) => _RecruitmentRequestDraftEditForm(
        company: widget.company,
        request: current.request,
      ),
    );
    if (values == null || !mounted) return;
    // The dialog may have been open while the request was refreshed or changed.
    // Do not apply stale form values to a newer draft version.
    final latest = _detail;
    if (latest == null ||
        latest.request.status != 'draft' ||
        latest.request.version != current.request.version ||
        latest.capabilities['can_edit_draft'] != true) {
      setState(() {
        _mutationError = const HostError(ApiFailure.conflict);
        _mutationErrorAction = null;
      });
      return;
    }
    await _runMutation(
      (request) => widget.client.updateDraft(
        widget.token,
        widget.company.id,
        request,
        capabilities: latest.capabilities,
        requestedHeadcount: values.requestedHeadcount,
        reason: values.reason,
        jobTitleId: values.jobTitleId,
        budgetAmount: values.budgetAmount,
        budgetCurrency: values.budgetCurrency,
        budgetAllocationRanges: values.budgetAllocationRanges,
        headcountExceptionRequested: values.headcountExceptionRequested,
        headcountExceptionReason: values.headcountExceptionReason,
        budgetExceptionRequested: values.budgetExceptionRequested,
        budgetExceptionReason: values.budgetExceptionReason,
      ),
    );
  }

  Future<void> _decision(String decision) async {
    final current = _detail;
    if (current == null || current.capabilities['can_decide'] != true) return;
    final result = await showDialog<({String reason, bool headcount, bool budget})>(
      context: context,
      builder: (_) => _RequestDecisionDialog(
        request: current.request,
        capabilities: current.capabilities,
        decision: decision,
      ),
    );
    if (result == null || !mounted) return;
    await _runMutation((request) => widget.client.decide(
      widget.token,
      widget.company.id,
      request,
      decision: decision,
      reason: result.reason,
      approveHeadcountException: result.headcount,
      approveBudgetException: result.budget,
    ));
  }

  Future<void> _closeOrCancel(String action) async {
    final current = _detail;
    final capability = action == 'close' ? 'can_close' : 'can_cancel';
    if (current == null || current.capabilities[capability] != true) return;
    final reason = await showDialog<String>(
      context: context,
      builder: (_) => _RequestReasonDialog(action: action),
    );
    if (reason == null || !mounted) return;
    await _runMutation(
      (request) => widget.client.closeOrCancel(
        widget.token,
        widget.company.id,
        request,
        action: action,
        reason: reason,
      ),
      requestAction: action,
    );
  }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    try {
      final detail = await widget.client.detail(widget.token, widget.company.id, widget.requestId);
      if (mounted) {
        setState(() {
          _detail = detail;
          _loading = false;
          _mutationError = null;
          _mutationErrorAction = null;
        });
      }
    } catch (error) {
      if (mounted) setState(() { _error = error; _loading = false; });
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(_recruitmentText(context, 'تفاصيل طلب التوظيف', 'Recruitment request', 'Demande de recrutement')),
      actions: [IconButton(onPressed: _loading || _mutating ? null : _load, icon: const Icon(Icons.refresh), tooltip: _recruitmentText(context, 'تحديث', 'Refresh', 'Actualiser'))],
    ),
    body: _loading
        ? const Center(child: CircularProgressIndicator())
        : _error != null
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(_recruitmentError(context, _error!), textAlign: TextAlign.center),
                      const SizedBox(height: 12),
                      OutlinedButton.icon(
                        key: const ValueKey('recruitment-request-detail-retry'),
                        onPressed: _loading ? null : _load,
                        icon: const Icon(Icons.refresh),
                        label: Text(_recruitmentText(context, 'إعادة المحاولة', 'Retry', 'Réessayer')),
                      ),
                    ],
                  ),
                ),
              )
            : _detail == null
                ? const SizedBox.shrink()
                : _content(context, _detail!),
  );

  Widget _staffingPlanLineDetails(
    BuildContext context,
    RecruitmentRequestRecord request,
  ) {
    final line = request.staffingPlanLine;
    final lineId = request.staffingPlanLineId;
    final periodStart = line?['period_start'] as String?;
    final periodEnd = line?['period_end'] as String?;
    final departmentName = line?['department_name'] as String?;
    final jobTitleName = line?['job_title_name'] as String?;
    final summary = [
      if (periodStart != null && periodEnd != null)
        '$periodStart – $periodEnd',
      departmentName,
      jobTitleName,
    ].whereType<String>().where((value) => value.trim().isNotEmpty).join(' · ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          _recruitmentText(
            context, 'سطر خطة التوظيف', 'Staffing plan line',
            'Ligne du plan d’effectifs',
          ),
          style: Theme.of(context).textTheme.titleSmall,
        ),
        if (summary.isNotEmpty) Text(summary),
        if (lineId != null)
          Text(lineId, key: const ValueKey('recruitment-staffing-plan-line-id'),
              textDirection: TextDirection.ltr),
      ],
    );
  }

  Widget _budgetAllocationDetails(
    BuildContext context,
    RecruitmentRequestRecord request,
  ) {
    final rawRanges = request.json['budget_allocation_ranges'];
    if (rawRanges is! List || rawRanges.isEmpty) return const SizedBox.shrink();
    final currency = request.budgetCurrency ?? '';
    return Card(
      key: const ValueKey('recruitment-budget-allocation-ranges'),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _recruitmentText(
                context, 'توزيع الميزانية حسب المقاعد',
                'Budget allocation by seat', 'Répartition budgétaire par place',
              ),
              style: Theme.of(context).textTheme.titleSmall,
            ),
            for (final raw in rawRanges)
              if (raw is Map)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    _recruitmentText(context, 'المقاعد', 'Seats', 'Places') + ' ' +
                    (raw['first_seat_ordinal'] ?? '—').toString() + '–' +
                    (raw['last_seat_ordinal'] ?? '—').toString() + ': ' +
                    (raw['amount_per_seat'] ?? '—').toString() +
                    (currency.isEmpty ? '' : ' ' + currency),
                    textDirection: TextDirection.ltr,
                  ),
                ),
          ],
        ),
      ),
    );
  }
  Widget _headcountReservationDetails(
    BuildContext context,
    Map<String, dynamic> reservation,
    String? requestCurrency,
  ) {
    final reservationId = reservation['reservation_id'] as String? ?? '';
    final planLineId = reservation['staffing_plan_line_id'] as String? ?? '';
    final approved = reservation['approved_headcount'];
    final released = reservation['released_unfilled_headcount'];
    final approvedBudget = reservation['approved_budget_amount'];
    final releasedBudget = reservation['released_unfilled_budget_amount'];
    final currency = reservation['budget_currency'] as String? ?? requestCurrency;
    return Card(
      key: const ValueKey('recruitment-headcount-reservation'),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _recruitmentText(
                context, 'إيصال حجز العدد', 'Headcount reservation receipt',
                'Reçu de réservation d’effectif',
              ),
              style: Theme.of(context).textTheme.titleSmall,
            ),
            if (reservationId.isNotEmpty)
              Text('Reservation: $reservationId',
                  textDirection: TextDirection.ltr),
            if (planLineId.isNotEmpty)
              Text(
                '${_recruitmentText(context, 'سطر الخطة', 'Plan line', 'Ligne du plan')}: $planLineId',
                textDirection: TextDirection.ltr,
              ),
            if (approved != null)
              Text('${_recruitmentText(context, 'العدد المعتمد', 'Approved headcount', 'Effectif approuvé')}: $approved'),
            if (released != null)
              Text('${_recruitmentText(context, 'المحرر غير المشغول', 'Released unfilled', 'Libéré non pourvu')}: $released'),
            if (approvedBudget != null)
              Text(
                '${_recruitmentText(context, 'الميزانية المعتمدة', 'Approved budget', 'Budget approuvé')}: $approvedBudget${currency == null ? '' : ' $currency'}',
                textDirection: TextDirection.ltr,
              ),
            if (releasedBudget != null)
              Text(
                '${_recruitmentText(context, 'الميزانية المحررة غير المشغولة', 'Released unfilled budget', 'Budget libéré non pourvu')}: $releasedBudget${currency == null ? '' : ' $currency'}',
                textDirection: TextDirection.ltr,
              ),
          ],
        ),
      ),
    );
  }

  Widget _content(BuildContext context, RecruitmentRequestDetail detail) {
    final request = detail.request;
    final nextApprovalIndex = request.status == 'pending_approval'
        ? detail.approvalSteps.indexWhere((step) => step['decision'] == null)
        : -1;
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        if (_mutationError != null)
          MaterialBanner(
            content: Text(_recruitmentActionError(
              context,
              _mutationError!,
              action: _mutationErrorAction,
            )),
            actions: [
              TextButton(
                onPressed: _load,
                child: Text(_recruitmentText(
                  context,
                  'تحديث التفاصيل',
                  'Refresh details',
                  'Actualiser les détails',
                )),
              ),
              TextButton(
                onPressed: () => setState(() {
                  _mutationError = null;
                  _mutationErrorAction = null;
                }),
                child: Text(_recruitmentText(
                  context, 'إخفاء', 'Dismiss', 'Fermer',
                )),
              ),
            ],
          ),
        if (request.status == 'approved' &&
            detail.capabilities['can_cancel'] == true &&
            detail.capabilities['close_blocked_by_open_assignment'] == true &&
            detail.capabilities['can_close'] != true)
          Card(
            key: const ValueKey('recruitment-request-close-blocked'),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.info_outline),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(_recruitmentCloseBlockedNotice(context)),
                  ),
                ],
              ),
            ),
          ),
        Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(_statusLabel(context, request.status), style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          _staffingPlanLineDetails(context, request),
          if (detail.headcountReservation != null)
            _headcountReservationDetails(
              context, detail.headcountReservation!, request.budgetCurrency,
            ),
          _budgetAllocationDetails(context, request),
          if (request.headcountExceptionRequested)
            Text('${_recruitmentText(context, 'استثناء العدد مطلوب', 'Headcount exception requested', 'Dérogation d’effectif demandée')}: ${request.headcountExceptionReason ?? ''}'),
          if (request.budgetExceptionRequested)
            Text('${_recruitmentText(context, 'استثناء الميزانية مطلوب', 'Budget exception requested', 'Dérogation budgétaire demandée')}: ${request.budgetExceptionReason ?? ''}'),
          Text('${_recruitmentText(context, 'العدد المطلوب', 'Requested headcount', 'Effectif demandé')}: ${request.requestedHeadcount}'),
          Text('${_recruitmentText(context, 'القسم', 'Department', 'Département')}: ${request.departmentId}', textDirection: TextDirection.ltr),
          if (request.jobTitleId != null) Text('${_recruitmentText(context, 'المسمّى الوظيفي', 'Job title', 'Intitulé de poste')}: ${request.jobTitleId}', textDirection: TextDirection.ltr),
          Text(request.reason),
          if (request.budgetAmount != null && request.budgetCurrency != null)
            Text('${request.budgetAmount} ${request.budgetCurrency}', textDirection: TextDirection.ltr),
          Text('${_recruitmentText(context, 'الإصدار', 'Version', 'Version')}: ${request.version}'),
          if (request.status == 'approved' && detail.headcountReservation != null) ...[
            const SizedBox(height: 12),
            Text(
              _recruitmentText(context, 'إجراءات التوظيف الداخلية', 'Internal recruiting actions', 'Actions de recrutement internes'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  key: const ValueKey('recruitment-request-invitations-entry'),
                  icon: const Icon(Icons.mail_outline),
                  onPressed: _mutating ? null : () => Navigator.of(context).push<void>(
                    MaterialPageRoute<void>(
                      builder: (_) => RecruitmentCandidateInvitationsPage(
                        company: widget.company,
                        requestDetail: detail,
                      ),
                    ),
                  ),
                  label: Text(_recruitmentText(context, 'دعوات المرشحين', 'Candidate invitations', 'Invitations des candidats')),
                ),
                OutlinedButton.icon(
                  key: const ValueKey('recruitment-request-offers-entry'),
                  icon: const Icon(Icons.assignment_turned_in_outlined),
                  onPressed: _mutating ? null : () => Navigator.of(context).push<void>(
                    MaterialPageRoute<void>(
                      builder: (_) => RecruitmentOffersPage(
                        company: widget.company,
                        requestId: request.id,
                        parentRequestStatus: request.status,
                      ),
                    ),
                  ),
                  label: Text(_recruitmentText(context, 'العروض الداخلية', 'Internal offers', 'Offres internes')),
                ),
              ],
            ),
          ],
        ]))),
        const SizedBox(height: 8),
        Text(_recruitmentText(context, 'مسار الموافقات', 'Approval workflow', 'Circuit d’approbation'), style: Theme.of(context).textTheme.titleMedium),
        if (detail.approvalSteps.isEmpty) Text(_recruitmentText(context, 'لا توجد خطوات موافقة بعد.', 'No approval steps yet.', 'Aucune étape d’approbation pour le moment.')),
        for (var index = 0; index < detail.approvalSteps.length; index++)
          Builder(builder: (context) {
            final step = detail.approvalSteps[index];
            final decision = step['decision'] as String?;
            final progress = decision != null
                ? 'completed'
                : request.status != 'pending_approval'
                    ? 'not_reached'
                    : index == nextApprovalIndex
                        ? 'current'
                        : 'upcoming';
            return Card(
              key: ValueKey('recruitment-approval-step-${step['step_number'] ?? index + 1}'),
              child: ListTile(
                leading: CircleAvatar(child: Text('${step['step_number'] ?? index + 1}')),
                title: Text(_approvalStageLabel(context, step['stage_key'])),
                subtitle: Text([
                  _approvalProgressLabel(context, progress),
                  if (decision != null) _approvalDecisionLabel(context, decision),
                  if (step['reason'] is String) step['reason'],
                  if (step['decided_at'] is String) step['decided_at'],
                ].join(' · ')),
              ),
            );
          }),
        const SizedBox(height: 8),
        Text(_recruitmentText(context, 'سجل التدقيق', 'Audit history', 'Historique d’audit'), style: Theme.of(context).textTheme.titleMedium),
        if (detail.events.isEmpty) Text(_recruitmentText(context, 'لا توجد أحداث مسجلة.', 'No events recorded.', 'Aucun événement enregistré.')),
        for (final event in detail.events)
          Card(child: ListTile(
            title: Text('${event['event_type'] ?? ''} · ${event['from_status'] ?? '—'} → ${event['to_status'] ?? ''}'),
            subtitle: Text('${event['occurred_at'] ?? ''} · v${event['version'] ?? ''}'),
          )),
        if ((request.status == 'draft' &&
                detail.capabilities['can_edit_draft'] == true) ||
            detail.capabilities['can_submit'] == true ||
            detail.capabilities['can_decide'] == true ||
            detail.capabilities['can_close'] == true ||
            detail.capabilities['can_cancel'] == true)
          Padding(
            padding: const EdgeInsets.only(top: 16),
            child: Wrap(spacing: 8, runSpacing: 8, children: [
              if (request.status == 'draft' &&
                  detail.capabilities['can_edit_draft'] == true)
                OutlinedButton(
                  key: const ValueKey('recruitment-request-edit-draft'),
                  onPressed: _mutating ? null : _editDraft,
                  child: Text(_recruitmentText(context, 'تعديل المسودة', 'Edit draft', 'Modifier le brouillon')),
                ),
              if (detail.capabilities['can_submit'] == true)
                FilledButton(
                  key: const ValueKey('recruitment-request-submit'),
                  onPressed: _mutating ? null : _submit,
                  child: Text(_recruitmentText(context, 'إرسال للموافقة', 'Submit for approval', 'Soumettre pour approbation')),
                ),
              if (detail.capabilities['can_decide'] == true)
                FilledButton(
                  key: const ValueKey('recruitment-request-approve'),
                  onPressed: _mutating ? null : () => _decision('approve'),
                  child: Text(_recruitmentText(context, 'موافقة', 'Approve', 'Approuver')),
                ),
              if (detail.capabilities['can_decide'] == true)
                OutlinedButton(
                  key: const ValueKey('recruitment-request-reject'),
                  onPressed: _mutating ? null : () => _decision('reject'),
                  child: Text(_recruitmentText(context, 'رفض', 'Reject', 'Rejeter')),
                ),
              if (detail.capabilities['can_close'] == true)
                OutlinedButton(
                  key: const ValueKey('recruitment-request-close'),
                  onPressed: _mutating ? null : () => _closeOrCancel('close'),
                  child: Text(_recruitmentText(context, 'إغلاق', 'Close', 'Clôturer')),
                ),
              if (detail.capabilities['can_cancel'] == true)
                OutlinedButton(
                  key: const ValueKey('recruitment-request-cancel'),
                  onPressed: _mutating ? null : () => _closeOrCancel('cancel'),
                  child: Text(_recruitmentText(context, 'إلغاء الطلب', 'Cancel request', 'Annuler la demande')),
                ),
            ]),
          ),
        if (detail.capabilities.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 16),
            child: Text(
              _recruitmentText(context, 'لا تتوفر صلاحيات الإجراءات في استجابة الخادم؛ الطلب للعرض فقط.', 'Action permissions are not present in the server response; this request is read-only.', 'Les autorisations d’action ne figurent pas dans la réponse du serveur ; cette demande est en lecture seule.'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
      ],
    );
  }
}

class _RecruitmentDraftValues {
  const _RecruitmentDraftValues({
    required this.requestedHeadcount,
    required this.reason,
    required this.jobTitleId,
    required this.budgetAmount,
    required this.budgetCurrency,
    required this.budgetAllocationRanges,
    required this.headcountExceptionRequested,
    required this.headcountExceptionReason,
    required this.budgetExceptionRequested,
    required this.budgetExceptionReason,
  });

  final int requestedHeadcount;
  final String reason;
  final String? jobTitleId;
  final String? budgetAmount;
  final String? budgetCurrency;
  final List<Map<String, dynamic>> budgetAllocationRanges;
  final bool headcountExceptionRequested;
  final String? headcountExceptionReason;
  final bool budgetExceptionRequested;
  final String? budgetExceptionReason;
}

class _RecruitmentRequestDraftEditForm extends ConsumerStatefulWidget {
  const _RecruitmentRequestDraftEditForm({
    required this.company,
    required this.request,
  });

  final Company company;
  final RecruitmentRequestRecord request;

  @override
  ConsumerState<_RecruitmentRequestDraftEditForm> createState() =>
      _RecruitmentRequestDraftEditFormState();
}

class _RecruitmentRequestDraftEditFormState
    extends ConsumerState<_RecruitmentRequestDraftEditForm> {
  final _form = GlobalKey<FormState>();
  late final TextEditingController _headcount;
  late final TextEditingController _reason;
  late final TextEditingController _amount;
  late final TextEditingController _headcountExceptionReason;
  late final TextEditingController _budgetExceptionReason;
  late final List<_BudgetAllocationRangeInput> _ranges;
  List<JobTitleRecord> _titles = const [];
  String? _jobTitleId;
  String _currency = 'USD';
  bool _headcountExceptionRequested = false;
  bool _budgetExceptionRequested = false;
  bool _saving = false;
  bool _loadingTitles = true;
  String? _allocationError;
  Object? _titleLoadError;

  @override
  void initState() {
    super.initState();
    final request = widget.request;
    _headcount = TextEditingController(text: '${request.requestedHeadcount}');
    _reason = TextEditingController(text: request.reason);
    _amount = TextEditingController(text: request.budgetAmount ?? '');
    _headcountExceptionRequested = request.headcountExceptionRequested;
    _budgetExceptionRequested = request.budgetExceptionRequested;
    _headcountExceptionReason = TextEditingController(
      text: request.headcountExceptionReason ?? '',
    );
    _budgetExceptionReason = TextEditingController(
      text: request.budgetExceptionReason ?? '',
    );
    _jobTitleId = request.jobTitleId;
    _currency = request.budgetCurrency ?? 'USD';
    final rawRanges = request.json['budget_allocation_ranges'];
    _ranges = [
      if (rawRanges is List)
        for (final row in rawRanges)
          if (row is Map)
            _BudgetAllocationRangeInput(
              first: '${row['first_seat_ordinal'] ?? ''}',
              last: '${row['last_seat_ordinal'] ?? ''}',
            )..amountPerSeat.text = '${row['amount_per_seat'] ?? ''}',
    ];
    if (_ranges.isEmpty && request.budgetAmount != null) {
      _ranges.add(_BudgetAllocationRangeInput(
        first: '1',
        last: '${request.requestedHeadcount}',
      ));
    }
    _loadTitles();
  }

  @override
  void dispose() {
    _headcount.dispose();
    _reason.dispose();
    _amount.dispose();
    _headcountExceptionReason.dispose();
    _budgetExceptionReason.dispose();
    for (final range in _ranges) {
      range.dispose();
    }
    super.dispose();
  }

  Future<void> _loadTitles() async {
    final token = ref.read(sessionProvider);
    if (token == null) {
      if (mounted) setState(() => _loadingTitles = false);
      return;
    }
    try {
      final result = await ref.read(hostProvider).jobTitles(
        token,
        widget.company.id,
      );
      if (mounted) {
        setState(() {
          _titles = result.items.where((title) => !title.archived).toList();
          _loadingTitles = false;
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _titleLoadError = error;
          _loadingTitles = false;
        });
      }
    }
  }

  List<Map<String, dynamic>>? _validatedRanges(int headcount) {
    final total = _amount.text.trim();
    if (total.isEmpty) {
      setState(() => _allocationError = null);
      return const [];
    }
    final pattern = RegExp(r'^(?:0|[1-9][0-9]{0,15})(?:\.[0-9]{1,4})?$');
    BigInt scaled(String value) {
      final parts = value.split('.');
      final fraction = parts.length == 1 ? '' : parts[1];
      return BigInt.parse(parts[0]) * BigInt.from(10000) +
          BigInt.parse(fraction.padRight(4, '0').isEmpty
              ? '0'
              : fraction.padRight(4, '0'));
    }

    final rows = <({int first, int last, String amount})>[];
    for (final range in _ranges) {
      final first = int.tryParse(range.first.text.trim());
      final last = int.tryParse(range.last.text.trim());
      final amount = range.amountPerSeat.text.trim();
      if (first == null || last == null || first < 1 || last < first ||
          last > headcount || !pattern.hasMatch(amount)) {
        setState(() => _allocationError = _recruitmentText(
          context,
          'أكمل حدود كل نطاق ومبلغ المقعد بصيغة صحيحة.',
          'Enter valid seat bounds and a per-seat amount for every range.',
          'Saisissez des bornes et un montant par siège valides pour chaque plage.',
        ));
        return null;
      }
      rows.add((first: first, last: last, amount: amount));
    }
    rows.sort((a, b) => a.first.compareTo(b.first));
    var next = 1;
    var allocated = BigInt.zero;
    for (final row in rows) {
      if (row.first != next) {
        setState(() => _allocationError = _recruitmentText(
          context,
          'يجب أن تغطي النطاقات كل مقعد مرة واحدة دون فجوات أو تداخل.',
          'Ranges must cover every seat exactly once, with no gaps or overlaps.',
          'Les plages doivent couvrir chaque siège une seule fois, sans lacune ni chevauchement.',
        ));
        return null;
      }
      next = row.last + 1;
      allocated += BigInt.from(row.last - row.first + 1) * scaled(row.amount);
    }
    if (next != headcount + 1 || allocated != scaled(total)) {
      setState(() => _allocationError = _recruitmentText(
        context,
        next != headcount + 1
            ? 'مدّ النطاقات لتغطية العدد المطلوب كاملاً.'
            : 'يجب أن يساوي مجموع تخصيص المقاعد المبلغ الإجمالي بدقة، دون تقريب.',
        next != headcount + 1
            ? 'Extend the ranges to cover the full requested headcount.'
            : 'Seat allocations must exactly equal the total budget, with no rounding.',
        next != headcount + 1
            ? 'Étendez les plages afin de couvrir tout l’effectif demandé.'
            : 'La somme des allocations par siège doit égaler exactement le budget total, sans arrondi.',
      ));
      return null;
    }
    setState(() => _allocationError = null);
    return [
      for (final row in rows)
        {
          'first_seat_ordinal': row.first,
          'last_seat_ordinal': row.last,
          'amount_per_seat': row.amount,
        },
    ];
  }

  void _save() {
    if (!_form.currentState!.validate()) return;
    final count = int.parse(_headcount.text.trim());
    if (_budgetExceptionRequested && _amount.text.trim().isEmpty) {
      setState(() => _allocationError = _recruitmentText(
        context,
        'أدخل مبلغ الطلب عند طلب استثناء الميزانية.',
        'Enter the request amount when asking for a budget exception.',
        'Saisissez le montant demandé pour solliciter une exception de budget.',
      ));
      return;
    }
    final ranges = _validatedRanges(count);
    if (ranges == null) return;
    setState(() => _saving = true);
    Navigator.pop(
      context,
      _RecruitmentDraftValues(
        requestedHeadcount: count,
        reason: _reason.text.trim(),
        jobTitleId: _jobTitleId,
        budgetAmount: _amount.text.trim().isEmpty ? null : _amount.text.trim(),
        budgetCurrency: _amount.text.trim().isEmpty ? null : _currency,
        budgetAllocationRanges: ranges,
        headcountExceptionRequested: _headcountExceptionRequested,
        headcountExceptionReason: _headcountExceptionRequested
            ? _headcountExceptionReason.text.trim()
            : null,
        budgetExceptionRequested: _budgetExceptionRequested,
        budgetExceptionReason: _budgetExceptionRequested
            ? _budgetExceptionReason.text.trim()
            : null,
      ),
    );
  }

  Widget _budgetRangeEditor() {
    if (_amount.text.trim().isEmpty) return const SizedBox.shrink();
    return Column(
      children: [
        for (var index = 0; index < _ranges.length; index++)
          Row(
            children: [
              Expanded(
                child: TextFormField(
                  key: ValueKey('recruitment-draft-range-first-$index'),
                  controller: _ranges[index].first,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(labelText: _recruitmentText(
                    context, 'من المقعد', 'First seat', 'Premier siège',
                  )),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextFormField(
                  key: ValueKey('recruitment-draft-range-last-$index'),
                  controller: _ranges[index].last,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(labelText: _recruitmentText(
                    context, 'إلى المقعد', 'Last seat', 'Dernier siège',
                  )),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 2,
                child: TextFormField(
                  key: ValueKey('recruitment-draft-range-amount-$index'),
                  controller: _ranges[index].amountPerSeat,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(labelText: _recruitmentText(
                    context, 'مبلغ المقعد', 'Per-seat amount', 'Montant par siège',
                  )),
                ),
              ),
              if (_ranges.length > 1)
                IconButton(
                  onPressed: _saving ? null : () => setState(() => _ranges.removeAt(index).dispose()),
                  icon: const Icon(Icons.remove_circle_outline),
                  tooltip: _recruitmentText(context, 'حذف النطاق', 'Remove range', 'Supprimer la plage'),
                ),
            ],
          ),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            key: const ValueKey('recruitment-draft-range-add'),
            onPressed: _saving ? null : () {
              final previous = int.tryParse(_ranges.isEmpty ? '' : _ranges.last.last.text.trim());
              setState(() => _ranges.add(_BudgetAllocationRangeInput(
                first: _ranges.isEmpty ? '1' : previous == null ? '' : '${previous + 1}',
                last: _headcount.text.trim(),
              )));
            },
            icon: const Icon(Icons.add),
            label: Text(_recruitmentText(context, 'إضافة نطاق مقاعد', 'Add seat range', 'Ajouter une plage de sièges')),
          ),
        ),
        if (_allocationError != null)
          Text(_allocationError!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(_recruitmentText(context, 'تعديل مسودة طلب التوظيف', 'Edit recruitment request draft', 'Modifier le brouillon de demande de recrutement')),
    content: SizedBox(
      width: 520,
      child: Form(
        key: _form,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_titleLoadError != null)
                Text(_recruitmentError(context, _titleLoadError!)),
              DropdownButtonFormField<String?>(
                key: const ValueKey('recruitment-draft-job-title'),
                initialValue: _jobTitleId,
                decoration: InputDecoration(labelText: _recruitmentText(context, 'المسمّى الوظيفي', 'Job title', 'Intitulé de poste')),
                items: [
                  DropdownMenuItem<String?>(value: null, child: Text(_recruitmentText(context, 'دون مسمّى', 'No title', 'Sans intitulé'))),
                  if (_jobTitleId != null && !_titles.any((title) => title.id == _jobTitleId))
                    DropdownMenuItem<String?>(value: _jobTitleId, child: Text(_jobTitleId!)),
                  for (final title in _titles)
                    DropdownMenuItem<String?>(value: title.id, child: Text(title.name(Localizations.localeOf(context).languageCode))),
                ],
                onChanged: _saving ? null : (value) => setState(() => _jobTitleId = value),
              ),
              TextFormField(
                key: const ValueKey('recruitment-draft-headcount'),
                controller: _headcount,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(labelText: _recruitmentText(context, 'العدد المطلوب *', 'Requested headcount *', 'Effectif demandé *')),
                validator: (value) {
                  final count = int.tryParse(value?.trim() ?? '');
                  return count == null || count < 1 ? _recruitmentText(context, 'أدخل عدداً صحيحاً موجباً.', 'Enter a positive whole number.', 'Saisissez un nombre entier positif.') : null;
                },
              ),
              TextFormField(
                key: const ValueKey('recruitment-draft-reason'),
                controller: _reason,
                maxLength: 2000,
                maxLines: 3,
                decoration: InputDecoration(labelText: _recruitmentText(context, 'السبب *', 'Reason *', 'Motif *')),
                validator: (value) => value == null || value.trim().isEmpty ? _recruitmentText(context, 'السبب مطلوب.', 'A reason is required.', 'Un motif est obligatoire.') : null,
              ),
              Row(
                children: [
                  Expanded(
                    child: TextFormField(
                      key: const ValueKey('recruitment-draft-budget'),
                      controller: _amount,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: InputDecoration(labelText: _recruitmentText(context, 'المبلغ (اختياري)', 'Amount (optional)', 'Montant (facultatif)')),
                      onChanged: (_) => setState(() => _allocationError = null),
                      validator: (value) {
                        final amount = value?.trim() ?? '';
                        if (amount.isEmpty) return _budgetExceptionRequested ? _recruitmentText(context, 'المبلغ مطلوب لاستثناء الميزانية.', 'Amount is required for a budget exception.', 'Le montant est obligatoire pour une exception budgétaire.') : null;
                        return RegExp(r'^(?:0|[1-9][0-9]{0,15})(?:\.[0-9]{1,4})?$').hasMatch(amount) ? null : _recruitmentText(context, 'أدخل مبلغاً صالحاً.', 'Enter a valid amount.', 'Saisissez un montant valide.');
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 100,
                    child: DropdownButtonFormField<String>(
                      key: const ValueKey('recruitment-draft-currency'),
                      initialValue: _currency,
                      decoration: InputDecoration(labelText: _recruitmentText(context, 'العملة', 'Currency', 'Devise')),
                      items: const [DropdownMenuItem(value: 'USD', child: Text('USD')), DropdownMenuItem(value: 'LBP', child: Text('LBP'))],
                      onChanged: _saving ? null : (value) { if (value != null) setState(() => _currency = value); },
                    ),
                  ),
                ],
              ),
              _budgetRangeEditor(),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: _headcountExceptionRequested,
                onChanged: _saving ? null : (value) => setState(() => _headcountExceptionRequested = value == true),
                title: Text(_recruitmentText(context, 'طلب استثناء للعدد', 'Request a headcount exception', 'Demander une exception d’effectif')),
              ),
              if (_headcountExceptionRequested)
                TextFormField(
                  key: const ValueKey('recruitment-draft-headcount-exception-reason'),
                  controller: _headcountExceptionReason,
                  maxLength: 1000,
                  maxLines: 2,
                  decoration: InputDecoration(labelText: _recruitmentText(context, 'سبب استثناء العدد *', 'Headcount exception reason *', 'Motif de l’exception d’effectif *')),
                  validator: (value) => !_headcountExceptionRequested || (value != null && value.trim().isNotEmpty) ? null : _recruitmentText(context, 'أدخل سبب استثناء العدد.', 'Enter a headcount exception reason.', 'Saisissez le motif de l’exception d’effectif.'),
                ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: _budgetExceptionRequested,
                onChanged: _saving ? null : (value) => setState(() => _budgetExceptionRequested = value == true),
                title: Text(_recruitmentText(context, 'طلب استثناء للميزانية', 'Request a budget exception', 'Demander une exception de budget')),
              ),
              if (_budgetExceptionRequested)
                TextFormField(
                  key: const ValueKey('recruitment-draft-budget-exception-reason'),
                  controller: _budgetExceptionReason,
                  maxLength: 1000,
                  maxLines: 2,
                  decoration: InputDecoration(labelText: _recruitmentText(context, 'سبب استثناء الميزانية *', 'Budget exception reason *', 'Motif de l’exception de budget *')),
                  validator: (value) => !_budgetExceptionRequested || (value != null && value.trim().isNotEmpty) ? null : _recruitmentText(context, 'أدخل سبب استثناء الميزانية.', 'Enter a budget exception reason.', 'Saisissez le motif de l’exception de budget.'),
                ),
            ],
          ),
        ),
      ),
    ),
    actions: [
      TextButton(onPressed: _saving ? null : () => Navigator.pop(context), child: Text(_recruitmentText(context, 'إلغاء', 'Cancel', 'Annuler'))),
      FilledButton(
        key: const ValueKey('recruitment-request-draft-save'),
        onPressed: _saving ? null : _save,
        child: Text(_recruitmentText(context, 'حفظ التعديلات', 'Save changes', 'Enregistrer les modifications')),
      ),
    ],
  );
}

String _statusLabel(BuildContext context, String status) => switch (status) {
  'draft' => _recruitmentText(context, 'مسودة', 'Draft', 'Brouillon'),
  'pending_approval' => _recruitmentText(context, 'بانتظار الموافقة', 'Pending approval', 'En attente d’approbation'),
  'approved' => _recruitmentText(context, 'معتمد', 'Approved', 'Approuvé'),
  'rejected' => _recruitmentText(context, 'مرفوض', 'Rejected', 'Rejeté'),
  'closed' => _recruitmentText(context, 'مغلق', 'Closed', 'Clôturé'),
  'cancelled' => _recruitmentText(context, 'ملغى', 'Cancelled', 'Annulé'),
  _ => status,
};

String _approvalStageLabel(BuildContext context, Object? stage) => switch (stage) {
  'hr' => _recruitmentText(context, 'الموارد البشرية', 'Human resources', 'Ressources humaines'),
  'senior' => _recruitmentText(context, 'الإدارة العليا', 'Senior management', 'Direction générale'),
  'finance' => _recruitmentText(context, 'المالية', 'Finance', 'Finances'),
  'department' => _recruitmentText(context, 'القسم', 'Department', 'Département'),
  String value when value.trim().isNotEmpty => value,
  _ => _recruitmentText(context, 'مرحلة الموافقة', 'Approval stage', 'Étape d’approbation'),
};

String _approvalDecisionLabel(BuildContext context, String decision) => switch (decision) {
  'approved' => _recruitmentText(context, 'موافق عليها', 'Approved', 'Approuvée'),
  'rejected' => _recruitmentText(context, 'مرفوضة', 'Rejected', 'Rejetée'),
  _ => decision,
};

String _approvalProgressLabel(BuildContext context, String progress) => switch (progress) {
  'current' => _recruitmentText(context, 'المرحلة الحالية', 'Current step', 'Étape en cours'),
  'upcoming' => _recruitmentText(context, 'بانتظار المرحلة السابقة', 'Waiting for earlier steps', 'En attente des étapes précédentes'),
  'completed' => _recruitmentText(context, 'مكتملة', 'Completed', 'Terminée'),
  'not_reached' => _recruitmentText(context, 'لم تُنفذ', 'Not reached', 'Non atteinte'),
  _ => progress,
};

class _RequestDecisionDialog extends StatefulWidget {
  const _RequestDecisionDialog({
    required this.request,
    required this.capabilities,
    required this.decision,
  });
  final RecruitmentRequestRecord request;
  final Map<String, dynamic> capabilities;
  final String decision;

  @override
  State<_RequestDecisionDialog> createState() => _RequestDecisionDialogState();
}

class _RequestDecisionDialogState extends State<_RequestDecisionDialog> {
  final _form = GlobalKey<FormState>();
  final _reason = TextEditingController();
  bool _headcount = false;
  bool _budget = false;

  @override
  void dispose() { _reason.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.decision == 'approve'
        ? _recruitmentText(context, 'تأكيد الموافقة', 'Confirm approval', 'Confirmer l’approbation')
        : _recruitmentText(context, 'تأكيد الرفض', 'Confirm rejection', 'Confirmer le rejet')),
    content: Form(
      key: _form,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        TextFormField(
          key: const ValueKey('recruitment-request-decision-reason'),
          controller: _reason,
          maxLength: 2000,
          maxLines: 3,
          decoration: InputDecoration(labelText: _recruitmentText(context, 'السبب (مطلوب)', 'Reason (required)', 'Motif (obligatoire)')),
          validator: (value) => value == null || value.trim().isEmpty
              ? _recruitmentText(context, 'السبب مطلوب.', 'A reason is required.', 'Un motif est obligatoire.')
              : null,
        ),
        if (widget.decision == 'approve' &&
            widget.request.json['headcount_exception_requested'] == true &&
            widget.capabilities['can_approve_headcount_exception'] == true)
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: _headcount,
            onChanged: (value) => setState(() => _headcount = value == true),
            title: Text(_recruitmentText(context, 'اعتماد استثناء العدد', 'Approve headcount exception', 'Approuver la dérogation d’effectif')),
          ),
        if (widget.decision == 'approve' &&
            widget.request.json['budget_exception_requested'] == true &&
            widget.capabilities['can_approve_budget_exception'] == true)
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: _budget,
            onChanged: (value) => setState(() => _budget = value == true),
            title: Text(_recruitmentText(context, 'اعتماد استثناء الميزانية', 'Approve budget exception', 'Approuver la dérogation budgétaire')),
          ),
      ]),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(_recruitmentText(context, 'إلغاء', 'Cancel', 'Annuler'))),
      FilledButton(
        onPressed: () {
          if (!_form.currentState!.validate()) return;
          Navigator.pop(context, (reason: _reason.text.trim(), headcount: _headcount, budget: _budget));
        },
        child: Text(widget.decision == 'approve'
            ? _recruitmentText(context, 'تأكيد', 'Confirm', 'Confirmer')
            : _recruitmentText(context, 'رفض الطلب', 'Reject request', 'Rejeter la demande')),
      ),
    ],
  );
}

class _RequestReasonDialog extends StatefulWidget {
  const _RequestReasonDialog({required this.action});
  final String action;
  @override
  State<_RequestReasonDialog> createState() => _RequestReasonDialogState();
}

class _RequestReasonDialogState extends State<_RequestReasonDialog> {
  final _form = GlobalKey<FormState>();
  final _reason = TextEditingController();
  @override
  void dispose() { _reason.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.action == 'close'
        ? _recruitmentText(context, 'إغلاق الطلب', 'Close request', 'Clôturer la demande')
        : _recruitmentText(context, 'إلغاء الطلب', 'Cancel request', 'Annuler la demande')),
    content: Form(
      key: _form,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(widget.action == 'close'
              ? _recruitmentText(
                  context,
                  'الإغلاق يختلف عن الإلغاء: يحرر المقاعد غير المشغولة وتخصيصاتها المالية الصريحة فقط، ويبقي المقاعد المشغولة ومبالغها وسجلها التاريخي. لا تتغير الرواتب. يتعذر الإغلاق مع دعوة صادرة لم تنتهِ صلاحيتها، أو دعوة مستهلكة بصرف النظر عن انتهاء صلاحية الرمز، أو عرض غير نهائي مرتبط بمقعد غير مشغول؛ سوِّ المسار المصرح به أولاً.',
                  'Close is different from cancel: it releases only unoccupied seats and their explicit budget allocations, while keeping occupied seats, their amounts, and their history. Payroll is unchanged. Closure is blocked by an issued invitation that has not expired, or a consumed invitation regardless of token expiry, or a non-terminal offer, linked to an unoccupied seat; resolve it through its authorized workflow first.',
                  'La clôture est différente de l’annulation : elle libère uniquement les postes inoccupés et leurs allocations budgétaires explicites, tout en conservant les postes occupés, leurs montants et leur historique. La paie reste inchangée. La clôture est bloquée par une invitation émise non expirée, ou une invitation consommée quelle que soit l’expiration du jeton, ou une offre non terminale liée à un poste inoccupé ; terminez d’abord le parcours autorisé.',
                )
              : _recruitmentText(
                  context,
                  'الإلغاء ينهي الطلب بحالة إلغاء وسجل مستقلين عن الإغلاق. اختره فقط إذا كان المقصود إلغاء الطلب، لا إنهاءه بالإغلاق.',
                  'Cancel ends the request with a cancellation status and separate audit history. Choose it only when the intent is to cancel the request, not to close it.',
                  'L’annulation termine la demande avec un statut et un historique d’audit distincts. Choisissez-la uniquement si vous souhaitez annuler la demande, et non la clôturer.',
                )),
          const SizedBox(height: 12),
          TextFormField(
            controller: _reason,
            maxLength: 2000,
            maxLines: 3,
            decoration: InputDecoration(labelText: _recruitmentText(context, 'السبب *', 'Reason *', 'Motif *')),
            validator: (value) => value == null || value.trim().isEmpty
                ? _recruitmentText(context, 'السبب مطلوب.', 'A reason is required.', 'Un motif est obligatoire.')
                : null,
          ),
        ],
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(_recruitmentText(context, 'رجوع', 'Back', 'Retour'))),
      FilledButton(
        onPressed: () {
          if (!_form.currentState!.validate()) return;
          Navigator.pop(context, _reason.text.trim());
        },
        child: Text(_recruitmentText(context, 'تأكيد', 'Confirm', 'Confirmer')),
      ),
    ],
  );
}
