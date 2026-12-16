$script:dashboardColors = @{
  Canvas = '#111420'; Rail = '#171B29'; Surface = '#1B2030'; Edge = '#30364B'
  Text = '#F1F3FF'; Muted = '#B1BBD2'; Accent = '#C5BBFF'; Ink = '#201744'
  Hover = '#262D42'; Selected = '#333451'; Good = '#80DEC6'; Attention = '#FFD18D'
  HeroStart = '#202748'; HeroEnd = '#2B2150'; HeroLine = '#544B80'
}
foreach ($key in @($script:dashboardColors.Keys)) {
  $script:dashboardColors[$key] = [Drawing.ColorTranslator]::FromHtml($script:dashboardColors[$key])
}
$script:dashboardFonts = @{
  Body = [Drawing.Font]::new('Segoe UI',10)
  Strong = [Drawing.Font]::new('Segoe UI Semibold',10)
  Small = [Drawing.Font]::new('Segoe UI',9)
  Heading = [Drawing.Font]::new('Segoe UI Semibold',29)
  Metric = [Drawing.Font]::new('Segoe UI Semibold',21)
  Section = [Drawing.Font]::new('Segoe UI Semibold',13)
  Icon = [Drawing.Font]::new('Segoe MDL2 Assets',13)
}

function New-DashboardGrid([int]$Columns, [int]$Rows) {
  $grid = [Windows.Forms.TableLayoutPanel]::new()
  $grid.Dock = 'Fill'
  $grid.ColumnCount = $Columns
  $grid.RowCount = $Rows
  $grid.GrowStyle = 'FixedSize'
  $grid.Margin = [Windows.Forms.Padding]::Empty
  return $grid
}

function Add-DashboardColumn($Grid, [Windows.Forms.SizeType]$Type, [float]$Width) {
  [void]$Grid.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new($Type,$Width))
}

function Add-DashboardRow($Grid, [Windows.Forms.SizeType]$Type, [float]$Height) {
  [void]$Grid.RowStyles.Add([Windows.Forms.RowStyle]::new($Type,$Height))
}

function New-DashboardLabel([string]$Text, [string]$Font='Body', [string]$Color='Text') {
  $label = [Windows.Forms.Label]::new()
  $label.Text = $Text
  $label.Font = $script:dashboardFonts[$Font]
  $label.ForeColor = $script:dashboardColors[$Color]
  $label.Margin = [Windows.Forms.Padding]::Empty
  $label.Dock = 'Fill'
  return $label
}

function New-DashboardButton([string]$Text, [switch]$Primary) {
  $button = [Windows.Forms.Button]::new()
  $button.Text = $Text
  $button.Font = $script:dashboardFonts.Strong
  $button.FlatStyle = 'Flat'
  $button.FlatAppearance.BorderColor = $script:dashboardColors.Edge
  $button.FlatAppearance.MouseOverBackColor = $script:dashboardColors.Hover
  $button.FlatAppearance.MouseDownBackColor = $script:dashboardColors.Selected
  $button.BackColor = $script:dashboardColors.Surface
  $button.ForeColor = $script:dashboardColors.Text
  $button.Dock = 'Fill'
  $button.Margin = [Windows.Forms.Padding]::Empty
  $button.Cursor = [Windows.Forms.Cursors]::Hand
  if ($Primary) {
    $button.BackColor = $script:dashboardColors.Accent
    $button.ForeColor = $script:dashboardColors.Ink
    $button.FlatAppearance.BorderSize = 0
    $button.FlatAppearance.MouseOverBackColor = [Drawing.Color]::FromArgb(219,212,255)
    $button.FlatAppearance.MouseDownBackColor = [Drawing.Color]::FromArgb(171,158,240)
  }
  return $button
}

function Add-DashboardGlyph($Control, [int]$Code, [string]$Color='Accent') {
  $glyph = [Drawing.Bitmap]::new(28,23)
  $graphics = [Drawing.Graphics]::FromImage($glyph)
  $brush = [Drawing.SolidBrush]::new($script:dashboardColors[$Color])
  try {
    $graphics.TextRenderingHint = 'AntiAliasGridFit'
    $graphics.DrawString([string][char]$Code,$script:dashboardFonts.Icon,$brush,0,1)
  } finally { $brush.Dispose(); $graphics.Dispose() }
  $Control.Image = $glyph
  $Control.Add_Disposed({ $glyph.Dispose() }.GetNewClosure())
}

function New-DashboardSurface {
  $panel = [Windows.Forms.Panel]::new()
  $panel.Dock = 'Fill'
  $panel.Padding = [Windows.Forms.Padding]::new(18,16,18,14)
  $panel.Margin = [Windows.Forms.Padding]::Empty
  $panel.BackColor = $script:dashboardColors.Surface
  $panel.Add_Paint({
    param($sender,$event)
    $edge = [Drawing.Pen]::new($script:dashboardColors.Edge)
    try { $event.Graphics.DrawRectangle($edge,0,0,$sender.ClientSize.Width-1,$sender.ClientSize.Height-1) }
    finally { $edge.Dispose() }
  })
  return $panel
}

function Get-DashboardSnapshot {
  $data = Join-Path $root 'Gegevens'
  $drives = @([IO.DriveInfo]::GetDrives() | Where-Object { $_.DriveType -eq 'Fixed' } | ForEach-Object {
    try {
      if ($_.IsReady -and $_.TotalSize -gt 0) {
        [pscustomobject]@{ Name=$_.Name; Free=$_.AvailableFreeSpace; Total=$_.TotalSize }
      }
    } catch { }
  } | Sort-Object Name)
  $backup = $null; $maintenance = $null; $config = $null; $incident = $null
  try { $backup = Get-Content -Raw -LiteralPath (Assert-PlainPath (Join-Path $data 'onedrive-status.json')) | ConvertFrom-Json } catch { }
  try {
    $centre=Get-CentreTaskState $data
    $maintenance=[pscustomobject]@{Rapport=$centre.Rapport.Geslaagd;Duplicaten=$centre.Duplicaten.Geslaagd;Organiseren=$centre.Organiseren.Geslaagd}
  } catch { }
  try { $config = Read-MaintenanceConfig (Assert-PlainPath (Join-Path $data 'instellingen.json')) } catch { }
  try { $incident = Get-RecentManagerIncidents 5 | Select-Object -Last 1 } catch { }
  $lastDuplicate=$null
  try { $lastDuplicate=Get-DashboardScanHistory $data | Where-Object Type -eq 'Duplicaten' | Select-Object -First 1 } catch { }
  [pscustomobject]@{ Drives=$drives; Backup=$backup; Maintenance=$maintenance; Config=$config; Incident=$incident; LastDuplicate=$lastDuplicate }
}

