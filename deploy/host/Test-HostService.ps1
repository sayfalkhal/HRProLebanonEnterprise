[CmdletBinding()]
param(
  [Parameter(Mandatory)][string]$ServiceProgram,
  [Parameter(Mandatory)][string]$ApiProgram
)
$ErrorActionPreference='Stop'
$directory=Join-Path (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\..')).Path ('.development\host-test-'+[guid]::NewGuid().ToString('N'))
New-Item -Path $directory -ItemType Directory | Out-Null
$certFile=Join-Path $directory 'test.pem'
$keyFile=Join-Path $directory 'test-key.pem'
$passwordFile=Join-Path $directory 'test-password'
$configFile=Join-Path $directory 'host.json'
$rsa=[Security.Cryptography.RSA]::Create(2048)
try {
  $request=[Security.Cryptography.X509Certificates.CertificateRequest]::new(
    'CN=branch-host.example',$rsa,[Security.Cryptography.HashAlgorithmName]::SHA256,[Security.Cryptography.RSASignaturePadding]::Pkcs1
  )
  $san=[Security.Cryptography.X509Certificates.SubjectAlternativeNameBuilder]::new()
  $san.AddDnsName('branch-host.example')
  $request.CertificateExtensions.Add($san.Build())
  $certificate=$request.CreateSelfSigned([DateTimeOffset]::UtcNow.AddMinutes(-1),[DateTimeOffset]::UtcNow.AddMinutes(10))
  try {
    [IO.File]::WriteAllText($certFile,$certificate.ExportCertificatePem())
    [IO.File]::WriteAllText($keyFile,$rsa.ExportPkcs8PrivateKeyPem())
    [IO.File]::WriteAllText($passwordFile,'synthetic test credential')
    $settings=[ordered]@{
      PublicHost='branch-host.example'
      BindAddress='127.0.0.1'
      HttpsPort=9443
      DatabasePort=55473
      ApiProgram=(Resolve-Path -LiteralPath $ApiProgram).Path
      TlsCertificate=$certFile
      TlsPrivateKey=$keyFile
      DatabasePasswordFile=$passwordFile
    }
    [IO.File]::WriteAllText($configFile,($settings | ConvertTo-Json))
    & $ServiceProgram --check $configFile
    if ($LASTEXITCODE) { throw 'The Host service rejected the valid portable host settings.' }
    $settings.PublicHost='wrong-site.example'
    [IO.File]::WriteAllText($configFile,($settings | ConvertTo-Json))
    & $ServiceProgram --check $configFile 2>$null
    if ($LASTEXITCODE -eq 0) { throw 'The Host service accepted an incorrect certificate name.' }
    'Host service accepted the correct TLS name and rejected the wrong name.'
  } finally {
    $certificate.Dispose()
  }
} finally {
  $rsa.Dispose()
  foreach($file in @($certFile,$keyFile,$configFile,$passwordFile)){
    if(Test-Path -LiteralPath $file){ Remove-Item -LiteralPath $file -Force }
  }
  Remove-Item -LiteralPath $directory
}
