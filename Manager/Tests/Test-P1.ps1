#requires -Version 5.1
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot
foreach ($name in 'VeiligeActies','Automatisering','Scannen','Centrum','Regels','VersieBackup','BackupPlan','OneDriveProfiel') {
  . (Join-Path $root "Modules\$name.ps1")
}
$fixture=Join-Path $PSScriptRoot ('p1-'+[guid]::NewGuid().ToString('N'))
$data=Join-Path $fixture 'Gegevens'
$sourceRoot=Join-Path $fixture 'Bron'
$destinations=Join-Path $fixture 'Bestemmingen'
$targetRoot=Join-Path $destinations 'Geldig'
$versions=Join-Path $fixture 'Back-up'
foreach ($folder in $data,$sourceRoot,$targetRoot,$versions) { [void][IO.Directory]::CreateDirectory($folder) }
$script:ManagerExclude='(?!)'
$script:ManagerBlockedPaths=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
$script:ManagerBlockedHashes=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
Write-CentreJson (Join-Path $data 'instellingen.json') @{
  Gepauzeerd=$false;RapportIntervalDagen=30;DuplicaatIntervalDagen=30;OrganiseerIntervalDagen=1;
  AutomatischeDuplicaatScan=$false;AutomatischMedia=$false;ExtraUitsluitingen=@()
}
function Assert-Rejected([scriptblock]$Action,[string]$Expected) {
  try { & $Action; throw 'De bewerking had geweigerd moeten worden.' }
  catch { if ($_.Exception.Message -notlike $Expected) { throw } }
}
$source=Join-Path $sourceRoot 'voorbeeld.txt'
$destination=Join-Path $targetRoot 'voorbeeld.txt'
[IO.File]::WriteAllText($source,'Uitsluitend synthetische proefinhoud.')
[IO.File]::SetCreationTimeUtc($source,[datetime]::UtcNow.AddMinutes(-3))
[IO.File]::SetLastWriteTimeUtc($source,[datetime]::UtcNow.AddMinutes(-2))
$hash=Get-CheckedHash $source
$scope=[pscustomobject]@{Sources=@($sourceRoot);Destination=$destinations}
$broken=@{Id=[guid]::NewGuid().ToString('N');Titel='Hoog';Bron=$sourceRoot;Doel=(Join-Path $destinations 'Verdwenen');Prioriteit=1;Naam='*.txt'}
$valid=@{Id=[guid]::NewGuid().ToString('N');Titel='Laag';Bron=$sourceRoot;Doel=$targetRoot;Prioriteit=2;Naam='*.txt'}
Assert-Rejected { Assert-CentreRuleActiveScope $broken $scope @() } '*bestaande*'
$badPath=@{Id=[guid]::NewGuid().ToString('N');Titel='Buiten';Bron=$sourceRoot;Doel=(Join-Path $targetRoot '..\..\Back-up');Prioriteit=1;Naam='*.txt'}
Assert-Rejected { Assert-CentreRuleActiveScope $badPath $scope @() } '*bestaande*'
$result=Invoke-CentreRules $data $scope @($broken,$valid) @() 0 3
if (!$result.Incident -or ![IO.File]::Exists($destination) -or [IO.File]::Exists($source)) { throw 'De geldige regel is niet verwerkt.' }
$issues=(Read-CentreJson (Join-Path $data 'regel-validatie.json')).Geblokkeerd
if (@($issues).Count -ne 1 -or $issues[0].Id -ne $broken.Id) { throw 'Ongeldige regel ontbreekt in het validatiebewijs.' }
$moveJournal=(Get-ChildItem -LiteralPath $data -File -Filter 'acties-*.jsonl' | Select-Object -First 1).FullName
$move=Read-CentreMoveJournal $moveJournal | Where-Object Event -eq MoveComplete
Write-Journal $moveJournal @{Event='RollbackIntent';Source=$move.Source;Destination=$move.Destination;Hash=$move.Hash}
[IO.File]::Move($destination,$source)
$null=Invoke-CentreRules $data $scope @($valid) @() 0 3
if (![IO.File]::Exists($source) -or [IO.File]::Exists($destination)) { throw 'Open rollback werd automatisch opnieuw verwerkt.' }
Write-Journal $moveJournal @{Event='RollbackComplete';Source=$move.Source;Destination=$move.Destination;Hash=$move.Hash}
$null=Invoke-CentreRules $data $scope @($valid) @() 0 3
if ((Get-CheckedHash $source) -ne $hash -or [IO.File]::Exists($destination)) { throw 'Bevestigd herstel zonder markering werd opnieuw verwerkt.' }
$once=Join-Path $sourceRoot 'handmatig.txt'
[IO.File]::WriteAllText($once,'Synthetische handmatige verplaatsing.')
[IO.File]::SetCreationTimeUtc($once,[datetime]::UtcNow.AddMinutes(-3))
[IO.File]::SetLastWriteTimeUtc($once,[datetime]::UtcNow.AddMinutes(-2))
$metadata=Get-Item -LiteralPath $once
$selection=@{Size=$metadata.Length;Creation=$metadata.CreationTimeUtc.Ticks;Ticks=$metadata.LastWriteTimeUtc.Ticks}
$stale=@{Size=$selection.Size+1;Creation=$selection.Creation;Ticks=$selection.Ticks}
Assert-Rejected { Invoke-CentreSingleMove $data $scope $once $targetRoot $stale } '*bronbestand is gewijzigd*'
$onceHash=Get-CheckedHash $once
$onceJournal=Invoke-CentreSingleMove $data $scope $once $targetRoot $selection
$onceEvidence=@(Read-CentreMoveJournal (Join-Path $data $onceJournal) | Where-Object Event -eq MoveComplete)
if ($onceEvidence.Count -ne 1 -or (Get-CheckedHash $onceEvidence[0].Destination) -ne $onceHash -or [IO.File]::Exists($once)) {
  throw 'Handmatige verplaatsing is niet geverifieerd.'
}
[IO.File]::AppendAllText($moveJournal,"{"+[Environment]::NewLine)
$corruptHash=Get-CheckedHash $moveJournal
Assert-Rejected { Invoke-CentreRules $data $scope @($valid) @() 0 3 } '*Beschadigd verplaatsingsjournaal*'
if ((Get-CheckedHash $moveJournal) -ne $corruptHash -or (Get-CheckedHash $source) -ne $hash) { throw 'Beschadigd journaal of bron gewijzigd.' }

