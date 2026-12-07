import 'package:flutter/foundation.dart';

/// A budget subtotal for one currency. Staffing plan amounts are planning
/// inputs; subtotals in different currencies must stay separate.
@immutable
class StaffingPlanBudgetTotal {
  const StaffingPlanBudgetTotal({required this.currency, required this.amount});

  final String currency;
  final String amount;
}

@immutable
class StaffingPlanLine {
  const StaffingPlanLine({
    required this.id,
    required this.departmentId,
    required this.plannedHeadcount,
    required this.budgetAmount,
    required this.budgetCurrency,
    required this.version,
    this.jobTitleId,
    this.needNote,
    this.canManage = false,
    this.createdAt,
    this.updatedAt,
  });

  final String id;
  final String departmentId;
  final String? jobTitleId;
  final int plannedHeadcount;
  final String budgetAmount;
  final String budgetCurrency;
  final String? needNote;
  final int version;
  final bool canManage;
  final String? createdAt;
  final String? updatedAt;
}

@immutable
class StaffingPlan {
  const StaffingPlan({
    required this.id,
    required this.companyId,
    required this.periodStart,
    required this.periodEnd,
    required this.status,
    required this.version,
    required this.createdAt,
    required this.updatedAt,
    required this.lineCount,
    required this.plannedHeadcount,
    required this.budgetsByCurrency,
    this.lines = const [],
    this.canEditPlan = false,
    this.canArchive = false,
    this.canCreateLine = false,
  });

  final String id;
  final String companyId;
  final String periodStart;
  final String periodEnd;
  final String status;
  final int version;
  final String createdAt;
  final String updatedAt;
  final int lineCount;
  final int plannedHeadcount;
  final List<StaffingPlanBudgetTotal> budgetsByCurrency;
  final List<StaffingPlanLine> lines;
  final bool canEditPlan;
  final bool canArchive;
  final bool canCreateLine;

  bool get isDraft => status == 'draft';
}

@immutable
class StaffingPlanListResult {
  const StaffingPlanListResult({
    required this.plans,
    required this.canCreate,
    required this.limit,
    required this.offset,
  });

  final List<StaffingPlan> plans;
  final bool canCreate;
  final int limit;
  final int offset;
}

@immutable
class StaffingPlanDetailResult {
  const StaffingPlanDetailResult({required this.plan});

  final StaffingPlan plan;
}

@immutable
class StaffingPlanLineInput {
  const StaffingPlanLineInput({
    required this.departmentId,
    required this.plannedHeadcount,
    required this.budgetAmount,
    required this.budgetCurrency,
    this.jobTitleId,
    this.needNote,
  });

  final String departmentId;
  final String? jobTitleId;
  final int plannedHeadcount;
  final String budgetAmount;
  final String budgetCurrency;
  final String? needNote;
}

/// Transport-independent desktop contract for the frozen F08 v1 API.
///
/// The backend adapter owns JSON decoding and HTTP details. Mutations accept an
/// operation ID; plan and line mutations use the expected plan version.
abstract interface class StaffingPlanClient {
  Future<StaffingPlanListResult> listPlans({
    required String token,
    required String companyId,
    String? periodStart,
    String? periodEnd,
    String? status,
    int limit = 100,
    int offset = 0,
  });

  Future<StaffingPlanDetailResult> getPlan({
    required String token,
    required String companyId,
    required String planId,
  });

  Future<StaffingPlanDetailResult> createPlan({
    required String token,
    required String companyId,
    required String operationId,
    required String periodStart,
    required String periodEnd,
  });

  Future<StaffingPlanDetailResult> updatePlan({
    required String token,
    required String companyId,
    required String planId,
    required int expectedVersion,
    required String operationId,
    required String periodStart,
    required String periodEnd,
  });

  Future<StaffingPlanDetailResult> createLine({
    required String token,
    required String companyId,
    required String planId,
    required int expectedPlanVersion,
    required String operationId,
    required StaffingPlanLineInput input,
  });

  Future<StaffingPlanDetailResult> updateLine({
    required String token,
    required String companyId,
    required String planId,
    required String lineId,
    required int expectedPlanVersion,
    required String operationId,
    required StaffingPlanLineInput input,
  });

  Future<StaffingPlanDetailResult> archivePlan({
    required String token,
    required String companyId,
    required String planId,
    required int expectedVersion,
    required String operationId,
  });
}

