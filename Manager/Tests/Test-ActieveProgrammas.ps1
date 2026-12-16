$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '..\Modules\Scannen.ps1')
$mock=@([pscustomobject]@{Path='C:\Data\ActiefProgramma\app.exe'},[pscustomobject]@{Path='C:\Data\ActiefProgramma\helper.exe'},[pscustomobject]@{Path=$null})
$s=Get-ManagerActiveProgramSnapshot $mock
if (@($s.Folders).Count -ne 1 -or $s.Folders[0] -ne 'C:\Data\ActiefProgramma' -or $s.Unknown -ne 1) { throw 'Actieve programmamap is niet correct herkend.' }
if (!(Test-ManagerExtraExclusion 'C:\Data\ActiefProgramma\bestand.txt' @($s.Folders))) { throw 'Actieve programmamap wordt niet uitgesloten.' }
'Actieve programmamappen en onbekende procespaden gecontroleerd.'
