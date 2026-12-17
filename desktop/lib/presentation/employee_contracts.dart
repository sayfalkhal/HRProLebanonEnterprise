import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/providers.dart';
import '../data/branch_record.dart';
import '../data/contract_printouts.dart';
import '../data/host_client.dart';
import '../l10n/generated/app_localizations.dart';
import 'employee_documents.dart';
import 'employee_contract_templates.dart';
import 'employee_contract_eligibility.dart';

String _contractText(BuildContext context, String ar, String en, String fr) =>
    switch (Localizations.localeOf(context).languageCode) {
      'ar' => ar,
      'fr' => fr,
      _ => en,
    };

String _contractFrequencyLabel(BuildContext context, String value) =>
    switch (value) {
      'commission' => _contractText(
        context,
        'عمولة فقط',
        'Commission-only',
        'Commission uniquement',
      ),
      'hourly' => _contractText(context, 'بالساعة', 'Hourly', 'À l’heure'),
      'daily' => _contractText(context, 'يومياً', 'Daily', 'Par jour'),
      'weekly' => _contractText(context, 'أسبوعياً', 'Weekly', 'Par semaine'),
      _ => _contractText(context, 'شهرياً', 'Monthly', 'Par mois'),
    };

String _contractTypeLabel(BuildContext context, String value) =>
    switch (value) {
      'open_ended' => _contractText(
        context,
        'غير محدد المدة',
        'Open-ended',
        'Indéterminé',
      ),
      'fixed_term' => _contractText(
        context,
        'محدد المدة',
        'Fixed-term',
        'À durée déterminée',
      ),
      'part_time' => _contractText(
        context,
        'دوام جزئي',
        'Part-time',
        'À temps partiel',
      ),
      'temporary' => _contractText(context, 'مؤقت', 'Temporary', 'Temporaire'),
      'consultancy' => _contractText(
        context,
        'استشاري',
        'Consultancy',
        'Conseil',
      ),
      'internship' => _contractText(context, 'تدريب', 'Internship', 'Stage'),
      _ => value,
    };

class _AllowanceFields {
  final name = TextEditingController();
  final amount = TextEditingController();

  void dispose() {
    name.dispose();
    amount.dispose();
  }
}

class EmployeeContractsPage extends ConsumerStatefulWidget {
  const EmployeeContractsPage({required this.company, super.key});
  final Company company;

  @override
  ConsumerState<EmployeeContractsPage> createState() =>
      _EmployeeContractsPageState();
}

class _EmployeeContractsPageState extends ConsumerState<EmployeeContractsPage> {
  List<EmployeeRecord> _employees = [];
  EmployeeRecord? _selected;
  List<Map<String, dynamic>> _contracts = [];
  List<Map<String, dynamic>> _expiringContracts = [];
  Map<String, EmployeeBranchCapabilities> _branchCapabilities = {};
  int _noticeDays = 30;
  bool _noticeDaysVisible = false;
  bool _expiryHasMore = false;
  String? _expiryNextCursor;
  int _expiryRequestGeneration = 0;
  bool _loading = true;
  bool _expiryLoading = false;
  bool _savingExpiryWindow = false;
  int _contractRequestGeneration = 0;
  bool _canManage = false;
  bool _canReadSensitive = false;
  bool _expiryAccessConfirmed = false;
  bool _expiryAccessDenied = false;
  String? _error;
  String? _expiryError;

  bool get _canRequestExpiryAlerts =>
      _canReadSensitive ||
      _branchCapabilities.values.any((capabilities) =>
          capabilities.canReadSensitive);

  bool get _showExpiryAlertCard =>
      !_expiryAccessDenied &&
      (_canReadSensitive ||
          _expiryAccessConfirmed ||
          _expiryLoading ||
          (_expiryError != null && _canRequestExpiryAlerts));

  bool get _selectedCanReadSensitive =>
      _selected?.canReadSensitive == true;

  @override
  void initState() {
    super.initState();
    _loadEmployees();
  }

