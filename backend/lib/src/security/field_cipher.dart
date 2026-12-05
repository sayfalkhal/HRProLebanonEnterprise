import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:cryptography/cryptography.dart';

final class FieldCipher {
  FieldCipher(List<int> key)
    : _fingerprintKey = crypto.Hmac(
        crypto.sha256,
        key,
      ).convert(utf8.encode('hrpro:employee-request-fingerprint:v1')).bytes,
      _key = SecretKey(List<int>.unmodifiable(key)) {
    if (key.length != 32) {
      throw ArgumentError('The private-field key must contain 32 bytes.');
    }
  }

  static const _prefix = [0x48, 0x52, 0x50, 0x01];
  final List<int> _fingerprintKey;
  final SecretKey _key;
  final AesGcm _algorithm = AesGcm.with256bits();

  List<int> fingerprintBytes(String value) => crypto.Hmac(
    crypto.sha256,
    _fingerprintKey,
  ).convert(utf8.encode(value)).bytes;

  String fingerprint(String value) =>
      base64UrlEncode(fingerprintBytes(value)).replaceAll('=', '');

  Future<Uint8List> encrypt(
    Map<String, dynamic> fields, {
    required String company,
    required String employee,
  }) => encryptContext(fields, company: company, context: employee);

  /// Encrypt a private payload bound to a stable resource context.
  ///
  /// Employee records keep using [encrypt], while company-scoped resources
  /// (such as a performance cycle) can bind ciphertext to their own UUID and
  /// type without pretending that the resource ID is an employee ID.
  Future<Uint8List> encryptContext(
    Map<String, dynamic> fields, {
    required String company,
    required String context,
  }) async {
    final nonce = _algorithm.newNonce();
    final aad = utf8.encode('hrpro:$company:$context:v1');
    final box = await _algorithm.encrypt(
      utf8.encode(jsonEncode(fields)),
      secretKey: _key,
      nonce: nonce,
      aad: aad,
    );
    return Uint8List.fromList([
      ..._prefix,
      ...box.nonce,
      ...box.mac.bytes,
      ...box.cipherText,
    ]);
  }

  Future<Map<String, dynamic>> decrypt(
    List<int> bytes, {
    required String company,
    required String employee,
  }) => decryptContext(bytes, company: company, context: employee);

  Future<Map<String, dynamic>> decryptContext(
    List<int> bytes, {
    required String company,
    required String context,
  }) async {
    if (bytes.length < 32 || !_startsWithPrefix(bytes)) {
      throw const FormatException('Unsupported encrypted employee data.');
    }
    final nonce = bytes.sublist(4, 16);
    final mac = bytes.sublist(16, 32);
    final box = SecretBox(bytes.sublist(32), nonce: nonce, mac: Mac(mac));
    final clear = await _algorithm.decrypt(
      box,
      secretKey: _key,
      aad: utf8.encode('hrpro:$company:$context:v1'),
    );
    final value = jsonDecode(utf8.decode(clear));
    if (value is! Map<String, dynamic>) {
      throw const FormatException('Invalid encrypted employee data.');
    }
    return value;
  }

  bool _startsWithPrefix(List<int> bytes) {
    if (bytes.length < _prefix.length) return false;
    for (var index = 0; index < _prefix.length; index++) {
      if (bytes[index] != _prefix[index]) return false;
    }
    return true;
  }
}
