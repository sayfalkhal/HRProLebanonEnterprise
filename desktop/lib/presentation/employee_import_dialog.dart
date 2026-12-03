import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/providers.dart';
import '../data/branch_record.dart';
import '../data/employee_workbook_import.dart';
import '../data/host_client.dart';

String _importLabel(BuildContext context, String ar, String en, String fr) =>
    switch (Localizations.localeOf(context).languageCode) {
      'ar' => ar,
      'fr' => fr,
      _ => en,
    };

class EmployeeImportDialog extends ConsumerStatefulWidget {
  const EmployeeImportDialog({
    required this.company,
    required this.canManage,
    super.key,
  });

  final Company company;
  final bool canManage;

  @override
  ConsumerState<EmployeeImportDialog> createState() =>
      _EmployeeImportDialogState();
}

class _EmployeeImportDialogState extends ConsumerState<EmployeeImportDialog> {
  EmployeeWorkbookPreview? _preview;
  String? _workbookName;
  String? _fileError;
  String? _batchError;
  final _rowResults = <int, String>{};
  final _rowErrorCodes = <int, String>{};
  final _operationIds = <int, String>{};
  var _loading = false;
  var _importing = false;
  var _complete = false;
  var _succeeded = 0;
  var _failed = 0;

  Future<void> _chooseWorkbook() async {
    if (_loading || _importing) return;
    setState(() {
      _loading = true;
      _fileError = null;
      _batchError = null;
      _preview = null;
      _workbookName = null;
      _rowResults.clear();
      _rowErrorCodes.clear();
      _operationIds.clear();
      _complete = false;
      _succeeded = 0;
      _failed = 0;
    });
    try {
      final picked = await ref.read(employeeWorkbookFilesProvider).pick();
      if (picked == null || !mounted) return;
      final preview = EmployeeWorkbookPreview.parse(picked.bytes);
      setState(() {
        _preview = preview;
        _workbookName = picked.name;
      });
    } on FormatException catch (error) {
      if (mounted) setState(() => _fileError = _fileErrorText(error.message));
    } catch (_) {
      if (mounted) {
        setState(() {
          _fileError = _importLabel(
            context,
            'تعذّر قراءة ملف Excel.',
            'Could not read the Excel workbook.',
            'Impossible de lire le classeur Excel.',
          );
        });
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _fileErrorText(String code) => switch (code) {
    'workbook_size' => _importLabel(
      context,
      'حجم الملف غير صالح؛ الحد 5 ميغابايت.',
      'The workbook must be smaller than 5 MB.',
      'Le classeur doit faire moins de 5 Mo.',
    ),
    'workbook_limits' => _importLabel(
      context,
      'الملف يتجاوز 500 صفاً أو 32 عموداً.',
      'The workbook exceeds 500 rows or 32 columns.',
      'Le classeur dépasse 500 lignes ou 32 colonnes.',
    ),
    'headers_required' => _importLabel(
      context,
      'يلزم وجود عمودي name_ar وhire_date أو عناوينهما العربية.',
      'The workbook needs name_ar and hire_date columns or their Arabic equivalents.',
      'Le classeur doit contenir name_ar et hire_date ou leurs équivalents arabes.',
    ),
    'headers_duplicate' => _importLabel(
      context,
      'يوجد أكثر من عمود يشير إلى الحقل نفسه.',
      'More than one column maps to the same field.',
      'Plusieurs colonnes correspondent au même champ.',
    ),
    'rows_missing' => _importLabel(
      context,
      'لم يتم العثور على صفوف موظفين.',
      'No employee rows were found.',
      'Aucune ligne de salarié trouvée.',
    ),
    'workbook_empty' || 'headers_missing' => _importLabel(
      context,
      'الملف فارغ أو لا يحتوي على عناوين.',
      'The workbook is empty or has no headers.',
      'Le classeur est vide ou sans en-têtes.',
    ),
    _ => _importLabel(
      context,
      'تعذّر فتح الملف. اختر ملف XLSX صالحاً.',
      'Could not open the file. Choose a valid XLSX workbook.',
      'Impossible d’ouvrir le fichier. Choisissez un classeur XLSX valide.',
    ),
  };

  Future<void> _importValidRows() async {
    final preview = _preview;
    final token = ref.read(sessionProvider);
    if (preview == null || token == null || _importing || !widget.canManage) {
      return;
    }
    final validRows = [
      for (var index = 0; index < preview.rows.length; index++)
        if (preview.rows[index].isValid) index,
    ];
    if (validRows.isEmpty) return;
    for (final index in validRows) {
      _operationIds.putIfAbsent(index, newOperationId);
    }
    setState(() {
      _importing = true;
      _batchError = null;
      _succeeded = 0;
      _failed = 0;
      _rowResults.clear();
      _rowErrorCodes.clear();
    });
    try {
      final requestRows = [
        for (final index in validRows)
          <String, Object?>{
            'operation_id': _operationIds[index]!,
            ...preview.rows[index].fields,
          },
      ];
      final results = await ref
          .read(hostProvider)
          .batchEmployees(
            token,
            widget.company.id,
            mode: 'create',
            rows: requestRows,
          );
      if (!mounted) return;
      setState(() {
        for (final result in results) {
          final rowIndex = validRows[result.rowIndex];
          final succeeded =
              result.status == 'created' || result.status == 'replayed';
          _rowResults[rowIndex] = succeeded ? 'success' : result.status;
          if (result.errorCode != null) {
            _rowErrorCodes[rowIndex] = result.errorCode!;
          }
          if (succeeded) {
            _succeeded++;
          } else {
            _failed++;
          }
        }
        _importing = false;
        _complete = true;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _batchError = error is HostError && error.code == 'batch_too_large'
            ? _importLabel(
                context,
                'حجم طلب الاستيراد أكبر من الحد المسموح. اختر ملفاً أصغر.',
                'The import request exceeds the size limit. Choose a smaller workbook.',
                'La demande dépasse la taille autorisée. Choisissez un classeur plus petit.',
              )
            : _importLabel(
                context,
                'تعذّر تنفيذ الدفعة. لم تُعرض تفاصيل الصفوف؛ يمكنك إعادة المحاولة.',
                'The batch could not be completed. Row details are unavailable; you can retry.',
                'Le traitement du lot a échoué. Les détails des lignes sont indisponibles ; vous pouvez réessayer.',
              );
        _importing = false;
        _complete = false;
      });
    }
  }

  String _rowError(String? code) => switch (code) {
    'name_required' => _importLabel(
      context,
      'الاسم بالعربية مطلوب',
      'Arabic name is required',
      'Le nom arabe est requis',
    ),
    'hire_date_invalid' => _importLabel(
      context,
      'تاريخ التوظيف غير صالح',
      'Invalid hire date',
      'Date d’embauche invalide',
    ),
    'birth_date_invalid' => _importLabel(
      context,
      'تاريخ الميلاد غير صالح',
      'Invalid birth date',
      'Date de naissance invalide',
    ),
    'probation_date_invalid' => _importLabel(
      context,
      'تاريخ نهاية التجربة غير صالح',
      'Invalid probation date',
      'Date de fin d’essai invalide',
    ),
    'nssf_date_invalid' => _importLabel(
      context,
      'تاريخ تسجيل الضمان غير صالح',
      'Invalid NSSF registration date',
      'Date d’inscription NSSF invalide',
    ),
    'email_invalid' => _importLabel(
      context,
      'البريد الإلكتروني غير صالح',
      'Invalid email address',
      'Adresse e-mail invalide',
    ),
    'employee_no_invalid' => _importLabel(
      context,
      'الرقم الوظيفي غير صالح',
      'Invalid employee number',
      'Matricule invalide',
    ),
    'dependents_invalid' => _importLabel(
      context,
      'عدد المعالين يجب أن يكون بين 0 و30',
      'Dependents must be between 0 and 30',
      'Le nombre de personnes à charge doit être entre 0 et 30',
    ),
    'duplicate_in_workbook' => _importLabel(
      context,
      'رقم أو بريد مكرر داخل الملف',
      'Duplicate number or email in this workbook',
      'Matricule ou e-mail en double dans le classeur',
    ),
    'formula_not_supported' => _importLabel(
      context,
      'لا تُستورد الخلايا التي تحتوي على معادلات',
      'Formula cells are not imported',
      'Les cellules contenant des formules ne sont pas importées',
    ),
    'field_too_long' => _importLabel(
      context,
      'إحدى القيم أطول من الحد المسموح',
      'One of the values is too long',
      'Une des valeurs dépasse la limite',
    ),
    'marital_status_invalid' => _importLabel(
      context,
      'الحالة الاجتماعية غير معروفة',
      'Unknown marital status',
      'État civil inconnu',
    ),
    'employment_type_invalid' => _importLabel(
      context,
      'نوع التوظيف غير معروف',
      'Unknown employment type',
      'Type d’emploi inconnu',
    ),
    'attendance_method_invalid' => _importLabel(
      context,
      'طريقة الحضور غير معروفة',
      'Unknown attendance method',
      'Mode de présence inconnu',
    ),
    'duplicate_server' => _importLabel(
      context,
      'الرقم أو البريد مستخدم مسبقاً',
      'Number or email already exists',
      'Matricule ou e-mail déjà utilisé',
    ),
    'conflict' => _importLabel(
      context,
      'تعارضت بيانات الصف مع سجل موجود',
      'This row conflicts with existing employee data',
      'Cette ligne entre en conflit avec des données de salarié existantes',
    ),
    'invalid' => _importLabel(
      context,
      'بيانات الصف غير صالحة',
      'The row data is invalid',
      'Les données de la ligne sont invalides',
    ),
    'not_sent' => _importLabel(
      context,
      'لم يُرسل هذا الصف بعد توقف الاتصال',
      'Not sent after the connection stopped',
      'Ligne non envoyée après interruption de la connexion',
    ),
    'permission' => _importLabel(
      context,
      'لا تملك صلاحية الإضافة',
      'You cannot add employees',
      'Vous ne pouvez pas ajouter de salariés',
    ),
    'failed' => _importLabel(
      context,
      'تعذّرت إضافة هذا الصف',
      'This row could not be added',
      'Impossible d’ajouter cette ligne',
    ),
    _ => _importLabel(
      context,
      'الصف غير صالح',
      'This row is invalid',
      'Cette ligne est invalide',
    ),
  };

  @override
  Widget build(BuildContext context) {
    final preview = _preview;
    final validRows = preview?.validCount ?? 0;
    return AlertDialog(
      title: Text(
        _importLabel(
          context,
          'استيراد الموظفين من Excel',
          'Import employees from Excel',
          'Importer des salariés depuis Excel',
        ),
      ),
      content: SizedBox(
        width: 760,
        height: 500,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              _importLabel(
                context,
                'اختر ملف XLSX. تتم قراءة الورقة الأولى فقط، حتى 500 صف و32 عموداً. الاسم بالعربية وتاريخ التوظيف مطلوبان. نسّق أرقام الهاتف والهوية كـ Text للحفاظ على الأصفار الأولى.',
                'Choose an XLSX workbook. Only the first sheet is read, up to 500 rows and 32 columns. Arabic name and hire date are required. Format phone and identity numbers as Text to preserve leading zeros.',
                'Choisissez un classeur XLSX. Seule la première feuille est lue, jusqu’à 500 lignes et 32 colonnes. Le nom arabe et la date d’embauche sont requis. Formatez téléphone et identité en Texte pour conserver les zéros initiaux.',
              ),
            ),
            const SizedBox(height: 14),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: OutlinedButton.icon(
                onPressed: _loading || _importing ? null : _chooseWorkbook,
                icon: _loading
                    ? const SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.upload_file_outlined),
                label: Text(
                  _importLabel(
                    context,
                    'اختيار ملف Excel',
                    'Choose Excel file',
                    'Choisir un fichier Excel',
                  ),
                ),
              ),
            ),
            if (_workbookName != null) ...[
              const SizedBox(height: 6),
              Text('$_workbookName · ${preview!.sheetName}'),
              Text(
                _importLabel(
                  context,
                  'جاهز: ${preview.validCount} · يحتاج تصحيحاً: ${preview.invalidCount}',
                  'Ready: ${preview.validCount} · Needs correction: ${preview.invalidCount}',
                  'Prêts : ${preview.validCount} · À corriger : ${preview.invalidCount}',
                ),
              ),
            ],
            if (_fileError != null) ...[
              const SizedBox(height: 8),
              Text(
                _fileError!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
            if (_batchError != null) ...[
              const SizedBox(height: 8),
              Text(
                _batchError!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
            if (_importing) ...[
              const SizedBox(height: 8),
              LinearProgressIndicator(
                value: null,
              ),
              Text(
                _importLabel(
                  context,
                  'جارٍ إرسال $validRows صفاً صالحاً ضمن دفعة واحدة.',
                  'Submitting $validRows valid rows as one batch.',
                  'Envoi de $validRows lignes valides en un seul lot.',
                ),
              ),
            ],
            if (_complete)
              Text(
                _importLabel(
                  context,
                  'اكتمل الاستيراد: أضيف $_succeeded، وتعذّر $_failed.',
                  'Import complete: $_succeeded added, $_failed failed.',
                  'Importation terminée : $_succeeded ajoutés, $_failed échecs.',
                ),
              ),
            const SizedBox(height: 8),
            Expanded(
              child: preview == null
                  ? Center(
                      child: Text(
                        _importLabel(
                          context,
                          'ستظهر معاينة الصفوف هنا.',
                          'The row preview will appear here.',
                          'L’aperçu des lignes apparaîtra ici.',
                        ),
                      ),
                    )
                  : ListView.separated(
                      itemCount: preview.rows.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (context, index) {
                        final row = preview.rows[index];
                        final result = _rowResults[index];
                        final error =
                            row.errorCode ??
                            (result == 'conflict'
                                ? 'conflict'
                                : _rowErrorCodes[index] ??
                                      (result == null || result == 'success'
                                          ? null
                                          : result));
                        final subtitle = [
                          if (row.employeeNo.isNotEmpty) row.employeeNo,
                          row.hireDate,
                          if (error != null) _rowError(error),
                          if (result == 'success')
                            _importLabel(
                              context,
                              'تمت الإضافة',
                              'Added',
                              'Ajouté',
                            ),
                        ].join(' · ');
                        return ListTile(
                          dense: true,
                          leading: CircleAvatar(
                            radius: 16,
                            child: Text('${row.rowNumber}'),
                          ),
                          title: Text(
                            row.nameAr.isEmpty
                                ? _importLabel(
                                    context,
                                    'اسم غير محدد',
                                    'Unnamed row',
                                    'Ligne sans nom',
                                  )
                                : row.nameAr,
                          ),
                          subtitle: Text(
                            subtitle,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          trailing: Icon(
                            error != null
                                ? Icons.error_outline
                                : result == 'success'
                                ? Icons.check_circle_outline
                                : Icons.person_outline,
                            color: error != null
                                ? Theme.of(context).colorScheme.error
                                : result == 'success'
                                ? Theme.of(context).colorScheme.primary
                                : null,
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
          onPressed: _importing
              ? null
              : () => Navigator.pop(context, _succeeded > 0),
          child: Text(_importLabel(context, 'إغلاق', 'Close', 'Fermer')),
        ),
        FilledButton.icon(
          onPressed:
              _importing ||
                  _loading ||
                  _complete ||
                  !widget.canManage ||
                  validRows == 0
              ? null
              : _importValidRows,
          icon: const Icon(Icons.playlist_add_check_outlined),
          label: Text(
            _importLabel(
              context,
              _batchError == null
                  ? 'استيراد $validRows صفوف صالحة'
                  : 'إعادة محاولة الدفعة',
              _batchError == null
                  ? 'Import $validRows valid rows'
                  : 'Retry batch',
              _batchError == null
                  ? 'Importer $validRows lignes valides'
                  : 'Réessayer le lot',
            ),
          ),
        ),
      ],
    );
  }
}
