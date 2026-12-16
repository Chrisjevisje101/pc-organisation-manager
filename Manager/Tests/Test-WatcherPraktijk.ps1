#requires -Version 5.1
param([switch]$Media)
$ErrorActionPreference='Stop'
$manager=Split-Path $PSScriptRoot
. (Join-Path $manager 'Modules\VeiligeActies.ps1')
. (Join-Path $manager 'Modules\Centrum.ps1')
$fixtureBase=Assert-PlainPath (Join-Path $PSScriptRoot 'WatcherPraktijk')
$id=[guid]::NewGuid().ToString('N')
$fixture=Join-Path $fixtureBase $id
$data=Join-Path $fixture 'Gegevens'
$modules=Join-Path $fixture 'Modules'
$source=Join-Path $fixture 'Bron'
$destination=Join-Path $fixture 'Bestemming'
$target=Join-Path $destination 'Regel'
foreach ($folder in $data,$modules,$source,$target) { [void][IO.Directory]::CreateDirectory($folder) }
foreach ($file in 'AutomationWatcher.ps1','Onderhoud.ps1','HerstelWerk.ps1','OrganiseerWerk.ps1') {
  Copy-Item -LiteralPath (Assert-PlainPath (Join-Path $manager $file)) -Destination $fixture
}
foreach ($module in 'Beleid','VeiligeActies','Automatisering','Centrum','Regels','Scannen','BackupPlan',
    'OneDriveProfiel','OneDriveStatus','Diagnostiek','CentrumTaken','Organiseren') {
  Copy-Item -LiteralPath (Assert-PlainPath (Join-Path $manager "Modules\$module.ps1")) -Destination $modules
}
$scopeCode= @'
function Get-CentreRuleScope {
  $root=Split-Path $PSScriptRoot
  [pscustomobject]@{Sources=@((Join-Path $root 'Bron'),(Join-Path $root 'Bestemming'));Destination=(Join-Path $root 'Bestemming')}
}
'@
# Bind the fixture path while this module is loaded, since callers live alongside Modules.
$scopeCode=$scopeCode.Replace('$root=Split-Path $PSScriptRoot',('$root=''{0}''' -f $fixture.Replace("'","''")))
Add-Content -LiteralPath (Join-Path $modules 'Regels.ps1') -Value $scopeCode -Encoding UTF8
Add-Content -LiteralPath (Join-Path $modules 'Scannen.ps1') -Encoding UTF8 -Value @'
function Initialize-ManagerPrivacy([string]$Root) {
  $script:ManagerExclude='(?!)'
  $script:ManagerBlockedPaths=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
  $script:ManagerBlockedHashes=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
}
'@
Write-CentreJson (Join-Path $data 'instellingen.json') @{
  Gepauzeerd=$false;RapportIntervalDagen=30;DuplicaatIntervalDagen=30;OrganiseerIntervalDagen=1;
  AutomatischeDuplicaatScan=$false;AutomatischMedia=[bool]$Media;ExtraUitsluitingen=@()
}
Write-CentreJson (Join-Path $data 'centrum.json') @{
  Watcher=$true;VangnetMinuten=60;StabielSeconden=0;Rapport=$false;CloudBackup=$false;Meldingen=$false
}
$now=[DateTimeOffset]::UtcNow.ToString('o')
Write-CentreJson (Join-Path $data 'centrum-status.json') @{
  Regels=@{Laatste=$now;Geslaagd=$now;Volgende='';Status='Gereed';Pogingen=0;Resultaat='Beginsituatie'}
  Zelfcontrole=@{Laatste=$now;Geslaagd=$now;Volgende='';Status='Gereed';Pogingen=0;Resultaat='Beginsituatie'}
}
Write-CentreJson (Join-Path $data 'regels.json') @{
  Regels=@(@{Id=$id;Titel='Watcherpraktijk';Bron=$source;Doel=$target;Prioriteit=1;Naam='artefact-*.txt';Aan=$true;Goedgekeurd=$true})
}
$taskName='PC Organisation Manager - Watcherpraktijk '+$id
$ps51=Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
$account=[Security.Principal.WindowsIdentity]::GetCurrent()
$taskAction=New-ScheduledTaskAction -Execute $ps51 -Argument ('-NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File "{0}" -TestSeconden 58' -f (Join-Path $fixture 'AutomationWatcher.ps1'))
$taskPrincipal=New-ScheduledTaskPrincipal -UserId $account.Name -LogonType Interactive -RunLevel Limited
$taskSettings=New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::FromMinutes(2)) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
$registered=$false
if ($Media) {
  $mediaTarget=Join-Path $destination 'Downloads\Media'
  [void][IO.Directory]::CreateDirectory($mediaTarget)
  $mediaSource=Join-Path $source 'automatische-proef.mp4'
  [IO.File]::WriteAllText($mediaSource,'Synthetische automatische media-indeling')
  [IO.File]::SetCreationTimeUtc($mediaSource,[datetime]::UtcNow.AddHours(-2))
  [IO.File]::SetLastWriteTimeUtc($mediaSource,[datetime]::UtcNow.AddHours(-2))
  $mediaHash=(Get-FileHash -LiteralPath $mediaSource).Hash
  $statePath=Join-Path $data 'centrum-status.json'
}
function Wait-Fixture([scriptblock]$Ready,[string]$Description,[int]$Seconds) {
  $deadline=[DateTimeOffset]::UtcNow.AddSeconds($Seconds)
  do {
    if (& $Ready) { return }
    if ((Get-ScheduledTask -TaskName $taskName -TaskPath '\' -ErrorAction Stop).State -ne 'Running') {
      $info=Get-ScheduledTaskInfo -TaskName $taskName -TaskPath '\'
      throw "Tijdelijke taak stopte voor $Description. Resultaatcode $($info.LastTaskResult)."
    }
    Start-Sleep -Milliseconds 500
  } while ([DateTimeOffset]::UtcNow -lt $deadline)
  throw "Tijd verstreken voor $Description."
}
try {
  Register-ScheduledTask -TaskName $taskName -TaskPath '\' -Action $taskAction -Principal $taskPrincipal -Settings $taskSettings | Out-Null
  $registered=$true
  Start-ScheduledTask -TaskName $taskName -TaskPath '\'
  Wait-Fixture { (Read-CentreJson (Join-Path $data 'watcher-status.json')).Bronnen -eq 1 } 'de eerste watcherheartbeat' 20
  if ($Media) {
    $finalMedia=Join-Path $mediaTarget 'automatische-proef.mp4'
    Wait-Fixture {
      [IO.File]::Exists($finalMedia) -and (Read-CentreJson $statePath).Organiseren.Geslaagd
    } 'de automatische media-indeling' 24
    $moves=@(Get-ChildItem -LiteralPath $data -File -Filter 'acties-*.jsonl' | Select-String -SimpleMatch '"MoveComplete"')
    if ([IO.File]::Exists($mediaSource) -or $moves.Count -ne 1 -or (Get-FileHash -LiteralPath $finalMedia).Hash -cne $mediaHash) {
      throw 'Media-indeling of hersteljournaal gaf een afwijkend resultaat.'
    }
    $proof=@{Id=$id;Resultaat='Geslaagd';Testtaak=$taskName;Hash=$mediaHash;Media=$true}
  } else {
  $original=Join-Path $source 'artefact-1.txt'
  $moved=Join-Path $target 'artefact-1.txt'
  [IO.File]::WriteAllText($original,'Synthetische watcherpraktijk 1')
  $hash=(Get-FileHash -LiteralPath $original).Hash
  Wait-Fixture {
    [IO.File]::Exists($moved) -and @((Get-ChildItem -LiteralPath $data -File -Filter 'acties-*.jsonl') |
      Select-String -SimpleMatch '"MoveComplete"').Count -eq 1
  } 'de eerste verplaatsing' 24
  if ([IO.File]::Exists($original) -or (Get-FileHash -LiteralPath $moved).Hash -cne $hash) { throw 'De verplaatsing klopt niet.' }
  $journal=(Get-ChildItem -LiteralPath $data -File -Filter 'acties-*.jsonl' | Select-Object -First 1).FullName
  $restore=@(& $ps51 -NoProfile -ExecutionPolicy RemoteSigned -File (Join-Path $fixture 'HerstelWerk.ps1') -Journal $journal)
  if ($LASTEXITCODE -or $restore -notlike '1 bestanden hersteld*' -or
      ![IO.File]::Exists($original) -or [IO.File]::Exists($moved) -or (Get-FileHash -LiteralPath $original).Hash -cne $hash) { throw 'Herstelproef klopt niet.' }
  [IO.File]::WriteAllText((Join-Path $source 'artefact-2.txt'),'Synthetische watcherpraktijk 2')
  Wait-Fixture { [IO.File]::Exists((Join-Path $target 'artefact-2.txt')) } 'de tweede watcheractie' 24
  if (![IO.File]::Exists($original) -or [IO.File]::Exists($moved) -or (Get-FileHash -LiteralPath $original).Hash -cne $hash) { throw 'Hersteld bestand werd opnieuw verwerkt.' }
  $proof=@{Id=$id;Resultaat='Geslaagd';Testtaak=$taskName;Hash=$hash;HerstelOpnieuwVerplaatst=$false}
  }
} finally {
  if ($registered) {
    $current=Get-ScheduledTask -TaskName $taskName -TaskPath '\' -ErrorAction Stop
    if ($current.Actions.Count -ne 1 -or $current.Actions[0].Arguments -cne $taskAction.Arguments) { throw 'Tijdelijke taak wijkt af; opruiming gestopt.' }
    if ($current.State -eq 'Running') { Stop-ScheduledTask -TaskName $taskName -TaskPath '\' }
    Unregister-ScheduledTask -TaskName $taskName -TaskPath '\' -Confirm:$false
    if (Get-ScheduledTask -TaskName $taskName -TaskPath '\' -ErrorAction SilentlyContinue) { throw 'De tijdelijke taak is nog aanwezig.' }
    'Tijdelijke Windows-taak verwijderd.'
  }
  $account.Dispose()
}
if ($Media) {
  $state=Read-CentreJson $statePath
  $state.Organiseren.Status='Bezig'
  $state.Organiseren.Geslaagd=''
  Write-CentreJson $statePath $state
  $blocked=Join-Path $source 'onbevestigde-proef.mp4'
  [IO.File]::Copy($finalMedia,$blocked,$false)
  [IO.File]::SetCreationTimeUtc($blocked,[datetime]::UtcNow.AddHours(-2))
  [IO.File]::SetLastWriteTimeUtc($blocked,[datetime]::UtcNow.AddHours(-2))
  for ($attempt=0; $attempt -lt 2; $attempt++) {
    & $ps51 -NoProfile -ExecutionPolicy RemoteSigned -File (Join-Path $fixture 'Onderhoud.ps1')
    if ($LASTEXITCODE -or (Read-CentreJson $statePath).Organiseren.Status -ne 'Onbekend' -or
        ![IO.File]::Exists($blocked) -or [IO.File]::Exists((Join-Path $mediaTarget ([IO.Path]::GetFileName($blocked))))) {
      throw 'Een media-actie met onbekende uitkomst werd niet afgezonderd.'
    }
  }
  $proof.OnbevestigdAutomatischHerhaald=$false
}
Write-CentreJson (Join-Path $fixture 'bewijs.json') $proof
"Watcherpraktijk geslaagd: $fixture"
