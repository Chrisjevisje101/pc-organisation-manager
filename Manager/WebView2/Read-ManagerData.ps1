#requires -Version 5.1
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
$root = Split-Path $PSScriptRoot
$data = Join-Path $root 'Gegevens'
$now = [DateTimeOffset]::UtcNow
$taskNames = @('Organiseren','Regels','Duplicaten','Rapport','OneDrive','Integriteit','Zelfcontrole','OpslagArchief','Hashes')
$windowsTasks = @('PC Organisation Manager - Automation Centre','PC Organisation Manager - Maandrapport')
Import-Module -Name (Join-Path $PSHOME 'Modules\Microsoft.PowerShell.Utility\Microsoft.PowerShell.Utility.psd1') -ErrorAction Stop
. (Join-Path $root 'Modules\VeiligeActies.ps1')
foreach ($module in 'Beleid','Automatisering','Centrum','Regels','Scannen','OneDriveProfiel','Diagnostiek') {
    . (Assert-PlainPath (Join-Path $root "Modules\$module.ps1"))
}
Assert-ManagerPolicy

function Stamp($value) {
    if ($value -is [DateTimeOffset]) { return $value.ToString('o') }
    if ($value -is [DateTime] -and $value.Year -gt 1900) { return ([DateTimeOffset]$value).ToString('o') }
    $parsed = [DateTimeOffset]::MinValue
    if ($value -and [DateTimeOffset]::TryParse([string]$value, [Globalization.CultureInfo]::InvariantCulture,
            [Globalization.DateTimeStyles]::AssumeLocal, [ref]$parsed) -and $parsed.Year -gt 1900) { return $parsed.ToString('o') }
    return $null
}
function Text($value) {
    if ($null -ne $value -and $value -is [string] -and $value.Trim()) {
        $clean = $value -replace '[\p{Cc}\p{Cf}]', ' '
        $clean.Substring(0,[Math]::Min(320,$clean.Length))
    }
}
function Choice($value, [string[]]$allowed) {
    if ($value -is [string] -and $value -cin $allowed) { $value }
}
function CountValue($value) {
    if (($value -is [int] -or $value -is [long]) -and $value -ge 0 -and $value -le 9007199254740991) { $value }
}
function BoolValue($value) { if ($value -is [bool]) { $value } }
function Section([string]$status, $stamp = $null, [object[]]$rows = @()) {
    foreach ($row in $rows) {
        for ($i = 0; $i -lt $row.Count; $i++) {
            if ($null -eq $row[$i]) { $row[$i] = $null }
        }
    }
    @{ status=$status; sampledAt=(Stamp $stamp); rows=$rows }
}
function Age($stamp, [double]$minutes) {
    $time = Stamp $stamp
    if (!$time -or [DateTimeOffset]::Parse($time) -gt $now.AddMinutes(2)) { return 'unconfirmed' }
    if ([DateTimeOffset]::Parse($time) -lt $now.AddMinutes(-$minutes)) { return 'stale' }
    'recorded'
}
function Get-PlainFile([string]$path) {
    $safe = Assert-PlainPath $path
    try { $item = Get-Item -LiteralPath $safe -Force }
    catch [System.Management.Automation.ItemNotFoundException] { return }
    if ($item.PSIsContainer -or ([long]$item.Attributes -band 0x00441400)) { throw 'Geen lokaal bronbestand.' }
    $item
}
function Read-Bytes($item, [int]$limit, [switch]$tail) {
    $path = Assert-PlainPath $item.FullName
    $stream = [IO.File]::Open($path,'Open','Read',([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete))
    try {
        $length = $stream.Length
        if ($length -gt $limit -and !$tail) { throw 'Bron is te groot.' }
        $offset = [Math]::Max(0, $length - $limit)
        $stream.Position = $offset
        $bytes = New-Object byte[] ([int]($length - $offset))
        $read = 0
        while ($read -lt $bytes.Length) {
            $size = $stream.Read($bytes, $read, $bytes.Length - $read)
            if (!$size) { throw 'Bron is tijdens lezen ingekort.' }
            $read += $size
        }
        if ($offset) {
            $start = [Array]::IndexOf($bytes, [byte]10)
            if ($start -lt 0) { throw 'Geen volledige journaalregel.' }
            return [Text.UTF8Encoding]::new($false,$true).GetString($bytes,$start+1,$bytes.Length-$start-1)
        }
        [Text.UTF8Encoding]::new($false,$true).GetString($bytes).TrimStart([char]0xfeff)
    } finally { $stream.Dispose() }
}
function Read-Json([string]$name, [int]$limit = 131072, [switch]$array) {
    try {
        $file = Get-PlainFile (Join-Path $data $name)
        if (!$file) { return @{status='missing'} }
        $raw = Read-Bytes $file $limit
        if (!$array -and !$raw.TrimStart().StartsWith('{')) { throw 'Object verwacht.' }
        if ($array -and !$raw.TrimStart().StartsWith('[')) { throw 'Lijst verwacht.' }
        $value = $raw | ConvertFrom-Json
        @{status='recorded'; stamp=$file.LastWriteTimeUtc; value=$value}
    } catch { @{status='error'} }
}
function Read-Journal([string]$name, [int]$limit = 65536) {
    try {
        $file = Get-PlainFile (Join-Path $data $name)
        if (!$file) { return @{status='missing'; items=@()} }
        $items = [Collections.Generic.List[object]]::new()
        $partial = $file.Length -gt $limit
        foreach ($line in (Read-Bytes $file $limit -tail) -split '\r?\n') {
            if (!$line.Trim()) { continue }
            try {
                if (!$line.TrimStart().StartsWith('{') -or $line.Length -gt 8192) { throw 'Ongeldige journaalregel.' }
                $items.Add(($line | ConvertFrom-Json))
            } catch { $partial = $true }
        }
        @{status=$(if ($partial) {'partial'} else {'recorded'}); stamp=$file.LastWriteTimeUtc; items=$items.ToArray()}
    } catch { @{status='error'; items=@()} }
}
function Read-Legacy {
    $source = Read-Json 'instellingen.json'
    if ($source.status -eq 'recorded') {
        try {
            $config = $source.value
            foreach ($key in 'RapportIntervalDagen','DuplicaatIntervalDagen','OrganiseerIntervalDagen') {
                if ((CountValue $config.$key) -notin (1..365)) { throw 'Ongeldig interval.' }
            }
            foreach ($key in 'Gepauzeerd','AutomatischeDuplicaatScan','AutomatischMedia') {
                if ($config.$key -isnot [bool]) { throw 'Ongeldige schakelaar.' }
            }
            foreach ($path in @($config.ExtraUitsluitingen | Where-Object { $null -ne $_ })) {
                if ($path -isnot [string] -or $path -notmatch '^[A-Za-z]:\\') { throw 'Ongeldig uitsluitingspad.' }
            }
        } catch { return @{status='error'} }
    }
    $source
}
function Read-Centre {
    $source = Read-Json 'centrum.json'
    if ($source.status -notin @('recorded','missing')) { return $source }
    try {
        $value = Get-CentreSettings $data
        foreach ($key in 'Watcher','Stil','AccuUitstellen','Meldingen','Rapport','CloudBackup') {
            if ($value[$key] -isnot [bool]) { throw 'Ongeldige schakelaar.' }
        }
        foreach ($key in 'VangnetMinuten','StabielSeconden','Retries','CpuGrens','BackupDagen','IntegriteitDagen','GezondheidMinuten','MinimumVrijMiB') {
            if ($null -eq (CountValue $value[$key]) -or $value[$key] -lt 1 -or $value[$key] -gt 1048576) { throw 'Ongeldige waarde.' }
        }
        $source.value = $value
        $source
    } catch { @{status='error'} }
}
function Read-Profile {
    $profile = Read-Json 'profiel.json'
    if ($profile.status -eq 'recorded' -and $profile.value -is [pscustomobject] -and @($profile.value.PSObject.Properties).Count -eq 0) {
        return @{status='missing';value=(Get-CentreProfile $data)}
    }
    if ($profile.status -eq 'recorded' -and !(Choice $profile.value.Modus @('Online','Offline'))) { return @{status='error'} }
    if ($profile.status -eq 'missing') { $profile.value = Get-CentreProfile $data }
    $profile
}
function Get-Automation($legacy, $centre, $profile) {
    $state = Read-Json 'centrum-status.json'
    $old = Read-Json 'onderhoud-status.json'
    $heartbeat = Read-Json 'watcher-status.json'
    $heartbeatTime = Stamp $heartbeat.value.Tijd
    $beat = if ($heartbeat.status -eq 'recorded') { Age $heartbeatTime 3 } else { $heartbeat.status }
    $defs = if ($legacy.value -and $centre.value) { Get-CentreTaskDefinitions $legacy.value $centre.value }
    $queueCount = 0
    $queueUnknown = $false
    $tasks = @(
        foreach ($name in $taskNames) {
            $queued = $null
            try { $queued = $null -ne (Get-PlainFile (Join-Path $data "wachtrij\$name.json")) } catch { $queueUnknown = $true }
            if ($queued) { $queueCount++ }
            $entry = $state.value.$name
            $last = Stamp $entry.Laatste
            $success = Stamp $entry.Geslaagd
            if (!$entry -and $old.value.$name) { $last = $success = Stamp $old.value.$name }
            $next = Stamp $entry.Volgende
            if (!$next -and $success -and $defs -and $defs[$name].Enabled) {
                $next = ([DateTimeOffset]::Parse($success)).AddMinutes($defs[$name].Minutes).ToString('o')
            }
            $status = Text $entry.Status
            if ($legacy.value.Gepauzeerd -eq $true) { $status = 'Gepauzeerd' }
            elseif ($name -in @('OneDrive','Integriteit') -and $profile.value.Modus -eq 'Offline') { $status = 'Offline' }
            elseif ($queued -and $status -notin @('Bezig','Uitgesteld','Mislukt','Wacht op toestemming','Onbekend')) { $status = 'In wachtrij' }
            elseif (!$queued -and $defs -and !$defs[$name].Enabled -and !$entry.Laatste) { $status = 'Uit'; $next = $null }
            ,@($name,$status,$last,$success,$next)
        }
    )
    $queue = if (!$queueUnknown) { $queueCount }
    $automation = Section $beat $heartbeatTime (,@((BoolValue $legacy.value.Gepauzeerd),$queue,(CountValue $heartbeat.value.Bronnen)))
    $taskStatus = if ($state.status -eq 'error' -or $old.status -eq 'error' -or $queueUnknown -or $legacy.status -ne 'recorded') {'partial'}
                  elseif ($state.status -eq 'missing' -and $old.status -eq 'missing') {'missing'}
                  else {'recorded'}
    @($automation, (Section $taskStatus $state.stamp $tasks))
}
function Get-Scheduler {
    $rows = @(
        foreach ($name in $windowsTasks) {
            try {
                $task = Get-ScheduledTask -TaskName $name -TaskPath '\' -ErrorAction Stop
                $info = $task | Get-ScheduledTaskInfo -ErrorAction Stop
                ,@($name,[string]$task.State,(Stamp $info.LastRunTime),(Stamp $info.NextRunTime),([long]$info.LastTaskResult))
            } catch { ,@($name,$null,$null,$null,$null) }
        }
    )
    $state = if (@($rows | Where-Object { $null -eq $_[1] }).Count) {'partial'} else {'current'}
    Section $state $now $rows
}
function Get-Telemetry {
    $cpu = $total = $free = $null
    try { $cpu = [Math]::Round((Get-ManagerCpuLoad), 1); if ($cpu -lt 0 -or $cpu -gt 100) { $cpu = $null } } catch {}
    try {
        Initialize-ManagerTelemetry
        $memory = New-Object 'ManagerTelemetry+MemoryStatus'
        $memory.Length = [Runtime.InteropServices.Marshal]::SizeOf($memory)
        if ([ManagerTelemetry]::GlobalMemoryStatusEx([ref]$memory) -and $memory.TotalPhysical -ge $memory.AvailablePhysical -and $memory.TotalPhysical -gt 0) {
            $total = [long]$memory.TotalPhysical
            $free = [long]$memory.AvailablePhysical
        }
    } catch {}
    $diskRows = @(
        foreach ($disk in [IO.DriveInfo]::GetDrives()) {
            try {
                if ($disk.DriveType -eq 'Fixed' -and $disk.IsReady -and $disk.TotalSize -gt 0) {
                    ,@($disk.Name,$disk.AvailableFreeSpace,$disk.TotalSize)
                }
            } catch {}
        }
    )
    $usage = $null
    try {
        $diskMetric = Get-CimInstance -ClassName Win32_PerfFormattedData_PerfDisk_PhysicalDisk -Filter "Name='_Total'" -OperationTimeoutSec 3
        if ($null -ne $diskMetric.PercentIdleTime) { $usage = [Math]::Max(0,100-[int]$diskMetric.PercentIdleTime) }
    } catch {}
    $telemetryStatus = if ($null -eq $cpu -or $null -eq $total -or $null -eq $usage) {'partial'} else {'current'}
    @((Section $telemetryStatus ([DateTimeOffset]::UtcNow) (,@($cpu,$total,$free,$usage))),
      (Section $(if ($diskRows.Count) {'current'} else {'missing'}) $now $diskRows))
}
function Get-Sync($backup) {
    $b = $backup.value
    $status = if ($backup.status -eq 'recorded') { Age $b.SyncGecontroleerd 1440 } else { $backup.status }
    Section $status $b.SyncGecontroleerd (,@((CountValue $b.SyncAantal),(CountValue $b.SyncTotaal),(CountValue $b.SyncOnbevestigd),
        (CountValue $b.SyncFouten),(CountValue $b.SyncVerwacht),(CountValue $b.SyncOntbrekend)))
}
function Get-Cloud($profile, [switch]$PolicyEvidence) {
    $change = Read-Json 'onedrive-laatste-wijziging.json'
    $processes = $run = $null
    try { $processes = @(Get-CentreOneDriveProcesses).Count } catch {}
    try { $run = (Get-CentreOneDriveRun).Aanwezig } catch {}
    $mode = Choice $profile.value.Modus @('Online','Offline')
    $windows = Choice $profile.value.Windows @('Niet toegepast','Wijziging bezig','Gecontroleerd','Toegepast','Onbevestigd')
    $changeState = if ($change.status -eq 'recorded') { if ($change.value.Fout) {'Fout geregistreerd'} else {'Afgerond'} }
    (Section $profile.status $profile.value.Tijd (,@($mode,$windows,$processes,$run,(Stamp $change.value.Tijd),$changeState,(BoolValue $profile.value.Proef))))
    Get-Sync (Read-Json 'onedrive-status.json')
    if (!$PolicyEvidence) { return }
    $effectief=Get-CentreWindowsProfileEvidence
    $policyStatus=if ($effectief.Firewall -eq 'Onbekend' -or $effectief.Opstarttaak -eq 'Onbekend') {'partial'}
                  elseif ($effectief.Firewall -in @('Blokkade voor bekende paden bevestigd','Geen Manager-regels voor bekende paden')) {'current'}
                  else {'unconfirmed'}
    Section $policyStatus $effectief.Gecontroleerd (,@((Text $effectief.Firewall),(Text $effectief.Opstarttaak),(Stamp $effectief.Gecontroleerd),(Text $effectief.Bereik)))
    $released=$false
    try {
        $helper=Join-Path $root 'Profielhelper'
        if (!(Get-PlainFile (Join-Path $helper 'Start-Profielaanvraag.ps1'))) { throw 'Geen profielbediening.' }
        . (Assert-PlainPath (Join-Path $helper 'Protocol.ps1'))
        Assert-ProfileOperationalRelease
        $released=$true
    } catch { Write-Verbose 'De operationele profielvrijgave kon niet worden bevestigd.' }
    $restoration=Read-Json 'onedrive-manager-profielherstel.json'
    $canChange=$released -and $profile.status -in @('missing','recorded') -and $windows -notin @('Wijziging bezig','Onbevestigd')
    Section 'current' $now (,@($released,($released -and $restoration.status -eq 'recorded'),$canChange))
}
function Get-History([string]$file) {
    $journal = Read-Journal $file
    $rows = @(
        foreach ($entry in ($journal.items | Select-Object -Last 150)) {
            $task = Choice $entry.Taak ($taskNames + @('Watcher','Taakplanner','Automation Centre','Onderhoud'))
            $status = Text $entry.Status
            # Free-form diagnostic messages can contain personal paths. Keep only the known static messages.
            $note = Choice $entry.Melding @('Uitvoering gestart.','Taak afgerond.','Geen wijzigingen.','Geen regels ingesteld.','Geen aanvragen.','Geen goedgekeurde regels ingeschakeld.','Voltooid.','Scan bevat waarschuwingen. Bekijk het scanrapport.','OneDrive-synchronisatie is langer dan twee dagen onbevestigd.','Start OneDrive onder het gewone Windows-account.','Bevestig de actuele vrije OneDrive-ruimte in het dashboard.')
            ,@((Stamp $entry.Tijd),$task,$status,$note)
        }
    )
    [Array]::Reverse($rows)
    Section $journal.status $journal.stamp $rows
}
function Get-FileList([string]$directory, [string]$filter, [string]$namePattern) {
    $path = Assert-PlainPath $directory
    if (!(Test-Path -LiteralPath $path -PathType Container)) { return }
    Get-ChildItem -LiteralPath $path -Filter $filter -File -ErrorAction Stop |
        Where-Object { $_.Name -cmatch $namePattern -and !([long]$_.Attributes -band 0x00441400) } |
        Sort-Object LastWriteTimeUtc -Descending
}
function Get-ReportList {
    try {
        $files = @(Get-FileList (Join-Path $root 'Rapporten') '*.txt' '^(Onderhoud-\d{8}-\d{6}-[a-f0-9]{8}|OneDrive-overgeslagen-\d{8})\.txt$' | Select-Object -First 151)
        $rows = @(foreach ($file in ($files | Select-Object -First 150)) { ,@($file.Name,(Stamp $file.LastWriteTimeUtc),(CountValue $file.Length)) })
        Section $(if ($files.Count -gt 150) {'partial'} else {'recorded'}) $now $rows
    } catch { Section 'error' }
}
function Get-ScanReport([string]$mode) {
    $pattern = if ($mode -eq 'Duplicaten') {'^((?:resultaat|automatische-duplicaten)-[a-f0-9]{32}|duplicaten(?:-[a-zA-Z0-9-]+)?)\.txt$'}
               else {'^(resultaat-[a-f0-9]{32}|opslag(?:-[a-zA-Z0-9-]+)?)\.txt$'}
    try {
        foreach ($file in (Get-FileList $data '*.txt' $pattern | Select-Object -First 35)) {
            # Only the report header contains the counters used here.
            $safe = Assert-PlainPath $file.FullName
            $stream = [IO.File]::Open($safe,'Open','Read',([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete))
            try {
                $buffer = New-Object byte[] 4096
                $count = $stream.Read($buffer,0,$buffer.Length)
                $lines = [Text.Encoding]::UTF8.GetString($buffer,0,$count) -split '\r?\n'
            } finally { $stream.Dispose() }
            if ($lines[0].TrimStart([char]0xfeff) -notmatch ('^PC Organisation Manager .+ ' + $mode + '$')) { continue }
            if ($mode -eq 'OpslagArchief') { return (Section 'recorded' $file.LastWriteTimeUtc (,@($file.Name,(Stamp $file.LastWriteTimeUtc)))) }
            $summary = $lines | Where-Object { $_ -match '^Bestanden: (\d+); kandidaten met gelijke grootte: (\d+); hashfouten: (\d+); niet-toegankelijke mappen: (\d+); groepen: (\d+)$' } | Select-Object -First 1
            if ($summary -match '^Bestanden: (\d+); kandidaten met gelijke grootte: (\d+); hashfouten: (\d+); niet-toegankelijke mappen: (\d+); groepen: (\d+)$') {
                $row = @([long]$Matches[1],[long]$Matches[5],[long]$Matches[3],[long]$Matches[4])
                return (Section (Age $file.LastWriteTimeUtc 10080) $file.LastWriteTimeUtc (,$row))
            }
        }
        Section 'missing'
    } catch { Section 'error' }
}
function Get-Privacy($legacy) {
    if ($legacy.status -ne 'recorded') { throw 'Privacy-instellingen ontbreken.' }
    foreach ($path in @(
        (Join-Path (Split-Path $root) 'Migratie\Uitgesloten-authenticatie-hashes-v2.json'),
        (Join-Path $data 'bekende-privacy-paden.json'),
        (Join-Path $data 'aanvullende-privacy-paden.jsonl')
    )) {
        $file = Get-PlainFile $path
        if ($file -and $file.Length -gt 4194304) { throw 'Privacyregistratie is te groot.' }
    }
    Initialize-ManagerPrivacy $root
    @($legacy.value.ExtraUitsluitingen) + @((Get-ManagerActiveProgramSnapshot).Folders)
}
function Get-RuleSections($legacy, [switch]$candidates,[switch]$manage) {
    $rules = Read-Json 'regels.json'
    $validatie = Read-Json 'regel-validatie.json'
    if ($candidates) {
        if ($rules.status -eq 'error') { return (Section 'error') }
        try {
            $exclusions = @(Get-Privacy $legacy | Where-Object { $_ })
            $scope = Get-CentreRuleScope
            $matches = @(Get-CentreRulePlan @($rules.value.Regels | Where-Object { $_.Aan -and $_.Goedgekeurd }) $scope $exclusions | Select-Object -First 401)
            $matched = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            $rows = [Collections.Generic.List[object]]::new()
            $partial = $matches.Count -gt 400
            foreach ($match in ($matches | Select-Object -First 400)) {
                $source = if ([IO.Path]::GetDirectoryName($match.Source) -ieq $scope.Sources[0]) {'Downloads'} else {'Inbox'}
                $null = $matched.Add($match.Source)
                $fields=@((Text ([IO.Path]::GetFileName($match.Source))),$source,(CountValue $match.Size),(Text $match.Titel),
                    $(if ($match.Conflict) {'Doelconflict'} else {'Match op metadata'}))
                if ($Manage) { $fields+=@(Get-CentreSingleMoveRevision $match.Source $match.Size $match.Ticks $match.Creation) }
                $rows.Add($fields)
            }
            foreach ($base in $scope.Sources) {
                if ($rows.Count -ge 400) { $partial = $true; break }
                if (Test-ManagerExtraExclusion $base $exclusions) { continue }
                try {
                    $source = if ($base -ieq $scope.Sources[0]) {'Downloads'} else {'Inbox'}
                    $safe = Assert-PlainPath $base
                    foreach ($path in [IO.Directory]::EnumerateFiles($safe)) {
                        if ($rows.Count -ge 400) { $partial = $true; break }
                        if ($matched.Contains($path)) { continue }
                        $meta = Get-Item -LiteralPath $path -Force
                        if (!(Test-CentreFileMetadata $meta $scope $exclusions)) { continue }
                        $category = switch -Regex ($meta.Extension) {
                            '^\.(jpg|jpeg|png|gif|webp)$' {'Afbeeldingen';break}
                            '^\.(mp4|mov|mkv|avi)$' {'Video';break}
                            '^\.(mp3|wav|m4a)$' {'Audio';break}
                            '^\.(pdf|docx|xlsx|pptx|txt)$' {'Documenten';break}
                        }
                        if ($category) {
                            $fields=@((Text $meta.Name),$source,(CountValue $meta.Length),$category,'Handmatig beoordelen')
                            if ($Manage) { $fields+=@(Get-CentreSingleMoveRevision $meta.FullName $meta.Length $meta.LastWriteTimeUtc.Ticks $meta.CreationTimeUtc.Ticks) }
                            $rows.Add($fields)
                        }
                    }
                } catch { $partial = $true }
            }
            return (Section $(if ($partial) {'partial'} else {'current'}) $now $rows.ToArray())
        } catch { return (Section 'error') }
    }
    $rows = @(
        foreach ($rule in ($rules.value.Regels | Select-Object -First 400)) {
            $scope = Get-CentreRuleScope
            $from = if ($rule.Bron -ieq $scope.Sources[0]) {'Downloads'} elseif ($rule.Bron -ieq $scope.Sources[1]) {'Inbox'}
            $status = if (!$rule.Goedgekeurd) {'Concept'} elseif ($rule.Aan) {'Goedgekeurd · aan'} else {'Goedgekeurd · uit'}
            try {
                Assert-CentreRule $rule $scope
                if ($rule.Id -in @($validatie.value.Geblokkeerd | ForEach-Object Id)) { $status = 'Controle vereist' }
            } catch { $status = 'Controle vereist' }
            $pattern = (@($rule.Extensies) + @($rule.Naam) | Where-Object { $_ }) -join ', '
            $target = if ($status -ne 'Controle vereist' -and $rule.Doel -notmatch $script:ManagerExclude) { Text ($rule.Doel.Substring($scope.Destination.Length).TrimStart('\')) }
            $fields=@((Text $rule.Titel),$from,(Text $pattern),$target,(CountValue $rule.Prioriteit),$status)
            if ($manage) {
                $summary=if ($rule.Id -is [string] -and $rule.Id -cmatch '^[a-f0-9]{32}$' -and ($rule.Aan -or $status -ne 'Controle vereist')) {
                    if ($rule.Aan -and $status -eq 'Controle vereist') { "Regel $($rule.Id) · controle vereist" }
                    else { Get-CentreRuleConfirmation $rule $scope }
                }
                $fields+=@($(if ($summary) {$rule.Id}),$(if ($summary) {Get-CentreRuleRevision $rule}),$summary,[bool]$rule.Aan)
            }
            ,$fields
        }
    )
    $status = if (@($rules.value.Regels).Count -gt 400) {'partial'} else {$rules.status}
    @((Section $status $rules.stamp $rows),(Get-ScanReport 'OpslagArchief'))
}
function Get-MediaReviewSection($legacy) {
    if (!$legacy.value) { return @((Section 'error'),(Section 'error')) }
    try {
        . (Assert-PlainPath (Join-Path $root 'Modules\Organiseren.ps1'))
        $null=@(Get-Privacy $legacy)
        $scope=Get-CentreRuleScope
        $review=Get-CentreMediaReview @(Get-CentreMediaPlan $data $scope $legacy.value)
        $status=if ($review.Revision -or !$review.Items.Count) {'current'} else {'partial'}
        $rows=@(foreach ($item in ($review.Items | Select-Object -First 100)) {
            $source=if ([IO.Path]::GetDirectoryName($item.Source) -ieq $scope.Sources[0]) {'Downloads'} else {'Inbox'}
            ,@((Text ([IO.Path]::GetFileName($item.Source))),$source,(CountValue $item.Size))
        })
        @((Section $status $now (,@($review.Items.Count,$review.Conflicts,$review.Revision))),(Section $status $now $rows))
    } catch { @((Section 'error'),(Section 'error')) }
}
function Get-DuplicateGroups($legacy) {
    $cache = Read-Json 'duplicaten-cache.json' 8388608 -array
    if ($cache.status -ne 'recorded') { return (Section $cache.status) }
    try {
        $exclusions = @(Get-Privacy $legacy | Where-Object { $_ })
        $groups = @{}
        foreach ($item in $cache.value) {
            $path = $item.Path
            $digest = $item.Hash
            if ($path -isnot [string] -or $path -notmatch '^[A-Za-z]:\\' -or
                $digest -isnot [string] -or $digest -notmatch '^[0-9a-f]{64}$' -or (CountValue $item.Size) -le 0) { continue }
            $name = [IO.Path]::GetFileName($path)
            if ($path -match $script:ManagerExclude -or $name -match $script:ManagerSensitive -or
                $script:ManagerBlockedPaths.Contains($path) -or $script:ManagerBlockedHashes.Contains($digest) -or
                (Test-ManagerExtraExclusion $path $exclusions)) { continue }
            $key = "$digest/$($item.Size)"
            if (!$groups.ContainsKey($key)) { $groups[$key] = @{Name=(Text $name); Bytes=$item.Size; Count=0} }
            $groups[$key].Count++
        }
        $ranked = @($groups.Values | Where-Object Count -gt 1 | Sort-Object -Property @{Expression={($_.Count-1)*$_.Bytes};Descending=$true}, Name)
        $rows = @(foreach ($group in ($ranked | Select-Object -First 400)) {
            ,@($group.Name,$group.Count,$group.Bytes,(CountValue ([long](($group.Count-1)*$group.Bytes))),'Cachematch')
        })
        Section $(if ($ranked.Count -gt 400) {'partial'} else {Age $cache.stamp 10080}) $cache.stamp $rows
    } catch { Section 'error' }
}
function Get-BackupEvidence([switch]$Manage,[switch]$VersionControls) {
    $journal = Read-Journal 'onedrive-backup.jsonl' 524288
    $versions = @{}
    $restoreRows = [Collections.Generic.List[object]]::new()
    foreach ($entry in $journal.items) {
        $id = $entry.Hash
        $time = Stamp $entry.Time
        if (!$time -or $id -isnot [string] -or $id -notmatch '^[0-9a-f]{64}$') { continue }
        if ($entry.Event -in @('BackupComplete','BackupReference')) {
            $versions[$id] = if ($VersionControls) { [pscustomobject]@{Time=$time;Ref=[IO.Path]::GetFileName($entry.Reference)} } else { $time }
        }
        if ($entry.Event -eq 'RestoreComplete') { $restoreRows.Add(@($time,'Versieherstel geregistreerd','Lokaal journaal')) }
    }
    $latest = @($versions.GetEnumerator() | Sort-Object { if ($VersionControls) {$_.Value.Time} else {$_.Value} } -Descending | Select-Object -First 151)
    $versionRows = @(
        foreach ($entry in ($latest | Select-Object -First 150)) {
            # Session-neutral display identifier, exposing neither full paths nor the complete hash.
            if ($VersionControls) {
                $ref=if ($entry.Value.Ref -cmatch '^[a-f0-9]{64}-[a-f0-9]{64}\.json$' -and $entry.Value.Ref.Substring(65,64) -ieq $entry.Key) {$entry.Value.Ref}
                ,@($entry.Key.Substring(0,12),$entry.Value.Time,'Journaalvermelding','Actuele herstelbaarheid onbevestigd',$ref)
            } else { ,@($entry.Key.Substring(0,12),$entry.Value,'Journaalvermelding','Actuele herstelbaarheid onbevestigd') }
        }
    )
    $batchRows = @(
        foreach ($row in ($restoreRows | Select-Object -Last 25)) {
            if ($Manage) { ,($row+@($null,$null)) } else { ,$row }
        }
        foreach ($batch in (Get-FileList $data '*.jsonl' '^acties-[a-fA-F0-9-]+\.jsonl$' | Select-Object -First 25)) {
            $fields=@((Stamp $batch.LastWriteTimeUtc),'Indelingsjournaal aanwezig','Herstelstatus onbevestigd')
            if ($Manage) {
                $id=$revision=$null
                if ($batch.Name -cmatch '^acties-([a-f0-9]{32})\.jsonl$' -and $batch.Length -le 262144) {
                    $candidate=$Matches[1]
                    try {
                        $revision=(Get-CheckedHash $batch.FullName).ToLowerInvariant()
                        $id=$candidate
                    } catch { $revision=$null }
                }
                $fields+=@($id,$revision)
            }
            ,$fields
        }
    )
    $status = if ($latest.Count -gt 150) {'partial'} else {$journal.status}
    @((Section $status $journal.stamp $versionRows),
      (Section $(if ($batchRows.Count) {'recorded'} else {'missing'}) $journal.stamp $batchRows))
}
function Get-BackupSections([switch]$Manage,[switch]$CloudControls,[switch]$VersionControls) {
    $backup = Read-Json 'onedrive-status.json'
    $integrity = Read-Json 'herstel-status.json'
    $detail = $null
    if ($integrity.value.Details -match '^\d+ herstelverwijzingen, \d+ unieke versies, \d+ niet lokaal verifieerbaar\.$') {
        $detail = Text $integrity.value.Details
    }
    $evidence = try { @(Get-BackupEvidence -Manage:$Manage -VersionControls:$VersionControls) } catch { @((Section 'error'),(Section 'error')) }
    @(
        (Section $(if ($backup.status -eq 'recorded') {Age $backup.value.Tijd 10080} else {$backup.status}) $backup.value.Tijd `
            (,@((CountValue $backup.value.Bestanden),(CountValue $backup.value.Overgeslagen),(CountValue $backup.value.OpslagBytes))))
        (Get-Sync $backup)
        (Section $(if ($integrity.status -eq 'recorded') {Age $integrity.value.Tijd 43200} else {$integrity.status}) $integrity.value.Tijd `
            (,@((CountValue $integrity.value.Problemen),$detail)))
        $evidence[0]
        $evidence[1]
        Get-ExternalDisk
        if ($CloudControls) {
            $profile=Read-Profile
            $approval=Read-Json 'OneDrive-goedkeuring.json'
            $online=$profile.value.Modus -eq 'Online' -and !$profile.value.Proef
            Section $profile.status $profile.stamp (,@($online,($approval.value.PersoonlijkeKopieActief -eq $true)))
        }
        if ($VersionControls) {
            $practice=Read-Json 'cloud-praktijkbewijs.json'
            $verified=$practice.value.Versies -eq 2 -and $practice.value.Verwijzingen -eq 2 -and $practice.value.ArchiefSha256 -match '^[A-Fa-f0-9]{64}$'
            Section $practice.status $practice.value.Tijd (,@($verified))
        }
    )
}
function Get-ExternalDisk {
    $centre = Read-Centre
    if (!$centre.value) { return (Section $centre.status) }
    $label = $centre.value.ExternVolume
    if ($label -isnot [string]) { return (Section 'error') }
    if (!$label) { return (Section 'missing' $centre.stamp (,@($false,$null))) }
    $visible = $false
    $partial = $false
    foreach ($volume in [IO.DriveInfo]::GetDrives()) {
        try {
            if ($volume.DriveType -in @('Fixed','Removable') -and $volume.IsReady -and $volume.VolumeLabel -ieq $label) { $visible = $true }
        } catch { $partial = $true }
    }
    if (!$visible -and $partial) { $visible = $null }
    Section $(if ($partial) {'partial'} else {'current'}) $now (,@($true,$visible))
}
function Get-DeviceDiagnostics {
    $rows = [Collections.Generic.List[object]]::new()
    try {
        foreach ($disk in (Get-PhysicalDisk -ErrorAction Stop | Select-Object -First 25)) {
            $rows.Add(@('Schijfgezondheid',(Text $disk.FriendlyName),(Text ([string]$disk.HealthStatus))))
        }
    } catch { $rows.Add(@('Schijfgezondheid','Windows Storage',$null)) }
    try {
        $smart = @(Get-CimInstance -Namespace root\wmi -ClassName MSStorageDriver_FailurePredictStatus -OperationTimeoutSec 3)
        foreach ($drive in $smart) { $rows.Add(@('SMART','Voorspellingswaarschuwing',(BoolValue $drive.PredictFailure))) }
        if (!$smart.Count) { $rows.Add(@('SMART','Windows WMI',$null)) }
    } catch { $rows.Add(@('SMART','Windows WMI',$null)) }
    try {
        $zones = @(Get-CimInstance -Namespace root\wmi -ClassName MSAcpi_ThermalZoneTemperature -OperationTimeoutSec 3)
        foreach ($zone in $zones) { $rows.Add(@('Temperatuurzone','Windows WMI',[Math]::Round(($zone.CurrentTemperature / 10 - 273.15),1))) }
        if (!$zones.Count) { $rows.Add(@('Temperatuurzone','Windows WMI',$null)) }
    } catch { $rows.Add(@('Temperatuurzone','Windows WMI',$null)) }
    Section $(if (!$rows.Count -or @($rows | Where-Object { $null -eq $_[2] }).Count) {'partial'} else {'current'}) $now $rows.ToArray()
}
function Get-Settings($legacy, $centre) {
    $oldRows = @(
        foreach ($key in 'Gepauzeerd','RapportIntervalDagen','DuplicaatIntervalDagen','AutomatischeDuplicaatScan','AutomatischMedia','OrganiseerIntervalDagen') {
            ,@($key,$legacy.value.$key,'Gegevens/instellingen.json')
        }
        ,@('ExtraUitsluitingen',$(if ($legacy.value) {@($legacy.value.ExtraUitsluitingen | Where-Object { $_ }).Count}),'Aantal ingestelde paden')
    )
    $centreRows = @(
        foreach ($key in 'Watcher','VangnetMinuten','StabielSeconden','Retries','Stil','AccuUitstellen','CpuGrens','Meldingen','Rapport','CloudBackup','BackupDagen','IntegriteitDagen','GezondheidMinuten','ExternVolume','MinimumVrijMiB') {
            $value = if ($centre.value) { $centre.value[$key] }
            if ($key -eq 'ExternVolume' -and $centre.value) { $value = if ($value) {'Ingesteld'} else {'Niet ingesteld'} }
            ,@($key,$value,$(if ($centre.status -eq 'missing') {'Backendstandaard'} else {'Gegevens/centrum.json'}))
        }
    )
    @((Section $legacy.status $legacy.stamp $oldRows),(Section $centre.status $centre.stamp $centreRows))
}

$line = [Console]::ReadLine()
if (!$line -or $line -cnotmatch '^\{"action":"[a-z.]{1,32}"\}$') { exit 2 }
$action = ($line | ConvertFrom-Json).action
$sections = @(
    switch -CaseSensitive ($action) {
        'overview.read' {
            $legacy = Read-Legacy
            $profile = Read-Profile
            Get-Telemetry
            Get-Automation $legacy (Read-Centre) $profile
            Section $profile.status $profile.value.Tijd (,@((Choice $profile.value.Modus @('Online','Offline')),
                (Choice $profile.value.Windows @('Niet toegepast','Wijziging bezig','Gecontroleerd','Toegepast','Onbevestigd'))))
        }
        'automation.status' { Get-Automation (Read-Legacy) (Read-Centre) (Read-Profile); Get-Scheduler }
        'files.rules' { Get-RuleSections (Read-Legacy) }
        'files.rules.manage' { Get-RuleSections (Read-Legacy) -Manage }
        'files.candidates' { Get-RuleSections (Read-Legacy) -candidates }
        'files.candidates.move' {
            $legacy=Read-Legacy
            Get-RuleSections $legacy -candidates -Manage
            Get-MediaReviewSection $legacy
        }
        'duplicates.read' { Get-ScanReport 'Duplicaten'; Get-DuplicateGroups (Read-Legacy) }
        'cloud.status' { Get-Cloud (Read-Profile) }
        'cloud.evidence' { Get-Cloud (Read-Profile) -PolicyEvidence }
        'backup.read' { Get-BackupSections }
        'backup.manage' { Get-BackupSections -Manage }
        'backup.controls' { Get-BackupSections -Manage -CloudControls }
        'backup.restore.options' { Get-BackupSections -Manage -CloudControls -VersionControls }
        'reports.read' { Get-History 'centrum-historie.jsonl'; Get-ReportList }
        'diagnostics.read' {
            $telemetry = @(Get-Telemetry)
            $telemetry[0]
            Get-Scheduler
            $automation = @(Get-Automation (Read-Legacy) (Read-Centre) (Read-Profile))
            $automation[0]
            Get-History 'onderhoud-incidenten.jsonl'
            Get-DeviceDiagnostics
        }
        'settings.read' { Get-Settings (Read-Legacy) (Read-Centre) }
        default { exit 2 }
    }
)
[Console]::WriteLine((@{sections=$sections} | ConvertTo-Json -Compress -Depth 8))
