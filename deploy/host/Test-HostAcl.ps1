[CmdletBinding()]
param()
$ErrorActionPreference='Stop'

# This test inspects PowerShell syntax trees only. It never dot-sources or invokes
# Install-Host.ps1 and therefore does not create services or change machine ACLs.
$installScript=Join-Path $PSScriptRoot 'Install-Host.ps1'
$tokens=$null
$parseErrors=$null
$ast=[System.Management.Automation.Language.Parser]::ParseFile(
  $installScript,
  [ref]$tokens,
  [ref]$parseErrors
)
if($parseErrors.Count -gt 0){ throw 'Install-Host.ps1 has PowerShell parse errors.' }

$grantCommands=@($ast.FindAll({
  param($node)
  $node -is [System.Management.Automation.Language.CommandAst] -and
    $node.GetCommandName() -ieq 'Grant'
},$true))
$grantHelper=@($ast.FindAll({
  param($node)
  $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and
    $node.Name -ieq 'Grant'
},$true))
if($grantHelper.Count -ne 1){ throw 'Expected one Grant helper in Install-Host.ps1.' }

function AssertGrant([string]$Target,[string]$Service,[string]$Rights) {
  $matches=@($grantCommands | Where-Object {
    if($_.CommandElements.Count -ne 4){ return $false }
    $rightsAst=$_.CommandElements[3]
    $_.CommandElements[1].Extent.Text -ceq $Target -and
      $_.CommandElements[2].Extent.Text -ceq $Service -and
      $rightsAst -is [System.Management.Automation.Language.StringConstantExpressionAst] -and
      $rightsAst.Value -ceq $Rights
  })
  if($matches.Count -ne 1){
    throw "Expected exactly one Grant $Target $Service '$Rights' command."
  }
}

AssertGrant '$plan.apiSettings.DatabasePasswordFile' '$plan.apiService' 'R'
AssertGrant '$plan.apiSettings.FieldEncryptionKeyFile' '$plan.apiService' 'R'
AssertGrant '$secrets' '$plan.apiService' 'RX'

$ownerKeyAssignments=@($ast.FindAll({
  param($node)
  $node -is [System.Management.Automation.Language.AssignmentStatementAst] -and
    $node.Left.Extent.Text -ceq '$ownerKey'
},$true))
if($ownerKeyAssignments.Count -ne 1 -or
   $ownerKeyAssignments[0].Right.Extent.Text -notmatch 'Join-Path\s+\$secrets\s+''owner-password'''){
  throw 'Expected owner-password to remain a separate secret under the secrets directory.'
}
$ownerKeyApiGrants=@($grantCommands | Where-Object {
  $_.CommandElements.Count -eq 4 -and
    $_.CommandElements[1].Extent.Text -ceq '$ownerKey' -and
    $_.CommandElements[2].Extent.Text -ceq '$plan.apiService'
})
if($ownerKeyApiGrants.Count -ne 0){
  throw 'The API service must not receive a direct grant on owner-password.'
}

# The API receives RX on the secrets directory to traverse it. Keep the Grant
# helper non-inheriting so that directory access is not propagated to every
# secret file; only the two exact credential files above receive explicit R.
$grantHelperText=$grantHelper[0].Extent.Text
if($grantHelperText -match '(?i)\(OI\)|\(CI\)|(^|\s)/T(\s|$)'){
  throw 'Grant helper must not propagate service ACLs to child files or recursively.'
}

'Host installer ACL source checks passed for API key/database credential grants and owner-password isolation.'
