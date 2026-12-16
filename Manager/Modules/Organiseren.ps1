# Deterministic proposals; activation of rules is a separate user decision.
function Get-OrganizePlan([string]$SourceRoot,[string]$DestinationRoot,[string[]]$ExtraExclusions=@()) {
  $source=Assert-PlainPath $SourceRoot; $destination=Assert-PlainPath $DestinationRoot
  if (!(Test-Path -LiteralPath $source -PathType Container)) { throw 'Bronmap ontbreekt.' }
  if (!(Test-Path -LiteralPath $destination -PathType Container)) { throw 'Doelmap ontbreekt.' }
  $items = @(Get-ChildItem -LiteralPath $source -File -Force -ErrorAction Stop)
  foreach($f in $items) {
    if (([int64]$f.Attributes) -band 0x00441406) { continue }
    $skip=$false
    foreach($prefix in $ExtraExclusions) { $p=[IO.Path]::GetFullPath($prefix).TrimEnd('\'); if ($f.FullName.Equals($p,[StringComparison]::OrdinalIgnoreCase) -or $f.FullName.StartsWith($p+'\',[StringComparison]::OrdinalIgnoreCase)) { $skip=$true; break } }
    if ($skip) { continue }
    if ($f.Name -match $script:ManagerSensitive -or $f.Name -match '^~\$' -or ($script:ManagerBlockedPaths -and $script:ManagerBlockedPaths.Contains($f.FullName))) { continue }
    $category = switch -Regex ($f.Extension.ToLowerInvariant()) {
      '^\.(jpg|jpeg|png|gif|webp|mp4|mov|mkv|avi|mp3|wav|m4a)$' { 'Media'; break }
      default { 'Beoordelen' }
    }
    if ($category -eq 'Media' -and $f.LastWriteTimeUtc -gt [datetime]::UtcNow.AddHours(-1)) { $category='Beoordelen' }
    $target = if ($category -eq 'Media') { Join-Path $destination $f.Name } else { '' }
    $conflict=$false
    if ($target) { try { $null=Assert-PlainPath $target; $conflict=Test-Path -LiteralPath $target } catch { $conflict=$true } }
    [pscustomobject]@{ Source=$f.FullName; Destination=$target; Category=$category; Size=$f.Length; Ticks=$f.LastWriteTimeUtc.Ticks; Conflict=$conflict }
  }
}
function Invoke-OrganizePlan($Plan,[string]$BackupRoot,[string]$Journal) {
  $backupRoot=Assert-PlainPath $BackupRoot
  if (!(Test-Path -LiteralPath $backupRoot -PathType Container)) { throw 'Back-upmap ontbreekt.' }
  foreach($row in @($Plan | Where-Object Category -eq Media)) {
    $before=Get-Item -LiteralPath $row.Source -Force -ErrorAction Stop
    if ($before.Length -ne $row.Size -or $before.LastWriteTimeUtc.Ticks -ne $row.Ticks) { throw 'Bron gewijzigd na voorstel; batch gestopt.' }
    $backup=Join-Path $backupRoot ([guid]::NewGuid().ToString('N') + '-' + [IO.Path]::GetFileName($row.Source))
    Invoke-VerifiedMove $row.Source $row.Destination $backup $Journal $row
  }
}
function Get-CentreMediaPlan([string]$Data,$Scope,$Config) {
  $destination=Join-Path $Scope.Sources[1] 'Downloads\Media'
  $active=Get-ManagerActiveProgramSnapshot
  $exclusions=@($Config.ExtraUitsluitingen)+@($active.Folders)
  if (Test-ManagerExtraExclusion $destination $exclusions) { throw 'De doelmap voor media is uitgesloten.' }
  $protected=Get-CentreRollbackProtection $Data $Scope $exclusions
  $rules=@(Get-CentreEligibleRules @(Get-CentreRules $Data | Where-Object { $_.Aan -and $_.Goedgekeurd }) $Scope $exclusions)
  foreach ($base in $Scope.Sources) {
    if (Test-ManagerExtraExclusion $base $exclusions) { continue }
    foreach ($action in Get-OrganizePlan $base $destination $exclusions) {
      if ($action.Category -ne 'Media' -or $protected.Contains($action.Source)) { continue }
      $candidate=Get-Item -LiteralPath (Assert-PlainPath $action.Source) -Force -ErrorAction Stop
      if (!(Test-CentreFileMetadata $candidate $Scope $exclusions) -or
          @($rules | Where-Object { Test-CentreRuleMatch $_ $candidate }).Count) { continue }
      $action | Add-Member -NotePropertyName Creation -NotePropertyValue $candidate.CreationTimeUtc.Ticks
      if (Test-CentreStableFile $action 3600) { $action }
    }
  }
}
function Get-CentreMediaReview([object[]]$Actions) {
  $items=@($Actions | Sort-Object Source)
  $conflicts=@($items | Where-Object Conflict).Count + @($items | Group-Object Destination | Where-Object Count -gt 1).Count
  $reserve=[long](($items | Measure-Object Size -Sum).Sum)+64KB*$items.Count
  $revision=if (!$conflicts -and $items.Count -in (1..100) -and $reserve -le 1GB) { Get-CentreRuleRevision $items }
  [pscustomobject]@{Items=$items;Conflicts=$conflicts;Revision=$revision}
}
