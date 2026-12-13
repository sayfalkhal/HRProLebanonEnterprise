# سجل تكليفات v2 — مهام معتمدة للتكليف حسب النطاق؛ باقي المهام backlog
خط الأساس 2a61b936822e8e927ddb965dcc22102d13939cf3. هذه ليست قائمة نهائية لكل نواقص المشروع؛ المهمات التالية جاهزة للتدقيق أو التحضير فقط، ويحدد المنسق المسارات الدقيقة قبل كل تنفيذ. مدد العمل تشمل تجهيز ومراجعة وهامش، والتقرير +5 دقائق. الترقيم لا يعني التنفيذ المتوازي إذا وجدت تبعية. لا تعدل ملفات المصدر في مهام الجرد. كل تقرير في Issue المهمة فقط (لا ملف مركزي مشترك).

| ID | الهدف | دقائق | نطاق الكتابة الحصري / التبعية |
|---|---|---:|---|
| 000 | استبدال السياسة القديمة | 20 | AGENTS.md؛ docs/DEVELOPMENT_PLAN.md؛ docs/MANAGER_PROTOCOL.md؛ docs/TASK_PLAN_V2.md. تم تثبيت السياسة؛ لا تنفيذ موازٍ لهذه المهمة. |
| 001 | تجهيز فريق وبيئة عمل محلية معزولة من main، صلاحية GitHub للمدير وحده | 30 | لا تعديل مصدر؛ تقرير فقط. بعد 000. يعاد لكل فريق حسب الحاجة؛ لا اختبار أو بناء. |
| 002A | تدقيق دمج مسارات HR الأساسية والعقود والصلاحيات | 45 | قراءة محلية؛ تقرير Issue خاص؛ لا تعديل مصدر |
| 002B | تدقيق دمج الحضور والرواتب والإجازات | 50 | قراءة محلية؛ تقرير Issue خاص؛ لا تعديل مصدر |
| 002C | تدقيق دمج التوظيف F08–F12 والتدريب والمصاريف | 50 | قراءة محلية؛ تقرير Issue خاص؛ لا تعديل مصدر |
| 003A | F28/F29: تدقيق ربط اعتماد الإجازة مع ledger والأثر المالي | 35 | قراءة employee_leaves.dart وemployee_leave_balance_engine.dart وطلباتهما وترحيلاتهما؛ تقرير فقط؛ بعد 002B |
| 003B | F12: تدقيق حالات عرض التوظيف والتعيين وقبول/رفض المرشح | 35 | قراءة recruitment_offer_workflow.dart وrecruitment_offers.dart وواجهاتهما؛ تقرير فقط؛ بعد 002C |
| 004A | F13: تدقيق مسودة الإحالة وتحديد عقد API وschema والصلاحيات | 25 | قراءة docs/consolidation/archive/F13/recruitment_referral_client.dart.txt؛ التقرير يحدد الملفات الجديدة؛ بعد 002C |
| 004B | F13: schema وحماية الإحالة | 45 | ملف migration جديد برقم يخصصه المنسق + ملف اختبار SQL/مصدر جديد مسمى قبل البدء؛ بعد قبول 004A |
| 004C | F13: data وrequest وصلاحيات | 45–60 | backend/lib/src/data/recruitment_referrals.dart؛ backend/lib/src/infrastructure/recruitment_referral_request.dart؛ ملف اختبار جديد محدد؛ بعد 004B؛ api.dart مؤجل |
| 004D | F13: عميل وواجهة واختبارات | 45–60 | desktop/lib/data/recruitment_referral_client.dart؛ desktop/lib/presentation/recruitment_referrals_page.dart؛ ملف اختبار جديد محدد؛ بعد تجميد عقد 004A؛ ربط navigation/الترجمات المشتركة مؤجل |
| 004E | F13: توصيل API والتنقل واللغات | 30–50 | api.dart والملفات المركزية الضرورية فقط بعد الحجز الدقيق؛ بعد 004C و004D؛ قبول الوظيفة مؤجل للاختبارات |
| 005A | F22: جرد موصلات البصمة وتحديد عقد استيراد وسحب آمن | 35 | قراءة attendance.dart وdevice_network.dart وattendance_request.dart ووثائق الأجهزة؛ تقرير فقط |
| 005B | F48: جرد Report Center ومتطلبات التقارير حسب الصلاحية | 30 | قراءة reports_catalog.dart وreports_catalog_request.dart وreport_center_page.dart؛ تقرير فقط |
| 005C | T05/T07: جرد تثبيت HTTPS والترقية وفجوات النسخ | 35 | قراءة deploy/installer/host.iss وdeploy/host/Install-Host.ps1 وBackup-Host.ps1 وRestore-Host.ps1؛ تقرير فقط |
| 005D | T02: جرد ربط Offline outbox والمزامنة | 35 | قراءة offline_outbox.dart وproviders.dart وhost_client.dart وidempotent_operations.dart؛ تقرير فقط |