function New-DashboardMetric([string]$Title, [int]$Glyph) {
  $surface = New-DashboardSurface
  $grid = New-DashboardGrid 1 5
  Add-DashboardColumn $grid Percent 100
  Add-DashboardRow $grid Absolute 28
  Add-DashboardRow $grid Absolute 46
  Add-DashboardRow $grid Absolute 23
  Add-DashboardRow $grid Absolute 20
  Add-DashboardRow $grid Percent 100
  $heading = New-DashboardLabel $Title Strong Muted
  $heading.TextAlign = 'MiddleLeft'
  $icon = New-DashboardLabel ''
  $icon.Dock = 'Left'
  $icon.Width = 29
  $icon.ImageAlign = 'MiddleLeft'
  Add-DashboardGlyph $icon $Glyph
  $caption = [Windows.Forms.Panel]::new()
  $caption.Dock = 'Fill'
  $caption.Margin = [Windows.Forms.Padding]::Empty
  $caption.Controls.Add($heading)
  $caption.Controls.Add($icon)
  $value = New-DashboardLabel '' Metric
  $value.TextAlign = 'MiddleLeft'
  $detail = New-DashboardLabel '' Small
  $note = New-DashboardLabel '' Small Muted
  $when = New-DashboardLabel '' Small Muted
  $grid.Controls.Add($caption,0,0)
  $grid.Controls.Add($value,0,1)
  $grid.Controls.Add($detail,0,2)
  $grid.Controls.Add($note,0,3)
  $grid.Controls.Add($when,0,4)
  $surface.Controls.Add($grid)
  [pscustomobject]@{ Panel=$surface; Value=$value; Detail=$detail; Note=$note; When=$when }
}

function Format-DashboardDate($Value) {
  $date = [datetime]::MinValue
  if ([datetime]::TryParse([string]$Value,[ref]$date)) { return $date.ToString('dd-MM-yyyy  HH:mm') }
  return 'Geen registratie'
}

