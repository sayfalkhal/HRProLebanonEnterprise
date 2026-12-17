import 'dart:convert';
import 'dart:io';

import '../data/store.dart';
import '../data/dashboard.dart';
import '../data/attendance.dart';
import '../data/compensation.dart';
import '../data/employee_promotions.dart';
import '../data/employee_work_schedules.dart';
import '../data/employee_shift_requests.dart';
import '../data/employee_contracts.dart';
import '../data/employee_contract_eligibility_events.dart';
import '../data/employee_contract_expiries.dart';
import '../data/employee_contract_templates.dart';
import '../data/employee_documents.dart';
import '../data/employee_leaves.dart';
import '../data/expense_claims.dart';
import '../data/employee_leave_balance_engine.dart';
import '../data/payroll_runs.dart';
import '../data/employee_loans.dart';
import '../data/employee_assets.dart';
import '../data/fleet.dart';
import '../data/employee_performance.dart';
import '../data/employee_performance_cycles.dart';
import '../data/employee_identity_bindings.dart';
import '../data/employee_onboarding.dart';
import '../data/employee_service_history.dart';
import '../data/employee_eos_policy_sources.dart';
import '../data/employee_training.dart';
import '../data/employee_goals.dart';
import '../data/training_catalog.dart';
import '../data/training_instructors.dart';
import '../data/training_sessions.dart';
import '../data/training_session_instructors.dart';
import '../data/training_registrations.dart';
import '../data/training_results.dart';
import '../data/travel_requests.dart';
import '../data/travel_expense_claim_links.dart';
import '../data/reports_catalog.dart';
import '../data/staffing_plans.dart';
import '../data/recruitment_requests.dart';
import '../data/recruitment_candidate_invitations.dart';
import '../data/recruitment_interviews.dart';
import '../data/recruitment_offers.dart';
import '../data/recruitment_offer_workflow.dart';
import '../data/employee_disciplinary.dart';
import '../data/employee_profile_photos.dart';
import '../data/employee_benefits.dart';
import '../data/employees.dart';
import '../security/field_cipher.dart';
import '../security/passwords.dart';
import 'branch_request.dart';
import 'attendance_request.dart';
import 'compensation_request.dart';
import 'employee_promotion_request.dart';
import 'employee_work_schedule_request.dart';
import 'employee_shift_request_request.dart';
import 'company_request.dart';
import 'dashboard_request.dart';
import 'directory_input.dart';
import 'employee_request.dart';
import 'employee_contract_request.dart';
import 'employee_contract_eligibility_request.dart';
import 'employee_contract_expiry_request.dart';
import 'employee_contract_template_request.dart';
import 'employee_document_request.dart';
import 'employee_leave_request.dart';
import 'expense_claim_request.dart';
import 'employee_leave_balance_request.dart';
import 'payroll_request.dart';
import 'employee_loan_request.dart';
import 'employee_asset_request.dart';
import 'fleet_request.dart';
import 'employee_performance_request.dart';
import 'employee_performance_cycles_request.dart';
import 'employee_identity_binding_request.dart';
import 'employee_onboarding_request.dart';
import 'employee_service_history_request.dart';
import 'employee_eos_policy_sources_request.dart';
import 'employee_training_request.dart';
import 'employee_goals_request.dart';
import 'training_catalog_request.dart';
import 'training_instructors_request.dart';
import 'training_sessions_request.dart';
import 'training_session_instructors_request.dart';
import 'training_registrations_request.dart';
import 'training_results_request.dart';
import 'travel_requests_request.dart';
import 'travel_expense_claim_links_request.dart';
import 'reports_catalog_request.dart';
import 'staffing_plan_request.dart';
import 'recruitment_request.dart';
import 'recruitment_candidate_invitation_request.dart';
import 'recruitment_interviews_request.dart';
import 'recruitment_offer_request.dart';
import 'recruitment_offer_workflow_request.dart';
import 'employee_disciplinary_request.dart';
import 'employee_profile_photo_request.dart';
import 'employee_benefit_request.dart';
import 'organization_request.dart';
import 'job_title_request.dart';
import 'employee_grade_request.dart';
import 'employment_type_request.dart';
import 'employee_group_request.dart';
import 'company_role_request.dart';
import 'branch_role_request.dart';

class Api {
  Api(this.store, this.passwords, this.unknownAccountHash, this.fieldCipher);

