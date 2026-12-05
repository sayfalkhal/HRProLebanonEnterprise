import 'dart:io';

import 'package:test/test.dart';

String _section(String source, String start, String end) {
  final startAt = source.indexOf(start);
  expect(startAt, greaterThanOrEqualTo(0), reason: 'missing source marker: $start');
  final endAt = source.indexOf(end, startAt + start.length);
  expect(endAt, greaterThan(startAt), reason: 'missing source marker: $end');
  return source.substring(startAt, endAt);
}

void main() {
  final common = File('../deploy/host/HostBackup.Common.ps1').readAsStringSync();
  final writer = _section(common, 'function Write-EncryptedHostBackup {',
      'function Read-VerifiedHostBackup {');

  group('T07 encrypted backup key zeroization source invariants', () {
    test('all sensitive buffers start null and all fallible setup is inside the protected try', () {
      for (final variable in ['$key', '$iv', '$macKey', '$entropy', '$wrapped', '$aes']) {
        expect(writer, contains('$variable = $null'));
      }
      final tryAt = writer.indexOf('\n  try {');
      expect(tryAt, greaterThanOrEqualTo(0));
      for (final operation in [
        'New-Object byte[] 32',
        'New-Object byte[] 16',
        r'$rng.GetBytes($key)',
        'ProtectedData]::Protect(',
        'Aes]::Create()',
        r'[IO.File]::Open($EncryptedFile',
        r'HMACSHA256]::new($key)',
      ]) {
        final index = writer.indexOf(operation);
        expect(index, greaterThan(tryAt), reason: '$operation must be inside zeroizing try');
      }
    });

    test('outer finally clears key, IV, entropy, wrapped key, and HMAC key even if AES dispose throws', () {
      final finallyAt = writer.indexOf('} finally {\n    try { if ($null -ne $aes)');
      expect(finallyAt, greaterThanOrEqualTo(0));
      final finalizer = writer.substring(finallyAt);
      expect(finalizer, contains('try { if ($null -ne $aes) { $aes.Dispose() } }'));
      expect(finalizer, contains('finally {'));
      for (final variable in ['$key', '$iv', '$entropy', '$wrapped', '$macKey']) {
        expect(finalizer, contains('if ($null -ne $variable)'));
        expect(finalizer, contains('[Array]::Clear($variable,0,$variable.Length)'));
      }
    });

    test('random, DPAPI, AES initialization, and encryption failures all occur before zeroization', () {
      final finallyAt = writer.indexOf('} finally {\n    try { if ($null -ne $aes)');
      for (final failurePoint in [
        r'$rng.GetBytes($key)',
        'ProtectedData]::Protect(',
        'Aes]::Create()',
        r'[IO.File]::Open($EncryptedFile',
        r'HMACSHA256]::new($key)',
      ]) {
        final index = writer.indexOf(failurePoint);
        expect(index, greaterThanOrEqualTo(0));
        expect(index, lessThan(finallyAt), reason: '$failurePoint must be protected by the outer finally');
      }
      expect(writer, contains('if ($null -ne $key) { [Array]::Clear($key,0,$key.Length) }'));
      expect(writer, contains('if ($null -ne $iv) { [Array]::Clear($iv,0,$iv.Length) }'));
      expect(writer, contains('if ($null -ne $entropy) { [Array]::Clear($entropy,0,$entropy.Length) }'));
      expect(writer, contains('if ($null -ne $wrapped) { [Array]::Clear($wrapped,0,$wrapped.Length) }'));
      expect(writer, contains('if ($null -ne $macKey) { [Array]::Clear($macKey,0,$macKey.Length) }'));
    });
  });
}
