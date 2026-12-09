import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/providers.dart';
import '../data/branch_record.dart';
import '../data/host_client.dart';
import '../data/travel_request_client.dart';
import 'employee_expense_claims.dart';
import 'employee_leave_balance_view.dart';
import 'employee_travel_requests_page.dart';

String _profileText(String locale, String ar, String en, String fr) =>
    locale == 'ar'
    ? ar
    : locale == 'fr'
    ? fr
    : en;

String _employmentClassificationLabel(String locale, String value) =>
    switch (value) {
      'full_time' => _profileText(locale, 'دوام كامل', 'Full-time', 'Temps plein'),
      'part_time' => _profileText(locale, 'دوام جزئي', 'Part-time', 'Temps partiel'),
      'fixed_term' =>
        _profileText(locale, 'محدّد المدة', 'Fixed-term', 'À durée déterminée'),
      'temporary' => _profileText(locale, 'مؤقت', 'Temporary', 'Temporaire'),
      'contractor' => _profileText(locale, 'متعاقد', 'Contractor', 'Contractuel'),
      _ => value,
    };

final class EmployeeProfileDialog extends ConsumerStatefulWidget {
  const EmployeeProfileDialog({
    required this.company,
    required this.employee,
    required this.canReadSensitive,
    this.branches = const [],
    this.organizationUnits = const [],
    super.key,
  });

  final Company company;
  final EmployeeRecord employee;
  final bool canReadSensitive;
  final List<BranchRecord> branches;
  final List<OrganizationUnit> organizationUnits;

  @override
  ConsumerState<EmployeeProfileDialog> createState() =>
      _EmployeeProfileDialogState();
}