  final Store store;
  late final _branchRequest = BranchRequest(store);
  late final _companyRequest = CompanyRequest(store);
  late final _organizationRequest = OrganizationRequest(store);
  late final _jobTitleRequest = JobTitleRequest(store);
  late final _employeeGradeRequest = EmployeeGradeRequest(store);
  late final _employmentTypeRequest = EmploymentTypeRequest(store);
  late final _employeeGroupRequest = EmployeeGroupRequest(store);
  late final _companyRoleRequest = CompanyRoleRequest(store);
  late final _branchRoleRequest = BranchRoleRequest(store);
  late final _dashboardRequest = DashboardRequest(
    store,
    DashboardData(store.pool),
  );
  late final _compensationRequest = CompensationRequest(
    store,
    CompensationData(store.pool, fieldCipher),
  );
  late final _employeePromotionRequest = EmployeePromotionRequest(
    store,
    EmployeePromotions(store.pool, fieldCipher),
  );
  late final _employeeWorkScheduleRequest = EmployeeWorkScheduleRequest(
    store,
    EmployeeWorkSchedules(store.pool, fieldCipher),
  );
  late final _employeeShiftRequest = EmployeeShiftRequestRequest(
    store,
    EmployeeShiftRequests(
      store.pool, fieldCipher, _employeeWorkScheduleRequest.schedules,
    ),
    _employeeWorkScheduleRequest,
  );
  late final _attendance = Attendance(store.pool, fieldCipher);
  late final _attendanceRequest = AttendanceRequest(store, _attendance);
  late final _employeeRequest = EmployeeRequest(
    store,
    Employees(store.pool, fieldCipher),
  );
  late final _employeeBenefitRequest = EmployeeBenefitRequest(
    store,
    EmployeeBenefits(store.pool, fieldCipher),
  );
  late final _employeeContractRequest = EmployeeContractRequest(
    store,
    EmployeeContracts(store.pool, fieldCipher),
  );
  late final _employeeContractEligibilityRequest =
      EmployeeContractEligibilityRequest(
        store,
        EmployeeContractEligibilityEvents(store.pool),
      );
  late final _employeeContractExpiryRequest = EmployeeContractExpiryRequest(
    store,
    EmployeeContractExpiries(store.pool),
  );
  late final _employeeContractTemplateRequest = EmployeeContractTemplateRequest(
    store,
    EmployeeContractTemplates(store.pool, fieldCipher),
  );
  late final _employeeDocumentRequest = EmployeeDocumentRequest(
    store,
    EmployeeDocuments(store.pool, fieldCipher),
  );
  late final _employeeLeaveRequest = EmployeeLeaveRequest(
    store,
    EmployeeLeaves(store.pool, fieldCipher),
  );
  late final _expenseClaimRequest = ExpenseClaimRequest(
    store,
    ExpenseClaims(store.pool, fieldCipher),
  );
  late final _reportsCatalogRequest = ReportsCatalogRequest(
    store,
    ReportsCatalog(store.pool),
  );
  late final _staffingPlanRequest = StaffingPlanRequest(
    store,
    StaffingPlans(store.pool),
  );
  late final _recruitmentRequest = RecruitmentRequest(
    store,
    RecruitmentRequests(store.pool),
  );
  late final _recruitmentCandidateInvitationRequest =
      RecruitmentCandidateInvitationRequest(
        store,
        RecruitmentCandidateInvitations(store.pool),
      );
  late final _recruitmentInterviewsRequest = RecruitmentInterviewsRequest(
    store,
    RecruitmentInterviews(store.pool),
  );
  late final _recruitmentOfferRequest = RecruitmentOfferRequest(
    store,
    RecruitmentOffers(store.pool),
  );
  late final _recruitmentOfferWorkflowRequest =
      RecruitmentOfferWorkflowRequest(
        store,
        RecruitmentOfferWorkflow(store.pool),
      );
  late final _employeeLeaveBalanceRequest = EmployeeLeaveBalanceRequest(
    store,
    EmployeeLeaveBalanceEngine(store.pool, fieldCipher),
  );
  late final _payrollRequest = PayrollRequest(
    store,
    PayrollRuns(store.pool, fieldCipher, _attendance),
  );
  late final _employeeLoanRequest = EmployeeLoanRequest(
    store,
    EmployeeLoans(store.pool, fieldCipher),
  );
  late final _employeeAssetRequest = EmployeeAssetRequest(
    store,
    EmployeeAssets(store.pool, fieldCipher),
  );
  late final _fleetRequest = FleetRequest(store, Fleet(store.pool));
  late final _employeePerformanceRequest = EmployeePerformanceRequest(
    store,
    EmployeePerformance(store.pool, fieldCipher),
  );
  late final _employeePerformanceCyclesRequest =
      EmployeePerformanceCyclesRequest(
        store,
        EmployeePerformanceCycles(store.pool, fieldCipher),
      );
  late final _employeeIdentityBindingRequest = EmployeeIdentityBindingRequest(
    store, EmployeeIdentityBindings(store.pool), passwords,
  );
  late final _employeeOnboardingRequest = EmployeeOnboardingRequest(
    store,
    EmployeeOnboarding(store.pool),
  );
  late final _employeeServiceHistoryRequest = EmployeeServiceHistoryRequest(
    store,
    EmployeeServiceHistory(store.pool, fieldCipher),
  );
  late final _employeeEosPolicySourcesRequest =
      EmployeeEosPolicySourcesRequest(
        store,
        EmployeeEosPolicySources(store.pool),
      );
  late final _employeeTrainingRequest = EmployeeTrainingRequest(
    store,
    EmployeeTraining(store.pool, fieldCipher),
  );
  late final _employeeGoalsRequest = EmployeeGoalsRequest(
    store,
    EmployeeGoals(store.pool, fieldCipher),
  );
  late final _trainingCatalogRequest = TrainingCatalogRequest(
    store,
    TrainingCatalog(store.pool),
  );
  late final _trainingInstructorsRequest = TrainingInstructorsRequest(
    store,
    TrainingInstructors(store.pool),
  );
  late final _trainingSessionsRequest = TrainingSessionsRequest(
    store,
    TrainingSessions(store.pool),
  );
  late final _trainingSessionInstructorsRequest =
      TrainingSessionInstructorsRequest(
        store,
        TrainingSessionInstructors(store.pool),
      );
  late final _trainingRegistrationsRequest = TrainingRegistrationsRequest(
    store,
    TrainingRegistrations(store.pool),
  );
  late final _trainingResultsRequest = TrainingResultsRequest(
    store,
    TrainingResults(store.pool, fieldCipher),
  );
  late final _travelRequestsRequest = TravelRequestsRequest(
    store,
    TravelRequests(store.pool),
  );
  late final _travelExpenseClaimLinksRequest = TravelExpenseClaimLinksRequest(
    store,
    TravelExpenseClaimLinks(store.pool),
  );
  late final _employeeDisciplinaryRequest = EmployeeDisciplinaryRequest(
    store,
    EmployeeDisciplinary(store.pool, fieldCipher),
  );
  late final _employeeProfilePhotoRequest = EmployeeProfilePhotoRequest(
    store,
    EmployeeProfilePhotos(store.pool, fieldCipher),
  );
  final Passwords passwords;
  final String unknownAccountHash;
  final FieldCipher fieldCipher;
  final _attempts = <String, ({DateTime expires, int count})>{};
  int _activeLogins = 0;
  static final usernamePattern = RegExp(r'^[a-z0-9][a-z0-9._@-]{0,79}$');

