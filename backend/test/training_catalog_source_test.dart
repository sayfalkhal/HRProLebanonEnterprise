import 'dart:io';

import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

/// Source-only regression coverage for migration 117's training boundaries.
///
/// These cases use synthetic rows and the runtime role directly so RLS and
/// database guards are exercised without relying on a not-yet-frozen session
/// HTTP route contract. They remain NOT RUN until the owner authorizes testing.
void main() {
  final env = Platform.environment;
  final enabled = env['HRPRO_RUN_DB_TESTS'] == '1';
  group(
    'training catalog/session database source contract (NOT RUN)',
    skip: enabled ? false : 'Use the owner-authorized isolated DB test setup.',
    () {
      late Pool<void> owner;
      late Pool<void> runtime;
      late String company;
      late String branchA;
      late String branchB;
      late String employeeA;
      late String employeeB;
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
      late String branchActor;
      late String outsider;
      late String branchRole;
      final suffix = DateTime.now().microsecondsSinceEpoch.toRadixString(16);
      final createdUsers = <String>[];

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
      }

      setUpAll(() async {
        owner = open('hr_dev_owner', env['HRPRO_DB_OWNER_PASSWORD']!);
        runtime = open('hr_dev_api', env['HRPRO_DB_PASSWORD']!);
        company = (await owner.execute(
          "SELECT id::text FROM hr.company WHERE code='SYNTH_A'",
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
                name_fr,status,created_by)
              VALUES(CAST(@company AS uuid),CAST(@provider AS uuid),@code,
                'دورة اصطناعية','Synthetic Course','Formation synthétique','active',
                CAST(@actor AS uuid)) RETURNING id::text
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
      });

      tearDownAll(() async {
        await owner.runTx((tx) async {
          await tx.execute('SAVEPOINT training_test_cleanup');
          await tx.execute('ALTER TABLE hr.training_event DISABLE TRIGGER training_event_immutable');
          try {
            for (final statement in [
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
              'DELETE FROM hr.employee WHERE company_id=CAST(@company AS uuid) AND id IN (CAST(@employee AS uuid),CAST(@employee_b AS uuid))',
              'DELETE FROM hr.user_branch_role WHERE company_id=CAST(@company AS uuid) AND branch_id IN (CAST(@branch_a AS uuid),CAST(@branch_b AS uuid))',
              'DELETE FROM hr.branch WHERE company_id=CAST(@company AS uuid) AND id IN (CAST(@branch_a AS uuid),CAST(@branch_b AS uuid))',
            ]) {
              await tx.execute(Sql.named(statement), parameters: {
                'company': company,
                'employee': employeeA,
                'employee_b': employeeB,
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
        await runtime.close();
        await owner.close();
      });

      test('company, branch, and sensitive RLS isolate results by employee scope', () async {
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

        final confirmed = await asActor(enrollActor, '''
          UPDATE hr.training_registration SET status='confirmed',version=version+1
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@registration AS uuid)
          RETURNING status,version,employee_id::text,session_id::text
        ''', {'company': company, 'registration': registrationA});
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

        await asActor(enrollActor, '''
          INSERT INTO hr.training_event(company_id,registration_id,actor_id,event_type,
            resource_version)
          VALUES(CAST(@company AS uuid),CAST(@registration AS uuid),CAST(@actor AS uuid),
            'registration_changed',2)
        ''', {
          'company': company,
          'registration': registrationA,
          'actor': enrollActor,
        });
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

        final registrationAccepted = await asActor(enrollActor, '''
          UPDATE hr.training_registration SET status='registered',version=version+1
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@registration AS uuid)
          RETURNING status,version
        ''', {'company': company, 'registration': registrationC});
        expect(registrationAccepted.single[0], 'registered');
        final registrationConfirmed = await asActor(enrollActor, '''
          UPDATE hr.training_registration SET status='confirmed',version=version+1
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@registration AS uuid)
          RETURNING status,version
        ''', {'company': company, 'registration': registrationC});
        expect(registrationConfirmed.single[0], 'confirmed');

        final validResultInsert = await asActor(attendanceActor, '''
          INSERT INTO hr.training_result(company_id,session_id,employee_id,registration_id,
            attendance_status,completion_status,follow_up_status,review_status,created_by)
          VALUES(CAST(@company AS uuid),CAST(@session AS uuid),CAST(@employee AS uuid),
            CAST(@registration AS uuid),'not_recorded','pending','not_required','pending',
            CAST(@actor AS uuid)) RETURNING id::text
        ''', {
          'company': company,
          'session': sessionC,
          'employee': employeeA,
          'registration': registrationC,
          'actor': attendanceActor,
        });
        expect(validResultInsert, hasLength(1));
        resultC = validResultInsert.single.first as String;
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

        final createdEvent = await asActor(manager, '''
          INSERT INTO hr.training_event(company_id,provider_id,actor_id,event_type,
            resource_version,occurred_at)
          VALUES(CAST(@company AS uuid),CAST(@provider AS uuid),CAST(@actor AS uuid),
            'provider_created',1,'2000-01-01T00:00:00Z')
          RETURNING occurred_at::text
        ''', {'company': company, 'provider': provider, 'actor': manager});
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

        final updated = await asActor(manager, '''
          UPDATE hr.training_provider SET name_en='Updated Synthetic Provider',version=2,
            updated_at=now() WHERE company_id=CAST(@company AS uuid)
            AND id=CAST(@provider AS uuid) RETURNING version
        ''', {'company': company, 'provider': provider});
        expect(updated.single.first, 2);
        await appendEvent(
          actor: manager, eventActor: manager,
          eventType: 'provider_changed', version: 2,
        );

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
