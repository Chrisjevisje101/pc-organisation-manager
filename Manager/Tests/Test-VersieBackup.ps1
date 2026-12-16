$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '..\Modules\VeiligeActies.ps1')
. (Join-Path $PSScriptRoot '..\Modules\VersieBackup.ps1')
$test=Join-Path $PSScriptRoot ('versie-' + [guid]::NewGuid().ToString('N')); [IO.Directory]::CreateDirectory($test) | Out-Null
$root=Join-Path $test 'backup'; [IO.Directory]::CreateDirectory($root) | Out-Null
$src=Join-Path $test 'test.txt'; $journal=Join-Path $test 'journaal.jsonl'; [IO.File]::WriteAllText($src,'versie een')
$null=Save-BackupVersion $src $root $journal
$again=Save-BackupVersion $src $root $journal
if ($again -notmatch 'Ongewijzigd') { throw 'Ongewijzigde bestanden niet herkend.' }
$other=Join-Path $test 'ander.txt'; [IO.File]::WriteAllText($other,'versie een'); $null=Save-BackupVersion $other $root $journal
if (@(Get-ChildItem (Join-Path $root 'Versies') -File).Count -ne 1) { throw 'Identieke bestanden dubbel opgeslagen.' }
try { [IO.File]::WriteAllText((Join-Path $test 'groot.txt'),'meer'); Save-BackupVersion (Join-Path $test 'groot.txt') $root $journal 1; throw 'Limietcontrole faalde.' } catch { if ($_.Exception.Message -eq 'Limietcontrole faalde.') { throw } }
[IO.File]::WriteAllText($src,'versie twee'); $null=Save-BackupVersion $src $root $journal
$records=@(Get-Content $journal | ConvertFrom-Json | Where-Object Event -eq BackupComplete)
if ($records.Count -ne 2) { throw 'Versiebeheer mislukt.' }
$target=Join-Path $test 'terug.txt'; Restore-BackupVersion $records[0] $target $journal
if ([IO.File]::ReadAllText($target) -ne 'versie een') { throw 'Herstel mislukt.' }
try { Restore-BackupVersion $records[1] $target $journal; throw 'Conflictcontrole faalde.' } catch { if ($_.Exception.Message -eq 'Conflictcontrole faalde.') { throw } }
'Versies, deduplicatie, herstel en conflictcontrole geslaagd.'
