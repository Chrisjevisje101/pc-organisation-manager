$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
foreach ($module in 'VeiligeActies','Automatisering','Centrum') {
  . (Join-Path $PSScriptRoot "..\Modules\$module.ps1")
}
. (Join-Path $PSScriptRoot '..\Modules\InstellingenUI.ps1')
$t=Join-Path $PSScriptRoot ('instellingen-' + [guid]::NewGuid().ToString('N')); [IO.Directory]::CreateDirectory($t)|Out-Null
$config=Join-Path $t 'instellingen.json'; $sample=@{Gepauzeerd=$false;RapportIntervalDagen=30;DuplicaatIntervalDagen=30;OrganiseerIntervalDagen=1;AutomatischeDuplicaatScan=$false;AutomatischMedia=$false;ExtraUitsluitingen=@()}; $sample | ConvertTo-Json | Set-Content -Encoding UTF8 $config
$timer=[Windows.Forms.Timer]::new(); $timer.Interval=300
$timer.Add_Tick({
  $dialog=@([Windows.Forms.Application]::OpenForms | Where-Object Text -eq 'Onderhoudsinstellingen') | Select-Object -First 1
  if (!$dialog) { return }
  $timer.Stop(); $dialog.Opacity=0
  $checks=@($dialog.Controls | Where-Object { $_ -is [Windows.Forms.CheckBox] }); $checks[0].Checked=$true
  $numbers=@($dialog.Controls | Where-Object { $_ -is [Windows.Forms.NumericUpDown] }); $numbers[0].Value=14; $numbers[1].Value=21; $numbers[2].Value=2
  $save=@($dialog.Controls | Where-Object { $_ -is [Windows.Forms.Button] -and $_.Text -eq 'Opslaan' }) | Select-Object -First 1
  $save.PerformClick()
})
$timer.Start(); $result=Show-MaintenanceSettings $config; $timer.Dispose()
$after=Read-MaintenanceConfig $config
if ($result -ne [Windows.Forms.DialogResult]::OK -or !$after.Gepauzeerd -or $after.RapportIntervalDagen -ne 14 -or $after.DuplicaatIntervalDagen -ne 21 -or $after.OrganiseerIntervalDagen -ne 2) { throw 'Instellingen zijn niet correct opgeslagen.' }
'Instellingenscherm bewaart pauze en intervallen correct.'
