$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '..\Modules\Opslagadvies.ps1')
$now=[datetime]'2026-12-02T12:00:00'
$files=@([pscustomobject]@{Length=2GB;LastWriteTime=$now.AddYears(-3)},[pscustomobject]@{Length=1GB;LastWriteTime=$now.AddDays(-1)},[pscustomobject]@{Length=100;LastWriteTime=$now.AddYears(-4)})
$advice=@(Get-CleanupSuggestions $files $now)
if ($advice.Count -ne 3 -or $advice[0] -notmatch 'Beoordeel 2 bestanden' -or $advice[1] -notmatch 'Beoordeel 2 bestanden ouder' -or $advice[2] -notmatch 'verplaatst of verwijdert hierbij niets') { throw 'Opruimvoorstellen zijn onjuist.' }
'Opslag- en archiefvoorstellen met synthetische gegevens gecontroleerd.'
