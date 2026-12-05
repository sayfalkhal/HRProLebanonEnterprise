[CmdletBinding(SupportsShouldProcess)]
param(
  [Parameter(Mandatory)][string]$InstallRoot,
  [Parameter(Mandatory)][string]$DataRoot,
  [Parameter(Mandatory)][string]$BackupFile,
  [Parameter(Mandatory)][string]$BackupDirectory,
  [Parameter(Mandatory)][ValidatePattern('^\d+\.\d+\.\d+$')][string]$ExpectedVersion
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'HostBackup.Common.ps1')

function Write-HostRestoreTempFile {
  param(
    [Parameter(Mandatory)][string]$Path,
    [Parameter(Mandatory)][byte[]]$Bytes,
    [Parameter(Mandatory)][object]$Acl,
    [Parameter(Mandatory)][System.Collections.Generic.List[string]]$AttemptFiles
  )
  $created = [IO.File]::Open($Path,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
  [void]$AttemptFiles.Add($Path)
  $created.Dispose()
  Set-Acl -LiteralPath $Path -AclObject $Acl -ErrorAction Stop
  $stream = [IO.File]::Open($Path,[IO.FileMode]::Open,[IO.FileAccess]::Write,[IO.FileShare]::None)
  try {
    $stream.Write($Bytes,0,$Bytes.Length)
    $stream.Flush($true)
  } finally { $stream.Dispose() }
}

Assert-HostBackupAdmin
$context = Get-HostBackupContext -InstallRoot $InstallRoot -DataRoot $DataRoot
$backup = Get-PhysicalHostPath $BackupFile
$backupRoot = (Get-PhysicalHostPath $BackupDirectory).TrimEnd('\')
if (!(Test-Path -LiteralPath $backup -PathType Leaf)) { throw 'The selected encrypted backup file does not exist.' }
if (!(Test-Path -LiteralPath $backupRoot -PathType Container)) { throw 'The protected backup directory does not exist.' }
Assert-LocalNtfsPath $backup
Assert-LocalNtfsPath $backupRoot
Assert-BackupTargetsSeparate -BackupDirectory $backupRoot -InstallRoot $context.InstallRoot -DataRoot $context.DataRoot
Assert-NoReparsePointTree $backupRoot
if (!$backup.StartsWith($backupRoot + '\',[StringComparison]::OrdinalIgnoreCase)) {
  throw 'Select the backup from the protected backup directory.'
}
$apiService = Get-Service -Name $context.Plan.apiService -ErrorAction Stop
$databaseService = Get-Service -Name $context.Plan.databaseService -ErrorAction Stop
if ($databaseService.Status -ne 'Running') { throw 'The existing PostgreSQL service must be running before restore.' }
foreach ($required in @($context.PgDumpAll,$context.PgRestore,$context.Psql,$context.Plan.apiSettings.DatabasePasswordFile,
    $context.Plan.apiSettings.FieldEncryptionKeyFile,$context.Plan.apiSettings.TlsCertificate,
    $context.Plan.apiSettings.TlsPrivateKey,(Join-Path $context.DataRoot 'secrets\owner-password'))) {
  if (!(Test-Path -LiteralPath $required -PathType Leaf)) { throw "Required current host file is missing: $required" }
}
if (!$PSCmdlet.ShouldProcess($context.DataRoot,'Restore the verified same-host HR Pro backup with rollback protection')) { return }
Confirm-HostBackupReauthentication 'restore'

$work = Join-Path $backupRoot ('.hrpro-restore-work-' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $work | Out-Null
Set-HostBackupAcl -Path $work -Recursive
$verified = $null
$rollbackBackup = $null
$stageDatabase = $null
$stageDatabaseCreated = $false
$oldDatabase = $null
$oldDatabaseRenamed = $false
$stageDatabaseRenamed = $false
$filesChanged = $false
$apiWasRunning = $apiService.Status -eq 'Running'
$oldFiles = @{}
$oldAcls = @{}
$attemptTemporaryFiles = [System.Collections.Generic.List[string]]::new()
$ownerPassword = $null
$ownerPasswordChars = $null
$targetFiles = [ordered]@{
  'host/api.json'=$context.SettingsPath
  'host/hrpro-host-install.marker'=$context.MarkerPath
  'host/tls/certificate.pem'=$context.Plan.apiSettings.TlsCertificate
  'host/tls/private-key.pem'=$context.Plan.apiSettings.TlsPrivateKey
  'host/secrets/api-password'=$context.Plan.apiSettings.DatabasePasswordFile
  'host/secrets/field-encryption-key'=$context.Plan.apiSettings.FieldEncryptionKeyFile
  'host/secrets/owner-password'=(Join-Path $context.DataRoot 'secrets\owner-password')
}
foreach ($destination in $targetFiles.Values) { Assert-NoReparsePointPath ([string]$destination) }
try {
  $verified = Read-VerifiedHostBackup -BackupFile $backup -WorkDirectory $work `
    -ExpectedVersion $ExpectedVersion -Context $context
  $restoredSettingsPath = Join-Path $verified.Payload 'host/api.json'
  $restoredSettings = Get-Content -LiteralPath $restoredSettingsPath -Raw | ConvertFrom-Json
  $expectedSettings = $context.Plan.apiSettings
  foreach ($setting in @('TlsCertificate','TlsPrivateKey','DatabasePasswordFile','FieldEncryptionKeyFile')) {
    if ([string]$restoredSettings.$setting -cne [string]$expectedSettings.$setting) {
      throw "Backup setting '$setting' does not point to the selected same-host data paths."
    }
  }
  if ([string]$restoredSettings.ApiProgram -cne [string]$expectedSettings.ApiProgram -or
      [string]$restoredSettings.BindAddress -cne [string]$expectedSettings.BindAddress -or
      [int]$restoredSettings.HttpsPort -ne [int]$context.Settings.HttpsPort) {
    throw 'Backup API binary path, bind address, or HTTPS port does not match the installed host.'
  }
  if ([int]$restoredSettings.DatabasePort -ne [int]$context.Settings.DatabasePort -or
      [string]$restoredSettings.PublicHost -cne [string]$context.Settings.PublicHost) {
    throw 'Backup host address or database port does not match the installed host.'
  }
  $dump = Join-Path $verified.Payload 'database/hrpro.dump'
  $archivedGlobals = Join-Path $verified.Payload 'database/globals.sql'
  Invoke-HostChecked $context.PgRestore @('--list',$dump)
  $ownerPasswordChars = [IO.File]::ReadAllText((Join-Path $context.DataRoot 'secrets\owner-password')).Trim().ToCharArray()
  if ((-join $ownerPasswordChars) -notmatch '^[A-F0-9]{64}$') { throw 'The current PostgreSQL owner credential is invalid.' }
  $ownerPassword = -join $ownerPasswordChars
  $env:PGPASSWORD = $ownerPassword
  Assert-HostGlobalRoleStateMatches -Context $context -ArchivedGlobals $archivedGlobals -WorkDirectory $work
  Set-HostBackupAcl -Path $backupRoot -Recursive
  Set-HostBackupAcl -Path $backup

  $suffix = [Guid]::NewGuid().ToString('N').Substring(0,12)
  $stageDatabase = "hrpro_restore_$suffix"
  $oldDatabase = "hrpro_before_restore_$suffix"
  $rollbackName = "HRProHost-before-restore-$suffix.hrpbak"
  if ($apiWasRunning) { Stop-Service -Name $context.Plan.apiService -Force -ErrorAction Stop }
  Assert-HostGlobalRoleStateMatches -Context $context -ArchivedGlobals $archivedGlobals -WorkDirectory $work
  $rollbackBackup = & (Join-Path $PSScriptRoot 'Backup-Host.ps1') `
    -InstallRoot $context.InstallRoot -DataRoot $context.DataRoot `
    -BackupDirectory $backupRoot -BackupName $rollbackName | Select-Object -Last 1
  if (!$rollbackBackup -or !(Test-Path -LiteralPath ([string]$rollbackBackup) -PathType Leaf)) {
    throw 'Could not create the encrypted pre-restore checkpoint; no host data was changed.'
  }

  $env:PGPASSWORD = $ownerPassword
  $psqlCommon = @('-X','-w','-h','127.0.0.1','-p',[string]$context.Settings.DatabasePort,'-U','hrpro_owner','-v','ON_ERROR_STOP=1')
  $restoreCommon = @('-w','-h','127.0.0.1','-p',[string]$context.Settings.DatabasePort,'-U','hrpro_owner')
  Invoke-HostPsql $context.Psql $psqlCommon 'postgres' "CREATE DATABASE $stageDatabase OWNER hrpro_owner TEMPLATE template0"
  $stageDatabaseCreated = $true
  Invoke-HostChecked $context.PgRestore ($restoreCommon + @('--exit-on-error','--dbname',$stageDatabase,$dump))
  Invoke-HostPsql $context.Psql $psqlCommon 'postgres' "SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname='hrpro' AND pid<>pg_backend_pid()"

  foreach ($archivePath in $targetFiles.Keys) {
    $destination = [string]$targetFiles[$archivePath]
    $oldFiles[$destination] = [IO.File]::ReadAllBytes($destination)
    $oldAcls[$destination] = Get-Acl -LiteralPath $destination
  }
  Invoke-HostPsql $context.Psql $psqlCommon 'postgres' "ALTER DATABASE hrpro RENAME TO $oldDatabase"
  $oldDatabaseRenamed = $true
  Invoke-HostPsql $context.Psql $psqlCommon 'postgres' "ALTER DATABASE $stageDatabase RENAME TO hrpro"
  $stageDatabaseRenamed = $true
  foreach ($archivePath in $targetFiles.Keys) {
    $source = Join-Path $verified.Payload $archivePath
    $destination = [string]$targetFiles[$archivePath]
    $temporary = "$destination.restore-$suffix"
    Write-HostRestoreTempFile -Path $temporary -Bytes ([IO.File]::ReadAllBytes($source)) `
      -Acl $oldAcls[$destination] -AttemptFiles $attemptTemporaryFiles
    [IO.File]::Replace($temporary,$destination,$null)
    $filesChanged = $true
  }
  if ($apiWasRunning) { Start-Service -Name $context.Plan.apiService -ErrorAction Stop }
  Write-Output "Restored verified HR Pro backup; rollback checkpoint: $rollbackBackup; previous database retained as $oldDatabase."
} catch {
  $restoreFailure = $_
  $rollbackFailures = @()
  if ($oldDatabaseRenamed) {
    try {
      if ($apiWasRunning -and (Get-Service -Name $context.Plan.apiService).Status -eq 'Running') {
        Stop-Service -Name $context.Plan.apiService -Force -ErrorAction Stop
      }
      $ownerPath = Join-Path $context.DataRoot 'secrets\owner-password'
      if (Test-Path -LiteralPath $ownerPath -PathType Leaf) {
        if (!$ownerPassword) { throw 'The current PostgreSQL credential was not retained for rollback.' }
        $env:PGPASSWORD = $ownerPassword
        $psqlCommon = @('-X','-w','-h','127.0.0.1','-p',[string]$context.Settings.DatabasePort,'-U','hrpro_owner','-v','ON_ERROR_STOP=1')
        if ($stageDatabaseRenamed) {
          Invoke-HostPsql $context.Psql $psqlCommon 'postgres' "SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname='hrpro' AND pid<>pg_backend_pid()"
          Invoke-HostPsql $context.Psql $psqlCommon 'postgres' "ALTER DATABASE hrpro RENAME TO $stageDatabase"
        }
        Invoke-HostPsql $context.Psql $psqlCommon 'postgres' "ALTER DATABASE $oldDatabase RENAME TO hrpro"
      } else { throw 'Current database credential is unavailable for rollback.' }
    } catch { $rollbackFailures += 'The previous database could not be renamed back; keep the encrypted checkpoint and preserve all files.' }
  }
  if ($filesChanged) {
    foreach ($destination in $oldFiles.Keys) {
      try {
        $temporary = "$destination.rollback-$([Guid]::NewGuid().ToString('N'))"
        Write-HostRestoreTempFile -Path $temporary -Bytes ([byte[]]$oldFiles[$destination]) `
          -Acl $oldAcls[$destination] -AttemptFiles $attemptTemporaryFiles
        [IO.File]::Replace($temporary,$destination,$null)
      } catch { $rollbackFailures += "A previous host file could not be restored: $destination" }
    }
  }
  if ($apiWasRunning) {
    try {
      if ((Get-Service -Name $context.Plan.apiService -ErrorAction Stop).Status -ne 'Running') {
        Start-Service -Name $context.Plan.apiService -ErrorAction Stop
      }
    } catch { $rollbackFailures += 'The previously running API service did not restart.' }
  }
  if ($rollbackFailures.Count -eq 0 -and $stageDatabaseCreated) {
    try {
      $env:PGPASSWORD = $ownerPassword
      $psqlCommon = @('-X','-w','-h','127.0.0.1','-p',[string]$context.Settings.DatabasePort,'-U','hrpro_owner','-v','ON_ERROR_STOP=1')
      Invoke-HostPsql $context.Psql $psqlCommon 'postgres' "DROP DATABASE IF EXISTS $stageDatabase"
    } catch { $rollbackFailures += "Attempt-owned staging database '$stageDatabase' could not be removed." }
  }
  $rollbackMessage = if ($rollbackFailures.Count -eq 0) {
    'The prior database and host files were preserved or restored.'
  } else { 'Rollback needs administrator attention: ' + ($rollbackFailures -join ' ') }
  $checkpointMessage = if ($rollbackBackup) { " Encrypted pre-restore checkpoint: $rollbackBackup." } else { '' }
  $stagingMessage = if ($stageDatabaseCreated -and $rollbackFailures.Count -gt 0) {
    " Preserve attempt-owned candidate database '$stageDatabase' (it may currently be named 'hrpro') and any previous database named '$oldDatabase' for administrator recovery."
  } else { '' }
  throw "Host restore failed. $rollbackMessage$checkpointMessage$stagingMessage Failure category: $($restoreFailure.Exception.GetType().Name)."
} finally {
  Remove-Item Env:PGPASSWORD -ErrorAction SilentlyContinue
  if ($null -ne $ownerPasswordChars) { [Array]::Clear($ownerPasswordChars,0,$ownerPasswordChars.Length) }
  if ($null -ne $ownerPassword) {
    Remove-Variable ownerPassword -ErrorAction SilentlyContinue
  }
  foreach ($temporary in $attemptTemporaryFiles) {
    if (Test-Path -LiteralPath $temporary -PathType Leaf) {
      try { Remove-Item -LiteralPath $temporary -Force -ErrorAction Stop }
      catch { Write-Warning "Attempt-created restore temporary file remains at '$temporary'; restrict access and preserve it for administrator cleanup." }
    }
  }
  if (Test-Path -LiteralPath $work -PathType Container) {
    try { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction Stop }
    catch { Write-Warning "Protected temporary restore staging remains at '$work'; restrict access and preserve it for administrator cleanup." }
  }
}
