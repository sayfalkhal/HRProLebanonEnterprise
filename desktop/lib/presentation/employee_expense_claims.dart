import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/providers.dart';
import '../data/branch_record.dart';
import '../data/host_client.dart';
import 'expense_claim_workflow.dart';

String _claimText(BuildContext context, String ar, String en, String fr) =>
    switch (Localizations.localeOf(context).languageCode) {
      'ar' => ar,
      'fr' => fr,
      _ => en,
    };

String _claimDate(DateTime value) =>
    '${value.year.toString().padLeft(4, '0')}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';

const _unavailableCostCenterChoice = '__unavailable_cost_center__';

class EmployeeExpenseClaimsView extends ConsumerStatefulWidget {
  const EmployeeExpenseClaimsView({
    required this.company,
    required this.employee,
    required this.organizationUnits,
    required this.directory,
    super.key,
  });

  final Company company;
  final EmployeeRecord employee;
  final List<OrganizationUnit> organizationUnits;
  final EmployeeExpenseClaimsDirectory directory;

  @override
  ConsumerState<EmployeeExpenseClaimsView> createState() =>
      _EmployeeExpenseClaimsViewState();
}

class _EmployeeExpenseClaimsViewState
    extends ConsumerState<EmployeeExpenseClaimsView> {
  late EmployeeExpenseClaimsDirectory _directory;
  Map<String, dynamic>? _detail;
  String? _selectedClaimId;
  String? _error;
  bool _loadingList = false;
  bool _loadingDetail = false;
  bool _loadingActiveCategories = false;
  bool _activeCategoriesReady = false;
  bool _activeCategoriesUnavailable = false;
  Set<String> _activeExpenseCategoryIds = const {};
  Set<String> _activeExpenseCurrencyCodes = const {};
  bool _withdrawBusy = false;
  int _listGeneration = 0;
  int _detailGeneration = 0;
  int _scopeGeneration = 0;
  bool _draftEditorOpen = false;
  final Map<String, String> _pendingOperations = {};

  @override
  void initState() {
    super.initState();
    _directory = widget.directory;
  }

  @override
  void didUpdateWidget(covariant EmployeeExpenseClaimsView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final scopeChanged = oldWidget.company.id != widget.company.id ||
        oldWidget.employee.id != widget.employee.id ||
        oldWidget.employee.branchId != widget.employee.branchId ||
        oldWidget.employee.version != widget.employee.version ||
        oldWidget.employee.canReadSensitive !=
            widget.employee.canReadSensitive ||
        oldWidget.employee.canManage != widget.employee.canManage ||
        oldWidget.directory != widget.directory;
    if (!scopeChanged) return;

    final generation = ++_scopeGeneration;
    _listGeneration++;
    _detailGeneration++;
    _directory = (
      claims: const [],
      canRead: false,
      canCreateDraft: false,
      canReviseDraft: false,
      canWithdrawDraft: false,
      canSubmit: false,
      canReview: false,
    );
    _detail = null;
    _selectedClaimId = null;
    _error = null;
    _loadingList = true;
    _loadingDetail = false;
    _loadingActiveCategories = false;
    _activeCategoriesReady = false;
    _activeCategoriesUnavailable = false;
    _activeExpenseCategoryIds = const {};
    _activeExpenseCurrencyCodes = const {};
    _withdrawBusy = false;
    _pendingOperations.clear();

    if (_draftEditorOpen) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted || generation != _scopeGeneration || !_draftEditorOpen) {
          return;
        }
        final navigator = Navigator.of(context, rootNavigator: true);
        await navigator.maybePop();
        await Future<void>.delayed(Duration.zero);
        if (mounted &&
            generation == _scopeGeneration &&
            _draftEditorOpen) {
          await navigator.maybePop();
        }
      });
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && generation == _scopeGeneration) {
        _loadList();
      }
    });
  }

  bool _isCurrentScope(int generation) =>
      mounted && generation == _scopeGeneration;

  Future<String> _token() async {
    final token = ref.read(sessionProvider);
    if (token == null) throw const HostError(ApiFailure.unauthorized);
    return token;
  }

  Future<void> _loadList({bool showSpinner = false}) async {
    final generation = ++_listGeneration;
    final scopeGeneration = _scopeGeneration;
    final companyId = widget.company.id;
    final employee = widget.employee;
    if (showSpinner && mounted) {
      setState(() {
        _loadingList = true;
        _error = null;
      });
    }
    try {
      final result = await ref
          .read(hostProvider)
          .employeeExpenseClaims(
            await _token(),
            companyId,
            employee,
          );
      if (!mounted ||
          generation != _listGeneration ||
          !_isCurrentScope(scopeGeneration)) {
        return;
      }
      setState(() {
        _directory = result;
        _error = null;
      });
    } catch (error) {
      if (!mounted ||
          generation != _listGeneration ||
          !_isCurrentScope(scopeGeneration)) {
        return;
      }
      setState(() {
        _directory = (
          claims: const [],
          canRead: false,
          canCreateDraft: false,
          canReviseDraft: false,
          canWithdrawDraft: false,
          canSubmit: false,
          canReview: false,
        );
        _detail = null;
        _selectedClaimId = null;
        _activeExpenseCategoryIds = const {};
        _activeExpenseCurrencyCodes = const {};
        _activeCategoriesReady = false;
        _loadingActiveCategories = false;
        _activeCategoriesUnavailable = false;
        _error = _failureText(context, error, loadingList: true);
      });
    } finally {
      if (mounted &&
          generation == _listGeneration &&
          _isCurrentScope(scopeGeneration)) {
        setState(() => _loadingList = false);
      }
    }
  }

  Future<void> _retrySelected() async {
    await _refreshListAndSelection();
  }

  Future<void> _refreshListAndSelection() async {
    await _loadList(showSpinner: true);
    if (!mounted) return;
    final selectedId = _selectedClaimId;
    if (selectedId == null) return;
    try {
      await _loadDetail(selectedId);
    } catch (_) {
      // The detail loader presents the localized error and clears stale data.
    }
  }

  Future<void> _selectClaim(String claimId) async {
    try {
      await _loadDetail(claimId);
    } catch (_) {}
  }

  Future<void> _loadDetail(String claimId, {bool showSpinner = true}) async {
    final generation = ++_detailGeneration;
    final scopeGeneration = _scopeGeneration;
    final companyId = widget.company.id;
    final employee = widget.employee;
    if (showSpinner && mounted) {
      setState(() {
        _selectedClaimId = claimId;
        _detail = null;
        _loadingDetail = true;
        _activeExpenseCategoryIds = const {};
        _activeExpenseCurrencyCodes = const {};
        _activeCategoriesReady = false;
        _loadingActiveCategories = false;
        _activeCategoriesUnavailable = false;
        _error = null;
      });
    }
    try {
      final detail = await ref
          .read(hostProvider)
          .employeeExpenseClaimDetail(
            await _token(),
            companyId,
            employee,
            claimId,
          );
      if (!mounted ||
          generation != _detailGeneration ||
          !_isCurrentScope(scopeGeneration)) {
        return;
      }
      final claimValue = detail['claim'];
      final claim = claimValue is Map
          ? Map<String, dynamic>.from(claimValue)
          : const <String, dynamic>{};
      final detailCapabilities = detail['capabilities'];
      final canSubmit = detailCapabilities is Map &&
          detailCapabilities['can_submit'] == true &&
          claim['status'] == 'draft';
      final canResubmit = detailCapabilities is Map &&
          detailCapabilities['can_resubmit'] == true &&
          claim['status'] == 'rejected';
      final requiresChoicePreflight = canSubmit || canResubmit;
      setState(() {
        _selectedClaimId = claimId;
        _detail = detail;
        _loadingDetail = false;
        _loadingActiveCategories = requiresChoicePreflight;
        _error = null;
      });
      if (requiresChoicePreflight) {
        await _loadActiveChoicesForClaim(
          claimId,
          generation,
          claim,
          companyId,
          scopeGeneration,
        );
      }
    } catch (error) {
      if (!mounted ||
          generation != _detailGeneration ||
          !_isCurrentScope(scopeGeneration)) {
        return;
      }
      setState(() {
        _selectedClaimId = claimId;
        _detail = null;
        _loadingDetail = false;
        _activeExpenseCategoryIds = const {};
        _activeExpenseCurrencyCodes = const {};
        _activeCategoriesReady = false;
        _loadingActiveCategories = false;
        _activeCategoriesUnavailable = false;
        _error = _failureText(context, error, loadingList: false);
      });
      rethrow;
    }
  }

  Future<void> _loadActiveChoicesForClaim(
    String claimId,
    int generation,
    Map<String, dynamic> claim,
    String companyId,
    int scopeGeneration,
  ) async {
    try {
      if (!claim.containsKey('branch_id_at_submission')) {
        throw const FormatException('Missing claim branch scope snapshot');
      }
      final rawBranch = claim['branch_id_at_submission'];
      if (rawBranch != null && rawBranch is! String) {
        throw const FormatException('Invalid claim branch scope snapshot');
      }
      final token = await _token();
      final host = ref.read(hostProvider);
      final activeIds = await host.activeExpenseClaimCategoryIds(
        token,
        companyId,
        branchId: rawBranch as String?,
      );
      final currencyChoices = await host.expenseClaimDraftCurrencies(
        token,
        companyId,
        branchId: rawBranch as String?,
      );
      if (!currencyChoices.canReadChoices) {
        throw const HostError(ApiFailure.forbidden);
      }
      if (!mounted ||
          generation != _detailGeneration ||
          !_isCurrentScope(scopeGeneration) ||
          _selectedClaimId != claimId) {
        return;
      }
      setState(() {
        _activeExpenseCategoryIds = activeIds;
        _activeExpenseCurrencyCodes = currencyChoices.choices.toSet();
        _activeCategoriesReady = true;
        _loadingActiveCategories = false;
        _activeCategoriesUnavailable = false;
      });
    } catch (_) {
      if (!mounted ||
          generation != _detailGeneration ||
          !_isCurrentScope(scopeGeneration) ||
          _selectedClaimId != claimId) {
        return;
      }
      setState(() {
        _activeExpenseCategoryIds = const {};
        _activeExpenseCurrencyCodes = const {};
        _activeCategoriesReady = false;
        _loadingActiveCategories = false;
        _activeCategoriesUnavailable = true;
      });
    }
  }

  String _failureText(
    BuildContext context,
    Object error, {
    required bool loadingList,
    bool savingDraft = false,
    bool withdrawing = false,
    bool transitioning = false,
  }) {
    final strings = _claimText;
    if (error is HostError) {
      switch (error.code) {
        case 'expense_claim_limit_exceeded':
          return strings(
            context,
            'يتجاوز مبلغ المطالبة الحد المعتمد لهذه الفئة والعملة في هذا النطاق. عدّل المطالبة أو اطلب مراجعة إعداد الحد.',
            'The claim amount exceeds the configured limit for this category, currency, and scope. Revise the claim or ask an administrator to review the limit.',
            'Le montant de la demande dépasse la limite configurée pour cette catégorie, cette devise et cette portée. Modifiez la demande ou demandez à un administrateur de vérifier la limite.',
          );
        case 'expense_claim_limit_setup_required':
          return strings(
            context,
            'يجب إعداد حد معتمد للمطالبة في هذا النطاق قبل التقديم. تواصل مع مسؤول المصاريف.',
            'An approved expense limit must be configured for this scope before submission. Contact an expense administrator.',
            'Une limite approuvée doit être configurée pour cette portée avant l’envoi. Contactez un administrateur des notes de frais.',
          );
        case 'expense_claim_limit_ambiguous':
          return strings(
            context,
            'تتعارض إعدادات الحد ولا يمكن تحديد قاعدة واحدة للمطالبة. تواصل مع مسؤول المصاريف.',
            'The limit configuration is ambiguous, so one rule cannot be selected for this claim. Contact an expense administrator.',
            'La configuration des limites est ambiguë et aucune règle unique ne peut être sélectionnée. Contactez un administrateur des notes de frais.',
          );
      }
      return switch (error.reason) {
        ApiFailure.forbidden => strings(
          context,
          transitioning
              ? 'لا تملك صلاحية تقديم المطالبة في هذا النطاق.'
              : 'لا تملك صلاحية الوصول إلى مطالبات المصاريف لهذا الموظف.',
          transitioning
              ? 'You are not authorized to submit this claim in its scope.'
              : 'You are not authorized to access this employee’s expense claims.',
          transitioning
              ? 'Vous n’êtes pas autorisé à soumettre cette demande dans sa portée.'
              : 'Vous n’êtes pas autorisé à consulter les notes de frais de cet employé.',
        ),
        ApiFailure.conflict => strings(
          context,
          transitioning
              ? 'تغيرت المطالبة أو إعدادات نطاقها. أعد تحميلها قبل التقديم.'
              : savingDraft
              ? 'تغير الإصدار. بقيت المدخلات محفوظة؛ أعد تحميل السجل قبل المتابعة.'
              : withdrawing
              ? 'تغيرت المسودة. أعد تحميلها قبل السحب.'
              : 'تغيرت المطالبة. أعد تحميلها قبل المتابعة.',
          transitioning
              ? 'The claim or scope configuration changed. Reload before submitting.'
              : savingDraft
              ? 'The version changed. Your inputs are preserved; reload the record before continuing.'
              : withdrawing
              ? 'The draft changed. Reload it before withdrawing.'
              : 'The claim changed. Reload it before continuing.',
          transitioning
              ? 'La demande ou la configuration de la portée a changé. Rechargez avant de soumettre.'
              : savingDraft
              ? 'La version a changé. Vos données sont conservées ; rechargez le dossier avant de continuer.'
              : withdrawing
              ? 'Le brouillon a changé. Rechargez-le avant de le retirer.'
              : 'La demande a changé. Rechargez-la avant de continuer.',
        ),
        ApiFailure.invalidCredentials || ApiFailure.unauthorized => strings(
          context,
          'انتهت الجلسة. سجّل الدخول مجدداً.',
          'Your session expired. Sign in again.',
          'Votre session a expiré. Reconnectez-vous.',
        ),
        ApiFailure.rateLimited => strings(
          context,
          'تجاوزت حد الطلبات. حاول لاحقاً.',
          'Too many requests. Try again later.',
          'Trop de requêtes. Réessayez plus tard.',
        ),
        ApiFailure.unavailable => strings(
          context,
          transitioning
              ? 'تأكد من وجود فئة وعملة وسياسة مراجعة نشطة في النطاق الدقيق.'
              : savingDraft && error.code == 'invalid_expense_claim'
              ? 'تحقق من التاريخ والمبلغ والعملة والغرض والمراجع المحددة.'
              : savingDraft
              ? 'تعذّر حفظ المسودة. يمكنك إعادة المحاولة بالقيم نفسها.'
              : withdrawing
              ? 'تعذّر سحب المسودة. يمكنك إعادة المحاولة.'
              : loadingList
              ? 'تعذّر تحميل مطالبات المصاريف.'
              : 'تعذّر تحميل تفاصيل المطالبة.',
          transitioning
              ? 'Confirm an active category, currency, and review policy exist in the exact scope.'
              : savingDraft && error.code == 'invalid_expense_claim'
              ? 'Check the date, amount, currency, purpose, and selected references.'
              : savingDraft
              ? 'Could not save the draft. You can retry with the same values.'
              : withdrawing
              ? 'Could not withdraw the draft. You can retry.'
              : loadingList
              ? 'Could not load expense claims.'
              : 'Could not load claim details.',
          transitioning
              ? 'Vérifiez qu’une catégorie, une devise et une politique actives existent dans la portée exacte.'
              : savingDraft && error.code == 'invalid_expense_claim'
              ? 'Vérifiez la date, le montant, la devise, l’objet et les références sélectionnées.'
              : savingDraft
              ? 'Impossible d’enregistrer le brouillon. Vous pouvez réessayer avec les mêmes valeurs.'
              : withdrawing
              ? 'Impossible de retirer le brouillon. Vous pouvez réessayer.'
              : loadingList
              ? 'Impossible de charger les notes de frais.'
              : 'Impossible de charger le détail de la demande.',
        ),
      };
    }
    return strings(
      context,
          transitioning
              ? 'تعذّر التقديم. أعد المحاولة بالقيم نفسها بعد التحقق من إعدادات النطاق.'
              : savingDraft
          ? 'تعذّر حفظ المسودة. يمكنك إعادة المحاولة بالقيم نفسها.'
          : withdrawing
          ? 'تعذّر سحب المسودة. يمكنك إعادة المحاولة.'
          : loadingList
          ? 'تعذّر تحميل مطالبات المصاريف.'
          : 'تعذّر تحميل تفاصيل المطالبة.',
          transitioning
              ? 'Could not submit the claim. Retry with the same values after confirming scope configuration.'
              : savingDraft
          ? 'Could not save the draft. You can retry with the same values.'
          : withdrawing
          ? 'Could not withdraw the draft. You can retry.'
          : loadingList
          ? 'Could not load expense claims.'
          : 'Could not load claim details.',
          transitioning
              ? 'Impossible de soumettre la demande. Réessayez avec les mêmes valeurs après vérification de la configuration.'
              : savingDraft
          ? 'Impossible d’enregistrer le brouillon. Vous pouvez réessayer avec les mêmes valeurs.'
          : withdrawing
          ? 'Impossible de retirer le brouillon. Vous pouvez réessayer.'
          : loadingList
          ? 'Impossible de charger les notes de frais.'
          : 'Impossible de charger le détail de la demande.',
    );
  }

  String _choiceFailureText(BuildContext context, Object error) {
    final strings = _claimText;
    if (error is HostError) {
      return switch (error.reason) {
        ApiFailure.forbidden => strings(
          context,
          'لا تملك صلاحية قراءة خيارات المصاريف الفعالة لهذا النطاق.',
          'You are not authorized to read active expense choices in this scope.',
          'Vous n’êtes pas autorisé à lire les options de dépense actives dans ce périmètre.',
        ),
        ApiFailure.conflict => strings(
          context,
          'تعذر حسم خيارات الفئة والعملة لهذا النطاق؛ لم يُفتح نموذج المسودة.',
          'Category and currency choices could not be resolved for this scope; the draft editor was not opened.',
          'Les choix de catégorie et de devise n’ont pas pu être résolus dans ce périmètre ; le formulaire n’a pas été ouvert.',
        ),
        ApiFailure.invalidCredentials || ApiFailure.unauthorized => strings(
          context,
          'انتهت الجلسة. سجّل الدخول مجدداً.',
          'Your session expired. Sign in again.',
          'Votre session a expiré. Reconnectez-vous.',
        ),
        ApiFailure.rateLimited => strings(
          context,
          'تجاوزت حد الطلبات. حاول لاحقاً.',
          'Too many requests. Try again later.',
          'Trop de requêtes. Réessayez plus tard.',
        ),
        ApiFailure.unavailable => strings(
          context,
          'تعذر تحميل خيارات الفئة والعملة الفعالة. لم تُحفظ المسودة.',
          'Could not load active category and currency choices. The draft was not saved.',
          'Impossible de charger les catégories et devises actives. Le brouillon n’a pas été enregistré.',
        ),
      };
    }
    return strings(
      context,
      'تعذر تحميل خيارات الفئة والعملة الفعالة. لم تُحفظ المسودة.',
      'Could not load active category and currency choices. The draft was not saved.',
      'Impossible de charger les catégories et devises actives. Le brouillon n’a pas été enregistré.',
    );
  }

  String _operationId(String signature) {
    return _pendingOperations.putIfAbsent(signature, newOperationId);
  }

  void _clearOperation(String signature) {
    _pendingOperations.remove(signature);
  }

  Map<String, dynamic> get _detailCapabilities {
    final raw = _detail?['capabilities'];
    return raw is Map ? Map<String, dynamic>.from(raw) : const {};
  }

  Future<void> _transitionClaim(String action) async {
    final scopeGeneration = _scopeGeneration;
    final companyId = widget.company.id;
    final employee = widget.employee;
    final claimValue = _detail?['claim'];
    final claim = claimValue is Map ? Map<String, dynamic>.from(claimValue) : null;
    final claimId = _selectedClaimId;
    final version = claim?['version'];
    if (claimId == null || version is! int) return;
    final signature = jsonEncode({
      'action': action,
      'employee': widget.employee.id,
      'claim': claimId,
      'version': version,
      'body': const {},
    });
    setState(() {
      _withdrawBusy = true;
      _error = null;
    });
    try {
      final host = ref.read(hostProvider);
      final token = await _token();
      if (!_isCurrentScope(scopeGeneration)) return;
      if (action == 'submit') {
        await host.submitEmployeeExpenseClaim(
          token,
          companyId,
          employee,
          claimId,
          version,
          _operationId(signature),
        );
      } else {
        await host.resubmitEmployeeExpenseClaim(
          token,
          companyId,
          employee,
          claimId,
          version,
          _operationId(signature),
        );
      }
      if (!_isCurrentScope(scopeGeneration)) return;
      _clearOperation(signature);
      await _loadDetail(claimId);
      await _loadList();
    } catch (error) {
      if (!_isCurrentScope(scopeGeneration)) return;
      if (error is HostError && error.reason == ApiFailure.conflict) {
        _clearOperation(signature);
        try {
          await _loadDetail(claimId);
          await _loadList();
        } catch (_) {}
      }
      if (mounted) {
        setState(() => _error = _failureText(
          context,
          error,
          loadingList: false,
          savingDraft: true,
          transitioning: true,
        ));
      }
    } finally {
      if (_isCurrentScope(scopeGeneration)) {
        setState(() => _withdrawBusy = false);
      }
    }
  }

  Future<void> _correctClaim() async {
    final revisions = _revisions;
    if (revisions.isEmpty) return;
    final scope = _selectedClaimBranchScope();
    if (!scope.valid) {
      setState(() => _error = _claimText(
        context,
        'تعذّر تحديد نطاق الفرع المثبت للمطالبة؛ أعد تحميل التفاصيل.',
        'Could not resolve the claim’s frozen branch scope; reload its details.',
        'Impossible de résoudre le périmètre de succursale figé de la demande ; rechargez ses détails.',
      ));
      return;
    }
    final fields = await _openDraftEditor(
      revision: revisions.last,
      creating: false,
      correcting: true,
      choiceBranchId: scope.branchId,
    );
    if (fields != null && mounted) {
      // The editor performs the immutable correction write before returning.
    }
  }

  Future<Map<String, Object?>?> _openDraftEditor({
    Map<String, dynamic>? revision,
    required bool creating,
    required String? choiceBranchId,
    bool correcting = false,
  }) async {
    final scopeGeneration = _scopeGeneration;
    final companyId = widget.company.id;
    final employee = widget.employee;
    final locale = Localizations.localeOf(context).languageCode;
    if (!_directory.canCreateDraft && !_directory.canReviseDraft) return null;
    late final List<ExpenseClaimCategoryChoice> categories;
    late final List<String> currencies;
    try {
      final token = await _token();
      if (!_isCurrentScope(scopeGeneration)) return null;
      final host = ref.read(hostProvider);
      final categoryChoices = await host.expenseClaimDraftCategories(
        token,
        companyId,
        branchId: choiceBranchId,
      );
      if (!_isCurrentScope(scopeGeneration)) return null;
      final currencyChoices = await host.expenseClaimDraftCurrencies(
        token,
        companyId,
        branchId: choiceBranchId,
      );
      if (!categoryChoices.canReadChoices || !currencyChoices.canReadChoices) {
        throw const HostError(ApiFailure.forbidden);
      }
      categories = categoryChoices.choices;
      currencies = currencyChoices.choices;
      if (!_isCurrentScope(scopeGeneration)) return null;
    } catch (error) {
      if (!_isCurrentScope(scopeGeneration)) return null;
      setState(() {
        _error = _choiceFailureText(context, error);
      });
      return null;
    }
    final amount = TextEditingController(text: '${revision?['amount'] ?? ''}');
    final purpose = TextEditingController(
      text: '${revision?['purpose'] ?? ''}',
    );
    final project = TextEditingController(
      text: '${revision?['project_reference'] ?? ''}',
    );
    final costCenters = widget.organizationUnits
        .where((unit) => !unit.archived && unit.kind == 'cost_center')
        .toList();
    final savedCostCenter = revision?['cost_center_id'] as String?;
    final savedCostCenterUnavailable = savedCostCenter != null &&
        costCenters.every((unit) => unit.id != savedCostCenter);
    String? costCenterId = savedCostCenterUnavailable
        ? _unavailableCostCenterChoice
        : savedCostCenter;
    String? categoryId = revision?['category_id'] as String?;
    String? currencyCode = revision?['currency'] as String?;
    DateTime? incurredOn;
    final rawDate = revision?['incurred_on'];
    if (rawDate is String) incurredOn = DateTime.tryParse(rawDate);
    String? formError;
    bool saving = false;
    _draftEditorOpen = true;
    try {
      return await showDialog<Map<String, Object?>>(
        context: context,
        barrierDismissible: !saving,
        builder: (dialogContext) => StatefulBuilder(
          builder: (dialogContext, setDialogState) => AlertDialog(
            title: Text(
              _claimText(
                dialogContext,
                creating
                    ? 'مسودة مطالبة مصروف'
                    : correcting
                    ? 'تصحيح المطالبة'
                    : 'تعديل مسودة المطالبة',
                creating
                    ? 'Expense claim draft'
                    : correcting
                    ? 'Correct claim'
                    : 'Revise claim draft',
                creating
                    ? 'Brouillon de note de frais'
                    : correcting
                    ? 'Corriger la demande'
                    : 'Modifier le brouillon',
              ),
            ),
            content: SizedBox(
              width: 520,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    OutlinedButton.icon(
                      key: const ValueKey('expense-claim-incurred-on'),
                      onPressed: saving
                          ? null
                          : () async {
                              final selected = await showDatePicker(
                                context: dialogContext,
                                initialDate: incurredOn ?? DateTime.now(),
                                firstDate: DateTime(1),
                                lastDate: DateTime(9999),
                              );
                              if (!_isCurrentScope(scopeGeneration)) {
                                if (dialogContext.mounted) {
                                  Navigator.pop(dialogContext);
                                }
                                return;
                              }
                              if (selected != null) {
                                setDialogState(
                                  () => incurredOn = DateTime(
                                    selected.year,
                                    selected.month,
                                    selected.day,
                                  ),
                                );
                              }
                            },
                      icon: const Icon(Icons.calendar_today_outlined),
                      label: Text(
                        incurredOn == null
                            ? _claimText(
                                dialogContext,
                                'تاريخ المصروف — اختر عند توفره',
                                'Incurred date — choose when known',
                                'Date de dépense — à choisir si connue',
                              )
                            : '${_claimText(dialogContext, 'تاريخ المصروف', 'Incurred on', 'Dépensé le')} · ${_claimDate(incurredOn!)}',
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      key: const ValueKey('expense-claim-amount'),
                      controller: amount,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                        signed: false,
                      ),
                      decoration: InputDecoration(
                        labelText: _claimText(
                          dialogContext,
                          'المبلغ (صيغة عشرية)',
                          'Amount (decimal string)',
                          'Montant (valeur décimale)',
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      key: const ValueKey('expense-claim-currency'),
                      initialValue: currencyCode,
                      decoration: InputDecoration(
                        labelText: _claimText(
                          dialogContext,
                          'العملة *',
                          'Currency *',
                          'Devise *',
                        ),
                      ),
                      items: [
                        if (currencyCode != null && !currencies.contains(currencyCode))
                          DropdownMenuItem(
                            value: currencyCode,
                            enabled: false,
                            child: Text(_claimText(
                              dialogContext,
                              'العملة المحفوظة غير متاحة حالياً؛ اختر عملة فعالة.',
                              'The saved currency is unavailable; choose an active currency.',
                              'La devise enregistrée est indisponible ; choisissez une devise active.',
                            )),
                          ),
                        for (final currency in currencies)
                          DropdownMenuItem(
                            value: currency,
                            child: Text(currency, textDirection: TextDirection.ltr),
                          ),
                      ],
                      onChanged: saving
                          ? null
                          : (value) => setDialogState(() => currencyCode = value),
                    ),
                    if (currencies.isEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(
                          _claimText(
                            dialogContext,
                            'لا توجد عملات فعالة في نطاق الموظف المحدد؛ لا يمكن حفظ المسودة دون اختيار عملة.',
                            'No active currencies are configured for this employee scope; a draft cannot be saved without one.',
                            'Aucune devise active n’est configurée pour ce périmètre d’employé ; le brouillon ne peut pas être enregistré sans devise.',
                          ),
                          style: Theme.of(dialogContext).textTheme.bodySmall,
                        ),
                      ),
                    const SizedBox(height: 12),
                    TextField(
                      key: const ValueKey('expense-claim-purpose'),
                      controller: purpose,
                      minLines: 2,
                      maxLines: 4,
                      decoration: InputDecoration(
                        labelText: _claimText(
                          dialogContext,
                          'الغرض',
                          'Purpose',
                          'Objet',
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      key: const ValueKey('expense-claim-project-reference'),
                      controller: project,
                      decoration: InputDecoration(
                        labelText: _claimText(
                          dialogContext,
                          'مرجع المشروع (اختياري)',
                          'Project reference (optional)',
                          'Référence du projet (facultatif)',
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String?>(
                      key: const ValueKey('expense-claim-cost-center'),
                      initialValue: costCenterId,
                      decoration: InputDecoration(
                        labelText: _claimText(
                          dialogContext,
                          'مركز التكلفة (اختياري)',
                          'Cost center (optional)',
                          'Centre de coûts (facultatif)',
                        ),
                      ),
                      items: [
                        if (savedCostCenterUnavailable)
                          DropdownMenuItem<String?>(
                            value: _unavailableCostCenterChoice,
                            enabled: false,
                            child: Text(
                              _claimText(
                                dialogContext,
                                'مركز التكلفة المحفوظ غير متاح',
                                'Saved cost center unavailable',
                                'Centre de coûts enregistré indisponible',
                              ),
                            ),
                          ),
                        DropdownMenuItem<String?>(
                          value: null,
                          child: Text(
                            _claimText(
                              dialogContext,
                              'غير محدد',
                              'Unassigned',
                              'Non attribué',
                            ),
                          ),
                        ),
                        for (final unit in costCenters)
                          DropdownMenuItem<String?>(
                            value: unit.id,
                            child: Text(unit.name(locale)),
                          ),
                      ],
                      onChanged: saving
                          ? null
                          : (value) => setDialogState(() => costCenterId = value),
                    ),
                    if (savedCostCenterUnavailable &&
                        costCenterId == _unavailableCostCenterChoice)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(
                          _claimText(
                            dialogContext,
                            'اختر مركزاً نشطاً أو اختر غير محدد صراحةً للمتابعة.',
                            'Choose an active center or explicitly choose Unassigned to continue.',
                            'Choisissez un centre actif ou sélectionnez explicitement Non attribué pour continuer.',
                          ),
                          style: Theme.of(dialogContext).textTheme.bodySmall,
                        ),
                      ),
                    const SizedBox(height: 8),
                    DropdownButtonFormField<String?>(
                      key: const ValueKey('expense-claim-category'),
                      initialValue: categoryId,
                      decoration: InputDecoration(
                        labelText: _claimText(
                          dialogContext,
                          'الفئة (اختيارية للمسودة)',
                          'Category (optional for draft)',
                          'Catégorie (facultative pour le brouillon)',
                        ),
                      ),
                      items: [
                        DropdownMenuItem<String?>(
                          value: null,
                          child: Text(_claimText(
                            dialogContext,
                            'غير محددة',
                            'Unassigned',
                            'Non attribuée',
                          )),
                        ),
                        if (categoryId != null &&
                            categories.every((choice) => choice.id != categoryId))
                          DropdownMenuItem<String?>(
                            value: categoryId,
                            enabled: false,
                            child: Text(_claimText(
                              dialogContext,
                              'الفئة المحفوظة غير فعالة؛ اختر فئة فعالة أو أزلها.',
                              'The saved category is inactive; choose an active category or clear it.',
                              'La catégorie enregistrée est inactive ; choisissez-en une active ou effacez-la.',
                            )),
                          ),
                        for (final category in categories)
                          DropdownMenuItem<String?>(
                            value: category.id,
                            child: Text('${category.code} · ${category.label(locale)}'),
                          ),
                      ],
                      onChanged: saving
                          ? null
                          : (value) => setDialogState(() => categoryId = value),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      _claimText(
                        dialogContext,
                        'تُعرض الخيارات الفعالة ضمن نطاق الموظف فقط. الفئة اختيارية في المسودة ولا يمكن إرسالها بلا فئة فعالة.',
                        'Only active choices in this employee’s exact scope are shown. Category is optional in a draft; submission requires an active category.',
                        'Seules les options actives du périmètre exact de l’employé sont affichées. La catégorie est facultative dans un brouillon ; l’envoi exige une catégorie active.',
                      ),
                      style: Theme.of(dialogContext).textTheme.bodySmall,
                    ),
                    Text(
                      _claimText(
                        dialogContext,
                        correcting
                            ? 'يُحفظ التصحيح كإصدار جديد في حالة مسودة؛ قدّم الإصدار لاحقاً للمراجعة.'
                            : 'لا تُقدّم المسودة تلقائياً للمراجعة.',
                        correcting
                            ? 'A correction appends a new revision as a draft; submit it separately.'
                            : 'Drafts are never submitted automatically.',
                        correcting
                            ? 'La correction ajoute une révision au brouillon ; soumettez-la séparément.'
                            : 'Le brouillon n’est jamais soumis automatiquement.',
                      ),
                      style: Theme.of(dialogContext).textTheme.bodySmall,
                    ),
                    if (formError != null) ...[
                      const SizedBox(height: 12),
                      Text(
                        formError!,
                        style: TextStyle(
                          color: Theme.of(dialogContext).colorScheme.error,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: saving
                    ? null
                    : () => Navigator.pop(dialogContext),
                child: Text(
                  _claimText(dialogContext, 'إلغاء', 'Cancel', 'Annuler'),
                ),
              ),
              FilledButton(
                key: const ValueKey('expense-claim-save-draft'),
                onPressed: saving
                    ? null
                    : () async {
                        if (!_isCurrentScope(scopeGeneration)) {
                          Navigator.pop(dialogContext);
                          return;
                        }
                        final amountValue = amount.text.trim();
                        final currencyValue = currencyCode;
                        final purposeValue = purpose.text.trim();
                        final projectValue = project.text.trim();
                        if (incurredOn == null) {
                          setDialogState(
                            () => formError = _claimText(
                              dialogContext,
                              'اختر تاريخ المصروف.',
                              'Choose the incurred date.',
                              'Choisissez la date de dépense.',
                            ),
                          );
                          return;
                        }
                        final amountDigits = amountValue.replaceAll('.', '');
                        if (amountValue.length > 100 ||
                            !RegExp(r'^(?:0|[1-9][0-9]*)(?:\.[0-9]+)?$')
                                .hasMatch(amountValue) ||
                            !RegExp(r'[1-9]').hasMatch(amountDigits)) {
                          setDialogState(
                            () => formError = _claimText(
                              dialogContext,
                              'أدخل مبلغاً عشرياً موجباً صالحاً.',
                              'Enter a valid positive decimal amount.',
                              'Saisissez un montant décimal positif valide.',
                            ),
                          );
                          return;
                        }
                        if (currencyValue == null || !currencies.contains(currencyValue)) {
                          setDialogState(
                            () => formError = _claimText(
                              dialogContext,
                              'اختر عملة فعالة من النطاق المحدد.',
                              'Choose an active currency from the selected scope.',
                              'Choisissez une devise active dans le périmètre sélectionné.',
                            ),
                          );
                          return;
                        }
                        if (categoryId != null &&
                            categories.every((choice) => choice.id != categoryId)) {
                          setDialogState(
                            () => formError = _claimText(
                              dialogContext,
                              'اختر فئة فعالة أو أزل الفئة المحفوظة غير الفعالة.',
                              'Choose an active category or clear the saved inactive category.',
                              'Choisissez une catégorie active ou effacez la catégorie inactive.',
                            ),
                          );
                          return;
                        }
                        if (purposeValue.isEmpty ||
                            purposeValue.runes.length > 2000 ||
                            purposeValue.contains('\u0000')) {
                          setDialogState(
                            () => formError = _claimText(
                              dialogContext,
                              'أدخل الغرض ضمن الحد المسموح.',
                              'Enter a purpose within the allowed length.',
                              'Saisissez un objet dans la longueur autorisée.',
                            ),
                          );
                          return;
                        }
                        if (projectValue.runes.length > 200 ||
                            projectValue.contains('\u0000')) {
                          setDialogState(
                            () => formError = _claimText(
                              dialogContext,
                              'مرجع المشروع أطول من المسموح.',
                              'The project reference is too long.',
                              'La référence du projet est trop longue.',
                            ),
                          );
                          return;
                        }
                        if (costCenterId == _unavailableCostCenterChoice) {
                          setDialogState(
                            () => formError = _claimText(
                              dialogContext,
                              'اختر مركز تكلفة نشطاً أو اختر غير محدد صراحةً.',
                              'Choose an active cost center or explicitly choose Unassigned.',
                              'Choisissez un centre de coûts actif ou sélectionnez explicitement Non attribué.',
                            ),
                          );
                          return;
                        }
                        final fields = <String, Object?>{
                          'incurred_on': _claimDate(incurredOn!),
                          'amount': amountValue,
                          'currency': currencyValue,
                          'category_id': categoryId,
                          'purpose': purposeValue,
                          'project_reference': projectValue.isEmpty
                              ? null
                              : projectValue,
                          'cost_center_id': costCenterId,
                        };
                        setDialogState(() {
                          saving = true;
                          formError = null;
                        });
                        try {
                          if (correcting) {
                            await _saveCorrection(
                              fields,
                              scopeGeneration: scopeGeneration,
                              companyId: companyId,
                              employee: employee,
                            );
                          } else {
                            await _saveDraft(
                              fields,
                              creating: creating,
                              scopeGeneration: scopeGeneration,
                              companyId: companyId,
                              employee: employee,
                            );
                          }
                          if (dialogContext.mounted) {
                            Navigator.pop(dialogContext, fields);
                          }
                        } catch (error) {
                          if (dialogContext.mounted) {
                            setDialogState(() {
                              formError = _failureText(
                                dialogContext,
                                error,
                                loadingList: false,
                                savingDraft: true,
                              );
                            });
                          }
                        } finally {
                          if (dialogContext.mounted) {
                            setDialogState(() => saving = false);
                          }
                        }
                      },
                child: saving
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Text(
                        _claimText(
                          dialogContext,
                          correcting ? 'حفظ التصحيح كمسودة' : 'حفظ المسودة',
                          correcting ? 'Save correction as draft' : 'Save draft',
                          correcting ? 'Enregistrer la correction en brouillon' : 'Enregistrer le brouillon',
                        ),
                      ),
              ),
            ],
          ),
        ),
      );
    } finally {
      _draftEditorOpen = false;
      amount.dispose();
      purpose.dispose();
      project.dispose();
    }
  }

  Future<void> _saveDraft(
    Map<String, Object?> fields, {
    required bool creating,
    required int scopeGeneration,
    required String companyId,
    required EmployeeRecord employee,
  }) async {
    final token = await _token();
    if (!_isCurrentScope(scopeGeneration)) {
      throw const HostError(ApiFailure.conflict);
    }
    final claim = _detail?['claim'];
    final claimRow = claim is Map ? Map<String, dynamic>.from(claim) : null;
    final claimId = _selectedClaimId;
    final version = claimRow?['version'];
    final signature = jsonEncode({
      'action': creating ? 'create' : 'revise',
      'employee_id': employee.id,
      if (creating) 'employee_version': employee.version,
      'claim_id': creating ? null : claimId,
      'claim_version': creating ? null : version,
      'fields': fields,
    });
    final operation = _operationId(signature);
    try {
      final result = creating
          ? await ref
                .read(hostProvider)
                .createEmployeeExpenseClaimDraft(
                  token,
                  companyId,
                  employee,
                  operation,
                  fields,
                )
          : await ref
                .read(hostProvider)
                .reviseEmployeeExpenseClaimDraft(
                  token,
                  companyId,
                  employee,
                  claimId!,
                  version as int,
                  operation,
                  fields,
                );
      if (!_isCurrentScope(scopeGeneration)) {
        throw const HostError(ApiFailure.conflict);
      }
      final savedId = result['id'] as String? ?? claimId;
      if (savedId == null) throw const FormatException('Missing claim id');
      await _loadDetail(savedId);
      await _loadList();
      _clearOperation(signature);
    } catch (error) {
      if (error is HostError && error.reason == ApiFailure.conflict && !creating) {
        if (claimId != null && _isCurrentScope(scopeGeneration)) {
          try {
            await _loadDetail(claimId);
          } catch (_) {}
        }
      }
      rethrow;
    }
  }

  Future<void> _saveCorrection(
    Map<String, Object?> fields, {
    required int scopeGeneration,
    required String companyId,
    required EmployeeRecord employee,
  }) async {
    final claimValue = _detail?['claim'];
    final claim = claimValue is Map ? Map<String, dynamic>.from(claimValue) : null;
    final claimId = _selectedClaimId;
    final version = claim?['version'];
    if (claimId == null || version is! int) return;
    if (!_isCurrentScope(scopeGeneration)) {
      throw const HostError(ApiFailure.conflict);
    }
    final signature = jsonEncode({
      'action': 'correction',
      'employee_id': employee.id,
      'claim_id': claimId,
      'claim_version': version,
      'fields': fields,
    });
    try {
      final response = await ref.read(hostProvider).correctEmployeeExpenseClaim(
        await _token(),
        companyId,
        employee,
        claimId,
        version,
        _operationId(signature),
        fields,
      );
      if (!_isCurrentScope(scopeGeneration)) {
        throw const HostError(ApiFailure.conflict);
      }
      final receipt = response['claim'];
      final id = receipt is Map ? receipt['id'] : null;
      _clearOperation(signature);
      await _loadDetail(id is String ? id : claimId);
      await _loadList();
    } catch (error) {
      if (error is HostError &&
          error.reason == ApiFailure.conflict &&
          _isCurrentScope(scopeGeneration)) {
        _clearOperation(signature);
        try {
          await _loadDetail(claimId);
          await _loadList();
        } catch (_) {}
      }
      rethrow;
    }
  }

  Future<void> _withdraw() async {
    final scopeGeneration = _scopeGeneration;
    final companyId = widget.company.id;
    final employee = widget.employee;
    final claimId = _selectedClaimId;
    final claim = _detail?['claim'];
    if (claimId == null || claim is! Map) return;
    final row = Map<String, dynamic>.from(claim);
    if (row['status'] != 'draft') return;
    final version = row['version'];
    if (version is! int) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(
          _claimText(
            dialogContext,
            'سحب مسودة المطالبة؟',
            'Withdraw this draft?',
            'Retirer ce brouillon ?',
          ),
        ),
        content: Text(
          _claimText(
            dialogContext,
            'سيُحفظ السحب في السجل. لن تُحذف المسودة أو مراجعاتها.',
            'The withdrawal is recorded in history. The draft and revisions are not deleted.',
            'Le retrait est consigné dans l’historique. Le brouillon et ses révisions ne sont pas supprimés.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(
              _claimText(dialogContext, 'إلغاء', 'Cancel', 'Annuler'),
            ),
          ),
          FilledButton(
            key: const ValueKey('expense-claim-confirm-withdraw'),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(
              _claimText(dialogContext, 'سحب', 'Withdraw', 'Retirer'),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true || !_isCurrentScope(scopeGeneration)) return;
    final signature = jsonEncode({
      'action': 'withdraw',
      'employee_id': widget.employee.id,
      'claim_id': claimId,
      'claim_version': version,
      'body': const {},
    });
    setState(() {
      _withdrawBusy = true;
      _error = null;
    });
    try {
      final token = await _token();
      if (!_isCurrentScope(scopeGeneration)) return;
      final result = await ref
          .read(hostProvider)
          .withdrawEmployeeExpenseClaimDraft(
            token,
            companyId,
            employee,
            claimId,
            version,
            _operationId(signature),
          );
      if (!_isCurrentScope(scopeGeneration)) return;
      final resultId = result['id'] as String? ?? claimId;
      await _loadDetail(resultId);
      await _loadList();
      _clearOperation(signature);
    } catch (error) {
      if (!_isCurrentScope(scopeGeneration)) return;
      if (error is HostError && error.reason == ApiFailure.conflict) {
        try {
          await _loadDetail(claimId);
        } catch (_) {}
      }
      if (mounted) {
        setState(
          () => _error = _failureText(
            context,
            error,
            loadingList: false,
            withdrawing: true,
          ),
        );
      }
    } finally {
      if (_isCurrentScope(scopeGeneration)) {
        setState(() => _withdrawBusy = false);
      }
    }
  }

  Future<void> _createDraft() async {
    await _openDraftEditor(
      creating: true,
      choiceBranchId: widget.employee.branchId,
    );
  }

  Future<void> _reviseDraft() async {
    final revisions = _revisions;
    if (revisions.isEmpty) return;
    final scope = _selectedClaimBranchScope();
    if (!scope.valid) {
      setState(() => _error = _claimText(
        context,
        'تعذّر تحديد نطاق الفرع المثبت للمطالبة؛ أعد تحميل التفاصيل.',
        'Could not resolve the claim’s frozen branch scope; reload its details.',
        'Impossible de résoudre le périmètre de succursale figé de la demande ; rechargez ses détails.',
      ));
      return;
    }
    await _openDraftEditor(
      revision: revisions.last,
      creating: false,
      choiceBranchId: scope.branchId,
    );
  }

  ({bool valid, String? branchId}) _selectedClaimBranchScope() {
    final value = _detail?['claim'];
    if (value is! Map || !value.containsKey('branch_id_at_submission')) {
      return (valid: false, branchId: null);
    }
    final branch = value['branch_id_at_submission'];
    if (branch != null && branch is! String) {
      return (valid: false, branchId: null);
    }
    return (valid: true, branchId: branch as String?);
  }

  List<Map<String, dynamic>> get _revisions {
    final raw = _detail?['revisions'];
    if (raw is! List) return const [];
    final result = <Map<String, dynamic>>[
      for (final value in raw)
        if (value is Map) Map<String, dynamic>.from(value),
    ];
    result.sort((a, b) {
      final left = a['revision'];
      final right = b['revision'];
      if (left is int && right is int) return left.compareTo(right);
      return 0;
    });
    return result;
  }

  @override
  Widget build(BuildContext context) {
    final claim = _detail?['claim'];
    final claimRow = claim is Map ? Map<String, dynamic>.from(claim) : null;
    final isDraft = claimRow?['status'] == 'draft';
    final canMutateDraft =
        _directory.canReviseDraft ||
        (!_directory.canRead && _directory.canCreateDraft);
    return ListView(
      key: const ValueKey('employee-expense-claims-view'),
      padding: const EdgeInsets.all(16),
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                _claimText(
                  context,
                  'مطالبات المصاريف',
                  'Expense claims',
                  'Notes de frais',
                ),
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
            IconButton(
              key: const ValueKey('expense-claim-configuration-open'),
              tooltip: _claimText(context, 'تهيئة', 'Configure', 'Configurer'),
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => ExpenseClaimConfigurationPage(
                    company: widget.company,
                  ),
                ),
              ),
              icon: const Icon(Icons.settings_outlined),
            ),
            if (_directory.canReview)
              IconButton(
                key: const ValueKey('expense-claim-review-queue-open'),
                tooltip: _claimText(
                  context,
                  'قائمة المراجعة',
                  'Review queue',
                  'File de révision',
                ),
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => ExpenseClaimReviewQueuePage(
                      company: widget.company,
                    ),
                  ),
                ),
                icon: const Icon(Icons.fact_check_outlined),
              ),
            if (_directory.canCreateDraft)
              FilledButton.icon(
                key: const ValueKey('expense-claim-create-draft'),
                onPressed: _createDraft,
                icon: const Icon(Icons.add),
                label: Text(
                  _claimText(
                    context,
                    'مسودة جديدة',
                    'New draft',
                    'Nouveau brouillon',
                  ),
                ),
              ),
            IconButton(
              key: const ValueKey('expense-claim-refresh'),
              tooltip: _claimText(context, 'تحديث', 'Refresh', 'Actualiser'),
              onPressed: _loadingList ? null : _refreshListAndSelection,
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          _claimText(
            context,
            'تُعرض مسودات المطالبات ودورات المراجعة. الدفع والتصدير خارج هذا الجزء.',
            'Drafts and review cycles are shown here. Payment and export are outside this slice.',
            'Les brouillons et cycles de révision sont affichés ici. Le paiement et l’export sont hors de cette étape.',
          ),
          style: Theme.of(context).textTheme.bodySmall,
        ),
        if (_error != null) ...[
          const SizedBox(height: 12),
          MaterialBanner(
            content: Text(_error!),
            actions: [
              TextButton(
                onPressed: _retrySelected,
                child: Text(
                  _claimText(context, 'إعادة المحاولة', 'Retry', 'Réessayer'),
                ),
              ),
            ],
          ),
        ],
        if (_loadingList)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (!_directory.canRead && _directory.claims.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: Text(
              _directory.canCreateDraft
                  ? _claimText(
                      context,
                      'لا تملك صلاحية قراءة القائمة؛ يمكنك إنشاء مسودة جديدة.',
                      'You cannot read the list; you can create a new draft.',
                      'Vous ne pouvez pas lire la liste, mais pouvez créer un brouillon.',
                    )
                  : _claimText(
                      context,
                      'لا توجد صلاحية لقراءة قائمة المطالبات.',
                      'You do not have permission to read the claim list.',
                      'Vous ne pouvez pas consulter la liste des demandes.',
                    ),
            ),
          )
        else if (_directory.canRead && _directory.claims.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: Text(
              _claimText(
                context,
                'لا توجد مطالبات مسجلة لهذا الموظف.',
                'There are no claims for this employee.',
                'Aucune demande pour cet employé.',
              ),
            ),
          )
        else
          for (final row in _directory.claims)
            _claimTile(context, row),
        if (_loadingDetail)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Center(child: CircularProgressIndicator()),
          ),
        if (claimRow != null) ...[
          const Divider(height: 32),
          _detailPanel(context, isDraft, canMutateDraft),
        ],
      ],
    );
  }

  Widget _claimTile(BuildContext context, Map<String, dynamic> row) {
    final id = row['id'];
    if (id is! String || id.isEmpty) return const SizedBox.shrink();
    final revision = row['current_revision'];
    final status = '${row['status'] ?? ''}';
    final createdAt = row['created_at'];
    return Card(
      child: ListTile(
        key: ValueKey('expense-claim-row-$id'),
        selected: id == _selectedClaimId,
        leading: const Icon(Icons.receipt_long_outlined),
        title: Text(
          _claimText(context, 'مطالبة مصروف', 'Expense claim', 'Note de frais'),
        ),
        subtitle: Text(
          [
            _statusLabel(status),
            if (revision is int)
              '${_claimText(context, 'الإصدار', 'Revision', 'Révision')} $revision',
            if (createdAt is String && createdAt.isNotEmpty) createdAt,
          ].join(' · '),
        ),
        onTap: _loadingDetail ? null : () => _selectClaim(id),
      ),
    );
  }

  String _statusLabel(String status) => switch (status) {
    'draft' => _claimText(context, 'مسودة', 'Draft', 'Brouillon'),
    'withdrawn' => _claimText(context, 'مسحوبة', 'Withdrawn', 'Retirée'),
    'submitted' => _claimText(context, 'مقدمة', 'Submitted', 'Soumise'),
    'approved' => _claimText(context, 'موافق عليها', 'Approved', 'Approuvée'),
    'rejected' => _claimText(context, 'مرفوضة', 'Rejected', 'Rejetée'),
    'pending' => _claimText(context, 'معلقة', 'Pending', 'En attente'),
    _ => _claimText(context, 'حالة أخرى', 'Other status', 'Autre état'),
  };

  String _decisionLabel(Object? decision) => switch (decision) {
    'approve' => _claimText(context, 'موافقة', 'Approved', 'Approuvée'),
    'reject' => _claimText(context, 'رفض', 'Rejected', 'Rejetée'),
    null => _claimText(context, 'بانتظار القرار', 'Pending decision', 'Décision en attente'),
    _ => _claimText(context, 'قرار غير معروف', 'Unknown decision', 'Décision inconnue'),
  };

  String _historyLabel(String event) => switch (event) {
    'draft_created' =>
      _claimText(context, 'إنشاء المسودة', 'Draft created', 'Brouillon créé'),
    'draft_revised' =>
      _claimText(context, 'تعديل المسودة', 'Draft revised', 'Brouillon modifié'),
    'withdrawn' || 'draft_withdrawn' =>
      _claimText(context, 'سحب المسودة', 'Draft withdrawn', 'Brouillon retiré'),
    'submitted' => _claimText(context, 'تقديم للمراجعة', 'Submitted for review', 'Soumise à révision'),
    'approved' => _claimText(context, 'موافقة', 'Approved', 'Approuvée'),
    'rejected' => _claimText(context, 'رفض', 'Rejected', 'Rejetée'),
    'resubmitted' => _claimText(context, 'إعادة تقديم', 'Resubmitted', 'Resoumise'),
    'corrected' => _claimText(context, 'تصحيح', 'Corrected', 'Corrigée'),
    _ => _claimText(
      context,
      'تغيير حالة آخر',
      'Other status change',
      'Autre changement d’état',
    ),
  };

  List<Map<String, dynamic>> get _reviewCycles {
    final raw = _detail?['review_cycles'];
    if (raw is! List) return const [];
    return [
      for (final value in raw)
        if (value is Map) Map<String, dynamic>.from(value),
    ];
  }

  Widget _detailPanel(
    BuildContext context,
    bool isDraft,
    bool canMutateDraft,
  ) {
    final revisions = _revisions;
    final current = revisions.isEmpty ? const <String, dynamic>{} : revisions.last;
    final locale = Localizations.localeOf(context).languageCode;
    final claimValue = _detail?['claim'];
    final claim = claimValue is Map
        ? Map<String, dynamic>.from(claimValue)
        : const <String, dynamic>{};
    final status = '${claim['status'] ?? ''}';
    final caps = _detailCapabilities;
    final hasActiveCategoryChoice = current['category_id'] is String &&
        (current['category_id'] as String).trim().isNotEmpty &&
        _activeCategoriesReady &&
        _activeExpenseCategoryIds.contains(current['category_id']);
    final hasActiveCurrencyChoice = current['currency'] is String &&
        (current['currency'] as String).trim().isNotEmpty &&
        _activeCategoriesReady &&
        _activeExpenseCurrencyCodes.contains(current['currency']);
    final hasActiveSubmissionChoices =
        hasActiveCategoryChoice && hasActiveCurrencyChoice;
    return Column(
      key: const ValueKey('expense-claim-detail'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                _claimText(
                  context,
                  'تفاصيل المطالبة',
                  'Claim details',
                  'Détail de la demande',
                ),
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            if (isDraft && canMutateDraft)
              TextButton.icon(
                key: const ValueKey('expense-claim-revise-draft'),
                onPressed: _reviseDraft,
                icon: const Icon(Icons.edit_outlined),
                label: Text(
                  _claimText(context, 'تعديل المسودة', 'Revise draft', 'Modifier'),
                ),
              ),
            if (isDraft &&
                (_directory.canWithdrawDraft ||
                    (!_directory.canRead && _directory.canCreateDraft)))
              TextButton.icon(
                key: const ValueKey('expense-claim-withdraw-draft'),
                onPressed: _withdrawBusy ? null : _withdraw,
                icon: const Icon(Icons.undo_outlined),
                label: Text(
                  _claimText(context, 'سحب', 'Withdraw', 'Retirer'),
                ),
              ),
            if (isDraft && caps['can_submit'] == true)
              TextButton.icon(
                key: const ValueKey('expense-claim-submit'),
                onPressed: _withdrawBusy || !hasActiveSubmissionChoices
                    ? null
                    : () => _transitionClaim('submit'),
                icon: const Icon(Icons.send_outlined),
                label: Text(_claimText(context, 'تقديم', 'Submit', 'Soumettre')),
              ),
            if (status == 'rejected' && caps['can_resubmit'] == true)
              TextButton.icon(
                key: const ValueKey('expense-claim-resubmit'),
                onPressed: _withdrawBusy || !hasActiveSubmissionChoices
                    ? null
                    : () => _transitionClaim('resubmit'),
                icon: const Icon(Icons.replay_outlined),
                label: Text(_claimText(context, 'إعادة التقديم', 'Resubmit', 'Soumettre à nouveau')),
              ),
            if ((status == 'approved' || status == 'rejected') && caps['can_correct'] == true)
              TextButton.icon(
                key: const ValueKey('expense-claim-correct'),
                onPressed: _withdrawBusy ? null : _correctClaim,
                icon: const Icon(Icons.edit_note_outlined),
                label: Text(_claimText(context, 'تصحيح', 'Correct', 'Corriger')),
              ),
          ],
        ),
        _claimDetailRow(
          context,
          _claimText(context, 'تاريخ المصروف', 'Incurred on', 'Dépensé le'),
          current['incurred_on'],
          textDirection: TextDirection.ltr,
        ),
        _claimDetailRow(
          context,
          _claimText(context, 'المبلغ', 'Amount', 'Montant'),
          current['amount'],
          textDirection: TextDirection.ltr,
        ),
        _claimDetailRow(
          context,
          _claimText(context, 'العملة', 'Currency', 'Devise'),
          current['currency'],
          textDirection: TextDirection.ltr,
        ),
        _claimDetailRow(
          context,
          _claimText(context, 'الغرض', 'Purpose', 'Objet'),
          current['purpose'],
        ),
        _claimDetailRow(
          context,
          _claimText(context, 'مرجع المشروع', 'Project reference', 'Référence projet'),
          current['project_reference'],
          textDirection: TextDirection.ltr,
        ),
        _claimDetailRow(
          context,
          _claimText(context, 'مركز التكلفة', 'Cost center', 'Centre de coûts'),
          _costCenterLabel(locale, current['cost_center_id']),
        ),
        if (((isDraft && caps['can_submit'] == true) ||
                (status == 'rejected' && caps['can_resubmit'] == true)) &&
            !hasActiveSubmissionChoices)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              _loadingActiveCategories
                  ? _claimText(
                      context,
                      'جارٍ التحقق من الفئة والعملة الفعالتين في نطاق المطالبة قبل الإرسال.',
                      'Checking active category and currency in the claim scope before submission.',
                      'Vérification de la catégorie et de la devise actives dans la portée de la demande avant l’envoi.',
                    )
                  : _activeCategoriesUnavailable
                  ? _claimText(
                      context,
                      'تعذّر التحقق من الفئة والعملة الفعالتين في نطاق المطالبة؛ أعد تحميل التفاصيل قبل الإرسال.',
                      'Could not verify active category and currency in the claim scope; refresh the details before submitting.',
                      'Impossible de vérifier la catégorie et la devise actives dans la portée de la demande ; actualisez les détails avant l’envoi.',
                    )
                  : !hasActiveCategoryChoice
                  ? _claimText(
                      context,
                      'يلزم اختيار فئة نشطة في النطاق الدقيق للمطالبة قبل الإرسال.',
                      'The claim needs an active category in its exact scope before submission.',
                      'La demande nécessite une catégorie active dans son périmètre exact avant l’envoi.',
                    )
                  : _claimText(
                      context,
                      'العملة المحفوظة غير فعالة في النطاق الدقيق؛ صحح المطالبة قبل الإرسال.',
                      'The saved currency is no longer active in the exact scope; correct the claim before submission.',
                      'La devise enregistrée n’est plus active dans le périmètre exact ; corrigez la demande avant l’envoi.',
                    ),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        if (revisions.length > 1) ...[
          const SizedBox(height: 12),
          Text(
            _claimText(context, 'إصدارات المسودة', 'Draft revisions', 'Révisions du brouillon'),
            style: Theme.of(context).textTheme.titleSmall,
          ),
          for (final revision in revisions.reversed.skip(1))
            ListTile(
              dense: true,
              leading: const Icon(Icons.history),
              title: Text(
                '${_claimText(context, 'الإصدار', 'Revision', 'Révision')} ${revision['revision'] ?? ''}',
              ),
              subtitle: Text(
                '${revision['created_at'] ?? ''}',
                textDirection: TextDirection.ltr,
              ),
            ),
        ],
        if (_history.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(
            _claimText(context, 'سجل الحالة', 'Status history', 'Historique des états'),
            style: Theme.of(context).textTheme.titleSmall,
          ),
          for (final event in _history)
            ListTile(
              dense: true,
              leading: const Icon(Icons.history),
              title: Text(
                _historyLabel('${event['event'] ?? event['status'] ?? ''}'),
              ),
              subtitle: Text(
                '${event['created_at'] ?? event['occurred_at'] ?? ''}',
                textDirection: TextDirection.ltr,
              ),
            ),
        ],
        if (_reviewCycles.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(
            _claimText(context, 'دورات المراجعة', 'Review cycles', 'Cycles de révision'),
            style: Theme.of(context).textTheme.titleSmall,
          ),
          for (final cycle in _reviewCycles) ...[
            ListTile(
              dense: true,
              leading: const Icon(Icons.rule_outlined),
              title: Text(
                '${_claimText(context, 'الدورة', 'Cycle', 'Cycle')} ${cycle['cycle'] ?? ''} · ${_claimText(context, 'الإصدار', 'Revision', 'Révision')} ${cycle['revision'] ?? ''}',
              ),
              subtitle: Text(
                '${_statusLabel('${cycle['status'] ?? ''}')} · ${_claimText(context, 'السياسة', 'Policy', 'Politique')} ${cycle['policy_version'] ?? ''} · ${_claimText(context, 'مقدم الطلب', 'Submitted by', 'Soumise par')} ${cycle['submitted_by'] ?? ''}',
              ),
            ),
            for (final rawStep in (cycle['steps'] is List ? cycle['steps'] as List : const []))
              if (rawStep is Map)
                Padding(
                  padding: const EdgeInsetsDirectional.only(start: 24),
                  child: ListTile(
                    dense: true,
                    leading: const Icon(Icons.person_outline),
                    title: Text(
                      '${_claimText(context, 'الخطوة', 'Step', 'Étape')} ${rawStep['step_number'] ?? ''} · ${rawStep['reviewer_user_id'] ?? ''}',
                      textDirection: TextDirection.ltr,
                    ),
                    subtitle: Text(
                      [
                        _decisionLabel(rawStep['decision']),
                        if (rawStep['actor_id'] is String && (rawStep['actor_id'] as String).isNotEmpty) '${_claimText(context, 'المنفذ', 'Actor', 'Acteur')} ${rawStep['actor_id']}',
                        if (rawStep['reason'] is String && (rawStep['reason'] as String).isNotEmpty) rawStep['reason'] as String,
                        if (rawStep['decided_at'] is String) rawStep['decided_at'] as String,
                      ].join(' · '),
                      textDirection: TextDirection.ltr,
                    ),
                  ),
                ),
          ],
        ],
        if (isDraft)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(
              _claimText(
                context,
                'هذه مسودة فقط. لا تُرسل للمراجعة حتى تتوفر إعدادات هذا النطاق.',
                'This remains a draft until exact-scope configuration is available and it is explicitly submitted.',
                'Ce brouillon reste en attente jusqu’à la configuration de sa portée et à sa soumission explicite.',
              ),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
      ],
    );
  }

  List<Map<String, dynamic>> get _history {
    final raw = _detail?['history'];
    if (raw is! List) return const [];
    return [
      for (final value in raw)
        if (value is Map) Map<String, dynamic>.from(value),
    ];
  }

  Widget _claimDetailRow(
    BuildContext context,
    String label,
    Object? value, {
    TextDirection? textDirection,
  }) {
    if (value == null || '$value'.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 150,
            child: Text(label, style: Theme.of(context).textTheme.bodySmall),
          ),
          Expanded(
            child: Text('$value', textDirection: textDirection),
          ),
        ],
      ),
    );
  }

  String _costCenterLabel(String locale, Object? id) {
    if (id is! String || id.isEmpty) return '';
    for (final unit in widget.organizationUnits) {
      if (unit.id == id && !unit.archived && unit.kind == 'cost_center') {
        return unit.name(locale);
      }
    }
    return _claimText(context, 'غير متاح', 'Unavailable', 'Indisponible');
  }
}
