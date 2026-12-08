import 'package:flutter/material.dart';

import '../data/f44_goal_client.dart';
import '../data/f44_goal_history_client.dart';

String _historyText(BuildContext context, String ar, String en, String fr) =>
    switch (Localizations.localeOf(context).languageCode) {
      'ar' => ar,
      'fr' => fr,
      _ => en,
    };

String _historyKindLabel(BuildContext context, String kind) => switch (kind) {
  'revision' => _historyText(context, 'نسخة هدف', 'Goal revision', 'Révision de l’objectif'),
  'event' => _historyText(context, 'حدث سير عمل', 'Workflow event', 'Événement du flux'),
  'actual' => _historyText(context, 'نتيجة يدوية', 'Manual result', 'Résultat manuel'),
  _ => _historyText(context, 'سجل الهدف', 'Goal history', 'Historique de l’objectif'),
};

String _historyActionLabel(BuildContext context, String action) => switch (action) {
  'created' => _historyText(context, 'تم الإنشاء', 'Created', 'Créé'),
  'assigned' => _historyText(context, 'تم الإسناد', 'Assigned', 'Attribué'),
  'submitted' => _historyText(context, 'أُرسل للمراجعة', 'Submitted for review', 'Soumis à la revue'),
  'actual_recorded' => _historyText(context, 'تم تسجيل النتيجة', 'Result recorded', 'Résultat enregistré'),
  'actual_submitted' => _historyText(context, 'أُرسلت النتيجة', 'Result submitted', 'Résultat soumis'),
  'actual_approve' || 'review_approved' => _historyText(context, 'تم اعتماد النتيجة', 'Result approved', 'Résultat approuvé'),
  'actual_reject' || 'review_rejected' => _historyText(context, 'رُفضت النتيجة', 'Result rejected', 'Résultat rejeté'),
  'reviewed' => _historyText(context, 'تمت المراجعة', 'Reviewed', 'Examiné'),
  'revised' => _historyText(context, 'تم تحديث النسخة', 'Revision updated', 'Révision mise à jour'),
  _ => _historyText(context, 'تغيير', 'Changed', 'Modifié'),
};

class F44GoalHistoryPage extends StatefulWidget {
  const F44GoalHistoryPage({
    super.key,
    required this.goalId,
    required this.client,
  });

  final String goalId;
  final F44GoalHistoryClient client;

  @override
  State<F44GoalHistoryPage> createState() => _F44GoalHistoryPageState();
}

class _F44GoalHistoryPageState extends State<F44GoalHistoryPage> {
  F44GoalHistory? _history;
  bool _loading = true;
  String? _error;
  int _loadGeneration = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    setState(() {
      _history = null;
      _loading = true;
      _error = null;
    });
    try {
      final history = await widget.client.load(widget.goalId);
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _history = history;
        _loading = false;
      });
    } catch (_) {
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _history = null;
        _loading = false;
        _error = _historyText(
          context,
          'تعذر تحميل سجل الهدف.',
          'Goal history could not be loaded.',
          'Impossible de charger l’historique de l’objectif.',
        );
      });
    }
  }

  Widget _errorPane(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(_error ?? _historyText(context, 'حدث خطأ.', 'An error occurred.', 'Une erreur s’est produite.')),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: _load,
            icon: const Icon(Icons.refresh),
            label: Text(_historyText(context, 'إعادة المحاولة', 'Retry', 'Réessayer')),
          ),
        ],
      ),
    ),
  );

  Widget _entryTile(
    BuildContext context,
    F44GoalAuditEntry entry,
    int rowIndex,
  ) {
    final details = <String>[
      if (entry.summary != null && entry.summary!.isNotEmpty) entry.summary!,
      entry.occurredAt,
    ];
    final note = entry.note?.trim();
    return Card(
      key: ValueKey(
        'f44-goal-history-${entry.kind}-${entry.version ?? entry.occurredAt}-$rowIndex',
      ),
      child: ListTile(
        leading: Icon(switch (entry.kind) {
          'revision' => Icons.edit_note_outlined,
          'actual' => Icons.show_chart,
          _ => Icons.history,
        }),
        title: Text(
          '${_historyKindLabel(context, entry.kind)} · ${_historyActionLabel(context, entry.action)}',
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(details.join('\n'), textDirection: TextDirection.ltr),
            if (note != null && note.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  '${_historyText(context, 'ملاحظة', 'Note', 'Note')}: $note',
                  key: ValueKey(
                    'f44-goal-history-note-${entry.version ?? entry.occurredAt}-$rowIndex',
                  ),
                ),
              ),
          ],
        ),
        trailing: entry.version == null
            ? null
            : Text(
                '${_historyText(context, 'نسخة', 'Version', 'Version')} ${entry.version}',
                textDirection: TextDirection.ltr,
              ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final history = _history;
    return Scaffold(
      appBar: AppBar(
        title: Text(_historyText(context, 'سجل الهدف', 'Goal history', 'Historique de l’objectif')),
        actions: [
          IconButton(
            tooltip: _historyText(context, 'تحديث', 'Refresh', 'Actualiser'),
            onPressed: _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? _errorPane(context)
          : history == null || history.entries.isEmpty
          ? Center(
              child: Text(
                _historyText(context, 'لا يوجد سجل متاح.', 'No history is available.', 'Aucun historique disponible.'),
              ),
            )
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                for (var rowIndex = 0; rowIndex < history.entries.length; rowIndex++)
                  _entryTile(context, history.entries[rowIndex], rowIndex),
              ],
            ),
    );
  }
}
