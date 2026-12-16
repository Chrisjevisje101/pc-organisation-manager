$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.Windows.Forms
$manager=Split-Path $PSScriptRoot -Parent
. (Join-Path $manager 'Modules\VeiligeActies.ps1'); . (Join-Path $manager 'Modules\Scannen.ps1'); . (Join-Path $manager 'Modules\Automatisering.ps1'); . (Join-Path $manager 'Modules\DashboardUI.ps1')
$root=Join-Path $PSScriptRoot ('historie-' + [guid]::NewGuid().ToString('N')); $data=Join-Path $root 'Gegevens'; [IO.Directory]::CreateDirectory($data)|Out-Null
$cfg=@{Gepauzeerd=$false;RapportIntervalDagen=30;DuplicaatIntervalDagen=30;OrganiseerIntervalDagen=1;AutomatischeDuplicaatScan=$false;AutomatischMedia=$false;ExtraUitsluitingen=@('C:\Data\Private')}; $cfg | ConvertTo-Json | Set-Content -Encoding UTF8 (Join-Path $data 'instellingen.json')
$script:ManagerBlockedPaths=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase); $null=$script:ManagerBlockedPaths.Add('C:\Data\geblokkeerd.txt')
$script:ManagerBlockedHashes=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase); $null=$script:ManagerBlockedHashes.Add(('B'*64))
$lines=@('PC Organisation Manager — Duplicaten',('SHA-256: '+('A'*64)),'  C:\Data\goed.txt','  C:\Data\goed-twee.txt','  C:\Data\Private\geheim.txt','  C:\Data\wachtwoord.txt','  C:\Data\geblokkeerd.txt','',('SHA-256: '+('B'*64)),'  C:\Data\hash-uitgesloten.txt','',('SHA-256: '+('C'*64)),'  C:\Data\alleen.txt','  C:\Data\Private\tweede.txt')
$file=Join-Path $data 'test.txt'; [IO.File]::WriteAllLines($file,[string[]]$lines,[Text.UTF8Encoding]::new($true))
$result=Read-DashboardScanResult $file
if ($result -notmatch 'goed\.txt' -or $result -notmatch 'goed-twee\.txt' -or $result -match '(?i)geheim|wachtwoord|geblokkeerd|hash-uitgesloten|alleen\.txt') { throw 'Historische scan bevat onjuist gefilterde paden of een onvolledige groep.' }
'Heropenen van scan respecteert privacy- en extra uitsluitingen.'
