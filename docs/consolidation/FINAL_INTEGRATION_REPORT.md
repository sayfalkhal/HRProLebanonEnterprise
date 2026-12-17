# التقرير النهائي للتكامل — T056 وT076

تاريخ التحقق: 2026-12-17. مصدر التفويض: قرار المالك #867. الحالة المصدرية: **T056 CODE COMPLETE / MERGED** و**T076 CODE COMPLETE / MERGED**. القبول الوظيفي النهائي مؤجل إلى بوابة الاختبارات.

## العقود التقنية المعتمدة

**T056:** نوع رصيد مستقل بالدقائق الصحيحة؛ كل دقيقة إضافي تعويضي معتمدة تمنح دقيقة رصيد واحدة. لا تحويل لأيام أو ساعات، ولا معامل نقدي، ولا خلط بالإجازة السنوية. لا يجتمع النقد والرصيد للقرار نفسه. تنتهي الصلاحية وفق سياسة شركة صريحة فقط. المنح والاستهلاك والعكس ذري، بمفتاح ثابت للشركة والقرار، ورفض الحمولة المختلفة؛ كل حركة append-only. الإلغاء يعكس المتبقي ويرفض إذا استُهلك أي جزء.

**T076:** إدراج القسط أو تحول مسير الرواتب إلى paid لا يثبت التحصيل. يلزم ربط إثبات محدد بالقسط والموظف والشركة/الفرع والبند المجمد ودفعة الرواتب والعملة والمبلغ ومرجع الإثبات. الاعتماد مستقل عن التسجيل؛ لا اعتماد ذاتي. يخفض الرصيد بعد مطابقة الدليل واعتماده ذرياً. لا تخصيص نسبي تلقائي لدفعة جزئية. العكس مدقق append-only ويحفظ الدليل والاعتماد والتاريخ.

## حالة المهام والدمج

| المهمة | PR | Migration | رأس فرع المهمة | Merge Commit | الحالة |
|---|---:|---:|---|---|---|
| T050 | #794 | 171 | `c776c5685d805ffccc2a5ce69927885135bfd67a` | `3161f900cc1c4fa1951c1c565a7e228ee500628f` | MERGED |
| T051 | #865 | 161 | `1549ddbb461155cf4a412200d901345b22901f25` | `27463121c0434f96c303bd6d023f71a26c54ed49` | MERGED |
| T052 | #866 | 178/179 | `07a23c302353dc1cc121243653b73bcb6e140f4b` | `f25d725514398795710a747a800a040e67dd830e` | MERGED |
| T064 | #864 | 164 | `052f3114bf6f3a8ad26c5e1b6d702a8c6beb7133` | `e7ae5bed5d285053a457829960dd7c907b81e63b` | MERGED |
| T056 | #799 | 180 | `ea312c1622f9e781c8fbfb899b48927aecbb452e` | `bf972be38495654003b43b8058b81fbbdb51aed0` | CODE COMPLETE / MERGED |
| T076 | #868 | 181 | `5f0a26fd2637bd3a89ff6d2987a8d0cdf9d896dd` | `802f8c90088ae5f393b7a94cb3f5fc8c755b0c2a` | MERGED; dialog caller/permission wiring pending in this checkout |

تقرير الدمج المنشور عبر PR #869: رأس التوثيق `2debfeb95b8f074cc9fc634bbf9be6b5668c3f62` وMerge Commit `87ae4628a719b2206d008c9ba8cc9a96e3ee46bd`.

تم تحديث كل فرع على main الساري قبل الدمج، مع الحفاظ على سلسلة commits التاريخية وعدم استبدال شيفرة T050/T051/T052/T054/T064 بنسخ قديمة. main عند بدء الدمج كان `f25d725514398795710a747a800a040e67dd830e`، وبعد دمجي T056 وT076 هو `802f8c90088ae5f393b7a94cb3f5fc8c755b0c2a`. الدمجان من نوع Merge Commit. بعد كل دمج تحققت مقارنة Git من أن رأس المهمة ضمن تاريخ main ولا توجد commits أمام main.

## ملفات T056 المعدلة والمضافة

