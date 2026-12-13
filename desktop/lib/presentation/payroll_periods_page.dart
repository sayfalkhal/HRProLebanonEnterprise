import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/providers.dart';
import '../data/host_client.dart';
import '../data/payroll_payslip_printouts.dart';
import '../data/payroll_register_export.dart';
import '../data/windows_file_dialog.dart';
import 'payroll_run_comparison.dart';

String _periodText(BuildContext context, String ar, String en, String fr) =>
    switch (Localizations.localeOf(context).languageCode) {
      'ar' => ar,
      'fr' => fr,
      _ => en,
    };

class PayrollPeriodsPage extends ConsumerStatefulWidget {
  const PayrollPeriodsPage({required this.company, super.key});

  final Company company;

  @override
  ConsumerState<PayrollPeriodsPage> createState() => _PayrollPeriodsPageState();
}

class _PayrollPeriodsPageState extends ConsumerState<PayrollPeriodsPage> {
  static const _frequencies = [
    'weekly',
    'biweekly',
    'semimonthly',
    'monthly',
    '28_to_27',
    'custom',
  ];
  static const _payrollHistoryPageSize = 50;

  final _formKey = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _startText = TextEditingController();
  final _endText = TextEditingController();
  final _correctionReason = TextEditingController();
  final _nightPolicyDateText = TextEditingController();
  final _nightLbpRate = TextEditingController(text: '0.00');
  final _nightUsdRate = TextEditingController(text: '0.00');
  final _absencePolicyDateText = TextEditingController();
  final _latenessPolicyDateText = TextEditingController();
  final _earlyDeparturePolicyDateText = TextEditingController();
  final _nssfPolicyDateText = TextEditingController();
  final _nssfCurrency = TextEditingController(text: 'LBP');
  final _nssfEmployeeRate = TextEditingController();
  final _nssfEmployerRate = TextEditingController();
  final _nssfWageCap = TextEditingController();
  final _nssfEligibleCodes = TextEditingController();
  final _nssfLegalReference = TextEditingController();
  final _nssfLegalSourceUrl = TextEditingController();
  final _nssfReviewedDateText = TextEditingController();
  final _taxPolicyDateText = TextEditingController();
  final _taxBrackets = TextEditingController();
  final _taxPieceworkRate = TextEditingController();
  final _taxEligibleCodes = TextEditingController();
  final _taxExemptCodes = TextEditingController();
  final _taxPersonalAllowance = TextEditingController();
  final _taxSpouseAllowance = TextEditingController();
  final _taxChildAllowance = TextEditingController();
  final _taxDailyAllowance = TextEditingController();
  final _taxLegalReference = TextEditingController();
  final _taxLegalSource = TextEditingController();
  final _taxReviewedDateText = TextEditingController();
  final _taxFxMonthText = TextEditingController();
  final _taxFxCurrency = TextEditingController(text: 'USD');
  final _taxFxRatio = TextEditingController();
  final _taxFxReference = TextEditingController();
  final _taxFxSource = TextEditingController();
  final _taxFxReviewedDateText = TextEditingController();
  final _random = Random.secure();
  DateTime? _start;
  DateTime? _end;
  DateTime? _nightPolicyDate;
  DateTime? _absencePolicyDate;
  DateTime? _latenessPolicyDate;
  DateTime? _earlyDeparturePolicyDate;
  DateTime? _nssfPolicyDate;
  DateTime? _nssfReviewedDate;
  DateTime? _taxPolicyDate;
  DateTime? _taxReviewedDate;
  DateTime? _taxFxMonth;
  DateTime? _taxFxReviewedDate;
  String _absencePolicyBasis = 'scheduled_workday';
  String? _frequency;
  String? _salaryProrationBasis;
  List<Map<String, dynamic>> _periods = const [];
  List<Map<String, dynamic>> _nightPolicies = const [];
  List<Map<String, dynamic>> _absencePolicies = const [];
  List<Map<String, dynamic>> _latenessPolicies = const [];
  List<Map<String, dynamic>> _earlyDeparturePolicies = const [];
  List<Map<String, dynamic>> _nssfPolicies = const [];
  List<Map<String, dynamic>> _taxPolicies = const [];
  List<Map<String, dynamic>> _taxFxRates = const [];
  final Map<String, List<Map<String, dynamic>>> _runs = {};
  final Map<String, Map<String, dynamic>> _runDetails = {};
  final Set<String> _loadingRuns = {};
  final Set<String> _loadingDetails = {};
  final Set<String> _calculatingRuns = {};
  final Set<String> _importingRuns = {};
  final Set<String> _transitioningRuns = {};
  final Set<String> _requestingCorrectionRuns = {};
  final Set<String> _decidingCorrections = {};
  final Set<String> _recordingPayments = {};
  final Set<String> _exportingRuns = {};
  ({String periodId, String label, String runId, String status})?
  _comparisonSelection;
  final Set<String> _comparingRuns = {};
  bool _loading = true;
  bool _loadingOlderPeriods = false;
  bool _hasMorePeriods = false;
  bool _saving = false;
  String? _error;
  String? _periodError;

  @override
  void initState() {
    super.initState();
    final today = DateTime.now();
    _taxFxMonth = DateTime(today.year, today.month);
    _taxFxMonthText.text = _date(_taxFxMonth!);
    _load();
  }

  @override
  void dispose() {
    _name.dispose();
    _startText.dispose();
    _endText.dispose();
    _correctionReason.dispose();
    _nightPolicyDateText.dispose();
    _nightLbpRate.dispose();
    _nightUsdRate.dispose();
    _absencePolicyDateText.dispose();
    _latenessPolicyDateText.dispose();
    _earlyDeparturePolicyDateText.dispose();
    _nssfPolicyDateText.dispose();
    _nssfCurrency.dispose();
    _nssfEmployeeRate.dispose();
    _nssfEmployerRate.dispose();
    _nssfWageCap.dispose();
    _nssfEligibleCodes.dispose();
    _nssfLegalReference.dispose();
    _nssfLegalSourceUrl.dispose();
    _nssfReviewedDateText.dispose();
    _taxPolicyDateText.dispose();
    _taxBrackets.dispose();
    _taxPieceworkRate.dispose();
    _taxEligibleCodes.dispose();
    _taxExemptCodes.dispose();
    _taxPersonalAllowance.dispose();
    _taxSpouseAllowance.dispose();
    _taxChildAllowance.dispose();
    _taxDailyAllowance.dispose();
    _taxLegalReference.dispose();
    _taxLegalSource.dispose();
    _taxReviewedDateText.dispose();
    _taxFxMonthText.dispose();
    _taxFxCurrency.dispose();
    _taxFxRatio.dispose();
    _taxFxReference.dispose();
    _taxFxSource.dispose();
    _taxFxReviewedDateText.dispose();
    super.dispose();
  }

  String _date(DateTime value) =>
      '${value.year.toString().padLeft(4, '0')}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';

  String _minorRate(Object? value) {
    final minor = int.tryParse(value?.toString() ?? '');
    if (minor == null) return '—';
    return '${minor ~/ 100}.${(minor % 100).toString().padLeft(2, '0')}';
  }

  String _componentHistoryContext(
    BuildContext context,
    Map row,
    Map run,
  ) {
    final periodStart = run['starts_on']?.toString();
    final periodEnd = run['ends_on']?.toString();
    final enteredBy = row['entered_by']?.toString();
    final createdAt = row['created_at']?.toString();
    final labels = <String>[];
    if (periodStart != null && periodEnd != null) {
      labels.add(
        _periodText(
          context,
          'فترة الرواتب: $periodStart — $periodEnd',
          'Payroll period: $periodStart — $periodEnd',
          'Période de paie : $periodStart — $periodEnd',
        ),
      );
    }
    if (createdAt != null) {
      labels.add(
        _periodText(
          context,
          'سُجّل في $createdAt',
          'Recorded at $createdAt',
          'Enregistré le $createdAt',
        ),
      );
    }
    if (enteredBy != null) {
      labels.add(
        _periodText(
          context,
          'معرّف المستخدم الذي أدخل البند: $enteredBy',
          'Entered by user ID $enteredBy',
          'Saisi par l’identifiant utilisateur $enteredBy',
        ),
      );
    }
    return labels.join(' · ');
  }

  String _componentBatchLimitError(BuildContext context) => _periodText(
    context,
    'يمكن إدخال 500 بنداً كحد أقصى في العملية الواحدة.',
    'A single import can contain at most 500 entries.',
    'Une importation peut contenir au maximum 500 lignes.',
  );

  String _absenceBasisLabel(BuildContext context, String basis) =>
      switch (basis) {
        'scheduled_workday' => _periodText(
          context,
          'أيام العمل المجدولة',
          'Scheduled workdays',
          'Jours de travail prévus',
        ),
        'calendar_day' => _periodText(
          context,
          'أيام التقويم',
          'Calendar days',
          'Jours calendaires',
        ),
        _ => basis,
      };

  String _payrollLineLabel(BuildContext context, String code) => switch (code) {
    'absence_deduction' => _periodText(
      context,
      'حسم الغياب',
      'Absence deduction',
      'Retenue pour absence',
    ),
    'lateness_deduction' => _periodText(
      context,
      'حسم التأخير',
      'Lateness deduction',
      'Retenue pour retard',
    ),
    'early_departure_deduction' => _periodText(
      context,
      'حسم المغادرة المبكرة',
      'Early-departure deduction',
      'Retenue pour départ anticipé',
    ),
    'nssf_employee_contribution' => _periodText(
      context,
      'حسم اشتراك الموظف بالضمان',
      'Employee NSSF contribution',
      'Cotisation NSSF du salarié',
    ),
    'employer_nssf_contribution' => _periodText(
      context,
      'مساهمة صاحب العمل بالضمان',
      'Employer NSSF contribution',
      'Cotisation NSSF de l’employeur',
    ),
    _ => code,
  };

  String _payrollCalculationMethod(
    BuildContext context,
    Object? method,
  ) => switch (method) {
    'contract_salary_periodized_v1' => _periodText(
      context,
      'قيمة العقد بعد تحويلها إلى فترة الرواتب وتناسب الجزء المؤهل عند الحاجة.',
      'Contract salary normalized to the payroll period, with partial-period proration when applicable.',
      'Salaire du contrat ajusté à la période de paie, avec prorata partiel si nécessaire.',
    ),
    'hourly_rate_times_eligible_minutes_v1' => _periodText(
      context,
      'الأجر بالساعة × دقائق العمل المؤهلة ÷ 60.',
      'Hourly rate × eligible attendance minutes ÷ 60.',
      'Taux horaire × minutes de présence admissibles ÷ 60.',
    ),
    'daily_rate_times_eligible_days_v1' => _periodText(
      context,
      'الأجر اليومي × أيام العمل المؤهلة.',
      'Daily rate × eligible workdays.',
      'Taux journalier × jours travaillés admissibles.',
    ),
    'allowance_basis_and_proration_v1' => _periodText(
      context,
      'قيمة البدل حسب أساسه المسجل، مع تناسب الفترة إذا كان شهرياً.',
      'Allowance amount using its recorded basis, prorated for the period when monthly.',
      'Montant de l’indemnité selon sa base enregistrée, proratisé si mensuel.',
    ),
    'approved_overtime_rate_and_factor_v1' => _periodText(
      context,
      'دقائق الإضافي المعتمدة × أجر الأساس ÷ دقائق الدوام المطلوبة × معامل الموافقة.',
      'Approved overtime minutes × base pay ÷ required work minutes × approved factor.',
      'Minutes supplémentaires approuvées × salaire de base ÷ minutes requises × facteur approuvé.',
    ),
    'night_policy_rate_times_minutes_v1' => _periodText(
      context,
      'سعر الساعة المحدد في سياسة الليل × دقائق العمل الليلي ÷ 60.',
      'Night-policy hourly rate × recorded night-work minutes ÷ 60.',
      'Taux horaire de nuit × minutes de travail de nuit enregistrées ÷ 60.',
    ),
    'absence_policy_salary_proration_v1' => _periodText(
      context,
      'الراتب المؤهل × أيام الغياب ÷ أيام أساس الحسم المعتمدة.',
      'Eligible salary × absence days ÷ days in the approved deduction basis.',
      'Salaire admissible × jours d’absence ÷ jours de la base approuvée.',
    ),
    'lateness_policy_scheduled_minutes_v1' => _periodText(
      context,
      'الراتب المؤهل × دقائق التأخير ÷ دقائق الدوام المجدولة.',
      'Eligible salary × late minutes ÷ scheduled work minutes.',
      'Salaire admissible × minutes de retard ÷ minutes de travail prévues.',
    ),
    'early_departure_policy_scheduled_minutes_v1' => _periodText(
      context,
      'الراتب المؤهل × دقائق المغادرة المبكرة ÷ دقائق الدوام المجدولة.',
      'Eligible salary × early-departure minutes ÷ scheduled work minutes.',
      'Salaire admissible × minutes de départ anticipé ÷ minutes prévues.',
    ),
    'approved_leave_policy_salary_proration_v1' => _periodText(
      context,
      'الراتب × نسبة الجزء غير المدفوع × وحدات الإجازة ÷ وحدات الفترة، وفق السياسة المعتمدة.',
      'Salary × unpaid share × leave units ÷ period units, using the approved leave policy.',
      'Salaire × part non payée × unités de congé ÷ unités de période, selon la règle approuvée.',
    ),
    'approved_nssf_policy_v1' => _periodText(
      context,
      'الأجر الخاضع بعد تطبيق النسبة والسقف في سياسة الضمان المعتمدة.',
      'Eligible wages after applying the rate and cap in the approved NSSF policy.',
      'Salaire admissible après application du taux et du plafond NSSF approuvés.',
    ),
    'approved_nssf_employer_policy_v1' => _periodText(
      context,
      'الأجر الخاضع × نسبة صاحب العمل المسجلة في سياسة الضمان المعتمدة.',
      'Eligible wages × the employer rate recorded in the approved NSSF policy.',
      'Salaire admissible × le taux employeur enregistré dans la règle NSSF approuvée.',
    ),
    'income_tax_policy_with_historical_fx_v1' => _periodText(
      context,
      'احتساب سياسة الضريبة المحفوظة مع سعر الصرف التاريخي المسجل لهذه الفترة.',
      'Saved income-tax policy applied with the historical exchange rate recorded for this period.',
      'Règle fiscale enregistrée appliquée avec le taux de change historique de la période.',
    ),
    'scheduled_installment_exact_amount_v1' => _periodText(
      context,
      'قيمة القسط المجدول المسجلة كما هي.',
      'Exact scheduled installment amount.',
      'Montant exact de l’échéance enregistrée.',
    ),
    'recorded_input_exact_amount_v1' => _periodText(
      context,
      'المبلغ المدخل أو المستورد محفوظ كما هو من السجل المرتبط.',
      'Exact amount recorded or imported from the linked input record.',
      'Montant exact saisi ou importé depuis l’enregistrement lié.',
    ),
    'source_linked_amount_v1' => _periodText(
      context,
      'المبلغ محفوظ من مصدره المرتبط دون قاعدة إضافية مسجلة.',
      'Amount copied from its linked source; no additional formula is recorded.',
      'Montant repris de sa source liée, sans autre formule enregistrée.',
    ),
    _ => _periodText(
      context,
      'طريقة الاحتساب غير محفوظة في هذا السجل التاريخي.',
      'Calculation method was not recorded for this historical line.',
      'La méthode de calcul n’a pas été enregistrée pour cette ligne historique.',
    ),
  };

