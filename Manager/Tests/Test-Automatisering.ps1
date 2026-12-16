$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '..\Modules\Automatisering.ps1')
$now=Get-Date
if (!(Test-MaintenanceDue $null 30 $now)) { throw 'Eerste onderhoud niet gepland.' }
if (Test-MaintenanceDue $now.ToString('o') 30 $now) { throw 'Te vroeg onderhoud gepland.' }
if (!(Test-MaintenanceDue $now.AddDays(-31).ToString('o') 30 $now)) { throw 'Onderhoud ten onrechte uitgesteld.' }
$cfg=Read-MaintenanceConfig (Join-Path $PSScriptRoot '..\Gegevens\instellingen.json')
if ($cfg.RapportIntervalDagen -lt 1) { throw 'Configuratie ongeldig.' }
'Intervallen en configuratie gecontroleerd.'