يمكن تشغيل 002A/B/C بالتوازي، ثم مهام 003/004A/005 المستقلة حسب السعة والاعتماديات. 004B–E أمثلة تفصيلية مشروطة بمخرجات العقد، وليست إذناً بتعديل مسار غير محجوز. أي مهمة تنفيذية لاحقة يجب أن تملك قائمة ملفات دقيقة، اختبارات مصدرية مخصصة، معايير قبول قابلة للمراجعة، وميزانية ضمن الساعة؛ إذا لم يمكن تحديد ذلك يُكلف جرد قصير أولاً. ملفات مشتركة تُسلسل في مهمة تكامل، لا توزع على الفرق. لا تنقل Issues القديمة آلياً؛ تُربط بالمهام الجديدة بعد إثبات الحاجة أو تُحفظ كمرجع تاريخي.

## أول أربع مهام معتمدة للتكليف من المالك (بعد تثبيت السياسة)
الفرق الأربعة مستقلة؛ لا تعديل للكود في هذه الدفعة. كتابة GitHub بيد المدير وحده. كل فرع يبدأ من main المعتمد عند التكليف؛ كل مدير يكتب ملف التقرير الخاص به فقط. لا تعديل لسجل مشترك ولا لوحة ولا تعليق دوري.
| المهمة | الفرع | المدير | المدة شامل التجهيز | ملف الكتابة الوحيد |
|---|---|---|---:|---|
| T001 | task/T001-recruitment | M1 + W1–W3 | 35 دقيقة | docs/task-reports/T001.md |
| T002 | task/T002-leave-balance | M2 + W1–W3 | 40 دقيقة | docs/task-reports/T002.md |
| T003 | task/T003-payroll | M3 + W1–W3 | 50 دقيقة | docs/task-reports/T003.md |
| T004 | task/T004-training | M4 + W1–W3 | 40 دقيقة | docs/task-reports/T004.md |
لكل مهمة 5 دقائق إضافية للتقرير فقط.
- T001: W1 schema وعقد الإحالات F13؛ W2 مسودة referral client المؤرشفة؛ W3 الصلاحيات ومصادر الاختبارات. القبول: عقد DB/API/UI، فجوات محددة وأسماء ملفات مقترحة دون تنفيذ.
- T002: W1 employee_leave_balance_engine.dart؛ W2 employee_leaves.dart وواجهات الإجازات؛ W3 ربط الاعتماد والرصيد ومنع الازدواج. القبول: أدلة مصدرية على الموجود والفجوات والملفات المطلوبة.
- T003: W1 payroll_runs.dart؛ W2 payroll_calculator.dart وواجهات الرواتب؛ W3 NSSF والضريبة وFX والتقريب. القبول: فجوات مصدرية وقرارات قانونية مطلوبة دون اختراع نسب.
- T004: W1 training_sessions.dart وtraining_registrations.dart وtraining_results.dart؛ W2 واجهات التدريب والربط؛ W3 الصلاحيات وحالات الجلسة ومصادر الاختبارات. القبول: نواقص موثقة وملفات إصلاح مقترحة.
كل تقرير يحدد SHA ومسارات الأدلة، الموجود فعلاً، النواقص وأولوياتها، مهام الإصلاح المقسمة، الوقت، والاختبارات NOT RUN. نشر التقرير مرة واحدة عند التسليم؛ لا تعديل لاحق إلا بتكليف المالك. المدير لا يدمج قبل موافقة المالك. قائمة المهام التحضيرية السابقة أدناه/أعلاه مرجع backlog وليست تكليفاً موازياً لهذه المهام.