$backupJournal=Join-Path $data 'backup.jsonl'
$null=Save-BackupVersion $source $versions $backupJournal 1MB 1MB
$complete=Read-BackupJournal $backupJournal | Where-Object Event -eq BackupComplete
if (!$complete -or !(Test-BackupReferenceEvidence $complete.Reference $source $hash)) { throw 'Herstelverwijzing niet bevestigd.' }
[IO.File]::WriteAllLines($backupJournal,[string[]]@(Get-Content -LiteralPath $backupJournal |
  Where-Object { ($_ | ConvertFrom-Json).Event -ne 'BackupComplete' }))
$partial=Join-Path (Split-Path $complete.Reference) 'onderbroken.partial'
[IO.File]::WriteAllText($partial,'{')
$partialHash=Get-CheckedHash $partial
$null=Save-BackupVersion $source $versions $backupJournal 1MB 1MB
if (@(Read-BackupJournal $backupJournal | Where-Object Event -eq BackupReference).Count -ne 1 -or
    (Get-CheckedHash $partial) -ne $partialHash) { throw 'Hervatting wijzigde het onzekere restant of verloor de bevestigde verwijzing.' }
[IO.File]::WriteAllText($complete.Reference,'{')
Assert-Rejected { Save-BackupVersion $source $versions $backupJournal 1MB 1MB } '*verwijzing wijkt af*'
if ([IO.File]::ReadAllText($complete.Reference) -cne '{') { throw 'Onzekere verwijzing overschreven.' }
Assert-Rejected { Assert-ManagerWriteCapacity $data 1025 1024 } '*uitvoerlimiet*'