- `backend/lib/src/application/leave_balance_configuration.dart`
- `backend/lib/src/application/leave_consumption_calculator.dart`
- `backend/lib/src/data/attendance.dart`
- `backend/lib/src/data/employee_leave_balance_engine.dart`
- `backend/lib/src/data/employee_leaves.dart`
- `backend/lib/src/infrastructure/attendance_request.dart`
- `backend/lib/src/infrastructure/employee_leave_balance_request.dart`
- `backend/lib/src/infrastructure/employee_leave_request.dart`
- `backend/test/compensatory_leave_integration_source_test.dart`
- `backend/test/compensatory_leave_minute_ledger_source_test.dart`
- `backend/test/compensatory_leave_minutes_policy_test.dart`
- `backend/test/compensatory_leave_workflow_source_test.dart`
- `db/migrations/180_compensatory_leave_minute_ledger.sql`
- `deploy/host/grant-runtime-role.sql`
- `desktop/lib/presentation/employee_leave_balance_view.dart`
- `desktop/lib/presentation/employee_leaves.dart`
- `desktop/test/compensatory_leave_ui_source_test.dart`
- `docs/task-reports/T056.md`
- `docs/consolidation/FINAL_INTEGRATION_REPORT.md`

الاعتماديات: migrations 112/113/160/161 و178/179 ومحرك الإجازات؛ حافظ التنفيذ على T050/T051/T052/T054/T064. migration 180 تضيف سياسة انتهاء، دفتر دقائق، إلغاء قرار، قيود تفرد/حمولة، فهارس وRLS. منح runtime للقراءة/الإدراج فقط مع منع تعديل/حذف السجلات.

## ملفات T076 المعدلة والمضافة

- `backend/lib/src/data/employee_loans.dart`
- `backend/lib/src/data/payroll_runs.dart`
- `backend/lib/src/infrastructure/employee_loan_request.dart`
- `backend/test/payroll_loan_collection_integrity_source_test.dart`
- `backend/test/payroll_loan_collection_migration_source_test.dart`
- `db/migrations/181_payroll_loan_collection_evidence.sql`
- `deploy/host/grant-runtime-role.sql`
- `desktop/lib/data/host_client.dart`
- `desktop/lib/presentation/employee_loans.dart`
- `desktop/test/payroll_loan_collection_ui_source_test.dart`
- `docs/task-reports/T076.md`
- `docs/consolidation/FINAL_INTEGRATION_REPORT.md`

الاعتماديات: محرك الرواتب الحالي ولقطات T064 والسياسات الحالية للضريبة والضمان والعملات، وجداول `payroll_run_line` و`payroll_run_payment` وسجل القرض. migration 181 تضيف هوية ثابتة للقسط، ربط الفرع المجمد، أدلة التحصيل وموافقاته وتسويته النشطة وعكسه، RLS وفهارس فريدة. البنود القديمة بلا هوية قسط لا تثبت تسوية. Grants تسمح بإدراج تاريخ الدليل والاعتماد والعكس وقراءة السجلات، مع حذف إسقاط التسوية فقط بعد سجل عكس صالح.

## المراجعة والقرارات والمخاطر

- migration 179 كان الأعلى في main قبل العمل؛ migration 180 حجزت لـT056 و181 لـT076. لم تُعدّل أي migration منشورة، ولم تُطبّق الهجرات.
- لم يفترض التنفيذ مدة قانونية لانتهاء الإجازة أو قواعد مالية جديدة. سياسة الانتهاء صريحة لكل شركة. لا توجد وظيفة خلفية دورية لكتابة حدث expiry؛ الرصيد المتجاوز `expires_on` يُستبعد من الرصيد والاستهلاك. ينبغي التحقق من دورة الانتهاء التشغيلية عند الاختبارات.
- T076 لا يوزع دفعاً جزئياً على أقساط. دليل الدفع يحمل مرجعاً محفوظاً ببصمة SHA-256. السجل المحاسبي لا يتغير عند مجرد إدراج القسط أو تسديد المسير.
- واجهة T076 تفصل علم التسجيل عن علم الاعتماد، والخادم يفرض الصلاحية دائماً. لا يوجد في ملفات desktop الحالية موضع إنشاء لهذا dialog؛ الصلاحيات تمرر إلى الواجهة كخصائص من الجهة المستدعية. لذلك لا أدعي اكتمال تدفق واجهة المستخدم في هذا checkout حتى يضاف/يوثق caller يمرر الصلاحيات المستقلة.
- مراجعة المصدر لا تثبت سلامة runtime أو قبولاً وظيفياً. كل اختبارات المهام مكتوبة كمصدر/وحدة لكنها لم تُشغّل.

