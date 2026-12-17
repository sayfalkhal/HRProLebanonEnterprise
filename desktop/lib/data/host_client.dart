import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'branch_record.dart';

enum ApiFailure {
  unavailable,
  invalidCredentials,
  unauthorized,
  rateLimited,
  forbidden,
  conflict,
}

class HostError implements Exception {
  const HostError(this.reason, {this.code, this.scheduleOverlap});
  final ApiFailure reason;
  final String? code;
  final ({String date, String start, String end})? scheduleOverlap;
}

String? _expenseClaimLimitErrorCode(Object? value) {
  const codes = {
    'expense_claim_limit_exceeded',
    'expense_claim_limit_setup_required',
    'expense_claim_limit_ambiguous',
  };
  return value is String && codes.contains(value) ? value : null;
}

bool _isExpenseClaimTransitionRequest(String method, String path) =>
    method == 'POST' &&
    RegExp(
      r'^/v1/companies/[^/]+/employees/[^/]+/expense-claims/[^/]+/(?:submit|resubmit)$',
    ).hasMatch(path);

class Company {
  const Company(
    this.id,
    this.code,
    this.names, {
    this.version = 1,
    this.canManage = false,
    this.canManageEmployees = false,
    this.canReadSensitive = false,
    this.profile = const {},
    this.canReadOrganization = false,
  });
  final int version;
  final bool canManage;
  final bool canManageEmployees;
  final bool canReadSensitive;
  final bool canReadOrganization;
  final Map<String, String> profile;
  static const profileKeys = [
    'tax_number',
    'registration_number',
    'nssf_number',
    'address',
    'phone',
    'currency',
  ];
  final String id;
  final String code;
  final Map<String, String> names;

  factory Company.fromJson(Map<String, dynamic> row) => Company(
    row['id'] as String,
    row['code'] as String,
    {
      for (final locale in ['ar', 'en', 'fr'])
        locale: row['name_$locale'] as String,
    },
    version: row['version'] as int? ?? 1,
    canManage: row['can_manage'] == true,
    canManageEmployees: row['can_manage_employees'] == true,
    canReadSensitive: row['can_read_sensitive'] == true,
    canReadOrganization:
        row['can_read_organization'] == true ||
        row['can_manage_organization'] == true,
    profile: {
      for (final key in profileKeys)
        key: row[key] as String? ?? (key == 'currency' ? 'LBP' : ''),
    },
  );

  String name(String locale) => names[locale] ?? names['en'] ?? code;
}

typedef AttendancePunchPage = ({
  List<Map<String, dynamic>> events,
  int limit,
  int offset,
  bool hasMore,
  int? nextOffset,
});

class TravelReviewQueueRecord {
  const TravelReviewQueueRecord({
    required this.id,
    required this.employeeId,
    required this.branchId,
    required this.destination,
    required this.businessPurpose,
    required this.departureOn,
    required this.returnOn,
    required this.estimatedAmount,
    required this.estimatedCurrency,
    required this.version,
    required this.currentStep,
  });

  final String id, employeeId, destination, businessPurpose;
  final String departureOn, returnOn;
  final String? branchId, estimatedAmount, estimatedCurrency;
  final int version, currentStep;

  factory TravelReviewQueueRecord.fromJson(Map<String, dynamic> json) =>
      TravelReviewQueueRecord(
        id: json['id'] as String,
        employeeId: json['employee_id'] as String,
        branchId: json['branch_id'] as String?,
        destination: json['destination'] as String,
        businessPurpose: json['business_purpose'] as String,
        departureOn: json['departure_on'] as String,
        returnOn: json['return_on'] as String,
        estimatedAmount: json['estimated_amount'] as String?,
        estimatedCurrency: json['estimated_currency'] as String?,
        version: json['version'] as int,
        currentStep: json['current_step'] as int,
      );
}

class TravelReviewQueueResult {
  const TravelReviewQueueResult({
    required this.requests,
    required this.canReview,
  });

  final List<TravelReviewQueueRecord> requests;
  final bool canReview;

  factory TravelReviewQueueResult.fromJson(Map<String, dynamic> json) =>
      TravelReviewQueueResult(
        requests: (json['requests'] as List)
            .map(
              (row) => TravelReviewQueueRecord.fromJson(
                Map<String, dynamic>.from(row as Map),
              ),
            )
            .toList(),
        canReview: Map<String, dynamic>.from(json['capabilities'] as Map)
                ['can_review'] ==
            true,
      );
}

typedef ReportsCatalogResult = ({
  bool canReadAttendance,
  bool canReadPayroll,
});

class TrainingCatalogCapabilities {
  const TrainingCatalogCapabilities({
    required this.canRead,
    required this.canManage,
    this.canManageCompany = false,
    required this.canEnroll,
    required this.canRecordAttendance,
    required this.canReview,
    required this.canExport,
  });

  final bool canRead, canManage, canManageCompany, canEnroll, canRecordAttendance, canReview, canExport;

  factory TrainingCatalogCapabilities.fromJson(Map<String, dynamic> json) =>
      TrainingCatalogCapabilities(
        canRead: json['can_read'] == true,
        canManage: json['can_manage'] == true,
        canManageCompany: json['can_manage_company'] == true,
        canEnroll: json['can_enroll'] == true,
        canRecordAttendance: json['can_record_attendance'] == true,
        canReview: json['can_review'] == true,
        canExport: json['can_export'] == true,
      );
}

