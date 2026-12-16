# Common request rules. The elevated entry point supplies identity from the pipe peer's Windows token.
function Test-ProfileTrustedAcl($Acl) {
  $owner=$Acl.GetOwner([Security.Principal.SecurityIdentifier]).Value
  $trusted=@('S-1-5-18','S-1-5-32-544','S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464')
  if ($owner -notin $trusted) { return $false }
  $write=[Security.AccessControl.FileSystemRights]::Write -bor [Security.AccessControl.FileSystemRights]::Delete -bor
    [Security.AccessControl.FileSystemRights]::DeleteSubdirectoriesAndFiles -bor [Security.AccessControl.FileSystemRights]::ChangePermissions -bor
    [Security.AccessControl.FileSystemRights]::TakeOwnership
  foreach ($ace in $Acl.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier])) {
    if ($ace.AccessControlType -eq 'Allow' -and ($ace.FileSystemRights -band $write) -and $ace.IdentityReference.Value -notin $trusted) {
      return $false
    }
  }
  return $true
}
function Assert-ProfileRequest($Request,[string]$Id,[string]$Sid,[int]$Session,[DateTimeOffset]$Now) {
  $keys=@('v','id','action','sid','session','issued')
  if ($Request -isnot [pscustomobject] -or @($Request.PSObject.Properties).Count -ne $keys.Count -or
      @($Request.PSObject.Properties.Name | Where-Object {$_ -cnotin $keys}).Count -or
      $Request.v -isnot [int] -or $Request.v -notin @(1,2) -or
      $Request.id -isnot [string] -or $Request.id -cnotmatch '^[0-9a-f]{32}$' -or $Request.id -cne $Id -or
      $Request.action -isnot [string] -or $Request.action -cnotin @('Offline','Online','Herstel') -or
      $Request.sid -isnot [string] -or $Request.sid -cne $Sid -or $Request.session -isnot [int] -or $Request.session -ne $Session -or
      $Request.issued -isnot [string]) { throw 'Ongeldige of niet aan de sessie gebonden profielaanvraag.' }
  $issued=[DateTimeOffset]::MinValue
  if (![DateTimeOffset]::TryParseExact($Request.issued,'o',[Globalization.CultureInfo]::InvariantCulture,
      [Globalization.DateTimeStyles]::None,[ref]$issued) -or $issued -gt $Now.AddSeconds(5) -or $issued -lt $Now.AddMinutes(-2)) {
    throw 'Profielaanvraag is verlopen.'
  }
}
function Assert-ProfileOperationalApproval($Approval,[string]$Sid,[string]$Manifest) {
  if ($Approval -isnot [pscustomobject] -or @($Approval.PSObject.Properties).Count -ne 3 -or
      $Approval.v -isnot [int] -or $Approval.v -ne 2 -or $Approval.sid -isnot [string] -or $Approval.sid -cne $Sid -or
      $Approval.manifest -isnot [string] -or $Approval.manifest -cnotmatch '^[A-F0-9]{64}$' -or $Approval.manifest -cne $Manifest) {
    throw 'Het profielpakket is niet operationeel vrijgegeven.'
  }
}
function Assert-ProfileLauncherAssets([string]$Install,[string]$Approval,[string]$Sid,[switch]$Operational) {
  $manifest=Join-Path $Install 'SHA256SUMS.txt'
  $files=@((Join-Path $Install 'Start-Profielwerk.ps1'),(Join-Path $Install 'Kanaal.dll'))
  foreach ($path in @([IO.Path]::GetDirectoryName($Install),$Install,$manifest,$Approval)+$files) {
    $item=Get-Item -LiteralPath (Assert-PlainPath $path) -Force -ErrorAction Stop
    if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -or !(Test-ProfileTrustedAcl (Get-Acl -LiteralPath $path))) {
      throw 'Profielinstallatie is niet beschermd.'
    }
  }
  if ((Get-Item -LiteralPath $Approval).Length -gt 1024 -or (Get-Item -LiteralPath $manifest).Length -gt 4096) {
    throw 'De profielvrijgave of het manifest overschrijdt de limiet.'
  }
  if ($Operational) {
    Assert-ProfileOperationalApproval (Read-CentreJson $Approval) $Sid (Get-FileHash -LiteralPath $manifest -Algorithm SHA256).Hash
  }
  foreach ($path in $files) {
    $expected=(Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash+'  '+[IO.Path]::GetFileName($path)
    if (@([IO.File]::ReadLines($manifest,[Text.Encoding]::ASCII) | Where-Object {$_ -ceq $expected}).Count -ne 1) {
      throw 'Profielhelper wijkt af van het beschermde manifest.'
    }
  }
}
function Assert-ProfileOperationalRelease {
  $root=Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'PC Organisation Manager Profile'
  $identity=[Security.Principal.WindowsIdentity]::GetCurrent()
  try { Assert-ProfileLauncherAssets $root (Join-Path $root 'Bedrijfsvrijgave.json') $identity.User.Value -Operational }
  finally { $identity.Dispose() }
}
function Assert-ProfilePracticeApproval($Approval,[string]$Sid,[string]$Action,[DateTimeOffset]$Now) {
  $expiry=[DateTimeOffset]::MinValue
  if ($Approval -isnot [pscustomobject] -or @($Approval.PSObject.Properties).Count -ne 4 -or
      $Approval.v -isnot [int] -or $Approval.v -ne 1 -or $Approval.sid -cne $Sid -or
      $Approval.actions -isnot [array] -or @($Approval.actions | Where-Object {$_ -cnotin @('Offline','Online','Herstel')}).Count -or
      $Action -cnotin $Approval.actions -or $Approval.until -isnot [string] -or
      ![DateTimeOffset]::TryParseExact($Approval.until,'o',[Globalization.CultureInfo]::InvariantCulture,
        [Globalization.DateTimeStyles]::None,[ref]$expiry) -or $expiry -le $Now -or $expiry -gt $Now.AddHours(12)) {
    throw 'Geen passende, actuele praktijkvrijgave voor deze profielactie.'
  }
}
function Reserve-ProfileRequest([string]$Folder,[string]$Id,[string]$Action) {
  if ($Id -cnotmatch '^[0-9a-f]{32}$' -or $Action -cnotin @('Offline','Online','Herstel')) { throw 'Ongeldige profielaanvraag.' }
  $path=Assert-PlainPath (Join-Path $Folder ($Id+'.json'))
  if ([IO.File]::Exists($path)) { throw 'Dit verzoek is al vastgelegd. Controleer de profielstatus.' }
  $file=[IO.File]::Open($path,'CreateNew','Write','None')
  try {
    $bytes=[Text.Encoding]::UTF8.GetBytes((@{Actie=$Action;Status='Gereserveerd'} | ConvertTo-Json -Compress))
    $file.Write($bytes,0,$bytes.Length)
    $file.Flush($true)
  } finally { $file.Dispose() }
  return $path
}
