$ErrorActionPreference='Stop'
$src=Split-Path $PSScriptRoot -Parent
$t=Join-Path $PSScriptRoot ('onderhoud-' + [guid]::NewGuid().ToString('N'))
foreach($d in @($t,(Join-Path $t 'Modules'),(Join-Path $t 'Gegevens'))) { [IO.Directory]::CreateDirectory($d)|Out-Null }
Copy-Item -LiteralPath (Join-Path $src 'Onderhoud.ps1') -Destination $t
$modules=@('Automatisering','BackupPlan','Beleid','Centrum','CentrumTaken','Diagnostiek','OneDriveProfiel','OneDriveStatus','Regels','Scannen','VeiligeActies')
foreach ($module in $modules) { Copy-Item -LiteralPath (Join-Path $src "Modules\$module.ps1") -Destination (Join-Path $t 'Modules') }
'function Initialize-ManagerPrivacy($ManagerRoot) {}' | Add-Content -Encoding UTF8 (Join-Path $t 'Modules\Scannen.ps1')
'function Invoke-CentreHealth($Data,$Settings) { @{Status="Gereed";Detail="Test"} }' | Add-Content -Encoding UTF8 (Join-Path $t 'Modules\CentrumTaken.ps1')
'{"CpuGrens":101,"AccuUitstellen":false,"Meldingen":false}' | Set-Content -Encoding UTF8 (Join-Path $t 'Gegevens\centrum.json')
'[IO.File]::AppendAllText((Join-Path $PSScriptRoot "rapport-marker.txt"),"x"); [IO.File]::AppendAllText((Join-Path $PSScriptRoot "volgorde.txt"),"R")' | Set-Content -Encoding UTF8 (Join-Path $t 'Manager.ps1')
'[IO.File]::AppendAllText((Join-Path $PSScriptRoot "organisatie-marker.txt"),"x"); [IO.File]::AppendAllText((Join-Path $PSScriptRoot "volgorde.txt"),"O")' | Set-Content -Encoding UTF8 (Join-Path $t 'OrganiseerWerk.ps1')
'param($Mode,$OutputPath); [IO.File]::AppendAllText((Join-Path $PSScriptRoot "scan-marker.txt"),"x"); [IO.File]::AppendAllText((Join-Path $PSScriptRoot "volgorde.txt"),"D"); if(Test-Path (Join-Path $PSScriptRoot "faal-scan")) {exit 7}; [IO.File]::WriteAllLines($OutputPath,@("test","test","test","test","test","test","test"))' | Set-Content -Encoding UTF8 (Join-Path $t 'ScanWerk.ps1')
$cfg=[ordered]@{Gepauzeerd=$false;RapportIntervalDagen=30;DuplicaatIntervalDagen=30;OrganiseerIntervalDagen=1;AutomatischeDuplicaatScan=$true;AutomatischMedia=$true;ExtraUitsluitingen=@()}
$configPath=Join-Path $t 'Gegevens\instellingen.json'; $cfg | ConvertTo-Json | Set-Content -Encoding UTF8 $configPath
& powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File (Join-Path $t 'Onderhoud.ps1'); if ($LASTEXITCODE -ne 0) {throw 'Eerste onderhoud mislukt.'}
& powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File (Join-Path $t 'Onderhoud.ps1'); if ($LASTEXITCODE -ne 0) {throw 'Herhaald onderhoud mislukt.'}
if ([IO.File]::ReadAllText((Join-Path $t 'rapport-marker.txt')) -ne 'x' -or [IO.File]::ReadAllText((Join-Path $t 'organisatie-marker.txt')) -ne 'x' -or [IO.File]::ReadAllText((Join-Path $t 'scan-marker.txt')) -ne 'x') { throw 'Onderhoudsinterval is niet gerespecteerd.' }
if ([IO.File]::ReadAllText((Join-Path $t 'volgorde.txt')) -ne 'ODR') { throw 'Rapport is niet na de onderhoudstaken uitgevoerd.' }
$cfg.Gepauzeerd=$true; $cfg | ConvertTo-Json | Set-Content -Encoding UTF8 $configPath
& powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File (Join-Path $t 'Onderhoud.ps1'); if ($LASTEXITCODE -ne 0) {throw 'Gepauzeerd onderhoud mislukt.'}
if ([IO.File]::ReadAllText((Join-Path $t 'organisatie-marker.txt')) -ne 'x') { throw 'Pauze wordt niet gerespecteerd.' }
$t2=Join-Path $PSScriptRoot ('onderhoud-fout-' + [guid]::NewGuid().ToString('N'))
foreach($d in @($t2,(Join-Path $t2 'Modules'),(Join-Path $t2 'Gegevens'))) { [IO.Directory]::CreateDirectory($d)|Out-Null }
foreach($name in 'Onderhoud.ps1','Manager.ps1','OrganiseerWerk.ps1','ScanWerk.ps1') { Copy-Item -LiteralPath (Join-Path $t $name) -Destination $t2 }
foreach($module in $modules) { Copy-Item -LiteralPath (Join-Path $t "Modules\$module.ps1") -Destination (Join-Path $t2 'Modules') }
Copy-Item -LiteralPath (Join-Path $t 'Gegevens\centrum.json') -Destination (Join-Path $t2 'Gegevens')
$cfg.Gepauzeerd=$false; $cfg | ConvertTo-Json | Set-Content -Encoding UTF8 (Join-Path $t2 'Gegevens\instellingen.json')
[IO.File]::WriteAllText((Join-Path $t2 'faal-scan'),'test')
$ErrorActionPreference='Continue'; $null=& powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File (Join-Path $t2 'Onderhoud.ps1') 2>&1; $code=$LASTEXITCODE; $ErrorActionPreference='Stop'
if ($code -eq 0 -or [IO.File]::ReadAllText((Join-Path $t2 'volgorde.txt')) -ne 'ODR') { throw 'Onafhankelijke taken zijn na een fout niet uitgevoerd.' }
$events=@(Get-Content (Join-Path $t2 'Gegevens\onderhoud-incidenten.jsonl') | ConvertFrom-Json)
if ($events.Count -ne 1 -or $events[0].Taak -ne 'Duplicaten') { throw 'Scanincident niet geregistreerd.' }
'Automatische aansturing, volgorde, pauze en onafhankelijke foutafhandeling gecontroleerd.'
