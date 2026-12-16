#requires -Version 5.1
param([switch]$Verwijder)
. (Join-Path $PSScriptRoot 'Modules\Beleid.ps1')
Assert-ManagerPolicy
$ErrorActionPreference='Stop'
$name='PC Organisation Manager - Automation Centre'
$user=[Security.Principal.WindowsIdentity]::GetCurrent()
$watcher=Join-Path $PSScriptRoot 'AutomationWatcher.ps1'
$arguments='-NoProfile -ExecutionPolicy RemoteSigned -WindowStyle Hidden -File "'+$watcher+'"'
$existing=Get-ScheduledTask -TaskName $name -ErrorAction SilentlyContinue
if ($existing) {
  $owner=$existing.Principal.UserId
  if ($owner -notin @($user.Name,$user.User.Value) -or $existing.Actions.Count -ne 1 -or $existing.Actions[0].Arguments -cne $arguments) {
    throw 'Een bestaande taak met dezelfde naam heeft een andere eigenaar of opdracht.'
  }
  if ($Verwijder) {
    Stop-ScheduledTask -InputObject $existing
    Unregister-ScheduledTask -InputObject $existing -Confirm:$false
    return
  }
  return $existing
}
if ($Verwijder) { return }
$action=New-ScheduledTaskAction -Execute (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe') -Argument $arguments
$logon=New-ScheduledTaskTrigger -AtLogOn -User $user.Name
$repeat=New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(5) -RepetitionInterval (New-TimeSpan -Minutes 5)
$settings=New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -MultipleInstances IgnoreNew -ExecutionTimeLimit ([timespan]::Zero)
$principal=New-ScheduledTaskPrincipal -UserId $user.Name -LogonType Interactive -RunLevel Limited
Register-ScheduledTask -TaskName $name -Action $action -Trigger @($logon,$repeat) -Settings $settings -Principal $principal -Description 'Lokale bestandswatcher en onderhoudsvangnet voor PC Organisation Manager.' | Out-Null
Start-ScheduledTask -TaskName $name
Get-ScheduledTask -TaskName $name

