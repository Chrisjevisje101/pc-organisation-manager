function New-CentreDialog([string]$Title,[int]$Width,[int]$Height) {
  $dialog=[Windows.Forms.Form]::new()
  $dialog.Text=$Title; $dialog.ClientSize=[Drawing.Size]::new($Width,$Height)
  $dialog.StartPosition='CenterParent'; $dialog.MinimizeBox=$false; $dialog.MaximizeBox=$false
  $dialog.FormBorderStyle='FixedDialog'; $dialog.AutoScaleMode='Dpi'
  return $dialog
}
function Add-CentreButton($Dialog,[string]$Title,[int]$X,[int]$Y,[int]$Width,[scriptblock]$Action) {
  $button=[Windows.Forms.Button]::new()
  $button.Text=$Title; $button.SetBounds($X,$Y,$Width,30)
  $button.Add_Click($Action); $Dialog.Controls.Add($button)
}
function Add-CentreField($Dialog,[string]$Title,$Control,[int]$Y) {
  $label=[Windows.Forms.Label]::new()
  $label.Text=$Title; $label.SetBounds(14,$Y+3,230,25)
  $Control.SetBounds(254,$Y,410,26)
  $Dialog.Controls.Add($label); $Dialog.Controls.Add($Control)
}
function Request-CentreProfile([string]$Root,[ValidateSet('Online','Offline','Herstel')][string]$Action) {
  $helper=Join-Path $Root 'Profielhelper'
  . (Assert-PlainPath (Join-Path $helper 'Protocol.ps1'))
  Assert-ProfileOperationalRelease
  $launcher=Assert-PlainPath (Join-Path $helper 'Start-Profielaanvraag.ps1')
  $executable=Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
  $arguments='-NoLogo -NoProfile -ExecutionPolicy RemoteSigned -File "{0}" -Operational -Action {1}' -f $launcher,$Action
  $start=[Diagnostics.ProcessStartInfo]::new($executable,$arguments)
  $start.UseShellExecute=$false
  $start.CreateNoWindow=$true
  $start.WorkingDirectory=$helper
  $start.EnvironmentVariables['PSModulePath']=Join-Path ([IO.Path]::GetDirectoryName($executable)) 'Modules'
  $process=[Diagnostics.Process]::Start($start)
  if ($process) { $process.Dispose() }
}
function Show-CentreError($ErrorRecord) {
  [void][Windows.Forms.MessageBox]::Show($ErrorRecord.Exception.Message,'Automation Centre')
}
function Start-CentreWorker([string]$Root) {
  $launcher=Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
  $args='-NoProfile -ExecutionPolicy RemoteSigned -File "'+(Join-Path $Root 'Onderhoud.ps1')+'"'
  Start-Process -FilePath $launcher -ArgumentList $args -WindowStyle Hidden
}
function Request-CentreBackup([string]$Root) {
  $data=Join-Path $Root 'Gegevens'
  Assert-CentreOnline $data
  Add-Type -AssemblyName Microsoft.VisualBasic
  $answer=[Microsoft.VisualBasic.Interaction]::InputBox('Controleer de actuele vrije opslagruimte in OneDrive. Vul de vrije ruimte in MiB in. Deze bevestiging is 30 minuten geldig en geldt voor één poging.','OneDrive vrije ruimte','')
  if (!$answer) { return }
  $free=0L
  if (![long]::TryParse($answer,[ref]$free) -or $free -lt 1 -or $free -gt 100000000) { throw 'Geef een geldig positief aantal MiB op.' }
  $confirm=[Windows.Forms.MessageBox]::Show('Gebruik deze vrije ruimte voor de eerder goedgekeurde documentback-up?','Cloudruimte bevestigen','YesNo')
  if ($confirm -ne 'Yes') { return }
  if (Submit-CentreCloudTask $data OneDrive $free) { Start-CentreWorker $Root }
}
function Show-CentreOptions($Owner,[string]$Data) {
  $dialog=New-CentreDialog 'Automatiseringsinstellingen' 690 535
  try {
    $settings=Get-CentreSettings $Data
    $controls=@{}
    $fields=[ordered]@{
      Watcher=@('Bestandsgebeurtenissen gebruiken'); VangnetMinuten=@('Vangnetinterval (minuten)',1,1440)
      StabielSeconden=@('Bestand stabiel gedurende (seconden)',15,3600); Retries=@('Pogingen per taak of bestand',1,10)
      Stil=@('Stille modus'); AccuUitstellen=@('Zware taken uitstellen op accu')
      CpuGrens=@('Zware taken uitstellen bij CPU-belasting (%)',10,100); Meldingen=@('Windows-meldingen bij afwijkingen')
      Rapport=@('Gepland rapport inschakelen'); CloudBackup=@('Geplande OneDrive-back-up en integriteit')
      BackupDagen=@('Back-upinterval (dagen)',1,365); IntegriteitDagen=@('Integriteitsinterval (dagen)',1,365)
      GezondheidMinuten=@('Zelfcontrole-interval (minuten)',5,1440); MinimumVrijMiB=@('Melding onder vrije ruimte (MiB)',100,1048576)
      ExternVolume=@('Volumelabel externe back-upschijf')
    }
    $y=12
    foreach ($key in $fields.Keys) {
      $field=$fields[$key]
      if ($field.Count -eq 3) {
        $control=[Windows.Forms.NumericUpDown]::new()
        $control.Minimum=$field[1]; $control.Maximum=$field[2]; $control.Value=[int]$settings[$key]
      } elseif ($key -eq 'ExternVolume') {
        $control=[Windows.Forms.TextBox]::new(); $control.Text=$settings[$key]; $control.MaxLength=32
      } else {
        $control=[Windows.Forms.CheckBox]::new(); $control.Checked=[bool]$settings[$key]
      }
      $controls[$key]=$control
      Add-CentreField $dialog $field[0] $control $y
      $y+=31
    }
    Add-CentreButton $dialog 'Opslaan' 450 489 100 {
      try {
        $changes=[ordered]@{}
        foreach ($key in $fields.Keys) {
          $control=$controls[$key]
          if ($control -is [Windows.Forms.CheckBox]) { $changes[$key]=$control.Checked }
          elseif ($control -is [Windows.Forms.NumericUpDown]) { $changes[$key]=[int]$control.Value }
          else { $changes[$key]=$control.Text.Trim() }
        }
        Update-CentreConfig $Data 'centrum.json' $settings $changes
        $dialog.DialogResult='OK'; $dialog.Close()
      } catch { Show-CentreError $_ }
    }
    Add-CentreButton $dialog 'Annuleren' 556 489 106 { $dialog.Close() }
    [void]$dialog.ShowDialog($Owner)
  } finally { $dialog.Dispose() }
}
function Show-CentreLog($Owner,[string]$Title,[string]$Path) {
  $dialog=New-CentreDialog $Title 880 490
  try {
    $box=[Windows.Forms.TextBox]::new()
    $box.Multiline=$true; $box.ReadOnly=$true; $box.ScrollBars='Both'; $box.WordWrap=$false; $box.Dock='Fill'
    $dialog.Controls.Add($box)
    $safe=Assert-PlainPath $Path
    if ([IO.File]::Exists($safe)) {
      $lines=Get-Content -LiteralPath $safe -Encoding UTF8 -Tail 150
      $box.Lines=[string[]]@(foreach ($line in $lines) {
        try {
          $event=$line | ConvertFrom-Json
          '{0} | {1} {2} | {3}' -f $event.Tijd,$event.Taak,$event.Status,$event.Melding
        } catch { 'Onleesbare journaalregel.' }
      })
    } else { $box.Text='Er zijn nog geen registraties.' }
    [void]$dialog.ShowDialog($Owner)
  } finally { $dialog.Dispose() }
}
function Show-AutomationCentre($Owner,[string]$Root) {
  $data=Join-Path $Root 'Gegevens'
  $dialog=New-CentreDialog 'Automation Centre' 870 590
  $timer=[Windows.Forms.Timer]::new()
  try {
    $view=[Windows.Forms.TextBox]::new(); $view.Multiline=$true; $view.ReadOnly=$true; $view.ScrollBars='Both'; $view.WordWrap=$false
    $view.SetBounds(14,14,840,423); $dialog.Controls.Add($view)
    $tasks=[Windows.Forms.ComboBox]::new(); $tasks.DropDownStyle='DropDownList'
    $tasks.Items.AddRange(@('Regels','Duplicaten','OpslagArchief','Hashes','Rapport','OneDrive','Integriteit','Zelfcontrole','Organiseren'))
    $tasks.SelectedIndex=0; $tasks.SetBounds(14,451,180,30); $dialog.Controls.Add($tasks)
    $refresh={
      try {
        $text=(Get-CentreStatusText $data) -join "`r`n"
        if ($view.Text -ne $text) { $view.Text=$text }
      } catch { $view.Text=$_.Exception.Message }
    }
    Add-CentreButton $dialog 'Nu uitvoeren' 200 448 122 {
      try {
        if ($tasks.Text -eq 'OneDrive') { Request-CentreBackup $Root }
        elseif (Test-CentreLocalTask $tasks.Text) { $null=Submit-CentreLocalTask $data $tasks.Text }
        else { Add-CentreRequest $data $tasks.Text; Start-CentreWorker $Root }
        & $refresh
      } catch { Show-CentreError $_ }
    }
    Add-CentreButton $dialog 'Pauze / hervat' 328 448 122 {
      try {
        $path=Join-Path $data 'instellingen.json'
        $cfg=Read-MaintenanceConfig $path
        Set-CentrePause $data (!$cfg.Gepauzeerd)
        if ($cfg.Gepauzeerd) { Start-CentreWorker $Root }
        & $refresh
      } catch { Show-CentreError $_ }
    }
    Add-CentreButton $dialog 'Instellingen' 456 448 118 { Show-CentreOptions $dialog $data; & $refresh }
    Add-CentreButton $dialog 'Intervallen / uitsluiten' 580 448 160 { [void](Show-MaintenanceSettings (Join-Path $data 'instellingen.json')); & $refresh }
    Add-CentreButton $dialog 'Regelbeheer' 746 448 108 { Show-CentreRuleList $dialog $Root }
    Add-CentreButton $dialog 'OneDrive offline' 14 491 136 { try { Request-CentreProfile $Root Offline } catch { Show-CentreError $_ } }
    Add-CentreButton $dialog 'OneDrive online' 156 491 136 { try { Request-CentreProfile $Root Online } catch { Show-CentreError $_ } }
    Add-CentreButton $dialog 'Windows herstellen' 298 491 154 { try { Request-CentreProfile $Root Herstel } catch { Show-CentreError $_ } }
    Add-CentreButton $dialog 'Incidenten' 458 491 112 { try { Show-CentreLog $dialog 'Incidenten' (Join-Path $data 'onderhoud-incidenten.jsonl') } catch { Show-CentreError $_ } }
    Add-CentreButton $dialog 'Historie' 576 491 112 { try { Show-CentreLog $dialog 'Automatiseringshistorie' (Join-Path $data 'centrum-historie.jsonl') } catch { Show-CentreError $_ } }
    Add-CentreButton $dialog 'Herstelstatus' 694 491 160 {
      try {
        $status=Read-CentreJson (Join-Path $data 'herstel-status.json')
        $info=if ($status) { $status.Tijd+"`r`n"+$status.Details } else {'Voer Integriteit uit in het onlineprofiel.'}
        [void][Windows.Forms.MessageBox]::Show($info+"`r`n`r`nGebruik Bestanden → Batch terugzetten of OneDrive → Versie herstellen.",'Herstelstatus')
      } catch { Show-CentreError $_ }
    }
    $tip=[Windows.Forms.Label]::new()
    $tip.Text='Pauzeren stopt op een veilige grens. Een lopende kopie of verplaatsing wordt eerst afgerond.'
    $tip.SetBounds(14,543,840,28); $dialog.Controls.Add($tip)
    $timer.Interval=5000; $timer.Add_Tick($refresh)
    & $refresh
    $timer.Start()
    [void]$dialog.ShowDialog($Owner)
  } finally { $timer.Dispose(); $dialog.Dispose() }
}

