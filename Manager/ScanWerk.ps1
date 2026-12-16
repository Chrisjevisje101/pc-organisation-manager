#requires -Version 5.1
param([Parameter(Mandatory=$true)][ValidateSet('Duplicaten','OpslagArchief')][string]$Mode,
      [Parameter(Mandatory=$true)][string]$OutputPath,
      [string[]]$Roots,[switch]$Automatisch,[switch]$OpnieuwHashen)
. (Join-Path $PSScriptRoot 'Modules\Beleid.ps1')
Assert-ManagerPolicy
$ErrorActionPreference='Stop'
$root=$PSScriptRoot
. (Join-Path $root 'Modules\VeiligeActies.ps1')
. (Join-Path $root 'Modules\Scannen.ps1')
. (Join-Path $root 'Modules\Automatisering.ps1')
. (Join-Path $root 'Modules\Opslagadvies.ps1')
function SaveResult([string]$Text) {
  if ($Automatisch -and [Text.Encoding]::UTF8.GetByteCount($Text) -gt 16MB) { throw 'Het scanrapport overschrijdt de uitvoerlimiet.' }
  Assert-ManagerWriteCapacity $OutputPath ([Text.Encoding]::UTF8.GetByteCount($Text)+3) ([long]::MaxValue)
  $stream=[IO.File]::Open($OutputPath,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
  try { $writer=[IO.StreamWriter]::new($stream,[Text.UTF8Encoding]::new($true)); try {$writer.Write($Text)} finally {$writer.Dispose()} } finally {$stream.Dispose()}
}
$lock=$null
try {
  $lockName=if ($Mode -eq 'Duplicaten') {'duplicaten.lock'} else {'opslagscan.lock'}
  $lock=[IO.File]::Open((Assert-PlainPath (Join-Path $root "Gegevens\$lockName")),[IO.FileMode]::OpenOrCreate,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)
  Initialize-ManagerPrivacy $root
  $config=Read-MaintenanceConfig (Join-Path $root 'Gegevens\instellingen.json')
  $extra=@($config.ExtraUitsluitingen)
  if (!$Roots) { $Roots=@([IO.DriveInfo]::GetDrives() | Where-Object { $_.DriveType -eq [IO.DriveType]::Fixed -and $_.IsReady } | ForEach-Object Name) }
  if (!$Roots.Count) { throw 'Geen lokale vaste schijven beschikbaar.' }
  $out=[Collections.Generic.List[string]]::new()
  $out.Add('PC Organisation Manager — '+$Mode); $out.Add('Gemaakt: '+(Get-Date -Format 'yyyy-MM-dd HH:mm')); $out.Add('Schijven: '+($Roots -join ', ')); $out.Add('Cloud-, systeem-, software-, back-up- en privacy-uitsluitingen zijn van toepassing. Verborgen bestanden, vergrendelingen, databases, logs, niet-toegankelijke mappen en niet-lokale bestanden blijven buiten de scan.'); $out.Add('')
  $pause=$null
  if ($Automatisch) {
      $sample=@{Next=[datetime]::MinValue;Paused=$false}
      $cfgPath=Join-Path $root 'Gegevens\instellingen.json'
      $pause={
        $now=[datetime]::UtcNow
        if ($now -gt $sample.Next) {
          $sample.Paused=(Read-MaintenanceConfig $cfgPath).Gepauzeerd
          $sample.Next=$now.AddSeconds(1)
        }
        $sample.Paused
      }
  }
  if ($Mode -eq 'Duplicaten') {
    $r=Find-ManagerDuplicates $Roots (Assert-PlainPath (Join-Path $root 'Gegevens\duplicaten-cache.json')) $extra -Incremental:$Automatisch -Pause $pause -Rehash:$OpnieuwHashen
    if (!$r) { exit 2 }
    $out.Add(('Bestanden: {0}; kandidaten met gelijke grootte: {1}; hashfouten: {2}; niet-toegankelijke mappen: {3}; groepen: {4}' -f $r.Files,$r.Candidates,$r.Errors,$r.SkippedDirectories,$r.Groups.Count))
    $out.Add(('Actieve programmamappen uitgesloten: {0}; procespaden niet uitleesbaar: {1}. Dit is een momentopname.' -f @($script:ManagerActiveSnapshot.Folders).Count,$script:ManagerActiveSnapshot.Unknown))
    $potential=[long](($r.Groups | Measure-Object RecoverableBytes -Sum).Sum)
    $out.Add(('Potentieel terugwinbaar: {0:N1} MiB ({1:N0} bytes).' -f ($potential/1MB),$potential))
    foreach($kind in $r.ErrorTypes.Keys) { $out.Add(('  Foutcategorie {0}: {1}' -f $kind,$r.ErrorTypes[$kind])) }
    foreach($failure in $r.FailureDetails) { $out.Add(('  Niet gehasht: {0} | {1}' -f $failure.Pad,$failure.Reden)) }
    foreach($path in $r.SkippedPaths) { $out.Add(('  Map overgeslagen: {0}' -f $path)) }
    foreach($g in $r.Groups) { $out.Add(''); $out.Add('SHA-256: '+$g.Hash); foreach($path in $g.Paths) { $out.Add('  '+$path) } }
    $out.Add(''); $out.Add('Geen bestanden verplaatst of verwijderd. Bestanden kunnen sinds de scan veranderd zijn; controleer opnieuw voor een besluit.')
  } else {
    $script:ManagerScanSkipped=0; $script:ManagerScanSkippedPaths=[Collections.Generic.List[string]]::new()
    $files=@(Get-SafeCandidates $Roots $extra -Pause $pause)
    if ($pause -and (& $pause)) { exit 2 }
    $out.Add(('Bestanden: {0}; niet-toegankelijke mappen: {1}' -f $files.Count,$script:ManagerScanSkipped))
    $out.Add(('Actieve programmamappen uitgesloten: {0}; procespaden niet uitleesbaar: {1}. Dit is een momentopname.' -f @($script:ManagerActiveSnapshot.Folders).Count,$script:ManagerActiveSnapshot.Unknown))
    foreach($path in $script:ManagerScanSkippedPaths) { $out.Add(('Map overgeslagen: {0}' -f $path)) }
    $out.Add(''); $out.Add('OPRUIMVOORSTELLEN — alleen ter beoordeling')
    foreach($suggestion in @(Get-CleanupSuggestions $files (Get-Date))) { $out.Add($suggestion) }
    $out.Add(''); $out.Add('GROTE BESTANDEN — beoordelen, geen verwijderadvies')
    foreach($f in @($files | Sort-Object Length -Descending | Select-Object -First 30)) { $out.Add(('{0:N1} MiB | {1}' -f ($f.Length/1MB),$f.FullName)) }
    $out.Add(''); $out.Add('ARCHIEFKANDIDATEN — ouder dan twee jaar, maximaal 50; beoordeel relevantie')
    foreach($f in @($files | Where-Object LastWriteTime -lt (Get-Date).AddYears(-2) | Sort-Object LastWriteTime | Select-Object -First 50)) { $out.Add(('{0:yyyy-MM-dd} | {1}' -f $f.LastWriteTime,$f.FullName)) }
    $out.Add(''); $out.Add('MOGELIJK AFGERONDE PROJECTEN — geen recente wijziging in toegankelijke bestanden; beoordeel zelf')
    $projectRoot='C:\Data\05 - Projecten\'
    $projectFiles=@($files | Where-Object { $_.FullName.StartsWith($projectRoot,[StringComparison]::OrdinalIgnoreCase) -and $_.FullName.Substring($projectRoot.Length).Contains('\') })
    foreach($group in @($projectFiles | Group-Object { $_.FullName.Substring($projectRoot.Length).Split('\')[0] })) {
      $latest=@($group.Group | Sort-Object LastWriteTime -Descending | Select-Object -First 1)
      if ($latest.Count -and $latest[0].LastWriteTime -lt (Get-Date).AddYears(-2)) { $out.Add(('{0:yyyy-MM-dd} | {1} | {2} toegankelijke bestanden' -f $latest[0].LastWriteTime,$group.Name,$group.Count)) }
    }
    $out.Add(''); $out.Add('Er worden geen bestanden verwijderd of verplaatst.')
  }
  if ($pause -and (& $pause)) { exit 2 }
  SaveResult ($out -join "`r`n")
} catch {
  $failure=$_.Exception.GetBaseException()
  if (!$lock -and $failure -is [IO.IOException] -and ($failure.HResult -band 0xffff) -in @(32,33)) { exit 3 }
  try { SaveResult ('Fout: ' + $_.Exception.Message) } catch {}
  exit 1
} finally { if ($lock) { $lock.Dispose() } }
