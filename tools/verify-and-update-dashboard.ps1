[CmdletBinding()]
param(
  [Parameter(Mandatory)][string]$Flutter,
  [Parameter(Mandatory)][string]$Dart,
  [switch]$BuildWindows
)
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..')).Path
$flutterPath = (Resolve-Path -LiteralPath $Flutter).Path
$dartPath = (Resolve-Path -LiteralPath $Dart).Path
. (Join-Path $PSScriptRoot 'development-environment.ps1')
$node = (Get-Command node -ErrorAction Stop).Source
$tracking = Join-Path $PSScriptRoot 'tracking.mjs'
$run = [DateTime]::UtcNow.ToString('yyyyMMddTHHmmssfffZ')
$logs = Join-Path $root ".development\verification\$run"
New-Item -ItemType Directory -Path $logs -Force | Out-Null
$envPath = Join-Path $PSScriptRoot 'development-environment.ps1'

function Update-Status([object[]]$Checks,[string]$Message,[string]$Status) {
  $path = Join-Path $logs 'last-dashboard-update.json'
  [ordered]@{checks=$Checks;log=@($Status,$Message)} |
    ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $path -Encoding utf8
  & $node $tracking update $path
  if ($LASTEXITCODE) { throw 'Dashboard update failed.' }
}
$started = @(
  ,@('Flutter Analyze','Testing','التحقق من ملفات Flutter الحالية.')
  ,@('Widget Tests','Testing','تشغيل اختبارات تطبيق Windows.')
  ,@('Unit Tests','Testing','تشغيل اختبارات Dart وFlutter.')
  ,@('Integration Tests','Testing','تشغيل اختبارات PostgreSQL وHTTP على قاعدة التطوير.')
)
if($BuildWindows){$started += ,@('Windows Build','Testing','بناء Windows Release x64.')}
Update-Status $started "بدأت دورة التحقق $run. سجلاتها في .development/verification." 'Testing'

$desktop = Start-Job -Name 'HRProDesktop' -ArgumentList $root,$envPath,$flutterPath,$logs,([bool]$BuildWindows) -ScriptBlock {
  param($Root,$EnvPath,$FlutterPath,$Logs,$Build)
  . $EnvPath
  Set-Location -LiteralPath (Join-Path $Root 'desktop')
  function Invoke-Check([string]$Check,[string]$LogFile,[string[]]$Arguments) {
    $ErrorActionPreference = 'Continue'
    & $FlutterPath @Arguments *> (Join-Path $Logs $LogFile)
    [pscustomobject]@{Check=$Check;ExitCode=$LASTEXITCODE;Log=$LogFile}
  }
  Invoke-Check 'Flutter Analyze' 'flutter-analyze.log' @('analyze','--no-pub')
  Invoke-Check 'Widget Tests' 'flutter-test.log' @('test','--no-pub','--reporter','expanded')
  if($Build) {Invoke-Check 'Windows Build' 'windows-build.log' @('build','windows','--release','--no-pub')}
}

$backend = Start-Job -Name 'HRProBackend' -ArgumentList $root,$envPath,$dartPath,$logs -ScriptBlock {
  param($Root,$EnvPath,$DartPath,$Logs)
  . $EnvPath
  Set-Location -LiteralPath (Join-Path $Root 'backend')
  $ErrorActionPreference = 'Continue'
  & (Join-Path $Root 'tools\test-backend.ps1') -Dart $DartPath *> (Join-Path $Logs 'backend-test.log')
  if ($?) {$code=$LASTEXITCODE} else {$code=1}
  [pscustomobject]@{Check='Integration Tests';ExitCode=$code;Log='backend-test.log'}
}

$observed=@{}
$failed=$false
while ($desktop.State -in @('Running','NotStarted') -or $backend.State -in @('Running','NotStarted')) {
  Wait-Job -Job $desktop,$backend -Any -Timeout 2 | Out-Null
  foreach($result in (Receive-Job -Job $desktop,$backend)) {
    if(!$result -or !$result.Check){continue}
    $observed[$result.Check]=$result
    $success=$result.ExitCode -eq 0
    $status=if($success){'Completed'}else{'Failed'}
    if(!$success){$failed=$true}
    $note="$($result.Check) · exit $($result.ExitCode) · .development/verification/$run/$($result.Log)"
    Update-Status (, @($result.Check,$status,$note)) $note $status
  }
  if ($desktop.State -in @('Running','NotStarted') -or $backend.State -in @('Running','NotStarted')) {
    Start-Sleep -Milliseconds 300
  }
}
foreach($result in (Receive-Job -Job $desktop,$backend)) { if($result -and $result.Check){$observed[$result.Check]=$result} }
$checks=@('Flutter Analyze','Widget Tests','Integration Tests')
if($BuildWindows){$checks+='Windows Build'}
$final = @()
foreach($name in $checks){
  $result=$observed[$name]
  if (!$result -or $result.ExitCode -ne 0) { $failed=$true; $status='Failed' } else { $status='Completed' }
  $note = if($result) {"آخر فحص متاح: .development/verification/$run/$($result.Log) · exit $($result.ExitCode)"} else {'لم تُرجع أداة التحقق نتيجة.'}
  $final += ,@($name,$status,$note)
}
$unitOk=$observed['Widget Tests']?.ExitCode -eq 0 -and $observed['Integration Tests']?.ExitCode -eq 0
$final += ,@('Unit Tests',$(if($unitOk){'Completed'}else{'Failed'}),"حُصرت النتيجة في الاختبارات الحالية لـDart وFlutter. السجلات في .development/verification/$run.")
Remove-Job -Job $desktop,$backend
Update-Status $final "انتهت دورة التحقق $run." $(if($failed){'Failed'}else{'Completed'})
if($failed){exit 1}
