#requires -Version 5.1
param([Parameter(Mandatory=$true)][long]$CloudFreeMiB,[Parameter(Mandatory=$true)][string]$OutputPath,[switch]$UitWachtrij)
. (Join-Path $PSScriptRoot 'Modules\Beleid.ps1')
Assert-ManagerPolicy
$ErrorActionPreference='Stop'; $root=$PSScriptRoot
. (Join-Path $root 'Modules\VeiligeActies.ps1'); . (Join-Path $root 'Modules\Scannen.ps1'); . (Join-Path $root 'Modules\VersieBackup.ps1'); . (Join-Path $root 'Modules\BackupPlan.ps1'); . (Join-Path $root 'Modules\Automatisering.ps1'); . (Join-Path $root 'Modules\OneDriveStatus.ps1')
. (Join-Path $root 'Modules\Centrum.ps1')
function SaveResult([string]$Text) { $s=[IO.File]::Open($OutputPath,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None); try { $w=[IO.StreamWriter]::new($s,[Text.UTF8Encoding]::new($true)); try {$w.Write($Text)} finally {$w.Dispose()} } finally {$s.Dispose()} }
$lock=$null
try {
 $data=Join-Path $root 'Gegevens'
 $lock=Open-CentreLock (Join-Path $data 'backup.lock')
 Assert-CentreOnline $data
 if (Test-CentrePaused $data) { exit 2 }
 if ($UitWachtrij) { Take-CentreQuota $data $CloudFreeMiB }
 if ($CloudFreeMiB -le 0 -or $CloudFreeMiB -gt 100000000) { throw 'Geef de actuele vrije cloudruimte in MiB op.' }
 Initialize-ManagerPrivacy $root
 $cfg=Get-Content -Raw -LiteralPath (Join-Path $root 'Gegevens\OneDrive-goedkeuring.json') | ConvertFrom-Json
 Assert-ApprovedBackupConfig $cfg
 $settings=Read-MaintenanceConfig (Join-Path $root 'Gegevens\instellingen.json')
 $oneDrive=[Environment]::GetEnvironmentVariable('OneDrive','User'); if (!$oneDrive) { $oneDrive=$env:OneDrive }
 if (!$oneDrive) { throw 'Lokale OneDrive-map niet gevonden.' }
 $script:ManagerAllowedCloudRoot=$oneDrive
 $null=Assert-PlainPath $oneDrive
 if (!(Test-Path -LiteralPath $oneDrive -PathType Container)) { throw 'Lokale OneDrive-map niet gevonden.' }
 if ($cfg.DoelRelatief -cne 'PC Organisation Manager Back-up' -or [long]$cfg.MaximumBytes -gt 1073741824) { throw 'Back-updoel of limiet wijkt af van de goedkeuring.' }
 $target=Join-Path $oneDrive $cfg.DoelRelatief
 $null=Assert-PlainPath $target
 Assert-ManagerWriteCapacity $target 64KB ([long]$cfg.MaximumBytes)
 Assert-ManagerWriteCapacity $data 2MB 2MB
 if (!(Test-Path -LiteralPath $target)) { [IO.Directory]::CreateDirectory($target) | Out-Null }
 $null=Assert-PlainPath $target
 $plan=New-BackupPlan $cfg @($settings.ExtraUitsluitingen)
 $indexPath=Join-Path $data 'onedrive-incrementeel.json'
 $index=@{}
 $saved=Read-CentreJson $indexPath
 if ($saved.Doel -eq $target) {
   foreach ($record in $saved.Bestanden) { $index[$record.Source]=$record }
 }
 $journal=Join-Path $root 'Gegevens\onedrive-backup.jsonl'
 $pending=@(Get-BackupPendingFiles $plan $index $target $journal)
 $all=$plan.Count
 $plan.Files=$pending
 $plan.EstimatedBytes=[long](($pending | Measure-Object Size -Sum).Sum)
 Assert-ManagerWriteCapacity $target ([Math]::Min([long]$plan.EstimatedBytes,[long]$cfg.MaximumBytes)) ([long]$cfg.MaximumBytes)
 $pause={ Test-CentrePaused $data }
 $onSaved={
   param($entry)
   $record=Get-Content -LiteralPath $journal -Tail 1 -ErrorAction Stop | ConvertFrom-Json
   if ($record.Source -ne $entry.Source -or $record.Event -notin @('BackupComplete','BackupReference')) { throw 'Onverwachte registratie na de back-upactie.' }
   $index[$entry.Source]=[pscustomobject]@{
     Source=$entry.Source;Size=$entry.Size;Ticks=$entry.Ticks;Creation=$entry.Creation
     Versie=[IO.Path]::GetFileName($record.Version);Verwijzing=[IO.Path]::GetFileName($record.Reference)
   }
 }
 try { $complete=Invoke-BackupPlan $plan $cfg $target $journal ($CloudFreeMiB * 1MB) (Get-Date) $pause $onSaved }
 finally { Write-CentreJson $indexPath @{Doel=$target;Bestanden=@($index.Values)} }
 if (!$complete) { exit 2 }
 $status=[ordered]@{Tijd=(Get-Date).ToString('o'); Bestanden=$plan.Count; Overgeslagen=$plan.Skipped; OpslagBytes=(Get-BackupStorageUsage $target); Synchronisatie='niet bevestigd'}
 $statusPath=Join-Path $root 'Gegevens\onedrive-status.json'
 try { $sync=Update-CloudSyncStatus $target $statusPath $status; $syncText="OneDrive meldt $($sync.Gesynchroniseerd) van $($sync.Totaal) back-upbestanden gesynchroniseerd." }
 catch {
   $previous=Read-CentreJson $statusPath
   $status.SyncOnbevestigd=$previous.SyncOnbevestigd
   if ($previous.SyncOnbevestigd -gt 0) { $status.SyncOnbevestigdSinds=Get-CloudSyncUnconfirmedSince $previous $previous.SyncOnbevestigd ([datetimeoffset]::Now) }
   Write-CentreJson $statusPath $status
   $syncText='Synchronisatiestatus niet beschikbaar; controleer OneDrive.'
 }
 SaveResult ("Lokale OneDrive-versies zijn gecontroleerd. Kandidaten: $all; nieuw gecontroleerd: $($pending.Count); overgeslagen: $($plan.Skipped).`r`n$syncText`r`nJournaal: $journal")
} catch { try { SaveResult ("Back-up gestopt: " + $_.Exception.Message + "`r`nEerder gemaakte versies zijn behouden; bekijk het journaal.") } catch {}; exit 1 } finally { if ($lock) { $lock.Dispose() } }
