[CmdletBinding(SupportsShouldProcess)]
param(
  [string]$PublicHost = [Net.Dns]::GetHostName(),
  [ValidateSet('Lan','Standalone')][string]$Mode = 'Lan',
  [ValidateRange(1024,65535)][int]$HttpsPort = 8788,
  [ValidateRange(1024,65535)][int]$DatabasePort = 55472,
  [string]$InstallRoot = 'E:\HR Pro Lebanon Host',
  [string]$DataRoot = 'E:\HR Pro Lebanon Data',
  [Parameter(Mandatory)][string]$CertificateFile,
  [Parameter(Mandatory)][string]$PrivateKeyFile
)
$ErrorActionPreference = 'Stop'
function Invoke-Checked([string]$Program,[string[]]$Arguments) {
  & $Program @Arguments
  if ($LASTEXITCODE) { throw "Failed: $([IO.Path]::GetFileName($Program)) (exit $LASTEXITCODE)" }
}
function Secret {
  $value = New-Object byte[] 32
  $rng = [Security.Cryptography.RandomNumberGenerator]::Create()
  try { $rng.GetBytes($value) } finally { $rng.Dispose() }
  [BitConverter]::ToString($value).Replace('-','')
}
function Grant([string]$Path,[string]$ServiceName,[string]$Rights) {
  Invoke-Checked $icacls @($Path,'/grant:r',"NT SERVICE\${ServiceName}:$Rights")
}

