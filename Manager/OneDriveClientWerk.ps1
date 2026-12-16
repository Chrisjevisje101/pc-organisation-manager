#requires -Version 5.1
param([Parameter(Mandatory=$true)][ValidatePattern('^[a-f0-9]{32}$')][string]$Token)
. (Join-Path $PSScriptRoot 'Modules\Beleid.ps1')
Assert-ManagerPolicy
$ErrorActionPreference='Stop'
foreach ($name in 'VeiligeActies','Centrum','OneDriveProfiel') { . (Join-Path $PSScriptRoot ('Modules\'+$name+'.ps1')) }
$identity=[Security.Principal.WindowsIdentity]::GetCurrent()
if (([Security.Principal.WindowsPrincipal]::new($identity)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw 'Start de OneDrive-clientbesturing uit de gewone Windows-sessie.' }
$data=Join-Path $PSScriptRoot 'Gegevens'
$path=Get-CentreClientCommandPath $data $Token
$until=[datetime]::UtcNow.AddMinutes(3)
$previous=''
while ([datetime]::UtcNow -lt $until) {
  $request=Read-CentreJson $path
  if ($request.Actie -eq 'Klaar') { [IO.File]::Delete($path); return }
  if ($request.Id -and $request.Id -ne $previous -and $request.Actie -in @('Start','Stop')) {
    $previous=$request.Id
    $executables=@(Get-CentreOneDriveExecutables)
    if (!$executables.Count) { throw 'Geen verifieerbare OneDrive-client.' }
    $running=@(Get-CentreOneDriveProcesses)
    if (@($running | Where-Object {$_.Path -notin $executables}).Count) { throw 'Onbekend OneDrive-procespad.' }
    if ($request.Actie -eq 'Stop' -and $running.Count) {
      Start-Process -FilePath $running[0].Path -ArgumentList '/shutdown' -WindowStyle Hidden
    } elseif ($request.Actie -eq 'Start' -and !$running.Count) {
      Start-Process -FilePath $executables[0] -ArgumentList '/background' -WindowStyle Hidden
    }
  }
  Start-Sleep -Milliseconds 500
}

