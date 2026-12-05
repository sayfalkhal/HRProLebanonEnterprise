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
  final restore = File('../deploy/host/Restore-Host.ps1').readAsStringSync();

  group('T07 restore temporary file safety source invariants', () {
    test('replacement temp is attempt-created with CreateNew and receives ACL before bytes', () {
      final helper = _section(restore, 'function Write-HostRestoreTempFile {', 'Assert-HostBackupAdmin');
      final create = helper.indexOf('[IO.File]::Open($Path,[IO.FileMode]::CreateNew');
      final track = helper.indexOf('[void]$AttemptFiles.Add($Path)');
      final acl = helper.indexOf('Set-Acl -LiteralPath $Path -AclObject $Acl');
      final writeOpen = helper.indexOf('[IO.File]::Open($Path,[IO.FileMode]::Open');
      final byteWrite = helper.indexOf('$stream.Write($Bytes,0,$Bytes.Length)');
      expect(create, greaterThanOrEqualTo(0));
      expect(track, greaterThan(create));
      expect(acl, greaterThan(track));
      expect(writeOpen, greaterThan(acl));
      expect(byteWrite, greaterThan(writeOpen));
      expect(helper, contains('[IO.FileAccess]::Write,[IO.FileShare]::None'));
      expect(helper, contains('$stream.Flush($true)'));
    });

    test('restored and rollback secrets use the same ACL-before-write helper', () {
      expect(restore, contains('$attemptTemporaryFiles = [System.Collections.Generic.List[string]]::new()'));

      final forward = _section(restore,
          'foreach ($archivePath in $targetFiles.Keys)',
          'if ($apiWasRunning) { Start-Service');
      expect(forward, contains('"$destination.restore-$suffix"'));
      expect(forward, contains('Write-HostRestoreTempFile -Path $temporary -Bytes ([IO.File]::ReadAllBytes($source))'));
      expect(forward, contains('-Acl $oldAcls[$destination] -AttemptFiles $attemptTemporaryFiles'));
      expect(forward.indexOf('Write-HostRestoreTempFile'),
          lessThan(forward.indexOf('[IO.File]::Replace($temporary,$destination,$null)')));

      final rollback = _section(restore,
          'foreach ($destination in $oldFiles.Keys)',
          'if ($apiWasRunning) {\n    try');
      expect(rollback, contains('"$destination.rollback-$([Guid]::NewGuid().ToString(\'N\'))"'));
      expect(rollback, contains('Write-HostRestoreTempFile -Path $temporary -Bytes ([byte[]]$oldFiles[$destination])'));
      expect(rollback, contains('-Acl $oldAcls[$destination] -AttemptFiles $attemptTemporaryFiles'));
      expect(rollback.indexOf('Write-HostRestoreTempFile'),
          lessThan(rollback.indexOf('[IO.File]::Replace($temporary,$destination,$null)')));
    });

    test('finally cleans only paths recorded as created by this attempt', () {
      final finallyAt = restore.indexOf('} finally {');
      expect(finallyAt, greaterThanOrEqualTo(0));
      final finalizer = restore.substring(finallyAt);
      expect(finalizer, contains('foreach ($temporary in $attemptTemporaryFiles)'));
      expect(finalizer, contains('Test-Path -LiteralPath $temporary -PathType Leaf'));
      expect(finalizer, contains('Remove-Item -LiteralPath $temporary -Force -ErrorAction Stop'));
      expect(finalizer, contains('Attempt-created restore temporary file remains at'));
      expect(finalizer, isNot(contains('Remove-Item -Path "$destination.*"')));
      expect(restore, contains('[void]$AttemptFiles.Add($Path)'));
      expect(restore, contains('} catch {\n  $restoreFailure = $_'));
      expect(restore, contains('} finally {'));
    });
  });
}