## الدفعة الثالثة — T009–T012 (جاهزة للتكليف)
تقارير T001–T008 مدمجة بالمراجعة المصدرية؛ T008 صحح المنسق اختباراً مصدرياً واستجابة حفظ الرابط. لا قبول وظيفي؛ NOT RUN. جميع المهام التالية تبدأ من main الحالي بعد تثبيت هذه الوثيقة، وليس من أي فرع قديم.
- **T009 / M1 / task/T009-referral-state / 20 دقيقة**: محرك حالات F13 معزول عن DB/API، وفق docs/OWNER_DECISIONS_V2.md؛ رفض انتقال غير مشروع/مراجعة ذاتية/طلب غير مفتوح، وغياب أهلية المحيل؛ لا هوية أو PII أو تفعيل. W1 الكود؛ W2 اختبارات؛ W3 مراجعة العقد والأمان. حجز: backend/lib/src/application/recruitment_referral_state.dart؛ backend/test/recruitment_referral_state_test.dart؛ docs/task-reports/T009.md.
- **T010 / M2 / task/T010-leave-consumption / 30 دقيقة**: محرك خالص لحساب كمية الاستهلاك من حقائق يومية موثقة ومدخلات صريحة للسياسة والوحدة؛ لا حساب عشوائي للعطل أو نصف اليوم؛ لا تغيير في اعتماد الإجازة ولا ledger. استعمل دقائق صحيحة/حساب دقيق حتى 6 منازل، رفض بيانات ناقصة وتكرار الأيام/الوحدات المتعارضة؛ لا فرض قاعدة قانونية. W1 الكود؛ W2 الاختبارات؛ W3 مراجعة الربط المستقبلي مع جدول العمل ومحرك الأرصدة. حجز: backend/lib/src/application/leave_consumption_calculator.dart؛ backend/test/leave_consumption_calculator_test.dart؛ docs/task-reports/T010.md.
- **T011 / M3 / task/T011-payroll-overflow / 25 دقيقة**: منع overflow في payrollSalaryAmountMinor (biweekly) وcalculateApprovedLeaveDeduction قبل BigInt.toInt؛ المحافظة على القيم والمعادلات والتقريب العادي وعدم تحويل الخطأ إلى صفر؛ استخدام آلية الخطأ الملائمة للعقد الحالي، مراجعة المستدعين دون تعديلهم؛ عند عدم وجود عقد آمن ارفع العائق. W1 الكود؛ W2 اختبارات حدود max signed 64-bit؛ W3 مراجعة المستدعين والمخاطر. حجز: backend/lib/src/application/payroll_calculator.dart؛ backend/test/payroll_money_overflow_test.dart؛ docs/task-reports/T011.md.
- **T012 / M4 / task/T012-training-linkable-results / 35 دقيقة**: endpoint GET محدود تحت /v1/companies/{company}/employees/{employee}/training/linkable-results لقائمة النتائج المعتمدة غير المرتبطة للموظف نفسه فقط، تحقق من صلاحية إدارة الموظف والحساسة وRLS التدريب والشركة والفرع، استجابة أدنى (id/session id وتواريخ/اسم دورة متاح للصلاحية فقط) بدون تفاصيل مشفرة أو PII، حد واضح للصفوف؛ لا تعديل بيانات ولا تغيير api.dart. W1 data؛ W2 request؛ W3 اختبارات مصدرية ومراجعة. حجز: backend/lib/src/data/employee_training.dart؛ backend/lib/src/infrastructure/employee_training_request.dart؛ backend/test/employee_training_linkable_results_source_test.dart؛ docs/task-reports/T012.md.
كل مهمة تقرير واحد +5 دقائق فقط، لا تشغيل اختبارات أو بناء أو دمج قبل موافقة. لا ملفات مشتركة في هذه الدفعة. التمديد مرة واحدة بقرار المنسق/المالك، بحد أقصى ساعة إضافية، وإلا تقسيم المتبقي وتسليم لمدير جديد. المدة تشمل التجهيز والمراجعة.
