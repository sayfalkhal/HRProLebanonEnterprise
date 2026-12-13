[CmdletBinding()]
param([string]$Dart = 'dart')
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
$root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$env:HRPRO_DB_PASSWORD = [IO.File]::ReadAllText((Join-Path $root '.development\postgres\api-password'))
$env:HRPRO_FIELD_ENCRYPTION_KEY = [IO.File]::ReadAllText((Join-Path $root '.development\postgres\field-key')).Trim()
$env:HRPRO_MODE = 'development'
$env:HRPRO_BIND = '127.0.0.1'
$env:HRPRO_PORT = '8788'
$env:HRPRO_DB_HOST = '127.0.0.1'
$env:HRPRO_DB_PORT = '55472'
$env:HRPRO_DB_NAME = 'hrpro_development'
$env:HRPRO_DB_USER = 'hr_dev_api'
Push-Location -LiteralPath (Join-Path $root 'backend')
try {
  & $Dart run bin/server.dart
} finally {
  Pop-Location
  Remove-Item Env:HRPRO_DB_PASSWORD -ErrorAction SilentlyContinue
  Remove-Item Env:HRPRO_FIELD_ENCRYPTION_KEY -ErrorAction SilentlyContinue
}
