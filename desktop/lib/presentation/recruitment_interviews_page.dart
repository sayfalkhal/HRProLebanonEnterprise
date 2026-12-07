import 'package:flutter/material.dart';

import '../data/host_client.dart';

/// Candidate-linked F11 writes stay disabled until the approved legal settings
/// exist and a separately reviewed change enables this gate.
const bool _f11CandidateDataLegalGateEnabled = false;

String _f11Text(BuildContext context, String ar, String en, String fr) =>
    switch (Localizations.localeOf(context).languageCode) {
      'ar' => ar,
      'fr' => fr,
      _ => en,
    };

class RecruitmentInterviewsPage extends StatelessWidget {
  const RecruitmentInterviewsPage({super.key, required this.company});

  final Company company;

  @override
  Widget build(BuildContext context) {
    final locale = Localizations.localeOf(context).languageCode;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          _f11Text(context, 'المقابلات والتقييم', 'Interviews and evaluations',
              'Entretiens et évaluations'),
          overflow: TextOverflow.ellipsis,
        ),
      ),
      body: LayoutBuilder(
        builder: (context, bounds) {
          final horizontal = bounds.maxWidth >= 1000 ? 32.0 : 16.0;
          return SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(horizontal, 24, horizontal, 32),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1200),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      _f11Text(context, 'التوظيف / المقابلات',
                          'Recruitment / Interviews',
                          'Recrutement / Entretiens'),
                      style: theme.textTheme.labelLarge,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      company.name(locale),
                      style: theme.textTheme.headlineMedium
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    Text(
                      _f11Text(
                        context,
                        'تخطيط المقابلات وتقييم كل مقيّم ضمن نطاق الشركة والفرع.',
                        'Schedule interviews and record each evaluator’s assessment within company and branch scope.',
                        'Planifiez les entretiens et consignez chaque évaluation dans le périmètre de l’entreprise et de la succursale.',
                      ),
                      style: theme.textTheme.bodyLarge
                          ?.copyWith(color: colors.onSurfaceVariant),
                    ),
                    const SizedBox(height: 20),
                    _LegalGateNotice(open: _f11CandidateDataLegalGateEnabled),
                    const SizedBox(height: 16),
                    const _AccessScopeCard(),
                    const SizedBox(height: 16),
                    LayoutBuilder(
                      builder: (context, inner) {
                        if (inner.maxWidth < 860) {
                          return Column(
                            children: [
                              _ScheduleCard(enabled: _f11CandidateDataLegalGateEnabled),
                              const SizedBox(height: 16),
                              _EvaluationCard(enabled: _f11CandidateDataLegalGateEnabled),
                            ],
                          );
                        }
                        return Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: _ScheduleCard(
                                enabled: _f11CandidateDataLegalGateEnabled,
                              ),
                            ),
                            const SizedBox(width: 16),
                            Expanded(
                              child: _EvaluationCard(
                                enabled: _f11CandidateDataLegalGateEnabled,
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 16),
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(18),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(Icons.lock_outline, color: colors.primary),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                _f11Text(
                                  context,
                                  'لا تُعرض درجات مجمعة أو ترتيب أو حد نجاح أو قرار آلي. يبقى كل تقييم منفصلاً وسرياً.',
                                  'Scores stay individual and confidential. The interface does not aggregate, rank, apply a pass threshold, or make automated decisions.',
                                  'Les notes restent individuelles et confidentielles. L’interface ne les agrège pas, ne les classe pas, n’applique aucun seuil et ne prend aucune décision automatique.',
                                ),
                              ),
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
        },
      ),
    );
  }
}

class _LegalGateNotice extends StatelessWidget {
  const _LegalGateNotice({required this.open});

