#requires -Version 5.1
param([switch]$Rapport, [switch]$Zelftest, [switch]$UITest, [switch]$Preview, [string]$PreviewPath, [ValidateSet('Overzicht','Analyse','Bestanden','OneDrive','Rapporten','Systeem')][string]$PreviewPage='Overzicht')
. (Join-Path $PSScriptRoot 'Modules\Beleid.ps1')
Assert-ManagerPolicy
$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
. (Join-Path $root 'Duplicaten.ps1')
. (Join-Path $root 'Modules\Diagnostiek.ps1')
. (Join-Path $root 'Modules\VeiligeActies.ps1')
. (Join-Path $root 'Modules\Scannen.ps1')
. (Join-Path $root 'Modules\Organiseren.ps1')
. (Join-Path $root 'Modules\VersieBackup.ps1')
. (Join-Path $root 'Modules\BackupPlan.ps1')
. (Join-Path $root 'Modules\OneDriveStatus.ps1')
. (Join-Path $root 'Modules\Automatisering.ps1')
. (Join-Path $root 'Modules\InstellingenUI.ps1')
foreach ($module in 'Centrum','Regels','OneDriveProfiel','CentrumUI','RegelsUI') { . (Join-Path $root ('Modules\'+$module+'.ps1')) }
Initialize-ManagerPrivacy $root
$reports = Join-Path $root 'Rapporten'
function Log([string]$message) { [IO.File]::AppendAllText((Join-Path $root 'manager.log'), ("{0} {1}`r`n" -f (Get-Date -Format o),$message), [Text.UTF8Encoding]::new($false)) }
function Storage {
  $history=Join-Path $root 'Gegevens\opslag.jsonl'; $previous=$null
  if (Test-Path -LiteralPath $history) { try { $last=Get-Content -LiteralPath $history -Tail 1; if ($last) { $previous=$last | ConvertFrom-Json } } catch {} }
  [IO.DriveInfo]::GetDrives() | Where-Object { $_.DriveType -eq [IO.DriveType]::Fixed -and $_.IsReady } | ForEach-Object {
    if ($_.TotalSize -gt 0) {
      $line='{0}  vrij {1:N1} GB van {2:N1} GB ({3:N0}%)' -f $_.Name,($_.AvailableFreeSpace/1GB),($_.TotalSize/1GB),(100*$_.AvailableFreeSpace/$_.TotalSize)
      if ($previous) { $old=@($previous.Volumes | Where-Object Volume -eq $_.Name | Select-Object -First 1); if ($old.Count) { $line += ('; verschil vrij sinds {0}: {1:+0.0;-0.0;0.0} GB' -f ([datetime]$previous.Time).ToString('yyyy-MM-dd'),(($_.AvailableFreeSpace-[long]$old[0].Free)/1GB)) } }
      if (100*$_.AvailableFreeSpace/$_.TotalSize -lt 10) { $line += ' — weinig ruimte; bekijk de lijst met grote bestanden.' }
      $line
    }
  }
}
function RecentScanSummary {
  $files=@(Get-ChildItem -LiteralPath (Join-Path $root 'Gegevens') -File -Filter '*.txt' | Sort-Object LastWriteTime -Descending)
  foreach($f in $files) {
    try { $lines=@(Get-Content -LiteralPath $f.FullName -TotalCount 6 -Encoding UTF8); if ($lines.Count -ge 6 -and $lines[0] -match 'Duplicaten') { return @($lines[1],$lines[2],$lines[5]) } } catch { continue }
  }
  return 'Nog geen scanresultaat beschikbaar.'
}
function RecentReviewSummary {
  $settings=Read-MaintenanceConfig (Join-Path $root 'Gegevens\instellingen.json')
  $files=@(Get-ChildItem -LiteralPath (Join-Path $root 'Gegevens') -File -Filter '*.txt' | Sort-Object LastWriteTime -Descending)
  foreach($f in $files) {
    try {
      $lines=@(Get-Content -LiteralPath $f.FullName -Encoding UTF8)
      if ($lines.Count -ge 6 -and $lines[0] -match 'OpslagArchief') {
        $summary=[Collections.Generic.List[string]]::new(); $summary.Add($lines[1]); $summary.Add($lines[2]); $summary.Add($lines[5])
        $i=[array]::FindIndex([string[]]$lines,[Predicate[string]]{param($line) $line -like 'GROTE BESTANDEN*'})
        if ($i -ge 0 -and !@($settings.ExtraUitsluitingen).Count) { $summary.Add('Grootste bestanden (maximaal drie):'); for($j=$i+1; $j -lt [Math]::Min($i+4,$lines.Count); $j++) { if (!$lines[$j]) { break }; $summary.Add($lines[$j]) } }
        return $summary.ToArray()
      }
    } catch { continue }
  }
  return 'Nog geen opslag- en archiefscan beschikbaar.'
}
function BackupSummary {
  $path=Join-Path $root 'Gegevens\onedrive-status.json'
  if (!(Test-Path -LiteralPath $path)) { return 'Nog geen persoonlijke OneDrive-versies geregistreerd.' }
  try {
    $b=Get-Content -Raw -LiteralPath $path | ConvertFrom-Json
    $result='Lokaal gecontroleerd: {0} documenten; overgeslagen: {1}; opslag: {2:N1} MiB.' -f $b.Bestanden,$b.Overgeslagen,($b.OpslagBytes/1MB)
    if ($b.SyncGecontroleerd) { $result += ' OneDrive meldde op {0}: {1}/{2} bestanden gesynchroniseerd, {3} onbevestigd, {4} fouten, {5} ontbrekend volgens journaal.' -f $b.SyncGecontroleerd,$b.SyncAantal,$b.SyncTotaal,$b.SyncOnbevestigd,$b.SyncFouten,$b.SyncOntbrekend } else { $result += ' Synchronisatie nog niet gecontroleerd.' }
    return $result
  } catch { return 'Back-upstatus is onleesbaar; controleer het journaal.' }
}
function Proposals([string]$path) {
  $settings=Read-MaintenanceConfig (Join-Path $root 'Gegevens\instellingen.json')
  if (Test-ManagerExtraExclusion $path @($settings.ExtraUitsluitingen)) { return }
  try { $null=Assert-PlainPath $path } catch { return }
  if (!(Test-Path -LiteralPath $path -PathType Container)) { return }
  if ($path -match '(?i)\\(OneDrive[^\\]*|iCloudDrive|AppData|Windows|Program Files[^\\]*|PC-Backup|PC-organisatie)(\\|$)') { return }
  $ancestor = Get-Item -LiteralPath $path -Force
  while ($ancestor) { if ($ancestor.Attributes -band [IO.FileAttributes]::ReparsePoint) { return }; $ancestor = $ancestor.Parent }
  $bad = '(?i)paspoort|passport|pinpas|betaalpas|bankkaart|bank.?card|credit.?card|identiteitskaart|identity.?card|handtekening|signature|wachtwoord|password|passwd|credentials|inlog|authenticat|token|private.?key|privatesleutel|recovery.?key|herstelcode|cookie|secret|login|pincode|pasfoto|barcode|(^|[_. -])qr(code)?($|[_. -])|^last name\.'
  foreach ($f in Get-ChildItem -LiteralPath $path -File -Force) {
    if (Test-ManagerExtraExclusion $f.FullName @($settings.ExtraUitsluitingen)) { continue }
    if ($f.Attributes -band ([IO.FileAttributes]::ReparsePoint -bor [IO.FileAttributes]::Hidden -bor [IO.FileAttributes]::System)) { continue }
    if ($f.Name -match $bad -or $f.Name -match $script:ManagerSensitive -or $script:ManagerBlockedPaths.Contains($f.FullName) -or $f.Name -match '^~\$') { continue }
    $group = switch -Regex ($f.Extension.ToLowerInvariant()) {
      '^\.(jpg|jpeg|png|gif|webp)$' {'Afbeeldingen';break}
      '^\.(mp4|mov|mkv|avi)$' {'Video';break}
      '^\.(mp3|wav|m4a)$' {'Audio';break}
      '^\.(pdf|docx|xlsx|pptx|txt)$' {'Documenten: handmatig beoordelen';break}
      default { $null }
    }
    if (!$group) { continue }
    $age = if ($f.LastWriteTime -lt (Get-Date).AddYears(-2)) {' | archiefkandidaat: ouder dan 2 jaar'} else {''}
    '{0} | {1} | {2:yyyy-MM-dd}{3}' -f $f.Name,$group,$f.LastWriteTime,$age
  }
}
function Get-RecentManagerIncidents([int]$Count) {
  $path = Join-Path $root 'Gegevens\onderhoud-incidenten.jsonl'
  try { $null = Assert-PlainPath $path } catch { return }
  if (!(Test-Path -LiteralPath $path -PathType Leaf)) { return }
  try { $lines = @(Get-Content -LiteralPath $path -Encoding UTF8 -Tail $Count) } catch { return }
  foreach ($line in $lines) {
    try { $incident = $line | ConvertFrom-Json } catch { continue }
    if ($incident.Tijd -and $incident.Taak -and $incident.Melding) { $incident }
  }
}
function ReportText {
  $downloads=Join-Path ([Environment]::GetFolderPath('UserProfile')) 'Downloads'
  $lines=[Collections.Generic.List[string]]::new()
  $lines.Add('PC Organisation Manager — maandrapport'); $lines.Add('Gemaakt: ' + (Get-Date -Format 'yyyy-MM-dd HH:mm')); $lines.Add('')
  $lines.Add('OPSLAG'); foreach($line in @(Storage)) { $lines.Add([string]$line) }; $lines.Add('')
  $lines.Add('DOWNLOADS — voorstellen voor losse bestanden'); foreach($line in @(Proposals $downloads)) { $lines.Add([string]$line) }; $lines.Add('')
  $lines.Add('INBOX — voorstellen voor losse bestanden'); foreach($line in @(Proposals 'C:\Data\00 - Inbox')) { $lines.Add([string]$line) }; $lines.Add('')
  $lines.Add('LAATSTE DUPLICAATSCAN'); foreach($line in @(RecentScanSummary)) { $lines.Add([string]$line) }; $lines.Add('')
  $lines.Add('LAATSTE OPSLAG- EN ARCHIEFSCAN'); foreach($line in @(RecentReviewSummary)) { $lines.Add([string]$line) }; $lines.Add('')
  $lines.Add('DIAGNOSTIEK'); $lines.Add((Get-ManagerDiagnostics)); $lines.Add('')
  $lines.Add('ONDERHOUDSINCIDENTEN')
  $incidents = @(Get-RecentManagerIncidents 5)
  foreach ($incident in $incidents) { $lines.Add(('{0} | {1} | {2}' -f $incident.Tijd,$incident.Taak,$incident.Melding)) }
  if (!$incidents.Count) { $lines.Add('Geen recente incidenten geregistreerd.') }
  $lines.Add('')
  $lines.Add('Geen bestanden gewijzigd door dit rapport. Archivering en indeling vereisen beoordeling.')
  $lines.Add('ONEDRIVE'); $lines.Add((BackupSummary)); $lines.Add('Vrije cloudruimte wordt niet automatisch vastgesteld.')
  $lines.Add('Voor een onafhankelijke back-up blijft de planning voor januari 2027 gelden.')
  return ($lines -join "`r`n")
}
function SaveReport {
  $data=Join-Path $root 'Gegevens'
  if (Test-CentrePaused $data) { return }
  Assert-CentreOutputSpace $data 2MB
  $text = ReportText
  if (Test-CentrePaused $data) { return }
  if ([Text.Encoding]::UTF8.GetByteCount($text) -gt 2MB) { throw 'Het maandrapport overschrijdt de uitvoerlimiet.' }
  $name = 'Onderhoud-{0}-{1}.txt' -f (Get-Date -Format 'yyyyMMdd-HHmmss'),([guid]::NewGuid().ToString('N').Substring(0,8))
  $path = Assert-PlainPath (Join-Path $reports $name)
  $null=Assert-PlainPath (Join-Path $data 'opslag.jsonl')
  $null=Assert-PlainPath (Join-Path $root 'manager.log')
  $stream = [IO.File]::Open($path,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
  try { $writer = [IO.StreamWriter]::new($stream,[Text.UTF8Encoding]::new($true)); try {$writer.Write($text)} finally {$writer.Dispose()} } finally { $stream.Dispose() }
  $measurements = @([IO.DriveInfo]::GetDrives() | Where-Object { $_.DriveType -eq [IO.DriveType]::Fixed -and $_.IsReady } | ForEach-Object { [pscustomobject]@{ Volume=$_.Name; Free=$_.AvailableFreeSpace; Total=$_.TotalSize } })
  $snapshot = [ordered]@{ Time=(Get-Date).ToString('o'); Volumes=$measurements } | ConvertTo-Json -Compress -Depth 4
  [IO.File]::AppendAllText((Join-Path $root 'Gegevens\opslag.jsonl'), ($snapshot + "`r`n"), [Text.UTF8Encoding]::new($false))
  Log 'Maandrapport gemaakt.'
  return $path
}
if ($Zelftest) {
  foreach($required in @('Assert-PlainPath','Initialize-ManagerPrivacy','Get-OrganizePlan','New-BackupPlan','Restore-ApprovedBackupVersion','Read-MaintenanceConfig','Show-MaintenanceSettings','Get-ManagerDiagnostics')) { if (!(Get-Command $required -ErrorAction SilentlyContinue)) { throw ('Module ontbreekt: '+$required) } }
  $s = @(Storage); if (!$s.Count) { throw 'Geen lokale volumes gevonden.' }; $t = ReportText; if ($t -notmatch 'OPSLAG' -or $t -match 'System\.Object\[\]') { throw 'Rapport mislukt.' }; 'Zelftest geslaagd'; return
} 
if ($Rapport) {
  try { $lock=Open-CentreLock (Join-Path $root 'Gegevens\rapport.lock') }
  catch {
    $failure=$_.Exception.GetBaseException()
    if ($failure -is [IO.IOException] -and ($failure.HResult -band 0xffff) -in @(32,33)) { exit 3 }
    throw
  }
  try { $saved=SaveReport; if (!$saved) { exit 2 }; $saved }
  finally { $lock.Dispose() }
  return
}
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[Windows.Forms.Application]::EnableVisualStyles()
. (Join-Path $root 'Modules\DashboardUI.ps1')
$form = [Windows.Forms.Form]::new()
Initialize-Dashboard $form
Add-DashboardAction 'Rapporten' 'Volledig overzicht' {
  try {
    $view.Text = 'Overzicht wordt samengesteld…'
    $form.Refresh()
    $view.Text = ReportText
    Log 'Overzicht gemaakt.'
  } catch { Log 'Fout bij overzicht.'; [Windows.Forms.MessageBox]::Show($_.Exception.Message,'Fout') }
} -Primary
function Request-DashboardTask([string]$Task) {
  try {
    $data=Join-Path $root 'Gegevens'
    $added=Submit-CentreLocalTask $data $Task
    $message=if (!$added) { 'Deze taak stond al in de wachtrij.' }
             elseif (Test-CentrePaused $data) { 'Aanvraag bewaard. De planner is gepauzeerd.' }
             else { 'Aanvraag bewaard in Automation Centre.' }
    $view.Text=$message
    Set-DashboardStatus $message
  } catch { Show-CentreError $_ }
}
Add-DashboardAction 'Rapporten' 'Maandrapport aanvragen' { Request-DashboardTask 'Rapport' }
Add-DashboardAction 'Analyse' 'Duplicaten scannen' { Request-DashboardTask 'Duplicaten' } -Primary
Add-DashboardAction 'Analyse' 'Hashes opnieuw' { Request-DashboardTask 'Hashes' }
Add-DashboardAction 'Analyse' 'Groot en archief' { Request-DashboardTask 'OpslagArchief' }
Add-DashboardAction 'Analyse' 'Scanresultaten openen' { try {
  $result = Show-DashboardScanHistory $form
  if ($null -ne $result) { $view.Text = $result }
} catch { [Windows.Forms.MessageBox]::Show($_.Exception.Message,'Fout') } }
Add-DashboardAction 'Bestanden' 'Downloads beoordelen' { try {
  $d=Join-Path ([Environment]::GetFolderPath('UserProfile')) 'Downloads'; $target='C:\Data\00 - Inbox\Downloads\Media'
  $cfg=Read-MaintenanceConfig (Join-Path $root 'Gegevens\instellingen.json'); $active=Get-ManagerActiveProgramSnapshot; $exclude=@($cfg.ExtraUitsluitingen)+@($active.Folders); $plan=@(Get-OrganizePlan $d $target $exclude) + @(Get-OrganizePlan 'C:\Data\00 - Inbox' $target $exclude); $lines=@('VOORSTELLEN DOWNLOADS EN INBOX — niets is verplaatst', '')
  foreach($row in $plan) { $lines+=('{0} | {1}{2}' -f $row.Category,[IO.Path]::GetFileName($row.Source),$(if($row.Conflict){' | DOEL BESTAAT AL'}else{''})) }
  $view.Text=$lines -join "`r`n"
} catch { [Windows.Forms.MessageBox]::Show($_.Exception.Message,'Fout') } } -Primary
Add-DashboardAction 'Bestanden' 'Media indelen' { try {
  $reply=[Windows.Forms.MessageBox]::Show('De mediaregel uitvoeren voor Downloads en Inbox? Er wordt eerst een back-up gemaakt. Bij een conflict stopt de batch.','Bevestig mediaregel',[Windows.Forms.MessageBoxButtons]::YesNo)
  if ($reply -eq [Windows.Forms.DialogResult]::Yes) { $result=& powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File (Join-Path $root 'OrganiseerWerk.ps1') 2>&1; $view.Text=($result -join "`r`n"); if ($LASTEXITCODE -ne 0) { Log 'Indeling gestopt.' } else { Log 'Indeling uitgevoerd.' } }
} catch { [Windows.Forms.MessageBox]::Show($_.Exception.Message,'Fout') } }
Add-DashboardAction 'Bestanden' 'Batch terugzetten' { try {
  $pick=[Windows.Forms.OpenFileDialog]::new(); $pick.InitialDirectory=(Join-Path $root 'Gegevens'); $pick.Filter='Managerjournaal|acties-*.jsonl'; $pick.Title='Kies een managerjournaal'
  if ($pick.ShowDialog() -eq [Windows.Forms.DialogResult]::OK) {
    $answer=[Windows.Forms.MessageBox]::Show('De geregistreerde batch terugzetten? Alle back-ups blijven behouden.','Bevestig herstel',[Windows.Forms.MessageBoxButtons]::YesNo)
    if ($answer -eq [Windows.Forms.DialogResult]::Yes) { $result=& powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File (Join-Path $root 'HerstelWerk.ps1') -Journal $pick.FileName 2>&1; $view.Text=($result -join "`r`n"); if ($LASTEXITCODE -ne 0) { Log 'Herstel gestopt.' } else { Log 'Batch hersteld.' } }
  }
} catch { [Windows.Forms.MessageBox]::Show($_.Exception.Message,'Fout') } }
Add-DashboardAction 'Bestanden' 'Regelbeheer' { try { Show-CentreRuleList $form $root } catch { Show-CentreError $_ } }
Add-DashboardAction 'OneDrive' 'OneDrive voorstel' { try {
  Assert-CentreOnline (Join-Path $root 'Gegevens')
  $cfg=Get-Content -Raw -LiteralPath (Join-Path $root 'Gegevens\OneDrive-goedkeuring.json') | ConvertFrom-Json
  Assert-ApprovedBackupConfig $cfg
  $view.Text='Back-upvoorstel berekenen…'; $form.Refresh(); $settings=Read-MaintenanceConfig (Join-Path $root 'Gegevens\instellingen.json'); $bp=New-BackupPlan $cfg @($settings.ExtraUitsluitingen)
  $view.Text=('Goedgekeurd: documenten in C:\Data\01 t/m 06' + "`r`n" + 'Bestanden: {0}; maximaal {1:N1} MiB zonder deduplicatie' + "`r`n" + 'Limiet inclusief versies: {2:N0} MiB' + "`r`n" + 'Voor de volgende uitvoering is de actuele vrije cloudruimte nodig.' + "`r`n" + 'Doel: OneDrive\PC Organisation Manager Back-up') -f $bp.Count,($bp.EstimatedBytes/1MB),($cfg.MaximumBytes/1MB)
  if ($bp.Skipped) {
    $detail=@($bp.SkippedFiles | ForEach-Object { '{0} | {1}' -f $_.Reden,$_.Pad })
    $view.Text += "`r`n`r`nOVERGESLAGEN TER BEOORDELING`r`n" + ($detail -join "`r`n")
  }
} catch { [Windows.Forms.MessageBox]::Show($_.Exception.Message,'Fout') } } -Primary
Add-DashboardAction 'OneDrive' 'OneDrive back-up' { try {
  Request-CentreBackup $root
  $view.Text='Bekijk de wachtrij en de laatste uitvoering in het Automation Centre.'
} catch { Show-CentreError $_ } }
Add-DashboardAction 'OneDrive' 'Synchronisatie' { try {
  $cloudLock=Open-CentreLock (Join-Path $root 'Gegevens\backup.lock')
  try {
    Assert-CentreOnline (Join-Path $root 'Gegevens')
  $cfg=Get-Content -Raw -LiteralPath (Join-Path $root 'Gegevens\OneDrive-goedkeuring.json') | ConvertFrom-Json
  Assert-ApprovedBackupConfig $cfg
  $oneDrive=[Environment]::GetEnvironmentVariable('OneDrive','User'); if (!$oneDrive) { $oneDrive=$env:OneDrive }; if (!$oneDrive) { throw 'OneDrive-map niet beschikbaar.' }
  $script:ManagerAllowedCloudRoot=$oneDrive
  try { $sync=Update-CloudSyncStatus (Join-Path $oneDrive $cfg.DoelRelatief) (Join-Path $root 'Gegevens\onedrive-status.json') } finally { $script:ManagerAllowedCloudRoot=$null }
  $view.Text=('ONEDRIVE SYNCHRONISATIE' + "`r`n`r`n" + 'Windows meldt {0} van {1} aangetroffen back-upbestanden gesynchroniseerd.' + "`r`n" + 'Niet bevestigd: {2}   |   Fouten: {3}   |   Ontbrekend volgens journaal: {4}' + "`r`n`r`n" + 'Dit is de status die de lokale OneDrive-client aan Windows doorgeeft.') -f $sync.Gesynchroniseerd,$sync.Totaal,$sync.NietBevestigd,$sync.Fouten,$sync.Ontbrekend
  Update-DashboardOverview
  Log 'OneDrive-synchronisatiestatus gecontroleerd.'
  } finally { $cloudLock.Dispose() }
} catch { Log 'OneDrive-synchronisatiestatus niet beschikbaar.'; [Windows.Forms.MessageBox]::Show($_.Exception.Message,'Fout') } }
Add-DashboardAction 'OneDrive' 'Versie herstellen' { try {
  $cloudLock=Open-CentreLock (Join-Path $root 'Gegevens\backup.lock')
  try {
    Assert-CentreOnline (Join-Path $root 'Gegevens')
  $journal=Join-Path $root 'Gegevens\onedrive-backup.jsonl'
  $cfg=Get-Content -Raw -LiteralPath (Join-Path $root 'Gegevens\OneDrive-goedkeuring.json') | ConvertFrom-Json
  Assert-ApprovedBackupConfig $cfg
  $oneDrive=[Environment]::GetEnvironmentVariable('OneDrive','User'); if (!$oneDrive) { $oneDrive=$env:OneDrive }; if (!$oneDrive) { throw 'OneDrive-map niet beschikbaar.' }
  $script:ManagerAllowedCloudRoot=$oneDrive
  try { $records=@(Get-BackupReferences (Join-Path $oneDrive $cfg.DoelRelatief)) } finally { $script:ManagerAllowedCloudRoot=$null }
  if (!$records.Count -and (Test-Path -LiteralPath $journal)) { $records=@(Get-Content -LiteralPath $journal | ConvertFrom-Json | Where-Object { $_.Event -in @('BackupComplete','BackupReference') }) }
  if (!$records.Count) { throw 'Er zijn geen afgeronde versies beschikbaar. Maak de herstelverwijzingen en de gewenste OneDrive-versie zo nodig eerst lokaal beschikbaar.' }
  $lines=@('KIES EEN VERSIE — kopieën worden niet overschreven',''); for($i=0; $i -lt $records.Count; $i++) { $lines+=('{0} | {1} | {2}' -f ($i+1),$records[$i].Time,$records[$i].Source) }; $view.Text=$lines -join "`r`n"; $form.Refresh()
  Add-Type -AssemblyName Microsoft.VisualBasic
  $answer=[Microsoft.VisualBasic.Interaction]::InputBox('Bekijk de lijst in het dashboard en vul het nummer van de te herstellen versie in.','Versie herstellen','')
  if (!$answer) { return }; $n=0; if (![int]::TryParse($answer,[ref]$n) -or $n -lt 1 -or $n -gt $records.Count) { throw 'Ongeldig versienummer.' }
  $rec=$records[$n-1]; $pick=[Windows.Forms.SaveFileDialog]::new(); $pick.Title='Kies een nieuw herstelpad binnen de goedgekeurde mappen'; $pick.FileName=[IO.Path]::GetFileName($rec.Source); $pick.OverwritePrompt=$true
  if ($pick.ShowDialog() -ne [Windows.Forms.DialogResult]::OK) { return }
  $script:ManagerAllowedCloudRoot=$oneDrive
  try {
    Restore-ApprovedBackupVersion $rec $pick.FileName (Join-Path $oneDrive $cfg.DoelRelatief) $cfg $journal
  } catch {
    if ($_.FullyQualifiedErrorId -like 'PathNotFound,*' -or $_.Exception.Message -eq 'Geen lokaal beschikbaar regulier bestand.') {
      throw 'De back-upversie is niet lokaal beschikbaar. Maak de gewenste versie in OneDrive lokaal beschikbaar en probeer opnieuw.'
    }
    throw
  } finally { $script:ManagerAllowedCloudRoot=$null }
  $view.Text='Versie hersteld naar: '+$pick.FileName; Log 'Versie hersteld.'
  } finally { $cloudLock.Dispose() }
} catch { Log 'Versieherstel gestopt.'; [Windows.Forms.MessageBox]::Show($_.Exception.Message,'Fout') } }
Add-DashboardAction 'Rapporten' 'Historie' { try {
  $journals=@(Get-ChildItem -LiteralPath (Join-Path $root 'Gegevens') -Filter '*.jsonl' -File -ErrorAction Stop)
  if (!$journals.Count) { $view.Text='Er is nog geen managerhistorie.' } else { $view.Text=(($journals | ForEach-Object { '{0:yyyy-MM-dd HH:mm} | {1} | {2} bytes' -f $_.LastWriteTime,$_.Name,$_.Length }) -join "`r`n") }
} catch { [Windows.Forms.MessageBox]::Show($_.Exception.Message,'Fout') } }

Add-DashboardAction 'Systeem' 'Diagnostiek' { try { $view.Text = 'Diagnostiek wordt gelezen…'; $form.Refresh(); $view.Text = Get-ManagerDiagnostics; Log 'Diagnostiek uitgevoerd.' } catch { Log 'Diagnostiek mislukt.'; [Windows.Forms.MessageBox]::Show($_.Exception.Message,'Fout') } } -Primary
Add-DashboardAction 'Systeem' 'Instellingen' { try { if ((Show-MaintenanceSettings (Join-Path $root 'Gegevens\instellingen.json')) -eq [Windows.Forms.DialogResult]::OK) { Update-DashboardOverview } } catch { [Windows.Forms.MessageBox]::Show($_.Exception.Message,'Fout') } }
Add-DashboardAction 'Rapporten' 'Rapporten openen' { Start-Process explorer.exe -ArgumentList ('"' + $reports + '"') }
Add-DashboardAction 'Systeem' 'Automation Centre' { try { Show-AutomationCentre $form $root } catch { Show-CentreError $_ } } -Primary
Add-DashboardAction 'Systeem' 'Uitleg' { Start-Process notepad.exe -ArgumentList ('"' + (Join-Path $root 'LEESMIJ.md') + '"') }
if ($UITest -or $Preview) {
  try { Test-DashboardLayout $form -Preview:$Preview -PreviewPath $PreviewPath -PreviewPage $PreviewPage }
  finally { $form.Dispose() }
  return
}
Update-DashboardOverview
try { [void]$form.ShowDialog() } finally { $form.Dispose() }
