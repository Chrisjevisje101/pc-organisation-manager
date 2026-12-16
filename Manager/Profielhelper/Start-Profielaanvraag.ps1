#requires -Version 5.1
param([Parameter(Mandatory=$true)][ValidateSet('Online','Offline','Herstel')][string]$Action,[switch]$Operational)
$ErrorActionPreference='Stop'
$identity=[Security.Principal.WindowsIdentity]::GetCurrent()
try {
  if (([Security.Principal.WindowsPrincipal]::new($identity)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw 'Start de profielaanvraag onder gewone gebruikersrechten.'
  }
  $user=$identity.User
} finally { $identity.Dispose() }
$session=[Diagnostics.Process]::GetCurrentProcess().SessionId
if (!$session) { throw 'De profielaanvraag vereist een interactieve gebruikerssessie.' }
$created=$false
$requestGate=[Threading.Mutex]::new($true,('Local\PCOM.Profile.Request.'+$user.Value),[ref]$created)
if (!$created) {
  $requestGate.Dispose()
  if ($Operational) { exit 12 }; throw 'Er wordt al een profielaanvraag verwerkt.'
}
$root=Split-Path $PSScriptRoot
. (Join-Path $root 'Modules\VeiligeActies.ps1')
foreach ($module in 'Beleid','Centrum','OneDriveProfiel') { . (Assert-PlainPath (Join-Path $root "Modules\$module.ps1")) }
. (Assert-PlainPath (Join-Path $PSScriptRoot 'Protocol.ps1'))
Assert-ManagerPolicy
$programFiles=[Environment]::GetFolderPath([Environment+SpecialFolder]::ProgramFiles)
$install=Assert-PlainPath (Join-Path $programFiles 'PC Organisation Manager Profile')
$approvalPath=Join-Path $install $(if ($Operational) {'Bedrijfsvrijgave.json'} else {'Praktijkvrijgave.json'})
$worker=Join-Path $install 'Start-Profielwerk.ps1'
$channel=Join-Path $install 'Kanaal.dll'
try { Assert-ProfileLauncherAssets $install $approvalPath $user.Value -Operational:$Operational }
catch { if ($Operational) { exit 11 }; throw }
if (!$Operational) {
  Assert-ProfilePracticeApproval (Read-CentreJson $approvalPath) $user.Value $Action ([DateTimeOffset]::UtcNow)
}
[void][Reflection.Assembly]::LoadFrom($channel)
Add-Type -AssemblyName System.Windows.Forms
$what=switch ($Action) {
  'Offline' {'Windows-beleid toepassen en OneDrive stoppen'}
  'Online' {'Windows-beleid wijzigen en OneDrive starten. De client kan daarna synchroniseren'}
  'Herstel' {'Het vastgelegde oorspronkelijke Windows-beleid en de clientstatus herstellen'}
}
$prompt=if ($Operational) { "$what. Doorgaan?" } else { "Praktijkproef: $what. Doorgaan?" }
if ([Windows.Forms.MessageBox]::Show($prompt,'PC Organisation Manager','YesNo','Warning','Button2') -ne 'Yes') {
  if ($Operational) { exit 10 }; return
}

$data=Assert-PlainPath (Join-Path $root 'Gegevens')
$lock=Open-CentreLock (Join-Path $data 'backup.lock')
function Write-ProfileResult([string]$Failure) {
  try {
    Write-CentreJson (Join-Path $data 'onedrive-laatste-wijziging.json') @{
      Modus=$Action;Tijd=[DateTimeOffset]::UtcNow.ToString('o');Fout=$Failure
    }
  } catch { Write-Verbose 'De profieluitkomst kon niet apart worden geregistreerd.' }
}
$process=$pipe=$null
$handedOff=$false
try {
  $profile=Join-Path $data 'profiel.json'
  $savedPath=Join-Path $data 'onedrive-manager-profielherstel.json'
  $saved=Read-CentreJson $savedPath
  try { $current=Get-CentreProfile $data }
  catch {
    if ($Action -ne 'Herstel' -or !$saved) { throw }
    $current=[pscustomobject]@{Modus='Offline'}
  }
  if ($Action -ne 'Herstel' -and $current.Windows -in @('Wijziging bezig','Onbevestigd')) {
    throw 'Een vorige uitkomst is onzeker. Beoordeel eerst expliciet profielherstel.'
  }
  if ($Action -eq 'Herstel' -and !$saved) { throw 'Het oorspronkelijke Manager-profiel is niet vastgelegd.' }
  $id=[guid]::NewGuid().ToString('N')
  $security=[IO.Pipes.PipeSecurity]::new()
  $security.SetAccessRuleProtection($true,$false)
  $security.AddAccessRule([IO.Pipes.PipeAccessRule]::new($user,'FullControl','Allow'))
  $pipe=[IO.Pipes.NamedPipeServerStream]::new('PCOM.Profile.'+$id,[IO.Pipes.PipeDirection]::InOut,1,
    [IO.Pipes.PipeTransmissionMode]::Byte,[IO.Pipes.PipeOptions]::Asynchronous,1024,1024,$security)
  $psExe=Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
  $arguments='-NoLogo -NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File "{0}" -RequestId {1} -CallerPid {2}' -f $worker,$id,$PID
  $process=Start-Process -FilePath $psExe -WorkingDirectory $install -ArgumentList $arguments -Verb RunAs -WindowStyle Hidden -PassThru
  $connected=$pipe.BeginWaitForConnection($null,$null)
  if (!$connected.AsyncWaitHandle.WaitOne(12000)) { throw 'De profielhelper bevestigde het kanaal niet.' }
  $pipe.EndWaitForConnection($connected)
  [PcomProfileChannel]::CheckClient($pipe.SafePipeHandle,$process)
  if (!$saved) {
    $saved=@{Profiel=(Read-CentreJson $profile);Uitgang=$(Get-Date -Format o)}
    Write-CentreJson $savedPath $saved
  }
  Write-CentreJson $profile @{Modus=$current.Modus;Windows='Wijziging bezig';Proef=$true;Tijd=(Get-Date -Format o)}
  $request=[ordered]@{v=$(if ($Operational) {2} else {1});id=$id;action=$Action;sid=$user.Value;session=$session;issued=[DateTimeOffset]::UtcNow.ToString('o')}
  $handedOff=$true
  [PcomProfileChannel]::Send($pipe,($request | ConvertTo-Json -Compress),4000)
  $message=[PcomProfileChannel]::Receive($pipe,64,45000)
  if ($message -cin @('Client Start','Client Stop')) {
    $startClient=$message -ceq 'Client Start'
    if (($Action -eq 'Offline' -and $startClient) -or ($Action -eq 'Online' -and !$startClient)) {
      throw 'Clientactie wijkt af van de bevestigde profielactie.'
    }
    $executables=@(Get-CentreOneDriveExecutables)
    $running=@(Get-CentreOneDriveProcesses)
    if (!$executables.Count -or @($running | Where-Object Path -notin $executables).Count) { throw 'OneDrive-client kon niet worden geverifieerd.' }
    if ($startClient -and !$running.Count) { Start-Process -FilePath $executables[0] -ArgumentList '/background' -WindowStyle Hidden }
    elseif (!$startClient -and $running.Count) { Start-Process -FilePath $running[0].Path -ArgumentList '/shutdown' -WindowStyle Hidden }
    for ($i=0; $i -lt 24; $i++) {
      if ((@(Get-CentreOneDriveProcesses).Count -gt 0) -eq $startClient) { break }
      Start-Sleep -Milliseconds 500
    }
    if ((@(Get-CentreOneDriveProcesses).Count -gt 0) -ne $startClient) { throw 'De OneDrive-client bevestigde de actie niet.' }
    [PcomProfileChannel]::Send($pipe,'Client uitgevoerd',4000)
    $message=[PcomProfileChannel]::Receive($pipe,64,20000)
  }
  if ($message -cne 'Bevestigd') { throw 'Uitkomst van de profielwijziging is onbevestigd.' }
  if ($Action -eq 'Herstel') {
    if ($saved.Profiel) { Write-CentreJson $profile $saved.Profiel }
    else { [IO.File]::Delete((Assert-PlainPath $profile)) }
    [IO.File]::Delete((Assert-PlainPath $savedPath))
  } else {
    Write-CentreJson $profile @{Modus=$Action;Windows=$(if ($Action -eq 'Offline') {'Gecontroleerd'} else {'Toegepast'});
      Proef=(!$Operational);Tijd=(Get-Date -Format o)}
  }
  Write-ProfileResult ''
  if ($Operational) { 'Profielwijziging bevestigd.' } else { 'Profielproef bevestigd.' }
} catch {
  if ($handedOff) {
    Write-CentreJson $profile @{Modus=$current.Modus;Windows='Onbevestigd';Proef=$true;Tijd=(Get-Date -Format o)}
    Write-ProfileResult 'Profieluitkomst onbevestigd.'
  }
  throw
} finally {
  if ($pipe) { $pipe.Dispose() }
  if ($process) { $process.Dispose() }
  $lock.Dispose()
}
