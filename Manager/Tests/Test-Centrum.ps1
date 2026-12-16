#requires -Version 5.1
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot -Parent
foreach ($module in 'VeiligeActies','Scannen','Automatisering','Centrum','Regels','Diagnostiek') {
  . (Join-Path $root "Modules\$module.ps1")
}
$script:ManagerBlockedPaths=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
$script:ManagerBlockedHashes=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
$case=Join-Path $PSScriptRoot ('centrum-test-'+[guid]::NewGuid().ToString('N'))
$data=Join-Path $case 'Gegevens'; $src=Join-Path $case 'bron'; $src2=Join-Path $case 'bron2'; $dst=Join-Path $case 'doelen'
$first=Join-Path $dst 'eerst'; $second=Join-Path $dst 'tweede'
foreach ($folder in $data,$src,$src2,$first,$second) { [void][IO.Directory]::CreateDirectory($folder) }
try {
  function New-SyntheticFile([string]$Path) {
    [IO.File]::WriteAllText($Path,'Synthetische gegevens')
    [IO.File]::SetCreationTimeUtc($Path,[datetime]::UtcNow.AddMinutes(-3))
    [IO.File]::SetLastWriteTimeUtc($Path,[datetime]::UtcNow.AddMinutes(-2))
  }
  $config=@{Gepauzeerd=$false;RapportIntervalDagen=30;DuplicaatIntervalDagen=30;OrganiseerIntervalDagen=1;AutomatischeDuplicaatScan=$false;AutomatischMedia=$false;ExtraUitsluitingen=@()}
  Write-CentreJson (Join-Path $data 'instellingen.json') $config
  $settings=Get-CentreSettings $data
  if (!$settings.Watcher -or (Get-CentreProfile $data).Modus -ne 'Offline') { throw 'Onjuiste veilige standaard.' }
  try { Assert-CentreOnline $data; throw 'Cloudbewerking toegelaten.' } catch { if ($_.Exception.Message -eq 'Cloudbewerking toegelaten.') { throw } }
  Write-CentreJson (Join-Path $data 'profiel.json') @{Modus='Online';Windows='Test'}
  Assert-CentreOnline $data
  Add-CentreRequest $data 'Duplicaten'
  Add-CentreRequest $data 'Duplicaten'
  if (@(Get-ChildItem (Join-Path $data 'wachtrij') -File).Count -ne 1) { throw 'Dubbele aanvraag.' }
  $q=Join-Path $data 'onedrive-quota.json'
  Write-CentreJson $q @{VrijMiB=300;Status='Bevestigd';Tijd=[datetimeoffset]::Now.AddMinutes(-31).ToString('o')}
  if (Get-CentreQuota $data) { throw 'Verouderd quotum geaccepteerd.' }
  Write-CentreJson $q @{VrijMiB=300;Status='Bevestigd';Tijd=[datetimeoffset]::Now.ToString('o')}
  Take-CentreQuota $data 300
  if (Get-CentreQuota $data) { throw 'Quotum hergebruikt.' }
  $firstLock=Open-CentreLock (Join-Path $data 'test.lock')
  try {
    try { $other=Open-CentreLock (Join-Path $data 'test.lock'); $other.Dispose(); throw 'Tweede worker toegelaten.' }
    catch { if ($_.Exception.Message -eq 'Tweede worker toegelaten.') { throw } }
  } finally { $firstLock.Dispose() }

  $scope=[pscustomobject]@{Sources=@($src,$src2);Destination=$dst}
  $rules=@(
    @{Id=[guid]::NewGuid().ToString('N');Titel='Hoog';Prioriteit=1;Bron=$src;Doel=$first;Extensies=@('.txt');Naam='*.txt';Uitzonderingen=@('overslaan*');Vanaf='2020-01-01';MinKiB=0;MaxKiB=1},
    @{Id=[guid]::NewGuid().ToString('N');Titel='Laag';Prioriteit=9;Bron=$src;Doel=$second;Extensies=@('.txt');Naam='document*'},
    @{Id=[guid]::NewGuid().ToString('N');Titel='Tweede bron';Prioriteit=8;Bron=$src2;Doel=$first;Extensies=@('.txt');Naam='botsing*'}
  )
  $doc=Join-Path $src 'document.txt'; $target=Join-Path $first 'document.txt'
  New-SyntheticFile $doc
  foreach ($name in 'overslaan.txt','passpoort.txt','wachtwoord.txt','tijdelijk.crdownload','botsing.txt') { New-SyntheticFile (Join-Path $src $name) }
  New-SyntheticFile (Join-Path $src2 'botsing.txt')
  $plan=@(Get-CentreRulePlan $rules $scope @((Join-Path $src 'passpoort.txt')))
  if ($plan.Count -ne 3 -or ($plan | Where-Object Source -eq $doc).Destination -ne $target) { throw 'Classificatie, prioriteit of uitsluitingen wijken af.' }
  $result=Invoke-CentreRules $data $scope $rules @((Join-Path $src 'passpoort.txt')) 15 3
  if (!$result.Wacht -or [IO.File]::Exists($target)) { throw 'Bestand is te vroeg verwerkt.' }
  $observations=Join-Path $data 'regel-observaties.json'
  $entries=Read-CentreJson $observations
  foreach ($entry in $entries.Bestanden) { $entry.Sinds=[datetimeoffset]::Now.AddMinutes(-1).ToString('o') }
  Write-CentreJson $observations $entries
  $cfgPath=Join-Path $data 'instellingen.json'
  $config.Gepauzeerd=$true; Write-CentreJson $cfgPath $config
  $result=Invoke-CentreRules $data $scope $rules @((Join-Path $src 'passpoort.txt')) 15 3
  if ([IO.File]::Exists($target)) { throw 'Bestand is ondanks pauze verwerkt.' }
  $config.Gepauzeerd=$false; Write-CentreJson $cfgPath $config
  $held=[IO.File]::Open($doc,'Open','ReadWrite','None')
  try { $result=Invoke-CentreRules $data $scope $rules @((Join-Path $src 'passpoort.txt')) 15 3 }
  finally { $held.Dispose() }
  if ([IO.File]::Exists($target)) { throw 'Een bestand in gebruik werd verwerkt.' }
  $result=Invoke-CentreRules $data $scope $rules @((Join-Path $src 'passpoort.txt')) 15 3
  if (![IO.File]::Exists($target) -or [IO.File]::Exists($doc) -or [IO.File]::Exists((Join-Path $first 'botsing.txt'))) { throw 'Veilige verwerking of conflictcontrole mislukt.' }
  $journal=(Get-ChildItem -LiteralPath $data -File -Filter 'acties-*.jsonl' | Select-Object -First 1).FullName
  $move=Get-Content -LiteralPath $journal | ConvertFrom-Json | Where-Object Event -eq MoveComplete
  Undo-VerifiedMove $move $journal
  Add-CentreRestoredFile $data $doc
  $result=Invoke-CentreRules $data $scope $rules @((Join-Path $src 'passpoort.txt')) 15 3
  if (![IO.File]::Exists($doc) -or [IO.File]::Exists($target)) { throw 'Hersteld bestand opnieuw verwerkt.' }
  if ($move.Hash -ne (Get-CheckedHash $doc)) { throw 'Hash van hersteld testbestand wijkt af.' }
  $fixtureModules=Join-Path $case 'Modules'
  [void][IO.Directory]::CreateDirectory($fixtureModules)
  Copy-Item -LiteralPath (Join-Path $root 'HerstelWerk.ps1') -Destination $case
  foreach ($module in 'VeiligeActies','Scannen','Automatisering','Centrum','Regels','Beleid') {
    Copy-Item -LiteralPath (Join-Path $root "Modules\$module.ps1") -Destination $fixtureModules
  }
  $testScope=$scope | ConvertTo-Json -Compress
  [IO.File]::WriteAllText((Join-Path $case 'scope.json'),$testScope)
  'function Get-CentreRuleScope { Get-Content -Raw -LiteralPath (Join-Path $PSScriptRoot "..\scope.json") | ConvertFrom-Json }' |
    Add-Content -Encoding UTF8 (Join-Path $fixtureModules 'Regels.ps1')
  'function Initialize-ManagerPrivacy($ManagerRoot) { $script:ManagerExclude="^$"; $script:ManagerBlockedPaths=[Collections.Generic.HashSet[string]]::new(); $script:ManagerBlockedHashes=[Collections.Generic.HashSet[string]]::new() }' |
    Add-Content -Encoding UTF8 (Join-Path $fixtureModules 'Scannen.ps1')
  $id=[guid]::NewGuid().ToString('N')
  $backupDir=Join-Path $data ('backups\'+$id); [void][IO.Directory]::CreateDirectory($backupDir)
  $crashJournal=Join-Path $data ('acties-'+$id+'.jsonl')
  Invoke-VerifiedMove $doc $target (Join-Path $backupDir 'document.txt') $crashJournal
  $intents=[string[]]@(Get-Content -LiteralPath $crashJournal | Where-Object { ($_ | ConvertFrom-Json).Event -ne 'MoveComplete' })
  [IO.File]::WriteAllLines($crashJournal,$intents)
  $null=& powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File (Join-Path $case 'HerstelWerk.ps1') -Journal $crashJournal
  if ($LASTEXITCODE -or ![IO.File]::Exists($doc) -or [IO.File]::Exists($target)) { throw 'Herstel via het werkelijke journaalpad na onderbreking is mislukt.' }
  $again=& powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File (Join-Path $case 'HerstelWerk.ps1') -Journal $crashJournal
  if ($LASTEXITCODE -or $again -notlike '0 bestanden hersteld*') { throw 'Herstel van een afgeronde batch is niet veilig te herhalen.' }
  'Profiel en quota, unieke wachtrij, vergrendeling, stabiliteit, pauze, privacy, conflict, classificatie en herstel na onderbreking geslaagd.'
} finally {
  $resolved=(Resolve-Path -LiteralPath $case).Path
  if ([IO.Path]::GetDirectoryName($resolved) -eq $PSScriptRoot -and [IO.Path]::GetFileName($resolved) -match '^centrum-test-[a-f0-9]{32}$') {
    Remove-Item -LiteralPath $resolved -Recurse -Force
  }
}

