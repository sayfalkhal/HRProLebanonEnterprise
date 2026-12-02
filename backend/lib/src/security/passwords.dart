import 'dart:convert';
import 'dart:isolate';
import 'dart:math';

import 'package:cryptography/cryptography.dart';

final _random = Random.secure();
List<int> randomBytes(int size) =>
    List.generate(size, (_) => _random.nextInt(256));

class Passwords {
  static const _format = 'argon2id-v19-m19456-t2-p1';

  Future<String> hash(String password) async {
    if (password.length < 14 || utf8.encode(password).length > 256) {
      throw ArgumentError(
        'Password must have at least 14 characters and at most 256 bytes.',
      );
    }
    final salt = randomBytes(16);
    final digest = await _derive(password, salt);
    return '$_format.${base64UrlEncode(salt)}.${base64UrlEncode(digest)}';
  }

  Future<bool> verify(String password, String encoded) async {
    if (utf8.encode(password).length > 256) return false;
    final fields = encoded.split('.');
    if (fields.length != 3 || fields.first != _format) return false;
    try {
      final salt = base64Url.decode(fields[1]);
      final expected = base64Url.decode(fields[2]);
      if (salt.length != 16 || expected.length != 32) return false;
      final actual = await _derive(password, salt);
      var differences = 0;
      for (var i = 0; i < 32; i++) {
        differences |= expected[i] ^ actual[i];
      }
      return differences == 0;
    } on FormatException {
      return false;
    }
  }

  Future<List<int>> _derive(String password, List<int> salt) =>
      Isolate.run(() async {
        final algorithm = Argon2id(
          memory: 19456,
          parallelism: 1,
          iterations: 2,
          hashLength: 32,
        );
        final key = await algorithm.deriveKeyFromPassword(
          password: password,
          nonce: salt,
        );
        return key.extractBytes();
      });
}
