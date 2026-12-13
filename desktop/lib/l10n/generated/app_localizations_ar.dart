// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Arabic (`ar`).
class AppLocalizationsAr extends AppLocalizations {
  AppLocalizationsAr([String locale = 'ar']) : super(locale);

  @override
  String get appTitle => 'HR Pro لبنان';

  @override
  String get workspace => 'مساحة العمل';

  @override
  String get companies => 'الشركات';

  @override
  String get companyDirectory => 'دليل الشركات';

  @override
  String get companyIntro => 'الشركات المتاحة لحسابك';

  @override
  String get companyCode => 'رمز الشركة';

  @override
  String get companyName => 'اسم الشركة';

  @override
  String get username => 'اسم المستخدم';

  @override
  String get password => 'كلمة المرور';

  @override
  String get signIn => 'تسجيل الدخول';

  @override
  String get signOut => 'تسجيل الخروج';

  @override
  String get signInHeading => 'سجّل الدخول إلى مساحة العمل';

  @override
  String get signInDetail => 'استخدم الحساب الذي أنشأه مسؤول النظام.';

  @override
  String get language => 'اللغة';

  @override
  String get english => 'English';

  @override
  String get arabic => 'العربية';

  @override
  String get french => 'Français';

  @override
  String get appearance => 'المظهر';

  @override
  String get systemTheme => 'حسب النظام';

  @override
  String get lightTheme => 'فاتح';

  @override
  String get darkTheme => 'داكن';

  @override
  String get retry => 'إعادة المحاولة';

  @override
  String get invalidCredentials =>
      'تحقّق من اسم المستخدم وكلمة المرور ثم أعد المحاولة.';

  @override
  String get serverUnavailable =>
      'يتعذّر الوصول إلى الخادم. تحقّق من الاتصال وحاول مجدداً.';

  @override
  String get sessionExpired => 'انتهت جلسة العمل. سجّل الدخول مجدداً.';

  @override
  String get rateLimited => 'محاولات كثيرة. انتظر دقيقة ثم أعد المحاولة.';

  @override
  String get requiredField => 'هذا الحقل مطلوب.';

  @override
  String get noCompanies => 'لا توجد شركات متاحة لحسابك.';

  @override
  String get searchCompanies => 'ابحث عن شركة';

  @override
  String get noSearchResults => 'لا توجد شركات تطابق البحث.';

  @override
  String get refresh => 'تحديث';

  @override
  String get branches => 'الفروع';

  @override
  String get addBranch => 'إضافة فرع';

  @override
  String get editBranch => 'تعديل الفرع';

  @override
  String get archiveBranch => 'أرشفة الفرع';

  @override
  String get archiveBranchPrompt => 'هل تريد أرشفة هذا الفرع؟';

  @override
  String get archived => 'مؤرشف';

  @override
  String get noBranches => 'لا توجد فروع لهذه الشركة.';

  @override
  String get branchCode => 'رمز الفرع';

  @override
  String get branchNameArabic => 'اسم الفرع بالعربية';

  @override
  String get branchNameEnglish => 'اسم الفرع بالإنجليزية';

  @override
  String get branchNameFrench => 'اسم الفرع بالفرنسية';

  @override
  String get invalidBranchCode =>
      'استخدم حرفين إلى ٢٠ من الأحرف اللاتينية أو الأرقام أو - أو _.';

  @override
  String get save => 'حفظ';

  @override
  String get cancel => 'إلغاء';

  @override
  String get accessDenied => 'ليس لديك صلاحية لهذا الإجراء.';

  @override
  String get branchConflict =>
      'الرمز مستخدم أو تغيّر الفرع منذ فتحه. حدّث القائمة ثم حاول مجدداً.';

  @override
  String get branchHasActiveEmployees =>
      'ما زال هناك موظفون نشطون معيّنون لهذا الفرع. انقلهم إلى فرع آخر قبل أرشفة الفرع.';

  @override
  String get addCompany => 'إنشاء شركة';

  @override
  String get editCompany => 'تعديل الشركة';

  @override
  String get archiveCompany => 'أرشفة الشركة';

  @override
  String get archiveCompanyPrompt =>
      'ستُزال الشركة وفروعها من الدليل النشط وتُحفظ سجلاتها.';

  @override
  String get companyProfile => 'ملف الشركة';

  @override
  String get nameArabic => 'الاسم بالعربية';

