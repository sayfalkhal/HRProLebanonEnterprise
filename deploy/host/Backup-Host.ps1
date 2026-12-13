[CmdletBinding(SupportsShouldProcess)]
param(
  [Parameter(Mandatory)][string]$InstallRoot,
  [Parameter(Mandatory)][string]$DataRoot,
  [Parameter(Mandatory)][string]$BackupDirectory,
  [ValidatePattern('^[A-Za-z0-9][A-Za-z0-9._-]{0,99}\.hrpbak$')][string]$BackupName = ('HRProHost-{0:yyyyMMdd-HHmmss}-{1}.hrpbak' -f [DateTime]::UtcNow,[Guid]::NewGuid().ToString('N').Substring(0,8))
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'HostBackup.Common.ps1')

Assert-HostBackupAdmin
$context = Get-HostBackupContext -InstallRoot $InstallRoot -DataRoot $DataRoot
$backupRoot = (Get-PhysicalHostPath $BackupDirectory).TrimEnd('\')
Assert-LocalNtfsPath $backupRoot
Assert-BackupTargetsSeparate -BackupDirectory $backupRoot -InstallRoot $context.InstallRoot -DataRoot $context.DataRoot
$finalPath = Join-Path $backupRoot $BackupName
if (Test-Path -LiteralPath $finalPath) { throw "Backup already exists; no existing backup was overwritten: $finalPath" }
$databaseService = Get-Service -Name $context.Plan.databaseService -ErrorAction Stop
if ($databaseService.Status -ne 'Running') { throw 'Start the existing PostgreSQL service before creating a host backup.' }
foreach ($required in @($context.PgDump,$context.PgDumpAll,$context.PgRestore,$context.Psql,
    $context.Plan.apiSettings.DatabasePasswordFile,$context.Plan.apiSettings.FieldEncryptionKeyFile,
    $context.Plan.apiSettings.TlsCertificate,$context.Plan.apiSettings.TlsPrivateKey,
    (Join-Path $context.DataRoot 'secrets\owner-password'))) {
  Assert-NoReparsePointPath $required
  if (!(Test-Path -LiteralPath $required -PathType Leaf)) { throw "Required backup input is missing: $required" }
}
if (!$PSCmdlet.ShouldProcess($finalPath,'Create an encrypted same-host HR Pro backup')) { return }
Confirm-HostBackupReauthentication 'backup'
if (!(Test-Path -LiteralPath $backupRoot -PathType Container)) {
  New-Item -ItemType Directory -Path $backupRoot | Out-Null
}
Assert-NoReparsePointTree $backupRoot
Set-HostBackupAcl -Path $backupRoot -Recursive

$work = Join-Path $backupRoot ('.hrpro-backup-work-' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $work | Out-Null
Set-HostBackupAcl -Path $work -Recursive
$plainRoot = Join-Path $work 'plain'
$hostRoot = Join-Path $plainRoot 'host'
$databaseRoot = Join-Path $plainRoot 'database'
New-Item -ItemType Directory -Path $hostRoot,$databaseRoot | Out-Null
Set-HostBackupAcl -Path $plainRoot -Recursive
$plainZip = Join-Path $work 'payload.zip'
$encryptedTemporary = Join-Path $work 'container.partial'
$ownerPassword = $null
$ownerPasswordChars = $null
try {
  $ownerPasswordChars = [IO.File]::ReadAllText((Join-Path $context.DataRoot 'secrets\owner-password')).Trim().ToCharArray()
  if ((-join $ownerPasswordChars) -notmatch '^[A-F0-9]{64}$') { throw 'The PostgreSQL owner credential is invalid; no backup was created.' }
  $ownerPassword = -join $ownerPasswordChars
  $env:PGPASSWORD = $ownerPassword
  $common = @('-X','-w','-h','127.0.0.1','-p',[string]$context.Settings.DatabasePort,'-U','hrpro_owner')
  Invoke-HostChecked $context.PgDump ($common + @('--format=custom','--no-password','--file',(Join-Path $databaseRoot 'hrpro.dump'),'hrpro'))
  Invoke-HostChecked $context.PgDumpAll @('-w','-h','127.0.0.1','-p',[string]$context.Settings.DatabasePort,
    '-U','hrpro_owner','--globals-only','--no-password','--file',(Join-Path $databaseRoot 'globals.sql'))
  $sourceFiles = [ordered]@{
    'api.json'=$context.SettingsPath
    'hrpro-host-install.marker'=$context.MarkerPath
    'tls\certificate.pem'=$context.Plan.apiSettings.TlsCertificate
    'tls\private-key.pem'=$context.Plan.apiSettings.TlsPrivateKey
    'secrets\api-password'=$context.Plan.apiSettings.DatabasePasswordFile
    'secrets\field-encryption-key'=$context.Plan.apiSettings.FieldEncryptionKeyFile
    'secrets\owner-password'=(Join-Path $context.DataRoot 'secrets\owner-password')
  }
  foreach ($relative in $sourceFiles.Keys) {
    $destination = Join-Path $hostRoot $relative
    New-Item -ItemType Directory -Path (Split-Path -Parent $destination) -Force | Out-Null
    [IO.File]::Copy([string]$sourceFiles[$relative],$destination,$false)
  }
  $members = @()
  foreach ($file in @(Get-ChildItem -LiteralPath $plainRoot -File -Recurse | Sort-Object FullName)) {
    $relative = $file.FullName.Substring($plainRoot.Length + 1).Replace('\','/')
    $members += [ordered]@{path=$relative;length=[long]$file.Length;sha256=(Get-FileSha256 $file.FullName)}
  }
  $manifest = [ordered]@{
    format='HRProHostBackup/1'; product='HRProLebanonEnterprise'; machineId=$context.MachineId
    mode=$context.Mode; version=$context.Version; installRoot=$context.InstallRoot; dataRoot=$context.DataRoot
    createdAtUtc=[DateTime]::UtcNow.ToString('o'); database='hrpro'; files=$members
  }
  $manifestPath = Join-Path $plainRoot 'backup-manifest.json'
  [IO.File]::WriteAllText($manifestPath,($manifest | ConvertTo-Json -Compress -Depth 8),[Text.UTF8Encoding]::new($false))
  Add-Type -AssemblyName System.IO.Compression.FileSystem
  [IO.Compression.ZipFile]::CreateFromDirectory($plainRoot,$plainZip,[IO.Compression.CompressionLevel]::Optimal,$false)
  Write-EncryptedHostBackup -PlainZip $plainZip -EncryptedFile $encryptedTemporary -Context $context
  Set-HostBackupAcl -Path $encryptedTemporary
  [IO.File]::Move($encryptedTemporary,$finalPath)
  Write-Output $finalPath
} finally {
  Remove-Item Env:PGPASSWORD -ErrorAction SilentlyContinue
  if ($null -ne $ownerPasswordChars) { [Array]::Clear($ownerPasswordChars,0,$ownerPasswordChars.Length) }
  if ($null -ne $ownerPassword) {
    Remove-Variable ownerPassword -ErrorAction SilentlyContinue
  }
  if (Test-Path -LiteralPath $work -PathType Container) {
    try { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction Stop }
    catch { Write-Warning "Protected temporary backup staging remains at '$work'; restrict access and preserve it for administrator cleanup." }
  }
}
