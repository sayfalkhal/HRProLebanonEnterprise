[CmdletBinding(SupportsShouldProcess)]
param([Parameter(Mandatory)][string]$InstallRoot)
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path -LiteralPath $InstallRoot).Path
$sc = Join-Path $env:SystemRoot 'System32\sc.exe'
$expected = [ordered]@{
  'HRProLebanon.Api' = (Join-Path $root 'HRProLebanon.HostService.exe')
  'HRProLebanon.Database' = (Join-Path $root 'postgres\bin\pg_ctl.exe')
}
$matched = @()
foreach ($name in $expected.Keys) {
  $service = Get-CimInstance -ClassName Win32_Service -Filter "Name='$name'"
  if ($service) {
    $quoted = '^\s*"' + [regex]::Escape($expected[$name]) + '"(?:\s|$)'
    $bare = '^\s*' + [regex]::Escape($expected[$name]) + '(?:\s|$)'
    if ($service.PathName -notmatch $quoted -and $service.PathName -notmatch $bare) {
      throw "Service $name belongs to a different installation."
    }
    $matched += $name
  }
}
foreach ($name in $matched) {
  if ($PSCmdlet.ShouldProcess($name,'Stop and remove the application service')) {
    Stop-Service -Name $name
    & $sc delete $name
    if ($LASTEXITCODE) { throw "Could not remove service $name." }
  }
}
'Database, isolated credentials and attachments remain in the selected data folder.'