  @override
  String get nameEnglish => 'الاسم بالإنجليزية';

  @override
  String get nameFrench => 'الاسم بالفرنسية';

  @override
  String get taxNumber => 'الرقم المالي';

  @override
  String get registrationNumber => 'رقم السجل التجاري';

  @override
  String get nssfNumber => 'رقم تسجيل الضمان الاجتماعي';

  @override
  String get companyAddress => 'العنوان';

  @override
  String get companyPhone => 'رقم الهاتف';

  @override
  String get companyCurrency => 'عملة الشركة';

  @override
  String get invalidCurrency => 'أدخل رمز العملة بثلاثة أحرف، مثل LBP أو USD.';

  @override
  String get companyConflict =>
      'تغيّرت بيانات الشركة أو أن الرمز مستخدم. حدّث الدليل وتحقّق من رمز الشركة.';

  @override
  String get close => 'إغلاق';

  @override
  String get organizationUnits => 'هيكل المؤسسة';

  @override
  String get organizationIntro =>
      'الأقسام والأقسام الفرعية والفرق ومراكز الكلفة';

  @override
  String get emptyOrganization => 'ما في عناصر هيكلية بعد.';

  @override
  String get addOrganizationUnit => 'إضافة وحدة';

  @override
  String get editOrganizationUnit => 'تعديل الوحدة';

  @override
  String get archiveOrganizationUnit => 'أرشفة الوحدة';

  @override
  String get archiveOrganizationPrompt =>
      'لازم تأرشف الوحدات التابعة قبل هالوحدة. السجلات المحفوظة بتبقى موجودة.';

  @override
  String get department => 'قسم';

  @override
  String get section => 'قسم فرعي';

  @override
  String get team => 'فريق';

  @override
  String get costCenter => 'مركز كلفة';

  @override
  String get organizationLevel => 'نوع الوحدة';

  @override
  String get parentUnit => 'الوحدة الأب';

  @override
  String get companyWide => 'على مستوى الشركة';

  @override
  String get organizationCode => 'رمز الوحدة';

  @override
  String get unitNameArabic => 'اسم الوحدة بالعربية';

  @override
  String get unitNameEnglish => 'اسم الوحدة بالإنجليزية';

  @override
  String get unitNameFrench => 'اسم الوحدة بالفرنسية';

  @override
  String get organizationConflict =>
      'الرمز مستخدم أو تغيّر الأب، أو بعد في وحدات تابعة فعّالة. حدّث الصفحة وتحقّق من الهيكل.';

  @override
  String get organizationUnitHasActiveEmployees =>
      'ما زال هناك موظفون نشطون معيّنون لهذه الوحدة التنظيمية. انقلهم إلى وحدة أخرى قبل أرشفتها.';

  @override
  String get organizationMoveSubtreeTitle => 'نقل الشجرة التنظيمية';

  @override
  String get organizationMoveSubtreeConfirmation =>
      'سيؤدي هذا إلى نقل هذه الوحدة وكل الوحدات التابعة لها إلى الفرع المحدد. '
      'لن ينتقل الموظفون معها. انقل التعيينات الحالية المؤهلة عبر دليل الموظفين '
      '← نقل الموظف (F16). اسأل مديراً مخولاً عن كيفية معالجة أي ارتباط وحدة '
      'حالي لموظف سابق قبل المتابعة.';

  @override
  String get organizationMoveSubtreeAction => 'نقل الشجرة';

  @override
  String get organizationSubtreeHasCurrentAssignments =>
      'ما زالت في هذه الشجرة تعيينات حالية لموظفين. انقل الموظفين المؤهلين عبر '
      'دليل الموظفين ← نقل الموظف (F16). اسأل مديراً مخولاً عن كيفية معالجة '
      'ارتباطات الوحدات الحالية للموظفين السابقين، ثم حدّث الدليل وحاول مجدداً. '
      'النقل لا يغيّر تعيينات الموظفين.';

  @override
  String get organizationRefreshAndRetry =>
      'تغيّر الهيكل التنظيمي أو تعارض النقل مع بنيته الحالية. حدّث الدليل ثم '
      'حاول مجدداً.';

  @override
  String get organizationSubtreeTooLarge =>
      'هذه الشجرة التنظيمية أكبر من الحد المسموح لنقلها في طلب واحد. تواصل مع '
      'مدير النظام.';

