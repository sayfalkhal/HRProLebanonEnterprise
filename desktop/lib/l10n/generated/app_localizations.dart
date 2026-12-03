import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart' as intl;

import 'app_localizations_ar.dart';
import 'app_localizations_en.dart';
import 'app_localizations_fr.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'generated/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale)
    : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations? of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations);
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegate, GlobalCupertinoLocalizations.delegate,
  /// and GlobalWidgetsLocalizations.delegate.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
        delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[
    Locale('ar'),
    Locale('en'),
    Locale('fr'),
  ];

  /// No description provided for @appTitle.
  ///
  /// In en, this message translates to:
  /// **'HR Pro Lebanon'**
  String get appTitle;

  /// No description provided for @workspace.
  ///
  /// In en, this message translates to:
  /// **'Workspace'**
  String get workspace;

  /// No description provided for @companies.
  ///
  /// In en, this message translates to:
  /// **'Companies'**
  String get companies;

  /// No description provided for @companyDirectory.
  ///
  /// In en, this message translates to:
  /// **'Company directory'**
  String get companyDirectory;

  /// No description provided for @companyIntro.
  ///
  /// In en, this message translates to:
  /// **'Companies available to your account'**
  String get companyIntro;

  /// No description provided for @companyCode.
  ///
  /// In en, this message translates to:
  /// **'Company code'**
  String get companyCode;

  /// No description provided for @companyName.
  ///
  /// In en, this message translates to:
  /// **'Company name'**
  String get companyName;

  /// No description provided for @username.
  ///
  /// In en, this message translates to:
  /// **'Username'**
  String get username;

  /// No description provided for @password.
  ///
  /// In en, this message translates to:
  /// **'Password'**
  String get password;

  /// No description provided for @signIn.
  ///
  /// In en, this message translates to:
  /// **'Sign in'**
  String get signIn;

  /// No description provided for @signOut.
  ///
  /// In en, this message translates to:
  /// **'Sign out'**
  String get signOut;

  /// No description provided for @signInHeading.
  ///
  /// In en, this message translates to:
  /// **'Sign in to your workspace'**
  String get signInHeading;

  /// No description provided for @signInDetail.
  ///
  /// In en, this message translates to:
  /// **'Use the account created by your administrator.'**
  String get signInDetail;

  /// No description provided for @language.
  ///
  /// In en, this message translates to:
  /// **'Language'**
  String get language;

  /// No description provided for @english.
  ///
  /// In en, this message translates to:
  /// **'English'**
  String get english;

  /// No description provided for @arabic.
  ///
  /// In en, this message translates to:
  /// **'العربية'**
  String get arabic;

  /// No description provided for @french.
  ///
  /// In en, this message translates to:
  /// **'Français'**
  String get french;

  /// No description provided for @appearance.
  ///
  /// In en, this message translates to:
  /// **'Appearance'**
  String get appearance;

  /// No description provided for @systemTheme.
  ///
  /// In en, this message translates to:
  /// **'System'**
  String get systemTheme;

  /// No description provided for @lightTheme.
  ///
  /// In en, this message translates to:
  /// **'Light'**
  String get lightTheme;

  /// No description provided for @darkTheme.
  ///
  /// In en, this message translates to:
  /// **'Dark'**
  String get darkTheme;

  /// No description provided for @retry.
  ///
  /// In en, this message translates to:
  /// **'Retry'**
  String get retry;

  /// No description provided for @invalidCredentials.
  ///
  /// In en, this message translates to:
  /// **'Check your username and password and try again.'**
  String get invalidCredentials;

  /// No description provided for @serverUnavailable.
  ///
  /// In en, this message translates to:
  /// **'The host is unavailable. Check the connection and try again.'**
  String get serverUnavailable;

  /// No description provided for @sessionExpired.
  ///
  /// In en, this message translates to:
  /// **'Your session has ended. Sign in again.'**
  String get sessionExpired;

  /// No description provided for @rateLimited.
  ///
  /// In en, this message translates to:
  /// **'Too many attempts. Wait a minute and try again.'**
  String get rateLimited;

  /// No description provided for @requiredField.
  ///
  /// In en, this message translates to:
  /// **'This field is required.'**
  String get requiredField;

  /// No description provided for @noCompanies.
  ///
  /// In en, this message translates to:
  /// **'Your account has no available companies.'**
  String get noCompanies;

  /// No description provided for @searchCompanies.
  ///
  /// In en, this message translates to:
  /// **'Find a company'**
  String get searchCompanies;

  /// No description provided for @noSearchResults.
  ///
  /// In en, this message translates to:
  /// **'No companies match your search.'**
  String get noSearchResults;

  /// No description provided for @refresh.
  ///
  /// In en, this message translates to:
  /// **'Refresh'**
  String get refresh;

  /// No description provided for @branches.
  ///
  /// In en, this message translates to:
  /// **'Branches'**
  String get branches;

  /// No description provided for @addBranch.
  ///
  /// In en, this message translates to:
  /// **'Add branch'**
  String get addBranch;

  /// No description provided for @editBranch.
  ///
  /// In en, this message translates to:
  /// **'Edit branch'**
  String get editBranch;

  /// No description provided for @archiveBranch.
  ///
  /// In en, this message translates to:
  /// **'Archive branch'**
  String get archiveBranch;

  /// No description provided for @archiveBranchPrompt.
  ///
  /// In en, this message translates to:
  /// **'Archive this branch?'**
  String get archiveBranchPrompt;

  /// No description provided for @archived.
  ///
  /// In en, this message translates to:
  /// **'Archived'**
  String get archived;

  /// No description provided for @noBranches.
  ///
  /// In en, this message translates to:
  /// **'This company has no branches.'**
  String get noBranches;

  /// No description provided for @branchCode.
  ///
  /// In en, this message translates to:
  /// **'Branch code'**
  String get branchCode;

  /// No description provided for @branchNameArabic.
  ///
  /// In en, this message translates to:
  /// **'Branch name in Arabic'**
  String get branchNameArabic;

  /// No description provided for @branchNameEnglish.
  ///
  /// In en, this message translates to:
  /// **'Branch name in English'**
  String get branchNameEnglish;

  /// No description provided for @branchNameFrench.
  ///
  /// In en, this message translates to:
  /// **'Branch name in French'**
  String get branchNameFrench;

  /// No description provided for @invalidBranchCode.
  ///
  /// In en, this message translates to:
  /// **'Use 2 to 20 letters, digits, hyphens, or underscores.'**
  String get invalidBranchCode;

  /// No description provided for @save.
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get save;

  /// No description provided for @cancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get cancel;

  /// No description provided for @accessDenied.
  ///
  /// In en, this message translates to:
  /// **'You do not have permission for this action.'**
  String get accessDenied;

  /// No description provided for @branchConflict.
  ///
  /// In en, this message translates to:
  /// **'The code is in use or the branch has changed. Refresh and try again.'**
  String get branchConflict;

  /// No description provided for @branchHasActiveEmployees.
  ///
  /// In en, this message translates to:
  /// **'This branch has active employees assigned. Reassign them before archiving the branch.'**
  String get branchHasActiveEmployees;

  /// No description provided for @addCompany.
  ///
  /// In en, this message translates to:
  /// **'Create company'**
  String get addCompany;

  /// No description provided for @editCompany.
  ///
  /// In en, this message translates to:
  /// **'Edit company'**
  String get editCompany;

  /// No description provided for @archiveCompany.
  ///
  /// In en, this message translates to:
  /// **'Archive company'**
  String get archiveCompany;

  /// No description provided for @archiveCompanyPrompt.
  ///
  /// In en, this message translates to:
  /// **'The company and its branches will be removed from the active directory. Its records will be kept.'**
  String get archiveCompanyPrompt;

  /// No description provided for @companyProfile.
  ///
  /// In en, this message translates to:
  /// **'Company profile'**
  String get companyProfile;

  /// No description provided for @nameArabic.
  ///
  /// In en, this message translates to:
  /// **'Arabic name'**
  String get nameArabic;

  /// No description provided for @nameEnglish.
  ///
  /// In en, this message translates to:
  /// **'English name'**
  String get nameEnglish;

  /// No description provided for @nameFrench.
  ///
  /// In en, this message translates to:
  /// **'French name'**
  String get nameFrench;

  /// No description provided for @taxNumber.
  ///
  /// In en, this message translates to:
  /// **'Tax number'**
  String get taxNumber;

  /// No description provided for @registrationNumber.
  ///
  /// In en, this message translates to:
  /// **'Commercial registration number'**
  String get registrationNumber;

  /// No description provided for @nssfNumber.
  ///
  /// In en, this message translates to:
  /// **'NSSF registration number'**
  String get nssfNumber;

  /// No description provided for @companyAddress.
  ///
  /// In en, this message translates to:
  /// **'Address'**
  String get companyAddress;

  /// No description provided for @companyPhone.
  ///
  /// In en, this message translates to:
  /// **'Phone number'**
  String get companyPhone;

  /// No description provided for @companyCurrency.
  ///
  /// In en, this message translates to:
  /// **'Company currency'**
  String get companyCurrency;

  /// No description provided for @invalidCurrency.
  ///
  /// In en, this message translates to:
  /// **'Enter a three-letter currency code, such as LBP or USD.'**
  String get invalidCurrency;

  /// No description provided for @companyConflict.
  ///
  /// In en, this message translates to:
  /// **'The company changed or the code is already in use. Refresh the directory and check the company code.'**
  String get companyConflict;

  /// No description provided for @close.
  ///
  /// In en, this message translates to:
  /// **'Close'**
  String get close;

  /// No description provided for @organizationUnits.
  ///
  /// In en, this message translates to:
  /// **'Organization structure'**
  String get organizationUnits;

  /// No description provided for @organizationIntro.
  ///
  /// In en, this message translates to:
  /// **'Departments, sections, teams and cost centers'**
  String get organizationIntro;

  /// No description provided for @emptyOrganization.
  ///
  /// In en, this message translates to:
  /// **'No organization units have been added.'**
  String get emptyOrganization;

  /// No description provided for @addOrganizationUnit.
  ///
  /// In en, this message translates to:
  /// **'Add unit'**
  String get addOrganizationUnit;

  /// No description provided for @editOrganizationUnit.
  ///
  /// In en, this message translates to:
  /// **'Edit unit'**
  String get editOrganizationUnit;

  /// No description provided for @archiveOrganizationUnit.
  ///
  /// In en, this message translates to:
  /// **'Archive unit'**
  String get archiveOrganizationUnit;

  /// No description provided for @archiveOrganizationPrompt.
  ///
  /// In en, this message translates to:
  /// **'Active child units must be archived first. Existing records will be kept.'**
  String get archiveOrganizationPrompt;

  /// No description provided for @department.
  ///
  /// In en, this message translates to:
  /// **'Department'**
  String get department;

  /// No description provided for @section.
  ///
  /// In en, this message translates to:
  /// **'Section'**
  String get section;

  /// No description provided for @team.
  ///
  /// In en, this message translates to:
  /// **'Team'**
  String get team;

  /// No description provided for @costCenter.
  ///
  /// In en, this message translates to:
  /// **'Cost center'**
  String get costCenter;

  /// No description provided for @organizationLevel.
  ///
  /// In en, this message translates to:
  /// **'Unit type'**
  String get organizationLevel;

  /// No description provided for @parentUnit.
  ///
  /// In en, this message translates to:
  /// **'Parent unit'**
  String get parentUnit;

  /// No description provided for @companyWide.
  ///
  /// In en, this message translates to:
  /// **'All branches'**
  String get companyWide;

  /// No description provided for @organizationCode.
  ///
  /// In en, this message translates to:
  /// **'Unit code'**
  String get organizationCode;

  /// No description provided for @unitNameArabic.
  ///
  /// In en, this message translates to:
  /// **'Arabic unit name'**
  String get unitNameArabic;

  /// No description provided for @unitNameEnglish.
  ///
  /// In en, this message translates to:
  /// **'English unit name'**
  String get unitNameEnglish;

  /// No description provided for @unitNameFrench.
  ///
  /// In en, this message translates to:
  /// **'French unit name'**
  String get unitNameFrench;

  /// No description provided for @organizationConflict.
  ///
  /// In en, this message translates to:
  /// **'The code is already used, the parent changed, or active child units need attention. Refresh and try again.'**
  String get organizationConflict;

  /// No description provided for @organizationUnitHasActiveEmployees.
  ///
  /// In en, this message translates to:
  /// **'This unit has active employees assigned. Reassign them before archiving the unit.'**
  String get organizationUnitHasActiveEmployees;

  /// No description provided for @organizationMoveSubtreeTitle.
  ///
  /// In en, this message translates to:
  /// **'Move organization subtree'**
  String get organizationMoveSubtreeTitle;

  /// No description provided for @organizationMoveSubtreeConfirmation.
  ///
  /// In en, this message translates to:
  /// **'This moves this unit and all its descendants to the selected branch. Employees will not move. Transfer eligible current assignments through Employee Directory → Transfer (F16). Ask an authorized administrator how to resolve any former employee’s current unit link before continuing.'**
  String get organizationMoveSubtreeConfirmation;

  /// No description provided for @organizationMoveSubtreeAction.
  ///
  /// In en, this message translates to:
  /// **'Move subtree'**
  String get organizationMoveSubtreeAction;

  /// No description provided for @organizationSubtreeHasCurrentAssignments.
  ///
  /// In en, this message translates to:
  /// **'Current employee assignments remain in this subtree. Transfer eligible employees through Employee Directory → Transfer (F16). Ask an authorized administrator how to resolve former employee links, then refresh and try again. The move does not change employee assignments.'**
  String get organizationSubtreeHasCurrentAssignments;

  /// No description provided for @organizationRefreshAndRetry.
  ///
  /// In en, this message translates to:
  /// **'The organization tree changed or the move conflicts with its structure. Refresh the directory and try again.'**
  String get organizationRefreshAndRetry;

  /// No description provided for @organizationSubtreeTooLarge.
  ///
  /// In en, this message translates to:
  /// **'This organization subtree is too large to move in one request. Contact your administrator.'**
  String get organizationSubtreeTooLarge;

  /// No description provided for @dailyOvertimeMinimum.
  ///
  /// In en, this message translates to:
  /// **'Minimum daily overtime'**
  String get dailyOvertimeMinimum;

  /// No description provided for @dailyOvertimeMinimumInput.
  ///
  /// In en, this message translates to:
  /// **'Minimum daily overtime for review (0–1440 min)'**
  String get dailyOvertimeMinimumInput;

  /// No description provided for @dailyOvertimeMinimumInvalid.
  ///
  /// In en, this message translates to:
  /// **'Enter a daily overtime minimum from 0 to 1440 minutes.'**
  String get dailyOvertimeMinimumInvalid;

  /// No description provided for @dailyOvertimeMinimumHelp.
  ///
  /// In en, this message translates to:
  /// **'Once daily overtime reaches the minimum, the full amount qualifies for review. Enter zero to disable the threshold.'**
  String get dailyOvertimeMinimumHelp;

  /// No description provided for @dailyOvertimeMinimumDisabled.
  ///
  /// In en, this message translates to:
  /// **'Disabled'**
  String get dailyOvertimeMinimumDisabled;

  /// No description provided for @dailyOvertimeMinimumMinutes.
  ///
  /// In en, this message translates to:
  /// **'{count} min'**
  String dailyOvertimeMinimumMinutes(int count);

  /// No description provided for @dailyOvertimeBelowMinimum.
  ///
  /// In en, this message translates to:
  /// **'Overtime below minimum'**
  String get dailyOvertimeBelowMinimum;

  /// No description provided for @dailyOvertimeBelowMinimumDays.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 day} other{{count} days}}'**
  String dailyOvertimeBelowMinimumDays(int count);

  /// No description provided for @dailyOvertimeCandidate.
  ///
  /// In en, this message translates to:
  /// **'Overtime before the threshold check'**
  String get dailyOvertimeCandidate;

  /// No description provided for @dailyOvertimeMinimumCheck.
  ///
  /// In en, this message translates to:
  /// **'Minimum check'**
  String get dailyOvertimeMinimumCheck;

  /// No description provided for @dailyOvertimeQualifies.
  ///
  /// In en, this message translates to:
  /// **'Qualifies for review'**
  String get dailyOvertimeQualifies;

  /// No description provided for @dailyOvertimeDoesNotQualify.
  ///
  /// In en, this message translates to:
  /// **'Below the minimum for review'**
  String get dailyOvertimeDoesNotQualify;

  /// No description provided for @overtimeFactors.
  ///
  /// In en, this message translates to:
  /// **'Overtime multipliers'**
  String get overtimeFactors;

  /// No description provided for @overtimeWorkdayFactor.
  ///
  /// In en, this message translates to:
  /// **'Workday multiplier'**
  String get overtimeWorkdayFactor;

  /// No description provided for @overtimeWeeklyRestFactor.
  ///
  /// In en, this message translates to:
  /// **'Weekly rest multiplier'**
  String get overtimeWeeklyRestFactor;

  /// No description provided for @overtimeCompanyHolidayFactor.
  ///
  /// In en, this message translates to:
  /// **'Company holiday multiplier'**
  String get overtimeCompanyHolidayFactor;

  /// No description provided for @overtimeFactorHelp.
  ///
  /// In en, this message translates to:
  /// **'Use 1 for the original minutes. The multiplier applies to minutes eligible for review.'**
  String get overtimeFactorHelp;

  /// No description provided for @overtimeFactorInvalid.
  ///
  /// In en, this message translates to:
  /// **'Enter a positive multiplier with up to three digits before the decimal point and four after it.'**
  String get overtimeFactorInvalid;

  /// No description provided for @overtimeWeightedReviewable.
  ///
  /// In en, this message translates to:
  /// **'Weighted overtime eligible for review'**
  String get overtimeWeightedReviewable;

  /// No description provided for @overtimeWeightedRequested.
  ///
  /// In en, this message translates to:
  /// **'Weighted minutes requested'**
  String get overtimeWeightedRequested;

  /// No description provided for @overtimeWeightedApproved.
  ///
  /// In en, this message translates to:
  /// **'Weighted minutes approved'**
  String get overtimeWeightedApproved;

  /// No description provided for @overtimeMultiplier.
  ///
  /// In en, this message translates to:
  /// **'Overtime multiplier'**
  String get overtimeMultiplier;

  /// No description provided for @overtimeWeightedMinutesUnit.
  ///
  /// In en, this message translates to:
  /// **'min'**
  String get overtimeWeightedMinutesUnit;

  /// No description provided for @scheduleAffectsClosedAttendance.
  ///
  /// In en, this message translates to:
  /// **'This schedule change affects a closed attendance period. Change the effective date or reopen the period through attendance review.'**
  String get scheduleAffectsClosedAttendance;

  /// No description provided for @oneDaySchedule.
  ///
  /// In en, this message translates to:
  /// **'One-day schedule'**
  String get oneDaySchedule;

  /// No description provided for @oneDayAction.
  ///
  /// In en, this message translates to:
  /// **'Schedule for the date'**
  String get oneDayAction;

  /// No description provided for @oneDayWork.
  ///
  /// In en, this message translates to:
  /// **'Assign a shift'**
  String get oneDayWork;

  /// No description provided for @oneDayRest.
  ///
  /// In en, this message translates to:
  /// **'Set a rest day'**
  String get oneDayRest;

  /// No description provided for @oneDayRestore.
  ///
  /// In en, this message translates to:
  /// **'Use the usual schedule'**
  String get oneDayRestore;

  /// No description provided for @oneDayHelp.
  ///
  /// In en, this message translates to:
  /// **'Apply a shift or rest day on the selected date, including configured holidays.'**
  String get oneDayHelp;

  /// No description provided for @oneDayDate.
  ///
  /// In en, this message translates to:
  /// **'Selected date · YYYY-MM-DD'**
  String get oneDayDate;

  /// No description provided for @oneDayScheduleHistory.
  ///
  /// In en, this message translates to:
  /// **'One-day schedule history'**
  String get oneDayScheduleHistory;

  /// No description provided for @oneDayWorkApplied.
  ///
  /// In en, this message translates to:
  /// **'One-day shift'**
  String get oneDayWorkApplied;

  /// No description provided for @oneDayRestApplied.
  ///
  /// In en, this message translates to:
  /// **'One-day rest'**
  String get oneDayRestApplied;

  /// No description provided for @workCalendar.
  ///
  /// In en, this message translates to:
  /// **'Work schedule calendar'**
  String get workCalendar;

  /// No description provided for @workCalendarWeek.
  ///
  /// In en, this message translates to:
  /// **'Week'**
  String get workCalendarWeek;

  /// No description provided for @workCalendarMonth.
  ///
  /// In en, this message translates to:
  /// **'Month'**
  String get workCalendarMonth;

  /// No description provided for @workCalendarPrevious.
  ///
  /// In en, this message translates to:
  /// **'Previous period'**
  String get workCalendarPrevious;

  /// No description provided for @workCalendarNext.
  ///
  /// In en, this message translates to:
  /// **'Next period'**
  String get workCalendarNext;

  /// No description provided for @workCalendarAllBranches.
  ///
  /// In en, this message translates to:
  /// **'All branches'**
  String get workCalendarAllBranches;

  /// No description provided for @workCalendarEmpty.
  ///
  /// In en, this message translates to:
  /// **'No employees in this view'**
  String get workCalendarEmpty;

  /// No description provided for @workCalendarEmployee.
  ///
  /// In en, this message translates to:
  /// **'Employee'**
  String get workCalendarEmployee;

  /// No description provided for @workCalendarScheduled.
  ///
  /// In en, this message translates to:
  /// **'Scheduled shift'**
  String get workCalendarScheduled;

  /// No description provided for @workCalendarHolidayWork.
  ///
  /// In en, this message translates to:
  /// **'Holiday work'**
  String get workCalendarHolidayWork;

  /// No description provided for @workCalendarFlexible.
  ///
  /// In en, this message translates to:
  /// **'Flexible shift'**
  String get workCalendarFlexible;

  /// No description provided for @workCalendarHoliday.
  ///
  /// In en, this message translates to:
  /// **'Holiday'**
  String get workCalendarHoliday;

  /// No description provided for @workCalendarRest.
  ///
  /// In en, this message translates to:
  /// **'Rest day'**
  String get workCalendarRest;

  /// No description provided for @workCalendarNoSchedule.
  ///
  /// In en, this message translates to:
  /// **'No schedule'**
  String get workCalendarNoSchedule;

  /// No description provided for @workCalendarPreviousPage.
  ///
  /// In en, this message translates to:
  /// **'Previous employee page'**
  String get workCalendarPreviousPage;

  /// No description provided for @workCalendarNextPage.
  ///
  /// In en, this message translates to:
  /// **'Next employee page'**
  String get workCalendarNextPage;

  /// No description provided for @workCalendarPage.
  ///
  /// In en, this message translates to:
  /// **'Page {page}'**
  String workCalendarPage(int page);

  String get attendanceInitialLoading;

  String get attendanceQueueLoading;

  String get unmappedQueueEmpty;

  String get correctionQueueEmpty;

  String get attendancePreviousPage;

  String get attendanceNextPage;

  String attendanceQueuePage(int total, int page, int pages);

  /// No description provided for @workScheduleOverlap.
  ///
  /// In en, this message translates to:
  /// **'The proposed schedule overlaps another shift.'**
  String get workScheduleOverlap;

  /// No description provided for @workScheduleOverlapAt.
  ///
  /// In en, this message translates to:
  /// **'Shift overlap on {date} from {startTime} to {endTime}.'**
  String workScheduleOverlapAt(String date, String startTime, String endTime);

  /// No description provided for @workCalendarOverlap.
  ///
  /// In en, this message translates to:
  /// **'Shift overlap with {dates}'**
  String workCalendarOverlap(String dates);

  /// No description provided for @employeeDocumentListFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not load employee documents. Check the connection and try again.'**
  String get employeeDocumentListFailed;

  /// No description provided for @employeeDocumentUploadFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not upload the document. Check the connection and try again.'**
  String get employeeDocumentUploadFailed;

  /// No description provided for @employeeDocumentDownloadFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not download the document. Check the connection and try again.'**
  String get employeeDocumentDownloadFailed;

  /// No description provided for @employeeDocumentSaveFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not save the document to the selected location. Choose another location and try again.'**
  String get employeeDocumentSaveFailed;

  /// No description provided for @employeeDocumentArchiveFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not archive the document. It remains in the list; retry when the connection is available.'**
  String get employeeDocumentArchiveFailed;

  /// No description provided for @employeeDocumentConflict.
  ///
  /// In en, this message translates to:
  /// **'The document record changed. Refresh the list before trying again.'**
  String get employeeDocumentConflict;

  /// No description provided for @employeeDocumentUploadConflict.
  ///
  /// In en, this message translates to:
  /// **'The employee record changed. Reopen it before uploading.'**
  String get employeeDocumentUploadConflict;

  /// No description provided for @employeeDocumentArchiveConflict.
  ///
  /// In en, this message translates to:
  /// **'The document changed and was not archived. It remains in the list; refresh before trying again.'**
  String get employeeDocumentArchiveConflict;

  /// No description provided for @employeeDocumentArchiveDenied.
  ///
  /// In en, this message translates to:
  /// **'You do not have permission to archive this document. It remains in the list.'**
  String get employeeDocumentArchiveDenied;

  /// No description provided for @employeeDocumentInvalidUpload.
  ///
  /// In en, this message translates to:
  /// **'This file cannot be uploaded. Choose a valid PDF, JPG or PNG up to 10 MB.'**
  String get employeeDocumentInvalidUpload;

  /// No description provided for @employeeDocumentFileOpenFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not read the selected file. Choose it again or check file access.'**
  String get employeeDocumentFileOpenFailed;

  /// No description provided for @contractExpiryUpcoming.
  ///
  /// In en, this message translates to:
  /// **'Upcoming contract expiries'**
  String get contractExpiryUpcoming;

  /// No description provided for @contractExpiryLoadMore.
  ///
  /// In en, this message translates to:
  /// **'Load more'**
  String get contractExpiryLoadMore;

  /// No description provided for @contractExpiryLoadFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not load contract expiry alerts. Refresh or try loading more again.'**
  String get contractExpiryLoadFailed;
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) =>
      <String>['ar', 'en', 'fr'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'ar':
      return AppLocalizationsAr();
    case 'en':
      return AppLocalizationsEn();
    case 'fr':
      return AppLocalizationsFr();
  }

  throw FlutterError(
    'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}