  Future<void> _loadEmployees() async {
    _expiryRequestGeneration++;
    _contractRequestGeneration++;
    final token = ref.read(sessionProvider);
    if (token == null) {
      if (!mounted) return;
      setState(() {
        _employees = [];
        _selected = null;
        _branchCapabilities = {};
        _contracts = [];
        _expiringContracts = [];
        _noticeDaysVisible = false;
        _expiryHasMore = false;
        _expiryNextCursor = null;
        _expiryAccessConfirmed = false;
        _expiryAccessDenied = false;
        _expiryError = null;
        _expiryLoading = false;
        _canManage = false;
        _canReadSensitive = false;
        _loading = false;
        _error = null;
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
      _expiryLoading = false;
    });
    try {
      final directory = await ref
          .read(hostProvider)
          .employees(token, widget.company.id);
      if (!mounted) return;
      setState(() {
        _employees = directory.items;
        _branchCapabilities = directory.branchCapabilities;
        _selected = directory.items.isEmpty ? null : directory.items.first;
        _canManage = directory.canManage;
        _canReadSensitive = directory.canReadSensitive;
      });
      if (_selectedCanReadSensitive) {
        await _loadContracts(_selected!);
      } else if (mounted) {
        setState(() {
          _contracts = [];
          _loading = false;
        });
      }
      await _loadExpiryAlerts();
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = _contractText(
            context,
            'تعذّر تحميل قائمة الموظفين.',
            'Could not load the employee list.',
            'Impossible de charger la liste du personnel.',
          );
          _loading = false;
        });
      }
    }
  }

  Future<void> _refreshSelectedEmployee() async {
    _expiryRequestGeneration++;
    _contractRequestGeneration++;
    final previous = _selected;
    final token = ref.read(sessionProvider);
    if (token == null) {
      if (!mounted) return;
      setState(() {
        _employees = [];
        _selected = null;
        _branchCapabilities = {};
        _contracts = [];
        _expiringContracts = [];
        _noticeDaysVisible = false;
        _expiryHasMore = false;
        _expiryNextCursor = null;
        _expiryAccessConfirmed = false;
        _expiryAccessDenied = false;
        _expiryError = null;
        _expiryLoading = false;
        _canManage = false;
        _canReadSensitive = false;
        _loading = false;
        _error = null;
      });
      return;
    }
    if (mounted) {
      setState(() {
        _expiryLoading = false;
        _loading = true;
        _error = null;
      });
    }
    try {
      final directory = await ref
          .read(hostProvider)
          .employees(token, widget.company.id);
      if (!mounted) return;
      EmployeeRecord? selected;
      for (final item in directory.items) {
        if (item.id == previous?.id) {
          selected = item;
          break;
        }
      }
      selected ??= directory.items.isEmpty ? null : directory.items.first;
      setState(() {
        _employees = directory.items;
        _branchCapabilities = directory.branchCapabilities;
        _selected = selected;
        _canManage = directory.canManage;
        _canReadSensitive = directory.canReadSensitive;
      });
      if (selected != null && selected.canReadSensitive) {
        await _loadContracts(selected);
      } else if (mounted) {
        setState(() {
          _contracts = [];
          _loading = false;
        });
      }
      await _loadExpiryAlerts();
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = _contractText(
            context,
            'تعذّر تحديث ملف الموظف.',
            'Could not refresh the employee file.',
            'Impossible d’actualiser le dossier employé.',
          );
          _loading = false;
        });
      }
    }
  }

  Future<void> _loadContracts(EmployeeRecord employee) async {
    final generation = ++_contractRequestGeneration;
    final token = ref.read(sessionProvider);
    if (mounted && _selected?.id == employee.id &&
        generation == _contractRequestGeneration) {
      setState(() {
        _contracts = [];
        _loading = true;
        _error = null;
      });
    }
    if (token == null || !employee.canReadSensitive) {
      if (mounted &&
          generation == _contractRequestGeneration &&
          _selected?.id == employee.id) {
        setState(() {
          _contracts = [];
          _loading = false;
        });
      }
      return;
    }
    try {
      final rows = await ref
          .read(hostProvider)
          .employeeContracts(token, widget.company.id, employee);
      if (mounted &&
          generation == _contractRequestGeneration &&
          token == ref.read(sessionProvider) &&
          _selected?.id == employee.id &&
          _selectedCanReadSensitive) {
        setState(() => _contracts = rows);
      }
    } catch (_) {
      if (mounted &&
          generation == _contractRequestGeneration &&
          token == ref.read(sessionProvider) &&
          _selected?.id == employee.id &&
          _selectedCanReadSensitive) {
        setState(
          () => _error = _contractText(
            context,
            'تعذّر تحميل العقود. تحقق من صلاحية قراءة البيانات الحساسة.',
            'Could not load contracts. Check sensitive-data access.',
            'Impossible de charger les contrats. Vérifiez l’accès aux données sensibles.',
          ),
        );
      }
    } finally {
      if (mounted &&
          generation == _contractRequestGeneration &&
          token == ref.read(sessionProvider) &&
          _selected?.id == employee.id) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _loadExpiryAlerts({bool append = false}) async {
    final token = ref.read(sessionProvider);
    if (!mounted) return;
    if (token == null || !_canRequestExpiryAlerts) {
      _expiryRequestGeneration++;
      setState(() {
        _expiringContracts = [];
        _noticeDaysVisible = false;
        _expiryHasMore = false;
        _expiryNextCursor = null;
        _expiryAccessConfirmed = false;
        _expiryAccessDenied = false;
        _expiryError = null;
        _expiryLoading = false;
      });
      return;
    }
    if (append &&
        (_loading ||
            _savingExpiryWindow ||
            _expiryLoading ||
            !_expiryHasMore ||
            _expiryNextCursor == null)) {
      return;
    }
    final generation = ++_expiryRequestGeneration;
    const limit = 100;
    final cursor = append ? _expiryNextCursor! : null;
    setState(() {
      _expiryLoading = true;
      _expiryError = null;
      if (!append) {
        _expiryAccessDenied = false;
        _expiringContracts = [];
        _noticeDaysVisible = false;
        _expiryHasMore = false;
        _expiryNextCursor = null;
      }
    });
    try {
      final result = await ref
          .read(hostProvider)
          .employeeContractExpiries(
            token,
            widget.company.id,
            limit: limit,
            cursor: cursor,
          );
      if (!mounted ||
          generation != _expiryRequestGeneration ||
          token != ref.read(sessionProvider)) {
        return;
      }
      final rows = (result['contracts'] as List)
          .map((row) => Map<String, dynamic>.from(row as Map))
          .toList();
      final hasMore = result['has_more'] as bool;
      final nextCursor = result['next_cursor'];
      if (nextCursor != null &&
          (nextCursor is! String || nextCursor.isEmpty)) {
        throw const FormatException('Invalid contract expiry continuation.');
      }
      if (hasMore && (nextCursor == null || nextCursor == cursor)) {
        throw const FormatException('Invalid contract expiry continuation.');
      }
      if (!hasMore && nextCursor != null) {
        throw const FormatException('Invalid contract expiry continuation.');
      }
      final rawNoticeDaysVisible = result['notice_days_visible'];
      if (rawNoticeDaysVisible is! bool) {
        throw const FormatException('Invalid visible contract notice window.');
      }
      final noticeDaysVisible =
          _canReadSensitive && rawNoticeDaysVisible;
      final noticeDays = result['notice_days'];
      if (noticeDaysVisible && noticeDays is! int) {
        throw const FormatException('Invalid visible contract notice window.');
      }
      setState(() {
        _expiryAccessConfirmed = true;
        _expiryAccessDenied = false;
        _noticeDaysVisible = noticeDaysVisible;
        if (noticeDaysVisible) _noticeDays = noticeDays as int;
        _expiringContracts = append
            ? [..._expiringContracts, ...rows]
            : rows;
        _expiryHasMore = hasMore;
        _expiryNextCursor = hasMore ? nextCursor as String : null;
      });
    } catch (error) {
      if (mounted &&
          generation == _expiryRequestGeneration &&
          token == ref.read(sessionProvider)) {
        final denied =
            error is HostError && error.reason == ApiFailure.forbidden;
        setState(() {
          _expiryError = AppLocalizations.of(context)!.contractExpiryLoadFailed;
          if (denied || !append) {
            _expiringContracts = [];
            _noticeDaysVisible = false;
            _expiryHasMore = false;
            _expiryNextCursor = null;
          }
          if (denied) {
            _expiryAccessConfirmed = false;
            _expiryAccessDenied = true;
          }
        });
      }
    } finally {
      if (mounted && generation == _expiryRequestGeneration) {
        setState(() => _expiryLoading = false);
      }
    }
  }

  Future<void> _loadMoreExpiryAlerts() =>
      _loadExpiryAlerts(append: true);

  Future<void> _editExpiryWindow() async {
    if (!_canManage ||
        !_canReadSensitive ||
        !_noticeDaysVisible ||
        _savingExpiryWindow) {
      return;
    }
    final days = await showDialog<int>(
      context: context,
      builder: (_) => _ContractExpiryWindowDialog(initialDays: _noticeDays),
    );
    if (days == null || !mounted) return;
    final token = ref.read(sessionProvider);
    if (token == null) return;
    setState(() => _savingExpiryWindow = true);
    try {
      await ref
          .read(hostProvider)
          .setEmployeeContractExpiryNotice(
            token,
            widget.company.id,
            newOperationId(),
            days,
          );
      await _loadExpiryAlerts();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _contractText(
                context,
                'تعذّر حفظ مهلة التنبيه. تحقق من الصلاحيات والاتصال.',
                'Could not save the notice window. Check access and connection.',
                'Impossible d’enregistrer le délai. Vérifiez l’accès et la connexion.',
              ),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _savingExpiryWindow = false);
    }
  }

  Future<void> _add() async {
    final employee = _selected;
    if (employee == null ||
        !employee.canManage ||
        !employee.canReadSensitive) {
      return;
    }
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) =>
          EmployeeContractDialog(company: widget.company, employee: employee),
    );
    if (saved == true && mounted) await _refreshSelectedEmployee();
  }

  Future<void> _manageTemplates() async {
    if (!_canManage || !_canReadSensitive) return;
    await showDialog<bool>(
      context: context,
      builder: (_) => EmployeeContractTemplatesDialog(company: widget.company),
    );
  }

  Future<void> _addRevision(
    Map<String, dynamic> contract,
    String revisionType,
  ) async {
    final employee = _selected;
    if (employee == null ||
        !employee.canManage ||
        !employee.canReadSensitive) {
      return;
    }
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => EmployeeContractRevisionDialog(
        company: widget.company,
        employee: employee,
        contract: contract,
        revisionType: revisionType,
      ),
    );
    if (saved == true && mounted) await _refreshSelectedEmployee();
  }

  Future<void> _renew(Map<String, dynamic> contract) async {
    final employee = _selected;
    if (employee == null ||
        !employee.canManage ||
        !employee.canReadSensitive) {
      return;
    }
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => EmployeeContractRenewalDialog(
        company: widget.company,
        employee: employee,
        sourceContract: contract,
      ),
    );
    if (saved == true && mounted) await _refreshSelectedEmployee();
  }

  Future<void> _attachSignedContractFile(Map<String, dynamic> contract) async {
    final employee = _selected;
    if (employee == null ||
        !employee.canManage ||
        !employee.canReadSensitive ||
        contract['status'] != 'signed') {
      return;
    }
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => EmployeeDocumentDialog(
        company: widget.company,
        employee: employee,
        signedContract: contract,
      ),
    );
    if (saved == true && mounted) await _refreshSelectedEmployee();
  }

  Future<void> _downloadSignedContractFile(
    Map<String, dynamic> attachment,
  ) async {
    final employee = _selected;
    final token = ref.read(sessionProvider);
    if (employee == null || token == null || !employee.canReadSensitive) return;
    try {
      final payload = await ref
          .read(hostProvider)
          .downloadEmployeeDocument(
            token,
            widget.company.id,
            employee,
            attachment['id'] as String,
          );
      await ref
          .read(employeeDocumentFilesProvider)
          .save(
            payload['file_name'] as String? ?? 'signed-contract.pdf',
            base64Decode(payload['content_base64'] as String),
          );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _contractText(
                context,
                'تعذّر تنزيل النسخة الموقّعة. تحقق من الصلاحيات والاتصال.',
                'Could not download the signed copy. Check access and connection.',
                'Impossible de télécharger la copie signée. Vérifiez l’accès et la connexion.',
              ),
            ),
          ),
        );
      }
    }
  }

  Future<void> _printContract(
    Map<String, dynamic> contract,
    String locale,
  ) async {
    final employee = _selected;
    if (employee == null || !employee.canReadSensitive) return;
    try {
      final bytes = await ContractPrintouts.render(
        company: widget.company,
        employee: employee,
        contract: contract,
        locale: locale,
      );
      final saved = await ref
          .read(employeePrintFilesProvider)
          .saveAndOpen(
            'contract-${employee.employeeNo}-${contract['id']}-$locale',
            bytes,
          );
      if (mounted && saved) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _contractText(
                context,
                'فُتح ملف العقد PDF. استخدم أمر الطباعة في عارض PDF.',
                'Contract PDF opened. Use the Print command in your PDF viewer.',
                'Le PDF du contrat est ouvert. Utilisez Imprimer dans le lecteur PDF.',
              ),
            ),
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _contractText(
                context,
                'تعذّر إنشاء ملف العقد. تحقق من الخطوط وصلاحية الحفظ.',
                'Could not create the contract PDF. Check fonts and save access.',
                'Impossible de créer le PDF du contrat. Vérifiez les polices et l’accès au fichier.',
              ),
            ),
          ),
        );
      }
    }
  }

  Future<void> _submitForApproval(Map<String, dynamic> contract) async {
    final employee = _selected;
    final token = ref.read(sessionProvider);
    if (employee == null ||
        token == null ||
        !employee.canManage ||
        !employee.canReadSensitive) {
      return;
    }
    try {
      await ref
          .read(hostProvider)
          .employeeContractApproval(
            token,
            widget.company.id,
            employee,
            contract,
            newOperationId(),
            'submit',
          );
      if (mounted) await _refreshSelectedEmployee();
    } on HostError catch (error) {
      if (mounted) {
        setState(
          () => _error = error.reason == ApiFailure.conflict
              ? _contractText(
                  context,
                  'تغيّرت حالة العقد. حدّث القائمة.',
                  'The contract changed. Refresh the list.',
                  'Le contrat a changé. Actualisez la liste.',
                )
              : _contractText(
                  context,
                  'تعذّر إرسال العقد للموافقة.',
                  'Could not submit the contract for approval.',
                  'Impossible d’envoyer le contrat pour approbation.',
                ),
        );
      }
    }
  }

  Future<void> _decideApproval(
    Map<String, dynamic> contract,
    String decision,
  ) async {
    final employee = _selected;
    final token = ref.read(sessionProvider);
    if (employee == null ||
        token == null ||
        !employee.canReadSensitive ||
        contract['can_approve'] != true) {
      return;
    }
    String? note;
    if (decision == 'reject') {
      final controller = TextEditingController();
      note = await showDialog<String>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(
            _contractText(
              context,
              'سبب الرفض',
              'Rejection reason',
              'Motif du refus',
            ),
          ),
          content: TextField(
            controller: controller,
            autofocus: true,
            maxLength: 500,
            maxLines: 3,
            decoration: InputDecoration(
              labelText: _contractText(
                context,
                'ملاحظة مطلوبة',
                'Required note',
                'Note obligatoire',
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(_contractText(context, 'إلغاء', 'Cancel', 'Annuler')),
            ),
            FilledButton(
              onPressed: () {
                if (controller.text.trim().isNotEmpty) {
                  Navigator.pop(context, controller.text.trim());
                }
              },
              child: Text(
                _contractText(context, 'تأكيد الرفض', 'Reject', 'Refuser'),
              ),
            ),
          ],
        ),
      );
      controller.dispose();
      if (note == null) return;
    }
    try {
      await ref
          .read(hostProvider)
          .employeeContractApproval(
            token,
            widget.company.id,
            employee,
            contract,
            newOperationId(),
            decision,
            note: note,
          );
      if (mounted) await _refreshSelectedEmployee();
    } on HostError catch (error) {
      if (mounted) {
        setState(
          () => _error = error.reason == ApiFailure.conflict
              ? _contractText(
                  context,
                  'حالة الموافقة تغيّرت. حدّث القائمة.',
                  'The approval state changed. Refresh the list.',
                  'L’état de l’approbation a changé. Actualisez la liste.',
                )
              : _contractText(
                  context,
                  'تعذّر حفظ قرار الموافقة.',
                  'Could not save the approval decision.',
                  'Impossible d’enregistrer la décision.',
                ),
        );
      }
    }
  }

  Future<void> _showRevisionHistory(Map<String, dynamic> contract) async {
    final employee = _selected;
    final token = ref.read(sessionProvider);
    if (employee == null || token == null || !employee.canReadSensitive) return;
    try {
      final revisions = await ref
          .read(hostProvider)
          .employeeContractRevisions(
            token,
            widget.company.id,
            employee,
            contract,
          );
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(
            _contractText(
              context,
              'نسخ العقد',
              'Contract versions',
              'Versions du contrat',
            ),
          ),
          content: SizedBox(
            width: 620,
            height: (MediaQuery.sizeOf(context).height * 0.6)
                .clamp(240.0, 520.0)
                .toDouble(),
            child: revisions.isEmpty
                ? Center(
                    child: Text(
                      _contractText(
                        context,
                        'لا توجد نسخ محفوظة.',
                        'No saved versions.',
                        'Aucune version enregistrée.',
                      ),
                    ),
                  )
                : ListView.separated(
                    itemCount: revisions.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (context, index) {
                      final revision = revisions[index];
                      final details = Map<String, dynamic>.from(
                        revision['details'] as Map? ?? const {},
                      );
                      final type = revision['revision_type'] as String? ?? '';
                      final typeLabel = switch (type) {
                        'original' => _contractText(
                          context,
                          'الأصل',
                          'Original',
                          'Originale',
                        ),
                        'appendix' => _contractText(
                          context,
                          'ملحق',
                          'Appendix',
                          'Avenant',
                        ),
                        _ => _contractText(
                          context,
                          'تعديل',
                          'Amendment',
                          'Modification',
                        ),
                      };
                      final summary = revision['summary'] as String?;
                      return ListTile(
                        leading: CircleAvatar(
                          child: Text('${revision['revision_no']}'),
                        ),
                        title: Text('$typeLabel · ${revision['effective_on']}'),
                        subtitle: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (summary != null && summary.isNotEmpty)
                              Text(summary),
                            if ((details['salary_amount'] as String? ?? '')
                                .isNotEmpty)
                              Text(
                                '${_contractText(context, 'الراتب', 'Salary', 'Salaire')}: ${details['salary_amount']} ${details['salary_currency']}',
                              ),
                            if (details['pay_frequency'] == 'commission')
                              Text(
                                _contractText(
                                  context,
                                  'نوع الأجر: عمولة فقط',
                                  'Pay type: commission-only',
                                  'Type de rémunération : commission uniquement',
                                ),
                              ),
                            if ((details['terms'] as String? ?? '').isNotEmpty)
                              Text(details['terms'] as String),
                            Text(
                              '${_contractText(context, 'تاريخ الحفظ', 'Recorded', 'Enregistrée')}: ${revision['recorded_at']}',
                            ),
                          ],
                        ),
                        isThreeLine: summary != null,
                      );
                    },
                  ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(_contractText(context, 'إغلاق', 'Close', 'Fermer')),
            ),
          ],
        ),
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _contractText(
                context,
                'تعذّر تحميل سجل نسخ العقد.',
                'Could not load contract version history.',
                'Impossible de charger l’historique du contrat.',
              ),
            ),
          ),
        );
      }
    }
  }

  Future<void> _showEligibilityHistory(
    Map<String, dynamic> contract,
  ) async {
    final employee = _selected;
    if (employee == null || !employee.canReadSensitive) return;
    await showDialog<void>(
      context: context,
      builder: (_) => EmployeeContractEligibilityDialog(
        company: widget.company,
        employee: employee,
        contract: contract,
        canManage: employee.canManage,
      ),
    );
  }

  Future<void> _changeStatus(
    Map<String, dynamic> contract,
    String status,
  ) async {
    final employee = _selected;
    final token = ref.read(sessionProvider);
    if (employee == null || token == null) return;
    final terminating = status == 'terminated';
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          terminating
              ? _contractText(
                  context,
                  'إنهاء العقد',
                  'Terminate contract',
                  'Résilier le contrat',
                )
              : _contractText(
                  context,
                  'تأكيد توقيع العقد',
                  'Confirm contract signing',
                  'Confirmer la signature',
                ),
        ),
        content: Text(
          terminating
              ? _contractText(
                  context,
                  'سيُحفظ الإنهاء في سجل التدقيق ولا يمكن التراجع عنه من هذه الشاشة.',
                  'Termination will be recorded in the audit history and cannot be reversed here.',
                  'La résiliation sera inscrite dans l’audit et ne peut pas être annulée ici.',
                )
              : _contractText(
                  context,
                  'سيُسجّل العقد على أنه موقّع في سجل التدقيق.',
                  'The contract will be marked signed in the audit history.',
                  'Le contrat sera marqué signé dans l’audit.',
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(_contractText(context, 'إلغاء', 'Cancel', 'Annuler')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(
              terminating
                  ? _contractText(context, 'إنهاء', 'Terminate', 'Résilier')
                  : _contractText(context, 'توقيع', 'Sign', 'Signer'),
            ),
          ),
        ],
      ),
    );
    if (accepted != true) return;
    try {
      await ref
          .read(hostProvider)
          .setEmployeeContractStatus(
            token,
            widget.company.id,
            employee,
            contract,
            newOperationId(),
            status,
          );
      if (mounted) await _refreshSelectedEmployee();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _contractText(
                context,
                'تعذّر تحديث حالة العقد؛ ربما تغيّر السجل أو الصلاحية.',
                'Could not update the contract. It may have changed or access may be missing.',
                'Impossible de modifier le contrat. Il a peut-être changé ou l’accès manque.',
              ),
            ),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final employee = _selected;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          _contractText(
            context,
            'عقود الموظفين',
            'Employee contracts',
            'Contrats du personnel',
          ),
        ),
        actions: [
          IconButton(
            tooltip: _contractText(context, 'تحديث', 'Refresh', 'Actualiser'),
            onPressed: _loadEmployees,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, bounds) {
          final padding = bounds.maxWidth >= 900 ? 32.0 : 16.0;
          return ListView(
            padding: EdgeInsets.all(padding),
            children: [
              Text(
                _contractText(
                  context,
                  'سجلات العقود المرتبطة بملفات الموظفين',
                  'Contract records linked to employee files',
                  'Contrats associés aux dossiers du personnel',
                ),
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 16),
              if (_showExpiryAlertCard)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(Icons.notifications_active_outlined),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                _noticeDaysVisible
                                    ? _contractText(
                                        context,
                                        'العقود التي تنتهي خلال $_noticeDays يوماً',
                                        'Contracts ending within $_noticeDays days',
                                        'Contrats expirant dans $_noticeDays jours',
                                      )
                                    : AppLocalizations.of(
                                        context,
                                      )!.contractExpiryUpcoming,
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                            ),
                            if (_canManage && _noticeDaysVisible)
                              IconButton(
                                tooltip: _contractText(
                                  context,
                                  'تعديل المهلة',
                                  'Change notice window',
                                  'Modifier le délai',
                                ),
                                onPressed: _savingExpiryWindow
                                    ? null
                                    : _editExpiryWindow,
                                icon: const Icon(Icons.settings_outlined),
                              ),
                          ],
                        ),
                        if (_expiryLoading)
                          const LinearProgressIndicator(),
                        if (_expiryError != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Text(
                              _expiryError!,
                              style: TextStyle(color: colors.error),
                            ),
                          ),
                        if (!_expiryLoading &&
                            _expiryError == null &&
                            _expiringContracts.isEmpty)
                          Text(
                            _contractText(
                              context,
                              'ما في عقود موقّعة محددة المدة ضمن المهلة.',
                              'No signed fixed-term contracts are within this window.',
                              'Aucun contrat signé à durée déterminée dans ce délai.',
                            ),
                          ),
                        for (final alert in _expiringContracts)
                          ListTile(
                            dense: true,
                            leading: const Icon(
                              Icons.event_available_outlined,
                            ),
                            title: Text(
                              '${alert['employee_no']} · ${alert['ends_on']}',
                            ),
                            subtitle: Text(
                              _contractText(
                                context,
                                'متبقي ${alert['days_remaining']} يوم',
                                '${alert['days_remaining']} days remaining',
                                '${alert['days_remaining']} jours restants',
                              ),
                            ),
                            onTap: () {
                              final employeeId = alert['employee_id'];
                              EmployeeRecord? target;
                              for (final row in _employees) {
                                if (row.id == employeeId) {
                                  target = row;
                                  break;
                                }
                              }
                              if (target != null) {
                                setState(() {
                                  _selected = target;
                                  _contracts = [];
                                  _error = null;
                                  _loading = true;
                                });
                                _loadContracts(target);
                              }
                            },
                          ),
                        if (_expiryHasMore)
                          Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: TextButton.icon(
                              onPressed: _loading ||
                                      _savingExpiryWindow ||
                                      _expiryLoading
                                  ? null
                                  : _loadMoreExpiryAlerts,
                              icon: const Icon(Icons.expand_more),
                              label: Text(
                                AppLocalizations.of(
                                  context,
                                )!.contractExpiryLoadMore,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              const SizedBox(height: 16),
              if (_employees.isNotEmpty)
                Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<EmployeeRecord>(
                        initialValue: employee,
                        decoration: InputDecoration(
                          labelText: _contractText(
                            context,
                            'الموظف',
                            'Employee',
                            'Employé',
                          ),
                        ),
                        items: [
                          for (final item in _employees)
                            DropdownMenuItem(
                              value: item,
                              child: Text(
                                '${item.employeeNo}${item.personal?['first_name'] == null ? '' : ' · ${item.personal!['first_name']} ${item.personal!['last_name'] ?? ''}'}',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                        onChanged: (value) {
                          if (value != null) {
                            setState(() {
                              _selected = value;
                              _contracts = [];
                              _error = null;
                              _loading = true;
                            });
                            _loadContracts(value);
                          }
                        },
                      ),
                    ),
                    const SizedBox(width: 12),
                    FilledButton.icon(
                      onPressed:
                          employee == null ||
                                  !employee.canManage ||
                                  !employee.canReadSensitive
                          ? null
                          : _add,
                      icon: const Icon(Icons.add),
                      label: Text(
                        _contractText(
                          context,
                          'إضافة عقد',
                          'Add contract',
                          'Ajouter un contrat',
                        ),
                      ),
                    ),
                  ],
                )
              else if (!_loading)
                Text(
                  _contractText(
                    context,
                    'لا يوجد موظفون متاحون.',
                    'No employees are available.',
                    'Aucun employé disponible.',
                  ),
                ),
              if (_canManage && _canReadSensitive)
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton.icon(
                    onPressed: _manageTemplates,
                    icon: const Icon(Icons.library_books_outlined),
                    label: Text(
                      _contractText(
                        context,
                        'إدارة قوالب العقود',
                        'Manage contract templates',
                        'Gérer les modèles de contrat',
                      ),
                    ),
                  ),
                ),
              if (employee != null &&
                  !employee.canReadSensitive &&
                  !_loading)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    _contractText(
                      context,
                      'تحتاج إلى صلاحية قراءة البيانات الحساسة لعرض تفاصيل العقود.',
                      'Sensitive-data permission is required to view contract details.',
                      'L’accès aux données sensibles est requis pour consulter les contrats.',
                    ),
                    style: TextStyle(color: colors.error),
                  ),
                ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(_error!),
                    ),
                  ),
                ),
              if (_loading)
                const Padding(
                  padding: EdgeInsets.all(32),
                  child: Center(child: CircularProgressIndicator()),
                ),
              if (!_loading &&
                  _error == null &&
                  _contracts.isEmpty &&
                  employee != null &&
                  employee.canReadSensitive)
                Padding(
                  padding: const EdgeInsets.only(top: 16),
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Text(
                        _contractText(
                          context,
                          'لا توجد عقود مسجلة لهذا الموظف.',
                          'No contracts are recorded for this employee.',
                          'Aucun contrat enregistré pour cet employé.',
                        ),
                      ),
                    ),
                  ),
                ),
              for (final contract in _contracts)
                _ContractCard(
                  contract: contract,
                  canManage: employee?.canManage == true &&
                      employee?.canReadSensitive == true,
                  canPrint: employee?.canReadSensitive == true,
                  canApprove: contract['can_approve'] == true,
                  onStatus: (status) => _changeStatus(contract, status),
                  onRevision: (type) => _addRevision(contract, type),
                  onHistory: () => _showRevisionHistory(contract),
                  canReadEligibility: employee?.canReadSensitive == true,
                  onEligibility: () => _showEligibilityHistory(contract),
                  onRenew: () => _renew(contract),
                  onAttachSignedFile: () => _attachSignedContractFile(contract),
                  onDownloadSignedFile: _downloadSignedContractFile,
                  onPrintContract: (locale) => _printContract(contract, locale),
                  onSubmitApproval: () => _submitForApproval(contract),
                  onApprovalDecision: (decision) =>
                      _decideApproval(contract, decision),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _ContractExpiryWindowDialog extends StatefulWidget {
  const _ContractExpiryWindowDialog({required this.initialDays});
  final int initialDays;

  @override
  State<_ContractExpiryWindowDialog> createState() =>
      _ContractExpiryWindowDialogState();
}

class _ContractExpiryWindowDialogState
    extends State<_ContractExpiryWindowDialog> {
  late final TextEditingController _days;

  @override
  void initState() {
    super.initState();
    _days = TextEditingController(text: '${widget.initialDays}');
  }

  @override
  void dispose() {
    _days.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      _contractText(
        context,
        'مهلة تنبيه انتهاء العقد',
        'Contract expiry notice window',
        'Délai d’alerte d’expiration',
      ),
    ),
    content: TextField(
      key: const ValueKey('contract-expiry-notice-days'),
      controller: _days,
      autofocus: true,
      keyboardType: TextInputType.number,
      decoration: InputDecoration(
        labelText: _contractText(
          context,
          'عدد الأيام (1–365)',
          'Days (1–365)',
          'Jours (1–365)',
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(_contractText(context, 'إلغاء', 'Cancel', 'Annuler')),
      ),
      FilledButton(
        onPressed: () {
          final value = int.tryParse(_days.text.trim());
          if (value != null && value >= 1 && value <= 365) {
            Navigator.pop(context, value);
          }
        },
        child: Text(_contractText(context, 'حفظ', 'Save', 'Enregistrer')),
      ),
    ],
  );
}

class _ContractCard extends StatelessWidget {
  const _ContractCard({
    required this.contract,
    required this.canManage,
    required this.canPrint,
    required this.canApprove,
    required this.onStatus,
    required this.onRevision,
    required this.onHistory,
    required this.canReadEligibility,
    required this.onEligibility,
    required this.onRenew,
    required this.onAttachSignedFile,
    required this.onDownloadSignedFile,
    required this.onPrintContract,
    required this.onSubmitApproval,
    required this.onApprovalDecision,
  });
  final Map<String, dynamic> contract;
  final bool canManage;
  final bool canPrint;
  final bool canApprove;
  final ValueChanged<String> onStatus;
  final ValueChanged<String> onRevision;
  final VoidCallback onHistory;
  final bool canReadEligibility;
  final VoidCallback onEligibility;
  final VoidCallback onRenew;
  final VoidCallback onAttachSignedFile;
  final ValueChanged<Map<String, dynamic>> onDownloadSignedFile;
  final ValueChanged<String> onPrintContract;
  final VoidCallback onSubmitApproval;
  final ValueChanged<String> onApprovalDecision;

  @override
  Widget build(BuildContext context) {
    final details = Map<String, dynamic>.from(
      contract['details'] as Map? ?? const {},
    );
    final end = contract['ends_on'] as String?;
    final probation = contract['probation_ends_on'] as String?;
    final type = contract['contract_type'] as String? ?? '';
    final signedDocuments = (contract['signed_documents'] as List? ?? const [])
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
    final label = switch (type) {
      'open_ended' => _contractText(
        context,
        'غير محدد المدة',
        'Open-ended',
        'Indéterminé',
      ),
      'fixed_term' => _contractText(
        context,
        'محدد المدة',
        'Fixed-term',
        'À durée déterminée',
      ),
      'part_time' => _contractText(
        context,
        'دوام جزئي',
        'Part-time',
        'À temps partiel',
      ),
      'temporary' => _contractText(context, 'مؤقت', 'Temporary', 'Temporaire'),
      'consultancy' => _contractText(
        context,
        'استشاري',
        'Consultancy',
        'Conseil',
      ),
      'internship' => _contractText(context, 'تدريب', 'Internship', 'Stage'),
      _ => type,
    };
    return Card(
      margin: const EdgeInsets.only(top: 12),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 10,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  details['position_title'] as String? ?? '',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                Chip(label: Text(label)),
                Chip(
                  label: Text(
                    contract['status'] == 'signed'
                        ? _contractText(context, 'موقّع', 'Signed', 'Signé')
                        : contract['status'] == 'terminated'
                        ? _contractText(
                            context,
                            'منتهٍ',
                            'Terminated',
                            'Résilié',
                          )
                        : _contractText(context, 'مسودة', 'Draft', 'Brouillon'),
                  ),
                ),
                Chip(
                  label: Text(switch (contract['approval_status']) {
                    'pending' => _contractText(
                      context,
                      'بانتظار الموافقة',
                      'Pending approval',
                      'En attente d’approbation',
                    ),
                    'approved' => _contractText(
                      context,
                      'معتمد',
                      'Approved',
                      'Approuvé',
                    ),
                    'rejected' => _contractText(
                      context,
                      'مرفوض',
                      'Rejected',
                      'Refusé',
                    ),
                    'grandfathered' => _contractText(
                      context,
                      'ساري سابقاً',
                      'Existing signed contract',
                      'Contrat déjà signé',
                    ),
                    _ => _contractText(
                      context,
                      'غير مرسل للموافقة',
                      'Not submitted',
                      'Non soumis',
                    ),
                  }),
                ),
                if (canManage &&
                    contract['status'] != 'terminated' &&
                    (contract['status'] == 'signed' ||
                        {
                          'approved',
                          'grandfathered',
                        }.contains(contract['approval_status'])))
                  PopupMenuButton<String>(
                    tooltip: _contractText(
                      context,
                      'إجراءات العقد',
                      'Contract actions',
                      'Actions du contrat',
                    ),
                    onSelected: onStatus,
                    itemBuilder: (_) => [
                      if (contract['status'] == 'draft' &&
                          {
                            'approved',
                            'grandfathered',
                          }.contains(contract['approval_status']))
                        PopupMenuItem(
                          value: 'signed',
                          child: Text(
                            _contractText(
                              context,
                              'تسجيل التوقيع',
                              'Mark signed',
                              'Marquer signé',
                            ),
                          ),
                        ),
                      if (contract['status'] == 'signed')
                        PopupMenuItem(
                          value: 'terminated',
                          child: Text(
                            _contractText(
                              context,
                              'إنهاء العقد',
                              'Terminate contract',
                              'Résilier le contrat',
                            ),
                          ),
                        ),
                    ],
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              '${_contractText(context, 'يبدأ', 'Starts', 'Début')} ${contract['starts_on']}${end == null ? '' : ' · ${_contractText(context, 'ينتهي', 'Ends', 'Fin')} $end'}${probation == null ? '' : ' · ${_contractText(context, 'نهاية التجربة', 'Probation ends', 'Fin de période d’essai')} $probation'}',
            ),
            if ((contract['renewal_of'] as String? ?? '').isNotEmpty)
              Text(
                '${_contractText(context, 'تجديد للعقد', 'Renewal of contract', 'Renouvellement du contrat')} ${contract['renewal_of']}',
                key: const ValueKey('contract-renewal-link'),
              ),
            if ((details['work_location'] as String? ?? '').isNotEmpty)
              Text(
                '${_contractText(context, 'موقع العمل', 'Work location', 'Lieu de travail')}: ${details['work_location']}',
              ),
            if ((details['salary_amount'] as String? ?? '').isNotEmpty)
              Text(
                '${_contractText(context, 'الراتب', 'Salary', 'Salaire')}: ${details['salary_amount']} ${details['salary_currency']} · ${_contractFrequencyLabel(context, details['pay_frequency'] as String? ?? 'monthly')}',
              ),
            if (details['pay_frequency'] == 'commission')
              Text(
                _contractText(
                  context,
                  'نوع الأجر: عمولة فقط · تُسجّل العمولات لكل فترة رواتب',
                  'Pay type: commission-only · commissions are entered per payroll period',
                  'Type de rémunération : commission uniquement · commissions saisies par période de paie',
                ),
              ),
            if (details['work_hours_per_week'] != null ||
                details['annual_leave_days'] != null)
              Text(
                [
                  if (details['work_hours_per_week'] != null)
                    '${_contractText(context, 'ساعات أسبوعية', 'Hours/week', 'Heures/semaine')}: ${details['work_hours_per_week']}',
                  if (details['annual_leave_days'] != null)
                    '${_contractText(context, 'إجازة سنوية بالأيام', 'Annual leave days', 'Jours de congé annuel')}: ${details['annual_leave_days']}',
                ].join(' · '),
              ),
            if (details['allowances'] is List &&
                (details['allowances'] as List).isNotEmpty)
              Text(
                '${_contractText(context, 'البدلات', 'Allowances', 'Indemnités')}: ${(details['allowances'] as List).map((item) => '${item['name']}: ${item['amount']} ${details['salary_currency']}').join(' · ')}',
              ),
            if ((details['work_schedule'] as String? ?? '').isNotEmpty)
              Text(
                '${_contractText(context, 'جدول العمل', 'Work schedule', 'Horaire')}: ${details['work_schedule']}',
              ),
            if ((details['terms'] as String? ?? '').isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(details['terms'] as String),
              ),
            if (signedDocuments.isNotEmpty) ...[
              const Divider(height: 22),
              Text(
                _contractText(
                  context,
                  'النسخ الموقّعة',
                  'Signed copies',
                  'Copies signées',
                ),
                style: Theme.of(context).textTheme.titleSmall,
              ),
              for (final attachment in signedDocuments)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.picture_as_pdf_outlined),
                  title: Text(attachment['file_name'] as String? ?? ''),
                  subtitle: Text(
                    _contractText(
                      context,
                      'نسخة العقد رقم ${attachment['contract_version']}',
                      'Contract version ${attachment['contract_version']}',
                      'Version du contrat ${attachment['contract_version']}',
                    ),
                  ),
                  trailing: IconButton(
                    tooltip: _contractText(
                      context,
                      'تنزيل النسخة',
                      'Download signed copy',
                      'Télécharger la copie',
                    ),
                    onPressed: () => onDownloadSignedFile(attachment),
                    icon: const Icon(Icons.download_outlined),
                  ),
                ),
            ],
            if (canReadEligibility) ...[
              const Divider(height: 22),
              Text(
                _contractText(
                  context,
                  'أحداث الأهلية منفصلة عن حالة العقد ونسخه.',
                  'Eligibility events are separate from contract status and versions.',
                  'Les événements d’éligibilité sont distincts du statut et des versions.',
                ),
              ),
              TextButton.icon(
                key: const ValueKey('contract-eligibility-history'),
                onPressed: onEligibility,
                icon: const Icon(Icons.fact_check_outlined),
                label: Text(
                  _contractText(
                    context,
                    'سجل الأهلية',
                    'Eligibility history',
                    'Historique d’éligibilité',
                  ),
                ),
              ),
            ],
            const SizedBox(height: 8),
            Wrap(
              spacing: 4,
              runSpacing: 4,
              children: [
                if (canPrint)
                  PopupMenuButton<String>(
                    tooltip: _contractText(
                      context,
                      'طباعة العقد',
                      'Print contract',
                      'Imprimer le contrat',
                    ),
                    onSelected: onPrintContract,
                    itemBuilder: (_) => [
                      PopupMenuItem(
                        value: 'ar',
                        child: Text(
                          _contractText(context, 'العربية', 'Arabic', 'Arabe'),
                        ),
                      ),
                      PopupMenuItem(
                        value: 'en',
                        child: Text(
                          _contractText(
                            context,
                            'الإنجليزية',
                            'English',
                            'Anglais',
                          ),
                        ),
                      ),
                      PopupMenuItem(
                        value: 'fr',
                        child: Text(
                          _contractText(
                            context,
                            'الفرنسية',
                            'French',
                            'Français',
                          ),
                        ),
                      ),
                    ],
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 9,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.print_outlined,
                            color: Theme.of(context).colorScheme.primary,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            _contractText(
                              context,
                              'طباعة العقد',
                              'Print contract',
                              'Imprimer le contrat',
                            ),
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.primary,
                            ),
                          ),
                          const Icon(Icons.arrow_drop_down),
                        ],
                      ),
                    ),
                  ),
                TextButton.icon(
                  onPressed: onHistory,
                  icon: const Icon(Icons.history),
                  label: Text(
                    _contractText(
                      context,
                      'سجل النسخ',
                      'Version history',
                      'Historique des versions',
                    ),
                  ),
                ),
                if (canManage && contract['status'] != 'terminated') ...[
                  if (contract['status'] == 'signed')
                    TextButton.icon(
                      onPressed: onAttachSignedFile,
                      icon: const Icon(Icons.attach_file),
                      label: Text(
                        _contractText(
                          context,
                          'إرفاق نسخة موقّعة',
                          'Attach signed copy',
                          'Joindre une copie signée',
                        ),
                      ),
                    ),
                  if (contract['status'] == 'draft' &&
                      {
                        'draft',
                        'rejected',
                      }.contains(contract['approval_status']))
                    TextButton.icon(
                      onPressed: onSubmitApproval,
                      icon: const Icon(Icons.outgoing_mail),
                      label: Text(
                        _contractText(
                          context,
                          'إرسال للموافقة',
                          'Submit for approval',
                          'Soumettre pour approbation',
                        ),
                      ),
                    ),
                  TextButton.icon(
                    onPressed: () => onRevision('amendment'),
                    icon: const Icon(Icons.edit_note),
                    label: Text(
                      _contractText(context, 'تعديل', 'Amend', 'Modifier'),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: () => onRevision('appendix'),
                    icon: const Icon(Icons.post_add),
                    label: Text(
                      _contractText(
                        context,
                        'إضافة ملحق',
                        'Add appendix',
                        'Ajouter un avenant',
                      ),
                    ),
                  ),
                  if (contract['status'] == 'signed' &&
                      contract['ends_on'] != null)
                    TextButton.icon(
                      onPressed: onRenew,
                      icon: const Icon(Icons.autorenew),
                      label: Text(
                        _contractText(
                          context,
                          'تجديد العقد',
                          'Renew contract',
                          'Renouveler le contrat',
                        ),
                      ),
                    ),
                ],
                if (canApprove && contract['approval_status'] == 'pending') ...[
                  FilledButton.tonalIcon(
                    onPressed: () => onApprovalDecision('approve'),
                    icon: const Icon(Icons.check_circle_outline),
                    label: Text(
                      _contractText(context, 'اعتماد', 'Approve', 'Approuver'),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: () => onApprovalDecision('reject'),
                    icon: const Icon(Icons.cancel_outlined),
                    label: Text(
                      _contractText(context, 'رفض', 'Reject', 'Refuser'),
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class EmployeeContractDialog extends ConsumerStatefulWidget {
  const EmployeeContractDialog({
    super.key,
    required this.company,
    required this.employee,
  });
  final Company company;
  final EmployeeRecord employee;

  @override
  ConsumerState<EmployeeContractDialog> createState() =>
      _EmployeeContractDialogState();
}

class _EmployeeContractDialogState
    extends ConsumerState<EmployeeContractDialog> {
  final _form = GlobalKey<FormState>();
  final _start = TextEditingController();
  final _end = TextEditingController();
  final _probation = TextEditingController();
  final _title = TextEditingController();
  final _location = TextEditingController();
  final _salary = TextEditingController();
  final _hours = TextEditingController();
  final _leaveDays = TextEditingController();
  final _schedule = TextEditingController();
  final _terms = TextEditingController();
  final _clauses = TextEditingController();
  final List<_AllowanceFields> _allowances = [_AllowanceFields()];
  String _type = 'open_ended';
  String _currency = 'LBP';
  String _frequency = 'monthly';
  bool _submitForApproval = false;
  bool _saving = false;
  bool _loadingTemplate = false;
  Map<String, dynamic>? _selectedTemplate;
  String? _error;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _start.text =
        '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
  }

  @override
  void dispose() {
    _start.dispose();
    _end.dispose();
    _probation.dispose();
    _title.dispose();
    _location.dispose();
    _salary.dispose();
    _hours.dispose();
    _leaveDays.dispose();
    _schedule.dispose();
    _terms.dispose();
    _clauses.dispose();
    for (final allowance in _allowances) {
      allowance.dispose();
    }
    super.dispose();
  }

  Future<void> _chooseTemplate() async {
    if (_loadingTemplate) return;
    final token = ref.read(sessionProvider);
    if (token == null) return;
    setState(() => _loadingTemplate = true);
    try {
      final templates = await ref
          .read(hostProvider)
          .employeeContractTemplates(token, widget.company.id);
      if (!mounted) return;
      if (templates.isEmpty) {
        setState(
          () => _error = _contractText(
            context,
            'لا توجد قوالب. أضف قالباً من شاشة إدارة القوالب.',
            'No templates are available. Add one from Manage contract templates.',
            'Aucun modèle. Ajoutez-en un dans la gestion des modèles.',
          ),
        );
        return;
      }
      setState(() => _loadingTemplate = false);
      final template = await showDialog<Map<String, dynamic>>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(
            _contractText(
              context,
              'اختيار قالب عقد',
              'Choose a contract template',
              'Choisir un modèle de contrat',
            ),
          ),
          content: SizedBox(
            width: 520,
            height: 360,
            child: ListView.separated(
              itemCount: templates.length,
              separatorBuilder: (_, _) => const Divider(height: 1),
              itemBuilder: (context, index) {
                final row = templates[index];
                return ListTile(
                  title: Text(row['name'] as String? ?? ''),
                  subtitle: Text(
                    _contractTypeLabel(
                      context,
                      row['contract_type'] as String? ?? '',
                    ),
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).pop(row),
                );
              },
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(_contractText(context, 'إلغاء', 'Cancel', 'Annuler')),
            ),
          ],
        ),
      );
      if (template != null && mounted) _applyTemplate(template);
    } on HostError catch (error) {
      if (mounted) {
        setState(
          () => _error = error.reason == ApiFailure.forbidden
              ? _contractText(
                  context,
                  'لا تتوفر صلاحية قراءة قوالب العقود.',
                  'You cannot read contract templates.',
                  'Vous ne pouvez pas consulter les modèles de contrat.',
                )
              : _contractText(
                  context,
                  'تعذّر تحميل القوالب.',
                  'Could not load templates.',
                  'Impossible de charger les modèles.',
                ),
        );
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = _contractText(
            context,
            'تعذّر تحميل قوالب العقود.',
            'Could not load contract templates.',
            'Impossible de charger les modèles de contrat.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _loadingTemplate = false);
    }
  }

  void _applyTemplate(Map<String, dynamic> template) {
    final details = Map<String, dynamic>.from(
      template['details'] as Map? ?? const {},
    );
    setState(() {
      _selectedTemplate = template;
      _type = template['contract_type'] as String? ?? 'open_ended';
      _title.text = details['position_title'] as String? ?? '';
      _location.text = details['work_location'] as String? ?? '';
      _salary.text = details['salary_amount'] as String? ?? '';
      _currency = details['salary_currency'] as String? ?? 'LBP';
      _frequency = details['pay_frequency'] as String? ?? 'monthly';
      _hours.text = details['work_hours_per_week']?.toString() ?? '';
      _leaveDays.text = details['annual_leave_days']?.toString() ?? '';
      _schedule.text = details['work_schedule'] as String? ?? '';
      _terms.text = details['terms'] as String? ?? '';
      _clauses.text = details['additional_clauses'] as String? ?? '';
      for (final item in _allowances) {
        item.dispose();
      }
      _allowances.clear();
      final allowances = details['allowances'];
      if (allowances is List) {
        for (final raw in allowances) {
          if (raw is Map) {
            _allowances.add(
              _AllowanceFields()
                ..name.text = raw['name'] as String? ?? ''
                ..amount.text = raw['amount'] as String? ?? '',
            );
          }
        }
      }
      if (_allowances.isEmpty) _allowances.add(_AllowanceFields());
      _error = null;
    });
  }

  String? _dateValidator(String? value, {bool required = false}) {
    final raw = value?.trim() ?? '';
    if (raw.isEmpty && !required) return null;
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(raw)) {
      return _contractText(
        context,
        'استخدم YYYY-MM-DD.',
        'Use YYYY-MM-DD.',
        'Utilisez AAAA-MM-JJ.',
      );
    }

    final date = DateTime.tryParse(raw);
    return date == null || date.toIso8601String().substring(0, 10) != raw
        ? _contractText(
            context,
            'تاريخ غير صحيح.',
            'Enter a valid date.',
            'Saisissez une date valide.',
          )
        : null;
  }

  String? _amountValidator(String? value) {
    final raw = value?.trim() ?? '';
    if (_frequency == 'commission' && raw.isEmpty) return null;
    if (!RegExp(r'^\d{1,15}(?:\.\d{1,2})?$').hasMatch(raw)) {
      return _contractText(
        context,
        'أدخل مبلغاً صحيحاً حتى منزلتين عشريتين.',
        'Enter a valid amount with up to two decimal places.',
        'Saisissez un montant valide avec deux décimales au maximum.',
      );
    }
    return null;
  }

  String? _wholeNumberValidator(String? value, int maximum) {
    final raw = value?.trim() ?? '';
    if (raw.isEmpty) return null;
    final parsed = int.tryParse(raw);
    if (parsed == null || parsed < 0 || parsed > maximum) {
      return _contractText(
        context,
        'أدخل رقماً صحيحاً بين 0 و$maximum.',
        'Enter a whole number from 0 to $maximum.',
        'Saisissez un nombre entier de 0 à $maximum.',
      );
    }
    return null;
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    final token = ref.read(sessionProvider);
    if (token == null) return;
    final commissionOnly = _frequency == 'commission';
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref.read(hostProvider).addEmployeeContract(
        token,
        widget.company.id,
        widget.employee,
        newOperationId(),
        {
          'contract_type': _type,
          'starts_on': _start.text.trim(),
          'ends_on': _type == 'fixed_term' ? _end.text.trim() : null,
          'probation_ends_on': _probation.text.trim().isEmpty
              ? null
              : _probation.text.trim(),
          'details': {
            'position_title': _title.text.trim(),
            'work_location': _location.text.trim(),
            'salary_amount': commissionOnly ? null : _salary.text.trim(),
            'salary_currency': commissionOnly ? null : _currency,
            'pay_frequency': _frequency,
            'allowances': [
              for (final item in _allowances)
                if (item.name.text.trim().isNotEmpty ||
                    item.amount.text.trim().isNotEmpty)
                  {
                    'name': item.name.text.trim(),
                    'amount': item.amount.text.trim(),
                  },
            ],
            'work_hours_per_week': int.tryParse(_hours.text.trim()),
            'annual_leave_days': int.tryParse(_leaveDays.text.trim()),
            'work_schedule': _schedule.text.trim(),
            'terms': _terms.text.trim(),
            'additional_clauses': _clauses.text.trim(),
            'signed': false,
            'submit_for_approval': _submitForApproval,
          },
        },
        version: widget.employee.version,
      );
      if (mounted) Navigator.pop(context, true);
    } on HostError catch (error) {
      if (mounted) {
        setState(
          () => _error = error.reason == ApiFailure.conflict
              ? _contractText(
                  context,
                  'تغيّر ملف الموظف. أعد فتح الصفحة قبل الحفظ.',
                  'The employee file changed. Reopen before saving.',
                  'Le dossier a changé. Rouvrez-le avant d’enregistrer.',
                )
              : _contractText(
                  context,
                  'تعذّر الحفظ. تحقق من الصلاحيات والاتصال.',
                  'Could not save. Check access and connection.',
                  'Enregistrement impossible. Vérifiez les accès et la connexion.',
                ),
        );
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = _contractText(
            context,
            'تعذّر حفظ العقد. راجع الحقول والتواريخ.',
            'Could not save the contract. Check fields and dates.',
            'Impossible d’enregistrer le contrat. Vérifiez les champs et les dates.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isArabic = Localizations.localeOf(context).languageCode == 'ar';
    return AlertDialog(
      title: Text(
        _contractText(
          context,
          'عقد جديد · ${widget.employee.employeeNo}',
          'New contract · ${widget.employee.employeeNo}',
          'Nouveau contrat · ${widget.employee.employeeNo}',
        ),
      ),
      content: SizedBox(
        width: 560,
        height: (MediaQuery.sizeOf(context).height * 0.55)
            .clamp(240.0, 480.0)
            .toDouble(),
        child: SingleChildScrollView(
          child: Form(
            key: _form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton.icon(
                    key: const ValueKey('contract-use-template'),
                    onPressed: _loadingTemplate ? null : _chooseTemplate,
                    icon: _loadingTemplate
                        ? const SizedBox.square(
                            dimension: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.library_books_outlined),
                    label: Text(
                      _selectedTemplate == null
                          ? _contractText(
                              context,
                              'استخدام قالب شركة',
                              'Use a company template',
                              'Utiliser un modèle de l’entreprise',
                            )
                          : _contractText(
                              context,
                              'القالب: ${_selectedTemplate!['name']}',
                              'Template: ${_selectedTemplate!['name']}',
                              'Modèle : ${_selectedTemplate!['name']}',
                            ),
                    ),
                  ),
                ),
                DropdownButtonFormField<String>(
                  initialValue: _type,
                  decoration: InputDecoration(
                    labelText: _contractText(
                      context,
                      'نوع العقد',
                      'Contract type',
                      'Type de contrat',
                    ),
                  ),
                  items: [
                    DropdownMenuItem(
                      value: 'open_ended',
                      child: Text(
                        _contractText(
                          context,
                          'غير محدد المدة',
                          'Open-ended',
                          'Indéterminé',
                        ),
                      ),
                    ),
                    DropdownMenuItem(
                      value: 'fixed_term',
                      child: Text(
                        _contractText(
                          context,
                          'محدد المدة',
                          'Fixed-term',
                          'À durée déterminée',
                        ),
                      ),
                    ),
                    DropdownMenuItem(
                      value: 'part_time',
                      child: Text(
                        _contractText(
                          context,
                          'دوام جزئي',
                          'Part-time',
                          'À temps partiel',
                        ),
                      ),
                    ),
                    DropdownMenuItem(
                      value: 'temporary',
                      child: Text(
                        _contractText(
                          context,
                          'مؤقت',
                          'Temporary',
                          'Temporaire',
                        ),
                      ),
                    ),
                    DropdownMenuItem(
                      value: 'consultancy',
                      child: Text(
                        _contractText(
                          context,
                          'استشاري',
                          'Consultancy',
                          'Conseil',
                        ),
                      ),
                    ),
                    DropdownMenuItem(
                      value: 'internship',
                      child: Text(
                        _contractText(context, 'تدريب', 'Internship', 'Stage'),
                      ),
                    ),
                  ],
                  onChanged: (value) {
                    if (value != null) setState(() => _type = value);
                  },
                ),
                const SizedBox(height: 8),
                TextFormField(
                  controller: _title,
                  key: const ValueKey('contract-position-title'),
                  maxLength: 160,
                  decoration: InputDecoration(
                    labelText: _contractText(
                      context,
                      'المسمى الوظيفي',
                      'Position title',
                      'Intitulé du poste',
                    ),
                  ),
                  validator: (value) => value == null || value.trim().isEmpty
                      ? _contractText(
                          context,
                          'هذا الحقل مطلوب.',
                          'This field is required.',
                          'Ce champ est obligatoire.',
                        )
                      : null,
                ),
                TextFormField(
                  controller: _location,
                  key: const ValueKey('contract-work-location'),
                  maxLength: 240,
                  decoration: InputDecoration(
                    labelText: _contractText(
                      context,
                      'موقع العمل',
                      'Work location',
                      'Lieu de travail',
                    ),
                  ),
                ),
                if (_frequency != 'commission')
                  TextFormField(
                    controller: _salary,
                    key: const ValueKey('contract-salary-amount'),
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: InputDecoration(
                      labelText: _contractText(
                        context,
                        'الراتب الأساسي قبل أي اقتطاعات',
                        'Base salary amount',
                        'Salaire de base',
                      ),
                    ),
                    validator: _amountValidator,
                  ),
                if (_frequency == 'commission')
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text(
                      _contractText(
                        context,
                        'عقد عمولة فقط: تُدخل قيمة العمولة لكل فترة رواتب، ولا يوجد راتب أساسي مضمون.',
                        'Commission-only contract: enter actual commission per payroll period; no fixed base salary is guaranteed.',
                        'Contrat à commission uniquement : saisissez la commission réelle de chaque période ; aucun salaire fixe n’est garanti.',
                      ),
                    ),
                  ),
                Row(
                  children: [
                    if (_frequency != 'commission')
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          key: const ValueKey('contract-salary-currency'),
                          initialValue: _currency,
                          decoration: InputDecoration(
                            labelText: _contractText(
                              context,
                              'العملة',
                              'Currency',
                              'Devise',
                            ),
                          ),
                          items: [
                            for (final currency in ['LBP', 'USD', 'EUR'])
                              DropdownMenuItem(
                                value: currency,
                                child: Text(currency),
                              ),
                          ],
                          onChanged: (value) {
                            if (value != null) {
                              setState(() => _currency = value);
                            }
                          },
                        ),
                      ),
                    if (_frequency != 'commission') const SizedBox(width: 12),
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        key: const ValueKey('contract-pay-frequency'),
                        initialValue: _frequency,
                        decoration: InputDecoration(
                          labelText: _contractText(
                            context,
                            'تواتر الدفع',
                            'Pay frequency',
                            'Périodicité',
                          ),
                        ),
                        items: [
                          for (final frequency in [
                            'monthly',
                            'weekly',
                            'daily',
                            'hourly',
                            'commission',
                          ])
                            DropdownMenuItem(
                              value: frequency,
                              child: Text(
                                _contractFrequencyLabel(context, frequency),
                              ),
                            ),
                        ],
                        onChanged: (value) {
                          if (value != null) setState(() => _frequency = value);
                        },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Align(
                  alignment: isArabic
                      ? Alignment.centerRight
                      : Alignment.centerLeft,
                  child: Text(
                    _contractText(
                      context,
                      'البدلات',
                      'Allowances',
                      'Indemnités',
                    ),
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
                for (var index = 0; index < _allowances.length; index++)
                  Row(
                    children: [
                      Expanded(
                        flex: 3,
                        child: TextFormField(
                          key: ValueKey('contract-allowance-name-$index'),
                          controller: _allowances[index].name,
                          maxLength: 80,
                          decoration: InputDecoration(
                            labelText: _contractText(
                              context,
                              'اسم البدل',
                              'Allowance name',
                              'Nom de l’indemnité',
                            ),
                          ),
                          validator: (value) {
                            final name = value?.trim() ?? '';
                            final amount = _allowances[index].amount.text
                                .trim();
                            if (name.isEmpty && amount.isEmpty) return null;
                            if (name.isEmpty) {
                              return _contractText(
                                context,
                                'الاسم مطلوب.',
                                'Name required.',
                                'Nom requis.',
                              );
                            }
                            return null;
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        flex: 2,
                        child: TextFormField(
                          key: ValueKey('contract-allowance-amount-$index'),
                          controller: _allowances[index].amount,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          decoration: InputDecoration(
                            labelText:
                                '\$${_contractText(context, 'المبلغ', 'Amount', 'Montant')} ($_currency)',
                          ),
                          validator: (value) {
                            if ((value?.trim() ?? '').isEmpty &&
                                _allowances[index].name.text.trim().isEmpty) {
                              return null;
                            }
                            return _amountValidator(value);
                          },
                        ),
                      ),
                      IconButton(
                        tooltip: _contractText(
                          context,
                          'حذف البدل',
                          'Remove allowance',
                          'Supprimer l’indemnité',
                        ),
                        onPressed: _allowances.length == 1
                            ? () {
                                _allowances[index].name.clear();
                                _allowances[index].amount.clear();
                              }
                            : () => setState(
                                () => _allowances.removeAt(index).dispose(),
                              ),
                        icon: const Icon(Icons.remove_circle_outline),
                      ),
                    ],
                  ),
                Align(
                  alignment: isArabic
                      ? Alignment.centerRight
                      : Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: _allowances.length >= 20
                        ? null
                        : () => setState(
                            () => _allowances.add(_AllowanceFields()),
                          ),
                    icon: const Icon(Icons.add),
                    label: Text(
                      _contractText(
                        context,
                        'إضافة بدل',
                        'Add allowance',
                        'Ajouter une indemnité',
                      ),
                    ),
                  ),
                ),
                Row(
                  children: [
                    Expanded(
                      child: TextFormField(
                        key: const ValueKey('contract-work-hours'),
                        controller: _hours,
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(
                          labelText: _contractText(
                            context,
                            'ساعات العمل بالأسبوع',
                            'Work hours per week',
                            'Heures de travail par semaine',
                          ),
                        ),
                        validator: (value) => _wholeNumberValidator(value, 168),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextFormField(
                        key: const ValueKey('contract-annual-leave'),
                        controller: _leaveDays,
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(
                          labelText: _contractText(
                            context,
                            'أيام الإجازة السنوية',
                            'Annual leave days',
                            'Jours de congé annuel',
                          ),
                        ),
                        validator: (value) => _wholeNumberValidator(value, 366),
                      ),
                    ),
                  ],
                ),
                TextFormField(
                  key: const ValueKey('contract-work-schedule'),
                  controller: _schedule,
                  maxLength: 400,
                  decoration: InputDecoration(
                    labelText: _contractText(
                      context,
                      'جدول أو نمط ساعات العمل',
                      'Work schedule or hours pattern',
                      'Horaire ou répartition du travail',
                    ),
                  ),
                ),
                TextFormField(
                  controller: _start,
                  key: const ValueKey('contract-start-date'),
                  decoration: InputDecoration(
                    labelText: _contractText(
                      context,
                      'تاريخ البدء · YYYY-MM-DD',
                      'Start date · YYYY-MM-DD',
                      'Date de début · AAAA-MM-JJ',
                    ),
                  ),
                  validator: (value) => _dateValidator(value, required: true),
                ),
                if (_type == 'fixed_term')
                  TextFormField(
                    controller: _end,
                    decoration: InputDecoration(
                      labelText: _contractText(
                        context,
                        'تاريخ الانتهاء · YYYY-MM-DD',
                        'End date · YYYY-MM-DD',
                        'Date de fin · AAAA-MM-JJ',
                      ),
                    ),
                    validator: (value) => _dateValidator(value, required: true),
                  ),
                TextFormField(
                  controller: _probation,
                  key: const ValueKey('contract-probation-end'),
                  decoration: InputDecoration(
                    labelText: _contractText(
                      context,
                      'نهاية التجربة · اختياري',
                      'Probation end · optional',
                      'Fin de période d’essai · facultatif',
                    ),
                  ),
                  validator: _dateValidator,
                ),
                TextFormField(
                  controller: _terms,
                  key: const ValueKey('contract-terms'),
                  maxLines: 4,
                  maxLength: 6000,
                  decoration: InputDecoration(
                    labelText: _contractText(
                      context,
                      'شروط وملاحظات سرية',
                      'Confidential terms and notes',
                      'Conditions et notes confidentielles',
                    ),
                  ),
                ),
                TextFormField(
                  key: const ValueKey('contract-additional-clauses'),
                  controller: _clauses,
                  maxLines: 4,
                  maxLength: 4000,
                  decoration: InputDecoration(
                    labelText: _contractText(
                      context,
                      'بنود إضافية',
                      'Additional clauses',
                      'Clauses complémentaires',
                    ),
                  ),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    _contractText(
                      context,
                      'إرساله للموافقة بعد الحفظ',
                      'Submit for approval after saving',
                      'Soumettre pour approbation après l’enregistrement',
                    ),
                  ),
                  value: _submitForApproval,
                  onChanged: (value) =>
                      setState(() => _submitForApproval = value),
                ),
                if (_error != null)
                  Align(
                    alignment: isArabic
                        ? Alignment.centerRight
                        : Alignment.centerLeft,
                    child: Text(
                      _error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context, false),
          child: Text(_contractText(context, 'إلغاء', 'Cancel', 'Annuler')),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: _saving
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(
                  _contractText(
                    context,
                    'حفظ العقد',
                    'Save contract',
                    'Enregistrer',
                  ),
                ),
        ),
      ],
    );
  }
}

class EmployeeContractRevisionDialog extends ConsumerStatefulWidget {
  const EmployeeContractRevisionDialog({
    super.key,
    required this.company,
    required this.employee,
    required this.contract,
    required this.revisionType,
  });

  final Company company;
  final EmployeeRecord employee;
  final Map<String, dynamic> contract;
  final String revisionType;

  @override
  ConsumerState<EmployeeContractRevisionDialog> createState() =>
      _EmployeeContractRevisionDialogState();
}

class _EmployeeContractRevisionDialogState
    extends ConsumerState<EmployeeContractRevisionDialog> {
  final _form = GlobalKey<FormState>();
  final _effectiveOn = TextEditingController();
  final _summary = TextEditingController();
  final _salary = TextEditingController();
  final _hours = TextEditingController();
  final _leaveDays = TextEditingController();
  final _schedule = TextEditingController();
  final _terms = TextEditingController();
  final _clauses = TextEditingController();
  final List<_AllowanceFields> _allowances = [];
  String _currency = 'LBP';
  String _frequency = 'monthly';
  String? _error;
  bool _saving = false;

  Map<String, dynamic> get _original =>
      Map<String, dynamic>.from(widget.contract['details'] as Map? ?? const {});

  @override
  void initState() {
    super.initState();
    final today = DateTime.now();
    final startsOn = DateTime.tryParse(
      widget.contract['starts_on'] as String? ?? '',
    );
    final effective = startsOn != null && startsOn.isAfter(today)
        ? startsOn
        : today;
    _effectiveOn.text =
        '${effective.year.toString().padLeft(4, '0')}-${effective.month.toString().padLeft(2, '0')}-${effective.day.toString().padLeft(2, '0')}';
    _salary.text = _original['salary_amount'] as String? ?? '';
    final currency = _original['salary_currency'] as String?;
    if (currency != null && {'LBP', 'USD', 'EUR'}.contains(currency)) {
      _currency = currency;
    }
    final frequency = _original['pay_frequency'] as String?;
    if (frequency != null &&
        {
          'monthly',
          'weekly',
          'daily',
          'hourly',
          'commission',
        }.contains(frequency)) {
      _frequency = frequency;
    }
    _hours.text = _original['work_hours_per_week']?.toString() ?? '';
    _leaveDays.text = _original['annual_leave_days']?.toString() ?? '';
    _schedule.text = _original['work_schedule'] as String? ?? '';
    _terms.text = _original['terms'] as String? ?? '';
    _clauses.text = _original['additional_clauses'] as String? ?? '';
    final oldAllowances = _original['allowances'];
    if (oldAllowances is List) {
      for (final allowance in oldAllowances) {
        if (allowance is Map) {
          final fields = _AllowanceFields();
          fields.name.text = allowance['name'] as String? ?? '';
          fields.amount.text = allowance['amount'] as String? ?? '';
          _allowances.add(fields);
        }
      }
    }
    if (_allowances.isEmpty) _allowances.add(_AllowanceFields());
  }

  @override
  void dispose() {
    _effectiveOn.dispose();
    _summary.dispose();
    _salary.dispose();
    _hours.dispose();
    _leaveDays.dispose();
    _schedule.dispose();
    _terms.dispose();
    _clauses.dispose();
    for (final item in _allowances) {
      item.dispose();
    }
    super.dispose();
  }

  String? _dateValidator(String? value) {
    final raw = value?.trim() ?? '';
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(raw)) {
      return _contractText(
        context,
        'أدخل التاريخ بصيغة YYYY-MM-DD.',
        'Use the YYYY-MM-DD date format.',
        'Utilisez le format AAAA-MM-JJ.',
      );
    }
    final parsed = DateTime.tryParse(raw);
    if (parsed == null || parsed.toIso8601String().substring(0, 10) != raw) {
      return _contractText(
        context,
        'تاريخ غير صحيح.',
        'Invalid date.',
        'Date invalide.',
      );
    }
    final startsOn = DateTime.tryParse(
      widget.contract['starts_on'] as String? ?? '',
    );
    if (startsOn != null && parsed.isBefore(startsOn)) {
      return _contractText(
        context,
        'تاريخ النفاذ يسبق بداية العقد.',
        'Effective date is before the contract start.',
        'La date d’effet précède le début du contrat.',
      );
    }
    return null;
  }

  String? _amountValidator(String? value) {
    final raw = value?.trim() ?? '';
    if (_frequency == 'commission' && raw.isEmpty) return null;
    if (!RegExp(r'^\d{1,15}(?:\.\d{1,2})?$').hasMatch(raw)) {
      return _contractText(
        context,
        'أدخل مبلغاً صحيحاً حتى منزلتين عشريتين.',
        'Enter a valid amount with up to two decimal places.',
        'Saisissez un montant valide avec deux décimales au maximum.',
      );
    }
    return null;
  }

  String? _wholeNumberValidator(String? value, int maximum) {
    final raw = value?.trim() ?? '';
    if (raw.isEmpty) return null;
    final parsed = int.tryParse(raw);
    if (parsed == null || parsed < 0 || parsed > maximum) {
      return _contractText(
        context,
        'أدخل رقماً صحيحاً بين 0 و$maximum.',
        'Enter a whole number from 0 to $maximum.',
        'Saisissez un nombre entier de 0 à $maximum.',
      );
    }
    return null;
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    final token = ref.read(sessionProvider);
    if (token == null) return;
    final salary = _salary.text.trim();
    final commissionOnly = _frequency == 'commission';
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref.read(hostProvider).addEmployeeContractRevision(
        token,
        widget.company.id,
        widget.employee,
        widget.contract,
        newOperationId(),
        {
          'revision_type': widget.revisionType,
          'effective_on': _effectiveOn.text.trim(),
          'summary': _summary.text.trim(),
          'details': {
            ..._original,
            'salary_amount': commissionOnly || salary.isEmpty ? null : salary,
            'salary_currency': commissionOnly || salary.isEmpty
                ? null
                : _currency,
            'pay_frequency': commissionOnly
                ? 'commission'
                : salary.isEmpty
                ? null
                : _frequency,
            'allowances': [
              for (final item in _allowances)
                if (item.name.text.trim().isNotEmpty &&
                    item.amount.text.trim().isNotEmpty)
                  {
                    'name': item.name.text.trim(),
                    'amount': item.amount.text.trim(),
                  },
            ],
            'work_hours_per_week': int.tryParse(_hours.text.trim()),
            'annual_leave_days': int.tryParse(_leaveDays.text.trim()),
            'work_schedule': _schedule.text.trim(),
            'terms': _terms.text.trim(),
            'additional_clauses': _clauses.text.trim(),
            'signed': false,
          },
        },
        version: widget.contract['version'] as int,
      );
      if (mounted) Navigator.pop(context, true);
    } on HostError catch (error) {
      if (mounted) {
        setState(
          () => _error = error.reason == ApiFailure.conflict
              ? _contractText(
                  context,
                  'تغيّر العقد منذ فتح النموذج. أعد تحميله وحاول مجدداً.',
                  'The contract changed while this form was open. Reload and try again.',
                  'Le contrat a changé. Rechargez-le et réessayez.',
                )
              : _contractText(
                  context,
                  'تعذّر حفظ التعديل. تحقق من الصلاحية والاتصال.',
                  'Could not save the change. Check access and connection.',
                  'Enregistrement impossible. Vérifiez les accès et la connexion.',
                ),
        );
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = _contractText(
            context,
            'تعذّر حفظ نسخة العقد. راجع الحقول.',
            'Could not save the contract version. Review the fields.',
            'Impossible d’enregistrer la version. Vérifiez les champs.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isArabic = Localizations.localeOf(context).languageCode == 'ar';
    final isAppendix = widget.revisionType == 'appendix';
    return AlertDialog(
      title: Text(
        isAppendix
            ? _contractText(
                context,
                'ملحق عقد',
                'Contract appendix',
                'Avenant au contrat',
              )
            : _contractText(
                context,
                'تعديل العقد',
                'Amend contract',
                'Modifier le contrat',
              ),
      ),
      content: SizedBox(
        width: 620,
        height: (MediaQuery.sizeOf(context).height * 0.64)
            .clamp(280.0, 560.0)
            .toDouble(),
        child: Form(
          key: _form,
          child: ListView(
            children: [
              if (widget.contract['status'] == 'signed')
                Card(
                  color: Theme.of(context).colorScheme.secondaryContainer,
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(
                      _contractText(
                        context,
                        'عند حفظ نسخة جديدة، تعود حالة العقد إلى مسودة حتى يُراجع ويُسجّل توقيعه مجدداً.',
                        'Saving a new version returns a signed contract to draft until it is reviewed and signed again.',
                        'Une nouvelle version remet le contrat signé en brouillon jusqu’à sa révision et sa nouvelle signature.',
                      ),
                    ),
                  ),
                ),
              TextFormField(
                key: const ValueKey('contract-revision-summary'),
                controller: _summary,
                maxLength: 500,
                decoration: InputDecoration(
                  labelText: _contractText(
                    context,
                    'سبب التعديل أو وصف الملحق',
                    'Change reason or appendix description',
                    'Motif ou description de l’avenant',
                  ),
                ),
                validator: (value) => value == null || value.trim().isEmpty
                    ? _contractText(
                        context,
                        'هذا الحقل مطلوب.',
                        'This field is required.',
                        'Ce champ est obligatoire.',
                      )
                    : null,
              ),
              TextFormField(
                key: const ValueKey('contract-revision-effective-date'),
                controller: _effectiveOn,
                decoration: InputDecoration(
                  labelText: _contractText(
                    context,
                    'تاريخ النفاذ · YYYY-MM-DD',
                    'Effective date · YYYY-MM-DD',
                    'Date d’effet · AAAA-MM-JJ',
                  ),
                ),
                validator: _dateValidator,
              ),
              if (_frequency != 'commission')
                TextFormField(
                  key: const ValueKey('contract-revision-salary'),
                  controller: _salary,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: InputDecoration(
                    labelText: _contractText(
                      context,
                      'الراتب الأساسي',
                      'Base salary',
                      'Salaire de base',
                    ),
                  ),
                  validator: _amountValidator,
                ),
              if (_frequency == 'commission')
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    _contractText(
                      context,
                      'عقد عمولة فقط: تُدخل قيمة العمولة لكل فترة رواتب، ولا يوجد راتب أساسي مضمون.',
                      'Commission-only contract: enter actual commission per payroll period; no fixed base salary is guaranteed.',
                      'Contrat à commission uniquement : saisissez la commission réelle de chaque période ; aucun salaire fixe n’est garanti.',
                    ),
                  ),
                ),
              Row(
                children: [
                  if (_frequency != 'commission')
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        key: const ValueKey('contract-revision-currency'),
                        initialValue: _currency,
                        decoration: InputDecoration(
                          labelText: _contractText(
                            context,
                            'العملة',
                            'Currency',
                            'Devise',
                          ),
                        ),
                        items: [
                          for (final currency in ['LBP', 'USD', 'EUR'])
                            DropdownMenuItem(
                              value: currency,
                              child: Text(currency),
                            ),
                        ],
                        onChanged: (value) {
                          if (value != null) setState(() => _currency = value);
                        },
                      ),
                    ),
                  if (_frequency != 'commission') const SizedBox(width: 12),
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      key: const ValueKey('contract-revision-frequency'),
                      initialValue: _frequency,
                      decoration: InputDecoration(
                        labelText: _contractText(
                          context,
                          'تواتر الدفع',
                          'Pay frequency',
                          'Périodicité',
                        ),
                      ),
                      items: [
                        for (final frequency in [
                          'monthly',
                          'weekly',
                          'daily',
                          'hourly',
                          'commission',
                        ])
                          DropdownMenuItem(
                            value: frequency,
                            child: Text(
                              _contractFrequencyLabel(context, frequency),
                            ),
                          ),
                      ],
                      onChanged: (value) {
                        if (value != null) setState(() => _frequency = value);
                      },
                    ),
                  ),
                ],
              ),
              Row(
                children: [
                  Expanded(
                    child: TextFormField(
                      key: const ValueKey('contract-revision-hours'),
                      controller: _hours,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: _contractText(
                          context,
                          'ساعات العمل بالأسبوع',
                          'Work hours per week',
                          'Heures par semaine',
                        ),
                      ),
                      validator: (value) => _wholeNumberValidator(value, 168),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextFormField(
                      key: const ValueKey('contract-revision-leave'),
                      controller: _leaveDays,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: _contractText(
                          context,
                          'أيام الإجازة السنوية',
                          'Annual leave days',
                          'Jours de congé annuel',
                        ),
                      ),
                      validator: (value) => _wholeNumberValidator(value, 366),
                    ),
                  ),
                ],
              ),
              for (var index = 0; index < _allowances.length; index++)
                Row(
                  children: [
                    Expanded(
                      flex: 3,
                      child: TextFormField(
                        key: ValueKey(
                          'contract-revision-allowance-name-$index',
                        ),
                        controller: _allowances[index].name,
                        maxLength: 80,
                        decoration: InputDecoration(
                          labelText: _contractText(
                            context,
                            'اسم البدل',
                            'Allowance name',
                            'Nom de l’indemnité',
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      flex: 2,
                      child: TextFormField(
                        key: ValueKey(
                          'contract-revision-allowance-amount-$index',
                        ),
                        controller: _allowances[index].amount,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: InputDecoration(
                          labelText: _contractText(
                            context,
                            'المبلغ',
                            'Amount',
                            'Montant',
                          ),
                        ),
                        validator: (value) {
                          if ((value?.trim() ?? '').isEmpty &&
                              _allowances[index].name.text.trim().isEmpty) {
                            return null;
                          }
                          if (!RegExp(
                            r'^\d{1,15}(?:\.\d{1,2})?$',
                          ).hasMatch(value?.trim() ?? '')) {
                            return _contractText(
                              context,
                              'مبلغ غير صحيح.',
                              'Invalid amount.',
                              'Montant invalide.',
                            );
                          }
                          return null;
                        },
                      ),
                    ),
                    IconButton(
                      tooltip: _contractText(
                        context,
                        'حذف البدل',
                        'Remove allowance',
                        'Supprimer l’indemnité',
                      ),
                      onPressed: _allowances.length == 1
                          ? () {
                              _allowances[index].name.clear();
                              _allowances[index].amount.clear();
                            }
                          : () => setState(
                              () => _allowances.removeAt(index).dispose(),
                            ),
                      icon: const Icon(Icons.remove_circle_outline),
                    ),
                  ],
                ),
              Align(
                alignment: isArabic
                    ? Alignment.centerRight
                    : Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: _allowances.length >= 20
                      ? null
                      : () =>
                            setState(() => _allowances.add(_AllowanceFields())),
                  icon: const Icon(Icons.add),
                  label: Text(
                    _contractText(
                      context,
                      'إضافة بدل',
                      'Add allowance',
                      'Ajouter une indemnité',
                    ),
                  ),
                ),
              ),
              TextFormField(
                key: const ValueKey('contract-revision-schedule'),
                controller: _schedule,
                maxLength: 400,
                decoration: InputDecoration(
                  labelText: _contractText(
                    context,
                    'جدول العمل',
                    'Work schedule',
                    'Horaire',
                  ),
                ),
              ),
              TextFormField(
                key: const ValueKey('contract-revision-terms'),
                controller: _terms,
                maxLines: 4,
                maxLength: 6000,
                decoration: InputDecoration(
                  labelText: _contractText(
                    context,
                    'شروط العمل',
                    'Work terms',
                    'Conditions de travail',
                  ),
                ),
              ),
              TextFormField(
                key: const ValueKey('contract-revision-clauses'),
                controller: _clauses,
                maxLines: 4,
                maxLength: 4000,
                decoration: InputDecoration(
                  labelText: _contractText(
                    context,
                    'بنود إضافية / نص الملحق',
                    'Additional clauses / appendix text',
                    'Clauses / texte de l’avenant',
                  ),
                ),
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    _error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context, false),
          child: Text(_contractText(context, 'إلغاء', 'Cancel', 'Annuler')),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: _saving
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(
                  _contractText(
                    context,
                    'حفظ النسخة',
                    'Save version',
                    'Enregistrer la version',
                  ),
                ),
        ),
      ],
    );
  }
}

class EmployeeContractRenewalDialog extends ConsumerStatefulWidget {
  const EmployeeContractRenewalDialog({
    super.key,
    required this.company,
    required this.employee,
    required this.sourceContract,
  });

  final Company company;
  final EmployeeRecord employee;
  final Map<String, dynamic> sourceContract;

  @override
  ConsumerState<EmployeeContractRenewalDialog> createState() =>
      _EmployeeContractRenewalDialogState();
}

class _EmployeeContractRenewalDialogState
    extends ConsumerState<EmployeeContractRenewalDialog> {
  final _form = GlobalKey<FormState>();
  final _starts = TextEditingController();
  final _ends = TextEditingController();
  final _probation = TextEditingController();
  final _salary = TextEditingController();
  final _terms = TextEditingController();
  String _currency = 'LBP';
  String _frequency = 'monthly';
  String? _error;
  bool _saving = false;

  Map<String, dynamic> get _details => Map<String, dynamic>.from(
    widget.sourceContract['details'] as Map? ?? const {},
  );

  @override
  void initState() {
    super.initState();
    final sourceEnd = DateTime.parse(
      widget.sourceContract['ends_on'] as String,
    );
    final nextDay = sourceEnd.add(const Duration(days: 1));
    _starts.text =
        '${nextDay.year.toString().padLeft(4, '0')}-${nextDay.month.toString().padLeft(2, '0')}-${nextDay.day.toString().padLeft(2, '0')}';
    _salary.text = _details['salary_amount'] as String? ?? '';
    _currency = _details['salary_currency'] as String? ?? 'LBP';
    _frequency = _details['pay_frequency'] as String? ?? 'monthly';
    _terms.text = _details['terms'] as String? ?? '';
  }

  @override
  void dispose() {
    _starts.dispose();
    _ends.dispose();
    _probation.dispose();
    _salary.dispose();
    _terms.dispose();
    super.dispose();
  }

  String? _validDate(String? value, {bool required = false}) {
    final raw = value?.trim() ?? '';
    if (raw.isEmpty && !required) return null;
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(raw)) {
      return _contractText(
        context,
        'استخدم YYYY-MM-DD.',
        'Use YYYY-MM-DD.',
        'Utilisez AAAA-MM-JJ.',
      );
    }
    final parsed = DateTime.tryParse(raw);
    if (parsed == null || parsed.toIso8601String().substring(0, 10) != raw) {
      return _contractText(
        context,
        'تاريخ غير صحيح.',
        'Invalid date.',
        'Date invalide.',
      );
    }
    final start = DateTime.tryParse(_starts.text.trim());
    if (value == _ends.text && start != null && parsed.isBefore(start)) {
      return _contractText(
        context,
        'تاريخ الانتهاء يسبق بداية التجديد.',
        'End date is before the renewal start.',
        'La fin précède le début du renouvellement.',
      );
    }
    if (value == _probation.text && start != null && parsed.isBefore(start)) {
      return _contractText(
        context,
        'نهاية التجربة تسبق بداية التجديد.',
        'Probation end is before the renewal start.',
        'La période d’essai finit avant le début du renouvellement.',
      );
    }
    return null;
  }

  String? _salaryValidator(String? value) {
    final raw = value?.trim() ?? '';
    if (_frequency == 'commission' && raw.isEmpty) return null;
    if (!RegExp(r'^\d{1,15}(?:\.\d{1,2})?$').hasMatch(raw)) {
      return _contractText(
        context,
        'أدخل مبلغاً صحيحاً حتى منزلتين عشريتين.',
        'Enter a valid amount with up to two decimal places.',
        'Saisissez un montant valide avec deux décimales au maximum.',
      );
    }
    return null;
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    final token = ref.read(sessionProvider);
    if (token == null) return;
    final commissionOnly = _frequency == 'commission';
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref.read(hostProvider).renewEmployeeContract(
        token,
        widget.company.id,
        widget.employee,
        widget.sourceContract,
        newOperationId(),
        {
          'starts_on': _starts.text.trim(),
          'ends_on': _ends.text.trim(),
          'probation_ends_on': _probation.text.trim().isEmpty
              ? null
              : _probation.text.trim(),
          'details': {
            ..._details,
            'salary_amount': commissionOnly ? null : _salary.text.trim(),
            'salary_currency': commissionOnly ? null : _currency,
            'pay_frequency': _frequency,
            'terms': _terms.text.trim(),
            'signed': false,
          },
        },
        employeeVersion: widget.employee.version,
      );
      if (mounted) Navigator.pop(context, true);
    } on HostError catch (error) {
      if (mounted) {
        setState(
          () => _error = error.reason == ApiFailure.conflict
              ? _contractText(
                  context,
                  'تغيّر العقد أو ملف الموظف. أعد تحميل الصفحة.',
                  'The contract or employee file changed. Reload the page.',
                  'Le contrat ou le dossier a changé. Rechargez la page.',
                )
              : _contractText(
                  context,
                  'تعذّر حفظ التجديد. تحقق من الصلاحية والاتصال.',
                  'Could not save the renewal. Check access and connection.',
                  'Impossible d’enregistrer le renouvellement. Vérifiez les accès.',
                ),
        );
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = _contractText(
            context,
            'تعذّر حفظ التجديد. راجع التواريخ والحقول.',
            'Could not save the renewal. Review the dates and fields.',
            'Impossible d’enregistrer le renouvellement. Vérifiez les dates et champs.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(
        _contractText(
          context,
          'تجديد عقد الموظف',
          'Renew employee contract',
          'Renouveler le contrat',
        ),
      ),
      content: SizedBox(
        width: 560,
        height: (MediaQuery.sizeOf(context).height * 0.56)
            .clamp(250.0, 500.0)
            .toDouble(),
        child: Form(
          key: _form,
          child: ListView(
            children: [
              Text(
                _contractText(
                  context,
                  'سيُنشأ عقد محدد المدة جديد مرتبط بالعقد الحالي. يبقى العقد الأصلي محفوظاً ولا يُنهى تلقائياً.',
                  'A new fixed-term contract will be linked to this contract. The source contract remains unchanged.',
                  'Un nouveau contrat à durée déterminée sera lié à celui-ci. Le contrat source reste inchangé.',
                ),
              ),
              TextFormField(
                key: const ValueKey('contract-renewal-start'),
                controller: _starts,
                decoration: InputDecoration(
                  labelText: _contractText(
                    context,
                    'بداية التجديد · YYYY-MM-DD',
                    'Renewal start · YYYY-MM-DD',
                    'Début · AAAA-MM-JJ',
                  ),
                ),
                validator: (value) {
                  final error = _validDate(value, required: true);
                  if (error != null) return error;
                  final start = DateTime.parse(value!.trim());
                  final sourceEnd = DateTime.parse(
                    widget.sourceContract['ends_on'] as String,
                  );
                  if (!start.isAfter(sourceEnd)) {
                    return _contractText(
                      context,
                      'يجب أن يبدأ التجديد بعد تاريخ انتهاء العقد الحالي.',
                      'The renewal must start after the source contract end date.',
                      'Le renouvellement doit commencer après la fin du contrat source.',
                    );
                  }
                  return null;
                },
              ),
              TextFormField(
                key: const ValueKey('contract-renewal-end'),
                controller: _ends,
                decoration: InputDecoration(
                  labelText: _contractText(
                    context,
                    'نهاية العقد الجديد · YYYY-MM-DD',
                    'New contract end · YYYY-MM-DD',
                    'Fin du nouveau contrat · AAAA-MM-JJ',
                  ),
                ),
                validator: (value) => _validDate(value, required: true),
              ),
              TextFormField(
                key: const ValueKey('contract-renewal-probation'),
                controller: _probation,
                decoration: InputDecoration(
                  labelText: _contractText(
                    context,
                    'نهاية التجربة · اختياري',
                    'Probation end · optional',
                    'Fin de période d’essai · facultatif',
                  ),
                ),
                validator: _validDate,
              ),
              if (_frequency != 'commission')
                TextFormField(
                  key: const ValueKey('contract-renewal-salary'),
                  controller: _salary,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: InputDecoration(
                    labelText: _contractText(
                      context,
                      'الراتب الأساسي',
                      'Base salary',
                      'Salaire de base',
                    ),
                  ),
                  validator: _salaryValidator,
                ),
              if (_frequency == 'commission')
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    _contractText(
                      context,
                      'عقد عمولة فقط: تُدخل قيمة العمولة لكل فترة رواتب، ولا يوجد راتب أساسي مضمون.',
                      'Commission-only contract: enter actual commission per payroll period; no fixed base salary is guaranteed.',
                      'Contrat à commission uniquement : saisissez la commission réelle de chaque période ; aucun salaire fixe n’est garanti.',
                    ),
                  ),
                ),
              Row(
                children: [
                  if (_frequency != 'commission')
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        initialValue: _currency,
                        decoration: InputDecoration(
                          labelText: _contractText(
                            context,
                            'العملة',
                            'Currency',
                            'Devise',
                          ),
                        ),
                        items: [
                          for (final currency in ['LBP', 'USD', 'EUR'])
                            DropdownMenuItem(
                              value: currency,
                              child: Text(currency),
                            ),
                        ],
                        onChanged: (value) {
                          if (value != null) setState(() => _currency = value);
                        },
                      ),
                    ),
                  if (_frequency != 'commission') const SizedBox(width: 12),
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      initialValue: _frequency,
                      decoration: InputDecoration(
                        labelText: _contractText(
                          context,
                          'تواتر الدفع',
                          'Pay frequency',
                          'Périodicité',
                        ),
                      ),
                      items: [
                        for (final frequency in [
                          'monthly',
                          'weekly',
                          'daily',
                          'hourly',
                          if ((_details['allowances'] as List? ?? const [])
                                  .isEmpty ||
                              _details['pay_frequency'] == 'commission')
                            'commission',
                        ])
                          DropdownMenuItem(
                            value: frequency,
                            child: Text(
                              _contractFrequencyLabel(context, frequency),
                            ),
                          ),
                      ],
                      onChanged: (value) {
                        if (value != null) setState(() => _frequency = value);
                      },
                    ),
                  ),
                ],
              ),
              TextFormField(
                key: const ValueKey('contract-renewal-terms'),
                controller: _terms,
                maxLines: 4,
                maxLength: 6000,
                decoration: InputDecoration(
                  labelText: _contractText(
                    context,
                    'شروط العمل',
                    'Work terms',
                    'Conditions de travail',
                  ),
                ),
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    _error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context, false),
          child: Text(_contractText(context, 'إلغاء', 'Cancel', 'Annuler')),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: _saving
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(
                  _contractText(
                    context,
                    'حفظ التجديد',
                    'Save renewal',
                    'Enregistrer le renouvellement',
                  ),
                ),
        ),
      ],
    );
  }
}
