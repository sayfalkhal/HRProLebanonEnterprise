import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/data/offline_outbox.dart';

void main() {
  late OfflineOutbox db;
  final now = DateTime.utc(2026, 11, 30);
  const text = 'synthetic confidential field';
  setUp(() {
    db = OfflineOutbox(
      NativeDatabase.memory(),
      scope: (company: 'company-a', actor: 'operator-a'),
      key: SecretKey(List.generate(32, (i) => i)),
    );
  });
  tearDown(() => db.close());

  Future<void> enqueue() => db.enqueue(
    operationId: 'operation-1',
    kind: 'test.change',
    baseVersion: 2,
    payload: {'label': text},
    availableAt: now,
  );

  test(
    'persists ciphertext, scopes reads, and supports rescheduling and acknowledgement',
    () async {
      await enqueue();
      final row = await db
          .customSelect('SELECT ciphertext FROM outbox')
          .getSingle();
      expect(
        utf8.decode(row.data['ciphertext'] as List<int>, allowMalformed: true),
        isNot(contains(text)),
      );
      expect((await db.pending(now)).single.payload, {'label': text});
      final retry = now.add(const Duration(minutes: 1));
      expect(await db.reschedule('operation-1', retry), 1);
      expect(await db.pending(now), isEmpty);
      expect((await db.pending(retry)).single.attempts, 1);
      expect(await db.acknowledge('operation-1'), 1);
      expect(await db.pending(retry), isEmpty);
    },
  );

  test('detects changes to authenticated operation metadata', () async {
    await enqueue();
    await db.customStatement('UPDATE outbox SET base_version=3');
    await expectLater(
      db.pending(now),
      throwsA(isA<SecretBoxAuthenticationError>()),
    );
  });
}
