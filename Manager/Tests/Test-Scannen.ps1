$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '..\Modules\VeiligeActies.ps1')
. (Join-Path $PSScriptRoot '..\Modules\Scannen.ps1')
Initialize-ManagerPrivacy (Split-Path $PSScriptRoot -Parent)
if ('C:\Users\CodexSandboxOnline\bestand.txt' -notmatch $script:ManagerExclude -or 'C:\Users\CodexSandboxOffline\bestand.txt' -notmatch $script:ManagerExclude) { throw 'Systeemprofielen zijn niet uitgesloten.' }
if ('C:\Users\Gebruiker\.cache\codex-runtimes\bestand.txt' -notmatch $script:ManagerExclude -or 'C:\Users\Gebruiker\.codex\config.txt' -notmatch $script:ManagerExclude) { throw 'Ontwikkel- en cachemappen zijn niet uitgesloten.' }
if (!(Test-ManagerExtraExclusion 'C:\Data\Voorbeeld\a.txt' @('C:\Data\Voorbeeld')) -or (Test-ManagerExtraExclusion 'C:\Data\Voorbeeld2\a.txt' @('C:\Data\Voorbeeld'))) { throw 'Grens van uitsluitingspad onjuist.' }
$script:ManagerExclude = '(?i)(^|\\)(Windows|AppData)(\\|$)'
$t=Join-Path $PSScriptRoot ('scan-' + [guid]::NewGuid().ToString('N')); [IO.Directory]::CreateDirectory($t) | Out-Null
$scanRoot=Join-Path $t 'data'; [IO.Directory]::CreateDirectory($scanRoot) | Out-Null
[IO.File]::WriteAllText((Join-Path $scanRoot 'een.txt'),'synthetisch'); [IO.File]::WriteAllText((Join-Path $scanRoot 'twee.txt'),'synthetisch'); [IO.File]::WriteAllText((Join-Path $scanRoot 'password.txt'),'synthetisch'); [IO.File]::WriteAllText((Join-Path $scanRoot 'actief.lock'),'synthetisch'); [IO.File]::WriteAllText((Join-Path $scanRoot 'actief.sqlite-wal'),'synthetisch')
$c=Join-Path $t 'resultaat.cache'; $r=Find-ManagerDuplicates @($scanRoot) $c
if ($r.Files -ne 2 -or $r.Groups.Count -ne 1 -or $r.Groups[0].Paths.Count -ne 2) { throw 'Scan of uitsluiting faalt.' }
$filtered=@(Get-SafeCandidates @($scanRoot) @((Join-Path $scanRoot 'twee.txt')))
if ($filtered.Count -ne 1) { throw 'Extra bestandsuitsluiting werkt niet.' }
$second=Find-ManagerDuplicates @($scanRoot) $c
if ($second.Groups.Count -ne 1) { throw 'Cachehergebruik mislukt.' }
$changed=Join-Path $scanRoot 'twee.txt'; $stamp=(Get-Item $changed).LastWriteTimeUtc
[IO.File]::WriteAllText($changed,'verschillen'); (Get-Item $changed).LastWriteTimeUtc=$stamp
$third=Find-ManagerDuplicates @($scanRoot) $c
if ($third.Groups.Count -ne 0 -or $third.Errors -lt 1) { throw 'Gewijzigde bestanden niet correct behandeld.' }
if (@($third.FailureDetails | Where-Object Reden -eq 'Bestand gewijzigd tijdens controle').Count -ne 1) { throw 'Scanprobleem niet opgenomen in details.' }
$fourth=Find-ManagerDuplicates @($scanRoot) $c
if ($fourth.Groups.Count -ne 0) { throw 'Verouderde cache niet hersteld.' }
$lockedRoot=Join-Path $t 'bezet'; [IO.Directory]::CreateDirectory($lockedRoot)|Out-Null
$locked=Join-Path $lockedRoot 'eerste.txt'; $other=Join-Path $lockedRoot 'tweede.txt'
[IO.File]::WriteAllText($locked,'123456789'); [IO.File]::WriteAllText($other,'123456789')
$handle=[IO.File]::Open($locked,[IO.FileMode]::Open,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)
try { $lockResult=Find-ManagerDuplicates @($lockedRoot) (Join-Path $t 'slot.cache') } finally { $handle.Dispose() }
if ($lockResult.Errors -ne 1 -or @($lockResult.FailureDetails | Where-Object { $_.Pad -eq $locked -and $_.Reden -match 'mogelijk in gebruik' }).Count -ne 1) { throw 'Oorzaak van een vergrendeld testbestand ontbreekt.' }
'Brede scan, privacyfilter, cache en wijzigingen gecontroleerd met testgegevens.'

