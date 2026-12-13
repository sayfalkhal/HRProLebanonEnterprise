// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get appTitle => 'HR Pro Lebanon';

  @override
  String get workspace => 'Workspace';

  @override
  String get companies => 'Companies';

  @override
  String get companyDirectory => 'Company directory';

  @override
  String get companyIntro => 'Companies available to your account';

  @override
  String get companyCode => 'Company code';

  @override
  String get companyName => 'Company name';

  @override
  String get username => 'Username';

  @override
  String get password => 'Password';

  @override
  String get signIn => 'Sign in';

  @override
  String get signOut => 'Sign out';

  @override
  String get signInHeading => 'Sign in to your workspace';

  @override
  String get signInDetail => 'Use the account created by your administrator.';

  @override
  String get language => 'Language';

  @override
  String get english => 'English';

  @override
  String get arabic => 'العربية';

  @override
  String get french => 'Français';

  @override
  String get appearance => 'Appearance';

  @override
  String get systemTheme => 'System';

  @override
  String get lightTheme => 'Light';

  @override
  String get darkTheme => 'Dark';

  @override
  String get retry => 'Retry';

  @override
  String get invalidCredentials =>
      'Check your username and password and try again.';

  @override
  String get serverUnavailable =>
      'The host is unavailable. Check the connection and try again.';

  @override
  String get sessionExpired => 'Your session has ended. Sign in again.';

  @override
  String get rateLimited => 'Too many attempts. Wait a minute and try again.';

  @override
  String get requiredField => 'This field is required.';

  @override
  String get noCompanies => 'Your account has no available companies.';

  @override
  String get searchCompanies => 'Find a company';

  @override
  String get noSearchResults => 'No companies match your search.';

  @override
  String get refresh => 'Refresh';

  @override
  String get branches => 'Branches';

  @override
  String get addBranch => 'Add branch';

  @override
  String get editBranch => 'Edit branch';

  @override
  String get archiveBranch => 'Archive branch';

  @override
  String get archiveBranchPrompt => 'Archive this branch?';

  @override
  String get archived => 'Archived';

  @override
  String get noBranches => 'This company has no branches.';

  @override
  String get branchCode => 'Branch code';

  @override
  String get branchNameArabic => 'Branch name in Arabic';

  @override
  String get branchNameEnglish => 'Branch name in English';

  @override
  String get branchNameFrench => 'Branch name in French';

  @override
  String get invalidBranchCode =>
      'Use 2 to 20 letters, digits, hyphens, or underscores.';

  @override
  String get save => 'Save';

  @override
  String get cancel => 'Cancel';

  @override
  String get accessDenied => 'You do not have permission for this action.';

  @override
  String get branchConflict =>
      'The code is in use or the branch has changed. Refresh and try again.';

  @override
  String get branchHasActiveEmployees =>
      'This branch has active employees assigned. Reassign them before archiving the branch.';

  @override
  String get addCompany => 'Create company';

  @override
  String get editCompany => 'Edit company';

  @override
  String get archiveCompany => 'Archive company';

  @override
  String get archiveCompanyPrompt =>
      'The company and its branches will be removed from the active directory. Its records will be kept.';

  @override
  String get companyProfile => 'Company profile';

  @override
  String get nameArabic => 'Arabic name';

  @override
  String get nameEnglish => 'English name';

  @override
  String get nameFrench => 'French name';

  @override
  String get taxNumber => 'Tax number';

  @override
  String get registrationNumber => 'Commercial registration number';

  @override
  String get nssfNumber => 'NSSF registration number';

  @override
  String get companyAddress => 'Address';

  @override
  String get companyPhone => 'Phone number';

  @override
  String get companyCurrency => 'Company currency';

  @override
  String get invalidCurrency =>
      'Enter a three-letter currency code, such as LBP or USD.';

  @override
  String get companyConflict =>
      'The company changed or the code is already in use. Refresh the directory and check the company code.';

  @override
  String get close => 'Close';

  @override
  String get organizationUnits => 'Organization structure';

  @override
  String get organizationIntro =>
      'Departments, sections, teams and cost centers';

  @override
  String get emptyOrganization => 'No organization units have been added.';

  @override
  String get addOrganizationUnit => 'Add unit';

  @override
  String get editOrganizationUnit => 'Edit unit';

  @override
  String get archiveOrganizationUnit => 'Archive unit';

  @override
  String get archiveOrganizationPrompt =>
      'Active child units must be archived first. Existing records will be kept.';

  @override
  String get department => 'Department';

  @override
  String get section => 'Section';

  @override
  String get team => 'Team';

  @override
  String get costCenter => 'Cost center';

  @override
  String get organizationLevel => 'Unit type';

  @override
  String get parentUnit => 'Parent unit';

  @override
  String get companyWide => 'All branches';

  @override
  String get organizationCode => 'Unit code';

  @override
  String get unitNameArabic => 'Arabic unit name';

  @override
  String get unitNameEnglish => 'English unit name';

  @override
  String get unitNameFrench => 'French unit name';

  @override
  String get organizationConflict =>
      'The code is already used, the parent changed, or active child units need attention. Refresh and try again.';

  @override
  String get organizationUnitHasActiveEmployees =>
      'This unit has active employees assigned. Reassign them before archiving the unit.';

  @override
  String get organizationMoveSubtreeTitle => 'Move organization subtree';

  @override
  String get organizationMoveSubtreeConfirmation =>
      'This moves this unit and all its descendants to the selected branch. '
      'Employees will not move. Transfer eligible current assignments through '
      'Employee Directory → Transfer (F16). Ask an authorized administrator '
      'how to resolve any former employee’s current unit link before continuing.';

  @override
  String get organizationMoveSubtreeAction => 'Move subtree';

  @override
  String get organizationSubtreeHasCurrentAssignments =>
      'Current employee assignments remain in this subtree. Transfer eligible '
      'employees through Employee Directory → Transfer (F16). Ask an authorized '
      'administrator how to resolve former employee links, then refresh and try '
      'again. The move does not change employee assignments.';

  @override
  String get organizationRefreshAndRetry =>
      'The organization tree changed or the move conflicts with its structure. '
      'Refresh the directory and try again.';

  @override
  String get organizationSubtreeTooLarge =>
      'This organization subtree is too large to move in one request. '
      'Contact your administrator.';

  @override
  String get dailyOvertimeMinimum => 'Minimum daily overtime';

  @override
  String get dailyOvertimeMinimumInput =>
      'Minimum daily overtime for review (0–1440 min)';

  @override
  String get dailyOvertimeMinimumInvalid =>
      'Enter a daily overtime minimum from 0 to 1440 minutes.';

  @override
  String get dailyOvertimeMinimumHelp =>
      'Once daily overtime reaches the minimum, the full amount qualifies for review. Enter zero to disable the threshold.';

  @override
  String get dailyOvertimeMinimumDisabled => 'Disabled';

  @override
  String dailyOvertimeMinimumMinutes(int count) {
    return '$count min';
  }

  @override
  String get dailyOvertimeBelowMinimum => 'Overtime below minimum';

  @override
  String dailyOvertimeBelowMinimumDays(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count days',
      one: '1 day',
    );
    return '$_temp0';
  }

  @override
  String get dailyOvertimeCandidate => 'Overtime before the threshold check';

  @override
  String get dailyOvertimeMinimumCheck => 'Minimum check';

  @override
  String get dailyOvertimeQualifies => 'Qualifies for review';

  @override
  String get dailyOvertimeDoesNotQualify => 'Below the minimum for review';

  @override
  String get overtimeFactors => 'Overtime multipliers';

  @override
  String get overtimeWorkdayFactor => 'Workday multiplier';

  @override
  String get overtimeWeeklyRestFactor => 'Weekly rest multiplier';

  @override
  String get overtimeCompanyHolidayFactor => 'Company holiday multiplier';

  @override
  String get overtimeFactorHelp =>
      'Use 1 for the original minutes. The multiplier applies to minutes eligible for review.';

  @override
  String get overtimeFactorInvalid =>
      'Enter a positive multiplier with up to three digits before the decimal point and four after it.';

  @override
  String get overtimeWeightedReviewable =>
      'Weighted overtime eligible for review';

  @override
  String get overtimeWeightedRequested => 'Weighted minutes requested';

  @override
  String get overtimeWeightedApproved => 'Weighted minutes approved';

  @override
  String get overtimeMultiplier => 'Overtime multiplier';

  @override
  String get overtimeWeightedMinutesUnit => 'min';

  @override
  String get scheduleAffectsClosedAttendance =>
      'This schedule change affects a closed attendance period. Change the effective date or reopen the period through attendance review.';

  @override
  String get oneDaySchedule => 'One-day schedule';

  @override
  String get oneDayAction => 'Schedule for the date';

  @override
  String get oneDayWork => 'Assign a shift';

  @override
  String get oneDayRest => 'Set a rest day';

  @override
  String get oneDayRestore => 'Use the usual schedule';

  @override
  String get oneDayHelp =>
      'Apply a shift or rest day on the selected date, including configured holidays.';

  @override
  String get oneDayDate => 'Selected date · YYYY-MM-DD';

  @override
  String get oneDayScheduleHistory => 'One-day schedule history';

  @override
  String get oneDayWorkApplied => 'One-day shift';

  @override
  String get oneDayRestApplied => 'One-day rest';

  @override
  String get workCalendar => 'Work schedule calendar';

  @override
  String get workCalendarWeek => 'Week';

  @override
  String get workCalendarMonth => 'Month';

  @override
  String get workCalendarPrevious => 'Previous period';

  @override
  String get workCalendarNext => 'Next period';

  @override
  String get workCalendarAllBranches => 'All branches';

  @override
  String get workCalendarEmpty => 'No employees in this view';

  @override
  String get workCalendarEmployee => 'Employee';

  @override
  String get workCalendarScheduled => 'Scheduled shift';

  @override
  String get workCalendarHolidayWork => 'Holiday work';

  @override
  String get workCalendarFlexible => 'Flexible shift';

  @override
  String get workCalendarHoliday => 'Holiday';

  @override
  String get workCalendarRest => 'Rest day';

  @override
  String get workCalendarNoSchedule => 'No schedule';

  @override
  String get workCalendarPreviousPage => 'Previous employee page';

  @override
  String get workCalendarNextPage => 'Next employee page';

  @override
  String workCalendarPage(int page) {
    return 'Page $page';
  }

  @override
  String get attendanceInitialLoading =>
      'Loading attendance…';

  @override
  String get attendanceQueueLoading =>
      'Loading queue…';

  @override
  String get unmappedQueueEmpty =>
      'No unmapped attendance movements are available to display for this branch.';

  @override
  String get correctionQueueEmpty =>
      'No attendance correction requests are available to display for this branch.';

  @override
  String get attendancePreviousPage =>
      'Previous page';

  @override
  String get attendanceNextPage =>
      'Next page';

  @override
  String attendanceQueuePage(int total, int page, int pages) {
    return '$total · $page / $pages';
  }

  @override
  String get workScheduleOverlap =>
      'The proposed schedule overlaps another shift.';

  @override
  String workScheduleOverlapAt(String date, String startTime, String endTime) {
    return 'Shift overlap on $date from $startTime to $endTime.';
  }

  @override
  String workCalendarOverlap(String dates) {
    return 'Shift overlap with $dates';
  }

  @override
  String get employeeDocumentListFailed =>
      'Could not load employee documents. Check the connection and try again.';

  @override
  String get employeeDocumentUploadFailed =>
      'Could not upload the document. Check the connection and try again.';

  @override
  String get employeeDocumentDownloadFailed =>
      'Could not download the document. Check the connection and try again.';

  @override
  String get employeeDocumentSaveFailed =>
      'Could not save the document to the selected location. Choose another location and try again.';

  @override
  String get employeeDocumentArchiveFailed =>
      'Could not archive the document. It remains in the list; retry when the connection is available.';

  @override
  String get employeeDocumentConflict =>
      'The document record changed. Refresh the list before trying again.';

  @override
  String get employeeDocumentUploadConflict =>
      'The employee record changed. Reopen it before uploading.';

  @override
  String get employeeDocumentArchiveConflict =>
      'The document changed and was not archived. It remains in the list; refresh before trying again.';

  @override
  String get employeeDocumentArchiveDenied =>
      'You do not have permission to archive this document. It remains in the list.';

  @override
  String get employeeDocumentInvalidUpload =>
      'This file cannot be uploaded. Choose a valid PDF, JPG or PNG up to 10 MB.';

  @override
  String get employeeDocumentFileOpenFailed =>
      'Could not read the selected file. Choose it again or check file access.';

  @override
  String get contractExpiryUpcoming => 'Upcoming contract expiries';

  @override
  String get contractExpiryLoadMore => 'Load more';

  @override
  String get contractExpiryLoadFailed =>
      'Could not load contract expiry alerts. Refresh or try loading more again.';
}