# The only Windows-facing commands used by the profile operation are replaced by fixtures here.
function Test-ProfileInterruption([string]$Step) {
  if ($script:fixtureInterrupt -eq $Step) {
    $script:fixtureInterrupt=''
    throw "Onderbreking na $Step."
  }
}
function Get-CentreOneDriveExecutables { 'fixture.exe' }
function Get-CentreFirewallRules($Executables) { [pscustomobject]@{Name='fixture-rule';Path='fixture.exe';Direction='Outbound'} }
function Get-NetFirewallRule { [CmdletBinding()]param($Name,$PolicyStore) if ($script:fixtureFirewall) { [pscustomobject]@{Name=$Name} } }
function New-NetFirewallRule {
  [CmdletBinding()]param($Name,$DisplayName,$Group,$Program,$Profile,$Direction,$Action,$PolicyStore)
  $script:fixtureFirewall=$true
  Test-ProfileInterruption Firewall
}
function Remove-NetFirewallRule {
  [CmdletBinding()]param([Parameter(ValueFromPipeline)]$Rule)
  process { $script:fixtureFirewall=$false }
}
function Test-CentreFirewallRule($Wanted,$Actual) { [bool]$Actual }
function Test-CentreFirewallCoverage($Rules) { $script:fixtureFirewall }
function Get-CentreOneDriveStartupTask($Executables,[switch]$RequireRead) {
  [pscustomobject]@{State=$(if ($script:fixtureTask) {'Ready'} else {'Disabled'})}
}
function Disable-ScheduledTask {
  [CmdletBinding()]param([Parameter(ValueFromPipeline)]$Task)
  process { $script:fixtureTask=$false; Test-ProfileInterruption Aanmeldtaak }
}
function Enable-ScheduledTask {
  [CmdletBinding()]param([Parameter(ValueFromPipeline)]$Task)
  process { $script:fixtureTask=$true }
}
function Get-CentreOneDriveRun { $script:fixtureRun }
function Set-CentreOneDriveRun($Original) {
  $script:fixtureRun=if ($Original) { $Original } else { [pscustomobject]@{Aanwezig=$false;Waarde='';Type=''} }
  Test-ProfileInterruption Run
}
function Get-CentreOneDriveProcesses { if ($script:fixtureClient) { [pscustomobject]@{Path='fixture.exe'} } }
function Invoke-CentreClientCommand($Data,$Token,$Action) {
  $script:fixtureClient=$Action -eq 'Start'
  Test-ProfileInterruption Client
}
foreach ($step in 'Firewall','Aanmeldtaak','Run','Client') {
  $profileData=Join-Path $fixture ('Profiel-'+$step)
  [void][IO.Directory]::CreateDirectory($profileData)
  $script:fixtureFirewall=$false
  $script:fixtureTask=$true
  $script:fixtureRun=[pscustomobject]@{Aanwezig=$true;Waarde='fixture.exe';Type='String'}
  $script:fixtureClient=$true
  $script:fixtureInterrupt=$step
  $client={param($action) Invoke-CentreClientCommand $null $null $action}
  Assert-Rejected { Set-CentreWindowsProfile $profileData Offline -ClientCommand $client } "Onderbreking na $step."
  $progressPath=Join-Path $profileData 'onedrive-windows-voortgang.json'
  $progress=Read-CentreJson $progressPath
  if ($progress.Bezig -ne $step -or $progress.Voltooid -or (Get-CentreProfile $profileData).Windows -ne 'Onbevestigd') {
    throw "Onderbreking bij $step is niet zichtbaar."
  }
  Assert-Rejected { Set-CentreWindowsProfile $profileData Online -ClientCommand $client } '*Vorige profielwijziging is onderbroken*'
  Set-CentreWindowsProfile $profileData Online -RestoreOriginal -ClientCommand $client
  if ($script:fixtureFirewall -or !$script:fixtureTask -or !$script:fixtureRun.Aanwezig -or !$script:fixtureClient -or
      !(Read-CentreJson $progressPath).Voltooid -or (Get-CentreProfile $profileData).Windows -ne 'Niet toegepast') {
    throw "Herstel van onderbreking bij $step gaf een andere uitgangstoestand."
  }
  $restoredProgress = Get-Content -LiteralPath $progressPath -Raw
  $noClient = { throw 'Een voltooid herstel mag geen tweede clientactie uitvoeren.' }
  Set-CentreWindowsProfile $profileData Online -RestoreOriginal -ClientCommand $noClient
  if ((Get-Content -LiteralPath $progressPath -Raw) -cne $restoredProgress) {
    throw 'Een herhaalde bevestiging overschreef het oorspronkelijke herstelbewijs.'
  }
  $progress=Read-CentreJson $progressPath
  $progress.Mode='Online'
  Write-CentreJson $progressPath $progress
  Assert-Rejected { Set-CentreWindowsProfile $profileData Online -RestoreOriginal -ClientCommand $noClient } '*geen verifieerbaar herstelpunt*'
}
$script:fixtureFirewall=$true
if ((Get-CentreWindowsProfileEvidence).Firewall -cne 'Blokkade voor bekende paden bevestigd') { throw 'De geverifieerde blokkade ontbreekt.' }
$script:fixtureFirewall=$false
if ((Get-CentreWindowsProfileEvidence).Firewall -cne 'Geen Manager-regels voor bekende paden') { throw 'Afwezig firewallbeleid is niet geverifieerd.' }
function Get-CentreFirewallRuleForChange([string]$Name,[string]$Store) {
  if ($Store -eq 'PersistentStore') { [pscustomobject]@{Name=$Name} }
}
if ((Get-CentreWindowsProfileEvidence).Firewall -cne 'Dekking niet bevestigd') { throw 'Een inactieve, opgeslagen regel is ten onrechte als afwezig getoond.' }
function Get-CentreFirewallRuleForChange { throw 'Firewalluitlezing mislukt.' }
$policy=Get-CentreWindowsProfileEvidence
if ($policy.Firewall -cne 'Onbekend' -or $null -ne $policy.Gecontroleerd) { throw 'Een uitleesfout gaf ten onrechte een firewallbevestiging.' }
"P1-fixture geslaagd: $fixture"