## إدارة التنفيذ والأدوات

استُخدم عامل `gpt-6-luna` مع High reasoning وكان متاحاً فعلياً. هوية نموذج المنسق GPT-6.2 وtelemetry runtime لم تكونا قابلتين للتحقق؛ لا ندعي استخدامهما. نافذة التنفيذ لكل مهمة حُددت بحد أقصى 60 دقيقة، إضافة إلى 5 دقائق للتقرير؛ لم تتوفر telemetry موثوقة لتقسيم زمن كل عامل بالدقيقة. لم تُعطّل حماية أو CI؛ لم يظهر مجلد workflows في main. صلاحية GitHub للقراءة والكتابة والدمج تحققت عبر الموصل. لم تُمس تعديلات Staffing Plan المحلية.

## الفروع

فُحصت مراجع الفروع بعد الدمج. رؤوس T056 وT076 مدموجة بالكامل ولا commits غير مدموجة؛ لكن refs ما زالت موجودة بالإضافة إلى main. حاولت واجهة المتصفح الوصول إلى GitHub لحذف فرع T056 بعد التحقق، لكن الشبكة في بيئة Cloud منعت الاتصال (`net::ERR_TUNNEL_CONNECTION_FAILED`). موصل GitHub المتاح لا يقدم عملية حذف فرع. لم أغير إعدادات الشبكة ولم أستخدم force push. لذلك شرط حذف الفروع غير مكتمل عملياً: المتبقي `main` و`task/T056-compensatory-leave-integration` و`task/T076-payroll-integration`، والرأسان الأخيران مدموجان ولا يحملان عملاً غير مدموج.

## الاختبارات والقبول

- **الاختبارات: NOT RUN — OWNER APPROVAL REQUIRED.**
- Build / Analyze / Format / migrations / قواعد البيانات: **NOT RUN**.
- القبول الوظيفي النهائي: **PENDING TEST GATE**.

## خطة الاختبارات الشاملة للمرحلة التالية

بعد إذن المالك فقط، شغّل على قاعدة اختبار معزولة وبيانات مصطنعة:

1. **T056:** منح مطابق 1:1، رفض cash/rejected، idempotency وإعادة حمولة مختلفة، الاستهلاك الجزئي والكامل، منع السالب، انتهاء سياسة صريحة، الإلغاء قبل الاستهلاك ورفضه بعد أي استهلاك، عكس استهلاك، التزامن، rollback، صلاحيات/RLS، عزل الشركة والفرع والموظف.
2. **T076:** رفض التسوية بلا إثبات أو بالمسير paid وحده، تسجيل ثم اعتماد صحيح مستقل، منع الاعتماد الذاتي، اختلاف الموظف/الشركة/الفرع/القرض/القسط/الدفعة/العملة/المبلغ/البند، منع التكرار، رفض التخصيص الجزئي، العكس والتصحيح، التزامن وidempotency وrollback، صلاحيات وعزل شركة/فرع، حفظ تاريخ القرض والرواتب.
3. اختبر migration 180 و181 على قاعدة جديدة وترقية اصطناعية، منح runtime وRLS، مطابقة الأرصدة قبل/بعد المعاملة، وواجهة الصلاحيات بعد ربطها بنقطة الدخول. لا تطبق أي migration على قاعدة حقيقية.

## مسار نشر هذا التقرير

نُشر تحديث التقرير إلى main عبر Pull Request مستقل بعد اكتمال دمجي المهمتين لتوثيق SHA الدمج النهائي وحالة الفروع. هذا النشر لا يُعد بديلاً عن بوابة الاختبارات.