final class _EmployeeProfileDialogState
    extends ConsumerState<EmployeeProfileDialog>
    with SingleTickerProviderStateMixin {
  static const _tabs = <_ProfileTab>[
    _ProfileTab(
      'Personal Information',
      'المعلومات الشخصية',
      'Informations personnelles',
      Icons.badge_outlined,
    ),
    _ProfileTab(
      'Contact Information',
      'معلومات الاتصال',
      'Coordonnées',
      Icons.contact_mail_outlined,
    ),
    _ProfileTab(
      'Family Information',
      'معلومات العائلة',
      'Famille',
      Icons.family_restroom,
    ),
    _ProfileTab(
      'Employment Information',
      'معلومات التوظيف',
      'Emploi',
      Icons.work_outline,
      sensitive: false,
    ),
    _ProfileTab(
      'Salary Information',
      'معلومات الراتب',
      'Rémunération',
      Icons.payments_outlined,
    ),
    _ProfileTab(
      'Bank Information',
      'المعلومات المصرفية',
      'Coordonnées bancaires',
      Icons.account_balance_outlined,
    ),
    _ProfileTab(
      'NSSF Information',
      'معلومات الضمان الاجتماعي',
      'Sécurité sociale',
      Icons.health_and_safety_outlined,
    ),
    _ProfileTab(
      'Tax Information',
      'المعلومات الضريبية',
      'Informations fiscales',
      Icons.receipt_long_outlined,
    ),
    _ProfileTab(
      'Attendance Information',
      'معلومات الحضور',
      'Présence',
      Icons.fingerprint,
    ),
    _ProfileTab('Contracts', 'العقود', 'Contrats', Icons.description_outlined),
    _ProfileTab(
      'Documents',
      'المستندات',
      'Documents',
      Icons.folder_open_outlined,
    ),
    _ProfileTab('Education', 'التعليم', 'Formation', Icons.school_outlined),
    _ProfileTab(
      'Work Experience',
      'الخبرة المهنية',
      'Expérience professionnelle',
      Icons.business_center_outlined,
    ),
    _ProfileTab(
      'Emergency Contacts',
      'جهات اتصال الطوارئ',
      'Contacts d’urgence',
      Icons.emergency_outlined,
    ),
    _ProfileTab('Leaves', 'الإجازات', 'Congés', Icons.event_available_outlined),
    _ProfileTab(
      'Loans',
      'السلف والقروض',
      'Prêts et avances',
      Icons.account_balance_wallet_outlined,
    ),
    _ProfileTab(
      'Assets',
      'العهد والأصول',
      'Biens attribués',
      Icons.devices_other_outlined,
    ),
    _ProfileTab(
      'Performance',
      'تقييم الأداء',
      'Évaluations',
      Icons.insights_outlined,
    ),
    _ProfileTab(
      'Training',
      'التدريب',
      'Formations',
      Icons.model_training_outlined,
    ),
    _ProfileTab(
      'Disciplinary',
      'السجلات التأديبية',
      'Dossiers disciplinaires',
      Icons.gavel_outlined,
    ),
    _ProfileTab(
      'Employee History',
      'السجل الوظيفي',
      'Historique du dossier',
      Icons.history,
    ),
    _ProfileTab(
      'Service History',
      'سجل الخدمة',
      'Historique de service',
      Icons.timeline,
    ),
    _ProfileTab(
      'Leave Balance',
      'رصيد الإجازة',
      'Solde de congé',
      Icons.account_balance_wallet_outlined,
    ),
    _ProfileTab(
      'Expense Claims',
      'مطالبات المصاريف',
      'Notes de frais',
      Icons.receipt_long_outlined,
    ),
  ];

  late final TabController _controller;
  final Map<int, Future<Object>> _recordFutures = {};
  bool _serviceEventSaving = false;
  String? _pendingServiceEventDraft;
  String? _pendingServiceEventOperation;
  bool _canManageTravelRequests = false;
  int _travelRequestAccessGeneration = 0;

  @override
  void initState() {
    super.initState();
    _controller = TabController(length: _tabs.length, vsync: this)
      ..addListener(_onSelectionChanged);
    if (widget.canReadSensitive) _loadTravelRequestAccess();
  }

  @override
  void didUpdateWidget(covariant EmployeeProfileDialog oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.canReadSensitive == widget.canReadSensitive) return;
    _recordFutures.clear();
    _canManageTravelRequests = false;
    _travelRequestAccessGeneration++;
    if (widget.canReadSensitive) _loadTravelRequestAccess();
  }

  Future<void> _loadTravelRequestAccess() async {
    final generation = ++_travelRequestAccessGeneration;
    final token = ref.read(sessionProvider);
    if (token == null) return;
    try {
      final result = await TravelRequestClient(ref.read(hostProvider)).list(
        token,
        widget.company.id,
        employeeId: widget.employee.id,
      );
      if (mounted &&
          widget.canReadSensitive &&
          generation == _travelRequestAccessGeneration) {
        setState(() => _canManageTravelRequests = result.capabilities.canManage);
      }
    } catch (_) {
      if (mounted && generation == _travelRequestAccessGeneration) {
        setState(() => _canManageTravelRequests = false);
      }
    }
  }

  void _openTravelRequests() {
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => EmployeeTravelRequestsPage(
          company: widget.company,
          employee: widget.employee,
        ),
      ),
    );
  }

  @override
  void dispose() {
    _controller
      ..removeListener(_onSelectionChanged)
      ..dispose();
    super.dispose();
  }

  void _onSelectionChanged() {
    if (_controller.indexIsChanging) return;
    _loadRemoteTab(_controller.index);
  }

  void _loadRemoteTab(int index) {
    if (!widget.canReadSensitive || !_isRemote(index)) return;
    if (_recordFutures.containsKey(index)) return;
    setState(() {
      _recordFutures[index] = _fetchTab(index);
    });
  }

  bool _isRemote(int index) =>
      index == 3 ||
      index == 4 ||
      (index >= 9 && index <= 21) ||
      index == 23;

  Future<Object> _fetchTab(int index) async {
    final token = ref.read(sessionProvider);
    if (token == null) throw const HostError(ApiFailure.unauthorized);
    final host = ref.read(hostProvider);
    final company = widget.company.id;
    final employee = widget.employee;
    return switch (index) {
      3 => Future.wait<Object>([
        host.employeePromotions(token, company, employee),
        host.employeeWorkSchedules(token, company, employee),
      ]),
      4 => host.compensationHistory(token, company, employee),
      9 => host.employeeContracts(token, company, employee),
      10 => host.employeeDocuments(token, company, employee),
      14 => host.employeeLeaves(token, company, employee),
      15 => host.employeeLoans(token, company, employee),
      16 => host.employeeAssets(token, company, employee),
      17 => host.employeePerformance(token, company, employee),
      18 => host.employeeTraining(token, company, employee),
      19 => host.employeeDisciplinaryRecords(token, company, employee),
      20 => host.employeeHistory(token, company, employee),
      21 => host.employeeServiceHistory(token, company, employee),
      23 => host.employeeExpenseClaims(token, company, employee),
      _ => throw StateError('No remote data source for employee tab $index'),
    };
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final width = (size.width - 40).clamp(320.0, 1180.0).toDouble();
    final height = (size.height - 40).clamp(320.0, 820.0).toDouble();
    final locale = Localizations.localeOf(context).languageCode;
    final name = _first(widget.employee.personal, [
      'name_$locale',
      'name_ar',
      'name_en',
      'name_fr',
    ]);
    return Dialog(
      insetPadding: const EdgeInsets.all(16),
      child: SizedBox(
        width: width,
        height: height,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(20, 14, 12, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          name.isEmpty ? widget.employee.employeeNo : name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        Text(
                          '${widget.company.name(locale)} · ${widget.employee.employeeNo}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textDirection: TextDirection.ltr,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  if (widget.canReadSensitive && _canManageTravelRequests)
                    IconButton(
                      key: const ValueKey('employee-profile-travel-requests'),
                      tooltip: _profileText(
                        locale,
                        'طلبات السفر',
                        'Travel requests',
                        'Demandes de déplacement',
                      ),
                      onPressed: _openTravelRequests,
                      icon: const Icon(Icons.flight_outlined),
                    ),
                  IconButton(
                    tooltip: _profileText(locale, 'إغلاق', 'Close', 'Fermer'),
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
            Material(
              color: Theme.of(context).colorScheme.surfaceContainerLow,
              child: TabBar(
                controller: _controller,
                isScrollable: true,
                tabAlignment: TabAlignment.start,
                onTap: _loadRemoteTab,
                tabs: [
                  for (final tab in _tabs)
                    Tab(
                      icon: Icon(tab.icon, size: 17),
                      text: tab.label(locale),
                      height: 54,
                    ),
                ],
              ),
            ),
            Expanded(
              child: TabBarView(
                controller: _controller,
                children: [
                  for (var index = 0; index < _tabs.length; index++)
                    _tabBody(index, locale),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _tabBody(int index, String locale) {
    if (_tabs[index].sensitive && !widget.canReadSensitive) {
      return _locked(locale);
    }
    if (index == 3) return _employmentTab(locale);
    if (index == 22) {
      return EmployeeLeaveBalanceView(
        company: widget.company,
        employee: widget.employee,
      );
    }
    if (_isRemote(index)) return _remoteBody(index, locale);
    final personal = widget.employee.personal;
    if (index != 3 && personal == null) return _locked(locale);
    return switch (index) {
      0 => _localRecord(locale, personal!, const [
        _ProfileField(
          'name_ar',
          'Name in Arabic',
          'الاسم بالعربية',
          'Nom en arabe',
        ),
        _ProfileField(
          'name_en',
          'Name in English',
          'الاسم بالإنجليزية',
          'Nom en anglais',
        ),
        _ProfileField(
          'name_fr',
          'Name in French',
          'الاسم بالفرنسية',
          'Nom en français',
        ),
        _ProfileField(
          'identity_number',
          'Identity number',
          'رقم الهوية',
          'N° d’identité',
        ),
        _ProfileField(
          'passport_number',
          'Passport number',
          'رقم جواز السفر',
          'Passeport',
        ),
        _ProfileField(
          'birth_date',
          'Date of birth',
          'تاريخ الميلاد',
          'Date de naissance',
        ),
        _ProfileField('nationality', 'Nationality', 'الجنسية', 'Nationalité'),
        _ProfileField(
          'marital_status',
          'Marital status',
          'الحالة الاجتماعية',
          'État civil',
        ),
        _ProfileField(
          'dependents',
          'Dependents',
          'عدد المعالين',
          'Personnes à charge',
        ),
      ]),
      1 => _localRecord(locale, personal!, const [
        _ProfileField('phone', 'Phone', 'الهاتف', 'Téléphone'),
        _ProfileField('email', 'Email', 'البريد الإلكتروني', 'E-mail'),
        _ProfileField(
          'address',
          'Home address',
          'عنوان السكن',
          'Adresse personnelle',
        ),
      ]),
      2 => _localList(locale, _profileMaps(personal!['family_members']), const [
        _ProfileField('name', 'Name', 'الاسم', 'Nom'),
        _ProfileField(
          'relationship',
          'Relationship',
          'صلة القرابة',
          'Lien de parenté',
        ),
        _ProfileField('dependent', 'Dependent', 'معال', 'À charge'),
      ]),
      5 => _localRecord(locale, personal!, const [
        _ProfileField('bank_name', 'Bank', 'المصرف', 'Banque'),
        _ProfileField(
          'bank_branch',
          'Bank branch',
          'فرع المصرف',
          'Agence bancaire',
        ),
        _ProfileField(
          'bank_account_holder',
          'Account holder',
          'صاحب الحساب',
          'Titulaire du compte',
        ),
        _ProfileField(
          'bank_account_number',
          'Account number',
          'رقم الحساب',
          'N° de compte',
        ),
        _ProfileField('bank_iban', 'IBAN', 'رقم IBAN', 'IBAN'),
        _ProfileField(
          'bank_swift_code',
          'SWIFT/BIC',
          'رمز SWIFT/BIC',
          'Code SWIFT/BIC',
        ),
      ]),
      6 => _localRecord(locale, personal!, const [
        _ProfileField(
          'nssf_number',
          'NSSF number',
          'رقم الضمان',
          'N° de sécurité sociale',
        ),
        _ProfileField(
          'nssf_registration_date',
          'Registration date',
          'تاريخ التسجيل',
          'Date d’inscription',
        ),
        _ProfileField(
          'nssf_stopped_date',
          'Stopped date',
          'تاريخ إيقاف الاشتراك',
          'Date d’arrêt',
        ),
      ]),
      7 => _localRecord(locale, personal!, const [
        _ProfileField(
          'tax_identifier',
          'Tax identifier',
          'المعرّف الضريبي',
          'Identifiant fiscal',
        ),
        _ProfileField(
          'tax_exemption_reference',
          'Exemption reference',
          'مرجع الإعفاء',
          'Référence d’exonération',
        ),
      ]),
      8 => _localRecord(locale, personal!, const [
        _ProfileField(
          'attendance_method',
          'Attendance method',
          'طريقة الحضور',
          'Mode de présence',
        ),
        _ProfileField(
          'attendance_code',
          'Attendance badge code',
          'رمز بطاقة الحضور',
          'Code du badge',
        ),
      ]),
      11 => _localList(locale, _profileMaps(personal!['education']), const [
        _ProfileField(
          'institution',
          'Institution',
          'المؤسسة التعليمية',
          'Établissement',
        ),
        _ProfileField('degree', 'Degree', 'الشهادة', 'Diplôme'),
        _ProfileField(
          'field_of_study',
          'Field of study',
          'مجال الدراسة',
          'Domaine d’études',
        ),
        _ProfileField(
          'graduation_year',
          'Graduation year',
          'سنة التخرج',
          'Année de diplôme',
        ),
      ]),
      12 =>
        _localList(locale, _profileMaps(personal!['work_experience']), const [
          _ProfileField('employer', 'Employer', 'جهة العمل', 'Employeur'),
          _ProfileField('job_title', 'Job title', 'المسمّى الوظيفي', 'Poste'),
          _ProfileField(
            'start_date',
            'Start date',
            'تاريخ البدء',
            'Date de début',
          ),
          _ProfileField(
            'end_date',
            'End date',
            'تاريخ الانتهاء',
            'Date de fin',
          ),
          _ProfileField('description', 'Description', 'الوصف', 'Description'),
        ]),
      13 => _localList(
        locale,
        _profileMaps(personal!['emergency_contacts']),
        const [
          _ProfileField('name', 'Name', 'الاسم', 'Nom'),
          _ProfileField(
            'relationship',
            'Relationship',
            'صلة القرابة',
            'Lien de parenté',
          ),
          _ProfileField('phone', 'Phone', 'الهاتف', 'Téléphone'),
        ],
      ),
      _ => const SizedBox.shrink(),
    };
  }

  Widget _employmentTab(String locale) {
    final person = widget.employee.personal;
    final values = <_ProfileFieldValue>[
      _ProfileFieldValue(
        _profileText(locale, 'الرقم الوظيفي', 'Employee number', 'Matricule'),
        widget.employee.employeeNo,
      ),
      _ProfileFieldValue(
        _profileText(locale, 'الحالة', 'Status', 'Statut'),
        _status(locale, widget.employee.status),
      ),
      _ProfileFieldValue(
        _profileText(locale, 'تاريخ التوظيف', 'Hire date', 'Date d’embauche'),
        widget.employee.hireDate,
      ),
      if (person != null) ...[
        _ProfileFieldValue(
          _profileText(
            locale,
            'المسمّى الوظيفي',
            'Job title',
            'Intitulé du poste',
          ),
          _string(person['job_title']),
        ),
        _ProfileFieldValue(
          _profileText(
            locale,
            'نوع التوظيف',
            'Employment type',
            'Type d’emploi',
          ),
          _string(person['employment_type']),
        ),
        _ProfileFieldValue(
          _profileText(
            locale,
            'موقع العمل',
            'Work location',
            'Lieu de travail',
          ),
          _string(person['work_location']),
        ),
        _ProfileFieldValue(
          _profileText(
            locale,
            'نهاية التجربة',
            'Probation ends',
            'Fin de période d’essai',
          ),
          _string(person['probation_end_date']),
        ),
      ],
      if (widget.employee.jobTitleAssignment != null)
        _ProfileFieldValue(
          _profileText(
            locale,
            'المسمّى المُدار',
            'Managed job title',
            'Poste géré',
          ),
          '${widget.employee.jobTitleAssignment!.name(locale)} · ${widget.employee.jobTitleAssignment!.effectiveFrom}',
        ),
      if (widget.employee.gradeAssignment != null)
        _ProfileFieldValue(
          _profileText(
            locale,
            'الدرجة الوظيفية',
            'Grade',
            'Grade',
          ),
          '${widget.employee.gradeAssignment!.name(locale)} · ${widget.employee.gradeAssignment!.effectiveFrom}',
        ),
      if (widget.employee.employmentTypeAssignment != null)
        _ProfileFieldValue(
          _profileText(
            locale,
            'نوع التوظيف المُدار',
            'Managed employment type',
            'Type d’emploi géré',
          ),
          '${widget.employee.employmentTypeAssignment!.name(locale)} · ${_employmentClassificationLabel(locale, widget.employee.employmentTypeAssignment!.classification)} · ${widget.employee.employmentTypeAssignment!.effectiveFrom}',
        ),
      _ProfileFieldValue(
        _profileText(locale, 'الفرع', 'Branch', 'Succursale'),
        _placementName(widget.branches, widget.employee.branchId, locale),
      ),
      _ProfileFieldValue(
        _profileText(
          locale,
          'القسم أو الوحدة',
          'Department or unit',
          'Service ou unité',
        ),
        _placementName(
          widget.organizationUnits,
          widget.employee.organizationUnitId,
          locale,
        ),
      ),
    ];
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _valueCard(locale, values),
        if (!widget.canReadSensitive)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: _locked(locale),
          )
        else if (_recordFutures[3] == null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: OutlinedButton.icon(
              onPressed: () => _loadRemoteTab(3),
              icon: const Icon(Icons.history),
              label: Text(
                _profileText(
                  locale,
                  'تحميل سجل الترقية والدوام',
                  'Load promotion and schedule history',
                  'Charger les promotions et horaires',
                ),
              ),
            ),
          )
        else
          _futureSection(3, locale),
      ],
    );
  }

  Widget _remoteBody(int index, String locale) {
    final future = _recordFutures[index];
    if (future == null) {
      return Center(
        child: OutlinedButton.icon(
          onPressed: () => _loadRemoteTab(index),
          icon: const Icon(Icons.download_outlined),
          label: Text(
            _profileText(
              locale,
              'تحميل السجلات',
              'Load records',
              'Charger les dossiers',
            ),
          ),
        ),
      );
    }
    return _futureSection(index, locale);
  }

  Widget _futureSection(int index, String locale) => FutureBuilder<Object>(
    future: _recordFutures[index],
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        final expenseClaimsDenied =
            index == 23 &&
            snapshot.error is HostError &&
            (snapshot.error! as HostError).reason == ApiFailure.forbidden;
        return Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                expenseClaimsDenied
                    ? _profileText(
                        locale,
                        'لا تملك صلاحية الوصول إلى مطالبات المصاريف.',
                        'You are not authorized to access expense claims.',
                        'Vous n’êtes pas autorisé à consulter les notes de frais.',
                      )
                    : _profileText(
                        locale,
                        'تعذّر تحميل السجلات.',
                        'Records could not be loaded.',
                        'Impossible de charger les dossiers.',
                      ),
              ),
              TextButton.icon(
                onPressed: () {
                  setState(() {
                    _recordFutures.remove(index);
                  });
                  _loadRemoteTab(index);
                },
                icon: const Icon(Icons.refresh),
                label: Text(
                  _profileText(locale, 'إعادة المحاولة', 'Retry', 'Réessayer'),
                ),
              ),
            ],
          ),
        );
      }
      if (!snapshot.hasData) {
        return const Center(child: CircularProgressIndicator());
      }
      return _recordsForTab(index, snapshot.data!, locale);
    },
  );

  Widget _recordsForTab(int index, Object data, String locale) {
    if (index == 21) {
      return _serviceHistory(
        Map<String, dynamic>.from(data as Map),
        locale,
      );
    }
    if (index == 23) {
      return EmployeeExpenseClaimsView(
        company: widget.company,
        employee: widget.employee,
        organizationUnits: widget.organizationUnits,
        directory: data as EmployeeExpenseClaimsDirectory,
      );
    }
    if (index == 3) {
      final results = data as List<Object>;
      return Column(
        children: [
          _recordList(
            locale,
            _profileText(locale, 'الترقيات', 'Promotions', 'Promotions'),
            results[0] as List<Map<String, dynamic>>,
            const [
              _ProfileField(
                'effective_from',
                'Effective from',
                'ساري من',
                'En vigueur le',
              ),
              _ProfileField(
                'previous_title',
                'Previous title',
                'المسمّى السابق',
                'Ancien poste',
              ),
              _ProfileField(
                'new_title',
                'New title',
                'المسمّى الجديد',
                'Nouveau poste',
              ),
              _ProfileField('reason', 'Reason', 'السبب', 'Motif'),
            ],
          ),
          _recordList(
            locale,
            _profileText(
              locale,
              'تغييرات الدوام',
              'Work schedule changes',
              'Changements d’horaire',
            ),
            results[1] as List<Map<String, dynamic>>,
            const [
              _ProfileField(
                'effective_from',
                'Effective from',
                'ساري من',
                'En vigueur le',
              ),
              _ProfileField('name', 'Schedule', 'الدوام', 'Horaire'),
              _ProfileField('type', 'Type', 'النوع', 'Type'),
              _ProfileField(
                'weekdays',
                'Weekdays',
                'أيام العمل',
                'Jours ouvrés',
              ),
              _ProfileField(
                'start_time',
                'Start time',
                'وقت البدء',
                'Heure de début',
              ),
              _ProfileField(
                'end_time',
                'End time',
                'وقت الانتهاء',
                'Heure de fin',
              ),
              _ProfileField(
                'ends_next_day',
                'Ends next day',
                'ينتهي في اليوم التالي',
                'Finit le lendemain',
              ),
              _ProfileField('reason', 'Reason', 'السبب', 'Motif'),
            ],
          ),
        ],
      );
    }
    return _recordList(
      locale,
      _tabs[index].label(locale),
      data as List<Map<String, dynamic>>,
      _remoteFields(index),
      detailsKey: _detailsKey(index),
      detailsFields: _remoteDetailFields(index),
    );
  }

  Widget _serviceHistory(Map<String, dynamic> response, String locale) {
    final rawEvents = response['events'];
    final rawVersion = response['version'];
    if (rawEvents is! List || rawVersion is! int ||
        rawEvents.any((value) => value is! Map)) {
      return _invalidServiceHistory(locale);
    }
    final events = <Map<String, dynamic>>[
      for (final value in rawEvents)
        Map<String, dynamic>.from(value as Map),
    ]..sort((a, b) {
      final aVersion = a['event_version'] as int? ?? 0;
      final bVersion = b['event_version'] as int? ?? 0;
      return aVersion.compareTo(bVersion);
    });
    if (!_serviceHistoryEventsValid(events, rawVersion)) {
      return _invalidServiceHistory(locale);
    }
    final hasUnknownEvent = events.any(
      (event) => !_knownServiceEventTypes.contains(event['event_type']),
    );
    final nextEventType = hasUnknownEvent ? null : _nextServiceEventType(events);
    final lastEffectiveOn = events.isEmpty
        ? null
        : _string(events.last['effective_on']);
    final canWrite = widget.employee.canManage &&
        widget.employee.canReadSensitive;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              _profileText(
                locale,
                'أحداث الخدمة المسجلة',
                'Recorded service events',
                'Événements de service enregistrés',
              ),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            if (canWrite && nextEventType != null)
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: OutlinedButton.icon(
                  key: const ValueKey('employee-service-history-add-event'),
                  onPressed: _serviceEventSaving
                      ? null
                      : () => _addServiceEvent(
                          rawVersion,
                          events,
                          nextEventType,
                        ),
                  icon: _serviceEventSaving
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.add),
                  label: Text(
                    _profileText(
                      locale,
                      'تسجيل ${_serviceEventLabel(locale, nextEventType)}',
                      'Record ${_serviceEventLabel(locale, nextEventType)}',
                      'Enregistrer : ${_serviceEventLabel(locale, nextEventType)}',
                    ),
                  ),
                ),
              ),
          ],
        ),
        if (events.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Text(
              _profileText(
                locale,
                'لا توجد أحداث خدمة مسجلة.',
                'No service events have been recorded.',
                'Aucun événement de service enregistré.',
              ),
            ),
          )
        else if (nextEventType == null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Text(
              _profileText(
                locale,
                'تعذر تحديد الحدث التالي من سجل الخدمة. لا يمكن إضافة حدث حتى تتم مراجعة السجل.',
                'The next event cannot be determined from this service history. Review the history before adding an event.',
                'Impossible de déterminer le prochain événement. Vérifiez l’historique avant toute nouvelle saisie.',
              ),
            ),
          ),
        for (final event in events)
          _serviceEventCard(locale, event),
        if (lastEffectiveOn != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              _profileText(
                locale,
                'يجب أن يكون تاريخ الحدث التالي بعد $lastEffectiveOn.',
                'The next event date must be after $lastEffectiveOn.',
                'La prochaine date doit être postérieure au $lastEffectiveOn.',
              ),
              textDirection: TextDirection.ltr,
            ),
          ),
      ],
    );
  }

  Widget _invalidServiceHistory(String locale) => Center(
    child: Text(
      _profileText(
        locale,
        'استجابة سجل الخدمة غير صالحة.',
        'The service history response is invalid.',
        'La réponse de l’historique de service est invalide.',
      ),
    ),
  );

  bool _serviceHistoryEventsValid(
    List<Map<String, dynamic>> events,
    int version,
  ) {
    if (version != events.length) return false;
    String? expectedType = 'service_started';
    DateTime? previousDate;
    for (var index = 0; index < events.length; index++) {
      final event = events[index];
      final eventType = event['event_type'];
      final eventVersion = event['event_version'];
      final effectiveOn = event['effective_on'];
      final reason = event['reason'];
      final source = event['source'];
      if (eventType is! String ||
          (_knownServiceEventTypes.contains(eventType) &&
              expectedType != null && eventType != expectedType) ||
          eventVersion != index + 1 ||
          effectiveOn is! String ||
          reason is! String ||
          source is! Map ||
          source['kind'] is! String ||
          source['reference'] is! String ||
          event['created_at'] is! String ||
          event['created_by'] is! String) {
        return false;
      }
      final date = DateTime.tryParse(effectiveOn);
      if (date == null ||
          _formatDate(date) != effectiveOn ||
          (previousDate != null && !date.isAfter(previousDate))) {
        return false;
      }
      previousDate = date;
      expectedType = switch (eventType) {
        'service_started' => 'terminated',
        'terminated' => 'rehired',
        'rehired' => 'terminated',
        _ => null,
      };
    }
    return true;
  }

  Widget _serviceEventCard(String locale, Map<String, dynamic> event) {
    final source = event['source'] is Map
        ? Map<String, dynamic>.from(event['source'] as Map)
        : const <String, dynamic>{};
    final createdAt = _string(event['created_at']);
    final createdBy = _string(event['created_by']);
    final eventVersion = event['event_version'];
    final reason = _string(event['reason']);
    final sourceKind = _string(source['kind']);
    final sourceReference = _string(source['reference']);
    return Card(
      child: ListTile(
        leading: const Icon(Icons.event_note_outlined),
        title: Text(
          _serviceEventLabel(locale, _string(event['event_type'])),
        ),
        subtitle: Text([
          '${_profileText(locale, 'تاريخ السريان', 'Effective date', 'Date d’effet')}: ${_string(event['effective_on'])}',
          if (reason.isNotEmpty)
            '${_profileText(locale, 'السبب', 'Reason', 'Motif')}: $reason',
          if (sourceKind.isNotEmpty || sourceReference.isNotEmpty)
            '${_profileText(locale, 'المصدر', 'Source', 'Source')}: $sourceKind · $sourceReference',
          if (createdAt.isNotEmpty || createdBy.isNotEmpty)
            '${_profileText(locale, 'سُجّل', 'Recorded', 'Enregistré')}: $createdAt · $createdBy',
          if (eventVersion != null) 'v$eventVersion',
        ].join('\n')),
      ),
    );
  }

  String? _nextServiceEventType(List<Map<String, dynamic>> events) {
    if (events.isEmpty) return 'service_started';
    return switch (_string(events.last['event_type'])) {
      'service_started' => 'terminated',
      'terminated' => 'rehired',
      'rehired' => 'terminated',
      _ => null,
    };
  }

  String _serviceEventLabel(String locale, String eventType) => switch (
    eventType,
  ) {
    'service_started' => _profileText(
      locale,
      'بداية الخدمة',
      'Service start',
      'Début de service',
    ),
    'terminated' => _profileText(
      locale,
      'إنهاء الخدمة',
      'Service termination',
      'Fin de service',
    ),
    'rehired' => _profileText(
      locale,
      'إعادة التوظيف',
      'Rehire',
      'Réembauche',
    ),
    _ => _profileText(
      locale,
      'حدث خدمة غير معروف',
      'Unknown service event',
      'Événement de service inconnu',
    ),
  };

  static const _knownServiceEventTypes = {
    'service_started',
    'terminated',
    'rehired',
  };

  Future<void> _addServiceEvent(
    int serviceHistoryVersion,
    List<Map<String, dynamic>> events,
    String eventType,
  ) async {
    final token = ref.read(sessionProvider);
    if (token == null || _serviceEventSaving) return;
    final lastEffectiveOn = events.isEmpty
        ? null
        : _string(events.last['effective_on']);
    final draft = await _showServiceEventDialog(
      eventType,
      lastEffectiveOn,
    );
    if (draft == null || !mounted) return;
    final signature = jsonEncode({
      'event_type': eventType,
      'effective_on': draft.effectiveOn,
      'reason': draft.reason,
      'source': {
        'kind': draft.sourceKind,
        'reference': draft.sourceReference,
      },
    });
    if (_pendingServiceEventDraft != signature ||
        _pendingServiceEventOperation == null) {
      _pendingServiceEventDraft = signature;
      _pendingServiceEventOperation = newOperationId();
    }
    final operation = _pendingServiceEventOperation!;
    setState(() => _serviceEventSaving = true);
    try {
      await ref
          .read(hostProvider)
          .createEmployeeServiceEvent(
            token,
            widget.company.id,
            widget.employee,
            operation,
            serviceHistoryVersion,
            eventType: eventType,
            effectiveOn: draft.effectiveOn,
            reason: draft.reason,
            sourceKind: draft.sourceKind,
            sourceReference: draft.sourceReference,
          );
      _pendingServiceEventDraft = null;
      _pendingServiceEventOperation = null;
      if (!mounted) return;
      setState(() {
        _recordFutures.remove(21);
        _serviceEventSaving = false;
      });
      _loadRemoteTab(21);
    } catch (error) {
      if (!mounted) return;
      setState(() => _serviceEventSaving = false);
      if (error is HostError && error.reason == ApiFailure.conflict) {
        _pendingServiceEventDraft = null;
        _pendingServiceEventOperation = null;
        setState(() {
          _recordFutures.remove(21);
        });
        _loadRemoteTab(21);
      }
      final message = error is HostError &&
              error.reason == ApiFailure.conflict
          ? _profileText(
              Localizations.localeOf(context).languageCode,
              'تغيّر سجل الخدمة. أُعيد تحميله؛ راجعه ثم أعد المحاولة.',
              'The service history changed. It was reloaded; review it before retrying.',
              'L’historique a changé. Il a été rechargé ; vérifiez-le avant de réessayer.',
            )
          : error is HostError && error.reason == ApiFailure.forbidden
          ? _profileText(
              Localizations.localeOf(context).languageCode,
              'لا تملك صلاحية تسجيل حدث الخدمة.',
              'You are not authorized to record a service event.',
              'Vous n’êtes pas autorisé à enregistrer un événement.',
            )
          : _profileText(
              Localizations.localeOf(context).languageCode,
              'تعذّر تسجيل الحدث. يمكنك إعادة المحاولة بالقيم نفسها.',
              'The event could not be recorded. Retry with the same values.',
              'Impossible d’enregistrer l’événement. Réessayez avec les mêmes valeurs.',
            );
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message)),
      );
    }
  }

  Future<_ServiceEventDraft?> _showServiceEventDialog(
    String eventType,
    String? lastEffectiveOn,
  ) async {
    DateTime? effectiveDate;
    final locale = Localizations.localeOf(context).languageCode;
    DateTime? previousDate;
    if (lastEffectiveOn != null) {
      previousDate = DateTime.tryParse(lastEffectiveOn);
      if (previousDate == null) return null;
    }
    final firstDate = previousDate == null
        ? DateTime(1)
        : DateTime(previousDate.year, previousDate.month, previousDate.day + 1);
    if (firstDate.isAfter(DateTime(9999, 12, 31))) return null;
    final reasonController = TextEditingController();
    final sourceKindController = TextEditingController();
    final sourceReferenceController = TextEditingController();
    try {
      return await showDialog<_ServiceEventDraft>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            title: Text(_profileText(
              locale,
              'تسجيل ${_serviceEventLabel(locale, eventType)}',
              'Record ${_serviceEventLabel(locale, eventType)}',
              'Enregistrer : ${_serviceEventLabel(locale, eventType)}',
            )),
            content: SizedBox(
              width: 460,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: Text(_profileText(
                        locale,
                        'تاريخ السريان *',
                        'Effective date *',
                        'Date d’effet *',
                      )),
                    ),
                    TextButton.icon(
                      key: const ValueKey('employee-service-event-effective-date'),
                      onPressed: () async {
                        final picked = await showDatePicker(
                          context: dialogContext,
                          initialDate: previousDate == null
                              ? DateTime.now()
                              : firstDate,
                          firstDate: firstDate,
                          lastDate: DateTime(9999, 12, 31),
                        );
                        if (picked != null) {
                          setDialogState(() => effectiveDate = picked);
                        }
                      },
                      icon: const Icon(Icons.calendar_month_outlined),
                      label: Text(
                        effectiveDate == null
                            ? _profileText(
                                locale,
                                'اختر التاريخ',
                                'Choose a date',
                                'Choisir une date',
                              )
                            : _formatDate(effectiveDate!),
                      ),
                    ),
                    TextField(
                      key: const ValueKey('employee-service-event-reason'),
                      controller: reasonController,
                      maxLines: 3,
                      maxLength: 4000,
                      decoration: InputDecoration(
                        labelText: _profileText(
                          locale,
                          'السبب *',
                          'Reason *',
                          'Motif *',
                        ),
                      ),
                    ),
                    TextField(
                      key: const ValueKey('employee-service-event-source-kind'),
                      controller: sourceKindController,
                      maxLength: 64,
                      decoration: InputDecoration(
                        labelText: _profileText(
                          locale,
                          'نوع المصدر *',
                          'Source kind *',
                          'Type de source *',
                        ),
                      ),
                    ),
                    TextField(
                      key: const ValueKey('employee-service-event-source-reference'),
                      controller: sourceReferenceController,
                      maxLength: 1024,
                      decoration: InputDecoration(
                        labelText: _profileText(
                          locale,
                          'مرجع المصدر *',
                          'Source reference *',
                          'Référence de la source *',
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: Text(_profileText(locale, 'إلغاء', 'Cancel', 'Annuler')),
              ),
              FilledButton(
                key: const ValueKey('employee-service-event-submit'),
                onPressed: () {
                  final reason = reasonController.text.trim();
                  final sourceKind = sourceKindController.text.trim();
                  final sourceReference = sourceReferenceController.text.trim();
                  final payload = jsonEncode({
                    'event_type': eventType,
                    'effective_on': effectiveDate == null
                        ? ''
                        : _formatDate(effectiveDate!),
                    'reason': reason,
                    'source': {
                      'kind': sourceKind,
                      'reference': sourceReference,
                    },
                  });
                  if (effectiveDate == null ||
                      reason.isEmpty ||
                      sourceKind.isEmpty ||
                      sourceReference.isEmpty ||
                      reason.runes.length > 4000 ||
                      sourceKind.runes.length > 64 ||
                      sourceReference.runes.length > 1024 ||
                      utf8.encode(payload).length > 8192) {
                    ScaffoldMessenger.of(dialogContext).showSnackBar(
                      SnackBar(
                        content: Text(_profileText(
                          locale,
                          'تحقق من التاريخ والسبب ونوع المصدر ومرجعه وحدود الطول.',
                          'Check the date, reason, source kind, source reference, and length limits.',
                          'Vérifiez la date, le motif, le type et la référence de la source ainsi que les limites de longueur.',
                        )),
                      ),
                    );
                    return;
                  }
                  final picked = effectiveDate!;
                  if (previousDate != null &&
                      !picked.isAfter(previousDate)) {
                    ScaffoldMessenger.of(dialogContext).showSnackBar(
                      SnackBar(
                        content: Text(_profileText(
                          locale,
                          'يجب أن يكون التاريخ بعد الحدث السابق.',
                          'The date must be after the previous event.',
                          'La date doit être postérieure à l’événement précédent.',
                        )),
                      ),
                    );
                    return;
                  }
                  Navigator.pop(
                    dialogContext,
                    _ServiceEventDraft(
                      effectiveOn: _formatDate(picked),
                      reason: reason,
                      sourceKind: sourceKind,
                      sourceReference: sourceReference,
                    ),
                  );
                },
                child: Text(_profileText(locale, 'حفظ', 'Save', 'Enregistrer')),
              ),
            ],
          ),
        ),
      );
    } finally {
      reasonController.dispose();
      sourceKindController.dispose();
      sourceReferenceController.dispose();
    }
  }

  static String _formatDate(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

  Widget _recordList(
    String locale,
    String title,
    List<Map<String, dynamic>> rows,
    List<_ProfileField> fields, {
    String detailsKey = 'details',
    List<_ProfileField> detailsFields = const [],
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(4, 6, 4, 10),
          child: Text(title, style: Theme.of(context).textTheme.titleMedium),
        ),
        if (rows.isEmpty)
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              _profileText(
                locale,
                'لا توجد سجلات.',
                'No records.',
                'Aucun dossier.',
              ),
            ),
          )
        else
          for (final row in rows)
            Card(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(
                  children: [
                    ..._profileValues(locale, row, fields),
                    if (row[detailsKey] is Map)
                      ..._profileValues(
                        locale,
                        Map<String, dynamic>.from(row[detailsKey] as Map),
                        detailsFields,
                      ),
                  ],
                ),
              ),
            ),
      ],
    );
  }

  List<Widget> _profileValues(
    String locale,
    Map<String, dynamic> values,
    List<_ProfileField> fields,
  ) => [
    for (final field in fields)
      if (_string(values[field.key]).isNotEmpty)
        _valueRow(
          field.label(locale),
          _localizedValue(locale, field.key, values[field.key]),
        ),
  ];

  List<_ProfileField> _remoteFields(int index) => switch (index) {
    4 => const [
      _ProfileField(
        'effective_from',
        'Effective from',
        'ساري من',
        'En vigueur le',
      ),
      _ProfileField('revision', 'Revision', 'المراجعة', 'Révision'),
    ],
    9 => const [
      _ProfileField(
        'contract_type',
        'Contract type',
        'نوع العقد',
        'Type de contrat',
      ),
      _ProfileField('starts_on', 'Starts on', 'يبدأ في', 'Débute le'),
      _ProfileField('ends_on', 'Ends on', 'ينتهي في', 'Se termine le'),
      _ProfileField(
        'probation_ends_on',
        'Probation ends',
        'تنتهي التجربة',
        'Fin d’essai',
      ),
      _ProfileField('status', 'Status', 'الحالة', 'Statut'),
    ],
    10 => const [
      _ProfileField('expires_on', 'Expires on', 'ينتهي في', 'Expire le'),
    ],
    14 => const [
      _ProfileField('leave_type', 'Leave type', 'نوع الإجازة', 'Type de congé'),
      _ProfileField('starts_on', 'Starts on', 'تبدأ في', 'Débute le'),
      _ProfileField('ends_on', 'Ends on', 'تنتهي في', 'Se termine le'),
      _ProfileField('status', 'Status', 'الحالة', 'Statut'),
    ],
    15 => const [
      _ProfileField('loan_type', 'Loan type', 'نوع القرض', 'Type de prêt'),
      _ProfileField('currency', 'Currency', 'العملة', 'Devise'),
      _ProfileField('status', 'Status', 'الحالة', 'Statut'),
    ],
    16 => const [
      _ProfileField('asset_type', 'Asset type', 'نوع الأصل', 'Type de bien'),
      _ProfileField(
        'assigned_on',
        'Assigned on',
        'تاريخ التسليم',
        'Attribué le',
      ),
      _ProfileField(
        'expected_return_on',
        'Expected return',
        'الإعادة المتوقعة',
        'Retour prévu',
      ),
      _ProfileField('status', 'Status', 'الحالة', 'Statut'),
    ],
    17 => const [
      _ProfileField(
        'review_period',
        'Review period',
        'فترة التقييم',
        'Période évaluée',
      ),
      _ProfileField('period_start', 'From', 'من', 'Du'),
      _ProfileField('period_end', 'To', 'إلى', 'Au'),
      _ProfileField(
        'overall_rating',
        'Overall rating',
        'التقييم العام',
        'Note globale',
      ),
    ],
    18 => const [
      _ProfileField(
        'training_type',
        'Training type',
        'نوع التدريب',
        'Type de formation',
      ),
      _ProfileField('status', 'Status', 'الحالة', 'Statut'),
      _ProfileField('starts_on', 'Starts on', 'يبدأ في', 'Débute le'),
      _ProfileField('ends_on', 'Ends on', 'ينتهي في', 'Se termine le'),
      _ProfileField('duration_hours', 'Hours', 'الساعات', 'Heures'),
    ],
    19 => const [
      _ProfileField(
        'record_type',
        'Record type',
        'نوع السجل',
        'Type de dossier',
      ),
      _ProfileField('status', 'Status', 'الحالة', 'Statut'),
      _ProfileField(
        'recorded_on',
        'Recorded on',
        'تاريخ التسجيل',
        'Enregistré le',
      ),
      _ProfileField('follow_up_on', 'Follow-up', 'المتابعة', 'Suivi'),
    ],
    20 => const [
      _ProfileField('occurred_at', 'Date', 'التاريخ', 'Date'),
      _ProfileField('action', 'Action', 'الإجراء', 'Action'),
      _ProfileField('version', 'Version', 'الإصدار', 'Version'),
      _ProfileField(
        'changed_fields',
        'Changed fields',
        'الحقول المتغيرة',
        'Champs modifiés',
      ),
    ],
    _ => const [],
  };

  String _detailsKey(int index) => index == 4
      ? 'salary'
      : index == 10
      ? 'metadata'
      : 'details';

  List<_ProfileField> _remoteDetailFields(int index) => switch (index) {
    4 => const [
      _ProfileField(
        'base_lbp',
        'Base salary (LBP)',
        'الراتب الأساسي (ل.ل.)',
        'Salaire de base (LBP)',
      ),
      _ProfileField(
        'base_usd',
        'Base salary (USD)',
        'الراتب الأساسي (د.أ.)',
        'Salaire de base (USD)',
      ),
      _ProfileField(
        'transport_lbp',
        'Transport (LBP)',
        'بدل النقل (ل.ل.)',
        'Transport (LBP)',
      ),
      _ProfileField(
        'transport_usd',
        'Transport (USD)',
        'بدل النقل (د.أ.)',
        'Transport (USD)',
      ),
    ],
    9 => const [
      _ProfileField(
        'position_title',
        'Position title',
        'المسمّى الوظيفي',
        'Intitulé du poste',
      ),
      _ProfileField(
        'work_location',
        'Work location',
        'موقع العمل',
        'Lieu de travail',
      ),
      _ProfileField('signed', 'Signed', 'موقّع', 'Signé'),
      _ProfileField('terms', 'Terms', 'الشروط', 'Conditions'),
    ],
    10 => const [
      _ProfileField('file_name', 'File name', 'اسم الملف', 'Nom du fichier'),
      _ProfileField(
        'document_type',
        'Document type',
        'نوع المستند',
        'Type de document',
      ),
      _ProfileField(
        'content_type',
        'File type',
        'صيغة الملف',
        'Format du fichier',
      ),
      _ProfileField('description', 'Description', 'الوصف', 'Description'),
      _ProfileField(
        'issuer',
        'Issuing authority',
        'الجهة المصدرة',
        'Autorité émettrice',
      ),
    ],
    14 => const [_ProfileField('note', 'Note', 'ملاحظة', 'Note')],
    15 => const [
      _ProfileField('principal', 'Principal', 'المبلغ الأصلي', 'Capital'),
      _ProfileField(
        'balance',
        'Outstanding balance',
        'الرصيد المتبقي',
        'Solde restant',
      ),
      _ProfileField('purpose', 'Purpose', 'الغرض', 'Objet'),
    ],
    16 => const [
      _ProfileField('name', 'Name', 'الاسم', 'Nom'),
      _ProfileField('asset_tag', 'Asset tag', 'رقم الأصل', 'Référence du bien'),
      _ProfileField(
        'serial_number',
        'Serial number',
        'الرقم التسلسلي',
        'N° de série',
      ),
      _ProfileField('model', 'Model', 'الطراز', 'Modèle'),
      _ProfileField('note', 'Note', 'ملاحظة', 'Note'),
    ],
    17 => const [
      _ProfileField('summary', 'Summary', 'الملخص', 'Résumé'),
      _ProfileField('strengths', 'Strengths', 'نقاط القوة', 'Points forts'),
      _ProfileField(
        'development_areas',
        'Development areas',
        'مجالات التطوير',
        'Axes de développement',
      ),
      _ProfileField(
        'next_goals',
        'Next goals',
        'الأهداف التالية',
        'Prochains objectifs',
      ),
      _ProfileField(
        'employee_comments',
        'Employee comments',
        'تعليقات الموظف',
        'Commentaires du salarié',
      ),
    ],
    18 => const [
      _ProfileField('course_name', 'Course', 'الدورة', 'Cours'),
      _ProfileField('provider', 'Provider', 'الجهة المقدمة', 'Organisme'),
      _ProfileField('instructor', 'Instructor', 'المدرّب', 'Formateur'),
      _ProfileField(
        'certificate_reference',
        'Certificate reference',
        'مرجع الشهادة',
        'Référence du certificat',
      ),
      _ProfileField('result', 'Result', 'النتيجة', 'Résultat'),
      _ProfileField('note', 'Note', 'ملاحظة', 'Note'),
    ],
    19 => const [
      _ProfileField('summary', 'Summary', 'الملخص', 'Résumé'),
      _ProfileField(
        'employee_response',
        'Employee response',
        'رد الموظف',
        'Réponse du salarié',
      ),
      _ProfileField(
        'management_notes',
        'Management notes',
        'ملاحظات الإدارة',
        'Notes de la direction',
      ),
      _ProfileField(
        'action_recorded',
        'Action recorded',
        'الإجراء المسجّل',
        'Mesure enregistrée',
      ),
      _ProfileField(
        'case_reference',
        'Case reference',
        'مرجع الحالة',
        'Référence du dossier',
      ),
    ],
    _ => const [],
  };

  Widget _localRecord(
    String locale,
    Map<String, dynamic> values,
    List<_ProfileField> fields,
  ) => ListView(
    padding: const EdgeInsets.all(12),
    children: [
      Card(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(children: _profileValues(locale, values, fields)),
        ),
      ),
    ],
  );

  Widget _localList(
    String locale,
    List<Map<String, dynamic>> rows,
    List<_ProfileField> fields,
  ) => ListView(
    padding: const EdgeInsets.all(12),
    children: [
      if (rows.isEmpty)
        Padding(
          padding: const EdgeInsets.all(16),
          child: Text(
            _profileText(
              locale,
              'لا توجد سجلات.',
              'No records.',
              'Aucun dossier.',
            ),
          ),
        )
      else
        for (final row in rows)
          Card(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(children: _profileValues(locale, row, fields)),
            ),
          ),
    ],
  );

  Widget _valueCard(String locale, List<_ProfileFieldValue> values) => Card(
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        children: [
          for (final value in values)
            if (value.value.isNotEmpty) _valueRow(value.label, value.value),
        ],
      ),
    ),
  );

  Widget _valueRow(String label, String value) => ListTile(
    dense: true,
    title: Text(label, style: Theme.of(context).textTheme.bodySmall),
    subtitle: Text(
      value,
      textDirection: RegExp(r'[\u0600-\u06ff]').hasMatch(value)
          ? TextDirection.rtl
          : TextDirection.ltr,
    ),
  );

  Widget _locked(String locale) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.lock_outline, size: 36),
          const SizedBox(height: 10),
          Text(
            _profileText(
              locale,
              'تحتاج هذه البيانات إلى صلاحية قراءة البيانات الحساسة.',
              'Sensitive-data access is required to view this tab.',
              'La lecture des données sensibles est requise pour cet onglet.',
            ),
          ),
        ],
      ),
    ),
  );

  String _placementName(List<dynamic> items, String? id, String locale) {
    if (id == null) return '';
    for (final item in items) {
      if (item is BranchRecord && item.id == id) {
        return item.names[locale] ?? item.names['en'] ?? item.code;
      }
      if (item is OrganizationUnit && item.id == id) {
        return item.names[locale] ?? item.names['en'] ?? item.code;
      }
    }
    return '';
  }

  String _status(String locale, String value) => switch (value) {
    'active' => _profileText(locale, 'نشط', 'Active', 'Actif'),
    'suspended' => _profileText(
      locale,
      'موقوف مؤقتاً',
      'Suspended',
      'Suspendu',
    ),
    'terminated' => _profileText(
      locale,
      'منتهية خدمته',
      'Terminated',
      'Fin de contrat',
    ),
    _ => value,
  };

  String _localizedValue(String locale, String key, Object? raw) {
    if (raw is bool) {
      return raw
          ? _profileText(locale, 'نعم', 'Yes', 'Oui')
          : _profileText(locale, 'لا', 'No', 'Non');
    }
    if (raw is List) {
      return raw.map(_string).where((value) => value.isNotEmpty).join(', ');
    }
    final value = _string(raw);
    if (key == 'status') {
      return switch (value) {
        'active' => _profileText(locale, 'نشط', 'Active', 'Actif'),
        'approved' => _profileText(
          locale,
          'موافق عليه',
          'Approved',
          'Approuvé',
        ),
        'signed' => _profileText(locale, 'موقّع', 'Signed', 'Signé'),
        'draft' => _profileText(locale, 'مسودة', 'Draft', 'Brouillon'),
        'completed' => _profileText(locale, 'مكتمل', 'Completed', 'Terminé'),
        'paid' => _profileText(locale, 'مدفوع', 'Paid', 'Payé'),
        'pending' => _profileText(
          locale,
          'قيد الانتظار',
          'Pending',
          'En attente',
        ),
        'planned' => _profileText(locale, 'مخطط', 'Planned', 'Planifié'),
        'rejected' => _profileText(locale, 'مرفوض', 'Rejected', 'Rejeté'),
        'cancelled' => _profileText(locale, 'ملغى', 'Cancelled', 'Annulé'),
        'in_progress' => _profileText(
          locale,
          'قيد التنفيذ',
          'In progress',
          'En cours',
        ),
        'closed' => _profileText(locale, 'مغلق', 'Closed', 'Clôturé'),
        _ => value,
      };
    }
    if (key == 'contract_type') {
      return switch (value) {
        'open_ended' => _profileText(
          locale,
          'غير محدد المدة',
          'Open-ended',
          'À durée indéterminée',
        ),
        'fixed_term' => _profileText(
          locale,
          'محدد المدة',
          'Fixed-term',
          'À durée déterminée',
        ),
        'part_time' => _profileText(
          locale,
          'دوام جزئي',
          'Part-time',
          'À temps partiel',
        ),
        'temporary' => _profileText(locale, 'مؤقت', 'Temporary', 'Temporaire'),
        'consultancy' => _profileText(
          locale,
          'استشاري',
          'Consultancy',
          'Consultance',
        ),
        'internship' => _profileText(
          locale,
          'تدريب عملي',
          'Internship',
          'Stage',
        ),
        _ => value,
      };
    }
    if (key == 'leave_type') {
      return switch (value) {
        'annual' => _profileText(locale, 'سنوية', 'Annual', 'Annuelle'),
        'sick' => _profileText(locale, 'مرضية', 'Sick', 'Maladie'),
        'unpaid' => _profileText(locale, 'دون أجر', 'Unpaid', 'Sans solde'),
        'personal' => _profileText(locale, 'شخصية', 'Personal', 'Personnelle'),
        'other' => _profileText(locale, 'أخرى', 'Other', 'Autre'),
        _ => value,
      };
    }
    if (key == 'training_type') {
      return switch (value) {
        'internal' => _profileText(locale, 'داخلي', 'Internal', 'Interne'),
        'external' => _profileText(locale, 'خارجي', 'External', 'Externe'),
        'other' => _profileText(locale, 'أخرى', 'Other', 'Autre'),
        _ => value,
      };
    }
    if (key == 'review_period') {
      return switch (value) {
        'monthly' => _profileText(locale, 'شهري', 'Monthly', 'Mensuel'),
        'quarterly' => _profileText(
          locale,
          'ربع سنوي',
          'Quarterly',
          'Trimestriel',
        ),
        'annual' => _profileText(locale, 'سنوي', 'Annual', 'Annuel'),
        'other' => _profileText(locale, 'أخرى', 'Other', 'Autre'),
        _ => value,
      };
    }
    if (key == 'loan_type') {
      return value == 'advance'
          ? _profileText(locale, 'سلفة', 'Advance', 'Avance')
          : value == 'loan'
          ? _profileText(locale, 'قرض', 'Loan', 'Prêt')
          : value;
    }
    return value;
  }

  static List<Map<String, dynamic>> _profileMaps(Object? value) => value is List
      ? value
            .whereType<Map>()
            .map((row) => Map<String, dynamic>.from(row))
            .toList()
      : const [];

  static String _first(Map<String, dynamic>? values, List<String> keys) {
    if (values == null) return '';
    for (final key in keys) {
      final value = _string(values[key]);
      if (value.isNotEmpty) return value;
    }
    return '';
  }

  static String _string(Object? value) => value?.toString().trim() ?? '';
}

final class _ProfileTab {
  const _ProfileTab(
    this.en,
    this.ar,
    this.fr,
    this.icon, {
    this.sensitive = true,
  });
  final String en;
  final String ar;
  final String fr;
  final IconData icon;
  final bool sensitive;

  String label(String locale) => _profileText(locale, ar, en, fr);
}

final class _ServiceEventDraft {
  const _ServiceEventDraft({
    required this.effectiveOn,
    required this.reason,
    required this.sourceKind,
    required this.sourceReference,
  });

  final String effectiveOn;
  final String reason;
  final String sourceKind;
  final String sourceReference;
}

final class _ProfileField {
  const _ProfileField(this.key, this.en, this.ar, this.fr);
  final String key;
  final String en;
  final String ar;
  final String fr;

  String label(String locale) => _profileText(locale, ar, en, fr);
}

final class _ProfileFieldValue {
  const _ProfileFieldValue(this.label, this.value);
  final String label;
  final String value;
}
