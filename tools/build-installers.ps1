[CmdletBinding()]
param(
  [Parameter(Mandatory)][string]$Compiler,
  [Parameter(Mandatory)][string]$PostgresSource,
  [Parameter(Mandatory)][string]$ServiceSource,
  [Parameter(Mandatory)][string]$ApiProgram,
  [Parameter(Mandatory)][string]$ClientSource,
  [Parameter(Mandatory)][string]$VcRuntimeDirectory
)
$ErrorActionPreference='Stop'
$root=(Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..')).Path
$hostBundle=Join-Path $root 'artifacts\host-bundle'
$installers=Join-Path $root 'artifacts\installers'
$compilerPath=(Resolve-Path -LiteralPath $Compiler).Path
if ((Get-AuthenticodeSignature -LiteralPath $compilerPath).Status -ne 'Valid') {
  throw 'The Inno Setup compiler must have a valid signature.'
}
foreach ($name in @('bin\postgres.exe','bin\pg_ctl.exe','bin\psql.exe','bin\initdb.exe','lib','share','server_license.txt')) {
  if (!(Test-Path -LiteralPath (Join-Path $PostgresSource $name))) { throw "PostgreSQL distribution is missing $name" }
}
foreach ($name in @('postgres','migrations','provision')) {
  New-Item -ItemType Directory -Force -Path (Join-Path $hostBundle $name) | Out-Null
}
New-Item -ItemType Directory -Force -Path $installers | Out-Null
foreach ($name in @('bin','lib','share','server_license.txt','commandlinetools_3rd_party_licenses.txt')) {
  $asset=Join-Path $PostgresSource $name
  if (Test-Path -LiteralPath $asset) { Copy-Item -LiteralPath $asset -Destination (Join-Path $hostBundle 'postgres') -Recurse -Force }
}
Get-ChildItem -LiteralPath $ServiceSource -File |
  Where-Object { $_.Extension -notin @('.pdb') -and $_.Name -ne 'packages.lock.json' } |
  Copy-Item -Destination $hostBundle -Force
Copy-Item -LiteralPath $ApiProgram -Destination (Join-Path $hostBundle 'hrpro-api.exe')
Get-ChildItem -LiteralPath (Join-Path $root 'db\migrations') -File -Filter '*.sql' |
  Copy-Item -Destination (Join-Path $hostBundle 'migrations')
foreach ($name in @('Install-Host.ps1','New-HostPlan.ps1','Remove-HostServices.ps1','grant-runtime-role.sql')) {
  Copy-Item -LiteralPath (Join-Path $root "deploy\host\$name") -Destination (Join-Path $hostBundle 'provision')
}
$clientSourcePath=(Resolve-Path -LiteralPath $ClientSource).Path
$clientBundleName=(Split-Path -Leaf $clientSourcePath) + '-installer'
$clientBundle=Join-Path $root (Join-Path 'artifacts' $clientBundleName)
if (Test-Path -LiteralPath $clientBundle) {
  Remove-Item -LiteralPath $clientBundle -Recurse -Force
}
New-Item -ItemType Directory -Path $clientBundle -Force | Out-Null
Get-ChildItem -LiteralPath $clientSourcePath -Force | Copy-Item -Destination $clientBundle -Recurse -Force
foreach ($name in @('msvcp140.dll','vcruntime140.dll','vcruntime140_1.dll')) {
  $runtime = Join-Path $VcRuntimeDirectory $name
  if ((Get-AuthenticodeSignature -LiteralPath $runtime).Status -ne 'Valid') {
    throw "Microsoft runtime signature could not be verified: $name"
  }
  Copy-Item -LiteralPath $runtime -Destination $clientBundle -Force
  Copy-Item -LiteralPath $runtime -Destination (Join-Path $hostBundle 'postgres\bin') -Force
}
$clientScript=Join-Path $root 'deploy\installer\client.iss'
$hostScript=Join-Path $root 'deploy\installer\host.iss'
& $compilerPath "/DClientSource=$clientBundle" "/DArtifactDirectory=$installers" $clientScript
if ($LASTEXITCODE) { throw 'Client setup build failed.' }
& $compilerPath "/DHostSource=$hostBundle" "/DArtifactDirectory=$installers" $hostScript
if ($LASTEXITCODE) { throw 'Host setup build failed.' }
& $compilerPath '/DStandalone=1' "/DClientSource=$clientBundle" "/DHostSource=$hostBundle" "/DArtifactDirectory=$installers" $hostScript
if ($LASTEXITCODE) { throw 'Standalone setup build failed.' }
