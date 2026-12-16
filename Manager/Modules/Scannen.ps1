# Uitsluitingen gelden vóór het openen of hashen van bestanden.
$script:ManagerExclude = '(?i)(^|\\)(Windows|Program Files|Program Files \(x86\)|ProgramData|AppData|Recovery|System Volume Information|\$Recycle\.Bin|PC-Backup|PC-organisatie|08 - Software|Config\.Msi|WindowsApps|JDownloader[^\\]*|OneDrive[^\\]*|iCloud[^\\]*|Dropbox|Google Drive|Proton Drive|\.git|\.ssh|\.gnupg|\.password-store|\.aws|\.azure|\.kube|\.docker|\.pki|\.cache|\.codex|\.agents|\.vscode|\.npm|\.m2|\.gradle|site-packages|__pycache__|MC90[^\\]*|inetpub|Intel|PerfLogs|TI-84 files|SNAPCHAT ARCHIEF|node_modules|\.venv|CodexSandboxOnline|CodexSandboxOffline)(\\|$)'
$script:ManagerSensitive = '(?i)paspoort|passport|pinpas|betaalpas|bankkaart|bank.?card|credit.?card|identiteitskaart|identity.?card|handtekening|signature|wachtwoord|password|passwd|credentials|inloggegevens|authenticat|token|secret|api.?key|id_rsa|id_ed25519|pincode|login.?data|private.?key|privatesleutel|recovery.?key|herstelcode|cookies|(^|[_. -])(qr(code)?|barcode)($|[_. -])|^LAST NAME\.docx$|^20240626161(427|734|825)\.pdf$'
function Initialize-ManagerPrivacy([string]$ManagerRoot) {
  $hashFile=Join-Path (Split-Path $ManagerRoot -Parent) 'Migratie\Uitgesloten-authenticatie-hashes-v2.json'
  if ((Get-FileHash -LiteralPath $hashFile -Algorithm SHA256 -ErrorAction Stop).Hash -cne 'BE6C144F6DED5A969ADF373E1144578969D4836558F14504950D9C8C6207D1B5') { throw 'De uitsluitingsregistratie ontbreekt of is gewijzigd.' }
  $script:ManagerBlockedHashes=[Collections.Generic.HashSet[string]]::new([string[]]((Get-Content -Raw -LiteralPath $hashFile | ConvertFrom-Json).Hashes),[StringComparer]::OrdinalIgnoreCase)
  $paths=Join-Path $ManagerRoot 'Gegevens\bekende-privacy-paden.json'
  if (!(Test-Path -LiteralPath $paths -PathType Leaf) -or (Get-FileHash -LiteralPath $paths -Algorithm SHA256).Hash -cne 'B772952AC648669E5787C9FA0099536D9BC7BB52CA8858F806E2F40DB7EF7DB3') { throw 'Privacy-padregistratie ontbreekt of is gewijzigd.' }
  $script:ManagerBlockedPaths=[Collections.Generic.HashSet[string]]::new([string[]]((Get-Content -Raw -LiteralPath $paths | ConvertFrom-Json).Paden),[StringComparer]::OrdinalIgnoreCase)
  $script:ManagerPrivacyAppendPath=Join-Path $ManagerRoot 'Gegevens\aanvullende-privacy-paden.jsonl'
  Read-ManagerAdditionalPrivacy $script:ManagerPrivacyAppendPath
}
function Read-ManagerAdditionalPrivacy([string]$Path) {
  $safe=Assert-PlainPath $Path
  if (!(Test-Path -LiteralPath $safe -PathType Leaf)) { return }
  foreach($line in [IO.File]::ReadLines($safe,[Text.Encoding]::UTF8)) {
    if (!$line.Trim()) { continue }
    try { $item=$line | ConvertFrom-Json; if (!$item.Pad -or ![IO.Path]::IsPathRooted([string]$item.Pad)) { throw 'Ongeldige registratie.' }; $full=[IO.Path]::GetFullPath([string]$item.Pad) } catch { throw 'De aanvullende privacyregistratie is onleesbaar; verwerking gestopt.' }
    $null=$script:ManagerBlockedPaths.Add($full)
  }
}
function Register-ManagerBlockedPath([string]$Path) {
  if (!$script:ManagerPrivacyAppendPath -or $null -eq $script:ManagerBlockedPaths) { throw 'De aanvullende privacyregistratie is niet beschikbaar.' }
  $full=[IO.Path]::GetFullPath($Path)
  if ($script:ManagerBlockedPaths.Contains($full)) { return }
  $safe=Assert-PlainPath $script:ManagerPrivacyAppendPath
  $line=[ordered]@{Pad=$full;Tijd=(Get-Date).ToString('o');Reden='Bekende uitgesloten inhoud'} | ConvertTo-Json -Compress
  [IO.File]::AppendAllText($safe,($line+"`r`n"),[Text.UTF8Encoding]::new($false))
  $null=$script:ManagerBlockedPaths.Add($full)
}
function Test-ManagerExtraExclusion([string]$Path,[string[]]$ExtraExclusions=@()) {
  $full=[IO.Path]::GetFullPath($Path).TrimEnd('\')
  foreach($prefix in $ExtraExclusions) {
    $base=[IO.Path]::GetFullPath($prefix).TrimEnd('\')
    if ($full.Equals($base,[StringComparison]::OrdinalIgnoreCase) -or $full.StartsWith($base+'\',[StringComparison]::OrdinalIgnoreCase)) { return $true }
  }
  return $false
}
function Get-ManagerScanFailureReason($ErrorRecord) {
  if ([string]$ErrorRecord.FullyQualifiedErrorId -like 'FileReadError,*') { return 'Lezen niet gelukt; bestand mogelijk in gebruik of geen toegang' }
  $base=$ErrorRecord.Exception.GetBaseException()
  if ($base -is [UnauthorizedAccessException]) { return 'Geen toegang' }
  if ($base -is [IO.FileNotFoundException] -or $base -is [IO.DirectoryNotFoundException]) { return 'Bestand of map verdwenen' }
  if ($base -is [IO.IOException]) { return 'I/O-fout; bestand mogelijk in gebruik' }
  return ('Controle mislukt (' + $base.GetType().Name + ')')
}
function Get-ManagerActiveProgramSnapshot($Processes=$null) {
  if ($null -eq $Processes) { $Processes=@(Get-Process -ErrorAction Stop) }
  $folders=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase); $unknown=0
  foreach($process in $Processes) {
    try {
      $path=[string]$process.Path
      if (!$path -or ![IO.Path]::IsPathRooted($path)) { $unknown++; continue }
      $folder=[IO.Path]::GetDirectoryName([IO.Path]::GetFullPath($path))
      if (!$folder) { $unknown++; continue }
      $null=$folders.Add($folder)
    } catch { $unknown++ }
  }
  return [pscustomobject]@{Folders=@($folders);Unknown=$unknown}
}
function Get-SafeCandidates([string[]]$Roots, [string[]]$ExtraExclusions=@(),[scriptblock]$Pause) {
  if ($null -eq $script:ManagerBlockedPaths -or $null -eq $script:ManagerBlockedHashes) { throw 'Privacyregistraties zijn niet geladen.' }
  $script:ManagerActiveSnapshot=Get-ManagerActiveProgramSnapshot
  $ExtraExclusions=@($ExtraExclusions)+@($script:ManagerActiveSnapshot.Folders)
  $stack=[Collections.Generic.Stack[string]]::new()
  foreach($r in $Roots) { try { $safe=Assert-PlainPath $r; if (Test-Path -LiteralPath $safe -PathType Container) { $stack.Push($safe) } } catch { $script:ManagerScanSkipped++; if ($null -ne $script:ManagerScanSkippedPaths) { $script:ManagerScanSkippedPaths.Add($r) } } }
  while ($stack.Count) {
    if ($Pause -and (& $Pause)) { return }
    $dir=$stack.Pop()
    if ($dir -match $script:ManagerExclude) { continue }
    $excluded=$false
    foreach($prefix in $ExtraExclusions) { $p=[IO.Path]::GetFullPath($prefix).TrimEnd('\'); if ($dir.Equals($p,[StringComparison]::OrdinalIgnoreCase) -or $dir.StartsWith($p+'\',[StringComparison]::OrdinalIgnoreCase)) { $excluded=$true; break } }
    if ($excluded) { continue }
    try { $null=Assert-PlainPath $dir; $items=@(Get-ChildItem -LiteralPath $dir -Force -ErrorAction Stop) } catch { $script:ManagerScanSkipped++; if ($null -ne $script:ManagerScanSkippedPaths) { $script:ManagerScanSkippedPaths.Add($dir) }; Write-Verbose ('Niet toegankelijk: '+$dir); continue }
    foreach($i in $items) {
      if (([int64]$i.Attributes) -band 0x00441406) { continue }
      if ($i.FullName -match $script:ManagerExclude -or $i.Name -match $script:ManagerSensitive -or $i.Name -match '^~\$') { continue }
      $skipItem=$false
      foreach($prefix in $ExtraExclusions) { $p=[IO.Path]::GetFullPath($prefix).TrimEnd('\'); if ($i.FullName.Equals($p,[StringComparison]::OrdinalIgnoreCase) -or $i.FullName.StartsWith($p+'\',[StringComparison]::OrdinalIgnoreCase)) { $skipItem=$true; break } }
      if ($skipItem) { continue }
      if ($script:ManagerBlockedPaths -and $script:ManagerBlockedPaths.Contains($i.FullName)) { continue }
      if (!$i.PSIsContainer -and $i.Extension -match '(?i)^\.(exe|dll|sys|msi|pfx|p12|pem|key|kdbx|ovpn|rdp|cer|der|env|lock|guard|log|tmp|part|crdownload|sqlite|sqlite3|sqlite-shm|sqlite-wal|db|db-shm|db-wal|ldb|ldf)$') { continue }
      if ($i.PSIsContainer) { $stack.Push($i.FullName) } else { $i }
    }
  }
}
function Find-ManagerDuplicates([string[]]$Roots,[string]$CachePath,[string[]]$ExtraExclusions=@(),[switch]$Incremental,[scriptblock]$Pause,[switch]$Rehash) {
  $script:ManagerScanSkipped=0
  $script:ManagerScanSkippedPaths=[Collections.Generic.List[string]]::new()
  $files=@(Get-SafeCandidates $Roots $ExtraExclusions -Pause $Pause)
  if ($Pause -and (& $Pause)) { return }
  $cache=@{}
  if (!$Rehash -and (Test-Path -LiteralPath $CachePath)) { try { $loaded=Get-Content -LiteralPath $CachePath -Raw | ConvertFrom-Json; foreach($x in $loaded) { if ($x.Path) { $cache[$x.Path]=$x } } } catch { throw 'Cache onleesbaar; bestaande cache blijft behouden.' } }
  $new=[Collections.Generic.List[object]]::new(); $candidates=@($files | Group-Object Length | Where-Object Count -gt 1 | ForEach-Object { $_.Group })
  $errors=0; $errorTypes=@{}; $failures=[Collections.Generic.List[object]]::new()
  foreach($f in $candidates) {
    if ($Pause -and (& $Pause)) { return }
    try {
      $old=$cache[$f.FullName]; $stamp=$f.LastWriteTimeUtc.Ticks
      if ($old -and $old.Size -eq $f.Length -and $old.Ticks -eq $stamp -and (!$old.Creation -or $old.Creation -eq $f.CreationTimeUtc.Ticks) -and $old.Hash -match '^[A-Fa-f0-9]{64}$') { $hash=$old.Hash } else { $hash=Get-CheckedHash $f.FullName }
    } catch { $errors++; $kind=Get-ManagerScanFailureReason $_; if (!$errorTypes.ContainsKey($kind)) { $errorTypes[$kind]=0 }; $errorTypes[$kind]++; $failures.Add([pscustomobject]@{Pad=$f.FullName;Reden=$kind}); continue }
    if ($script:ManagerBlockedHashes -and $script:ManagerBlockedHashes.Contains($hash)) { Register-ManagerBlockedPath $f.FullName; continue }
    $new.Add([pscustomobject]@{Path=$f.FullName;Size=$f.Length;Ticks=$stamp;Creation=$f.CreationTimeUtc.Ticks;Hash=$hash})
  }
  $result=[Collections.Generic.List[object]]::new()
  foreach($group in @($new | Group-Object Hash | Where-Object Count -gt 1)) {
    $verified=[Collections.Generic.List[object]]::new()
    foreach($x in $group.Group) {
      if ($Pause -and (& $Pause)) { return }
      try {
        $actual=$x.Hash
        if ($Incremental) {
          $f=Get-Item -LiteralPath (Assert-PlainPath $x.Path) -Force -ErrorAction Stop
          if ($f.Length -ne $x.Size -or $f.LastWriteTimeUtc.Ticks -ne $x.Ticks -or $f.CreationTimeUtc.Ticks -ne $x.Creation -or (([long]$f.Attributes) -band 0x00441406)) { $actual='' }
        } else { $actual=Get-CheckedHash $x.Path }
        if ($actual -eq $x.Hash) { $verified.Add($x) } else { $x.Hash=''; $errors++; if (!$errorTypes.ContainsKey('Gewijzigd')) { $errorTypes.Gewijzigd=0 }; $errorTypes.Gewijzigd++; $failures.Add([pscustomobject]@{Pad=$x.Path;Reden='Bestand gewijzigd tijdens controle'}) }
      } catch { $errors++; $kind=Get-ManagerScanFailureReason $_; if (!$errorTypes.ContainsKey($kind)) { $errorTypes[$kind]=0 }; $errorTypes[$kind]++; $failures.Add([pscustomobject]@{Pad=$x.Path;Reden=$kind}) }
    }
    if ($verified.Count -gt 1) { $result.Add([pscustomobject]@{Hash=$group.Name;Paths=@($verified | ForEach-Object Path);RecoverableBytes=([long]$verified[0].Size*($verified.Count-1))}) }
  }
  $tmp=$CachePath + '.' + [guid]::NewGuid().ToString('N') + '.new'
  $content=ConvertTo-Json -InputObject @($new.ToArray()) -Depth 4
  if ($Pause -and (& $Pause)) { return }
  if ($Incremental -and [Text.Encoding]::UTF8.GetByteCount($content) -gt 48MB) { throw 'De hashcache overschrijdt de uitvoerlimiet.' }
  $cacheBytes=[Text.Encoding]::UTF8.GetByteCount($content)
  Assert-ManagerWriteCapacity $CachePath $cacheBytes ([long]::MaxValue)
  [IO.File]::WriteAllText($tmp, $content, [Text.UTF8Encoding]::new($false))
  if ([IO.File]::Exists($CachePath)) { $oldPath=$CachePath+'.previous.'+[guid]::NewGuid().ToString('N'); [IO.File]::Replace($tmp,$CachePath,$oldPath) }
  else { [IO.File]::Move($tmp,$CachePath) }
  return [pscustomobject]@{ Files=$files.Count; Candidates=$candidates.Count; Errors=$errors; ErrorTypes=$errorTypes; FailureDetails=@($failures.ToArray()); SkippedDirectories=$script:ManagerScanSkipped; SkippedPaths=@($script:ManagerScanSkippedPaths.ToArray()); Groups=@($result.ToArray()) }
}