  Future<void> handle(HttpRequest request) async {
    final res = request.response;
    res.headers
      ..contentType = ContentType.json
      ..set('cache-control', 'no-store')
      ..set('x-content-type-options', 'nosniff');
    try {
      final route = (request.method, request.uri.path);
      switch (route) {
        case ('GET', '/healthz'):
          await store.ping().timeout(const Duration(seconds: 3));
          _reply(res, 200, {'status': 'ok'});
        case ('POST', '/v1/session'):
          await _login(request);
        case ('DELETE', '/v1/session') || ('GET', '/v1/companies'):
          final token = bearerToken(request);
          final user = token == null ? null : await store.sessionUser(token);
          if (token == null || user == null) {
            _reply(res, 401, {'error': 'unauthorized'});
          } else if (request.method == 'DELETE') {
            await store.revoke(token, user);
            res.statusCode = 204;
          } else {
            _reply(res, 200, await store.companyDirectory(user));
          }
        default:
          if (!await _dashboardRequest.handle(request) &&
              !await _attendanceRequest.handle(request) &&
              !await _compensationRequest.handle(request) &&
              !await _employeePromotionRequest.handle(request) &&
              !await _employeeShiftRequest.handle(request) &&
              !await _employeeWorkScheduleRequest.handle(request) &&
              !await _branchRequest.handle(request) &&
              !await _companyRequest.handle(request) &&
              !await _organizationRequest.handle(request) &&
              !await _jobTitleRequest.handle(request) &&
              !await _employeeGradeRequest.handle(request) &&
              !await _employmentTypeRequest.handle(request) &&
              !await _employeeGroupRequest.handle(request) &&
              !await _branchRoleRequest.handle(request) &&
              !await _companyRoleRequest.handle(request) &&
              !await _employeeIdentityBindingRequest.handle(request) &&
              !await _employeeDocumentRequest.handle(request) &&
              !await _payrollRequest.handle(request) &&
              !await _expenseClaimRequest.handle(request) &&
              !await _reportsCatalogRequest.handle(request) &&
              !await _staffingPlanRequest.handle(request) &&
              !await _recruitmentRequest.handle(request) &&
              !await _recruitmentCandidateInvitationRequest.handle(request) &&
              !await _recruitmentInterviewsRequest.handle(request) &&
              !await _recruitmentOfferRequest.handle(request) &&
              !await _recruitmentOfferWorkflowRequest.handle(request) &&
              !await _employeeLeaveBalanceRequest.handle(request) &&
              !await _employeeLeaveRequest.handle(request) &&
              !await _employeeLoanRequest.handle(request) &&
              !await _employeeAssetRequest.handle(request) &&
              !await _fleetRequest.handle(request) &&
              !await _employeePerformanceCyclesRequest.handle(request) &&
              !await _employeePerformanceRequest.handle(request) &&
              !await _employeeEosPolicySourcesRequest.handle(request) &&
              !await _employeeServiceHistoryRequest.handle(request) &&
              !await _employeeTrainingRequest.handle(request) &&
              !await _employeeGoalsRequest.handle(request) &&
              !await _trainingCatalogRequest.handle(request) &&
              !await _trainingInstructorsRequest.handle(request) &&
              !await _trainingSessionsRequest.handle(request) &&
              !await _trainingSessionInstructorsRequest.handle(request) &&
              !await _trainingRegistrationsRequest.handle(request) &&
              !await _trainingResultsRequest.handle(request) &&
              !await _travelRequestsRequest.handle(request) &&
              !await _travelExpenseClaimLinksRequest.handle(request) &&
              !await _employeeDisciplinaryRequest.handle(request) &&
              !await _employeeProfilePhotoRequest.handle(request) &&
              !await _employeeBenefitRequest.handle(request) &&
              !await _employeeContractEligibilityRequest.handle(request) &&
              !await _employeeContractTemplateRequest.handle(request) &&
              !await _employeeContractExpiryRequest.handle(request) &&
              !await _employeeContractRequest.handle(request) &&
              !await _employeeOnboardingRequest.handle(request) &&
              !await _employeeRequest.handle(request)) {
            _reply(res, 404, {'error': 'not_found'});
          }
      }
    } on FormatException {
      _reply(res, 400, {'error': 'invalid_request'});
    } on HttpException {
      _reply(res, 400, {'error': 'invalid_request'});
    } catch (error) {
      stderr.writeln(
        jsonEncode({
          'event': 'request_failed',
          'type': error.runtimeType.toString(),
        }),
      );
      _reply(res, 503, {'error': 'temporarily_unavailable'});
    } finally {
      await res.close();
    }
  }

