[CmdletBinding()]
param()
$ErrorActionPreference='Stop'
$script = Join-Path $PSScriptRoot 'New-HostPlan.ps1'
function Assert([bool]$Condition,[string]$Message) {
  if (!$Condition) { throw $Message }
}

$first = & $script -PublicHost 'Server200'
Assert ($first.publicOrigin -eq 'https://server200:8788') 'Wrong current site default'
Assert ($first.databaseListener -eq '127.0.0.1:55472') 'PostgreSQL must bind to loopback'
Assert ($first.apiSettings.BindAddress -eq '0.0.0.0') 'LAN host must accept remote API clients'
Assert ($first.installDirectory -eq 'E:\HR Pro Lebanon Host') 'Host binaries must default to drive E:'
Assert ($first.databaseDirectory -eq 'E:\HR Pro Lebanon Data\database') 'Host data must default to drive E:'
Assert ($first.apiSettings.FieldEncryptionKeyFile -eq 'E:\HR Pro Lebanon Data\secrets\field-encryption-key') 'Private data key must be protected under the host data directory'

$second = & $script -PublicHost 'branch-host.example' -HttpsPort 9443 -DatabasePort 55473 -InstallRoot 'D:\HR Pro Host' -DataRoot 'E:\HR Pro Data'
Assert ($second.publicOrigin -eq 'https://branch-host.example:9443') 'Host selection did not propagate'
Assert ($second.apiSettings.ApiProgram -eq 'D:\HR Pro Host\hrpro-api.exe') 'Application folder mismatch'
Assert ($second.databaseDirectory -eq 'E:\HR Pro Data\database') 'Database folder mismatch'
Assert ($second.apiSettings.FieldEncryptionKeyFile -eq 'E:\HR Pro Data\secrets\field-encryption-key') 'Private data key path mismatch'

$local = & $script -Mode Standalone -PublicHost 'localhost'
Assert ($local.apiSettings.BindAddress -eq '127.0.0.1') 'Standalone requires local API binding'

$rejected = 0
try { & $script -PublicHost 'https://unexpected.example/path' | Out-Null } catch { $rejected++ }
try { & $script -HttpsPort 55472 | Out-Null } catch { $rejected++ }
try { & $script -InstallRoot 'C:\HR Pro' -DataRoot 'c:\hr pro\data' | Out-Null } catch { $rejected++ }
Assert ($rejected -eq 3) 'Invalid settings were not detected'
'Host configuration checks passed for Server200, another LAN host, standalone, and invalid settings.'