class TrainingProviderRecord {
  const TrainingProviderRecord({
    required this.id,
    required this.nameAr,
    required this.nameEn,
    required this.nameFr,
    required this.status,
    required this.version,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id, nameAr, nameEn, nameFr, status, createdAt, updatedAt;
  final int version;

  factory TrainingProviderRecord.fromJson(Map<String, dynamic> json) =>
      TrainingProviderRecord(
        id: json['id'] as String,
        nameAr: json['name_ar'] as String,
        nameEn: json['name_en'] as String,
        nameFr: json['name_fr'] as String,
        status: json['status'] as String,
        version: json['version'] as int,
        createdAt: json['created_at'] as String,
        updatedAt: json['updated_at'] as String,
      );

  String name(String locale) => switch (locale) {
    'ar' => nameAr,
    'fr' => nameFr,
    _ => nameEn,
  };
}

class TrainingCourseRecord {
  const TrainingCourseRecord({
    required this.id,
    required this.providerId,
    required this.code,
    required this.nameAr,
    required this.nameEn,
    required this.nameFr,
    required this.descriptionAr,
    required this.descriptionEn,
    required this.descriptionFr,
    this.trainingType,
    required this.status,
    required this.version,
    required this.createdAt,
    required this.updatedAt,
    this.canSetType = false,
  });

  final String id, nameAr, nameEn, nameFr, status, createdAt, updatedAt;
  final String? providerId, code, descriptionAr, descriptionEn, descriptionFr;
  final TrainingCourseType? trainingType;
  final int version;
  final bool canSetType;

  factory TrainingCourseRecord.fromJson(Map<String, dynamic> json) =>
      TrainingCourseRecord(
        id: json['id'] as String,
        providerId: json['provider_id'] as String?,
        code: json['code'] as String?,
        nameAr: json['name_ar'] as String,
        nameEn: json['name_en'] as String,
        nameFr: json['name_fr'] as String,
        descriptionAr: json['description_ar'] as String?,
        descriptionEn: json['description_en'] as String?,
        descriptionFr: json['description_fr'] as String?,
        trainingType: json['training_type'] == null
            ? null
            : TrainingCourseType.values.byName(json['training_type'] as String),
        canSetType: json['can_set_type'] == true,
        status: json['status'] as String,
        version: json['version'] as int,
        createdAt: json['created_at'] as String,
        updatedAt: json['updated_at'] as String,
      );

  String name(String locale) => switch (locale) {
    'ar' => nameAr,
    'fr' => nameFr,
    _ => nameEn,
  };
}

class TrainingInstructorRecord {
  const TrainingInstructorRecord({
    required this.id,
    required this.providerId,
    required this.nameAr,
    required this.nameEn,
    required this.nameFr,
    required this.status,
    required this.version,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id, nameAr, nameEn, nameFr, status, createdAt, updatedAt;
  final String? providerId;
  final int version;

  factory TrainingInstructorRecord.fromJson(Map<String, dynamic> json) =>
      TrainingInstructorRecord(
        id: json['id'] as String,
        providerId: json['provider_id'] as String?,
        nameAr: json['name_ar'] as String,
        nameEn: json['name_en'] as String,
        nameFr: json['name_fr'] as String,
        status: json['status'] as String,
        version: json['version'] as int,
        createdAt: json['created_at'] as String,
        updatedAt: json['updated_at'] as String,
      );

  String name(String locale) => switch (locale) {
    'ar' => nameAr,
    'fr' => nameFr,
    _ => nameEn,
  };
}

class TrainingProvidersResult {
  const TrainingProvidersResult({
    required this.providers,
    required this.capabilities,
  });

  final List<TrainingProviderRecord> providers;
  final TrainingCatalogCapabilities capabilities;
}

class TrainingCoursesResult {
  const TrainingCoursesResult({
    required this.courses,
    required this.capabilities,
  });

  final List<TrainingCourseRecord> courses;
  final TrainingCatalogCapabilities capabilities;
}

class TrainingSessionRecord {
  const TrainingSessionRecord({
    required this.id,
    required this.courseId,
    required this.branchId,
    required this.deliveryMode,
    required this.location,
    required this.startsAt,
    required this.endsAt,
    required this.capacity,
    this.trainingType,
    required this.status,
    required this.version,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id, courseId, deliveryMode, startsAt, endsAt, status;
  final String? branchId, location;
  final TrainingCourseType? trainingType;
  final int? capacity;
  final int version;
  final String createdAt, updatedAt;

  factory TrainingSessionRecord.fromJson(Map<String, dynamic> json) =>
      TrainingSessionRecord(
        id: json['id'] as String,
        courseId: json['course_id'] as String,
        branchId: json['branch_id'] as String?,
        deliveryMode: json['delivery_mode'] as String,
        location: json['location'] as String?,
        startsAt: json['starts_at'] as String,
        endsAt: json['ends_at'] as String,
        capacity: json['capacity'] as int?,
        trainingType: json['training_type'] == null
            ? null
            : TrainingCourseType.values.byName(json['training_type'] as String),
        status: json['status'] as String,
        version: json['version'] as int,
        createdAt: json['created_at'] as String,
        updatedAt: json['updated_at'] as String,
      );
}

class TrainingSessionsResult {
  const TrainingSessionsResult({
    required this.sessions,
    required this.capabilities,
  });

  final List<TrainingSessionRecord> sessions;
  final TrainingCatalogCapabilities capabilities;
}

enum TrainingDeliveryMode { in_person, remote, hybrid }

enum TrainingSessionStatus { draft, scheduled, cancelled, completed }

class TrainingInstructorsResult {
  const TrainingInstructorsResult({
    required this.instructors,
    required this.capabilities,
  });

  final List<TrainingInstructorRecord> instructors;
  final TrainingCatalogCapabilities capabilities;
}

enum TrainingProviderStatus { active, archived }

enum TrainingCourseStatus { draft, active, archived }

enum TrainingCourseType { internal, external, other }

enum TrainingInstructorStatus { active, archived }

class CompanyRoleDefinition {
  const CompanyRoleDefinition({
    required this.roleCode,
    required this.title,
    required this.permissions,
  });

  final String roleCode, title;
  final List<String> permissions;

  factory CompanyRoleDefinition.fromJson(Map<String, dynamic> row) =>
      CompanyRoleDefinition(
        roleCode: row['role_code'] as String,
        title: row['title'] as String,
        permissions: (row['permissions'] as List).cast<String>(),
      );
}

class RoleApprovalPolicy {
  const RoleApprovalPolicy({
    required this.branchId,
    required this.permission,
    required this.approvalLevels,
    required this.version,
  });

  final String? branchId;
  final String permission;
  final int approvalLevels, version;

  factory RoleApprovalPolicy.fromJson(Map<String, dynamic> json) =>
      RoleApprovalPolicy(
        branchId: json['branch_id'] as String?,
        permission: json['permission'] as String,
        approvalLevels: json['approval_levels'] as int,
        version: json['version'] as int,
      );
}

class RoleDelegationRecord {
  const RoleDelegationRecord({
    required this.id,
    required this.branchId,
    required this.delegatorId,
    required this.delegateId,
    required this.permissions,
    required this.startsAt,
    required this.endsAt,
    required this.revokedAt,
  });

  final String id, branchId, delegatorId, delegateId;
  final List<String> permissions;
  final String startsAt, endsAt;
  final String? revokedAt;

  factory RoleDelegationRecord.fromJson(Map<String, dynamic> json) =>
      RoleDelegationRecord(
        id: json['id'] as String,
        branchId: json['branch_id'] as String,
        delegatorId: json['delegator_id'] as String,
        delegateId: json['delegate_id'] as String,
        permissions: (json['permissions'] as List).cast<String>(),
        startsAt: json['starts_at'] as String,
        endsAt: json['ends_at'] as String,
        revokedAt: json['revoked_at'] as String?,
      );
}

class RoleChangeRequestRecord {
  const RoleChangeRequestRecord({
    required this.id,
    required this.requestId,
    required this.branchId,
    required this.memberId,
    required this.requestedBy,
    required this.requestedRoles,
    required this.expectedVersion,
    required this.approvalLevels,
    required this.currentLevel,
    required this.status,
    required this.version,
    required this.createdAt,
    required this.completedAt,
  });

  final String id, requestId, memberId, status, createdAt;
  final String? branchId, requestedBy, completedAt;
  final List<String> requestedRoles;
  final int expectedVersion, approvalLevels, currentLevel, version;

  factory RoleChangeRequestRecord.fromJson(Map<String, dynamic> json) =>
      RoleChangeRequestRecord(
        id: json['id'] as String,
        requestId: json['request_id'] as String? ?? json['id'] as String,
        branchId: json['branch_id'] as String?,
        memberId: json['member_id'] as String,
        requestedBy: json['requested_by'] as String?,
        requestedRoles: (json['requested_roles'] as List).cast<String>(),
        expectedVersion: json['expected_version'] as int,
        approvalLevels: json['approval_levels'] as int,
        currentLevel: json['current_level'] as int,
        status: json['status'] as String,
        version: json['version'] as int,
        createdAt: json['created_at'] as String,
        completedAt: json['completed_at'] as String?,
      );
}

class CompanyRoleUpdateResult {
  const CompanyRoleUpdateResult({
    this.member,
    this.requestId,
    this.approvalLevels,
    this.currentLevel,
  });

  final CompanyMemberRoles? member;
  final String? requestId;
  final int? approvalLevels, currentLevel;

  bool get pending => requestId != null;
}

class BranchRoleUpdateResult {
  const BranchRoleUpdateResult({
    this.assignment,
    this.requestId,
    this.approvalLevels,
    this.currentLevel,
  });

  final BranchMemberRoleAssignment? assignment;
  final String? requestId;
  final int? approvalLevels, currentLevel;

  bool get pending => requestId != null;
}

class CompanyMemberRoles {
  const CompanyMemberRoles({
    required this.userId,
    required this.username,
    required this.disabled,
    required this.roles,
    required this.roleVersion,
  });

  final String userId, username;
  final bool disabled;
  final List<String> roles;
  final int roleVersion;

  factory CompanyMemberRoles.fromJson(Map<String, dynamic> row) =>
      CompanyMemberRoles(
        userId: row['user_id'] as String,
        username: row['username'] as String,
        disabled: row['disabled'] as bool? ?? false,
        roles: (row['roles'] as List).cast<String>(),
        roleVersion: row['role_version'] as int,
      );

  CompanyMemberRoles withRoles(List<String> nextRoles, int nextVersion) =>
      CompanyMemberRoles(
        userId: userId,
        username: username,
        disabled: disabled,
        roles: nextRoles,
        roleVersion: nextVersion,
      );
}

class BranchMemberRoleAssignment {
  const BranchMemberRoleAssignment({
    required this.userId,
    required this.username,
    required this.disabled,
    required this.roles,
    required this.version,
  });

  final String userId, username;
  final bool disabled;
  final List<String> roles;
  final int version;

  factory BranchMemberRoleAssignment.fromJson(Map<String, dynamic> row) =>
      BranchMemberRoleAssignment(
        userId: row['user_id'] as String,
        username: row['username'] as String,
        disabled: row['disabled'] as bool? ?? false,
        roles: (row['roles'] as List).cast<String>(),
        version: row['version'] as int,
      );

  BranchMemberRoleAssignment withRoles(List<String> nextRoles, int nextVersion) =>
      BranchMemberRoleAssignment(
        userId: userId,
        username: username,
        disabled: disabled,
        roles: nextRoles,
        version: nextVersion,
      );
}

typedef CompanyRoleDirectoryResult = ({
  List<CompanyRoleDefinition> roles,
  bool canManage,
});

typedef CompanyMemberDirectoryResult = ({
  List<CompanyMemberRoles> members,
  bool canManage,
});

typedef BranchRoleAssignmentsResult = ({
  String branchId,
  List<BranchMemberRoleAssignment> assignments,
  List<CompanyRoleDefinition> roles,
  bool canManage,
});

class OrganizationUnit {
  const OrganizationUnit({
    required this.id,
    required this.kind,
    required this.code,
    required this.names,
    required this.version,
    required this.depth,
    this.parentId,
    this.parentCode,
    this.branchId,
    this.branchCode,
    this.archived = false,
  });
  final String id, kind, code;
  final Map<String, String> names;
  final int version, depth;
  final String? parentId, parentCode, branchId, branchCode;
  final bool archived;
  factory OrganizationUnit.fromJson(Map<String, dynamic> row) =>
      OrganizationUnit(
        id: row['id'] as String,
        kind: row['kind'] as String,
        code: row['code'] as String,
        names: {
          for (final lang in ['ar', 'en', 'fr'])
            lang: row['name_$lang'] as String,
        },
        version: row['version'] as int,
        depth: row['depth'] as int? ?? 0,
        parentId: row['parent_id'] as String?,
        parentCode: row['parent_code'] as String?,
        branchId: row['branch_id'] as String?,
        branchCode: row['branch_code'] as String?,
        archived: row['archived'] as bool? ?? false,
      );
  String name(String locale) => names[locale] ?? names['en'] ?? code;
}

class EmployeeRecord {
  const EmployeeRecord({
    required this.id,
    required this.employeeNo,
    required this.status,
    required this.hireDate,
    required this.version,
    this.branchId,
    this.organizationUnitId,
    this.personal,
    this.canManage = false,
    this.canReadSensitive = false,
    this.jobTitleAssignment,
    this.gradeAssignment,
    this.employmentTypeAssignment,
  });
  final String id, employeeNo, status, hireDate;
  final int version;
  final String? branchId, organizationUnitId;
  final Map<String, dynamic>? personal;
  final bool canManage, canReadSensitive;
  final JobTitleAssignment? jobTitleAssignment;
  final GradeAssignment? gradeAssignment;
  final EmploymentTypeAssignment? employmentTypeAssignment;

  factory EmployeeRecord.fromJson(Map<String, dynamic> row) => EmployeeRecord(
    id: row['id'] as String,
    employeeNo: row['employee_no'] as String,
    status: row['status'] as String,
    hireDate: row['hire_date'] as String,
    version: row['version'] as int,
    branchId: row['branch_id'] as String?,
    organizationUnitId: row['organization_unit_id'] as String?,
    personal: row['personal'] as Map<String, dynamic>?,
    canManage: row['can_manage'] == true,
    canReadSensitive: row['can_read_sensitive'] == true,
    jobTitleAssignment: row['job_title_assignment'] == null
        ? null
        : JobTitleAssignment.fromJson(
            Map<String, dynamic>.from(row['job_title_assignment'] as Map),
          ),
    gradeAssignment: row['grade_assignment'] == null
        ? null
        : GradeAssignment.fromJson(
            Map<String, dynamic>.from(row['grade_assignment'] as Map),
          ),
    employmentTypeAssignment: row['employment_type_assignment'] == null
        ? null
        : EmploymentTypeAssignment.fromJson(
            Map<String, dynamic>.from(
              row['employment_type_assignment'] as Map,
            ),
          ),
  );
}

class EmployeeBatchRowResult {
  const EmployeeBatchRowResult({
    required this.rowIndex,
    required this.status,
    this.outcome,
    this.employeeId,
    this.errorCode,
  });

  final int rowIndex;
  final String status;
  final String? outcome;
  final String? employeeId;
  final String? errorCode;

  String get effectiveStatus {
    if (status == 'replayed' && outcome != null) return outcome!;
    return switch (errorCode) {
      'employee_conflict' => 'conflict',
      'invalid_employee' => 'invalid',
      _ => status,
    };
  }

  factory EmployeeBatchRowResult.fromJson(Map<String, dynamic> json) {
    final rowIndex = json['row_index'];
    final status = json['status'];
    final outcome = json['outcome'];
    final employeeId = json['employee_id'];
    final errorCode = json['error'];
    if (rowIndex is! int ||
        status is! String ||
        (outcome != null && outcome is! String) ||
        (employeeId != null && employeeId is! String) ||
        (errorCode != null && errorCode is! String)) {
      throw const FormatException('employee_batch_result_invalid');
    }
    return EmployeeBatchRowResult(
      rowIndex: rowIndex,
      status: status,
      outcome: outcome as String?,
      employeeId: employeeId as String?,
      errorCode: errorCode as String?,
    );
  }
}

class JobTitleRecord {
  const JobTitleRecord({
    required this.id,
    required this.companyId,
    required this.code,
    required this.names,
    required this.version,
    required this.archived,
  });

  final String id, companyId, code;
  final Map<String, String> names;
  final int version;
  final bool archived;

  String name(String locale) => names[locale] ?? names['en'] ?? code;

  factory JobTitleRecord.fromJson(Map<String, dynamic> row) =>
      JobTitleRecord(
        id: row['id'] as String,
        companyId: row['company_id'] as String,
        code: row['code'] as String,
        names: {
          for (final lang in ['ar', 'en', 'fr'])
            if (row['name_$lang'] is String &&
                (row['name_$lang'] as String).isNotEmpty)
              lang: row['name_$lang'] as String,
        },
        version: row['version'] as int,
        archived: row['archived'] as bool? ?? false,
      );
}

typedef JobTitleDirectoryResult = ({
  List<JobTitleRecord> items,
  bool canManage,
});

class GradeRecord {
  const GradeRecord({
    required this.id,
    required this.companyId,
    required this.code,
    required this.names,
    required this.version,
    required this.archived,
  });

  final String id, companyId, code;
  final Map<String, String> names;
  final int version;
  final bool archived;

  String name(String locale) => names[locale] ?? names['en'] ?? code;

  factory GradeRecord.fromJson(Map<String, dynamic> row) => GradeRecord(
    id: row['id'] as String,
    companyId: row['company_id'] as String,
    code: row['code'] as String,
    names: {
      for (final lang in ['ar', 'en', 'fr'])
        if (row['name_$lang'] is String &&
            (row['name_$lang'] as String).isNotEmpty)
          lang: row['name_$lang'] as String,
    },
    version: row['version'] as int,
    archived: row['archived'] as bool? ?? false,
  );
}

typedef GradeDirectoryResult = ({List<GradeRecord> items, bool canManage});

class EmploymentTypeRecord {
  const EmploymentTypeRecord({
    required this.id,
    required this.companyId,
    required this.code,
    required this.classification,
    required this.names,
    required this.version,
    required this.archived,
  });

  final String id, companyId, code, classification;
  final Map<String, String> names;
  final int version;
  final bool archived;

  String name(String locale) => names[locale] ?? names['en'] ?? code;

  factory EmploymentTypeRecord.fromJson(Map<String, dynamic> row) =>
      EmploymentTypeRecord(
        id: row['id'] as String,
        companyId: row['company_id'] as String,
        code: row['code'] as String,
        classification: row['classification'] as String,
        names: {
          for (final lang in ['ar', 'en', 'fr'])
            if (row['name_$lang'] is String &&
                (row['name_$lang'] as String).isNotEmpty)
              lang: row['name_$lang'] as String,
        },
        version: row['version'] as int,
        archived: row['archived'] as bool? ?? false,
      );
}

typedef EmploymentTypeDirectoryResult = ({
  List<EmploymentTypeRecord> items,
  bool canManage,
});

class EmploymentTypeAssignment {
  const EmploymentTypeAssignment({
    required this.id,
    required this.employmentTypeId,
    required this.code,
    required this.classification,
    required this.effectiveFrom,
    this.createdAt,
    required this.employeeVersion,
    required this.names,
  });

  final String id, employmentTypeId, code, classification, effectiveFrom;
  final String? createdAt;
  final int employeeVersion;
  final Map<String, String> names;

  String name(String locale) => names[locale] ?? names['en'] ?? code;

  factory EmploymentTypeAssignment.fromJson(Map<String, dynamic> row) =>
      EmploymentTypeAssignment(
        id: row['id'] as String,
        employmentTypeId: row['employment_type_id'] as String,
        code: row['code'] as String,
        classification: row['classification'] as String,
        effectiveFrom: row['effective_from'] as String,
        createdAt: row['created_at'] as String?,
        employeeVersion: row['employee_version'] as int,
        names: {
          for (final lang in ['ar', 'en', 'fr'])
            if (row['name_$lang'] is String &&
                (row['name_$lang'] as String).isNotEmpty)
              lang: row['name_$lang'] as String,
        },
      );
}

/// Company-scoped employee group metadata used by group membership workflows.
class EmployeeGroupRecord {
  const EmployeeGroupRecord({
    required this.id,
    required this.companyId,
    required this.code,
    required this.names,
    required this.version,
    required this.archived,
  });

  final String id, companyId, code;
  final Map<String, String> names;
  final int version;
  final bool archived;

  String name(String locale) => names[locale] ?? names['en'] ?? code;

  factory EmployeeGroupRecord.fromJson(Map<String, dynamic> row) =>
      EmployeeGroupRecord(
        id: row['id'] as String,
        companyId: row['company_id'] as String? ?? '',
        code: row['code'] as String,
        names: {
          for (final lang in ['ar', 'en', 'fr'])
            if (row['name_$lang'] is String &&
                (row['name_$lang'] as String).isNotEmpty)
              lang: row['name_$lang'] as String,
        },
        version: row['version'] as int? ?? 1,
        archived: row['archived'] == true || row['archived_at'] != null,
      );
}

typedef EmployeeGroupDirectoryResult = ({
  List<EmployeeGroupRecord> items,
  bool canManage,
});

class EmployeeGroupAssignment {
  const EmployeeGroupAssignment({
    required this.id,
    required this.employeeGroupId,
    required this.code,
    required this.names,
    required this.membershipActive,
    required this.effectiveFrom,
    required this.employeeVersion,
  });

  final String id, employeeGroupId, code, effectiveFrom;
  final Map<String, String> names;
  final bool membershipActive;
  final int employeeVersion;

  String name(String locale) => names[locale] ?? names['en'] ?? code;

  factory EmployeeGroupAssignment.fromJson(Map<String, dynamic> row) =>
      EmployeeGroupAssignment(
        id: row['id'] as String,
        employeeGroupId: row['employee_group_id'] as String,
        code: row['code'] as String,
        names: {
          for (final lang in ['ar', 'en', 'fr'])
            if (row['name_$lang'] is String &&
                (row['name_$lang'] as String).isNotEmpty)
              lang: row['name_$lang'] as String,
        },
        membershipActive: row['membership_active'] as bool,
        effectiveFrom: row['effective_from'] as String,
        employeeVersion: row['employee_version'] as int,
      );
}

class GradeAssignment {
  const GradeAssignment({
    required this.gradeId,
    required this.effectiveFrom,
    this.createdAt,
    required this.employeeVersion,
    required this.code,
    required this.names,
  });

  final String gradeId, effectiveFrom, code;
  final String? createdAt;
  final int employeeVersion;
  final Map<String, String> names;

  String name(String locale) => names[locale] ?? names['en'] ?? code;

  factory GradeAssignment.fromJson(Map<String, dynamic> row) =>
      GradeAssignment(
        gradeId: row['grade_id'] as String,
        effectiveFrom: row['effective_from'] as String,
        createdAt: row['created_at'] as String?,
        employeeVersion: row['employee_version'] as int,
        code: row['code'] as String,
        names: {
          for (final lang in ['ar', 'en', 'fr'])
            if (row['name_$lang'] is String &&
                (row['name_$lang'] as String).isNotEmpty)
              lang: row['name_$lang'] as String,
        },
      );
}

class JobTitleAssignment {
  const JobTitleAssignment({
    required this.jobTitleId,
    required this.effectiveFrom,
    this.createdAt,
    required this.employeeVersion,
    required this.names,
  });

  final String jobTitleId, effectiveFrom;
  final String? createdAt;
  final int employeeVersion;
  final Map<String, String> names;

  String name(String locale) => names[locale] ?? names['en'] ?? jobTitleId;

  factory JobTitleAssignment.fromJson(Map<String, dynamic> row) =>
      JobTitleAssignment(
        jobTitleId: row['job_title_id'] as String,
        effectiveFrom: row['effective_from'] as String,
        createdAt: row['created_at'] as String?,
        employeeVersion: row['employee_version'] as int,
        names: {
          for (final lang in ['ar', 'en', 'fr'])
            if (row['name_$lang'] is String &&
                (row['name_$lang'] as String).isNotEmpty)
              lang: row['name_$lang'] as String,
        },
      );
}

typedef EmployeeDirectoryResult = ({
  List<EmployeeRecord> items,
  List<BranchRecord> branches,
  List<OrganizationUnit> organizationUnits,
  Map<String, EmployeeBranchCapabilities> branchCapabilities,
  bool canManage,
  bool canReadSensitive,
  bool canCorrectOrganizationLink,
});

typedef EmployeeExpenseClaimsDirectory = ({
  List<Map<String, dynamic>> claims,
  bool canRead,
  bool canCreateDraft,
  bool canReviseDraft,
  bool canWithdrawDraft,
  bool canSubmit,
  bool canReview,
});

final class ExpenseClaimCategoryChoice {
  const ExpenseClaimCategoryChoice({
    required this.id,
    required this.code,
    required this.labelAr,
    required this.labelEn,
    required this.labelFr,
  });

  final String id;
  final String code;
  final String labelAr;
  final String labelEn;
  final String labelFr;

  String label(String locale) => switch (locale) {
    'ar' => labelAr,
    'fr' => labelFr,
    _ => labelEn,
  };
}

typedef ExpenseClaimCategoryChoices = ({
  List<ExpenseClaimCategoryChoice> choices,
  bool canReadChoices,
  bool canConfigure,
});

typedef ExpenseClaimCurrencyChoices = ({
  List<String> choices,
  bool canReadChoices,
  bool canConfigure,
});

class MyExpenseClaimsResult {
  const MyExpenseClaimsResult({
    required this.claims,
    required this.capabilities,
    this.employeeVersion,
  });

  final List<Map<String, dynamic>> claims;
  final Map<String, dynamic> capabilities;
  final int? employeeVersion;

  factory MyExpenseClaimsResult.fromJson(Map<String, dynamic> json) {
    final rawClaims = json['claims'];
    final rawCapabilities = json['capabilities'];
    final rawEmployeeVersion = json['employee_version'];
    if (rawClaims is! List || rawCapabilities is! Map ||
        (rawEmployeeVersion != null && rawEmployeeVersion is! int)) {
      throw const FormatException('Invalid self-service expense claims response');
    }
    return MyExpenseClaimsResult(
      claims: [
        for (final value in rawClaims)
          _myExpenseClaimMetadata(value as Map),
      ],
      capabilities: _myExpenseClaimCapabilities(rawCapabilities),
      employeeVersion: rawEmployeeVersion as int?,
    );
  }
}

Map<String, dynamic> _myExpenseClaimCapabilities(Map source) {
  const fields = [
    'can_read',
    'can_create_draft',
    'can_revise_draft',
    'can_withdraw_draft',
    'can_submit',
    'can_review',
    'can_resubmit',
    'can_correct',
  ];
  return {
    for (final field in fields)
      if (source[field] is bool) field: source[field],
  };
}

class MyExpenseClaimChoices {
  const MyExpenseClaimChoices({
    required this.categories,
    required this.currencies,
    required this.canReadChoices,
  });

  final List<ExpenseClaimCategoryChoice> categories;
  final List<String> currencies;
  final bool canReadChoices;
}

Map<String, dynamic> _myExpenseClaimMetadata(Map source) {
  final row = Map<String, dynamic>.from(source);
  const fields = ['id', 'status', 'version', 'current_revision', 'created_at', 'updated_at'];
  return {
    for (final field in fields)
      if (row.containsKey(field)) field: row[field],
  };
}

Map<String, dynamic> _myExpenseClaimDetail(Map source) {
  final row = Map<String, dynamic>.from(source);
  const headerFields = [
    'id', 'status', 'version', 'current_revision', 'created_at', 'updated_at',
  ];
  const revisionFields = [
    'revision', 'incurred_on', 'amount', 'currency', 'category_id',
    'project_reference', 'cost_center_id', 'purpose', 'created_at',
  ];
  const historyFields = ['version', 'event', 'created_at'];
  const cycleFields = ['cycle', 'revision', 'status', 'limit', 'steps'];
  const limitFields = [
    'kind', 'amount', 'match_kind', 'effective_on',
  ];
  const stepFields = ['step_number', 'decision', 'reason', 'decided_at'];
  final rawClaim = row['claim'];
  final rawRevisions = row['revisions'];
  final rawHistory = row['history'];
  final rawCycles = row['review_cycles'];
  final rawCapabilities = row['capabilities'];
  if (rawClaim is! Map || rawRevisions is! List || rawHistory is! List ||
      rawCycles is! List || rawCapabilities is! Map) {
    throw const FormatException('Invalid self-service expense claim detail');
  }
  return {
    'claim': _pickFields(Map<String, dynamic>.from(rawClaim), headerFields),
    'revisions': [
      for (final value in rawRevisions)
        _pickFields(Map<String, dynamic>.from(value as Map), revisionFields),
    ],
    'history': [
      for (final value in rawHistory)
        _pickFields(Map<String, dynamic>.from(value as Map), historyFields),
    ],
    'review_cycles': [
      for (final value in rawCycles)
        if (value is Map)
          () {
            final cycle = Map<String, dynamic>.from(value);
            final limit = cycle['limit'];
            final steps = cycle['steps'];
            return {
              ..._pickFields(cycle, cycleFields),
              if (limit is Map)
                'limit': _pickFields(Map<String, dynamic>.from(limit), limitFields),
              if (steps is List)
                'steps': [
                  for (final step in steps)
                    if (step is Map)
                      _pickFields(Map<String, dynamic>.from(step), stepFields),
                ],
            };
          }(),
    ],
    'capabilities': _myExpenseClaimCapabilities(rawCapabilities),
  };
}

Map<String, dynamic> _pickFields(
  Map<String, dynamic> source,
  List<String> fields,
) => {
  for (final field in fields)
    if (source.containsKey(field)) field: source[field],
};

Map<String, dynamic> _expenseClaimMetadata(Map source) {
  final row = Map<String, dynamic>.from(source);
  const fields = [
    'id',
    'status',
    'version',
    'current_revision',
    'branch_id_at_submission',
    'submitted_by',
    'created_at',
    'updated_at',
  ];
  return {
    for (final field in fields)
      if (row.containsKey(field)) field: row[field],
  };
}

Map<String, dynamic> _expenseClaimMutationReceipt(Map source) {
  final row = Map<String, dynamic>.from(source);
  const fields = ['id', 'status', 'version', 'revision'];
  return {
    for (final field in fields)
      if (row.containsKey(field)) field: row[field],
  };
}

class EmployeeOrganizationLinkCorrectionCandidate {
  const EmployeeOrganizationLinkCorrectionCandidate({
    required this.employeeId,
    required this.employeeNo,
    required this.employeeVersion,
    required this.branchId,
    required this.organizationUnitId,
    required this.organizationUnitCode,
    required this.organizationUnitNames,
  });

  final String employeeId, employeeNo, organizationUnitId;
  final String? branchId;
  final String organizationUnitCode;
  final int employeeVersion;
  final Map<String, String> organizationUnitNames;

  String organizationUnitName(String locale) =>
      organizationUnitNames[locale] ??
      organizationUnitNames['en'] ??
      organizationUnitCode;

  factory EmployeeOrganizationLinkCorrectionCandidate.fromJson(
    Map<String, dynamic> row,
  ) => EmployeeOrganizationLinkCorrectionCandidate(
    employeeId: row['employee_id'] as String,
    employeeNo: row['employee_no'] as String,
    employeeVersion: row['employee_version'] as int,
    branchId: row['branch_id'] as String?,
    organizationUnitId: row['organization_unit_id'] as String,
    organizationUnitCode: row['organization_unit_code'] as String,
    organizationUnitNames: {
      for (final lang in ['ar', 'en', 'fr'])
        if (row['organization_unit_name_$lang'] is String)
          lang: row['organization_unit_name_$lang'] as String,
    },
  );
}

typedef EmployeeOrganizationLinkCorrectionPage = ({
  List<EmployeeOrganizationLinkCorrectionCandidate> items,
  String? nextCursor,
});

typedef EmployeeBranchCapabilities = ({
  bool canManageEmployees,
  bool canReadSensitive,
  bool canCreateEmployee,
});

typedef AttendanceQueuePage = ({
  List<Map<String, dynamic>> items,
  int page,
  int pageSize,
  int total,
  int totalPages,
  String? branchId,
});

class CompanyDashboard {
  const CompanyDashboard({
    required this.employees,
    required this.branches,
    required this.organizationUnits,
    required this.canReadEmployees,
    required this.canReadBranches,
    required this.canReadOrganization,
  });

  final Map<String, int>? employees;
  final int? branches;
  final Map<String, int>? organizationUnits;
  final bool canReadEmployees;
  final bool canReadBranches;
  final bool canReadOrganization;

  factory CompanyDashboard.fromJson(Map<String, dynamic> row) {
    final permissions = row['permissions'] as Map<String, dynamic>;
    return CompanyDashboard(
      employees: _countMap(row['employees']),
      branches: row['branches'] as int?,
      organizationUnits: _countMap(row['organization_units']),
      canReadEmployees: permissions['employees'] == true,
      canReadBranches: permissions['branches'] == true,
      canReadOrganization: permissions['organization'] == true,
    );
  }
}

Map<String, int>? _countMap(Object? value) {
  if (value is! Map) return null;
  return {
    for (final entry in value.entries)
      if (entry.key is String && entry.value is int)
        entry.key as String: entry.value as int,
  };
}

typedef OrganizationDirectoryResult = ({
  List<OrganizationUnit> items,
  List<BranchRecord> branches,
  bool canManage,
});
typedef CompanyDirectoryResult = ({List<Company> items, bool canCreate});

class HostClient {
  HostClient(this.base, this.client, {required this.allowLoopbackHttp}) {
    if (base.userInfo.isNotEmpty ||
        base.host.isEmpty ||
        base.hasQuery ||
        base.hasFragment ||
        (base.scheme != 'https' &&
            !(allowLoopbackHttp &&
                base.scheme == 'http' &&
                base.host == '127.0.0.1'))) {
      throw ArgumentError(
        'A valid HTTPS host or an explicit loopback development host is required',
      );
    }
  }
  final Uri base;
  final http.Client client;
  final bool allowLoopbackHttp;

  Future<AttendancePunchPage> attendancePunches(
    String token,
    String company, {
    required String from,
    required String to,
    String? employeeId,
    int limit = 10000,
    int offset = 0,
  }) async {
    if (limit < 1 || limit > 10000 || offset < 0 || offset > 100000) {
      throw ArgumentError('Attendance punch pagination is out of range.');
    }
    final body = await _request(
      'GET',
      '/v1/companies/$company/attendance/punches',
      token: token,
      queryParameters: {
        'from': from,
        'to': to,
        'employee': ?employeeId,
        'limit': '$limit',
        'offset': '$offset',
      },
    );
    final events = (body['events'] as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
    final responseLimit = body['limit'];
    final responseOffset = body['offset'];
    final hasMore = body['has_more'];
    final rawNextOffset = body['next_offset'];
    if (responseLimit != limit ||
        responseOffset != offset ||
        hasMore is! bool ||
        (rawNextOffset != null && rawNextOffset is! int) ||
        events.length > limit) {
      throw const FormatException('Invalid attendance punch page.');
    }
    final nextOffset = rawNextOffset as int?;
    if ((hasMore &&
            (nextOffset != offset + events.length || events.isEmpty)) ||
        (!hasMore && nextOffset != null)) {
      throw const FormatException('Invalid attendance punch continuation.');
    }
    return (
      events: events,
      limit: limit,
      offset: offset,
      hasMore: hasMore,
      nextOffset: nextOffset,
    );
  }

  Future<Map<String, dynamic>> attendanceReport(
    String token,
    String company, {
    required String employeeId,
    required String from,
    required String to,
  }) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/attendance/reports',
      token: token,
      queryParameters: {'employee': employeeId, 'from': from, 'to': to},
    );
    return Map<String, dynamic>.from(body['report'] as Map);
  }

  Future<Map<String, dynamic>> attendanceCompanyReport(
    String token,
    String company, {
    required String from,
    required String to,
    required int page,
    int pageSize = 25,
    String? branchId,
  }) async {
    final queryParameters = <String, String>{
      'from': from,
      'to': to,
      'page': '$page',
      'page_size': '$pageSize',
    };
    if (branchId != null) queryParameters['branch_id'] = branchId;
    final body = await _request(
      'GET',
      '/v1/companies/$company/attendance/reports',
      token: token,
      queryParameters: queryParameters,
    );
    return Map<String, dynamic>.from(body['report'] as Map);
  }

  Future<List<Map<String, dynamic>>> attendanceOvertimeRequests(
    String token,
    String company, {
    required String employeeId,
    required String from,
    required String to,
  }) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/attendance/overtime',
      token: token,
      queryParameters: {'employee': employeeId, 'from': from, 'to': to},
    );
    return (body['requests'] as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
  }

  Future<Map<String, dynamic>> requestAttendanceOvertime(
    String token,
    String company,
    String operation, {
    required String employeeId,
    required String workDate,
    required int requestedMinutes,
    required String reason,
  }) async {
    final body = await _request(
      'POST',
      '/v1/companies/$company/attendance/overtime',
      token: token,
      headers: {'x-operation-id': operation},
      body: {
        'employee_id': employeeId,
        'work_date': workDate,
        'requested_minutes': requestedMinutes,
        'reason': reason,
      },
    );
    return Map<String, dynamic>.from(body['request'] as Map);
  }

  Future<Map<String, dynamic>> decideAttendanceOvertime(
    String token,
    String company,
    String requestId,
    String operation, {
    required String decision,
    required int? approvedMinutes,
    required String reason,
  }) async {
    final body = await _request(
      'POST',
      '/v1/companies/$company/attendance/overtime/$requestId/decision',
      token: token,
      headers: {'x-operation-id': operation},
      body: {
        'decision': decision,
        'approved_minutes': approvedMinutes,
        'reason': reason,
      },
    );
    return Map<String, dynamic>.from(body['overtime'] as Map);
  }

  Future<AttendanceQueuePage> unmappedAttendanceEvents(
    String token,
    String company, {
    String? branchId,
    int page = 1,
    int pageSize = 50,
  }) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/attendance/unmapped',
      token: token,
      queryParameters: {
        'page': '$page',
        'page_size': '$pageSize',
        'branch_id': ?branchId,
      },
    );
    return (
      items: (body['events'] as List)
          .map((row) => Map<String, dynamic>.from(row as Map))
          .toList(),
      page: body['page'] as int,
      pageSize: body['page_size'] as int,
      total: body['total'] as int,
      totalPages: body['total_pages'] as int,
      branchId: body['branch_id'] as String?,
    );
  }

  Future<List<Map<String, dynamic>>> attendanceDevices(
    String token,
    String company,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/attendance/devices',
      token: token,
    );
    return (body['devices'] as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
  }

  Future<List<Map<String, dynamic>>> attendanceHolidays(
    String token,
    String company, {
    String? branchId,
    String? employeeId,
    String? employmentTypeId,
    String? employeeGroupId,
  }) async {
    final targets = [branchId, employeeId, employmentTypeId, employeeGroupId]
        .whereType<String>()
        .length;
    if (targets > 1) {
      throw ArgumentError('Choose one holiday applicability context.');
    }
    final body = await _request(
      'GET',
      '/v1/companies/$company/attendance/holidays',
      token: token,
      queryParameters: {
        if (branchId != null) 'branch_id': branchId,
        if (employeeId != null) 'employee_id': employeeId,
        if (employmentTypeId != null) 'employment_type_id': employmentTypeId,
        if (employeeGroupId != null) 'employee_group_id': employeeGroupId,
      },
    );
    return (body['holidays'] as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
  }

  Future<List<Map<String, dynamic>>> attendanceNightWindows(
    String token,
    String company,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/attendance/night-window',
      token: token,
    );
    return (body['night_windows'] as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
  }

  Future<Map<String, dynamic>> configureAttendanceNightWindow(
    String token,
    String company,
    String operation, {
    required String effectiveFrom,
    required String startTime,
    required String endTime,
  }) async {
    final body = await _request(
      'POST',
      '/v1/companies/$company/attendance/night-window',
      token: token,
      headers: {'x-operation-id': operation},
      body: {
        'effective_from': effectiveFrom,
        'start_time': startTime,
        'end_time': endTime,
      },
    );
    return Map<String, dynamic>.from(body['night_window'] as Map);
  }

  Future<Map<String, dynamic>> createAttendanceHoliday(
    String token,
    String company,
    String operation, {
    required String holidayOn,
    required String nameAr,
    required String nameEn,
    required String nameFr,
    required bool workRequired,
    String holidayScope = 'company',
    String sourceReference = '',
    String publicSourceScope = 'not_applicable',
    String publicDateStatus = 'not_applicable',
  }) async {
    final body = await _request(
      'POST',
      '/v1/companies/$company/attendance/holidays',
      token: token,
      headers: {'x-operation-id': operation},
      body: {
        'holiday_on': holidayOn,
        'name_ar': nameAr,
        'name_en': nameEn,
        'name_fr': nameFr,
        'work_required': workRequired,
        'holiday_scope': holidayScope,
        'source_reference': sourceReference,
        'public_source_scope': publicSourceScope,
        'public_date_status': publicDateStatus,
      },
    );
    return Map<String, dynamic>.from(body['holiday'] as Map);
  }

  Future<Map<String, dynamic>> reviewAttendanceHolidayApplicability(
    String token,
    String company,
    String holidayId,
    String operation, {
    required String applicability,
    required bool workRequired,
    required String reason,
  }) async {
    final body = await _request(
      'POST',
      '/v1/companies/$company/attendance/holidays/$holidayId/applicability',
      token: token,
      headers: {'x-operation-id': operation},
      body: {
        'applicability': applicability,
        'work_required': workRequired,
        'reason': reason,
      },
    );
    return Map<String, dynamic>.from(body['review'] as Map);
  }

  Future<Map<String, dynamic>> createAttendanceHolidayApplicabilityRule(
    String token,
    String company,
    String holidayId,
    String operation, {
    String? branchId,
    String? employeeId,
    String? employmentTypeId,
    String? employeeGroupId,
    required String effectiveFrom,
    required String applicability,
    required String reason,
  }) async {
    final targets = [branchId, employeeId, employmentTypeId, employeeGroupId]
        .whereType<String>()
        .length;
    if (targets != 1) {
      throw ArgumentError('Choose exactly one holiday applicability target.');
    }
    final body = await _request(
      'POST',
      '/v1/companies/$company/attendance/holidays/$holidayId/applicability-rules',
      token: token,
      headers: {'x-operation-id': operation},
      body: {
        if (branchId != null) 'branch_id': branchId,
        if (employeeId != null) 'employee_id': employeeId,
        if (employmentTypeId != null) 'employment_type_id': employmentTypeId,
        if (employeeGroupId != null) 'employee_group_id': employeeGroupId,
        'effective_from': effectiveFrom,
        'applicability': applicability,
        'reason': reason,
      },
    );
    return Map<String, dynamic>.from(body['rule'] as Map);
  }

  Future<Map<String, dynamic>> importAttendancePublicHolidayCalendar(
    String token,
    String company,
    String operation, {
    required int calendarYear,
    required List<Map<String, dynamic>> entries,
  }) async {
    final body = await _request(
      'POST',
      '/v1/companies/$company/attendance/holidays/calendar-import',
      token: token,
      headers: {'x-operation-id': operation},
      body: {'calendar_year': calendarYear, 'entries': entries},
    );
    return Map<String, dynamic>.from(body['result'] as Map);
  }

  Future<void> archiveAttendanceHoliday(
    String token,
    String company,
    String holidayId,
    String operation,
  ) async {
    await _request(
      'POST',
      '/v1/companies/$company/attendance/holidays/$holidayId/archive',
      token: token,
      headers: {'x-operation-id': operation},
    );
  }

  Future<Map<String, dynamic>> registerAttendanceDevice(
    String token,
    String company,
    String operation, {
    required String name,
    required String manufacturer,
    required String model,
    required String serialNumber,
    required String host,
    required int? port,
    required String? branchId,
  }) async {
    final body = await _request(
      'POST',
      '/v1/companies/$company/attendance/devices',
      token: token,
      headers: {'x-operation-id': operation},
      body: {
        'name': name,
        'manufacturer': manufacturer,
        'model': model,
        'serial_number': serialNumber,
        'host': host.isEmpty ? null : host,
        'port': port,
        'branch_id': branchId,
      },
    );
    return Map<String, dynamic>.from(body['device'] as Map);
  }

  Future<Map<String, dynamic>> updateAttendanceDeviceCommunicationSettings(
    String token,
    String company,
    String deviceId,
    String operation, {
    required String? host,
    required int? port,
    required int timeoutSeconds,
  }) async {
    final body = await _request(
      'POST',
      '/v1/companies/$company/attendance/devices/$deviceId/communication',
      token: token,
      headers: {'x-operation-id': operation},
      body: {'host': host, 'port': port, 'timeout_seconds': timeoutSeconds},
    );
    return Map<String, dynamic>.from(body['settings'] as Map);
  }

  Future<Map<String, dynamic>> testAttendanceDeviceConnection(
    String token,
    String company,
    String deviceId,
    String operation,
  ) async {
    final body = await _request(
      'POST',
      '/v1/companies/$company/attendance/devices/$deviceId/test-connection',
      token: token,
      headers: {'x-operation-id': operation},
    );
    return Map<String, dynamic>.from(body['result'] as Map);
  }

  Future<List<Map<String, dynamic>>> attendanceDeviceMappings(
    String token,
    String company,
    String deviceId,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/attendance/devices/$deviceId/mappings',
      token: token,
    );
    return (body['mappings'] as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
  }

  Future<List<Map<String, dynamic>>> attendanceDeviceLogs(
    String token,
    String company,
    String device,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/attendance/devices/$device/logs',
      token: token,
    );
    return (body['logs'] as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
  }

  Future<Map<String, dynamic>> attendanceDeviceSyncSettings(
    String token,
    String company,
    String deviceId,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/attendance/devices/$deviceId/sync-settings',
      token: token,
    );
    return Map<String, dynamic>.from(body['settings'] as Map);
  }

  Future<List<Map<String, dynamic>>> attendanceDeviceSyncRuns(
    String token,
    String company,
    String deviceId, {
    int limit = 100,
  }) async {
    if (limit < 1 || limit > 100) {
      throw ArgumentError.value(limit, 'limit', 'Must be between 1 and 100.');
    }
    final body = await _request(
      'GET',
      '/v1/companies/$company/attendance/devices/$deviceId/sync-runs',
      token: token,
      queryParameters: {'limit': '$limit'},
    );
    return (body['runs'] as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
  }

  Future<Map<String, dynamic>> updateAttendanceDeviceSyncSettings(
    String token,
    String company,
    String deviceId,
    String operation, {
    required bool automaticSync,
    required int intervalMinutes,
    required List<int> retryDelaysSeconds,
  }) async {
    if (intervalMinutes < 1 || intervalMinutes > 1440) {
      throw ArgumentError.value(
        intervalMinutes,
        'intervalMinutes',
        'Must be between 1 and 1440.',
      );
    }
    if (retryDelaysSeconds.length > 4 ||
        retryDelaysSeconds.any((delay) => delay < 0 || delay > 604800)) {
      throw ArgumentError.value(
        retryDelaysSeconds,
        'retryDelaysSeconds',
        'Use at most four delays between 0 and 604800 seconds.',
      );
    }
    final body = await _request(
      'POST',
      '/v1/companies/$company/attendance/devices/$deviceId/sync-settings',
      token: token,
      headers: {'x-operation-id': operation},
      body: {
        'automatic_sync': automaticSync,
        'interval_minutes': intervalMinutes,
        'retry_delays_seconds': retryDelaysSeconds,
      },
    );
    return Map<String, dynamic>.from(body['settings'] as Map);
  }

  Future<Map<String, dynamic>> mapAttendanceDeviceEmployee(
    String token,
    String company,
    String deviceId,
    String operation, {
    required String externalUserCode,
    required String employeeId,
  }) async {
    final body = await _request(
      'POST',
      '/v1/companies/$company/attendance/devices/$deviceId/mappings',
      token: token,
      headers: {'x-operation-id': operation},
      body: {'external_user_code': externalUserCode, 'employee_id': employeeId},
    );
    return Map<String, dynamic>.from(body['mapping'] as Map);
  }

  Future<Map<String, dynamic>> assignUnmappedAttendanceEvent(
    String token,
    String company,
    String punchId,
    String employeeId,
    String operation, {
    required String reason,
  }) async {
    final body = await _request(
      'POST',
      '/v1/companies/$company/attendance/unmapped/$punchId/assign',
      token: token,
      headers: {'x-operation-id': operation},
      body: {'employee_id': employeeId, 'reason': reason},
    );
    return Map<String, dynamic>.from(body['assignment'] as Map);
  }

  Future<bool> recordAttendancePunch(
    String token,
    String company,
    String operation, {
    required String employeeId,
    required String occurredAt,
    required String direction,
    required String reason,
  }) async {
    final body = await _request(
      'POST',
      '/v1/companies/$company/attendance/punches',
      token: token,
      headers: {'x-operation-id': operation},
      body: {
        'employee_id': employeeId,
        'occurred_at': occurredAt,
        'direction': direction,
        'reason': reason,
      },
    );
    return body['event']['duplicate'] == true;
  }

  Future<Map<String, dynamic>> importAttendanceRecords(
    String token,
    String company,
    String operation, {
    required String source,
    required List<Map<String, Object?>> records,
  }) async =>
      (await _request(
            'POST',
            '/v1/companies/$company/attendance/import',
            token: token,
            headers: {'x-operation-id': operation},
            body: {'source': source, 'records': records},
          ))['result']
          as Map<String, dynamic>;

  Future<Map<String, dynamic>> importAttendanceDeviceRecords(
    String token,
    String company,
    String device,
    String operation, {
    required String format,
    required List<Map<String, Object?>> records,
  }) async =>
      (await _request(
            'POST',
            '/v1/companies/$company/attendance/devices/$device/import',
            token: token,
            headers: {'x-operation-id': operation},
            body: {'format': format, 'records': records},
          ))['result']
          as Map<String, dynamic>;

  Future<AttendanceQueuePage> attendanceCorrections(
    String token,
    String company, {
    String? branchId,
    int page = 1,
    int pageSize = 50,
  }) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/attendance/corrections',
      token: token,
      queryParameters: {
        'page': '$page',
        'page_size': '$pageSize',
        'branch_id': ?branchId,
      },
    );
    return (
      items: (body['corrections'] as List)
          .map((row) => Map<String, dynamic>.from(row as Map))
          .toList(),
      page: body['page'] as int,
      pageSize: body['page_size'] as int,
      total: body['total'] as int,
      totalPages: body['total_pages'] as int,
      branchId: body['branch_id'] as String?,
    );
  }

  Future<void> requestAttendanceCorrection(
    String token,
    String company,
    String operation, {
    required String punchId,
    required String proposedAt,
    required String proposedDirection,
    required String reason,
  }) async {
    await _request(
      'POST',
      '/v1/companies/$company/attendance/corrections',
      token: token,
      headers: {'x-operation-id': operation},
      body: {
        'punch_id': punchId,
        'proposed_at': proposedAt,
        'proposed_direction': proposedDirection,
        'reason': reason,
      },
    );
  }

  Future<void> decideAttendanceCorrection(
    String token,
    String company,
    String correctionId,
    String operation, {
    required String decision,
    required String reason,
  }) async {
    await _request(
      'POST',
      '/v1/companies/$company/attendance/corrections/$correctionId/decision',
      token: token,
      headers: {'x-operation-id': operation},
      body: {'decision': decision, 'reason': reason},
    );
  }

  Future<List<Map<String, dynamic>>> attendancePeriods(
    String token,
    String company,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/attendance/periods',
      token: token,
    );
    return (body['periods'] as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
  }

  Future<void> createAttendancePeriod(
    String token,
    String company,
    String operation, {
    required String startsOn,
    required String endsOn,
  }) async {
    await _request(
      'POST',
      '/v1/companies/$company/attendance/periods',
      token: token,
      headers: {'x-operation-id': operation},
      body: {'starts_on': startsOn, 'ends_on': endsOn},
    );
  }

  Future<void> changeAttendancePeriod(
    String token,
    String company,
    String periodId,
    String operation, {
    required String event,
    required String reason,
  }) async {
    await _request(
      'POST',
      '/v1/companies/$company/attendance/periods/$periodId/events',
      token: token,
      headers: {'x-operation-id': operation},
      body: {'event': event, 'reason': reason},
    );
  }

  Future<List<Map<String, dynamic>>> fleetVehicles(
    String token,
    String company, {
    String? branchId,
    String? status,
  }) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/fleet/vehicles',
      token: token,
      queryParameters: {
        if (branchId != null) 'branch_id': branchId,
        if (status != null) 'status': status,
      },
    );
    return (body['vehicles'] as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
  }

