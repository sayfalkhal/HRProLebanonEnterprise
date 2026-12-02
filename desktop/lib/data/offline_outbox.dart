import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:drift/drift.dart';

typedef OutboxScope = ({String company, String actor});
typedef QueuedOperation = ({
  String id,
  String kind,
  int baseVersion,
  Map<String, dynamic> payload,
  int attempts,
});

/// Encrypts queued data with a user-specific key supplied by a secure key store.
/// Offline access is granted by a separate authorization policy, not by this database.
final class OfflineOutbox extends GeneratedDatabase {
  OfflineOutbox(super.executor, {required this.scope, required SecretKey key})
    : _key = key;
  final OutboxScope scope;
  final SecretKey _key;
  final _cipher = AesGcm.with256bits();

  @override
  int get schemaVersion => 1;

  @override
  Iterable<TableInfo<Table, Object?>> get allTables => const [];

  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => const [];

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (_) async {
      await customStatement('''
      CREATE TABLE outbox (
        company TEXT NOT NULL,
        actor TEXT NOT NULL,
        operation_id TEXT NOT NULL,
        kind TEXT NOT NULL,
        base_version INTEGER NOT NULL CHECK (base_version >= 0),
        nonce BLOB NOT NULL,
        ciphertext BLOB NOT NULL,
        mac BLOB NOT NULL,
        attempts INTEGER NOT NULL DEFAULT 0,
        available_at INTEGER NOT NULL,
        PRIMARY KEY(company, actor, operation_id)
      )
    ''');
      await customStatement(
        'CREATE INDEX outbox_due ON outbox(company,actor,available_at)',
      );
    },
  );

  Future<void> enqueue({
    required String operationId,
    required String kind,
    required int baseVersion,
    required Map<String, dynamic> payload,
    required DateTime availableAt,
  }) async {
    if (operationId.isEmpty ||
        operationId.length > 64 ||
        kind.isEmpty ||
        kind.length > 50 ||
        baseVersion < 0) {
      throw ArgumentError('Invalid operation metadata.');
    }
    final raw = utf8.encode(jsonEncode(payload));
    if (raw.length > 65536) {
      throw ArgumentError('Operation payload is too large.');
    }
    final box = await _cipher.encrypt(
      raw,
      secretKey: _key,
      aad: _metadata(operationId, kind, baseVersion),
    );
    await customStatement(
      '''
      INSERT INTO outbox(company,actor,operation_id,kind,base_version,nonce,ciphertext,mac,available_at)
      VALUES(?,?,?,?,?,?,?,?,?)
    ''',
      [
        scope.company,
        scope.actor,
        operationId,
        kind,
        baseVersion,
        Uint8List.fromList(box.nonce),
        Uint8List.fromList(box.cipherText),
        Uint8List.fromList(box.mac.bytes),
        availableAt.millisecondsSinceEpoch,
      ],
    );
  }

  Future<List<QueuedOperation>> pending(DateTime now, {int limit = 100}) async {
    if (limit < 1 || limit > 500) throw ArgumentError.value(limit, 'limit');
    final rows = await customSelect(
      '''
      SELECT * FROM outbox
      WHERE company=? AND actor=? AND available_at <= ?
      ORDER BY available_at,operation_id LIMIT ?
    ''',
      variables: [
        Variable(scope.company),
        Variable(scope.actor),
        Variable(now.millisecondsSinceEpoch),
        Variable(limit),
      ],
    ).get();
    return Future.wait(rows.map(_open));
  }

  Future<int> reschedule(String operationId, DateTime retryAt) => customUpdate(
    '''
    UPDATE outbox SET attempts=attempts+1,available_at=?
    WHERE company=? AND actor=? AND operation_id=?
  ''',
    variables: [
      Variable(retryAt.millisecondsSinceEpoch),
      Variable(scope.company),
      Variable(scope.actor),
      Variable(operationId),
    ],
  );

  Future<int> acknowledge(String operationId) => customUpdate(
    '''
    DELETE FROM outbox WHERE company=? AND actor=? AND operation_id=?
  ''',
    variables: [
      Variable(scope.company),
      Variable(scope.actor),
      Variable(operationId),
    ],
  );

  Future<QueuedOperation> _open(QueryRow row) async {
    final id = row.read<String>('operation_id');
    final kind = row.read<String>('kind');
    final version = row.read<int>('base_version');
    final secretBox = SecretBox(
      row.read<Uint8List>('ciphertext'),
      nonce: row.read<Uint8List>('nonce'),
      mac: Mac(row.read<Uint8List>('mac')),
    );
    final bytes = await _cipher.decrypt(
      secretBox,
      secretKey: _key,
      aad: _metadata(id, kind, version),
    );
    return (
      id: id,
      kind: kind,
      baseVersion: version,
      payload: jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>,
      attempts: row.read<int>('attempts'),
    );
  }

  List<int> _metadata(String id, String kind, int version) =>
      utf8.encode(jsonEncode([scope.company, scope.actor, id, kind, version]));
}
