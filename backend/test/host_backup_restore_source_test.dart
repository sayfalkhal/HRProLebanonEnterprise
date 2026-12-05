import 'dart:io';

import 'package:test/test.dart';

void main() {
  final backup = File('../deploy/host/Backup-Host.ps1').readAsStringSync();
  final restore = File('../deploy/host/Restore-Host.ps1');
  final common = File('../deploy/host/HostBackup.Common.ps1').readAsStringSync();

  group('T07 same-host backup and restore sources (NOT RUN)', () {
    test('backup is administrator-only and constrained to a separate local NTFS target', () {
      expect(backup, contains('Assert-HostBackupAdmin'));
      expect(backup, contains('Assert-LocalNtfsPath $backupRoot'));
      expect(backup, contains('Assert-BackupTargetsSeparate'));
      expect(common, contains('function Assert-LocalNtfsPath'));
      expect(common, contains(r"$full -notmatch '^[A-Za-z]:\\'"));
      expect(common, contains(r"$volume.FileSystem -ne 'NTFS'"));
      expect(common, contains('function Assert-BackupTargetsSeparate'));
      expect(common, contains('function Assert-NoReparsePointPath'));
      expect(common, contains('function Get-PhysicalHostPath'));
      expect(common, contains('function Assert-NoReparsePointTree'));
      expect(common, contains('[IO.FileAttributes]::ReparsePoint'));
      expect(common, contains('function Set-HostBackupAcl'));
      expect(common, contains('(OI)(CI)F'));
      expect(common, contains('*S-1-5-18:'));
      expect(common, contains('*S-1-5-32-544:'));
    });

    test('backup includes database and host secrets with a hashed versioned manifest', () {
      expect(backup, contains("'--format=custom'"));
      expect(backup, contains(r"Join-Path $databaseRoot 'hrpro.dump'"));
      expect(backup, contains("'--globals-only'"));
      expect(backup, contains(r"Join-Path $databaseRoot 'globals.sql'"));
      expect(backup, contains("'api.json'=$context.SettingsPath"));
      expect(backup, contains("'hrpro-host-install.marker'=$context.MarkerPath"));
      expect(backup, contains("'tls\\certificate.pem'"));
      expect(backup, contains("'tls\\private-key.pem'"));
      expect(backup, contains("'secrets\\api-password'"));
      expect(backup, contains("'secrets\\field-encryption-key'"));
      expect(backup, contains("'secrets\\owner-password'"));
      expect(backup, contains("format='HRProHostBackup/1'"));
      expect(backup, contains('machineId=$context.MachineId'));
      expect(backup, contains('mode=$context.Mode; version=$context.Version'));
      expect(backup, contains('installRoot=$context.InstallRoot; dataRoot=$context.DataRoot'));
      expect(backup, contains('length=[long]$file.Length'));
      expect(backup, contains('sha256=(Get-FileSha256 $file.FullName)'));
      expect(backup, contains('createdAtUtc='));
      expect(backup, contains("'backup-manifest.json'"));
    });

    test('backup encryption is host-bound, authenticated, and never overwrites a backup', () {
      expect(backup, contains('Backup already exists; no existing backup was overwritten'));
      expect(backup, contains('[IO.File]::Move($encryptedTemporary,$finalPath)'));
      expect(common, contains('DataProtectionScope]::LocalMachine'));
      expect(common, contains('function Get-HostBackupEntropy'));
      expect(common, contains('MachineId'));
      expect(common, contains('Aes.Create()'));
      expect(common, contains('KeySize = 256'));
      expect(common, contains('CipherMode]::CBC'));
      expect(common, contains('HMACSHA256'));
      expect(common, contains("'HRPROB01'"));
      expect(common, contains("format='HRProHostBackup/1'"));
      expect(common, contains('[IO.FileMode]::CreateNew'));
      expect(common, contains('cipherSha256=$cipherHash'));
      expect(common, contains('plainSha256=$plainHash'));
      expect(common, contains('Assert-HostGlobalRoleStateMatches'));
      expect(common, contains("'database/globals.sql'"));
      expect(backup, contains('Set-HostBackupAcl -Path $encryptedTemporary'));
      expect(backup, contains('Remove-Item -LiteralPath $work -Recurse -Force'));
      expect(backup, contains('Remove-Variable ownerPassword'));
    });

    test('restore validates same host, exact version, authentication, and members before mutation', () {
      expect(restore.existsSync(), isTrue, reason: 'W4 restore implementation is part of T07');
      final source = restore.readAsStringSync();
      final verified = source.indexOf('Read-VerifiedHostBackup');
      final archiveList = source.indexOf('pg_restore');
      final checkpoint = source.indexOf("'Backup-Host.ps1'");
      final mutation = source.indexOf('CREATE DATABASE');
      expect(verified, isNonNegative);
      expect(archiveList, greaterThan(verified));
      expect(checkpoint, greaterThan(archiveList));
      expect(mutation, greaterThan(checkpoint));
      final confirmation = source.indexOf(r'$PSCmdlet.ShouldProcess');
      expect(confirmation, greaterThan(archiveList));
      expect(confirmation, lessThan(checkpoint));
      expect(source, contains('ExpectedVersion'));
      expect(source, contains('BackupFile'));
      expect(source, contains('pg_restore'));
      expect(source, contains('hrpro_restore_$suffix'));
      expect(source, contains('hrpro_before_restore_$suffix'));
      expect(source, contains('rollbackBackup'));
      expect(source, contains('Backup setting'));
      expect(source, contains('DatabasePort'));
      expect(source, contains('PublicHost'));
      expect(source, contains('Test-Path -LiteralPath ([string]$rollbackBackup)'));
      expect(source, contains('Assert-NoReparsePointTree $backupRoot'));
      expect(source, contains(r"$backup.StartsWith($backupRoot + '\',"));
      expect(source, contains('Assert-NoReparsePointPath ([string]$destination)'));
      expect(source, contains('database/globals.sql'));
      const globalsCompare = 'Assert-HostGlobalRoleStateMatches';
      expect(globalsCompare.allMatches(source).length, 2);
      expect(source.indexOf(globalsCompare), greaterThan(archiveList));
      expect(source.indexOf(globalsCompare), lessThan(confirmation));
      final stopApi = source.indexOf('Stop-Service -Name $context.Plan.apiService');
      final checkpointGlobals = source.lastIndexOf(globalsCompare);
      expect(stopApi, greaterThan(confirmation));
      expect(checkpointGlobals, greaterThan(stopApi));
      expect(checkpointGlobals, lessThan(checkpoint));
      expect(common, contains(r"$header.machineId -cne $Context.MachineId"));
      expect(common, contains(r"$header.version -cne $ExpectedVersion"));
      expect(common, contains(r"$header.mode -cne $Context.Mode"));
      expect(common, contains('CryptographicOperations]::FixedTimeEquals'));
      expect(common, contains(r"$item.length"));
      expect(common, contains(r"$item.sha256"));
      expect(common, contains(r"$actual.Count -ne $requiredPaths.Count"));
      expect(common, contains("'database/hrpro.dump'"));
      expect(common, contains("'database/globals.sql'"));
      expect(common, contains('unsafe path'));
    });

    test('restore stages and checkpoints current state, and preserves recoverability on failure', () {
      expect(restore.existsSync(), isTrue);
      final source = restore.readAsStringSync();
      expect(source, contains('rollbackName'));
      expect(source, contains('pre-restore'));
      expect(source, contains('stageDatabase'));
      expect(source, contains('try'));
      expect(source, contains('catch'));
      expect(source, contains('finally'));
      expect(source, contains('rollback'));
      expect(source, isNot(contains('Remove-Item -LiteralPath $DataRoot')));
      expect(source, isNot(contains('Remove-Item -LiteralPath $InstallRoot')));
      expect(source, contains('oldDatabaseRenamed'));
      expect(source, contains('stageDatabaseRenamed'));
      expect(source, contains('oldFiles[$destination]'));
      expect(source, contains('oldAcls[$destination]'));
      expect(source, contains('[IO.File]::Replace($temporary,$destination,$null)'));
      expect(source, contains('rollbackFailures'));
      expect(source, contains('hrpro_before_restore_$suffix'));
      expect(source, contains('$stageDatabaseCreated'));
      expect(source, contains('DROP DATABASE IF EXISTS $stageDatabase'));
      expect(source, contains('rollbackFailures.Count -eq 0'));
      expect(source, contains('stageDatabaseCreated -and $rollbackFailures.Count -gt 0'));
      expect(source, contains('candidate database'));
      expect(source, isNot(contains('Remove-Item -LiteralPath $rollbackBackup')));
      expect(source, contains('Set-Acl -LiteralPath $temporary -AclObject $oldAcls[$destination]'));
      expect(source, contains(r"if ($apiWasRunning) { Start-Service"));
      expect(source, contains('ExpectedVersion'));
      expect(source, contains('InstallRoot'));
      expect(source, contains('DataRoot'));
      expect(source, contains('rollback checkpoint'));
    });
  });
}
