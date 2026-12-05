import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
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
    'F47 fleet company and branch read isolation source cases',
    skip: enabled ? false : 'Synthetic database/API cases; NOT RUN by policy.',
    () {
      late Pool<void> owner;
      late Pool<void> runtime;
      late HttpServer server;
      late HttpClient client;
      late String companyA;
      late String companyB;
      late String branchA;
      late String branchB;
      late String foreignBranch;
      late String actorA;
      late String actorB;
      late String actorAName;
      late String actorBName;
      late String branchManager;
      late String branchManagerName;
      late String companyManager;
      late String companyManagerName;
      late String vehicleA;
      late String vehicleB;
      late String foreignVehicle;
      late String employeeA;
      late String employeeB;
      late String assignmentA;
      late String assignmentB;
      late String serviceA;
      late String serviceB;
      late String expenseA;
      late String expenseB;
      late String role;
      late String managerRole;
      late String suffix;

      const secret = 'synthetic F47 read-scope credential';
      final passwords = Passwords();
      final cipher = FieldCipher(List<int>.filled(32, 23));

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

      setUpAll(() async {
        suffix = randomBytes(8)
            .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
            .join();
        actorAName = 'f47_reader_a_$suffix';
        actorBName = 'f47_reader_b_$suffix';
        branchManagerName = 'f47_manage_branch_$suffix';
        companyManagerName = 'f47_manage_company_$suffix';
        role = 'f47_reader_${suffix.substring(0, 10)}';
        managerRole = 'f47_manager_${suffix.substring(0, 9)}';
        owner = open('hr_dev_owner', env['HRPRO_DB_OWNER_PASSWORD']!);
        runtime = open('hr_dev_api', env['HRPRO_DB_PASSWORD']!);

        final fixture = await owner.runTx((tx) async {
          final companies = await tx.execute(
            "SELECT code,id::text FROM hr.company WHERE code IN ('SYNTH_A','SYNTH_B')",
          );
          final companyIds = {
            for (final row in companies) row[0] as String: row[1] as String,
          };
          final companyAId = companyIds['SYNTH_A'];
          final companyBId = companyIds['SYNTH_B'];
          if (companyAId == null || companyBId == null) {
            throw StateError('Synthetic companies are required for this fixture');
          }

          final branchAId = await _insertBranch(
            tx,
            companyAId,
            'A${suffix.substring(0, 10).toUpperCase()}',
          );
          final branchBId = await _insertBranch(
            tx,
            companyAId,
            'B${suffix.substring(0, 10).toUpperCase()}',
          );
          final foreignBranchId = await _insertBranch(
            tx,
            companyBId,
            'F${suffix.substring(0, 10).toUpperCase()}',
          );

          final hash = await passwords.hash(secret);
          final actorAId = await _insertActor(tx, actorAName, hash);
          final actorBId = await _insertActor(tx, actorBName, hash);
          final branchManagerId = await _insertActor(tx, branchManagerName, hash);
          final companyManagerId = await _insertActor(tx, companyManagerName, hash);
          await tx.execute(
            Sql.named('''
              INSERT INTO hr.company_role(company_id,role_code,title)
              VALUES(CAST(@company AS uuid),@role,'Synthetic F47 branch reader')
            '''),
            parameters: {'company': companyAId, 'role': role},
          );
          await tx.execute(
            Sql.named('''
              INSERT INTO hr.role_permission(company_id,role_code,permission)
              VALUES(CAST(@company AS uuid),@role,'fleet.read')
            '''),
            parameters: {'company': companyAId, 'role': role},
          );
          await tx.execute(
            Sql.named('''
              INSERT INTO hr.company_role(company_id,role_code,title)
              VALUES(CAST(@company AS uuid),@role,'Synthetic F47 fleet manager')
            '''),
            parameters: {'company': companyAId, 'role': managerRole},
          );
          await tx.execute(
            Sql.named('''
              INSERT INTO hr.role_permission(company_id,role_code,permission)
              VALUES(CAST(@company AS uuid),@role,'fleet.manage')
            '''),
            parameters: {'company': companyAId, 'role': managerRole},
          );
          for (final actorId in [actorAId, actorBId, branchManagerId, companyManagerId]) {
            await tx.execute(
              Sql.named('''
                INSERT INTO hr.membership(company_id,user_id)
                VALUES(CAST(@company AS uuid),CAST(@actor AS uuid))
              '''),
              parameters: {'company': companyAId, 'actor': actorId},
            );
          }
          await tx.execute(
            Sql.named('''
              INSERT INTO hr.user_branch_role(
                company_id,branch_id,user_id,role_code,created_by
              ) VALUES(
                CAST(@company AS uuid),CAST(@branch AS uuid),
                CAST(@actor AS uuid),@role,CAST(@creator AS uuid)
              )
            '''),
            parameters: {
              'company': companyAId,
              'branch': branchAId,
              'actor': branchManagerId,
              'role': managerRole,
              'creator': actorAId,
            },
          );
          await tx.execute(
            Sql.named('''
              INSERT INTO hr.user_company_role(company_id,user_id,role_code)
              VALUES(CAST(@company AS uuid),CAST(@actor AS uuid),@role)
            '''),
            parameters: {
              'company': companyAId,
              'actor': companyManagerId,
              'role': managerRole,
            },
          );
          for (final assignment in [
            (actorAId, branchAId),
            (actorBId, branchBId),
          ]) {
            await tx.execute(
              Sql.named('''
                INSERT INTO hr.user_branch_role(
                  company_id,branch_id,user_id,role_code,created_by
                ) VALUES(
                  CAST(@company AS uuid),CAST(@branch AS uuid),
                  CAST(@actor AS uuid),@role,CAST(@creator AS uuid)
                )
              '''),
              parameters: {
                'company': companyAId,
                'branch': assignment.$2,
                'actor': assignment.$1,
                'role': role,
                'creator': actorAId,
              },
            );
          }

          final vehicleAId = await _insertVehicle(
            tx,
            companyAId,
            branchAId,
            actorAId,
            suffix,
            'branch-a',
          );
          final vehicleBId = await _insertVehicle(
            tx,
            companyAId,
            branchBId,
            actorBId,
            suffix,
            'branch-b',
          );
          final foreignVehicleId = await _insertVehicle(
            tx,
            companyBId,
            foreignBranchId,
            actorAId,
            suffix,
            'foreign-company',
          );
          final employeeAId = (await tx.execute(Sql.named('''
            INSERT INTO hr.employee(
              company_id,id,employee_no,hire_date,status,branch_id
            ) VALUES(
              CAST(@company AS uuid),gen_random_uuid(),@employee_no,
              '2040-01-01','active',CAST(@branch AS uuid)
            ) RETURNING id::text
          '''), parameters: {
            'company': companyAId,
            'branch': branchAId,
            'employee_no': 'F47A${suffix.toUpperCase()}',
          })).single.first as String;
          final employeeBId = (await tx.execute(Sql.named('''
            INSERT INTO hr.employee(
              company_id,id,employee_no,hire_date,status,branch_id
            ) VALUES(
              CAST(@company AS uuid),gen_random_uuid(),@employee_no,
              '2040-01-01','active',CAST(@branch AS uuid)
            ) RETURNING id::text
          '''), parameters: {
            'company': companyAId,
            'branch': branchBId,
            'employee_no': 'F47B${suffix.toUpperCase()}',
          })).single.first as String;

          Future<(String, String, String)> seedChildren({
            required String branch,
            required String vehicle,
            required String employee,
            required String actor,
            required String label,
            required String serviceCost,
            required String expenseAmount,
          }) async {
            await tx.execute(
              Sql.named("SELECT set_config('hr.actor_id',@actor,true)"),
              parameters: {'actor': actor},
            );
            final assignmentId = (await tx.execute(Sql.named('''
              INSERT INTO hr.fleet_assignment(
                id,company_id,branch_id,vehicle_id,employee_id,assigned_on,
                expected_return_on,odometer_start_km,created_by,last_changed_by
              ) VALUES(
                gen_random_uuid(),CAST(@company AS uuid),CAST(@branch AS uuid),
                CAST(@vehicle AS uuid),CAST(@employee AS uuid),'2040-02-01',
                '2040-02-10',42,CAST(@actor AS uuid),CAST(@actor AS uuid)
              ) RETURNING id::text
            '''), parameters: {
              'company': companyAId,
              'branch': branch,
              'vehicle': vehicle,
              'employee': employee,
              'actor': actor,
            })).single.first as String;
            await tx.execute(Sql.named('''
              INSERT INTO hr.fleet_event(
                company_id,branch_id,resource_type,resource_id,action,version,
                details,user_id
              ) VALUES(
                CAST(@company AS uuid),CAST(@branch AS uuid),'assignment',
                CAST(@resource AS uuid),'assigned',1,
                jsonb_build_object('assigned_on','2040-02-01',
                  'expected_return_on','2040-02-10'),CAST(@actor AS uuid)
              )
            '''), parameters: {
              'company': companyAId,
              'branch': branch,
              'resource': assignmentId,
              'actor': actor,
            });

            final serviceId = (await tx.execute(Sql.named('''
              INSERT INTO hr.fleet_service_record(
                id,company_id,branch_id,vehicle_id,service_type,status,
                scheduled_on,completed_on,odometer_km,vendor,reference,cost,
                currency,note,created_by
              ) VALUES(
                gen_random_uuid(),CAST(@company AS uuid),CAST(@branch AS uuid),
                CAST(@vehicle AS uuid),'inspection','completed','2040-03-01',
                '2040-03-02',43,@vendor,@reference,CAST(@cost AS numeric),'USD',
                @note,CAST(@actor AS uuid)
              ) RETURNING id::text
            '''), parameters: {
              'company': companyAId,
              'branch': branch,
              'vehicle': vehicle,
              'vendor': 'private-service-$label-$suffix',
              'reference': 'private-service-reference-$label-$suffix',
              'cost': serviceCost,
              'note': 'private-service-note-$label-$suffix',
              'actor': actor,
            })).single.first as String;
            await tx.execute(Sql.named('''
              INSERT INTO hr.fleet_event(
                company_id,branch_id,resource_type,resource_id,action,version,
                details,user_id
              ) VALUES(
                CAST(@company AS uuid),CAST(@branch AS uuid),'service_record',
                CAST(@resource AS uuid),'created',1,'{}',CAST(@actor AS uuid)
              )
            '''), parameters: {
              'company': companyAId,
              'branch': branch,
              'resource': serviceId,
              'actor': actor,
            });

            final expenseId = (await tx.execute(Sql.named('''
              INSERT INTO hr.fleet_expense_record(
                id,company_id,branch_id,vehicle_id,expense_type,occurred_on,
                vendor,reference,amount,currency,note,created_by
              ) VALUES(
                gen_random_uuid(),CAST(@company AS uuid),CAST(@branch AS uuid),
                CAST(@vehicle AS uuid),'fuel','2040-03-03',@vendor,@reference,
                CAST(@amount AS numeric),'USD',@note,CAST(@actor AS uuid)
              ) RETURNING id::text
            '''), parameters: {
              'company': companyAId,
              'branch': branch,
              'vehicle': vehicle,
              'vendor': 'private-expense-$label-$suffix',
              'reference': 'private-expense-reference-$label-$suffix',
              'amount': expenseAmount,
              'note': 'private-expense-note-$label-$suffix',
              'actor': actor,
            })).single.first as String;
            await tx.execute(Sql.named('''
              INSERT INTO hr.fleet_event(
                company_id,branch_id,resource_type,resource_id,action,version,
                details,user_id
              ) VALUES(
                CAST(@company AS uuid),CAST(@branch AS uuid),'expense_record',
                CAST(@resource AS uuid),'created',1,'{}',CAST(@actor AS uuid)
              )
            '''), parameters: {
              'company': companyAId,
              'branch': branch,
              'resource': expenseId,
              'actor': actor,
            });
            return (assignmentId, serviceId, expenseId);
          }

          final childrenA = await seedChildren(
            branch: branchAId,
            vehicle: vehicleAId,
            employee: employeeAId,
            actor: actorAId,
            label: 'branch-a',
            serviceCost: '120.25',
            expenseAmount: '33.50',
          );
          final childrenB = await seedChildren(
            branch: branchBId,
            vehicle: vehicleBId,
            employee: employeeBId,
            actor: actorBId,
            label: 'branch-b',
            serviceCost: '220.75',
            expenseAmount: '44.25',
          );
          return (
            companyAId,
            companyBId,
            branchAId,
            branchBId,
            foreignBranchId,
            actorAId,
            actorBId,
            branchManagerId,
            companyManagerId,
            vehicleAId,
            vehicleBId,
            foreignVehicleId,
            employeeAId,
            employeeBId,
            childrenA.$1,
            childrenA.$2,
            childrenA.$3,
            childrenB.$1,
            childrenB.$2,
            childrenB.$3,
          );
        });
        (
          companyA,
          companyB,
          branchA,
          branchB,
          foreignBranch,
          actorA,
          actorB,
          branchManager,
          companyManager,
          vehicleA,
          vehicleB,
          foreignVehicle,
          employeeA,
          employeeB,
          assignmentA,
          serviceA,
          expenseA,
          assignmentB,
          serviceB,
          expenseB,
        ) = fixture;

        client = HttpClient();
        server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        final api = Api(
          Store(runtime),
          passwords,
          await passwords.hash('synthetic unknown-account fallback'),
          cipher,
        );
        server.listen(api.handle);
      });

      tearDownAll(() async {
        client.close(force: true);
        await server.close(force: true);
        await owner.runTx((tx) async {
          await tx.execute('SAVEPOINT f47_read_scope_cleanup');
          await tx.execute('ALTER TABLE hr.fleet_event DISABLE TRIGGER fleet_event_append_only');
          await tx.execute('ALTER TABLE hr.fleet_vehicle DISABLE TRIGGER fleet_vehicle_update_guard');
          await tx.execute('ALTER TABLE hr.fleet_assignment DISABLE TRIGGER fleet_assignment_return_guard');
          await tx.execute('ALTER TABLE hr.fleet_service_record DISABLE TRIGGER fleet_service_record_append_only');
          await tx.execute('ALTER TABLE hr.fleet_expense_record DISABLE TRIGGER fleet_expense_record_append_only');
          try {
            await tx.execute(Sql.named('''
              DELETE FROM hr.fleet_event
              WHERE resource_id=ANY(CAST(@resources AS uuid[]))
            '''), parameters: {
              'resources': [
                vehicleA, vehicleB, foreignVehicle,
                assignmentA, assignmentB, serviceA, serviceB, expenseA, expenseB,
              ],
            });
            await tx.execute(Sql.named('''
              DELETE FROM hr.fleet_service_record
              WHERE id=ANY(CAST(@ids AS uuid[]))
            '''), parameters: {'ids': [serviceA, serviceB]});
            await tx.execute(Sql.named('''
              DELETE FROM hr.fleet_expense_record
              WHERE id=ANY(CAST(@ids AS uuid[]))
            '''), parameters: {'ids': [expenseA, expenseB]});
            await tx.execute(Sql.named('''
              DELETE FROM hr.fleet_assignment
              WHERE id=ANY(CAST(@ids AS uuid[]))
            '''), parameters: {'ids': [assignmentA, assignmentB]});
            await tx.execute(Sql.named('''
              DELETE FROM hr.fleet_vehicle
              WHERE id=ANY(CAST(@vehicles AS uuid[]))
            '''), parameters: {
              'vehicles': [vehicleA, vehicleB, foreignVehicle],
            });
            await tx.execute(Sql.named('''
              DELETE FROM hr.employee
              WHERE id=ANY(CAST(@ids AS uuid[]))
            '''), parameters: {'ids': [employeeA, employeeB]});
            await tx.execute(Sql.named('''
              DELETE FROM hr.user_branch_role
              WHERE user_id=ANY(CAST(@actors AS uuid[]))
                AND company_id=CAST(@company AS uuid)
                AND branch_id=ANY(CAST(@branches AS uuid[]))
            '''), parameters: {
              'actors': [actorA, actorB, branchManager],
              'company': companyA,
              'branches': [branchA, branchB],
            });
            await tx.execute(Sql.named('''
              DELETE FROM hr.user_company_role
              WHERE company_id=CAST(@company AS uuid)
                AND user_id=CAST(@actor AS uuid) AND role_code=@role
            '''), parameters: {
              'company': companyA,
              'actor': companyManager,
              'role': managerRole,
            });
            await tx.execute(Sql.named('''
              DELETE FROM hr.session WHERE user_id=ANY(CAST(@actors AS uuid[]))
            '''), parameters: {
              'actors': [actorA, actorB, branchManager, companyManager],
            });
            await tx.execute(Sql.named('''
              DELETE FROM hr.membership
              WHERE company_id=CAST(@company AS uuid)
                AND user_id=ANY(CAST(@actors AS uuid[]))
            '''), parameters: {
              'company': companyA,
              'actors': [actorA, actorB, branchManager, companyManager],
            });
            await tx.execute(Sql.named('''
              DELETE FROM hr.role_permission
              WHERE company_id=CAST(@company AS uuid) AND role_code=@role
            '''), parameters: {'company': companyA, 'role': role});
            await tx.execute(Sql.named('''
              DELETE FROM hr.role_permission
              WHERE company_id=CAST(@company AS uuid) AND role_code=@role
            '''), parameters: {'company': companyA, 'role': managerRole});
            await tx.execute(Sql.named('''
              DELETE FROM hr.company_role
              WHERE company_id=CAST(@company AS uuid) AND role_code=@role
            '''), parameters: {'company': companyA, 'role': role});
            await tx.execute(Sql.named('''
              DELETE FROM hr.company_role
              WHERE company_id=CAST(@company AS uuid) AND role_code=@role
            '''), parameters: {'company': companyA, 'role': managerRole});
            await tx.execute(Sql.named('''
              DELETE FROM hr.audit_event
              WHERE user_id=ANY(CAST(@actors AS uuid[]))
                AND action='auth.login'
            '''), parameters: {
              'actors': [actorA, actorB, branchManager, companyManager],
            });
            await tx.execute(Sql.named('''
              DELETE FROM hr.app_user WHERE id=ANY(CAST(@actors AS uuid[]))
            '''), parameters: {
              'actors': [actorA, actorB, branchManager, companyManager],
            });
            await tx.execute(Sql.named('''
              DELETE FROM hr.branch
              WHERE (company_id=CAST(@company_a AS uuid)
                     AND id=ANY(CAST(@branches_a AS uuid[])))
                 OR (company_id=CAST(@company_b AS uuid)
                     AND id=CAST(@branch_b AS uuid))
            '''), parameters: {
              'company_a': companyA,
              'branches_a': [branchA, branchB],
              'company_b': companyB,
              'branch_b': foreignBranch,
            });
            await tx.execute('ALTER TABLE hr.fleet_event ENABLE TRIGGER fleet_event_append_only');
            await tx.execute('ALTER TABLE hr.fleet_vehicle ENABLE TRIGGER fleet_vehicle_update_guard');
            await tx.execute('ALTER TABLE hr.fleet_assignment ENABLE TRIGGER fleet_assignment_return_guard');
            await tx.execute('ALTER TABLE hr.fleet_service_record ENABLE TRIGGER fleet_service_record_append_only');
            await tx.execute('ALTER TABLE hr.fleet_expense_record ENABLE TRIGGER fleet_expense_record_append_only');
            await tx.execute('RELEASE SAVEPOINT f47_read_scope_cleanup');
          } catch (_) {
            await tx.execute('ROLLBACK TO SAVEPOINT f47_read_scope_cleanup');
            await tx.execute('RELEASE SAVEPOINT f47_read_scope_cleanup');
            rethrow;
          }
        });
        await runtime.close();
        await owner.close();
      });

      Future<({int status, dynamic body})> call(
        String method,
        String path, {
        Object? body,
        String? token,
      }) async {
        final request = await client.openUrl(
          method,
          Uri.parse('http://127.0.0.1:${server.port}$path'),
        );
        if (token != null) request.headers.set('authorization', 'Bearer $token');
        if (body != null) {
          request.headers.contentType = ContentType.json;
          request.write(jsonEncode(body));
        }
        final response = await request.close();
        final content = await response.transform(utf8.decoder).join();
        return (
          status: response.statusCode,
          body: content.isEmpty ? null : jsonDecode(content),
        );
      }

      Future<String> login(String username) async {
        final response = await call(
          'POST',
          '/v1/session',
          body: {'username': username, 'password': secret},
        );
        expect(response.status, 201, reason: '${response.body}');
        return response.body['token'] as String;
      }

      test(
        'fleet capability is company or exact-branch scoped without resource disclosure',
        () async {
          final branchToken = await login(branchManagerName);
          final companyToken = await login(companyManagerName);
          final companyPath = '/v1/companies/$companyA/fleet/capabilities';

          Future<void> expectCapability(
            String path,
            String token,
            bool expected,
          ) async {
            final result = await call('GET', path, token: token);
            expect(result.status, 200, reason: '$path ${result.body}');
            expect(result.body, {
              'capabilities': {'can_manage': expected},
            });
            expect(result.body.toString(), isNot(contains(vehicleA)));
            expect(result.body.toString(), isNot(contains(vehicleB)));
            expect(result.body.toString(), isNot(contains(foreignVehicle)));
            expect(result.body.toString(), isNot(contains('private-')));
          }

          // No branch query means company scope, so a branch-only manager is
          // not promoted to a company capability.
          await expectCapability(companyPath, branchToken, false);
          await expectCapability(companyPath, companyToken, true);

          // A company manager can address an owned branch; the branch actor
          // remains limited to the exact branch assigned to that actor.
          await expectCapability('$companyPath?branch_id=$branchA', branchToken, true);
          await expectCapability('$companyPath?branch_id=$branchA', companyToken, true);
          await expectCapability('$companyPath?branch_id=$branchB', branchToken, false);
          await expectCapability('$companyPath?branch_id=$foreignBranch', companyToken, false);
          await expectCapability(
            '/v1/companies/$companyB/fleet/capabilities',
            companyToken,
            false,
          );
          await expectCapability(
            '/v1/companies/$companyB/fleet/capabilities?branch_id=$foreignBranch',
            companyToken,
            false,
          );

          final repeatedBranch = await call(
            'GET',
            '$companyPath?branch_id=$branchA&branch_id=$branchB',
            token: companyToken,
          );
          expect(repeatedBranch.status, 400);
          expect(repeatedBranch.body, {'error': 'invalid_fleet_request'});
          expect(repeatedBranch.body.toString(), isNot(contains(branchA)));
          expect(repeatedBranch.body.toString(), isNot(contains(branchB)));
        },
      );

      test(
        'branch and company reads do not expose other-scope fleet rows',
        () async {
          final tokenA = await login(actorAName);
          final tokenB = await login(actorBName);
          final listPath = '/v1/companies/$companyA/fleet/vehicles';

          final unfilteredA = await call('GET', listPath, token: tokenA);
          expect(unfilteredA.status, 200, reason: '${unfilteredA.body}');
          final rowsA = (unfilteredA.body['vehicles'] as List)
              .cast<Map<String, dynamic>>();
          expect(rowsA.map((row) => row['id']), contains(vehicleA));
          expect(rowsA.map((row) => row['id']), isNot(contains(vehicleB)));
          expect(unfilteredA.body.toString(), isNot(contains('private-branch-b-$suffix')));

          final unfilteredB = await call('GET', listPath, token: tokenB);
          expect(unfilteredB.status, 200, reason: '${unfilteredB.body}');
          final rowsB = (unfilteredB.body['vehicles'] as List)
              .cast<Map<String, dynamic>>();
          expect(rowsB.map((row) => row['id']), contains(vehicleB));
          expect(rowsB.map((row) => row['id']), isNot(contains(vehicleA)));
          expect(unfilteredB.body.toString(), isNot(contains('private-branch-a-$suffix')));

          final deniedBranchList = await call(
            'GET',
            '$listPath?branch_id=$branchB',
            token: tokenA,
          );
          expect(deniedBranchList.status, 403);
          expect(deniedBranchList.body, {'error': 'forbidden'});
          expect(deniedBranchList.body.toString(), isNot(contains(vehicleB)));
          expect(deniedBranchList.body.toString(), isNot(contains('private-branch-b-$suffix')));

          final foreignCompanyList = await call(
            'GET',
            '/v1/companies/$companyB/fleet/vehicles',
            token: tokenA,
          );
          expect(foreignCompanyList.status, 403);
          expect(foreignCompanyList.body, {'error': 'forbidden'});
          expect(foreignCompanyList.body.toString(), isNot(contains(foreignVehicle)));
          expect(foreignCompanyList.body.toString(), isNot(contains('private-foreign-company-$suffix')));

          final foreignBranchList = await call(
            'GET',
            '/v1/companies/$companyB/fleet/vehicles?branch_id=$foreignBranch',
            token: tokenA,
          );
          expect(foreignBranchList.status, 403);
          expect(foreignBranchList.body, {'error': 'forbidden'});
          expect(foreignBranchList.body.toString(), isNot(contains(foreignVehicle)));
        },
      );

      test(
        'detail and history return generic non-enumerating denial across scopes',
        () async {
          final tokenA = await login(actorAName);
          final listPath = '/v1/companies/$companyA/fleet/vehicles';
          final ownDetail = await call(
            'GET',
            '$listPath/$vehicleA',
            token: tokenA,
          );
          expect(ownDetail.status, 200, reason: '${ownDetail.body}');
          expect(ownDetail.body['vehicle']['id'], vehicleA);
          expect(ownDetail.body['vehicle']['branch_id'], branchA);
          expect(ownDetail.body.toString(), isNot(contains('private-branch-b-$suffix')));

          final ownHistory = await call(
            'GET',
            '$listPath/$vehicleA/history',
            token: tokenA,
          );
          expect(ownHistory.status, 200, reason: '${ownHistory.body}');
          expect(
            (ownHistory.body['history'] as List).single['resource_id'],
            vehicleA,
          );
          expect(ownHistory.body.toString(), isNot(contains(vehicleB)));
          expect(ownHistory.body.toString(), isNot(contains('private-branch-b-$suffix')));

          for (final path in [
            '$listPath/$vehicleB',
            '$listPath/$vehicleB/history',
          ]) {
            final denied = await call('GET', path, token: tokenA);
            expect(denied.status, 404, reason: '$path ${denied.body}');
            expect(denied.body, {'error': 'not_found'});
            expect(denied.body.toString(), isNot(contains(vehicleB)));
            expect(denied.body.toString(), isNot(contains('private-branch-b-$suffix')));
            expect(denied.body, isNot(contains('vehicle')));
            expect(denied.body, isNot(contains('history')));
          }

          for (final path in [
            '/v1/companies/$companyB/fleet/vehicles/$foreignVehicle',
            '/v1/companies/$companyB/fleet/vehicles/$foreignVehicle/history',
          ]) {
            final denied = await call('GET', path, token: tokenA);
            expect(denied.status, 404, reason: '$path ${denied.body}');
            expect(denied.body, {'error': 'not_found'});
            expect(denied.body.toString(), isNot(contains(foreignVehicle)));
            expect(denied.body.toString(), isNot(contains('private-foreign-company-$suffix')));
          }
        },
      );

      test(
        'assignment, service, expense, and report reads remain exact-scope',
        () async {
          final tokenA = await login(actorAName);
          final tokenB = await login(actorBName);
          final vehicleRoot = '/v1/companies/$companyA/fleet/vehicles';

          Future<void> assertChildScope({
            required String childPath,
            required String collectionKey,
            required String recordA,
            required String recordB,
            String? privateA,
            String? privateB,
          }) async {
            final ownA = await call(
              'GET', '$vehicleRoot/$vehicleA/$childPath', token: tokenA,
            );
            expect(ownA.status, 200, reason: '${ownA.body}');
            final rowsA = (ownA.body[collectionKey] as List)
                .cast<Map<String, dynamic>>();
            expect(rowsA.map((row) => row['id']), contains(recordA));
            expect(rowsA.map((row) => row['id']), isNot(contains(recordB)));
            if (privateA != null) {
              expect(ownA.body.toString(), contains(privateA));
            }
            if (privateB != null) {
              expect(ownA.body.toString(), isNot(contains(privateB)));
            }

            final ownB = await call(
              'GET', '$vehicleRoot/$vehicleB/$childPath', token: tokenB,
            );
            expect(ownB.status, 200, reason: '${ownB.body}');
            final rowsB = (ownB.body[collectionKey] as List)
                .cast<Map<String, dynamic>>();
            expect(rowsB.map((row) => row['id']), contains(recordB));
            expect(rowsB.map((row) => row['id']), isNot(contains(recordA)));
            if (privateB != null) {
              expect(ownB.body.toString(), contains(privateB));
            }
            if (privateA != null) {
              expect(ownB.body.toString(), isNot(contains(privateA)));
            }

            for (final denied in [
              await call(
                'GET', '$vehicleRoot/$vehicleB/$childPath', token: tokenA,
              ),
              await call(
                'GET', '$vehicleRoot/$vehicleA/$childPath', token: tokenB,
              ),
              await call(
                'GET', '/v1/companies/$companyB/fleet/vehicles/$foreignVehicle/$childPath',
                token: tokenA,
              ),
            ]) {
              expect(denied.status, anyOf(403, 404));
              expect(denied.body, anyOf({'error': 'forbidden'}, {'error': 'not_found'}));
              expect(denied.body.toString(), isNot(contains(recordA)));
              expect(denied.body.toString(), isNot(contains(recordB)));
              if (privateA != null) {
                expect(denied.body.toString(), isNot(contains(privateA)));
              }
              if (privateB != null) {
                expect(denied.body.toString(), isNot(contains(privateB)));
              }
            }
          }

          await assertChildScope(
            childPath: 'assignments',
            collectionKey: 'assignments',
            recordA: assignmentA,
            recordB: assignmentB,
            privateA: null,
            privateB: null,
          );
          final ownAssignmentA = await call(
            'GET', '$vehicleRoot/$vehicleA/assignments', token: tokenA,
          );
          final assignmentRow = (ownAssignmentA.body['assignments'] as List)
              .cast<Map<String, dynamic>>()
              .singleWhere((row) => row['id'] == assignmentA);
          expect(assignmentRow['employee_label'], isNull);
          expect(ownAssignmentA.body.toString(), isNot(contains('employee_no')));

          await assertChildScope(
            childPath: 'service-records',
            collectionKey: 'service_records',
            recordA: serviceA,
            recordB: serviceB,
            privateA: 'private-service-branch-a-$suffix',
            privateB: 'private-service-branch-b-$suffix',
          );
          await assertChildScope(
            childPath: 'expense-records',
            collectionKey: 'expense_records',
            recordA: expenseA,
            recordB: expenseB,
            privateA: 'private-expense-branch-a-$suffix',
            privateB: 'private-expense-branch-b-$suffix',
          );

          final reportRoot = '/v1/companies/$companyA/fleet/reports/summary';
          final reportA = await call(
            'GET', '$reportRoot?branch_id=$branchA', token: tokenA,
          );
          expect(reportA.status, 200, reason: '${reportA.body}');
          final reportVehiclesA = (reportA.body['vehicles'] as List)
              .cast<Map<String, dynamic>>();
          expect(reportVehiclesA.map((row) => row['vehicle_id']), contains(vehicleA));
          expect(reportVehiclesA.map((row) => row['vehicle_id']), isNot(contains(vehicleB)));
          final totalsA = (reportA.body['currencies'] as List)
              .cast<Map<String, dynamic>>();
          expect(totalsA, hasLength(1));
          expect(totalsA.single, {
            'currency': 'USD',
            'service_cost': '120.25',
            'expense_cost': '33.50',
            'vehicle_count': 1,
          });

          final reportB = await call(
            'GET', '$reportRoot?branch_id=$branchB', token: tokenB,
          );
          expect(reportB.status, 200, reason: '${reportB.body}');
          final reportVehiclesB = (reportB.body['vehicles'] as List)
              .cast<Map<String, dynamic>>();
          expect(reportVehiclesB.map((row) => row['vehicle_id']), contains(vehicleB));
          expect(reportVehiclesB.map((row) => row['vehicle_id']), isNot(contains(vehicleA)));
          final totalsB = (reportB.body['currencies'] as List)
              .cast<Map<String, dynamic>>();
          expect(totalsB, hasLength(1));
          expect(totalsB.single, {
            'currency': 'USD',
            'service_cost': '220.75',
            'expense_cost': '44.25',
            'vehicle_count': 1,
          });

          for (final denied in [
            await call('GET', reportRoot, token: tokenA),
            await call('GET', '$reportRoot?branch_id=$branchB', token: tokenA),
            await call('GET', '$reportRoot?branch_id=$branchA', token: tokenB),
            await call(
              'GET', '/v1/companies/$companyB/fleet/reports/summary',
              token: tokenA,
            ),
            await call(
              'GET', '/v1/companies/$companyB/fleet/reports/summary?branch_id=$foreignBranch',
              token: tokenA,
            ),
          ]) {
            expect(denied.status, 403);
            expect(denied.body, {'error': 'forbidden'});
            expect(denied.body.toString(), isNot(contains(vehicleA)));
            expect(denied.body.toString(), isNot(contains(vehicleB)));
            expect(denied.body.toString(), isNot(contains(foreignVehicle)));
            expect(denied.body.toString(), isNot(contains('120.25')));
            expect(denied.body.toString(), isNot(contains('220.75')));
            expect(denied.body.toString(), isNot(contains('33.50')));
            expect(denied.body.toString(), isNot(contains('44.25')));
            expect(denied.body.toString(), isNot(contains('341.00')));
            expect(denied.body.toString(), isNot(contains('77.75')));
          }
        },
      );
    },
  );
}

