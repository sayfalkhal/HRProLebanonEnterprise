Warning: truncated output (original token count: 44567)
Total output lines: 6242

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
        'to'…26567 tokens truncated…d employee,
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
