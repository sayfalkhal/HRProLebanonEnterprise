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
      final create = helper.indexOf(r'[IO.File]::Open($Path,[IO.FileMode]::CreateNew');
      final track = helper.indexOf(r'[void]$AttemptFiles.Add($Path)');
      final disposeCreated = helper.indexOf(r'$created.Dispose()');
      final acl = helper.indexOf(r'Set-Acl -LiteralPath $Path -AclObject $Acl');
      final writeOpen = helper.indexOf(r'[IO.File]::Open($Path,[IO.FileMode]::Open');
      final byteWrite = helper.indexOf(r'$stream.Write($Bytes,0,$Bytes.Length)');
      expect(create, greaterThanOrEqualTo(0));
      expect(track, greaterThan(create));
      expect(disposeCreated, greaterThan(track));
      expect(acl, greaterThan(disposeCreated));
      expect(writeOpen, greaterThan(acl));
      expect(byteWrite, greaterThan(writeOpen));
      expect(helper, contains('[IO.FileAccess]::Write,[IO.FileShare]::None'));
      expect(helper, contains(r'$stream.Flush($true)'));
    });

    test('restored and rollback secrets use the same ACL-before-write helper', () {
      expect(restore, contains(r'$attemptTemporaryFiles = [System.Collections.Generic.List[string]]::new()'));

      final forward = _section(restore,
          r'foreach ($archivePath in $targetFiles.Keys)',
          r'if ($apiWasRunning) { Start-Service');
      expect(forward, contains(r'"$destination.restore-$suffix"'));
      expect(forward, contains(r'Write-HostRestoreTempFile -Path $temporary -Bytes ([IO.File]::ReadAllBytes($source))'));
      expect(forward, contains(r'-Acl $oldAcls[$destination] -AttemptFiles $attemptTemporaryFiles'));
      expect(forward.indexOf('Write-HostRestoreTempFile'),
          lessThan(forward.indexOf(r'[IO.File]::Replace($temporary,$destination,$null)')));

      final rollback = _section(restore,
          r'foreach ($destination in $oldFiles.Keys)',
          'if ($apiWasRunning) {\n    try');
      expect(rollback, contains(r""""$destination.rollback-$([Guid]::NewGuid().ToString('N'))"""));
      expect(rollback, contains(r'Write-HostRestoreTempFile -Path $temporary -Bytes ([byte[]]$oldFiles[$destination])'));
      expect(rollback, contains(r'-Acl $oldAcls[$destination] -AttemptFiles $attemptTemporaryFiles'));
      expect(rollback.indexOf('Write-HostRestoreTempFile'),
          lessThan(rollback.indexOf(r'[IO.File]::Replace($temporary,$destination,$null)')));
    });

    test('finally cleans only paths recorded as created by this attempt', () {
      final finallyAt = restore.indexOf('} finally {');
      expect(finallyAt, greaterThanOrEqualTo(0));
      final finalizer = restore.substring(finallyAt);
      expect(finalizer, contains(r'foreach ($temporary in $attemptTemporaryFiles)'));
      expect(finalizer, contains(r'Test-Path -LiteralPath $temporary -PathType Leaf'));
      expect(finalizer, contains(r'Remove-Item -LiteralPath $temporary -Force -ErrorAction Stop'));
      expect(finalizer, contains('Attempt-created restore temporary file remains at'));
      expect(finalizer, isNot(contains(r'Remove-Item -Path "$destination.*"')));
      expect(restore, contains(r'[void]$AttemptFiles.Add($Path)'));
      expect(restore, contains('} catch {\n  \$restoreFailure = \$_'));
      expect(restore, contains('} finally {'));
    });
  });
}
