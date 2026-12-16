#requires -Version 5.1
param(
  [Parameter(Mandatory=$true)][ValidateRange(1,100000000)][long]$CloudFreeMiB,
  [Parameter(Mandatory=$true)][DateTimeOffset]$QuotaVerifiedUtc
)
$ErrorActionPreference='Stop'
$manager=Split-Path $PSScriptRoot
foreach ($module in 'Beleid','VeiligeActies','VersieBackup','BackupPlan','Centrum','OneDriveStatus') {
  . (Join-Path $manager "Modules\$module.ps1")
}
Assert-ManagerPolicy
$now=[DateTimeOffset]::UtcNow
if ($QuotaVerifiedUtc -gt $now.AddMinutes(1) -or $QuotaVerifiedUtc -lt $now.AddMinutes(-30)) {
  throw 'Actueel, onafhankelijk gecontroleerd OneDrive-quotum is vereist.'
}
$root=[Environment]::GetEnvironmentVariable('OneDrive','User')
if (!$root) { $root=$env:OneDrive }
if (!$root) { throw 'Geen lokaal geregistreerde OneDrive-map.' }
$script:ManagerAllowedCloudRoot=$root
$root=Assert-PlainPath $root
$target=Assert-PlainPath (Join-Path $root 'PCOM-8B4-Proef')
if (Test-Path -LiteralPath $target) { throw 'De afgesproken OneDrive-proefmap bestaat al.' }
$local=Assert-PlainPath (Join-Path $PSScriptRoot ('CloudPraktijk\'+[guid]::NewGuid().ToString('N')))
[void][IO.Directory]::CreateDirectory($local)
$lock=Open-CentreLock (Join-Path $local 'backup.lock')
try {
  $source=Join-Path $local 'synthetisch.txt'
  $journal=Join-Path $local 'back-up.jsonl'
  $proof=Join-Path $local 'bewijs.json'
  Assert-ManagerWriteCapacity $target 1MB 1MB
  New-Item -ItemType Directory -Path $target -ErrorAction Stop | Out-Null
  $quota=[long]($CloudFreeMiB * 1MB)
  $index=@{}
  function Get-SourcePlan {
    $item=Get-Item -LiteralPath (Assert-PlainPath $source)
    [pscustomobject]@{Files=@([pscustomobject]@{Source=$source;Size=$item.Length;Ticks=$item.LastWriteTimeUtc.Ticks;Creation=$item.CreationTimeUtc.Ticks})}
  }
  $hashes=foreach ($version in 1,2) {
    [IO.File]::WriteAllText($source,"PC Organisation Manager 8B.4 synthetische proefversie $version.",[Text.UTF8Encoding]::new($false))
    $plan=Get-SourcePlan
    if (@(Get-BackupPendingFiles $plan $index $target $journal).Count -ne 1) { throw 'Nieuwe versie is niet geselecteerd.' }
    $null=Save-BackupVersion $source $target $journal 1MB $quota
    $record=@(Read-BackupJournal $journal | Where-Object Event -eq BackupComplete)[-1]
    if (!$record -or !(Test-BackupReferenceEvidence $record.Reference $source $record.Hash) -or
        (Get-CheckedHash $record.Version) -ne $record.Hash) { throw 'Versie en verwijzing konden niet worden bevestigd.' }
    $file=$plan.Files[0]
    $index[$source]=@{Size=$file.Size;Ticks=$file.Ticks;Creation=$file.Creation;Versie=[IO.Path]::GetFileName($record.Version);
      Verwijzing=[IO.Path]::GetFileName($record.Reference)}
    if (@(Get-BackupPendingFiles $plan $index $target $journal).Count -ne 0) { throw 'Ongewijzigde versie is opnieuw geselecteerd.' }
    [pscustomobject]@{Nummer=$version;Hash=$record.Hash;Bestand=[IO.Path]::GetFileName($record.Version);Verwijzing=[IO.Path]::GetFileName($record.Reference)}
  }
  if (@($hashes).Count -ne 2 -or $hashes[0].Hash -eq $hashes[1].Hash) { throw 'Twee verschillende versies ontbreken.' }
  Write-CentreJson $proof @{QuotaVrijMiB=$CloudFreeMiB;QuotaGecontroleerd=$QuotaVerifiedUtc.ToUniversalTime().ToString('o');
    CloudMap='PCOM-8B4-Proef';Versies=$hashes;CloudHerstel='Nog niet geverifieerd'}
  "Incrementele proef geslaagd. Lokaal bewijs: $proof"
} finally {
  $lock.Dispose()
  $script:ManagerAllowedCloudRoot=$null
}
