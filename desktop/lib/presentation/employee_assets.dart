import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/providers.dart';
import '../data/branch_record.dart';
import '../data/host_client.dart';

String _assetText(BuildContext context, String ar, String en, String fr) =>
    switch (Localizations.localeOf(context).languageCode) {
      'ar' => ar,
      'fr' => fr,
      _ => en,
    };

String _assetIsoDate(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

class EmployeeAssetsDialog extends ConsumerStatefulWidget {
  const EmployeeAssetsDialog({
    required this.company,
    required this.employee,
    required this.canManage,
    super.key,
  });
  final Company company;
  final EmployeeRecord employee;
  final bool canManage;

  @override
  ConsumerState<EmployeeAssetsDialog> createState() =>
      _EmployeeAssetsDialogState();
}

class _EmployeeAssetsDialogState extends ConsumerState<EmployeeAssetsDialog> {
  List<Map<String, dynamic>> _items = [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final token = ref.read(sessionProvider);
    if (token == null) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final items = await ref
          .read(hostProvider)
          .employeeAssets(token, widget.company.id, widget.employee);
      if (mounted) setState(() => _items = items);
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = _assetText(
            context,
            'تعذّر تحميل عهدة الموظف. تحقق من صلاحيات البيانات الحساسة.',
            'Could not load assigned assets. Check sensitive-data access.',
            'Impossible de charger les biens attribués. Vérifiez les accès.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _assign() async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => _AssetAssignmentDialog(
        company: widget.company,
        employee: widget.employee,
      ),
    );
    if (saved == true && mounted) await _load();
  }

  Future<void> _changeStatus(Map<String, dynamic> asset, String status) async {
    final note = await showDialog<String>(
      context: context,
      builder: (context) => _AssetClosureDialog(status: status),
    );
    if (note == null) return;
    final token = ref.read(sessionProvider);
    if (token == null) return;
    try {
      await ref
          .read(hostProvider)
          .setEmployeeAssetStatus(
            token,
            widget.company.id,
            widget.employee,
            asset,
            newOperationId(),
            status,
            note,
          );
      if (mounted) await _load();
    } catch (_) {
      if (mounted) _showError();
    }
  }

  Future<void> _history(Map<String, dynamic> asset) async {
    final token = ref.read(sessionProvider);
    if (token == null) return;
    try {
      final rows = await ref
          .read(hostProvider)
          .employeeAssetHistory(
            token,
            widget.company.id,
            widget.employee,
            asset['id'] as String,
          );
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(
            _assetText(
              context,
              'سجل العهدة',
              'Asset history',
              'Historique du bien',
            ),
          ),
          content: SizedBox(
            width: 500,
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final row in rows)
                  ListTile(
                    leading: const Icon(Icons.history),
                    title: Text(
                      _historyLabel(context, row['action'] as String),
                    ),
                    subtitle: Text(
                      '${row['occurred_at']}',
                      textDirection: TextDirection.ltr,
                    ),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(_assetText(context, 'إغلاق', 'Close', 'Fermer')),
            ),
          ],
        ),
      );
    } catch (_) {
      if (mounted) _showError();
    }
  }

  String _historyLabel(BuildContext context, String action) => switch (action) {
    'assigned' => _assetText(context, 'تم التسليم', 'Assigned', 'Attribué'),
    'returned' => _assetText(context, 'تم الإرجاع', 'Returned', 'Retourné'),
    'lost' => _assetText(context, 'مفقود', 'Lost', 'Perdu'),
    _ => _assetText(context, 'تالف', 'Damaged', 'Endommagé'),
  };

  void _showError() {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          _assetText(
            context,
            'تعذّر إكمال العملية. تحقق من الصلاحيات والاتصال.',
            'Could not complete the action. Check access and connection.',
            'Impossible de terminer. Vérifiez les accès et la connexion.',
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Dialog(
    child: SizedBox(
      width: 860,
      height: 620,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 12, 8),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _assetText(
                          context,
                          'عهدة الموظف',
                          'Assigned assets',
                          'Équipements attribués',
                        ),
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      Text(widget.employee.employeeNo),
                    ],
                  ),
                ),
                IconButton(onPressed: _load, icon: const Icon(Icons.refresh)),
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _error != null
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(_error!),
                    ),
                  )
                : _items.isEmpty
                ? Center(
                    child: Text(
                      _assetText(
                        context,
                        'لا توجد عهد مسجلة.',
                        'No assigned assets recorded.',
                        'Aucun bien attribué.',
                      ),
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.all(16),
                    itemCount: _items.length,
                    itemBuilder: (context, index) => _AssetCard(
                      asset: _items[index],
                      canManage: widget.canManage,
                      onStatus: (status) =>
                          _changeStatus(_items[index], status),
                      onHistory: () => _history(_items[index]),
                    ),
                  ),
          ),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: Text(_assetText(context, 'إغلاق', 'Close', 'Fermer')),
                ),
                const SizedBox(width: 8),
                FilledButton.icon(
                  onPressed: widget.canManage ? _assign : null,
                  icon: const Icon(Icons.add),
                  label: Text(
                    _assetText(
                      context,
                      'تسليم عهدة',
                      'Assign asset',
                      'Attribuer un bien',
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

class _AssetCard extends StatelessWidget {
  const _AssetCard({
    required this.asset,
    required this.canManage,
    required this.onStatus,
    required this.onHistory,
  });

  final Map<String, dynamic> asset;
  final bool canManage;
  final ValueChanged<String> onStatus;
  final VoidCallback onHistory;

  @override
  Widget build(BuildContext context) {
    final details = Map<String, dynamic>.from(asset['details'] as Map);
    final status = asset['status'] as String;
    final type = switch (asset['asset_type']) {
      'equipment' => _assetText(context, 'معدات', 'Equipment', 'Équipement'),
      'accessory' => _assetText(context, 'ملحق', 'Accessory', 'Accessoire'),
      'uniform' => _assetText(context, 'زيّ', 'Uniform', 'Uniforme'),
      _ => _assetText(context, 'أخرى', 'Other', 'Autre'),
    };
    final state = switch (status) {
      'returned' => _assetText(context, 'مُعاد', 'Returned', 'Retourné'),
      'lost' => _assetText(context, 'مفقود', 'Lost', 'Perdu'),
      'damaged' => _assetText(context, 'تالف', 'Damaged', 'Endommagé'),
      _ => _assetText(context, 'بعهدة الموظف', 'Assigned', 'Attribué'),
    };
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  '${details['name']} · $type',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                Chip(label: Text(state)),
              ],
            ),
            Text(
              '${asset['assigned_on']}${asset['expected_return_on'] == null ? '' : ' · ${_assetText(context, 'موعد الإرجاع', 'Due', 'Échéance')}: ${asset['expected_return_on']}'}',
              textDirection: TextDirection.ltr,
            ),
            for (final pair in [
              (
                'asset_tag',
                _assetText(context, 'رقم العهدة', 'Asset tag', 'Référence'),
              ),
              (
                'serial_number',
                _assetText(context, 'الرقم التسلسلي', 'Serial', 'N° de série'),
              ),
              ('model', _assetText(context, 'الطراز', 'Model', 'Modèle')),
            ])
              if ((details[pair.$1] as String? ?? '').isNotEmpty)
                Text(
                  '${pair.$2}: ${details[pair.$1]}',
                  textDirection: TextDirection.ltr,
                ),
            if ((details['note'] as String? ?? '').isNotEmpty)
              Text(details['note'] as String),
            if ((details['closure_note'] as String? ?? '').isNotEmpty)
              Text(
                '${_assetText(context, 'ملاحظة الإقفال', 'Closure note', 'Note de clôture')}: ${details['closure_note']}',
              ),
            Wrap(
              spacing: 8,
              children: [
                TextButton.icon(
                  onPressed: onHistory,
                  icon: const Icon(Icons.history),
                  label: Text(
                    _assetText(context, 'السجل', 'History', 'Historique'),
                  ),
                ),
                if (canManage && status == 'assigned') ...[
                  FilledButton.icon(
                    onPressed: () => onStatus('returned'),
                    icon: const Icon(Icons.assignment_return_outlined),
                    label: Text(
                      _assetText(context, 'إرجاع', 'Return', 'Retourner'),
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => onStatus('lost'),
                    icon: const Icon(Icons.search_off),
                    label: Text(_assetText(context, 'مفقود', 'Lost', 'Perdu')),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => onStatus('damaged'),
                    icon: const Icon(Icons.build_outlined),
                    label: Text(
                      _assetText(context, 'تالف', 'Damaged', 'Endommagé'),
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

class _AssetAssignmentDialog extends ConsumerStatefulWidget {
  const _AssetAssignmentDialog({required this.company, required this.employee});
  final Company company;
  final EmployeeRecord employee;

  @override
  ConsumerState<_AssetAssignmentDialog> createState() =>
      _AssetAssignmentDialogState();
}

class _AssetAssignmentDialogState
    extends ConsumerState<_AssetAssignmentDialog> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _tag = TextEditingController();
  final _serial = TextEditingController();
  final _model = TextEditingController();
  final _note = TextEditingController();
  final _assigned = TextEditingController(text: _assetIsoDate(DateTime.now()));
  final _due = TextEditingController();
  String _type = 'equipment';
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    for (final controller in [
      _name,
      _tag,
      _serial,
      _model,
      _note,
      _assigned,
      _due,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  String? _validDate(String? value, {bool optional = false}) {
    final raw = value?.trim() ?? '';
    if (optional && raw.isEmpty) return null;
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(raw)) {
      return _assetText(
        context,
        'استخدم YYYY-MM-DD.',
        'Use YYYY-MM-DD.',
        'Utilisez AAAA-MM-JJ.',
      );
    }
    final date = DateTime.tryParse(raw);
    return date == null || date.toIso8601String().substring(0, 10) != raw
        ? _assetText(
            context,
            'تاريخ غير صحيح.',
            'Enter a valid date.',
            'Saisissez une date valide.',
          )
        : null;
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    if (_due.text.trim().isNotEmpty &&
        _due.text.trim().compareTo(_assigned.text.trim()) < 0) {
      setState(
        () => _error = _assetText(
          context,
          'موعد الإرجاع يجب أن يكون بعد التسليم.',
          'Due date must be on or after the assignment date.',
          'La date de retour doit suivre l’attribution.',
        ),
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
      await ref.read(hostProvider).assignEmployeeAsset(
        token,
        widget.company.id,
        widget.employee,
        newOperationId(),
        {
          'asset_type': _type,
          'assigned_on': _assigned.text.trim(),
          'expected_return_on': _due.text.trim().isEmpty
              ? null
              : _due.text.trim(),
          'details': {
            'name': _name.text.trim(),
            'asset_tag': _tag.text.trim(),
            'serial_number': _serial.text.trim(),
            'model': _model.text.trim(),
            'note': _note.text.trim(),
          },
        },
      );
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = _assetText(
            context,
            'تعذّر حفظ التسليم. تحقق من الصلاحيات والبيانات.',
            'Could not save the assignment. Check access and the form.',
            'Impossible d’enregistrer. Vérifiez les accès et le formulaire.',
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
      _assetText(
        context,
        'تسليم عهدة للموظف',
        'Assign an asset',
        'Attribuer un bien',
      ),
    ),
    content: SizedBox(
      width: 500,
      child: Form(
        key: _form,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<String>(
                initialValue: _type,
                decoration: InputDecoration(
                  labelText: _assetText(
                    context,
                    'نوع العهدة',
                    'Asset type',
                    'Type de bien',
                  ),
                ),
                items: [
                  DropdownMenuItem(
                    value: 'equipment',
                    child: Text(
                      _assetText(context, 'معدات', 'Equipment', 'Équipement'),
                    ),
                  ),
                  DropdownMenuItem(
                    value: 'accessory',
                    child: Text(
                      _assetText(context, 'ملحق', 'Accessory', 'Accessoire'),
                    ),
                  ),
                  DropdownMenuItem(
                    value: 'uniform',
                    child: Text(
                      _assetText(context, 'زيّ', 'Uniform', 'Uniforme'),
                    ),
                  ),
                  DropdownMenuItem(
                    value: 'other',
                    child: Text(_assetText(context, 'أخرى', 'Other', 'Autre')),
                  ),
                ],
                onChanged: (value) =>
                    setState(() => _type = value ?? 'equipment'),
              ),
              TextFormField(
                controller: _name,
                maxLength: 160,
                decoration: InputDecoration(
                  labelText: _assetText(
                    context,
                    'اسم العهدة',
                    'Asset name',
                    'Nom du bien',
                  ),
                ),
                validator: (value) => value == null || value.trim().isEmpty
                    ? _assetText(
                        context,
                        'هذا الحقل مطلوب.',
                        'Required.',
                        'Obligatoire.',
                      )
                    : null,
              ),
              TextFormField(
                controller: _tag,
                maxLength: 80,
                decoration: InputDecoration(
                  labelText: _assetText(
                    context,
                    'رقم العهدة',
                    'Asset tag',
                    'Référence',
                  ),
                ),
              ),
              TextFormField(
                controller: _serial,
                maxLength: 120,
                decoration: InputDecoration(
                  labelText: _assetText(
                    context,
                    'الرقم التسلسلي',
                    'Serial number',
                    'N° de série',
                  ),
                ),
              ),
              TextFormField(
                controller: _model,
                maxLength: 120,
                decoration: InputDecoration(
                  labelText: _assetText(context, 'الطراز', 'Model', 'Modèle'),
                ),
              ),
              TextFormField(
                controller: _assigned,
                decoration: InputDecoration(
                  labelText: _assetText(
                    context,
                    'تاريخ التسليم (YYYY-MM-DD)',
                    'Assignment date (YYYY-MM-DD)',
                    'Date d’attribution (AAAA-MM-JJ)',
                  ),
                ),
                validator: _validDate,
              ),
              TextFormField(
                controller: _due,
                decoration: InputDecoration(
                  labelText: _assetText(
                    context,
                    'موعد الإرجاع (اختياري)',
                    'Expected return date (optional)',
                    'Date de retour prévue (facultative)',
                  ),
                ),
                validator: (value) => _validDate(value, optional: true),
              ),
              TextFormField(
                controller: _note,
                maxLength: 1000,
                maxLines: 2,
                decoration: InputDecoration(
                  labelText: _assetText(context, 'ملاحظة', 'Note', 'Note'),
                ),
              ),
              if (_error != null)
                Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
            ],
          ),
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: _saving ? null : () => Navigator.pop(context, false),
        child: Text(_assetText(context, 'إلغاء', 'Cancel', 'Annuler')),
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
                _assetText(
                  context,
                  'تأكيد التسليم',
                  'Confirm assignment',
                  'Confirmer l’attribution',
                ),
              ),
      ),
    ],
  );
}

class _AssetClosureDialog extends StatefulWidget {
  const _AssetClosureDialog({required this.status});
  final String status;

  @override
  State<_AssetClosureDialog> createState() => _AssetClosureDialogState();
}

class _AssetClosureDialogState extends State<_AssetClosureDialog> {
  final _note = TextEditingController();

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(switch (widget.status) {
      'returned' => _assetText(
        context,
        'تأكيد إرجاع العهدة',
        'Confirm return',
        'Confirmer le retour',
      ),
      'lost' => _assetText(
        context,
        'تسجيل عهدة مفقودة',
        'Record lost asset',
        'Signaler un bien perdu',
      ),
      _ => _assetText(
        context,
        'تسجيل عهدة تالفة',
        'Record damaged asset',
        'Signaler un bien endommagé',
      ),
    }),
    content: TextField(
      controller: _note,
      maxLength: 1000,
      maxLines: 3,
      decoration: InputDecoration(
        labelText: _assetText(
          context,
          'ملاحظة (اختياري)',
          'Note (optional)',
          'Note (facultative)',
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(_assetText(context, 'إلغاء', 'Cancel', 'Annuler')),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, _note.text.trim()),
        child: Text(_assetText(context, 'تأكيد', 'Confirm', 'Confirmer')),
      ),
    ],
  );
}
