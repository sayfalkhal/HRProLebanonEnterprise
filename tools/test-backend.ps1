[CmdletBinding()]
param(
  [string]$Dart = 'dart',
  [string]$PostgresBin = 'C:\Program Files\PostgreSQL\17\bin',
  [ValidateRange(1024,65535)][int]$Port = 55472,
  [string[]]$TestArguments = @()
)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
$root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
& (Join-Path $PSScriptRoot 'start-dev-db.ps1') -PostgresBin $PostgresBin -Port $Port
$local = Join-Path $root '.development\postgres'
$ownerPassword = [IO.File]::ReadAllText((Join-Path $local 'owner-password'))
$apiPassword = [IO.File]::ReadAllText((Join-Path $local 'api-password'))
$testDatabase = 'hrpro_test_' + [DateTime]::UtcNow.ToString('yyyyMMddHHmmss') + '_' + [Guid]::NewGuid().ToString('N').Substring(0,12)
if ($testDatabase -cnotmatch '^hrpro_test_[0-9]{14}_[a-f0-9]{12}$') { throw 'Unsafe temporary database name.' }
$created = $false
$psql = Join-Path $PostgresBin 'psql.exe'
$baseArgs = @('-X','-w','-h','127.0.0.1','-p',"$Port",'-U','hr_dev_owner','-v','ON_ERROR_STOP=1')
$env:PGPASSWORD = $ownerPassword
$env:HRPRO_RUN_DB_TESTS = '1'
$env:HRPRO_DB_OWNER_PASSWORD = $ownerPassword
$env:HRPRO_DB_PASSWORD = $apiPassword
$env:HRPRO_FIELD_ENCRYPTION_KEY = [IO.File]::ReadAllText((Join-Path $local 'field-key')).Trim()
$env:HRPRO_TEST_DB_NAME = $testDatabase
$env:HRPRO_TEST_DB_PORT = "$Port"
try {
  & $psql @baseArgs -d postgres -c "CREATE DATABASE $testDatabase"
  $created = $true
  & $psql @baseArgs -d $testDatabase -q -c 'CREATE TABLE public.hr_schema_migration (version text PRIMARY KEY, sha256 text NOT NULL, applied_at timestamptz NOT NULL DEFAULT now()); REVOKE ALL ON public.hr_schema_migration FROM PUBLIC;'
  $migrationDirectory = Join-Path $root 'db\migrations'
  $files = Get-ChildItem -LiteralPath $migrationDirectory -Filter '*.sql' -File | Sort-Object Name
  foreach ($file in $files) {
    if ($file.Name -cnotmatch '^\d{3}_[a-z_]+\.sql$') { throw "Invalid migration name: $($file.Name)" }
    $hash = (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash
    $recorded = & $psql @baseArgs -d $testDatabase -tA -c "SELECT sha256 FROM public.hr_schema_migration WHERE version = '$($file.Name)'"
    if ($recorded -and $recorded -ne $hash) { throw "Changed migration: $($file.Name)" }
    if (!$recorded) {
      & $psql @baseArgs -d $testDatabase -q --single-transaction -f $file.FullName -c "INSERT INTO public.hr_schema_migration(version,sha256) VALUES ('$($file.Name)','$hash')"
    }
  }
  $grantSql = [IO.File]::ReadAllText((Join-Path $root 'deploy\host\grant-runtime-role.sql'))
  $grantSql = $grantSql.Replace('DATABASE hrpro ', "DATABASE $testDatabase ").Replace('hrpro_api', 'hr_dev_api')
  & $psql @baseArgs -d $testDatabase -q -c $grantSql
  & $psql @baseArgs -d $testDatabase -q -f (Join-Path $root 'db\seed\synthetic_companies.sql')
  & $psql @baseArgs -d $testDatabase -c 'SELECT current_database(), count(*) AS migrations FROM public.hr_schema_migration;'
  Push-Location -LiteralPath (Join-Path $root 'backend')
  try {
    & $Dart test --reporter expanded @TestArguments
  } finally {
    Pop-Location
  }
} finally {
  if ($created -and $testDatabase -cmatch '^hrpro_test_[0-9]{14}_[a-f0-9]{12}$') {
    try {
      & $psql @baseArgs -d postgres -q -c "SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname = '$testDatabase' AND pid <> pg_backend_pid();"
      & $psql @baseArgs -d postgres -q -c "DROP DATABASE $testDatabase"
    } catch {
      Write-Warning "Could not remove isolated test database ${testDatabase}: $($_.Exception.Message)"
    }
  }
  Remove-Item Env:PGPASSWORD,Env:HRPRO_RUN_DB_TESTS,Env:HRPRO_DB_OWNER_PASSWORD,Env:HRPRO_DB_PASSWORD,Env:HRPRO_FIELD_ENCRYPTION_KEY,Env:HRPRO_TEST_DB_NAME,Env:HRPRO_TEST_DB_PORT -ErrorAction SilentlyContinue
}
