function Get-CentreOneDriveExecutables {
  $known=@(
    (Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'Microsoft\OneDrive\OneDrive.exe'),
    (Join-Path $env:ProgramFiles 'Microsoft OneDrive\OneDrive.exe')
  )
  if (${env:ProgramFiles(x86)}) { $known+=(Join-Path ${env:ProgramFiles(x86)} 'Microsoft OneDrive\OneDrive.exe') }
  foreach ($path in @($known | Select-Object -Unique)) {
    if (![IO.File]::Exists($path)) { continue }
    $null=Assert-PlainPath $path
    $sign=Get-AuthenticodeSignature -LiteralPath $path
    if ($sign.Status -ne 'Valid' -or $sign.SignerCertificate.Subject -notmatch '(^|,\s*)O=Microsoft Corporation(,|$)') { throw 'De OneDrive-installatie kon niet als Microsoft-programma worden geverifieerd.' }
    $path
  }
}
function Get-CentreOneDriveProcesses {
  $session=[Diagnostics.Process]::GetCurrentProcess().SessionId
  Get-Process -Name OneDrive -ErrorAction SilentlyContinue | Where-Object SessionId -eq $session
}
function Get-CentreOneDriveRun {
  $key=[Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Software\Microsoft\Windows\CurrentVersion\Run')
  if (!$key) { return [pscustomobject]@{Aanwezig=$false;Waarde='';Type=''} }
  try {
    $present=$key.GetValueNames() -contains 'OneDrive'
    $value=''; $kind=''
    if ($present) {
      $value=$key.GetValue('OneDrive',$null,[Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
      $kind=[string]$key.GetValueKind('OneDrive')
      if ($kind -notin @('String','ExpandString')) { throw 'Onverwacht type van de OneDrive-opstartvermelding.' }
    }
    [pscustomobject]@{Aanwezig=$present;Waarde=$value;Type=$kind}
  } finally { $key.Dispose() }
}
function Set-CentreOneDriveRun($Original) {
  $key=[Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Software\Microsoft\Windows\CurrentVersion\Run',$true)
  if (!$key) { throw 'De bestaande Windows-opstartsleutel is niet schrijfbaar.' }
  try {
    if ($Original -and $Original.Aanwezig) {
      $key.SetValue('OneDrive',[string]$Original.Waarde,[Microsoft.Win32.RegistryValueKind]$Original.Type)
    } else { $key.DeleteValue('OneDrive',$false) }
  } finally { $key.Dispose() }
}
function Get-CentreOneDriveStartupTask([string[]]$Executables,[switch]$RequireRead) {
  $identity=[Security.Principal.WindowsIdentity]::GetCurrent()
  if ($RequireRead) {
    try { $task=Get-ScheduledTask -TaskPath '\' -TaskName ('OneDrive Startup Task-'+$identity.User.Value) -ErrorAction Stop }
    catch {
      if ($_.CategoryInfo.Category -eq 'ObjectNotFound') { return }
      throw
    }
  } else {
    $task=Get-ScheduledTask -TaskPath '\' -TaskName ('OneDrive Startup Task-'+$identity.User.Value) -ErrorAction SilentlyContinue
  }
  if (!$task) { return }
  if ($task.Principal.UserId -notin @($identity.Name,$identity.User.Value,($identity.Name -split '\\')[-1]) -or $task.Actions.Count -ne 1) {
    throw 'De gevonden OneDrive-opstarttaak heeft een onverwachte eigenaar of actie.'
  }
  $action=$task.Actions[0]
  $exe=Assert-PlainPath ([Environment]::ExpandEnvironmentVariables($action.Execute.Trim('"')))
  if ($exe -notin $Executables) {
    $launcher=[IO.Path]::GetFileName($exe)
    $install=[IO.Path]::GetDirectoryName([IO.Path]::GetDirectoryName($exe))
    if ($launcher -ne 'OneDriveLauncher.exe' -or $action.Arguments -ne '/startInstances' -or
        (Join-Path $install 'OneDrive.exe') -notin $Executables) { throw 'Onverwachte opdracht in de OneDrive-opstarttaak.' }
    $sign=Get-AuthenticodeSignature -LiteralPath $exe
    if ($sign.Status -ne 'Valid' -or $sign.SignerCertificate.Subject -notmatch '(^|,\s*)O=Microsoft Corporation(,|$)') { throw 'OneDrive Launcher is niet als Microsoft-programma geverifieerd.' }
  } elseif ($action.Arguments.Trim() -notin @('/background','')) {
    throw 'Onverwachte argumenten in de OneDrive-opstarttaak.'
  }
  return $task
}
function Get-CentreFirewallRules([string[]]$Executables) {
  $sid=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value
  $sha=[Security.Cryptography.SHA256]::Create()
  try {
    foreach ($path in $Executables) {
      $hash=[BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($path.ToUpperInvariant()))).Replace('-','').Substring(0,20)
      foreach ($direction in 'Outbound','Inbound') {
        [pscustomobject]@{Name="PCOM-OneDrive-$sid-$hash-$direction";Path=$path;Direction=$direction}
      }
    }
  } finally { $sha.Dispose() }
}
function Get-CentreStartupTaskSignature($Task) {
  if (!$Task) { return '' }
  $action=@($Task.Actions)[0]
  ConvertTo-Json -Compress -InputObject @([string]$Task.TaskPath,[string]$Task.TaskName,
    [string]$Task.Principal.UserId,[string]$action.Execute,[string]$action.Arguments,[string]$action.WorkingDirectory)
}
function Get-CentreFirewallRuleForChange([string]$Name,[string]$Store) {
  try { Get-NetFirewallRule -Name $Name -PolicyStore $Store -ErrorAction Stop }
  catch { if ($_.CategoryInfo.Category -ne 'ObjectNotFound') { throw } }
}
function Test-CentreFirewallRule($Wanted,$Actual) {
  if (!$Actual -or $Actual.Group -ne 'PC Organisation Manager OneDrive' -or $Actual.Direction -ne $Wanted.Direction -or $Actual.Action -ne 'Block') { return $false }
  $filters=@($Actual | Get-NetFirewallApplicationFilter -ErrorAction Stop)
  return ($filters.Count -eq 1 -and $filters[0].Program -ieq $Wanted.Path)
}
function Test-CentreFirewallCoverage($Rules) {
  if (!$Rules.Count) { return $false }
  $profiles=@(Get-NetFirewallProfile -PolicyStore ActiveStore -ErrorAction Stop)
  if ((Get-Service MpsSvc -ErrorAction Stop).Status -ne 'Running' -or $profiles.Count -ne 3 -or @($profiles | Where-Object { $_.Enabled -ne 'True' -or $_.AllowLocalFirewallRules -eq 'False' }).Count) { return $false }
  foreach ($rule in $Rules) {
    $active=Get-CentreFirewallRuleForChange $rule.Name ActiveStore
    if (!(Test-CentreFirewallRule $rule $active) -or $active.Enabled -ne 'True' -or $active.Profile -ne 'Any' -or $active.PrimaryStatus -ne 'OK') { return $false }
  }
  return $true
}
function Get-CentreWindowsProfileEvidence {
  $policy='Onbekend'
  $startup='Onbekend'
  $checked=$null
  $executables=@()
  try { $executables=@(Get-CentreOneDriveExecutables) } catch { Write-Verbose 'OneDrive-installatie kon niet worden geverifieerd.' }
  if ($executables.Count) {
    try {
      $expected=@(Get-CentreFirewallRules $executables)
      $coverage=Test-CentreFirewallCoverage $expected
      if ($coverage) {
        $policy='Blokkade voor bekende paden bevestigd'
      } else {
        $rulesFound=@(foreach ($rule in $expected) {
          Get-CentreFirewallRuleForChange $rule.Name ActiveStore
          Get-CentreFirewallRuleForChange $rule.Name PersistentStore
        })
        $policy=if ($rulesFound.Count) {'Dekking niet bevestigd'} else {'Geen Manager-regels voor bekende paden'}
      }
      $checked=[DateTimeOffset]::UtcNow.ToString('o')
    } catch { Write-Verbose 'Effectief firewallbeleid kon niet worden uitgelezen.' }
    try {
      $task=Get-CentreOneDriveStartupTask $executables -RequireRead
      $startup=if (!$task) {'Geen bijbehorende taak gevonden'} elseif ($task.State -eq 'Disabled') {'Uitgeschakeld'} else {'Ingeschakeld'}
    } catch { Write-Verbose 'Aanmeldtaak kon niet worden bevestigd.' }
  }
  [pscustomobject]@{
    Firewall=$policy;Opstarttaak=$startup;Gecontroleerd=$checked
    Bereik='Manager-firewallregels voor bekende Microsoft OneDrive-paden. Nieuwe paden na een update vragen hercontrole.'
  }
}
function Get-CentreClientCommandPath([string]$Data,[string]$Token) {
  if ($Token -notmatch '^[a-f0-9]{32}$') { throw 'Geen geldig verzoek van de gewone Windows-sessie.' }
  Assert-PlainPath (Join-Path $Data ('onedrive-client-'+$Token+'.json'))
}
function Invoke-CentreClientCommand([string]$Data,[string]$Token,[ValidateSet('Stop','Start')][string]$Action) {
  $wanted=$Action -eq 'Start'
  if ((@(Get-CentreOneDriveProcesses).Count -gt 0) -eq $wanted) { return }
  $path=Get-CentreClientCommandPath $Data $Token
  Write-CentreJson $path @{Actie=$Action;Id=[guid]::NewGuid().ToString('N')}
  for ($i=0; $i -lt 24; $i++) {
    Start-Sleep -Milliseconds 500
    if ((@(Get-CentreOneDriveProcesses).Count -gt 0) -eq $wanted) { return }
  }
  throw "OneDrive bevestigde de opdracht $Action onder het gewone Windows-account niet."
}
function Set-CentreProfileCheckpoint([string]$Path,$Transition,[string]$Step,[switch]$Verified) {
  if ($Verified) {
    $Transition.Bevestigd=@($Transition.Bevestigd)+@($Step)
    $Transition.Bezig=''
  } else {
    $Transition.Bezig=$Step
  }
  $Transition.Tijd=[DateTimeOffset]::UtcNow.ToString('o')
  Write-CentreJson $Path $Transition
}
function Set-CentreWindowsProfile([string]$Data,[ValidateSet('Online','Offline')][string]$Mode,[switch]$RestoreOriginal,[scriptblock]$ClientCommand,[switch]$Proef) {
  if (!$ClientCommand) { throw 'Geen geverifieerd kanaal naar de gewone Windows-sessie.' }
  $profilePath=Join-Path $Data 'profiel.json'
  $backupPath=Join-Path $Data 'onedrive-windows-herstel.json'
  $transitionPath=Join-Path $Data 'onedrive-windows-voortgang.json'
  $lock=Open-CentreLock (Join-Path $Data 'backup.lock')
  try {
    $previous=Read-CentreJson $transitionPath
    if ($previous -and !$previous.Voltooid -and !$RestoreOriginal) {
      throw 'Vorige profielwijziging is onderbroken. Beoordeel eerst expliciet Windows-herstel.'
    }
    $executables=@(Get-CentreOneDriveExecutables)
    if (!$executables.Count) { throw 'Geen geverifieerde OneDrive-installatie gevonden.' }
    $rules=@(Get-CentreFirewallRules $executables)
    $startup=Get-CentreOneDriveStartupTask $executables -RequireRead
    $startupSignature=Get-CentreStartupTaskSignature $startup
    $original=Read-CentreJson $backupPath
    if (!$original -and $RestoreOriginal) {
      # A retry after losing the final reply is safe only when the protected journal proves restoration.
      if ($previous.Mode -cne 'Herstel' -or $previous.Voltooid -isnot [bool] -or !$previous.Voltooid -or
          $previous.Bezig -cne '' -or ($previous.Bevestigd -join '|') -cne 'Manager|Run|Aanmeldtaak|Firewall|Client|Profiel') {
        throw 'Er is geen verifieerbaar herstelpunt of voltooid herstelbewijs.'
      }
      return
    }
    $run=Get-CentreOneDriveRun
    $processes=@(Get-CentreOneDriveProcesses)
    if (@($processes | Where-Object {$_.Path -notin $executables}).Count) { throw 'OneDrive draait vanaf een onbekend pad.' }
    if (!$original) {
      foreach ($rule in $rules) {
        if (Get-CentreFirewallRuleForChange $rule.Name PersistentStore) { throw 'De Windows-firewall bevat al een gelijknamige regel.' }
      }
      $original=[pscustomobject]@{Run=$run;Draaide=($processes.Count -gt 0);Opstarttaak=([bool]$startup);OpstarttaakAan=($startup -and $startup.State -ne 'Disabled');OpstarttaakSignatuur=$startupSignature;Installatiepaden=$executables;Profiel=(Read-CentreJson $profilePath)}
      Write-CentreJson $backupPath $original -KeepPrevious
    }
    if ($startupSignature -cne $original.OpstarttaakSignatuur -or
        ($executables -join '|') -cne ($original.Installatiepaden -join '|')) {
      throw 'De OneDrive-installatie of aanmeldtaak wijkt af van het herstelpunt.'
    }
    if ($run.Aanwezig -and (!$original.Run.Aanwezig -or $run.Waarde -cne $original.Run.Waarde -or $run.Type -ne $original.Run.Type)) {
      throw 'De OneDrive-opstartvermelding is intussen gewijzigd. Beoordeel de wijziging eerst.'
    }
    $transition=@{Mode=$(if ($RestoreOriginal) {'Herstel'} else {$Mode});Voltooid=$false;Bevestigd=@();Bezig='';Tijd=''}
    Set-CentreProfileCheckpoint $transitionPath $transition 'Manager'
    Write-CentreJson $profilePath @{Modus='Offline';Windows='Wijziging bezig';Fout='Cloudtaken wachten op voltooiing.'}
    Set-CentreProfileCheckpoint $transitionPath $transition 'Manager' -Verified
    try {
      if ($Mode -eq 'Offline' -and !$RestoreOriginal) {
        Set-CentreProfileCheckpoint $transitionPath $transition 'Firewall'
        foreach ($rule in $rules) {
          $current=Get-CentreFirewallRuleForChange $rule.Name PersistentStore
          if ($current) {
            if (!(Test-CentreFirewallRule $rule $current)) { throw 'Bestaande firewallregel wijkt af.' }
          } else {
            New-NetFirewallRule -Name $rule.Name -DisplayName 'PC Organisation Manager – OneDrive Offline' -Group 'PC Organisation Manager OneDrive' -Program $rule.Path -Profile Any -Direction $rule.Direction -Action Block -PolicyStore PersistentStore -ErrorAction Stop | Out-Null
          }
        }
        if (!(Test-CentreFirewallCoverage $rules)) { throw 'De lokale OneDrive-firewallregels zijn niet effectief in alle Windows-profielen.' }
        Set-CentreProfileCheckpoint $transitionPath $transition 'Firewall' -Verified
        Set-CentreProfileCheckpoint $transitionPath $transition 'Aanmeldtaak'
        if ($startup -and $startup.State -ne 'Disabled') { $startup | Disable-ScheduledTask -ErrorAction Stop | Out-Null }
        $taskAfter=Get-CentreOneDriveStartupTask $executables -RequireRead
        if ((Get-CentreStartupTaskSignature $taskAfter) -cne $startupSignature -or ($taskAfter -and $taskAfter.State -ne 'Disabled')) { throw 'De OneDrive-aanmeldtaak is gewijzigd of nog actief.' }
        Set-CentreProfileCheckpoint $transitionPath $transition 'Aanmeldtaak' -Verified
        Set-CentreProfileCheckpoint $transitionPath $transition 'Run'
        Set-CentreOneDriveRun $null
        if ((Get-CentreOneDriveRun).Aanwezig) { throw 'De OneDrive-opstartvermelding is nog actief.' }
        Set-CentreProfileCheckpoint $transitionPath $transition 'Run' -Verified
        Set-CentreProfileCheckpoint $transitionPath $transition 'Client'
        & $ClientCommand Stop
        if (@(Get-CentreOneDriveProcesses).Count) { throw 'OneDrive draait nog in deze Windows-sessie.' }
        Set-CentreProfileCheckpoint $transitionPath $transition 'Client' -Verified
        Write-CentreJson $profilePath @{Modus='Offline';Windows='Gecontroleerd';Fout='';Tijd=(Get-Date).ToString('o')}
        $transition.Voltooid=$true
        Set-CentreProfileCheckpoint $transitionPath $transition 'Profiel' -Verified
        return
      }
      foreach ($rule in $rules) {
        $current=Get-CentreFirewallRuleForChange $rule.Name PersistentStore
        if ($current -and !(Test-CentreFirewallRule $rule $current)) { throw 'Bestaande firewallregel wijkt af.' }
      }
      if ($original.Opstarttaak -ne [bool]$startup) { throw 'De OneDrive-opstarttaak is intussen toegevoegd of verdwenen.' }
      Set-CentreProfileCheckpoint $transitionPath $transition 'Run'
      Set-CentreOneDriveRun $original.Run
      $runAfter=Get-CentreOneDriveRun
      if ($runAfter.Aanwezig -ne $original.Run.Aanwezig -or $runAfter.Waarde -cne $original.Run.Waarde -or $runAfter.Type -cne $original.Run.Type) {
        throw 'De OneDrive-opstartvermelding komt niet overeen met het herstelpunt.'
      }
      Set-CentreProfileCheckpoint $transitionPath $transition 'Run' -Verified
      Set-CentreProfileCheckpoint $transitionPath $transition 'Aanmeldtaak'
      if ($startup -and $original.OpstarttaakAan -and $startup.State -eq 'Disabled') { $startup | Enable-ScheduledTask -ErrorAction Stop | Out-Null }
      if ($startup -and !$original.OpstarttaakAan -and $startup.State -ne 'Disabled') { $startup | Disable-ScheduledTask -ErrorAction Stop | Out-Null }
      $taskAfter=Get-CentreOneDriveStartupTask $executables -RequireRead
      if ((Get-CentreStartupTaskSignature $taskAfter) -cne $startupSignature -or ($taskAfter -and ($taskAfter.State -ne 'Disabled') -ne $original.OpstarttaakAan)) {
        throw 'De OneDrive-aanmeldtaak komt niet overeen met het herstelpunt.'
      }
      Set-CentreProfileCheckpoint $transitionPath $transition 'Aanmeldtaak' -Verified
      Set-CentreProfileCheckpoint $transitionPath $transition 'Firewall'
      foreach ($rule in $rules) {
        $current=Get-CentreFirewallRuleForChange $rule.Name PersistentStore
        if ($current) { $current | Remove-NetFirewallRule -ErrorAction Stop }
        if (Get-CentreFirewallRuleForChange $rule.Name ActiveStore) { throw 'Een Manager-firewallregel blijft effectief.' }
      }
      Set-CentreProfileCheckpoint $transitionPath $transition 'Firewall' -Verified
      Set-CentreProfileCheckpoint $transitionPath $transition 'Client'
      if ((!$RestoreOriginal -or $original.Draaide) -and !@(Get-CentreOneDriveProcesses).Count) {
        & $ClientCommand Start
      }
      if ($RestoreOriginal -and !$original.Draaide -and @(Get-CentreOneDriveProcesses).Count) {
        & $ClientCommand Stop
      }
      $running=@(Get-CentreOneDriveProcesses).Count -gt 0
      if ($running -ne (!$RestoreOriginal -or $original.Draaide)) { throw 'De OneDrive-clientstatus is niet bevestigd.' }
      Set-CentreProfileCheckpoint $transitionPath $transition 'Client' -Verified
      if ($RestoreOriginal) {
        if ($original.Profiel.Modus -in @('Online','Offline')) { Write-CentreJson $profilePath $original.Profiel }
        else { [IO.File]::Delete((Assert-PlainPath $profilePath)) }
      } else {
        $running=@(Get-CentreOneDriveProcesses).Count -gt 0
        $message=if ($running) {''} else {'Start OneDrive onder je gewone Windows-account. Cloudtaken wachten op het proces.'}
        Write-CentreJson $profilePath @{Modus='Online';Windows='Toegepast';Fout=$message;Proef=[bool]$Proef;Tijd=(Get-Date).ToString('o')}
      }
      $transition.Voltooid=$true
      Set-CentreProfileCheckpoint $transitionPath $transition 'Profiel' -Verified
      if ($RestoreOriginal) { [IO.File]::Delete((Assert-PlainPath $backupPath)) }
    } catch {
      Write-CentreJson $profilePath @{Modus='Offline';Windows='Onbevestigd';Fout=$_.Exception.Message;Tijd=(Get-Date).ToString('o')}
      throw
    }
  } finally { $lock.Dispose() }
}

