import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:hrpro_backend/src/data/store.dart';
import 'package:hrpro_backend/src/infrastructure/api.dart';
import 'package:hrpro_backend/src/security/field_cipher.dart';
import 'package:hrpro_backend/src/security/passwords.dart';
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';
import 'package:hrpro_backend/src/data/training_sessions.dart';
import 'package:hrpro_backend/src/data/training_session_instructors.dart';
import 'package:hrpro_backend/src/application/idempotent_operations.dart';

/// Source-only regression coverage for migration 117's training boundaries.
///
/// These cases use synthetic rows and the runtime role directly so RLS,
/// database guards, and the frozen session data API contract are covered.
/// They remain NOT RUN until the owner authorizes testing.
void main() {
  final env = Platform.environment;
  final enabled = env['HRPRO_RUN_DB_TESTS'] == '1';
  group(
    'training catalog/session database source contract (NOT RUN)',
    skip: enabled ? false : 'Use the owner-authorized isolated DB test setup.',
    () {
      late Pool<void> owner;
      late Pool<void> runtime;
      late HttpServer sessionServer;
      late HttpClient sessionClient;
      late String managerToken;
      late String branchToken;
      late String outsiderToken;
      late String attendanceToken;
      late String dualToken;
      late String reviewToken;
      late String enrollToken;
      late String trainingToken;
      late String sensitiveToken;
      late String company;
      late String companyB;
      late String branchA;
      late String branchB;
      late String employeeA;
      late String employeeB;
      late String employeeC;
      late String provider;
      late String course;
      late String sessionA;
      late String sessionB;
      late String sessionC;
      late String sessionD;
      late String registrationA;
      late String registrationB;
      late String registrationC;
      late String registrationD;
      late String registrationE;
      late String resultA;
      late String resultB;
      late String resultC;
      late String legacyTraining;
      late String manager;
      late String attendanceActor;
      late String dualActor;
      late String enrollActor;
      late String reviewActor;
      late String readerActor;
      late String sensitiveOnlyActor;
      late String trainingOnlyActor;
      late String enrollOnlyActor;
      late String branchActor;
      late String outsider;
      late String branchRole;
      final suffix = DateTime.now().microsecondsSinceEpoch.toRadixString(16);
      final createdUsers = <String>[];
      final sessionOperationIds = <String>[];

      String operationId(int sequence) {
        final value = sequence.toRadixString(16).padLeft(12, '0');
        final id = 'f4600000-0000-4000-8000-$value';
        sessionOperationIds.add(id);
        return id;
      }

      Pool<void> open(String login, String password) => Pool.withEndpoints(
        [
          Endpoint(
            host: '127.0.0.1',
            port: int.parse(env['HRPRO_TEST_DB_PORT'] ?? '55472'),
            database: env['HRPRO_TEST_DB_NAME'] ?? 'hrpro_development',
            username: login,
            password: password,
          ),
        ],
        settings: PoolSettings(sslMode: SslMode.disable, maxConnectionCount: 3),
      );

      Future<void> setActor(Session tx, String actor) async {
        await tx.execute(
          Sql.named("SELECT set_config('hr.actor_id',@actor,true)"),
          parameters: {'actor': actor},
        );
      }

      Future<String?> sqlState(Future<void> Function() action) async {
        try {
          await action();
          return null;
        } on ServerException catch (error) {
          return error.code;
        }
      }

      Future<dynamic> asActor(String actor, String sql,
          [Map<String, dynamic> parameters = const {}]) =>
          runtime.runTx((tx) async {
            await setActor(tx, actor);
            return tx.execute(Sql.named(sql), parameters: parameters);
          });

      Future<void> addActor(
        Session tx, {
        required String username,
        required String role,
        required List<String> permissions,
        bool companyRole = true,
      }) async {
        final user = (await tx.execute(
          Sql.named('''
            INSERT INTO hr.app_user(username,password_hash)
            VALUES(@username,'synthetic-training-test-only') RETURNING id::text
          '''),
          parameters: {'username': username},
        )).single.first as String;
        createdUsers.add(user);
        if (!companyRole) return;
        await tx.execute(
          Sql.named('''
            INSERT INTO hr.company_role(company_id,role_code,title)
            VALUES(CAST(@company AS uuid),@role,@title)
            ON CONFLICT(company_id,role_code) DO NOTHING
          '''),
          parameters: {'company': company, 'role': role, 'title': role},
        );
        for (final permission in permissions) {
          await tx.execute(
            Sql.named('''
              INSERT INTO hr.role_permission(company_id,role_code,permission)
              VALUES(CAST(@company AS uuid),@role,@permission)
              ON CONFLICT DO NOTHING
            '''),
            parameters: {
              'company': company,
              'role': role,
              'permission': permission,
            },
          );
        }
        await tx.execute(
          Sql.named('''
            INSERT INTO hr.membership(company_id,user_id)
            VALUES(CAST(@company AS uuid),CAST(@user AS uuid))
          '''),
          parameters: {'company': company, 'user': user},
        );
        await tx.execute(
          Sql.named('''
            INSERT INTO hr.user_company_role(company_id,user_id,role_code)
            VALUES(CAST(@company AS uuid),CAST(@user AS uuid),@role)
          '''),
          parameters: {'company': company, 'user': user, 'role': role},
        );
        if (role == 'train_test_manager_$suffix') manager = user;
        if (role == 'train_test_attendance_$suffix') attendanceActor = user;
        if (role == 'train_test_dual_$suffix') dualActor = user;
        if (role == 'train_test_enroll_$suffix') enrollActor = user;
        if (role == 'train_test_review_$suffix') reviewActor = user;
        if (role == 'train_test_reader_$suffix') readerActor = user;
        if (role == 'train_test_sensitive_only_$suffix') sensitiveOnlyActor = user;
        if (role == 'train_test_training_only_$suffix') trainingOnlyActor = user;
        if (role == 'train_test_enroll_only_$suffix') enrollOnlyActor = user;
      }

      setUpAll(() async {
        owner = open('hr_dev_owner', env['HRPRO_DB_OWNER_PASSWORD']!);
        runtime = open('hr_dev_api', env['HRPRO_DB_PASSWORD']!);
        company = (await owner.execute(
          "SELECT id::text FROM hr.company WHERE code='SYNTH_A'",
        )).single.first as String;
        companyB = (await owner.execute(
          "SELECT id::text FROM hr.company WHERE code='SYNTH_B'",
        )).single.first as String;

        await owner.runTx((tx) async {
          await addActor(tx,
            username: 'train_mgr_$suffix',
            role: 'train_test_manager_$suffix',
            permissions: const [
              'training.manage', 'training.read', 'training.enroll',
              'training.attendance', 'training.review', 'employee.manage',
              'employee.read_sensitive', 'branch.manage', 'company.manage',
            ],
          );
          await addActor(tx,
            username: 'train_att_$suffix',
            role: 'train_test_attendance_$suffix',
            permissions: const [
              'training.attendance', 'employee.manage', 'employee.read_sensitive',
            ],
          );
          await addActor(tx,
            username: 'train_dual_$suffix',
            role: 'train_test_dual_$suffix',
            permissions: const [
              'training.attendance', 'training.review', 'employee.manage',
              'employee.read_sensitive',
            ],
          );
          await addActor(tx,
            username: 'train_enroll_$suffix',
            role: 'train_test_enroll_$suffix',
            permissions: const [
              'training.enroll', 'employee.manage', 'employee.read_sensitive',
            ],
          );
          await addActor(tx,
            username: 'train_review_$suffix',
            role: 'train_test_review_$suffix',
            permissions: const [
              'training.review', 'employee.manage', 'employee.read_sensitive',
            ],
          );
          await addActor(tx,
            username: 'train_read_$suffix',
            role: 'train_test_reader_$suffix',
            permissions: const ['training.read', 'employee.read_sensitive'],
          );
          await addActor(tx,
            username: 'train_sensitive_only_$suffix',
            role: 'train_test_sensitive_only_$suffix',
            permissions: const ['employee.read_sensitive'],
          );
          await addActor(tx,
            username: 'train_training_only_$suffix',
            role: 'train_test_training_only_$suffix',
            permissions: const ['training.read'],
          );
          await addActor(tx,
            username: 'train_enroll_only_$suffix',
            role: 'train_test_enroll_only_$suffix',
            permissions: const ['training.enroll'],
          );

          final outsiderRow = await tx.execute(
            Sql.named('''
              INSERT INTO hr.app_user(username,password_hash)
              VALUES(@username,'synthetic-training-test-only') RETURNING id::text
            '''),
            parameters: {'username': 'train_out_$suffix'},
          );
          outsider = outsiderRow.single.first as String;
          createdUsers.add(outsider);

          branchRole = 'train_branch_$suffix';
          await tx.execute(
            Sql.named('''
              INSERT INTO hr.company_role(company_id,role_code,title)
              VALUES(CAST(@company AS uuid),@role,'Synthetic training branch role')
            '''),
            parameters: {'company': company, 'role': branchRole},
          );
          for (final permission in const [
            'training.attendance', 'employee.manage', 'employee.read_sensitive',
          ]) {
            await tx.execute(
              Sql.named('''
                INSERT INTO hr.role_permission(company_id,role_code,permission)
                VALUES(CAST(@company AS uuid),@role,@permission)
              '''),
              parameters: {
                'company': company,
                'role': branchRole,
                'permission': permission,
              },
            );
          }
          final branchUser = await tx.execute(
            Sql.named('''
              INSERT INTO hr.app_user(username,password_hash)
              VALUES(@username,'synthetic-training-test-only') RETURNING id::text
            '''),
            parameters: {'username': 'train_branch_actor_$suffix'},
          );
          branchActor = branchUser.single.first as String;
          createdUsers.add(branchActor);
          await tx.execute(
            Sql.named('''
              INSERT INTO hr.membership(company_id,user_id)
              VALUES(CAST(@company AS uuid),CAST(@user AS uuid))
            '''),
            parameters: {'company': company, 'user': branchActor},
          );
          await setActor(tx, manager);

          branchA = (await tx.execute(
            Sql.named('''
              INSERT INTO hr.branch(company_id,code,name_ar,name_en,name_fr)
              VALUES(CAST(@company AS uuid),@code,'فرع تدريب أ','Training A','Formation A')
              RETURNING id::text
            '''),
            parameters: {'company': company, 'code': 'TRNA${suffix.substring(0, 8)}'},
          )).single.first as String;
          branchB = (await tx.execute(
            Sql.named('''
              INSERT INTO hr.branch(company_id,code,name_ar,name_en,name_fr)
              VALUES(CAST(@company AS uuid),@code,'فرع تدريب ب','Training B','Formation B')
              RETURNING id::text
            '''),
            parameters: {'company': company, 'code': 'TRNB${suffix.substring(0, 8)}'},
          )).single.first as String;
          await tx.execute(
            Sql.named('''
              INSERT INTO hr.user_branch_role(company_id,branch_id,user_id,role_code,created_by)
              VALUES(CAST(@company AS uuid),CAST(@branch AS uuid),CAST(@user AS uuid),
                @role,CAST(@creator AS uuid))
            '''),
            parameters: {
              'company': company, 'branch': branchA, 'user': branchActor,
              'role': branchRole, 'creator': manager,
            },
          );

          employeeA = (await tx.execute(
            Sql.named('''
              INSERT INTO hr.employee(id,company_id,employee_no,hire_date,branch_id)
              VALUES(gen_random_uuid(),CAST(@company AS uuid),@number,'2026-01-01',
                CAST(@branch AS uuid)) RETURNING id::text
            '''),
            parameters: {
              'company': company, 'number': 'TRAIN_A_${suffix.substring(0, 10)}',
              'branch': branchA,
            },
          )).single.first as String;
          employeeB = (await tx.execute(
            Sql.named('''
              INSERT INTO hr.employee(id,company_id,employee_no,hire_date,branch_id)
              VALUES(gen_random_uuid(),CAST(@company AS uuid),@number,'2026-01-01',
                CAST(@branch AS uuid)) RETURNING id::text
            '''),
            parameters: {
              'company': company, 'number': 'TRAIN_B_${suffix.substring(0, 10)}',
              'branch': branchB,
            },
          )).single.first as String;
          employeeC = (await tx.execute(
            Sql.named('''
              INSERT INTO hr.employee(id,company_id,employee_no,hire_date,branch_id)
              VALUES(gen_random_uuid(),CAST(@company AS uuid),@number,'2026-01-01',
                CAST(@branch AS uuid)) RETURNING id::text
            '''),
            parameters: {
              'company': company, 'number': 'TRAIN_C_${suffix.substring(0, 10)}',
              'branch': branchA,
            },
          )).single.first as String;

          provider = (await tx.execute(
            Sql.named('''
              INSERT INTO hr.training_provider(company_id,name_ar,name_en,name_fr,status,created_by)
              VALUES(CAST(@company AS uuid),'مزود اصطناعي','Synthetic Provider',
                'Prestataire synthétique','active',CAST(@actor AS uuid)) RETURNING id::text
            '''),
            parameters: {'company': company, 'actor': manager},
          )).single.first as String;
          course = (await tx.execute(
            Sql.named('''
              INSERT INTO hr.training_course(company_id,provider_id,code,name_ar,name_en,
                name_fr,status,created_by,training_type)
              VALUES(CAST(@company AS uuid),CAST(@provider AS uuid),@code,
                'دورة اصطناعية','Synthetic Course','Formation synthétique','active',
                CAST(@actor AS uuid),'internal') RETURNING id::text
            '''),
            parameters: {
              'company': company, 'provider': provider,
              'code': 'TR${suffix.substring(0, 8).toUpperCase()}', 'actor': manager,
            },
          )).single.first as String;
          sessionA = (await tx.execute(
            Sql.named('''
              INSERT INTO hr.training_session(company_id,course_id,branch_id,delivery_mode,
                starts_at,ends_at,status,created_by)
              VALUES(CAST(@company AS uuid),CAST(@course AS uuid),CAST(@branch AS uuid),
                'in_person','2027-01-10T09:00:00Z','2027-01-10T10:00:00Z',
                'scheduled',CAST(@actor AS uuid)) RETURNING id::text
            '''),
            parameters: {
              'company': company, 'course': course, 'branch': branchA, 'actor': manager,
            },
          )).single.first as String;
          sessionB = (await tx.execute(
            Sql.named('''
              INSERT INTO hr.training_session(company_id,course_id,branch_id,delivery_mode,
                starts_at,ends_at,status,created_by)
              VALUES(CAST(@company AS uuid),CAST(@course AS uuid),CAST(@branch AS uuid),
                'remote','2027-01-11T09:00:00Z','2027-01-11T10:00:00Z',
                'scheduled',CAST(@actor AS uuid)) RETURNING id::text
            '''),
            parameters: {
              'company': company, 'course': course, 'branch': branchB, 'actor': manager,
            },
          )).single.first as String;
          sessionC = (await tx.execute(
            Sql.named('''
              INSERT INTO hr.training_session(company_id,course_id,branch_id,delivery_mode,
                starts_at,ends_at,status,created_by)
              VALUES(CAST(@company AS uuid),CAST(@course AS uuid),CAST(@branch AS uuid),
                'hybrid','2027-01-12T09:00:00Z','2027-01-12T10:00:00Z',
                'scheduled',CAST(@actor AS uuid)) RETURNING id::text
            '''),
            parameters: {
              'company': company, 'course': course, 'branch': branchA, 'actor': manager,
            },
          )).single.first as String;
          sessionD = (await tx.execute(
            Sql.named('''
              INSERT INTO hr.training_session(company_id,course_id,branch_id,delivery_mode,
                starts_at,ends_at,status,created_by)
              VALUES(CAST(@company AS uuid),CAST(@course AS uuid),CAST(@branch AS uuid),
                'remote','2027-01-13T09:00:00Z','2027-01-13T10:00:00Z',
                'scheduled',CAST(@actor AS uuid)) RETURNING id::text
            '''),
            parameters: {
              'company': company, 'course': course, 'branch': branchB, 'actor': manager,
            },
          )).single.first as String;
          registrationA = (await tx.execute(
            Sql.named('''
              INSERT INTO hr.training_registration(company_id,session_id,employee_id,
                branch_id_at_registration,status,created_by)
              VALUES(CAST(@company AS uuid),CAST(@session AS uuid),CAST(@employee AS uuid),
                CAST(@branch AS uuid),'registered',CAST(@actor AS uuid)) RETURNING id::text
            '''),
            parameters: {
              'company': company, 'session': sessionA, 'employee': employeeA,
              'branch': branchA, 'actor': manager,
            },
          )).single.first as String;
          registrationB = (await tx.execute(
            Sql.named('''
              INSERT INTO hr.training_registration(company_id,session_id,employee_id,
                branch_id_at_registration,status,created_by)
              VALUES(CAST(@company AS uuid),CAST(@session AS uuid),CAST(@employee AS uuid),
                CAST(@branch AS uuid),'registered',CAST(@actor AS uuid)) RETURNING id::text
            '''),
            parameters: {
              'company': company, 'session': sessionB, 'employee': employeeB,
              'branch': branchB, 'actor': manager,
            },
          )).single.first as String;
          registrationC = (await tx.execute(
            Sql.named('''
              INSERT INTO hr.training_registration(company_id,session_id,employee_id,
                branch_id_at_registration,status,created_by)
              VALUES(CAST(@company AS uuid),CAST(@session AS uuid),CAST(@employee AS uuid),
                CAST(@branch AS uuid),'invited',CAST(@actor AS uuid)) RETURNING id::text
            '''),
            parameters: {
              'company': company, 'session': sessionC, 'employee': employeeA,
              'branch': branchA, 'actor': manager,
            },
          )).single.first as String;
          registrationD = (await tx.execute(
            Sql.named('''
              INSERT INTO hr.training_registration(company_id,session_id,employee_id,
                branch_id_at_registration,status,created_by)
              VALUES(CAST(@company AS uuid),CAST(@session AS uuid),CAST(@employee AS uuid),
                CAST(@branch AS uuid),'invited',CAST(@actor AS uuid)) RETURNING id::text
            '''),
            parameters: {
              'company': company, 'session': sessionD, 'employee': employeeB,
              'branch': branchB, 'actor': manager,
            },
          )).single.first as String;
          registrationE = (await tx.execute(
            Sql.named('''
              INSERT INTO hr.training_registration(company_id,session_id,employee_id,
                branch_id_at_registration,status,created_by)
              VALUES(CAST(@company AS uuid),CAST(@session AS uuid),CAST(@employee AS uuid),
                CAST(@branch AS uuid),'registered',CAST(@actor AS uuid)) RETURNING id::text
            '''),
            parameters: {
              'company': company, 'session': sessionA, 'employee': employeeC,
              'branch': branchA, 'actor': manager,
            },
          )).single.first as String;
          await tx.execute(
            Sql.named('''
              INSERT INTO hr.training_event(company_id,provider_id,instructor_id,
                course_id,session_id,registration_id,result_id,actor_id,event_type,
                resource_version)
              VALUES
                (CAST(@company AS uuid),CAST(@provider AS uuid),NULL,NULL,NULL,NULL,NULL,
                  CAST(@actor AS uuid),'provider_created',1),
                (CAST(@company AS uuid),NULL,NULL,CAST(@course AS uuid),NULL,NULL,NULL,
                  CAST(@actor AS uuid),'course_created',1),
                (CAST(@company AS uuid),NULL,NULL,NULL,CAST(@session_a AS uuid),NULL,NULL,
                  CAST(@actor AS uuid),'session_created',1),
                (CAST(@company AS uuid),NULL,NULL,NULL,CAST(@session_b AS uuid),NULL,NULL,
                  CAST(@actor AS uuid),'session_created',1),
                (CAST(@company AS uuid),NULL,NULL,NULL,CAST(@session_c AS uuid),NULL,NULL,
                  CAST(@actor AS uuid),'session_created',1),
                (CAST(@company AS uuid),NULL,NULL,NULL,CAST(@session_d AS uuid),NULL,NULL,
                  CAST(@actor AS uuid),'session_created',1),
                (CAST(@company AS uuid),NULL,NULL,NULL,NULL,CAST(@registration_a AS uuid),NULL,
                  CAST(@actor AS uuid),'registration_created',1),
                (CAST(@company AS uuid),NULL,NULL,NULL,NULL,CAST(@registration_b AS uuid),NULL,
                  CAST(@actor AS uuid),'registration_created',1),
                (CAST(@company AS uuid),NULL,NULL,NULL,NULL,CAST(@registration_c AS uuid),NULL,
                  CAST(@actor AS uuid),'registration_invited',1),
                (CAST(@company AS uuid),NULL,NULL,NULL,NULL,CAST(@registration_d AS uuid),NULL,
                  CAST(@actor AS uuid),'registration_invited',1),
                (CAST(@company AS uuid),NULL,NULL,NULL,NULL,CAST(@registration_e AS uuid),NULL,
                  CAST(@actor AS uuid),'registration_created',1)
            '''),
            parameters: {
              'company': company,
              'provider': provider,
              'course': course,
              'session_a': sessionA,
              'session_b': sessionB,
              'session_c': sessionC,
              'session_d': sessionD,
              'registration_a': registrationA,
              'registration_b': registrationB,
              'registration_c': registrationC,
              'registration_d': registrationD,
              'registration_e': registrationE,
              'actor': manager,
            },
          );
          await setActor(tx, manager);
          resultA = (await tx.execute(
            Sql.named('''
              INSERT INTO hr.training_result(company_id,session_id,employee_id,
                registration_id,attendance_status,completion_status,follow_up_status,
                review_status,created_by)
              VALUES(CAST(@company AS uuid),CAST(@session AS uuid),CAST(@employee AS uuid),
                CAST(@registration AS uuid),'not_recorded','pending','not_required','pending',
                CAST(@actor AS uuid)) RETURNING id::text
            '''),
            parameters: {
              'company': company, 'session': sessionA, 'employee': employeeA,
              'registration': registrationA, 'actor': manager,
            },
          )).single.first as String;
          resultB = (await tx.execute(
            Sql.named('''
              INSERT INTO hr.training_result(company_id,session_id,employee_id,
                registration_id,attendance_status,completion_status,follow_up_status,
                review_status,created_by)
              VALUES(CAST(@company AS uuid),CAST(@session AS uuid),CAST(@employee AS uuid),
                CAST(@registration AS uuid),'not_recorded','pending','not_required','pending',
                CAST(@actor AS uuid)) RETURNING id::text
            '''),
            parameters: {
              'company': company, 'session': sessionB, 'employee': employeeB,
              'registration': registrationB, 'actor': manager,
            },
          )).single.first as String;
          await tx.execute(
            Sql.named('''
              INSERT INTO hr.training_event(company_id,result_id,actor_id,event_type,
                resource_version)
              VALUES
                (CAST(@company AS uuid),CAST(@result_a AS uuid),CAST(@actor AS uuid),
                  'result_created',1),
                (CAST(@company AS uuid),CAST(@result_b AS uuid),CAST(@actor AS uuid),
                  'result_created',1)
            '''),
            parameters: {
              'company': company, 'result_a': resultA, 'result_b': resultB,
              'actor': manager,
            },
          );

          legacyTraining = (await tx.execute(
            Sql.named('''
              INSERT INTO hr.employee_training_record(id,company_id,employee_id,
                training_type,status,starts_on,ends_on,duration_hours,payload_ciphertext,
                created_by)
              VALUES(gen_random_uuid(),CAST(@company AS uuid),CAST(@employee AS uuid),
                'external','completed','2025-04-01','2025-04-01',1,
                decode(repeat('ab',32),'hex'),CAST(@actor AS uuid)) RETURNING id::text
            '''),
            parameters: {'company': company, 'employee': employeeA, 'actor': manager},
          )).single.first as String;
          await tx.execute(
            Sql.named('''
              INSERT INTO hr.employee_training_history(company_id,employee_id,training_id,
                user_id,action,version,payload_ciphertext)
              VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),CAST(@training AS uuid),
                CAST(@actor AS uuid),'recorded',1,decode(repeat('cd',32),'hex'))
            '''),
            parameters: {
              'company': company, 'employee': employeeA,
              'training': legacyTraining, 'actor': manager,
            },
          );
        });

        final store = Store(runtime);
        managerToken = await store.createSession(manager);
        branchToken = await store.createSession(branchActor);
        outsiderToken = await store.createSession(outsider);
        attendanceToken = await store.createSession(attendanceActor);
        dualToken = await store.createSession(dualActor);
        reviewToken = await store.createSession(reviewActor);
        enrollToken = await store.createSession(enrollActor);
        trainingToken = await store.createSession(trainingOnlyActor);
        sensitiveToken = await store.createSession(sensitiveOnlyActor);
        final passwords = Passwords();
        final api = Api(
          store,
          passwords,
          await passwords.hash('synthetic training test fallback'),
          FieldCipher(List<int>.filled(32, 17)),
        );
        sessionServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        sessionServer.listen(api.handle);
        sessionClient = HttpClient();
      });

      Future<({int status, dynamic body})> callSessionApi(
        String method,
        String path, {
        required String token,
        Object? body,
        Map<String, String> headers = const {},
      }) async {
        final uri = Uri.parse(
          'http://127.0.0.1:${sessionServer.port}$path',
        );
        final request = await sessionClient.openUrl(method, uri);
        request.headers.set('authorization', 'Bearer $token');
        headers.forEach(request.headers.set);
        if (body != null) {
          request.headers.contentType = ContentType.json;
          request.write(jsonEncode(body));
        }
        final response = await request.close();
        final text = await response.transform(utf8.decoder).join();
        return (
          status: response.statusCode,
          body: text.isEmpty ? null : jsonDecode(text),
        );
      }

      tearDownAll(() async {
        await owner.runTx((tx) async {
          await tx.execute('SAVEPOINT training_test_cleanup');
          await tx.execute('ALTER TABLE hr.training_event DISABLE TRIGGER training_event_immutable');
          try {
            for (final statement in [
              '''DELETE FROM hr.operation_receipt
                 WHERE company_id=CAST(@company AS uuid)
                   AND user_id=ANY(CAST(@actors AS uuid[]))
                   AND operation_id=ANY(CAST(@operation_ids AS uuid[]))''',
              'DELETE FROM hr.training_event WHERE company_id=CAST(@company AS uuid)',
              'DELETE FROM hr.employee_training_history WHERE company_id=CAST(@company AS uuid) AND employee_id=CAST(@employee AS uuid)',
              'DELETE FROM hr.employee_training_record WHERE company_id=CAST(@company AS uuid) AND employee_id=CAST(@employee AS uuid)',
              'DELETE FROM hr.training_result WHERE company_id=CAST(@company AS uuid)',
              'DELETE FROM hr.training_registration WHERE company_id=CAST(@company AS uuid)',
              'DELETE FROM hr.training_session_instructor WHERE company_id=CAST(@company AS uuid)',
              'DELETE FROM hr.training_session WHERE company_id=CAST(@company AS uuid)',
              'DELETE FROM hr.training_course WHERE company_id=CAST(@company AS uuid)',
              'DELETE FROM hr.training_instructor WHERE company_id=CAST(@company AS uuid)',
              'DELETE FROM hr.training_provider WHERE company_id=CAST(@company AS uuid)',
              'DELETE FROM hr.employee WHERE company_id=CAST(@company AS uuid) AND id IN (CAST(@employee AS uuid),CAST(@employee_b AS uuid),CAST(@employee_c AS uuid))',
              'DELETE FROM hr.user_branch_role WHERE company_id=CAST(@company AS uuid) AND branch_id IN (CAST(@branch_a AS uuid),CAST(@branch_b AS uuid))',
              'DELETE FROM hr.branch WHERE company_id=CAST(@company AS uuid) AND id IN (CAST(@branch_a AS uuid),CAST(@branch_b AS uuid))',
            ]) {
              await tx.execute(Sql.named(statement), parameters: {
                'company': company,
                'employee': employeeA,
                'employee_b': employeeB,
                'employee_c': employeeC,
                'actors': createdUsers,
                'operation_ids': sessionOperationIds,
                'branch_a': branchA,
                'branch_b': branchB,
              });
            }
            for (final actor in createdUsers) {
              await tx.execute(
                Sql.named('''
                  DELETE FROM hr.user_branch_role WHERE company_id=CAST(@company AS uuid)
                    AND user_id=CAST(@actor AS uuid)
                '''),
                parameters: {'company': company, 'actor': actor},
              );
              await tx.execute(
                Sql.named('''
                  DELETE FROM hr.user_company_role WHERE company_id=CAST(@company AS uuid)
                    AND user_id=CAST(@actor AS uuid)
                '''),
                parameters: {'company': company, 'actor': actor},
              );
              await tx.execute(
                Sql.named('''
                  DELETE FROM hr.membership WHERE company_id=CAST(@company AS uuid)
                    AND user_id=CAST(@actor AS uuid)
                '''),
                parameters: {'company': company, 'actor': actor},
              );
              await tx.execute(
                Sql.named('DELETE FROM hr.session WHERE user_id=CAST(@actor AS uuid)'),
                parameters: {'actor': actor},
              );
              await tx.execute(
                Sql.named('DELETE FROM hr.audit_event WHERE user_id=CAST(@actor AS uuid)'),
                parameters: {'actor': actor},
              );
              await tx.execute(
                Sql.named('DELETE FROM hr.app_user WHERE id=CAST(@actor AS uuid)'),
                parameters: {'actor': actor},
              );
            }
            await tx.execute(
              Sql.named('''
                DELETE FROM hr.role_permission WHERE company_id=CAST(@company AS uuid)
                  AND role_code LIKE @pattern
              '''),
              parameters: {'company': company, 'pattern': '%$suffix'},
            );
            await tx.execute(
              Sql.named('''
                DELETE FROM hr.company_role WHERE company_id=CAST(@company AS uuid)
                  AND role_code LIKE @pattern
              '''),
              parameters: {'company': company, 'pattern': '%$suffix'},
            );
            await tx.execute('ALTER TABLE hr.training_event ENABLE TRIGGER training_event_immutable');
            await tx.execute('RELEASE SAVEPOINT training_test_cleanup');
          } catch (_) {
            await tx.execute('ROLLBACK TO SAVEPOINT training_test_cleanup');
            rethrow;
          }
        });
        sessionClient.close(force: true);
        await sessionServer.close(force: true);
        await runtime.close();
        await owner.close();
      });

      test('company, branch, and sensitive RLS isolate results by employee scope', () async {
        final visibleRegistrations = await asActor(branchActor, '''
          SELECT id::text FROM hr.training_registration
          WHERE company_id=CAST(@company AS uuid) ORDER BY id
        ''', {'company': company});
        expect(visibleRegistrations.map((row) => row.first), contains(registrationA));
        expect(visibleRegistrations.map((row) => row.first), isNot(contains(registrationB)));

        final visible = await asActor(branchActor, '''
          SELECT id::text FROM hr.training_result
          WHERE company_id=CAST(@company AS uuid) ORDER BY id
        ''', {'company': company});
        expect(visible.map((row) => row.first), contains(resultA));
        expect(visible.map((row) => row.first), isNot(contains(resultB)));

        final hiddenCompanyRows = await asActor(outsider, '''
          SELECT id::text FROM hr.training_result WHERE company_id=CAST(@company AS uuid)
        ''', {'company': company});
        expect(hiddenCompanyRows, isEmpty);

        final noActorRows = await runtime.runTx((tx) => tx.execute(
          Sql.named('''
            SELECT id::text FROM hr.training_result WHERE company_id=CAST(@company AS uuid)
          '''),
          parameters: {'company': company},
        ));
        expect(noActorRows, isEmpty);
      });

      test('registration and result visibility requires training and employee scope', () async {
        Future<void> expectNoEmployeeRows(String actor) async {
          final registrations = await asActor(actor, '''
            SELECT id::text FROM hr.training_registration
            WHERE company_id=CAST(@company AS uuid) ORDER BY id
          ''', {'company': company});
          final results = await asActor(actor, '''
            SELECT id::text FROM hr.training_result
            WHERE company_id=CAST(@company AS uuid) ORDER BY id
          ''', {'company': company});
          expect(registrations, isEmpty);
          expect(results, isEmpty);
        }

        // Employee sensitivity alone cannot disclose training participant rows.
        await expectNoEmployeeRows(sensitiveOnlyActor);
        // Training scope alone cannot disclose employee-linked rows.
        await expectNoEmployeeRows(trainingOnlyActor);

        // Enrollment can read the aggregate count without obtaining row IDs.
        final count = await asActor(enrollOnlyActor, '''
          SELECT hr.training_registration_capacity_count(
            CAST(@company AS uuid),CAST(@session AS uuid))
        ''', {'company': company, 'session': sessionA});
        expect(count.single.first, 2);
        await expectNoEmployeeRows(enrollOnlyActor);
      });

      test('any-branch capability helper is boolean-only and permission-specific', () async {
        final companyRead = await asActor(manager, '''
          SELECT hr.training_can_access_any_branch(CAST(@company AS uuid),'training.read')
        ''', {'company': company});
        expect(companyRead.single.length, 1);
        expect(companyRead.single.first, isTrue);

        final branchAttendance = await asActor(branchActor, '''
          SELECT hr.training_can_access_any_branch(
              CAST(@company AS uuid),'training.attendance'),
            hr.training_can_access_any_branch(CAST(@company AS uuid),'training.read'),
            hr.training_can_access_any_branch(CAST(@company AS uuid),'payroll.read')
        ''', {'company': company});
        expect(branchAttendance.single.length, 3);
        expect(branchAttendance.single[0], isTrue);
        expect(branchAttendance.single[1], isFalse);
        expect(branchAttendance.single[2], isFalse);
      });

      test('capacity count hides nonexistent versus out-of-scope sessions', () async {
        final existingButOutOfScope = await sqlState(() => asActor(outsider, '''
          SELECT hr.training_registration_capacity_count(
            CAST(@company AS uuid),CAST(@session AS uuid))
        ''', {'company': company, 'session': sessionA}));
        final nonexistent = await sqlState(() => asActor(outsider, '''
          SELECT hr.training_registration_capacity_count(
            CAST(@company AS uuid),CAST(@session AS uuid))
        ''', {
          'company': company,
          'session': 'ffffffff-ffff-4fff-8fff-ffffffffffff',
        }));
        expect(existingButOutOfScope, '42501');
        expect(nonexistent, existingButOutOfScope);
      });

      test('session data API enforces scoped list, transitions, version, capacity, and events', () async {
        final api = TrainingSessions(runtime);
        Map<String, dynamic> fields({
          required String branch,
          required String status,
          required int? capacity,
          String startsAt = '2027-02-10T09:00:00.000Z',
          String endsAt = '2027-02-10T10:00:00.000Z',
        }) => {
          'course_id': course,
          'branch_id': branch,
          'delivery_mode': 'in_person',
          'location': null,
          'starts_at': startsAt,
          'ends_at': endsAt,
          'capacity': capacity,
          'status': status,
        };

        final branchList = await api.list(
          actor: branchActor,
          company: company,
          branch: branchA,
        );
        final branchSessions = branchList['sessions'] as List<dynamic>;
        expect(branchSessions, isNotEmpty);
        expect(branchSessions.every((row) => row['branch_id'] == branchA), isTrue);
        expect(branchList.keys.toSet(), {'sessions', 'capabilities'});
        expect(
          (branchList['capabilities'] as Map<String, bool>).keys.toSet(),
          {
            'can_read', 'can_manage', 'can_enroll', 'can_record_attendance',
            'can_review', 'can_export', 'can_manage_company',
          },
        );
        expect(
          (branchList['capabilities'] as Map<String, bool>)['can_manage_company'],
          isFalse,
        );
        expect((branchList['capabilities'] as Map<String, bool>)['can_record_attendance'], isTrue);

        final outOfBranchList = await api.list(
          actor: branchActor,
          company: company,
          branch: branchB,
        );
        expect(outOfBranchList['sessions'], isEmpty);
        expect(
          (outOfBranchList['capabilities'] as Map<String, bool>)
              ['can_record_attendance'],
          isFalse,
        );

        final unfilteredBranchList = await api.list(
          actor: branchActor,
          company: company,
        );
        final unfilteredRows = unfilteredBranchList['sessions'] as List<dynamic>;
        expect(unfilteredRows, isNotEmpty);
        expect(unfilteredRows.every((row) => row['branch_id'] == branchA), isTrue);
        expect(unfilteredBranchList.keys.toSet(), {'sessions', 'capabilities'});
        expect(
          (unfilteredBranchList['capabilities'] as Map<String, bool>)
              ['can_manage_company'],
          isFalse,
        );
        expect(
          (unfilteredBranchList['capabilities'] as Map<String, bool>)
              ['can_record_attendance'],
          isTrue,
        );

        // A branch-only manager has aggregate management capability in an
        // unfiltered read, but that must not imply company-wide management.
        await owner.execute(Sql.named('''
          INSERT INTO hr.role_permission(company_id,role_code,permission)
          VALUES(CAST(@company AS uuid),@role,'training.manage')
          ON CONFLICT DO NOTHING
        '''), parameters: {'company': company, 'role': branchRole});
        try {
          final aggregateManagerList = await api.list(
            actor: branchActor,
            company: company,
          );
          final aggregateCapabilities =
              aggregateManagerList['capabilities'] as Map<String, bool>;
          expect(aggregateCapabilities['can_manage'], isTrue);
          expect(aggregateCapabilities['can_manage_company'], isFalse);
        } finally {
          await owner.execute(Sql.named('''
            DELETE FROM hr.role_permission
            WHERE company_id=CAST(@company AS uuid) AND role_code=@role
              AND permission='training.manage'
          '''), parameters: {'company': company, 'role': branchRole});
        }

        final deniedList = await api.list(actor: outsider, company: company);
        expect(deniedList['sessions'], isEmpty);
        expect(
          (deniedList['capabilities'] as Map<String, bool>).values,
          everyElement(isFalse),
        );

        final companyList = await api.list(actor: manager, company: company);
        expect((companyList['sessions'] as List<dynamic>), isNotEmpty);
        expect(
          (companyList['capabilities'] as Map<String, bool>)['can_manage'],
          isTrue,
        );
        expect(
          (companyList['capabilities'] as Map<String, bool>)
              ['can_manage_company'],
          isTrue,
        );

        final deniedOperation = operationId(10);
        await expectLater(
          api.create(
            actor: branchActor,
            company: company,
            operation: deniedOperation,
            fields: fields(branch: branchA, status: 'draft', capacity: 3),
          ),
          throwsA(isA<OperationDenied>()),
        );
        final deniedReceipt = await owner.execute(Sql.named('''
          SELECT count(*) FROM hr.operation_receipt WHERE company_id=CAST(@company AS uuid)
            AND user_id=CAST(@actor AS uuid) AND operation_id=CAST(@operation AS uuid)
        '''), parameters: {
          'company': company,
          'actor': branchActor,
          'operation': deniedOperation,
        });
        expect(deniedReceipt.single.first, 0);

        final created = await api.create(
          actor: manager,
          company: company,
          operation: operationId(11),
          fields: fields(branch: branchA, status: 'draft', capacity: 3),
        );
        final session = created['session'] as Map<String, dynamic>;
        expect(session.keys.toSet(), {
          'id', 'course_id', 'branch_id', 'delivery_mode', 'location',
          'starts_at', 'ends_at', 'capacity', 'status', 'version',
          'created_at', 'updated_at',
        });
        expect(session['status'], 'draft');
        expect(session['version'], 1);
        final id = session['id'] as String;

        // A draft cannot jump directly to completed; rejection writes no event.
        await expectLater(
          api.update(
            actor: manager,
            company: company,
            id: id,
            version: 1,
            operation: operationId(12),
            fields: fields(branch: branchA, status: 'completed', capacity: 3),
          ),
          throwsA(isA<OperationConflict>()),
        );
        final afterRejectedTransition = await asActor(manager, '''
          SELECT version,status FROM hr.training_session
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@session AS uuid)
        ''', {'company': company, 'session': id});
        expect(afterRejectedTransition.single[0], 1);
        expect(afterRejectedTransition.single[1], 'draft');

        final updateOperation = operationId(13);
        final scheduledFields = fields(branch: branchA, status: 'scheduled', capacity: 3);
        final updated = await api.update(
          actor: manager,
          company: company,
          id: id,
          version: 1,
          operation: updateOperation,
          fields: scheduledFields,
        );
        final replay = await api.update(
          actor: manager,
          company: company,
          id: id,
          version: 1,
          operation: updateOperation,
          fields: scheduledFields,
        );
        expect(updated, replay);
        expect((updated['session'] as Map<String, dynamic>)['version'], 2);
        await expectLater(
          api.update(
            actor: manager,
            company: company,
            id: id,
            version: 1,
            operation: operationId(14),
            fields: scheduledFields,
          ),
          throwsA(isA<OperationConflict>()),
        );

        final events = await asActor(manager, '''
          SELECT event_type,actor_id::text,resource_version
          FROM hr.training_event WHERE company_id=CAST(@company AS uuid)
            AND session_id=CAST(@session AS uuid) ORDER BY resource_version
        ''', {'company': company, 'session': id});
        expect(events, hasLength(2));
        expect(events[0][0], 'session_created');
        expect(events[1][0], 'session_changed');
        expect(events.map((row) => row[1]), everyElement(manager));
        expect(events.map((row) => row[2]), [1, 2]);

        final wrongActorEvent = await sqlState(() => asActor(manager, '''
          INSERT INTO hr.training_event(company_id,session_id,actor_id,event_type,
            resource_version)
          VALUES(CAST(@company AS uuid),CAST(@session AS uuid),CAST(@other AS uuid),
            'session_changed',2)
        ''', {'company': company, 'session': id, 'other': reviewActor}));
        expect(wrongActorEvent, '42501');
        final wrongVersionEvent = await sqlState(() => asActor(manager, '''
          INSERT INTO hr.training_event(company_id,session_id,actor_id,event_type,
            resource_version)
          VALUES(CAST(@company AS uuid),CAST(@session AS uuid),CAST(@actor AS uuid),
            'session_changed',99)
        ''', {'company': company, 'session': id, 'actor': manager}));
        expect(wrongVersionEvent, '23514');

        final completed = await api.update(
          actor: manager,
          company: company,
          id: id,
          version: 2,
          operation: operationId(15),
          fields: fields(branch: branchA, status: 'completed', capacity: 3),
        );
        expect((completed['session'] as Map<String, dynamic>)['version'], 3);
        await expectLater(
          api.update(
            actor: manager,
            company: company,
            id: id,
            version: 3,
            operation: operationId(16),
            fields: fields(branch: branchA, status: 'cancelled', capacity: 3),
          ),
          throwsA(isA<OperationConflict>()),
        );

        // sessionA has two active seats. A reduction to one must conflict
        // without mutation after the locked count helper reports both seats.
        final capacityTwo = await api.update(
          actor: manager,
          company: company,
          id: sessionA,
          version: 1,
          operation: operationId(17),
          fields: fields(branch: branchA, status: 'scheduled', capacity: 2),
        );
        expect((capacityTwo['session'] as Map<String, dynamic>)['capacity'], 2);
        await expectLater(
          api.update(
            actor: manager,
            company: company,
            id: sessionA,
            version: 2,
            operation: operationId(18),
            fields: fields(branch: branchA, status: 'scheduled', capacity: 1),
          ),
          throwsA(isA<OperationConflict>()),
        );
        final unchangedCapacity = await asActor(manager, '''
          SELECT capacity,version FROM hr.training_session
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@session AS uuid)
        ''', {'company': company, 'session': sessionA});
        expect(unchangedCapacity.single[0], 2);
        expect(unchangedCapacity.single[1], 2);

        // A concurrent session update must wait for the same parent row lock
        // before reading capacity; once released, a safe reduction may proceed.
        final lockReady = Completer<void>();
        final releaseLock = Completer<void>();
        final holder = runtime.runTx((tx) async {
          await setActor(tx, manager);
          await tx.execute(
            Sql.named('''
              SELECT id FROM hr.training_session
              WHERE company_id=CAST(@company AS uuid) AND id=CAST(@session AS uuid)
              FOR UPDATE
            '''),
            parameters: {'company': company, 'session': sessionB},
          );
          lockReady.complete();
          await releaseLock.future;
        });
        await lockReady.future;
        var updateFinished = false;
        final blockedUpdate = api.update(
          actor: manager,
          company: company,
          id: sessionB,
          version: 1,
          operation: operationId(19),
          fields: fields(
            branch: branchB,
            status: 'scheduled',
            capacity: 1,
          ),
        ).then((value) {
          updateFinished = true;
          return value;
        });
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(updateFinished, isFalse);
        releaseLock.complete();
        final releasedUpdate = await blockedUpdate;
        await holder;
        expect(
          (releasedUpdate['session'] as Map<String, dynamic>)['capacity'],
          1,
        );
      });

      test('session HTTP route enforces exact request and response contract', () async {
        final basePath = '/v1/companies/$company/training/sessions';
        final sessionBody = <String, dynamic>{
          'course_id': course,
          'branch_id': branchA,
          'delivery_mode': 'remote',
          'location': null,
          'starts_at': '2027-03-01T09:00:00Z',
          'ends_at': '2027-03-01T10:00:00Z',
          'capacity': 1,
          'status': 'scheduled',
        };

        final malformed = await callSessionApi(
          'POST',
          basePath,
          token: managerToken,
          body: {...sessionBody}..remove('location'),
          headers: {'x-operation-id': operationId(20)},
        );
        expect(malformed.status, 400);
        expect(malformed.body, {'error': 'invalid_training_request'});

        final invalidCreateStatus = await callSessionApi(
          'POST',
          basePath,
          token: managerToken,
          body: {...sessionBody, 'status': 'completed'},
          headers: {'x-operation-id': operationId(21)},
        );
        expect(invalidCreateStatus.status, 400);

        final created = await callSessionApi(
          'POST',
          basePath,
          token: managerToken,
          body: sessionBody,
          headers: {'x-operation-id': operationId(22)},
        );
        expect(created.status, 201);
        expect((created.body as Map<String, dynamic>).keys.toSet(), {'session'});
        final session = created.body['session'] as Map<String, dynamic>;
        expect(session.keys.toSet(), {
          'id', 'course_id', 'branch_id', 'delivery_mode', 'location',
          'starts_at', 'ends_at', 'capacity', 'status', 'version',
          'created_at', 'updated_at',
        });
        expect(session['branch_id'], branchA);
        expect(session['location'], isNull);
        expect(session['capacity'], 1);
        expect(session['status'], 'scheduled');
        expect(session['version'], 1);

        final sessionId = session['id'] as String;
        final patchBody = {...sessionBody, 'status': 'scheduled'};
        final patchOperation = operationId(23);
        final patched = await callSessionApi(
          'PATCH',
          '$basePath/$sessionId',
          token: managerToken,
          body: patchBody,
          headers: {'if-match': '1', 'x-operation-id': patchOperation},
        );
        expect(patched.status, 200);
        expect((patched.body['session'] as Map<String, dynamic>)['version'], 2);
        final replay = await callSessionApi(
          'PATCH',
          '$basePath/$sessionId',
          token: managerToken,
          body: patchBody,
          headers: {'if-match': '1', 'x-operation-id': patchOperation},
        );
        expect(replay.status, 200);
        expect(replay.body, patched.body);

        final stale = await callSessionApi(
          'PATCH',
          '$basePath/$sessionId',
          token: managerToken,
          body: patchBody,
          headers: {'if-match': '1', 'x-operation-id': operationId(24)},
        );
        expect(stale.status, 409);
        expect(stale.body, {'error': 'training_conflict'});

        final branchFiltered = await callSessionApi(
          'GET',
          '$basePath?branch_id=$branchA',
          token: branchToken,
        );
        expect(branchFiltered.status, 200);
        expect((branchFiltered.body as Map<String, dynamic>).keys.toSet(), {
          'sessions', 'capabilities',
        });
        expect(
          (branchFiltered.body['sessions'] as List<dynamic>)
              .every((row) => row['branch_id'] == branchA),
          isTrue,
        );
        expect(
          (branchFiltered.body['capabilities'] as Map<String, dynamic>)
              ['can_record_attendance'],
          isTrue,
        );

        final registrationsPath = '$basePath/$sessionId/registrations';
        final incompleteRegistration = await callSessionApi(
          'POST',
          registrationsPath,
          token: managerToken,
          body: {'status': 'invited'},
          headers: {'x-operation-id': operationId(29)},
        );
        expect(incompleteRegistration.status, 400);
        final invalidInitialRegistrationState = await callSessionApi(
          'POST',
          registrationsPath,
          token: managerToken,
          body: {'employee_id': employeeC, 'status': 'confirmed'},
          headers: {'x-operation-id': operationId(38)},
        );
        expect(invalidInitialRegistrationState.status, 400);

        final inviteOperation = operationId(30);
        final invited = await callSessionApi(
          'POST',
          registrationsPath,
          token: managerToken,
          body: {'employee_id': employeeC, 'status': 'invited'},
          headers: {'x-operation-id': inviteOperation},
        );
        expect(invited.status, 201);
        expect((invited.body as Map<String, dynamic>).keys.toSet(), {'registration'});
        final invitedRow = invited.body['registration'] as Map<String, dynamic>;
        expect(invitedRow.keys.toSet(), {
          'id', 'session_id', 'employee_id', 'branch_id_at_registration',
          'status', 'version', 'created_at', 'updated_at',
        });
        expect(invitedRow['status'], 'invited');
        expect(invitedRow['version'], 1);
        final replayedInvite = await callSessionApi(
          'POST',
          registrationsPath,
          token: managerToken,
          body: {'employee_id': employeeC, 'status': 'invited'},
          headers: {'x-operation-id': inviteOperation},
        );
        expect(replayedInvite.status, 201);
        expect(replayedInvite.body, invited.body);

        final registered = await callSessionApi(
          'POST',
          registrationsPath,
          token: managerToken,
          body: {'employee_id': employeeA, 'status': 'registered'},
          headers: {'x-operation-id': operationId(31)},
        );
        expect(registered.status, 201);
        expect(registered.body['registration']['status'], 'registered');

        final duplicateEmployee = await callSessionApi(
          'POST',
          registrationsPath,
          token: managerToken,
          body: {'employee_id': employeeA, 'status': 'invited'},
          headers: {'x-operation-id': operationId(32)},
        );
        expect(duplicateEmployee.status, 409);
        final capacityPromotion = await callSessionApi(
          'PATCH',
          '/v1/companies/$company/training/registrations/${invitedRow['id']}',
          token: managerToken,
          body: {'status': 'registered'},
          headers: {'if-match': '1', 'x-operation-id': operationId(33)},
        );
        expect(capacityPromotion.status, 409);
        expect(capacityPromotion.body, {'error': 'training_conflict'});

        final cancelledSeat = await callSessionApi(
          'PATCH',
          '/v1/companies/$company/training/registrations/${registered.body['registration']['id']}',
          token: managerToken,
          body: {'status': 'cancelled'},
          headers: {'if-match': '1', 'x-operation-id': operationId(34)},
        );
        expect(cancelledSeat.status, 200);
        expect(cancelledSeat.body['registration']['version'], 2);
        final cancelledReplay = await callSessionApi(
          'PATCH',
          '/v1/companies/$company/training/registrations/${registered.body['registration']['id']}',
          token: managerToken,
          body: {'status': 'cancelled'},
          headers: {'if-match': '1', 'x-operation-id': sessionOperationIds.last},
        );
        expect(cancelledReplay.status, 200);
        expect(cancelledReplay.body, cancelledSeat.body);
        final promotedInvite = await callSessionApi(
          'PATCH',
          '/v1/companies/$company/training/registrations/${invitedRow['id']}',
          token: managerToken,
          body: {'status': 'registered'},
          headers: {'if-match': '1', 'x-operation-id': operationId(35)},
        );
        expect(promotedInvite.status, 200);
        expect(promotedInvite.body['registration']['status'], 'registered');
        expect(promotedInvite.body['registration']['version'], 2);
        final staleRegistration = await callSessionApi(
          'PATCH',
          '/v1/companies/$company/training/registrations/${invitedRow['id']}',
          token: managerToken,
          body: {'status': 'cancelled'},
          headers: {'if-match': '1', 'x-operation-id': operationId(36)},
        );
        expect(staleRegistration.status, 409);
        expect(staleRegistration.body, {'error': 'training_conflict'});

        final rosterForBranch = await callSessionApi(
          'GET',
          registrationsPath,
          token: branchToken,
        );
        expect(rosterForBranch.status, 200);
        expect((rosterForBranch.body as Map<String, dynamic>).keys.toSet(), {
          'registrations', 'capabilities',
        });
        expect(
          (rosterForBranch.body['capabilities'] as Map<String, dynamic>).keys.toSet(),
          {'can_enroll', 'can_record_attendance', 'can_review'},
        );
        expect(
          (rosterForBranch.body['registrations'] as List<dynamic>)
              .map((row) => row['employee_id']),
          containsAll([employeeA, employeeC]),
        );

        final rosterWithoutEmployeeSensitivity = await callSessionApi(
          'GET',
          registrationsPath,
          token: trainingToken,
        );
        expect(rosterWithoutEmployeeSensitivity.status, 200);
        expect(rosterWithoutEmployeeSensitivity.body['registrations'], isEmpty);
        expect(
          (rosterWithoutEmployeeSensitivity.body['capabilities']
              as Map<String, dynamic>)['can_enroll'],
          isFalse,
        );
        final sensitiveWithoutTrainingScope = await callSessionApi(
          'GET',
          registrationsPath,
          token: sensitiveToken,
        );
        expect(sensitiveWithoutTrainingScope.status, 403);
        expect(sensitiveWithoutTrainingScope.body, {'error': 'forbidden'});
        final branchCannotReadOtherRoster = await callSessionApi(
          'GET',
          '$basePath/$sessionB/registrations',
          token: branchToken,
        );
        expect(branchCannotReadOtherRoster.status, 403);
        expect(branchCannotReadOtherRoster.body, {'error': 'forbidden'});

        final registrationEvents = await asActor(manager, '''
          SELECT registration_id::text,event_type,actor_id::text,resource_version
          FROM hr.training_event WHERE company_id=CAST(@company AS uuid)
            AND registration_id IN (CAST(@invited AS uuid),CAST(@registered AS uuid))
          ORDER BY registration_id,resource_version
        ''', {
          'company': company,
          'invited': invitedRow['id'],
          'registered': registered.body['registration']['id'],
        });
        expect(registrationEvents, hasLength(4));
        expect(registrationEvents.every((row) => row[2] == manager), isTrue);
        expect(registrationEvents.map((row) => row[1]), containsAll([
          'registration_invited', 'registration_created',
          'registration_changed', 'registration_changed',
        ]));
        expect(
          registrationEvents.where((row) => row[0] == invitedRow['id'])
              .map((row) => row[3]),
          [1, 2],
        );
        expect(
          registrationEvents.where((row) => row[0] == registered.body['registration']['id'])
              .map((row) => row[3]),
          [1, 2],
        );

        final registrationId = invitedRow['id'] as String;
        final resultBody = <String, dynamic>{
          'attendance_status': 'not_recorded',
          'completion_status': 'pending',
          'result': {'assessment': 'unseen', 'private_note': 'synthetic result secret'},
          'certificate_document_id': null,
          'certificate_expires_on': null,
          'follow_up': {'note': 'synthetic follow-up secret'},
          'follow_up_due_on': null,
          'follow_up_status': 'not_required',
        };
        final resultCreateOperation = operationId(40);
        final createdResult = await callSessionApi(
          'POST',
          '/v1/companies/$company/training/registrations/$registrationId/result',
          token: attendanceToken,
          body: resultBody,
          headers: {'x-operation-id': resultCreateOperation},
        );
        expect(createdResult.status, 201);
        expect((createdResult.body as Map<String, dynamic>).keys.toSet(), {'result'});
        final resultReceipt = createdResult.body['result'] as Map<String, dynamic>;
        expect(resultReceipt.keys.toSet(), {'id', 'version', 'review_status'});
        expect(resultReceipt['version'], 1);
        expect(resultReceipt['review_status'], 'pending');
        expect(jsonEncode(createdResult.body), isNot(contains('synthetic result secret')));
        expect(jsonEncode(createdResult.body), isNot(contains('synthetic follow-up secret')));
        final resultReceiptJson = await owner.execute(Sql.named('''
          SELECT response::text FROM hr.operation_receipt WHERE company_id=CAST(@company AS uuid)
            AND user_id=CAST(@actor AS uuid) AND operation_id=CAST(@operation AS uuid)
        '''), parameters: {
          'company': company,
          'actor': attendanceActor,
          'operation': resultCreateOperation,
        });
        expect(resultReceiptJson, hasLength(1));
        expect(resultReceiptJson.single.first, isNot(contains('synthetic result secret')));
        expect(resultReceiptJson.single.first, isNot(contains('synthetic follow-up secret')));
        final createdResultReplay = await callSessionApi(
          'POST',
          '/v1/companies/$company/training/registrations/$registrationId/result',
          token: attendanceToken,
          body: resultBody,
          headers: {'x-operation-id': resultCreateOperation},
        );
        expect(createdResultReplay.status, 201);
        expect(createdResultReplay.body, createdResult.body);

        final resultId = resultReceipt['id'] as String;
        final storedCiphertext = await owner.execute(Sql.named('''
          SELECT encode(result_ciphertext,'base64'),encode(follow_up_ciphertext,'base64')
          FROM hr.training_result WHERE company_id=CAST(@company AS uuid)
            AND id=CAST(@result AS uuid)
        '''), parameters: {'company': company, 'result': resultId});
        expect(storedCiphertext, hasLength(1));
        expect(storedCiphertext.single[0], isNot(contains('synthetic result secret')));
        expect(storedCiphertext.single[1], isNot(contains('synthetic follow-up secret')));

        final attendanceBody = <String, dynamic>{
          'attendance_status': 'present',
          'completion_status': 'completed',
          'result': {'assessment': 'passed', 'private_note': 'updated result secret'},
          'certificate_document_id': null,
          'certificate_expires_on': null,
        };
        final mixedAttendanceFields = await callSessionApi(
          'PATCH',
          '/v1/companies/$company/training/results/$resultId/attendance',
          token: attendanceToken,
          body: {...attendanceBody, 'follow_up': <String, dynamic>{}},
          headers: {'if-match': '1', 'x-operation-id': operationId(50)},
        );
        expect(mixedAttendanceFields.status, 400);
        final attendanceOperationA = operationId(41);
        final attendanceOperationB = operationId(49);
        final attendanceRaces = await Future.wait([
          callSessionApi(
            'PATCH',
            '/v1/companies/$company/training/results/$resultId/attendance',
            token: attendanceToken,
            body: attendanceBody,
            headers: {'if-match': '1', 'x-operation-id': attendanceOperationA},
          ),
          callSessionApi(
            'PATCH',
            '/v1/companies/$company/training/results/$resultId/attendance',
            token: attendanceToken,
            body: attendanceBody,
            headers: {'if-match': '1', 'x-operation-id': attendanceOperationB},
          ),
        ]);
        expect(attendanceRaces.map((response) => response.status), containsAll([200, 409]));
        final attendanceUpdate = attendanceRaces.singleWhere(
          (response) => response.status == 200,
        );
        expect(attendanceUpdate.body['result']['version'], 2);
        final winningAttendanceOperation = attendanceUpdate == attendanceRaces[0]
            ? attendanceOperationA
            : attendanceOperationB;
        final attendanceReplay = await callSessionApi(
          'PATCH',
          '/v1/companies/$company/training/results/$resultId/attendance',
          token: attendanceToken,
          body: attendanceBody,
          headers: {'if-match': '1', 'x-operation-id': winningAttendanceOperation},
        );
        expect(attendanceReplay.status, 200);
        expect(attendanceReplay.body, attendanceUpdate.body);

        final createReplayAfterMutation = await callSessionApi(
          'POST',
          '/v1/companies/$company/training/registrations/$registrationId/result',
          token: attendanceToken,
          body: resultBody,
          headers: {'x-operation-id': resultCreateOperation},
        );
        expect(createReplayAfterMutation.status, 201);
        expect(createReplayAfterMutation.body, createdResult.body);
        final changedCreatePayload = await callSessionApi(
          'POST',
          '/v1/companies/$company/training/registrations/$registrationId/result',
          token: attendanceToken,
          body: {
            ...resultBody,
            'result': {'assessment': 'changed', 'private_note': 'synthetic result secret'},
          },
          headers: {'x-operation-id': resultCreateOperation},
        );
        expect(changedCreatePayload.status, 409);
        expect(changedCreatePayload.body, {'error': 'training_conflict'});
        final oneCreateReceipt = await owner.execute(Sql.named('''
          SELECT count(*) FROM hr.operation_receipt WHERE company_id=CAST(@company AS uuid)
            AND user_id=CAST(@actor AS uuid) AND operation_id=CAST(@operation AS uuid)
        '''), parameters: {
          'company': company,
          'actor': attendanceActor,
          'operation': resultCreateOperation,
        });
        expect(oneCreateReceipt.single.first, 1);

        final followUpBody = <String, dynamic>{
          'follow_up': {'note': 'updated follow-up secret'},
          'follow_up_due_on': '2027-03-05',
          'follow_up_status': 'open',
        };
        final followUpUpdate = await callSessionApi(
          'PATCH',
          '/v1/companies/$company/training/results/$resultId/follow-up',
          token: dualToken,
          body: followUpBody,
          headers: {'if-match': '2', 'x-operation-id': operationId(42)},
        );
        expect(followUpUpdate.status, 200);
        expect(followUpUpdate.body['result']['version'], 3);
        final mixedFollowUpFields = await callSessionApi(
          'PATCH',
          '/v1/companies/$company/training/results/$resultId/follow-up',
          token: dualToken,
          body: {...followUpBody, 'attendance_status': 'absent'},
          headers: {'if-match': '3', 'x-operation-id': operationId(51)},
        );
        expect(mixedFollowUpFields.status, 400);

        final resultList = await callSessionApi(
          'GET',
          '$basePath/$sessionId/results',
          token: managerToken,
        );
        expect(resultList.status, 200);
        expect((resultList.body as Map<String, dynamic>).keys.toSet(), {
          'results', 'capabilities',
        });
        expect(
          (resultList.body['capabilities'] as Map<String, dynamic>),
          {'can_record_attendance': true, 'can_review': true},
        );
        final listedResult = (resultList.body['results'] as List<dynamic>).single;
        expect((listedResult as Map<String, dynamic>).keys.toSet(), {
          'id', 'session_id', 'employee_id', 'registration_id', 'attendance_status',
          'completion_status', 'result', 'certificate_document_id',
          'certificate_expires_on', 'follow_up', 'follow_up_due_on',
          'follow_up_status', 'review_status', 'version', 'created_by',
          'last_changed_by', 'reviewed_by', 'reviewed_at', 'created_at', 'updated_at',
        });
        expect(listedResult['result']['private_note'], 'updated result secret');
        expect(listedResult['follow_up']['note'], 'updated follow-up secret');
        expect(listedResult['attendance_status'], 'present');
        expect(listedResult['completion_status'], 'completed');
        expect(listedResult['review_status'], 'pending');

        final branchResultRead = await callSessionApi(
          'GET',
          '$basePath/$sessionId/results',
          token: branchToken,
        );
        expect(branchResultRead.status, 200);
        expect((branchResultRead.body['results'] as List<dynamic>), hasLength(1));
        final noAttendanceResultRead = await callSessionApi(
          'GET',
          '$basePath/$sessionId/results',
          token: trainingToken,
        );
        expect(noAttendanceResultRead.status, 403);
        expect(noAttendanceResultRead.body, {'error': 'forbidden'});
        final sensitiveOnlyResultRead = await callSessionApi(
          'GET',
          '$basePath/$sessionId/results',
          token: sensitiveToken,
        );
        expect(sensitiveOnlyResultRead.status, 403);
        expect(sensitiveOnlyResultRead.body, {'error': 'forbidden'});
        final otherBranchResultRead = await callSessionApi(
          'GET',
          '$basePath/$sessionB/results',
          token: branchToken,
        );
        expect(otherBranchResultRead.status, 403);
        expect(otherBranchResultRead.body, {'error': 'forbidden'});

        final selfReview = await callSessionApi(
          'PATCH',
          '/v1/companies/$company/training/results/$resultId/review',
          token: dualToken,
          body: {'status': 'approved'},
          headers: {'if-match': '3', 'x-operation-id': operationId(43)},
        );
        expect(selfReview.status, 403);
        expect(selfReview.body, {'error': 'forbidden'});
        final clientReviewedAt = await callSessionApi(
          'PATCH',
          '/v1/companies/$company/training/results/$resultId/review',
          token: reviewToken,
          body: {'status': 'approved', 'reviewed_at': '2000-01-01T00:00:00Z'},
          headers: {'if-match': '3', 'x-operation-id': operationId(44)},
        );
        expect(clientReviewedAt.status, 400);

        final approved = await callSessionApi(
          'PATCH',
          '/v1/companies/$company/training/results/$resultId/review',
          token: reviewToken,
          body: {'status': 'approved'},
          headers: {'if-match': '3', 'x-operation-id': operationId(45)},
        );
        expect(approved.status, 200);
        expect(approved.body['result']['version'], 4);
        expect(approved.body['result']['review_status'], 'approved');
        final reviewedDbRow = await owner.execute(Sql.named('''
          SELECT reviewed_by::text,reviewed_at,version,review_status,last_changed_by::text
          FROM hr.training_result WHERE company_id=CAST(@company AS uuid)
            AND id=CAST(@result AS uuid)
        '''), parameters: {'company': company, 'result': resultId});
        expect(reviewedDbRow.single[0], reviewActor);
        expect(reviewedDbRow.single[1], isNotNull);
        expect(
          (reviewedDbRow.single[1] as DateTime).year,
          greaterThan(2000),
        );
        expect(reviewedDbRow.single[2], 4);
        expect(reviewedDbRow.single[3], 'approved');
        expect(reviewedDbRow.single[4], reviewActor);
        final resultEventRows = await asActor(manager, '''
          SELECT event_type,actor_id::text,resource_version FROM hr.training_event
          WHERE company_id=CAST(@company AS uuid) AND result_id=CAST(@result AS uuid)
          ORDER BY resource_version
        ''', {'company': company, 'result': resultId});
        expect(resultEventRows.map((row) => row[0]), [
          'result_created', 'attendance_recorded', 'follow_up_changed', 'result_reviewed',
        ]);
        expect(resultEventRows.map((row) => row[2]), [1, 2, 3, 4]);
        expect(resultEventRows.map((row) => row[1]), [
          attendanceActor, attendanceActor, dualActor, reviewActor,
        ]);

        final editAfterApproval = await callSessionApi(
          'PATCH',
          '/v1/companies/$company/training/results/$resultId/attendance',
          token: attendanceToken,
          body: attendanceBody,
          headers: {'if-match': '4', 'x-operation-id': operationId(46)},
        );
        expect(editAfterApproval.status, 409);
        expect(editAfterApproval.body, {'error': 'training_conflict'});

        // A cached registration receipt must not bypass a later sensitive-read
        // revocation for the employee named by the original response.
        final replayOperation = operationId(47);
        final revocationDraft = await callSessionApi(
          'POST',
          registrationsPath,
          token: enrollToken,
          body: {'employee_id': employeeB, 'status': 'invited'},
          headers: {'x-operation-id': replayOperation},
        );
        expect(revocationDraft.status, 201);
        final revocationRegistration =
            revocationDraft.body['registration'] as Map<String, dynamic>;
        final resultForInvite = await callSessionApi(
          'POST',
          '/v1/companies/$company/training/registrations/${revocationRegistration['id']}/result',
          token: attendanceToken,
          body: resultBody,
          headers: {'x-operation-id': operationId(48)},
        );
        expect(resultForInvite.status, 409);
        expect(resultForInvite.body, {'error': 'training_conflict'});
        final invitedResultCount = await owner.execute(Sql.named('''
          SELECT count(*) FROM hr.training_result WHERE company_id=CAST(@company AS uuid)
            AND registration_id=CAST(@registration AS uuid)
        '''), parameters: {
          'company': company,
          'registration': revocationRegistration['id'],
        });
        expect(invitedResultCount.single.first, 0);
        final invitedResultReceipt = await owner.execute(Sql.named('''
          SELECT count(*) FROM hr.operation_receipt WHERE company_id=CAST(@company AS uuid)
            AND user_id=CAST(@actor AS uuid) AND operation_id=CAST(@operation AS uuid)
        '''), parameters: {
          'company': company,
          'actor': attendanceActor,
          'operation': sessionOperationIds.last,
        });
        expect(invitedResultReceipt.single.first, 0);
        final creatorRole = 'train_test_enroll_$suffix';
        await owner.execute(Sql.named('''
          DELETE FROM hr.role_permission WHERE company_id=CAST(@company AS uuid)
            AND role_code=@role AND permission='employee.read_sensitive'
        '''), parameters: {'company': company, 'role': creatorRole});
        try {
          final deniedReceiptReplay = await callSessionApi(
            'POST',
            registrationsPath,
            token: enrollToken,
            body: {'employee_id': employeeB, 'status': 'invited'},
            headers: {'x-operation-id': replayOperation},
          );
          expect(deniedReceiptReplay.status, 403);
          expect(deniedReceiptReplay.body, {'error': 'forbidden'});
          expect(jsonEncode(deniedReceiptReplay.body),
              isNot(contains(revocationRegistration['employee_id'])));
          final stillOneReceipt = await owner.execute(Sql.named('''
            SELECT count(*) FROM hr.operation_receipt WHERE company_id=CAST(@company AS uuid)
              AND user_id=CAST(@actor AS uuid) AND operation_id=CAST(@operation AS uuid)
          '''), parameters: {
            'company': company,
            'actor': enrollActor,
            'operation': replayOperation,
          });
          expect(stillOneReceipt.single.first, 1);
          final stillOneRegistration = await owner.execute(Sql.named('''
            SELECT count(*) FROM hr.training_registration WHERE company_id=CAST(@company AS uuid)
              AND id=CAST(@registration AS uuid)
          '''), parameters: {
            'company': company,
            'registration': revocationRegistration['id'],
          });
          expect(stillOneRegistration.single.first, 1);
        } finally {
          await owner.execute(Sql.named('''
            INSERT INTO hr.role_permission(company_id,role_code,permission)
            VALUES(CAST(@company AS uuid),@role,'employee.read_sensitive')
            ON CONFLICT DO NOTHING
          '''), parameters: {'company': company, 'role': creatorRole});
        }

        final branchCreate = await callSessionApi(
          'POST',
          basePath,
          token: branchToken,
          body: sessionBody,
          headers: {'x-operation-id': operationId(25)},
        );
        expect(branchCreate.status, 403);
        final branchCreateReceipt = await owner.execute(Sql.named('''
          SELECT count(*) FROM hr.operation_receipt WHERE company_id=CAST(@company AS uuid)
            AND user_id=CAST(@actor AS uuid) AND operation_id=CAST(@operation AS uuid)
        '''), parameters: {
          'company': company,
          'actor': branchActor,
          'operation': sessionOperationIds.last,
        });
        expect(branchCreateReceipt.single.first, 0);

        final branchRegistrationCreate = await callSessionApi(
          'POST',
          registrationsPath,
          token: branchToken,
          body: {'employee_id': employeeC, 'status': 'invited'},
          headers: {'x-operation-id': operationId(37)},
        );
        expect(branchRegistrationCreate.status, 403);
        final branchRegistrationReceipt = await owner.execute(Sql.named('''
          SELECT count(*) FROM hr.operation_receipt WHERE company_id=CAST(@company AS uuid)
            AND user_id=CAST(@actor AS uuid) AND operation_id=CAST(@operation AS uuid)
        '''), parameters: {
          'company': company,
          'actor': branchActor,
          'operation': sessionOperationIds.last,
        });
        expect(branchRegistrationReceipt.single.first, 0);

        final noTrainingScope = await callSessionApi(
          'GET',
          basePath,
          token: outsiderToken,
        );
        expect(noTrainingScope.status, 200);
        expect(noTrainingScope.body['sessions'], isEmpty);
        expect(
          (noTrainingScope.body['capabilities'] as Map<String, dynamic>)
              .values,
          everyElement(isFalse),
        );

        final repeatedQuery = await callSessionApi(
          'GET',
          '$basePath?branch_id=$branchA&branch_id=$branchB',
          token: managerToken,
        );
        expect(repeatedQuery.status, 400);
      });

      test('instructor catalog HTTP contract is company-scoped, versioned, and append-only', () async {
        final basePath = '/v1/companies/$company/training/instructors';
        final instructorBody = <String, dynamic>{
          'provider_id': provider,
          'name_ar': 'مدرب اصطناعي',
          'name_en': 'Synthetic Instructor',
          'name_fr': 'Formateur synthétique',
          'status': 'active',
        };

        final initial = await callSessionApi(
          'GET', basePath, token: managerToken,
        );
        expect(initial.status, 200);
        expect((initial.body as Map<String, dynamic>).keys.toSet(), {
          'instructors', 'capabilities',
        });
        expect(initial.body['instructors'], isEmpty);
        expect(initial.body['capabilities'], {
          'can_read': true, 'can_manage': true,
          'can_review': false, 'can_export': false,
        });

        final otherCompanyList = await callSessionApi(
          'GET', '/v1/companies/$companyB/training/instructors',
          token: managerToken,
        );
        expect(otherCompanyList.status, 403);
        expect(otherCompanyList.body, {'error': 'forbidden'});

        final malformed = await callSessionApi(
          'POST', basePath,
          token: managerToken,
          body: {...instructorBody, 'code': 'must-not-be-accepted'},
          headers: {'x-operation-id': operationId(60)},
        );
        expect(malformed.status, 400);
        expect(malformed.body, {'error': 'invalid_training_request'});

        final foreignProvider = await owner.runTx((tx) async {
          await setActor(tx, manager);
          final id = (await tx.execute(Sql.named('''
            INSERT INTO hr.training_provider(company_id,name_ar,name_en,name_fr,
              status,created_by)
            VALUES(CAST(@company AS uuid),@nameAr,@nameEn,@nameFr,'active',
              CAST(@actor AS uuid)) RETURNING id::text
          '''), parameters: {
            'company': companyB,
            'nameAr': 'مزود اختباري أجنبي',
            'nameEn': 'Synthetic foreign provider',
            'nameFr': 'Prestataire synthétique étranger',
            'actor': manager,
          })).single.first as String;
          await tx.execute(Sql.named('''
            INSERT INTO hr.training_event(company_id,provider_id,actor_id,event_type,
              resource_version)
            VALUES(CAST(@company AS uuid),CAST(@provider AS uuid),CAST(@actor AS uuid),
              'provider_created',1)
          '''), parameters: {
            'company': companyB, 'provider': id, 'actor': manager,
          });
          return id;
        });
        try {
          final beforeForeignReference = await owner.execute(Sql.named('''
            SELECT count(*) FROM hr.training_instructor
            WHERE company_id=CAST(@company AS uuid)
          '''), parameters: {'company': company});
          final foreignReferenceOperation = operationId(65);
          final foreignReference = await callSessionApi(
            'POST', basePath,
            token: managerToken,
            body: {...instructorBody, 'provider_id': foreignProvider},
            headers: {'x-operation-id': foreignReferenceOperation},
          );
          expect(foreignReference.status, 400);
          expect(foreignReference.body, {'error': 'invalid_training_request'});
          final afterForeignReference = await owner.execute(Sql.named('''
            SELECT count(*) FROM hr.training_instructor
            WHERE company_id=CAST(@company AS uuid)
          '''), parameters: {'company': company});
          expect(afterForeignReference.single.first,
              beforeForeignReference.single.first);
          final foreignReferenceReceipt = await owner.execute(Sql.named('''
            SELECT count(*) FROM hr.operation_receipt
            WHERE company_id=CAST(@company AS uuid)
              AND user_id=CAST(@actor AS uuid)
              AND operation_id=CAST(@operation AS uuid)
          '''), parameters: {
            'company': company, 'actor': manager,
            'operation': foreignReferenceOperation,
          });
          expect(foreignReferenceReceipt.single.first, 0);
        } finally {
          await owner.execute(Sql.named('''
            DELETE FROM hr.training_provider
            WHERE company_id=CAST(@company AS uuid) AND name_en=@nameEn
          '''), parameters: {
            'company': companyB, 'nameEn': 'Synthetic foreign provider',
          });
        }

        final createOperation = operationId(61);
        final created = await callSessionApi(
          'POST', basePath,
          token: managerToken,
          body: instructorBody,
          headers: {'x-operation-id': createOperation},
        );
        expect(created.status, 201);
        expect((created.body as Map<String, dynamic>).keys.toSet(), {'instructor'});
        final instructor = created.body['instructor'] as Map<String, dynamic>;
        expect(instructor.keys.toSet(), {
          'id', 'provider_id', 'name_ar', 'name_en', 'name_fr', 'status',
          'version', 'created_at', 'updated_at',
        });
        expect(instructor['provider_id'], provider);
        expect(instructor['name_ar'], 'مدرب اصطناعي');
        expect(instructor['name_en'], 'Synthetic Instructor');
        expect(instructor['name_fr'], 'Formateur synthétique');
        expect(instructor['status'], 'active');
        expect(instructor['version'], 1);

        final replay = await callSessionApi(
          'POST', basePath,
          token: managerToken,
          body: instructorBody,
          headers: {'x-operation-id': createOperation},
        );
        expect(replay.status, 201);
        expect(replay.body, created.body);

        final instructorId = instructor['id'] as String;
        final createdEvents = await owner.execute(Sql.named('''
          SELECT event_type,actor_id::text,resource_version
          FROM hr.training_event
          WHERE company_id=CAST(@company AS uuid)
            AND instructor_id=CAST(@instructor AS uuid)
          ORDER BY resource_version
        '''), parameters: {'company': company, 'instructor': instructorId});
        expect(createdEvents, hasLength(1));
        expect(createdEvents.single[0], 'instructor_created');
        expect(createdEvents.single[1], manager);
        expect(createdEvents.single[2], 1);

        final listed = await callSessionApi(
          'GET', '$basePath?provider_id=$provider', token: reviewToken,
        );
        expect(listed.status, 200);
        expect((listed.body as Map<String, dynamic>).keys.toSet(), {
          'instructors', 'capabilities',
        });
        expect(listed.body['capabilities'], {
          'can_read': true, 'can_manage': false,
          'can_review': true, 'can_export': false,
        });
        final listedRows = listed.body['instructors'] as List<dynamic>;
        expect(listedRows, hasLength(1));
        expect(listedRows.single, instructor);

        // The branch role may read the company-wide reference catalog once it
        // has training.read in any branch; the list still contains no branch
        // identifiers or employee data.
        try {
          for (final permission in const [
            'training.read', 'training.manage', 'training.review',
          ]) {
            await owner.execute(Sql.named('''
              INSERT INTO hr.role_permission(company_id,role_code,permission)
              VALUES(CAST(@company AS uuid),@role,@permission)
              ON CONFLICT DO NOTHING
            '''), parameters: {
              'company': company, 'role': branchRole, 'permission': permission,
            });
            final branchScopedList = await callSessionApi(
              'GET', basePath, token: branchToken,
            );
            expect(branchScopedList.status, 200);
            expect((branchScopedList.body as Map<String, dynamic>).keys.toSet(), {
              'instructors', 'capabilities',
            });
            expect((branchScopedList.body['capabilities'] as Map<String, dynamic>)
                .keys.toSet(), {
              'can_read', 'can_manage', 'can_review', 'can_export',
            });
            expect(branchScopedList.body['instructors'], [instructor]);
            expect(branchScopedList.body['capabilities'], {
              'can_read': true,
              'can_manage': false,
              'can_review': permission == 'training.review',
              'can_export': false,
            });
            await owner.execute(Sql.named('''
              DELETE FROM hr.role_permission
              WHERE company_id=CAST(@company AS uuid) AND role_code=@role
                AND permission=@permission
            '''), parameters: {
              'company': company, 'role': branchRole, 'permission': permission,
            });
          }
        } finally {
          await owner.execute(Sql.named('''
            DELETE FROM hr.role_permission
            WHERE company_id=CAST(@company AS uuid) AND role_code=@role
              AND permission IN ('training.read','training.manage','training.review')
          '''), parameters: {'company': company, 'role': branchRole});
        }

        final badQuery = await callSessionApi(
          'GET', '$basePath?provider_id=$provider&provider_id=$provider',
          token: managerToken,
        );
        expect(badQuery.status, 400);

        final changedBody = <String, dynamic>{
          ...instructorBody,
          'provider_id': null,
          'name_en': 'Updated Synthetic Instructor',
          'status': 'archived',
        };
        final updateOperation = operationId(62);
        final changed = await callSessionApi(
          'PATCH', '$basePath/$instructorId',
          token: managerToken,
          body: changedBody,
          headers: {'if-match': '1', 'x-operation-id': updateOperation},
        );
        expect(changed.status, 200);
        expect((changed.body as Map<String, dynamic>).keys.toSet(), {'instructor'});
        final changedInstructor = changed.body['instructor'] as Map<String, dynamic>;
        expect(changedInstructor.keys.toSet(), instructor.keys.toSet());
        expect(changedInstructor['provider_id'], isNull);
        expect(changedInstructor['name_en'], 'Updated Synthetic Instructor');
        expect(changedInstructor['status'], 'archived');
        expect(changedInstructor['version'], 2);

        final updateReplay = await callSessionApi(
          'PATCH', '$basePath/$instructorId',
          token: managerToken,
          body: changedBody,
          headers: {'if-match': '1', 'x-operation-id': updateOperation},
        );
        expect(updateReplay.status, 200);
        expect(updateReplay.body, changed.body);

        final stale = await callSessionApi(
          'PATCH', '$basePath/$instructorId',
          token: managerToken,
          body: {...changedBody, 'name_fr': 'Formateur mis à jour'},
          headers: {'if-match': '1', 'x-operation-id': operationId(63)},
        );
        expect(stale.status, 409);
        expect(stale.body, {'error': 'training_conflict'});

        final changedPayloadReplay = await callSessionApi(
          'PATCH', '$basePath/$instructorId',
          token: managerToken,
          body: {...changedBody, 'name_en': 'Different payload'},
          headers: {'if-match': '1', 'x-operation-id': updateOperation},
        );
        expect(changedPayloadReplay.status, 409);
        expect(changedPayloadReplay.body, {'error': 'training_conflict'});
        final instructorEvents = await owner.execute(Sql.named('''
          SELECT event_type,actor_id::text,resource_version
          FROM hr.training_event
          WHERE company_id=CAST(@company AS uuid)
            AND instructor_id=CAST(@instructor AS uuid)
          ORDER BY resource_version
        '''), parameters: {'company': company, 'instructor': instructorId});
        expect(instructorEvents, hasLength(2));
        expect(instructorEvents.map((row) => row[0]), [
          'instructor_created', 'instructor_changed',
        ]);
        expect(instructorEvents.map((row) => row[1]), [manager, manager]);
        expect(instructorEvents.map((row) => row[2]), [1, 2]);

        final deniedBefore = await owner.execute(Sql.named('''
          SELECT count(*) FROM hr.training_instructor
          WHERE company_id=CAST(@company AS uuid)
        '''), parameters: {'company': company});
        final deniedOperation = operationId(64);
        final deniedWrite = await callSessionApi(
          'POST', basePath,
          token: attendanceToken,
          body: {...instructorBody, 'name_en': 'Denied Synthetic Instructor'},
          headers: {'x-operation-id': deniedOperation},
        );
        expect(deniedWrite.status, 403);
        expect(deniedWrite.body, {'error': 'forbidden'});
        final deniedAfter = await owner.execute(Sql.named('''
          SELECT count(*) FROM hr.training_instructor
          WHERE company_id=CAST(@company AS uuid)
        '''), parameters: {'company': company});
        expect(deniedAfter.single.first, deniedBefore.single.first);
        final deniedReceipt = await owner.execute(Sql.named('''
          SELECT count(*) FROM hr.operation_receipt
          WHERE company_id=CAST(@company AS uuid) AND user_id=CAST(@actor AS uuid)
            AND operation_id=CAST(@operation AS uuid)
        '''), parameters: {
          'company': company, 'actor': attendanceActor,
          'operation': deniedOperation,
        });
        expect(deniedReceipt.single.first, 0);

        final noDelete = await callSessionApi(
          'DELETE', '$basePath/$instructorId', token: managerToken,
        );
        expect(noDelete.status, 405);
        expect(noDelete.body, {'error': 'method_not_allowed'});
      });

      test('session instructor assignment HTTP contract locks, versions, and rejects duplicates', () async {
        final catalogPath = '/v1/companies/$company/training/instructors';
        final sessionPath =
            '/v1/companies/$company/training/sessions/$sessionA/instructors';
        final activeInstructorBody = <String, dynamic>{
          'provider_id': provider,
          'name_ar': 'مدرب للجلسة',
          'name_en': 'Session Instructor',
          'name_fr': 'Formateur de session',
          'status': 'active',
        };
        final createdInstructor = await callSessionApi(
          'POST', catalogPath,
          token: managerToken,
          body: activeInstructorBody,
          headers: {'x-operation-id': operationId(70)},
        );
        expect(createdInstructor.status, 201);
        final instructor = createdInstructor.body['instructor']
            as Map<String, dynamic>;
        final instructorId = instructor['id'] as String;

        final initial = await callSessionApi(
          'GET', sessionPath, token: managerToken,
        );
        expect(initial.status, 200);
        expect((initial.body as Map<String, dynamic>).keys.toSet(), {
          'instructors', 'capabilities',
        });
        expect(initial.body['instructors'], isEmpty);
        expect(initial.body['capabilities'], {
          'can_read': true, 'can_manage': true, 'can_review': false,
        });
        final sessionBeforeAssignment = await owner.execute(Sql.named('''
          SELECT version FROM hr.training_session
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@session AS uuid)
        '''), parameters: {'company': company, 'session': sessionA});
        final eventCountBeforeAssignment = await owner.execute(Sql.named('''
          SELECT count(*) FROM hr.training_event
          WHERE company_id=CAST(@company AS uuid)
            AND session_id=CAST(@session AS uuid)
        '''), parameters: {'company': company, 'session': sessionA});
        final nextSessionVersion = (sessionBeforeAssignment.single.first as int) + 1;
        final nextSessionEventCount =
            (eventCountBeforeAssignment.single.first as int) + 1;

        final invalidBody = await callSessionApi(
          'POST', sessionPath,
          token: managerToken,
          body: {'instructor_id': instructorId, 'session_id': sessionA},
          headers: {'x-operation-id': operationId(71)},
        );
        expect(invalidBody.status, 400);
        expect(invalidBody.body, {'error': 'invalid_training_request'});

        final assignmentOperation = operationId(72);
        final assigned = await callSessionApi(
          'POST', sessionPath,
          token: managerToken,
          body: {'instructor_id': instructorId},
          headers: {'x-operation-id': assignmentOperation},
        );
        expect(assigned.status, 201);
        expect((assigned.body as Map<String, dynamic>).keys.toSet(), {'assignment'});
        expect(assigned.body['assignment'], {
          'session_id': sessionA,
          'instructor_id': instructorId,
          'session_version': nextSessionVersion,
        });

        final replay = await callSessionApi(
          'POST', sessionPath,
          token: managerToken,
          body: {'instructor_id': instructorId},
          headers: {'x-operation-id': assignmentOperation},
        );
        expect(replay.status, 201);
        expect(replay.body, assigned.body);

        final eventRows = await owner.execute(Sql.named('''
          SELECT event_type,actor_id::text,resource_version FROM hr.training_event
          WHERE company_id=CAST(@company AS uuid)
            AND session_id=CAST(@session AS uuid)
          ORDER BY resource_version DESC LIMIT 1
        '''), parameters: {'company': company, 'session': sessionA});
        final eventCountAfterAssignment = await owner.execute(Sql.named('''
          SELECT count(*) FROM hr.training_event
          WHERE company_id=CAST(@company AS uuid)
            AND session_id=CAST(@session AS uuid)
        '''), parameters: {'company': company, 'session': sessionA});
        expect(eventCountAfterAssignment.single.first, nextSessionEventCount);
        expect(eventRows.single[0], 'session_changed');
        expect(eventRows.single[1], manager);
        expect(eventRows.single[2], nextSessionVersion);

        final assignedList = await callSessionApi(
          'GET', sessionPath, token: managerToken,
        );
        expect(assignedList.body['instructors'], [
          {
            'id': instructorId,
            'provider_id': provider,
            'name_ar': 'مدرب للجلسة',
            'name_en': 'Session Instructor',
            'name_fr': 'Formateur de session',
            'status': 'active',
            'version': 1,
          },
        ]);

        await owner.execute(Sql.named('''
          INSERT INTO hr.role_permission(company_id,role_code,permission)
          VALUES(CAST(@company AS uuid),@role,'training.read')
          ON CONFLICT DO NOTHING
        '''), parameters: {'company': company, 'role': branchRole});
        try {
          final branchList = await callSessionApi(
            'GET', sessionPath, token: branchToken,
          );
          expect(branchList.status, 200);
          expect(branchList.body['instructors'], assignedList.body['instructors']);
          expect(branchList.body['capabilities'], {
            'can_read': true, 'can_manage': false, 'can_review': false,
          });
          final otherBranch = await callSessionApi(
            'GET',
            '/v1/companies/$company/training/sessions/$sessionB/instructors',
            token: branchToken,
          );
          expect(otherBranch.status, 403);
          expect(otherBranch.body, {'error': 'forbidden'});
        } finally {
          await owner.execute(Sql.named('''
            DELETE FROM hr.role_permission
            WHERE company_id=CAST(@company AS uuid) AND role_code=@role
              AND permission='training.read'
          '''), parameters: {'company': company, 'role': branchRole});
        }

        final duplicateOperation = operationId(73);
        final duplicate = await callSessionApi(
          'POST', sessionPath,
          token: managerToken,
          body: {'instructor_id': instructorId},
          headers: {'x-operation-id': duplicateOperation},
        );
        expect(duplicate.status, 409);
        expect(duplicate.body, {'error': 'training_conflict'});
        final duplicateReceipt = await owner.execute(Sql.named('''
          SELECT count(*) FROM hr.operation_receipt
          WHERE company_id=CAST(@company AS uuid) AND user_id=CAST(@actor AS uuid)
            AND operation_id=CAST(@operation AS uuid)
        '''), parameters: {
          'company': company, 'actor': manager, 'operation': duplicateOperation,
        });
        expect(duplicateReceipt.single.first, 0);

        final archived = await callSessionApi(
          'POST', catalogPath,
          token: managerToken,
          body: {...activeInstructorBody, 'name_en': 'Archived Session Instructor',
            'status': 'archived'},
          headers: {'x-operation-id': operationId(74)},
        );
        expect(archived.status, 201);
        final inactiveTarget = await callSessionApi(
          'POST', sessionPath,
          token: managerToken,
          body: {'instructor_id': archived.body['instructor']['id']},
          headers: {'x-operation-id': operationId(75)},
        );
        expect(inactiveTarget.status, 409);
        expect(inactiveTarget.body, {'error': 'training_conflict'});

        final deniedOperation = operationId(76);
        final deniedWrite = await callSessionApi(
          'POST', sessionPath,
          token: branchToken,
          body: {'instructor_id': instructorId},
          headers: {'x-operation-id': deniedOperation},
        );
        expect(deniedWrite.status, 403);
        expect(deniedWrite.body, {'error': 'forbidden'});
        final deniedReceipt = await owner.execute(Sql.named('''
          SELECT count(*) FROM hr.operation_receipt
          WHERE company_id=CAST(@company AS uuid) AND user_id=CAST(@actor AS uuid)
            AND operation_id=CAST(@operation AS uuid)
        '''), parameters: {
          'company': company, 'actor': branchActor, 'operation': deniedOperation,
        });
        expect(deniedReceipt.single.first, 0);

        final noDelete = await callSessionApi(
          'DELETE', sessionPath, token: managerToken,
        );
        expect(noDelete.status, 405);
        expect(noDelete.body, {'error': 'method_not_allowed'});
      });

      test('read, enroll, attendance, review, and manage remain separate', () async {
        final readerMutation = await asActor(readerActor, '''
          UPDATE hr.training_provider SET status='archived',version=version+1
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@provider AS uuid)
          RETURNING id
        ''', {'company': company, 'provider': provider});
        expect(readerMutation, isEmpty);

        final attendanceRegistrationMutation = await asActor(attendanceActor, '''
          UPDATE hr.training_registration SET status='confirmed',version=version+1
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@registration AS uuid)
          RETURNING id
        ''', {'company': company, 'registration': registrationA});
        expect(attendanceRegistrationMutation, isEmpty);

        final enrollReviewMutation = await asActor(enrollActor, '''
          UPDATE hr.training_result SET attendance_status='present',version=version+1
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@result AS uuid)
          RETURNING id
        ''', {'company': company, 'result': resultA});
        expect(enrollReviewMutation, isEmpty);

        final selfReviewCode = await sqlState(() => asActor(manager, '''
          UPDATE hr.training_result SET review_status='approved',reviewed_by=CAST(@actor AS uuid),
            reviewed_at=now(),version=version+1
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@result AS uuid)
        ''', {'company': company, 'result': resultA, 'actor': manager}));
        expect(selfReviewCode, '42501');

        final attendanceEdit = await asActor(attendanceActor, '''
          UPDATE hr.training_result SET attendance_status='present',version=version+1
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@result AS uuid)
          RETURNING version
        ''', {'company': company, 'result': resultA});
        expect(attendanceEdit.single.first, 2);

        await asActor(attendanceActor, '''
          INSERT INTO hr.training_event(company_id,result_id,actor_id,event_type,
            resource_version)
          VALUES(CAST(@company AS uuid),CAST(@result AS uuid),CAST(@actor AS uuid),
            'attendance_recorded',2)
        ''', {'company': company, 'result': resultA, 'actor': attendanceActor});
        expect(await sqlState(() => asActor(attendanceActor, '''
          INSERT INTO hr.training_event(company_id,result_id,actor_id,event_type,
            resource_version)
          VALUES(CAST(@company AS uuid),CAST(@result AS uuid),CAST(@actor AS uuid),
            'follow_up_changed',2)
        ''', {'company': company, 'result': resultA, 'actor': attendanceActor})), '23514');

        final secondAttendanceEdit = await asActor(dualActor, '''
          UPDATE hr.training_result SET completion_status='completed',version=version+1
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@result AS uuid)
          RETURNING version
        ''', {'company': company, 'result': resultA});
        expect(secondAttendanceEdit.single.first, 3);
        await asActor(dualActor, '''
          INSERT INTO hr.training_event(company_id,result_id,actor_id,event_type,
            resource_version)
          VALUES(CAST(@company AS uuid),CAST(@result AS uuid),CAST(@actor AS uuid),
            'attendance_recorded',3)
        ''', {'company': company, 'result': resultA, 'actor': dualActor});
        final latestEditorSelfReviewCode = await sqlState(() => asActor(dualActor, '''
          UPDATE hr.training_result SET review_status='approved',reviewed_by=CAST(@actor AS uuid),
            reviewed_at=now(),version=version+1
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@result AS uuid)
        ''', {'company': company, 'result': resultA, 'actor': dualActor}));
        expect(latestEditorSelfReviewCode, '42501');
        final originalCreatorAfterEditCode = await sqlState(() => asActor(manager, '''
          UPDATE hr.training_result SET review_status='approved',reviewed_by=CAST(@actor AS uuid),
            reviewed_at=now(),version=version+1
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@result AS uuid)
        ''', {'company': company, 'result': resultA, 'actor': manager}));
        expect(originalCreatorAfterEditCode, '42501');

        final review = await asActor(reviewActor, '''
          UPDATE hr.training_result SET review_status='approved',reviewed_by=CAST(@actor AS uuid),
            reviewed_at=TIMESTAMPTZ '2000-01-01T00:00:00Z',version=version+1
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@result AS uuid)
          RETURNING review_status,reviewed_by::text,version,reviewed_at::text
        ''', {'company': company, 'result': resultA, 'actor': reviewActor});
        expect(review.single[0], 'approved');
        expect(review.single[1], reviewActor);
        expect(review.single[2], 4);
        expect(DateTime.parse(review.single[3] as String).year, greaterThan(2000));
        await asActor(reviewActor, '''
          INSERT INTO hr.training_event(company_id,result_id,actor_id,event_type,
            resource_version)
          VALUES(CAST(@company AS uuid),CAST(@result AS uuid),CAST(@actor AS uuid),
            'result_reviewed',4)
        ''', {'company': company, 'result': resultA, 'actor': reviewActor});
        expect(await sqlState(() => asActor(reviewActor, '''
          INSERT INTO hr.training_event(company_id,result_id,actor_id,event_type,
            resource_version)
          VALUES(CAST(@company AS uuid),CAST(@result AS uuid),CAST(@actor AS uuid),
            'attendance_recorded',4)
        ''', {'company': company, 'result': resultA, 'actor': reviewActor})), '23514');
      });

      test('registration change is one-version and identity preserving', () async {
        final invalidInitialStateCode = await sqlState(() => asActor(enrollActor, '''
          INSERT INTO hr.training_registration(company_id,session_id,employee_id,
            branch_id_at_registration,status,created_by)
          VALUES(CAST(@company AS uuid),CAST(@session AS uuid),CAST(@employee AS uuid),
            CAST(@branch AS uuid),'confirmed',CAST(@actor AS uuid))
        ''', {
          'company': company,
          'session': sessionC,
          'employee': employeeA,
          'branch': branchA,
          'actor': enrollActor,
        }));
        expect(invalidInitialStateCode, '42501');

        final confirmed = await runtime.runTx((tx) async {
          await setActor(tx, enrollActor);
          final rows = await tx.execute(Sql.named('''
            UPDATE hr.training_registration SET status='confirmed',version=version+1
            WHERE company_id=CAST(@company AS uuid) AND id=CAST(@registration AS uuid)
            RETURNING status,version,employee_id::text,session_id::text
          '''), parameters: {'company': company, 'registration': registrationA});
          await tx.execute(Sql.named('''
            INSERT INTO hr.training_event(company_id,registration_id,actor_id,event_type,
              resource_version)
            VALUES(CAST(@company AS uuid),CAST(@registration AS uuid),CAST(@actor AS uuid),
              'registration_changed',2)
          '''), parameters: {
            'company': company,
            'registration': registrationA,
            'actor': enrollActor,
          });
          return rows;
        });
        expect(confirmed.single[0], 'confirmed');
        expect(confirmed.single[1], 2);
        expect(confirmed.single[2], employeeA);
        expect(confirmed.single[3], sessionA);

        final invalidTransitionCode = await sqlState(() => asActor(enrollActor, '''
          UPDATE hr.training_registration SET status='invited',version=version+1
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@registration AS uuid)
        ''', {'company': company, 'registration': registrationA}));
        expect(invalidTransitionCode, 'P0409');

        final identityRewriteCode = await sqlState(() => asActor(enrollActor, '''
          UPDATE hr.training_registration SET employee_id=CAST(@employee AS uuid),
            version=version+1
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@registration AS uuid)
        ''', {'company': company, 'registration': registrationA, 'employee': employeeB}));
        expect(identityRewriteCode, 'P0409');

        expect(await sqlState(() => asActor(enrollActor, '''
          INSERT INTO hr.training_event(company_id,registration_id,actor_id,event_type,
            resource_version)
          VALUES(CAST(@company AS uuid),CAST(@registration AS uuid),CAST(@actor AS uuid),
            'registration_invited',2)
        ''', {
          'company': company,
          'registration': registrationA,
          'actor': enrollActor,
        })), '23514');

        final unchanged = await asActor(manager, '''
          SELECT status,version,employee_id::text,session_id::text
          FROM hr.training_registration WHERE company_id=CAST(@company AS uuid)
            AND id=CAST(@registration AS uuid)
        ''', {'company': company, 'registration': registrationA});
        expect(unchanged.single[0], 'confirmed');
        expect(unchanged.single[1], 2);
        expect(unchanged.single[2], employeeA);
        expect(unchanged.single[3], sessionA);

        final registrationProgress = await runtime.runTx((tx) async {
          await setActor(tx, enrollActor);
          final accepted = await tx.execute(Sql.named('''
            UPDATE hr.training_registration SET status='registered',version=version+1
            WHERE company_id=CAST(@company AS uuid) AND id=CAST(@registration AS uuid)
            RETURNING status,version
          '''), parameters: {
            'company': company, 'registration': registrationC,
          });
          await tx.execute(Sql.named('''
            INSERT INTO hr.training_event(company_id,registration_id,actor_id,event_type,
              resource_version)
            VALUES(CAST(@company AS uuid),CAST(@registration AS uuid),CAST(@actor AS uuid),
              'registration_changed',2)
          '''), parameters: {
            'company': company,
            'registration': registrationC,
            'actor': enrollActor,
          });
          final confirmed = await tx.execute(Sql.named('''
            UPDATE hr.training_registration SET status='confirmed',version=version+1
            WHERE company_id=CAST(@company AS uuid) AND id=CAST(@registration AS uuid)
            RETURNING status,version
          '''), parameters: {
            'company': company, 'registration': registrationC,
          });
          await tx.execute(Sql.named('''
            INSERT INTO hr.training_event(company_id,registration_id,actor_id,event_type,
              resource_version)
            VALUES(CAST(@company AS uuid),CAST(@registration AS uuid),CAST(@actor AS uuid),
              'registration_changed',3)
          '''), parameters: {
            'company': company,
            'registration': registrationC,
            'actor': enrollActor,
          });
          return [accepted.single, confirmed.single];
        });
        expect(registrationProgress[0][0], 'registered');
        expect(registrationProgress[1][0], 'confirmed');

        final validResultInsert = await runtime.runTx((tx) async {
          await setActor(tx, attendanceActor);
          final inserted = await tx.execute(
            Sql.named('''
              INSERT INTO hr.training_result(company_id,session_id,employee_id,registration_id,
                attendance_status,completion_status,follow_up_status,review_status,created_by)
              VALUES(CAST(@company AS uuid),CAST(@session AS uuid),CAST(@employee AS uuid),
                CAST(@registration AS uuid),'not_recorded','pending','not_required','pending',
                CAST(@actor AS uuid)) RETURNING id::text
            '''),
            parameters: {
              'company': company,
              'session': sessionC,
              'employee': employeeA,
              'registration': registrationC,
              'actor': attendanceActor,
            },
          );
          resultC = inserted.single.first as String;
          await tx.execute(
            Sql.named('''
              INSERT INTO hr.training_event(company_id,result_id,actor_id,event_type,
                resource_version)
              VALUES(CAST(@company AS uuid),CAST(@result AS uuid),CAST(@actor AS uuid),
                'result_created',1)
            '''),
            parameters: {
              'company': company,
              'result': resultC,
              'actor': attendanceActor,
            },
          );
          return inserted;
        });
        expect(validResultInsert, hasLength(1));
        final invitedResultCode = await sqlState(() => asActor(attendanceActor, '''
          INSERT INTO hr.training_result(company_id,session_id,employee_id,registration_id,
            attendance_status,completion_status,follow_up_status,review_status,created_by)
          VALUES(CAST(@company AS uuid),CAST(@session AS uuid),CAST(@employee AS uuid),
            CAST(@registration AS uuid),'not_recorded','pending','not_required','pending',
            CAST(@actor AS uuid))
        ''', {
          'company': company,
          'session': sessionD,
          'employee': employeeB,
          'registration': registrationD,
          'actor': attendanceActor,
        }));
        expect(invitedResultCode, '42501');
      });

      test('event actor, target type, resource version, duplicate, and immutability are guarded', () async {
        Future<void> appendEvent({
          required String actor,
          required String eventActor,
          required String eventType,
          required int version,
        }) async {
          await asActor(actor, '''
            INSERT INTO hr.training_event(company_id,provider_id,actor_id,event_type,
              resource_version)
            VALUES(CAST(@company AS uuid),CAST(@provider AS uuid),CAST(@event_actor AS uuid),
              @type,@version)
          ''', {
            'company': company,
            'provider': provider,
            'event_actor': eventActor,
            'type': eventType,
            'version': version,
          });
        }

        final createdEvent = await owner.runTx((tx) async {
          await setActor(tx, manager);
          final eventProvider = (await tx.execute(Sql.named('''
            INSERT INTO hr.training_provider(company_id,name_ar,name_en,name_fr,
              status,created_by)
            VALUES(CAST(@company AS uuid),'مزود حدث','Event Provider',
              'Prestataire événement','active',CAST(@actor AS uuid)) RETURNING id::text
          '''), parameters: {'company': company, 'actor': manager})).single.first as String;
          return tx.execute(Sql.named('''
            INSERT INTO hr.training_event(company_id,provider_id,actor_id,event_type,
              resource_version,occurred_at)
            VALUES(CAST(@company AS uuid),CAST(@provider AS uuid),CAST(@actor AS uuid),
              'provider_created',1,'2000-01-01T00:00:00Z')
            RETURNING occurred_at::text
          '''), parameters: {
            'company': company,
            'provider': eventProvider,
            'actor': manager,
          });
        });
        expect(DateTime.parse(createdEvent.single.first as String).year, greaterThan(2000));
        expect(await sqlState(() => appendEvent(
          actor: manager, eventActor: manager,
          eventType: 'provider_created', version: 1,
        )), '23505');
        expect(await sqlState(() => appendEvent(
          actor: manager, eventActor: manager,
          eventType: 'provider_changed', version: 1,
        )), '23514');
        expect(await sqlState(() => appendEvent(
          actor: manager, eventActor: manager,
          eventType: 'provider_changed', version: 2,
        )), '23514');
        expect(await sqlState(() => appendEvent(
          actor: manager, eventActor: reviewActor,
          eventType: 'provider_created', version: 1,
        )), '42501');

        final updated = await runtime.runTx((tx) async {
          await setActor(tx, manager);
          final rows = await tx.execute(Sql.named('''
            UPDATE hr.training_provider SET name_en='Updated Synthetic Provider',version=2,
              updated_at=now() WHERE company_id=CAST(@company AS uuid)
              AND id=CAST(@provider AS uuid) RETURNING version
          '''), parameters: {'company': company, 'provider': provider});
          await tx.execute(Sql.named('''
            INSERT INTO hr.training_event(company_id,provider_id,actor_id,event_type,
              resource_version)
            VALUES(CAST(@company AS uuid),CAST(@provider AS uuid),CAST(@actor AS uuid),
              'provider_changed',2)
          '''), parameters: {
            'company': company, 'provider': provider, 'actor': manager,
          });
          return rows;
        });
        expect(updated.single.first, 2);

        final eventRewriteCode = await sqlState(() async {
          await owner.execute(Sql.named('''
            UPDATE hr.training_event SET occurred_at=now()
            WHERE company_id=CAST(@company AS uuid) AND provider_id=CAST(@provider AS uuid)
          '''), parameters: {'company': company, 'provider': provider});
        });
        expect(eventRewriteCode, isNotNull);
      });

      test('legacy training records and history are preserved without inferred links', () async {
        final before = await owner.execute(Sql.named('''
          SELECT status,version,session_result_id::text
          FROM hr.employee_training_record
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@legacy AS uuid)
        '''), parameters: {'company': company, 'legacy': legacyTraining});
        expect(before.single[0], 'completed');
        expect(before.single[1], 1);
        expect(before.single[2], isNull);

        final pendingResultLinkCode = await sqlState(() => asActor(manager, '''
          UPDATE hr.employee_training_record SET session_result_id=CAST(@result AS uuid),
            version=version+1
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@legacy AS uuid)
        ''', {'company': company, 'legacy': legacyTraining, 'result': resultC}));
        expect(pendingResultLinkCode, '42501');
        final approvedLink = await asActor(manager, '''
          UPDATE hr.employee_training_record SET session_result_id=CAST(@result AS uuid),
            version=version+1
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@legacy AS uuid)
          RETURNING status,version,session_result_id::text
        ''', {'company': company, 'legacy': legacyTraining, 'result': resultA});
        expect(approvedLink.single[0], 'completed');
        expect(approvedLink.single[1], 2);
        expect(approvedLink.single[2], resultA);

        final history = await owner.execute(Sql.named('''
          SELECT action,version,encode(payload_ciphertext,'hex')
          FROM hr.employee_training_history
          WHERE company_id=CAST(@company AS uuid) AND training_id=CAST(@legacy AS uuid)
        '''), parameters: {'company': company, 'legacy': legacyTraining});
        expect(history, hasLength(1));
        expect(history.single[0], 'recorded');
        expect(history.single[1], 1);
        expect((history.single[2] as String).length, 64);
        final historyCount = await owner.execute(Sql.named('''
          SELECT count(*) FROM hr.employee_training_history
          WHERE company_id=CAST(@company AS uuid) AND training_id=CAST(@legacy AS uuid)
        '''), parameters: {'company': company, 'legacy': legacyTraining});
        expect(historyCount.single.first, 1);
      });
    },
  );
}
