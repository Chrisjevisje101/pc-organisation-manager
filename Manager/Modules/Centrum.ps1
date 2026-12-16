# Persistent settings and task state shared by the dashboard and workers.
function Read-CentreJson([string]$Path) {
  $null=Assert-PlainPath $Path
  if ([IO.File]::Exists($Path)) { Get-Content -Raw -Encoding UTF8 -LiteralPath $Path | ConvertFrom-Json }
}
function Write-CentreJson([string]$Path,$Value,[switch]$KeepPrevious) {
  $null=Assert-PlainPath $Path
  $temp=$Path+'.'+[guid]::NewGuid().ToString('N')+'.new'
  $bytes=($Value | ConvertTo-Json -Depth 12)
  [IO.File]::WriteAllText($temp,$bytes,[Text.UTF8Encoding]::new($false))
  if ([IO.File]::Exists($Path)) {
    $previous=if ($KeepPrevious) { $Path+'.'+[guid]::NewGuid().ToString('N')+'.previous' }
    [IO.File]::Replace($temp,$Path,$previous)
  } else { [IO.File]::Move($temp,$Path) }
}
function Open-CentreLock([string]$Path) {
  $null=Assert-PlainPath $Path
  [IO.File]::Open($Path,'OpenOrCreate','ReadWrite','None')
}
function Get-CentreSettings([string]$Data) {
  $defaults=[ordered]@{
    Watcher=$true; VangnetMinuten=15; StabielSeconden=45; Retries=3
    Stil=$false; AccuUitstellen=$true; CpuGrens=80; Meldingen=$true; Rapport=$true
    CloudBackup=$true; BackupDagen=7; IntegriteitDagen=30; GezondheidMinuten=60
    ExternVolume=''; MinimumVrijMiB=2048
  }
  $saved=Read-CentreJson (Join-Path $Data 'centrum.json')
  if ($saved) {
    foreach ($key in @($defaults.Keys)) {
      if ($saved.PSObject.Properties[$key]) { $defaults[$key]=$saved.$key }
    }
  }
  return $defaults
}
function Test-CentrePaused([string]$Data) {
  (Read-MaintenanceConfig (Join-Path $Data 'instellingen.json')).Gepauzeerd
}
function Get-CentreProfile([string]$Data) {
  $profile=Read-CentreJson (Join-Path $Data 'profiel.json')
  if (!$profile -or ($profile -is [pscustomobject] -and @($profile.PSObject.Properties).Count -eq 0)) {
    return [pscustomobject]@{Modus='Offline'; Windows='Niet toegepast'; Fout='OneDrive-bescherming is nog niet ingesteld.'}
  }
  if ($profile.Modus -notin @('Online','Offline')) { throw 'Ongeldig online/offlineprofiel.' }
  $profile
}
function Assert-CentreOnline([string]$Data) {
  $profile=Get-CentreProfile $Data
  if ($profile.Modus -ne 'Online' -or $profile.Proef) { throw 'Cloudtaken wachten op het onlineprofiel.' }
}
function Get-CentreTaskDefinitions($Legacy,$Settings) {
  [ordered]@{
    Organiseren=@{Enabled=$Legacy.AutomatischMedia;Minutes=1440*$Legacy.OrganiseerIntervalDagen;Heavy=$false}
    Regels=@{Enabled=$true;Minutes=$Settings.VangnetMinuten;Heavy=$false}
    Duplicaten=@{Enabled=$Legacy.AutomatischeDuplicaatScan;Minutes=1440*$Legacy.DuplicaatIntervalDagen;Heavy=$true}
    OpslagArchief=@{Enabled=$false;Minutes=1440;Heavy=$true}
    Hashes=@{Enabled=$false;Minutes=1440;Heavy=$true}
    Rapport=@{Enabled=$Settings.Rapport;Minutes=1440*$Legacy.RapportIntervalDagen;Heavy=$false}
    OneDrive=@{Enabled=$Settings.CloudBackup;Minutes=1440*$Settings.BackupDagen;Heavy=$true}
    Integriteit=@{Enabled=$Settings.CloudBackup;Minutes=1440*$Settings.IntegriteitDagen;Heavy=$true}
    Zelfcontrole=@{Enabled=$true;Minutes=$Settings.GezondheidMinuten;Heavy=$false}
  }
}
function Get-CentreTaskState([string]$Data) {
  $path=Join-Path $Data 'centrum-status.json'
  $stored=Read-CentreJson $path
  $legacy=Read-CentreJson (Join-Path $Data 'onderhoud-status.json')
  $state=[ordered]@{}
  foreach ($name in 'Organiseren','Regels','Duplicaten','OpslagArchief','Hashes','Rapport','OneDrive','Integriteit','Zelfcontrole') {
    $row=[pscustomobject]@{Laatste='';Geslaagd='';Volgende='';Status='Gereed';Pogingen=0;Resultaat=''}
    if ($stored -and $stored.PSObject.Properties[$name]) { $row=$stored.$name }
    elseif ($legacy -and $legacy.PSObject.Properties[$name]) {
      $row.Laatste=$legacy.$name; $row.Geslaagd=$legacy.$name
    }
    $state[$name]=$row
  }
  $state
}
function Test-CentreLocalTask([string]$Task) {
  $Task -cin @('Rapport','Duplicaten','OpslagArchief','Hashes')
}
function Add-CentreRequest([string]$Data,[string]$Task,[switch]$Coalesce) {
  $folder=Join-Path $Data 'wachtrij'
  $null=Assert-PlainPath $folder
  [void][IO.Directory]::CreateDirectory($folder)
  $path=Join-Path $folder ($Task+'.json')
  try {
    $pending=[IO.File]::Open((Assert-PlainPath $path),'CreateNew','Write','None')
    $pending.Dispose()
  } catch {
    $failure=$_.Exception.GetBaseException()
    if ($failure -isnot [IO.IOException] -or ($failure.HResult -band 0xffff) -notin @(32,80,183)) { throw }
    if ($Coalesce) { return $false }
    if (![IO.File]::Exists($path)) { throw }
    [IO.File]::SetLastWriteTimeUtc($path,[datetime]::UtcNow)
  }
  if ($Coalesce) { return $true }
}
function Submit-CentreLocalTask([string]$Data,[string]$Task) {
  if (!(Test-CentreLocalTask $Task)) { throw 'Deze taak valt buiten de lokale wachtrij.' }
  $lock=Open-CentreLock (Join-Path $Data 'aanvragen.lock')
  try {
    Assert-CentreOutputSpace $Data 64MB
    Add-CentreLocalTaskMarker $Data $Task
  } finally { $lock.Dispose() }
}
function Add-CentreLocalTaskMarker([string]$Data,[string]$Task) {
  if (!(Test-CentreLocalTask $Task)) { throw 'Deze taak valt buiten de lokale wachtrij.' }
  $row=(Get-CentreTaskState $Data)[$Task]
  if ($row.Status -eq 'Bezig') {
    try { $executorProbe=Open-CentreLock (Join-Path $Data 'centrum.lock'); $executorProbe.Dispose() }
    catch {
      $failure=$_.Exception.GetBaseException()
      if ($failure -is [IO.IOException] -and ($failure.HResult -band 0xffff) -in @(32,33)) { return $false }
      throw
    }
  }
  Add-CentreRequest $Data $Task -Coalesce
}
function Open-CentreConfigLock([string]$Data) {
  Open-CentreLock (Join-Path $Data 'instellingen.lock')
}
function Update-CentreConfig([string]$Data,[string]$File,$Original,$Changes) {
  $lock=Open-CentreConfigLock $Data
  try {
    $path=Assert-PlainPath (Join-Path $Data $File)
    if ($File -eq 'centrum.json') {
      $current=Get-CentreSettings $Data
      $stored=Read-CentreJson $path
    } else {
      $current=Read-MaintenanceConfig $path
      $stored=$current
    }
    if (!$stored) { $stored=[pscustomobject]@{} }
    $changed=$false
    foreach ($key in $Changes.Keys) {
      $old=ConvertTo-Json -InputObject $Original.$key -Compress
      $new=ConvertTo-Json -InputObject $Changes[$key] -Compress
      if ($new -ceq $old) { continue }
      if ((ConvertTo-Json -InputObject $current.$key -Compress) -cnotin @($old,$new)) {
        throw 'Een instelling is ondertussen gewijzigd. Open de instellingen opnieuw.'
      }
      if ($stored.PSObject.Properties[$key]) { $stored.$key=$Changes[$key] }
      else { $stored | Add-Member -NotePropertyName $key -NotePropertyValue $Changes[$key] }
      $changed=$true
    }
    if ($changed) { Write-CentreJson $path $stored -KeepPrevious }
  } finally { $lock.Dispose() }
}
function Assert-CentreOutputSpace([string]$Data,[long]$Budget) {
  $drive=[IO.DriveInfo]::new([IO.Path]::GetPathRoot((Assert-PlainPath $Data)))
  if (!$drive.IsReady -or $drive.AvailableFreeSpace -lt (128MB+$Budget)) {
    throw 'Onvoldoende vrije ruimte voor de taak en de lokale reserve.'
  }
}
function Set-CentrePause([string]$Data,[bool]$Paused,[switch]$SafeResume) {
  $lock=Open-CentreConfigLock $Data
  try {
    $path=Assert-PlainPath (Join-Path $Data 'instellingen.json')
    $cfg=Read-MaintenanceConfig $path
    if ($cfg.Gepauzeerd -isnot [bool]) { throw 'De pauzestand is onleesbaar.' }
    if ($cfg.Gepauzeerd -eq $Paused) { return }
    if (!$Paused -and $SafeResume) {
      if ($cfg.AutomatischMedia -isnot [bool]) { throw 'De instelling voor automatische media-indeling is onleesbaar.' }
      $profile=Get-CentreProfile $Data
      if ($profile.Modus -eq 'Online') {
        try {
          if ($profile.Proef -or $profile.Windows -ne 'Toegepast') { throw 'Het Online-profiel is niet operationeel bevestigd.' }
          $protocol=Join-Path (Split-Path $Data) 'Profielhelper\Protocol.ps1'
          . (Assert-PlainPath $protocol)
          Assert-ProfileOperationalRelease
        } catch { throw 'Hervatten in het onlineprofiel wacht op vrijgave en een bevestigde profielstand.' }
      }
    }
    $cfg.Gepauzeerd=$Paused
    Write-CentreJson $path $cfg -KeepPrevious
  } finally { $lock.Dispose() }
}
function Get-CentreDeferral($Settings) {
  if ($Settings.Stil) { return 'Stille modus' }
  if ($Settings.AccuUitstellen) {
    Add-Type -AssemblyName System.Windows.Forms
    if ([Windows.Forms.SystemInformation]::PowerStatus.PowerLineStatus -eq 'Offline') { return 'Accuvoeding' }
  }
  try {
    $load=Get-ManagerCpuLoad
    if ($load -ge $Settings.CpuGrens) { return 'Hoge CPU-belasting' }
  } catch { return 'CPU-belasting niet beschikbaar' }
}
function Add-CentreEvent([string]$Data,[string]$Task,[string]$Status,[string]$Detail,[switch]$Incident) {
  $row=@{Tijd=(Get-Date).ToString('o');Taak=$Task;Status=$Status;Melding=$Detail}
  Write-Journal (Assert-PlainPath (Join-Path $Data 'centrum-historie.jsonl')) $row
  if ($Incident) { Write-Journal (Assert-PlainPath (Join-Path $Data 'onderhoud-incidenten.jsonl')) $row }
}
function Add-CentreQuietWarning([string]$Data,[string]$Task,[string]$Detail) {
  Add-CentreEvent $Data $Task 'Waarschuwing' $Detail -Incident
}
function Show-CentreNotification([string]$Message) {
  if (![Environment]::UserInteractive) { return }
  Add-Type -AssemblyName System.Windows.Forms
  Add-Type -AssemblyName System.Drawing
  $icon=[Windows.Forms.NotifyIcon]::new()
  try {
    $icon.Icon=[Drawing.SystemIcons]::Warning
    $icon.Visible=$true
    $icon.ShowBalloonTip(5000,'PC Organisation Manager',$Message,'Warning')
    Start-Sleep -Seconds 5
  } finally { $icon.Dispose() }
}
function Get-CentreQuota([string]$Data) {
  $path=Join-Path $Data 'onedrive-quota.json'
  $quota=Read-CentreJson $path
  if ($quota -and $quota.Status -eq 'Bevestigd' -and [long]$quota.VrijMiB -gt 0) {
    $age=[datetimeoffset]::Now-[datetimeoffset]::Parse([string]$quota.Tijd)
    if ($age.TotalMinutes -ge 0 -and $age.TotalMinutes -le 30) { return $quota }
  }
}
function Take-CentreQuota([string]$Data,[long]$CloudFreeMiB) {
  $path=Join-Path $Data 'onedrive-quota.json'
  $quota=Get-CentreQuota $Data
  if (!$quota -or [long]$quota.VrijMiB -ne $CloudFreeMiB) { throw 'Bevestig de actuele vrije OneDrive-ruimte in het dashboard.' }
  $quota.Status='Gebruikt'
  Write-CentreJson $path $quota
}
function Get-CentreWindowsTask {
  Get-ScheduledTask -TaskName 'PC Organisation Manager - Automation Centre' -ErrorAction Stop
}
function Get-CentreSchedulerResult($Task,$Info,[bool]$FreshWatcher=$false) {
  $code=[long]$Info.LastTaskResult -band 4294967295L
  if ($code -eq 2147750687) { return 'Dubbele start geweigerd' }
  if ($code -eq 2147946720 -and $Task.State -eq 'Running' -and
      $Task.Settings.MultipleInstances -eq 'IgnoreNew' -and $FreshWatcher) { return 'Waarschijnlijk dubbele start geweigerd' }
  if ($code -eq 267011) { return 'Nog niet uitgevoerd' }
  if ($code -eq 267009) { return 'In uitvoering' }
  if ($code -eq 0) { return 'Geen schedulerfout' }
  return "Schedulerresultaat $code"
}
function Get-CentreWatcherStatus($Heartbeat,$Now) {
  if (!$Heartbeat) { return 'Heartbeat ontbreekt' }
  $stamp=[datetimeoffset]::MinValue
  if ($Heartbeat.Tijd -is [datetime] -or $Heartbeat.Tijd -is [datetimeoffset]) { $stamp=[datetimeoffset]$Heartbeat.Tijd }
  elseif (![datetimeoffset]::TryParse([string]$Heartbeat.Tijd,[ref]$stamp)) { return 'Heartbeat ongeldig' }
  if ($stamp -gt $Now) { return 'Heartbeat ongeldig' }
  if (($Now-$stamp).TotalMinutes -gt 3) { return 'Heartbeat verouderd' }
  return 'Heartbeat actueel'
}
function Get-CentreStatusText([string]$Data) {
  $settings=Get-CentreSettings $Data
  $legacy=Read-MaintenanceConfig (Join-Path $Data 'instellingen.json')
  $profile=Get-CentreProfile $Data
  $defs=Get-CentreTaskDefinitions $legacy $settings
  $state=Get-CentreTaskState $Data
  'Profiel: '+$profile.Modus+' | Windows: '+$profile.Windows
  if ($profile.Fout) { $profile.Fout }
  $change=Read-CentreJson (Join-Path $Data 'onedrive-laatste-wijziging.json')
  if ($change -and $change.Fout) { 'Laatste profielwijziging: '+$change.Fout }
  $client=@(Get-Process OneDrive -ErrorAction SilentlyContinue)
  'OneDrive-processen zichtbaar: '+$client.Count
  try { 'OneDrive-opstartvermelding: '+(Get-CentreOneDriveRun).Aanwezig } catch { 'OneDrive-opstartvermelding is niet uitleesbaar.' }
  if ($profile.Modus -eq 'Offline') { 'Cloudtaken staan stil. De netwerkblokkade is padgebonden en vereist controle na een OneDrive-update.' }
  'Algemene pauze: '+$legacy.Gepauzeerd
  $heartbeat=Read-CentreJson (Join-Path $Data 'watcher-status.json')
  $beat=Get-CentreWatcherStatus $heartbeat ([datetimeoffset]::Now)
  try {
    $task=Get-CentreWindowsTask
    'Windows-taak: '+$task.State+' | '+(Get-CentreSchedulerResult $task ($task | Get-ScheduledTaskInfo -ErrorAction Stop) ($beat -eq 'Heartbeat actueel'))
  } catch { 'Windows-taak: ontbreekt of niet uitleesbaar' }
  'Watcher: '+$beat
  if ($heartbeat) { 'Watcher laatst actief: '+$heartbeat.Tijd }
  foreach ($task in $defs.Keys) {
    $row=$state[$task]; $def=$defs[$task]
    $request=[IO.File]::Exists((Join-Path $Data ('wachtrij\'+$task+'.json')))
    $status=if ($legacy.Gepauzeerd) {'Gepauzeerd'} elseif (($request -or $def.Enabled) -and $task -in @('OneDrive','Integriteit') -and $profile.Modus -eq 'Offline') {'Offline'} elseif ($request -and $row.Status -eq 'Gereed') {'In wachtrij'} elseif (!$def.Enabled -and !$request -and !$row.Laatste) {'Uit'} else {$row.Status}
    $next=$row.Volgende
    if (!$next -and $row.Geslaagd) { $next=([datetimeoffset]::Parse([string]$row.Geslaagd)).AddMinutes($def.Minutes).ToString('g') }
    if (!$def.Enabled -and !$request) { $next='—' }
    if (!$next) { $next='bij volgende taakstart' }
    ''
    "$task | $status | laatste: $($row.Laatste) | volgende: $next"
    if ($row.Resultaat) { $row.Resultaat }
  }
}

