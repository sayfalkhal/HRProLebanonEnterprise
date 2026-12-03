import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:hrpro_backend/src/application/idempotent_operations.dart';
import 'package:hrpro_backend/src/data/employee_work_schedules.dart';
import 'package:hrpro_backend/src/data/store.dart';
import 'package:hrpro_backend/src/infrastructure/api.dart';
import 'package:hrpro_backend/src/security/field_cipher.dart';
import 'package:hrpro_backend/src/security/passwords.dart';
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

void main() {
  final env = Platform.environment;
  final enabled = env['HRPRO_RUN_DB_TESTS'] == '1';
  group(
    'isolated PostgreSQL and HTTP API',
    skip: enabled ? false : 'Use tools/test-backend.ps1',
    () {
      late Pool<void> owner;
      late Pool<void> runtime;
      late HttpServer server;
      late HttpClient client;
      final suffix = randomBytes(
        8,
      ).map((b) => b.toRadixString(16).padLeft(2, '0')).join();
      final user = 'test_$suffix';
      final approverUser = 'approver_$suffix';
      final branchCode = 'T$suffix'.toUpperCase();
      final attendanceBranchCode = 'AT$suffix'.toUpperCase();
      const secret = 'purely synthetic credential for integration';
      final cipher = FieldCipher(List<int>.filled(32, 17));
      final employeeIds = <String>[];
      final extraBranchIds = <String>[];
      final extraForeignBranchIds = <(String company, String branch)>[];
      String? id;
      String? approverId;
      String? lastApproverSession;
      String? firstId;
      String? newCompanyId;

      setUpAll(() async {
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
          settings: PoolSettings(
            sslMode: SslMode.disable,
            maxConnectionCount: 3,
          ),
        );
        owner = open('hr_dev_owner', env['HRPRO_DB_OWNER_PASSWORD']!);
        runtime = open('hr_dev_api', env['HRPRO_DB_PASSWORD']!);
        final schema = await owner.execute(
          'SELECT count(*) FROM public.hr_schema_migration',
        );
        expect(schema.single[0], greaterThanOrEqualTo(2));
        final passwords = Passwords();
        final hash = await passwords.hash(secret);
        final fixture = await owner.runTx((tx) async {
          final inserted = await tx.execute(
            Sql.named('''
          INSERT INTO hr.app_user(username,password_hash) VALUES (@name,@hash) RETURNING id::text
        '''),
            parameters: {'name': user, 'hash': hash},
          );
          final actor = inserted.single[0] as String;
          final approverInserted = await tx.execute(
            Sql.named('''
          INSERT INTO hr.app_user(username,password_hash) VALUES (@name,@hash) RETURNING id::text
        '''),
            parameters: {'name': approverUser, 'hash': hash},
          );
          final approver = approverInserted.single[0] as String;
          final company = await tx.execute(
            "SELECT id::text FROM hr.company WHERE code='SYNTH_A'",
          );
          final companyId = company.single[0] as String;
          await tx.execute(
            Sql.named(
              "INSERT INTO hr.company_role(company_id,role_code,title) VALUES (CAST(@company AS uuid),'test_reader','Synthetic reader') ON CONFLICT DO NOTHING",
            ),
            parameters: {'company': companyId},
          );
          await tx.execute(
            Sql.named(
              "INSERT INTO hr.role_permission(company_id,role_code,permission) VALUES (CAST(@company AS uuid),'test_reader','company.read'),(CAST(@company AS uuid),'test_reader','branch.manage'),(CAST(@company AS uuid),'test_reader','organization.read'),(CAST(@company AS uuid),'test_reader','organization.manage'),(CAST(@company AS uuid),'test_reader','employee.read'),(CAST(@company AS uuid),'test_reader','employee.manage'),(CAST(@company AS uuid),'test_reader','employee.read_sensitive') ON CONFLICT DO NOTHING",
            ),
            parameters: {'company': companyId},
          );
          await tx.execute(
            Sql.named(
              "INSERT INTO hr.company_role(company_id,role_code,title) VALUES (CAST(@company AS uuid),'test_approver','Synthetic contract approver') ON CONFLICT DO NOTHING",
            ),
            parameters: {'company': companyId},
          );
          await tx.execute(
            Sql.named(
              "INSERT INTO hr.role_permission(company_id,role_code,permission) VALUES (CAST(@company AS uuid),'test_approver','company.read'),(CAST(@company AS uuid),'test_approver','employee.read'),(CAST(@company AS uuid),'test_approver','employee.read_sensitive'),(CAST(@company AS uuid),'test_approver','employee.manage'),(CAST(@company AS uuid),'test_approver','employee.contract.approve') ON CONFLICT DO NOTHING",
            ),
            parameters: {'company': companyId},
          );
          for (final statement in [
            'INSERT INTO hr.membership(company_id,user_id) VALUES (CAST(@company AS uuid),CAST(@user AS uuid))',
            "INSERT INTO hr.user_company_role(company_id,user_id,role_code) VALUES (CAST(@company AS uuid),CAST(@user AS uuid),'test_reader')",
          ]) {
            await tx.execute(
              Sql.named(statement),
              parameters: {'company': companyId, 'user': actor},
            );
          }
          for (final statement in [
            'INSERT INTO hr.membership(company_id,user_id) VALUES (CAST(@company AS uuid),CAST(@user AS uuid))',
            "INSERT INTO hr.user_company_role(company_id,user_id,role_code) VALUES (CAST(@company AS uuid),CAST(@user AS uuid),'test_approver')",
          ]) {
            await tx.execute(
              Sql.named(statement),
              parameters: {'company': companyId, 'user': approver},
            );
          }
          return (actor, companyId, approver);
        });
        (id, firstId, approverId) = fixture;
        client = HttpClient();
        server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        final api = Api(
          Store(runtime),
          passwords,
          await passwords.hash('synthetic unknown account fallback'),
          cipher,
        );
        server.listen(api.handle);
      });

      tearDownAll(() async {
        client.close(force: true);
        await server.close(force: true);
        await runtime.close();
        if (id case final String actor) {
          await owner.runTx((tx) async {
            for (final table in [
              'payroll_accounting_export',
              'payroll_run_correction',
              'payroll_run_income_tax_snapshot',
              'company_payroll_tax_fx_rate',
              'company_payroll_income_tax_policy',
              'company_nssf_deduction_policy',
              'payroll_run_payment',
              'payroll_run_approved_legal_deduction',
              'payroll_run_custom_deduction',
              'payroll_run_custom_earning',
              'payroll_run_incentive',
              'payroll_run_bonus',
              'payroll_run_commission',
              'payroll_run_attendance',
              'payroll_run_transition',
              'payroll_run_issue',
              'payroll_run_line',
              'payroll_run',
              'payroll_period',
              'attendance_night_window',
              'attendance_holiday_applicability_review',
              'attendance_company_holiday',
              'attendance_device_employee_mapping',
              'attendance_overtime_decision',
              'attendance_overtime_request',
              'attendance_correction_decision',
              'attendance_correction',
              'attendance_punch_assignment',
              'attendance_punch',
              'attendance_device_log',
              'attendance_employee_mapping',
              'attendance_device',
              'attendance_period_event',
              'attendance_period',
            ]) {
              await tx.execute(
                Sql.named(
                  'DELETE FROM hr.$table WHERE company_id=CAST(@company AS uuid)',
                ),
                parameters: {'company': firstId},
              );
            }
            await tx.execute(
              Sql.named(
                'DELETE FROM hr.contract_expiry_settings WHERE company_id=CAST(@company AS uuid)',
              ),
              parameters: {'company': firstId},
            );
            await tx.execute(
              Sql.named(
                'DELETE FROM hr.employee_contract_template WHERE company_id=CAST(@company AS uuid)',
              ),
              parameters: {'company': firstId},
            );
            for (final employeeId in employeeIds) {
              for (final table in [
                'employee_disciplinary_history',
                'employee_disciplinary_record',
                'employee_promotion',
                'employee_work_schedule_change',
                'employee_training_history',
                'employee_training_record',
                'employee_profile_photo',
                'employee_performance_history',
                'employee_performance_review',
                'employee_asset_history',
                'employee_asset',
                'employee_loan_history',
                'employee_loan',
                'employee_document_history',
                'employee_document',
                'employee_leave_history',
                'employee_leave',
                'employee_history',
                'employee_contract_revision',
                'employee_contract_approval_event',
                'employee_contract_history',
                'employee_contract',
                'employee_compensation',
                'employee_private',
                'employee_private_index',
              ]) {
                await tx.execute(
                  Sql.named(
                    'DELETE FROM hr.$table WHERE company_id=CAST(@company AS uuid) AND employee_id=CAST(@employee AS uuid)',
                  ),
                  parameters: {'company': firstId, 'employee': employeeId},
                );
              }
              await tx.execute(
                Sql.named(
                  'DELETE FROM hr.employee WHERE company_id=CAST(@company AS uuid) AND id=CAST(@employee AS uuid)',
                ),
                parameters: {'company': firstId, 'employee': employeeId},
              );
            }
            for (final branchId in extraBranchIds) {
              await tx.execute(
                Sql.named('DELETE FROM hr.branch WHERE company_id=CAST(@company AS uuid) AND id=CAST(@branch AS uuid)'),
                parameters: {'company': firstId, 'branch': branchId},
              );
            }
            for (final entry in extraForeignBranchIds) {
              await tx.execute(
                Sql.named('DELETE FROM hr.branch WHERE company_id=CAST(@company AS uuid) AND id=CAST(@branch AS uuid)'),
                parameters: {
                  'company': entry.company,
                  'branch': entry.branch,
                },
              );
            }
            await tx.execute(
              Sql.named("""
                DELETE FROM hr.organization_unit WHERE company_id=CAST(@company AS uuid)
                  AND code LIKE @pattern
              """),
              parameters: {
                'company': firstId,
                'pattern': '%${suffix.substring(0, 10).toUpperCase()}',
              },
            );
            await tx.execute(
              Sql.named(
                'DELETE FROM hr.branch WHERE company_id=CAST(@company AS uuid) AND code=@code',
              ),
              parameters: {
                'company': firstId,
                'code': 'AR${suffix.substring(0, 10).toUpperCase()}',
              },
            );
            await tx.execute(
              Sql.named(
                'DELETE FROM hr.branch WHERE code=@code AND company_id=CAST(@company AS uuid)',
              ),
              parameters: {
                'code': 'B${suffix.substring(0, 10).toUpperCase()}',
                'company': firstId,
              },
            );
            await tx.execute(
              Sql.named(
                'DELETE FROM hr.branch WHERE code=@code AND company_id=CAST(@company AS uuid)',
              ),
              parameters: {'code': branchCode, 'company': firstId},
            );
            await tx.execute(
              Sql.named(
                'DELETE FROM hr.branch WHERE code=@code AND company_id=CAST(@company AS uuid)',
              ),
              parameters: {'code': attendanceBranchCode, 'company': firstId},
            );
            for (final table in [
              'company_creator',
              'company_write_receipt',
              'operation_receipt',
              'audit_event',
              'session',
              'user_company_role',
              'permission_grant',
              'membership',
            ]) {
              await tx.execute(
                Sql.named(
                  'DELETE FROM hr.$table WHERE user_id=CAST(@id AS uuid)',
                ),
                parameters: {'id': actor},
              );
            }
            if (firstId != null) {
              await tx.execute(
                Sql.named('''
                  DELETE FROM hr.company_night_shift_allowance_policy
                  WHERE company_id=CAST(@company AS uuid)
                '''),
                parameters: {'company': firstId},
              );
              await tx.execute(
                Sql.named('''
                  DELETE FROM hr.company_absence_deduction_policy
                  WHERE company_id=CAST(@company AS uuid)
                '''),
                parameters: {'company': firstId},
              );
              await tx.execute(
                Sql.named('''
                  DELETE FROM hr.company_lateness_deduction_policy
                  WHERE company_id=CAST(@company AS uuid)
                '''),
                parameters: {'company': firstId},
              );
              await tx.execute(
                Sql.named('''
                  DELETE FROM hr.company_early_departure_deduction_policy
                  WHERE company_id=CAST(@company AS uuid)
                '''),
                parameters: {'company': firstId},
              );
            }
            if (newCompanyId != null) {
              for (final table in [
                'role_permission',
                'company_role',
                'company',
              ]) {
                final column = table == 'company' ? 'id' : 'company_id';
                await tx.execute(
                  Sql.named(
                    'DELETE FROM hr.$table WHERE $column=CAST(@id AS uuid)',
                  ),
                  parameters: {'id': newCompanyId},
                );
              }
            }
            final immutableAssignmentHistory = await tx.execute(
              Sql.named('''
                SELECT EXISTS(
                  SELECT 1 FROM hr.employee_job_title_assignment
                  WHERE created_by=CAST(@id AS uuid)
                ) OR EXISTS(
                  SELECT 1 FROM hr.employee_grade_assignment
                  WHERE created_by=CAST(@id AS uuid)
                ) OR EXISTS(
                  SELECT 1 FROM hr.employee_employment_type_assignment
                  WHERE created_by=CAST(@id AS uuid)
                )
              '''),
              parameters: {'id': actor},
            );
            // Title, grade, and employment-type assignments retain an immutable
            // FK to their creator. Keep that synthetic account until the
            // isolated database is dropped rather than weakening history.
            if (immutableAssignmentHistory.single[0] != true) {
              await tx.execute(
                Sql.named('DELETE FROM hr.app_user WHERE id=CAST(@id AS uuid)'),
                parameters: {'id': actor},
              );
            }
            if (approverId != null) {
              for (final table in [
                'operation_receipt',
                'audit_event',
                'session',
                'user_company_role',
                'permission_grant',
                'membership',
              ]) {
                await tx.execute(
                  Sql.named(
                    'DELETE FROM hr.$table WHERE user_id=CAST(@id AS uuid)',
                  ),
                  parameters: {'id': approverId},
                );
              }
              await tx.execute(
                Sql.named('DELETE FROM hr.app_user WHERE id=CAST(@id AS uuid)'),
                parameters: {'id': approverId},
              );
            }
          });
        }
        await owner.close();
      });

      Future<({int status, dynamic body})> call(
        String method,
        String path, {
        Object? body,
        String? token,
        Map<String, String> headers = const {},
      }) async {
        final authority = '127.0.0.1:${server.port}';
        final req = await client.openUrl(
          method,
          path.contains('?')
              ? Uri.parse('http://$authority$path')
              : Uri.http(authority, path),
        );
        if (token != null) req.headers.set('authorization', 'Bearer $token');
        headers.forEach(req.headers.set);
        if (body != null) {
          req.headers.contentType = ContentType.json;
          req.write(jsonEncode(body));
        }
        final response = await req.close();
        final content = await response.transform(utf8.decoder).join();
        return (
          status: response.statusCode,
          body: content.isEmpty ? null : jsonDecode(content),
        );
      }

      Future<String> loginApprover() async {
        final response = await call(
          'POST',
          '/v1/session',
          body: {'username': approverUser, 'password': secret},
        );
        expect(response.status, 201);
        final token = response.body['token'] as String;
        expect(await Store(runtime).sessionUser(token), approverId);
        final permission = await owner.runTx((tx) async {
          await tx.execute(
            Sql.named("SELECT set_config('hr.actor_id',@actor,true)"),
            parameters: {'actor': approverId},
          );
          return tx.execute(
            Sql.named(
              "SELECT hr.can_access(CAST(@company AS uuid),'employee.contract.approve')",
            ),
            parameters: {'company': firstId},
          );
        });
        expect(permission.single[0], isTrue);
        lastApproverSession = token;
        return token;
      }

      test(
        'owner sees both companies, runtime has no default scope or audit write-back',
        () async {
          expect(
            await owner.execute(
              'SELECT id FROM hr.company WHERE code LIKE \'SYNTH_%\'',
            ),
            hasLength(2),
          );
          expect(await runtime.execute('SELECT id FROM hr.company'), isEmpty);
          final permissions = await runtime.execute("""
        SELECT has_table_privilege(current_user,'hr.audit_event','UPDATE'),
               has_table_privilege(current_user,'hr.audit_event','DELETE')
      """);
          expect(permissions.single.toList(), [false, false]);
        },
      );

      test(
        'runtime audit events reject mutation and mismatched actor or company inserts',
        () async {
          final companyB = (await owner.execute(
            "SELECT id::text FROM hr.company WHERE code='SYNTH_B'",
          )).single.first as String;
          final inserted = await runtime.runTx((tx) async {
            await tx.execute(
              Sql.named("SELECT set_config('hr.actor_id',@actor,true)"),
              parameters: {'actor': id},
            );
            return tx.execute(
              Sql.named('''
                INSERT INTO hr.audit_event(company_id,user_id,action)
                VALUES(CAST(@company AS uuid),CAST(@actor AS uuid),
                  'test.audit_immutability_guard')
                RETURNING id
              '''),
              parameters: {'company': firstId, 'actor': id},
            );
          });
          final eventId = inserted.single.first as int;

          Future<void> expectAuditPermissionDenied(
            Future<void> Function() attempt,
          ) async {
            await expectLater(
              attempt(),
              throwsA(
                isA<ServerException>().having(
                  (error) => error.code,
                  'code',
                  '42501',
                ),
              ),
            );
          }

          Future<void> withActor(
            Future<void> Function(dynamic tx) action,
          ) => runtime.runTx((tx) async {
            await tx.execute(
              Sql.named("SELECT set_config('hr.actor_id',@actor,true)"),
              parameters: {'actor': id},
            );
            await action(tx);
          });

          await expectAuditPermissionDenied(() => withActor((tx) async {
            await tx.execute(
              Sql.named('''
                UPDATE hr.audit_event SET action='test.audit_mutated'
                WHERE id=@event
              '''),
              parameters: {'event': eventId},
            );
          }));
          await expectAuditPermissionDenied(() => withActor((tx) async {
            await tx.execute(
              Sql.named('DELETE FROM hr.audit_event WHERE id=@event'),
              parameters: {'event': eventId},
            );
          }));
          await expectAuditPermissionDenied(() => withActor((tx) async {
            await tx.execute(
              Sql.named('''
                INSERT INTO hr.audit_event(company_id,user_id,action)
                VALUES(CAST(@company AS uuid),CAST(@spoofed AS uuid),
                  'test.audit_spoofed_actor')
              '''),
              parameters: {
                'company': firstId,
                'spoofed': approverId,
              },
            );
          }));
          await expectAuditPermissionDenied(() => withActor((tx) async {
            await tx.execute(
              Sql.named('''
                INSERT INTO hr.audit_event(company_id,user_id,action)
                VALUES(CAST(@company AS uuid),CAST(@actor AS uuid),
                  'test.audit_nonmember_company')
              '''),
              parameters: {'company': companyB, 'actor': id},
            );
          }));

          final unchanged = await owner.execute(
            Sql.named('''
              SELECT action FROM hr.audit_event
              WHERE id=@event AND company_id=CAST(@company AS uuid)
                AND user_id=CAST(@actor AS uuid)
            '''),
            parameters: {
              'event': eventId,
              'company': firstId,
              'actor': id,
            },
          );
          expect(unchanged.map((row) => row[0]), [
            'test.audit_immutability_guard',
          ]);
        },
      );

      test(
        'authenticated company list is scoped and logout invalidates session',
        () async {
          expect((await call('GET', '/healthz')).status, 200);
          expect((await call('GET', '/v1/companies')).status, 401);
          expect(
            (await call(
              'POST',
              '/v1/session',
              body: {'username': user, 'password': 'wrong password'},
            )).status,
            401,
          );
          final login = await call(
            'POST',
            '/v1/session',
            body: {'username': user, 'password': secret},
          );
          expect(login.status, 201);
          final token = login.body['token'] as String;
          final listing = await call('GET', '/v1/companies', token: token);
          expect(listing.status, 200);
          final companies = listing.body['companies'] as List;
          expect(companies, hasLength(1));
          expect(companies.single['id'], firstId);
          expect(companies.single['name_ar'], 'شركة تدريب ألف');
          expect(await runtime.execute('SELECT id FROM hr.company'), isEmpty);
          expect(
            (await call('DELETE', '/v1/session', token: token)).status,
            204,
          );
          expect(
            (await call('GET', '/v1/companies', token: token)).status,
            401,
          );
          final events = await owner.execute(
            Sql.named(
              'SELECT action FROM hr.audit_event WHERE user_id=CAST(@id AS uuid) ORDER BY id',
            ),
            parameters: {'id': id},
          );
          expect(events.map((row) => row[0]), ['auth.login', 'auth.logout']);
        },
      );

      Map<String, dynamic> bulkCreateRow({
        required String operationId,
        required String employeeNo,
        String? branchId,
      }) => {
        'operation_id': operationId,
        'employee_no': employeeNo,
        'hire_date': '2026-01-15',
        if (branchId != null) 'branch_id': branchId,
        'personal': {'name_ar': 'موظف اصطناعي'},
      };

      test(
        'bulk create linearizes before a concurrent branch-role revocation',
        () async {
          final company = firstId!;
          final targetHash = (await owner.execute(
            Sql.named(
              'SELECT password_hash FROM hr.app_user WHERE id=CAST(@id AS uuid)',
            ),
            parameters: {'id': id},
          )).single.first as String;
          final branchActorName = 'batch_revoke_$suffix';
          final branchActor = (await owner.execute(
            Sql.named('''
              INSERT INTO hr.app_user(username,password_hash)
              VALUES(@username,@hash) RETURNING id::text
            '''),
            parameters: {'username': branchActorName, 'hash': targetHash},
          )).single.first as String;
          final branchRole = 'batch_scope_$suffix';
          final managerRole = 'batch_revoke_manager_$suffix';
          final branchCode = 'BRV${suffix.substring(0, 8).toUpperCase()}';
          final branch = (await owner.execute(
            Sql.named('''
              INSERT INTO hr.branch(company_id,code,name_ar,name_en,name_fr)
              VALUES(CAST(@company AS uuid),@code,'فرع سباق','Race Branch','Succursale course')
              RETURNING id::text
            '''),
            parameters: {'company': company, 'code': branchCode},
          )).single.first as String;
          extraBranchIds.add(branch);

          await owner.runTx((tx) async {
            await tx.execute(
              Sql.named('''
                INSERT INTO hr.company_role(company_id,role_code,title)
                VALUES(CAST(@company AS uuid),@role,'Synthetic batch branch role'),
                  (CAST(@company AS uuid),@manager,'Synthetic revocation manager')
              '''),
              parameters: {
                'company': company,
                'role': branchRole,
                'manager': managerRole,
              },
            );
            await tx.execute(
              Sql.named('''
                INSERT INTO hr.role_permission(company_id,role_code,permission)
                VALUES(CAST(@company AS uuid),@role,'employee.manage'),
                  (CAST(@company AS uuid),@role,'employee.read_sensitive'),
                  (CAST(@company AS uuid),@manager,'company.manage')
              '''),
              parameters: {
                'company': company,
                'role': branchRole,
                'manager': managerRole,
              },
            );
            await tx.execute(
              Sql.named('''
                INSERT INTO hr.membership(company_id,user_id)
                VALUES(CAST(@company AS uuid),CAST(@actor AS uuid))
              '''),
              parameters: {'company': company, 'actor': branchActor},
            );
            await tx.execute(
              Sql.named('''
                INSERT INTO hr.user_branch_role(company_id,branch_id,user_id,role_code,created_by)
                VALUES(CAST(@company AS uuid),CAST(@branch AS uuid),
                  CAST(@actor AS uuid),@role,CAST(@manager AS uuid))
              '''),
              parameters: {
                'company': company,
                'branch': branch,
                'actor': branchActor,
                'role': branchRole,
                'manager': id,
              },
            );
            await tx.execute(
              Sql.named('''
                INSERT INTO hr.user_company_role(company_id,user_id,role_code)
                VALUES(CAST(@company AS uuid),CAST(@manager_user AS uuid),@role)
              '''),
              parameters: {'company': company, 'manager_user': id, 'role': managerRole},
            );
          });

          Completer<void>? releaseHolder;
          Future<void>? holderTransaction;
          Future<({int status, dynamic body})>? batchRequest;
          Future<({int status, dynamic body})>? revokeRequest;
          var employeeId = '';
          const operation = '46700000-0000-4000-a000-000000000001';
          const revokeOperation = '46700000-0000-4000-a000-000000000002';
          final employeeNo = 'RV${suffix.substring(0, 10).toUpperCase()}';
          try {
            final actorLogin = await call(
              'POST',
              '/v1/session',
              body: {'username': branchActorName, 'password': secret},
            );
            expect(actorLogin.status, 201);
            final actorToken = actorLogin.body['token'] as String;
            final managerLogin = await call(
              'POST',
              '/v1/session',
              body: {'username': user, 'password': secret},
            );
            expect(managerLogin.status, 201);
            final managerToken = managerLogin.body['token'] as String;

            final holderReady = Completer<int>();
            releaseHolder = Completer<void>();
            holderTransaction = owner.runTx((tx) async {
              final pid = (await tx.execute('SELECT pg_backend_pid()'))
                  .single.first as int;
              await tx.execute(
                Sql.named('''
                  SELECT 1 FROM hr.user_branch_role
                  WHERE company_id=CAST(@company AS uuid)
                    AND branch_id=CAST(@branch AS uuid)
                    AND user_id=CAST(@actor AS uuid)
                  FOR UPDATE
                '''),
                parameters: {
                  'company': company,
                  'branch': branch,
                  'actor': branchActor,
                },
              );
              holderReady.complete(pid);
              await releaseHolder!.future;
            });
            final holderPid = await holderReady.future;

            batchRequest = call(
              'POST',
              '/v1/companies/$company/employees/bulk',
              token: actorToken,
              body: {
                'mode': 'create',
                'rows': [
                  bulkCreateRow(
                    operationId: operation,
                    employeeNo: employeeNo,
                    branchId: branch,
                  ),
                ],
              },
            );

            Future<List<Map<String, dynamic>>> apiLockSnapshot() async {
              final rows = await owner.execute('''
                SELECT a.pid,
                  pg_blocking_pids(a.pid) AS blockers,
                  count(l.*) FILTER (WHERE l.locktype='advisory' AND l.granted
                    AND l.mode='ShareLock')::int AS shared_advisory_locks,
                  COALESCE(bool_or(l.locktype='advisory' AND NOT l.granted),false)
                    AS waiting_on_advisory
                FROM pg_stat_activity a
                LEFT JOIN pg_locks l ON l.pid=a.pid
                WHERE a.usename='hr_dev_api' AND a.datname=current_database()
                  AND a.state='active'
                GROUP BY a.pid
              ''');
              return rows.map((row) => row.toColumnMap()).toList();
            }

            Future<Map<String, dynamic>> waitForApiLockState(
              bool Function(Map<String, dynamic>) matches,
            ) async {
              final deadline = DateTime.now().add(const Duration(seconds: 10));
              while (DateTime.now().isBefore(deadline)) {
                for (final row in await apiLockSnapshot()) {
                  if (matches(row)) return row;
                }
                await Future<void>.delayed(const Duration(milliseconds: 10));
              }
              throw StateError('Timed out observing the expected PostgreSQL lock wait.');
            }

            final batchLock = await waitForApiLockState((row) {
              final blockers = (row['blockers'] as List).cast<int>();
              return blockers.contains(holderPid) &&
                  (row['shared_advisory_locks'] as int) >= 2;
            });
            final batchPid = batchLock['pid'] as int;

            revokeRequest = call(
              'PUT',
              '/v1/companies/$company/branches/$branch/members/$branchActor/roles',
              token: managerToken,
              body: {'roles': <String>[]},
              headers: {
                'if-match': '1',
                'x-operation-id': revokeOperation,
              },
            );
            await waitForApiLockState((row) {
              final blockers = (row['blockers'] as List).cast<int>();
              return (row['pid'] as int) != batchPid &&
                  blockers.contains(batchPid) &&
                  row['waiting_on_advisory'] == true;
            });

            releaseHolder.complete();
            final batch = await batchRequest!;
            final revoke = await revokeRequest!;
            await holderTransaction!;
            expect(batch.status, 200);
            final result = (batch.body['results'] as List).single
                as Map<String, dynamic>;
            expect(result['status'], 'created');
            employeeId = result['employee_id'] as String;
            expect(revoke.status, 200);
            expect(revoke.body['roles'], isEmpty);
            expect(revoke.body['version'], 2);

            final effects = await owner.execute(
              Sql.named('''
                SELECT
                  (SELECT count(*) FROM hr.employee
                   WHERE company_id=CAST(@company AS uuid) AND id=CAST(@employee AS uuid)
                     AND employee_no=@employee_no AND branch_id=CAST(@branch AS uuid))::int,
                  (SELECT count(*) FROM hr.employee_history
                   WHERE company_id=CAST(@company AS uuid) AND employee_id=CAST(@employee AS uuid)
                     AND action='created')::int,
                  (SELECT count(*) FROM hr.audit_event
                   WHERE company_id=CAST(@company AS uuid) AND resource_id=CAST(@employee AS uuid)
                     AND action='employee.created')::int,
                  (SELECT count(*) FROM hr.operation_receipt
                   WHERE company_id=CAST(@company AS uuid) AND user_id=CAST(@actor AS uuid)
                     AND operation_id=CAST(@operation AS uuid))::int,
                  (SELECT count(*) FROM hr.user_branch_role
                   WHERE company_id=CAST(@company AS uuid) AND branch_id=CAST(@branch AS uuid)
                     AND user_id=CAST(@actor AS uuid))::int
              '''),
              parameters: {
                'company': company,
                'employee': employeeId,
                'employee_no': employeeNo,
                'branch': branch,
                'actor': branchActor,
                'operation': operation,
              },
            );
            expect(effects.single.toList(), [1, 1, 1, 1, 0]);
          } finally {
            if (releaseHolder != null && !releaseHolder.isCompleted) {
              releaseHolder.complete();
            }
            if (holderTransaction != null) await holderTransaction!;
            if (batchRequest != null) {
              try {
                await batchRequest!.timeout(const Duration(seconds: 10));
              } catch (_) {}
            }
            if (revokeRequest != null) {
              try {
                await revokeRequest!.timeout(const Duration(seconds: 10));
              } catch (_) {}
            }
            await owner.runTx((tx) async {
              final createdRows = await tx.execute(
                Sql.named('''
                  SELECT id::text FROM hr.employee
                  WHERE company_id=CAST(@company AS uuid) AND employee_no=@employee_no
                '''),
                parameters: {'company': company, 'employee_no': employeeNo},
              );
              final createdIds = createdRows.map((row) => row.first as String).toList();
              employeeIds.addAll(createdIds);
              for (final employee in createdIds) {
                for (final table in [
                  'employee_private_index',
                  'employee_private',
                  'employee_history',
                ]) {
                  await tx.execute(
                    Sql.named('''
                      DELETE FROM hr.$table
                      WHERE company_id=CAST(@company AS uuid)
                        AND employee_id=CAST(@employee AS uuid)
                    '''),
                    parameters: {'company': company, 'employee': employee},
                  );
                }
                await tx.execute(
                  Sql.named('''
                    DELETE FROM hr.audit_event
                    WHERE company_id=CAST(@company AS uuid)
                      AND resource_id=CAST(@employee AS uuid)
                  '''),
                  parameters: {'company': company, 'employee': employee},
                );
                await tx.execute(
                  Sql.named('''
                    DELETE FROM hr.employee
                    WHERE company_id=CAST(@company AS uuid) AND id=CAST(@employee AS uuid)
                  '''),
                  parameters: {'company': company, 'employee': employee},
                );
              }
              await tx.execute(
                Sql.named('''
                  DELETE FROM hr.operation_receipt
                  WHERE company_id=CAST(@company AS uuid) AND user_id=CAST(@actor AS uuid)
                    AND operation_id=CAST(@operation AS uuid)
                '''),
                parameters: {
                  'company': company,
                  'actor': branchActor,
                  'operation': operation,
                },
              );
              await tx.execute(
                Sql.named('''
                  DELETE FROM hr.operation_receipt
                  WHERE company_id=CAST(@company AS uuid) AND user_id=CAST(@manager AS uuid)
                    AND operation_id=CAST(@operation AS uuid)
                '''),
                parameters: {
                  'company': company,
                  'manager': id,
                  'operation': revokeOperation,
                },
              );
              await tx.execute(
                Sql.named('''
                  DELETE FROM hr.audit_event
                  WHERE company_id=CAST(@company AS uuid)
                    AND user_id=CAST(@manager AS uuid)
                    AND action='branch.member.roles_changed'
                    AND resource_id=CAST(@actor AS uuid)
                '''),
                parameters: {'company': company, 'manager': id, 'actor': branchActor},
              );
              for (final table in [
                'audit_event',
                'session',
                'user_branch_role',
                'user_branch_role_version',
                'user_company_role',
                'membership',
              ]) {
                await tx.execute(
                  Sql.named('DELETE FROM hr.$table WHERE user_id=CAST(@actor AS uuid)'),
                  parameters: {'actor': branchActor},
                );
              }
              await tx.execute(
                Sql.named('''
                  DELETE FROM hr.role_permission
                  WHERE company_id=CAST(@company AS uuid) AND role_code IN (@role,@manager)
                '''),
                parameters: {'company': company, 'role': branchRole, 'manager': managerRole},
              );
              await tx.execute(
                Sql.named('''
                  DELETE FROM hr.user_company_role
                  WHERE company_id=CAST(@company AS uuid) AND user_id=CAST(@manager AS uuid)
                    AND role_code=@role
                '''),
                parameters: {'company': company, 'manager': id, 'role': managerRole},
              );
              await tx.execute(
                Sql.named('''
                  DELETE FROM hr.company_role
                  WHERE company_id=CAST(@company AS uuid) AND role_code IN (@role,@manager)
                '''),
                parameters: {'company': company, 'role': branchRole, 'manager': managerRole},
              );
              await tx.execute(
                Sql.named('DELETE FROM hr.app_user WHERE id=CAST(@actor AS uuid)'),
                parameters: {'actor': branchActor},
              );
            });
          }
        },
      );

      test(
        'bulk employee authorization preflight rejects a mixed-scope request without writes or scope disclosure',
        () async {
          final login = await call(
            'POST',
            '/v1/session',
            body: {'username': user, 'password': secret},
          );
          final token = login.body['token'] as String;
          final foreignCompany = (await owner.execute(
            "SELECT id::text FROM hr.company WHERE code='SYNTH_B'",
          )).single.first as String;
          final foreignBranch = (await owner.execute(
            Sql.named('''
              INSERT INTO hr.branch(company_id,code,name_ar,name_en,name_fr)
              VALUES(CAST(@company AS uuid),@code,'فرع اختبار خارجي','Synthetic foreign branch','Succursale externe')
              RETURNING id::text
            '''),
            parameters: {
              'company': foreignCompany,
              'code': 'XB${suffix.substring(0, 10).toUpperCase()}',
            },
          )).single.first as String;
          extraForeignBranchIds.add((foreignCompany, foreignBranch));
          const operationPrefix = '46100000-0000-4000-a000-';
          final operationPattern = '$operationPrefix%';
          final marker = 'BM${suffix.substring(0, 10).toUpperCase()}';
          final auditBefore = await owner.execute(
            Sql.named('''
              SELECT count(*)::int FROM hr.audit_event
              WHERE company_id=CAST(@company AS uuid) AND user_id=CAST(@actor AS uuid)
                AND action='employee.created'
            '''),
            parameters: {'company': firstId, 'actor': id},
          );
          final response = await call(
            'POST',
            '/v1/companies/$firstId/employees/bulk',
            token: token,
            body: {
              'mode': 'create',
              'rows': [
                bulkCreateRow(
                  operationId: '${operationPrefix}000000000001',
                  employeeNo: '${marker}01',
                ),
                bulkCreateRow(
                  operationId: '${operationPrefix}000000000002',
                  employeeNo: '${marker}02',
                  branchId: foreignBranch,
                ),
              ],
            },
          );

          expect(response.status, 403);
          expect(response.body, {'error': 'forbidden'});
          expect(jsonEncode(response.body), isNot(contains(foreignBranch)));
          expect(jsonEncode(response.body), isNot(contains('row_index')));
          final noEmployees = await owner.execute(
            Sql.named('''
              SELECT count(*)::int FROM hr.employee
              WHERE company_id=CAST(@company AS uuid) AND employee_no LIKE @pattern
            '''),
            parameters: {'company': firstId, 'pattern': '$marker%'},
          );
          expect(noEmployees.single.first, 0);
          final noHistory = await owner.execute(
            Sql.named('''
              SELECT count(*)::int FROM hr.employee_history
              WHERE company_id=CAST(@company AS uuid) AND action='created'
                AND employee_id IN (
                  SELECT id FROM hr.employee WHERE employee_no LIKE @pattern
                )
            '''),
            parameters: {'company': firstId, 'pattern': '$marker%'},
          );
          expect(noHistory.single.first, 0);
          final auditAfter = await owner.execute(
            Sql.named('''
              SELECT count(*)::int FROM hr.audit_event
              WHERE company_id=CAST(@company AS uuid) AND user_id=CAST(@actor AS uuid)
                AND action='employee.created'
            '''),
            parameters: {'company': firstId, 'actor': id},
          );
          expect(auditAfter.single.first, auditBefore.single.first);
          final noReceipts = await owner.execute(
            Sql.named('''
              SELECT count(*)::int FROM hr.operation_receipt
              WHERE company_id=CAST(@company AS uuid) AND user_id=CAST(@actor AS uuid)
                AND operation_id::text LIKE @pattern
            '''),
            parameters: {
              'company': firstId,
              'actor': id,
              'pattern': operationPattern,
            },
          );
          expect(noReceipts.single.first, 0);
        },
      );

      test(
        'bulk employee authorization preflight rejects a same-company out-of-branch row without writes',
        () async {
          final login = await call(
            'POST',
            '/v1/session',
            body: {'username': user, 'password': secret},
          );
          final token = login.body['token'] as String;
          final branches = await owner.execute(
            Sql.named('''
              INSERT INTO hr.branch(company_id,code,name_ar,name_en,name_fr)
              VALUES(CAST(@company AS uuid),@branch_a,'فرع نطاق ألف','Bulk Scope A','Périmètre A'),
                (CAST(@company AS uuid),@branch_b,'فرع نطاق باء','Bulk Scope B','Périmètre B')
              RETURNING id::text,code
            '''),
            parameters: {
              'company': firstId,
              'branch_a': 'BSA${suffix.substring(0, 8).toUpperCase()}',
              'branch_b': 'BSB${suffix.substring(0, 8).toUpperCase()}',
            },
          );
          final branchA = branches[0][0] as String;
          final branchB = branches[1][0] as String;
          extraBranchIds.addAll([branchA, branchB]);
          final role = 'bulk_scope_$suffix';
          await owner.runTx((tx) async {
            await tx.execute(
              Sql.named('''
                DELETE FROM hr.user_company_role
                WHERE company_id=CAST(@company AS uuid) AND user_id=CAST(@actor AS uuid)
              '''),
              parameters: {'company': firstId, 'actor': id},
            );
            await tx.execute(
              Sql.named('''
                INSERT INTO hr.company_role(company_id,role_code,title)
                VALUES(CAST(@company AS uuid),@role,'Synthetic bulk branch scope')
              '''),
              parameters: {'company': firstId, 'role': role},
            );
            await tx.execute(
              Sql.named('''
                INSERT INTO hr.role_permission(company_id,role_code,permission)
                VALUES(CAST(@company AS uuid),@role,'employee.read'),
                  (CAST(@company AS uuid),@role,'employee.manage'),
                  (CAST(@company AS uuid),@role,'employee.read_sensitive')
              '''),
              parameters: {'company': firstId, 'role': role},
            );
            await tx.execute(
              Sql.named('''
                INSERT INTO hr.user_branch_role(company_id,branch_id,user_id,role_code,created_by)
                VALUES(CAST(@company AS uuid),CAST(@branch AS uuid),CAST(@actor AS uuid),@role,CAST(@actor AS uuid))
              '''),
              parameters: {
                'company': firstId,
                'branch': branchA,
                'actor': id,
                'role': role,
              },
            );
          });

          try {
            const operationPrefix = '46400000-0000-4000-a000-';
            final marker = 'BS${suffix.substring(0, 10).toUpperCase()}';
            final auditBefore = await owner.execute(
              Sql.named('''
                SELECT count(*)::int FROM hr.audit_event
                WHERE company_id=CAST(@company AS uuid) AND user_id=CAST(@actor AS uuid)
                  AND action='employee.created'
              '''),
              parameters: {'company': firstId, 'actor': id},
            );
            final response = await call(
              'POST',
              '/v1/companies/$firstId/employees/bulk',
              token: token,
              body: {
                'mode': 'create',
                'rows': [
                  bulkCreateRow(
                    operationId: '${operationPrefix}000000000001',
                    employeeNo: '${marker}01',
                    branchId: branchA,
                  ),
                  bulkCreateRow(
                    operationId: '${operationPrefix}000000000002',
                    employeeNo: '${marker}02',
                    branchId: branchB,
                  ),
                ],
              },
            );
            expect(response.status, 403);
            expect(response.body, {'error': 'forbidden'});
            expect(jsonEncode(response.body), isNot(contains(branchB)));
            final effects = await owner.execute(
              Sql.named('''
                SELECT
                  (SELECT count(*) FROM hr.employee
                   WHERE company_id=CAST(@company AS uuid) AND employee_no LIKE @pattern)::int,
                  (SELECT count(*) FROM hr.operation_receipt
                   WHERE company_id=CAST(@company AS uuid) AND user_id=CAST(@actor AS uuid)
                     AND operation_id::text LIKE @operation_pattern)::int,
                  (SELECT count(*) FROM hr.audit_event
                   WHERE company_id=CAST(@company AS uuid) AND user_id=CAST(@actor AS uuid)
                     AND action='employee.created')::int
              '''),
              parameters: {
                'company': firstId,
                'actor': id,
                'pattern': '$marker%',
                'operation_pattern': '$operationPrefix%',
              },
            );
            expect(effects.single.toList(), [0, 0, auditBefore.single.first]);
          } finally {
            await owner.runTx((tx) async {
              await tx.execute(
                Sql.named('''
                  DELETE FROM hr.user_branch_role
                  WHERE company_id=CAST(@company AS uuid) AND user_id=CAST(@actor AS uuid)
                    AND role_code=@role
                '''),
                parameters: {'company': firstId, 'actor': id, 'role': role},
              );
              await tx.execute(
                Sql.named('''
                  DELETE FROM hr.role_permission
                  WHERE company_id=CAST(@company AS uuid) AND role_code=@role
                '''),
                parameters: {'company': firstId, 'role': role},
              );
              await tx.execute(
                Sql.named('''
                  DELETE FROM hr.company_role
                  WHERE company_id=CAST(@company AS uuid) AND role_code=@role
                '''),
                parameters: {'company': firstId, 'role': role},
              );
              await tx.execute(
                Sql.named('''
                  INSERT INTO hr.user_company_role(company_id,user_id,role_code)
                  VALUES(CAST(@company AS uuid),CAST(@actor AS uuid),'test_reader')
                  ON CONFLICT DO NOTHING
                '''),
                parameters: {'company': firstId, 'actor': id},
              );
            });
          }
        },
      );

      test(
        'bulk employee update preserves request order and returns a stale-version conflict without changing that row',
        () async {
          final login = await call(
            'POST',
            '/v1/session',
            body: {'username': user, 'password': secret},
          );
          final token = login.body['token'] as String;
          final employeeNos = [
            'BUA${suffix.substring(0, 8).toUpperCase()}',
            'BUB${suffix.substring(0, 8).toUpperCase()}',
          ];
          final employeeRecords = <Map<String, dynamic>>[];
          for (var index = 0; index < employeeNos.length; index++) {
            final created = await call(
              'POST',
              '/v1/companies/$firstId/employees',
              token: token,
              body: {
                'employee_no': employeeNos[index],
                'hire_date': '2026-01-15',
                'personal': {'name_ar': 'موظف تحديث اصطناعي $index'},
              },
              headers: {
                'x-operation-id': '46500000-0000-4000-a000-${(index + 1).toString().padLeft(12, '0')}',
              },
            );
            expect(created.status, 201);
            final employee = created.body['employee'] as Map<String, dynamic>;
            employeeIds.add(employee['id'] as String);
            employeeRecords.add(employee);
          }
          const operationPrefix = '46600000-0000-4000-a000-';
          final rows = [
            {
              'operation_id': '${operationPrefix}000000000001',
              'employee_id': employeeRecords[0]['id'],
              'expected_version': employeeRecords[0]['version'],
              'employee_no': employeeNos[0],
              'hire_date': '2026-01-15',
              'branch_id': null,
              'organization_unit_id': null,
              'personal': {'name_ar': 'موظف محدّث اصطناعي'},
            },
            {
              'operation_id': '${operationPrefix}000000000002',
              'employee_id': employeeRecords[1]['id'],
              'expected_version': 0,
              'employee_no': employeeNos[1],
              'hire_date': '2026-01-15',
              'branch_id': null,
              'organization_unit_id': null,
              'personal': {'name_ar': 'موظف قديم الإصدار اصطناعي'},
            },
          ];
          expect(rows.every((row) => !row.containsKey('source_branch_id')), isTrue);
          final response = await call(
            'POST',
            '/v1/companies/$firstId/employees/bulk',
            token: token,
            body: {'mode': 'update', 'rows': rows},
          );
          expect(response.status, 200);
          final results = response.body['results'] as List;
          expect(results, hasLength(2));
          expect(results.map((row) => row['row_index']), [0, 1]);
          expect(results.map((row) => row['status']), ['updated', 'conflict']);
          expect(results.every((row) => !row.containsKey('personal')), isTrue);

          final state = await owner.execute(
            Sql.named('''
              SELECT e.id::text,e.version,p.payload_ciphertext IS NOT NULL
              FROM hr.employee e
              LEFT JOIN hr.employee_private p
                ON p.company_id=e.company_id AND p.employee_id=e.id
              WHERE e.company_id=CAST(@company AS uuid)
                AND e.id=ANY(ARRAY[CAST(@first AS uuid),CAST(@second AS uuid)])
              ORDER BY e.employee_no
            '''),
            parameters: {
              'company': firstId,
              'first': employeeRecords[0]['id'],
              'second': employeeRecords[1]['id'],
            },
          );
          expect(state.map((row) => row[1]), [2, 1]);
          expect(state.map((row) => row[2]), [true, true]);
          final effects = await owner.execute(
            Sql.named('''
              SELECT
                (SELECT count(*) FROM hr.employee_history
                 WHERE company_id=CAST(@company AS uuid) AND employee_id=CAST(@employee AS uuid)
                   AND action='updated')::int,
                (SELECT count(*) FROM hr.audit_event
                 WHERE company_id=CAST(@company AS uuid) AND user_id=CAST(@actor AS uuid)
                   AND resource_id=CAST(@employee AS uuid) AND action='employee.updated')::int,
                (SELECT count(*) FROM hr.operation_receipt
                 WHERE company_id=CAST(@company AS uuid) AND user_id=CAST(@actor AS uuid)
                   AND operation_id::text LIKE @operation_pattern)::int
            '''),
            parameters: {
              'company': firstId,
              'actor': id,
              'employee': employeeRecords[0]['id'],
              'operation_pattern': '$operationPrefix%',
            },
          );
          expect(effects.single.toList(), [1, 1, 2]);
          final staleEffects = await owner.execute(
            Sql.named('''
              SELECT
                (SELECT count(*) FROM hr.employee_history
                 WHERE company_id=CAST(@company AS uuid) AND employee_id=CAST(@employee AS uuid)
                   AND action='updated')::int,
                (SELECT count(*) FROM hr.audit_event
                 WHERE company_id=CAST(@company AS uuid) AND user_id=CAST(@actor AS uuid)
                   AND resource_id=CAST(@employee AS uuid) AND action='employee.updated')::int
            '''),
            parameters: {
              'company': firstId,
              'actor': id,
              'employee': employeeRecords[1]['id'],
            },
          );
          expect(staleEffects.single.toList(), [0, 0]);
        },
      );

      test(
        'bulk employee create keeps row results bounded and exact retries do not duplicate history or audit',
        () async {
          final login = await call(
            'POST',
            '/v1/session',
            body: {'username': user, 'password': secret},
          );
          final token = login.body['token'] as String;
          const operationId = '46200000-0000-4000-a000-000000000001';
          final employeeNo = 'BR${suffix.substring(0, 10).toUpperCase()}';
          final requestBody = {
            'mode': 'create',
            'rows': [
              bulkCreateRow(
                operationId: operationId,
                employeeNo: employeeNo,
              ),
            ],
          };

          final created = await call(
            'POST',
            '/v1/companies/$firstId/employees/bulk',
            token: token,
            body: requestBody,
          );
          expect(created.status, 200);
          expect(created.body.keys, ['results']);
          final results = created.body['results'] as List;
          expect(results, hasLength(1));
          final result = results.single as Map<String, dynamic>;
          expect(result['row_index'], 0);
          expect(result['status'], 'created');
          final employeeId = result['employee_id'] as String;
          employeeIds.add(employeeId);
          expect(result.keys, containsAll(['row_index', 'status', 'employee_id']));
          expect(result.keys, isNot(contains('personal')));
          expect(jsonEncode(created.body), isNot(contains('موظف اصطناعي')));

          final replay = await call(
            'POST',
            '/v1/companies/$firstId/employees/bulk',
            token: token,
            body: requestBody,
          );
          expect(replay.status, 200);
          final replayResult = (replay.body['results'] as List).single;
          expect(replayResult['status'], 'replayed');
          expect(replayResult['employee_id'], employeeId);

          final changedPayload = await call(
            'POST',
            '/v1/companies/$firstId/employees/bulk',
            token: token,
            body: {
              'mode': 'create',
              'rows': [
                bulkCreateRow(
                  operationId: operationId,
                  employeeNo: '${employeeNo}X',
                ),
              ],
            },
          );
          expect(changedPayload.status, 409);
          expect(changedPayload.body, {'error': 'conflict'});

          final effectCounts = await owner.execute(
            Sql.named('''
              SELECT
                (SELECT count(*) FROM hr.employee
                 WHERE company_id=CAST(@company AS uuid) AND id=CAST(@employee AS uuid))::int,
                (SELECT count(*) FROM hr.employee_history
                 WHERE company_id=CAST(@company AS uuid) AND employee_id=CAST(@employee AS uuid)
                   AND action='created')::int,
                (SELECT count(*) FROM hr.audit_event
                 WHERE company_id=CAST(@company AS uuid) AND user_id=CAST(@actor AS uuid)
                   AND resource_id=CAST(@employee AS uuid) AND action='employee.created')::int,
                (SELECT count(*) FROM hr.operation_receipt
                 WHERE company_id=CAST(@company AS uuid) AND user_id=CAST(@actor AS uuid)
                   AND operation_id=CAST(@operation AS uuid))::int
            '''),
            parameters: {
              'company': firstId,
              'actor': id,
              'employee': employeeId,
              'operation': operationId,
            },
          );
          expect(effectCounts.single.toList(), [1, 1, 1, 1]);
        },
      );

      test(
        'bulk employee create permits a business conflict row after full authorization preflight',
        () async {
          final login = await call(
            'POST',
            '/v1/session',
            body: {'username': user, 'password': secret},
          );
          final token = login.body['token'] as String;
          const operationPrefix = '46300000-0000-4000-a000-';
          final employeeNo = 'BC${suffix.substring(0, 10).toUpperCase()}';
          final response = await call(
            'POST',
            '/v1/companies/$firstId/employees/bulk',
            token: token,
            body: {
              'mode': 'create',
              'rows': [
                bulkCreateRow(
                  operationId: '${operationPrefix}000000000001',
                  employeeNo: employeeNo,
                ),
                bulkCreateRow(
                  operationId: '${operationPrefix}000000000002',
                  employeeNo: employeeNo,
                ),
              ],
            },
          );
          expect(response.status, 200);
          final results = response.body['results'] as List;
          expect(results, hasLength(2));
          expect(results[0]['status'], 'created');
          expect(results[1]['status'], anyOf('invalid', 'conflict'));
          expect(results[0].keys, isNot(contains('personal')));
          expect(results[1].keys, isNot(contains('personal')));
          final employeeId = results[0]['employee_id'] as String;
          employeeIds.add(employeeId);
          final counts = await owner.execute(
            Sql.named('''
              SELECT
                (SELECT count(*) FROM hr.employee
                 WHERE company_id=CAST(@company AS uuid) AND employee_no=@employee_no)::int,
                (SELECT count(*) FROM hr.employee_history
                 WHERE company_id=CAST(@company AS uuid) AND employee_id=CAST(@employee AS uuid)
                   AND action='created')::int,
                (SELECT count(*) FROM hr.audit_event
                 WHERE company_id=CAST(@company AS uuid) AND resource_id=CAST(@employee AS uuid)
                   AND action='employee.created')::int,
                (SELECT count(*) FROM hr.operation_receipt
                 WHERE company_id=CAST(@company AS uuid) AND user_id=CAST(@actor AS uuid)
                   AND operation_id::text LIKE @operation_pattern)::int
            '''),
            parameters: {
              'company': firstId,
              'employee_no': employeeNo,
              'employee': employeeId,
              'actor': id,
              'operation_pattern': '$operationPrefix%',
            },
          );
          expect(counts.single.toList(), [1, 1, 1, 2]);
        },
      );

      test(
        'employee files encrypt private fields, enforce sensitive access, retain history, and support rehire',
        () async {
          final login = await call(
            'POST',
            '/v1/session',
            body: {'username': user, 'password': secret},
          );
          final token = login.body['token'] as String;
          final path = '/v1/companies/$firstId/employees';
          final other = (await owner.execute(
            "SELECT id::text FROM hr.company WHERE code='SYNTH_B'",
          )).single.first;
          expect(
            (await call(
              'GET',
              '/v1/companies/$other/employees',
              token: token,
            )).status,
            403,
          );

          const createOperation = '45000000-0000-4000-a000-000000000001';
          final personal = {
            'name_ar': 'موظف اصطناعي سري',
            'name_en': 'Synthetic Private Name',
            'name_fr': 'Nom synthétique privé',
            'identity_number': 'LB-ID-SYNTH-001',
            'passport_number': 'P-SYNTH-0001',
            'job_title': 'Synthetic Operations Coordinator',
            'employment_type': 'full_time',
            'work_location': 'Synthetic North Office',
            'probation_end_date': '2020-06-04',
            'attendance_code': 'SYNTH-BADGE-001',
            'attendance_method': 'device',
            'bank_name': 'Synthetic Cedar Bank',
            'bank_branch': 'Synthetic North Branch',
            'bank_account_holder': 'Synthetic Private Name',
            'bank_account_number': 'SYNTH-ACCOUNT-001',
            'bank_iban': 'LB00SYNTH00000000000000000001',
            'bank_swift_code': 'SYNTHLBX',
            'nssf_number': 'SYNTH-NSSF-001',
            'nssf_registration_date': '2020-04-05',
            'nssf_stopped_date': '2025-01-31',
            'tax_identifier': 'SYNTH-TAX-001',
            'tax_exemption_reference': 'SYNTH-EXEMPT-001',
            'birth_date': '1990-01-02',
            'nationality': 'LB',
            'phone': '+961 70 000001',
            'email': 'synthetic@example.invalid',
            'address': 'عنوان اختباري اصطناعي',
            'marital_status': 'single',
            'dependents': 0,
            'education': [
              {
                'institution': 'Synthetic Beirut University',
                'degree': 'Synthetic BS',
                'field_of_study': 'Synthetic Systems',
                'graduation_year': '2015',
              },
            ],
            'work_experience': [
              {
                'employer': 'Synthetic Previous Employer',
                'job_title': 'Synthetic Analyst',
                'start_date': '2016-02-01',
                'end_date': '2019-11-30',
                'description': 'Synthetic work history record',
              },
            ],
            'family_members': [
              {
                'name': 'Synthetic Family Member',
                'relationship': 'child',
                'dependent': true,
              },
            ],
            'emergency_contacts': [
              {
                'name': 'Synthetic Emergency Contact',
                'relationship': 'sibling',
                'phone': '+961 70 000002',
              },
            ],
          };
          final fields = {
            'employee_no': 'E${suffix.toUpperCase()}',
            'hire_date': '2020-03-04',
            'personal': personal,
          };
          final created = await call(
            'POST',
            path,
            token: token,
            body: fields,
            headers: {'x-operation-id': createOperation},
          );
          expect(created.status, 201);
          final employee = created.body['employee'] as Map<String, dynamic>;
          final employeeId = employee['id'] as String;
          employeeIds.add(employeeId);
          expect(employee['employee_no'], fields['employee_no']);
          expect(employee, isNot(contains('personal')));
          final visiblePersonal =
              (await call(
                    'GET',
                    path,
                    token: token,
                  )).body['employees'].single['personal']
                  as Map<String, dynamic>;
          expect(visiblePersonal['family_members'], [
            {
              'name': 'Synthetic Family Member',
              'relationship': 'child',
              'dependent': true,
            },
          ]);
          expect(visiblePersonal['emergency_contacts'], [
            {
              'name': 'Synthetic Emergency Contact',
              'relationship': 'sibling',
              'phone': '+961 70 000002',
            },
          ]);
          expect(visiblePersonal['identity_number'], 'LB-ID-SYNTH-001');
          expect(visiblePersonal['passport_number'], 'P-SYNTH-0001');
          expect(
            visiblePersonal['job_title'],
            'Synthetic Operations Coordinator',
          );
          expect(visiblePersonal['employment_type'], 'full_time');
          expect(visiblePersonal['work_location'], 'Synthetic North Office');
          expect(visiblePersonal['probation_end_date'], '2020-06-04');
          expect(visiblePersonal['attendance_code'], 'SYNTH-BADGE-001');
          expect(visiblePersonal['attendance_method'], 'device');
          expect(visiblePersonal['bank_name'], 'Synthetic Cedar Bank');
          expect(visiblePersonal['bank_branch'], 'Synthetic North Branch');
          expect(visiblePersonal['bank_account_number'], 'SYNTH-ACCOUNT-001');
          expect(visiblePersonal['bank_iban'], 'LB00SYNTH00000000000000000001');
          expect(visiblePersonal['bank_swift_code'], 'SYNTHLBX');
          expect(visiblePersonal['nssf_number'], 'SYNTH-NSSF-001');
          expect(visiblePersonal['nssf_registration_date'], '2020-04-05');
          expect(visiblePersonal['nssf_stopped_date'], '2025-01-31');
          expect(visiblePersonal['tax_identifier'], 'SYNTH-TAX-001');
          expect(
            visiblePersonal['tax_exemption_reference'],
            'SYNTH-EXEMPT-001',
          );
          expect(visiblePersonal['education'], [
            {
              'institution': 'Synthetic Beirut University',
              'degree': 'Synthetic BS',
              'field_of_study': 'Synthetic Systems',
              'graduation_year': '2015',
            },
          ]);
          expect(visiblePersonal['work_experience'], [
            {
              'employer': 'Synthetic Previous Employer',
              'job_title': 'Synthetic Analyst',
              'start_date': '2016-02-01',
              'end_date': '2019-11-30',
              'description': 'Synthetic work history record',
            },
          ]);
          final dashboard = await call(
            'GET',
            '/v1/companies/$firstId/dashboard',
            token: token,
          );
          expect(dashboard.status, 200);
          expect(dashboard.body['employees']['active'], 1);
          expect(dashboard.body['employees']['hired_this_month'], 0);
          expect(jsonEncode(dashboard.body), isNot(contains('Synthetic')));
          final replay = await call(
            'POST',
            path,
            token: token,
            body: fields,
            headers: {'x-operation-id': createOperation},
          );
          expect(replay.body, created.body);
          expect(
            (await call(
              'POST',
              path,
              token: token,
              body: fields,
              headers: {
                'x-operation-id': '45000000-0000-4000-a000-000000000002',
              },
            )).status,
            409,
          );
          expect(
            (await call(
              'POST',
              path,
              token: token,
              body: {
                ...fields,
                'employee_no': 'INVALID$suffix'.toUpperCase(),
                'personal': {
                  ...personal,
                  'email': 'invalid-contact$suffix@example.invalid',
                  'emergency_contacts': [
                    {
                      'name': 'Incomplete synthetic contact',
                      'relationship': 'friend',
                      'phone': '',
                    },
                  ],
                },
              },
              headers: {
                'x-operation-id': '45000000-0000-4000-a000-000000000014',
              },
            )).status,
            400,
          );
          expect(
            (await call(
              'POST',
              path,
              token: token,
              body: {
                ...fields,
                'employee_no': 'BADNSSFSTOP$suffix'.toUpperCase(),
                'personal': {
                  ...personal,
                  'email': 'bad-stop$suffix@example.invalid',
                  'nssf_registration_date': '2020-04-05',
                  'nssf_stopped_date': '2020-04-04',
                },
              },
              headers: {
                'x-operation-id': '45000000-0000-4000-a000-000000000017',
              },
            )).status,
            400,
          );
          expect(
            (await call(
              'POST',
              path,
              token: token,
              body: {
                ...fields,
                'employee_no': 'BADATT$suffix'.toUpperCase(),
                'personal': {
                  ...personal,
                  'email': 'bad-attendance$suffix@example.invalid',
                  'attendance_method': 'unknown_device',
                },
              },
              headers: {
                'x-operation-id': '45000000-0000-4000-a000-000000000021',
              },
            )).status,
            400,
          );
          expect(
            (await call(
              'POST',
              path,
              token: token,
              body: {
                ...fields,
                'employee_no': 'BADWORK$suffix'.toUpperCase(),
                'personal': {
                  ...personal,
                  'email': 'bad-work$suffix@example.invalid',
                  'work_experience': [
                    {
                      'employer': 'Synthetic Employer',
                      'job_title': 'Synthetic Role',
                      'start_date': '2019-01-01',
                      'end_date': '2018-12-31',
                      'description': '',
                    },
                  ],
                },
              },
              headers: {
                'x-operation-id': '45000000-0000-4000-a000-000000000016',
              },
            )).status,
            400,
          );
          expect(
            (await call(
              'POST',
              path,
              token: token,
              body: {
                ...fields,
                'employee_no': 'BADDATE$suffix'.toUpperCase(),
                'personal': {
                  ...personal,
                  'email': 'bad-date$suffix@example.invalid',
                  'nssf_registration_date': '2024-02-30',
                },
              },
              headers: {
                'x-operation-id': '45000000-0000-4000-a000-000000000015',
              },
            )).status,
            400,
          );
          expect(
            (await call(
              'POST',
              path,
              token: token,
              body: {
                ...fields,
                'employee_no': 'EMAIL$suffix'.toUpperCase(),
                'personal': {
                  ...personal,
                  'name_en': 'Different synthetic person',
                },
              },
              headers: {
                'x-operation-id': '45000000-0000-4000-a000-000000000013',
              },
            )).status,
            409,
          );

          final blob = await owner.execute(
            Sql.named('''
              SELECT payload_ciphertext FROM hr.employee_private
              WHERE company_id=CAST(@company AS uuid) AND employee_id=CAST(@employee AS uuid)
            '''),
            parameters: {'company': firstId, 'employee': employeeId},
          );
          expect(
            utf8.decode(blob.single[0] as List<int>, allowMalformed: true),
            isNot(contains(personal['name_ar'])),
          );
          final encryptedText = utf8.decode(
            blob.single[0] as List<int>,
            allowMalformed: true,
          );
          expect(encryptedText, isNot(contains(personal['identity_number'])));
          expect(encryptedText, isNot(contains(personal['passport_number'])));
          for (final privateValue in [
            personal['bank_name'],
            personal['bank_branch'],
            personal['job_title'],
            personal['work_location'],
            personal['probation_end_date'],
            personal['attendance_code'],
            personal['bank_account_number'],
            personal['bank_iban'],
            personal['bank_swift_code'],
            personal['nssf_number'],
            personal['tax_identifier'],
            personal['tax_exemption_reference'],
            'Synthetic Beirut University',
            'Synthetic Previous Employer',
            'Synthetic work history record',
          ]) {
            expect(encryptedText, isNot(contains(privateValue)));
          }
          expect(encryptedText, isNot(contains('Synthetic Family Member')));
          expect(encryptedText, isNot(contains('Synthetic Emergency Contact')));
          final fingerprint = await owner.execute(
            Sql.named('''
              SELECT fingerprint FROM hr.employee_private_index
              WHERE company_id=CAST(@company AS uuid) AND employee_id=CAST(@employee AS uuid)
                AND index_type='email'
            '''),
            parameters: {'company': firstId, 'employee': employeeId},
          );
          expect(fingerprint.single[0], isNot(contains(personal['email'])));
          final audit = await owner.execute(
            Sql.named('''
              SELECT details::text FROM hr.audit_event
              WHERE user_id=CAST(@actor AS uuid) AND resource_id=CAST(@employee AS uuid)
            '''),
            parameters: {'actor': id, 'employee': employeeId},
          );
          expect(audit.single[0], isNot(contains(personal['name_ar'])));
          expect(audit.single[0], isNot(contains(personal['identity_number'])));

          await owner.execute(
            Sql.named(
              "DELETE FROM hr.role_permission WHERE company_id=CAST(@company AS uuid) AND role_code='test_reader' AND permission='employee.read_sensitive'",
            ),
            parameters: {'company': firstId},
          );
          try {
            final hidden = await call('GET', path, token: token);
            expect(hidden.status, 200);
            expect(hidden.body['can_read_sensitive'], false);
            expect(hidden.body['employees'].single['personal'], isNull);
            final privateDashboard = await call(
              'GET',
              '/v1/companies/$firstId/dashboard',
              token: token,
            );
            expect(privateDashboard.status, 200);
            expect(
              jsonEncode(privateDashboard.body),
              isNot(contains('Synthetic')),
            );
            expect(
              (await call(
                'GET',
                '$path/$employeeId/compensation',
                token: token,
              )).status,
              403,
            );
            expect(
              (await call(
                'GET',
                '$path/$employeeId/contracts',
                token: token,
              )).status,
              403,
            );
            expect(
              (await call(
                'GET',
                '$path/$employeeId/documents',
                token: token,
              )).status,
              403,
            );
            expect(
              (await call(
                'GET',
                '$path/$employeeId/leaves',
                token: token,
              )).status,
              403,
            );
            expect(
              (await call(
                'GET',
                '$path/$employeeId/loans',
                token: token,
              )).status,
              403,
            );
            expect(
              (await call(
                'GET',
                '$path/$employeeId/assets',
                token: token,
              )).status,
              403,
            );
            expect(
              (await call(
                'GET',
                '$path/$employeeId/performance',
                token: token,
              )).status,
              403,
            );
            expect(
              (await call(
                'GET',
                '$path/$employeeId/training',
                token: token,
              )).status,
              403,
            );
            expect(
              (await call(
                'GET',
                '$path/$employeeId/disciplinary',
                token: token,
              )).status,
              403,
            );
            expect(
              (await call(
                'POST',
                path,
                token: token,
                body: {...fields, 'employee_no': 'DENIED$suffix'.toUpperCase()},
                headers: {
                  'x-operation-id': '45000000-0000-4000-a000-000000000003',
                },
              )).status,
              403,
            );
          } finally {
            await owner.execute(
              Sql.named(
                "INSERT INTO hr.role_permission(company_id,role_code,permission) VALUES(CAST(@company AS uuid),'test_reader','employee.read_sensitive') ON CONFLICT DO NOTHING",
              ),
              parameters: {'company': firstId},
            );
          }

          final changedPersonal = {...personal, 'phone': '+961 70 000099'};
          final edited = await call(
            'PUT',
            '$path/$employeeId',
            token: token,
            body: {...fields, 'personal': changedPersonal},
            headers: {
              'x-operation-id': '45000000-0000-4000-a000-000000000011',
              'if-match': '1',
            },
          );
          expect(edited.status, 200);
          expect(edited.body['employee']['version'], 2);
          final staleEdit = await call(
            'PUT',
            '$path/$employeeId',
            token: token,
            body: {...fields, 'employee_no': 'OTHER$suffix'},
            headers: {
              'x-operation-id': '45000000-0000-4000-a000-000000000012',
              'if-match': '1',
            },
          );
          expect(staleEdit.status, 409);

          final automatic = await call(
            'POST',
            path,
            token: token,
            body: {
              'hire_date': '2021-05-06',
              'personal': {
                ...personal,
                'email': 'another.synthetic@example.invalid',
                'probation_end_date': '2021-08-06',
              },
            },
            headers: {'x-operation-id': '45000000-0000-4000-a000-000000000004'},
          );
          expect(automatic.status, 201);
          expect(automatic.body['employee']['employee_no'], 'EMP-000001');
          final automaticEmployee = automatic.body['employee'];
          final automaticEmployeeId = automaticEmployee['id'] as String;
          employeeIds.add(automaticEmployeeId);
          final photoPath = '$path/$automaticEmployeeId/photo';
          final missingPhoto = await call('GET', photoPath, token: token);
          expect(missingPhoto.status, 200);
          expect(missingPhoto.body['photo'], isNull);
          const photoBody = {
            'photo_version': 0,
            'content_type': 'image/jpeg',
            'content_base64': '/9j/U1lOVEj/2Q==',
          };
          final savedPhoto = await call(
            'PUT',
            photoPath,
            token: token,
            body: photoBody,
            headers: {
              'x-operation-id': '46000000-0000-4000-a000-000000000001',
              'if-match': '1',
            },
          );
          expect(savedPhoto.status, 201);
          expect(savedPhoto.body['photo']['version'], 1);
          final photoReplay = await call(
            'PUT',
            photoPath,
            token: token,
            body: photoBody,
            headers: {
              'x-operation-id': '46000000-0000-4000-a000-000000000001',
              'if-match': '1',
            },
          );
          expect(photoReplay.body, savedPhoto.body);
          final readPhoto = await call('GET', photoPath, token: token);
          expect(readPhoto.status, 200);
          expect(readPhoto.body['photo']['version'], 1);
          expect(
            readPhoto.body['photo']['content_base64'],
            photoBody['content_base64'],
          );
          final replacedPhoto = await call(
            'PUT',
            photoPath,
            token: token,
            body: {...photoBody, 'photo_version': 1},
            headers: {
              'x-operation-id': '46000000-0000-4000-a000-000000000002',
              'if-match': '1',
            },
          );
          expect(replacedPhoto.status, 200);
          expect(replacedPhoto.body['photo']['version'], 2);
          await owner.execute(
            Sql.named("""
              DELETE FROM hr.role_permission
              WHERE company_id=CAST(@company AS uuid)
                AND role_code='test_reader'
                AND permission='employee.read_sensitive'
            """),
            parameters: {'company': firstId},
          );
          expect((await call('GET', photoPath, token: token)).status, 403);
          await owner.execute(
            Sql.named("""
              INSERT INTO hr.role_permission(company_id,role_code,permission)
              VALUES(CAST(@company AS uuid),'test_reader','employee.read_sensitive')
            """),
            parameters: {'company': firstId},
          );
          final photoCiphertext = await owner.execute(
            Sql.named('''
              SELECT payload_ciphertext FROM hr.employee_profile_photo
              WHERE company_id=CAST(@company AS uuid)
                AND employee_id=CAST(@employee AS uuid)
            '''),
            parameters: {'company': firstId, 'employee': automaticEmployeeId},
          );
          expect(photoCiphertext, hasLength(1));
          expect(
            utf8.decode(
              photoCiphertext.single[0] as List<int>,
              allowMalformed: true,
            ),
            isNot(contains('SYNTH')),
          );
          final photoAudit = await owner.execute(
            Sql.named('''
              SELECT details::text FROM hr.audit_event
              WHERE user_id=CAST(@actor AS uuid)
                AND resource_id=CAST(@employee AS uuid)
                AND action='employee.profile_photo_changed'
            '''),
            parameters: {'actor': id, 'employee': automaticEmployeeId},
          );
          expect(photoAudit, hasLength(2));
          for (final entry in photoAudit) {
            expect(entry[0], isNot(contains(photoBody['content_base64'])));
          }
          final compensationPath = '$path/$automaticEmployeeId/compensation';
          final salaryOne = {
            'pay_basis': 'monthly',
            'transport_basis': 'monthly',
            'food_basis': 'monthly',
            'housing_basis': 'monthly',
            'responsibility_basis': 'monthly',
            'base_lbp': 150000000,
            'base_usd': 300,
            'transport_lbp': 0,
            'transport_usd': 25,
            'food_lbp': 0,
            'food_usd': 0,
            'housing_lbp': 0,
            'housing_usd': 0,
            'responsibility_lbp': 0,
            'responsibility_usd': 0,
          };
          final salaryCreated = await call(
            'POST',
            compensationPath,
            token: token,
            body: {'effective_from': '2024-01-01', 'salary': salaryOne},
            headers: {
              'x-operation-id': '45000000-0000-4000-a000-000000000015',
              'if-match': '1',
            },
          );
          expect(salaryCreated.status, 201);
          expect(salaryCreated.body['compensation']['revision'], 1);
          expect(salaryCreated.body['compensation']['employee_version'], 2);
          expect(salaryCreated.body['compensation']['salary'], salaryOne);
          final salaryReplay = await call(
            'POST',
            compensationPath,
            token: token,
            body: {'effective_from': '2024-01-01', 'salary': salaryOne},
            headers: {
              'x-operation-id': '45000000-0000-4000-a000-000000000015',
              'if-match': '1',
            },
          );
          expect(salaryReplay.body, salaryCreated.body);
          final salaryTwo = {
            'pay_basis': 'monthly',
            'transport_basis': 'monthly',
            'food_basis': 'monthly',
            'housing_basis': 'monthly',
            'responsibility_basis': 'monthly',
            'base_lbp': 175000000,
            'base_usd': 325,
            'transport_lbp': 0,
            'transport_usd': 25,
            'food_lbp': 0,
            'food_usd': 0,
            'housing_lbp': 0,
            'housing_usd': 0,
            'responsibility_lbp': 0,
            'responsibility_usd': 0,
          };
          final corrected = await call(
            'POST',
            compensationPath,
            token: token,
            body: {'effective_from': '2024-01-01', 'salary': salaryTwo},
            headers: {
              'x-operation-id': '45000000-0000-4000-a000-000000000016',
              'if-match': '2',
            },
          );
          expect(corrected.status, 201);
          expect(corrected.body['compensation']['revision'], 2);
          expect(corrected.body['compensation']['employee_version'], 3);
          final salaryHistory = await call(
            'GET',
            compensationPath,
            token: token,
          );
          expect(salaryHistory.status, 200);
          expect(salaryHistory.body['history'], hasLength(2));
          expect(salaryHistory.body['history'][0]['salary'], salaryTwo);
          expect(salaryHistory.body['history'][1]['salary'], salaryOne);
          final encryptedCompensation = await owner.execute(
            Sql.named('''
              SELECT payload_ciphertext FROM hr.employee_compensation
              WHERE company_id=CAST(@company AS uuid)
                AND employee_id=CAST(@employee AS uuid)
            '''),
            parameters: {'company': firstId, 'employee': automaticEmployeeId},
          );
          for (final row in encryptedCompensation) {
            final ciphertext = utf8.decode(
              row[0] as List<int>,
              allowMalformed: true,
            );
            expect(ciphertext, isNot(contains('150000000')));
            expect(ciphertext, isNot(contains('175000000')));
          }
          final rejectedSalary = await call(
            'POST',
            compensationPath,
            token: token,
            body: {
              'effective_from': '2024-02-01',
              'salary': {...salaryTwo, 'base_lbp': 12.345},
            },
            headers: {
              'x-operation-id': '45000000-0000-4000-a000-000000000017',
              'if-match': '3',
            },
          );
          expect(rejectedSalary.status, 400);

          final contractPath = '$path/$automaticEmployeeId/contracts';
          final contractDetails = {
            'position_title': 'Synthetic Operations Lead',
            'work_location': 'Beirut test office',
            'salary_amount': '2500.00',
            'salary_currency': 'USD',
            'pay_frequency': 'monthly',
            'allowances': [
              {'name': 'Transport', 'amount': '75.00'},
            ],
            'work_hours_per_week': 40,
            'annual_leave_days': 15,
            'work_schedule': 'Synthetic Monday-Friday schedule',
            'terms': 'Synthetic confidential terms only',
            'additional_clauses': 'Synthetic additional clause',
            'signed': false,
          };
          final contract = await call(
            'POST',
            contractPath,
            token: token,
            body: {
              'contract_type': 'fixed_term',
              'starts_on': '2025-01-01',
              'ends_on': '2025-12-31',
              'probation_ends_on': '2025-03-31',
              'details': contractDetails,
            },
            headers: {
              'x-operation-id': '45000000-0000-4000-a000-000000000055',
              'if-match': '3',
            },
          );
          expect(contract.status, 201);
          expect(contract.body['contract']['status'], 'draft');
          expect(contract.body['contract']['employee_version'], 4);
          expect(contract.body['contract']['details'], contractDetails);
          final contractReplay = await call(
            'POST',
            contractPath,
            token: token,
            body: {
              'contract_type': 'fixed_term',
              'starts_on': '2025-01-01',
              'ends_on': '2025-12-31',
              'probation_ends_on': '2025-03-31',
              'details': contractDetails,
            },
            headers: {
              'x-operation-id': '45000000-0000-4000-a000-000000000055',
              'if-match': '3',
            },
          );
          expect(contractReplay.body, contract.body);
          final contractId = contract.body['contract']['id'] as String;
          final contractStatusPath = '$contractPath/$contractId/status';
          final contractApprovalPath = '$contractPath/$contractId/approvals';
          final requesterContractList = await call(
            'GET',
            contractPath,
            token: token,
          );
          expect(
            requesterContractList.body['contracts'].single['can_approve'],
            false,
          );
          final submittedContract = await call(
            'POST',
            contractApprovalPath,
            token: token,
            body: {'decision': 'submit'},
            headers: {
              'x-operation-id': '45000000-0000-4000-a000-000000000100',
              'if-match': '1',
            },
          );
          expect(submittedContract.status, 201);
          expect(
            submittedContract.body['approval']['approval_status'],
            'pending',
          );
          await owner.execute(
            Sql.named('''
              INSERT INTO hr.role_permission(company_id,role_code,permission)
              VALUES(CAST(@company AS uuid),'test_reader','employee.contract.approve')
              ON CONFLICT DO NOTHING
            '''),
            parameters: {'company': firstId},
          );
          try {
            final selfApproval = await call(
              'POST',
              contractApprovalPath,
              token: token,
              body: {'decision': 'approve'},
              headers: {
                'x-operation-id': '45000000-0000-4000-a000-000000000101',
                'if-match': '1',
              },
            );
            expect(
              selfApproval.status,
              409,
              reason: 'A contract creator cannot approve their own request.',
            );
          } finally {
            await owner.execute(
              Sql.named('''
                DELETE FROM hr.role_permission WHERE company_id=CAST(@company AS uuid)
                  AND role_code='test_reader' AND permission='employee.contract.approve'
              '''),
              parameters: {'company': firstId},
            );
          }
          final prematureSignature = await call(
            'PATCH',
            contractStatusPath,
            token: token,
            body: {'status': 'signed'},
            headers: {
              'x-operation-id': '45000000-0000-4000-a000-000000000102',
              'if-match': '1',
            },
          );
          expect(prematureSignature.status, 409);
          final submittedState = await owner.execute(
            Sql.named('''
              SELECT c.status,c.version,c.created_by::text,a.event_type,
                a.actor_id::text,a.contract_version
              FROM hr.employee_contract c
              JOIN LATERAL (
                SELECT event_type,actor_id,contract_version
                FROM hr.employee_contract_approval_event e
                WHERE e.company_id=c.company_id AND e.employee_id=c.employee_id
                  AND e.contract_id=c.id ORDER BY id DESC LIMIT 1
              ) a ON TRUE
              WHERE c.company_id=CAST(@company AS uuid)
                AND c.employee_id=CAST(@employee AS uuid) AND c.id=CAST(@contract AS uuid)
            '''),
            parameters: {
              'company': firstId,
              'employee': automaticEmployeeId,
              'contract': contractId,
            },
          );
          expect(submittedState.single[0], 'draft');
          expect(submittedState.single[1], 1);
          expect(submittedState.single[2], id);
          expect(submittedState.single[3], 'submitted');
          expect(submittedState.single[4], id);
          expect(submittedState.single[5], 1);
          expect(approverId, isNot(id));
          final approverToken = await loginApprover();
          final approverContractList = await call(
            'GET',
            contractPath,
            token: approverToken,
          );
          expect(approverContractList.status, 200);
          expect(
            approverContractList.body['contracts'].single['can_approve'],
            true,
          );
          final rejectedContract = await call(
            'POST',
            contractApprovalPath,
            token: approverToken,
            body: {
              'decision': 'reject',
              'note': 'Synthetic reason: clarify the contract term.',
            },
            headers: {
              'x-operation-id': '45000000-0000-4000-a000-000000000103',
              'if-match': '1',
            },
          );
          expect(
            rejectedContract.status,
            200,
            reason: '${rejectedContract.body}',
          );
          expect(
            rejectedContract.body['approval']['approval_status'],
            'rejected',
          );
          final encryptedReason = await owner.execute(
            Sql.named('''
              SELECT note_ciphertext FROM hr.employee_contract_approval_event
              WHERE company_id=CAST(@company AS uuid) AND employee_id=CAST(@employee AS uuid)
                AND contract_id=CAST(@contract AS uuid) AND event_type='rejected'
            '''),
            parameters: {
              'company': firstId,
              'employee': automaticEmployeeId,
              'contract': contractId,
            },
          );
          expect(encryptedReason, hasLength(1));
          expect(
            utf8.decode(
              encryptedReason.single[0] as List<int>,
              allowMalformed: true,
            ),
            isNot(contains('clarify the contract term')),
          );
          final resubmittedContract = await call(
            'POST',
            contractApprovalPath,
            token: token,
            body: {'decision': 'submit'},
            headers: {
              'x-operation-id': '45000000-0000-4000-a000-000000000104',
              'if-match': '1',
            },
          );
          expect(
            resubmittedContract.body['approval']['approval_status'],
            'pending',
          );
          final approvedContract = await call(
            'POST',
            contractApprovalPath,
            token: approverToken,
            body: {'decision': 'approve', 'note': 'Reviewed synthetically.'},
            headers: {
              'x-operation-id': '45000000-0000-4000-a000-000000000105',
              'if-match': '1',
            },
          );
          expect(approvedContract.status, 200);
          expect(
            approvedContract.body['approval']['approval_status'],
            'approved',
          );
          final signedContract = await call(
            'PATCH',
            contractStatusPath,
            token: token,
            body: {'status': 'signed'},
            headers: {
              'x-operation-id': '45000000-0000-4000-a000-000000000106',
              'if-match': '1',
            },
          );
          expect(signedContract.status, 200);
          expect(signedContract.body['contract']['status'], 'signed');
          expect(signedContract.body['contract']['version'], 2);
          final terminatedContract = await call(
            'PATCH',
            contractStatusPath,
            token: token,
            body: {'status': 'terminated'},
            headers: {
              'x-operation-id': '45000000-0000-4000-a000-000000000107',
              'if-match': '2',
            },
          );
          expect(terminatedContract.status, 200);
          expect(terminatedContract.body['contract']['status'], 'terminated');
          expect(terminatedContract.body['contract']['version'], 3);
          final contractRows = await call('GET', contractPath, token: token);
          expect(contractRows.status, 200);
          expect(contractRows.body['contracts'], hasLength(1));
          expect(contractRows.body['contracts'].single['status'], 'terminated');
          expect(
            contractRows.body['contracts'].single['details'],
            contractDetails,
          );
          final commissionOnlyEmployee = await call(
            'POST',
            '/v1/companies/$firstId/employees',
            token: token,
            body: {
              'employee_no': 'COMONLY',
              'hire_date': '2026-01-01',
              'personal': {'name_ar': 'موظف عمولة فقط'},
            },
            headers: {'x-operation-id': '45000000-0000-4000-a000-000000000115'},
          );
          expect(commissionOnlyEmployee.status, 201);
          final commissionOnlyEmployeeId =
              commissionOnlyEmployee.body['employee']['id'] as String;
          employeeIds.add(commissionOnlyEmployeeId);
          final commissionOnlyContractPath =
              '/v1/companies/$firstId/employees/$commissionOnlyEmployeeId/contracts';
          final commissionOnlyDetails = {
            'position_title': 'Synthetic commission-only seller',
            'salary_amount': null,
            'salary_currency': null,
            'pay_frequency': 'commission',
            'allowances': [],
            'signed': false,
          };
          final commissionOnlyContract = await call(
            'POST',
            commissionOnlyContractPath,
            token: token,
            body: {
              'contract_type': 'open_ended',
              'starts_on': '2026-01-01',
              'details': commissionOnlyDetails,
            },
            headers: {
              'x-operation-id': '45000000-0000-4000-a000-000000000116',
              'if-match': '1',
            },
          );
          expect(
            commissionOnlyContract.status,
            201,
            reason: '${commissionOnlyContract.body}',
          );
          expect(
            commissionOnlyContract.body['contract']['details']['pay_frequency'],
            'commission',
          );
          final invalidCommissionAllowance = await call(
            'POST',
            commissionOnlyContractPath,
            token: token,
            body: {
              'contract_type': 'open_ended',
              'starts_on': '2027-01-01',
              'details': {
                ...commissionOnlyDetails,
                'allowances': [
                  {'name': 'Fixed transport', 'amount': '10.00'},
                ],
              },
            },
            headers: {
              'x-operation-id': '45000000-0000-4000-a000-000000000117',
              'if-match':
                  '${commissionOnlyContract.body['contract']['employee_version']}',
            },
          );
          expect(invalidCommissionAllowance.status, 400);
          final lifecycle = await owner.execute(
            Sql.named('''
              SELECT previous_status,new_status FROM hr.employee_contract_history
              WHERE company_id=CAST(@company AS uuid) AND employee_id=CAST(@employee AS uuid)
              ORDER BY id
            '''),
            parameters: {'company': firstId, 'employee': automaticEmployeeId},
          );
          expect(lifecycle, hasLength(3));
          expect(lifecycle[0][0], isNull);
          expect(lifecycle[0][1], 'draft');
          expect(lifecycle[1][0], 'draft');
          expect(lifecycle[2][1], 'terminated');
          final ciphertext = await owner.execute(
            Sql.named('''
              SELECT payload_ciphertext FROM hr.employee_contract
              WHERE company_id=CAST(@company AS uuid)
                AND employee_id=CAST(@employee AS uuid)
                AND id=CAST(@contract AS uuid)
            '''),
            parameters: {
              'company': firstId,
              'employee': automaticEmployeeId,
              'contract': contractId,
            },
          );
          final encryptedContract = utf8.decode(
            ciphertext.single[0] as List<int>,
            allowMalformed: true,
          );
          expect(
            encryptedContract,
            isNot(contains('Synthetic Operations Lead')),
          );
          expect(encryptedContract, isNot(contains('confidential terms')));

          final documentPath = '$path/$automaticEmployeeId/documents';
          final samplePdf = utf8.encode('%PDF-1.4\nSynthetic HR document\n');
          final encodedPdf = base64Encode(samplePdf);
          final document = await call(
            'POST',
            documentPath,
            token: token,
            body: {
              'file_name': 'synthetic-id.pdf',
              'content_type': 'application/pdf',
              'document_type': 'national_id',
              'expires_on': '2030-06-30',
              'note': 'Synthetic note only',
              'content_base64': encodedPdf,
            },
            headers: {
              'x-operation-id': '45000000-0000-4000-a000-000000000060',
              'if-match': '6',
            },
          );
          expect(document.status, 201);
          expect(document.body['document']['employee_version'], 7);
          expect(
            document.body['document']['metadata']['file_name'],
            'synthetic-id.pdf',
          );
          final listedDocuments = await call('GET', documentPath, token: token);
          expect(listedDocuments.status, 200);
          expect(listedDocuments.body['documents'], hasLength(1));
          expect(
            listedDocuments.body['documents'].single['metadata'].containsKey(
              'content_base64',
            ),
            isFalse,
          );
          final documentId = document.body['document']['id'] as String;
          final downloadedDocument = await call(
            'GET',
            '$documentPath/$documentId/content',
            token: token,
          );
          expect(downloadedDocument.status, 200);
          expect(
            downloadedDocument.body['document']['content_base64'],
            encodedPdf,
          );
          final encryptedDocument = await owner.execute(
            Sql.named('''
              SELECT payload_ciphertext FROM hr.employee_document
              WHERE company_id=CAST(@company AS uuid)
                AND employee_id=CAST(@employee AS uuid)
            '''),
            parameters: {'company': firstId, 'employee': automaticEmployeeId},
          );
          final documentCiphertext = utf8.decode(
            encryptedDocument.single[0] as List<int>,
            allowMalformed: true,
          );
          expect(documentCiphertext, isNot(contains('synthetic-id.pdf')));
          expect(documentCiphertext, isNot(contains(encodedPdf)));
          final invalidPdf = await call(
            'POST',
            documentPath,
            token: token,
            body: {
              'file_name': 'fake.pdf',
              'content_type': 'application/pdf',
              'document_type': 'other',
              'content_base64': base64Encode(utf8.encode('not a PDF')),
            },
            headers: {
              'x-operation-id': '45000000-0000-4000-a000-000000000061',
              'if-match': '7',
            },
          );
          expect(invalidPdf.status, 400);
          final archivedDocument = await call(
            'PATCH',
            '$documentPath/$documentId/archive',
            token: token,
            headers: {
              'x-operation-id': '45000000-0000-4000-a000-000000000062',
              'if-match': '1',
            },
          );
          expect(archivedDocument.status, 200);
          expect(archivedDocument.body['document']['archived'], true);
          expect(archivedDocument.body['document']['employee_version'], 8);
          final documentsAfterArchive = await call(
            'GET',
            documentPath,
            token: token,
          );
          expect(documentsAfterArchive.body['documents'], isEmpty);
          final documentHistory = await owner.execute(
            Sql.named('''
              SELECT action FROM hr.employee_document_history
              WHERE company_id=CAST(@company AS uuid) AND employee_id=CAST(@employee AS uuid)
              ORDER BY id
            '''),
            parameters: {'company': firstId, 'employee': automaticEmployeeId},
          );
          expect(documentHistory.map((row) => row[0]), [
            'uploaded',
            'downloaded',
            'archived',
          ]);

          final leavePath = '$path/$automaticEmployeeId/leaves';
          const leaveBody = {
            'leave_type': 'annual',
            'starts_on': '2032-04-01',
            'ends_on': '2032-04-03',
            'details': {'note': 'Synthetic leave note only'},
          };
          final requestedLeave = await call(
            'POST',
            leavePath,
            token: token,
            body: leaveBody,
            headers: {
              'x-operation-id': '45000000-0000-4000-a000-000000000064',
              'if-match': '8',
            },
          );
          expect(requestedLeave.status, 201);
          expect(requestedLeave.body['leave']['status'], 'pending');
          expect(requestedLeave.body['leave']['details'], {
            'note': 'Synthetic leave note only',
          });
          final replayedLeave = await call(
            'POST',
            leavePath,
            token: token,
            body: leaveBody,
            headers: {
              'x-operation-id': '45000000-0000-4000-a000-000000000064',
              'if-match': '8',
            },
          );
          expect(replayedLeave.body, requestedLeave.body);
          final overlappingLeave = await call(
            'POST',
            leavePath,
            token: token,
            body: {
              ...leaveBody,
              'starts_on': '2032-04-03',
              'ends_on': '2032-04-05',
            },
            headers: {
              'x-operation-id': '45000000-0000-4000-a000-000000000065',
              'if-match': '8',
            },
          );
          expect(overlappingLeave.status, 409);
          final leaveId = requestedLeave.body['leave']['id'] as String;
          final approvedLeave = await call(
            'PATCH',
            '$leavePath/$leaveId/status',
            token: token,
            body: {'status': 'approved'},
            headers: {
              'x-operation-id': '45000000-0000-4000-a000-000000000066',
              'if-match': '1',
            },
          );
          expect(approvedLeave.status, 200);
          expect(approvedLeave.body['leave']['status'], 'approved');
          expect(approvedLeave.body['leave']['version'], 2);
          final leaves = await call('GET', leavePath, token: token);
          expect(leaves.status, 200);
          expect(leaves.body['leaves'], hasLength(1));
          expect(leaves.body['leaves'].single['status'], 'approved');
          final leaveCiphertext = await owner.execute(
            Sql.named('''
              SELECT payload_ciphertext FROM hr.employee_leave
              WHERE company_id=CAST(@company AS uuid)
                AND employee_id=CAST(@employee AS uuid)
            '''),
            parameters: {'company': firstId, 'employee': automaticEmployeeId},
          );
          expect(
            utf8.decode(
              leaveCiphertext.single[0] as List<int>,
              allowMalformed: true,
            ),
            isNot(contains('Synthetic leave note only')),
          );
          final leaveLifecycle = await owner.execute(
            Sql.named('''
              SELECT previous_status,new_status,version FROM hr.employee_leave_history
              WHERE company_id=CAST(@company AS uuid) AND employee_id=CAST(@employee AS uuid)
              ORDER BY id
            '''),
            parameters: {'company': firstId, 'employee': automaticEmployeeId},
          );
          expect(leaveLifecycle, hasLength(2));
          expect(leaveLifecycle[0][0], isNull);
          expect(leaveLifecycle[0][1], 'pending');
          expect(leaveLifecycle[1][0], 'pending');
          expect(leaveLifecycle[1][1], 'approved');

          final loanPath = '$path/$automaticEmployeeId/loans';
          const loanBody = {
            'loan_type': 'advance',
            'currency': 'LBP',
            'principal': '100.01',
            'installment_count': 3,
            'first_due_on': '2032-05-31',
            'purpose': 'Synthetic loan purpose',
          };
          final requestedLoan = await call(
            'POST',
            loanPath,
            token: token,
            body: loanBody,
            headers: {
              'x-operation-id': '45000000-0000-4000-a000-000000000067',
              'if-match': '8',
            },
          );
          expect(requestedLoan.status, 201);
          expect(requestedLoan.body['loan']['status'], 'pending');
          expect(requestedLoan.body['loan']['details']['principal'], '100.01');
          expect(requestedLoan.body['loan']['details']['installments'], [
            {'due_on': '2032-05-31', 'amount': '33.34', 'remaining': '33.34'},
            {'due_on': '2032-06-30', 'amount': '33.34', 'remaining': '33.34'},
            {'due_on': '2032-07-31', 'amount': '33.33', 'remaining': '33.33'},
          ]);
          final replayedLoan = await call(
            'POST',
            loanPath,
            token: token,
            body: loanBody,
            headers: {
              'x-operation-id': '45000000-0000-4000-a000-000000000067',
              'if-match': '8',
            },
          );
          expect(replayedLoan.body, requestedLoan.body);
          final approvedLoan = await call(
            'PATCH',
            '$loanPath/${requestedLoan.body['loan']['id']}/status',
            token: token,
            body: {'status': 'approved'},
            headers: {
              'x-operation-id': '45000000-0000-4000-a000-000000000068',
              'if-match': '1',
            },
          );
          expect(approvedLoan.status, 200);
          final partialPayment = await call(
            'POST',
            '$loanPath/${requestedLoan.body['loan']['id']}/payments',
            token: token,
            body: {
              'amount': '50.01',
              'paid_on': '2032-06-01',
              'method': 'bank',
              'reference': 'SYNTH-PMT-01',
            },
            headers: {
              'x-operation-id': '45000000-0000-4000-a000-000000000069',
              'if-match': '2',
            },
          );
          expect(partialPayment.status, 200);
          expect(partialPayment.body['loan']['status'], 'approved');
          expect(partialPayment.body['loan']['details']['balance'], '50.00');
          expect(
            partialPayment.body['loan']['details']['payments'],
            hasLength(1),
          );
          final replayedPayment = await call(
            'POST',
            '$loanPath/${requestedLoan.body['loan']['id']}/payments',
            token: token,
            body: {
              'amount': '50.01',
              'paid_on': '2032-06-01',
              'method': 'bank',
              'reference': 'SYNTH-PMT-01',
            },
            headers: {
              'x-operation-id': '45000000-0000-4000-a000-000000000069',
              'if-match': '2',
            },
          );
          expect(replayedPayment.body, partialPayment.body);
          final finalPayment = await call(
            'POST',
            '$loanPath/${requestedLoan.body['loan']['id']}/payments',
            token: token,
            body: {
              'amount': '50.00',
              'paid_on': '2032-07-15',
              'method': 'cash',
              'reference': '',
            },
            headers: {
              'x-operation-id': '45000000-0000-4000-a000-000000000070',
              'if-match': '3',
            },
          );
          expect(finalPayment.status, 200);
          expect(finalPayment.body['loan']['status'], 'paid');
          expect(finalPayment.body['loan']['details']['balance'], '0.00');
          final loanHistory = await call(
            'GET',
            '$loanPath/${requestedLoan.body['loan']['id']}/history',
            token: token,
          );
          expect(loanHistory.status, 200);
          expect(loanHistory.body['history'], hasLength(4));
          expect(loanHistory.body['history'].map((row) => row['action']), [
            'paid',
            'payment_recorded',
            'approved',
            'requested',
          ]);
          final loanCiphertext = await owner.execute(
            Sql.named('''
              SELECT payload_ciphertext FROM hr.employee_loan
              WHERE company_id=CAST(@company AS uuid)
                AND employee_id=CAST(@employee AS uuid)
            '''),
            parameters: {'company': firstId, 'employee': automaticEmployeeId},
          );
          expect(
            utf8.decode(
              loanCiphertext.single[0] as List<int>,
              allowMalformed: true,
            ),
            isNot(contains('Synthetic loan purpose')),
          );

          final assetsPath = '$path/$automaticEmployeeId/assets';
          const assetBody = {
            'asset_type': 'equipment',
            'assigned_on': '2032-06-01',
            'expected_return_on': '2033-06-01',
            'details': {
              'name': 'Synthetic laptop',
              'asset_tag': 'SYNTH-ASSET-01',
              'serial_number': 'SYNTH-SERIAL-01',
              'model': 'Synthetic model',
              'note': 'Synthetic assignment note',
            },
          };
          final assignedAsset = await call(
            'POST',
            assetsPath,
            token: token,
            body: assetBody,
            headers: {
              'x-operation-id': '45000000-0000-4000-a000-000000000071',
              'if-match': '8',
            },
          );
          expect(assignedAsset.status, 201);
          expect(assignedAsset.body['asset']['status'], 'assigned');
          expect(
            assignedAsset.body['asset']['details']['name'],
            'Synthetic laptop',
          );
          final replayedAsset = await call(
            'POST',
            assetsPath,
            token: token,
            body: assetBody,
            headers: {
              'x-operation-id': '45000000-0000-4000-a000-000000000071',
              'if-match': '8',
            },
          );
          expect(replayedAsset.body, assignedAsset.body);
          final assetId = assignedAsset.body['asset']['id'] as String;
          final returnedAsset = await call(
            'PATCH',
            '$assetsPath/$assetId/status',
            token: token,
            body: {'status': 'returned', 'note': 'Synthetic handover received'},
            headers: {
              'x-operation-id': '45000000-0000-4000-a000-000000000072',
              'if-match': '1',
            },
          );
          expect(returnedAsset.status, 200);
          expect(returnedAsset.body['asset']['status'], 'returned');
          expect(returnedAsset.body['asset']['version'], 2);
          final listedAssets = await call('GET', assetsPath, token: token);
          expect(listedAssets.status, 200);
          expect(listedAssets.body['assets'], hasLength(1));
          expect(listedAssets.body['assets'].single['status'], 'returned');
          final assetHistory = await call(
            'GET',
            '$assetsPath/$assetId/history',
            token: token,
          );
          expect(assetHistory.status, 200);
          expect(assetHistory.body['history'].map((row) => row['action']), [
            'returned',
            'assigned',
          ]);
          expect(
            assetHistory.body['history'].first['details']['note'],
            'Synthetic handover received',
          );
          final assetCiphertext = await owner.execute(
            Sql.named('''
              SELECT payload_ciphertext FROM hr.employee_asset
              WHERE company_id=CAST(@company AS uuid)
                AND employee_id=CAST(@employee AS uuid)
            '''),
            parameters: {'company': firstId, 'employee': automaticEmployeeId},
          );
          final encryptedAsset = utf8.decode(
            assetCiphertext.single[0] as List<int>,
            allowMalformed: true,
          );
          expect(encryptedAsset, isNot(contains('Synthetic laptop')));
          expect(encryptedAsset, isNot(contains('SYNTH-SERIAL-01')));
          expect(
            encryptedAsset,
            isNot(contains('Synthetic handover received')),
          );

          final performancePath = '$path/$automaticEmployeeId/performance';
          const reviewBody = {
            'review_period': 'quarterly',
            'period_start': '2032-04-01',
            'period_end': '2032-06-30',
            'overall_rating': 4,
            'details': {
              'summary': 'Synthetic review summary',
              'strengths': 'Synthetic collaboration strength',
              'development_areas': 'Synthetic planning improvement',
              'next_goals': 'Synthetic quarterly goal',
              'employee_comments': 'Synthetic employee response',
            },
          };
          final recordedReview = await call(
            'POST',
            performancePath,
            token: token,
            body: reviewBody,
            headers: {
              'x-operation-id': '45000000-0000-4000-a000-000000000073',
              'if-match': '8',
            },
          );
          expect(recordedReview.status, 201);
          expect(recordedReview.body['review']['overall_rating'], 4);
          expect(
            recordedReview.body['review']['details']['summary'],
            'Synthetic review summary',
          );
          final replayedReview = await call(
            'POST',
            performancePath,
            token: token,
            body: reviewBody,
            headers: {
              'x-operation-id': '45000000-0000-4000-a000-000000000073',
              'if-match': '8',
            },
          );
          expect(replayedReview.body, recordedReview.body);
          final reviewId = recordedReview.body['review']['id'] as String;
          final performanceReviews = await call(
            'GET',
            performancePath,
            token: token,
          );
          expect(performanceReviews.status, 200);
          expect(performanceReviews.body['reviews'], hasLength(1));
          expect(
            performanceReviews.body['reviews'].single['review_period'],
            'quarterly',
          );
          final performanceHistory = await call(
            'GET',
            '$performancePath/$reviewId/history',
            token: token,
          );
          expect(performanceHistory.status, 200);
          expect(performanceHistory.body['history'], hasLength(1));
          expect(
            performanceHistory.body['history'].single['action'],
            'recorded',
          );
          final reviewCiphertext = await owner.execute(
            Sql.named('''
              SELECT payload_ciphertext FROM hr.employee_performance_review
              WHERE company_id=CAST(@company AS uuid)
                AND employee_id=CAST(@employee AS uuid)
            '''),
            parameters: {'company': firstId, 'employee': automaticEmployeeId},
          );
          final encryptedReview = utf8.decode(
            reviewCiphertext.single[0] as List<int>,
            allowMalformed: true,
          );
          expect(encryptedReview, isNot(contains('Synthetic review summary')));
          expect(
            encryptedReview,
            isNot(contains('Synthetic employee response')),
          );
          final reviewAudit = await owner.execute(
            Sql.named('''
              SELECT details::text FROM hr.audit_event
              WHERE user_id=CAST(@actor AS uuid)
                AND resource_id=CAST(@employee AS uuid)
                AND action='employee.performance_review_recorded'
            '''),
            parameters: {'actor': id, 'employee': automaticEmployeeId},
          );
          expect(reviewAudit, hasLength(1));
          expect(
            reviewAudit.single[0],
            isNot(contains('Synthetic review summary')),
          );

          final trainingPath = '$path/$automaticEmployeeId/training';
          const trainingBody = {
            'training_type': 'internal',
            'status': 'planned',
            'starts_on': '2032-08-01',
            'ends_on': '2032-08-02',
            'duration_hours': 8,
            'details': {
              'course_name': 'Synthetic Workplace Safety',
              'provider': 'Synthetic Training Office',
              'instructor': 'Synthetic Instructor',
              'certificate_reference': 'SYNTH-CERT-01',
              'result': 'Synthetic pass',
              'note': 'Synthetic training note',
            },
          };
          final recordedTraining = await call(
            'POST',
            trainingPath,
            token: token,
            body: trainingBody,
            headers: {
              'x-operation-id': '45000000-0000-4000-a000-000000000074',
              'if-match': '8',
            },
          );
          expect(recordedTraining.status, 201);
          expect(recordedTraining.body['training']['status'], 'planned');
          expect(recordedTraining.body['training']['duration_hours'], 8);
          final replayedTraining = await call(
            'POST',
            trainingPath,
            token: token,
            body: trainingBody,
            headers: {
              'x-operation-id': '45000000-0000-4000-a000-000000000074',
              'if-match': '8',
            },
          );
          expect(replayedTraining.body, recordedTraining.body);
          final trainingId = recordedTraining.body['training']['id'] as String;
          final startedTraining = await call(
            'PATCH',
            '$trainingPath/$trainingId/status',
            token: token,
            body: {
              'status': 'in_progress',
              'note': 'Synthetic training started',
            },
            headers: {
              'x-operation-id': '45000000-0000-4000-a000-000000000075',
              'if-match': '1',
            },
          );
          expect(startedTraining.status, 200);
          expect(startedTraining.body['training']['status'], 'in_progress');
          expect(startedTraining.body['training']['version'], 2);
          final completedTraining = await call(
            'PATCH',
            '$trainingPath/$trainingId/status',
            token: token,
            body: {
              'status': 'completed',
              'note': 'Synthetic completion confirmed',
            },
            headers: {
              'x-operation-id': '45000000-0000-4000-a000-000000000076',
              'if-match': '2',
            },
          );
          expect(completedTraining.status, 200);
          expect(completedTraining.body['training']['status'], 'completed');
          expect(completedTraining.body['training']['version'], 3);
          final invalidTrainingTransition = await call(
            'PATCH',
            '$trainingPath/$trainingId/status',
            token: token,
            body: {'status': 'in_progress'},
            headers: {
              'x-operation-id': '45000000-0000-4000-a000-000000000077',
              'if-match': '3',
            },
          );
          expect(invalidTrainingTransition.status, 409);
          final listedTraining = await call('GET', trainingPath, token: token);
          expect(listedTraining.status, 200);
          expect(listedTraining.body['training'], hasLength(1));
          expect(listedTraining.body['training'].single['status'], 'completed');
          expect(
            listedTraining.body['training'].single['details']['course_name'],
            'Synthetic Workplace Safety',
          );
          final trainingHistory = await call(
            'GET',
            '$trainingPath/$trainingId/history',
            token: token,
          );
          expect(trainingHistory.status, 200);
          expect(trainingHistory.body['history'].map((row) => row['action']), [
            'status_changed',
            'status_changed',
            'recorded',
          ]);
          final trainingCiphertext = await owner.execute(
            Sql.named('''
              SELECT payload_ciphertext FROM hr.employee_training_record
              WHERE company_id=CAST(@company AS uuid)
                AND employee_id=CAST(@employee AS uuid)
            '''),
            parameters: {'company': firstId, 'employee': automaticEmployeeId},
          );
          final encryptedTraining = utf8.decode(
            trainingCiphertext.single[0] as List<int>,
            allowMalformed: true,
          );
          expect(
            encryptedTraining,
            isNot(contains('Synthetic Workplace Safety')),
          );
          expect(encryptedTraining, isNot(contains('SYNTH-CERT-01')));

          final disciplinaryPath = '$path/$automaticEmployeeId/disciplinary';
          const disciplinaryBody = {
            'record_type': 'other',
            'recorded_on': '2032-09-01',
            'follow_up_on': '2032-09-15',
            'details': {
              'summary': 'Synthetic internal record summary',
              'employee_response': 'Synthetic employee response',
              'management_notes': 'Synthetic management notes',
              'action_recorded': 'Synthetic internal follow-up',
              'case_reference': 'SYNTH-CASE-01',
            },
          };
          final recordedDisciplinary = await call(
            'POST',
            disciplinaryPath,
            token: token,
            body: disciplinaryBody,
            headers: {
              'x-operation-id': '45000000-0000-4000-a000-000000000078',
              'if-match': '8',
            },
          );
          expect(recordedDisciplinary.status, 201);
          expect(recordedDisciplinary.body['record']['status'], 'open');
          expect(
            recordedDisciplinary.body['record']['details']['employee_response'],
            'Synthetic employee response',
          );
          final replayedDisciplinary = await call(
            'POST',
            disciplinaryPath,
            token: token,
            body: disciplinaryBody,
            headers: {
              'x-operation-id': '45000000-0000-4000-a000-000000000078',
              'if-match': '8',
            },
          );
          expect(replayedDisciplinary.body, recordedDisciplinary.body);
          final disciplinaryId =
              recordedDisciplinary.body['record']['id'] as String;
          final closedDisciplinary = await call(
            'PATCH',
            '$disciplinaryPath/$disciplinaryId/status',
            token: token,
            body: {'status': 'closed', 'note': 'Synthetic closure note'},
            headers: {
              'x-operation-id': '45000000-0000-4000-a000-000000000079',
              'if-match': '1',
            },
          );
          expect(closedDisciplinary.status, 200);
          expect(closedDisciplinary.body['record']['status'], 'closed');
          expect(closedDisciplinary.body['record']['version'], 2);
          final listedDisciplinary = await call(
            'GET',
            disciplinaryPath,
            token: token,
          );
          expect(listedDisciplinary.status, 200);
          expect(listedDisciplinary.body['records'], hasLength(1));
          expect(listedDisciplinary.body['records'].single['status'], 'closed');
          final disciplinaryHistory = await call(
            'GET',
            '$disciplinaryPath/$disciplinaryId/history',
            token: token,
          );
          expect(disciplinaryHistory.status, 200);
          expect(
            disciplinaryHistory.body['history'].map((row) => row['action']),
            ['closed', 'recorded'],
          );
          final disciplinaryCiphertext = await owner.execute(
            Sql.named('''
              SELECT payload_ciphertext FROM hr.employee_disciplinary_record
              WHERE company_id=CAST(@company AS uuid)
                AND employee_id=CAST(@employee AS uuid)
            '''),
            parameters: {'company': firstId, 'employee': automaticEmployeeId},
          );
          final encryptedDisciplinary = utf8.decode(
            disciplinaryCiphertext.single[0] as List<int>,
            allowMalformed: true,
          );
          expect(
            encryptedDisciplinary,
            isNot(contains('Synthetic internal record summary')),
          );
          expect(
            encryptedDisciplinary,
            isNot(contains('Synthetic employee response')),
          );

          final invalidContract = await call(
            'POST',
            contractPath,
            token: token,
            body: {
              'contract_type': 'fixed_term',
              'starts_on': '2025-02-01',
              'ends_on': '2025-01-31',
              'details': contractDetails,
            },
            headers: {
              'x-operation-id': '45000000-0000-4000-a000-000000000056',
              'if-match': '6',
            },
          );
          expect(invalidContract.status, 400);
          final invalidContractCurrency = await call(
            'POST',
            contractPath,
            token: token,
            body: {
              'contract_type': 'fixed_term',
              'starts_on': '2025-02-01',
              'ends_on': '2025-12-31',
              'details': {...contractDetails, 'salary_currency': 'ILS'},
            },
            headers: {
              'x-operation-id': '45000000-0000-4000-a000-000000000059',
              'if-match': '6',
            },
          );
          expect(invalidContractCurrency.status, 400);

          final employeeRowsForPromotion = await call(
            'GET',
            path,
            token: token,
          );
          final promotionEmployee =
              (employeeRowsForPromotion.body['employees'] as List)
                  .cast<Map<String, dynamic>>()
                  .singleWhere((row) => row['id'] == automaticEmployeeId);
          final promotionVersion = promotionEmployee['version'] as int;
          final previousTitle =
              (promotionEmployee['personal']
                      as Map<String, dynamic>)['job_title']
                  as String;
          final promotionPath = '$path/$automaticEmployeeId/promotions';
          const promotionBody = {
            'effective_from': '2024-10-01',
            'new_title': 'Synthetic Operations Manager',
            'reason': 'Synthetic promotion justification',
          };
          const promotionOperation = '45000000-0000-4000-a000-000000000080';
          final promotion = await call(
            'POST',
            promotionPath,
            token: token,
            body: promotionBody,
            headers: {
              'x-operation-id': promotionOperation,
              'if-match': '$promotionVersion',
            },
          );
          expect(promotion.status, 201);
          expect(promotion.body['promotion'], isNot(contains('title_assignment')));
          expect(promotion.body['promotion'], isNot(contains('compensation')));
          expect(
            promotion.body['promotion']['employee_version'],
            promotionVersion + 1,
          );
          final promotionReplay = await call(
            'POST',
            promotionPath,
            token: token,
            body: promotionBody,
            headers: {
              'x-operation-id': promotionOperation,
              'if-match': '$promotionVersion',
            },
          );
          expect(promotionReplay.body, promotion.body);
          final promotions = await call('GET', promotionPath, token: token);
          expect(promotions.status, 200);
          expect(promotions.body['promotions'], hasLength(1));
          expect(
            promotions.body['promotions'].single['previous_title'],
            previousTitle,
          );
          expect(
            promotions.body['promotions'].single['new_title'],
            promotionBody['new_title'],
          );
          expect(
            promotions.body['promotions'].single['reason'],
            promotionBody['reason'],
          );
          final promotedDirectory = await call('GET', path, token: token);
          final promotedEmployee = (promotedDirectory.body['employees'] as List)
              .cast<Map<String, dynamic>>()
              .singleWhere((row) => row['id'] == automaticEmployeeId);
          expect(promotedEmployee['version'], promotionVersion + 1);
          expect(
            promotedEmployee['personal']['job_title'],
            promotionBody['new_title'],
          );
          final rejectedFuturePromotion = await call(
            'POST',
            promotionPath,
            token: token,
            body: {...promotionBody, 'effective_from': '2099-01-01'},
            headers: {
              'x-operation-id': '45000000-0000-4000-a000-000000000081',
              'if-match': '${promotionVersion + 1}',
            },
          );
          expect(rejectedFuturePromotion.status, 400);
          final stalePromotion = await call(
            'POST',
            promotionPath,
            token: token,
            body: {...promotionBody, 'new_title': 'Synthetic Director'},
            headers: {
              'x-operation-id': '45000000-0000-4000-a000-000000000082',
              'if-match': '$promotionVersion',
            },
          );
          expect(stalePromotion.status, 409);
          final promotionCiphertext = await owner.execute(
            Sql.named('''
              SELECT payload_ciphertext FROM hr.employee_promotion
              WHERE company_id=CAST(@company AS uuid)
                AND employee_id=CAST(@employee AS uuid)
            '''),
            parameters: {'company': firstId, 'employee': automaticEmployeeId},
          );
          final encryptedPromotion = utf8.decode(
            promotionCiphertext.single[0] as List<int>,
            allowMalformed: true,
          );
          expect(
            encryptedPromotion,
            isNot(contains('Synthetic Operations Manager')),
          );
          expect(
            encryptedPromotion,
            isNot(contains('Synthetic promotion justification')),
          );
          final promotionAudit = await owner.execute(
            Sql.named('''
              SELECT details::text FROM hr.audit_event
              WHERE user_id=CAST(@actor AS uuid)
                AND resource_id=CAST(@employee AS uuid)
                AND action='employee.promoted'
            '''),
            parameters: {'actor': id, 'employee': automaticEmployeeId},
          );
          expect(promotionAudit, hasLength(1));
          expect(
            promotionAudit.single[0],
            isNot(contains('Synthetic Operations Manager')),
          );
          expect(
            promotionAudit.single[0],
            isNot(contains('Synthetic promotion justification')),
          );
          await owner.execute(
            Sql.named('''
              DELETE FROM hr.role_permission
              WHERE company_id=CAST(@company AS uuid)
                AND role_code='test_reader'
                AND permission='employee.read_sensitive'
            '''),
            parameters: {'company': firstId},
          );
          expect((await call('GET', promotionPath, token: token)).status, 403);
          await owner.execute(
            Sql.named('''
              INSERT INTO hr.role_permission(company_id,role_code,permission)
              VALUES(CAST(@company AS uuid),'test_reader','employee.read_sensitive')
            '''),
            parameters: {'company': firstId},
          );

          final schedulePath = '$path/$automaticEmployeeId/work-schedules';
          const scheduleBody = {
            'effective_from': '2026-12-01',
            'name': 'Synthetic overnight warehouse shift',
            'type': 'night',
            'weekdays': [1, 2, 3, 4, 5],
            'start_time': '22:00',
            'end_time': '06:00',
            'ends_next_day': true,
            'reason': 'Synthetic schedule change note',
          };
          const scheduleOperation = '45000000-0000-4000-a000-000000000090';
          final schedule = await call(
            'POST',
            schedulePath,
            token: token,
            body: scheduleBody,
            headers: {
              'x-operation-id': scheduleOperation,
              'if-match': '${promotionVersion + 1}',
            },
          );
          expect(schedule.status, 201);
          expect(
            schedule.body['change']['employee_version'],
            promotionVersion + 2,
          );
          final scheduleReplay = await call(
            'POST',
            schedulePath,
            token: token,
            body: scheduleBody,
            headers: {
              'x-operation-id': scheduleOperation,
              'if-match': '${promotionVersion + 1}',
            },
          );
          expect(scheduleReplay.body, schedule.body);
          final scheduleHistory = await call('GET', schedulePath, token: token);
          expect(scheduleHistory.status, 200);
          expect(scheduleHistory.body['changes'], hasLength(1));
          expect(
            scheduleHistory.body['changes'].single['name'],
            scheduleBody['name'],
          );
          expect(scheduleHistory.body['changes'].single['weekdays'], [
            1,
            2,
            3,
            4,
            5,
          ]);
          expect(
            scheduleHistory.body['changes'].single['ends_next_day'],
            isTrue,
          );
          expect(
            scheduleHistory.body['changes'].single['reason'],
            scheduleBody['reason'],
          );
          final encryptedSchedule = await owner.execute(
            Sql.named('''
              SELECT payload_ciphertext FROM hr.employee_work_schedule_change
              WHERE company_id=CAST(@company AS uuid)
                AND employee_id=CAST(@employee AS uuid)
            '''),
            parameters: {'company': firstId, 'employee': automaticEmployeeId},
          );
          final scheduleCiphertext = utf8.decode(
            encryptedSchedule.single[0] as List<int>,
            allowMalformed: true,
          );
          expect(scheduleCiphertext, isNot(contains(scheduleBody['name'])));
          expect(scheduleCiphertext, isNot(contains(scheduleBody['reason'])));
          final scheduleAudit = await owner.execute(
            Sql.named('''
              SELECT details::text FROM hr.audit_event
              WHERE user_id=CAST(@actor AS uuid)
                AND resource_id=CAST(@employee AS uuid)
                AND action='employee.work_schedule_changed'
            '''),
            parameters: {'actor': id, 'employee': automaticEmployeeId},
          );
          expect(scheduleAudit, hasLength(1));
          expect(
            scheduleAudit.single[0],
            isNot(contains(scheduleBody['name'])),
          );
          expect(
            scheduleAudit.single[0],
            isNot(contains(scheduleBody['reason'])),
          );
          final invalidSchedule = await call(
            'POST',
            schedulePath,
            token: token,
            body: {...scheduleBody, 'end_time': '23:30'},
            headers: {
              'x-operation-id': '45000000-0000-4000-a000-000000000091',
              'if-match': '${promotionVersion + 2}',
            },
          );
          expect(invalidSchedule.status, 400);
          final staleSchedule = await call(
            'POST',
            schedulePath,
            token: token,
            body: {...scheduleBody, 'name': 'Another synthetic schedule'},
            headers: {
              'x-operation-id': '45000000-0000-4000-a000-000000000092',
              'if-match': '${promotionVersion + 1}',
            },
          );
          expect(staleSchedule.status, 409);
          await owner.execute(
            Sql.named('''
              DELETE FROM hr.role_permission
              WHERE company_id=CAST(@company AS uuid)
                AND role_code='test_reader'
                AND permission='employee.read_sensitive'
            '''),
            parameters: {'company': firstId},
          );
          expect((await call('GET', schedulePath, token: token)).status, 403);
          await owner.execute(
            Sql.named('''
              INSERT INTO hr.role_permission(company_id,role_code,permission)
              VALUES(CAST(@company AS uuid),'test_reader','employee.read_sensitive')
            '''),
            parameters: {'company': firstId},
          );

          final suspending = await call(
            'PATCH',
            '$path/$employeeId/status',
            token: token,
            body: {'status': 'suspended'},
            headers: {
              'x-operation-id': '45000000-0000-4000-a000-000000000005',
              'if-match': '2',
            },
          );
          expect(suspending.status, 200);
          expect(suspending.body['employee']['version'], 3);
          expect(
            (await call(
              'PATCH',
              '$path/$employeeId/status',
              token: token,
              body: {'status': 'active'},
              headers: {
                'x-operation-id': '45000000-0000-4000-a000-000000000006',
                'if-match': '2',
              },
            )).status,
            409,
          );
          final active = await call(
            'PATCH',
            '$path/$employeeId/status',
            token: token,
            body: {'status': 'active'},
            headers: {
              'x-operation-id': '45000000-0000-4000-a000-000000000007',
              'if-match': '3',
            },
          );
          final terminated = await call(
            'PATCH',
            '$path/$employeeId/status',
            token: token,
            body: {'status': 'terminated'},
            headers: {
              'x-operation-id': '45000000-0000-4000-a000-000000000008',
              'if-match': '4',
            },
          );
          final transferBranch = await call(
            'POST',
            '/v1/companies/$firstId/branches',
            token: token,
            body: {
              'code': 'R$suffix'.toUpperCase(),
              'name_ar': 'فرع نقل اصطناعي',
              'name_en': 'Synthetic transfer branch',
              'name_fr': 'Succursale de transfert synthétique',
            },
            headers: {'x-operation-id': '45000000-0000-4000-a000-000000000018'},
          );
          expect(transferBranch.status, 201);
          final transferBranchId = transferBranch.body['branch']['id'];
          final terminatedTransfer = await call(
            'PATCH',
            '$path/$employeeId/transfer',
            token: token,
            body: {
              'branch_id': transferBranchId,
              'organization_unit_id': null,
            },
            headers: {
              'x-operation-id': '45000000-0000-4000-a000-000000000020',
              'if-match': '5',
            },
          );
          expect(terminatedTransfer.status, 409);
          expect(terminatedTransfer.body['error'], 'employee_conflict');
          final rehired = await call(
            'PATCH',
            '$path/$employeeId/status',
            token: token,
            body: {'status': 'active', 'hire_date': '2024-09-10'},
            headers: {
              'x-operation-id': '45000000-0000-4000-a000-000000000009',
              'if-match': '5',
            },
          );
          expect(active.status, 200);
          expect(terminated.status, 200);
          expect(rehired.status, 200);
          expect(rehired.body['employee']['hire_date'], '2024-09-10');
          expect(rehired.body['employee']['version'], 6);

          final transferred = await call(
            'PATCH',
            '$path/$employeeId/transfer',
            token: token,
            body: {'branch_id': transferBranchId, 'organization_unit_id': null},
            headers: {
              'x-operation-id': '45000000-0000-4000-a000-000000000019',
              'if-match': '6',
            },
          );
          expect(transferred.status, 200);
          expect(transferred.body['employee']['version'], 7);
          expect(transferred.body['employee']['branch_id'], transferBranchId);
          expect(transferred.body['employee']['organization_unit_id'], isNull);

          final transferReplay = await call(
            'PATCH',
            '$path/$employeeId/transfer',
            token: token,
            body: {'branch_id': transferBranchId, 'organization_unit_id': null},
            headers: {
              'x-operation-id': '45000000-0000-4000-a000-000000000019',
              'if-match': '6',
            },
          );
          expect(transferReplay.status, 200);
          expect(transferReplay.body, transferred.body);

          final conflictingTransferReplay = await call(
            'PATCH',
            '$path/$employeeId/transfer',
            token: token,
            body: {'branch_id': null, 'organization_unit_id': null},
            headers: {
              'x-operation-id': '45000000-0000-4000-a000-000000000019',
              'if-match': '6',
            },
          );
          expect(conflictingTransferReplay.status, 409);

          final staleTransfer = await call(
            'PATCH',
            '$path/$employeeId/transfer',
            token: token,
            body: {'branch_id': null, 'organization_unit_id': null},
            headers: {
              'x-operation-id': '45000000-0000-4000-a000-000000000021',
              'if-match': '6',
            },
          );
          expect(staleTransfer.status, 409);

          final otherCompanyId = (await owner.execute(
            "SELECT id::text FROM hr.company WHERE code='SYNTH_B'",
          )).single.first as String;
          final otherCompanyRouteTransfer = await call(
            'PATCH',
            '/v1/companies/$otherCompanyId/employees/$employeeId/transfer',
            token: token,
            body: {'branch_id': null, 'organization_unit_id': null},
            headers: {
              'x-operation-id': '45000000-0000-4000-a000-000000000025',
              'if-match': '7',
            },
          );
          expect(otherCompanyRouteTransfer.status, 403);
          final foreignBranch = await owner.runTx((tx) async {
            final rows = await tx.execute(
              Sql.named('''
                INSERT INTO hr.branch(company_id,code,name_ar,name_en,name_fr)
                VALUES(CAST(@company AS uuid),@code,'فرع خارجي','Foreign branch','Succursale externe')
                RETURNING id::text
              '''),
              parameters: {
                'company': otherCompanyId,
                'code': 'X$suffix'.toUpperCase(),
              },
            );
            return rows.single.first as String;
          });
          try {
            final tenantTransfer = await call(
              'PATCH',
              '$path/$employeeId/transfer',
              token: token,
              body: {'branch_id': foreignBranch, 'organization_unit_id': null},
              headers: {
                'x-operation-id': '45000000-0000-4000-a000-000000000022',
                'if-match': '7',
              },
            );
            expect(tenantTransfer.status, 409);
            expect(tenantTransfer.body['error'], 'employee_conflict');
          } finally {
            await owner.execute(
              Sql.named('DELETE FROM hr.branch WHERE id=CAST(@branch AS uuid)'),
              parameters: {'branch': foreignBranch},
            );
          }

          await owner.execute(
            Sql.named('''
              DELETE FROM hr.role_permission
              WHERE company_id=CAST(@company AS uuid)
                AND role_code='test_reader' AND permission='employee.manage'
            '''),
            parameters: {'company': firstId},
          );
          final forbiddenTransfer = await call(
            'PATCH',
            '$path/$employeeId/transfer',
            token: token,
            body: {'branch_id': null, 'organization_unit_id': null},
            headers: {
              'x-operation-id': '45000000-0000-4000-a000-000000000023',
              'if-match': '7',
            },
          );
          expect(forbiddenTransfer.status, 403);
          await owner.execute(
            Sql.named('''
              INSERT INTO hr.role_permission(company_id,role_code,permission)
              VALUES(CAST(@company AS uuid),'test_reader','employee.manage')
            '''),
            parameters: {'company': firstId},
          );

          final noOpTransfer = await call(
            'PATCH',
            '$path/$employeeId/transfer',
            token: token,
            body: {
              'branch_id': transferBranchId,
              'organization_unit_id': null,
            },
            headers: {
              'x-operation-id': '45000000-0000-4000-a000-000000000024',
              'if-match': '7',
            },
          );
          expect(noOpTransfer.status, 409);

          final transferRow = (await owner.execute(
            Sql.named('''
              SELECT branch_id::text,organization_unit_id::text,version
              FROM hr.employee WHERE company_id=CAST(@company AS uuid)
                AND id=CAST(@employee AS uuid)
            '''),
            parameters: {'company': firstId, 'employee': employeeId},
          )).single;
          expect(transferRow[0], transferBranchId);
          expect(transferRow[1], isNull);
          expect(transferRow[2], 7);
          final transferHistoryCount = await owner.execute(
            Sql.named('''
              SELECT count(*)::int FROM hr.employee_history
              WHERE company_id=CAST(@company AS uuid)
                AND employee_id=CAST(@employee AS uuid) AND action='transferred'
            '''),
            parameters: {'company': firstId, 'employee': employeeId},
          );
          expect(transferHistoryCount.single[0], 1);
          final transferAuditCount = await owner.execute(
            Sql.named('''
              SELECT count(*)::int FROM hr.audit_event
              WHERE company_id=CAST(@company AS uuid)
                AND user_id=CAST(@actor AS uuid)
                AND resource_id=CAST(@employee AS uuid)
                AND action='employee.transferred'
            '''),
            parameters: {
              'company': firstId,
              'actor': id,
              'employee': employeeId,
            },
          );
          expect(transferAuditCount.single[0], 1);
          final archived = await call(
            'DELETE',
            '$path/$employeeId',
            token: token,
            headers: {
              'x-operation-id': '45000000-0000-4000-a000-000000000010',
              'if-match': '7',
            },
          );
          expect(archived.status, 204);
          final history = await call(
            'GET',
            '$path/$employeeId/history',
            token: token,
          );
          expect(history.status, 200);
          final entries = history.body['history'] as List;
          expect(entries.map((entry) => entry['action']), [
            'archived',
            'transferred',
            'rehired',
            'terminated',
            'reactivated',
            'suspended',
            'updated',
            'created',
          ]);
          expect(
            ((await call('GET', path, token: token)).body['employees'] as List)
                .where((employee) => employee['id'] == automaticEmployeeId),
            hasLength(1),
          );

          final revisionEmployeeRows = await call('GET', path, token: token);
          final revisionEmployee =
              (revisionEmployeeRows.body['employees'] as List)
                  .cast<Map<String, dynamic>>()
                  .singleWhere((row) => row['id'] == automaticEmployeeId);
          final revisionEmployeeVersion = revisionEmployee['version'] as int;
          final revisionContractDetails = {...contractDetails, 'signed': false};
          final revisionContract = await call(
            'POST',
            contractPath,
            token: token,
            body: {
              'contract_type': 'fixed_term',
              'starts_on': '2026-01-01',
              'ends_on': '2026-11-30',
              'details': revisionContractDetails,
            },
            headers: {
              'x-operation-id': '45000000-0000-4000-a000-000000000081',
              'if-match': '$revisionEmployeeVersion',
            },
          );
          expect(revisionContract.status, 201);
          expect(revisionContract.body['contract']['status'], 'draft');
          final revisionContractId =
              revisionContract.body['contract']['id'] as String;
          final revisionsPath = '$contractPath/$revisionContractId/revisions';
          final originalRevisions = await call(
            'GET',
            revisionsPath,
            token: token,
          );
          expect(originalRevisions.status, 200);
          expect(originalRevisions.body['revisions'], hasLength(1));
          expect(
            originalRevisions.body['revisions'].single['revision_type'],
            'original',
          );
          expect(
            originalRevisions.body['revisions'].single['details'],
            revisionContractDetails,
          );
          final amendedDetails = {
            ...contractDetails,
            'salary_amount': '2600.00',
            'terms': 'Synthetic amended terms only',
            'signed': false,
          };
          final amendmentBody = {
            'revision_type': 'amendment',
            'effective_on': '2026-12-01',
            'summary': 'Synthetic salary amendment',
            'details': amendedDetails,
          };
          const amendmentOperation = '45000000-0000-4000-a000-000000000082';
          final amendment = await call(
            'POST',
            revisionsPath,
            token: token,
            body: amendmentBody,
            headers: {'x-operation-id': amendmentOperation, 'if-match': '1'},
          );
          expect(amendment.status, 201);
          expect(amendment.body['revision']['revision_no'], 2);
          expect(amendment.body['revision']['version'], 2);
          expect(amendment.body['revision']['status'], 'draft');
          expect(amendment.body['revision']['details'], amendedDetails);
          final amendmentReplay = await call(
            'POST',
            revisionsPath,
            token: token,
            body: amendmentBody,
            headers: {'x-operation-id': amendmentOperation, 'if-match': '1'},
          );
          expect(amendmentReplay.body, amendment.body);
          final appendixedDetails = {
            ...amendedDetails,
            'additional_clauses':
                'Synthetic additional clause\nSynthetic appendix terms',
          };
          final appendix = await call(
            'POST',
            revisionsPath,
            token: token,
            body: {
              'revision_type': 'appendix',
              'effective_on': '2027-01-01',
              'summary': 'Synthetic contract appendix',
              'details': appendixedDetails,
            },
            headers: {
              'x-operation-id': '45000000-0000-4000-a000-000000000083',
              'if-match': '2',
            },
          );
          expect(appendix.status, 201);
          expect(appendix.body['revision']['revision_no'], 3);
          final revisionHistory = await call(
            'GET',
            revisionsPath,
            token: token,
          );
          expect(revisionHistory.body['revisions'], hasLength(3));
          expect(
            revisionHistory.body['revisions'].map((row) => row['revision_no']),
            [3, 2, 1],
          );
          expect(
            revisionHistory.body['revisions'][1]['summary'],
            'Synthetic salary amendment',
          );
          expect(
            revisionHistory.body['revisions'].last['details'],
            revisionContractDetails,
          );
          expect(
            (await call(
              'POST',
              revisionsPath,
              token: token,
              body: amendmentBody,
              headers: {
                'x-operation-id': '45000000-0000-4000-a000-000000000084',
                'if-match': '1',
              },
            )).status,
            409,
          );
          await owner.execute(
            Sql.named(
              "DELETE FROM hr.role_permission WHERE company_id=CAST(@company AS uuid) AND role_code='test_reader' AND permission='employee.read_sensitive'",
            ),
            parameters: {'company': firstId},
          );
          try {
            expect(
              (await call('GET', revisionsPath, token: token)).status,
              403,
            );
            expect(
              (await call(
                'POST',
                revisionsPath,
                token: token,
                body: amendmentBody,
                headers: {
                  'x-operation-id': '45000000-0000-4000-a000-000000000085',
                  'if-match': '3',
                },
              )).status,
              403,
            );
          } finally {
            await owner.execute(
              Sql.named(
                "INSERT INTO hr.role_permission(company_id,role_code,permission) VALUES(CAST(@company AS uuid),'test_reader','employee.read_sensitive') ON CONFLICT DO NOTHING",
              ),
              parameters: {'company': firstId},
            );
          }
          final revisionCiphertext = await owner.execute(
            Sql.named('''
              SELECT payload_ciphertext,summary_ciphertext
              FROM hr.employee_contract_revision
              WHERE company_id=CAST(@company AS uuid)
                AND employee_id=CAST(@employee AS uuid)
                AND contract_id=CAST(@contract AS uuid)
                AND revision_no=2
            '''),
            parameters: {
              'company': firstId,
              'employee': automaticEmployeeId,
              'contract': revisionContractId,
            },
          );
          for (final value in revisionCiphertext.single) {
            final text = utf8.decode(value as List<int>, allowMalformed: true);
            expect(text, isNot(contains('Synthetic salary amendment')));
            expect(text, isNot(contains('Synthetic Operations Lead')));
          }
          final submitAfterChanges = await call(
            'POST',
            '$contractPath/$revisionContractId/approvals',
            token: token,
            body: {'decision': 'submit'},
            headers: {
              'x-operation-id': '45000000-0000-4000-a000-000000000108',
              'if-match': '3',
            },
          );
          expect(submitAfterChanges.status, 201);
          final approvedAfterChanges = await call(
            'POST',
            '$contractPath/$revisionContractId/approvals',
            token: await loginApprover(),
            body: {'decision': 'approve'},
            headers: {
              'x-operation-id': '45000000-0000-4000-a000-000000000109',
              'if-match': '3',
            },
          );
          expect(approvedAfterChanges.status, 200);
          final signedForRenewal = await call(
            'PATCH',
            '$contractPath/$revisionContractId/status',
            token: token,
            body: {'status': 'signed'},
            headers: {
              'x-operation-id': '45000000-0000-4000-a000-000000000086',
              'if-match': '3',
            },
          );
          expect(signedForRenewal.status, 200);
          final renewedContract = await call(
            'POST',
            '$contractPath/$revisionContractId/renewals',
            token: token,
            body: {
              'source_version': 4,
              'starts_on': '2026-12-01',
              'ends_on': '2027-11-30',
              'details': appendixedDetails,
            },
            headers: {
              'x-operation-id': '45000000-0000-4000-a000-000000000087',
              'if-match':
                  '${signedForRenewal.body['contract']['employee_version']}',
            },
          );
          expect(renewedContract.status, 201);
          expect(renewedContract.body['contract']['status'], 'draft');
          expect(
            renewedContract.body['contract']['renewal_of'],
            revisionContractId,
          );
          final renewalReplay = await call(
            'POST',
            '$contractPath/$revisionContractId/renewals',
            token: token,
            body: {
              'source_version': 4,
              'starts_on': '2026-12-01',
              'ends_on': '2027-11-30',
              'details': appendixedDetails,
            },
            headers: {
              'x-operation-id': '45000000-0000-4000-a000-000000000087',
              'if-match':
                  '${signedForRenewal.body['contract']['employee_version']}',
            },
          );
          expect(renewalReplay.body, renewedContract.body);
          await owner.execute(
            Sql.named('''
              UPDATE hr.employee_contract SET ends_on=
                (now() AT TIME ZONE 'Asia/Beirut')::date+7
              WHERE company_id=CAST(@company AS uuid)
                AND employee_id=CAST(@employee AS uuid)
                AND id=CAST(@contract AS uuid) AND status='signed'
            '''),
            parameters: {
              'company': firstId,
              'employee': automaticEmployeeId,
              'contract': revisionContractId,
            },
          );
          final expiryPath = '/v1/companies/$firstId/contract-expiries';
          final defaultExpiryAlerts = await call(
            'GET',
            expiryPath,
            token: token,
          );
          expect(defaultExpiryAlerts.status, 200);
          expect(defaultExpiryAlerts.body['notice_days'], 30);
          expect(
            (defaultExpiryAlerts.body['contracts'] as List)
                .cast<Map<String, dynamic>>()
                .any((row) => row['contract_id'] == revisionContractId),
            isTrue,
          );
          final narrowExpiryWindow = await call(
            'PUT',
            expiryPath,
            token: token,
            body: {'notice_days': 5},
            headers: {'x-operation-id': '45000000-0000-4000-a000-000000000110'},
          );
          expect(narrowExpiryWindow.status, 200);
          final narrowExpiryAlerts = await call(
            'GET',
            expiryPath,
            token: token,
          );
          expect(narrowExpiryAlerts.body['notice_days'], 5);
          expect(narrowExpiryAlerts.body['contracts'], isEmpty);
          final expandedExpiryWindow = await call(
            'PUT',
            expiryPath,
            token: token,
            body: {'notice_days': 14},
            headers: {'x-operation-id': '45000000-0000-4000-a000-000000000111'},
          );
          expect(expandedExpiryWindow.status, 200);
          final expandedExpiryAlerts = await call(
            'GET',
            expiryPath,
            token: token,
          );
          expect(expandedExpiryAlerts.body['notice_days'], 14);
          expect(
            (expandedExpiryAlerts.body['contracts'] as List)
                .cast<Map<String, dynamic>>()
                .single['days_remaining'],
            7,
          );

          final paginationContractIds = <String>[];
          for (var index = 0; index < 3; index++) {
            final paginationContractId =
                '4f000000-0000-4000-a000-${suffix.substring(0, 11)}${index + 1}';
            paginationContractIds.add(paginationContractId);
            final payload = await cipher.encrypt(
              {
                'position_title': 'Synthetic pagination contract $index',
                'salary_amount': '1000.00',
                'salary_currency': 'USD',
                'pay_frequency': 'monthly',
                'allowances': [],
              },
              company: firstId!,
              employee: automaticEmployeeId,
            );
            await owner.execute(
              Sql.named('''
                INSERT INTO hr.employee_contract(
                  id,company_id,employee_id,contract_type,starts_on,ends_on,
                  status,payload_ciphertext,created_by
                ) VALUES(
                  CAST(@contract AS uuid),CAST(@company AS uuid),
                  CAST(@employee AS uuid),'fixed_term',
                  (now() AT TIME ZONE 'Asia/Beirut')::date-1,
                  (now() AT TIME ZONE 'Asia/Beirut')::date+CAST(@days AS integer),
                  'signed',@payload,CAST(@actor AS uuid)
                )
              '''),
              parameters: {
                'contract': paginationContractId,
                'company': firstId,
                'employee': automaticEmployeeId,
                'days': index + 1,
                'payload': payload,
                'actor': id,
              },
            );
          }

          final defaultPaginationPage = await call(
            'GET',
            expiryPath,
            token: token,
          );
          expect(defaultPaginationPage.status, 200);
          expect(defaultPaginationPage.body['notice_days'], 14);
          expect(defaultPaginationPage.body['notice_days_visible'], true);
          expect(defaultPaginationPage.body['limit'], 100);
          expect(defaultPaginationPage.body['has_more'], false);
          expect(defaultPaginationPage.body['next_cursor'], isNull);
          expect(defaultPaginationPage.body, isNot(contains('offset')));
          expect(defaultPaginationPage.body, isNot(contains('total')));
          final defaultContracts =
              (defaultPaginationPage.body['contracts'] as List)
                  .cast<Map<String, dynamic>>();
          expect(defaultContracts, hasLength(greaterThanOrEqualTo(3)));
          for (final row in defaultContracts) {
            expect(row.keys.toSet(), {
              'employee_id',
              'employee_no',
              'contract_id',
              'contract_type',
              'ends_on',
              'days_remaining',
            });
            expect(row['employee_id'], automaticEmployeeId);
            expect(row['employee_no'], startsWith('EMP-'));
            expect(row['contract_type'], 'fixed_term');
            expect(row['ends_on'], isA<String>());
            expect(row['days_remaining'], isA<int>());
          }
          expect(
            defaultContracts
                .map((row) => row['contract_id'])
                .toSet()
                .intersection(paginationContractIds.toSet()),
            paginationContractIds.toSet(),
          );

          final pagedContracts = <Map<String, dynamic>>[];
          String? pageCursor;
          while (true) {
            final cursorQuery = pageCursor == null
                ? ''
                : '&cursor=${Uri.encodeQueryComponent(pageCursor)}';
            final page = await call(
              'GET',
              '$expiryPath?limit=2$cursorQuery',
              token: token,
            );
            expect(page.status, 200);
            expect(page.body['limit'], 2);
            expect(page.body, isNot(contains('total')));
            expect(page.body, isNot(contains('offset')));
            final rows = (page.body['contracts'] as List)
                .cast<Map<String, dynamic>>();
            expect(rows, isNotEmpty);
            pagedContracts.addAll(rows);
            final expectedHasMore = pagedContracts.length < defaultContracts.length;
            expect(page.body['has_more'], expectedHasMore);
            final nextCursor = page.body['next_cursor'] as String?;
            if (expectedHasMore) {
              expect(nextCursor, isNotEmpty);
            } else {
              expect(nextCursor, isNull);
              break;
            }
            pageCursor = nextCursor;
          }
          expect(
            pagedContracts.map((row) => row['contract_id']).toList(),
            defaultContracts.map((row) => row['contract_id']).toList(),
          );
          expect(
            pagedContracts.map((row) => row['contract_id']).toSet(),
            hasLength(pagedContracts.length),
          );

          final maximumPage = await call(
            'GET',
            '$expiryPath?limit=500',
            token: token,
          );
          expect(maximumPage.status, 200);
          expect(maximumPage.body['limit'], 500);
          expect(maximumPage.body['has_more'], false);
          expect(maximumPage.body['next_cursor'], isNull);
          expect(maximumPage.body['contracts'], hasLength(defaultContracts.length));

          for (final invalidQuery in [
            '?limit=0',
            '?limit=501',
            '?limit=invalid',
            '?limit=1&limit=2',
            '?cursor=not-a-valid-cursor',
            '?cursor=first&cursor=second',
            '?limit=1&cursor=first&cursor=second',
            '?offset=0',
            '?page=1',
            '?branch_id=00000000-0000-4000-a000-000000000001',
          ]) {
            final invalidPage = await call(
              'GET',
              '$expiryPath$invalidQuery',
              token: token,
            );
            expect(invalidPage.status, 400, reason: invalidQuery);
            expect(
              invalidPage.body['error'],
              'invalid_contract_expiry_query',
              reason: invalidQuery,
            );
          }

          await owner.execute(
            Sql.named('''
              DELETE FROM hr.role_permission
              WHERE company_id=CAST(@company AS uuid)
                AND role_code='test_reader' AND permission='employee.read_sensitive'
            '''),
            parameters: {'company': firstId},
          );
          try {
            final unauthorizedPage = await call(
              'GET',
              '$expiryPath?limit=2',
              token: token,
            );
            expect(unauthorizedPage.status, 403);
            expect(unauthorizedPage.body['error'], 'forbidden');
          } finally {
            await owner.execute(
              Sql.named('''
                INSERT INTO hr.role_permission(company_id,role_code,permission)
                VALUES(CAST(@company AS uuid),'test_reader','employee.read_sensitive')
                ON CONFLICT DO NOTHING
              '''),
              parameters: {'company': firstId},
            );
          }

          final signedFileBytes = utf8.encode('%PDF-synthetic-contract');
          final signedFileBody = {
            'file_name': 'signed-contract.pdf',
            'content_type': 'application/pdf',
            'document_type': 'contract',
            'note': 'Synthetic signed copy',
            'content_base64': base64Encode(signedFileBytes),
            'contract_version': 4,
          };
          final signedFilePath =
              '$contractPath/$revisionContractId/signed-file';
          final signedFile = await call(
            'POST',
            signedFilePath,
            token: token,
            body: signedFileBody,
            headers: {
              'x-operation-id': '45000000-0000-4000-a000-000000000113',
              'if-match':
                  '${renewedContract.body['contract']['employee_version']}',
            },
          );
          expect(signedFile.status, 201);
          final signedDocumentId = signedFile.body['document']['id'] as String;
          expect(
            signedFile.body['document']['contract_id'],
            revisionContractId,
          );
          expect(signedFile.body['document']['contract_version'], 4);
          final contractListWithFile = await call(
            'GET',
            contractPath,
            token: token,
          );
          final sourceWithFile =
              (contractListWithFile.body['contracts'] as List)
                  .cast<Map<String, dynamic>>()
                  .singleWhere((row) => row['id'] == revisionContractId);
          expect(sourceWithFile['signed_documents'], hasLength(1));
          expect(
            sourceWithFile['signed_documents'].single['file_name'],
            'signed-contract.pdf',
          );
          final downloadedSignedFile = await call(
            'GET',
            '$path/$automaticEmployeeId/documents/$signedDocumentId/content',
            token: token,
          );
          expect(downloadedSignedFile.status, 200);
          expect(
            downloadedSignedFile.body['document']['content_base64'],
            signedFileBody['content_base64'],
          );
          final draftSignedFile = await call(
            'POST',
            '$contractPath/${renewedContract.body['contract']['id']}/signed-file',
            token: token,
            body: {...signedFileBody, 'contract_version': 1},
            headers: {
              'x-operation-id': '45000000-0000-4000-a000-000000000114',
              'if-match': '${signedFile.body['document']['employee_version']}',
            },
          );
          expect(draftSignedFile.status, 409);
          expect(
            (await call(
              'PUT',
              expiryPath,
              token: token,
              body: {'notice_days': 366},
              headers: {
                'x-operation-id': '45000000-0000-4000-a000-000000000112',
              },
            )).status,
            400,
          );
          final invalidRenewal = await call(
            'POST',
            '$contractPath/$revisionContractId/renewals',
            token: token,
            body: {
              'source_version': 4,
              'starts_on': '2026-11-30',
              'ends_on': '2027-11-30',
              'details': appendixedDetails,
            },
            headers: {
              'x-operation-id': '45000000-0000-4000-a000-000000000088',
              'if-match': '${signedFile.body['document']['employee_version']}',
            },
          );
          expect(invalidRenewal.status, 400);
          final contractListAfterRenewal = await call(
            'GET',
            contractPath,
            token: token,
          );
          final linkedRenewal =
              (contractListAfterRenewal.body['contracts'] as List)
                  .cast<Map<String, dynamic>>()
                  .singleWhere(
                    (row) =>
                        row['id'] == renewedContract.body['contract']['id'],
                  );
          expect(linkedRenewal['renewal_of'], revisionContractId);
        },
      );
      test(
        'contract expiry cursor pages preserve company access and isolate active branch scope',
        () async {
          final company = firstId!;
          final expiryPath = '/v1/companies/$company/contract-expiries';
          final branchActorName = 'expiry_cursor_$suffix';
          final branchRole = 'expiry_cursor_role_$suffix';
          final branchCodes = [
            'ECA${suffix.substring(0, 8).toUpperCase()}',
            'ECB${suffix.substring(0, 8).toUpperCase()}',
            'ECC${suffix.substring(0, 8).toUpperCase()}',
            'ECD${suffix.substring(0, 8).toUpperCase()}',
          ];
          final employeeNos = [
            for (final suffixLetter in ['A', 'X', 'B', 'C', 'Y'])
              'CUR${suffix.substring(0, 8).toUpperCase()}$suffixLetter',
          ];
          final employeeKeys = [
            for (var index = 0; index < 5; index++)
              '4e000000-0000-4000-a000-${suffix.substring(0, 11)}${index + 1}',
          ];
          final contractKeys = [
            for (var index = 0; index < 5; index++)
              '4f000000-0000-4000-a000-${suffix.substring(0, 11)}${index + 1}',
          ];
          final priorSettings = await owner.execute(
            Sql.named('''
              SELECT notice_days,updated_by::text FROM hr.contract_expiry_settings
              WHERE company_id=CAST(@company AS uuid)
            '''),
            parameters: {'company': company},
          );
          final priorSetting = priorSettings.isEmpty
              ? null
              : (
                  days: priorSettings.single[0] as int,
                  updatedBy: priorSettings.single[1] as String,
                );
          final branchIds = <String>[];
          final branchesByCode = <String, String>{};
          String? branchActor;

          try {
            final branchRows = await owner.execute(
              Sql.named('''
                INSERT INTO hr.branch(company_id,code,name_ar,name_en,name_fr,archived_at)
                VALUES(CAST(@company AS uuid),@code_a,'فرع تنبيه ألف','Expiry Branch A','Succursale alerte A',NULL),
                  (CAST(@company AS uuid),@code_b,'فرع تنبيه باء','Expiry Branch B','Succursale alerte B',NULL),
                  (CAST(@company AS uuid),@code_c,'فرع تنبيه جيم','Expiry Branch C','Succursale alerte C',NULL),
                  (CAST(@company AS uuid),@code_d,'فرع تنبيه دال','Expiry Branch D','Succursale alerte D',now())
                RETURNING id::text,code
              '''),
              parameters: {
                'company': company,
                'code_a': branchCodes[0],
                'code_b': branchCodes[1],
                'code_c': branchCodes[2],
                'code_d': branchCodes[3],
              },
            );
            for (final row in branchRows) {
              branchesByCode[row[1] as String] = row[0] as String;
              branchIds.add(row[0] as String);
            }
            extraBranchIds.addAll(branchIds);
            final branchA = branchesByCode[branchCodes[0]]!;
            final branchB = branchesByCode[branchCodes[1]]!;
            final branchC = branchesByCode[branchCodes[2]]!;
            final branchD = branchesByCode[branchCodes[3]]!;
            final actorHash = (await owner.execute(
              Sql.named(
                'SELECT password_hash FROM hr.app_user WHERE id=CAST(@id AS uuid)',
              ),
              parameters: {'id': id},
            )).single.first as String;
            branchActor = (await owner.execute(
              Sql.named('''
                INSERT INTO hr.app_user(username,password_hash)
                VALUES(@username,@hash) RETURNING id::text
              '''),
              parameters: {
                'username': branchActorName,
                'hash': actorHash,
              },
            )).single.first as String;

            await owner.runTx((tx) async {
              await tx.execute(
                Sql.named('''
                  INSERT INTO hr.company_role(company_id,role_code,title)
                  VALUES(CAST(@company AS uuid),@role,'Synthetic expiry branch reader')
                '''),
                parameters: {'company': company, 'role': branchRole},
              );
              await tx.execute(
                Sql.named('''
                  INSERT INTO hr.role_permission(company_id,role_code,permission)
                  VALUES(CAST(@company AS uuid),@role,'employee.read_sensitive')
                '''),
                parameters: {'company': company, 'role': branchRole},
              );
              await tx.execute(
                Sql.named('''
                  INSERT INTO hr.membership(company_id,user_id)
                  VALUES(CAST(@company AS uuid),CAST(@actor AS uuid))
                '''),
                parameters: {'company': company, 'actor': branchActor},
              );
              for (final branch in [branchA, branchB, branchD]) {
                await tx.execute(
                  Sql.named('''
                    INSERT INTO hr.user_branch_role(
                      company_id,branch_id,user_id,role_code,created_by)
                    VALUES(CAST(@company AS uuid),CAST(@branch AS uuid),
                      CAST(@actor AS uuid),@role,CAST(@created_by AS uuid))
                  '''),
                  parameters: {
                    'company': company,
                    'branch': branch,
                    'actor': branchActor,
                    'role': branchRole,
                    'created_by': id,
                  },
                );
              }
            });

            final assignedBranches = [branchA, branchC, branchB, branchB, branchD];
            final endDays = [1, 2, 3, 4, 5];
            for (var index = 0; index < employeeKeys.length; index++) {
              final employee = employeeKeys[index];
              final encrypted = await cipher.encrypt(
                {
                  'position_title': 'Synthetic expiry cursor employee $index',
                  'salary_amount': '1000.00',
                  'salary_currency': 'USD',
                  'pay_frequency': 'monthly',
                  'allowances': <Map<String, dynamic>>[],
                },
                company: company,
                employee: employee,
              );
              await owner.execute(
                Sql.named('''
                  INSERT INTO hr.employee(
                    company_id,id,employee_no,hire_date,status,branch_id)
                  VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),@number,
                    '2026-01-01','active',CAST(@branch AS uuid))
                '''),
                parameters: {
                  'company': company,
                  'employee': employee,
                  'number': employeeNos[index],
                  'branch': assignedBranches[index],
                },
              );
              await owner.execute(
                Sql.named('''
                  INSERT INTO hr.employee_contract(
                    id,company_id,employee_id,contract_type,starts_on,ends_on,
                    status,payload_ciphertext,created_by)
                  VALUES(CAST(@contract AS uuid),CAST(@company AS uuid),
                    CAST(@employee AS uuid),'fixed_term',
                    (now() AT TIME ZONE 'Asia/Beirut')::date-1,
                    (now() AT TIME ZONE 'Asia/Beirut')::date+CAST(@days AS integer),
                    'signed',@payload,CAST(@actor AS uuid))
                '''),
                parameters: {
                  'contract': contractKeys[index],
                  'company': company,
                  'employee': employee,
                  'days': endDays[index],
                  'payload': encrypted,
                  'actor': id,
                },
              );
            }
            await owner.execute(
              Sql.named('''
                INSERT INTO hr.contract_expiry_settings(company_id,notice_days,updated_by)
                VALUES(CAST(@company AS uuid),14,CAST(@actor AS uuid))
                ON CONFLICT(company_id) DO UPDATE
                  SET notice_days=EXCLUDED.notice_days,
                    updated_by=EXCLUDED.updated_by,updated_at=clock_timestamp()
              '''),
              parameters: {'company': company, 'actor': id},
            );

            final companyLogin = await call(
              'POST',
              '/v1/session',
              body: {'username': user, 'password': secret},
            );
            expect(companyLogin.status, 201);
            final companyToken = companyLogin.body['token'] as String;
            final companyPage = await call(
              'GET',
              '$expiryPath?limit=500',
              token: companyToken,
            );
            expect(companyPage.status, 200);
            expect(companyPage.body['notice_days'], 14);
            expect(companyPage.body['notice_days_visible'], isTrue);
            expect(companyPage.body['limit'], 500);
            expect(companyPage.body['has_more'], isFalse);
            expect(companyPage.body['next_cursor'], isNull);
            expect(companyPage.body, isNot(contains('total')));
            expect(companyPage.body, isNot(contains('count')));
            final companyRows = (companyPage.body['contracts'] as List)
                .cast<Map<String, dynamic>>();
            expect(
              companyRows.map((row) => row['employee_id']).toSet(),
              containsAll(employeeKeys),
            );
            for (final row in companyRows.where(
              (row) => employeeKeys.contains(row['employee_id']),
            )) {
              expect(row.keys.toSet(), {
                'employee_id',
                'employee_no',
                'contract_id',
                'contract_type',
                'ends_on',
                'days_remaining',
              });
            }

            final branchLogin = await call(
              'POST',
              '/v1/session',
              body: {'username': branchActorName, 'password': secret},
            );
            expect(branchLogin.status, 201);
            final branchToken = branchLogin.body['token'] as String;
            Future<({int status, dynamic body})> branchPage({
              String? cursor,
            }) => call(
              'GET',
              '$expiryPath?limit=1${cursor == null ? '' : '&cursor=${Uri.encodeQueryComponent(cursor)}'}',
              token: branchToken,
            );
            void expectBranchOnlyEnvelope(dynamic body) {
              expect(
                body.keys.toSet(),
                {
                  'contracts',
                  'limit',
                  'has_more',
                  'next_cursor',
                  'notice_days_visible',
                },
              );
              expect(body['notice_days_visible'], isFalse);
              expect(body, isNot(contains('notice_days')));
              expect(body, isNot(contains('total')));
              expect(body, isNot(contains('count')));
              final serialized = jsonEncode(body);
              for (final branch in branchIds) {
                expect(serialized, isNot(contains(branch)));
              }
              for (final row in (body['contracts'] as List)
                  .cast<Map<String, dynamic>>()) {
                expect(row.keys.toSet(), {
                  'employee_id',
                  'employee_no',
                  'contract_id',
                  'contract_type',
                  'ends_on',
                  'days_remaining',
                });
              }
            }

            final firstBranchPage = await branchPage();
            expect(firstBranchPage.status, 200);
            expectBranchOnlyEnvelope(firstBranchPage.body);
            expect(firstBranchPage.body['limit'], 1);
            expect(firstBranchPage.body['has_more'], isTrue);
            final firstCursor = firstBranchPage.body['next_cursor'] as String;
            final firstScopedRow =
                (firstBranchPage.body['contracts'] as List).single
                    as Map<String, dynamic>;
            expect(firstScopedRow['employee_id'], employeeKeys[0]);
            expect(firstScopedRow['employee_no'], employeeNos[0]);
            expect(firstScopedRow.keys.toSet(), {
              'employee_id',
              'employee_no',
              'contract_id',
              'contract_type',
              'ends_on',
              'days_remaining',
            });
            final firstJson = jsonEncode(firstBranchPage.body);
            for (final branch in branchIds) {
              expect(firstJson, isNot(contains(branch)));
            }
            expect(firstJson, isNot(contains(employeeNos[1])));
            expect(firstJson, isNot(contains(contractKeys[1])));
            expect(firstJson, isNot(contains(employeeNos[4])));
            expect(firstJson, isNot(contains(contractKeys[4])));

            final secondBranchPage = await branchPage(cursor: firstCursor);
            expect(secondBranchPage.status, 200);
            expectBranchOnlyEnvelope(secondBranchPage.body);
            expect(secondBranchPage.body['has_more'], isTrue);
            final secondCursor = secondBranchPage.body['next_cursor'] as String;
            final secondScopedRow =
                (secondBranchPage.body['contracts'] as List).single
                    as Map<String, dynamic>;
            expect(secondScopedRow['employee_id'], employeeKeys[2]);
            expect(secondScopedRow['employee_no'], employeeNos[2]);
            expect(jsonEncode(secondBranchPage.body), isNot(contains(employeeNos[1])));
            expect(jsonEncode(secondBranchPage.body), isNot(contains(contractKeys[1])));
            expect(jsonEncode(secondBranchPage.body), isNot(contains(employeeNos[4])));
            expect(jsonEncode(secondBranchPage.body), isNot(contains(contractKeys[4])));

            final thirdBranchPage = await branchPage(cursor: secondCursor);
            expect(thirdBranchPage.status, 200);
            expectBranchOnlyEnvelope(thirdBranchPage.body);
            expect(thirdBranchPage.body['has_more'], isFalse);
            expect(thirdBranchPage.body['next_cursor'], isNull);
            final thirdScopedRow =
                (thirdBranchPage.body['contracts'] as List).single
                    as Map<String, dynamic>;
            expect(thirdScopedRow['employee_id'], employeeKeys[3]);
            expect(thirdScopedRow['employee_no'], employeeNos[3]);
            expect(jsonEncode(thirdBranchPage.body), isNot(contains(employeeNos[4])));
            expect(jsonEncode(thirdBranchPage.body), isNot(contains(contractKeys[4])));

            final malformedShapeCursor = base64Url
                .encode(utf8.encode(jsonEncode({'v': 1})))
                .replaceAll('=', '');
            for (final invalidQuery in [
              '?limit=0',
              '?limit=501',
              '?limit=abc',
              '?cursor=not-a-valid-cursor',
              '?cursor=${Uri.encodeQueryComponent(malformedShapeCursor)}',
              '?cursor=',
              '?cursor=one&cursor=two',
              '?limit=1&limit=2',
              '?offset=0',
              '?branch_id=${branchIds.first}',
              '?unknown=value',
            ]) {
              final invalid = await call(
                'GET',
                '$expiryPath$invalidQuery',
                token: branchToken,
              );
              expect(invalid.status, 400, reason: invalidQuery);
              expect(
                invalid.body,
                {'error': 'invalid_contract_expiry_query'},
                reason: invalidQuery,
              );
            }

            await owner.execute(
              Sql.named('''
                DELETE FROM hr.user_branch_role
                WHERE company_id=CAST(@company AS uuid)
                  AND branch_id=CAST(@branch AS uuid)
                  AND user_id=CAST(@actor AS uuid)
              '''),
              parameters: {'company': company, 'branch': branchA, 'actor': branchActor},
            );
            final staleScopePage = await branchPage(cursor: firstCursor);
            expect(staleScopePage.status, 403);
            expect(staleScopePage.body, {'error': 'forbidden'});
            expect(jsonEncode(staleScopePage.body), isNot(contains(branchA)));
            final narrowedScopePage = await branchPage();
            expect(narrowedScopePage.status, 200);
            expectBranchOnlyEnvelope(narrowedScopePage.body);
            final narrowedRow =
                (narrowedScopePage.body['contracts'] as List).single
                    as Map<String, dynamic>;
            expect(narrowedRow['employee_id'], employeeKeys[2]);
            expect(jsonEncode(narrowedScopePage.body), isNot(contains(branchB)));

            final settingsCursor = narrowedScopePage.body['next_cursor'] as String;
            await owner.execute(
              Sql.named('''
                UPDATE hr.contract_expiry_settings
                SET notice_days=15,updated_at=updated_at+interval '1 second'
                WHERE company_id=CAST(@company AS uuid)
              '''),
              parameters: {'company': company},
            );
            final staleSettingsPage = await branchPage(cursor: settingsCursor);
            expect(staleSettingsPage.status, 403);
            expect(staleSettingsPage.body, {'error': 'forbidden'});
            final refreshedPage = await branchPage();
            expect(refreshedPage.status, 200);
            expectBranchOnlyEnvelope(refreshedPage.body);

            await owner.execute(
              Sql.named('''
                DELETE FROM hr.user_branch_role
                WHERE company_id=CAST(@company AS uuid)
                  AND branch_id=CAST(@branch AS uuid)
                  AND user_id=CAST(@actor AS uuid)
              '''),
              parameters: {'company': company, 'branch': branchB, 'actor': branchActor},
            );
            final noScopePage = await branchPage();
            expect(noScopePage.status, 403);
            expect(noScopePage.body, {'error': 'forbidden'});
            expect(jsonEncode(noScopePage.body), isNot(contains(branchC)));

            await owner.execute(
              Sql.named('''
                INSERT INTO hr.user_branch_role(
                  company_id,branch_id,user_id,role_code,created_by)
                VALUES(CAST(@company AS uuid),CAST(@branch AS uuid),
                  CAST(@actor AS uuid),@role,CAST(@created_by AS uuid))
              '''),
              parameters: {
                'company': company,
                'branch': branchB,
                'actor': branchActor,
                'role': branchRole,
                'created_by': id,
              },
            );
            final newSessionLogin = await call(
              'POST',
              '/v1/session',
              body: {'username': branchActorName, 'password': secret},
            );
            expect(newSessionLogin.status, 201);
            final newBranchToken = newSessionLogin.body['token'] as String;
            final sessionPage = await call(
              'GET',
              '$expiryPath?limit=1',
              token: newBranchToken,
            );
            expect(sessionPage.status, 200);
            expectBranchOnlyEnvelope(sessionPage.body);
            final sessionCursor = sessionPage.body['next_cursor'] as String;
            expect(
              (await call('DELETE', '/v1/session', token: newBranchToken)).status,
              204,
            );
            final revokedSessionPage = await call(
              'GET',
              '$expiryPath?limit=1&cursor=${Uri.encodeQueryComponent(sessionCursor)}',
              token: newBranchToken,
            );
            expect(revokedSessionPage.status, 401);
            expect(revokedSessionPage.body, {'error': 'unauthorized'});
          } finally {
            await owner.runTx((tx) async {
              for (final employee in employeeKeys) {
                for (final table in [
                  'employee_contract',
                  'employee_private_index',
                  'employee_private',
                  'employee_history',
                ]) {
                  await tx.execute(
                    Sql.named('''
                      DELETE FROM hr.$table
                      WHERE company_id=CAST(@company AS uuid)
                        AND employee_id=CAST(@employee AS uuid)
                    '''),
                    parameters: {'company': company, 'employee': employee},
                  );
                }
                await tx.execute(
                  Sql.named('''
                    DELETE FROM hr.audit_event
                    WHERE company_id=CAST(@company AS uuid)
                      AND resource_id=CAST(@employee AS uuid)
                  '''),
                  parameters: {'company': company, 'employee': employee},
                );
                await tx.execute(
                  Sql.named('''
                    DELETE FROM hr.employee
                    WHERE company_id=CAST(@company AS uuid) AND id=CAST(@employee AS uuid)
                  '''),
                  parameters: {'company': company, 'employee': employee},
                );
              }
              if (branchActor != null) {
                for (final table in [
                  'operation_receipt',
                  'audit_event',
                  'session',
                  'user_branch_role',
                  'user_branch_role_version',
                  'user_company_role',
                  'membership',
                ]) {
                  await tx.execute(
                    Sql.named('DELETE FROM hr.$table WHERE user_id=CAST(@actor AS uuid)'),
                    parameters: {'actor': branchActor},
                  );
                }
                await tx.execute(
                  Sql.named('DELETE FROM hr.app_user WHERE id=CAST(@actor AS uuid)'),
                  parameters: {'actor': branchActor},
                );
              }
              await tx.execute(
                Sql.named('''
                  DELETE FROM hr.role_permission
                  WHERE company_id=CAST(@company AS uuid) AND role_code=@role
                '''),
                parameters: {'company': company, 'role': branchRole},
              );
              await tx.execute(
                Sql.named('''
                  DELETE FROM hr.company_role
                  WHERE company_id=CAST(@company AS uuid) AND role_code=@role
                '''),
                parameters: {'company': company, 'role': branchRole},
              );
              if (priorSetting == null) {
                await tx.execute(
                  Sql.named('''
                    DELETE FROM hr.contract_expiry_settings
                    WHERE company_id=CAST(@company AS uuid)
                  '''),
                  parameters: {'company': company},
                );
              } else {
                await tx.execute(
                  Sql.named('''
                    UPDATE hr.contract_expiry_settings
                    SET notice_days=@days,updated_by=CAST(@updated_by AS uuid),
                      updated_at=clock_timestamp()
                    WHERE company_id=CAST(@company AS uuid)
                  '''),
                  parameters: {
                    'company': company,
                    'days': priorSetting.days,
                    'updated_by': priorSetting.updatedBy,
                  },
                );
              }
              if (branchIds.isNotEmpty) {
                await tx.execute(
                  Sql.named('''
                    DELETE FROM hr.branch
                    WHERE company_id=CAST(@company AS uuid)
                      AND id=ANY(CAST(@branches AS uuid[]))
                  '''),
                  parameters: {'company': company, 'branches': branchIds},
                );
              }
            });
            extraBranchIds.removeWhere(branchIds.contains);
          }
        },
      );
      test(
        'company contract templates are encrypted, versioned and archived',
        () async {
          final login = await call(
            'POST',
            '/v1/session',
            body: {'username': user, 'password': secret},
          );
          final token = login.body['token'] as String;
          final path = '/v1/companies/$firstId/contract-templates';
          final other = (await owner.execute(
            "SELECT id::text FROM hr.company WHERE code='SYNTH_B'",
          )).single.first;
          expect(
            (await call(
              'GET',
              '/v1/companies/$other/contract-templates',
              token: token,
            )).status,
            403,
          );

          final values = {
            'name': 'Synthetic office template',
            'contract_type': 'open_ended',
            'details': {
              'position_title': 'Synthetic analyst',
              'work_location': 'Synthetic Beirut office',
              'salary_amount': '3500.00',
              'salary_currency': 'LBP',
              'pay_frequency': 'monthly',
              'allowances': [
                {'name': 'Synthetic transport', 'amount': '125.00'},
              ],
              'work_hours_per_week': 40,
              'annual_leave_days': 15,
              'work_schedule': 'Synthetic weekday schedule',
              'terms': 'SYNTH_TEMPLATE_PRIVATE_TERMS_8721',
              'additional_clauses': 'Synthetic optional clause',
            },
          };
          const createOperation = '46100000-0000-4000-a000-000000000001';
          final created = await call(
            'POST',
            path,
            token: token,
            body: values,
            headers: {'x-operation-id': createOperation},
          );
          expect(created.status, 201);
          expect(created.body['template'].keys, containsAll(['id', 'version']));
          expect(created.body['template'], isNot(contains('details')));
          final templateId = created.body['template']['id'] as String;
          expect(created.body['template']['version'], 1);
          final replay = await call(
            'POST',
            path,
            token: token,
            body: values,
            headers: {'x-operation-id': createOperation},
          );
          expect(replay.body, created.body);

          final ciphertext = await owner.execute(
            Sql.named('''
              SELECT payload_ciphertext FROM hr.employee_contract_template
              WHERE company_id=CAST(@company AS uuid) AND id=CAST(@id AS uuid)
            '''),
            parameters: {'company': firstId, 'id': templateId},
          );
          expect(
            base64Encode(ciphertext.single[0] as List<int>),
            isNot(contains('SYNTH_TEMPLATE_PRIVATE_TERMS_8721')),
          );
          final listed = await call('GET', path, token: token);
          expect(listed.status, 200);
          final template = (listed.body['templates'] as List).single;
          expect(template['name'], values['name']);
          expect(
            template['details']['terms'],
            'SYNTH_TEMPLATE_PRIVATE_TERMS_8721',
          );
          expect(template['details']['allowances'], hasLength(1));

          const updateOperation = '46100000-0000-4000-a000-000000000002';
          final updatedValues = {
            ...values,
            'name': 'Synthetic office template updated',
            'details': {
              ...values['details'] as Map<String, dynamic>,
              'terms': 'Synthetic updated terms',
            },
          };
          final recordPath = '$path/$templateId';
          final updated = await call(
            'PUT',
            recordPath,
            token: token,
            body: updatedValues,
            headers: {'x-operation-id': updateOperation, 'if-match': '1'},
          );
          expect(updated.status, 200);
          expect(updated.body['template']['version'], 2);
          final updateReplay = await call(
            'PUT',
            recordPath,
            token: token,
            body: updatedValues,
            headers: {'x-operation-id': updateOperation, 'if-match': '1'},
          );
          expect(updateReplay.body, updated.body);
          final stale = await call(
            'PUT',
            recordPath,
            token: token,
            body: values,
            headers: {
              'x-operation-id': '46100000-0000-4000-a000-000000000003',
              'if-match': '1',
            },
          );
          expect(stale.status, 409);

          await owner.execute(
            Sql.named(
              "DELETE FROM hr.role_permission WHERE company_id=CAST(@company AS uuid) AND role_code='test_reader' AND permission='employee.read_sensitive'",
            ),
            parameters: {'company': firstId},
          );
          final forbiddenTemplateRead = await call('GET', path, token: token);
          expect(forbiddenTemplateRead.status, 403);
          await owner.execute(
            Sql.named('''
                INSERT INTO hr.role_permission(company_id,role_code,permission)
                VALUES(CAST(@company AS uuid),'test_reader','employee.read_sensitive')
                ON CONFLICT DO NOTHING
              '''),
            parameters: {'company': firstId},
          );

          final staleArchive = await call(
            'POST',
            '$recordPath/archive',
            token: token,
            headers: {
              'x-operation-id': '46100000-0000-4000-a000-000000000004',
              'if-match': '1',
            },
          );
          expect(staleArchive.status, 409);
          final archived = await call(
            'POST',
            '$recordPath/archive',
            token: token,
            headers: {
              'x-operation-id': '46100000-0000-4000-a000-000000000005',
              'if-match': '2',
            },
          );
          expect(archived.status, 200);
          expect(archived.body['template']['archived'], isTrue);
          final remaining = await call('GET', path, token: token);
          expect(remaining.body['templates'], isEmpty);
          final audits = await owner.execute(
            Sql.named('''
              SELECT details::text FROM hr.audit_event
              WHERE user_id=CAST(@actor AS uuid)
                AND action LIKE 'employee.contract_template_%'
            '''),
            parameters: {'actor': id},
          );
          for (final audit in audits) {
            expect(
              audit[0],
              isNot(contains('SYNTH_TEMPLATE_PRIVATE_TERMS_8721')),
            );
          }
        },
      );
      test(
        'retries share one receipt and conflicting inputs are rejected',
        () async {
          const operation = '00000000-0000-4000-a000-000000000042';
          final service = IdempotentOperations(runtime);
          Future<Map<String, dynamic>> apply(String input) => service.apply(
            actor: id!,
            company: firstId!,
            operation: operation,
            permission: 'company.read',
            canonicalInput: input,
            mutate: (transaction) async {
              await transaction.execute(
                Sql.named(
                  "INSERT INTO hr.audit_event(company_id,user_id,action) VALUES (CAST(@company AS uuid),CAST(@actor AS uuid),'test.replayed_operation')",
                ),
                parameters: {'company': firstId, 'actor': id},
              );
              return {'reference': 'single-effect'};
            },
          );
          final results = await Future.wait([
            apply('{"count":1}'),
            apply('{"count":1}'),
          ]);
          expect(results, [
            {'reference': 'single-effect'},
            {'reference': 'single-effect'},
          ]);
          await expectLater(
            apply('{"count":2}'),
            throwsA(isA<OperationConflict>()),
          );
          final hits = await owner.execute(
            Sql.named(
              "SELECT count(*) FROM hr.audit_event WHERE action='test.replayed_operation' AND user_id=CAST(@actor AS uuid)",
            ),
            parameters: {'actor': id},
          );
          expect(hits.single[0], 1);
        },
      );
      test(
        'branch creation, edit, archive, replay and company isolation',
        () async {
          final login = await call(
            'POST',
            '/v1/session',
            body: {'username': user, 'password': secret},
          );
          final token = login.body['token'] as String;
          final other = (await owner.execute(
            "SELECT id::text FROM hr.company WHERE code='SYNTH_B'",
          )).single.first;
          final branchPath = '/v1/companies/$firstId/branches';
          const firstOp = '90000000-0000-4000-a000-000000000001';
          const editOp = '90000000-0000-4000-a000-000000000002';
          const archiveOp = '90000000-0000-4000-a000-000000000003';
          final values = {
            'code': branchCode,
            'name_ar': 'فرع تجريبي',
            'name_en': 'Test branch',
            'name_fr': 'Succursale test',
          };
          expect(
            (await call(
              'GET',
              '/v1/companies/$other/branches',
              token: token,
            )).status,
            403,
          );
          final created = await call(
            'POST',
            branchPath,
            token: token,
            body: values,
            headers: {'x-operation-id': firstOp},
          );
          expect(created.status, 201);
          final row = created.body['branch'] as Map<String, dynamic>;
          final replay = await call(
            'POST',
            branchPath,
            token: token,
            body: values,
            headers: {'x-operation-id': firstOp},
          );
          expect(replay.body, created.body);
          final recordPath = '$branchPath/${row['id']}';
          final edited = await call(
            'PUT',
            recordPath,
            token: token,
            body: {...values, 'name_en': 'Updated branch'},
            headers: {'x-operation-id': editOp, 'if-match': '1'},
          );
          expect(edited.status, 200);
          expect(edited.body['branch']['version'], 2);
          final stale = await call(
            'DELETE',
            recordPath,
            token: token,
            headers: {'x-operation-id': archiveOp, 'if-match': '1'},
          );
          expect(stale.status, 409);
          final archived = await call(
            'DELETE',
            recordPath,
            token: token,
            headers: {'x-operation-id': archiveOp, 'if-match': '2'},
          );
          expect(archived.status, 200);
          expect(archived.body['branch']['archived'], isTrue);
          final directory = await call('GET', branchPath, token: token);
          expect(
            (directory.body['branches'] as List).where(
              (b) => b['id'] == row['id'],
            ),
            hasLength(1),
          );
        },
      );
      test(
        'company profile permissions, transactional creation, edit, archive and retries',
        () async {
          final login = await call(
            'POST',
            '/v1/session',
            body: {'username': user, 'password': secret},
          );
          final token = login.body['token'] as String;
          const base = '/v1/companies';
          final fields = {
            'code': 'C${suffix.toUpperCase()}',
            'name_ar': 'شركة اختبار',
            'name_en': 'Profile test',
            'name_fr': 'Entreprise test',
            'tax_number': '00024',
            'nssf_number': '0011',
            'registration_number': 'B-001',
            'address': 'عنوان اصطناعي',
            'phone': '+961 00 000000',
            'currency': 'USD',
          };
          const create = {
            'x-operation-id': '32490000-0000-4000-a000-000000000001',
          };
          final denied = await call(
            'POST',
            base,
            body: fields,
            token: token,
            headers: create,
          );
          expect(denied.status, 403);
          final directory = await call('GET', base, token: token);
          expect(directory.body['can_create'], false);
          expect(directory.body['companies'].first['can_manage'], false);
          const edit = {
            'x-operation-id': '32490000-0000-4000-a000-000000000002',
            'if-match': '1',
          };
          expect(
            (await call(
              'PUT',
              '$base/$firstId',
              body: fields,
              token: token,
              headers: edit,
            )).status,
            403,
          );
          await owner.execute(
            Sql.named(
              'INSERT INTO hr.company_creator VALUES(CAST(@user AS uuid))',
            ),
            parameters: {'user': id},
          );
          final invalid = await call(
            'POST',
            base,
            body: {...fields, 'currency': 'LEBANON'},
            token: token,
            headers: create,
          );
          expect(invalid.status, 400);
          final responses = await Future.wait(
            List.generate(
              2,
              (_) => call(
                'POST',
                base,
                token: token,
                body: fields,
                headers: create,
              ),
            ),
          );
          expect(responses.map((r) => r.status), [201, 201]);
          final company = responses.first.body['company'];
          newCompanyId = company['id'] as String;
          expect(responses.last.body['company'], company);
          final path = '$base/$newCompanyId';
          final newAdminOrganization = await call(
            'GET',
            '$path/organization-units',
            token: token,
          );
          expect(newAdminOrganization.status, 200);
          expect(newAdminOrganization.body['can_manage'], true);
          final listed = await call('GET', base, token: token);
          expect(listed.body['can_create'], true);
          final row = (listed.body['companies'] as List).singleWhere(
            (r) => r['id'] == newCompanyId,
          );
          expect(row, containsPair('can_manage', true));
          fields.forEach((key, value) => expect(row[key], value));
          expect(
            (await call(
              'POST',
              base,
              body: {...fields, 'phone': '1'},
              token: token,
              headers: create,
            )).status,
            409,
          );
          expect(
            (await call(
              'POST',
              base,
              body: fields,
              token: token,
              headers: {
                'x-operation-id': '32490000-0000-4000-a000-000000000004',
              },
            )).status,
            409,
          );
          final edited = await call(
            'PUT',
            path,
            token: token,
            body: {...fields, 'tax_number': '00030', 'currency': 'LBP'},
            headers: edit,
          );
          expect(edited.body['company']['tax_number'], '00030');
          expect(edited.body['company']['version'], 2);
          const syntheticUnknownAuditValue =
              'SYNTH-UNKNOWN-AUDIT-VALUE-DO-NOT-STORE';
          final unknownAuditDetails = await runtime.runTx((tx) async {
            await tx.execute(
              Sql.named("SELECT set_config('hr.actor_id',@actor,true)"),
              parameters: {'actor': id},
            );
            await tx.execute('SAVEPOINT company_audit_unknown_default');
            await tx.execute(
              Sql.named('''
                SELECT hr.write_company(
                  'edit',CAST(@company AS uuid),2,CAST(@operation AS uuid),
                  CAST(@fields AS jsonb)
                )
              '''),
              parameters: {
                'company': newCompanyId,
                'operation': '32490000-0000-4000-a000-000000000006',
                'fields': jsonEncode({
                  ...fields,
                  'tax_number': 'SYNTH-TAX-AUDIT-VALUE',
                  'currency': 'LBP',
                  'unknown_audit_field': syntheticUnknownAuditValue,
                }),
              },
            );
            final detail = await tx.execute(
              Sql.named('''
                SELECT details::text FROM hr.audit_event
                WHERE company_id=CAST(@company AS uuid)
                  AND user_id=CAST(@actor AS uuid)
                  AND resource_id=CAST(@company AS uuid)
                  AND action='company.edit'
                ORDER BY id DESC LIMIT 1
              '''),
              parameters: {'company': newCompanyId, 'actor': id},
            );
            await tx.execute(
              'ROLLBACK TO SAVEPOINT company_audit_unknown_default',
            );
            return detail.single.first as String;
          });
          expect(unknownAuditDetails, isNot(contains(syntheticUnknownAuditValue)));
          expect(unknownAuditDetails, isNot(contains('SYNTH-TAX-AUDIT-VALUE')));
          const archive = {
            'x-operation-id': '32490000-0000-4000-a000-000000000003',
            'if-match': '2',
          };
          expect(
            (await call(
              'DELETE',
              path,
              token: token,
              headers: {...archive, 'if-match': '1'},
            )).status,
            409,
          );
          final archived = await call(
            'DELETE',
            path,
            token: token,
            headers: archive,
          );
          expect(archived.status, 200);
          expect(archived.body['company']['archived_at'], isNotNull);
          expect(
            (await call('DELETE', path, token: token, headers: archive)).body,
            archived.body,
          );

          final auditRows = await owner.execute(
            Sql.named('''
              SELECT id,action,company_id::text,user_id::text,resource_id::text,
                occurred_at::text,details::text,
                details->'previous'->>'tax_number',
                details->'new'->>'tax_number'
              FROM hr.audit_event
              WHERE company_id=CAST(@company AS uuid)
                AND resource_id=CAST(@company AS uuid)
                AND user_id=CAST(@actor AS uuid)
                AND action IN ('company.create','company.edit','company.archive')
              ORDER BY id
            '''),
            parameters: {'company': newCompanyId, 'actor': id},
          );
          expect(auditRows.map((row) => row[1]), [
            'company.create',
            'company.edit',
            'company.archive',
          ]);
          const sensitiveAuditValues = [
            '00024',
            '00030',
            '0011',
            'B-001',
            'عنوان اصطناعي',
            '+961 00 000000',
          ];
          const safeSnapshotKeys = {
            'code',
            'name_ar',
            'name_en',
            'name_fr',
            'currency',
          };
          for (final row in auditRows) {
            expect(row[2], newCompanyId);
            expect(row[3], id);
            expect(row[4], newCompanyId);
            expect(row[5], isNotNull);
            final detailsText = row[6] as String;
            for (final value in sensitiveAuditValues) {
              expect(detailsText, isNot(contains(value)));
            }
            final details =
                jsonDecode(detailsText) as Map<String, dynamic>;
            for (final snapshotKey in ['previous', 'new']) {
              final snapshot = details[snapshotKey];
              if (snapshot is! Map) continue;
              for (final entry in snapshot.entries) {
                if (safeSnapshotKeys.contains(entry.key)) continue;
                expect(
                  entry.value,
                  anyOf(isNull, '[REDACTED]', '[redacted]'),
                  reason: 'Non-allowlisted snapshot value must be redacted',
                );
              }
            }
          }
          final editedAuditDetails = auditRows[1][6] as String;
          expect(editedAuditDetails, contains('tax_number'));
          expect(editedAuditDetails, contains('currency'));
          expect(editedAuditDetails, contains('Profile test'));
          expect(editedAuditDetails, contains('LBP'));
          expect(auditRows[1][7], anyOf(isNull, '[REDACTED]', '[redacted]'));
          expect(auditRows[1][8], anyOf(isNull, '[REDACTED]', '[redacted]'));

          final crossTenantAudit = await owner.execute(
            Sql.named('''
              SELECT count(*)::int FROM hr.audit_event
              WHERE resource_id=CAST(@company AS uuid)
                AND company_id<>CAST(@company AS uuid)
            '''),
            parameters: {'company': newCompanyId},
          );
          expect(crossTenantAudit.single.first, 0);
          expect(
            (await call('GET', '$path/branches', token: token)).status,
            403,
          );
          final remaining = await call('GET', base, token: token);
          expect(
            (remaining.body['companies'] as List).where(
              (r) => r['id'] == newCompanyId,
            ),
            isEmpty,
          );
        },
      );

      test(
        'organization unit levels, boundaries, retries, audit and archival',
        () async {
          final login = await call(
            'POST',
            '/v1/session',
            body: {'username': user, 'password': secret},
          );
          final token = login.body['token'] as String;
          final path = '/v1/companies/$firstId/organization-units';
          final other = (await owner.execute(
            "SELECT id::text FROM hr.company WHERE code='SYNTH_B'",
          )).single.first;
          expect(
            (await call(
              'GET',
              '/v1/companies/$other/organization-units',
              token: token,
            )).status,
            403,
          );
          final forbidden = await call('GET', path, token: token);
          expect(forbidden.status, 200);
          expect(forbidden.body['can_manage'], true);
          final branchPath = '/v1/companies/$firstId/branches';
          final branchOp = '78000000-0000-4000-a000-000000000001';
          final branchValues = {
            'code': 'B${suffix.substring(0, 10).toUpperCase()}',
            'name_ar': 'فرع اختبار',
            'name_en': 'Test location',
            'name_fr': 'Site test',
          };
          final branchCreated = await call(
            'POST',
            branchPath,
            token: token,
            body: branchValues,
            headers: {'x-operation-id': branchOp},
          );
          expect(branchCreated.status, 201);
          final branchId = branchCreated.body['branch']['id'] as String;
          final prefix = suffix.substring(0, 10).toUpperCase();
          final codes = {
            'department': 'D$prefix',
            'section': 'S$prefix',
            'team': 'T$prefix',
            'cost_center': 'C$prefix',
          };
          const createOps = {
            'department': '78000000-0000-4000-a000-000000000010',
            'section': '78000000-0000-4000-a000-000000000011',
            'team': '78000000-0000-4000-a000-000000000012',
            'cost_center': '78000000-0000-4000-a000-000000000013',
          };
          Map<String, dynamic> payload(
            String kind, {
            String? parent,
            String? branch,
          }) => {
            'kind': kind,
            'code': codes[kind]!,
            'name_ar': 'وحدة $kind',
            'name_en': 'Test $kind',
            'name_fr': 'Test $kind',
            'parent_id': ?parent,
            'branch_id': ?branch,
          };
          final badRoot = await call(
            'POST',
            path,
            token: token,
            body: payload('section'),
            headers: {'x-operation-id': '78000000-0000-4000-a000-000000000009'},
          );
          expect(badRoot.status, 400);
          final root = await call(
            'POST',
            path,
            token: token,
            body: payload('department'),
            headers: {'x-operation-id': createOps['department']!},
          );
          expect(root.status, 201);
          final rootId = root.body['organization_unit']['id'] as String;
          final replay = await call(
            'POST',
            path,
            token: token,
            body: payload('department'),
            headers: {'x-operation-id': createOps['department']!},
          );
          expect(replay.body, root.body);
          final section = await call(
            'POST',
            path,
            token: token,
            body: payload('section', parent: rootId),
            headers: {'x-operation-id': createOps['section']!},
          );
          expect(section.status, 201);
          final sectionId = section.body['organization_unit']['id'] as String;
          final team = await call(
            'POST',
            path,
            token: token,
            body: payload('team', parent: sectionId),
            headers: {'x-operation-id': createOps['team']!},
          );
          expect(team.status, 201);
          final teamId = team.body['organization_unit']['id'] as String;
          final center = await call(
            'POST',
            path,
            token: token,
            body: payload('cost_center', parent: teamId),
            headers: {'x-operation-id': createOps['cost_center']!},
          );
          expect(center.status, 201);
          final centerId = center.body['organization_unit']['id'] as String;
          final listed = await call('GET', path, token: token);
          expect(
            (listed.body['organization_units'] as List).map((e) => e['kind']),
            ['department', 'section', 'team', 'cost_center'],
          );
          expect(
            (listed.body['organization_units'] as List).map((e) => e['depth']),
            [0, 1, 2, 3],
          );
          final invalidMove = await call(
            'PUT',
            '$path/$rootId',
            token: token,
            body: payload('department', parent: teamId),
            headers: {
              'x-operation-id': '78000000-0000-4000-a000-000000000014',
              'if-match': '1',
            },
          );
          expect(invalidMove.status, 400);
          final stale = await call(
            'PUT',
            '$path/$rootId',
            token: token,
            body: payload('department'),
            headers: {
              'x-operation-id': '78000000-0000-4000-a000-000000000015',
              'if-match': '2',
            },
          );
          expect(stale.status, 409);
          final wrongBranch = await call(
            'POST',
            path,
            token: token,
            body: {
              ...payload('department', branch: branchId),
              'code': 'X$prefix',
            },
            headers: {'x-operation-id': '78000000-0000-4000-a000-000000000016'},
          );
          expect(wrongBranch.status, 201);
          final mismatch = await call(
            'POST',
            path,
            token: token,
            body: payload(
              'section',
              parent: wrongBranch.body['organization_unit']['id'],
            ),
            headers: {'x-operation-id': '78000000-0000-4000-a000-000000000017'},
          );
          expect(mismatch.status, 409);
          final archivedWhileInUse = await call(
            'DELETE',
            '$branchPath/$branchId',
            token: token,
            headers: {
              'x-operation-id': '78000000-0000-4000-a000-000000000019',
              'if-match': '1',
            },
          );
          expect(archivedWhileInUse.status, 409);
          const archives = {
            '78000000-0000-4000-a000-000000000020': '1',
            '78000000-0000-4000-a000-000000000021': '1',
            '78000000-0000-4000-a000-000000000022': '1',
            '78000000-0000-4000-a000-000000000023': '1',
          };
          final blocked = await call(
            'DELETE',
            '$path/$rootId',
            token: token,
            headers: {
              'x-operation-id': '78000000-0000-4000-a000-000000000018',
              'if-match': '1',
            },
          );
          expect(blocked.status, 409);
          for (final (unit, op) in [
            (centerId, archives.keys.elementAt(0)),
            (teamId, archives.keys.elementAt(1)),
            (sectionId, archives.keys.elementAt(2)),
            (rootId, archives.keys.elementAt(3)),
          ]) {
            final response = await call(
              'DELETE',
              '$path/$unit',
              token: token,
              headers: {'x-operation-id': op, 'if-match': '1'},
            );
            expect(response.status, 200);
            expect(response.body['organization_unit']['archived'], true);
          }
          final audit = await owner.execute(
            Sql.named("""
            SELECT action FROM hr.audit_event
            WHERE user_id=CAST(@actor AS uuid) AND action LIKE 'organization.%'
            ORDER BY id
          """),
            parameters: {'actor': id},
          );
          expect(audit.map((r) => r[0]), [
            'organization.create',
            'organization.create',
            'organization.create',
            'organization.create',
            'organization.create',
            'organization.archive',
            'organization.archive',
            'organization.archive',
            'organization.archive',
          ]);
        },
      );
      test(
        'organization subtree moves are atomic, versioned, bounded, and isolated',
        () async {
          final login = await call(
            'POST',
            '/v1/session',
            body: {'username': user, 'password': secret},
          );
          final token = login.body['token'] as String;
          final company = firstId!;
          final organizationPath =
              '/v1/companies/$company/organization-units';
          final branchPath = '/v1/companies/$company/branches';
          final employeePath = '/v1/companies/$company/employees';
          final prefix = randomBytes(8)
              .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
              .join()
              .toUpperCase();
          var operationIndex = 0;
          var branchIndex = 0;
          var unitIndex = 0;
          var employeeIndex = 0;
          String operationId() =>
              '82000000-0000-4000-a000-${(operationIndex++).toString().padLeft(12, '0')}';
          String? branchActorId;
          String? branchRoleCode;
          String? foreignUnitId;
          String? foreignBranchId;

          Future<String> createBranch(String name) async {
            final code =
                'B${(branchIndex++).toString().padLeft(2, '0')}$prefix';
            final response = await call(
              'POST',
              branchPath,
              token: token,
              body: {
                'code': code,
                'name_ar': 'فرع اصطناعي',
                'name_en': name,
                'name_fr': name,
              },
              headers: {'x-operation-id': operationId()},
            );
            expect(response.status, 201, reason: '${response.body}');
            final branch = response.body['branch']['id'] as String;
            extraBranchIds.add(branch);
            return branch;
          }

          Future<Map<String, dynamic>> createUnit({
            required String kind,
            required String branch,
            String? parent,
          }) async {
            final typeCode = switch (kind) {
              'department' => 'D',
              'section' => 'S',
              'team' => 'T',
              _ => 'C',
            };
            final code =
                '$typeCode${(unitIndex++).toString().padLeft(2, '0')}$prefix';
            final response = await call(
              'POST',
              organizationPath,
              token: token,
              body: {
                'kind': kind,
                'code': code,
                'name_ar': 'وحدة اختبار $kind',
                'name_en': 'Synthetic $kind $code',
                'name_fr': 'Synthetic $kind $code',
                'branch_id': branch,
                'parent_id': parent,
              },
              headers: {'x-operation-id': operationId()},
            );
            expect(response.status, 201, reason: '${response.body}');
            return Map<String, dynamic>.from(response.body['organization_unit']);
          }

          Future<String> createEmployee({
            String? branch,
            String? organizationUnit,
          }) async {
            final employeeNo =
                'E${(employeeIndex++).toString().padLeft(3, '0')}$prefix';
            final response = await call(
              'POST',
              employeePath,
              token: token,
              body: {
                'employee_no': employeeNo,
                'hire_date': '2030-01-01',
                'branch_id': branch,
                'organization_unit_id': organizationUnit,
                'personal': {
                  'name_ar': 'موظف اختبار اصطناعي',
                  'name_en': 'Synthetic subtree employee',
                },
              },
              headers: {'x-operation-id': operationId()},
            );
            expect(response.status, 201, reason: '${response.body}');
            final employee = response.body['employee']['id'] as String;
            employeeIds.add(employee);
            return employee;
          }

          Map<String, dynamic> moveBody({
            required Map<String, dynamic> root,
            required String sourceBranch,
            required String destinationBranch,
            required String? parent,
            required Map<String, int> subtreeVersions,
          }) => {
            'kind': root['kind'],
            'code': root['code'],
            'name_ar': root['name_ar'],
            'name_en': root['name_en'],
            'name_fr': root['name_fr'],
            'source_branch_id': sourceBranch,
            'branch_id': destinationBranch,
            'parent_id': parent,
            'subtree_versions': subtreeVersions,
          };

          Future<List<List<dynamic>>> unitSnapshot(List<String> units) async {
            final rows = await owner.execute(
              Sql.named('''
                SELECT id::text,branch_id::text,parent_id::text,kind,version,
                  archived_at IS NOT NULL
                FROM hr.organization_unit
                WHERE company_id=CAST(@company AS uuid)
                  AND id=ANY(CAST(@units AS uuid[]))
                ORDER BY id
              '''),
              parameters: {'company': company, 'units': units},
            );
            return rows.map((row) => row.toList()).toList();
          }

          Future<int> organizationAuditCount(List<String> units) async {
            final rows = await owner.execute(
              Sql.named('''
                SELECT count(*)::int FROM hr.audit_event
                WHERE company_id=CAST(@company AS uuid)
                  AND resource_id=ANY(CAST(@units AS uuid[]))
                  AND action LIKE 'organization.%'
              '''),
              parameters: {'company': company, 'units': units},
            );
            return rows.single.first as int;
          }

          Future<List<List<dynamic>>> receiptSnapshot(
            String actor,
            String operation,
          ) async {
            final rows = await owner.execute(
              Sql.named('''
                SELECT encode(request_digest,'hex'),response::text
                FROM hr.operation_receipt
                WHERE company_id=CAST(@company AS uuid)
                  AND user_id=CAST(@actor AS uuid)
                  AND operation_id=CAST(@operation AS uuid)
              '''),
              parameters: {
                'company': company,
                'actor': actor,
                'operation': operation,
              },
            );
            return rows.map((row) => row.toList()).toList();
          }

          final otherCompany = (await owner.execute(
            "SELECT id::text FROM hr.company WHERE code='SYNTH_B'",
          )).single.first as String;

          try {
          final sourceBranch = await createBranch('Synthetic move source');
          final destinationBranch = await createBranch(
            'Synthetic move destination',
          );
          final alternateDestinationBranch = await createBranch(
            'Synthetic alternate destination',
          );
          final sourceDepartment = await createUnit(
            kind: 'department',
            branch: sourceBranch,
          );
          final destinationDepartment = await createUnit(
            kind: 'department',
            branch: destinationBranch,
          );
          final alternateDestinationDepartment = await createUnit(
            kind: 'department',
            branch: alternateDestinationBranch,
          );
          final destinationSection = await createUnit(
            kind: 'section',
            branch: destinationBranch,
            parent: destinationDepartment['id'] as String,
          );
          final archivedDestinationDepartment = await createUnit(
            kind: 'department',
            branch: destinationBranch,
          );
          final archivedDestination = await call(
            'DELETE',
            '$organizationPath/${archivedDestinationDepartment['id']}',
            token: token,
            headers: {
              'x-operation-id': operationId(),
              'if-match': '${archivedDestinationDepartment['version']}',
            },
          );
          expect(archivedDestination.status, 200,
              reason: '${archivedDestination.body}');

          final foreignBranchRow = await owner.execute(
            Sql.named('''
              INSERT INTO hr.branch(company_id,code,name_ar,name_en,name_fr)
              VALUES(CAST(@company AS uuid),@code,'فرع خارجي','Foreign branch','Succursale externe')
              RETURNING id::text
            '''),
            parameters: {'company': otherCompany, 'code': 'X$prefix'},
          );
          foreignBranchId = foreignBranchRow.single.first as String;
          extraForeignBranchIds.add((otherCompany, foreignBranchId!));
          final foreignUnitRow = await owner.execute(
            Sql.named('''
              INSERT INTO hr.organization_unit(
                company_id,branch_id,parent_id,kind,code,name_ar,name_en,name_fr)
              VALUES(CAST(@company AS uuid),CAST(@branch AS uuid),NULL,
                'department',@code,'وحدة خارجية','Foreign unit','Unité externe')
              RETURNING id::text
            '''),
            parameters: {
              'company': otherCompany,
              'branch': foreignBranchId,
              'code': 'X$prefix',
            },
          );
          foreignUnitId = foreignUnitRow.single.first as String;

          final branchActorPasswordHash = (await owner.execute(
            Sql.named(
              'SELECT password_hash FROM hr.app_user WHERE id=CAST(@id AS uuid)',
            ),
            parameters: {'id': id},
          )).single.first as String;
          final branchActorRow = await owner.execute(
            Sql.named('''
              INSERT INTO hr.app_user(username,password_hash)
              VALUES(@username,@hash) RETURNING id::text
            '''),
            parameters: {
              'username': 'org_branch_$prefix',
              'hash': branchActorPasswordHash,
            },
          );
          branchActorId = branchActorRow.single.first as String;
          branchRoleCode = 'org_move_${prefix.toLowerCase()}';
          await owner.runTx((tx) async {
            await tx.execute(
              Sql.named('''
                INSERT INTO hr.membership(company_id,user_id)
                VALUES(CAST(@company AS uuid),CAST(@actor AS uuid))
              '''),
              parameters: {'company': company, 'actor': branchActorId},
            );
            await tx.execute(
              Sql.named('''
                INSERT INTO hr.company_role(company_id,role_code,title)
                VALUES(CAST(@company AS uuid),@role,'Synthetic branch organization manager')
              '''),
              parameters: {
                'company': company,
                'role': branchRoleCode,
              },
            );
            await tx.execute(
              Sql.named('''
                INSERT INTO hr.role_permission(company_id,role_code,permission)
                VALUES(CAST(@company AS uuid),@role,'organization.manage')
              '''),
              parameters: {'company': company, 'role': branchRoleCode},
            );
            for (final branch in [sourceBranch, destinationBranch]) {
              await tx.execute(
                Sql.named('''
                  INSERT INTO hr.user_branch_role(
                    company_id,branch_id,user_id,role_code,created_by)
                  VALUES(CAST(@company AS uuid),CAST(@branch AS uuid),
                    CAST(@actor AS uuid),@role,CAST(@creator AS uuid))
                '''),
                parameters: {
                  'company': company,
                  'branch': branch,
                  'actor': branchActorId,
                  'role': branchRoleCode,
                  'creator': id,
                },
              );
            }
          });

            // Move a populated section subtree that includes an archived
            // descendant, after transferring its current employee through F16.
            final movingSection = await createUnit(
              kind: 'section',
              branch: sourceBranch,
              parent: sourceDepartment['id'] as String,
            );
            final movingTeam = await createUnit(
              kind: 'team',
              branch: sourceBranch,
              parent: movingSection['id'] as String,
            );
            final archivedCostCenter = await createUnit(
              kind: 'cost_center',
              branch: sourceBranch,
              parent: movingTeam['id'] as String,
            );
            final archiveCostCenter = await call(
              'DELETE',
              '$organizationPath/${archivedCostCenter['id']}',
              token: token,
              headers: {
                'x-operation-id': operationId(),
                'if-match': '${archivedCostCenter['version']}',
              },
            );
            expect(archiveCostCenter.status, 200,
                reason: '${archiveCostCenter.body}');

            final historicalEmployee = await createEmployee(
              branch: sourceBranch,
              organizationUnit: movingTeam['id'] as String,
            );
            final transferredEmployee = await call(
              'PATCH',
              '$employeePath/$historicalEmployee/transfer',
              token: token,
              body: {
                'branch_id': destinationBranch,
                'organization_unit_id': destinationDepartment['id'],
              },
              headers: {
                'x-operation-id': operationId(),
                'if-match': '1',
              },
            );
            expect(transferredEmployee.status, 200,
                reason: '${transferredEmployee.body}');

            final descendantVersions = {
              movingTeam['id'] as String: movingTeam['version'] as int,
              archivedCostCenter['id'] as String:
                  (archivedCostCenter['version'] as int) + 1,
            };
            final movingUnitIds = [
              movingSection['id'] as String,
              movingTeam['id'] as String,
              archivedCostCenter['id'] as String,
            ];
            final trackedUnitIds = [
              sourceDepartment['id'] as String,
              destinationDepartment['id'] as String,
              alternateDestinationDepartment['id'] as String,
              destinationSection['id'] as String,
              archivedDestinationDepartment['id'] as String,
              ...movingUnitIds,
            ];
            final initialMoveBody = moveBody(
              root: movingSection,
              sourceBranch: sourceBranch,
              destinationBranch: destinationBranch,
              parent: destinationDepartment['id'] as String,
              subtreeVersions: descendantVersions,
            );

            Future<void> expectRejectedMoveWithoutEffects({
              required Map<String, dynamic> body,
              required String operation,
              String ifMatch = '1',
              int status = 409,
              String error = 'organization_conflict',
            }) async {
              final unitsBefore = await unitSnapshot(trackedUnitIds);
              final auditBefore = await organizationAuditCount(trackedUnitIds);
              final response = await call(
                'PUT',
                '$organizationPath/${movingSection['id']}',
                token: token,
                body: body,
                headers: {
                  'x-operation-id': operation,
                  'if-match': ifMatch,
                },
              );
              expect(response.status, status, reason: '${response.body}');
              expect(response.body, {'error': error});
              expect(await unitSnapshot(trackedUnitIds), unitsBefore);
              expect(await organizationAuditCount(trackedUnitIds), auditBefore);
              expect(await receiptSnapshot(id!, operation), isEmpty);
            }

            await expectRejectedMoveWithoutEffects(
              body: initialMoveBody,
              operation: operationId(),
              ifMatch: '99',
            );
            await expectRejectedMoveWithoutEffects(
              body: {
                ...initialMoveBody,
                'subtree_versions': {
                  movingTeam['id'] as String: descendantVersions[
                    movingTeam['id'] as String
                  ]!,
                },
              },
              operation: operationId(),
            );
            await expectRejectedMoveWithoutEffects(
              body: {
                ...initialMoveBody,
                'subtree_versions': {
                  ...descendantVersions,
                  'a3000000-0000-4000-a000-000000000001': 1,
                },
              },
              operation: operationId(),
            );
            await expectRejectedMoveWithoutEffects(
              body: {
                ...initialMoveBody,
                'subtree_versions': {
                  ...descendantVersions,
                  movingTeam['id'] as String:
                      descendantVersions[movingTeam['id'] as String]! + 1,
                },
              },
              operation: operationId(),
            );
            await expectRejectedMoveWithoutEffects(
              body: {
                ...initialMoveBody,
                'source_branch_id': destinationBranch,
              },
              operation: operationId(),
            );
            await expectRejectedMoveWithoutEffects(
              body: {
                ...initialMoveBody,
                'parent_id': movingTeam['id'],
              },
              operation: operationId(),
            );
            await expectRejectedMoveWithoutEffects(
              body: {
                ...initialMoveBody,
                'parent_id': destinationSection['id'],
              },
              operation: operationId(),
            );
            await expectRejectedMoveWithoutEffects(
              body: {
                ...initialMoveBody,
                'parent_id': archivedDestinationDepartment['id'],
              },
              operation: operationId(),
            );
            await expectRejectedMoveWithoutEffects(
              body: {
                ...initialMoveBody,
                'parent_id': foreignUnitId,
                'branch_id': foreignBranchId,
              },
              operation: operationId(),
            );

            final branchLogin = await call(
              'POST',
              '/v1/session',
              body: {
                'username': 'org_branch_$prefix',
                'password': secret,
              },
            );
            expect(branchLogin.status, 201);
            final branchToken = branchLogin.body['token'] as String;
            final branchUnitsBefore = await unitSnapshot(trackedUnitIds);
            final branchAuditBefore = await organizationAuditCount(
              trackedUnitIds,
            );
            final branchOnlyOperation = operationId();
            final branchOnlyMove = await call(
              'PUT',
              '$organizationPath/${movingSection['id']}',
              token: branchToken,
              body: initialMoveBody,
              headers: {
                'x-operation-id': branchOnlyOperation,
                'if-match': '${movingSection['version']}',
              },
            );
            expect(branchOnlyMove.status, 403);
            expect(branchOnlyMove.body, {'error': 'forbidden'});
            expect(await unitSnapshot(trackedUnitIds), branchUnitsBefore);
            expect(
              await organizationAuditCount(trackedUnitIds),
              branchAuditBefore,
            );
            expect(
              await receiptSnapshot(branchActorId!, branchOnlyOperation),
              isEmpty,
            );

            final foreignCompanyOperation = operationId();
            final foreignCompanyUnitsBefore = await unitSnapshot(trackedUnitIds);
            final foreignCompanyAuditBefore =
                await organizationAuditCount(trackedUnitIds);
            final foreignCompanyMove = await call(
              'PUT',
              '/v1/companies/$otherCompany/organization-units/${movingSection['id']}',
              token: token,
              body: initialMoveBody,
              headers: {
                'x-operation-id': foreignCompanyOperation,
                'if-match': '${movingSection['version']}',
              },
            );
            expect(foreignCompanyMove.status, 403);
            expect(foreignCompanyMove.body, {'error': 'forbidden'});
            expect(await unitSnapshot(trackedUnitIds), foreignCompanyUnitsBefore);
            expect(
              await organizationAuditCount(trackedUnitIds),
              foreignCompanyAuditBefore,
            );
            expect(await receiptSnapshot(id!, foreignCompanyOperation), isEmpty);

            final padding = List<String>.filled(1024 * 1024, 'x').join();
            await expectRejectedMoveWithoutEffects(
              body: {...initialMoveBody, 'padding': padding},
              operation: operationId(),
              status: 413,
              error: 'organization_subtree_too_large',
            );
            Map<String, int> versionMapWithEntries(int count) => {
              for (var index = 0; index < count; index++)
                'a3000000-0000-4000-a000-${index.toString().padLeft(12, '0')}': 1,
            };
            await expectRejectedMoveWithoutEffects(
              body: {
                ...initialMoveBody,
                'subtree_versions': versionMapWithEntries(10000),
              },
              operation: operationId(),
            );
            await expectRejectedMoveWithoutEffects(
              body: {
                ...initialMoveBody,
                'subtree_versions': versionMapWithEntries(10001),
              },
              operation: operationId(),
              status: 413,
              error: 'organization_subtree_too_large',
            );

            final employeeHistoryBefore = await owner.execute(
              Sql.named('''
                SELECT id,action,version,changed_fields::text,occurred_at::text
                FROM hr.employee_history
                WHERE company_id=CAST(@company AS uuid)
                  AND employee_id=CAST(@employee AS uuid)
                ORDER BY id
              '''),
              parameters: {'company': company, 'employee': historicalEmployee},
            );
            final employeePlacementBefore = await owner.execute(
              Sql.named('''
                SELECT branch_id::text,organization_unit_id::text,status,version,
                  archived_at IS NOT NULL
                FROM hr.employee
                WHERE company_id=CAST(@company AS uuid)
                  AND id=CAST(@employee AS uuid)
              '''),
              parameters: {'company': company, 'employee': historicalEmployee},
            );
            final moveAuditBefore = await organizationAuditCount(movingUnitIds);
            final successfulMoveOperation = operationId();
            final moved = await call(
              'PUT',
              '$organizationPath/${movingSection['id']}',
              token: token,
              body: initialMoveBody,
              headers: {
                'x-operation-id': successfulMoveOperation,
                'if-match': '${movingSection['version']}',
              },
            );
            expect(moved.status, 200, reason: '${moved.body}');
            expect(moved.body['organization_unit']['branch_id'], destinationBranch);
            expect(
              moved.body['organization_unit']['parent_id'],
              destinationDepartment['id'],
            );
            final movedRows = await unitSnapshot(movingUnitIds);
            expect(movedRows, hasLength(3));
            for (final row in movedRows) {
              expect(row[1], destinationBranch);
            }
            final movedSection = movedRows.singleWhere(
              (row) => row[0] == movingSection['id'],
            );
            expect(movedSection[2], destinationDepartment['id']);
            expect(movedSection[4], (movingSection['version'] as int) + 1);
            final movedTeam = movedRows.singleWhere(
              (row) => row[0] == movingTeam['id'],
            );
            expect(movedTeam[2], movingSection['id']);
            expect(movedTeam[4], (movingTeam['version'] as int) + 1);
            final movedCostCenter = movedRows.singleWhere(
              (row) => row[0] == archivedCostCenter['id'],
            );
            expect(movedCostCenter[2], movingTeam['id']);
            expect(movedCostCenter[4], descendantVersions[
              archivedCostCenter['id'] as String,
            ]! + 1);
            expect(movedCostCenter[5], isTrue);
            expect(
              await organizationAuditCount(movingUnitIds),
              moveAuditBefore + movingUnitIds.length,
            );

            final successfulReceipt = await receiptSnapshot(
              id!,
              successfulMoveOperation,
            );
            expect(successfulReceipt, hasLength(1));
            final auditAfterMove = await organizationAuditCount(movingUnitIds);
            final employeeHistoryAfter = await owner.execute(
              Sql.named('''
                SELECT id,action,version,changed_fields::text,occurred_at::text
                FROM hr.employee_history
                WHERE company_id=CAST(@company AS uuid)
                  AND employee_id=CAST(@employee AS uuid)
                ORDER BY id
              '''),
              parameters: {'company': company, 'employee': historicalEmployee},
            );
            final employeePlacementAfter = await owner.execute(
              Sql.named('''
                SELECT branch_id::text,organization_unit_id::text,status,version,
                  archived_at IS NOT NULL
                FROM hr.employee
                WHERE company_id=CAST(@company AS uuid)
                  AND id=CAST(@employee AS uuid)
              '''),
              parameters: {'company': company, 'employee': historicalEmployee},
            );
            expect(
              employeeHistoryAfter.map((row) => row.toList()).toList(),
              employeeHistoryBefore.map((row) => row.toList()).toList(),
            );
            expect(
              employeePlacementAfter.map((row) => row.toList()).toList(),
              employeePlacementBefore.map((row) => row.toList()).toList(),
            );

            final reorderedReplayBody = {
              ...initialMoveBody,
              'subtree_versions': {
                archivedCostCenter['id'] as String:
                    descendantVersions[archivedCostCenter['id'] as String]!,
                movingTeam['id'] as String:
                    descendantVersions[movingTeam['id'] as String]!,
              },
            };
            final normalizedReplay = await call(
              'PUT',
              '$organizationPath/${movingSection['id']}',
              token: token,
              body: reorderedReplayBody,
              headers: {
                'x-operation-id': successfulMoveOperation,
                'if-match': '${movingSection['version']}',
              },
            );
            expect(normalizedReplay.status, 200);
            expect(normalizedReplay.body, moved.body);
            expect(await unitSnapshot(movingUnitIds), movedRows);
            expect(await organizationAuditCount(movingUnitIds), auditAfterMove);
            expect(
              await receiptSnapshot(id!, successfulMoveOperation),
              successfulReceipt,
            );
            final changedVersionReplay = await call(
              'PUT',
              '$organizationPath/${movingSection['id']}',
              token: token,
              body: {
                ...initialMoveBody,
                'subtree_versions': {
                  ...descendantVersions,
                  movingTeam['id'] as String:
                      descendantVersions[movingTeam['id'] as String]! + 1,
                },
              },
              headers: {
                'x-operation-id': successfulMoveOperation,
                'if-match': '${movingSection['version']}',
              },
            );
            expect(changedVersionReplay.status, 409);
            expect(changedVersionReplay.body, {'error': 'organization_conflict'});
            expect(await unitSnapshot(movingUnitIds), movedRows);
            expect(await organizationAuditCount(movingUnitIds), auditAfterMove);
            expect(
              await receiptSnapshot(id!, successfulMoveOperation),
              successfulReceipt,
            );

            // Any current employee link blocks the move, regardless of
            // employee status or archive state. Keep each state synthetic and
            // verify that a blocked attempt leaves both sides untouched.
            for (final state in [
              'active',
              'suspended',
              'terminated',
              'archived',
            ]) {
              final linkedSection = await createUnit(
                kind: 'section',
                branch: sourceBranch,
                parent: sourceDepartment['id'] as String,
              );
              final linkedEmployee = await createEmployee(
                branch: sourceBranch,
                organizationUnit: linkedSection['id'] as String,
              );
              if (state == 'suspended' || state == 'terminated') {
                final statusResponse = await call(
                  'PATCH',
                  '$employeePath/$linkedEmployee/status',
                  token: token,
                  body: {'status': state},
                  headers: {
                    'x-operation-id': operationId(),
                    'if-match': '1',
                  },
                );
                expect(statusResponse.status, 200,
                    reason: '${statusResponse.body}');
              } else if (state == 'archived') {
                final archiveResponse = await call(
                  'DELETE',
                  '$employeePath/$linkedEmployee',
                  token: token,
                  headers: {
                    'x-operation-id': operationId(),
                    'if-match': '1',
                  },
                );
                expect(archiveResponse.status, 200,
                    reason: '${archiveResponse.body}');
              }
              final linkedUnitIds = [linkedSection['id'] as String];
              final linkedUnitsBefore = await unitSnapshot(linkedUnitIds);
              final linkedAuditBefore =
                  await organizationAuditCount(linkedUnitIds);
              final employeeBefore = await owner.execute(
                Sql.named('''
                  SELECT branch_id::text,organization_unit_id::text,status,
                    archived_at IS NOT NULL,version
                  FROM hr.employee
                  WHERE company_id=CAST(@company AS uuid)
                    AND id=CAST(@employee AS uuid)
                '''),
                parameters: {'company': company, 'employee': linkedEmployee},
              );
              final blockedOperation = operationId();
              final blockedMove = await call(
                'PUT',
                '$organizationPath/${linkedSection['id']}',
                token: token,
                body: moveBody(
                  root: linkedSection,
                  sourceBranch: sourceBranch,
                  destinationBranch: destinationBranch,
                  parent: destinationDepartment['id'] as String,
                  subtreeVersions: const {},
                ),
                headers: {
                  'x-operation-id': blockedOperation,
                  'if-match': '${linkedSection['version']}',
                },
              );
              expect(blockedMove.status, 409,
                  reason: '${blockedMove.body}');
              expect(blockedMove.body, {
                'error': 'organization_subtree_has_current_assignments',
              });
              expect(await unitSnapshot(linkedUnitIds), linkedUnitsBefore);
              expect(
                await organizationAuditCount(linkedUnitIds),
                linkedAuditBefore,
              );
              expect(await receiptSnapshot(id!, blockedOperation), isEmpty);
              final employeeAfter = await owner.execute(
                Sql.named('''
                  SELECT branch_id::text,organization_unit_id::text,status,
                    archived_at IS NOT NULL,version
                  FROM hr.employee
                  WHERE company_id=CAST(@company AS uuid)
                    AND id=CAST(@employee AS uuid)
                '''),
                parameters: {'company': company, 'employee': linkedEmployee},
              );
              expect(
                employeeAfter.map((row) => row.toList()).toList(),
                employeeBefore.map((row) => row.toList()).toList(),
              );
              expect(employeeAfter.single[1], linkedSection['id']);
              expect(
                employeeAfter.single[2],
                state == 'suspended' || state == 'terminated' ? state : 'active',
              );
              expect(employeeAfter.single[3], state == 'archived');
            }

            // Race a first assignment into a subtree against its move. The
            // transaction lock order must allow exactly one operation to
            // commit, with no mixed branch/link state.
            final raceSection = await createUnit(
              kind: 'section',
              branch: sourceBranch,
              parent: sourceDepartment['id'] as String,
            );
            final raceEmployee = await createEmployee(branch: sourceBranch);
            final raceUnitIds = [raceSection['id'] as String];
            final raceMoveOperation = operationId();
            final raceTransferOperation = operationId();
            final raceAuditBefore = await organizationAuditCount(raceUnitIds);
            final raceMoveBody = moveBody(
              root: raceSection,
              sourceBranch: sourceBranch,
              destinationBranch: destinationBranch,
              parent: destinationDepartment['id'] as String,
              subtreeVersions: const {},
            );
            final raceResults = await Future.wait([
              call(
                'PUT',
                '$organizationPath/${raceSection['id']}',
                token: token,
                body: raceMoveBody,
                headers: {
                  'x-operation-id': raceMoveOperation,
                  'if-match': '${raceSection['version']}',
                },
              ),
              call(
                'PATCH',
                '$employeePath/$raceEmployee/transfer',
                token: token,
                body: {
                  'branch_id': sourceBranch,
                  'organization_unit_id': raceSection['id'],
                },
                headers: {
                  'x-operation-id': raceTransferOperation,
                  'if-match': '1',
                },
              ),
            ]);
            final raceMove = raceResults[0];
            final raceTransfer = raceResults[1];
            expect(
              raceMove.status == 200 ||
                  (raceMove.status == 409 &&
                      raceMove.body == {
                        'error': 'organization_subtree_has_current_assignments',
                      }),
              isTrue,
              reason: '${raceMove.status} ${raceMove.body}',
            );
            expect(
              raceTransfer.status == 200 || raceTransfer.status == 409,
              isTrue,
              reason: '${raceTransfer.status} ${raceTransfer.body}',
            );
            final raceUnitAfter = (await unitSnapshot(raceUnitIds)).single;
            final raceEmployeeAfter = (await owner.execute(
              Sql.named('''
                SELECT branch_id::text,organization_unit_id::text,status,
                  archived_at IS NOT NULL
                FROM hr.employee
                WHERE company_id=CAST(@company AS uuid)
                  AND id=CAST(@employee AS uuid)
              '''),
              parameters: {'company': company, 'employee': raceEmployee},
            )).single;
            if (raceMove.status == 200) {
              expect(raceTransfer.status, 409);
              expect(raceUnitAfter[1], destinationBranch);
              expect(raceUnitAfter[2], destinationDepartment['id']);
              expect(raceEmployeeAfter[0], sourceBranch);
              expect(raceEmployeeAfter[1], isNull);
            } else {
              expect(raceTransfer.status, 200);
              expect(raceUnitAfter[1], sourceBranch);
              expect(raceUnitAfter[2], sourceDepartment['id']);
              expect(raceEmployeeAfter[0], sourceBranch);
              expect(raceEmployeeAfter[1], raceSection['id']);
            }
            expect(
              await organizationAuditCount(raceUnitIds),
              raceAuditBefore + (raceMove.status == 200 ? 1 : 0),
            );
            expect(
              await receiptSnapshot(id!, raceMoveOperation),
              raceMove.status == 200 ? hasLength(1) : isEmpty,
            );
            expect(
              await receiptSnapshot(id!, raceTransferOperation),
              raceTransfer.status == 200 ? hasLength(1) : isEmpty,
            );
          } finally {
            if (foreignUnitId case final String unit) {
              await owner.execute(
                Sql.named(
                  'DELETE FROM hr.organization_unit WHERE company_id=CAST(@company AS uuid) AND id=CAST(@unit AS uuid)',
                ),
                parameters: {'company': otherCompany, 'unit': unit},
              );
            }
            if (branchActorId case final String actor) {
              await owner.runTx((tx) async {
                for (final table in [
                  'operation_receipt',
                  'audit_event',
                  'session',
                ]) {
                  await tx.execute(
                    Sql.named(
                      'DELETE FROM hr.$table WHERE user_id=CAST(@actor AS uuid)',
                    ),
                    parameters: {'actor': actor},
                  );
                }
                await tx.execute(
                  Sql.named(
                    'DELETE FROM hr.user_branch_role_version WHERE user_id=CAST(@actor AS uuid)',
                  ),
                  parameters: {'actor': actor},
                );
                await tx.execute(
                  Sql.named(
                    'DELETE FROM hr.user_branch_role WHERE user_id=CAST(@actor AS uuid)',
                  ),
                  parameters: {'actor': actor},
                );
                await tx.execute(
                  Sql.named(
                    'DELETE FROM hr.membership WHERE user_id=CAST(@actor AS uuid)',
                  ),
                  parameters: {'actor': actor},
                );
                await tx.execute(
                  Sql.named(
                    'DELETE FROM hr.app_user WHERE id=CAST(@actor AS uuid)',
                  ),
                  parameters: {'actor': actor},
                );
                if (branchRoleCode case final String role) {
                  await tx.execute(
                    Sql.named('''
                      DELETE FROM hr.role_permission
                      WHERE company_id=CAST(@company AS uuid) AND role_code=@role
                    '''),
                    parameters: {'company': company, 'role': role},
                  );
                  await tx.execute(
                    Sql.named('''
                      DELETE FROM hr.company_role
                      WHERE company_id=CAST(@company AS uuid) AND role_code=@role
                    '''),
                    parameters: {'company': company, 'role': role},
                  );
                }
              });
            }

            // Release employee links first, then delete every synthetic unit
            // leaf-first. This runs even when branch/unit setup fails midway.
            await owner.runTx((tx) async {
              final scopedEmployees = await tx.execute(
                Sql.named('''
                  SELECT id::text FROM hr.employee
                  WHERE company_id=CAST(@company AS uuid)
                    AND employee_no LIKE @pattern
                '''),
                parameters: {'company': company, 'pattern': 'E%$prefix'},
              );
              for (final row in scopedEmployees) {
                final employee = row.first as String;
                for (final table in [
                  'employee_disciplinary_history',
                  'employee_disciplinary_record',
                  'employee_promotion',
                  'employee_work_schedule_change',
                  'employee_training_history',
                  'employee_training_record',
                  'employee_profile_photo',
                  'employee_performance_history',
                  'employee_performance_review',
                  'employee_asset_history',
                  'employee_asset',
                  'employee_loan_history',
                  'employee_loan',
                  'employee_document_history',
                  'employee_document',
                  'employee_leave_history',
                  'employee_leave',
                  'employee_history',
                  'employee_contract_revision',
                  'employee_contract_approval_event',
                  'employee_contract_history',
                  'employee_contract',
                  'employee_compensation',
                  'employee_private',
                  'employee_private_index',
                ]) {
                  await tx.execute(
                    Sql.named('''
                      DELETE FROM hr.$table
                      WHERE company_id=CAST(@company AS uuid)
                        AND employee_id=CAST(@employee AS uuid)
                    '''),
                    parameters: {'company': company, 'employee': employee},
                  );
                }
                await tx.execute(
                  Sql.named('''
                    DELETE FROM hr.audit_event
                    WHERE company_id=CAST(@company AS uuid)
                      AND resource_id=CAST(@employee AS uuid)
                  '''),
                  parameters: {'company': company, 'employee': employee},
                );
                await tx.execute(
                  Sql.named('''
                    DELETE FROM hr.employee
                    WHERE company_id=CAST(@company AS uuid)
                      AND id=CAST(@employee AS uuid)
                  '''),
                  parameters: {'company': company, 'employee': employee},
                );
              }
              final scopedUnits = await tx.execute(
                Sql.named('''
                  WITH RECURSIVE scoped AS (
                    SELECT id,parent_id
                    FROM hr.organization_unit
                    WHERE company_id=CAST(@company AS uuid)
                      AND code LIKE @pattern
                  ), unit_depth AS (
                    SELECT id,parent_id,0 AS depth
                    FROM scoped WHERE parent_id IS NULL
                    UNION ALL
                    SELECT child.id,child.parent_id,parent.depth+1
                    FROM scoped child
                    JOIN unit_depth parent ON child.parent_id=parent.id
                  )
                  SELECT id::text FROM unit_depth ORDER BY depth DESC,id
                '''),
                parameters: {
                  'company': company,
                  'pattern': '%$prefix',
                },
              );
              for (final row in scopedUnits) {
                await tx.execute(
                  Sql.named('''
                    DELETE FROM hr.audit_event
                    WHERE company_id=CAST(@company AS uuid)
                      AND resource_id=CAST(@unit AS uuid)
                  '''),
                  parameters: {'company': company, 'unit': row.first},
                );
                await tx.execute(
                  Sql.named('''
                    DELETE FROM hr.organization_unit
                    WHERE company_id=CAST(@company AS uuid)
                      AND id=CAST(@unit AS uuid)
                  '''),
                  parameters: {'company': company, 'unit': row.first},
                );
              }
              await tx.execute(
                Sql.named('''
                  DELETE FROM hr.branch
                  WHERE company_id=CAST(@company AS uuid)
                    AND code LIKE @pattern
                '''),
                parameters: {
                  'company': company,
                  'pattern': 'B%$prefix',
                },
              );
            });
            if (foreignBranchId case final String branch) {
              await owner.execute(
                Sql.named('''
                  DELETE FROM hr.organization_unit
                  WHERE company_id=CAST(@company AS uuid)
                    AND branch_id=CAST(@branch AS uuid)
                '''),
                parameters: {'company': otherCompany, 'branch': branch},
              );
              await owner.execute(
                Sql.named('''
                  DELETE FROM hr.branch
                  WHERE company_id=CAST(@company AS uuid)
                    AND id=CAST(@branch AS uuid)
                '''),
                parameters: {'company': otherCompany, 'branch': branch},
              );
              extraForeignBranchIds.removeWhere(
                (entry) => entry.company == otherCompany && entry.branch == branch,
              );
            }
          }
        },
      );
      test(
        'branch and organization archives preserve active employee assignments and reject unsafe reactivation',
        () async {
          final login = await call(
            'POST',
            '/v1/session',
            body: {'username': user, 'password': secret},
          );
          final token = login.body['token'] as String;
          final prefix = suffix.substring(0, 10).toUpperCase();
          final archiveBranchCode = 'AR$prefix';
          final branchPath = '/v1/companies/$firstId/branches';
          final orgPath = '/v1/companies/$firstId/organization-units';
          final employeesPath = '/v1/companies/$firstId/employees';
          const branchCreateOp = '90100000-0000-4000-a000-000000000001';
          const unitCreateOp = '90100000-0000-4000-a000-000000000002';
          final branchCreated = await call(
            'POST',
            branchPath,
            token: token,
            body: {
              'code': archiveBranchCode,
              'name_ar': 'فرع أرشفة اصطناعي',
              'name_en': 'Synthetic archive branch',
              'name_fr': 'Succursale d’archivage synthétique',
            },
            headers: {'x-operation-id': branchCreateOp},
          );
          expect(branchCreated.status, 201, reason: '${branchCreated.body}');
          final branchId = branchCreated.body['branch']['id'] as String;
          final unitCreated = await call(
            'POST',
            orgPath,
            token: token,
            body: {
              'kind': 'department',
              'code': 'D$prefix',
              'name_ar': 'وحدة أرشفة اصطناعية',
              'name_en': 'Synthetic archive unit',
              'name_fr': 'Unité d’archivage synthétique',
              'branch_id': branchId,
              'parent_id': null,
            },
            headers: {'x-operation-id': unitCreateOp},
          );
          expect(unitCreated.status, 201, reason: '${unitCreated.body}');
          final unitId = unitCreated.body['organization_unit']['id'] as String;
          Future<String> createEmployee({
            required String employeeNo,
            String? organizationUnitId,
            required String operation,
          }) async {
            final response = await call(
              'POST',
              employeesPath,
              token: token,
              body: {
                'employee_no': employeeNo,
                'hire_date': '2030-01-01',
                'branch_id': branchId,
                'organization_unit_id': organizationUnitId,
                'personal': {
                  'name_ar': 'موظف أرشفة اصطناعي',
                  'name_en': 'Synthetic archive employee',
                },
              },
              headers: {'x-operation-id': operation},
            );
            expect(response.status, 201, reason: '${response.body}');
            final employeeId = response.body['employee']['id'] as String;
            employeeIds.add(employeeId);
            return employeeId;
          }

          const branchEmployeeCreateOp =
              '90100000-0000-4000-a000-000000000003';
          const unitEmployeeCreateOp =
              '90100000-0000-4000-a000-000000000004';
          const archivedUnitEmployeeCreateOp =
              '90100000-0000-4000-a000-000000000005';
          final branchEmployeeId = await createEmployee(
            employeeNo: 'BR$prefix',
            operation: branchEmployeeCreateOp,
          );
          final unitEmployeeId = await createEmployee(
            employeeNo: 'UN$prefix',
            organizationUnitId: unitId,
            operation: unitEmployeeCreateOp,
          );
          final archivedUnitEmployeeId = await createEmployee(
            employeeNo: 'AR$prefix',
            organizationUnitId: unitId,
            operation: archivedUnitEmployeeCreateOp,
          );
          const deniedBranchArchiveOp =
              '90100000-0000-4000-a000-000000000006';
          const deniedUnitArchiveOp =
              '90100000-0000-4000-a000-000000000007';

          final branchAuditBefore = await owner.execute(
            Sql.named('''
              SELECT count(*)::int FROM hr.audit_event
              WHERE company_id=CAST(@company AS uuid)
                AND resource_id=CAST(@branch AS uuid) AND action='branch.archive'
            '''),
            parameters: {'company': firstId, 'branch': branchId},
          );
          final deniedBranchArchive = await call(
            'DELETE',
            '$branchPath/$branchId',
            token: token,
            headers: {
              'x-operation-id': deniedBranchArchiveOp,
              'if-match': '1',
            },
          );
          expect(deniedBranchArchive.status, 409,
              reason: '${deniedBranchArchive.body}');
          expect(deniedBranchArchive.body['error'], 'branch_has_active_employees');
          final branchAfterDeniedArchive = await owner.execute(
            Sql.named('''
              SELECT archived_at IS NOT NULL,version FROM hr.branch
              WHERE company_id=CAST(@company AS uuid) AND id=CAST(@branch AS uuid)
            '''),
            parameters: {'company': firstId, 'branch': branchId},
          );
          expect(branchAfterDeniedArchive.single[0], isFalse);
          expect(branchAfterDeniedArchive.single[1], 1);
          final branchAuditAfter = await owner.execute(
            Sql.named('''
              SELECT count(*)::int FROM hr.audit_event
              WHERE company_id=CAST(@company AS uuid)
                AND resource_id=CAST(@branch AS uuid) AND action='branch.archive'
            '''),
            parameters: {'company': firstId, 'branch': branchId},
          );
          expect(branchAuditAfter.single[0], branchAuditBefore.single[0]);
          final deniedBranchReceipt = await owner.execute(
            Sql.named('''
              SELECT count(*)::int FROM hr.operation_receipt
              WHERE company_id=CAST(@company AS uuid) AND user_id=CAST(@actor AS uuid)
                AND operation_id=CAST(@operation AS uuid)
            '''),
            parameters: {
              'company': firstId,
              'actor': id,
              'operation': deniedBranchArchiveOp,
            },
          );
          expect(deniedBranchReceipt.single[0], 0);

          final unitAuditBefore = await owner.execute(
            Sql.named('''
              SELECT count(*)::int FROM hr.audit_event
              WHERE company_id=CAST(@company AS uuid)
                AND resource_id=CAST(@unit AS uuid) AND action='organization.archive'
            '''),
            parameters: {'company': firstId, 'unit': unitId},
          );
          final deniedUnitArchive = await call(
            'DELETE',
            '$orgPath/$unitId',
            token: token,
            headers: {
              'x-operation-id': deniedUnitArchiveOp,
              'if-match': '1',
            },
          );
          expect(deniedUnitArchive.status, 409,
              reason: '${deniedUnitArchive.body}');
          expect(deniedUnitArchive.body['error'],
              'organization_unit_has_active_employees');
          final unitAfterDeniedArchive = await owner.execute(
            Sql.named('''
              SELECT archived_at IS NOT NULL,version FROM hr.organization_unit
              WHERE company_id=CAST(@company AS uuid) AND id=CAST(@unit AS uuid)
            '''),
            parameters: {'company': firstId, 'unit': unitId},
          );
          expect(unitAfterDeniedArchive.single[0], isFalse);
          expect(unitAfterDeniedArchive.single[1], 1);
          final unitAuditAfter = await owner.execute(
            Sql.named('''
              SELECT count(*)::int FROM hr.audit_event
              WHERE company_id=CAST(@company AS uuid)
                AND resource_id=CAST(@unit AS uuid) AND action='organization.archive'
            '''),
            parameters: {'company': firstId, 'unit': unitId},
          );
          expect(unitAuditAfter.single[0], unitAuditBefore.single[0]);
          final deniedUnitReceipt = await owner.execute(
            Sql.named('''
              SELECT count(*)::int FROM hr.operation_receipt
              WHERE company_id=CAST(@company AS uuid) AND user_id=CAST(@actor AS uuid)
                AND operation_id=CAST(@operation AS uuid)
            '''),
            parameters: {
              'company': firstId,
              'actor': id,
              'operation': deniedUnitArchiveOp,
            },
          );
          expect(deniedUnitReceipt.single[0], 0);

          final suspendBranchEmployee = await call(
            'PATCH',
            '$employeesPath/$branchEmployeeId/status',
            token: token,
            body: {'status': 'suspended'},
            headers: {
              'x-operation-id': '90100000-0000-4000-a000-000000000008',
              'if-match': '1',
            },
          );
          expect(suspendBranchEmployee.status, 200,
              reason: '${suspendBranchEmployee.body}');
          final suspendUnitEmployee = await call(
            'PATCH',
            '$employeesPath/$unitEmployeeId/status',
            token: token,
            body: {'status': 'suspended'},
            headers: {
              'x-operation-id': '90100000-0000-4000-a000-000000000009',
              'if-match': '1',
            },
          );
          expect(suspendUnitEmployee.status, 200,
              reason: '${suspendUnitEmployee.body}');
          final archivedEmployee = await call(
            'DELETE',
            '$employeesPath/$archivedUnitEmployeeId',
            token: token,
            headers: {
              'x-operation-id': '90100000-0000-4000-a000-000000000010',
              'if-match': '1',
            },
          );
          expect(archivedEmployee.status, 204);

          const successfulUnitArchiveOp =
              '90100000-0000-4000-a000-000000000011';
          final successfulUnitArchive = await call(
            'DELETE',
            '$orgPath/$unitId',
            token: token,
            headers: {
              'x-operation-id': successfulUnitArchiveOp,
              'if-match': '1',
            },
          );
          expect(successfulUnitArchive.status, 200,
              reason: '${successfulUnitArchive.body}');
          expect(successfulUnitArchive.body['organization_unit']['archived'], true);

          const reactivateUnitEmployeeOp =
              '90100000-0000-4000-a000-000000000012';
          final unitEmployeeAuditBeforeReactivation = await owner.execute(
            Sql.named('''
              SELECT count(*)::int FROM hr.audit_event
              WHERE company_id=CAST(@company AS uuid)
                AND resource_id=CAST(@employee AS uuid)
                AND action='employee.reactivated'
            '''),
            parameters: {'company': firstId, 'employee': unitEmployeeId},
          );
          final unitEmployeeBeforeReactivation = await owner.execute(
            Sql.named('''
              SELECT e.status,e.version,
                (SELECT count(*)::int FROM hr.employee_history h
                 WHERE h.company_id=e.company_id AND h.employee_id=e.id)
              FROM hr.employee e WHERE e.company_id=CAST(@company AS uuid)
                AND e.id=CAST(@employee AS uuid)
            '''),
            parameters: {'company': firstId, 'employee': unitEmployeeId},
          );
          final reactivateUnitEmployee = await call(
            'PATCH',
            '$employeesPath/$unitEmployeeId/status',
            token: token,
            body: {'status': 'active'},
            headers: {
              'x-operation-id': reactivateUnitEmployeeOp,
              'if-match': '2',
            },
          );
          expect(reactivateUnitEmployee.status, 409,
              reason: '${reactivateUnitEmployee.body}');
          expect(reactivateUnitEmployee.body['error'], 'employee_conflict');
          final unitEmployeeAfterReactivation = await owner.execute(
            Sql.named('''
              SELECT e.status,e.version,
                (SELECT count(*)::int FROM hr.employee_history h
                 WHERE h.company_id=e.company_id AND h.employee_id=e.id)
              FROM hr.employee e WHERE e.company_id=CAST(@company AS uuid)
                AND e.id=CAST(@employee AS uuid)
            '''),
            parameters: {'company': firstId, 'employee': unitEmployeeId},
          );
          for (var column = 0; column < 3; column++) {
            expect(
              unitEmployeeAfterReactivation.single[column],
              unitEmployeeBeforeReactivation.single[column],
            );
          }
          final unitEmployeeAuditAfterReactivation = await owner.execute(
            Sql.named('''
              SELECT count(*)::int FROM hr.audit_event
              WHERE company_id=CAST(@company AS uuid)
                AND resource_id=CAST(@employee AS uuid)
                AND action='employee.reactivated'
            '''),
            parameters: {'company': firstId, 'employee': unitEmployeeId},
          );
          expect(unitEmployeeAuditAfterReactivation.single[0],
              unitEmployeeAuditBeforeReactivation.single[0]);
          final reactivateUnitReceipt = await owner.execute(
            Sql.named('''
              SELECT count(*)::int FROM hr.operation_receipt
              WHERE company_id=CAST(@company AS uuid) AND user_id=CAST(@actor AS uuid)
                AND operation_id=CAST(@operation AS uuid)
            '''),
            parameters: {
              'company': firstId,
              'actor': id,
              'operation': reactivateUnitEmployeeOp,
            },
          );
          expect(reactivateUnitReceipt.single[0], 0);

          const successfulBranchArchiveOp =
              '90100000-0000-4000-a000-000000000013';
          final successfulBranchArchive = await call(
            'DELETE',
            '$branchPath/$branchId',
            token: token,
            headers: {
              'x-operation-id': successfulBranchArchiveOp,
              'if-match': '1',
            },
          );
          expect(successfulBranchArchive.status, 200,
              reason: '${successfulBranchArchive.body}');
          expect(successfulBranchArchive.body['branch']['archived'], true);

          const reactivateBranchEmployeeOp =
              '90100000-0000-4000-a000-000000000014';
          final branchEmployeeAuditBeforeReactivation = await owner.execute(
            Sql.named('''
              SELECT count(*)::int FROM hr.audit_event
              WHERE company_id=CAST(@company AS uuid)
                AND resource_id=CAST(@employee AS uuid)
                AND action='employee.reactivated'
            '''),
            parameters: {'company': firstId, 'employee': branchEmployeeId},
          );
          final branchEmployeeBeforeReactivation = await owner.execute(
            Sql.named('''
              SELECT e.status,e.version,
                (SELECT count(*)::int FROM hr.employee_history h
                 WHERE h.company_id=e.company_id AND h.employee_id=e.id)
              FROM hr.employee e WHERE e.company_id=CAST(@company AS uuid)
                AND e.id=CAST(@employee AS uuid)
            '''),
            parameters: {'company': firstId, 'employee': branchEmployeeId},
          );
          final reactivateBranchEmployee = await call(
            'PATCH',
            '$employeesPath/$branchEmployeeId/status',
            token: token,
            body: {'status': 'active'},
            headers: {
              'x-operation-id': reactivateBranchEmployeeOp,
              'if-match': '2',
            },
          );
          expect(reactivateBranchEmployee.status, 409,
              reason: '${reactivateBranchEmployee.body}');
          expect(reactivateBranchEmployee.body['error'], 'employee_conflict');
          final branchEmployeeAfterReactivation = await owner.execute(
            Sql.named('''
              SELECT e.status,e.version,
                (SELECT count(*)::int FROM hr.employee_history h
                 WHERE h.company_id=e.company_id AND h.employee_id=e.id)
              FROM hr.employee e WHERE e.company_id=CAST(@company AS uuid)
                AND e.id=CAST(@employee AS uuid)
            '''),
            parameters: {'company': firstId, 'employee': branchEmployeeId},
          );
          for (var column = 0; column < 3; column++) {
            expect(
              branchEmployeeAfterReactivation.single[column],
              branchEmployeeBeforeReactivation.single[column],
            );
          }
          final branchEmployeeAuditAfterReactivation = await owner.execute(
            Sql.named('''
              SELECT count(*)::int FROM hr.audit_event
              WHERE company_id=CAST(@company AS uuid)
                AND resource_id=CAST(@employee AS uuid)
                AND action='employee.reactivated'
            '''),
            parameters: {'company': firstId, 'employee': branchEmployeeId},
          );
          expect(branchEmployeeAuditAfterReactivation.single[0],
              branchEmployeeAuditBeforeReactivation.single[0]);
          final reactivateBranchReceipt = await owner.execute(
            Sql.named('''
              SELECT count(*)::int FROM hr.operation_receipt
              WHERE company_id=CAST(@company AS uuid) AND user_id=CAST(@actor AS uuid)
                AND operation_id=CAST(@operation AS uuid)
            '''),
            parameters: {
              'company': firstId,
              'actor': id,
              'operation': reactivateBranchEmployeeOp,
            },
          );
          expect(reactivateBranchReceipt.single[0], 0);
        },
      );
      test(
        'overnight attendance follows both Beirut clock transitions',
        () async {
          final login = await call(
            'POST',
            '/v1/session',
            body: {'username': user, 'password': secret},
          );
          final token = login.body['token'] as String;
          final companyPath = '/v1/companies/$firstId';
          final attendance = '$companyPath/attendance';
          String operation(int serial) =>
              '46400000-0000-4000-a000-${serial.toString().padLeft(12, '0')}';

          final employee = await call(
            'POST',
            '$companyPath/employees',
            token: token,
            body: {
              'employee_no': 'DST${suffix.toUpperCase()}',
              'hire_date': '2020-01-01',
              'personal': {'name_ar': 'موظف اختبار توقيت بيروت'},
            },
            headers: {'x-operation-id': operation(1)},
          );
          expect(employee.status, 201);
          final employeeId = employee.body['employee']['id'] as String;
          employeeIds.add(employeeId);
          final schedule = await call(
            'POST',
            '$companyPath/employees/$employeeId/work-schedules',
            token: token,
            headers: {'x-operation-id': operation(2), 'if-match': '1'},
            body: {
              'name': 'Synthetic overnight transition shift',
              'type': 'night',
              'weekdays': [1, 2, 3, 4, 5, 6, 7],
              'effective_from': '2025-01-01',
              'start_time': '22:00',
              'end_time': '06:00',
              'ends_next_day': true,
              'break_policy': 'paid',
            },
          );
          expect(schedule.status, 201);

          // Offsets come from IANA's Asia/Beirut time-zone data for 2025.
          final events = [
            ('2025-03-29T22:00:00+02:00', 'in'),
            ('2025-03-30T06:00:00+03:00', 'out'),
            ('2025-10-25T22:00:00+03:00', 'in'),
            ('2025-10-25T23:15:00+03:00', 'break_start'),
            ('2025-10-25T23:15:00+02:00', 'break_end'),
            ('2025-10-26T06:00:00+02:00', 'out'),
          ];
          for (final (index, (time, direction)) in events.indexed) {
            final punch = await call(
              'POST',
              '$attendance/punches',
              token: token,
              body: {
                'employee_id': employeeId,
                'occurred_at': time,
                'direction': direction,
                'reason': 'Synthetic Beirut transition punch',
              },
              headers: {'x-operation-id': operation(3 + index)},
            );
            expect(punch.status, 201);
          }

          // Spring skips one hour. Autumn repeats one hour, also observed by a
          // paid break with matching local clock times and different offsets.
          for (final (date, nextDay, worked, paidBreak, punches) in [
            ('2025-03-29', '2025-03-30', 420, 0, 2),
            ('2025-10-25', '2025-10-26', 540, 60, 4),
          ]) {
            final report = await call(
              'GET',
              '$attendance/reports?employee=$employeeId&from=$date&to=$nextDay',
              token: token,
            );
            expect(report.status, 200);
            final days = report.body['report']['days'] as List;
            final shift = days.first;
            expect(shift['event_count'], punches);
            expect(shift['worked_minutes_raw'], worked);
            expect(shift['paid_break_minutes'], paidBreak);
            expect(shift['first_in_local'], '22:00');
            expect(shift['last_out_local'], '06:00');
            expect(shift['overtime_reviewable_minutes'], 0);
            expect(shift['missing_punches'], 0);
            expect(shift['duplicate_count'], 0);
            expect(days.last['event_count'], 0);
          }
          final archived = await call(
            'DELETE',
            '$companyPath/employees/$employeeId',
            token: token,
            headers: {'x-operation-id': operation(9), 'if-match': '2'},
          );
          expect(archived.status, 204);
        },
      );
      test('attendance originals are immutable, encrypted, scoped, and idempotent', () async {
        final login = await call(
          'POST',
          '/v1/session',
          body: {'username': user, 'password': secret},
        );
        final token = login.body['token'] as String;
        final attendanceBranch = await call(
          'POST',
          '/v1/companies/$firstId/branches',
          token: token,
          body: {
            'code': attendanceBranchCode,
            'name_ar': 'فرع حضور اصطناعي',
            'name_en': 'Synthetic attendance branch',
            'name_fr': 'Succursale de présence synthétique',
          },
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000080'},
        );
        expect(attendanceBranch.status, 201);
        final attendanceBranchId =
            attendanceBranch.body['branch']['id'] as String;
        const employeeOperation = '46200000-0000-4000-a000-000000000001';
        final createdEmployee = await call(
          'POST',
          '/v1/companies/$firstId/employees',
          token: token,
          body: {
            'employee_no': 'A${suffix.toUpperCase()}',
            'hire_date': '2020-01-01',
            'branch_id': attendanceBranchId,
            'organization_unit_id': null,
            'personal': {'name_ar': 'موظف حضور اصطناعي'},
          },
          headers: {'x-operation-id': employeeOperation},
        );
        expect(createdEmployee.status, 201);
        final employeeId = createdEmployee.body['employee']['id'] as String;
        employeeIds.add(employeeId);
        final secondEmployee = await call(
          'POST',
          '/v1/companies/$firstId/employees',
          token: token,
          body: {
            'employee_no': 'B${suffix.toUpperCase()}',
            'hire_date': '2020-01-01',
            'branch_id': attendanceBranchId,
            'organization_unit_id': null,
            'personal': {'name_ar': 'موظف حضور اصطناعي ثان'},
          },
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000081'},
        );
        expect(secondEmployee.status, 201);
        final secondEmployeeId =
            secondEmployee.body['employee']['id'] as String;
        employeeIds.add(secondEmployeeId);
        final path = '/v1/companies/$firstId/attendance';
        final emptyNightWindows = await call(
          'GET',
          '$path/night-window',
          token: token,
        );
        expect(emptyNightWindows.status, 200);
        expect(emptyNightWindows.body['night_windows'], isEmpty);
        final invalidNightWindow = await call(
          'POST',
          '$path/night-window',
          token: token,
          body: {
            'effective_from': '2026-07-01',
            'start_time': '22:00',
            'end_time': '22:00',
          },
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000090'},
        );
        expect(invalidNightWindow.status, 400);
        final configuredNightWindow = await call(
          'POST',
          '$path/night-window',
          token: token,
          body: {
            'effective_from': '2026-07-01',
            'start_time': '22:00',
            'end_time': '06:00',
          },
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000091'},
        );
        expect(
          configuredNightWindow.status,
          201,
          reason: configuredNightWindow.body.toString(),
        );
        expect(
          configuredNightWindow.body['night_window']['timezone'],
          'Asia/Beirut',
        );
        final listedNightWindows = await call(
          'GET',
          '$path/night-window',
          token: token,
        );
        expect(listedNightWindows.body['night_windows'], hasLength(1));
        expect(
          listedNightWindows.body['night_windows'].single['start_time'],
          '22:00',
        );
        final nextNightWindow = await call(
          'POST',
          '$path/night-window',
          token: token,
          body: {
            'effective_from': '2026-07-09',
            'start_time': '23:00',
            'end_time': '05:00',
          },
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000095'},
        );
        expect(nextNightWindow.status, 201);
        final nightWindowHistory = await call(
          'GET',
          '$path/night-window',
          token: token,
        );
        expect(nightWindowHistory.body['night_windows'], hasLength(2));
        expect(
          nightWindowHistory.body['night_windows'].first['effective_from'],
          '2026-07-09',
        );
        final nightWindowPrivileges = await runtime.execute('''
            SELECT has_table_privilege(current_user,'hr.attendance_night_window','UPDATE'),
              has_table_privilege(current_user,'hr.attendance_night_window','DELETE')
          ''');
        expect(nightWindowPrivileges.single.toList(), [false, false]);
        const deviceOperation = '46200000-0000-4000-a000-000000000061';
        final device = await call(
          'POST',
          '$path/devices',
          token: token,
          body: {
            'name': 'Synthetic front desk clock',
            'manufacturer': 'zkteco',
            'model': 'Synthetic model',
            'serial_number': 'SYNTH-DEVICE-01',
            'host': '192.168.20.40',
            'port': 4370,
            'branch_id': null,
          },
          headers: {'x-operation-id': deviceOperation},
        );
        expect(device.status, 201);
        expect(device.body['device']['connection_status'], 'not_tested');
        expect(device.body['device']['automatic_sync'], false);
        expect(device.body['device']['last_sync_at'], isNull);
        final deviceId = device.body['device']['id'] as String;
        final tcpProbeServer = await ServerSocket.bind(
          InternetAddress.loopbackIPv4,
          0,
        );
        final acceptedProbe = tcpProbeServer.first;
        final communicationSettings = await call(
          'POST',
          '$path/devices/$deviceId/communication',
          token: token,
          body: {
            'host': '127.0.0.1',
            'port': tcpProbeServer.port,
            'timeout_seconds': 2,
          },
          headers: {'x-operation-id': '46700000-0000-4000-a000-000000000001'},
        );
        expect(communicationSettings.status, 201);
        expect(
          communicationSettings.body['settings']['connection_status'],
          'not_tested',
        );
        final blockedPublicSettings = await call(
          'POST',
          '$path/devices/$deviceId/communication',
          token: token,
          body: {'host': '8.8.8.8', 'port': 4370, 'timeout_seconds': 2},
          headers: {'x-operation-id': '46700000-0000-4000-a000-000000000002'},
        );
        expect(blockedPublicSettings.status, 400);
        final connectionTest = await call(
          'POST',
          '$path/devices/$deviceId/test-connection',
          token: token,
          headers: {'x-operation-id': '46700000-0000-4000-a000-000000000003'},
        );
        expect(connectionTest.status, 201);
        expect(connectionTest.body['result']['outcome'], 'success');
        expect(
          connectionTest.body['result']['message_code'],
          'tcp_port_reachable_protocol_unverified',
        );
        final acceptedSocket = await acceptedProbe.timeout(
          const Duration(seconds: 2),
        );
        acceptedSocket.destroy();
        await tcpProbeServer.close();
        final connectionReplay = await call(
          'POST',
          '$path/devices/$deviceId/test-connection',
          token: token,
          headers: {'x-operation-id': '46700000-0000-4000-a000-000000000003'},
        );
        expect(connectionReplay.body, connectionTest.body);
        final testedDevices = await call('GET', '$path/devices', token: token);
        final testedDevice = (testedDevices.body['devices'] as List).single;
        expect(testedDevice['connection_status'], 'tcp_reachable');
        expect(testedDevice['connection_timeout_ms'], 2000);
        expect(testedDevice['automatic_sync'], false);
        expect(testedDevice['last_sync_at'], isNull);
        final refusedConnectionTest = await call(
          'POST',
          '$path/devices/$deviceId/test-connection',
          token: token,
          headers: {'x-operation-id': '46700000-0000-4000-a000-000000000004'},
        );
        expect(refusedConnectionTest.status, 201);
        expect(refusedConnectionTest.body['result']['outcome'], 'failed');
        expect(
          refusedConnectionTest.body['result']['error_code'],
          'tcp_connect_failed',
        );
        expect(
          refusedConnectionTest.body['result']['message_code'],
          'tcp_connection_failed',
        );
        final unreachableDevices = await call(
          'GET',
          '$path/devices',
          token: token,
        );
        expect(
          unreachableDevices.body['devices'].single['connection_status'],
          'tcp_unreachable',
        );
        final deviceReplay = await call(
          'POST',
          '$path/devices',
          token: token,
          body: {
            'name': 'Synthetic front desk clock',
            'manufacturer': 'zkteco',
            'model': 'Synthetic model',
            'serial_number': 'SYNTH-DEVICE-01',
            'host': '192.168.20.40',
            'port': 4370,
            'branch_id': null,
          },
          headers: {'x-operation-id': deviceOperation},
        );
        expect(deviceReplay.body, device.body);
        final invalidDevice = await call(
          'POST',
          '$path/devices',
          token: token,
          body: {
            'name': 'Invalid synthetic device',
            'manufacturer': 'zkteco',
            'host': 'not-an-ip-address',
            'port': 4370,
          },
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000062'},
        );
        expect(invalidDevice.status, 400);
        final devices = await call('GET', '$path/devices', token: token);
        expect(devices.status, 200);
        expect(devices.body['devices'], hasLength(1));
        expect(
          devices.body['devices'].single['connection_status'],
          'tcp_unreachable',
        );
        final mappingBody = {
          'external_user_code': 'SYNTH-CLOCK-USER-01',
          'employee_id': employeeId,
        };
        final mapping = await call(
          'POST',
          '$path/devices/$deviceId/mappings',
          token: token,
          body: mappingBody,
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000063'},
        );
        expect(mapping.status, 201);
        final listedMappings = await call(
          'GET',
          '$path/devices/$deviceId/mappings',
          token: token,
        );
        expect(listedMappings.status, 200);
        expect(listedMappings.body['mappings'], hasLength(1));
        expect(
          listedMappings.body['mappings'].single['external_user_code'],
          'SYNTH-CLOCK-USER-01',
        );
        expect(
          listedMappings.body['mappings'].single['employee_no'],
          'A${suffix.toUpperCase()}',
        );
        final mappingCiphertext = await owner.execute(
          Sql.named('''
              SELECT external_user_ciphertext FROM hr.attendance_device_employee_mapping
              WHERE company_id=CAST(@company AS uuid) AND device_id=CAST(@device AS uuid)
            '''),
          parameters: {'company': firstId, 'device': deviceId},
        );
        expect(
          base64Encode(mappingCiphertext.single[0] as List<int>),
          isNot(contains('SYNTH-CLOCK-USER-01')),
        );
        final other = (await owner.execute(
          "SELECT id::text FROM hr.company WHERE code='SYNTH_B'",
        )).single.first;
        const manualOp = '46200000-0000-4000-a000-000000000002';
        final manualBody = {
          'employee_id': employeeId,
          'occurred_at': '2026-11-29T08:55:00+03:00',
          'direction': 'in',
          'reason': 'Synthetic manual attendance correction input',
        };
        final manual = await call(
          'POST',
          '$path/punches',
          token: token,
          body: manualBody,
          headers: {'x-operation-id': manualOp},
        );
        expect(manual.status, 201);
        expect(
          (await call(
            'POST',
            '$path/punches',
            token: token,
            body: manualBody,
            headers: {'x-operation-id': manualOp},
          )).body,
          manual.body,
        );

        const importOp = '46200000-0000-4000-a000-000000000003';
        final importBody = {
          'source': 'csv',
          'records': [
            {
              'employee_id': employeeId,
              'employee_code': 'A${suffix.toUpperCase()}',
              'occurred_at': '2026-11-29T08:55:00+03:00',
              'direction': 'in',
              'source_key': '',
            },
            {
              'employee_code': 'UNKNOWN-${suffix.toUpperCase()}',
              'occurred_at': '2026-11-29T09:01:00+03:00',
              'direction': 'unknown',
              'source_key': 'synthetic-row-$suffix',
            },
          ],
        };
        final imported = await call(
          'POST',
          '$path/import',
          token: token,
          body: importBody,
          headers: {'x-operation-id': importOp},
        );
        expect(imported.status, 201);
        expect(imported.body['result'], {
          'imported': 2,
          'duplicates': 1,
          'unmapped': 1,
        });
        final importReplay = await call(
          'POST',
          '$path/import',
          token: token,
          body: importBody,
          headers: {'x-operation-id': importOp},
        );
        expect(importReplay.body, imported.body);

        final listed = await call(
          'GET',
          '$path/punches?from=2026-11-29&to=2026-11-29',
          token: token,
        );
        expect(listed.status, 200);
        final events = listed.body['events'] as List;
        expect(events, hasLength(3));
        expect(events.where((e) => e['duplicate'] == true), hasLength(1));
        expect(events.where((e) => e['employee_id'] == null), hasLength(1));
        expect(events.last['employee_code'], 'UNKNOWN-${suffix.toUpperCase()}');
        final unknownPunch = events.singleWhere(
          (event) => event['employee_id'] == null,
        );
        final unmappedQueue = await call('GET', '$path/unmapped', token: token);
        expect(unmappedQueue.status, 200);
        expect(unmappedQueue.body['events'], hasLength(1));
        expect(
          unmappedQueue.body['events'].single['employee_code'],
          'UNKNOWN-${suffix.toUpperCase()}',
        );
        expect(unmappedQueue.body['events'].single['can_assign'], true);
        final assignment = await call(
          'POST',
          '$path/unmapped/${unknownPunch['id']}/assign',
          token: token,
          body: {
            'employee_id': employeeId,
            'reason': 'Synthetic employee code identification',
          },
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000019'},
        );
        expect(assignment.status, 201);
        expect(
          assignment.body['assignment']['employee_no'],
          'A${suffix.toUpperCase()}',
        );
        expect(
          (await call('GET', '$path/unmapped', token: token)).body['events'],
          isEmpty,
        );
        final assignedEvents = await call(
          'GET',
          '$path/punches?from=2026-11-29&to=2026-11-29',
          token: token,
        );
        final assignedEvent = (assignedEvents.body['events'] as List)
            .singleWhere((event) => event['id'] == unknownPunch['id']);
        expect(assignedEvent['employee_id'], employeeId);
        expect(assignedEvent['employee_no'], 'A${suffix.toUpperCase()}');
        expect(assignedEvent['assigned'], true);
        final originalEmployee = await owner.execute(
          Sql.named('''
              SELECT employee_id::text FROM hr.attendance_punch
              WHERE company_id=CAST(@company AS uuid) AND id=CAST(@punch AS uuid)
            '''),
          parameters: {'company': firstId, 'punch': unknownPunch['id']},
        );
        expect(originalEmployee.single[0], isNull);
        final assignmentCiphertext = await owner.execute(
          Sql.named('''
              SELECT reason_ciphertext FROM hr.attendance_punch_assignment
              WHERE company_id=CAST(@company AS uuid) AND punch_id=CAST(@punch AS uuid)
            '''),
          parameters: {'company': firstId, 'punch': unknownPunch['id']},
        );
        expect(
          base64Encode(assignmentCiphertext.single[0] as List<int>),
          isNot(contains('Synthetic employee code identification')),
        );
        expect(
          (await call(
            'GET',
            '/v1/companies/$other/attendance/punches?from=2026-11-29&to=2026-11-29',
            token: token,
          )).status,
          403,
        );

        final ciphertext = await owner.execute(
          Sql.named('''
            SELECT payload_ciphertext FROM hr.attendance_punch
            WHERE company_id=CAST(@company AS uuid) AND id=CAST(@id AS uuid)
          '''),
          parameters: {'company': firstId, 'id': events.last['id']},
        );
        expect(
          base64Encode(ciphertext.single[0] as List<int>),
          isNot(contains('UNKNOWN-${suffix.toUpperCase()}')),
        );
        final privileges = await runtime.execute('''
          SELECT has_table_privilege(current_user,'hr.attendance_punch','UPDATE'),
            has_table_privilege(current_user,'hr.attendance_punch','DELETE'),
            has_table_privilege(current_user,'hr.attendance_punch_assignment','UPDATE'),
            has_table_privilege(current_user,'hr.attendance_punch_assignment','DELETE')
        ''');
        expect(privileges.single.toList(), [false, false, false, false]);
        final audit = await owner.execute(
          Sql.named('''
            SELECT details::text FROM hr.audit_event
            WHERE user_id=CAST(@actor AS uuid) AND action LIKE 'attendance.%'
          '''),
          parameters: {'actor': id},
        );
        for (final row in audit) {
          expect(
            row[0],
            isNot(contains('Synthetic manual attendance correction input')),
          );
          expect(row[0], isNot(contains('UNKNOWN-${suffix.toUpperCase()}')));
        }

        await owner.execute(
          Sql.named('''
              INSERT INTO hr.role_permission(company_id,role_code,permission)
              VALUES(CAST(@company AS uuid),'test_approver','employee.manage')
              ON CONFLICT DO NOTHING
            '''),
          parameters: {'company': firstId},
        );
        const correctionOperation = '46200000-0000-4000-a000-000000000004';
        final correction = await call(
          'POST',
          '$path/corrections',
          token: token,
          body: {
            'punch_id': manual.body['event']['id'],
            'proposed_at': '2026-11-29T08:57:00+03:00',
            'proposed_direction': 'in',
            'reason': 'Synthetic reason for an attendance correction',
          },
          headers: {'x-operation-id': correctionOperation},
        );
        expect(correction.status, 201);
        final correctionId = correction.body['correction']['id'] as String;
        final selfApproval = await call(
          'POST',
          '$path/corrections/$correctionId/decision',
          token: token,
          body: {'decision': 'approved', 'reason': 'Synthetic self review'},
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000005'},
        );
        expect(selfApproval.status, 403);
        final pendingCorrections = await call(
          'GET',
          '$path/corrections',
          token: token,
        );
        expect(pendingCorrections.status, 200);
        expect(
          pendingCorrections.body['corrections'].single['status'],
          'pending',
        );
        expect(
          pendingCorrections.body['corrections'].single['can_decide'],
          false,
        );
        final approverToken = await loginApprover();
        final approval = await call(
          'POST',
          '$path/corrections/$correctionId/decision',
          token: approverToken,
          body: {
            'decision': 'approved',
            'reason': 'Synthetic second-user approval',
          },
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000006'},
        );
        expect(approval.status, 200);
        final correctedList = await call(
          'GET',
          '$path/punches?from=2026-11-29&to=2026-11-29',
          token: token,
        );
        final correctedEvent = (correctedList.body['events'] as List)
            .singleWhere((e) => e['id'] == manual.body['event']['id']);
        expect(correctedEvent['corrected'], true);
        expect(correctedEvent['original_direction'], 'in');
        expect(correctedEvent['occurred_at'], '2026-11-29T05:57:00.000Z');

        final invalidBreakPolicy = await call(
          'POST',
          '/v1/companies/$firstId/employees/$employeeId/work-schedules',
          token: token,
          body: {
            'name': 'Invalid synthetic schedule',
            'type': 'fixed',
            'weekdays': [1, 2, 3, 4, 5],
            'start_time': '09:00',
            'end_time': '18:00',
            'ends_next_day': false,
            'break_policy': 'unknown',
            'reason': 'Synthetic invalid policy test',
            'effective_from': '2026-07-01',
          },
          headers: {
            'x-operation-id': '46200000-0000-4000-a000-000000000060',
            'if-match': '1',
          },
        );
        expect(invalidBreakPolicy.status, 400);
        final invalidGracePolicy = await call(
          'POST',
          '/v1/companies/$firstId/employees/$employeeId/work-schedules',
          token: token,
          body: {
            'name': 'Invalid synthetic grace schedule',
            'type': 'fixed',
            'weekdays': [1, 2, 3, 4, 5],
            'start_time': '09:00',
            'end_time': '18:00',
            'ends_next_day': false,
            'grace_minutes': 181,
            'reason': 'Synthetic invalid grace test',
            'effective_from': '2026-07-01',
          },
          headers: {
            'x-operation-id': '46200000-0000-4000-a000-000000000064',
            'if-match': '1',
          },
        );
        expect(invalidGracePolicy.status, 400);
        final invalidRequiredWorkTarget = await call(
          'POST',
          '/v1/companies/$firstId/employees/$employeeId/work-schedules',
          token: token,
          body: {
            'name': 'Invalid required work target',
            'type': 'fixed',
            'weekdays': [1, 2, 3, 4, 5],
            'start_time': '09:00',
            'end_time': '18:00',
            'ends_next_day': false,
            'required_work_minutes': 1441,
            'effective_from': '2026-07-01',
          },
          headers: {
            'x-operation-id': '46200000-0000-4000-a000-000000000197',
            'if-match': '1',
          },
        );
        expect(invalidRequiredWorkTarget.status, 400);
        final invalidShiftEdgeGrace = await call(
          'POST',
          '/v1/companies/$firstId/employees/$employeeId/work-schedules',
          token: token,
          body: {
            'name': 'Invalid before shift grace',
            'type': 'fixed',
            'weekdays': [1, 2, 3, 4, 5],
            'start_time': '09:00',
            'end_time': '18:00',
            'ends_next_day': false,
            'before_shift_grace_minutes': 181,
            'effective_from': '2026-07-01',
          },
          headers: {
            'x-operation-id': '46200000-0000-4000-a000-000000000198',
            'if-match': '1',
          },
        );
        expect(invalidShiftEdgeGrace.status, 400);
        final reportSchedule = await call(
          'POST',
          '/v1/companies/$firstId/employees/$employeeId/work-schedules',
          token: token,
          body: {
            'name': 'Synthetic report schedule',
            'type': 'fixed',
            'weekdays': [1, 2, 3, 4],
            'start_time': '09:00',
            'end_time': '18:00',
            'ends_next_day': false,
            'break_policy': 'paid',
            'grace_minutes': 2,
            'before_shift_grace_minutes': 5,
            'after_shift_grace_minutes': 15,
            'reason': 'Synthetic schedule for attendance report coverage',
            'effective_from': '2026-07-01',
          },
          headers: {
            'x-operation-id': '46200000-0000-4000-a000-000000000014',
            'if-match': '1',
          },
        );
        expect(reportSchedule.status, 201);
        final companyHoliday = await call(
          'POST',
          '$path/holidays',
          token: token,
          body: {
            'holiday_on': '2026-07-05',
            'name_ar': 'عطلة اختبارية',
            'name_en': 'Synthetic company holiday',
            'name_fr': 'Jour férié synthétique',
            'work_required': false,
          },
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000065'},
        );
        expect(companyHoliday.status, 201);
        final holidayId = companyHoliday.body['holiday']['id'] as String;
        final requiredWorkHoliday = await call(
          'POST',
          '$path/holidays',
          token: token,
          body: {
            'holiday_on': '2026-07-04',
            'name_ar': 'عطلة عمل اختبارية',
            'name_en': 'Synthetic work-required holiday',
            'name_fr': 'Jour férié travaillé synthétique',
            'work_required': true,
          },
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000073'},
        );
        expect(requiredWorkHoliday.status, 201);
        final requiredWorkHolidayId =
            requiredWorkHoliday.body['holiday']['id'] as String;
        final missingHolidaySource = await call(
          'POST',
          '$path/holidays',
          token: token,
          body: {
            'holiday_on': '2026-07-10',
            'name_en': 'Synthetic public reference without source',
            'work_required': true,
            'holiday_scope': 'public_reference',
          },
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000100'},
        );
        expect(missingHolidaySource.status, 400);
        final listedHolidays = await call(
          'GET',
          '$path/holidays',
          token: token,
        );
        expect(listedHolidays.status, 200);
        expect(listedHolidays.body['holidays'], hasLength(2));
        final importedCalendar = await call(
          'POST',
          '$path/holidays/calendar-import',
          token: token,
          body: {
            'calendar_year': 2026,
            'entries': [
              {
                'holiday_on': '2026-07-05',
                'name_en': 'Synthetic public reference on company holiday',
                'source_reference':
                    'Synthetic test source; not a legal date claim',
                'public_source_scope': 'other_official_source',
                'public_date_status': 'confirmed',
              },
            ],
          },
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000320'},
        );
        expect(importedCalendar.status, 201);
        expect(importedCalendar.body['result']['imported_count'], 1);
        final repeatedCalendar = await call(
          'POST',
          '$path/holidays/calendar-import',
          token: token,
          body: {
            'calendar_year': 2026,
            'entries': [
              {
                'holiday_on': '2026-07-05',
                'name_en': 'Synthetic public reference on company holiday',
                'source_reference':
                    'Synthetic test source; not a legal date claim',
                'public_source_scope': 'other_official_source',
                'public_date_status': 'confirmed',
              },
            ],
          },
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000321'},
        );
        expect(repeatedCalendar.status, 201);
        expect(repeatedCalendar.body['result']['imported_count'], 0);
        expect(repeatedCalendar.body['result']['skipped_dates'], [
          '2026-07-05',
        ]);
        final parallelHolidays = await call(
          'GET',
          '$path/holidays',
          token: token,
        );
        final sameDateHolidays = (parallelHolidays.body['holidays'] as List)
            .where((item) => item['holiday_on'] == '2026-07-05')
            .toList();
        expect(sameDateHolidays, hasLength(2));
        expect(sameDateHolidays.map((item) => item['holiday_scope']).toSet(), {
          'company',
          'public_reference',
        });
        expect(
          sameDateHolidays.singleWhere(
            (item) => item['holiday_scope'] == 'public_reference',
          )['applicability_status'],
          'review_required',
        );
        final importedPublicHoliday = sameDateHolidays.singleWhere(
          (item) => item['holiday_scope'] == 'public_reference',
        );
        final initialAnnualPayPolicy = await call(
          'POST',
          '/v1/companies/$firstId/leaves/pay-policies',
          token: token,
          body: {
            'leave_type': 'annual',
            'paid_basis_points': 10000,
            'unit_basis': 'scheduled_work_day',
            'units_per_payroll_period': 22,
            'effective_from': '2026-01-01',
          },
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000087'},
        );
        expect(initialAnnualPayPolicy.status, 201);
        final futureAnnualPayPolicy = await call(
          'POST',
          '/v1/companies/$firstId/leaves/pay-policies',
          token: token,
          body: {
            'leave_type': 'annual',
            'paid_basis_points': 0,
            'unit_basis': 'calendar_day',
            'units_per_payroll_period': 30,
            'effective_from': '2026-08-01',
          },
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000088'},
        );
        expect(futureAnnualPayPolicy.status, 201);
        final effectiveJulyPayPolicy = await call(
          'GET',
          '/v1/companies/$firstId/leaves/pay-policies?on=2026-07-31',
          token: token,
        );
        expect(effectiveJulyPayPolicy.status, 200);
        expect(
          (effectiveJulyPayPolicy.body['policies'] as List)
              .single['paid_basis_points'],
          10000,
        );
        final effectiveAugustPayPolicy = await call(
          'GET',
          '/v1/companies/$firstId/leaves/pay-policies?on=2026-08-01',
          token: token,
        );
        expect(
          (effectiveAugustPayPolicy.body['policies'] as List)
              .single['paid_basis_points'],
          0,
        );
        final payrollPeriod = await call(
          'POST',
          '/v1/companies/$firstId/payroll/periods',
          token: token,
          body: {
            'name': 'Synthetic August 2026 payroll',
            'frequency': 'monthly',
            'starts_on': '2026-08-01',
            'ends_on': '2026-08-31',
          },
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000108'},
        );
        expect(payrollPeriod.status, 201);
        final payrollPeriodId = payrollPeriod.body['period']['id'] as String;
        final payroll28To27Period = await call(
          'POST',
          '/v1/companies/$firstId/payroll/periods',
          token: token,
          body: {
            'name': 'Synthetic 28-to-27 payroll cycle',
            'frequency': '28_to_27',
            'starts_on': '2026-08-28',
            'ends_on': '2026-09-27',
          },
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000138'},
        );
        expect(payroll28To27Period.status, 201);
        expect(payroll28To27Period.body['period']['frequency'], '28_to_27');
        final semimonthlyPayrollPeriod = await call(
          'POST',
          '/v1/companies/$firstId/payroll/periods',
          token: token,
          body: {
            'name': 'Synthetic first semimonthly period',
            'frequency': 'semimonthly',
            'starts_on': '2026-08-01',
            'ends_on': '2026-08-15',
          },
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000139'},
        );
        expect(semimonthlyPayrollPeriod.status, 201);
        final draftRun = await call(
          'POST',
          '/v1/companies/$firstId/payroll/periods/$payrollPeriodId/runs',
          token: token,
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000109'},
        );
        expect(draftRun.status, 201);
        expect(draftRun.body['run']['status'], 'draft');
        expect(draftRun.body['run']['run_number'], 1);
        final replayedDraftRun = await call(
          'POST',
          '/v1/companies/$firstId/payroll/periods/$payrollPeriodId/runs',
          token: token,
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000109'},
        );
        expect(replayedDraftRun.status, 201);
        expect(replayedDraftRun.body, draftRun.body);
        final secondDraftRun = await call(
          'POST',
          '/v1/companies/$firstId/payroll/periods/$payrollPeriodId/runs',
          token: token,
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000110'},
        );
        expect(secondDraftRun.body['run']['run_number'], 2);
        final payrollEmployeeId = '46200000-0000-4000-a000-000000000202';
        await owner.execute(
          Sql.named('''
            INSERT INTO hr.employee(company_id,id,employee_no,hire_date,status)
            VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),@number,
              '2026-01-01','active')
          '''),
          parameters: {
            'company': firstId,
            'employee': payrollEmployeeId,
            'number': 'PAY${suffix.toUpperCase()}',
          },
        );
        employeeIds.add(payrollEmployeeId);
        final payrollContractId = '46200000-0000-4000-a000-000000000201';
        final payrollContractCiphertext = await cipher.encrypt(
          {
            'position_title': 'Synthetic payroll employee',
            'salary_amount': '2500.00',
            'salary_currency': 'USD',
            'pay_frequency': 'monthly',
            'allowances': [
              {'name': 'Transport', 'amount': '75.00'},
            ],
          },
          company: firstId!,
          employee: payrollEmployeeId,
        );
        await owner.execute(
          Sql.named('''
            INSERT INTO hr.employee_contract(id,company_id,employee_id,
              contract_type,starts_on,ends_on,status,payload_ciphertext,created_by)
            VALUES(CAST(@contract AS uuid),CAST(@company AS uuid),
              CAST(@employee AS uuid),'fixed_term','2026-01-01','2026-12-31',
              'signed',@payload,CAST(@actor AS uuid))
          '''),
          parameters: {
            'contract': payrollContractId,
            'company': firstId,
            'employee': payrollEmployeeId,
            'payload': payrollContractCiphertext,
            'actor': id,
          },
        );
        final payrollLeavePolicy = await call(
          'POST',
          '/v1/companies/$firstId/leaves/pay-policies',
          token: token,
          body: {
            'leave_type': 'unpaid',
            'paid_basis_points': 0,
            'unit_basis': 'calendar_day',
            'units_per_payroll_period': 30,
            'effective_from': '2026-01-01',
          },
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000113'},
        );
        expect(payrollLeavePolicy.status, 201);
        final payrollLeaveId = '46200000-0000-4000-a000-000000000203';
        final payrollLeavePayload = await cipher.encrypt(
          {'note': 'Synthetic approved unpaid leave'},
          company: firstId!,
          employee: payrollEmployeeId,
        );
        await owner.execute(
          Sql.named('''
            INSERT INTO hr.employee_leave(id,company_id,employee_id,leave_type,
              starts_on,ends_on,status,payload_ciphertext,created_by)
            VALUES(CAST(@leave AS uuid),CAST(@company AS uuid),
              CAST(@employee AS uuid),'unpaid','2026-08-17','2026-08-17',
              'approved',@payload,CAST(@actor AS uuid))
          '''),
          parameters: {
            'leave': payrollLeaveId,
            'company': firstId,
            'employee': payrollEmployeeId,
            'payload': payrollLeavePayload,
            'actor': id,
          },
        );
        final payrollAdvanceId = '46200000-0000-4000-a000-000000000206';
        final payrollAdvancePayload = await cipher.encrypt(
          {
            'principal_minor': '10000',
            'balance_minor': '10000',
            'installments': [
              {
                'due_on': '2026-08-21',
                'amount_minor': '10000',
                'remaining_minor': '10000',
              },
            ],
            'payments': <Map<String, Object?>>[],
            'purpose': 'Synthetic salary advance',
          },
          company: firstId!,
          employee: payrollEmployeeId,
        );
        await owner.execute(
          Sql.named('''
            INSERT INTO hr.employee_loan(id,company_id,employee_id,loan_type,
              currency,status,payload_ciphertext,created_by)
            VALUES(CAST(@loan AS uuid),CAST(@company AS uuid),
              CAST(@employee AS uuid),'advance','USD','approved',@payload,
              CAST(@actor AS uuid))
          '''),
          parameters: {
            'loan': payrollAdvanceId,
            'company': firstId,
            'employee': payrollEmployeeId,
            'payload': payrollAdvancePayload,
            'actor': id,
          },
        );
        final payrollLoanId = '46200000-0000-4000-a000-000000000207';
        final payrollLoanPayload = await cipher.encrypt(
          {
            'principal_minor': '15000',
            'balance_minor': '7500',
            'installments': [
              {
                'due_on': '2026-08-22',
                'amount_minor': '15000',
                'remaining_minor': '7500',
              },
            ],
            'payments': [
              {
                'amount_minor': '7500',
                'paid_on': '2026-08-15',
                'method': 'cash',
                'reference': 'synthetic prior payment',
              },
            ],
            'purpose': 'Synthetic employee loan',
          },
          company: firstId!,
          employee: payrollEmployeeId,
        );
        await owner.execute(
          Sql.named('''
            INSERT INTO hr.employee_loan(id,company_id,employee_id,loan_type,
              currency,status,payload_ciphertext,created_by)
            VALUES(CAST(@loan AS uuid),CAST(@company AS uuid),
              CAST(@employee AS uuid),'loan','USD','approved',@payload,
              CAST(@actor AS uuid))
          '''),
          parameters: {
            'loan': payrollLoanId,
            'company': firstId,
            'employee': payrollEmployeeId,
            'payload': payrollLoanPayload,
            'actor': id,
          },
        );
        final payrollSickPolicy = await call(
          'POST',
          '/v1/companies/$firstId/leaves/pay-policies',
          token: token,
          body: {
            'leave_type': 'sick',
            'paid_basis_points': 5000,
            'unit_basis': 'scheduled_work_day',
            'units_per_payroll_period': 22,
            'effective_from': '2026-01-01',
          },
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000114'},
        );
        expect(payrollSickPolicy.status, 201);
        final payrollSchedulePayload = await cipher.encrypt(
          {
            'name': 'Synthetic weekday shift',
            'type': 'fixed',
            'weekdays': [1, 2, 3, 4, 5],
            'start_time': '09:00',
            'end_time': '17:00',
            'ends_next_day': false,
            'break_policy': 'unpaid',
            'grace_minutes': 0,
            'reason': 'Synthetic payroll fixture',
          },
          company: firstId!,
          employee: payrollEmployeeId,
        );
        await owner.execute(
          Sql.named('''
            INSERT INTO hr.employee_work_schedule_change(company_id,employee_id,
              id,effective_from,payload_ciphertext,created_by)
            VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),
              '46200000-0000-4000-a000-000000000204','2026-01-01',@payload,
              CAST(@actor AS uuid))
          '''),
          parameters: {
            'company': firstId,
            'employee': payrollEmployeeId,
            'payload': payrollSchedulePayload,
            'actor': id,
          },
        );
        final payrollSickLeaveId = '46200000-0000-4000-a000-000000000205';
        final payrollSickLeavePayload = await cipher.encrypt(
          {'note': 'Synthetic scheduled workday leave'},
          company: firstId!,
          employee: payrollEmployeeId,
        );
        await owner.execute(
          Sql.named('''
            INSERT INTO hr.employee_leave(id,company_id,employee_id,leave_type,
              starts_on,ends_on,status,payload_ciphertext,created_by)
            VALUES(CAST(@leave AS uuid),CAST(@company AS uuid),
              CAST(@employee AS uuid),'sick','2026-08-18','2026-08-18',
              'approved',@payload,CAST(@actor AS uuid))
          '''),
          parameters: {
            'leave': payrollSickLeaveId,
            'company': firstId,
            'employee': payrollEmployeeId,
            'payload': payrollSickLeavePayload,
            'actor': id,
          },
        );
        final suspendedEmployeeRows = await owner.execute(
          Sql.named('''
            SELECT id::text FROM hr.employee
            WHERE company_id=CAST(@company AS uuid) AND status='active'
              AND archived_at IS NULL AND id<>CAST(@employee AS uuid)
          '''),
          parameters: {'company': firstId, 'employee': payrollEmployeeId},
        );
        final suspendedEmployeeIds = [
          for (final row in suspendedEmployeeRows) row[0] as String,
        ];
        for (final employee in suspendedEmployeeIds) {
          await owner.execute(
            Sql.named('''
              UPDATE hr.employee SET status='suspended'
              WHERE company_id=CAST(@company AS uuid)
                AND id=CAST(@employee AS uuid)
            '''),
            parameters: {'company': firstId, 'employee': employee},
          );
        }
        final payrollApproverToken = await Store(
          runtime,
        ).createSession(approverId!);
        final payrollAttendancePeriod = await call(
          'POST',
          '/v1/companies/$firstId/attendance/periods',
          token: token,
          body: {'starts_on': '2026-08-01', 'ends_on': '2026-08-31'},
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000130'},
        );
        expect(payrollAttendancePeriod.status, 201);
        final payrollAttendancePeriodId =
            payrollAttendancePeriod.body['period']['id'] as String;
        for (final (serial, direction, timestamp) in [
          (310, 'in', '2026-08-03T09:15:00+03:00'),
          (311, 'out', '2026-08-03T16:45:00+03:00'),
        ]) {
          final punch = await call(
            'POST',
            '/v1/companies/$firstId/attendance/punches',
            token: token,
            body: {
              'employee_id': payrollEmployeeId,
              'occurred_at': timestamp,
              'direction': direction,
              'reason': 'Synthetic payroll lateness fixture',
            },
            headers: {
              'x-operation-id':
                  '46200000-0000-4000-a000-${serial.toString().padLeft(12, '0')}',
            },
          );
          expect(punch.status, 201, reason: '${punch.body}');
        }
        for (final (serial, event, session) in [
          (131, 'submitted', token),
          (132, 'approved', payrollApproverToken),
          (133, 'closed', token),
        ]) {
          final result = await call(
            'POST',
            '/v1/companies/$firstId/attendance/periods/$payrollAttendancePeriodId/events',
            token: session,
            body: {
              'event': event,
              'reason': 'Synthetic payroll attendance close',
            },
            headers: {
              'x-operation-id':
                  '46200000-0000-4000-a000-${serial.toString().padLeft(12, '0')}',
            },
          );
          expect(result.status, 200, reason: '${result.body}');
        }
        final importedAttendance = await call(
          'POST',
          '/v1/companies/$firstId/payroll/periods/$payrollPeriodId/runs/${draftRun.body['run']['id']}/attendance',
          token: token,
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000134'},
        );
        expect(
          importedAttendance.status,
          200,
          reason: '${importedAttendance.body}',
        );
        expect(
          importedAttendance.body['import']['status'],
          'attendance_import',
        );
        expect(importedAttendance.body['import']['employee_count'], 1);
        final commissionSnapshot = await call(
          'GET',
          '/v1/companies/$firstId/payroll/periods/$payrollPeriodId/runs/${draftRun.body['run']['id']}',
          token: token,
        );
        final commissionEmployee =
            (commissionSnapshot.body['details']['attendance'] as List).single;
        final commissionImport = await call(
          'POST',
          '/v1/companies/$firstId/payroll/periods/$payrollPeriodId/runs/${draftRun.body['run']['id']}/commissions',
          token: token,
          body: {
            'commissions': [
              {
                'employee_id': commissionEmployee['employee_id'],
                'currency': 'USD',
                'amount_minor': '2550',
                'external_reference': 'SYNTHETIC-SALES-2026-01',
              },
            ],
          },
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000143'},
        );
        expect(
          commissionImport.status,
          200,
          reason: '${commissionImport.body}',
        );
        expect(commissionImport.body['import']['count'], 1);
        final replayedCommissionImport = await call(
          'POST',
          '/v1/companies/$firstId/payroll/periods/$payrollPeriodId/runs/${draftRun.body['run']['id']}/commissions',
          token: token,
          body: {
            'commissions': [
              {
                'employee_id': commissionEmployee['employee_id'],
                'currency': 'USD',
                'amount_minor': '2550',
                'external_reference': 'SYNTHETIC-SALES-2026-01',
              },
            ],
          },
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000143'},
        );
        expect(replayedCommissionImport.body, commissionImport.body);
        final replayedAttendanceImport = await call(
          'POST',
          '/v1/companies/$firstId/payroll/periods/$payrollPeriodId/runs/${draftRun.body['run']['id']}/attendance',
          token: token,
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000134'},
        );
        expect(replayedAttendanceImport.body, importedAttendance.body);
        final absencePolicy = await call(
          'POST',
          '/v1/companies/$firstId/payroll/absence-deduction-policies',
          token: token,
          body: {'effective_from': '2026-08-01', 'basis': 'calendar_day'},
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000208'},
        );
        expect(absencePolicy.status, 201, reason: '${absencePolicy.body}');
        final latenessPolicy = await call(
          'POST',
          '/v1/companies/$firstId/payroll/lateness-deduction-policies',
          token: token,
          body: {'effective_from': '2026-08-01'},
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000999'},
        );
        expect(latenessPolicy.status, 201, reason: '${latenessPolicy.body}');
        final earlyDeparturePolicy = await call(
          'POST',
          '/v1/companies/$firstId/payroll/early-departure-deduction-policies',
          token: token,
          body: {'effective_from': '2026-08-01'},
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000997'},
        );
        expect(
          earlyDeparturePolicy.status,
          201,
          reason: '${earlyDeparturePolicy.body}',
        );
        final cleanCalculation = await call(
          'POST',
          '/v1/companies/$firstId/payroll/periods/$payrollPeriodId/runs/${draftRun.body['run']['id']}/calculate',
          token: token,
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000115'},
        );
        expect(
          cleanCalculation.status,
          200,
          reason: '${cleanCalculation.body}',
        );
        expect(cleanCalculation.body['calculation']['status'], 'calculation');
        expect(cleanCalculation.body['calculation']['issue_count'], 0);
        final submitPayrollReview = await call(
          'POST',
          '/v1/companies/$firstId/payroll/periods/$payrollPeriodId/runs/${draftRun.body['run']['id']}/transition',
          token: token,
          body: {'status': 'review'},
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000116'},
        );
        expect(submitPayrollReview.status, 200);
        expect(submitPayrollReview.body['transition']['status'], 'review');
        final replayedPayrollReview = await call(
          'POST',
          '/v1/companies/$firstId/payroll/periods/$payrollPeriodId/runs/${draftRun.body['run']['id']}/transition',
          token: token,
          body: {'status': 'review'},
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000116'},
        );
        expect(replayedPayrollReview.body, submitPayrollReview.body);
        final deniedSelfApproval = await call(
          'POST',
          '/v1/companies/$firstId/payroll/periods/$payrollPeriodId/runs/${draftRun.body['run']['id']}/transition',
          token: token,
          body: {'status': 'approval'},
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000117'},
        );
        expect(deniedSelfApproval.status, 409);
        final approvePayroll = await call(
          'POST',
          '/v1/companies/$firstId/payroll/periods/$payrollPeriodId/runs/${draftRun.body['run']['id']}/transition',
          token: payrollApproverToken,
          body: {'status': 'approval'},
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000117'},
        );
        expect(approvePayroll.status, 200, reason: '${approvePayroll.body}');
        expect(approvePayroll.body['transition']['status'], 'approval');
        final lockPayroll = await call(
          'POST',
          '/v1/companies/$firstId/payroll/periods/$payrollPeriodId/runs/${draftRun.body['run']['id']}/transition',
          token: token,
          body: {'status': 'locked'},
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000118'},
        );
        expect(lockPayroll.status, 200, reason: '${lockPayroll.body}');
        final lockedDetails = await call(
          'GET',
          '/v1/companies/$firstId/payroll/periods/$payrollPeriodId/runs/${draftRun.body['run']['id']}',
          token: token,
        );
        expect(lockedDetails.body['details']['run']['status'], 'locked');
        expect(lockedDetails.body['details']['commissions'], hasLength(1));
        expect(
          lockedDetails.body['details']['commissions'].single['amount_minor'],
          '2550',
        );
        expect(
          (lockedDetails.body['details']['lines'] as List)
              .where((line) => line['source_kind'] == 'commission')
              .single['amount_minor'],
          '2550',
        );
        expect(lockedDetails.body['details']['transitions'], hasLength(5));
        expect(
          (lockedDetails.body['details']['transitions'] as List).map(
            (event) => event['to_status'],
          ),
          ['attendance_import', 'calculation', 'review', 'approval', 'locked'],
        );
        final correctionRequest = await call(
          'POST',
          '/v1/companies/$firstId/payroll/periods/$payrollPeriodId/runs/${draftRun.body['run']['id']}/corrections',
          token: token,
          body: {'reason': 'Synthetic approved payroll correction request'},
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000140'},
        );
        expect(
          correctionRequest.status,
          201,
          reason: '${correctionRequest.body}',
        );
        expect(correctionRequest.body['correction']['status'], 'pending');
        final blockedPaymentForCorrection = await call(
          'POST',
          '/v1/companies/$firstId/payroll/periods/$payrollPeriodId/runs/${draftRun.body['run']['id']}/payment',
          token: token,
          body: {
            'payments': [
              for (final entry
                  in (lockedDetails.body['details']['totals'] as Map).entries)
                {
                  'currency': entry.key,
                  'amount_minor': '${entry.value['net_minor']}',
                  'method': 'bank_transfer',
                  'paid_on': '2026-08-31',
                  'reference': 'Synthetic blocked settlement',
                },
            ],
          },
          headers: {'x-operation-id': '46900000-0000-4000-a000-000000000143'},
        );
        expect(
          blockedPaymentForCorrection.status,
          409,
          reason: 'An open correction must block payroll settlement.',
        );
        final payrollCorrectionId =
            correctionRequest.body['correction']['id'] as String;
        final replayedCorrectionRequest = await call(
          'POST',
          '/v1/companies/$firstId/payroll/periods/$payrollPeriodId/runs/${draftRun.body['run']['id']}/corrections',
          token: token,
          body: {'reason': 'Synthetic approved payroll correction request'},
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000140'},
        );
        expect(replayedCorrectionRequest.body, correctionRequest.body);
        final deniedSelfCorrectionApproval = await call(
          'POST',
          '/v1/companies/$firstId/payroll/periods/$payrollPeriodId/runs/${draftRun.body['run']['id']}/corrections/$payrollCorrectionId/decision',
          token: token,
          body: {'decision': 'approved'},
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000141'},
        );
        expect(deniedSelfCorrectionApproval.status, 409);
        final approvedCorrection = await call(
          'POST',
          '/v1/companies/$firstId/payroll/periods/$payrollPeriodId/runs/${draftRun.body['run']['id']}/corrections/$payrollCorrectionId/decision',
          token: payrollApproverToken,
          body: {'decision': 'approved'},
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000142'},
        );
        expect(
          approvedCorrection.status,
          200,
          reason: '${approvedCorrection.body}',
        );
        final correctiveRunId =
            approvedCorrection.body['correction']['corrective_run_id']
                as String;
        final replayedCorrectionApproval = await call(
          'POST',
          '/v1/companies/$firstId/payroll/periods/$payrollPeriodId/runs/${draftRun.body['run']['id']}/corrections/$payrollCorrectionId/decision',
          token: payrollApproverToken,
          body: {'decision': 'approved'},
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000142'},
        );
        expect(replayedCorrectionApproval.body, approvedCorrection.body);
        final correctiveDetails = await call(
          'GET',
          '/v1/companies/$firstId/payroll/periods/$payrollPeriodId/runs/$correctiveRunId',
          token: token,
        );
        expect(correctiveDetails.status, 200);
        expect(correctiveDetails.body['details']['run']['status'], 'draft');
        expect(
          correctiveDetails.body['details']['run']['corrects_run_id'],
          draftRun.body['run']['id'],
        );
        final correctedSourceDetails = await call(
          'GET',
          '/v1/companies/$firstId/payroll/periods/$payrollPeriodId/runs/${draftRun.body['run']['id']}',
          token: token,
        );
        expect(
          correctedSourceDetails.body['details']['run']['status'],
          'locked',
        );
        expect(
          correctedSourceDetails.body['details']['lines'],
          equals(lockedDetails.body['details']['lines']),
        );
        expect(
          correctedSourceDetails.body['details']['transitions'],
          hasLength(5),
        );
        expect(
          correctedSourceDetails
              .body['details']['corrections']
              .single['reason'],
          'Synthetic approved payroll correction request',
        );
        final settlementRun = await call(
          'POST',
          '/v1/companies/$firstId/payroll/periods/$payrollPeriodId/runs',
          token: token,
          headers: {'x-operation-id': '46900000-0000-4000-a000-000000000150'},
        );
        expect(settlementRun.status, 201, reason: '${settlementRun.body}');
        final settlementRunId = settlementRun.body['run']['id'] as String;
        final settlementAttendance = await call(
          'POST',
          '/v1/companies/$firstId/payroll/periods/$payrollPeriodId/runs/$settlementRunId/attendance',
          token: token,
          headers: {'x-operation-id': '46900000-0000-4000-a000-000000000151'},
        );
        expect(settlementAttendance.status, 200);
        final settlementCalculation = await call(
          'POST',
          '/v1/companies/$firstId/payroll/periods/$payrollPeriodId/runs/$settlementRunId/calculate',
          token: token,
          headers: {'x-operation-id': '46900000-0000-4000-a000-000000000152'},
        );
        expect(
          settlementCalculation.status,
          200,
          reason: '${settlementCalculation.body}',
        );
        expect(
          settlementCalculation.body['calculation']['status'],
          'calculation',
        );
        for (final (serial, status, session) in [
          (153, 'review', token),
          (154, 'approval', payrollApproverToken),
          (155, 'locked', token),
        ]) {
          final transition = await call(
            'POST',
            '/v1/companies/$firstId/payroll/periods/$payrollPeriodId/runs/$settlementRunId/transition',
            token: session,
            body: {'status': status},
            headers: {
              'x-operation-id':
                  '46900000-0000-4000-a000-${serial.toString().padLeft(12, '0')}',
            },
          );
          expect(transition.status, 200, reason: '${transition.body}');
        }
        final settlementDetails = await call(
          'GET',
          '/v1/companies/$firstId/payroll/periods/$payrollPeriodId/runs/$settlementRunId',
          token: token,
        );
        final settlementTotals =
            settlementDetails.body['details']['totals'] as Map;
        final wrongSettlementAmount = await call(
          'POST',
          '/v1/companies/$firstId/payroll/periods/$payrollPeriodId/runs/$settlementRunId/payment',
          token: token,
          body: {
            'payments': [
              for (final entry in settlementTotals.entries)
                {
                  'currency': entry.key,
                  'amount_minor':
                      (BigInt.parse('${entry.value['net_minor']}') + BigInt.one)
                          .toString(),
                  'method': 'bank_transfer',
                  'paid_on': '2026-08-31',
                  'reference': 'Synthetic mismatched settlement',
                },
            ],
          },
          headers: {'x-operation-id': '46900000-0000-4000-a000-000000000156'},
        );
        expect(
          wrongSettlementAmount.status,
          409,
          reason: 'A mismatched currency total must not be recorded.',
        );
        final prematureExport = await call(
          'POST',
          '/v1/companies/$firstId/payroll/periods/$payrollPeriodId/runs/$settlementRunId/accounting-export',
          token: token,
          body: const {},
          headers: {'x-operation-id': '46900000-0000-4000-a000-000000000162'},
        );
        expect(prematureExport.status, 409);
        final firstPaymentHeaders = {
          'x-operation-id': '46900000-0000-4000-a000-000000000157',
        };
        final firstPaymentBody = {
          'payments': [
            for (final entry in settlementTotals.entries)
              {
                'currency': entry.key,
                'amount_minor':
                    (BigInt.parse('${entry.value['net_minor']}') ~/
                            BigInt.from(2))
                        .toString(),
                'method': 'bank_transfer',
                'paid_on': '2026-08-31',
                'reference': 'Synthetic first installment',
              },
          ],
        };
        final firstPayment = await call(
          'POST',
          '/v1/companies/$firstId/payroll/periods/$payrollPeriodId/runs/$settlementRunId/payment',
          token: token,
          body: firstPaymentBody,
          headers: firstPaymentHeaders,
        );
        expect(firstPayment.status, 200, reason: '${firstPayment.body}');
        expect(firstPayment.body['payment']['status'], 'partially_paid');
        expect(firstPayment.body['payment']['voucher_no'], 1);
        final replayedFirstPayment = await call(
          'POST',
          '/v1/companies/$firstId/payroll/periods/$payrollPeriodId/runs/$settlementRunId/payment',
          token: token,
          body: firstPaymentBody,
          headers: firstPaymentHeaders,
        );
        expect(replayedFirstPayment.body, firstPayment.body);
        final partialDetails = await call(
          'GET',
          '/v1/companies/$firstId/payroll/periods/$payrollPeriodId/runs/$settlementRunId',
          token: token,
        );
        expect(partialDetails.body['details']['run']['status'], 'locked');
        expect(
          partialDetails.body['details']['run']['payment_status'],
          'partially_paid',
        );
        expect(
          partialDetails.body['details']['payments'],
          hasLength(settlementTotals.length),
        );
        for (final entry in settlementTotals.entries) {
          final expected = BigInt.parse('${entry.value['net_minor']}');
          final first = expected ~/ BigInt.from(2);
          expect(
            partialDetails.body['details']['totals'][entry.key]['paid_minor'],
            first.toString(),
          );
          expect(
            partialDetails.body['details']['totals'][entry
                .key]['outstanding_minor'],
            (expected - first).toString(),
          );
        }
        final secondPaymentBody = {
          'payments': [
            for (final entry in settlementTotals.entries)
              {
                'currency': entry.key,
                'amount_minor':
                    (BigInt.parse('${entry.value['net_minor']}') -
                            (BigInt.parse('${entry.value['net_minor']}') ~/
                                BigInt.from(2)))
                        .toString(),
                'method': 'cash',
                'paid_on': '2026-08-31',
                'reference': 'Synthetic second installment',
              },
          ],
        };
        final secondPaymentHeaders = {
          'x-operation-id': '46900000-0000-4000-a000-000000000158',
        };
        final secondPayment = await call(
          'POST',
          '/v1/companies/$firstId/payroll/periods/$payrollPeriodId/runs/$settlementRunId/payment',
          token: token,
          body: secondPaymentBody,
          headers: secondPaymentHeaders,
        );
        expect(secondPayment.status, 200, reason: '${secondPayment.body}');
        expect(secondPayment.body['payment']['status'], 'paid');
        expect(secondPayment.body['payment']['voucher_no'], 2);
        final replayedSecondPayment = await call(
          'POST',
          '/v1/companies/$firstId/payroll/periods/$payrollPeriodId/runs/$settlementRunId/payment',
          token: token,
          body: secondPaymentBody,
          headers: secondPaymentHeaders,
        );
        expect(replayedSecondPayment.body, secondPayment.body);
        final paidDetails = await call(
          'GET',
          '/v1/companies/$firstId/payroll/periods/$payrollPeriodId/runs/$settlementRunId',
          token: token,
        );
        expect(paidDetails.body['details']['run']['status'], 'paid');
        expect(paidDetails.body['details']['run']['payment_status'], 'paid');
        expect(
          paidDetails.body['details']['payments'],
          hasLength(settlementTotals.length * 2),
        );
        expect(
          paidDetails.body['details']['payments']
              .where((payment) => payment['voucher_no'] == 1)
              .length,
          settlementTotals.length,
        );
        expect(
          paidDetails.body['details']['payments']
              .where((payment) => payment['voucher_no'] == 2)
              .length,
          settlementTotals.length,
        );
        expect(
          paidDetails.body['details']['payments']
              .map((payment) => payment['method'])
              .toSet(),
          {'bank_transfer', 'cash'},
        );
        expect(
          paidDetails.body['details']['payments']
              .map((payment) => payment['reference'])
              .toSet(),
          {'Synthetic first installment', 'Synthetic second installment'},
        );
        final duplicatePayment = await call(
          'POST',
          '/v1/companies/$firstId/payroll/periods/$payrollPeriodId/runs/$settlementRunId/payment',
          token: token,
          body: secondPaymentBody,
          headers: {'x-operation-id': '46900000-0000-4000-a000-000000000159'},
        );
        expect(duplicatePayment.status, 409);
        final exportHeaders = {
          'x-operation-id': '46900000-0000-4000-a000-000000000160',
        };
        final exportRequest = await call(
          'POST',
          '/v1/companies/$firstId/payroll/periods/$payrollPeriodId/runs/$settlementRunId/accounting-export',
          token: token,
          body: const {},
          headers: exportHeaders,
        );
        expect(exportRequest.status, 200, reason: '${exportRequest.body}');
        final export = exportRequest.body['export'] as Map;
        expect(export['status'], 'accounting_exported');
        expect(export['file_name'], endsWith('.csv'));
        expect(
          export['row_count'],
          settlementDetails.body['details']['lines'].length,
        );
        final replayedExport = await call(
          'POST',
          '/v1/companies/$firstId/payroll/periods/$payrollPeriodId/runs/$settlementRunId/accounting-export',
          token: token,
          body: const {},
          headers: exportHeaders,
        );
        expect(replayedExport.body, exportRequest.body);
        final exportDownload = await call(
          'GET',
          '/v1/companies/$firstId/payroll/periods/$payrollPeriodId/runs/$settlementRunId/accounting-export',
          token: token,
        );
        final csvBytes = base64Decode(
          exportDownload.body['export']['content_base64'] as String,
        );
        expect(sha256.convert(csvBytes).toString(), export['sha256']);
        final csv = utf8.decode(csvBytes);
        expect(
          csv,
          contains(
            'run_number,period_start,period_end,employee_number,line_number,',
          ),
        );
        final exportedEmployeeNo =
            settlementDetails.body['details']['lines'].first['employee_no']
                as String;
        expect(csv, contains('"$exportedEmployeeNo"'));
        final recoveredExport = await call(
          'POST',
          '/v1/companies/$firstId/payroll/periods/$payrollPeriodId/runs/$settlementRunId/accounting-export',
          token: token,
          body: const {},
          headers: {'x-operation-id': '46900000-0000-4000-a000-000000000161'},
        );
        expect(recoveredExport.body['export']['id'], export['id']);
        final exportedDetails = await call(
          'GET',
          '/v1/companies/$firstId/payroll/periods/$payrollPeriodId/runs/$settlementRunId',
          token: token,
        );
        expect(
          exportedDetails.body['details']['run']['status'],
          'accounting_exported',
        );
        final storedExportCount = await owner.execute(
          Sql.named('''
            SELECT count(*) FROM hr.payroll_accounting_export
            WHERE company_id=CAST(@company AS uuid) AND run_id=CAST(@run AS uuid)
          '''),
          parameters: {'company': firstId, 'run': settlementRunId},
        );
        expect(storedExportCount.single[0], 1);
        final immutablePayrollPrivileges = await runtime.execute('''
          SELECT has_table_privilege(current_user,'hr.payroll_run_line','UPDATE'),
                 has_table_privilege(current_user,'hr.payroll_run_line','DELETE'),
                 has_table_privilege(current_user,'hr.payroll_run_transition','UPDATE'),
                 has_table_privilege(current_user,'hr.payroll_run_transition','DELETE')
        ''');
        expect(immutablePayrollPrivileges.single.toList(), [
          false,
          false,
          false,
          false,
        ]);
        final immutableExportPrivileges = await runtime.execute('''
          SELECT has_table_privilege(current_user,'hr.payroll_accounting_export','UPDATE'),
                 has_table_privilege(current_user,'hr.payroll_accounting_export','DELETE')
        ''');
        expect(immutableExportPrivileges.single.toList(), [false, false]);
        await expectLater(
          runtime.runTx((tx) async {
            await tx.execute(
              Sql.named("SELECT set_config('hr.actor_id',@actor,true)"),
              parameters: {'actor': id},
            );
            await tx.execute(
              Sql.named("SELECT set_config('hr.operation_id',@operation,true)"),
              parameters: {'operation': '46200000-0000-4000-a000-000000000120'},
            );
            await tx.execute(
              Sql.named('''
                UPDATE hr.payroll_run SET status='paid'
                WHERE company_id=CAST(@company AS uuid)
                  AND id=CAST(@run AS uuid)
              '''),
              parameters: {
                'company': firstId,
                'run': draftRun.body['run']['id'],
              },
            );
          }),
          throwsA(
            isA<ServerException>().having(
              (error) => error.code,
              'code',
              'P0409',
            ),
          ),
        );
        for (final employee in suspendedEmployeeIds) {
          await owner.execute(
            Sql.named('''
              UPDATE hr.employee SET status='active'
              WHERE company_id=CAST(@company AS uuid)
                AND id=CAST(@employee AS uuid)
            '''),
            parameters: {'company': firstId, 'employee': employee},
          );
        }
        final importedSecondAttendance = await call(
          'POST',
          '/v1/companies/$firstId/payroll/periods/$payrollPeriodId/runs/${secondDraftRun.body['run']['id']}/attendance',
          token: token,
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000135'},
        );
        expect(importedSecondAttendance.status, 200);
        final calculatePayroll = await call(
          'POST',
          '/v1/companies/$firstId/payroll/periods/$payrollPeriodId/runs/${secondDraftRun.body['run']['id']}/calculate',
          token: token,
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000111'},
        );
        expect(
          calculatePayroll.status,
          200,
          reason: '${calculatePayroll.body}',
        );
        expect(calculatePayroll.body['calculation']['status'], 'validation');
        expect(
          calculatePayroll.body['calculation']['line_count'],
          greaterThanOrEqualTo(4),
        );
        expect(
          int.parse(
            calculatePayroll
                    .body['calculation']['totals']['USD']['earnings_minor']
                as String,
          ),
          greaterThanOrEqualTo(257500),
        );
        expect(
          int.parse(
            calculatePayroll
                    .body['calculation']['totals']['USD']['deductions_minor']
                as String,
          ),
          greaterThanOrEqualTo(8901),
        );
        final payrollDetails = await call(
          'GET',
          '/v1/companies/$firstId/payroll/periods/$payrollPeriodId/runs/${secondDraftRun.body['run']['id']}',
          token: token,
        );
        expect(payrollDetails.status, 200);
        final payrollEmployeeLines =
            (payrollDetails.body['details']['lines'] as List)
                .where(
                  (line) => line['employee_no'] == 'PAY${suffix.toUpperCase()}',
                )
                .toList();
        expect(payrollEmployeeLines, hasLength(9));
        final monthlyBaseLine = payrollEmployeeLines.singleWhere(
          (line) => line['code'] == 'base_salary',
        );
        expect(monthlyBaseLine['currency'], 'USD');
        expect(monthlyBaseLine['amount_minor'], '250000');
        expect(monthlyBaseLine['source_kind'], 'contract');
        expect(monthlyBaseLine['source_id'], payrollContractId);
        expect(
          monthlyBaseLine['calculation_method'],
          'contract_salary_periodized_v1',
        );
        final monthlyTransportLine = payrollEmployeeLines.singleWhere(
          (line) => line['code'] == 'allowance_1',
        );
        expect(monthlyTransportLine['amount_minor'], '7500');
        final payrollLeaveLines = payrollEmployeeLines
            .where((line) => line['source_kind'] == 'leave')
            .toList();
        expect(payrollLeaveLines, hasLength(2));
        expect(
          payrollLeaveLines.singleWhere(
            (line) => line['source_id'] == payrollLeaveId,
          )['amount_minor'],
          '8333',
        );
        expect(
          payrollLeaveLines.singleWhere(
            (line) => line['source_id'] == payrollSickLeaveId,
          )['amount_minor'],
          '5682',
        );
        final advanceDeduction = payrollEmployeeLines.singleWhere(
          (line) => line['code'] == 'salary_advance_repayment',
        );
        expect(advanceDeduction['kind'], 'deduction');
        expect(advanceDeduction['amount_minor'], '10000');
        expect(advanceDeduction['source_kind'], 'advance');
        expect(advanceDeduction['source_id'], payrollAdvanceId);
        final loanInstallment = payrollEmployeeLines.singleWhere(
          (line) => line['code'] == 'loan_installment',
        );
        expect(loanInstallment['kind'], 'deduction');
        expect(loanInstallment['amount_minor'], '7500');
        expect(loanInstallment['source_kind'], 'loan');
        expect(loanInstallment['source_id'], payrollLoanId);
        final absenceDeduction = payrollEmployeeLines.singleWhere(
          (line) => line['code'] == 'absence_deduction',
        );
        expect(absenceDeduction['kind'], 'deduction');
        expect(absenceDeduction['source_kind'], 'attendance');
        expect(absenceDeduction['source_id'], payrollAttendancePeriodId);
        expect(
          int.parse(absenceDeduction['amount_minor'] as String),
          greaterThan(0),
        );
        final latenessDeduction = payrollEmployeeLines.singleWhere(
          (line) => line['code'] == 'lateness_deduction',
        );
        expect(latenessDeduction['kind'], 'deduction');
        expect(latenessDeduction['source_kind'], 'attendance');
        expect(latenessDeduction['source_id'], payrollAttendancePeriodId);
        expect(
          int.parse(latenessDeduction['amount_minor'] as String),
          greaterThan(0),
        );
        final earlyDepartureDeduction = payrollEmployeeLines.singleWhere(
          (line) => line['code'] == 'early_departure_deduction',
        );
        expect(earlyDepartureDeduction['kind'], 'deduction');
        expect(earlyDepartureDeduction['source_kind'], 'attendance');
        expect(earlyDepartureDeduction['source_id'], payrollAttendancePeriodId);
        expect(
          int.parse(earlyDepartureDeduction['amount_minor'] as String),
          greaterThan(0),
        );
        expect(payrollDetails.body['details']['issues'], isNotEmpty);
        expect(
          payrollDetails.body['details']['issues'].any(
            (issue) => issue['code'] == 'no_approved_contract',
          ),
          isTrue,
        );
        final targetEmployeeId = monthlyBaseLine['employee_id'] as String;
        final untouchedEmployeeId =
            (payrollDetails.body['details']['lines'] as List)
                    .cast<Map<String, dynamic>>()
                    .firstWhere(
                      (line) => line['employee_id'] != targetEmployeeId,
                    )['employee_id']
                as String;
        final untouchedLinesBefore =
            (payrollDetails.body['details']['lines'] as List)
                .where((line) => line['employee_id'] == untouchedEmployeeId)
                .toList();
        final recalculateOne = await call(
          'POST',
          '/v1/companies/$firstId/payroll/periods/$payrollPeriodId/runs/${secondDraftRun.body['run']['id']}/recalculate',
          token: token,
          body: {
            'employee_ids': [targetEmployeeId],
          },
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000136'},
        );
        expect(recalculateOne.status, 200, reason: '${recalculateOne.body}');
        expect(recalculateOne.body['calculation']['status'], 'validation');
        expect(
          recalculateOne.body['calculation']['recalculated_employee_count'],
          1,
        );
        final afterRecalculate = await call(
          'GET',
          '/v1/companies/$firstId/payroll/periods/$payrollPeriodId/runs/${secondDraftRun.body['run']['id']}',
          token: token,
        );
        expect(afterRecalculate.status, 200);
        final untouchedLinesAfter =
            (afterRecalculate.body['details']['lines'] as List)
                .where((line) => line['employee_id'] == untouchedEmployeeId)
                .toList();
        expect(untouchedLinesAfter, untouchedLinesBefore);
        final replayedRecalculation = await call(
          'POST',
          '/v1/companies/$firstId/payroll/periods/$payrollPeriodId/runs/${secondDraftRun.body['run']['id']}/recalculate',
          token: token,
          body: {
            'employee_ids': [targetEmployeeId],
          },
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000136'},
        );
        expect(replayedRecalculation.body, recalculateOne.body);
        final invalidRecalculation = await call(
          'POST',
          '/v1/companies/$firstId/payroll/periods/$payrollPeriodId/runs/${secondDraftRun.body['run']['id']}/recalculate',
          token: token,
          body: {
            'employee_ids': ['not-a-uuid'],
          },
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000137'},
        );
        expect(invalidRecalculation.status, 400);
        final replayedCalculation = await call(
          'POST',
          '/v1/companies/$firstId/payroll/periods/$payrollPeriodId/runs/${secondDraftRun.body['run']['id']}/calculate',
          token: token,
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000111'},
        );
        expect(replayedCalculation.body, calculatePayroll.body);
        final blockedRecalculation = await call(
          'POST',
          '/v1/companies/$firstId/payroll/periods/$payrollPeriodId/runs/${secondDraftRun.body['run']['id']}/calculate',
          token: token,
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000112'},
        );
        expect(blockedRecalculation.status, 409);
        final blockedIssueReview = await call(
          'POST',
          '/v1/companies/$firstId/payroll/periods/$payrollPeriodId/runs/${secondDraftRun.body['run']['id']}/transition',
          token: token,
          body: {'status': 'review'},
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000119'},
        );
        expect(blockedIssueReview.status, 409);
        final retryDraft = await call(
          'POST',
          '/v1/companies/$firstId/payroll/periods/$payrollPeriodId/runs/${secondDraftRun.body['run']['id']}/revalidate',
          token: token,
          body: {},
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000120'},
        );
        expect(retryDraft.status, 201, reason: '${retryDraft.body}');
        expect(retryDraft.body['run']['status'], 'draft');
        expect(
          retryDraft.body['run']['retry_of_run_id'],
          secondDraftRun.body['run']['id'],
        );
        final replayedRetryDraft = await call(
          'POST',
          '/v1/companies/$firstId/payroll/periods/$payrollPeriodId/runs/${secondDraftRun.body['run']['id']}/revalidate',
          token: token,
          body: {},
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000120'},
        );
        expect(replayedRetryDraft.body, retryDraft.body);
        final duplicateRetryDraft = await call(
          'POST',
          '/v1/companies/$firstId/payroll/periods/$payrollPeriodId/runs/${secondDraftRun.body['run']['id']}/revalidate',
          token: token,
          body: {},
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000121'},
        );
        expect(duplicateRetryDraft.status, 409);
        final importedRetryAttendance = await call(
          'POST',
          '/v1/companies/$firstId/payroll/periods/$payrollPeriodId/runs/${retryDraft.body['run']['id']}/attendance',
          token: token,
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000122'},
        );
        expect(importedRetryAttendance.status, 200);
        final originalValidation = await call(
          'GET',
          '/v1/companies/$firstId/payroll/periods/$payrollPeriodId/runs/${secondDraftRun.body['run']['id']}',
          token: token,
        );
        expect(
          originalValidation.body['details']['run']['status'],
          'validation',
        );
        expect(originalValidation.body['details']['issues'], isNotEmpty);
        final payrollPeriods = await call(
          'GET',
          '/v1/companies/$firstId/payroll/periods',
          token: token,
        );
        expect(payrollPeriods.status, 200);
        expect(
          (payrollPeriods.body['periods'] as List).any(
            (period) => period['id'] == payrollPeriodId,
          ),
          isTrue,
        );
        final payrollRuns = await call(
          'GET',
          '/v1/companies/$firstId/payroll/periods/$payrollPeriodId/runs',
          token: token,
        );
        expect(payrollRuns.status, 200);
        expect(payrollRuns.body['runs'], hasLength(5));
        expect(
          (payrollRuns.body['runs'] as List).any(
            (run) =>
                run['id'] == retryDraft.body['run']['id'] &&
                run['retry_of_run_id'] == secondDraftRun.body['run']['id'],
          ),
          isTrue,
        );
        // Keep the shared synthetic company available to later schedule tests.
        await owner.execute(
          Sql.named('''
            DELETE FROM hr.attendance_period_event
            WHERE company_id=CAST(@company AS uuid)
              AND period_id=CAST(@period AS uuid)
          '''),
          parameters: {'company': firstId, 'period': payrollAttendancePeriodId},
        );
        final leaveMonthWithHolidayReference = await call(
          'GET',
          '/v1/companies/$firstId/leaves/calendar?from=2026-07-01&to=2026-07-31&status=all&page=1&page_size=10',
          token: token,
        );
        expect(leaveMonthWithHolidayReference.status, 200);
        final calendarHoliday =
            (leaveMonthWithHolidayReference.body['holidays'] as List)
                .cast<Map>()
                .singleWhere(
                  (item) => item['id'] == importedPublicHoliday['id'],
                );
        expect(calendarHoliday['holiday_on'], '2026-07-05');
        expect(calendarHoliday['holiday_scope'], 'public_reference');
        expect(calendarHoliday['applicability_status'], 'review_required');
        expect(calendarHoliday['public_date_status'], 'confirmed');
        expect(calendarHoliday.containsKey('reason'), isFalse);
        final archivedImportedPublicHoliday = await call(
          'POST',
          '$path/holidays/${importedPublicHoliday['id']}/archive',
          token: token,
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000322'},
        );
        expect(archivedImportedPublicHoliday.status, 200);
        final leaveRequest = await call(
          'POST',
          '/v1/companies/$firstId/employees/$employeeId/leaves',
          token: token,
          body: {
            'leave_type': 'annual',
            'starts_on': '2026-07-06',
            'ends_on': '2026-07-06',
            'details': {'note': 'Synthetic approved annual leave'},
          },
          headers: {
            'x-operation-id': '46200000-0000-4000-a000-000000000066',
            'if-match': '2',
          },
        );
        expect(leaveRequest.status, 201);
        final leaveId = leaveRequest.body['leave']['id'] as String;
        final medicalBytes = utf8.encode(
          '%PDF-1.4\nSynthetic medical leave certificate\n',
        );
        final encodedMedical = base64Encode(medicalBytes);
        final nonMedicalAttachment = await call(
          'POST',
          '/v1/companies/$firstId/employees/$employeeId/leaves/$leaveId/attachments',
          token: token,
          body: {
            'file_name': 'synthetic-medical-certificate.pdf',
            'content_type': 'application/pdf',
            'document_type': 'other',
            'note': '',
            'content_base64': encodedMedical,
          },
          headers: {
            'x-operation-id': '46200000-0000-4000-a000-000000000083',
            'if-match': '2',
          },
        );
        expect(nonMedicalAttachment.status, 400);
        final medicalAttachment = await call(
          'POST',
          '/v1/companies/$firstId/employees/$employeeId/leaves/$leaveId/attachments',
          token: token,
          body: {
            'file_name': 'synthetic-medical-certificate.pdf',
            'content_type': 'application/pdf',
            'document_type': 'medical',
            'note': '',
            'content_base64': encodedMedical,
          },
          headers: {
            'x-operation-id': '46200000-0000-4000-a000-000000000082',
            'if-match': '2',
          },
        );
        expect(medicalAttachment.status, 201);
        expect(medicalAttachment.body['attachment']['leave_id'], leaveId);
        expect(medicalAttachment.body['attachment']['employee_version'], 3);
        final attachmentId =
            medicalAttachment.body['attachment']['id'] as String;
        final listedMedicalAttachments = await call(
          'GET',
          '/v1/companies/$firstId/employees/$employeeId/leaves/$leaveId/attachments',
          token: token,
        );
        expect(listedMedicalAttachments.status, 200);
        final listedAttachment =
            (listedMedicalAttachments.body['attachments'] as List).single
                as Map;
        expect(listedAttachment['id'], attachmentId);
        expect(listedAttachment['leave_id'], leaveId);
        expect(listedAttachment['metadata']['document_type'], 'medical');
        expect(
          listedAttachment['metadata'].containsKey('content_base64'),
          isFalse,
        );
        final downloadedMedicalAttachment = await call(
          'GET',
          '/v1/companies/$firstId/employees/$employeeId/leaves/$leaveId/attachments/$attachmentId',
          token: token,
        );
        expect(downloadedMedicalAttachment.status, 200);
        expect(
          downloadedMedicalAttachment.body['attachment']['content_base64'],
          encodedMedical,
        );
        final wrongLeaveDownload = await call(
          'GET',
          '/v1/companies/$firstId/employees/$employeeId/leaves/00000000-0000-4000-a000-000000000099/attachments/$attachmentId',
          token: token,
        );
        expect(wrongLeaveDownload.status, 409);
        final medicalFileHistory = await owner.execute(
          Sql.named('''
            SELECT action FROM hr.employee_document_history
            WHERE company_id=CAST(@company AS uuid)
              AND employee_id=CAST(@employee AS uuid)
              AND document_id=CAST(@document AS uuid)
            ORDER BY occurred_at
          '''),
          parameters: {
            'company': firstId,
            'employee': employeeId,
            'document': attachmentId,
          },
        );
        expect(medicalFileHistory.map((row) => row[0]), [
          'uploaded',
          'downloaded',
        ]);
        final encryptedMedical = await owner.execute(
          Sql.named('''
            SELECT payload_ciphertext FROM hr.employee_document
            WHERE company_id=CAST(@company AS uuid)
              AND employee_id=CAST(@employee AS uuid)
              AND id=CAST(@document AS uuid)
          '''),
          parameters: {
            'company': firstId,
            'employee': employeeId,
            'document': attachmentId,
          },
        );
        final medicalCiphertext = utf8.decode(
          encryptedMedical.single[0] as List<int>,
          allowMalformed: true,
        );
        expect(
          medicalCiphertext,
          isNot(contains('synthetic-medical-certificate.pdf')),
        );
        expect(medicalCiphertext, isNot(contains(encodedMedical)));
        final pendingLeaveQueue = await call(
          'GET',
          '/v1/companies/$firstId/leaves?status=pending&page=1&page_size=10',
          token: token,
        );
        expect(pendingLeaveQueue.status, 200);
        expect(pendingLeaveQueue.body['can_decide'], isTrue);
        expect(pendingLeaveQueue.body['total'], 1);
        final pendingQueuedLeave =
            (pendingLeaveQueue.body['requests'] as List).single as Map;
        expect(pendingQueuedLeave['id'], leaveId);
        expect(pendingQueuedLeave['status'], 'pending');
        expect(pendingQueuedLeave['employee_version'], 3);
        final approvedLeave = await call(
          'PATCH',
          '/v1/companies/$firstId/employees/$employeeId/leaves/$leaveId/status',
          token: token,
          body: {'status': 'approved'},
          headers: {
            'x-operation-id': '46200000-0000-4000-a000-000000000067',
            'if-match': '1',
          },
        );
        expect(approvedLeave.status, 200);
        final overlappingLeave = await call(
          'POST',
          '/v1/companies/$firstId/employees/$employeeId/leaves',
          token: token,
          body: {
            'leave_type': 'annual',
            'starts_on': '2026-07-06',
            'ends_on': '2026-07-07',
            'details': {'note': 'Synthetic overlapping leave'},
          },
          headers: {
            'x-operation-id': '46200000-0000-4000-a000-000000000085',
            'if-match': '3',
          },
        );
        expect(overlappingLeave.status, 409);
        expect(overlappingLeave.body, {'error': 'employee_conflict'});
        final separateLeave = await call(
          'POST',
          '/v1/companies/$firstId/employees/$employeeId/leaves',
          token: token,
          body: {
            'leave_type': 'annual',
            'starts_on': '2026-07-07',
            'ends_on': '2026-07-07',
            'details': {'note': 'Synthetic separate leave'},
          },
          headers: {
            'x-operation-id': '46200000-0000-4000-a000-000000000086',
            'if-match': '3',
          },
        );
        expect(separateLeave.status, 201);
        final leaveQueue = await call(
          'GET',
          '/v1/companies/$firstId/leaves?status=all&page=1&page_size=10',
          token: token,
        );
        expect(leaveQueue.status, 200);
        expect(leaveQueue.body['can_decide'], isTrue);
        expect(leaveQueue.body['total'], greaterThanOrEqualTo(1));
        expect(leaveQueue.body['page'], 1);
        expect(leaveQueue.body['total_pages'], 1);
        final queuedLeave = (leaveQueue.body['requests'] as List)
            .cast<Map>()
            .firstWhere((request) => request['id'] == leaveId);
        expect(queuedLeave['id'], leaveId);
        expect(queuedLeave['employee_id'], employeeId);
        expect(queuedLeave['status'], 'approved');
        expect(
          queuedLeave['details']['note'],
          'Synthetic approved annual leave',
        );
        final invalidLeaveQueue = await call(
          'GET',
          '/v1/companies/$firstId/leaves?status=unknown',
          token: token,
        );
        expect(invalidLeaveQueue.status, 400);
        final leaveCalendar = await call(
          'GET',
          '/v1/companies/$firstId/leaves/calendar?from=2026-07-01&to=2026-07-31&day=2026-07-06&status=approved&page=1&page_size=10',
          token: token,
        );
        expect(leaveCalendar.status, 200);
        expect(leaveCalendar.body['total'], 1);
        expect(leaveCalendar.body['total_pages'], 1);
        final calendarEvent =
            (leaveCalendar.body['events'] as List).single as Map;
        expect(calendarEvent['id'], leaveId);
        expect(calendarEvent['employee_no'], isNotEmpty);
        expect(calendarEvent.containsKey('details'), isFalse);
        final julySix =
            (leaveCalendar.body['days'] as List).singleWhere(
                  (entry) => entry['date'] == '2026-07-06',
                )
                as Map;
        expect(julySix['approved'], 1);
        expect(julySix['pending'], 0);
        final invalidLeaveCalendarRange = await call(
          'GET',
          '/v1/companies/$firstId/leaves/calendar?from=2026-07-02&to=2026-07-31',
          token: token,
        );
        expect(invalidLeaveCalendarRange.status, 400);
        final invalidLeaveCalendarDay = await call(
          'GET',
          '/v1/companies/$firstId/leaves/calendar?from=2026-07-01&to=2026-07-31&day=2026-08-01',
          token: token,
        );
        expect(invalidLeaveCalendarDay.status, 400);
        Future<({int status, dynamic body})> reportPunch(
          String at,
          String direction,
          String operation,
        ) => call(
          'POST',
          '$path/punches',
          token: token,
          body: {
            'employee_id': employeeId,
            'occurred_at': at,
            'direction': direction,
            'reason': 'Synthetic attendance report event',
          },
          headers: {'x-operation-id': operation},
        );
        expect(
          (await reportPunch(
            '2026-07-02T09:05:00+03:00',
            'in',
            '46200000-0000-4000-a000-000000000015',
          )).status,
          201,
        );
        expect(
          (await reportPunch(
            '2026-07-02T12:00:00+03:00',
            'break_start',
            '46200000-0000-4000-a000-000000000016',
          )).status,
          201,
        );
        expect(
          (await reportPunch(
            '2026-07-02T13:00:00+03:00',
            'break_end',
            '46200000-0000-4000-a000-000000000017',
          )).status,
          201,
        );
        expect(
          (await reportPunch(
            '2026-07-02T18:10:00+03:00',
            'out',
            '46200000-0000-4000-a000-000000000018',
          )).status,
          201,
        );
        expect(
          (await reportPunch(
            '2026-07-03T09:00:00+03:00',
            'in',
            '46200000-0000-4000-a000-000000000069',
          )).status,
          201,
        );
        expect(
          (await reportPunch(
            '2026-07-03T11:00:00+03:00',
            'out',
            '46200000-0000-4000-a000-000000000070',
          )).status,
          201,
        );
        expect(
          (await reportPunch(
            '2026-07-04T09:00:00+03:00',
            'in',
            '46200000-0000-4000-a000-000000000075',
          )).status,
          201,
        );
        expect(
          (await reportPunch(
            '2026-07-04T10:00:00+03:00',
            'out',
            '46200000-0000-4000-a000-000000000076',
          )).status,
          201,
        );
        expect(
          (await reportPunch(
            '2026-07-05T09:00:00+03:00',
            'in',
            '46200000-0000-4000-a000-000000000071',
          )).status,
          201,
        );
        expect(
          (await reportPunch(
            '2026-07-05T10:00:00+03:00',
            'out',
            '46200000-0000-4000-a000-000000000072',
          )).status,
          201,
        );
        final attendanceReport = await call(
          'GET',
          '$path/reports?employee=$employeeId&from=2026-07-01&to=2026-07-06',
          token: token,
        );
        expect(attendanceReport.status, 200);
        final report = attendanceReport.body['report'];
        final reportDays = report['days'] as List;
        expect(report['timezone'], 'Asia/Beirut');
        expect(reportDays, hasLength(6));
        expect(reportDays[0]['status'], 'absence_unjustified');
        expect(reportDays[0]['missing_punches'], 2);
        expect(reportDays[1]['status'], 'scheduled');
        expect(reportDays[1]['worked_minutes'], 545);
        expect(reportDays[1]['night_work_minutes'], 0);
        expect(reportDays[1]['night_window_start_time'], '22:00');
        expect(reportDays[1]['night_window_end_time'], '06:00');
        expect(reportDays[1]['break_policy'], 'paid');
        expect(reportDays[1]['paid_break_minutes'], 60);
        expect(reportDays[1]['unpaid_break_minutes'], 0);
        expect(reportDays[1]['grace_minutes'], 2);
        expect(reportDays[1]['before_shift_grace_minutes'], 5);
        expect(reportDays[1]['after_shift_grace_minutes'], 15);
        expect(reportDays[1]['late_minutes'], 3);
        expect(reportDays[1]['overtime_after_minutes'], 10);
        expect(reportDays[1]['reviewable_overtime_after_minutes'], 0);
        expect(reportDays[1]['overtime_reviewable_minutes'], 0);
        expect(reportDays[2]['status'], 'day_off');
        expect(reportDays[2]['worked_minutes'], 120);
        expect(reportDays[2]['day_off_work_minutes'], 120);
        expect(reportDays[2]['overtime_reviewable_minutes'], 120);
        expect(reportDays[3]['status'], 'holiday_workday');
        expect(reportDays[3]['worked_minutes'], 60);
        expect(reportDays[3]['company_holiday_work_minutes'], 60);
        expect(reportDays[3]['overtime_reviewable_minutes'], 60);
        expect(reportDays[4]['status'], 'holiday');
        expect(reportDays[4]['holiday_name_en'], 'Synthetic company holiday');
        expect(reportDays[4]['worked_minutes'], 60);
        expect(reportDays[4]['company_holiday_work_minutes'], 60);
        expect(reportDays[4]['overtime_reviewable_minutes'], 60);
        expect(reportDays[5]['status'], 'absence_justified');
        expect(reportDays[5]['leave_type'], 'annual');
        expect(reportDays[5]['missing_punches'], 0);
        expect(reportDays[5]['required_work_minutes'], isNull);
        expect(report['totals']['worked_minutes'], 785);
        expect(report['totals']['night_work_minutes'], 0);
        expect(report['totals']['overtime_reviewable_minutes'], 240);
        expect(report['totals']['day_off_work_minutes'], 120);
        expect(report['totals']['company_holiday_work_minutes'], 120);
        expect(report['totals']['paid_break_minutes'], 60);
        expect(report['totals']['missing_punches'], 2);
        expect(report['totals']['justified_absence_days'], 1);
        expect(report['totals']['unjustified_absence_days'], 1);

        final branchReportPageOne = await call(
          'GET',
          '$path/reports?from=2026-07-01&to=2026-07-06&branch_id=$attendanceBranchId&page=1&page_size=1',
          token: token,
        );
        expect(branchReportPageOne.status, 200);
        final firstBranchPage = branchReportPageOne.body['report'];
        expect(firstBranchPage['total_employees'], 2);
        expect(firstBranchPage['total_pages'], 2);
        expect(firstBranchPage['employees'], hasLength(1));
        expect(firstBranchPage['employees'].single['employee_id'], employeeId);
        expect(
          firstBranchPage['employees'].single['branch_code'],
          attendanceBranchCode,
        );
        expect(firstBranchPage['page_totals']['worked_minutes'], 785);
        final branchReportPageTwo = await call(
          'GET',
          '$path/reports?from=2026-07-01&to=2026-07-06&branch_id=$attendanceBranchId&page=2&page_size=1',
          token: token,
        );
        expect(branchReportPageTwo.status, 200);
        expect(branchReportPageTwo.body['report']['employees'], hasLength(1));
        expect(
          branchReportPageTwo.body['report']['employees'].single['employee_id'],
          secondEmployeeId,
        );
        expect(
          branchReportPageTwo.body['report']['page_totals']['worked_minutes'],
          0,
        );
        expect(
          branchReportPageTwo
              .body['report']['page_totals']['night_work_minutes'],
          0,
        );
        final allBranchesPage = await call(
          'GET',
          '$path/reports?from=2026-07-01&to=2026-07-06&page=1&page_size=1',
          token: token,
        );
        expect(allBranchesPage.status, 200);
        expect(
          allBranchesPage.body['report']['total_employees'],
          greaterThanOrEqualTo(2),
        );
        expect(allBranchesPage.body['report']['employees'], hasLength(1));
        final invalidReportPageSize = await call(
          'GET',
          '$path/reports?from=2026-07-01&to=2026-07-06&page=1&page_size=26',
          token: token,
        );
        expect(invalidReportPageSize.status, 400);
        final branchReportWithoutBranchPermission = await call(
          'GET',
          '$path/reports?from=2026-07-01&to=2026-07-06&branch_id=$attendanceBranchId&page=1',
          token: approverToken,
        );
        expect(branchReportWithoutBranchPermission.status, 403);

        final overnightSchedule = await call(
          'POST',
          '/v1/companies/$firstId/employees/$secondEmployeeId/work-schedules',
          token: token,
          body: {
            'name': 'Synthetic overnight shift',
            'type': 'night',
            'weekdays': [1, 2, 3, 4, 5],
            'start_time': '22:00',
            'end_time': '06:00',
            'ends_next_day': true,
            'break_policy': 'unpaid',
            'effective_from': '2026-07-08',
          },
          headers: {
            'x-operation-id': '46200000-0000-4000-a000-000000000092',
            'if-match': '1',
          },
        );
        expect(overnightSchedule.status, 201);
        for (final (at, direction, operation) in [
          (
            '2026-07-08T22:00:00+03:00',
            'in',
            '46200000-0000-4000-a000-000000000093',
          ),
          (
            '2026-07-09T06:00:00+03:00',
            'out',
            '46200000-0000-4000-a000-000000000094',
          ),
        ]) {
          final punch = await call(
            'POST',
            '$path/punches',
            token: token,
            body: {
              'employee_id': secondEmployeeId,
              'occurred_at': at,
              'direction': direction,
              'reason': 'Synthetic overnight attendance work',
            },
            headers: {'x-operation-id': operation},
          );
          expect(punch.status, 201);
        }
        final publicHolidayReference = await call(
          'POST',
          '$path/holidays',
          token: token,
          body: {
            'holiday_on': '2026-07-08',
            'name_ar': 'مرجع عطلة اختبارية',
            'name_en': 'Synthetic public-holiday reference',
            'name_fr': 'Référence synthétique de jour férié',
            'work_required': false,
            'holiday_scope': 'public_reference',
            'source_reference': 'Synthetic test source; not a legal date claim',
            'public_source_scope': 'other_official_source',
            'public_date_status': 'confirmed',
          },
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000101'},
        );
        expect(publicHolidayReference.status, 201);
        final publicHolidayId =
            publicHolidayReference.body['holiday']['id'] as String;
        final pendingHolidayReport = await call(
          'GET',
          '$path/reports?employee=$secondEmployeeId&from=2026-07-08&to=2026-07-08',
          token: token,
        );
        final pendingHolidayDay =
            pendingHolidayReport.body['report']['days'].single;
        expect(pendingHolidayDay['status'], 'scheduled');
        expect(pendingHolidayDay['holiday_applicable'], false);
        expect(
          pendingHolidayDay['holiday_applicability_status'],
          'review_required',
        );
        expect(pendingHolidayDay['public_reference_holiday_work_minutes'], 0);
        final reviewHoliday = await call(
          'POST',
          '$path/holidays/$publicHolidayId/applicability',
          token: token,
          body: {
            'applicability': 'applicable',
            'work_required': false,
            'reason': 'Synthetic employer review; no legal conclusion',
          },
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000302'},
        );
        expect(reviewHoliday.status, 201);
        expect(
          reviewHoliday.body['review']['applicability_status'],
          'applicable',
        );
        final replayedHolidayReview = await call(
          'POST',
          '$path/holidays/$publicHolidayId/applicability',
          token: token,
          body: {
            'applicability': 'applicable',
            'work_required': false,
            'reason': 'Synthetic employer review; no legal conclusion',
          },
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000302'},
        );
        expect(replayedHolidayReview.body, reviewHoliday.body);
        final overnightReport = await call(
          'GET',
          '$path/reports?employee=$secondEmployeeId&from=2026-07-08&to=2026-07-08',
          token: token,
        );
        expect(overnightReport.status, 200);
        expect(
          overnightReport.body['report']['days'].single['worked_minutes'],
          480,
        );
        expect(
          overnightReport.body['report']['days'].single['holiday_scope'],
          'public_reference',
        );
        expect(
          overnightReport.body['report']['days'].single['holiday_applicable'],
          true,
        );
        expect(
          overnightReport
              .body['report']['days']
              .single['holiday_applicability_status'],
          'applicable',
        );
        expect(
          overnightReport
              .body['report']['days']
              .single['holiday_source_reference'],
          'Synthetic test source; not a legal date claim',
        );
        expect(
          overnightReport
              .body['report']['days']
              .single['company_holiday_work_minutes'],
          0,
        );
        expect(
          overnightReport
              .body['report']['days']
              .single['public_reference_holiday_work_minutes'],
          480,
        );
        expect(
          overnightReport
              .body['report']['totals']['public_reference_holiday_work_minutes'],
          480,
        );
        expect(
          overnightReport.body['report']['totals'].containsKey(
            'holiday_premium_minutes',
          ),
          isFalse,
        );
        expect(
          overnightReport.body['report']['days'].single['night_work_minutes'],
          480,
        );
        expect(
          overnightReport.body['report']['totals']['night_work_minutes'],
          480,
        );
        expect(
          overnightReport
              .body['report']['days']
              .single['night_window_effective_from'],
          '2026-07-01',
        );
        final reviewedHolidayList = await call(
          'GET',
          '$path/holidays',
          token: token,
        );
        final listedPublicHoliday =
            (reviewedHolidayList.body['holidays'] as List).singleWhere(
              (item) => item['id'] == publicHolidayId,
            );
        expect(
          listedPublicHoliday['public_source_scope'],
          'other_official_source',
        );
        expect(listedPublicHoliday['public_date_status'], 'confirmed');
        expect(listedPublicHoliday['calendar_year'], 2026);
        expect(listedPublicHoliday['applicability_status'], 'applicable');
        expect(
          listedPublicHoliday['applicability_review_reason'],
          'Synthetic employer review; no legal conclusion',
        );
        final unreviewedRequiredPolicy = await call(
          'POST',
          '$path/holidays',
          token: token,
          body: {
            'holiday_on': '2026-07-11',
            'name_en': 'Synthetic unreviewed policy reference',
            'work_required': true,
            'holiday_scope': 'public_reference',
            'source_reference': 'Synthetic source for validation only',
            'public_source_scope': 'prime_minister_memo',
            'public_date_status': 'confirmed',
          },
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000104'},
        );
        expect(unreviewedRequiredPolicy.status, 400);
        final notApplicableReview = await call(
          'POST',
          '$path/holidays/$publicHolidayId/applicability',
          token: token,
          body: {
            'applicability': 'not_applicable',
            'work_required': false,
            'reason': 'Synthetic scope review: not applicable to this employer',
          },
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000301'},
        );
        expect(notApplicableReview.status, 201);
        final notApplicableReport = await call(
          'GET',
          '$path/reports?employee=$secondEmployeeId&from=2026-07-08&to=2026-07-08',
          token: token,
        );
        expect(
          notApplicableReport.body['report']['days'].single['status'],
          'scheduled',
        );
        expect(
          notApplicableReport
              .body['report']['days']
              .single['public_reference_holiday_work_minutes'],
          0,
        );

        final flexibleSchedule = await call(
          'POST',
          '/v1/companies/$firstId/employees/$secondEmployeeId/work-schedules',
          token: token,
          body: {
            'name': 'Synthetic flexible shift',
            'type': 'flexible',
            'weekdays': [1, 2, 3, 4, 5],
            'start_time': null,
            'end_time': null,
            'ends_next_day': false,
            'effective_from': '2026-07-15',
          },
          headers: {
            'x-operation-id': '46200000-0000-4000-a000-000000000105',
            'if-match': '2',
          },
        );
        expect(flexibleSchedule.status, 201);
        for (final (at, direction, operation) in [
          (
            '2026-07-15T09:00:00+03:00',
            'in',
            '46200000-0000-4000-a000-000000000106',
          ),
          (
            '2026-07-15T18:00:00+03:00',
            'out',
            '46200000-0000-4000-a000-000000000107',
          ),
        ]) {
          final punch = await call(
            'POST',
            '$path/punches',
            token: token,
            body: {
              'employee_id': secondEmployeeId,
              'occurred_at': at,
              'direction': direction,
              'reason': 'Synthetic flexible-schedule attendance',
            },
            headers: {'x-operation-id': operation},
          );
          expect(punch.status, 201);
        }
        final flexibleReport = await call(
          'GET',
          '$path/reports?employee=$secondEmployeeId&from=2026-07-15&to=2026-07-15',
          token: token,
        );
        expect(flexibleReport.status, 200);
        expect(
          flexibleReport.body['report']['days'].single['status'],
          'flexible',
        );
        expect(
          flexibleReport.body['report']['days'].single['worked_minutes'],
          540,
        );

        final overlappingSplitSchedule = await call(
          'POST',
          '/v1/companies/$firstId/employees/$secondEmployeeId/work-schedules',
          token: token,
          body: {
            'name': 'Synthetic invalid split shift',
            'type': 'split',
            'weekdays': [1, 2, 3, 4, 5],
            'start_time': '09:00',
            'end_time': '18:00',
            'ends_next_day': false,
            'segments': [
              {
                'start_time': '09:00',
                'end_time': '13:00',
                'ends_next_day': false,
              },
              {
                'start_time': '12:00',
                'end_time': '18:00',
                'ends_next_day': false,
              },
            ],
            'effective_from': '2026-07-16',
          },
          headers: {
            'x-operation-id': '46200000-0000-4000-a000-000000000155',
            'if-match': '3',
          },
        );
        expect(overlappingSplitSchedule.status, 400);
        final splitSchedule = await call(
          'POST',
          '/v1/companies/$firstId/employees/$secondEmployeeId/work-schedules',
          token: token,
          body: {
            'name': 'Synthetic split shift',
            'type': 'split',
            'weekdays': [1, 2, 3, 4, 5],
            'start_time': '09:00',
            'end_time': '18:00',
            'ends_next_day': false,
            'segments': [
              {
                'start_time': '09:00',
                'end_time': '12:00',
                'ends_next_day': false,
              },
              {
                'start_time': '13:00',
                'end_time': '18:00',
                'ends_next_day': false,
              },
            ],
            'effective_from': '2026-07-16',
          },
          headers: {
            'x-operation-id': '46200000-0000-4000-a000-000000000150',
            'if-match': '3',
          },
        );
        expect(splitSchedule.status, 201);
        for (final (at, direction, operation) in [
          (
            '2026-07-16T09:00:00+03:00',
            'in',
            '46200000-0000-4000-a000-000000000151',
          ),
          (
            '2026-07-16T12:00:00+03:00',
            'out',
            '46200000-0000-4000-a000-000000000152',
          ),
          (
            '2026-07-16T13:00:00+03:00',
            'in',
            '46200000-0000-4000-a000-000000000153',
          ),
          (
            '2026-07-16T18:00:00+03:00',
            'out',
            '46200000-0000-4000-a000-000000000154',
          ),
        ]) {
          final punch = await call(
            'POST',
            '$path/punches',
            token: token,
            body: {
              'employee_id': secondEmployeeId,
              'occurred_at': at,
              'direction': direction,
              'reason': 'Synthetic split-schedule attendance',
            },
            headers: {'x-operation-id': operation},
          );
          expect(punch.status, 201);
        }
        final splitReport = await call(
          'GET',
          '$path/reports?employee=$secondEmployeeId&from=2026-07-16&to=2026-07-16',
          token: token,
        );
        expect(splitReport.status, 200);
        final splitDay = splitReport.body['report']['days'].single;
        expect(splitDay['status'], 'scheduled');
        expect(splitDay['worked_minutes'], 480);
        expect(splitDay['schedule_segments'], [
          {'start_time': '09:00', 'end_time': '12:00', 'ends_next_day': false},
          {'start_time': '13:00', 'end_time': '18:00', 'ends_next_day': false},
        ]);

        final duplicateRotation = await call(
          'POST',
          '/v1/companies/$firstId/employees/$secondEmployeeId/work-schedules',
          token: token,
          body: {
            'name': 'Synthetic invalid rotating shift',
            'type': 'rotating',
            'weekdays': [1, 2, 3, 4, 5],
            'start_time': '09:00',
            'end_time': '17:00',
            'ends_next_day': false,
            'rotation_weeks': [
              {
                'start_time': '09:00',
                'end_time': '17:00',
                'ends_next_day': false,
              },
              {
                'start_time': '09:00',
                'end_time': '17:00',
                'ends_next_day': false,
              },
            ],
            'effective_from': '2026-07-17',
          },
          headers: {
            'x-operation-id': '46200000-0000-4000-a000-000000000160',
            'if-match': '4',
          },
        );
        expect(duplicateRotation.status, 400);
        final rotatingSchedule = await call(
          'POST',
          '/v1/companies/$firstId/employees/$secondEmployeeId/work-schedules',
          token: token,
          body: {
            'name': 'Synthetic alternating weekly shift',
            'type': 'rotating',
            'weekdays': [1, 2, 3, 4, 5],
            'start_time': '09:00',
            'end_time': '17:00',
            'ends_next_day': false,
            'rotation_weeks': [
              {
                'start_time': '09:00',
                'end_time': '17:00',
                'ends_next_day': false,
              },
              {
                'start_time': '22:00',
                'end_time': '06:00',
                'ends_next_day': true,
              },
            ],
            'effective_from': '2026-07-17',
          },
          headers: {
            'x-operation-id': '46200000-0000-4000-a000-000000000161',
            'if-match': '4',
          },
        );
        expect(rotatingSchedule.status, 201);
        for (final (at, direction, operation) in [
          (
            '2026-07-17T09:00:00+03:00',
            'in',
            '46200000-0000-4000-a000-000000000162',
          ),
          (
            '2026-07-17T17:00:00+03:00',
            'out',
            '46200000-0000-4000-a000-000000000163',
          ),
          (
            '2026-07-24T22:00:00+03:00',
            'in',
            '46200000-0000-4000-a000-000000000164',
          ),
          (
            '2026-07-25T06:00:00+03:00',
            'out',
            '46200000-0000-4000-a000-000000000165',
          ),
        ]) {
          final punch = await call(
            'POST',
            '$path/punches',
            token: token,
            body: {
              'employee_id': secondEmployeeId,
              'occurred_at': at,
              'direction': direction,
              'reason': 'Synthetic rotating-schedule attendance',
            },
            headers: {'x-operation-id': operation},
          );
          expect(punch.status, 201);
        }
        final firstRotationWeek = await call(
          'GET',
          '$path/reports?employee=$secondEmployeeId&from=2026-07-17&to=2026-07-17',
          token: token,
        );
        expect(firstRotationWeek.status, 200);
        final firstRotationDay =
            firstRotationWeek.body['report']['days'].single;
        expect(firstRotationDay['rotation_week'], 1);
        expect(firstRotationDay['rotation_cycle_weeks'], 2);
        expect(firstRotationDay['start_time'], '09:00');
        expect(firstRotationDay['worked_minutes'], 480);
        final secondRotationWeek = await call(
          'GET',
          '$path/reports?employee=$secondEmployeeId&from=2026-07-24&to=2026-07-24',
          token: token,
        );
        expect(secondRotationWeek.status, 200);
        final secondRotationDay =
            secondRotationWeek.body['report']['days'].single;
        expect(secondRotationDay['rotation_week'], 2);
        expect(secondRotationDay['start_time'], '22:00');
        expect(secondRotationDay['end_time'], '06:00');
        expect(secondRotationDay['ends_next_day'], isTrue);
        expect(secondRotationDay['worked_minutes'], 480);

        Future<void> saveSchedule({
          required String type,
          required String effectiveFrom,
          required String operation,
          required int version,
          required List<int> weekdays,
          String? startTime,
          String? endTime,
          bool endsNextDay = false,
          List<Map<String, int>>? scheduledBreaks,
          int? requiredWorkMinutes,
          int roundingIntervalMinutes = 0,
          String roundingMode = 'nearest',
          int minimumOvertimeMinutes = 0,
          Map<String, String>? overtimeMultipliers,
        }) async {
          final saved = await call(
            'POST',
            '/v1/companies/$firstId/employees/$secondEmployeeId/work-schedules',
            token: token,
            body: {
              'name': 'Synthetic $type schedule',
              'type': type,
              'weekdays': weekdays,
              'start_time': startTime,
              'end_time': endTime,
              'ends_next_day': endsNextDay,
              'effective_from': effectiveFrom,
              'breaks': ?scheduledBreaks,
              'required_work_minutes': ?requiredWorkMinutes,
              'rounding_interval_minutes': roundingIntervalMinutes,
              'rounding_mode': roundingMode,
              'minimum_overtime_minutes': minimumOvertimeMinutes,
              'overtime_multipliers': ?overtimeMultipliers,
            },
            headers: {'x-operation-id': operation, 'if-match': '$version'},
          );
          expect(saved.status, 201);
        }

        Future<void> schedulePunch(
          String at,
          String direction,
          String operation,
        ) async {
          final saved = await call(
            'POST',
            '$path/punches',
            token: token,
            body: {
              'employee_id': secondEmployeeId,
              'occurred_at': at,
              'direction': direction,
              'reason': 'Synthetic named-schedule attendance',
            },
            headers: {'x-operation-id': operation},
          );
          expect(saved.status, 201);
        }

        await saveSchedule(
          type: 'part_time',
          effectiveFrom: '2026-07-25',
          operation: '46200000-0000-4000-a000-000000000170',
          version: 5,
          weekdays: [1, 3, 5],
          startTime: '08:00',
          endTime: '12:00',
        );
        await schedulePunch(
          '2026-07-27T08:00:00+03:00',
          'in',
          '46200000-0000-4000-a000-000000000171',
        );
        await schedulePunch(
          '2026-07-27T12:00:00+03:00',
          'out',
          '46200000-0000-4000-a000-000000000172',
        );
        final partTimeReport = await call(
          'GET',
          '$path/reports?employee=$secondEmployeeId&from=2026-07-27&to=2026-07-27',
          token: token,
        );
        final partTimeDay = partTimeReport.body['report']['days'].single;
        expect(partTimeReport.status, 200);
        expect(partTimeDay['schedule_type'], 'part_time');
        expect(partTimeDay['worked_minutes'], 240);

        await saveSchedule(
          type: 'morning',
          effectiveFrom: '2026-07-28',
          operation: '46200000-0000-4000-a000-000000000173',
          version: 6,
          weekdays: [1, 2, 3, 4, 5],
          startTime: '06:00',
          endTime: '14:00',
        );
        await schedulePunch(
          '2026-07-28T06:00:00+03:00',
          'in',
          '46200000-0000-4000-a000-000000000174',
        );
        await schedulePunch(
          '2026-07-28T14:00:00+03:00',
          'out',
          '46200000-0000-4000-a000-000000000175',
        );
        final morningReport = await call(
          'GET',
          '$path/reports?employee=$secondEmployeeId&from=2026-07-28&to=2026-07-28',
          token: token,
        );
        final morningDay = morningReport.body['report']['days'].single;
        expect(morningReport.status, 200);
        expect(morningDay['schedule_type'], 'morning');
        expect(morningDay['worked_minutes'], 480);

        await saveSchedule(
          type: 'evening',
          effectiveFrom: '2026-07-29',
          operation: '46200000-0000-4000-a000-000000000176',
          version: 7,
          weekdays: [1, 2, 3, 4, 5],
          startTime: '14:00',
          endTime: '22:00',
        );
        await schedulePunch(
          '2026-07-29T14:00:00+03:00',
          'in',
          '46200000-0000-4000-a000-000000000177',
        );
        await schedulePunch(
          '2026-07-29T22:00:00+03:00',
          'out',
          '46200000-0000-4000-a000-000000000178',
        );
        final eveningReport = await call(
          'GET',
          '$path/reports?employee=$secondEmployeeId&from=2026-07-29&to=2026-07-29',
          token: token,
        );
        final eveningDay = eveningReport.body['report']['days'].single;
        expect(eveningReport.status, 200);
        expect(eveningDay['schedule_type'], 'evening');
        expect(eveningDay['worked_minutes'], 480);

        await saveSchedule(
          type: 'open',
          effectiveFrom: '2026-07-30',
          operation: '46200000-0000-4000-a000-000000000179',
          version: 8,
          weekdays: [1, 2, 3, 4, 5],
          requiredWorkMinutes: 300,
        );
        await schedulePunch(
          '2026-07-30T10:00:00+03:00',
          'in',
          '46200000-0000-4000-a000-000000000180',
        );
        await schedulePunch(
          '2026-07-30T14:00:00+03:00',
          'out',
          '46200000-0000-4000-a000-000000000181',
        );
        final openReport = await call(
          'GET',
          '$path/reports?employee=$secondEmployeeId&from=2026-07-30&to=2026-07-30',
          token: token,
        );
        final openDay = openReport.body['report']['days'].single;
        expect(openReport.status, 200);
        expect(openDay['schedule_type'], 'open');
        expect(openDay['status'], 'flexible');
        expect(openDay['worked_minutes'], 240);
        expect(openDay['required_work_minutes'], 300);
        expect(openDay['work_variance_minutes'], -60);
        expect(
          openReport.body['report']['totals']['required_work_minutes'],
          300,
        );
        expect(
          openReport.body['report']['totals']['work_variance_minutes'],
          -60,
        );

        await saveSchedule(
          type: 'fixed',
          effectiveFrom: '2026-08-03',
          operation: '46200000-0000-4000-a000-000000000190',
          version: 9,
          weekdays: [1, 2, 3, 4, 5],
          startTime: '09:00',
          endTime: '17:00',
          scheduledBreaks: [
            {'start_after_minutes': 120, 'duration_minutes': 15},
            {'start_after_minutes': 240, 'duration_minutes': 30},
          ],
        );
        for (final punch in [
          ('2026-08-03T09:00:00+03:00', 'in', '191'),
          ('2026-08-03T11:00:00+03:00', 'break_start', '192'),
          ('2026-08-03T11:15:00+03:00', 'break_end', '193'),
          ('2026-08-03T13:00:00+03:00', 'break_start', '194'),
          ('2026-08-03T13:30:00+03:00', 'break_end', '195'),
          ('2026-08-03T17:00:00+03:00', 'out', '196'),
        ]) {
          await schedulePunch(
            punch.$1,
            punch.$2,
            '46200000-0000-4000-a000-000000000${punch.$3}',
          );
        }
        final multipleBreakReport = await call(
          'GET',
          '$path/reports?employee=$secondEmployeeId&from=2026-08-03&to=2026-08-03',
          token: token,
        );
        expect(multipleBreakReport.status, 200);
        final multipleBreakDay =
            multipleBreakReport.body['report']['days'].single;
        expect(multipleBreakDay['scheduled_breaks'], [
          {'start_after_minutes': 120, 'duration_minutes': 15},
          {'start_after_minutes': 240, 'duration_minutes': 30},
        ]);
        expect(multipleBreakDay['worked_minutes'], 435);
        expect(multipleBreakDay['unpaid_break_minutes'], 45);
        expect(multipleBreakDay['required_work_minutes'], 435);
        expect(multipleBreakDay['work_variance_minutes'], 0);

        const roundedSchedule = {
          'name': 'Synthetic fixed schedule',
          'type': 'fixed',
          'weekdays': [1, 2, 3, 4, 5],
          'start_time': '09:00',
          'end_time': '17:00',
          'ends_next_day': false,
          'break_policy': 'unpaid',
          'grace_minutes': 0,
          'before_shift_grace_minutes': 0,
          'after_shift_grace_minutes': 0,
          'rounding_interval_minutes': 15,
          'rounding_mode': 'nearest',
          'reason': '',
        };
        const roundedScheduleOperation = '46200000-0000-4000-a000-000000000199';
        // Record the normalized dev60 request and replay it through dev61.
        final previousSchedule = await EmployeeWorkSchedules(runtime, cipher)
            .change(
              actor: id!,
              company: firstId!,
              employee: secondEmployeeId,
              operation: roundedScheduleOperation,
              version: 10,
              effectiveFrom: '2026-08-04',
              schedule: roundedSchedule,
            );
        for (final minimum in [null, 0, 30]) {
          final replay = await call(
            'POST',
            '/v1/companies/$firstId/employees/$secondEmployeeId/work-schedules',
            token: token,
            body: {
              ...roundedSchedule,
              'effective_from': '2026-08-04',
              'minimum_overtime_minutes': ?minimum,
            },
            headers: {
              'x-operation-id': roundedScheduleOperation,
              'if-match': '10',
            },
          );
          if (minimum == 30) {
            expect(replay.status, 409);
          } else {
            expect(
              replay.status,
              201,
              reason: 'Legacy retry with minimum $minimum',
            );
            expect(replay.body['change'], previousSchedule);
          }
        }
        await schedulePunch(
          '2026-08-04T09:00:00+03:00',
          'in',
          '46200000-0000-4000-a000-000000000200',
        );
        await schedulePunch(
          '2026-08-04T17:07:00+03:00',
          'out',
          '46200000-0000-4000-a000-000000000201',
        );
        final roundedReport = await call(
          'GET',
          '$path/reports?employee=$secondEmployeeId&from=2026-08-04&to=2026-08-04',
          token: token,
        );
        expect(roundedReport.status, 200);
        final roundedDay = roundedReport.body['report']['days'].single;
        expect(roundedDay['rounding_interval_minutes'], 15);
        expect(roundedDay['rounding_mode'], 'nearest');
        expect(roundedDay['worked_minutes_raw'], 487);
        expect(roundedDay['worked_minutes'], 480);
        expect(roundedDay['rounding_delta_minutes'], -7);
        expect(roundedDay['required_work_minutes'], 480);
        expect(roundedDay['work_variance_minutes'], 0);
        expect(roundedDay['overtime_after_minutes'], 7);
        expect(roundedDay['overtime_reviewable_minutes'], 7);

        await saveSchedule(
          type: 'fixed',
          effectiveFrom: '2026-08-05',
          operation: '46200000-0000-4000-a000-000000000202',
          version: 11,
          weekdays: [1, 2, 3, 4, 5],
          startTime: '09:00',
          endTime: '17:00',
          minimumOvertimeMinutes: 30,
          overtimeMultipliers: {
            'workday': '1.3333',
            'weekly_rest': '1.5',
            'company_holiday': '2',
          },
        );
        await schedulePunch(
          '2026-08-05T09:00:00+03:00',
          'in',
          '46200000-0000-4000-a000-000000000203',
        );
        await schedulePunch(
          '2026-08-05T17:07:00+03:00',
          'out',
          '46200000-0000-4000-a000-000000000204',
        );
        final belowMinimumReport = await call(
          'GET',
          '$path/reports?employee=$secondEmployeeId&from=2026-08-05&to=2026-08-05',
          token: token,
        );
        expect(belowMinimumReport.status, 200);
        final belowMinimumDay =
            belowMinimumReport.body['report']['days'].single;
        expect(belowMinimumDay['minimum_overtime_minutes'], 30);
        expect(belowMinimumDay['overtime_candidate_minutes'], 7);
        expect(belowMinimumDay['overtime_minimum_met'], isFalse);
        expect(belowMinimumDay['overtime_below_minimum_minutes'], 7);
        expect(belowMinimumDay['overtime_reviewable_minutes'], 0);
        expect(belowMinimumDay['weighted_overtime_reviewable_minutes'], '0');
        expect(belowMinimumDay['overtime_after_minutes'], 7);
        expect(
          belowMinimumReport
              .body['report']['totals']['overtime_below_minimum_minutes'],
          7,
        );
        expect(
          belowMinimumReport
              .body['report']['totals']['overtime_below_minimum_days'],
          1,
        );

        final belowMinimumRequest = await call(
          'POST',
          '$path/overtime',
          token: token,
          body: {
            'employee_id': secondEmployeeId,
            'work_date': '2026-08-05',
            'requested_minutes': 7,
            'reason': 'Synthetic overtime below the daily minimum',
          },
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000208'},
        );
        expect(belowMinimumRequest.status, 409);

        await schedulePunch(
          '2026-08-06T09:00:00+03:00',
          'in',
          '46200000-0000-4000-a000-000000000205',
        );
        await schedulePunch(
          '2026-08-06T17:30:00+03:00',
          'out',
          '46200000-0000-4000-a000-000000000206',
        );
        final atMinimumReport = await call(
          'GET',
          '$path/reports?employee=$secondEmployeeId&from=2026-08-06&to=2026-08-06',
          token: token,
        );
        expect(atMinimumReport.status, 200);
        final atMinimumDay = atMinimumReport.body['report']['days'].single;
        expect(atMinimumDay['overtime_candidate_minutes'], 30);
        expect(atMinimumDay['overtime_minimum_met'], isTrue);
        expect(atMinimumDay['overtime_below_minimum_minutes'], 0);
        expect(atMinimumDay['overtime_reviewable_minutes'], 30);
        expect(atMinimumDay['overtime_factor_category'], 'workday');
        expect(atMinimumDay['overtime_factor'], '1.3333');
        expect(atMinimumDay['weighted_overtime_reviewable_minutes'], '39.999');
        final atMinimumRequest = await call(
          'POST',
          '$path/overtime',
          token: token,
          body: {
            'employee_id': secondEmployeeId,
            'work_date': '2026-08-06',
            'requested_minutes': 30,
            'reason': 'Synthetic overtime at the daily minimum',
          },
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000209'},
        );
        expect(atMinimumRequest.status, 201);
        expect(
          atMinimumRequest.body['request']['weighted_requested_minutes'],
          '39.999',
        );

        final invalidOvertimeMinimum = await call(
          'POST',
          '/v1/companies/$firstId/employees/$secondEmployeeId/work-schedules',
          token: token,
          body: {
            'name': 'Synthetic invalid minimum schedule',
            'type': 'fixed',
            'weekdays': [1, 2, 3, 4, 5],
            'start_time': '09:00',
            'end_time': '17:00',
            'ends_next_day': false,
            'effective_from': '2026-08-07',
            'minimum_overtime_minutes': 1441,
          },
          headers: {
            'x-operation-id': '46200000-0000-4000-a000-000000000207',
            'if-match': '12',
          },
        );
        expect(invalidOvertimeMinimum.status, 400);

        const replacementFactors = {
          'workday': '1.75',
          'weekly_rest': '1.5',
          'company_holiday': '2',
        };
        await saveSchedule(
          type: 'fixed',
          effectiveFrom: '2026-08-06',
          operation: '46200000-0000-4000-a000-000000000210',
          version: 12,
          weekdays: [1, 2, 3, 4, 5],
          startTime: '09:00',
          endTime: '17:00',
          minimumOvertimeMinutes: 30,
          overtimeMultipliers: replacementFactors,
        );
        final requestId = atMinimumRequest.body['request']['id'] as String;
        final weightedApproval = await call(
          'POST',
          '$path/overtime/$requestId/decision',
          token: approverToken,
          body: {
            'decision': 'approved',
            'approved_minutes': 25,
            'reason': 'Synthetic overtime approval with the requested factor',
          },
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000211'},
        );
        expect(weightedApproval.status, 200);
        expect(
          weightedApproval.body['overtime']['weighted_approved_minutes'],
          '33.3325',
        );
        final approvedFactorHistory = await call(
          'GET',
          '$path/overtime?employee=$secondEmployeeId&from=2026-08-06&to=2026-08-06',
          token: token,
        );
        expect(approvedFactorHistory.status, 200);
        final approvedEntry = approvedFactorHistory.body['requests'].single;
        expect(approvedEntry['overtime_factor'], '1.3333');
        expect(approvedEntry['weighted_approved_minutes'], '33.3325');

        final weightsHoliday = await call(
          'POST',
          '$path/holidays',
          token: token,
          body: {
            'holiday_on': '2026-08-09',
            'name_ar': 'عطلة شركة اصطناعية',
            'name_en': 'Synthetic company holiday for overtime',
            'name_fr': 'Jour férié synthétique pour heures supplémentaires',
            'work_required': false,
          },
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000212'},
        );
        expect(weightsHoliday.status, 201);
        await schedulePunch(
          '2026-08-08T09:00:00+03:00',
          'in',
          '46200000-0000-4000-a000-000000000213',
        );
        await schedulePunch(
          '2026-08-08T09:30:00+03:00',
          'out',
          '46200000-0000-4000-a000-000000000214',
        );
        await schedulePunch(
          '2026-08-09T09:00:00+03:00',
          'in',
          '46200000-0000-4000-a000-000000000215',
        );
        await schedulePunch(
          '2026-08-09T09:30:00+03:00',
          'out',
          '46200000-0000-4000-a000-000000000216',
        );
        final weightedReport = await call(
          'GET',
          '$path/reports?employee=$secondEmployeeId&from=2026-08-06&to=2026-08-09',
          token: token,
        );
        expect(weightedReport.status, 200);
        final weightedDays = weightedReport.body['report']['days'] as List;
        expect(weightedDays[0]['weighted_overtime_reviewable_minutes'], '52.5');
        expect(weightedDays[2]['overtime_factor_category'], 'weekly_rest');
        expect(weightedDays[2]['weighted_overtime_reviewable_minutes'], '45');
        expect(weightedDays[3]['overtime_factor_category'], 'company_holiday');
        expect(weightedDays[3]['weighted_overtime_reviewable_minutes'], '60');
        expect(
          weightedReport
              .body['report']['totals']['weighted_overtime_reviewable_minutes'],
          '157.5',
        );

        final weightsHolidayId = weightsHoliday.body['holiday']['id'] as String;
        final archivedWeightsHoliday = await call(
          'POST',
          '$path/holidays/$weightsHolidayId/archive',
          token: token,
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000217'},
        );
        expect(archivedWeightsHoliday.status, 200);

        final archivedHoliday = await call(
          'POST',
          '$path/holidays/$holidayId/archive',
          token: token,
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000068'},
        );
        expect(archivedHoliday.status, 200);
        final archivedRequiredWorkHoliday = await call(
          'POST',
          '$path/holidays/$requiredWorkHolidayId/archive',
          token: token,
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000074'},
        );
        expect(archivedRequiredWorkHoliday.status, 200);
        final archivedPublicHoliday = await call(
          'POST',
          '$path/holidays/$publicHolidayId/archive',
          token: token,
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000102'},
        );
        expect(archivedPublicHoliday.status, 200);
        expect(
          (await call('GET', '$path/holidays', token: token)).body['holidays'],
          isEmpty,
        );

        final historicalHolidayReport = await call(
          'GET',
          '$path/reports?employee=$employeeId&from=2026-07-05&to=2026-07-05',
          token: token,
        );
        expect(
          historicalHolidayReport.body['report']['days'].single['status'],
          'holiday',
        );
        final historicalRequiredWorkHolidayReport = await call(
          'GET',
          '$path/reports?employee=$employeeId&from=2026-07-04&to=2026-07-04',
          token: token,
        );
        final historicalRequiredWorkDay =
            historicalRequiredWorkHolidayReport.body['report']['days'].single;
        expect(historicalRequiredWorkDay['status'], 'holiday_workday');
        expect(historicalRequiredWorkDay['overtime_reviewable_minutes'], 60);

        final overtimeRequest = await call(
          'POST',
          '$path/overtime',
          token: token,
          body: {
            'employee_id': employeeId,
            'work_date': '2026-07-03',
            'requested_minutes': 100,
            'reason': 'Synthetic weekly-rest review request',
          },
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000020'},
        );
        expect(overtimeRequest.status, 201);
        final overtimeId = overtimeRequest.body['request']['id'] as String;
        final selfOvertimeDecision = await call(
          'POST',
          '$path/overtime/$overtimeId/decision',
          token: token,
          body: {
            'decision': 'approved',
            'approved_minutes': 10,
            'reason': 'Synthetic self approval attempt',
          },
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000021'},
        );
        expect(selfOvertimeDecision.status, 403);
        final overtimePeriod = await call(
          'POST',
          '$path/periods',
          token: token,
          body: {'starts_on': '2026-07-03', 'ends_on': '2026-07-03'},
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000023'},
        );
        expect(overtimePeriod.status, 201);
        final overtimePeriodId = overtimePeriod.body['period']['id'] as String;
        final overtimePeriodSubmitted = await call(
          'POST',
          '$path/periods/$overtimePeriodId/events',
          token: token,
          body: {'event': 'submitted', 'reason': 'Synthetic review'},
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000024'},
        );
        expect(overtimePeriodSubmitted.status, 200);
        final overtimePeriodApproved = await call(
          'POST',
          '$path/periods/$overtimePeriodId/events',
          token: approverToken,
          body: {'event': 'approved', 'reason': 'Synthetic review'},
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000025'},
        );
        expect(overtimePeriodApproved.status, 200);
        final blockedPeriodClose = await call(
          'POST',
          '$path/periods/$overtimePeriodId/events',
          token: token,
          body: {'event': 'closed', 'reason': 'Synthetic review'},
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000026'},
        );
        expect(blockedPeriodClose.status, 409);
        final approvedOvertime = await call(
          'POST',
          '$path/overtime/$overtimeId/decision',
          token: approverToken,
          body: {
            'decision': 'approved',
            'approved_minutes': 90,
            'reason': 'Synthetic separate reviewer approval',
          },
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000022'},
        );
        expect(approvedOvertime.status, 200);
        expect(approvedOvertime.body['overtime']['approved_minutes'], 90);
        final overtimeHistory = await call(
          'GET',
          '$path/overtime?employee=$employeeId&from=2026-07-03&to=2026-07-03',
          token: token,
        );
        expect(overtimeHistory.status, 200);
        expect(overtimeHistory.body['requests'].single['status'], 'approved');
        expect(
          overtimeHistory.body['requests'].single['requested_minutes'],
          100,
        );
        expect(overtimeHistory.body['requests'].single['approved_minutes'], 90);
        expect(overtimeHistory.body['requests'].single['can_decide'], false);
        expect(
          overtimeHistory.body['requests'].single['decision_reason'],
          'Synthetic separate reviewer approval',
        );
        final overtimePeriodClosed = await call(
          'POST',
          '$path/periods/$overtimePeriodId/events',
          token: token,
          body: {'event': 'closed', 'reason': 'Overtime completed'},
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000027'},
        );
        expect(overtimePeriodClosed.status, 200);

        const periodCreate = '46200000-0000-4000-a000-000000000007';
        final period = await call(
          'POST',
          '$path/periods',
          token: token,
          body: {'starts_on': '2026-11-29', 'ends_on': '2026-11-29'},
          headers: {'x-operation-id': periodCreate},
        );
        expect(period.status, 201);
        final periodId = period.body['period']['id'] as String;
        Future<({int status, dynamic body})> periodEvent(
          String name,
          String operation,
          String session,
        ) => call(
          'POST',
          '$path/periods/$periodId/events',
          token: session,
          body: {'event': name, 'reason': 'Synthetic period review'},
          headers: {'x-operation-id': operation},
        );
        final submitted = await periodEvent(
          'submitted',
          '46200000-0000-4000-a000-000000000008',
          token,
        );
        expect(submitted.status, 200);
        final selfPeriodApproval = await periodEvent(
          'approved',
          '46200000-0000-4000-a000-000000000009',
          token,
        );
        expect(selfPeriodApproval.status, 409);
        final approved = await periodEvent(
          'approved',
          '46200000-0000-4000-a000-000000000010',
          approverToken,
        );
        expect(approved.status, 200);
        final closed = await periodEvent(
          'closed',
          '46200000-0000-4000-a000-000000000011',
          token,
        );
        expect(closed.status, 200);
        final blockedPunch = await call(
          'POST',
          '$path/punches',
          token: token,
          body: {
            ...manualBody,
            'occurred_at': '2026-11-29T18:00:00+03:00',
            'direction': 'out',
          },
          headers: {'x-operation-id': '46200000-0000-4000-a000-000000000012'},
        );
        expect(blockedPunch.status, 409);
        final reopened = await periodEvent(
          'reopened',
          '46200000-0000-4000-a000-000000000013',
          token,
        );
        expect(reopened.status, 200);
        final periods = await call('GET', '$path/periods', token: token);
        expect(
          (periods.body['periods'] as List).singleWhere(
            (row) => row['starts_on'] == '2026-11-29',
          )['status'],
          'reopened',
        );

        final deviceRecords = [
          {
            'external_user_code': 'SYNTH-CLOCK-USER-01',
            'occurred_at': '2026-11-30T08:00:00+03:00',
            'direction': 'in',
            'source_key': 'SYNTH-DEVICE-ROW-01',
          },
          {
            'external_user_code': 'SYNTH-CLOCK-USER-01',
            'occurred_at': '2026-11-30T08:00:00+03:00',
            'direction': 'in',
            'source_key': 'SYNTH-DEVICE-ROW-02',
          },
          {
            'external_user_code': 'SYNTH-CLOCK-USER-UNKNOWN',
            'occurred_at': '2026-11-30T08:02:00+03:00',
            'direction': 'in',
            'source_key': 'SYNTH-DEVICE-ROW-03',
          },
          {
            'external_user_code': 'SYNTH-CLOCK-USER-UNKNOWN',
            'occurred_at': '2026-11-30T08:02:00+03:00',
            'direction': 'in',
            'source_key': 'SYNTH-DEVICE-ROW-04',
          },
        ];
        const deviceImportOperation = '46200000-0000-4000-a000-000000000103';
        final deviceImport = await call(
          'POST',
          '$path/devices/$deviceId/import',
          token: token,
          body: {'format': 'csv', 'records': deviceRecords},
          headers: {'x-operation-id': deviceImportOperation},
        );
        expect(deviceImport.status, 201);
        final deviceImportResult = Map<String, dynamic>.from(
          deviceImport.body['result'] as Map,
        );
        final lastSyncAt = deviceImportResult.remove('last_sync_at');
        expect(deviceImportResult, {
          'imported': 4,
          'duplicates': 2,
          'unmapped': 2,
          'device_id': deviceId,
        });
        expect(lastSyncAt, isA<String>());
        final syncedDevices = await call('GET', '$path/devices', token: token);
        expect(
          syncedDevices.body['devices'].single['last_sync_at'],
          isA<String>(),
        );
        final deviceImportReplay = await call(
          'POST',
          '$path/devices/$deviceId/import',
          token: token,
          body: {'format': 'csv', 'records': deviceRecords},
          headers: {'x-operation-id': deviceImportOperation},
        );
        expect(deviceImportReplay.body, deviceImport.body);
        final deviceLogs = await call(
          'GET',
          '$path/devices/$deviceId/logs',
          token: token,
        );
        expect(deviceLogs.status, 200);
        expect(deviceLogs.body['logs'], hasLength(3));
        final manualImportLog = (deviceLogs.body['logs'] as List).singleWhere(
          (log) => log['operation'] == 'manual_import',
        );
        expect(manualImportLog, {
          'id': manualImportLog['id'],
          'device_id': deviceId,
          'operation': 'manual_import',
          'outcome': 'success',
          'records_seen': 4,
          'records_imported': 4,
          'records_duplicates': 2,
          'records_unmapped': 2,
          'error_code': '',
          'format': 'csv',
          'message_code': null,
          'created_at': manualImportLog['created_at'],
        });
        final testConnectionLogs = (deviceLogs.body['logs'] as List)
            .where((log) => log['operation'] == 'test_connection')
            .toList();
        expect(testConnectionLogs, hasLength(2));
        final testConnectionLog = testConnectionLogs.singleWhere(
          (log) => log['outcome'] == 'success',
        );
        final refusedConnectionLog = testConnectionLogs.singleWhere(
          (log) => log['outcome'] == 'failed',
        );
        expect(
          testConnectionLog['message_code'],
          'tcp_port_reachable_protocol_unverified',
        );
        expect(refusedConnectionLog['message_code'], 'tcp_connection_failed');
        final devicePunches = await call(
          'GET',
          '$path/punches?from=2026-11-30&to=2026-11-30',
          token: token,
        );
        expect(devicePunches.status, 200);
        final importedDeviceEvents = devicePunches.body['events'] as List;
        expect(importedDeviceEvents, hasLength(4));
        expect(
          importedDeviceEvents.every(
            (event) =>
                event['source'] == 'device' && event['device_id'] == deviceId,
          ),
          isTrue,
        );
        expect(
          importedDeviceEvents.where((event) => event['duplicate'] == true),
          hasLength(2),
        );
        final deviceUnmapped = await call(
          'GET',
          '$path/unmapped',
          token: token,
        );
        expect(
          deviceUnmapped.body['events'].any(
            (event) =>
                event['employee_code'] == 'SYNTH-CLOCK-USER-UNKNOWN' &&
                event['source'] == 'device',
          ),
          isTrue,
        );
        final deviceLogPrivileges = await runtime.execute('''
            SELECT has_table_privilege(current_user,'hr.attendance_device_log','UPDATE'),
              has_table_privilege(current_user,'hr.attendance_device_log','DELETE')
          ''');
        expect(deviceLogPrivileges.single.toList(), [false, false]);
      });
      test('schedule changes preserve closed attendance periods', () async {
        final login = await call(
          'POST',
          '/v1/session',
          body: {'username': user, 'password': secret},
        );
        final token = login.body['token'] as String;
        final approver = await loginApprover();
        final companyPath = '/v1/companies/$firstId';
        final attendance = '$companyPath/attendance';
        String operation(int serial) =>
            '46300000-0000-4000-a000-${serial.toString().padLeft(12, '0')}';

        final employee = await call(
          'POST',
          '$companyPath/employees',
          token: token,
          body: {
            'employee_no': 'LOCK${suffix.toUpperCase()}',
            'hire_date': '2020-01-01',
            'personal': {'name_ar': 'موظف اختبار إقفال الحضور'},
          },
          headers: {'x-operation-id': operation(1)},
        );
        expect(employee.status, 201);
        final employeeId = employee.body['employee']['id'] as String;
        employeeIds.add(employeeId);

        Future<({int status, dynamic body})> save(
          String date,
          int version,
          int serial, {
          String starts = '09:00',
          String ends = '17:00',
          bool overnight = false,
        }) => call(
          'POST',
          '$companyPath/employees/$employeeId/work-schedules',
          token: token,
          headers: {
            'x-operation-id': operation(serial),
            'if-match': '$version',
          },
          body: {
            'name': 'Synthetic schedule for closed period',
            'type': overnight ? 'night' : 'fixed',
            'weekdays': [1, 2, 3, 4, 5, 6, 7],
            'effective_from': date,
            'start_time': starts,
            'end_time': ends,
            'ends_next_day': overnight,
          },
        );

        expect((await save('2027-02-01', 1, 2)).status, 201);
        const closedDate = '2027-02-10';
        const nextDate = '2027-02-11';
        expect((await save(closedDate, 2, 3)).status, 201);

        final period = await call(
          'POST',
          '$attendance/periods',
          token: token,
          body: {'starts_on': closedDate, 'ends_on': closedDate},
          headers: {'x-operation-id': operation(4)},
        );
        expect(period.status, 201);
        final periodId = period.body['period']['id'] as String;
        Future<({int status, dynamic body})> periodEvent(
          String event,
          int serial, {
          String? session,
        }) => call(
          'POST',
          '$attendance/periods/$periodId/events',
          token: session ?? token,
          body: {'event': event, 'reason': 'Synthetic attendance review'},
          headers: {'x-operation-id': operation(serial)},
        );
        expect((await periodEvent('submitted', 5)).status, 200);
        expect(
          (await periodEvent('approved', 6, session: approver)).status,
          200,
        );
        expect((await periodEvent('closed', 7)).status, 200);

        Future<dynamic> closedDay() async {
          final report = await call(
            'GET',
            '$attendance/reports?employee=$employeeId&from=$closedDate&to=$closedDate',
            token: token,
          );
          expect(report.status, 200);
          return report.body['report']['days'].single;
        }

        final lockedReport = await closedDay();
        expect(lockedReport['start_time'], '09:00');
        expect((await save('2027-02-09', 3, 8)).status, 201);
        final overnight = await save(
          '2027-02-09',
          4,
          9,
          starts: '22:00',
          ends: '06:00',
          overnight: true,
        );
        expect(overnight.status, 409);
        expect(overnight.body['error'], 'attendance_period_closed');
        expect((await save(nextDate, 4, 10)).status, 201);

        await owner.execute(
          Sql.named('''
            WITH revision AS (
              SELECT company_id,employee_id,effective_from,payload_ciphertext,created_by
              FROM hr.employee_work_schedule_change
              WHERE company_id=CAST(@company AS uuid)
                AND employee_id=CAST(@employee AS uuid)
                AND effective_from=CAST(@next_date AS date)
              LIMIT 1
            )
            INSERT INTO hr.employee_work_schedule_change(
              company_id,employee_id,id,effective_from,payload_ciphertext,created_by)
            SELECT company_id,employee_id,gen_random_uuid(),effective_from,
              payload_ciphertext,created_by
            FROM revision CROSS JOIN generate_series(1,105)
          '''),
          parameters: {
            'company': firstId,
            'employee': employeeId,
            'next_date': nextDate,
          },
        );
        final spanningReport = await call(
          'GET',
          '$attendance/reports?employee=$employeeId&from=$closedDate&to=$nextDate',
          token: token,
        );
        expect(spanningReport.status, 200);
        expect(spanningReport.body['report']['days'].first, lockedReport);

        final rejected = await save(closedDate, 5, 11, starts: '08:00');
        expect(rejected.status, 409);
        expect(rejected.body['error'], 'attendance_period_closed');
        expect(await closedDay(), lockedReport);

        expect((await periodEvent('reopened', 12)).status, 200);
        expect((await save(closedDate, 5, 11, starts: '08:00')).status, 201);
        expect((await closedDay())['start_time'], '08:00');
      });
      test('one-day holiday schedules preserve the recurring schedule', () async {
        final login = await call(
          'POST',
          '/v1/session',
          body: {'username': user, 'password': secret},
        );
        final token = login.body['token'] as String;
        final approver = lastApproverSession ?? await loginApprover();
        final companyPath = '/v1/companies/$firstId';
        final attendance = '$companyPath/attendance';
        String operation(int serial) =>
            '46500000-0000-4000-a000-${serial.toString().padLeft(12, '0')}';
        final branch = await call(
          'POST',
          '$companyPath/branches',
          token: token,
          body: {
            'code': 'C${suffix.toUpperCase()}',
            'name_ar': 'فرع اختبار التقويم',
            'name_en': 'Synthetic roster branch',
            'name_fr': 'Succursale du calendrier',
          },
          headers: {'x-operation-id': operation(20)},
        );
        expect(branch.status, 201);
        final branchId = branch.body['branch']['id'] as String;
        final employee = await call(
          'POST',
          '$companyPath/employees',
          token: token,
          body: {
            'employee_no': 'DAY${suffix.toUpperCase()}',
            'hire_date': '2020-01-01',
            'branch_id': branchId,
            'personal': {
              'name_ar': 'موظف اختبار دوام العطلة',
              'name_en': 'Synthetic holiday employee',
            },
          },
          headers: {'x-operation-id': operation(1)},
        );
        expect(employee.status, 201);
        final employeeId = employee.body['employee']['id'] as String;
        employeeIds.add(employeeId);
        final schedulePath =
            '$companyPath/employees/$employeeId/work-schedules';
        final recurring = await call(
          'POST',
          schedulePath,
          token: token,
          body: {
            'name': 'Synthetic weekday schedule',
            'type': 'fixed',
            'effective_from': '2028-01-01',
            'weekdays': [1, 2, 3, 4, 5],
            'start_time': '09:00',
            'end_time': '18:00',
            'ends_next_day': false,
          },
          headers: {'x-operation-id': operation(2), 'if-match': '1'},
        );
        expect(recurring.status, 201);

        const holidayDate = '2028-01-15';
        const followingDate = '2028-01-16';
        final holiday = await call(
          'POST',
          '$attendance/holidays',
          token: token,
          body: {
            'holiday_on': holidayDate,
            'name_en': 'Synthetic public reference',
            'holiday_scope': 'public_reference',
            'source_reference': 'Synthetic fixture reference',
            'work_required': false,
          },
          headers: {'x-operation-id': operation(3)},
        );
        expect(holiday.status, 201);

        Future<dynamic> day(String date) async {
          final report = await call(
            'GET',
            '$attendance/reports?employee=$employeeId&from=$date&to=$date',
            token: token,
          );
          expect(report.status, 200);
          return report.body['report']['days'].single;
        }

        expect((await day(holidayDate))['status'], 'day_off');
        final holidayReview = await call(
          'POST',
          '$attendance/holidays/${holiday.body['holiday']['id']}/applicability',
          token: token,
          body: {
            'applicability': 'applicable',
            'work_required': false,
            'reason': 'Synthetic schedule applicability review',
          },
          headers: {'x-operation-id': operation(19)},
        );
        expect(holidayReview.status, 201);

        Future<({int status, dynamic body})> save(
          String date,
          String action,
          int version,
          int serial, {
          bool overnight = false,
          String? start,
          String? end,
        }) => call(
          'POST',
          '$schedulePath/one-day',
          token: token,
          body: {
            'effective_from': date,
            'override_kind': action,
            'reason': 'Synthetic one-day exception',
            if (action == 'work') ...{
              'name': 'Synthetic holiday assignment',
              'type': 'fixed',
              'start_time': start ?? (overnight ? '22:00' : '10:00'),
              'end_time': end ?? (overnight ? '06:00' : '14:00'),
              'ends_next_day': overnight,
            },
          },
          headers: {
            'x-operation-id': operation(serial),
            'if-match': '$version',
          },
        );

        expect((await day(holidayDate))['status'], 'holiday');
        final assigned = await save(holidayDate, 'work', 2, 4);
        expect(assigned.status, 201);
        expect(assigned.body['change']['employee_version'], 3);
        expect((await save(holidayDate, 'work', 2, 4)).body, assigned.body);
        final absent = await day(holidayDate);
        expect(absent['schedule_override_kind'], 'work');
        expect(absent['holiday_work_required'], true);
        expect(absent['status'], 'absence_unjustified');
        expect(absent['required_work_minutes'], 240);
        expect(absent['missing_punches'], 2);

        for (final (serial, time, direction) in [
          (5, '10:00', 'in'),
          (6, '14:00', 'out'),
        ]) {
          final punch = await call(
            'POST',
            '$attendance/punches',
            token: token,
            body: {
              'employee_id': employeeId,
              'occurred_at': '${holidayDate}T$time:00+02:00',
              'direction': direction,
              'reason': 'Synthetic holiday assignment',
            },
            headers: {'x-operation-id': operation(serial)},
          );
          expect(punch.status, 201);
        }
        final worked = await day(holidayDate);
        expect(worked['status'], 'holiday_workday');
        expect(worked['worked_minutes'], 240);
        expect(worked['overtime_reviewable_minutes'], 0);
        expect((await day(followingDate))['status'], 'day_off');

        final roster = '$companyPath/work-schedules/calendar';
        final weekly = await call(
          'GET',
          '$roster?from=2028-01-10&to=$followingDate&branch=$branchId&page_size=1',
          token: token,
        );
        expect(weekly.status, 200);
        final calendar = weekly.body['calendar'];
        expect(calendar['days'], hasLength(7));
        expect(
          calendar['days'][5]['holiday_names']['en'],
          'Synthetic public reference',
        );
        expect(calendar['has_more'], false);
        final rosterEmployee = calendar['employees'].single;
        expect(rosterEmployee['employee_id'], employeeId);
        expect(rosterEmployee['names']['en'], 'Synthetic holiday employee');
        final assignment = rosterEmployee['days'][5];
        expect(assignment['status'], 'holiday_workday');
        expect(assignment['override_kind'], 'work');
        expect(assignment['start_time'], '10:00');
        expect(assignment['end_time'], '14:00');
        expect(assignment.containsKey('worked_minutes'), false);
        expect(rosterEmployee['days'][6]['status'], 'rest');
        final monthly = await call(
          'GET',
          '$roster?from=2028-01-01&to=2028-01-31&branch=$branchId',
          token: token,
        );
        expect(monthly.status, 200);
        expect(monthly.body['calendar']['days'], hasLength(31));
        expect(
          monthly.body['calendar']['employees'].single['days'],
          hasLength(31),
        );
        final pageTwo = await call(
          'GET',
          '$roster?from=2028-01-01&to=2028-01-31&branch=$branchId&page_size=1&page=2',
          token: token,
        );
        expect(pageTwo.body['calendar']['employees'], isEmpty);
        final invalidRoster = await call(
          'GET',
          '$roster?from=2028-01-01&to=2028-03-01',
          token: token,
        );
        expect(invalidRoster.status, 400);
        final unauthenticatedRoster = await call(
          'GET',
          '$roster?from=2028-01-01&to=2028-01-31',
        );
        expect(unauthenticatedRoster.status, 401);
        final otherCompany = (await owner.execute(
          "SELECT id::text FROM hr.company WHERE code='SYNTH_B'",
        )).single.first;
        final forbiddenRoster = await call(
          'GET',
          '/v1/companies/$otherCompany/work-schedules/calendar?from=2028-01-01&to=2028-01-31',
          token: token,
        );
        expect(forbiddenRoster.status, 403);

        final dated = await call('GET', '$schedulePath/one-day', token: token);
        expect(dated.body['changes'].single['weekdays'], [6]);
        final normal = await call('GET', schedulePath, token: token);
        expect(
          normal.body['changes'].single['name'],
          'Synthetic weekday schedule',
        );
        expect((await save(holidayDate, 'inherit', 3, 7)).status, 201);
        final restored = await day(holidayDate);
        expect(restored['status'], 'holiday');
        expect(restored['worked_minutes'], 240);
        expect(restored.containsKey('schedule_override_kind'), false);
        expect((await save('2028-01-17', 'rest', 4, 8)).status, 201);
        expect((await day('2028-01-17'))['status'], 'day_off');
        expect((await day('2028-01-18'))['status'], 'absence_unjustified');

        final period = await call(
          'POST',
          '$attendance/periods',
          token: token,
          body: {'starts_on': followingDate, 'ends_on': followingDate},
          headers: {'x-operation-id': operation(9)},
        );
        expect(period.status, 201);
        final periodId = period.body['period']['id'];
        for (final (serial, event, session) in [
          (10, 'submitted', token),
          (11, 'approved', approver),
          (12, 'closed', token),
        ]) {
          final result = await call(
            'POST',
            '$attendance/periods/$periodId/events',
            token: session,
            body: {'event': event, 'reason': 'Synthetic closure'},
            headers: {'x-operation-id': operation(serial)},
          );
          expect(result.status, 200);
        }
        final blocked = await save(followingDate, 'rest', 5, 13);
        expect(blocked.status, 409);
        expect(blocked.body['error'], 'attendance_period_closed');
        final overnight = await save(
          holidayDate,
          'work',
          5,
          14,
          overnight: true,
        );
        expect(overnight.status, 409);
        expect(overnight.body['error'], 'attendance_period_closed');
        expect((await day(followingDate))['status'], 'day_off');

        final conflictingNight = await save(
          '2028-01-23',
          'work',
          5,
          21,
          overnight: true,
          end: '10:00',
        );
        expect(conflictingNight.status, 409);
        expect(conflictingNight.body, {
          'error': 'work_schedule_overlap',
          'date': '2028-01-24',
          'start_time': '09:00',
          'end_time': '10:00',
        });
        final adjacentNight = await save(
          '2028-01-23',
          'work',
          5,
          22,
          overnight: true,
          end: '09:00',
        );
        expect(adjacentNight.status, 201);
        final earlyOverride = await save(
          '2028-01-24',
          'work',
          6,
          23,
          start: '08:00',
          end: '12:00',
        );
        expect(earlyOverride.status, 409);
        expect(earlyOverride.body['start_time'], '08:00');
        expect(earlyOverride.body['end_time'], '09:00');

        final futureShift = await save(
          '2030-05-20',
          'work',
          6,
          24,
          start: '08:00',
          end: '12:00',
        );
        expect(futureShift.status, 201);
        final recurringConflict = await call(
          'POST',
          schedulePath,
          token: token,
          body: {
            'name': 'Synthetic recurring night shift',
            'type': 'night',
            'effective_from': '2028-01-25',
            'weekdays': [1, 2, 3, 4, 5, 6, 7],
            'start_time': '22:00',
            'end_time': '09:00',
            'ends_next_day': true,
          },
          headers: {'x-operation-id': operation(25), 'if-match': '7'},
        );
        expect(recurringConflict.status, 409);
        expect(recurringConflict.body['date'], '2030-05-20');
        final cycleConflict = await call(
          'POST',
          schedulePath,
          token: token,
          body: {
            'name': 'Synthetic overlapping roster cycle',
            'type': 'rotating',
            'effective_from': '2028-02-07',
            'weekdays': [1, 7],
            'start_time': '09:00',
            'end_time': '17:00',
            'ends_next_day': false,
            'rotation_weeks': [
              {
                'start_time': '09:00',
                'end_time': '17:00',
                'ends_next_day': false,
              },
              {
                'start_time': '22:00',
                'end_time': '10:00',
                'ends_next_day': true,
              },
            ],
          },
          headers: {'x-operation-id': operation(26), 'if-match': '7'},
        );
        expect(cycleConflict.status, 409);
        expect(cycleConflict.body['date'], '2028-02-21');

        // Represent a dated overlap persisted before this validation existed.
        final existingOverlap = await cipher.encrypt(
          {
            'name': 'Synthetic existing overlap',
            'type': 'fixed',
            'weekdays': [7],
            'start_time': '22:00',
            'end_time': '10:00',
            'ends_next_day': true,
          },
          company: firstId!,
          employee: employeeId,
        );
        await owner.execute(
          Sql.named('''
            INSERT INTO hr.employee_work_schedule_change(
              company_id,employee_id,id,effective_from,payload_ciphertext,created_by,
              override_kind,created_at)
            VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),gen_random_uuid(),
              DATE '2028-01-23',@payload,CAST(@actor AS uuid),'work',clock_timestamp())
          '''),
          parameters: {
            'company': firstId,
            'employee': employeeId,
            'payload': existingOverlap,
            'actor': id,
          },
        );
        Future<dynamic> nextShiftCell() async {
          final result = await call(
            'GET',
            '$roster?from=2028-01-24&to=2028-01-24&branch=$branchId',
            token: token,
          );
          expect(result.status, 200);
          return result.body['calendar']['employees'].single['days'].single;
        }

        expect((await nextShiftCell())['conflicts_with'], ['2028-01-23']);
        final unchangedOverlap = await save(
          '2028-01-23',
          'work',
          7,
          27,
          overnight: true,
          end: '10:00',
        );
        expect(unchangedOverlap.status, 201);
        final repairedOverlap = await save(
          '2028-01-23',
          'work',
          8,
          28,
          overnight: true,
          end: '09:00',
        );
        expect(repairedOverlap.status, 201);
        expect((await nextShiftCell())['conflicts_with'], isNull);

        final groupEmployee = await call(
          'POST',
          '$companyPath/employees',
          token: token,
          body: {
            'employee_no': 'GRP${suffix.toUpperCase()}',
            'hire_date': '2020-01-01',
            'branch_id': branchId,
            'personal': {
              'name_ar': 'موظف مجموعة اختبار',
              'name_en': 'Synthetic group employee',
            },
          },
          headers: {'x-operation-id': operation(29)},
        );
        expect(groupEmployee.status, 201);
        final groupEmployeeId = groupEmployee.body['employee']['id'] as String;
        employeeIds.add(groupEmployeeId);
        final groupEmployeeIds = [employeeId, groupEmployeeId]..sort();
        final assignmentPath = '$companyPath/work-schedules/assignments';
        final groupSchedule = {
          'name': 'Synthetic shared day shift',
          'type': 'fixed',
          'weekdays': [1, 2, 3, 4, 5],
          'start_time': '09:00',
          'end_time': '17:00',
          'ends_next_day': false,
        };
        final groupBody = {
          'employee_ids': groupEmployeeIds,
          'effective_from': '2029-01-01',
          ...groupSchedule,
        };
        final assignedGroup = await call(
          'POST',
          assignmentPath,
          token: token,
          body: groupBody,
          headers: {'x-operation-id': operation(30)},
        );
        expect(assignedGroup.status, 201, reason: '${assignedGroup.body}');
        expect(assignedGroup.body['assignment']['assigned_count'], 2);
        expect(
          (assignedGroup.body['assignment']['changes'] as List)
              .map((change) => change['employee_id'])
              .toSet(),
          groupEmployeeIds.toSet(),
        );
        final replayedGroup = await call(
          'POST',
          assignmentPath,
          token: token,
          body: groupBody,
          headers: {'x-operation-id': operation(30)},
        );
        expect(replayedGroup.body, assignedGroup.body);
        for (final id in groupEmployeeIds) {
          final history = await call(
            'GET',
            '$companyPath/employees/$id/work-schedules',
            token: token,
          );
          expect(history.status, 200);
          expect(
            (history.body['changes'] as List).any(
              (change) => change['effective_from'] == '2029-01-01',
            ),
            isTrue,
          );
        }

        final conflictingEmployee = employeeId.compareTo(groupEmployeeId) > 0
            ? employeeId
            : groupEmployeeId;
        if (conflictingEmployee == groupEmployeeId) {
          final encrypted = await cipher.encrypt(
            {
              'name': 'Synthetic earlier overnight assignment',
              'type': 'fixed',
              'weekdays': [7],
              'start_time': '22:00',
              'end_time': '09:00',
              'ends_next_day': true,
            },
            company: firstId!,
            employee: groupEmployeeId,
          );
          await owner.execute(
            Sql.named('''
              INSERT INTO hr.employee_work_schedule_change(
                company_id,employee_id,id,effective_from,payload_ciphertext,created_by,
                override_kind,created_at)
              VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),gen_random_uuid(),
                DATE '2028-01-23',@payload,CAST(@actor AS uuid),'work',clock_timestamp())
            '''),
            parameters: {
              'company': firstId,
              'employee': groupEmployeeId,
              'payload': encrypted,
              'actor': id,
            },
          );
        }
        final versionsBeforeFailure = await owner.execute(
          Sql.named('''
            SELECT id::text,version FROM hr.employee
            WHERE company_id=CAST(@company AS uuid)
              AND id IN (
                SELECT value::uuid
                FROM jsonb_array_elements_text(CAST(@employees AS jsonb))
              )
            ORDER BY id
          '''),
          parameters: {
            'company': firstId,
            'employees': jsonEncode(groupEmployeeIds),
          },
        );
        final failedGroup = await call(
          'POST',
          assignmentPath,
          token: token,
          body: {
            'employee_ids': groupEmployeeIds,
            'effective_from': '2028-01-24',
            'name': 'Synthetic conflicting day shift',
            'type': 'fixed',
            'weekdays': [1, 2, 3, 4, 5, 6, 7],
            'start_time': '08:00',
            'end_time': '12:00',
            'ends_next_day': false,
          },
          headers: {'x-operation-id': operation(31)},
        );
        expect(failedGroup.status, 409);
        expect(failedGroup.body, {
          'error': 'work_schedule_overlap',
          'date': '2028-01-24',
          'start_time': '08:00',
          'end_time': '09:00',
        });
        final versionsAfterFailure = await owner.execute(
          Sql.named('''
            SELECT id::text,version FROM hr.employee
            WHERE company_id=CAST(@company AS uuid)
              AND id IN (
                SELECT value::uuid
                FROM jsonb_array_elements_text(CAST(@employees AS jsonb))
              )
            ORDER BY id
          '''),
          parameters: {
            'company': firstId,
            'employees': jsonEncode(groupEmployeeIds),
          },
        );
        expect(versionsAfterFailure, versionsBeforeFailure);
        for (final id in groupEmployeeIds) {
          final history = await call(
            'GET',
            '$companyPath/employees/$id/work-schedules',
            token: token,
          );
          expect(
            (history.body['changes'] as List).any(
              (change) => change['effective_from'] == '2028-01-24',
            ),
            isFalse,
          );
        }

        final closedVersions = await owner.execute(
          Sql.named('''
            SELECT id::text,version FROM hr.employee
            WHERE company_id=CAST(@company AS uuid)
              AND id IN (
                SELECT value::uuid
                FROM jsonb_array_elements_text(CAST(@employees AS jsonb))
              )
            ORDER BY id
          '''),
          parameters: {
            'company': firstId,
            'employees': jsonEncode(groupEmployeeIds),
          },
        );
        final closedGroup = await call(
          'POST',
          assignmentPath,
          token: token,
          body: {
            'employee_ids': groupEmployeeIds,
            'effective_from': followingDate,
            'name': 'Synthetic closed-period group shift',
            'type': 'fixed',
            'weekdays': [1, 2, 3, 4, 5, 6, 7],
            'start_time': '10:00',
            'end_time': '18:00',
            'ends_next_day': false,
          },
          headers: {'x-operation-id': operation(32)},
        );
        expect(closedGroup.status, 409);
        expect(closedGroup.body['error'], 'attendance_period_closed');
        final versionsAfterClosedGroup = await owner.execute(
          Sql.named('''
            SELECT id::text,version FROM hr.employee
            WHERE company_id=CAST(@company AS uuid)
              AND id IN (
                SELECT value::uuid
                FROM jsonb_array_elements_text(CAST(@employees AS jsonb))
              )
            ORDER BY id
          '''),
          parameters: {
            'company': firstId,
            'employees': jsonEncode(groupEmployeeIds),
          },
        );
        expect(versionsAfterClosedGroup, closedVersions);

        final assignedChanges =
            (assignedGroup.body['assignment']['changes'] as List)
                .cast<Map<String, dynamic>>();
        final employeeVersion =
            assignedChanges.singleWhere(
                  (change) => change['employee_id'] == employeeId,
                )['employee_version']
                as int;
        final nightSchedule = {
          'name': 'Synthetic overnight schedule',
          'type': 'fixed',
          'weekdays': [1, 2, 3, 4, 5],
          'start_time': '22:00',
          'end_time': '06:00',
          'ends_next_day': true,
        };
        final distinctSchedule = await call(
          'POST',
          '$companyPath/employees/$employeeId/work-schedules',
          token: token,
          body: {'effective_from': '2030-01-01', ...nightSchedule},
          headers: {
            'x-operation-id': operation(33),
            'if-match': '$employeeVersion',
          },
        );
        expect(
          distinctSchedule.status,
          201,
          reason: '${distinctSchedule.body}',
        );

        final swapPath = '$companyPath/work-schedules/swaps';
        final swapped = await call(
          'POST',
          swapPath,
          token: token,
          body: {
            'employee_ids': [employeeId, groupEmployeeId],
            'effective_from': '2036-01-07',
          },
          headers: {'x-operation-id': operation(34)},
        );
        expect(swapped.status, 201, reason: '${swapped.body}');
        expect(swapped.body['swap']['swapped_count'], 2);
        final swapChanges = (swapped.body['swap']['changes'] as List)
            .cast<Map<String, dynamic>>();
        expect(swapChanges, hasLength(2));
        final replayedSwap = await call(
          'POST',
          swapPath,
          token: token,
          body: {
            'employee_ids': [groupEmployeeId, employeeId],
            'effective_from': '2036-01-07',
          },
          headers: {'x-operation-id': operation(34)},
        );
        expect(replayedSwap.body, swapped.body);

        Future<Map<String, dynamic>> scheduleAt(String id, String date) async {
          final response = await call(
            'GET',
            '$companyPath/employees/$id/work-schedules',
            token: token,
          );
          expect(response.status, 200);
          return (response.body['changes'] as List)
              .cast<Map<String, dynamic>>()
              .singleWhere((change) => change['effective_from'] == date);
        }

        expect(
          (await scheduleAt(employeeId, '2036-01-07'))['name'],
          'Synthetic shared day shift',
        );
        expect(
          (await scheduleAt(groupEmployeeId, '2036-01-07'))['name'],
          'Synthetic overnight schedule',
        );

        final unassigned = await call(
          'POST',
          '$companyPath/employees',
          token: token,
          body: {
            'employee_no': 'SWP${suffix.toUpperCase()}',
            'hire_date': '2020-01-01',
            'branch_id': branchId,
            'personal': {
              'name_ar': 'موظف بلا دوام',
              'name_en': 'Synthetic unscheduled employee',
            },
          },
          headers: {'x-operation-id': operation(35)},
        );
        expect(unassigned.status, 201);
        final unassignedId = unassigned.body['employee']['id'] as String;
        employeeIds.add(unassignedId);
        final versionsBeforeMissingSchedule = await owner.execute(
          Sql.named('''
            SELECT id::text,version FROM hr.employee
            WHERE company_id=CAST(@company AS uuid)
              AND id IN (CAST(@first AS uuid),CAST(@second AS uuid))
            ORDER BY id
          '''),
          parameters: {
            'company': firstId,
            'first': employeeId,
            'second': unassignedId,
          },
        );
        final missingScheduleSwap = await call(
          'POST',
          swapPath,
          token: token,
          body: {
            'employee_ids': [employeeId, unassignedId],
            'effective_from': '2036-01-07',
          },
          headers: {'x-operation-id': operation(36)},
        );
        expect(missingScheduleSwap.status, 409);
        expect(missingScheduleSwap.body['error'], 'work_schedule_not_assigned');
        final versionsAfterMissingSchedule = await owner.execute(
          Sql.named('''
            SELECT id::text,version FROM hr.employee
            WHERE company_id=CAST(@company AS uuid)
              AND id IN (CAST(@first AS uuid),CAST(@second AS uuid))
            ORDER BY id
          '''),
          parameters: {
            'company': firstId,
            'first': employeeId,
            'second': unassignedId,
          },
        );
        expect(versionsAfterMissingSchedule, versionsBeforeMissingSchedule);

        final firstSwapChange = swapChanges.singleWhere(
          (change) => change['employee_id'] == employeeId,
        );
        final nextRevisionShift = await call(
          'POST',
          '$companyPath/employees/$employeeId/work-schedules',
          token: token,
          body: {
            'effective_from': '2041-01-02',
            'name': 'Synthetic early Wednesday schedule',
            'type': 'fixed',
            'weekdays': [3],
            'start_time': '04:00',
            'end_time': '12:00',
            'ends_next_day': false,
          },
          headers: {
            'x-operation-id': operation(37),
            'if-match': '${firstSwapChange['employee_version']}',
          },
        );
        expect(
          nextRevisionShift.status,
          201,
          reason: '${nextRevisionShift.body}',
        );
        final pairVersionsBeforeConflict = await owner.execute(
          Sql.named('''
            SELECT id::text,version FROM hr.employee
            WHERE company_id=CAST(@company AS uuid)
              AND id IN (CAST(@first AS uuid),CAST(@second AS uuid))
            ORDER BY id
          '''),
          parameters: {
            'company': firstId,
            'first': employeeId,
            'second': groupEmployeeId,
          },
        );
        final conflictingSwap = await call(
          'POST',
          swapPath,
          token: token,
          body: {
            'employee_ids': [employeeId, groupEmployeeId],
            'effective_from': '2041-01-01',
          },
          headers: {'x-operation-id': operation(38)},
        );
        expect(conflictingSwap.status, 409);
        expect(conflictingSwap.body['error'], 'work_schedule_overlap');
        expect(conflictingSwap.body['date'], '2041-01-02');
        expect(conflictingSwap.body['start_time'], '04:00');
        expect(conflictingSwap.body['end_time'], '06:00');
        final pairVersionsAfterConflict = await owner.execute(
          Sql.named('''
            SELECT id::text,version FROM hr.employee
            WHERE company_id=CAST(@company AS uuid)
              AND id IN (CAST(@first AS uuid),CAST(@second AS uuid))
            ORDER BY id
          '''),
          parameters: {
            'company': firstId,
            'first': employeeId,
            'second': groupEmployeeId,
          },
        );
        expect(pairVersionsAfterConflict, pairVersionsBeforeConflict);
        final historyAfterConflict = await call(
          'GET',
          '$companyPath/employees/$employeeId/work-schedules',
          token: token,
        );
        expect(
          (historyAfterConflict.body['changes'] as List).any(
            (change) => change['effective_from'] == '2041-01-01',
          ),
          isFalse,
        );
      });
      test(
        'hourly, daily and commission pay use the closed attendance payroll flow',
        () async {
          final token = await Store(runtime).createSession(id!);
          final approver =
              lastApproverSession ??
              await Store(runtime).createSession(approverId!);
          final companyPath = '/v1/companies/$firstId';
          final attendancePath = '$companyPath/attendance';
          String operation(int serial) =>
              '46600000-0000-4000-a000-${serial.toString().padLeft(12, '0')}';

          final nightWindow = await call(
            'POST',
            '$attendancePath/night-window',
            token: token,
            body: {
              'effective_from': '2029-03-05',
              'start_time': '22:00',
              'end_time': '06:00',
            },
            headers: {'x-operation-id': operation(36)},
          );
          expect(nightWindow.status, 201, reason: '${nightWindow.body}');
          final nightPolicy = await call(
            'POST',
            '$companyPath/payroll/night-shift-allowance-policies',
            token: token,
            body: {
              'effective_from': '2029-03-05',
              'lbp_per_hour': '5.00',
              'usd_per_hour': '3.00',
            },
            headers: {'x-operation-id': operation(37)},
          );
          expect(nightPolicy.status, 201, reason: '${nightPolicy.body}');
          final nightPolicyId = nightPolicy.body['policy']['id'] as String;
          const nssfSource = 'https://www.cnss.gov.lb/regulations/';
          const nssfCodes = ['hourly_base_salary', 'night_shift_allowance'];
          final nssfUsdPolicy = await call(
            'POST',
            '$companyPath/payroll/nssf-deduction-policies',
            token: token,
            body: {
              'effective_from': '2029-03-05',
              'currency': 'USD',
              'employee_rate_basis_points': 1000,
              'employer_rate_basis_points': 500,
              'wage_base_cap': '100.00',
              'eligible_earning_codes': nssfCodes,
              'legal_reference': 'Synthetic reviewed NSSF rule USD',
              'legal_source_url': nssfSource,
              'legal_reviewed_on': '2029-03-04',
            },
            headers: {'x-operation-id': operation(137)},
          );
          expect(nssfUsdPolicy.status, 201, reason: '${nssfUsdPolicy.body}');
          final nssfUsdPolicyId = nssfUsdPolicy.body['policy']['id'] as String;
          final nssfLbpPolicy = await call(
            'POST',
            '$companyPath/payroll/nssf-deduction-policies',
            token: token,
            body: {
              'effective_from': '2029-03-05',
              'currency': 'LBP',
              'employee_rate_basis_points': 1000,
              'employer_rate_basis_points': 300,
              'wage_base_cap': '50.00',
              'eligible_earning_codes': nssfCodes,
              'legal_reference': 'Synthetic reviewed NSSF rule LBP',
              'legal_source_url': nssfSource,
              'legal_reviewed_on': '2029-03-04',
            },
            headers: {'x-operation-id': operation(138)},
          );
          expect(nssfLbpPolicy.status, 201, reason: '${nssfLbpPolicy.body}');
          final nssfLbpPolicyId = nssfLbpPolicy.body['policy']['id'] as String;
          final nssfPolicies = await call(
            'GET',
            '$companyPath/payroll/nssf-deduction-policies',
            token: token,
          );
          expect(nssfPolicies.status, 200);
          expect(nssfPolicies.body['policies'], hasLength(2));
          expect(
            nssfPolicies.body['policies']
                .cast<Map<String, dynamic>>()
                .map((policy) => policy['currency'])
                .toSet(),
            {'USD', 'LBP'},
          );
          expect(
            nssfPolicies.body['policies']
                .cast<Map<String, dynamic>>()
                .singleWhere(
                  (policy) => policy['currency'] == 'USD',
                )['employer_rate_basis_points'],
            500,
          );
          final taxBrackets = [
            {'annual_upper_bound_minor': 600000000, 'rate_basis_points': 200},
            {'annual_upper_bound_minor': 1500000000, 'rate_basis_points': 400},
            {'annual_upper_bound_minor': 3000000000, 'rate_basis_points': 700},
            {'annual_upper_bound_minor': 6000000000, 'rate_basis_points': 1100},
            {
              'annual_upper_bound_minor': 12000000000,
              'rate_basis_points': 1500,
            },
            {'annual_upper_bound_minor': null, 'rate_basis_points': 2000},
          ];
          final taxPolicy = await call(
            'POST',
            '$companyPath/payroll/income-tax-policies',
            token: token,
            body: {
              'effective_from': '2029-03-05',
              'eligible_earning_codes': ['hourly_base_salary', 'commission'],
              'exempt_earning_codes': [
                'daily_base_salary',
                'base_salary',
                'overtime',
                'night_shift_allowance',
                'transport_allowance',
                'food_allowance',
                'housing_allowance',
                'responsibility_allowance',
                'bonus',
                'incentive',
                'custom_earning',
              ],
              'annual_brackets': taxBrackets,
              'annual_personal_deduction_lbp_minor': 750000000,
              'annual_spouse_deduction_lbp_minor': 250000000,
              'annual_child_deduction_lbp_minor': 50000000,
              'daily_deduction_per_worked_day_lbp_minor': 2500000,
              'piecework_rate_basis_points': 300,
              'legal_reference': 'Synthetic reviewed salary tax schedule',
              'legal_source_url':
                  'https://finance.gov.lb/ar-lb/Taxation/Individuals/D-S/Pages/Tax-on-DASS.aspx',
              'legal_reviewed_on': '2029-03-04',
            },
            headers: {'x-operation-id': operation(141)},
          );
          expect(taxPolicy.status, 201, reason: '${taxPolicy.body}');
          expect(taxPolicy.body['policy']['annual_brackets'], taxBrackets);
          expect(taxPolicy.body['policy']['piecework_rate_basis_points'], 300);
          final invalidPieceworkRatePolicy = await call(
            'POST',
            '$companyPath/payroll/income-tax-policies',
            token: token,
            body: {
              'effective_from': '2029-04-01',
              'eligible_earning_codes': ['hourly_base_salary'],
              'exempt_earning_codes': [],
              'annual_brackets': taxBrackets,
              'annual_personal_deduction_lbp_minor': 0,
              'annual_spouse_deduction_lbp_minor': 0,
              'annual_child_deduction_lbp_minor': 0,
              'daily_deduction_per_worked_day_lbp_minor': 0,
              'piecework_rate_basis_points': 10001,
              'legal_reference': 'Synthetic invalid piecework rate',
              'legal_source_url': 'https://finance.gov.lb/',
              'legal_reviewed_on': '2029-03-04',
            },
            headers: {'x-operation-id': operation(143)},
          );
          expect(invalidPieceworkRatePolicy.status, 400);
          expect(
            taxPolicy.body['policy']['exempt_earning_codes'],
            contains('custom_earning'),
          );
          final listedTaxPolicies = await call(
            'GET',
            '$companyPath/payroll/income-tax-policies',
            token: token,
          );
          expect(listedTaxPolicies.status, 200);
          expect(listedTaxPolicies.body['policies'], hasLength(1));
          final invalidTaxPolicy = await call(
            'POST',
            '$companyPath/payroll/income-tax-policies',
            token: token,
            body: {
              'effective_from': '2029-04-01',
              'eligible_earning_codes': ['hourly_base_salary'],
              'exempt_earning_codes': [],
              'annual_brackets': [
                {'annual_upper_bound_minor': null, 'rate_basis_points': 10001},
              ],
              'annual_personal_deduction_lbp_minor': 0,
              'annual_spouse_deduction_lbp_minor': 0,
              'annual_child_deduction_lbp_minor': 0,
              'daily_deduction_per_worked_day_lbp_minor': 0,
              'legal_reference': 'Synthetic invalid schedule',
              'legal_source_url': 'https://finance.gov.lb/',
              'legal_reviewed_on': '2029-03-04',
            },
            headers: {'x-operation-id': operation(142)},
          );
          expect(invalidTaxPolicy.status, 400);
          final fxRate = await call(
            'POST',
            '$companyPath/payroll/income-tax-fx-rates',
            token: token,
            body: {
              'tax_month': '2029-03-01',
              'currency': 'USD',
              'lbp_per_currency_unit_numerator': '89500',
              'lbp_per_currency_unit_denominator': '1',
              'rate_source_reference': 'Synthetic BDL monthly rate',
              'rate_source_url': 'https://www.bdl.gov.lb/',
              'reviewed_on': '2029-03-05',
            },
            headers: {'x-operation-id': operation(143)},
          );
          expect(fxRate.status, 201, reason: '${fxRate.body}');
          final listedFxRates = await call(
            'GET',
            '$companyPath/payroll/income-tax-fx-rates?tax_month=2029-03-01',
            token: token,
          );
          expect(listedFxRates.status, 200);
          expect(listedFxRates.body['rates'], hasLength(1));
          expect(listedFxRates.body['rates'].single['currency'], 'USD');
          final nightPolicyHistory = await call(
            'GET',
            '$companyPath/payroll/night-shift-allowance-policies',
            token: token,
          );
          expect(nightPolicyHistory.status, 200);
          expect(
            nightPolicyHistory.body['policies'].single['id'],
            nightPolicyId,
          );

          final employee = await call(
            'POST',
            '$companyPath/employees',
            token: token,
            body: {
              'employee_no': 'HOUR${suffix.toUpperCase()}',
              'hire_date': '2029-03-05',
              'personal': {
                'name_ar': 'موظف راتبه بالساعة',
                'income_tax_method': 'daily_paid_hourly',
                'income_tax_primary_employer': true,
                'income_tax_dependent_spouse': false,
                'income_tax_eligible_children': 0,
                'income_tax_opening_as_of': '2029-02-28',
                'income_tax_opening_taxable_income_lbp': '0',
                'income_tax_opening_withheld_lbp': '0',
                'income_tax_opening_daily_work_days': 0,
              },
            },
            headers: {'x-operation-id': operation(1)},
          );
          expect(employee.status, 201, reason: '${employee.body}');
          final employeeId = employee.body['employee']['id'] as String;
          employeeIds.add(employeeId);
          final schedule = await call(
            'POST',
            '$companyPath/employees/$employeeId/work-schedules',
            token: token,
            body: {
              'effective_from': '2029-03-05',
              'name': 'Synthetic hourly Monday shift',
              'type': 'fixed',
              'weekdays': [1],
              'start_time': '09:00',
              'end_time': '17:00',
              'ends_next_day': false,
              'overtime_multipliers': {
                'workday': '1.5',
                'company_holiday': '2',
              },
            },
            headers: {'x-operation-id': operation(2), 'if-match': '1'},
          );
          expect(schedule.status, 201, reason: '${schedule.body}');
          final payrollCompanyHoliday = await call(
            'POST',
            '$attendancePath/holidays',
            token: token,
            body: {
              'holiday_on': '2029-03-07',
              'name_ar': 'عطلة شركة اختبارية',
              'name_en': 'Synthetic payroll company holiday',
              'name_fr': 'Jour férié synthétique de paie',
              'work_required': false,
            },
            headers: {'x-operation-id': operation(33)},
          );
          expect(
            payrollCompanyHoliday.status,
            201,
            reason: '${payrollCompanyHoliday.body}',
          );

          final dailyEmployee = await call(
            'POST',
            '$companyPath/employees',
            token: token,
            body: {
              'employee_no': 'DAYRATE${suffix.toUpperCase()}',
              'hire_date': '2029-03-05',
              'personal': {'name_ar': 'موظف راتبه باليومية'},
            },
            headers: {'x-operation-id': operation(13)},
          );
          expect(dailyEmployee.status, 201, reason: '${dailyEmployee.body}');
          final dailyEmployeeId =
              dailyEmployee.body['employee']['id'] as String;
          employeeIds.add(dailyEmployeeId);
          final dailySchedule = await call(
            'POST',
            '$companyPath/employees/$dailyEmployeeId/work-schedules',
            token: token,
            body: {
              'effective_from': '2029-03-05',
              'name': 'Synthetic daily Monday shift',
              'type': 'fixed',
              'weekdays': [1],
              'start_time': '09:00',
              'end_time': '17:00',
              'ends_next_day': false,
              'overtime_multipliers': {'workday': '1.5'},
            },
            headers: {'x-operation-id': operation(14), 'if-match': '1'},
          );
          expect(dailySchedule.status, 201, reason: '${dailySchedule.body}');

          final commissionEmployee = await call(
            'POST',
            '$companyPath/employees',
            token: token,
            body: {
              'employee_no': 'COMRATE${suffix.toUpperCase()}',
              'hire_date': '2029-03-05',
              'personal': {
                'name_ar': 'موظف راتبه بالعمولة',
                'income_tax_method': 'progressive',
                'income_tax_primary_employer': true,
                'income_tax_dependent_spouse': false,
                'income_tax_eligible_children': 0,
                'income_tax_opening_as_of': '2029-02-28',
                'income_tax_opening_taxable_income_lbp': '0',
                'income_tax_opening_withheld_lbp': '0',
                'income_tax_opening_daily_work_days': 0,
              },
            },
            headers: {'x-operation-id': operation(20)},
          );
          expect(
            commissionEmployee.status,
            201,
            reason: '${commissionEmployee.body}',
          );
          final commissionEmployeeId =
              commissionEmployee.body['employee']['id'] as String;
          employeeIds.add(commissionEmployeeId);
          final commissionSchedule = await call(
            'POST',
            '$companyPath/employees/$commissionEmployeeId/work-schedules',
            token: token,
            body: {
              'effective_from': '2029-03-05',
              'name': 'Synthetic commission Monday shift',
              'type': 'fixed',
              'weekdays': [1],
              'start_time': '09:00',
              'end_time': '17:00',
              'ends_next_day': false,
            },
            headers: {'x-operation-id': operation(21), 'if-match': '1'},
          );
          expect(
            commissionSchedule.status,
            201,
            reason: '${commissionSchedule.body}',
          );

          final nightEmployee = await call(
            'POST',
            '$companyPath/employees',
            token: token,
            body: {
              'employee_no': 'NIGHT${suffix.toUpperCase()}',
              'hire_date': '2029-03-05',
              'personal': {
                'name_ar': 'موظف شفت ليلي',
                'nssf_number': 'SYNTH-NSSF-NIGHT',
                'nssf_registration_date': '2029-03-05',
                'income_tax_method': 'progressive',
                'income_tax_primary_employer': true,
                'income_tax_dependent_spouse': false,
                'income_tax_eligible_children': 0,
                'income_tax_opening_as_of': '2029-02-28',
                'income_tax_opening_taxable_income_lbp': '0',
                'income_tax_opening_withheld_lbp': '0',
                'income_tax_opening_daily_work_days': 0,
              },
            },
            headers: {'x-operation-id': operation(38)},
          );
          expect(nightEmployee.status, 201, reason: '${nightEmployee.body}');
          final nightEmployeeId =
              nightEmployee.body['employee']['id'] as String;
          employeeIds.add(nightEmployeeId);
          final nightSchedule = await call(
            'POST',
            '$companyPath/employees/$nightEmployeeId/work-schedules',
            token: token,
            body: {
              'effective_from': '2029-03-05',
              'name': 'Synthetic night allowance shift',
              'type': 'night',
              'weekdays': [1],
              'start_time': '22:00',
              'end_time': '06:00',
              'ends_next_day': true,
            },
            headers: {'x-operation-id': operation(39), 'if-match': '1'},
          );
          expect(nightSchedule.status, 201, reason: '${nightSchedule.body}');

          final monthlyEmployee = await call(
            'POST',
            '$companyPath/employees',
            token: token,
            body: {
              'employee_no': 'MONTH${suffix.toUpperCase()}',
              'hire_date': '2029-03-01',
              'personal': {
                'name_ar': 'موظف راتبه الشهري الجزئي',
                'income_tax_method': 'progressive',
                'income_tax_primary_employer': true,
                'income_tax_dependent_spouse': false,
                'income_tax_eligible_children': 0,
                'income_tax_opening_as_of': '2029-02-28',
                'income_tax_opening_taxable_income_lbp': '0',
                'income_tax_opening_withheld_lbp': '0',
                'income_tax_opening_daily_work_days': 0,
              },
            },
            headers: {'x-operation-id': operation(43)},
          );
          expect(
            monthlyEmployee.status,
            201,
            reason: '${monthlyEmployee.body}',
          );
          final monthlyEmployeeId =
              monthlyEmployee.body['employee']['id'] as String;
          employeeIds.add(monthlyEmployeeId);
          final monthlySchedule = await call(
            'POST',
            '$companyPath/employees/$monthlyEmployeeId/work-schedules',
            token: token,
            body: {
              'effective_from': '2029-03-01',
              'name': 'Synthetic Monday to Friday monthly schedule',
              'type': 'fixed',
              'weekdays': [1, 2, 3, 4, 5],
              'start_time': '09:00',
              'end_time': '17:00',
              'ends_next_day': false,
            },
            headers: {'x-operation-id': operation(44), 'if-match': '1'},
          );
          expect(
            monthlySchedule.status,
            201,
            reason: '${monthlySchedule.body}',
          );

          const contractId = '46600000-0000-4000-a000-000000000099';
          final encryptedContract = await cipher.encrypt(
            {
              'position_title': 'Synthetic hourly worker',
              'salary_amount': '15.00',
              'salary_currency': 'USD',
              'pay_frequency': 'hourly',
              'allowances': [],
            },
            company: firstId!,
            employee: employeeId,
          );
          await owner.execute(
            Sql.named('''
            INSERT INTO hr.employee_contract(id,company_id,employee_id,
              contract_type,starts_on,ends_on,status,payload_ciphertext,created_by)
            VALUES(CAST(@contract AS uuid),CAST(@company AS uuid),
              CAST(@employee AS uuid),'open_ended','2029-03-05',NULL,'signed',
              @payload,CAST(@actor AS uuid))
          '''),
            parameters: {
              'contract': contractId,
              'company': firstId,
              'employee': employeeId,
              'payload': encryptedContract,
              'actor': id,
            },
          );

          const monthlyContractId = '46600000-0000-4000-a000-000000000112';
          final encryptedMonthlyContract = await cipher.encrypt(
            {
              'position_title': 'Synthetic monthly partial-period worker',
              'salary_amount': '3100.00',
              'salary_currency': 'USD',
              'pay_frequency': 'monthly',
              'allowances': [
                {'name': 'Synthetic transport', 'amount': '75.00'},
              ],
            },
            company: firstId!,
            employee: monthlyEmployeeId,
          );
          await owner.execute(
            Sql.named('''
            INSERT INTO hr.employee_contract(id,company_id,employee_id,
              contract_type,starts_on,ends_on,status,payload_ciphertext,created_by)
            VALUES(CAST(@contract AS uuid),CAST(@company AS uuid),
              CAST(@employee AS uuid),'fixed_term','2029-03-16','2029-04-15',
              'signed',@payload,CAST(@actor AS uuid))
          '''),
            parameters: {
              'contract': monthlyContractId,
              'company': firstId,
              'employee': monthlyEmployeeId,
              'payload': encryptedMonthlyContract,
              'actor': id,
            },
          );
          const nightContractId = '46600000-0000-4000-a000-000000000094';
          final encryptedNightContract = await cipher.encrypt(
            {
              'position_title': 'Synthetic night allowance worker',
              'salary_amount': '20.00',
              'salary_currency': 'USD',
              'pay_frequency': 'hourly',
              'allowances': [],
            },
            company: firstId!,
            employee: nightEmployeeId,
          );
          await owner.execute(
            Sql.named('''
            INSERT INTO hr.employee_contract(id,company_id,employee_id,
              contract_type,starts_on,ends_on,status,payload_ciphertext,created_by)
            VALUES(CAST(@contract AS uuid),CAST(@company AS uuid),
              CAST(@employee AS uuid),'open_ended','2029-03-05',NULL,'signed',
              @payload,CAST(@actor AS uuid))
          '''),
            parameters: {
              'contract': nightContractId,
              'company': firstId,
              'employee': nightEmployeeId,
              'payload': encryptedNightContract,
              'actor': id,
            },
          );
          final encryptedMixedCurrencyCompensation = await cipher.encrypt(
            {
              'pay_basis': 'hourly',
              'transport_basis': 'per_workday',
              'food_basis': 'per_workday',
              'housing_basis': 'per_workday',
              'responsibility_basis': 'per_workday',
              'base_lbp': 2.50,
              'base_usd': 15.00,
              'transport_lbp': 0,
              'transport_usd': 12.00,
              'food_lbp': 0,
              'food_usd': 4.00,
              'housing_lbp': 0,
              'housing_usd': 9.00,
              'responsibility_lbp': 0,
              'responsibility_usd': 15.00,
            },
            company: firstId!,
            employee: employeeId,
          );
          final mixedCurrencyCompensation = await owner.execute(
            Sql.named('''
              INSERT INTO hr.employee_compensation(company_id,employee_id,
                effective_from,revision,payload_ciphertext,created_by)
              VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),
                '2029-03-05',1,@payload,CAST(@actor AS uuid))
              RETURNING id::text
            '''),
            parameters: {
              'company': firstId,
              'employee': employeeId,
              'payload': encryptedMixedCurrencyCompensation,
              'actor': id,
            },
          );
          final mixedCurrencyCompensationId =
              mixedCurrencyCompensation.single[0] as String;

          const commissionContractId = '46600000-0000-4000-a000-000000000097';
          final encryptedCommissionContract = await cipher.encrypt(
            {
              'position_title': 'Synthetic commission worker',
              'salary_amount': null,
              'salary_currency': null,
              'pay_frequency': 'commission',
              'allowances': [],
            },
            company: firstId!,
            employee: commissionEmployeeId,
          );
          await owner.execute(
            Sql.named('''
            INSERT INTO hr.employee_contract(id,company_id,employee_id,
              contract_type,starts_on,ends_on,status,payload_ciphertext,created_by)
            VALUES(CAST(@contract AS uuid),CAST(@company AS uuid),
              CAST(@employee AS uuid),'open_ended','2029-03-05',NULL,'signed',
              @payload,CAST(@actor AS uuid))
          '''),
            parameters: {
              'contract': commissionContractId,
              'company': firstId,
              'employee': commissionEmployeeId,
              'payload': encryptedCommissionContract,
              'actor': id,
            },
          );

          final missingCommissionEmployee = await call(
            'POST',
            '$companyPath/employees',
            token: token,
            body: {
              'employee_no': 'COMEMPTY${suffix.toUpperCase()}',
              'hire_date': '2029-03-05',
              'personal': {'name_ar': 'موظف بلا عمولة لهذه الفترة'},
            },
            headers: {'x-operation-id': operation(23)},
          );
          expect(missingCommissionEmployee.status, 201);
          final missingCommissionEmployeeId =
              missingCommissionEmployee.body['employee']['id'] as String;
          employeeIds.add(missingCommissionEmployeeId);
          const missingCommissionContractId =
              '46600000-0000-4000-a000-000000000096';
          final encryptedMissingCommissionContract = await cipher.encrypt(
            {
              'position_title':
                  'Synthetic commission-only seller without sales',
              'salary_amount': null,
              'salary_currency': null,
              'pay_frequency': 'commission',
              'allowances': [],
            },
            company: firstId!,
            employee: missingCommissionEmployeeId,
          );
          await owner.execute(
            Sql.named('''
            INSERT INTO hr.employee_contract(id,company_id,employee_id,
              contract_type,starts_on,ends_on,status,payload_ciphertext,created_by)
            VALUES(CAST(@contract AS uuid),CAST(@company AS uuid),
              CAST(@employee AS uuid),'open_ended','2029-03-05',NULL,'signed',
              @payload,CAST(@actor AS uuid))
          '''),
            parameters: {
              'contract': missingCommissionContractId,
              'company': firstId,
              'employee': missingCommissionEmployeeId,
              'payload': encryptedMissingCommissionContract,
              'actor': id,
            },
          );

          final midPeriodEmployee = await call(
            'POST',
            '$companyPath/employees',
            token: token,
            body: {
              'employee_no': 'MIDCOMP${suffix.toUpperCase()}',
              'hire_date': '2029-03-05',
              'personal': {'name_ar': 'موظف يتغير راتبه بمنتصف الفترة'},
            },
            headers: {'x-operation-id': operation(24)},
          );
          expect(midPeriodEmployee.status, 201);
          final midPeriodEmployeeId =
              midPeriodEmployee.body['employee']['id'] as String;
          employeeIds.add(midPeriodEmployeeId);
          final midPeriodContractPayload = await cipher.encrypt(
            {
              'position_title': 'Synthetic monthly employee',
              'salary_amount': '1000.00',
              'salary_currency': 'USD',
              'pay_frequency': 'monthly',
              'allowances': [],
            },
            company: firstId!,
            employee: midPeriodEmployeeId,
          );
          await owner.execute(
            Sql.named('''
              INSERT INTO hr.employee_contract(id,company_id,employee_id,
                contract_type,starts_on,ends_on,status,payload_ciphertext,created_by)
              VALUES('46600000-0000-4000-a000-000000000095',
                CAST(@company AS uuid),CAST(@employee AS uuid),'open_ended',
                '2029-03-05',NULL,'signed',@payload,CAST(@actor AS uuid))
            '''),
            parameters: {
              'company': firstId,
              'employee': midPeriodEmployeeId,
              'payload': midPeriodContractPayload,
              'actor': id,
            },
          );
          for (final (effective, usd) in [
            ('2029-03-05', 1000.00),
            ('2029-03-08', 1200.00),
          ]) {
            final payload = await cipher.encrypt(
              {
                'pay_basis': 'monthly',
                'base_lbp': 89000000,
                'base_usd': usd,
                'transport_lbp': 0,
                'transport_usd': 0,
              },
              company: firstId!,
              employee: midPeriodEmployeeId,
            );
            await owner.execute(
              Sql.named('''
                INSERT INTO hr.employee_compensation(company_id,employee_id,
                  effective_from,revision,payload_ciphertext,created_by)
                VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),
                  CAST(@effective AS date),1,@payload,CAST(@actor AS uuid))
              '''),
              parameters: {
                'company': firstId,
                'employee': midPeriodEmployeeId,
                'effective': effective,
                'payload': payload,
                'actor': id,
              },
            );
          }

          const dailyContractId = '46600000-0000-4000-a000-000000000098';
          final encryptedDailyContract = await cipher.encrypt(
            {
              'position_title': 'Synthetic daily worker',
              'salary_amount': '50.00',
              'salary_currency': 'USD',
              'pay_frequency': 'daily',
              'allowances': [],
            },
            company: firstId!,
            employee: dailyEmployeeId,
          );
          await owner.execute(
            Sql.named('''
            INSERT INTO hr.employee_contract(id,company_id,employee_id,
              contract_type,starts_on,ends_on,status,payload_ciphertext,created_by)
            VALUES(CAST(@contract AS uuid),CAST(@company AS uuid),
              CAST(@employee AS uuid),'open_ended','2029-03-05',NULL,'signed',
              @payload,CAST(@actor AS uuid))
          '''),
            parameters: {
              'contract': dailyContractId,
              'company': firstId,
              'employee': dailyEmployeeId,
              'payload': encryptedDailyContract,
              'actor': id,
            },
          );

          final attendancePeriod = await call(
            'POST',
            '$attendancePath/periods',
            token: token,
            body: {'starts_on': '2029-03-05', 'ends_on': '2029-03-11'},
            headers: {'x-operation-id': operation(3)},
          );
          expect(attendancePeriod.status, 201);
          final attendancePeriodId =
              attendancePeriod.body['period']['id'] as String;
          for (final (serial, occurredAt, direction) in [
            (4, '2029-03-05T09:00:00+02:00', 'in'),
            (5, '2029-03-05T18:00:00+02:00', 'out'),
            (15, '2029-03-05T09:00:00+02:00', 'in'),
            (16, '2029-03-05T18:00:00+02:00', 'out'),
            (17, '2029-03-05T09:00:00+02:00', 'in'),
            (18, '2029-03-05T17:00:00+02:00', 'out'),
            (31, '2029-03-07T09:00:00+02:00', 'in'),
            (32, '2029-03-07T10:00:00+02:00', 'out'),
          ]) {
            final targetEmployee = serial < 15
                ? employeeId
                : serial < 17
                ? dailyEmployeeId
                : serial < 31
                ? commissionEmployeeId
                : employeeId;
            final punch = await call(
              'POST',
              '$attendancePath/punches',
              token: token,
              body: {
                'employee_id': targetEmployee,
                'occurred_at': occurredAt,
                'direction': direction,
                'reason': 'Synthetic payroll attendance',
              },
              headers: {'x-operation-id': operation(serial)},
            );
            expect(punch.status, 201, reason: '${punch.body}');
          }
          for (final (serial, occurredAt, direction) in [
            (40, '2029-03-05T22:00:00+02:00', 'in'),
            (41, '2029-03-06T06:00:00+02:00', 'out'),
          ]) {
            final punch = await call(
              'POST',
              '$attendancePath/punches',
              token: token,
              body: {
                'employee_id': nightEmployeeId,
                'occurred_at': occurredAt,
                'direction': direction,
                'reason': 'Synthetic night shift allowance attendance',
              },
              headers: {'x-operation-id': operation(serial)},
            );
            expect(punch.status, 201, reason: '${punch.body}');
          }
          final payrollOvertimeRequest = await call(
            'POST',
            '$attendancePath/overtime',
            token: token,
            body: {
              'employee_id': employeeId,
              'work_date': '2029-03-05',
              'requested_minutes': 60,
              'reason': 'Synthetic approved payroll overtime',
            },
            headers: {'x-operation-id': operation(27)},
          );
          expect(
            payrollOvertimeRequest.status,
            201,
            reason: '${payrollOvertimeRequest.body}',
          );
          final payrollOvertimeId =
              payrollOvertimeRequest.body['request']['id'] as String;
          final payrollOvertimeApproval = await call(
            'POST',
            '$attendancePath/overtime/$payrollOvertimeId/decision',
            token: approver,
            body: {
              'decision': 'approved',
              'approved_minutes': 60,
              'reason': 'Synthetic payroll overtime approved',
            },
            headers: {'x-operation-id': operation(28)},
          );
          expect(
            payrollOvertimeApproval.status,
            200,
            reason: '${payrollOvertimeApproval.body}',
          );
          final dailyOvertimeRequest = await call(
            'POST',
            '$attendancePath/overtime',
            token: token,
            body: {
              'employee_id': dailyEmployeeId,
              'work_date': '2029-03-05',
              'requested_minutes': 60,
              'reason': 'Synthetic approved daily overtime',
            },
            headers: {'x-operation-id': operation(29)},
          );
          expect(dailyOvertimeRequest.status, 201);
          final dailyOvertimeId =
              dailyOvertimeRequest.body['request']['id'] as String;
          final dailyOvertimeApproval = await call(
            'POST',
            '$attendancePath/overtime/$dailyOvertimeId/decision',
            token: approver,
            body: {
              'decision': 'approved',
              'approved_minutes': 60,
              'reason': 'Synthetic daily overtime approved',
            },
            headers: {'x-operation-id': operation(30)},
          );
          expect(dailyOvertimeApproval.status, 200);
          final companyHolidayOvertimeRequest = await call(
            'POST',
            '$attendancePath/overtime',
            token: token,
            body: {
              'employee_id': employeeId,
              'work_date': '2029-03-07',
              'requested_minutes': 60,
              'reason': 'Synthetic approved company-holiday overtime',
            },
            headers: {'x-operation-id': operation(34)},
          );
          expect(companyHolidayOvertimeRequest.status, 201);
          final companyHolidayOvertimeId =
              companyHolidayOvertimeRequest.body['request']['id'] as String;
          final companyHolidayOvertimeApproval = await call(
            'POST',
            '$attendancePath/overtime/$companyHolidayOvertimeId/decision',
            token: approver,
            body: {
              'decision': 'approved',
              'approved_minutes': 60,
              'reason': 'Synthetic company-holiday overtime approved',
            },
            headers: {'x-operation-id': operation(35)},
          );
          expect(companyHolidayOvertimeApproval.status, 200);
          for (final (serial, event, session) in [
            (6, 'submitted', token),
            (7, 'approved', approver),
            (8, 'closed', token),
          ]) {
            final transition = await call(
              'POST',
              '$attendancePath/periods/$attendancePeriodId/events',
              token: session,
              body: {
                'event': event,
                'reason': 'Synthetic hourly payroll review',
              },
              headers: {'x-operation-id': operation(serial)},
            );
            expect(transition.status, 200, reason: '${transition.body}');
          }
          final monthlyAttendancePeriod = await call(
            'POST',
            '$attendancePath/periods',
            token: token,
            body: {'starts_on': '2029-04-01', 'ends_on': '2029-04-30'},
            headers: {'x-operation-id': operation(149)},
          );
          expect(
            monthlyAttendancePeriod.status,
            201,
            reason: '${monthlyAttendancePeriod.body}',
          );
          final monthlyAttendancePeriodId =
              monthlyAttendancePeriod.body['period']['id'] as String;
          for (final (serial, event, session) in [
            (153, 'submitted', token),
            (154, 'approved', approver),
            (155, 'closed', token),
          ]) {
            final transition = await call(
              'POST',
              '$attendancePath/periods/$monthlyAttendancePeriodId/events',
              token: session,
              body: {
                'event': event,
                'reason': 'Synthetic monthly partial salary review',
              },
              headers: {'x-operation-id': operation(serial)},
            );
            expect(transition.status, 200, reason: '${transition.body}');
          }
          final verifiedAttendance = await call(
            'GET',
            '$attendancePath/reports?employee=$employeeId&from=2029-03-05&to=2029-03-05',
            token: token,
          );
          expect(verifiedAttendance.status, 200);
          expect(
            verifiedAttendance.body['report']['totals']['worked_minutes'],
            540,
            reason: '${verifiedAttendance.body}',
          );
          expect(
            verifiedAttendance
                .body['report']['totals']['overtime_candidate_minutes'],
            60,
            reason: '${verifiedAttendance.body}',
          );
          final verifiedDailyAttendance = await call(
            'GET',
            '$attendancePath/reports?employee=$dailyEmployeeId&from=2029-03-05&to=2029-03-05',
            token: token,
          );
          expect(verifiedDailyAttendance.status, 200);
          expect(
            verifiedDailyAttendance.body['report']['totals']['worked_minutes'],
            540,
            reason: '${verifiedDailyAttendance.body}',
          );
          expect(
            verifiedDailyAttendance
                .body['report']['totals']['overtime_candidate_minutes'],
            60,
            reason: '${verifiedDailyAttendance.body}',
          );

          final payrollPeriod = await call(
            'POST',
            '$companyPath/payroll/periods',
            token: token,
            body: {
              'name': 'Synthetic weekly payroll period',
              'frequency': 'weekly',
              'starts_on': '2029-03-05',
              'ends_on': '2029-03-11',
            },
            headers: {'x-operation-id': operation(9)},
          );
          expect(payrollPeriod.status, 201, reason: '${payrollPeriod.body}');
          expect(
            payrollPeriod.body['period']['salary_proration_basis'],
            isNull,
          );
          final payrollPeriodId = payrollPeriod.body['period']['id'] as String;
          final run = await call(
            'POST',
            '$companyPath/payroll/periods/$payrollPeriodId/runs',
            token: token,
            headers: {'x-operation-id': operation(10)},
          );
          expect(run.status, 201, reason: '${run.body}');
          final runId = run.body['run']['id'] as String;
          final attendanceImport = await call(
            'POST',
            '$companyPath/payroll/periods/$payrollPeriodId/runs/$runId/attendance',
            token: token,
            headers: {'x-operation-id': operation(11)},
          );
          expect(
            attendanceImport.status,
            200,
            reason: '${attendanceImport.body}',
          );
          final commissionImport = await call(
            'POST',
            '$companyPath/payroll/periods/$payrollPeriodId/runs/$runId/commissions',
            token: token,
            body: {
              'commissions': [
                {
                  'employee_id': employeeId,
                  'currency': 'USD',
                  'amount_minor': '1500',
                  'external_reference': 'SYN-MIXED-${suffix.toUpperCase()}',
                },
                {
                  'employee_id': commissionEmployeeId,
                  'currency': 'USD',
                  'amount_minor': '7250',
                  'external_reference':
                      'SYN-COMMISSION-${suffix.toUpperCase()}',
                },
              ],
            },
            headers: {'x-operation-id': operation(22)},
          );
          expect(
            commissionImport.status,
            200,
            reason: '${commissionImport.body}',
          );
          final bonusImport = await call(
            'POST',
            '$companyPath/payroll/periods/$payrollPeriodId/runs/$runId/bonuses',
            token: token,
            body: {
              'bonuses': [
                {
                  'employee_id': employeeId,
                  'currency': 'USD',
                  'amount_minor': '10000',
                  'reason': 'Synthetic annual performance bonus',
                },
              ],
            },
            headers: {'x-operation-id': operation(100)},
          );
          expect(bonusImport.status, 200, reason: '${bonusImport.body}');
          expect(bonusImport.body['import']['count'], 1);
          final incentiveImport = await call(
            'POST',
            '$companyPath/payroll/periods/$payrollPeriodId/runs/$runId/incentives',
            token: token,
            body: {
              'incentives': [
                {
                  'employee_id': employeeId,
                  'currency': 'USD',
                  'amount_minor': '3200',
                  'reason': 'Synthetic quarterly target incentive',
                },
              ],
            },
            headers: {'x-operation-id': operation(101)},
          );
          expect(
            incentiveImport.status,
            200,
            reason: '${incentiveImport.body}',
          );
          expect(incentiveImport.body['import']['count'], 1);
          final customEarningImport = await call(
            'POST',
            '$companyPath/payroll/periods/$payrollPeriodId/runs/$runId/custom-earnings',
            token: token,
            body: {
              'earnings': [
                {
                  'employee_id': employeeId,
                  'earning_name': 'Transport Top-up',
                  'currency': 'USD',
                  'amount_minor': '5600',
                  'reason': 'Synthetic approved transport top-up',
                },
              ],
            },
            headers: {'x-operation-id': operation(102)},
          );
          expect(
            customEarningImport.status,
            200,
            reason: '${customEarningImport.body}',
          );
          expect(customEarningImport.body['import']['count'], 1);
          final invalidLegalDeduction = await call(
            'POST',
            '$companyPath/payroll/periods/$payrollPeriodId/runs/$runId/approved-legal-deductions',
            token: token,
            body: {
              'deductions': [
                {
                  'employee_id': employeeId,
                  'deduction_name': 'Synthetic court order',
                  'currency': 'USD',
                  'amount_minor': '2500',
                  'reason': 'Synthetic test reason',
                  'legal_basis': 'Synthetic test legal basis',
                  'approval_reference': '',
                  'legal_source_url': 'https://www.labor.gov.lb/test.pdf',
                  'legal_reviewed_on': '2029-03-01',
                },
              ],
            },
            headers: {'x-operation-id': operation(103)},
          );
          expect(invalidLegalDeduction.status, 400);
          final legalDeductionImport = await call(
            'POST',
            '$companyPath/payroll/periods/$payrollPeriodId/runs/$runId/approved-legal-deductions',
            token: token,
            body: {
              'deductions': [
                {
                  'employee_id': employeeId,
                  'deduction_name': 'Synthetic court order',
                  'currency': 'USD',
                  'amount_minor': '2500',
                  'reason': 'Synthetic approved monthly amount',
                  'legal_basis': 'Synthetic test authority',
                  'approval_reference': 'SYN-ORDER-${suffix.toUpperCase()}',
                  'legal_source_url': 'https://www.labor.gov.lb/test.pdf',
                  'legal_reviewed_on': '2029-03-01',
                },
              ],
            },
            headers: {'x-operation-id': operation(104)},
          );
          expect(
            legalDeductionImport.status,
            200,
            reason: '${legalDeductionImport.body}',
          );
          expect(legalDeductionImport.body['import']['count'], 1);
          final customDeductionImport = await call(
            'POST',
            '$companyPath/payroll/periods/$payrollPeriodId/runs/$runId/custom-deductions',
            token: token,
            body: {
              'deductions': [
                {
                  'employee_id': employeeId,
                  'deduction_name': 'Synthetic uniform deduction',
                  'currency': 'USD',
                  'amount_minor': '1250',
                  'reason': 'Synthetic uniform issued with employee agreement',
                  'approval_reference': 'SYN-CONSENT-${suffix.toUpperCase()}',
                },
              ],
            },
            headers: {'x-operation-id': operation(105)},
          );
          expect(
            customDeductionImport.status,
            200,
            reason: '${customDeductionImport.body}',
          );
          expect(customDeductionImport.body['import']['count'], 1);
          final calculation = await call(
            'POST',
            '$companyPath/payroll/periods/$payrollPeriodId/runs/$runId/calculate',
            token: token,
            headers: {'x-operation-id': operation(12)},
          );
          expect(calculation.status, 200, reason: '${calculation.body}');
          final details = await call(
            'GET',
            '$companyPath/payroll/periods/$payrollPeriodId/runs/$runId',
            token: token,
          );
          expect(details.status, 200, reason: '${details.body}');
          final payslipEmployee = (details.body['details']['employees'] as List)
              .cast<Map<String, dynamic>>()
              .singleWhere(
                (employee) =>
                    employee['employee_no'] == 'NIGHT${suffix.toUpperCase()}',
              );
          expect(payslipEmployee['name_ar'], 'موظف شفت ليلي');
          expect(
            payslipEmployee['employee_no'],
            'NIGHT${suffix.toUpperCase()}',
          );
          final legalDeductionLine = (details.body['details']['lines'] as List)
              .singleWhere(
                (line) =>
                    line['employee_no'] == 'HOUR${suffix.toUpperCase()}' &&
                    line['code'] == 'approved_legal_deduction',
              );
          expect(legalDeductionLine['kind'], 'deduction');
          expect(legalDeductionLine['currency'], 'USD');
          expect(legalDeductionLine['amount_minor'], '2500');
          expect(legalDeductionLine['source_kind'], 'approved_legal_deduction');
          final legalDeduction =
              (details.body['details']['approved_legal_deductions'] as List)
                  .single;
          expect(legalDeduction['deduction_name'], 'Synthetic court order');
          expect(legalDeduction['reason'], 'Synthetic approved monthly amount');
          expect(legalDeduction['legal_basis'], 'Synthetic test authority');
          expect(
            legalDeduction['approval_reference'],
            'SYN-ORDER-${suffix.toUpperCase()}',
          );
          final customDeductionLine = (details.body['details']['lines'] as List)
              .singleWhere((line) => line['code'] == 'custom_deduction');
          expect(customDeductionLine['kind'], 'deduction');
          expect(customDeductionLine['currency'], 'USD');
          expect(customDeductionLine['amount_minor'], '1250');
          expect(customDeductionLine['source_kind'], 'custom_deduction');
          final customDeduction =
              (details.body['details']['custom_deductions'] as List).single;
          expect(
            customDeduction['deduction_name'],
            'Synthetic uniform deduction',
          );
          expect(
            customDeduction['reason'],
            'Synthetic uniform issued with employee agreement',
          );
          expect(
            customDeduction['approval_reference'],
            'SYN-CONSENT-${suffix.toUpperCase()}',
          );
          final customDeductionCiphertext = await owner.execute(
            Sql.named('''
              SELECT reason_ciphertext,approval_reference_ciphertext
              FROM hr.payroll_run_custom_deduction
              WHERE company_id=CAST(@company AS uuid)
                AND run_id=CAST(@run AS uuid)
            '''),
            parameters: {'company': firstId, 'run': runId},
          );
          expect(customDeductionCiphertext, hasLength(1));
          for (final encrypted in customDeductionCiphertext.single) {
            final bytes = encrypted as List<int>;
            expect(bytes.length, greaterThan(32));
            expect(bytes.take(4).toList(), [0x48, 0x52, 0x50, 0x01]);
          }
          expect(
            legalDeduction['legal_source_url'],
            'https://www.labor.gov.lb/test.pdf',
          );
          final legalCiphertext = await owner.execute(
            Sql.named('''
              SELECT reason_ciphertext,legal_basis_ciphertext,
                approval_reference_ciphertext
              FROM hr.payroll_run_approved_legal_deduction
              WHERE company_id=CAST(@company AS uuid)
                AND run_id=CAST(@run AS uuid)
            '''),
            parameters: {'company': firstId, 'run': runId},
          );
          expect(legalCiphertext, hasLength(1));
          for (final encrypted in legalCiphertext.single) {
            final bytes = encrypted as List<int>;
            expect(bytes.length, greaterThan(32));
            expect(bytes.take(4).toList(), [0x48, 0x52, 0x50, 0x01]);
          }
          final taxLines = (details.body['details']['lines'] as List)
              .where((line) => line['code'] == 'income_tax_withholding')
              .toList();
          expect(taxLines, hasLength(4));
          for (final taxLine in taxLines) {
            expect(taxLine['kind'], 'deduction');
            expect({'LBP', 'USD'}, contains(taxLine['currency']));
            expect(
              int.parse(taxLine['amount_minor'] as String),
              greaterThan(0),
            );
            expect(taxLine['source_kind'], 'income_tax_policy');
            expect(taxLine['source_id'], taxPolicy.body['policy']['id']);
          }
          final incomeTaxSnapshots = await owner.execute(
            Sql.named('''
              SELECT employee_id::text,method,taxable_income_period_lbp_minor::text,
                tax_days_to_date,withholding_lbp_minor::text,
                fx_rate_snapshot::text,employee_declaration_snapshot::text,
                piecework_rate_basis_points
              FROM hr.payroll_run_income_tax_snapshot
              WHERE company_id=CAST(@company AS uuid) AND run_id=CAST(@run AS uuid)
              ORDER BY employee_id
            '''),
            parameters: {'company': firstId, 'run': runId},
          );
          expect(incomeTaxSnapshots, hasLength(3));
          final hourlyTaxSnapshot = incomeTaxSnapshots.singleWhere(
            (row) => row[0] == employeeId,
          );
          expect(hourlyTaxSnapshot[1], 'daily_paid_hourly');
          expect(hourlyTaxSnapshot[2], '1476752500');
          expect(hourlyTaxSnapshot[3], 7);
          final hourlyWithholdingUsd = int.parse(
            (taxLines.singleWhere(
                  (line) =>
                      line['employee_no'] == 'HOUR${suffix.toUpperCase()}' &&
                      line['currency'] == 'USD',
                )['amount_minor']
                as String),
          );
          final hourlyWithholdingLbpCurrencyMinor = int.parse(
            (taxLines.singleWhere(
                  (line) =>
                      line['employee_no'] == 'HOUR${suffix.toUpperCase()}' &&
                      line['currency'] == 'LBP',
                )['amount_minor']
                as String),
          );
          final hourlyWithholdingLbpMinor = int.parse(
            hourlyTaxSnapshot[4] as String,
          );
          expect(
            (hourlyWithholdingUsd * 89500 +
                    hourlyWithholdingLbpCurrencyMinor -
                    hourlyWithholdingLbpMinor)
                .abs(),
            lessThanOrEqualTo(44750),
          );
          final hourlyFxSnapshot =
              jsonDecode(hourlyTaxSnapshot[5] as String) as Map;
          expect(hourlyFxSnapshot['USD']['numerator'], 89500);
          final hourlyTaxDetail =
              (details.body['details']['income_tax'] as List)
                  .cast<Map<String, dynamic>>()
                  .singleWhere(
                    (item) =>
                        item['employee_no'] == 'HOUR${suffix.toUpperCase()}',
                  );
          expect(hourlyTaxDetail['policy_id'], taxPolicy.body['policy']['id']);
          expect(hourlyTaxDetail['method'], 'daily_paid_hourly');
          expect(
            hourlyTaxDetail['fx_rate_snapshot']['USD']['numerator'],
            89500,
          );
          final commissionTaxSnapshot = incomeTaxSnapshots.singleWhere(
            (row) => row[0] == commissionEmployeeId,
          );
          expect(commissionTaxSnapshot[1], 'progressive');
          expect(commissionTaxSnapshot[2], '648875000');
          final nightTaxSnapshot = incomeTaxSnapshots.singleWhere(
            (row) => row[0] == nightEmployeeId,
          );
          expect(nightTaxSnapshot[1], 'progressive');
          final nightAllowanceLines = (details.body['details']['lines'] as List)
              .where(
                (line) =>
                    line['employee_no'] == 'NIGHT${suffix.toUpperCase()}' &&
                    line['code'] == 'night_shift_allowance',
              )
              .toList();
          expect(nightAllowanceLines, hasLength(2));
          final usdNightAllowance = nightAllowanceLines.singleWhere(
            (line) => line['currency'] == 'USD',
          );
          final lbpNightAllowance = nightAllowanceLines.singleWhere(
            (line) => line['currency'] == 'LBP',
          );
          expect(usdNightAllowance['amount_minor'], '2400');
          expect(usdNightAllowance['source_kind'], 'night_policy');
          expect(usdNightAllowance['source_id'], nightPolicyId);
          expect(lbpNightAllowance['amount_minor'], '4000');
          expect(lbpNightAllowance['source_kind'], 'night_policy');
          expect(lbpNightAllowance['source_id'], nightPolicyId);
          final nssfLines = (details.body['details']['lines'] as List)
              .where(
                (line) =>
                    line['employee_no'] == 'NIGHT${suffix.toUpperCase()}' &&
                    line['code'] == 'nssf_employee_contribution',
              )
              .toList();
          expect(nssfLines, hasLength(2), reason: '${details.body}');
          final usdNssf = nssfLines.singleWhere(
            (line) => line['currency'] == 'USD',
          );
          final lbpNssf = nssfLines.singleWhere(
            (line) => line['currency'] == 'LBP',
          );
          expect(usdNssf['amount_minor'], '1000');
          expect(usdNssf['source_kind'], 'nssf_policy');
          expect(usdNssf['source_id'], nssfUsdPolicyId);
          expect(lbpNssf['amount_minor'], '400');
          expect(lbpNssf['source_kind'], 'nssf_policy');
          expect(lbpNssf['source_id'], nssfLbpPolicyId);
          final employerNssfLines = (details.body['details']['lines'] as List)
              .where(
                (line) =>
                    line['employee_no'] == 'NIGHT${suffix.toUpperCase()}' &&
                    line['code'] == 'employer_nssf_contribution',
              )
              .toList();
          expect(employerNssfLines, hasLength(2));
          final usdEmployerNssf = employerNssfLines.singleWhere(
            (line) => line['currency'] == 'USD',
          );
          final lbpEmployerNssf = employerNssfLines.singleWhere(
            (line) => line['currency'] == 'LBP',
          );
          expect(usdEmployerNssf['kind'], 'employer_contribution');
          expect(usdEmployerNssf['amount_minor'], '500');
          expect(usdEmployerNssf['source_id'], nssfUsdPolicyId);
          expect(lbpEmployerNssf['kind'], 'employer_contribution');
          expect(lbpEmployerNssf['amount_minor'], '120');
          expect(lbpEmployerNssf['source_id'], nssfLbpPolicyId);
          final payrollTotals = Map<String, dynamic>.from(
            details.body['details']['totals'] as Map,
          );
          for (final currency in ['USD', 'LBP']) {
            final currencyTotals = Map<String, dynamic>.from(
              payrollTotals[currency] as Map,
            );
            expect(
              BigInt.parse(currencyTotals['employer_cost_minor'] as String),
              BigInt.parse(currencyTotals['earnings_minor'] as String) +
                  BigInt.parse(
                    currencyTotals['employer_contributions_minor'] as String,
                  ),
            );
            expect(
              BigInt.parse(currencyTotals['net_minor'] as String),
              BigInt.parse(currencyTotals['earnings_minor'] as String) -
                  BigInt.parse(currencyTotals['deductions_minor'] as String),
            );
          }
          final hourlyLines = (details.body['details']['lines'] as List)
              .where(
                (line) =>
                    line['employee_no'] == 'HOUR${suffix.toUpperCase()}' &&
                    line['code'] == 'hourly_base_salary',
              )
              .toList();
          expect(hourlyLines, hasLength(2), reason: '${details.body}');
          final usdHourlyLine = hourlyLines.singleWhere(
            (line) => line['currency'] == 'USD',
          );
          final lbpHourlyLine = hourlyLines.singleWhere(
            (line) => line['currency'] == 'LBP',
          );
          expect(usdHourlyLine['code'], 'hourly_base_salary');
          expect(usdHourlyLine['amount_minor'], '15000');
          expect(usdHourlyLine['source_kind'], 'compensation');
          expect(usdHourlyLine['source_id'], mixedCurrencyCompensationId);
          expect(lbpHourlyLine['amount_minor'], '2500');
          expect(lbpHourlyLine['source_kind'], 'compensation');
          expect(lbpHourlyLine['source_id'], mixedCurrencyCompensationId);
          final transportLine = (details.body['details']['lines'] as List)
              .singleWhere(
                (line) =>
                    line['employee_no'] == 'HOUR${suffix.toUpperCase()}' &&
                    line['code'] == 'transport_allowance',
              );
          expect(transportLine['currency'], 'USD');
          expect(transportLine['amount_minor'], '1200');
          expect(transportLine['source_kind'], 'compensation');
          expect(transportLine['source_id'], mixedCurrencyCompensationId);
          final foodLine = (details.body['details']['lines'] as List)
              .singleWhere(
                (line) =>
                    line['employee_no'] == 'HOUR${suffix.toUpperCase()}' &&
                    line['code'] == 'food_allowance',
              );
          expect(foodLine['currency'], 'USD');
          expect(foodLine['amount_minor'], '400');
          expect(foodLine['source_kind'], 'compensation');
          expect(foodLine['source_id'], mixedCurrencyCompensationId);
          final bonusLine = (details.body['details']['lines'] as List)
              .singleWhere(
                (line) =>
                    line['employee_no'] == 'HOUR${suffix.toUpperCase()}' &&
                    line['code'] == 'bonus',
              );
          expect(bonusLine['currency'], 'USD');
          expect(bonusLine['amount_minor'], '10000');
          expect(bonusLine['source_kind'], 'bonus');
          final bonusRecord = (details.body['details']['bonuses'] as List)
              .singleWhere(
                (bonus) =>
                    bonus['employee_no'] == 'HOUR${suffix.toUpperCase()}',
              );
          expect(bonusRecord['reason'], 'Synthetic annual performance bonus');
          expect(bonusLine['source_id'], bonusRecord['id']);
          final incentiveLine = (details.body['details']['lines'] as List)
              .singleWhere(
                (line) =>
                    line['employee_no'] == 'HOUR${suffix.toUpperCase()}' &&
                    line['code'] == 'incentive',
              );
          expect(incentiveLine['currency'], 'USD');
          expect(incentiveLine['amount_minor'], '3200');
          expect(incentiveLine['source_kind'], 'incentive');
          final incentiveRecord =
              (details.body['details']['incentives'] as List).singleWhere(
                (incentive) =>
                    incentive['employee_no'] == 'HOUR${suffix.toUpperCase()}',
              );
          expect(
            incentiveRecord['reason'],
            'Synthetic quarterly target incentive',
          );
          expect(incentiveLine['source_id'], incentiveRecord['id']);
          final customEarningLine = (details.body['details']['lines'] as List)
              .singleWhere(
                (line) =>
                    line['employee_no'] == 'HOUR${suffix.toUpperCase()}' &&
                    line['code'] == 'custom_earning',
              );
          expect(customEarningLine['currency'], 'USD');
          expect(customEarningLine['amount_minor'], '5600');
          expect(customEarningLine['source_kind'], 'custom_earning');
          final customEarningRecord =
              (details.body['details']['earnings'] as List).singleWhere(
                (earning) =>
                    earning['employee_no'] == 'HOUR${suffix.toUpperCase()}',
              );
          expect(customEarningRecord['earning_name'], 'Transport Top-up');
          expect(
            customEarningRecord['reason'],
            'Synthetic approved transport top-up',
          );
          expect(customEarningLine['source_id'], customEarningRecord['id']);
          final housingLine = (details.body['details']['lines'] as List)
              .singleWhere(
                (line) =>
                    line['employee_no'] == 'HOUR${suffix.toUpperCase()}' &&
                    line['code'] == 'housing_allowance',
              );
          expect(housingLine['currency'], 'USD');
          expect(housingLine['amount_minor'], '900');
          expect(housingLine['source_kind'], 'compensation');
          expect(housingLine['source_id'], mixedCurrencyCompensationId);
          final responsibilityLine = (details.body['details']['lines'] as List)
              .singleWhere(
                (line) =>
                    line['employee_no'] == 'HOUR${suffix.toUpperCase()}' &&
                    line['code'] == 'responsibility_allowance',
              );
          expect(responsibilityLine['currency'], 'USD');
          expect(responsibilityLine['amount_minor'], '1500');
          expect(responsibilityLine['source_kind'], 'compensation');
          expect(responsibilityLine['source_id'], mixedCurrencyCompensationId);
          final hourlyOvertimeLines = (details.body['details']['lines'] as List)
              .where(
                (line) =>
                    line['employee_no'] == 'HOUR${suffix.toUpperCase()}' &&
                    line['code'] == 'overtime',
              )
              .toList();
          expect(hourlyOvertimeLines, hasLength(4), reason: '${details.body}');
          final usdOvertimeLine = hourlyOvertimeLines.singleWhere(
            (line) =>
                line['currency'] == 'USD' &&
                line['source_id'] == payrollOvertimeId,
          );
          final lbpOvertimeLine = hourlyOvertimeLines.singleWhere(
            (line) =>
                line['currency'] == 'LBP' &&
                line['source_id'] == payrollOvertimeId,
          );
          expect(usdOvertimeLine['amount_minor'], '750');
          expect(lbpOvertimeLine['amount_minor'], '125');
          final usdHolidayOvertimeLine = hourlyOvertimeLines.singleWhere(
            (line) =>
                line['currency'] == 'USD' &&
                line['source_id'] == companyHolidayOvertimeId,
          );
          final lbpHolidayOvertimeLine = hourlyOvertimeLines.singleWhere(
            (line) =>
                line['currency'] == 'LBP' &&
                line['source_id'] == companyHolidayOvertimeId,
          );
          expect(usdHolidayOvertimeLine['amount_minor'], '1500');
          expect(lbpHolidayOvertimeLine['amount_minor'], '250');
          for (final line in hourlyOvertimeLines) {
            expect(line['source_kind'], 'attendance');
            expect(
              {
                payrollOvertimeId,
                companyHolidayOvertimeId,
              }.contains(line['source_id']),
              isTrue,
            );
          }
          final mixedCommissionLines =
              (details.body['details']['lines'] as List)
                  .where(
                    (line) =>
                        line['employee_no'] == 'HOUR${suffix.toUpperCase()}' &&
                        line['source_kind'] == 'commission',
                  )
                  .toList();
          expect(mixedCommissionLines, hasLength(1));
          expect(mixedCommissionLines.single['amount_minor'], '1500');
          final dailyLines = (details.body['details']['lines'] as List)
              .where(
                (line) =>
                    line['employee_no'] == 'DAYRATE${suffix.toUpperCase()}',
              )
              .toList();
          expect(dailyLines, hasLength(2), reason: '${details.body}');
          final dailyBaseLine = dailyLines.singleWhere(
            (line) => line['code'] == 'daily_base_salary',
          );
          final dailyOvertimeLine = dailyLines.singleWhere(
            (line) => line['code'] == 'overtime',
          );
          expect(dailyBaseLine['amount_minor'], '5000');
          expect(dailyBaseLine['source_kind'], 'contract');
          expect(dailyBaseLine['source_id'], dailyContractId);
          expect(dailyOvertimeLine['amount_minor'], '938');
          expect(dailyOvertimeLine['source_kind'], 'attendance');
          expect(dailyOvertimeLine['source_id'], dailyOvertimeId);
          final commissionLines = (details.body['details']['lines'] as List)
              .where(
                (line) =>
                    line['employee_no'] == 'COMRATE${suffix.toUpperCase()}' &&
                    line['code'] == 'commission',
              )
              .toList();
          expect(commissionLines, hasLength(1), reason: '${details.body}');
          expect(commissionLines.single['code'], 'commission');
          expect(commissionLines.single['amount_minor'], '7250');
          expect(commissionLines.single['source_kind'], 'commission');
          expect(
            commissionLines.single['source_id'],
            (details.body['details']['commissions'] as List).singleWhere(
              (commission) =>
                  commission['employee_no'] == 'COMRATE${suffix.toUpperCase()}',
            )['id'],
          );
          expect(
            (details.body['details']['issues'] as List).any(
              (issue) =>
                  issue['employee_no'] == 'HOUR${suffix.toUpperCase()}' &&
                  issue['code'] ==
                      'hourly_attendance_or_overtime_review_required',
            ),
            isFalse,
          );
          expect(
            (details.body['details']['issues'] as List).any(
              (issue) =>
                  issue['employee_no'] == 'COMEMPTY${suffix.toUpperCase()}' &&
                  issue['code'] == 'commission_salary_requires_commission',
            ),
            isTrue,
          );
          expect(
            (details.body['details']['issues'] as List).any(
              (issue) =>
                  issue['employee_no'] == 'MIDCOMP${suffix.toUpperCase()}' &&
                  issue['code'] == 'compensation_change_during_period',
            ),
            isTrue,
          );

          final monthlyPayrollPeriod = await call(
            'POST',
            '$companyPath/payroll/periods',
            token: token,
            body: {
              'name': 'Synthetic partial-month salary period',
              'frequency': 'monthly',
              'starts_on': '2029-04-01',
              'ends_on': '2029-04-30',
              'salary_proration_basis': 'scheduled_work_day',
            },
            headers: {'x-operation-id': operation(150)},
          );
          expect(monthlyPayrollPeriod.status, 201);
          expect(
            monthlyPayrollPeriod.body['period']['salary_proration_basis'],
            'scheduled_work_day',
          );
          final monthlyPayrollPeriodId =
              monthlyPayrollPeriod.body['period']['id'] as String;
          final monthlyRun = await call(
            'POST',
            '$companyPath/payroll/periods/$monthlyPayrollPeriodId/runs',
            token: token,
            headers: {'x-operation-id': operation(151)},
          );
          expect(monthlyRun.status, 201, reason: '${monthlyRun.body}');
          final monthlyRunId = monthlyRun.body['run']['id'] as String;
          final monthlyAttendanceImport = await call(
            'POST',
            '$companyPath/payroll/periods/$monthlyPayrollPeriodId/runs/$monthlyRunId/attendance',
            token: token,
            headers: {'x-operation-id': operation(152)},
          );
          expect(
            monthlyAttendanceImport.status,
            200,
            reason: '${monthlyAttendanceImport.body}',
          );
          final monthlyCalculation = await call(
            'POST',
            '$companyPath/payroll/periods/$monthlyPayrollPeriodId/runs/$monthlyRunId/calculate',
            token: token,
            headers: {'x-operation-id': operation(156)},
          );
          expect(
            monthlyCalculation.status,
            200,
            reason: '${monthlyCalculation.body}',
          );
          final monthlyDetails = await call(
            'GET',
            '$companyPath/payroll/periods/$monthlyPayrollPeriodId/runs/$monthlyRunId',
            token: token,
          );
          expect(monthlyDetails.status, 200);
          final monthlyPartialSalary =
              (monthlyDetails.body['details']['lines'] as List).singleWhere(
                (line) =>
                    line['employee_no'] == 'MONTH${suffix.toUpperCase()}' &&
                    line['code'] == 'base_salary',
              );
          expect(monthlyPartialSalary['currency'], 'USD');
          expect(monthlyPartialSalary['amount_minor'], '147619');
          expect(monthlyPartialSalary['source_kind'], 'contract');
          expect(monthlyPartialSalary['source_id'], monthlyContractId);

          final calendarPayrollPeriod = await call(
            'POST',
            '$companyPath/payroll/periods',
            token: token,
            body: {
              'name': 'Synthetic partial-month calendar-day period',
              'frequency': 'monthly',
              'starts_on': '2029-04-01',
              'ends_on': '2029-04-30',
              'salary_proration_basis': 'calendar_day',
            },
            headers: {'x-operation-id': operation(158)},
          );
          expect(calendarPayrollPeriod.status, 201);
          final calendarPeriodId =
              calendarPayrollPeriod.body['period']['id'] as String;
          final calendarRun = await call(
            'POST',
            '$companyPath/payroll/periods/$calendarPeriodId/runs',
            token: token,
            headers: {'x-operation-id': operation(159)},
          );
          expect(calendarRun.status, 201);
          final calendarRunId = calendarRun.body['run']['id'] as String;
          final calendarAttendanceImport = await call(
            'POST',
            '$companyPath/payroll/periods/$calendarPeriodId/runs/$calendarRunId/attendance',
            token: token,
            headers: {'x-operation-id': operation(160)},
          );
          expect(
            calendarAttendanceImport.status,
            200,
            reason: '${calendarAttendanceImport.body}',
          );
          final calendarCalculation = await call(
            'POST',
            '$companyPath/payroll/periods/$calendarPeriodId/runs/$calendarRunId/calculate',
            token: token,
            headers: {'x-operation-id': operation(161)},
          );
          expect(
            calendarCalculation.status,
            200,
            reason: '${calendarCalculation.body}',
          );
          final calendarDetails = await call(
            'GET',
            '$companyPath/payroll/periods/$calendarPeriodId/runs/$calendarRunId',
            token: token,
          );
          final calendarPartialSalary =
              (calendarDetails.body['details']['lines'] as List).singleWhere(
                (line) =>
                    line['employee_no'] == 'MONTH${suffix.toUpperCase()}' &&
                    line['code'] == 'base_salary',
              );
          expect(calendarPartialSalary['amount_minor'], '155000');
          expect(calendarPartialSalary['source_id'], monthlyContractId);

          final salaryIncreaseVersions = await owner.execute(
            Sql.named('''
              SELECT id::text,version FROM hr.employee
              WHERE company_id=CAST(@company AS uuid)
                AND id IN (CAST(@hourly AS uuid),CAST(@monthly AS uuid))
            '''),
            parameters: {
              'company': firstId,
              'hourly': employeeId,
              'monthly': monthlyEmployeeId,
            },
          );
          final versions = {
            for (final row in salaryIncreaseVersions)
              row[0] as String: row[1] as int,
          };
          final salaryIncreasePath =
              '$companyPath/compensation/salary-increases';
          final salaryIncreaseBody = {
            'effective_from': '2029-04-01',
            'increase_basis_points': 1000,
            'employees': [
              {'id': employeeId, 'version': versions[employeeId]},
              {'id': monthlyEmployeeId, 'version': versions[monthlyEmployeeId]},
            ],
          };
          final salaryIncrease = await call(
            'POST',
            salaryIncreasePath,
            token: token,
            body: salaryIncreaseBody,
            headers: {'x-operation-id': operation(162)},
          );
          expect(salaryIncrease.status, 200, reason: '${salaryIncrease.body}');
          expect(salaryIncrease.body['salary_increase']['updated_count'], 2);
          expect(
            salaryIncrease.body['salary_increase']['increase_basis_points'],
            1000,
          );
          final salaryIncreaseReplay = await call(
            'POST',
            salaryIncreasePath,
            token: token,
            body: salaryIncreaseBody,
            headers: {'x-operation-id': operation(162)},
          );
          expect(salaryIncreaseReplay.body, salaryIncrease.body);
          final raisedHourlyHistory = await call(
            'GET',
            '$companyPath/employees/$employeeId/compensation',
            token: token,
          );
          final raisedHourlySalary =
              raisedHourlyHistory.body['history'][0]['salary']
                  as Map<String, dynamic>;
          expect(raisedHourlySalary['base_lbp'], 2.75);
          expect(raisedHourlySalary['base_usd'], 16.5);
          final raisedMonthlyHistory = await call(
            'GET',
            '$companyPath/employees/$monthlyEmployeeId/compensation',
            token: token,
          );
          expect(raisedMonthlyHistory.body['history'], hasLength(1));
          final raisedMonthlySalary =
              raisedMonthlyHistory.body['history'][0]['salary']
                  as Map<String, dynamic>;
          expect(raisedMonthlySalary['base_usd'], 3410.0);
          expect(raisedMonthlySalary['contract_pay_frequency'], 'monthly');
          expect(raisedMonthlySalary['contract_allowances'], [
            {'name': 'Synthetic transport', 'amount': '75.00'},
          ]);
          expect(
            raisedMonthlyHistory.body['history'][0]['effective_from'],
            '2029-04-01',
          );

          const atomicFirstId = '00000000-0000-4000-a000-000000000001';
          const atomicSecondId = 'ffffffff-ffff-4fff-afff-ffffffffffff';
          for (final (employee, number, contractId) in [
            (
              atomicFirstId,
              'ATOMIC1${suffix.toUpperCase()}',
              '46800000-0000-4000-a000-000000000001',
            ),
            (
              atomicSecondId,
              'ATOMIC2${suffix.toUpperCase()}',
              '46800000-0000-4000-a000-000000000002',
            ),
          ]) {
            employeeIds.add(employee);
            await owner.execute(
              Sql.named('''
                INSERT INTO hr.employee(company_id,id,employee_no,hire_date,status)
                VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),@number,
                  '2029-01-01','active')
              '''),
              parameters: {
                'company': firstId,
                'employee': employee,
                'number': number,
              },
            );
            final payload = await cipher.encrypt(
              {
                'position_title': 'Synthetic atomic increase employee',
                'salary_amount': '1000.00',
                'salary_currency': 'USD',
                'pay_frequency': 'monthly',
                'allowances': [],
              },
              company: firstId!,
              employee: employee,
            );
            await owner.execute(
              Sql.named('''
                INSERT INTO hr.employee_contract(id,company_id,employee_id,
                  contract_type,starts_on,ends_on,status,payload_ciphertext,created_by)
                VALUES(CAST(@contract AS uuid),CAST(@company AS uuid),
                  CAST(@employee AS uuid),'open_ended','2029-01-01',NULL,
                  'signed',@payload,CAST(@actor AS uuid))
              '''),
              parameters: {
                'contract': contractId,
                'company': firstId,
                'employee': employee,
                'payload': payload,
                'actor': id,
              },
            );
          }
          final rejectedAtomicIncrease = await call(
            'POST',
            salaryIncreasePath,
            token: token,
            body: {
              'effective_from': '2029-04-01',
              'increase_basis_points': 500,
              'employees': [
                {'id': atomicFirstId, 'version': 1},
                {'id': atomicSecondId, 'version': 2},
              ],
            },
            headers: {'x-operation-id': operation(163)},
          );
          expect(rejectedAtomicIncrease.status, 409);
          final rolledBackIncrease = await owner.execute(
            Sql.named('''
              SELECT e.version,
                (SELECT count(*)::int FROM hr.employee_compensation c
                  WHERE c.company_id=e.company_id AND c.employee_id=e.id)
              FROM hr.employee e
              WHERE e.company_id=CAST(@company AS uuid)
                AND e.id=CAST(@employee AS uuid)
            '''),
            parameters: {'company': firstId, 'employee': atomicFirstId},
          );
          expect(rolledBackIncrease.single[0], 1);
          expect(rolledBackIncrease.single[1], 0);
        },
      );

      group('managed job titles', () {
        test(
          'catalog, effective history, employee transactions, replay and tenant scope',
          () async {
            // Assignment rows are immutable. This suite runs against an isolated
            // synthetic database that tools/test-backend.ps1 drops after the run.
            final login = await call(
              'POST',
              '/v1/session',
              body: {'username': user, 'password': secret},
            );
            final token = login.body['token'] as String;
            final companyPath = '/v1/companies/$firstId';
            final catalogPath = '$companyPath/job-titles';
            final otherCompany = (await owner.execute(
              "SELECT id::text FROM hr.company WHERE code='SYNTH_B'",
            )).single.first as String;
            final otherTitleRows = await owner.execute(
              Sql.named('''
                INSERT INTO hr.job_title(company_id,code,name_ar,name_en,name_fr)
                VALUES(CAST(@company AS uuid),@code,'عنوان شركة أخرى',
                  'Other company title','Titre autre société')
                RETURNING id::text
              '''),
              parameters: {
                'company': otherCompany,
                'code': 'O${suffix.toUpperCase()}',
              },
            );
            final otherTitleId = otherTitleRows.single[0] as String;
            const createTitleOp = '48700000-0000-4000-a000-000000000001';
            const duplicateTitleOp = '48700000-0000-4000-a000-000000000002';
            const editTitleOp = '48700000-0000-4000-a000-000000000003';
            const staleTitleOp = '48700000-0000-4000-a000-000000000004';
            const archiveTitleOp = '48700000-0000-4000-a000-000000000005';
            const secondTitleOp = '48700000-0000-4000-a000-000000000006';
            const employeeCreateOp = '48700000-0000-4000-a000-000000000010';
            const employeeUpdateOp = '48700000-0000-4000-a000-000000000011';
            const wrongTenantUpdateOp =
                '48700000-0000-4000-a000-000000000012';
            const assignmentOp = '48700000-0000-4000-a000-000000000013';
            const staleAssignmentOp = '48700000-0000-4000-a000-000000000014';
            const archivedCreateOp = '48700000-0000-4000-a000-000000000015';
            const standaloneTitleOp = '48700000-0000-4000-a000-000000000016';

            final titleCode = 'JT${suffix.toUpperCase()}';
            const editedTitleName = 'Synthetic Operations Lead';
            final titleFields = {
              'code': titleCode,
              'name_ar': 'منسق عمليات اصطناعي',
              'name_en': 'Synthetic Operations Coordinator',
              'name_fr': 'Coordinateur opérations synthétique',
            };
            expect((await call('GET', catalogPath)).status, 401);
            expect(
              (await call(
                'GET',
                '/v1/companies/$otherCompany/job-titles',
                token: token,
              )).status,
              403,
            );
            final createdTitle = await call(
              'POST',
              catalogPath,
              token: token,
              body: titleFields,
              headers: {'x-operation-id': createTitleOp},
            );
            expect(createdTitle.status, 201, reason: '${createdTitle.body}');
            final title = createdTitle.body['job_title'] as Map<String, dynamic>;
            final titleId = title['id'] as String;
            expect(title['company_id'], firstId);
            expect(title['version'], 1);
            final listedTitles = await call(
              'GET',
              catalogPath,
              token: token,
            );
            expect(listedTitles.status, 200);
            expect(listedTitles.body['can_manage'], true);
            expect(
              (listedTitles.body['job_titles'] as List)
                  .singleWhere((row) => row['id'] == titleId)['name_fr'],
              titleFields['name_fr'],
            );
            expect(
              (await call(
                'POST',
                catalogPath,
                token: token,
                body: titleFields,
                headers: {'x-operation-id': createTitleOp},
              )).body,
              createdTitle.body,
            );
            expect(
              (await call(
                'POST',
                catalogPath,
                token: token,
                body: titleFields,
                headers: {'x-operation-id': duplicateTitleOp},
              )).status,
              409,
            );
            final editedTitle = await call(
              'PUT',
              '$catalogPath/$titleId',
              token: token,
              body: {...titleFields, 'name_en': editedTitleName},
              headers: {'x-operation-id': editTitleOp, 'if-match': '1'},
            );
            expect(editedTitle.status, 200);
            expect(editedTitle.body['job_title']['version'], 2);
            expect(
              (await call(
                'PUT',
                '$catalogPath/$titleId',
                token: token,
                body: titleFields,
                headers: {'x-operation-id': staleTitleOp, 'if-match': '1'},
              )).status,
              409,
            );
            final secondTitle = await call(
              'POST',
              catalogPath,
              token: token,
              body: {
                'code': 'JL${suffix.toUpperCase()}',
                'name_ar': 'مدير عمليات اصطناعي',
                'name_en': 'Synthetic Operations Manager',
                'name_fr': 'Gestionnaire opérations synthétique',
              },
              headers: {'x-operation-id': secondTitleOp},
            );
            expect(secondTitle.status, 201);
            final secondTitleId = secondTitle.body['job_title']['id'] as String;

            final employeeNo = 'JTEMP${suffix.toUpperCase()}';
            final employeeFields = {
              'employee_no': employeeNo,
              'hire_date': '2020-03-04',
              'personal': {
                'name_ar': 'موظف اصطناعي',
                'job_title': 'Legacy free-text title',
              },
              'job_title_id': titleId,
            };
            final createdEmployee = await call(
              'POST',
              '$companyPath/employees',
              token: token,
              body: employeeFields,
              headers: {'x-operation-id': employeeCreateOp},
            );
            expect(
              createdEmployee.status,
              201,
              reason: '${createdEmployee.body}',
            );
            final employee =
                createdEmployee.body['employee'] as Map<String, dynamic>;
            final employeeId = employee['id'] as String;
            final initial =
                employee['job_title_assignment'] as Map<String, dynamic>;
            expect(employee['version'], 1);
            expect(initial['job_title_id'], titleId);
            expect(initial['effective_from'], '2020-03-04');
            expect(initial['employee_version'], 1);
            expect(initial['name_en'], editedTitleName);
            expect(
              (await call(
                'POST',
                '$companyPath/employees',
                token: token,
                body: employeeFields,
                headers: {'x-operation-id': employeeCreateOp},
              )).body,
              createdEmployee.body,
            );
            final rejectedCrossCompanyCreate = await call(
              'POST',
              '$companyPath/employees',
              token: token,
              body: {
                'employee_no': 'X${suffix.toUpperCase()}',
                'hire_date': '2020-03-04',
                'personal': {'name_ar': 'موظف رفض اصطناعي'},
                'job_title_id': otherTitleId,
              },
              headers: {
                'x-operation-id': '48700000-0000-4000-a000-000000000018',
              },
            );
            expect(rejectedCrossCompanyCreate.status, 409);
            final rolledBackCrossTenantCreate = await owner.execute(
              Sql.named('''
                SELECT count(*)::int FROM hr.employee
                WHERE company_id=CAST(@company AS uuid) AND employee_no=@number
              '''),
              parameters: {
                'company': firstId,
                'number': 'X${suffix.toUpperCase()}',
              },
            );
            expect(rolledBackCrossTenantCreate.single[0], 0);
            final assignmentPath =
                '$companyPath/employees/$employeeId/job-titles';
            final historyAfterCreate = await call(
              'GET',
              assignmentPath,
              token: token,
            );
            expect(historyAfterCreate.status, 200);
            expect(historyAfterCreate.body['assignments'], hasLength(1));
            expect(
              historyAfterCreate.body['assignments'].single['effective_from'],
              '2020-03-04',
            );
            final listed = (await call(
              'GET',
              '$companyPath/employees',
              token: token,
            )).body['employees'].singleWhere(
              (row) => row['id'] == employeeId,
            ) as Map<String, dynamic>;
            expect(listed['job_title_assignment']['job_title_id'], titleId);
            expect(listed['personal']['job_title'], 'Legacy free-text title');

            final updateFields = {
              ...employeeFields,
              'job_title_id': secondTitleId,
              'job_title_effective_from': '2021-05-02',
            };
            final updated = await call(
              'PUT',
              '$companyPath/employees/$employeeId',
              token: token,
              body: updateFields,
              headers: {'x-operation-id': employeeUpdateOp, 'if-match': '1'},
            );
            expect(updated.status, 200, reason: '${updated.body}');
            final updatedEmployee =
                updated.body['employee'] as Map<String, dynamic>;
            expect(updatedEmployee['version'], 2);
            expect(
              updatedEmployee['job_title_assignment']['job_title_id'],
              secondTitleId,
            );
            expect(
              updatedEmployee['job_title_assignment']['effective_from'],
              '2021-05-02',
            );
            expect(
              updatedEmployee['job_title_assignment']['employee_version'],
              2,
            );
            expect(
              (await call(
                'PUT',
                '$companyPath/employees/$employeeId',
                token: token,
                body: updateFields,
                headers: {
                  'x-operation-id': employeeUpdateOp,
                  'if-match': '1',
                },
              )).body,
              updated.body,
            );
            var history = (await call(
              'GET',
              assignmentPath,
              token: token,
            )).body['assignments'] as List;
            expect(history, hasLength(2));
            expect(history.first['job_title_id'], secondTitleId);
            expect(history.first['employee_version'], 2);
            expect(history.last['job_title_id'], titleId);
            expect(history.last['name_en'], editedTitleName);

            final missingEffectiveDate = await call(
              'PUT',
              '$companyPath/employees/$employeeId',
              token: token,
              body: {...employeeFields, 'job_title_id': titleId},
              headers: {
                'x-operation-id': '48700000-0000-4000-a000-000000000019',
                'if-match': '2',
              },
            );
            expect(missingEffectiveDate.status, 400);
            final stillUnchanged = await owner.execute(
              Sql.named('''
                SELECT version FROM hr.employee
                WHERE company_id=CAST(@company AS uuid) AND id=CAST(@employee AS uuid)
              '''),
              parameters: {'company': firstId, 'employee': employeeId},
            );
            expect(stillUnchanged.single[0], 2);
            expect(
              (await call('GET', assignmentPath, token: token))
                  .body['assignments'],
              hasLength(2),
            );

            final rejectedCrossCompanyUpdate = await call(
              'PUT',
              '$companyPath/employees/$employeeId',
              token: token,
              body: {
                ...employeeFields,
                'job_title_id': otherTitleId,
                'job_title_effective_from': '2022-01-01',
              },
              headers: {
                'x-operation-id': wrongTenantUpdateOp,
                'if-match': '2',
              },
            );
            expect(rejectedCrossCompanyUpdate.status, 409);
            final unchanged = await owner.execute(
              Sql.named('''
                SELECT version FROM hr.employee
                WHERE company_id=CAST(@company AS uuid) AND id=CAST(@employee AS uuid)
              '''),
              parameters: {'company': firstId, 'employee': employeeId},
            );
            expect(unchanged.single[0], 2);
            expect(
              (await call('GET', assignmentPath, token: token))
                  .body['assignments'],
              hasLength(2),
            );

            final standaloneTitle = await call(
              'POST',
              catalogPath,
              token: token,
              body: {
                'code': 'JS${suffix.toUpperCase()}',
                'name_ar': 'مشرف عمليات اصطناعي',
                'name_en': 'Synthetic Operations Supervisor',
                'name_fr': 'Superviseur opérations synthétique',
              },
              headers: {'x-operation-id': standaloneTitleOp},
            );
            expect(standaloneTitle.status, 201);
            final standaloneTitleId =
                standaloneTitle.body['job_title']['id'] as String;
            final standaloneBody = {
              'job_title_id': standaloneTitleId,
              'effective_from': '2022-04-01',
            };
            final assigned = await call(
              'POST',
              assignmentPath,
              token: token,
              body: standaloneBody,
              headers: {'x-operation-id': assignmentOp, 'if-match': '2'},
            );
            expect(assigned.status, 201, reason: '${assigned.body}');
            expect(assigned.body['assignment']['employee_version'], 3);
            expect(
              (await call(
                'POST',
                assignmentPath,
                token: token,
                body: standaloneBody,
                headers: {'x-operation-id': assignmentOp, 'if-match': '2'},
              )).body,
              assigned.body,
            );
            expect(
              (await call(
                'POST',
                assignmentPath,
                token: token,
                body: {
                  'job_title_id': titleId,
                  'effective_from': '2023-01-01',
                },
                headers: {
                  'x-operation-id': staleAssignmentOp,
                  'if-match': '2',
                },
              )).status,
              409,
            );
            history = (await call(
              'GET',
              assignmentPath,
              token: token,
            )).body['assignments'] as List;
            expect(history, hasLength(3));
            expect(history.first['job_title_id'], standaloneTitleId);
            expect(history.first['effective_from'], '2022-04-01');

            final archivedTitle = await call(
              'DELETE',
              '$catalogPath/$titleId',
              token: token,
              headers: {'x-operation-id': archiveTitleOp, 'if-match': '2'},
            );
            expect(archivedTitle.status, 200);
            expect(archivedTitle.body['job_title']['archived'], true);
            final catalogue = await call('GET', catalogPath, token: token);
            final archivedRecord =
                (catalogue.body['job_titles'] as List).singleWhere(
                  (row) => row['id'] == titleId,
                );
            expect(archivedRecord['archived'], true);
            final historyAfterArchive = (await call(
              'GET',
              assignmentPath,
              token: token,
            )).body['assignments'] as List;
            expect(historyAfterArchive, hasLength(3));
            expect(historyAfterArchive.last['job_title_id'], titleId);
            expect(historyAfterArchive.last['name_en'], editedTitleName);

            final archivedCreate = await call(
              'POST',
              '$companyPath/employees',
              token: token,
              body: {
                'employee_no': 'ARCH${suffix.toUpperCase()}',
                'hire_date': '2020-01-01',
                'personal': {'name_ar': 'موظف اختبار مؤرشف'},
                'job_title_id': titleId,
              },
              headers: {'x-operation-id': archivedCreateOp},
            );
            expect(archivedCreate.status, 409);
            final rolledBackCreate = await owner.execute(
              Sql.named('''
                SELECT count(*)::int FROM hr.employee
                WHERE company_id=CAST(@company AS uuid) AND employee_no=@number
              '''),
              parameters: {
                'company': firstId,
                'number': 'ARCH${suffix.toUpperCase()}',
              },
            );
            expect(rolledBackCreate.single[0], 0);
            expect(
              (await call(
                'POST',
                '/v1/companies/$otherCompany/job-titles',
                token: token,
                body: {
                  'code': 'NO${suffix.toUpperCase()}',
                  'name_ar': 'غير مصرح',
                  'name_en': 'Unauthorized',
                  'name_fr': 'Non autorisé',
                },
                headers: {
                  'x-operation-id': '48700000-0000-4000-a000-000000000017',
                },
              )).status,
              403,
            );
          },
        );
      });

      group('managed grades', () {
        test(
          'catalog, permissions, employee assignments, snapshots, replay and tenant scope',
          () async {
            final login = await call(
              'POST',
              '/v1/session',
              body: {'username': user, 'password': secret},
            );
            final token = login.body['token'] as String;
            final companyPath = '/v1/companies/$firstId';
            final gradesPath = '$companyPath/grades';
            final otherCompany = (await owner.execute(
              "SELECT id::text FROM hr.company WHERE code='SYNTH_B'",
            )).single.first as String;
            final otherGradeRows = await owner.execute(
              Sql.named('''
                INSERT INTO hr.employee_grade(company_id,code,name_ar,name_en,name_fr)
                VALUES(CAST(@company AS uuid),@code,'درجة شركة أخرى',
                  'Other company grade','Niveau autre société')
                RETURNING id::text
              '''),
              parameters: {
                'company': otherCompany,
                'code': 'OG${suffix.toUpperCase()}',
              },
            );
            final otherGradeId = otherGradeRows.single[0] as String;
            const createGradeOp = '48800000-0000-4000-a000-000000000001';
            const duplicateGradeOp = '48800000-0000-4000-a000-000000000002';
            const editGradeOp = '48800000-0000-4000-a000-000000000003';
            const staleGradeOp = '48800000-0000-4000-a000-000000000004';
            const archiveGradeOp = '48800000-0000-4000-a000-000000000005';
            const secondGradeOp = '48800000-0000-4000-a000-000000000006';
            const thirdGradeOp = '48800000-0000-4000-a000-000000000007';
            const employeeCreateOp = '48800000-0000-4000-a000-000000000010';
            const employeeUpdateOp = '48800000-0000-4000-a000-000000000011';
            const standaloneAssignmentOp =
                '48800000-0000-4000-a000-000000000012';
            const staleAssignmentOp = '48800000-0000-4000-a000-000000000013';
            const archivedCreateOp = '48800000-0000-4000-a000-000000000014';

            final gradeCode = 'GR${suffix.toUpperCase()}';
            const originalName = 'Synthetic Grade One';
            const editedGradeName = 'Synthetic Grade One Edited';
            final gradeFields = {
              'code': gradeCode,
              'name_ar': 'درجة اصطناعية أولى',
              'name_en': originalName,
              'name_fr': 'Niveau synthétique un',
            };
            expect((await call('GET', gradesPath)).status, 401);
            expect(
              (await call(
                'GET',
                '/v1/companies/$otherCompany/grades',
                token: token,
              )).status,
              403,
            );

            final readerName = 'grade_reader_$suffix';
            final readerHash = await Passwords().hash(secret);
            final readerId = await owner.runTx((tx) async {
              final inserted = await tx.execute(
                Sql.named('''
                  INSERT INTO hr.app_user(username,password_hash)
                  VALUES(@name,@hash) RETURNING id::text
                '''),
                parameters: {'name': readerName, 'hash': readerHash},
              );
              final reader = inserted.single[0] as String;
              final role = 'grade_reader_$suffix';
              await tx.execute(
                Sql.named('''
                  INSERT INTO hr.company_role(company_id,role_code,title)
                  VALUES(CAST(@company AS uuid),@role,'Synthetic grade reader')
                '''),
                parameters: {'company': firstId, 'role': role},
              );
              await tx.execute(
                Sql.named('''
                  INSERT INTO hr.role_permission(company_id,role_code,permission)
                  VALUES(CAST(@company AS uuid),@role,'employee.read')
                '''),
                parameters: {'company': firstId, 'role': role},
              );
              await tx.execute(
                Sql.named('''
                  INSERT INTO hr.membership(company_id,user_id)
                  VALUES(CAST(@company AS uuid),CAST(@user AS uuid))
                '''),
                parameters: {'company': firstId, 'user': reader},
              );
              await tx.execute(
                Sql.named('''
                  INSERT INTO hr.user_company_role(company_id,user_id,role_code)
                  VALUES(CAST(@company AS uuid),CAST(@user AS uuid),@role)
                '''),
                parameters: {
                  'company': firstId,
                  'user': reader,
                  'role': role,
                },
              );
              return reader;
            });
            final readOnlyLogin = await call(
              'POST',
              '/v1/session',
              body: {'username': readerName, 'password': secret},
            );
            expect(readOnlyLogin.status, 201);
            final readOnlyToken = readOnlyLogin.body['token'] as String;
            final readOnlyCatalog = await call(
              'GET',
              gradesPath,
              token: readOnlyToken,
            );
            expect(readOnlyCatalog.status, 200);
            expect(readOnlyCatalog.body['can_manage'], false);
            expect(
              (await call(
                'POST',
                gradesPath,
                token: readOnlyToken,
                body: gradeFields,
                headers: {
                  'x-operation-id': '48800000-0000-4000-a000-000000000020',
                },
              )).status,
              403,
            );

            final createdGrade = await call(
              'POST',
              gradesPath,
              token: token,
              body: gradeFields,
              headers: {'x-operation-id': createGradeOp},
            );
            expect(createdGrade.status, 201, reason: '${createdGrade.body}');
            final grade = createdGrade.body['grade'] as Map<String, dynamic>;
            final gradeId = grade['id'] as String;
            expect(grade['company_id'], firstId);
            expect(grade['version'], 1);
            expect(grade['name_en'], originalName);
            final gradeList = await call('GET', gradesPath, token: token);
            expect(gradeList.status, 200);
            expect(gradeList.body['can_manage'], true);
            expect(
              (gradeList.body['grades'] as List).singleWhere(
                (row) => row['id'] == gradeId,
              )['name_fr'],
              gradeFields['name_fr'],
            );
            expect(
              (await call(
                'POST',
                gradesPath,
                token: token,
                body: gradeFields,
                headers: {'x-operation-id': createGradeOp},
              )).body,
              createdGrade.body,
            );
            expect(
              (await call(
                'POST',
                gradesPath,
                token: token,
                body: gradeFields,
                headers: {'x-operation-id': duplicateGradeOp},
              )).status,
              409,
            );
            final editedGrade = await call(
              'PUT',
              '$gradesPath/$gradeId',
              token: token,
              body: {...gradeFields, 'name_en': editedGradeName},
              headers: {'x-operation-id': editGradeOp, 'if-match': '1'},
            );
            expect(editedGrade.status, 200);
            expect(editedGrade.body['grade']['version'], 2);
            expect(
              (await call(
                'PUT',
                '$gradesPath/$gradeId',
                token: token,
                body: gradeFields,
                headers: {'x-operation-id': staleGradeOp, 'if-match': '1'},
              )).status,
              409,
            );

            final secondGrade = await call(
              'POST',
              gradesPath,
              token: token,
              body: {
                'code': 'G2${suffix.toUpperCase()}',
                'name_ar': 'درجة اصطناعية ثانية',
                'name_en': 'Synthetic Grade Two',
                'name_fr': 'Niveau synthétique deux',
              },
              headers: {'x-operation-id': secondGradeOp},
            );
            expect(secondGrade.status, 201);
            final secondGradeId = secondGrade.body['grade']['id'] as String;
            final thirdGrade = await call(
              'POST',
              gradesPath,
              token: token,
              body: {
                'code': 'G3${suffix.toUpperCase()}',
                'name_ar': 'درجة اصطناعية ثالثة',
                'name_en': 'Synthetic Grade Three',
                'name_fr': 'Niveau synthétique trois',
              },
              headers: {'x-operation-id': thirdGradeOp},
            );
            expect(thirdGrade.status, 201);
            final thirdGradeId = thirdGrade.body['grade']['id'] as String;

            final employeeNo = 'GR${suffix.toUpperCase()}';
            final employeeFields = {
              'employee_no': employeeNo,
              'hire_date': '2020-03-04',
              'personal': {
                'name_ar': 'موظف اصطناعي',
                'job_title': 'Legacy free-text title',
              },
              'grade_id': gradeId,
            };
            final createdEmployee = await call(
              'POST',
              '$companyPath/employees',
              token: token,
              body: employeeFields,
              headers: {'x-operation-id': employeeCreateOp},
            );
            expect(
              createdEmployee.status,
              201,
              reason: '${createdEmployee.body}',
            );
            final employee =
                createdEmployee.body['employee'] as Map<String, dynamic>;
            final employeeId = employee['id'] as String;
            final initial =
                employee['grade_assignment'] as Map<String, dynamic>;
            expect(employee['version'], 1);
            expect(initial['grade_id'], gradeId);
            expect(initial['code'], gradeCode);
            expect(initial['effective_from'], '2020-03-04');
            expect(initial['employee_version'], 1);
            expect(initial['name_en'], editedGradeName);
            expect(
              (await call(
                'POST',
                '$companyPath/employees',
                token: token,
                body: employeeFields,
                headers: {'x-operation-id': employeeCreateOp},
              )).body,
              createdEmployee.body,
            );

            final rejectedCrossCompanyCreate = await call(
              'POST',
              '$companyPath/employees',
              token: token,
              body: {
                'employee_no': 'XG${suffix.toUpperCase()}',
                'hire_date': '2020-03-04',
                'personal': {'name_ar': 'موظف رفض اصطناعي'},
                'grade_id': otherGradeId,
              },
              headers: {
                'x-operation-id': '48800000-0000-4000-a000-000000000021',
              },
            );
            expect(rejectedCrossCompanyCreate.status, 409);
            final rolledBackCrossTenantCreate = await owner.execute(
              Sql.named('''
                SELECT count(*)::int FROM hr.employee
                WHERE company_id=CAST(@company AS uuid) AND employee_no=@number
              '''),
              parameters: {
                'company': firstId,
                'number': 'XG${suffix.toUpperCase()}',
              },
            );
            expect(rolledBackCrossTenantCreate.single[0], 0);

            final assignmentPath = '$companyPath/employees/$employeeId/grades';
            final initialHistory = await call(
              'GET',
              assignmentPath,
              token: token,
            );
            expect(initialHistory.status, 200);
            expect(initialHistory.body['assignments'], hasLength(1));
            expect(
              initialHistory.body['assignments'].single['name_en'],
              editedGradeName,
            );
            final employeeList = await call(
              'GET',
              '$companyPath/employees',
              token: token,
            );
            final listed = (employeeList.body['employees'] as List).singleWhere(
              (row) => row['id'] == employeeId,
            ) as Map<String, dynamic>;
            expect(listed['grade_assignment']['grade_id'], gradeId);
            expect(
              listed['personal']['job_title'],
              'Legacy free-text title',
            );

            final updateFields = {
              ...employeeFields,
              'grade_id': secondGradeId,
              'grade_effective_from': '2021-05-02',
            };
            final updated = await call(
              'PUT',
              '$companyPath/employees/$employeeId',
              token: token,
              body: updateFields,
              headers: {'x-operation-id': employeeUpdateOp, 'if-match': '1'},
            );
            expect(updated.status, 200, reason: '${updated.body}');
            final updatedEmployee =
                updated.body['employee'] as Map<String, dynamic>;
            expect(updatedEmployee['version'], 2);
            expect(
              updatedEmployee['grade_assignment']['grade_id'],
              secondGradeId,
            );
            expect(
              updatedEmployee['grade_assignment']['effective_from'],
              '2021-05-02',
            );
            expect(
              updatedEmployee['grade_assignment']['employee_version'],
              2,
            );
            expect(
              (await call(
                'PUT',
                '$companyPath/employees/$employeeId',
                token: token,
                body: updateFields,
                headers: {
                  'x-operation-id': employeeUpdateOp,
                  'if-match': '1',
                },
              )).body,
              updated.body,
            );
            final missingEffectiveDate = await call(
              'PUT',
              '$companyPath/employees/$employeeId',
              token: token,
              body: {...employeeFields, 'grade_id': gradeId},
              headers: {
                'x-operation-id': '48800000-0000-4000-a000-000000000022',
                'if-match': '2',
              },
            );
            expect(missingEffectiveDate.status, 400);
            final staleEmployeeUpdate = await call(
              'PUT',
              '$companyPath/employees/$employeeId',
              token: token,
              body: updateFields,
              headers: {
                'x-operation-id': '48800000-0000-4000-a000-000000000023',
                'if-match': '1',
              },
            );
            expect(staleEmployeeUpdate.status, 409);

            final standaloneBody = {
              'grade_id': thirdGradeId,
              'effective_from': '2022-04-01',
            };
            final standaloneAssignment = await call(
              'POST',
              assignmentPath,
              token: token,
              body: standaloneBody,
              headers: {
                'x-operation-id': standaloneAssignmentOp,
                'if-match': '2',
              },
            );
            expect(standaloneAssignment.status, 201);
            expect(
              standaloneAssignment.body['assignment']['employee_version'],
              3,
            );
            expect(
              (await call(
                'POST',
                assignmentPath,
                token: token,
                body: standaloneBody,
                headers: {
                  'x-operation-id': standaloneAssignmentOp,
                  'if-match': '2',
                },
              )).body,
              standaloneAssignment.body,
            );
            expect(
              (await call(
                'POST',
                assignmentPath,
                token: token,
                body: {
                  'grade_id': secondGradeId,
                  'effective_from': '2023-01-01',
                },
                headers: {
                  'x-operation-id': staleAssignmentOp,
                  'if-match': '2',
                },
              )).status,
              409,
            );
            var history = (await call(
              'GET',
              assignmentPath,
              token: token,
            )).body['assignments'] as List;
            expect(history, hasLength(3));
            expect(history.map((row) => row['effective_from']), [
              '2022-04-01',
              '2021-05-02',
              '2020-03-04',
            ]);
            expect(history.first['grade_id'], thirdGradeId);
            expect(history.last['name_en'], editedGradeName);

            final editedAfterAssignment = await call(
              'PUT',
              '$gradesPath/$gradeId',
              token: token,
              body: {...gradeFields, 'name_en': 'Renamed Grade One'},
              headers: {
                'x-operation-id': '48800000-0000-4000-a000-000000000024',
                'if-match': '2',
              },
            );
            expect(editedAfterAssignment.status, 200);
            final archivedGrade = await call(
              'DELETE',
              '$gradesPath/$gradeId',
              token: token,
              headers: {'x-operation-id': archiveGradeOp, 'if-match': '3'},
            );
            expect(archivedGrade.status, 200);
            expect(archivedGrade.body['grade']['archived'], true);
            expect(archivedGrade.body['grade']['version'], 4);
            final catalogueAfterArchive = await call(
              'GET',
              gradesPath,
              token: token,
            );
            final archivedRecord =
                (catalogueAfterArchive.body['grades'] as List).singleWhere(
                  (row) => row['id'] == gradeId,
                );
            expect(archivedRecord['archived'], true);
            history = (await call(
              'GET',
              assignmentPath,
              token: token,
            )).body['assignments'] as List;
            expect(history.last['grade_id'], gradeId);
            expect(history.last['name_en'], editedGradeName);

            final archivedEmployeeCreate = await call(
              'POST',
              '$companyPath/employees',
              token: token,
              body: {
                'employee_no': 'ARCHG${suffix.toUpperCase()}',
                'hire_date': '2020-01-01',
                'personal': {'name_ar': 'موظف اختبار مؤرشف'},
                'grade_id': gradeId,
              },
              headers: {'x-operation-id': archivedCreateOp},
            );
            expect(archivedEmployeeCreate.status, 409);
            final rolledBackArchivedCreate = await owner.execute(
              Sql.named('''
                SELECT count(*)::int FROM hr.employee
                WHERE company_id=CAST(@company AS uuid) AND employee_no=@number
              '''),
              parameters: {
                'company': firstId,
                'number': 'ARCHG${suffix.toUpperCase()}',
              },
            );
            expect(rolledBackArchivedCreate.single[0], 0);
            expect(
              (await call(
                'POST',
                assignmentPath,
                token: token,
                body: {
                  'grade_id': gradeId,
                  'effective_from': '2023-06-01',
                },
                headers: {
                  'x-operation-id': '48800000-0000-4000-a000-000000000025',
                  'if-match': '3',
                },
              )).status,
              409,
            );

            await owner.runTx((tx) async {
              for (final table in [
                'company_creator',
                'company_write_receipt',
                'operation_receipt',
                'audit_event',
                'session',
                'user_company_role',
                'permission_grant',
                'membership',
              ]) {
                await tx.execute(
                  Sql.named(
                    'DELETE FROM hr.$table WHERE user_id=CAST(@id AS uuid)',
                  ),
                  parameters: {'id': readerId},
                );
              }
              await tx.execute(
                Sql.named('DELETE FROM hr.app_user WHERE id=CAST(@id AS uuid)'),
                parameters: {'id': readerId},
              );
              await tx.execute(
                Sql.named('''
                  DELETE FROM hr.role_permission
                  WHERE company_id=CAST(@company AS uuid) AND role_code=@role
                '''),
                parameters: {
                  'company': firstId,
                  'role': 'grade_reader_$suffix',
                },
              );
              await tx.execute(
                Sql.named('''
                  DELETE FROM hr.company_role
                  WHERE company_id=CAST(@company AS uuid) AND role_code=@role
                '''),
                parameters: {
                  'company': firstId,
                  'role': 'grade_reader_$suffix',
                },
              );
            });
          },
        );
      });

      group('managed employment types', () {
        test(
          'catalog, classifications, assignments, replay, archive and tenant scope',
          () async {
            // Assignments are immutable; tools/test-backend.ps1 drops this
            // synthetic database after the integration suite completes.
            final login = await call(
              'POST',
              '/v1/session',
              body: {'username': user, 'password': secret},
            );
            final token = login.body['token'] as String;
            final companyPath = '/v1/companies/$firstId';
            final typesPath = '$companyPath/employment-types';
            final otherCompany = (await owner.execute(
              "SELECT id::text FROM hr.company WHERE code='SYNTH_B'",
            )).single.first as String;
            final otherTypeRows = await owner.execute(
              Sql.named('''
                INSERT INTO hr.employment_type(
                  company_id,code,classification,name_ar,name_en,name_fr)
                VALUES(CAST(@company AS uuid),@code,'full_time',
                  'نوع شركة أخرى','Other company type','Type autre société')
                RETURNING id::text
              '''),
              parameters: {
                'company': otherCompany,
                'code': 'OT${suffix.toUpperCase()}',
              },
            );
            final otherTypeId = otherTypeRows.single[0] as String;
            String operation(int index) =>
                '48900000-0000-4000-a000-${index.toString().padLeft(12, '0')}';

            const categories = [
              'full_time',
              'part_time',
              'fixed_term',
              'temporary',
              'contractor',
            ];
            const namesEn = [
              'Synthetic Regular Employee',
              'Synthetic Part-time Worker',
              'Synthetic Fixed-term Worker',
              'Synthetic Temporary Worker',
              'Synthetic Contractor',
            ];
            const namesAr = [
              'موظف دائم اصطناعي',
              'عامل جزئي اصطناعي',
              'عامل محدد المدة اصطناعي',
              'عامل مؤقت اصطناعي',
              'متعاقد اصطناعي',
            ];
            const namesFr = [
              'Employé régulier synthétique',
              'Employé à temps partiel synthétique',
              'Employé à durée déterminée synthétique',
              'Employé temporaire synthétique',
              'Contractant synthétique',
            ];
            const codes = ['FT', 'PT', 'FIX', 'TMP', 'CTR'];
            final typeIds = <String>[];
            final typeFields = <Map<String, String>>[];
            expect((await call('GET', typesPath)).status, 401);
            expect(
              (await call(
                'GET',
                '/v1/companies/$otherCompany/employment-types',
                token: token,
              )).status,
              403,
            );

            final readerName = 'etype_reader_$suffix';
            final readerHash = await Passwords().hash(secret);
            final readerId = await owner.runTx((tx) async {
              final inserted = await tx.execute(
                Sql.named('''
                  INSERT INTO hr.app_user(username,password_hash)
                  VALUES(@name,@hash) RETURNING id::text
                '''),
                parameters: {'name': readerName, 'hash': readerHash},
              );
              final reader = inserted.single[0] as String;
              final role = 'etype_read_$suffix';
              await tx.execute(
                Sql.named('''
                  INSERT INTO hr.company_role(company_id,role_code,title)
                  VALUES(CAST(@company AS uuid),@role,'Synthetic type reader')
                '''),
                parameters: {'company': firstId, 'role': role},
              );
              await tx.execute(
                Sql.named('''
                  INSERT INTO hr.role_permission(company_id,role_code,permission)
                  VALUES(CAST(@company AS uuid),@role,'employee.read')
                '''),
                parameters: {'company': firstId, 'role': role},
              );
              await tx.execute(
                Sql.named('''
                  INSERT INTO hr.membership(company_id,user_id)
                  VALUES(CAST(@company AS uuid),CAST(@user AS uuid))
                '''),
                parameters: {'company': firstId, 'user': reader},
              );
              await tx.execute(
                Sql.named('''
                  INSERT INTO hr.user_company_role(company_id,user_id,role_code)
                  VALUES(CAST(@company AS uuid),CAST(@user AS uuid),@role)
                '''),
                parameters: {
                  'company': firstId,
                  'user': reader,
                  'role': role,
                },
              );
              return reader;
            });
            final readOnlyLogin = await call(
              'POST',
              '/v1/session',
              body: {'username': readerName, 'password': secret},
            );
            expect(readOnlyLogin.status, 201);
            final readOnlyToken = readOnlyLogin.body['token'] as String;
            final readOnlyListing = await call(
              'GET',
              typesPath,
              token: readOnlyToken,
            );
            expect(readOnlyListing.status, 200);
            expect(readOnlyListing.body['can_manage'], false);
            expect(
              (await call(
                'POST',
                typesPath,
                token: readOnlyToken,
                body: {
                  'code': 'NO${suffix.toUpperCase()}',
                  'classification': 'full_time',
                  'name_ar': 'غير مصرح',
                  'name_en': 'Unauthorized',
                  'name_fr': 'Non autorisé',
                },
                headers: {'x-operation-id': operation(40)},
              )).status,
              403,
            );

            for (var index = 0; index < categories.length; index++) {
              final fields = <String, String>{
                'code': '${codes[index]}${suffix.toUpperCase()}',
                'classification': categories[index],
                'name_ar': namesAr[index],
                'name_en': namesEn[index],
                'name_fr': namesFr[index],
              };
              typeFields.add(fields);
              final created = await call(
                'POST',
                typesPath,
                token: token,
                body: fields,
                headers: {'x-operation-id': operation(index + 1)},
              );
              expect(created.status, 201, reason: '${created.body}');
              final record =
                  created.body['employment_type'] as Map<String, dynamic>;
              expect(record['classification'], categories[index]);
              expect(record['code'], fields['code']);
              expect(record['name_ar'], namesAr[index]);
              expect(record['name_en'], namesEn[index]);
              expect(record['name_fr'], namesFr[index]);
              expect(record['version'], 1);
              typeIds.add(record['id'] as String);
              if (index == 0) {
                expect(
                  (await call(
                    'POST',
                    typesPath,
                    token: token,
                    body: fields,
                    headers: {'x-operation-id': operation(1)},
                  )).body,
                  created.body,
                );
              }
            }
            final invalidCategory = await call(
              'POST',
              typesPath,
              token: token,
              body: {
                'code': 'BAD${suffix.toUpperCase()}',
                'classification': 'seasonal_custom',
                'name_ar': 'تصنيف غير مدعوم',
                'name_en': 'Unsupported category',
                'name_fr': 'Catégorie non prise en charge',
              },
              headers: {'x-operation-id': operation(41)},
            );
            expect(invalidCategory.status, 400);
            expect(
              (await call(
                'POST',
                typesPath,
                token: token,
                body: typeFields.first,
                headers: {'x-operation-id': operation(42)},
              )).status,
              409,
            );

            final catalog = await call('GET', typesPath, token: token);
            expect(catalog.status, 200);
            expect(catalog.body['can_manage'], true);
            for (var index = 0; index < categories.length; index++) {
              final row = (catalog.body['employment_types'] as List)
                  .singleWhere((item) => item['id'] == typeIds[index]);
              expect(row['classification'], categories[index]);
              expect(row['code'], typeFields[index]['code']);
              expect(row['name_ar'], namesAr[index]);
              expect(row['name_en'], namesEn[index]);
              expect(row['name_fr'], namesFr[index]);
            }

            final employeeNo = 'TYP${suffix.toUpperCase()}';
            final employeeFields = {
              'employee_no': employeeNo,
              'hire_date': '2020-03-04',
              'personal': {
                'name_ar': 'موظف اصطناعي',
                'job_title': 'Legacy operator',
                'employment_type': 'fixed_term',
              },
              'employment_type_id': typeIds.first,
            };
            final createdEmployee = await call(
              'POST',
              '$companyPath/employees',
              token: token,
              body: employeeFields,
              headers: {'x-operation-id': operation(10)},
            );
            expect(
              createdEmployee.status,
              201,
              reason: '${createdEmployee.body}',
            );
            final employee =
                createdEmployee.body['employee'] as Map<String, dynamic>;
            final employeeId = employee['id'] as String;
            expect(employee['version'], 1);
            expect(
              employee['employment_type_assignment']['effective_from'],
              '2020-03-04',
            );
            expect(
              employee['employment_type_assignment']['classification'],
              categories.first,
            );
            expect(
              employee['employment_type_assignment']['name_en'],
              namesEn.first,
            );
            expect(employee['personal']['employment_type'], 'fixed_term');
            expect(
              (await call(
                'POST',
                '$companyPath/employees',
                token: token,
                body: employeeFields,
                headers: {'x-operation-id': operation(10)},
              )).body,
              createdEmployee.body,
            );

            final otherCompanyCreate = await call(
              'POST',
              '$companyPath/employees',
              token: token,
              body: {
                'employee_no': 'XTP${suffix.toUpperCase()}',
                'hire_date': '2020-03-04',
                'personal': {'name_ar': 'موظف رفض اصطناعي'},
                'employment_type_id': otherTypeId,
              },
              headers: {'x-operation-id': operation(43)},
            );
            expect(otherCompanyCreate.status, 409);
            final rolledBackCrossCompanyEmployee = await owner.execute(
              Sql.named('''
                SELECT count(*)::int FROM hr.employee
                WHERE company_id=CAST(@company AS uuid) AND employee_no=@number
              '''),
              parameters: {
                'company': firstId,
                'number': 'XTP${suffix.toUpperCase()}',
              },
            );
            expect(rolledBackCrossCompanyEmployee.single[0], 0);

            var currentVersion = 1;
            final effectiveDates = [
              '2020-03-04',
              '2021-05-02',
              '2022-06-03',
              '2023-07-04',
              '2024-08-05',
            ];
            for (var index = 1; index < categories.length; index++) {
              final body = {
                ...employeeFields,
                'employment_type_id': typeIds[index],
                'employment_type_effective_from': effectiveDates[index],
              };
              final update = await call(
                'PUT',
                '$companyPath/employees/$employeeId',
                token: token,
                body: body,
                headers: {
                  'x-operation-id': operation(10 + index),
                  'if-match': '$currentVersion',
                },
              );
              expect(update.status, 200, reason: '${update.body}');
              currentVersion++;
              expect(update.body['employee']['version'], currentVersion);
              expect(
                update.body['employee']['employment_type_assignment']
                    ['classification'],
                categories[index],
              );
              expect(
                update.body['employee']['employment_type_assignment']['code'],
                typeFields[index]['code'],
              );
              expect(
                update.body['employee']['employment_type_assignment']['name_en'],
                namesEn[index],
              );
              expect(
                update.body['employee']['personal']['employment_type'],
                'fixed_term',
              );
              if (index == categories.length - 1) {
                expect(
                  (await call(
                    'PUT',
                    '$companyPath/employees/$employeeId',
                    token: token,
                    body: body,
                    headers: {
                      'x-operation-id': operation(10 + index),
                      'if-match': '${currentVersion - 1}',
                    },
                  )).body,
                  update.body,
                );
              }
            }

            final employeeList = await call(
              'GET',
              '$companyPath/employees',
              token: token,
            );
            final listed = (employeeList.body['employees'] as List).singleWhere(
              (row) => row['id'] == employeeId,
            ) as Map<String, dynamic>;
            expect(
              listed['employment_type_assignment']['classification'],
              'contractor',
            );
            expect(
              listed['employment_type_assignment']['code'],
              typeFields.last['code'],
            );
            expect(listed['personal']['employment_type'], 'fixed_term');

            final historyPath =
                '$companyPath/employees/$employeeId/employment-types';
            final history = await call('GET', historyPath, token: token);
            expect(history.status, 200);
            expect(history.body['assignments'], hasLength(5));
            expect(
              (history.body['assignments'] as List)
                  .map((row) => row['effective_from']),
              [
                '2024-08-05',
                '2023-07-04',
                '2022-06-03',
                '2021-05-02',
                '2020-03-04',
              ],
            );
            expect(
              (history.body['assignments'] as List)
                  .map((row) => row['classification']),
              ['contractor', 'temporary', 'fixed_term', 'part_time', 'full_time'],
            );
            for (var index = 0; index < categories.length; index++) {
              final row = (history.body['assignments'] as List)[
                categories.length - 1 - index
              ];
              expect(row['code'], typeFields[index]['code']);
              expect(row['name_ar'], namesAr[index]);
              expect(row['name_en'], namesEn[index]);
              expect(row['name_fr'], namesFr[index]);
            }
            expect(
              (history.body['assignments'] as List).last['name_en'],
              namesEn.first,
            );

            final missingDate = await call(
              'PUT',
              '$companyPath/employees/$employeeId',
              token: token,
              body: {...employeeFields, 'employment_type_id': typeIds.first},
              headers: {
                'x-operation-id': operation(44),
                'if-match': '$currentVersion',
              },
            );
            expect(missingDate.status, 400);
            final staleUpdate = await call(
              'PUT',
              '$companyPath/employees/$employeeId',
              token: token,
              body: {
                ...employeeFields,
                'employment_type_id': typeIds.first,
                'employment_type_effective_from': '2025-01-01',
              },
              headers: {
                'x-operation-id': operation(45),
                'if-match': '${currentVersion - 1}',
              },
            );
            expect(staleUpdate.status, 409);

            final standaloneBody = {
              'employment_type_id': typeIds[1],
              'effective_from': '2025-01-01',
            };
            final standaloneAssignment = await call(
              'POST',
              historyPath,
              token: token,
              body: standaloneBody,
              headers: {
                'x-operation-id': operation(46),
                'if-match': '$currentVersion',
              },
            );
            expect(standaloneAssignment.status, 201);
            expect(
              standaloneAssignment.body['assignment']['employee_version'],
              currentVersion + 1,
            );
            expect(
              (await call(
                'POST',
                historyPath,
                token: token,
                body: standaloneBody,
                headers: {
                  'x-operation-id': operation(46),
                  'if-match': '$currentVersion',
                },
              )).body,
              standaloneAssignment.body,
            );
            expect(
              (await call(
                'POST',
                historyPath,
                token: token,
                body: {
                  'employment_type_id': typeIds[2],
                  'effective_from': '2026-01-01',
                },
                headers: {
                  'x-operation-id': operation(47),
                  'if-match': '$currentVersion',
                },
              )).status,
              409,
            );
            final historyAfterStandalone = await call(
              'GET',
              historyPath,
              token: token,
            );
            expect(historyAfterStandalone.body['assignments'], hasLength(6));
            expect(
              historyAfterStandalone.body['assignments'].first['effective_from'],
              '2025-01-01',
            );

            final editedType = await call(
              'PUT',
              '$typesPath/${typeIds.first}',
              token: token,
              body: {
                ...typeFields.first,
                'name_en': 'Renamed Regular Type',
              },
              headers: {'x-operation-id': operation(48), 'if-match': '1'},
            );
            expect(editedType.status, 200);
            expect(editedType.body['employment_type']['version'], 2);
            expect(
              (await call(
                'PUT',
                '$typesPath/${typeIds.first}',
                token: token,
                body: typeFields.first,
                headers: {'x-operation-id': operation(52), 'if-match': '1'},
              )).status,
              409,
            );
            final archivedType = await call(
              'DELETE',
              '$typesPath/${typeIds.first}',
              token: token,
              headers: {'x-operation-id': operation(49), 'if-match': '2'},
            );
            expect(archivedType.status, 200);
            expect(archivedType.body['employment_type']['archived'], true);
            final catalogAfterArchive = await call(
              'GET',
              typesPath,
              token: token,
            );
            final archivedRecord =
                (catalogAfterArchive.body['employment_types'] as List)
                    .singleWhere((row) => row['id'] == typeIds.first);
            expect(archivedRecord['archived'], true);
            final historyAfterArchive = await call(
              'GET',
              historyPath,
              token: token,
            );
            expect(
              (historyAfterArchive.body['assignments'] as List).last['name_en'],
              namesEn.first,
            );
            expect(
              (historyAfterArchive.body['assignments'] as List).last
                  ['classification'],
              categories.first,
            );
            final archivedEmployeeCreate = await call(
              'POST',
              '$companyPath/employees',
              token: token,
              body: {
                'employee_no': 'ARCHTYP${suffix.toUpperCase()}',
                'hire_date': '2020-01-01',
                'personal': {'name_ar': 'موظف اختبار مؤرشف'},
                'employment_type_id': typeIds.first,
              },
              headers: {'x-operation-id': operation(50)},
            );
            expect(archivedEmployeeCreate.status, 409);
            final rolledBackArchivedEmployee = await owner.execute(
              Sql.named('''
                SELECT count(*)::int FROM hr.employee
                WHERE company_id=CAST(@company AS uuid) AND employee_no=@number
              '''),
              parameters: {
                'company': firstId,
                'number': 'ARCHTYP${suffix.toUpperCase()}',
              },
            );
            expect(rolledBackArchivedEmployee.single[0], 0);
            expect(
              (await call(
                'POST',
                historyPath,
                token: token,
                body: {
                  'employment_type_id': typeIds.first,
                  'effective_from': '2026-02-01',
                },
                headers: {
                  'x-operation-id': operation(51),
                  'if-match': '${currentVersion + 1}',
                },
              )).status,
              409,
            );

            await owner.runTx((tx) async {
              for (final table in [
                'company_creator',
                'company_write_receipt',
                'operation_receipt',
                'audit_event',
                'session',
                'user_company_role',
                'permission_grant',
                'membership',
              ]) {
                await tx.execute(
                  Sql.named(
                    'DELETE FROM hr.$table WHERE user_id=CAST(@id AS uuid)',
                  ),
                  parameters: {'id': readerId},
                );
              }
              await tx.execute(
                Sql.named('DELETE FROM hr.app_user WHERE id=CAST(@id AS uuid)'),
                parameters: {'id': readerId},
              );
              await tx.execute(
                Sql.named('''
                  DELETE FROM hr.role_permission
                  WHERE company_id=CAST(@company AS uuid) AND role_code=@role
                '''),
                parameters: {
                  'company': firstId,
                  'role': 'etype_read_$suffix',
                },
              );
              await tx.execute(
                Sql.named('''
                  DELETE FROM hr.company_role
                  WHERE company_id=CAST(@company AS uuid) AND role_code=@role
                '''),
                parameters: {
                  'company': firstId,
                  'role': 'etype_read_$suffix',
                },
              );
            });
          },
        );
      });

      group('company-scoped member roles', () {
        test(
          'lists, assigns, audits and protects fixed company roles',
          () async {
            final login = await call(
              'POST',
              '/v1/session',
              body: {'username': user, 'password': secret},
            );
            final token = login.body['token'] as String;
            final companyPath = '/v1/companies/$firstId';
            final rolesPath = '$companyPath/roles';
            final membersPath = '$companyPath/members';
            final otherCompany = (await owner.execute(
              "SELECT id::text FROM hr.company WHERE code='SYNTH_B'",
            )).single.first as String;
            final crossCompanyName = 'role_target_$suffix';
            final crossCompanyHash = await Passwords().hash(secret);
            final crossCompanyUserId = await owner.runTx((tx) async {
              final inserted = await tx.execute(
                Sql.named('''
                  INSERT INTO hr.app_user(username,password_hash)
                  VALUES(@name,@hash) RETURNING id::text
                '''),
                parameters: {
                  'name': crossCompanyName,
                  'hash': crossCompanyHash,
                },
              );
              final member = inserted.single[0] as String;
              await tx.execute(
                Sql.named('''
                  INSERT INTO hr.membership(company_id,user_id)
                  VALUES(CAST(@company AS uuid),CAST(@user AS uuid))
                '''),
                parameters: {'company': otherCompany, 'user': member},
              );
              return member;
            });
            const deniedWriteOp = '49000000-0000-4000-a000-000000000001';
            const targetAdminOp = '49000000-0000-4000-a000-000000000002';
            const targetAdminReplayOp =
                '49000000-0000-4000-a000-000000000002';
            const staleTargetOp = '49000000-0000-4000-a000-000000000004';
            const invalidRoleOp = '49000000-0000-4000-a000-000000000005';
            const removeLastAdminOp = '49000000-0000-4000-a000-000000000006';
            const managerAdminOp = '49000000-0000-4000-a000-000000000007';
            const restoreTargetOp = '49000000-0000-4000-a000-000000000008';
            const removeManagerAdminOp =
                '49000000-0000-4000-a000-000000000009';
            const secondTargetAdminOp =
                '49000000-0000-4000-a000-000000000010';
            const managerRevokeAdminOp =
                '49000000-0000-4000-a000-000000000011';
            const noOpRoleSetOp = '49000000-0000-4000-a000-000000000012';
            const crossCompanyTargetOp =
                '49000000-0000-4000-a000-000000000013';
            const nonMemberTargetOp =
                '49000000-0000-4000-a000-000000000014';
            final unknownMember = '99000000-0000-4000-a000-000000000099';

            final existingAdminRole = await owner.execute(
              Sql.named('''
                SELECT EXISTS(
                  SELECT 1 FROM hr.company_role
                  WHERE company_id=CAST(@company AS uuid) AND role_code='administrator'
                )
              '''),
              parameters: {'company': firstId},
            );
            final administratorRoleWasPresent =
                existingAdminRole.single[0] == true;
            final existingAdminAssignments = await owner.execute(
              Sql.named('''
                SELECT count(*)::int FROM hr.user_company_role
                WHERE company_id=CAST(@company AS uuid) AND role_code='administrator'
              '''),
              parameters: {'company': firstId},
            );
            expect(existingAdminAssignments.single[0], 0);

            await owner.runTx((tx) async {
              if (!administratorRoleWasPresent) {
                await tx.execute(
                  Sql.named('''
                    INSERT INTO hr.company_role(company_id,role_code,title)
                    VALUES(CAST(@company AS uuid),'administrator','Administrator')
                  '''),
                  parameters: {'company': firstId},
                );
              }
            });

            try {
              final readOnlyRoles = await call('GET', rolesPath, token: token);
              expect(readOnlyRoles.status, 200);
              expect(readOnlyRoles.body['can_manage'], false);
              final readOnlyMembers = await call(
                'GET',
                membersPath,
                token: token,
              );
              expect(readOnlyMembers.status, 200);
              expect(readOnlyMembers.body['can_manage'], false);
              expect(
                (await call(
                  'PUT',
                  '$membersPath/$approverId/roles',
                  token: token,
                  body: {'roles': ['test_reader']},
                  headers: {
                    'x-operation-id': deniedWriteOp,
                    'if-match': '1',
                  },
                )).status,
                403,
              );

              expect(
                (await call(
                  'GET',
                  '/v1/companies/$otherCompany/roles',
                  token: token,
                )).status,
                403,
              );
              expect(
                (await call(
                  'GET',
                  '/v1/companies/$otherCompany/members',
                  token: token,
                )).status,
                403,
              );

              await owner.runTx((tx) async {
                await tx.execute(
                  Sql.named('''
                    INSERT INTO hr.role_permission(company_id,role_code,permission)
                    VALUES(CAST(@company AS uuid),'test_reader','company.manage')
                    ON CONFLICT DO NOTHING
                  '''),
                  parameters: {'company': firstId},
                );
              });

              final roleCatalog = await call('GET', rolesPath, token: token);
              expect(roleCatalog.status, 200);
              expect(roleCatalog.body['can_manage'], true);
              final roles = roleCatalog.body['roles'] as List;
              expect(
                roles.any((row) => row['role_code'] == 'test_reader'),
                isTrue,
              );
              expect(
                roles.any((row) => row['role_code'] == 'test_approver'),
                isTrue,
              );
              expect(
                roles.any((row) => row['role_code'] == 'administrator'),
                isTrue,
              );
              final members = await call('GET', membersPath, token: token);
              expect(members.status, 200);
              final memberRows = members.body['members'] as List;
              final target = memberRows.singleWhere(
                (row) => row['user_id'] == approverId,
              );
              expect(target['role_version'], 1);
              expect(target['roles'], contains('test_approver'));
              expect(
                memberRows.any(
                  (row) => row['user_id'] == crossCompanyUserId,
                ),
                isFalse,
              );

              final unknownRole = await call(
                'PUT',
                '$membersPath/$approverId/roles',
                token: token,
                body: {'roles': ['not_a_company_role']},
                headers: {
                  'x-operation-id': invalidRoleOp,
                  'if-match': '1',
                },
              );
              expect(unknownRole.status, 400);
              expect(
                (await call(
                  'PUT',
                  '$membersPath/$crossCompanyUserId/roles',
                  token: token,
                  body: {'roles': ['test_reader']},
                  headers: {
                    'x-operation-id': crossCompanyTargetOp,
                    'if-match': '1',
                  },
                )).status,
                404,
              );
              expect(
                (await call(
                  'PUT',
                  '$membersPath/$unknownMember/roles',
                  token: token,
                  body: {'roles': ['test_reader']},
                  headers: {
                    'x-operation-id': nonMemberTargetOp,
                    'if-match': '1',
                  },
                )).status,
                404,
              );

              final assignedAdministrator = await call(
                'PUT',
                '$membersPath/$approverId/roles',
                token: token,
                body: {'roles': ['administrator']},
                headers: {
                  'x-operation-id': targetAdminOp,
                  'if-match': '1',
                },
              );
              expect(assignedAdministrator.status, 200);
              expect(assignedAdministrator.body['role_version'], 2);
              expect(assignedAdministrator.body['roles'], ['administrator']);
              expect(
                (await call(
                  'PUT',
                  '$membersPath/$approverId/roles',
                  token: token,
                  body: {'roles': ['administrator']},
                  headers: {
                    'x-operation-id': targetAdminReplayOp,
                    'if-match': '1',
                  },
                )).body,
                assignedAdministrator.body,
              );
              // Reusing the successful assignment operation with different
              // input conflicts without changing the role set.
              final conflictingReplay = await call(
                'PUT',
                '$membersPath/$approverId/roles',
                token: token,
                body: {'roles': ['test_reader']},
                headers: {
                  'x-operation-id': targetAdminOp,
                  'if-match': '1',
                },
              );
              expect(conflictingReplay.status, 409);

              final stateAfterReplay = await call(
                'GET',
                membersPath,
                token: token,
              );
              final targetAfterReplay =
                  (stateAfterReplay.body['members'] as List).singleWhere(
                    (row) => row['user_id'] == approverId,
                  );
              expect(targetAfterReplay['roles'], ['administrator']);
              expect(targetAfterReplay['role_version'], 2);

              final staleTarget = await call(
                'PUT',
                '$membersPath/$approverId/roles',
                token: token,
                body: {'roles': ['test_approver']},
                headers: {
                  'x-operation-id': staleTargetOp,
                  'if-match': '1',
                },
              );
              expect(staleTarget.status, 409);
              final firstAssignmentAudit = await owner.execute(
                Sql.named('''
                  SELECT action,resource_id::text,
                    details->'previous_roles'->>0,
                    details->'new_roles'->>0,details->>'role_version'
                  FROM hr.audit_event
                  WHERE company_id=CAST(@company AS uuid)
                    AND user_id=CAST(@actor AS uuid)
                    AND action='company.member.roles_changed'
                    AND resource_id=CAST(@target AS uuid)
                  ORDER BY id
                '''),
                parameters: {
                  'company': firstId,
                  'actor': id,
                  'target': approverId,
                },
              );
              expect(firstAssignmentAudit, hasLength(1));
              expect(firstAssignmentAudit.single[0], 'company.member.roles_changed');
              expect(firstAssignmentAudit.single[1], approverId);
              expect(firstAssignmentAudit.single[2], 'test_approver');
              expect(firstAssignmentAudit.single[3], 'administrator');
              expect(firstAssignmentAudit.single[4], '2');

              final lastAdminDenied = await call(
                'PUT',
                '$membersPath/$approverId/roles',
                token: token,
                body: {'roles': ['test_approver']},
                headers: {
                  'x-operation-id': removeLastAdminOp,
                  'if-match': '2',
                },
              );
              expect(lastAdminDenied.status, 409);
              expect(lastAdminDenied.body['error'], 'last_administrator');
              final stateAfterLastAdminDeny = await call(
                'GET',
                membersPath,
                token: token,
              );
              final targetAfterLastAdminDeny =
                  (stateAfterLastAdminDeny.body['members'] as List).singleWhere(
                    (row) => row['user_id'] == approverId,
                  );
              expect(targetAfterLastAdminDeny['roles'], ['administrator']);
              expect(targetAfterLastAdminDeny['role_version'], 2);

              final managerAlsoAdmin = await call(
                'PUT',
                '$membersPath/$id/roles',
                token: token,
                body: {
                  'roles': ['administrator', 'test_reader'],
                },
                headers: {
                  'x-operation-id': managerAdminOp,
                  'if-match': '1',
                },
              );
              expect(managerAlsoAdmin.status, 200);
              expect(managerAlsoAdmin.body['role_version'], 2);
              expect(
                managerAlsoAdmin.body['roles'],
                containsAll(['administrator', 'test_reader']),
              );
              final targetRestored = await call(
                'PUT',
                '$membersPath/$approverId/roles',
                token: token,
                body: {'roles': ['test_approver']},
                headers: {
                  'x-operation-id': restoreTargetOp,
                  'if-match': '2',
                },
              );
              expect(targetRestored.status, 200);
              expect(targetRestored.body['role_version'], 3);
              final finalAdminDenied = await call(
                'PUT',
                '$membersPath/$id/roles',
                token: token,
                body: {'roles': ['test_reader']},
                headers: {
                  'x-operation-id': removeManagerAdminOp,
                  'if-match': '2',
                },
              );
              expect(finalAdminDenied.status, 409);
              expect(finalAdminDenied.body['error'], 'last_administrator');

              final targetAdminRestored = await call(
                'PUT',
                '$membersPath/$approverId/roles',
                token: token,
                body: {'roles': ['administrator']},
                headers: {
                  'x-operation-id': secondTargetAdminOp,
                  'if-match': '3',
                },
              );
              expect(targetAdminRestored.status, 200);
              expect(targetAdminRestored.body['role_version'], 4);
              final managerAdminRemoved = await call(
                'PUT',
                '$membersPath/$id/roles',
                token: token,
                body: {'roles': ['test_reader']},
                headers: {
                  'x-operation-id': managerRevokeAdminOp,
                  'if-match': '2',
                },
              );
              expect(managerAdminRemoved.status, 200);
              expect(managerAdminRemoved.body['role_version'], 3);
              final sameRoleSet = await call(
                'PUT',
                '$membersPath/$approverId/roles',
                token: token,
                body: {'roles': ['administrator']},
                headers: {
                  'x-operation-id': noOpRoleSetOp,
                  'if-match': '4',
                },
              );
              expect(sameRoleSet.status, 200);
              expect(sameRoleSet.body['role_version'], 4);
              final finalAudit = await owner.execute(
                Sql.named('''
                  SELECT action,resource_id::text,details->>'role_version'
                  FROM hr.audit_event
                  WHERE company_id=CAST(@company AS uuid)
                    AND user_id=CAST(@actor AS uuid)
                    AND action='company.member.roles_changed'
                  ORDER BY id
                '''),
                parameters: {'company': firstId, 'actor': id},
              );
              expect(finalAudit.length, 5);
              expect(
                finalAudit.every((row) => row[0] == 'company.member.roles_changed'),
                isTrue,
              );
              expect(finalAudit.last[1], approverId);
              expect(finalAudit.last[2], '4');
            } finally {
              await owner.runTx((tx) async {
                await tx.execute(
                  Sql.named('''
                    DELETE FROM hr.user_company_role
                    WHERE company_id=CAST(@company AS uuid)
                      AND user_id IN (CAST(@actor AS uuid),CAST(@approver AS uuid))
                  '''),
                  parameters: {
                    'company': firstId,
                    'actor': id,
                    'approver': approverId,
                  },
                );
                await tx.execute(
                  Sql.named('''
                    INSERT INTO hr.user_company_role(company_id,user_id,role_code)
                    VALUES(CAST(@company AS uuid),CAST(@actor AS uuid),'test_reader'),
                      (CAST(@company AS uuid),CAST(@approver AS uuid),'test_approver')
                  '''),
                  parameters: {
                    'company': firstId,
                    'actor': id,
                    'approver': approverId,
                  },
                );
                await tx.execute(
                  Sql.named('''
                    DELETE FROM hr.role_permission
                    WHERE company_id=CAST(@company AS uuid)
                      AND role_code='test_reader' AND permission='company.manage'
                  '''),
                  parameters: {'company': firstId},
                );
                await tx.execute(
                  Sql.named('''
                    DELETE FROM hr.membership
                    WHERE company_id=CAST(@company AS uuid)
                      AND user_id=CAST(@user AS uuid)
                  '''),
                  parameters: {'company': otherCompany, 'user': crossCompanyUserId},
                );
                await tx.execute(
                  Sql.named('DELETE FROM hr.app_user WHERE id=CAST(@user AS uuid)'),
                  parameters: {'user': crossCompanyUserId},
                );
                if (!administratorRoleWasPresent) {
                  await tx.execute(
                    Sql.named('''
                      DELETE FROM hr.role_permission
                      WHERE company_id=CAST(@company AS uuid)
                        AND role_code='administrator'
                    '''),
                    parameters: {'company': firstId},
                  );
                  await tx.execute(
                    Sql.named('''
                      DELETE FROM hr.company_role
                      WHERE company_id=CAST(@company AS uuid)
                        AND role_code='administrator'
                    '''),
                    parameters: {'company': firstId},
                  );
                }
              });
            }
          },
        );
        test('attendance data follows employee and device branch scopes', () async {
          final managerLogin = await call(
            'POST',
            '/v1/session',
            body: {'username': user, 'password': secret},
          );
          final managerToken = managerLogin.body['token'] as String;
          final company = firstId!;
          final companyPath = '/v1/companies/$company';
          final attendancePath = '$companyPath/attendance';
          final createdBranches = <String>[];
          Future<String> createBranch(String code, String name) async {
            final response = await call(
              'POST',
              '$companyPath/branches',
              token: managerToken,
              body: {
                'code': code,
                'name_ar': 'فرع حضور اختبار',
                'name_en': name,
                'name_fr': 'Succursale présence test',
              },
              headers: {'x-operation-id': '49500000-0000-4000-a000-${createdBranches.length.toString().padLeft(12, '0')}'},
            );
            expect(response.status, 201, reason: '${response.body}');
            final branch = response.body['branch']['id'] as String;
            createdBranches.add(branch);
            extraBranchIds.add(branch);
            return branch;
          }

          final branchA = await createBranch(
            'AA${suffix.substring(0, 8).toUpperCase()}',
            'Attendance Scope Alpha',
          );
          final branchB = await createBranch(
            'AB${suffix.substring(0, 8).toUpperCase()}',
            'Attendance Scope Beta',
          );
          Future<String> createEmployee(String employeeNo, String? branch) async {
            final response = await call(
              'POST',
              '$companyPath/employees',
              token: managerToken,
              body: {
                'employee_no': employeeNo,
                'hire_date': '2020-01-01',
                'branch_id': branch,
                'personal': {'name_ar': 'موظف حضور نطاق'},
              },
              headers: {
                'x-operation-id': '49510000-0000-4000-a000-${employeeIds.length.toString().padLeft(12, '0')}',
              },
            );
            expect(response.status, 201, reason: '${response.body}');
            final employee = response.body['employee']['id'] as String;
            employeeIds.add(employee);
            return employee;
          }

          final employeeA = await createEmployee(
            'AA${suffix.substring(0, 8).toUpperCase()}',
            branchA,
          );
          final secondEmployeeA = await createEmployee(
            'AC${suffix.substring(0, 8).toUpperCase()}',
            branchA,
          );
          final employeeB = await createEmployee(
            'AB${suffix.substring(0, 8).toUpperCase()}',
            branchB,
          );
          final companyOnlyEmployee = await createEmployee(
            'AN${suffix.substring(0, 8).toUpperCase()}',
            null,
          );
          final managerHash = (await owner.execute(
            Sql.named('SELECT password_hash FROM hr.app_user WHERE id=CAST(@id AS uuid)'),
            parameters: {'id': id},
          )).single.first as String;
          final branchActorRow = await owner.execute(
            Sql.named('INSERT INTO hr.app_user(username,password_hash) VALUES(@username,@hash) RETURNING id::text'),
            parameters: {
              'username': 'attendance_branch_$suffix',
              'hash': managerHash,
            },
          );
          final branchActor = branchActorRow.single.first as String;
          final role = 'attendance_scope_$suffix';
          await owner.runTx((tx) async {
            await tx.execute(
              Sql.named('INSERT INTO hr.membership(company_id,user_id) VALUES(CAST(@company AS uuid),CAST(@actor AS uuid))'),
              parameters: {'company': company, 'actor': branchActor},
            );
            await tx.execute(
              Sql.named('INSERT INTO hr.company_role(company_id,role_code,title) VALUES(CAST(@company AS uuid),@role,@title)'),
              parameters: {
                'company': company,
                'role': role,
                'title': 'Synthetic attendance branch manager',
              },
            );
            await tx.execute(
              Sql.named('''
                INSERT INTO hr.role_permission(company_id,role_code,permission)
                VALUES(CAST(@company AS uuid),@role,'employee.read'),
                  (CAST(@company AS uuid),@role,'employee.manage'),
                  (CAST(@company AS uuid),@role,'employee.read_sensitive')
              '''),
              parameters: {'company': company, 'role': role},
            );
            await tx.execute(
              Sql.named('''
                INSERT INTO hr.user_branch_role(company_id,branch_id,user_id,role_code,created_by)
                VALUES(CAST(@company AS uuid),CAST(@branch AS uuid),CAST(@actor AS uuid),@role,CAST(@creator AS uuid))
              '''),
              parameters: {
                'company': company,
                'branch': branchA,
                'actor': branchActor,
                'role': role,
                'creator': id,
              },
            );
          });
          try {
            final createdDevice = await call(
              'POST',
              '$attendancePath/devices',
              token: managerToken,
              body: {
                'name': 'Synthetic scoped attendance clock',
                'manufacturer': 'generic',
                'model': 'Scope fixture',
                'serial_number': 'SCOPE-$suffix',
                'branch_id': branchA,
              },
              headers: {
                'x-operation-id': '49530000-0000-4000-a000-000000000001',
              },
            );
            expect(createdDevice.status, 201, reason: '${createdDevice.body}');
            final deviceId = createdDevice.body['device']['id'] as String;
            final companyDevice = await call(
              'POST',
              '$attendancePath/devices',
              token: managerToken,
              body: {
                'name': 'Synthetic company attendance clock',
                'manufacturer': 'generic',
                'model': 'Company scope fixture',
                'serial_number': 'COMPANY-$suffix',
                'branch_id': null,
              },
              headers: {
                'x-operation-id': '49530000-0000-4000-a000-000000000006',
              },
            );
            expect(companyDevice.status, 201);
            final companyDeviceId =
                companyDevice.body['device']['id'] as String;
            final createdMapping = await call(
              'POST',
              '$attendancePath/devices/$deviceId/mappings',
              token: managerToken,
              body: {
                'external_user_code': 'SCOPE-CLOCK-$suffix',
                'employee_id': employeeA,
              },
              headers: {
                'x-operation-id': '49530000-0000-4000-a000-000000000002',
              },
            );
            expect(createdMapping.status, 201);
            final branchLogin = await call(
              'POST',
              '/v1/session',
              body: {
                'username': 'attendance_branch_$suffix',
                'password': secret,
              },
            );
            expect(branchLogin.status, 201);
            final branchToken = branchLogin.body['token'] as String;
            final scopedDevices = await call(
              'GET',
              '$attendancePath/devices',
              token: branchToken,
            );
            expect(scopedDevices.status, 200);
            expect(scopedDevices.body['devices'], hasLength(1));
            expect(scopedDevices.body['devices'].single['id'], deviceId);
            expect(scopedDevices.body['devices'].single['branch_id'], branchA);
            final deviceRlsRows = await runtime.runTx((tx) async {
              await tx.execute(
                Sql.named("SELECT set_config('hr.actor_id',@actor,true)"),
                parameters: {'actor': branchActor},
              );
              return tx.execute(
                Sql.named('''
                  SELECT
                    (SELECT count(*)::int FROM hr.attendance_device
                      WHERE company_id=CAST(@company AS uuid)
                        AND id=CAST(@branch_device AS uuid)),
                    (SELECT count(*)::int FROM hr.attendance_device
                      WHERE company_id=CAST(@company AS uuid)
                        AND id=CAST(@company_device AS uuid)),
                    (SELECT count(*)::int FROM hr.attendance_device_employee_mapping
                      WHERE company_id=CAST(@company AS uuid)
                        AND device_id=CAST(@branch_device AS uuid))
                '''),
                parameters: {
                  'company': company,
                  'branch_device': deviceId,
                  'company_device': companyDeviceId,
                },
              );
            });
            expect(deviceRlsRows.single.toList(), [1, 0, 1]);
            for (final companyDeviceRead in [
              '$attendancePath/devices/$companyDeviceId/logs',
              '$attendancePath/devices/$companyDeviceId/mappings',
            ]) {
              final denied = await call(
                'GET',
                companyDeviceRead,
                token: branchToken,
              );
              expect(denied.status, 403, reason: '$companyDeviceRead');
            }
            final companyDeviceSettings = await call(
              'POST',
              '$attendancePath/devices/$companyDeviceId/communication',
              token: branchToken,
              body: {'host': null, 'port': null, 'timeout_seconds': 2},
              headers: {
                'x-operation-id': '49550000-0000-4000-a000-000000000003',
              },
            );
            expect(companyDeviceSettings.status, 403);
            final companyDeviceImport = await call(
              'POST',
              '$attendancePath/devices/$companyDeviceId/import',
              token: branchToken,
              body: {
                'format': 'csv',
                'records': [
                  {
                    'external_user_code': 'COMPANY-SCOPE-UNKNOWN',
                    'occurred_at': '2035-01-01T09:00:00+03:00',
                    'direction': 'in',
                    'source_key': 'company-device-scope-denial',
                  },
                ],
              },
              headers: {
                'x-operation-id': '49550000-0000-4000-a000-000000000007',
              },
            );
            expect(companyDeviceImport.status, 403);
            final deviceImportBody = {
              'format': 'csv',
              'records': [
                {
                  'external_user_code': 'SCOPE-CLOCK-$suffix',
                  'occurred_at': '2035-01-01T09:00:00+03:00',
                  'direction': 'in',
                  'source_key': 'scope-mapped-$suffix',
                },
                {
                  'external_user_code': 'SCOPE-UNKNOWN-$suffix',
                  'occurred_at': '2035-01-01T09:05:00+03:00',
                  'direction': 'in',
                  'source_key': 'scope-unmapped-$suffix',
                },
              ],
            };
            const deviceImportOperation =
                '49530000-0000-4000-a000-000000000003';
            final scopedDeviceImport = await call(
              'POST',
              '$attendancePath/devices/$deviceId/import',
              token: branchToken,
              body: deviceImportBody,
              headers: {'x-operation-id': deviceImportOperation},
            );
            expect(scopedDeviceImport.status, 201,
                reason: '${scopedDeviceImport.body}');
            expect(scopedDeviceImport.body['result']['imported'], 2);
            expect(scopedDeviceImport.body['result']['unmapped'], 1);

            // Add a second source branch whose device is deliberately mapped
            // to a branch-A employee. Company authorization can read both
            // contexts; a branch-A reader must satisfy both source checks.
            final branchBDeviceResponse = await call(
              'POST',
              '$attendancePath/devices',
              token: managerToken,
              body: {
                'name': 'Synthetic branch B attendance clock',
                'manufacturer': 'generic',
                'model': 'Cross-source pagination fixture',
                'serial_number': 'SCOPE-B-$suffix',
                'branch_id': branchB,
              },
              headers: {
                'x-operation-id': '49600000-0000-4000-a000-000000000001',
              },
            );
            expect(branchBDeviceResponse.status, 201,
                reason: '${branchBDeviceResponse.body}');
            final branchBDevice =
                branchBDeviceResponse.body['device']['id'] as String;
            final branchBMapping = await call(
              'POST',
              '$attendancePath/devices/$branchBDevice/mappings',
              token: managerToken,
              body: {
                'external_user_code': 'SCOPE-B-CLOCK-$suffix',
                'employee_id': employeeA,
              },
              headers: {
                'x-operation-id': '49600000-0000-4000-a000-000000000002',
              },
            );
            expect(branchBMapping.status, 201,
                reason: '${branchBMapping.body}');

            const pageDate = '2035-12-11';
            final branchAPageSource = 'pagination-branch-a-$suffix';
            final branchBPageSource = 'pagination-branch-b-$suffix';
            for (final source in [
              (
                device: deviceId,
                code: 'SCOPE-CLOCK-$suffix',
                sourceKey: branchAPageSource,
                occurredAt: '2035-12-11T09:00:00+03:00',
              ),
              (
                device: branchBDevice,
                code: 'SCOPE-B-CLOCK-$suffix',
                sourceKey: branchBPageSource,
                occurredAt: '2035-12-11T09:30:00+03:00',
              ),
            ]) {
              final importedPagePunch = await call(
                'POST',
                '$attendancePath/devices/${source.device}/import',
                token: managerToken,
                body: {
                  'format': 'csv',
                  'records': [
                    {
                      'external_user_code': source.code,
                      'occurred_at': source.occurredAt,
                      'direction': 'in',
                      'source_key': source.sourceKey,
                    },
                  ],
                },
                headers: {
                  'x-operation-id': source.device == deviceId
                      ? '49600000-0000-4000-a000-000000000003'
                      : '49600000-0000-4000-a000-000000000004',
                },
              );
              expect(importedPagePunch.status, 201,
                  reason: '${importedPagePunch.body}');
            }

            final manualPagePunches = <(String id, DateTime occurredAt)>[];
            for (final (index, occurredAt) in [
              (0, '2035-12-11T09:00:00+03:00'),
              (1, '2035-12-11T09:00:00+03:00'),
              (2, '2035-12-11T10:00:00+03:00'),
            ]) {
              final manualPagePunch = await call(
                'POST',
                '$attendancePath/punches',
                token: managerToken,
                body: {
                  'employee_id': employeeA,
                  'occurred_at': occurredAt,
                  'direction': index == 0 ? 'in' : 'out',
                  'reason': 'Synthetic pagination ordering fixture',
                },
                headers: {
                  'x-operation-id':
                      '49610000-0000-4000-a000-${index.toString().padLeft(12, '0')}',
                },
              );
              expect(manualPagePunch.status, 201,
                  reason: '${manualPagePunch.body}');
              manualPagePunches.add((
                manualPagePunch.body['event']['id'] as String,
                DateTime.parse(occurredAt).toUtc(),
              ));
            }
            final duplicateKeyPunchIds = <String>{};
            for (var index = 0; index < 4; index++) {
              const occurredAt = '2035-12-11T12:00:00+03:00';
              final duplicatePunch = await call(
                'POST',
                '$attendancePath/punches',
                token: managerToken,
                body: {
                  'employee_id': employeeA,
                  'occurred_at': occurredAt,
                  'direction': 'in',
                  'reason': 'Synthetic duplicate-key pagination fixture',
                },
                headers: {
                  'x-operation-id':
                      '49620000-0000-4000-a000-${index.toString().padLeft(12, '0')}',
                },
              );
              expect(duplicatePunch.status, 201,
                  reason: '${duplicatePunch.body}');
              final punchId = duplicatePunch.body['event']['id'] as String;
              duplicateKeyPunchIds.add(punchId);
              manualPagePunches.add((
                punchId,
                DateTime.parse(occurredAt).toUtc(),
              ));
            }

            final devicePagePunchRows = await owner.execute(
              Sql.named('''
                SELECT source_key, id::text, occurred_at
                FROM hr.attendance_punch
                WHERE company_id=CAST(@company AS uuid)
                  AND source_key IN (@branch_a,@branch_b)
              '''),
              parameters: {
                'company': company,
                'branch_a': branchAPageSource,
                'branch_b': branchBPageSource,
              },
            );
            expect(devicePagePunchRows, hasLength(2));
            final expectedPunchOrder = [
              ...manualPagePunches,
              for (final row in devicePagePunchRows)
                (
                  row[1] as String,
                  (row[2] as DateTime).toUtc(),
                ),
            ]..sort((left, right) {
                final timestampOrder = left.$2.compareTo(right.$2);
                return timestampOrder != 0
                    ? timestampOrder
                    : left.$1.compareTo(right.$1);
              });
            final expectedPunchIds = expectedPunchOrder
                .map((punch) => punch.$1)
                .toList();
            final pageQuery = '?from=$pageDate&to=$pageDate';
            final companyDefaultPunches = await call(
              'GET',
              '$attendancePath/punches$pageQuery',
              token: managerToken,
            );
            expect(companyDefaultPunches.status, 200,
                reason: '${companyDefaultPunches.body}');
            expect(companyDefaultPunches.body['limit'], 10000);
            expect(companyDefaultPunches.body['offset'], 0);
            expect(companyDefaultPunches.body['has_more'], isFalse);
            expect(companyDefaultPunches.body['next_offset'], isNull);
            expect(companyDefaultPunches.body.containsKey('total'), isFalse);
            expect(
              companyDefaultPunches.body.containsKey('total_count'),
              isFalse,
            );
            final defaultPunchIds =
                (companyDefaultPunches.body['events'] as List)
                    .map((event) => event['id'] as String)
                    .toList();
            expect(defaultPunchIds, expectedPunchIds);
            expect(defaultPunchIds, hasLength(9));
            final fullDuplicateFlags = {
              for (final event
                  in companyDefaultPunches.body['events'] as List)
                event['id'] as String: event['duplicate'] as bool,
            };
            final orderedDuplicateKeyPunchIds = expectedPunchIds
                .where(duplicateKeyPunchIds.contains)
                .toList();
            expect(orderedDuplicateKeyPunchIds, hasLength(4));
            expect(
              orderedDuplicateKeyPunchIds
                  .map((punchId) => fullDuplicateFlags[punchId])
                  .toList(),
              [false, true, true, true],
            );

            final exactLimitPunches = await call(
              'GET',
              '$attendancePath/punches$pageQuery&limit=9&offset=0',
              token: managerToken,
            );
            expect(exactLimitPunches.status, 200);
            expect(exactLimitPunches.body['events'], hasLength(9));
            expect(exactLimitPunches.body['has_more'], isFalse);
            expect(exactLimitPunches.body['next_offset'], isNull);

            final minimumLimitPunches = await call(
              'GET',
              '$attendancePath/punches$pageQuery&limit=1&offset=0',
              token: managerToken,
            );
            expect(minimumLimitPunches.status, 200);
            expect(minimumLimitPunches.body['events'], hasLength(1));
            expect(minimumLimitPunches.body['has_more'], isTrue);
            final maximumOffsetPunches = await call(
              'GET',
              '$attendancePath/punches$pageQuery&limit=1&offset=100000',
              token: managerToken,
            );
            expect(maximumOffsetPunches.status, 200);
            expect(maximumOffsetPunches.body['events'], isEmpty);
            expect(maximumOffsetPunches.body['limit'], 1);
            expect(maximumOffsetPunches.body['offset'], 100000);
            expect(maximumOffsetPunches.body['has_more'], isFalse);
            expect(maximumOffsetPunches.body['next_offset'], isNull);

            final pagedPunchIds = <String>[];
            for (var offset = 0; offset < expectedPunchIds.length; offset += 2) {
              final page = await call(
                'GET',
                '$attendancePath/punches$pageQuery&limit=2&offset=$offset',
                token: managerToken,
              );
              expect(page.status, 200);
              final pageEvents = page.body['events'] as List;
              final expectedPageLength = expectedPunchIds.length - offset < 2
                  ? expectedPunchIds.length - offset
                  : 2;
              expect(pageEvents, hasLength(expectedPageLength));
              final nextOffset = offset + expectedPageLength;
              final hasMore = nextOffset < expectedPunchIds.length;
              expect(page.body['has_more'], hasMore);
              if (hasMore) {
                expect(page.body['next_offset'], nextOffset);
              } else {
                expect(page.body['next_offset'], isNull);
              }
              pagedPunchIds.addAll(
                pageEvents.map((event) => event['id'] as String),
              );
            }
            expect(pagedPunchIds, expectedPunchIds);
            expect(pagedPunchIds.toSet(), hasLength(pagedPunchIds.length));

            final duplicateBoundaryFirstPage = await call(
              'GET',
              '$attendancePath/punches$pageQuery&limit=6&offset=0',
              token: managerToken,
            );
            final duplicateBoundarySecondPage = await call(
              'GET',
              '$attendancePath/punches$pageQuery&limit=6&offset=6',
              token: managerToken,
            );
            expect(duplicateBoundaryFirstPage.status, 200);
            expect(duplicateBoundarySecondPage.status, 200);
            final duplicateBoundaryFirstEvents =
                duplicateBoundaryFirstPage.body['events'] as List;
            final duplicateBoundarySecondEvents =
                duplicateBoundarySecondPage.body['events'] as List;
            expect(duplicateBoundaryFirstEvents, hasLength(6));
            expect(duplicateBoundarySecondEvents, hasLength(3));
            expect(
              duplicateBoundaryFirstEvents.last['id'],
              orderedDuplicateKeyPunchIds.first,
            );
            expect(
              duplicateBoundarySecondEvents.first['id'],
              orderedDuplicateKeyPunchIds[1],
            );
            for (final pageEvent in [
              ...duplicateBoundaryFirstEvents,
              ...duplicateBoundarySecondEvents,
            ]) {
              expect(
                pageEvent['duplicate'],
                fullDuplicateFlags[pageEvent['id']],
              );
            }

            final companyEmployeePunches = await call(
              'GET',
              '$attendancePath/punches$pageQuery&employee=$employeeA&limit=10',
              token: managerToken,
            );
            expect(companyEmployeePunches.status, 200);
            expect(companyEmployeePunches.body['events'], hasLength(9));
            final branchEmployeePunches = await call(
              'GET',
              '$attendancePath/punches$pageQuery&employee=$employeeA&limit=10',
              token: branchToken,
            );
            expect(branchEmployeePunches.status, 200,
                reason: '${branchEmployeePunches.body}');
            final branchPunchIds =
                (branchEmployeePunches.body['events'] as List)
                    .map((event) => event['id'] as String)
                    .toList();
            final branchADevicePunchId = devicePagePunchRows
                .singleWhere((row) => row[0] == branchAPageSource)[1] as String;
            expect(branchPunchIds, hasLength(8));
            expect(
              branchPunchIds,
              containsAll([
                ...manualPagePunches.map((punch) => punch.$1),
                branchADevicePunchId,
              ]),
            );
            final branchBDevicePunchId = devicePagePunchRows
                .singleWhere((row) => row[0] == branchBPageSource)[1] as String;
            expect(branchPunchIds, isNot(contains(branchBDevicePunchId)));
            final unfilteredBranchPunches = await call(
              'GET',
              '$attendancePath/punches$pageQuery',
              token: branchToken,
            );
            expect(unfilteredBranchPunches.status, 403);
            expect(unfilteredBranchPunches.body, {'error': 'forbidden'});
            for (final deniedPunches in [
              '$attendancePath/punches$pageQuery&employee=$employeeB',
              '$attendancePath/punches$pageQuery&employee=$companyOnlyEmployee',
            ]) {
              final denied = await call(
                'GET',
                deniedPunches,
                token: branchToken,
              );
              expect(denied.status, 403);
              expect(denied.body, {'error': 'forbidden'});
            }
            final otherCompanyPunches = await owner.execute(
              "SELECT id::text FROM hr.company WHERE code='SYNTH_B'",
            );
            final foreignCompanyPunches = await call(
              'GET',
              '/v1/companies/${otherCompanyPunches.single[0]}/attendance/punches$pageQuery',
              token: managerToken,
            );
            expect(foreignCompanyPunches.status, 403);
            expect(foreignCompanyPunches.body, {'error': 'forbidden'});

            for (final invalidQuery in [
              'limit=',
              'limit=0',
              'limit=10001',
              'limit=not-an-integer',
              'limit=1&limit=2',
              'offset=-1',
              'offset=100001',
              'offset=not-an-integer',
              'offset=0&offset=1',
              'branch_id=$branchA',
              'unexpected=value',
            ]) {
              final invalid = await call(
                'GET',
                '$attendancePath/punches$pageQuery&$invalidQuery',
                token: managerToken,
              );
              expect(invalid.status, 400, reason: invalidQuery);
            }

            final deviceLogs = await call(
              'GET',
              '$attendancePath/devices/$deviceId/logs?page=1&page_size=10',
              token: branchToken,
            );
            expect(deviceLogs.status, 200);
            expect(deviceLogs.body['logs'], isNotEmpty);
            final scopedReceipt = await owner.execute(
              Sql.named('''
                SELECT scope_branch_ids::text,
                  scope_permissions=ARRAY['employee.manage','employee.read_sensitive']::text[]
                FROM hr.operation_receipt
                WHERE company_id=CAST(@company AS uuid)
                  AND user_id=CAST(@actor AS uuid)
                  AND operation_id=CAST(@operation AS uuid)
              '''),
              parameters: {
                'company': company,
                'actor': branchActor,
                'operation': deviceImportOperation,
              },
            );
            expect(scopedReceipt.single[0], '{$branchA}');
            expect(scopedReceipt.single[1], isTrue);
            final replayedDeviceImport = await call(
              'POST',
              '$attendancePath/devices/$deviceId/import',
              token: branchToken,
              body: deviceImportBody,
              headers: {'x-operation-id': deviceImportOperation},
            );
            expect(replayedDeviceImport.status, 201);
            expect(replayedDeviceImport.body, scopedDeviceImport.body);
            final unknownCode = 'SCOPE-CROSS-$suffix';
            const crossMappingId =
                '49530000-0000-4000-a000-000000000004';
            await owner.execute(
              Sql.named('''
                INSERT INTO hr.attendance_device_employee_mapping(
                  id,company_id,device_id,external_user_fingerprint,
                  external_user_ciphertext,employee_id,mapped_by)
                VALUES(CAST(@id AS uuid),CAST(@company AS uuid),
                  CAST(@device AS uuid),@fingerprint,@ciphertext,
                  CAST(@employee AS uuid),CAST(@actor AS uuid))
              '''),
              parameters: {
                'id': crossMappingId,
                'company': company,
                'device': deviceId,
                'fingerprint': cipher.fingerprintBytes(
                  '$company:$deviceId:$unknownCode',
                ),
                'ciphertext': await cipher.encrypt(
                  {'external_user_code': unknownCode},
                  company: company,
                  employee: 'attendance-device-map:$crossMappingId',
                ),
                'employee': employeeB,
                'actor': id,
              },
            );
            final punchCountBeforeRejectedBatch = await owner.execute(
              Sql.named('SELECT count(*)::int FROM hr.attendance_punch WHERE company_id=CAST(@company AS uuid)'),
              parameters: {'company': company},
            );
            final deviceLogCountBeforeRejectedBatch = await owner.execute(
              Sql.named('SELECT count(*)::int FROM hr.attendance_device_log WHERE company_id=CAST(@company AS uuid) AND device_id=CAST(@device AS uuid)'),
              parameters: {'company': company, 'device': deviceId},
            );
            final importAuditCountBeforeRejectedBatch = await owner.execute(
              Sql.named('''
                SELECT count(*)::int FROM hr.audit_event
                WHERE company_id=CAST(@company AS uuid)
                  AND user_id=CAST(@actor AS uuid)
                  AND resource_id=CAST(@device AS uuid)
                  AND action='attendance.device_import_completed'
              '''),
              parameters: {
                'company': company,
                'actor': branchActor,
                'device': deviceId,
              },
            );
            expect(importAuditCountBeforeRejectedBatch.single.first, 1);
            // Even a manager assigned on both source and target branches may
            // not import a target employee's punches through a device owned
            // by the other branch.
            await owner.execute(
              Sql.named('''
                INSERT INTO hr.user_branch_role(company_id,branch_id,user_id,role_code,created_by)
                VALUES(CAST(@company AS uuid),CAST(@branch AS uuid),
                  CAST(@actor AS uuid),@role,CAST(@creator AS uuid))
              '''),
              parameters: {
                'company': company,
                'branch': branchB,
                'actor': branchActor,
                'role': role,
                'creator': id,
              },
            );
            final mixedBranchImport = await call(
              'POST',
              '$attendancePath/devices/$deviceId/import',
              token: branchToken,
              body: {
                'format': 'csv',
                'records': [
                  {
                    'external_user_code': 'SCOPE-CLOCK-$suffix',
                    'occurred_at': '2035-01-02T09:00:00+03:00',
                    'direction': 'in',
                    'source_key': 'valid-before-cross-$suffix',
                  },
                  {
                    'external_user_code': unknownCode,
                    'occurred_at': '2035-01-02T09:05:00+03:00',
                    'direction': 'in',
                    'source_key': 'cross-branch-target-$suffix',
                  },
                ],
              },
              headers: {
                'x-operation-id': '49530000-0000-4000-a000-000000000005',
              },
            );
            expect(mixedBranchImport.status, 409,
                reason: '${mixedBranchImport.body}');
            expect(mixedBranchImport.body['error'], 'attendance_conflict');
            final punchCountAfterRejectedBatch = await owner.execute(
              Sql.named('SELECT count(*)::int FROM hr.attendance_punch WHERE company_id=CAST(@company AS uuid)'),
              parameters: {'company': company},
            );
            expect(
              punchCountAfterRejectedBatch.single.first,
              punchCountBeforeRejectedBatch.single.first,
            );
            final deviceLogCountAfterRejectedBatch = await owner.execute(
              Sql.named('SELECT count(*)::int FROM hr.attendance_device_log WHERE company_id=CAST(@company AS uuid) AND device_id=CAST(@device AS uuid)'),
              parameters: {'company': company, 'device': deviceId},
            );
            expect(
              deviceLogCountAfterRejectedBatch.single.first,
              deviceLogCountBeforeRejectedBatch.single.first,
            );
            final importAuditCountAfterRejectedBatch = await owner.execute(
              Sql.named('''
                SELECT count(*)::int FROM hr.audit_event
                WHERE company_id=CAST(@company AS uuid)
                  AND user_id=CAST(@actor AS uuid)
                  AND resource_id=CAST(@device AS uuid)
                  AND action='attendance.device_import_completed'
              '''),
              parameters: {
                'company': company,
                'actor': branchActor,
                'device': deviceId,
              },
            );
            expect(
              importAuditCountAfterRejectedBatch.single.first,
              importAuditCountBeforeRejectedBatch.single.first,
            );
            final deniedBatchReceipt = await owner.execute(
              Sql.named('''
                SELECT count(*)::int FROM hr.operation_receipt
                WHERE company_id=CAST(@company AS uuid)
                  AND user_id=CAST(@actor AS uuid)
                  AND operation_id=CAST(@operation AS uuid)
              '''),
              parameters: {
                'company': company,
                'actor': branchActor,
                'operation': '49530000-0000-4000-a000-000000000005',
              },
            );
            expect(deniedBatchReceipt.single.first, 0);
            await owner.execute(
              Sql.named('''
                DELETE FROM hr.user_branch_role
                WHERE company_id=CAST(@company AS uuid)
                  AND branch_id=CAST(@branch AS uuid)
                  AND user_id=CAST(@actor AS uuid)
              '''),
              parameters: {
                'company': company,
                'branch': branchB,
                'actor': branchActor,
              },
            );
            await owner.execute(
              Sql.named("DELETE FROM hr.role_permission WHERE company_id=CAST(@company AS uuid) AND role_code=@role AND permission='employee.read_sensitive'"),
              parameters: {'company': company, 'role': role},
            );
            final revokedReceiptReplay = await call(
              'POST',
              '$attendancePath/devices/$deviceId/import',
              token: branchToken,
              body: deviceImportBody,
              headers: {'x-operation-id': deviceImportOperation},
            );
            expect(revokedReceiptReplay.status, 403);
            final importReceiptCount = await owner.execute(
              Sql.named('''
                SELECT count(*)::int FROM hr.operation_receipt
                WHERE company_id=CAST(@company AS uuid)
                  AND user_id=CAST(@actor AS uuid)
                  AND operation_id=CAST(@operation AS uuid)
              '''),
              parameters: {
                'company': company,
                'actor': branchActor,
                'operation': deviceImportOperation,
              },
            );
            expect(importReceiptCount.single.first, 1);
            await owner.execute(
              Sql.named('''
                INSERT INTO hr.role_permission(company_id,role_code,permission)
                VALUES(CAST(@company AS uuid),@role,'employee.read_sensitive')
              '''),
              parameters: {'company': company, 'role': role},
            );
            final branchUnmapped = await call(
              'GET',
              '$attendancePath/unmapped?branch_id=$branchA&page=1&page_size=10',
              token: branchToken,
            );
            expect(branchUnmapped.status, 200,
                reason: '${branchUnmapped.body}');
            expect(branchUnmapped.body['branch_id'], branchA);
            expect(branchUnmapped.body['page'], 1);
            expect(branchUnmapped.body['page_size'], 10);
            expect(branchUnmapped.body['total'], 1);
            expect(branchUnmapped.body['total_pages'], 1);
            expect(
              (branchUnmapped.body['events'] as List).any(
                (event) => event['device_id'] == deviceId,
              ),
              isTrue,
            );
            final mappedPunch = await owner.execute(
              Sql.named('''
                SELECT id::text FROM hr.attendance_punch
                WHERE company_id=CAST(@company AS uuid)
                  AND device_id=CAST(@device AS uuid)
                  AND source_key=@source_key
              '''),
              parameters: {
                'company': company,
                'device': deviceId,
                'source_key': 'scope-mapped-$suffix',
              },
            );
            final correctionBody = {
              'punch_id': mappedPunch.single.first,
              'proposed_at': '2035-01-01T09:02:00+03:00',
              'proposed_direction': 'in',
              'reason': 'Synthetic branch scoped correction',
            };
            const correctionOperation =
                '49540000-0000-4000-a000-000000000001';
            final correction = await call(
              'POST',
              '$attendancePath/corrections',
              token: branchToken,
              body: correctionBody,
              headers: {'x-operation-id': correctionOperation},
            );
            expect(correction.status, 201, reason: '${correction.body}');
            final correctionReplay = await call(
              'POST',
              '$attendancePath/corrections',
              token: branchToken,
              body: correctionBody,
              headers: {'x-operation-id': correctionOperation},
            );
            expect(correctionReplay.status, 201);
            expect(correctionReplay.body, correction.body);
            final correctionId = correction.body['correction']['id'] as String;
            final selfReview = await call(
              'POST',
              '$attendancePath/corrections/$correctionId/decision',
              token: branchToken,
              body: {
                'decision': 'approved',
                'reason': 'Synthetic requester cannot review own correction',
              },
              headers: {
                'x-operation-id': '49540000-0000-4000-a000-000000000002',
              },
            );
            expect(selfReview.status, 403);
            final distinctReview = await call(
              'POST',
              '$attendancePath/corrections/$correctionId/decision',
              token: managerToken,
              body: {
                'decision': 'approved',
                'reason': 'Synthetic distinct company reviewer',
              },
              headers: {
                'x-operation-id': '49540000-0000-4000-a000-000000000003',
              },
            );
            expect(distinctReview.status, 200);
            final scopedCorrections = await call(
              'GET',
              '$attendancePath/corrections?branch_id=$branchA&page=1&page_size=1',
              token: branchToken,
            );
            expect(scopedCorrections.status, 200);
            expect(scopedCorrections.body['total'], 1);
            expect(scopedCorrections.body['corrections'], hasLength(1));
            final otherBranchCorrections = await call(
              'GET',
              '$attendancePath/corrections?branch_id=$branchB&page=1&page_size=10',
              token: branchToken,
            );
            expect(otherBranchCorrections.status, 403);
            final omittedBranchUnmapped = await call(
              'GET',
              '$attendancePath/unmapped?page=1&page_size=10',
              token: branchToken,
            );
            expect(omittedBranchUnmapped.status, 403);
            final generalImport = await call(
              'POST',
              '$attendancePath/import',
              token: branchToken,
              body: {
                'source': 'csv',
                'records': [
                  {
                    'employee_id': employeeA,
                    'occurred_at': '2035-01-01T09:00:00+03:00',
                    'direction': 'in',
                  },
                ],
              },
              headers: {'x-operation-id': '49520000-0000-4000-a000-000000000001'},
            );
            expect(generalImport.status, 403);
            final deniedGeneralImportReceipt = await owner.execute(
              Sql.named('''
                SELECT count(*)::int FROM hr.operation_receipt
                WHERE company_id=CAST(@company AS uuid)
                  AND user_id=CAST(@actor AS uuid)
                  AND operation_id=CAST(@operation AS uuid)
              '''),
              parameters: {
                'company': company,
                'actor': branchActor,
                'operation': '49520000-0000-4000-a000-000000000001',
              },
            );
            expect(deniedGeneralImportReceipt.single.first, 0);
            final branchReport = await call(
              'GET',
              '$attendancePath/reports?from=2035-01-01&to=2035-01-02&branch_id=$branchA&page=1&page_size=1',
              token: branchToken,
            );
            expect(branchReport.status, 200, reason: '${branchReport.body}');
            expect(branchReport.body['report']['total_employees'], 2);
            expect(branchReport.body['report']['total_pages'], 2);
            expect(branchReport.body['report']['employees'], hasLength(1));
            final secondBranchReportPage = await call(
              'GET',
              '$attendancePath/reports?from=2035-01-01&to=2035-01-02&branch_id=$branchA&page=2&page_size=1',
              token: branchToken,
            );
            expect(secondBranchReportPage.status, 200);
            final reportedEmployeeIds = {
              branchReport.body['report']['employees'].single['employee_id'],
              secondBranchReportPage.body['report']['employees'].single['employee_id'],
            };
            expect(reportedEmployeeIds, {employeeA, secondEmployeeA});
            for (final deniedReport in [
              '$attendancePath/reports?from=2035-01-01&to=2035-01-02&branch_id=$branchB',
              '$attendancePath/reports?from=2035-01-01&to=2035-01-02',
              '$attendancePath/reports?employee=$employeeB&from=2035-01-01&to=2035-01-02',
              '$attendancePath/reports?employee=$companyOnlyEmployee&from=2035-01-01&to=2035-01-02',
            ]) {
              final denied = await call('GET', deniedReport, token: branchToken);
              expect(denied.status, 403, reason: '$deniedReport: ${denied.body}');
            }
            final employeeReport = await call(
              'GET',
              '$attendancePath/reports?employee=$employeeA&from=2035-01-01&to=2035-01-02',
              token: branchToken,
            );
            expect(employeeReport.status, 200);
            final scopedPunches = await call(
              'GET',
              '$attendancePath/punches?employee=$employeeA&from=2035-01-01&to=2035-01-02',
              token: branchToken,
            );
            expect(scopedPunches.status, 200);
            final scopedOvertime = await call(
              'GET',
              '$attendancePath/overtime?employee=$employeeA&from=2035-01-01&to=2035-01-02',
              token: branchToken,
            );
            expect(scopedOvertime.status, 200);
            final otherBranchOvertime = await call(
              'GET',
              '$attendancePath/overtime?employee=$employeeB&from=2035-01-01&to=2035-01-02',
              token: branchToken,
            );
            expect(otherBranchOvertime.status, 403);
            final companyOnlyOvertime = await call(
              'GET',
              '$attendancePath/overtime?employee=$companyOnlyEmployee&from=2035-01-01&to=2035-01-02',
              token: branchToken,
            );
            expect(companyOnlyOvertime.status, 403);
            final unfilteredPunches = await call(
              'GET',
              '$attendancePath/punches?from=2035-01-01&to=2035-01-02',
              token: branchToken,
            );
            expect(unfilteredPunches.status, 403);
            for (final companyOnlyConfig in [
              '$attendancePath/periods',
              '$attendancePath/night-window',
              '$attendancePath/holidays',
            ]) {
              final denied = await call(
                'GET',
                companyOnlyConfig,
                token: branchToken,
              );
              expect(denied.status, 403, reason: '$companyOnlyConfig');
            }
            final deniedPeriodCreate = await call(
              'POST',
              '$attendancePath/periods',
              token: branchToken,
              body: {'starts_on': '2035-01-03', 'ends_on': '2035-01-03'},
              headers: {
                'x-operation-id': '49550000-0000-4000-a000-000000000001',
              },
            );
            expect(deniedPeriodCreate.status, 403);
            final deniedNightWindowWrite = await call(
              'POST',
              '$attendancePath/night-window',
              token: branchToken,
              body: {
                'effective_from': '2035-01-01',
                'start_time': '22:00',
                'end_time': '06:00',
              },
              headers: {
                'x-operation-id': '49550000-0000-4000-a000-000000000002',
              },
            );
            expect(deniedNightWindowWrite.status, 403);
            final deniedHolidayWrite = await call(
              'POST',
              '$attendancePath/holidays',
              token: branchToken,
              body: {
                'holiday_on': '2035-01-03',
                'name_en': 'Denied branch company holiday',
                'work_required': false,
              },
              headers: {
                'x-operation-id': '49550000-0000-4000-a000-000000000003',
              },
            );
            expect(deniedHolidayWrite.status, 403,
                reason: '${deniedHolidayWrite.body}');
            final deniedCompanyConfigReceipts = await owner.execute(
              Sql.named('''
                SELECT count(*)::int FROM hr.operation_receipt
                WHERE company_id=CAST(@company AS uuid)
                  AND user_id=CAST(@actor AS uuid)
                  AND operation_id IN (
                    CAST(@period AS uuid),CAST(@night AS uuid),CAST(@holiday AS uuid))
              '''),
              parameters: {
                'company': company,
                'actor': branchActor,
                'period': '49550000-0000-4000-a000-000000000001',
                'night': '49550000-0000-4000-a000-000000000002',
                'holiday': '49550000-0000-4000-a000-000000000003',
              },
            );
            expect(deniedCompanyConfigReceipts.single.first, 0);
            final managerGeneralImport = await call(
              'POST',
              '$attendancePath/import',
              token: managerToken,
              body: {
                'source': 'csv',
                'records': [
                  {
                    'employee_id': employeeA,
                    'occurred_at': '2035-01-03T09:00:00+03:00',
                    'direction': 'in',
                    'source_key': 'company-import-regression-$suffix',
                  },
                ],
              },
              headers: {
                'x-operation-id': '49700000-0000-4000-a000-000000000010',
              },
            );
            expect(managerGeneralImport.status, 201,
                reason: '${managerGeneralImport.body}');
            final archivedBranch = await call(
              'DELETE',
              '$companyPath/branches/$branchA',
              token: managerToken,
              headers: {
                'if-match': '1',
                'x-operation-id': '49560000-0000-4000-a000-000000000001',
              },
            );
            expect(archivedBranch.status, 200,
                reason: '${archivedBranch.body}');
            final managerDeviceHistory = await call(
              'GET',
              '$attendancePath/devices',
              token: managerToken,
            );
            expect(managerDeviceHistory.status, 200);
            final archivedBranchDevice =
                (managerDeviceHistory.body['devices'] as List)
                    .cast<Map<String, dynamic>>()
                    .singleWhere((device) => device['id'] == deviceId);
            expect(archivedBranchDevice['branch_id'], branchA);
            expect(archivedBranchDevice['branch_code'],
                'AA${suffix.substring(0, 8).toUpperCase()}');
            final deviceCountBeforeArchivedMutations = await owner.execute(
              Sql.named('SELECT count(*)::int FROM hr.attendance_device WHERE company_id=CAST(@company AS uuid) AND branch_id=CAST(@branch AS uuid)'),
              parameters: {'company': company, 'branch': branchA},
            );
            final punchCountBeforeArchivedMutations = await owner.execute(
              Sql.named('SELECT count(*)::int FROM hr.attendance_punch WHERE company_id=CAST(@company AS uuid) AND device_id=CAST(@device AS uuid)'),
              parameters: {'company': company, 'device': deviceId},
            );
            final logCountBeforeArchivedMutations = await owner.execute(
              Sql.named('SELECT count(*)::int FROM hr.attendance_device_log WHERE company_id=CAST(@company AS uuid) AND device_id=CAST(@device AS uuid)'),
              parameters: {'company': company, 'device': deviceId},
            );
            final mappingCountBeforeArchivedMutations = await owner.execute(
              Sql.named('SELECT count(*)::int FROM hr.attendance_device_employee_mapping WHERE company_id=CAST(@company AS uuid) AND device_id=CAST(@device AS uuid)'),
              parameters: {'company': company, 'device': deviceId},
            );
            final auditCountBeforeArchivedMutations = await owner.execute(
              Sql.named('''
                SELECT count(*)::int FROM hr.audit_event
                WHERE company_id=CAST(@company AS uuid)
                  AND resource_id=CAST(@device AS uuid)
                  AND action IN ('attendance.device_registered',
                    'attendance.device_employee_mapped',
                    'attendance.device_import_completed')
              '''),
              parameters: {'company': company, 'device': deviceId},
            );
            final branchArchivedImport = await call(
              'POST',
              '$attendancePath/devices/$deviceId/import',
              token: branchToken,
              body: deviceImportBody,
              headers: {
                'x-operation-id': '49560000-0000-4000-a000-000000000002',
              },
            );
            expect(branchArchivedImport.status, 409,
                reason: '${branchArchivedImport.body}');
            expect(branchArchivedImport.body['error'], 'attendance_conflict');
            final archivedBranchMapping = await call(
              'POST',
              '$attendancePath/devices/$deviceId/mappings',
              token: managerToken,
              body: {
                'external_user_code': 'ARCHIVED-BRANCH-$suffix',
                'employee_id': employeeA,
              },
              headers: {
                'x-operation-id': '49560000-0000-4000-a000-000000000005',
              },
            );
            expect(archivedBranchMapping.status, 409,
                reason: '${archivedBranchMapping.body}');
            expect(archivedBranchMapping.body['error'], 'attendance_conflict');
            final companyArchivedDeviceCreate = await call(
              'POST',
              '$attendancePath/devices',
              token: managerToken,
              body: {
                'name': 'Synthetic rejected archived-branch device',
                'manufacturer': 'generic',
                'model': 'Archived branch fixture',
                'serial_number': 'ARCHIVED-$suffix',
                'branch_id': branchA,
              },
              headers: {
                'x-operation-id': '49560000-0000-4000-a000-000000000003',
              },
            );
            expect(companyArchivedDeviceCreate.status, 409,
                reason: '${companyArchivedDeviceCreate.body}');
            expect(companyArchivedDeviceCreate.body['error'], 'attendance_conflict');
            final companyArchivedDeviceImport = await call(
              'POST',
              '$attendancePath/devices/$deviceId/import',
              token: managerToken,
              body: deviceImportBody,
              headers: {
                'x-operation-id': '49560000-0000-4000-a000-000000000004',
              },
            );
            expect(companyArchivedDeviceImport.status, 409,
                reason: '${companyArchivedDeviceImport.body}');
            expect(companyArchivedDeviceImport.body['error'], 'attendance_conflict');
            final deviceCountAfterArchivedMutations = await owner.execute(
              Sql.named('SELECT count(*)::int FROM hr.attendance_device WHERE company_id=CAST(@company AS uuid) AND branch_id=CAST(@branch AS uuid)'),
              parameters: {'company': company, 'branch': branchA},
            );
            expect(deviceCountAfterArchivedMutations.single.first,
                deviceCountBeforeArchivedMutations.single.first);
            final punchCountAfterArchivedMutations = await owner.execute(
              Sql.named('SELECT count(*)::int FROM hr.attendance_punch WHERE company_id=CAST(@company AS uuid) AND device_id=CAST(@device AS uuid)'),
              parameters: {'company': company, 'device': deviceId},
            );
            expect(punchCountAfterArchivedMutations.single.first,
                punchCountBeforeArchivedMutations.single.first);
            final logCountAfterArchivedMutations = await owner.execute(
              Sql.named('SELECT count(*)::int FROM hr.attendance_device_log WHERE company_id=CAST(@company AS uuid) AND device_id=CAST(@device AS uuid)'),
              parameters: {'company': company, 'device': deviceId},
            );
            expect(logCountAfterArchivedMutations.single.first,
                logCountBeforeArchivedMutations.single.first);
            final mappingCountAfterArchivedMutations = await owner.execute(
              Sql.named('SELECT count(*)::int FROM hr.attendance_device_employee_mapping WHERE company_id=CAST(@company AS uuid) AND device_id=CAST(@device AS uuid)'),
              parameters: {'company': company, 'device': deviceId},
            );
            expect(mappingCountAfterArchivedMutations.single.first,
                mappingCountBeforeArchivedMutations.single.first);
            final auditCountAfterArchivedMutations = await owner.execute(
              Sql.named('''
                SELECT count(*)::int FROM hr.audit_event
                WHERE company_id=CAST(@company AS uuid)
                  AND resource_id=CAST(@device AS uuid)
                  AND action IN ('attendance.device_registered',
                    'attendance.device_employee_mapped',
                    'attendance.device_import_completed')
              '''),
              parameters: {'company': company, 'device': deviceId},
            );
            expect(auditCountAfterArchivedMutations.single.first,
                auditCountBeforeArchivedMutations.single.first);
            final archivedMutationReceipts = await owner.execute(
              Sql.named('''
                SELECT count(*)::int FROM hr.operation_receipt
                WHERE company_id=CAST(@company AS uuid)
                  AND operation_id IN (
                    CAST(@branch_import AS uuid),CAST(@mapping AS uuid),
                    CAST(@company_create AS uuid),CAST(@company_import AS uuid))
              '''),
              parameters: {
                'company': company,
                'branch_import': '49560000-0000-4000-a000-000000000002',
                'mapping': '49560000-0000-4000-a000-000000000005',
                'company_create': '49560000-0000-4000-a000-000000000003',
                'company_import': '49560000-0000-4000-a000-000000000004',
              },
            );
            expect(archivedMutationReceipts.single.first, 0);
            await owner.execute(
              Sql.named('UPDATE hr.app_user SET disabled_at=clock_timestamp() WHERE id=CAST(@actor AS uuid)'),
              parameters: {'actor': branchActor},
            );
            final disabledRequest = await call(
              'GET',
              '$attendancePath/reports?employee=$employeeA&from=2035-01-01&to=2035-01-02',
              token: branchToken,
            );
            expect(disabledRequest.status, 401);
            expect(disabledRequest.body['error'], 'unauthorized');
            final disabledPunchRows = await runtime.runTx((tx) async {
              await tx.execute(
                Sql.named("SELECT set_config('hr.actor_id',@actor,true)"),
                parameters: {'actor': branchActor},
              );
              return tx.execute(
                Sql.named('''
                  SELECT count(*)::int FROM hr.attendance_punch
                  WHERE company_id=CAST(@company AS uuid)
                    AND device_id=CAST(@device AS uuid)
                '''),
                parameters: {'company': company, 'device': deviceId},
              );
            });
            expect(disabledPunchRows.single.first, 0);
          } finally {
            await owner.runTx((tx) async {
              for (final table in [
                'operation_receipt',
                'audit_event',
                'session',
                'user_branch_role',
                'user_branch_role_version',
                'membership',
              ]) {
                await tx.execute(
                  Sql.named('DELETE FROM hr.$table WHERE user_id=CAST(@actor AS uuid)'),
                  parameters: {'actor': branchActor},
                );
              }
              await tx.execute(
                Sql.named('DELETE FROM hr.role_permission WHERE company_id=CAST(@company AS uuid) AND role_code=@role'),
                parameters: {'company': company, 'role': role},
              );
              await tx.execute(
                Sql.named('DELETE FROM hr.company_role WHERE company_id=CAST(@company AS uuid) AND role_code=@role'),
                parameters: {'company': company, 'role': role},
              );
              await tx.execute(
                Sql.named('DELETE FROM hr.app_user WHERE id=CAST(@actor AS uuid)'),
                parameters: {'actor': branchActor},
              );
            });
          }
        });
      });

      group('atomic employee promotions', () {
        test(
          'composes managed title and optional salary with one version and rollback on failures',
          () async {
            final login = await call(
              'POST',
              '/v1/session',
              body: {'username': user, 'password': secret},
            );
            final token = login.body['token'] as String;
            final companyPath = '/v1/companies/$firstId';
            final employeesPath = '$companyPath/employees';
            final otherCompany = (await owner.execute(
              "SELECT id::text FROM hr.company WHERE code='SYNTH_B'",
            )).single.first as String;
            final primaryTitle = await owner.execute(
              Sql.named('''
                INSERT INTO hr.job_title(company_id,code,name_ar,name_en,name_fr)
                VALUES(CAST(@company AS uuid),@code,'مدير عمليات','Synthetic Operations Manager',
                  'Gestionnaire des opérations')
                RETURNING id::text
              '''),
              parameters: {
                'company': firstId,
                'code': 'PM${suffix.toUpperCase()}',
              },
            );
            final primaryTitleId = primaryTitle.single.first as String;
            final alternateTitle = await owner.execute(
              Sql.named('''
                INSERT INTO hr.job_title(company_id,code,name_ar,name_en,name_fr)
                VALUES(CAST(@company AS uuid),@code,'مدير شؤون الموظفين','Synthetic People Director',
                  'Directeur des ressources humaines')
                RETURNING id::text
              '''),
              parameters: {
                'company': firstId,
                'code': 'PD${suffix.toUpperCase()}',
              },
            );
            final alternateTitleId = alternateTitle.single.first as String;
            final archivedTitle = await owner.execute(
              Sql.named('''
                INSERT INTO hr.job_title(company_id,code,name_ar,name_en,name_fr,archived_at)
                VALUES(CAST(@company AS uuid),@code,'عنوان مؤرشف','Archived Title',
                  'Titre archivé',now())
                RETURNING id::text
              '''),
              parameters: {
                'company': firstId,
                'code': 'PA${suffix.toUpperCase()}',
              },
            );
            final archivedTitleId = archivedTitle.single.first as String;
            final foreignTitle = await owner.execute(
              Sql.named('''
                INSERT INTO hr.job_title(company_id,code,name_ar,name_en,name_fr)
                VALUES(CAST(@company AS uuid),@code,'عنوان شركة أخرى','Other Company Title',
                  'Titre autre société')
                RETURNING id::text
              '''),
              parameters: {
                'company': otherCompany,
                'code': 'PX${suffix.toUpperCase()}',
              },
            );
            final foreignTitleId = foreignTitle.single.first as String;
            String? employeeId;

            try {
              final catalog = await call(
                'GET',
                '$companyPath/job-titles',
                token: token,
              );
              expect(catalog.status, 200);
              expect(
                (catalog.body['job_titles'] as List).any(
                  (row) => row['id'] == primaryTitleId,
                ),
                isTrue,
              );
              final created = await call(
                'POST',
                employeesPath,
                token: token,
                body: {
                  'employee_no': 'PROMO${suffix.toUpperCase()}',
                  'hire_date': '2020-01-01',
                  'personal': {
                    'name_ar': 'موظف ترقية اصطناعي',
                    'name_en': 'Synthetic Promotion Employee',
                    'job_title': 'Synthetic Assistant',
                  },
                },
                headers: {
                  'x-operation-id': '49100000-0000-4000-a000-000000000001',
                },
              );
              expect(created.status, 201);
              final promotedEmployeeId =
                  created.body['employee']['id'] as String;
              employeeId = promotedEmployeeId;
              employeeIds.add(promotedEmployeeId);
              final promotionPath =
                  '$employeesPath/$promotedEmployeeId/promotions';
              final titleHistoryPath =
                  '$employeesPath/$promotedEmployeeId/job-titles';
              final compensationPath =
                  '$employeesPath/$promotedEmployeeId/compensation';
              const salary = {
                'pay_basis': 'monthly',
                'base_lbp': 125000000,
                'base_usd': 400,
                'transport_basis': 'monthly',
                'transport_lbp': 0,
                'transport_usd': 30,
                'food_basis': 'monthly',
                'food_lbp': 0,
                'food_usd': 0,
                'housing_basis': 'monthly',
                'housing_lbp': 0,
                'housing_usd': 0,
                'responsibility_basis': 'monthly',
                'responsibility_lbp': 0,
                'responsibility_usd': 0,
              };
              const composedOperation =
                  '49100000-0000-4000-a000-000000000002';
              final composedBody = {
                'effective_from': '2025-01-01',
                'job_title_id': primaryTitleId,
                'reason': 'Synthetic title and compensation change',
                'salary': salary,
              };
              final composed = await call(
                'POST',
                promotionPath,
                token: token,
                body: composedBody,
                headers: {
                  'x-operation-id': composedOperation,
                  'if-match': '1',
                },
              );
              expect(composed.status, 201, reason: '${composed.body}');
              final promotion = composed.body['promotion'];
              expect(promotion['employee_version'], 2);
              expect(promotion['title_assignment']['job_title_id'], primaryTitleId);
              expect(promotion['title_assignment']['code'], 'PM${suffix.toUpperCase()}');
              expect(
                promotion['title_assignment']['name_en'],
                'Synthetic Operations Manager',
              );
              expect(promotion['title_assignment']['effective_from'], '2025-01-01');
              expect(promotion['title_assignment']['employee_version'], 2);
              expect(promotion['compensation']['effective_from'], '2025-01-01');
              expect(promotion['compensation']['revision'], 1);
              expect(promotion['compensation']['employee_version'], 2);
              expect(promotion['compensation']['salary'], salary);

              final exactReplay = await call(
                'POST',
                promotionPath,
                token: token,
                body: composedBody,
                headers: {
                  'x-operation-id': composedOperation,
                  'if-match': '1',
                },
              );
              expect(exactReplay.status, 201);
              expect(exactReplay.body, composed.body);
              final conflictingReplay = await call(
                'POST',
                promotionPath,
                token: token,
                body: {...composedBody, 'reason': 'Conflicting replay input'},
                headers: {
                  'x-operation-id': composedOperation,
                  'if-match': '1',
                },
              );
              expect(conflictingReplay.status, 409);
              final stale = await call(
                'POST',
                promotionPath,
                token: token,
                body: {
                  'effective_from': '2025-02-01',
                  'job_title_id': alternateTitleId,
                },
                headers: {
                  'x-operation-id': '49100000-0000-4000-a000-000000000003',
                  'if-match': '1',
                },
              );
              expect(stale.status, 409);
              final duplicateEffectiveDate = await call(
                'POST',
                promotionPath,
                token: token,
                body: {
                  'effective_from': '2025-01-01',
                  'job_title_id': alternateTitleId,
                  'salary': salary,
                },
                headers: {
                  'x-operation-id': '49100000-0000-4000-a000-000000000004',
                  'if-match': '2',
                },
              );
              expect(duplicateEffectiveDate.status, 409);
              final noOp = await call(
                'POST',
                promotionPath,
                token: token,
                body: {
                  'effective_from': '2025-02-01',
                  'job_title_id': primaryTitleId,
                },
                headers: {
                  'x-operation-id': '49100000-0000-4000-a000-000000000005',
                  'if-match': '2',
                },
              );
              expect(noOp.status, 409);

              final invalidSalary = await call(
                'POST',
                promotionPath,
                token: token,
                body: {
                  'effective_from': '2025-02-01',
                  'job_title_id': alternateTitleId,
                  'salary': {...salary, 'base_lbp': 12.345},
                },
                headers: {
                  'x-operation-id': '49100000-0000-4000-a000-000000000006',
                  'if-match': '2',
                },
              );
              expect(invalidSalary.status, 400);
              final salaryOnly = await call(
                'POST',
                promotionPath,
                token: token,
                body: {
                  'effective_from': '2025-02-01',
                  'salary': salary,
                },
                headers: {
                  'x-operation-id': '49100000-0000-4000-a000-000000000013',
                  'if-match': '2',
                },
              );
              expect(salaryOnly.status, 400);
              final mismatchedTitle = await call(
                'POST',
                promotionPath,
                token: token,
                body: {
                  'effective_from': '2025-02-01',
                  'job_title_id': alternateTitleId,
                  'new_title': 'A different title name',
                },
                headers: {
                  'x-operation-id': '49100000-0000-4000-a000-000000000014',
                  'if-match': '2',
                },
              );
              expect(mismatchedTitle.status, 400);
              final futureDate = await call(
                'POST',
                promotionPath,
                token: token,
                body: {
                  'effective_from': '2099-01-01',
                  'job_title_id': alternateTitleId,
                },
                headers: {
                  'x-operation-id': '49100000-0000-4000-a000-000000000007',
                  'if-match': '2',
                },
              );
              expect(futureDate.status, 400);
              final archivedTitleDenied = await call(
                'POST',
                promotionPath,
                token: token,
                body: {
                  'effective_from': '2025-02-01',
                  'job_title_id': archivedTitleId,
                },
                headers: {
                  'x-operation-id': '49100000-0000-4000-a000-000000000008',
                  'if-match': '2',
                },
              );
              expect(archivedTitleDenied.status, 400);
              final foreignTitleDenied = await call(
                'POST',
                promotionPath,
                token: token,
                body: {
                  'effective_from': '2025-02-01',
                  'job_title_id': foreignTitleId,
                },
                headers: {
                  'x-operation-id': '49100000-0000-4000-a000-000000000009',
                  'if-match': '2',
                },
              );
              expect(foreignTitleDenied.status, 400);
              final companyIsolation = await call(
                'POST',
                '/v1/companies/$otherCompany/employees/$promotedEmployeeId/promotions',
                token: token,
                body: {
                  'effective_from': '2025-02-01',
                  'job_title_id': primaryTitleId,
                },
                headers: {
                  'x-operation-id': '49100000-0000-4000-a000-000000000010',
                  'if-match': '2',
                },
              );
              expect(companyIsolation.status, 403);

              await owner.execute(
                Sql.named('''
                  DELETE FROM hr.role_permission
                  WHERE company_id=CAST(@company AS uuid)
                    AND role_code='test_reader' AND permission='employee.manage'
                '''),
                parameters: {'company': firstId},
              );
              try {
                final manageDenied = await call(
                  'POST',
                  promotionPath,
                  token: token,
                  body: {
                    'effective_from': '2025-02-01',
                    'job_title_id': alternateTitleId,
                  },
                  headers: {
                    'x-operation-id': '49100000-0000-4000-a000-000000000011',
                    'if-match': '2',
                  },
                );
                expect(manageDenied.status, 403);
              } finally {
                await owner.execute(
                  Sql.named('''
                    INSERT INTO hr.role_permission(company_id,role_code,permission)
                    VALUES(CAST(@company AS uuid),'test_reader','employee.manage')
                    ON CONFLICT DO NOTHING
                  '''),
                  parameters: {'company': firstId},
                );
              }
              await owner.execute(
                Sql.named('''
                  DELETE FROM hr.role_permission
                  WHERE company_id=CAST(@company AS uuid)
                    AND role_code='test_reader' AND permission='employee.read_sensitive'
                '''),
                parameters: {'company': firstId},
              );
              try {
                final sensitiveDenied = await call(
                  'POST',
                  promotionPath,
                  token: token,
                  body: {
                    'effective_from': '2025-02-01',
                    'job_title_id': alternateTitleId,
                  },
                  headers: {
                    'x-operation-id': '49100000-0000-4000-a000-000000000012',
                    'if-match': '2',
                  },
                );
                expect(sensitiveDenied.status, 403);
              } finally {
                await owner.execute(
                  Sql.named('''
                    INSERT INTO hr.role_permission(company_id,role_code,permission)
                    VALUES(CAST(@company AS uuid),'test_reader','employee.read_sensitive')
                    ON CONFLICT DO NOTHING
                  '''),
                  parameters: {'company': firstId},
                );
              }

              final currentEmployee = await call(
                'GET',
                employeesPath,
                token: token,
              );
              final employee =
                  (currentEmployee.body['employees'] as List)
                      .cast<Map<String, dynamic>>()
                      .singleWhere((row) => row['id'] == promotedEmployeeId);
              expect(employee['version'], 2);
              expect(employee['personal']['job_title'], 'Synthetic Operations Manager');
              final promotions = await call('GET', promotionPath, token: token);
              expect(promotions.body['promotions'], hasLength(1));
              expect(promotions.body['promotions'].single['new_title'], 'Synthetic Operations Manager');
              final titleHistory = await call('GET', titleHistoryPath, token: token);
              expect(titleHistory.status, 200);
              expect(titleHistory.body['assignments'], hasLength(1));
              expect(titleHistory.body['assignments'].single['job_title_id'], primaryTitleId);
              expect(titleHistory.body['assignments'].single['effective_from'], '2025-01-01');
              expect(titleHistory.body['assignments'].single['employee_version'], 2);
              final compensation = await call('GET', compensationPath, token: token);
              expect(compensation.status, 200);
              expect(compensation.body['history'], hasLength(1));
              expect(compensation.body['history'].single['salary'], salary);
              expect(compensation.body['history'].single['revision'], 1);
              final promotionHistoryRows = await owner.execute(
                Sql.named('''
                  SELECT action,version,changed_fields FROM hr.employee_history
                  WHERE company_id=CAST(@company AS uuid)
                    AND employee_id=CAST(@employee AS uuid)
                    AND action='employee_promoted'
                '''),
                parameters: {
                  'company': firstId,
                  'employee': promotedEmployeeId,
                },
              );
              expect(promotionHistoryRows, hasLength(1));
              expect(promotionHistoryRows.single[1], 2);
              expect(
                promotionHistoryRows.single[2],
                containsAll([
                  'job_title',
                  'effective_from',
                  'job_title_assignment',
                  'compensation',
                ]),
              );
              final promotionAuditRows = await owner.execute(
                Sql.named('''
                  SELECT action,details::text FROM hr.audit_event
                  WHERE company_id=CAST(@company AS uuid)
                    AND user_id=CAST(@actor AS uuid)
                    AND resource_id=CAST(@employee AS uuid)
                    AND action='employee.promoted'
                '''),
                parameters: {
                  'company': firstId,
                  'actor': id,
                  'employee': promotedEmployeeId,
                },
              );
              expect(promotionAuditRows, hasLength(1));
              expect(promotionAuditRows.single[0], 'employee.promoted');
              expect(promotionAuditRows.single[1], contains('compensation'));
              expect(promotionAuditRows.single[1], isNot(contains('125000000')));
              final encryptedPromotion = await owner.execute(
                Sql.named('''
                  SELECT payload_ciphertext FROM hr.employee_promotion
                  WHERE company_id=CAST(@company AS uuid)
                    AND employee_id=CAST(@employee AS uuid)
                '''),
                parameters: {
                  'company': firstId,
                  'employee': promotedEmployeeId,
                },
              );
              expect(encryptedPromotion, hasLength(1));
              expect(
                utf8.decode(encryptedPromotion.single[0] as List<int>, allowMalformed: true),
                isNot(contains('Synthetic Operations Manager')),
              );
              final encryptedCompensation = await owner.execute(
                Sql.named('''
                  SELECT payload_ciphertext FROM hr.employee_compensation
                  WHERE company_id=CAST(@company AS uuid)
                    AND employee_id=CAST(@employee AS uuid)
                '''),
                parameters: {
                  'company': firstId,
                  'employee': promotedEmployeeId,
                },
              );
              expect(encryptedCompensation, hasLength(1));
              expect(
                utf8.decode(encryptedCompensation.single[0] as List<int>, allowMalformed: true),
                isNot(contains('125000000')),
              );

              final postFailureState = await owner.execute(
                Sql.named('''
                  SELECT e.version,p.payload_ciphertext,
                    (SELECT count(*)::int FROM hr.employee_promotion p2
                      WHERE p2.company_id=e.company_id AND p2.employee_id=e.id),
                    (SELECT count(*)::int FROM hr.employee_job_title_assignment a
                      WHERE a.company_id=e.company_id AND a.employee_id=e.id),
                    (SELECT count(*)::int FROM hr.employee_compensation c
                      WHERE c.company_id=e.company_id AND c.employee_id=e.id)
                  FROM hr.employee e JOIN hr.employee_private p
                    ON p.company_id=e.company_id AND p.employee_id=e.id
                  WHERE e.company_id=CAST(@company AS uuid)
                    AND e.id=CAST(@employee AS uuid)
                '''),
                parameters: {
                  'company': firstId,
                  'employee': promotedEmployeeId,
                },
              );
              expect(postFailureState.single[0], 2);
              expect(postFailureState.single[2], 1);
              expect(postFailureState.single[3], 1);
              expect(postFailureState.single[4], 1);
            } finally {
              await owner.runTx((tx) async {
                if (employeeId != null) {
                  for (final table in [
                    'employee_job_title_assignment',
                    'employee_promotion',
                    'employee_history',
                    'employee_compensation',
                    'employee_private',
                  ]) {
                    await tx.execute(
                      Sql.named('''
                        DELETE FROM hr.$table
                        WHERE company_id=CAST(@company AS uuid)
                          AND employee_id=CAST(@employee AS uuid)
                      '''),
                      parameters: {'company': firstId, 'employee': employeeId},
                    );
                  }
                  await tx.execute(
                    Sql.named('''
                      DELETE FROM hr.employee WHERE company_id=CAST(@company AS uuid)
                        AND id=CAST(@employee AS uuid)
                    '''),
                    parameters: {'company': firstId, 'employee': employeeId},
                  );
                }
                await tx.execute(
                  Sql.named('DELETE FROM hr.job_title WHERE id=CAST(@id AS uuid)'),
                  parameters: {'id': primaryTitleId},
                );
                await tx.execute(
                  Sql.named('DELETE FROM hr.job_title WHERE id=CAST(@id AS uuid)'),
                  parameters: {'id': alternateTitleId},
                );
                await tx.execute(
                  Sql.named('DELETE FROM hr.job_title WHERE id=CAST(@id AS uuid)'),
                  parameters: {'id': archivedTitleId},
                );
                await tx.execute(
                  Sql.named('DELETE FROM hr.job_title WHERE id=CAST(@id AS uuid)'),
                  parameters: {'id': foreignTitleId},
                );
              });
            }
          },
        );
      });

      group('branch-scoped role assignments', () {
        test('replaces, revokes, and scopes branch roles', () async {
          final login = await call(
            'POST',
            '/v1/session',
            body: {'username': user, 'password': secret},
          );
          final token = login.body['token'] as String;
          final company = firstId!;
          final otherCompany = (await owner.execute(
            "SELECT id::text FROM hr.company WHERE code='SYNTH_B'",
          )).single.first as String;
          final targetHash = (await owner.execute(
            Sql.named('SELECT password_hash FROM hr.app_user WHERE id=CAST(@id AS uuid)'),
            parameters: {'id': id},
          )).single.first as String;
          final targetRow = await owner.execute(
            Sql.named('INSERT INTO hr.app_user(username,password_hash) VALUES(@name,@hash) RETURNING id::text'),
            parameters: {'name': 'branch_target_$suffix', 'hash': targetHash},
          );
          final target = targetRow.single.first as String;
          final branchACode = 'BA${suffix.substring(0, 8).toUpperCase()}';
          final branchBCode = 'BB${suffix.substring(0, 8).toUpperCase()}';
          final branchRows = await owner.execute(
            Sql.named('''
              INSERT INTO hr.branch(company_id,code,name_ar,name_en,name_fr)
              VALUES(CAST(@company AS uuid),@code,'فرع ألف','Branch Alpha','Succursale Alpha'),
                (CAST(@company AS uuid),@other_code,'فرع باء','Branch Beta','Succursale Beta')
              RETURNING id::text,code
            '''),
            parameters: {
              'company': company,
              'code': branchACode,
              'other_code': branchBCode,
            },
          );
          final branchA = branchRows
              .singleWhere((row) => row[1] == branchACode)
              .first as String;
          final branchB = branchRows
              .singleWhere((row) => row[1] == branchBCode)
              .first as String;
          final archivedRows = await owner.execute(
            Sql.named('''
              INSERT INTO hr.branch(company_id,code,name_ar,name_en,name_fr,archived_at)
              VALUES(CAST(@company AS uuid),@code,'فرع مؤرشف','Archived branch','Succursale archivée',now())
              RETURNING id::text
            '''),
            parameters: {
              'company': company,
              'code': 'BX${suffix.substring(0, 8).toUpperCase()}',
            },
          );
          final archivedBranch = archivedRows.single.first as String;
          await owner.execute(
            Sql.named('INSERT INTO hr.membership(company_id,user_id) VALUES(CAST(@company AS uuid),CAST(@member AS uuid))'),
            parameters: {'company': company, 'member': target},
          );
          final hadCompanyManage = (await owner.execute(
            Sql.named("SELECT EXISTS(SELECT 1 FROM hr.role_permission WHERE company_id=CAST(@company AS uuid) AND role_code='test_reader' AND permission='company.manage')"),
            parameters: {'company': company},
          )).single.first as bool;
          await owner.execute(
            Sql.named('''
              INSERT INTO hr.role_permission(company_id,role_code,permission)
              VALUES(CAST(@company AS uuid),'test_reader','company.manage') ON CONFLICT DO NOTHING
            '''),
            parameters: {'company': company},
          );

          final root = '/v1/companies/$company';
          final assignmentsPath = '$root/branches/$branchA/role-assignments';
          final memberPath = '$root/branches/$branchA/members/$target/roles';
          Future<dynamic> putRoles(
            List<String> roles, {
            int version = 1,
            String? operation,
          }) => call(
            'PUT',
            memberPath,
            token: token,
            body: {'roles': roles},
            headers: {
              'if-match': '$version',
              'x-operation-id': operation ?? '49300000-0000-4000-a000-000000000001',
            },
          );

          try {
            final list = await call('GET', assignmentsPath, token: token);
            expect(list.status, 200);
            expect(list.body['can_manage'], isTrue);
            expect(list.body['branch_id'], branchA);
            final blank = (list.body['assignments'] as List)
                .cast<Map<String, dynamic>>()
                .singleWhere((row) => row['user_id'] == target);
            expect(blank['roles'], isEmpty);
            expect(blank['version'], 1);
            expect(blank['disabled'], isFalse);
            final defaultDenied = await runtime.runTx((tx) async {
              await tx.execute(
                Sql.named("SELECT set_config('hr.actor_id',@actor,true)"),
                parameters: {'actor': target},
              );
              return tx.execute(
                Sql.named("SELECT hr.can_access_branch(CAST(@company AS uuid),CAST(@branch AS uuid),'employee.manage')"),
                parameters: {'company': company, 'branch': branchA},
              );
            });
            expect(defaultDenied.single[0], isFalse);
            expect(
              (list.body['roles'] as List).any(
                (row) => row['role_code'] == 'test_approver',
              ),
              isTrue,
            );

            const operation = '49300000-0000-4000-a000-000000000001';
            final assigned = await putRoles(['test_approver'], operation: operation);
            expect(assigned.status, 200);
            expect(assigned.body['roles'], ['test_approver']);
            expect(assigned.body['version'], 2);
            expect(assigned.body['branch_id'], branchA);
            expect(assigned.body['user_id'], target);
            final replay = await putRoles(['test_approver'], operation: operation);
            expect(replay.status, 200);
            expect(replay.body, assigned.body);
            expect(
              (await putRoles([], operation: operation)).status,
              409,
            );
            expect(
              (await putRoles(
                [],
                version: 1,
                operation: '49300000-0000-4000-a000-000000000002',
              )).status,
              409,
            );
            final noOp = await putRoles(
              ['test_approver'],
              version: 2,
              operation: '49300000-0000-4000-a000-000000000003',
            );
            expect(noOp.status, 200);
            expect(noOp.body['version'], 2);
            expect(
              (await putRoles(
                ['not_a_company_role'],
                version: 2,
                operation: '49300000-0000-4000-a000-000000000004',
              )).status,
              400,
            );
            expect(
              (await call(
                'PUT',
                memberPath,
                token: token,
                body: {'roles': ['test_approver', 'test_approver']},
                headers: {
                  'if-match': '2',
                  'x-operation-id': '49300000-0000-4000-a000-000000000005',
                },
              )).status,
              400,
            );

            final branchBList = await call(
              'GET',
              '$root/branches/$branchB/role-assignments',
              token: token,
            );
            expect(branchBList.status, 200);
            final otherScope = (branchBList.body['assignments'] as List)
                .cast<Map<String, dynamic>>()
                .singleWhere((row) => row['user_id'] == target);
            expect(otherScope['roles'], isEmpty);
            expect(otherScope['version'], 1);

            await owner.execute(
              Sql.named('UPDATE hr.app_user SET disabled_at=now() WHERE id=CAST(@id AS uuid)'),
              parameters: {'id': target},
            );
            final disabledScope = await runtime.runTx((tx) async {
              await tx.execute(
                Sql.named("SELECT set_config('hr.actor_id',@actor,true)"),
                parameters: {'actor': target},
              );
              return tx.execute(
                Sql.named("SELECT hr.can_access_branch(CAST(@company AS uuid),CAST(@branch AS uuid),'employee.manage')"),
                parameters: {'company': company, 'branch': branchA},
              );
            });
            expect(disabledScope.single[0], isFalse);
            await owner.execute(
              Sql.named('UPDATE hr.app_user SET disabled_at=NULL WHERE id=CAST(@id AS uuid)'),
              parameters: {'id': target},
            );
            final assignmentPreserved = await owner.execute(
              Sql.named('''
                SELECT role_code FROM hr.user_branch_role
                WHERE company_id=CAST(@company AS uuid) AND branch_id=CAST(@branch AS uuid)
                  AND user_id=CAST(@member AS uuid)
              '''),
              parameters: {
                'company': company,
                'branch': branchA,
                'member': target,
              },
            );
            expect(assignmentPreserved.single.first, 'test_approver');
            expect(
              (await call(
                'GET',
                '/v1/companies/$otherCompany/branches/$branchA/role-assignments',
                token: token,
              )).status,
              403,
            );
            expect(
              (await call(
                'GET',
                '$root/branches/$archivedBranch/role-assignments',
                token: token,
              )).status,
              404,
            );

            final scoped = await runtime.runTx((tx) async {
              await tx.execute(
                Sql.named("SELECT set_config('hr.actor_id',@actor,true)"),
                parameters: {'actor': target},
              );
              return tx.execute(
                Sql.named('''
                  SELECT hr.can_access(CAST(@company AS uuid),'employee.manage'),
                    hr.can_access_branch(CAST(@company AS uuid),CAST(@branch AS uuid),'employee.manage'),
                    hr.can_access_branch(CAST(@company AS uuid),CAST(@other_branch AS uuid),'employee.manage'),
                    hr.can_access_branch(CAST(@company AS uuid),NULL::uuid,'employee.manage'),
                    hr.can_access_branch(CAST(@other_company AS uuid),CAST(@branch AS uuid),'employee.manage'),
                    hr.can_access_branch(CAST(@company AS uuid),CAST(@branch AS uuid),'company.manage')
                '''),
                parameters: {
                  'company': company,
                  'other_company': otherCompany,
                  'branch': branchA,
                  'other_branch': branchB,
                },
              );
            });
            expect(scoped.single[0], isFalse);
            expect(scoped.single[1], isTrue);
            expect(scoped.single[2], isFalse);
            expect(scoped.single[3], isFalse);
            expect(scoped.single[4], isFalse);
            expect(scoped.single[5], isFalse);

            final targetLogin = await call(
              'POST',
              '/v1/session',
              body: {
                'username': 'branch_target_$suffix',
                'password': secret,
              },
            );
            expect(targetLogin.status, 201);
            final targetToken = targetLogin.body['token'] as String;
            expect(
              (await call(
                'GET',
                assignmentsPath,
                token: targetToken,
              )).status,
              403,
            );
            expect(
              (await call(
                'PUT',
                memberPath,
                token: targetToken,
                body: {'roles': ['test_approver', 'test_reader']},
                headers: {
                  'if-match': '2',
                  'x-operation-id': '49300000-0000-4000-a000-000000000009',
                },
              )).status,
              403,
            );
            final hiddenAssignment = await runtime.runTx((tx) async {
              await tx.execute(
                Sql.named("SELECT set_config('hr.actor_id',@actor,true)"),
                parameters: {'actor': target},
              );
              return tx.execute(
                Sql.named('''
                  SELECT count(*)::int FROM hr.user_branch_role
                  WHERE company_id=CAST(@company AS uuid) AND branch_id=CAST(@branch AS uuid)
                    AND user_id=CAST(@member AS uuid)
                '''),
                parameters: {
                  'company': company,
                  'branch': branchA,
                  'member': target,
                },
              );
            });
            expect(hiddenAssignment.single[0], 0);

            await owner.execute(
              Sql.named("DELETE FROM hr.role_permission WHERE company_id=CAST(@company AS uuid) AND role_code='test_reader' AND permission='company.manage'"),
              parameters: {'company': company},
            );
            try {
              expect((await call('GET', assignmentsPath, token: token)).status, 403);
              expect(
                (await putRoles(
                  [],
                  version: 2,
                  operation: '49300000-0000-4000-a000-000000000007',
                )).status,
                403,
              );
            } finally {
              await owner.execute(
                Sql.named("INSERT INTO hr.role_permission(company_id,role_code,permission) VALUES(CAST(@company AS uuid),'test_reader','company.manage') ON CONFLICT DO NOTHING"),
                parameters: {'company': company},
              );
            }

            final revoked = await putRoles(
              [],
              version: 2,
              operation: '49300000-0000-4000-a000-000000000008',
            );
            expect(revoked.status, 200);
            expect(revoked.body['roles'], isEmpty);
            expect(revoked.body['version'], 3);
            final persisted = await owner.execute(
              Sql.named('''
                SELECT (SELECT version FROM hr.user_branch_role_version
                  WHERE company_id=CAST(@company AS uuid) AND branch_id=CAST(@branch AS uuid)
                    AND user_id=CAST(@member AS uuid)),
                  (SELECT count(*)::int FROM hr.user_branch_role
                  WHERE company_id=CAST(@company AS uuid) AND branch_id=CAST(@branch AS uuid)
                    AND user_id=CAST(@member AS uuid)),
                  (SELECT count(*)::int FROM hr.audit_event
                  WHERE company_id=CAST(@company AS uuid) AND user_id=CAST(@actor AS uuid)
                    AND resource_id=CAST(@member AS uuid) AND action='branch.member.roles_changed'
                    AND details->>'branch_id'=@branch)
              '''),
              parameters: {
                'company': company,
                'branch': branchA,
                'member': target,
                'actor': id,
              },
            );
            expect(persisted.single[0], 3);
            expect(persisted.single[1], 0);
            expect(persisted.single[2], 2);
            final audit = await owner.execute(
              Sql.named('''
                SELECT details->'previous_roles',details->'new_roles',details->>'version'
                FROM hr.audit_event WHERE company_id=CAST(@company AS uuid)
                  AND user_id=CAST(@actor AS uuid) AND resource_id=CAST(@member AS uuid)
                  AND action='branch.member.roles_changed' AND details->>'branch_id'=@branch
                ORDER BY occurred_at DESC LIMIT 1
              '''),
              parameters: {
                'company': company,
                'actor': id,
                'member': target,
                'branch': branchA,
              },
            );
            expect(audit.single[0], ['test_approver']);
            expect(audit.single[1], isEmpty);
            expect(audit.single[2], '3');
          } finally {
            await owner.runTx((tx) async {
              await tx.execute(
                Sql.named('DELETE FROM hr.user_branch_role WHERE company_id=CAST(@company AS uuid) AND user_id=CAST(@member AS uuid)'),
                parameters: {'company': company, 'member': target},
              );
              await tx.execute(
                Sql.named('DELETE FROM hr.user_branch_role_version WHERE company_id=CAST(@company AS uuid) AND user_id=CAST(@member AS uuid)'),
                parameters: {'company': company, 'member': target},
              );
              await tx.execute(
                Sql.named("DELETE FROM hr.audit_event WHERE company_id=CAST(@company AS uuid) AND user_id=CAST(@actor AS uuid) AND resource_id=CAST(@member AS uuid) AND action='branch.member.roles_changed' AND details->>'branch_id' IN (@a,@b,@archived)"),
                parameters: {
                  'company': company,
                  'actor': id,
                  'member': target,
                  'a': branchA,
                  'b': branchB,
                  'archived': archivedBranch,
                },
              );
              await tx.execute(
                Sql.named("DELETE FROM hr.operation_receipt WHERE company_id=CAST(@company AS uuid) AND user_id=CAST(@actor AS uuid) AND operation_id::text LIKE '49300000-%'"),
                parameters: {'company': company, 'actor': id},
              );
              await tx.execute(
                Sql.named('DELETE FROM hr.session WHERE user_id=CAST(@member AS uuid)'),
                parameters: {'member': target},
              );
              await tx.execute(
                Sql.named('DELETE FROM hr.membership WHERE company_id=CAST(@company AS uuid) AND user_id=CAST(@member AS uuid)'),
                parameters: {'company': company, 'member': target},
              );
              await tx.execute(
                Sql.named('DELETE FROM hr.app_user WHERE id=CAST(@member AS uuid)'),
                parameters: {'member': target},
              );
              for (final branch in [branchA, branchB, archivedBranch]) {
                await tx.execute(
                  Sql.named('DELETE FROM hr.branch WHERE company_id=CAST(@company AS uuid) AND id=CAST(@branch AS uuid)'),
                  parameters: {'company': company, 'branch': branch},
                );
              }
              if (!hadCompanyManage) {
                await tx.execute(
                  Sql.named("DELETE FROM hr.role_permission WHERE company_id=CAST(@company AS uuid) AND role_code='test_reader' AND permission='company.manage'"),
                  parameters: {'company': company},
                );
              }
            });
          }
        });
      });

      group('branch-scoped employee directory and receipts', () {
        test(
          'filters employees, scopes source and destination writes, and protects replay data',
          () async {
            final managerLogin = await call(
              'POST',
              '/v1/session',
              body: {'username': user, 'password': secret},
            );
            final managerToken = managerLogin.body['token'] as String;
            final company = firstId!;
            final companyPath = '/v1/companies/$company';
            final targetHash = (await owner.execute(
              Sql.named('SELECT password_hash FROM hr.app_user WHERE id=CAST(@id AS uuid)'),
              parameters: {'id': id},
            )).single.first as String;
            final targetRow = await owner.execute(
              Sql.named('INSERT INTO hr.app_user(username,password_hash) VALUES(@name,@hash) RETURNING id::text'),
              parameters: {
                'name': 'branch_scope_$suffix',
                'hash': targetHash,
              },
            );
            final branchActor = targetRow.single.first as String;
            final branchACode = 'SA${suffix.substring(0, 8).toUpperCase()}';
            final branchBCode = 'SB${suffix.substring(0, 8).toUpperCase()}';
            final branches = await owner.execute(
              Sql.named('''
                INSERT INTO hr.branch(company_id,code,name_ar,name_en,name_fr)
                VALUES(CAST(@company AS uuid),@a,'فرع نطاق ألف','Scope Branch Alpha','Succursale périmètre Alpha'),
                  (CAST(@company AS uuid),@b,'فرع نطاق باء','Scope Branch Beta','Succursale périmètre Beta')
                RETURNING id::text,code
              '''),
              parameters: {'company': company, 'a': branchACode, 'b': branchBCode},
            );
            final branchA = branches
                .singleWhere((row) => row[1] == branchACode)
                .first as String;
            final branchB = branches
                .singleWhere((row) => row[1] == branchBCode)
                .first as String;
            final readerRole = 'b8_scope_reader_$suffix';
            final managerARole = 'b8_scope_manager_a_$suffix';
            final managerBRole = 'b8_scope_manager_b_$suffix';
            await owner.execute(
              Sql.named('INSERT INTO hr.membership(company_id,user_id) VALUES(CAST(@company AS uuid),CAST(@member AS uuid))'),
              parameters: {'company': company, 'member': branchActor},
            );
            await owner.execute(
              Sql.named('''
                INSERT INTO hr.company_role(company_id,role_code,title)
                VALUES(CAST(@company AS uuid),@reader,'Scoped branch reader'),
                  (CAST(@company AS uuid),@manager_a,'Scoped branch manager A'),
                  (CAST(@company AS uuid),@manager_b,'Scoped branch manager B')
              '''),
              parameters: {
                'company': company,
                'reader': readerRole,
                'manager_a': managerARole,
                'manager_b': managerBRole,
              },
            );
            await owner.execute(
              Sql.named('''
                INSERT INTO hr.role_permission(company_id,role_code,permission)
                VALUES(CAST(@company AS uuid),@reader,'employee.read'),
                  (CAST(@company AS uuid),@reader,'branch.read'),
                  (CAST(@company AS uuid),@manager_a,'employee.read'),
                  (CAST(@company AS uuid),@manager_a,'employee.manage'),
                  (CAST(@company AS uuid),@manager_a,'employee.read_sensitive'),
                  (CAST(@company AS uuid),@manager_a,'branch.read'),
                  (CAST(@company AS uuid),@manager_b,'employee.read'),
                  (CAST(@company AS uuid),@manager_b,'employee.manage'),
                  (CAST(@company AS uuid),@manager_b,'employee.read_sensitive'),
                  (CAST(@company AS uuid),@manager_b,'branch.read')
              '''),
              parameters: {
                'company': company,
                'reader': readerRole,
                'manager_a': managerARole,
                'manager_b': managerBRole,
              },
            );
            await owner.execute(
              Sql.named('''
                INSERT INTO hr.user_branch_role(company_id,branch_id,user_id,role_code,created_by)
                VALUES(CAST(@company AS uuid),CAST(@branch_a AS uuid),CAST(@actor AS uuid),@reader,CAST(@creator AS uuid)),
                  (CAST(@company AS uuid),CAST(@branch_b AS uuid),CAST(@actor AS uuid),@manager_b,CAST(@creator AS uuid))
              '''),
              parameters: {
                'company': company,
                'branch_a': branchA,
                'branch_b': branchB,
                'actor': branchActor,
                'reader': readerRole,
                'manager_b': managerBRole,
                'creator': id,
              },
            );

            final createdIds = <String>[];
            final managedPayrollPolicyIds = <({String table, String id})>[];
            final payrollOperationPrefix =
                '49900000-0000-4000-8${suffix.substring(0, 3)}';
            String payrollOperation(int serial) =>
                '$payrollOperationPrefix-${serial.toString().padLeft(12, '0')}';
            String? managedTitleId;
            String? managedGradeId;
            String? managedEmploymentTypeId;
            Future<String> createEmployee({
              required String employeeNo,
              String? branch,
              required String name,
              required String operation,
            }) async {
              final result = await call(
                'POST',
                '$companyPath/employees',
                token: managerToken,
                body: {
                  'employee_no': employeeNo,
                  'hire_date': '2020-01-01',
                  'branch_id': branch,
                  'personal': {
                    'name_ar': 'موظف نطاق اختبار',
                    'name_en': name,
                    'identity_number': 'private-$name',
                  },
                },
                headers: {'x-operation-id': operation},
              );
              expect(result.status, 201, reason: '${result.body}');
              final employee = result.body['employee'] as Map<String, dynamic>;
              final employeeId = employee['id'] as String;
              employeeIds.add(employeeId);
              createdIds.add(employeeId);
              return employeeId;
            }

            try {
              final employeeNoA = 'SA${suffix.substring(0, 8).toUpperCase()}';
              final employeeNoB = 'SB${suffix.substring(0, 8).toUpperCase()}';
              final employeeNoNull = 'SN${suffix.substring(0, 8).toUpperCase()}';
              final employeeA = await createEmployee(
                employeeNo: employeeNoA,
                branch: branchA,
                name: 'Private Branch Alpha',
                operation: '49400000-0000-4000-a000-000000000001',
              );
              final employeeB = await createEmployee(
                employeeNo: employeeNoB,
                branch: branchB,
                name: 'Private Branch Beta',
                operation: '49400000-0000-4000-a000-000000000002',
              );
              final companyOnlyEmployee = await createEmployee(
                employeeNo: employeeNoNull,
                name: 'Company Scope Only',
                operation: '49400000-0000-4000-a000-000000000003',
              );
              final compensationEmployeeB = await createEmployee(
                employeeNo: 'BC${suffix.substring(0, 8).toUpperCase()}',
                branch: branchB,
                name: 'Branch compensation target',
                operation: '49400000-0000-4000-a000-000000000004',
              );
              final promotionEmployeeB = await createEmployee(
                employeeNo: 'BP${suffix.substring(0, 8).toUpperCase()}',
                branch: branchB,
                name: 'Branch promotion target',
                operation: '49400000-0000-4000-a000-000000000005',
              );
              final contractEmployeeB = await createEmployee(
                employeeNo: 'BK${suffix.substring(0, 8).toUpperCase()}',
                branch: branchB,
                name: 'Branch contract target',
                operation: '49400000-0000-4000-a000-000000000006',
              );
              final contractApprovalEmployeeB = await createEmployee(
                employeeNo: 'BV${suffix.substring(0, 8).toUpperCase()}',
                branch: branchB,
                name: 'Branch contract approval target',
                operation: '49400000-0000-4000-a000-000000000012',
              );
              final contractApprovalEmployeeA = await createEmployee(
                employeeNo: 'VA${suffix.substring(0, 8).toUpperCase()}',
                branch: branchA,
                name: 'Branch contract read-only target',
                operation: '49400000-0000-4000-a000-000000000013',
              );
              final documentEmployeeB = await createEmployee(
                employeeNo: 'BD${suffix.substring(0, 8).toUpperCase()}',
                branch: branchB,
                name: 'Branch document target',
                operation: '49400000-0000-4000-a000-000000000007',
              );
              final leaveEmployeeB = await createEmployee(
                employeeNo: 'BL${suffix.substring(0, 8).toUpperCase()}',
                branch: branchB,
                name: 'Branch leave target',
                operation: '49400000-0000-4000-a000-000000000008',
              );
              final loanEmployeeB = await createEmployee(
                employeeNo: 'BN${suffix.substring(0, 8).toUpperCase()}',
                branch: branchB,
                name: 'Branch loan target',
                operation: '49400000-0000-4000-a000-000000000009',
              );
              final assetEmployeeB = await createEmployee(
                employeeNo: 'BA${suffix.substring(0, 8).toUpperCase()}',
                branch: branchB,
                name: 'Branch asset target',
                operation: '49400000-0000-4000-a000-00000000000a',
              );
              final performanceEmployeeB = await createEmployee(
                employeeNo: 'BF${suffix.substring(0, 8).toUpperCase()}',
                branch: branchB,
                name: 'Branch review target',
                operation: '49400000-0000-4000-a000-00000000000b',
              );
              final trainingEmployeeB = await createEmployee(
                employeeNo: 'BT${suffix.substring(0, 8).toUpperCase()}',
                branch: branchB,
                name: 'Branch training target',
                operation: '49400000-0000-4000-a000-00000000000c',
              );
              final disciplineEmployeeB = await createEmployee(
                employeeNo: 'BX${suffix.substring(0, 8).toUpperCase()}',
                branch: branchB,
                name: 'Branch discipline target',
                operation: '49400000-0000-4000-a000-00000000000d',
              );
              final photoEmployeeB = await createEmployee(
                employeeNo: 'BH${suffix.substring(0, 8).toUpperCase()}',
                branch: branchB,
                name: 'Branch photo target',
                operation: '49400000-0000-4000-a000-00000000000e',
              );
              final titleEmployeeB = await createEmployee(
                employeeNo: 'BJ${suffix.substring(0, 8).toUpperCase()}',
                branch: branchB,
                name: 'Branch title target',
                operation: '49400000-0000-4000-a000-00000000000f',
              );
              final gradeEmployeeB = await createEmployee(
                employeeNo: 'BG${suffix.substring(0, 8).toUpperCase()}',
                branch: branchB,
                name: 'Branch grade target',
                operation: '49400000-0000-4000-a000-000000000010',
              );
              final employmentEmployeeB = await createEmployee(
                employeeNo: 'BE${suffix.substring(0, 8).toUpperCase()}',
                branch: branchB,
                name: 'Branch type target',
                operation: '49400000-0000-4000-a000-000000000011',
              );
              final hiddenSchedulePayload = await cipher.encrypt(
                {
                  'name': 'Synthetic hidden branch schedule A',
                  'type': 'fixed',
                  'weekdays': [1, 2, 3, 4, 5],
                  'start_time': '09:00',
                  'end_time': '17:00',
                  'ends_next_day': false,
                },
                company: company,
                employee: employeeA,
              );
              await owner.execute(
                Sql.named('''
                  INSERT INTO hr.employee_work_schedule_change(
                    company_id,employee_id,id,effective_from,payload_ciphertext,created_by)
                  VALUES(CAST(@company AS uuid),CAST(@employee AS uuid),
                    '49400000-0000-4000-a000-000000000021','2032-01-01',@payload,
                    CAST(@actor AS uuid))
                '''),
                parameters: {
                  'company': company,
                  'employee': employeeA,
                  'payload': hiddenSchedulePayload,
                  'actor': id,
                },
              );
              final branchLogin = await call(
                'POST',
                '/v1/session',
                body: {
                  'username': 'branch_scope_$suffix',
                  'password': secret,
                },
              );
              expect(branchLogin.status, 201);
              final branchToken = branchLogin.body['token'] as String;
              final employeesPath = '$companyPath/employees';
              final branchList = await call(
                'GET',
                employeesPath,
                token: branchToken,
              );
              expect(branchList.status, 200);
              expect(branchList.body['can_manage'], isFalse);
              expect(branchList.body['can_read_sensitive'], isFalse);
              final rows = (branchList.body['employees'] as List)
                  .cast<Map<String, dynamic>>();
              expect(rows.map((row) => row['id']), containsAll([employeeA, employeeB]));
              expect(rows.map((row) => row['id']), isNot(contains(companyOnlyEmployee)));
              final rowA = rows.singleWhere((row) => row['id'] == employeeA);
              final rowB = rows.singleWhere((row) => row['id'] == employeeB);
              expect(rowA['can_manage'], isFalse);
              expect(rowA['can_read_sensitive'], isFalse);
              expect(rowA['personal'], isNull);
              expect(rowB['can_manage'], isTrue);
              expect(rowB['can_read_sensitive'], isTrue);
              expect(rowB['personal']['identity_number'], 'private-Private Branch Beta');
              final branchRows = (branchList.body['branches'] as List)
                  .cast<Map<String, dynamic>>();
              final branchRowA = branchRows.singleWhere(
                (row) => row['id'] == branchA,
              );
              final branchRowB = branchRows.singleWhere(
                (row) => row['id'] == branchB,
              );
              expect(branchRowA['can_manage_employees'], isFalse);
              expect(branchRowA['can_read_sensitive'], isFalse);
              expect(branchRowA['can_create_employee'], isFalse);
              expect(branchRowB['can_manage_employees'], isTrue);
              expect(branchRowB['can_read_sensitive'], isTrue);
              expect(branchRowB['can_create_employee'], isTrue);
              expect(
                branchRows.map((row) => row['id']),
                containsAll([branchA, branchB]),
              );

              final companyAttendancePath = '$companyPath/attendance';
              final payrollPeriodsPath = '$companyPath/payroll/periods';
              final companyOnlyReadPaths = [
                '$companyPath/dashboard',
                '$companyPath/work-schedules/calendar?from=2035-01-01&to=2035-01-31&page=1&page_size=20',
                payrollPeriodsPath,
                '$companyPath/payroll/nssf-deduction-policies',
                '$companyAttendancePath/periods',
                '$companyAttendancePath/holidays',
                '$companyAttendancePath/night-window',
              ];
              for (final path in companyOnlyReadPaths) {
                final companyRead = await call('GET', path, token: managerToken);
                expect(companyRead.status, 200,
                    reason: '$path: ${companyRead.body}');
                final branchRead = await call('GET', path, token: branchToken);
                expect(branchRead.status, 403,
                    reason: '$path: ${branchRead.body}');
                expect(branchRead.body['error'], 'forbidden');
              }
              final policyDate = DateTime.utc(2040, 1, 1).add(
                Duration(
                  days: int.parse(suffix.substring(0, 8), radix: 16) % 36525,
                ),
              );
              final policyDateText = policyDate.toIso8601String().substring(
                0,
                10,
              );
              final policyMonthText =
                  '${policyDate.year.toString().padLeft(4, '0')}-'
                  '${policyDate.month.toString().padLeft(2, '0')}-01';
              final payrollPolicyCases = <({
                String readPath,
                String writePath,
                Map<String, dynamic> body,
                String responseKey,
                String table,
              })>[
                (
                  readPath: '$companyPath/payroll/income-tax-policies',
                  writePath: '$companyPath/payroll/income-tax-policies',
                  body: {
                    'effective_from': policyDateText,
                    'eligible_earning_codes': ['base_salary'],
                    'exempt_earning_codes': <String>[],
                    'annual_brackets': [
                      {
                        'annual_upper_bound_minor': 600000000,
                        'rate_basis_points': 200,
                      },
                      {
                        'annual_upper_bound_minor': null,
                        'rate_basis_points': 400,
                      },
                    ],
                    'annual_personal_deduction_lbp_minor': 0,
                    'annual_spouse_deduction_lbp_minor': 0,
                    'annual_child_deduction_lbp_minor': 0,
                    'daily_deduction_per_worked_day_lbp_minor': 0,
                    'legal_reference':
                        'Synthetic branch scope tax policy $suffix',
                    'legal_source_url': 'https://finance.gov.lb/',
                    'legal_reviewed_on': policyDateText,
                  },
                  responseKey: 'policy',
                  table: 'company_payroll_income_tax_policy',
                ),
                (
                  readPath:
                      '$companyPath/payroll/income-tax-fx-rates?tax_month=$policyMonthText',
                  writePath: '$companyPath/payroll/income-tax-fx-rates',
                  body: {
                    'tax_month': policyMonthText,
                    'currency': 'USD',
                    'lbp_per_currency_unit_numerator': '89500',
                    'lbp_per_currency_unit_denominator': '1',
                    'rate_source_reference': 'Synthetic branch scope FX $suffix',
                    'rate_source_url': 'https://www.bdl.gov.lb/',
                    'reviewed_on': policyDateText,
                  },
                  responseKey: 'rate',
                  table: 'company_payroll_tax_fx_rate',
                ),
                (
                  readPath: '$companyPath/payroll/night-shift-allowance-policies',
                  writePath: '$companyPath/payroll/night-shift-allowance-policies',
                  body: {
                    'effective_from': policyDateText,
                    'lbp_per_hour': '5.00',
                    'usd_per_hour': '3.00',
                  },
                  responseKey: 'policy',
                  table: 'company_night_shift_allowance_policy',
                ),
                (
                  readPath: '$companyPath/payroll/absence-deduction-policies',
                  writePath: '$companyPath/payroll/absence-deduction-policies',
                  body: {
                    'effective_from': policyDateText,
                    'basis': 'calendar_day',
                  },
                  responseKey: 'policy',
                  table: 'company_absence_deduction_policy',
                ),
                (
                  readPath: '$companyPath/payroll/lateness-deduction-policies',
                  writePath: '$companyPath/payroll/lateness-deduction-policies',
                  body: {'effective_from': policyDateText},
                  responseKey: 'policy',
                  table: 'company_lateness_deduction_policy',
                ),
                (
                  readPath:
                      '$companyPath/payroll/early-departure-deduction-policies',
                  writePath:
                      '$companyPath/payroll/early-departure-deduction-policies',
                  body: {'effective_from': policyDateText},
                  responseKey: 'policy',
                  table: 'company_early_departure_deduction_policy',
                ),
              ];
              for (var i = 0; i < payrollPolicyCases.length; i++) {
                final policyCase = payrollPolicyCases[i];
                final managerPolicyRead = await call(
                  'GET',
                  policyCase.readPath,
                  token: managerToken,
                );
                expect(
                  managerPolicyRead.status,
                  200,
                  reason: '${policyCase.readPath}: ${managerPolicyRead.body}',
                );
                final branchPolicyRead = await call(
                  'GET',
                  policyCase.readPath,
                  token: branchToken,
                );
                expect(
                  branchPolicyRead.status,
                  403,
                  reason: '${policyCase.readPath}: ${branchPolicyRead.body}',
                );
                expect(branchPolicyRead.body['error'], 'forbidden');

                final branchPolicyWrite = await call(
                  'POST',
                  policyCase.writePath,
                  token: branchToken,
                  body: policyCase.body,
                  headers: {'x-operation-id': payrollOperation(i + 1)},
                );
                expect(
                  branchPolicyWrite.status,
                  403,
                  reason: '${policyCase.writePath}: ${branchPolicyWrite.body}',
                );
                expect(branchPolicyWrite.body['error'], 'forbidden');

                final managerPolicyWrite = await call(
                  'POST',
                  policyCase.writePath,
                  token: managerToken,
                  body: policyCase.body,
                  headers: {'x-operation-id': payrollOperation(i + 101)},
                );
                expect(
                  managerPolicyWrite.status,
                  201,
                  reason: '${policyCase.writePath}: ${managerPolicyWrite.body}',
                );
                final savedPolicy = managerPolicyWrite.body[
                  policyCase.responseKey
                ] as Map<String, dynamic>;
                managedPayrollPolicyIds.add((
                  table: policyCase.table,
                  id: savedPolicy['id'] as String,
                ));
              }
              final deniedPayrollPolicyReceipts = await owner.execute(
                Sql.named('''
                  SELECT count(*)::int FROM hr.operation_receipt
                  WHERE company_id=CAST(@company AS uuid)
                    AND user_id=CAST(@actor AS uuid)
                    AND operation_id::text LIKE @operation_pattern
                '''),
                parameters: {
                  'company': company,
                  'actor': branchActor,
                  'operation_pattern': '$payrollOperationPrefix-%',
                },
              );
              expect(deniedPayrollPolicyReceipts.single.first, 0);
              for (final path in [
                '$companyPath/payroll/periods/$employeeA/runs',
                '$companyPath/payroll/periods/$employeeA/runs/$employeeB',
                '$companyPath/payroll/periods/$employeeA/runs/$employeeB/accounting-export',
              ]) {
                final denied = await call('GET', path, token: branchToken);
                expect(denied.status, 403, reason: '$path: ${denied.body}');
                expect(denied.body['error'], 'forbidden');
              }
              final branchPayrollPeriod = await call(
                'POST',
                payrollPeriodsPath,
                token: branchToken,
                body: {
                  'name': 'Denied branch payroll period $suffix',
                  'frequency': 'monthly',
                  'starts_on': '2041-01-01',
                  'ends_on': '2041-01-31',
                },
                headers: {
                  'x-operation-id': '49700000-0000-4000-a000-000000000001',
                },
              );
              expect(branchPayrollPeriod.status, 403,
                  reason: '${branchPayrollPeriod.body}');
              final branchPayrollRun = await call(
                'POST',
                '$companyPath/payroll/periods/$employeeA/runs',
                token: branchToken,
                body: const {},
                headers: {
                  'x-operation-id': '49700000-0000-4000-a000-000000000002',
                },
              );
              expect(branchPayrollRun.status, 403,
                  reason: '${branchPayrollRun.body}');
              final branchPayrollCalculation = await call(
                'POST',
                '$companyPath/payroll/periods/$employeeA/runs/$employeeB/calculate',
                token: branchToken,
                headers: {
                  'x-operation-id': '49700000-0000-4000-a000-000000000003',
                },
              );
              expect(branchPayrollCalculation.status, 403,
                  reason: '${branchPayrollCalculation.body}');
              final branchPayrollAttendanceImport = await call(
                'POST',
                '$companyPath/payroll/periods/$employeeA/runs/$employeeB/attendance',
                token: branchToken,
                headers: {
                  'x-operation-id': '49700000-0000-4000-a000-000000000004',
                },
              );
              expect(branchPayrollAttendanceImport.status, 403,
                  reason: '${branchPayrollAttendanceImport.body}');
              final branchAccountingExport = await call(
                'POST',
                '$companyPath/payroll/periods/$employeeA/runs/$employeeB/accounting-export',
                token: branchToken,
                body: const {},
                headers: {
                  'x-operation-id': '49700000-0000-4000-a000-000000000005',
                },
              );
              expect(branchAccountingExport.status, 403,
                  reason: '${branchAccountingExport.body}');
              final companyOnlyAttendanceWrites = <({
                String path,
                Map<String, dynamic> body,
                String operation,
              })>[
                (
                  path: '$companyAttendancePath/periods',
                  body: {
                    'starts_on': '2041-02-01',
                    'ends_on': '2041-02-28',
                  },
                  operation: '49700000-0000-4000-a000-000000000006',
                ),
                (
                  path: '$companyAttendancePath/periods/$employeeA/events',
                  body: {'event': 'submitted'},
                  operation: '49700000-0000-4000-a000-000000000007',
                ),
                (
                  path: '$companyAttendancePath/holidays',
                  body: {
                    'holiday_on': '2041-03-01',
                    'name_en': 'Denied branch company holiday',
                    'work_required': false,
                  },
                  operation: '49700000-0000-4000-a000-000000000008',
                ),
                (
                  path: '$companyAttendancePath/night-window',
                  body: {
                    'effective_from': '2041-03-01',
                    'start_time': '22:00',
                    'end_time': '06:00',
                  },
                  operation: '49700000-0000-4000-a000-000000000009',
                ),
              ];
              for (final write in companyOnlyAttendanceWrites) {
                final denied = await call(
                  'POST',
                  write.path,
                  token: branchToken,
                  body: write.body,
                  headers: {'x-operation-id': write.operation},
                );
                expect(denied.status, 403,
                    reason: '${write.path}: ${denied.body}');
                expect(denied.body['error'], 'forbidden');
              }
              final deniedCompanyOnlyReceipts = await owner.execute(
                Sql.named('''
                  SELECT count(*)::int FROM hr.operation_receipt
                  WHERE company_id=CAST(@company AS uuid)
                    AND user_id=CAST(@actor AS uuid)
                    AND operation_id::text LIKE '49700000-%'
                '''),
                parameters: {'company': company, 'actor': branchActor},
              );
              expect(deniedCompanyOnlyReceipts.single.first, 0);

              final schedulePathB = '$companyPath/employees/$employeeB/work-schedules';
              final schedulePathA = '$companyPath/employees/$employeeA/work-schedules';
              // Sensitive child routes need both branch management and
              // sensitive-data access. The actor has those on B, but only
              // employee.read on A, and no role on the company-only employee.
              final childReadPaths = <String>[
                '$companyPath/employees/$employeeB/compensation',
                '$companyPath/employees/$employeeB/promotions',
                '$companyPath/employees/$employeeB/contracts',
                '$companyPath/employees/$employeeB/documents',
                '$companyPath/employees/$employeeB/leaves',
                '$companyPath/employees/$employeeB/loans',
                '$companyPath/employees/$employeeB/assets',
                '$companyPath/employees/$employeeB/performance',
                '$companyPath/employees/$employeeB/training',
                '$companyPath/employees/$employeeB/disciplinary',
                '$companyPath/employees/$employeeB/photo',
                schedulePathB,
              ];
              for (final visiblePath in childReadPaths) {
                final result = await call('GET', visiblePath, token: branchToken);
                expect(result.status, 200, reason: '$visiblePath: ${result.body}');
              }
              for (final readOnlyPath in [
                '$companyPath/employees/$employeeB/history',
                '$companyPath/employees/$employeeB/job-titles',
                '$companyPath/employees/$employeeB/grades',
                '$companyPath/employees/$employeeB/employment-types',
              ]) {
                final visiblePath = readOnlyPath.replaceFirst(
                  '/$employeeB/',
                  '/$employeeA/',
                );
                final result = await call('GET', visiblePath, token: branchToken);
                expect(result.status, 200, reason: '$visiblePath: ${result.body}');
              }
              for (final hiddenPath in [
                ...childReadPaths.map(
                  (path) => path.replaceFirst('/$employeeB/', '/$employeeA/'),
                ),
                ...childReadPaths.map(
                  (path) => path.replaceFirst('/$employeeB/', '/$companyOnlyEmployee/'),
                ),
                '/v1/companies/00000000-0000-4000-a000-000000000098/employees/$employeeB/compensation',
              ]) {
                final result = await call('GET', hiddenPath, token: branchToken);
                expect(result.status, 403, reason: '$hiddenPath: ${result.body}');
                expect(result.body['error'], 'forbidden');
              }
              final branchAHistory = await call(
                'GET',
                '$companyPath/employees/$employeeA/history',
                token: branchToken,
              );
              expect(branchAHistory.status, 200);
              expect(branchAHistory.body['history'], isNotEmpty);
              final branchBHistory = await call(
                'GET',
                '$companyPath/employees/$employeeB/history',
                token: branchToken,
              );
              expect(branchBHistory.status, 200);
              expect(branchBHistory.body['history'], isNotEmpty);
              final companyOnlyHistory = await call(
                'GET',
                '$companyPath/employees/$companyOnlyEmployee/history',
                token: branchToken,
              );
              expect(companyOnlyHistory.status, 200);
              expect(companyOnlyHistory.body['history'], isEmpty);
              for (final companyCatalog in [
                '$companyPath/job-titles',
                '$companyPath/grades',
                '$companyPath/employment-types',
              ]) {
                final branchCatalog = await call(
                  'GET',
                  companyCatalog,
                  token: branchToken,
                );
                expect(branchCatalog.status, 403, reason: '$companyCatalog');
                final companyCatalogRead = await call(
                  'GET',
                  companyCatalog,
                  token: managerToken,
                );
                expect(companyCatalogRead.status, 200);
              }
              final managedTitle = await call(
                'POST',
                '$companyPath/job-titles',
                token: managerToken,
                body: {
                  'code': 'W3T${suffix.substring(0, 8).toUpperCase()}',
                  'name_ar': 'عنوان فرع اصطناعي',
                  'name_en': 'Synthetic branch title',
                  'name_fr': 'Titre de branche synthétique',
                },
                headers: {
                  'x-operation-id': '49600000-0000-4000-a000-000000000001',
                },
              );
              expect(managedTitle.status, 201);
              managedTitleId = managedTitle.body['job_title']['id'] as String;
              final managedGrade = await call(
                'POST',
                '$companyPath/grades',
                token: managerToken,
                body: {
                  'code': 'W3G${suffix.substring(0, 8).toUpperCase()}',
                  'name_ar': 'درجة فرع اصطناعية',
                  'name_en': 'Synthetic branch grade',
                  'name_fr': 'Niveau de branche synthétique',
                },
                headers: {
                  'x-operation-id': '49600000-0000-4000-a000-000000000002',
                },
              );
              expect(managedGrade.status, 201);
              managedGradeId = managedGrade.body['grade']['id'] as String;
              final managedEmploymentType = await call(
                'POST',
                '$companyPath/employment-types',
                token: managerToken,
                body: {
                  'code': 'W3E${suffix.substring(0, 8).toUpperCase()}',
                  'classification': 'full_time',
                  'name_ar': 'نوع دوام فرعي اصطناعي',
                  'name_en': 'Synthetic branch employment type',
                  'name_fr': 'Type d’emploi de branche synthétique',
                },
                headers: {
                  'x-operation-id': '49600000-0000-4000-a000-000000000003',
                },
              );
              expect(managedEmploymentType.status, 201);
              managedEmploymentTypeId =
                  managedEmploymentType.body['employment_type']['id'] as String;
              Future<dynamic> assignMetadata({
                required String employee,
                required String route,
                required String field,
                required String value,
                required String operation,
              }) => call(
                'POST',
                '$companyPath/employees/$employee/$route',
                token: branchToken,
                body: {field: value, 'effective_from': '2035-01-01'},
                headers: {'if-match': '1', 'x-operation-id': operation},
              );
              final titleAssignment = await assignMetadata(
                employee: titleEmployeeB,
                route: 'job-titles',
                field: 'job_title_id',
                value: managedTitleId!,
                operation: '49610000-0000-4000-a000-000000000001',
              );
              expect(titleAssignment.status, 201, reason: '${titleAssignment.body}');
              final gradeAssignment = await assignMetadata(
                employee: gradeEmployeeB,
                route: 'grades',
                field: 'grade_id',
                value: managedGradeId!,
                operation: '49610000-0000-4000-a000-000000000002',
              );
              expect(gradeAssignment.status, 201, reason: '${gradeAssignment.body}');
              final employmentAssignment = await assignMetadata(
                employee: employmentEmployeeB,
                route: 'employment-types',
                field: 'employment_type_id',
                value: managedEmploymentTypeId!,
                operation: '49610000-0000-4000-a000-000000000003',
              );
              expect(employmentAssignment.status, 201,
                  reason: '${employmentAssignment.body}');
              for (final (route, employee, field, expectedId) in [
                ('job-titles', titleEmployeeB, 'job_title_id', managedTitleId!),
                ('grades', gradeEmployeeB, 'grade_id', managedGradeId!),
                ('employment-types', employmentEmployeeB,
                    'employment_type_id', managedEmploymentTypeId!),
              ]) {
                final history = await call(
                  'GET',
                  '$companyPath/employees/$employee/$route',
                  token: branchToken,
                );
                expect(history.status, 200);
                expect(history.body['assignments'], hasLength(1));
                expect(history.body['assignments'].single[field], expectedId);
              }
              for (final (route, field, catalogId, operation) in [
                ('job-titles', 'job_title_id', managedTitleId!,
                    '49620000-0000-4000-a000-000000000001'),
                ('grades', 'grade_id', managedGradeId!,
                    '49620000-0000-4000-a000-000000000002'),
                ('employment-types', 'employment_type_id', managedEmploymentTypeId!,
                    '49620000-0000-4000-a000-000000000003'),
              ]) {
                final deniedAssignment = await assignMetadata(
                  employee: employeeA,
                  route: route,
                  field: field,
                  value: catalogId,
                  operation: operation,
                );
                expect(deniedAssignment.status, 403,
                    reason: '${deniedAssignment.body}');
              }
              var directGradeInsertDenied = false;
              try {
                await runtime.runTx((tx) async {
                  await tx.execute(
                    Sql.named("SELECT set_config('hr.actor_id',@actor,true)"),
                    parameters: {'actor': branchActor},
                  );
                  await tx.execute(
                    Sql.named('''
                      INSERT INTO hr.employee_grade_assignment(
                        id,company_id,employee_id,grade_id,grade_code,name_ar,
                        name_en,name_fr,effective_from,employee_version,created_by)
                      VALUES('49620000-0000-4000-a000-000000000004',
                        CAST(@company AS uuid),CAST(@employee AS uuid),
                        CAST(@grade AS uuid),@code,@name_ar,@name_en,@name_fr,
                        DATE '2035-01-01',1,CAST(@actor AS uuid))
                    '''),
                    parameters: {
                      'company': company,
                      'employee': employeeA,
                      'grade': managedGradeId!,
                      'code': managedGrade.body['grade']['code'],
                      'name_ar': managedGrade.body['grade']['name_ar'],
                      'name_en': managedGrade.body['grade']['name_en'],
                      'name_fr': managedGrade.body['grade']['name_fr'],
                      'actor': branchActor,
                    },
                  );
                });
              } on ServerException catch (error) {
                expect(error.code, '42501');
                directGradeInsertDenied = true;
              }
              expect(directGradeInsertDenied, isTrue);
              Future<dynamic> branchWrite({
                required String actorToken,
                required String method,
                required String employee,
                required String route,
                required Map<String, dynamic> body,
                required String operation,
              }) => call(
                method,
                '$companyPath/employees/$employee/$route',
                token: actorToken,
                body: body,
                headers: {'if-match': '1', 'x-operation-id': operation},
              );
              const scopedSalary = {
                'pay_basis': 'monthly',
                'base_lbp': 150000000,
                'base_usd': 300,
                'transport_basis': 'monthly',
                'transport_lbp': 0,
                'transport_usd': 25,
                'food_basis': 'monthly',
                'food_lbp': 0,
                'food_usd': 0,
                'housing_basis': 'monthly',
                'housing_lbp': 0,
                'housing_usd': 0,
                'responsibility_basis': 'monthly',
                'responsibility_lbp': 0,
                'responsibility_usd': 0,
              };
              const scopedCompensationBody = {
                'effective_from': '2035-01-01',
                'salary': scopedSalary,
              };
              const scopedPromotionBody = {
                'effective_from': '2026-01-01',
                'new_title': 'Synthetic branch promotion',
                'reason': 'Synthetic branch-scoped promotion',
              };
              const scopedContractDetails = {
                'position_title': 'Synthetic branch role',
                'work_location': 'Beirut test office',
                'salary_amount': '2500.00',
                'salary_currency': 'USD',
                'pay_frequency': 'monthly',
                'allowances': <Map<String, String>>[],
                'work_hours_per_week': 40,
                'annual_leave_days': 15,
                'work_schedule': 'Synthetic Monday-Friday schedule',
                'terms': 'Synthetic confidential branch terms',
                'additional_clauses': '',
                'signed': false,
              };
              final scopedDocumentBody = {
                'file_name': 'branch-synthetic.pdf',
                'content_type': 'application/pdf',
                'document_type': 'other',
                'content_base64': base64Encode(
                  utf8.encode('%PDF-1.4\nSynthetic branch document\n'),
                ),
              };
              const scopedLeaveBody = {
                'leave_type': 'annual',
                'starts_on': '2035-02-01',
                'ends_on': '2035-02-02',
                'details': {'note': 'Synthetic branch leave'},
              };
              const scopedLoanBody = {
                'loan_type': 'advance',
                'currency': 'LBP',
                'principal': '100.00',
                'installment_count': 2,
                'first_due_on': '2035-03-31',
                'purpose': 'Synthetic branch loan',
              };
              const scopedAssetBody = {
                'asset_type': 'equipment',
                'assigned_on': '2035-04-01',
                'details': {
                  'name': 'Synthetic branch laptop',
                  'asset_tag': 'BRANCH-ASSET-01',
                  'serial_number': 'BRANCH-SERIAL-01',
                  'model': 'Synthetic model',
                  'note': 'Synthetic handover note',
                },
              };
              const scopedPerformanceBody = {
                'review_period': 'quarterly',
                'period_start': '2035-04-01',
                'period_end': '2035-06-30',
                'overall_rating': 4,
                'details': {
                  'summary': 'Synthetic branch review',
                  'strengths': 'Synthetic teamwork',
                  'development_areas': 'Synthetic planning',
                  'next_goals': 'Synthetic quarterly goal',
                  'employee_comments': 'Synthetic review response',
                },
              };
              const scopedTrainingBody = {
                'training_type': 'internal',
                'status': 'planned',
                'starts_on': '2035-05-01',
                'ends_on': '2035-05-02',
                'duration_hours': 8,
                'details': {
                  'course_name': 'Synthetic branch training',
                  'provider': 'Synthetic Training Office',
                  'instructor': 'Synthetic Instructor',
                  'certificate_reference': 'BRANCH-CERT-01',
                  'result': 'Synthetic pass',
                  'note': 'Synthetic course note',
                },
              };
              const scopedDisciplinaryBody = {
                'record_type': 'other',
                'recorded_on': '2035-06-01',
                'details': {
                  'summary': 'Synthetic branch disciplinary record',
                  'employee_response': 'Synthetic employee response',
                  'management_notes': 'Synthetic management note',
                  'action_recorded': 'Synthetic follow-up',
                  'case_reference': 'BRANCH-CASE-01',
                },
              };
              const scopedPhotoBody = {
                'photo_version': 0,
                'content_type': 'image/jpeg',
                'content_base64': '/9j/U1lOVEj/2Q==',
              };
              final branchMutations = <({
                String route,
                String method,
                String employee,
                Map<String, dynamic> body,
              })>[
                (route: 'compensation', method: 'POST', employee: compensationEmployeeB,
                  body: scopedCompensationBody),
                (route: 'promotions', method: 'POST', employee: promotionEmployeeB,
                  body: scopedPromotionBody),
                (route: 'contracts', method: 'POST', employee: contractEmployeeB,
                  body: {'contract_type': 'fixed_term', 'starts_on': '2035-01-01',
                    'ends_on': '2035-12-31', 'details': scopedContractDetails}),
                (route: 'documents', method: 'POST', employee: documentEmployeeB,
                  body: scopedDocumentBody),
                (route: 'leaves', method: 'POST', employee: leaveEmployeeB,
                  body: scopedLeaveBody),
                (route: 'loans', method: 'POST', employee: loanEmployeeB,
                  body: scopedLoanBody),
                (route: 'assets', method: 'POST', employee: assetEmployeeB,
                  body: scopedAssetBody),
                (route: 'performance', method: 'POST', employee: performanceEmployeeB,
                  body: scopedPerformanceBody),
                (route: 'training', method: 'POST', employee: trainingEmployeeB,
                  body: scopedTrainingBody),
                (route: 'disciplinary', method: 'POST', employee: disciplineEmployeeB,
                  body: scopedDisciplinaryBody),
                (route: 'photo', method: 'PUT', employee: photoEmployeeB,
                  body: scopedPhotoBody),
              ];
              for (final (index, mutation) in branchMutations.indexed) {
                final created = await branchWrite(
                  actorToken: branchToken,
                  method: mutation.method,
                  employee: mutation.employee,
                  route: mutation.route,
                  body: mutation.body,
                  operation: '49630000-0000-4000-a000-${(index + 1).toString().padLeft(12, '0')}',
                );
                expect(created.status, anyOf(200, 201),
                    reason: '${mutation.route}: ${created.body}');
                final denied = await branchWrite(
                  actorToken: branchToken,
                  method: mutation.method,
                  employee: employeeA,
                  route: mutation.route,
                  body: mutation.body,
                  operation: '49640000-0000-4000-a000-${(index + 1).toString().padLeft(12, '0')}',
                );
                expect(denied.status, 403,
                    reason: '${mutation.route}: ${denied.body}');
              }
              final branchAScheduleDenied = await call(
                'POST',
                schedulePathA,
                token: branchToken,
                body: {
                  'name': 'Synthetic denied branch A schedule',
                  'type': 'fixed',
                  'weekdays': [1, 2, 3, 4, 5],
                  'effective_from': '2032-01-01',
                  'start_time': '09:00',
                  'end_time': '17:00',
                  'ends_next_day': false,
                },
                headers: {
                  'if-match': '1',
                  'x-operation-id': '49640000-0000-4000-a000-000000000012',
                },
              );
              expect(branchAScheduleDenied.status, 403);
              final approvalContract = await call(
                'POST',
                '$companyPath/employees/$contractApprovalEmployeeB/contracts',
                token: managerToken,
                body: {
                  'contract_type': 'fixed_term',
                  'starts_on': '2035-01-01',
                  'ends_on': '2035-12-31',
                  'details': scopedContractDetails,
                },
                headers: {
                  'if-match': '1',
                  'x-operation-id': '49650000-0000-4000-a000-000000000001',
                },
              );
              expect(approvalContract.status, 201,
                  reason: '${approvalContract.body}');
              final approvalContractId =
                  approvalContract.body['contract']['id'] as String;
              final approvalPath =
                  '$companyPath/employees/$contractApprovalEmployeeB/contracts/$approvalContractId/approvals';
              final submittedApproval = await call(
                'POST',
                approvalPath,
                token: managerToken,
                body: {'decision': 'submit'},
                headers: {
                  'if-match': '1',
                  'x-operation-id': '49650000-0000-4000-a000-000000000002',
                },
              );
              expect(submittedApproval.status, 201);
              final missingApprovalPermission = await call(
                'POST',
                approvalPath,
                token: branchToken,
                body: {'decision': 'approve'},
                headers: {
                  'if-match': '1',
                  'x-operation-id': '49650000-0000-4000-a000-000000000003',
                },
              );
              expect(missingApprovalPermission.status, 403);
              final branchAApprovalContract = await call(
                'POST',
                '$companyPath/employees/$contractApprovalEmployeeA/contracts',
                token: managerToken,
                body: {
                  'contract_type': 'fixed_term',
                  'starts_on': '2035-01-01',
                  'ends_on': '2035-12-31',
                  'details': scopedContractDetails,
                },
                headers: {
                  'if-match': '1',
                  'x-operation-id': '49650000-0000-4000-a000-000000000006',
                },
              );
              expect(branchAApprovalContract.status, 201);
              final branchAApprovalId =
                  branchAApprovalContract.body['contract']['id'] as String;
              final branchASubmission = await call(
                'POST',
                '$companyPath/employees/$contractApprovalEmployeeA/contracts/$branchAApprovalId/approvals',
                token: managerToken,
                body: {'decision': 'submit'},
                headers: {
                  'if-match': '1',
                  'x-operation-id': '49650000-0000-4000-a000-000000000007',
                },
              );
              expect(branchASubmission.status, 201);
              final branchADeniedApproval = await call(
                'POST',
                '$companyPath/employees/$contractApprovalEmployeeA/contracts/$branchAApprovalId/approvals',
                token: branchToken,
                body: {'decision': 'approve'},
                headers: {
                  'if-match': '1',
                  'x-operation-id': '49650000-0000-4000-a000-000000000004',
                },
              );
              expect(branchADeniedApproval.status, 403);
              await owner.execute(
                Sql.named('''
                  INSERT INTO hr.role_permission(company_id,role_code,permission)
                  VALUES(CAST(@company AS uuid),@role,'employee.contract.approve')
                '''),
                parameters: {'company': company, 'role': managerBRole},
              );
              final scopedApproval = await call(
                'POST',
                approvalPath,
                token: branchToken,
                body: {'decision': 'approve'},
                headers: {
                  'if-match': '1',
                  'x-operation-id': '49650000-0000-4000-a000-000000000005',
                },
              );
              expect(scopedApproval.status, 200,
                  reason: '${scopedApproval.body}');
              final visibleScheduleHistory = await call(
                'GET',
                schedulePathB,
                token: branchToken,
              );
              expect(visibleScheduleHistory.status, 200);
              expect(visibleScheduleHistory.body['changes'], isEmpty);
              final hiddenScheduleHistory = await call(
                'GET',
                schedulePathA,
                token: branchToken,
              );
              expect(hiddenScheduleHistory.status, 403);
              expect(hiddenScheduleHistory.body['error'], 'forbidden');
              final wrongCompanySchedule = await call(
                'GET',
                '/v1/companies/00000000-0000-4000-a000-000000000098/employees/$employeeB/work-schedules',
                token: branchToken,
              );
              expect(wrongCompanySchedule.status, 403);
              expect(wrongCompanySchedule.body['error'], 'forbidden');

              final branchScheduleBody = {
                'name': 'Synthetic branch scope schedule B',
                'type': 'fixed',
                'weekdays': [1, 2, 3, 4, 5],
                'effective_from': '2032-01-01',
                'start_time': '10:00',
                'end_time': '18:00',
                'ends_next_day': false,
              };
              final branchSchedule = await call(
                'POST',
                schedulePathB,
                token: branchToken,
                body: branchScheduleBody,
                headers: {
                  'if-match': '1',
                  'x-operation-id': '49400000-0000-4000-a000-000000000018',
                },
              );
              expect(branchSchedule.status, 201, reason: '${branchSchedule.body}');
              expect(
                branchSchedule.body['change']['effective_from'],
                '2032-01-01',
              );
              final branchScheduleReceipt = await owner.execute(
                Sql.named('''
                  SELECT scope_branch_ids::text,
                    scope_permissions=ARRAY['employee.manage','employee.read_sensitive']::text[]
                  FROM hr.operation_receipt
                  WHERE company_id=CAST(@company AS uuid) AND user_id=CAST(@actor AS uuid)
                    AND operation_id=CAST(@operation AS uuid)
                '''),
                parameters: {
                  'company': company,
                  'actor': branchActor,
                  'operation': '49400000-0000-4000-a000-000000000018',
                },
              );
              expect(branchScheduleReceipt.single[0], '{$branchB}');
              expect(branchScheduleReceipt.single[1], isTrue);
              final branchScheduleReplay = await call(
                'POST',
                schedulePathB,
                token: branchToken,
                body: branchScheduleBody,
                headers: {
                  'if-match': '1',
                  'x-operation-id': '49400000-0000-4000-a000-000000000018',
                },
              );
              expect(branchScheduleReplay.status, 201);
              expect(branchScheduleReplay.body, branchSchedule.body);
              await owner.execute(
                Sql.named('''
                  DELETE FROM hr.role_permission
                  WHERE company_id=CAST(@company AS uuid)
                    AND role_code=@role AND permission='employee.read_sensitive'
                '''),
                parameters: {
                  'company': company,
                  'role': managerBRole,
                },
              );
              final deniedScheduleReplay = await call(
                'POST',
                schedulePathB,
                token: branchToken,
                body: branchScheduleBody,
                headers: {
                  'if-match': '1',
                  'x-operation-id': '49400000-0000-4000-a000-000000000018',
                },
              );
              expect(deniedScheduleReplay.status, 403);
              expect(deniedScheduleReplay.body['error'], 'forbidden');
              final scheduleReceiptCountAfterDeniedReplay =
                  await owner.execute(
                    Sql.named('''
                      SELECT count(*)::int FROM hr.operation_receipt
                      WHERE company_id=CAST(@company AS uuid)
                        AND user_id=CAST(@actor AS uuid)
                        AND operation_id=CAST(@operation AS uuid)
                    '''),
                    parameters: {
                      'company': company,
                      'actor': branchActor,
                      'operation': '49400000-0000-4000-a000-000000000018',
                    },
                  );
              expect(scheduleReceiptCountAfterDeniedReplay.single.first, 1);
              final scheduleRowsAfterDeniedReplay = await owner.execute(
                Sql.named('''
                  SELECT count(*)::int FROM hr.employee_work_schedule_change
                  WHERE company_id=CAST(@company AS uuid)
                    AND employee_id=CAST(@employee AS uuid)
                    AND effective_from=DATE '2032-01-01'
                '''),
                parameters: {'company': company, 'employee': employeeB},
              );
              expect(scheduleRowsAfterDeniedReplay.single.first, 1);
              await owner.execute(
                Sql.named('''
                  INSERT INTO hr.role_permission(company_id,role_code,permission)
                  VALUES(CAST(@company AS uuid),@role,'employee.read_sensitive')
                '''),
                parameters: {
                  'company': company,
                  'role': managerBRole,
                },
              );
              final scheduleHistoryAfterWrite = await call(
                'GET',
                schedulePathB,
                token: branchToken,
              );
              expect(scheduleHistoryAfterWrite.status, 200);
              expect(
                (scheduleHistoryAfterWrite.body['changes'] as List)
                    .single['name'],
                'Synthetic branch scope schedule B',
              );

              final branchGroupSchedule = await call(
                'POST',
                '$companyPath/work-schedules/assignments',
                token: branchToken,
                body: {
                  'employee_ids': [employeeA, employeeB],
                  'effective_from': '2033-01-01',
                  'name': 'Synthetic branch denied group schedule',
                  'type': 'fixed',
                  'weekdays': [1, 2, 3, 4, 5],
                  'start_time': '09:00',
                  'end_time': '17:00',
                  'ends_next_day': false,
                },
                headers: {
                  'x-operation-id': '49400000-0000-4000-a000-000000000019',
                },
              );
              expect(branchGroupSchedule.status, 403);
              expect(branchGroupSchedule.body['error'], 'forbidden');
              final branchScheduleSwap = await call(
                'POST',
                '$companyPath/work-schedules/swaps',
                token: branchToken,
                body: {
                  'employee_ids': [employeeA, employeeB],
                  'effective_from': '2033-01-01',
                },
                headers: {
                  'x-operation-id': '49400000-0000-4000-a000-000000000020',
                },
              );
              expect(branchScheduleSwap.status, 403);
              expect(branchScheduleSwap.body['error'], 'forbidden');

              final scheduleRlsRows = await runtime.runTx((tx) async {
                await tx.execute(
                  Sql.named("SELECT set_config('hr.actor_id',@actor,true)"),
                  parameters: {'actor': branchActor},
                );
                return tx.execute(
                  Sql.named('''
                    SELECT
                      (SELECT count(*)::int FROM hr.employee_work_schedule_change
                        WHERE company_id=CAST(@company AS uuid)
                          AND employee_id=CAST(@a AS uuid)),
                      (SELECT count(*)::int FROM hr.employee_work_schedule_change
                        WHERE company_id=CAST(@company AS uuid)
                          AND employee_id=CAST(@b AS uuid))
                  '''),
                  parameters: {'company': company, 'a': employeeA, 'b': employeeB},
                );
              });
              expect(scheduleRlsRows.single[0], 0);
              expect(scheduleRlsRows.single[1], 1);

              final privateRows = await runtime.runTx((tx) async {
                await tx.execute(
                  Sql.named("SELECT set_config('hr.actor_id',@actor,true)"),
                  parameters: {'actor': branchActor},
                );
                return tx.execute(
                  Sql.named('''
                    SELECT
                      (SELECT count(*)::int FROM hr.employee_private
                        WHERE company_id=CAST(@company AS uuid) AND employee_id=CAST(@a AS uuid)),
                      (SELECT count(*)::int FROM hr.employee_private
                        WHERE company_id=CAST(@company AS uuid) AND employee_id=CAST(@b AS uuid)),
                      (SELECT count(*)::int FROM hr.employee_history
                        WHERE company_id=CAST(@company AS uuid) AND employee_id=CAST(@a AS uuid)),
                      (SELECT count(*)::int FROM hr.employee_history
                        WHERE company_id=CAST(@company AS uuid) AND employee_id=CAST(@b AS uuid)),
                      (SELECT count(*)::int FROM hr.employee_private
                        WHERE company_id=CAST(@company AS uuid) AND employee_id=CAST(@null_employee AS uuid)),
                      (SELECT count(*)::int FROM hr.employee_history
                        WHERE company_id=CAST(@company AS uuid) AND employee_id=CAST(@null_employee AS uuid))
                  '''),
                  parameters: {
                    'company': company,
                    'a': employeeA,
                    'b': employeeB,
                    'null_employee': companyOnlyEmployee,
                  },
                );
              });
              expect(privateRows.single[0], 0);
              expect(privateRows.single[1], 1);
              expect(privateRows.single[2], greaterThan(0));
              expect(privateRows.single[3], greaterThan(0));
              expect(privateRows.single[4], 0);
              expect(privateRows.single[5], 0);

              final transferPath = '$employeesPath/$employeeA/transfer';
              Future<dynamic> transfer({
                required String source,
                required String destination,
                required int version,
                required String operation,
                required String? actorToken,
              }) => call(
                'PATCH',
                transferPath,
                token: actorToken,
                body: {
                  'source_branch_id': source,
                  'branch_id': destination,
                  'organization_unit_id': null,
                },
                headers: {
                  'if-match': '$version',
                  'x-operation-id': operation,
                },
              );

              final sourceDenied = await transfer(
                source: branchA,
                destination: branchB,
                version: 1,
                operation: '49400000-0000-4000-a000-000000000010',
                actorToken: branchToken,
              );
              expect(sourceDenied.status, 403);
              final destinationDenied = await call(
                'PATCH',
                '$employeesPath/$employeeB/transfer',
                token: branchToken,
                body: {
                  'source_branch_id': branchB,
                  'branch_id': branchA,
                  'organization_unit_id': null,
                },
                headers: {
                  'if-match': '1',
                  'x-operation-id': '49400000-0000-4000-a000-000000000011',
                },
              );
              expect(destinationDenied.status, 403);
              final deniedState = await owner.execute(
                Sql.named('''
                  SELECT id::text,branch_id::text,version FROM hr.employee
                  WHERE company_id=CAST(@company AS uuid)
                    AND id IN (CAST(@a AS uuid),CAST(@b AS uuid))
                  ORDER BY id
                '''),
                parameters: {'company': company, 'a': employeeA, 'b': employeeB},
              );
              expect(deniedState, hasLength(2));
              expect(deniedState.any((row) => row[1] == branchA && row[2] == 1), isTrue);
              expect(deniedState.any((row) => row[1] == branchB && row[2] == 2), isTrue);

              await owner.execute(
                Sql.named('''
                  INSERT INTO hr.user_branch_role(company_id,branch_id,user_id,role_code,created_by)
                  VALUES(CAST(@company AS uuid),CAST(@branch AS uuid),CAST(@actor AS uuid),@role,CAST(@creator AS uuid))
                '''),
                parameters: {
                  'company': company,
                  'branch': branchA,
                  'actor': branchActor,
                  'role': managerARole,
                  'creator': id,
                },
              );
              final mismatch = await transfer(
                source: branchB,
                destination: branchB,
                version: 1,
                operation: '49400000-0000-4000-a000-000000000012',
                actorToken: branchToken,
              );
              expect(mismatch.status, 409);
              final mismatchState = await owner.execute(
                Sql.named('SELECT branch_id::text,version FROM hr.employee WHERE company_id=CAST(@company AS uuid) AND id=CAST(@id AS uuid)'),
                parameters: {'company': company, 'id': employeeA},
              );
              expect(mismatchState.single[0], branchA);
              expect(mismatchState.single[1], 1);

              final update = await call(
                'PUT',
                '$employeesPath/$employeeA',
                token: branchToken,
                body: {
                  'employee_no': employeeNoA,
                  'hire_date': '2020-01-01',
                  'source_branch_id': branchA,
                  'branch_id': branchA,
                  'organization_unit_id': null,
                  'personal': {
                    'name_ar': 'موظف نطاق اختبار',
                    'name_en': 'Private Branch Alpha Updated',
                    'identity_number': 'private-Private Branch Alpha',
                  },
                },
                headers: {
                  'if-match': '1',
                  'x-operation-id': '49400000-0000-4000-a000-000000000013',
                },
              );
              expect(update.status, 200, reason: '${update.body}');
              expect(update.body['employee']['version'], 2);
              final sameBranchScope = await owner.execute(
                Sql.named('''
                  SELECT scope_branch_ids::text FROM hr.operation_receipt
                  WHERE company_id=CAST(@company AS uuid) AND user_id=CAST(@actor AS uuid)
                    AND operation_id=CAST(@operation AS uuid)
                '''),
                parameters: {
                  'company': company,
                  'actor': branchActor,
                  'operation': '49400000-0000-4000-a000-000000000013',
                },
              );
              expect(sameBranchScope.single.first, '{$branchA}');

              final transferBody = {
                'source_branch_id': branchA,
                'branch_id': branchB,
                'organization_unit_id': null,
              };
              const transferOperation = '49400000-0000-4000-a000-000000000014';
              final moved = await call(
                'PATCH',
                transferPath,
                token: branchToken,
                body: transferBody,
                headers: {
                  'if-match': '2',
                  'x-operation-id': transferOperation,
                },
              );
              expect(moved.status, 200, reason: '${moved.body}');
              expect(moved.body['employee']['branch_id'], branchB);
              expect(moved.body['employee']['version'], 3);
              final transferReplay = await call(
                'PATCH',
                transferPath,
                token: branchToken,
                body: transferBody,
                headers: {
                  'if-match': '2',
                  'x-operation-id': transferOperation,
                },
              );
              expect(transferReplay.status, 200);
              expect(transferReplay.body, moved.body);
              final sortedBranches = [branchA, branchB]..sort();
              final receiptScope = await owner.execute(
                Sql.named('''
                  SELECT scope_branch_ids::text FROM hr.operation_receipt
                  WHERE company_id=CAST(@company AS uuid) AND user_id=CAST(@actor AS uuid)
                    AND operation_id=CAST(@operation AS uuid)
                '''),
                parameters: {
                  'company': company,
                  'actor': branchActor,
                  'operation': transferOperation,
                },
              );
              expect(
                receiptScope.single.first,
                '{${sortedBranches.join(',')}}',
              );

              await owner.execute(
                Sql.named('''
                  DELETE FROM hr.user_branch_role
                  WHERE company_id=CAST(@company AS uuid) AND branch_id=CAST(@branch AS uuid)
                    AND user_id=CAST(@actor AS uuid)
                '''),
                parameters: {
                  'company': company,
                  'branch': branchB,
                  'actor': branchActor,
                },
              );
              final deniedReplay = await call(
                'PATCH',
                transferPath,
                token: branchToken,
                body: transferBody,
                headers: {
                  'if-match': '2',
                  'x-operation-id': transferOperation,
                },
              );
              expect(deniedReplay.status, 403);
              final movedState = await owner.execute(
                Sql.named('''
                  SELECT branch_id::text,version,
                    (SELECT count(*)::int FROM hr.employee_history
                      WHERE company_id=CAST(@company AS uuid) AND employee_id=e.id
                        AND action='transferred'),
                    (SELECT count(*)::int FROM hr.audit_event
                      WHERE company_id=CAST(@company AS uuid) AND resource_id=e.id
                        AND action='employee.transferred')
                  FROM hr.employee e WHERE company_id=CAST(@company AS uuid)
                    AND id=CAST(@employee AS uuid)
                '''),
                parameters: {'company': company, 'employee': employeeA},
              );
              expect(movedState.single[0], branchB);
              expect(movedState.single[1], 3);
              expect(movedState.single[2], 1);
              expect(movedState.single[3], 1);

              final nullBranchDenied = await call(
                'PATCH',
                '$employeesPath/$companyOnlyEmployee/transfer',
                token: branchToken,
                body: {
                  'source_branch_id': null,
                  'branch_id': branchA,
                  'organization_unit_id': null,
                },
                headers: {
                  'if-match': '1',
                  'x-operation-id': '49400000-0000-4000-a000-000000000015',
                },
              );
              expect(nullBranchDenied.status, 403);
              final managerList = await call(
                'GET',
                '$companyPath/employees',
                token: managerToken,
              );
              expect(managerList.status, 200);
              expect(managerList.body['can_manage'], isTrue);
              expect(
                (managerList.body['employees'] as List)
                    .any((row) => row['id'] == companyOnlyEmployee),
                isTrue,
              );
              final nullBranchUpdated = await call(
                'PUT',
                '$companyPath/employees/$companyOnlyEmployee',
                token: managerToken,
                body: {
                  'employee_no': employeeNoNull,
                  'hire_date': '2020-01-01',
                  'source_branch_id': null,
                  'branch_id': null,
                  'organization_unit_id': null,
                  'personal': {
                    'name_ar': 'موظف نطاق اختبار',
                    'name_en': 'Company Scope Only Updated',
                    'identity_number': 'private-Company Scope Only',
                  },
                },
                headers: {
                  'if-match': '1',
                  'x-operation-id': '49400000-0000-4000-a000-000000000016',
                },
              );
              expect(nullBranchUpdated.status, 200, reason: '${nullBranchUpdated.body}');
              final nullSchedulePath =
                  '$companyPath/employees/$companyOnlyEmployee/work-schedules';
              const nullScheduleBody = {
                'name': 'Synthetic company-only employee schedule',
                'type': 'fixed',
                'weekdays': [1, 2, 3, 4, 5],
                'effective_from': '2034-01-01',
                'start_time': '09:00',
                'end_time': '17:00',
                'ends_next_day': false,
              };
              final branchNullSchedule = await call(
                'POST',
                nullSchedulePath,
                token: branchToken,
                body: nullScheduleBody,
                headers: {
                  'if-match': '2',
                  'x-operation-id': '49400000-0000-4000-a000-000000000022',
                },
              );
              expect(branchNullSchedule.status, 403);
              expect(branchNullSchedule.body['error'], 'forbidden');
              final managerNullSchedule = await call(
                'POST',
                nullSchedulePath,
                token: managerToken,
                body: nullScheduleBody,
                headers: {
                  'if-match': '2',
                  'x-operation-id': '49400000-0000-4000-a000-000000000023',
                },
              );
              expect(managerNullSchedule.status, 201, reason: '${managerNullSchedule.body}');
              final managerNullScheduleReceipt = await owner.execute(
                Sql.named('''
                  SELECT scope_branch_ids IS NULL,
                    scope_permissions=ARRAY['employee.manage','employee.read_sensitive']::text[]
                  FROM hr.operation_receipt
                  WHERE company_id=CAST(@company AS uuid) AND user_id=CAST(@actor AS uuid)
                    AND operation_id=CAST(@operation AS uuid)
                '''),
                parameters: {
                  'company': company,
                  'actor': id,
                  'operation': '49400000-0000-4000-a000-000000000023',
                },
              );
              expect(managerNullScheduleReceipt.single[0], isTrue);
              expect(managerNullScheduleReceipt.single[1], isTrue);
              final nullReceipts = await owner.execute(
                Sql.named('''
                  SELECT count(*)::int FROM hr.operation_receipt
                  WHERE company_id=CAST(@company AS uuid) AND user_id=CAST(@actor AS uuid)
                    AND operation_id IN (CAST(@create AS uuid),CAST(@update AS uuid))
                    AND scope_branch_ids IS NULL
                '''),
                parameters: {
                  'company': company,
                  'actor': id,
                  'create': '49400000-0000-4000-a000-000000000003',
                  'update': '49400000-0000-4000-a000-000000000016',
                },
              );
              expect(nullReceipts.single.first, 2);

              final failedReceiptRows = await owner.execute(
                Sql.named('''
                  SELECT count(*)::int FROM hr.operation_receipt
                  WHERE company_id=CAST(@company AS uuid) AND user_id=CAST(@actor AS uuid)
                    AND operation_id IN (
                      CAST(@denied_a AS uuid),CAST(@denied_b AS uuid),
                      CAST(@mismatch AS uuid),CAST(@null_scope AS uuid),
                      CAST(@group_schedule AS uuid),CAST(@schedule_swap AS uuid),
                      CAST(@null_schedule AS uuid))
                '''),
                parameters: {
                  'company': company,
                  'actor': branchActor,
                  'denied_a': '49400000-0000-4000-a000-000000000010',
                  'denied_b': '49400000-0000-4000-a000-000000000011',
                  'mismatch': '49400000-0000-4000-a000-000000000012',
                  'null_scope': '49400000-0000-4000-a000-000000000015',
                  'group_schedule': '49400000-0000-4000-a000-000000000019',
                  'schedule_swap': '49400000-0000-4000-a000-000000000020',
                  'null_schedule': '49400000-0000-4000-a000-000000000022',
                },
              );
              expect(failedReceiptRows.single.first, 0);

              final branchEmployeeNo =
                  'BR${suffix.substring(0, 8).toUpperCase()}';
              final branchEmployeeCreateBody = <String, dynamic>{
                'employee_no': branchEmployeeNo,
                'hire_date': '2030-01-01',
                'branch_id': branchB,
                'personal': {
                  'name_ar': 'موظف نطاق إنشاء',
                  'name_en': 'Branch receipt create',
                  'identity_number': 'receipt-create-$suffix',
                },
              };
              const branchCreateOperation =
                  '49800000-0000-4000-a000-000000000001';
              final branchEmployeeCreate = await call(
                'POST',
                employeesPath,
                token: branchToken,
                body: branchEmployeeCreateBody,
                headers: {'x-operation-id': branchCreateOperation},
              );
              expect(branchEmployeeCreate.status, 201,
                  reason: '${branchEmployeeCreate.body}');
              final branchReceiptEmployee =
                  branchEmployeeCreate.body['employee']['id'] as String;
              createdIds.add(branchReceiptEmployee);
              employeeIds.add(branchReceiptEmployee);
              final branchEmployeeUpdateBody = <String, dynamic>{
                'employee_no': branchEmployeeNo,
                'hire_date': '2030-01-01',
                'source_branch_id': branchB,
                'branch_id': branchB,
                'organization_unit_id': null,
                'personal': {
                  'name_ar': 'موظف نطاق تحديث',
                  'name_en': 'Branch receipt updated',
                  'identity_number': 'receipt-updated-$suffix',
                },
              };
              const branchUpdateOperation =
                  '49800000-0000-4000-a000-000000000002';
              final branchEmployeeUpdate = await call(
                'PUT',
                '$employeesPath/$branchReceiptEmployee',
                token: branchToken,
                body: branchEmployeeUpdateBody,
                headers: {
                  'if-match': '1',
                  'x-operation-id': branchUpdateOperation,
                },
              );
              expect(branchEmployeeUpdate.status, 200,
                  reason: '${branchEmployeeUpdate.body}');
              expect(branchEmployeeUpdate.body['employee']['version'], 2);
              final successfulBranchEmployeeState = await owner.execute(
                Sql.named('''
                  SELECT e.version,
                    (SELECT count(*)::int FROM hr.employee_history h
                      WHERE h.company_id=e.company_id AND h.employee_id=e.id),
                    (SELECT md5(encode(p.payload_ciphertext,'hex'))
                      FROM hr.employee_private p
                      WHERE p.company_id=e.company_id AND p.employee_id=e.id),
                    (SELECT count(*)::int FROM hr.audit_event a
                      WHERE a.company_id=e.company_id AND a.resource_id=e.id),
                    (SELECT count(*)::int FROM hr.operation_receipt r
                      WHERE r.company_id=e.company_id AND r.user_id=CAST(@actor AS uuid)
                        AND r.operation_id IN
                          (CAST(@create_operation AS uuid),CAST(@update_operation AS uuid)))
                  FROM hr.employee e
                  WHERE e.company_id=CAST(@company AS uuid)
                    AND e.id=CAST(@employee AS uuid)
                '''),
                parameters: {
                  'company': company,
                  'employee': branchReceiptEmployee,
                  'actor': branchActor,
                  'create_operation': branchCreateOperation,
                  'update_operation': branchUpdateOperation,
                },
              );
              expect(successfulBranchEmployeeState.single[0], 2);
              expect(successfulBranchEmployeeState.single[4], 2);
              final scopedEmployeeReceipts = await owner.execute(
                Sql.named('''
                  SELECT scope_branch_ids::text,
                    scope_permissions=ARRAY['employee.manage','employee.read_sensitive']::text[]
                  FROM hr.operation_receipt
                  WHERE company_id=CAST(@company AS uuid)
                    AND user_id=CAST(@actor AS uuid)
                    AND operation_id IN
                      (CAST(@create_operation AS uuid),CAST(@update_operation AS uuid))
                  ORDER BY operation_id
                '''),
                parameters: {
                  'company': company,
                  'actor': branchActor,
                  'create_operation': branchCreateOperation,
                  'update_operation': branchUpdateOperation,
                },
              );
              expect(scopedEmployeeReceipts, hasLength(2));
              for (final receipt in scopedEmployeeReceipts) {
                expect(receipt[0], '{$branchB}');
                expect(receipt[1], isTrue);
              }
              await owner.execute(
                Sql.named('''
                  DELETE FROM hr.role_permission
                  WHERE company_id=CAST(@company AS uuid)
                    AND role_code=@role AND permission='employee.read_sensitive'
                '''),
                parameters: {'company': company, 'role': managerBRole},
              );
              try {
                final createReplayWithoutSensitive = await call(
                  'POST',
                  employeesPath,
                  token: branchToken,
                  body: branchEmployeeCreateBody,
                  headers: {'x-operation-id': branchCreateOperation},
                );
                expect(createReplayWithoutSensitive.status, 403,
                    reason: '${createReplayWithoutSensitive.body}');
                expect(createReplayWithoutSensitive.body['error'], 'forbidden');
                final updateReplayWithoutSensitive = await call(
                  'PUT',
                  '$employeesPath/$branchReceiptEmployee',
                  token: branchToken,
                  body: branchEmployeeUpdateBody,
                  headers: {
                    'if-match': '1',
                    'x-operation-id': branchUpdateOperation,
                  },
                );
                expect(updateReplayWithoutSensitive.status, 403,
                    reason: '${updateReplayWithoutSensitive.body}');
                expect(updateReplayWithoutSensitive.body['error'], 'forbidden');
              } finally {
                await owner.execute(
                  Sql.named('''
                    INSERT INTO hr.role_permission(company_id,role_code,permission)
                    VALUES(CAST(@company AS uuid),@role,'employee.read_sensitive')
                    ON CONFLICT DO NOTHING
                  '''),
                  parameters: {'company': company, 'role': managerBRole},
                );
              }
              final deniedReplayEmployeeState = await owner.execute(
                Sql.named('''
                  SELECT e.version,
                    (SELECT count(*)::int FROM hr.employee_history h
                      WHERE h.company_id=e.company_id AND h.employee_id=e.id),
                    (SELECT md5(encode(p.payload_ciphertext,'hex'))
                      FROM hr.employee_private p
                      WHERE p.company_id=e.company_id AND p.employee_id=e.id),
                    (SELECT count(*)::int FROM hr.audit_event a
                      WHERE a.company_id=e.company_id AND a.resource_id=e.id),
                    (SELECT count(*)::int FROM hr.operation_receipt r
                      WHERE r.company_id=e.company_id AND r.user_id=CAST(@actor AS uuid)
                        AND r.operation_id IN
                          (CAST(@create_operation AS uuid),CAST(@update_operation AS uuid)))
                  FROM hr.employee e
                  WHERE e.company_id=CAST(@company AS uuid)
                    AND e.id=CAST(@employee AS uuid)
                '''),
                parameters: {
                  'company': company,
                  'employee': branchReceiptEmployee,
                  'actor': branchActor,
                  'create_operation': branchCreateOperation,
                  'update_operation': branchUpdateOperation,
                },
              );
              expect(deniedReplayEmployeeState.single.toList(),
                  successfulBranchEmployeeState.single.toList());
              final branchEmployeeNoCount = await owner.execute(
                Sql.named('''
                  SELECT count(*)::int FROM hr.employee
                  WHERE company_id=CAST(@company AS uuid) AND employee_no=@employee_no
                '''),
                parameters: {'company': company, 'employee_no': branchEmployeeNo},
              );
              expect(branchEmployeeNoCount.single.first, 1);

              await owner.execute(
                Sql.named(
                  'UPDATE hr.app_user SET disabled_at=clock_timestamp() WHERE id=CAST(@actor AS uuid)',
                ),
                parameters: {'actor': branchActor},
              );
              final disabledScheduleRead = await call(
                'GET',
                schedulePathB,
                token: branchToken,
              );
              expect(disabledScheduleRead.status, 401);
              expect(disabledScheduleRead.body['error'], 'unauthorized');
              final disabledScheduleRows = await runtime.runTx((tx) async {
                await tx.execute(
                  Sql.named("SELECT set_config('hr.actor_id',@actor,true)"),
                  parameters: {'actor': branchActor},
                );
                return tx.execute(
                  Sql.named('''
                    SELECT count(*)::int FROM hr.employee_work_schedule_change
                    WHERE company_id=CAST(@company AS uuid)
                      AND employee_id=CAST(@employee AS uuid)
                  '''),
                  parameters: {'company': company, 'employee': employeeB},
                );
              });
              expect(disabledScheduleRows.single.first, 0);
            } finally {
              await owner.runTx((tx) async {
                for (final policy in managedPayrollPolicyIds) {
                  await tx.execute(
                    Sql.named('''
                      DELETE FROM hr.${policy.table}
                      WHERE company_id=CAST(@company AS uuid)
                        AND id=CAST(@id AS uuid)
                    '''),
                    parameters: {'company': company, 'id': policy.id},
                  );
                  await tx.execute(
                    Sql.named('''
                      DELETE FROM hr.audit_event
                      WHERE company_id=CAST(@company AS uuid)
                        AND (details->>'policy_id'=@id OR details->>'rate_id'=@id)
                    '''),
                    parameters: {'company': company, 'id': policy.id},
                  );
                }
                for (final employeeId in createdIds) {
                  for (final table in [
                    'employee_disciplinary_history',
                    'employee_disciplinary_record',
                    'employee_promotion',
                    'employee_work_schedule_change',
                    'employee_training_history',
                    'employee_training_record',
                    'employee_profile_photo',
                    'employee_performance_history',
                    'employee_performance_review',
                    'employee_asset_history',
                    'employee_asset',
                    'employee_loan_history',
                    'employee_loan',
                    'employee_document_history',
                    'employee_document',
                    'employee_leave_history',
                    'employee_leave',
                    'employee_job_title_assignment',
                    'employee_grade_assignment',
                    'employee_employment_type_assignment',
                    'employee_contract_revision',
                    'employee_contract_approval_event',
                    'employee_contract_history',
                    'employee_contract',
                    'employee_compensation',
                    'employee_private_index',
                    'employee_history',
                    'employee_private',
                  ]) {
                    await tx.execute(
                      Sql.named('''
                        DELETE FROM hr.$table
                        WHERE company_id=CAST(@company AS uuid)
                          AND employee_id=CAST(@employee AS uuid)
                      '''),
                      parameters: {'company': company, 'employee': employeeId},
                    );
                  }
                  await tx.execute(
                    Sql.named('DELETE FROM hr.employee WHERE company_id=CAST(@company AS uuid) AND id=CAST(@employee AS uuid)'),
                    parameters: {'company': company, 'employee': employeeId},
                  );
                  await tx.execute(
                    Sql.named('DELETE FROM hr.audit_event WHERE company_id=CAST(@company AS uuid) AND resource_id=CAST(@employee AS uuid)'),
                    parameters: {'company': company, 'employee': employeeId},
                  );
                }
                for (final catalog in [
                  (table: 'job_title', id: managedTitleId),
                  (table: 'employee_grade', id: managedGradeId),
                  (table: 'employment_type', id: managedEmploymentTypeId),
                ]) {
                  if (catalog.id != null) {
                    await tx.execute(
                      Sql.named('DELETE FROM hr.${catalog.table} WHERE id=CAST(@id AS uuid)'),
                      parameters: {'id': catalog.id},
                    );
                  }
                }
                await tx.execute(
                  Sql.named('''
                    DELETE FROM hr.operation_receipt
                    WHERE company_id=CAST(@company AS uuid)
                      AND (operation_id::text LIKE '49400000-%'
                        OR operation_id::text LIKE '496%'
                        OR operation_id::text LIKE @payroll_operation_pattern)
                  '''),
                  parameters: {
                    'company': company,
                    'payroll_operation_pattern': '$payrollOperationPrefix-%',
                  },
                );
                for (final employeeId in createdIds) {
                  await tx.execute(
                    Sql.named('DELETE FROM hr.audit_event WHERE company_id=CAST(@company AS uuid) AND resource_id=CAST(@employee AS uuid)'),
                    parameters: {'company': company, 'employee': employeeId},
                  );
                }
                await tx.execute(
                  Sql.named('DELETE FROM hr.operation_receipt WHERE company_id=CAST(@company AS uuid) AND user_id=CAST(@actor AS uuid)'),
                  parameters: {'company': company, 'actor': branchActor},
                );
                await tx.execute(
                  Sql.named('DELETE FROM hr.user_branch_role WHERE company_id=CAST(@company AS uuid) AND user_id=CAST(@actor AS uuid)'),
                  parameters: {'company': company, 'actor': branchActor},
                );
                await tx.execute(
                  Sql.named('DELETE FROM hr.user_branch_role_version WHERE company_id=CAST(@company AS uuid) AND user_id=CAST(@actor AS uuid)'),
                  parameters: {'company': company, 'actor': branchActor},
                );
                await tx.execute(
                  Sql.named('DELETE FROM hr.session WHERE user_id=CAST(@actor AS uuid)'),
                  parameters: {'actor': branchActor},
                );
                await tx.execute(
                  Sql.named('DELETE FROM hr.membership WHERE company_id=CAST(@company AS uuid) AND user_id=CAST(@actor AS uuid)'),
                  parameters: {'company': company, 'actor': branchActor},
                );
                await tx.execute(
                  Sql.named('DELETE FROM hr.role_permission WHERE company_id=CAST(@company AS uuid) AND role_code IN (@reader,@manager_a,@manager_b)'),
                  parameters: {
                    'company': company,
                    'reader': readerRole,
                    'manager_a': managerARole,
                    'manager_b': managerBRole,
                  },
                );
                await tx.execute(
                  Sql.named('DELETE FROM hr.company_role WHERE company_id=CAST(@company AS uuid) AND role_code IN (@reader,@manager_a,@manager_b)'),
                  parameters: {
                    'company': company,
                    'reader': readerRole,
                    'manager_a': managerARole,
                    'manager_b': managerBRole,
                  },
                );
                await tx.execute(
                  Sql.named('DELETE FROM hr.app_user WHERE id=CAST(@actor AS uuid)'),
                  parameters: {'actor': branchActor},
                );
                for (final branch in [branchA, branchB]) {
                  await tx.execute(
                    Sql.named('DELETE FROM hr.branch WHERE company_id=CAST(@company AS uuid) AND id=CAST(@branch AS uuid)'),
                    parameters: {'company': company, 'branch': branch},
                  );
                }
              });
            }
          },
        );
      });
      test(
        'F06 branch scoped lifecycle, private writes, replay, and history stay isolated',
        () async {
          final login = await call(
            'POST',
            '/v1/session',
            body: {'username': user, 'password': secret},
          );
          final managerToken = login.body['token'] as String;
          final company = firstId!;
          final employeesPath = '/v1/companies/$company/employees';
          final prefix = randomBytes(8)
              .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
              .join()
              .toUpperCase();
          final operationPrefix = prefix.substring(0, 8).toLowerCase();
          var operationIndex = 0;
          var employeeIndex = 0;
          String operationId() =>
              '$operationPrefix-0000-4000-a000-${(operationIndex++).toString().padLeft(12, '0')}';
          final readerRole = 'f06_reader_$prefix'.toLowerCase();
          final managerRole = 'f06_manager_$prefix'.toLowerCase();
          String? branchActorId;
          String? branchToken;
          var companySensitiveRemoved = false;
          var branchSensitiveRemoved = false;

          Future<String> createBranch(String code, String name) async {
            final rows = await owner.execute(
              Sql.named('''
                INSERT INTO hr.branch(company_id,code,name_ar,name_en,name_fr)
                VALUES(CAST(@company AS uuid),@code,'فرع اختبار النطاق',@name,@name)
                RETURNING id::text
              '''),
              parameters: {'company': company, 'code': code, 'name': name},
            );
            final branch = rows.single.first as String;
            extraBranchIds.add(branch);
            return branch;
          }

          Future<Map<String, dynamic>> createEmployee({
            required String label,
            String? branch,
          }) async {
            final employeeNo =
                'F06${label.toUpperCase()}${(employeeIndex++).toString().padLeft(2, '0')}$prefix';
            final personal = {
              'name_ar': 'موظف F06 اصطناعي $label',
              'name_en': 'Synthetic F06 $label',
              'identity_number': 'F06-ID-$label-$prefix',
              'phone': '+961 70 00${employeeIndex.toString().padLeft(4, '0')}',
            };
            final response = await call(
              'POST',
              employeesPath,
              token: managerToken,
              body: {
                'employee_no': employeeNo,
                'hire_date': '2028-01-01',
                'branch_id': branch,
                'personal': personal,
              },
              headers: {'x-operation-id': operationId()},
            );
            expect(response.status, 201, reason: '${response.body}');
            final record = Map<String, dynamic>.from(response.body['employee']);
            employeeIds.add(record['id'] as String);
            return record;
          }

          Future<List<dynamic>> employeeSnapshot(String employee) async {
            final rows = await owner.execute(
              Sql.named('''
                SELECT e.employee_no,e.status,e.branch_id::text,
                  e.organization_unit_id::text,e.version,e.archived_at IS NOT NULL,
                  (SELECT md5(encode(p.payload_ciphertext,'hex'))
                   FROM hr.employee_private p
                   WHERE p.company_id=e.company_id AND p.employee_id=e.id),
                  (SELECT count(*)::int FROM hr.employee_history h
                   WHERE h.company_id=e.company_id AND h.employee_id=e.id),
                  (SELECT count(*)::int FROM hr.audit_event a
                   WHERE a.company_id=e.company_id AND a.resource_id=e.id),
                  e.company_id::text,e.hire_date::text,e.updated_at::text
                FROM hr.employee e
                WHERE e.company_id=CAST(@company AS uuid)
                  AND e.id=CAST(@employee AS uuid)
              '''),
              parameters: {'company': company, 'employee': employee},
            );
            return rows.single.toList();
          }

          Future<int> employeeNoCount(String employeeNo) async {
            final rows = await owner.execute(
              Sql.named('''
                SELECT count(*)::int FROM hr.employee
                WHERE company_id=CAST(@company AS uuid) AND employee_no=@employee_no
              '''),
              parameters: {'company': company, 'employee_no': employeeNo},
            );
            return rows.single.first as int;
          }

          Future<int> auditActionCount(String actor, String action) async {
            final rows = await owner.execute(
              Sql.named('''
                SELECT count(*)::int FROM hr.audit_event
                WHERE company_id=CAST(@company AS uuid)
                  AND user_id=CAST(@actor AS uuid) AND action=@action
              '''),
              parameters: {
                'company': company,
                'actor': actor,
                'action': action,
              },
            );
            return rows.single.first as int;
          }

          Future<List<List<dynamic>>> receiptSnapshot(
            String actor,
            String operation, {
            String? receiptCompany,
          }) async {
            final rows = await owner.execute(
              Sql.named('''
                SELECT encode(request_digest,'hex'),response::text,
                  scope_branch_ids::text,scope_permissions::text
                FROM hr.operation_receipt
                WHERE company_id=CAST(@company AS uuid)
                  AND user_id=CAST(@actor AS uuid)
                  AND operation_id=CAST(@operation AS uuid)
              '''),
              parameters: {
                'company': receiptCompany ?? company,
                'actor': actor,
                'operation': operation,
              },
            );
            return rows.map((row) => row.toList()).toList();
          }

          Future<List<List<dynamic>>> eventCounts(
            String employee,
            String action,
          ) async {
            final rows = await owner.execute(
              Sql.named('''
                SELECT
                  (SELECT count(*)::int FROM hr.employee_history
                   WHERE company_id=CAST(@company AS uuid)
                     AND employee_id=CAST(@employee AS uuid) AND action=@history_action),
                  (SELECT count(*)::int FROM hr.audit_event
                   WHERE company_id=CAST(@company AS uuid)
                     AND resource_id=CAST(@employee AS uuid) AND action=@audit_action)
              '''),
              parameters: {
                'company': company,
                'employee': employee,
                'history_action': action,
                'audit_action': 'employee.$action',
              },
            );
            return rows.map((row) => row.toList()).toList();
          }

          final otherCompany = (await owner.execute(
            "SELECT id::text FROM hr.company WHERE code='SYNTH_B'",
          )).single.first as String;

          try {
            final branchA = await createBranch('F06A$prefix', 'F06 scope A');
            final branchB = await createBranch('F06B$prefix', 'F06 scope B');
            final employeeA = await createEmployee(label: 'A', branch: branchA);
            final employeeBUpdate = await createEmployee(
              label: 'BU',
              branch: branchB,
            );
            final employeeBStatus = await createEmployee(
              label: 'BS',
              branch: branchB,
            );
            final employeeBArchive = await createEmployee(
              label: 'BA',
              branch: branchB,
            );
            final employeeNull = await createEmployee(label: 'NULL');

            final hash = (await owner.execute(
              Sql.named(
                'SELECT password_hash FROM hr.app_user WHERE id=CAST(@id AS uuid)',
              ),
              parameters: {'id': id},
            )).single.first as String;
            final actorRow = await owner.execute(
              Sql.named('''
                INSERT INTO hr.app_user(username,password_hash)
                VALUES(@username,@hash) RETURNING id::text
              '''),
              parameters: {
                'username': 'f06_actor_${prefix.toLowerCase()}',
                'hash': hash,
              },
            );
            branchActorId = actorRow.single.first as String;
            await owner.runTx((tx) async {
              await tx.execute(
                Sql.named('''
                  INSERT INTO hr.membership(company_id,user_id)
                  VALUES(CAST(@company AS uuid),CAST(@actor AS uuid))
                '''),
                parameters: {'company': company, 'actor': branchActorId},
              );
              await tx.execute(
                Sql.named('''
                  INSERT INTO hr.company_role(company_id,role_code,title)
                  VALUES(CAST(@company AS uuid),@reader,'F06 scoped reader'),
                    (CAST(@company AS uuid),@manager,'F06 scoped manager')
                '''),
                parameters: {
                  'company': company,
                  'reader': readerRole,
                  'manager': managerRole,
                },
              );
              await tx.execute(
                Sql.named('''
                  INSERT INTO hr.role_permission(company_id,role_code,permission)
                  VALUES(CAST(@company AS uuid),@reader,'employee.read'),
                    (CAST(@company AS uuid),@reader,'branch.read'),
                    (CAST(@company AS uuid),@manager,'employee.read'),
                    (CAST(@company AS uuid),@manager,'employee.manage'),
                    (CAST(@company AS uuid),@manager,'employee.read_sensitive'),
                    (CAST(@company AS uuid),@manager,'branch.read')
                '''),
                parameters: {
                  'company': company,
                  'reader': readerRole,
                  'manager': managerRole,
                },
              );
              await tx.execute(
                Sql.named('''
                  INSERT INTO hr.user_branch_role(
                    company_id,branch_id,user_id,role_code,created_by)
                  VALUES(CAST(@company AS uuid),CAST(@branch_a AS uuid),
                    CAST(@actor AS uuid),@reader,CAST(@creator AS uuid)),
                    (CAST(@company AS uuid),CAST(@branch_b AS uuid),
                    CAST(@actor AS uuid),@manager,CAST(@creator AS uuid))
                '''),
                parameters: {
                  'company': company,
                  'branch_a': branchA,
                  'branch_b': branchB,
                  'actor': branchActorId,
                  'reader': readerRole,
                  'manager': managerRole,
                  'creator': id,
                },
              );
            });
            final actorLogin = await call(
              'POST',
              '/v1/session',
              body: {
                'username': 'f06_actor_${prefix.toLowerCase()}',
                'password': secret,
              },
            );
            expect(actorLogin.status, 201, reason: '${actorLogin.body}');
            branchToken = actorLogin.body['token'] as String;
            final actor = branchActorId!;

            // A read-only branch grant cannot create/update employees there,
            // and a branch-only actor cannot write company-only employees.
            final branchACreateOperation = operationId();
            final branchACreateAuditBefore =
                await auditActionCount(branchActorId!, 'employee.created');
            final deniedBranchACreate = await call(
              'POST',
              employeesPath,
              token: branchToken,
              body: {
                'employee_no': 'F06DENYA$prefix',
                'hire_date': '2028-01-01',
                'branch_id': branchA,
                'personal': {'name_ar': 'مرفوض اصطناعي', 'name_en': 'Denied A'},
              },
              headers: {'x-operation-id': branchACreateOperation},
            );
            expect(deniedBranchACreate.status, 403);
            expect(deniedBranchACreate.body, {'error': 'forbidden'});
            expect(await employeeNoCount('F06DENYA$prefix'), 0);
            expect(
              await auditActionCount(branchActorId!, 'employee.created'),
              branchACreateAuditBefore,
            );
            final employeeAUpdateBody = {
              'employee_no': employeeA['employee_no'],
              'hire_date': employeeA['hire_date'],
              'source_branch_id': branchA,
              'branch_id': branchA,
              'organization_unit_id': null,
              'personal': {
                'name_ar': 'موظف A محدث',
                'name_en': 'Denied branch A update',
              },
            };
            final branchAUpdateOperation = operationId();
            final employeeABefore = await employeeSnapshot(employeeA['id'] as String);
            final deniedBranchAUpdate = await call(
              'PUT',
              '$employeesPath/${employeeA['id']}',
              token: branchToken,
              body: employeeAUpdateBody,
              headers: {
                'if-match': '1',
                'x-operation-id': branchAUpdateOperation,
              },
            );
            expect(deniedBranchAUpdate.status, 403);
            expect(deniedBranchAUpdate.body, {'error': 'forbidden'});
            expect(await employeeSnapshot(employeeA['id'] as String), employeeABefore);

            final nullCreateOperation = operationId();
            final nullCreateAuditBefore =
                await auditActionCount(branchActorId!, 'employee.created');
            final deniedNullCreate = await call(
              'POST',
              employeesPath,
              token: branchToken,
              body: {
                'employee_no': 'F06DENYN$prefix',
                'hire_date': '2028-01-01',
                'branch_id': null,
                'personal': {'name_ar': 'مرفوض بلا فرع', 'name_en': 'Denied null'},
              },
              headers: {'x-operation-id': nullCreateOperation},
            );
            expect(deniedNullCreate.status, 403);
            expect(deniedNullCreate.body, {'error': 'forbidden'});
            expect(await employeeNoCount('F06DENYN$prefix'), 0);
            expect(
              await auditActionCount(branchActorId!, 'employee.created'),
              nullCreateAuditBefore,
            );
            final nullEmployeeBefore =
                await employeeSnapshot(employeeNull['id'] as String);
            final nullUpdateOperation = operationId();
            final deniedNullUpdate = await call(
              'PUT',
              '$employeesPath/${employeeNull['id']}',
              token: branchToken,
              body: {
                'employee_no': employeeNull['employee_no'],
                'hire_date': employeeNull['hire_date'],
                'source_branch_id': null,
                'branch_id': null,
                'organization_unit_id': null,
                'personal': {'name_ar': 'مرفوض بلا فرع', 'name_en': 'Denied null'},
              },
              headers: {
                'if-match': '1',
                'x-operation-id': nullUpdateOperation,
              },
            );
            expect(deniedNullUpdate.status, 403);
            expect(deniedNullUpdate.body, {'error': 'forbidden'});
            expect(await employeeSnapshot(employeeNull['id'] as String), nullEmployeeBefore);
            for (final operation in [
              branchACreateOperation,
              branchAUpdateOperation,
              nullCreateOperation,
              nullUpdateOperation,
            ]) {
              expect(await receiptSnapshot(actor, operation), isEmpty);
            }

            // An authorized branch-B private update commits once. Exact replay
            // is stable; changing input under its operation ID conflicts.
            final updateOperation = operationId();
            final updateBody = {
              'employee_no': employeeBUpdate['employee_no'],
              'hire_date': employeeBUpdate['hire_date'],
              'source_branch_id': branchB,
              'branch_id': branchB,
              'organization_unit_id': null,
              'personal': {
                'name_ar': 'اسم خاص اصطناعي F06',
                'name_en': 'F06 private value $prefix',
                'identity_number': 'F06-SECRET-$prefix',
                'phone': '+961 70 000099',
              },
            };
            final updateBefore =
                await employeeSnapshot(employeeBUpdate['id'] as String);
            final updateResponse = await call(
              'PUT',
              '$employeesPath/${employeeBUpdate['id']}',
              token: branchToken,
              body: updateBody,
              headers: {'if-match': '1', 'x-operation-id': updateOperation},
            );
            expect(updateResponse.status, 200,
                reason: '${updateResponse.body}');
            expect(updateResponse.body['employee']['version'], 2);
            expect(jsonEncode(updateResponse.body), isNot(contains('F06-SECRET-$prefix')));
            final updateAfter =
                await employeeSnapshot(employeeBUpdate['id'] as String);
            expect(updateAfter[4], 2);
            expect(updateAfter[6], isNot(updateBefore[6]));
            expect(updateAfter[9], updateBefore[9]);
            expect(updateAfter[10], updateBefore[10]);
            expect(updateAfter[7], updateBefore[7] + 1);
            expect(await eventCounts(employeeBUpdate['id'] as String, 'updated'), [
              [1, 1],
            ]);
            final updateReceipt = await receiptSnapshot(actor, updateOperation);
            expect(updateReceipt, hasLength(1));
            expect(updateReceipt.single[2], '{$branchB}');
            expect(
              updateReceipt.single[3],
              "{employee.manage,employee.read_sensitive}",
            );
            final updateReplay = await call(
              'PUT',
              '$employeesPath/${employeeBUpdate['id']}',
              token: branchToken,
              body: updateBody,
              headers: {'if-match': '1', 'x-operation-id': updateOperation},
            );
            expect(updateReplay.status, 200);
            expect(updateReplay.body, updateResponse.body);
            expect(await employeeSnapshot(employeeBUpdate['id'] as String), updateAfter);
            expect(await receiptSnapshot(actor, updateOperation), updateReceipt);
            final changedUpdateReplay = await call(
              'PUT',
              '$employeesPath/${employeeBUpdate['id']}',
              token: branchToken,
              body: {
                ...updateBody,
                'personal': {
                  ...updateBody['personal'] as Map<String, dynamic>,
                  'phone': '+961 70 000098',
                },
              },
              headers: {'if-match': '1', 'x-operation-id': updateOperation},
            );
            expect(changedUpdateReplay.status, 409);
            expect(await employeeSnapshot(employeeBUpdate['id'] as String), updateAfter);
            expect(await receiptSnapshot(actor, updateOperation), updateReceipt);

            final staleUpdateOperation = operationId();
            final staleUpdate = await call(
              'PUT',
              '$employeesPath/${employeeBUpdate['id']}',
              token: branchToken,
              body: updateBody,
              headers: {
                'if-match': '1',
                'x-operation-id': staleUpdateOperation,
              },
            );
            expect(staleUpdate.status, 409);
            expect(await employeeSnapshot(employeeBUpdate['id'] as String), updateAfter);
            expect(await receiptSnapshot(actor, staleUpdateOperation), isEmpty);

            // History exposes event metadata, never the private profile values.
            final visibleHistory = await call(
              'GET',
              '$employeesPath/${employeeBUpdate['id']}/history',
              token: branchToken,
            );
            expect(visibleHistory.status, 200);
            final historyRows = visibleHistory.body['history'] as List;
            expect(historyRows, hasLength(2));
            const historyKeys = {
              'id',
              'employee_id',
              'action',
              'version',
              'changed_fields',
              'occurred_at',
            };
            for (final row in historyRows.cast<Map<String, dynamic>>()) {
              expect(row.keys.toSet(), historyKeys);
            }
            final historyJson = jsonEncode(visibleHistory.body);
            expect(historyJson, isNot(contains('F06 private value $prefix')));
            expect(historyJson, isNot(contains('F06-SECRET-$prefix')));
            expect(historyJson, isNot(contains('phone": "+961')));

            // A read-only branch-A grant cannot change status/archive; stale,
            // missing-source, and wrong-source status attempts are write-free.
            final employeeABeforeStatus =
                await employeeSnapshot(employeeA['id'] as String);
            final readOnlyStatusOperation = operationId();
            final readOnlyStatus = await call(
              'PATCH',
              '$employeesPath/${employeeA['id']}/status',
              token: branchToken,
              body: {'status': 'suspended', 'source_branch_id': branchA},
              headers: {
                'if-match': '1',
                'x-operation-id': readOnlyStatusOperation,
              },
            );
            expect(readOnlyStatus.status, 403);
            expect(readOnlyStatus.body, {'error': 'forbidden'});
            final readOnlyArchiveOperation = operationId();
            final readOnlyArchive = await call(
              'DELETE',
              '$employeesPath/${employeeA['id']}',
              token: branchToken,
              body: {'source_branch_id': branchA},
              headers: {
                'if-match': '1',
                'x-operation-id': readOnlyArchiveOperation,
              },
            );
            expect(readOnlyArchive.status, 403);
            expect(readOnlyArchive.body, {'error': 'forbidden'});
            expect(await employeeSnapshot(employeeA['id'] as String), employeeABeforeStatus);
            expect(await receiptSnapshot(actor, readOnlyStatusOperation), isEmpty);
            expect(await receiptSnapshot(actor, readOnlyArchiveOperation), isEmpty);

            final statusOperation = operationId();
            final statusBody = {
              'status': 'suspended',
              'source_branch_id': branchB,
            };
            final statusBefore =
                await employeeSnapshot(employeeBStatus['id'] as String);
            final statusResponse = await call(
              'PATCH',
              '$employeesPath/${employeeBStatus['id']}/status',
              token: branchToken,
              body: statusBody,
              headers: {'if-match': '1', 'x-operation-id': statusOperation},
            );
            expect(statusResponse.status, 200,
                reason: '${statusResponse.body}');
            expect(statusResponse.body['employee']['version'], 2);
            expect(statusResponse.body['employee']['status'], 'suspended');
            final statusAfter =
                await employeeSnapshot(employeeBStatus['id'] as String);
            expect(statusAfter[1], 'suspended');
            expect(statusAfter[4], 2);
            expect(statusAfter[0], statusBefore[0]);
            expect(statusAfter[2], statusBefore[2]);
            expect(statusAfter[3], statusBefore[3]);
            expect(statusAfter[6], statusBefore[6]);
            expect(statusAfter[9], statusBefore[9]);
            expect(statusAfter[10], statusBefore[10]);
            expect(await eventCounts(employeeBStatus['id'] as String, 'suspended'), [
              [1, 1],
            ]);
            final statusReceipt = await receiptSnapshot(actor, statusOperation);
            expect(statusReceipt, hasLength(1));
            expect(statusReceipt.single[2], '{$branchB}');
            final statusReplay = await call(
              'PATCH',
              '$employeesPath/${employeeBStatus['id']}/status',
              token: branchToken,
              body: statusBody,
              headers: {'if-match': '1', 'x-operation-id': statusOperation},
            );
            expect(statusReplay.status, 200);
            expect(statusReplay.body, statusResponse.body);
            expect(await employeeSnapshot(employeeBStatus['id'] as String), statusAfter);
            expect(await receiptSnapshot(actor, statusOperation), statusReceipt);
            final changedStatusReplay = await call(
              'PATCH',
              '$employeesPath/${employeeBStatus['id']}/status',
              token: branchToken,
              body: {'status': 'terminated', 'source_branch_id': branchB},
              headers: {'if-match': '1', 'x-operation-id': statusOperation},
            );
            expect(changedStatusReplay.status, 409);
            expect(await employeeSnapshot(employeeBStatus['id'] as String), statusAfter);
            expect(await receiptSnapshot(actor, statusOperation), statusReceipt);

            final staleStatusOperation = operationId();
            final staleStatus = await call(
              'PATCH',
              '$employeesPath/${employeeBStatus['id']}/status',
              token: branchToken,
              body: {'status': 'active', 'source_branch_id': branchB},
              headers: {
                'if-match': '1',
                'x-operation-id': staleStatusOperation,
              },
            );
            expect(staleStatus.status, 409);
            final wrongSourceOperation = operationId();
            final wrongSourceStatus = await call(
              'PATCH',
              '$employeesPath/${employeeBStatus['id']}/status',
              token: branchToken,
              body: {'status': 'active', 'source_branch_id': branchA},
              headers: {
                'if-match': '2',
                'x-operation-id': wrongSourceOperation,
              },
            );
            expect(wrongSourceStatus.status, 403);
            final missingSourceOperation = operationId();
            final missingSourceStatus = await call(
              'PATCH',
              '$employeesPath/${employeeBStatus['id']}/status',
              token: branchToken,
              body: {'status': 'active'},
              headers: {
                'if-match': '2',
                'x-operation-id': missingSourceOperation,
              },
            );
            expect(missingSourceStatus.status, 403);
            expect(await employeeSnapshot(employeeBStatus['id'] as String), statusAfter);
            for (final operation in [
              staleStatusOperation,
              wrongSourceOperation,
              missingSourceOperation,
            ]) {
              expect(await receiptSnapshot(actor, operation), isEmpty);
            }

            // Archive supports the same source-branch authorization and does
            // not add duplicate history or audit when its receipt is replayed.
            final archiveOperation = operationId();
            final archiveBody = {'source_branch_id': branchB};
            final archiveBefore =
                await employeeSnapshot(employeeBArchive['id'] as String);
            final wrongArchiveSourceOperation = operationId();
            final wrongArchiveSource = await call(
              'DELETE',
              '$employeesPath/${employeeBArchive['id']}',
              token: branchToken,
              body: {'source_branch_id': branchA},
              headers: {
                'if-match': '1',
                'x-operation-id': wrongArchiveSourceOperation,
              },
            );
            expect(wrongArchiveSource.status, 403);
            expect(wrongArchiveSource.body, {'error': 'forbidden'});
            final missingArchiveSourceOperation = operationId();
            final missingArchiveSource = await call(
              'DELETE',
              '$employeesPath/${employeeBArchive['id']}',
              token: branchToken,
              body: const {},
              headers: {
                'if-match': '1',
                'x-operation-id': missingArchiveSourceOperation,
              },
            );
            expect(missingArchiveSource.status, 403);
            expect(missingArchiveSource.body, {'error': 'forbidden'});
            expect(
              await employeeSnapshot(employeeBArchive['id'] as String),
              archiveBefore,
            );
            expect(await receiptSnapshot(actor, wrongArchiveSourceOperation), isEmpty);
            expect(await receiptSnapshot(actor, missingArchiveSourceOperation), isEmpty);
            final archiveResponse = await call(
              'DELETE',
              '$employeesPath/${employeeBArchive['id']}',
              token: branchToken,
              body: archiveBody,
              headers: {'if-match': '1', 'x-operation-id': archiveOperation},
            );
            expect(archiveResponse.status, 204);
            final archiveAfter =
                await employeeSnapshot(employeeBArchive['id'] as String);
            expect(archiveAfter[4], 2);
            expect(archiveAfter[5], isTrue);
            expect(await eventCounts(employeeBArchive['id'] as String, 'archived'), [
              [1, 1],
            ]);
            final archiveReceipt = await receiptSnapshot(actor, archiveOperation);
            expect(archiveReceipt, hasLength(1));
            expect(archiveReceipt.single[2], '{$branchB}');
            final archiveReplay = await call(
              'DELETE',
              '$employeesPath/${employeeBArchive['id']}',
              token: branchToken,
              body: archiveBody,
              headers: {'if-match': '1', 'x-operation-id': archiveOperation},
            );
            expect(archiveReplay.status, 204);
            expect(await employeeSnapshot(employeeBArchive['id'] as String), archiveAfter);
            expect(await receiptSnapshot(actor, archiveOperation), archiveReceipt);
            final staleArchiveOperation = operationId();
            final staleArchive = await call(
              'DELETE',
              '$employeesPath/${employeeBArchive['id']}',
              token: branchToken,
              body: archiveBody,
              headers: {
                'if-match': '1',
                'x-operation-id': staleArchiveOperation,
              },
            );
            expect(staleArchive.status, 409);
            expect(await receiptSnapshot(actor, staleArchiveOperation), isEmpty);
            expect(await employeeSnapshot(employeeBArchive['id'] as String), archiveAfter);

            // Individual write routes do not reveal cross-company or
            // out-of-branch employee existence, and write denials are inert.
            final wrongCompanyUpdateOperation = operationId();
            final wrongCompanyUpdate = await call(
              'PUT',
              '/v1/companies/$otherCompany/employees/${employeeBUpdate['id']}',
              token: branchToken,
              body: updateBody,
              headers: {
                'if-match': '2',
                'x-operation-id': wrongCompanyUpdateOperation,
              },
            );
            expect(wrongCompanyUpdate.status, 403);
            expect(wrongCompanyUpdate.body, {'error': 'forbidden'});
            final wrongCompanyStatusOperation = operationId();
            final wrongCompanyStatus = await call(
              'PATCH',
              '/v1/companies/$otherCompany/employees/${employeeBStatus['id']}/status',
              token: branchToken,
              body: {'status': 'active', 'source_branch_id': branchB},
              headers: {
                'if-match': '2',
                'x-operation-id': wrongCompanyStatusOperation,
              },
            );
            expect(wrongCompanyStatus.status, 403);
            expect(wrongCompanyStatus.body, {'error': 'forbidden'});
            final wrongCompanyArchiveOperation = operationId();
            final wrongCompanyArchive = await call(
              'DELETE',
              '/v1/companies/$otherCompany/employees/${employeeBArchive['id']}',
              token: branchToken,
              body: archiveBody,
              headers: {
                'if-match': '2',
                'x-operation-id': wrongCompanyArchiveOperation,
              },
            );
            expect(wrongCompanyArchive.status, 403);
            expect(wrongCompanyArchive.body, {'error': 'forbidden'});
            expect(
              await employeeSnapshot(employeeBUpdate['id'] as String),
              updateAfter,
            );
            expect(
              await employeeSnapshot(employeeBStatus['id'] as String),
              statusAfter,
            );
            expect(
              await employeeSnapshot(employeeBArchive['id'] as String),
              archiveAfter,
            );
            for (final operation in [
              wrongCompanyUpdateOperation,
              wrongCompanyStatusOperation,
              wrongCompanyArchiveOperation,
            ]) {
              expect(await receiptSnapshot(actor, operation), isEmpty);
              expect(
                await receiptSnapshot(actor, operation, receiptCompany: otherCompany),
                isEmpty,
              );
            }

            final outOfBranchUpdateOperation = operationId();
            final outOfBranchUpdate = await call(
              'PUT',
              '$employeesPath/${employeeA['id']}',
              token: branchToken,
              body: employeeAUpdateBody,
              headers: {
                'if-match': '1',
                'x-operation-id': outOfBranchUpdateOperation,
              },
            );
            expect(outOfBranchUpdate.status, 403);
            expect(outOfBranchUpdate.body, {'error': 'forbidden'});
            final outOfBranchStatusOperation = operationId();
            final outOfBranchStatus = await call(
              'PATCH',
              '$employeesPath/${employeeA['id']}/status',
              token: branchToken,
              body: {'status': 'suspended', 'source_branch_id': branchA},
              headers: {
                'if-match': '1',
                'x-operation-id': outOfBranchStatusOperation,
              },
            );
            expect(outOfBranchStatus.status, 403);
            final outOfBranchArchiveOperation = operationId();
            final outOfBranchArchive = await call(
              'DELETE',
              '$employeesPath/${employeeA['id']}',
              token: branchToken,
              body: {'source_branch_id': branchA},
              headers: {
                'if-match': '1',
                'x-operation-id': outOfBranchArchiveOperation,
              },
            );
            expect(outOfBranchArchive.status, 403);
            expect(await employeeSnapshot(employeeA['id'] as String), employeeABeforeStatus);
            for (final operation in [
              outOfBranchUpdateOperation,
              outOfBranchStatusOperation,
              outOfBranchArchiveOperation,
            ]) {
              expect(await receiptSnapshot(actor, operation), isEmpty);
            }

            final wrongCompanyHistory = await call(
              'GET',
              '/v1/companies/$otherCompany/employees/${employeeBUpdate['id']}/history',
              token: branchToken,
            );
            expect(wrongCompanyHistory.status, 200);
            expect(wrongCompanyHistory.body, {'history': []});
            expect(
              jsonEncode(wrongCompanyHistory.body),
              isNot(contains(employeeBUpdate['employee_no'])),
            );
            await owner.execute(
              Sql.named('''
                DELETE FROM hr.user_branch_role
                WHERE company_id=CAST(@company AS uuid)
                  AND branch_id=CAST(@branch AS uuid)
                  AND user_id=CAST(@actor AS uuid)
              '''),
              parameters: {
                'company': company,
                'branch': branchA,
                'actor': actor,
              },
            );
            final outOfBranchHistory = await call(
              'GET',
              '$employeesPath/${employeeA['id']}/history',
              token: branchToken,
            );
            final missingHistory = await call(
              'GET',
              '$employeesPath/a0000000-0000-4000-a000-000000000099/history',
              token: branchToken,
            );
            expect(outOfBranchHistory.status, 200);
            expect(outOfBranchHistory.body, {'history': []});
            expect(missingHistory.body, outOfBranchHistory.body);
            expect(jsonEncode(outOfBranchHistory.body), isNot(contains(employeeA['employee_no'])));

            // Company-level manage without sensitive access cannot create or
            // update private employee records and leaves no receipts behind.
            await owner.execute(
              Sql.named('''
                DELETE FROM hr.role_permission
                WHERE company_id=CAST(@company AS uuid)
                  AND role_code='test_reader' AND permission='employee.read_sensitive'
              '''),
              parameters: {'company': company},
            );
            companySensitiveRemoved = true;
            final companyDeniedCreateOperation = operationId();
            final companyCreateAuditBefore =
                await auditActionCount(id!, 'employee.created');
            final companyDeniedCreate = await call(
              'POST',
              employeesPath,
              token: managerToken,
              body: {
                'employee_no': 'F06DENYC$prefix',
                'hire_date': '2028-01-01',
                'branch_id': null,
                'personal': {'name_ar': 'مرفوض حساس', 'name_en': 'Denied sensitive'},
              },
              headers: {'x-operation-id': companyDeniedCreateOperation},
            );
            expect(companyDeniedCreate.status, 403);
            expect(companyDeniedCreate.body, {'error': 'forbidden'});
            expect(await employeeNoCount('F06DENYC$prefix'), 0);
            expect(
              await auditActionCount(id!, 'employee.created'),
              companyCreateAuditBefore,
            );
            final companyDeniedUpdateOperation = operationId();
            final companyDeniedUpdate = await call(
              'PUT',
              '$employeesPath/${employeeNull['id']}',
              token: managerToken,
              body: {
                'employee_no': employeeNull['employee_no'],
                'hire_date': employeeNull['hire_date'],
                'source_branch_id': null,
                'branch_id': null,
                'organization_unit_id': null,
                'personal': {'name_ar': 'مرفوض حساس', 'name_en': 'Denied sensitive'},
              },
              headers: {
                'if-match': '1',
                'x-operation-id': companyDeniedUpdateOperation,
              },
            );
            expect(companyDeniedUpdate.status, 403);
            expect(companyDeniedUpdate.body, {'error': 'forbidden'});
            expect(await employeeSnapshot(employeeNull['id'] as String), nullEmployeeBefore);
            expect(await receiptSnapshot(id!, companyDeniedCreateOperation), isEmpty);
            expect(await receiptSnapshot(id!, companyDeniedUpdateOperation), isEmpty);
            final noCompanyDeniedEmployee = await owner.execute(
              Sql.named('''
                SELECT count(*)::int FROM hr.employee
                WHERE company_id=CAST(@company AS uuid) AND employee_no=@employee_no
              '''),
              parameters: {'company': company, 'employee_no': 'F06DENYC$prefix'},
            );
            expect(noCompanyDeniedEmployee.single.first, 0);

            // Branch manage without sensitive access also denies fresh private
            // create/update and the prior successful update receipt replay.
            await owner.execute(
              Sql.named('''
                DELETE FROM hr.role_permission
                WHERE company_id=CAST(@company AS uuid)
                  AND role_code=@role AND permission='employee.read_sensitive'
              '''),
              parameters: {'company': company, 'role': managerRole},
            );
            branchSensitiveRemoved = true;
            final branchDeniedCreateOperation = operationId();
            final branchCreateAuditBefore =
                await auditActionCount(actor, 'employee.created');
            final branchDeniedCreate = await call(
              'POST',
              employeesPath,
              token: branchToken,
              body: {
                'employee_no': 'F06DENYB$prefix',
                'hire_date': '2028-01-01',
                'branch_id': branchB,
                'personal': {'name_ar': 'مرفوض فرع', 'name_en': 'Denied branch'},
              },
              headers: {'x-operation-id': branchDeniedCreateOperation},
            );
            expect(branchDeniedCreate.status, 403);
            expect(branchDeniedCreate.body, {'error': 'forbidden'});
            expect(await employeeNoCount('F06DENYB$prefix'), 0);
            expect(
              await auditActionCount(actor, 'employee.created'),
              branchCreateAuditBefore,
            );
            final branchDeniedUpdateOperation = operationId();
            final branchDeniedUpdate = await call(
              'PUT',
              '$employeesPath/${employeeBUpdate['id']}',
              token: branchToken,
              body: {
                ...updateBody,
                'personal': {
                  ...updateBody['personal'] as Map<String, dynamic>,
                  'phone': '+961 70 000097',
                },
              },
              headers: {
                'if-match': '2',
                'x-operation-id': branchDeniedUpdateOperation,
              },
            );
            expect(branchDeniedUpdate.status, 403);
            expect(branchDeniedUpdate.body, {'error': 'forbidden'});
            expect(await employeeSnapshot(employeeBUpdate['id'] as String), updateAfter);
            expect(await receiptSnapshot(actor, updateOperation), updateReceipt);
            expect(await receiptSnapshot(actor, branchDeniedCreateOperation), isEmpty);
            expect(await receiptSnapshot(actor, branchDeniedUpdateOperation), isEmpty);
            final noBranchDeniedEmployee = await owner.execute(
              Sql.named('''
                SELECT count(*)::int FROM hr.employee
                WHERE company_id=CAST(@company AS uuid) AND employee_no=@employee_no
              '''),
              parameters: {'company': company, 'employee_no': 'F06DENYB$prefix'},
            );
            expect(noBranchDeniedEmployee.single.first, 0);

            // Revoking the branch grant blocks successful status/archive
            // receipts too; it cannot expose or replay the prior response.
            await owner.execute(
              Sql.named('''
                DELETE FROM hr.user_branch_role
                WHERE company_id=CAST(@company AS uuid)
                  AND branch_id=CAST(@branch AS uuid)
                  AND user_id=CAST(@actor AS uuid)
              '''),
              parameters: {'company': company, 'branch': branchB, 'actor': actor},
            );
            final statusReplayAfterRevoke = await call(
              'PATCH',
              '$employeesPath/${employeeBStatus['id']}/status',
              token: branchToken,
              body: statusBody,
              headers: {'if-match': '1', 'x-operation-id': statusOperation},
            );
            expect(statusReplayAfterRevoke.status, 403);
            final archiveReplayAfterRevoke = await call(
              'DELETE',
              '$employeesPath/${employeeBArchive['id']}',
              token: branchToken,
              body: archiveBody,
              headers: {'if-match': '1', 'x-operation-id': archiveOperation},
            );
            expect(archiveReplayAfterRevoke.status, 403);
            expect(await employeeSnapshot(employeeBStatus['id'] as String), statusAfter);
            expect(await employeeSnapshot(employeeBArchive['id'] as String), archiveAfter);
            expect(await receiptSnapshot(actor, statusOperation), statusReceipt);
            expect(await receiptSnapshot(actor, archiveOperation), archiveReceipt);
          } finally {
            if (companySensitiveRemoved) {
              await owner.execute(
                Sql.named('''
                  INSERT INTO hr.role_permission(company_id,role_code,permission)
                  VALUES(CAST(@company AS uuid),'test_reader','employee.read_sensitive')
                  ON CONFLICT DO NOTHING
                '''),
                parameters: {'company': company},
              );
            }
            if (branchSensitiveRemoved) {
              await owner.execute(
                Sql.named('''
                  INSERT INTO hr.role_permission(company_id,role_code,permission)
                  VALUES(CAST(@company AS uuid),@role,'employee.read_sensitive')
                  ON CONFLICT DO NOTHING
                '''),
                parameters: {'company': company, 'role': managerRole},
              );
            }
            if (branchActorId case final String actor) {
              await owner.runTx((tx) async {
                for (final table in [
                  'operation_receipt',
                  'audit_event',
                  'session',
                  'user_branch_role_version',
                  'user_branch_role',
                  'membership',
                ]) {
                  await tx.execute(
                    Sql.named(
                      'DELETE FROM hr.$table WHERE user_id=CAST(@actor AS uuid)',
                    ),
                    parameters: {'actor': actor},
                  );
                }
                await tx.execute(
                  Sql.named('DELETE FROM hr.app_user WHERE id=CAST(@actor AS uuid)'),
                  parameters: {'actor': actor},
                );
                await tx.execute(
                  Sql.named('''
                    DELETE FROM hr.role_permission
                    WHERE company_id=CAST(@company AS uuid)
                      AND role_code IN (@reader,@manager)
                  '''),
                  parameters: {
                    'company': company,
                    'reader': readerRole,
                    'manager': managerRole,
                  },
                );
                await tx.execute(
                  Sql.named('''
                    DELETE FROM hr.company_role
                    WHERE company_id=CAST(@company AS uuid)
                      AND role_code IN (@reader,@manager)
                  '''),
                  parameters: {
                    'company': company,
                    'reader': readerRole,
                    'manager': managerRole,
                  },
                );
              });
            }
          }
        },
      );
    },
  );
}
