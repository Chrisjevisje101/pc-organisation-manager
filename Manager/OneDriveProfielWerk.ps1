#requires -Version 5.1
param([ValidateSet('Online','Offline','Herstel','Test','Lezen')][string]$Mode,[string]$VerwachteSid,[string]$Token)
$ErrorActionPreference='Stop'
if ($Mode -ne 'Lezen') {
  throw 'Windows-profielbediening vereist een beveiligde helperinstallatie en vrijgave na de praktijkproef.'
}
. (Join-Path $PSScriptRoot 'Modules\Beleid.ps1')
Assert-ManagerPolicy
. (Join-Path $PSScriptRoot 'Modules\VeiligeActies.ps1')
. (Join-Path $PSScriptRoot 'Modules\Centrum.ps1')
(Get-CentreProfile (Join-Path $PSScriptRoot 'Gegevens')).Modus
