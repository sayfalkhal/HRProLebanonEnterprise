import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/providers.dart';
import '../data/branch_record.dart';
import '../data/host_client.dart';
import '../data/windows_file_dialog.dart';
import '../l10n/generated/app_localizations.dart';

String _documentText(BuildContext context, String ar, String en, String fr) =>
    switch (Localizations.localeOf(context).languageCode) {
      'ar' => ar,
      'fr' => fr,
      _ => en,
    };

enum _DocumentOperation { list, upload, download, archive }

String _documentOperationFailure(
  BuildContext context,
  _DocumentOperation operation,
  HostError error,
) {
  final strings = AppLocalizations.of(context)!;
  if (operation == _DocumentOperation.upload &&
      error.code == 'invalid_document') {
    return strings.employeeDocumentInvalidUpload;
  }
  return switch (error.reason) {
    ApiFailure.invalidCredentials || ApiFailure.unauthorized =>
      strings.sessionExpired,
    ApiFailure.forbidden => operation == _DocumentOperation.archive
        ? strings.employeeDocumentArchiveDenied
        : strings.accessDenied,
    ApiFailure.rateLimited => strings.rateLimited,
    ApiFailure.conflict => switch (operation) {
      _DocumentOperation.upload => strings.employeeDocumentUploadConflict,
      _DocumentOperation.archive => strings.employeeDocumentArchiveConflict,
      _ => strings.employeeDocumentConflict,
    },
    ApiFailure.unavailable => switch (operation) {
      _DocumentOperation.list => strings.employeeDocumentListFailed,
      _DocumentOperation.upload => strings.employeeDocumentUploadFailed,
      _DocumentOperation.download => strings.employeeDocumentDownloadFailed,
      _DocumentOperation.archive => strings.employeeDocumentArchiveFailed,
    },
  };
}

String _documentUnexpectedFailure(
  BuildContext context,
  _DocumentOperation operation,
) {
  final strings = AppLocalizations.of(context)!;
  return switch (operation) {
    _DocumentOperation.list => strings.employeeDocumentListFailed,
    _DocumentOperation.upload => strings.employeeDocumentUploadFailed,
    _DocumentOperation.download => strings.employeeDocumentDownloadFailed,
    _DocumentOperation.archive => strings.employeeDocumentArchiveFailed,
  };
}

bool _isValidDocumentFile(PickedEmployeeDocument file) {
  if (file.bytes.isEmpty || file.bytes.length > 10 * 1024 * 1024) {
    return false;
  }
  final extension = file.name.split('.').last.toLowerCase();
  return switch (file.contentType) {
    'application/pdf' =>
      extension == 'pdf' &&
          file.bytes.length >= 5 &&
          file.bytes[0] == 0x25 &&
          file.bytes[1] == 0x50 &&
          file.bytes[2] == 0x44 &&
          file.bytes[3] == 0x46 &&
          file.bytes[4] == 0x2d,
    'image/jpeg' =>
      (extension == 'jpg' || extension == 'jpeg') &&
          file.bytes.length >= 3 &&
          file.bytes[0] == 0xff &&
          file.bytes[1] == 0xd8 &&
          file.bytes[2] == 0xff,
    'image/png' =>
      extension == 'png' &&
          file.bytes.length >= 8 &&
          file.bytes[0] == 0x89 &&
          file.bytes[1] == 0x50 &&
          file.bytes[2] == 0x4e &&
          file.bytes[3] == 0x47 &&
          file.bytes[4] == 0x0d &&
          file.bytes[5] == 0x0a &&
          file.bytes[6] == 0x1a &&
          file.bytes[7] == 0x0a,
    _ => false,
  };
}

class EmployeeDocumentsPage extends ConsumerStatefulWidget {
  const EmployeeDocumentsPage({required this.company, super.key});
  final Company company;

  @override
  ConsumerState<EmployeeDocumentsPage> createState() =>
      _EmployeeDocumentsPageState();
}