$plan = & (Join-Path $PSScriptRoot 'New-HostPlan.ps1') -PublicHost $PublicHost -Mode $Mode -HttpsPort $HttpsPort -DatabasePort $DatabasePort -InstallRoot $InstallRoot -DataRoot $DataRoot
$cert = (Resolve-Path -LiteralPath $CertificateFile).Path
$key = (Resolve-Path -LiteralPath $PrivateKeyFile).Path
$bin = Join-Path $plan.installDirectory 'postgres\bin'
$psql = Join-Path $bin 'psql.exe'
$pgctl = Join-Path $bin 'pg_ctl.exe'
$initdb = Join-Path $bin 'initdb.exe'
$sc = Join-Path $env:SystemRoot 'System32\sc.exe'
$icacls = Join-Path $env:SystemRoot 'System32\icacls.exe'
$hostService = Join-Path $plan.installDirectory 'HRProLebanon.HostService.exe'
$grantSql = Join-Path $PSScriptRoot 'grant-runtime-role.sql'
$migrations = @(Get-ChildItem -LiteralPath (Join-Path $plan.installDirectory 'migrations') -File -Filter '*.sql' | Sort-Object Name)
if (!$migrations) { throw 'The host bundle is missing database migrations.' }
foreach ($migration in $migrations) {
  if ($migration.Name -cnotmatch '^\d{3}_[a-z_]+\.sql$') { throw "Invalid migration name: $($migration.Name)" }
}
foreach ($file in @($cert,$key,$psql,$pgctl,$initdb,$hostService,$grantSql,$plan.apiSettings.ApiProgram)) {
  if (!(Test-Path -LiteralPath $file -PathType Leaf)) { throw "Installer input is missing: $file" }
}
$drive = Get-Volume -DriveLetter $plan.dataDirectory.Substring(0,1)
if ($drive.FileSystem -ne 'NTFS') { throw 'Host data and credentials require a local NTFS volume.' }
if ((Test-Path -LiteralPath $plan.dataDirectory) -or (Get-Service -Name $plan.databaseService,$plan.apiService -ErrorAction SilentlyContinue)) {
  throw 'An existing HR Pro host was detected. Use a verified upgrade and recovery workflow.'
}
if (Get-NetTCPConnection -LocalPort $HttpsPort,$DatabasePort -State Listen -ErrorAction SilentlyContinue) {
  throw 'At least one of the requested ports is in use.'
}
if (!$PSCmdlet.ShouldProcess($plan.publicOrigin,'Initialize PostgreSQL and register the HR Pro Windows services')) { return }
$principal = [Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
if (!$principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
  throw 'Run the Host installer as a local Windows administrator.'
}

$administrator = (Read-Host 'First administrator username').Trim()
$companyAr = (Read-Host 'Company name in Arabic').Trim()
$companyEn = (Read-Host 'Company name in English').Trim()
$companyFr = (Read-Host 'Company name in French').Trim()
$adminSecret = Read-Host 'First administrator password (at least 14 characters)' -AsSecureString
if ($administrator -notmatch '^[a-z0-9][a-z0-9._@-]{0,79}$' -or $adminSecret.Length -lt 14 -or
    !$companyAr -or !$companyEn -or !$companyFr -or $companyAr.Length -gt 160 -or
    $companyEn.Length -gt 160 -or $companyFr.Length -gt 160) {
  $adminSecret.Dispose()
  throw 'Invalid first administrator or company details.'
}
$utf8 = [Text.UTF8Encoding]::new($false)
$tls = Join-Path $plan.dataDirectory 'tls'
$secrets = Join-Path $plan.dataDirectory 'secrets'
$ownerKey = Join-Path $secrets 'owner-password'
$settings = Join-Path $plan.dataDirectory 'api.json'
$registered = @()
New-Item -ItemType Directory -Path $plan.dataDirectory | Out-Null
try {
  Invoke-Checked $icacls @($plan.dataDirectory,'/inheritance:r','/grant:r','*S-1-5-18:(OI)(CI)F','*S-1-5-32-544:(OI)(CI)F')
  New-Item -ItemType Directory -Path $tls,$secrets | Out-Null
  [IO.File]::WriteAllText($ownerKey,(Secret),$utf8)
  [IO.File]::WriteAllText($plan.apiSettings.DatabasePasswordFile,(Secret),$utf8)
  [IO.File]::WriteAllText($plan.apiSettings.FieldEncryptionKeyFile,[Convert]::ToBase64String([Security.Cryptography.RandomNumberGenerator]::GetBytes(32)),$utf8)
  [IO.File]::WriteAllText($settings,($plan.apiSettings | ConvertTo-Json),$utf8)
  Copy-Item -LiteralPath $cert -Destination $plan.apiSettings.TlsCertificate
  Copy-Item -LiteralPath $key -Destination $plan.apiSettings.TlsPrivateKey
  Invoke-Checked $hostService @('--check',$settings)
  Invoke-Checked $initdb @('-D',$plan.databaseDirectory,'-U','hrpro_owner','-A','scram-sha-256','--pwfile',$ownerKey,'--encoding=UTF8','--locale=C')
  Add-Content -LiteralPath (Join-Path $plan.databaseDirectory 'postgresql.conf') -Encoding Ascii -Value @(
    "listen_addresses = '127.0.0.1'",
    "port = $DatabasePort"
  )
  Invoke-Checked $pgctl @('register','-N',$plan.databaseService,'-D',$plan.databaseDirectory,'-S','demand')
  $registered += $plan.databaseService
  Invoke-Checked $sc @('config',$plan.databaseService,'obj=',"NT SERVICE\$($plan.databaseService)")
  Grant $plan.dataDirectory $plan.databaseService 'RX'
  Grant $plan.databaseDirectory $plan.databaseService '(OI)(CI)M'
  Start-Service -Name $plan.databaseService

  $env:PGPASSWORD = [IO.File]::ReadAllText($ownerKey)
  $common = @('-X','-w','-h','127.0.0.1','-p',"$DatabasePort",'-U','hrpro_owner','-v','ON_ERROR_STOP=1')
  Invoke-Checked $psql ($common + @('-d','postgres','-c','CREATE DATABASE hrpro'))
  Invoke-Checked $psql ($common + @('-d','hrpro','-c','CREATE TABLE public.hr_schema_migration(version text PRIMARY KEY, sha256 text NOT NULL, applied_at timestamptz NOT NULL DEFAULT now()); REVOKE ALL ON public.hr_schema_migration FROM PUBLIC;'))
  foreach ($migration in $migrations) {
    $hash = (Get-FileHash -LiteralPath $migration.FullName -Algorithm SHA256).Hash
    Invoke-Checked $psql ($common + @('-d','hrpro','--single-transaction','-f',$migration.FullName,'-c',"INSERT INTO public.hr_schema_migration(version,sha256) VALUES ('$($migration.Name)','$hash');"))
  }
  $env:HRPRO_DB_HOST = '127.0.0.1'
  $env:HRPRO_DB_PORT = "$DatabasePort"
  $env:HRPRO_DB_NAME = 'hrpro'
  $env:HRPRO_DB_USER = 'hrpro_owner'
  $env:HRPRO_DB_PASSWORD = $env:PGPASSWORD
  $previousEncoding = $OutputEncoding
  $OutputEncoding = $utf8
  $adminBuffer = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($adminSecret)
  try {
    [ordered]@{
      username=$administrator
      password=[Runtime.InteropServices.Marshal]::PtrToStringBSTR($adminBuffer)
      name_ar=$companyAr
      name_en=$companyEn
      name_fr=$companyFr
    } | ConvertTo-Json -Compress | & $plan.apiSettings.ApiProgram --bootstrap-admin
    if ($LASTEXITCODE) { throw 'Could not enrol the first administrator.' }
  } finally {
    [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($adminBuffer)
    $OutputEncoding = $previousEncoding
    Remove-Item Env:HRPRO_DB_HOST,Env:HRPRO_DB_PORT,Env:HRPRO_DB_NAME,Env:HRPRO_DB_USER,Env:HRPRO_DB_PASSWORD -ErrorAction SilentlyContinue
  }
  $apiPassword = [IO.File]::ReadAllText($plan.apiSettings.DatabasePasswordFile)
  if ($apiPassword -cnotmatch '^[A-F0-9]{64}$') { throw 'Invalid generated database credential.' }
  "CREATE ROLE hrpro_api LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOINHERIT NOBYPASSRLS PASSWORD '$apiPassword';" |
    & $psql @common -d hrpro -q
  if ($LASTEXITCODE) { throw 'Could not create the API database role.' }
  Invoke-Checked $psql ($common + @('-d','hrpro','-q','-f',$grantSql))

  $binaryPath = '"' + $hostService + '" --settings "' + $settings + '"'
  New-Service -Name $plan.apiService -BinaryPathName $binaryPath -DisplayName 'HR Pro Lebanon API' -StartupType Manual -DependsOn $plan.databaseService | Out-Null
  $registered += $plan.apiService
  Invoke-Checked $sc @('config',$plan.apiService,'obj=',"NT SERVICE\$($plan.apiService)")
  Grant $plan.dataDirectory $plan.apiService 'RX'
  Grant $settings $plan.apiService 'R'
  Grant $secrets $plan.apiService 'RX'
  Grant $plan.apiSettings.DatabasePasswordFile $plan.apiService 'R'
  Grant $plan.apiSettings.FieldEncryptionKeyFile $plan.apiService 'R'
  Grant $tls $plan.apiService '(OI)(CI)RX'
  if (![Diagnostics.EventLog]::SourceExists('HRProLebanon.Api')) {
    New-EventLog -LogName Application -Source 'HRProLebanon.Api'
  }
  Start-Service -Name $plan.apiService
  Set-Service -Name $plan.databaseService -StartupType Automatic
  Set-Service -Name $plan.apiService -StartupType Automatic
  Write-Output "Advertised client URL: $($plan.publicOrigin)"
} catch {
  foreach ($service in ($registered | Sort-Object)) {
    Stop-Service -Name $service -ErrorAction SilentlyContinue
  }
  throw
} finally {
  $adminSecret.Dispose()
  Remove-Item Env:PGPASSWORD -ErrorAction SilentlyContinue
}
