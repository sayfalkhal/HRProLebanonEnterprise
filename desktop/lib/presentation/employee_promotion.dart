import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/providers.dart';
import '../data/branch_record.dart';
import '../data/host_client.dart';
import '../l10n/generated/app_localizations.dart';

String _promotionText(BuildContext context, String ar, String en, String fr) =>
    switch (Localizations.localeOf(context).languageCode) {
      'ar' => ar,
      'fr' => fr,
      _ => en,
    };

String _isoDay(DateTime value) =>
    '${value.year.toString().padLeft(4, '0')}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';

class EmployeePromotionDialog extends ConsumerStatefulWidget {
  const EmployeePromotionDialog({
    required this.company,
    required this.employee,
    required this.canManage,
    super.key,
  });

  final Company company;
  final EmployeeRecord employee;
  final bool canManage;

  @override
  ConsumerState<EmployeePromotionDialog> createState() =>
      _EmployeePromotionDialogState();
}

class _EmployeePromotionDialogState
    extends ConsumerState<EmployeePromotionDialog> {
  final _newTitle = TextEditingController();
  final _reason = TextEditingController();
  final _effectiveFrom = TextEditingController();
  List<Map<String, dynamic>> _history = [];
  var _loading = true;
  var _reviewing = false;
  var _saving = false;
  var _saved = false;
  String? _error;

  String get _currentTitle =>
      widget.employee.personal?['job_title'] as String? ?? '';

  @override
  void initState() {
    super.initState();
    _effectiveFrom.text = _isoDay(DateTime.now());
    _load();
  }

  @override
  void dispose() {
    _newTitle.dispose();
    _reason.dispose();
    _effectiveFrom.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final token = ref.read(sessionProvider);
    if (token == null) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = _promotionText(
            context,
            'انتهت الجلسة. سجّل الدخول مجدداً.',
            'Your session ended. Sign in again.',
            'Votre session a expiré. Reconnectez-vous.',
          );
        });
      }
      return;
    }
    try {
      final rows = await ref
          .read(hostProvider)
          .employeePromotions(token, widget.company.id, widget.employee);
      if (mounted) setState(() => _history = rows);
    } catch (error) {
      if (mounted) {
        setState(
          () => _error =
              error is HostError && error.reason == ApiFailure.forbidden
              ? AppLocalizations.of(context)!.accessDenied
              : _promotionText(
                  context,
                  'تعذّر تحميل سجل الترقيات.',
                  'Could not load the promotion history.',
                  'Impossible de charger l’historique des promotions.',
                ),
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String? _validate() {
    final title = _newTitle.text.trim();
    if (title.isEmpty || title.runes.length > 120 || title.contains('\u0000')) {
      return _promotionText(
        context,
        'أدخل مسمّى جديداً لا يتجاوز 120 حرفاً.',
        'Enter a new title up to 120 characters.',
        'Saisissez un nouveau titre de 120 caractères maximum.',
      );
    }
    if (title == _currentTitle) {
      return _promotionText(
        context,
        'المسمّى الجديد مطابق للمسمّى الحالي.',
        'The new title matches the current title.',
        'Le nouveau titre est identique au titre actuel.',
      );
    }
    final date = _effectiveFrom.text.trim();
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(date) ||
        DateTime.tryParse(date)?.toIso8601String().substring(0, 10) != date) {
      return _promotionText(
        context,
        'أدخل تاريخ سريان صحيحاً بصيغة YYYY-MM-DD.',
        'Enter a valid effective date in YYYY-MM-DD format.',
        'Saisissez une date valide au format AAAA-MM-JJ.',
      );
    }
    final today = DateTime.now();
    if (date.compareTo(_isoDay(today)) > 0) {
      return _promotionText(
        context,
        'تاريخ الترقية لا يمكن أن يكون في المستقبل.',
        'A promotion cannot be effective in the future.',
        'La date de promotion ne peut pas être future.',
      );
    }
    if (_reason.text.runes.length > 500 || _reason.text.contains('\u0000')) {
      return _promotionText(
        context,
        'سبب الترقية يتجاوز 500 حرف.',
        'The promotion reason exceeds 500 characters.',
        'Le motif dépasse 500 caractères.',
      );
    }
    return null;
  }

  void _review() {
    final problem = _validate();
    setState(() {
      _error = problem;
      if (problem == null) _reviewing = true;
    });
  }

  Future<void> _promote() async {
    if (_saving || !widget.canManage) return;
    final problem = _validate();
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    final token = ref.read(sessionProvider);
    if (token == null) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref
          .read(hostProvider)
          .promoteEmployee(
            token,
            widget.company.id,
            widget.employee,
            newOperationId(),
            version: widget.employee.version,
            effectiveFrom: _effectiveFrom.text.trim(),
            newTitle: _newTitle.text.trim(),
            reason: _reason.text.trim(),
          );
      _saved = true;
      _reviewing = false;
      await _load();
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = error is HostError && error.reason == ApiFailure.conflict
              ? _promotionText(
                  context,
                  'تغيّر ملف الموظف أو حالته. حدّث الدليل وأعد المحاولة.',
                  'The employee record or status changed. Refresh and try again.',
                  'Le dossier ou le statut a changé. Actualisez puis réessayez.',
                )
              : error is HostError && error.reason == ApiFailure.forbidden
              ? AppLocalizations.of(context)!.accessDenied
              : _promotionText(
                  context,
                  'تعذّر حفظ الترقية. تحقق من البيانات والاتصال.',
                  'Could not save the promotion. Check the details and connection.',
                  'Impossible d’enregistrer. Vérifiez les données et la connexion.',
                );
        });
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _pickDate() async {
    final current = DateTime.tryParse(_effectiveFrom.text) ?? DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: current,
      firstDate: DateTime(1920),
      lastDate: DateTime.now(),
    );
    if (picked != null && mounted) {
      setState(() {
        _effectiveFrom.text = _isoDay(picked);
        _error = null;
      });
    }
  }

  Widget _historyList() => _history.isEmpty
      ? Text(
          _promotionText(
            context,
            'لا توجد ترقيات مسجلة.',
            'No promotions have been recorded.',
            'Aucune promotion enregistrée.',
          ),
        )
      : Column(
          children: [
            for (final entry in _history)
              ListTile(
                dense: true,
                leading: const Icon(Icons.trending_up),
                title: Text(
                  '${entry['previous_title']}  →  ${entry['new_title']}',
                ),
                subtitle: Text(
                  [
                    '${_promotionText(context, 'ساري من', 'Effective from', 'En vigueur le')} ${entry['effective_from']}',
                    if ((entry['reason'] as String? ?? '').isNotEmpty)
                      entry['reason'] as String,
                  ].join('\n'),
                ),
              ),
          ],
        );

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      _promotionText(
        context,
        _saved ? 'تم تسجيل الترقية' : 'ترقية الموظف',
        _saved ? 'Promotion recorded' : 'Promote employee',
        _saved ? 'Promotion enregistrée' : 'Promouvoir le salarié',
      ),
    ),
    content: SizedBox(
      width: 560,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 600),
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_saved)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Text(
                          _promotionText(
                            context,
                            'تم تحديث المسمّى الوظيفي وحفظ سجل الترقية.',
                            'The job title was updated and the promotion was recorded.',
                            'Le poste a été mis à jour et la promotion enregistrée.',
                          ),
                        ),
                      )
                    else if (_reviewing) ...[
                      ListTile(
                        title: Text(
                          _promotionText(
                            context,
                            'المسمّى الحالي',
                            'Current title',
                            'Poste actuel',
                          ),
                        ),
                        subtitle: Text(_currentTitle),
                      ),
                      ListTile(
                        title: Text(
                          _promotionText(
                            context,
                            'المسمّى الجديد',
                            'New title',
                            'Nouveau poste',
                          ),
                        ),
                        subtitle: Text(_newTitle.text.trim()),
                      ),
                      ListTile(
                        title: Text(
                          _promotionText(
                            context,
                            'تاريخ السريان',
                            'Effective date',
                            'Date d’effet',
                          ),
                        ),
                        subtitle: Text(_effectiveFrom.text.trim()),
                      ),
                      if (_reason.text.trim().isNotEmpty)
                        ListTile(
                          title: Text(
                            _promotionText(context, 'السبب', 'Reason', 'Motif'),
                          ),
                          subtitle: Text(_reason.text.trim()),
                        ),
                    ] else ...[
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          _promotionText(
                            context,
                            'المسمّى الحالي',
                            'Current title',
                            'Poste actuel',
                          ),
                        ),
                        subtitle: Text(
                          _currentTitle.isEmpty ? '—' : _currentTitle,
                        ),
                      ),
                      TextField(
                        key: const ValueKey('promotion-new-title'),
                        controller: _newTitle,
                        maxLength: 120,
                        enabled: widget.canManage && !_saving,
                        decoration: InputDecoration(
                          labelText: _promotionText(
                            context,
                            'المسمّى الجديد *',
                            'New job title *',
                            'Nouveau poste *',
                          ),
                        ),
                      ),
                      TextField(
                        key: const ValueKey('promotion-effective-date'),
                        controller: _effectiveFrom,
                        enabled: widget.canManage && !_saving,
                        decoration: InputDecoration(
                          labelText: _promotionText(
                            context,
                            'ساري من · YYYY-MM-DD',
                            'Effective from · YYYY-MM-DD',
                            'En vigueur le · AAAA-MM-JJ',
                          ),
                          suffixIcon: IconButton(
                            onPressed: _saving ? null : _pickDate,
                            icon: const Icon(Icons.calendar_month),
                          ),
                        ),
                      ),
                      TextField(
                        key: const ValueKey('promotion-reason'),
                        controller: _reason,
                        maxLength: 500,
                        maxLines: 3,
                        enabled: widget.canManage && !_saving,
                        decoration: InputDecoration(
                          labelText: _promotionText(
                            context,
                            'سبب الترقية (اختياري)',
                            'Reason (optional)',
                            'Motif (facultatif)',
                          ),
                        ),
                      ),
                    ],
                    if (_error != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          _error!,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ),
                    const Divider(height: 28),
                    Text(
                      _promotionText(
                        context,
                        'سجل الترقيات',
                        'Promotion history',
                        'Historique des promotions',
                      ),
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    const SizedBox(height: 8),
                    _historyList(),
                  ],
                ),
              ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: _saving ? null : () => Navigator.pop(context, _saved),
        child: Text(
          _promotionText(
            context,
            _saved ? 'إغلاق' : 'إلغاء',
            _saved ? 'Close' : 'Cancel',
            _saved ? 'Fermer' : 'Annuler',
          ),
        ),
      ),
      if (!_saved && !_reviewing)
        FilledButton(
          onPressed: _loading || _saving || !widget.canManage ? null : _review,
          child: Text(
            _promotionText(
              context,
              'مراجعة الترقية',
              'Review promotion',
              'Vérifier la promotion',
            ),
          ),
        ),
      if (!_saved && _reviewing) ...[
        TextButton(
          onPressed: _saving
              ? null
              : () => setState(() {
                  _reviewing = false;
                  _error = null;
                }),
          child: Text(_promotionText(context, 'رجوع', 'Back', 'Retour')),
        ),
        FilledButton(
          onPressed: _saving ? null : _promote,
          child: _saving
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(
                  _promotionText(
                    context,
                    'تأكيد الترقية',
                    'Confirm promotion',
                    'Confirmer',
                  ),
                ),
        ),
      ],
    ],
  );
}
