import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:hrpro_backend/src/data/store.dart';
import 'package:hrpro_backend/src/infrastructure/api.dart';
import 'package:hrpro_backend/src/infrastructure/bootstrap.dart';
import 'package:hrpro_backend/src/security/field_cipher.dart';
import 'package:hrpro_backend/src/security/passwords.dart';
import 'package:postgres/postgres.dart';

// Connector execution remains disabled until the connector contract and its
// verification are approved. The API exposes configuration and persisted
// run state, but this process does not start a sync worker.
const attendanceDeviceSyncWorkerEnabled = false;

Future<void> main(List<String> arguments) async {
  final bootstrap =
      arguments.length == 1 && arguments.single == '--bootstrap-admin';
  if (arguments.isNotEmpty && !bootstrap) {
    throw ArgumentError('Unknown command');
  }
  final env = Platform.environment;
  final development = env['HRPRO_MODE'] == 'development';
  final host = env['HRPRO_BIND'] ?? '127.0.0.1';
  final port = int.parse(env['HRPRO_PORT'] ?? '8788');
  final cert = env['HRPRO_TLS_CERT'];
  final key = env['HRPRO_TLS_KEY'];
  if (!bootstrap &&
      ((cert == null) != (key == null) ||
          (cert == null && (!development || host != '127.0.0.1')))) {
    throw StateError('TLS is required outside loopback development');
  }
  final dbHost = env['HRPRO_DB_HOST'] ?? '127.0.0.1';
  final localDb = dbHost == '127.0.0.1' || dbHost == '::1';
  final pool = Pool.withEndpoints(
    [
      Endpoint(
        host: dbHost,
        port: int.parse(requiredSetting(env, 'HRPRO_DB_PORT')),
        database: requiredSetting(env, 'HRPRO_DB_NAME'),
        username: requiredSetting(env, 'HRPRO_DB_USER'),
        password: requiredSetting(env, 'HRPRO_DB_PASSWORD'),
      ),
    ],
    settings: PoolSettings(
      sslMode: localDb ? SslMode.disable : SslMode.verifyFull,
      maxConnectionCount: 10,
      connectTimeout: const Duration(seconds: 4),
      queryTimeout: const Duration(seconds: 12),
    ),
  );
  final store = Store(pool);
  try {
    if (bootstrap) {
      if (!localDb) throw StateError('Bootstrap requires loopback PostgreSQL');
      await bootstrapFirstAdministrator(pool);
      return;
    }
    await store.ping();
    final passwords = Passwords();
    final fieldKey = base64.decode(
      requiredSetting(env, 'HRPRO_FIELD_ENCRYPTION_KEY'),
    );
    final api = Api(
      store,
      passwords,
      await passwords.hash(base64UrlEncode(randomBytes(32))),
      FieldCipher(fieldKey),
    );
    final context = cert == null
        ? null
        : (SecurityContext()
            ..useCertificateChain(cert)
            ..usePrivateKey(key!));
    final server = context == null
        ? await HttpServer.bind(host, port)
        : await HttpServer.bindSecure(host, port, context);
    server.idleTimeout = const Duration(seconds: 20);
    ProcessSignal.sigint
        .watch()
        .take(1)
        .listen((_) => unawaited(server.close(force: true)));
    stdout.writeln(
      jsonEncode({
        'event': 'api_started',
        'port': server.port,
        'tls': context != null,
        'attendance_device_sync_worker': attendanceDeviceSyncWorkerEnabled
            ? 'enabled'
            : 'disabled',
      }),
    );
    await for (final req in server) {
      unawaited(
        api.handle(req).catchError((Object error) {
          stderr.writeln(
            jsonEncode({
              'event': 'response_failed',
              'type': error.runtimeType.toString(),
            }),
          );
        }),
      );
    }
  } finally {
    await pool.close();
  }
}

String requiredSetting(Map<String, String> env, String name) {
  final value = env[name];
  if (value == null || value.isEmpty) {
    throw StateError('Missing setting: $name');
  }
  return value;
}
