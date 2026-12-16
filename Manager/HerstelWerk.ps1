#requires -Version 5.1
param([Parameter(Mandatory=$true)][string]$Journal,[ValidatePattern('^[a-fA-F0-9]{64}$')][string]$ExpectedHash)
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot 'Modules\Beleid.ps1')
Assert-ManagerPolicy
$root=$PSScriptRoot
foreach ($module in 'VeiligeActies','Scannen','Automatisering','Centrum','Regels') { . (Join-Path $root "Modules\$module.ps1") }
Initialize-ManagerPrivacy $root
$data=Join-Path $root 'Gegevens'
$lock=Open-CentreLock (Join-Path $data 'bestandsacties.lock')
try {
  $cfg=Read-MaintenanceConfig (Join-Path $data 'instellingen.json')
  $active=Get-ManagerActiveProgramSnapshot
  $exclude=@($cfg.ExtraUitsluitingen)+@($active.Folders)
  $path=[IO.Path]::GetFullPath($Journal)
  if ([IO.Path]::GetDirectoryName($path) -ne $data -or [IO.Path]::GetFileName($path) -notmatch '^acties-([a-f0-9]{32})\.jsonl$') {
    throw 'Geen geldig managerjournaal.'
  }
  $batch=$Matches[1]
  if ($ExpectedHash) {
    $item=Get-Item -LiteralPath (Assert-PlainPath $path) -Force -ErrorAction Stop
    if ($item.Length -gt 262144 -or (Get-CheckedHash $path) -ine $ExpectedHash) { throw 'De getoonde batch is gewijzigd. Vernieuw de gegevens.' }
  }
  $records=@(Read-CentreMoveJournal $path)
  $scope=Get-CentreRuleScope
  $destAllowed=$scope.Destination+'\'
  $backupBase=Join-Path $data ('backups\'+$batch)
  $moves=@($records | Where-Object Event -in @('MoveIntent','MoveComplete'))
  foreach ($r in $moves) {
    $source=[IO.Path]::GetFullPath($r.Source)
    $destination=[IO.Path]::GetFullPath($r.Destination)
    $backup=[IO.Path]::GetFullPath($r.Backup)
    if ($r.Hash -notmatch '^[a-fA-F0-9]{64}$' -or
        [IO.Path]::GetDirectoryName($source) -notin $scope.Sources -or !$destination.StartsWith($destAllowed,[StringComparison]::OrdinalIgnoreCase) -or
        [IO.Path]::GetDirectoryName($destination) -in $scope.Sources -or [IO.Path]::GetDirectoryName($backup) -ne $backupBase -or
        [IO.Path]::GetFileName($destination) -ne [IO.Path]::GetFileName($source) -or
        $source -match $script:ManagerExclude -or $destination -match $script:ManagerExclude -or
        [IO.Path]::GetFileName($source) -match $script:ManagerSensitive -or $script:ManagerBlockedPaths.Contains($source) -or
        $script:ManagerBlockedHashes.Contains([string]$r.Hash) -or (Test-ManagerExtraExclusion $source $exclude) -or
        (Test-ManagerExtraExclusion $destination $exclude)) { throw 'Journaal bevat een uitgesloten pad of bestand.' }
    $r.Source=Assert-PlainPath $source
    $r.Destination=Assert-PlainPath $destination
    $r.Backup=Assert-PlainPath $backup
  }
  $done=@($moves | Where-Object Event -eq MoveComplete)
  foreach ($intent in $moves | Where-Object Event -eq MoveIntent) {
    if (@($done | Where-Object { $_.Source -eq $intent.Source -and $_.Destination -eq $intent.Destination -and $_.Hash -eq $intent.Hash }).Count) { continue }
    if (![IO.File]::Exists($intent.Source) -and [IO.File]::Exists($intent.Destination) -and [IO.File]::Exists($intent.Backup)) {
      if ((Get-CheckedHash $intent.Destination) -ne $intent.Hash -or (Get-CheckedHash $intent.Backup) -ne $intent.Hash) { throw 'Onderbroken actie wijkt af. Controleer het journaal handmatig.' }
      $intent.Event='MoveComplete'
      Write-Journal $path $intent
      $done+=@($intent)
    } elseif (![IO.File]::Exists($intent.Source) -or [IO.File]::Exists($intent.Destination)) {
      throw 'Onderbroken actie heeft een onduidelijke bron- of doelstatus. Controleer het journaal handmatig.'
    }
  }
  if (!$done.Count) { throw 'Geen voltooide of verifieerbare onderbroken verplaatsingen om te herstellen.' }
  [array]::Reverse($done)
  $restored=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
  foreach ($r in $records | Where-Object Event -eq RollbackComplete) {
    $original=@($done | Where-Object { $_.Source -eq $r.Source -and $_.Destination -eq $r.Destination -and $_.Hash -eq $r.Hash })
    if ($original.Count -ne 1 -or !$restored.Add($r.Source)) { throw 'Herstelregistratie is inconsistent.' }
    if ([IO.File]::Exists($original[0].Source) -and (Get-CheckedHash $original[0].Source) -eq $r.Hash) {
      Add-CentreRestoredFile $data $original[0].Source
    }
  }
  $count=0
  foreach ($move in $done | Where-Object { !$restored.Contains($_.Source) }) {
    $rollback=@($records | Where-Object { $_.Event -eq 'RollbackIntent' -and $_.Source -eq $move.Source -and $_.Destination -eq $move.Destination -and $_.Hash -eq $move.Hash })
    if ($rollback.Count -and [IO.File]::Exists($move.Source) -and ![IO.File]::Exists($move.Destination) -and
        (Get-CheckedHash $move.Source) -eq $move.Hash -and (Get-CheckedHash $move.Backup) -eq $move.Hash) {
      Write-Journal $path @{Event='RollbackComplete';Source=$move.Source;Destination=$move.Destination;Hash=$move.Hash;Time=(Get-Date).ToString('o')}
    } else { Undo-VerifiedMove $move $path }
    Add-CentreRestoredFile $data $move.Source
    $count++
  }
  "$count bestanden hersteld; back-up behouden."
} finally { $lock.Dispose() }