class _EmployeeDocumentsPageState extends ConsumerState<EmployeeDocumentsPage> {
  List<EmployeeRecord> _employees = [];
  EmployeeRecord? _selected;
  List<Map<String, dynamic>> _documents = [];
  bool _loadingEmployees = true;
  bool _loadingDocuments = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadEmployees();
  }

  Future<void> _loadEmployees() async {
    final token = ref.read(sessionProvider);
    if (token == null) {
      if (!mounted) return;
      setState(() {
        _employees = [];
        _selected = null;
        _documents = [];
        _loadingEmployees = false;
        _loadingDocuments = false;
        _error = null;
      });
      return;
    }
    final previousId = _selected?.id;
    setState(() {
      _loadingEmployees = true;
      _error = null;
    });
    try {
      final directory = await ref
          .read(hostProvider)
          .employees(token, widget.company.id);
      if (!mounted) return;
      final employee = directory.items.cast<EmployeeRecord?>().firstWhere(
        (item) => item?.id == previousId,
        orElse: () => directory.items.isEmpty ? null : directory.items.first,
      );
      setState(() {
        _employees = directory.items;
        _selected = employee;
        _loadingEmployees = false;
      });
      if (employee != null && employee.canReadSensitive) {
        await _loadDocuments(employee);
      } else {
        setState(() {
          _documents = [];
          _loadingDocuments = false;
        });
      }
    } on HostError catch (error) {
      if (mounted) {
        setState(() {
          _error = _documentOperationFailure(
            context,
            _DocumentOperation.list,
            error,
          );
          _loadingEmployees = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = _documentUnexpectedFailure(
            context,
            _DocumentOperation.list,
          );
          _loadingEmployees = false;
        });
      }
    }
  }

  Future<void> _loadDocuments(EmployeeRecord employee) async {
    final token = ref.read(sessionProvider);
    if (mounted && _selected?.id == employee.id) {
      setState(() {
        _documents = [];
        _loadingDocuments = true;
        _error = null;
      });
    }
    if (token == null || !employee.canReadSensitive) {
      if (mounted && _selected?.id == employee.id) {
        setState(() => _loadingDocuments = false);
      }
      return;
    }
    try {
      final records = await ref
          .read(hostProvider)
          .employeeDocuments(token, widget.company.id, employee);
      if (mounted && _selected?.id == employee.id) {
        setState(() => _documents = records);
      }
    } on HostError catch (error) {
      if (mounted && _selected?.id == employee.id) {
        setState(() {
          _error = _documentOperationFailure(
            context,
            _DocumentOperation.list,
            error,
          );
        });
      }
    } catch (_) {
      if (mounted && _selected?.id == employee.id) {
        setState(() {
          _error = _documentUnexpectedFailure(
            context,
            _DocumentOperation.list,
          );
        });
      }
    } finally {
      if (mounted && _selected?.id == employee.id) {
        setState(() => _loadingDocuments = false);
      }
    }
  }

  Future<void> _upload() async {
    final employee = _selected;
    if (employee == null ||
        !employee.canManage ||
        !employee.canReadSensitive) {
      return;
    }
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) =>
          EmployeeDocumentDialog(company: widget.company, employee: employee),
    );
    if (saved == true && mounted) await _loadEmployees();
  }

  Future<void> _download(Map<String, dynamic> document) async {
    final token = ref.read(sessionProvider);
    final employee = _selected;
    if (token == null || employee == null || !employee.canReadSensitive) return;
    late final String fileName;
    late final List<int> bytes;
    try {
      final payload = await ref
          .read(hostProvider)
          .downloadEmployeeDocument(
            token,
            widget.company.id,
            employee,
            document['id'] as String,
          );
      fileName = payload['file_name'] as String;
      bytes = base64Decode(payload['content_base64'] as String);
    } on HostError catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _documentOperationFailure(
                context,
                _DocumentOperation.download,
                error,
              ),
            ),
          ),
        );
      }
      return;
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _documentUnexpectedFailure(context, _DocumentOperation.download),
            ),
          ),
        );
      }
      return;
    }
    try {
      await ref
          .read(employeeDocumentFilesProvider)
          .save(fileName, bytes);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              AppLocalizations.of(context)!.employeeDocumentSaveFailed,
            ),
          ),
        );
      }
    }
  }

  Future<void> _archive(Map<String, dynamic> document) async {
    final employee = _selected;
    final token = ref.read(sessionProvider);
    if (employee == null ||
        token == null ||
        !employee.canManage ||
        !employee.canReadSensitive) {
      return;
    }
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          _documentText(
            context,
            'أرشفة الوثيقة',
            'Archive document',
            'Archiver le document',
          ),
        ),
        content: Text(
          _documentText(
            context,
            'ستُخفى من القائمة وتبقى مشفّرة في سجل النظام؛ لن تُحذف نهائياً.',
            'It will leave the active list and remain encrypted in the system history; it will not be permanently deleted.',
            'Elle sera retirée de la liste active et restera chiffrée dans l’historique; elle ne sera pas supprimée définitivement.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(_documentText(context, 'إلغاء', 'Cancel', 'Annuler')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(_documentText(context, 'أرشفة', 'Archive', 'Archiver')),
          ),
        ],
      ),
    );
    if (accepted != true) return;
    try {
      await ref
          .read(hostProvider)
          .archiveEmployeeDocument(
            token,
            widget.company.id,
            employee,
            document,
            newOperationId(),
          );
      if (mounted) await _loadEmployees();
    } on HostError catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _documentOperationFailure(
                context,
                _DocumentOperation.archive,
                error,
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
              _documentUnexpectedFailure(context, _DocumentOperation.archive),
            ),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final employee = _selected;
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          _documentText(
            context,
            'وثائق الموظفين',
            'Employee documents',
            'Documents du personnel',
          ),
        ),
        actions: [
          IconButton(
            tooltip: _documentText(context, 'تحديث', 'Refresh', 'Actualiser'),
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
                _documentText(
                  context,
                  'الوثائق محفوظة مشفّرة. الأرشفة تخفيها ولا تحذفها.',
                  'Documents are encrypted. Archiving hides them without deleting them.',
                  'Les documents sont chiffrés. L’archivage les masque sans les supprimer.',
                ),
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 16),
              if (_employees.isNotEmpty)
                Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<EmployeeRecord>(
                        initialValue: employee,
                        decoration: InputDecoration(
                          labelText: _documentText(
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
                                item.employeeNo,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                        onChanged: (value) {
                          if (value != null) {
                            setState(() {
                              _selected = value;
                              _documents = [];
                              _error = null;
                              _loadingDocuments = true;
                            });
                            _loadDocuments(value);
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
                          : _upload,
                      icon: const Icon(Icons.upload_file_outlined),
                      label: Text(
                        _documentText(
                          context,
                          'إضافة وثيقة',
                          'Add document',
                          'Ajouter un document',
                        ),
                      ),
                    ),
                  ],
                )
              else if (!_loadingEmployees)
                Text(
                  _documentText(
                    context,
                    'لا يوجد موظفون متاحون.',
                    'No employees are available.',
                    'Aucun employé disponible.',
                  ),
                ),
              if (employee != null &&
                  !employee.canReadSensitive &&
                  !_loadingEmployees)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    _documentText(
                      context,
                      'تحتاج إلى صلاحية قراءة البيانات الحساسة لعرض الوثائق.',
                      'Sensitive-data permission is required to view documents.',
                      'L’accès aux données sensibles est requis pour consulter les documents.',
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
              if (_loadingEmployees || _loadingDocuments)
                const Padding(
                  padding: EdgeInsets.all(32),
                  child: Center(child: CircularProgressIndicator()),
                ),
              if (!_loadingEmployees &&
                  !_loadingDocuments &&
                  _error == null &&
                  _documents.isEmpty &&
                  employee != null &&
                  employee.canReadSensitive)
                Padding(
                  padding: const EdgeInsets.only(top: 16),
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Text(
                        _documentText(
                          context,
                          'لا توجد وثائق نشطة لهذا الموظف.',
                          'There are no active documents for this employee.',
                          'Aucun document actif pour cet employé.',
                        ),
                      ),
                    ),
                  ),
                ),
              for (final document in _documents)
                _EmployeeDocumentCard(
                  document: document,
                  canManage: employee?.canManage == true &&
                      employee?.canReadSensitive == true,
                  onDownload: () => _download(document),
                  onArchive: () => _archive(document),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _EmployeeDocumentCard extends StatelessWidget {
  const _EmployeeDocumentCard({
    required this.document,
    required this.canManage,
    required this.onDownload,
    required this.onArchive,
  });

  final Map<String, dynamic> document;
  final bool canManage;
  final VoidCallback onDownload;
  final VoidCallback onArchive;

  @override
  Widget build(BuildContext context) {
    final metadata = Map<String, dynamic>.from(document['metadata'] as Map);
    final expiry = document['expires_on'] as String?;
    final category = switch (metadata['document_type']) {
      'national_id' => _documentText(
        context,
        'هوية',
        'National ID',
        'Carte d’identité',
      ),
      'passport' => _documentText(context, 'جواز سفر', 'Passport', 'Passeport'),
      'contract' => _documentText(context, 'عقد', 'Contract', 'Contrat'),
      'certification' => _documentText(
        context,
        'شهادة',
        'Certificate',
        'Certificat',
      ),
      'medical' => _documentText(context, 'طبي', 'Medical', 'Médical'),
      _ => _documentText(context, 'أخرى', 'Other', 'Autre'),
    };
    final bytes = metadata['file_size'] as int? ?? 0;
    final size = bytes >= 1024 * 1024
        ? '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB'
        : '${(bytes / 1024).ceil()} KB';
    return Card(
      margin: const EdgeInsets.only(top: 12),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Row(
          children: [
            const Icon(Icons.description_outlined),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    metadata['file_name'] as String? ?? '',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      Chip(label: Text(category)),
                      Chip(label: Text(size)),
                      if (expiry != null)
                        Chip(
                          avatar: Icon(
                            Icons.event_outlined,
                            size: 18,
                            color: _isExpired(expiry)
                                ? Theme.of(context).colorScheme.error
                                : null,
                          ),
                          label: Text(
                            '${_documentText(context, 'انتهاء', 'Expires', 'Expire')} $expiry',
                          ),
                          backgroundColor: _isExpired(expiry)
                              ? Theme.of(context).colorScheme.errorContainer
                              : null,
                        ),
                    ],
                  ),
                  if ((metadata['note'] as String? ?? '').isNotEmpty)
                    Text(metadata['note'] as String),
                ],
              ),
            ),
            IconButton(
              tooltip: _documentText(
                context,
                'تنزيل',
                'Download',
                'Télécharger',
              ),
              onPressed: onDownload,
              icon: const Icon(Icons.download_outlined),
            ),
            if (canManage)
              IconButton(
                tooltip: _documentText(context, 'أرشفة', 'Archive', 'Archiver'),
                onPressed: onArchive,
                icon: const Icon(Icons.archive_outlined),
              ),
          ],
        ),
      ),
    );
  }

  bool _isExpired(String value) {
    final date = DateTime.tryParse(value);
    if (date == null) return false;
    final now = DateTime.now();
    return date.isBefore(DateTime(now.year, now.month, now.day));
  }
}

