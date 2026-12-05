import 'dart:io';

import 'package:test/test.dart';

void main() {
  final common = File('../deploy/host/HostBackup.Common.ps1').readAsStringSync();
  final backup = File('../deploy/host/Backup-Host.ps1').readAsStringSync();
  final restore = File('../deploy/host/Restore-Host.ps1').readAsStringSync();

  group('T07 #290 fresh same-SID reauthentication source invariants (NOT RUN)', () {
    test('native prompt performs nonpersistent interactive password logon', () {
      expect(common, contains('CredUIPromptForWindowsCredentialsW'));
      expect(common, contains('CREDUIWIN_GENERIC'));
      expect(common, isNot(contains('CREDUIWIN_DO_NOT_PERSIST')));
      expect(common, contains('CultureInfo.CurrentUICulture.TwoLetterISOLanguageName'));
      expect(common, contains('مصادقة مسؤول مضيف HR Pro'));
      expect(common, contains('Authentification administrateur de l’hôte HR Pro'));
      expect(common, contains('HR Pro host administrator authentication'));
      expect(common, contains('CredUnPackAuthenticationBufferW'));
      expect(common, contains('LOGON32_LOGON_INTERACTIVE = 2'));
      expect(common, contains('LOGON32_PROVIDER_DEFAULT = 0'));
      expect(common, contains('IntPtr logonDomain = Marshal.ReadInt16(domain) == 0 ? IntPtr.Zero : domain'));
      expect(
        common,
        contains('LogonUserW(user, logonDomain, password, LOGON32_LOGON_INTERACTIVE,'),
      );
      expect(common, contains('!Environment.UserInteractive'));
      expect(common, contains('if (promptResult != 0'));
      expect(common, contains('promptResult != 0 || save || packed == IntPtr.Zero'));
      expect(common, contains('catch\n        {\n            // Native/API failures are an authorization denial'));
    });

    test('reauthentication binds exact current SID and administrator membership', () {
      expect(common, contains(r'ReauthenticateSameAdministrator($expectedSid,$Operation)'));
      expect(common, contains('String.Equals(authenticatedSid, expectedSid'));
      expect(common, contains('IsBuiltinAdministrator(token.DangerousGetHandle())'));
      expect(common, contains('CheckTokenMembership(token, sid, out isMember)'));
      expect(common, contains('administrators.GetBinaryForm(sidBytes, 0)'));
      expect(common, contains(r'IsCurrentProcessElevatedAdministrator($identity.Token)'));
      expect(common, contains('GetTokenInformation(currentToken, TokenElevation'));
    });

    test('credential buffers are securely cleared and not persisted or logged', () {
      expect(common, contains('RtlSecureZeroMemory'));
      expect(common, contains('TryZeroAndFreeHGlobal(ref user, userBytes)'));
      expect(common, contains('TryZeroAndFreeHGlobal(ref domain, domainBytes)'));
      expect(common, contains('TryZeroAndFreeHGlobal(ref password, passwordBytes)'));
      expect(common, contains('TryZeroAndFreeCoTaskMem(ref packed, packedBytes)'));
      expect(common, contains('if (!cleanupSucceeded)'));
      expect(common, contains('try { ZeroNativeBuffer(buffer, bytes); }'));
      expect(common, contains('try { Marshal.FreeHGlobal(buffer); }'));
      final cleanupStart = common.indexOf('bool cleanupSucceeded = true;');
      final cleanupEnd = common.indexOf('private static bool IsBuiltinAdministrator(', cleanupStart);
      expect(cleanupStart, isNonNegative);
      expect(cleanupEnd, greaterThan(cleanupStart));
      final cleanup = common.substring(cleanupStart, cleanupEnd);
      final lastCleanupAttempt = cleanup.lastIndexOf('TryZeroAndFreeCoTaskMem(ref packed, packedBytes)');
      final denyOnCleanupFailure = cleanup.indexOf(
        'throw new InvalidOperationException("Could not securely clear temporary authentication data.")',
      );
      expect(denyOnCleanupFailure, greaterThan(lastCleanupAttempt));
      expect(common, contains('Marshal.FreeCoTaskMem(buffer)'));
      expect(common, contains('Marshal.FreeHGlobal(buffer)'));
      expect(common, isNot(contains('CREDUIWIN_DO_NOT_PERSIST')));
      expect(common, isNot(contains(r'Write-Host $password')));
      expect(common, isNot(contains(r'Write-Output $password')));
    });

    test('both entry points authenticate after ShouldProcess and before sensitive work', () {
      final backupConfirmation = backup.indexOf(r'$PSCmdlet.ShouldProcess');
      final backupAuth = backup.indexOf("Confirm-HostBackupReauthentication 'backup'");
      final backupMutation = backup.indexOf(r'New-Item -ItemType Directory -Path $backupRoot');
      expect(backupConfirmation, isNonNegative);
      expect(backupAuth, greaterThan(backupConfirmation));
      expect(backupMutation, greaterThan(backupAuth));

      final restoreConfirmation = restore.indexOf(r'$PSCmdlet.ShouldProcess');
      final restoreAuth = restore.indexOf("Confirm-HostBackupReauthentication 'restore'");
      final workCreate = restore.indexOf(r'New-Item -ItemType Directory -Path $work');
      final decrypt = restore.indexOf('Read-VerifiedHostBackup');
      expect(restoreConfirmation, isNonNegative);
      expect(restoreAuth, greaterThan(restoreConfirmation));
      expect(workCreate, greaterThan(restoreAuth));
      expect(decrypt, greaterThan(restoreAuth));
      expect(restore.indexOf('Assert-HostBackupAdmin'), lessThan(restoreAuth));
    });
  });
}
