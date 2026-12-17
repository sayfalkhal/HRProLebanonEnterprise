import 'dart:convert';
import 'dart:io';

import 'package:postgres/postgres.dart';

import '../data/employees.dart';
import '../data/store.dart';
import '../application/idempotent_operations.dart';
import 'directory_input.dart';

final class EmployeeRequest {
  EmployeeRequest(this.store, this.employees);
  final Store store;
  final Employees employees;
  static final _route = RegExp(
    '/v1/companies/($directoryUuid)/employees(?:/($directoryUuid)(?:/(status|history|transfer))?)?\$',
    caseSensitive: false,
  );
  static final _bulkRoute = RegExp(
    '/v1/companies/($directoryUuid)/employees/bulk\$',
    caseSensitive: false,
  );
  static final _organizationLinkCorrectionsRoute = RegExp(
    '^/v1/companies/($directoryUuid)/employees/organization-link-corrections$',
    caseSensitive: false,
  );
  static final _organizationLinkCorrectionRoute = RegExp(
    '^/v1/companies/($directoryUuid)/employees/($directoryUuid)/organization-link-correction$',
    caseSensitive: false,
  );
  static final _employeeNo = RegExp(r'^[A-Z0-9_-]{2,32}$');

  Future<bool> handle(HttpRequest request) async {
    final bulkMatch = _bulkRoute.matchAsPrefix(request.uri.path);
    final correctionListMatch =
        _organizationLinkCorrectionsRoute.matchAsPrefix(request.uri.path);
    final correctionMatch =
        _organizationLinkCorrectionRoute.matchAsPrefix(request.uri.path);
    final match = _route.matchAsPrefix(request.uri.path);
    if ((bulkMatch == null || bulkMatch.end != request.uri.path.length) &&
        (correctionListMatch == null ||
            correctionListMatch.end != request.uri.path.length) &&
        (correctionMatch == null ||
            correctionMatch.end != request.uri.path.length) &&
        (match == null || match.end != request.uri.path.length)) {
      return false;
    }
    final company = (bulkMatch?.group(1) ??
            correctionListMatch?.group(1) ??
            correctionMatch?.group(1) ??
            match!.group(1)!)
        .toLowerCase();
    final employee = (correctionMatch?.group(2) ?? match?.group(2))
        ?.toLowerCase();
    final action = match?.group(3);
    final token = bearerToken(request);
    final actor = token == null ? null : await store.sessionUser(token);
    if (actor == null) {
      jsonReply(request.response, 401, {'error': 'unauthorized'});
      return true;
    }
    try {
      if (correctionListMatch != null) {
        if (request.method != 'GET') {
          jsonReply(request.response, 405, {'error': 'method_not_allowed'});
          return true;
        }
        final allowedQueryKeys = {'limit', 'cursor'};
        if (request.uri.queryParametersAll.keys.any(
          (key) => !allowedQueryKeys.contains(key),
        ) || request.uri.queryParametersAll.values.any(
          (values) => values.length != 1,
        )) {
          jsonReply(request.response, 400, {'error': 'invalid_request'});
          return true;
        }
        final rawLimit = request.uri.queryParameters['limit'];
        final limit = rawLimit == null
            ? 50
            : RegExp(r'^[0-9]{1,3}$').hasMatch(rawLimit)
            ? int.tryParse(rawLimit)
            : null;
        if (limit == null || limit < 1 || limit > 100) {
          jsonReply(request.response, 400, {'error': 'invalid_request'});
          return true;
        }
        try {
          final page = await employees.listOrganizationLinkCorrections(
            actor: actor,
            company: company,
            sessionDigest: store.sessionDigestForToken(token!),
            limit: limit,
            cursor: request.uri.queryParameters['cursor'],
          );
          jsonReply(request.response, 200, page);
        } on FormatException {
          jsonReply(request.response, 400, {'error': 'invalid_cursor'});
        }
        return true;
      }
      if (correctionMatch != null) {
        if (request.method != 'POST') {
          jsonReply(request.response, 405, {'error': 'method_not_allowed'});
          return true;
        }
        try {
          final body = await _correctionBody(request);
          final reasonValue = body['reason'];
          if (reasonValue is! String || reasonValue.contains('\u0000')) {
            throw const FormatException('Invalid reason');
          }
          final reason = reasonValue.trim();
          final reasonBytes = utf8.encode(reason);
          if (reasonBytes.isEmpty || reasonBytes.length > 500) {
            throw const FormatException('Invalid reason');
          }
          final result = await employees.correctArchivedOrganizationLink(
            actor: actor,
            company: company,
            employee: employee!,
            operation: operationId(request),
            version: expectedVersion(request),
            reason: reason,
            sessionDigest: store.sessionDigestForToken(token!),
          );
          jsonReply(request.response, 200, result);
        } on FormatException {
          jsonReply(request.response, 400, {'error': 'invalid_request'});
        }
        return true;
      }
      if (bulkMatch != null) {
        if (request.method != 'POST') {
          jsonReply(request.response, 405, {'error': 'method_not_allowed'});
          return true;
        }
        try {
          final payload = await _bulkBody(request);
          final mode = payload['mode'];
          if (mode is! String || !{'create', 'update'}.contains(mode)) {
            throw const FormatException('Invalid bulk mode');
          }
          final rawRows = payload['rows'];
          if (rawRows is! List || rawRows.isEmpty || rawRows.length > 500) {
            throw const FormatException('Invalid bulk rows');
          }
          final allowedEnvelopeKeys = {'mode', 'rows'};
          if (payload.keys.any((key) => !allowedEnvelopeKeys.contains(key))) {
            throw const FormatException('Invalid bulk envelope');
          }
          const fieldKeys = {
            'employee_no',
            'hire_date',
            'branch_id',
            'organization_unit_id',
            'personal',
            'job_title_id',
            'job_title_effective_from',
            'grade_id',
            'grade_effective_from',
            'employment_type_id',
            'employment_type_effective_from',
          };
          final seenOperations = <String>{};
          final seenEmployees = <String>{};
          final seenEmployeeNumbers = <String>{};
          final parsedRows = <Map<String, dynamic>>[];
          for (final rawRow in rawRows) {
            if (rawRow is! Map<String, dynamic>) {
              throw const FormatException('Invalid bulk row');
            }
            final allowedKeys = {
              'operation_id',
              ...fieldKeys,
              if (mode == 'update') 'employee_id',
              if (mode == 'update') 'expected_version',
            };
            if (rawRow.keys.any((key) => !allowedKeys.contains(key))) {
              throw const FormatException('Invalid bulk row fields');
            }
            final operation = rawRow['operation_id'];
            if (operation is! String ||
                !RegExp('^$directoryUuid\$', caseSensitive: false).hasMatch(operation)) {
              throw const FormatException('Invalid operation ID');
            }
            final normalizedOperation = operation.toLowerCase();
            if (!seenOperations.add(normalizedOperation)) {
              throw const FormatException('Duplicate operation ID');
            }
            String? employeeId;
            int? version;
            if (mode == 'update') {
              final rawEmployee = rawRow['employee_id'];
              if (rawEmployee is! String ||
                  !RegExp('^$directoryUuid\$', caseSensitive: false).hasMatch(rawEmployee)) {
                throw const FormatException('Invalid employee ID');
              }
              employeeId = rawEmployee.toLowerCase();
              if (!seenEmployees.add(employeeId)) {
                throw const FormatException('Duplicate employee target');
              }
              final rawVersion = rawRow['expected_version'];
              if (rawVersion is! int || rawVersion < 1) {
                throw const FormatException('Invalid expected version');
              }
              version = rawVersion;
            }
            final fields = await _fields(
              request,
              suppliedData: rawRow,
              requireDestinationBranch: mode == 'update',
            );
            if (mode == 'update' && fields.employeeNo == null) {
              throw const FormatException('Employee number is required');
            }
            final employeeNo = fields.employeeNo;
            if (employeeNo != null && !seenEmployeeNumbers.add(employeeNo)) {
              throw const FormatException('Duplicate employee number');
            }
            parsedRows.add({
              'operation_id': normalizedOperation,
              if (employeeId != null) 'employee_id': employeeId,
              if (version != null) 'expected_version': version,
              'employee_no': employeeNo,
              'hire_date': fields.hireDate,
              'branch_id': fields.branch,
              'organization_unit_id': fields.organizationUnit,
              'personal': fields.personal,
              'job_title_id': fields.jobTitle,
              'job_title_effective_from': fields.jobTitleEffectiveFrom,
              'grade_id': fields.grade,
              'grade_effective_from': fields.gradeEffectiveFrom,
              'employment_type_id': fields.employmentType,
              'employment_type_effective_from':
                  fields.employmentTypeEffectiveFrom,
            });
          }
          final results = await employees.bulk(
            actor: actor,
            company: company,
            sessionDigest: store.sessionDigestForToken(token!),
            mode: mode,
            rows: parsedRows,
          );
          jsonReply(request.response, 200, {'results': results});
        } on FormatException {
          jsonReply(request.response, 400, {'error': 'invalid_request'});
        }
        return true;
      }
      if (request.method == 'GET' && employee == null) {
        final result = await employees.list(actor, company);
        jsonReply(request.response, 200, {
          'employees': result.items,
          'branches': result.branches,
          'organization_units': result.organizationUnits,
          'can_manage': result.canManage,
          'can_read_sensitive': result.canReadSensitive,
          'can_correct_organization_link': result.canCorrectOrganizationLink,
        });
        return true;
      }
      if (request.method == 'GET' && action == 'history' && employee != null) {
        jsonReply(request.response, 200, {
          'history': await employees.history(actor, company, employee),
        });
        return true;
      }
      if (request.method == 'POST' && employee == null) {
        final input = await _fields(request);
        final record = await employees.create(
          actor: actor,
          company: company,
          operation: operationId(request),
          employeeNo: input.employeeNo,
          hireDate: input.hireDate,
          branch: input.branch,
          organizationUnit: input.organizationUnit,
          personal: input.personal,
          jobTitle: input.jobTitle,
          jobTitleEffectiveFrom: input.jobTitleEffectiveFrom,
          grade: input.grade,
          gradeEffectiveFrom: input.gradeEffectiveFrom,
          employmentType: input.employmentType,
          employmentTypeEffectiveFrom: input.employmentTypeEffectiveFrom,
        );
        jsonReply(request.response, 201, {'employee': record});
        return true;
      }
      if (request.method == 'PUT' && employee != null && action == null) {
        final input = await _fields(
          request,
          requireSourceBranch: true,
          requireDestinationBranch: true,
        );
        final employeeNo = input.employeeNo;
        if (employeeNo == null) {
          throw const FormatException(
            'Employee number is required for an update',
          );
        }
        final record = await employees.update(
          actor: actor,
          company: company,
          employee: employee,
          operation: operationId(request),
          version: expectedVersion(request),
          employeeNo: employeeNo,
          hireDate: input.hireDate,
          branch: input.branch,
          expectedSourceBranch: input.sourceBranch,
          organizationUnit: input.organizationUnit,
          personal: input.personal,
          jobTitle: input.jobTitle,
          jobTitleEffectiveFrom: input.jobTitleEffectiveFrom,
          grade: input.grade,
          gradeEffectiveFrom: input.gradeEffectiveFrom,
          employmentType: input.employmentType,
          employmentTypeEffectiveFrom: input.employmentTypeEffectiveFrom,
        );
        jsonReply(request.response, 200, {'employee': record});
        return true;
      }
      if (request.method == 'PATCH' &&
          action == 'transfer' &&
          employee != null) {
        final body = await _body(request);
        String? optionalId(String key) {
          final value = body[key];
          if (value == null || value == '') return null;
          if (value is! String ||
              !RegExp(
                '^$directoryUuid\$',
                caseSensitive: false,
              ).hasMatch(value)) {
            throw FormatException('Invalid $key');
          }
          return value.toLowerCase();
        }

        if (!body.containsKey('source_branch_id')) {
          throw const FormatException('Expected source branch is required');
        }
        if (!body.containsKey('branch_id')) {
          throw const FormatException('Target branch is required');
        }
        if (!body.containsKey('organization_unit_id')) {
          throw const FormatException('Target organization unit is required');
        }

        String? effectiveFrom;
        if (body.containsKey('effective_from') &&
            body['effective_from'] != null) {
          final value = body['effective_from'];
          if (value is! String ||
              !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value) ||
              value.startsWith('0000-') ||
              DateTime.tryParse(value)?.toIso8601String().substring(0, 10) !=
                  value) {
            throw const FormatException('Invalid transfer effective date');
          }
          effectiveFrom = value;
        }

        final record = await employees.transfer(
          actor: actor,
          company: company,
          employee: employee,
          operation: operationId(request),
          version: expectedVersion(request),
          expectedSourceBranch: optionalId('source_branch_id'),
          branch: optionalId('branch_id'),
          organizationUnit: optionalId('organization_unit_id'),
          effectiveFrom: effectiveFrom,
        );
        jsonReply(request.response, 200, {'employee': record});
        return true;
      }
      if (request.method == 'PATCH' && action == 'status' && employee != null) {
        final body = await _body(request);
        final status = body['status'];
        if (status is! String ||
            !{'active', 'suspended', 'terminated'}.contains(status)) {
          throw const FormatException('Invalid employee status');
        }
        String? rehireDate;
        if (body['hire_date'] != null) {
          final value = body['hire_date'];
          if (value is! String ||
              !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value) ||
              DateTime.tryParse(value)?.toIso8601String().substring(0, 10) !=
                  value) {
            throw const FormatException('Invalid rehire date');
          }
          rehireDate = value;
        }
        final record = await employees.setStatus(
          actor: actor,
          company: company,
          employee: employee,
          operation: operationId(request),
          version: expectedVersion(request),
          expectedSourceBranch: _optionalId(body, 'source_branch_id'),
          expectedSourceBranchProvided: body.containsKey('source_branch_id'),
          status: status,
          rehireDate: rehireDate,
        );
        jsonReply(request.response, 200, {'employee': record});
        return true;
      }
      if (request.method == 'DELETE' && employee != null && action == null) {
        String? expectedSourceBranch;
        var expectedSourceBranchProvided = false;
        if (request.headers.contentType?.mimeType == 'application/json') {
          final body = await _body(request);
          expectedSourceBranchProvided = body.containsKey('source_branch_id');
          expectedSourceBranch = _optionalId(body, 'source_branch_id');
        }
        await employees.archive(
          actor: actor,
          company: company,
          employee: employee,
          operation: operationId(request),
          version: expectedVersion(request),
          expectedSourceBranch: expectedSourceBranch,
          expectedSourceBranchProvided: expectedSourceBranchProvided,
        );
        request.response.statusCode = 204;
        return true;
      }
      jsonReply(request.response, 405, {'error': 'method_not_allowed'});
    } on FormatException {
      jsonReply(request.response, 400, {'error': 'invalid_employee'});
    } on OperationDenied {
      jsonReply(request.response, 403, {'error': 'forbidden'});
    } on OperationConflict {
      jsonReply(request.response, 409, {'error': 'employee_conflict'});
    } on ServerException catch (error) {
      switch (error.code) {
        case '42501':
          jsonReply(request.response, 403, {'error': 'forbidden'});
        case '23505' || 'P0409':
          jsonReply(request.response, 409, {'error': 'employee_conflict'});
        case '23514' || '22023' || '22P02' || '22007' || '22008':
          jsonReply(request.response, 400, {'error': 'invalid_employee'});
        default:
          rethrow;
      }
    }
    return true;
  }

  Future<
    ({
      String? employeeNo,
      String hireDate,
      String? branch,
      String? sourceBranch,
      String? organizationUnit,
      String? jobTitle,
      String? jobTitleEffectiveFrom,
      String? grade,
      String? gradeEffectiveFrom,
      String? employmentType,
      String? employmentTypeEffectiveFrom,
      Map<String, dynamic> personal,
    })
  >
  _fields(
    HttpRequest request, {
    bool requireSourceBranch = false,
    bool requireDestinationBranch = false,
    Map<String, dynamic>? suppliedData,
  }) async {
    final data = suppliedData ?? await _body(request);
    if (requireSourceBranch && !data.containsKey('source_branch_id')) {
      throw const FormatException('Expected source branch is required');
    }
    if (requireDestinationBranch && !data.containsKey('branch_id')) {
      throw const FormatException('Target branch is required');
    }
    String? optionalId(String key) {
      final value = data[key];
      if (value == null || value == '') return null;
      if (value is! String ||
          !RegExp('^$directoryUuid\$', caseSensitive: false).hasMatch(value)) {
        throw FormatException('Invalid $key');
      }
      return value.toLowerCase();
    }

    final rawNo = data['employee_no'];
    String? employeeNo;
    if (rawNo != null && rawNo != '') {
      if (rawNo is! String ||
          !_employeeNo.hasMatch(rawNo.trim().toUpperCase())) {
        throw const FormatException('Invalid employee number');
      }
      employeeNo = rawNo.trim().toUpperCase();
    }
    final hireDate = data['hire_date'];
    if (hireDate is! String ||
        !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(hireDate)) {
      throw const FormatException('Invalid hire date');
    }
    final jobTitle = optionalId('job_title_id');
    final rawJobTitleDate = data['job_title_effective_from'];
    String? jobTitleEffectiveFrom;
    if (rawJobTitleDate != null && rawJobTitleDate != '') {
      if (rawJobTitleDate is! String ||
          !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(rawJobTitleDate)) {
        throw const FormatException('Invalid job title effective date');
      }
      final parsedJobTitleDate = DateTime.tryParse(rawJobTitleDate);
      if (parsedJobTitleDate == null ||
          parsedJobTitleDate.toIso8601String().substring(0, 10) !=
              rawJobTitleDate) {
        throw const FormatException('Invalid job title effective date');
      }
      jobTitleEffectiveFrom = rawJobTitleDate;
    }
    if (jobTitle == null && jobTitleEffectiveFrom != null) {
      throw const FormatException(
        'A job title is required with an effective date',
      );
    }
    final grade = optionalId('grade_id');
    final rawGradeDate = data['grade_effective_from'];
    String? gradeEffectiveFrom;
    if (rawGradeDate != null && rawGradeDate != '') {
      if (rawGradeDate is! String ||
          !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(rawGradeDate)) {
        throw const FormatException('Invalid grade effective date');
      }
      final parsedGradeDate = DateTime.tryParse(rawGradeDate);
      if (parsedGradeDate == null ||
          parsedGradeDate.toIso8601String().substring(0, 10) != rawGradeDate) {
        throw const FormatException('Invalid grade effective date');
      }
      gradeEffectiveFrom = rawGradeDate;
    }
    if (grade == null && gradeEffectiveFrom != null) {
      throw const FormatException('A grade is required with an effective date');
    }
    final employmentType = optionalId('employment_type_id');
    final rawEmploymentTypeDate = data['employment_type_effective_from'];
    String? employmentTypeEffectiveFrom;
    if (rawEmploymentTypeDate != null && rawEmploymentTypeDate != '') {
      if (rawEmploymentTypeDate is! String ||
          !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(rawEmploymentTypeDate)) {
        throw const FormatException('Invalid employment type effective date');
      }
      final parsedEmploymentTypeDate = DateTime.tryParse(rawEmploymentTypeDate);
      if (parsedEmploymentTypeDate == null ||
          parsedEmploymentTypeDate.toIso8601String().substring(0, 10) !=
              rawEmploymentTypeDate) {
        throw const FormatException('Invalid employment type effective date');
      }
      employmentTypeEffectiveFrom = rawEmploymentTypeDate;
    }
    if (employmentType == null && employmentTypeEffectiveFrom != null) {
      throw const FormatException(
        'An employment type is required with an effective date',
      );
    }
    final parsedDate = DateTime.tryParse(hireDate);
    if (parsedDate == null ||
        parsedDate.toIso8601String().substring(0, 10) != hireDate) {
      throw const FormatException('Invalid hire date');
    }
    final personalValue = data['personal'];
    if (personalValue is! Map<String, dynamic>) {
      throw const FormatException('Invalid personal information');
    }
    final personal = <String, dynamic>{};
    String textField(String key, {int max = 160, bool required = false}) {
      final value = personalValue[key];
      if (value == null && !required) return '';
      if (value is! String ||
          value.contains('\u0000') ||
          value.runes.length > max ||
          (required && value.trim().isEmpty)) {
        throw FormatException('Invalid $key');
      }
      return value.trim();
    }

    personal['name_ar'] = textField('name_ar', required: true);
    personal['name_en'] = textField('name_en');
    personal['name_fr'] = textField('name_fr');
    personal['identity_number'] = textField('identity_number', max: 80);
    personal['passport_number'] = textField('passport_number', max: 80);
    personal['job_title'] = textField('job_title', max: 120);
    personal['employment_type'] = textField('employment_type', max: 24);
    personal['work_location'] = textField('work_location', max: 160);
    personal['probation_end_date'] = textField('probation_end_date', max: 10);
    personal['attendance_code'] = textField('attendance_code', max: 80);
    personal['attendance_method'] = textField('attendance_method', max: 24);
    personal['bank_name'] = textField('bank_name', max: 120);
    personal['bank_branch'] = textField('bank_branch', max: 120);
    personal['bank_account_holder'] = textField(
      'bank_account_holder',
      max: 120,
    );
    personal['bank_account_number'] = textField('bank_account_number', max: 80);
    personal['bank_iban'] = textField('bank_iban', max: 80);
    personal['bank_swift_code'] = textField('bank_swift_code', max: 20);
    personal['nssf_number'] = textField('nssf_number', max: 80);
    personal['nssf_registration_date'] = textField(
      'nssf_registration_date',
      max: 10,
    );
    personal['nssf_stopped_date'] = textField('nssf_stopped_date', max: 10);
    personal['tax_identifier'] = textField('tax_identifier', max: 80);
    personal['tax_exemption_reference'] = textField(
      'tax_exemption_reference',
      max: 80,
    );
    final taxMethod = personalValue['income_tax_method'] ?? '';
    if (taxMethod is! String ||
        !{
          '',
          'progressive',
          'daily_paid_hourly',
          'piecework',
        }.contains(taxMethod)) {
      throw const FormatException('Invalid income tax method');
    }
    personal['income_tax_method'] = taxMethod;
    final primaryEmployer =
        personalValue['income_tax_primary_employer'] ?? false;
    final dependentSpouse =
        personalValue['income_tax_dependent_spouse'] ?? false;
    if (primaryEmployer is! bool || dependentSpouse is! bool) {
      throw const FormatException('Invalid income tax declaration');
    }
    personal['income_tax_primary_employer'] = primaryEmployer;
    personal['income_tax_dependent_spouse'] = dependentSpouse;
    final eligibleChildren = personalValue['income_tax_eligible_children'] ?? 0;
    if (eligibleChildren is! int ||
        eligibleChildren < 0 ||
        eligibleChildren > 5) {
      throw const FormatException('Invalid eligible child count');
    }
    personal['income_tax_eligible_children'] = eligibleChildren;
    final openingAsOf = textField('income_tax_opening_as_of', max: 10);
    if (openingAsOf.isNotEmpty) {
      final parsedOpeningAsOf = DateTime.tryParse(openingAsOf);
      if (parsedOpeningAsOf == null ||
          parsedOpeningAsOf.toIso8601String().substring(0, 10) != openingAsOf) {
        throw const FormatException('Invalid income tax opening date');
      }
    }
    String openingLbp(String key) {
      final value = personalValue[key] ?? '0';
      final amount = value is String ? BigInt.tryParse(value) : null;
      if (amount == null ||
          amount.isNegative ||
          amount > BigInt.from(92233720368547758)) {
        throw FormatException('Invalid $key');
      }
      return amount.toString();
    }

    personal['income_tax_opening_as_of'] = openingAsOf;
    personal['income_tax_opening_taxable_income_lbp'] = openingLbp(
      'income_tax_opening_taxable_income_lbp',
    );
    personal['income_tax_opening_withheld_lbp'] = openingLbp(
      'income_tax_opening_withheld_lbp',
    );
    final openingDailyDays =
        personalValue['income_tax_opening_daily_work_days'] ?? 0;
    if (openingDailyDays is! int ||
        openingDailyDays < 0 ||
        openingDailyDays > 360) {
      throw const FormatException('Invalid opening daily work days');
    }
    personal['income_tax_opening_daily_work_days'] = openingDailyDays;
    personal['birth_date'] = textField('birth_date', max: 10);
    personal['nationality'] = textField('nationality', max: 80);
    personal['phone'] = textField('phone', max: 40);
    personal['email'] = textField('email', max: 254);
    personal['address'] = textField('address', max: 500);
    personal['marital_status'] = textField('marital_status', max: 20);
    final dependents = personalValue['dependents'] ?? 0;
    if (dependents is! int || dependents < 0 || dependents > 30) {
      throw const FormatException('Invalid dependents');
    }
    personal['dependents'] = dependents;
    final education = personalValue['education'] ?? const [];
    if (education is! List || education.length > 20) {
      throw const FormatException('Invalid education records');
    }
    personal['education'] = [
      for (final entry in education)
        if (entry is Map<String, dynamic>)
          _educationRecord(entry)
        else
          throw const FormatException('Invalid education record'),
    ];
    final workExperience = personalValue['work_experience'] ?? const [];
    if (workExperience is! List || workExperience.length > 20) {
      throw const FormatException('Invalid work experience');
    }
    personal['work_experience'] = [
      for (final entry in workExperience)
        if (entry is Map<String, dynamic>)
          _workExperienceRecord(entry)
        else
          throw const FormatException('Invalid work experience record'),
    ];
    final familyMembers = personalValue['family_members'] ?? const [];
    if (familyMembers is! List || familyMembers.length > 30) {
      throw const FormatException('Invalid family members');
    }
    personal['family_members'] = [
      for (final entry in familyMembers)
        if (entry is Map<String, dynamic>)
          _familyMember(entry)
        else
          throw const FormatException('Invalid family member'),
    ];
    final emergencyContacts = personalValue['emergency_contacts'] ?? const [];
    if (emergencyContacts is! List || emergencyContacts.length > 10) {
      throw const FormatException('Invalid emergency contacts');
    }
    personal['emergency_contacts'] = [
      for (final entry in emergencyContacts)
        if (entry is Map<String, dynamic>)
          _emergencyContact(entry)
        else
          throw const FormatException('Invalid emergency contact'),
    ];
    final birthDate = personal['birth_date'] as String;
    if (birthDate.isNotEmpty &&
        (DateTime.tryParse(birthDate)?.toIso8601String().substring(0, 10) !=
            birthDate)) {
      throw const FormatException('Invalid birth date');
    }
    final nssfDate = personal['nssf_registration_date'] as String;
    if (nssfDate.isNotEmpty &&
        (DateTime.tryParse(nssfDate)?.toIso8601String().substring(0, 10) !=
            nssfDate)) {
      throw const FormatException('Invalid NSSF registration date');
    }
    final nssfStoppedText = personal['nssf_stopped_date'] as String;
    final nssfStoppedDate = nssfStoppedText.isEmpty
        ? null
        : DateTime.tryParse(nssfStoppedText);
    final registrationDate = nssfDate.isEmpty
        ? null
        : DateTime.tryParse(nssfDate);
    if (nssfStoppedText.isNotEmpty &&
        (nssfStoppedDate?.toIso8601String().substring(0, 10) !=
                nssfStoppedText ||
            (personal['nssf_number'] as String).trim().isEmpty ||
            registrationDate == null ||
            nssfStoppedDate!.isBefore(registrationDate))) {
      throw const FormatException('Invalid NSSF stopped date');
    }
    if (!{
      '',
      'full_time',
      'part_time',
      'fixed_term',
      'temporary',
      'contractor',
    }.contains(personal['employment_type'])) {
      throw const FormatException('Invalid employment type');
    }
    if (!{
      '',
      'not_tracked',
      'device',
      'mobile',
      'manual',
    }.contains(personal['attendance_method'])) {
      throw const FormatException('Invalid attendance method');
    }
    final probationEndDate = personal['probation_end_date'] as String;
    if (probationEndDate.isNotEmpty) {
      final parsedProbationDate = DateTime.tryParse(probationEndDate);
      if (parsedProbationDate?.toIso8601String().substring(0, 10) !=
              probationEndDate ||
          parsedProbationDate!.isBefore(parsedDate)) {
        throw const FormatException('Invalid probation end date');
      }
    }
    if (!{
      '',
      'single',
      'married',
      'divorced',
      'widowed',
      'other',
    }.contains(personal['marital_status'])) {
      throw const FormatException('Invalid marital status');
    }
    final email = personal['email'] as String;
    if (email.isNotEmpty &&
        !RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(email)) {
      throw const FormatException('Invalid email');
    }
    return (
      employeeNo: employeeNo,
      hireDate: hireDate,
      branch: optionalId('branch_id'),
      sourceBranch: optionalId('source_branch_id'),
      organizationUnit: optionalId('organization_unit_id'),
      jobTitle: jobTitle,
      jobTitleEffectiveFrom: jobTitleEffectiveFrom,
      grade: grade,
      gradeEffectiveFrom: gradeEffectiveFrom,
      employmentType: employmentType,
      employmentTypeEffectiveFrom: employmentTypeEffectiveFrom,
      personal: personal,
    );
  }

  Map<String, Object?> _familyMember(Map<String, dynamic> value) {
    String text(String key, {int max = 120}) {
      final raw = value[key] ?? '';
      if (raw is! String || raw.contains('\u0000') || raw.runes.length > max) {
        throw FormatException('Invalid family member $key');
      }
      return raw.trim();
    }

    final name = text('name');
    final relationship = text('relationship', max: 40);
    final dependent = value['dependent'] ?? false;
    if (dependent is! bool ||
        (name.isEmpty != relationship.isEmpty) ||
        (dependent && name.isEmpty)) {
      throw const FormatException('Invalid family member');
    }
    if (name.isEmpty) {
      return {'name': '', 'relationship': '', 'dependent': false};
    }
    return {'name': name, 'relationship': relationship, 'dependent': dependent};
  }

  Map<String, String> _educationRecord(Map<String, dynamic> value) {
    String text(String key, {int max = 160}) {
      final raw = value[key] ?? '';
      if (raw is! String || raw.contains('\u0000') || raw.runes.length > max) {
        throw FormatException('Invalid education $key');
      }
      return raw.trim();
    }

    final institution = text('institution');
    final degree = text('degree');
    final field = text('field_of_study');
    final graduationYear = text('graduation_year', max: 4);
    if (institution.isEmpty &&
        degree.isEmpty &&
        field.isEmpty &&
        graduationYear.isEmpty) {
      return {
        'institution': '',
        'degree': '',
        'field_of_study': '',
        'graduation_year': '',
      };
    }
    final year = int.tryParse(graduationYear);
    if (institution.isEmpty ||
        degree.isEmpty ||
        (graduationYear.isNotEmpty &&
            (year == null || year < 1900 || year > DateTime.now().year + 10))) {
      throw const FormatException('Invalid education record');
    }
    return {
      'institution': institution,
      'degree': degree,
      'field_of_study': field,
      'graduation_year': graduationYear,
    };
  }

  Map<String, String> _workExperienceRecord(Map<String, dynamic> value) {
    String text(String key, {int max = 240}) {
      final raw = value[key] ?? '';
      if (raw is! String || raw.contains('\u0000') || raw.runes.length > max) {
        throw FormatException('Invalid work experience $key');
      }
      return raw.trim();
    }

    final employer = text('employer');
    final title = text('job_title');
    final startDate = text('start_date', max: 10);
    final endDate = text('end_date', max: 10);
    final description = text('description', max: 1000);
    if (employer.isEmpty &&
        title.isEmpty &&
        startDate.isEmpty &&
        endDate.isEmpty &&
        description.isEmpty) {
      return {
        'employer': '',
        'job_title': '',
        'start_date': '',
        'end_date': '',
        'description': '',
      };
    }
    final parsedStart = DateTime.tryParse(startDate);
    final parsedEnd = endDate.isEmpty ? null : DateTime.tryParse(endDate);
    if (employer.isEmpty ||
        title.isEmpty ||
        !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(startDate) ||
        parsedStart?.toIso8601String().substring(0, 10) != startDate ||
        (endDate.isNotEmpty &&
            (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(endDate) ||
                parsedEnd?.toIso8601String().substring(0, 10) != endDate ||
                parsedEnd!.isBefore(parsedStart!)))) {
      throw const FormatException('Invalid work experience record');
    }
    return {
      'employer': employer,
      'job_title': title,
      'start_date': startDate,
      'end_date': endDate,
      'description': description,
    };
  }

  Map<String, String> _emergencyContact(Map<String, dynamic> value) {
    String text(String key, {int max = 120}) {
      final raw = value[key] ?? '';
      if (raw is! String || raw.contains('\u0000') || raw.runes.length > max) {
        throw FormatException('Invalid emergency contact $key');
      }
      return raw.trim();
    }

    final name = text('name');
    final relationship = text('relationship', max: 40);
    final phone = text('phone', max: 40);
    if ((name.isEmpty && relationship.isEmpty && phone.isEmpty) ||
        name.isEmpty ||
        relationship.isEmpty ||
        phone.isEmpty) {
      throw const FormatException('Invalid emergency contact');
    }
    return {'name': name, 'relationship': relationship, 'phone': phone};
  }

  Future<Map<String, dynamic>> _bulkBody(HttpRequest request) async {
    if (request.headers.contentType?.mimeType != 'application/json') {
      throw const FormatException('JSON is required');
    }
    final bytes = <int>[];
    await for (final chunk in request) {
      if (bytes.length + chunk.length > 8 * 1024 * 1024) {
        throw const FormatException('Payload too large');
      }
      bytes.addAll(chunk);
    }
    final decoded = jsonDecode(utf8.decode(bytes));
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Invalid object');
    }
    return decoded;
  }

  Future<Map<String, dynamic>> _body(HttpRequest request) async {
    if (request.headers.contentType?.mimeType != 'application/json') {
      throw const FormatException('JSON is required');
    }
    final bytes = <int>[];
    await request.timeout(const Duration(seconds: 5)).forEach((chunk) {
      if (bytes.length + chunk.length > 16384) {
        throw const FormatException('Payload too large');
      }
      bytes.addAll(chunk);
    });
    final data = jsonDecode(utf8.decode(bytes));
    if (data is! Map<String, dynamic>) {
      throw const FormatException('Invalid object');
    }
    return data;
  }

  Future<Map<String, dynamic>> _correctionBody(HttpRequest request) async {
    if (request.headers.contentType?.mimeType != 'application/json') {
      throw const FormatException('JSON is required');
    }
    final bytes = <int>[];
    await request.timeout(const Duration(seconds: 5)).forEach((chunk) {
      if (bytes.length + chunk.length > 8192) {
        throw const FormatException('Payload too large');
      }
      bytes.addAll(chunk);
    });
    final decoded = jsonDecode(utf8.decode(bytes));
    if (decoded is! Map<String, dynamic> ||
        decoded.length != 1 ||
        !decoded.containsKey('reason')) {
      throw const FormatException('Invalid correction object');
    }
    return decoded;
  }

  String? _optionalId(Map<String, dynamic> body, String key) {
    final value = body[key];
    if (value == null || value == '') return null;
    if (value is! String ||
        !RegExp('^$directoryUuid\$', caseSensitive: false).hasMatch(value)) {
      throw FormatException('Invalid $key');
    }
    return value.toLowerCase();
  }
}


