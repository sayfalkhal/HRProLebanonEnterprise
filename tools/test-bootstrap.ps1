[CmdletBinding()]
param([string]$Dart = 'dart')
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..')).Path
& (Join-Path $PSScriptRoot 'start-dev-db.ps1')
$psql = 'C:\Program Files\PostgreSQL\17\bin\psql.exe'
$database = 'hrpro_bootstrap_' + [guid]::NewGuid().ToString('N')
$base = @('-X','-w','-h','127.0.0.1','-p','55472','-U','hr_dev_owner','-v','ON_ERROR_STOP=1')
$oldEncoding = $OutputEncoding
$OutputEncoding = [Text.UTF8Encoding]::new($false)
$env:PGPASSWORD = [IO.File]::ReadAllText((Join-Path $root '.development\postgres\owner-password'))
$env:HRPRO_DB_HOST = '127.0.0.1'
$env:HRPRO_DB_PORT = '55472'
$env:HRPRO_DB_NAME = $database
$env:HRPRO_DB_USER = 'hr_dev_owner'
$env:HRPRO_DB_PASSWORD = $env:PGPASSWORD
$created = $false
Push-Location -LiteralPath (Join-Path $root 'backend')
try {
  $PSNativeCommandUseErrorActionPreference = $true
  & $psql @base -d postgres -q -c "CREATE DATABASE $database"
  $created = $true
  Get-ChildItem -LiteralPath (Join-Path $root 'db\migrations') -File -Filter '*.sql' | Sort-Object Name | ForEach-Object {
    & $psql @base -d $database -q --single-transaction -f $_.FullName
  }
  $input = [ordered]@{
    username='synthetic_admin'
    password='Only synthetic bootstrap test phrase 314'
    name_ar='شركة اصطناعية'
    name_en='Synthetic Company'
    name_fr='Société synthétique'
  } | ConvertTo-Json -Compress
  $input | & $Dart run bin/server.dart --bootstrap-admin
  $status = & $psql @base -d $database -tA -c "SELECT count(*) FROM hr.app_user u JOIN hr.user_company_role r ON r.user_id=u.id JOIN hr.company c ON c.id=r.company_id WHERE u.username='synthetic_admin' AND u.password_hash LIKE 'argon2id-%' AND c.name_ar IS NOT NULL AND r.role_code='administrator' AND EXISTS(SELECT 1 FROM hr.company_creator cc WHERE cc.user_id=u.id) AND EXISTS(SELECT 1 FROM hr.role_permission rp WHERE rp.company_id=c.id AND rp.role_code=r.role_code AND rp.permission='company.manage')"
  if ($status -ne '1') { throw 'The expected administrator membership was not created.' }
  $PSNativeCommandUseErrorActionPreference = $false
  $input | & $Dart run bin/server.dart --bootstrap-admin 2>$null | Out-Null
  if ($LASTEXITCODE -eq 0) { throw 'Bootstrap unexpectedly accepted duplicate enrollment.' }
  'Fresh database bootstrap and duplicate rejection passed.'
} finally {
  $PSNativeCommandUseErrorActionPreference = $false
  if ($created -and $database -cmatch '^hrpro_bootstrap_[a-f0-9]{32}$') {
    & $psql @base -d postgres -q -c "DROP DATABASE $database"
  }
  Pop-Location
  $OutputEncoding = $oldEncoding
  Remove-Item Env:PGPASSWORD,Env:HRPRO_DB_HOST,Env:HRPRO_DB_PORT,Env:HRPRO_DB_NAME,Env:HRPRO_DB_USER,Env:HRPRO_DB_PASSWORD -ErrorAction SilentlyContinue
}
