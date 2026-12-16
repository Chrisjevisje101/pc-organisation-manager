function Invoke-CentreIntegrity([string]$Data) {
  $lock=Open-CentreLock (Join-Path $Data 'backup.lock')
  try {
    Assert-CentreOnline $Data
    $approval=Read-CentreJson (Join-Path $Data 'OneDrive-goedkeuring.json')
    Assert-ApprovedBackupConfig $approval
    $oneDrive=[Environment]::GetEnvironmentVariable('OneDrive','User')
    if (!$oneDrive) { $oneDrive=$env:OneDrive }
    if (!$oneDrive) { throw 'De lokale OneDrive-map ontbreekt.' }
    $script:ManagerAllowedCloudRoot=$oneDrive
    $target=Assert-PlainPath (Join-Path $oneDrive $approval.DoelRelatief)
    $journal=Assert-PlainPath (Join-Path $Data 'onedrive-backup.jsonl')
    if (![IO.File]::Exists($journal)) { throw 'Er is nog geen back-upjournaal.' }
    $expected=@{}
    foreach ($line in [IO.File]::ReadLines($journal)) {
      if (!$line.Trim()) { continue }
      $row=$line | ConvertFrom-Json
      if ($row.Event -in @('BackupComplete','BackupReference') -and $row.Reference -and $row.Hash -match '^[A-Fa-f0-9]{64}$') {
        $expected[[IO.Path]::GetFileName($row.Reference)]=$row
      }
    }
    if (!$expected.Count) { throw 'Geen afgeronde herstelverwijzingen aangetroffen.' }
    $verified=@{}; $errors=0
    foreach ($name in $expected.Keys) {
      if (Test-CentrePaused $Data) { return @{Status='Uitgesteld';Detail='Integriteitscontrole gepauzeerd.'} }
      $row=$expected[$name]
      $hash=$row.Hash.ToLowerInvariant()
      try {
        $ref=Join-Path $target ('Verwijzingen\'+$name)
        $null=Get-CheckedHash $ref
        $reference=Read-CentreJson $ref
        if ($reference.Version -ne 1 -or $reference.Source -cne $row.Source -or $reference.Sha256 -ine $hash -or
            $reference.DataFile -cne ('Versies/'+$hash+'.version')) { throw 'Herstelverwijzing wijkt af.' }
        if (!$verified.ContainsKey($hash)) {
          $verified[$hash]=(Get-CheckedHash (Join-Path $target ('Versies\'+$hash+'.version'))) -eq $hash
        }
        if (!$verified[$hash]) { throw 'Versiehash wijkt af.' }
      } catch { $errors++ }
    }
    $result="$($expected.Count) herstelverwijzingen, $($verified.Count) unieke versies, $errors niet lokaal verifieerbaar."
    Write-CentreJson (Join-Path $Data 'herstel-status.json') @{Tijd=(Get-Date).ToString('o');Details=$result;Problemen=$errors}
    if ($errors) { throw $result }
    return @{Status='Gereed';Detail=$result}
  } finally { $script:ManagerAllowedCloudRoot=$null; $lock.Dispose() }
}
function Invoke-CentreHealth([string]$Data,$Settings) {
  $issues=[Collections.Generic.List[string]]::new()
  $scope=Get-CentreRuleScope
  $legacy=Read-MaintenanceConfig (Join-Path $Data 'instellingen.json')
  foreach ($path in @($scope.Sources)+@($scope.Destination)) {
    if (Test-ManagerExtraExclusion $path @($legacy.ExtraUitsluitingen)) { continue }
    try { if (![IO.Directory]::Exists((Assert-PlainPath $path))) { $issues.Add("Map niet bereikbaar: $path") } }
    catch { $issues.Add("Mapcontrole mislukt: $path") }
  }
  $state=Get-CentreTaskState $Data
  $defs=Get-CentreTaskDefinitions $legacy $Settings
  foreach ($task in 'Organiseren','Duplicaten','Rapport','OneDrive','Integriteit') {
    $row=$state[$task]; $def=$defs[$task]
    if ($def.Enabled -and $row.Status -notin @('Wacht op toestemming','Uitgesteld') -and $row.Geslaagd -and
        [datetimeoffset]::Parse([string]$row.Geslaagd).AddMinutes($def.Minutes*2) -lt [datetimeoffset]::Now) { $issues.Add("Achterstallig: $task.") }
  }
  foreach ($drive in [IO.DriveInfo]::GetDrives()) {
    if ($drive.DriveType -eq 'Fixed' -and $drive.IsReady -and $drive.AvailableFreeSpace -lt ([long]$Settings.MinimumVrijMiB*1MB)) {
      $issues.Add("Weinig vrije ruimte op $($drive.Name).")
    }
  }
  $beat=Get-CentreWatcherStatus (Read-CentreJson (Join-Path $Data 'watcher-status.json')) ([datetimeoffset]::Now)
  if ($beat -ne 'Heartbeat actueel') { $issues.Add($beat + '.') }
  try {
    $task=Get-CentreWindowsTask
    if ($task.State -eq 'Disabled' -or $task.Actions.Count -ne 1 -or $task.Actions[0].Arguments -notmatch 'AutomationWatcher\.ps1') {
      $issues.Add('De Windows-watchertaak is uitgeschakeld of gewijzigd.')
    } else {
      $info=$task | Get-ScheduledTaskInfo -ErrorAction Stop
      $result=Get-CentreSchedulerResult $task $info ($beat -eq 'Heartbeat actueel')
      if ($result -like 'Schedulerresultaat *') { $issues.Add("Windows-watchertaak: $result.") }
    }
  } catch { $issues.Add('De Windows-watchertaak ontbreekt of is niet uitleesbaar.') }
  try {
    $old=Get-ScheduledTask -TaskName 'PC Organisation Manager - Maandrapport' -ErrorAction Stop
    if ($old.State -eq 'Disabled' -or $old.Actions[0].Arguments -notmatch 'Onderhoud\.ps1') { $issues.Add('De bestaande onderhoudstaak is uitgeschakeld of gewijzigd.') }
    $info=$old | Get-ScheduledTaskInfo -ErrorAction Stop
    $result=Get-CentreSchedulerResult $old $info
    if ($result -like 'Schedulerresultaat *') { $issues.Add("Bestaande onderhoudstaak: $result.") }
  } catch { $issues.Add('De bestaande onderhoudstaak ontbreekt of is niet uitleesbaar.') }
  $syncWarning=$null
  $profile=Get-CentreProfile $Data
  if ($profile.Modus -eq 'Offline') {
    if ($profile.Windows -ne 'Gecontroleerd') { $issues.Add('Offlinebescherming van OneDrive is niet bevestigd.') }
    if (@(Get-CentreOneDriveProcesses).Count -or (Get-CentreOneDriveRun).Aanwezig) { $issues.Add('OneDrive draait of staat in de opstartlijst terwijl het offlineprofiel actief is.') }
    if ($profile.Windows -eq 'Gecontroleerd') {
      try {
        $executables=@(Get-CentreOneDriveExecutables)
        $startup=Get-CentreOneDriveStartupTask $executables
        if ($startup -and $startup.State -ne 'Disabled') { $issues.Add('OneDrive-opstarttaak is opnieuw ingeschakeld.') }
        if (!(Test-CentreFirewallCoverage @(Get-CentreFirewallRules $executables))) { $issues.Add('De effectieve OneDrive-netwerkblokkade is niet bevestigd.') }
      } catch { $issues.Add('De effectieve OneDrive-netwerkblokkade is niet uitleesbaar.') }
    }
  } else {
    if (!@(Get-CentreOneDriveProcesses).Count) { $issues.Add('OneDrive-proces ontbreekt in het onlineprofiel.') }
    $syncPath=Join-Path $Data 'onedrive-status.json'
    $sync=Read-CentreJson $syncPath
    if ($sync -and @(Get-CentreOneDriveProcesses).Count) {
      $cloudLock=$null
      try {
        $cloudLock=Open-CentreLock (Join-Path $Data 'backup.lock')
        Assert-CentreOnline $Data
        $approval=Read-CentreJson (Join-Path $Data 'OneDrive-goedkeuring.json')
        Assert-ApprovedBackupConfig $approval
        $oneDrive=[Environment]::GetEnvironmentVariable('OneDrive','User')
        if (!$oneDrive) { $oneDrive=$env:OneDrive }
        if (!$oneDrive) { throw 'De lokale OneDrive-map ontbreekt.' }
        $script:ManagerAllowedCloudRoot=$oneDrive
        $null=Update-CloudSyncStatus (Join-Path $oneDrive $approval.DoelRelatief) $syncPath
        $sync=Read-CentreJson $syncPath
      } catch {
        if ($cloudLock) { $issues.Add('OneDrive-synchronisatiestatus kon niet worden ververst.') }
      } finally {
        $script:ManagerAllowedCloudRoot=$null
        if ($cloudLock) { $cloudLock.Dispose() }
      }
    }
    if ($sync -and ($sync.SyncFouten -gt 0 -or $sync.SyncOntbrekend -gt 0)) { $issues.Add('De laatst gecontroleerde OneDrive-status bevat synchronisatiefouten of ontbrekende objecten.') }
    if ($sync -and $sync.SyncGecontroleerd -and [datetimeoffset]::Parse([string]$sync.SyncGecontroleerd).AddDays(2) -lt [datetimeoffset]::Now) { $issues.Add('De synchronisatiestatus is verouderd.') }
    if (Test-CloudSyncLongUnconfirmed $sync ([datetimeoffset]::Now)) {
      $syncWarning='OneDrive-synchronisatie is langer dan twee dagen onbevestigd.'
      if (!$state.Zelfcontrole.Resultaat -or !$state.Zelfcontrole.Resultaat.EndsWith($syncWarning)) {
        Add-CentreQuietWarning $Data 'Zelfcontrole' $syncWarning
      }
    }
  }
  if (Test-Path -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired') { $issues.Add('Windows Update meldt een benodigde herstart.') }
  try {
    $failures=@(Get-WinEvent -FilterHashtable @{LogName='Application';ProviderName='Application Error';Id=1000;StartTime=(Get-Date).AddDays(-1)} -MaxEvents 5 -ErrorAction Stop)
    if ($failures.Count -ge 3) { $issues.Add('Windows registreerde minstens drie softwarecrashes in de afgelopen 24 uur. Bekijk Systeem → Diagnostiek.') }
  } catch { Write-Verbose 'Geen softwarecrashes gevonden of het logboek is niet uitleesbaar.' }
  $external='Detectie uit.'
  if ($Settings.ExternVolume) {
    $found=@([IO.DriveInfo]::GetDrives() | Where-Object { $_.IsReady -and $_.DriveType -in @('Removable','Fixed') -and $_.VolumeLabel -eq $Settings.ExternVolume })
    $external=if ($found.Count -eq 1) {"Extern volume gezien: $($found[0].Name)"} elseif ($found.Count) {'Volumenaam is niet uniek.'} else {'Extern volume niet aangetroffen.'}
  }
  $detail=if ($issues.Count) { $issues -join ' ' } else {'Geen afwijkingen bij de uitgevoerde controles.'}
  $summary="$detail $external"
  if ($syncWarning) { $summary+=" $syncWarning" }
  @{Status='Gereed';Detail=$summary;Incident=($issues.Count -gt 0)}
}
function Invoke-CentreTask([string]$Name,[string]$Root,$Settings,$Legacy,[switch]$Manual) {
  $data=Join-Path $Root 'Gegevens'
  $child=@()
  $output=''
  $result='Voltooid.'
  switch ($Name) {
    Organiseren {
      $child=@('OrganiseerWerk.ps1','-Automatisch')
    }
    Regels {
      $fileLock=Open-CentreLock (Join-Path $data 'bestandsacties.lock')
      try {
        $current=Read-MaintenanceConfig (Assert-PlainPath (Join-Path $data 'instellingen.json'))
        if ($current.Gepauzeerd) { return @{Status='Uitgesteld';Detail='Gepauzeerd vóór beoordeling van de regels.'} }
        $rules=@(Get-CentreRules $data | Where-Object { $_.Aan -and $_.Goedgekeurd })
        if (!$rules.Count) { return @{Status='Gereed';Detail='Geen goedgekeurde regels ingeschakeld.'} }
        $scope=Get-CentreRuleScope
        $active=Get-ManagerActiveProgramSnapshot
        $changes=Invoke-CentreRules $data $scope $rules (@($current.ExtraUitsluitingen)+@($active.Folders)) $Settings.StabielSeconden $Settings.Retries -Manual:$Manual
      }
      finally { $fileLock.Dispose() }
      if ($changes.Wacht) { return @{Status='Uitgesteld';Detail=$changes.Detail;Minutes=[Math]::Max(1,[Math]::Ceiling($Settings.StabielSeconden/60));Incident=$changes.Incident} }
      return @{Status='Gereed';Detail=$changes.Detail;Incident=$changes.Incident}
    }
    Duplicaten {
      $output=Join-Path $data ('automatische-duplicaten-'+[guid]::NewGuid().ToString('N')+'.txt')
      $child=@('ScanWerk.ps1','-Mode','Duplicaten','-OutputPath',$output,'-Automatisch')
    }
    {$_ -in @('OpslagArchief','Hashes')} {
      $output=Join-Path $data ('resultaat-'+[guid]::NewGuid().ToString('N')+'.txt')
      $mode=if ($Name -eq 'Hashes') {'Duplicaten'} else {'OpslagArchief'}
      $child=@('ScanWerk.ps1','-Mode',$mode,'-OutputPath',$output,'-Automatisch')
      if ($Name -eq 'Hashes') { $child+='-OpnieuwHashen' }
    }
    Rapport { $child=@('Manager.ps1','-Rapport') }
    OneDrive {
      if (!@(Get-CentreOneDriveProcesses).Count) { return @{Status='Uitgesteld';Detail='Start OneDrive onder het gewone Windows-account.';Incident=$true} }
      $quota=Get-CentreQuota $data
      if (!$quota) { return @{Status='Wacht op toestemming';Detail='Bevestig de actuele vrije OneDrive-ruimte in het dashboard.';Incident=$true} }
      $output=Join-Path $data ('resultaat-backup-'+[guid]::NewGuid().ToString('N')+'.txt')
      $child=@('BackupWerk.ps1','-CloudFreeMiB',([long]$quota.VrijMiB),'-OutputPath',$output,'-UitWachtrij')
    }
    Integriteit { return Invoke-CentreIntegrity $data }
    Zelfcontrole { return Invoke-CentreHealth $data $Settings }
  }
  $path=Join-Path $Root $child[0]
  $args=@($child | Select-Object -Skip 1)
  $lines=@(& powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File $path @args)
  if ($LASTEXITCODE -eq 2) { return @{Status='Uitgesteld';Detail='Gepauzeerd op een veilige grens.'} }
  if ($LASTEXITCODE -eq 3) { return @{Status='Uitgesteld';Detail='Een andere uitvoering houdt het taakslot vast.'} }
  if ($LASTEXITCODE -ne 0) {
    if ($Name -eq 'Organiseren') {
      return @{Status='Onbekend';Detail='Uitkomst van media-indeling onbevestigd. Controleer het hersteljournaal voordat je opnieuw aanvraagt.';Incident=$true}
    }
    if ($output -and [IO.File]::Exists($output)) { throw (Get-Content -LiteralPath $output -TotalCount 1 -Encoding UTF8) }
    throw "$Name gaf afsluitcode $LASTEXITCODE."
  }
  if ($output) {
    $summary=@(Get-Content -LiteralPath $output -TotalCount 7 -Encoding UTF8)
    if ($Name -in @('Duplicaten','Hashes','OpslagArchief')) {
      $result=($summary | Select-Object -Skip 5 -First 1) -join ' '
      if ($result -match '(?:hashfouten|niet-toegankelijke mappen): [1-9][0-9]*') {
        Add-CentreQuietWarning $data $Name 'Scan bevat waarschuwingen. Bekijk het scanrapport.'
      }
    }
    else { $result=$summary -join ' ' }
    $result+=' Bestand: '+[IO.Path]::GetFileName($output)
  } elseif ($lines.Count) { $result=$lines -join ' ' }
  return @{Status='Gereed';Detail=$result}
}