  @override
  String get dailyOvertimeMinimum => 'الحد الأدنى للإضافي اليومي';

  @override
  String get dailyOvertimeMinimumInput =>
      'الحد الأدنى للإضافي اليومي للمراجعة (0–1440 دقيقة)';

  @override
  String get dailyOvertimeMinimumInvalid =>
      'أدخل حدًّا أدنى للإضافي اليومي بين 0 و1440 دقيقة.';

  @override
  String get dailyOvertimeMinimumHelp =>
      'عند بلوغ الحد الأدنى للإضافي اليومي، يتأهّل المجموع كاملاً للمراجعة. أدخل صفرًا لتعطيل الحد.';

  @override
  String get dailyOvertimeMinimumDisabled => 'متوقف';

  @override
  String dailyOvertimeMinimumMinutes(int count) {
    return '$count دقيقة';
  }

  @override
  String get dailyOvertimeBelowMinimum => 'إضافي دون الحد الأدنى';

  @override
  String dailyOvertimeBelowMinimumDays(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count يومًا',
      few: '$count أيام',
      two: 'يومان',
      one: 'يوم واحد',
    );
    return '$_temp0';
  }

  @override
  String get dailyOvertimeCandidate => 'الإضافي قبل تطبيق الحد الأدنى';

  @override
  String get dailyOvertimeMinimumCheck => 'نتيجة الحد الأدنى';

  @override
  String get dailyOvertimeQualifies => 'مؤهّل للمراجعة';

  @override
  String get dailyOvertimeDoesNotQualify => 'دون الحد الأدنى للمراجعة';

  @override
  String get overtimeFactors => 'معاملات الإضافي';

  @override
  String get overtimeWorkdayFactor => 'معامل يوم العمل';

  @override
  String get overtimeWeeklyRestFactor => 'معامل الراحة الأسبوعية';

  @override
  String get overtimeCompanyHolidayFactor => 'معامل عطلة الشركة';

  @override
  String get overtimeFactorHelp =>
      'استخدم ١ لإبقاء الدقائق كما هي. يُطبّق المعامل على الدقائق المؤهّلة للمراجعة.';

  @override
  String get overtimeFactorInvalid =>
      'أدخل معاملًا موجبًا يصل إلى ثلاث خانات قبل الفاصلة وأربع خانات بعدها.';

  @override
  String get overtimeWeightedReviewable => 'الإضافي المؤهّل بعد تطبيق المعامل';

  @override
  String get overtimeWeightedRequested => 'الدقائق المطلوبة بعد تطبيق المعامل';

  @override
  String get overtimeWeightedApproved => 'الدقائق المعتمدة بعد تطبيق المعامل';

  @override
  String get overtimeMultiplier => 'معامل الإضافي';

  @override
  String get overtimeWeightedMinutesUnit => 'دقيقة';

  @override
  String get scheduleAffectsClosedAttendance =>
      'يؤثّر تعديل الدوام على فترة حضور مقفلة. غيّر تاريخ السريان أو أعد فتح الفترة من مراجعة الحضور.';

  @override
  String get oneDaySchedule => 'دوام ليوم واحد';

  @override
  String get oneDayAction => 'الدوام لهذا التاريخ';

  @override
  String get oneDayWork => 'تعيين دوام';

  @override
  String get oneDayRest => 'تعيين يوم راحة';

  @override
  String get oneDayRestore => 'الرجوع للجدول العادي';

  @override
  String get oneDayHelp =>
      'عيّن دوام أو يوم راحة بالتاريخ المحدّد، بما فيه أيام العطل المضافة.';

  @override
  String get oneDayDate => 'التاريخ المحدّد · YYYY-MM-DD';

  @override
  String get oneDayScheduleHistory => 'سجل الدوام ليوم واحد';

  @override
  String get oneDayWorkApplied => 'دوام استثنائي';

  @override
  String get oneDayRestApplied => 'راحة استثنائية';

  @override
  String get workCalendar => 'تقويم الدوام';

  @override
  String get workCalendarWeek => 'أسبوع';

  @override
  String get workCalendarMonth => 'شهر';

  @override
  String get workCalendarPrevious => 'الفترة السابقة';

  @override
  String get workCalendarNext => 'الفترة التالية';

  @override
  String get workCalendarAllBranches => 'كل الفروع';

  @override
  String get workCalendarEmpty => 'لا يوجد موظفون ضمن هذا العرض';

  @override
  String get workCalendarEmployee => 'الموظف';

  @override
  String get workCalendarScheduled => 'دوام مجدول';

  @override
  String get workCalendarHolidayWork => 'دوام في عطلة';

  @override
  String get workCalendarFlexible => 'دوام مرن';

  @override
  String get workCalendarHoliday => 'عطلة';

  @override
  String get workCalendarRest => 'يوم راحة';

  @override
  String get workCalendarNoSchedule => 'بلا جدول';

  @override
  String get workCalendarPreviousPage => 'صفحة الموظفين السابقة';

  @override
  String get workCalendarNextPage => 'صفحة الموظفين التالية';

  @override
  String workCalendarPage(int page) {
    return 'الصفحة $page';
  }

  @override
  String get attendanceInitialLoading =>
      'جارٍ تحميل الحضور…';

  @override
  String get attendanceQueueLoading =>
      'جارٍ تحميل قائمة الانتظار…';

  @override
  String get unmappedQueueEmpty =>
      'لا توجد حركات حضور غير معيّنة متاحة للعرض لهذا الفرع.';

  @override
  String get correctionQueueEmpty =>
      'لا توجد طلبات تصحيح حضور متاحة للعرض لهذا الفرع.';

  @override
  String get attendancePreviousPage =>
      'الصفحة السابقة';

  @override
  String get attendanceNextPage =>
      'الصفحة التالية';

  @override
  String attendanceQueuePage(int total, int page, int pages) {
    return '$total · $page / $pages';
  }

  @override
  String get workScheduleOverlap => 'يتداخل الدوام المقترح مع مناوبة أخرى.';

  @override
  String workScheduleOverlapAt(String date, String startTime, String endTime) {
    return 'تداخل مناوبات بتاريخ $date من $startTime إلى $endTime.';
  }

  @override
  String workCalendarOverlap(String dates) {
    return 'تداخل مناوبات مع $dates';
  }

  @override
  String get employeeDocumentListFailed =>
      'تعذّر تحميل وثائق الموظفين. تحقّق من الاتصال وحاول مجدداً.';

  @override
  String get employeeDocumentUploadFailed =>
      'تعذّر رفع الوثيقة. تحقّق من الاتصال وحاول مجدداً.';

  @override
  String get employeeDocumentDownloadFailed =>
      'تعذّر تنزيل الوثيقة. تحقّق من الاتصال وحاول مجدداً.';

  @override
  String get employeeDocumentSaveFailed =>
      'تعذّر حفظ الوثيقة في المكان المحدد. اختر مكاناً آخر وحاول مجدداً.';

  @override
  String get employeeDocumentArchiveFailed =>
      'تعذّرت أرشفة الوثيقة. ستبقى في القائمة؛ حاول مجدداً عند توفر الاتصال.';

  @override
  String get employeeDocumentConflict =>
      'تغيّر سجل الوثيقة. حدّث القائمة قبل المحاولة مجدداً.';

  @override
  String get employeeDocumentUploadConflict =>
      'تغيّر ملف الموظف. أعد فتحه قبل رفع الوثيقة.';

  @override
  String get employeeDocumentArchiveConflict =>
      'تغيّرت الوثيقة ولم تُؤرشف. ستبقى في القائمة؛ حدّثها قبل المحاولة مجدداً.';

  @override
  String get employeeDocumentArchiveDenied =>
      'ليس لديك صلاحية لأرشفة هذه الوثيقة. ستبقى في القائمة.';

  @override
  String get employeeDocumentInvalidUpload =>
      'لا يمكن رفع هذا الملف. اختر PDF أو JPG أو PNG صالحاً بحجم لا يتجاوز 10 MB.';

  @override
  String get employeeDocumentFileOpenFailed =>
      'تعذّرت قراءة الملف المحدد. اختره مجدداً أو تحقّق من صلاحية الوصول إليه.';

  @override
  String get contractExpiryUpcoming => 'العقود القادمة على الانتهاء';

  @override
  String get contractExpiryLoadMore => 'تحميل المزيد';

  @override
  String get contractExpiryLoadFailed =>
      'تعذّر تحميل تنبيهات انتهاء العقود. حدّث الصفحة أو حاول تحميل المزيد مجدداً.';
}
