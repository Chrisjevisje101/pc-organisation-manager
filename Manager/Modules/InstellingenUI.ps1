function Show-MaintenanceSettings([string]$Path) {
  $cfg=Read-MaintenanceConfig $Path
  $dialog=[Windows.Forms.Form]::new(); $dialog.Text='Onderhoudsinstellingen'; $dialog.Size=[Drawing.Size]::new(560,560); $dialog.StartPosition='CenterParent'
  $pause=[Windows.Forms.CheckBox]::new(); $pause.Text='Automatisch onderhoud pauzeren'; $pause.SetBounds(20,20,400,28); $pause.Checked=[bool]$cfg.Gepauzeerd; $dialog.Controls.Add($pause)
  $scan=[Windows.Forms.CheckBox]::new(); $scan.Text='Automatische duplicaatcontrole inschakelen'; $scan.SetBounds(20,52,450,28); $scan.Checked=[bool]$cfg.AutomatischeDuplicaatScan; $dialog.Controls.Add($scan)
  $media=[Windows.Forms.CheckBox]::new(); $media.Text='Media uit Downloads en Inbox automatisch indelen'; $media.SetBounds(20,82,500,28); $media.Checked=[bool]$cfg.AutomatischMedia; $dialog.Controls.Add($media)
  $label1=[Windows.Forms.Label]::new(); $label1.Text='Rapportinterval (dagen)'; $label1.SetBounds(20,125,220,25); $dialog.Controls.Add($label1)
  $report=[Windows.Forms.NumericUpDown]::new(); $report.Minimum=1; $report.Maximum=365; $report.Value=[int]$cfg.RapportIntervalDagen; $report.SetBounds(260,122,80,25); $dialog.Controls.Add($report)
  $label2=[Windows.Forms.Label]::new(); $label2.Text='Duplicaatinterval (dagen)'; $label2.SetBounds(20,160,220,25); $dialog.Controls.Add($label2)
  $days=[Windows.Forms.NumericUpDown]::new(); $days.Minimum=1; $days.Maximum=365; $days.Value=[int]$cfg.DuplicaatIntervalDagen; $days.SetBounds(260,157,80,25); $dialog.Controls.Add($days)
  $labelOrg=[Windows.Forms.Label]::new(); $labelOrg.Text='Organisatie-interval (dagen)'; $labelOrg.SetBounds(20,195,220,25); $dialog.Controls.Add($labelOrg)
  $orgDays=[Windows.Forms.NumericUpDown]::new(); $orgDays.Minimum=1; $orgDays.Maximum=365; $orgDays.Value=[int]$cfg.OrganiseerIntervalDagen; $orgDays.SetBounds(260,192,80,25); $dialog.Controls.Add($orgDays)
  $label3=[Windows.Forms.Label]::new(); $label3.Text='Extra uitsluitingen (één absoluut pad per regel)'; $label3.SetBounds(20,235,490,25); $dialog.Controls.Add($label3)
  $paths=[Windows.Forms.TextBox]::new(); $paths.Multiline=$true; $paths.ScrollBars='Vertical'; $paths.SetBounds(20,265,500,165); $paths.Lines=[string[]]@($cfg.ExtraUitsluitingen); $dialog.Controls.Add($paths)
  $save=[Windows.Forms.Button]::new(); $save.Text='Opslaan'; $save.SetBounds(340,450,85,32); $dialog.Controls.Add($save)
  $cancel=[Windows.Forms.Button]::new(); $cancel.Text='Annuleren'; $cancel.SetBounds(435,450,85,32); $cancel.DialogResult=[Windows.Forms.DialogResult]::Cancel; $dialog.Controls.Add($cancel)
  $save.Add_Click({
    try {
      $exclude=@($paths.Lines | ForEach-Object {$_.Trim()} | Where-Object {$_})
      foreach($x in $exclude) { if (![IO.Path]::IsPathRooted($x)) { throw 'Gebruik alleen absolute paden als uitsluiting.' } }
      if ($media.Checked -and !$cfg.AutomatischMedia) {
        $answer=[Windows.Forms.MessageBox]::Show('Regel inschakelen? Alleen herkenbare mediabestanden ouder dan één uur in Downloads en de Inbox-hoofdmap gaan naar Inbox\Downloads\Media. Bestanden met conflicten of extra gegevensstromen blijven staan. Er worden back-ups en hersteljournalen gemaakt.','Regel bevestigen',[Windows.Forms.MessageBoxButtons]::YesNo)
        if ($answer -ne [Windows.Forms.DialogResult]::Yes) { return }
      }
      $new=[ordered]@{Gepauzeerd=$pause.Checked;RapportIntervalDagen=[int]$report.Value;DuplicaatIntervalDagen=[int]$days.Value;OrganiseerIntervalDagen=[int]$orgDays.Value;AutomatischeDuplicaatScan=$scan.Checked;AutomatischMedia=$media.Checked;ExtraUitsluitingen=$exclude}
      Update-CentreConfig (Split-Path $Path) 'instellingen.json' $cfg $new
      $dialog.DialogResult=[Windows.Forms.DialogResult]::OK; $dialog.Close()
    } catch { [Windows.Forms.MessageBox]::Show($_.Exception.Message,'Instellingen') }
  })
  return $dialog.ShowDialog()
}
