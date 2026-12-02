import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/providers.dart';
import '../data/branch_record.dart';
import '../data/host_client.dart';

String _label(BuildContext context, String ar, String en, String fr) =>
    switch (Localizations.localeOf(context).languageCode) {
      'ar' => ar,
      'fr' => fr,
      _ => en,
    };

class EmployeeProfilePhotoDialog extends ConsumerStatefulWidget {
  const EmployeeProfilePhotoDialog({
    required this.company,
    required this.employee,
    required this.canManage,
    super.key,
  });

  final Company company;
  final EmployeeRecord employee;
  final bool canManage;

  @override
  ConsumerState<EmployeeProfilePhotoDialog> createState() =>
      _EmployeeProfilePhotoDialogState();
}

class _EmployeeProfilePhotoDialogState
    extends ConsumerState<EmployeeProfilePhotoDialog> {
  Map<String, dynamic>? _photo;
  List<int>? _previewBytes;
  String? _error;
  bool _loading = true;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final token = ref.read(sessionProvider);
    if (token == null) {
      setState(() {
        _loading = false;
        _error = _label(
          context,
          'انتهت الجلسة.',
          'Session expired.',
          'Session expirée.',
        );
      });
      return;
    }
    try {
      final photo = await ref
          .read(hostProvider)
          .employeeProfilePhoto(token, widget.company.id, widget.employee);
      if (!mounted) return;
      setState(() {
        _photo = photo;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = _label(
          context,
          'تعذّر تحميل الصورة.',
          'Could not load photo.',
          'Impossible de charger la photo.',
        );
      });
    }
  }

  Future<void> _pickAndSave() async {
    if (_saving) return;
    final token = ref.read(sessionProvider);
    if (token == null) return;
    setState(() => _saving = true);
    try {
      final picked = await ref.read(employeeProfilePhotoFilesProvider).pick();
      if (picked == null || !mounted) return;
      final saved = await ref
          .read(hostProvider)
          .setEmployeeProfilePhoto(
            token,
            widget.company.id,
            widget.employee,
            newOperationId(),
            _photo?['version'] as int? ?? 0,
            picked.contentType,
            picked.bytes,
          );
      if (!mounted) return;
      setState(() {
        _photo = saved;
        _previewBytes = picked.bytes;
        _error = null;
      });
    } on FormatException catch (error) {
      if (mounted) _showMessage(error.message);
    } catch (error) {
      if (mounted) {
        final message =
            error is HostError && error.reason == ApiFailure.conflict
            ? _label(
                context,
                'تغيّر سجل الموظف؛ حدّث النافذة وحاول مجدداً.',
                'The employee record changed; reopen this window and try again.',
                'Le dossier a changé ; rouvrez cette fenêtre et réessayez.',
              )
            : error is HostError && error.reason == ApiFailure.forbidden
            ? _label(
                context,
                'ليس لديك صلاحية تعديل الصورة.',
                'You cannot update this photo.',
                'Vous ne pouvez pas modifier cette photo.',
              )
            : _label(
                context,
                'تعذّر حفظ الصورة.',
                'Could not save photo.',
                'Impossible d’enregistrer la photo.',
              );
        _showMessage(message);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _showMessage(String message) => ScaffoldMessenger.of(
    context,
  ).showSnackBar(SnackBar(content: Text(message)));

  @override
  Widget build(BuildContext context) {
    final bytes =
        _previewBytes ??
        (_photo?['content_base64'] is String
            ? base64Decode(_photo!['content_base64'] as String)
            : null);
    final name =
        widget.employee.personal?['name_ar'] as String? ??
        widget.employee.personal?['name_en'] as String? ??
        widget.employee.employeeNo;
    return AlertDialog(
      title: Text(
        _label(context, 'الصورة الشخصية', 'Profile photo', 'Photo de profil'),
      ),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(name, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 20),
            CircleAvatar(
              radius: 78,
              backgroundColor: Theme.of(
                context,
              ).colorScheme.surfaceContainerHighest,
              child: _loading
                  ? const CircularProgressIndicator()
                  : bytes == null
                  ? const Icon(Icons.person_outline, size: 72)
                  : ClipOval(
                      child: Image.memory(
                        Uint8List.fromList(bytes),
                        width: 156,
                        height: 156,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) =>
                            const Icon(Icons.broken_image_outlined, size: 54),
                      ),
                    ),
            ),
            const SizedBox(height: 12),
            Text(
              _label(
                context,
                'JPG أو PNG، بحد أقصى 2 ميغابايت.',
                'JPG or PNG, up to 2 MB.',
                'JPG ou PNG, jusqu’à 2 Mo.',
              ),
              textAlign: TextAlign.center,
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(_label(context, 'إغلاق', 'Close', 'Fermer')),
        ),
        if (widget.canManage)
          FilledButton.icon(
            onPressed: _loading || _saving ? null : _pickAndSave,
            icon: _saving
                ? const SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.upload_outlined),
            label: Text(
              _label(
                context,
                'اختيار صورة',
                'Choose photo',
                'Choisir une photo',
              ),
            ),
          ),
      ],
    );
  }
}
