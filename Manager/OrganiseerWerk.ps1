#requires -Version 5.1
param([switch]$Automatisch,[ValidatePattern('^[a-f0-9]{64}$')][string]$ExpectedRevision,[ValidateRange(1,100)][int]$ExpectedCount=1)
. (Join-Path $PSScriptRoot 'Modules\Beleid.ps1')
Assert-ManagerPolicy
$ErrorActionPreference='Stop'; $root=$PSScriptRoot
. (Join-Path $root 'Modules\VeiligeActies.ps1'); . (Join-Path $root 'Modules\Scannen.ps1'); . (Join-Path $root 'Modules\Organiseren.ps1')
Initialize-ManagerPrivacy $root
. (Join-Path $root 'Modules\Automatisering.ps1')
. (Join-Path $root 'Modules\Centrum.ps1')
. (Join-Path $root 'Modules\Regels.ps1')
$data=Join-Path $root 'Gegevens'
$lock=Open-CentreLock (Join-Path $data 'bestandsacties.lock')
try {
$cfg=Read-MaintenanceConfig (Join-Path $data 'instellingen.json')
if ($cfg.Gepauzeerd) {
  if ($ExpectedRevision) { throw 'Automatisering is gepauzeerd.' }
  exit 2
}
if ($Automatisch -and !$cfg.AutomatischMedia) { 'Automatische media-indeling is uitgeschakeld.'; return }
$scope=Get-CentreRuleScope
$dst=Join-Path $scope.Sources[1] 'Downloads\Media'
$review=Get-CentreMediaReview @(Get-CentreMediaPlan $data $scope $cfg)
$actions=$review.Items
if ($ExpectedRevision -and ($review.Revision -cne $ExpectedRevision -or $actions.Count -ne $ExpectedCount)) {
  throw 'Het mediavoorstel is gewijzigd. Vernieuw de gegevens.'
}
if (!$actions.Count) { 'Geen geschikte bestanden.'; return }
if (@($actions | Group-Object Destination | Where-Object Count -gt 1).Count) { throw 'Meerdere bestanden hebben hetzelfde doel; geen bestanden verplaatst.' }
if (@($actions | Where-Object Conflict).Count) { throw 'Eén of meer doelpaden bestaan al; geen bestanden verplaatst.' }
$id=[guid]::NewGuid().ToString('N'); $backup=Join-Path $root ('Gegevens\backups\'+$id); $journal=Join-Path $root ('Gegevens\acties-'+$id+'.jsonl')
$null=Assert-PlainPath $backup
$null=Assert-PlainPath $journal
$backupBytes=[long](($actions | Measure-Object Size -Sum).Sum)+64KB*$actions.Count
Assert-ManagerWriteCapacity $backup $backupBytes 1GB
$otherVolume=@($actions | Where-Object { [IO.Path]::GetPathRoot($_.Source) -ine [IO.Path]::GetPathRoot($_.Destination) })
if ($otherVolume.Count) {
  $targetBytes=[long](($otherVolume | Measure-Object Size -Sum).Sum)
  if ([IO.Path]::GetPathRoot($backup) -ieq [IO.Path]::GetPathRoot($dst)) { $targetBytes+=$backupBytes }
  Assert-ManagerWriteCapacity $dst $targetBytes 1GB
}
[IO.Directory]::CreateDirectory($backup) | Out-Null
$done=0
foreach ($action in $actions) {
  if (Test-CentrePaused $data) {
    if ($ExpectedRevision) { throw 'Media-indeling onderbroken. Controleer het hersteljournaal.' }
    exit 2
  }
  if (Test-CentreRestoredFile $data $action.Source $action.Ticks $action.Size) { continue }
  Invoke-OrganizePlan @($action) $backup $journal
  $done++
}
"$done bestanden verplaatst. Journaal: $journal"
} finally { $lock.Dispose() }