  final bool open;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Card(
      color: colors.errorContainer,
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.gpp_bad_outlined, color: colors.onErrorContainer),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    _f11Text(
                      context,
                      open ? 'بوابة الخصوصية مفعّلة' : 'بوابة الخصوصية مغلقة',
                      open ? 'Privacy gate enabled' : 'Privacy gate closed',
                      open ? 'Protection des données activée' : 'Protection des données désactivée',
                    ),
                    style: Theme.of(context).textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    open
                        ? _f11Text(
                            context,
                            'تظل كل عملية خاضعة لصلاحيات الخادم ضمن الشركة والفرع.',
                            'Every operation remains subject to server permissions within the company and branch.',
                            'Chaque opération reste soumise aux permissions du serveur pour l’entreprise et la succursale.',
                          )
                        : _f11Text(
                            context,
                            'لا تُحمّل هذه الشاشة سجلات مقابلات أو بيانات مرشحين، ولا تسمح بالجدولة أو التقييم حتى اعتماد المتحكم ونص/غرض الموافقة والقراء المخولين وسياسة الاحتفاظ والإتلاف.',
                            'This screen does not load interview records or candidate data, and scheduling and evaluation are disabled until the controller, consent text and purpose, authorized readers, and retention and destruction policy are approved.',
                            'Cet écran ne charge aucun entretien ni aucune donnée de candidat. La planification et l’évaluation restent désactivées jusqu’à l’approbation du responsable, du texte et du but du consentement, des lecteurs autorisés et de la politique de conservation et de destruction.',
                          ),
                  ),
                  if (!open) ...[
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final label in [
                          _f11Text(context, 'المتحكم', 'Controller', 'Responsable'),
                          _f11Text(context, 'نص وغرض الموافقة', 'Consent text and purpose', 'Texte et but du consentement'),
                          _f11Text(context, 'القراء المخولون', 'Authorized readers', 'Lecteurs autorisés'),
                          _f11Text(context, 'الاحتفاظ والإتلاف', 'Retention and destruction', 'Conservation et destruction'),
                        ])
                          Chip(
                            avatar: const Icon(Icons.hourglass_empty, size: 16),
                            label: Text(label),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AccessScopeCard extends StatelessWidget {
  const _AccessScopeCard();

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final requiredPermissions = [
      (
        code: 'recruitment.interview.read',
        description: _f11Text(context, 'قراءة الجدول ضمن النطاق', 'Read schedules in scope', 'Lire les plannings dans le périmètre'),
      ),
      (
        code: 'recruitment.interview.assign',
        description: _f11Text(context, 'إسناد المقيمين ضمن النطاق', 'Assign evaluators in scope', 'Affecter des évaluateurs dans le périmètre'),
      ),
      (
        code: 'recruitment.interview.evaluate',
        description: _f11Text(context, 'تعديل التقييم الشخصي للمقيّم المعيّن', 'Edit the assigned evaluator’s own assessment', 'Modifier sa propre évaluation en tant qu’évaluateur affecté'),
      ),
      (
        code: 'recruitment.interview.notes.read',
        description: _f11Text(context, 'قراءة الملاحظات السرية بصلاحية صريحة', 'Read confidential notes with explicit permission', 'Lire les notes confidentielles avec une permission explicite'),
      ),
    ];

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              _f11Text(context, 'الوصول المقيّد', 'Scoped access', 'Accès limité au périmètre'),
              style: Theme.of(context).textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 4),
            Text(
              _f11Text(
                context,
                'النطاق: الشركة والفرع المحددان. يتحقق الخادم من صلاحية كل عملية؛ لا تمنح هذه الواجهة أي صلاحية.',
                'Scope: selected company and stored branch. The server authorizes each operation; this interface grants no permissions.',
                'Périmètre : entreprise et succursale sélectionnées. Le serveur autorise chaque opération ; cette interface n’accorde aucune permission.',
              ),
              style: TextStyle(color: colors.onSurfaceVariant),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final permission in requiredPermissions)
                  Tooltip(
                    message: permission.description,
                    child: Chip(
                      avatar: Icon(Icons.key_outlined, size: 16, color: colors.primary),
                      label: Text(permission.code),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              _f11Text(
                context,
                'المقيّم يرى تقييمه فقط. القراءة الإدارية للملاحظات تتطلب صلاحية notes.read صريحة ضمن النطاق.',
                'Evaluators see only their own evaluation. Administrative note access requires explicit scoped notes.read permission.',
                'Les évaluateurs ne voient que leur évaluation. La lecture administrative des notes exige une permission notes.read explicite dans le périmètre.',
              ),
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: colors.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}

class _ScheduleCard extends StatelessWidget {
  const _ScheduleCard({required this.enabled});

  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return _FeatureCard(
      icon: Icons.event_note_outlined,
      title: _f11Text(context, 'جدولة المقابلة', 'Schedule an interview', 'Planifier un entretien'),
      detail: _f11Text(
        context,
        'يرتبط الموعد بطلب توظيف ودعوة مستهلكة؛ لا تُنسخ بيانات المرشح إلى سجل المقابلة.',
        'An interview links to a recruitment request and a consumed invitation. Candidate profile data is not copied into the interview record.',
        'L’entretien est lié à une demande de recrutement et à une invitation consommée. Les données du profil du candidat ne sont pas copiées dans le dossier d’entretien.',
      ),
      children: [
        TextFormField(
          enabled: enabled,
          decoration: InputDecoration(
            labelText: _f11Text(context, 'طلب التوظيف', 'Recruitment request', 'Demande de recrutement'),
            hintText: _f11Text(context, 'يُتاح بعد اعتماد بوابة الخصوصية', 'Available after privacy approval', 'Disponible après approbation de la confidentialité'),
          ),
        ),
        const SizedBox(height: 12),
        TextFormField(
          enabled: enabled,
          decoration: InputDecoration(
            labelText: _f11Text(context, 'الدعوة المستهلكة', 'Consumed invitation', 'Invitation consommée'),
            hintText: _f11Text(context, 'لا تُدخل معرّفاً يدوياً', 'No manual identifier entry', 'Aucune saisie manuelle d’identifiant'),
            prefixIcon: const Icon(Icons.vpn_key_outlined),
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: TextFormField(
                enabled: enabled,
                readOnly: true,
                decoration: InputDecoration(
                  labelText: _f11Text(context, 'البداية', 'Starts', 'Début'),
                  prefixIcon: const Icon(Icons.schedule),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: TextFormField(
                enabled: enabled,
                readOnly: true,
                decoration: InputDecoration(
                  labelText: _f11Text(context, 'النهاية', 'Ends', 'Fin'),
                  prefixIcon: const Icon(Icons.schedule_outlined),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: FilledButton.icon(
            onPressed: enabled ? () {} : null,
            icon: const Icon(Icons.add_task_outlined),
            label: Text(_f11Text(context, 'حفظ الموعد', 'Save schedule', 'Enregistrer le planning')),
          ),
        ),
      ],
    );
  }
}

class _EvaluationCard extends StatelessWidget {
  const _EvaluationCard({required this.enabled});

  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return _FeatureCard(
      icon: Icons.fact_check_outlined,
      title: _f11Text(context, 'تقييم المقيّم', 'Evaluator assessment', 'Évaluation de l’évaluateur'),
      detail: _f11Text(
        context,
        'تقييم مستقل لكل مقيّم معيّن. بعد الإرسال يصبح التقييم غير قابل للتعديل.',
        'Each assigned evaluator has a separate assessment. Submitted assessments become immutable.',
        'Chaque évaluateur affecté dispose d’une évaluation distincte. Une évaluation envoyée devient immuable.',
      ),
      children: [
        TextFormField(
          enabled: enabled,
          decoration: InputDecoration(
            labelText: _f11Text(context, 'المقيّم المعيّن', 'Assigned evaluator', 'Évaluateur affecté'),
            hintText: _f11Text(context, 'يتطلب صلاحية evaluate ضمن النطاق', 'Requires scoped evaluate permission', 'Permission evaluate requise dans le périmètre'),
            prefixIcon: const Icon(Icons.person_search_outlined),
          ),
        ),
        const SizedBox(height: 12),
        TextFormField(
          enabled: enabled,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(
            labelText: _f11Text(context, 'الدرجة الصحيحة (0–100)', 'Integer score (0–100)', 'Note entière (0–100)'),
            hintText: _f11Text(context, 'من 0 إلى 100', 'From 0 to 100', 'De 0 à 100'),
            prefixIcon: const Icon(Icons.score_outlined),
          ),
        ),
        const SizedBox(height: 12),
        TextFormField(
          enabled: enabled,
          maxLines: 5,
          maxLength: 2000,
          decoration: InputDecoration(
            labelText: _f11Text(context, 'ملاحظات سرية', 'Confidential notes', 'Notes confidentielles'),
            hintText: _f11Text(context, 'تتطلب القراءة صلاحية notes.read صريحة', 'Reading requires explicit notes.read permission', 'La lecture exige une permission notes.read explicite'),
            prefixIcon: const Icon(Icons.lock_outline),
            alignLabelWithHint: true,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 10,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              onPressed: enabled ? () {} : null,
              icon: const Icon(Icons.save_outlined),
              label: Text(_f11Text(context, 'حفظ المسودة', 'Save draft', 'Enregistrer le brouillon')),
            ),
            OutlinedButton.icon(
              onPressed: enabled ? () {} : null,
              icon: const Icon(Icons.send_outlined),
              label: Text(_f11Text(context, 'إرسال التقييم', 'Submit assessment', 'Envoyer l’évaluation')),
            ),
          ],
        ),
      ],
    );
  }
}

class _FeatureCard extends StatelessWidget {
  const _FeatureCard({
    required this.icon,
    required this.title,
    required this.detail,
    required this.children,
  });

  final IconData icon;
  final String title;
  final String detail;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(icon, color: colors.primary),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    title,
                    style: Theme.of(context).textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(detail, style: TextStyle(color: colors.onSurfaceVariant)),
            const SizedBox(height: 16),
            ...children,
          ],
        ),
      ),
    );
  }
}
