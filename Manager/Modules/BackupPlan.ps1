function Assert-ApprovedBackupConfig($Config) {
  $approved=@('C:\Data\01 - Persoonlijk','C:\Data\02 - Opleiding','C:\Data\03 - Werk','C:\Data\04 - Carrière','C:\Data\05 - Projecten','C:\Data\06 - Administratie')
  $extensions=@('.pdf','.docx','.xlsx','.pptx','.odt','.ods','.txt','.rtf')
  if (!$Config.Bronnen -or !$Config.Extensies -or [long]$Config.MaximumBytes -le 0 -or [long]$Config.MaximumBytes -gt 1GB -or $Config.DoelRelatief -cne 'PC Organisation Manager Back-up') { throw 'Back-upconfiguratie valt buiten het goedgekeurde bereik.' }
  foreach($source in $Config.Bronnen) {
    if (![IO.Path]::IsPathRooted([string]$source)) { throw 'Back-upbron is geen absoluut pad.' }
    $path=[IO.Path]::GetFullPath([string]$source).TrimEnd('\'); $ok=$false
    foreach($base in $approved) { if ($path.Equals($base,[StringComparison]::OrdinalIgnoreCase) -or $path.StartsWith($base+'\',[StringComparison]::OrdinalIgnoreCase)) { $ok=$true; break } }
    if (!$ok) { throw 'Back-upbron valt buiten de goedgekeurde mappen.' }
  }
  foreach($extension in $Config.Extensies) { if ($extensions -notcontains ([string]$extension).ToLowerInvariant()) { throw 'Bestandstype valt buiten de goedgekeurde selectie.' } }
}
function Submit-CentreCloudTask([string]$Data,[ValidateSet('OneDrive','Integriteit')][string]$Task,[long]$CloudFreeMiB=0) {
  $lock=Open-CentreLock (Join-Path $Data 'backup.lock')
  try {
    Assert-CentreOnline $Data
    Assert-CentreOutputSpace $Data 2MB
    $approval=Read-CentreJson (Join-Path $Data 'OneDrive-goedkeuring.json')
    Assert-ApprovedBackupConfig $approval
    if ($Task -eq 'Integriteit') {
      if (![IO.File]::Exists((Assert-PlainPath (Join-Path $Data 'onedrive-backup.jsonl')))) { throw 'Er is nog geen back-upjournaal.' }
      return (Add-CentreRequest $Data $Task -Coalesce)
    }
    if (!$approval.PersoonlijkeKopieActief) { throw 'Persoonlijke back-up is nog niet geactiveerd.' }
    if ($CloudFreeMiB -lt 1 -or $CloudFreeMiB -gt 100000000) { throw 'Geef een geldig positief aantal MiB op.' }
    $pending=Assert-PlainPath (Join-Path $Data 'wachtrij\OneDrive.json')
    if ([IO.File]::Exists($pending) -and (Get-CentreQuota $Data)) { return $false }
    Write-CentreJson (Join-Path $Data 'onedrive-quota.json') @{
      Status='Bevestigd';Tijd=[DateTimeOffset]::UtcNow.ToString('o');VrijMiB=$CloudFreeMiB
    }
    # An explicitly renewed quota may wake up an existing deferred request.
    Add-CentreRequest $Data $Task
    return $true
  } finally { $lock.Dispose() }
}
function New-BackupPlan($Config, [string[]]$ExtraExclusions=@()) {
  if (!$Config.Bronnen -or !$Config.Extensies -or [long]$Config.MaximumBytes -le 0) { throw 'Onvolledige back-upconfiguratie.' }
  $files=@(Get-SafeCandidates ([string[]]$Config.Bronnen) $ExtraExclusions | Where-Object { $Config.Extensies -contains $_.Extension.ToLowerInvariant() })
  $skipped=0
  $skippedFiles=[Collections.Generic.List[object]]::new()
  $items=foreach($f in $files) {
    try {
      $null=Assert-PlainPath $f.FullName
      $current=Get-Item -LiteralPath $f.FullName -Force -ErrorAction Stop
      if (([int64]$current.Attributes) -band 0x00441400) { $skipped++; $skippedFiles.Add([pscustomobject]@{Pad=$f.FullName;Reden='Niet lokaal beschikbaar of koppeling'}); continue }
      $streams=@(Get-Item -LiteralPath $f.FullName -Stream * -ErrorAction Stop | Where-Object { $_.Stream -ne ':$DATA' })
      if ($streams.Count) { $skipped++; $skippedFiles.Add([pscustomobject]@{Pad=$f.FullName;Reden='Extra gegevensstromen vereisen beoordeling'}); continue }
    } catch { $skipped++; $skippedFiles.Add([pscustomobject]@{Pad=$f.FullName;Reden='Niet toegankelijk of metadata niet controleerbaar'}); continue }
    $priority = if ($f.FullName -match '(?i)\\(03 - Werk|04 - Carrière|06 - Administratie)\\') { 1 } elseif ($f.FullName -match '(?i)\\05 - Projecten\\') { 2 } else { 3 }
    [pscustomobject]@{ Source=$current.FullName; Size=$current.Length; Ticks=$current.LastWriteTimeUtc.Ticks; Creation=$current.CreationTimeUtc.Ticks; Priority=$priority }
  }
  $ordered=@($items | Sort-Object Priority,Size,Source)
  return [pscustomobject]@{ Created=(Get-Date).ToString('o'); Count=$ordered.Count; Skipped=$skipped; SkippedFiles=@($skippedFiles.ToArray()); EstimatedBytes=[long](($ordered | Measure-Object Size -Sum).Sum); Files=$ordered }
}
function Test-BackupReferenceEvidence([string]$Reference,[string]$Source,[string]$Hash) {
  $safe=Assert-PlainPath $Reference
  $null=Get-CheckedHash $safe
  $value=Get-Content -Raw -LiteralPath $safe -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop
  $value -is [pscustomobject] -and $value.Version -eq 1 -and $value.Source -ceq $Source -and
    $value.Sha256 -ieq $Hash -and $value.DataFile -ceq ('Versies/'+$Hash.ToLowerInvariant()+'.version') -and
    [IO.Path]::GetFileName($safe) -ceq (Get-BackupReferenceName $Source $Hash)
}
function Get-BackupPendingFiles($Plan,$Index,[string]$Target,[string]$Journal) {
  $versions=Assert-PlainPath (Join-Path $Target 'Versies')
  $references=Assert-PlainPath (Join-Path $Target 'Verwijzingen')
  $confirmed=@{}
  if ($Journal) {
    foreach ($row in Read-BackupJournal $Journal) {
      if ($row.Event -in @('BackupComplete','BackupReference') -and $row.Reference -is [string]) { $confirmed[$row.Reference]=$row }
    }
  }
  $verified=@{}
  foreach ($file in $Plan.Files) {
    $old=$Index[$file.Source]
    if (!$old -or $old.Size -ne $file.Size -or $old.Ticks -ne $file.Ticks -or $old.Creation -ne $file.Creation -or
        $old.Versie -notmatch '^[a-f0-9]{64}\.version$' -or $old.Verwijzing -notmatch '^[a-f0-9]{64}-[a-f0-9]{64}\.json$' -or
        ![IO.File]::Exists((Join-Path $versions $old.Versie)) -or ![IO.File]::Exists((Join-Path $references $old.Verwijzing))) {
      $file
      continue
    }
    $version=Join-Path $versions $old.Versie
    $reference=Join-Path $references $old.Verwijzing
    $hash=[IO.Path]::GetFileNameWithoutExtension($version)
    if (!(Test-BackupReferenceEvidence $reference $file.Source $hash)) { throw 'Bestaande herstelverwijzing wijkt af. Controle vereist.' }
    if (!$verified.ContainsKey($version)) { $verified[$version]=(Get-CheckedHash $version) -eq $hash }
    if (!$verified[$version]) { throw 'Bestaande versie is beschadigd.' }
    $entry=$confirmed[$reference]
    if ($Journal -and (!$entry -or $entry.Source -cne $file.Source -or $entry.Hash -ine $hash -or $entry.Version -ine $version)) {
      $file
    }
  }
}
function Invoke-BackupPlan($Plan,$Config,[string]$Destination,[string]$Journal,[long]$CloudFreeBytes,[datetime]$QuotaCheckedAt,[scriptblock]$Pause,[scriptblock]$OnSaved) {
  if (!$Config.PersoonlijkeKopieActief) { throw 'Persoonlijke back-up is nog niet geactiveerd.' }
  if ($CloudFreeBytes -le 0 -or $QuotaCheckedAt -gt (Get-Date).AddMinutes(5) -or $QuotaCheckedAt -lt (Get-Date).AddHours(-24)) { throw 'Recente betrouwbare controle van vrije cloudruimte ontbreekt.' }
  $base=Assert-PlainPath $Destination
  if (!(Test-Path -LiteralPath $base -PathType Container)) { throw 'Back-updoel ontbreekt.' }
  foreach ($record in Read-BackupJournal $Journal) { $null=$record }
  $remaining=$CloudFreeBytes
  foreach($row in $Plan.Files) {
    if ($Pause -and (& $Pause)) { return $false }
    $allowed=$false
    foreach($approved in $Config.Bronnen) {
      $prefix=[IO.Path]::GetFullPath($approved).TrimEnd('\')+'\'
      if ($row.Source.StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase)) { $allowed=$true; break }
    }
    if (!$allowed -or $Config.Extensies -notcontains [IO.Path]::GetExtension($row.Source).ToLowerInvariant()) { throw 'Bestand valt buiten het goedgekeurde bereik.' }
    if ($row.Source -match $script:ManagerExclude -or [IO.Path]::GetFileName($row.Source) -match $script:ManagerSensitive -or $script:ManagerBlockedPaths.Contains($row.Source)) { throw 'Bestand valt onder een uitsluiting.' }
    $f=Get-Item -LiteralPath $row.Source -Force -ErrorAction Stop
    if ($f.Length -ne $row.Size -or $f.LastWriteTimeUtc.Ticks -ne $row.Ticks -or ($row.Creation -and $f.CreationTimeUtc.Ticks -ne $row.Creation)) { throw 'Bron gewijzigd na voorbereiding; batch gestopt.' }
    $before=Get-BackupStorageUsage $base
    $null=Save-BackupVersion $row.Source $base $Journal ([long]$Config.MaximumBytes) $remaining
    if ($OnSaved) { & $OnSaved $row }
    $after=Get-BackupStorageUsage $base
    $remaining -= ($after-$before)
    if ($remaining -le 0) { throw 'De gecontroleerde vrije cloudruimte is bereikt; batch gestopt.' }
  }
  if ($Pause) { return $true }
}
function Get-BackupReferences([string]$BackupRoot) {
  $root=Assert-PlainPath $BackupRoot; $refs=Join-Path $root 'Verwijzingen'; $null=Assert-PlainPath $refs
  if (!(Test-Path -LiteralPath $refs -PathType Container)) { return }
  foreach($file in @(Get-ChildItem -LiteralPath $refs -Filter '*.json' -File -Force -ErrorAction Stop)) {
    try {
      $null=Get-CheckedHash $file.FullName
      $r=Get-Content -Raw -LiteralPath $file.FullName -Encoding UTF8 | ConvertFrom-Json
      if ($r.Version -ne 1 -or $r.Sha256 -notmatch '^[A-Fa-f0-9]{64}$' -or $r.DataFile -cne ('Versies/'+$r.Sha256.ToLowerInvariant()+'.version')) { continue }
      if ([IO.Path]::GetFileName($file.FullName) -cne (Get-BackupReferenceName $r.Source $r.Sha256)) { continue }
      [pscustomobject]@{Event='BackupReference';Source=$r.Source;Version=(Join-Path $root ($r.DataFile.Replace('/','\')));Hash=$r.Sha256;Time=$file.LastWriteTime.ToString('o')}
    } catch { Write-Warning 'Een herstelverwijzing is niet lokaal beschikbaar of onleesbaar.' }
  }
}
function Restore-ApprovedBackupVersion($Record,[string]$Destination,[string]$BackupRoot,$Config,[string]$Journal) {
  if ($Record.Hash -isnot [string] -or $Record.Hash -notmatch '^[a-fA-F0-9]{64}$') { throw 'Ongeldige versiehash.' }
  $version=[IO.Path]::GetFullPath($Record.Version)
  $base=[IO.Path]::GetFullPath((Join-Path $BackupRoot 'Versies')).TrimEnd('\')+'\'
  if ($version -ine (Join-Path $base ($Record.Hash.ToLowerInvariant()+'.version'))) { throw 'Versie valt buiten het goedgekeurde back-updoel.' }
  $destination=[IO.Path]::GetFullPath($Destination); $allowed=$false
  foreach($approved in $Config.Bronnen) { $prefix=[IO.Path]::GetFullPath($approved).TrimEnd('\')+'\'; if ($destination.StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase)) { $allowed=$true; break } }
  if (!$allowed) { throw 'Hersteldoel valt buiten de goedgekeurde persoonlijke mappen.' }
  $reference=Join-Path (Join-Path $BackupRoot 'Verwijzingen') (Get-BackupReferenceName $Record.Source $Record.Hash)
  $matches=@(Read-BackupJournal $Journal | Where-Object {
    $_.Event -in @('BackupComplete','BackupReference') -and $_.Version -ieq $version -and
      $_.Reference -ieq $reference -and $_.Source -ceq $Record.Source -and $_.Hash -ieq $Record.Hash
  })
  if (!$matches.Count -or !(Test-BackupReferenceEvidence $reference $Record.Source $Record.Hash)) {
    throw 'Herstelverwijzing en lokaal journaal leveren geen overeenstemmend bewijs.'
  }
  Restore-BackupVersion $Record $destination $Journal
}
function Get-CentreLocalCloudRoot {
  $root=[Environment]::GetEnvironmentVariable('OneDrive','User')
  if (!$root) { $root=$env:OneDrive }
  if (!$root) { throw 'De lokale OneDrive-map ontbreekt.' }
  $root
}
function Invoke-CentreVersionRestore([string]$Data,[string]$Reference,[string]$Destination) {
  if ($Reference -cnotmatch '^[a-f0-9]{64}-[a-f0-9]{64}\.json$') { throw 'Ongeldige herstelverwijzing.' }
  $lock=Open-CentreLock (Join-Path $Data 'backup.lock')
  try {
    Assert-CentreOnline $Data
    $cfg=Read-CentreJson (Join-Path $Data 'OneDrive-goedkeuring.json')
    Assert-ApprovedBackupConfig $cfg
    $legacy=Read-MaintenanceConfig (Assert-PlainPath (Join-Path $Data 'instellingen.json'))
    $path=[IO.Path]::GetFullPath($Destination)
    if ($cfg.Extensies -notcontains [IO.Path]::GetExtension($path) -or $path -match $script:ManagerExclude -or
        [IO.Path]::GetFileName($path) -match $script:ManagerSensitive -or
        (Test-ManagerExtraExclusion $path (@($legacy.ExtraUitsluitingen)+@((Get-ManagerActiveProgramSnapshot).Folders)))) {
      throw 'Het hersteldoel is uitgesloten of heeft een ongeoorloofd bestandstype.'
    }
    $oneDrive=Get-CentreLocalCloudRoot
    $script:ManagerAllowedCloudRoot=$oneDrive
    $cloud=Assert-PlainPath (Join-Path $oneDrive $cfg.DoelRelatief)
    $journal=Assert-PlainPath (Join-Path $Data 'onedrive-backup.jsonl')
    $info=Get-Item -LiteralPath $journal -Force -ErrorAction Stop
    if ($info.Length -gt 8MB) { throw 'Het back-upjournaal overschrijdt de controlelimiet.' }
    $records=@(Read-BackupJournal $journal | Where-Object {
      $_.Event -in @('BackupComplete','BackupReference') -and $_.Hash -match '^[a-fA-F0-9]{64}$' -and $_.Source -is [string] -and
        (Get-BackupReferenceName $_.Source $_.Hash) -ceq $Reference
    })
    if (!$records.Count) { throw 'Geen overeenstemmend herstelbewijs gevonden.' }
    $record=$records[-1]
    if ($record.Source -match $script:ManagerExclude -or [IO.Path]::GetFileName($record.Source) -match $script:ManagerSensitive -or
        $script:ManagerBlockedHashes.Contains([string]$record.Hash) -or $script:ManagerBlockedPaths.Contains([string]$record.Source)) {
      throw 'De herstelversie valt onder de privacyuitsluitingen.'
    }
    Restore-ApprovedBackupVersion $record $path $cloud $cfg $journal
  } finally { $script:ManagerAllowedCloudRoot=$null; $lock.Dispose() }
}
