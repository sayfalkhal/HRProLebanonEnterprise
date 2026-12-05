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
    'F48 report catalog API source cases',
    skip: enabled ? false : 'Synthetic database/API source cases; NOT RUN by policy.',
    () {
      late Pool<void> owner;
      late Pool<void> runtime;
      late HttpServer server;
      late HttpClient client;
      late String companyA;
      late String companyB;
      late String branchA;
      late Map<String, String> usernames;
      late Map<String, String> actorIds;
      late String branchOnlyName;
      late String suffix;

      const password = 'synthetic F48 report catalog credential';
      final passwords = Passwords();
      final cipher = FieldCipher(List<int>.filled(32, 29));
      final permissionsByCase = <String, List<String>>{
        'read_sensitive_and_read': ['employee.read_sensitive', 'employee.read'],
        'read_sensitive_and_manage': ['employee.read_sensitive', 'employee.manage'],
        'read_sensitive_only': ['employee.read_sensitive'],
        'row_read_without_sensitive': ['employee.read', 'employee.manage'],
        'no_report_permission': const [],
      };

      Pool<void> open(String username, String password) => Pool.withEndpoints(
        [
          Endpoint(
            host: '127.0.0.1',
            port: int.parse(env['HRPRO_TEST_DB_PORT'] ?? '55472'),
            database: env['HRPRO_TEST_DB_NAME'] ?? 'hrpro_development',
            username: username,
            password: password,
          ),
        ],
        settings: PoolSettings(sslMode: SslMode.disable, maxConnectionCount: 3),
      );

      setUpAll(() async {
        suffix = randomBytes(8)
            .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
            .join();
        usernames = {
          for (final key in permissionsByCase.keys)
            key: 'f48_catalog_${key}_$suffix',
        };
        branchOnlyName = 'f48_catalog_branch_only_$suffix';
        owner = open('hr_dev_owner', env['HRPRO_DB_OWNER_PASSWORD']!);
        runtime = open('hr_dev_api', env['HRPRO_DB_PASSWORD']!);
        final hash = await passwords.hash(password);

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
            throw StateError('Synthetic companies are required for F48 source cases');
          }

          final branchResult = await tx.execute(
            Sql.named('''
              INSERT INTO hr.branch(company_id,code,name_ar,name_en,name_fr)
              VALUES(CAST(@company AS uuid),@code,'فرع اختبار','Test branch','Succursale test')
              RETURNING id::text
            '''),
            parameters: {
              'company': companyAId,
              'code': 'F48${suffix.substring(0, 10).toUpperCase()}',
            },
          );
          final branchId = branchResult.single.first as String;

          final ids = <String, String>{};
          for (final entry in permissionsByCase.entries) {
            final username = usernames[entry.key]!;
            final inserted = await tx.execute(
              Sql.named('''
                INSERT INTO hr.app_user(username,password_hash)
                VALUES(@username,@hash) RETURNING id::text
              '''),
              parameters: {'username': username, 'hash': hash},
            );
            final actor = inserted.single.first as String;
            ids[entry.key] = actor;
            await tx.execute(
              Sql.named('''
                INSERT INTO hr.membership(company_id,user_id)
                VALUES(CAST(@company AS uuid),CAST(@actor AS uuid))
              '''),
              parameters: {'company': companyAId, 'actor': actor},
            );

            final role = 'f48_${entry.key}_${suffix.substring(0, 8)}';
            if (entry.value.isNotEmpty) {
              await tx.execute(
                Sql.named('''
                  INSERT INTO hr.company_role(company_id,role_code,title)
                  VALUES(CAST(@company AS uuid),@role,@title)
                '''),
                parameters: {
                  'company': companyAId,
                  'role': role,
                  'title': 'Synthetic F48 catalog role',
                },
              );
              for (final permission in entry.value) {
                await tx.execute(
                  Sql.named('''
                    INSERT INTO hr.role_permission(company_id,role_code,permission)
                    VALUES(CAST(@company AS uuid),@role,@permission)
                  '''),
                  parameters: {
                    'company': companyAId,
                    'role': role,
                    'permission': permission,
                  },
                );
              }
              await tx.execute(
                Sql.named('''
                  INSERT INTO hr.user_company_role(company_id,user_id,role_code)
                  VALUES(CAST(@company AS uuid),CAST(@actor AS uuid),@role)
                '''),
                parameters: {
                  'company': companyAId,
                  'actor': actor,
                  'role': role,
                },
              );
            }
          }
          final branchActorResult = await tx.execute(
            Sql.named('''
              INSERT INTO hr.app_user(username,password_hash)
              VALUES(@username,@hash) RETURNING id::text
            '''),
            parameters: {'username': branchOnlyName, 'hash': hash},
          );
          final branchActor = branchActorResult.single.first as String;
          ids['branch_only_sensitive_reader'] = branchActor;
          await tx.execute(
            Sql.named('''
              INSERT INTO hr.membership(company_id,user_id)
              VALUES(CAST(@company AS uuid),CAST(@actor AS uuid))
            '''),
            parameters: {'company': companyAId, 'actor': branchActor},
          );
          final branchRole = 'f48_branch_${suffix.substring(0, 8)}';
          await tx.execute(
            Sql.named('''
              INSERT INTO hr.company_role(company_id,role_code,title)
              VALUES(CAST(@company AS uuid),@role,'Synthetic F48 branch reader')
            '''),
            parameters: {'company': companyAId, 'role': branchRole},
          );
          for (final permission in ['employee.read_sensitive', 'employee.read']) {
            await tx.execute(
              Sql.named('''
                INSERT INTO hr.role_permission(company_id,role_code,permission)
                VALUES(CAST(@company AS uuid),@role,@permission)
              '''),
              parameters: {
                'company': companyAId,
                'role': branchRole,
                'permission': permission,
              },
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
              'branch': branchId,
              'actor': branchActor,
              'role': branchRole,
              'creator': branchActor,
            },
          );
          return (companyAId, companyBId, branchId, ids);
        });
        (companyA, companyB, branchA, actorIds) = fixture;

        client = HttpClient();
        server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        final api = Api(
          Store(runtime),
          passwords,
          await passwords.hash('synthetic F48 unknown-account fallback'),
          cipher,
        );
        server.listen(api.handle);
      });

      tearDownAll(() async {
        client.close(force: true);
        await server.close(force: true);
        await owner.runTx((tx) async {
          await tx.execute('SAVEPOINT f48_catalog_cleanup');
          try {
            final actors = actorIds.values.toList();
            await tx.execute(
              Sql.named('''
                DELETE FROM hr.session WHERE user_id=ANY(CAST(@actors AS uuid[]))
              '''),
              parameters: {'actors': actors},
            );
            await tx.execute(
              Sql.named('''
                DELETE FROM hr.audit_event
                WHERE user_id=ANY(CAST(@actors AS uuid[])) AND action='auth.login'
              '''),
              parameters: {'actors': actors},
            );
            await tx.execute(
              Sql.named('''
                DELETE FROM hr.user_company_role
                WHERE company_id=CAST(@company AS uuid)
                  AND user_id=ANY(CAST(@actors AS uuid[]))
              '''),
              parameters: {'company': companyA, 'actors': actors},
            );
            await tx.execute(
              Sql.named('''
                DELETE FROM hr.user_branch_role
                WHERE company_id=CAST(@company AS uuid)
                  AND branch_id=CAST(@branch AS uuid)
                  AND user_id=CAST(@actor AS uuid)
              '''),
              parameters: {
                'company': companyA,
                'branch': branchA,
                'actor': actorIds['branch_only_sensitive_reader'],
              },
            );
            await tx.execute(
              Sql.named('''
                DELETE FROM hr.membership
                WHERE company_id=CAST(@company AS uuid)
                  AND user_id=ANY(CAST(@actors AS uuid[]))
              '''),
              parameters: {'company': companyA, 'actors': actors},
            );
            for (final entry in permissionsByCase.entries.where(
              (entry) => entry.value.isNotEmpty,
            )) {
              final role = 'f48_${entry.key}_${suffix.substring(0, 8)}';
              await tx.execute(
                Sql.named('''
                  DELETE FROM hr.role_permission
                  WHERE company_id=CAST(@company AS uuid) AND role_code=@role
                '''),
                parameters: {'company': companyA, 'role': role},
              );
              await tx.execute(
                Sql.named('''
                  DELETE FROM hr.company_role
                  WHERE company_id=CAST(@company AS uuid) AND role_code=@role
                '''),
                parameters: {'company': companyA, 'role': role},
              );
            }
            final branchRole = 'f48_branch_${suffix.substring(0, 8)}';
            await tx.execute(
              Sql.named('''
                DELETE FROM hr.role_permission
                WHERE company_id=CAST(@company AS uuid) AND role_code=@role
              '''),
              parameters: {'company': companyA, 'role': branchRole},
            );
            await tx.execute(
              Sql.named('''
                DELETE FROM hr.company_role
                WHERE company_id=CAST(@company AS uuid) AND role_code=@role
              '''),
              parameters: {'company': companyA, 'role': branchRole},
            );
            await tx.execute(
              Sql.named('''
                DELETE FROM hr.app_user WHERE id=ANY(CAST(@actors AS uuid[]))
              '''),
              parameters: {'actors': actors},
            );
            await tx.execute(
              Sql.named('DELETE FROM hr.branch WHERE company_id=CAST(@company AS uuid) AND id=CAST(@branch AS uuid)'),
              parameters: {'company': companyA, 'branch': branchA},
            );
            await tx.execute('RELEASE SAVEPOINT f48_catalog_cleanup');
          } catch (_) {
            await tx.execute('ROLLBACK TO SAVEPOINT f48_catalog_cleanup');
            await tx.execute('RELEASE SAVEPOINT f48_catalog_cleanup');
            rethrow;
          }
        });
        await runtime.close();
        await owner.close();
      });

      Future<({int status, dynamic body})> call(
        String method,
        String path, {
        String? token,
        Object? body,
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

      Future<String> login(String caseName) async {
        final username = caseName == 'branch_only_sensitive_reader'
            ? branchOnlyName
            : usernames[caseName];
        final response = await call(
          'POST',
          '/v1/session',
          body: {
            'username': username,
            'password': password,
          },
        );
        expect(response.status, 201, reason: '${response.body}');
        return response.body['token'] as String;
      }

      test('report capability envelope follows exact company permission gates', () async {
        final rows = <(String actorCase, bool attendance, bool payroll)>[
          ('read_sensitive_and_read', true, true),
          ('read_sensitive_and_manage', true, true),
          ('read_sensitive_only', false, true),
          ('row_read_without_sensitive', false, false),
          ('no_report_permission', false, false),
        ];
        for (final row in rows) {
          final token = await login(row.$1);
          final response = await call(
            'GET',
            '/v1/companies/$companyA/reports/catalog',
            token: token,
          );
          expect(response.status, 200, reason: '${response.body}');
          expect(response.body, {
            'reports': [
              {'id': 'attendance', 'capabilities': {'can_read': row.$2}},
              {'id': 'payroll', 'capabilities': {'can_read': row.$3}},
            ],
          });
          expect(response.body.toString(), isNot(contains(companyA)));
          expect(response.body.toString(), isNot(contains('employee')));
          expect(response.body.toString(), isNot(contains('rows')));
          expect(response.body.toString(), isNot(contains('amount')));
        }

        final sensitiveReader = await login('read_sensitive_and_read');
        final foreign = await call(
          'GET',
          '/v1/companies/$companyB/reports/catalog',
          token: sensitiveReader,
        );
        expect(foreign.status, 200, reason: '${foreign.body}');
        expect(foreign.body, {
          'reports': [
            {'id': 'attendance', 'capabilities': {'can_read': false}},
            {'id': 'payroll', 'capabilities': {'can_read': false}},
          ],
        });

        final branchOnly = await call(
          'GET',
          '/v1/companies/$companyA/reports/catalog',
          token: await login('branch_only_sensitive_reader'),
        );
        expect(branchOnly.status, 200, reason: '${branchOnly.body}');
        expect(branchOnly.body, {
          'reports': [
            {'id': 'attendance', 'capabilities': {'can_read': false}},
            {'id': 'payroll', 'capabilities': {'can_read': false}},
          ],
        });
      });

      test('catalog rejects filters, writes, and unauthenticated requests', () async {
        final token = await login('read_sensitive_and_read');
        final path = '/v1/companies/$companyA/reports/catalog';

        final unauthorized = await call('GET', path);
        expect(unauthorized.status, 401);
        expect(unauthorized.body, {'error': 'unauthorized'});

        final filtered = await call('GET', '$path?branch_id=synthetic');
        expect(filtered.status, 400);
        expect(filtered.body, {'error': 'invalid_report_catalog_request'});

        final mutation = await call('POST', path, token: token);
        expect(mutation.status, 405);
        expect(mutation.body, {'error': 'method_not_allowed'});
      });
    },
  );
}
