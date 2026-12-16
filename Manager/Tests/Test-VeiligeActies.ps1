$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '..\Modules\VeiligeActies.ps1')
$test = Join-Path $PSScriptRoot ('run-' + [guid]::NewGuid().ToString('N'))
[IO.Directory]::CreateDirectory($test) | Out-Null
foreach ($name in 'bron','doel','backup') { [IO.Directory]::CreateDirectory((Join-Path $test $name)) | Out-Null }
$src=Join-Path $test 'bron\voorbeeld.txt'; $dst=Join-Path $test 'doel\voorbeeld.txt'; $backup=Join-Path $test 'backup\voorbeeld.txt'; $journal=Join-Path $test 'journaal.jsonl'
[IO.File]::WriteAllText($src,'uitsluitend synthetische testgegevens')
Invoke-VerifiedMove $src $dst $backup $journal
if ((Test-Path -LiteralPath $src) -or !(Test-Path -LiteralPath $dst) -or !(Test-Path -LiteralPath $backup)) { throw 'Verplaatsing mislukt.' }
$entry = Get-Content -LiteralPath $journal | ConvertFrom-Json | Where-Object Event -eq MoveComplete
Undo-VerifiedMove $entry $journal
if (!(Test-Path -LiteralPath $src) -or (Test-Path -LiteralPath $dst)) { throw 'Rollback mislukt.' }
[IO.File]::WriteAllText($dst,'bezet')
try { Invoke-VerifiedMove $src $dst (Join-Path $test 'backup\tweede.txt') $journal; throw 'Conflictcontrole faalde.' } catch { if ($_.Exception.Message -eq 'Conflictcontrole faalde.') { throw } }
if ([IO.File]::ReadAllText($dst) -ne 'bezet') { throw 'Doel overschreven.' }
$src2=Join-Path $test 'bron\tweede.txt'; $dst2=Join-Path $test 'doel\tweede.txt'; $bak2=Join-Path $test 'backup\tweede.txt'
[IO.File]::WriteAllText($src2,'origineel'); Invoke-VerifiedMove $src2 $dst2 $bak2 $journal
$entry2=Get-Content $journal | ConvertFrom-Json | Where-Object { $_.Event -eq 'MoveComplete' -and $_.Source -eq $src2 } | Select-Object -First 1
[IO.File]::WriteAllText($dst2,'gewijzigd')
try { Undo-VerifiedMove $entry2 $journal; throw 'Gewijzigd doel geaccepteerd.' } catch { if ($_.Exception.Message -eq 'Gewijzigd doel geaccepteerd.') { throw } }
if ([IO.File]::ReadAllText($dst2) -ne 'gewijzigd' -or (Test-Path $src2)) { throw 'Onveilig herstel uitgevoerd.' }
$src3=Join-Path $test 'bron\uitgesloten.txt'; [IO.File]::WriteAllText($src3,'synthetisch uitgesloten')
$blocked=Get-CheckedHash $src3; $script:ManagerBlockedHashes=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase); $null=$script:ManagerBlockedHashes.Add($blocked)
try { Invoke-VerifiedMove $src3 (Join-Path $test 'doel\uitgesloten.txt') (Join-Path $test 'backup\uitgesloten.txt') $journal; throw 'Uitgesloten hash geaccepteerd.' } catch { if ($_.Exception.Message -eq 'Uitgesloten hash geaccepteerd.') { throw } }
if (!(Test-Path $src3)) { throw 'Uitgesloten bestand verplaatst.' }
'Verplaatsing, back-up, rollback, conflicten en wijzigingscontrole geslaagd.'
