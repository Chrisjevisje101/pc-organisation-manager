$ErrorActionPreference='Stop'
$name='PC Organisation Manager - Maandrapport'
$task=Get-ScheduledTask -TaskName $name -ErrorAction Stop
if ($task.Actions.Count -ne 1 -or $task.Actions[0].Arguments -notmatch 'Manager\\Onderhoud\.ps1' -or $task.Actions[0].Arguments -notmatch '-ExecutionPolicy Bypass') { throw 'De taak wijkt af; geen wijziging.' }
$archive='C:\PC-organisatie\Manager\Gegevens\taak-voor-uitvoeringsbeleid.xml'
if (Test-Path -LiteralPath $archive) { throw 'Taakarchief bestaat al; geen wijziging.' }
[IO.File]::WriteAllText($archive,(Export-ScheduledTask -TaskName $name),[Text.UTF8Encoding]::new($true))
$action=New-ScheduledTaskAction -Execute 'powershell.exe' -Argument '-NoProfile -ExecutionPolicy RemoteSigned -File "C:\PC-organisatie\Manager\Onderhoud.ps1"'
Set-ScheduledTask -TaskName $name -Action $action | Out-Null
$t=Get-ScheduledTask -TaskName $name
if ($t.Actions[0].Arguments -notmatch '-ExecutionPolicy RemoteSigned' -or !$t.Settings.StartWhenAvailable) { throw 'Nacontrole mislukt; controleer bewaarde taakdefinitie.' }
'Taakactie bijgewerkt en gecontroleerd; planning en oude definitie behouden.'