function Update-DashboardOverview($Snapshot = (Get-DashboardSnapshot)) {
  $storage = $script:dashboard.Storage
  $backup = $script:dashboard.Backup
  $maintenance = $script:dashboard.Maintenance
  $drives = @($Snapshot.Drives)
  $disk = $drives | Where-Object Name -eq ($env:SystemDrive + '\') | Select-Object -First 1
  if (!$disk -and $drives.Count) { $disk = $drives[0] }
  $storage.Value.Text = 'Onbekend'
  $storage.Detail.Text = 'Geen volumes beschikbaar'
  $storage.Detail.ForeColor = $script:dashboardColors.Text
  $storage.Note.Text = ''
  if ($disk) {
    $free = 100 * $disk.Free / $disk.Total
    $storage.Value.Text = '{0:N0} GB' -f ($disk.Free / 1GB)
    $storage.Detail.Text = '{0:N0}% vrij op {1}' -f $free,$disk.Name.TrimEnd('\')
    if ($free -lt 10) { $storage.Detail.ForeColor = $script:dashboardColors.Attention }
    $storage.Note.Text = 'Van {0:N0} GB totaal' -f ($disk.Total / 1GB)
  }

  $backup.Value.Text = 'Onbekend'
  $backup.Value.ForeColor = $script:dashboardColors.Text
  $backup.Detail.Text = 'Geen lokale versiegegevens'
  $backup.Note.Text = ''
  $backup.When.Text = ''
  if ($Snapshot.Backup -and $null -ne $Snapshot.Backup.Bestanden) {
    $state = $Snapshot.Backup
    $backup.Value.Text = '{0:N0}' -f [int]$state.Bestanden
    $backup.Detail.Text = 'Documenten lokaal gecontroleerd'
    if ($state.Overgeslagen) { $backup.Detail.Text = 'Documenten · {0} overgeslagen' -f $state.Overgeslagen }
    $backup.Note.Text = 'Sync nog te controleren'
    if ($state.SyncGecontroleerd) {
      $date = Format-DashboardDate $state.SyncGecontroleerd
      $backup.When.Text = if ($date -eq 'Geen registratie') { 'Datum synccontrole onbekend' } else { 'Synccontrole ' + $date }
      if ($state.SyncTotaal -gt 0 -and $state.SyncAantal -eq $state.SyncTotaal -and !$state.SyncFouten -and !$state.SyncOntbrekend -and !$state.SyncOnbevestigd) {
        $backup.Note.Text = 'OneDrive meldt volledige sync'
        $backup.Value.ForeColor = $script:dashboardColors.Good
      } else {
        $backup.Note.Text = 'OneDrive-sync vraagt aandacht'
        $backup.Value.ForeColor = $script:dashboardColors.Attention
      }
    }
  }

  $maintenance.Value.Text = 'Onbekend'
  $maintenance.Value.ForeColor = $script:dashboardColors.Text
  $maintenance.Detail.Text = 'Instellingen onbeschikbaar'
  $maintenance.Note.Text = ''
  $config = $Snapshot.Config
  if ($config) {
    $maintenance.Value.Text = 'Ingesteld'
    $maintenance.Value.ForeColor = $script:dashboardColors.Good
    if ($config.Gepauzeerd) {
      $maintenance.Value.Text = 'Gepauzeerd'
      $maintenance.Value.ForeColor = $script:dashboardColors.Attention
    }
    $maintenance.Detail.Text = 'Rapport elke {0} dagen' -f $config.RapportIntervalDagen
    $maintenance.Note.Text = if ($config.AutomatischeDuplicaatScan) {
      'Duplicaatcontrole elke {0} dagen' -f $config.DuplicaatIntervalDagen
    } else { 'Automatische duplicaatcontrole uit' }
  }
  $script:dashboard.LastReport.Text = Format-DashboardDate $Snapshot.Maintenance.Rapport
  $lastScanTime=if ($Snapshot.LastDuplicate) { $Snapshot.LastDuplicate.Time } else { $Snapshot.Maintenance.Duplicaten }
  $script:dashboard.LastScan.Text = Format-DashboardDate $lastScanTime
  $script:dashboard.LastIncidentLabel.Text = 'Laatste incident'
  $script:dashboard.LastIncident.Text = 'Geen registratie'
  $script:dashboard.LastIncident.ForeColor = $script:dashboardColors.Muted
  if ($Snapshot.Incident) {
    $script:dashboard.LastIncidentLabel.Text = 'Incident: ' + $Snapshot.Incident.Taak
    $script:dashboard.LastIncident.Text = Format-DashboardDate $Snapshot.Incident.Tijd
    $script:dashboard.LastIncident.ForeColor = $script:dashboardColors.Attention
  }

  $volumePanel = $script:dashboard.Volumes
  $volumePanel.SuspendLayout()
  try {
    foreach ($old in @($volumePanel.Controls)) { $old.Dispose() }
    $script:dashboard.Overview.RowStyles[4].Height = [Math]::Max(181,54+54*$drives.Count)
    if (!$drives.Count) { $volumePanel.Controls.Add((New-DashboardLabel 'Geen lokale vaste volumes beschikbaar.' Small Muted)) }
    foreach ($entry in $drives) {
      $row = [Windows.Forms.Panel]::new()
      $row.Dock = 'Top'
      $row.Height = 54
      $row.Tag = [Math]::Min(100,[Math]::Max(0,100*$entry.Free/$entry.Total))
      $name = New-DashboardLabel ('Schijf {0}' -f $entry.Name.TrimEnd('\')) Strong
      $name.Dock = 'Left'
      $name.Width = 98
      $name.Height = 26
      $detail = New-DashboardLabel ('{0:N0} / {1:N0} GB vrij' -f ($entry.Free/1GB),($entry.Total/1GB)) Small Muted
      $detail.TextAlign = 'TopRight'
      $detail.Dock = 'Fill'
      $labels = [Windows.Forms.Panel]::new()
      $labels.Dock = 'Top'
      $labels.Height = 24
      $labels.Controls.Add($detail)
      $labels.Controls.Add($name)
      $row.Controls.Add($labels)
      $row.Add_Paint({
        param($sender,$event)
        $width = $sender.ClientSize.Width
        $color = if ($sender.Tag -lt 10) { $script:dashboardColors.Attention } else { $script:dashboardColors.Good }
        $track = [Drawing.SolidBrush]::new($script:dashboardColors.Edge)
        $fill = [Drawing.SolidBrush]::new($color)
        try {
          $event.Graphics.FillRectangle($track,0,30,$width,6)
          $event.Graphics.FillRectangle($fill,0,30,[int]($width*$sender.Tag/100),6)
        } finally { $track.Dispose(); $fill.Dispose() }
      })
      $row.Add_Resize({ param($sender,$event) $sender.Invalidate() })
      $volumePanel.Controls.Add($row)
      $row.BringToFront()
    }
  } finally { $volumePanel.ResumeLayout($true) }
}

function New-DashboardOverview($Page) {
  $dashboard = New-DashboardGrid 2 5
  $dashboard.Dock = 'Top'
  $dashboard.Height = 533
  $dashboard.AutoSize = $true
  $dashboard.AutoSizeMode = 'GrowAndShrink'
  Add-DashboardColumn $dashboard Percent 55
  Add-DashboardColumn $dashboard Percent 45
  Add-DashboardRow $dashboard Absolute 160
  Add-DashboardRow $dashboard Absolute 18
  Add-DashboardRow $dashboard Absolute 165
  Add-DashboardRow $dashboard Absolute 18
  Add-DashboardRow $dashboard Absolute 181
  $Page.Container.AutoScroll = $true
  $Page.Container.Controls.Add($dashboard)

  $hero = [Windows.Forms.Panel]::new()
  $hero.Dock = 'Fill'
  $hero.Margin = [Windows.Forms.Padding]::Empty
  $hero.Add_Resize({ param($sender,$event) $sender.Invalidate() })
  $hero.Add_Paint({
    param($sender,$event)
    $rect = $sender.ClientRectangle
    if ($rect.Width -lt 1 -or $rect.Height -lt 1) { return }
    $gradient = [Drawing.Drawing2D.LinearGradientBrush]::new($rect,$script:dashboardColors.HeroStart,$script:dashboardColors.HeroEnd,0)
    $line = [Drawing.Pen]::new($script:dashboardColors.HeroLine,1)
    $accent = [Drawing.Pen]::new($script:dashboardColors.Accent,2)
    try {
      $g = $event.Graphics
      $g.SmoothingMode = 'AntiAlias'
      $g.FillRectangle($gradient,$rect)
      $centerX = [int]($rect.Width - 137); $centerY = 81
      foreach ($radius in 37,59,84,108,132) {
        $diameter = 2*$radius
        $g.DrawEllipse($line,$centerX-$radius,$centerY-$radius,$diameter,$diameter)
      }
      $g.DrawLine($line,$centerX-145,$centerY,$centerX+145,$centerY)
      $g.DrawLine($line,$centerX,$centerY-81,$centerX,$centerY+81)
      $g.DrawArc($accent,$centerX-59,$centerY-59,118,118,204,62)
      $g.DrawArc($accent,$centerX-37,$centerY-37,74,74,15,62)
      $g.DrawEllipse($accent,$centerX-8,$centerY-8,16,16)
    } finally { $gradient.Dispose(); $line.Dispose(); $accent.Dispose() }
  })
  $dashboard.Controls.Add($hero,0,0)
  $dashboard.SetColumnSpan($hero,2)
  $title = New-DashboardLabel 'Systeemoverzicht' Heading
  $title.Dock = 'None'
  $title.AutoSize = $true
  $title.Location = [Drawing.Point]::new(21,13)
  $title.BackColor = [Drawing.Color]::Transparent
  $hero.Controls.Add($title)
  $caption = New-DashboardLabel 'Volg je schijfruimte, OneDrive-back-up en automatisch onderhoud.' Body Muted
  $caption.Dock = 'None'
  $caption.AutoSize = $true
  $caption.Location = [Drawing.Point]::new(25,65)
  $caption.BackColor = [Drawing.Color]::Transparent
  $hero.Controls.Add($caption)
  $refresh = New-DashboardButton 'Overzicht vernieuwen' -Primary
  $refresh.Dock = 'None'
  $refresh.SetBounds(25,103,170,36)
  $refresh.Add_Click({
    Update-DashboardOverview
    if (!$script:dashboard.Stop.Enabled) { Set-DashboardStatus 'Overzicht bijgewerkt' }
  })
  $hero.Controls.Add($refresh)
  $report = New-DashboardButton 'Volledig overzicht'
  $report.Dock = 'None'
  $report.SetBounds(206,103,150,36)
  $report.Add_Click({ Show-DashboardPage 'Rapporten'; $script:dashboard.Actions['Volledig overzicht'].PerformClick() })
  $hero.Controls.Add($report)

  $metrics = New-DashboardGrid 5 1
  Add-DashboardColumn $metrics Percent 34
  Add-DashboardColumn $metrics Absolute 14
  Add-DashboardColumn $metrics Percent 33
  Add-DashboardColumn $metrics Absolute 14
  Add-DashboardColumn $metrics Percent 33
  Add-DashboardRow $metrics Percent 100
  $storage = New-DashboardMetric 'Vrije schijfruimte' 0xE964
  $backup = New-DashboardMetric 'OneDrive-back-up' 0xE753
  $maintenance = New-DashboardMetric 'Automatisch onderhoud' 0xE823
  $metrics.Controls.Add($storage.Panel,0,0)
  $metrics.Controls.Add($backup.Panel,2,0)
  $metrics.Controls.Add($maintenance.Panel,4,0)
  $dashboard.Controls.Add($metrics,0,2)
  $dashboard.SetColumnSpan($metrics,2)

  $disks = New-DashboardSurface
  $disks.Margin = [Windows.Forms.Padding]::new(0,0,7,0)
  $volumeHeading = New-DashboardLabel 'Lokale volumes' Section
  $volumeHeading.Dock = 'Top'
  $volumeHeading.Height = 34
  $volumes = [Windows.Forms.Panel]::new()
  $volumes.Dock = 'Fill'
  $disks.Controls.Add($volumes)
  $disks.Controls.Add($volumeHeading)
  $dashboard.Controls.Add($disks,0,4)

  $recent = New-DashboardSurface
  $recent.Margin = [Windows.Forms.Padding]::new(7,0,0,0)
  $recentGrid = New-DashboardGrid 2 4
  Add-DashboardColumn $recentGrid Percent 62
  Add-DashboardColumn $recentGrid Percent 38
  Add-DashboardRow $recentGrid Absolute 36
  Add-DashboardRow $recentGrid Absolute 30
  Add-DashboardRow $recentGrid Absolute 30
  Add-DashboardRow $recentGrid Absolute 30
  $recentTitle = New-DashboardLabel 'Laatste onderhoud' Section
  $recentGrid.Controls.Add($recentTitle,0,0)
  $recentGrid.SetColumnSpan($recentTitle,2)
  $lastReport = New-DashboardLabel '' Small Muted
  $lastScan = New-DashboardLabel '' Small Muted
  $lastIncident = New-DashboardLabel '' Small Muted
  $lastReport.TextAlign = 'MiddleRight'
  $lastScan.TextAlign = 'MiddleRight'
  $lastIncident.TextAlign = 'MiddleRight'
  $reportLabel = New-DashboardLabel 'Maandrapport' Body
  $scanLabel = New-DashboardLabel 'Duplicaatcontrole' Body
  $incidentLabel = New-DashboardLabel 'Laatste incident' Body
  $reportLabel.TextAlign = 'MiddleLeft'
  $scanLabel.TextAlign = 'MiddleLeft'
  $incidentLabel.TextAlign = 'MiddleLeft'
  $recentGrid.Controls.Add($reportLabel,0,1)
  $recentGrid.Controls.Add($lastReport,1,1)
  $recentGrid.Controls.Add($scanLabel,0,2)
  $recentGrid.Controls.Add($lastScan,1,2)
  $recentGrid.Controls.Add($incidentLabel,0,3)
  $recentGrid.Controls.Add($lastIncident,1,3)
  $recent.Controls.Add($recentGrid)
  $dashboard.Controls.Add($recent,1,4)
  $script:dashboard.Overview = $dashboard
  $script:dashboard.Storage = $storage
  $script:dashboard.Backup = $backup
  $script:dashboard.Maintenance = $maintenance
  $script:dashboard.Volumes = $volumes
  $script:dashboard.LastReport = $lastReport
  $script:dashboard.LastScan = $lastScan
  $script:dashboard.LastIncident = $lastIncident
  $script:dashboard.LastIncidentLabel = $incidentLabel
  $script:dashboard.Refresh = $refresh
}

function New-DashboardPage([string]$Title, [string]$Description, [bool]$Overview) {
  $container = [Windows.Forms.Panel]::new()
  $container.Dock = 'Fill'
  $container.Margin = [Windows.Forms.Padding]::Empty
  $page = @{ Container=$container; Count=0; Title=$Title }
  if ($Overview) { return $page }

  $pageGrid = New-DashboardGrid 1 4
  Add-DashboardColumn $pageGrid Percent 100
  Add-DashboardRow $pageGrid Absolute 50
  Add-DashboardRow $pageGrid Absolute 44
  Add-DashboardRow $pageGrid Absolute 100
  Add-DashboardRow $pageGrid Percent 100
  $pageGrid.Controls.Add((New-DashboardLabel $Title Heading),0,0)
  $pageGrid.Controls.Add((New-DashboardLabel $Description Body Muted),0,1)
  $tools = New-DashboardGrid 2 2
  Add-DashboardColumn $tools Percent 50
  Add-DashboardColumn $tools Percent 50
  Add-DashboardRow $tools Absolute 45
  Add-DashboardRow $tools Absolute 45
  $pageGrid.Controls.Add($tools,0,2)

  $results = New-DashboardSurface
  $heading = New-DashboardLabel 'Resultaten' Section
  $heading.Dock = 'Top'
  $heading.Height = 40
  $view = [Windows.Forms.RichTextBox]::new()
  $view.Name = 'Resultaten'
  $view.AccessibleName = $Title + ' resultaten'
  $view.ReadOnly = $true
  $view.DetectUrls = $false
  $view.ScrollBars = 'Vertical'
  $view.BorderStyle = 'None'
  $view.Dock = 'Fill'
  $view.Font = $script:dashboardFonts.Body
  $view.BackColor = $script:dashboardColors.Surface
  $view.ForeColor = $script:dashboardColors.Muted
  $view.Text = 'Kies hierboven een actie.'
  $view.Add_TextChanged({
    param($sender,$event)
    foreach ($match in [regex]::Matches($sender.Text,'(?m)^[\p{Lu}][\p{Lu} &/\-]{2,}$')) {
      $sender.Select($match.Index,$match.Length)
      $sender.SelectionFont = $script:dashboardFonts.Strong
      $sender.SelectionColor = $script:dashboardColors.Accent
    }
    $sender.Select(0,0)
    $sender.ScrollToCaret()
  })
  $results.Controls.Add($view)
  $results.Controls.Add($heading)
  $pageGrid.Controls.Add($results,0,3)
  $container.Controls.Add($pageGrid)
  $page.Tools = $tools
  $page.Result = $view
  $page.Heading = $heading
  return $page
}

function Show-DashboardPage([string]$Key) {
  foreach ($id in $script:dashboard.Pages.Keys) {
    $page = $script:dashboard.Pages[$id]
    $selected = $id -eq $Key
    $page.Container.Visible = $selected
    $page.Nav.BackColor = if ($selected) { $script:dashboardColors.Selected } else { $script:dashboardColors.Rail }
    $page.Nav.AccessibleDescription = if ($selected) { 'Geselecteerd' } else { '' }
    $page.Nav.ForeColor = if ($selected) { $script:dashboardColors.Accent } else { $script:dashboardColors.Text }
    $page.Nav.FlatAppearance.BorderSize = [int]$selected
    $page.Nav.FlatAppearance.BorderColor = $script:dashboardColors.HeroLine
  }
  $script:dashboard.Page = $Key
}

function Initialize-Dashboard($Form) {
  $script:dashboard = @{ Pages=[ordered]@{}; Actions=[ordered]@{} }
  $Form.Text = 'PC Organisation Manager'
  $Form.Font = $script:dashboardFonts.Body
  $Form.AutoScaleMode = 'Dpi'
  $Form.AutoScaleDimensions = [Drawing.SizeF]::new(96,96)
  $Form.ClientSize = [Drawing.Size]::new(1180,680)
  $Form.MinimumSize = [Drawing.Size]::new(1020,610)
  $Form.StartPosition = 'CenterScreen'
  $Form.BackColor = $script:dashboardColors.Canvas

  $layout = New-DashboardGrid 2 1
  Add-DashboardColumn $layout Absolute 211
  Add-DashboardColumn $layout Percent 100
  Add-DashboardRow $layout Percent 100
  $Form.Controls.Add($layout)

  $rail = [Windows.Forms.Panel]::new()
  $rail.Dock = 'Fill'
  $rail.Margin = [Windows.Forms.Padding]::Empty
  $rail.BackColor = $script:dashboardColors.Rail
  $rail.Padding = [Windows.Forms.Padding]::new(14,0,14,12)
  $rail.Add_Paint({
    param($sender,$event)
    $pen = [Drawing.Pen]::new($script:dashboardColors.Edge)
    try { $event.Graphics.DrawLine($pen,$sender.ClientSize.Width-1,0,$sender.ClientSize.Width-1,$sender.ClientSize.Height) }
    finally { $pen.Dispose() }
  })
  $brand = New-DashboardGrid 2 2
  $brand.Dock = 'Top'
  $brand.Height = 86
  $brand.Padding = [Windows.Forms.Padding]::new(2,18,0,16)
  Add-DashboardColumn $brand Absolute 38
  Add-DashboardColumn $brand Percent 100
  Add-DashboardRow $brand Absolute 28
  Add-DashboardRow $brand Percent 100
  $logo = New-DashboardLabel '' Icon Accent
  $logo.ImageAlign = 'MiddleCenter'
  $logo.BackColor = $script:dashboardColors.Selected
  $logo.Margin = [Windows.Forms.Padding]::new(0,6,5,7)
  Add-DashboardGlyph $logo 0xE7F4
  $brand.Controls.Add($logo,0,0)
  $brand.SetRowSpan($logo,2)
  $name = New-DashboardLabel 'PC Organisation' Section
  $name.TextAlign = 'BottomLeft'
  $brand.Controls.Add($name,1,0)
  $brand.Controls.Add((New-DashboardLabel 'Manager' Small Muted),1,1)
  $layout.Controls.Add($rail,0,0)

  $workspace = New-DashboardGrid 1 2
  $workspace.Padding = [Windows.Forms.Padding]::new(27,25,27,0)
  Add-DashboardColumn $workspace Percent 100
  Add-DashboardRow $workspace Percent 100
  Add-DashboardRow $workspace Absolute 58
  $layout.Controls.Add($workspace,1,0)
  $pages = [Windows.Forms.Panel]::new()
  $pages.Dock = 'Fill'
  $pages.Margin = [Windows.Forms.Padding]::Empty
  $workspace.Controls.Add($pages,0,0)

  $nav = New-DashboardGrid 1 6
  $nav.Dock = 'Top'
  $nav.Height = 288
  Add-DashboardColumn $nav Percent 100
  foreach ($unused in 1..6) { Add-DashboardRow $nav Absolute 48 }
  $rail.Controls.Add($nav)
  $rail.Controls.Add($brand)
  $sections = @(
    @{ Key='Overzicht'; Label='&Overzicht'; Title='Systeemoverzicht'; Glyph=0xE80F }
    @{ Key='Analyse'; Label='Bestands&analyse'; Title='Bestandsanalyse'; Glyph=0xE721; Subtitle='Zoek dubbele, grote en oude bestanden.' }
    @{ Key='Bestanden'; Label='Bestanden &indelen'; Title='Bestanden indelen'; Glyph=0xE8B7; Subtitle='Beoordeel Downloads en Inbox, voer de mediaregel uit of herstel een batch.' }
    @{ Key='OneDrive'; Label='One&Drive'; Title='OneDrive'; Glyph=0xE753; Subtitle='Bekijk back-upvoorstellen, controleer de synchronisatie of zet een versie terug.' }
    @{ Key='Rapporten'; Label='&Rapporten'; Title='Rapporten'; Glyph=0xE9F9; Subtitle='Bekijk het volledige overzicht, maandrapporten en managerhistorie.' }
    @{ Key='Systeem'; Label='&Systeem'; Title='Systeem'; Glyph=0xE713; Subtitle='Lees de systeemdiagnostiek of pas de instellingen voor onderhoud aan.' }
  )
  for ($index=0; $index -lt $sections.Count; $index++) {
    $section = $sections[$index]
    $page = New-DashboardPage $section.Title $section.Subtitle ($index -eq 0)
    $page.Container.Visible = $false
    $pages.Controls.Add($page.Container)
    $button = New-DashboardButton $section.Label
    $button.Tag = $section.Key
    $button.TextAlign = 'MiddleLeft'
    $button.ImageAlign = 'MiddleLeft'
    $button.TextImageRelation = 'ImageBeforeText'
    $button.Padding = [Windows.Forms.Padding]::new(10,0,0,0)
    $button.Margin = [Windows.Forms.Padding]::new(0,3,0,3)
    $button.FlatAppearance.BorderSize = 0
    $button.FlatAppearance.MouseDownBackColor = $script:dashboardColors.Selected
    $button.Add_Click({ param($sender,$event) Show-DashboardPage $sender.Tag })
    Add-DashboardGlyph $button $section.Glyph
    $nav.Controls.Add($button,0,$index)
    $page.Nav = $button
    $script:dashboard.Pages.Add($section.Key,$page)
  }

  $footer = New-DashboardGrid 3 1
  $footer.Padding = [Windows.Forms.Padding]::new(0,9,0,10)
  Add-DashboardColumn $footer Absolute 20
  Add-DashboardColumn $footer Percent 100
  Add-DashboardColumn $footer Absolute 124
  Add-DashboardRow $footer Percent 100
  $footer.Add_Paint({
    param($sender,$event)
    $pen = [Drawing.Pen]::new($script:dashboardColors.Edge)
    try { $event.Graphics.DrawLine($pen,0,6,$sender.ClientSize.Width,6) }
    finally { $pen.Dispose() }
  })
  $dot = New-DashboardLabel ([string][char]0x25CF) Small Good
  $dot.TextAlign = 'MiddleLeft'
  $status = New-DashboardLabel 'Geen actieve achtergrondtaak' Small Muted
  $status.TextAlign = 'MiddleLeft'
  $status.AccessibleName = 'Achtergrondtaak'
  $stop = New-DashboardButton 'Taak stoppen'
  $stop.Enabled = $false
  $stop.Visible = $false
  $stop.Margin = [Windows.Forms.Padding]::new(0,4,0,0)
  $footer.Controls.Add($dot,0,0)
  $footer.Controls.Add($status,1,0)
  $footer.Controls.Add($stop,2,0)
  $workspace.Controls.Add($footer,0,1)
  $script:dashboard.Dot = $dot
  $script:dashboard.Status = $status
  $script:dashboard.Stop = $stop

  New-DashboardOverview $script:dashboard.Pages.Overzicht
  Show-DashboardPage 'Overzicht'
}

function Set-DashboardStatus([string]$Text, [switch]$Running, [switch]$Attention) {
  if ($Running) {
    $script:dashboard.Stop.Enabled = $true
    $script:dashboard.Stop.Visible = $true
  }
  if ($Attention -or $Running) { $script:dashboard.Dot.ForeColor = $script:dashboardColors.Attention }
  else { $script:dashboard.Dot.ForeColor = $script:dashboardColors.Good }
  $script:dashboard.Status.Text = $Text
}

function Add-DashboardAction([string]$Key, [string]$Title, [scriptblock]$Action, [switch]$Primary) {
  $page = $script:dashboard.Pages[$Key]
  $index = $page['Count']
  if ($index -ge 4) { throw ('Te veel acties op ' + $page.Title) }
  $button = New-DashboardButton $Title -Primary:$Primary
  $button.Margin = [Windows.Forms.Padding]::new(0,0,10,7)
  if ($index % 2 -eq 1) { $button.Margin = [Windows.Forms.Padding]::new(0,0,0,7) }
  $button.Tag = @{ Page=$page; Action=$Action }
  $button.Add_Click({
    param($sender,$event)
    $state = $sender.Tag
    $script:view = $state.Page.Result
    $script:resultPage = $state.Page
    $script:resultTitle = $sender.Text
    $before = $state.Page.Result.Text
    & $state.Action
    if ($state.Page.Result.Text -cne $before) { $state.Page.Heading.Text = $sender.Text }
  })
  $page.Tools.Controls.Add($button,($index % 2),[int][Math]::Floor($index/2))
  $page['Count']++
  $script:dashboard.Actions.Add($Title,$button)
}

function Get-DashboardScanHistory([string]$Folder) {
  $folderPath = Assert-PlainPath $Folder
  foreach ($file in (Get-ChildItem -LiteralPath $folderPath -Filter '*.txt' -File | Sort-Object LastWriteTime -Descending)) {
    try {
      if ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
      $path = Assert-PlainPath $file.FullName
      $heading = Get-Content -LiteralPath $path -Encoding UTF8 -TotalCount 1
      if ($heading -match '^PC Organisation Manager — (Duplicaten|OpslagArchief)$') {
        $type = if ($Matches[1] -eq 'Duplicaten') { 'Duplicaten' } else { 'Groot en archief' }
        [pscustomobject]@{ Path=$path; Type=$type; Time=$file.LastWriteTime; Label=('{0:dd-MM-yyyy HH:mm} | {1} | {2}' -f $file.LastWriteTime,$type,$file.Name) }
      }
    } catch { continue }
  }
}

function Read-DashboardScanResult([string]$Path) {
  $safePath = Assert-PlainPath $Path
  $cfg = Read-MaintenanceConfig (Assert-PlainPath (Join-Path $root 'Gegevens\instellingen.json'))
  $extra = @($cfg.ExtraUitsluitingen)
  $projectSection = $false
  $blockedGroup = $false
  $lines = foreach ($line in (Get-Content -LiteralPath $safePath -Encoding UTF8)) {
    if ($line -match '^MOGELIJK AFGERONDE PROJECTEN' -and $extra.Count) { $projectSection = $true }
    if ($projectSection -and $line -match '^Er worden geen bestanden') { $projectSection = $false }
    if ($projectSection) { continue }
    if (!$line) { $blockedGroup = $false }
    if ($line -match '^SHA-256:\s+([A-Fa-f0-9]{64})$') { $blockedGroup = $script:ManagerBlockedHashes.Contains($Matches[1]) }
    if ($blockedGroup) { continue }
    if ($line -match '^\s*(?:(?:Niet gehasht|Map overgeslagen):\s+|[^|]*\|\s*)?(?<Path>[A-Za-z]:\\[^|]+)(?:\||$)') {
      $found = $Matches.Path.Trim()
      if ($found -match $script:ManagerExclude -or $script:ManagerBlockedPaths.Contains($found) -or
          [IO.Path]::GetFileName($found) -match $script:ManagerSensitive -or
          (Test-ManagerExtraExclusion $found $extra)) { continue }
    }
    $line
  }
  if (@($lines).Count -and $lines[0] -match '^PC Organisation Manager — Duplicaten$') {
    $clean=[Collections.Generic.List[string]]::new()
    $group=[Collections.Generic.List[string]]::new()
    $groupPathCount=0; $inside=$false
    foreach($line in $lines) {
      if ($line -match '^SHA-256:\s+[A-Fa-f0-9]{64}$') {
        if ($inside -and $groupPathCount -ge 2) { foreach($item in $group) { $clean.Add($item) }; $clean.Add('') }
        $group=[Collections.Generic.List[string]]::new(); $group.Add($line); $groupPathCount=0; $inside=$true; continue
      }
      if ($inside -and $line -match '^\s*[A-Za-z]:\\') { $group.Add($line); $groupPathCount++; continue }
      if ($inside) {
        if ($groupPathCount -ge 2) { foreach($item in $group) { $clean.Add($item) }; $clean.Add('') }
        $inside=$false
        if (!$line) { continue }
      }
      $clean.Add($line)
    }
    if ($inside -and $groupPathCount -ge 2) { foreach($item in $group) { $clean.Add($item) } }
    $clean.Add('Weergave gefilterd volgens huidige uitsluitingen; oorspronkelijke tellingen kunnen hoger zijn.')
    $lines=$clean.ToArray()
  }
  return ($lines -join "`r`n")
}

function Show-DashboardScanHistory($Owner) {
  $entries = @(Get-DashboardScanHistory (Join-Path $root 'Gegevens'))
  if (!$entries.Count) { return 'Er zijn geen opgeslagen scanresultaten.' }

  $dialog = [Windows.Forms.Form]::new()
  $dialog.Text = 'Opgeslagen scanresultaten'
  $dialog.StartPosition = 'CenterParent'
  $dialog.FormBorderStyle = 'FixedDialog'
  $dialog.ShowInTaskbar = $false
  $dialog.MaximizeBox = $false
  $dialog.MinimizeBox = $false
  $dialog.ClientSize = [Drawing.Size]::new(675,136)
  $dialog.Padding = [Windows.Forms.Padding]::new(14)
  $dialog.Font = $script:dashboardFonts.Body
  $dialog.BackColor = $script:dashboardColors.Canvas
  $grid = New-DashboardGrid 3 3
  Add-DashboardColumn $grid Percent 100
  Add-DashboardColumn $grid Absolute 116
  Add-DashboardColumn $grid Absolute 116
  Add-DashboardRow $grid Absolute 27
  Add-DashboardRow $grid Absolute 42
  Add-DashboardRow $grid Percent 100
  $intro = New-DashboardLabel 'Kies een opgeslagen scan om te bekijken.'
  $grid.Controls.Add($intro,0,0)
  $grid.SetColumnSpan($intro,3)
  $choice = [Windows.Forms.ComboBox]::new()
  $choice.Dock = 'Fill'
  $choice.AccessibleName = 'Opgeslagen scan'
  $choice.DropDownStyle = 'DropDownList'
  $choice.Margin = [Windows.Forms.Padding]::Empty
  foreach ($entry in $entries) { [void]$choice.Items.Add($entry.Label) }
  $choice.SelectedIndex = 0
  $grid.Controls.Add($choice,0,1)
  $grid.SetColumnSpan($choice,3)
  $close = New-DashboardButton 'Annuleren'
  $close.DialogResult = 'Cancel'
  $grid.Controls.Add($close,1,2)
  $open = New-DashboardButton 'Openen' -Primary
  $open.Margin = [Windows.Forms.Padding]::new(7,0,0,0)
  $open.DialogResult = 'OK'
  $grid.Controls.Add($open,2,2)
  $dialog.AcceptButton = $open
  $dialog.CancelButton = $close
  $dialog.Controls.Add($grid)
  try {
    if ($dialog.ShowDialog($Owner) -eq 'OK') { return (Read-DashboardScanResult $entries[$choice.SelectedIndex].Path) }
  } finally { $dialog.Dispose() }
}

function Test-DashboardLayout($Form, [switch]$Preview, [string]$PreviewPath, [string]$PreviewPage='Overzicht') {
  $Form.ShowInTaskbar = $false
  $Form.Opacity = 0
  $Form.Show()
  $Form.Refresh()
  $normal = $Form.Size
  try {
    if ($script:dashboard.Pages.Count -ne 6 -or $script:dashboard.Actions.Count -ne 20) { throw 'Dashboard mist functies.' }
    $fixtures = [pscustomobject]@{
      Drives = @(@{Name='C:\';Free=540GB;Total=953GB},@{Name='D:\';Free=174GB;Total=465GB})
      Backup = @{Bestanden=237;Overgeslagen=12;SyncGecontroleerd='2026-12-01T08:42:00';SyncAantal=450;SyncTotaal=450}
      Maintenance = @{Rapport='2026-12-01T08:30:00';Duplicaten='2026-11-27T09:10:00'}
      Config = @{RapportIntervalDagen=30;DuplicaatIntervalDagen=30;AutomatischeDuplicaatScan=$true}
    }
    Update-DashboardOverview $fixtures
    $expectedDrive = if ($env:SystemDrive -eq 'D:') { '174' } else { '540' }
    if ($script:dashboard.Storage.Value.Text -notmatch $expectedDrive -or
        $script:dashboard.Backup.Value.Text -ne '237' -or
        $script:dashboard.Volumes.Controls.Count -ne 2) { throw 'Dashboard toont de testwaarden niet.' }
    $fixtures.Config.Gepauzeerd = $true
    $fixtures.Backup.SyncOnbevestigd = 1
    Update-DashboardOverview $fixtures
    if ($script:dashboard.Maintenance.Value.Text -ne 'Gepauzeerd' -or
        $script:dashboard.Backup.Note.Text -notmatch 'aandacht') { throw 'Status bij pauze of onvolledige sync ontbreekt.' }
    $script:dashboard.Pages.Rapporten.Nav.PerformClick()
    if ($script:dashboard.Page -ne 'Rapporten' -or $script:dashboard.Pages.Overzicht.Container.Visible) {
      throw 'Navigatie naar rapporten werkt niet.'
    }
    if (!$Preview) {
      $script:dashboard.Actions.Historie.PerformClick()
      if ($script:dashboard.Pages.Rapporten.Heading.Text -ne 'Historie') { throw 'Resultaten verschijnen niet op de juiste plek.' }
      $history = @(Get-DashboardScanHistory (Join-Path $root 'Gegevens'))
      if ($history.Count -and (Read-DashboardScanResult $history[0].Path) -notmatch '^PC Organisation Manager') {
        throw 'Een opgeslagen scan kan niet worden geopend.'
      }
    }
    Set-DashboardStatus 'Testtaak loopt' -Running
    $script:dashboard.Pages.OneDrive.Nav.PerformClick()
    if (!$script:dashboard.Stop.Enabled -or !$script:dashboard.Stop.Visible -or
        $script:dashboard.Status.Text -ne 'Testtaak loopt') { throw 'Taakstatus ging verloren bij navigeren.' }
    $script:dashboard.Stop.Enabled = $false
    $script:dashboard.Stop.Visible = $false
    Set-DashboardStatus 'Geen actieve achtergrondtaak'
    $script:dashboard.Pages.Overzicht.Nav.PerformClick()
    $Form.Size = $Form.MinimumSize
    $Form.PerformLayout()
    if ($script:dashboard.Overview.Width -lt 600 -or $script:dashboard.Storage.Panel.Width -lt 200 -or
        !$script:dashboard.Pages.Overzicht.Container.AutoScroll) { throw 'Dashboard past niet op minimale venstergrootte.' }
    $Form.Size = $normal
    $fixtures.Config.Gepauzeerd = $false
    $fixtures.Backup.SyncOnbevestigd = 0
    Update-DashboardOverview $fixtures
    if ($Preview) {
      if (!$script:dashboard.Pages.Contains($PreviewPage)) { throw 'Onbekende previewpagina.' }
      $script:dashboard.Pages[$PreviewPage].Nav.PerformClick()
      if (!$PreviewPath) { $PreviewPath = Join-Path $root 'Gegevens\dashboard-preview.png' }
      $Form.Refresh()
      $bmp = [Drawing.Bitmap]::new($Form.Width,$Form.Height)
      try {
        $Form.DrawToBitmap($bmp,[Drawing.Rectangle]::new(0,0,$Form.Width,$Form.Height))
        $bmp.Save($PreviewPath,[Drawing.Imaging.ImageFormat]::Png)
      } finally { $bmp.Dispose() }
    }
    'Dashboard gebouwd: {0} onderdelen, {1} acties.' -f $script:dashboard.Pages.Count,$script:dashboard.Actions.Count
  } finally { $Form.Hide() }
}
