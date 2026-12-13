import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/providers.dart';
import '../data/branch_record.dart';
import '../data/host_client.dart';
import '../data/windows_file_dialog.dart';

String _leaveAttachmentText(
  BuildContext context,
  String ar,
  String en,
  String fr,
) => switch (Localizations.localeOf(context).languageCode) {
  'ar' => ar,
  'fr' => fr,
  _ => en,
};

class LeaveMedicalAttachmentDialog extends ConsumerStatefulWidget {
  const LeaveMedicalAttachmentDialog({
    required this.company,
    required this.leave,
    super.key,
  });

  final Company company;
  final Map<String, dynamic> leave;

  @override
  ConsumerState<LeaveMedicalAttachmentDialog> createState() =>
      _LeaveMedicalAttachmentDialogState();
}

class _LeaveMedicalAttachmentDialogState
    extends ConsumerState<LeaveMedicalAttachmentDialog> {
  List<Map<String, dynamic>> _attachments = [];
  PickedEmployeeDocument? _file;
  String? _error;
  late int _employeeVersion;
  bool _loading = true;
  bool _saving = false;
  bool _changed = false;

  @override
  void initState() {
    super.initState();
    _employeeVersion = widget.leave['employee_version'] as int? ?? 1;
    _load();
  }

  Future<void> _load() async {
    final token = ref.read(sessionProvider);
    if (token == null) {
      setState(() {
        _loading = false;
        _error = _leaveAttachmentText(
          context,
          'انتهت جلسة الدخول. سجّل الدخول مجدداً.',
          'Your session has ended. Sign in again.',
          'Votre session a expiré. Reconnectez-vous.',
        );
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final leave = {...widget.leave, 'employee_version': _employeeVersion};
      final attachments = await ref
          .read(hostProvider)
          .employeeLeaveAttachments(token, widget.company.id, leave);
      if (mounted) setState(() => _attachments = attachments);
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = _leaveAttachmentText(
            context,
            'تعذّر تحميل مرفقات الإجازة. تحقق من الصلاحيات والاتصال.',
            'Could not load leave attachments. Check access and connectivity.',
            'Impossible de charger les pièces jointes. Vérifiez les accès et la connexion.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _pick() async {
    try {
      final file = await ref.read(employeeDocumentFilesProvider).pick();
      if (mounted && file != null) setState(() => _file = file);
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = _leaveAttachmentText(
            context,
            'اختر ملف PDF أو JPG أو PNG صالحاً وأقل من 10 MB.',
            'Choose a valid PDF, JPG or PNG under 10 MB.',
            'Choisissez un PDF, JPG ou PNG valide de moins de 10 Mo.',
          ),
        );
      }
    }
  }

  Future<void> _save() async {
    if (_saving) return;
    final file = _file;
    if (file == null) return;
    final token = ref.read(sessionProvider);
    if (token == null) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final leave = {...widget.leave, 'employee_version': _employeeVersion};
      final created = await ref.read(hostProvider).uploadLeaveMedicalAttachment(
        token,
        widget.company.id,
        leave,
        newOperationId(),
        {
          'file_name': file.name,
          'content_type': file.contentType,
          'document_type': 'medical',
          'expires_on': null,
          'note': '',
          'content_base64': base64Encode(file.bytes),
        },
      );
      if (!mounted) return;
      _employeeVersion = created['employee_version'] as int;
      _file = null;
      _changed = true;
      await _load();
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = _leaveAttachmentText(
            context,
            'تعذّر رفع الشهادة. قد يكون ملف الموظف قد تغيّر؛ حدّث الصفحة وأعد المحاولة.',
            'Could not upload the certificate. The employee record may have changed; refresh and try again.',
            'Impossible de téléverser le certificat. Le dossier a peut-être changé ; actualisez et réessayez.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _download(Map<String, dynamic> attachment) async {
    final token = ref.read(sessionProvider);
    if (token == null) return;
    try {
      final leave = {...widget.leave, 'employee_version': _employeeVersion};
      final file = await ref
          .read(hostProvider)
          .downloadLeaveMedicalAttachment(
            token,
            widget.company.id,
            leave,
            attachment['id'] as String,
          );
      await ref
          .read(employeeDocumentFilesProvider)
          .save(
            file['file_name'] as String,
            base64Decode(file['content_base64'] as String),
          );
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = _leaveAttachmentText(
            context,
            'تعذّر تنزيل الشهادة أو حفظها.',
            'Could not download or save the certificate.',
            'Impossible de télécharger ou d’enregistrer le certificat.',
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      _leaveAttachmentText(
        context,
        'المرفقات الطبية · ${widget.leave['employee_no']}',
        'Medical attachments · ${widget.leave['employee_no']}',
        'Pièces médicales · ${widget.leave['employee_no']}',
      ),
    ),
    content: SizedBox(
      width: 600,
      height: (MediaQuery.sizeOf(context).height * 0.62)
          .clamp(260.0, 520.0)
          .toDouble(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            _leaveAttachmentText(
              context,
              'الملفات تُشفّر عند حفظها وتُعرض لأصحاب الصلاحية فقط.',
              'Files are encrypted at rest and shown only to authorized users.',
              'Les fichiers sont chiffrés au repos et réservés aux personnes autorisées.',
            ),
          ),
          const SizedBox(height: 12),
          if (_error != null)
            Card(
              color: Theme.of(context).colorScheme.errorContainer,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Text(_error!),
              ),
            ),
          Row(
            children: [
              Expanded(
                child: Text(
                  _file == null
                      ? _leaveAttachmentText(
                          context,
                          'لم يُختر ملف',
                          'No file selected',
                          'Aucun fichier sélectionné',
                        )
                      : _file!.name,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              OutlinedButton.icon(
                key: const ValueKey('leave-attachment-pick'),
                onPressed: _saving ? null : _pick,
                icon: const Icon(Icons.attach_file),
                label: Text(
                  _leaveAttachmentText(
                    context,
                    'اختيار ملف',
                    'Choose file',
                    'Choisir un fichier',
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: FilledButton.icon(
              key: const ValueKey('leave-attachment-save'),
              onPressed: _saving || _file == null ? null : _save,
              icon: _saving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.upload_file),
              label: Text(
                _leaveAttachmentText(
                  context,
                  'رفع الشهادة',
                  'Upload certificate',
                  'Téléverser le certificat',
                ),
              ),
            ),
          ),
          const Divider(height: 24),
          Text(
            _leaveAttachmentText(
              context,
              'الملفات المحفوظة',
              'Saved files',
              'Fichiers enregistrés',
            ),
            style: Theme.of(context).textTheme.titleSmall,
          ),
          const SizedBox(height: 6),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _attachments.isEmpty
                ? Center(
                    child: Text(
                      _leaveAttachmentText(
                        context,
                        'لا توجد مرفقات بعد.',
                        'No attachments yet.',
                        'Aucune pièce jointe.',
                      ),
                    ),
                  )
                : ListView.builder(
                    itemCount: _attachments.length,
                    itemBuilder: (context, index) {
                      final attachment = _attachments[index];
                      final metadata = Map<String, dynamic>.from(
                        attachment['metadata'] as Map,
                      );
                      return ListTile(
                        title: Text(
                          metadata['file_name'] as String? ?? '',
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          '${metadata['file_size'] ?? ''} bytes · ${attachment['created_at'] ?? ''}',
                        ),
                        trailing: IconButton(
                          key: ValueKey(
                            'leave-attachment-download-${attachment['id']}',
                          ),
                          tooltip: _leaveAttachmentText(
                            context,
                            'تنزيل',
                            'Download',
                            'Télécharger',
                          ),
                          onPressed: () => _download(attachment),
                          icon: const Icon(Icons.download_outlined),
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
        key: const ValueKey('leave-attachment-close'),
        onPressed: () => Navigator.pop(context, _changed),
        child: Text(_leaveAttachmentText(context, 'إغلاق', 'Close', 'Fermer')),
      ),
    ],
  );
}