  String _operationId() {
    final bytes = List<int>.generate(16, (_) => _random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final value = bytes
        .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
        .join();
    return '${value.substring(0, 8)}-${value.substring(8, 12)}-${value.substring(12, 16)}-${value.substring(16, 20)}-${value.substring(20)}';
  }

  Future<void> _load() async {
    final token = ref.read(sessionProvider);
    if (token == null) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final client = ref.read(hostProvider);
      final results = await Future.wait([
        client.companyPayrollPeriods(
          token,
          widget.company.id,
          limit: _payrollHistoryPageSize,
        ),
        client.companyNightShiftAllowancePolicies(token, widget.company.id),
        client.companyAbsenceDeductionPolicies(token, widget.company.id),
        client.companyLatenessDeductionPolicies(token, widget.company.id),
        client.companyEarlyDepartureDeductionPolicies(token, widget.company.id),
        client.companyNssfDeductionPolicies(token, widget.company.id),
        client.companyPayrollIncomeTaxPolicies(token, widget.company.id),
        client.companyPayrollTaxFxRates(
          token,
          widget.company.id,
          _taxFxMonth == null
              ? '${_date(DateTime.now()).substring(0, 7)}-01'
              : _date(_taxFxMonth!),
        ),
      ]);
      if (mounted) {
        setState(() {
          _periods = results[0];
          _hasMorePeriods = _periods.length == _payrollHistoryPageSize;
          _nightPolicies = results[1];
          _absencePolicies = results[2];
          _latenessPolicies = results[3];
          _earlyDeparturePolicies = results[4];
          _nssfPolicies = results[5];
          _taxPolicies = results[6];
          _taxFxRates = results[7];
        });
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = _periodText(
            context,
            'تعذّر تحميل فترات الرواتب. تحقق من صلاحية البيانات الحساسة.',
            'Could not load payroll periods. Check sensitive-data access.',
            'Impossible de charger les périodes. Vérifiez votre autorisation.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _loadOlderPayrollPeriods() async {
    if (_loadingOlderPeriods || !_hasMorePeriods) return;
    final token = ref.read(sessionProvider);
    if (token == null) return;
    setState(() {
      _loadingOlderPeriods = true;
      _error = null;
    });
    try {
      final nextPage = await ref
          .read(hostProvider)
          .companyPayrollPeriods(
            token,
            widget.company.id,
            offset: _periods.length,
            limit: _payrollHistoryPageSize,
          );
      if (mounted) {
        setState(() {
          _periods = [..._periods, ...nextPage];
          _hasMorePeriods = nextPage.length == _payrollHistoryPageSize;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = _periodText(
            context,
            'تعذّر تحميل الفترات الأقدم.',
            'Could not load older payroll periods.',
            'Impossible de charger les périodes plus anciennes.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _loadingOlderPeriods = false);
    }
  }

  bool get _hasPeriodPreset =>
      _frequency == 'monthly' || _frequency == '28_to_27';

  void _setPeriodPreset(DateTime anchor) {
    if (_frequency == 'monthly') {
      _start = DateTime(anchor.year, anchor.month);
      _end = DateTime(anchor.year, anchor.month + 1, 0);
    } else {
      final month = anchor.day >= 28 ? anchor.month : anchor.month - 1;
      _start = DateTime(anchor.year, month, 28);
      _end = DateTime(anchor.year, month + 1, 27);
    }
    _startText.text = _date(_start!);
    _endText.text = _date(_end!);
  }

  Future<void> _pickDate({required bool start}) async {
    final first = DateTime(2000);
    final last = DateTime(2100, 12, 31);
    var current = (start ? _start : _end) ?? DateTime.now();
    // A derived cycle boundary can fall outside the selectable anchor dates.
    if (current.isBefore(first)) current = first;
    if (current.isAfter(last)) current = last;
    final selected = await showDatePicker(
      context: context,
      initialDate: current,
      firstDate: first,
      lastDate: last,
      helpText: _hasPeriodPreset
          ? _periodText(
              context,
              'اختر أي يوم في فترة الرواتب المطلوبة',
              'Select any day in the payroll period',
              'Sélectionnez un jour de la période de paie',
            )
          : null,
    );
    if (selected == null || !mounted) return;
    setState(() {
      final date = DateTime(selected.year, selected.month, selected.day);
      _periodError = null;
      if (_hasPeriodPreset) {
        _setPeriodPreset(date);
      } else if (start) {
        _start = date;
        _startText.text = _date(date);
      } else {
        _end = date;
        _endText.text = _date(date);
      }
    });
  }

  Future<void> _savePeriod() async {
    if (!_formKey.currentState!.validate()) return;
    final token = ref.read(sessionProvider);
    final starts = _start;
    final ends = _end;
    final frequency = _frequency;
    if (token == null || starts == null || ends == null || frequency == null) {
      setState(
        () => _periodError = _periodText(
          context,
          'الجلسة أو إعدادات الفترة المطلوبة غير متاحة.',
          'Session or required period values are missing.',
          'La session ou des paramètres requis sont manquants.',
        ),
      );
      return;
    }
    if (ends.isBefore(starts)) {
      setState(
        () => _periodError = _periodText(
          context,
          'تاريخ النهاية يجب ألا يسبق البداية.',
          'End date must be on or after the start date.',
          'La date de fin doit être égale ou postérieure à la date de début.',
        ),
      );
      return;
    }
    setState(() {
      _saving = true;
      _periodError = null;
    });
    try {
      await ref
          .read(hostProvider)
          .createCompanyPayrollPeriod(
            token,
            widget.company.id,
            operation: _operationId(),
            name: _name.text.trim(),
            frequency: frequency,
            startsOn: _date(starts),
            endsOn: _date(ends),
            salaryProrationBasis: _salaryProrationBasis,
          );
      if (!mounted) return;
      _name.clear();
      _startText.clear();
      _endText.clear();
      setState(() {
        _start = null;
        _end = null;
        _frequency = null;
        _salaryProrationBasis = null;
      });
      await _load();
    } catch (error) {
      if (mounted) {
        setState(() {
          _periodError = switch (error) {
            HostError(reason: ApiFailure.conflict, code: 'payroll_duplicate') =>
              _periodText(
                context,
                'فترة الرواتب هذه مسجلة مسبقاً.',
                'This payroll period already exists.',
                'Cette période de paie existe déjà.',
              ),
            HostError(reason: ApiFailure.conflict, code: 'payroll_conflict') =>
              _periodText(
                context,
                'تعذّر حفظ الفترة بسبب تعارض. تحقق من تداخل التواريخ مع فترة رواتب مسجلة.',
                'The server reported a conflict. Check the dates for an overlap with an existing payroll period.',
                'Le serveur a signalé un conflit. Vérifiez si les dates chevauchent une période de paie existante.',
              ),
            _ => _periodText(
              context,
              'تعذّر حفظ فترة الرواتب.',
              'Could not save the payroll period.',
              'Impossible d’enregistrer la période de paie.',
            ),
          };
        });
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _pickNightPolicyDate() async {
    final selected = await showDatePicker(
      context: context,
      initialDate: _nightPolicyDate ?? DateTime.now(),
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (selected == null || !mounted) return;
    setState(() {
      _nightPolicyDate = DateTime(selected.year, selected.month, selected.day);
      _nightPolicyDateText.text = _date(_nightPolicyDate!);
    });
  }

  Future<void> _saveNightPolicy() async {
    final token = ref.read(sessionProvider);
    final date = _nightPolicyDate;
    final lbp = _nightLbpRate.text.trim();
    final usd = _nightUsdRate.text.trim();
    final validRate = RegExp(r'^\d+(?:\.\d{1,2})?$');
    if (token == null ||
        date == null ||
        !validRate.hasMatch(lbp) ||
        !validRate.hasMatch(usd) ||
        RegExp(r'^0+(?:\.0+)?$').hasMatch(lbp) &&
            RegExp(r'^0+(?:\.0+)?$').hasMatch(usd)) {
      setState(
        () => _error = _periodText(
          context,
          'أدخل تاريخ السريان ومعدلاً موجباً صحيحاً بالليرة أو الدولار.',
          'Enter an effective date and a valid positive LBP or USD rate.',
          'Saisissez une date d’effet et un taux LBP ou USD positif valide.',
        ),
      );
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref
          .read(hostProvider)
          .configureCompanyNightShiftAllowancePolicy(
            token,
            widget.company.id,
            operation: _operationId(),
            effectiveFrom: _date(date),
            lbpPerHour: lbp,
            usdPerHour: usd,
          );
      _nightLbpRate.text = '0.00';
      _nightUsdRate.text = '0.00';
      await _load();
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = _periodText(
            context,
            'تعذّر حفظ السياسة. تحقق من الصلاحيات ومن عدم وجود سياسة بالتاريخ نفسه.',
            'Could not save the policy. Check permissions and that no policy uses this date.',
            'Impossible d’enregistrer la règle. Vérifiez les droits et l’absence de doublon à cette date.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _pickAbsencePolicyDate() async {
    final selected = await showDatePicker(
      context: context,
      initialDate: _absencePolicyDate ?? DateTime.now(),
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (selected == null || !mounted) return;
    setState(() {
      _absencePolicyDate = DateTime(
        selected.year,
        selected.month,
        selected.day,
      );
      _absencePolicyDateText.text = _date(_absencePolicyDate!);
    });
  }

  Future<void> _saveAbsencePolicy() async {
    final token = ref.read(sessionProvider);
    final date = _absencePolicyDate;
    if (token == null || date == null) {
      setState(
        () => _error = _periodText(
          context,
          'اختر تاريخ سريان سياسة حسم الغياب.',
          'Choose an effective date for the absence policy.',
          'Choisissez la date d’effet de la règle d’absence.',
        ),
      );
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref
          .read(hostProvider)
          .configureCompanyAbsenceDeductionPolicy(
            token,
            widget.company.id,
            operation: _operationId(),
            effectiveFrom: _date(date),
            basis: _absencePolicyBasis,
          );
      await _load();
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = _periodText(
            context,
            'تعذّر حفظ السياسة. تحقق من الصلاحيات ومن عدم وجود سياسة بالتاريخ نفسه.',
            'Could not save the policy. Check permissions and for a duplicate effective date.',
            'Impossible d’enregistrer la règle. Vérifiez les droits et les doublons de date.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _pickLatenessPolicyDate() async {
    final selected = await showDatePicker(
      context: context,
      initialDate: _latenessPolicyDate ?? DateTime.now(),
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (selected == null || !mounted) return;
    setState(() {
      _latenessPolicyDate = DateTime(
        selected.year,
        selected.month,
        selected.day,
      );
      _latenessPolicyDateText.text = _date(_latenessPolicyDate!);
    });
  }

  Future<void> _saveLatenessPolicy() async {
    final token = ref.read(sessionProvider);
    final date = _latenessPolicyDate;
    if (token == null || date == null) {
      setState(
        () => _error = _periodText(
          context,
          'اختر تاريخ سريان سياسة حسم التأخير.',
          'Choose an effective date for the lateness policy.',
          'Choisissez la date d’effet de la règle de retard.',
        ),
      );
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref
          .read(hostProvider)
          .configureCompanyLatenessDeductionPolicy(
            token,
            widget.company.id,
            operation: _operationId(),
            effectiveFrom: _date(date),
          );
      await _load();
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = _periodText(
            context,
            'تعذّر حفظ السياسة. تحقق من الصلاحيات ومن عدم وجود سياسة بالتاريخ نفسه.',
            'Could not save the policy. Check permissions and for a duplicate effective date.',
            'Impossible d’enregistrer la règle. Vérifiez les droits et les doublons de date.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _pickEarlyDeparturePolicyDate() async {
    final selected = await showDatePicker(
      context: context,
      initialDate: _earlyDeparturePolicyDate ?? DateTime.now(),
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (selected == null || !mounted) return;
    setState(() {
      _earlyDeparturePolicyDate = DateTime(
        selected.year,
        selected.month,
        selected.day,
      );
      _earlyDeparturePolicyDateText.text = _date(_earlyDeparturePolicyDate!);
    });
  }

  Future<void> _saveEarlyDeparturePolicy() async {
    final token = ref.read(sessionProvider);
    final date = _earlyDeparturePolicyDate;
    if (token == null || date == null) {
      setState(
        () => _error = _periodText(
          context,
          'اختر تاريخ سريان سياسة حسم المغادرة المبكرة.',
          'Choose an effective date for the early-departure policy.',
          'Choisissez la date d’effet de la règle de départ anticipé.',
        ),
      );
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref
          .read(hostProvider)
          .configureCompanyEarlyDepartureDeductionPolicy(
            token,
            widget.company.id,
            operation: _operationId(),
            effectiveFrom: _date(date),
          );
      await _load();
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = _periodText(
            context,
            'تعذّر حفظ السياسة. تحقق من الصلاحيات ومن عدم وجود سياسة بالتاريخ نفسه.',
            'Could not save the policy. Check permissions and for a duplicate effective date.',
            'Impossible d’enregistrer la règle. Vérifiez les droits et les doublons de date.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _pickNssfDate({required bool reviewed}) async {
    final current = reviewed ? _nssfReviewedDate : _nssfPolicyDate;
    final selected = await showDatePicker(
      context: context,
      initialDate: current ?? DateTime.now(),
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (selected == null || !mounted) return;
    final value = DateTime(selected.year, selected.month, selected.day);
    setState(() {
      if (reviewed) {
        _nssfReviewedDate = value;
        _nssfReviewedDateText.text = _date(value);
      } else {
        _nssfPolicyDate = value;
        _nssfPolicyDateText.text = _date(value);
      }
    });
  }

  Future<void> _saveNssfPolicy() async {
    if (!widget.company.canManage) return;
    final token = ref.read(sessionProvider);
    final effective = _nssfPolicyDate;
    final reviewed = _nssfReviewedDate;
    final currency = _nssfCurrency.text.trim().toUpperCase();
    final rateText = _nssfEmployeeRate.text.trim();
    final employerRateText = _nssfEmployerRate.text.trim();
    final capText = _nssfWageCap.text.trim();
    final rateMatch = RegExp(
      r'^(\d{1,3})(?:\.(\d{1,2}))?$',
    ).firstMatch(rateText);
    final employerRateMatch = employerRateText.isEmpty
        ? null
        : RegExp(r'^(\d{1,3})(?:\.(\d{1,2}))?$').firstMatch(employerRateText);
    final codes =
        _nssfEligibleCodes.text
            .split(',')
            .map((code) => code.trim())
            .where((code) => code.isNotEmpty)
            .toSet()
            .toList()
          ..sort();
    if (token == null ||
        effective == null ||
        reviewed == null ||
        !RegExp(r'^[A-Z]{3}$').hasMatch(currency) ||
        rateMatch == null ||
        (employerRateText.isNotEmpty && employerRateMatch == null) ||
        (capText.isNotEmpty &&
            !RegExp(r'^\d{1,15}(?:\.\d{1,2})?$').hasMatch(capText)) ||
        codes.isEmpty ||
        codes.any(
          (code) => !RegExp(r'^[a-z][a-z0-9_]{0,79}$').hasMatch(code),
        ) ||
        _nssfLegalReference.text.trim().isEmpty ||
        !_nssfLegalSourceUrl.text.trim().startsWith('https://')) {
      setState(
        () => _error = _periodText(
          context,
          'أدخل العملة والنسبة والسريان ومصدر قانوني HTTPS وتاريخ مراجعة، واختر رموز الأجور الخاضعة.',
          'Enter currency, rate, dates, an HTTPS legal source, and eligible earning codes.',
          'Saisissez la devise, le taux, les dates, une source HTTPS et les codes de gains concernés.',
        ),
      );
      return;
    }
    final wholeRate = int.parse(rateMatch.group(1)!);
    final fractionalRate = int.parse(
      (rateMatch.group(2) ?? '').padRight(2, '0'),
    );
    final employerWholeRate = employerRateMatch == null
        ? null
        : int.parse(employerRateMatch.group(1)!);
    final employerFractionalRate = employerRateMatch == null
        ? 0
        : int.parse((employerRateMatch.group(2) ?? '').padRight(2, '0'));
    if (wholeRate > 100 ||
        (wholeRate == 100 && fractionalRate > 0) ||
        (employerWholeRate != null &&
            (employerWholeRate > 100 ||
                (employerWholeRate == 100 && employerFractionalRate > 0))) ||
        (capText.isNotEmpty && RegExp(r'^0+(?:\.0+)?$').hasMatch(capText))) {
      setState(
        () => _error = _periodText(
          context,
          'تحقق من النسبة (0–100%) وسقف الأجر الموجب.',
          'Check that the rate is from 0–100% and the wage cap is positive.',
          'Vérifiez que le taux est entre 0 et 100 % et que le plafond est positif.',
        ),
      );
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref
          .read(hostProvider)
          .configureCompanyNssfDeductionPolicy(
            token,
            widget.company.id,
            operation: _operationId(),
            effectiveFrom: _date(effective),
            currency: currency,
            employeeRateBasisPoints: wholeRate * 100 + fractionalRate,
            employerRateBasisPoints: employerWholeRate == null
                ? null
                : employerWholeRate * 100 + employerFractionalRate,
            wageBaseCap: capText.isEmpty ? null : capText,
            eligibleEarningCodes: codes,
            legalReference: _nssfLegalReference.text.trim(),
            legalSourceUrl: _nssfLegalSourceUrl.text.trim(),
            legalReviewedOn: _date(reviewed),
          );
      _nssfEmployeeRate.clear();
      _nssfEmployerRate.clear();
      _nssfWageCap.clear();
      _nssfEligibleCodes.clear();
      _nssfLegalReference.clear();
      _nssfLegalSourceUrl.clear();
      await _load();
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = _periodText(
            context,
            'تعذّر حفظ سياسة الضمان. تحقق من الصلاحيات ومن عدم تكرار تاريخ السريان والعملة.',
            'Could not save the NSSF policy. Check permissions and for a duplicate effective date and currency.',
            'Impossible d’enregistrer la règle NSSF. Vérifiez les droits et l’absence de doublon date/devise.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _pickTaxDate(String field) async {
    final current = switch (field) {
      'effective' => _taxPolicyDate,
      'fx_month' => _taxFxMonth,
      _ => _taxReviewedDate,
    };
    final selected = await showDatePicker(
      context: context,
      initialDate: current ?? DateTime.now(),
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (selected == null || !mounted) return;
    final value = DateTime(selected.year, selected.month, selected.day);
    setState(() {
      switch (field) {
        case 'effective':
          _taxPolicyDate = value;
          _taxPolicyDateText.text = _date(value);
        case 'fx_month':
          _taxFxMonth = DateTime(value.year, value.month);
          _taxFxMonthText.text = _date(_taxFxMonth!);
        default:
          _taxReviewedDate = value;
          _taxReviewedDateText.text = _date(value);
      }
    });
  }

  int? _taxMoneyMinor(String text) {
    final match = RegExp(
      r'^(\d{1,15})(?:\.(\d{1,2}))?$',
    ).firstMatch(text.trim());
    if (match == null) return null;
    return int.tryParse(match.group(1)!) == null
        ? null
        : int.tryParse(
            '${match.group(1)}${(match.group(2) ?? '').padRight(2, '0')}',
          );
  }

  List<Map<String, Object?>>? _parseTaxBrackets() {
    final lines = _taxBrackets.text
        .split(RegExp(r'[\r\n;]+'))
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .toList();
    if (lines.isEmpty || lines.length > 20) return null;
    final result = <Map<String, Object?>>[];
    var previousUpperBound = 0;
    for (var i = 0; i < lines.length; i++) {
      final parts = lines[i].split(':');
      if (parts.length != 2) return null;
      final rateMatch = RegExp(
        r'^(\d{1,3})(?:\.(\d{1,2}))?$',
      ).firstMatch(parts[1].trim());
      if (rateMatch == null) return null;
      final rateWhole = int.parse(rateMatch.group(1)!);
      final rateFraction = int.parse(
        (rateMatch.group(2) ?? '').padRight(2, '0'),
      );
      final rate = rateWhole * 100 + rateFraction;
      final upperText = parts[0].trim();
      final isLast = i == lines.length - 1;
      if (rate > 10000 || (upperText == '*') != isLast) return null;
      final upper = upperText == '*' ? null : _taxMoneyMinor(upperText);
      if (upperText != '*' && upper == null) return null;
      if (upper != null) {
        if (upper <= previousUpperBound) return null;
        previousUpperBound = upper;
      }
      result.add({
        'annual_upper_bound_minor': upper,
        'rate_basis_points': rate,
      });
    }
    return result;
  }

  int? _parseTaxRateBasisPoints(String text) {
    final match = RegExp(
      r'^(\d{1,3})(?:\.(\d{1,2}))?$',
    ).firstMatch(text.trim());
    if (match == null) return null;
    final whole = int.parse(match.group(1)!);
    final fraction = int.parse((match.group(2) ?? '').padRight(2, '0'));
    final rate = whole * 100 + fraction;
    return rate <= 10000 ? rate : null;
  }

  Future<void> _saveTaxPolicy() async {
    if (!widget.company.canManage) return;
    final token = ref.read(sessionProvider);
    final effective = _taxPolicyDate;
    final reviewed = _taxReviewedDate;
    final brackets = _parseTaxBrackets();
    if (brackets == null) {
      setState(
        () => _error = _periodText(
          context,
          'تحقق من شرائح الضريبة: يجب أن تكون الحدود السنوية موجبة ومتزايدة بالترتيب، مع استخدام * للحد الأخير فقط.',
          'Check the tax bands: annual limits must be positive and strictly increasing, with * used only for the final limit.',
          'Vérifiez les tranches : les limites annuelles doivent être positives et strictement croissantes, avec * uniquement pour la dernière limite.',
        ),
      );
      return;
    }
    final codes =
        _taxEligibleCodes.text
            .split(',')
            .map((code) => code.trim())
            .where((code) => code.isNotEmpty)
            .toSet()
            .toList()
          ..sort();
    final exemptCodes =
        _taxExemptCodes.text
            .split(',')
            .map((code) => code.trim())
            .where((code) => code.isNotEmpty)
            .toSet()
            .toList()
          ..sort();
    final personal = _taxMoneyMinor(_taxPersonalAllowance.text);
    final spouse = _taxMoneyMinor(_taxSpouseAllowance.text);
    final child = _taxMoneyMinor(_taxChildAllowance.text);
    final daily = _taxMoneyMinor(_taxDailyAllowance.text);
    final pieceworkRateText = _taxPieceworkRate.text.trim();
    final pieceworkRate = pieceworkRateText.isEmpty
        ? null
        : _parseTaxRateBasisPoints(pieceworkRateText);
    final sourceUrl = _taxLegalSource.text.trim();
    if (token == null ||
        effective == null ||
        reviewed == null ||
        codes.isEmpty ||
        codes.any(
          (code) => !RegExp(r'^[a-z][a-z0-9_]{0,79}$').hasMatch(code),
        ) ||
        exemptCodes.any(
          (code) => !RegExp(r'^[a-z][a-z0-9_]{0,79}$').hasMatch(code),
        ) ||
        codes.toSet().intersection(exemptCodes.toSet()).isNotEmpty ||
        personal == null ||
        spouse == null ||
        child == null ||
        daily == null ||
        (pieceworkRateText.isNotEmpty && pieceworkRate == null) ||
        _taxLegalReference.text.trim().isEmpty ||
        !sourceUrl.startsWith('https://')) {
      setState(
        () => _error = _periodText(
          context,
          'أدخل الشرائح بالترتيب، وآخر حد *، ورموز الأجور والبدلات ومصدر HTTPS وتاريخ المراجعة.',
          'Enter ordered tax bands (use * for the last limit), earning codes, allowances, an HTTPS source and review date.',
          'Saisissez les tranches dans l’ordre (* pour la dernière), codes, abattements, source HTTPS et date de révision.',
        ),
      );
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref
          .read(hostProvider)
          .configureCompanyPayrollIncomeTaxPolicy(
            token,
            widget.company.id,
            operation: _operationId(),
            policy: {
              'effective_from': _date(effective),
              'eligible_earning_codes': codes,
              'exempt_earning_codes': exemptCodes,
              'annual_brackets': brackets,
              'annual_personal_deduction_lbp_minor': personal,
              'annual_spouse_deduction_lbp_minor': spouse,
              'annual_child_deduction_lbp_minor': child,
              'daily_deduction_per_worked_day_lbp_minor': daily,
              'piecework_rate_basis_points': pieceworkRate,
              'legal_reference': _taxLegalReference.text.trim(),
              'legal_source_url': sourceUrl,
              'legal_reviewed_on': _date(reviewed),
            },
          );
      await _load();
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = _periodText(
            context,
            'تعذّر حفظ سياسة الضريبة. تحقق من التواريخ وعدم تكرار تاريخ السريان.',
            'Could not save the tax policy. Check dates and duplicate effective dates.',
            'Impossible d’enregistrer la règle fiscale. Vérifiez les dates et les doublons.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _saveTaxFxRate() async {
    if (!widget.company.canManage) return;
    final token = ref.read(sessionProvider);
    final month = _taxFxMonth ?? DateTime.now();
    final reviewed = _taxFxReviewedDate;
    final currency = _taxFxCurrency.text.trim().toUpperCase();
    final ratio = RegExp(
      r'^(\d{1,18})\s*/\s*(\d{1,18})$',
    ).firstMatch(_taxFxRatio.text.trim());
    final numerator = ratio == null ? null : int.tryParse(ratio.group(1)!);
    final denominator = ratio == null ? null : int.tryParse(ratio.group(2)!);
    final sourceUrl = _taxFxSource.text.trim();
    if (token == null ||
        reviewed == null ||
        numerator == null ||
        denominator == null ||
        !RegExp(r'^[A-Z]{3}$').hasMatch(currency) ||
        currency == 'LBP' ||
        numerator <= 0 ||
        denominator <= 0 ||
        _taxFxReference.text.trim().isEmpty ||
        !sourceUrl.startsWith('https://')) {
      setState(
        () => _error = _periodText(
          context,
          'أدخل شهر السعر والعملة ونسبة الليرة لكل وحدة ككسر موجب، مع المصدر وتاريخ المراجعة.',
          'Enter the rate month, currency, a positive LBP-per-unit ratio, source and review date.',
          'Saisissez le mois, la devise, le rapport positif LBP par unité, la source et la date de révision.',
        ),
      );
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref
          .read(hostProvider)
          .configureCompanyPayrollTaxFxRate(
            token,
            widget.company.id,
            operation: _operationId(),
            rate: {
              'tax_month': _date(DateTime(month.year, month.month)),
              'currency': currency,
              'lbp_per_currency_unit_numerator': numerator,
              'lbp_per_currency_unit_denominator': denominator,
              'rate_source_reference': _taxFxReference.text.trim(),
              'rate_source_url': sourceUrl,
              'reviewed_on': _date(reviewed),
            },
          );
      _taxFxRates = await ref
          .read(hostProvider)
          .companyPayrollTaxFxRates(
            token,
            widget.company.id,
            _date(DateTime(month.year, month.month)),
          );
      if (mounted) setState(() {});
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = _periodText(
            context,
            'تعذّر حفظ سعر الصرف. تحقق من عدم تكرار العملة والشهر.',
            'Could not save the FX rate. Check for a duplicate currency/month.',
            'Impossible d’enregistrer le taux. Vérifiez le doublon devise/mois.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _loadRuns(String period) async {
    if (_loadingRuns.contains(period)) return;
    final token = ref.read(sessionProvider);
    if (token == null) return;
    setState(() => _loadingRuns.add(period));
    try {
      final runs = await ref
          .read(hostProvider)
          .companyPayrollRuns(token, widget.company.id, period);
      if (mounted) setState(() => _runs[period] = runs);
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = _periodText(
            context,
            'تعذّر تحميل تشغيلات الفترة.',
            'Could not load runs for this period.',
            'Impossible de charger les traitements de cette période.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _loadingRuns.remove(period));
    }
  }

  Future<void> _createDraft(String period) async {
    final token = ref.read(sessionProvider);
    if (token == null) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref
          .read(hostProvider)
          .createCompanyPayrollDraftRun(
            token,
            widget.company.id,
            period,
            operation: _operationId(),
          );
      await _loadRuns(period);
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = _periodText(
            context,
            'تعذّر إنشاء المسودة.',
            'Could not create the draft run.',
            'Impossible de créer le brouillon.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _loadRunDetails(String period, String run) async {
    if (_loadingDetails.contains(run) || _runDetails.containsKey(run)) return;
    final token = ref.read(sessionProvider);
    if (token == null) return;
    setState(() => _loadingDetails.add(run));
    try {
      final details = await ref
          .read(hostProvider)
          .companyPayrollRunDetails(token, widget.company.id, period, run);
      if (mounted) setState(() => _runDetails[run] = details);
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = _periodText(
            context,
            'تعذّر تحميل تفاصيل مسودة الراتب.',
            'Could not load payroll run details.',
            'Impossible de charger le détail du traitement.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _loadingDetails.remove(run));
    }
  }

  Future<Map<String, dynamic>> _detailsForComparison({
    required String periodId,
    required String runId,
  }) async {
    final cached = _runDetails[runId];
    if (cached != null) return cached;
    final token = ref.read(sessionProvider);
    if (token == null) throw const FormatException('Session expired');
    return ref
        .read(hostProvider)
        .companyPayrollRunDetails(token, widget.company.id, periodId, runId);
  }

  Future<void> _selectRunForComparison(
    Map<String, dynamic> period,
    Map<String, dynamic> run,
  ) async {
    const comparableStatuses = {
      'calculation',
      'review',
      'approval',
      'locked',
      'paid',
      'accounting_exported',
    };
    final status = run['status'] as String? ?? '';
    if (!comparableStatuses.contains(status)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _periodText(
              context,
              'تُقارن التشغيلات المحسوبة والخالية من أخطاء التحقق فقط.',
              'Only calculated runs without validation issues can be compared.',
              'Seuls les traitements calculés sans erreurs peuvent être comparés.',
            ),
          ),
        ),
      );
      return;
    }
    final selection = (
      periodId: period['id'] as String,
      label:
          '${period['name']} · ${period['starts_on']} — ${period['ends_on']} · '
          '${_periodText(context, 'تشغيل', 'Run', 'Traitement')} ${run['run_number']}',
      runId: run['id'] as String,
      status: status,
    );
    final first = _comparisonSelection;
    if (first == null) {
      setState(() => _comparisonSelection = selection);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _periodText(
              context,
              'تم اختيار الفترة الأولى. اختر تشغيلاً من فترة أخرى.',
              'First period selected. Choose a run from another period.',
              'Première période sélectionnée. Choisissez un traitement d’une autre période.',
            ),
          ),
        ),
      );
      return;
    }
    if (first.runId == selection.runId) {
      setState(() => _comparisonSelection = null);
      return;
    }
    if (first.periodId == selection.periodId) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _periodText(
              context,
              'اختر فترة رواتب مختلفة للمقارنة.',
              'Choose a different payroll period for comparison.',
              'Choisissez une autre période de paie.',
            ),
          ),
        ),
      );
      return;
    }
    setState(() => _comparingRuns.add(selection.runId));
    try {
      final before = await _detailsForComparison(
        periodId: first.periodId,
        runId: first.runId,
      );
      final after = await _detailsForComparison(
        periodId: selection.periodId,
        runId: selection.runId,
      );
      final rows = comparePayrollRunDetails(before, after);
      if (!mounted) return;
      setState(() => _comparisonSelection = null);
      await showDialog<void>(
        context: context,
        builder: (_) => PayrollRunComparisonDialog(
          beforeLabel: first.label,
          afterLabel: selection.label,
          rows: rows,
        ),
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _periodText(
                context,
                'تعذّرت المقارنة. تأكد من اكتمال الاحتساب وخلو التشغيلين من الأخطاء.',
                'Comparison failed. Confirm both runs are fully calculated without issues.',
                'La comparaison a échoué. Vérifiez que les deux traitements sont calculés et sans erreur.',
              ),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _comparingRuns.remove(selection.runId));
    }
  }

  Future<void> _calculateRun(String period, String run) async {
    final token = ref.read(sessionProvider);
    if (token == null) return;
    setState(() {
      _calculatingRuns.add(run);
      _error = null;
    });
    try {
      await ref
          .read(hostProvider)
          .calculateCompanyPayrollRun(
            token,
            widget.company.id,
            period,
            run,
            operation: _operationId(),
          );
      _runDetails.remove(run);
      await _loadRunDetails(period, run);
      await _loadRuns(period);
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = _periodText(
            context,
            'تعذّر احتساب الرواتب. راجع الفترة والعقود المعتمدة. ',
            'Could not calculate payroll. Check the period and approved contracts.',
            'Impossible de calculer la paie. Vérifiez la période et les contrats approuvés.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _calculatingRuns.remove(run));
    }
  }

  Future<void> _recalculateRun(
    String period,
    String run,
    Map<String, dynamic> details,
  ) async {
    final employees = <String, String>{};
    for (final raw in details['attendance'] as List? ?? const []) {
      if (raw is Map && raw['employee_id'] is String) {
        employees[raw['employee_id'] as String] =
            raw['employee_no']?.toString() ?? '';
      }
    }
    for (final raw in details['issues'] as List? ?? const []) {
      if (raw is Map && raw['employee_id'] is String) {
        employees.putIfAbsent(
          raw['employee_id'] as String,
          () => raw['employee_no']?.toString() ?? '',
        );
      }
    }
    final sortedEmployees = employees.entries.toList()
      ..sort((a, b) => a.value.compareTo(b.value));
    if (sortedEmployees.isEmpty) return;
    final selected = await showDialog<List<String>>(
      context: context,
      builder: (context) {
        final selectedIds = <String>{};
        return StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            title: Text(
              _periodText(
                context,
                'إعادة احتساب موظف أو مجموعة',
                'Recalculate employee or group',
                'Recalculer un ou plusieurs employés',
              ),
            ),
            content: SizedBox(
              width: 420,
              height: 360,
              child: Column(
                children: [
                  Text(
                    _periodText(
                      context,
                      'اختر موظفاً واحداً أو أكثر. سيتم تحديث نتائج المختارين فقط.',
                      'Select one or more employees. Only their results will be refreshed.',
                      'Sélectionnez un ou plusieurs employés. Seuls leurs résultats seront actualisés.',
                    ),
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: ListView.builder(
                      itemCount: sortedEmployees.length,
                      itemBuilder: (context, index) {
                        final entry = sortedEmployees[index];
                        return CheckboxListTile(
                          key: ValueKey(
                            'payroll-recalculate-employee-${entry.key}',
                          ),
                          dense: true,
                          value: selectedIds.contains(entry.key),
                          title: Text(
                            entry.value.isEmpty ? entry.key : entry.value,
                          ),
                          onChanged: (value) => setDialogState(() {
                            if (value == true) {
                              if (selectedIds.length < 100) {
                                selectedIds.add(entry.key);
                              }
                            } else {
                              selectedIds.remove(entry.key);
                            }
                          }),
                        );
                      },
                    ),
                  ),
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: Text('${selectedIds.length} / 100'),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(_periodText(context, 'إلغاء', 'Cancel', 'Annuler')),
              ),
              FilledButton(
                key: ValueKey('payroll-recalculate-submit-$run'),
                onPressed: selectedIds.isEmpty
                    ? null
                    : () =>
                          Navigator.pop(context, selectedIds.toList()..sort()),
                child: Text(
                  _periodText(
                    context,
                    'إعادة الاحتساب',
                    'Recalculate',
                    'Recalculer',
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
    if (selected == null || selected.isEmpty) return;
    final token = ref.read(sessionProvider);
    if (token == null) return;
    setState(() {
      _calculatingRuns.add(run);
      _error = null;
    });
    try {
      await ref
          .read(hostProvider)
          .recalculateCompanyPayrollEmployees(
            token,
            widget.company.id,
            period,
            run,
            selected,
            operation: _operationId(),
          );
      _runDetails.remove(run);
      await _loadRunDetails(period, run);
      await _loadRuns(period);
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = _periodText(
            context,
            'تعذّرت إعادة الاحتساب. تأكد أن التشغيل ما زال في مرحلة الحساب أو التحقق.',
            'Recalculation failed. Confirm the run is still in calculation or validation.',
            'Le recalcul a échoué. Vérifiez que le traitement est en calcul ou validation.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _calculatingRuns.remove(run));
    }
  }

  Future<void> _createValidationRetry(String period, String run) async {
    final token = ref.read(sessionProvider);
    if (token == null) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref
          .read(hostProvider)
          .createCompanyPayrollValidationRetry(
            token,
            widget.company.id,
            period,
            run,
            operation: _operationId(),
          );
      await _loadRuns(period);
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = _periodText(
            context,
            'تعذّر إنشاء مسودة تصحيحية. راجع الصلاحيات وحالة التشغيل.',
            'Could not create a retry draft. Check permission and run status.',
            'Impossible de créer un nouveau brouillon. Vérifiez le statut et les droits.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _importAttendance(String period, String run) async {
    final token = ref.read(sessionProvider);
    if (token == null) return;
    setState(() {
      _importingRuns.add(run);
      _error = null;
    });
    try {
      await ref
          .read(hostProvider)
          .importCompanyPayrollAttendance(
            token,
            widget.company.id,
            period,
            run,
            operation: _operationId(),
          );
      _runDetails.remove(run);
      await _loadRunDetails(period, run);
      await _loadRuns(period);
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = _periodText(
            context,
            'تعذّر استيراد الحضور. تأكد من إقفال فترة حضور مطابقة لفترة الراتب.',
            'Could not import attendance. Close an attendance period matching the payroll dates first.',
            'Impossible d’importer les présences. Clôturez une période correspondant aux dates de paie.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _importingRuns.remove(run));
    }
  }

  Future<void> _importCommissions(
    String period,
    String run,
    List<Map<String, dynamic>> attendance,
  ) async {
    final token = ref.read(sessionProvider);
    if (token == null) return;
    if (attendance.isEmpty) {
      try {
        final details = await ref
            .read(hostProvider)
            .companyPayrollRunDetails(token, widget.company.id, period, run);
        attendance = List<Map<String, dynamic>>.from(
          details['attendance'] as List? ?? const [],
        );
      } catch (_) {
        if (mounted) {
          setState(
            () => _error = _periodText(
              context,
              'تعذّر تحميل قائمة الموظفين من الحضور المستورد.',
              'Could not load employees from imported attendance.',
              'Impossible de charger les employés depuis les présences importées.',
            ),
          );
        }
        return;
      }
    }
    if (attendance.isEmpty) return;
    if (!mounted) return;
    final amounts = <String, String>{};
    final currencies = <String, String>{};
    final references = <String, String>{};
    try {
      final entries = await showDialog<List<Map<String, String>>>(
        context: context,
        builder: (dialogContext) {
          String? inputError;
          return StatefulBuilder(
            builder: (context, setDialogState) => AlertDialog(
              title: Text(
                _periodText(
                  context,
                  'إدخال العمولات',
                  'Enter commissions',
                  'Saisir les commissions',
                ),
              ),
              content: SizedBox(
                width: 720,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _periodText(
                        context,
                        'أدخل المبلغ النهائي لكل موظف؛ اترك المبلغ فارغاً لمن لا توجد له عمولة. الدقة منزلتان عشريتان.',
                        'Enter the final amount per employee; leave blank when there is no commission. Amounts allow two decimal places.',
                        'Saisissez le montant final par employé ; laissez vide sans commission. Deux décimales sont acceptées.',
                      ),
                    ),
                    if (inputError != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          inputError!,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ),
                    Flexible(
                      child: ListView(
                        shrinkWrap: true,
                        children: [
                          for (final item in attendance)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 6),
                              child: Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  SizedBox(
                                    width: 110,
                                    child: Text('${item['employee_no']}'),
                                  ),
                                  SizedBox(
                                    width: 150,
                                    child: TextFormField(
                                      key: ValueKey(
                                        'payroll-commission-amount-${item['employee_id']}',
                                      ),
                                      initialValue:
                                          amounts[item['employee_id']] ?? '',
                                      onChanged: (value) =>
                                          amounts[item['employee_id']
                                                  as String] =
                                              value,
                                      keyboardType:
                                          const TextInputType.numberWithOptions(
                                            decimal: true,
                                          ),
                                      decoration: InputDecoration(
                                        labelText: _periodText(
                                          context,
                                          'المبلغ',
                                          'Amount',
                                          'Montant',
                                        ),
                                      ),
                                    ),
                                  ),
                                  SizedBox(
                                    width: 90,
                                    child: TextFormField(
                                      key: ValueKey(
                                        'payroll-commission-currency-${item['employee_id']}',
                                      ),
                                      initialValue:
                                          currencies[item['employee_id']] ??
                                          'USD',
                                      onChanged: (value) =>
                                          currencies[item['employee_id']
                                                  as String] =
                                              value,
                                      textCapitalization:
                                          TextCapitalization.characters,
                                      maxLength: 3,
                                      decoration: InputDecoration(
                                        labelText: _periodText(
                                          context,
                                          'العملة',
                                          'Currency',
                                          'Devise',
                                        ),
                                        counterText: '',
                                      ),
                                    ),
                                  ),
                                  SizedBox(
                                    width: 220,
                                    child: TextFormField(
                                      key: ValueKey(
                                        'payroll-commission-reference-${item['employee_id']}',
                                      ),
                                      initialValue:
                                          references[item['employee_id']] ?? '',
                                      onChanged: (value) =>
                                          references[item['employee_id']
                                                  as String] =
                                              value,
                                      maxLength: 120,
                                      decoration: InputDecoration(
                                        labelText: _periodText(
                                          context,
                                          'المرجع (اختياري)',
                                          'Reference (optional)',
                                          'Référence (facultatif)',
                                        ),
                                        counterText: '',
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: Text(
                    _periodText(context, 'إلغاء', 'Cancel', 'Annuler'),
                  ),
                ),
                FilledButton(
                  onPressed: () {
                    final result = <Map<String, String>>[];
                    for (final item in attendance) {
                      final id = item['employee_id'] as String;
                      final rawAmount = amounts[id]?.trim() ?? '';
                      if (rawAmount.isEmpty) continue;
                      if (!RegExp(
                        r'^\d{1,15}(?:\.\d{1,2})?$',
                      ).hasMatch(rawAmount)) {
                        setDialogState(
                          () => inputError = _periodText(
                            context,
                            'اكتب مبلغاً موجباً بمنزلتين عشريتين كحد أقصى.',
                            'Enter a positive amount with at most two decimal places.',
                            'Saisissez un montant positif avec deux décimales maximum.',
                          ),
                        );
                        return;
                      }
                      final currency = (currencies[id] ?? 'USD')
                          .trim()
                          .toUpperCase();
                      if (!RegExp(r'^[A-Z]{3}$').hasMatch(currency)) {
                        setDialogState(
                          () => inputError = _periodText(
                            context,
                            'رمز العملة يجب أن يكون ثلاثة أحرف.',
                            'Currency must be a three-letter code.',
                            'La devise doit être un code de trois lettres.',
                          ),
                        );
                        return;
                      }
                      final parts = rawAmount.split('.');
                      final minor =
                          BigInt.parse(parts[0]) * BigInt.from(100) +
                          BigInt.parse(
                            parts.length == 1 ? '0' : parts[1].padRight(2, '0'),
                          );
                      if (minor <= BigInt.zero ||
                          minor > BigInt.parse('9223372036854775807')) {
                        setDialogState(
                          () => inputError = _periodText(
                            context,
                            'المبلغ يجب أن يكون أكبر من صفر وضمن الحد المسموح.',
                            'Amount must be positive and within the supported limit.',
                            'Le montant doit être positif et dans la limite autorisée.',
                          ),
                        );
                        return;
                      }
                      result.add({
                        'employee_id': id,
                        'currency': currency,
                        'amount_minor': minor.toString(),
                        if ((references[id]?.trim() ?? '').isNotEmpty)
                          'external_reference': references[id]!.trim(),
                      });
                    }
                    if (result.length > 500) {
                      setDialogState(
                        () => inputError = _componentBatchLimitError(context),
                      );
                      return;
                    }
                    if (result.isEmpty) {
                      setDialogState(
                        () => inputError = _periodText(
                          context,
                          'أدخل عمولة واحدة على الأقل.',
                          'Enter at least one commission.',
                          'Saisissez au moins une commission.',
                        ),
                      );
                      return;
                    }
                    Navigator.pop(dialogContext, result);
                  },
                  child: Text(
                    _periodText(context, 'استيراد', 'Import', 'Importer'),
                  ),
                ),
              ],
            ),
          );
        },
      );
      if (entries == null || !mounted) return;
      await ref
          .read(hostProvider)
          .importCompanyPayrollCommissions(
            token,
            widget.company.id,
            period,
            run,
            entries,
            operation: _operationId(),
          );
      _runDetails.remove(run);
      await _loadRunDetails(period, run);
      await _loadRuns(period);
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = _periodText(
            context,
            'تعذّر استيراد العمولات. تأكد من حالة المسودة والمراجع والصلاحيات.',
            'Could not import commissions. Check draft status, references, and permissions.',
            'Impossible d’importer les commissions. Vérifiez le brouillon, les références et les droits.',
          ),
        );
      }
    }
  }

  Future<void> _importApprovedLegalDeductions(
    String period,
    String run,
    List<Map<String, dynamic>> attendance,
  ) async {
    final token = ref.read(sessionProvider);
    if (token == null) return;
    if (attendance.isEmpty) {
      try {
        final details = await ref
            .read(hostProvider)
            .companyPayrollRunDetails(token, widget.company.id, period, run);
        attendance = List<Map<String, dynamic>>.from(
          details['attendance'] as List? ?? const [],
        );
      } catch (_) {
        if (mounted) {
          setState(
            () => _error = _periodText(
              context,
              'تعذّر تحميل الموظفين من الحضور المستورد.',
              'Could not load employees from imported attendance.',
              'Impossible de charger les employés depuis les présences importées.',
            ),
          );
        }
        return;
      }
    }
    if (attendance.isEmpty || !mounted) return;
    final names = <String, String>{};
    final amounts = <String, String>{};
    final currencies = <String, String>{};
    final reasons = <String, String>{};
    final bases = <String, String>{};
    final approvals = <String, String>{};
    final source = TextEditingController();
    final reviewedOn = TextEditingController(text: _date(DateTime.now()));
    try {
      final entries = await showDialog<List<Map<String, String>>>(
        context: context,
        builder: (dialogContext) {
          String? inputError;
          return StatefulBuilder(
            builder: (context, setDialogState) => AlertDialog(
              title: Text(
                _periodText(
                  context,
                  'إدخال حسميات قانونية معتمدة',
                  'Enter approved legal deductions',
                  'Saisir les retenues légales approuvées',
                ),
              ),
              content: SizedBox(
                width: MediaQuery.sizeOf(context).width * 0.9,
                height: 610,
                child: Column(
                  children: [
                    Text(
                      _periodText(
                        context,
                        'أدخل فقط الحسم الذي لديه أساس قانوني وموافقة موثقة، وبالمبلغ الذي راجعه المسؤول. النظام يحفظ المصدر والموافقة ولا يحدد السقف القانوني. تفاصيل كل موظف محفوظة مشفّرة.',
                        'Enter only deductions with documented legal authority and approval, using the amount reviewed by the authorized person. The app records evidence but does not determine legal caps. Each employee’s details are encrypted.',
                        'Saisissez uniquement les retenues avec base légale et approbation documentées, au montant validé par le responsable. L’application conserve les preuves sans déterminer les plafonds légaux. Les détails individuels sont chiffrés.',
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          flex: 3,
                          child: TextField(
                            key: const ValueKey('payroll-legal-source-url'),
                            controller: source,
                            decoration: InputDecoration(
                              labelText: _periodText(
                                context,
                                'رابط المصدر القانوني HTTPS',
                                'Legal source HTTPS URL',
                                'URL HTTPS de la source légale',
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            key: const ValueKey('payroll-legal-reviewed-on'),
                            controller: reviewedOn,
                            decoration: InputDecoration(
                              labelText: _periodText(
                                context,
                                'تاريخ المراجعة YYYY-MM-DD',
                                'Reviewed on YYYY-MM-DD',
                                'Révisé le AAAA-MM-JJ',
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (inputError != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          inputError!,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ),
                    const SizedBox(height: 8),
                    Expanded(
                      child: ListView.builder(
                        itemCount: attendance.length,
                        itemBuilder: (context, index) {
                          final employee = attendance[index];
                          final id = employee['employee_id'] as String;
                          Widget field({
                            required String label,
                            required String key,
                            required Map<String, String> values,
                            int flex = 1,
                            int maxLength = 500,
                            TextInputType? keyboardType,
                          }) => Expanded(
                            flex: flex,
                            child: TextFormField(
                              key: ValueKey('$key-$id'),
                              initialValue: values[id] ?? '',
                              onChanged: (value) => values[id] = value,
                              maxLength: maxLength,
                              keyboardType: keyboardType,
                              decoration: InputDecoration(
                                labelText: label,
                                counterText: '',
                              ),
                            ),
                          );

                          return Card(
                            child: Padding(
                              padding: const EdgeInsets.all(8),
                              child: Column(
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          '${employee['employee_no']}',
                                          style: Theme.of(
                                            context,
                                          ).textTheme.titleSmall,
                                        ),
                                      ),
                                      field(
                                        label: _periodText(
                                          context,
                                          'اسم الحسم',
                                          'Deduction name',
                                          'Nom de la retenue',
                                        ),
                                        key: 'payroll-legal-name',
                                        values: names,
                                        flex: 2,
                                        maxLength: 100,
                                      ),
                                      const SizedBox(width: 8),
                                      field(
                                        label: _periodText(
                                          context,
                                          'المبلغ',
                                          'Amount',
                                          'Montant',
                                        ),
                                        key: 'payroll-legal-amount',
                                        values: amounts,
                                        keyboardType:
                                            const TextInputType.numberWithOptions(
                                              decimal: true,
                                            ),
                                      ),
                                      const SizedBox(width: 8),
                                      field(
                                        label: _periodText(
                                          context,
                                          'العملة',
                                          'Currency',
                                          'Devise',
                                        ),
                                        key: 'payroll-legal-currency',
                                        values: currencies,
                                        maxLength: 3,
                                      ),
                                    ],
                                  ),
                                  Row(
                                    children: [
                                      field(
                                        label: _periodText(
                                          context,
                                          'سبب الحسم',
                                          'Reason',
                                          'Motif',
                                        ),
                                        key: 'payroll-legal-reason',
                                        values: reasons,
                                      ),
                                      const SizedBox(width: 8),
                                      field(
                                        label: _periodText(
                                          context,
                                          'الأساس القانوني',
                                          'Legal basis',
                                          'Base légale',
                                        ),
                                        key: 'payroll-legal-basis',
                                        values: bases,
                                      ),
                                      const SizedBox(width: 8),
                                      field(
                                        label: _periodText(
                                          context,
                                          'رقم القرار أو الموافقة',
                                          'Order or approval reference',
                                          'Référence de décision ou approbation',
                                        ),
                                        key: 'payroll-legal-approval',
                                        values: approvals,
                                        maxLength: 200,
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: Text(
                    _periodText(context, 'إلغاء', 'Cancel', 'Annuler'),
                  ),
                ),
                FilledButton(
                  onPressed: () {
                    final url = Uri.tryParse(source.text.trim());
                    final date = reviewedOn.text.trim();
                    if (url == null ||
                        url.scheme != 'https' ||
                        !url.hasAuthority ||
                        !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(date) ||
                        DateTime.tryParse(date) == null) {
                      setDialogState(
                        () => inputError = _periodText(
                          context,
                          'أدخل رابط HTTPS وتاريخ مراجعة صحيحاً.',
                          'Enter an HTTPS source and a valid review date.',
                          'Saisissez une source HTTPS et une date de revue valide.',
                        ),
                      );
                      return;
                    }
                    final result = <Map<String, String>>[];
                    for (final employee in attendance) {
                      final id = employee['employee_id'] as String;
                      final rawAmount = amounts[id]?.trim() ?? '';
                      if (rawAmount.isEmpty) continue;
                      final name = names[id]?.trim() ?? '';
                      final currency = (currencies[id] ?? 'USD')
                          .trim()
                          .toUpperCase();
                      final reason = reasons[id]?.trim() ?? '';
                      final basis = bases[id]?.trim() ?? '';
                      final approval = approvals[id]?.trim() ?? '';
                      if (!RegExp(
                            r'^\d{1,15}(?:\.\d{1,2})?$',
                          ).hasMatch(rawAmount) ||
                          name.isEmpty ||
                          name.length > 100 ||
                          !RegExp(r'^[A-Z]{3}$').hasMatch(currency) ||
                          reason.isEmpty ||
                          reason.length > 500 ||
                          basis.isEmpty ||
                          basis.length > 500 ||
                          approval.isEmpty ||
                          approval.length > 200) {
                        setDialogState(
                          () => inputError = _periodText(
                            context,
                            'أكمل الاسم والمبلغ والعملة والسبب والأساس القانوني ورقم الموافقة لكل حسم.',
                            'Complete the name, amount, currency, reason, legal basis and approval reference for each deduction.',
                            'Complétez le nom, le montant, la devise, le motif, la base légale et la référence d’approbation.',
                          ),
                        );
                        return;
                      }
                      final parts = rawAmount.split('.');
                      final minor =
                          BigInt.parse(parts[0]) * BigInt.from(100) +
                          BigInt.parse(
                            parts.length == 1 ? '0' : parts[1].padRight(2, '0'),
                          );
                      if (minor <= BigInt.zero ||
                          minor > BigInt.parse('9223372036854775807')) {
                        setDialogState(
                          () => inputError = _periodText(
                            context,
                            'المبلغ يجب أن يكون موجباً وضمن الحد المدعوم.',
                            'Amount must be positive and within the supported limit.',
                            'Le montant doit être positif et dans la limite prise en charge.',
                          ),
                        );
                        return;
                      }
                      result.add({
                        'employee_id': id,
                        'deduction_name': name,
                        'currency': currency,
                        'amount_minor': minor.toString(),
                        'reason': reason,
                        'legal_basis': basis,
                        'approval_reference': approval,
                        'legal_source_url': url.toString(),
                        'legal_reviewed_on': date,
                      });
                    }
                    if (result.length > 500) {
                      setDialogState(
                        () => inputError = _componentBatchLimitError(context),
                      );
                      return;
                    }
                    if (result.isEmpty) {
                      setDialogState(
                        () => inputError = _periodText(
                          context,
                          'أدخل حسمًا واحدًا على الأقل.',
                          'Enter at least one deduction.',
                          'Saisissez au moins une retenue.',
                        ),
                      );
                      return;
                    }
                    Navigator.pop(dialogContext, result);
                  },
                  child: Text(_periodText(context, 'إضافة', 'Add', 'Ajouter')),
                ),
              ],
            ),
          );
        },
      );
      if (entries == null || !mounted) return;
      await ref
          .read(hostProvider)
          .importCompanyApprovedLegalDeductions(
            token,
            widget.company.id,
            period,
            run,
            entries,
            operation: _operationId(),
          );
      _runDetails.remove(run);
      await _loadRunDetails(period, run);
      await _loadRuns(period);
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = _periodText(
            context,
            'تعذّر إدخال الحسميات. راجع حالة المسودة، المصدر القانوني والصلاحيات.',
            'Could not import deductions. Check draft status, legal source and permissions.',
            'Impossible d’importer les retenues. Vérifiez le brouillon, la source légale et les droits.',
          ),
        );
      }
    } finally {
      source.dispose();
      reviewedOn.dispose();
    }
  }

  Future<void> _importBonuses(
    String period,
    String run,
    List<Map<String, dynamic>> attendance,
  ) async {
    final token = ref.read(sessionProvider);
    if (token == null) return;
    if (attendance.isEmpty) {
      try {
        final details = await ref
            .read(hostProvider)
            .companyPayrollRunDetails(token, widget.company.id, period, run);
        attendance = List<Map<String, dynamic>>.from(
          details['attendance'] as List? ?? const [],
        );
      } catch (_) {
        if (mounted) {
          setState(
            () => _error = _periodText(
              context,
              'تعذّر تحميل قائمة الموظفين من الحضور المستورد.',
              'Could not load employees from imported attendance.',
              'Impossible de charger les employés depuis les présences importées.',
            ),
          );
        }
        return;
      }
    }
    if (attendance.isEmpty || !mounted) return;
    final amounts = <String, String>{};
    final currencies = <String, String>{};
    final reasons = <String, String>{};
    try {
      final entries = await showDialog<List<Map<String, String>>>(
        context: context,
        builder: (dialogContext) {
          String? inputError;
          return StatefulBuilder(
            builder: (context, setDialogState) => AlertDialog(
              title: Text(
                _periodText(
                  context,
                  'إدخال المكافآت',
                  'Enter bonuses',
                  'Saisir les primes',
                ),
              ),
              content: SizedBox(
                width: 760,
                height: 560,
                child: Column(
                  children: [
                    Text(
                      _periodText(
                        context,
                        'أدخل مبلغ المكافأة وسببها لكل موظف. اترك المبلغ فارغاً عند عدم وجود مكافأة.',
                        'Enter each employee’s bonus amount and reason. Leave the amount blank when there is no bonus.',
                        'Saisissez le montant et le motif de chaque prime. Laissez le montant vide sans prime.',
                      ),
                    ),
                    if (inputError != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          inputError!,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ),
                    const SizedBox(height: 8),
                    Expanded(
                      child: ListView.builder(
                        itemCount: attendance.length,
                        itemBuilder: (context, index) {
                          final item = attendance[index];
                          final id = item['employee_id'] as String;
                          return Padding(
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            child: Row(
                              children: [
                                Expanded(
                                  flex: 2,
                                  child: Text('${item['employee_no']}'),
                                ),
                                Expanded(
                                  child: TextFormField(
                                    key: ValueKey('payroll-bonus-amount-$id'),
                                    initialValue: amounts[id] ?? '',
                                    onChanged: (value) => amounts[id] = value,
                                    keyboardType:
                                        const TextInputType.numberWithOptions(
                                          decimal: true,
                                        ),
                                    decoration: InputDecoration(
                                      labelText: _periodText(
                                        context,
                                        'المبلغ',
                                        'Amount',
                                        'Montant',
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                SizedBox(
                                  width: 90,
                                  child: TextFormField(
                                    key: ValueKey('payroll-bonus-currency-$id'),
                                    initialValue: currencies[id] ?? 'USD',
                                    onChanged: (value) =>
                                        currencies[id] = value,
                                    textCapitalization:
                                        TextCapitalization.characters,
                                    maxLength: 3,
                                    decoration: InputDecoration(
                                      labelText: _periodText(
                                        context,
                                        'العملة',
                                        'Currency',
                                        'Devise',
                                      ),
                                      counterText: '',
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  flex: 2,
                                  child: TextFormField(
                                    key: ValueKey('payroll-bonus-reason-$id'),
                                    initialValue: reasons[id] ?? '',
                                    onChanged: (value) => reasons[id] = value,
                                    maxLength: 500,
                                    decoration: InputDecoration(
                                      labelText: _periodText(
                                        context,
                                        'سبب المكافأة',
                                        'Bonus reason',
                                        'Motif de la prime',
                                      ),
                                      counterText: '',
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: Text(
                    _periodText(context, 'إلغاء', 'Cancel', 'Annuler'),
                  ),
                ),
                FilledButton(
                  onPressed: () {
                    final result = <Map<String, String>>[];
                    for (final item in attendance) {
                      final id = item['employee_id'] as String;
                      final rawAmount = amounts[id]?.trim() ?? '';
                      if (rawAmount.isEmpty) continue;
                      if (!RegExp(
                        r'^\d{1,15}(?:\.\d{1,2})?$',
                      ).hasMatch(rawAmount)) {
                        setDialogState(
                          () => inputError = _periodText(
                            context,
                            'اكتب مبلغاً موجباً بمنزلتين عشريتين كحد أقصى.',
                            'Enter a positive amount with at most two decimal places.',
                            'Saisissez un montant positif avec deux décimales maximum.',
                          ),
                        );
                        return;
                      }
                      final currency = (currencies[id] ?? 'USD')
                          .trim()
                          .toUpperCase();
                      final reason = reasons[id]?.trim() ?? '';
                      if (!RegExp(r'^[A-Z]{3}$').hasMatch(currency)) {
                        setDialogState(
                          () => inputError = _periodText(
                            context,
                            'رمز العملة يجب أن يكون ثلاثة أحرف.',
                            'Currency must be a three-letter code.',
                            'La devise doit être un code de trois lettres.',
                          ),
                        );
                        return;
                      }
                      if (reason.isEmpty || reason.length > 500) {
                        setDialogState(
                          () => inputError = _periodText(
                            context,
                            'سبب المكافأة مطلوب وبحد أقصى 500 حرف.',
                            'A bonus reason is required and limited to 500 characters.',
                            'Le motif de la prime est obligatoire et limité à 500 caractères.',
                          ),
                        );
                        return;
                      }
                      final parts = rawAmount.split('.');
                      final minor =
                          BigInt.parse(parts[0]) * BigInt.from(100) +
                          BigInt.parse(
                            parts.length == 1 ? '0' : parts[1].padRight(2, '0'),
                          );
                      if (minor <= BigInt.zero ||
                          minor > BigInt.parse('9223372036854775807')) {
                        setDialogState(
                          () => inputError = _periodText(
                            context,
                            'المبلغ يجب أن يكون أكبر من صفر وضمن الحد المسموح.',
                            'Amount must be positive and within the supported limit.',
                            'Le montant doit être positif et dans la limite autorisée.',
                          ),
                        );
                        return;
                      }
                      result.add({
                        'employee_id': id,
                        'currency': currency,
                        'amount_minor': minor.toString(),
                        'reason': reason,
                      });
                    }
                    if (result.length > 500) {
                      setDialogState(
                        () => inputError = _componentBatchLimitError(context),
                      );
                      return;
                    }
                    if (result.isEmpty) {
                      setDialogState(
                        () => inputError = _periodText(
                          context,
                          'أدخل مكافأة واحدة على الأقل.',
                          'Enter at least one bonus.',
                          'Saisissez au moins une prime.',
                        ),
                      );
                      return;
                    }
                    Navigator.pop(dialogContext, result);
                  },
                  child: Text(
                    _periodText(context, 'استيراد', 'Import', 'Importer'),
                  ),
                ),
              ],
            ),
          );
        },
      );
      if (entries == null || !mounted) return;
      await ref
          .read(hostProvider)
          .importCompanyPayrollBonuses(
            token,
            widget.company.id,
            period,
            run,
            entries,
            operation: _operationId(),
          );
      _runDetails.remove(run);
      await _loadRunDetails(period, run);
      await _loadRuns(period);
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = _periodText(
            context,
            'تعذّر إدخال المكافآت. تأكد من حالة المسودة والسبب والصلاحيات.',
            'Could not import bonuses. Check draft status, reason, and permissions.',
            'Impossible d’importer les primes. Vérifiez le brouillon, le motif et les droits.',
          ),
        );
      }
    }
  }

  Future<void> _importIncentives(
    String period,
    String run,
    List<Map<String, dynamic>> attendance,
  ) async {
    final token = ref.read(sessionProvider);
    if (token == null) return;
    if (attendance.isEmpty) {
      try {
        final details = await ref
            .read(hostProvider)
            .companyPayrollRunDetails(token, widget.company.id, period, run);
        attendance = List<Map<String, dynamic>>.from(
          details['attendance'] as List? ?? const [],
        );
      } catch (_) {
        if (mounted) {
          setState(
            () => _error = _periodText(
              context,
              'تعذّر تحميل قائمة الموظفين من الحضور المستورد.',
              'Could not load employees from imported attendance.',
              'Impossible de charger les employés depuis les présences importées.',
            ),
          );
        }
        return;
      }
    }
    if (attendance.isEmpty || !mounted) return;
    final amounts = <String, String>{};
    final currencies = <String, String>{};
    final reasons = <String, String>{};
    try {
      final entries = await showDialog<List<Map<String, String>>>(
        context: context,
        builder: (dialogContext) {
          String? inputError;
          return StatefulBuilder(
            builder: (context, setDialogState) => AlertDialog(
              title: Text(
                _periodText(
                  context,
                  'إدخال الحوافز',
                  'Enter incentives',
                  'Saisir les incitations',
                ),
              ),
              content: SizedBox(
                width: 760,
                height: 560,
                child: Column(
                  children: [
                    Text(
                      _periodText(
                        context,
                        'أدخل مبلغ الحافز وسببها لكل موظف. اترك المبلغ فارغاً عند عدم وجود حافز.',
                        'Enter each employee’s incentive amount and reason. Leave the amount blank when there is no incentive.',
                        'Saisissez le montant et le motif de chaque incitation. Laissez le montant vide sans incitation.',
                      ),
                    ),
                    if (inputError != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          inputError!,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ),
                    const SizedBox(height: 8),
                    Expanded(
                      child: ListView.builder(
                        itemCount: attendance.length,
                        itemBuilder: (context, index) {
                          final item = attendance[index];
                          final id = item['employee_id'] as String;
                          return Padding(
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            child: Row(
                              children: [
                                Expanded(
                                  flex: 2,
                                  child: Text('${item['employee_no']}'),
                                ),
                                Expanded(
                                  child: TextFormField(
                                    key: ValueKey(
                                      'payroll-incentive-amount-$id',
                                    ),
                                    initialValue: amounts[id] ?? '',
                                    onChanged: (value) => amounts[id] = value,
                                    keyboardType:
                                        const TextInputType.numberWithOptions(
                                          decimal: true,
                                        ),
                                    decoration: InputDecoration(
                                      labelText: _periodText(
                                        context,
                                        'المبلغ',
                                        'Amount',
                                        'Montant',
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                SizedBox(
                                  width: 90,
                                  child: TextFormField(
                                    key: ValueKey(
                                      'payroll-incentive-currency-$id',
                                    ),
                                    initialValue: currencies[id] ?? 'USD',
                                    onChanged: (value) =>
                                        currencies[id] = value,
                                    textCapitalization:
                                        TextCapitalization.characters,
                                    maxLength: 3,
                                    decoration: InputDecoration(
                                      labelText: _periodText(
                                        context,
                                        'العملة',
                                        'Currency',
                                        'Devise',
                                      ),
                                      counterText: '',
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  flex: 2,
                                  child: TextFormField(
                                    key: ValueKey(
                                      'payroll-incentive-reason-$id',
                                    ),
                                    initialValue: reasons[id] ?? '',
                                    onChanged: (value) => reasons[id] = value,
                                    maxLength: 500,
                                    decoration: InputDecoration(
                                      labelText: _periodText(
                                        context,
                                        'سبب الحافز',
                                        'Incentive reason',
                                        'Motif de l’incitation',
                                      ),
                                      counterText: '',
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: Text(
                    _periodText(context, 'إلغاء', 'Cancel', 'Annuler'),
                  ),
                ),
                FilledButton(
                  onPressed: () {
                    final result = <Map<String, String>>[];
                    for (final item in attendance) {
                      final id = item['employee_id'] as String;
                      final rawAmount = amounts[id]?.trim() ?? '';
                      if (rawAmount.isEmpty) continue;
                      if (!RegExp(
                        r'^\d{1,15}(?:\.\d{1,2})?$',
                      ).hasMatch(rawAmount)) {
                        setDialogState(
                          () => inputError = _periodText(
                            context,
                            'اكتب مبلغاً موجباً بمنزلتين عشريتين كحد أقصى.',
                            'Enter a positive amount with at most two decimal places.',
                            'Saisissez un montant positif avec deux décimales maximum.',
                          ),
                        );
                        return;
                      }
                      final currency = (currencies[id] ?? 'USD')
                          .trim()
                          .toUpperCase();
                      final reason = reasons[id]?.trim() ?? '';
                      if (!RegExp(r'^[A-Z]{3}$').hasMatch(currency)) {
                        setDialogState(
                          () => inputError = _periodText(
                            context,
                            'رمز العملة يجب أن يكون ثلاثة أحرف.',
                            'Currency must be a three-letter code.',
                            'La devise doit être un code de trois lettres.',
                          ),
                        );
                        return;
                      }
                      if (reason.isEmpty || reason.length > 500) {
                        setDialogState(
                          () => inputError = _periodText(
                            context,
                            'سبب الحافز مطلوب وبحد أقصى 500 حرف.',
                            'An incentive reason is required and limited to 500 characters.',
                            'Le motif de l’incitation est obligatoire et limité à 500 caractères.',
                          ),
                        );
                        return;
                      }
                      final parts = rawAmount.split('.');
                      final minor =
                          BigInt.parse(parts[0]) * BigInt.from(100) +
                          BigInt.parse(
                            parts.length == 1 ? '0' : parts[1].padRight(2, '0'),
                          );
                      if (minor <= BigInt.zero ||
                          minor > BigInt.parse('9223372036854775807')) {
                        setDialogState(
                          () => inputError = _periodText(
                            context,
                            'المبلغ يجب أن يكون أكبر من صفر وضمن الحد المسموح.',
                            'Amount must be positive and within the supported limit.',
                            'Le montant doit être positif et dans la limite autorisée.',
                          ),
                        );
                        return;
                      }
                      result.add({
                        'employee_id': id,
                        'currency': currency,
                        'amount_minor': minor.toString(),
                        'reason': reason,
                      });
                    }
                    if (result.length > 500) {
                      setDialogState(
                        () => inputError = _componentBatchLimitError(context),
                      );
                      return;
                    }
                    if (result.isEmpty) {
                      setDialogState(
                        () => inputError = _periodText(
                          context,
                          'أدخل حافز واحدة على الأقل.',
                          'Enter at least one incentive.',
                          'Saisissez au moins une incitation.',
                        ),
                      );
                      return;
                    }
                    Navigator.pop(dialogContext, result);
                  },
                  child: Text(
                    _periodText(context, 'استيراد', 'Import', 'Importer'),
                  ),
                ),
              ],
            ),
          );
        },
      );
      if (entries == null || !mounted) return;
      await ref
          .read(hostProvider)
          .importCompanyPayrollIncentives(
            token,
            widget.company.id,
            period,
            run,
            entries,
            operation: _operationId(),
          );
      _runDetails.remove(run);
      await _loadRunDetails(period, run);
      await _loadRuns(period);
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = _periodText(
            context,
            'تعذّر إدخال الحوافز. تأكد من حالة المسودة والسبب والصلاحيات.',
            'Could not import incentives. Check draft status, reason, and permissions.',
            'Impossible d’importer les incitations. Vérifiez le brouillon, le motif et les droits.',
          ),
        );
      }
    }
  }

  Future<void> _importCustomEarnings(
    String period,
    String run,
    List<Map<String, dynamic>> attendance,
  ) async {
    final token = ref.read(sessionProvider);
    if (token == null) return;
    if (attendance.isEmpty) {
      try {
        final details = await ref
            .read(hostProvider)
            .companyPayrollRunDetails(token, widget.company.id, period, run);
        attendance = List<Map<String, dynamic>>.from(
          details['attendance'] as List? ?? const [],
        );
      } catch (_) {
        if (mounted) {
          setState(
            () => _error = _periodText(
              context,
              'تعذّر تحميل قائمة الموظفين من الحضور المستورد.',
              'Could not load employees from imported attendance.',
              'Impossible de charger les employés depuis les présences importées.',
            ),
          );
        }
        return;
      }
    }
    if (attendance.isEmpty || !mounted) return;
    final amounts = <String, String>{};
    final currencies = <String, String>{};
    final reasons = <String, String>{};
    final earningNames = <String, String>{};
    try {
      final entries = await showDialog<List<Map<String, String>>>(
        context: context,
        builder: (dialogContext) {
          String? inputError;
          return StatefulBuilder(
            builder: (context, setDialogState) => AlertDialog(
              title: Text(
                _periodText(
                  context,
                  'إدخال الإضافات المخصصة',
                  'Enter custom earnings',
                  'Saisir les gains personnalisés',
                ),
              ),
              content: SizedBox(
                width: 1150,
                height: 560,
                child: Column(
                  children: [
                    Text(
                      _periodText(
                        context,
                        'أدخل اسم الإضافة ومبلغها وسببها لكل موظف. اترك المبلغ فارغاً عند عدم وجود إضافة.',
                        'Enter each employee’s earning name, amount, and reason. Leave the amount blank when there is no earning.',
                        'Saisissez le montant et le motif de chaque gain personnalisé. Laissez le montant vide sans gain personnalisé.',
                      ),
                    ),
                    if (inputError != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          inputError!,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ),
                    const SizedBox(height: 8),
                    Expanded(
                      child: ListView.builder(
                        itemCount: attendance.length,
                        itemBuilder: (context, index) {
                          final item = attendance[index];
                          final id = item['employee_id'] as String;
                          return Padding(
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            child: Row(
                              children: [
                                Expanded(
                                  flex: 2,
                                  child: Text('${item['employee_no']}'),
                                ),
                                Expanded(
                                  child: TextFormField(
                                    key: ValueKey('payroll-earning-amount-$id'),
                                    initialValue: amounts[id] ?? '',
                                    onChanged: (value) => amounts[id] = value,
                                    keyboardType:
                                        const TextInputType.numberWithOptions(
                                          decimal: true,
                                        ),
                                    decoration: InputDecoration(
                                      labelText: _periodText(
                                        context,
                                        'المبلغ',
                                        'Amount',
                                        'Montant',
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                SizedBox(
                                  width: 90,
                                  child: TextFormField(
                                    key: ValueKey(
                                      'payroll-earning-currency-$id',
                                    ),
                                    initialValue: currencies[id] ?? 'USD',
                                    onChanged: (value) =>
                                        currencies[id] = value,
                                    textCapitalization:
                                        TextCapitalization.characters,
                                    maxLength: 3,
                                    decoration: InputDecoration(
                                      labelText: _periodText(
                                        context,
                                        'العملة',
                                        'Currency',
                                        'Devise',
                                      ),
                                      counterText: '',
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  flex: 2,
                                  child: TextFormField(
                                    key: ValueKey('payroll-earning-name-$id'),
                                    initialValue: earningNames[id] ?? '',
                                    onChanged: (value) =>
                                        earningNames[id] = value,
                                    maxLength: 100,
                                    decoration: InputDecoration(
                                      labelText: _periodText(
                                        context,
                                        'اسم البند',
                                        'Earning name',
                                        'Nom du gain',
                                      ),
                                      counterText: '',
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  flex: 2,
                                  child: TextFormField(
                                    key: ValueKey('payroll-earning-reason-$id'),
                                    initialValue: reasons[id] ?? '',
                                    onChanged: (value) => reasons[id] = value,
                                    maxLength: 500,
                                    decoration: InputDecoration(
                                      labelText: _periodText(
                                        context,
                                        'سبب البند مخصص',
                                        'Custom earning reason',
                                        'Motif du gain personnalisé',
                                      ),
                                      counterText: '',
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: Text(
                    _periodText(context, 'إلغاء', 'Cancel', 'Annuler'),
                  ),
                ),
                FilledButton(
                  onPressed: () {
                    final result = <Map<String, String>>[];
                    for (final item in attendance) {
                      final id = item['employee_id'] as String;
                      final rawAmount = amounts[id]?.trim() ?? '';
                      if (rawAmount.isEmpty) continue;
                      if (!RegExp(
                        r'^\d{1,15}(?:\.\d{1,2})?$',
                      ).hasMatch(rawAmount)) {
                        setDialogState(
                          () => inputError = _periodText(
                            context,
                            'اكتب مبلغاً موجباً بمنزلتين عشريتين كحد أقصى.',
                            'Enter a positive amount with at most two decimal places.',
                            'Saisissez un montant positif avec deux décimales maximum.',
                          ),
                        );
                        return;
                      }
                      final currency = (currencies[id] ?? 'USD')
                          .trim()
                          .toUpperCase();
                      final earningName = earningNames[id]?.trim() ?? '';
                      final reason = reasons[id]?.trim() ?? '';
                      if (earningName.isEmpty || earningName.length > 100) {
                        setDialogState(
                          () => inputError = _periodText(
                            context,
                            'اسم البند مطلوب وبحد أقصى 100 حرف.',
                            'An earning name is required and limited to 100 characters.',
                            'Le nom du gain est obligatoire et limité à 100 caractères.',
                          ),
                        );
                        return;
                      }
                      if (!RegExp(r'^[A-Z]{3}$').hasMatch(currency)) {
                        setDialogState(
                          () => inputError = _periodText(
                            context,
                            'رمز العملة يجب أن يكون ثلاثة أحرف.',
                            'Currency must be a three-letter code.',
                            'La devise doit être un code de trois lettres.',
                          ),
                        );
                        return;
                      }
                      if (reason.isEmpty || reason.length > 500) {
                        setDialogState(
                          () => inputError = _periodText(
                            context,
                            'سبب الإضافة مطلوب وبحد أقصى 500 حرف.',
                            'A custom earning reason is required and limited to 500 characters.',
                            'Le motif du gain personnalisé est obligatoire et limité à 500 caractères.',
                          ),
                        );
                        return;
                      }
                      final parts = rawAmount.split('.');
                      final minor =
                          BigInt.parse(parts[0]) * BigInt.from(100) +
                          BigInt.parse(
                            parts.length == 1 ? '0' : parts[1].padRight(2, '0'),
                          );
                      if (minor <= BigInt.zero ||
                          minor > BigInt.parse('9223372036854775807')) {
                        setDialogState(
                          () => inputError = _periodText(
                            context,
                            'المبلغ يجب أن يكون أكبر من صفر وضمن الحد المسموح.',
                            'Amount must be positive and within the supported limit.',
                            'Le montant doit être positif et dans la limite autorisée.',
                          ),
                        );
                        return;
                      }
                      result.add({
                        'employee_id': id,
                        'earning_name': earningName,
                        'currency': currency,
                        'amount_minor': minor.toString(),
                        'reason': reason,
                      });
                    }
                    if (result.length > 500) {
                      setDialogState(
                        () => inputError = _componentBatchLimitError(context),
                      );
                      return;
                    }
                    if (result.isEmpty) {
                      setDialogState(
                        () => inputError = _periodText(
                          context,
                          'أدخل إضافة مخصصة واحدة على الأقل.',
                          'Enter at least one earning.',
                          'Saisissez au moins un gain personnalisé.',
                        ),
                      );
                      return;
                    }
                    Navigator.pop(dialogContext, result);
                  },
                  child: Text(
                    _periodText(context, 'استيراد', 'Import', 'Importer'),
                  ),
                ),
              ],
            ),
          );
        },
      );
      if (entries == null || !mounted) return;
      await ref
          .read(hostProvider)
          .importCompanyPayrollCustomEarnings(
            token,
            widget.company.id,
            period,
            run,
            entries,
            operation: _operationId(),
          );
      _runDetails.remove(run);
      await _loadRunDetails(period, run);
      await _loadRuns(period);
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = _periodText(
            context,
            'تعذّر إدخال الإضافات المخصصة. تأكد من حالة المسودة والسبب والصلاحيات.',
            'Could not import earnings. Check draft status, reason, and permissions.',
            'Impossible d’importer les gains personnalisés. Vérifiez le brouillon, le motif et les droits.',
          ),
        );
      }
    }
  }

  Future<void> _importCustomDeductions(
    String period,
    String run,
    List<Map<String, dynamic>> attendance,
  ) async {
    final token = ref.read(sessionProvider);
    if (token == null) return;
    if (attendance.isEmpty) {
      try {
        final details = await ref
            .read(hostProvider)
            .companyPayrollRunDetails(token, widget.company.id, period, run);
        attendance = List<Map<String, dynamic>>.from(
          details['attendance'] as List? ?? const [],
        );
      } catch (_) {
        if (mounted) {
          setState(
            () => _error = _periodText(
              context,
              'تعذّر تحميل قائمة الموظفين من الحضور المستورد.',
              'Could not load employees from imported attendance.',
              'Impossible de charger les employés depuis les présences importées.',
            ),
          );
        }
        return;
      }
    }
    if (attendance.isEmpty || !mounted) return;
    final amounts = <String, String>{};
    final currencies = <String, String>{};
    final reasons = <String, String>{};
    final deductionNames = <String, String>{};
    final approvalReferences = <String, String>{};
    try {
      final entries = await showDialog<List<Map<String, String>>>(
        context: context,
        builder: (dialogContext) {
          String? inputError;
          return StatefulBuilder(
            builder: (context, setDialogState) => AlertDialog(
              title: Text(
                _periodText(
                  context,
                  'إدخال الحسميات المخصصة',
                  'Enter custom deductions',
                  'Saisir les retenues personnalisées',
                ),
              ),
              content: SizedBox(
                width: 1150,
                height: 560,
                child: Column(
                  children: [
                    Text(
                      _periodText(
                        context,
                        'أدخل اسم الحسم ومبلغه وسببه ورقم الموافقة لكل موظف. استخدم مبلغاً راجعه المسؤول؛ النظام لا يحدد مشروعية الحسم. اترك المبلغ فارغاً عند عدم وجود حسم.',
                        'Enter each employee’s deduction name, amount, reason, and approval reference. Use an amount reviewed by authorized staff; the app does not determine whether a deduction is lawful. Leave the amount blank when there is no deduction.',
                        'Saisissez le montant, le motif et la référence d’approbation de chaque retenue personnalisée. Utilisez un montant vérifié par votre responsable; l’application ne détermine pas la légalité. Laissez le montant vide sans retenue.',
                      ),
                    ),
                    if (inputError != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          inputError!,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ),
                    const SizedBox(height: 8),
                    Expanded(
                      child: ListView.builder(
                        itemCount: attendance.length,
                        itemBuilder: (context, index) {
                          final item = attendance[index];
                          final id = item['employee_id'] as String;
                          return Padding(
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            child: Row(
                              children: [
                                Expanded(
                                  flex: 2,
                                  child: Text('${item['employee_no']}'),
                                ),
                                Expanded(
                                  child: TextFormField(
                                    key: ValueKey(
                                      'payroll-deduction-amount-$id',
                                    ),
                                    initialValue: amounts[id] ?? '',
                                    onChanged: (value) => amounts[id] = value,
                                    keyboardType:
                                        const TextInputType.numberWithOptions(
                                          decimal: true,
                                        ),
                                    decoration: InputDecoration(
                                      labelText: _periodText(
                                        context,
                                        'المبلغ',
                                        'Amount',
                                        'Montant',
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                SizedBox(
                                  width: 90,
                                  child: TextFormField(
                                    key: ValueKey(
                                      'payroll-deduction-currency-$id',
                                    ),
                                    initialValue: currencies[id] ?? 'USD',
                                    onChanged: (value) =>
                                        currencies[id] = value,
                                    textCapitalization:
                                        TextCapitalization.characters,
                                    maxLength: 3,
                                    decoration: InputDecoration(
                                      labelText: _periodText(
                                        context,
                                        'العملة',
                                        'Currency',
                                        'Devise',
                                      ),
                                      counterText: '',
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  flex: 2,
                                  child: TextFormField(
                                    key: ValueKey('payroll-deduction-name-$id'),
                                    initialValue: deductionNames[id] ?? '',
                                    onChanged: (value) =>
                                        deductionNames[id] = value,
                                    maxLength: 100,
                                    decoration: InputDecoration(
                                      labelText: _periodText(
                                        context,
                                        'اسم الحسم',
                                        'Deduction name',
                                        'Nom de la retenue',
                                      ),
                                      counterText: '',
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  flex: 2,
                                  child: TextFormField(
                                    key: ValueKey(
                                      'payroll-deduction-approval-$id',
                                    ),
                                    initialValue: approvalReferences[id] ?? '',
                                    onChanged: (value) =>
                                        approvalReferences[id] = value,
                                    maxLength: 200,
                                    decoration: InputDecoration(
                                      labelText: _periodText(
                                        context,
                                        'مرجع الموافقة',
                                        'Approval reference',
                                        'Référence d’approbation',
                                      ),
                                      counterText: '',
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  flex: 2,
                                  child: TextFormField(
                                    key: ValueKey(
                                      'payroll-deduction-reason-$id',
                                    ),
                                    initialValue: reasons[id] ?? '',
                                    onChanged: (value) => reasons[id] = value,
                                    maxLength: 500,
                                    decoration: InputDecoration(
                                      labelText: _periodText(
                                        context,
                                        'سبب الحسم',
                                        'Custom deduction reason',
                                        'Motif de la retenue personnalisée',
                                      ),
                                      counterText: '',
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: Text(
                    _periodText(context, 'إلغاء', 'Cancel', 'Annuler'),
                  ),
                ),
                FilledButton(
                  onPressed: () {
                    final result = <Map<String, String>>[];
                    for (final item in attendance) {
                      final id = item['employee_id'] as String;
                      final rawAmount = amounts[id]?.trim() ?? '';
                      if (rawAmount.isEmpty) continue;
                      if (!RegExp(
                        r'^\d{1,15}(?:\.\d{1,2})?$',
                      ).hasMatch(rawAmount)) {
                        setDialogState(
                          () => inputError = _periodText(
                            context,
                            'اكتب مبلغاً موجباً بمنزلتين عشريتين كحد أقصى.',
                            'Enter a positive amount with at most two decimal places.',
                            'Saisissez un montant positif avec deux décimales maximum.',
                          ),
                        );
                        return;
                      }
                      final currency = (currencies[id] ?? 'USD')
                          .trim()
                          .toUpperCase();
                      final deductionName = deductionNames[id]?.trim() ?? '';
                      final reason = reasons[id]?.trim() ?? '';
                      final approvalReference =
                          approvalReferences[id]?.trim() ?? '';
                      if (deductionName.isEmpty || deductionName.length > 100) {
                        setDialogState(
                          () => inputError = _periodText(
                            context,
                            'اسم البند مطلوب وبحد أقصى 100 حرف.',
                            'A deduction name is required and limited to 100 characters.',
                            'Le nom de la retenue est obligatoire et limité à 100 caractères.',
                          ),
                        );
                        return;
                      }
                      if (!RegExp(r'^[A-Z]{3}$').hasMatch(currency)) {
                        setDialogState(
                          () => inputError = _periodText(
                            context,
                            'رمز العملة يجب أن يكون ثلاثة أحرف.',
                            'Currency must be a three-letter code.',
                            'La devise doit être un code de trois lettres.',
                          ),
                        );
                        return;
                      }
                      if (reason.isEmpty ||
                          reason.length > 500 ||
                          approvalReference.isEmpty ||
                          approvalReference.length > 200) {
                        setDialogState(
                          () => inputError = _periodText(
                            context,
                            'سبب الحسم ورقم الموافقة مطلوبان.',
                            'A custom deduction reason and approval reference are required.',
                            'Le motif et la référence d’approbation sont obligatoires.',
                          ),
                        );
                        return;
                      }
                      final parts = rawAmount.split('.');
                      final minor =
                          BigInt.parse(parts[0]) * BigInt.from(100) +
                          BigInt.parse(
                            parts.length == 1 ? '0' : parts[1].padRight(2, '0'),
                          );
                      if (minor <= BigInt.zero ||
                          minor > BigInt.parse('9223372036854775807')) {
                        setDialogState(
                          () => inputError = _periodText(
                            context,
                            'المبلغ يجب أن يكون أكبر من صفر وضمن الحد المسموح.',
                            'Amount must be positive and within the supported limit.',
                            'Le montant doit être positif et dans la limite autorisée.',
                          ),
                        );
                        return;
                      }
                      result.add({
                        'employee_id': id,
                        'deduction_name': deductionName,
                        'currency': currency,
                        'amount_minor': minor.toString(),
                        'reason': reason,
                        'approval_reference': approvalReference,
                      });
                    }
                    if (result.length > 500) {
                      setDialogState(
                        () => inputError = _componentBatchLimitError(context),
                      );
                      return;
                    }
                    if (result.isEmpty) {
                      setDialogState(
                        () => inputError = _periodText(
                          context,
                          'أدخل حسم مخصص واحدة على الأقل.',
                          'Enter at least one deduction.',
                          'Saisissez au moins une retenue personnalisée.',
                        ),
                      );
                      return;
                    }
                    Navigator.pop(dialogContext, result);
                  },
                  child: Text(
                    _periodText(context, 'استيراد', 'Import', 'Importer'),
                  ),
                ),
              ],
            ),
          );
        },
      );
      if (entries == null || !mounted) return;
      await ref
          .read(hostProvider)
          .importCompanyCustomDeductions(
            token,
            widget.company.id,
            period,
            run,
            entries,
            operation: _operationId(),
          );
      _runDetails.remove(run);
      await _loadRunDetails(period, run);
      await _loadRuns(period);
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = _periodText(
            context,
            'تعذّر إدخال الحسميات المخصصة. تأكد من حالة المسودة والسبب والصلاحيات.',
            'Could not import deductions. Check draft status, reason, and permissions.',
            'Impossible d’importer les retenues personnalisées. Vérifiez le brouillon, le motif et les droits.',
          ),
        );
      }
    }
  }

  Future<void> _transitionRun(String period, String run, String status) async {
    final token = ref.read(sessionProvider);
    if (token == null) return;
    setState(() {
      _transitioningRuns.add(run);
      _error = null;
    });
    try {
      await ref
          .read(hostProvider)
          .transitionCompanyPayrollRun(
            token,
            widget.company.id,
            period,
            run,
            operation: _operationId(),
            status: status,
          );
      _runDetails.remove(run);
      await _loadRunDetails(period, run);
      await _loadRuns(period);
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = _periodText(
            context,
            'تعذّر تغيير حالة الراتب. قد تحتاج صلاحية مختلفة أو موافقة مستقلة.',
            'Could not change payroll status. A separate approver or additional permission may be required.',
            'Impossible de changer le statut. Un approbateur distinct ou une autorisation supplémentaire peut être requis.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _transitioningRuns.remove(run));
    }
  }

  Future<void> _requestCorrection(String period, String run) async {
    _correctionReason.clear();
    final reason = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          _periodText(
            context,
            'طلب تصحيح راتب مقفل',
            'Request a payroll correction',
            'Demander une correction de paie',
          ),
        ),
        content: TextField(
          key: const ValueKey('payroll-correction-reason'),
          controller: _correctionReason,
          minLines: 2,
          maxLines: 5,
          maxLength: 2000,
          decoration: InputDecoration(
            labelText: _periodText(
              context,
              'سبب التصحيح',
              'Correction reason',
              'Motif de correction',
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(_periodText(context, 'إلغاء', 'Cancel', 'Annuler')),
          ),
          FilledButton(
            key: const ValueKey('payroll-correction-submit'),
            onPressed: () => Navigator.pop(context, _correctionReason.text),
            child: Text(_periodText(context, 'إرسال', 'Submit', 'Envoyer')),
          ),
        ],
      ),
    );
    final token = ref.read(sessionProvider);
    if (token == null || reason == null || reason.trim().isEmpty) return;
    setState(() {
      _requestingCorrectionRuns.add(run);
      _error = null;
    });
    try {
      await ref
          .read(hostProvider)
          .requestCompanyPayrollCorrection(
            token,
            widget.company.id,
            period,
            run,
            operation: _operationId(),
            reason: reason.trim(),
          );
      _runDetails.remove(run);
      await _loadRunDetails(period, run);
      await _loadRuns(period);
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = _periodText(
            context,
            'تعذّر إرسال طلب التصحيح. يجب أن يكون الراتب مقفلاً ولم يُعالج تصحيحه مسبقاً.',
            'Could not request a correction. The run must be locked and have no active correction.',
            'Impossible de demander une correction. Le traitement doit être verrouillé sans correction active.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _requestingCorrectionRuns.remove(run));
    }
  }

  Future<void> _decideCorrection(
    String period,
    String run,
    String correction,
    String decision,
  ) async {
    final token = ref.read(sessionProvider);
    if (token == null) return;
    setState(() {
      _decidingCorrections.add(correction);
      _error = null;
    });
    try {
      await ref
          .read(hostProvider)
          .decideCompanyPayrollCorrection(
            token,
            widget.company.id,
            period,
            run,
            correction,
            operation: _operationId(),
            decision: decision,
          );
      _runDetails.remove(run);
      await _loadRunDetails(period, run);
      await _loadRuns(period);
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = _periodText(
            context,
            'تعذّر البت بطلب التصحيح. يلزم معتمد مستقل عن مقدم الطلب.',
            'Could not decide the correction. A separate approver from the requester is required.',
            'Impossible de traiter la demande. Un approbateur distinct du demandeur est requis.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _decidingCorrections.remove(correction));
    }
  }

  Future<void> _recordPayment(
    String period,
    String run,
    Map<String, dynamic> details,
  ) async {
    final totals = Map<String, dynamic>.from(details['totals'] as Map);
    final outstanding = <String, String>{};
    for (final entry in totals.entries) {
      final amount =
          '${entry.value['outstanding_minor'] ?? entry.value['net_minor']}';
      if (BigInt.tryParse(amount) case final value? when value > BigInt.zero) {
        outstanding[entry.key] = amount;
      }
    }
    if (outstanding.isEmpty) return;
    final amountControllers = {
      for (final entry in outstanding.entries)
        entry.key: TextEditingController(text: entry.value),
    };
    final formKey = GlobalKey<FormState>();
    var method = 'bank_transfer';
    var paidOn = DateTime.now();
    String? amountsError;
    final reference = TextEditingController();
    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: Text(
            _periodText(
              dialogContext,
              'تسجيل دفع الرواتب',
              'Record payroll payment',
              'Enregistrer le paiement des salaires',
            ),
          ),
          content: Form(
            key: formKey,
            child: SizedBox(
              width: 440,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final entry in outstanding.entries) ...[
                    ListTile(
                      dense: true,
                      title: Text(entry.key),
                      subtitle: Text(
                        _periodText(
                          dialogContext,
                          'المتبقي ${_money(entry.value)}',
                          'Outstanding ${_money(entry.value)}',
                          'Restant ${_money(entry.value)}',
                        ),
                      ),
                    ),
                    TextFormField(
                      key: ValueKey('payroll-payment-amount-${entry.key}'),
                      controller: amountControllers[entry.key],
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      decoration: InputDecoration(
                        labelText: _periodText(
                          dialogContext,
                          'مبلغ الدفعة ${entry.key} بالوحدة الصغرى',
                          '${entry.key} payment in minor units',
                          'Paiement ${entry.key} en unité mineure',
                        ),
                      ),
                      validator: (raw) {
                        final text = raw?.trim() ?? '';
                        if (text.isEmpty) return null;
                        final value = BigInt.tryParse(text);
                        if (value == null || value <= BigInt.zero) {
                          return _periodText(
                            dialogContext,
                            'أدخل مبلغاً موجباً.',
                            'Enter a positive amount.',
                            'Saisissez un montant positif.',
                          );
                        }
                        if (value > BigInt.parse(entry.value)) {
                          return _periodText(
                            dialogContext,
                            'المبلغ يتجاوز الرصيد المتبقي.',
                            'Amount exceeds the outstanding balance.',
                            'Le montant dépasse le solde restant.',
                          );
                        }
                        return null;
                      },
                    ),
                  ],
                  if (amountsError != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        amountsError!,
                        style: TextStyle(
                          color: Theme.of(dialogContext).colorScheme.error,
                        ),
                      ),
                    ),
                  DropdownButtonFormField<String>(
                    key: const ValueKey('payroll-payment-method'),
                    initialValue: method,
                    decoration: InputDecoration(
                      labelText: _periodText(
                        dialogContext,
                        'طريقة الدفع المسجلة',
                        'Recorded payment method',
                        'Mode de paiement enregistré',
                      ),
                    ),
                    items: [
                      for (final value in const [
                        'cash',
                        'bank_transfer',
                        'cheque',
                        'other',
                      ])
                        DropdownMenuItem(
                          value: value,
                          child: Text(
                            _paymentMethodLabel(dialogContext, value),
                          ),
                        ),
                    ],
                    onChanged: (value) {
                      if (value != null) setDialogState(() => method = value);
                    },
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    key: const ValueKey('payroll-payment-date'),
                    onPressed: () async {
                      final selected = await showDatePicker(
                        context: dialogContext,
                        initialDate: paidOn,
                        firstDate: DateTime(2000),
                        lastDate: DateTime.now(),
                      );
                      if (selected != null) {
                        setDialogState(
                          () => paidOn = DateTime(
                            selected.year,
                            selected.month,
                            selected.day,
                          ),
                        );
                      }
                    },
                    icon: const Icon(Icons.calendar_today_outlined),
                    label: Text(
                      '${_periodText(dialogContext, 'تاريخ الدفع', 'Paid on', 'Payé le')} · ${_date(paidOn)}',
                    ),
                  ),
                  TextField(
                    key: const ValueKey('payroll-payment-reference'),
                    controller: reference,
                    maxLength: 200,
                    decoration: InputDecoration(
                      labelText: _periodText(
                        dialogContext,
                        'مرجع اختياري',
                        'Optional reference',
                        'Référence facultative',
                      ),
                    ),
                  ),
                  Text(
                    _periodText(
                      dialogContext,
                      'هذا يسجل دفعة نفذتها الشركة؛ لا يتصل بمصرف.',
                      'This records a company-entered settlement; it does not contact a bank.',
                      'Cet écran consigne un règlement saisi par la société ; il ne contacte aucune banque.',
                    ),
                    style: Theme.of(dialogContext).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(
                _periodText(dialogContext, 'إلغاء', 'Cancel', 'Annuler'),
              ),
            ),
            FilledButton(
              key: const ValueKey('payroll-payment-submit'),
              onPressed: () {
                if (!formKey.currentState!.validate()) return;
                final amounts = {
                  for (final entry in amountControllers.entries)
                    if (entry.value.text.trim().isNotEmpty)
                      entry.key: entry.value.text.trim(),
                };
                if (amounts.isEmpty) {
                  setDialogState(
                    () => amountsError = _periodText(
                      dialogContext,
                      'أدخل مبلغ دفعة واحدة على الأقل.',
                      'Enter at least one payment amount.',
                      'Saisissez au moins un montant.',
                    ),
                  );
                  return;
                }
                Navigator.pop(dialogContext, {
                  'method': method,
                  'paid_on': _date(paidOn),
                  'reference': reference.text.trim(),
                  'amounts': amounts,
                });
              },
              child: Text(
                _periodText(
                  dialogContext,
                  'تسجيل الدفع',
                  'Record payment',
                  'Enregistrer',
                ),
              ),
            ),
          ],
        ),
      ),
    );
    reference.dispose();
    for (final controller in amountControllers.values) {
      controller.dispose();
    }
    if (result == null || !mounted) return;
    final token = ref.read(sessionProvider);
    if (token == null) return;
    setState(() {
      _recordingPayments.add(run);
      _error = null;
    });
    try {
      await ref
          .read(hostProvider)
          .recordCompanyPayrollPayment(
            token,
            widget.company.id,
            period,
            run,
            operation: _operationId(),
            payments: [
              for (final entry
                  in (result['amounts'] as Map<String, String>).entries)
                {
                  'currency': entry.key,
                  'amount_minor': entry.value,
                  'method': result['method']!,
                  'paid_on': result['paid_on']!,
                  'reference': result['reference']!,
                },
            ],
          );
      _runDetails.remove(run);
      await _loadRunDetails(period, run);
      await _loadRuns(period);
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = _periodText(
            context,
            'تعذّر تسجيل الدفعة. راجع الرصيد المتبقي وألا يوجد تصحيح مفتوح.',
            'Could not record payment. Check the outstanding balance and ensure no correction is open.',
            'Impossible d’enregistrer le paiement. Vérifiez le solde restant et l’absence de correction ouverte.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _recordingPayments.remove(run));
    }
  }

  Future<void> _exportAccounting(String period, String run) async {
    final token = ref.read(sessionProvider);
    if (token == null) return;
    setState(() {
      _exportingRuns.add(run);
      _error = null;
    });
    try {
      final export = await ref
          .read(hostProvider)
          .exportCompanyPayrollRunAccounting(
            token,
            widget.company.id,
            period,
            run,
            operation: _operationId(),
          );
      final download = await ref
          .read(hostProvider)
          .downloadCompanyPayrollAccountingExport(
            token,
            widget.company.id,
            period,
            run,
          );
      if (download['id'] != export['id'] ||
          download['sha256'] != export['sha256'] ||
          download['file_name'] != export['file_name']) {
        throw const FormatException('Accounting export metadata mismatch');
      }
      final csvBytes = base64Decode(download['content_base64'] as String);
      if (sha256.convert(csvBytes).toString() != download['sha256']) {
        throw const FormatException('Accounting export checksum mismatch');
      }
      final saved = await ref
          .read(accountingExportFilesProvider)
          .saveCsv(download['file_name'] as String, csvBytes);
      _runDetails.remove(run);
      await _loadRunDetails(period, run);
      await _loadRuns(period);
      if (saved && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _periodText(
                context,
                'تم حفظ ملف التصدير المحاسبي.',
                'Accounting CSV saved.',
                'Fichier comptable CSV enregistré.',
              ),
            ),
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = _periodText(
            context,
            'تعذّر تجهيز أو حفظ ملف تصدير الرواتب.',
            'Could not prepare or save the payroll export.',
            'Impossible de préparer ou d’enregistrer l’export de paie.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _exportingRuns.remove(run));
    }
  }

  String _paymentMethodLabel(BuildContext context, String method) =>
      switch (method) {
        'cash' => _periodText(context, 'نقدي', 'Cash', 'Espèces'),
        'bank_transfer' => _periodText(
          context,
          'تحويل مسجل',
          'Bank transfer',
          'Virement',
        ),
        'cheque' => _periodText(context, 'شيك', 'Cheque', 'Chèque'),
        'other' => _periodText(context, 'أخرى', 'Other', 'Autre'),
        _ => method,
      };

  String _paymentStatusLabel(BuildContext context, String status) =>
      switch (status) {
        'unpaid' => _periodText(context, 'غير مدفوعة', 'Unpaid', 'Non payé'),
        'partially_paid' => _periodText(
          context,
          'مدفوعة جزئياً',
          'Partially paid',
          'Partiellement payé',
        ),
        'paid' => _periodText(context, 'مدفوعة', 'Paid', 'Payé'),
        _ => status,
      };

  String _money(String minor) {
    final amount = BigInt.parse(minor);
    final whole = amount ~/ BigInt.from(100);
    final fraction = (amount % BigInt.from(100)).toString().padLeft(2, '0');
    return '$whole.$fraction';
  }

  String _issueLabel(BuildContext context, String code) => switch (code) {
    'nssf_membership_dates_invalid' => _periodText(
      context,
      'تواريخ اشتراك الضمان غير متوافقة؛ راجع تاريخ التسجيل والتوقف.',
      'NSSF membership dates are inconsistent; review the registration and stop dates.',
      'Les dates d’inscription CNSS sont incohérentes; vérifiez les dates d’inscription et d’arrêt.',
    ),
    'nssf_stopped_date_inside_payroll_period' => _periodText(
      context,
      'تاريخ إيقاف الضمان يقع داخل الفترة؛ افصل الفترة قبل احتساب الاشتراك.',
      'The NSSF stop date falls inside this period; split the payroll period before calculating contributions.',
      'La date d’arrêt CNSS tombe dans cette période; scindez la période avant le calcul des cotisations.',
    ),
    'no_approved_contract' => _periodText(
      context,
      'لا يوجد عقد معتمد',
      'No approved contract',
      'Aucun contrat approuvé',
    ),
    'contract_partial_period' => _periodText(
      context,
      'العقد لا يغطي كامل الفترة',
      'Contract does not cover the full period',
      'Le contrat ne couvre pas toute la période',
    ),
    'partial_period_proration_basis_required' => _periodText(
      context,
      'اختر أساس احتساب راتب الجزء من الفترة عند إنشاء فترة الرواتب.',
      'Choose a partial-period salary basis when creating the payroll period.',
      'Choisissez une base de calcul du salaire partiel pour cette période.',
    ),
    'partial_period_schedule_required' => _periodText(
      context,
      'لا يمكن احتساب الجزء من الفترة من دون جدول عمل معتمد يغطيها.',
      'A valid work schedule is required for scheduled-workday proration.',
      'Un horaire de travail valide est requis pour ce calcul.',
    ),
    'partial_period_proration_invalid' => _periodText(
      context,
      'تعذّر تحديد وحدات الفترة والمدة المستحقة؛ راجع التواريخ والقاعدة المختارة.',
      'Could not determine the period and eligible units; review the dates and selected basis.',
      'Impossible de déterminer les unités de la période; vérifiez les dates et la base choisie.',
    ),
    'employee_not_employed_in_payroll_period' => _periodText(
      context,
      'لا يوجد يوم عمل مستحق لهذا الموظف ضمن فترة الرواتب.',
      'This employee has no eligible employment day in this payroll period.',
      'Aucun jour d’emploi admissible pour cet employé durant cette période.',
    ),
    'ambiguous_contract' => _periodText(
      context,
      'أكثر من عقد يغطي الفترة',
      'Multiple contracts cover this period',
      'Plusieurs contrats couvrent la période',
    ),
    'missing_contract_salary' => _periodText(
      context,
      'الراتب ناقص في العقد',
      'Contract salary is missing',
      'Salaire manquant dans le contrat',
    ),
    'commission_salary_requires_commission' => _periodText(
      context,
      'عقد العمولة يحتاج بند عمولة واحداً على الأقل لهذه الفترة',
      'Commission-only salary needs at least one commission for this period',
      'Le contrat à commission uniquement exige au moins une commission pour cette période',
    ),
    'commission_salary_leave_policy_required' => _periodText(
      context,
      'أجر الإجازة لعقد العمولة يحتاج سياسة واضحة قبل الاحتساب',
      'Commission-only leave pay needs an explicit policy before calculation',
      'La rémunération des congés pour un contrat à commission nécessite une règle explicite',
    ),
    'compensation_change_during_period' => _periodText(
      context,
      'يتغير الراتب خلال فترة الرواتب. قسّم الفترة عند تاريخ التغيير.',
      'Compensation changes during this payroll period. Split the period at the effective date.',
      'La rémunération change pendant la période. Scindez la période à la date d’effet.',
    ),
    'invalid_compensation_pay_basis' => _periodText(
      context,
      'أساس الأجر في سجل التعويض غير صالح.',
      'The pay basis in the compensation record is invalid.',
      'La base de rémunération du dossier est invalide.',
    ),
    'invalid_compensation_salary' => _periodText(
      context,
      'راتب التعويض أو عملته غير صالحين.',
      'The compensation salary or currency amount is invalid.',
      'Le salaire ou le montant par devise est invalide.',
    ),
    'invalid_compensation_allowance' => _periodText(
      context,
      'بدل النقل في سجل التعويض غير صالح.',
      'The transport allowance in the compensation record is invalid.',
      'L’indemnité de transport du dossier est invalide.',
    ),
    'transport_allowance_period_required' => _periodText(
      context,
      'بدل النقل الشهري يحتاج فترة رواتب شهرية أو نصف شهرية متوافقة.',
      'A monthly transport allowance needs a matching monthly or semimonthly payroll period.',
      'Une indemnité mensuelle exige une période mensuelle ou semimensuelle compatible.',
    ),
    'transport_allowance_attendance_required' => _periodText(
      context,
      'بدل النقل اليومي أو بالساعة يحتاج ملخص حضور كاملاً.',
      'Daily or hourly transport allowance needs a complete attendance summary.',
      'L’indemnité journalière ou horaire nécessite un résumé complet des présences.',
    ),
    'food_allowance_period_required' => _periodText(
      context,
      'بدل الطعام الشهري يحتاج فترة رواتب شهرية أو نصف شهرية متوافقة.',
      'A monthly food allowance needs a matching monthly or semimonthly payroll period.',
      'Une indemnité repas mensuelle exige une période mensuelle ou semimensuelle compatible.',
    ),
    'food_allowance_attendance_required' => _periodText(
      context,
      'بدل الطعام اليومي أو بالساعة يحتاج ملخص حضور كاملاً.',
      'Daily or hourly food allowance needs a complete attendance summary.',
      'L’indemnité repas journalière ou horaire nécessite un résumé complet des présences.',
    ),
    'housing_allowance_period_required' => _periodText(
      context,
      'بدل السكن الشهري يحتاج فترة رواتب شهرية أو نصف شهرية متوافقة.',
      'A monthly housing allowance needs a matching monthly or semimonthly payroll period.',
      'Une indemnité de logement mensuelle exige une période mensuelle ou semimensuelle compatible.',
    ),
    'housing_allowance_attendance_required' => _periodText(
      context,
      'بدل السكن اليومي أو بالساعة يحتاج ملخص حضور كاملاً.',
      'Daily or hourly housing allowance needs a complete attendance summary.',
      'L’indemnité de logement journalière ou horaire nécessite un résumé complet des présences.',
    ),
    'responsibility_allowance_period_required' => _periodText(
      context,
      'بدل المسؤولية الشهري يحتاج فترة رواتب شهرية أو نصف شهرية متوافقة.',
      'A monthly responsibility allowance needs a matching monthly or semimonthly payroll period.',
      'Une indemnité de responsabilité mensuelle exige une période mensuelle ou semimensuelle compatible.',
    ),
    'responsibility_allowance_attendance_required' => _periodText(
      context,
      'بدل المسؤولية اليومي أو بالساعة يحتاج ملخص حضور كاملاً.',
      'Daily or hourly responsibility allowance needs a complete attendance summary.',
      'L’indemnité de responsabilité journalière ou horaire nécessite un résumé complet des présences.',
    ),
    'unsupported_salary_frequency' => _periodText(
      context,
      'تواتر الراتب غير مدعوم لهذه الفترة',
      'Salary frequency is unsupported for this period',
      'Fréquence salariale non prise en charge pour cette période',
    ),
    'hourly_attendance_or_overtime_review_required' => _periodText(
      context,
      'أجر الساعة يحتاج حضوراً مكتملاً ومراجعة أي دوام إضافي أو ليلي أو في عطلة',
      'Hourly pay needs complete attendance and review of overtime, night, or holiday work',
      'Le salaire horaire exige une présence complète et la révision des heures supplémentaires, de nuit ou de jour férié',
    ),
    'overtime_attendance_review_required' => _periodText(
      context,
      'الإضافي يحتاج مراجعة واعتماداً كاملاً قبل احتسابه في كشف الرواتب',
      'Overtime needs a complete attendance review and approval before payroll calculation',
      'Les heures supplémentaires nécessitent une vérification et une approbation complètes avant le calcul',
    ),
    'night_allowance_policy_required' => _periodText(
      context,
      'العمل الليلي يحتاج سياسة بدل سارية للشركة قبل احتسابه',
      'Night work needs an effective company allowance policy before calculation',
      'Le travail de nuit nécessite une règle d’indemnité applicable avant calcul',
    ),
    'absence_deduction_policy_required' => _periodText(
      context,
      'الغياب غير المبرر يحتاج سياسة حسم سارية للشركة قبل احتسابه',
      'Unjustified absences need an effective company deduction policy',
      'Les absences injustifiées nécessitent une règle de retenue applicable',
    ),
    'absence_attendance_snapshot_invalid' => _periodText(
      context,
      'بيانات الغياب أو أيام القسمة في ملخص الحضور غير صالحة؛ راجع إقفال الحضور',
      'Absence days or deduction units in the attendance snapshot are invalid; review attendance closure',
      'Les jours d’absence ou les unités de calcul du résumé de présence sont invalides; vérifiez sa clôture',
    ),
    'absence_deduction_policy_change_during_period' => _periodText(
      context,
      'تتغير سياسة حسم الغياب خلال الفترة؛ قسّم فترة الرواتب عند تاريخ السريان.',
      'The absence deduction policy changes during this period; split payroll at its effective date.',
      'La règle de retenue change pendant cette période; scindez la paie à sa date d’effet.',
    ),
    'lateness_deduction_policy_required' => _periodText(
      context,
      'التأخير يحتاج سياسة حسم سارية للشركة قبل احتسابه',
      'Lateness requires an effective company deduction policy',
      'Le retard nécessite une règle de retenue applicable',
    ),
    'lateness_attendance_snapshot_invalid' => _periodText(
      context,
      'دقائق التأخير أو دقائق الدوام المجدولة في ملخص الحضور غير صالحة',
      'Late or scheduled work minutes in the attendance snapshot are invalid',
      'Les minutes de retard ou prévues du résumé de présence sont invalides',
    ),
    'lateness_deduction_policy_change_during_period' => _periodText(
      context,
      'تتغير سياسة حسم التأخير خلال الفترة؛ قسّم فترة الرواتب عند تاريخ السريان.',
      'The lateness deduction policy changes during this period; split payroll at its effective date.',
      'La règle de retenue change pendant cette période; scindez la paie à sa date d’effet.',
    ),
    'early_departure_deduction_policy_required' => _periodText(
      context,
      'المغادرة المبكرة تحتاج سياسة حسم سارية للشركة قبل احتسابها',
      'Early departure requires an effective company deduction policy',
      'Un départ anticipé nécessite une règle de retenue applicable',
    ),
    'early_departure_attendance_snapshot_invalid' => _periodText(
      context,
      'دقائق المغادرة المبكرة أو دقائق الدوام المجدولة في ملخص الحضور غير صالحة',
      'Early-departure or scheduled work minutes in the attendance snapshot are invalid',
      'Les minutes de départ anticipé ou prévues du résumé de présence sont invalides',
    ),
    'early_departure_deduction_policy_change_during_period' => _periodText(
      context,
      'تتغير سياسة حسم المغادرة المبكرة خلال الفترة؛ قسّم فترة الرواتب عند تاريخ السريان.',
      'The early-departure deduction policy changes during this period; split payroll at its effective date.',
      'La règle de retenue change pendant cette période; scindez la paie à sa date d’effet.',
    ),
    'overtime_holiday_pay_policy_required' => _periodText(
      context,
      'الإضافي على عطلة رسمية مرجعية يحتاج تأكيد التطبيق وقاعدة أجر واضحة',
      'Overtime on a public-reference holiday needs confirmed applicability and an explicit pay rule',
      'Les heures supplémentaires un jour férié de référence nécessitent une applicabilité confirmée et une règle explicite',
    ),
    'overtime_pay_basis_required' => _periodText(
      context,
      'قاعدة أجر هذا النوع من الإضافي غير محددة لهذا الراتب',
      'The pay rule for this overtime type is not defined for this pay basis',
      'La règle de rémunération de ces heures supplémentaires n’est pas définie pour cette base',
    ),
    'hourly_leave_pay_policy_required' => _periodText(
      context,
      'أجر الإجازة للموظف بالساعة يحتاج قاعدة واضحة قبل الاحتساب',
      'Hourly leave pay needs an explicit rule before calculation',
      'La règle de congé payé horaire doit être définie avant le calcul',
    ),
    'daily_attendance_or_partial_day_review_required' => _periodText(
      context,
      'الأجر اليومي يحتاج أيام دوام مكتملة ومراجعة الدوام الجزئي أو الإضافي أو الليلي أو أيام العطل',
      'Daily pay needs complete scheduled days and review of partial, overtime, night, or holiday work',
      'Le salaire journalier exige des journées prévues complètes et la révision des journées partielles, supplémentaires, de nuit ou fériées',
    ),
    'daily_leave_pay_policy_required' => _periodText(
      context,
      'أجر الإجازة للموظف باليومية يحتاج قاعدة واضحة قبل الاحتساب',
      'Daily leave pay needs an explicit rule before calculation',
      'La règle de congé payé journalier doit être définie avant le calcul',
    ),
    'salary_below_semimonthly_precision' => _periodText(
      context,
      'الراتب أقل من دقة التقسيم إلى نصفين',
      'Monthly salary is too small to split into two minor-unit payments',
      'Le salaire mensuel est trop faible pour être réparti en deux montants',
    ),
    'salary_must_be_positive' => _periodText(
      context,
      'يجب أن يكون الراتب أكبر من صفر',
      'Salary must be greater than zero',
      'Le salaire doit être supérieur à zéro',
    ),
    'invalid_contract_allowance' => _periodText(
      context,
      'بدل غير صالح في العقد',
      'Invalid contract allowance',
      'Indemnité invalide dans le contrat',
    ),
    'missing_leave_pay_policy' => _periodText(
      context,
      'سياسة أجر الإجازة غير محددة لبعض الأيام',
      'Leave pay policy is missing for some dates',
      'La politique de congé payé manque pour certaines dates',
    ),
    'unsupported_leave_unit_basis' => _periodText(
      context,
      'أساس أيام العمل يحتاج مراجعة الحضور',
      'Scheduled-workday leave needs attendance review',
      'Les jours ouvrés nécessitent une vérification de présence',
    ),
    'missing_schedule_for_leave' => _periodText(
      context,
      'جدول الدوام غير محدد لبعض أيام الإجازة',
      'Work schedule is missing for some leave dates',
      'Le planning manque pour certaines dates de congé',
    ),
    'leave_before_hire_date' => _periodText(
      context,
      'تاريخ الإجازة يسبق تاريخ التوظيف',
      'Leave date is before the hire date',
      'La date du congé précède la date d’embauche',
    ),
    'overlapping_approved_leave' => _periodText(
      context,
      'توجد إجازات معتمدة متداخلة',
      'Approved leave requests overlap',
      'Des congés approuvés se chevauchent',
    ),
    'no_active_employees' => _periodText(
      context,
      'لا يوجد موظفون نشطون',
      'No active employees',
      'Aucun employé actif',
    ),
    'payroll_negative_net' => _periodText(
      context,
      'مجموع الحسميات تجاوز الأجر بهذه العملة؛ راجع الاقتطاعات قبل اعتماد الرواتب.',
      'Deductions exceed earnings in this currency; review the payroll before approval.',
      'Les retenues dépassent le salaire dans cette devise; vérifiez la paie avant validation.',
    ),
    'income_tax_policy_required' => _periodText(
      context,
      'أدخل سياسة ضريبة رواتب سارية ومراجعة قبل الاحتساب.',
      'Configure a reviewed, effective payroll tax policy before calculation.',
      'Configurez une politique fiscale salariale vérifiée et applicable avant le calcul.',
    ),
    'income_tax_piecework_rate_required' => _periodText(
      context,
      'نسبة ضريبة الأجر المقطوع غير محددة في سياسة موثقة؛ راجع المصدر قبل الاحتساب.',
      'The reviewed policy has no piecework tax rate; verify the source before calculation.',
      'Le taux du salaire à la pièce manque dans la règle vérifiée; vérifiez la source avant le calcul.',
    ),
    'income_tax_declaration_required' => _periodText(
      context,
      'أكمل طريقة الضريبة في ملف الموظف قبل الاحتساب.',
      'Complete the employee tax method before calculation.',
      'Complétez la méthode fiscale de l’employé avant le calcul.',
    ),
    'income_tax_ytd_opening_required' => _periodText(
      context,
      'أدخل تاريخ وأرصدة ضريبة السنة السابقة في ملف الموظف؛ أكّد الصفر إذا لم توجد مبالغ سابقة.',
      'Enter the employee’s opening year-to-date tax balances and date; explicitly confirm zero when there are no prior amounts.',
      'Saisissez la date et les soldes fiscaux cumulés de l’employé; confirmez zéro en l’absence de montants antérieurs.',
    ),
    'income_tax_ytd_opening_must_include_finalized_runs' => _periodText(
      context,
      'توجد رواتب نهائية بعد تاريخ رصيد الضريبة الافتتاحي بلا لقطة ضريبية؛ حدّث تاريخ الرصيد ومبالغه.',
      'Finalized payroll after the opening date lacks a tax snapshot; update the opening date and balances.',
      'Une paie finalisée après la date d’ouverture n’a pas d’instantané fiscal; corrigez la date et les soldes.',
    ),
    'income_tax_opening_date_overlaps_finalized_payroll' => _periodText(
      context,
      'تاريخ الرصيد الافتتاحي يقع داخل فترة رواتب نهائية؛ اختر تاريخاً قبلها أو أدخل الرصيد بعدها.',
      'The opening date falls inside a finalized payroll period; choose an earlier date or enter the balance after that period.',
      'La date d’ouverture tombe dans une période finalisée; choisissez une date antérieure ou saisissez le solde après cette période.',
    ),
    'income_tax_fx_rate_required' => _periodText(
      context,
      'أدخل سعر تحويل رسمي مؤرخاً ومراجعاً لعملة الراتب وشهره.',
      'Enter a reviewed, dated official conversion rate for this wage currency and month.',
      'Saisissez un taux officiel daté et vérifié pour cette devise et ce mois.',
    ),
    _ => code,
  };

  String _runStatusLabel(BuildContext context, String status) =>
      switch (status) {
        'draft' => _periodText(context, 'مسودة', 'Draft', 'Brouillon'),
        'attendance_import' => _periodText(
          context,
          'تم استيراد الحضور',
          'Attendance imported',
          'Présences importées',
        ),
        'validation' => _periodText(
          context,
          'تحتاج مراجعة',
          'Needs review',
          'À vérifier',
        ),
        'calculation' => _periodText(
          context,
          'تم الاحتساب',
          'Calculated',
          'Calculé',
        ),
        'review' => _periodText(
          context,
          'قيد المراجعة',
          'In review',
          'En revue',
        ),
        'approval' => _periodText(
          context,
          'بانتظار الاعتماد',
          'Awaiting approval',
          'En attente d’approbation',
        ),
        'locked' => _periodText(context, 'مقفلة', 'Locked', 'Verrouillée'),
        'paid' => _periodText(context, 'مدفوعة', 'Paid', 'Payée'),
        'accounting_exported' => _periodText(
          context,
          'صُدّرت محاسبياً',
          'Exported to accounting',
          'Exportée en comptabilité',
        ),
        _ => status,
      };

  String _frequencyLabel(BuildContext context, String value) => switch (value) {
    'weekly' => _periodText(context, 'أسبوعية', 'Weekly', 'Hebdomadaire'),
    'biweekly' => _periodText(
      context,
      'كل أسبوعين',
      'Biweekly',
      'Toutes les deux semaines',
    ),
    'semimonthly' => _periodText(
      context,
      'نصف شهرية',
      'Semimonthly',
      'Deux fois par mois',
    ),
    'monthly' => _periodText(context, 'شهرية', 'Monthly', 'Mensuelle'),
    '28_to_27' => _periodText(
      context,
      'من 28 إلى 27',
      '28th to 27th',
      'Du 28 au 27',
    ),
    _ => _periodText(context, 'مخصصة', 'Custom', 'Personnalisée'),
  };

  String _salaryProrationBasisLabel(BuildContext context, String value) =>
      switch (value) {
        'calendar_day' => _periodText(
          context,
          'الأيام التقويمية',
          'Calendar days',
          'Jours calendaires',
        ),
        'scheduled_work_day' => _periodText(
          context,
          'أيام العمل المجدولة',
          'Scheduled workdays',
          'Jours ouvrés planifiés',
        ),
        _ => value,
      };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(
          _periodText(
            context,
            'فترات الرواتب',
            'Payroll periods',
            'Périodes de paie',
          ),
        ),
        actions: [
          IconButton(
            tooltip: _periodText(context, 'تحديث', 'Refresh', 'Actualiser'),
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: ListView(
        scrollCacheExtent: const ScrollCacheExtent.pixels(10000),
        padding: const EdgeInsets.all(20),
        children: [
          Text(
            _periodText(
              context,
              'الشركة: ${widget.company.name(Localizations.localeOf(context).languageCode)}',
              'Company: ${widget.company.name(Localizations.localeOf(context).languageCode)}',
              'Entreprise : ${widget.company.name(Localizations.localeOf(context).languageCode)}',
            ),
            style: theme.textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          Text(
            _periodText(
              context,
              'إنشاء Draft لا يحسب الرواتب ولا يطبق حسميات. يتطلب ذلك استيراد الرواتب وسياسات الشركة قبل الاحتساب.',
              'Creating a Draft does not calculate payroll or apply deductions. Salary inputs and company policies are required before calculation.',
              'La création d’un brouillon ne calcule pas les salaires et n’applique aucune retenue. Les salaires et règles de l’entreprise sont nécessaires.',
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
          ],
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    _periodText(
                      context,
                      'بدل الشفت الليلي حسب سياسة الشركة',
                      'Company night shift allowance policy',
                      'Règle d’indemnité de nuit de l’entreprise',
                    ),
                    style: theme.textTheme.titleMedium,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    _periodText(
                      context,
                      'حدّد المعدل لكل ساعة وتاريخ سريانه. لا يُحتسب بدل لليالي قبل وجود سياسة سارية.',
                      'Set the hourly rate and effective date. Night work stays blocked until a policy is effective.',
                      'Définissez le taux horaire et sa date d’effet. Les nuits restent bloquées sans règle applicable.',
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    key: const ValueKey('night-policy-effective-date'),
                    controller: _nightPolicyDateText,
                    readOnly: true,
                    decoration: InputDecoration(
                      labelText: _periodText(
                        context,
                        'ساري من',
                        'Effective from',
                        'Applicable à partir du',
                      ),
                      suffixIcon: const Icon(Icons.calendar_month_outlined),
                    ),
                    onTap: _saving ? null : _pickNightPolicyDate,
                  ),
                  const SizedBox(height: 10),
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final fields = [
                        TextField(
                          key: const ValueKey('night-policy-lbp-rate'),
                          controller: _nightLbpRate,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          decoration: const InputDecoration(
                            labelText: 'LBP / hour',
                          ),
                        ),
                        TextField(
                          key: const ValueKey('night-policy-usd-rate'),
                          controller: _nightUsdRate,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          decoration: const InputDecoration(
                            labelText: 'USD / hour',
                          ),
                        ),
                      ];
                      if (constraints.maxWidth < 560) {
                        return Column(
                          children: [
                            fields[0],
                            const SizedBox(height: 10),
                            fields[1],
                          ],
                        );
                      }
                      return Row(
                        children: [
                          Expanded(child: fields[0]),
                          const SizedBox(width: 12),
                          Expanded(child: fields[1]),
                        ],
                      );
                    },
                  ),
                  const SizedBox(height: 12),
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: FilledButton.icon(
                      key: const ValueKey('night-policy-save'),
                      onPressed: _saving ? null : _saveNightPolicy,
                      icon: const Icon(Icons.add_circle_outline),
                      label: Text(
                        _periodText(
                          context,
                          'حفظ سياسة جديدة',
                          'Save new policy',
                          'Enregistrer la règle',
                        ),
                      ),
                    ),
                  ),
                  if (_nightPolicies.isNotEmpty) ...[
                    const Divider(height: 24),
                    for (final policy in _nightPolicies)
                      ListTile(
                        dense: true,
                        leading: const Icon(Icons.nightlight_outlined),
                        title: Text(
                          '${policy['effective_from']} · '
                          'LBP ${_minorRate(policy['lbp_minor_per_hour'])} · '
                          'USD ${_minorRate(policy['usd_minor_per_hour'])}',
                        ),
                        subtitle: Text(
                          _periodText(
                            context,
                            'لكل ساعة عمل ليلي',
                            'Per night-work hour',
                            'Par heure de nuit',
                          ),
                        ),
                      ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    _periodText(
                      context,
                      'سياسة حسم المغادرة المبكرة',
                      'Early-departure deduction policy',
                      'Règle de retenue pour départ anticipé',
                    ),
                    style: theme.textTheme.titleMedium,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    _periodText(
                      context,
                      'تُفعّل حسم الراتب الشهري بنسبة دقائق المغادرة المبكرة من دقائق العمل المجدولة. الأجر بالساعة يعتمد وقت الحضور الفعلي ولا يُحسم مرتين. هذه قاعدة الشركة وليست نسبة قانونية مفترضة.',
                      'Enables a monthly salary deduction prorated by early-departure minutes over scheduled work minutes. Hourly pay uses actual attendance and is not deducted twice. This is an explicit company rule, not an assumed legal rate.',
                      'Active une retenue mensuelle proportionnelle aux minutes de départ anticipé sur les minutes prévues. Le salaire horaire suit la présence réelle et n’est pas retenu deux fois. C’est une règle explicite de l’entreprise.',
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    key: const ValueKey(
                      'early-departure-policy-effective-date',
                    ),
                    controller: _earlyDeparturePolicyDateText,
                    readOnly: true,
                    decoration: InputDecoration(
                      labelText: _periodText(
                        context,
                        'ساري من',
                        'Effective from',
                        'Applicable à partir du',
                      ),
                      suffixIcon: const Icon(Icons.calendar_month_outlined),
                    ),
                    onTap: _saving ? null : _pickEarlyDeparturePolicyDate,
                  ),
                  const SizedBox(height: 12),
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: FilledButton.icon(
                      key: const ValueKey('early-departure-policy-save'),
                      onPressed: _saving ? null : _saveEarlyDeparturePolicy,
                      icon: const Icon(Icons.add_circle_outline),
                      label: Text(
                        _periodText(
                          context,
                          'تفعيل سياسة جديدة',
                          'Enable policy',
                          'Activer la règle',
                        ),
                      ),
                    ),
                  ),
                  if (_earlyDeparturePolicies.isNotEmpty) ...[
                    const Divider(height: 24),
                    for (final policy in _earlyDeparturePolicies)
                      ListTile(
                        dense: true,
                        leading: const Icon(Icons.logout_outlined),
                        title: Text(
                          '${policy['effective_from']} · ${_periodText(context, 'قسمة على دقائق الدوام المجدولة', 'Prorated by scheduled minutes', 'Au prorata des minutes prévues')}',
                        ),
                      ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    _periodText(
                      context,
                      'سياسة حسم التأخير',
                      'Lateness deduction policy',
                      'Règle de retenue pour retard',
                    ),
                    style: theme.textTheme.titleMedium,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    _periodText(
                      context,
                      'تُفعّل حسم الراتب الشهري بنسبة دقائق التأخير من دقائق العمل المجدولة. الأجر بالساعة يحتسب وقت الحضور الفعلي ولا يُحسم مرتين. هذه قاعدة الشركة وليست نسبة قانونية مفترضة.',
                      'Enables a monthly salary deduction prorated by late minutes over scheduled work minutes. Hourly pay uses actual attendance and is not deducted twice. This is an explicit company rule, not an assumed legal rate.',
                      'Active une retenue mensuelle proportionnelle aux minutes de retard sur les minutes prévues. Le salaire horaire suit la présence réelle et n’est pas retenu deux fois. C’est une règle explicite de l’entreprise.',
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    key: const ValueKey('lateness-policy-effective-date'),
                    controller: _latenessPolicyDateText,
                    readOnly: true,
                    decoration: InputDecoration(
                      labelText: _periodText(
                        context,
                        'ساري من',
                        'Effective from',
                        'Applicable à partir du',
                      ),
                      suffixIcon: const Icon(Icons.calendar_month_outlined),
                    ),
                    onTap: _saving ? null : _pickLatenessPolicyDate,
                  ),
                  const SizedBox(height: 12),
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: FilledButton.icon(
                      key: const ValueKey('lateness-policy-save'),
                      onPressed: _saving ? null : _saveLatenessPolicy,
                      icon: const Icon(Icons.add_circle_outline),
                      label: Text(
                        _periodText(
                          context,
                          'تفعيل سياسة جديدة',
                          'Enable policy',
                          'Activer la règle',
                        ),
                      ),
                    ),
                  ),
                  if (_latenessPolicies.isNotEmpty) ...[
                    const Divider(height: 24),
                    for (final policy in _latenessPolicies)
                      ListTile(
                        dense: true,
                        leading: const Icon(Icons.schedule_outlined),
                        title: Text(
                          '${policy['effective_from']} · ${_periodText(context, 'قسمة على دقائق الدوام المجدولة', 'Prorated by scheduled minutes', 'Au prorata des minutes prévues')}',
                        ),
                      ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    _periodText(
                      context,
                      'سياسة حسم الغياب غير المبرر',
                      'Unjustified absence deduction policy',
                      'Règle de retenue pour absence injustifiée',
                    ),
                    style: theme.textTheme.titleMedium,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    _periodText(
                      context,
                      'تطبّق على الراتب الشهري فقط. اختر أساس القسمة المعتمد في شركتك؛ لا تُفترض قاعدة قانونية تلقائياً.',
                      'Applies to monthly salary only. Choose the denominator your company uses; no legal rule is assumed.',
                      'S’applique uniquement au salaire mensuel. Choisissez la base utilisée par votre entreprise; aucune règle légale n’est présumée.',
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    key: const ValueKey('absence-policy-effective-date'),
                    controller: _absencePolicyDateText,
                    readOnly: true,
                    decoration: InputDecoration(
                      labelText: _periodText(
                        context,
                        'ساري من',
                        'Effective from',
                        'Applicable à partir du',
                      ),
                      suffixIcon: const Icon(Icons.calendar_month_outlined),
                    ),
                    onTap: _saving ? null : _pickAbsencePolicyDate,
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    key: const ValueKey('absence-policy-basis'),
                    initialValue: _absencePolicyBasis,
                    decoration: InputDecoration(
                      labelText: _periodText(
                        context,
                        'أساس القسمة',
                        'Deduction basis',
                        'Base de calcul',
                      ),
                    ),
                    items: [
                      DropdownMenuItem(
                        value: 'scheduled_workday',
                        child: Text(
                          _periodText(
                            context,
                            'أيام العمل المجدولة',
                            'Scheduled workdays',
                            'Jours de travail prévus',
                          ),
                        ),
                      ),
                      DropdownMenuItem(
                        value: 'calendar_day',
                        child: Text(
                          _periodText(
                            context,
                            'أيام التقويم',
                            'Calendar days',
                            'Jours calendaires',
                          ),
                        ),
                      ),
                    ],
                    onChanged: _saving
                        ? null
                        : (value) {
                            if (value != null) {
                              setState(() => _absencePolicyBasis = value);
                            }
                          },
                  ),
                  const SizedBox(height: 12),
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: FilledButton.icon(
                      key: const ValueKey('absence-policy-save'),
                      onPressed: _saving ? null : _saveAbsencePolicy,
                      icon: const Icon(Icons.add_circle_outline),
                      label: Text(
                        _periodText(
                          context,
                          'حفظ سياسة جديدة',
                          'Save new policy',
                          'Enregistrer la règle',
                        ),
                      ),
                    ),
                  ),
                  if (_absencePolicies.isNotEmpty) ...[
                    const Divider(height: 24),
                    for (final policy in _absencePolicies)
                      ListTile(
                        dense: true,
                        leading: const Icon(Icons.event_busy_outlined),
                        title: Text(
                          '${policy['effective_from']} · ${_absenceBasisLabel(context, policy['basis'] as String? ?? '')}',
                        ),
                        subtitle: Text(
                          _periodText(
                            context,
                            'سياسة محفوظة بسجل الشركة',
                            'Company policy history',
                            'Historique des règles de l’entreprise',
                          ),
                        ),
                      ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      _periodText(
                        context,
                        'إنشاء فترة مخصصة',
                        'Create a period',
                        'Créer une période',
                      ),
                      style: theme.textTheme.titleMedium,
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      key: const ValueKey('payroll-period-name'),
                      controller: _name,
                      maxLength: 100,
                      decoration: InputDecoration(
                        labelText: _periodText(
                          context,
                          'اسم الفترة',
                          'Period name',
                          'Nom de la période',
                        ),
                      ),
                      validator: (value) {
                        if (value == null || value.trim().isEmpty) {
                          return _periodText(
                            context,
                            'أدخل الاسم',
                            'Enter a name',
                            'Saisissez un nom',
                          );
                        }
                        if (value.contains('\u0000')) {
                          return _periodText(
                            context,
                            'أزل المحرف غير الصالح من اسم الفترة.',
                            'Remove the invalid character from the period name.',
                            'Supprimez le caractère non valide du nom de la période.',
                          );
                        }
                        return null;
                      },
                    ),
                    DropdownButtonFormField<String>(
                      key: const ValueKey('payroll-period-frequency'),
                      initialValue: _frequency,
                      decoration: InputDecoration(
                        labelText: _periodText(
                          context,
                          'التواتر',
                          'Frequency',
                          'Fréquence',
                        ),
                      ),
                      items: [
                        for (final frequency in _frequencies)
                          DropdownMenuItem(
                            value: frequency,
                            child: Text(_frequencyLabel(context, frequency)),
                          ),
                      ],
                      onChanged: _saving
                          ? null
                          : (value) => setState(() {
                              _frequency = value;
                              _periodError = null;
                              if (_hasPeriodPreset) {
                                _setPeriodPreset(_start ?? DateTime.now());
                              }
                            }),
                      validator: (value) => value == null
                          ? _periodText(
                              context,
                              'اختر التواتر',
                              'Select a frequency',
                              'Choisissez une fréquence',
                            )
                          : null,
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      key: const ValueKey('payroll-period-salary-proration'),
                      initialValue: _salaryProrationBasis,
                      decoration: InputDecoration(
                        labelText: _periodText(
                          context,
                          'أساس راتب الجزء من الفترة (اختياري)',
                          'Partial-period salary basis (optional)',
                          'Base du salaire pour une période partielle (facultatif)',
                        ),
                        helperText: _periodText(
                          context,
                          'عند وجود توظيف أو انتهاء عقد في منتصف الفترة، اختر أساساً معتمداً من شركتكم. من دون اختيار، سيطلب النظام مراجعة قبل الحساب.',
                          'If employment starts or ends mid-period, select your company-approved basis. Without a selection, calculation will require review.',
                          'Si l’emploi commence ou finit au milieu de la période, choisissez la base approuvée par l’entreprise. Sans choix, le calcul demandera une révision.',
                        ),
                      ),
                      items: [
                        DropdownMenuItem(
                          value: 'calendar_day',
                          child: Text(
                            _salaryProrationBasisLabel(context, 'calendar_day'),
                          ),
                        ),
                        DropdownMenuItem(
                          value: 'scheduled_work_day',
                          child: Text(
                            _salaryProrationBasisLabel(
                              context,
                              'scheduled_work_day',
                            ),
                          ),
                        ),
                      ],
                      onChanged: _saving
                          ? null
                          : (value) =>
                                setState(() => _salaryProrationBasis = value),
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      key: const ValueKey('payroll-period-start'),
                      controller: _startText,
                      readOnly: true,
                      decoration: InputDecoration(
                        labelText: _periodText(
                          context,
                          'من تاريخ',
                          'Start date',
                          'Date de début',
                        ),
                        suffixIcon: const Icon(Icons.calendar_month_outlined),
                      ),
                      onTap: _saving ? null : () => _pickDate(start: true),
                      validator: (value) => _start == null
                          ? _periodText(
                              context,
                              'اختر تاريخ البداية',
                              'Choose a start date',
                              'Choisissez la date de début',
                            )
                          : null,
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      key: const ValueKey('payroll-period-end'),
                      controller: _endText,
                      readOnly: true,
                      decoration: InputDecoration(
                        labelText: _periodText(
                          context,
                          'إلى تاريخ',
                          'End date',
                          'Date de fin',
                        ),
                        suffixIcon: const Icon(Icons.calendar_month_outlined),
                      ),
                      onTap: _saving ? null : () => _pickDate(start: false),
                      validator: (value) => _end == null
                          ? _periodText(
                              context,
                              'اختر تاريخ النهاية',
                              'Choose an end date',
                              'Choisissez la date de fin',
                            )
                          : null,
                    ),
                    if (_periodError != null) ...[
                      const SizedBox(height: 12),
                      Text(
                        _periodError!,
                        style: TextStyle(color: theme.colorScheme.error),
                      ),
                    ],
                    const SizedBox(height: 16),
                    Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: FilledButton.icon(
                        key: const ValueKey('payroll-period-save'),
                        onPressed: _saving ? null : _savePeriod,
                        icon: _saving
                            ? const SizedBox.square(
                                dimension: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.save_outlined),
                        label: Text(
                          _periodText(
                            context,
                            'حفظ الفترة',
                            'Save period',
                            'Enregistrer la période',
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),
          Text(
            _periodText(
              context,
              'الفترات المسجلة',
              'Payroll periods',
              'Périodes enregistrées',
            ),
            style: theme.textTheme.titleMedium,
          ),
          if (_loading)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_periods.isEmpty)
            Padding(
              padding: const EdgeInsets.all(20),
              child: Text(
                _periodText(
                  context,
                  'لا توجد فترات رواتب.',
                  'No payroll periods yet.',
                  'Aucune période de paie.',
                ),
              ),
            )
          else
            for (final period in _periods)
              Card(
                key: ValueKey('payroll-period-${period['id']}'),
                child: ExpansionTile(
                  onExpansionChanged: (expanded) {
                    if (expanded) _loadRuns(period['id'] as String);
                  },
                  title: Text(period['name'] as String),
                  subtitle: Text(
                    '${_frequencyLabel(context, period['frequency'] as String)} · ${period['starts_on']} — ${period['ends_on']}${period['salary_proration_basis'] == null ? '' : ' · ${_salaryProrationBasisLabel(context, period['salary_proration_basis'] as String)}'}',
                  ),
                  children: [
                    Padding(
                      padding: const EdgeInsetsDirectional.only(
                        start: 16,
                        end: 16,
                        bottom: 12,
                      ),
                      child: Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: OutlinedButton.icon(
                          key: ValueKey('payroll-create-draft-${period['id']}'),
                          onPressed: _saving
                              ? null
                              : () => _createDraft(period['id'] as String),
                          icon: const Icon(Icons.playlist_add_outlined),
                          label: Text(
                            _periodText(
                              context,
                              'إنشاء مسودة',
                              'Create Draft',
                              'Créer un brouillon',
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (_loadingRuns.contains(period['id']))
                      const Padding(
                        padding: EdgeInsets.all(16),
                        child: Center(child: CircularProgressIndicator()),
                      )
                    else
                      for (final run in _runs[period['id']] ?? const [])
                        ExpansionTile(
                          key: ValueKey('payroll-run-${run['id']}'),
                          leading: const Icon(Icons.receipt_long_outlined),
                          title: Text(
                            _periodText(
                              context,
                              'تشغيل ${run['run_number']}',
                              'Run ${run['run_number']}',
                              'Traitement ${run['run_number']}',
                            ),
                          ),
                          subtitle: Text(
                            [
                              _runStatusLabel(context, run['status'] as String),
                              if (run['retry_of_run_id'] != null)
                                _periodText(
                                  context,
                                  'محاولة لتصحيح التشغيل ${run['retry_of_run_number'] ?? ''}',
                                  'Retry of run ${run['retry_of_run_number'] ?? ''}',
                                  'Nouvelle tentative du traitement ${run['retry_of_run_number'] ?? ''}',
                                ),
                              if (run['retried_by_run_number'] != null)
                                _periodText(
                                  context,
                                  'لها محاولة لاحقة رقم ${run['retried_by_run_number']}',
                                  'Follow-up retry run ${run['retried_by_run_number']}',
                                  'Nouvelle tentative ${run['retried_by_run_number']}',
                                ),
                            ].join(' · '),
                          ),
                          onExpansionChanged: (expanded) {
                            if (expanded) {
                              _loadRunDetails(
                                period['id'] as String,
                                run['id'] as String,
                              );
                            }
                          },
                          children: [
                            if (run['status'] != 'draft' &&
                                run['status'] != 'attendance_import')
                              Padding(
                                padding: const EdgeInsetsDirectional.only(
                                  start: 16,
                                  end: 16,
                                  bottom: 10,
                                ),
                                child: Align(
                                  alignment: AlignmentDirectional.centerEnd,
                                  child: OutlinedButton.icon(
                                    key: ValueKey(
                                      'payroll-compare-${run['id']}',
                                    ),
                                    onPressed:
                                        _comparingRuns.contains(run['id'])
                                        ? null
                                        : () => _selectRunForComparison(
                                            period,
                                            run,
                                          ),
                                    icon: _comparingRuns.contains(run['id'])
                                        ? const SizedBox.square(
                                            dimension: 16,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                            ),
                                          )
                                        : const Icon(Icons.compare_arrows),
                                    label: Text(
                                      _comparisonSelection?.runId == run['id']
                                          ? _periodText(
                                              context,
                                              'إلغاء اختيار المقارنة',
                                              'Clear comparison selection',
                                              'Annuler la sélection',
                                            )
                                          : _periodText(
                                              context,
                                              'مقارنة فترة',
                                              'Compare period',
                                              'Comparer la période',
                                            ),
                                    ),
                                  ),
                                ),
                              ),
                            ..._correctionControls(context, run, period),
                            if (widget.company.canManage &&
                                run['status'] == 'validation' &&
                                run['retried_by_run_number'] == null)
                              Padding(
                                padding: const EdgeInsetsDirectional.only(
                                  start: 16,
                                  end: 16,
                                  bottom: 12,
                                ),
                                child: Align(
                                  alignment: AlignmentDirectional.centerEnd,
                                  child: OutlinedButton.icon(
                                    key: ValueKey(
                                      'payroll-revalidate-${run['id']}',
                                    ),
                                    onPressed: _saving
                                        ? null
                                        : () => _createValidationRetry(
                                            period['id'] as String,
                                            run['id'] as String,
                                          ),
                                    icon: const Icon(Icons.restart_alt),
                                    label: Text(
                                      _periodText(
                                        context,
                                        'إنشاء مسودة بعد إصلاح الملاحظات',
                                        'Create draft after fixing issues',
                                        'Créer un brouillon après correction',
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            if (widget.company.canManage &&
                                {
                                  'paid',
                                  'accounting_exported',
                                }.contains(run['status']))
                              _accountingExportButton(context, run, period),
                            if (run['status'] == 'draft')
                              Padding(
                                padding: const EdgeInsetsDirectional.only(
                                  start: 16,
                                  end: 16,
                                  bottom: 12,
                                ),
                                child: Align(
                                  alignment: AlignmentDirectional.centerEnd,
                                  child: FilledButton.icon(
                                    key: ValueKey(
                                      'payroll-import-attendance-${run['id']}',
                                    ),
                                    onPressed:
                                        _importingRuns.contains(run['id'])
                                        ? null
                                        : () => _importAttendance(
                                            period['id'] as String,
                                            run['id'] as String,
                                          ),
                                    icon: _importingRuns.contains(run['id'])
                                        ? const SizedBox.square(
                                            dimension: 16,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                            ),
                                          )
                                        : const Icon(Icons.download_outlined),
                                    label: Text(
                                      _periodText(
                                        context,
                                        'استيراد الحضور المقفل',
                                        'Import closed attendance',
                                        'Importer les présences clôturées',
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            if (run['status'] == 'attendance_import')
                              Padding(
                                padding: const EdgeInsetsDirectional.only(
                                  start: 16,
                                  end: 16,
                                  bottom: 12,
                                ),
                                child: Wrap(
                                  spacing: 8,
                                  runSpacing: 8,
                                  alignment: WrapAlignment.end,
                                  children: [
                                    if (widget.company.canManage)
                                      OutlinedButton.icon(
                                        key: ValueKey(
                                          'payroll-commissions-${run['id']}',
                                        ),
                                        onPressed:
                                            _importingRuns.contains(run['id'])
                                            ? null
                                            : () => _importCommissions(
                                                period['id'] as String,
                                                run['id'] as String,
                                                List<Map<String, dynamic>>.from(
                                                  _runDetails[run['id']]?['attendance']
                                                          as List? ??
                                                      const [],
                                                ),
                                              ),
                                        icon: const Icon(
                                          Icons.payments_outlined,
                                        ),
                                        label: Text(
                                          _periodText(
                                            context,
                                            'إدخال العمولات',
                                            'Enter commissions',
                                            'Saisir les commissions',
                                          ),
                                        ),
                                      ),
                                    if (widget.company.canManage)
                                      OutlinedButton.icon(
                                        key: ValueKey(
                                          'payroll-bonuses-${run['id']}',
                                        ),
                                        onPressed:
                                            _importingRuns.contains(run['id'])
                                            ? null
                                            : () => _importBonuses(
                                                period['id'] as String,
                                                run['id'] as String,
                                                List<Map<String, dynamic>>.from(
                                                  _runDetails[run['id']]?['attendance']
                                                          as List? ??
                                                      const [],
                                                ),
                                              ),
                                        icon: const Icon(
                                          Icons.card_giftcard_outlined,
                                        ),
                                        label: Text(
                                          _periodText(
                                            context,
                                            'إدخال المكافآت',
                                            'Enter bonuses',
                                            'Saisir les primes',
                                          ),
                                        ),
                                      ),
                                    if (widget.company.canManage)
                                      OutlinedButton.icon(
                                        key: ValueKey(
                                          'payroll-incentives-${run['id']}',
                                        ),
                                        onPressed:
                                            _importingRuns.contains(run['id'])
                                            ? null
                                            : () => _importIncentives(
                                                period['id'] as String,
                                                run['id'] as String,
                                                List<Map<String, dynamic>>.from(
                                                  _runDetails[run['id']]?['attendance']
                                                          as List? ??
                                                      const [],
                                                ),
                                              ),
                                        icon: const Icon(
                                          Icons.card_giftcard_outlined,
                                        ),
                                        label: Text(
                                          _periodText(
                                            context,
                                            'إدخال الحوافز',
                                            'Enter incentives',
                                            'Saisir les incitations',
                                          ),
                                        ),
                                      ),
                                    if (widget.company.canManage)
                                      OutlinedButton.icon(
                                        key: ValueKey(
                                          'payroll-earnings-${run['id']}',
                                        ),
                                        onPressed:
                                            _importingRuns.contains(run['id'])
                                            ? null
                                            : () => _importCustomEarnings(
                                                period['id'] as String,
                                                run['id'] as String,
                                                List<Map<String, dynamic>>.from(
                                                  _runDetails[run['id']]?['attendance']
                                                          as List? ??
                                                      const [],
                                                ),
                                              ),
                                        icon: const Icon(
                                          Icons.card_giftcard_outlined,
                                        ),
                                        label: Text(
                                          _periodText(
                                            context,
                                            'إدخال الإضافات المخصصة',
                                            'Enter custom earnings',
                                            'Saisir les gains personnalisés',
                                          ),
                                        ),
                                      ),
                                    if (widget.company.canManage)
                                      OutlinedButton.icon(
                                        key: ValueKey(
                                          'payroll-approved-legal-deductions-${run['id']}',
                                        ),
                                        onPressed:
                                            _importingRuns.contains(run['id'])
                                            ? null
                                            : () => _importApprovedLegalDeductions(
                                                period['id'] as String,
                                                run['id'] as String,
                                                List<Map<String, dynamic>>.from(
                                                  _runDetails[run['id']]?['attendance']
                                                          as List? ??
                                                      const [],
                                                ),
                                              ),
                                        icon: const Icon(Icons.gavel_outlined),
                                        label: Text(
                                          _periodText(
                                            context,
                                            'إدخال حسميات قانونية معتمدة',
                                            'Enter approved legal deductions',
                                            'Saisir les retenues légales approuvées',
                                          ),
                                        ),
                                      ),
                                    if (widget.company.canManage)
                                      OutlinedButton.icon(
                                        key: ValueKey(
                                          'payroll-custom-deductions-${run['id']}',
                                        ),
                                        onPressed:
                                            _importingRuns.contains(run['id'])
                                            ? null
                                            : () => _importCustomDeductions(
                                                period['id'] as String,
                                                run['id'] as String,
                                                List<Map<String, dynamic>>.from(
                                                  _runDetails[run['id']]?['attendance']
                                                          as List? ??
                                                      const [],
                                                ),
                                              ),
                                        icon: const Icon(
                                          Icons.remove_circle_outline,
                                        ),
                                        label: Text(
                                          _periodText(
                                            context,
                                            'إدخال حسميات مخصّصة',
                                            'Enter custom deductions',
                                            'Saisir les retenues personnalisées',
                                          ),
                                        ),
                                      ),
                                    FilledButton.icon(
                                      key: ValueKey(
                                        'payroll-calculate-${run['id']}',
                                      ),
                                      onPressed:
                                          _calculatingRuns.contains(run['id'])
                                          ? null
                                          : () => _calculateRun(
                                              period['id'] as String,
                                              run['id'] as String,
                                            ),
                                      icon: _calculatingRuns.contains(run['id'])
                                          ? const SizedBox.square(
                                              dimension: 16,
                                              child: CircularProgressIndicator(
                                                strokeWidth: 2,
                                              ),
                                            )
                                          : const Icon(
                                              Icons.calculate_outlined,
                                            ),
                                      label: Text(
                                        _periodText(
                                          context,
                                          'احتساب من الحضور والعقود',
                                          'Calculate from attendance and contracts',
                                          'Calculer selon les présences et les contrats',
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            if (widget.company.canManage &&
                                {
                                  'calculation',
                                  'validation',
                                }.contains(run['status']))
                              if (_runDetails[run['id']]
                                  case final Map<String, dynamic> details)
                                Padding(
                                  padding: const EdgeInsetsDirectional.only(
                                    start: 16,
                                    end: 16,
                                    bottom: 12,
                                  ),
                                  child: Align(
                                    alignment: AlignmentDirectional.centerEnd,
                                    child: OutlinedButton.icon(
                                      key: ValueKey(
                                        'payroll-recalculate-${run['id']}',
                                      ),
                                      onPressed:
                                          _calculatingRuns.contains(run['id'])
                                          ? null
                                          : () => _recalculateRun(
                                              period['id'] as String,
                                              run['id'] as String,
                                              details,
                                            ),
                                      icon: const Icon(Icons.refresh_outlined),
                                      label: Text(
                                        _periodText(
                                          context,
                                          'إعادة احتساب موظف أو مجموعة',
                                          'Recalculate employee or group',
                                          'Recalculer un ou plusieurs employés',
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                            if (run['status'] == 'calculation' &&
                                (_runDetails[run['id']]?['issues'] as List? ??
                                        const [])
                                    .isEmpty)
                              _transitionButton(
                                context,
                                run,
                                period,
                                'review',
                                'إرسال للمراجعة',
                                'Submit for review',
                                'Soumettre à la revue',
                                Icons.fact_check_outlined,
                              ),
                            if (run['status'] == 'review')
                              _transitionButton(
                                context,
                                run,
                                period,
                                'approval',
                                'اعتماد الراتب',
                                'Approve payroll',
                                'Approuver la paie',
                                Icons.verified_outlined,
                              ),
                            if (run['status'] == 'approval')
                              _transitionButton(
                                context,
                                run,
                                period,
                                'locked',
                                'إقفال الراتب',
                                'Lock payroll',
                                'Verrouiller la paie',
                                Icons.lock_outline,
                              ),
                            if (_loadingDetails.contains(run['id']))
                              const Padding(
                                padding: EdgeInsets.all(16),
                                child: Center(
                                  child: CircularProgressIndicator(),
                                ),
                              )
                            else if (_runDetails[run['id']] case final details?)
                              _buildRunDetails(context, details),
                          ],
                        ),
                  ],
                ),
              ),
          if (!_loading && _periods.isNotEmpty && _hasMorePeriods)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Center(
                child: OutlinedButton.icon(
                  key: const ValueKey('payroll-history-load-older'),
                  onPressed: _loadingOlderPeriods
                      ? null
                      : _loadOlderPayrollPeriods,
                  icon: _loadingOlderPeriods
                      ? const SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.history),
                  label: Text(
                    _periodText(
                      context,
                      'تحميل الفترات الأقدم',
                      'Load older periods',
                      'Charger les périodes plus anciennes',
                    ),
                  ),
                ),
              ),
            ),
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    _periodText(
                      context,
                      'سياسة حسم الضمان الاجتماعي NSSF',
                      'NSSF employee contribution policy',
                      'Règle de cotisation salariale NSSF',
                    ),
                    style: theme.textTheme.titleMedium,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    _periodText(
                      context,
                      'لا توجد نسب افتراضية. أدخل القاعدة التي راجعتموها قانونياً ومصدرها الرسمي. تنطبق على الموظف الذي لديه رقم ضمان وتاريخ تسجيل، وتُحسب من رموز الأجور التي تحددها هنا. أي نقص بالسياسة أو تغيير خلالها يوقف اعتماد التشغيل للمراجعة.',
                      'There are no default rates. Enter your legally reviewed rule and its official source. It applies to employees with an NSSF number and registration date, using only the earning codes selected here. Missing rules or mid-period changes hold payroll for review.',
                      'Aucun taux par défaut. Saisissez la règle vérifiée juridiquement et sa source officielle. Elle s’applique aux employés ayant un numéro NSSF et une date d’inscription, uniquement aux codes de gains choisis. Une règle manquante ou modifiée en cours de période bloque la validation.',
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    _periodText(
                      context,
                      'نسبة صاحب العمل اختيارية وتُدخل بعد المراجعة. إذا تُركت فارغة، لا تُحتسب مساهمة صاحب العمل؛ وكلفة صاحب العمل المعروضة تشمل المساهمات المضبوطة فقط.',
                      'The employer rate is optional and must be reviewed before entry. When blank, no employer contribution is calculated; displayed employer cost includes only configured contributions.',
                      'Le taux employeur est facultatif et doit être vérifié avant saisie. S’il est vide, aucune cotisation employeur n’est calculée; le coût affiché comprend uniquement les cotisations configurées.',
                    ),
                  ),
                  if (widget.company.canManage) const SizedBox(height: 12),
                  if (widget.company.canManage) TextField(
                    key: const ValueKey('nssf-policy-effective-date'),
                    controller: _nssfPolicyDateText,
                    readOnly: true,
                    decoration: InputDecoration(
                      labelText: _periodText(
                        context,
                        'ساري من',
                        'Effective from',
                        'Applicable à partir du',
                      ),
                      suffixIcon: const Icon(Icons.calendar_month_outlined),
                    ),
                    onTap: _saving
                        ? null
                        : () => _pickNssfDate(reviewed: false),
                  ),
                  if (widget.company.canManage) const SizedBox(height: 10),
                  if (widget.company.canManage) LayoutBuilder(
                    builder: (context, constraints) {
                      final fields = [
                        TextField(
                          key: const ValueKey('nssf-policy-currency'),
                          controller: _nssfCurrency,
                          textCapitalization: TextCapitalization.characters,
                          decoration: const InputDecoration(
                            labelText: 'Currency (e.g. LBP)',
                          ),
                        ),
                        TextField(
                          key: const ValueKey('nssf-policy-rate'),
                          controller: _nssfEmployeeRate,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          decoration: const InputDecoration(
                            labelText: 'Employee rate (%)',
                          ),
                        ),
                        TextField(
                          key: const ValueKey('nssf-policy-employer-rate'),
                          controller: _nssfEmployerRate,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          decoration: InputDecoration(
                            labelText: _periodText(
                              context,
                              'نسبة صاحب العمل (%) — اختيارية',
                              'Employer rate (%) — optional',
                              'Taux employeur (%) — facultatif',
                            ),
                          ),
                        ),
                        TextField(
                          key: const ValueKey('nssf-policy-wage-cap'),
                          controller: _nssfWageCap,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          decoration: const InputDecoration(
                            labelText: 'Wage cap (blank = no cap)',
                          ),
                        ),
                      ];
                      if (constraints.maxWidth < 760) {
                        return Column(
                          children: [
                            for (var i = 0; i < fields.length; i++) ...[
                              fields[i],
                              if (i < fields.length - 1)
                                const SizedBox(height: 8),
                            ],
                          ],
                        );
                      }
                      return Row(
                        children: [
                          Expanded(child: fields[0]),
                          const SizedBox(width: 10),
                          Expanded(child: fields[1]),
                          const SizedBox(width: 10),
                          Expanded(child: fields[2]),
                          const SizedBox(width: 10),
                          Expanded(child: fields[3]),
                        ],
                      );
                    },
                  ),
                  if (widget.company.canManage) const SizedBox(height: 10),
                  if (widget.company.canManage) TextField(
                    key: const ValueKey('nssf-policy-eligible-codes'),
                    controller: _nssfEligibleCodes,
                    decoration: InputDecoration(
                      labelText: _periodText(
                        context,
                        'رموز الأجور الخاضعة مفصولة بفاصلة',
                        'Eligible earning codes, comma separated',
                        'Codes de gains concernés, séparés par des virgules',
                      ),
                      helperText: 'base_salary, commission, custom_earning',
                    ),
                  ),
                  if (widget.company.canManage) const SizedBox(height: 10),
                  if (widget.company.canManage) TextField(
                    key: const ValueKey('nssf-policy-legal-reference'),
                    controller: _nssfLegalReference,
                    decoration: InputDecoration(
                      labelText: _periodText(
                        context,
                        'المرجع القانوني / رقم المذكرة',
                        'Legal reference / memo number',
                        'Référence légale / numéro de note',
                      ),
                    ),
                  ),
                  if (widget.company.canManage) const SizedBox(height: 10),
                  if (widget.company.canManage) TextField(
                    key: const ValueKey('nssf-policy-legal-source'),
                    controller: _nssfLegalSourceUrl,
                    keyboardType: TextInputType.url,
                    decoration: const InputDecoration(
                      labelText: 'Official legal source URL (HTTPS)',
                    ),
                  ),
                  if (widget.company.canManage) const SizedBox(height: 10),
                  if (widget.company.canManage) TextField(
                    key: const ValueKey('nssf-policy-reviewed-date'),
                    controller: _nssfReviewedDateText,
                    readOnly: true,
                    decoration: InputDecoration(
                      labelText: _periodText(
                        context,
                        'تاريخ المراجعة القانونية',
                        'Legal review date',
                        'Date de vérification juridique',
                      ),
                      suffixIcon: const Icon(Icons.event_available_outlined),
                    ),
                    onTap: _saving ? null : () => _pickNssfDate(reviewed: true),
                  ),
                  if (widget.company.canManage) const SizedBox(height: 12),
                  if (widget.company.canManage) Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: FilledButton.icon(
                      key: const ValueKey('nssf-policy-save'),
                      onPressed: _saving ? null : _saveNssfPolicy,
                      icon: const Icon(Icons.add_circle_outline),
                      label: Text(
                        _periodText(
                          context,
                          'حفظ سياسة ضمان جديدة',
                          'Save NSSF policy',
                          'Enregistrer la règle NSSF',
                        ),
                      ),
                    ),
                  ),
                  if (_nssfPolicies.isNotEmpty) ...[
                    const Divider(height: 24),
                    for (final policy in _nssfPolicies)
                      ListTile(
                        dense: true,
                        leading: const Icon(Icons.health_and_safety_outlined),
                        title: Text(
                          '${policy['effective_from']} · ${policy['currency']} · '
                          '${((policy['employee_rate_basis_points'] as int) / 100).toStringAsFixed(2)}% · '
                          '${_periodText(context, 'صاحب العمل', 'employer', 'employeur')}: '
                          '${policy['employer_rate_basis_points'] is int ? '${((policy['employer_rate_basis_points'] as int) / 100).toStringAsFixed(2)}%' : _periodText(context, 'غير محدد', 'not configured', 'non configuré')} · '
                          '${_periodText(context, 'سقف', 'cap', 'plafond')}: '
                          '${policy['wage_base_cap_minor'] == null ? _periodText(context, 'بلا سقف', 'none', 'aucun') : _minorRate(policy['wage_base_cap_minor'])}',
                        ),
                        subtitle: Text(
                          '${policy['legal_reference']} · ${policy['legal_reviewed_on']}\n'
                          '${(policy['eligible_earning_codes'] as List).join(', ')}',
                        ),
                      ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    _periodText(
                      context,
                      'سياسة ضريبة الرواتب',
                      'Payroll income-tax policy',
                      'Règle d’impôt sur les salaires',
                    ),
                    style: theme.textTheme.titleMedium,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    _periodText(
                      context,
                      'أدخل الشرائح والبدلات بعد مراجعتها قانونياً. المبالغ بالليرة اللبنانية؛ اكتب كل شريحة كسطر: الحد السنوي:النسبة، وآخر حد يكون *. لا تُستخدم أسعار افتراضية.',
                      'Enter legally reviewed bands and allowances. Amounts are LBP; enter each band as annual limit:rate percent, with * as the final limit. No default FX rate is assumed.',
                      'Saisissez les tranches et abattements vérifiés. Montants en LBP; format limite annuelle:taux, avec * comme dernière limite. Aucun taux FX par défaut.',
                    ),
                  ),
                  if (widget.company.canManage) const SizedBox(height: 12),
                  if (widget.company.canManage) TextField(
                    key: const ValueKey('tax-policy-effective-date'),
                    controller: _taxPolicyDateText,
                    readOnly: true,
                    decoration: InputDecoration(
                      labelText: _periodText(
                        context,
                        'ساري من',
                        'Effective from',
                        'Applicable à partir du',
                      ),
                      suffixIcon: const Icon(Icons.calendar_month_outlined),
                    ),
                    onTap: _saving ? null : () => _pickTaxDate('effective'),
                  ),
                  if (widget.company.canManage) const SizedBox(height: 10),
                  if (widget.company.canManage) TextField(
                    key: const ValueKey('tax-policy-brackets'),
                    controller: _taxBrackets,
                    minLines: 3,
                    maxLines: 6,
                    decoration: InputDecoration(
                      labelText: _periodText(
                        context,
                        'شرائح الضريبة السنوية بالليرة والنسبة %',
                        'Annual tax bands (LBP limit: rate %)',
                        'Tranches annuelles (limite LBP : taux %)',
                      ),
                      helperText: '6000000:2\n15000000:4\n*:20',
                    ),
                  ),
                  if (widget.company.canManage) const SizedBox(height: 10),
                  if (widget.company.canManage) TextField(
                    key: const ValueKey('tax-policy-piecework-rate'),
                    controller: _taxPieceworkRate,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: InputDecoration(
                      labelText: _periodText(
                        context,
                        'نسبة ضريبة الأجر المقطوع % (اختياري)',
                        'Piecework tax rate % (optional)',
                        'Taux sur salaire à la pièce % (facultatif)',
                      ),
                      helperText: _periodText(
                        context,
                        'مطلوبة لموظف الأجر المقطوع؛ لا تُستخدم قيمة افتراضية. أدخلها بعد مراجعة المصدر القانوني.',
                        'Required for piecework employees; no default is used. Enter only after reviewing the legal source.',
                        'Requis pour le salaire à la pièce; aucune valeur par défaut. Saisissez après vérification de la source juridique.',
                      ),
                    ),
                  ),
                  if (widget.company.canManage) const SizedBox(height: 10),
                  if (widget.company.canManage) TextField(
                    key: const ValueKey('tax-policy-codes'),
                    controller: _taxEligibleCodes,
                    decoration: InputDecoration(
                      labelText: _periodText(
                        context,
                        'رموز الأجور الخاضعة مفصولة بفاصلة',
                        'Taxable earning codes, comma separated',
                        'Codes de gains imposables, séparés par des virgules',
                      ),
                    ),
                  ),
                  if (widget.company.canManage) const SizedBox(height: 10),
                  if (widget.company.canManage) TextField(
                    key: const ValueKey('tax-policy-exempt-codes'),
                    controller: _taxExemptCodes,
                    decoration: InputDecoration(
                      labelText: _periodText(
                        context,
                        'رموز الأجور المعفاة قانونياً مفصولة بفاصلة',
                        'Legally exempt earning codes, comma separated',
                        'Codes de gains légalement exonérés, séparés par des virgules',
                      ),
                      helperText: _periodText(
                        context,
                        'كل رمز غير مدرج هنا أو ضمن الخاضع يوقف الاحتساب للمراجعة.',
                        'Every earning code must be marked taxable or explicitly exempt; unmapped codes hold payroll.',
                        'Chaque code doit être imposable ou explicitement exonéré; un code non classé bloque la paie.',
                      ),
                    ),
                  ),
                  if (widget.company.canManage) const SizedBox(height: 10),
                  if (widget.company.canManage) LayoutBuilder(
                    builder: (context, constraints) {
                      final fields = [
                        TextField(
                          key: const ValueKey('tax-policy-personal'),
                          controller: _taxPersonalAllowance,
                          keyboardType: TextInputType.number,
                          decoration: InputDecoration(
                            labelText: _periodText(
                              context,
                              'الحسم الشخصي السنوي (LBP)',
                              'Annual personal allowance (LBP)',
                              'Abattement personnel annuel (LBP)',
                            ),
                          ),
                        ),
                        TextField(
                          key: const ValueKey('tax-policy-spouse'),
                          controller: _taxSpouseAllowance,
                          keyboardType: TextInputType.number,
                          decoration: InputDecoration(
                            labelText: _periodText(
                              context,
                              'حسم الزوج/ة السنوي (LBP)',
                              'Annual spouse allowance (LBP)',
                              'Abattement annuel conjoint (LBP)',
                            ),
                          ),
                        ),
                        TextField(
                          key: const ValueKey('tax-policy-child'),
                          controller: _taxChildAllowance,
                          keyboardType: TextInputType.number,
                          decoration: InputDecoration(
                            labelText: _periodText(
                              context,
                              'حسم الطفل السنوي (LBP)',
                              'Annual child allowance (LBP)',
                              'Abattement annuel enfant (LBP)',
                            ),
                          ),
                        ),
                        TextField(
                          key: const ValueKey('tax-policy-daily'),
                          controller: _taxDailyAllowance,
                          keyboardType: TextInputType.number,
                          decoration: InputDecoration(
                            labelText: _periodText(
                              context,
                              'حسم اليوم للعامل اليومي/بالساعة (LBP)',
                              'Per-day allowance for daily/hourly employees (LBP)',
                              'Abattement journalier (LBP)',
                            ),
                          ),
                        ),
                      ];
                      if (constraints.maxWidth < 760) {
                        return Column(
                          children: [
                            for (final field in fields)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 8),
                                child: field,
                              ),
                          ],
                        );
                      }
                      return Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        children: [
                          for (final field in fields)
                            SizedBox(
                              width: (constraints.maxWidth - 10) / 2,
                              child: field,
                            ),
                        ],
                      );
                    },
                  ),
                  if (widget.company.canManage) const SizedBox(height: 10),
                  if (widget.company.canManage) TextField(
                    key: const ValueKey('tax-policy-reference'),
                    controller: _taxLegalReference,
                    decoration: InputDecoration(
                      labelText: _periodText(
                        context,
                        'المرجع القانوني',
                        'Legal reference',
                        'Référence légale',
                      ),
                    ),
                  ),
                  if (widget.company.canManage) const SizedBox(height: 8),
                  if (widget.company.canManage) TextField(
                    key: const ValueKey('tax-policy-source'),
                    controller: _taxLegalSource,
                    keyboardType: TextInputType.url,
                    decoration: const InputDecoration(
                      labelText: 'Official source URL (HTTPS)',
                    ),
                  ),
                  if (widget.company.canManage) const SizedBox(height: 8),
                  if (widget.company.canManage) TextField(
                    key: const ValueKey('tax-policy-review-date'),
                    controller: _taxReviewedDateText,
                    readOnly: true,
                    decoration: InputDecoration(
                      labelText: _periodText(
                        context,
                        'تاريخ المراجعة القانونية',
                        'Legal review date',
                        'Date de vérification juridique',
                      ),
                      suffixIcon: const Icon(Icons.event_available_outlined),
                    ),
                    onTap: _saving ? null : () => _pickTaxDate('reviewed'),
                  ),
                  if (widget.company.canManage) Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: FilledButton.icon(
                      key: const ValueKey('tax-policy-save'),
                      onPressed: _saving ? null : _saveTaxPolicy,
                      icon: const Icon(Icons.add_circle_outline),
                      label: Text(
                        _periodText(
                          context,
                          'حفظ سياسة الضريبة',
                          'Save tax policy',
                          'Enregistrer la règle fiscale',
                        ),
                      ),
                    ),
                  ),
                  if (_taxPolicies.isNotEmpty) ...[
                    const Divider(height: 24),
                    for (final policy in _taxPolicies)
                      ListTile(
                        dense: true,
                        leading: const Icon(Icons.receipt_long_outlined),
                        title: Text(
                          '${policy['effective_from']} · ${policy['legal_reference']}',
                        ),
                        subtitle: Text(
                          'Taxable: ${(policy['eligible_earning_codes'] as List).join(', ')} · Exempt: ${(policy['exempt_earning_codes'] as List).join(', ')} · Piecework rate (bp): ${policy['piecework_rate_basis_points'] ?? 'unset'} · ${policy['legal_reviewed_on']}',
                        ),
                      ),
                  ],
                  const Divider(height: 28),
                  Text(
                    _periodText(
                      context,
                      'سعر تحويل ضريبي موثّق',
                      'Reviewed tax FX rate',
                      'Taux FX fiscal vérifié',
                    ),
                    style: theme.textTheme.titleSmall,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    _periodText(
                      context,
                      'أدخل سعر مصرف لبنان الموثّق للشهر ككسر دقيق: ليرة/وحدة. يشترط مصدر HTTPS وتاريخ مراجعة.',
                      'Enter the sourced BDL rate for the month as an exact ratio: LBP per currency unit. HTTPS source and review date are required.',
                      'Saisissez le taux BDL sourcé du mois comme rapport exact : LBP par unité. Source HTTPS et date de vérification requises.',
                    ),
                  ),
                  if (widget.company.canManage) const SizedBox(height: 8),
                  if (widget.company.canManage) LayoutBuilder(
                    builder: (context, constraints) {
                      final fields = [
                        TextField(
                          key: const ValueKey('tax-fx-month'),
                          controller: _taxFxMonthText,
                          readOnly: true,
                          decoration: InputDecoration(
                            labelText: _periodText(
                              context,
                              'شهر السعر',
                              'Rate month',
                              'Mois du taux',
                            ),
                            suffixIcon: const Icon(
                              Icons.calendar_month_outlined,
                            ),
                          ),
                          onTap: _saving
                              ? null
                              : () => _pickTaxDate('fx_month'),
                        ),
                        TextField(
                          key: const ValueKey('tax-fx-currency'),
                          controller: _taxFxCurrency,
                          textCapitalization: TextCapitalization.characters,
                          decoration: const InputDecoration(
                            labelText: 'Currency (e.g. USD)',
                          ),
                        ),
                        TextField(
                          key: const ValueKey('tax-fx-ratio'),
                          controller: _taxFxRatio,
                          decoration: const InputDecoration(
                            labelText: 'LBP per unit ratio (e.g. 89500/1)',
                          ),
                        ),
                      ];
                      if (constraints.maxWidth < 760) {
                        return Column(
                          children: [
                            for (final field in fields)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 8),
                                child: field,
                              ),
                          ],
                        );
                      }
                      return Row(
                        children: [
                          for (var i = 0; i < fields.length; i++)
                            Expanded(
                              child: Padding(
                                padding: EdgeInsetsDirectional.only(
                                  end: i == fields.length - 1 ? 0 : 8,
                                ),
                                child: fields[i],
                              ),
                            ),
                        ],
                      );
                    },
                  ),
                  if (widget.company.canManage) TextField(
                    key: const ValueKey('tax-fx-reference'),
                    controller: _taxFxReference,
                    decoration: InputDecoration(
                      labelText: _periodText(
                        context,
                        'مرجع السعر',
                        'Rate reference',
                        'Référence du taux',
                      ),
                    ),
                  ),
                  if (widget.company.canManage) const SizedBox(height: 8),
                  if (widget.company.canManage) TextField(
                    key: const ValueKey('tax-fx-source'),
                    controller: _taxFxSource,
                    keyboardType: TextInputType.url,
                    decoration: const InputDecoration(
                      labelText: 'Official FX source URL (HTTPS)',
                    ),
                  ),
                  if (widget.company.canManage) const SizedBox(height: 8),
                  if (widget.company.canManage) TextField(
                    key: const ValueKey('tax-fx-review-date'),
                    controller: _taxFxReviewedDateText,
                    readOnly: true,
                    decoration: InputDecoration(
                      labelText: _periodText(
                        context,
                        'تاريخ المراجعة',
                        'Review date',
                        'Date de vérification',
                      ),
                      suffixIcon: const Icon(Icons.event_available_outlined),
                    ),
                    onTap: _saving ? null : () => _pickTaxDate('fx_reviewed'),
                  ),
                  if (widget.company.canManage) Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: FilledButton.icon(
                      key: const ValueKey('tax-fx-save'),
                      onPressed: _saving ? null : _saveTaxFxRate,
                      icon: const Icon(Icons.add_circle_outline),
                      label: Text(
                        _periodText(
                          context,
                          'حفظ سعر التحويل',
                          'Save FX rate',
                          'Enregistrer le taux FX',
                        ),
                      ),
                    ),
                  ),
                  if (_taxFxRates.isNotEmpty) ...[
                    const Divider(height: 20),
                    for (final rate in _taxFxRates)
                      ListTile(
                        dense: true,
                        leading: const Icon(Icons.currency_exchange),
                        title: Text(
                          '${rate['tax_month']} · ${rate['currency']} · ${rate['lbp_per_currency_unit_numerator']}/${rate['lbp_per_currency_unit_denominator']}',
                        ),
                        subtitle: Text(
                          '${rate['rate_source_reference']} · ${rate['reviewed_on']}',
                        ),
                      ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _transitionButton(
    BuildContext context,
    Map<String, dynamic> run,
    Map<String, dynamic> period,
    String status,
    String ar,
    String en,
    String fr,
    IconData icon,
  ) => Padding(
    padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 12),
    child: Align(
      alignment: AlignmentDirectional.centerEnd,
      child: FilledButton.tonalIcon(
        key: ValueKey('payroll-transition-$status-${run['id']}'),
        onPressed: _transitioningRuns.contains(run['id'])
            ? null
            : () => _transitionRun(
                period['id'] as String,
                run['id'] as String,
                status,
              ),
        icon: _transitioningRuns.contains(run['id'])
            ? const SizedBox.square(
                dimension: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : Icon(icon),
        label: Text(_periodText(context, ar, en, fr)),
      ),
    ),
  );

  Widget _accountingExportButton(
    BuildContext context,
    Map<String, dynamic> run,
    Map<String, dynamic> period,
  ) => Padding(
    padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 12),
    child: Align(
      alignment: AlignmentDirectional.centerEnd,
      child: FilledButton.tonalIcon(
        key: ValueKey('payroll-accounting-export-${run['id']}'),
        onPressed: _exportingRuns.contains(run['id'])
            ? null
            : () => _exportAccounting(
                period['id'] as String,
                run['id'] as String,
              ),
        icon: _exportingRuns.contains(run['id'])
            ? const SizedBox.square(
                dimension: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Icon(Icons.download_outlined),
        label: Text(
          _periodText(
            context,
            run['status'] == 'accounting_exported'
                ? 'تنزيل ملف التصدير المحاسبي'
                : 'تصدير الرواتب للمحاسبة',
            run['status'] == 'accounting_exported'
                ? 'Download accounting export'
                : 'Export payroll to accounting',
            run['status'] == 'accounting_exported'
                ? 'Télécharger l’export comptable'
                : 'Exporter la paie en comptabilité',
          ),
        ),
      ),
    ),
  );

  List<Widget> _correctionControls(
    BuildContext context,
    Map<String, dynamic> run,
    Map<String, dynamic> period,
  ) {
    final runId = run['id'] as String;
    final details = _runDetails[runId];
    final corrections = (details?['corrections'] as List? ?? const [])
        .cast<Map>();
    final activeCorrection = corrections.any(
      (item) => item['status'] == 'pending' || item['status'] == 'approved',
    );
    final widgets = <Widget>[];
    if (run['status'] == 'locked' && details != null && !activeCorrection) {
      final totals = Map<String, dynamic>.from(details['totals'] as Map);
      final canRecordPayment =
          widget.company.canManage &&
          totals.values.any((value) {
            final amount = BigInt.tryParse(
              '${value['outstanding_minor'] ?? value['net_minor']}',
            );
            return amount != null && amount > BigInt.zero;
          });
      if (canRecordPayment) {
        widgets.add(
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 12),
            child: Align(
              alignment: AlignmentDirectional.centerEnd,
              child: FilledButton.icon(
                key: ValueKey('payroll-payment-record-$runId'),
                onPressed: _recordingPayments.contains(runId)
                    ? null
                    : () => _recordPayment(
                        period['id'] as String,
                        runId,
                        details,
                      ),
                icon: _recordingPayments.contains(runId)
                    ? const SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.payments_outlined),
                label: Text(
                  _periodText(
                    context,
                    'تسجيل دفع',
                    'Record payment',
                    'Enregistrer le paiement',
                  ),
                ),
              ),
            ),
          ),
        );
      }
      widgets.add(
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 12),
          child: Align(
            alignment: AlignmentDirectional.centerEnd,
            child: FilledButton.tonalIcon(
              key: ValueKey('payroll-correction-request-$runId'),
              onPressed: _requestingCorrectionRuns.contains(runId)
                  ? null
                  : () => _requestCorrection(period['id'] as String, runId),
              icon: const Icon(Icons.edit_note_outlined),
              label: Text(
                _periodText(
                  context,
                  'طلب تصحيح معتمد',
                  'Request approved correction',
                  'Demander une correction approuvée',
                ),
              ),
            ),
          ),
        ),
      );
    }
    for (final item in corrections) {
      final correctionId = item['id'] as String;
      final status = item['status'] as String;
      widgets.add(
        Card(
          key: ValueKey('payroll-correction-$correctionId'),
          margin: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 12),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _periodText(
                    context,
                    'طلب تصحيح: ${_correctionStatus(context, status)}',
                    'Correction request: ${_correctionStatus(context, status)}',
                    'Demande de correction : ${_correctionStatus(context, status)}',
                  ),
                ),
                const SizedBox(height: 6),
                Text('${item['reason']}'),
                if (status == 'pending') ...[
                  const SizedBox(height: 8),
                  Text(
                    _periodText(
                      context,
                      'يعتمد الطلب مستخدم مستقل عن مقدّم الطلب.',
                      'An approver independent from the requester must decide.',
                      'Un approbateur distinct du demandeur doit décider.',
                    ),
                  ),
                  if (widget.company.canManage)
                    Wrap(
                      spacing: 8,
                      children: [
                        OutlinedButton.icon(
                          key: ValueKey(
                            'payroll-correction-reject-$correctionId',
                          ),
                          onPressed: _decidingCorrections.contains(correctionId)
                              ? null
                              : () => _decideCorrection(
                                  period['id'] as String,
                                  runId,
                                  correctionId,
                                  'rejected',
                                ),
                          icon: const Icon(Icons.close_outlined),
                          label: Text(
                            _periodText(context, 'رفض', 'Reject', 'Rejeter'),
                          ),
                        ),
                        FilledButton.tonalIcon(
                          key: ValueKey(
                            'payroll-correction-approve-$correctionId',
                          ),
                          onPressed: _decidingCorrections.contains(correctionId)
                              ? null
                              : () => _decideCorrection(
                                  period['id'] as String,
                                  runId,
                                  correctionId,
                                  'approved',
                                ),
                          icon: const Icon(Icons.verified_outlined),
                          label: Text(
                            _periodText(
                              context,
                              'اعتماد',
                              'Approve',
                              'Approuver',
                            ),
                          ),
                        ),
                      ],
                    ),
                ],
                if (status == 'approved')
                  Text(
                    _periodText(
                      context,
                      'تشغيل التصحيح: ${item['corrective_run_id']}',
                      'Corrective run: ${item['corrective_run_id']}',
                      'Traitement correctif : ${item['corrective_run_id']}',
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    }
    return widgets;
  }

  String _correctionStatus(BuildContext context, String status) =>
      switch (status) {
        'pending' => _periodText(
          context,
          'بانتظار الاعتماد',
          'Pending',
          'En attente',
        ),
        'approved' => _periodText(context, 'معتمد', 'Approved', 'Approuvée'),
        'rejected' => _periodText(context, 'مرفوض', 'Rejected', 'Rejetée'),
        _ => status,
      };

  Widget _buildRunDetails(BuildContext context, Map<String, dynamic> details) {
    final run = Map<String, dynamic>.from(details['run'] as Map);
    final lines = (details['lines'] as List).cast<Map>();
    final employees = (details['employees'] as List? ?? const []).cast<Map>();
    final issues = (details['issues'] as List).cast<Map>();
    final totals = Map<String, dynamic>.from(details['totals'] as Map);
    final transitions = (details['transitions'] as List? ?? const [])
        .cast<Map>();
    final attendance = (details['attendance'] as List? ?? const []).cast<Map>();
    final payments = (details['payments'] as List? ?? const []).cast<Map>();
    final registerRows = PayrollRegisterExport.rows(
      employees: employees,
      lines: lines,
      locale: Localizations.localeOf(context).languageCode,
    );
    final canExportRegister = {'approved', 'locked'}.contains(run['status']);
    final paymentStatusLabel = _paymentStatusLabel(
      context,
      '${run['payment_status'] ?? 'unpaid'}',
    );
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (totals.isNotEmpty) ...[
            Text(
              _periodText(
                context,
                'المجاميع حسب العملة',
                'Totals by currency',
                'Totaux par devise',
              ),
              style: Theme.of(context).textTheme.titleSmall,
            ),
            Text(
              _periodText(
                context,
                'حالة الدفع: $paymentStatusLabel',
                'Payment status: $paymentStatusLabel',
                'État du paiement : $paymentStatusLabel',
              ),
            ),
            for (final entry in totals.entries)
              ListTile(
                dense: true,
                isThreeLine: true,
                title: Text(entry.key),
                trailing: Text(
                  '${_periodText(context, 'الصافي', 'Net salary', 'Net')}:\n${_money('${entry.value['net_minor']}')}',
                  textAlign: TextAlign.end,
                ),
                subtitle: Text(
                  '${_periodText(context, 'إجمالي الأجر / الاستحقاقات قبل الحسم', 'Gross pay / total earnings', 'Brut / gains totaux')}: ${_money('${entry.value['earnings_minor']}')}\n'
                  '${_periodText(context, 'مساهمات صاحب العمل', 'Employer contributions', 'Cotisations employeur')}: ${_money(entry.value['employer_contributions_minor']?.toString() ?? '0')} · '
                  '${_periodText(context, 'كلفة صاحب العمل', 'Employer cost', 'Coût employeur')}: ${_money(entry.value['employer_cost_minor']?.toString() ?? entry.value['earnings_minor'].toString())}\n'
                  '${_periodText(context, 'إجمالي الحسميات', 'Total deductions', 'Total des retenues')}: ${_money(entry.value['deductions_minor']?.toString() ?? '0')} · '
                  '${_periodText(context, 'المدفوع', 'Paid', 'Payé')}: ${_money(entry.value['paid_minor']?.toString() ?? '0')} · '
                  '${_periodText(context, 'المتبقي', 'Outstanding', 'Restant')}: ${_money(entry.value['outstanding_minor']?.toString() ?? entry.value['net_minor'].toString())}',
                ),
              ),
          ],
          if (employees.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(
              _periodText(
                context,
                'سجل الرواتب حسب الموظف والعملة',
                'Payroll register by employee and currency',
                'Registre de paie par salarié et devise',
              ),
              style: Theme.of(context).textTheme.titleSmall,
            ),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: OutlinedButton.icon(
                key: ValueKey('payroll-register-export-${run['id']}'),
                onPressed: canExportRegister
                    ? () => _exportPayrollRegister(context, run, registerRows)
                    : null,
                icon: const Icon(Icons.table_view_outlined),
                label: Text(
                  _periodText(
                    context,
                    'تصدير سجل الرواتب CSV',
                    'Export payroll register CSV',
                    'Exporter le registre CSV',
                  ),
                ),
              ),
            ),
            if (!canExportRegister)
              Text(
                _periodText(
                  context,
                  'يتاح السجل بعد اعتماد الرواتب أو قفلها.',
                  'The register is available after payroll approval or lock.',
                  'Le registre est disponible après approbation ou verrouillage.',
                ),
              )
            else if (registerRows.isEmpty)
              Text(
                _periodText(
                  context,
                  'لا توجد بنود استحقاق أو حسم في هذا التشغيل.',
                  'This run has no earning or deduction lines.',
                  'Ce traitement ne contient aucune ligne de gain ou de retenue.',
                ),
              )
            else
              for (final currency
                  in registerRows.map((row) => row.currency).toSet().toList()
                    ..sort()) ...[
                Padding(
                  padding: const EdgeInsets.only(top: 8, bottom: 4),
                  child: Text(currency),
                ),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: DataTable(
                    columns: [
                      DataColumn(
                        label: Text(
                          _periodText(context, 'الموظف', 'Employee', 'Salarié'),
                        ),
                      ),
                      DataColumn(
                        label: Text(
                          _periodText(
                            context,
                            'الاستحقاقات',
                            'Earnings',
                            'Gains',
                          ),
                        ),
                        numeric: true,
                      ),
                      DataColumn(
                        label: Text(
                          _periodText(
                            context,
                            'الحسميات',
                            'Deductions',
                            'Retenues',
                          ),
                        ),
                        numeric: true,
                      ),
                      DataColumn(
                        label: Text(
                          _periodText(
                            context,
                            'الصافي',
                            'Net pay',
                            'Net à payer',
                          ),
                        ),
                        numeric: true,
                      ),
                    ],
                    rows: [
                      for (final row in registerRows.where(
                        (row) => row.currency == currency,
                      ))
                        DataRow(
                          cells: [
                            DataCell(
                              Text('${row.employeeName} · ${row.employeeNo}'),
                            ),
                            DataCell(
                              Text(_money(row.earningsMinor.toString())),
                            ),
                            DataCell(
                              Text(_money(row.deductionsMinor.toString())),
                            ),
                            DataCell(Text(_money(row.netMinor.toString()))),
                          ],
                        ),
                    ],
                  ),
                ),
              ],
          ],
          if (lines.isNotEmpty) ...[
            Text(
              _periodText(
                context,
                'بنود الرواتب',
                'Payroll lines',
                'Lignes de paie',
              ),
              style: Theme.of(context).textTheme.titleSmall,
            ),
            for (final line in lines)
              ListTile(
                dense: true,
                isThreeLine: true,
                title: Text(
                  '${line['employee_no']} · ${_payrollLineLabel(context, line['code'] as String? ?? '')}',
                ),
                trailing: Text(
                  '${line['currency']} ${_money('${line['amount_minor']}')}',
                ),
                subtitle: Text(
                  '${_periodText(context, 'طريقة الاحتساب', 'Calculation', 'Calcul')} · ${_payrollCalculationMethod(context, line['calculation_method'])}\n'
                  '${_periodText(context, 'المصدر', 'Source', 'Source')}: ${line['source_kind'] ?? '—'} · ${line['source_id'] ?? '—'}',
                ),
              ),
          ],
          if (employees.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(
              _periodText(
                context,
                'قسائم الرواتب',
                'Payslips',
                'Bulletins de paie',
              ),
              style: Theme.of(context).textTheme.titleSmall,
            ),
            for (final employee in employees)
              ListTile(
                dense: true,
                title: Text(_payslipEmployeeName(context, employee)),
                subtitle: Text(
                  '${_periodText(context, 'الرقم الوظيفي', 'Employee number', 'Matricule')}: ${employee['employee_no']}',
                ),
                trailing: IconButton(
                  key: ValueKey(
                    'payroll-payslip-${run['id']}-${employee['id']}',
                  ),
                  tooltip: _periodText(
                    context,
                    'حفظ قسيمة الراتب PDF',
                    'Save payslip PDF',
                    'Enregistrer le bulletin PDF',
                  ),
                  icon: const Icon(Icons.picture_as_pdf_outlined),
                  onPressed: {'approved', 'locked'}.contains(run['status'])
                      ? () => _savePayslip(
                          context,
                          run,
                          employee,
                          lines
                              .where(
                                (line) => line['employee_id'] == employee['id'],
                              )
                              .map((line) => Map<String, dynamic>.from(line))
                              .toList(),
                        )
                      : null,
                ),
              ),
          ],
          if ((details['income_tax'] as List? ?? const []).isNotEmpty) ...[
            Text(
              _periodText(
                context,
                'تدقيق ضريبة الرواتب',
                'Payroll tax audit',
                'Audit de l’impôt sur salaire',
              ),
              style: Theme.of(context).textTheme.titleSmall,
            ),
            for (final tax in details['income_tax'] as List)
              Builder(
                builder: (context) {
                  final rawSnapshot = tax['fx_rate_snapshot'];
                  final snapshot = rawSnapshot is Map
                      ? rawSnapshot
                      : const <Object?, Object?>{};
                  final unavailableRate = _periodText(
                    context,
                    'غير متاح/غير صالح',
                    'Unavailable/invalid',
                    'Indisponible/invalide',
                  );
                  final rates = snapshot.entries
                      .map((entry) {
                        final value = entry.value;
                        if (value is! Map) {
                          return '${entry.key}: $unavailableRate';
                        }
                        final numerator = int.tryParse(
                          value['numerator']?.toString() ?? '',
                        );
                        final denominator = int.tryParse(
                          value['denominator']?.toString() ?? '',
                        );
                        if (numerator == null ||
                            denominator == null ||
                            numerator <= 0 ||
                            denominator <= 0) {
                          return '${entry.key}: $unavailableRate';
                        }
                        return '${entry.key}: $numerator/$denominator';
                      })
                      .join(' · ');
                  final displayedRates = rates.isEmpty
                      ? unavailableRate
                      : rates;
                  final pieceworkRate =
                      tax['piecework_rate_basis_points'] == null
                      ? ''
                      : _periodText(
                          context,
                          ' · ضريبة العمل بالقطعة ${tax['piecework_rate_basis_points']} نقطة أساس',
                          ' · piecework tax ${tax['piecework_rate_basis_points']} bp',
                          ' · impôt sur le travail à la pièce ${tax['piecework_rate_basis_points']} points de base',
                        );
                  return ListTile(
                    dense: true,
                    leading: const Icon(Icons.receipt_long_outlined),
                    title: Text(
                      '${tax['employee_no']} · ${tax['method']} · ${tax['tax_year']}',
                    ),
                    subtitle: Text(
                      _periodText(
                        context,
                        'الأساس الخاضع حتى تاريخه: ل.ل. ${_money('${tax['taxable_base_to_date_lbp_minor']}')} · الضريبة المتوجبة: ل.ل. ${_money('${tax['tax_due_to_date_lbp_minor']}')} · المقتطع في هذه الفترة: ل.ل. ${_money('${tax['withholding_lbp_minor']}')} · سعر التحويل $displayedRates$pieceworkRate',
                        'Taxable base to date: LBP ${_money('${tax['taxable_base_to_date_lbp_minor']}')} · tax due: LBP ${_money('${tax['tax_due_to_date_lbp_minor']}')} · withheld this period: LBP ${_money('${tax['withholding_lbp_minor']}')} · FX rate $displayedRates$pieceworkRate',
                        'Base imposable cumulée : LBP ${_money('${tax['taxable_base_to_date_lbp_minor']}')} · impôt dû : LBP ${_money('${tax['tax_due_to_date_lbp_minor']}')} · retenue : LBP ${_money('${tax['withholding_lbp_minor']}')} · taux $displayedRates$pieceworkRate',
                      ),
                    ),
                  );
                },
              ),
          ],
          if ((details['commissions'] as List? ?? const []).isNotEmpty) ...[
            Text(
              _periodText(
                context,
                'العمولات المستوردة',
                'Imported commissions',
                'Commissions importées',
              ),
              style: Theme.of(context).textTheme.titleSmall,
            ),
            for (final commission in details['commissions'] as List)
              ListTile(
                dense: true,
                leading: const Icon(Icons.payments_outlined),
                title: Text(
                  '${commission['employee_no']} · ${commission['currency']} ${_money('${commission['amount_minor']}')}',
                ),
                subtitle: Text(
                  [
                    _periodText(
                      context,
                      'المرجع: ${commission['external_reference'] ?? '—'}',
                      'Reference: ${commission['external_reference'] ?? '—'}',
                      'Référence : ${commission['external_reference'] ?? '—'}',
                    ),
                    _componentHistoryContext(context, commission, run),
                  ].where((value) => value.isNotEmpty).join('\n'),
                ),
              ),
          ],
          if ((details['bonuses'] as List? ?? const []).isNotEmpty) ...[
            Text(
              _periodText(
                context,
                'المكافآت المستوردة',
                'Imported bonuses',
                'Primes importées',
              ),
              style: Theme.of(context).textTheme.titleSmall,
            ),
            for (final bonus in details['bonuses'] as List)
              ListTile(
                dense: true,
                leading: const Icon(Icons.card_giftcard_outlined),
                title: Text(
                  '${bonus['employee_no']} · ${bonus['currency']} ${_money('${bonus['amount_minor']}')}',
                ),
                subtitle: Text(
                  [
                    '${bonus['reason']}',
                    _componentHistoryContext(context, bonus, run),
                  ].where((value) => value.isNotEmpty).join('\n'),
                ),
              ),
          ],
          if ((details['incentives'] as List? ?? const []).isNotEmpty) ...[
            Text(
              _periodText(
                context,
                'الحوافز المستوردة',
                'Imported incentives',
                'Primes importées',
              ),
              style: Theme.of(context).textTheme.titleSmall,
            ),
            for (final incentive in details['incentives'] as List)
              ListTile(
                dense: true,
                leading: const Icon(Icons.card_giftcard_outlined),
                title: Text(
                  '${incentive['employee_no']} · ${incentive['currency']} ${_money('${incentive['amount_minor']}')}',
                ),
                subtitle: Text(
                  [
                    '${incentive['reason']}',
                    _componentHistoryContext(context, incentive, run),
                  ].where((value) => value.isNotEmpty).join('\n'),
                ),
              ),
          ],
          if ((details['earnings'] as List? ?? const []).isNotEmpty) ...[
            Text(
              _periodText(
                context,
                'الإضافات المخصصة المستوردة',
                'Imported custom earnings',
                'Primes importées',
              ),
              style: Theme.of(context).textTheme.titleSmall,
            ),
            for (final earning in details['earnings'] as List)
              ListTile(
                dense: true,
                leading: const Icon(Icons.card_giftcard_outlined),
                title: Text(
                  '${earning['employee_no']} · ${earning['earning_name']} · ${earning['currency']} ${_money('${earning['amount_minor']}')}',
                ),
                subtitle: Text(
                  [
                    '${earning['reason']}',
                    _componentHistoryContext(context, earning, run),
                  ].where((value) => value.isNotEmpty).join('\n'),
                ),
              ),
          ],
          if ((details['custom_deductions'] as List? ?? const [])
              .isNotEmpty) ...[
            Text(
              _periodText(
                context,
                'الحسميات المخصّصة المستوردة',
                'Imported custom deductions',
                'Retenues personnalisées importées',
              ),
              style: Theme.of(context).textTheme.titleSmall,
            ),
            for (final deduction in details['custom_deductions'] as List)
              ListTile(
                dense: true,
                leading: const Icon(Icons.remove_circle_outline),
                title: Text(
                  '${deduction['employee_no']} · ${deduction['deduction_name']} · ${deduction['currency']} ${_money('${deduction['amount_minor']}')}',
                ),
                subtitle: Text(
                  [
                    '${deduction['reason']} · ${deduction['approval_reference']}',
                    _componentHistoryContext(context, deduction, run),
                  ].where((value) => value.isNotEmpty).join('\n'),
                ),
              ),
          ],
          if ((details['approved_legal_deductions'] as List? ?? const [])
              .isNotEmpty) ...[
            Text(
              _periodText(
                context,
                'الحسميات القانونية المعتمدة',
                'Approved legal deductions',
                'Retenues légales approuvées',
              ),
              style: Theme.of(context).textTheme.titleSmall,
            ),
            for (final deduction
                in details['approved_legal_deductions'] as List)
              ListTile(
                dense: true,
                leading: const Icon(Icons.gavel_outlined),
                title: Text(
                  '${deduction['employee_no']} · ${deduction['deduction_name']} · ${deduction['currency']} ${_money('${deduction['amount_minor']}')}',
                ),
                subtitle: Text(
                  [
                    '${deduction['reason']} · ${deduction['legal_basis']} · ${deduction['approval_reference']} · ${deduction['legal_source_url']} · ${deduction['legal_reviewed_on']}',
                    _componentHistoryContext(context, deduction, run),
                  ].where((value) => value.isNotEmpty).join('\n'),
                ),
              ),
          ],
          if (attendance.isNotEmpty) ...[
            Text(
              _periodText(
                context,
                'ملخص الحضور المستورد',
                'Imported attendance summary',
                'Résumé des présences importées',
              ),
              style: Theme.of(context).textTheme.titleSmall,
            ),
            for (final item in attendance)
              Builder(
                builder: (context) {
                  final values = Map<String, dynamic>.from(
                    item['totals'] as Map,
                  );
                  String hours(Object? raw) {
                    final minutes = raw is int ? raw : 0;
                    return '${minutes ~/ 60}h ${minutes % 60}m';
                  }

                  return ListTile(
                    dense: true,
                    leading: const Icon(Icons.schedule_outlined),
                    title: Text('${item['employee_no']}'),
                    subtitle: Text(
                      _periodText(
                        context,
                        'عمل ${hours(values['worked_minutes'])} · ليلي ${hours(values['night_work_minutes'])} · إضافي للمراجعة ${hours(values['overtime_reviewable_minutes'])} · غياب ${{values['unjustified_absence_days'] ?? 0}}',
                        'Worked ${hours(values['worked_minutes'])} · Night ${hours(values['night_work_minutes'])} · Overtime for review ${hours(values['overtime_reviewable_minutes'])} · Unjustified absences ${{values['unjustified_absence_days'] ?? 0}}',
                        'Travaillé ${hours(values['worked_minutes'])} · Nuit ${hours(values['night_work_minutes'])} · Heures supplémentaires à vérifier ${hours(values['overtime_reviewable_minutes'])} · Absences injustifiées ${{values['unjustified_absence_days'] ?? 0}}',
                      ),
                    ),
                  );
                },
              ),
          ],
          if (issues.isNotEmpty) ...[
            Text(
              _periodText(
                context,
                'ملاحظات تمنع اعتماد هذه المسودة',
                'Issues blocking approval',
                'Points bloquants avant validation',
              ),
              style: Theme.of(context).textTheme.titleSmall?.copyWith(
                color: Theme.of(context).colorScheme.error,
              ),
            ),
            for (final issue in issues)
              ListTile(
                dense: true,
                leading: Icon(
                  Icons.warning_amber_rounded,
                  color: Theme.of(context).colorScheme.error,
                ),
                title: Text(
                  issue['employee_no'] == null
                      ? _issueLabel(context, issue['code'] as String)
                      : '${issue['employee_no']} · ${_issueLabel(context, issue['code'] as String)}',
                ),
              ),
          ],
          if (payments.isNotEmpty) ...[
            Text(
              _periodText(
                context,
                'الدفعات المسجلة',
                'Recorded payments',
                'Paiements enregistrés',
              ),
              style: Theme.of(context).textTheme.titleSmall,
            ),
            for (final payment in payments)
              ListTile(
                key: ValueKey('payroll-payment-${payment['id']}'),
                dense: true,
                leading: const Icon(Icons.payments_outlined),
                title: Text(
                  '${_periodText(context, 'قسيمة', 'Voucher', 'Bon')} #${payment['voucher_no']} · ${payment['currency']} ${_money('${payment['amount_minor']}')} · ${_paymentMethodLabel(context, '${payment['method']}')}',
                ),
                subtitle: Text(
                  '${_periodText(context, 'التاريخ', 'Date', 'Date')} ${payment['paid_on']}'
                  '${(payment['reference'] as String?)?.isNotEmpty == true ? ' · ${_periodText(context, 'المرجع', 'Reference', 'Référence')}: ${payment['reference']}' : ''}',
                ),
              ),
          ],
          if (transitions.isNotEmpty) ...[
            const Divider(height: 24),
            Text(
              _periodText(
                context,
                'سجل دورة الراتب',
                'Payroll lifecycle',
                'Historique du traitement',
              ),
              style: Theme.of(context).textTheme.titleSmall,
            ),
            for (final transition in transitions)
              ListTile(
                dense: true,
                leading: const Icon(Icons.history),
                title: Text(
                  '${_runStatusLabel(context, transition['from_status'] as String)} → ${_runStatusLabel(context, transition['to_status'] as String)}',
                ),
                subtitle: Text('${transition['occurred_at']}'),
              ),
          ],
        ],
      ),
    );
  }

  String _payslipEmployeeName(BuildContext context, Map employee) {
    final locale = Localizations.localeOf(context).languageCode;
    final name = employee['name_$locale'];
    if (name is String && name.trim().isNotEmpty) return name.trim();
    return employee['employee_no']?.toString() ?? '';
  }

  Future<void> _savePayslip(
    BuildContext context,
    Map<String, dynamic> run,
    Map employee,
    List<Map<String, dynamic>> lines,
  ) async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final locale = Localizations.localeOf(context).languageCode;
      final bytes = await PayrollPayslipPrintouts.render(
        company: widget.company,
        employee: Map<String, dynamic>.from(employee),
        run: run,
        lines: lines,
        locale: locale,
      );
      final employeeNo = employee['employee_no']?.toString() ?? 'employee';
      await const WindowsEmployeeDocumentFiles().save(
        'payslip_${employeeNo}_${run['starts_on']}_${run['ends_on']}.pdf',
        bytes,
      );
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = _periodText(
            context,
            'تعذّر إنشاء قسيمة الراتب.',
            'Could not create the payslip.',
            'Impossible de créer le bulletin de paie.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _exportPayrollRegister(
    BuildContext context,
    Map<String, dynamic> run,
    List<PayrollRegisterEntry> rows,
  ) async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final locale = Localizations.localeOf(context).languageCode;
      final bytes = PayrollRegisterExport.csv(
        run: run,
        rows: rows,
        locale: locale,
      );
      await const WindowsAccountingExportFiles().saveCsv(
        'payroll_register_${run['starts_on']}_${run['ends_on']}.csv',
        bytes,
      );
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = _periodText(
            context,
            'تعذّر تصدير سجل الرواتب.',
            'Could not export the payroll register.',
            'Impossible d’exporter le registre de paie.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }
}