  Future<Map<String, dynamic>> fleetVehicle(
    String token,
    String company,
    String vehicleId,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/fleet/vehicles/$vehicleId',
      token: token,
    );
    return Map<String, dynamic>.from(body['vehicle'] as Map);
  }

  Future<Map<String, dynamic>> createFleetVehicle(
    String token,
    String company,
    String operation,
    Map<String, Object?> fields,
  ) async {
    final body = await _request(
      'POST',
      '/v1/companies/$company/fleet/vehicles',
      token: token,
      headers: {'x-operation-id': operation},
      body: fields,
    );
    return Map<String, dynamic>.from(body['vehicle'] as Map);
  }

  Future<Map<String, dynamic>> updateFleetVehicle(
    String token,
    String company,
    String vehicleId,
    int vehicleVersion,
    String operation,
    Map<String, Object?> fields,
  ) async {
    final body = await _request(
      'PATCH',
      '/v1/companies/$company/fleet/vehicles/$vehicleId',
      token: token,
      headers: {
        'x-operation-id': operation,
        'if-match': '$vehicleVersion',
      },
      body: fields,
    );
    return Map<String, dynamic>.from(body['vehicle'] as Map);
  }

  Future<List<Map<String, dynamic>>> fleetAssignments(
    String token,
    String company,
    String vehicleId,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/fleet/vehicles/$vehicleId/assignments',
      token: token,
    );
    return (body['assignments'] as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
  }

  Future<Map<String, dynamic>> createFleetAssignment(
    String token,
    String company,
    String vehicleId,
    int vehicleVersion,
    String operation,
    Map<String, Object?> fields,
  ) async {
    final body = await _request(
      'POST',
      '/v1/companies/$company/fleet/vehicles/$vehicleId/assignments',
      token: token,
      headers: {
        'x-operation-id': operation,
        'if-match': '$vehicleVersion',
      },
      body: fields,
    );
    return Map<String, dynamic>.from(body['assignment'] as Map);
  }

  Future<Map<String, dynamic>> returnFleetAssignment(
    String token,
    String company,
    Map<String, dynamic> assignment,
    String operation,
    Map<String, Object?> fields,
  ) async {
    final body = await _request(
      'PATCH',
      '/v1/companies/$company/fleet/assignments/${assignment['id']}/return',
      token: token,
      headers: {
        'x-operation-id': operation,
        'if-match': '${assignment['version']}',
      },
      body: fields,
    );
    return Map<String, dynamic>.from(body['assignment'] as Map);
  }

  Future<List<Map<String, dynamic>>> fleetServiceRecords(
    String token,
    String company,
    String vehicleId,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/fleet/vehicles/$vehicleId/service-records',
      token: token,
    );
    return (body['service_records'] as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
  }

  Future<Map<String, dynamic>> createFleetServiceRecord(
    String token,
    String company,
    String vehicleId,
    int vehicleVersion,
    String operation,
    Map<String, Object?> fields,
  ) async {
    final body = await _request(
      'POST',
      '/v1/companies/$company/fleet/vehicles/$vehicleId/service-records',
      token: token,
      headers: {
        'x-operation-id': operation,
        'if-match': '$vehicleVersion',
      },
      body: fields,
    );
    return Map<String, dynamic>.from(body['service_record'] as Map);
  }

  Future<List<Map<String, dynamic>>> fleetExpenseRecords(
    String token,
    String company,
    String vehicleId,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/fleet/vehicles/$vehicleId/expense-records',
      token: token,
    );
    return (body['expense_records'] as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
  }

  Future<List<Map<String, dynamic>>> fleetVehicleHistory(
    String token,
    String company,
    String vehicleId,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/fleet/vehicles/$vehicleId/history',
      token: token,
    );
    return (body['history'] as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
  }

  Future<Map<String, dynamic>> createFleetExpenseRecord(
    String token,
    String company,
    String vehicleId,
    int vehicleVersion,
    String operation,
    Map<String, Object?> fields,
  ) async {
    final body = await _request(
      'POST',
      '/v1/companies/$company/fleet/vehicles/$vehicleId/expense-records',
      token: token,
      headers: {
        'x-operation-id': operation,
        'if-match': '$vehicleVersion',
      },
      body: fields,
    );
    return Map<String, dynamic>.from(body['expense_record'] as Map);
  }

  Future<Map<String, dynamic>> fleetSummary(
    String token,
    String company, {
    String? from,
    String? to,
    String? branchId,
  }) =>
      _request(
        'GET',
        '/v1/companies/$company/fleet/reports/summary',
        token: token,
        queryParameters: {
          if (from != null) 'from': from,
          if (to != null) 'to': to,
          if (branchId != null) 'branch_id': branchId,
        },
      );

  Future<bool> fleetCanManage(
    String token,
    String company, {
    String? branchId,
  }) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/fleet/capabilities',
      token: token,
      queryParameters: {if (branchId != null) 'branch_id': branchId},
    );
    final rawCapabilities = body['capabilities'];
    if (rawCapabilities is! Map) return false;
    return Map<String, dynamic>.from(rawCapabilities)['can_manage'] == true;
  }

  Future<String> signIn(String name, String password) async {
    final body = await _request(
      'POST',
      '/v1/session',
      body: {'username': name, 'password': password},
    );
    return body['token'] as String;
  }

  Future<List<Company>> companies(String token) async =>
      (await companyDirectory(token)).items;

  Future<CompanyDirectoryResult> companyDirectory(String token) async {
    final body = await _request('GET', '/v1/companies', token: token);
    final items = (body['companies'] as List)
        .map((row) => Company.fromJson(row as Map<String, dynamic>))
        .toList();
    return (items: items, canCreate: body['can_create'] == true);
  }

  Future<CompanyRoleDirectoryResult> companyRoles(
    String token,
    String company,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/roles',
      token: token,
    );
    return (
      roles: (body['roles'] as List)
          .map(
            (row) =>
                CompanyRoleDefinition.fromJson(row as Map<String, dynamic>),
          )
          .toList(),
      canManage: body['can_manage'] == true,
    );
  }

  Future<CompanyMemberDirectoryResult> companyMembers(
    String token,
    String company,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/members',
      token: token,
    );
    return (
      members: (body['members'] as List)
          .map(
            (row) =>
                CompanyMemberRoles.fromJson(row as Map<String, dynamic>),
          )
          .toList(),
      canManage: body['can_manage'] == true,
    );
  }

  Future<BranchRoleAssignmentsResult> branchRoleAssignments(
    String token,
    String company,
    String branch,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/branches/$branch/role-assignments',
      token: token,
    );
    return (
      branchId: body['branch_id'] as String,
      assignments: (body['assignments'] as List)
          .map(
            (row) => BranchMemberRoleAssignment.fromJson(
              row as Map<String, dynamic>,
            ),
          )
          .toList(),
      roles: (body['roles'] as List)
          .map(
            (row) => CompanyRoleDefinition.fromJson(row as Map<String, dynamic>),
          )
          .toList(),
      canManage: body['can_manage'] == true,
    );
  }

  Future<BranchRoleUpdateResult> updateBranchMemberRoles(
    String token,
    String company,
    String branch,
    BranchMemberRoleAssignment member,
    String operation,
    List<String> roles,
  ) async {
    final body = await _request(
      'PUT',
      '/v1/companies/$company/branches/$branch/members/${member.userId}/roles',
      token: token,
      body: {'roles': roles},
      headers: {
        'x-operation-id': operation,
        'if-match': '${member.version}',
      },
    );
    if (body['status'] == 'pending_approval') {
      final requestId = body['request_id'];
      if (requestId is! String || requestId.isEmpty) {
        throw const HostError(ApiFailure.unavailable);
      }
      return BranchRoleUpdateResult(
        requestId: requestId,
        approvalLevels: body['approval_levels'] as int?,
        currentLevel: body['current_level'] as int?,
      );
    }
    if (body['branch_id'] != branch || body['user_id'] != member.userId) {
      throw const HostError(ApiFailure.unavailable);
    }
    return BranchRoleUpdateResult(
      assignment: member.withRoles(
        (body['roles'] as List).cast<String>(),
        body['version'] as int,
      ),
    );
  }

  Future<CompanyRoleUpdateResult> updateCompanyMemberRoles(
    String token,
    String company,
    CompanyMemberRoles member,
    String operation,
    List<String> roles,
  ) async {
    final body = await _request(
      'PUT',
      '/v1/companies/$company/members/${member.userId}/roles',
      token: token,
      body: {'roles': roles},
      headers: {
        'x-operation-id': operation,
        'if-match': '${member.roleVersion}',
      },
    );
    if (body['status'] == 'pending_approval') {
      final requestId = body['request_id'];
      if (requestId is! String || requestId.isEmpty) {
        throw const HostError(ApiFailure.unavailable);
      }
      return CompanyRoleUpdateResult(
        requestId: requestId,
        approvalLevels: body['approval_levels'] as int?,
        currentLevel: body['current_level'] as int?,
      );
    }
    return CompanyRoleUpdateResult(
      member: member.withRoles(
        (body['roles'] as List).cast<String>(),
        body['role_version'] as int,
      ),
    );
  }

  Future<List<RoleApprovalPolicy>> roleApprovalPolicies(
    String token,
    String company, {
    String? branchId,
  }) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/role-approval-policies',
      token: token,
      queryParameters: {if (branchId != null) 'branch_id': branchId},
    );
    return (body['policies'] as List)
        .map((row) => RoleApprovalPolicy.fromJson(row as Map<String, dynamic>))
        .toList();
  }

  Future<RoleApprovalPolicy> updateRoleApprovalPolicy(
    String token,
    String company,
    String permission,
    int approvalLevels,
    int version,
    String operation, {
    String? branchId,
  }) async {
    final body = await _request(
      'PUT',
      '/v1/companies/$company/role-approval-policies',
      token: token,
      body: {
        if (branchId != null) 'branch_id': branchId,
        'permission': permission,
        'approval_levels': approvalLevels,
      },
      headers: {'x-operation-id': operation, 'if-match': '$version'},
    );
    return RoleApprovalPolicy.fromJson(body['policy'] as Map<String, dynamic>);
  }

  Future<List<RoleDelegationRecord>> roleDelegations(
    String token,
    String company, {
    String? branchId,
  }) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/role-delegations',
      token: token,
      queryParameters: {if (branchId != null) 'branch_id': branchId},
    );
    return (body['delegations'] as List)
        .map(
          (row) => RoleDelegationRecord.fromJson(row as Map<String, dynamic>),
        )
        .toList();
  }

  Future<RoleDelegationRecord> createRoleDelegation(
    String token,
    String company, {
    required String branchId,
    required String delegateId,
    required List<String> permissions,
    required DateTime startsAt,
    required DateTime endsAt,
    required String operation,
  }) async {
    if (branchId.isEmpty ||
        delegateId.isEmpty ||
        permissions.isEmpty ||
        !endsAt.isAfter(startsAt)) {
      throw const HostError(ApiFailure.unavailable);
    }
    final body = await _request(
      'POST',
      '/v1/companies/$company/role-delegations',
      token: token,
      body: {
        'branch_id': branchId,
        'delegate_id': delegateId,
        'permissions': permissions,
        'starts_at': startsAt.toUtc().toIso8601String(),
        'ends_at': endsAt.toUtc().toIso8601String(),
      },
      headers: {'x-operation-id': operation},
    );
    return RoleDelegationRecord.fromJson(
      (body['delegation'] ?? body) as Map<String, dynamic>,
    );
  }

  Future<void> revokeRoleDelegation(
    String token,
    String company,
    String delegationId,
    String operation,
  ) async {
    await _request(
      'POST',
      '/v1/companies/$company/role-delegations/$delegationId/revoke',
      token: token,
      body: const {},
      headers: {'x-operation-id': operation},
    );
  }

  Future<List<RoleChangeRequestRecord>> roleChangeRequests(
    String token,
    String company, {
    String? branchId,
  }) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/role-change-requests',
      token: token,
      queryParameters: {if (branchId != null) 'branch_id': branchId},
    );
    return (body['requests'] as List)
        .map(
          (row) => RoleChangeRequestRecord.fromJson(
            row as Map<String, dynamic>,
          ),
        )
        .toList();
  }

  Future<RoleChangeRequestRecord> decideRoleChangeRequest(
    String token,
    String company,
    String requestId, {
    required bool approve,
    required String operation,
    required int version,
    String? reason,
  }) async {
    if (!approve && (reason == null || reason.trim().isEmpty)) {
      throw const HostError(ApiFailure.unavailable);
    }
    final body = await _request(
      'POST',
      '/v1/companies/$company/role-change-requests/$requestId/${approve ? 'approve' : 'reject'}',
      token: token,
      body: {if (!approve) 'reason': reason!.trim()},
      headers: {'x-operation-id': operation, 'if-match': '$version'},
    );
    return RoleChangeRequestRecord.fromJson(
      (body['request'] ?? body) as Map<String, dynamic>,
    );
  }

  Future<void> writeCompany(
    String token,
    String operation,
    Map<String, String> fields, {
    Company? company,
  }) async {
    await _request(
      company == null ? 'POST' : 'PUT',
      company == null ? '/v1/companies' : '/v1/companies/${company.id}',
      token: token,
      body: fields,
      headers: {
        'x-operation-id': operation,
        if (company != null) 'if-match': '${company.version}',
      },
    );
  }

  Future<void> archiveCompany(
    String token,
    String operation,
    Company company,
  ) async {
    await _request(
      'DELETE',
      '/v1/companies/${company.id}',
      token: token,
      headers: {'x-operation-id': operation, 'if-match': '${company.version}'},
    );
  }

  Future<OrganizationDirectoryResult> organizationUnits(
    String token,
    String company,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/organization-units',
      token: token,
    );
    return (
      items: (body['organization_units'] as List)
          .map(
            (item) => OrganizationUnit.fromJson(item as Map<String, dynamic>),
          )
          .toList(),
      branches: (body['branches'] as List)
          .map(
            (item) => BranchRecord.fromJson({
              ...item as Map<String, dynamic>,
              'version': 1,
              'archived': false,
            }),
          )
          .toList(),
      canManage: body['can_manage'] as bool,
    );
  }

  Future<void> writeOrganizationUnit(
    String token,
    String company,
    String operation,
    Map<String, Object?> fields, {
    OrganizationUnit? unit,
  }) async {
    await _request(
      unit == null ? 'POST' : 'PUT',
      unit == null
          ? '/v1/companies/$company/organization-units'
          : '/v1/companies/$company/organization-units/${unit.id}',
      token: token,
      body: fields,
      headers: {
        'x-operation-id': operation,
        if (unit != null) 'if-match': '${unit.version}',
      },
    );
  }

  Future<void> archiveOrganizationUnit(
    String token,
    String company,
    OrganizationUnit unit,
    String operation,
  ) async {
    await _request(
      'DELETE',
      '/v1/companies/$company/organization-units/${unit.id}',
      token: token,
      headers: {'x-operation-id': operation, 'if-match': '${unit.version}'},
    );
  }

  Future<EmployeeDirectoryResult> employees(
    String token,
    String company,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/employees',
      token: token,
    );
    final branchRows = (body['branches'] as List? ?? const [])
        .cast<Map<String, dynamic>>();
    return (
      items: (body['employees'] as List)
          .map((row) => EmployeeRecord.fromJson(row as Map<String, dynamic>))
          .toList(),
      branches: branchRows
          .map(BranchRecord.fromJson)
          .toList(),
      branchCapabilities: {
        for (final row in branchRows)
          row['id'] as String: (
            canManageEmployees: row['can_manage_employees'] == true,
            canReadSensitive: row['can_read_sensitive'] == true,
            canCreateEmployee: row['can_create_employee'] == true,
          ),
      },
      organizationUnits: (body['organization_units'] as List? ?? const [])
          .map((row) => OrganizationUnit.fromJson(row as Map<String, dynamic>))
          .toList(),
      canManage: body['can_manage'] == true,
      canReadSensitive: body['can_read_sensitive'] == true,
      canCorrectOrganizationLink:
          body['can_correct_organization_link'] == true,
    );
  }

  Future<EmployeeOrganizationLinkCorrectionPage>
  employeeOrganizationLinkCorrections(
    String token,
    String company, {
    String? cursor,
  }) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/employees/organization-link-corrections',
      token: token,
      queryParameters: {'limit': '50', 'cursor': ?cursor},
    );
    final items = (body['corrections'] as List)
        .map(
          (row) => EmployeeOrganizationLinkCorrectionCandidate.fromJson(
            Map<String, dynamic>.from(row as Map),
          ),
        )
        .toList();
    final nextCursor = body['next_cursor'];
    if (nextCursor != null && (nextCursor is! String || nextCursor.isEmpty)) {
      throw const FormatException('Invalid correction cursor.');
    }
    if (items.length > 50 || (nextCursor != null && items.isEmpty)) {
      throw const FormatException('Invalid correction page.');
    }
    return (items: items, nextCursor: nextCursor as String?);
  }

  Future<void> correctEmployeeOrganizationLink(
    String token,
    String company,
    EmployeeOrganizationLinkCorrectionCandidate candidate,
    String operation,
    String reason,
  ) async {
    await _request(
      'POST',
      '/v1/companies/$company/employees/${candidate.employeeId}/organization-link-correction',
      token: token,
      body: {'reason': reason},
      headers: {
        'x-operation-id': operation,
        'if-match': '${candidate.employeeVersion}',
      },
    );
  }

  Future<CompanyDashboard> dashboard(String token, String company) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/dashboard',
      token: token,
    );
    return CompanyDashboard.fromJson(body);
  }

  Future<EmployeeRecord> createEmployee(
    String token,
    String company,
    String operation,
    Map<String, Object?> fields, {
    String? jobTitleId,
    String? jobTitleEffectiveFrom,
    String? gradeId,
    String? gradeEffectiveFrom,
    String? employmentTypeId,
    String? employmentTypeEffectiveFrom,
  }) async {
    final bodyFields = <String, Object?>{
      ...fields,
      if (jobTitleId != null) 'job_title_id': jobTitleId,
      if (jobTitleEffectiveFrom != null)
        'job_title_effective_from': jobTitleEffectiveFrom,
      if (gradeId != null) 'grade_id': gradeId,
      if (gradeEffectiveFrom != null)
        'grade_effective_from': gradeEffectiveFrom,
      if (employmentTypeId != null) 'employment_type_id': employmentTypeId,
      if (employmentTypeEffectiveFrom != null)
        'employment_type_effective_from': employmentTypeEffectiveFrom,
    };
    final body = await _request(
      'POST',
      '/v1/companies/$company/employees',
      token: token,
      body: bodyFields,
      headers: {'x-operation-id': operation},
    );
    return EmployeeRecord.fromJson(
      Map<String, dynamic>.from(body['employee'] as Map),
    );
  }

  Future<EmployeeRecord> updateEmployee(
    String token,
    String company,
    EmployeeRecord employee,
    String operation,
    Map<String, Object?> fields, {
    String? sourceBranchId,
    String? jobTitleId,
    String? jobTitleEffectiveFrom,
    String? gradeId,
    String? gradeEffectiveFrom,
    String? employmentTypeId,
    String? employmentTypeEffectiveFrom,
  }) async {
    final bodyFields = <String, Object?>{
      ...fields,
      'source_branch_id': sourceBranchId ?? employee.branchId,
      if (jobTitleId != null) 'job_title_id': jobTitleId,
      if (jobTitleEffectiveFrom != null)
        'job_title_effective_from': jobTitleEffectiveFrom,
      if (gradeId != null) 'grade_id': gradeId,
      if (gradeEffectiveFrom != null)
        'grade_effective_from': gradeEffectiveFrom,
      if (employmentTypeId != null) 'employment_type_id': employmentTypeId,
      if (employmentTypeEffectiveFrom != null)
        'employment_type_effective_from': employmentTypeEffectiveFrom,
    };
    final body = await _request(
      'PUT',
      '/v1/companies/$company/employees/${employee.id}',
      token: token,
      body: bodyFields,
      headers: {'x-operation-id': operation, 'if-match': '${employee.version}'},
    );
    return EmployeeRecord.fromJson(
      Map<String, dynamic>.from(body['employee'] as Map),
    );
  }

  Future<List<EmployeeBatchRowResult>> batchEmployees(
    String token,
    String company, {
    required String mode,
    required List<Map<String, Object?>> rows,
  }) async {
    if ((mode != 'create' && mode != 'update') ||
        rows.isEmpty ||
        rows.length > 500) {
      throw const HostError(ApiFailure.unavailable, code: 'batch_invalid');
    }
    final operations = <String>{};
    final targets = <String>{};
    for (final row in rows) {
      final operation = row['operation_id'];
      if (operation is! String || !operations.add(operation)) {
        throw const HostError(ApiFailure.unavailable, code: 'batch_invalid');
      }
      if (mode == 'update') {
        final employeeId = row['employee_id'];
        if (employeeId is! String || !targets.add(employeeId)) {
          throw const HostError(ApiFailure.unavailable, code: 'batch_invalid');
        }
      }
    }
    final request = <String, Object?>{'mode': mode, 'rows': rows};
    if (utf8.encode(jsonEncode(request)).length > 8 * 1024 * 1024) {
      throw const HostError(ApiFailure.unavailable, code: 'batch_too_large');
    }
    final body = await _request(
      'POST',
      '/v1/companies/$company/employees/bulk',
      token: token,
      body: request,
    );
    final rawResults = body['results'];
    if (rawResults is! List || rawResults.length != rows.length) {
      throw const FormatException('employee_batch_result_invalid');
    }
    final results = <EmployeeBatchRowResult>[];
    const statuses = {'created', 'updated', 'replayed', 'invalid', 'conflict'};
    for (var index = 0; index < rawResults.length; index++) {
      final raw = rawResults[index];
      if (raw is! Map) {
        throw const FormatException('employee_batch_result_invalid');
      }
      final result = EmployeeBatchRowResult.fromJson(
        Map<String, dynamic>.from(raw),
      );
      if (result.rowIndex != index || !statuses.contains(result.status)) {
        throw const FormatException('employee_batch_result_invalid');
      }
      if (result.status == 'replayed') {
        if ((result.outcome != null &&
                !{'invalid', 'conflict'}.contains(result.outcome)) ||
            (result.outcome == null && result.errorCode != null) ||
            (result.outcome != null && result.employeeId != null)) {
          throw const FormatException('employee_batch_result_invalid');
        }
      } else if (result.outcome != null) {
        throw const FormatException('employee_batch_result_invalid');
      }
      if ((result.status == 'created' || result.status == 'updated') &&
          result.errorCode != null) {
        throw const FormatException('employee_batch_result_invalid');
      }
      if ((result.status == 'invalid' || result.status == 'conflict') &&
          result.employeeId != null) {
        throw const FormatException('employee_batch_result_invalid');
      }
      results.add(result);
    }
    return results;
  }

  Future<JobTitleDirectoryResult> jobTitles(
    String token,
    String company,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/job-titles',
      token: token,
    );
    return (
      items: (body['job_titles'] as List)
          .map((row) => JobTitleRecord.fromJson(row as Map<String, dynamic>))
          .toList(),
      canManage: body['can_manage'] == true,
    );
  }

  Future<List<JobTitleAssignment>> employeeJobTitleAssignments(
    String token,
    String company,
    EmployeeRecord employee,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/employees/${employee.id}/job-titles',
      token: token,
    );
    return (body['assignments'] as List)
        .map((row) => JobTitleAssignment.fromJson(row as Map<String, dynamic>))
        .toList();
  }

  Future<GradeDirectoryResult> grades(String token, String company) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/grades',
      token: token,
    );
    return (
      items: (body['grades'] as List)
          .map((row) => GradeRecord.fromJson(row as Map<String, dynamic>))
          .toList(),
      canManage: body['can_manage'] == true,
    );
  }

  Future<List<GradeAssignment>> employeeGrades(
    String token,
    String company,
    EmployeeRecord employee,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/employees/${employee.id}/grades',
      token: token,
    );
    return (body['assignments'] as List)
        .map((row) => GradeAssignment.fromJson(row as Map<String, dynamic>))
        .toList();
  }

  Future<EmploymentTypeDirectoryResult> employmentTypes(
    String token,
    String company,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/employment-types',
      token: token,
    );
    return (
      items: (body['employment_types'] as List)
          .map(
            (row) => EmploymentTypeRecord.fromJson(row as Map<String, dynamic>),
          )
          .toList(),
      canManage: body['can_manage'] == true,
    );
  }

  Future<List<EmploymentTypeAssignment>> employeeEmploymentTypes(
    String token,
    String company,
    EmployeeRecord employee,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/employees/${employee.id}/employment-types',
      token: token,
    );
    return (body['assignments'] as List)
        .map(
          (row) => EmploymentTypeAssignment.fromJson(
            row as Map<String, dynamic>,
          ),
        )
        .toList();
  }

  Future<EmployeeGroupDirectoryResult> employeeGroups(
    String token,
    String company,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/employee-groups',
      token: token,
    );
    return (
      items: (body['employee_groups'] as List)
          .map(
            (row) => EmployeeGroupRecord.fromJson(
              Map<String, dynamic>.from(row as Map),
            ),
          )
          .toList(),
      canManage: body['can_manage'] == true,
    );
  }

  Future<EmployeeGroupRecord> createEmployeeGroup(
    String token,
    String company,
    String operation, {
    required String code,
    required String nameAr,
    required String nameEn,
    required String nameFr,
  }) async {
    final body = await _request(
      'POST',
      '/v1/companies/$company/employee-groups',
      token: token,
      headers: {'x-operation-id': operation},
      body: {
        'code': code,
        'name_ar': nameAr,
        'name_en': nameEn,
        'name_fr': nameFr,
      },
    );
    return EmployeeGroupRecord.fromJson(
      Map<String, dynamic>.from(body['employee_group'] as Map),
    );
  }

  Future<EmployeeGroupRecord> updateEmployeeGroup(
    String token,
    String company,
    EmployeeGroupRecord group,
    String operation, {
    required String code,
    required String nameAr,
    required String nameEn,
    required String nameFr,
  }) async {
    final body = await _request(
      'PUT',
      '/v1/companies/$company/employee-groups/${group.id}',
      token: token,
      headers: {
        'x-operation-id': operation,
        'if-match': '${group.version}',
      },
      body: {
        'code': code,
        'name_ar': nameAr,
        'name_en': nameEn,
        'name_fr': nameFr,
      },
    );
    return EmployeeGroupRecord.fromJson(
      Map<String, dynamic>.from(body['employee_group'] as Map),
    );
  }

  Future<void> archiveEmployeeGroup(
    String token,
    String company,
    EmployeeGroupRecord group,
    String operation,
  ) async {
    await _request(
      'DELETE',
      '/v1/companies/$company/employee-groups/${group.id}',
      token: token,
      headers: {
        'x-operation-id': operation,
        'if-match': '${group.version}',
      },
    );
  }

  Future<List<EmployeeGroupAssignment>> employeeGroupAssignments(
    String token,
    String company,
    EmployeeRecord employee,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/employees/${employee.id}/employee-groups',
      token: token,
    );
    return (body['assignments'] as List)
        .map(
          (row) => EmployeeGroupAssignment.fromJson(
            Map<String, dynamic>.from(row as Map),
          ),
        )
        .toList();
  }

  Future<EmployeeGroupAssignment> setEmployeeGroupMembership(
    String token,
    String company,
    EmployeeRecord employee,
    String operation, {
    required String employeeGroupId,
    required bool membershipActive,
    required String effectiveFrom,
  }) async {
    final body = await _request(
      'POST',
      '/v1/companies/$company/employees/${employee.id}/employee-groups',
      token: token,
      headers: {
        'x-operation-id': operation,
        'if-match': '${employee.version}',
      },
      body: {
        'employee_group_id': employeeGroupId,
        'membership_active': membershipActive,
        'effective_from': effectiveFrom,
      },
    );
    return EmployeeGroupAssignment.fromJson(
      Map<String, dynamic>.from(body['assignment'] as Map),
    );
  }

  Future<void> transferEmployee(
    String token,
    String company,
    EmployeeRecord employee,
    String operation, {
    required String? branchId,
    required String? organizationUnitId,
  }) async {
    await _request(
      'PATCH',
      '/v1/companies/$company/employees/${employee.id}/transfer',
      token: token,
      body: {
        'source_branch_id': employee.branchId,
        'branch_id': branchId,
        'organization_unit_id': organizationUnitId,
      },
      headers: {'x-operation-id': operation, 'if-match': '${employee.version}'},
    );
  }

  Future<void> setEmployeeStatus(
    String token,
    String company,
    EmployeeRecord employee,
    String operation,
    String status, {
    required String? sourceBranchId,
    String? rehireDate,
  }) async {
    await _request(
      'PATCH',
      '/v1/companies/$company/employees/${employee.id}/status',
      token: token,
      body: {
        'source_branch_id': sourceBranchId,
        'status': status,
        'hire_date': ?rehireDate,
      },
      headers: {'x-operation-id': operation, 'if-match': '${employee.version}'},
    );
  }

  Future<void> archiveEmployee(
    String token,
    String company,
    EmployeeRecord employee,
    String operation,
  ) async {
    await _request(
      'DELETE',
      '/v1/companies/$company/employees/${employee.id}',
      token: token,
      body: {'source_branch_id': employee.branchId},
      headers: {'x-operation-id': operation, 'if-match': '${employee.version}'},
    );
  }

  Future<List<Map<String, dynamic>>> compensationHistory(
    String token,
    String company,
    EmployeeRecord employee,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/employees/${employee.id}/compensation',
      token: token,
    );
    return (body['history'] as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
  }

  Future<Map<String, dynamic>> addCompensation(
    String token,
    String company,
    EmployeeRecord employee,
    String operation,
    String effectiveFrom,
    Map<String, Object?> salary, {
    required int version,
  }) async {
    final body = await _request(
      'POST',
      '/v1/companies/$company/employees/${employee.id}/compensation',
      token: token,
      body: {'effective_from': effectiveFrom, 'salary': salary},
      headers: {'x-operation-id': operation, 'if-match': '$version'},
    );
    return Map<String, dynamic>.from(body['compensation'] as Map);
  }

  Future<Map<String, dynamic>> increaseEmployeeSalaries(
    String token,
    String company,
    String operation,
    String effectiveFrom,
    int increaseBasisPoints,
    List<EmployeeRecord> employees,
  ) async {
    final body = await _request(
      'POST',
      '/v1/companies/$company/compensation/salary-increases',
      token: token,
      body: {
        'effective_from': effectiveFrom,
        'increase_basis_points': increaseBasisPoints,
        'employees': [
          for (final employee in employees)
            {'id': employee.id, 'version': employee.version},
        ],
      },
      headers: {'x-operation-id': operation},
    );
    return Map<String, dynamic>.from(body['salary_increase'] as Map);
  }

  Future<List<Map<String, dynamic>>> employeePromotions(
    String token,
    String company,
    EmployeeRecord employee,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/employees/${employee.id}/promotions',
      token: token,
    );
    return (body['promotions'] as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
  }

  Future<Map<String, dynamic>> promoteEmployee(
    String token,
    String company,
    EmployeeRecord employee,
    String operation, {
    required int version,
    required String effectiveFrom,
    required String? newTitle,
    required String reason,
    String? jobTitleId,
    Map<String, Object?>? salary,
  }) async {
    final body = await _request(
      'POST',
      '/v1/companies/$company/employees/${employee.id}/promotions',
      token: token,
      body: {
        'effective_from': effectiveFrom,
        if (jobTitleId == null && newTitle != null) 'new_title': newTitle,
        'reason': reason,
        if (jobTitleId != null) 'job_title_id': jobTitleId,
        if (salary != null) 'salary': salary,
      },
      headers: {'x-operation-id': operation, 'if-match': '$version'},
    );
    return Map<String, dynamic>.from(body['promotion'] as Map);
  }

  Future<List<Map<String, dynamic>>> employeeWorkSchedules(
    String token,
    String company,
    EmployeeRecord employee, {
    bool oneDay = false,
  }) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/employees/${employee.id}/work-schedules${oneDay ? '/one-day' : ''}',
      token: token,
    );
    return (body['changes'] as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
  }

  Future<Map<String, dynamic>> workScheduleCalendar(
    String token,
    String company, {
    required String from,
    required String to,
    required int page,
    String? branch,
  }) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/work-schedules/calendar',
      token: token,
      queryParameters: {
        'from': from,
        'to': to,
        'page': '$page',
        'branch': ?branch,
      },
    );
    return body['calendar'] as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> changeEmployeeWorkSchedule(
    String token,
    String company,
    EmployeeRecord employee,
    String operation, {
    required int version,
    required String effectiveFrom,
    required Map<String, Object?> schedule,
    String? overrideKind,
  }) async {
    final body = await _request(
      'POST',
      '/v1/companies/$company/employees/${employee.id}/work-schedules${overrideKind == null ? '' : '/one-day'}',
      token: token,
      body: {
        'effective_from': effectiveFrom,
        'override_kind': ?overrideKind,
        ...schedule,
      },
      headers: {'x-operation-id': operation, 'if-match': '$version'},
    );
    return Map<String, dynamic>.from(body['change'] as Map);
  }

  Future<Map<String, dynamic>> assignEmployeeWorkScheduleGroup(
    String token,
    String company,
    String operation, {
    required List<String> employees,
    required String effectiveFrom,
    required Map<String, Object?> schedule,
  }) async {
    final body = await _request(
      'POST',
      '/v1/companies/$company/work-schedules/assignments',
      token: token,
      body: {
        'employee_ids': employees,
        'effective_from': effectiveFrom,
        ...schedule,
      },
      headers: {'x-operation-id': operation},
    );
    return Map<String, dynamic>.from(body['assignment'] as Map);
  }

  Future<Map<String, dynamic>> swapEmployeeWorkSchedules(
    String token,
    String company,
    String operation, {
    required List<String> employees,
    required String effectiveFrom,
  }) async {
    final body = await _request(
      'POST',
      '/v1/companies/$company/work-schedules/swaps',
      token: token,
      body: {'employee_ids': employees, 'effective_from': effectiveFrom},
      headers: {'x-operation-id': operation},
    );
    return Map<String, dynamic>.from(body['swap'] as Map);
  }

  Future<List<Map<String, dynamic>>> employeeContracts(
    String token,
    String company,
    EmployeeRecord employee,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/employees/${employee.id}/contracts',
      token: token,
    );
    return (body['contracts'] as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
  }

  Future<Map<String, dynamic>> addEmployeeContract(
    String token,
    String company,
    EmployeeRecord employee,
    String operation,
    Map<String, Object?> fields, {
    required int version,
  }) async {
    final body = await _request(
      'POST',
      '/v1/companies/$company/employees/${employee.id}/contracts',
      token: token,
      body: fields,
      headers: {'x-operation-id': operation, 'if-match': '$version'},
    );
    return Map<String, dynamic>.from(body['contract'] as Map);
  }

  Future<List<Map<String, dynamic>>> employeeContractRevisions(
    String token,
    String company,
    EmployeeRecord employee,
    Map<String, dynamic> contract,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/employees/${employee.id}/contracts/${contract['id']}/revisions',
      token: token,
    );
    return (body['revisions'] as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
  }

  Future<Map<String, dynamic>> employeeContractEligibilityEvents(
    String token,
    String company,
    EmployeeRecord employee,
    Map<String, dynamic> contract,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/employees/${employee.id}/contracts/${contract['id']}/eligibility-events',
      token: token,
    );
    final rawEvents = body['events'];
    final version = body['version'];
    if (rawEvents is! List || version is! int || version < 0) {
      throw const HostError(ApiFailure.unavailable);
    }
    return {
      'version': version,
      'events': rawEvents
          .map((row) => Map<String, dynamic>.from(row as Map))
          .toList(),
    };
  }

  Future<Map<String, dynamic>> addEmployeeContractEligibilityEvent(
    String token,
    String company,
    EmployeeRecord employee,
    Map<String, dynamic> contract,
    String operation,
    int version, {
    required String eligibility,
    required String effectiveOn,
  }) async {
    final body = await _request(
      'POST',
      '/v1/companies/$company/employees/${employee.id}/contracts/${contract['id']}/eligibility-events',
      token: token,
      body: {'eligibility': eligibility, 'effective_on': effectiveOn},
      headers: {'x-operation-id': operation, 'if-match': '$version'},
    );
    final event = body['event'];
    final newVersion = body['version'];
    if (event is! Map || newVersion is! int || newVersion < 1) {
      throw const HostError(ApiFailure.unavailable);
    }
    return {
      'event': Map<String, dynamic>.from(event),
      'version': newVersion,
    };
  }

  Future<Map<String, dynamic>> addEmployeeContractRevision(
    String token,
    String company,
    EmployeeRecord employee,
    Map<String, dynamic> contract,
    String operation,
    Map<String, Object?> fields, {
    required int version,
  }) async {
    final body = await _request(
      'POST',
      '/v1/companies/$company/employees/${employee.id}/contracts/${contract['id']}/revisions',
      token: token,
      body: fields,
      headers: {'x-operation-id': operation, 'if-match': '$version'},
    );
    return Map<String, dynamic>.from(body['revision'] as Map);
  }

  Future<Map<String, dynamic>> renewEmployeeContract(
    String token,
    String company,
    EmployeeRecord employee,
    Map<String, dynamic> sourceContract,
    String operation,
    Map<String, Object?> fields, {
    required int employeeVersion,
  }) async {
    final body = await _request(
      'POST',
      '/v1/companies/$company/employees/${employee.id}/contracts/${sourceContract['id']}/renewals',
      token: token,
      body: {...fields, 'source_version': sourceContract['version']},
      headers: {'x-operation-id': operation, 'if-match': '$employeeVersion'},
    );
    return Map<String, dynamic>.from(body['contract'] as Map);
  }

  Future<Map<String, dynamic>> employeeContractApproval(
    String token,
    String company,
    EmployeeRecord employee,
    Map<String, dynamic> contract,
    String operation,
    String decision, {
    String? note,
  }) async {
    final body = await _request(
      'POST',
      '/v1/companies/$company/employees/${employee.id}/contracts/${contract['id']}/approvals',
      token: token,
      body: {'decision': decision, 'note': note},
      headers: {
        'x-operation-id': operation,
        'if-match': '${contract['version']}',
      },
    );
    return Map<String, dynamic>.from(body['approval'] as Map);
  }

  Future<void> setEmployeeContractStatus(
    String token,
    String company,
    EmployeeRecord employee,
    Map<String, dynamic> contract,
    String operation,
    String status,
  ) async {
    await _request(
      'PATCH',
      '/v1/companies/$company/employees/${employee.id}/contracts/${contract['id']}/status',
      token: token,
      body: {'status': status},
      headers: {
        'x-operation-id': operation,
        'if-match': '${contract['version']}',
      },
    );
  }

  Future<Map<String, dynamic>> employeeContractExpiries(
    String token,
    String company, {
    int limit = 100,
    String? cursor,
  }) async {
    if (limit < 1 || limit > 500 || cursor?.isEmpty == true) {
      throw ArgumentError('Contract expiry pagination is out of range.');
    }
    final body = await _request(
      'GET',
      '/v1/companies/$company/contract-expiries',
      token: token,
      queryParameters: {
        'limit': '$limit',
        if (cursor != null) 'cursor': cursor,
      },
    );
    return Map<String, dynamic>.from(body);
  }

  Future<void> setEmployeeContractExpiryNotice(
    String token,
    String company,
    String operation,
    int noticeDays,
  ) async {
    await _request(
      'PUT',
      '/v1/companies/$company/contract-expiries',
      token: token,
      body: {'notice_days': noticeDays},
      headers: {'x-operation-id': operation},
    );
  }

  Future<List<Map<String, dynamic>>> employeeContractTemplates(
    String token,
    String company,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/contract-templates',
      token: token,
    );
    return (body['templates'] as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
  }

  Future<Map<String, dynamic>> addEmployeeContractTemplate(
    String token,
    String company,
    String operation,
    Map<String, Object?> fields,
  ) async {
    final body = await _request(
      'POST',
      '/v1/companies/$company/contract-templates',
      token: token,
      body: fields,
      headers: {'x-operation-id': operation},
    );
    return Map<String, dynamic>.from(body['template'] as Map);
  }

  Future<Map<String, dynamic>> updateEmployeeContractTemplate(
    String token,
    String company,
    Map<String, dynamic> template,
    String operation,
    Map<String, Object?> fields,
  ) async {
    final body = await _request(
      'PUT',
      '/v1/companies/$company/contract-templates/${template['id']}',
      token: token,
      body: fields,
      headers: {
        'x-operation-id': operation,
        'if-match': '${template['version']}',
      },
    );
    return Map<String, dynamic>.from(body['template'] as Map);
  }

  Future<Map<String, dynamic>> archiveEmployeeContractTemplate(
    String token,
    String company,
    Map<String, dynamic> template,
    String operation,
  ) async {
    final body = await _request(
      'POST',
      '/v1/companies/$company/contract-templates/${template['id']}/archive',
      token: token,
      headers: {
        'x-operation-id': operation,
        'if-match': '${template['version']}',
      },
    );
    return Map<String, dynamic>.from(body['template'] as Map);
  }

  Future<List<Map<String, dynamic>>> employeeLeaves(
    String token,
    String company,
    EmployeeRecord employee,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/employees/${employee.id}/leaves',
      token: token,
    );
    return (body['leaves'] as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
  }

  Future<Map<String, dynamic>> companyLeaveQueue(
    String token,
    String company, {
    String status = 'pending',
    int page = 1,
    int pageSize = 50,
  }) => _request(
    'GET',
    '/v1/companies/$company/leaves',
    token: token,
    queryParameters: {
      'status': status,
      'page': '$page',
      'page_size': '$pageSize',
    },
  );

  Future<Map<String, dynamic>> companyLeaveCalendar(
    String token,
    String company, {
    required String from,
    required String to,
    required String status,
    String? day,
    int page = 1,
    int pageSize = 50,
  }) {
    final queryParameters = <String, String>{
      'from': from,
      'to': to,
      'status': status,
      'page': '$page',
      'page_size': '$pageSize',
    };
    if (day != null) queryParameters['day'] = day;
    return _request(
      'GET',
      '/v1/companies/$company/leaves/calendar',
      token: token,
      queryParameters: queryParameters,
    );
  }

  Future<List<Map<String, dynamic>>> companyLeavePayPolicies(
    String token,
    String company, {
    required String onDate,
  }) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/leaves/pay-policies',
      token: token,
      queryParameters: {'on': onDate},
    );
    return (body['policies'] as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList(growable: false);
  }

  Future<Map<String, dynamic>> setCompanyLeavePayPolicy(
    String token,
    String company, {
    required String operation,
    required String leaveType,
    required int paidBasisPoints,
    required String unitBasis,
    required int unitsPerPayrollPeriod,
    required String effectiveFrom,
  }) => _request(
    'POST',
    '/v1/companies/$company/leaves/pay-policies',
    token: token,
    headers: {'x-operation-id': operation},
    body: {
      'leave_type': leaveType,
      'paid_basis_points': paidBasisPoints,
      'unit_basis': unitBasis,
      'units_per_payroll_period': unitsPerPayrollPeriod,
      'effective_from': effectiveFrom,
    },
  );

  Future<List<Map<String, dynamic>>> companyLeaveBalancePolicies(
    String token,
    String company, {
    String? leaveType,
  }) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/leaves/balance-policies',
      token: token,
      queryParameters: {
        if (leaveType != null) 'leave_type': leaveType,
      },
    );
    return (body['policies'] as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList(growable: false);
  }

  Future<Map<String, dynamic>> createCompanyLeaveBalancePolicy(
    String token,
    String company, {
    required String operationId,
    required String leaveType,
    required String effectiveFrom,
    required Map<String, dynamic> configuration,
  }) async {
    final body = await _request(
      'POST',
      '/v1/companies/$company/leaves/balance-policies',
      token: token,
      headers: {'x-operation-id': operationId},
      body: {
        'leave_type': leaveType,
        'effective_from': effectiveFrom,
        'configuration': configuration,
      },
    );
    return Map<String, dynamic>.from(body['policy'] as Map);
  }

  Future<Map<String, dynamic>> employeeLeaveBalance(
    String token,
    String company,
    EmployeeRecord employee, {
    required String leaveType,
    required String asOf,
  }) => _request(
    'GET',
    '/v1/companies/$company/employees/${employee.id}/leave-balances',
    token: token,
    queryParameters: {'leave_type': leaveType, 'as_of': asOf},
  );

  Future<Map<String, dynamic>> accrueEmployeeLeaveBalance(
    String token,
    String company,
    EmployeeRecord employee, {
    required String operationId,
    required int ledgerVersion,
    required String leaveType,
    required String throughDate,
  }) => _request(
    'POST',
    '/v1/companies/$company/employees/${employee.id}/leave-balances/accruals',
    token: token,
    headers: {
      'x-operation-id': operationId,
      'if-match': '$ledgerVersion',
    },
    body: {'leave_type': leaveType, 'through_date': throughDate},
  );

  Future<Map<String, dynamic>> employeeLeaveBalanceAllocationCandidates(
    String token,
    String company,
    EmployeeRecord employee, {
    required String leaveType,
    required String effectiveOn,
  }) => _request(
    'GET',
    '/v1/companies/$company/employees/${employee.id}/leave-balances/allocation-candidates',
    token: token,
    queryParameters: {
      'leave_type': leaveType,
      'effective_on': effectiveOn,
    },
  );

  Future<Map<String, dynamic>> adjustEmployeeLeaveBalance(
    String token,
    String company,
    EmployeeRecord employee, {
    required String operationId,
    required int ledgerVersion,
    required String leaveType,
    required String amount,
    required String unit,
    required String effectiveOn,
    required Map<String, String> source,
    required String reason,
    List<Map<String, String>>? allocations,
  }) => _request(
    'POST',
    '/v1/companies/$company/employees/${employee.id}/leave-balances/adjustments',
    token: token,
    headers: {
      'x-operation-id': operationId,
      'if-match': '$ledgerVersion',
    },
    body: {
      'leave_type': leaveType,
      'amount': amount,
      'unit': unit,
      'effective_on': effectiveOn,
      'source': source,
      'reason': reason,
      if (allocations != null) 'allocations': allocations,
    },
  );

  Future<Map<String, dynamic>> prepareEmployeeLeaveBalanceOpening(
    String token,
    String company,
    EmployeeRecord employee, {
    required String operationId,
    required String leaveType,
    required String amount,
    required String unit,
    required String effectiveOn,
    required Map<String, String> source,
    required String reason,
  }) => _request(
    'POST',
    '/v1/companies/$company/employees/${employee.id}/leave-balances/opening-imports',
    token: token,
    headers: {'x-operation-id': operationId},
    body: {
      'leave_type': leaveType,
      'amount': amount,
      'unit': unit,
      'effective_on': effectiveOn,
      'source': source,
      'reason': reason,
    },
  );

  Future<List<Map<String, dynamic>>> employeeLeaveBalanceOpeningRequests(
    String token,
    String company,
    EmployeeRecord employee,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/employees/${employee.id}/leave-balances/opening-imports',
      token: token,
    );
    return (body['requests'] as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList(growable: false);
  }

  Future<Map<String, dynamic>> reviewEmployeeLeaveBalanceOpening(
    String token,
    String company,
    EmployeeRecord employee,
    String requestId, {
    required String decision,
    required int ledgerVersion,
    required String operationId,
  }) => _request(
    'POST',
    '/v1/companies/$company/employees/${employee.id}/leave-balances/opening-imports/$requestId/review',
    token: token,
    headers: {
      'if-match': '$ledgerVersion',
      'x-operation-id': operationId,
    },
    body: {'decision': decision},
  );

  Future<List<Map<String, dynamic>>> companyNightShiftAllowancePolicies(
    String token,
    String company,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/payroll/night-shift-allowance-policies',
      token: token,
    );
    return (body['policies'] as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList(growable: false);
  }

  Future<Map<String, dynamic>> configureCompanyNightShiftAllowancePolicy(
    String token,
    String company, {
    required String operation,
    required String effectiveFrom,
    required String lbpPerHour,
    required String usdPerHour,
  }) => _request(
    'POST',
    '/v1/companies/$company/payroll/night-shift-allowance-policies',
    token: token,
    headers: {'x-operation-id': operation},
    body: {
      'effective_from': effectiveFrom,
      'lbp_per_hour': lbpPerHour,
      'usd_per_hour': usdPerHour,
    },
  );

  Future<List<Map<String, dynamic>>> companyNssfDeductionPolicies(
    String token,
    String company,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/payroll/nssf-deduction-policies',
      token: token,
    );
    return (body['policies'] as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList(growable: false);
  }

  Future<Map<String, dynamic>> configureCompanyNssfDeductionPolicy(
    String token,
    String company, {
    required String operation,
    required String effectiveFrom,
    required String currency,
    required int employeeRateBasisPoints,
    required int? employerRateBasisPoints,
    required String? wageBaseCap,
    required List<String> eligibleEarningCodes,
    required String legalReference,
    required String legalSourceUrl,
    required String legalReviewedOn,
  }) => _request(
    'POST',
    '/v1/companies/$company/payroll/nssf-deduction-policies',
    token: token,
    headers: {'x-operation-id': operation},
    body: {
      'effective_from': effectiveFrom,
      'currency': currency,
      'employee_rate_basis_points': employeeRateBasisPoints,
      'employer_rate_basis_points': employerRateBasisPoints,
      'wage_base_cap': wageBaseCap,
      'eligible_earning_codes': eligibleEarningCodes,
      'legal_reference': legalReference,
      'legal_source_url': legalSourceUrl,
      'legal_reviewed_on': legalReviewedOn,
    },
  );

  Future<List<Map<String, dynamic>>> companyPayrollIncomeTaxPolicies(
    String token,
    String company,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/payroll/income-tax-policies',
      token: token,
    );
    return (body['policies'] as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList(growable: false);
  }

  Future<Map<String, dynamic>> configureCompanyPayrollIncomeTaxPolicy(
    String token,
    String company, {
    required String operation,
    required Map<String, Object?> policy,
  }) => _request(
    'POST',
    '/v1/companies/$company/payroll/income-tax-policies',
    token: token,
    headers: {'x-operation-id': operation},
    body: policy,
  );

  Future<List<Map<String, dynamic>>> companyPayrollTaxFxRates(
    String token,
    String company,
    String taxMonth,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/payroll/income-tax-fx-rates',
      token: token,
      queryParameters: {'tax_month': taxMonth},
    );
    return (body['rates'] as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList(growable: false);
  }

  Future<Map<String, dynamic>> configureCompanyPayrollTaxFxRate(
    String token,
    String company, {
    required String operation,
    required Map<String, Object?> rate,
  }) => _request(
    'POST',
    '/v1/companies/$company/payroll/income-tax-fx-rates',
    token: token,
    headers: {'x-operation-id': operation},
    body: rate,
  );

  Future<List<Map<String, dynamic>>> companyAbsenceDeductionPolicies(
    String token,
    String company,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/payroll/absence-deduction-policies',
      token: token,
    );
    return (body['policies'] as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList(growable: false);
  }

  Future<Map<String, dynamic>> configureCompanyAbsenceDeductionPolicy(
    String token,
    String company, {
    required String operation,
    required String effectiveFrom,
    required String basis,
  }) => _request(
    'POST',
    '/v1/companies/$company/payroll/absence-deduction-policies',
    token: token,
    headers: {'x-operation-id': operation},
    body: {'effective_from': effectiveFrom, 'basis': basis},
  );

  Future<List<Map<String, dynamic>>> companyLatenessDeductionPolicies(
    String token,
    String company,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/payroll/lateness-deduction-policies',
      token: token,
    );
    return (body['policies'] as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList(growable: false);
  }

  Future<Map<String, dynamic>> configureCompanyLatenessDeductionPolicy(
    String token,
    String company, {
    required String operation,
    required String effectiveFrom,
  }) => _request(
    'POST',
    '/v1/companies/$company/payroll/lateness-deduction-policies',
    token: token,
    headers: {'x-operation-id': operation},
    body: {'effective_from': effectiveFrom},
  );

  Future<List<Map<String, dynamic>>> companyEarlyDepartureDeductionPolicies(
    String token,
    String company,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/payroll/early-departure-deduction-policies',
      token: token,
    );
    return (body['policies'] as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList(growable: false);
  }

  Future<Map<String, dynamic>> configureCompanyEarlyDepartureDeductionPolicy(
    String token,
    String company, {
    required String operation,
    required String effectiveFrom,
  }) => _request(
    'POST',
    '/v1/companies/$company/payroll/early-departure-deduction-policies',
    token: token,
    headers: {'x-operation-id': operation},
    body: {'effective_from': effectiveFrom},
  );

  Future<List<Map<String, dynamic>>> companyPayrollPeriods(
    String token,
    String company, {
    int offset = 0,
    int limit = 50,
  }) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/payroll/periods',
      token: token,
      queryParameters: {'offset': '$offset', 'limit': '$limit'},
    );
    return (body['periods'] as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList(growable: false);
  }

  Future<Map<String, dynamic>> createCompanyPayrollPeriod(
    String token,
    String company, {
    required String operation,
    required String name,
    required String frequency,
    required String startsOn,
    required String endsOn,
    String? salaryProrationBasis,
  }) => _request(
    'POST',
    '/v1/companies/$company/payroll/periods',
    token: token,
    headers: {'x-operation-id': operation},
    body: {
      'name': name,
      'frequency': frequency,
      'starts_on': startsOn,
      'ends_on': endsOn,
      'salary_proration_basis': salaryProrationBasis,
    },
  );

  Future<List<Map<String, dynamic>>> companyPayrollRuns(
    String token,
    String company,
    String period,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/payroll/periods/$period/runs',
      token: token,
    );
    return (body['runs'] as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList(growable: false);
  }

  Future<Map<String, dynamic>> createCompanyPayrollDraftRun(
    String token,
    String company,
    String period, {
    required String operation,
  }) => _request(
    'POST',
    '/v1/companies/$company/payroll/periods/$period/runs',
    token: token,
    headers: {'x-operation-id': operation},
  );

  Future<Map<String, dynamic>> createCompanyPayrollValidationRetry(
    String token,
    String company,
    String period,
    String run, {
    required String operation,
  }) => _request(
    'POST',
    '/v1/companies/$company/payroll/periods/$period/runs/$run/revalidate',
    token: token,
    headers: {'x-operation-id': operation},
    body: const {},
  );

  Future<Map<String, dynamic>> calculateCompanyPayrollRun(
    String token,
    String company,
    String period,
    String run, {
    required String operation,
  }) => _request(
    'POST',
    '/v1/companies/$company/payroll/periods/$period/runs/$run/calculate',
    token: token,
    headers: {'x-operation-id': operation},
  );

  Future<Map<String, dynamic>> recalculateCompanyPayrollEmployees(
    String token,
    String company,
    String period,
    String run,
    List<String> employeeIds, {
    required String operation,
  }) async {
    final body = await _request(
      'POST',
      '/v1/companies/$company/payroll/periods/$period/runs/$run/recalculate',
      token: token,
      headers: {'x-operation-id': operation},
      body: {'employee_ids': employeeIds},
    );
    return Map<String, dynamic>.from(body['calculation'] as Map);
  }

  Future<Map<String, dynamic>> importCompanyPayrollAttendance(
    String token,
    String company,
    String period,
    String run, {
    required String operation,
  }) async {
    final body = await _request(
      'POST',
      '/v1/companies/$company/payroll/periods/$period/runs/$run/attendance',
      token: token,
      headers: {'x-operation-id': operation},
    );
    return Map<String, dynamic>.from(body['import'] as Map);
  }

  Future<Map<String, dynamic>> importCompanyPayrollCommissions(
    String token,
    String company,
    String period,
    String run,
    List<Map<String, String>> commissions, {
    required String operation,
  }) async {
    final body = await _request(
      'POST',
      '/v1/companies/$company/payroll/periods/$period/runs/$run/commissions',
      token: token,
      headers: {'x-operation-id': operation},
      body: {'commissions': commissions},
    );
    return Map<String, dynamic>.from(body['import'] as Map);
  }

  Future<Map<String, dynamic>> importCompanyPayrollBonuses(
    String token,
    String company,
    String period,
    String run,
    List<Map<String, String>> bonuses, {
    required String operation,
  }) async {
    final body = await _request(
      'POST',
      '/v1/companies/$company/payroll/periods/$period/runs/$run/bonuses',
      token: token,
      headers: {'x-operation-id': operation},
      body: {'bonuses': bonuses},
    );
    return Map<String, dynamic>.from(body['import'] as Map);
  }

  Future<Map<String, dynamic>> importCompanyPayrollIncentives(
    String token,
    String company,
    String period,
    String run,
    List<Map<String, String>> incentives, {
    required String operation,
  }) async {
    final body = await _request(
      'POST',
      '/v1/companies/$company/payroll/periods/$period/runs/$run/incentives',
      token: token,
      headers: {'x-operation-id': operation},
      body: {'incentives': incentives},
    );
    return Map<String, dynamic>.from(body['import'] as Map);
  }

  Future<Map<String, dynamic>> importCompanyPayrollCustomEarnings(
    String token,
    String company,
    String period,
    String run,
    List<Map<String, String>> earnings, {
    required String operation,
  }) async {
    final body = await _request(
      'POST',
      '/v1/companies/$company/payroll/periods/$period/runs/$run/custom-earnings',
      token: token,
      headers: {'x-operation-id': operation},
      body: {'earnings': earnings},
    );
    return Map<String, dynamic>.from(body['import'] as Map);
  }

  Future<Map<String, dynamic>> importCompanyApprovedLegalDeductions(
    String token,
    String company,
    String period,
    String run,
    List<Map<String, String>> deductions, {
    required String operation,
  }) async {
    final body = await _request(
      'POST',
      '/v1/companies/$company/payroll/periods/$period/runs/$run/approved-legal-deductions',
      token: token,
      headers: {'x-operation-id': operation},
      body: {'deductions': deductions},
    );
    return Map<String, dynamic>.from(body['import'] as Map);
  }

  Future<Map<String, dynamic>> importCompanyCustomDeductions(
    String token,
    String company,
    String period,
    String run,
    List<Map<String, String>> deductions, {
    required String operation,
  }) async {
    final body = await _request(
      'POST',
      '/v1/companies/$company/payroll/periods/$period/runs/$run/custom-deductions',
      token: token,
      headers: {'x-operation-id': operation},
      body: {'deductions': deductions},
    );
    return Map<String, dynamic>.from(body['import'] as Map);
  }

  Future<Map<String, dynamic>> companyPayrollRunDetails(
    String token,
    String company,
    String period,
    String run,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/payroll/periods/$period/runs/$run',
      token: token,
    );
    return Map<String, dynamic>.from(body['details'] as Map);
  }

  Future<Map<String, dynamic>> transitionCompanyPayrollRun(
    String token,
    String company,
    String period,
    String run, {
    required String operation,
    required String status,
  }) async {
    final body = await _request(
      'POST',
      '/v1/companies/$company/payroll/periods/$period/runs/$run/transition',
      token: token,
      headers: {'x-operation-id': operation},
      body: {'status': status},
    );
    return Map<String, dynamic>.from(body['transition'] as Map);
  }

  Future<Map<String, dynamic>> requestCompanyPayrollCorrection(
    String token,
    String company,
    String period,
    String run, {
    required String operation,
    required String reason,
  }) async {
    final body = await _request(
      'POST',
      '/v1/companies/$company/payroll/periods/$period/runs/$run/corrections',
      token: token,
      headers: {'x-operation-id': operation},
      body: {'reason': reason},
    );
    return Map<String, dynamic>.from(body['correction'] as Map);
  }

  Future<Map<String, dynamic>> decideCompanyPayrollCorrection(
    String token,
    String company,
    String period,
    String run,
    String correction, {
    required String operation,
    required String decision,
  }) async {
    final body = await _request(
      'POST',
      '/v1/companies/$company/payroll/periods/$period/runs/$run/corrections/$correction/decision',
      token: token,
      headers: {'x-operation-id': operation},
      body: {'decision': decision},
    );
    return Map<String, dynamic>.from(body['correction'] as Map);
  }

  Future<Map<String, dynamic>> recordCompanyPayrollPayment(
    String token,
    String company,
    String period,
    String run, {
    required String operation,
    required List<Map<String, String>> payments,
  }) async {
    final body = await _request(
      'POST',
      '/v1/companies/$company/payroll/periods/$period/runs/$run/payment',
      token: token,
      headers: {'x-operation-id': operation},
      body: {'payments': payments},
    );
    return Map<String, dynamic>.from(body['payment'] as Map);
  }

  Future<Map<String, dynamic>> exportCompanyPayrollRunAccounting(
    String token,
    String company,
    String period,
    String run, {
    required String operation,
  }) async {
    final body = await _request(
      'POST',
      '/v1/companies/$company/payroll/periods/$period/runs/$run/accounting-export',
      token: token,
      headers: {'x-operation-id': operation},
      body: const {},
    );
    return Map<String, dynamic>.from(body['export'] as Map);
  }

  Future<Map<String, dynamic>> downloadCompanyPayrollAccountingExport(
    String token,
    String company,
    String period,
    String run,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/payroll/periods/$period/runs/$run/accounting-export',
      token: token,
    );
    return Map<String, dynamic>.from(body['export'] as Map);
  }

  Future<void> decideCompanyLeaveRequest(
    String token,
    String company,
    Map<String, dynamic> leave,
    String operation,
    String status,
  ) async {
    await _request(
      'PATCH',
      '/v1/companies/$company/employees/${leave['employee_id']}/leaves/${leave['id']}/status',
      token: token,
      body: {'status': status},
      headers: {'x-operation-id': operation, 'if-match': '${leave['version']}'},
    );
  }

  Future<List<Map<String, dynamic>>> employeeLeaveAttachments(
    String token,
    String company,
    Map<String, dynamic> leave,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/employees/${leave['employee_id']}/leaves/${leave['id']}/attachments',
      token: token,
    );
    return (body['attachments'] as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
  }

  Future<Map<String, dynamic>> uploadLeaveMedicalAttachment(
    String token,
    String company,
    Map<String, dynamic> leave,
    String operation,
    Map<String, Object?> fields,
  ) async {
    final body = await _request(
      'POST',
      '/v1/companies/$company/employees/${leave['employee_id']}/leaves/${leave['id']}/attachments',
      token: token,
      body: fields,
      headers: {
        'x-operation-id': operation,
        'if-match': '${leave['employee_version']}',
      },
    );
    return Map<String, dynamic>.from(body['attachment'] as Map);
  }

  Future<Map<String, dynamic>> downloadLeaveMedicalAttachment(
    String token,
    String company,
    Map<String, dynamic> leave,
    String attachmentId,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/employees/${leave['employee_id']}/leaves/${leave['id']}/attachments/$attachmentId',
      token: token,
    );
    return Map<String, dynamic>.from(body['attachment'] as Map);
  }

  Future<Map<String, dynamic>> addEmployeeLeave(
    String token,
    String company,
    EmployeeRecord employee,
    String operation,
    Map<String, Object?> fields,
  ) async {
    final body = await _request(
      'POST',
      '/v1/companies/$company/employees/${employee.id}/leaves',
      token: token,
      body: fields,
      headers: {'x-operation-id': operation, 'if-match': '${employee.version}'},
    );
    return Map<String, dynamic>.from(body['leave'] as Map);
  }

  Future<void> setEmployeeLeaveStatus(
    String token,
    String company,
    EmployeeRecord employee,
    Map<String, dynamic> leave,
    String operation,
    String status,
  ) async {
    await _request(
      'PATCH',
      '/v1/companies/$company/employees/${employee.id}/leaves/${leave['id']}/status',
      token: token,
      body: {'status': status},
      headers: {'x-operation-id': operation, 'if-match': '${leave['version']}'},
    );
  }

  Future<List<Map<String, dynamic>>> employeeLoans(
    String token,
    String company,
    EmployeeRecord employee,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/employees/${employee.id}/loans',
      token: token,
    );
    return (body['loans'] as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
  }

  Future<Map<String, dynamic>> addEmployeeLoan(
    String token,
    String company,
    EmployeeRecord employee,
    String operation,
    Map<String, Object?> fields,
  ) async {
    final body = await _request(
      'POST',
      '/v1/companies/$company/employees/${employee.id}/loans',
      token: token,
      body: fields,
      headers: {'x-operation-id': operation, 'if-match': '${employee.version}'},
    );
    return Map<String, dynamic>.from(body['loan'] as Map);
  }

  Future<Map<String, dynamic>> setEmployeeLoanStatus(
    String token,
    String company,
    EmployeeRecord employee,
    Map<String, dynamic> loan,
    String operation,
    String status,
  ) async {
    final body = await _request(
      'PATCH',
      '/v1/companies/$company/employees/${employee.id}/loans/${loan['id']}/status',
      token: token,
      body: {'status': status},
      headers: {'x-operation-id': operation, 'if-match': '${loan['version']}'},
    );
    return Map<String, dynamic>.from(body['loan'] as Map);
  }

  Future<Map<String, dynamic>> recordEmployeeLoanPayment(
    String token,
    String company,
    EmployeeRecord employee,
    Map<String, dynamic> loan,
    String operation,
    Map<String, Object?> fields,
  ) async {
    final body = await _request(
      'POST',
      '/v1/companies/$company/employees/${employee.id}/loans/${loan['id']}/payments',
      token: token,
      body: fields,
      headers: {'x-operation-id': operation, 'if-match': '${loan['version']}'},
    );
    return Map<String, dynamic>.from(body['loan'] as Map);
  }

  Future<List<Map<String, dynamic>>> employeeLoanHistory(
    String token,
    String company,
    EmployeeRecord employee,
    String loanId,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/employees/${employee.id}/loans/$loanId/history',
      token: token,
    );
    return (body['history'] as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
  }

  Future<Map<String, dynamic>> recordPayrollLoanCollectionEvidence(
    String token,
    String company,
    String run,
    String employeeId,
    String loanId,
    String installmentId,
    int lineNo,
    String paymentId,
    String currency,
    String amount,
    String evidenceReference,
    String operation,
  ) async {
    final body = await _request(
      'POST',
      '/v1/companies/$company/payroll/runs/$run/loan-collections',
      token: token,
      body: {
        'employee_id': employeeId,
        'loan_id': loanId,
        'installment_id': installmentId,
        'line_no': lineNo,
        'payment_id': paymentId,
        'currency': currency,
        'amount': amount,
        'evidence_reference': evidenceReference,
      },
      headers: {'x-operation-id': operation},
    );
    return Map<String, dynamic>.from(body['evidence'] as Map);
  }

  Future<Map<String, dynamic>> approvePayrollLoanCollectionEvidence(
    String token,
    String company,
    String run,
    String evidenceId,
    String operation,
  ) async {
    final body = await _request(
      'POST',
      '/v1/companies/$company/payroll/runs/$run/loan-collections/$evidenceId/approve',
      token: token,
      body: const <String, Object?>{},
      headers: {'x-operation-id': operation},
    );
    return Map<String, dynamic>.from(body['settlement'] as Map);
  }

  Future<Map<String, dynamic>> reversePayrollLoanCollection(
    String token,
    String company,
    String run,
    String evidenceId,
    String reason,
    String operation,
  ) async {
    final body = await _request(
      'POST',
      '/v1/companies/$company/payroll/runs/$run/loan-collections/$evidenceId/reverse',
      token: token,
      body: {'reason': reason},
      headers: {'x-operation-id': operation},
    );
    return Map<String, dynamic>.from(body['reversal'] as Map);
  }

  Future<EmployeeExpenseClaimsDirectory> employeeExpenseClaims(
    String token,
    String company,
    EmployeeRecord employee,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/employees/${employee.id}/expense-claims',
      token: token,
    );
    final rawClaims = body['claims'];
    final rawCapabilities = body['capabilities'];
    if (rawClaims is! List || rawCapabilities is! Map) {
      throw const FormatException('Invalid expense claims response');
    }
    final capabilities = Map<String, dynamic>.from(rawCapabilities);
    return (
      claims: [
        for (final row in rawClaims)
          _expenseClaimMetadata(row as Map),
      ],
      canRead: capabilities['can_read'] == true,
      canCreateDraft: capabilities['can_create_draft'] == true,
      canReviseDraft: capabilities['can_revise_draft'] == true,
      canWithdrawDraft: capabilities['can_withdraw_draft'] == true,
      canSubmit: capabilities['can_submit'] == true,
      canReview: capabilities['can_review'] == true,
    );
  }

  Future<MyExpenseClaimsResult> myExpenseClaims(
    String token,
    String company,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/my-expense-claims',
      token: token,
    );
    return MyExpenseClaimsResult.fromJson(body);
  }

  Future<MyExpenseClaimChoices> myExpenseClaimChoices(
    String token,
    String company,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/my-expense-claim-choices',
      token: token,
    );
    final rawCategories = body['categories'];
    final rawCurrencies = body['currencies'];
    final capabilities = body['capabilities'];
    if (rawCategories is! List || rawCurrencies is! List ||
        capabilities is! Map || capabilities['can_read_choices'] is! bool) {
      throw const FormatException('Invalid self-service expense choices');
    }
    return MyExpenseClaimChoices(
      categories: [
        for (final value in rawCategories)
          _expenseClaimCategoryChoice(Map<String, dynamic>.from(value as Map)),
      ],
      currencies: [
        for (final value in rawCurrencies)
          _expenseClaimCurrencyCode(value as String),
      ],
      canReadChoices: capabilities['can_read_choices'] == true,
    );
  }

  Future<Map<String, dynamic>> createMyExpenseClaimDraft(
    String token,
    String company,
    int employeeVersion,
    String operation,
    Map<String, Object?> fields,
  ) async {
    final body = await _request(
      'POST',
      '/v1/companies/$company/my-expense-claims',
      token: token,
      body: fields,
      headers: {
        'x-operation-id': operation,
        'if-match': '$employeeVersion',
      },
    );
    return _expenseClaimMutationReceipt(body['claim'] as Map);
  }

  Future<Map<String, dynamic>> myExpenseClaimDetail(
    String token,
    String company,
    String claimId,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/my-expense-claims/$claimId',
      token: token,
    );
    return _myExpenseClaimDetail(body);
  }

  Future<Map<String, dynamic>> reviseMyExpenseClaim(
    String token,
    String company,
    String claimId,
    int claimVersion,
    String operation,
    Map<String, Object?> fields,
  ) => _myExpenseClaimMutation(
    token, company, claimId, 'revisions', claimVersion, operation, fields,
  );

  Future<Map<String, dynamic>> correctMyExpenseClaim(
    String token,
    String company,
    String claimId,
    int claimVersion,
    String operation,
    Map<String, Object?> fields,
  ) => _myExpenseClaimMutation(
    token, company, claimId, 'corrections', claimVersion, operation, fields,
  );

  Future<Map<String, dynamic>> submitMyExpenseClaim(
    String token,
    String company,
    String claimId,
    int claimVersion,
    String operation, {
    required bool resubmit,
  }) => _myExpenseClaimMutation(
    token, company, claimId, resubmit ? 'resubmit' : 'submit',
    claimVersion, operation, const {},
  );

  Future<Map<String, dynamic>> withdrawMyExpenseClaim(
    String token,
    String company,
    String claimId,
    int claimVersion,
    String operation,
  ) async {
    final body = await _request(
      'POST',
      '/v1/companies/$company/my-expense-claims/$claimId/withdraw',
      token: token,
      headers: {
        'x-operation-id': operation,
        'if-match': '$claimVersion',
      },
    );
    return _expenseClaimMutationReceipt(body['claim'] as Map);
  }

  Future<Map<String, dynamic>> _myExpenseClaimMutation(
    String token,
    String company,
    String claimId,
    String action,
    int claimVersion,
    String operation,
    Map<String, Object?> fields,
  ) async {
    final body = await _request(
      'POST',
      '/v1/companies/$company/my-expense-claims/$claimId/$action',
      token: token,
      body: fields,
      headers: {
        'x-operation-id': operation,
        'if-match': '$claimVersion',
      },
    );
    return _expenseClaimMutationReceipt(body['claim'] as Map);
  }

  Future<ExpenseClaimCategoryChoices> expenseClaimDraftCategories(
    String token,
    String company, {
    required String? branchId,
  }) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/expense-claim-categories',
      token: token,
      queryParameters: branchId == null ? null : {'branch_id': branchId},
    );
    final raw = body['categories'];
    final capabilities = _expenseClaimChoiceCapabilities(body['capabilities']);
    if (raw is! List) throw const FormatException('Invalid expense categories');
    final choices = <ExpenseClaimCategoryChoice>[];
    for (final value in raw) {
      if (value is! Map) {
        throw const FormatException('Invalid expense category choice');
      }
      final row = Map<String, dynamic>.from(value);
      if (row.containsKey('active') && row['active'] is! bool) {
        throw const FormatException('Invalid expense category choice');
      }
      if (row['active'] == false) continue;
      choices.add(_expenseClaimCategoryChoice(row));
    }
    return (
      choices: choices,
      canReadChoices: capabilities.$1,
      canConfigure: capabilities.$2,
    );
  }

  Future<ExpenseClaimCurrencyChoices> expenseClaimDraftCurrencies(
    String token,
    String company, {
    required String? branchId,
  }) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/expense-claim-currencies',
      token: token,
      queryParameters: branchId == null ? null : {'branch_id': branchId},
    );
    final raw = body['currencies'];
    if (raw is! List) throw const FormatException('Invalid expense currencies');
    final capabilities = _expenseClaimChoiceCapabilities(body['capabilities']);
    final choices = <String>[];
    for (final value in raw) {
      if (value is String) {
        choices.add(_expenseClaimCurrencyCode(value));
        continue;
      }
      if (value is Map) {
        final row = Map<String, dynamic>.from(value);
        if (row.containsKey('active') && row['active'] is! bool) {
          throw const FormatException('Invalid expense currency choice');
        }
        if (row['active'] == false) continue;
        final currency = row['currency'];
        if (currency is! String) {
          throw const FormatException('Invalid expense currency choice');
        }
        choices.add(_expenseClaimCurrencyCode(currency));
        continue;
      }
      throw const FormatException('Invalid expense currency choice');
    }
    return (
      choices: choices,
      canReadChoices: capabilities.$1,
      canConfigure: capabilities.$2,
    );
  }

  (bool, bool) _expenseClaimChoiceCapabilities(Object? value) {
    if (value is! Map) {
      throw const FormatException('Invalid expense choice capabilities');
    }
    final capabilities = Map<String, dynamic>.from(value);
    if (capabilities['can_read_choices'] is! bool ||
        capabilities['can_configure'] is! bool) {
      throw const FormatException('Invalid expense choice capabilities');
    }
    return (
      capabilities['can_read_choices'] as bool,
      capabilities['can_configure'] as bool,
    );
  }

  ExpenseClaimCategoryChoice _expenseClaimCategoryChoice(
    Map<String, dynamic> row,
  ) {
    final id = row['id'];
    final code = row['code'];
    final labelAr = row['label_ar'];
    final labelEn = row['label_en'];
    final labelFr = row['label_fr'];
    if (id is! String ||
        code is! String ||
        labelAr is! String ||
        labelEn is! String ||
        labelFr is! String) {
      throw const FormatException('Invalid expense category choice');
    }
    return ExpenseClaimCategoryChoice(
      id: id,
      code: code,
      labelAr: labelAr,
      labelEn: labelEn,
      labelFr: labelFr,
    );
  }

  String _expenseClaimCurrencyCode(String value) {
    if (!RegExp(r'^[A-Z]{3}$').hasMatch(value)) {
      throw const FormatException('Invalid expense currency choice');
    }
    return value;
  }

  Future<Map<String, dynamic>> employeeExpenseClaimDetail(
    String token,
    String company,
    EmployeeRecord employee,
    String claimId,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/employees/${employee.id}/expense-claims/$claimId',
      token: token,
    );
    return Map<String, dynamic>.from(body);
  }

  Future<Set<String>> activeExpenseClaimCategoryIds(
    String token,
    String company, {
    required String? branchId,
  }) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/expense-claim-categories',
      token: token,
      queryParameters: branchId == null ? null : {'branch_id': branchId},
    );
    final capabilities = body['capabilities'];
    if (capabilities is! Map || capabilities['can_read_choices'] != true) {
      throw const HostError(ApiFailure.forbidden);
    }
    final rows = body['categories'];
    if (rows is! List) {
      throw const FormatException('Invalid expense category choices');
    }
    final ids = <String>{};
    for (final value in rows) {
      if (value is! Map) {
        throw const FormatException('Invalid expense category choice');
      }
      final row = Map<String, dynamic>.from(value);
      final id = row['id'];
      final active = row['active'];
      if (id is! String ||
          (row.containsKey('active') && active is! bool)) {
        throw const FormatException('Invalid expense category choice');
      }
      if (active != false) ids.add(id);
    }
    return ids;
  }

  Future<Map<String, dynamic>> createEmployeeExpenseClaimDraft(
    String token,
    String company,
    EmployeeRecord employee,
    String operation,
    Map<String, Object?> fields,
  ) async {
    final body = await _request(
      'POST',
      '/v1/companies/$company/employees/${employee.id}/expense-claims',
      token: token,
      body: fields,
      headers: {
        'x-operation-id': operation,
        'if-match': '${employee.version}',
      },
    );
    return _expenseClaimMutationReceipt(body['claim'] as Map);
  }

  Future<Map<String, dynamic>> reviseEmployeeExpenseClaimDraft(
    String token,
    String company,
    EmployeeRecord employee,
    String claimId,
    int claimVersion,
    String operation,
    Map<String, Object?> fields,
  ) async {
    final body = await _request(
      'POST',
      '/v1/companies/$company/employees/${employee.id}/expense-claims/$claimId/revisions',
      token: token,
      body: fields,
      headers: {
        'x-operation-id': operation,
        'if-match': '$claimVersion',
      },
    );
    return _expenseClaimMutationReceipt(body['claim'] as Map);
  }

  Future<Map<String, dynamic>> withdrawEmployeeExpenseClaimDraft(
    String token,
    String company,
    EmployeeRecord employee,
    String claimId,
    int claimVersion,
    String operation,
  ) async {
    final body = await _request(
      'POST',
      '/v1/companies/$company/employees/${employee.id}/expense-claims/$claimId/withdraw',
      token: token,
      headers: {
        'x-operation-id': operation,
        'if-match': '$claimVersion',
      },
    );
    return _expenseClaimMutationReceipt(body['claim'] as Map);
  }

  Future<Map<String, dynamic>> expenseClaimCategories(
    String token,
    String company, {
    String? branchId,
  }) => _request(
    'GET',
    '/v1/companies/$company/expense-claim-categories',
    token: token,
    queryParameters: {if (branchId != null) 'branch_id': branchId},
  );

  Future<Map<String, dynamic>> saveExpenseClaimCategory(
    String token,
    String company,
    String operation,
    Map<String, Object?> fields, {
    String? categoryId,
    int? version,
  }) => _request(
    categoryId == null ? 'POST' : 'PATCH',
    '/v1/companies/$company/expense-claim-categories${categoryId == null ? '' : '/$categoryId'}',
    token: token,
    body: fields,
    headers: {
      'x-operation-id': operation,
      if (version != null) 'if-match': '$version',
    },
  );

  Future<Map<String, dynamic>> expenseClaimCurrencies(
    String token,
    String company, {
    String? branchId,
  }) => _request(
    'GET',
    '/v1/companies/$company/expense-claim-currencies',
    token: token,
    queryParameters: {if (branchId != null) 'branch_id': branchId},
  );

  Future<Map<String, dynamic>> saveExpenseClaimCurrency(
    String token,
    String company,
    String operation,
    Map<String, Object?> fields, {
    String? currency,
    int? version,
  }) => _request(
    currency == null ? 'POST' : 'PATCH',
    '/v1/companies/$company/expense-claim-currencies${currency == null ? '' : '/$currency'}',
    token: token,
    body: fields,
    headers: {
      'x-operation-id': operation,
      if (version != null) 'if-match': '$version',
    },
  );

  Future<Map<String, dynamic>> expenseClaimReviewPolicy(
    String token,
    String company, {
    String? branchId,
  }) => _request(
    'GET',
    '/v1/companies/$company/expense-claim-review-policies',
    token: token,
    queryParameters: {if (branchId != null) 'branch_id': branchId},
  );

  Future<Map<String, dynamic>> saveExpenseClaimReviewPolicy(
    String token,
    String company,
    String operation,
    Map<String, Object?> fields, {
    String? policyId,
    int? version,
  }) => _request(
    policyId == null ? 'POST' : 'PATCH',
    '/v1/companies/$company/expense-claim-review-policies${policyId == null ? '' : '/$policyId'}',
    token: token,
    body: fields,
    headers: {
      'x-operation-id': operation,
      if (version != null) 'if-match': '$version',
    },
  );

  Future<Map<String, dynamic>> submitEmployeeExpenseClaim(
    String token,
    String company,
    EmployeeRecord employee,
    String claimId,
    int claimVersion,
    String operation,
  ) => _request(
    'POST',
    '/v1/companies/$company/employees/${employee.id}/expense-claims/$claimId/submit',
    token: token,
    body: const {},
    headers: {'x-operation-id': operation, 'if-match': '$claimVersion'},
  );

  Future<Map<String, dynamic>> resubmitEmployeeExpenseClaim(
    String token,
    String company,
    EmployeeRecord employee,
    String claimId,
    int claimVersion,
    String operation,
  ) => _request(
    'POST',
    '/v1/companies/$company/employees/${employee.id}/expense-claims/$claimId/resubmit',
    token: token,
    body: const {},
    headers: {'x-operation-id': operation, 'if-match': '$claimVersion'},
  );

  Future<Map<String, dynamic>> correctEmployeeExpenseClaim(
    String token,
    String company,
    EmployeeRecord employee,
    String claimId,
    int claimVersion,
    String operation,
    Map<String, Object?> fields,
  ) => _request(
    'POST',
    '/v1/companies/$company/employees/${employee.id}/expense-claims/$claimId/corrections',
    token: token,
    body: fields,
    headers: {'x-operation-id': operation, 'if-match': '$claimVersion'},
  );

  Future<Map<String, dynamic>> reviewExpenseClaim(
    String token,
    String company,
    String employeeId,
    String claimId,
    int claimVersion,
    String operation, {
    required String decision,
    required String? reason,
  }) => _request(
    'POST',
    '/v1/companies/$company/employees/$employeeId/expense-claims/$claimId/review',
    token: token,
    body: {'decision': decision, 'reason': reason},
    headers: {'x-operation-id': operation, 'if-match': '$claimVersion'},
  );

  Future<Map<String, dynamic>> expenseClaimReviewQueue(
    String token,
    String company, {
    String? branchId,
  }) => _request(
    'GET',
    '/v1/companies/$company/expense-claim-review-queue',
    token: token,
    queryParameters: {if (branchId != null) 'branch_id': branchId},
  );

  Future<List<Map<String, dynamic>>> employeeAssets(
    String token,
    String company,
    EmployeeRecord employee,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/employees/${employee.id}/assets',
      token: token,
    );
    return (body['assets'] as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
  }

  Future<Map<String, dynamic>?> employeeProfilePhoto(
    String token,
    String company,
    EmployeeRecord employee,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/employees/${employee.id}/photo',
      token: token,
    );
    final photo = body['photo'];
    return photo == null ? null : Map<String, dynamic>.from(photo as Map);
  }

  Future<Map<String, dynamic>> setEmployeeProfilePhoto(
    String token,
    String company,
    EmployeeRecord employee,
    String operation,
    int photoVersion,
    String contentType,
    List<int> bytes,
  ) async {
    final body = await _request(
      'PUT',
      '/v1/companies/$company/employees/${employee.id}/photo',
      token: token,
      body: {
        'photo_version': photoVersion,
        'content_type': contentType,
        'content_base64': base64Encode(bytes),
      },
      headers: {'x-operation-id': operation, 'if-match': '${employee.version}'},
    );
    return Map<String, dynamic>.from(body['photo'] as Map);
  }

  Future<Map<String, dynamic>> assignEmployeeAsset(
    String token,
    String company,
    EmployeeRecord employee,
    String operation,
    Map<String, Object?> fields,
  ) async {
    final body = await _request(
      'POST',
      '/v1/companies/$company/employees/${employee.id}/assets',
      token: token,
      body: fields,
      headers: {'x-operation-id': operation, 'if-match': '${employee.version}'},
    );
    return Map<String, dynamic>.from(body['asset'] as Map);
  }

  Future<Map<String, dynamic>> setEmployeeAssetStatus(
    String token,
    String company,
    EmployeeRecord employee,
    Map<String, dynamic> asset,
    String operation,
    String status,
    String note,
  ) async {
    final body = await _request(
      'PATCH',
      '/v1/companies/$company/employees/${employee.id}/assets/${asset['id']}/status',
      token: token,
      body: {'status': status, 'note': note},
      headers: {'x-operation-id': operation, 'if-match': '${asset['version']}'},
    );
    return Map<String, dynamic>.from(body['asset'] as Map);
  }

  Future<List<Map<String, dynamic>>> employeeAssetHistory(
    String token,
    String company,
    EmployeeRecord employee,
    String assetId,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/employees/${employee.id}/assets/$assetId/history',
      token: token,
    );
    return (body['history'] as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
  }

  Future<List<Map<String, dynamic>>> employeePerformance(
    String token,
    String company,
    EmployeeRecord employee,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/employees/${employee.id}/performance',
      token: token,
    );
    return (body['reviews'] as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
  }

  Future<Map<String, dynamic>> recordEmployeePerformance(
    String token,
    String company,
    EmployeeRecord employee,
    String operation,
    Map<String, Object?> fields,
  ) async {
    final body = await _request(
      'POST',
      '/v1/companies/$company/employees/${employee.id}/performance',
      token: token,
      body: fields,
      headers: {'x-operation-id': operation, 'if-match': '${employee.version}'},
    );
    return Map<String, dynamic>.from(body['review'] as Map);
  }

  Future<List<Map<String, dynamic>>> employeePerformanceHistory(
    String token,
    String company,
    EmployeeRecord employee,
    String reviewId,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/employees/${employee.id}/performance/$reviewId/history',
      token: token,
    );
    return (body['history'] as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
  }

  Future<List<Map<String, dynamic>>> employeeTraining(
    String token,
    String company,
    EmployeeRecord employee,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/employees/${employee.id}/training',
      token: token,
    );
    return (body['training'] as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
  }

  Future<TrainingProvidersResult> trainingProviders(
    String token,
    String company,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/training/providers',
      token: token,
    );
    final capabilities = TrainingCatalogCapabilities.fromJson(
      Map<String, dynamic>.from(body['capabilities'] as Map),
    );
    return TrainingProvidersResult(
      providers: (body['providers'] as List)
          .map(
            (row) => TrainingProviderRecord.fromJson(
              Map<String, dynamic>.from(row as Map),
            ),
          )
          .toList(),
      capabilities: capabilities,
    );
  }

  Future<void> createTrainingProvider(
    String token,
    String company,
    String operation, {
    required String nameAr,
    required String nameEn,
    required String nameFr,
    required TrainingProviderStatus status,
  }) async {
    await _request(
      'POST',
      '/v1/companies/$company/training/providers',
      token: token,
      headers: {'x-operation-id': operation},
      body: {
        'name_ar': nameAr,
        'name_en': nameEn,
        'name_fr': nameFr,
        'status': status.name,
      },
    );
  }

  Future<void> updateTrainingProvider(
    String token,
    String company,
    String providerId,
    int version,
    String operation, {
    required String nameAr,
    required String nameEn,
    required String nameFr,
    required TrainingProviderStatus status,
  }) async {
    await _request(
      'PATCH',
      '/v1/companies/$company/training/providers/$providerId',
      token: token,
      headers: {
        'x-operation-id': operation,
        'if-match': '$version',
      },
      body: {
        'name_ar': nameAr,
        'name_en': nameEn,
        'name_fr': nameFr,
        'status': status.name,
      },
    );
  }

  Future<TrainingCoursesResult> trainingCourses(
    String token,
    String company,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/training/courses',
      token: token,
    );
    final capabilities = TrainingCatalogCapabilities.fromJson(
      Map<String, dynamic>.from(body['capabilities'] as Map),
    );
    return TrainingCoursesResult(
      courses: (body['courses'] as List)
          .map(
            (row) => TrainingCourseRecord.fromJson(
              Map<String, dynamic>.from(row as Map),
            ),
          )
          .toList(),
      capabilities: capabilities,
    );
  }

  Future<TrainingInstructorsResult> trainingInstructors(
    String token,
    String company, {
    String? providerId,
  }) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/training/instructors',
      token: token,
      queryParameters: {
        if (providerId != null) 'provider_id': providerId,
      },
    );
    return TrainingInstructorsResult(
      instructors: (body['instructors'] as List)
          .map(
            (row) => TrainingInstructorRecord.fromJson(
              Map<String, dynamic>.from(row as Map),
            ),
          )
          .toList(),
      capabilities: TrainingCatalogCapabilities.fromJson(
        Map<String, dynamic>.from(body['capabilities'] as Map),
      ),
    );
  }

  Future<void> createTrainingInstructor(
    String token,
    String company,
    String operation, {
    required String? providerId,
    required String nameAr,
    required String nameEn,
    required String nameFr,
    required TrainingInstructorStatus status,
  }) async {
    await _request(
      'POST',
      '/v1/companies/$company/training/instructors',
      token: token,
      headers: {'x-operation-id': operation},
      body: {
        'provider_id': providerId,
        'name_ar': nameAr,
        'name_en': nameEn,
        'name_fr': nameFr,
        'status': status.name,
      },
    );
  }

  Future<void> updateTrainingInstructor(
    String token,
    String company,
    String instructorId,
    int version,
    String operation, {
    required String? providerId,
    required String nameAr,
    required String nameEn,
    required String nameFr,
    required TrainingInstructorStatus status,
  }) async {
    await _request(
      'PATCH',
      '/v1/companies/$company/training/instructors/$instructorId',
      token: token,
      headers: {
        'x-operation-id': operation,
        'if-match': '$version',
      },
      body: {
        'provider_id': providerId,
        'name_ar': nameAr,
        'name_en': nameEn,
        'name_fr': nameFr,
        'status': status.name,
      },
    );
  }

  Future<void> createTrainingCourse(
    String token,
    String company,
    String operation, {
    required String? providerId,
    required String? code,
    required String nameAr,
    required String nameEn,
    required String nameFr,
    required String? descriptionAr,
    required String? descriptionEn,
    required String? descriptionFr,
    required TrainingCourseType trainingType,
    required TrainingCourseStatus status,
  }) async {
    await _request(
      'POST',
      '/v1/companies/$company/training/courses',
      token: token,
      headers: {'x-operation-id': operation},
      body: {
        'provider_id': providerId,
        'code': code,
        'name_ar': nameAr,
        'name_en': nameEn,
        'name_fr': nameFr,
        'description_ar': descriptionAr,
        'description_en': descriptionEn,
        'description_fr': descriptionFr,
        'training_type': trainingType.name,
        'status': status.name,
      },
    );
  }

  Future<void> setTrainingCourseType(
    String token,
    String company,
    TrainingCourseRecord course,
    String operation, {
    required TrainingCourseType trainingType,
  }) async {
    await _request(
      'PATCH',
      '/v1/companies/$company/training/courses/${course.id}/type',
      token: token,
      headers: {
        'x-operation-id': operation,
        'if-match': '${course.version}',
      },
      body: {'training_type': trainingType.name},
    );
  }

  Future<TrainingSessionsResult> trainingSessions(
    String token,
    String company, {
    String? branchId,
  }) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/training/sessions',
      token: token,
      queryParameters: {
        if (branchId != null) 'branch_id': branchId,
      },
    );
    return TrainingSessionsResult(
      sessions: (body['sessions'] as List)
          .map(
            (row) => TrainingSessionRecord.fromJson(
              Map<String, dynamic>.from(row as Map),
            ),
          )
          .toList(),
      capabilities: TrainingCatalogCapabilities.fromJson(
        Map<String, dynamic>.from(body['capabilities'] as Map),
      ),
    );
  }

  Future<void> createTrainingSession(
    String token,
    String company,
    String operation, {
    required String courseId,
    required String? branchId,
    required TrainingDeliveryMode deliveryMode,
    required String? location,
    required String startsAt,
    required String endsAt,
    required int? capacity,
    required TrainingSessionStatus status,
  }) async {
    await _request(
      'POST',
      '/v1/companies/$company/training/sessions',
      token: token,
      headers: {'x-operation-id': operation},
      body: {
        'course_id': courseId,
        'branch_id': branchId,
        'delivery_mode': deliveryMode.name,
        'location': location,
        'starts_at': startsAt,
        'ends_at': endsAt,
        'capacity': capacity,
        'status': status.name,
      },
    );
  }

  Future<void> updateTrainingSession(
    String token,
    String company,
    String sessionId,
    int version,
    String operation, {
    required String courseId,
    required String? branchId,
    required TrainingDeliveryMode deliveryMode,
    required String? location,
    required String startsAt,
    required String endsAt,
    required int? capacity,
    required TrainingSessionStatus status,
  }) async {
    await _request(
      'PATCH',
      '/v1/companies/$company/training/sessions/$sessionId',
      token: token,
      headers: {
        'x-operation-id': operation,
        'if-match': '$version',
      },
      body: {
        'course_id': courseId,
        'branch_id': branchId,
        'delivery_mode': deliveryMode.name,
        'location': location,
        'starts_at': startsAt,
        'ends_at': endsAt,
        'capacity': capacity,
        'status': status.name,
      },
    );
  }

  Future<Map<String, dynamic>> recordEmployeeTraining(
    String token,
    String company,
    EmployeeRecord employee,
    String operation,
    Map<String, Object?> fields,
  ) async {
    final body = await _request(
      'POST',
      '/v1/companies/$company/employees/${employee.id}/training',
      token: token,
      body: fields,
      headers: {'x-operation-id': operation, 'if-match': '${employee.version}'},
    );
    return Map<String, dynamic>.from(body['training'] as Map);
  }

  Future<Map<String, dynamic>> setEmployeeTrainingStatus(
    String token,
    String company,
    EmployeeRecord employee,
    Map<String, dynamic> training,
    String operation,
    String status,
    String note,
  ) async {
    final body = await _request(
      'PATCH',
      '/v1/companies/$company/employees/${employee.id}/training/${training['id']}/status',
      token: token,
      body: {'status': status, 'note': note},
      headers: {
        'x-operation-id': operation,
        'if-match': '${training['version']}',
      },
    );
    return Map<String, dynamic>.from(body['training'] as Map);
  }

  Future<List<Map<String, dynamic>>> employeeTrainingHistory(
    String token,
    String company,
    EmployeeRecord employee,
    String trainingId,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/employees/${employee.id}/training/$trainingId/history',
      token: token,
    );
    return (body['history'] as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
  }

  Future<List<Map<String, dynamic>>> employeeDisciplinaryRecords(
    String token,
    String company,
    EmployeeRecord employee,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/employees/${employee.id}/disciplinary',
      token: token,
    );
    return (body['records'] as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
  }

  Future<Map<String, dynamic>> recordEmployeeDisciplinary(
    String token,
    String company,
    EmployeeRecord employee,
    String operation,
    Map<String, Object?> fields,
  ) async {
    final body = await _request(
      'POST',
      '/v1/companies/$company/employees/${employee.id}/disciplinary',
      token: token,
      body: fields,
      headers: {'x-operation-id': operation, 'if-match': '${employee.version}'},
    );
    return Map<String, dynamic>.from(body['record'] as Map);
  }

  Future<Map<String, dynamic>> closeEmployeeDisciplinaryRecord(
    String token,
    String company,
    EmployeeRecord employee,
    Map<String, dynamic> record,
    String operation,
    String note,
  ) async {
    final body = await _request(
      'PATCH',
      '/v1/companies/$company/employees/${employee.id}/disciplinary/${record['id']}/status',
      token: token,
      body: {'status': 'closed', 'note': note},
      headers: {
        'x-operation-id': operation,
        'if-match': '${record['version']}',
      },
    );
    return Map<String, dynamic>.from(body['record'] as Map);
  }

  Future<List<Map<String, dynamic>>> employeeDisciplinaryHistory(
    String token,
    String company,
    EmployeeRecord employee,
    String recordId,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/employees/${employee.id}/disciplinary/$recordId/history',
      token: token,
    );
    return (body['history'] as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
  }

  Future<List<Map<String, dynamic>>> employeeDocuments(
    String token,
    String company,
    EmployeeRecord employee,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/employees/${employee.id}/documents',
      token: token,
    );
    return (body['documents'] as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
  }

  Future<Map<String, dynamic>> uploadEmployeeDocument(
    String token,
    String company,
    EmployeeRecord employee,
    String operation,
    Map<String, Object?> fields, {
    required int version,
  }) async {
    final body = await _request(
      'POST',
      '/v1/companies/$company/employees/${employee.id}/documents',
      token: token,
      body: fields,
      headers: {'x-operation-id': operation, 'if-match': '$version'},
    );
    return Map<String, dynamic>.from(body['document'] as Map);
  }

  Future<Map<String, dynamic>> uploadSignedContractDocument(
    String token,
    String company,
    EmployeeRecord employee,
    Map<String, dynamic> contract,
    String operation,
    Map<String, Object?> fields, {
    required int employeeVersion,
  }) async {
    final body = await _request(
      'POST',
      '/v1/companies/$company/employees/${employee.id}/contracts/${contract['id']}/signed-file',
      token: token,
      body: {...fields, 'contract_version': contract['version']},
      headers: {'x-operation-id': operation, 'if-match': '$employeeVersion'},
    );
    return Map<String, dynamic>.from(body['document'] as Map);
  }

  Future<Map<String, dynamic>> downloadEmployeeDocument(
    String token,
    String company,
    EmployeeRecord employee,
    String documentId,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/employees/${employee.id}/documents/$documentId/content',
      token: token,
    );
    return Map<String, dynamic>.from(body['document'] as Map);
  }

  Future<void> archiveEmployeeDocument(
    String token,
    String company,
    EmployeeRecord employee,
    Map<String, dynamic> document,
    String operation,
  ) async {
    await _request(
      'PATCH',
      '/v1/companies/$company/employees/${employee.id}/documents/${document['id']}/archive',
      token: token,
      headers: {
        'x-operation-id': operation,
        'if-match': '${document['version']}',
      },
    );
  }

  Future<List<Map<String, dynamic>>> employeeHistory(
    String token,
    String company,
    EmployeeRecord employee,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/employees/${employee.id}/history',
      token: token,
    );
    return (body['history'] as List).cast<Map<String, dynamic>>();
  }

  Future<Map<String, dynamic>> employeeServiceHistory(
    String token,
    String company,
    EmployeeRecord employee,
  ) => _request(
    'GET',
    '/v1/companies/$company/employees/${employee.id}/service-history',
    token: token,
  );

  Future<Map<String, dynamic>> createEmployeeServiceEvent(
    String token,
    String company,
    EmployeeRecord employee,
    String operation,
    int serviceHistoryVersion, {
    required String eventType,
    required String effectiveOn,
    required String reason,
    required String sourceKind,
    required String sourceReference,
  }) => _request(
    'POST',
    '/v1/companies/$company/employees/${employee.id}/service-history/events',
    token: token,
    body: {
      'event_type': eventType,
      'effective_on': effectiveOn,
      'reason': reason,
      'source': {'kind': sourceKind, 'reference': sourceReference},
    },
    headers: {
      'x-operation-id': operation,
      'if-match': '$serviceHistoryVersion',
    },
  );

  Future<Map<String, dynamic>> employeeBenefitsCatalog(
    String token,
    String company, {
    String? branchId,
  }) => _request(
    'GET',
    '/v1/companies/$company/benefits/catalog',
    token: token,
    queryParameters: {
      if (branchId != null) 'branch_id': branchId,
    },
  );

  Future<Map<String, dynamic>> createBenefitProvider(
    String token,
    String company,
    String operation, {
    required Map<String, dynamic> fields,
  }) => _request(
    'POST',
    '/v1/companies/$company/benefits/providers',
    token: token,
    headers: {'x-operation-id': operation},
    body: fields,
  );

  Future<Map<String, dynamic>> updateBenefitProvider(
    String token,
    String company,
    String providerId,
    String operation, {
    required int version,
    required Map<String, dynamic> fields,
  }) => _request(
    'PATCH',
    '/v1/companies/$company/benefits/providers/$providerId',
    token: token,
    headers: {
      'x-operation-id': operation,
      'if-match': '$version',
    },
    body: fields,
  );

  Future<Map<String, dynamic>> setBenefitProviderStatus(
    String token,
    String company,
    String providerId,
    String operation, {
    required int version,
    required String status,
  }) => _request(
    'PATCH',
    '/v1/companies/$company/benefits/providers/$providerId/status',
    token: token,
    headers: {
      'x-operation-id': operation,
      'if-match': '$version',
    },
    body: {'status': status},
  );

  Future<Map<String, dynamic>> createBenefitCoverageCategory(
    String token,
    String company,
    String operation, {
    required Map<String, dynamic> fields,
  }) => _request(
    'POST',
    '/v1/companies/$company/benefits/coverage-categories',
    token: token,
    headers: {'x-operation-id': operation},
    body: fields,
  );

  Future<Map<String, dynamic>> updateBenefitCoverageCategory(
    String token,
    String company,
    String categoryId,
    String operation, {
    required int version,
    required Map<String, dynamic> fields,
  }) => _request(
    'PATCH',
    '/v1/companies/$company/benefits/coverage-categories/$categoryId',
    token: token,
    headers: {
      'x-operation-id': operation,
      'if-match': '$version',
    },
    body: fields,
  );

  Future<Map<String, dynamic>> setBenefitCoverageCategoryStatus(
    String token,
    String company,
    String categoryId,
    String operation, {
    required int version,
    required String status,
  }) => _request(
    'PATCH',
    '/v1/companies/$company/benefits/coverage-categories/$categoryId/status',
    token: token,
    headers: {
      'x-operation-id': operation,
      'if-match': '$version',
    },
    body: {'status': status},
  );

  Future<Map<String, dynamic>> createBenefitPlan(
    String token,
    String company,
    String operation, {
    required Map<String, dynamic> fields,
  }) => _request(
    'POST',
    '/v1/companies/$company/benefits/plans',
    token: token,
    headers: {'x-operation-id': operation},
    body: fields,
  );

  Future<Map<String, dynamic>> createBenefitPlanVersion(
    String token,
    String company,
    String planId,
    String operation, {
    required int version,
    required Map<String, dynamic> fields,
  }) => _request(
    'POST',
    '/v1/companies/$company/benefits/plans/$planId/versions',
    token: token,
    headers: {
      'x-operation-id': operation,
      'if-match': '$version',
    },
    body: fields,
  );

  Future<Map<String, dynamic>> setBenefitPlanStatus(
    String token,
    String company,
    String planId,
    String operation, {
    required int version,
    required String status,
  }) => _request(
    'PATCH',
    '/v1/companies/$company/benefits/plans/$planId/status',
    token: token,
    headers: {
      'x-operation-id': operation,
      'if-match': '$version',
    },
    body: {'status': status},
  );

  Future<Map<String, dynamic>> employeeBenefits(
    String token,
    String company,
    EmployeeRecord employee,
  ) => _request(
    'GET',
    '/v1/companies/$company/employees/${employee.id}/benefits',
    token: token,
  );

  Future<Map<String, dynamic>> employeeBenefitHistory(
    String token,
    String company,
    EmployeeRecord employee,
    String enrollmentId,
  ) => _request(
    'GET',
    '/v1/companies/$company/employees/${employee.id}/benefits/$enrollmentId/history',
    token: token,
  );

  Future<Map<String, dynamic>> requestEmployeeBenefit(
    String token,
    String company,
    EmployeeRecord employee,
    String operation, {
    required String planId,
    required String effectiveFrom,
    required int employeeVersion,
    List<Map<String, String>> dependents = const [],
    List<String> documentIds = const [],
  }) => _request(
    'POST',
    '/v1/companies/$company/employees/${employee.id}/benefits',
    token: token,
    body: {
      'plan_id': planId,
      'effective_from': effectiveFrom,
      if (dependents.isNotEmpty) 'dependents': dependents,
      if (documentIds.isNotEmpty) 'document_ids': documentIds,
    },
    headers: {
      'x-operation-id': operation,
      'if-match': '$employeeVersion',
    },
  );

  Future<Map<String, dynamic>> reviseEmployeeBenefit(
    String token,
    String company,
    EmployeeRecord employee,
    String enrollmentId,
    String operation, {
    required String planId,
    required String effectiveFrom,
    required int enrollmentVersion,
    List<Map<String, String>> dependents = const [],
    List<String> documentIds = const [],
  }) => _request(
    'POST',
    '/v1/companies/$company/employees/${employee.id}/benefits/$enrollmentId/revisions',
    token: token,
    headers: {
      'x-operation-id': operation,
      'if-match': '$enrollmentVersion',
    },
    body: {
      'plan_id': planId,
      'effective_from': effectiveFrom,
      if (dependents.isNotEmpty) 'dependents': dependents,
      if (documentIds.isNotEmpty) 'document_ids': documentIds,
    },
  );

  Future<Map<String, dynamic>> downloadEmployeeBenefitDocument(
    String token,
    String company,
    EmployeeRecord employee,
    String enrollmentId,
    String documentId,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/employees/${employee.id}/benefits/$enrollmentId/documents/$documentId/download',
      token: token,
    );
    return Map<String, dynamic>.from(body['document'] as Map);
  }

  Future<Map<String, dynamic>> setEmployeeBenefitStatus(
    String token,
    String company,
    EmployeeRecord employee,
    String enrollmentId,
    String operation, {
    required String status,
    required String effectiveOn,
    required String reason,
    required int enrollmentVersion,
  }) => _request(
    'PATCH',
    '/v1/companies/$company/employees/${employee.id}/benefits/$enrollmentId/status',
    token: token,
    body: {'status': status, 'effective_on': effectiveOn, 'reason': reason},
    headers: {
      'x-operation-id': operation,
      'if-match': '$enrollmentVersion',
    },
  );

  Future<Map<String, dynamic>> exportEmployeeBenefits(
    String token,
    String company, {
    required String asOf,
    String? branchId,
  }) => _request(
    'GET',
    '/v1/companies/$company/benefits/enrollments/export',
    token: token,
    queryParameters: {
      'as_of': asOf,
      if (branchId != null) 'branch_id': branchId,
    },
  );

  Future<TravelReviewQueueResult> travelReviewQueue(
    String token,
    String company, {
    String? branchId,
  }) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/travel/review-queue',
      token: token,
      queryParameters: {
        if (branchId != null) 'branch_id': branchId,
      },
    );
    return TravelReviewQueueResult.fromJson(body);
  }

  Future<void> decideTravelRequest(
    String token,
    String company,
    String requestId,
    int version,
    String operation, {
    required String decision,
    required String? reason,
  }) async {
    await _request(
      'POST',
      '/v1/companies/$company/travel/requests/$requestId/decision',
      token: token,
      headers: {
        'if-match': '$version',
        'x-operation-id': operation,
      },
      body: {
        'decision': decision,
        'reason': reason,
      },
    );
  }

  Future<void> signOut(String token) async =>
      _request('DELETE', '/v1/session', token: token);

  Future<BranchDirectoryResult> listBranches(
    String token,
    String company,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/branches',
      token: token,
    );
    return (
      items: (body['branches'] as List)
          .map((row) => BranchRecord.fromJson(row as Map<String, dynamic>))
          .toList(),
      canManage: body['can_manage'] as bool,
    );
  }

  Future<ReportsCatalogResult> reportsCatalog(
    String token,
    String company,
  ) async {
    final body = await _request(
      'GET',
      '/v1/companies/$company/reports/catalog',
      token: token,
    );
    final rows = body['reports'];
    if (rows is! List) {
      throw const FormatException('Invalid report catalog response');
    }
    var attendanceFound = false;
    var payrollFound = false;
    var canReadAttendance = false;
    var canReadPayroll = false;
    for (final raw in rows) {
      if (raw is! Map) {
        throw const FormatException('Invalid report catalog row');
      }
      final row = Map<String, dynamic>.from(raw);
      final id = row['id'];
      final rawCapabilities = row['capabilities'];
      if (id != 'attendance' && id != 'payroll') continue;
      if (rawCapabilities is! Map) {
        throw const FormatException('Invalid report catalog capability');
      }
      final canRead = Map<String, dynamic>.from(rawCapabilities)['can_read'] == true;
      if (id == 'attendance') {
        if (attendanceFound) {
          throw const FormatException('Duplicate attendance report catalog row');
        }
        attendanceFound = true;
        canReadAttendance = canRead;
      } else {
        if (payrollFound) {
          throw const FormatException('Duplicate payroll report catalog row');
        }
        payrollFound = true;
        canReadPayroll = canRead;
      }
    }
    if (!attendanceFound || !payrollFound) {
      throw const FormatException('Incomplete report catalog response');
    }
    return (
      canReadAttendance: canReadAttendance,
      canReadPayroll: canReadPayroll,
    );
  }

  Future<void> writeBranch(
    String token,
    String company,
    String operation,
    Map<String, String> fields, {
    BranchRecord? branch,
  }) async {
    final base = '/v1/companies/$company/branches';
    await _request(
      branch == null ? 'POST' : 'PUT',
      branch == null ? base : '$base/${branch.id}',
      token: token,
      body: fields,
      headers: {
        'x-operation-id': operation,
        if (branch != null) 'if-match': '${branch.version}',
      },
    );
  }

  Future<void> archiveBranch(
    String token,
    String company,
    BranchRecord branch,
    String operation,
  ) async {
    await _request(
      'DELETE',
      '/v1/companies/$company/branches/${branch.id}',
      token: token,
      headers: {'x-operation-id': operation, 'if-match': '${branch.version}'},
    );
  }

  Future<Map<String, dynamic>> _request(
    String method,
    String path, {
    Object? body,
    String? token,
    Map<String, String>? queryParameters,
    Map<String, String> headers = const {},
  }) async {
    final request = http.Request(
      method,
      base.replace(path: path, queryParameters: queryParameters),
    )..followRedirects = false;
    request.headers.addAll(headers);
    request.headers['accept'] = 'application/json';
    if (token != null) request.headers['authorization'] = 'Bearer $token';
    if (body != null) {
      request.headers['content-type'] = 'application/json';
      request.body = jsonEncode(body);
    }
    try {
      final response = await (() async {
        return http.Response.fromStream(await client.send(request));
      })().timeout(const Duration(seconds: 12));
      if (response.statusCode == 401) {
        throw HostError(
          token == null
              ? ApiFailure.invalidCredentials
              : ApiFailure.unauthorized,
        );
      }
      if (response.statusCode == 429) {
        throw const HostError(ApiFailure.rateLimited);
      }
      if (response.statusCode == 403) {
        throw const HostError(ApiFailure.forbidden);
      }
      if (response.statusCode == 400) {
        String? code;
        try {
          final body = jsonDecode(utf8.decode(response.bodyBytes));
          if (body case {'error': 'invalid_document'}) {
            code = 'invalid_document';
          } else if (body case {'error': 'invalid_expense_claim'}) {
            code = 'invalid_expense_claim';
          }
        } on FormatException {
          // Preserve the existing generic failure for legacy 400 responses.
        }
        throw HostError(ApiFailure.unavailable, code: code);
      }
      if (response.statusCode == 409) {
        String? code;
        ({String date, String start, String end})? overlap;
        try {
          final body = jsonDecode(utf8.decode(response.bodyBytes));
          if (body case {'error': final String errorCode}) {
            code = _isExpenseClaimTransitionRequest(method, path)
                ? _expenseClaimLimitErrorCode(errorCode)
                : errorCode;
          }
          if (body case {
            'error': 'work_schedule_overlap',
            'date': final String date,
            'start_time': final String start,
            'end_time': final String end,
          }) {
            overlap = (date: date, start: start, end: end);
          }
        } on FormatException {
          // A legacy server may return a conflict without a JSON error body.
        }
        throw HostError(
          ApiFailure.conflict,
          code: code,
          scheduleOverlap: overlap,
        );
      }
      if (response.statusCode == 422) {
        String? code;
        if (_isExpenseClaimTransitionRequest(method, path)) {
          try {
            final body = jsonDecode(utf8.decode(response.bodyBytes));
            if (body case {'error': final Object errorCode}) {
              code = _expenseClaimLimitErrorCode(errorCode);
            }
          } on FormatException {
            // Keep unknown or malformed claim-transition errors generic.
          }
        }
        throw HostError(ApiFailure.unavailable, code: code);
      }
      if (response.statusCode == 413) {
        String? code;
        try {
          final body = jsonDecode(utf8.decode(response.bodyBytes));
          if (body case {'error': 'organization_subtree_too_large'}) {
            code = 'organization_subtree_too_large';
          }
        } on FormatException {
          // Preserve the generic unavailable result for non-JSON responses.
        }
        throw HostError(ApiFailure.unavailable, code: code);
      }
      if (response.statusCode == 204) return const {};
      if (response.statusCode != 200 && response.statusCode != 201) {
        throw const HostError(ApiFailure.unavailable);
      }
      return jsonDecode(utf8.decode(response.bodyBytes))
          as Map<String, dynamic>;
    } on TimeoutException {
      throw const HostError(ApiFailure.unavailable);
    } on http.ClientException {
      throw const HostError(ApiFailure.unavailable);
    } on FormatException {
      throw const HostError(ApiFailure.unavailable);
    } on TypeError {
      throw const HostError(ApiFailure.unavailable);
    }
  }
}