  Future<void> _login(HttpRequest req) async {
    final res = req.response;
    if (req.headers.contentType?.mimeType != 'application/json') {
      _reply(res, 415, {'error': 'unsupported_content_type'});
      return;
    }
    if (_activeLogins >= 4 ||
        !_withinLimit(req.connectionInfo?.remoteAddress.address ?? 'unknown')) {
      res.headers.set('retry-after', '60');
      _reply(res, 429, {'error': 'too_many_requests'});
      return;
    }
    _activeLogins++;
    try {
      final raw = <int>[];
      await req.timeout(const Duration(seconds: 5)).forEach((chunk) {
        if (raw.length + chunk.length > 2048) {
          throw const FormatException('Body too large');
        }
        raw.addAll(chunk);
      });
      final data = jsonDecode(utf8.decode(raw));
      if (data is! Map ||
          data['username'] is! String ||
          data['password'] is! String) {
        throw const FormatException('Invalid credentials format');
      }
      final username = (data['username'] as String).trim().toLowerCase();
      final password = data['password'] as String;
      if (!usernamePattern.hasMatch(username) ||
          password.isEmpty ||
          utf8.encode(password).length > 256) {
        throw const FormatException('Invalid credentials format');
      }
      final account = await store.account(username);
      final valid = await passwords.verify(
        password,
        account?.passwordHash ?? unknownAccountHash,
      );
      if (!valid || account == null || !account.enabled) {
        _reply(res, 401, {'error': 'invalid_credentials'});
        return;
      }
      final token = await store.createSession(account.id);
      _reply(res, 201, {
        'token': token,
        'expires_in': Store.sessionLifetime.inSeconds,
      });
    } finally {
      _activeLogins--;
    }
  }

  bool _withinLimit(String address) {
    final now = DateTime.now();
    _attempts.removeWhere((_, entry) => !entry.expires.isAfter(now));
    final existing = _attempts[address];
    if (existing == null && _attempts.length >= 2048 ||
        (existing?.count ?? 0) >= 15) {
      return false;
    }
    _attempts[address] = (
      expires: existing?.expires ?? now.add(const Duration(minutes: 1)),
      count: (existing?.count ?? 0) + 1,
    );
    return true;
  }

  void _reply(HttpResponse res, int status, Object payload) {
    res.statusCode = status;
    res.write(jsonEncode(payload));
  }
}
