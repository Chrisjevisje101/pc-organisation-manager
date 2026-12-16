# Immutable content-addressed versions and independent recovery references.
function Get-BackupStorageUsage([string]$Root) {
  $used=0L
  foreach($item in @(Get-ChildItem -LiteralPath $Root -Force -ErrorAction Stop)) {
    if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -and !(Test-AllowedCloudReparse $item.FullName)) { throw 'Onveilig object in back-updoel.' }
    if ($item.PSIsContainer) {
      if ($item.Name -notin @('Versies','Verwijzingen')) { throw 'Onbekende map in back-updoel; ruimtegebruik niet betrouwbaar.' }
      foreach($v in @(Get-ChildItem -LiteralPath $item.FullName -Force -ErrorAction Stop)) {
        if ($v.PSIsContainer -or (($v.Attributes -band [IO.FileAttributes]::ReparsePoint) -and !(Test-AllowedCloudReparse $v.FullName))) { throw 'Onveilig object in back-upmap.' }
        $used += $v.Length
      }
    } else { $used += $item.Length }
  }
  return $used
}
function Get-BackupReferenceName([string]$Source,[string]$Hash) {
  $sha=[Security.Cryptography.SHA256]::Create()
  try {
    $pathHash=([BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($Source.ToUpperInvariant())))).Replace('-','').ToLowerInvariant()
    $pathHash+'-'+$Hash.ToLowerInvariant()+'.json'
  } finally { $sha.Dispose() }
}
function Read-BackupJournal([string]$Journal) {
  $safe=Assert-PlainPath $Journal
  if (![IO.File]::Exists($safe)) { return }
  foreach ($line in [IO.File]::ReadLines($safe,[Text.UTF8Encoding]::new($false,$true))) {
    if (!$line.Trim()) { continue }
    try { $row=ConvertFrom-Json -InputObject $line -ErrorAction Stop }
    catch { throw 'Beschadigd back-upjournaal. Bewaard voor controle.' }
    if ($row -isnot [pscustomobject] -or $row.Event -cnotin @('BackupIntent','ReferenceIntent','BackupReference','BackupComplete','RestoreIntent','RestoreComplete')) {
      throw 'Onbekende registratie in back-upjournaal. Bewaard voor controle.'
    }
    $row
  }
}
function Save-BackupVersion([string]$Source, [string]$VersionRoot, [string]$Journal, [long]$MaximumBytes=0, [long]$CloudFreeBytes=0) {
  $source=Assert-PlainPath $Source; $root=Assert-PlainPath $VersionRoot
  if (!(Test-Path -LiteralPath $root -PathType Container)) { throw 'Back-updoel ontbreekt.' }
  $hash=Get-CheckedHash $source
  if ($script:ManagerBlockedHashes -and $script:ManagerBlockedHashes.Contains($hash)) { if ((Get-Command Register-ManagerBlockedPath -ErrorAction SilentlyContinue) -and $script:ManagerPrivacyAppendPath) { Register-ManagerBlockedPath $source }; throw 'Bestand is opgenomen in de privacyuitsluitingen.' }
  $streams=@(Get-Item -LiteralPath $source -Stream * -ErrorAction Stop | Where-Object { $_.Stream -ne ':$DATA' })
  if ($streams.Count) { throw 'Extra gegevensstromen vereisen afzonderlijke verwerking.' }
  $dir=Join-Path $root 'Versies'; $refs=Join-Path $root 'Verwijzingen'
  foreach($folder in @($dir,$refs)) { $null=Assert-PlainPath $folder; if (!(Test-Path -LiteralPath $folder)) { [IO.Directory]::CreateDirectory($folder) | Out-Null }; $null=Assert-PlainPath $folder }
  $existing=Join-Path $dir ($hash.ToLowerInvariant()+'.version')
  $refPath=Join-Path $refs (Get-BackupReferenceName $source $hash)
  $refText=[ordered]@{Version=1;Source=$source;Sha256=$hash;DataFile=('Versies/'+$hash.ToLowerInvariant()+'.version')} | ConvertTo-Json -Compress
  $refBytes=[Text.UTF8Encoding]::new($false).GetBytes($refText)
  $null=Assert-PlainPath $existing; $null=Assert-PlainPath $refPath
  $hasVersion=[IO.File]::Exists($existing); $hasRef=[IO.File]::Exists($refPath)
  if ($hasVersion -and (Get-CheckedHash $existing) -ne $hash) { throw 'Bestaande versie is beschadigd.' }
  if ($hasRef) { $null=Get-CheckedHash $refPath; if ([IO.File]::ReadAllText($refPath,[Text.Encoding]::UTF8) -cne $refText) { throw 'Bestaande herstelverwijzing wijkt af.' } }
  $needed=0L; if (!$hasVersion) { $needed += (Get-Item -LiteralPath $source -Force).Length }; if (!$hasRef) { $needed += $refBytes.Length }
  if ($MaximumBytes -gt 0 -and ((Get-BackupStorageUsage $root)+$needed) -gt $MaximumBytes) { throw 'De goedgekeurde limiet voor back-upopslag zou worden overschreden.' }
  if ($CloudFreeBytes -gt 0 -and $needed -gt $CloudFreeBytes) { throw 'Onvoldoende gecontroleerde vrije cloudruimte.' }
  Assert-ManagerWriteCapacity $root $needed 1GB
  Assert-ManagerWriteCapacity $Journal 64KB 1MB
  if (!$hasVersion) {
    $partial=Join-Path $dir ($hash.ToLowerInvariant()+'.'+[guid]::NewGuid().ToString('N')+'.partial')
    Write-Journal $Journal @{ Event='BackupIntent'; Source=$source; Version=$existing; Partial=$partial; Hash=$hash; Time=(Get-Date).ToString('o') }
    [IO.File]::Copy($source,$partial,$false)
    if ((Get-CheckedHash $partial) -ne $hash -or (Get-CheckedHash $source) -ne $hash) { throw 'Back-up of bron is veranderd; gedeeltelijke versie bewaard voor controle.' }
    [IO.File]::Move($partial,$existing)
    if ((Get-CheckedHash $existing) -ne $hash) { throw 'Gepubliceerde versie wijkt af; controle vereist.' }
  }
  if (!$hasRef) {
    $refPartial=Assert-PlainPath (Join-Path $refs ([guid]::NewGuid().ToString('N')+'.partial'))
    Write-Journal $Journal @{Event='ReferenceIntent';Source=$source;Version=$existing;Reference=$refPath;Partial=$refPartial;Hash=$hash;Time=(Get-Date).ToString('o')}
    $out=[IO.File]::Open($refPartial,'CreateNew','Write','None')
    try { $out.Write($refBytes,0,$refBytes.Length); $out.Flush($true) } finally { $out.Dispose() }
    if ([IO.File]::ReadAllText($refPartial,[Text.Encoding]::UTF8) -cne $refText -or (Get-CheckedHash $existing) -ne $hash) {
      throw 'Tijdelijke herstelverwijzing of versie wijkt af. Controle vereist.'
    }
    [IO.File]::Move($refPartial,$refPath)
  }
  if ([IO.File]::ReadAllText($refPath,[Text.Encoding]::UTF8) -cne $refText) { throw 'Herstelverwijzing wijkt af.' }
  $event=if ($hasVersion) {'BackupReference'} else {'BackupComplete'}
  Write-Journal $Journal @{ Event=$event; Source=$source; Version=$existing; Reference=$refPath; Hash=$hash; Time=(Get-Date).ToString('o') }
  if ($hasVersion) { return 'Ongewijzigd: bestaande versie behouden.' } else { return 'Nieuwe versie veilig opgeslagen.' }
}
function Restore-BackupVersion($Record, [string]$Destination, [string]$Journal) {
  if ($Record.Event -notin @('BackupComplete','BackupReference')) { throw 'Geen afgeronde versie.' }
  $version=Assert-PlainPath $Record.Version; $destination=Assert-PlainPath $Destination
  if ([IO.File]::Exists($destination) -or [IO.Directory]::Exists($destination)) { throw 'Hersteldoel bestaat al.' }
  if ((Get-CheckedHash $version) -ne $Record.Hash) { throw 'Versie wijkt af.' }
  Assert-ManagerWriteCapacity $destination ((Get-Item -LiteralPath $version -Force).Length) 1GB
  Assert-ManagerWriteCapacity $Journal 64KB 1MB
  $partial=Assert-PlainPath (Join-Path ([IO.Path]::GetDirectoryName($destination)) ([guid]::NewGuid().ToString('N')+'.partial'))
  Write-Journal $Journal @{ Event='RestoreIntent'; Version=$version; Destination=$destination; Partial=$partial; Hash=$Record.Hash; Time=(Get-Date).ToString('o') }
  [IO.File]::Copy($version,$partial,$false)
  if ((Get-CheckedHash $partial) -ne $Record.Hash) { throw 'Tijdelijke herstelkopie wijkt af.' }
  [IO.File]::Move($partial,$destination)
  if ((Get-CheckedHash $destination) -ne $Record.Hash) { throw 'Herstelcontrole mislukt.' }
  Write-Journal $Journal @{ Event='RestoreComplete'; Version=$version; Destination=$destination; Hash=$Record.Hash; Time=(Get-Date).ToString('o') }
}