Future<String> _insertBranch(Session tx, String company, String code) async {
  final result = await tx.execute(
    Sql.named('''
      INSERT INTO hr.branch(company_id,code,name_ar,name_en,name_fr)
      VALUES(CAST(@company AS uuid),@code,'فرع اصطناعي','Synthetic branch','Succursale synthétique')
      RETURNING id::text
    '''),
    parameters: {'company': company, 'code': code},
  );
  return result.single.first as String;
}

Future<String> _insertActor(Session tx, String username, String passwordHash) async {
  final result = await tx.execute(
    Sql.named('''
      INSERT INTO hr.app_user(username,password_hash)
      VALUES(@username,@password_hash) RETURNING id::text
    '''),
    parameters: {'username': username, 'password_hash': passwordHash},
  );
  return result.single.first as String;
}

Future<String> _insertVehicle(
  Session tx,
  String company,
  String branch,
  String actor,
  String suffix,
  String label,
) async {
  await tx.execute(
    Sql.named("SELECT set_config('hr.actor_id',@actor,true)"),
    parameters: {'actor': actor},
  );
  final result = await tx.execute(
    Sql.named('''
      INSERT INTO hr.fleet_vehicle(
        id,company_id,branch_id,vehicle_type,make,model,status,odometer_km,
        created_by,last_changed_by
      ) VALUES(
        gen_random_uuid(),CAST(@company AS uuid),CAST(@branch AS uuid),
        'car',@make,@model,'active',42,CAST(@actor AS uuid),CAST(@actor AS uuid)
      ) RETURNING id::text
    '''),
    parameters: {
      'company': company,
      'branch': branch,
      'make': 'private-$label-$suffix',
      'model': 'synthetic-model-$label',
      'actor': actor,
    },
  );
  final vehicle = result.single.first as String;
  await tx.execute(
    Sql.named('''
      INSERT INTO hr.fleet_event(
        company_id,branch_id,resource_type,resource_id,action,version,details,user_id
      ) VALUES(
        CAST(@company AS uuid),CAST(@branch AS uuid),'vehicle',CAST(@vehicle AS uuid),
        'created',1,jsonb_build_object('vehicle_type','car'),CAST(@actor AS uuid)
      )
    '''),
    parameters: {
      'company': company,
      'branch': branch,
      'vehicle': vehicle,
      'actor': actor,
    },
  );
  return vehicle;
}
