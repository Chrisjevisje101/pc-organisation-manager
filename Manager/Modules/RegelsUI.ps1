function Show-CentreRuleDraft($Owner,[string]$Data,$Existing,[string]$FromFile) {
  $scope=Get-CentreRuleScope
  $dialog=New-CentreDialog 'Classificatieregel' 690 417
  try {
    $controls=@{}
    $fields=[ordered]@{
      Titel='Titel'; Bron='Bronmap'; Doel='Bestaande doelmap onder C:\Data'; Prioriteit='Prioriteit (1 komt eerst)'
      Extensies='Extensies, komma-gescheiden'; Naam='Bestandsnaam (gebruik * en ?)'; Uitzonderingen='Naamuitzonderingen, komma-gescheiden'
      Vanaf='Gewijzigd vanaf (jjjj-mm-dd)'; Tot='Gewijzigd t/m (jjjj-mm-dd)'
      MinKiB='Minimumgrootte in KiB'; MaxKiB='Maximumgrootte in KiB (0 = onbeperkt)'
    }
    $defaults=@{Prioriteit='100';Bron=$scope.Sources[0];MinKiB='0';MaxKiB='0'}
    if ($FromFile) {
      $full=Assert-PlainPath $FromFile
      $item=Get-Item -LiteralPath $full -Force
      $selectedFile=@{Size=$item.Length;Ticks=$item.LastWriteTimeUtc.Ticks;Creation=$item.CreationTimeUtc.Ticks}
      $legacy=Read-MaintenanceConfig (Join-Path $Data 'instellingen.json')
      $active=Get-ManagerActiveProgramSnapshot
      if (!(Test-CentreFileMetadata $item $scope (@($legacy.ExtraUitsluitingen)+@($active.Folders)))) { throw 'Het gekozen bestand valt buiten het toegestane bereik.' }
      $defaults.Titel=$item.BaseName
      $defaults.Bron=$item.DirectoryName
      $defaults.Naam=[Management.Automation.WildcardPattern]::Escape($item.Name)
      if ($item.Extension -match '^\.[a-zA-Z0-9]{1,16}$') { $defaults.Extensies=$item.Extension }
    }
    $y=12
    foreach ($key in $fields.Keys) {
      $value=if ($Existing) { $Existing.$key -join ', ' } else { [string]$defaults[$key] }
      if ($key -eq 'Bron') {
        $control=[Windows.Forms.ComboBox]::new()
        $control.DropDownStyle='DropDownList'; $control.Items.AddRange($scope.Sources)
        $control.SelectedItem=$value
      } else {
        $control=[Windows.Forms.TextBox]::new(); $control.Text=$value
      }
      $controls[$key]=$control
      Add-CentreField $dialog $fields[$key] $control $y
      $y+=31
    }
    $controls.Doel.Width=324
    Add-CentreButton $dialog 'Kiezen…' 586 73 78 {
      $pick=[Windows.Forms.FolderBrowserDialog]::new()
      try {
        $pick.ShowNewFolderButton=$false
        $pick.SelectedPath=if ($controls.Doel.Text) {$controls.Doel.Text} else {$scope.Destination}
        if ($pick.ShowDialog($dialog) -eq 'OK') { $controls.Doel.Text=$pick.SelectedPath }
      } finally { $pick.Dispose() }
    }
    if ($FromFile) {
      Add-CentreButton $dialog 'Bestand één keer indelen' 14 369 192 {
        try {
          $destination=[IO.Path]::GetFullPath($controls.Doel.Text.Trim()).TrimEnd('\')
          $rule=@{Id=[guid]::NewGuid().ToString('N');Titel='Handmatige classificatie';Prioriteit=1;Bron=$item.DirectoryName
            Doel=$destination;Naam=[Management.Automation.WildcardPattern]::Escape($item.Name)}
          Assert-CentreRule $rule $scope
          $target=Join-Path $destination $item.Name
          if ([Windows.Forms.MessageBox]::Show("Verplaats $($item.Name) naar $target? De manager maakt eerst een back-up.",'Bestand indelen','YesNo') -ne 'Yes') { return }
          $journal=Invoke-CentreSingleMove $Data $scope $item.FullName $destination $selectedFile
          [void][Windows.Forms.MessageBox]::Show("Verplaatst. Je kunt deze keuze hier ook als regelconcept bewaren. Hersteljournaal $journal.",'Bestand ingedeeld')
        } catch { Show-CentreError $_ }
      }
    }
    Add-CentreButton $dialog 'Concept bewaren' 436 369 124 {
      try {
        $rule=[ordered]@{Id=[guid]::NewGuid().ToString('N');Goedgekeurd=$false;Aan=$false}
        if ($Existing) { $rule.Id=$Existing.Id }
        foreach ($key in $fields.Keys) {
          $value=$controls[$key].Text.Trim()
          switch ($key) {
            {$_ -in @('Extensies','Uitzonderingen')} { $rule[$key]=@($value -split ',' | ForEach-Object {$_.Trim()} | Where-Object {$_}) }
            {$_ -in @('Prioriteit','MinKiB','MaxKiB')} { $rule[$key]=[int]$value }
            default { $rule[$key]=$value }
          }
        }
        $rule.Doel=[IO.Path]::GetFullPath($rule.Doel).TrimEnd('\')
        Save-CentreRuleDraft $Data $rule $scope
        $dialog.DialogResult='OK'; $dialog.Close()
      } catch { Show-CentreError $_ }
    }
    Add-CentreButton $dialog 'Annuleren' 570 369 94 { $dialog.Close() }
    [void]$dialog.ShowDialog($Owner)
  } finally { $dialog.Dispose() }
}
function Show-CentreRuleList($Owner,[string]$Root) {
  $data=Join-Path $Root 'Gegevens'
  $dialog=New-CentreDialog 'Classificatieregels' 890 525
  try {
    $list=[Windows.Forms.ListBox]::new()
    $list.SetBounds(14,14,860,172); $dialog.Controls.Add($list)
    $preview=[Windows.Forms.TextBox]::new()
    $preview.Multiline=$true; $preview.ReadOnly=$true; $preview.ScrollBars='Both'; $preview.WordWrap=$false
    $preview.SetBounds(14,240,860,270); $dialog.Controls.Add($preview)
    $context=@{Rows=@()}
    $refresh={
      $context.Rows=@(Get-CentreRules $data | Sort-Object Prioriteit,Titel)
      $list.Items.Clear()
      foreach ($r in $context.Rows) {
        $badge=if (!$r.Goedgekeurd) {'Concept'} elseif ($r.Aan) {'Aan'} else {'Uit'}
        [void]$list.Items.Add(('{0} | {1} | {2} | {3} → {4}' -f $r.Prioriteit,$badge,$r.Titel,$r.Bron,$r.Doel))
      }
      if ($list.Items.Count) { $list.SelectedIndex=0 }
    }
    $rulePreview={
      param($rule)
      $legacy=Read-MaintenanceConfig (Join-Path $data 'instellingen.json')
      $active=Get-ManagerActiveProgramSnapshot
      $rules=@($context.Rows | Where-Object {$_.Id -ne $rule.Id -and $_.Aan -and $_.Goedgekeurd})+@($rule)
      $plan=@(Get-CentreRulePlan $rules (Get-CentreRuleScope) (@($legacy.ExtraUitsluitingen)+@($active.Folders)))
      $collision=@($plan | Group-Object Destination | Where-Object Count -gt 1 | Select-Object -ExpandProperty Name)
      $matches=@($plan | Where-Object Rule -eq $rule.Id)
      $lines=@("$($matches.Count) kandidaat-bestanden na prioriteitscontrole. Dit is een proefweergave op metadata.")
      $lines+=@($matches | Select-Object -First 100 | ForEach-Object {
        $result=if ($_.Conflict -or $_.Destination -in $collision) {'Conflict'} else {'Kandidaat'}
        "$result | $($_.Source) → $($_.Destination)"
      })
      if ($matches.Count -gt 100) { $lines+='Weergave beperkt tot de eerste 100 kandidaten.' }
      $preview.Lines=[string[]]$lines
    }
    Add-CentreButton $dialog 'Nieuw' 14 196 80 {
      try { Show-CentreRuleDraft $dialog $data; & $refresh } catch { Show-CentreError $_ }
    }
    Add-CentreButton $dialog 'Vanuit bestand' 100 196 112 {
      $picker=[Windows.Forms.OpenFileDialog]::new()
      try {
        $picker.InitialDirectory=(Get-CentreRuleScope).Sources[0]; $picker.CheckFileExists=$true; $picker.DereferenceLinks=$false
        if ($picker.ShowDialog($dialog) -eq 'OK') { Show-CentreRuleDraft $dialog $data -FromFile $picker.FileName; & $refresh }
      } catch { Show-CentreError $_ } finally { $picker.Dispose() }
    }
    Add-CentreButton $dialog 'Bewerken' 218 196 92 {
      if ($list.SelectedIndex -lt 0) { return }
      try { Show-CentreRuleDraft $dialog $data $context.Rows[$list.SelectedIndex]; & $refresh } catch { Show-CentreError $_ }
    }
    Add-CentreButton $dialog 'Proefweergave' 316 196 112 {
      if ($list.SelectedIndex -lt 0) { return }
      try { & $rulePreview $context.Rows[$list.SelectedIndex] } catch { Show-CentreError $_ }
    }
    Add-CentreButton $dialog 'Goedkeuren / aan / uit' 434 196 160 {
      if ($list.SelectedIndex -lt 0) { return }
      try {
        $selected=$context.Rows[$list.SelectedIndex]
        if (!$selected.Aan) {
          & $rulePreview $selected
          $dialog.Refresh()
          $message="Regel '$($selected.Titel)' inschakelen voor $($selected.Bron)? Doelmap: $($selected.Doel). Controleer de proefweergave. Verplaatsingen worden vooraf geback-upt en vastgelegd."
          if ([Windows.Forms.MessageBox]::Show($message,'Regel goedkeuren','YesNo') -ne 'Yes') { return }
        }
        $enable=!$selected.Aan
        Set-CentreRuleEnabled $data $selected.Id (Get-CentreRuleRevision $selected) $enable (Get-CentreRuleScope)
        if ($enable) { Add-CentreRequest $data 'Regels'; Start-CentreWorker $Root }
        & $refresh
      } catch { Show-CentreError $_ }
    }
    & $refresh
    [void]$dialog.ShowDialog($Owner)
  } finally { $dialog.Dispose() }
}

