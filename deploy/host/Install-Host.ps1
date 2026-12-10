[CmdletBinding(SupportsShouldProcess)]
param(
  [string]$PublicHost = [Net.Dns]::GetHostName(),
  [ValidateSet('Lan','Standalone')][string]$Mode = 'Lan',
  [ValidatePattern('^\d+\.\d+\.\d+$')][string]$InstallerVersion = '0.1.0',
  [ValidateRange(1024,65535)][int]$HttpsPort = 8788,
  [ValidateRange(1024,65535)][int]$DatabasePort = 55472,
  [string]$InstallRoot = 'E:\HR Pro Lebanon Host',
  [string]$DataRoot = 'E:\HR Pro Lebanon Data',
  [Parameter(Mandatory)][string]$CertificateFile,
  [Parameter(Mandatory)][string]$PrivateKeyFile
)
$ErrorActionPreference = 'Stop'
$supportedReleaseVersions = @('0.1.0')
if ($InstallerVersion -notin $supportedReleaseVersions) {
  throw "Unsupported installer package version '$InstallerVersion'. No host files, services, data, configuration, or secrets were changed."
}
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
function Get-InstallerText([string]$Key) {
  $messages = @{
    en = @{
      adminPrompt = 'First administrator username'
      passwordPrompt = 'First administrator password (at least 14 characters)'
      companyArPrompt = 'Company name in Arabic'
      companyEnPrompt = 'Company name in English'
      companyFrPrompt = 'Company name in French'
      usernameInvalid = 'Administrator username must be 1 to 80 ASCII lowercase letters, digits, dots, underscores, @ signs, or hyphens, and start with a letter or digit.'
      passwordShort = 'Administrator password must contain at least 14 characters.'
      companyNamesInvalid = 'Enter Arabic, English, and French company names. Each name must contain 1 to 160 characters.'
    }
    fr = @{
      adminPrompt = 'Nom du premier administrateur'
      passwordPrompt = 'Mot de passe du premier administrateur (14 caractères minimum)'
      companyArPrompt = 'Nom de l’entreprise en arabe'
      companyEnPrompt = 'Nom de l’entreprise en anglais'
      companyFrPrompt = 'Nom de l’entreprise en français'
      usernameInvalid = 'Le nom d’administrateur doit contenir de 1 à 80 caractères : lettres minuscules ASCII, chiffres, point, souligné, @ ou tiret. Il doit commencer par une lettre ou un chiffre.'
      passwordShort = 'Le mot de passe administrateur doit contenir au moins 14 caractères.'
      companyNamesInvalid = 'Saisissez les noms de l’entreprise en arabe, anglais et français. Chaque nom doit contenir de 1 à 160 caractères.'
    }
    ar = @{
      adminPrompt = 'اسم المستخدم للمسؤول الأول'
      passwordPrompt = 'كلمة مرور المسؤول الأول (14 حرفاً على الأقل)'
      companyArPrompt = 'اسم الشركة بالعربية'
      companyEnPrompt = 'اسم الشركة بالإنجليزية'
      companyFrPrompt = 'اسم الشركة بالفرنسية'
      usernameInvalid = 'يجب أن يتكون اسم المسؤول من 1 إلى 80 حرفاً لاتينياً صغيراً أو رقماً أو نقطة أو شرطة سفلية أو @ أو شرطة، وأن يبدأ بحرف أو رقم.'
      passwordShort = 'يجب أن تتكون كلمة مرور المسؤول من 14 حرفاً على الأقل.'
      companyNamesInvalid = 'أدخل أسماء الشركة بالعربية والإنجليزية والفرنسية. يجب أن يتكون كل اسم من 1 إلى 160 حرفاً.'
    }
  }
  $language = [Globalization.CultureInfo]::CurrentUICulture.TwoLetterISOLanguageName
  if (!$messages.ContainsKey($language)) { $language = 'en' }
  return $messages[$language][$Key]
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
$versionMarker = Join-Path $plan.installDirectory 'hrpro-host-install.marker'
$grantSql = Join-Path $PSScriptRoot 'grant-runtime-role.sql'
$migrations = @(Get-ChildItem -LiteralPath (Join-Path $plan.installDirectory 'migrations') -File -Filter '*.sql' | Sort-Object Name)
if (!$migrations) { throw 'The host bundle is missing database migrations.' }
foreach ($migration in $migrations) {
  if ($migration.Name -cnotmatch '^\d{3}_[a-z_]+\.sql$') { throw "Invalid migration name: $($migration.Name)" }
}
foreach ($file in @($cert,$key,$psql,$pgctl,$initdb,$hostService,$grantSql,$plan.apiSettings.ApiProgram)) {
  if (!(Test-Path -LiteralPath $file -PathType Leaf)) { throw "Installer input is missing: $file" }
}

if (Test-Path -LiteralPath $versionMarker -PathType Leaf) {
  try {
    $marker = [IO.File]::ReadAllText($versionMarker).Trim()
  } catch {
    throw "The existing HR Pro version marker at '$versionMarker' could not be read. No files, services, data, configuration, or secrets were changed. Preserve the existing data folder and request recovery guidance."
  }
  if ($marker -match '^HRProLebanonEnterprise\|(Lan|Standalone)\|(\d+\.\d+\.\d+)$') {
    $existingVersion = $Matches[2]
    if ($existingVersion -in $supportedReleaseVersions) {
      throw "Recognized HR Pro version '$existingVersion' at '$($plan.installDirectory)'. This package has no reviewed backup, migration, and restore workflow, so upgrade is not available. No files, services, data, configuration, or secrets were changed. Preserve the existing data folder and use the verified upgrade workflow when available."
    }
    throw "Unsupported HR Pro version '$existingVersion' at '$($plan.installDirectory)'. No files, services, data, configuration, or secrets were changed. Preserve the existing data folder and use the verified recovery workflow."
  }
  throw "The HR Pro installation marker at '$versionMarker' is unreadable or unsupported. No files, services, data, configuration, or secrets were changed. Preserve the existing data folder and request recovery guidance."
}
if (Test-Path -LiteralPath $plan.dataDirectory) {
  throw "Existing host data was found at '$($plan.dataDirectory)'. No files, services, data, configuration, or secrets were changed. This source package has no reviewed upgrade or restore workflow; preserve the folder and do not reinstall over it."
}
$existingServices = @(Get-Service -Name $plan.databaseService,$plan.apiService -ErrorAction SilentlyContinue)
if ($existingServices.Count -gt 0) {
  $serviceNames = ($existingServices | ForEach-Object Name) -join ', '
  throw "Existing HR Pro service registrations were found ($serviceNames). No files, services, data, configuration, or secrets were changed. Use the verified upgrade and recovery workflow."
}

$drive = Get-Volume -DriveLetter $plan.dataDirectory.Substring(0,1)
if ($drive.FileSystem -ne 'NTFS') { throw 'Host data and credentials require a local NTFS volume.' }
if (Get-NetTCPConnection -LocalPort $HttpsPort,$DatabasePort -State Listen -ErrorAction SilentlyContinue) {
  throw 'At least one of the requested ports is in use.'
}
if (!$PSCmdlet.ShouldProcess($plan.publicOrigin,'Initialize PostgreSQL and register the HR Pro Windows services')) { return }
$principal = [Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
if (!$principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
  throw 'Run the Host installer as a local Windows administrator.'
}

$administrator = (Read-Host (Get-InstallerText 'adminPrompt')).Trim()
$companyAr = (Read-Host (Get-InstallerText 'companyArPrompt')).Trim()
$companyEn = (Read-Host (Get-InstallerText 'companyEnPrompt')).Trim()
$companyFr = (Read-Host (Get-InstallerText 'companyFrPrompt')).Trim()
$adminSecret = Read-Host (Get-InstallerText 'passwordPrompt') -AsSecureString
$inputErrors = @()
if ($administrator -notmatch '^[a-z0-9][a-z0-9._@-]{0,79}$') {
  $inputErrors += Get-InstallerText 'usernameInvalid'
}
if ($adminSecret.Length -lt 14) {
  $inputErrors += Get-InstallerText 'passwordShort'
}
if (!$companyAr -or !$companyEn -or !$companyFr -or $companyAr.Length -gt 160 -or
    $companyEn.Length -gt 160 -or $companyFr.Length -gt 160) {
  $inputErrors += Get-InstallerText 'companyNamesInvalid'
}
if ($inputErrors.Count -gt 0) {
  $adminSecret.Dispose()
  throw ($inputErrors -join [Environment]::NewLine)
}
$utf8 = [Text.UTF8Encoding]::new($false)
$tls = Join-Path $plan.dataDirectory 'tls'
$secrets = Join-Path $plan.dataDirectory 'secrets'
$ownerKey = Join-Path $secrets 'owner-password'
$settings = Join-Path $plan.dataDirectory 'api.json'
$registered = @()
$eventSourceCreated = $false
$dataDirectoryCreated = $false
try {
  New-Item -ItemType Directory -Path $plan.dataDirectory | Out-Null
  $dataDirectoryCreated = $true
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
  # Create the least-privileged runtime role before migrations so migration
  # grants guarded by pg_roles can apply on a fresh installation.
  $apiPassword = [IO.File]::ReadAllText($plan.apiSettings.DatabasePasswordFile)
  if ($apiPassword -cnotmatch '^[A-F0-9]{64}$') { throw 'Invalid generated database credential.' }
  "CREATE ROLE hrpro_api LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOINHERIT NOBYPASSRLS PASSWORD '$apiPassword';" |
    & $psql @common -d hrpro -q
  if ($LASTEXITCODE) { throw 'Could not create the API database role.' }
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
    $eventSourceCreated = $true
  }
  Start-Service -Name $plan.apiService
  Set-Service -Name $plan.databaseService -StartupType Automatic
  Set-Service -Name $plan.apiService -StartupType Automatic
  $markerStream = [IO.File]::Open($versionMarker,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
  try {
    $markerBytes = $utf8.GetBytes("HRProLebanonEnterprise|$Mode|$InstallerVersion`r`n")
    $markerStream.Write($markerBytes,0,$markerBytes.Length)
  } finally {
    $markerStream.Dispose()
  }
  Write-Output "Advertised client URL: $($plan.publicOrigin)"
} catch {
  $installationFailure = $_
  $cleanupFailures = @()
  for ($index = $registered.Count - 1; $index -ge 0; $index--) {
    $service = $registered[$index]
    try {
      if (Get-Service -Name $service -ErrorAction SilentlyContinue) {
        Stop-Service -Name $service -Force -ErrorAction Stop
        & $sc delete $service
        if ($LASTEXITCODE) { throw "Could not remove newly registered service $service." }
      }
    } catch {
      $cleanupFailures += "Service $service could not be fully removed."
    }
  }
  if ($eventSourceCreated) {
    try {
      [Diagnostics.EventLog]::DeleteEventSource('HRProLebanon.Api')
    } catch {
      $cleanupFailures += 'The Event Log source created by this attempt could not be removed.'
    }
  }
  $recoveryNote = Join-Path $plan.dataDirectory 'HRProLebanon-install-recovery.txt'
  if ($dataDirectoryCreated -and (Test-Path -LiteralPath $plan.dataDirectory -PathType Container)) {
    $serviceStatus = if ($cleanupFailures.Count -eq 0) {
      'New service registrations were stopped and removed; the Event Log source created by this attempt was removed.'
    } else {
      'Some cleanup may be incomplete: ' + ($cleanupFailures -join ' ')
    }
    $note = @(
      'HR Pro Host installation did not complete.'
      "Package version: $InstallerVersion"
      "Mode: $Mode"
      "Install folder: $($plan.installDirectory)"
      "Data folder: $($plan.dataDirectory)"
      $serviceStatus
      'Database files, configuration, TLS files, generated credentials, and encryption keys were preserved. No automatic rollback or backup was performed.'
      'Do not delete this folder or rerun the installer over it. This installer made no backup. An administrator must secure a versioned backup and a verified restore plan before attempting recovery; inspect the setup log and service registrations.'
    ) -join [Environment]::NewLine
    try {
      $stream = [IO.File]::Open($recoveryNote,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
      try {
        $noteBytes = $utf8.GetBytes($note + [Environment]::NewLine)
        $stream.Write($noteBytes,0,$noteBytes.Length)
      } finally {
        $stream.Dispose()
      }
    } catch {
      $cleanupFailures += 'The recovery instruction file could not be created; preserve the data folder and setup log.'
    }
  }
  $cleanupSummary = if ($cleanupFailures.Count -eq 0) {
    'Newly registered services were stopped and removed where possible.'
  } else {
    'Cleanup needs administrator review: ' + ($cleanupFailures -join ' ')
  }
  throw "Host installation failed. $cleanupSummary No database, configuration, TLS, generated credentials, or encryption key data was deleted. Preserve '$($plan.dataDirectory)' and the setup log; if available, read '$recoveryNote'. Do not delete or reinstall over this folder until an administrator has secured a backup and approved a recovery plan. Failure category: $($installationFailure.Exception.GetType().Name)."
} finally {
  $adminSecret.Dispose()
  Remove-Item Env:PGPASSWORD -ErrorAction SilentlyContinue
}

