$root = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..')).Path
$env:PUB_CACHE = Join-Path $root '.development\pub-cache'
$env:NUGET_PACKAGES = Join-Path $root '.development\nuget-packages'
$env:DOTNET_CLI_HOME = Join-Path $root '.development\dotnet'
$env:DOTNET_CLI_TELEMETRY_OPTOUT = '1'
$env:DART_SUPPRESS_ANALYTICS = 'true'
$env:FLUTTER_SUPPRESS_ANALYTICS = 'true'
$env:DOTNET_GENERATE_ASPNET_CERTIFICATE = 'false'
