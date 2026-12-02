import 'dart:io';
import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'host_client.dart';

final class EmployeePrintBundle {
  const EmployeePrintBundle({
    this.compensation = const [],
    this.promotions = const [],
    this.workSchedules = const [],
    this.contracts = const [],
    this.documents = const [],
    this.leaves = const [],
    this.loans = const [],
    this.assets = const [],
    this.performance = const [],
    this.training = const [],
    this.disciplinary = const [],
    this.history = const [],
  });

  final List<Map<String, dynamic>> compensation;
  final List<Map<String, dynamic>> promotions;
  final List<Map<String, dynamic>> workSchedules;
  final List<Map<String, dynamic>> contracts;
  final List<Map<String, dynamic>> documents;
  final List<Map<String, dynamic>> leaves;
  final List<Map<String, dynamic>> loans;
  final List<Map<String, dynamic>> assets;
  final List<Map<String, dynamic>> performance;
  final List<Map<String, dynamic>> training;
  final List<Map<String, dynamic>> disciplinary;
  final List<Map<String, dynamic>> history;
}

final class _PrintSection {
  const _PrintSection(
    this.title,
    this.records,
    this.fields, {
    this.detailsKey = 'details',
    this.detailFields = const [],
  });

  final String title;
  final List<Map<String, dynamic>> records;
  final List<(String, String, String, String)> fields;
  final String detailsKey;
  final List<(String, String, String, String)> detailFields;
}

