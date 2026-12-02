import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/providers.dart';
import '../data/branch_record.dart';
import '../data/host_client.dart';

String _performanceText(
  BuildContext context,
  String ar,
  String en,
  String fr,
) => switch (Localizations.localeOf(context).languageCode) {
  'ar' => ar,
  'fr' => fr,
  _ => en,
};

String _performanceDate(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

class EmployeePerformanceDialog extends ConsumerStatefulWidget {
  const EmployeePerformanceDialog({
    required this.company,
    required this.employee,
    required this.canManage,
    super.key,
  });

  final Company company;
  final EmployeeRecord employee;
  final bool canManage;

  @override
  ConsumerState<EmployeePerformanceDialog> createState() =>
      _EmployeePerformanceDialogState();
}

class _EmployeePerformanceDialogState
    extends ConsumerState<EmployeePerformanceDialog> {
  var _loading = true;
  String? _error;
  List<Map<String, dynamic>> _reviews = [];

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
      final rows = await ref
          .read(hostProvider)
          .employeePerformance(token, widget.company.id, widget.employee);
      if (mounted) setState(() => _reviews = rows);
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = _performanceText(
            context,
            'تعذّر تحميل تقييمات الأداء. تحقق من صلاحيات البيانات الحساسة.',
            'Could not load performance reviews. Check sensitive-data access.',
            'Impossible de charger les évaluations. Vérifiez les accès.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _add() async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => _PerformanceReviewForm(
        company: widget.company,
        employee: widget.employee,
      ),
    );
    if (saved == true && mounted) await _load();
  }

  Future<void> _showHistory(Map<String, dynamic> review) async {
    final token = ref.read(sessionProvider);
    if (token == null) return;
    try {
      final events = await ref
          .read(hostProvider)
          .employeePerformanceHistory(
            token,
            widget.company.id,
            widget.employee,
            review['id'] as String,
          );
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(
            _performanceText(
              context,
              'سجل التقييم',
              'Review history',
              'Historique',
            ),
          ),
          content: SizedBox(
            width: 460,
            child: events.isEmpty
                ? Text(
                    _performanceText(
                      context,
                      'لا توجد حركات مسجلة.',
                      'No history is available.',
                      'Aucun historique disponible.',
                    ),
                  )
                : ListView(
                    shrinkWrap: true,
                    children: [
                      for (final event in events)
                        ListTile(
                          leading: const Icon(Icons.history),
                          title: Text(
                            _performanceText(
                              context,
                              'تم تسجيل التقييم',
                              'Review recorded',
                              'Évaluation enregistrée',
                            ),
                          ),
                          subtitle: Text(
                            event['occurred_at'] as String,
                            textDirection: TextDirection.ltr,
                          ),
                        ),
                    ],
                  ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(
                _performanceText(context, 'إغلاق', 'Close', 'Fermer'),
              ),
            ),
          ],
        ),
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _performanceText(
                context,
                'تعذّر تحميل سجل التقييم.',
                'Could not load review history.',
                'Impossible de charger l’historique.',
              ),
            ),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) => Dialog(
    child: SizedBox(
      width: 900,
      height: 640,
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
                        _performanceText(
                          context,
                          'أداء الموظف',
                          'Employee performance',
                          'Performance du salarié',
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
                : _reviews.isEmpty
                ? Center(
                    child: Text(
                      _performanceText(
                        context,
                        'لا توجد تقييمات أداء مسجلة.',
                        'No performance reviews recorded.',
                        'Aucune évaluation enregistrée.',
                      ),
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.all(16),
                    itemCount: _reviews.length,
                    itemBuilder: (context, index) => _PerformanceReviewCard(
                      review: _reviews[index],
                      onHistory: () => _showHistory(_reviews[index]),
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
                  child: Text(
                    _performanceText(context, 'إغلاق', 'Close', 'Fermer'),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton.icon(
                  onPressed: widget.canManage ? _add : null,
                  icon: const Icon(Icons.add),
                  label: Text(
                    _performanceText(
                      context,
                      'تسجيل تقييم',
                      'Record review',
                      'Enregistrer une évaluation',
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

class _PerformanceReviewCard extends StatelessWidget {
  const _PerformanceReviewCard({required this.review, required this.onHistory});

  final Map<String, dynamic> review;
  final VoidCallback onHistory;

  @override
  Widget build(BuildContext context) {
    final details = Map<String, dynamic>.from(review['details'] as Map);
    final period = switch (review['review_period']) {
      'monthly' => _performanceText(context, 'شهري', 'Monthly', 'Mensuelle'),
      'quarterly' => _performanceText(
        context,
        'ربع سنوي',
        'Quarterly',
        'Trimestrielle',
      ),
      'annual' => _performanceText(context, 'سنوي', 'Annual', 'Annuelle'),
      _ => _performanceText(context, 'مخصص', 'Other', 'Autre'),
    };
    final rating = review['overall_rating'] as int;
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              children: [
                Text(
                  '$period · ${_performanceText(context, 'التقييم', 'Rating', 'Note')} $rating / 5',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                IconButton(
                  tooltip: _performanceText(
                    context,
                    'السجل',
                    'History',
                    'Historique',
                  ),
                  onPressed: onHistory,
                  icon: const Icon(Icons.history),
                ),
              ],
            ),
            Text(
              '${review['period_start']} — ${review['period_end']}',
              textDirection: TextDirection.ltr,
            ),
            const SizedBox(height: 8),
            Text(details['summary'] as String),
            for (final pair in [
              (
                'strengths',
                _performanceText(
                  context,
                  'نقاط القوة',
                  'Strengths',
                  'Points forts',
                ),
              ),
              (
                'development_areas',
                _performanceText(
                  context,
                  'مجالات التطوير',
                  'Development areas',
                  'Axes de progrès',
                ),
              ),
              (
                'next_goals',
                _performanceText(
                  context,
                  'الأهداف القادمة',
                  'Next goals',
                  'Objectifs suivants',
                ),
              ),
              (
                'employee_comments',
                _performanceText(
                  context,
                  'تعليق الموظف',
                  'Employee comments',
                  'Commentaires du salarié',
                ),
              ),
            ])
              if ((details[pair.$1] as String? ?? '').isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text('${pair.$2}: ${details[pair.$1]}'),
                ),
          ],
        ),
      ),
    );
  }
}

class _PerformanceReviewForm extends ConsumerStatefulWidget {
  const _PerformanceReviewForm({required this.company, required this.employee});

  final Company company;
  final EmployeeRecord employee;

  @override
  ConsumerState<_PerformanceReviewForm> createState() =>
      _PerformanceReviewFormState();
}

class _PerformanceReviewFormState
    extends ConsumerState<_PerformanceReviewForm> {
  final _form = GlobalKey<FormState>();
  final _start = TextEditingController(text: _performanceDate(DateTime.now()));
  final _end = TextEditingController(text: _performanceDate(DateTime.now()));
  final _summary = TextEditingController();
  final _strengths = TextEditingController();
  final _development = TextEditingController();
  final _goals = TextEditingController();
  final _comments = TextEditingController();
  String _period = 'quarterly';
  int _rating = 3;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    for (final controller in [
      _start,
      _end,
      _summary,
      _strengths,
      _development,
      _goals,
      _comments,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  String? _validateDate(String? value) {
    final raw = value?.trim() ?? '';
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(raw)) {
      return _performanceText(
        context,
        'استخدم YYYY-MM-DD.',
        'Use YYYY-MM-DD.',
        'Utilisez AAAA-MM-JJ.',
      );
    }
    final date = DateTime.tryParse(raw);
    return date == null || date.toIso8601String().substring(0, 10) != raw
        ? _performanceText(
            context,
            'تاريخ غير صحيح.',
            'Enter a valid date.',
            'Saisissez une date valide.',
          )
        : null;
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    if (_end.text.trim().compareTo(_start.text.trim()) < 0) {
      setState(
        () => _error = _performanceText(
          context,
          'نهاية فترة التقييم تسبق بدايتها.',
          'The review period ends before it starts.',
          'La période se termine avant son début.',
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
      await ref.read(hostProvider).recordEmployeePerformance(
        token,
        widget.company.id,
        widget.employee,
        newOperationId(),
        {
          'review_period': _period,
          'period_start': _start.text.trim(),
          'period_end': _end.text.trim(),
          'overall_rating': _rating,
          'details': {
            'summary': _summary.text.trim(),
            'strengths': _strengths.text.trim(),
            'development_areas': _development.text.trim(),
            'next_goals': _goals.text.trim(),
            'employee_comments': _comments.text.trim(),
          },
        },
      );
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = _performanceText(
            context,
            'تعذّر حفظ التقييم. تحقق من الصلاحيات والبيانات.',
            'Could not save the review. Check access and the form.',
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
      _performanceText(
        context,
        'تقييم أداء جديد',
        'New performance review',
        'Nouvelle évaluation',
      ),
    ),
    content: SizedBox(
      width: 600,
      child: Form(
        key: _form,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<String>(
                initialValue: _period,
                decoration: InputDecoration(
                  labelText: _performanceText(
                    context,
                    'نوع الفترة',
                    'Review period',
                    'Période',
                  ),
                ),
                items: [
                  DropdownMenuItem(
                    value: 'monthly',
                    child: Text(
                      _performanceText(context, 'شهري', 'Monthly', 'Mensuelle'),
                    ),
                  ),
                  DropdownMenuItem(
                    value: 'quarterly',
                    child: Text(
                      _performanceText(
                        context,
                        'ربع سنوي',
                        'Quarterly',
                        'Trimestrielle',
                      ),
                    ),
                  ),
                  DropdownMenuItem(
                    value: 'annual',
                    child: Text(
                      _performanceText(context, 'سنوي', 'Annual', 'Annuelle'),
                    ),
                  ),
                  DropdownMenuItem(
                    value: 'other',
                    child: Text(
                      _performanceText(context, 'مخصص', 'Other', 'Autre'),
                    ),
                  ),
                ],
                onChanged: (value) =>
                    setState(() => _period = value ?? 'other'),
              ),
              DropdownButtonFormField<int>(
                initialValue: _rating,
                decoration: InputDecoration(
                  labelText: _performanceText(
                    context,
                    'التقييم من 1 إلى 5',
                    'Rating (1 to 5)',
                    'Note (de 1 à 5)',
                  ),
                ),
                items: [
                  for (var value = 1; value <= 5; value++)
                    DropdownMenuItem(value: value, child: Text('$value / 5')),
                ],
                onChanged: (value) => setState(() => _rating = value ?? 3),
              ),
              TextFormField(
                controller: _start,
                decoration: InputDecoration(
                  labelText: _performanceText(
                    context,
                    'بداية الفترة (YYYY-MM-DD)',
                    'Period start (YYYY-MM-DD)',
                    'Début (AAAA-MM-JJ)',
                  ),
                ),
                validator: _validateDate,
              ),
              TextFormField(
                controller: _end,
                decoration: InputDecoration(
                  labelText: _performanceText(
                    context,
                    'نهاية الفترة (YYYY-MM-DD)',
                    'Period end (YYYY-MM-DD)',
                    'Fin (AAAA-MM-JJ)',
                  ),
                ),
                validator: _validateDate,
              ),
              TextFormField(
                controller: _summary,
                maxLength: 2000,
                maxLines: 3,
                decoration: InputDecoration(
                  labelText: _performanceText(
                    context,
                    'ملخص التقييم',
                    'Review summary',
                    'Résumé de l’évaluation',
                  ),
                ),
                validator: (value) => value == null || value.trim().isEmpty
                    ? _performanceText(
                        context,
                        'هذا الحقل مطلوب.',
                        'Required.',
                        'Obligatoire.',
                      )
                    : null,
              ),
              TextFormField(
                controller: _strengths,
                maxLength: 2000,
                maxLines: 2,
                decoration: InputDecoration(
                  labelText: _performanceText(
                    context,
                    'نقاط القوة',
                    'Strengths',
                    'Points forts',
                  ),
                ),
              ),
              TextFormField(
                controller: _development,
                maxLength: 2000,
                maxLines: 2,
                decoration: InputDecoration(
                  labelText: _performanceText(
                    context,
                    'مجالات التطوير',
                    'Development areas',
                    'Axes de progrès',
                  ),
                ),
              ),
              TextFormField(
                controller: _goals,
                maxLength: 2000,
                maxLines: 2,
                decoration: InputDecoration(
                  labelText: _performanceText(
                    context,
                    'الأهداف القادمة',
                    'Next goals',
                    'Objectifs suivants',
                  ),
                ),
              ),
              TextFormField(
                controller: _comments,
                maxLength: 2000,
                maxLines: 2,
                decoration: InputDecoration(
                  labelText: _performanceText(
                    context,
                    'تعليق الموظف',
                    'Employee comments',
                    'Commentaires du salarié',
                  ),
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
        child: Text(_performanceText(context, 'إلغاء', 'Cancel', 'Annuler')),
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
                _performanceText(
                  context,
                  'حفظ التقييم',
                  'Save review',
                  'Enregistrer',
                ),
              ),
      ),
    ],
  );
}
