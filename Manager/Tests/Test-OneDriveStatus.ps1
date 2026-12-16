$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '..\Modules\VeiligeActies.ps1')
. (Join-Path $PSScriptRoot '..\Modules\OneDriveStatus.ps1')
$t=Join-Path $PSScriptRoot ('sync-' + [guid]::NewGuid().ToString('N')); $v=Join-Path $t 'Versies'; $r=Join-Path $t 'Verwijzingen'
[IO.Directory]::CreateDirectory($v)|Out-Null; [IO.Directory]::CreateDirectory($r)|Out-Null
[IO.File]::WriteAllText((Join-Path $v 'test.version'),'synthetisch')
$status=Get-CloudSyncSummary $t
if ($status.Totaal -ne 1 -or $status.Gesynchroniseerd -ne 0 -or $status.NietBevestigd -ne 1) { throw 'Lokaal testbestand ten onrechte als gesynchroniseerd weergegeven.' }
$journal=Join-Path $t 'test-journaal.jsonl'
$entry=@{Event='BackupComplete';Version=(Join-Path $v 'test.version');Reference=(Join-Path $r 'ontbreekt.json')}
Write-Journal $journal $entry
$checked=Get-CloudSyncSummary $t $journal
if ($checked.Verwacht -ne 2 -or $checked.Ontbrekend -ne 1) { throw 'Ontbrekende back-upgegevens niet herkend.' }
'Niet-gesynchroniseerd testbestand correct herkend.'