final class EmployeePrintouts {
  static Future<Uint8List> employeeCard({
    required Company company,
    required EmployeeRecord employee,
    required String locale,
    List<int>? photo,
  }) async {
    final (regular, bold) = await _fonts();
    final person = employee.personal ?? const <String, dynamic>{};
    final name = _first(person, [
      'name_$locale',
      'name_ar',
      'name_en',
      'name_fr',
    ]);
    final title = _string(person['job_title']);
    final page = PdfPageFormat(
      85.6 * PdfPageFormat.mm,
      54 * PdfPageFormat.mm,
      marginAll: 3 * PdfPageFormat.mm,
    );
    final document = pw.Document(
      theme: pw.ThemeData.withFont(base: regular, bold: bold),
      title: 'Employee card ${employee.employeeNo}',
      subject: 'Employee identification card',
    );
    document.addPage(
      pw.Page(
        pageFormat: page,
        build: (_) => pw.Container(
          padding: const pw.EdgeInsets.all(10),
          decoration: pw.BoxDecoration(
            color: PdfColors.blueGrey900,
            borderRadius: pw.BorderRadius.circular(8),
          ),
          child: pw.Row(
            children: [
              if (photo != null && photo.isNotEmpty)
                pw.Container(
                  width: 54,
                  height: 64,
                  margin: const pw.EdgeInsetsDirectional.only(end: 10),
                  decoration: pw.BoxDecoration(
                    border: pw.Border.all(color: PdfColors.white, width: 1),
                    borderRadius: pw.BorderRadius.circular(4),
                  ),
                  child: pw.ClipRRect(
                    horizontalRadius: 3,
                    verticalRadius: 3,
                    child: pw.Image(pw.MemoryImage(Uint8List.fromList(photo))),
                  ),
                ),
              pw.Expanded(
                child: pw.Directionality(
                  textDirection: _direction(locale),
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                    children: [
                      pw.Text(
                        company.name(locale),
                        textDirection: _textDirection(company.name(locale)),
                        textAlign: _textAlign(company.name(locale)),
                        maxLines: 1,
                        style: pw.TextStyle(
                          color: PdfColors.white,
                          fontSize: 9,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                      pw.Text(
                        name.isEmpty
                            ? _tr(locale, 'Employee', 'موظف', 'Employé')
                            : name,
                        textDirection: _textDirection(name),
                        textAlign: _textAlign(name),
                        maxLines: 2,
                        style: pw.TextStyle(
                          color: PdfColors.white,
                          fontSize: 15,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                      if (title.isNotEmpty)
                        pw.Text(
                          title,
                          textDirection: _textDirection(title),
                          textAlign: _textAlign(title),
                          maxLines: 1,
                          style: const pw.TextStyle(
                            color: PdfColors.blueGrey100,
                            fontSize: 8,
                          ),
                        ),
                      pw.Divider(color: PdfColors.blueGrey400, thickness: 0.7),
                      pw.Row(
                        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                        children: [
                          pw.Text(
                            '${_tr(locale, 'Employee No.', 'الرقم الوظيفي', 'Matricule')}: ${employee.employeeNo}',
                            textDirection: _direction(locale),
                            style: const pw.TextStyle(
                              color: PdfColors.white,
                              fontSize: 7,
                            ),
                          ),
                          pw.Text(
                            '${_tr(locale, 'Hire date', 'تاريخ التوظيف', 'Embauche')}: ${employee.hireDate}',
                            textDirection: _direction(locale),
                            style: const pw.TextStyle(
                              color: PdfColors.white,
                              fontSize: 7,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    return Uint8List.fromList(await document.save());
  }

  static Future<Uint8List> employeeFile({
    required Company company,
    required EmployeeRecord employee,
    required String locale,
    EmployeePrintBundle bundle = const EmployeePrintBundle(),
  }) async {
    final (regular, bold) = await _fonts();
    final person = employee.personal ?? const <String, dynamic>{};
    final document = pw.Document(
      theme: pw.ThemeData.withFont(base: regular, bold: bold),
      title: 'Employee file ${employee.employeeNo}',
      subject: 'Employee profile printout',
    );
    final content = <pw.Widget>[
      _sectionTitle(
        _tr(
          locale,
          'Employee identity',
          'بيانات الموظف',
          'Identité du salarié',
        ),
      ),
      _row(
        _tr(locale, 'Employee number', 'الرقم الوظيفي', 'Matricule'),
        employee.employeeNo,
      ),
      _row(
        _tr(locale, 'Status', 'الحالة', 'Statut'),
        _status(locale, employee.status),
      ),
      _row(
        _tr(locale, 'Hire date', 'تاريخ التوظيف', 'Date d’embauche'),
        employee.hireDate,
      ),
      ..._personalRows(person, locale),
      ..._recordSections(person, locale),
      ..._employmentSections(bundle, locale),
      pw.SizedBox(height: 16),
      pw.Text(
        _tr(
          locale,
          'Confidential employee file. It contains employment, compensation, leave, loan, performance, and conduct records. Bank account details, attendance badge codes, and document file contents are excluded. The PDF is not password-protected.',
          'ملف موظف سري يتضمن سجلات العمل والرواتب والإجازات والسلف والقروض والتقييمات والسلوك. لا يتضمن بيانات الحساب المصرفي أو رموز الحضور أو محتوى ملفات المستندات. ملف PDF غير محمي بكلمة مرور.',
          'Dossier confidentiel contenant des données d’emploi, de rémunération, de congés, de prêts, d’évaluation et de conduite. Les coordonnées bancaires, codes de badge et contenus des documents sont exclus. Le PDF n’est pas protégé par mot de passe.',
        ),
        style: const pw.TextStyle(fontSize: 7, color: PdfColors.blueGrey600),
      ),
    ];
    document.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        maxPages: 1000,
        theme: pw.ThemeData.withFont(base: regular, bold: bold),
        header: (_) => pw.Container(
          padding: const pw.EdgeInsets.only(bottom: 8),
          decoration: const pw.BoxDecoration(
            border: pw.Border(
              bottom: pw.BorderSide(color: PdfColors.blueGrey200),
            ),
          ),
          child: pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Text(
                company.name(locale),
                textDirection: _textDirection(company.name(locale)),
                style: pw.TextStyle(
                  fontSize: 10,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
              pw.Text(
                _tr(locale, 'EMPLOYEE FILE', 'ملف موظف', 'DOSSIER SALARIÉ'),
                textDirection: _direction(locale),
                style: const pw.TextStyle(
                  fontSize: 8,
                  color: PdfColors.blueGrey600,
                ),
              ),
            ],
          ),
        ),
        footer: (context) => pw.Align(
          alignment: pw.Alignment.center,
          child: pw.Text(
            '${context.pageNumber} / ${context.pagesCount}',
            style: const pw.TextStyle(
              fontSize: 8,
              color: PdfColors.blueGrey500,
            ),
          ),
        ),
        build: (_) => [
          pw.SizedBox(height: 12),
          pw.Directionality(
            textDirection: _direction(locale),
            child: pw.Text(
              _first(person, ['name_$locale', 'name_ar', 'name_en', 'name_fr']),
              textDirection: _textDirection(
                _first(person, [
                  'name_$locale',
                  'name_ar',
                  'name_en',
                  'name_fr',
                ]),
              ),
              textAlign: _textAlign(
                _first(person, [
                  'name_$locale',
                  'name_ar',
                  'name_en',
                  'name_fr',
                ]),
              ),
              style: pw.TextStyle(fontSize: 19, fontWeight: pw.FontWeight.bold),
            ),
          ),
          pw.SizedBox(height: 8),
          ...content.map(
            (widget) => pw.Directionality(
              textDirection: _direction(locale),
              child: widget,
            ),
          ),
        ],
      ),
    );
    return Uint8List.fromList(await document.save());
  }

  static List<pw.Widget> _personalRows(
    Map<String, dynamic> person,
    String locale,
  ) {
    const fields = <(String, String, String, String)>[
      ('name_ar', 'Name (Arabic)', 'الاسم بالعربية', 'Nom en arabe'),
      ('name_en', 'Name (English)', 'الاسم بالإنجليزية', 'Nom en anglais'),
      ('name_fr', 'Name (French)', 'الاسم بالفرنسية', 'Nom en français'),
      ('identity_number', 'Identity number', 'رقم الهوية', 'N° d’identité'),
      ('passport_number', 'Passport number', 'رقم جواز السفر', 'Passeport'),
      ('birth_date', 'Date of birth', 'تاريخ الميلاد', 'Date de naissance'),
      ('nationality', 'Nationality', 'الجنسية', 'Nationalité'),
      ('marital_status', 'Marital status', 'الحالة الاجتماعية', 'État civil'),
      ('dependents', 'Dependents', 'المعالون', 'Personnes à charge'),
      ('phone', 'Phone', 'الهاتف', 'Téléphone'),
      ('email', 'Email', 'البريد الإلكتروني', 'E-mail'),
      ('address', 'Address', 'العنوان', 'Adresse'),
      ('job_title', 'Job title', 'المسمّى الوظيفي', 'Intitulé du poste'),
      ('employment_type', 'Employment type', 'نوع التوظيف', 'Type d’emploi'),
      ('work_location', 'Work location', 'موقع العمل', 'Lieu de travail'),
      (
        'probation_end_date',
        'Probation ends',
        'نهاية التجربة',
        'Fin de période d’essai',
      ),
      ('nssf_number', 'NSSF number', 'رقم الضمان', 'N° CNSS'),
      (
        'tax_identifier',
        'Tax identifier',
        'المعرّف الضريبي',
        'Identifiant fiscal',
      ),
      (
        'attendance_method',
        'Attendance method',
        'طريقة تسجيل الحضور',
        'Mode de présence',
      ),
    ];
    final rows = <pw.Widget>[
      _sectionTitle(
        _tr(
          locale,
          'Profile and contact',
          'الملف والتواصل',
          'Profil et contact',
        ),
      ),
    ];
    for (final (key, en, ar, fr) in fields) {
      final value = _displayField(locale, key, person[key]);
      if (value.isNotEmpty) rows.add(_row(_tr(locale, en, ar, fr), value));
    }
    return rows;
  }

  static List<pw.Widget> _recordSections(
    Map<String, dynamic> person,
    String locale,
  ) {
    final widgets = <pw.Widget>[];
    final families = _maps(person['family_members']);
    if (families.isNotEmpty) {
      widgets.add(
        _sectionTitle(
          _tr(locale, 'Family members', 'أفراد العائلة', 'Famille'),
        ),
      );
      for (final entry in families) {
        final name = _string(entry['name']);
        if (name.isEmpty) continue;
        widgets.add(
          _row(
            _tr(locale, 'Member', 'الفرد', 'Membre'),
            '$name · ${_string(entry['relationship'])}${entry['dependent'] == true ? ' · ${_tr(locale, 'Dependent', 'معال', 'À charge')}' : ''}',
          ),
        );
      }
    }
    final contacts = _maps(person['emergency_contacts']);
    if (contacts.isNotEmpty) {
      widgets.add(
        _sectionTitle(
          _tr(
            locale,
            'Emergency contacts',
            'جهات اتصال الطوارئ',
            'Contacts d’urgence',
          ),
        ),
      );
      for (final entry in contacts) {
        final name = _string(entry['name']);
        if (name.isEmpty) continue;
        widgets.add(
          _row(
            _string(entry['relationship']),
            '$name · ${_string(entry['phone'])}',
          ),
        );
      }
    }
    final education = _maps(person['education']);
    if (education.isNotEmpty) {
      widgets.add(
        _sectionTitle(_tr(locale, 'Education', 'التعليم', 'Formation')),
      );
      for (final entry in education) {
        final institution = _string(entry['institution']);
        if (institution.isEmpty) continue;
        widgets.add(
          _row(
            institution,
            [
              entry['degree'],
              entry['field_of_study'],
              entry['graduation_year'],
            ].map(_string).where((value) => value.isNotEmpty).join(' · '),
          ),
        );
      }
    }
    final experience = _maps(person['work_experience']);
    if (experience.isNotEmpty) {
      widgets.add(
        _sectionTitle(
          _tr(
            locale,
            'Work experience',
            'الخبرة العملية',
            'Expérience professionnelle',
          ),
        ),
      );
      for (final entry in experience) {
        final employer = _string(entry['employer']);
        if (employer.isEmpty) continue;
        widgets.add(
          _row(
            employer,
            [
              entry['job_title'],
              entry['start_date'],
              entry['end_date'],
              entry['description'],
            ].map(_string).where((value) => value.isNotEmpty).join(' · '),
          ),
        );
      }
    }
    return widgets;
  }

  static List<pw.Widget> _employmentSections(
    EmployeePrintBundle bundle,
    String locale,
  ) {
    final sections = <_PrintSection>[
      _PrintSection(
        _tr(
          locale,
          'Compensation history',
          'سجل الرواتب',
          'Historique salarial',
        ),
        bundle.compensation,
        const [
          ('effective_from', 'Effective from', 'ساري من', 'En vigueur le'),
          ('revision', 'Revision', 'المراجعة', 'Révision'),
        ],
        detailsKey: 'salary',
        detailFields: const [
          (
            'base_lbp',
            'Base salary (LBP)',
            'الراتب الأساسي (ل.ل.)',
            'Salaire de base (LBP)',
          ),
          (
            'base_usd',
            'Base salary (USD)',
            'الراتب الأساسي (د.أ.)',
            'Salaire de base (USD)',
          ),
          (
            'transport_lbp',
            'Transport (LBP)',
            'بدل النقل (ل.ل.)',
            'Transport (LBP)',
          ),
          (
            'transport_usd',
            'Transport (USD)',
            'بدل النقل (د.أ.)',
            'Transport (USD)',
          ),
        ],
      ),
      _PrintSection(
        _tr(
          locale,
          'Promotions and title changes',
          'الترقيات وتغيير المسمّى',
          'Promotions et changements de poste',
        ),
        bundle.promotions,
        const [
          ('effective_from', 'Effective from', 'ساري من', 'En vigueur le'),
          (
            'previous_title',
            'Previous title',
            'المسمّى السابق',
            'Ancien poste',
          ),
          ('new_title', 'New title', 'المسمّى الجديد', 'Nouveau poste'),
          ('reason', 'Reason', 'السبب', 'Motif'),
        ],
      ),
      _PrintSection(
        _tr(
          locale,
          'Work schedule changes',
          'تغييرات دوام العمل',
          'Changements d’horaire',
        ),
        bundle.workSchedules,
        const [
          ('effective_from', 'Effective from', 'ساري من', 'En vigueur le'),
          ('name', 'Schedule', 'الدوام', 'Horaire'),
          ('type', 'Type', 'النوع', 'Type'),
          ('weekdays', 'Weekdays', 'أيام العمل', 'Jours ouvrés'),
          ('start_time', 'Start time', 'وقت البدء', 'Heure de début'),
          ('end_time', 'End time', 'وقت الانتهاء', 'Heure de fin'),
          (
            'ends_next_day',
            'Ends next day',
            'ينتهي في اليوم التالي',
            'Finit le lendemain',
          ),
          ('reason', 'Reason', 'السبب', 'Motif'),
        ],
      ),
      _PrintSection(
        _tr(locale, 'Contracts', 'العقود', 'Contrats'),
        bundle.contracts,
        const [
          ('contract_type', 'Contract type', 'نوع العقد', 'Type de contrat'),
          ('starts_on', 'Starts on', 'يبدأ في', 'Débute le'),
          ('ends_on', 'Ends on', 'ينتهي في', 'Se termine le'),
          (
            'probation_ends_on',
            'Probation ends',
            'تنتهي التجربة',
            'Fin de période d’essai',
          ),
          ('status', 'Status', 'الحالة', 'Statut'),
        ],
        detailsKey: 'details',
        detailFields: const [
          (
            'position_title',
            'Position title',
            'المسمّى الوظيفي',
            'Intitulé du poste',
          ),
          ('work_location', 'Work location', 'موقع العمل', 'Lieu de travail'),
          ('signed', 'Signed', 'موقّع', 'Signé'),
          ('terms', 'Terms', 'الشروط', 'Conditions'),
        ],
      ),
      _PrintSection(
        _tr(
          locale,
          'Document register',
          'سجل المستندات',
          'Registre des documents',
        ),
        bundle.documents,
        const [('expires_on', 'Expires on', 'ينتهي في', 'Expire le')],
        detailsKey: 'metadata',
        detailFields: const [
          ('file_name', 'File name', 'اسم الملف', 'Nom du fichier'),
          ('document_type', 'Document type', 'نوع المستند', 'Type de document'),
          ('content_type', 'File type', 'صيغة الملف', 'Format du fichier'),
          ('description', 'Description', 'الوصف', 'Description'),
          (
            'issuer',
            'Issuing authority',
            'الجهة المصدرة',
            'Autorité émettrice',
          ),
        ],
      ),
      _PrintSection(
        _tr(locale, 'Leave records', 'سجلات الإجازات', 'Congés'),
        bundle.leaves,
        const [
          ('leave_type', 'Leave type', 'نوع الإجازة', 'Type de congé'),
          ('starts_on', 'Starts on', 'تبدأ في', 'Débute le'),
          ('ends_on', 'Ends on', 'تنتهي في', 'Se termine le'),
          ('status', 'Status', 'الحالة', 'Statut'),
        ],
        detailsKey: 'details',
        detailFields: const [('note', 'Note', 'ملاحظة', 'Note')],
      ),
      _PrintSection(
        _tr(locale, 'Loans and advances', 'القروض والسلف', 'Prêts et avances'),
        bundle.loans,
        const [
          ('loan_type', 'Type', 'النوع', 'Type'),
          ('currency', 'Currency', 'العملة', 'Devise'),
          ('status', 'Status', 'الحالة', 'Statut'),
        ],
        detailsKey: 'details',
        detailFields: const [
          ('principal', 'Principal', 'المبلغ الأصلي', 'Capital'),
          ('balance', 'Outstanding balance', 'الرصيد المتبقي', 'Solde restant'),
          ('purpose', 'Purpose', 'الغرض', 'Objet'),
        ],
      ),
      _PrintSection(
        _tr(
          locale,
          'Assigned assets',
          'العهد والأصول المسلّمة',
          'Biens attribués',
        ),
        bundle.assets,
        const [
          ('asset_type', 'Asset type', 'نوع الأصل', 'Type de bien'),
          ('assigned_on', 'Assigned on', 'تاريخ التسليم', 'Attribué le'),
          (
            'expected_return_on',
            'Expected return',
            'تاريخ الإعادة المتوقع',
            'Retour prévu',
          ),
          ('status', 'Status', 'الحالة', 'Statut'),
        ],
        detailsKey: 'details',
        detailFields: const [
          ('name', 'Name', 'الاسم', 'Nom'),
          ('asset_tag', 'Asset tag', 'رقم الأصل', 'Référence du bien'),
          ('serial_number', 'Serial number', 'الرقم التسلسلي', 'N° de série'),
          ('model', 'Model', 'الطراز', 'Modèle'),
          ('note', 'Note', 'ملاحظة', 'Note'),
        ],
      ),
      _PrintSection(
        _tr(locale, 'Performance reviews', 'تقييم الأداء', 'Évaluations'),
        bundle.performance,
        const [
          ('review_period', 'Review period', 'فترة التقييم', 'Période évaluée'),
          ('period_start', 'From', 'من', 'Du'),
          ('period_end', 'To', 'إلى', 'Au'),
          ('overall_rating', 'Overall rating', 'التقييم العام', 'Note globale'),
        ],
        detailsKey: 'details',
        detailFields: const [
          ('summary', 'Summary', 'الملخص', 'Résumé'),
          ('strengths', 'Strengths', 'نقاط القوة', 'Points forts'),
          (
            'development_areas',
            'Development areas',
            'مجالات التطوير',
            'Axes de développement',
          ),
          (
            'next_goals',
            'Next goals',
            'الأهداف التالية',
            'Prochains objectifs',
          ),
          (
            'employee_comments',
            'Employee comments',
            'تعليقات الموظف',
            'Commentaires du salarié',
          ),
        ],
      ),
      _PrintSection(
        _tr(locale, 'Training', 'التدريب', 'Formations'),
        bundle.training,
        const [
          (
            'training_type',
            'Training type',
            'نوع التدريب',
            'Type de formation',
          ),
          ('status', 'Status', 'الحالة', 'Statut'),
          ('starts_on', 'Starts on', 'يبدأ في', 'Débute le'),
          ('ends_on', 'Ends on', 'ينتهي في', 'Se termine le'),
          ('duration_hours', 'Hours', 'الساعات', 'Heures'),
        ],
        detailsKey: 'details',
        detailFields: const [
          ('course_name', 'Course', 'الدورة', 'Cours'),
          ('provider', 'Provider', 'الجهة المقدمة', 'Organisme'),
          ('instructor', 'Instructor', 'المدرّب', 'Formateur'),
          (
            'certificate_reference',
            'Certificate reference',
            'مرجع الشهادة',
            'Référence du certificat',
          ),
          ('result', 'Result', 'النتيجة', 'Résultat'),
          ('note', 'Note', 'ملاحظة', 'Note'),
        ],
      ),
      _PrintSection(
        _tr(
          locale,
          'Disciplinary and conduct records',
          'السجلات التأديبية والسلوكية',
          'Dossiers disciplinaires',
        ),
        bundle.disciplinary,
        const [
          ('record_type', 'Record type', 'نوع السجل', 'Type de dossier'),
          ('status', 'Status', 'الحالة', 'Statut'),
          ('recorded_on', 'Recorded on', 'تاريخ التسجيل', 'Enregistré le'),
          ('follow_up_on', 'Follow-up', 'المتابعة', 'Suivi'),
        ],
        detailsKey: 'details',
        detailFields: const [
          ('summary', 'Summary', 'الملخص', 'Résumé'),
          (
            'employee_response',
            'Employee response',
            'رد الموظف',
            'Réponse du salarié',
          ),
          (
            'management_notes',
            'Management notes',
            'ملاحظات الإدارة',
            'Notes de la direction',
          ),
          (
            'action_recorded',
            'Action recorded',
            'الإجراء المسجّل',
            'Mesure enregistrée',
          ),
          (
            'case_reference',
            'Case reference',
            'مرجع الحالة',
            'Référence du dossier',
          ),
        ],
      ),
      _PrintSection(
        _tr(
          locale,
          'Employee record history',
          'سجل تغييرات الموظف',
          'Historique du dossier',
        ),
        bundle.history,
        const [
          ('occurred_at', 'Date', 'التاريخ', 'Date'),
          ('action', 'Action', 'الإجراء', 'Action'),
          ('version', 'Version', 'الإصدار', 'Version'),
          (
            'changed_fields',
            'Changed fields',
            'الحقول المتغيرة',
            'Champs modifiés',
          ),
        ],
      ),
    ];

    final result = <pw.Widget>[
      _sectionTitle(
        _tr(
          locale,
          'HR record coverage',
          'الأقسام المشمولة من سجل الموارد البشرية',
          'Rubriques RH incluses',
        ),
      ),
    ];
    for (final section in sections) {
      result.add(
        _row(
          section.title,
          section.records.isEmpty
              ? _tr(locale, 'No records', 'لا توجد سجلات', 'Aucun dossier')
              : _tr(
                  locale,
                  '${section.records.length} record(s)',
                  '${section.records.length} سجل/سجلات',
                  '${section.records.length} dossier(s)',
                ),
        ),
      );
    }
    for (final section in sections.where((item) => item.records.isNotEmpty)) {
      for (var index = 0; index < section.records.length; index++) {
        final record = section.records[index];
        result.add(_sectionTitle('${section.title} · ${index + 1}'));
        _addFields(result, record, section.fields, locale);
        final detailObject = record[section.detailsKey];
        if (detailObject is Map) {
          _addFields(
            result,
            Map<String, dynamic>.from(detailObject),
            section.detailFields,
            locale,
          );
        }
      }
    }
    return result;
  }

  static void _addFields(
    List<pw.Widget> target,
    Map<String, dynamic> values,
    List<(String, String, String, String)> fields,
    String locale, {
    String? prefix,
  }) {
    for (final (key, en, ar, fr) in fields) {
      final value = values[key];
      if (value == null || value is Map || value is List) continue;
      final text = _string(value);
      if (text.isEmpty) continue;
      target.add(
        _row(
          '${prefix ?? ''}${_tr(locale, en, ar, fr)}',
          _displayRecordValue(locale, key, value),
        ),
      );
    }
  }

  static String _displayRecordValue(String locale, String key, Object? raw) {
    if (raw is bool) {
      return raw
          ? _tr(locale, 'Yes', 'نعم', 'Oui')
          : _tr(locale, 'No', 'لا', 'Non');
    }
    if (raw is List) {
      final values = raw
          .map(_string)
          .where((value) => value.isNotEmpty)
          .map((value) => key == 'weekdays' ? _weekday(locale, value) : value)
          .toList();
      return values.join(', ');
    }
    final value = _string(raw);
    if (key == 'status') {
      return switch (value) {
        'active' => _tr(locale, 'Active', 'نشط', 'Actif'),
        'draft' => _tr(locale, 'Draft', 'مسودة', 'Brouillon'),
        'suspended' => _tr(locale, 'Suspended', 'موقوف مؤقتاً', 'Suspendu'),
        'approved' => _tr(locale, 'Approved', 'موافق عليه', 'Approuvé'),
        'signed' => _tr(locale, 'Signed', 'موقّع', 'Signé'),
        'completed' => _tr(locale, 'Completed', 'مكتمل', 'Terminé'),
        'paid' => _tr(locale, 'Paid', 'مدفوع', 'Payé'),
        'pending' => _tr(locale, 'Pending', 'قيد الانتظار', 'En attente'),
        'planned' => _tr(locale, 'Planned', 'مخطط', 'Planifié'),
        'rejected' => _tr(locale, 'Rejected', 'مرفوض', 'Rejeté'),
        'cancelled' => _tr(locale, 'Cancelled', 'ملغى', 'Annulé'),
        'terminated' => _tr(locale, 'Terminated', 'منتهٍ', 'Terminé'),
        'in_progress' => _tr(locale, 'In progress', 'قيد التنفيذ', 'En cours'),
        'closed' => _tr(locale, 'Closed', 'مغلق', 'Clôturé'),
        _ => value,
      };
    }
    if (key == 'loan_type') {
      return switch (value) {
        'advance' => _tr(locale, 'Advance', 'سلفة', 'Avance'),
        'loan' => _tr(locale, 'Loan', 'قرض', 'Prêt'),
        _ => value,
      };
    }
    if (key == 'contract_type') {
      return switch (value) {
        'open_ended' => _tr(
          locale,
          'Open-ended',
          'غير محدد المدة',
          'À durée indéterminée',
        ),
        'fixed_term' => _tr(
          locale,
          'Fixed-term',
          'محدد المدة',
          'À durée déterminée',
        ),
        'part_time' => _tr(locale, 'Part-time', 'دوام جزئي', 'À temps partiel'),
        'temporary' => _tr(locale, 'Temporary', 'مؤقت', 'Temporaire'),
        'consultancy' => _tr(locale, 'Consultancy', 'استشاري', 'Consultance'),
        'internship' => _tr(locale, 'Internship', 'تدريب عملي', 'Stage'),
        _ => value,
      };
    }
    if (key == 'leave_type') {
      return switch (value) {
        'annual' => _tr(locale, 'Annual', 'سنوية', 'Annuelle'),
        'sick' => _tr(locale, 'Sick', 'مرضية', 'Maladie'),
        'unpaid' => _tr(locale, 'Unpaid', 'دون أجر', 'Sans solde'),
        'personal' => _tr(locale, 'Personal', 'شخصية', 'Personnelle'),
        'other' => _tr(locale, 'Other', 'أخرى', 'Autre'),
        _ => value,
      };
    }
    if (key == 'review_period') {
      return switch (value) {
        'monthly' => _tr(locale, 'Monthly', 'شهري', 'Mensuelle'),
        'quarterly' => _tr(locale, 'Quarterly', 'ربع سنوي', 'Trimestrielle'),
        'annual' => _tr(locale, 'Annual', 'سنوي', 'Annuelle'),
        'other' => _tr(locale, 'Other', 'أخرى', 'Autre'),
        _ => value,
      };
    }
    if (key == 'training_type') {
      return switch (value) {
        'internal' => _tr(locale, 'Internal', 'داخلي', 'Interne'),
        'external' => _tr(locale, 'External', 'خارجي', 'Externe'),
        'other' => _tr(locale, 'Other', 'أخرى', 'Autre'),
        _ => value,
      };
    }
    if (key == 'record_type') {
      return switch (value) {
        'conduct' => _tr(locale, 'Conduct', 'سلوك', 'Conduite'),
        'attendance' => _tr(locale, 'Attendance', 'حضور', 'Présence'),
        'safety' => _tr(locale, 'Safety', 'سلامة', 'Sécurité'),
        'policy' => _tr(locale, 'Policy', 'سياسة', 'Politique'),
        'other' => _tr(locale, 'Other', 'أخرى', 'Autre'),
        _ => value,
      };
    }
    if (key == 'type') {
      return switch (value) {
        'fixed' => _tr(locale, 'Fixed', 'ثابت', 'Fixe'),
        'morning' => _tr(locale, 'Morning', 'صباحي', 'Matin'),
        'evening' => _tr(locale, 'Evening', 'مسائي', 'Soir'),
        'night' => _tr(locale, 'Night', 'ليلي', 'Nuit'),
        'flexible' => _tr(locale, 'Flexible', 'مرن', 'Flexible'),
        'rotating' => _tr(locale, 'Rotating', 'متناوب', 'Alternant'),
        'part_time' => _tr(locale, 'Part-time', 'دوام جزئي', 'À temps partiel'),
        'open' => _tr(locale, 'Open', 'مفتوح', 'Ouvert'),
        _ => value,
      };
    }
    if (key == 'ends_next_day' && value.toLowerCase() == 'true') {
      return _tr(locale, 'Yes', 'نعم', 'Oui');
    }
    return value;
  }

  static String _weekday(String locale, String value) => switch (value
      .toLowerCase()) {
    '1' || 'mon' || 'monday' => _tr(locale, 'Monday', 'الاثنين', 'Lundi'),
    '2' || 'tue' || 'tuesday' => _tr(locale, 'Tuesday', 'الثلاثاء', 'Mardi'),
    '3' ||
    'wed' ||
    'wednesday' => _tr(locale, 'Wednesday', 'الأربعاء', 'Mercredi'),
    '4' || 'thu' || 'thursday' => _tr(locale, 'Thursday', 'الخميس', 'Jeudi'),
    '5' || 'fri' || 'friday' => _tr(locale, 'Friday', 'الجمعة', 'Vendredi'),
    '6' || 'sat' || 'saturday' => _tr(locale, 'Saturday', 'السبت', 'Samedi'),
    '7' || 'sun' || 'sunday' => _tr(locale, 'Sunday', 'الأحد', 'Dimanche'),
    _ => value,
  };

  static pw.Widget _sectionTitle(String title) => pw.Container(
    width: double.infinity,
    margin: const pw.EdgeInsets.only(top: 10, bottom: 4),
    padding: const pw.EdgeInsets.symmetric(vertical: 5, horizontal: 7),
    decoration: const pw.BoxDecoration(color: PdfColors.blueGrey50),
    child: pw.Text(
      title,
      textDirection: _textDirection(title),
      textAlign: _textAlign(title),
      style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold),
    ),
  );

  static pw.Widget _row(String label, String value) => pw.Container(
    padding: const pw.EdgeInsets.symmetric(vertical: 4, horizontal: 7),
    decoration: const pw.BoxDecoration(
      border: pw.Border(
        bottom: pw.BorderSide(color: PdfColors.blueGrey100, width: 0.5),
      ),
    ),
    child: pw.Row(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.SizedBox(
          width: 135,
          child: pw.Text(
            label,
            textDirection: _textDirection(label),
            textAlign: _textAlign(label),
            style: const pw.TextStyle(
              fontSize: 8,
              color: PdfColors.blueGrey700,
            ),
          ),
        ),
        pw.SizedBox(width: 8),
        pw.Expanded(
          child: pw.Text(
            value,
            textDirection: _textDirection(value),
            textAlign: _textAlign(value),
            style: const pw.TextStyle(fontSize: 9),
          ),
        ),
      ],
    ),
  );

  static List<Map<String, dynamic>> _maps(Object? value) => value is List
      ? value
            .whereType<Map>()
            .map((row) => Map<String, dynamic>.from(row))
            .toList()
      : const [];

  static String _first(Map<String, dynamic> values, List<String> keys) {
    for (final key in keys) {
      final value = _string(values[key]);
      if (value.isNotEmpty) return value;
    }
    return '';
  }

  static String _string(Object? value) => value?.toString().trim() ?? '';

  static String _displayField(String locale, String key, Object? raw) {
    final value = _string(raw);
    if (value.isEmpty) return '';
    if (key == 'marital_status') {
      return switch (value) {
        'single' => _tr(locale, 'Single', 'أعزب', 'Célibataire'),
        'married' => _tr(locale, 'Married', 'متزوج', 'Marié'),
        'divorced' => _tr(locale, 'Divorced', 'مطلّق', 'Divorcé'),
        'widowed' => _tr(locale, 'Widowed', 'أرمل', 'Veuf'),
        'other' => _tr(locale, 'Other', 'أخرى', 'Autre'),
        _ => value,
      };
    }
    if (key == 'employment_type') {
      return switch (value) {
        'full_time' => _tr(locale, 'Full-time', 'دوام كامل', 'Temps plein'),
        'part_time' => _tr(locale, 'Part-time', 'دوام جزئي', 'Temps partiel'),
        'fixed_term' => _tr(
          locale,
          'Fixed-term',
          'محدّد المدة',
          'Durée déterminée',
        ),
        'temporary' => _tr(locale, 'Temporary', 'مؤقت', 'Temporaire'),
        'contractor' => _tr(locale, 'Contractor', 'متعاقد', 'Contractuel'),
        _ => value,
      };
    }
    if (key == 'attendance_method') {
      return switch (value) {
        'not_tracked' => _tr(locale, 'Not tracked', 'غير متابع', 'Non suivi'),
        'device' => _tr(locale, 'Device', 'جهاز', 'Appareil'),
        'mobile' => _tr(locale, 'Mobile', 'هاتف', 'Mobile'),
        'manual' => _tr(locale, 'Manual', 'يدوي', 'Manuel'),
        _ => value,
      };
    }
    return value;
  }

  static pw.TextDirection _direction(String locale) =>
      locale == 'ar' ? pw.TextDirection.rtl : pw.TextDirection.ltr;

  static pw.TextDirection _textDirection(String value) =>
      RegExp(r'[\u0600-\u06ff]').hasMatch(value)
      ? pw.TextDirection.rtl
      : pw.TextDirection.ltr;

  static pw.TextAlign _textAlign(String value) =>
      RegExp(r'[\u0600-\u06ff]').hasMatch(value)
      ? pw.TextAlign.right
      : pw.TextAlign.left;

  static String _status(String locale, String status) => switch (status) {
    'active' => _tr(locale, 'Active', 'نشط', 'Actif'),
    'suspended' => _tr(locale, 'Suspended', 'موقوف مؤقتاً', 'Suspendu'),
    'terminated' => _tr(locale, 'Terminated', 'منتهية خدمته', 'Fin de contrat'),
    _ => status,
  };

  static String _tr(String locale, String en, String ar, String fr) =>
      locale == 'ar'
      ? ar
      : locale == 'fr'
      ? fr
      : en;

  static Future<(pw.Font, pw.Font)> _fonts() async {
    final windows = Platform.environment['WINDIR'] ?? r'C:\Windows';
    final regularPath = [
      '$windows\\Fonts\\tahoma.ttf',
      '$windows\\Fonts\\arial.ttf',
    ].firstWhere((path) => File(path).existsSync());
    final regularBytes = Uint8List.fromList(
      await File(regularPath).readAsBytes(),
    );
    final regular = pw.Font.ttf(ByteData.sublistView(regularBytes));
    final boldPath = regularPath.toLowerCase().endsWith('tahoma.ttf')
        ? '$windows\\Fonts\\tahomabd.ttf'
        : '$windows\\Fonts\\arialbd.ttf';
    final bold = File(boldPath).existsSync()
        ? pw.Font.ttf(
            ByteData.sublistView(
              Uint8List.fromList(await File(boldPath).readAsBytes()),
            ),
          )
        : regular;
    return (regular, bold);
  }
}
