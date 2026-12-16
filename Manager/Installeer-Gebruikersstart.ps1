$ErrorActionPreference = 'Stop'
$manager = 'C:\PC-organisatie\Manager\Start-Manager.cmd'
$script = 'C:\PC-organisatie\Manager\Manager.ps1'
$desktop = [Environment]::GetFolderPath('Desktop')
$linkPath = Join-Path $desktop 'PC Organisation Manager.lnk'
$taskName = 'PC Organisation Manager - Maandrapport'
if (Test-Path -LiteralPath $linkPath) { throw 'De snelkoppeling bestaat al; niets overschreven.' }
if (Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue) { throw 'De maandtaak bestaat al; niets gewijzigd.' }
if (!(Test-Path -LiteralPath $manager) -or !(Test-Path -LiteralPath $script)) { throw 'Manager ontbreekt.' }
$command = 'powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File "C:\PC-organisatie\Manager\Manager.ps1" -Rapport'
& schtasks.exe /Create /TN $taskName /SC MONTHLY /D 1 /ST 12:00 /TR $command | Out-Null
if ($LASTEXITCODE -ne 0) { throw 'Maandtaak kon niet worden aangemaakt.' }
try {
  $shell = New-Object -ComObject WScript.Shell
  $link = $shell.CreateShortcut($linkPath)
  $link.TargetPath = $manager
  $link.WorkingDirectory = 'C:\PC-organisatie\Manager'
  $link.Description = 'Lokaal dashboard PC Organisation Manager'
  $link.Save()
} catch { Write-Error ('Maandtaak is aangemaakt, snelkoppeling niet: ' + $_.Exception.Message); exit 1 }
[pscustomobject]@{ Taak=$taskName; Snelkoppeling=$linkPath; Status=(Get-ScheduledTask -TaskName $taskName).State }