class EmployeeDocumentDialog extends ConsumerStatefulWidget {
  const EmployeeDocumentDialog({
    super.key,
    required this.company,
    required this.employee,
    this.signedContract,
  });

  final Company company;
  final EmployeeRecord employee;
  final Map<String, dynamic>? signedContract;

  @override
  ConsumerState<EmployeeDocumentDialog> createState() =>
      _EmployeeDocumentDialogState();
}

class _EmployeeDocumentDialogState
    extends ConsumerState<EmployeeDocumentDialog> {
  final _form = GlobalKey<FormState>();
  final _expiry = TextEditingController();
  final _note = TextEditingController();
  PickedEmployeeDocument? _file;
  late String _category;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _category = widget.signedContract == null ? 'national_id' : 'contract';
  }

  @override
  void dispose() {
    _expiry.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    try {
      final file = await ref.read(employeeDocumentFilesProvider).pick();
      if (mounted && file != null) {
        setState(() {
          _file = file;
          _error = null;
        });
      }
    } on FormatException {
      if (mounted) {
        setState(
          () => _error = AppLocalizations.of(
            context,
          )!.employeeDocumentInvalidUpload,
        );
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = AppLocalizations.of(
            context,
          )!.employeeDocumentFileOpenFailed,
        );
      }
    }
  }

  String? _expiryError(String? value) {
    final raw = value?.trim() ?? '';
    if (raw.isEmpty) return null;
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(raw)) {
      return _documentText(
        context,
        'استخدم YYYY-MM-DD.',
        'Use YYYY-MM-DD.',
        'Utilisez AAAA-MM-JJ.',
      );
    }
    final date = DateTime.tryParse(raw);
    return date == null || date.toIso8601String().substring(0, 10) != raw
        ? _documentText(
            context,
            'تاريخ غير صحيح.',
            'Enter a valid date.',
            'Saisissez une date valide.',
          )
        : null;
  }

  Future<void> _save() async {
    if (_saving ||
        !widget.employee.canManage ||
        !widget.employee.canReadSensitive ||
        !_form.currentState!.validate()) {
      return;
    }
    final file = _file;
    if (file == null) {
      setState(
        () => _error = _documentText(
          context,
          'اختر ملفاً أولاً.',
          'Choose a file first.',
          'Choisissez d’abord un fichier.',
        ),
      );
      return;
    }
    if (!_isValidDocumentFile(file)) {
      setState(
        () => _error = AppLocalizations.of(
          context,
        )!.employeeDocumentInvalidUpload,
      );
      return;
    }
    final token = ref.read(sessionProvider);
    if (token == null) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final fields = <String, Object?>{
        'file_name': file.name,
        'content_type': file.contentType,
        'document_type': _category,
        'expires_on':
            widget.signedContract == null && _expiry.text.trim().isNotEmpty
            ? _expiry.text.trim()
            : null,
        'note': _note.text.trim(),
        'content_base64': base64Encode(file.bytes),
      };
      final contract = widget.signedContract;
      if (contract == null) {
        await ref
            .read(hostProvider)
            .uploadEmployeeDocument(
              token,
              widget.company.id,
              widget.employee,
              newOperationId(),
              fields,
              version: widget.employee.version,
            );
      } else {
        await ref
            .read(hostProvider)
            .uploadSignedContractDocument(
              token,
              widget.company.id,
              widget.employee,
              contract,
              newOperationId(),
              fields,
              employeeVersion: widget.employee.version,
            );
      }
      if (mounted) Navigator.pop(context, true);
    } on HostError catch (error) {
      if (mounted) {
        setState(
          () => _error = _documentOperationFailure(
            context,
            _DocumentOperation.upload,
            error,
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = _documentUnexpectedFailure(
            context,
            _DocumentOperation.upload,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      _documentText(
        context,
        widget.signedContract == null
            ? 'وثيقة جديدة · ${widget.employee.employeeNo}'
            : 'نسخة عقد موقّعة · ${widget.employee.employeeNo}',
        widget.signedContract == null
            ? 'New document · ${widget.employee.employeeNo}'
            : 'Signed contract copy · ${widget.employee.employeeNo}',
        widget.signedContract == null
            ? 'Nouveau document · ${widget.employee.employeeNo}'
            : 'Copie du contrat signé · ${widget.employee.employeeNo}',
      ),
    ),
    content: SizedBox(
      width: 540,
      height: (MediaQuery.sizeOf(context).height * 0.55)
          .clamp(240.0, 480.0)
          .toDouble(),
      child: SingleChildScrollView(
        child: Form(
          key: _form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<String>(
                initialValue: _category,
                decoration: InputDecoration(
                  labelText: _documentText(
                    context,
                    'نوع الوثيقة',
                    'Document type',
                    'Type de document',
                  ),
                ),
                items: widget.signedContract == null
                    ? [
                        DropdownMenuItem(
                          value: 'national_id',
                          child: Text(
                            _documentText(
                              context,
                              'هوية وطنية',
                              'National ID',
                              'Carte d’identité',
                            ),
                          ),
                        ),
                        DropdownMenuItem(
                          value: 'passport',
                          child: Text(
                            _documentText(
                              context,
                              'جواز سفر',
                              'Passport',
                              'Passeport',
                            ),
                          ),
                        ),
                        DropdownMenuItem(
                          value: 'contract',
                          child: Text(
                            _documentText(
                              context,
                              'عقد',
                              'Contract',
                              'Contrat',
                            ),
                          ),
                        ),
                        DropdownMenuItem(
                          value: 'certification',
                          child: Text(
                            _documentText(
                              context,
                              'شهادة',
                              'Certificate',
                              'Certificat',
                            ),
                          ),
                        ),
                        DropdownMenuItem(
                          value: 'medical',
                          child: Text(
                            _documentText(
                              context,
                              'وثيقة طبية',
                              'Medical document',
                              'Document médical',
                            ),
                          ),
                        ),
                        DropdownMenuItem(
                          value: 'other',
                          child: Text(
                            _documentText(context, 'أخرى', 'Other', 'Autre'),
                          ),
                        ),
                      ]
                    : [
                        DropdownMenuItem(
                          value: 'contract',
                          child: Text(
                            _documentText(
                              context,
                              'عقد موقّع',
                              'Signed contract',
                              'Contrat signé',
                            ),
                          ),
                        ),
                      ],
                onChanged: widget.signedContract == null
                    ? (value) {
                        if (value != null) setState(() => _category = value);
                      }
                    : null,
              ),
              const SizedBox(height: 12),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: OutlinedButton.icon(
                  onPressed: _saving ? null : _pick,
                  icon: const Icon(Icons.attach_file),
                  label: Text(
                    _file?.name ??
                        _documentText(
                          context,
                          'اختيار PDF أو صورة',
                          'Choose PDF or image',
                          'Choisir un PDF ou une image',
                        ),
                  ),
                ),
              ),
              if (_file != null)
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Text(
                    '${(_file!.bytes.length / 1024).ceil()} KB · ${_file!.contentType}',
                  ),
                ),
              if (widget.signedContract == null)
                TextFormField(
                  controller: _expiry,
                  decoration: InputDecoration(
                    labelText: _documentText(
                      context,
                      'تاريخ الانتهاء · اختياري',
                      'Expiry date · optional',
                      'Date d’expiration · facultative',
                    ),
                    hintText: 'YYYY-MM-DD',
                  ),
                  validator: _expiryError,
                ),
              TextFormField(
                controller: _note,
                maxLength: 1000,
                maxLines: 3,
                decoration: InputDecoration(
                  labelText: _documentText(
                    context,
                    'ملاحظة سرية',
                    'Confidential note',
                    'Note confidentielle',
                  ),
                ),
              ),
              if (_error != null)
                Align(
                  alignment: AlignmentDirectional.centerStart,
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
        child: Text(_documentText(context, 'إلغاء', 'Cancel', 'Annuler')),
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
                _documentText(
                  context,
                  'حفظ الوثيقة',
                  'Save document',
                  'Enregistrer le document',
                ),
              ),
      ),
    ],
  );
}
