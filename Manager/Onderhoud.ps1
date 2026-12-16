#requires -Version 5.1
param([switch]$Gebeurtenis)
. (Join-Path $PSScriptRoot 'Modules\Beleid.ps1')
Assert-ManagerPolicy
$ErrorActionPreference='Stop'
$root=$PSScriptRoot; $data=Join-Path $root 'Gegevens'
foreach ($name in 'VeiligeActies','Scannen','Automatisering','Centrum','Regels','BackupPlan','OneDriveProfiel','OneDriveStatus','Diagnostiek','CentrumTaken') {
  . (Join-Path $root ('Modules\'+$name+'.ps1'))
}
try { $lock=Open-CentreLock (Join-Path $data 'centrum.lock') }
catch {
  if ($_.Exception.GetBaseException() -is [IO.IOException] -and ($_.Exception.GetBaseException().HResult -band 0xffff) -in @(32,33)) { return }
  throw
}
try {
  $legacy=Read-MaintenanceConfig (Join-Path $data 'instellingen.json')
  if ($legacy.Gepauzeerd) { return }
  $settings=Get-CentreSettings $data
  $profile=Get-CentreProfile $data
  $state=Get-CentreTaskState $data
  $defs=Get-CentreTaskDefinitions $legacy $settings
  $statePath=Join-Path $data 'centrum-status.json'
  $failed=$false; $notify=@()
  $deferral=$null; $sampled=$false
  foreach ($name in $defs.Keys) {
    if (Test-CentrePaused $data) { break }
    $now=[datetimeoffset]::Now
    $row=$state[$name]; $def=$defs[$name]
    $request=Assert-PlainPath (Join-Path $data ('wachtrij\'+$name+'.json'))
    $local=Test-CentreLocalTask $name
    $manual=[IO.File]::Exists($request)
    $manualDate=if ($manual) { [datetimeoffset][IO.File]::GetLastWriteTimeUtc($request) }
    if ($local -and $manual -and $row.AfgehandeldVerzoek -eq $manualDate.ToString('o')) {
      [IO.File]::Delete($request)
      $manual=$false
    }
    if (!$manual -and !$def.Enabled) { continue }
    $fresh=$manual -and (!$row.Laatste -or $manualDate -gt [datetimeoffset]::Parse([string]$row.Laatste))
    if (!$fresh -and $row.Status -eq 'Onbekend') { continue }
    $eventDue=$Gebeurtenis -and $name -eq 'Regels' -and $settings.Watcher -and $row.Status -eq 'Gereed'
    $due=(!$row.Geslaagd -or [datetimeoffset]::Parse([string]$row.Geslaagd).AddMinutes($def.Minutes) -le $now)
    if (!$fresh -and !$eventDue) {
      if ($row.Volgende -and [datetimeoffset]::Parse([string]$row.Volgende) -gt $now) { continue }
      if (!$manual -and !$due -and $row.Status -eq 'Gereed') { continue }
      if ($row.Status -eq 'Mislukt' -and $row.Pogingen -ge $settings.Retries -and !$row.Volgende) { continue }
    }
    if ($fresh) { $row.Pogingen=0 }
    $previous=$row.Resultaat
    $interrupted=$row.Status -eq 'Bezig'
    if ($interrupted -and !$fresh -and (($manual -and $local) -or $name -in @('Organiseren','OneDrive','Integriteit'))) {
      $row.Status='Onbekend'; $row.Volgende=''; $row.Resultaat='Vorige uitvoering onderbroken. Controleer het resultaat voordat je opnieuw aanvraagt.'
      Add-CentreEvent $data $name $row.Status $row.Resultaat -Incident
      if ($manual) { $row | Add-Member -NotePropertyName AfgehandeldVerzoek -NotePropertyValue $manualDate.ToString('o') -Force }
      Write-CentreJson $statePath $state
      if ($manual -and [IO.File]::GetLastWriteTimeUtc($request) -le $manualDate.UtcDateTime) { [IO.File]::Delete($request) }
      continue
    }
    if ($interrupted -and $row.Pogingen -ge $settings.Retries -and !$fresh) {
      $row.Status='Mislukt'; $row.Volgende=''; $row.Resultaat='Het maximum aantal onderbroken pogingen is bereikt.'
      Add-CentreEvent $data $name $row.Status $row.Resultaat -Incident
      Write-CentreJson $statePath $state
      continue
    }
    if ($name -in @('OneDrive','Integriteit') -and ($profile.Modus -ne 'Online' -or $profile.Proef)) { continue }
    if ($def.Heavy -and !$sampled) { $deferral=Get-CentreDeferral $settings; $sampled=$true }
    if ($def.Heavy -and $deferral) {
      $row.Status='Uitgesteld'; $row.Resultaat=$deferral; $row.Volgende=$now.AddMinutes(10).ToString('o')
      if ($fresh) { $row.Laatste=$now.ToString('o') }
      Write-CentreJson $statePath $state
      continue
    }
    $queueLock=$null
    if ($local) {
      try { $queueLock=Open-CentreLock (Join-Path $data 'aanvragen.lock') }
      catch {
        $failure=$_.Exception.GetBaseException()
        if ($failure -is [IO.IOException] -and ($failure.HResult -band 0xffff) -in @(32,33)) { continue }
        throw
      }
    }
    try {
      if ($local -and !$manual -and [IO.File]::Exists($request)) {
        $manual=$true
        $manualDate=[datetimeoffset][IO.File]::GetLastWriteTimeUtc($request)
        $row.Pogingen=0
      }
      $row.Laatste=[datetimeoffset]::Now.ToString('o'); $row.Status='Bezig'; $row.Volgende=''; $row.Pogingen++
      Write-CentreJson $statePath $state
    } finally { if ($queueLock) { $queueLock.Dispose() } }
    try {
      if (Test-CentrePaused $data) {
        $row.Status='Uitgesteld'; $row.Resultaat='Gepauzeerd voordat de taak begon.'
        $row.Pogingen--
        continue
      }
      if ($manual -and $local) { Assert-CentreOutputSpace $data 64MB }
      if ($name -eq 'Regels') { Initialize-ManagerPrivacy $root }
      $result=Invoke-CentreTask $name $root $settings $legacy -Manual:$fresh
      $row.Status=$result.Status; $row.Resultaat=$result.Detail
      if ($row.Status -eq 'Gereed') {
        $row.Geslaagd=[datetimeoffset]::Now.ToString('o'); $row.Pogingen=0
        if ($manual -and [IO.File]::GetLastWriteTimeUtc($request) -le $manualDate.UtcDateTime) {
          if ($local) {
            $row | Add-Member -NotePropertyName AfgehandeldVerzoek -NotePropertyValue $manualDate.ToString('o') -Force
            Write-CentreJson $statePath $state
          }
          [IO.File]::Delete($request)
        }
      } elseif ($row.Status -eq 'Onbekend') {
        $row.Volgende=''
        if ($manual -and [IO.File]::GetLastWriteTimeUtc($request) -le $manualDate.UtcDateTime) { [IO.File]::Delete($request) }
      } else {
        $row.Pogingen=0
        $delay=if ($result.Minutes) {$result.Minutes} elseif ($result.Status -eq 'Wacht op toestemming') {15} else {5}
        $row.Volgende=[datetimeoffset]::Now.AddMinutes($delay).ToString('o')
      }
      if ($row.Resultaat -ne $previous -or $name -ne 'Regels') {
        $quietSync=' OneDrive-synchronisatie is langer dan twee dagen onbevestigd.'
        $incident=$result.Incident -and ([string]$row.Resultaat).Replace($quietSync,'') -ne ([string]$previous).Replace($quietSync,'')
        Add-CentreEvent $data $name $row.Status $row.Resultaat -Incident:$incident
        if ($incident) { $notify+=$name }
      }
    } catch {
      $row.Status=if ($name -eq 'Organiseren') {'Onbekend'} else {'Mislukt'}
      $row.Resultaat=$_.Exception.Message
      if ($row.Status -eq 'Onbekend') { $row.Volgende='' }
      if ($row.Status -ne 'Onbekend' -and $row.Pogingen -lt $settings.Retries) { $row.Volgende=[datetimeoffset]::Now.AddMinutes(5*$row.Pogingen).ToString('o') }
      elseif ($manual -and [IO.File]::GetLastWriteTimeUtc($request) -le $manualDate.UtcDateTime) { [IO.File]::Delete($request) }
      $newIncident=$row.Pogingen -eq 1 -or $row.Pogingen -eq $settings.Retries -or $row.Resultaat -ne $previous
      Add-CentreEvent $data $name $row.Status $row.Resultaat -Incident:$newIncident
      if ($newIncident) { $notify+=$name }
      $failed=$true
    } finally { Write-CentreJson $statePath $state }
  }
  if ($notify.Count -and $settings.Meldingen -and !$settings.Stil) {
    try { Show-CentreNotification ('Aandacht nodig: '+(@($notify | Select-Object -Unique) -join ', ')+'. Bekijk de incidenten in het dashboard.') } catch { Write-Verbose 'Windows-melding niet beschikbaar.' }
  }
  if ($failed) { exit 1 }
} finally { $lock.Dispose() }

