$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '..\Modules\VeiligeActies.ps1')
$test=Join-Path $PSScriptRoot ('koppeling-' + [guid]::NewGuid().ToString('N')); $dir=Join-Path $test 'doel'; [IO.Directory]::CreateDirectory($dir) | Out-Null
$link=Join-Path $test 'junction'
try { New-Item -ItemType Junction -Path $link -Target $dir | Out-Null } catch { Write-Warning 'Junctiontest overgeslagen: deze omgeving staat het maken van een junction niet toe.'; return }
$script:ManagerAllowedCloudRoot=$test
try { $null=Assert-PlainPath (Join-Path $link 'bestand.txt'); throw 'Junction onterecht toegelaten.' } catch { if ($_.Exception.Message -eq 'Junction onterecht toegelaten.') { throw } }
'Junction ook binnen toegestane cloudbasis geweigerd.'
