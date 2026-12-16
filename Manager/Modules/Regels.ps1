function Get-CentreRuleScope {
  [pscustomobject]@{
    Sources=@((Join-Path ([Environment]::GetFolderPath('UserProfile')) 'Downloads'),'C:\Data\00 - Inbox')
    Destination='C:\Data'
  }
}
function Assert-CentreRule($Rule,$Scope) {
  $priority=0
  if ($Rule.Id -isnot [string] -or $Rule.Id -notmatch '^[a-f0-9]{32}$' -or
      $Rule.Titel -isnot [string] -or !($Rule.Titel.Trim()) -or
      ![int]::TryParse([string]$Rule.Prioriteit,[ref]$priority) -or $priority -lt 1 -or $priority -gt 1000) {
    throw 'Geef de regel een titel en een prioriteit van 1 t/m 1000.'
  }
  if ($Rule.Bron -notin $Scope.Sources) { throw 'Kies Downloads of de Inbox-hoofdmap als bron.' }
  $destination=[IO.Path]::GetFullPath($Rule.Doel)
  $prefix=[IO.Path]::GetFullPath($Scope.Destination).TrimEnd('\')+'\'
  if (!$destination.StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase) -or $destination -in $Scope.Sources -or
      ($destination -match $script:ManagerExclude -and $Scope.Destination -eq 'C:\Data')) { throw 'Kies een bestaande toegestane submap onder C:\Data.' }
  $destination=Assert-PlainPath $destination
  if (!(Test-Path -LiteralPath $destination -PathType Container)) { throw 'Kies een bestaande toegestane submap onder C:\Data.' }
  foreach ($extension in @($Rule.Extensies | Where-Object {$_})) {
    if ($extension -notmatch '^\.[a-zA-Z0-9]{1,16}$') { throw 'Gebruik extensies zoals .pdf of .docx.' }
  }
  foreach ($pattern in @($Rule.Naam)+@($Rule.Uitzonderingen)) {
    if (!$pattern) { continue }
    if ($pattern -isnot [string] -or $pattern -match '[\x00-\x1f\\/]' -or $pattern.Length -gt 255) {
      throw 'Ongeldig bestandsnaampatroon.'
    }
    $null=[Management.Automation.WildcardPattern]::new($pattern).IsMatch('')
  }
  foreach ($date in @($Rule.Vanaf,$Rule.Tot) | Where-Object {$_}) {
    $null=[datetime]::ParseExact($date,'yyyy-MM-dd',[Globalization.CultureInfo]::InvariantCulture)
  }
  if ($Rule.Vanaf -and $Rule.Tot -and $Rule.Vanaf -gt $Rule.Tot) { throw 'De einddatum ligt voor de begindatum.' }
  $minimum=0L; $maximum=0L
  if (($Rule.MinKiB -and ![long]::TryParse([string]$Rule.MinKiB,[ref]$minimum)) -or
      ($Rule.MaxKiB -and ![long]::TryParse([string]$Rule.MaxKiB,[ref]$maximum)) -or
      $minimum -lt 0 -or $maximum -lt 0 -or $minimum -gt ([long]::MaxValue / 1KB) -or
      $maximum -gt ([long]::MaxValue / 1KB) -or ($maximum -gt 0 -and $minimum -gt $maximum)) {
    throw 'Controleer de minimum- en maximumgrootte.'
  }
  if (!$Rule.Extensies -and !$Rule.Naam -and !$Rule.Vanaf -and !$Rule.Tot -and !$Rule.MinKiB -and !$Rule.MaxKiB) { throw 'Voeg minstens één bestandsvoorwaarde toe.' }
}
function Assert-CentreRuleActiveScope($Rule,$Scope,[string[]]$Exclusions) {
  Assert-CentreRule $Rule $Scope
  if ((Test-ManagerExtraExclusion $Rule.Bron $Exclusions) -or (Test-ManagerExtraExclusion $Rule.Doel $Exclusions)) {
    throw 'Bron of doel valt onder een uitsluiting.'
  }
  $source=Assert-PlainPath $Rule.Bron
  if (![IO.Directory]::Exists($source)) { throw 'Bronmap ontbreekt.' }
}
function Get-CentreEligibleRules($Rules,$Scope,[string[]]$Exclusions,$Issues) {
  $duplicateIds=@($Rules | Group-Object Id | Where-Object Count -gt 1 | ForEach-Object Name)
  foreach ($rule in $Rules) {
    try {
      if ($rule.Id -in $duplicateIds) { throw 'Regelnummer komt meermaals voor.' }
      Assert-CentreRuleActiveScope $rule $Scope $Exclusions
      $rule
    } catch {
      if ($null -ne $Issues) {
        $id=if ($rule.Id -is [string] -and $rule.Id -match '^[a-fA-F0-9]{32}$') { $rule.Id } else { 'onbekend' }
        $Issues.Add([pscustomobject]@{Id=$id;Reden='Ongeldige regel, onbereikbare map of uitgesloten scope.'})
      }
    }
  }
}
function Get-CentreRules([string]$Data) {
  $config=Read-CentreJson (Join-Path $Data 'regels.json')
  if ($config) { $config.Regels }
}
function Get-CentreRuleRevision($Rule) {
  $codec=[Security.Cryptography.SHA256]::Create()
  try {
    $snapshot=ConvertTo-Json -InputObject $Rule -Depth 8 -Compress
    ([BitConverter]::ToString($codec.ComputeHash([Text.Encoding]::UTF8.GetBytes($snapshot)))).Replace('-','').ToLowerInvariant()
  } finally { $codec.Dispose() }
}
function Get-CentreRuleConfirmation($Rule,$Scope) {
  if ($Rule.Bron -notin $Scope.Sources) { return }
  $source=if ($Rule.Bron -ieq $Scope.Sources[0]) {'Downloads'} else {'Inbox'}
  $summary='{0} · {1} → {2} · patroon {3} · extensies {4} · prioriteit {5}' -f $Rule.Titel,$source,$Rule.Doel,$Rule.Naam,(@($Rule.Extensies) -join ', '),$Rule.Prioriteit
  if ($Rule.Uitzonderingen) { $summary+=' · uitsluitingen '+(@($Rule.Uitzonderingen) -join ', ') }
  if ($Rule.Vanaf -or $Rule.Tot) { $summary+=' · datum '+$Rule.Vanaf+' t/m '+$Rule.Tot }
  if ($Rule.MinKiB -or $Rule.MaxKiB) { $summary+=' · KiB '+$Rule.MinKiB+'–'+$Rule.MaxKiB }
  if ($summary.Length -le 300 -and $summary -notmatch '[\x00-\x1f\x7f]') { $summary }
}
function Set-CentreRuleEnabled([string]$Data,[string]$Id,[string]$Revision,[bool]$Enabled,$Scope,[string]$Confirmation) {
  $lock=Open-CentreLock (Join-Path $Data 'bestandsacties.lock')
  try {
    $rules=@(Get-CentreRules $Data)
    $matches=@($rules | Where-Object Id -eq $Id)
    if ($matches.Count -ne 1 -or (Get-CentreRuleRevision $matches[0]) -cne $Revision) {
      throw 'De regel is intussen gewijzigd. Open regelbeheer opnieuw.'
    }
    $rule=$matches[0]
    if ($Confirmation -and (Get-CentreRuleConfirmation $rule $Scope) -cne $Confirmation -and
        ($Enabled -or $Confirmation -cne "Regel $Id · controle vereist")) {
      throw 'De getoonde regel wijkt af. Vernieuw de gegevens.'
    }
    if ($Enabled) {
      $legacy=Read-MaintenanceConfig (Assert-PlainPath (Join-Path $Data 'instellingen.json'))
      $active=Get-ManagerActiveProgramSnapshot
      Assert-CentreRuleActiveScope $rule $Scope (@($legacy.ExtraUitsluitingen)+@($active.Folders))
      $rule.Goedgekeurd=$true
    }
    $rule.Aan=$Enabled
    Write-CentreJson (Join-Path $Data 'regels.json') @{Regels=$rules} -KeepPrevious
  } finally { $lock.Dispose() }
}
function Save-CentreRuleDraft([string]$Data,$Rule,$Scope,[switch]$NewOnly) {
  $lock=Open-CentreLock (Join-Path $Data 'bestandsacties.lock')
  try {
    $Rule.Goedgekeurd=$false
    $Rule.Aan=$false
    Assert-CentreRule $Rule $Scope
    $rules=@(Get-CentreRules $Data)
    if ($NewOnly -and @($rules | Where-Object Id -eq $Rule.Id).Count) { return }
    Write-CentreJson (Join-Path $Data 'regels.json') @{Regels=@($rules | Where-Object Id -ne $Rule.Id)+@($Rule)} -KeepPrevious
  } finally { $lock.Dispose() }
}
function Test-CentreRuleMatch($Rule,$File) {
  if ($File.DirectoryName -ne $Rule.Bron) { return $false }
  if ($Rule.Extensies -and $File.Extension -notin $Rule.Extensies) { return $false }
  if ($Rule.Naam -and $File.Name -notlike $Rule.Naam) { return $false }
  foreach ($exception in $Rule.Uitzonderingen) { if ($exception -and $File.Name -like $exception) { return $false } }
  if ($Rule.Vanaf -and $File.LastWriteTime.ToString('yyyy-MM-dd') -lt $Rule.Vanaf) { return $false }
  if ($Rule.Tot -and $File.LastWriteTime.ToString('yyyy-MM-dd') -gt $Rule.Tot) { return $false }
  if ($File.Length -lt ([long]$Rule.MinKiB * 1KB) -or ($Rule.MaxKiB -and $File.Length -gt ([long]$Rule.MaxKiB * 1KB))) { return $false }
  return $true
}
function Test-CentreFileMetadata($File,$Scope,[string[]]$Exclusions) {
  if (!$File -or $File.PSIsContainer -or $File.DirectoryName -notin $Scope.Sources -or (([long]$File.Attributes) -band 0x00441406)) { return $false }
  if (($Scope.Destination -eq 'C:\Data' -and $File.FullName -match $script:ManagerExclude) -or
      $File.Name -match $script:ManagerSensitive -or $File.Name -match '^~\$' -or $script:ManagerBlockedPaths.Contains($File.FullName) -or
      $File.Extension -match '(?i)^\.(exe|com|bat|cmd|ps1|vbs|js|dll|sys|msi|lnk|url|pfx|p12|pem|key|kdbx|ovpn|rdp|cer|der|env|lock|guard|log|tmp|temp|partial|part|crdownload|download|sqlite|sqlite3|db|ldb|ldf)(-.*)?$') { return $false }
  return !(Test-ManagerExtraExclusion $File.FullName $Exclusions)
}
function Get-CentreRulePlan($Rules,$Scope,[string[]]$Exclusions,$Issues=$null) {
  $ordered=@(Get-CentreEligibleRules $Rules $Scope $Exclusions $Issues | Sort-Object {[int]$_.Prioriteit},{$_.Id})
  foreach ($source in @($ordered | ForEach-Object {$_.Bron} | Select-Object -Unique)) {
    if (Test-ManagerExtraExclusion $source $Exclusions) { continue }
    try { $files=@(Get-ChildItem -LiteralPath (Assert-PlainPath $source) -File -Force -ErrorAction Stop) }
    catch {
      foreach ($rule in $ordered | Where-Object Bron -eq $source) {
        if ($null -ne $Issues) { $Issues.Add([pscustomobject]@{Id=$rule.Id;Reden='Bron kon niet worden uitgelezen.'}) }
      }
      continue
    }
    foreach ($file in $files) {
      if (!(Test-CentreFileMetadata $file $Scope $Exclusions)) { continue }
      foreach ($rule in $ordered) {
        if (!(Test-CentreRuleMatch $rule $file)) { continue }
        $target=Join-Path $rule.Doel $file.Name
        $conflict=$true
        if (!(Test-ManagerExtraExclusion $target $Exclusions)) {
          try {
            $null=Assert-PlainPath $target
            $conflict=Test-Path -LiteralPath $target
          } catch { Write-Verbose 'Doelpad is geblokkeerd.' }
        }
        [pscustomobject]@{Source=$file.FullName; Destination=$target; Size=$file.Length; Ticks=$file.LastWriteTimeUtc.Ticks
          Creation=$file.CreationTimeUtc.Ticks; Rule=$rule.Id; Titel=$rule.Titel; Conflict=$conflict}
        break
      }
    }
  }
}
function Test-CentreStableFile($Row,[int]$Seconds) {
  $path=Assert-PlainPath $Row.Source
  $file=Get-Item -LiteralPath $path -Force -ErrorAction Stop
  if ($file.Length -ne $Row.Size -or $file.LastWriteTimeUtc.Ticks -ne $Row.Ticks -or
      $file.CreationTimeUtc.Ticks -ne $Row.Creation -or (([long]$file.Attributes) -band 0x00441406)) { return $false }
  if ($file.LastWriteTimeUtc -gt [datetime]::UtcNow.AddSeconds(-$Seconds) -or $file.CreationTimeUtc -gt [datetime]::UtcNow.AddSeconds(-$Seconds)) { return $false }
  try {
    $probe=[IO.File]::Open($path,'Open','Read','None')
    $probe.Dispose()
  } catch [IO.IOException] { return $false }
  return $true
}
function Read-CentreMoveJournal([string]$Path) {
  $safe=Assert-PlainPath $Path
  foreach ($line in [IO.File]::ReadLines($safe,[Text.UTF8Encoding]::new($false,$true))) {
    if (!$line.Trim()) { continue }
    try { $row=ConvertFrom-Json -InputObject $line -ErrorAction Stop }
    catch { throw 'Beschadigd verplaatsingsjournaal. Bewaard voor controle.' }
    if ($row -isnot [pscustomobject] -or $row.Event -cnotin @('BackupIntent','MoveIntent','MoveComplete','RollbackIntent','RollbackComplete')) {
      throw 'Onbekende registratie in verplaatsingsjournaal. Bewaard voor controle.'
    }
    $row
  }
}
function Get-CentreRollbackProtection([string]$Data,$Scope,[string[]]$Exclusions) {
  $protected=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
  $folder=Assert-PlainPath $Data
  $prefix=[IO.Path]::GetFullPath($Scope.Destination).TrimEnd('\')+'\'
  foreach ($journal in Get-ChildItem -LiteralPath $folder -File -Filter 'acties-*.jsonl') {
    if ($journal.Name -notmatch '^acties-([a-f0-9]{32})\.jsonl$') { continue }
    $backupFolder=Join-Path $folder ('backups\'+$Matches[1])
    $records=@(Read-CentreMoveJournal $journal.FullName)
    foreach ($rollback in @($records | Where-Object Event -in @('RollbackIntent','RollbackComplete') |
        Group-Object Source,Destination,Hash | ForEach-Object { $_.Group[-1] })) {
      $known=@($records | Where-Object {
        $_.Event -eq 'MoveComplete' -and $_.Source -eq $rollback.Source -and
        $_.Destination -eq $rollback.Destination -and $_.Hash -eq $rollback.Hash
      })
      if ($known.Count -ne 1 -or $rollback.Hash -notmatch '^[a-fA-F0-9]{64}$') {
        throw 'Herstelregistratie is inconsistent. Journaal bewaard voor controle.'
      }
      $source=[IO.Path]::GetFullPath($rollback.Source)
      $destination=[IO.Path]::GetFullPath($rollback.Destination)
      $backup=[IO.Path]::GetFullPath($known[0].Backup)
      if ([IO.Path]::GetDirectoryName($source) -notin $Scope.Sources -or
          !$destination.StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase) -or
          [IO.Path]::GetDirectoryName($backup) -ne $backupFolder -or
          [IO.Path]::GetFileName($source) -ne [IO.Path]::GetFileName($destination)) {
        throw 'Herstelregistratie valt buiten het toegestane bereik. Journaal bewaard voor controle.'
      }
      if ((Test-ManagerExtraExclusion $source $Exclusions) -or
          ($Scope.Destination -eq 'C:\Data' -and $source -match $script:ManagerExclude) -or
          [IO.Path]::GetFileName($source) -match $script:ManagerSensitive -or
          ($script:ManagerBlockedPaths -and $script:ManagerBlockedPaths.Contains($source))) {
        $null=$protected.Add($source)
        continue
      }
      try {
        $source=Assert-PlainPath $source
        if (![IO.File]::Exists($source)) { continue }
        # A pending rollback always holds the path, even if the remaining evidence is ambiguous.
        if ($rollback.Event -eq 'RollbackIntent' -or (Get-CheckedHash $source) -eq $rollback.Hash) {
          $null=$protected.Add($source)
        }
      } catch { $null=$protected.Add($source) }
    }
  }
  return ,$protected
}
function Get-CentreSingleMoveRevision([string]$Source,[long]$Size,[long]$Ticks,[long]$Creation) {
  Get-CentreRuleRevision ([ordered]@{Source=$Source;Size=$Size;Ticks=$Ticks;Creation=$Creation})
}
function Invoke-CentreSingleMove([string]$Data,$Scope,[string]$Source,[string]$Destination,$Expected,[string]$ExpectedRevision) {
  $sourcePath=[IO.Path]::GetFullPath($Source)
  $destinationFolder=[IO.Path]::GetFullPath($Destination).TrimEnd('\')
  $rule=@{Id=[guid]::NewGuid().ToString('N');Titel='Handmatige classificatie';Prioriteit=1;
    Bron=[IO.Path]::GetDirectoryName($sourcePath);Doel=$destinationFolder;
    Naam=[Management.Automation.WildcardPattern]::Escape([IO.Path]::GetFileName($sourcePath))}
  $lock=Open-CentreLock (Join-Path $Data 'bestandsacties.lock')
  try {
    $legacy=Read-MaintenanceConfig (Join-Path $Data 'instellingen.json')
    if ($legacy.Gepauzeerd) { throw 'Automatisering is gepauzeerd.' }
    $active=Get-ManagerActiveProgramSnapshot
    $exclusions=@($legacy.ExtraUitsluitingen)+@($active.Folders)
    Assert-CentreRuleActiveScope $rule $Scope $exclusions
    if ((Get-CentreRollbackProtection $Data $Scope $exclusions).Contains($sourcePath)) {
      throw 'Hersteld bestand of open herstelregistratie. Controleer het journaal.'
    }
    $plan=@(Get-CentreRulePlan @($rule) $Scope $exclusions | Where-Object Source -eq $sourcePath)
    if ($plan.Count -ne 1 -or $plan[0].Conflict) { throw 'Het bronbestand of doel is geblokkeerd.' }
    $row=$plan[0]
    $currentRevision=Get-CentreSingleMoveRevision $row.Source $row.Size $row.Ticks $row.Creation
    if (($ExpectedRevision -and $currentRevision -cne $ExpectedRevision) -or
        (!$ExpectedRevision -and (!$Expected -or $row.Size -ne $Expected.Size -or $row.Ticks -ne $Expected.Ticks -or $row.Creation -ne $Expected.Creation))) {
      throw 'Het bronbestand is gewijzigd. Vernieuw de gegevens.'
    }
    if (!(Test-CentreStableFile $row (Get-CentreSettings $Data).StabielSeconden)) { throw 'Het bestand is nog niet stabiel of is in gebruik.' }
    $batch=[guid]::NewGuid().ToString('N')
    $backup=Assert-PlainPath (Join-Path $Data ('backups\'+$batch))
    $journal=Assert-PlainPath (Join-Path $Data ('acties-'+$batch+'.jsonl'))
    Assert-ManagerWriteCapacity $backup ($row.Size+64KB) 1GB
    [void][IO.Directory]::CreateDirectory($backup)
    Invoke-VerifiedMove $row.Source $row.Destination (Join-Path $backup ([IO.Path]::GetFileName($sourcePath))) $journal $row
    [IO.Path]::GetFileName($journal)
  } finally { $lock.Dispose() }
}
function Invoke-CentreRules([string]$Data,$Scope,$Rules,[string[]]$Exclusions,[int]$StableSeconds,[int]$Retries,[switch]$Manual) {
  $issues=[Collections.Generic.List[object]]::new()
  $protected=Get-CentreRollbackProtection $Data $Scope $Exclusions
  $plan=@(Get-CentreRulePlan $Rules $Scope $Exclusions $issues | Where-Object { !$protected.Contains($_.Source) })
  $validation=Join-Path $Data 'regel-validatie.json'
  $before=(Read-CentreJson $validation).Geblokkeerd
  if ((ConvertTo-Json -InputObject @($before | Where-Object {$_}) -Compress) -cne
      (ConvertTo-Json -InputObject @($issues.ToArray()) -Compress)) {
    Write-CentreJson $validation @{Geblokkeerd=$issues.ToArray()}
    if ($issues.Count) { Add-CentreEvent $Data 'Regels' 'Regel geblokkeerd' "$($issues.Count) ongeldige regelregistraties overgeslagen." -Incident }
  }
  $statePath=Join-Path $Data 'regel-observaties.json'
  $seen=@{}
  $stored=Read-CentreJson $statePath
  foreach ($entry in $stored.Bestanden) { if ($entry.Pad) { $seen[$entry.Pad]=$entry } }
  $stamps=@{}
  $now=[datetimeoffset]::UtcNow
  $duplicates=@{}
  foreach ($group in @($plan | Group-Object Destination | Where-Object Count -gt 1)) { $duplicates[$group.Name]=$true }
  $done=0; $waiting=0; $conflicts=0; $failed=0
  $batchBytes=0L
  $batch=[guid]::NewGuid().ToString('N')
  $backup=Join-Path $Data ('backups\'+$batch)
  $journal=Join-Path $Data ('acties-'+$batch+'.jsonl')
  foreach ($row in $plan) {
    $stamp='{0}:{1}:{2}:{3}:{4}' -f $row.Rule,$row.Size,$row.Ticks,$row.Creation,$row.Destination
    $previous=$seen[$row.Source]
    if ($previous -and $previous.Hersteld -and $previous.Ticks -eq $row.Ticks -and $previous.Size -eq $row.Size) {
      $stamps[$row.Source]=$previous
      continue
    }
    $observation=$previous
    if (!$observation -or $observation.Stamp -ne $stamp) {
      $observation=[pscustomobject]@{Pad=$row.Source;Stamp=$stamp;Sinds=$now.ToString('o');Pogingen=0;Volgende='';Incident=$false}
    }
    if ($Manual) { $observation.Pogingen=0; $observation.Volgende='' }
    $stamps[$row.Source]=$observation
    if ($row.Conflict -or $duplicates.ContainsKey($row.Destination)) {
      $conflicts++
      if (!$observation.Incident) {
        Add-CentreEvent $Data 'Regels' 'Conflict' ("Doel bezet of meerdere kandidaten voor "+$row.Titel) -Incident
        $observation.Incident=$true
      }
      continue
    }
    if ($observation.Pogingen -ge $Retries -or ($observation.Volgende -and [datetimeoffset]::Parse($observation.Volgende) -gt $now)) { $failed++; continue }
    if ($done -ge 25 -or (Test-CentrePaused $Data) -or ($now-[datetimeoffset]::Parse($observation.Sinds)).TotalSeconds -lt $StableSeconds) { $waiting++; continue }
    if ($row.Size -le (1GB-64KB) -and $batchBytes+$row.Size+64KB -gt 1GB) { $waiting++; continue }
    try {
      if (!(Test-CentreStableFile $row $StableSeconds)) { $waiting++; continue }
      $null=Assert-PlainPath $backup
      Assert-ManagerWriteCapacity $backup ($row.Size+64KB) 1GB
      [void][IO.Directory]::CreateDirectory($backup)
      $null=Assert-PlainPath $journal
      $targetBackup=Join-Path $backup ([guid]::NewGuid().ToString('N')+'-'+[IO.Path]::GetFileName($row.Source))
      Invoke-VerifiedMove $row.Source $row.Destination $targetBackup $journal $row
      $stamps.Remove($row.Source)
      $done++
      $batchBytes+=$row.Size+64KB
    } catch {
      $observation.Pogingen++
      $observation.Volgende=$now.AddMinutes(5*$observation.Pogingen).ToString('o')
      if ($observation.Pogingen -eq $Retries) { Add-CentreEvent $Data 'Regels' 'Mislukt' $_.Exception.Message -Incident }
      $failed++
    }
  }
  foreach ($entry in $stored.Bestanden) {
    if ($entry.Hersteld -and !$stamps.ContainsKey($entry.Pad) -and [IO.File]::Exists($entry.Pad)) { $stamps[$entry.Pad]=$entry }
  }
  Write-CentreJson $statePath @{Bestanden=@($stamps.Values)}
  $detail="$done verplaatst, $waiting wacht op stabiliteit, $conflicts conflicten, $failed in foutopvolging."
  if ($issues.Count) { $detail+=" $($issues.Count) ongeldige regelregistraties overgeslagen." }
  if ($done) { $detail+=" Hersteljournaal: $([IO.Path]::GetFileName($journal))." }
  [pscustomobject]@{Detail=$detail;Wacht=($waiting -gt 0);Incident=($conflicts -gt 0 -or $failed -gt 0 -or $issues.Count -gt 0)}
}
function Test-CentreRestoredFile([string]$Data,[string]$Path,[long]$Ticks,[long]$Size) {
  $saved=Read-CentreJson (Join-Path $Data 'regel-observaties.json')
  return (@($saved.Bestanden | Where-Object { $_.Hersteld -and $_.Pad -eq $Path -and $_.Ticks -eq $Ticks -and $_.Size -eq $Size }).Count -gt 0)
}
function Add-CentreRestoredFile([string]$Data,[string]$Path) {
  $index=Join-Path $Data 'regel-observaties.json'
  $saved=Read-CentreJson $index
  $file=Get-Item -LiteralPath (Assert-PlainPath $Path) -Force -ErrorAction Stop
  if (@($saved.Bestanden | Where-Object { $_.Hersteld -and $_.Pad -eq $Path -and $_.Ticks -eq $file.LastWriteTimeUtc.Ticks -and $_.Size -eq $file.Length }).Count) { return }
  $item=@{Pad=$Path;Hersteld=$true;Ticks=$file.LastWriteTimeUtc.Ticks;Size=$file.Length}
  Write-CentreJson $index @{Bestanden=@($saved.Bestanden | Where-Object Pad -ne $Path)+@($item)}
}

