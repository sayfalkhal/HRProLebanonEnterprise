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
  final installer = File('../deploy/installer/host.iss').readAsStringSync();
  final provisioner = File('../deploy/host/Install-Host.ps1').readAsStringSync();
  final uninstall = File('../deploy/host/Remove-HostServices.ps1').readAsStringSync();

  group('T07 host installer safety source contract', () {
    test('version and existing-install guards reject unsafe upgrades before mutation', () {
      expect(installer, contains('#define InstallerVersion "0.1.0"'));
      expect(installer, contains('AppVersion={#InstallerVersion}'));
      final existing = _section(installer,
          'function ExistingInstallBlockReason: String;',
          'function HostValid(Name: String): Boolean;');
      for (final marker in [
        'hrpro-host-install.marker',
        'LoadStringFromFile',
        'ExistingVersionMessage(Version)',
        'DisplayVersion',
        'DirectoryHasFiles(Target)',
        'HRProLebanon.Api',
        'HRProLebanon.Database',
      ]) {
        expect(existing, contains(marker));
      }
      expect(installer, contains('ExistingReason := ExistingInstallBlockReason'));

      final supported = provisioner.indexOf(r"""$supportedReleaseVersions = @('0.1.0')""");
      final rejectUnsupported = provisioner.indexOf(r'$InstallerVersion -notin $supportedReleaseVersions');
      final markerCheck = provisioner.indexOf(r'$versionMarker -PathType Leaf');
      final dataCheck = provisioner.indexOf(
          'if (Test-Path -LiteralPath ' + r'$plan.dataDirectory');
      final firstMutation = provisioner.indexOf(
          'try {\n  New-Item -ItemType Directory -Path ' + r'$plan.dataDirectory');
      expect(supported, greaterThanOrEqualTo(0));
      expect(rejectUnsupported, greaterThan(supported));
      expect(markerCheck, greaterThan(rejectUnsupported));
      expect(dataCheck, greaterThan(markerCheck));
      expect(firstMutation, greaterThan(dataCheck));
      expect(provisioner, contains('is unreadable or unsupported'));
      expect(provisioner, contains('Existing host data was found'));
      expect(provisioner, contains('Existing HR Pro service registrations were found'));
      expect(provisioner, contains('Recognized HR Pro version'));
      expect(provisioner, contains('Unsupported HR Pro version'));
    });

    test('success marker is written only after provisioning and service startup', () {
      final markerWrite = provisioner.indexOf(
          r'$markerStream = [IO.File]::Open($versionMarker,[IO.FileMode]::CreateNew');
      final apiStart = provisioner.indexOf(r'Start-Service -Name $plan.apiService');
      final autoStart = provisioner.indexOf(r'Set-Service -Name $plan.apiService -StartupType Automatic');
      expect(markerWrite, greaterThan(apiStart));
      expect(markerWrite, greaterThan(autoStart));
      expect(markerWrite, greaterThan(provisioner.indexOf('foreach ($migration in $migrations)')));
      expect(provisioner, contains(r'HRProLebanonEnterprise|$Mode|$InstallerVersion'));
    });

    test('first-admin prompts and validation failures localize without exposing inputs', () {
      for (final key in [
        'adminPrompt',
        'passwordPrompt',
        'companyArPrompt',
        'companyEnPrompt',
        'companyFrPrompt',
        'usernameInvalid',
        'passwordShort',
        'companyNamesInvalid',
      ]) {
        expect(provisioner, contains('$key ='));
      }
      for (final language in ['en', 'fr', 'ar']) {
        expect(provisioner, contains("    $language = @{"));
      }
      expect(provisioner, contains('CurrentUICulture.TwoLetterISOLanguageName'));
      expect(provisioner, contains(r"$inputErrors += Get-InstallerText 'usernameInvalid'"));
      expect(provisioner, contains(r"$inputErrors += Get-InstallerText 'passwordShort'"));
      expect(provisioner, contains(r"$inputErrors += Get-InstallerText 'companyNamesInvalid'"));
      expect(provisioner, contains(r"throw ($inputErrors -join [Environment]::NewLine)"));
      expect(provisioner, isNot(contains('Invalid first administrator or company details.')));
      expect(provisioner, isNot(contains('Write-Host $administrator')));
      expect(provisioner, isNot(contains('Write-Host $adminSecret')));
    });

    test('failure cleanup touches only resources registered by this attempt', () {
      final failure = _section(provisioner,
          '} catch {' + '\n  ' + r'$installationFailure',
          '\n} finally {');
      expect(failure, contains(r'for ($index = $registered.Count - 1; $index -ge 0; $index--)'));
      expect(failure, contains(r'$service = $registered[$index]'));
      expect(failure, contains(r'Stop-Service -Name $service -Force'));
      expect(failure, contains(r'& $sc delete $service'));
      expect(failure, contains(r'if ($eventSourceCreated)'));
      expect(failure, contains("[Diagnostics.EventLog]::DeleteEventSource('HRProLebanon.Api')"));
      expect(failure, contains(r'if ($dataDirectoryCreated'));
      expect(failure, contains('HRProLebanon-install-recovery.txt'));
      expect(provisioner, contains(r'$registered += $plan.databaseService'));
      expect(provisioner, contains(r'$registered += $plan.apiService'));
      expect(provisioner, contains(r'$eventSourceCreated = $true'));
      expect(failure, isNot(contains(r'Get-Service -Name $plan.databaseService')),
          reason: 'cleanup must not stop a pre-existing service by its well-known name');
    });

    test('failure and uninstall preserve database, configuration, credentials and keys', () {
      final failure = _section(provisioner,
          '} catch {' + '\n  ' + r'$installationFailure',
          '\n} finally {');
      for (final preserved in [
        'Database files, configuration, TLS files, generated credentials, and encryption keys were preserved',
        'No database, configuration, TLS, generated credentials, or encryption key data was deleted',
        'Do not delete or reinstall over this folder',
      ]) {
        expect(failure, contains(preserved));
      }
      expect(failure, isNot(contains('Remove-Item -Recurse')));
      expect(failure, isNot(contains(r'Remove-Item -LiteralPath $plan.dataDirectory')));
      expect(uninstall, contains('Database, isolated credentials and attachments remain in the selected data folder.'));
      expect(uninstall, isNot(contains('Remove-Item -Recurse')));
      expect(installer, contains('preserves data, configuration, and secrets'));
    });
  });
}
