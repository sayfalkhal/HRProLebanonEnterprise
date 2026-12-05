/// Typed client boundary for the owner-approved F44 goal contract.
abstract interface class F44GoalClient {
  Future<List<F44GoalScope>> availableScopes();

  Future<F44GoalListResult> list(F44GoalListFilter filter);

  /// Supplies server-authorized target/person and metric choices without
  /// prescribing a route for those lookups.
  Future<F44GoalChoices> choices(
    F44GoalScopeType scopeType, {
    String? targetId,
  });

  Future<F44GoalMutationResult> create(
    F44GoalRevisionInput input, {
    required String operationId,
  });

  Future<F44GoalRecord> detail(String goalId);

  Future<F44GoalHistory> history(String goalId);

  Future<F44GoalMutationResult> revise(
    String goalId,
    F44GoalRevisionInput input, {
    required int version,
    required String operationId,
  });

  Future<F44GoalMutationResult> assign(
    String goalId, {
    required int version,
    required String operationId,
  });

  Future<F44GoalMutationResult> recordManualActual(
    String goalId,
    F44GoalManualActualInput input, {
    required int version,
    required String operationId,
  });

  Future<F44GoalMutationResult> review(
    String goalId,
    F44GoalReviewInput input, {
    required int version,
    required String operationId,
  });

  Future<F44GoalMutationResult> close(
    String goalId, {
    required int version,
    required String operationId,
  });
}

enum F44GoalScopeType { employee, team, branch, company }

class F44GoalScope {
  const F44GoalScope({
    required this.type,
    required this.id,
    required this.label,
    this.names = const {},
  });

  final F44GoalScopeType type;
  final String? id;
  final String label;
  final Map<String, String> names;

  String name(String locale) => names[locale] ?? names['en'] ?? label;

  @override
  bool operator ==(Object other) =>
      other is F44GoalScope && other.type == type && other.id == id;

  @override
  int get hashCode => Object.hash(type, id);
}

class F44GoalChoice {
  const F44GoalChoice({required this.id, required this.label, this.names = const {}});

  final String id;
  final String label;
  final Map<String, String> names;

  String name(String locale) => names[locale] ?? names['en'] ?? label;

  @override
  bool operator ==(Object other) => other is F44GoalChoice && other.id == id;

  @override
  int get hashCode => id.hashCode;
}

class F44GoalChoices {
  const F44GoalChoices({
    required this.targets,
    required this.people,
  });

  final List<F44GoalChoice> targets;
  final List<F44GoalChoice> people;
}

class F44GoalListFilter {
  const F44GoalListFilter({this.scope, this.periodStart, this.periodEnd});

  final F44GoalScope? scope;
  final String? periodStart;
  final String? periodEnd;
}

class F44GoalListResult {
  const F44GoalListResult({
    required this.goals,
    required this.canRead,
    required this.canManage,
    required this.scopes,
  });

  final List<F44GoalRecord> goals;
  final bool canRead;
  final bool canManage;
  final List<F44GoalScope> scopes;
}

class F44GoalRevisionInput {
  const F44GoalRevisionInput({
    required this.scope,
    required this.ownerEmployeeId,
    required this.participantEmployeeIds,
    required this.title,
    this.description,
    required this.periodStart,
    required this.periodEnd,
    required this.effectiveFrom,
    required this.baseline,
    required this.target,
    required this.unit,
    required this.direction,
    this.weight,
  });

  final F44GoalScope scope;
  final String ownerEmployeeId;
  final List<String> participantEmployeeIds;
  final String title;
  final String? description;
  final String periodStart;
  final String periodEnd;
  final String effectiveFrom;
  // Decimal strings remain exact; the client never calculates a score.
  final String baseline;
  final String target;
  final String unit;
  final String direction;
  // Optional percentage metadata; it is never applied to results.
  final String? weight;
}

class F44GoalCapabilities {
  const F44GoalCapabilities({
    this.canRevise = false,
    this.canAssign = false,
    this.canSubmitActual = false,
    this.canReview = false,
    this.canClose = false,
  });

  final bool canRevise;
  final bool canAssign;
  final bool canSubmitActual;
  final bool canReview;
  final bool canClose;
}

class F44GoalRecord {
  const F44GoalRecord({
    required this.id,
    required this.scope,
    required this.ownerEmployeeId,
    required this.ownerLabel,
    required this.participantEmployeeIds,
    required this.participantLabels,
    required this.title,
    required this.description,
    required this.periodStart,
    required this.periodEnd,
    required this.effectiveFrom,
    required this.baseline,
    required this.target,
    required this.unit,
    required this.direction,
    required this.sourceKind,
    required this.weightPercent,
    required this.status,
    required this.version,
    required this.currentRevisionVersion,
    required this.capabilities,
    required this.actuals,
  });

  final String id;
  final F44GoalScope scope;
  final String ownerEmployeeId;
  final String ownerLabel;
  final List<String> participantEmployeeIds;
  final List<String> participantLabels;
  final String title;
  final String description;
  final String periodStart;
  final String periodEnd;
  final String effectiveFrom;
  final int currentRevisionVersion;
  final String baseline;
  final String target;
  final String unit;
  final String direction;
  final String sourceKind;
  final String? weightPercent;
  final String status;
  final int version;
  final F44GoalCapabilities capabilities;
  final List<F44GoalResultEntry> actuals;
}

class F44GoalMutationResult {
  const F44GoalMutationResult({
    required this.goalId,
    required this.status,
    required this.version,
    this.actualId,
  });

  final String goalId;
  final String status;
  final int version;
  final String? actualId;
}

class F44GoalManualActualInput {
  const F44GoalManualActualInput({
    required this.effectiveOn,
    required this.actual,
    required this.revisionVersion,
    this.sourceReference,
    this.note,
  });

  final String effectiveOn;
  final String actual;
  final int revisionVersion;
  final String? sourceReference;
  final String? note;

  String get source => 'manual';
}

class F44GoalManualActualDraft {
  const F44GoalManualActualDraft({
    required this.effectiveOn,
    required this.actual,
    this.sourceReference,
    this.note,
  });

  final String effectiveOn;
  final String actual;
  final String? sourceReference;
  final String? note;
}

class F44GoalResultEntry {
  const F44GoalResultEntry({
    required this.id,
    required this.revisionVersion,
    required this.actual,
    required this.source,
    required this.effectiveOn,
    required this.recordedAt,
    this.decision,
    this.sourceReference,
    this.note,
    this.recordedByLabel,
    this.reviewedAt,
    this.reviewNote,
  });

  final String id;
  final int revisionVersion;
  final String actual;
  final String source;
  final String effectiveOn;
  final String recordedAt;
  final String? decision;
  final String? sourceReference;
  final String? note;
  final String? recordedByLabel;
  final String? reviewedAt;
  final String? reviewNote;
}

enum F44GoalReviewDecision { approve, reject }

class F44GoalReviewInput {
  const F44GoalReviewInput({required this.actualId, required this.decision, this.note});

  final String actualId;
  final F44GoalReviewDecision decision;
  final String? note;
}

class F44GoalHistory {
  const F44GoalHistory({required this.entries});

  final List<F44GoalAuditEntry> entries;
}

class F44GoalAuditEntry {
  const F44GoalAuditEntry({
    required this.kind,
    required this.action,
    required this.version,
    required this.occurredAt,
    this.actorLabel,
    this.note,
    this.summary,
  });

  final String kind;
  final String action;
  final int? version;
  final String occurredAt;
  final String? actorLabel;
  final String? note;
  final String? summary;
}
