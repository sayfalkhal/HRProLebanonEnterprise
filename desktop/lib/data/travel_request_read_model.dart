/// Read-only desktop boundary for the approved F43 request and estimate DTOs.
abstract interface class TravelRequestClient {
  Future<List<TravelRequestSubject>> availableSubjects();

  Future<TravelRequestListResult> requestsForEmployee(String employeeId);

  Future<TravelRequestDetail> detail(String requestId);
}

class TravelRequestSubject {
  const TravelRequestSubject({required this.id, required this.employeeNo});

  final String id;
  final String employeeNo;
}

class TravelRequestCapabilities {
  const TravelRequestCapabilities({
    this.canRead = false,
    this.canManage = false,
    this.canReview = false,
  });

  final bool canRead;
  final bool canManage;
  final bool canReview;
}

class TravelRequestListResult {
  const TravelRequestListResult({
    required this.requests,
    required this.capabilities,
  });

  final List<TravelRequestRecord> requests;
  final TravelRequestCapabilities capabilities;
}

class TravelRequestRecord {
  const TravelRequestRecord({
    required this.id,
    required this.employeeId,
    required this.branchId,
    required this.destination,
    required this.businessPurpose,
    required this.departureOn,
    required this.returnOn,
    required this.projectId,
    required this.costCenterId,
    required this.estimatedAmount,
    required this.estimatedCurrency,
    required this.status,
    required this.version,
    required this.currentRevision,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String employeeId;
  final String? branchId;
  final String destination;
  final String businessPurpose;
  final String departureOn;
  final String returnOn;
  final String? projectId;
  final String? costCenterId;
  // Preserve estimate amounts as server-provided decimal strings.
  final String? estimatedAmount;
  final String? estimatedCurrency;
  final String status;
  final int version;
  final int currentRevision;
  final String createdAt;
  final String updatedAt;
}

class TravelRequestApprovalStep {
  const TravelRequestApprovalStep({
    required this.revision,
    required this.stepNumber,
    required this.decision,
    required this.reason,
    required this.decidedAt,
  });

  final int revision;
  final int stepNumber;
  final String? decision;
  final String? reason;
  final String? decidedAt;
}

class TravelRequestEvent {
  const TravelRequestEvent({
    required this.version,
    required this.event,
    required this.occurredAt,
  });

  final int version;
  final String event;
  final String occurredAt;
}

/// Immutable estimate and request facts from one travel request revision.
/// Monetary values remain their exact server-provided decimal strings.
class TravelRequestRevision {
  const TravelRequestRevision({
    required this.revision,
    required this.revisionKind,
    this.branchId,
    this.projectId,
    this.costCenterId,
    required this.destination,
    required this.businessPurpose,
    required this.departureOn,
    required this.returnOn,
    required this.estimatedAmount,
    required this.estimatedCurrency,
    required this.createdAt,
  });

  final int revision;
  final String revisionKind;
  final String? branchId;
  final String? projectId;
  final String? costCenterId;
  final String destination;
  final String businessPurpose;
  final String departureOn;
  final String returnOn;
  final String? estimatedAmount;
  final String? estimatedCurrency;
  final String createdAt;
}

class TravelRequestDetail {
  const TravelRequestDetail({
    required this.request,
    required this.approvalSteps,
    required this.events,
    required this.capabilities,
    this.revisions = const [],
  });

  final TravelRequestRecord request;
  final List<TravelRequestApprovalStep> approvalSteps;
  final List<TravelRequestEvent> events;
  final TravelRequestCapabilities capabilities;
  final List<TravelRequestRevision> revisions;
}
