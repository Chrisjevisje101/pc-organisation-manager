$ErrorActionPreference='Stop'
$name='PC Organisation Manager - Maandrapport'
$t=Get-ScheduledTask -TaskName $name -ErrorAction Stop
if ($t.Actions.Count -ne 1 -or $t.Actions[0].Arguments -notmatch 'Manager\\Manager\.ps1.*-Rapport') { throw 'Bestaande taak wijkt af; geen wijziging.' }
$backup='C:\PC-organisatie\Manager\Gegevens\taak-voor-configuratie.xml'
if (Test-Path -LiteralPath $backup) { throw 'Taakarchief bestaat al; geen wijziging.' }
[IO.File]::WriteAllText($backup,(Export-ScheduledTask -TaskName $name),[Text.UTF8Encoding]::new($true))
$command='powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File "C:\PC-organisatie\Manager\Onderhoud.ps1"'
& schtasks.exe /Create /TN $name /SC DAILY /ST 12:00 /TR $command /F | Out-Null
if ($LASTEXITCODE -ne 0) { throw 'Taak kon niet worden bijgewerkt; oude definitie is gearchiveerd.' }
$changed=Get-ScheduledTask -TaskName $name -ErrorAction Stop
if ($changed.Actions[0].Arguments -notmatch 'Manager\\Onderhoud\.ps1') { throw 'Controle van taakopdracht mislukt; controleer archief.' }
$settings=New-ScheduledTaskSettingsSet -StartWhenAvailable
Set-ScheduledTask -TaskName $name -Settings $settings | Out-Null
[pscustomobject]@{Naam=$name;Actie=$changed.Actions[0].Arguments;Status=$changed.State;Backup=$backup}
