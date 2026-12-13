[CmdletBinding()]
param(
  [string]$PublicHost = [System.Net.Dns]::GetHostName(),
  [ValidateSet('Lan','Standalone')][string]$Mode = 'Lan',
  [ValidateRange(1024,65535)][int]$HttpsPort = 8788,
  [ValidateRange(1024,65535)][int]$DatabasePort = 55472,
  [string]$InstallRoot = 'E:\HR Pro Lebanon Host',
  [string]$DataRoot = 'E:\HR Pro Lebanon Data'
)
$ErrorActionPreference = 'Stop'
$PublicHost = $PublicHost.Trim().ToLowerInvariant()
if ([Uri]::CheckHostName($PublicHost) -notin @([UriHostNameType]::Dns, [UriHostNameType]::IPv4)) {
  throw 'Enter the selected Windows computer name, DNS name, or IPv4 address.'
}
if ($HttpsPort -eq $DatabasePort) { throw 'The HTTPS and database ports must be different.' }
foreach ($path in @($InstallRoot,$DataRoot)) {
  if ($path -notmatch '^[A-Za-z]:\\[^:*?"<>|]+$' -or $path -match '(?:^|\\)\.\.(?:\\|$)') {
    throw 'Choose a local absolute folder.'
  }
}
$install = [IO.Path]::GetFullPath($InstallRoot).TrimEnd('\')
$data = [IO.Path]::GetFullPath($DataRoot).TrimEnd('\')
if ($data.Equals($install,[StringComparison]::OrdinalIgnoreCase) -or
    $data.StartsWith($install+'\',[StringComparison]::OrdinalIgnoreCase) -or
    $install.StartsWith($data+'\',[StringComparison]::OrdinalIgnoreCase)) {
  throw 'The PostgreSQL data and application folders must be separate.'
}
$binding = if($Mode -eq 'Standalone'){'127.0.0.1'}else{'0.0.0.0'}
[ordered]@{
  mode = $Mode
  publicOrigin = "https://${PublicHost}:${HttpsPort}"
  databaseListener = "127.0.0.1:${DatabasePort}"
  installDirectory = $install
  dataDirectory = $data
  databaseDirectory = [IO.Path]::Combine($data, 'database')
  databaseService = 'HRProLebanon.Database'
  apiService = 'HRProLebanon.Api'
  apiSettings = [ordered]@{
    PublicHost = $PublicHost
    BindAddress = $binding
    HttpsPort = $HttpsPort
    DatabasePort = $DatabasePort
    ApiProgram = [IO.Path]::Combine($install, 'hrpro-api.exe')
    TlsCertificate = [IO.Path]::Combine($data, 'tls\certificate.pem')
    TlsPrivateKey = [IO.Path]::Combine($data, 'tls\private-key.pem')
    DatabasePasswordFile = [IO.Path]::Combine($data, 'secrets\api-password')
    FieldEncryptionKeyFile = [IO.Path]::Combine($data, 'secrets\field-encryption-key')
  }
}
